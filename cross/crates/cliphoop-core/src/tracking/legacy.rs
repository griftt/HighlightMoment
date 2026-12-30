use crate::geometry::Point;
use crate::models::DetectedObject;
use crate::tracking::{BallTrackState, BallTracker};

/// Baseline ball tracker: picks detection nearest rim and checks fixed jump-distance continuity.
#[derive(Debug, Clone)]
pub struct LegacyBallTracker {
    last_center: Option<Point>,
    last_timestamp: f64,
}

impl Default for LegacyBallTracker {
    fn default() -> Self {
        Self::new()
    }
}

impl LegacyBallTracker {
    const MAX_CONTINUITY_GAP: f64 = 0.5;
    const MAX_JUMP_DISTANCE: f64 = 0.18;

    pub fn new() -> Self {
        Self {
            last_center: None,
            last_timestamp: -10.0,
        }
    }
}

impl BallTracker for LegacyBallTracker {
    fn reset(&mut self) {
        self.last_center = None;
        self.last_timestamp = -10.0;
    }

    fn update(
        &mut self,
        detections: &[DetectedObject],
        timestamp: f64,
        rim_center: Point,
    ) -> Option<BallTrackState> {
        if detections.is_empty() {
            return None;
        }

        let primary = if detections.len() == 1 {
            &detections[0]
        } else {
            detections.iter().min_by(|lhs, rhs| {
                let lhs_dist = (lhs.bounding_box.center_x() - rim_center.x)
                    .hypot(lhs.bounding_box.center_y() - rim_center.y);
                let rhs_dist = (rhs.bounding_box.center_x() - rim_center.x)
                    .hypot(rhs.bounding_box.center_y() - rim_center.y);
                lhs_dist.total_cmp(&rhs_dist)
            })?
        };

        let center = Point::new(
            primary.bounding_box.center_x(),
            primary.bounding_box.center_y(),
        );
        let dt = timestamp - self.last_timestamp;
        let jump_distance = self
            .last_center
            .map(|prev| center.distance_to(prev))
            .unwrap_or(1.0);
        let is_continuous = self.last_center.is_some()
            && dt > 0.0
            && dt < Self::MAX_CONTINUITY_GAP
            && jump_distance < Self::MAX_JUMP_DISTANCE;

        let state = BallTrackState {
            box_rect: primary.bounding_box.rect(),
            confidence: primary.confidence,
            track_id: 1,
            is_predicted: false,
            is_continuous,
            previous_observed_center: self.last_center,
            previous_observed_timestamp: self.last_center.map(|_| self.last_timestamp),
        };

        self.last_center = Some(center);
        self.last_timestamp = timestamp;
        Some(state)
    }
}
