use cliphoop_core::{
    BallSighting, NetMotionDecision, NetMotionGate, NetMotionSample, NetMotionSampler, Point, Rect,
};

fn sample(timestamp: f64, active: f64) -> NetMotionSample {
    NetMotionSample {
        timestamp,
        active_fraction: active,
        mean_difference: active * 100.0,
    }
}

fn sighting(timestamp: f64, x: f64, y: f64) -> BallSighting {
    BallSighting {
        timestamp,
        center: Point::new(x, y),
    }
}

#[test]
fn gate_passes_rejects_and_handles_insufficient_data() {
    let high: Vec<_> = (0..10)
        .map(|i| sample(4.35 + i as f64 * 0.05, 0.05))
        .collect();
    assert_eq!(NetMotionGate::decide(4.0, &high, 0.012), NetMotionDecision::Pass);

    let low: Vec<_> = (0..10)
        .map(|i| sample(4.35 + i as f64 * 0.05, 0.005))
        .collect();
    assert_eq!(NetMotionGate::decide(4.0, &low, 0.012), NetMotionDecision::Reject);

    let sparse: Vec<_> = (0..3)
        .map(|i| sample(4.35 + i as f64 * 0.05, 0.0))
        .collect();
    assert_eq!(
        NetMotionGate::decide(4.0, &sparse, 0.012),
        NetMotionDecision::InsufficientData
    );
}

#[test]
fn samples_outside_window_are_ignored() {
    let mut all: Vec<_> = (0..6)
        .map(|i| sample(4.35 + i as f64 * 0.05, 0.001))
        .collect();
    all.push(sample(4.10, 0.5));
    all.push(sample(5.20, 0.5));
    assert_eq!(NetMotionGate::decide(4.0, &all, 0.012), NetMotionDecision::Reject);
}

#[test]
fn average_activity_and_transient_peak() {
    let samples = vec![
        sample(4.35, 0.02),
        sample(4.40, 0.04),
        sample(4.45, 0.03),
        sample(4.50, 0.03),
        sample(4.55, 0.03),
    ];
    let (mean, count) = NetMotionGate::average_activity(4.0, &samples).expect("activity");
    assert_eq!(count, 5);
    assert!((mean - 0.03).abs() < 1e-9);

    assert!(NetMotionGate::average_activity(4.0, &samples[..4]).is_none());

    let transient_samples = vec![
        sample(3.90, 0.001),
        sample(3.95, 0.16),
        sample(4.00, 0.02),
        sample(4.10, 0.05),
        sample(4.35, 0.004),
        sample(4.60, 0.50),
    ];
    assert_eq!(NetMotionGate::transient_peak(4.0, &transient_samples), Some(0.16));
    assert!(NetMotionGate::transient_peak(4.0, &transient_samples[1..4]).is_none());
}

#[test]
fn ball_reappearance_and_downward_crossing_rules() {
    let rim_box = Rect::new(0.40, 0.10, 0.20, 0.05);

    assert!(NetMotionGate::ball_reappears_below_rim(
        4.0,
        rim_box,
        &[sighting(5.2, 0.50, 0.17)]
    ));
    assert!(!NetMotionGate::ball_reappears_below_rim(
        4.0,
        rim_box,
        &[sighting(4.02, 0.50, 0.17)]
    ));
    assert!(!NetMotionGate::ball_reappears_below_rim(
        4.0,
        rim_box,
        &[sighting(5.7, 0.50, 0.17)]
    ));
    assert!(!NetMotionGate::ball_reappears_below_rim(
        4.0,
        rim_box,
        &[sighting(5.2, 0.72, 0.17)]
    ));
    assert!(!NetMotionGate::ball_reappears_below_rim(
        4.0,
        rim_box,
        &[sighting(5.2, 0.50, 0.12)]
    ));

    // Downward crossing from opening passes
    let crossing = vec![
        sighting(3.70, 0.48, 0.11),
        sighting(3.85, 0.49, 0.12),
        sighting(4.00, 0.50, 0.13),
        sighting(5.20, 0.50, 0.18),
    ];
    assert!(NetMotionGate::ball_crosses_rim_downward(4.0, rim_box, &crossing));

    // Crossing far outside opening is rejected
    assert!(!NetMotionGate::ball_crosses_rim_downward(
        4.0,
        rim_box,
        &[sighting(4.00, 0.85, 0.13), sighting(5.20, 0.50, 0.18)]
    ));

    // Static false detection (>= 0.5s within 0.004 radius) is rejected
    let mut static_case: Vec<_> = (0..8)
        .map(|i| sighting(3.60 + i as f64 * 0.10, 0.50, 0.13))
        .collect();
    static_case.push(sighting(5.20, 0.50, 0.18));
    assert!(!NetMotionGate::ball_crosses_rim_downward(4.0, rim_box, &static_case));

    // Edge-clipped rim falls back to reappearance check
    let edge_rim = Rect::new(0.40, -0.001, 0.20, 0.05);
    assert!(NetMotionGate::ball_crosses_rim_downward(
        4.0,
        edge_rim,
        &[sighting(5.20, 0.50, 0.08)]
    ));
}

#[test]
fn ball_descends_before_anchor_checks() {
    let descending = vec![
        sighting(3.60, 0.50, 0.10),
        sighting(3.80, 0.50, 0.12),
        sighting(4.00, 0.50, 0.15),
    ];
    assert!(NetMotionGate::ball_descends_before_anchor(4.0, &descending));

    let rising = vec![
        sighting(3.60, 0.50, 0.22),
        sighting(3.80, 0.50, 0.18),
        sighting(4.00, 0.50, 0.14),
    ];
    assert!(!NetMotionGate::ball_descends_before_anchor(4.0, &rising));

    let sparse = vec![sighting(4.00, 0.50, 0.15)];
    assert!(NetMotionGate::ball_descends_before_anchor(4.0, &sparse));
}

#[test]
fn net_motion_sampler_computes_luma_diff_masks_ball_and_handles_rotate180() {
    let width = 160;
    let height = 120;
    let rim = Rect::new(0.40, 0.20, 0.20, 0.06);
    let mut sampler = NetMotionSampler::new();

    let frame_a = vec![100u8; width * height];
    let frame_b = vec![140u8; width * height]; // diff = 40 > 18

    // First frame initializes baseline
    assert!(sampler
        .sample_luma(&frame_a, width, height, width, 1.00, rim, false, &[])
        .is_none());

    // Second frame with uniform +40 luma diff => 100% active
    let s1 = sampler
        .sample_luma(&frame_b, width, height, width, 1.04, rim, false, &[])
        .expect("motion sample");
    assert!((s1.active_fraction - 1.0).abs() < 1e-9);
    assert!((s1.mean_difference - 40.0).abs() < 1e-9);

    // Ball box covering the entire net strip leaves < 25% visible => None
    let full_mask = Rect::new(0.35, 0.20, 0.30, 0.30);
    assert!(sampler
        .sample_luma(&frame_a, width, height, width, 1.08, rim, false, &[full_mask])
        .is_none());

    // Gap > 0.2s resets difference window
    assert!(sampler
        .sample_luma(&frame_b, width, height, width, 1.40, rim, false, &[])
        .is_none());

    // rotate180 samples the opposite side of the raw buffer without error
    let mut rotated_sampler = NetMotionSampler::new();
    assert!(rotated_sampler
        .sample_luma(&frame_a, width, height, width, 2.00, rim, true, &[])
        .is_none());
    let s_rot = rotated_sampler
        .sample_luma(&frame_b, width, height, width, 2.04, rim, true, &[])
        .expect("rotated sample");
    assert!((s_rot.active_fraction - 1.0).abs() < 1e-9);
}
