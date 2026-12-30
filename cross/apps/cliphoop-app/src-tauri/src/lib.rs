pub mod android;
pub mod core_bridge;
pub mod ipc;
pub mod media;
pub mod state;
pub mod storage;

use state::AppState;
use tauri::Manager;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let builder = tauri::Builder::default()
        .setup(|app| {
            let app_state = match app.path().app_data_dir() {
                Ok(dir) => AppState::with_storage_path(dir.join("cliphoop_store.json")),
                Err(_) => AppState::new(),
            };
            app.manage(app_state);
            Ok(())
        })
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(android::init());

    #[cfg(desktop)]
    let builder = builder.plugin(tauri_plugin_updater::Builder::new().build());

    builder
        .invoke_handler(tauri::generate_handler![
            ipc::commands::get_runtime_info,
            ipc::commands::list_sessions,
            ipc::commands::get_session_detail,
            ipc::commands::rename_session,
            ipc::commands::probe_video_sources,
            ipc::commands::start_analysis,
            ipc::commands::pause_analysis,
            ipc::commands::resume_analysis,
            ipc::commands::stop_analysis,
            ipc::commands::update_clip_verdict,
            ipc::commands::assign_clip_player,
            ipc::commands::create_player_group,
            ipc::commands::merge_player_groups,
            ipc::commands::retrim_clip,
            ipc::commands::export_highlights,
            ipc::commands::save_clip_to_gallery,
            ipc::commands::share_clip,
            ipc::commands::storage_load_settings,
            ipc::commands::storage_save_settings,
            ipc::commands::storage_delete_session,
            ipc::commands::storage_save_rim_mark_set,
            ipc::commands::storage_save_review_state,
            ipc::commands::storage_rename_player_group,
            ipc::commands::storage_run_shooter_grouping,
            ipc::commands::storage_reanalyze_session,
            ipc::commands::media_detect_capabilities,
            ipc::commands::media_probe_video,
            ipc::commands::media_extract_frame,
            ipc::commands::media_extract_candidate_frames,
            ipc::commands::media_extract_audio_clip,
            ipc::commands::media_start_stream,
            ipc::commands::media_pause_stream,
            ipc::commands::media_resume_stream,
            ipc::commands::media_set_stream_rate,
            ipc::commands::media_cancel_stream,
            ipc::commands::media_export_video,
            ipc::commands::media_cancel_export,
            android::android_pick_videos,
            android::android_probe_content_uri,
            android::android_save_video_to_gallery,
            android::android_player_prepare,
            android::android_player_control,
            android::android_export_video,
            android::android_cancel_export,
            android::android_start_analysis_service,
            android::android_update_analysis_service,
            android::android_stop_analysis_service,
            android::android_extract_720p_frames,
            android::android_get_device_guard_status,
        ])
        .run(tauri::generate_context!())
        .expect("error while running ClipHoop Tauri application");
}
