use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::geometry::{Point, Rect};

/// Tracked person bounding box in normalized top-left coordinates.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct TrackedPerson {
    pub track_id: usize,
    pub confidence: f32,
    pub box_rect: Rect,
}

#[derive(Debug, Clone, Copy)]
struct IoUTrackState {
    box_rect: Rect,
    missed: usize,
}

/// Lightweight greedy IoU tracker (aligned with `SimpleIoUTracker`).
#[derive(Debug, Clone)]
pub struct SimpleIoUTracker {
    next_id: usize,
    tracks: BTreeMap<usize, IoUTrackState>,
    iou_threshold: f64,
    max_missed: usize,
}

impl Default for SimpleIoUTracker {
    fn default() -> Self {
        Self::new(0.22, 8)
    }
}

impl SimpleIoUTracker {
    pub fn new(iou_threshold: f64, max_missed: usize) -> Self {
        Self {
            next_id: 1,
            tracks: BTreeMap::new(),
            iou_threshold,
            max_missed,
        }
    }

    /// Assigns track ids to `detections`.
    ///
    /// The returned vector is aligned with `detections` (same length, same order):
    /// `assigned[i]` always describes `detections[i]`. Greedy IoU pairing may visit
    /// detections out of order, so assignments are stored in a per-detection slot and
    /// only collapsed into the output vector after all detections are placed.
    pub fn update(&mut self, detections: &[(f32, Rect)]) -> Vec<TrackedPerson> {
        let mut slots: Vec<Option<TrackedPerson>> = vec![None; detections.len()];
        let mut used_tracks = BTreeSet::new();

        let mut pairs: Vec<(f64, usize, usize)> = Vec::new();
        for (di, &(_, box_rect)) in detections.iter().enumerate() {
            for (&tid, state) in &self.tracks {
                let iou = Self::iou(box_rect, state.box_rect);
                if iou >= self.iou_threshold {
                    pairs.push((iou, di, tid));
                }
            }
        }
        pairs.sort_by(|a, b| b.0.total_cmp(&a.0));

        for (_, di, tid) in pairs {
            if slots[di].is_some() || used_tracks.contains(&tid) {
                continue;
            }
            used_tracks.insert(tid);
            let (conf, box_rect) = detections[di];
            self.tracks.insert(
                tid,
                IoUTrackState {
                    box_rect,
                    missed: 0,
                },
            );
            slots[di] = Some(TrackedPerson {
                track_id: tid,
                confidence: conf,
                box_rect,
            });
        }

        for (di, &(conf, box_rect)) in detections.iter().enumerate() {
            if slots[di].is_some() {
                continue;
            }
            let tid = self.next_id;
            self.next_id += 1;
            self.tracks.insert(
                tid,
                IoUTrackState {
                    box_rect,
                    missed: 0,
                },
            );
            slots[di] = Some(TrackedPerson {
                track_id: tid,
                confidence: conf,
                box_rect,
            });
        }

        let assigned: Vec<TrackedPerson> = slots
            .into_iter()
            .map(|slot| slot.expect("every detection slot is filled"))
            .collect();

        let active_ids: BTreeSet<usize> = assigned.iter().map(|p| p.track_id).collect();
        let mut expired = Vec::new();
        for (&tid, state) in &mut self.tracks {
            if !active_ids.contains(&tid) {
                state.missed += 1;
                if state.missed > self.max_missed {
                    expired.push(tid);
                }
            }
        }
        for tid in expired {
            self.tracks.remove(&tid);
        }

        assigned
    }

    pub fn iou(a: Rect, b: Rect) -> f64 {
        a.iou(b)
    }

    pub fn overlap_ratio(subject: Rect, other: Rect) -> f64 {
        let subject_area = subject.width * subject.height;
        if subject_area <= 0.0 {
            return 0.0;
        }
        let Some(inter) = subject.intersection(other) else {
            return 0.0;
        };
        if inter.is_empty() {
            return 0.0;
        }
        (inter.width * inter.height) / subject_area
    }
}

/// Single COCO keypoint in normalized `[0, 1]` coordinates.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct PoseKeypoint {
    pub x: f64,
    pub y: f64,
    pub conf: f32,
}

impl PoseKeypoint {
    pub const fn new(x: f64, y: f64, conf: f32) -> Self {
        Self { x, y, conf }
    }
}

/// Single person pose detection (normalized box + 17 COCO keypoints).
#[derive(Debug, Clone, PartialEq)]
pub struct PoseDetection {
    pub box_rect: Rect,
    pub confidence: f32,
    pub keypoints: Vec<PoseKeypoint>,
}

/// Per-frame shooter pose scoring result.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ShooterPoseMatch {
    pub score: f64,
    pub track_id: usize,
    pub box_rect: Rect,
    pub wrist_point: Point,
    pub raised: bool,
    pub normalized_wrist_distance: f64,
}

/// V4 shooter pose scorer: height-normalized wrist-to-ball distance + raised-hand bonus.
pub struct ShooterPoseScorer;

impl ShooterPoseScorer {
    pub fn score_frame(
        ball_center: Point,
        tracked_persons: &[TrackedPerson],
        poses: &[PoseDetection],
        ball_rising: bool,
    ) -> Vec<ShooterPoseMatch> {
        let mut matches = Vec::new();

        for person in tracked_persons {
            let ph = person.box_rect.height.max(0.001);

            let mut best_pose: Option<&PoseDetection> = None;
            let mut best_iou = 0.20_f64;
            for pose in poses {
                let iou = SimpleIoUTracker::iou(person.box_rect, pose.box_rect);
                if iou > best_iou {
                    best_iou = iou;
                    best_pose = Some(pose);
                }
            }
            let Some(pose) = best_pose.filter(|p| p.keypoints.len() >= 13) else {
                continue;
            };

            let mut wrists = Vec::with_capacity(2);
            for wi in [9usize, 10] {
                let kp = pose.keypoints[wi];
                if kp.conf > 0.20 && kp.x > 0.0 && kp.y > 0.0 {
                    wrists.push(Point::new(kp.x, kp.y));
                }
            }
            let Some(&best_wrist) = wrists.iter().min_by(|a, b| {
                a.distance_to(ball_center)
                    .total_cmp(&b.distance_to(ball_center))
            }) else {
                continue;
            };

            let d_wrist_norm = best_wrist.distance_to(ball_center) / ph;
            if d_wrist_norm > 0.55 {
                continue;
            }

            let shoulders_y: Vec<f64> = [5usize, 6]
                .into_iter()
                .filter_map(|si| {
                    let kp = pose.keypoints[si];
                    (kp.conf > 0.20 && kp.y > 0.0).then_some(kp.y)
                })
                .collect();
            let hips_y: Vec<f64> = [11usize, 12]
                .into_iter()
                .filter_map(|hi| {
                    let kp = pose.keypoints[hi];
                    (kp.conf > 0.20 && kp.y > 0.0).then_some(kp.y)
                })
                .collect();

            let shoulder_y = shoulders_y
                .iter()
                .copied()
                .min_by(f64::total_cmp)
                .unwrap_or(person.box_rect.min_y() + 0.22 * ph);
            let hip_y = if hips_y.is_empty() {
                person.box_rect.min_y() + 0.55 * ph
            } else {
                hips_y.iter().sum::<f64>() / hips_y.len() as f64
            };

            let raised = best_wrist.y <= shoulder_y + 0.05 * ph;
            let mut pose_bonus = if raised {
                0.65
            } else if best_wrist.y <= hip_y {
                0.15
            } else {
                -0.50
            };

            if ball_center.y > hip_y + 0.05 * ph {
                pose_bonus -= 0.45;
            }
            if ball_rising {
                pose_bonus += 0.45;
            }

            let score = (0.60 - d_wrist_norm) * 2.0 + pose_bonus;
            if score > 0.20 {
                matches.push(ShooterPoseMatch {
                    score,
                    track_id: person.track_id,
                    box_rect: person.box_rect,
                    wrist_point: best_wrist,
                    raised,
                    normalized_wrist_distance: d_wrist_norm,
                });
            }
        }

        matches.sort_by(|a, b| b.score.total_cmp(&a.score));
        matches
    }
}

/// Candidate shooter event fed into `ShooterFinder::select_shooter`.
#[derive(Debug, Clone, PartialEq)]
pub struct ShooterEvent {
    pub timestamp: f64,
    pub score: f64,
    pub track_id: usize,
    pub raised: bool,
    pub ball_rising: bool,
    pub ball_approaching_rim: bool,
    pub pre_possession_frames: usize,
    pub shooting_action_score: f64,
    pub trajectory_bonus: f64,
    pub is_after_trajectory_launch: bool,
    pub shooting_action_probability: Option<f64>,
}

/// Ball position sample for 2D parabola fitting.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BallSample {
    pub timestamp: f64,
    pub position: Point,
}

/// 2D ballistic parabola model: `x(tau) = vx*tau + x0`, `y(tau) = half_g*tau^2 + vy*tau + y0`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BallTrajectoryModel {
    pub reference_time: f64,
    pub x0: f64,
    pub vx: f64,
    pub y0: f64,
    pub vy: f64,
    pub half_g: f64,
    pub earliest_inlier_time: f64,
    pub latest_inlier_time: f64,
    pub inlier_count: usize,
    pub mean_residual: f64,
}

impl BallTrajectoryModel {
    pub fn predict(&self, timestamp: f64) -> Point {
        let tau = timestamp - self.reference_time;
        Point::new(
            self.vx * tau + self.x0,
            self.half_g * tau * tau + self.vy * tau + self.y0,
        )
    }

    pub fn is_in_launch_backtrack_window(&self, timestamp: f64) -> bool {
        timestamp >= self.earliest_inlier_time - 0.35 && timestamp <= self.earliest_inlier_time + 0.15
    }

    pub fn is_after_launch_phase(&self, timestamp: f64) -> bool {
        timestamp > self.earliest_inlier_time + 0.22
    }

    pub fn launch_alignment_bonus(
        &self,
        timestamp: f64,
        wrist_point: Point,
        person_height: f64,
    ) -> f64 {
        if person_height <= 0.02 {
            return 0.0;
        }
        let dt = timestamp - self.earliest_inlier_time;
        if !(-0.45..=0.25).contains(&dt) {
            return 0.0;
        }

        let predicted = self.predict(timestamp);
        let norm_dist = wrist_point.distance_to(predicted) / person_height;
        if norm_dist >= 0.65 {
            return 0.0;
        }

        let spatial_score = (1.0 - norm_dist / 0.65).max(0.0);
        let time_factor = if dt <= 0.08 {
            (1.0 - (-dt - 0.15).max(0.0) / 0.35).max(0.25)
        } else {
            (1.0 - (dt - 0.08) / 0.17).max(0.0)
        };
        (spatial_score * time_factor).min(1.0)
    }

    /// Deterministic 3-point RANSAC + 3x3 normal-equation OLS refinement.
    pub fn fit(
        samples: &[BallSample],
        goal_timestamp: f64,
        rim_anchor: Option<Point>,
        inlier_threshold: f64,
        min_inliers: usize,
    ) -> Option<Self> {
        let mut filtered: Vec<BallSample> = samples
            .iter()
            .copied()
            .filter(|s| s.timestamp >= goal_timestamp - 2.2 && s.timestamp <= goal_timestamp - 0.03)
            .collect();
        filtered.sort_by(|a, b| a.timestamp.total_cmp(&b.timestamp));
        if filtered.len() < min_inliers {
            return None;
        }

        let pool: Vec<BallSample> = if filtered.len() > 28 {
            let stride_step = (filtered.len() - 1) as f64 / 27.0;
            (0..28)
                .map(|i| filtered[(i as f64 * stride_step).round() as usize])
                .collect()
        } else {
            filtered.clone()
        };

        let n = pool.len();
        let mut best_score = f64::NEG_INFINITY;
        let mut best_inliers: Vec<BallSample> = Vec::new();

        for i in 0..(n.saturating_sub(2)) {
            let p1 = pool[i];
            for j in (i + 1)..(n.saturating_sub(1)) {
                let p2 = pool[j];
                if p2.timestamp - p1.timestamp < 0.06 {
                    continue;
                }
                for &p3 in &pool[(j + 1)..n] {
                    if p3.timestamp - p2.timestamp < 0.06 || p3.timestamp - p1.timestamp < 0.20 {
                        continue;
                    }
                    if goal_timestamp - p3.timestamp > 1.15 {
                        continue;
                    }

                    let Some((half_g, vy, y0)) = Self::solve_parabola_3(
                        p1.timestamp - goal_timestamp,
                        p1.position.y,
                        p2.timestamp - goal_timestamp,
                        p2.position.y,
                        p3.timestamp - goal_timestamp,
                        p3.position.y,
                    ) else {
                        continue;
                    };

                    if !(0.12..=3.5).contains(&half_g) {
                        continue;
                    }

                    let dt13 = p3.timestamp - p1.timestamp;
                    let vx = (p3.position.x - p1.position.x) / dt13;
                    let x0 = p3.position.x - vx * (p3.timestamp - goal_timestamp);

                    if let Some(rim) = rim_anchor {
                        let min_rim_dist = [-0.12, -0.05, 0.0, 0.05, 0.10]
                            .into_iter()
                            .map(|tau| {
                                let px = vx * tau + x0;
                                let py = half_g * tau * tau + vy * tau + y0;
                                (px - rim.x).hypot(py - rim.y)
                            })
                            .min_by(f64::total_cmp)
                            .unwrap_or(1.0);
                        if min_rim_dist > 0.18 {
                            continue;
                        }
                    }

                    let mut inliers = Vec::new();
                    let mut residual_sum = 0.0;
                    for &s in &filtered {
                        let tau = s.timestamp - goal_timestamp;
                        let px = vx * tau + x0;
                        let py = half_g * tau * tau + vy * tau + y0;
                        let d = (s.position.x - px).hypot(s.position.y - py);
                        if d <= inlier_threshold {
                            inliers.push(s);
                            residual_sum += d;
                        }
                    }

                    if inliers.len() < min_inliers {
                        continue;
                    }
                    let latest = inliers.last()?.timestamp;
                    if goal_timestamp - latest > 0.75 {
                        continue;
                    }

                    let mean_res = residual_sum / inliers.len() as f64;
                    let recency_bonus = (1.0 - (goal_timestamp - latest)).max(0.0) * 1.5;
                    let hypothesis_score =
                        inliers.len() as f64 + recency_bonus - mean_res * 12.0;
                    if hypothesis_score > best_score {
                        best_score = hypothesis_score;
                        best_inliers = inliers;
                    }
                }
            }
        }

        if best_inliers.len() < min_inliers {
            return None;
        }
        let refined = Self::ols_refine(&best_inliers, goal_timestamp)?;
        (0.10..=3.8).contains(&refined.half_g).then_some(refined)
    }

    fn solve_parabola_3(
        t1: f64,
        y1: f64,
        t2: f64,
        y2: f64,
        t3: f64,
        y3: f64,
    ) -> Option<(f64, f64, f64)> {
        let d12 = t1 - t2;
        let d13 = t1 - t3;
        let d23 = t2 - t3;
        let denom = d12 * d13 * d23;
        if denom.abs() <= 1e-9 {
            return None;
        }
        let a = (t3 * (y2 - y1) + t2 * (y1 - y3) + t1 * (y3 - y2)) / denom;
        let b = (t3 * t3 * (y1 - y2) + t2 * t2 * (y3 - y1) + t1 * t1 * (y2 - y3)) / denom;
        let c = (t2 * t3 * d23 * y1 + t3 * t1 * (t3 - t1) * y2 + t1 * t2 * d12 * y3) / denom;
        (a.is_finite() && b.is_finite() && c.is_finite()).then_some((a, b, c))
    }

    fn ols_refine(inliers: &[BallSample], reference_time: f64) -> Option<Self> {
        if inliers.len() < 3 {
            return None;
        }
        let n = inliers.len() as f64;
        let (mut sum_t, mut sum_t2, mut sum_x, mut sum_tx) = (0.0, 0.0, 0.0, 0.0);
        let (mut sum_t3, mut sum_t4, mut sum_y, mut sum_ty, mut sum_t2y) =
            (0.0, 0.0, 0.0, 0.0, 0.0);

        for s in inliers {
            let t = s.timestamp - reference_time;
            let t2 = t * t;
            sum_t += t;
            sum_t2 += t2;
            sum_t3 += t2 * t;
            sum_t4 += t2 * t2;
            sum_x += s.position.x;
            sum_tx += t * s.position.x;
            sum_y += s.position.y;
            sum_ty += t * s.position.y;
            sum_t2y += t2 * s.position.y;
        }

        let denom_x = n * sum_t2 - sum_t * sum_t;
        if denom_x.abs() <= 1e-9 {
            return None;
        }
        let vx = (n * sum_tx - sum_t * sum_x) / denom_x;
        let x0 = (sum_x - vx * sum_t) / n;

        let (half_g, vy, y0) = Self::solve_3x3(
            [sum_t4, sum_t3, sum_t2],
            sum_t2y,
            [sum_t3, sum_t2, sum_t],
            sum_ty,
            [sum_t2, sum_t, n],
            sum_y,
        )?;

        let mut residual_sum = 0.0;
        let mut earliest = f64::INFINITY;
        let mut latest = f64::NEG_INFINITY;
        for s in inliers {
            earliest = earliest.min(s.timestamp);
            latest = latest.max(s.timestamp);
            let t = s.timestamp - reference_time;
            let px = vx * t + x0;
            let py = half_g * t * t + vy * t + y0;
            residual_sum += (s.position.x - px).hypot(s.position.y - py);
        }

        Some(Self {
            reference_time,
            x0,
            vx,
            y0,
            vy,
            half_g,
            earliest_inlier_time: earliest,
            latest_inlier_time: latest,
            inlier_count: inliers.len(),
            mean_residual: residual_sum / n,
        })
    }

    fn solve_3x3(
        r0: [f64; 3],
        b0: f64,
        r1: [f64; 3],
        b1: f64,
        r2: [f64; 3],
        b2: f64,
    ) -> Option<(f64, f64, f64)> {
        let det = r0[0] * (r1[1] * r2[2] - r1[2] * r2[1])
            - r0[1] * (r1[0] * r2[2] - r1[2] * r2[0])
            + r0[2] * (r1[0] * r2[1] - r1[1] * r2[0]);
        if det.abs() <= 1e-12 {
            return None;
        }
        let det0 = b0 * (r1[1] * r2[2] - r1[2] * r2[1])
            - r0[1] * (b1 * r2[2] - r1[2] * b2)
            + r0[2] * (b1 * r2[1] - r1[1] * b2);
        let det1 = r0[0] * (b1 * r2[2] - r1[2] * b2)
            - b0 * (r1[0] * r2[2] - r1[2] * r2[0])
            + r0[2] * (r1[0] * b2 - b1 * r2[0]);
        let det2 = r0[0] * (r1[1] * b2 - b1 * r2[1])
            - r0[1] * (r1[0] * b2 - b1 * r2[0])
            + b0 * (r1[0] * r2[1] - r1[1] * r2[0]);
        let (x0, x1, x2) = (det0 / det, det1 / det, det2 / det);
        (x0.is_finite() && x1.is_finite() && x2.is_finite()).then_some((x0, x1, x2))
    }
}

/// Pose + box sample for a single track at a timestamp.
#[derive(Debug, Clone)]
pub struct TrackedPoseSample {
    pub timestamp: f64,
    pub box_rect: Rect,
    pub pose: PoseDetection,
}

/// Breakdown of multi-frame shooting motion geometry score.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct ShootingMotionScore {
    pub arm_extension_score: f64,
    pub wrist_impulse_score: f64,
    pub jump_lift_score: f64,
    pub facing_rim_score: f64,
}

impl ShootingMotionScore {
    pub fn total(self) -> f64 {
        self.arm_extension_score
            + self.wrist_impulse_score
            + self.jump_lift_score
            + self.facing_rim_score
    }
}

#[derive(Debug, Clone, Copy)]
enum ArmSide {
    Left,
    Right,
}

impl ArmSide {
    const fn indices(self) -> (usize, usize, usize) {
        match self {
            Self::Left => (5, 7, 9),
            Self::Right => (6, 8, 10),
        }
    }
}

/// Multi-frame COCO-17 shooting motion analyzer (aligned with `ShootingMotionAnalyzer`).
pub struct ShootingMotionAnalyzer;

impl ShootingMotionAnalyzer {
    const MIN_KP_CONF: f32 = 0.20;

    pub fn evaluate(
        timestamp: f64,
        ball_center: Option<Point>,
        samples: &[TrackedPoseSample],
        rim_anchor: Option<Point>,
        baseline_foot_y: Option<f64>,
    ) -> ShootingMotionScore {
        let Some(current) = samples.iter().min_by(|a, b| {
            (a.timestamp - timestamp)
                .abs()
                .total_cmp(&(b.timestamp - timestamp).abs())
        }) else {
            return ShootingMotionScore::default();
        };
        if (current.timestamp - timestamp).abs() > 0.12 || current.pose.keypoints.len() < 13 {
            return ShootingMotionScore::default();
        }

        let ph = current.box_rect.height.max(0.02);
        let side = Self::pick_shooting_arm_side(&current.pose, ball_center);

        ShootingMotionScore {
            arm_extension_score: Self::compute_arm_extension(current, side, samples, ph),
            wrist_impulse_score: Self::compute_wrist_impulse(current, side, samples, ph),
            jump_lift_score: Self::compute_jump_lift(current, samples, baseline_foot_y, ph),
            facing_rim_score: Self::compute_facing_rim(current, side, rim_anchor, ph),
        }
    }

    fn valid_point(pose: &PoseDetection, index: usize) -> Option<Point> {
        let kp = *pose.keypoints.get(index)?;
        (kp.conf > Self::MIN_KP_CONF && kp.x > 0.0 && kp.y > 0.0).then_some(Point::new(kp.x, kp.y))
    }

    fn pick_shooting_arm_side(pose: &PoseDetection, ball_center: Option<Point>) -> ArmSide {
        match (Self::valid_point(pose, 9), Self::valid_point(pose, 10)) {
            (Some(l), Some(r)) => {
                if let Some(ball) = ball_center {
                    if l.distance_to(ball) <= r.distance_to(ball) {
                        ArmSide::Left
                    } else {
                        ArmSide::Right
                    }
                } else if l.y <= r.y {
                    ArmSide::Left
                } else {
                    ArmSide::Right
                }
            }
            (Some(_), None) => ArmSide::Left,
            _ => ArmSide::Right,
        }
    }

    fn joint_angle_degrees(a: Point, vertex: Point, c: Point) -> Option<f64> {
        let (v1x, v1y) = (a.x - vertex.x, a.y - vertex.y);
        let (v2x, v2y) = (c.x - vertex.x, c.y - vertex.y);
        let (n1, n2) = (v1x.hypot(v1y), v2x.hypot(v2y));
        if n1 <= 1e-4 || n2 <= 1e-4 {
            return None;
        }
        let cos_val = ((v1x * v2x + v1y * v2y) / (n1 * n2)).clamp(-1.0, 1.0);
        Some(cos_val.acos().to_degrees())
    }

    fn arm_angle(pose: &PoseDetection, side: ArmSide) -> Option<f64> {
        let (s, e, w) = side.indices();
        Self::joint_angle_degrees(
            Self::valid_point(pose, s)?,
            Self::valid_point(pose, e)?,
            Self::valid_point(pose, w)?,
        )
    }

    fn compute_arm_extension(
        current: &TrackedPoseSample,
        side: ArmSide,
        samples: &[TrackedPoseSample],
        ph: f64,
    ) -> f64 {
        let (si, ei, wi) = side.indices();
        let (Some(shoulder), Some(elbow), Some(wrist)) = (
            Self::valid_point(&current.pose, si),
            Self::valid_point(&current.pose, ei),
            Self::valid_point(&current.pose, wi),
        ) else {
            return 0.0;
        };

        if wrist.y >= elbow.y - 0.02 * ph {
            return 0.0;
        }
        let elbow_elevated = elbow.y <= shoulder.y + 0.12 * ph;
        let mut score = if elbow_elevated { 0.16 } else { 0.06 };

        if let Some(cur_angle) = Self::joint_angle_degrees(shoulder, elbow, wrist) {
            if cur_angle >= 125.0 {
                score += 0.14;
            } else if cur_angle >= 100.0 {
                score += 0.07;
            }

            let min_pre = samples
                .iter()
                .filter(|s| {
                    let dt = current.timestamp - s.timestamp;
                    (0.07..=0.45).contains(&dt)
                })
                .filter_map(|s| Self::arm_angle(&s.pose, side))
                .min_by(f64::total_cmp);

            if let Some(min_pre_angle) = min_pre {
                let delta = cur_angle - min_pre_angle;
                if delta >= 18.0 && cur_angle >= 120.0 {
                    score += (0.15 + (delta - 18.0) / 150.0).min(0.25);
                } else if delta >= 8.0 && cur_angle >= 115.0 {
                    score += 0.08;
                }
            }
        }

        score.min(0.55)
    }

    fn compute_wrist_impulse(
        current: &TrackedPoseSample,
        side: ArmSide,
        samples: &[TrackedPoseSample],
        ph: f64,
    ) -> f64 {
        let (si, _, wi) = side.indices();
        let Some(cur_wrist) = Self::valid_point(&current.pose, wi) else {
            return 0.0;
        };

        let mut score = 0.0;
        let mut max_up_vel = 0.0_f64;
        for pre in samples {
            let dt = current.timestamp - pre.timestamp;
            if (0.06..=0.35).contains(&dt) {
                if let Some(pre_wrist) = Self::valid_point(&pre.pose, wi) {
                    let v_up = ((pre_wrist.y - cur_wrist.y) / ph) / dt;
                    max_up_vel = max_up_vel.max(v_up);
                }
            }
        }
        if max_up_vel >= 0.25 {
            score += (0.12 + (max_up_vel - 0.25) * 0.22).min(0.28);
        } else if max_up_vel >= 0.10 {
            score += 0.06;
        }

        let has_follow_through = samples.iter().any(|post| {
            let dt = post.timestamp - current.timestamp;
            if !(0.05..=0.30).contains(&dt) {
                return false;
            }
            let Some(post_wrist) = Self::valid_point(&post.pose, wi) else {
                return false;
            };
            let post_shoulder_y = Self::valid_point(&post.pose, si)
                .map(|p| p.y)
                .unwrap_or(post.box_rect.min_y() + 0.22 * post.box_rect.height);
            post_wrist.y <= post_shoulder_y + 0.06 * post.box_rect.height
        });
        if has_follow_through {
            score += 0.17;
        }

        score.min(0.45)
    }

    fn compute_jump_lift(
        current: &TrackedPoseSample,
        samples: &[TrackedPoseSample],
        baseline_foot_y: Option<f64>,
        ph: f64,
    ) -> f64 {
        let base_y = if let Some(provided) = baseline_foot_y {
            provided
        } else if samples.len() >= 3 {
            let mut foot_ys: Vec<f64> = samples.iter().map(|s| s.box_rect.max_y()).collect();
            foot_ys.sort_by(f64::total_cmp);
            let idx = ((foot_ys.len() - 1) as f64 * 0.80) as usize;
            foot_ys[idx.min(foot_ys.len() - 1)]
        } else {
            return 0.0;
        };

        let current_lift = (base_y - current.box_rect.max_y()) / ph;
        let later_max_lift = samples
            .iter()
            .filter(|s| {
                let dt = s.timestamp - current.timestamp;
                (0.15..=0.40).contains(&dt)
            })
            .map(|s| (base_y - s.box_rect.max_y()) / ph)
            .max_by(f64::total_cmp)
            .unwrap_or(current_lift);

        if current_lift < 0.04 && later_max_lift > current_lift + 0.10 {
            return -0.15;
        }
        if current_lift >= 0.07 {
            return (0.12 + (current_lift - 0.07) * 1.4).min(0.35);
        }
        0.0
    }

    fn compute_facing_rim(
        current: &TrackedPoseSample,
        side: ArmSide,
        rim_anchor: Option<Point>,
        ph: f64,
    ) -> f64 {
        let Some(rim) = rim_anchor else {
            return 0.0;
        };
        let (_, _, wi) = side.indices();
        let shoulder_mid_x = match (
            Self::valid_point(&current.pose, 5),
            Self::valid_point(&current.pose, 6),
        ) {
            (Some(l), Some(r)) => (l.x + r.x) * 0.5,
            (Some(l), None) => l.x,
            (None, Some(r)) => r.x,
            (None, None) => current.box_rect.mid_x(),
        };

        let to_rim_x = rim.x - shoulder_mid_x;
        if to_rim_x.abs() < 0.08 {
            return 0.0;
        }
        let rim_dir = if to_rim_x > 0.0 { 1.0 } else { -1.0 };

        let mut score = 0.0_f64;
        if let Some(wrist) = Self::valid_point(&current.pose, wi) {
            let offset = (wrist.x - shoulder_mid_x) * rim_dir;
            if offset > 0.03 * ph {
                score += 0.18;
            } else if offset < -0.05 * ph {
                score -= 0.18;
            }
        }
        if let Some(nose) = Self::valid_point(&current.pose, 0) {
            let offset = (nose.x - shoulder_mid_x) * rim_dir;
            if offset > 0.02 * ph {
                score += 0.12;
            } else if offset < -0.03 * ph {
                score -= 0.12;
            }
        }

        score.clamp(-0.30, 0.30)
    }
}

/// Selected shooter for a single goal clip.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ShooterSelection {
    pub track_id: usize,
    pub shot_timestamp: f64,
    pub raised: bool,
}

/// Selects the true shooter from windowed candidate events.
pub struct ShooterFinder;

impl ShooterFinder {
    pub fn is_release(event: &ShooterEvent) -> bool {
        event.raised && event.ball_rising && event.ball_approaching_rim
    }

    pub fn select_shooter(
        events: &[ShooterEvent],
        goal_timestamp: f64,
        time_decay_tau: f64,
        release_lookback: f64,
    ) -> Option<ShooterSelection> {
        if events.is_empty() {
            return None;
        }

        let releases: Vec<&ShooterEvent> = events.iter().filter(|e| Self::is_release(e)).collect();
        let launch_releases: Vec<&ShooterEvent> = releases
            .iter()
            .copied()
            .filter(|e| !e.is_after_trajectory_launch)
            .collect();
        let release_pool = if launch_releases.is_empty() {
            &releases
        } else {
            &launch_releases
        };

        let strong_releases: Vec<&ShooterEvent> = release_pool
            .iter()
            .copied()
            .filter(|e| {
                e.pre_possession_frames > 0
                    || e.trajectory_bonus >= 0.35
                    || e.shooting_action_score >= 0.45
                    || e.shooting_action_probability.unwrap_or(0.0) >= 0.65
            })
            .collect();

        let latest_release = (if strong_releases.is_empty() {
            release_pool
        } else {
            &strong_releases
        })
        .iter()
        .copied()
        .max_by(|a, b| a.timestamp.total_cmp(&b.timestamp));

        let lower_bound = latest_release
            .map(|r| r.timestamp - release_lookback)
            .unwrap_or(f64::NEG_INFINITY);
        let upper_bound = if !strong_releases.is_empty() {
            latest_release
                .map(|r| r.timestamp + 0.15)
                .unwrap_or(f64::INFINITY)
        } else {
            f64::INFINITY
        };

        let considered: Vec<&ShooterEvent> = events
            .iter()
            .filter(|e| e.timestamp >= lower_bound && e.timestamp <= upper_bound)
            .collect();
        if considered.is_empty() {
            return None;
        }

        let mut votes: BTreeMap<usize, f64> = BTreeMap::new();
        for ev in &considered {
            let decay = (-(goal_timestamp - ev.timestamp).max(0.0) / time_decay_tau.max(0.001)).exp();
            let raised_weight = if ev.raised { 1.5 } else { 0.6 };
            let possession_factor = 1.0 + (ev.pre_possession_frames as f64 * 0.2).min(0.6);
            let action_factor = (1.0 + ev.shooting_action_score * 0.45).max(0.55);
            let trajectory_factor = 1.0 + ev.trajectory_bonus.clamp(0.0, 1.0) * 0.55;
            let model_factor = ev
                .shooting_action_probability
                .map(|p| 0.55 + p.clamp(0.0, 1.0) * 1.10)
                .unwrap_or(1.0);
            let late_penalty = if ev.is_after_trajectory_launch {
                0.55
            } else {
                1.0
            };
            let w = ev.score
                * raised_weight
                * decay
                * possession_factor
                * action_factor
                * trajectory_factor
                * model_factor
                * late_penalty;
            *votes.entry(ev.track_id).or_insert(0.0) += w;
        }

        let (&track_id, _) = votes.iter().max_by(|a, b| a.1.total_cmp(b.1))?;
        let track_events: Vec<&ShooterEvent> = considered
            .into_iter()
            .filter(|e| e.track_id == track_id)
            .collect();

        let chosen = track_events
            .iter()
            .copied()
            .filter(|e| Self::is_release(e) && !e.is_after_trajectory_launch)
            .max_by(|a, b| a.timestamp.total_cmp(&b.timestamp))
            .or_else(|| {
                track_events
                    .iter()
                    .copied()
                    .filter(|e| Self::is_release(e))
                    .max_by(|a, b| a.timestamp.total_cmp(&b.timestamp))
            })
            .or_else(|| {
                track_events
                    .iter()
                    .copied()
                    .max_by(|a, b| a.score.total_cmp(&b.score))
            })?;

        Some(ShooterSelection {
            track_id,
            shot_timestamp: chosen.timestamp,
            raised: chosen.raised,
        })
    }
}

/// Standing-person sample `(foot_y, height)` for perspective height calibration.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PerspectiveHeightSample {
    pub foot_y: f64,
    pub height: f64,
}

/// Linear perspective height model `expected_height(foot_y) = slope * foot_y + intercept`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PerspectiveHeightModel {
    pub slope: f64,
    pub intercept: f64,
}

impl PerspectiveHeightModel {
    pub fn expected_height(&self, foot_y: f64) -> f64 {
        self.slope * foot_y + self.intercept
    }

    pub fn relative_height(&self, box_rect: Rect) -> Option<f64> {
        let foot_y = box_rect.max_y();
        let actual = box_rect.height;
        if !(0.05 < foot_y && foot_y < 0.995 && actual > 0.04) {
            return None;
        }
        let expected = self.expected_height(foot_y);
        if expected <= 0.04 {
            return None;
        }
        let ratio = actual / expected;
        (0.55..=1.65).contains(&ratio).then_some(ratio)
    }

    pub fn fit(samples: &[PerspectiveHeightSample]) -> Option<Self> {
        let valid: Vec<PerspectiveHeightSample> = samples
            .iter()
            .copied()
            .filter(|s| s.foot_y > 0.10 && s.foot_y < 0.99 && s.height > 0.05 && s.height < 0.95)
            .collect();
        if valid.len() < 8 {
            return None;
        }
        let initial = Self::ols_fit(&valid)?;
        let inliers: Vec<PerspectiveHeightSample> = valid
            .into_iter()
            .filter(|s| {
                let pred = initial.expected_height(s.foot_y);
                pred > 0.04 && (s.height - pred).abs() / pred <= 0.25
            })
            .collect();
        let final_model = if inliers.len() >= 8 {
            Self::ols_fit(&inliers).unwrap_or(initial)
        } else {
            initial
        };
        (final_model.slope >= -0.05).then_some(final_model)
    }

    fn ols_fit(samples: &[PerspectiveHeightSample]) -> Option<Self> {
        if samples.len() < 2 {
            return None;
        }
        let n = samples.len() as f64;
        let mean_x = samples.iter().map(|s| s.foot_y).sum::<f64>() / n;
        let mean_y = samples.iter().map(|s| s.height).sum::<f64>() / n;
        let mut cov_xy = 0.0;
        let mut var_x = 0.0;
        for s in samples {
            let dx = s.foot_y - mean_x;
            cov_xy += dx * (s.height - mean_y);
            var_x += dx * dx;
        }
        if var_x < 1e-4 {
            return (mean_y > 0.04).then_some(Self {
                slope: 0.0,
                intercept: mean_y,
            });
        }
        let slope = cov_xy / var_x;
        let intercept = mean_y - slope * mean_x;
        Some(Self { slope, intercept })
    }
}

/// Average chest sRGB jersey color sample (`0..=1`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct JerseyColorSample {
    pub r: f64,
    pub g: f64,
    pub b: f64,
}

impl JerseyColorSample {
    pub fn new(r: f64, g: f64, b: f64) -> Self {
        Self {
            r: r.clamp(0.0, 1.0),
            g: g.clamp(0.0, 1.0),
            b: b.clamp(0.0, 1.0),
        }
    }

    pub fn luminance(self) -> f64 {
        0.299 * self.r + 0.587 * self.g + 0.114 * self.b
    }

    pub fn color_distance(self, other: Self) -> f64 {
        let dr = self.r - other.r;
        let dg = self.g - other.g;
        let db = self.b - other.b;
        ((dr * dr + dg * dg + db * db) / 3.0).sqrt()
    }

    pub fn average(samples: &[Self]) -> Option<Self> {
        if samples.is_empty() {
            return None;
        }
        let n = samples.len() as f64;
        Some(Self::new(
            samples.iter().map(|s| s.r).sum::<f64>() / n,
            samples.iter().map(|s| s.g).sum::<f64>() / n,
            samples.iter().map(|s| s.b).sum::<f64>() / n,
        ))
    }
}

/// Geometric height, build, and jersey color profile for a shooter.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct BodyProfile {
    pub relative_height: Option<f64>,
    pub aspect_ratio: Option<f64>,
    pub skeleton_build_ratio: Option<f64>,
    pub jersey_color: Option<JerseyColorSample>,
    pub sample_count: usize,
}

impl BodyProfile {
    pub fn extract_skeleton_build_ratio(pose: &PoseDetection) -> Option<f64> {
        if pose.keypoints.len() < 13 {
            return None;
        }
        let (ls, rs, lh, rh) = (
            pose.keypoints[5],
            pose.keypoints[6],
            pose.keypoints[11],
            pose.keypoints[12],
        );
        if ls.conf <= 0.25 || rs.conf <= 0.25 || lh.conf <= 0.25 || rh.conf <= 0.25 {
            return None;
        }
        let mid_sx = (ls.x + rs.x) * 0.5;
        let mid_sy = (ls.y + rs.y) * 0.5;
        let mid_hx = (lh.x + rh.x) * 0.5;
        let mid_hy = (lh.y + rh.y) * 0.5;
        let torso_len = (mid_sx - mid_hx).hypot(mid_sy - mid_hy);
        if torso_len <= 0.03 {
            return None;
        }
        let shoulder_w = (ls.x - rs.x).hypot(ls.y - rs.y);
        let hip_w = (lh.x - rh.x).hypot(lh.y - rh.y);
        let ratio = (shoulder_w * 0.65 + hip_w * 0.35) / torso_len;
        (0.18..=1.25).contains(&ratio).then_some(ratio)
    }

    pub fn extract_torso_rect(pose: &PoseDetection, person_box: Rect) -> Option<Rect> {
        if pose.keypoints.len() < 13 {
            return None;
        }
        let shoulders: Vec<Point> = [5usize, 6]
            .into_iter()
            .filter_map(|i| {
                let kp = pose.keypoints[i];
                (kp.conf > 0.20 && kp.x > 0.0 && kp.y > 0.0).then_some(Point::new(kp.x, kp.y))
            })
            .collect();
        let hips: Vec<Point> = [11usize, 12]
            .into_iter()
            .filter_map(|i| {
                let kp = pose.keypoints[i];
                (kp.conf > 0.20 && kp.x > 0.0 && kp.y > 0.0).then_some(Point::new(kp.x, kp.y))
            })
            .collect();
        if shoulders.is_empty() || hips.is_empty() {
            return None;
        }
        let shoulder_y = shoulders.iter().map(|p| p.y).sum::<f64>() / shoulders.len() as f64;
        let hip_y = hips.iter().map(|p| p.y).sum::<f64>() / hips.len() as f64;
        let torso_h = hip_y - shoulder_y;
        if torso_h <= 0.03 {
            return None;
        }

        let center_x = shoulders
            .iter()
            .chain(hips.iter())
            .map(|p| p.x)
            .sum::<f64>()
            / (shoulders.len() + hips.len()) as f64;
        let span_x = if shoulders.len() == 2 {
            (shoulders[0].x - shoulders[1].x).abs()
        } else {
            person_box.width * 0.30
        };
        let half_w = (span_x * 0.42)
            .min(person_box.width * 0.28)
            .max(person_box.width * 0.14);
        let top_y = shoulder_y + torso_h * 0.14;
        let bottom_y = hip_y - torso_h * 0.16;
        if bottom_y <= top_y + 0.01 {
            return None;
        }

        let min_x = (center_x - half_w).max(0.0);
        let max_x = (center_x + half_w).min(1.0);
        let min_y = top_y.max(0.0);
        let max_y = bottom_y.min(1.0);
        if max_x <= min_x + 0.005 || max_y <= min_y + 0.005 {
            return None;
        }
        Some(Rect::new(min_x, min_y, max_x - min_x, max_y - min_y))
    }

    pub fn build_from_samples(
        boxes: &[Rect],
        skeleton_ratios: &[f64],
        jersey_colors: &[JerseyColorSample],
        height_model: Option<&PerspectiveHeightModel>,
    ) -> Option<Self> {
        let clean_boxes: Vec<Rect> = boxes
            .iter()
            .copied()
            .filter(|b| {
                if !(b.min_y() > 0.01 && b.max_y() < 0.99 && b.height > 0.05) {
                    return false;
                }
                let ar = b.width / b.height;
                (0.18..=0.72).contains(&ar)
            })
            .collect();

        let rel_heights: Vec<f64> = height_model
            .map(|m| {
                clean_boxes
                    .iter()
                    .filter_map(|&b| m.relative_height(b))
                    .collect()
            })
            .unwrap_or_default();
        let aspect_ratios: Vec<f64> = clean_boxes.iter().map(|b| b.width / b.height).collect();

        let med_height = median_f64(&rel_heights);
        let med_aspect = median_f64(&aspect_ratios);
        let upper_build = percentile_f64(skeleton_ratios, 0.75);
        let avg_jersey = JerseyColorSample::average(jersey_colors);

        let effective_count = clean_boxes
            .len()
            .max(skeleton_ratios.len())
            .max(jersey_colors.len());
        if effective_count == 0
            || (med_height.is_none()
                && med_aspect.is_none()
                && upper_build.is_none()
                && avg_jersey.is_none())
        {
            return None;
        }

        Some(Self {
            relative_height: med_height,
            aspect_ratio: med_aspect,
            skeleton_build_ratio: upper_build,
            jersey_color: avg_jersey,
            sample_count: effective_count,
        })
    }
}

/// Clustering item input (normalized ReID embedding + optional geometric body profile).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ClusterInput {
    pub clip_id: String,
    pub vector: Vec<f32>,
    pub body_profile: Option<BodyProfile>,
}

/// Multi-backbone block-weighted ReID feature fusion (OSNet + DINOv2 / Vision).
pub struct EnhancedReIDExtractor;

impl EnhancedReIDExtractor {
    pub fn l2_normalize(vec: &[f32]) -> Option<Vec<f32>> {
        if vec.is_empty() {
            return None;
        }
        let sum_sq: f32 = vec.iter().map(|&x| x * x).sum();
        let norm = sum_sq.sqrt();
        if norm <= 1e-6 {
            return None;
        }
        let inv = 1.0 / norm;
        Some(vec.iter().map(|&x| x * inv).collect())
    }

    /// Block-weighted concatenation: `z = [sqrt(alpha)*norm(osnet), sqrt(1-alpha)*norm(foundation)]`.
    pub fn fuse(
        osnet: Option<&[f32]>,
        foundation: Option<&[f32]>,
        osnet_weight: f32,
    ) -> Option<Vec<f32>> {
        let norm_o = osnet.and_then(Self::l2_normalize);
        let norm_v = foundation.and_then(Self::l2_normalize);

        match (norm_o, norm_v) {
            (Some(o), Some(v)) => {
                let alpha = osnet_weight.clamp(0.0, 1.0);
                let w_o = alpha.sqrt();
                let w_v = (1.0 - alpha).sqrt();
                let mut out = Vec::with_capacity(o.len() + v.len());
                out.extend(o.into_iter().map(|x| x * w_o));
                out.extend(v.into_iter().map(|x| x * w_v));
                Self::l2_normalize(&out)
            }
            (Some(o), None) => Some(o),
            (None, Some(v)) => Some(v),
            (None, None) => None,
        }
    }
}

/// Average-linkage hierarchical clusterer with height/build/jersey penalties and orphan merging.
pub struct ShooterClusterer;

impl ShooterClusterer {
    pub fn l2_normalize(vector: &[f32]) -> Vec<f32> {
        let sum_sq: f32 = vector.iter().map(|&x| x * x).sum();
        let norm = sum_sq.sqrt();
        if norm <= 1e-8 {
            return vector.to_vec();
        }
        let inv = 1.0 / norm;
        vector.iter().map(|&x| x * inv).collect()
    }

    pub fn average_and_normalize(vectors: &[Vec<f32>]) -> Vec<f32> {
        let Some(first) = vectors.first().filter(|v| !v.is_empty()) else {
            return Vec::new();
        };
        let dim = first.len();
        let mut acc = vec![0.0_f32; dim];
        for vec in vectors {
            if vec.len() == dim {
                for (a, &b) in acc.iter_mut().zip(vec.iter()) {
                    *a += b;
                }
            }
        }
        Self::l2_normalize(&acc)
    }

    pub fn cosine_similarity(a: &[f32], b: &[f32]) -> f32 {
        if a.len() != b.len() || a.is_empty() {
            return 0.0;
        }
        a.iter().zip(b.iter()).map(|(&x, &y)| x * y).sum()
    }

    #[allow(clippy::too_many_arguments)]
    pub fn combined_similarity(
        vector_a: &[f32],
        body_a: Option<&BodyProfile>,
        vector_b: &[f32],
        body_b: Option<&BodyProfile>,
        height_tolerance: f32,
        height_penalty_weight: f32,
        build_tolerance: f32,
        build_penalty_weight: f32,
    ) -> f32 {
        let appearance_sim = Self::cosine_similarity(vector_a, vector_b);
        let (Some(body_a), Some(body_b)) = (body_a, body_b) else {
            return appearance_sim;
        };

        let min_samples = body_a.sample_count.min(body_b.sample_count);
        let confidence = (min_samples as f64 / 2.0).min(1.0) as f32;
        if confidence <= 0.0 {
            return appearance_sim;
        }

        let mut penalty = 0.0_f32;

        if let (Some(h_a), Some(h_b)) = (body_a.relative_height, body_b.relative_height) {
            let max_h = h_a.max(h_b);
            if max_h > 0.0 {
                let rel_diff = ((h_a - h_b).abs() / max_h) as f32;
                if rel_diff > height_tolerance {
                    penalty += (rel_diff - height_tolerance) * height_penalty_weight * confidence;
                }
                if rel_diff > 0.16 && min_samples >= 2 {
                    penalty += 0.12;
                }
            }
        }

        let mut build_diffs = Vec::with_capacity(2);
        if let (Some(s_a), Some(s_b)) = (body_a.skeleton_build_ratio, body_b.skeleton_build_ratio) {
            let max_s = s_a.max(s_b);
            if max_s > 0.0 {
                build_diffs.push(((s_a - s_b).abs() / max_s) as f32);
            }
        }
        if let (Some(a_a), Some(a_b)) = (body_a.aspect_ratio, body_b.aspect_ratio) {
            let max_a = a_a.max(a_b);
            if max_a > 0.0 {
                build_diffs.push(((a_a - a_b).abs() / max_a) as f32);
            }
        }
        if !build_diffs.is_empty() {
            let avg_build_diff = build_diffs.iter().sum::<f32>() / build_diffs.len() as f32;
            if avg_build_diff > build_tolerance {
                penalty += (avg_build_diff - build_tolerance) * build_penalty_weight * confidence;
            }
        }

        if let (Some(col_a), Some(col_b)) = (body_a.jersey_color, body_b.jersey_color) {
            let luma_diff = (col_a.luminance() - col_b.luminance()).abs() as f32;
            let rgb_diff = col_a.color_distance(col_b) as f32;
            let color_diff = luma_diff.max(rgb_diff);
            if color_diff > 0.16 {
                penalty += (color_diff - 0.16) * 0.95;
            }
            if luma_diff > 0.28 {
                penalty += 0.15;
            }
        }

        appearance_sim - penalty
    }

    #[allow(clippy::too_many_arguments)]
    pub fn cluster(
        items: &[ClusterInput],
        threshold: f32,
        height_tolerance: f32,
        height_penalty_weight: f32,
        build_tolerance: f32,
        build_penalty_weight: f32,
        max_clusters: usize,
    ) -> (BTreeMap<String, String>, usize) {
        let n = items.len();
        if n == 0 {
            return (BTreeMap::new(), 0);
        }

        let mut sim = vec![vec![0.0_f32; n]; n];
        for i in 0..n {
            sim[i][i] = 1.0;
            for j in (i + 1)..n {
                let s = Self::combined_similarity(
                    &items[i].vector,
                    items[i].body_profile.as_ref(),
                    &items[j].vector,
                    items[j].body_profile.as_ref(),
                    height_tolerance,
                    height_penalty_weight,
                    build_tolerance,
                    build_penalty_weight,
                );
                sim[i][j] = s;
                sim[j][i] = s;
            }
        }

        let mut clusters: Vec<Vec<usize>> = (0..n).map(|i| vec![i]).collect();

        // Average-linkage agglomerative clustering
        while clusters.len() > 1 {
            let mut best_pair: Option<(usize, usize)> = None;
            let mut best_sim = -1.0_f32;
            for a in 0..clusters.len() {
                for b in (a + 1)..clusters.len() {
                    let mut sum = 0.0_f32;
                    let mut cnt = 0usize;
                    for &i in &clusters[a] {
                        for &j in &clusters[b] {
                            sum += sim[i][j];
                            cnt += 1;
                        }
                    }
                    let avg = if cnt > 0 { sum / cnt as f32 } else { -1.0 };
                    if avg > best_sim {
                        best_sim = avg;
                        best_pair = Some((a, b));
                    }
                }
            }
            let Some((a, b)) = best_pair else { break };
            if best_sim < threshold {
                break;
            }
            let merged = clusters.remove(b);
            clusters[a].extend(merged);
        }

        // Secondary orphan merge for singleton clusters without height/jersey conflict
        let orphan_threshold = 0.68_f32.max(threshold - 0.08);
        if clusters.len() > 1 {
            let mut merged_any = true;
            while merged_any {
                merged_any = false;
                for idx in 0..clusters.len() {
                    if clusters[idx].len() != 1 {
                        continue;
                    }
                    let single_idx = clusters[idx][0];
                    let single_body = items[single_idx].body_profile;
                    let mut best_target: Option<usize> = None;
                    let mut best_target_sim = -1.0_f32;

                    for (target_idx, target_members) in clusters.iter().enumerate() {
                        if target_idx == idx {
                            continue;
                        }
                        let mut sum = 0.0_f32;
                        let mut conflict = false;
                        for &member_idx in target_members {
                            if let (Some(s_body), Some(m_body)) =
                                (single_body, items[member_idx].body_profile)
                            {
                                if let (Some(h_a), Some(h_b)) =
                                    (s_body.relative_height, m_body.relative_height)
                                {
                                    let max_h = h_a.max(h_b);
                                    if max_h > 0.0 && ((h_a - h_b).abs() / max_h) as f32 > 0.10 {
                                        conflict = true;
                                        break;
                                    }
                                }
                                if let (Some(col_a), Some(col_b)) =
                                    (s_body.jersey_color, m_body.jersey_color)
                                {
                                    let luma_diff =
                                        (col_a.luminance() - col_b.luminance()).abs() as f32;
                                    let rgb_diff = col_a.color_distance(col_b) as f32;
                                    if luma_diff.max(rgb_diff) > 0.20 {
                                        conflict = true;
                                        break;
                                    }
                                }
                            }
                            sum += sim[single_idx][member_idx];
                        }
                        if conflict {
                            continue;
                        }
                        let avg = sum / target_members.len() as f32;
                        if avg > best_target_sim {
                            best_target_sim = avg;
                            best_target = Some(target_idx);
                        }
                    }

                    if let Some(target_idx) = best_target {
                        if best_target_sim >= orphan_threshold {
                            clusters[target_idx].push(single_idx);
                            clusters.remove(idx);
                            merged_any = true;
                            break;
                        }
                    }
                }
            }
        }

        // Hard cluster count cap (default 10 on-court players)
        let effective_max = max_clusters.max(1);
        while clusters.len() > effective_max {
            let mut best_pair: Option<(usize, usize)> = None;
            let mut best_sim = f32::NEG_INFINITY;
            for a in 0..clusters.len() {
                for b in (a + 1)..clusters.len() {
                    let mut sum = 0.0_f32;
                    let mut cnt = 0usize;
                    for &i in &clusters[a] {
                        for &j in &clusters[b] {
                            sum += sim[i][j];
                            cnt += 1;
                        }
                    }
                    let avg = if cnt > 0 {
                        sum / cnt as f32
                    } else {
                        f32::NEG_INFINITY
                    };
                    if avg > best_sim {
                        best_sim = avg;
                        best_pair = Some((a, b));
                    }
                }
            }
            let Some((a, b)) = best_pair else { break };
            let merged = clusters.remove(b);
            clusters[a].extend(merged);
        }

        clusters.sort_by(|a, b| {
            b.len()
                .cmp(&a.len())
                .then_with(|| a.first().copied().cmp(&b.first().copied()))
        });

        let mut assignments = BTreeMap::new();
        for (idx, members) in clusters.iter().enumerate() {
            let label = Self::player_label(idx);
            for &m in members {
                assignments.insert(items[m].clip_id.clone(), label.clone());
            }
        }
        (assignments, clusters.len())
    }

    pub fn player_label(index: usize) -> String {
        if index < 26 {
            let ch = (b'A' + index as u8) as char;
            format!("Player_{ch}")
        } else {
            format!("Player_{}", index + 1)
        }
    }

    pub fn weighted_combine(weighted_vectors: &[(&[f32], f32)]) -> Option<Vec<f32>> {
        let dim = weighted_vectors.first().map(|(v, _)| v.len())?;
        if dim == 0 {
            return None;
        }
        let mut acc = vec![0.0_f32; dim];
        let mut total_weight = 0.0_f32;
        for &(vec, w) in weighted_vectors {
            if vec.len() == dim && w > 0.0 {
                total_weight += w;
                for (a, &b) in acc.iter_mut().zip(vec.iter()) {
                    *a += b * w;
                }
            }
        }
        if total_weight <= 0.0 {
            return None;
        }
        for a in &mut acc {
            *a /= total_weight;
        }
        EnhancedReIDExtractor::l2_normalize(&acc)
    }

    pub fn cluster_team_uniform(items: &[ClusterInput]) -> (BTreeMap<String, String>, usize) {
        if items.is_empty() {
            return (BTreeMap::new(), 0);
        }
        let lumas: Vec<f64> = items
            .iter()
            .filter_map(|i| i.body_profile.and_then(|b| b.jersey_color).map(|c| c.luminance()))
            .collect();
        let (Some(min_l), Some(max_l)) = (
            lumas.iter().copied().min_by(f64::total_cmp),
            lumas.iter().copied().max_by(f64::total_cmp),
        ) else {
            let map = items
                .iter()
                .map(|i| (i.clip_id.clone(), "同一队".to_string()))
                .collect();
            return (map, 1);
        };
        if max_l - min_l < 0.22 {
            let map = items
                .iter()
                .map(|i| (i.clip_id.clone(), "同一队".to_string()))
                .collect();
            return (map, 1);
        }

        let split = (min_l + max_l) * 0.5;
        let mut assignments = BTreeMap::new();
        let mut light_cnt = 0usize;
        let mut dark_cnt = 0usize;
        for item in items {
            let lum = item
                .body_profile
                .and_then(|b| b.jersey_color)
                .map(|c| c.luminance())
                .unwrap_or(split);
            if lum >= split {
                assignments.insert(item.clip_id.clone(), "浅色队".to_string());
                light_cnt += 1;
            } else {
                assignments.insert(item.clip_id.clone(), "深色队".to_string());
                dark_cnt += 1;
            }
        }
        let group_count = usize::from(light_cnt > 0) + usize::from(dark_cnt > 0);
        (assignments, group_count)
    }
}

fn median_f64(values: &[f64]) -> Option<f64> {
    if values.is_empty() {
        return None;
    }
    let mut sorted = values.to_vec();
    sorted.sort_by(f64::total_cmp);
    let mid = sorted.len() / 2;
    if sorted.len() % 2 == 0 {
        Some((sorted[mid - 1] + sorted[mid]) * 0.5)
    } else {
        Some(sorted[mid])
    }
}

fn percentile_f64(values: &[f64], q: f64) -> Option<f64> {
    if values.is_empty() {
        return None;
    }
    let mut sorted = values.to_vec();
    sorted.sort_by(f64::total_cmp);
    let idx = (q.clamp(0.0, 1.0) * (sorted.len() - 1) as f64).round() as usize;
    Some(sorted[idx.min(sorted.len() - 1)])
}
