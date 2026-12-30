use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Instant;

use cliphoop_core::{
    compute_vertical_9x16_framing, plan_merge_segments, HighlightClip, Rect, Size,
};
use serde::{Deserialize, Serialize};

use crate::ffmpeg::{probe_video, HwAccelMode};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum MergeAspect {
    Original,
    Vertical9x16,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EncoderProbeResult {
    pub encoder: String,
    pub is_hardware: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipExportReport {
    pub input: String,
    pub output: String,
    pub start_sec: f64,
    pub duration_sec: f64,
    pub rotate180: bool,
    pub stream_copy: bool,
    pub elapsed_seconds: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MergeClipSpecItem {
    pub source_path: String,
    pub start_sec: f64,
    pub end_sec: f64,
    #[serde(default)]
    pub rim_anchor_x: Option<f64>,
    #[serde(default)]
    pub rim_anchor_y: Option<f64>,
    #[serde(default)]
    pub rim_box: Option<Rect>,
    #[serde(default)]
    pub rotate180: bool,
    #[serde(default)]
    pub session_name: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MergeExportReport {
    pub output: String,
    pub aspect: MergeAspect,
    pub input_clip_count: usize,
    pub planned_segment_count: usize,
    pub overlap_count: usize,
    pub estimated_duration_sec: f64,
    pub encoder: String,
    pub is_hardware_encoder: bool,
    pub elapsed_seconds: f64,
}

fn candidate_h264_encoders() -> &'static [&'static str] {
    #[cfg(target_os = "macos")]
    {
        &["h264_videotoolbox", "libx264"]
    }
    #[cfg(target_os = "windows")]
    {
        &["h264_nvenc", "h264_qsv", "h264_amf", "libx264"]
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        &["libx264"]
    }
}

fn encoder_listed(encoder_name: &str) -> bool {
    let output = Command::new("ffmpeg")
        .args(["-hide_banner", "-encoders"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output();
    match output {
        Ok(out) if out.status.success() => {
            String::from_utf8_lossy(&out.stdout).contains(encoder_name)
        }
        _ => false,
    }
}

fn encoder_smoke_test(encoder_name: &str) -> bool {
    let status = Command::new("ffmpeg")
        .args([
            "-hide_banner",
            "-v",
            "error",
            "-threads",
            "2",
            "-f",
            "lavfi",
            "-i",
            "color=c=black:s=128x128:d=0.04:r=25",
            "-frames:v",
            "1",
            "-c:v",
            encoder_name,
            "-pix_fmt",
            "yuv420p",
            "-f",
            "null",
            "-",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    matches!(status, Ok(s) if s.success())
}

/// Probes the best working H.264 encoder with a 1-frame lavfi smoke test and `libx264` fallback.
pub fn probe_best_h264_encoder(force_software: bool) -> EncoderProbeResult {
    if force_software {
        return EncoderProbeResult {
            encoder: "libx264".to_string(),
            is_hardware: false,
        };
    }
    for &candidate in candidate_h264_encoders() {
        if candidate == "libx264" {
            return EncoderProbeResult {
                encoder: "libx264".to_string(),
                is_hardware: false,
            };
        }
        if encoder_listed(candidate) && encoder_smoke_test(candidate) {
            return EncoderProbeResult {
                encoder: candidate.to_string(),
                is_hardware: true,
            };
        }
    }
    EncoderProbeResult {
        encoder: "libx264".to_string(),
        is_hardware: false,
    }
}

fn encoder_quality_args(encoder_name: &str) -> &'static [&'static str] {
    match encoder_name {
        "h264_videotoolbox" => &["-b:v", "6M", "-allow_sw", "1"],
        "h264_nvenc" => &["-preset", "p4", "-cq", "22", "-b:v", "0"],
        "h264_qsv" => &["-preset", "medium", "-global_quality", "22"],
        "h264_amf" => &["-quality", "balanced", "-rc", "cqp", "-qp_i", "22", "-qp_p", "22"],
        _ => &["-preset", "veryfast", "-crf", "21"],
    }
}

/// Exports a single lossless stream-copy clip (`-c copy`) with optional 180-degree rotation metadata.
pub fn export_lossless_clip(
    input: &Path,
    output: &Path,
    start_sec: f64,
    duration_sec: f64,
    rotate180: bool,
    ffmpeg_threads: usize,
) -> Result<ClipExportReport, String> {
    if !input.is_file() {
        return Err(format!("input video not found: {}", input.display()));
    }
    if duration_sec <= 0.05 {
        return Err("clip duration must be > 0.05s".to_string());
    }
    if let Some(parent) = output.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("failed to create output directory: {e}"))?;
        }
    }

    let started = Instant::now();
    let safe_start = start_sec.max(0.0);
    let threads = ffmpeg_threads.max(1).to_string();

    let mut cmd = Command::new("ffmpeg");
    cmd.args([
        "-hide_banner",
        "-y",
        "-v",
        "error",
        "-threads",
        &threads,
        "-ss",
        &format!("{safe_start:.3}"),
        "-t",
        &format!("{duration_sec:.3}"),
    ]);

    if rotate180 {
        // FFmpeg 6+/9 display matrix rotation metadata without re-encoding
        cmd.args(["-display_rotation:v:0", "180"]);
    }

    cmd.arg("-i")
        .arg(input)
        .args([
            "-c",
            "copy",
            "-avoid_negative_ts",
            "make_zero",
            "-movflags",
            "+faststart",
        ]);

    if rotate180 {
        cmd.args(["-metadata:s:v:0", "rotate=180"]);
    }

    cmd.arg(output)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped());

    let out = cmd
        .output()
        .map_err(|e| format!("failed to spawn ffmpeg clip export: {e}"))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        return Err(format!("ffmpeg clip export failed: {}", stderr.trim()));
    }

    Ok(ClipExportReport {
        input: input.display().to_string(),
        output: output.display().to_string(),
        start_sec: safe_start,
        duration_sec,
        rotate180,
        stream_copy: true,
        elapsed_seconds: started.elapsed().as_secs_f64(),
    })
}

fn build_segment_filter(
    src_w: usize,
    src_h: usize,
    aspect: MergeAspect,
    rim_box: Option<Rect>,
    rotate180: bool,
) -> String {
    let mut filters = Vec::new();
    if rotate180 {
        filters.push("hflip,vflip".to_string());
    }

    match aspect {
        MergeAspect::Vertical9x16 => {
            let framing = compute_vertical_9x16_framing(
                Size::new(src_w as f64, src_h as f64),
                rim_box,
            );
            if let Some(f) = framing {
                let crop = f.source_crop_rect();
                let cw = ((crop.width.floor() as usize) & !1).clamp(2, src_w.max(2));
                let ch = ((crop.height.floor() as usize) & !1).clamp(2, src_h.max(2));
                let max_x = src_w.saturating_sub(cw);
                let max_y = src_h.saturating_sub(ch);
                let cx = ((crop.x.round().clamp(0.0, max_x as f64)) as usize) & !1;
                let cy = ((crop.y.round().clamp(0.0, max_y as f64)) as usize) & !1;
                filters.push(format!("crop={cw}:{ch}:{cx}:{cy}"));
            }
            filters.push("scale=1080:1920:flags=lanczos".to_string());
            filters.push("setsar=1".to_string());
        }
        MergeAspect::Original => {
            let even_w = (src_w & !1).max(2);
            let even_h = (src_h & !1).max(2);
            if even_w != src_w || even_h != src_h {
                filters.push(format!("scale={even_w}:{even_h}"));
            }
            filters.push("setsar=1".to_string());
        }
    }

    filters.join(",")
}

fn has_audio_stream(path: &Path) -> bool {
    let output = Command::new("ffprobe")
        .args([
            "-v",
            "error",
            "-select_streams",
            "a:0",
            "-show_entries",
            "stream=codec_type",
            "-of",
            "csv=p=0",
        ])
        .arg(path)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output();
    match output {
        Ok(out) if out.status.success() => !String::from_utf8_lossy(&out.stdout).trim().is_empty(),
        _ => false,
    }
}

/// Merges multiple clips with overlap deduplication (`plan_merge_segments`),
/// optional 9:16 rim-anchored framing (`compute_vertical_9x16_framing`),
/// and hardware H.264 encoder auto-probe with `libx264` fallback.
pub fn export_merged_reel(
    spec_items: &[MergeClipSpecItem],
    output: &Path,
    aspect: MergeAspect,
    hwaccel: HwAccelMode,
    force_software_encoder: bool,
    ffmpeg_threads: usize,
) -> Result<MergeExportReport, String> {
    if spec_items.is_empty() {
        return Err("merge spec contains no clips".to_string());
    }
    if let Some(parent) = output.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("failed to create output directory: {e}"))?;
        }
    }

    let started = Instant::now();
    let default_lead = 4.0;

    // Convert CLI spec items into cliphoop-core HighlightClip records for plan_merge_segments
    let core_clips: Vec<HighlightClip> = spec_items
        .iter()
        .enumerate()
        .map(|(idx, item)| {
            let start = item.start_sec.max(0.0);
            let end = item.end_sec.max(start + 0.2);
            let duration = end - start;
            let lead = (duration * 0.6).clamp(0.1, duration);
            let goal = start + lead;
            let trail = (end - goal).max(0.0);
            let rim_box = item.rim_box.or_else(|| {
                item.rim_anchor_x.map(|rx| {
                    let ry = item.rim_anchor_y.unwrap_or(0.32);
                    Rect::new((rx - 0.04).clamp(0.0, 0.92), (ry - 0.03).clamp(0.0, 0.94), 0.08, 0.06)
                })
            });
            let mut clip = HighlightClip::new(
                format!("merge_clip_{idx:03}"),
                format!("Clip #{:02}", idx + 1),
                item.source_path.clone(),
                duration,
                start,
            );
            clip.session_name = item
                .session_name
                .clone()
                .unwrap_or_else(|| "MergedReel".to_string());
            clip.clip_number = Some(idx + 1);
            clip.source_video_path = Some(item.source_path.clone());
            clip.goal_timestamp = Some(goal);
            clip.lead_time = Some(lead);
            clip.trail_time = Some(trail);
            clip.rotate180 = item.rotate180;
            clip.rim_box = rim_box;
            clip
        })
        .collect();

    let plan = plan_merge_segments(&core_clips, default_lead, |p| Path::new(p).is_file());
    if plan.segments.is_empty() {
        return Err("merge planner produced zero segments".to_string());
    }

    let probe = probe_best_h264_encoder(force_software_encoder);
    let threads = ffmpeg_threads.max(1).to_string();

    // Try with probed encoder first; if hardware encoder fails mid-flight, retry with libx264.
    let run_encode = |encoder_name: &str, use_hwaccel: bool| -> Result<(), String> {
        let mut cmd = Command::new("ffmpeg");
        cmd.args(["-hide_banner", "-y", "-v", "error", "-threads", &threads]);
        if use_hwaccel {
            if let Some(hw) = hwaccel.resolve_arg() {
                cmd.args(["-hwaccel", hw]);
            }
        }

        let mut filter_parts: Vec<String> = Vec::new();
        let mut concat_inputs = String::new();
        let mut all_have_audio = true;

        for seg in &plan.segments {
            if !has_audio_stream(Path::new(&seg.asset_path)) {
                all_have_audio = false;
                break;
            }
        }

        for (idx, seg) in plan.segments.iter().enumerate() {
            let meta = probe_video(Path::new(&seg.asset_path)).map_err(|e| e.to_string())?;
            let vf = build_segment_filter(
                meta.width,
                meta.height,
                aspect,
                seg.rim_box,
                seg.apply_rotate180,
            );

            if seg.trim_start > 0.0 {
                cmd.args(["-ss", &format!("{:.3}", seg.trim_start)]);
            }
            if let Some(dur) = seg.trim_duration {
                cmd.args(["-t", &format!("{:.3}", dur.max(0.1))]);
            }
            cmd.arg("-i").arg(&seg.asset_path);

            filter_parts.push(format!("[{idx}:v]{vf},fps=30,format=yuv420p[v{idx}]"));
            if all_have_audio {
                filter_parts.push(format!("[{idx}:a]aresample=async=1:first_pts=0[a{idx}]"));
                concat_inputs.push_str(&format!("[v{idx}][a{idx}]"));
            } else {
                concat_inputs.push_str(&format!("[v{idx}]"));
            }
        }

        let n = plan.segments.len();
        if all_have_audio {
            filter_parts.push(format!("{concat_inputs}concat=n={n}:v=1:a=1[vout][aout]"));
        } else {
            filter_parts.push(format!("{concat_inputs}concat=n={n}:v=1:a=0[vout]"));
        }

        cmd.args(["-filter_complex", &filter_parts.join(";")]);
        cmd.args(["-map", "[vout]"]);
        if all_have_audio {
            cmd.args(["-map", "[aout]"]);
        }

        cmd.args(["-c:v", encoder_name]);
        cmd.args(encoder_quality_args(encoder_name));
        cmd.args(["-pix_fmt", "yuv420p", "-r", "30"]);
        if all_have_audio {
            cmd.args(["-c:a", "aac", "-b:a", "192k"]);
        } else {
            cmd.arg("-an");
        }
        cmd.args(["-movflags", "+faststart"])
            .arg(output)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped());

        let out = cmd
            .output()
            .map_err(|e| format!("failed to spawn ffmpeg merge: {e}"))?;
        if !out.status.success() {
            let stderr = String::from_utf8_lossy(&out.stderr);
            return Err(format!(
                "ffmpeg merge ({encoder_name}) failed: {}",
                stderr.trim()
            ));
        }
        Ok(())
    };

    let (active_encoder, is_hw) = match run_encode(&probe.encoder, true) {
        Ok(()) => (probe.encoder.clone(), probe.is_hardware),
        Err(first_err) if probe.is_hardware => {
            run_encode("libx264", false)
                .map_err(|e2| format!("{first_err}; libx264 fallback also failed: {e2}"))?;
            ("libx264".to_string(), false)
        }
        Err(err) => {
            // Retry without hwaccel decode if software encoder + hwaccel decode failed
            if hwaccel != HwAccelMode::None {
                run_encode(&probe.encoder, false)
                    .map_err(|e2| format!("{err}; CPU decode fallback also failed: {e2}"))?;
                (probe.encoder.clone(), probe.is_hardware)
            } else {
                return Err(err);
            }
        }
    };

    Ok(MergeExportReport {
        output: PathBuf::from(output).display().to_string(),
        aspect,
        input_clip_count: spec_items.len(),
        planned_segment_count: plan.segments.len(),
        overlap_count: plan.overlap_count,
        estimated_duration_sec: plan.estimated_duration,
        encoder: active_encoder,
        is_hardware_encoder: is_hw,
        elapsed_seconds: started.elapsed().as_secs_f64(),
    })
}
