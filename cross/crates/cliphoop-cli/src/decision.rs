use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use cliphoop_core::goal_decision::{
    BatchReviewResult, CandidateReviewInput, CandidateReviewOutcome, GoalCandidate,
    GoalDecisionClient, GoalDecisionConfig, GoalDecisionMedia, GoalDecisionMediaKind,
    GoalDecisionOutcome, GoalDecisionProvider, GoalDecisionReviewMode, GoalDecisionReviewer,
    GoalDecisionStatus, ReviewClipPlan,
};
use cliphoop_core::{GoalVerdict, Rect, VideoMetadata};
use serde::Serialize;

use crate::export::{probe_best_h264_encoder, EncoderProbeResult};
use crate::ffmpeg::HwAccelMode;

/// RAII temporary directory removed automatically when dropped.
struct TempDirGuard {
    path: PathBuf,
}

impl TempDirGuard {
    fn new(prefix: &str) -> Result<Self, String> {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let path = std::env::temp_dir().join(format!("{prefix}_{}_{}", std::process::id(), nanos));
        std::fs::create_dir_all(&path)
            .map_err(|e| format!("failed to create temp dir {}: {e}", path.display()))?;
        Ok(Self { path })
    }

    fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}

/// Resolves the cloud decision API key from CLI argument, key file, or provider environment variable.
pub fn resolve_api_key(
    provider: GoalDecisionProvider,
    explicit_key: Option<&str>,
    key_file: Option<&Path>,
    custom_base_url: Option<&str>,
) -> Result<String, String> {
    if let Some(key) = explicit_key.map(str::trim).filter(|s| !s.is_empty()) {
        return Ok(key.to_string());
    }
    if let Some(path) = key_file {
        let raw = std::fs::read_to_string(path)
            .map_err(|e| format!("cannot read --ai-api-key-file {}: {e}", path.display()))?;
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            return Err(format!(
                "--ai-api-key-file {} is empty; write your API key or set {}",
                path.display(),
                provider.default_api_key_env()
            ));
        }
        return Ok(trimmed.to_string());
    }
    let env_name = provider.default_api_key_env();
    if let Ok(val) = std::env::var(env_name) {
        let trimmed = val.trim();
        if !trimmed.is_empty() {
            return Ok(trimmed.to_string());
        }
    }
    // Allow keyless local OpenAI-compatible servers (e.g. Ollama/vLLM) when a custom --ai-base-url is given.
    if provider == GoalDecisionProvider::OpenAi
        && custom_base_url
            .map(str::trim)
            .is_some_and(|s| !s.is_empty())
    {
        return Ok(String::new());
    }
    Err(format!(
        "cloud decision mode ({}) requires an API key: pass --api-key, --ai-api-key-file, or set environment variable {env_name}",
        provider.as_str()
    ))
}

/// Builds the FFmpeg `-vf` filter string for slowed silent Decision 2 video clips.
pub fn build_review_video_vf(plan: &ReviewClipPlan, rotate180: bool) -> String {
    let mut filters = Vec::new();
    if rotate180 {
        filters.push("hflip,vflip".to_string());
    }
    if let Some(crop) = plan.crop_rect {
        let (ow, oh) = plan.output_size.unwrap_or((720, 720));
        filters.push(format!(
            "crop={}:{}:{}:{}",
            crop.width, crop.height, crop.x, crop.y
        ));
        filters.push(format!("scale={ow}:{oh}:flags=lanczos"));
    } else {
        filters.push(format!("scale=-2:'min(ih,{})'", plan.max_height));
    }
    filters.push(format!("setpts={}*PTS", plan.slow_factor));
    filters.join(",")
}

/// Builds the FFmpeg `-vf` filter string for OpenAI-compatible multi-frame JPEG extraction.
pub fn build_review_frames_vf(
    plan: &ReviewClipPlan,
    rotate180: bool,
    frame_count: usize,
) -> String {
    let mut filters = Vec::new();
    if rotate180 {
        filters.push("hflip,vflip".to_string());
    }
    if let Some(crop) = plan.crop_rect {
        let (ow, oh) = plan.output_size.unwrap_or((720, 720));
        filters.push(format!(
            "crop={}:{}:{}:{}",
            crop.width, crop.height, crop.x, crop.y
        ));
        filters.push(format!("scale={ow}:{oh}:flags=lanczos"));
    } else {
        let max_h = plan.max_height.min(720);
        filters.push(format!("scale=-2:'min(ih,{max_h})'"));
    }
    let sample_fps = (frame_count.max(1) as f64 / plan.duration_sec.max(0.2)).max(0.5);
    filters.push(format!("fps={sample_fps:.4}"));
    filters.join(",")
}

fn review_encoder_args(encoder_name: &str, plan: &ReviewClipPlan) -> Vec<String> {
    match encoder_name {
        "h264_videotoolbox" => vec![
            "-b:v".to_string(),
            plan.max_bitrate.clone(),
            "-maxrate".to_string(),
            plan.max_bitrate.clone(),
            "-bufsize".to_string(),
            plan.bufsize.clone(),
            "-allow_sw".to_string(),
            "1".to_string(),
        ],
        "h264_nvenc" => vec![
            "-preset".to_string(),
            "p4".to_string(),
            "-b:v".to_string(),
            plan.max_bitrate.clone(),
            "-maxrate".to_string(),
            plan.max_bitrate.clone(),
            "-bufsize".to_string(),
            plan.bufsize.clone(),
        ],
        "h264_qsv" => vec![
            "-preset".to_string(),
            "fast".to_string(),
            "-b:v".to_string(),
            plan.max_bitrate.clone(),
            "-maxrate".to_string(),
            plan.max_bitrate.clone(),
            "-bufsize".to_string(),
            plan.bufsize.clone(),
        ],
        "h264_amf" => vec![
            "-quality".to_string(),
            "speed".to_string(),
            "-b:v".to_string(),
            plan.max_bitrate.clone(),
            "-maxrate".to_string(),
            plan.max_bitrate.clone(),
            "-bufsize".to_string(),
            plan.bufsize.clone(),
        ],
        _ => vec![
            "-preset".to_string(),
            "veryfast".to_string(),
            "-crf".to_string(),
            plan.crf.to_string(),
            "-maxrate".to_string(),
            plan.max_bitrate.clone(),
            "-bufsize".to_string(),
            plan.bufsize.clone(),
        ],
    }
}

/// Cuts a slowed, silent, bitrate-capped MP4 candidate review clip via FFmpeg,
/// preferring probed hardware H.264 encoder + `-hwaccel` with automatic CPU/`libx264` fallback.
#[allow(clippy::too_many_arguments)]
pub fn extract_review_video_clip(
    video_path: &Path,
    plan: &ReviewClipPlan,
    rotate180: bool,
    hwaccel: HwAccelMode,
    encoder: &EncoderProbeResult,
    ffmpeg_threads: usize,
    output_path: &Path,
) -> Result<GoalDecisionMedia, String> {
    if plan.duration_sec <= 0.05 {
        return Err("candidate review window is too short (<= 0.05s)".to_string());
    }
    let vf = build_review_video_vf(plan, rotate180);
    let threads = ffmpeg_threads.max(1).to_string();
    let out_fps = plan.output_fps.to_string();

    let run_once = |enc_name: &str, hw_arg: Option<&str>| -> Result<(), String> {
        let mut cmd = Command::new("ffmpeg");
        cmd.args(["-hide_banner", "-y", "-v", "error", "-threads", &threads]);
        if let Some(hw) = hw_arg {
            cmd.args(["-hwaccel", hw]);
        }
        cmd.args([
            "-ss",
            &format!("{:.3}", plan.start_sec.max(0.0)),
            "-t",
            &format!("{:.3}", plan.duration_sec),
        ])
        .arg("-i")
        .arg(video_path)
        .args([
            "-map", "0:v:0", "-sn", "-dn", "-an", "-vf", &vf, "-r", &out_fps, "-c:v", enc_name,
        ])
        .args(review_encoder_args(enc_name, plan))
        .args(["-pix_fmt", "yuv420p", "-movflags", "+faststart"])
        .arg(output_path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());

        let output = cmd
            .output()
            .map_err(|e| format!("failed to spawn ffmpeg for review clip: {e}"))?;
        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(format!(
                "ffmpeg review clip cut ({enc_name}) failed: {}",
                stderr.trim()
            ));
        }
        Ok(())
    };

    let hw_arg = hwaccel.resolve_arg();
    if let Err(first_err) = run_once(&encoder.encoder, hw_arg) {
        if encoder.is_hardware || hw_arg.is_some() {
            run_once("libx264", None).map_err(|fallback_err| {
                format!("{first_err}; libx264/CPU fallback also failed: {fallback_err}")
            })?;
        } else {
            return Err(first_err);
        }
    }

    let bytes = std::fs::read(output_path)
        .map_err(|e| format!("failed to read review clip {}: {e}", output_path.display()))?;
    if bytes.is_empty() {
        return Err("ffmpeg produced an empty review clip".to_string());
    }
    Ok(GoalDecisionMedia::video_mp4(bytes))
}

/// Extracts evenly spaced JPEG keyframes via FFmpeg for OpenAI-compatible multi-frame VLM review,
/// using `-hwaccel` decode with automatic CPU fallback.
#[allow(clippy::too_many_arguments)]
pub fn extract_review_keyframe_sequence(
    video_path: &Path,
    plan: &ReviewClipPlan,
    rotate180: bool,
    hwaccel: HwAccelMode,
    frame_count: usize,
    ffmpeg_threads: usize,
    frames_dir: &Path,
) -> Result<GoalDecisionMedia, String> {
    if plan.duration_sec <= 0.05 {
        return Err("candidate review window is too short (<= 0.05s)".to_string());
    }
    std::fs::create_dir_all(frames_dir).map_err(|e| {
        format!(
            "failed to create keyframe dir {}: {e}",
            frames_dir.display()
        )
    })?;

    let target_count = frame_count.max(1);
    let vf = build_review_frames_vf(plan, rotate180, target_count);
    let threads = ffmpeg_threads.max(1).to_string();
    let pattern = frames_dir.join("frame_%02d.jpg");

    let run_once = |hw_arg: Option<&str>| -> Result<(), String> {
        let mut cmd = Command::new("ffmpeg");
        cmd.args(["-hide_banner", "-y", "-v", "error", "-threads", &threads]);
        if let Some(hw) = hw_arg {
            cmd.args(["-hwaccel", hw]);
        }
        cmd.args([
            "-ss",
            &format!("{:.3}", plan.start_sec.max(0.0)),
            "-t",
            &format!("{:.3}", plan.duration_sec),
        ])
        .arg("-i")
        .arg(video_path)
        .args([
            "-map",
            "0:v:0",
            "-an",
            "-sn",
            "-dn",
            "-vf",
            &vf,
            "-frames:v",
            &target_count.to_string(),
            "-q:v",
            "4",
        ])
        .arg(&pattern)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());

        let output = cmd
            .output()
            .map_err(|e| format!("failed to spawn ffmpeg for keyframes: {e}"))?;
        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(format!(
                "ffmpeg keyframe extraction failed: {}",
                stderr.trim()
            ));
        }
        Ok(())
    };

    let hw_arg = hwaccel.resolve_arg();
    if let Err(first_err) = run_once(hw_arg) {
        if hw_arg.is_some() {
            run_once(None).map_err(|fallback_err| {
                format!("{first_err}; CPU decode fallback also failed: {fallback_err}")
            })?;
        } else {
            return Err(first_err);
        }
    }

    let mut paths: Vec<PathBuf> = std::fs::read_dir(frames_dir)
        .map_err(|e| format!("failed to list keyframe dir: {e}"))?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("jpg"))
        .collect();
    paths.sort();

    let mut frames = Vec::with_capacity(paths.len());
    for p in paths {
        let bytes = std::fs::read(&p)
            .map_err(|e| format!("failed to read keyframe {}: {e}", p.display()))?;
        if !bytes.is_empty() {
            frames.push(bytes);
        }
    }
    if frames.is_empty() {
        return Err("ffmpeg extracted zero keyframes for candidate".to_string());
    }
    Ok(GoalDecisionMedia::keyframe_sequence_jpeg(frames))
}

/// Per-event cloud decision annotation serialized on each emitted `events[]` item.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EventAiDecisionInfo {
    pub status: &'static str,
    pub provider: &'static str,
    pub model: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub probability: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<GoalDecisionOutcome>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub confidence: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    pub review_mode: GoalDecisionReviewMode,
    pub cached: bool,
    pub fallback_to_local: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Per-candidate diagnostic record serialized in `aiDecision.candidates[]` (includes vetoed false positives).
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewedCandidateReport {
    pub index: usize,
    pub timestamp: f64,
    pub local_status: &'static str,
    pub local_verdict: GoalVerdict,
    pub cloud_status: &'static str,
    pub final_verdict: GoalVerdict,
    pub review_mode: GoalDecisionReviewMode,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub probability: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outcome: Option<GoalDecisionOutcome>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub confidence: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    pub cached: bool,
    pub fallback_to_local: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Wide-recall ball-scan diagnostics serialized in `aiDecision.scan`.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ScanReport {
    pub strategy: &'static str,
    pub rim_box_source: &'static str,
    pub sample_fps: f64,
    pub trigger_margin_x: f64,
    pub trigger_margin_y: f64,
    pub crop_margin_x: f64,
    pub crop_margin_y: f64,
    pub cluster_gap: f64,
    pub max_cluster_span: f64,
    pub ball_confidence_threshold: f64,
    pub rim_calibration_windows: usize,
    pub rim_calibration_samples: usize,
    pub rim_calibration_detections: usize,
    pub scan_frames: usize,
    pub scan_hits: usize,
    pub total_candidates: usize,
    pub candidates_forwarded: usize,
    pub candidates_truncated: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub trigger_zone: Option<Rect>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub crop_box: Option<Rect>,
}

/// Top-level `aiDecision` summary block in `cliphoop analyze` JSON output.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AiDecisionReport {
    pub enabled: bool,
    /// "review" (local-first candidates + cloud review) or "scan" (wide-recall ball scan).
    pub mode: &'static str,
    /// "local_detection" in review mode, "ball_scan" in scan mode.
    pub candidate_source: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub scan: Option<ScanReport>,
    pub provider: &'static str,
    pub model: String,
    pub endpoint: String,
    pub confirm_threshold: f64,
    pub review_threshold: f64,
    pub fallback_on_error: bool,
    pub candidate_count: usize,
    pub confirmed_count: usize,
    pub review_count: usize,
    pub rejected_count: usize,
    pub fallback_count: usize,
    pub error_count: usize,
    pub api_calls: usize,
    pub cached_calls: usize,
    pub input_tokens: u64,
    pub total_tokens: u64,
    pub cut_seconds: f64,
    pub api_seconds: f64,
    pub wall_seconds: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub review_encoder: Option<String>,
    pub is_hardware_encoder: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fatal_error: Option<String>,
    pub candidates: Vec<ReviewedCandidateReport>,
}

/// Runs FFmpeg candidate extraction + concurrent cloud decision review for all on-device candidates.
#[allow(clippy::too_many_arguments)]
struct ReviewJob {
    candidate: GoalCandidate,
    clip_path: PathBuf,
    plan: ReviewClipPlan,
    rotate180: bool,
    rim_box: Option<Rect>,
}

/// A pre-cut video clip that should be reviewed directly, without cutting from a source video.
#[derive(Debug, Clone)]
pub struct ReviewClipSource {
    pub candidate: GoalCandidate,
    pub clip_path: PathBuf,
    pub video_meta: VideoMetadata,
    pub rotate180: bool,
}

#[allow(clippy::too_many_arguments)]
fn run_review_jobs(
    jobs: Vec<ReviewJob>,
    config: GoalDecisionConfig,
    api_key: String,
    hwaccel: HwAccelMode,
    ffmpeg_threads: usize,
    mut on_stage: impl FnMut(&'static str, f64, String),
) -> Result<(BatchReviewResult, AiDecisionReport, String), String> {
    let started = Instant::now();
    let client = GoalDecisionClient::from_config(&config, api_key, None)
        .map_err(|e| format!("failed to initialize cloud decision client: {e}"))?;
    let provider = client.provider();
    let model_name = client.model().to_string();
    let endpoint = client.endpoint_url().to_string();
    let preferred_media = client.capabilities().preferred_media;
    let confirm_threshold = config.confirm_threshold;
    let review_threshold = config.review_threshold;
    let fallback_on_error = config.fallback_on_error;

    if jobs.is_empty() {
        let empty = BatchReviewResult {
            items: Vec::new(),
            summary: Default::default(),
            warnings: Vec::new(),
            fatal_error: None,
        };
        let report = build_ai_decision_report(
            provider,
            &model_name,
            &endpoint,
            confirm_threshold,
            review_threshold,
            fallback_on_error,
            &empty,
            0.0,
            0.0,
            started.elapsed().as_secs_f64(),
            None,
            false,
        );
        return Ok((empty, report, model_name));
    }

    let temp_dir = TempDirGuard::new("cliphoop_decision_media")?;
    on_stage(
        "cutting",
        0.72,
        format!("正在准备 {} 个候选复核片段", jobs.len()),
    );
    let cut_started = Instant::now();
    let encoder_probe = if preferred_media == GoalDecisionMediaKind::VideoClip {
        Some(probe_best_h264_encoder(false))
    } else {
        None
    };

    // Extract candidate short clips / keyframes in parallel (bounded to min(concurrency, 4)).
    let clip_workers = config.concurrency.clamp(1, 4).min(jobs.len());
    let queue = Mutex::new(VecDeque::from(jobs));
    let prepared: Mutex<Vec<CandidateReviewInput>> = Mutex::new(Vec::new());

    std::thread::scope(|scope| {
        for _ in 0..clip_workers {
            scope.spawn(|| loop {
                let next_job = {
                    let Ok(mut q) = queue.lock() else {
                        break;
                    };
                    q.pop_front()
                };
                let Some(job) = next_job else {
                    break;
                };

                let media = match preferred_media {
                    GoalDecisionMediaKind::VideoClip => {
                        let out_mp4 = temp_dir.path().join(format!(
                            "cand_{:03}_{:.2}s.mp4",
                            job.candidate.index, job.candidate.timestamp
                        ));
                        let enc = encoder_probe.as_ref().expect("probed for VideoClip");
                        extract_review_video_clip(
                            &job.clip_path,
                            &job.plan,
                            job.rotate180,
                            hwaccel,
                            enc,
                            ffmpeg_threads,
                            &out_mp4,
                        )
                    }
                    GoalDecisionMediaKind::KeyframeSequence
                    | GoalDecisionMediaKind::KeyframeGrid => {
                        let cand_dir = temp_dir
                            .path()
                            .join(format!("cand_{:03}", job.candidate.index));
                        extract_review_keyframe_sequence(
                            &job.clip_path,
                            &job.plan,
                            job.rotate180,
                            hwaccel,
                            config.keyframe_count,
                            ffmpeg_threads,
                            &cand_dir,
                        )
                    }
                };

                if let Ok(mut out) = prepared.lock() {
                    out.push(CandidateReviewInput {
                        candidate: job.candidate,
                        rim_box: job.rim_box,
                        review_mode: job.plan.review_mode,
                        media,
                    });
                }
            });
        }
    });
    let cut_seconds = cut_started.elapsed().as_secs_f64();

    let mut inputs = prepared.into_inner().unwrap_or_default();
    inputs.sort_by_key(|it| it.candidate.index);

    on_stage(
        "evaluating",
        0.80,
        format!("正在调用云端模型裁决 {} 个候选", inputs.len()),
    );
    let api_started = Instant::now();
    let reviewer = GoalDecisionReviewer::new(client, config);
    let batch = reviewer.review_batch(inputs);
    let api_seconds = api_started.elapsed().as_secs_f64();

    let report = build_ai_decision_report(
        provider,
        &model_name,
        &endpoint,
        confirm_threshold,
        review_threshold,
        fallback_on_error,
        &batch,
        cut_seconds,
        api_seconds,
        started.elapsed().as_secs_f64(),
        encoder_probe.as_ref().map(|e| e.encoder.clone()),
        encoder_probe.as_ref().is_some_and(|e| e.is_hardware),
    );

    Ok((batch, report, model_name))
}

#[allow(clippy::too_many_arguments)]
pub fn run_cloud_decision_review(
    video_path: &Path,
    video_meta: &VideoMetadata,
    source_display_dims: (usize, usize),
    source_fps: f64,
    locked_rim_box: Option<Rect>,
    is_dynamic_camera: bool,
    rotate180: bool,
    hwaccel: HwAccelMode,
    ffmpeg_threads: usize,
    candidates: Vec<GoalCandidate>,
    config: GoalDecisionConfig,
    api_key: String,
    on_stage: impl FnMut(&'static str, f64, String),
) -> Result<(BatchReviewResult, AiDecisionReport, String), String> {
    let (src_w, src_h) = source_display_dims;
    let video_duration = video_meta.duration;
    let jobs = candidates
        .into_iter()
        .map(|cand| {
            let effective_rim = cand.rim_box.or(locked_rim_box);
            let force_full = is_dynamic_camera && cand.rim_box.is_none();
            let plan = ReviewClipPlan::build(
                cand.timestamp,
                video_duration,
                config.pre_seconds,
                config.post_seconds,
                effective_rim,
                src_w,
                src_h,
                Some(source_fps),
                config.far_rim_width_threshold,
                config.clip_height,
                is_dynamic_camera,
                force_full,
            );
            ReviewJob {
                candidate: cand,
                clip_path: video_path.to_path_buf(),
                plan,
                rotate180,
                rim_box: effective_rim,
            }
        })
        .collect();
    run_review_jobs(jobs, config, api_key, hwaccel, ffmpeg_threads, on_stage)
}

/// Reviews pre-cut clip files directly (silent/slowed re-encode or keyframes are derived per clip).
#[allow(clippy::too_many_arguments)]
pub fn run_cloud_decision_review_clips(
    sources: Vec<ReviewClipSource>,
    config: GoalDecisionConfig,
    api_key: String,
    hwaccel: HwAccelMode,
    ffmpeg_threads: usize,
    on_stage: impl FnMut(&'static str, f64, String),
) -> Result<(BatchReviewResult, AiDecisionReport, String), String> {
    let jobs = sources
        .into_iter()
        .map(|source| {
            let timestamp = source
                .candidate
                .timestamp
                .clamp(0.0, source.video_meta.duration.max(0.0));
            let mut candidate = source.candidate;
            candidate.timestamp = timestamp;
            let plan = ReviewClipPlan::build(
                timestamp,
                source.video_meta.duration,
                config.pre_seconds,
                config.post_seconds,
                None,
                source.video_meta.width,
                source.video_meta.height,
                Some(source.video_meta.fps),
                config.far_rim_width_threshold,
                config.clip_height,
                true,
                true,
            );
            ReviewJob {
                candidate,
                clip_path: source.clip_path,
                plan,
                rotate180: source.rotate180,
                rim_box: None,
            }
        })
        .collect();
    run_review_jobs(jobs, config, api_key, hwaccel, ffmpeg_threads, on_stage)
}

pub fn local_status_str(verdict: GoalVerdict) -> &'static str {
    match verdict {
        GoalVerdict::Made => "confirmed",
        GoalVerdict::Ambiguous => "pending",
        GoalVerdict::Missed => "rejected",
    }
}

pub fn event_ai_info_from_outcome(
    provider: GoalDecisionProvider,
    model: &str,
    item: &CandidateReviewOutcome,
) -> EventAiDecisionInfo {
    EventAiDecisionInfo {
        status: item.cloud_status.as_str(),
        provider: provider.as_str(),
        model: model.to_string(),
        probability: item.answer.as_ref().map(|a| a.probability),
        outcome: item.answer.as_ref().and_then(|a| a.outcome),
        confidence: item.answer.as_ref().and_then(|a| a.confidence),
        reason: item.answer.as_ref().map(|a| a.effective_reason()),
        review_mode: item.review_mode,
        cached: item.cached,
        fallback_to_local: item.fallback_to_local,
        error: item.error.clone(),
    }
}

#[allow(clippy::too_many_arguments)]
pub fn build_ai_decision_report(
    provider: GoalDecisionProvider,
    model: &str,
    endpoint: &str,
    confirm_threshold: f64,
    review_threshold: f64,
    fallback_on_error: bool,
    batch: &BatchReviewResult,
    cut_seconds: f64,
    api_seconds: f64,
    wall_seconds: f64,
    review_encoder: Option<String>,
    is_hardware_encoder: bool,
) -> AiDecisionReport {
    let candidates = batch
        .items
        .iter()
        .map(|item| ReviewedCandidateReport {
            index: item.candidate.index,
            timestamp: item.candidate.timestamp,
            local_status: local_status_str(item.candidate.local_verdict),
            local_verdict: item.candidate.local_verdict,
            cloud_status: item.cloud_status.as_str(),
            final_verdict: item.final_verdict,
            review_mode: item.review_mode,
            probability: item.answer.as_ref().map(|a| a.probability),
            outcome: item.answer.as_ref().and_then(|a| a.outcome),
            confidence: item.answer.as_ref().and_then(|a| a.confidence),
            reason: item.answer.as_ref().map(|a| a.effective_reason()),
            cached: item.cached,
            fallback_to_local: item.fallback_to_local,
            error: item.error.clone(),
        })
        .collect();

    AiDecisionReport {
        enabled: true,
        mode: "review",
        candidate_source: "local_detection",
        scan: None,
        provider: provider.as_str(),
        model: model.to_string(),
        endpoint: endpoint.to_string(),
        confirm_threshold,
        review_threshold,
        fallback_on_error,
        candidate_count: batch.summary.candidate_count,
        confirmed_count: batch.summary.confirmed_count,
        review_count: batch.summary.review_count,
        rejected_count: batch.summary.rejected_count,
        fallback_count: batch.summary.fallback_count,
        error_count: batch.summary.error_count,
        api_calls: batch.summary.api_calls,
        cached_calls: batch.summary.cached_calls,
        input_tokens: batch.summary.input_tokens,
        total_tokens: batch.summary.total_tokens,
        cut_seconds,
        api_seconds,
        wall_seconds,
        review_encoder,
        is_hardware_encoder,
        fatal_error: batch.fatal_error.clone(),
        candidates,
    }
}

/// Decides whether a reviewed candidate should be emitted in `events[]` (used by `compare_results.py`).
///
/// - Cloud `Confirmed` => emitted as `confirmed` (`Made`)
/// - Cloud `Rejected` => excluded from `events[]` (vetoed false positive; retained in `aiDecision.candidates`)
/// - Cloud `Review` => excluded unless `emit_ambiguous` is true
/// - Cloud `FallbackLocal` => restores exact on-device rule (`Made` emitted; `Ambiguous` emitted iff `emit_ambiguous`)
/// - Cloud `Error` (only when `--ai-no-fallback`) => excluded
pub fn should_emit_reviewed_event(item: &CandidateReviewOutcome, emit_ambiguous: bool) -> bool {
    match item.cloud_status {
        GoalDecisionStatus::Confirmed => true,
        GoalDecisionStatus::Review => emit_ambiguous,
        GoalDecisionStatus::Rejected | GoalDecisionStatus::Error => false,
        GoalDecisionStatus::FallbackLocal => match item.final_verdict {
            GoalVerdict::Made => true,
            GoalVerdict::Ambiguous => emit_ambiguous,
            GoalVerdict::Missed => false,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ffmpeg;

    #[test]
    fn resolve_api_key_supports_explicit_file_and_keyless_custom_openai() {
        let key = resolve_api_key(GoalDecisionProvider::Gemini, Some("  g-123  "), None, None)
            .expect("explicit key");
        assert_eq!(key, "g-123");

        let tmp = TempDirGuard::new("cliphoop_key_test").unwrap();
        let kf = tmp.path().join("key.txt");
        std::fs::write(&kf, "  file-secret \n").unwrap();
        let from_file =
            resolve_api_key(GoalDecisionProvider::OpenAi, None, Some(&kf), None).expect("file key");
        assert_eq!(from_file, "file-secret");

        // Custom OpenAI-compatible base URL allows keyless local VLM servers
        let keyless = resolve_api_key(
            GoalDecisionProvider::OpenAi,
            None,
            None,
            Some("http://127.0.0.1:11434/v1"),
        )
        .expect("custom base url allows empty key");
        assert!(keyless.is_empty());
    }

    #[test]
    fn review_vf_builders_match_roi_and_full_specs() {
        let far_rim = Rect::new(0.4497, 0.3506, 0.0276, 0.0125);
        let roi_plan = ReviewClipPlan::build(
            10.0,
            60.0,
            3.0,
            3.0,
            Some(far_rim),
            1920,
            1080,
            Some(30.0),
            0.06,
            1080,
            false,
            false,
        );
        let vf_roi = build_review_video_vf(&roi_plan, true);
        assert!(vf_roi.starts_with("hflip,vflip,crop=486:486:"));
        assert!(vf_roi.contains("scale=720:720:flags=lanczos"));
        assert!(vf_roi.ends_with("setpts=2*PTS"));

        let vf_frames = build_review_frames_vf(&roi_plan, false, 6);
        assert!(vf_frames.starts_with("crop=486:486:"));
        assert!(vf_frames.contains("scale=720:720:flags=lanczos"));
        assert!(vf_frames.contains("fps="));
    }

    #[test]
    fn synthetic_ffmpeg_extracts_decision_review_clip_and_keyframes() {
        if ffmpeg::ffmpeg_version().is_none() {
            return;
        }
        let tmp = TempDirGuard::new("cliphoop_decision_synth").unwrap();
        let synth = tmp.path().join("synth.mp4");
        let status = Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc=duration=6:size=640x360:rate=30",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
            ])
            .arg(&synth)
            .status()
            .expect("spawn ffmpeg synth");
        assert!(status.success());

        let plan = ReviewClipPlan::build(
            3.0,
            6.0,
            3.0,
            3.0,
            None,
            640,
            360,
            Some(30.0),
            0.06,
            1080,
            false,
            false,
        );

        let encoder = probe_best_h264_encoder(false);
        let clip_out = tmp.path().join("review.mp4");
        let clip_media = extract_review_video_clip(
            &synth,
            &plan,
            false,
            HwAccelMode::Auto,
            &encoder,
            2,
            &clip_out,
        )
        .expect("review mp4");
        assert_eq!(clip_media.kind(), GoalDecisionMediaKind::VideoClip);
        assert!(clip_media.total_bytes() > 500);

        let frames_dir = tmp.path().join("frames");
        let frames_media = extract_review_keyframe_sequence(
            &synth,
            &plan,
            false,
            HwAccelMode::Auto,
            6,
            2,
            &frames_dir,
        )
        .expect("review keyframes");
        match frames_media {
            GoalDecisionMedia::KeyframeSequence { frames, mime_type } => {
                assert_eq!(mime_type, "image/jpeg");
                assert_eq!(frames.len(), 6);
                assert!(frames.iter().all(|f| f.starts_with(&[0xFF, 0xD8])));
            }
            other => panic!("expected keyframe sequence, got {:?}", other.kind()),
        }
    }

    #[test]
    fn reviewed_event_emission_matches_compare_results_and_fallback_policy() {
        let mk = |cloud_status, final_verdict, local_verdict, fallback| CandidateReviewOutcome {
            candidate: GoalCandidate {
                index: 1,
                timestamp: 12.5,
                confidence: 0.85,
                distance: 0.03,
                rim_box: None,
                local_verdict,
                local_evidence: None,
            },
            review_mode: GoalDecisionReviewMode::Full1_5x,
            cloud_status,
            final_verdict,
            answer: None,
            cached: false,
            fallback_to_local: fallback,
            error: None,
        };

        // Cloud confirmed -> always emitted
        assert!(should_emit_reviewed_event(
            &mk(
                GoalDecisionStatus::Confirmed,
                GoalVerdict::Made,
                GoalVerdict::Ambiguous,
                false
            ),
            false
        ));
        // Cloud vetoed false positive -> excluded from events[]
        assert!(!should_emit_reviewed_event(
            &mk(
                GoalDecisionStatus::Rejected,
                GoalVerdict::Missed,
                GoalVerdict::Made,
                false
            ),
            true
        ));
        // Cloud review -> emitted only when --emit-ambiguous
        let rev = mk(
            GoalDecisionStatus::Review,
            GoalVerdict::Ambiguous,
            GoalVerdict::Made,
            false,
        );
        assert!(!should_emit_reviewed_event(&rev, false));
        assert!(should_emit_reviewed_event(&rev, true));
        // Fallback to local Made -> preserved in events[]
        assert!(should_emit_reviewed_event(
            &mk(
                GoalDecisionStatus::FallbackLocal,
                GoalVerdict::Made,
                GoalVerdict::Made,
                true
            ),
            false
        ));
        // Fallback to local Ambiguous -> honors --emit-ambiguous
        let fb_amb = mk(
            GoalDecisionStatus::FallbackLocal,
            GoalVerdict::Ambiguous,
            GoalVerdict::Ambiguous,
            true,
        );
        assert!(!should_emit_reviewed_event(&fb_amb, false));
        assert!(should_emit_reviewed_event(&fb_amb, true));
    }
}
