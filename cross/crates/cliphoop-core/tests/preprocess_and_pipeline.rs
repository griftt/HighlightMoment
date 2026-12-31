use std::collections::BTreeSet;

use cliphoop_core::{
    apply_class_aware_nms, letterbox_rgb_to_nchw, parse_yolo_output, AnalysisEvent, BoundingBox,
    CancellationToken, DetectedObject, DetectionSensitivity, ExecutionProviderKind, FrameSource,
    GoalAnalysisPipeline, GoalVerdict, InferenceConfig, LetterboxParams, ObjectDetector,
    PipelineOptions, Rect, RgbFrameView, RimMarkBox, VideoAnalysisConfig, VideoAnalysisError,
    VideoFrame, VideoMetadata, DEFAULT_GOAL_CLASS_NAMES,
};

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    (a - b).abs() <= eps
}

#[test]
fn letterbox_black_border_and_roi_inverse_mapping() {
    // 1280x720 solid white image -> 640x640 letterbox:
    // scale = 0.5, scaled = 640x360, pad_x = 0, pad_y = 140
    let src_w = 1280;
    let src_h = 720;
    let rgb = vec![255u8; src_w * src_h * 3];
    let mut nchw = vec![0.0_f32; 3 * 640 * 640];

    let lb = letterbox_rgb_to_nchw(&rgb, src_w, src_h, None, 640, 640, &mut nchw);
    assert!(approx_eq(lb.scale, 0.5, 1e-9));
    assert!(approx_eq(lb.pad_x, 0.0, 1e-9));
    assert!(approx_eq(lb.pad_y, 140.0, 1e-9));

    // Top/bottom letterbox bars must be black (0.0)
    assert!((nchw[0] - 0.0).abs() < 1e-6);
    assert!((nchw[139 * 640 + 320] - 0.0).abs() < 1e-6);
    assert!((nchw[500 * 640 + 320] - 0.0).abs() < 1e-6);
    // Center active region must be white (1.0)
    assert!((nchw[320 * 640 + 320] - 1.0).abs() < 1e-6);

    // Unmap center box in 640x640 -> (0.5, 0.5) in full frame
    let full_box = lb.unmap_xyxy(256.0, 284.0, 384.0, 356.0);
    assert!(approx_eq(full_box.x, 0.4, 1e-6));
    assert!(approx_eq(full_box.y, 0.4, 1e-6));
    assert!(approx_eq(full_box.width, 0.2, 1e-6));
    assert!(approx_eq(full_box.height, 0.2, 1e-6));

    // ROI inverse mapping: roi = [0.2, 0.1, 0.5, 0.5]
    let roi = Rect::new(0.2, 0.1, 0.5, 0.5);
    let roi_lb = LetterboxParams::compute(src_w, src_h, Some(roi), 640, 640);
    // Center of ROI in model space (320, 320) -> full-frame center of ROI (0.45, 0.35)
    let mapped = roi_lb.unmap_xyxy(
        roi_lb.pad_x + roi_lb.scaled_w * 0.25,
        roi_lb.pad_y + roi_lb.scaled_h * 0.25,
        roi_lb.pad_x + roi_lb.scaled_w * 0.75,
        roi_lb.pad_y + roi_lb.scaled_h * 0.75,
    );
    assert!(approx_eq(mapped.center_x(), 0.45, 1e-6));
    assert!(approx_eq(mapped.center_y(), 0.35, 1e-6));
    assert!(approx_eq(mapped.width, 0.25, 1e-6));
    assert!(approx_eq(mapped.height, 0.25, 1e-6));
}

#[test]
fn unmap_xyxy_clamps_out_of_bounds_coordinates_to_unit_interval() {
    let lb = LetterboxParams::compute(1280, 720, None, 640, 640);
    // Extends above the top letterbox edge (y < pad_y=140) and beyond right edge (x > 640).
    let clamped = lb.unmap_xyxy(580.0, 130.0, 660.0, 180.0);
    assert!(clamped.x >= 0.0 && clamped.x <= 1.0);
    assert!(clamped.y >= 0.0 && clamped.y <= 1.0);
    assert!(approx_eq(clamped.y, 0.0, 1e-9));
    assert!(approx_eq(clamped.x + clamped.width, 1.0, 1e-9));
    assert!(clamped.y + clamped.height <= 1.0 + 1e-9);
    assert!(clamped.width > 0.0 && clamped.height > 0.0);

    // Entirely outside the active image yields zero-area clamped box.
    let outside = lb.unmap_xyxy(0.0, 0.0, 100.0, 100.0);
    assert!(approx_eq(outside.y, 0.0, 1e-9));
    assert!(approx_eq(outside.height, 0.0, 1e-9));
}

#[test]
fn parse_yolo_raw_1_8_8400_and_post_nms_1_n_6_with_class_aware_nms() {
    let lb = LetterboxParams::compute(640, 640, None, 640, 640);
    let cfg = InferenceConfig::default();

    // 1) Raw [1, 8, 4] (same layout as [1, 8, 8400]):
    // Anchor 0: basketball @ (320, 160, 64, 64) conf 0.90
    // Anchor 1: overlapping basketball @ (322, 162, 64, 64) conf 0.70 -> suppressed by NMS
    // Anchor 2: overlapping rim @ (320, 160, 64, 64) conf 0.85 -> KEPT (different class!)
    // Anchor 3: low-conf person @ (100, 100, 50, 50) conf 0.05 -> filtered
    let n = 4usize;
    let mut raw = vec![0.0_f32; 8 * n];
    // cx
    raw[0] = 320.0;
    raw[1] = 322.0;
    raw[2] = 320.0;
    raw[3] = 100.0;
    // cy
    raw[n] = 160.0;
    raw[n + 1] = 162.0;
    raw[n + 2] = 160.0;
    raw[n + 3] = 100.0;
    // w
    raw[2 * n] = 64.0;
    raw[2 * n + 1] = 64.0;
    raw[2 * n + 2] = 64.0;
    raw[2 * n + 3] = 50.0;
    // h
    raw[3 * n] = 64.0;
    raw[3 * n + 1] = 64.0;
    raw[3 * n + 2] = 64.0;
    raw[3 * n + 3] = 50.0;
    // class 0 (basketball)
    raw[4 * n] = 0.90;
    raw[4 * n + 1] = 0.70;
    // class 1 (rim)
    raw[5 * n + 2] = 0.85;
    // class 2 (person)
    raw[6 * n + 3] = 0.05;

    let dets = parse_yolo_output(
        &raw,
        &[1, 8, n],
        &lb,
        &DEFAULT_GOAL_CLASS_NAMES,
        &cfg,
        None,
        Some(1.0),
    );
    assert_eq!(dets.len(), 2);
    assert_eq!(dets[0].label, "basketball");
    assert_eq!(dets[1].label, "rim");
    assert!(approx_eq(dets[0].bounding_box.center_x(), 0.5, 1e-6));
    assert!(approx_eq(dets[0].bounding_box.center_y(), 0.25, 1e-6));

    // 2) Post-NMS [1, 2, 6] format
    let post: Vec<f32> = vec![
        288.0, 128.0, 352.0, 192.0, 0.92, 0.0, // basketball
        256.0, 128.0, 384.0, 256.0, 0.88, 3.0, // hoop
    ];
    let dets2 = parse_yolo_output(
        &post,
        &[1, 2, 6],
        &lb,
        &DEFAULT_GOAL_CLASS_NAMES,
        &cfg,
        None,
        Some(2.0),
    );
    assert_eq!(dets2.len(), 2);
    assert_eq!(dets2[0].label, "basketball");
    assert_eq!(dets2[1].label, "hoop");

    // Verify direct NMS helper
    let mut dup = vec![
        DetectedObject::new("basketball", 0.9, BoundingBox::new(0.4, 0.4, 0.1, 0.1), None),
        DetectedObject::new("basketball", 0.6, BoundingBox::new(0.41, 0.41, 0.1, 0.1), None),
    ];
    let kept = apply_class_aware_nms(&mut dup, 0.45, 100);
    assert_eq!(kept.len(), 1);
}

struct MockFrameSource {
    meta: VideoMetadata,
    frames: Vec<VideoFrame>,
    cursor: usize,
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
}

impl ObjectDetector for MockDetector {
    fn detect(
        &mut self,
        frame: &RgbFrameView<'_>,
        _roi: Option<Rect>,
        _label_filter: Option<&BTreeSet<String>>,
    ) -> Result<Vec<DetectedObject>, VideoAnalysisError> {
        let best = self
            .script
            .iter()
            .find(|(t, _)| (t - frame.timestamp).abs() < 0.015)
            .map(|(_, objs)| objs.clone())
            .unwrap_or_default();
        Ok(best)
    }

    fn active_ep(&self) -> ExecutionProviderKind {
        ExecutionProviderKind::Cpu
    }
}

#[test]
fn pipeline_runs_with_manual_rim_mark_and_supports_cancellation() {
    let meta = VideoMetadata {
        width: 1280,
        height: 720,
        fps: 30.0,
        duration: 1.0,
    };
    let frames: Vec<VideoFrame> = (0..15)
        .map(|i| VideoFrame {
            width: 8,
            height: 8,
            data: vec![0u8; 8 * 8 * 3],
            timestamp: i as f64 / 30.0,
        })
        .collect();

    let mut source = MockFrameSource {
        meta: meta.clone(),
        frames: frames.clone(),
        cursor: 0,
    };

    let make_ball = |x: f64, y: f64| {
        DetectedObject::new(
            "basketball",
            0.95,
            BoundingBox::new(x - 0.05, y - 0.05, 0.10, 0.10),
            None,
        )
    };
    let mut detector = MockDetector {
        script: vec![
            (0.0, vec![make_ball(0.50, 0.125)]),
            (1.0 / 30.0, vec![make_ball(0.50, 0.17)]),
            (2.0 / 30.0, vec![make_ball(0.50, 0.20)]),
        ],
    };

    let opts = PipelineOptions {
        config: VideoAnalysisConfig {
            sensitivity: DetectionSensitivity::Balanced,
            event_cooldown: 0.0,
            ..VideoAnalysisConfig::default()
        },
        manual_rim_mark: Some(RimMarkBox::new(Rect::new(0.40, 0.10, 0.20, 0.05))),
        cancel_token: None,
    };

    let mut saw_progress = false;
    let out = GoalAnalysisPipeline::run(
        &mut source,
        &mut detector,
        opts,
        |_| saw_progress = true,
        |_| {},
    )
    .expect("pipeline run");

    assert!(saw_progress);
    let made = out
        .result
        .events
        .iter()
        .filter(|e| {
            matches!(
                e,
                AnalysisEvent::EventDetected {
                    verdict: GoalVerdict::Made,
                    ..
                }
            )
        })
        .count();
    assert_eq!(made, 1);

    // Cancellation token aborts immediately
    let token = CancellationToken::new();
    token.cancel();
    let mut source2 = MockFrameSource {
        meta,
        frames,
        cursor: 0,
    };
    let err = GoalAnalysisPipeline::run(
        &mut source2,
        &mut detector,
        PipelineOptions {
            cancel_token: Some(token),
            ..PipelineOptions::default()
        },
        |_| {},
        |_| {},
    )
    .expect_err("cancelled");
    assert_eq!(err, VideoAnalysisError::Cancelled);
}
