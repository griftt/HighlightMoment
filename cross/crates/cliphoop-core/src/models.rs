use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};
use thiserror::Error;

use crate::geometry::Rect;

/// Goal detection sensitivity presets.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DetectionSensitivity {
    Strict,
    Balanced,
    HighRecall,
}

impl DetectionSensitivity {
    pub const ALL: [Self; 3] = [Self::Strict, Self::Balanced, Self::HighRecall];

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Strict => "strict",
            Self::Balanced => "balanced",
            Self::HighRecall => "highRecall",
        }
    }
}

/// Camera tracking mode (fixed tripod vs dynamic handheld/panning).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CameraMode {
    Fixed,
    Dynamic,
}

/// Ball tracker implementation selection.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum BallTrackerKind {
    Legacy,
    ByteTrack,
    OcSort,
}

/// Inference threshold configuration.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InferenceConfig {
    pub confidence_threshold: f32,
    pub nms_threshold: f32,
    pub max_detections: usize,
    pub enable_memory_optimization: bool,
    pub label_filter: Option<BTreeSet<String>>,
    pub debug_mode: bool,
}

impl Default for InferenceConfig {
    fn default() -> Self {
        Self {
            confidence_threshold: 0.15,
            nms_threshold: 0.45,
            max_detections: 100,
            enable_memory_optimization: true,
            label_filter: None,
            debug_mode: false,
        }
    }
}

impl InferenceConfig {
    pub fn high_precision() -> Self {
        Self {
            confidence_threshold: 0.5,
            nms_threshold: 0.3,
            ..Self::default()
        }
    }

    pub fn high_recall() -> Self {
        Self {
            confidence_threshold: 0.1,
            nms_threshold: 0.6,
            ..Self::default()
        }
    }

    pub fn performance() -> Self {
        Self {
            confidence_threshold: 0.2,
            max_detections: 50,
            ..Self::default()
        }
    }
}

/// Core video analysis configuration, aligned with `VideoAnalysisSDK.VideoAnalysisConfig`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoAnalysisConfig {
    pub inference_config: InferenceConfig,
    pub frame_skip: usize,
    pub calibration_frames: usize,
    pub start_time: Option<f64>,
    pub end_time: Option<f64>,
    pub event_window: f64,
    pub event_cooldown: f64,
    pub target_zone_height: f64,
    pub target_zone_below_height: f64,
    pub camera_mode: CameraMode,
    pub sensitivity: DetectionSensitivity,
    pub ball_tracker: BallTrackerKind,
    pub periodic_recalibration_interval: Option<f64>,
    pub rotate180: bool,
    pub initial_calibrated_box: Option<Rect>,
    pub enable_locked_rim_roi: bool,
    pub starting_event_index: usize,
    pub emit_ambiguous_goals: bool,
    pub net_motion_verification: bool,
    pub net_motion_threshold: f64,
    pub net_motion_confirm_threshold: f64,
    pub target_labels: BTreeSet<String>,
    pub hoop_fallback_labels: BTreeSet<String>,
    pub object_labels: BTreeSet<String>,
    pub debug_mode: bool,
    pub max_log_count: usize,
}

impl Default for VideoAnalysisConfig {
    fn default() -> Self {
        Self {
            inference_config: InferenceConfig::default(),
            frame_skip: 3,
            calibration_frames: 30,
            start_time: None,
            end_time: None,
            event_window: 2.5,
            event_cooldown: 2.5,
            target_zone_height: 0.06,
            target_zone_below_height: 0.08,
            camera_mode: CameraMode::Fixed,
            sensitivity: DetectionSensitivity::Balanced,
            ball_tracker: BallTrackerKind::OcSort,
            periodic_recalibration_interval: Some(60.0),
            rotate180: false,
            initial_calibrated_box: None,
            enable_locked_rim_roi: false,
            starting_event_index: 0,
            emit_ambiguous_goals: false,
            net_motion_verification: false,
            net_motion_threshold: 0.012,
            net_motion_confirm_threshold: 0.02,
            target_labels: ["rim", "1", "basket", "class_1"]
                .into_iter()
                .map(String::from)
                .collect(),
            hoop_fallback_labels: ["hoop", "3", "class_3"]
                .into_iter()
                .map(String::from)
                .collect(),
            object_labels: ["ball", "0", "basketball", "sport ball", "class_0"]
                .into_iter()
                .map(String::from)
                .collect(),
            debug_mode: false,
            max_log_count: 1000,
        }
    }
}

impl VideoAnalysisConfig {
    pub fn strict() -> Self {
        Self {
            sensitivity: DetectionSensitivity::Strict,
            ..Self::default()
        }
    }

    pub fn balanced() -> Self {
        Self {
            sensitivity: DetectionSensitivity::Balanced,
            ..Self::default()
        }
    }

    pub fn high_recall() -> Self {
        Self {
            sensitivity: DetectionSensitivity::HighRecall,
            ..Self::default()
        }
    }

    pub fn performance() -> Self {
        Self {
            frame_skip: 5,
            calibration_frames: 20,
            target_zone_below_height: 0.08,
            debug_mode: false,
            max_log_count: 500,
            ..Self::default()
        }
    }

    pub fn high_precision() -> Self {
        Self {
            inference_config: InferenceConfig::high_precision(),
            frame_skip: 2,
            calibration_frames: 40,
            event_window: 2.0,
            event_cooldown: 4.0,
            target_zone_height: 0.04,
            target_zone_below_height: 0.08,
            sensitivity: DetectionSensitivity::Strict,
            ..Self::default()
        }
    }
}

/// Video clip slicing configuration.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoClipConfig {
    pub lead_time: f64,
    pub trail_time: f64,
    pub max_concurrent_exports: usize,
    pub export_timeout: f64,
    pub output_directory: Option<String>,
    pub session_name: Option<String>,
    pub include_timestamp_in_filename: bool,
    pub rotate180: bool,
}

impl Default for VideoClipConfig {
    fn default() -> Self {
        Self {
            lead_time: 4.0,
            trail_time: 2.0,
            max_concurrent_exports: 2,
            export_timeout: 120.0,
            output_directory: None,
            session_name: None,
            include_timestamp_in_filename: true,
            rotate180: false,
        }
    }
}

/// Normalized bounding box (top-left origin, 0..=1).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct BoundingBox {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl BoundingBox {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    pub fn from_rect(rect: Rect) -> Self {
        Self::new(rect.x, rect.y, rect.width, rect.height)
    }

    pub fn center_x(self) -> f64 {
        self.x + self.width / 2.0
    }

    pub fn center_y(self) -> f64 {
        self.y + self.height / 2.0
    }

    pub const fn rect(self) -> Rect {
        Rect::new(self.x, self.y, self.width, self.height)
    }

    pub fn iou(self, other: Self) -> f64 {
        self.rect().iou(other.rect())
    }

    pub fn distance(self, other: Self) -> f64 {
        let dx = self.center_x() - other.center_x();
        let dy = self.center_y() - other.center_y();
        dx.hypot(dy)
    }

    pub fn rotated_180(self) -> Self {
        Self::from_rect(self.rect().rotated_180())
    }
}

/// Single object detection produced by an inference backend.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DetectedObject {
    pub label: String,
    pub confidence: f32,
    pub bounding_box: BoundingBox,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub timestamp: Option<f64>,
}

impl DetectedObject {
    pub fn new(
        label: impl Into<String>,
        confidence: f32,
        bounding_box: BoundingBox,
        timestamp: Option<f64>,
    ) -> Self {
        Self {
            label: label.into(),
            confidence,
            bounding_box,
            timestamp,
        }
    }

    /// Maps the detection's normalized bounding box across a 180-degree image flip.
    pub fn rotated_180(&self) -> Self {
        Self {
            label: self.label.clone(),
            confidence: self.confidence,
            bounding_box: self.bounding_box.rotated_180(),
            timestamp: self.timestamp,
        }
    }
}

/// Final goal verdict produced by the state machine.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum GoalVerdict {
    Made,
    Ambiguous,
    /// Strong counter-evidence; never emits a clip, only recorded for diagnostics.
    Missed,
}

/// Detailed stage-2 outcome attached to `GoalEvidence`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum GoalStage2Outcome {
    BallLost,
    InsufficientFrames,
    InsufficientDrop,
    TrackBroken,
    Rebound,
    LateralExit,
    DriftExceeded,
    Confirmed,
}

/// Diagnostic evidence supporting a goal verdict.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GoalEvidence {
    pub stage1_passed: bool,
    pub entry_offset: Option<f64>,
    pub stage2_outcome: GoalStage2Outcome,
    pub below_zone_frames: Option<usize>,
    pub drop_distance: Option<f64>,
    pub horizontal_drift: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub net_motion_score: Option<f64>,
}

/// Events emitted during video analysis.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum AnalysisEvent {
    Calibrating {
        current_samples: usize,
        target_samples: usize,
    },
    Calibrated {
        #[serde(rename = "box")]
        box_rect: Rect,
    },
    EventDetected {
        timestamp: f64,
        metadata: Option<BTreeMap<String, serde_json::Value>>,
        verdict: GoalVerdict,
        evidence: Option<GoalEvidence>,
    },
    Custom {
        name: String,
        data: BTreeMap<String, serde_json::Value>,
    },
}

/// Aggregate summary for a completed analysis run.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalysisResult {
    pub events: Vec<AnalysisEvent>,
    pub total_frames: usize,
    pub duration: f64,
}

impl AnalysisResult {
    pub fn average_fps(&self) -> f64 {
        if self.duration > 0.0 {
            self.total_frames as f64 / self.duration
        } else {
            0.0
        }
    }
}

/// Result metadata for an exported clip.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipResult {
    pub path: String,
    pub index: usize,
    pub timestamp: f64,
    pub duration: f64,
    pub file_size: u64,
    pub source_video_path: Option<String>,
    pub lead_time: f64,
    pub trail_time: f64,
    pub rim_box: Option<Rect>,
    pub rotate180: bool,
    pub verdict: GoalVerdict,
    pub evidence: Option<GoalEvidence>,
}

impl ClipResult {
    pub fn new(
        path: impl Into<String>,
        index: usize,
        timestamp: f64,
        duration: f64,
        file_size: u64,
    ) -> Self {
        Self {
            path: path.into(),
            index,
            timestamp,
            duration,
            file_size,
            source_video_path: None,
            lead_time: 4.0,
            trail_time: 2.0,
            rim_box: None,
            rotate180: false,
            verdict: GoalVerdict::Made,
            evidence: None,
        }
    }
}

/// Video analysis domain errors, aligned with `VideoAnalysisSDK.VideoAnalysisError`.
#[derive(Debug, Clone, PartialEq, Eq, Error)]
pub enum VideoAnalysisError {
    #[error("模型未找到: {0}")]
    ModelNotFound(String),
    #[error("模型加载失败: {0}")]
    ModelLoadFailed(String),
    #[error("视频加载失败: {0}")]
    VideoLoadFailed(String),
    #[error("视频轨道未找到")]
    VideoTrackNotFound,
    #[error("读取器创建失败: {0}")]
    ReaderCreationFailed(String),
    #[error("导出失败: {0}")]
    ExportFailed(String),
    #[error("无效的时间范围")]
    InvalidTimeRange,
    #[error("操作已取消")]
    Cancelled,
    #[error("操作超时")]
    Timeout,
    #[error("未知错误: {0}")]
    Unknown(String),
}
