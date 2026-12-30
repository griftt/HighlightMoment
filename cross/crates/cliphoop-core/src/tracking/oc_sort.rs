use std::collections::{BTreeMap, BTreeSet};

use crate::geometry::Point;
use crate::models::DetectedObject;
use crate::tracking::kalman::BallKalmanFilter;
use crate::tracking::{
    greedy_associate, select_primary_state, AssociationCandidate, BallObservation, BallTrack,
    BallTrackState, BallTracker,
};

/// OC-SORT style basketball tracker: direction-consistent association + observation-centric recovery (OCM).
#[derive(Debug, Clone)]
pub struct OCSortBallTracker {
    tracks: BTreeMap<usize, BallTrack>,
    next_id: usize,
}

impl Default for OCSortBallTracker {
    fn default() -> Self {
        Self::new()
    }
}

impl OCSortBallTracker {
    const MIN_IOU_THRESHOLD: f64 = 0.05;
    const DIRECTION_BONUS: f64 = 0.20;
    const MAX_LOST_TIME: f64 = 0.60;
    const MAX_CONTINUITY_GAP: f64 = 0.50;

    pub fn new() -> Self {
        Self {
            tracks: BTreeMap::new(),
            next_id: 1,
        }
    }

    fn apply(
        &mut self,
        observation: &BallObservation,
        track_id: usize,
        timestamp: f64,
        states: &mut BTreeMap<usize, BallTrackState>,
    ) {
        let Some(track) = self.tracks.get_mut(&track_id) else {
            return;
        };

        let previous_center = track.last_observed_center;
        let previous_timestamp = track.last_observed_timestamp;
        let gap = timestamp - previous_timestamp;
        let was_lost = track.missed_frames > 0;

        // OCM: reconstruct velocity from true displacement when re-acquiring after misses.
        if was_lost && gap > 0.0 {
            let observed_velocity = Point::new(
                (observation.center().x - previous_center.x) / gap,
                (observation.center().y - previous_center.y) / gap,
            );
            track
                .filter
                .reset(previous_center, previous_timestamp, observed_velocity);
            track.filter.predict(timestamp);
        }

        track.filter.update(observation.center());
        track.last_box = observation.box_rect;
        track.last_confidence = observation.confidence;
        track.last_observed_center = observation.center();
        track.last_observed_timestamp = timestamp;
        track.missed_frames = 0;
        track.hits += 1;
        track.matched_this_update = true;

        let is_continuous = gap > 0.0 && gap <= Self::MAX_CONTINUITY_GAP;
        states.insert(
            track_id,
            BallTrackState {
                box_rect: observation.box_rect,
                confidence: observation.confidence,
                track_id,
                is_predicted: false,
                is_continuous,
                previous_observed_center: Some(previous_center),
                previous_observed_timestamp: Some(previous_timestamp),
            },
        );
    }

    fn prune_expired_tracks(&mut self, timestamp: f64) {
        self.tracks
            .retain(|_, track| timestamp - track.last_observed_timestamp <= Self::MAX_LOST_TIME);
    }

    fn predict_tracks(&mut self, timestamp: f64) {
        for track in self.tracks.values_mut() {
            track.filter.predict(timestamp);
        }
    }
}

impl BallTracker for OCSortBallTracker {
    fn reset(&mut self) {
        self.tracks.clear();
        self.next_id = 1;
    }

    fn update(
        &mut self,
        detections: &[DetectedObject],
        timestamp: f64,
        rim_center: Point,
    ) -> Option<BallTrackState> {
        self.prune_expired_tracks(timestamp);
        self.predict_tracks(timestamp);

        let mut observations = BTreeMap::new();
        for (index, detection) in detections.iter().enumerate() {
            observations.insert(index, BallObservation::from_detected(detection));
        }

        let candidates: Vec<AssociationCandidate> = self
            .tracks
            .values()
            .map(|track| AssociationCandidate {
                track_id: track.id,
                box_rect: track.predicted_box(),
                predicted_center: track.filter.center(),
                gate: track.movement_gate(timestamp),
                velocity: track.filter.velocity(),
            })
            .collect();

        let matches = greedy_associate(
            &observations,
            &candidates,
            Self::MIN_IOU_THRESHOLD,
            Self::DIRECTION_BONUS,
        );

        let mut states = BTreeMap::new();
        let mut observed_ids = BTreeSet::new();
        let mut matched_detections = BTreeSet::new();
        let mut matched_tracks = BTreeSet::new();

        for (det_idx, track_id) in matches {
            if let Some(observation) = observations.get(&det_idx) {
                matched_detections.insert(det_idx);
                matched_tracks.insert(track_id);
                self.apply(observation, track_id, timestamp, &mut states);
                observed_ids.insert(track_id);
            }
        }

        // Unmatched detections spawn new tracks.
        for (&det_idx, observation) in &observations {
            if matched_detections.contains(&det_idx) {
                continue;
            }
            let track_id = self.next_id;
            self.next_id += 1;
            let track = BallTrack {
                id: track_id,
                filter: BallKalmanFilter::new(observation.center(), timestamp),
                last_box: observation.box_rect,
                last_confidence: observation.confidence,
                last_observed_center: observation.center(),
                last_observed_timestamp: timestamp,
                missed_frames: 0,
                hits: 1,
                matched_this_update: true,
            };
            self.tracks.insert(track_id, track);
            matched_tracks.insert(track_id);
            observed_ids.insert(track_id);
            states.insert(
                track_id,
                BallTrackState {
                    box_rect: observation.box_rect,
                    confidence: observation.confidence,
                    track_id,
                    is_predicted: false,
                    is_continuous: false,
                    previous_observed_center: None,
                    previous_observed_timestamp: None,
                },
            );
        }

        // Unmatched tracks emit predicted states.
        for (&track_id, track) in &mut self.tracks {
            if matched_tracks.contains(&track_id) {
                continue;
            }
            track.missed_frames += 1;
            track.matched_this_update = false;
            states.insert(
                track_id,
                BallTrackState {
                    box_rect: track.predicted_box(),
                    confidence: track.last_confidence,
                    track_id,
                    is_predicted: true,
                    is_continuous: false,
                    previous_observed_center: Some(track.last_observed_center),
                    previous_observed_timestamp: Some(track.last_observed_timestamp),
                },
            );
        }

        select_primary_state(&states, &observed_ids, rim_center)
    }
}
