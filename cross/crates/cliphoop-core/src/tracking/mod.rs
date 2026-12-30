pub mod byte_track;
pub mod kalman;
pub mod legacy;
pub mod oc_sort;

use std::collections::{BTreeMap, BTreeSet};

use crate::geometry::{Point, Rect};
use crate::models::{BallTrackerKind, DetectedObject};

pub use byte_track::ByteTrackBallTracker;
pub use kalman::{BallAxisKalman, BallKalmanFilter};
pub use legacy::LegacyBallTracker;
pub use oc_sort::OCSortBallTracker;

/// Single-frame tracker output consumed by the goal state machine.
#[derive(Debug, Clone, PartialEq)]
pub struct BallTrackState {
    pub box_rect: Rect,
    pub confidence: f32,
    pub track_id: usize,
    /// True when the box comes from Kalman prediction rather than a detection in this frame.
    pub is_predicted: bool,
    /// Whether this observation is continuous with the track's previous real observation.
    pub is_continuous: bool,
    pub previous_observed_center: Option<Point>,
    pub previous_observed_timestamp: Option<f64>,
}

/// Unified basketball tracker interface.
pub trait BallTracker: Send {
    fn reset(&mut self);

    fn update(
        &mut self,
        detections: &[DetectedObject],
        timestamp: f64,
        rim_center: Point,
    ) -> Option<BallTrackState>;
}

pub fn make_ball_tracker(kind: BallTrackerKind) -> Box<dyn BallTracker> {
    match kind {
        BallTrackerKind::Legacy => Box::new(LegacyBallTracker::new()),
        BallTrackerKind::ByteTrack => Box::new(ByteTrackBallTracker::new()),
        BallTrackerKind::OcSort => Box::new(OCSortBallTracker::new()),
    }
}

#[derive(Debug, Clone, Copy)]
pub(crate) struct BallObservation {
    pub box_rect: Rect,
    pub confidence: f32,
}

impl BallObservation {
    pub fn from_detected(detected: &DetectedObject) -> Self {
        Self {
            box_rect: detected.bounding_box.rect(),
            confidence: detected.confidence,
        }
    }

    pub fn center(self) -> Point {
        self.box_rect.center()
    }
}

#[derive(Debug, Clone)]
pub(crate) struct BallTrack {
    pub id: usize,
    pub filter: BallKalmanFilter,
    pub last_box: Rect,
    pub last_confidence: f32,
    pub last_observed_center: Point,
    pub last_observed_timestamp: f64,
    pub missed_frames: usize,
    pub hits: usize,
    pub matched_this_update: bool,
}

impl BallTrack {
    pub fn predicted_box(&self) -> Rect {
        let center = self.filter.center();
        Rect::new(
            center.x - self.last_box.width * 0.5,
            center.y - self.last_box.height * 0.5,
            self.last_box.width,
            self.last_box.height,
        )
    }

    /// Velocity- and time-gap-aware association gate for small fast basketballs.
    pub fn movement_gate(&self, timestamp: f64) -> f64 {
        let vel = self.filter.velocity();
        let speed = vel.x.hypot(vel.y);
        let dt = (timestamp - self.last_observed_timestamp).max(0.01);
        (speed * dt * 1.5 + 0.04).clamp(0.10, 0.18)
    }
}

#[derive(Debug, Clone, Copy)]
pub(crate) struct AssociationCandidate {
    pub track_id: usize,
    pub box_rect: Rect,
    pub predicted_center: Point,
    pub gate: f64,
    pub velocity: Point,
}

/// Greedy matching: pairs qualify if IoU >= `min_iou` or center distance <= `candidate.gate`.
pub(crate) fn greedy_associate(
    detections: &BTreeMap<usize, BallObservation>,
    candidates: &[AssociationCandidate],
    min_iou: f64,
    direction_bonus: f64,
) -> Vec<(usize, usize)> {
    let mut pairs: Vec<(f64, usize, usize)> = Vec::new();

    for (&det_idx, observation) in detections {
        for candidate in candidates {
            let iou = observation.box_rect.iou(candidate.box_rect);
            let distance = observation.center().distance_to(candidate.predicted_center);
            if iou < min_iou && distance > candidate.gate {
                continue;
            }

            let mut score = iou;
            if direction_bonus > 0.0 {
                let speed = candidate.velocity.x.hypot(candidate.velocity.y);
                if speed > 1e-6 {
                    let dx = observation.center().x - candidate.predicted_center.x;
                    let dy = observation.center().y - candidate.predicted_center.y;
                    let norm = dx.hypot(dy);
                    if norm > 1e-6 {
                        let cosine =
                            (candidate.velocity.x * dx + candidate.velocity.y * dy) / (speed * norm);
                        score += direction_bonus * cosine.max(0.0);
                    }
                }
            }
            pairs.push((score, det_idx, candidate.track_id));
        }
    }

    pairs.sort_by(|a, b| b.0.total_cmp(&a.0));

    let mut used_detections = BTreeSet::new();
    let mut used_tracks = BTreeSet::new();
    let mut matches = Vec::new();
    for (_, det_idx, track_id) in pairs {
        if used_detections.contains(&det_idx) || used_tracks.contains(&track_id) {
            continue;
        }
        used_detections.insert(det_idx);
        used_tracks.insert(track_id);
        matches.push((det_idx, track_id));
    }
    matches
}

pub(crate) fn select_primary_state(
    states: &BTreeMap<usize, BallTrackState>,
    observed_ids: &BTreeSet<usize>,
    rim_center: Point,
) -> Option<BallTrackState> {
    let primary_id = if !observed_ids.is_empty() {
        observed_ids
            .iter()
            .copied()
            .min_by(|lhs, rhs| compare_track_distance(states, *lhs, *rhs, rim_center))?
    } else {
        states
            .keys()
            .copied()
            .min_by(|lhs, rhs| compare_track_distance(states, *lhs, *rhs, rim_center))?
    };
    states.get(&primary_id).cloned()
}

fn compare_track_distance(
    states: &BTreeMap<usize, BallTrackState>,
    lhs: usize,
    rhs: usize,
    rim_center: Point,
) -> std::cmp::Ordering {
    let lhs_dist = states
        .get(&lhs)
        .map(|s| s.box_rect.center().distance_to(rim_center))
        .unwrap_or(f64::INFINITY);
    let rhs_dist = states
        .get(&rhs)
        .map(|s| s.box_rect.center().distance_to(rim_center))
        .unwrap_or(f64::INFINITY);
    lhs_dist.total_cmp(&rhs_dist)
}
