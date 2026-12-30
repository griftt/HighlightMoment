use std::path::Path;
use std::process::{Command, Stdio};

use base64::{engine::general_purpose::STANDARD as BASE64, Engine};

use crate::media::locator::{preferred_hwaccel, FfmpegBinaries};
use crate::media::probe::probe_media;
use crate::media::types::{
    ExtractedAudioClip, ExtractedFrame, FrameFormat, DEFAULT_FFMPEG_THREADS,
};

fn compute_scaled_dimensions(src_w: u32, src_h: u32, max_width: u32) -> (u32, u32) {
    if src_w == 0 || src_h == 0 {
        let w = max_width.max(320) & !1;
        let h = ((w as f64 * 9.0 / 16.0).round() as u32) & !1;
        return (w, h.max(2));
    }
    if max_width == 0 || src_w <= max_width {
        return ((src_w & !1).max(2), (src_h & !1).max(2));
    }
    let out_w = (max_width & !1).max(2);
    let out_h = (((src_h as f64) * (out_w as f64) / (src_w as f64)).round() as u32) & !1;
    (out_w, out_h.max(2))
}

fn run_single_frame_command(
    ffmpeg_bin: &Path,
    media_path: &Path,
    timestamp_sec: f64,
    out_w: u32,
    out_h: u32,
    format: FrameFormat,
    hwaccel: Option<&str>,
) -> Result<Vec<u8>, String> {
    let mut cmd = Command::new(ffmpeg_bin);
    cmd.args([
        "-hide_banner",
        "-v",
        "error",
        "-threads",
        &DEFAULT_FFMPEG_THREADS.to_string(),
    ]);

    if let Some(accel) = hwaccel {
        cmd.args(["-hwaccel", accel]);
    }

    let safe_ts = timestamp_sec.max(0.0);
    cmd.args(["-ss", &format!("{safe_ts:.3}"), "-i"])
        .arg(media_path)
        .args(["-frames:v", "1", "-an", "-sn"]);

    let scale_filter = format!("scale={out_w}:{out_h}:flags=fast_bilinear");
    cmd.args(["-vf", &scale_filter]);

    match format {
        FrameFormat::Jpeg => {
            cmd.args(["-f", "image2pipe", "-vcodec", "mjpeg", "-q:v", "4", "pipe:1"]);
        }
        FrameFormat::Webp => {
            cmd.args(["-f", "image2pipe", "-vcodec", "libwebp", "-quality", "80", "pipe:1"]);
        }
        FrameFormat::Rgba => {
            cmd.args(["-f", "rawvideo", "-pix_fmt", "rgba", "pipe:1"]);
        }
    }

    let output = cmd
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("Failed to spawn ffmpeg frame extractor: {e}"))?;

    if !output.status.success() || output.stdout.is_empty() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!("ffmpeg single frame extract failed: {}", stderr.trim()));
    }

    Ok(output.stdout)
}

pub fn extract_single_frame(
    binaries: &FfmpegBinaries,
    media_path: &Path,
    timestamp_sec: f64,
    max_width: u32,
    format: FrameFormat,
    frame_index: u32,
) -> Result<ExtractedFrame, String> {
    let meta = probe_media(&binaries.ffprobe, media_path)?;
    let (eff_w, eff_h) = if meta.rotation_deg == 90 || meta.rotation_deg == 270 {
        (meta.height, meta.width)
    } else {
        (meta.width, meta.height)
    };
    let (out_w, out_h) = compute_scaled_dimensions(eff_w, eff_h, max_width);
    let clamped_ts = if meta.duration_sec > 0.05 {
        timestamp_sec.clamp(0.0, (meta.duration_sec - 0.04).max(0.0))
    } else {
        0.0
    };

    let hw = preferred_hwaccel();
    let (bytes, used_hwaccel) = if let Some(accel) = hw {
        match run_single_frame_command(
            &binaries.ffmpeg,
            media_path,
            clamped_ts,
            out_w,
            out_h,
            format,
            Some(accel),
        ) {
            Ok(data) => (data, true),
            Err(_) => {
                let cpu_data = run_single_frame_command(
                    &binaries.ffmpeg,
                    media_path,
                    clamped_ts,
                    out_w,
                    out_h,
                    format,
                    None,
                )?;
                (cpu_data, false)
            }
        }
    } else {
        let cpu_data = run_single_frame_command(
            &binaries.ffmpeg,
            media_path,
            clamped_ts,
            out_w,
            out_h,
            format,
            None,
        )?;
        (cpu_data, false)
    };

    Ok(ExtractedFrame {
        timestamp_sec: clamped_ts,
        width: out_w,
        height: out_h,
        format,
        data_base64: BASE64.encode(&bytes),
        frame_index,
        used_hwaccel,
    })
}

pub fn extract_candidate_frames(
    binaries: &FfmpegBinaries,
    media_path: &Path,
    count: u32,
    max_width: u32,
    format: FrameFormat,
) -> Result<Vec<ExtractedFrame>, String> {
    let meta = probe_media(&binaries.ffprobe, media_path)?;
    let frame_count = count.clamp(1, 32);
    let duration = meta.duration_sec.max(0.2);

    let mut frames = Vec::with_capacity(frame_count as usize);
    for idx in 0..frame_count {
        let ratio = (idx as f64 + 0.5) / (frame_count as f64);
        let ts = (duration * ratio).clamp(0.0, (duration - 0.04).max(0.0));
        let frame = extract_single_frame(binaries, media_path, ts, max_width, format, idx)?;
        frames.push(frame);
    }

    Ok(frames)
}

pub fn extract_audio_clip(
    ffmpeg_bin: &Path,
    media_path: &Path,
    start_sec: f64,
    duration_sec: f64,
) -> Result<ExtractedAudioClip, String> {
    let safe_start = start_sec.max(0.0);
    let safe_dur = duration_sec.clamp(0.1, 120.0);

    let output = Command::new(ffmpeg_bin)
        .args([
            "-hide_banner",
            "-v",
            "error",
            "-threads",
            &DEFAULT_FFMPEG_THREADS.to_string(),
            "-ss",
            &format!("{safe_start:.3}"),
            "-t",
            &format!("{safe_dur:.3}"),
            "-i",
        ])
        .arg(media_path)
        .args([
            "-vn",
            "-ac",
            "2",
            "-ar",
            "44100",
            "-f",
            "wav",
            "pipe:1",
        ])
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("Failed to spawn ffmpeg audio extractor: {e}"))?;

    if !output.status.success() || output.stdout.is_empty() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!("ffmpeg audio extract failed: {}", stderr.trim()));
    }

    Ok(ExtractedAudioClip {
        start_sec: safe_start,
        duration_sec: safe_dur,
        mime_type: "audio/wav".to_string(),
        data_base64: BASE64.encode(&output.stdout),
    })
}
