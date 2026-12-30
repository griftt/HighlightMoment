use serde::{Deserialize, Serialize};

use crate::ipc::AspectRatio;

pub const DEFAULT_FFMPEG_THREADS: u32 = 4;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum FrameFormat {
    Jpeg,
    Webp,
    Rgba,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaProbeResult {
    pub path: String,
    pub file_name: String,
    pub width: u32,
    pub height: u32,
    pub fps: f64,
    pub duration_sec: f64,
    pub rotation_deg: i32,
    pub has_audio: bool,
    pub audio_codec: Option<String>,
    pub video_codec: Option<String>,
    pub hwaccel_preferred: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExtractedFrame {
    pub timestamp_sec: f64,
    pub width: u32,
    pub height: u32,
    pub format: FrameFormat,
    pub data_base64: String,
    pub frame_index: u32,
    pub used_hwaccel: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExtractedAudioClip {
    pub start_sec: f64,
    pub duration_sec: f64,
    pub mime_type: String,
    pub data_base64: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamControlRequest {
    pub stream_id: String,
    pub path: String,
    pub start_sec: f64,
    pub duration_sec: Option<f64>,
    pub fps: f64,
    pub playback_rate: f64,
    pub max_width: u32,
    pub format: FrameFormat,
    pub rotate_180: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamFramePayload {
    pub stream_id: String,
    pub seq: u64,
    pub timestamp_sec: f64,
    pub duration_sec: f64,
    pub width: u32,
    pub height: u32,
    pub format: FrameFormat,
    pub data_base64: String,
    pub eof: bool,
    pub used_hwaccel: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportSegmentSpec {
    pub source_path: String,
    pub start_sec: f64,
    pub end_sec: f64,
    pub rim_anchor_x: f64,
    pub rotate_180: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopExportJobSpec {
    pub job_id: String,
    pub session_id: String,
    pub segments: Vec<ExportSegmentSpec>,
    pub output_path: String,
    pub aspect_ratio: AspectRatio,
    pub prefer_stream_copy: bool,
    pub threads: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopExportOutcome {
    pub job_id: String,
    pub output_path: String,
    pub encoder_used: String,
    pub stream_copy_used: bool,
    pub rotation_metadata_deg: i32,
    pub elapsed_ms: u64,
    pub cancelled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HardwareEncoderInfo {
    pub name: String,
    pub is_hardware: bool,
    pub platform: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaCapabilities {
    pub available: bool,
    pub ffmpeg_path: Option<String>,
    pub ffprobe_path: Option<String>,
    pub from_bundled: bool,
    pub preferred_hwaccel: Option<String>,
    pub best_h264_encoder: Option<HardwareEncoderInfo>,
    pub default_threads: u32,
}
