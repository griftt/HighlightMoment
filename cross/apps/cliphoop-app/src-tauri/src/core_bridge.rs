use std::path::{Path, PathBuf};

/// Checks bundled resource dir, `CLIPHOOP_MODELS_DIR`, and dev workspace paths for FP16 ONNX models.
pub fn resolve_models_dir(resource_dir: Option<&Path>) -> Option<PathBuf> {
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Some(res) = resource_dir {
        candidates.push(res.join("models"));
        candidates.push(res.to_path_buf());
    }
    if let Ok(env_dir) = std::env::var("CLIPHOOP_MODELS_DIR") {
        candidates.push(PathBuf::from(env_dir));
    }
    candidates.push(PathBuf::from("cross/models/artifacts"));
    candidates.push(PathBuf::from("../../../models/artifacts"));
    candidates.push(PathBuf::from("../../models/artifacts"));

    candidates
        .into_iter()
        .find(|dir| dir.join("yolo26s_4cls_v2_fp16.onnx").is_file())
}

#[cfg(not(target_os = "android"))]
pub mod desktop {
    use std::collections::BTreeMap;
    use std::io::{BufReader, Read};
    use std::path::{Path, PathBuf};
    use std::process::{Child, ChildStdout, Command, Stdio};
    use std::sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    };
    use std::time::{Duration, Instant};

    use cliphoop_core::{
        AnalysisEvent, CameraMode as CoreCameraMode, CancellationToken, ClipFrameDecoder,
        ClipGroupingInput, DetectionSensitivity, ExecutionProviderKind, FrameSource,
        GoalAnalysisPipeline, GoalVerdict, InferenceConfig, LocalShooterStrategy,
        ObjectDetector, OnnxDetectorOptions, OnnxGoalDetector, PipelineOptions, Point, Rect,
        RimMarkBox,
        SerialShooterGroupingPipeline, ShooterGroupingConfig, ShooterModelPaths,
        VideoAnalysisConfig, VideoAnalysisError, VideoFrame, VideoMetadata,
    };
    use tauri::{AppHandle, Emitter, Manager};

    use crate::ipc::{
        AnalysisProgressEvent, AnalysisStage, CameraMode, ClipVerdict, DetectionMode,
        HighlightClip, PlayerGroup, SessionDetail, StartAnalysisRequest, EVENT_ANALYSIS_PROGRESS,
    };
    use crate::media::locator::{preferred_hwaccel, FfmpegBinaries};
    use crate::media::probe::probe_media;
    use crate::media::types::DEFAULT_FFMPEG_THREADS;
    use crate::state::{AnalysisControl, AppState};

    const PLAYER_PALETTE: [&str; 10] = [
        "#FF8A2B", "#38BDF8", "#34D399", "#F472B6", "#A78BFA", "#FBBF24", "#FB7185", "#2DD4BF",
        "#60A5FA", "#C084FC",
    ];

    fn compute_capped_size(display_w: usize, display_h: usize, max_short_side: Option<usize>) -> (usize, usize) {
        let Some(cap) = max_short_side else {
            return (display_w, display_h);
        };
        let w = display_w as f64;
        let h = display_h as f64;
        let scale = if cap == 720 {
            let (max_w, max_h) = if display_w >= display_h {
                (1280.0, 720.0)
            } else {
                (720.0, 1280.0)
            };
            (max_w / w).min(max_h / h).min(1.0)
        } else {
            (cap as f64 / display_w.min(display_h) as f64).min(1.0)
        };
        let out_w = ((((w * scale) / 2.0).round() as usize) * 2).max(2);
        let out_h = ((((h * scale) / 2.0).round() as usize) * 2).max(2);
        (out_w, out_h)
    }

    pub struct AppFfmpegFrameSource {
        child: Child,
        stdout: BufReader<ChildStdout>,
        metadata: VideoMetadata,
        start_time: f64,
        frame_index: usize,
        frame_bytes: usize,
        prefetched_first: Option<VideoFrame>,
        control: Option<Arc<AnalysisControl>>,
    }

    impl AppFfmpegFrameSource {
        pub fn open(
            binaries: &FfmpegBinaries,
            path: &Path,
            start_time: Option<f64>,
            end_time: Option<f64>,
            rotate180: bool,
            max_short_side: Option<usize>,
            control: Option<Arc<AnalysisControl>>,
        ) -> Result<Self, VideoAnalysisError> {
            if !path.is_file() {
                return Err(VideoAnalysisError::VideoLoadFailed(format!(
                    "video not found: {}",
                    path.display()
                )));
            }
            let probed = probe_media(&binaries.ffprobe, path)
                .map_err(VideoAnalysisError::VideoLoadFailed)?;
            let disp_w = probed.width.max(2) as usize;
            let disp_h = probed.height.max(2) as usize;
            let (out_w, out_h) = compute_capped_size(disp_w, disp_h, max_short_side);
            let start = start_time.unwrap_or(0.0).max(0.0);

            let mut filters = Vec::new();
            let effective_fps = if probed.fps > 32.0 {
                filters.push("fps=30".to_string());
                30.0
            } else if probed.fps > 1.0 {
                probed.fps
            } else {
                30.0
            };
            if out_w != disp_w || out_h != disp_h {
                filters.push(format!("scale={out_w}:{out_h}"));
            }
            if rotate180 {
                filters.push("hflip".to_string());
                filters.push("vflip".to_string());
            }

            let duration_arg = if let Some(end) = end_time {
                let dur = end - start;
                if dur <= 0.0 {
                    return Err(VideoAnalysisError::InvalidTimeRange);
                }
                Some(dur)
            } else {
                None
            };

            let metadata = VideoMetadata {
                width: out_w,
                height: out_h,
                fps: effective_fps,
                duration: probed.duration_sec,
            };
            let frame_bytes = out_w * out_h * 3;
            let threads = DEFAULT_FFMPEG_THREADS.max(1);

            if let Some(hw) = preferred_hwaccel() {
                if let Ok(mut src) = Self::spawn(
                    &binaries.ffmpeg,
                    path,
                    start,
                    duration_arg,
                    &filters,
                    metadata.clone(),
                    frame_bytes,
                    Some(hw),
                    threads,
                    control.clone(),
                ) {
                    if let Ok(Some(first)) = src.read_raw_frame() {
                        src.prefetched_first = Some(first);
                        return Ok(src);
                    }
                }
            }

            Self::spawn(
                &binaries.ffmpeg,
                path,
                start,
                duration_arg,
                &filters,
                metadata,
                frame_bytes,
                None,
                threads,
                control,
            )
        }

        #[allow(clippy::too_many_arguments)]
        fn spawn(
            ffmpeg_bin: &Path,
            path: &Path,
            start: f64,
            duration_arg: Option<f64>,
            filters: &[String],
            metadata: VideoMetadata,
            frame_bytes: usize,
            hwaccel: Option<&str>,
            threads: u32,
            control: Option<Arc<AnalysisControl>>,
        ) -> Result<Self, VideoAnalysisError> {
            let mut cmd = Command::new(ffmpeg_bin);
            cmd.args([
                "-hide_banner",
                "-v",
                "error",
                "-nostdin",
                "-threads",
                &threads.to_string(),
            ]);
            if let Some(hw) = hwaccel {
                cmd.args(["-hwaccel", hw]);
            }
            if start > 0.0 {
                cmd.args(["-ss", &format!("{start:.3}")]);
            }
            cmd.arg("-i").arg(path);
            if let Some(dur) = duration_arg {
                cmd.args(["-t", &format!("{dur:.3}")]);
            }
            if !filters.is_empty() {
                cmd.args(["-vf", &filters.join(",")]);
            }
            cmd.args(["-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"]);
            cmd.stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::null());

            let mut child = cmd.spawn().map_err(|e| {
                VideoAnalysisError::VideoLoadFailed(format!("ffmpeg spawn failed: {e}"))
            })?;
            let stdout = child.stdout.take().ok_or_else(|| {
                VideoAnalysisError::VideoLoadFailed("ffmpeg stdout unavailable".to_string())
            })?;

            Ok(Self {
                child,
                stdout: BufReader::with_capacity(frame_bytes.min(4 * 1024 * 1024), stdout),
                metadata,
                start_time: start,
                frame_index: 0,
                frame_bytes,
                prefetched_first: None,
                control,
            })
        }

        fn read_raw_frame(&mut self) -> Result<Option<VideoFrame>, VideoAnalysisError> {
            let mut buf = vec![0u8; self.frame_bytes];
            let mut read_total = 0usize;
            while read_total < self.frame_bytes {
                match self.stdout.read(&mut buf[read_total..]) {
                    Ok(0) => {
                        if read_total == 0 {
                            return Ok(None);
                        }
                        return Ok(None);
                    }
                    Ok(n) => read_total += n,
                    Err(e) => {
                        return Err(VideoAnalysisError::VideoLoadFailed(format!(
                            "ffmpeg read error: {e}"
                        )))
                    }
                }
            }
            let timestamp = self.start_time + (self.frame_index as f64) / self.metadata.fps;
            self.frame_index += 1;
            Ok(Some(VideoFrame {
                data: buf,
                width: self.metadata.width,
                height: self.metadata.height,
                timestamp,
            }))
        }
    }

    impl FrameSource for AppFfmpegFrameSource {
        fn metadata(&self) -> &VideoMetadata {
            &self.metadata
        }

        fn applied_rotate180(&self) -> bool {
            false
        }

        fn next_frame(&mut self) -> Result<Option<VideoFrame>, VideoAnalysisError> {
            if let Some(ref ctrl) = self.control {
                while ctrl.paused.load(Ordering::SeqCst) && !ctrl.stopped.load(Ordering::SeqCst) {
                    std::thread::sleep(Duration::from_millis(80));
                }
                if ctrl.stopped.load(Ordering::SeqCst) {
                    return Err(VideoAnalysisError::Cancelled);
                }
            }
            if let Some(first) = self.prefetched_first.take() {
                return Ok(Some(first));
            }
            self.read_raw_frame()
        }
    }

    impl Drop for AppFfmpegFrameSource {
        fn drop(&mut self) {
            let _ = self.child.kill();
            let _ = self.child.wait();
        }
    }

    pub struct AppFfmpegClipDecoder {
        binaries: FfmpegBinaries,
    }

    impl AppFfmpegClipDecoder {
        pub fn new(binaries: FfmpegBinaries) -> Self {
            Self { binaries }
        }
    }

    impl ClipFrameDecoder for AppFfmpegClipDecoder {
        fn open_stream(
            &self,
            input: &ClipGroupingInput,
            start_time: Option<f64>,
            end_time: Option<f64>,
            max_short_side: Option<usize>,
        ) -> Result<Box<dyn FrameSource>, VideoAnalysisError> {
            let src = AppFfmpegFrameSource::open(
                &self.binaries,
                Path::new(&input.video_path),
                start_time,
                end_time,
                input.rotate180,
                max_short_side,
                None,
            )?;
            Ok(Box::new(src))
        }
    }

    fn map_camera_mode(mode: CameraMode) -> CoreCameraMode {
        match mode {
            CameraMode::Fixed => CoreCameraMode::Fixed,
            CameraMode::Dynamic => CoreCameraMode::Dynamic,
        }
    }

    fn map_sensitivity(mode: DetectionMode) -> DetectionSensitivity {
        match mode {
            DetectionMode::Strict => DetectionSensitivity::Strict,
            DetectionMode::Balanced => DetectionSensitivity::Balanced,
            DetectionMode::Loose => DetectionSensitivity::HighRecall,
        }
    }

    /// Runs real ONNX goal detection via `cliphoop_core::GoalAnalysisPipeline` on desktop.
    #[allow(clippy::too_many_arguments)]
    pub fn run_real_goal_analysis(
        app_handle: AppHandle,
        binaries: FfmpegBinaries,
        models_dir: PathBuf,
        request: StartAnalysisRequest,
        job_id: String,
        session_id: String,
        control: Arc<AnalysisControl>,
    ) {
        let started = Instant::now();
        let video_total = request.sources.len() as u32;
        let model_path = models_dir.join("yolo26s_4cls_v2_fp16.onnx");

        let _ = app_handle.emit(
            EVENT_ANALYSIS_PROGRESS,
            AnalysisProgressEvent {
                job_id: job_id.clone(),
                session_id: session_id.clone(),
                stage: AnalysisStage::Init,
                progress_pct: 2.0,
                current_fps: 0.0,
                avg_fps: 0.0,
                goals_detected: 0,
                video_index: 1,
                video_total,
                elapsed_sec: 0.0,
                rim_locked: false,
                paused: false,
                log_line: format!(
                    "Loading cliphoop-core ONNX detector: {}",
                    model_path.display()
                ),
            },
        );

        let mut detector = match OnnxGoalDetector::from_file(
            &model_path,
            OnnxDetectorOptions {
                preferred_ep: ExecutionProviderKind::Auto,
                inference_config: InferenceConfig::default(),
                intra_threads: 4,
                ..OnnxDetectorOptions::default()
            },
        ) {
            Ok(d) => d,
            Err(err) => {
                let _ = app_handle.emit(
                    EVENT_ANALYSIS_PROGRESS,
                    AnalysisProgressEvent {
                        job_id,
                        session_id,
                        stage: AnalysisStage::Stopped,
                        progress_pct: 0.0,
                        current_fps: 0.0,
                        avg_fps: 0.0,
                        goals_detected: 0,
                        video_index: 1,
                        video_total,
                        elapsed_sec: started.elapsed().as_secs_f64(),
                        rim_locked: false,
                        paused: false,
                        log_line: format!("ONNX detector load failed: {err}"),
                    },
                );
                return;
            }
        };

        let sensitivity = map_sensitivity(request.detection_mode);
        let cam_mode = map_camera_mode(request.camera_mode);
        let mut analysis_cfg = VideoAnalysisConfig {
            camera_mode: cam_mode,
            sensitivity,
            rotate180: request.rotate_180,
            periodic_recalibration_interval: if cam_mode == CoreCameraMode::Dynamic {
                None
            } else {
                Some(60.0)
            },
            emit_ambiguous_goals: matches!(request.detection_mode, DetectionMode::Loose),
            ..VideoAnalysisConfig::default()
        };

        let manual_rim = if request.manual_rim_boxes.is_empty() {
            None
        } else {
            let mut set = cliphoop_core::RimMarkSet::new();
            for b in &request.manual_rim_boxes {
                set.set(
                    RimMarkBox::new(Rect::new(b.x, b.y, b.width, b.height)),
                    b.frame_index as f64,
                );
            }
            set.merged_box()
        };
        if let Some(mark) = manual_rim {
            analysis_cfg.initial_calibrated_box = Some(mark.rect);
        }

        let mut all_clips: Vec<HighlightClip> = Vec::new();
        let mut clip_counter = 0u32;
        let mut last_rim_locked = manual_rim.is_some();
        let mut last_avg_fps = 0.0f64;

        for (src_idx, src) in request.sources.iter().enumerate() {
            if control.stopped.load(Ordering::SeqCst) {
                let _ = app_handle.emit(
                    EVENT_ANALYSIS_PROGRESS,
                    AnalysisProgressEvent {
                        job_id,
                        session_id,
                        stage: AnalysisStage::Stopped,
                        progress_pct: (src_idx as f64 / video_total.max(1) as f64) * 100.0,
                        current_fps: 0.0,
                        avg_fps: last_avg_fps,
                        goals_detected: clip_counter,
                        video_index: (src_idx + 1) as u32,
                        video_total,
                        elapsed_sec: started.elapsed().as_secs_f64(),
                        rim_locked: last_rim_locked,
                        paused: false,
                        log_line: "Analysis stopped by user".to_string(),
                    },
                );
                return;
            }

            let range_start = (src.range_start_sec > 0.01).then_some(src.range_start_sec);
            let range_end =
                (src.range_end_sec > src.range_start_sec + 0.1).then_some(src.range_end_sec);

            let mut frame_source = match AppFfmpegFrameSource::open(
                &binaries,
                Path::new(&src.path),
                range_start,
                range_end,
                request.rotate_180,
                Some(720),
                Some(Arc::clone(&control)),
            ) {
                Ok(fs) => fs,
                Err(err) => {
                    let _ = app_handle.emit(
                        EVENT_ANALYSIS_PROGRESS,
                        AnalysisProgressEvent {
                            job_id: job_id.clone(),
                            session_id: session_id.clone(),
                            stage: AnalysisStage::Analyz,
                            progress_pct: (src_idx as f64 / video_total.max(1) as f64) * 100.0,
                            current_fps: 0.0,
                            avg_fps: last_avg_fps,
                            goals_detected: clip_counter,
                            video_index: (src_idx + 1) as u32,
                            video_total,
                            elapsed_sec: started.elapsed().as_secs_f64(),
                            rim_locked: last_rim_locked,
                            paused: false,
                            log_line: format!("Skipping {}: {err}", src.file_name),
                        },
                    );
                    continue;
                }
            };

            let cancel_token = CancellationToken::new();
            let cancel_watcher_stop = Arc::new(AtomicBool::new(false));
            let watcher_flag = Arc::clone(&cancel_watcher_stop);
            let ctrl_watch = Arc::clone(&control);
            let tok_watch = cancel_token.clone();
            let watcher = std::thread::spawn(move || {
                while !watcher_flag.load(Ordering::Relaxed) {
                    if ctrl_watch.stopped.load(Ordering::SeqCst) {
                        tok_watch.cancel();
                        break;
                    }
                    std::thread::sleep(Duration::from_millis(60));
                }
            });

            let base_pct = (src_idx as f64 / video_total.max(1) as f64) * 100.0;
            let span_pct = 100.0 / video_total.max(1) as f64;
            let app_cb = app_handle.clone();
            let job_cb = job_id.clone();
            let sess_cb = session_id.clone();
            let vid_idx = (src_idx + 1) as u32;
            let ctrl_cb = Arc::clone(&control);

            let ep_label = detector.active_ep().as_str().to_string();
            let live_goals = Arc::new(std::sync::atomic::AtomicU32::new(clip_counter));
            let live_rim_locked = Arc::new(AtomicBool::new(last_rim_locked));
            let live_goals_ev = Arc::clone(&live_goals);
            let live_rim_ev = Arc::clone(&live_rim_locked);
            let live_goals_prog = Arc::clone(&live_goals);
            let live_rim_prog = Arc::clone(&live_rim_locked);

            let pipe_opts = PipelineOptions {
                config: analysis_cfg.clone(),
                manual_rim_mark: manual_rim,
                cancel_token: Some(cancel_token),
            };

            let run_res = GoalAnalysisPipeline::run(
                &mut frame_source,
                &mut detector,
                pipe_opts,
                |prog| {
                    let overall_pct = (base_pct + prog.progress.clamp(0.0, 1.0) * span_pct).min(99.0);
                    let elapsed = started.elapsed().as_secs_f64();
                    let fps = if elapsed > 0.05 {
                        prog.frames_inferred as f64 / elapsed
                    } else {
                        0.0
                    };
                    let rim_locked = live_rim_prog.load(Ordering::Relaxed);
                    let goals_now = live_goals_prog.load(Ordering::Relaxed);
                    let stage = if rim_locked {
                        AnalysisStage::Analyz
                    } else {
                        AnalysisStage::Calib
                    };
                    let _ = app_cb.emit(
                        EVENT_ANALYSIS_PROGRESS,
                        AnalysisProgressEvent {
                            job_id: job_cb.clone(),
                            session_id: sess_cb.clone(),
                            stage,
                            progress_pct: overall_pct,
                            current_fps: fps,
                            avg_fps: fps,
                            goals_detected: goals_now,
                            video_index: vid_idx,
                            video_total,
                            elapsed_sec: elapsed,
                            rim_locked,
                            paused: ctrl_cb.paused.load(Ordering::SeqCst),
                            log_line: format!(
                                "EP={} | {:.1} FPS | frame {} | goals {}",
                                ep_label,
                                fps,
                                prog.frames_read,
                                goals_now
                            ),
                        },
                    );
                },
                |ev| match ev {
                    AnalysisEvent::Calibrated { .. } => {
                        live_rim_ev.store(true, Ordering::Relaxed);
                    }
                    AnalysisEvent::EventDetected {
                        verdict: GoalVerdict::Made | GoalVerdict::Ambiguous,
                        ..
                    } => {
                        live_goals_ev.fetch_add(1, Ordering::Relaxed);
                    }
                    _ => {}
                },
            );

            cancel_watcher_stop.store(true, Ordering::Relaxed);
            let _ = watcher.join();

            match run_res {
                Ok(out) => {
                    last_rim_locked = out.locked_rim_box.is_some();
                    if out.wall_seconds > 0.0 {
                        last_avg_fps = out.frames_inferred as f64 / out.wall_seconds;
                    }
                    let rim_anchor_x = out
                        .locked_rim_box
                        .map(|r| r.mid_x())
                        .or_else(|| manual_rim.map(|r| r.rect.mid_x()))
                        .unwrap_or(0.5);

                    for ev in out.result.events {
                        let AnalysisEvent::EventDetected {
                            timestamp,
                            verdict,
                            evidence,
                            ..
                        } = ev
                        else {
                            continue;
                        };
                        if verdict == GoalVerdict::Missed {
                            continue;
                        }
                        clip_counter += 1;
                        let is_ambiguous = verdict == GoalVerdict::Ambiguous;
                        let (frames_under_rim, drop_delta) = evidence
                            .as_ref()
                            .map(|e| {
                                (
                                    e.below_zone_frames.unwrap_or(4) as u32,
                                    e.drop_distance.unwrap_or(0.10),
                                )
                            })
                            .unwrap_or((4, 0.10));
                        let confidence = if is_ambiguous { 0.84 } else { 0.94 };

                        all_clips.push(HighlightClip {
                            id: format!("clip_{session_id}_{clip_counter:03}"),
                            session_id: session_id.clone(),
                            index: clip_counter,
                            title: format!("Goal #{clip_counter:02}"),
                            source_file_name: src.file_name.clone(),
                            source_timestamp_sec: timestamp,
                            duration_sec: request.lead_sec + request.trail_sec,
                            lead_sec: request.lead_sec,
                            trail_sec: request.trail_sec,
                            verdict: ClipVerdict::Pending,
                            player_id: None,
                            confidence,
                            frames_under_rim,
                            drop_delta,
                            rim_anchor_x,
                            tags: if is_ambiguous {
                                vec!["Review".to_string()]
                            } else {
                                Vec::new()
                            },
                            manual_override: false,
                            needs_review: is_ambiguous,
                        });
                    }
                }
                Err(VideoAnalysisError::Cancelled) => {
                    let _ = app_handle.emit(
                        EVENT_ANALYSIS_PROGRESS,
                        AnalysisProgressEvent {
                            job_id,
                            session_id,
                            stage: AnalysisStage::Stopped,
                            progress_pct: base_pct,
                            current_fps: 0.0,
                            avg_fps: last_avg_fps,
                            goals_detected: clip_counter,
                            video_index: vid_idx,
                            video_total,
                            elapsed_sec: started.elapsed().as_secs_f64(),
                            rim_locked: last_rim_locked,
                            paused: false,
                            log_line: "Analysis stopped by user".to_string(),
                        },
                    );
                    return;
                }
                Err(err) => {
                    let _ = app_handle.emit(
                        EVENT_ANALYSIS_PROGRESS,
                        AnalysisProgressEvent {
                            job_id: job_id.clone(),
                            session_id: session_id.clone(),
                            stage: AnalysisStage::Analyz,
                            progress_pct: base_pct,
                            current_fps: 0.0,
                            avg_fps: last_avg_fps,
                            goals_detected: clip_counter,
                            video_index: vid_idx,
                            video_total,
                            elapsed_sec: started.elapsed().as_secs_f64(),
                            rim_locked: last_rim_locked,
                            paused: false,
                            log_line: format!("Analysis warning on {}: {err}", src.file_name),
                        },
                    );
                }
            }
        }

        // Persist real detected clips into AppState
        let state = app_handle.state::<AppState>();
        if let Ok(mut guard) = state.sessions.lock() {
            if let Some(session) = guard.iter_mut().find(|s| s.summary.id == session_id) {
                session.clips = all_clips;
                session.players.clear();
                AppState::recompute_summary(session);
            }
        }
        state.persist_snapshot();

        let _ = app_handle.emit(
            EVENT_ANALYSIS_PROGRESS,
            AnalysisProgressEvent {
                job_id,
                session_id,
                stage: AnalysisStage::Done,
                progress_pct: 100.0,
                current_fps: last_avg_fps,
                avg_fps: last_avg_fps,
                goals_detected: clip_counter,
                video_index: video_total,
                video_total,
                elapsed_sec: started.elapsed().as_secs_f64(),
                rim_locked: last_rim_locked,
                paused: false,
                log_line: format!("Analysis complete: {clip_counter} goals detected"),
            },
        );
    }

    /// Runs serial low-memory on-device shooter grouping via `cliphoop_core::SerialShooterGroupingPipeline`,
    /// preserving all clips with `manual_override == true`.
    pub fn run_real_shooter_grouping(
        session: &mut SessionDetail,
        binaries: &FfmpegBinaries,
        models_dir: &Path,
    ) -> Result<bool, String> {
        let model_paths = ShooterModelPaths::from_artifacts_dir(models_dir, true);
        if !model_paths.detector.is_file()
            || !model_paths.pose.is_file()
            || !model_paths.osnet.is_file()
        {
            return Ok(false);
        }

        // Map file_name -> full existing source path
        let mut path_by_name: BTreeMap<String, String> = BTreeMap::new();
        for p in &session.summary.source_paths {
            let path = Path::new(p);
            if path.is_file() {
                if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
                    path_by_name.insert(name.to_string(), p.clone());
                }
            }
        }
        if path_by_name.is_empty() {
            return Ok(false);
        }

        let mut inputs: Vec<ClipGroupingInput> = Vec::new();
        for clip in &session.clips {
            if clip.verdict == ClipVerdict::Excluded {
                continue;
            }
            let Some(full_path) = path_by_name.get(&clip.source_file_name) else {
                continue;
            };
            inputs.push(ClipGroupingInput {
                clip_id: clip.id.clone(),
                video_path: full_path.clone(),
                goal_timestamp_in_clip: Some(clip.source_timestamp_sec),
                source_video_path: Some(full_path.clone()),
                source_goal_timestamp: Some(clip.source_timestamp_sec),
                rotate180: session.summary.rotated_180,
                rim_anchor: Some(Point::new(clip.rim_anchor_x, 0.32)),
            });
        }
        if inputs.is_empty() {
            return Ok(false);
        }

        let cfg = ShooterGroupingConfig {
            local_strategy: LocalShooterStrategy::MaskDebackground,
            ..ShooterGroupingConfig::default()
        };
        let decoder = AppFfmpegClipDecoder::new(binaries.clone());
        let (result, _stats) = SerialShooterGroupingPipeline::run(
            &inputs,
            &model_paths,
            &cfg,
            &decoder,
            ExecutionProviderKind::Auto,
            4,
        )
        .map_err(|e| format!("cliphoop-core shooter grouping failed: {e}"))?;

        // Build/reuse PlayerGroup entries for auto groups while keeping manual players intact.
        let mut group_to_player_id: BTreeMap<String, String> = BTreeMap::new();
        let mut next_slot = session
            .players
            .iter()
            .map(|p| p.slot_number)
            .max()
            .unwrap_or(0);

        for item in &result.items {
            let Some(ref gid) = item.group_id else {
                continue;
            };
            if group_to_player_id.contains_key(gid) {
                continue;
            }
            let pid = format!("pl_{}_{}", session.summary.id, gid);
            if !session.players.iter().any(|p| p.id == pid) {
                next_slot = (next_slot + 1) % 10;
                let slot = if next_slot == 0 { 1 } else { next_slot };
                let color = PLAYER_PALETTE[(slot as usize).saturating_sub(1) % PLAYER_PALETTE.len()];
                session.players.push(PlayerGroup {
                    id: pid.clone(),
                    name: format!("Player #{slot}"),
                    slot_number: slot,
                    accent_color: color.to_string(),
                    clip_count: 0,
                    manual_override: false,
                    needs_review_count: 0,
                });
            }
            group_to_player_id.insert(gid.clone(), pid);
        }

        let result_by_clip: BTreeMap<String, _> = result
            .items
            .into_iter()
            .map(|it| (it.clip_id.clone(), it))
            .collect();

        for clip in &mut session.clips {
            if clip.manual_override {
                continue;
            }
            if let Some(item) = result_by_clip.get(&clip.id) {
                clip.player_id = item
                    .group_id
                    .as_ref()
                    .and_then(|gid| group_to_player_id.get(gid))
                    .cloned();
                clip.needs_review = item.needs_review || clip.player_id.is_none();
            }
        }

        // Remove empty non-manual auto player groups
        let active_pids: std::collections::BTreeSet<String> = session
            .clips
            .iter()
            .filter_map(|c| c.player_id.clone())
            .collect();
        session
            .players
            .retain(|p| p.manual_override || active_pids.contains(&p.id));

        // Ensure unused manual_rect import is not flagged
        let _ = Rect::default();
        AppState::recompute_summary(session);
        Ok(true)
    }
}
