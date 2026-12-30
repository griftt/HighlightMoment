use std::collections::BTreeMap;
use std::time::Instant;

use serde::{Deserialize, Serialize};

use crate::geometry::{Point, Rect};
use crate::inference::{ExecutionProviderKind, ObjectDetector, OnnxDetectorOptions, OnnxGoalDetector};
use crate::models::{InferenceConfig, VideoAnalysisError};
use crate::pipeline::{FrameSource, VideoFrame};
use crate::shooter_grouping::algorithms::{
    BallSample, BallTrajectoryModel, BodyProfile, ClusterInput, EnhancedReIDExtractor,
    JerseyColorSample, PerspectiveHeightModel, PerspectiveHeightSample, PoseDetection,
    ShooterClusterer, ShooterEvent, ShooterFinder, ShooterPoseScorer, ShootingMotionAnalyzer,
    SimpleIoUTracker, TrackedPerson, TrackedPoseSample,
};
use crate::shooter_grouping::mask::{
    crop_rgb, extract_upper_jersey_color_fallback, sample_average_color, RgbImage,
};
use crate::shooter_grouping::onnx_models::{
    OnnxDinov2Extractor, OnnxOsnetExtractor, OnnxPersonSegmenter, OnnxPoseEstimator,
    ShooterModelPaths,
};
use crate::shooter_grouping::{
    ClipGroupingInput, LocalShooterStrategy, ShooterGroupingConfig, ShooterGroupingItemResult,
    ShooterGroupingResult,
};

/// Opens a streaming RGB24 frame decoder for a single short goal clip.
/// `max_short_side = Some(720)` caps at 720p for fast detection; `None` decodes at native resolution for sharp ReID crops.
pub trait ClipFrameDecoder {
    fn open_stream(
        &self,
        input: &ClipGroupingInput,
        start_time: Option<f64>,
        end_time: Option<f64>,
        max_short_side: Option<usize>,
    ) -> Result<Box<dyn FrameSource>, VideoAnalysisError>;
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StageTiming {
    pub stage: String,
    pub ep: String,
    pub seconds: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SerialGroupingStats {
    pub elapsed_seconds: f64,
    pub stage_timings: Vec<StageTiming>,
}

struct FrameDetectionRecord {
    timestamp: f64,
    best_ball: Option<Rect>,
    rims: Vec<Rect>,
    persons: Vec<TrackedPerson>,
    ball_rising: bool,
    ball_approaching_rim: bool,
}

struct ClipStage0 {
    input: ClipGroupingInput,
    records: Vec<FrameDetectionRecord>,
    t_goal: f64,
    rim_anchor: Option<Point>,
    trajectory: Option<BallTrajectoryModel>,
}

struct PreparedCrop {
    person_crop: RgbImage,
    inset_crop: RgbImage,
    lower_crop: Option<RgbImage>,
    head_crop: Option<RgbImage>,
    /// Final RGB crop fed to OSNet / DINOv2 (after Stage 2 segmentation when applicable).
    reid_crop: Option<RgbImage>,
    /// Multi-part crops for `TeamUniform`: `(crop, weight)`.
    team_parts: Vec<(RgbImage, f32)>,
    osnet_vec: Option<Vec<f32>>,
    team_osnet_parts: Vec<(Vec<f32>, f32)>,
}

struct ClipDraft {
    clip_id: String,
    needs_review: bool,
    shot_timestamp: Option<f64>,
    best_overlap: f64,
    standing_boxes: Vec<Rect>,
    skeleton_ratios: Vec<f64>,
    jersey_colors: Vec<JerseyColorSample>,
    crops: Vec<PreparedCrop>,
    final_embedding: Option<Vec<f32>>,
}

/// Strict serial-stage shooter grouping pipeline:
/// Stage 0 (`yolo26s`) -> drop -> Stage 1 (`yolo11n-pose`) -> drop ->
/// Stage 2 (`yolo11n-seg`, when mask strategy) -> drop ->
/// Stage 3 (`osnet` + flip TTA) -> drop -> Stage 4 (`dinov2`) -> drop ->
/// Stage 5 (pure CPU `PerspectiveHeightModel` + `BodyProfile` + `ShooterClusterer`).
pub struct SerialShooterGroupingPipeline;

impl SerialShooterGroupingPipeline {
    pub fn run<D: ClipFrameDecoder>(
        inputs: &[ClipGroupingInput],
        models: &ShooterModelPaths,
        config: &ShooterGroupingConfig,
        decoder: &D,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<(ShooterGroupingResult, SerialGroupingStats), VideoAnalysisError> {
        let (res, stats, _) = Self::run_with_features(
            inputs,
            models,
            config,
            decoder,
            preferred_ep,
            intra_threads,
        )?;
        Ok((res, stats))
    }

    pub fn run_with_features<D: ClipFrameDecoder>(
        inputs: &[ClipGroupingInput],
        models: &ShooterModelPaths,
        config: &ShooterGroupingConfig,
        decoder: &D,
        preferred_ep: ExecutionProviderKind,
        intra_threads: usize,
    ) -> Result<(ShooterGroupingResult, SerialGroupingStats, Vec<ClusterInput>), VideoAnalysisError> {
        let total_start = Instant::now();
        let mut stage_timings = Vec::new();

        if inputs.is_empty() {
            return Ok((
                ShooterGroupingResult {
                    items: Vec::new(),
                    group_count: 0,
                },
                SerialGroupingStats {
                    elapsed_seconds: 0.0,
                    stage_timings,
                },
                Vec::new(),
            ));
        }

        // =====================================================================
        // Stage 0: Detection + SimpleIoUTracker (`yolo26s_4cls_v2`) -> DROP
        // =====================================================================
        let mut stage0_clips = Vec::with_capacity(inputs.len());
        let mut all_scene_height_samples = Vec::new();
        {
            let t0 = Instant::now();
            let det_opts = OnnxDetectorOptions {
                inference_config: InferenceConfig {
                    confidence_threshold: config.detection_confidence,
                    nms_threshold: 0.45,
                    max_detections: 60,
                    ..InferenceConfig::default()
                },
                preferred_ep,
                intra_threads,
                ..OnnxDetectorOptions::default()
            };
            let mut detector = OnnxGoalDetector::from_file(&models.detector, det_opts)?;
            let ep_name = detector.active_ep().as_str().to_string();

            for input in inputs {
                let stride = config.frame_stride.max(1);
                let mut stream = decoder.open_stream(input, None, None, Some(720))?;
                let mut tracker = SimpleIoUTracker::new(0.22, 8);
                let mut records = Vec::new();
                let mut frame_idx = 0usize;

                while let Some(frame) = stream.next_frame()? {
                    let take = frame_idx.is_multiple_of(stride);
                    frame_idx += 1;
                    if !take {
                        continue;
                    }
                    let view = frame.as_view();
                    let dets = detector.detect(&view, None, None)?;
                    let mut best_ball: Option<(f32, Rect)> = None;
                    let mut rims = Vec::new();
                    let mut raw_persons = Vec::new();

                    for det in dets {
                        let lbl = det.label.to_lowercase();
                        let rect = det.bounding_box.rect();
                        if lbl.contains("ball") {
                            if best_ball.is_none_or(|(c, _)| det.confidence > c) {
                                best_ball = Some((det.confidence, rect));
                            }
                        } else if lbl.contains("rim") || lbl.contains("hoop") {
                            rims.push(rect);
                        } else if lbl.contains("person")
                            && rect.height >= 0.07
                            && rect.width >= 0.012
                        {
                            raw_persons.push((det.confidence, rect));
                        }
                    }

                    let persons = tracker.update(&raw_persons);
                    records.push(FrameDetectionRecord {
                        timestamp: frame.timestamp,
                        best_ball: best_ball.map(|(_, r)| r),
                        rims,
                        persons,
                        ball_rising: false,
                        ball_approaching_rim: false,
                    });
                }

                let scene_samples = collect_scene_height_samples(&records);
                all_scene_height_samples.extend_from_slice(&scene_samples);

                let t_goal = input
                    .goal_timestamp_in_clip
                    .unwrap_or_else(|| estimate_goal_timestamp(&records));
                let rim_anchor = input.rim_anchor.or_else(|| estimate_rim_anchor(&records));

                // Mark ball rising & approaching rim
                for i in 0..records.len() {
                    let Some(ball_box) = records[i].best_ball else {
                        continue;
                    };
                    let by = ball_box.mid_y();
                    let upper = (i + 4).min(records.len());
                    for j in (i + 1)..upper {
                        if let Some(next_ball) = records[j].best_ball {
                            if next_ball.mid_y() < by - 0.015 {
                                records[i].ball_rising = true;
                            }
                            if let Some(rim) = rim_anchor {
                                let cur_d = (ball_box.mid_x() - rim.x).hypot(by - rim.y);
                                let next_d =
                                    (next_ball.mid_x() - rim.x).hypot(next_ball.mid_y() - rim.y);
                                if next_d < cur_d - 0.01 {
                                    records[i].ball_approaching_rim = true;
                                }
                            }
                            break;
                        }
                    }
                }

                let ball_samples: Vec<BallSample> = records
                    .iter()
                    .filter_map(|r| {
                        r.best_ball.map(|b| BallSample {
                            timestamp: r.timestamp,
                            position: b.center(),
                        })
                    })
                    .collect();
                let trajectory = BallTrajectoryModel::fit(&ball_samples, t_goal, rim_anchor, 0.045, 4);

                stage0_clips.push(ClipStage0 {
                    input: input.clone(),
                    records,
                    t_goal,
                    rim_anchor,
                    trajectory,
                });
            }

            stage_timings.push(StageTiming {
                stage: "stage0_detector".to_string(),
                ep: ep_name,
                seconds: t0.elapsed().as_secs_f64(),
            });
            // `detector` dropped here before Stage 1 loads!
        }

        // =====================================================================
        // Stage 1: Pose (`yolo11n-pose`) + ShooterFinder + Clean Crop Extraction -> DROP
        // =====================================================================
        let mut drafts: Vec<ClipDraft> = Vec::with_capacity(stage0_clips.len());
        {
            let t1 = Instant::now();
            let mut pose_est = OnnxPoseEstimator::from_file(&models.pose, preferred_ep, intra_threads)?;
            let ep_name = pose_est.active_ep().as_str().to_string();

            for clip in &stage0_clips {
                if clip.records.is_empty() {
                    drafts.push(empty_draft(&clip.input.clip_id));
                    continue;
                }

                let win_start = (clip.t_goal - 2.6).max(0.3);
                let win_end = (clip.t_goal - 0.15).max(0.6);

                let candidate_indices: Vec<usize> = clip
                    .records
                    .iter()
                    .enumerate()
                    .filter(|(_, rec)| {
                        rec.timestamp >= win_start
                            && rec.timestamp <= win_end
                            && !rec.persons.is_empty()
                            && (rec.best_ball.is_some()
                                || clip
                                    .trajectory
                                    .as_ref()
                                    .is_some_and(|t| t.is_in_launch_backtrack_window(rec.timestamp)))
                    })
                    .map(|(idx, _)| idx)
                    .rev()
                    .collect();

                if candidate_indices.is_empty() {
                    drafts.push(empty_draft(&clip.input.clip_id));
                    continue;
                }

                // Decode only the [win_start, win_end] candidate window at 720p for reverse Pose scan.
                let stride = config.frame_stride.max(1);
                let mut pose_stream = decoder.open_stream(
                    &clip.input,
                    Some((win_start - 0.08).max(0.0)),
                    Some(win_end + 0.08),
                    Some(720),
                )?;
                let mut frames = Vec::new();
                let mut f_idx = 0usize;
                while let Some(frame) = pose_stream.next_frame()? {
                    if f_idx.is_multiple_of(stride) {
                        frames.push(frame);
                    }
                    f_idx += 1;
                }
                drop(pose_stream);
                if frames.is_empty() {
                    drafts.push(empty_draft(&clip.input.clip_id));
                    continue;
                }

                struct RawCandidateEvent {
                    timestamp: f64,
                    score: f64,
                    track_id: usize,
                    raised: bool,
                    ball_rising: bool,
                    ball_approaching_rim: bool,
                    pre_possession_frames: usize,
                    ball_center: Point,
                    wrist_point: Point,
                    person_height: f64,
                }

                let mut raw_events: Vec<RawCandidateEvent> = Vec::new();
                let mut first_release_time: Option<f64> = None;
                let mut skeleton_ratios_by_track: BTreeMap<usize, Vec<f64>> = BTreeMap::new();
                let mut poses_by_track: BTreeMap<usize, Vec<TrackedPoseSample>> = BTreeMap::new();

                for rec_idx in candidate_indices {
                    let rec = &clip.records[rec_idx];
                    let (ball_center, eff_rising, eff_approaching) = if let Some(b) = rec.best_ball {
                        (b.center(), rec.ball_rising, rec.ball_approaching_rim)
                    } else if let Some(traj) = clip.trajectory.as_ref() {
                        if !traj.is_in_launch_backtrack_window(rec.timestamp) {
                            continue;
                        }
                        let pred = traj.predict(rec.timestamp);
                        if !(0.0..=1.0).contains(&pred.x) || !(0.14..=0.98).contains(&pred.y) {
                            continue;
                        }
                        let tau = rec.timestamp - traj.reference_time;
                        let dydt = 2.0 * traj.half_g * tau + traj.vy;
                        (pred, dydt < -0.05, true)
                    } else {
                        continue;
                    };

                    if ball_center.y < 0.14 {
                        continue;
                    }
                    let Some(frame) = nearest_frame(&frames, rec.timestamp) else {
                        continue;
                    };

                    let mut poses =
                        pose_est.detect(&frame.data, frame.width, frame.height, 0.20, 0.45)?;
                    let mut matches = ShooterPoseScorer::score_frame(
                        ball_center,
                        &rec.persons,
                        &poses,
                        eff_rising,
                    );
                    if matches.is_empty() {
                        let roi_poses =
                            pose_est.detect_roi(&frame.data, frame.width, frame.height, ball_center)?;
                        if !roi_poses.is_empty() {
                            poses.extend(roi_poses);
                            matches = ShooterPoseScorer::score_frame(
                                ball_center,
                                &rec.persons,
                                &poses,
                                eff_rising,
                            );
                        }
                    }

                    for person in &rec.persons {
                        if let Some(matched_pose) = best_matching_pose(person.box_rect, &poses) {
                            poses_by_track
                                .entry(person.track_id)
                                .or_default()
                                .push(TrackedPoseSample {
                                    timestamp: rec.timestamp,
                                    box_rect: person.box_rect,
                                    pose: matched_pose.clone(),
                                });
                            if let Some(ratio) =
                                BodyProfile::extract_skeleton_build_ratio(matched_pose)
                            {
                                skeleton_ratios_by_track
                                    .entry(person.track_id)
                                    .or_default()
                                    .push(ratio);
                            }
                        }
                    }

                    let Some(top) = matches.first() else {
                        continue;
                    };
                    let is_after_launch = clip
                        .trajectory
                        .as_ref()
                        .is_some_and(|t| t.is_after_launch_phase(rec.timestamp));

                    for cand in matches.iter().take(2) {
                        if top.score - cand.score > 0.45 {
                            continue;
                        }
                        let pre_poss = count_pre_possession_frames(
                            &clip.records,
                            rec_idx,
                            cand.track_id,
                            0.45,
                        );
                        raw_events.push(RawCandidateEvent {
                            timestamp: rec.timestamp,
                            score: cand.score,
                            track_id: cand.track_id,
                            raised: cand.raised,
                            ball_rising: eff_rising,
                            ball_approaching_rim: eff_approaching,
                            pre_possession_frames: pre_poss,
                            ball_center,
                            wrist_point: cand.wrist_point,
                            person_height: cand.box_rect.height,
                        });
                        if cand.raised
                            && eff_rising
                            && eff_approaching
                            && !is_after_launch
                            && first_release_time.is_none()
                        {
                            first_release_time = Some(rec.timestamp);
                        }
                    }

                    if let Some(frt) = first_release_time {
                        if frt - rec.timestamp > 0.85 {
                            break;
                        }
                    }
                }

                // Baseline foot Y per track
                let mut foot_ys_by_track: BTreeMap<usize, Vec<f64>> = BTreeMap::new();
                for rec in &clip.records {
                    for p in &rec.persons {
                        foot_ys_by_track
                            .entry(p.track_id)
                            .or_default()
                            .push(p.box_rect.max_y());
                    }
                }
                let mut baseline_foot_y_by_track: BTreeMap<usize, f64> = BTreeMap::new();
                for (tid, mut ys) in foot_ys_by_track {
                    if ys.len() >= 3 {
                        ys.sort_by(f64::total_cmp);
                        let idx = ((ys.len() - 1) as f64 * 0.80) as usize;
                        baseline_foot_y_by_track.insert(tid, ys[idx.min(ys.len() - 1)]);
                    }
                }

                let shot_events: Vec<ShooterEvent> = raw_events
                    .iter()
                    .map(|ev| {
                        let track_poses = poses_by_track
                            .get(&ev.track_id)
                            .map(Vec::as_slice)
                            .unwrap_or(&[]);
                        let motion = ShootingMotionAnalyzer::evaluate(
                            ev.timestamp,
                            Some(ev.ball_center),
                            track_poses,
                            clip.rim_anchor,
                            baseline_foot_y_by_track.get(&ev.track_id).copied(),
                        );
                        let traj_bonus = clip
                            .trajectory
                            .as_ref()
                            .map(|t| {
                                t.launch_alignment_bonus(
                                    ev.timestamp,
                                    ev.wrist_point,
                                    ev.person_height,
                                )
                            })
                            .unwrap_or(0.0);
                        let is_after_launch = clip
                            .trajectory
                            .as_ref()
                            .is_some_and(|t| t.is_after_launch_phase(ev.timestamp));
                        ShooterEvent {
                            timestamp: ev.timestamp,
                            score: ev.score,
                            track_id: ev.track_id,
                            raised: ev.raised,
                            ball_rising: ev.ball_rising,
                            ball_approaching_rim: ev.ball_approaching_rim,
                            pre_possession_frames: ev.pre_possession_frames,
                            shooting_action_score: motion.total(),
                            trajectory_bonus: traj_bonus,
                            is_after_trajectory_launch: is_after_launch,
                            shooting_action_probability: None,
                        }
                    })
                    .collect();

                let Some(selection) =
                    ShooterFinder::select_shooter(&shot_events, clip.t_goal, 0.45, 0.6)
                else {
                    drafts.push(empty_draft(&clip.input.clip_id));
                    continue;
                };

                let shooter_tid = selection.track_id;
                let t_shot = selection.shot_timestamp;

                // Clean frame selection around t_shot ± 2.2s
                let shot_ref_box = clip
                    .records
                    .iter()
                    .min_by(|a, b| {
                        (a.timestamp - t_shot)
                            .abs()
                            .total_cmp(&(b.timestamp - t_shot).abs())
                    })
                    .and_then(|r| r.persons.iter().find(|p| p.track_id == shooter_tid))
                    .map(|p| p.box_rect);

                struct CleanCandidate {
                    clean_score: f64,
                    overlap: f64,
                    timestamp: f64,
                    box_rect: Rect,
                }

                let mut clean_candidates = Vec::new();
                for rec in &clip.records {
                    if (rec.timestamp - t_shot).abs() > 2.2 {
                        continue;
                    }
                    let Some(shooter) = rec.persons.iter().find(|p| p.track_id == shooter_tid)
                    else {
                        continue;
                    };
                    let max_overlap = rec
                        .persons
                        .iter()
                        .filter(|p| p.track_id != shooter_tid)
                        .map(|p| SimpleIoUTracker::overlap_ratio(shooter.box_rect, p.box_rect))
                        .max_by(f64::total_cmp)
                        .unwrap_or(0.0);
                    let is_near_edge = shooter.box_rect.min_x() < 0.01
                        || shooter.box_rect.max_x() > 0.99
                        || shooter.box_rect.min_y() < 0.01
                        || shooter.box_rect.max_y() > 0.99;
                    let edge_penalty = if is_near_edge { 0.15 } else { 0.0 };
                    let time_penalty = (rec.timestamp - t_shot).abs() * 0.08;
                    let ph_ratio = shooter.box_rect.height.min(0.5);

                    let mut size_jump_penalty = 0.0;
                    if let Some(ref_box) = shot_ref_box {
                        if ref_box.height > 0.04 {
                            let foot_delta = (shooter.box_rect.max_y() - ref_box.max_y()).abs();
                            let h_diff =
                                (shooter.box_rect.height - ref_box.height).abs() / ref_box.height;
                            if foot_delta < 0.08 && h_diff > 0.25 {
                                size_jump_penalty = 0.80;
                            }
                        }
                    }

                    let clean_score = max_overlap * 2.5
                        + edge_penalty
                        + time_penalty
                        + size_jump_penalty
                        - 0.3 * f64::from(shooter.confidence)
                        - 0.4 * ph_ratio;
                    clean_candidates.push(CleanCandidate {
                        clean_score,
                        overlap: max_overlap,
                        timestamp: rec.timestamp,
                        box_rect: shooter.box_rect,
                    });
                }
                clean_candidates.sort_by(|a, b| a.clean_score.total_cmp(&b.clean_score));

                let max_clean = if config.local_strategy == LocalShooterStrategy::ClipMaskTracking {
                    8
                } else {
                    5
                };
                let mut picked: Vec<CleanCandidate> = Vec::new();
                for cand in clean_candidates {
                    if picked
                        .iter()
                        .all(|p| (p.timestamp - cand.timestamp).abs() >= 0.22)
                    {
                        picked.push(cand);
                    }
                    if picked.len() >= max_clean {
                        break;
                    }
                }

                let best_overlap = picked.first().map(|p| p.overlap).unwrap_or(1.0);
                let shot_moment_overlap = clip
                    .records
                    .iter()
                    .filter(|r| (r.timestamp - t_shot).abs() <= 0.25)
                    .filter_map(|r| {
                        let shooter = r.persons.iter().find(|p| p.track_id == shooter_tid)?;
                        r.persons
                            .iter()
                            .filter(|p| p.track_id != shooter_tid)
                            .map(|p| SimpleIoUTracker::overlap_ratio(shooter.box_rect, p.box_rect))
                            .max_by(f64::total_cmp)
                    })
                    .max_by(f64::total_cmp)
                    .unwrap_or(best_overlap);

                let needs_review = !selection.raised
                    || best_overlap > config.overlap_review_threshold
                    || shot_moment_overlap > config.overlap_review_threshold.max(0.22);

                let mut standing_boxes = Vec::new();
                let mut skeleton_ratios = skeleton_ratios_by_track
                    .remove(&shooter_tid)
                    .unwrap_or_default();
                let track_pose_samples = poses_by_track
                    .remove(&shooter_tid)
                    .unwrap_or_default();
                let mut jersey_colors = Vec::new();
                let mut crops = Vec::new();

                // Free 720p Pose window frames before streaming native-resolution frames for crisp ReID crops.
                drop(frames);

                let mut picked_frames: Vec<Option<VideoFrame>> = vec![None; picked.len()];
                if !picked.is_empty() {
                    let min_t = picked
                        .iter()
                        .map(|p| p.timestamp)
                        .min_by(f64::total_cmp)
                        .unwrap_or(0.0);
                    let max_t = picked
                        .iter()
                        .map(|p| p.timestamp)
                        .max_by(f64::total_cmp)
                        .unwrap_or(0.0);
                    let mut best_dt = vec![f64::INFINITY; picked.len()];
                    let mut native_stream = decoder.open_stream(
                        &clip.input,
                        Some((min_t - 0.08).max(0.0)),
                        Some(max_t + 0.08),
                        None,
                    )?;
                    while let Some(frame) = native_stream.next_frame()? {
                        for (i, item) in picked.iter().enumerate() {
                            let dt = (frame.timestamp - item.timestamp).abs();
                            if dt < best_dt[i] && dt <= 0.12 {
                                best_dt[i] = dt;
                                picked_frames[i] = Some(frame.clone());
                            }
                        }
                    }
                }

                for (idx, item) in picked.iter().enumerate() {
                    if item.overlap <= 0.20 {
                        standing_boxes.push(item.box_rect);
                    }
                    let Some(frame) = picked_frames[idx].as_ref() else {
                        continue;
                    };
                    let Some(person_crop) =
                        crop_rgb(&frame.data, frame.width, frame.height, item.box_rect)
                    else {
                        continue;
                    };
                    let inset_rect = item
                        .box_rect
                        .inset_by(item.box_rect.width * 0.10, item.box_rect.height * 0.03);
                    let inset_crop =
                        crop_rgb(&frame.data, frame.width, frame.height, inset_rect)
                            .unwrap_or_else(|| person_crop.clone());

                    let mut matched_pose = track_pose_samples
                        .iter()
                        .min_by(|a, b| {
                            (a.timestamp - item.timestamp)
                                .abs()
                                .total_cmp(&(b.timestamp - item.timestamp).abs())
                        })
                        .filter(|s| (s.timestamp - item.timestamp).abs() <= 0.08)
                        .map(|s| s.pose.clone());

                    if idx == 0 && (matched_pose.is_none() || skeleton_ratios.is_empty()) {
                        let clean_poses =
                            pose_est.detect(&frame.data, frame.width, frame.height, 0.20, 0.45)?;
                        if let Some(pose) = best_matching_pose(item.box_rect, &clean_poses) {
                            if skeleton_ratios.is_empty() {
                                if let Some(ratio) = BodyProfile::extract_skeleton_build_ratio(pose) {
                                    skeleton_ratios.push(ratio);
                                }
                            }
                            matched_pose = Some(pose.clone());
                        }
                    }

                    if item.overlap <= 0.25 {
                        let jersey = matched_pose
                            .as_ref()
                            .and_then(|pose| BodyProfile::extract_torso_rect(pose, item.box_rect))
                            .and_then(|torso_rect| {
                                crop_rgb(&frame.data, frame.width, frame.height, torso_rect)
                            })
                            .and_then(|torso_img| sample_average_color(&torso_img))
                            .or_else(|| extract_upper_jersey_color_fallback(&person_crop));
                        if let Some(j) = jersey {
                            jersey_colors.push(j);
                        }
                    }

                    let (lower_crop, head_crop) =
                        if config.local_strategy == LocalShooterStrategy::TeamUniform {
                            let lower_rect = Rect::new(
                                item.box_rect.min_x() + item.box_rect.width * 0.05,
                                item.box_rect.min_y() + item.box_rect.height * 0.58,
                                item.box_rect.width * 0.90,
                                item.box_rect.height * 0.42,
                            );
                            let head_rect = Rect::new(
                                item.box_rect.min_x() + item.box_rect.width * 0.10,
                                item.box_rect.min_y(),
                                item.box_rect.width * 0.80,
                                item.box_rect.height * 0.30,
                            );
                            (
                                crop_rgb(&frame.data, frame.width, frame.height, lower_rect),
                                crop_rgb(&frame.data, frame.width, frame.height, head_rect),
                            )
                        } else {
                            (None, None)
                        };

                    crops.push(PreparedCrop {
                        person_crop,
                        inset_crop,
                        lower_crop,
                        head_crop,
                        reid_crop: None,
                        team_parts: Vec::new(),
                        osnet_vec: None,
                        team_osnet_parts: Vec::new(),
                    });
                }

                drafts.push(ClipDraft {
                    clip_id: clip.input.clip_id.clone(),
                    needs_review,
                    shot_timestamp: Some(t_shot),
                    best_overlap,
                    standing_boxes,
                    skeleton_ratios,
                    jersey_colors,
                    crops,
                    final_embedding: None,
                });
            }

            stage_timings.push(StageTiming {
                stage: "stage1_pose".to_string(),
                ep: ep_name,
                seconds: t1.elapsed().as_secs_f64(),
            });
            // `pose_est` dropped here!
        }

        // Release Stage 0 records now that crops and scene height samples are extracted.
        drop(stage0_clips);

        // =====================================================================
        // Stage 2: Person Instance Segmentation (`yolo11n-seg-384`) -> DROP
        // =====================================================================
        match config.local_strategy {
            LocalShooterStrategy::MaskDebackground | LocalShooterStrategy::ClipMaskTracking => {
                let t2 = Instant::now();
                let mut segmenter =
                    OnnxPersonSegmenter::from_file(&models.seg, preferred_ep, intra_threads)?;
                let ep_name = segmenter.active_ep().as_str().to_string();

                for draft in &mut drafts {
                    let mut valid_count = 0usize;
                    for crop in &mut draft.crops {
                        if valid_count >= 5 {
                            break;
                        }
                        match segmenter.apply_center_mask(&crop.person_crop)? {
                            Some((masked, quality)) => {
                                if config.local_strategy == LocalShooterStrategy::ClipMaskTracking
                                    && (quality.coverage < 0.08 || quality.center_offset > 0.34)
                                {
                                    continue;
                                }
                                crop.reid_crop = Some(masked);
                                valid_count += 1;
                            }
                            None => {
                                let fallback = if config.local_strategy
                                    == LocalShooterStrategy::MaskDebackground
                                {
                                    crop.inset_crop.clone()
                                } else {
                                    crop.person_crop.clone()
                                };
                                crop.reid_crop = Some(fallback);
                                valid_count += 1;
                            }
                        }
                    }
                    // Fallback if all crops were filtered in ClipMaskTracking
                    if valid_count == 0 {
                        if let Some(first) = draft.crops.first_mut() {
                            first.reid_crop = Some(first.person_crop.clone());
                        }
                    }
                }

                stage_timings.push(StageTiming {
                    stage: "stage2_seg".to_string(),
                    ep: ep_name,
                    seconds: t2.elapsed().as_secs_f64(),
                });
                // `segmenter` dropped here!
            }
            LocalShooterStrategy::Standard => {
                for draft in &mut drafts {
                    for crop in draft.crops.iter_mut().take(5) {
                        crop.reid_crop = Some(crop.inset_crop.clone());
                    }
                }
            }
            LocalShooterStrategy::TeamUniform => {
                for draft in &mut drafts {
                    for crop in draft.crops.iter_mut().take(5) {
                        if let Some(lower) = crop.lower_crop.take() {
                            crop.team_parts.push((lower, 0.55));
                        }
                        if let Some(head) = crop.head_crop.take() {
                            crop.team_parts.push((head, 0.25));
                        }
                        crop.team_parts.push((crop.person_crop.clone(), 0.20));
                    }
                }
            }
        }

        // =====================================================================
        // Stage 3: OSNet ReID (`osnet_x1_0_msmt17`, horizontal flip TTA) -> DROP
        // =====================================================================
        {
            let t3 = Instant::now();
            let mut osnet =
                OnnxOsnetExtractor::from_file(&models.osnet, preferred_ep, intra_threads)?;
            let ep_name = osnet.active_ep().as_str().to_string();

            for draft in &mut drafts {
                for crop in &mut draft.crops {
                    if config.local_strategy == LocalShooterStrategy::TeamUniform {
                        for (part_img, weight) in &crop.team_parts {
                            if let Ok(vec) = osnet.extract_tta(part_img) {
                                crop.team_osnet_parts.push((vec, *weight));
                            }
                        }
                    } else if let Some(ref img) = crop.reid_crop {
                        if let Ok(vec) = osnet.extract_tta(img) {
                            crop.osnet_vec = Some(vec);
                        }
                    }
                }
            }

            stage_timings.push(StageTiming {
                stage: "stage3_osnet".to_string(),
                ep: ep_name,
                seconds: t3.elapsed().as_secs_f64(),
            });
            // `osnet` dropped here!
        }

        // =====================================================================
        // Stage 4: DINOv2 Foundation ReID (`dinov2_vits14`) + Fusion -> DROP
        // =====================================================================
        {
            let t4 = Instant::now();
            let mut dinov2 = if let Some(ref dino_path) = models.dinov2 {
                Some(OnnxDinov2Extractor::from_file(
                    dino_path,
                    preferred_ep,
                    intra_threads,
                )?)
            } else {
                None
            };
            let ep_name = dinov2
                .as_ref()
                .map(|d| d.active_ep().as_str().to_string())
                .unwrap_or_else(|| "none".to_string());

            for draft in &mut drafts {
                let mut frame_vectors: Vec<Vec<f32>> = Vec::new();
                for crop in &mut draft.crops {
                    if config.local_strategy == LocalShooterStrategy::TeamUniform {
                        if crop.team_parts.is_empty() {
                            continue;
                        }
                        let mut fused_parts: Vec<(Vec<f32>, f32)> = Vec::new();
                        for (idx, (part_img, weight)) in crop.team_parts.iter().enumerate() {
                            let o_vec = crop.team_osnet_parts.get(idx).map(|(v, _)| v.as_slice());
                            let d_vec = dinov2
                                .as_mut()
                                .and_then(|d| d.extract(part_img).ok());
                            if let Some(fused) =
                                EnhancedReIDExtractor::fuse(o_vec, d_vec.as_deref(), 0.35)
                            {
                                fused_parts.push((fused, *weight));
                            }
                        }
                        let refs: Vec<(&[f32], f32)> = fused_parts
                            .iter()
                            .map(|(v, w)| (v.as_slice(), *w))
                            .collect();
                        if let Some(combined) = ShooterClusterer::weighted_combine(&refs) {
                            frame_vectors.push(combined);
                        }
                    } else if let Some(ref img) = crop.reid_crop {
                        let d_vec = dinov2.as_mut().and_then(|d| d.extract(img).ok());
                        if let Some(fused) = EnhancedReIDExtractor::fuse(
                            crop.osnet_vec.as_deref(),
                            d_vec.as_deref(),
                            0.60,
                        ) {
                            frame_vectors.push(fused);
                        }
                    }
                    // Free image memory immediately after DINOv2 extraction
                    crop.reid_crop = None;
                    crop.team_parts.clear();
                }

                if !frame_vectors.is_empty() {
                    draft.final_embedding =
                        Some(ShooterClusterer::average_and_normalize(&frame_vectors));
                }
            }

            stage_timings.push(StageTiming {
                stage: "stage4_dinov2".to_string(),
                ep: ep_name,
                seconds: t4.elapsed().as_secs_f64(),
            });
            // `dinov2` dropped here!
        }

        // =====================================================================
        // Stage 5: Pure CPU Perspective Height + BodyProfile + Clustering
        // =====================================================================
        let t5 = Instant::now();
        let height_model = PerspectiveHeightModel::fit(&all_scene_height_samples);

        let valid_items: Vec<ClusterInput> = drafts
            .iter()
            .filter_map(|draft| {
                let vec = draft.final_embedding.as_ref().filter(|v| !v.is_empty())?;
                let profile = BodyProfile::build_from_samples(
                    &draft.standing_boxes,
                    &draft.skeleton_ratios,
                    &draft.jersey_colors,
                    height_model.as_ref(),
                );
                Some(ClusterInput {
                    clip_id: draft.clip_id.clone(),
                    vector: vec.clone(),
                    body_profile: profile,
                })
            })
            .collect();

        let (assignments, group_count) = match config.local_strategy {
            LocalShooterStrategy::TeamUniform => {
                ShooterClusterer::cluster_team_uniform(&valid_items)
            }
            LocalShooterStrategy::Standard
            | LocalShooterStrategy::MaskDebackground
            | LocalShooterStrategy::ClipMaskTracking => ShooterClusterer::cluster(
                &valid_items,
                config.similarity_threshold,
                config.height_tolerance,
                config.height_penalty_weight,
                config.build_tolerance,
                config.build_penalty_weight,
                10,
            ),
        };

        let items: Vec<ShooterGroupingItemResult> = drafts
            .into_iter()
            .map(|draft| {
                let group_id = assignments.get(&draft.clip_id).cloned();
                ShooterGroupingItemResult {
                    clip_id: draft.clip_id,
                    needs_review: draft.needs_review || group_id.is_none(),
                    group_id,
                    shot_timestamp: draft.shot_timestamp,
                    best_overlap: draft.best_overlap,
                }
            })
            .collect();

        stage_timings.push(StageTiming {
            stage: "stage5_cluster".to_string(),
            ep: "cpu".to_string(),
            seconds: t5.elapsed().as_secs_f64(),
        });

        Ok((
            ShooterGroupingResult { items, group_count },
            SerialGroupingStats {
                elapsed_seconds: total_start.elapsed().as_secs_f64(),
                stage_timings,
            },
            valid_items,
        ))
    }
}

fn empty_draft(clip_id: &str) -> ClipDraft {
    ClipDraft {
        clip_id: clip_id.to_string(),
        needs_review: true,
        shot_timestamp: None,
        best_overlap: 1.0,
        standing_boxes: Vec::new(),
        skeleton_ratios: Vec::new(),
        jersey_colors: Vec::new(),
        crops: Vec::new(),
        final_embedding: None,
    }
}

fn nearest_frame(frames: &[VideoFrame], timestamp: f64) -> Option<&VideoFrame> {
    frames.iter().min_by(|a, b| {
        (a.timestamp - timestamp)
            .abs()
            .total_cmp(&(b.timestamp - timestamp).abs())
    })
}

fn best_matching_pose<'a>(box_rect: Rect, poses: &'a [PoseDetection]) -> Option<&'a PoseDetection> {
    let mut best: Option<&'a PoseDetection> = None;
    let mut best_iou = 0.25_f64;
    for pose in poses {
        let iou = SimpleIoUTracker::iou(box_rect, pose.box_rect);
        if iou > best_iou {
            best_iou = iou;
            best = Some(pose);
        }
    }
    best
}

fn count_pre_possession_frames(
    records: &[FrameDetectionRecord],
    before_index: usize,
    track_id: usize,
    lookback_seconds: f64,
) -> usize {
    if before_index == 0 {
        return 0;
    }
    let target_time = records[before_index].timestamp;
    let mut count = 0usize;
    for rec in records[..before_index].iter().rev() {
        if target_time - rec.timestamp > lookback_seconds {
            break;
        }
        if let (Some(ball), Some(person)) = (
            rec.best_ball,
            rec.persons.iter().find(|p| p.track_id == track_id),
        ) {
            let expanded = person.box_rect.inset_by(
                -person.box_rect.width * 0.35,
                -person.box_rect.height * 0.25,
            );
            if expanded.contains_point(ball.center()) {
                count += 1;
            }
        }
    }
    count
}

fn collect_scene_height_samples(records: &[FrameDetectionRecord]) -> Vec<PerspectiveHeightSample> {
    let mut samples = Vec::new();
    for (idx, rec) in records.iter().enumerate() {
        if idx % 3 != 0 {
            continue;
        }
        for person in &rec.persons {
            let b = person.box_rect;
            if !(b.min_x() > 0.02 && b.max_x() < 0.98 && b.min_y() > 0.02 && b.max_y() < 0.98) {
                continue;
            }
            if !(0.08..=0.85).contains(&b.height) {
                continue;
            }
            let ar = b.width / b.height;
            if !(0.18..=0.65).contains(&ar) {
                continue;
            }
            let max_overlap = rec
                .persons
                .iter()
                .filter(|p| p.track_id != person.track_id)
                .map(|p| SimpleIoUTracker::overlap_ratio(b, p.box_rect))
                .max_by(f64::total_cmp)
                .unwrap_or(0.0);
            if max_overlap < 0.12 {
                samples.push(PerspectiveHeightSample {
                    foot_y: b.max_y(),
                    height: b.height,
                });
            }
        }
    }
    samples
}

fn estimate_rim_anchor(records: &[FrameDetectionRecord]) -> Option<Point> {
    let mut xs = Vec::new();
    let mut ys = Vec::new();
    for rec in records {
        for r in &rec.rims {
            let cx = r.mid_x();
            let cy = r.mid_y();
            if (0.10..=0.90).contains(&cx) && (0.02..=0.45).contains(&cy) {
                xs.push(cx);
                ys.push(cy);
            }
        }
    }
    if xs.is_empty() {
        return None;
    }
    xs.sort_by(f64::total_cmp);
    ys.sort_by(f64::total_cmp);
    Some(Point::new(xs[xs.len() / 2], ys[ys.len() / 2]))
}

fn estimate_goal_timestamp(records: &[FrameDetectionRecord]) -> f64 {
    let rim_pt = estimate_rim_anchor(records).unwrap_or(Point::new(0.5, 0.05));
    let mut best_t: Option<f64> = None;
    let mut best_dist = f64::INFINITY;
    for rec in records {
        if !(2.8..=5.2).contains(&rec.timestamp) {
            continue;
        }
        let Some(ball) = rec.best_ball else {
            continue;
        };
        if ball.mid_y() > 0.35 {
            continue;
        }
        let d = ball.center().distance_to(rim_pt);
        if d < best_dist {
            best_dist = d;
            best_t = Some(rec.timestamp);
        }
    }
    best_t.unwrap_or_else(|| {
        let last_t = records.last().map(|r| r.timestamp).unwrap_or(5.0);
        (last_t * 0.65).min(4.0)
    })
}
