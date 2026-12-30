#![cfg(feature = "cloud-decision")]

use std::collections::BTreeSet;

use cliphoop_core::goal_decision::{
    mark_scan_candidate, scan_dynamic_candidates, scan_fixed_candidates, scan_rim_window,
    select_stable_rim_box, RimDetectConfig, ScanConfig,
};
use cliphoop_core::{
    AnalysisLogicService, BoundingBox, CameraMode, DetectedObject, ExecutionProviderKind,
    FrameSource, GoalVerdict, ObjectDetector, Rect, RgbFrameView, VideoAnalysisConfig,
    VideoAnalysisError, VideoFrame, VideoMetadata,
};

struct MockFrameSource {
    meta: VideoMetadata,
    frames: Vec<VideoFrame>,
    cursor: usize,
}

impl MockFrameSource {
    fn new(fps: f64, frame_count: usize) -> Self {
        let frames = (0..frame_count)
            .map(|i| VideoFrame {
                width: 8,
                height: 8,
                data: vec![0u8; 8 * 8 * 3],
                timestamp: i as f64 / fps,
            })
            .collect();
        Self {
            meta: VideoMetadata {
                width: 8,
                height: 8,
                fps,
                duration: frame_count as f64 / fps,
            },
            frames,
            cursor: 0,
        }
    }
}

impl FrameSource for MockFrameSource {
    fn metadata(&self) -> &VideoMetadata {
        &self.meta
    }

    fn next_frame(&mut self) -> Result<Option<VideoFrame>, VideoAnalysisError> {
        if self.cursor >= self.frames.len() {
            return Ok(None);
        }
        let frame = self.frames[self.cursor].clone();
        self.cursor += 1;
        Ok(Some(frame))
    }
}

struct MockDetector {
    script: Vec<(f64, Vec<DetectedObject>)>,
    calls: Vec<(Option<Rect>, Option<BTreeSet<String>>)>,
}

impl MockDetector {
    fn new(script: Vec<(f64, Vec<DetectedObject>)>) -> Self {
        Self {
            script,
            calls: Vec::new(),
        }
    }
}

impl ObjectDetector for MockDetector {
    fn detect(
        &mut self,
        frame: &RgbFrameView<'_>,
        roi: Option<Rect>,
        label_filter: Option<&BTreeSet<String>>,
    ) -> Result<Vec<DetectedObject>, VideoAnalysisError> {
        self.calls
            .push((roi, label_filter.cloned()));
        let best = self
            .script
            .iter()
            .find(|(t, _)| (t - frame.timestamp).abs() < 1e-6)
            .map(|(_, objs)| objs.clone())
            .unwrap_or_default();
        Ok(best)
    }

    fn active_ep(&self) -> ExecutionProviderKind {
        ExecutionProviderKind::Cpu
    }
}

fn labels(items: &[&str]) -> BTreeSet<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn det(label: &str, conf: f32, cx: f64, cy: f64, w: f64, h: f64) -> DetectedObject {
    DetectedObject::new(
        label,
        conf,
        BoundingBox::new(cx - w / 2.0, cy - h / 2.0, w, h),
        None,
    )
}

#[test]
fn stable_rim_selection_uses_cluster_median_and_rejects_sparse_or_bad_ratio() {
    let mut boxes = vec![
        Rect::new(0.40, 0.30, 0.10, 0.05),
        Rect::new(0.405, 0.302, 0.10, 0.05),
        Rect::new(0.398, 0.299, 0.102, 0.05),
        Rect::new(0.401, 0.301, 0.10, 0.05),
        Rect::new(0.40, 0.30, 0.099, 0.051),
        Rect::new(0.402, 0.303, 0.10, 0.05),
        // Outlier far away should be filtered out.
        Rect::new(0.90, 0.90, 0.05, 0.05),
        Rect::new(0.92, 0.88, 0.05, 0.05),
        // Bad width/height ratio near the cluster should be filtered out.
        Rect::new(0.40, 0.30, 0.01, 0.05),
    ];
    let stable = select_stable_rim_box(&boxes, 6).expect("stable rim from 6 inliers");
    assert!((stable.x - 0.401).abs() < 0.005);
    assert!((stable.y - 0.301).abs() < 0.005);
    assert!((stable.width - 0.10).abs() < 0.005);
    assert!((stable.height - 0.05).abs() < 0.005);

    // Too few total boxes.
    assert!(select_stable_rim_box(&boxes[..5], 6).is_none());
    // Too few inliers after ratio/outlier filtering (5 good + 4 outliers).
    let mut few_inliers = boxes[..5].to_vec();
    few_inliers.extend(boxes[6..].iter().copied());
    assert!(select_stable_rim_box(&few_inliers, 6).is_none());
    // Degenerate widths are rejected after refinement.
    let tiny = vec![Rect::new(0.4, 0.3, 0.004, 0.004); 6];
    assert!(select_stable_rim_box(&tiny, 6).is_none());
    let _ = &mut boxes;
}

#[test]
fn rim_window_prefers_hoop_conversion_with_rim_fallback() {
    let mut source = MockFrameSource::new(8.0, 8);
    let mut script = Vec::new();
    for i in 0..6 {
        let t = i as f64 / 8.0;
        script.push((
            t,
            vec![
                // Hoop has lower confidence than a rim detection, but hoop is preferred.
                det("hoop", 0.90, 0.45, 0.35, 0.10, 0.10),
                det("rim", 0.99, 0.80, 0.80, 0.05, 0.03),
            ],
        ));
    }
    // Frame 6 has only a far-away rim detection (fallback path; filtered as an outlier).
    script.push((
        6.0 / 8.0,
        vec![det("rim", 0.60, 0.15, 0.12, 0.10, 0.04)],
    ));
    // Frame 7 is below confidence and ignored.
    script.push((7.0 / 8.0, vec![det("rim", 0.05, 0.1, 0.1, 0.1, 0.1)]));

    let mut detector = MockDetector::new(script);
    let cfg = RimDetectConfig::default();
    let target = labels(&["rim"]);
    let hoop = labels(&["hoop"]);
    let win = scan_rim_window(&mut source, &mut detector, &cfg, &target, &hoop)
        .expect("rim window scan");

    assert_eq!(win.samples, 8);
    assert_eq!(win.boxes.len(), 7);
    let expected_hoop_rim = AnalysisLogicService::estimate_rim_box_from_hoop(Rect::new(
        0.40, 0.30, 0.10, 0.10,
    ));
    assert!((win.boxes[0].y - expected_hoop_rim.y).abs() < 1e-9);
    assert!((win.boxes[0].height - expected_hoop_rim.height).abs() < 1e-9);
    let fallback = win.boxes[6];
    assert!((fallback.x - 0.10).abs() < 1e-9);
    assert!((fallback.y - 0.10).abs() < 1e-9);
    assert!((fallback.width - 0.10).abs() < 1e-9);
    assert!((fallback.height - 0.04).abs() < 1e-9);

    let filter = detector.calls[0]
        .1
        .as_ref()
        .expect("label filter passed");
    assert!(filter.contains("rim") && filter.contains("hoop"));
    // Hoop detections have priority here, so all six boxes come from conversion.
    assert_eq!(
        select_stable_rim_box(&win.boxes, 6).expect("stable rim"),
        select_stable_rim_box(&win.boxes[..6], 6).expect("six hoop boxes stable")
    );
    // The far-away rim fallback box is filtered out as an outlier.
    let stable = select_stable_rim_box(&win.boxes, 6).unwrap();
    assert!((stable.x - 0.40).abs() < 1e-6);
    assert!((stable.width - 0.10).abs() < 1e-6);
}

#[test]
fn fixed_scan_crops_roi_clusters_trigger_hits_and_ignores_noise() {
    let rim = Rect::new(0.40, 0.30, 0.10, 0.05);
    let cfg = ScanConfig::default();
    let expected_crop = {
        // Matches expand_and_clamp_box(rim, 4.0, 5.0).
        Rect::new(0.0, 0.05, 0.90, 0.55)
    };
    let ball_labels = labels(&["basketball"]);

    let mut script = Vec::new();
    for i in 0..17 {
        let t = i as f64 / 8.0;
        let mut objs = Vec::new();
        match i {
            2 => objs.push(det("basketball", 0.80, 0.47, 0.36, 0.02, 0.02)),
            // Closest to the rim center (0.45, 0.325): cluster keeps this hit.
            4 => objs.push(det("basketball", 0.95, 0.45, 0.325, 0.02, 0.02)),
            6 => objs.push(det("basketball", 0.85, 0.43, 0.36, 0.02, 0.02)),
            // Outside the trigger zone (far right/lower).
            10 => objs.push(det("basketball", 0.99, 0.90, 0.90, 0.02, 0.02)),
            // Low confidence inside the trigger zone.
            12 => objs.push(det("basketball", 0.05, 0.45, 0.325, 0.02, 0.02)),
            // Non-ball label inside the trigger zone.
            14 => objs.push(det("person", 0.99, 0.45, 0.325, 0.02, 0.02)),
            _ => {}
        }
        script.push((t, objs));
    }

    let mut source = MockFrameSource::new(8.0, 17);
    let mut detector = MockDetector::new(script);
    let mut progress = Vec::new();
    let outcome = scan_fixed_candidates(
        &mut source,
        &mut detector,
        rim,
        &cfg,
        &ball_labels,
        |ts, frames, hits| progress.push((ts, frames, hits)),
    )
    .expect("fixed scan");

    assert_eq!(outcome.frames, 17);
    assert_eq!(outcome.hits, 3);
    assert_eq!(outcome.rim_box, Some(rim));
    assert!((outcome.trigger_zone.unwrap().x - 0.15).abs() < 1e-9);
    let crop_box = outcome.crop_box.expect("crop box");
    assert!((crop_box.x - expected_crop.x).abs() < 1e-9);
    assert!((crop_box.y - expected_crop.y).abs() < 1e-9);
    assert!((crop_box.width - expected_crop.width).abs() < 1e-9);
    assert!((crop_box.height - expected_crop.height).abs() < 1e-9);
    assert_eq!(progress.len(), 17);
    assert_eq!(progress.last().copied(), Some((2.0, 17, 3)));

    // Detector always receives the fixed crop ROI and ball-only label filter.
    assert!(detector.calls.iter().all(|(roi, filter)| {
        roi.is_some_and(|r| {
            (r.x - expected_crop.x).abs() < 1e-9
                && (r.y - expected_crop.y).abs() < 1e-9
                && (r.width - expected_crop.width).abs() < 1e-9
                && (r.height - expected_crop.height).abs() < 1e-9
        }) && filter.as_ref() == Some(&ball_labels)
    }));

    assert_eq!(outcome.candidates.len(), 1);
    let cand = &outcome.candidates[0];
    assert!((cand.timestamp - 0.5).abs() < 1e-6);
    assert!((cand.confidence - 0.95).abs() < 1e-6);
    assert!(cand.rim_box.is_none());
    assert_eq!(cand.local_verdict, GoalVerdict::Made);

    let mut marked = cand.clone();
    mark_scan_candidate(&mut marked);
    assert_eq!(marked.local_verdict, GoalVerdict::Ambiguous);
    assert!(marked.local_evidence.is_none());
}

#[test]
fn dynamic_scan_tracks_rim_and_carries_rim_box_on_candidates() {
    let config = VideoAnalysisConfig {
        camera_mode: CameraMode::Dynamic,
        calibration_frames: 3,
        ..VideoAnalysisConfig::default()
    };
    let cfg = ScanConfig::default();
    let mut script = Vec::new();
    for i in 0..17 {
        let t = i as f64 / 8.0;
        let ball_conf = if i == 6 { 0.96 } else { 0.80 };
        let (ball_x, ball_y) = if i == 6 { (0.45, 0.32) } else { (0.46, 0.33) };
        script.push((
            t,
            vec![
                det("hoop", 0.95, 0.45, 0.35, 0.10, 0.10),
                det("basketball", ball_conf, ball_x, ball_y, 0.02, 0.02),
            ],
        ));
    }
    let mut source = MockFrameSource::new(8.0, 17);
    let mut detector = MockDetector::new(script);
    let outcome = scan_dynamic_candidates(
        &mut source,
        &mut detector,
        None,
        &cfg,
        &config,
        |_, _, _| {},
    )
    .expect("dynamic scan");

    assert_eq!(outcome.frames, 17);
    assert!(outcome.rim_box.is_some(), "dynamic scan must report tracked rim");
    assert!(outcome.hits >= 1, "expected trigger hits after calibration");
    assert_eq!(outcome.candidates.len(), 1);
    let cand = &outcome.candidates[0];
    assert!(cand.rim_box.is_some(), "dynamic candidate must carry per-frame rim box");
    assert!((cand.timestamp - 6.0 / 8.0).abs() < 1e-6);
    assert!((cand.confidence - 0.96).abs() < 1e-6);
    // Dynamic scan queries full frame with rim/hoop/ball labels.
    let (roi, filter) = &detector.calls[0];
    assert!(roi.is_none());
    let filter = filter.as_ref().expect("dynamic label filter");
    assert!(filter.contains("hoop") && filter.contains("rim") && filter.contains("basketball"));
}

#[test]
fn dynamic_scan_without_any_rim_detection_returns_no_rim_or_candidates() {
    let config = VideoAnalysisConfig {
        camera_mode: CameraMode::Dynamic,
        calibration_frames: 3,
        ..VideoAnalysisConfig::default()
    };
    let mut source = MockFrameSource::new(8.0, 8);
    let mut script = Vec::new();
    for i in 0..8 {
        let t = i as f64 / 8.0;
        script.push((t, vec![det("basketball", 0.95, 0.5, 0.5, 0.02, 0.02)]));
    }
    let mut detector = MockDetector::new(script);
    let outcome = scan_dynamic_candidates(
        &mut source,
        &mut detector,
        None,
        &ScanConfig::default(),
        &config,
        |_, _, _| {},
    )
    .expect("dynamic scan without rim");
    assert!(outcome.rim_box.is_none());
    assert!(outcome.candidates.is_empty());
}
