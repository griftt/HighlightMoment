pub mod commands;

use serde::{Deserialize, Serialize};

pub const EVENT_ANALYSIS_PROGRESS: &str = "cliphoop://analysis-progress";
pub const EVENT_EXPORT_PROGRESS: &str = "cliphoop://export-progress";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CameraMode {
    Fixed,
    Dynamic,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DetectionMode {
    Strict,
    Balanced,
    Loose,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ClipVerdict {
    Pending,
    Keep,
    Excluded,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ExportMode {
    Single,
    Merged,
    PerPlayer,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AspectRatio {
    Original,
    Vertical9x16,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AnalysisStage {
    Init,
    Calib,
    Analyz,
    Clip,
    Done,
    Stopped,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RimBox {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub frame_index: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoSourceMeta {
    pub id: String,
    pub path: String,
    pub file_name: String,
    pub duration_sec: f64,
    pub width: u32,
    pub height: u32,
    pub fps: f64,
    pub range_start_sec: f64,
    pub range_end_sec: f64,
    pub is_chapter_series: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StartAnalysisRequest {
    pub session_name: Option<String>,
    pub sources: Vec<VideoSourceMeta>,
    pub merge_as_same_game: bool,
    pub rotate_180: bool,
    pub camera_mode: CameraMode,
    pub detection_mode: DetectionMode,
    pub manual_rim_boxes: Vec<RimBox>,
    pub lead_sec: f64,
    pub trail_sec: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalysisJobHandle {
    pub job_id: String,
    pub session_id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalysisProgressEvent {
    pub job_id: String,
    pub session_id: String,
    pub stage: AnalysisStage,
    pub progress_pct: f64,
    pub current_fps: f64,
    pub avg_fps: f64,
    pub goals_detected: u32,
    pub video_index: u32,
    pub video_total: u32,
    pub elapsed_sec: f64,
    pub rim_locked: bool,
    pub paused: bool,
    pub log_line: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerGroup {
    pub id: String,
    pub name: String,
    pub slot_number: u8,
    pub accent_color: String,
    pub clip_count: u32,
    #[serde(default)]
    pub manual_override: bool,
    #[serde(default)]
    pub needs_review_count: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HighlightClip {
    pub id: String,
    pub session_id: String,
    pub index: u32,
    pub title: String,
    pub source_file_name: String,
    pub source_timestamp_sec: f64,
    pub duration_sec: f64,
    pub lead_sec: f64,
    pub trail_sec: f64,
    pub verdict: ClipVerdict,
    pub player_id: Option<String>,
    pub confidence: f64,
    pub frames_under_rim: u32,
    pub drop_delta: f64,
    pub rim_anchor_x: f64,
    pub tags: Vec<String>,
    #[serde(default)]
    pub manual_override: bool,
    #[serde(default)]
    pub needs_review: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionSummary {
    pub id: String,
    pub name: String,
    pub created_at: String,
    pub source_video_count: u32,
    pub total_duration_sec: f64,
    pub camera_mode: CameraMode,
    pub rotated_180: bool,
    pub merged_chapters: bool,
    pub goal_count: u32,
    pub pending_count: u32,
    pub excluded_count: u32,
    pub player_count: u32,
    #[serde(default)]
    pub needs_review_count: u32,
    #[serde(default)]
    pub source_paths: Vec<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RimMarkSet {
    pub boxes: Vec<RimBox>,
    pub tier: String,
    pub candidate_frame_count: u32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewState {
    pub last_clip_id: Option<String>,
    pub active_filter: String,
    pub reviewed_count: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionDetail {
    pub summary: SessionSummary,
    pub clips: Vec<HighlightClip>,
    pub players: Vec<PlayerGroup>,
    #[serde(default)]
    pub rim_mark_set: RimMarkSet,
    #[serde(default)]
    pub review_state: ReviewState,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportRequest {
    pub session_id: String,
    pub mode: ExportMode,
    pub aspect_ratio: AspectRatio,
    pub clip_ids: Option<Vec<String>>,
    pub player_id: Option<String>,
    pub output_dir: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportProgressEvent {
    pub session_id: String,
    pub current_index: u32,
    pub total_files: u32,
    pub current_file_name: String,
    pub progress_pct: f64,
    pub done: bool,
    pub output_path: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportResult {
    pub exported_count: u32,
    pub output_path: String,
    pub mode: ExportMode,
    pub aspect_ratio: AspectRatio,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MobileActionResult {
    pub ok: bool,
    pub clip_id: String,
    pub destination: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BundledResourcesStatus {
    pub models_bundled: bool,
    pub ffmpeg_bundled: bool,
    pub offline_only: bool,
    pub resource_dir: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppRuntimeInfo {
    pub app_name: String,
    pub app_version: String,
    pub platform: String,
    pub arch: String,
    pub free_beta_v1: bool,
    pub core_wired: bool,
    pub resources: BundledResourcesStatus,
}
