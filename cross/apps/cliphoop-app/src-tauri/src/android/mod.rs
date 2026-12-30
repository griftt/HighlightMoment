use serde::{Deserialize, Serialize};
use tauri::{
    plugin::{Builder, TauriPlugin},
    AppHandle, Runtime,
};

#[cfg(target_os = "android")]
use tauri::{plugin::PluginHandle, Manager};

pub const ANDROID_PLUGIN_NAME: &str = "cliphoop-android-media";

#[cfg(target_os = "android")]
pub const ANDROID_PLUGIN_PACKAGE: &str = "com.cliphoop.app.media";
#[cfg(target_os = "android")]
pub const ANDROID_PLUGIN_CLASS: &str = "ClipHoopMediaPlugin";

#[cfg(target_os = "android")]
pub struct AndroidMediaPlugin<R: Runtime>(pub PluginHandle<R>);

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidVideoMetaDto {
    pub uri: String,
    pub file_name: String,
    pub width: u32,
    pub height: u32,
    pub duration_sec: f64,
    pub fps: f64,
    pub rotation_deg: i32,
    pub has_audio: bool,
    pub size_bytes: u64,
    pub mime_type: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidPickVideosResponse {
    pub videos: Vec<AndroidVideoMetaDto>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidSaveGalleryResponse {
    pub ok: bool,
    pub gallery_uri: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidPlayerPrepareRequest {
    pub uris: Vec<String>,
    pub start_index: u32,
    pub rotate_180: bool,
    pub playback_rate: f32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidPlayerControlRequest {
    pub action: String,
    pub seek_ms: Option<u64>,
    pub clip_index: Option<u32>,
    pub playback_rate: Option<f32>,
    pub rotate_180: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidPlayerStateDto {
    pub ready: bool,
    pub playing: bool,
    pub current_index: u32,
    pub clip_count: u32,
    pub position_ms: u64,
    pub duration_ms: u64,
    pub playback_rate: f32,
    pub rotate_180: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidExportSegmentDto {
    pub uri: String,
    pub start_ms: u64,
    pub end_ms: u64,
    pub rim_anchor_x: f64,
    pub rotate_180: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidExportRequestDto {
    pub job_id: String,
    pub session_id: String,
    pub segments: Vec<AndroidExportSegmentDto>,
    pub output_file_name: String,
    pub vertical_9x16: bool,
    pub save_to_gallery: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidExportStartedDto {
    pub job_id: String,
    pub output_path: String,
    pub started: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidCancelExportDto {
    pub cancelled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidDeviceGuardDto {
    pub service_running: bool,
    pub thermal_status_code: i32,
    pub thermal_level: String,
    pub last_trim_memory_level: i32,
    pub cache_release_count: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AndroidExtract720pResponse {
    pub extracted_count: u32,
    pub width: u32,
    pub height: u32,
    pub used_hardware_codec: bool,
    pub cancelled: bool,
    pub timestamps_sec: Vec<f64>,
}

pub fn init<R: Runtime>() -> TauriPlugin<R> {
    Builder::new(ANDROID_PLUGIN_NAME)
        .setup(|app, api| {
            #[cfg(target_os = "android")]
            {
                let handle =
                    api.register_android_plugin(ANDROID_PLUGIN_PACKAGE, ANDROID_PLUGIN_CLASS)?;
                app.manage(AndroidMediaPlugin(handle));
            }
            #[cfg(not(target_os = "android"))]
            {
                let _ = (app, api);
            }
            Ok(())
        })
        .build()
}

#[cfg(target_os = "android")]
async fn invoke_android<T, P>(
    app: &AppHandle,
    command: &str,
    payload: P,
) -> Result<T, String>
where
    T: serde::de::DeserializeOwned,
    P: Serialize,
{
    let plugin = app.state::<AndroidMediaPlugin<tauri::Wry>>();
    plugin
        .0
        .run_mobile_plugin_async(command, payload)
        .await
        .map_err(|e| format!("Android plugin `{command}` failed: {e}"))
}

#[tauri::command]
pub async fn android_pick_videos(
    app: AppHandle,
    allow_multiple: Option<bool>,
    use_photo_picker: Option<bool>,
) -> Result<AndroidPickVideosResponse, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(
            &app,
            "pickVideos",
            serde_json::json!({
                "allowMultiple": allow_multiple.unwrap_or(true),
                "usePhotoPicker": use_photo_picker.unwrap_or(false),
            }),
        )
        .await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, allow_multiple, use_photo_picker);
        Err("Android SAF video picker is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_probe_content_uri(
    app: AppHandle,
    uri: String,
) -> Result<AndroidVideoMetaDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "probeContentUri", serde_json::json!({ "uri": uri })).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, uri);
        Err("Android content URI probe is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_save_video_to_gallery(
    app: AppHandle,
    source_path: String,
    display_name: String,
) -> Result<AndroidSaveGalleryResponse, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(
            &app,
            "saveVideoToGallery",
            serde_json::json!({
                "sourcePath": source_path,
                "displayName": display_name,
            }),
        )
        .await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, source_path, display_name);
        Err("Android MediaStore gallery export is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_player_prepare(
    app: AppHandle,
    request: AndroidPlayerPrepareRequest,
) -> Result<AndroidPlayerStateDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "playerPrepare", request).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, request);
        Err("Android ExoPlayer pipeline is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_player_control(
    app: AppHandle,
    request: AndroidPlayerControlRequest,
) -> Result<AndroidPlayerStateDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "playerControl", request).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, request);
        Err("Android ExoPlayer pipeline is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_export_video(
    app: AppHandle,
    request: AndroidExportRequestDto,
) -> Result<AndroidExportStartedDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "exportVideo", request).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, request);
        Err("Android Media3 Transformer export is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_cancel_export(
    app: AppHandle,
    job_id: String,
) -> Result<AndroidCancelExportDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "cancelExport", serde_json::json!({ "jobId": job_id })).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, job_id);
        Err("Android Media3 Transformer cancel is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_start_analysis_service(
    app: AppHandle,
    title: Option<String>,
    progress_pct: Option<u32>,
) -> Result<AndroidDeviceGuardDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(
            &app,
            "startAnalysisService",
            serde_json::json!({
                "title": title.unwrap_or_else(|| "ClipHoop Analysis".to_string()),
                "progressPct": progress_pct.unwrap_or(0),
            }),
        )
        .await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, title, progress_pct);
        Err("Android foreground analysis service is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_update_analysis_service(
    app: AppHandle,
    title: String,
    progress_pct: u32,
    goals: u32,
    fps: f64,
) -> Result<AndroidDeviceGuardDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(
            &app,
            "updateAnalysisService",
            serde_json::json!({
                "title": title,
                "progressPct": progress_pct,
                "goals": goals,
                "fps": fps,
            }),
        )
        .await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, title, progress_pct, goals, fps);
        Err("Android foreground analysis service is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_stop_analysis_service(
    app: AppHandle,
) -> Result<AndroidDeviceGuardDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "stopAnalysisService", serde_json::json!({})).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = app;
        Err("Android foreground analysis service is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_extract_720p_frames(
    app: AppHandle,
    uri: String,
    interval_ms: Option<u64>,
    max_frames: Option<u32>,
    rotate_180: Option<bool>,
) -> Result<AndroidExtract720pResponse, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(
            &app,
            "extract720pFrames",
            serde_json::json!({
                "uri": uri,
                "intervalMs": interval_ms.unwrap_or(200),
                "maxFrames": max_frames.unwrap_or(16),
                "rotate180": rotate_180.unwrap_or(false),
            }),
        )
        .await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (app, uri, interval_ms, max_frames, rotate_180);
        Err("Android MediaCodec 720p extractor is only available on Android".to_string())
    }
}

#[tauri::command]
pub async fn android_get_device_guard_status(
    app: AppHandle,
) -> Result<AndroidDeviceGuardDto, String> {
    #[cfg(target_os = "android")]
    {
        invoke_android(&app, "getDeviceGuardStatus", serde_json::json!({})).await
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = app;
        Err("Android thermal and memory guardrail status is only available on Android".to_string())
    }
}
