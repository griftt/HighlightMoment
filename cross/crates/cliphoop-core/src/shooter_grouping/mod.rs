pub mod algorithms;
pub mod mask;
#[cfg(feature = "onnx")]
pub mod onnx_models;
#[cfg(feature = "onnx")]
pub mod pipeline;

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::geometry::{Point, Rect};
use crate::review::{ManualPlayerGroup, PlayerAssignmentSource};

pub use algorithms::{
    BallSample, BallTrajectoryModel, BodyProfile, ClusterInput, EnhancedReIDExtractor,
    JerseyColorSample, PerspectiveHeightModel, PerspectiveHeightSample, PoseDetection,
    PoseKeypoint, ShooterClusterer, ShooterEvent, ShooterFinder, ShooterPoseMatch,
    ShooterPoseScorer, ShooterSelection, ShootingMotionAnalyzer, ShootingMotionScore,
    SimpleIoUTracker, TrackedPerson, TrackedPoseSample,
};
pub use mask::{
    apply_mask_neutral_gray, crop_rgb, decode_yolo_seg_person_masks,
    extract_upper_jersey_color_fallback, flip_rgb_horizontal, measure_center_instance_quality,
    resize_rgb_stretch_to_nchw, sample_average_color, select_center_instance,
    CenterInstanceQuality, InstanceMask, RgbImage,
};
#[cfg(feature = "onnx")]
pub use onnx_models::{
    OnnxDinov2Extractor, OnnxOsnetExtractor, OnnxPersonSegmenter, OnnxPoseEstimator,
    ShooterModelPaths,
};
#[cfg(feature = "onnx")]
pub use pipeline::{
    ClipFrameDecoder, SerialGroupingStats, SerialShooterGroupingPipeline, StageTiming,
};

/// Local on-device shooter grouping strategy (V1 exposes 4 strategies; default `MaskDebackground`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LocalShooterStrategy {
    Standard,
    MaskDebackground,
    ClipMaskTracking,
    TeamUniform,
}

impl LocalShooterStrategy {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Standard => "standard",
            Self::MaskDebackground => "mask_debackground",
            Self::ClipMaskTracking => "clip_mask_tracking",
            Self::TeamUniform => "team_uniform",
        }
    }

    pub const fn title(self) -> &'static str {
        match self {
            Self::Standard => "标准模式",
            Self::MaskDebackground => "人体分割",
            Self::ClipMaskTracking => "掩码追踪",
            Self::TeamUniform => "队服模式",
        }
    }
}

/// Configuration for local shooter identification and clustering, aligned with `ShooterGroupingConfig`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShooterGroupingConfig {
    pub similarity_threshold: f32,
    pub frame_stride: usize,
    pub overlap_review_threshold: f64,
    pub detection_confidence: f32,
    pub height_tolerance: f32,
    pub height_penalty_weight: f32,
    pub build_tolerance: f32,
    pub build_penalty_weight: f32,
    pub local_strategy: LocalShooterStrategy,
}

impl Default for ShooterGroupingConfig {
    fn default() -> Self {
        Self {
            // Tuned via 77-clip ground-truth sweep (0.78..0.84): 0.80 sits on the optimal
            // [0.79, 0.80] plateau (weighted Acc 61.04% vs 55.84%, F1 0.3155 vs 0.3074).
            similarity_threshold: 0.80,
            frame_stride: 2,
            overlap_review_threshold: 0.15,
            detection_confidence: 0.20,
            height_tolerance: 0.06,
            height_penalty_weight: 0.85,
            build_tolerance: 0.12,
            build_penalty_weight: 0.35,
            local_strategy: LocalShooterStrategy::MaskDebackground,
        }
    }
}

/// Single goal clip input for shooter grouping.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClipGroupingInput {
    pub clip_id: String,
    pub video_path: String,
    pub goal_timestamp_in_clip: Option<f64>,
    pub source_video_path: Option<String>,
    pub source_goal_timestamp: Option<f64>,
    pub rotate180: bool,
    pub rim_anchor: Option<Point>,
}

/// Per-clip shooter grouping result.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShooterGroupingItemResult {
    pub clip_id: String,
    pub group_id: Option<String>,
    pub needs_review: bool,
    pub shot_timestamp: Option<f64>,
    pub best_overlap: f64,
}

/// Session-level shooter grouping output.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShooterGroupingResult {
    pub items: Vec<ShooterGroupingItemResult>,
    pub group_count: usize,
}

/// Policy deciding whether re-grouping overwrites an existing clip assignment.
pub struct PlayerGroupingPolicy;

impl PlayerGroupingPolicy {
    pub const fn should_apply(source: PlayerAssignmentSource, replace_manual: bool) -> bool {
        replace_manual || matches!(source, PlayerAssignmentSource::Auto)
    }
}

/// Inherits player display slots across re-grouping runs via Jaccard clip-set overlap.
pub struct SlotInheritance;

impl SlotInheritance {
    pub fn matches(
        old: &BTreeMap<String, BTreeSet<String>>,
        new: &BTreeMap<String, BTreeSet<String>>,
        threshold: f64,
    ) -> BTreeMap<String, String> {
        let mut used_old: BTreeSet<String> = BTreeSet::new();
        let mut result: BTreeMap<String, String> = BTreeMap::new();

        for (new_id, new_set) in new {
            let mut best: Option<(&String, f64)> = None;
            for (old_id, old_set) in old {
                if used_old.contains(old_id) {
                    continue;
                }
                let union_len = old_set.union(new_set).count();
                if union_len == 0 {
                    continue;
                }
                let inter_len = old_set.intersection(new_set).count();
                let score = inter_len as f64 / union_len as f64;
                if score >= threshold && best.is_none_or(|(_, best_score)| score > best_score) {
                    best = Some((old_id, score));
                }
            }
            if let Some((old_id, _)) = best {
                result.insert(new_id.clone(), old_id.clone());
                used_old.insert(old_id.clone());
            }
        }

        result
    }
}

/// Persistent session-level grouping metadata with 0..=9 slot allocation and recycling.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionGroupingMeta {
    pub last_grouped_at: Option<f64>,
    #[serde(default)]
    pub slots: BTreeMap<String, i32>,
    #[serde(default)]
    pub next_slot: i32,
    #[serde(default)]
    pub manual_groups: Vec<ManualPlayerGroup>,
    #[serde(default)]
    pub source_video_paths: Vec<String>,
    pub saved_rim_x: Option<f64>,
    pub saved_rim_y: Option<f64>,
    pub saved_rim_w: Option<f64>,
    pub saved_rim_h: Option<f64>,
    #[serde(default)]
    pub is_manual_rim: bool,
    #[serde(default)]
    pub rotate180: bool,
}

impl SessionGroupingMeta {
    pub fn saved_rim_box(&self) -> Option<Rect> {
        let (x, y, w, h) = (
            self.saved_rim_x?,
            self.saved_rim_y?,
            self.saved_rim_w?,
            self.saved_rim_h?,
        );
        (w > 0.0 && h > 0.0).then_some(Rect::new(x, y, w, h))
    }

    pub fn set_saved_rim_box(&mut self, rect: Option<Rect>) {
        if let Some(r) = rect.filter(|r| r.width > 0.0 && r.height > 0.0) {
            self.saved_rim_x = Some(r.x);
            self.saved_rim_y = Some(r.y);
            self.saved_rim_w = Some(r.width);
            self.saved_rim_h = Some(r.height);
        } else {
            self.saved_rim_x = None;
            self.saved_rim_y = None;
            self.saved_rim_w = None;
            self.saved_rim_h = None;
        }
    }

    /// Allocates a slot in `0..=9` for `group_id`, returning `None` if all 10 slots are occupied.
    pub fn allocate_slot(&mut self, group_id: &str) -> Option<i32> {
        if let Some(&existing) = self.slots.get(group_id) {
            return Some(existing);
        }
        let used: BTreeSet<i32> = self.slots.values().copied().collect();
        let mut candidate = self.next_slot;
        if !(0..=9).contains(&candidate) || used.contains(&candidate) {
            candidate = (0..=9).find(|s| !used.contains(s))?;
        }
        self.slots.insert(group_id.to_string(), candidate);
        self.next_slot = self.next_slot.max(candidate + 1);
        Some(candidate)
    }

    pub fn release_slot(&mut self, group_id: &str) {
        self.slots.remove(group_id);
        let max_used = self.slots.values().copied().max().unwrap_or(-1);
        self.next_slot = (max_used + 1).max(0);
    }

    pub fn remove_manual_group(&mut self, group_id: &str) {
        self.manual_groups.retain(|g| g.group_id != group_id);
        self.release_slot(group_id);
    }

    pub fn prune_slots(&mut self, active: &BTreeSet<String>) {
        self.slots.retain(|gid, _| active.contains(gid));
        let max_used = self.slots.values().copied().max().unwrap_or(-1);
        self.next_slot = (max_used + 1).max(0);
    }
}
