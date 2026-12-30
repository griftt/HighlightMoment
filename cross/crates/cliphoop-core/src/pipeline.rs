use std::collections::BTreeSet;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Instant;

use serde::{Deserialize, Serialize};

use crate::geometry::Rect;
use crate::inference::{ExecutionProviderKind, ObjectDetector};
use crate::logic::AnalysisLogicService;
use crate::models::{
    AnalysisEvent, AnalysisResult, CameraMode, VideoAnalysisConfig, VideoAnalysisError,
};
use crate::rim_mark::RimMarkBox;

/// Borrowed RGB24 video frame view.
#[derive(Debug, Clone, Copy)]
pub struct RgbFrameView<'a> {
    pub width: usize,
    pub height: usize,
    pub data: &'a [u8],
    pub timestamp: f64,
}

/// Owned RGB24 video frame produced by a `FrameSource`.
#[derive(Debug, Clone)]
pub struct VideoFrame {
    pub width: usize,
    pub height: usize,
    pub data: Vec<u8>,
    pub timestamp: f64,
}

impl VideoFrame {
    pub fn as_view(&self) -> RgbFrameView<'_> {
        RgbFrameView {
            width: self.width,
            height: self.height,
            data: &self.data,
            timestamp: self.timestamp,
        }
    }
}

/// Basic metadata reported by a `FrameSource`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VideoMetadata {
    pub width: usize,
    pub height: usize,
    pub fps: f64,
    pub duration: f64,
}

/// Platform-independent frame decoder abstraction (FFmpeg pipe, MediaCodec, AVAssetReader, or test mock).
pub trait FrameSource {
    fn metadata(&self) -> &VideoMetadata;

    /// Returns the next decoded RGB24 frame, or `Ok(None)` at EOF.
    fn next_frame(&mut self) -> Result<Option<VideoFrame>, VideoAnalysisError>;

    /// Returns `true` if the decoder already rotated pixels 180 degrees when `config.rotate180` is enabled.
    fn applied_rotate180(&self) -> bool {
        false
    }
}

/// Cooperative cancellation handle for long-running video analysis.
#[derive(Debug, Clone, Default)]
pub struct CancellationToken {
    cancelled: Arc<AtomicBool>,
}

impl CancellationToken {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::SeqCst);
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::SeqCst)
    }
}

/// Progress snapshot emitted during pipeline execution.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PipelineProgress {
    pub frames_read: usize,
    pub frames_inferred: usize,
    pub timestamp: f64,
    pub progress: f64,
}

/// Options for running `GoalAnalysisPipeline`.
#[derive(Debug, Clone, Default)]
pub struct PipelineOptions {
    pub config: VideoAnalysisConfig,
    /// Optional manual rim mark; when set, overrides `config.initial_calibrated_box`.
    pub manual_rim_mark: Option<RimMarkBox>,
    pub cancel_token: Option<CancellationToken>,
}

/// Complete output of a `GoalAnalysisPipeline` run.
#[derive(Debug, Clone)]
pub struct PipelineOutput {
    pub result: AnalysisResult,
    pub locked_rim_box: Option<Rect>,
    pub frames_read: usize,
    pub frames_inferred: usize,
    pub wall_seconds: f64,
    pub active_ep: ExecutionProviderKind,
}

/// End-to-end goal analysis pipeline aligned with `VideoAnalysisService.performAnalysis`:
/// - `frameSkip=3` adaptive PTS sampling (~10Hz steady / ~30Hz active rim window)
/// - Fixed-camera 30-frame calibration + 60s periodic silent recalibration + distant auto-ROI
/// - Dynamic-camera 3-frame fast lock + per-frame hoop/rim tracking
/// - 180-degree coordinate flip (when not already rotated by the decoder)
/// - Manual `RimMarkBox` pre-lock, progress callback, and cancellation token.
pub struct GoalAnalysisPipeline;

impl GoalAnalysisPipeline {
    pub fn run<S, D, P, E>(
        source: &mut S,
        detector: &mut D,
        mut options: PipelineOptions,
        mut on_progress: P,
        mut on_event: E,
    ) -> Result<PipelineOutput, VideoAnalysisError>
    where
        S: FrameSource,
        D: ObjectDetector,
        P: FnMut(PipelineProgress),
        E: FnMut(&AnalysisEvent),
    {
        if let Some(mark) = options.manual_rim_mark {
            if mark.is_usable() {
                options.config.initial_calibrated_box = Some(mark.rect);
            }
        }

        let meta = source.metadata().clone();
        let start_time = options.config.start_time.unwrap_or(0.0);
        let end_time = options
            .config
            .end_time
            .unwrap_or(if meta.duration > 0.0 {
                meta.duration
            } else {
                f64::INFINITY
            });
        if start_time < 0.0 || end_time <= start_time {
            return Err(VideoAnalysisError::InvalidTimeRange);
        }

        let oriented_aspect = (meta.width.max(1) as f64 / meta.height.max(1) as f64).max(0.25);
        let config = options.config;
        let mut logic = AnalysisLogicService::new(config.clone());

        let all_labels: BTreeSet<String> = config
            .target_labels
            .iter()
            .chain(config.hoop_fallback_labels.iter())
            .chain(config.object_labels.iter())
            .map(|s| s.to_lowercase())
            .collect();
        let ball_only_labels: BTreeSet<String> = config
            .object_labels
            .iter()
            .map(|s| s.to_lowercase())
            .collect();

        let mut active_roi: Option<Rect> = None;
        let mut active_label_filter: Option<BTreeSet<String>> = None;
        let mut events: Vec<AnalysisEvent> = Vec::new();

        if let Some(preset_box) = logic.locked_rim_box() {
            if config.camera_mode == CameraMode::Fixed {
                active_label_filter = Some(ball_only_labels.clone());
                if AnalysisLogicService::should_apply_locked_rim_roi(
                    preset_box,
                    oriented_aspect,
                    config.enable_locked_rim_roi,
                ) {
                    active_roi = Some(AnalysisLogicService::compute_locked_rim_roi(
                        preset_box,
                        oriented_aspect,
                    ));
                }
            }
            let ev = AnalysisEvent::Calibrated {
                box_rect: preset_box,
            };
            on_event(&ev);
            events.push(ev);
        }

        let sparse_interval = ((config.frame_skip.max(1) as f64) / 30.0 - 0.004).max(0.0);
        let dense_interval = 1.0 / 32.0;
        let total_duration = if end_time.is_finite() {
            (end_time - start_time).max(0.001)
        } else {
            meta.duration.max(0.001)
        };

        let wall_start = Instant::now();
        let mut frames_read = 0usize;
        let mut frames_inferred = 0usize;
        let mut last_infer_ts = -100.0_f64;
        let mut last_rim_check_time = start_time;
        let mut last_seen_ts = start_time;
        let need_coord_flip = config.rotate180 && !source.applied_rotate180();

        while let Some(frame) = source.next_frame()? {
            if options
                .cancel_token
                .as_ref()
                .is_some_and(CancellationToken::is_cancelled)
            {
                return Err(VideoAnalysisError::Cancelled);
            }

            let ts = frame.timestamp;
            if ts < start_time {
                continue;
            }
            if ts > end_time {
                break;
            }
            frames_read += 1;
            last_seen_ts = ts;

            let required_interval = if !logic.is_calibrated() || logic.should_use_dense_sampling() {
                dense_interval
            } else {
                sparse_interval
            };
            if ts >= last_infer_ts && (ts - last_infer_ts) < required_interval {
                continue;
            }
            last_infer_ts = ts;

            let due_for_periodic_check = if config.camera_mode == CameraMode::Fixed
                && logic.is_calibrated()
            {
                if let Some(interval) = config.periodic_recalibration_interval.filter(|&i| i > 0.0)
                {
                    let wait = if logic.needs_followup_rim_check() {
                        2.0
                    } else {
                        interval
                    };
                    (ts - last_rim_check_time) >= wait
                } else {
                    false
                }
            } else {
                false
            };

            let infer_roi = if due_for_periodic_check {
                None
            } else {
                active_roi
            };
            let infer_filter = if due_for_periodic_check {
                Some(&all_labels)
            } else {
                active_label_filter.as_ref()
            };

            let view = frame.as_view();
            let raw_objects = detector.detect(&view, infer_roi, infer_filter)?;
            frames_inferred += 1;

            let objects = if need_coord_flip {
                logic.normalize_detections(&raw_objects)
            } else {
                raw_objects
            };

            if due_for_periodic_check {
                last_rim_check_time = ts;
                let prev_rim = logic.locked_rim_box();
                logic.check_periodic_rim_recalibration(&objects, ts);
                if let Some(updated_rim) = logic.locked_rim_box() {
                    if AnalysisLogicService::should_apply_locked_rim_roi(
                        updated_rim,
                        oriented_aspect,
                        config.enable_locked_rim_roi,
                    ) {
                        active_roi = Some(AnalysisLogicService::compute_locked_rim_roi(
                            updated_rim,
                            oriented_aspect,
                        ));
                    }
                    if prev_rim != Some(updated_rim) {
                        let ev = AnalysisEvent::Calibrated {
                            box_rect: updated_rim,
                        };
                        on_event(&ev);
                        events.push(ev);
                    }
                }
            }

            let event = logic.process_frame(&objects, ts);
            if config.camera_mode == CameraMode::Dynamic && logic.did_snap_dynamic_rim() {
                if let Some(snapped_box) = logic.locked_rim_box() {
                    let ev = AnalysisEvent::Calibrated {
                        box_rect: snapped_box,
                    };
                    on_event(&ev);
                    events.push(ev);
                }
            }

            if let Some(ev) = event {
                if let AnalysisEvent::Calibrated { box_rect } = &ev {
                    if config.camera_mode == CameraMode::Fixed {
                        active_label_filter = Some(ball_only_labels.clone());
                        if AnalysisLogicService::should_apply_locked_rim_roi(
                            *box_rect,
                            oriented_aspect,
                            config.enable_locked_rim_roi,
                        ) {
                            active_roi = Some(AnalysisLogicService::compute_locked_rim_roi(
                                *box_rect,
                                oriented_aspect,
                            ));
                        }
                    }
                }
                on_event(&ev);
                events.push(ev);
            }

            if frames_inferred % 15 == 0 {
                let rel = (ts - start_time).max(0.0);
                let progress = ((rel / total_duration) * 0.96).clamp(0.0, 0.96);
                on_progress(PipelineProgress {
                    frames_read,
                    frames_inferred,
                    timestamp: ts,
                    progress,
                });
            }
        }

        let flush_ts = if end_time.is_finite() {
            end_time.min(last_seen_ts + 0.05)
        } else {
            last_seen_ts
        };
        if let Some(ev) = logic.flush_pending_goal(flush_ts) {
            on_event(&ev);
            events.push(ev);
        }

        let wall_seconds = wall_start.elapsed().as_secs_f64();
        on_progress(PipelineProgress {
            frames_read,
            frames_inferred,
            timestamp: last_seen_ts,
            progress: 1.0,
        });

        Ok(PipelineOutput {
            result: AnalysisResult {
                events,
                total_frames: frames_inferred,
                duration: wall_seconds,
            },
            locked_rim_box: logic.locked_rim_box(),
            frames_read,
            frames_inferred,
            wall_seconds,
            active_ep: detector.active_ep(),
        })
    }
}
