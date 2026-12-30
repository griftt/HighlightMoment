use serde::{Deserialize, Serialize};

use crate::geometry::Rect;
use crate::models::GoalVerdict;

use super::models::{GoalCandidate, GoalDecisionReviewMode};

pub const ROI_RIM_WIDTH_SCALE: f64 = 9.0;
pub const ROI_MIN_SIDE_RATIO: f64 = 0.45;
pub const DYNAMIC_ROI_RIM_WIDTH_SCALE: f64 = 12.0;
pub const DYNAMIC_ROI_MIN_SIDE_RATIO: f64 = 0.55;
pub const ROI_Y_SHIFT_RATIO: f64 = 0.08;
pub const ROI_OUTPUT_SIZE: usize = 720;
pub const FULL_MAX_HEIGHT: usize = 1080;

pub const FULL_START_OFFSET: f64 = 1.0;
pub const FULL_REVIEW_DURATION: f64 = 4.0;
pub const FULL_SLOW_FACTOR: f64 = 1.5;

pub const ROI_START_OFFSET: f64 = 1.5;
pub const ROI_REVIEW_DURATION: f64 = 3.5;
pub const ROI_SLOW_FACTOR: f64 = 2.0;

pub const REVIEW_MAX_FPS: usize = 30;
pub const REVIEW_FULL_MAX_BITRATE: &str = "900k";
pub const REVIEW_FULL_BUFSIZE: &str = "1800k";
pub const REVIEW_ROI_MAX_BITRATE: &str = "450k";
pub const REVIEW_ROI_BUFSIZE: &str = "900k";
pub const CLIP_CRF: u8 = 26;
pub const ROI_CLIP_CRF: u8 = 24;

pub const DEFAULT_CLUSTER_GAP: f64 = 2.5;
pub const DEFAULT_MAX_CLUSTER_SPAN: f64 = 3.5;

/// Pixel-space square crop rectangle `(x, y, width, height)` in display coordinates.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PixelCropRect {
    pub x: usize,
    pub y: usize,
    pub width: usize,
    pub height: usize,
}

/// Complete encoding and framing plan for one candidate review clip or keyframe sequence.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewClipPlan {
    pub review_mode: GoalDecisionReviewMode,
    pub start_sec: f64,
    pub duration_sec: f64,
    pub slow_factor: f64,
    pub output_fps: usize,
    pub crf: u8,
    pub max_bitrate: String,
    pub bufsize: String,
    pub crop_rect: Option<PixelCropRect>,
    pub output_size: Option<(usize, usize)>,
    pub max_height: usize,
}

impl ReviewClipPlan {
    /// Builds a review clip plan aligned with `highlightmoment-cli/decision/clips.py`
    /// and `VideoAnalysisSDK/GoalDecisionMediaBuilder.swift`.
    #[allow(clippy::too_many_arguments)]
    pub fn build(
        timestamp: f64,
        video_duration: f64,
        pre_seconds: f64,
        post_seconds: f64,
        rim_box: Option<Rect>,
        frame_width: usize,
        frame_height: usize,
        source_fps: Option<f64>,
        far_rim_width_threshold: f64,
        clip_height: usize,
        is_dynamic_camera: bool,
        force_full_frame: bool,
    ) -> Self {
        let use_roi = !force_full_frame
            && should_use_rim_roi(rim_box, frame_width, frame_height, far_rim_width_threshold);
        let review_mode = if use_roi {
            GoalDecisionReviewMode::Roi2x
        } else {
            GoalDecisionReviewMode::Full1_5x
        };
        let (start_sec, duration_sec) =
            review_clip_window(timestamp, video_duration, pre_seconds, post_seconds, use_roi);
        let slow_factor = if use_roi {
            ROI_SLOW_FACTOR
        } else {
            FULL_SLOW_FACTOR
        };
        let output_fps = review_output_fps(source_fps, slow_factor);
        let (crf, max_bitrate, bufsize) = if use_roi {
            (ROI_CLIP_CRF, REVIEW_ROI_MAX_BITRATE, REVIEW_ROI_BUFSIZE)
        } else {
            (CLIP_CRF, REVIEW_FULL_MAX_BITRATE, REVIEW_FULL_BUFSIZE)
        };
        let crop_rect = if use_roi {
            rim_box.map(|rim| {
                let (x, y, width, height) =
                    compute_rim_roi_crop(rim, frame_width, frame_height, is_dynamic_camera);
                PixelCropRect {
                    x,
                    y,
                    width,
                    height,
                }
            })
        } else {
            None
        };
        let output_size = if use_roi {
            Some((ROI_OUTPUT_SIZE, ROI_OUTPUT_SIZE))
        } else {
            None
        };

        Self {
            review_mode,
            start_sec,
            duration_sec,
            slow_factor,
            output_fps,
            crf,
            max_bitrate: max_bitrate.to_string(),
            bufsize: bufsize.to_string(),
            crop_rect,
            output_size,
            max_height: clip_height.max(2),
        }
    }

    /// Computes evenly-spaced source timestamps for multi-frame VLM extraction.
    pub fn keyframe_timestamps(&self, count: usize) -> Vec<f64> {
        let n = count.max(1);
        if n == 1 {
            return vec![self.start_sec + self.duration_sec * 0.5];
        }
        (0..n)
            .map(|idx| {
                let frac = idx as f64 / (n - 1) as f64;
                self.start_sec + self.duration_sec * frac
            })
            .collect()
    }
}

/// Mirror `GoalDecisionMediaBuilder` / `clips.py` `outFPS`:
/// clamp nominal FPS to `[15, 60]`, divide by `slow_factor`, and clamp to `[15, 30]`.
pub fn review_output_fps(source_fps: Option<f64>, slow_factor: f64) -> usize {
    let Some(fps) = source_fps.filter(|v| v.is_finite() && *v > 0.0) else {
        return REVIEW_MAX_FPS;
    };
    let nominal = fps.clamp(15.0, 60.0);
    let divided = (nominal / slow_factor.max(1.0)).round() as usize;
    divided.clamp(15, REVIEW_MAX_FPS)
}

/// Enables rim-centered ROI zoom for distant cameras with small normalized rim widths (`< threshold`).
pub fn should_use_rim_roi(
    rim_box: Option<Rect>,
    frame_width: usize,
    frame_height: usize,
    threshold: f64,
) -> bool {
    if frame_width == 0 || frame_height == 0 {
        return false;
    }
    match rim_box {
        Some(rim) => rim.width > 0.0 && rim.width < threshold,
        None => false,
    }
}

/// Computes a clamped, even-sized square crop centered slightly below the rim.
/// Matches `highlightmoment-cli/decision/clips.py::compute_rim_roi_crop` and
/// `VideoAnalysisSDK/GoalDecisionMediaBuilder.computeRimROICrop`.
pub fn compute_rim_roi_crop(
    rim_box: Rect,
    frame_width: usize,
    frame_height: usize,
    is_dynamic_camera: bool,
) -> (usize, usize, usize, usize) {
    let roi_scale = if is_dynamic_camera {
        DYNAMIC_ROI_RIM_WIDTH_SCALE
    } else {
        ROI_RIM_WIDTH_SCALE
    };
    let min_side_ratio = if is_dynamic_camera {
        DYNAMIC_ROI_MIN_SIDE_RATIO
    } else {
        ROI_MIN_SIDE_RATIO
    };
    let short_side = frame_width.min(frame_height);
    let min_side = short_side.min(((min_side_ratio * short_side as f64).round() as usize).max(2));
    let desired = (roi_scale * rim_box.width * frame_width as f64).round() as usize;
    let mut side = desired.clamp(min_side, short_side);
    side = (side - (side % 2)).max(2);

    let center = rim_box.center();
    let cx = center.x * frame_width as f64;
    let cy = center.y * frame_height as f64;
    let max_x = frame_width.saturating_sub(side) as f64;
    let max_y = frame_height.saturating_sub(side) as f64;
    let x0 = (cx - side as f64 / 2.0).round().clamp(0.0, max_x) as usize;
    let y0 = (cy - side as f64 * (0.5 - ROI_Y_SHIFT_RATIO))
        .round()
        .clamp(0.0, max_y) as usize;
    (x0, y0, side, side)
}

/// Returns `(start, length)` of the slowed review window within the source video.
///
/// For the standard Decision 2 `[ts - 3s, ts + 3s]` window (or any `pre + post > target_duration`),
/// this matches `clips.py::review_clip_window` and `GoalDecisionMediaBuilder.reviewWindow` exactly:
/// - Full 1.5x: `offset = 1.0s`, `target = 4.0s` (`[ts - 2.0, ts + 2.0]`)
/// - ROI 2.0x:  `offset = 1.5s`, `target = 3.5s` (`[ts - 1.5, ts + 2.0]`)
///
/// When the caller explicitly requests a compact window (`pre + post <= target_duration`),
/// the start offset is omitted so the candidate timestamp remains inside the review clip.
pub fn review_clip_window(
    timestamp: f64,
    video_duration: f64,
    pre_seconds: f64,
    post_seconds: f64,
    use_roi: bool,
) -> (f64, f64) {
    let dur = if video_duration.is_finite() && video_duration > 0.0 {
        video_duration
    } else {
        timestamp + post_seconds
    };
    let clip_start = (timestamp - pre_seconds).max(0.0);
    let clip_end = (timestamp + post_seconds).min(dur);
    let target_duration = if use_roi {
        ROI_REVIEW_DURATION
    } else {
        FULL_REVIEW_DURATION
    };
    let start_offset = if pre_seconds + post_seconds > target_duration + 1e-6 {
        if use_roi {
            ROI_START_OFFSET
        } else {
            FULL_START_OFFSET
        }
    } else {
        0.0
    };
    let review_start = clip_end.min(clip_start + start_offset);
    let review_length = target_duration.min((clip_end - review_start).max(0.0));
    (review_start, review_length)
}

/// Expands a normalized rim box by `(margin_x * width, margin_y * height)` and clamps to `[0, 1]`.
pub fn expand_and_clamp_box(rim: Rect, margin_x: f64, margin_y: f64) -> Rect {
    let x1 = (rim.x - margin_x * rim.width).max(0.0);
    let y1 = (rim.y - margin_y * rim.height).max(0.0);
    let x2 = (rim.max_x() + margin_x * rim.width).min(1.0);
    let y2 = (rim.max_y() + margin_y * rim.height).min(1.0);
    Rect::new(x1, y1, (x2 - x1).max(1e-6), (y2 - y1).max(1e-6))
}

/// Single candidate hit produced by lightweight rim-neighborhood scanning.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CandidateHit {
    pub timestamp: f64,
    pub confidence: f64,
    pub distance: f64,
    pub rim_box: Option<Rect>,
}

/// Clusters nearby ball hits within `cluster_gap` and `max_cluster_span`, retaining the hit
/// closest to the rim center in each cluster (aligned with `scanner.py` and `GoalDecisionAnalysisService.swift`).
pub fn cluster_candidate_hits(
    hits: &[CandidateHit],
    cluster_gap: f64,
    max_cluster_span: f64,
) -> Vec<GoalCandidate> {
    if hits.is_empty() {
        return Vec::new();
    }
    let mut ordered = hits.to_vec();
    ordered.sort_by(|a, b| a.timestamp.total_cmp(&b.timestamp));

    let mut candidates = Vec::new();
    let mut cluster: Vec<CandidateHit> = Vec::new();

    let flush = |cluster: &[CandidateHit], out: &mut Vec<GoalCandidate>| {
        let Some(best) = cluster
            .iter()
            .min_by(|a, b| a.distance.total_cmp(&b.distance))
        else {
            return;
        };
        out.push(GoalCandidate {
            index: out.len() + 1,
            timestamp: (best.timestamp * 1000.0).round() / 1000.0,
            confidence: (best.confidence * 10_000.0).round() / 10_000.0,
            distance: (best.distance * 100_000.0).round() / 100_000.0,
            rim_box: best.rim_box,
            local_verdict: GoalVerdict::Made,
            local_evidence: None,
        });
    };

    for hit in ordered {
        if let (Some(first), Some(last)) = (cluster.first(), cluster.last()) {
            let exceeds_gap = hit.timestamp - last.timestamp > cluster_gap;
            let exceeds_span =
                max_cluster_span > 0.0 && (hit.timestamp - first.timestamp) > max_cluster_span;
            if exceeds_gap || exceeds_span {
                flush(&cluster, &mut candidates);
                cluster.clear();
            }
        }
        cluster.push(hit);
    }
    flush(&cluster, &mut candidates);
    candidates
}
