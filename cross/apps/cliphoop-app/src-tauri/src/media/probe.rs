use std::path::Path;
use std::process::{Command, Stdio};

use serde::Deserialize;

use crate::media::locator::preferred_hwaccel;
use crate::media::types::MediaProbeResult;

#[derive(Debug, Deserialize)]
struct FfprobeOutput {
    #[serde(default)]
    streams: Vec<FfprobeStream>,
    format: Option<FfprobeFormat>,
}

#[derive(Debug, Deserialize)]
struct FfprobeFormat {
    duration: Option<String>,
}

#[derive(Debug, Deserialize)]
struct FfprobeStream {
    codec_type: Option<String>,
    codec_name: Option<String>,
    width: Option<u32>,
    height: Option<u32>,
    avg_frame_rate: Option<String>,
    r_frame_rate: Option<String>,
    duration: Option<String>,
    tags: Option<FfprobeTags>,
    #[serde(default)]
    side_data_list: Vec<FfprobeSideData>,
}

#[derive(Debug, Deserialize)]
struct FfprobeTags {
    rotate: Option<String>,
}

#[derive(Debug, Deserialize)]
struct FfprobeSideData {
    rotation: Option<i32>,
}

fn parse_rational_fps(raw: Option<&str>) -> Option<f64> {
    let text = raw?.trim();
    if text.is_empty() || text == "0/0" {
        return None;
    }
    if let Some((num_str, den_str)) = text.split_once('/') {
        let num: f64 = num_str.parse().ok()?;
        let den: f64 = den_str.parse().ok()?;
        if den > 0.0 && num > 0.0 {
            return Some((num / den * 1000.0).round() / 1000.0);
        }
        return None;
    }
    let parsed: f64 = text.parse().ok()?;
    (parsed > 0.0).then_some(parsed)
}

fn normalize_rotation_deg(raw: i32) -> i32 {
    raw.rem_euclid(360)
}

fn extract_rotation_deg(stream: &FfprobeStream) -> i32 {
    if let Some(tag_rot) = stream
        .tags
        .as_ref()
        .and_then(|t| t.rotate.as_deref())
        .and_then(|s| s.trim().parse::<i32>().ok())
    {
        return normalize_rotation_deg(tag_rot);
    }

    for sd in &stream.side_data_list {
        if let Some(rot) = sd.rotation {
            return normalize_rotation_deg(rot);
        }
    }

    0
}

pub fn probe_media(ffprobe_bin: &Path, media_path: &Path) -> Result<MediaProbeResult, String> {
    if !media_path.exists() {
        return Err(format!("Media file does not exist: {}", media_path.display()));
    }

    let output = Command::new(ffprobe_bin)
        .args([
            "-v",
            "error",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
        ])
        .arg(media_path)
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("Failed to spawn ffprobe: {e}"))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!("ffprobe failed: {}", stderr.trim()));
    }

    let parsed: FfprobeOutput = serde_json::from_slice(&output.stdout)
        .map_err(|e| format!("Failed to parse ffprobe JSON: {e}"))?;

    let video_stream = parsed
        .streams
        .iter()
        .find(|s| s.codec_type.as_deref() == Some("video"))
        .ok_or_else(|| "No video stream found in media file".to_string())?;

    let audio_stream = parsed
        .streams
        .iter()
        .find(|s| s.codec_type.as_deref() == Some("audio"));

    let width = video_stream.width.unwrap_or(0);
    let height = video_stream.height.unwrap_or(0);
    let fps = parse_rational_fps(video_stream.avg_frame_rate.as_deref())
        .or_else(|| parse_rational_fps(video_stream.r_frame_rate.as_deref()))
        .unwrap_or(30.0);

    let duration_sec = parsed
        .format
        .as_ref()
        .and_then(|f| f.duration.as_deref())
        .and_then(|d| d.parse::<f64>().ok())
        .or_else(|| {
            video_stream
                .duration
                .as_deref()
                .and_then(|d| d.parse::<f64>().ok())
        })
        .unwrap_or(0.0);

    let rotation_deg = extract_rotation_deg(video_stream);
    let file_name = media_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("video.mp4")
        .to_string();

    Ok(MediaProbeResult {
        path: media_path.display().to_string(),
        file_name,
        width,
        height,
        fps,
        duration_sec,
        rotation_deg,
        has_audio: audio_stream.is_some(),
        audio_codec: audio_stream.and_then(|s| s.codec_name.clone()),
        video_codec: video_stream.codec_name.clone(),
        hwaccel_preferred: preferred_hwaccel().map(str::to_string),
    })
}
