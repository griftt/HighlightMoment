use cliphoop_core::{
    AnalysisEvent, AnalysisLogicService, BallTrackerKind, BoundingBox, CameraMode, DetectedObject,
    DetectionSensitivity, GoalStage2Outcome, GoalVerdict, InferenceConfig, Rect, RimSource,
    VideoAnalysisConfig,
};

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    (a - b).abs() <= eps
}

fn verdict_config(emit_ambiguous_goals: bool) -> VideoAnalysisConfig {
    VideoAnalysisConfig {
        event_window: 2.5,
        event_cooldown: 0.0,
        sensitivity: DetectionSensitivity::Balanced,
        periodic_recalibration_interval: None,
        initial_calibrated_box: Some(Rect::new(0.40, 0.10, 0.20, 0.05)),
        emit_ambiguous_goals,
        ..VideoAnalysisConfig::default()
    }
}

fn dynamic_config(camera_mode: CameraMode, initial_rim: Option<Rect>) -> VideoAnalysisConfig {
    VideoAnalysisConfig {
        inference_config: InferenceConfig {
            confidence_threshold: 0.15,
            ..InferenceConfig::default()
        },
        calibration_frames: 3,
        event_window: 2.0,
        event_cooldown: 0.5,
        camera_mode,
        sensitivity: DetectionSensitivity::Balanced,
        initial_calibrated_box: initial_rim,
        emit_ambiguous_goals: true,
        ..VideoAnalysisConfig::default()
    }
}

fn ball(x: f64, y: f64, width: f64) -> DetectedObject {
    DetectedObject::new(
        "ball",
        0.95,
        BoundingBox::new(x - width / 2.0, y - width / 2.0, width, width),
        None,
    )
}

fn obj(label: &str, rect: Rect, conf: f32) -> DetectedObject {
    DetectedObject::new(label, conf, BoundingBox::from_rect(rect), None)
}

// MARK: - Verdict & Two-Stage Pass-Through State Machine Tests

#[test]
fn distant_ball_passing_beside_net_is_not_confirmed() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    assert!(service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.17, 0.04)], 0.08).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.20, 0.04)], 0.12).is_none());

    match service.process_frame(&[], 1.20) {
        Some(AnalysisEvent::EventDetected { verdict, .. }) => {
            assert_eq!(verdict, GoalVerdict::Ambiguous);
        }
        other => panic!("expected ambiguous event, got {other:?}"),
    }
}

#[test]
fn ball_outside_rim_drifting_into_center_below_net_is_not_confirmed() {
    let high_recall = VideoAnalysisConfig {
        event_window: 2.5,
        event_cooldown: 0.0,
        sensitivity: DetectionSensitivity::HighRecall,
        ball_tracker: BallTrackerKind::Legacy,
        periodic_recalibration_interval: None,
        initial_calibrated_box: Some(Rect::new(0.40, 0.10, 0.20, 0.05)),
        emit_ambiguous_goals: false,
        ..VideoAnalysisConfig::default()
    };
    let mut service = AnalysisLogicService::new(high_recall);
    assert!(service.process_frame(&[ball(0.35, 0.12, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.37, 0.145, 0.10)], 0.04).is_none());
    assert!(service.process_frame(&[ball(0.41, 0.18, 0.10)], 0.08).is_none());
    assert!(service.process_frame(&[ball(0.43, 0.22, 0.10)], 0.12).is_none());
    assert!(service.process_frame(&[ball(0.45, 0.26, 0.10)], 0.16).is_none());
}

#[test]
fn deep_jump_below_net_does_not_trigger_rim_crossing() {
    let high_recall = VideoAnalysisConfig {
        event_window: 2.5,
        event_cooldown: 0.0,
        sensitivity: DetectionSensitivity::HighRecall,
        ball_tracker: BallTrackerKind::Legacy,
        periodic_recalibration_interval: None,
        initial_calibrated_box: Some(Rect::new(0.40, 0.10, 0.20, 0.05)),
        emit_ambiguous_goals: false,
        ..VideoAnalysisConfig::default()
    };
    let mut service = AnalysisLogicService::new(high_recall);
    assert!(service.process_frame(&[ball(0.50, 0.09, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.45, 0.10)], 0.30).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.25, 0.10)], 0.40).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.27, 0.10)], 0.44).is_none());
}

#[test]
fn dropped_without_event_when_emit_ambiguous_disabled() {
    let mut service = AnalysisLogicService::new(verdict_config(false));
    let _ = service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00);
    assert!(service.process_frame(&[], 0.10).is_none());
    assert!(service.process_frame(&[], 1.20).is_none());
    assert_eq!(
        service.last_missed_evidence().map(|e| e.stage2_outcome),
        Some(GoalStage2Outcome::InsufficientFrames)
    );
}

#[test]
fn made_after_stage_two() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    assert!(service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00).is_none());
    let mut event = None;
    for t in [0.04, 0.08, 0.12] {
        if let Some(emitted) = service.process_frame(&[ball(0.50, 0.32, 0.10)], t) {
            event = Some(emitted);
            break;
        }
    }
    match event {
        Some(AnalysisEvent::EventDetected {
            verdict, evidence, ..
        }) => {
            assert_eq!(verdict, GoalVerdict::Made);
            assert_eq!(
                evidence.map(|e| e.stage2_outcome),
                Some(GoalStage2Outcome::Confirmed)
            );
        }
        other => panic!("expected made event, got {other:?}"),
    }
}

#[test]
fn confirmation_waits_for_second_net_frame() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    assert!(service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.17, 0.10)], 0.08).is_none());
    match service.process_frame(&[ball(0.50, 0.20, 0.10)], 0.12) {
        Some(AnalysisEvent::EventDetected {
            verdict, evidence, ..
        }) => {
            assert_eq!(verdict, GoalVerdict::Made);
            let ev = evidence.expect("evidence");
            assert_eq!(ev.stage2_outcome, GoalStage2Outcome::Confirmed);
            assert_eq!(ev.below_zone_frames, Some(2));
        }
        other => panic!("expected made event after second net frame, got {other:?}"),
    }
}

#[test]
fn ambiguous_when_ball_disappears() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    let _ = service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00);
    assert!(service.process_frame(&[], 0.10).is_none());
    match service.process_frame(&[], 1.20) {
        Some(AnalysisEvent::EventDetected {
            timestamp,
            verdict,
            evidence,
            ..
        }) => {
            assert_eq!(verdict, GoalVerdict::Ambiguous);
            assert!(approx_eq(timestamp, 0.0, 1e-9));
            assert_eq!(
                evidence.map(|e| e.stage2_outcome),
                Some(GoalStage2Outcome::InsufficientFrames)
            );
        }
        other => panic!("expected ambiguous event, got {other:?}"),
    }
}

#[test]
fn lateral_exit_is_missed() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    let _ = service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00);
    for t in [0.04, 0.08, 0.12] {
        assert!(service.process_frame(&[ball(0.76, 0.13, 0.10)], t).is_none());
    }
    assert_eq!(
        service.last_missed_evidence().map(|e| e.stage2_outcome),
        Some(GoalStage2Outcome::LateralExit)
    );
    assert!(service.process_frame(&[], 2.0).is_none());
}

#[test]
fn rebound_is_missed() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    let _ = service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00);
    for (i, y) in [0.11, 0.09, 0.07].iter().enumerate() {
        assert!(service
            .process_frame(&[ball(0.50, *y, 0.10)], 0.04 * (i + 1) as f64)
            .is_none());
    }
    assert_eq!(
        service.last_missed_evidence().map(|e| e.stage2_outcome),
        Some(GoalStage2Outcome::Rebound)
    );
    assert!(service.process_frame(&[], 2.0).is_none());
}

#[test]
fn flush_at_video_end_returns_ambiguous() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    let _ = service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00);
    match service.flush_pending_goal(3.0) {
        Some(AnalysisEvent::EventDetected { verdict, .. }) => {
            assert_eq!(verdict, GoalVerdict::Ambiguous);
        }
        other => panic!("expected flushed ambiguous event, got {other:?}"),
    }
}

#[test]
fn high_recall_fallback_made_without_stage_one() {
    let high_recall = VideoAnalysisConfig {
        event_window: 2.5,
        event_cooldown: 0.0,
        sensitivity: DetectionSensitivity::HighRecall,
        periodic_recalibration_interval: None,
        initial_calibrated_box: Some(Rect::new(0.40, 0.10, 0.20, 0.05)),
        ..VideoAnalysisConfig::default()
    };
    let mut service = AnalysisLogicService::new(high_recall);
    assert!(service.process_frame(&[ball(0.50, 0.17, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.19, 0.10)], 0.04).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.22, 0.10)], 0.08).is_none());
    match service.process_frame(&[ball(0.50, 0.25, 0.10)], 0.12) {
        Some(AnalysisEvent::EventDetected {
            verdict, evidence, ..
        }) => {
            assert_eq!(verdict, GoalVerdict::Made);
            let ev = evidence.expect("evidence");
            assert!(!ev.stage1_passed);
            assert!(ev.entry_offset.is_none());
        }
        other => panic!("expected highRecall fallback made event, got {other:?}"),
    }
}

#[test]
fn proximity_entry_catches_side_rising_ball() {
    let high_recall = VideoAnalysisConfig {
        event_window: 2.5,
        event_cooldown: 0.0,
        sensitivity: DetectionSensitivity::HighRecall,
        periodic_recalibration_interval: None,
        initial_calibrated_box: Some(Rect::new(0.40, 0.10, 0.20, 0.05)),
        emit_ambiguous_goals: true,
        ..VideoAnalysisConfig::default()
    };
    let mut service = AnalysisLogicService::new(high_recall);
    assert!(service.process_frame(&[ball(0.30, 0.16, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.30, 0.145, 0.10)], 0.04).is_none());
    assert!(service.process_frame(&[], 0.10).is_none());
    match service.process_frame(&[], 1.20) {
        Some(AnalysisEvent::EventDetected {
            timestamp, verdict, ..
        }) => {
            assert_eq!(verdict, GoalVerdict::Ambiguous);
            assert!(approx_eq(timestamp, 0.04, 1e-9));
        }
        other => panic!("expected ambiguous event from side proximity entry, got {other:?}"),
    }
}

#[test]
fn rising_under_rim_underside_still_rejected() {
    let high_recall = VideoAnalysisConfig {
        event_window: 2.5,
        event_cooldown: 0.0,
        sensitivity: DetectionSensitivity::HighRecall,
        periodic_recalibration_interval: None,
        initial_calibrated_box: Some(Rect::new(0.40, 0.10, 0.20, 0.05)),
        emit_ambiguous_goals: true,
        ..VideoAnalysisConfig::default()
    };
    let mut service = AnalysisLogicService::new(high_recall);
    assert!(service.process_frame(&[ball(0.50, 0.17, 0.10)], 0.00).is_none());
    assert!(service.process_frame(&[ball(0.50, 0.145, 0.10)], 0.04).is_none());
    assert!(service.process_frame(&[], 0.10).is_none());
    assert!(service.process_frame(&[], 0.65).is_none());
}

#[test]
fn ambiguous_when_window_expires_with_ball_still_visible() {
    let mut service = AnalysisLogicService::new(verdict_config(true));
    assert!(service.process_frame(&[ball(0.50, 0.125, 0.10)], 0.00).is_none());
    let mut event = None;
    for step in 1..=30 {
        let t = step as f64 * 0.04;
        if let Some(emitted) = service.process_frame(&[ball(0.50, 0.125, 0.10)], t) {
            event = Some(emitted);
            break;
        }
    }
    match event {
        Some(AnalysisEvent::EventDetected {
            timestamp,
            verdict,
            evidence,
            ..
        }) => {
            assert_eq!(verdict, GoalVerdict::Ambiguous);
            assert!(approx_eq(timestamp, 1.12, 1e-9));
            assert_eq!(
                evidence.map(|e| e.stage2_outcome),
                Some(GoalStage2Outcome::InsufficientFrames)
            );
        }
        other => panic!("expected window-expiry ambiguous event, got {other:?}"),
    }
}

// MARK: - Calibration, Dynamic Rim Tracking, Recalibration, 180-deg & ROI Tests

#[test]
fn estimate_rim_box_from_hoop_matches_empirical_ratio() {
    let hoop = Rect::new(0.30, 0.20, 0.20, 0.20);
    let rim = AnalysisLogicService::estimate_rim_box_from_hoop(hoop);
    assert!(approx_eq(rim.x, 0.30, 1e-5));
    assert!(approx_eq(rim.width, 0.20, 1e-5));
    assert!(approx_eq(rim.y, 0.204, 1e-5));
    assert!(approx_eq(rim.height, 0.072, 1e-5));
}

#[test]
fn fixed_mode_30_frame_median_calibration_ignores_outliers() {
    let cfg = VideoAnalysisConfig::default(); // calibration_frames = 30, camera_mode = Fixed
    let mut service = AnalysisLogicService::new(cfg);

    for i in 0..29 {
        let rim = if i == 0 || i == 28 {
            Rect::new(0.90, 0.90, 0.05, 0.02) // outlier
        } else {
            Rect::new(0.42, 0.18, 0.16, 0.05)
        };
        let ev = service.process_frame(&[obj("rim", rim, 0.85)], i as f64 * 0.04);
        assert!(matches!(
            ev,
            Some(AnalysisEvent::Calibrating {
                current_samples,
                target_samples: 30
            }) if current_samples == i + 1
        ));
    }

    let cal = service.process_frame(
        &[obj("rim", Rect::new(0.42, 0.18, 0.16, 0.05), 0.85)],
        30.0 * 0.04,
    );
    match cal {
        Some(AnalysisEvent::Calibrated { box_rect }) => {
            assert!(approx_eq(box_rect.x, 0.42, 1e-6));
            assert!(approx_eq(box_rect.y, 0.18, 1e-6));
            assert!(approx_eq(box_rect.width, 0.16, 1e-6));
            assert!(approx_eq(box_rect.height, 0.05, 1e-6));
        }
        other => panic!("expected Calibrated after 30 frames, got {other:?}"),
    }
    assert!(service.is_calibrated());
    assert_eq!(service.last_rim_source(), RimSource::RimFallback);
}

#[test]
fn dynamic_hoop_calibration_anchors_below_zone_to_real_net() {
    let mut service = AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, None));
    let hoop = Rect::new(0.30, 0.20, 0.20, 0.22);

    assert!(service
        .process_frame(&[obj("hoop", hoop, 0.8)], 0.04)
        .is_some());
    assert!(service
        .process_frame(&[obj("hoop", hoop, 0.8)], 0.08)
        .is_some());
    let cal = service.process_frame(&[obj("hoop", hoop, 0.8)], 0.12);
    assert!(matches!(cal, Some(AnalysisEvent::Calibrated { .. })));

    assert_eq!(service.last_rim_source(), RimSource::Hoop);
    let below = service.current_below_target_zone().expect("below zone");
    assert!(approx_eq(below.max_y(), hoop.max_y() + hoop.height * 0.35, 1e-4));
}

#[test]
fn dynamic_mode_smoothly_follows_small_hoop_shift() {
    let mut service = AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, None));
    let h0 = Rect::new(0.40, 0.20, 0.20, 0.15);
    for t in [0.04, 0.08, 0.12] {
        let _ = service.process_frame(&[obj("hoop", h0, 0.85)], t);
    }

    let moved = Rect::new(0.44, 0.21, 0.20, 0.15);
    let _ = service.process_frame(&[obj("hoop", moved, 0.85)], 0.16);
    let updated = service.locked_rim_box().expect("locked rim");
    assert!(updated.x > h0.x && updated.x < moved.x);
    assert!(approx_eq(updated.x, 0.40 * 0.65 + 0.44 * 0.35, 1e-4));
    assert_eq!(service.last_rim_source(), RimSource::Hoop);
    assert!(!service.did_snap_dynamic_rim());
}

#[test]
fn rim_fallback_activates_after_three_hoop_misses_and_hoop_overrides_immediately() {
    let initial = Rect::new(0.40, 0.20, 0.20, 0.05);
    let mut service =
        AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, Some(initial)));
    let rim_rect = Rect::new(0.42, 0.20, 0.20, 0.05);

    let _ = service.process_frame(&[obj("rim", rim_rect, 0.9)], 0.1);
    let _ = service.process_frame(&[obj("rim", rim_rect, 0.9)], 0.2);
    assert_eq!(service.locked_rim_box(), Some(initial));

    let _ = service.process_frame(&[obj("rim", rim_rect, 0.9)], 0.3);
    assert_eq!(service.last_rim_source(), RimSource::RimFallback);
    assert!(service.locked_rim_box().expect("rim").x > initial.x);

    let back_hoop = Rect::new(0.41, 0.20, 0.20, 0.15);
    let _ = service.process_frame(
        &[obj("hoop", back_hoop, 0.85), obj("rim", rim_rect, 0.9)],
        0.4,
    );
    assert_eq!(service.last_rim_source(), RimSource::Hoop);
}

#[test]
fn sustained_rim_fallback_does_not_bypass_two_frame_jump_guard() {
    let initial = Rect::new(0.40, 0.20, 0.20, 0.05);
    let mut service =
        AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, Some(initial)));

    for i in 1..=6 {
        let _ = service.process_frame(&[obj("rim", initial, 0.85)], i as f64 * 0.1);
    }
    assert_eq!(service.last_rim_source(), RimSource::RimFallback);

    let outlier = Rect::new(0.78, 0.35, 0.18, 0.05);
    let _ = service.process_frame(&[obj("rim", outlier, 0.85)], 0.7);
    assert!(!service.did_snap_dynamic_rim());
    assert!(service.locked_rim_box().expect("rim").mid_x() < 0.55);
}

#[test]
fn stale_pending_jump_expires_after_timeout() {
    let initial = Rect::new(0.40, 0.20, 0.20, 0.05);
    let mut service =
        AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, Some(initial)));
    let outlier = Rect::new(0.75, 0.30, 0.18, 0.15);

    let _ = service.process_frame(&[obj("hoop", outlier, 0.85)], 1.0);
    assert!(!service.did_snap_dynamic_rim());

    let _ = service.process_frame(&[obj("hoop", outlier, 0.85)], 2.0);
    assert!(!service.did_snap_dynamic_rim());
}

#[test]
fn large_jump_requires_sustained_confirmation_and_resets_pending_goal() {
    let initial = Rect::new(0.40, 0.20, 0.20, 0.05);
    let mut service =
        AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, Some(initial)));

    let init_hoop = Rect::new(0.40, 0.197, 0.20, 0.14);
    let ball_at_rim = obj("ball", Rect::new(0.45, 0.16, 0.10, 0.10), 0.85);
    let _ = service.process_frame(&[obj("hoop", init_hoop, 0.85), ball_at_rim], 0.1);

    let jumped = Rect::new(0.72, 0.35, 0.18, 0.14);
    let _ = service.process_frame(&[obj("hoop", jumped, 0.85)], 0.2);
    assert!(!service.did_snap_dynamic_rim());

    // Brief 0.1s confirmation is still ignored so short occlusions cannot ping-pong.
    let _ = service.process_frame(&[obj("hoop", jumped, 0.85)], 0.3);
    assert!(!service.did_snap_dynamic_rim());

    let emitted = service.process_frame(&[obj("hoop", jumped, 0.85)], 0.45);
    assert!(emitted.is_none());
    assert!(service.did_snap_dynamic_rim());
    assert_eq!(service.last_rim_source(), RimSource::Hoop);
    assert!(approx_eq(
        service.locked_rim_box().expect("rim").x,
        jumped.x,
        1e-4
    ));
    assert!(service.process_frame(&[], 2.0).is_none());
}

#[test]
fn dual_hoop_frame_stays_locked_when_far_hoop_has_higher_confidence() {
    let main_hoop = Rect::new(0.424, 0.240, 0.025, 0.047);
    let far_hoop = Rect::new(0.728, 0.310, 0.023, 0.047);
    let mut service = AnalysisLogicService::new(dynamic_config(
        CameraMode::Dynamic,
        Some(AnalysisLogicService::estimate_rim_box_from_hoop(main_hoop)),
    ));

    // Even when the adjacent court hoop has much higher confidence across many frames,
    // keep tracking the currently visible main hoop instead of ping-ponging.
    for i in 1..=10 {
        let t = i as f64 * 0.1;
        let _ = service.process_frame(
            &[obj("hoop", main_hoop, 0.35), obj("hoop", far_hoop, 0.90)],
            t,
        );
        assert!(!service.did_snap_dynamic_rim());
        assert!(service.locked_rim_box().expect("rim").mid_x() < 0.50);
    }
}

#[test]
fn large_jump_snaps_immediately_after_long_total_loss() {
    let initial = Rect::new(0.40, 0.20, 0.20, 0.05);
    let mut service =
        AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, Some(initial)));
    // Short loss (4 frames) must NOT bypass confirmation.
    for i in 1..=4 {
        let _ = service.process_frame(&[], i as f64 * 0.05);
    }
    let new_scene = Rect::new(0.12, 0.28, 0.16, 0.12);
    let _ = service.process_frame(&[obj("hoop", new_scene, 0.85)], 0.25);
    assert!(!service.did_snap_dynamic_rim());

    // Long total loss (15 frames) allows instant snap on the new scene.
    for i in 1..=15 {
        let _ = service.process_frame(&[], 0.30 + i as f64 * 0.05);
    }
    let _ = service.process_frame(&[obj("hoop", new_scene, 0.85)], 1.10);
    assert!(service.did_snap_dynamic_rim());
    assert!(approx_eq(
        service.locked_rim_box().expect("rim").x,
        new_scene.x,
        1e-4
    ));
}

#[test]
fn fixed_mode_ignores_hoop_changes_during_detection_and_supports_periodic_recalibration() {
    let initial = Rect::new(0.40, 0.20, 0.18, 0.06);
    let mut service = AnalysisLogicService::new(dynamic_config(CameraMode::Fixed, Some(initial)));
    let moved = Rect::new(0.70, 0.35, 0.20, 0.15);

    let _ = service.process_frame(&[obj("hoop", moved, 0.85)], 0.1);
    let _ = service.process_frame(&[obj("hoop", moved, 0.85)], 0.2);
    assert_eq!(service.locked_rim_box(), Some(initial));
    assert!(!service.did_snap_dynamic_rim());

    // Periodic recalibration (60s) uses hoop first with 2-frame confirmation
    let shifted = Rect::new(0.44, 0.21, 0.18, 0.16);
    service.check_periodic_rim_recalibration(&[obj("hoop", shifted, 0.9)], 60.0);
    assert!(service.needs_followup_rim_check());
    assert!(service.should_run_periodic_recalibration(60.1, 60.0));

    service.check_periodic_rim_recalibration(&[obj("hoop", shifted, 0.9)], 62.0);
    assert!(!service.needs_followup_rim_check());
    assert_eq!(service.last_rim_source(), RimSource::Hoop);
    assert!(service.locked_rim_box().expect("rim").x > initial.x);
    assert!(!service.should_run_periodic_recalibration(80.0, 62.0));
    assert!(service.should_run_periodic_recalibration(122.0, 62.0));
}

#[test]
fn external_dynamic_scan_locks_late_and_follows_cut() {
    let mut service = AnalysisLogicService::new(dynamic_config(CameraMode::Dynamic, None));
    assert!(service.update_dynamic_rim_for_external_scan(&[], 0.0).is_none());

    let h1 = Rect::new(0.20, 0.20, 0.16, 0.14);
    assert!(service
        .update_dynamic_rim_for_external_scan(&[obj("hoop", h1, 0.85)], 0.125)
        .is_none());
    assert!(service
        .update_dynamic_rim_for_external_scan(&[obj("hoop", h1, 0.85)], 0.250)
        .is_none());
    let locked = service
        .update_dynamic_rim_for_external_scan(&[obj("hoop", h1, 0.85)], 0.375)
        .expect("locked");
    assert!(approx_eq(locked.x, h1.x, 1e-4));

    let h2 = Rect::new(0.65, 0.22, 0.16, 0.14);
    let _ = service.update_dynamic_rim_for_external_scan(&[obj("hoop", h2, 0.85)], 0.500);
    assert!(!service.did_snap_dynamic_rim());
    let _ = service.update_dynamic_rim_for_external_scan(&[obj("hoop", h2, 0.85)], 0.625);
    assert!(!service.did_snap_dynamic_rim());
    let snapped = service
        .update_dynamic_rim_for_external_scan(&[obj("hoop", h2, 0.85)], 0.750)
        .expect("snapped");
    assert!(service.did_snap_dynamic_rim());
    assert!(approx_eq(snapped.x, h2.x, 1e-4));
}

#[test]
fn rotate180_raw_frame_detects_goal_in_inverted_coordinates() {
    let mut cfg = verdict_config(true);
    cfg.rotate180 = true;
    let mut service = AnalysisLogicService::new(cfg);

    // Upright goal trajectory: (0.50, 0.125) -> (0.50, 0.17) -> (0.50, 0.20)
    // Raw 180-degree inverted frame coordinates: (1 - x, 1 - y)
    let raw_b1 = ball(0.50, 0.125, 0.10).rotated_180();
    let raw_b2 = ball(0.50, 0.17, 0.10).rotated_180();
    let raw_b3 = ball(0.50, 0.20, 0.10).rotated_180();

    assert!(service.process_raw_frame(&[raw_b1], 0.00).is_none());
    assert!(service.process_raw_frame(&[raw_b2], 0.08).is_none());
    match service.process_raw_frame(&[raw_b3], 0.12) {
        Some(AnalysisEvent::EventDetected { verdict, .. }) => {
            assert_eq!(verdict, GoalVerdict::Made);
        }
        other => panic!("expected made event on rotated raw frame, got {other:?}"),
    }
}

#[test]
fn compute_locked_rim_roi_distant_and_medium() {
    let distant_rim = Rect::new(0.3136, 0.2626, 0.0254, 0.0181);
    let roi = AnalysisLogicService::compute_locked_rim_roi(distant_rim, 16.0 / 9.0);
    assert!(roi.width < 0.36);
    assert!(roi.width >= 0.28);
    assert!(roi.height < 0.60);
    assert!(roi.contains_rect(distant_rim));
    assert!(roi.min_x() >= 0.0 && roi.min_y() >= 0.0);
    assert!(roi.max_x() <= 1.0001 && roi.max_y() <= 1.0001);
    assert!(AnalysisLogicService::should_apply_locked_rim_roi(
        distant_rim,
        16.0 / 9.0,
        false
    ));

    let medium_rim = Rect::new(0.45, 0.25, 0.065, 0.045);
    let med_roi = AnalysisLogicService::compute_locked_rim_roi(medium_rim, 16.0 / 9.0);
    assert!(approx_eq(med_roi.width, 0.70, 0.001));
    assert!(approx_eq(med_roi.height, 0.86, 0.001));
    assert!(med_roi.contains_rect(medium_rim));
    assert!(!AnalysisLogicService::should_apply_locked_rim_roi(
        medium_rim,
        16.0 / 9.0,
        false
    ));
    assert!(AnalysisLogicService::should_apply_locked_rim_roi(
        medium_rim,
        16.0 / 9.0,
        true
    ));
}
