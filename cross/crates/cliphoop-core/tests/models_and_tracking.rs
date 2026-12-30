use cliphoop_core::{
    AnalysisResult, BallKalmanFilter, BallTracker, BallTrackerKind, BoundingBox,
    ByteTrackBallTracker, ClipResult, DetectedObject, DetectionSensitivity, GoalEvidence,
    GoalStage2Outcome, GoalVerdict, InferenceConfig, LegacyBallTracker, OCSortBallTracker, Point,
    VideoAnalysisConfig, VideoAnalysisError, VideoClipConfig,
};

const EPS: f64 = 1e-6;

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    (a - b).abs() <= eps
}

fn ball(cx: f64, cy: f64, confidence: f32) -> DetectedObject {
    DetectedObject::new(
        "ball",
        confidence,
        BoundingBox::new(cx - 0.01, cy - 0.01, 0.02, 0.02),
        None,
    )
}

#[test]
fn bounding_box_center_iou_distance_and_rotate180() {
    let b = BoundingBox::new(0.0, 0.0, 0.4, 0.6);
    assert!(approx_eq(b.center_x(), 0.2, 1e-9));
    assert!(approx_eq(b.center_y(), 0.3, 1e-9));

    let b1 = BoundingBox::new(0.0, 0.0, 0.5, 0.5);
    let b2 = BoundingBox::new(0.25, 0.25, 0.5, 0.5);
    let iou = b1.iou(b2);
    assert!(iou > 0.0 && iou < 1.0);
    assert!(approx_eq(iou, 0.0625 / (0.25 + 0.25 - 0.0625), 1e-9));

    let d1 = BoundingBox::new(0.0, 0.0, 0.2, 0.2);
    let d2 = BoundingBox::new(0.3, 0.4, 0.2, 0.2);
    assert!(approx_eq(d1.distance(d2), 0.5, 1e-9));

    let flipped = BoundingBox::new(0.1, 0.2, 0.3, 0.4).rotated_180();
    assert!(approx_eq(flipped.x, 0.6, 1e-9));
    assert!(approx_eq(flipped.y, 0.4, 1e-9));
    assert!(approx_eq(flipped.width, 0.3, 1e-9));
    assert!(approx_eq(flipped.height, 0.4, 1e-9));
}

#[test]
fn config_defaults_and_presets() {
    let inf = InferenceConfig::default();
    assert!((inf.confidence_threshold - 0.15).abs() < 1e-6);
    assert!((inf.nms_threshold - 0.45).abs() < 1e-6);
    assert_eq!(inf.max_detections, 100);
    assert!(inf.enable_memory_optimization);

    let cfg = VideoAnalysisConfig::default();
    assert_eq!(cfg.frame_skip, 3);
    assert_eq!(cfg.calibration_frames, 30);
    assert!(cfg.start_time.is_none());
    assert!(cfg.end_time.is_none());
    assert_eq!(cfg.ball_tracker, BallTrackerKind::OcSort);
    assert_eq!(cfg.sensitivity, DetectionSensitivity::Balanced);
    assert_eq!(cfg.periodic_recalibration_interval, Some(60.0));

    assert_eq!(
        VideoAnalysisConfig::strict().sensitivity,
        DetectionSensitivity::Strict
    );
    assert_eq!(
        VideoAnalysisConfig::balanced().sensitivity,
        DetectionSensitivity::Balanced
    );
    assert_eq!(
        VideoAnalysisConfig::high_recall().sensitivity,
        DetectionSensitivity::HighRecall
    );
    assert_eq!(VideoAnalysisConfig::performance().frame_skip, 5);
    assert_eq!(
        VideoAnalysisConfig::high_precision().sensitivity,
        DetectionSensitivity::Strict
    );

    let clip_cfg = VideoClipConfig::default();
    assert!(approx_eq(clip_cfg.lead_time, 4.0, 1e-9));
    assert!(approx_eq(clip_cfg.trail_time, 2.0, 1e-9));
    assert_eq!(clip_cfg.max_concurrent_exports, 2);
}

#[test]
fn detected_object_and_goal_evidence_serde_roundtrip() {
    let obj = DetectedObject::new(
        "basketball",
        0.95,
        BoundingBox::new(0.1, 0.2, 0.3, 0.4),
        Some(1.5),
    );
    let json = serde_json::to_string(&obj).expect("serialize detected object");
    let decoded: DetectedObject = serde_json::from_str(&json).expect("deserialize detected object");
    assert_eq!(decoded, obj);

    let evidence = GoalEvidence {
        stage1_passed: true,
        entry_offset: Some(0.21),
        stage2_outcome: GoalStage2Outcome::InsufficientFrames,
        below_zone_frames: Some(1),
        drop_distance: Some(0.031),
        horizontal_drift: Some(0.012),
        net_motion_score: None,
    };
    let ev_json = serde_json::to_string(&evidence).expect("serialize evidence");
    assert!(ev_json.contains("\"stage1Passed\":true"));
    assert!(ev_json.contains("\"insufficientFrames\""));
    let ev_decoded: GoalEvidence = serde_json::from_str(&ev_json).expect("deserialize evidence");
    assert_eq!(ev_decoded, evidence);

    let clip_res = ClipResult::new("/tmp/clip.mp4", 1, 10.5, 6.0, 1_024_000);
    assert_eq!(clip_res.verdict, GoalVerdict::Made);
    assert!(clip_res.evidence.is_none());

    let res = AnalysisResult {
        events: vec![],
        total_frames: 300,
        duration: 10.0,
    };
    assert!(approx_eq(res.average_fps(), 30.0, 1e-9));

    let err = VideoAnalysisError::ModelNotFound("best.onnx".into());
    assert!(err.to_string().contains("best.onnx"));
    assert_eq!(VideoAnalysisError::Cancelled.to_string(), "操作已取消");
}

#[test]
fn kalman_filter_tracks_ballistic_motion_and_resets() {
    let mut kf = BallKalmanFilter::new(Point::new(0.20, 0.80), 0.0);
    // Simulate parabolic arc: x = 0.2 + 0.5 t, y = 0.8 - 1.2 t + 2.0 t^2
    for step in 1..=8 {
        let t = step as f64 * 0.05;
        let x = 0.20 + 0.5 * t;
        let y = 0.80 - 1.2 * t + 2.0 * t * t;
        kf.predict(t);
        kf.update(Point::new(x, y));
    }
    assert!((kf.velocity().x - 0.5).abs() < 0.25);
    assert!(kf.acceleration().y > 0.0);

    kf.reset(Point::new(0.5, 0.3), 1.0, Point::new(0.1, 0.4));
    assert!(approx_eq(kf.center().x, 0.5, 1e-9));
    assert!(approx_eq(kf.velocity().y, 0.4, 1e-9));
    assert!(approx_eq(kf.timestamp(), 1.0, 1e-9));
}

#[test]
fn legacy_tracker_chooses_ball_nearest_rim_and_checks_gap() {
    let rim_center = Point::new(0.5, 0.10);
    let mut tracker = LegacyBallTracker::new();

    let state = tracker
        .update(&[ball(0.10, 0.60, 0.90), ball(0.50, 0.15, 0.90)], 0.0, rim_center)
        .expect("primary ball");
    assert!(approx_eq(state.box_rect.mid_x(), 0.50, EPS));
    assert!(!state.is_continuous);

    tracker.reset();
    let _ = tracker.update(&[ball(0.50, 0.50, 0.90)], 0.0, rim_center);
    let continuous = tracker
        .update(&[ball(0.50, 0.52, 0.90)], 0.10, rim_center)
        .expect("continuous");
    assert!(continuous.is_continuous);

    let after_gap = tracker
        .update(&[ball(0.50, 0.54, 0.90)], 1.00, rim_center)
        .expect("after gap");
    assert!(!after_gap.is_continuous);
}

#[test]
fn byte_track_bridges_missed_frame_keeps_low_score_and_ignores_distractor() {
    let rim_center = Point::new(0.5, 0.10);
    let mut tracker = ByteTrackBallTracker::new();

    let first = tracker
        .update(&[ball(0.50, 0.90, 0.90)], 0.0, rim_center)
        .expect("first");
    let track_id = first.track_id;

    let second = tracker
        .update(&[ball(0.50, 0.85, 0.90)], 0.1, rim_center)
        .expect("second");
    assert!(second.is_continuous);
    assert_eq!(second.track_id, track_id);

    let missed = tracker.update(&[], 0.2, rim_center).expect("predicted");
    assert!(missed.is_predicted);

    let recovered = tracker
        .update(&[ball(0.50, 0.75, 0.90)], 0.3, rim_center)
        .expect("recovered");
    assert!(!recovered.is_predicted);
    assert!(recovered.is_continuous);
    assert_eq!(recovered.track_id, track_id);
    assert!(approx_eq(
        recovered.previous_observed_center.expect("prev").y,
        0.85,
        EPS
    ));

    // Low-score detection keeps track alive
    tracker.reset();
    let f = tracker
        .update(&[ball(0.50, 0.90, 0.90)], 0.0, rim_center)
        .expect("first");
    let low = tracker
        .update(&[ball(0.50, 0.88, 0.20)], 0.1, rim_center)
        .expect("low score");
    assert!(!low.is_predicted);
    assert_eq!(low.track_id, f.track_id);
    assert!(low.is_continuous);

    // Distractor further from rim does not steal primary selection
    tracker.reset();
    let p1 = tracker
        .update(&[ball(0.10, 0.70, 0.90), ball(0.50, 0.20, 0.90)], 0.0, rim_center)
        .expect("p1");
    assert!(approx_eq(p1.box_rect.mid_x(), 0.50, EPS));
    let p2 = tracker
        .update(&[ball(0.10, 0.70, 0.90), ball(0.50, 0.25, 0.90)], 0.1, rim_center)
        .expect("p2");
    assert!(approx_eq(p2.box_rect.mid_x(), 0.50, EPS));
}

#[test]
fn oc_sort_reacquires_track_after_multiple_misses() {
    let rim_center = Point::new(0.5, 0.10);
    let mut tracker = OCSortBallTracker::new();

    let first = tracker
        .update(&[ball(0.50, 0.90, 0.90)], 0.0, rim_center)
        .expect("first");
    let track_id = first.track_id;

    let _ = tracker.update(&[ball(0.50, 0.85, 0.90)], 0.1, rim_center);
    let missed1 = tracker.update(&[], 0.2, rim_center).expect("m1");
    assert!(missed1.is_predicted);
    let missed2 = tracker.update(&[], 0.3, rim_center).expect("m2");
    assert!(missed2.is_predicted);

    let recovered = tracker
        .update(&[ball(0.50, 0.70, 0.90)], 0.4, rim_center)
        .expect("recovered");
    assert!(!recovered.is_predicted);
    assert_eq!(recovered.track_id, track_id);
    assert!(recovered.is_continuous);
}
