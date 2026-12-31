use std::collections::BTreeSet;

use crate::geometry::{Point, Rect};
use crate::models::{
    AnalysisEvent, CameraMode, DetectedObject, DetectionSensitivity, GoalEvidence,
    GoalStage2Outcome, GoalVerdict, VideoAnalysisConfig,
};
use crate::tracking::{make_ball_tracker, BallTracker};

/// Source of the active rim anchor box.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RimSource {
    None,
    Hoop,
    RimFallback,
}

#[derive(Debug, Clone, Copy)]
struct SensitivityParams {
    entry_inset_ratio: f64,
    max_core_u: f64,
    max_drift_factor: f64,
    max_drift_ratio: f64,
    min_drop_factor: f64,
    min_drop_floor: f64,
    enable_net_only_fallback: bool,
    entry_proximity_factor: f64,
}

impl SensitivityParams {
    const fn from_mode(mode: DetectionSensitivity) -> Self {
        match mode {
            DetectionSensitivity::Strict => Self {
                entry_inset_ratio: 0.10,
                max_core_u: 0.28,
                max_drift_factor: 0.38,
                max_drift_ratio: 1.45,
                min_drop_factor: 0.65,
                min_drop_floor: 0.016,
                enable_net_only_fallback: false,
                entry_proximity_factor: 0.30,
            },
            DetectionSensitivity::Balanced => Self {
                entry_inset_ratio: 0.05,
                max_core_u: 0.34,
                max_drift_factor: 0.48,
                max_drift_ratio: 1.75,
                min_drop_factor: 0.55,
                min_drop_floor: 0.014,
                enable_net_only_fallback: false,
                entry_proximity_factor: 0.50,
            },
            DetectionSensitivity::HighRecall => Self {
                entry_inset_ratio: -0.04,
                max_core_u: 0.45,
                max_drift_factor: 0.68,
                max_drift_ratio: 2.30,
                min_drop_factor: 0.40,
                min_drop_floor: 0.010,
                enable_net_only_fallback: true,
                entry_proximity_factor: 0.80,
            },
        }
    }
}

#[derive(Debug, Clone)]
struct PendingGoal {
    entry_time: f64,
    entry_position: Point,
    highest_y: f64,
    min_core_u: f64,
    last_ball_time: f64,
    last_above_rim_time: f64,
    below_zone_frames: usize,
    moving_up_streak: usize,
    lateral_exit_streak: usize,
    drift_streak: usize,
    max_drop: f64,
    max_drift: f64,
    max_rim_ball_width_ratio: f64,
    max_net_ball_width_ratio: f64,
}

/// Two-stage basketball goal-detection state machine with fixed/dynamic rim tracking.
pub struct AnalysisLogicService {
    config: VideoAnalysisConfig,
    ball_tracker: Box<dyn BallTracker>,

    // Calibration state
    is_calibrated: bool,
    calibration_buffer: Vec<Rect>,
    calibration_hoop_buffer: Vec<Rect>,
    target_box: Option<Rect>,
    target_zone: Option<Rect>,
    proximity_zone: Option<Rect>,
    below_target_zone: Option<Rect>,
    pending_recalibration_box: Option<Rect>,
    pending_recalibration_hoop_box: Option<Rect>,
    needs_followup_rim_check: bool,

    // Dynamic camera rim tracking state
    hoop_fallback_labels: BTreeSet<String>,
    current_hoop_box: Option<Rect>,
    consecutive_hoop_misses: usize,
    consecutive_total_misses: usize,
    pending_jump_box: Option<Rect>,
    pending_jump_timestamp: f64,
    pending_jump_last_seen: f64,
    pending_jump_count: usize,
    last_rim_source: RimSource,
    did_snap_dynamic_rim: bool,

    // Adaptive dense sampling window
    dense_sampling_until: f64,
    current_timestamp: f64,

    // Two-stage pass-through state
    last_rim_entry_time: f64,
    last_rim_entry_pos: Option<Point>,
    highest_rim_entry_y: Option<f64>,
    min_rim_entry_normalized_offset: f64,
    last_event_time: f64,
    net_plunge_streak: usize,
    net_plunge_start_y: f64,
    pending_goal: Option<PendingGoal>,

    last_missed_evidence: Option<GoalEvidence>,
    last_missed_at: Option<f64>,

    target_labels: BTreeSet<String>,
    object_labels: BTreeSet<String>,
    logs: Vec<String>,
}

impl AnalysisLogicService {
    const RIM_FALLBACK_MISS_THRESHOLD: usize = 3;
    const DYNAMIC_SNAP_AFTER_MISSES: usize = 15;
    const DYNAMIC_JUMP_THRESHOLD: f64 = 0.12;
    const DYNAMIC_JUMP_CONFIRM_RADIUS: f64 = 0.06;
    const DYNAMIC_JUMP_CONFIRM_FRAMES: usize = 2;
    const DYNAMIC_JUMP_CONFIRM_DURATION: f64 = 0.25;
    const DYNAMIC_JUMP_PENDING_EXPIRY: f64 = 0.60;
    const DYNAMIC_HOOP_EMA_ALPHA: f64 = 0.35;
    const DYNAMIC_RIM_EMA_ALPHA: f64 = 0.30;

    const AMBIGUOUS_BALL_LOSS_GRACE: f64 = 1.35;
    const STRONG_EVIDENCE_FRAMES: usize = 3;
    const MIN_CONFIRMED_BELOW_ZONE_FRAMES: usize = 2;
    const MIN_NET_TO_RIM_BALL_WIDTH_RATIO: f64 = 0.5;
    const REBOUND_DY: f64 = -0.008;
    const LATERAL_EXIT_HALF_WIDTH_FACTOR: f64 = 0.9;
    const DRIFT_EXIT_HALF_WIDTH_FACTOR: f64 = 1.5;

    pub fn new(config: VideoAnalysisConfig) -> Self {
        let target_labels = config.target_labels.clone();
        let object_labels = config.object_labels.clone();
        Self::with_labels(config, target_labels, object_labels)
    }

    pub fn with_labels(
        config: VideoAnalysisConfig,
        target_labels: BTreeSet<String>,
        object_labels: BTreeSet<String>,
    ) -> Self {
        let ball_tracker = make_ball_tracker(config.ball_tracker);
        let target_labels = target_labels
            .into_iter()
            .map(|s| s.to_lowercase())
            .collect();
        let hoop_fallback_labels = config
            .hoop_fallback_labels
            .iter()
            .map(|s| s.to_lowercase())
            .collect();
        let object_labels = object_labels
            .into_iter()
            .map(|s| s.to_lowercase())
            .collect();

        let preset_box = config.initial_calibrated_box;
        let mut service = Self {
            config,
            ball_tracker,
            is_calibrated: false,
            calibration_buffer: Vec::new(),
            calibration_hoop_buffer: Vec::new(),
            target_box: None,
            target_zone: None,
            proximity_zone: None,
            below_target_zone: None,
            pending_recalibration_box: None,
            pending_recalibration_hoop_box: None,
            needs_followup_rim_check: false,
            hoop_fallback_labels,
            current_hoop_box: None,
            consecutive_hoop_misses: 0,
            consecutive_total_misses: 0,
            pending_jump_box: None,
            pending_jump_timestamp: -10.0,
            pending_jump_last_seen: -10.0,
            pending_jump_count: 0,
            last_rim_source: RimSource::None,
            did_snap_dynamic_rim: false,
            dense_sampling_until: -10.0,
            current_timestamp: 0.0,
            last_rim_entry_time: -10.0,
            last_rim_entry_pos: None,
            highest_rim_entry_y: None,
            min_rim_entry_normalized_offset: 1.0,
            last_event_time: -10.0,
            net_plunge_streak: 0,
            net_plunge_start_y: 0.0,
            pending_goal: None,
            last_missed_evidence: None,
            last_missed_at: None,
            target_labels,
            object_labels,
            logs: Vec::new(),
        };

        if let Some(box_rect) = preset_box {
            if box_rect.width > 0.005 && box_rect.height > 0.005 {
                service.update_zones(box_rect);
                service.is_calibrated = true;
                service.needs_followup_rim_check = true;
            }
        }

        service
    }

    /// Estimates the pure iron rim box from a full hoop (rim + net) box using empirical 4-class stats:
    /// `rim_w/hoop_w = 1.000`, `rim_h/hoop_h p50 = 0.360`, `top offset = 0.02`.
    pub fn estimate_rim_box_from_hoop(hoop_box: Rect) -> Rect {
        Rect::new(
            hoop_box.x,
            hoop_box.y + hoop_box.height * 0.02,
            hoop_box.width,
            (hoop_box.height * 0.36).max(0.005),
        )
    }

    /// Determines whether locked-rim ROI cropping should be enabled.
    /// Always enabled when `config_enabled` is true; otherwise auto-enables for distant small rims (`width < 0.055`).
    pub fn should_apply_locked_rim_roi(
        rim_box: Rect,
        oriented_aspect: f64,
        config_enabled: bool,
    ) -> bool {
        if config_enabled {
            return true;
        }
        let _safe_aspect = oriented_aspect.max(0.1);
        let distant_rim_trigger = 0.055;
        rim_box.width > 0.0 && rim_box.width < distant_rim_trigger
    }

    /// Computes a 1:1 pixel-aspect-ratio normalized ROI around the locked rim.
    ///
    /// - Medium/close rims (`width >= 0.055`): keeps `0.70 x 0.86` minimum span.
    /// - Distant small rims (`width < 0.055`): tightens ROI so rim occupies ~8.5% of a 640x640 input.
    pub fn compute_locked_rim_roi(rim_box: Rect, oriented_aspect: f64) -> Rect {
        let safe_aspect = oriented_aspect.max(0.1);
        let default_min_roi_span = 0.70;
        let distant_rim_trigger = 0.055;
        let target_rim_span_in_roi = 0.085;
        let distant_min_roi_span = 0.28;

        let (rw, rh) = if safe_aspect >= 1.0 {
            if rim_box.width > 0.0 && rim_box.width < distant_rim_trigger {
                let rw = (rim_box.width / target_rim_span_in_roi)
                    .clamp(distant_min_roi_span, default_min_roi_span);
                let rh = (rw * safe_aspect).clamp(0.35, 0.86);
                (rw, rh)
            } else {
                let rh = (rim_box.height * 7.5).clamp(0.86, 1.0);
                let rw = (rh / safe_aspect).clamp(default_min_roi_span, 1.0);
                (rw, rh)
            }
        } else {
            let rim_span = if rim_box.width > 0.0 {
                rim_box.width
            } else {
                rim_box.height
            };
            if rim_span > 0.0 && rim_span < distant_rim_trigger {
                let rw = (rim_span / target_rim_span_in_roi)
                    .clamp(distant_min_roi_span, default_min_roi_span);
                let rh = (rw * safe_aspect).clamp(0.35, 0.86);
                (rw, rh)
            } else {
                let rw = (rim_box.width * 7.5).clamp(0.86, 1.0);
                let rh = (rw * safe_aspect).clamp(default_min_roi_span, 1.0);
                (rw, rh)
            }
        };

        let origin_x = (rim_box.mid_x() - rw * 0.5).clamp(0.0, 1.0 - rw);
        let origin_y = (rim_box.mid_y() - rh * 0.40).clamp(0.0, 1.0 - rh);
        Rect::new(origin_x, origin_y, rw, rh)
    }

    /// Maps raw-frame detections into upright normalized coordinates when `config.rotate180` is enabled.
    pub fn normalize_detections(&self, objects: &[DetectedObject]) -> Vec<DetectedObject> {
        if self.config.rotate180 {
            objects.iter().map(DetectedObject::rotated_180).collect()
        } else {
            objects.to_vec()
        }
    }

    /// Convenience entry point for backends that run inference on unrotated raw frames:
    /// automatically flips normalized coordinates 180 degrees when `config.rotate180` is true.
    pub fn process_raw_frame(
        &mut self,
        objects: &[DetectedObject],
        timestamp: f64,
    ) -> Option<AnalysisEvent> {
        if self.config.rotate180 {
            let normalized = self.normalize_detections(objects);
            self.process_frame(&normalized, timestamp)
        } else {
            self.process_frame(objects, timestamp)
        }
    }

    /// Processes a single frame whose detections are already in upright normalized coordinates.
    pub fn process_frame(
        &mut self,
        objects: &[DetectedObject],
        timestamp: f64,
    ) -> Option<AnalysisEvent> {
        self.current_timestamp = timestamp;
        if !self.is_calibrated {
            self.process_calibration(objects)
        } else {
            self.process_event_detection(objects, timestamp)
        }
    }

    pub fn is_calibrated(&self) -> bool {
        self.is_calibrated
    }

    pub fn locked_rim_box(&self) -> Option<Rect> {
        self.target_box
    }

    pub fn current_below_target_zone(&self) -> Option<Rect> {
        self.below_target_zone
    }

    pub fn current_target_zone(&self) -> Option<Rect> {
        self.target_zone
    }

    pub fn needs_followup_rim_check(&self) -> bool {
        self.needs_followup_rim_check
    }

    pub fn last_rim_source(&self) -> RimSource {
        self.last_rim_source
    }

    pub fn did_snap_dynamic_rim(&self) -> bool {
        self.did_snap_dynamic_rim
    }

    pub fn should_use_dense_sampling(&self) -> bool {
        self.current_timestamp <= self.dense_sampling_until
    }

    pub fn last_missed_evidence(&self) -> Option<&GoalEvidence> {
        self.last_missed_evidence.as_ref()
    }

    pub fn last_missed_at(&self) -> Option<f64> {
        self.last_missed_at
    }

    pub fn logs(&self) -> &[String] {
        &self.logs
    }

    pub fn should_run_periodic_recalibration(&self, timestamp: f64, last_check_time: f64) -> bool {
        if !self.is_calibrated || self.config.camera_mode != CameraMode::Fixed {
            return false;
        }
        if self.needs_followup_rim_check {
            return true;
        }
        self.config
            .periodic_recalibration_interval
            .is_some_and(|interval| interval > 0.0 && timestamp - last_check_time >= interval)
    }

    /// Periodic silent rim recalibration (hoop preferred, rim fallback) requiring 2-frame confirmation.
    pub fn check_periodic_rim_recalibration(&mut self, objects: &[DetectedObject], timestamp: f64) {
        if !self.is_calibrated {
            return;
        }
        let Some(current_rim) = self.target_box else {
            return;
        };

        let min_conf = self.config.inference_config.confidence_threshold.max(0.40);
        let best_hoop = objects
            .iter()
            .filter(|obj| {
                self.hoop_fallback_labels
                    .contains(&obj.label.to_lowercase())
                    && obj.confidence >= min_conf
            })
            .max_by(|a, b| a.confidence.total_cmp(&b.confidence));

        let (candidate_rim, candidate_hoop) = if let Some(hoop) = best_hoop {
            let rect = hoop.bounding_box.rect();
            (Self::estimate_rim_box_from_hoop(rect), Some(rect))
        } else {
            let best_rim = objects
                .iter()
                .filter(|obj| {
                    self.target_labels.contains(&obj.label.to_lowercase())
                        && obj.confidence >= min_conf
                })
                .max_by(|a, b| a.confidence.total_cmp(&b.confidence));
            let Some(best) = best_rim else {
                self.pending_recalibration_box = None;
                self.pending_recalibration_hoop_box = None;
                self.needs_followup_rim_check = false;
                return;
            };
            (best.bounding_box.rect(), None)
        };

        let shift = (candidate_rim.mid_x() - current_rim.mid_x())
            .hypot(candidate_rim.mid_y() - current_rim.mid_y());
        if !(0.008..=0.20).contains(&shift) {
            self.pending_recalibration_box = None;
            self.pending_recalibration_hoop_box = None;
            self.needs_followup_rim_check = false;
            return;
        }

        if let Some(pending) = self.pending_recalibration_box {
            let diff_from_pending = (candidate_rim.mid_x() - pending.mid_x())
                .hypot(candidate_rim.mid_y() - pending.mid_y());
            if diff_from_pending <= 0.015 {
                if let Some(new_hoop) = candidate_hoop.or(self.pending_recalibration_hoop_box) {
                    let base_hoop = self.current_hoop_box.unwrap_or(new_hoop);
                    let smoothed_hoop = Rect::new(
                        base_hoop.x * 0.25 + new_hoop.x * 0.75,
                        base_hoop.y * 0.25 + new_hoop.y * 0.75,
                        base_hoop.width * 0.25 + new_hoop.width * 0.75,
                        base_hoop.height * 0.25 + new_hoop.height * 0.75,
                    );
                    self.update_zones_for_hoop(smoothed_hoop);
                    self.last_rim_source = RimSource::Hoop;
                    self.push_log(format!(
                        "periodic recalibration (hoop) at {:.0}s -> ({:.3}, {:.3})",
                        timestamp,
                        self.target_box.map(|r| r.mid_x()).unwrap_or(0.0),
                        self.target_box.map(|r| r.mid_y()).unwrap_or(0.0),
                    ));
                } else {
                    let smoothed = Rect::new(
                        current_rim.x * 0.25 + candidate_rim.x * 0.75,
                        current_rim.y * 0.25 + candidate_rim.y * 0.75,
                        current_rim.width * 0.25 + candidate_rim.width * 0.75,
                        current_rim.height * 0.25 + candidate_rim.height * 0.75,
                    );
                    self.update_zones(smoothed);
                    self.last_rim_source = RimSource::RimFallback;
                    self.push_log(format!(
                        "periodic recalibration (rimFallback) at {:.0}s -> ({:.3}, {:.3})",
                        timestamp,
                        smoothed.mid_x(),
                        smoothed.mid_y(),
                    ));
                }
                self.pending_recalibration_box = None;
                self.pending_recalibration_hoop_box = None;
                self.needs_followup_rim_check = false;
            } else {
                self.pending_recalibration_box = Some(candidate_rim);
                self.pending_recalibration_hoop_box = candidate_hoop;
                self.needs_followup_rim_check = true;
            }
        } else {
            self.pending_recalibration_box = Some(candidate_rim);
            self.pending_recalibration_hoop_box = candidate_hoop;
            self.needs_followup_rim_check = true;
        }
    }

    /// Reuses the dynamic hoop-first / rim-fallback tracking logic for external scans.
    pub fn update_dynamic_rim_for_external_scan(
        &mut self,
        objects: &[DetectedObject],
        timestamp: f64,
    ) -> Option<Rect> {
        self.current_timestamp = timestamp;
        if !self.is_calibrated {
            let _ = self.process_calibration(objects);
            return self.target_box;
        }
        self.update_dynamic_rim(objects, timestamp);
        self.target_box
    }

    /// Flushes any pending goal at the end of a video.
    pub fn flush_pending_goal(&mut self, timestamp: f64) -> Option<AnalysisEvent> {
        let pending = self.pending_goal.clone()?;
        let outcome = if pending.below_zone_frames < Self::STRONG_EVIDENCE_FRAMES {
            GoalStage2Outcome::InsufficientFrames
        } else {
            GoalStage2Outcome::InsufficientDrop
        };
        self.finish_pending(pending, outcome, timestamp)
    }

    fn process_calibration(&mut self, objects: &[DetectedObject]) -> Option<AnalysisEvent> {
        let required_samples = if self.config.camera_mode == CameraMode::Dynamic {
            self.config.calibration_frames.min(3)
        } else {
            self.config.calibration_frames
        };
        let hoop_min_conf = self.config.inference_config.confidence_threshold.max(0.25);
        let rim_min_conf = self.config.inference_config.confidence_threshold.max(
            if self.config.camera_mode == CameraMode::Dynamic {
                0.20
            } else {
                0.0
            },
        );

        let best_hoop = objects
            .iter()
            .filter(|obj| {
                self.hoop_fallback_labels
                    .contains(&obj.label.to_lowercase())
                    && obj.confidence >= hoop_min_conf
            })
            .max_by(|a, b| a.confidence.total_cmp(&b.confidence));

        if let Some(hoop) = best_hoop {
            let rect = hoop.bounding_box.rect();
            self.calibration_hoop_buffer.push(rect);
            self.calibration_buffer
                .push(Self::estimate_rim_box_from_hoop(rect));
            self.last_rim_source = RimSource::Hoop;
        } else {
            let best_rim = objects
                .iter()
                .filter(|obj| {
                    self.target_labels.contains(&obj.label.to_lowercase())
                        && obj.confidence >= rim_min_conf
                })
                .max_by(|a, b| a.confidence.total_cmp(&b.confidence));
            let rim = best_rim?;
            self.calibration_buffer.push(rim.bounding_box.rect());
            self.last_rim_source = RimSource::RimFallback;
        }

        if self.calibration_buffer.len() < required_samples {
            return Some(AnalysisEvent::Calibrating {
                current_samples: self.calibration_buffer.len(),
                target_samples: required_samples,
            });
        }

        self.finalize_calibration();
        Some(AnalysisEvent::Calibrated {
            box_rect: self.target_box.unwrap_or_else(Rect::zero),
        })
    }

    fn finalize_calibration(&mut self) {
        if !self.calibration_hoop_buffer.is_empty()
            && self.calibration_hoop_buffer.len() * 2 >= self.calibration_buffer.len()
        {
            let med_hoop = Rect::new(
                median(&self.calibration_hoop_buffer.iter().map(|r| r.x).collect::<Vec<_>>()),
                median(&self.calibration_hoop_buffer.iter().map(|r| r.y).collect::<Vec<_>>()),
                median(
                    &self
                        .calibration_hoop_buffer
                        .iter()
                        .map(|r| r.width)
                        .collect::<Vec<_>>(),
                ),
                median(
                    &self
                        .calibration_hoop_buffer
                        .iter()
                        .map(|r| r.height)
                        .collect::<Vec<_>>(),
                ),
            );
            self.update_zones_for_hoop(med_hoop);
            self.last_rim_source = RimSource::Hoop;
        } else {
            let locked_box = Rect::new(
                median(&self.calibration_buffer.iter().map(|r| r.x).collect::<Vec<_>>()),
                median(&self.calibration_buffer.iter().map(|r| r.y).collect::<Vec<_>>()),
                median(
                    &self
                        .calibration_buffer
                        .iter()
                        .map(|r| r.width)
                        .collect::<Vec<_>>(),
                ),
                median(
                    &self
                        .calibration_buffer
                        .iter()
                        .map(|r| r.height)
                        .collect::<Vec<_>>(),
                ),
            );
            self.update_zones(locked_box);
            self.last_rim_source = RimSource::RimFallback;
        }

        self.is_calibrated = true;
        self.calibration_buffer.clear();
        self.calibration_hoop_buffer.clear();
    }

    fn update_zones(&mut self, locked_box: Rect) {
        self.current_hoop_box = None;
        let params = SensitivityParams::from_mode(self.config.sensitivity);
        self.target_box = Some(locked_box);

        let entry_horizontal_inset = locked_box.width * params.entry_inset_ratio;
        let entry_above_height = self
            .config
            .target_zone_height
            .max(locked_box.height * 2.0);
        self.target_zone = Some(Rect::new(
            locked_box.min_x() + entry_horizontal_inset,
            locked_box.min_y() - entry_above_height,
            (locked_box.width - entry_horizontal_inset * 2.0).max(locked_box.width * 0.5),
            entry_above_height + locked_box.height * 1.06,
        ));

        let proximity_margin = locked_box.width * params.entry_proximity_factor;
        self.proximity_zone = Some(Rect::new(
            locked_box.min_x() - proximity_margin,
            locked_box.min_y() - entry_above_height,
            locked_box.width + proximity_margin * 2.0,
            entry_above_height + locked_box.height * 2.0,
        ));

        let net_horizontal_margin = locked_box.width * 0.28;
        let net_height = self
            .config
            .target_zone_below_height
            .max(locked_box.height * 3.5);
        self.below_target_zone = Some(Rect::new(
            locked_box.min_x() - net_horizontal_margin,
            locked_box.max_y() + locked_box.height * 0.10,
            locked_box.width + net_horizontal_margin * 2.0,
            net_height,
        ));
    }

    fn update_zones_for_hoop(&mut self, hoop_box: Rect) {
        self.current_hoop_box = Some(hoop_box);
        let rim_box = Self::estimate_rim_box_from_hoop(hoop_box);
        let params = SensitivityParams::from_mode(self.config.sensitivity);
        self.target_box = Some(rim_box);

        let entry_horizontal_inset = rim_box.width * params.entry_inset_ratio;
        let entry_above_height = self.config.target_zone_height.max(rim_box.height * 2.0);
        self.target_zone = Some(Rect::new(
            rim_box.min_x() + entry_horizontal_inset,
            rim_box.min_y() - entry_above_height,
            (rim_box.width - entry_horizontal_inset * 2.0).max(rim_box.width * 0.5),
            entry_above_height + rim_box.height * 1.06,
        ));

        let proximity_margin = rim_box.width * params.entry_proximity_factor;
        self.proximity_zone = Some(Rect::new(
            rim_box.min_x() - proximity_margin,
            rim_box.min_y() - entry_above_height,
            rim_box.width + proximity_margin * 2.0,
            entry_above_height + rim_box.height * 2.0,
        ));

        let net_horizontal_margin = hoop_box.width * 0.28;
        let net_top = rim_box.max_y() + rim_box.height * 0.05;
        let net_bottom = hoop_box.max_y() + hoop_box.height * 0.35;
        let net_height = self
            .config
            .target_zone_below_height
            .max(net_bottom - net_top);
        self.below_target_zone = Some(Rect::new(
            hoop_box.min_x() - net_horizontal_margin,
            net_top,
            hoop_box.width + net_horizontal_margin * 2.0,
            net_height,
        ));
    }

    fn update_dynamic_rim(&mut self, objects: &[DetectedObject], timestamp: f64) {
        self.did_snap_dynamic_rim = false;
        if !self.is_calibrated {
            return;
        }
        let Some(current_rim) = self.target_box else {
            return;
        };

        if self.pending_jump_box.is_some()
            && (timestamp - self.pending_jump_last_seen > Self::DYNAMIC_JUMP_PENDING_EXPIRY)
        {
            self.pending_jump_box = None;
            self.pending_jump_count = 0;
        }

        let hoop_min_conf = self.config.inference_config.confidence_threshold.max(0.25);
        let hoops: Vec<&DetectedObject> = objects
            .iter()
            .filter(|obj| {
                self.hoop_fallback_labels
                    .contains(&obj.label.to_lowercase())
                    && obj.confidence >= hoop_min_conf
            })
            .collect();

        if let Some(best_hoop) = Self::select_best_dynamic_candidate(
            &hoops,
            current_rim,
            Self::estimate_rim_box_from_hoop,
        ) {
            let was_lost_long = self.consecutive_total_misses >= Self::DYNAMIC_SNAP_AFTER_MISSES;
            self.consecutive_hoop_misses = 0;
            self.consecutive_total_misses = 0;
            self.apply_dynamic_hoop_candidate(
                best_hoop.bounding_box.rect(),
                timestamp,
                was_lost_long,
            );
            return;
        }

        self.consecutive_hoop_misses += 1;

        if self.consecutive_hoop_misses >= Self::RIM_FALLBACK_MISS_THRESHOLD {
            let rim_min_conf = self.config.inference_config.confidence_threshold.max(0.20);
            let rims: Vec<&DetectedObject> = objects
                .iter()
                .filter(|obj| {
                    self.target_labels.contains(&obj.label.to_lowercase())
                        && obj.confidence >= rim_min_conf
                })
                .collect();
            if let Some(best_rim) =
                Self::select_best_dynamic_candidate(&rims, current_rim, |rect| rect)
            {
                let was_lost_long =
                    self.consecutive_total_misses >= Self::DYNAMIC_SNAP_AFTER_MISSES;
                self.consecutive_total_misses = 0;
                self.apply_dynamic_rim_fallback_candidate(
                    best_rim.bounding_box.rect(),
                    timestamp,
                    was_lost_long,
                );
                return;
            }
        }

        self.consecutive_total_misses += 1;
        self.pending_jump_box = None;
        self.pending_jump_count = 0;
    }

    fn select_best_dynamic_candidate<'a, F>(
        candidates: &[&'a DetectedObject],
        current_rim: Rect,
        box_transform: F,
    ) -> Option<&'a DetectedObject>
    where
        F: Fn(Rect) -> Rect,
    {
        if candidates.is_empty() {
            return None;
        }
        if candidates.len() == 1 {
            return Some(candidates[0]);
        }

        let best_overall = candidates
            .iter()
            .copied()
            .max_by(|a, b| a.confidence.total_cmp(&b.confidence));

        let best_near = candidates
            .iter()
            .copied()
            .filter(|obj| {
                let rect = box_transform(obj.bounding_box.rect());
                (rect.mid_x() - current_rim.mid_x()).hypot(rect.mid_y() - current_rim.mid_y())
                    < Self::DYNAMIC_JUMP_THRESHOLD
            })
            .max_by(|a, b| a.confidence.total_cmp(&b.confidence));

        // Stay locked on the tracked hoop while it remains visible so a second hoop
        // in the same wide frame cannot hijack tracking on transient confidence swings.
        if let Some(near) = best_near {
            return Some(near);
        }
        best_overall
    }

    fn apply_dynamic_hoop_candidate(
        &mut self,
        hoop_candidate: Rect,
        timestamp: f64,
        was_lost_long: bool,
    ) {
        let Some(current_rim) = self.target_box else {
            return;
        };
        let estimated_rim = Self::estimate_rim_box_from_hoop(hoop_candidate);
        let shift = (estimated_rim.mid_x() - current_rim.mid_x())
            .hypot(estimated_rim.mid_y() - current_rim.mid_y());

        if shift < Self::DYNAMIC_JUMP_THRESHOLD {
            let alpha = Self::DYNAMIC_HOOP_EMA_ALPHA;
            let base_hoop = self.current_hoop_box.unwrap_or(hoop_candidate);
            let smoothed_hoop = Rect::new(
                base_hoop.x * (1.0 - alpha) + hoop_candidate.x * alpha,
                base_hoop.y * (1.0 - alpha) + hoop_candidate.y * alpha,
                base_hoop.width * (1.0 - alpha) + hoop_candidate.width * alpha,
                base_hoop.height * (1.0 - alpha) + hoop_candidate.height * alpha,
            );
            self.update_zones_for_hoop(smoothed_hoop);
            self.pending_jump_box = None;
            self.pending_jump_count = 0;
            self.last_rim_source = RimSource::Hoop;
            return;
        }

        if self.confirm_large_jump(estimated_rim, timestamp, was_lost_long) {
            self.update_zones_for_hoop(hoop_candidate);
            self.last_rim_source = RimSource::Hoop;
            self.finalize_dynamic_snap(estimated_rim, "hoop", timestamp);
        }
    }

    fn apply_dynamic_rim_fallback_candidate(
        &mut self,
        rim_candidate: Rect,
        timestamp: f64,
        was_lost_long: bool,
    ) {
        let Some(current_rim) = self.target_box else {
            return;
        };
        let shift = (rim_candidate.mid_x() - current_rim.mid_x())
            .hypot(rim_candidate.mid_y() - current_rim.mid_y());

        if shift < Self::DYNAMIC_JUMP_THRESHOLD {
            let alpha = Self::DYNAMIC_RIM_EMA_ALPHA;
            let smoothed = Rect::new(
                current_rim.x * (1.0 - alpha) + rim_candidate.x * alpha,
                current_rim.y * (1.0 - alpha) + rim_candidate.y * alpha,
                current_rim.width * (1.0 - alpha) + rim_candidate.width * alpha,
                current_rim.height * (1.0 - alpha) + rim_candidate.height * alpha,
            );
            self.update_zones(smoothed);
            self.pending_jump_box = None;
            self.pending_jump_count = 0;
            self.last_rim_source = RimSource::RimFallback;
            return;
        }

        if self.confirm_large_jump(rim_candidate, timestamp, was_lost_long) {
            self.update_zones(rim_candidate);
            self.last_rim_source = RimSource::RimFallback;
            self.finalize_dynamic_snap(rim_candidate, "rimFallback", timestamp);
        }
    }

    fn confirm_large_jump(&mut self, rim_anchor: Rect, timestamp: f64, was_lost_long: bool) -> bool {
        if was_lost_long {
            return true;
        }
        if let Some(pending) = self.pending_jump_box {
            if timestamp - self.pending_jump_last_seen <= Self::DYNAMIC_JUMP_PENDING_EXPIRY
                && (rim_anchor.mid_x() - pending.mid_x()).hypot(rim_anchor.mid_y() - pending.mid_y())
                    <= Self::DYNAMIC_JUMP_CONFIRM_RADIUS
            {
                self.pending_jump_count += 1;
                self.pending_jump_last_seen = timestamp;
                return self.pending_jump_count >= Self::DYNAMIC_JUMP_CONFIRM_FRAMES
                    && timestamp - self.pending_jump_timestamp >= Self::DYNAMIC_JUMP_CONFIRM_DURATION;
            }
        }
        self.pending_jump_box = Some(rim_anchor);
        self.pending_jump_timestamp = timestamp;
        self.pending_jump_last_seen = timestamp;
        self.pending_jump_count = 1;
        false
    }

    fn finalize_dynamic_snap(&mut self, rim_box: Rect, source_label: &str, timestamp: f64) {
        self.pending_jump_box = None;
        self.pending_jump_count = 0;
        self.did_snap_dynamic_rim = true;
        self.reset_stage_two_state();
        self.ball_tracker.reset();
        self.push_log(format!(
            "dynamic rim snap ({}) at {:.1}s -> ({:.3}, {:.3})",
            source_label,
            timestamp,
            rim_box.mid_x(),
            rim_box.mid_y(),
        ));
    }

    fn process_event_detection(
        &mut self,
        objects: &[DetectedObject],
        timestamp: f64,
    ) -> Option<AnalysisEvent> {
        if self.config.camera_mode == CameraMode::Dynamic {
            self.update_dynamic_rim(objects, timestamp);
        }

        let rim = self.target_box?;
        let rim_entry_zone = self.target_zone?;
        let near_rim_zone = self.proximity_zone?;
        let net_exit_zone = self.below_target_zone?;

        let max_pass_through_window = self.config.event_window.min(1.10);

        if let Some(pending) = self.pending_goal.clone() {
            if timestamp - pending.last_ball_time >= Self::AMBIGUOUS_BALL_LOSS_GRACE {
                return self.finish_pending(pending, GoalStage2Outcome::BallLost, timestamp);
            }
        }

        if timestamp - self.last_event_time < self.config.event_cooldown {
            return None;
        }

        let detected_balls: Vec<DetectedObject> = objects
            .iter()
            .filter(|obj| self.object_labels.contains(&obj.label.to_lowercase()))
            .cloned()
            .collect();

        let rim_center = rim.center();
        let track_state = self
            .ball_tracker
            .update(&detected_balls, timestamp, rim_center);
        let Some(track_state) = track_state.filter(|s| !s.is_predicted) else {
            if let Some(pending) = self.pending_goal.clone() {
                if timestamp - pending.entry_time > max_pass_through_window {
                    let outcome = if pending.below_zone_frames < Self::STRONG_EVIDENCE_FRAMES {
                        GoalStage2Outcome::InsufficientFrames
                    } else {
                        GoalStage2Outcome::InsufficientDrop
                    };
                    return self.finish_pending(pending, outcome, timestamp);
                }
            }
            return None;
        };

        let center = track_state.box_rect.center();
        let in_net_zone = net_exit_zone.contains_point(center);
        let dist_to_rim = center.distance_to(rim_center);

        let previous_center = track_state.previous_observed_center;
        let is_continuous = track_state.is_continuous && previous_center.is_some();
        let dy = if is_continuous {
            center.y - previous_center.map(|p| p.y).unwrap_or(center.y)
        } else {
            0.0
        };
        let current_u = (center.x - rim.mid_x()).abs() / rim.width.max(1e-4);

        if dist_to_rim < 0.30 || (center.y < 0.38 && dy < -0.02) {
            self.dense_sampling_until = self.dense_sampling_until.max(timestamp + 1.5);
        }

        let params = SensitivityParams::from_mode(self.config.sensitivity);

        // Stage 1: ball enters rim core zone, crosses rim plane, or enters proximity zone.
        let entered_rim_zone = rim_entry_zone.contains_point(center);
        let observation_gap = track_state
            .previous_observed_timestamp
            .map(|t| timestamp - t)
            .unwrap_or(f64::INFINITY);
        let gap_cross_allowed = !is_continuous
            && previous_center.is_some()
            && observation_gap > 0.0
            && observation_gap <= 1.2;
        let under_rim_opening =
            center.x >= rim_entry_zone.min_x() && center.x <= rim_entry_zone.max_x();
        let below_rim_descending = center.y > rim.max_y() && dy > 0.0;
        let in_proximity_zone = near_rim_zone.contains_point(center)
            && (center.y <= rim.max_y() || !under_rim_opening)
            && !(self.pending_goal.is_some() && below_rim_descending);

        let rim_cross_x = if (is_continuous || gap_cross_allowed) && center.y <= net_exit_zone.max_y()
        {
            previous_center.and_then(|prev| {
                Self::rim_plane_crossing_x(
                    prev,
                    center,
                    rim.mid_y(),
                    rim_entry_zone.min_x(),
                    rim_entry_zone.max_x(),
                )
            })
        } else {
            None
        };
        let crossed_rim_plane = rim_cross_x.is_some();

        let rising_into_underside = is_continuous
            && under_rim_opening
            && previous_center.is_some_and(|p| p.y > rim.mid_y())
            && center.y > rim.mid_y()
            && dy < -0.008;

        if (entered_rim_zone || crossed_rim_plane || in_proximity_zone) && !rising_into_underside {
            let stage1_u = if entered_rim_zone {
                current_u
            } else if let Some(cross_x) = rim_cross_x {
                (cross_x - rim.mid_x()).abs() / rim.width.max(1e-4)
            } else {
                current_u
            };
            let is_new_pending =
                timestamp - self.last_rim_entry_time > max_pass_through_window
                    || self.pending_goal.is_none();
            if is_new_pending {
                self.min_rim_entry_normalized_offset = stage1_u;
                self.highest_rim_entry_y = Some(center.y);
                self.pending_goal = Some(PendingGoal {
                    entry_time: timestamp,
                    entry_position: center,
                    highest_y: center.y,
                    min_core_u: stage1_u,
                    last_ball_time: timestamp,
                    last_above_rim_time: timestamp,
                    below_zone_frames: 0,
                    moving_up_streak: 0,
                    lateral_exit_streak: 0,
                    drift_streak: 0,
                    max_drop: 0.0,
                    max_drift: 0.0,
                    max_rim_ball_width_ratio: 0.0,
                    max_net_ball_width_ratio: 0.0,
                });
            } else {
                self.min_rim_entry_normalized_offset =
                    self.min_rim_entry_normalized_offset.min(stage1_u);
                self.highest_rim_entry_y =
                    Some(self.highest_rim_entry_y.unwrap_or(center.y).min(center.y));
                if let Some(pending) = self.pending_goal.as_mut() {
                    pending.min_core_u = pending.min_core_u.min(stage1_u);
                    pending.highest_y = pending.highest_y.min(center.y);
                    pending.last_ball_time = timestamp;
                    if center.y <= rim.max_y() + rim.height * 0.5 {
                        pending.last_above_rim_time = timestamp;
                    }
                }
            }

            if is_new_pending || center.y <= rim.max_y() + rim.height * 0.5 {
                self.last_rim_entry_time = timestamp;
                self.last_rim_entry_pos = Some(center);
            }
            self.dense_sampling_until = self.dense_sampling_until.max(timestamp + 1.2);
        }

        // Window expiry while ball is visible outside net zone.
        if let Some(pending) = self.pending_goal.clone() {
            if !in_net_zone && timestamp - pending.entry_time > max_pass_through_window {
                let outcome = if pending.below_zone_frames < Self::STRONG_EVIDENCE_FRAMES {
                    GoalStage2Outcome::InsufficientFrames
                } else {
                    GoalStage2Outcome::InsufficientDrop
                };
                return self.finish_pending(pending, outcome, timestamp);
            }
        }

        // Update pending evidence chain and check strong counter-evidence.
        if let Some(mut pending) = self.pending_goal.clone() {
            pending.last_ball_time = timestamp;
            let near_rim_area = entered_rim_zone || in_proximity_zone || crossed_rim_plane;
            if near_rim_area && center.y <= rim.max_y() + rim.height * 0.5 {
                pending.last_above_rim_time = timestamp;
            }
            let moved_up_from_previous = previous_center
                .is_some_and(|p| observation_gap > 0.0 && observation_gap < 0.5 && (center.y - p.y) < -0.003);
            let not_moving_up_in_net = (!is_continuous || dy >= -0.003) && !moved_up_from_previous;
            if in_net_zone && not_moving_up_in_net {
                pending.below_zone_frames += 1;
            }

            let ball_width_ratio = track_state.box_rect.width / rim.width.max(1e-4);
            if center.y <= rim.max_y() {
                pending.max_rim_ball_width_ratio =
                    pending.max_rim_ball_width_ratio.max(ball_width_ratio);
            }
            if in_net_zone {
                pending.max_net_ball_width_ratio =
                    pending.max_net_ball_width_ratio.max(ball_width_ratio);
            }

            if is_continuous
                && dy < Self::REBOUND_DY
                && (center.x - rim.mid_x()).abs() <= rim.width * 1.5
            {
                pending.moving_up_streak += 1;
            } else {
                pending.moving_up_streak = 0;
            }

            if (center.x - rim.mid_x()).abs() > rim.width * Self::LATERAL_EXIT_HALF_WIDTH_FACTOR {
                pending.lateral_exit_streak += 1;
            } else {
                pending.lateral_exit_streak = 0;
            }

            let drift = (center.x - pending.entry_position.x).abs();
            let max_drift = rim.width * params.max_drift_factor;
            if drift > max_drift
                && (center.x - rim.mid_x()).abs() > rim.width * Self::DRIFT_EXIT_HALF_WIDTH_FACTOR
            {
                pending.drift_streak += 1;
            } else {
                pending.drift_streak = 0;
            }
            pending.max_drift = pending.max_drift.max(drift);
            pending.max_drop = pending.max_drop.max(center.y - pending.highest_y);

            if pending.moving_up_streak >= Self::STRONG_EVIDENCE_FRAMES {
                self.record_miss(&pending, GoalStage2Outcome::Rebound, timestamp);
                self.reset_stage_two_state();
                return None;
            }
            if pending.lateral_exit_streak >= Self::STRONG_EVIDENCE_FRAMES {
                self.record_miss(&pending, GoalStage2Outcome::LateralExit, timestamp);
                self.reset_stage_two_state();
                return None;
            }
            if pending.drift_streak >= Self::STRONG_EVIDENCE_FRAMES {
                self.record_miss(&pending, GoalStage2Outcome::DriftExceeded, timestamp);
                self.reset_stage_two_state();
                return None;
            }

            self.pending_goal = Some(pending);
        }

        // Stage 2: confirm clean vertical net exit within short window.
        let since_entry = timestamp - self.last_rim_entry_time;
        let mut goal_triggered = false;

        if in_net_zone
            && since_entry >= 0.02
            && since_entry <= max_pass_through_window
        {
            if let Some(entry_pos) = self.last_rim_entry_pos {
                let top_entry_y = self.highest_rim_entry_y.unwrap_or(entry_pos.y);
                let net_drop_y = center.y - top_entry_y;
                let horizontal_drift = (center.x - entry_pos.x).abs();
                let step_drop_y = (center.y - entry_pos.y).max(net_drop_y * 0.5).max(1e-4);
                let drift_ratio = horizontal_drift / step_drop_y;
                let min_required_drop = (rim.height * params.min_drop_factor).max(params.min_drop_floor);
                let max_allowed_drift = rim.width * params.max_drift_factor;
                let min_core_u = self.min_rim_entry_normalized_offset;

                let valid_drop = net_drop_y >= min_required_drop;
                let valid_drift = horizontal_drift <= max_allowed_drift;
                let valid_drift_ratio = drift_ratio <= params.max_drift_ratio;
                let passed_through_core = min_core_u <= params.max_core_u;
                let not_moving_up = !is_continuous || dy >= -0.003;
                let net_frames = self
                    .pending_goal
                    .as_ref()
                    .map(|p| p.below_zone_frames)
                    .unwrap_or(0);
                let has_enough_net_frames = net_frames >= Self::MIN_CONFIRMED_BELOW_ZONE_FRAMES;

                let rim_ball_width_ratio = self
                    .pending_goal
                    .as_ref()
                    .map(|p| p.max_rim_ball_width_ratio)
                    .unwrap_or(0.0);
                let net_ball_width_ratio = self
                    .pending_goal
                    .as_ref()
                    .map(|p| p.max_net_ball_width_ratio)
                    .unwrap_or(0.0);
                let has_rim_scale_ball = rim_ball_width_ratio <= 0.0
                    || net_ball_width_ratio
                        >= rim_ball_width_ratio * Self::MIN_NET_TO_RIM_BALL_WIDTH_RATIO;
                let centered_in_opening = (center.x - rim.mid_x()).abs() <= rim.width * 0.5;

                if valid_drop
                    && valid_drift
                    && valid_drift_ratio
                    && passed_through_core
                    && not_moving_up
                    && has_enough_net_frames
                    && has_rim_scale_ball
                    && centered_in_opening
                {
                    goal_triggered = true;
                }
            }
        }

        // High-recall net-only plunge fallback when stage 1 was occluded.
        if params.enable_net_only_fallback && !goal_triggered {
            if current_u <= 0.26
                && center.y >= rim.max_y()
                && center.y <= rim.max_y() + rim.height * 2.8
                && is_continuous
                && dy >= 0.006
            {
                if self.net_plunge_streak == 0 {
                    self.net_plunge_start_y = previous_center.map(|p| p.y).unwrap_or(center.y);
                    self.net_plunge_streak = 1;
                } else {
                    self.net_plunge_streak += 1;
                }
                if self.net_plunge_streak >= 3
                    && (center.y - self.net_plunge_start_y) >= rim.height * 1.3
                {
                    goal_triggered = true;
                }
            } else {
                self.net_plunge_streak = 0;
            }
        }

        if goal_triggered {
            self.last_event_time = timestamp;
            let evidence = GoalEvidence {
                stage1_passed: self.pending_goal.is_some(),
                entry_offset: self
                    .pending_goal
                    .as_ref()
                    .map(|_| self.min_rim_entry_normalized_offset),
                stage2_outcome: GoalStage2Outcome::Confirmed,
                below_zone_frames: self.pending_goal.as_ref().map(|p| p.below_zone_frames),
                drop_distance: self.pending_goal.as_ref().map(|p| p.max_drop),
                horizontal_drift: self.pending_goal.as_ref().map(|p| p.max_drift),
                net_motion_score: None,
            };
            self.reset_stage_two_state();
            return Some(AnalysisEvent::EventDetected {
                timestamp,
                metadata: None,
                verdict: GoalVerdict::Made,
                evidence: Some(evidence),
            });
        }

        None
    }

    fn finish_pending(
        &mut self,
        pending: PendingGoal,
        outcome: GoalStage2Outcome,
        now: f64,
    ) -> Option<AnalysisEvent> {
        self.reset_stage_two_state();

        let is_ambiguous_outcome = matches!(
            outcome,
            GoalStage2Outcome::InsufficientFrames
                | GoalStage2Outcome::BallLost
                | GoalStage2Outcome::InsufficientDrop
                | GoalStage2Outcome::TrackBroken
        );
        if !is_ambiguous_outcome {
            return None;
        }

        if !self.config.emit_ambiguous_goals && !self.config.net_motion_verification {
            self.record_miss(&pending, outcome, now);
            return None;
        }

        self.last_event_time = now;
        let evidence = GoalEvidence {
            stage1_passed: true,
            entry_offset: Some(pending.min_core_u),
            stage2_outcome: outcome,
            below_zone_frames: Some(pending.below_zone_frames),
            drop_distance: Some(pending.max_drop),
            horizontal_drift: Some(pending.max_drift),
            net_motion_score: None,
        };
        Some(AnalysisEvent::EventDetected {
            timestamp: pending.entry_time.max(pending.last_above_rim_time),
            metadata: None,
            verdict: GoalVerdict::Ambiguous,
            evidence: Some(evidence),
        })
    }

    fn record_miss(&mut self, pending: &PendingGoal, outcome: GoalStage2Outcome, timestamp: f64) {
        self.last_missed_evidence = Some(GoalEvidence {
            stage1_passed: true,
            entry_offset: Some(pending.min_core_u),
            stage2_outcome: outcome,
            below_zone_frames: Some(pending.below_zone_frames),
            drop_distance: Some(pending.max_drop),
            horizontal_drift: Some(pending.max_drift),
            net_motion_score: None,
        });
        self.last_missed_at = Some(timestamp);
    }

    fn reset_stage_two_state(&mut self) {
        self.pending_goal = None;
        self.last_rim_entry_time = -10.0;
        self.last_rim_entry_pos = None;
        self.highest_rim_entry_y = None;
        self.min_rim_entry_normalized_offset = 1.0;
        self.net_plunge_streak = 0;
    }

    fn rim_plane_crossing_x(
        p1: Point,
        p2: Point,
        rim_y: f64,
        min_x: f64,
        max_x: f64,
    ) -> Option<f64> {
        if !(p1.y <= rim_y && p2.y > rim_y) {
            return None;
        }
        let dy = p2.y - p1.y;
        if dy <= 1e-5 {
            return None;
        }
        let ratio = (rim_y - p1.y) / dy;
        let cross_x = p1.x + (p2.x - p1.x) * ratio;
        if cross_x >= min_x && cross_x <= max_x {
            Some(cross_x)
        } else {
            None
        }
    }

    fn push_log(&mut self, message: String) {
        if self.config.max_log_count == 0 {
            return;
        }
        self.logs.push(message);
        if self.logs.len() > self.config.max_log_count {
            let overflow = self.logs.len() - self.config.max_log_count;
            self.logs.drain(0..overflow);
        }
    }
}

fn median(values: &[f64]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    let mut sorted = values.to_vec();
    sorted.sort_by(f64::total_cmp);
    let mid = sorted.len() / 2;
    if sorted.len() % 2 == 0 {
        (sorted[mid - 1] + sorted[mid]) / 2.0
    } else {
        sorted[mid]
    }
}
