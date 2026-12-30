use std::collections::{BTreeMap, BTreeSet};

use cliphoop_core::{
    apply_mask_neutral_gray, measure_center_instance_quality, select_center_instance, BallSample,
    BallTrajectoryModel, BodyProfile, ClusterInput, EnhancedReIDExtractor, InstanceMask,
    JerseyColorSample, PerspectiveHeightModel, PerspectiveHeightSample, PlayerAssignmentSource,
    PlayerGroupingPolicy, Point, PoseDetection, PoseKeypoint, Rect, RgbImage, SessionGroupingMeta,
    ShooterClusterer, ShooterEvent, ShooterFinder, ShooterPoseScorer, ShootingMotionAnalyzer,
    SimpleIoUTracker, SlotInheritance, TrackedPerson, TrackedPoseSample,
};

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    (a - b).abs() <= eps
}

#[test]
fn simple_iou_tracker_tracks_and_expires() {
    let mut tracker = SimpleIoUTracker::new(0.22, 2);
    let f1 = tracker.update(&[(0.9, Rect::new(0.1, 0.2, 0.1, 0.3))]);
    assert_eq!(f1.len(), 1);
    let tid = f1[0].track_id;

    let f2 = tracker.update(&[(0.85, Rect::new(0.11, 0.2, 0.1, 0.3))]);
    assert_eq!(f2[0].track_id, tid);

    // Miss 3 frames (> max_missed=2) -> expires, gets new track id
    for _ in 0..3 {
        let _ = tracker.update(&[]);
    }
    let f3 = tracker.update(&[(0.9, Rect::new(0.11, 0.2, 0.1, 0.3))]);
    assert_ne!(f3[0].track_id, tid);
}

#[test]
fn shooter_pose_scorer_prefers_raised_wrist_near_ball() {
    let shooter = TrackedPerson {
        track_id: 1,
        confidence: 0.9,
        box_rect: Rect::new(0.20, 0.30, 0.10, 0.30),
    };
    let mut kpts = vec![PoseKeypoint::default(); 17];
    kpts[5] = PoseKeypoint::new(0.23, 0.36, 0.9); // L shoulder
    kpts[6] = PoseKeypoint::new(0.27, 0.36, 0.9); // R shoulder
    kpts[9] = PoseKeypoint::new(0.29, 0.32, 0.9); // L wrist raised above shoulder
    kpts[11] = PoseKeypoint::new(0.23, 0.48, 0.9); // L hip
    kpts[12] = PoseKeypoint::new(0.27, 0.48, 0.9); // R hip

    let pose = PoseDetection {
        box_rect: shooter.box_rect,
        confidence: 0.9,
        keypoints: kpts,
    };

    let matches = ShooterPoseScorer::score_frame(
        Point::new(0.30, 0.31),
        &[shooter],
        &[pose],
        true,
    );
    assert_eq!(matches.len(), 1);
    assert_eq!(matches[0].track_id, 1);
    assert!(matches[0].raised);
    assert!(matches[0].score > 1.5);
}

#[test]
fn ball_trajectory_model_fits_parabola_and_rejects_outliers() {
    let t_goal = 4.0;
    // True parabola: x = 0.5 + 0.2*tau, y = 0.15 + 0.6*tau + 0.8*tau^2
    let mut samples = Vec::new();
    for step in 1..=10 {
        let tau = -1.1 + step as f64 * 0.1;
        let t = t_goal + tau;
        samples.push(BallSample {
            timestamp: t,
            position: Point::new(0.5 + 0.2 * tau, 0.15 + 0.6 * tau + 0.8 * tau * tau),
        });
    }
    // Add outlier
    samples.push(BallSample {
        timestamp: 3.4,
        position: Point::new(0.95, 0.95),
    });

    let model = BallTrajectoryModel::fit(&samples, t_goal, Some(Point::new(0.5, 0.15)), 0.045, 4)
        .expect("fitted parabola");
    assert!(approx_eq(model.half_g, 0.8, 0.05));
    assert!(approx_eq(model.vx, 0.2, 0.05));
    assert!(model.inlier_count >= 9);
    assert!(model.mean_residual < 0.01);
}

#[test]
fn shooting_motion_analyzer_and_shooter_finder() {
    let mut k1 = vec![PoseKeypoint::default(); 17];
    k1[5] = PoseKeypoint::new(0.24, 0.46, 0.9);
    k1[7] = PoseKeypoint::new(0.26, 0.48, 0.9);
    k1[9] = PoseKeypoint::new(0.25, 0.44, 0.9);
    let mut k2 = vec![PoseKeypoint::default(); 17];
    k2[0] = PoseKeypoint::new(0.27, 0.40, 0.9); // nose facing right toward rim
    k2[5] = PoseKeypoint::new(0.24, 0.44, 0.9);
    k2[6] = PoseKeypoint::new(0.25, 0.44, 0.9);
    k2[7] = PoseKeypoint::new(0.27, 0.41, 0.9);
    k2[9] = PoseKeypoint::new(0.29, 0.34, 0.9); // wrist extended up & toward rim

    let samples = vec![
        TrackedPoseSample {
            timestamp: 2.8,
            box_rect: Rect::new(0.20, 0.42, 0.10, 0.32),
            pose: PoseDetection {
                box_rect: Rect::new(0.20, 0.42, 0.10, 0.32),
                confidence: 0.9,
                keypoints: k1,
            },
        },
        TrackedPoseSample {
            timestamp: 3.0,
            box_rect: Rect::new(0.20, 0.37, 0.10, 0.32),
            pose: PoseDetection {
                box_rect: Rect::new(0.20, 0.37, 0.10, 0.32),
                confidence: 0.9,
                keypoints: k2,
            },
        },
    ];

    let motion = ShootingMotionAnalyzer::evaluate(
        3.0,
        Some(Point::new(0.295, 0.33)),
        &samples,
        Some(Point::new(0.60, 0.15)),
        Some(0.74),
    );
    assert!(motion.total() > 0.3);

    // ShooterFinder picks track 2 (strong release with possession) over earlier passer track 1
    let events = vec![
        ShooterEvent {
            timestamp: 2.0,
            score: 1.5,
            track_id: 1,
            raised: false,
            ball_rising: false,
            ball_approaching_rim: false,
            pre_possession_frames: 2,
            shooting_action_score: 0.0,
            trajectory_bonus: 0.0,
            is_after_trajectory_launch: false,
            shooting_action_probability: None,
        },
        ShooterEvent {
            timestamp: 3.1,
            score: 1.8,
            track_id: 2,
            raised: true,
            ball_rising: true,
            ball_approaching_rim: true,
            pre_possession_frames: 2,
            shooting_action_score: 0.6,
            trajectory_bonus: 0.7,
            is_after_trajectory_launch: false,
            shooting_action_probability: None,
        },
    ];
    let sel = ShooterFinder::select_shooter(&events, 4.0, 0.45, 0.6).expect("selected");
    assert_eq!(sel.track_id, 2);
    assert!(sel.raised);
}

#[test]
fn perspective_height_body_profile_reid_fusion_and_clustering() {
    // Linear perspective: height = 0.4 * foot_y + 0.05
    let samples: Vec<PerspectiveHeightSample> = (0..12)
        .map(|i| {
            let fy = 0.35 + i as f64 * 0.04;
            PerspectiveHeightSample {
                foot_y: fy,
                height: 0.4 * fy + 0.05,
            }
        })
        .collect();
    let model = PerspectiveHeightModel::fit(&samples).expect("height model");
    assert!(approx_eq(model.slope, 0.4, 1e-4));
    assert!(approx_eq(model.intercept, 0.05, 1e-4));

    // ReID fusion preserves unit norm and weighted cosine identity
    let o1 = vec![1.0_f32, 0.0, 0.0];
    let v1 = vec![0.0_f32, 1.0, 0.0];
    let o2 = vec![0.0_f32, 1.0, 0.0];
    let v2 = vec![0.0_f32, 1.0, 0.0];
    let f1 = EnhancedReIDExtractor::fuse(Some(&o1), Some(&v1), 0.60).expect("f1");
    let f2 = EnhancedReIDExtractor::fuse(Some(&o2), Some(&v2), 0.60).expect("f2");
    // cos(o1, o2)=0, cos(v1, v2)=1 -> expected fused cos = 0.40
    assert!((ShooterClusterer::cosine_similarity(&f1, &f2) - 0.40).abs() < 1e-5);

    // Clustering separates white vs black jersey even when appearance vectors are close
    let white_body = BodyProfile {
        relative_height: Some(1.0),
        aspect_ratio: Some(0.32),
        skeleton_build_ratio: None,
        jersey_color: Some(JerseyColorSample::new(0.92, 0.92, 0.92)),
        sample_count: 3,
    };
    let black_body = BodyProfile {
        relative_height: Some(1.0),
        aspect_ratio: Some(0.32),
        skeleton_build_ratio: None,
        jersey_color: Some(JerseyColorSample::new(0.10, 0.10, 0.10)),
        sample_count: 3,
    };

    let v = ShooterClusterer::l2_normalize(&[0.8, 0.6, 0.0]);
    let items = vec![
        ClusterInput {
            clip_id: "c1".into(),
            vector: v.clone(),
            body_profile: Some(white_body),
        },
        ClusterInput {
            clip_id: "c2".into(),
            vector: v.clone(),
            body_profile: Some(white_body),
        },
        ClusterInput {
            clip_id: "c3".into(),
            vector: v,
            body_profile: Some(black_body),
        },
    ];
    let (assign, groups) = ShooterClusterer::cluster(&items, 0.78, 0.06, 0.85, 0.12, 0.35, 10);
    assert_eq!(groups, 2);
    assert_eq!(assign["c1"], assign["c2"]);
    assert_ne!(assign["c1"], assign["c3"]);

    let (team_assign, team_cnt) = ShooterClusterer::cluster_team_uniform(&items);
    assert_eq!(team_cnt, 2);
    assert_eq!(team_assign["c1"], "浅色队");
    assert_eq!(team_assign["c3"], "深色队");
}

#[test]
fn person_mask_center_selection_quality_and_neutral_gray_fill() {
    let side_defender = InstanceMask {
        confidence: 0.95,
        width: 4,
        height: 4,
        alpha: vec![1.0; 16],
        area_ratio: 0.25,
        centroid_x: 0.10,
        centroid_y: 0.50,
    };
    let center_shooter = InstanceMask {
        confidence: 0.88,
        width: 4,
        height: 4,
        alpha: vec![
            0.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 1.0, 0.0,
            0.0, 1.0, 1.0, 0.0,
            0.0, 0.0, 0.0, 0.0,
        ],
        area_ratio: 0.25,
        centroid_x: 0.50,
        centroid_y: 0.50,
    };

    let instances = vec![side_defender, center_shooter.clone()];
    assert_eq!(select_center_instance(&instances), Some(1));
    let q = measure_center_instance_quality(&instances).expect("quality");
    assert!(approx_eq(q.coverage, 0.25, 1e-6));
    assert!(approx_eq(q.center_offset, 0.0, 1e-6));

    // Apply mask: foreground white (255) preserved in center, corners filled with neutral gray 115
    let crop = RgbImage::new(4, 4, vec![255u8; 4 * 4 * 3]);
    let masked = apply_mask_neutral_gray(&crop, &center_shooter);
    assert_eq!(&masked.data[0..3], &[115, 115, 115]);
    let center_px = (4 + 1) * 3;
    assert_eq!(&masked.data[center_px..center_px + 3], &[255, 255, 255]);
}

#[test]
fn slot_inheritance_and_session_grouping_meta_slots() {
    assert!(PlayerGroupingPolicy::should_apply(PlayerAssignmentSource::Auto, false));
    assert!(!PlayerGroupingPolicy::should_apply(PlayerAssignmentSource::Manual, false));
    assert!(PlayerGroupingPolicy::should_apply(PlayerAssignmentSource::Manual, true));

    let old = BTreeMap::from([
        ("Player_A".into(), BTreeSet::from(["c1".into(), "c2".into()])),
        ("Player_B".into(), BTreeSet::from(["c3".into()])),
    ]);
    let new = BTreeMap::from([
        ("New_1".into(), BTreeSet::from(["c1".into(), "c2".into(), "c4".into()])),
        ("New_2".into(), BTreeSet::from(["c3".into()])),
    ]);
    let matched = SlotInheritance::matches(&old, &new, 0.5);
    assert_eq!(matched.get("New_1").map(String::as_str), Some("Player_A"));
    assert_eq!(matched.get("New_2").map(String::as_str), Some("Player_B"));

    let mut meta = SessionGroupingMeta::default();
    for i in 0..10 {
        assert_eq!(meta.allocate_slot(&format!("G{i}")), Some(i));
    }
    assert_eq!(meta.allocate_slot("G10"), None);
    meta.release_slot("G3");
    assert_eq!(meta.allocate_slot("G10"), Some(3));
}
