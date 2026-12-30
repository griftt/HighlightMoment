use std::path::Path;

use cliphoop_core::goal_decision::GoalDecisionProvider;
use cliphoop_core::{probe_execution_providers, CameraMode, EpInfo, ExecutionProviderKind, VideoMetadata};
use serde::Serialize;

use crate::ffmpeg::probe_video;

// Empirical throughput baselines aligned with highlightmoment-cli benchmarks
const HW_INFERENCE_FPS_1080P: f64 = 53.0;
const HW_INFERENCE_FPS_4K: f64 = 38.0;
const CPU_SPEED_MULTIPLIER: f64 = 0.35;
const DYNAMIC_MODE_TIME_MULTIPLIER: f64 = 1.25;
const DENSE_WINDOW_OVERHEAD_FACTOR: f64 = 1.12;

const DECISION_CANDIDATES_PER_HOUR_LOW: f64 = 230.0;
const DECISION_CANDIDATES_PER_HOUR_EXPECTED: f64 = 370.0;
const DECISION_CANDIDATES_PER_HOUR_HIGH: f64 = 514.0;
const DECISION_REVIEW_CLIP_SECONDS_1080P: f64 = 0.66;
const DECISION_REVIEW_CLIP_SECONDS_4K: f64 = 6.22;
const DECISION_FINAL_CLIP_SECONDS_1080P: f64 = 0.93;
const DECISION_FINAL_CLIP_SECONDS_4K: f64 = 9.10;
const DECISION_CLIP_BASELINE_WORKERS: f64 = 4.0;
const DECISION_CONFIRMED_FRACTION: f64 = 0.5;
const GEMINI_API_LOW_SECS: f64 = 4.0;
const GEMINI_API_EXPECTED_SECS: f64 = 12.0;
const GEMINI_API_HIGH_SECS: f64 = 18.0;
const OPENAI_API_LOW_SECS: f64 = 2.5;
const OPENAI_API_EXPECTED_SECS: f64 = 6.0;
const OPENAI_API_HIGH_SECS: f64 = 12.0;

const LOCAL_OVERHEAD_SECS: f64 = 3.0;
const DECISION_OVERHEAD_SECS: f64 = 12.0;
const LOCAL_RANGE_LOW: f64 = 0.8;
const LOCAL_RANGE_HIGH: f64 = 1.25;

#[derive(Debug, Clone)]
pub struct EstimateOptions {
    pub camera_mode: CameraMode,
    pub frame_skip: usize,
    pub start: Option<f64>,
    pub end: Option<f64>,
    pub requested_ep: ExecutionProviderKind,
    pub ai_decision: bool,
    pub ai_provider: GoalDecisionProvider,
    pub ai_concurrency: usize,
    pub clip_workers: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CandidateRangeEstimate {
    pub low: usize,
    pub expected: usize,
    pub high: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EstimateBreakdown {
    pub scan_seconds: f64,
    pub clip_seconds: f64,
    pub review_clip_seconds: f64,
    pub final_clip_seconds: f64,
    pub api_seconds: f64,
    pub overhead_seconds: f64,
    pub candidates: Option<CandidateRangeEstimate>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EstimateSummary {
    pub low_seconds: f64,
    pub expected_seconds: f64,
    pub high_seconds: f64,
    pub low_minutes: f64,
    pub expected_minutes: f64,
    pub high_minutes: f64,
    pub text: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EstimateVideoInfo {
    pub path: String,
    pub duration: f64,
    pub effective_duration: f64,
    pub width: usize,
    pub height: usize,
    pub fps: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EstimateConfigInfo {
    pub camera_mode: CameraMode,
    pub frame_skip: usize,
    pub start_time: Option<f64>,
    pub end_time: Option<f64>,
    pub ai_decision: bool,
    pub ai_provider: Option<&'static str>,
    pub ai_concurrency: usize,
    pub clip_workers: usize,
    pub requested_ep: &'static str,
    pub resolved_ep: &'static str,
    pub hardware_accelerated: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EstimateReport {
    pub schema_version: u32,
    pub video: EstimateVideoInfo,
    pub config: EstimateConfigInfo,
    pub estimate: EstimateSummary,
    pub breakdown: EstimateBreakdown,
    pub assumptions: Vec<String>,
}

fn round1(v: f64) -> f64 {
    (v * 10.0).round() / 10.0
}

fn format_duration_cn(seconds: f64) -> String {
    if seconds < 60.0 {
        format!("{} 秒", seconds.round() as u64)
    } else if seconds < 600.0 {
        format!("{:.1} 分钟", seconds / 60.0)
    } else {
        format!("{} 分钟", (seconds / 60.0).round() as u64)
    }
}

pub fn format_estimate_range_cn(low_seconds: f64, high_seconds: f64) -> String {
    let low = low_seconds.max(0.0);
    let high = high_seconds.max(low);
    if low < 60.0 && high < 60.0 {
        let lv = low.round() as u64;
        let hv = high.round() as u64;
        if lv == hv {
            return format!("约 {lv} 秒");
        }
        return format!("约 {lv}–{hv} 秒");
    }
    if low < 60.0 && high >= 60.0 {
        return format!("约 {}–{}", format_duration_cn(low), format_duration_cn(high));
    }
    if high < 600.0 {
        let lt = format!("{:.1}", low / 60.0);
        let ht = format!("{:.1}", high / 60.0);
        if lt == ht {
            return format!("约 {lt} 分钟");
        }
        return format!("约 {lt}–{ht} 分钟");
    }
    let lv = (low / 60.0).round() as u64;
    let hv = (high / 60.0).round() as u64;
    if lv == hv {
        return format!("约 {lv} 分钟");
    }
    format!("约 {lv}–{hv} 分钟")
}

/// Resolves the effective ONNX Execution Provider from user preference and probed EPs.
pub fn resolve_effective_ep(
    requested: ExecutionProviderKind,
    probed: &[EpInfo],
) -> (ExecutionProviderKind, bool) {
    let is_hw = |k: ExecutionProviderKind| {
        matches!(
            k,
            ExecutionProviderKind::CoreMl
                | ExecutionProviderKind::DirectMl
                | ExecutionProviderKind::Nnapi
        )
    };
    if requested != ExecutionProviderKind::Auto {
        let available = probed
            .iter()
            .any(|e| e.kind == requested && e.available);
        if available {
            return (requested, is_hw(requested));
        }
        return (ExecutionProviderKind::Cpu, false);
    }

    for preferred in [
        ExecutionProviderKind::CoreMl,
        ExecutionProviderKind::DirectMl,
        ExecutionProviderKind::Nnapi,
        ExecutionProviderKind::Xnnpack,
    ] {
        if probed.iter().any(|e| e.kind == preferred && e.available) {
            return (preferred, is_hw(preferred));
        }
    }
    (ExecutionProviderKind::Cpu, false)
}

fn resolution_blend(width: usize, height: usize) -> f64 {
    let pixels = (width.max(1) as f64) * (height.max(1) as f64);
    let full_hd = 1920.0 * 1080.0;
    let ratio = pixels / full_hd;
    ((ratio - 1.0) / 3.0).clamp(0.0, 1.0)
}

fn interpolate(low_res: f64, high_res: f64, blend: f64) -> f64 {
    low_res + (high_res - low_res) * blend
}

/// Pure deterministic time estimation from probed video metadata & execution providers.
pub fn compute_estimate(
    video_path: &Path,
    meta: &VideoMetadata,
    probed_eps: &[EpInfo],
    opts: &EstimateOptions,
) -> Result<EstimateReport, String> {
    if !meta.duration.is_finite() || meta.duration <= 0.0 {
        return Err(format!(
            "video duration must be positive, got {}",
            meta.duration
        ));
    }
    let start = opts.start.unwrap_or(0.0);
    if !start.is_finite() || start < 0.0 || start >= meta.duration {
        return Err(format!(
            "invalid --start {start}s for video duration {:.3}s",
            meta.duration
        ));
    }
    let end = opts.end.unwrap_or(meta.duration).min(meta.duration);
    if !end.is_finite() || end <= start {
        return Err(format!(
            "invalid time range: start={start:.3}s end={end:.3}s"
        ));
    }
    let effective_duration = end - start;
    let frame_skip = opts.frame_skip.max(1);
    let concurrency = opts.ai_concurrency.max(1);
    let clip_workers = opts.clip_workers.max(1);

    let (resolved_ep, hw_accel) = resolve_effective_ep(opts.requested_ep, probed_eps);
    let blend = resolution_blend(meta.width, meta.height);

    let base_infer_fps = interpolate(HW_INFERENCE_FPS_1080P, HW_INFERENCE_FPS_4K, blend);
    let ep_multiplier = match resolved_ep {
        ExecutionProviderKind::CoreMl
        | ExecutionProviderKind::DirectMl
        | ExecutionProviderKind::Nnapi => 1.0,
        ExecutionProviderKind::Xnnpack => 0.55,
        _ => CPU_SPEED_MULTIPLIER,
    };
    let effective_infer_fps = (base_infer_fps * ep_multiplier).max(4.0);

    let source_fps = if meta.fps.is_finite() && meta.fps > 1.0 {
        meta.fps.min(30.0)
    } else {
        30.0
    };
    let sampled_fps = source_fps.min(30.0 / frame_skip as f64) * DENSE_WINDOW_OVERHEAD_FACTOR;
    let mode_multiplier = match opts.camera_mode {
        CameraMode::Fixed => 1.0,
        CameraMode::Dynamic => DYNAMIC_MODE_TIME_MULTIPLIER,
    };
    let scan_seconds = (effective_duration * sampled_fps / effective_infer_fps) * mode_multiplier;

    let (low_seconds, expected_seconds, high_seconds, breakdown, mut assumptions) =
        if opts.ai_decision {
            let hours = effective_duration / 3600.0;
            let cand_low = (hours * DECISION_CANDIDATES_PER_HOUR_LOW).round() as usize;
            let cand_expected = (hours * DECISION_CANDIDATES_PER_HOUR_EXPECTED).round() as usize;
            let cand_high = (hours * DECISION_CANDIDATES_PER_HOUR_HIGH).round() as usize;

            let worker_scale = (DECISION_CLIP_BASELINE_WORKERS / clip_workers as f64).sqrt();
            let review_clip_base = interpolate(
                DECISION_REVIEW_CLIP_SECONDS_1080P,
                DECISION_REVIEW_CLIP_SECONDS_4K,
                blend,
            );
            let provider_cut_scale = match opts.ai_provider {
                GoalDecisionProvider::Gemini => 1.0,
                GoalDecisionProvider::OpenAi => 0.65,
            };
            let review_clip_per_cand = review_clip_base * worker_scale * provider_cut_scale;
            let final_clip_per_cand = interpolate(
                DECISION_FINAL_CLIP_SECONDS_1080P,
                DECISION_FINAL_CLIP_SECONDS_4K,
                blend,
            ) * worker_scale;
            let clip_per_cand =
                review_clip_per_cand + DECISION_CONFIRMED_FRACTION * final_clip_per_cand;

            let (api_low, api_exp, api_high) = match opts.ai_provider {
                GoalDecisionProvider::Gemini => (
                    GEMINI_API_LOW_SECS / concurrency as f64,
                    GEMINI_API_EXPECTED_SECS / concurrency as f64,
                    GEMINI_API_HIGH_SECS / concurrency as f64,
                ),
                GoalDecisionProvider::OpenAi => (
                    OPENAI_API_LOW_SECS / concurrency as f64,
                    OPENAI_API_EXPECTED_SECS / concurrency as f64,
                    OPENAI_API_HIGH_SECS / concurrency as f64,
                ),
            };
            let overhead = DECISION_OVERHEAD_SECS;

            let low = overhead
                + scan_seconds * LOCAL_RANGE_LOW
                + cand_low as f64 * (clip_per_cand + api_low);
            let expected = overhead
                + scan_seconds
                + cand_expected as f64 * (clip_per_cand + api_exp);
            let high = overhead
                + scan_seconds * LOCAL_RANGE_HIGH
                + cand_high as f64 * (clip_per_cand + api_high);

            let review_secs = cand_expected as f64 * review_clip_per_cand;
            let final_secs =
                cand_expected as f64 * DECISION_CONFIRMED_FRACTION * final_clip_per_cand;
            let api_secs = cand_expected as f64 * api_exp;

            let breakdown = EstimateBreakdown {
                scan_seconds: round1(scan_seconds),
                clip_seconds: round1(review_secs + final_secs),
                review_clip_seconds: round1(review_secs),
                final_clip_seconds: round1(final_secs),
                api_seconds: round1(api_secs),
                overhead_seconds: round1(overhead),
                candidates: Some(CandidateRangeEstimate {
                    low: cand_low,
                    expected: cand_expected,
                    high: cand_high,
                }),
            };
            let assumptions = vec![
                format!(
                    "按 {}×{} @ {:.1}fps、EP={}（预计吞吐 {:.1} 帧/秒）估算端侧候选扫描",
                    meta.width,
                    meta.height,
                    source_fps,
                    resolved_ep.as_str(),
                    effective_infer_fps
                ),
                format!(
                    "候选密度按 230–514 个/小时估算（本段预计 {}–{} 个候选，预期 {} 个），已计入送审切片与确认切片耗时",
                    cand_low, cand_high, cand_expected
                ),
                format!(
                    "云端复核（{}）按并发 {} 估算，命中本地缓存可显著缩短",
                    opts.ai_provider.as_str(),
                    concurrency
                ),
                "实际耗时受硬件、分辨率、候选密度、确认率与网络波动影响".to_string(),
            ];
            (low, expected, high, breakdown, assumptions)
        } else {
            let overhead = LOCAL_OVERHEAD_SECS;
            let low = overhead + scan_seconds * LOCAL_RANGE_LOW;
            let expected = overhead + scan_seconds;
            let high = overhead + scan_seconds * LOCAL_RANGE_HIGH;
            let breakdown = EstimateBreakdown {
                scan_seconds: round1(scan_seconds),
                clip_seconds: 0.0,
                review_clip_seconds: 0.0,
                final_clip_seconds: 0.0,
                api_seconds: 0.0,
                overhead_seconds: round1(overhead),
                candidates: None,
            };
            let assumptions = vec![
                format!(
                    "本地纯端侧模式按 {}×{} @ {:.1}fps、EP={}（预计吞吐 {:.1} 帧/秒）、frame-skip={} 估算",
                    meta.width,
                    meta.height,
                    source_fps,
                    resolved_ep.as_str(),
                    effective_infer_fps,
                    frame_skip
                ),
                "实际耗时受硬件算力、解码器加速、篮筐校准与稠密触发比例影响".to_string(),
            ];
            (low, expected, high, breakdown, assumptions)
        };

    if opts.camera_mode == CameraMode::Dynamic {
        assumptions.push("动态机位（dynamic）每帧追踪篮筐，扫描耗时按固定机位约 1.25× 估算".to_string());
    }

    Ok(EstimateReport {
        schema_version: 1,
        video: EstimateVideoInfo {
            path: video_path.display().to_string(),
            duration: round1(meta.duration),
            effective_duration: round1(effective_duration),
            width: meta.width,
            height: meta.height,
            fps: round1(meta.fps),
        },
        config: EstimateConfigInfo {
            camera_mode: opts.camera_mode,
            frame_skip,
            start_time: opts.start,
            end_time: opts.end,
            ai_decision: opts.ai_decision,
            ai_provider: opts.ai_decision.then_some(opts.ai_provider.as_str()),
            ai_concurrency: concurrency,
            clip_workers,
            requested_ep: opts.requested_ep.as_str(),
            resolved_ep: resolved_ep.as_str(),
            hardware_accelerated: hw_accel,
        },
        estimate: EstimateSummary {
            low_seconds: round1(low_seconds),
            expected_seconds: round1(expected_seconds),
            high_seconds: round1(high_seconds),
            low_minutes: round1(low_seconds / 60.0),
            expected_minutes: round1(expected_seconds / 60.0),
            high_minutes: round1(high_seconds / 60.0),
            text: format_estimate_range_cn(low_seconds, high_seconds),
        },
        breakdown,
        assumptions,
    })
}

pub fn run_estimate(video_path: &Path, opts: &EstimateOptions) -> Result<EstimateReport, String> {
    if !video_path.is_file() {
        return Err(format!("video not found: {}", video_path.display()));
    }
    let meta = probe_video(video_path).map_err(|e| e.to_string())?;
    let eps = probe_execution_providers();
    compute_estimate(video_path, &meta, &eps, opts)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mock_eps(coreml_avail: bool) -> Vec<EpInfo> {
        vec![
            EpInfo {
                kind: ExecutionProviderKind::CoreMl,
                name: "CoreML".to_string(),
                compiled: coreml_avail,
                available: coreml_avail,
            },
            EpInfo {
                kind: ExecutionProviderKind::Cpu,
                name: "CPU".to_string(),
                compiled: true,
                available: true,
            },
        ]
    }

    #[test]
    fn formats_chinese_duration_ranges_cleanly() {
        assert_eq!(format_estimate_range_cn(12.0, 18.0), "约 12–18 秒");
        assert_eq!(format_estimate_range_cn(45.0, 75.0), "约 45 秒–1.2 分钟");
        assert_eq!(format_estimate_range_cn(120.0, 210.0), "约 2.0–3.5 分钟");
        assert_eq!(format_estimate_range_cn(1800.0, 2640.0), "约 30–44 分钟");
    }

    #[test]
    fn estimate_scales_with_ep_camera_mode_and_ai_decision() {
        let meta = VideoMetadata {
            width: 1920,
            height: 1080,
            fps: 30.0,
            duration: 1800.0, // 30 minutes
        };
        let path = Path::new("game.mp4");

        let local_hw = compute_estimate(
            path,
            &meta,
            &mock_eps(true),
            &EstimateOptions {
                camera_mode: CameraMode::Fixed,
                frame_skip: 3,
                start: None,
                end: None,
                requested_ep: ExecutionProviderKind::Auto,
                ai_decision: false,
                ai_provider: GoalDecisionProvider::Gemini,
                ai_concurrency: 4,
                clip_workers: 4,
            },
        )
        .unwrap();
        assert_eq!(local_hw.config.resolved_ep, "coreml");
        assert!(local_hw.config.hardware_accelerated);
        assert!(local_hw.breakdown.candidates.is_none());

        let local_cpu = compute_estimate(
            path,
            &meta,
            &mock_eps(false),
            &EstimateOptions {
                camera_mode: CameraMode::Fixed,
                frame_skip: 3,
                start: None,
                end: None,
                requested_ep: ExecutionProviderKind::Auto,
                ai_decision: false,
                ai_provider: GoalDecisionProvider::Gemini,
                ai_concurrency: 4,
                clip_workers: 4,
            },
        )
        .unwrap();
        assert_eq!(local_cpu.config.resolved_ep, "cpu");
        assert!(
            local_cpu.estimate.expected_seconds > local_hw.estimate.expected_seconds * 2.0,
            "CPU estimate should be substantially slower than CoreML"
        );

        let dynamic_hw = compute_estimate(
            path,
            &meta,
            &mock_eps(true),
            &EstimateOptions {
                camera_mode: CameraMode::Dynamic,
                frame_skip: 3,
                start: None,
                end: None,
                requested_ep: ExecutionProviderKind::Auto,
                ai_decision: false,
                ai_provider: GoalDecisionProvider::Gemini,
                ai_concurrency: 4,
                clip_workers: 4,
            },
        )
        .unwrap();
        assert!(dynamic_hw.estimate.expected_seconds > local_hw.estimate.expected_seconds);

        let ai_hw = compute_estimate(
            path,
            &meta,
            &mock_eps(true),
            &EstimateOptions {
                camera_mode: CameraMode::Fixed,
                frame_skip: 3,
                start: None,
                end: None,
                requested_ep: ExecutionProviderKind::Auto,
                ai_decision: true,
                ai_provider: GoalDecisionProvider::Gemini,
                ai_concurrency: 4,
                clip_workers: 4,
            },
        )
        .unwrap();
        let cands = ai_hw
            .breakdown
            .candidates
            .as_ref()
            .expect("AI mode returns candidate range");
        assert!(cands.low < cands.expected && cands.expected < cands.high);
        assert!(ai_hw.estimate.expected_seconds > local_hw.estimate.expected_seconds);
        assert!(ai_hw.estimate.text.starts_with("约 "));
    }

    #[test]
    fn estimate_validates_time_range() {
        let meta = VideoMetadata {
            width: 1280,
            height: 720,
            fps: 30.0,
            duration: 60.0,
        };
        let err = compute_estimate(
            Path::new("game.mp4"),
            &meta,
            &mock_eps(true),
            &EstimateOptions {
                camera_mode: CameraMode::Fixed,
                frame_skip: 3,
                start: Some(40.0),
                end: Some(20.0),
                requested_ep: ExecutionProviderKind::Auto,
                ai_decision: false,
                ai_provider: GoalDecisionProvider::Gemini,
                ai_concurrency: 4,
                clip_workers: 4,
            },
        );
        assert!(err.is_err());
    }
}
