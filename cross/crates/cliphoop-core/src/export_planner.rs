use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::geometry::{Rect, Size};
use crate::review::{ClipSelectionStatus, HighlightClip};

/// Highlight export packaging mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ExportMode {
    Single,
    Merged,
    PerPlayer,
}

impl ExportMode {
    pub const ALL: [Self; 3] = [Self::Single, Self::Merged, Self::PerPlayer];
}

/// Planned single output file and its constituent clips.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportFile {
    pub name: String,
    pub clips: Vec<HighlightClip>,
}

/// Complete export plan for a session.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportPlan {
    pub session_name: String,
    pub files: Vec<ExportFile>,
}

/// Filters `Keep` clips, enforces stable ordering, sanitizes filenames, and deduplicates case-insensitively.
pub struct ExportPlanner;

impl ExportPlanner {
    pub fn plan(clips: &[HighlightClip], mode: ExportMode, session_name: &str) -> ExportPlan {
        let mut keep: Vec<HighlightClip> = clips
            .iter()
            .filter(|c| session_name.is_empty() || c.session_name == session_name)
            .filter(|c| c.selection_status == ClipSelectionStatus::Keep)
            .cloned()
            .collect();
        keep.sort_by(Self::stable_clip_order);

        let safe_session = Self::sanitize(session_name);
        let mut used_names: BTreeSet<String> = BTreeSet::new();

        match mode {
            ExportMode::Single => {
                let files = keep
                    .into_iter()
                    .map(|clip| {
                        let base = format!("{}_{:02}", safe_session, clip.clip_number.unwrap_or(0));
                        ExportFile {
                            name: format!("{}.mp4", Self::unique_base(&base, &mut used_names)),
                            clips: vec![clip],
                        }
                    })
                    .collect();
                ExportPlan {
                    session_name: safe_session,
                    files,
                }
            }
            ExportMode::Merged => {
                if keep.is_empty() {
                    return ExportPlan {
                        session_name: safe_session,
                        files: Vec::new(),
                    };
                }
                let base = format!("{safe_session}_全场");
                ExportPlan {
                    session_name: safe_session,
                    files: vec![ExportFile {
                        name: format!("{}.mp4", Self::unique_base(&base, &mut used_names)),
                        clips: keep,
                    }],
                }
            }
            ExportMode::PerPlayer => {
                let mut grouped: BTreeMap<Option<String>, Vec<HighlightClip>> = BTreeMap::new();
                for clip in keep {
                    grouped
                        .entry(clip.player_group_id.clone())
                        .or_default()
                        .push(clip);
                }

                // Sort keys matching Swift `($0 ?? "") < ($1 ?? "")`.
                let mut keys: Vec<Option<String>> = grouped.keys().cloned().collect();
                keys.sort_by(|a, b| a.as_deref().unwrap_or("").cmp(b.as_deref().unwrap_or("")));

                let mut files: Vec<ExportFile> = Vec::new();
                for key in keys {
                    if let Some(group_clips) = grouped.remove(&key) {
                        let raw_name = group_clips
                            .first()
                            .and_then(|c| c.display_player_name())
                            .unwrap_or("未分配");
                        let base = format!("{}_{}", safe_session, Self::sanitize(raw_name));
                        files.push(ExportFile {
                            name: format!("{}.mp4", Self::unique_base(&base, &mut used_names)),
                            clips: group_clips,
                        });
                    }
                }
                files.sort_by(|a, b| a.name.cmp(&b.name));
                ExportPlan {
                    session_name: safe_session,
                    files,
                }
            }
        }
    }

    /// Clip number ascending (`Some` before `None`), then title, then id.
    fn stable_clip_order(lhs: &HighlightClip, rhs: &HighlightClip) -> Ordering {
        match (lhs.clip_number, rhs.clip_number) {
            (Some(l), Some(r)) if l != r => return l.cmp(&r),
            (Some(_), None) => return Ordering::Less,
            (None, Some(_)) => return Ordering::Greater,
            _ => {}
        }
        let title_ord = lhs.title.cmp(&rhs.title);
        if !title_ord.is_eq() {
            return title_ord;
        }
        lhs.id.cmp(&rhs.id)
    }

    /// Case-insensitive deduplication appending `_2`, `_3`, ... on collision.
    fn unique_base(base: &str, used: &mut BTreeSet<String>) -> String {
        let lower = base.to_lowercase();
        if !used.contains(&lower) {
            used.insert(lower);
            return base.to_string();
        }
        let mut index = 2usize;
        loop {
            let candidate = format!("{base}_{index}");
            let cand_lower = candidate.to_lowercase();
            if !used.contains(&cand_lower) {
                used.insert(cand_lower);
                return candidate;
            }
            index += 1;
        }
    }

    /// Replaces filesystem-unsafe characters with `-`, trims whitespace, blocks empty / dot-only names,
    /// and truncates to 40 Unicode scalar values.
    pub fn sanitize(value: &str) -> String {
        let cleaned: String = value
            .chars()
            .map(|c| match c {
                '/' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '\\' => '-',
                _ => c,
            })
            .collect();
        let trimmed = cleaned.trim();
        if trimmed.is_empty() || trimmed.chars().all(|c| c == '.') {
            return "未命名".to_string();
        }
        trimmed.chars().take(40).collect()
    }
}

/// Single planned segment for highlight reel merging.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PreparedMergeSegment {
    pub asset_path: String,
    pub trim_start: f64,
    pub trim_duration: Option<f64>,
    pub apply_rotate180: bool,
    pub rim_box: Option<Rect>,
    pub session_name: String,
}

/// Output of `plan_merge_segments`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MergePlan {
    pub segments: Vec<PreparedMergeSegment>,
    pub overlap_count: usize,
    pub estimated_duration: f64,
}

/// Plans seamless overlap-deduplicated merge segments, matching `ClipManager.planMergeSegments`:
/// - When consecutive clips overlap from the same local source video (same `rotate180`, gap < -0.05s)
///   and `source_exists(src_path)` is true, extracts one continuous range directly from the source video.
/// - When the source video is offline, trims the overlapping head off each subsequent exported clip
///   (dropping segments with <= 0.15s remaining).
pub fn plan_merge_segments<F>(
    selected_clips: &[HighlightClip],
    default_lead: f64,
    source_exists: F,
) -> MergePlan
where
    F: Fn(&str) -> bool,
{
    if selected_clips.is_empty() {
        return MergePlan {
            segments: Vec::new(),
            overlap_count: 0,
            estimated_duration: 0.0,
        };
    }

    let mut min_date_by_source: BTreeMap<String, f64> = BTreeMap::new();
    for clip in selected_clips {
        if let Some(src) = clip.source_video_path.as_deref() {
            let norm = normalize_path(src);
            min_date_by_source
                .entry(norm)
                .and_modify(|prev| {
                    if clip.timestamp < *prev {
                        *prev = clip.timestamp;
                    }
                })
                .or_insert(clip.timestamp);
        }
    }

    let mut ordered_clips: Vec<&HighlightClip> = selected_clips.iter().collect();
    ordered_clips.sort_by(|a, b| {
        let anchor_a = a
            .source_video_path
            .as_deref()
            .and_then(|p| min_date_by_source.get(&normalize_path(p)).copied())
            .unwrap_or(a.timestamp);
        let anchor_b = b
            .source_video_path
            .as_deref()
            .and_then(|p| min_date_by_source.get(&normalize_path(p)).copied())
            .unwrap_or(b.timestamp);
        let anchor_ord = anchor_a.total_cmp(&anchor_b);
        if !anchor_ord.is_eq() {
            return anchor_ord;
        }

        let goal_a = a.goal_timestamp.unwrap_or(-1.0);
        let goal_b = b.goal_timestamp.unwrap_or(-1.0);
        let goal_ord = goal_a.total_cmp(&goal_b);
        if !goal_ord.is_eq() {
            return goal_ord;
        }

        let ts_ord = a.timestamp.total_cmp(&b.timestamp);
        if !ts_ord.is_eq() {
            return ts_ord;
        }

        a.video_path.cmp(&b.video_path)
    });

    let source_bounds = |clip: &HighlightClip| -> Option<(f64, f64)> {
        clip.source_video_path.as_ref()?;
        let goal = clip.goal_timestamp?;
        let lead = clip.lead_time.unwrap_or(default_lead);
        let start = (goal - lead).max(0.0);
        let end = clip
            .trail_time
            .map(|trail| goal + trail)
            .unwrap_or(start + clip.duration);
        (end > start).then_some((start, end))
    };

    let mut segments = Vec::new();
    let mut overlap_count = 0usize;
    let mut estimated_duration = 0.0;
    let mut i = 0usize;

    while i < ordered_clips.len() {
        let first = ordered_clips[i];
        let (Some(src_path), Some(first_bounds)) =
            (first.source_video_path.as_deref(), source_bounds(first))
        else {
            segments.push(PreparedMergeSegment {
                asset_path: first.video_path.clone(),
                trim_start: 0.0,
                trim_duration: None,
                apply_rotate180: false,
                rim_box: first.rim_box,
                session_name: first.session_name.clone(),
            });
            estimated_duration += first.duration;
            i += 1;
            continue;
        };

        let first_norm_src = normalize_path(src_path);
        let mut merged_end = first_bounds.1;
        let mut merged_rim = first.rim_box;
        let mut j = i + 1;

        while j < ordered_clips.len() {
            let next = ordered_clips[j];
            let Some(next_src) = next.source_video_path.as_deref() else {
                break;
            };
            if normalize_path(next_src) != first_norm_src || next.rotate180 != first.rotate180 {
                break;
            }
            let Some(next_bounds) = source_bounds(next) else {
                break;
            };
            if next_bounds.0 >= merged_end - 0.05 {
                break;
            }
            overlap_count += 1;
            merged_end = merged_end.max(next_bounds.1);
            if merged_rim.is_none() {
                merged_rim = next.rim_box;
            }
            j += 1;
        }

        if j == i + 1 {
            segments.push(PreparedMergeSegment {
                asset_path: first.video_path.clone(),
                trim_start: 0.0,
                trim_duration: None,
                apply_rotate180: false,
                rim_box: first.rim_box,
                session_name: first.session_name.clone(),
            });
            estimated_duration += first.duration;
        } else if source_exists(src_path) {
            let span = (merged_end - first_bounds.0).max(0.2);
            segments.push(PreparedMergeSegment {
                asset_path: src_path.to_string(),
                trim_start: first_bounds.0,
                trim_duration: Some(span),
                apply_rotate180: first.rotate180,
                rim_box: merged_rim,
                session_name: first.session_name.clone(),
            });
            estimated_duration += span;
        } else {
            segments.push(PreparedMergeSegment {
                asset_path: first.video_path.clone(),
                trim_start: 0.0,
                trim_duration: None,
                apply_rotate180: false,
                rim_box: first.rim_box.or(merged_rim),
                session_name: first.session_name.clone(),
            });
            estimated_duration += first.duration;
            let mut running_end = first_bounds.1;

            for sub in &ordered_clips[(i + 1)..j] {
                if let Some(sub_bounds) = source_bounds(sub) {
                    let overlap = (running_end - sub_bounds.0).max(0.0);
                    let remain = sub.duration - overlap;
                    if remain > 0.15 {
                        segments.push(PreparedMergeSegment {
                            asset_path: sub.video_path.clone(),
                            trim_start: overlap,
                            trim_duration: Some(remain),
                            apply_rotate180: false,
                            rim_box: sub.rim_box.or(merged_rim),
                            session_name: sub.session_name.clone(),
                        });
                        estimated_duration += remain;
                    }
                    running_end = running_end.max(sub_bounds.1);
                }
            }
        }

        i = j;
    }

    MergePlan {
        segments,
        overlap_count,
        estimated_duration,
    }
}

/// 9:16 vertical aspect-fill framing transform anchored around the basketball rim.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VerticalFraming {
    pub scale: f64,
    pub tx: f64,
    pub ty: f64,
    pub scaled_width: f64,
    pub scaled_height: f64,
    pub render_size: Size,
}

impl VerticalFraming {
    /// Standard 1080x1920 vertical Reels/Shorts/TikTok render target.
    pub const VERTICAL_1080X1920: Size = Size::new(1080.0, 1920.0);

    /// Horizontal anchor target in render coordinates (center = 0.50).
    pub const RIM_ANCHOR_X: f64 = 0.50;
    /// Vertical anchor target in render coordinates (upper third = 0.32).
    pub const RIM_ANCHOR_Y: f64 = 0.32;

    /// Equivalent crop rectangle in upright source pixel coordinates (for FFmpeg/OpenCV pipelines).
    pub fn source_crop_rect(&self) -> Rect {
        if self.scale <= 0.0 {
            return Rect::zero();
        }
        Rect::new(
            -self.tx / self.scale,
            -self.ty / self.scale,
            self.render_size.width / self.scale,
            self.render_size.height / self.scale,
        )
    }
}

/// Computes the 1080x1920 rim-anchored aspect-fill framing transform.
///
/// Exact parity with `ClipManager.mergeClips` (`MergeAspectMode.vertical9x16`):
/// - `scale = max(1080 / w, 1920 / h)`
/// - `tx = clamp(render_w * 0.5 - rim.mid_x * scaled_w, min(0, render_w - scaled_w), 0)`
/// - `ty = clamp(render_h * 0.32 - rim.mid_y * scaled_h, min(0, render_h - scaled_h), 0)`
/// - Without `rim_box`, falls back to geometric center crop.
pub fn compute_vertical_9x16_framing(
    upright_size: Size,
    rim_box: Option<Rect>,
) -> Option<VerticalFraming> {
    compute_vertical_framing(upright_size, VerticalFraming::VERTICAL_1080X1920, rim_box)
}

/// Generalized rim-anchored aspect-fill framing transform for any target render size.
pub fn compute_vertical_framing(
    upright_size: Size,
    render_size: Size,
    rim_box: Option<Rect>,
) -> Option<VerticalFraming> {
    if upright_size.width <= 0.0
        || upright_size.height <= 0.0
        || render_size.width <= 0.0
        || render_size.height <= 0.0
    {
        return None;
    }

    let scale = (render_size.width / upright_size.width)
        .max(render_size.height / upright_size.height);
    let scaled_width = upright_size.width * scale;
    let scaled_height = upright_size.height * scale;

    let (tx, ty) = if let Some(rim) = rim_box {
        let min_tx = (render_size.width - scaled_width).min(0.0);
        let desired_tx = render_size.width * VerticalFraming::RIM_ANCHOR_X - (rim.mid_x() * scaled_width);
        let tx = desired_tx.clamp(min_tx, 0.0);

        let min_ty = (render_size.height - scaled_height).min(0.0);
        let desired_ty =
            render_size.height * VerticalFraming::RIM_ANCHOR_Y - (rim.mid_y() * scaled_height);
        let ty = desired_ty.clamp(min_ty, 0.0);
        (tx, ty)
    } else {
        (
            (render_size.width - scaled_width) / 2.0,
            (render_size.height - scaled_height) / 2.0,
        )
    };

    Some(VerticalFraming {
        scale,
        tx,
        ty,
        scaled_width,
        scaled_height,
        render_size,
    })
}

fn normalize_path(path: &str) -> String {
    let is_abs = path.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    for segment in path.split('/') {
        match segment {
            "" | "." => {}
            ".." => {
                if !parts.is_empty() && parts.last() != Some(&"..") {
                    parts.pop();
                } else if !is_abs {
                    parts.push("..");
                }
            }
            other => parts.push(other),
        }
    }
    if is_abs {
        format!("/{}", parts.join("/"))
    } else {
        parts.join("/")
    }
}
