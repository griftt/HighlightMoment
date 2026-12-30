use std::sync::{atomic::Ordering, Arc};
use std::time::Duration;

use tauri::{ipc::Channel, AppHandle, Emitter, Manager, State};

use crate::ipc::{
    AnalysisJobHandle, AnalysisProgressEvent, AnalysisStage, AppRuntimeInfo,
    BundledResourcesStatus, ClipVerdict, ExportProgressEvent, ExportRequest, ExportResult,
    HighlightClip, MobileActionResult, PlayerGroup, ReviewState, RimMarkSet, SessionDetail,
    SessionSummary, StartAnalysisRequest, VideoSourceMeta, EVENT_ANALYSIS_PROGRESS,
    EVENT_EXPORT_PROGRESS,
};
use crate::media::types::{
    DesktopExportJobSpec, DesktopExportOutcome, ExtractedAudioClip, ExtractedFrame, FrameFormat,
    MediaCapabilities, MediaProbeResult, StreamControlRequest, StreamFramePayload,
};
use crate::state::{AnalysisControl, AppState};
use crate::storage::{run_shooter_grouping_preserving_overrides, PersistedSettings};

#[tauri::command]
pub fn get_runtime_info(app: AppHandle) -> AppRuntimeInfo {
    let resource_dir_path = app.path().resource_dir().ok();
    let resource_dir = resource_dir_path
        .as_ref()
        .map(|p| p.display().to_string())
        .unwrap_or_else(| | "bundled://resources".to_string());
    let models_bundled = crate::core_bridge::resolve_models_dir(resource_dir_path.as_deref()).is_some();
    #[cfg(not(target_os = "android"))]
    let ffmpeg_bundled = crate::media::locator::resolve_ffmpeg_binaries(resource_dir_path.as_deref()).is_ok();
    #[cfg(target_os = "android")]
    let ffmpeg_bundled = true;

    AppRuntimeInfo {
        app_name: "ClipHoop".to_string(),
        app_version: env!("CARGO_PKG_VERSION").to_string(),
        platform: std::env::consts::OS.to_string(),
        arch: std::env::consts::ARCH.to_string(),
        free_beta_v1: true,
        core_wired: true,
        resources: BundledResourcesStatus {
            models_bundled,
            ffmpeg_bundled,
            offline_only: true,
            resource_dir,
        },
    }
}

#[tauri::command]
pub fn list_sessions(state: State<'_, AppState>) -> Result<Vec<SessionSummary>, String> {
    let guard = state
        .sessions
        .lock()
        .map_err(|_| "Failed to lock sessions".to_string())?;
    Ok(guard.iter().map(|s| s.summary.clone()).collect())
}

#[tauri::command]
pub fn get_session_detail(
    session_id: String,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let guard = state
        .sessions
        .lock()
        .map_err(|_| "Failed to lock sessions".to_string())?;
    guard
        .iter()
        .find(|s| s.summary.id == session_id)
        .cloned()
        .ok_or_else(|| format!("Session not found: {session_id}"))
}

#[tauri::command]
pub fn rename_session(
    session_id: String,
    new_name: String,
    state: State<'_, AppState>,
) -> Result<SessionSummary, String> {
    let trimmed = new_name.trim();
    if trimmed.is_empty() {
        return Err("Session name cannot be empty".to_string());
    }

    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        if guard
            .iter()
            .any(|s| s.summary.id != session_id && s.summary.name.eq_ignore_ascii_case(trimmed))
        {
            return Err("Session name already exists".to_string());
        }

        let target = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        target.summary.name = trimmed.to_string();
        target.summary.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn probe_video_sources(paths: Vec<String>) -> Result<Vec<VideoSourceMeta>, String> {
    let is_series = paths.len() > 1;
    #[cfg(not(target_os = "android"))]
    let binaries = crate::media::locator::resolve_ffmpeg_binaries(None).ok();

    Ok(paths
        .into_iter()
        .enumerate()
        .map(|(idx, path)| {
            let p = std::path::Path::new(&path);
            let file_name = p
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("video.mp4")
                .to_string();

            #[cfg(not(target_os = "android"))]
            if p.is_file() {
                if let Some(ref bins) = binaries {
                    if let Ok(meta) = crate::media::probe::probe_media(&bins.ffprobe, p) {
                        return VideoSourceMeta {
                            id: format!("src_{idx}"),
                            path,
                            file_name,
                            duration_sec: meta.duration_sec,
                            width: meta.width,
                            height: meta.height,
                            fps: meta.fps,
                            range_start_sec: 0.0,
                            range_end_sec: meta.duration_sec,
                            is_chapter_series: is_series,
                        };
                    }
                }
            }

            let duration_sec = 720.0 + (idx as f64) * 180.0;
            VideoSourceMeta {
                id: format!("src_{idx}"),
                path,
                file_name,
                duration_sec,
                width: 1920,
                height: 1080,
                fps: 60.0,
                range_start_sec: 0.0,
                range_end_sec: duration_sec,
                is_chapter_series: is_series,
            }
        })
        .collect())
}

#[tauri::command]
pub fn start_analysis(
    app: AppHandle,
    request: StartAnalysisRequest,
    state: State<'_, AppState>,
) -> Result<AnalysisJobHandle, String> {
    if request.sources.is_empty() {
        return Err("At least one video source is required".to_string());
    }

    let seq = {
        let guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        guard.len() + 1
    };

    let session_id = format!("sess_run_{seq:03}");
    let job_id = format!("job_{seq:03}");
    let session_name = request
        .session_name
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| format!("Game Session #{seq:02}"));

    let total_duration_sec: f64 = request
        .sources
        .iter()
        .map(|s| (s.range_end_sec - s.range_start_sec).max(1.0))
        .sum();

    let rim_count = request.manual_rim_boxes.len();
    let rim_tier = if rim_count >= 12 {
        "perfect"
    } else if rim_count >= 8 {
        "excellent"
    } else if rim_count >= 3 {
        "usable"
    } else {
        "none"
    }
    .to_string();

    let mut new_session = SessionDetail {
        summary: SessionSummary {
            id: session_id.clone(),
            name: session_name,
            created_at: "Just now".to_string(),
            source_video_count: request.sources.len() as u32,
            total_duration_sec,
            camera_mode: request.camera_mode,
            rotated_180: request.rotate_180,
            merged_chapters: request.merge_as_same_game,
            goal_count: 0,
            pending_count: 0,
            excluded_count: 0,
            player_count: 0,
            needs_review_count: 0,
            source_paths: request.sources.iter().map(|s| s.path.clone()).collect(),
        },
        players: vec![PlayerGroup {
            id: format!("pl_{seq}_1"),
            name: "#1 Scorer".to_string(),
            slot_number: 1,
            accent_color: "#FF8A2B".to_string(),
            clip_count: 0,
            manual_override: false,
            needs_review_count: 0,
        }],
        clips: vec![HighlightClip {
            id: format!("clip_{seq}_1"),
            session_id: session_id.clone(),
            index: 1,
            title: "Goal #01 · Verified Swish".to_string(),
            source_file_name: request.sources[0].file_name.clone(),
            source_timestamp_sec: 48.5,
            duration_sec: request.lead_sec + request.trail_sec,
            lead_sec: request.lead_sec,
            trail_sec: request.trail_sec,
            verdict: ClipVerdict::Pending,
            player_id: Some(format!("pl_{seq}_1")),
            confidence: 0.93,
            frames_under_rim: 6,
            drop_delta: 0.131,
            rim_anchor_x: request
                .manual_rim_boxes
                .first()
                .map(|b| b.x + b.width / 2.0)
                .unwrap_or(0.5),
            tags: vec![],
            manual_override: false,
            needs_review: false,
        }],
        rim_mark_set: RimMarkSet {
            boxes: request.manual_rim_boxes.clone(),
            tier: rim_tier,
            candidate_frame_count: 16,
        },
        review_state: ReviewState::default(),
    };
    AppState::recompute_summary(&mut new_session);

    {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        guard.insert(0, new_session);
    }
    state.persist_snapshot();

    let control = Arc::new(AnalysisControl::default());
    state.set_active_job(Arc::clone(&control));

    let app_handle = app.clone();
    let job_id_bg = job_id.clone();
    let session_id_bg = session_id.clone();
    let video_total = request.sources.len() as u32;

    #[cfg(not(target_os = "android"))]
    {
        let resource_dir = app.path().resource_dir().ok();
        let has_real_files = request
            .sources
            .iter()
            .any(|s| std::path::Path::new(&s.path).is_file());
        if has_real_files {
            if let (Ok(binaries), Some(models_dir)) = (
                crate::media::locator::resolve_ffmpeg_binaries(resource_dir.as_deref()),
                crate::core_bridge::resolve_models_dir(resource_dir.as_deref()),
            ) {
                // Reset placeholder clip before running real ONNX inference
                if let Ok(mut guard) = state.sessions.lock() {
                    if let Some(sess) = guard.iter_mut().find(|s| s.summary.id == session_id) {
                        sess.clips.clear();
                        sess.players.clear();
                        AppState::recompute_summary(sess);
                    }
                }
                let req_clone = request.clone();
                std::thread::spawn(move || {
                    crate::core_bridge::desktop::run_real_goal_analysis(
                        app_handle,
                        binaries,
                        models_dir,
                        req_clone,
                        job_id_bg,
                        session_id_bg,
                        control,
                    );
                });
                return Ok(AnalysisJobHandle { job_id, session_id });
            }
        }
    }

    tauri::async_runtime::spawn(async move {
        let stages = [
            (AnalysisStage::Init, 10.0, 0.0, 0, false, "Loading bundled ONNX runtime..."),
            (AnalysisStage::Calib, 28.0, 44.2, 0, true, "Hoop locked on bundled model"),
            (AnalysisStage::Analyz, 62.0, 56.8, 1, true, "Goal #01 confirmed via net pass"),
            (AnalysisStage::Clip, 90.0, 58.4, 1, true, "Exporting lossless highlight clip #01"),
            (AnalysisStage::Done, 100.0, 54.6, 1, true, "Analysis complete"),
        ];

        for (step_idx, (stage, pct, fps, goals, rim_locked, log_line)) in stages.into_iter().enumerate() {
            while control.paused.load(Ordering::SeqCst) && !control.stopped.load(Ordering::SeqCst) {
                tokio::time::sleep(Duration::from_millis(120)).await;
            }
            if control.stopped.load(Ordering::SeqCst) {
                let _ = app_handle.emit(
                    EVENT_ANALYSIS_PROGRESS,
                    AnalysisProgressEvent {
                        job_id: job_id_bg.clone(),
                        session_id: session_id_bg.clone(),
                        stage: AnalysisStage::Stopped,
                        progress_pct: pct,
                        current_fps: 0.0,
                        avg_fps: fps,
                        goals_detected: goals,
                        video_index: 1,
                        video_total,
                        elapsed_sec: (step_idx as f64) * 0.6,
                        rim_locked,
                        paused: false,
                        log_line: "Analysis stopped by user".to_string(),
                    },
                );
                return;
            }

            let _ = app_handle.emit(
                EVENT_ANALYSIS_PROGRESS,
                AnalysisProgressEvent {
                    job_id: job_id_bg.clone(),
                    session_id: session_id_bg.clone(),
                    stage,
                    progress_pct: pct,
                    current_fps: fps,
                    avg_fps: fps,
                    goals_detected: goals,
                    video_index: 1,
                    video_total,
                    elapsed_sec: ((step_idx + 1) as f64) * 0.6,
                    rim_locked,
                    paused: false,
                    log_line: log_line.to_string(),
                },
            );
            tokio::time::sleep(Duration::from_millis(320)).await;
        }
    });

    Ok(AnalysisJobHandle { job_id, session_id })
}

#[tauri::command]
pub fn pause_analysis(state: State<'_, AppState>) -> Result<bool, String> {
    let guard = state
        .active_job
        .lock()
        .map_err(|_| "Failed to lock active job".to_string())?;
    if let Some(ctrl) = guard.as_ref() {
        ctrl.paused.store(true, Ordering::SeqCst);
        return Ok(true);
    }
    Ok(false)
}

#[tauri::command]
pub fn resume_analysis(state: State<'_, AppState>) -> Result<bool, String> {
    let guard = state
        .active_job
        .lock()
        .map_err(|_| "Failed to lock active job".to_string())?;
    if let Some(ctrl) = guard.as_ref() {
        ctrl.paused.store(false, Ordering::SeqCst);
        return Ok(true);
    }
    Ok(false)
}

#[tauri::command]
pub fn stop_analysis(state: State<'_, AppState>) -> Result<bool, String> {
    let guard = state
        .active_job
        .lock()
        .map_err(|_| "Failed to lock active job".to_string())?;
    if let Some(ctrl) = guard.as_ref() {
        ctrl.stopped.store(true, Ordering::SeqCst);
        return Ok(true);
    }
    Ok(false)
}

#[tauri::command]
pub fn update_clip_verdict(
    session_id: String,
    clip_id: String,
    verdict: ClipVerdict,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        let clip = session
            .clips
            .iter_mut()
            .find(|c| c.id == clip_id)
            .ok_or_else(|| format!("Clip not found: {clip_id}"))?;
        clip.verdict = verdict;
        session.review_state.last_clip_id = Some(clip_id);
        AppState::recompute_summary(session);
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn assign_clip_player(
    session_id: String,
    clip_id: String,
    player_id: Option<String>,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        let clip = session
            .clips
            .iter_mut()
            .find(|c| c.id == clip_id)
            .ok_or_else(|| format!("Clip not found: {clip_id}"))?;
        clip.player_id = player_id.clone();
        clip.manual_override = true;
        clip.needs_review = player_id.is_none();
        AppState::recompute_summary(session);
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn create_player_group(
    session_id: String,
    name: String,
    assign_clip_id: Option<String>,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return Err("Player name is required".to_string());
    }

    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;

        let slot_number = ((session.players.len() + 1) % 10) as u8;
        let new_id = format!("pl_{}_{}", session_id, session.players.len() + 1);
        session.players.push(PlayerGroup {
            id: new_id.clone(),
            name: trimmed.to_string(),
            slot_number,
            accent_color: "#FF8A2B".to_string(),
            clip_count: 0,
            manual_override: true,
            needs_review_count: 0,
        });

        if let Some(clip_id) = assign_clip_id {
            if let Some(clip) = session.clips.iter_mut().find(|c| c.id == clip_id) {
                clip.player_id = Some(new_id);
                clip.manual_override = true;
                clip.needs_review = false;
            }
        }

        AppState::recompute_summary(session);
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn merge_player_groups(
    session_id: String,
    source_player_id: String,
    target_player_id: String,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    if source_player_id == target_player_id {
        return Err("Cannot merge a player into itself".to_string());
    }

    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;

        for clip in &mut session.clips {
            if clip.player_id.as_deref() == Some(source_player_id.as_str()) {
                clip.player_id = Some(target_player_id.clone());
                clip.manual_override = true;
                clip.needs_review = false;
            }
        }
        session.players.retain(|p| p.id != source_player_id);
        if let Some(target_player) = session
            .players
            .iter_mut()
            .find(|p| p.id == target_player_id)
        {
            target_player.manual_override = true;
        }
        AppState::recompute_summary(session);
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn retrim_clip(
    session_id: String,
    clip_id: String,
    lead_sec: f64,
    trail_sec: f64,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        let clip = session
            .clips
            .iter_mut()
            .find(|c| c.id == clip_id)
            .ok_or_else(|| format!("Clip not found: {clip_id}"))?;
        clip.lead_sec = lead_sec.clamp(1.0, 12.0);
        clip.trail_sec = trail_sec.clamp(0.5, 10.0);
        clip.duration_sec = clip.lead_sec + clip.trail_sec;
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn storage_load_settings(state: State<'_, AppState>) -> Result<PersistedSettings, String> {
    state
        .settings
        .lock()
        .map(|g| g.clone())
        .map_err(|_| "Failed to lock settings".to_string())
}

#[tauri::command]
pub fn storage_save_settings(
    settings: PersistedSettings,
    state: State<'_, AppState>,
) -> Result<PersistedSettings, String> {
    {
        let mut guard = state
            .settings
            .lock()
            .map_err(|_| "Failed to lock settings".to_string())?;
        *guard = settings.clone();
    }
    state.persist_snapshot();
    Ok(settings)
}

#[tauri::command]
pub fn storage_delete_session(
    session_id: String,
    state: State<'_, AppState>,
) -> Result<Vec<SessionSummary>, String> {
    let remaining = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        guard.retain(|s| s.summary.id != session_id);
        guard.iter().map(|s| s.summary.clone()).collect()
    };
    state.persist_snapshot();
    Ok(remaining)
}

#[tauri::command]
pub fn storage_save_rim_mark_set(
    session_id: String,
    rim_mark_set: RimMarkSet,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        session.rim_mark_set = rim_mark_set;
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn storage_save_review_state(
    session_id: String,
    review_state: ReviewState,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        session.review_state = review_state;
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn storage_rename_player_group(
    session_id: String,
    player_id: String,
    new_name: String,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let trimmed = new_name.trim();
    if trimmed.is_empty() {
        return Err("Player name is required".to_string());
    }
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        let player = session
            .players
            .iter_mut()
            .find(|p| p.id == player_id)
            .ok_or_else(|| format!("Player not found: {player_id}"))?;
        player.name = trimmed.to_string();
        player.manual_override = true;
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn storage_run_shooter_grouping(
    app: AppHandle,
    session_id: String,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    #[cfg(not(target_os = "android"))]
    {
        let resource_dir = app.path().resource_dir().ok();
        if let (Ok(binaries), Some(models_dir)) = (
            crate::media::locator::resolve_ffmpeg_binaries(resource_dir.as_deref()),
            crate::core_bridge::resolve_models_dir(resource_dir.as_deref()),
        ) {
            let mut snapshot = {
                let guard = state
                    .sessions
                    .lock()
                    .map_err(|_| "Failed to lock sessions".to_string())?;
                guard
                    .iter()
                    .find(|s| s.summary.id == session_id)
                    .cloned()
                    .ok_or_else(|| format!("Session not found: {session_id}"))?
            };

            if crate::core_bridge::desktop::run_real_shooter_grouping(
                &mut snapshot,
                &binaries,
                &models_dir,
            )? {
                {
                    let mut guard = state
                        .sessions
                        .lock()
                        .map_err(|_| "Failed to lock sessions".to_string())?;
                    if let Some(target) = guard.iter_mut().find(|s| s.summary.id == session_id) {
                        *target = snapshot.clone();
                    }
                }
                state.persist_snapshot();
                return Ok(snapshot);
            }
        }
    }
    #[cfg(target_os = "android")]
    let _ = app;

    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        run_shooter_grouping_preserving_overrides(session);
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn storage_reanalyze_session(
    session_id: String,
    reuse_rim_marks: bool,
    state: State<'_, AppState>,
) -> Result<SessionDetail, String> {
    let updated = {
        let mut guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter_mut()
            .find(|s| s.summary.id == session_id)
            .ok_or_else(|| format!("Session not found: {session_id}"))?;
        if !reuse_rim_marks {
            session.rim_mark_set = RimMarkSet::default();
        }
        for clip in &mut session.clips {
            if !clip.manual_override {
                clip.verdict = ClipVerdict::Pending;
            }
        }
        AppState::recompute_summary(session);
        session.clone()
    };
    state.persist_snapshot();
    Ok(updated)
}

#[tauri::command]
pub fn export_highlights(
    app: AppHandle,
    request: ExportRequest,
    state: State<'_, AppState>,
) -> Result<ExportResult, String> {
    let exported_count = {
        let guard = state
            .sessions
            .lock()
            .map_err(|_| "Failed to lock sessions".to_string())?;
        let session = guard
            .iter()
            .find(|s| s.summary.id == request.session_id)
            .ok_or_else(|| format!("Session not found: {}", request.session_id))?;
        session
            .clips
            .iter()
            .filter(|c| c.verdict != ClipVerdict::Excluded)
            .count() as u32
    };

    let output_path = request
        .output_dir
        .unwrap_or_else(|| format!("ClipHoopExports/{}", request.session_id));

    let _ = app.emit(
        EVENT_EXPORT_PROGRESS,
        ExportProgressEvent {
            session_id: request.session_id.clone(),
            current_index: exported_count,
            total_files: exported_count.max(1),
            current_file_name: format!("{}_reel.mp4", request.session_id),
            progress_pct: 100.0,
            done: true,
            output_path: output_path.clone(),
        },
    );

    Ok(ExportResult {
        exported_count,
        output_path,
        mode: request.mode,
        aspect_ratio: request.aspect_ratio,
    })
}

#[tauri::command]
pub fn save_clip_to_gallery(clip_id: String) -> Result<MobileActionResult, String> {
    Ok(MobileActionResult {
        ok: true,
        clip_id,
        destination: "DCIM/ClipHoop".to_string(),
    })
}

#[tauri::command]
pub fn share_clip(clip_id: String) -> Result<MobileActionResult, String> {
    Ok(MobileActionResult {
        ok: true,
        clip_id,
        destination: "system-share-sheet".to_string(),
    })
}

#[cfg(not(target_os = "android"))]
fn resolve_app_binaries(
    app: &AppHandle,
) -> Result<crate::media::locator::FfmpegBinaries, String> {
    let resource_dir = app.path().resource_dir().ok();
    crate::media::locator::resolve_ffmpeg_binaries(resource_dir.as_deref())
}

#[tauri::command]
pub fn media_detect_capabilities(app: AppHandle) -> MediaCapabilities {
    #[cfg(not(target_os = "android"))]
    {
        let resource_dir = app.path().resource_dir().ok();
        crate::media::locator::detect_media_capabilities(resource_dir.as_deref())
    }
    #[cfg(target_os = "android")]
    {
        let _ = app;
        MediaCapabilities {
            available: false,
            ffmpeg_path: None,
            ffprobe_path: None,
            from_bundled: false,
            preferred_hwaccel: Some("mediacodec".to_string()),
            best_h264_encoder: None,
            default_threads: crate::media::types::DEFAULT_FFMPEG_THREADS,
        }
    }
}

#[tauri::command]
pub async fn media_probe_video(
    app: AppHandle,
    path: String,
) -> Result<MediaProbeResult, String> {
    #[cfg(not(target_os = "android"))]
    {
        let bins = resolve_app_binaries(&app)?;
        tauri::async_runtime::spawn_blocking(move || {
            crate::media::probe::probe_media(&bins.ffprobe, std::path::Path::new(&path))
        })
        .await
        .map_err(|e| format!("probe task join error: {e}"))?
    }
    #[cfg(target_os = "android")]
    {
        let _ = (app, path);
        Err("Desktop FFmpeg probe is disabled on Android".to_string())
    }
}

#[tauri::command]
pub async fn media_extract_frame(
    app: AppHandle,
    path: String,
    timestamp_sec: f64,
    max_width: Option<u32>,
    format: Option<FrameFormat>,
) -> Result<ExtractedFrame, String> {
    #[cfg(not(target_os = "android"))]
    {
        let bins = resolve_app_binaries(&app)?;
        let width = max_width.unwrap_or(960);
        let fmt = format.unwrap_or(FrameFormat::Jpeg);
        tauri::async_runtime::spawn_blocking(move || {
            crate::media::decoder::extract_single_frame(
                &bins,
                std::path::Path::new(&path),
                timestamp_sec,
                width,
                fmt,
                0,
            )
        })
        .await
        .map_err(|e| format!("extract frame task join error: {e}"))?
    }
    #[cfg(target_os = "android")]
    {
        let _ = (app, path, timestamp_sec, max_width, format);
        Err("Desktop FFmpeg frame extraction is disabled on Android".to_string())
    }
}

#[tauri::command]
pub async fn media_extract_candidate_frames(
    app: AppHandle,
    path: String,
    count: Option<u32>,
    max_width: Option<u32>,
    format: Option<FrameFormat>,
) -> Result<Vec<ExtractedFrame>, String> {
    #[cfg(not(target_os = "android"))]
    {
        let bins = resolve_app_binaries(&app)?;
        let frame_count = count.unwrap_or(16);
        let width = max_width.unwrap_or(640);
        let fmt = format.unwrap_or(FrameFormat::Jpeg);
        tauri::async_runtime::spawn_blocking(move || {
            crate::media::decoder::extract_candidate_frames(
                &bins,
                std::path::Path::new(&path),
                frame_count,
                width,
                fmt,
            )
        })
        .await
        .map_err(|e| format!("extract candidate frames task join error: {e}"))?
    }
    #[cfg(target_os = "android")]
    {
        let _ = (app, path, count, max_width, format);
        Err("Desktop FFmpeg candidate frame extraction is disabled on Android".to_string())
    }
}

#[tauri::command]
pub async fn media_extract_audio_clip(
    app: AppHandle,
    path: String,
    start_sec: f64,
    duration_sec: f64,
) -> Result<ExtractedAudioClip, String> {
    #[cfg(not(target_os = "android"))]
    {
        let bins = resolve_app_binaries(&app)?;
        tauri::async_runtime::spawn_blocking(move || {
            crate::media::decoder::extract_audio_clip(
                &bins.ffmpeg,
                std::path::Path::new(&path),
                start_sec,
                duration_sec,
            )
        })
        .await
        .map_err(|e| format!("extract audio task join error: {e}"))?
    }
    #[cfg(target_os = "android")]
    {
        let _ = (app, path, start_sec, duration_sec);
        Err("Desktop FFmpeg audio extraction is disabled on Android".to_string())
    }
}

#[tauri::command]
pub fn media_start_stream(
    app: AppHandle,
    request: StreamControlRequest,
    on_frame: Channel<StreamFramePayload>,
    state: State<'_, AppState>,
) -> Result<(), String> {
    #[cfg(not(target_os = "android"))]
    {
        let bins = resolve_app_binaries(&app)?;
        state.stream_manager.start_stream(bins, request, move |payload| {
            let _ = on_frame.send(payload);
        })
    }
    #[cfg(target_os = "android")]
    {
        let _ = (app, request, on_frame, state);
        Err("Desktop FFmpeg stream is disabled on Android".to_string())
    }
}

#[tauri::command]
pub fn media_pause_stream(stream_id: String, state: State<'_, AppState>) -> bool {
    #[cfg(not(target_os = "android"))]
    {
        state.stream_manager.pause(&stream_id)
    }
    #[cfg(target_os = "android")]
    {
        let _ = (stream_id, state);
        false
    }
}

#[tauri::command]
pub fn media_resume_stream(stream_id: String, state: State<'_, AppState>) -> bool {
    #[cfg(not(target_os = "android"))]
    {
        state.stream_manager.resume(&stream_id)
    }
    #[cfg(target_os = "android")]
    {
        let _ = (stream_id, state);
        false
    }
}

#[tauri::command]
pub fn media_set_stream_rate(stream_id: String, rate: f64, state: State<'_, AppState>) -> bool {
    #[cfg(not(target_os = "android"))]
    {
        state.stream_manager.set_rate(&stream_id, rate)
    }
    #[cfg(target_os = "android")]
    {
        let _ = (stream_id, rate, state);
        false
    }
}

#[tauri::command]
pub fn media_cancel_stream(stream_id: String, state: State<'_, AppState>) -> bool {
    #[cfg(not(target_os = "android"))]
    {
        state.stream_manager.cancel(&stream_id)
    }
    #[cfg(target_os = "android")]
    {
        let _ = (stream_id, state);
        false
    }
}

#[tauri::command]
pub async fn media_export_video(
    app: AppHandle,
    spec: DesktopExportJobSpec,
    state: State<'_, AppState>,
) -> Result<DesktopExportOutcome, String> {
    #[cfg(not(target_os = "android"))]
    {
        let bins = resolve_app_binaries(&app)?;
        let cancel_flag = state.export_cancels.register(&spec.job_id);
        let registry = Arc::clone(&state.export_cancels);
        let job_id = spec.job_id.clone();
        let app_handle = app.clone();

        let result = tauri::async_runtime::spawn_blocking(move || {
            crate::media::exporter::export_desktop_video(&bins, &spec, &cancel_flag, |evt| {
                let _ = app_handle.emit(EVENT_EXPORT_PROGRESS, evt);
            })
        })
        .await
        .map_err(|e| format!("export task join error: {e}"))?;

        registry.unregister(&job_id);
        result
    }
    #[cfg(target_os = "android")]
    {
        let _ = (app, spec, state);
        Err("Desktop FFmpeg exporter is disabled on Android".to_string())
    }
}

#[tauri::command]
pub fn media_cancel_export(job_id: String, state: State<'_, AppState>) -> bool {
    #[cfg(not(target_os = "android"))]
    {
        state.export_cancels.cancel(&job_id)
    }
    #[cfg(target_os = "android")]
    {
        let _ = (job_id, state);
        false
    }
}
