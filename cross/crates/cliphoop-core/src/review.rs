use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::geometry::Rect;
use crate::models::{GoalEvidence, GoalVerdict};

/// Review selection status for a highlight clip.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ClipSelectionStatus {
    Keep,
    Excluded,
    Pending,
}

/// Origin of a clip's player assignment.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PlayerAssignmentSource {
    Auto,
    Manual,
}

/// User-created player group metadata.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ManualPlayerGroup {
    pub group_id: String,
    pub display_name: String,
    pub avatar_path: Option<String>,
    pub slot: Option<i32>,
}

/// Pure data representation of a highlight clip (platform-independent, no UI image handle).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HighlightClip {
    pub id: String,
    pub title: String,
    pub video_path: String,
    pub duration: f64,
    /// Creation timestamp in Unix epoch seconds.
    pub timestamp: f64,
    pub goals_count: usize,
    pub session_name: String,
    pub source_video_path: Option<String>,
    pub goal_timestamp: Option<f64>,
    pub lead_time: Option<f64>,
    pub trail_time: Option<f64>,
    pub rim_box: Option<Rect>,
    pub rotate180: bool,
    pub player_group_id: Option<String>,
    pub player_group_name: Option<String>,
    pub player_needs_review: bool,
    pub player_avatar_path: Option<String>,
    pub clip_number: Option<usize>,
    pub verdict: GoalVerdict,
    pub selection_status: ClipSelectionStatus,
    pub selection_status_before_exclusion: Option<ClipSelectionStatus>,
    pub evidence: Option<GoalEvidence>,
    pub player_assignment_source: PlayerAssignmentSource,
    pub tags: Vec<String>,
}

impl HighlightClip {
    pub fn new(
        id: impl Into<String>,
        title: impl Into<String>,
        video_path: impl Into<String>,
        duration: f64,
        timestamp: f64,
    ) -> Self {
        Self {
            id: id.into(),
            title: title.into(),
            video_path: video_path.into(),
            duration,
            timestamp,
            goals_count: 1,
            session_name: String::new(),
            source_video_path: None,
            goal_timestamp: None,
            lead_time: None,
            trail_time: None,
            rim_box: None,
            rotate180: false,
            player_group_id: None,
            player_group_name: None,
            player_needs_review: false,
            player_avatar_path: None,
            clip_number: None,
            verdict: GoalVerdict::Made,
            selection_status: ClipSelectionStatus::Keep,
            selection_status_before_exclusion: None,
            evidence: None,
            player_assignment_source: PlayerAssignmentSource::Auto,
            tags: Vec::new(),
        }
    }

    pub fn display_player_name(&self) -> Option<&str> {
        if let Some(custom) = self.player_group_name.as_deref() {
            let trimmed = custom.trim();
            if !trimmed.is_empty() {
                return Some(trimmed);
            }
        }
        self.player_group_id.as_deref()
    }

    pub fn with_selection_status(
        &self,
        status: ClipSelectionStatus,
        before_exclusion: Option<ClipSelectionStatus>,
    ) -> Self {
        let mut copy = self.clone();
        copy.selection_status = status;
        copy.selection_status_before_exclusion = before_exclusion;
        copy
    }

    pub fn with_clip_number(&self, number: Option<usize>) -> Self {
        let mut copy = self.clone();
        copy.clip_number = number;
        copy
    }

    pub fn with_session_name(&self, session_name: impl Into<String>) -> Self {
        let mut copy = self.clone();
        copy.session_name = session_name.into();
        copy
    }
}

/// Resolves display session name from an optional override and folder fallback.
pub struct SessionNameResolver;

impl SessionNameResolver {
    pub fn resolve(session_override: Option<&str>, folder_name: &str) -> String {
        if let Some(raw) = session_override {
            let trimmed = raw.trim();
            if !trimmed.is_empty() {
                return trimmed.to_string();
            }
        }
        folder_name.to_string()
    }
}

/// Stable 1-based clip numbering ordered by source video order, then goal timestamp, then clip path.
pub struct ClipNumbering;

impl ClipNumbering {
    pub fn numbers(
        clips: &[HighlightClip],
        source_video_order: &[String],
    ) -> BTreeMap<String, usize> {
        let mut order_index: BTreeMap<&str, usize> = BTreeMap::new();
        for (idx, path) in source_video_order.iter().enumerate() {
            order_index.entry(path.as_str()).or_insert(idx);
        }

        let mut sorted: Vec<&HighlightClip> = clips.iter().collect();
        sorted.sort_by(|a, b| {
            let ao = a
                .source_video_path
                .as_deref()
                .and_then(|p| order_index.get(p).copied())
                .unwrap_or(usize::MAX);
            let bo = b
                .source_video_path
                .as_deref()
                .and_then(|p| order_index.get(p).copied())
                .unwrap_or(usize::MAX);
            if ao != bo {
                return ao.cmp(&bo);
            }
            let ag = a.goal_timestamp.unwrap_or(f64::MAX);
            let bg = b.goal_timestamp.unwrap_or(f64::MAX);
            let goal_ord = ag.total_cmp(&bg);
            if !goal_ord.is_eq() {
                return goal_ord;
            }
            a.video_path.cmp(&b.video_path)
        });

        sorted
            .into_iter()
            .enumerate()
            .map(|(idx, clip)| (clip.id.clone(), idx + 1))
            .collect()
    }
}

/// Snapshot of a single clip's player assignment for undo restoration.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AssignmentSnapshot {
    pub clip_id: String,
    pub group_id: Option<String>,
    pub group_name: Option<String>,
    pub avatar_path: Option<String>,
    pub needs_review: bool,
    pub slot: Option<i32>,
    pub source: PlayerAssignmentSource,
}

/// Reversible review actions recorded on `ReviewUndoStack`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum ReviewAction {
    Selection {
        clip_id: String,
        from: ClipSelectionStatus,
        to: ClipSelectionStatus,
        before_exclusion: Option<ClipSelectionStatus>,
    },
    Assignment {
        before: AssignmentSnapshot,
    },
    BatchAssignment {
        before: Vec<AssignmentSnapshot>,
    },
    Merge {
        session: String,
        snapshot: Vec<AssignmentSnapshot>,
        removed_manual_groups: Vec<ManualPlayerGroup>,
        previous_slots: BTreeMap<String, i32>,
    },
    AddPlayer {
        session: String,
        group_id: String,
        previous_assignment: Option<AssignmentSnapshot>,
    },
    DeletePlayer {
        session: String,
        group: Option<ManualPlayerGroup>,
        before: Vec<AssignmentSnapshot>,
    },
}

/// Bounded LIFO undo stack (max 50 entries) for review actions.
#[derive(Debug, Clone, Default)]
pub struct ReviewUndoStack {
    items: Vec<ReviewAction>,
}

impl ReviewUndoStack {
    pub const LIMIT: usize = 50;

    pub fn new() -> Self {
        Self { items: Vec::new() }
    }

    pub fn push(&mut self, action: ReviewAction) {
        self.items.push(action);
        if self.items.len() > Self::LIMIT {
            let overflow = self.items.len() - Self::LIMIT;
            self.items.drain(0..overflow);
        }
    }

    pub fn undo(&mut self) -> Option<ReviewAction> {
        self.items.pop()
    }

    pub fn clear(&mut self) {
        self.items.clear();
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }
}
