//! Wide-recall ball-scan candidate discovery for AI detection ("scan") mode.
//!
//! Aligns with `highlightmoment-cli/decision/scanner.py` and
//! `VideoAnalysisSDK.GoalDecisionAnalysisService.scanWithSystemCalibration` /
//! `scanDynamicWithSystemTracking`: auto-locate the rim from hoop-first
//! detections, sample the video at 8 fps, flag every basketball detection that
//! enters an expanded rim trigger zone, cluster nearby hits, and forward all
//! candidates to the cloud decision model for adjudication.

use std::collections::BTreeSet;

use crate::geometry::{Point, Rect};
use crate::inference::ObjectDetector;
use crate::logic::AnalysisLogicService;
use crate::models::{CameraMode, DetectedObject, GoalVerdict, VideoAnalysisConfig, VideoAnalysisError};
use crate::pipeline::FrameSource;

use super::media::{cluster_candidate_hits, expand_and_clamp_box, CandidateHit};
use super::models::GoalCandidate;

pub const DEFAULT_SAMPLE_FPS: f64 = 8.0;
pub const DEFAULT_TRIGGER_MARGIN_X: f64 = 2.5;
pub const DEFAULT_TRIGGER_MARGIN_Y: f64 = 3.0;
pub const DEFAULT_CROP_MARGIN_X: f64 = 4.0;
pub const DEFAULT_CROP_MARGIN_Y: f64 = 5.0;
pub const DEFAULT_BALL_CONFIDENCE_THRESHOLD: f64 = 0.15;

pub const DEFAULT_AUTO_SAMPLE_FPS: f64 = 8.0;
pub const DEFAULT_AUTO_WINDOW_SECONDS: f64 = 15.0;
pub const DEFAULT_AUTO_MAX_SAMPLES: usize = 60;
pub const DEFAULT_AUTO_MIN_DETECTIONS: usize = 6;
pub const DEFAULT_AUTO_MIN_CONFIDENCE: f64 = 0.15;
pub const DEFAULT_AUTO_MAX_WINDOWS: usize = 4;

/// Tuning parameters for fixed/dynamic wide-recall ball candidate scanning.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ScanConfig {
    pub sample_fps: f64,
    pub trigger_margin_x: f64,
    pub trigger_margin_y: f64,
    pub crop_margin_x: f64,
    pub crop_margin_y: f64,
    pub cluster_gap: f64,
    pub max_cluster_span: f64,
    pub ball_confidence_threshold: f64,
}

impl Default for ScanConfig {
    fn default() -> Self {
        Self {
            sample_fps: DEFAULT_SAMPLE_FPS,
            trigger_margin_x: DEFAULT_TRIGGER_MARGIN_X,
            trigger_margin_y: DEFAULT_TRIGGER_MARGIN_Y,
            crop_margin_x: DEFAULT_CROP_MARGIN_X,
            crop_margin_y: DEFAULT_CROP_MARGIN_Y,
            cluster_gap: super::media::DEFAULT_CLUSTER_GAP,
            max_cluster_span: super::media::DEFAULT_MAX_CLUSTER_SPAN,
            ball_confidence_threshold: DEFAULT_BALL_CONFIDENCE_THRESHOLD,
        }
    }
}

/// Tuning parameters for automatic rim localization.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RimDetectConfig {
    pub sample_fps: f64,
    pub window_seconds: f64,
    pub max_samples: usize,
    pub min_detections: usize,
    pub min_confidence: f64,
    pub max_windows: usize,
}

impl Default for RimDetectConfig {
    fn default() -> Self {
        Self {
            sample_fps: DEFAULT_AUTO_SAMPLE_FPS,
            window_seconds: DEFAULT_AUTO_WINDOW_SECONDS,
            max_samples: DEFAULT_AUTO_MAX_SAMPLES,
            min_detections: DEFAULT_AUTO_MIN_DETECTIONS,
            min_confidence: DEFAULT_AUTO_MIN_CONFIDENCE,
            max_windows: DEFAULT_AUTO_MAX_WINDOWS,
        }
    }
}

/// Detections collected inside one bounded rim-localization window.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RimWindowScan {
    pub boxes: Vec<Rect>,
    pub samples: usize,
}

/// Result of a fixed or dynamic wide-recall candidate scan.
#[derive(Debug, Clone, PartialEq)]
pub struct ScanOutcome {
    pub rim_box: Option<Rect>,
    pub candidates: Vec<GoalCandidate>,
    pub frames: usize,
    pub hits: usize,
    pub trigger_zone: Option<Rect>,
    pub crop_box: Option<Rect>,
}

fn median(values: &mut [f64]) -> f64 {
    values.sort_by(|a, b| a.total_cmp(b));
    let n = values.len();
    if n == 0 {
        return 0.0;
    }
    if n % 2 == 1 {
        values[n / 2]
    } else {
        (values[n / 2 - 1] + values[n / 2]) * 0.5
    }
}

fn median_box(boxes: &[Rect]) -> Rect {
    let mut xs: Vec<f64> = boxes.iter().map(|b| b.x).collect();
    let mut ys: Vec<f64> = boxes.iter().map(|b| b.y).collect();
    let mut ws: Vec<f64> = boxes.iter().map(|b| b.width).collect();
    let mut hs: Vec<f64> = boxes.iter().map(|b| b.height).collect();
    Rect::new(
        median(&mut xs),
        median(&mut ys),
        median(&mut ws),
        median(&mut hs),
    )
}

fn clamp_box(box_rect: Rect) -> Rect {
    let width = box_rect.width.clamp(0.0, 1.0);
    let height = box_rect.height.clamp(0.0, 1.0);
    let x = box_rect.x.clamp(0.0, (1.0 - width).max(0.0));
    let y = box_rect.y.clamp(0.0, (1.0 - height).max(0.0));
    Rect::new(x, y, width, height)
}

/// Picks the median of the dominant cluster of rim boxes (aligned with `scanner.py::select_stable_rim_box`).
pub fn select_stable_rim_box(boxes: &[Rect], min_detections: usize) -> Option<Rect> {
    if boxes.len() < min_detections {
        return None;
    }
    let center = median_box(boxes);
    let tolerance = (center.width * 1.5).max(0.02);
    let center_x = center.mid_x();
    let center_y = center.mid_y();
    let inliers: Vec<Rect> = boxes
        .iter()
        .copied()
        .filter(|b| {
            let dist = (b.mid_x() - center_x).hypot(b.mid_y() - center_y);
            let width_ratio = b.width / center.width.max(1e-6);
            let height_ratio = b.height / center.height.max(1e-6);
            dist <= tolerance
                && (0.4..=2.5).contains(&width_ratio)
                && (0.4..=2.5).contains(&height_ratio)
        })
        .collect();
    if inliers.len() < min_detections {
        return None;
    }
    let refined = clamp_box(median_box(&inliers));
    if refined.width <= 0.005 || refined.height <= 0.005 {
        return None;
    }
    Some(refined)
}

/// Samples one window from an already opened `FrameSource` and collects hoop-first rim boxes.
///
/// The caller opens a source limited to `[cursor, window_end]` (with FFmpeg `fps=8` filtering for
/// efficiency); this function also enforces `config.sample_fps` spacing so generic sources behave
/// identically.
pub fn scan_rim_window<S, D>(
    source: &mut S,
    detector: &mut D,
    config: &RimDetectConfig,
    target_labels: &BTreeSet<String>,
    hoop_labels: &BTreeSet<String>,
) -> Result<RimWindowScan, VideoAnalysisError>
where
    S: FrameSource,
    D: ObjectDetector,
{
    let mut query_labels = target_labels.clone();
    query_labels.extend(hoop_labels.iter().cloned());
    let hoop_min_conf = config.min_confidence.max(0.25);
    let interval = 1.0 / config.sample_fps.max(1.0);
    let mut last_sample_ts = f64::NEG_INFINITY;
    let mut samples = 0usize;
    let mut boxes = Vec::new();

    while let Some(frame) = source.next_frame()? {
        let ts = frame.timestamp;
        if ts - last_sample_ts < interval - 0.002 {
            continue;
        }
        last_sample_ts = ts;
        samples += 1;
        let view = frame.as_view();
        let detections = detector.detect(&view, None, Some(&query_labels))?;

        let best_hoop = detections
            .iter()
            .filter(|obj| {
                hoop_labels.contains(&obj.label.to_lowercase())
                    && f64::from(obj.confidence) >= hoop_min_conf
            })
            .max_by(|a, b| a.confidence.total_cmp(&b.confidence));
        if let Some(hoop) = best_hoop {
            boxes.push(AnalysisLogicService::estimate_rim_box_from_hoop(
                hoop.bounding_box.rect(),
            ));
        } else {
            let best_rim = detections
                .iter()
                .filter(|obj| {
                    target_labels.contains(&obj.label.to_lowercase())
                        && f64::from(obj.confidence) >= config.min_confidence
                })
                .max_by(|a, b| a.confidence.total_cmp(&b.confidence));
            if let Some(rim) = best_rim {
                boxes.push(rim.bounding_box.rect());
            }
        }

        if samples >= config.max_samples {
            break;
        }
    }

    Ok(RimWindowScan { boxes, samples })
}

fn ball_center_hit(
    obj: &DetectedObject,
    trigger_zone: Rect,
    rim_box: Rect,
    rim_for_hit: Option<Rect>,
) -> Option<CandidateHit> {
    let cx = obj.bounding_box.center_x();
    let cy = obj.bounding_box.center_y();
    if !trigger_zone.contains_point(Point::new(cx, cy)) {
        return None;
    }
    let distance = (cx - rim_box.mid_x()).hypot(cy - rim_box.mid_y());
    Some(CandidateHit {
        timestamp: obj.timestamp.unwrap_or_default(),
        confidence: f64::from(obj.confidence),
        distance,
        rim_box: rim_for_hit,
    })
}

/// Fixed-camera wide-recall scan: crops to the rim neighborhood, detects basketball-only at
/// `sample_fps`, records every ball center entering the trigger zone, and clusters hits.
pub fn scan_fixed_candidates<S, D, F>(
    source: &mut S,
    detector: &mut D,
    rim_box: Rect,
    config: &ScanConfig,
    ball_labels: &BTreeSet<String>,
    mut on_sample: F,
) -> Result<ScanOutcome, VideoAnalysisError>
where
    S: FrameSource,
    D: ObjectDetector,
    F: FnMut(f64, usize, usize),
{
    let trigger_zone = expand_and_clamp_box(rim_box, config.trigger_margin_x, config.trigger_margin_y);
    let crop_box = expand_and_clamp_box(rim_box, config.crop_margin_x, config.crop_margin_y);
    let interval = 1.0 / config.sample_fps.max(1.0);
    let mut last_sample_ts = f64::NEG_INFINITY;
    let mut frames = 0usize;
    let mut hits: Vec<CandidateHit> = Vec::new();

    while let Some(frame) = source.next_frame()? {
        let ts = frame.timestamp;
        if ts - last_sample_ts < interval - 0.002 {
            continue;
        }
        last_sample_ts = ts;
        frames += 1;
        let view = frame.as_view();
        let detections = detector.detect(&view, Some(crop_box), Some(ball_labels))?;
        for obj in detections {
            if !ball_labels.contains(&obj.label.to_lowercase())
                || f64::from(obj.confidence) < config.ball_confidence_threshold
            {
                continue;
            }
            if let Some(mut hit) = ball_center_hit(&obj, trigger_zone, rim_box, None) {
                hit.timestamp = ts;
                hits.push(hit);
            }
        }
        on_sample(ts, frames, hits.len());
    }

    let candidates = cluster_candidate_hits(&hits, config.cluster_gap, config.max_cluster_span);
    Ok(ScanOutcome {
        rim_box: Some(rim_box),
        candidates,
        frames,
        hits: hits.len(),
        trigger_zone: Some(trigger_zone),
        crop_box: Some(crop_box),
    })
}

/// Dynamic-camera wide-recall scan: runs full-frame hoop-first rim tracking on every sampled frame
/// and records the active rim box on each trigger-zone ball hit so candidates can use wide ROI crops.
pub fn scan_dynamic_candidates<S, D, F>(
    source: &mut S,
    detector: &mut D,
    initial_rim_box: Option<Rect>,
    config: &ScanConfig,
    analysis_config: &VideoAnalysisConfig,
    mut on_sample: F,
) -> Result<ScanOutcome, VideoAnalysisError>
where
    S: FrameSource,
    D: ObjectDetector,
    F: FnMut(f64, usize, usize),
{
    let mut dyn_cfg = analysis_config.clone();
    dyn_cfg.camera_mode = CameraMode::Dynamic;
    dyn_cfg.initial_calibrated_box = initial_rim_box;
    let mut logic = AnalysisLogicService::new(dyn_cfg);

    let ball_labels: BTreeSet<String> = analysis_config
        .object_labels
        .iter()
        .map(|s| s.to_lowercase())
        .collect();
    let dynamic_labels: BTreeSet<String> = analysis_config
        .target_labels
        .iter()
        .chain(analysis_config.hoop_fallback_labels.iter())
        .chain(analysis_config.object_labels.iter())
        .map(|s| s.to_lowercase())
        .collect();

    let interval = 1.0 / config.sample_fps.max(1.0);
    let mut last_sample_ts = f64::NEG_INFINITY;
    let mut frames = 0usize;
    let mut hits: Vec<CandidateHit> = Vec::new();
    let mut first_found_rim = logic.locked_rim_box();
    let mut last_known_rim = logic.locked_rim_box();

    while let Some(frame) = source.next_frame()? {
        let ts = frame.timestamp;
        if ts - last_sample_ts < interval - 0.002 {
            continue;
        }
        last_sample_ts = ts;
        frames += 1;
        let view = frame.as_view();
        let detections = detector.detect(&view, None, Some(&dynamic_labels))?;
        if let Some(active_rim) = logic.update_dynamic_rim_for_external_scan(&detections, ts) {
            if first_found_rim.is_none() {
                first_found_rim = Some(active_rim);
            }
            last_known_rim = Some(active_rim);
            let trigger_zone =
                expand_and_clamp_box(active_rim, config.trigger_margin_x, config.trigger_margin_y);
            for obj in &detections {
                if !ball_labels.contains(&obj.label.to_lowercase())
                    || f64::from(obj.confidence) < config.ball_confidence_threshold
                {
                    continue;
                }
                if let Some(mut hit) =
                    ball_center_hit(obj, trigger_zone, active_rim, Some(active_rim))
                {
                    hit.timestamp = ts;
                    hits.push(hit);
                }
            }
        }
        on_sample(ts, frames, hits.len());
    }

    let summary_rim = last_known_rim.or(first_found_rim);
    let candidates = cluster_candidate_hits(&hits, config.cluster_gap, config.max_cluster_span);
    Ok(ScanOutcome {
        rim_box: summary_rim,
        candidates,
        frames,
        hits: hits.len(),
        trigger_zone: None,
        crop_box: None,
    })
}

/// Normalizes a wide-scan candidate for cloud adjudication: no on-device verdict exists, so mark
/// it ambiguous (never emit a local "made" fallback) and drop local evidence.
pub fn mark_scan_candidate(candidate: &mut GoalCandidate) {
    candidate.local_verdict = GoalVerdict::Ambiguous;
    candidate.local_evidence = None;
}
