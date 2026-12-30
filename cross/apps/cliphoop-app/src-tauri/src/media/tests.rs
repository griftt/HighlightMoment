use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{
    atomic::{AtomicBool, AtomicUsize, Ordering},
    Arc, Mutex,
};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use base64::{engine::general_purpose::STANDARD as BASE64, Engine};

use crate::ipc::AspectRatio;
use crate::media::decoder::{extract_audio_clip, extract_candidate_frames, extract_single_frame};
use crate::media::exporter::export_desktop_video;
use crate::media::locator::{detect_best_h264_encoder, resolve_ffmpeg_binaries, FfmpegBinaries};
use crate::media::probe::probe_media;
use crate::media::stream::FrameStreamManager;
use crate::media::types::{
    DesktopExportJobSpec, ExportSegmentSpec, FrameFormat, StreamControlRequest,
};

struct TempTestDir(PathBuf);

impl TempTestDir {
    fn new(prefix: &str) -> Self {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "cliphoop_media_{prefix}_{}_{}",
            std::process::id(),
            nanos
        ));
        fs::create_dir_all(&dir).expect("create temp test dir");
        Self(dir)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempTestDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn require_binaries() -> FfmpegBinaries {
    resolve_ffmpeg_binaries(None).expect("ffmpeg and ffprobe must be available for media tests")
}

fn generate_synthetic_video(
    ffmpeg_bin: &Path,
    output: &Path,
    duration_sec: u32,
    width: u32,
    height: u32,
    with_audio: bool,
    rotation_deg: Option<i32>,
) {
    let mut cmd = Command::new(ffmpeg_bin);
    cmd.args([
        "-hide_banner",
        "-y",
        "-v",
        "error",
        "-f",
        "lavfi",
        "-i",
        &format!("testsrc2=size={width}x{height}:rate=30:duration={duration_sec}"),
    ]);

    if with_audio {
        cmd.args([
            "-f",
            "lavfi",
            "-i",
            &format!("sine=frequency=440:sample_rate=44100:duration={duration_sec}"),
        ]);
    }

    cmd.args([
        "-c:v",
        "libx264",
        "-preset",
        "ultrafast",
        "-pix_fmt",
        "yuv420p",
    ]);

    if with_audio {
        cmd.args(["-c:a", "aac", "-b:a", "96k", "-shortest"]);
    }

    let tmp_path = if rotation_deg.is_some() {
        output.with_extension("prerot.mp4")
    } else {
        output.to_path_buf()
    };

    let status = cmd
        .arg(&tmp_path)
        .stdin(Stdio::null())
        .status()
        .expect("spawn synthetic ffmpeg generator");
    assert!(status.success(), "failed to generate synthetic test video");

    if let Some(rot) = rotation_deg {
        let rot_status = Command::new(ffmpeg_bin)
            .args([
                "-hide_banner",
                "-y",
                "-v",
                "error",
                "-display_rotation:v:0",
                &rot.to_string(),
                "-i",
            ])
            .arg(&tmp_path)
            .args(["-c", "copy"])
            .arg(output)
            .stdin(Stdio::null())
            .status()
            .expect("spawn rotation tagger");
        assert!(rot_status.success(), "failed to apply rotation metadata");
        let _ = fs::remove_file(&tmp_path);
    }
}

#[test]
fn ffprobe_detects_normal_landscape_180_rotated_and_audio_streams() {
    let bins = require_binaries();
    let dir = TempTestDir::new("probe");

    let normal = dir.path().join("normal_audio.mp4");
    let rotated = dir.path().join("rotated_180.mp4");

    generate_synthetic_video(&bins.ffmpeg, &normal, 3, 1280, 720, true, None);
    generate_synthetic_video(&bins.ffmpeg, &rotated, 2, 1280, 720, true, Some(180));

    let meta_normal = probe_media(&bins.ffprobe, &normal).expect("probe normal video");
    assert_eq!(meta_normal.width, 1280);
    assert_eq!(meta_normal.height, 720);
    assert!((meta_normal.fps - 30.0).abs() < 1.0);
    assert!(meta_normal.duration_sec >= 2.8 && meta_normal.duration_sec <= 3.3);
    assert_eq!(meta_normal.rotation_deg, 0);
    assert!(meta_normal.has_audio);
    assert_eq!(meta_normal.audio_codec.as_deref(), Some("aac"));

    let meta_rot = probe_media(&bins.ffprobe, &rotated).expect("probe 180 video");
    assert_eq!(meta_rot.width, 1280);
    assert_eq!(meta_rot.height, 720);
    assert_eq!(meta_rot.rotation_deg, 180);
    assert!(meta_rot.has_audio);
}

#[test]
fn accurate_seek_extracts_single_jpeg_rgba_and_16_candidate_frames_plus_audio() {
    let bins = require_binaries();
    let dir = TempTestDir::new("seek");
    let src = dir.path().join("court.mp4");
    generate_synthetic_video(&bins.ffmpeg, &src, 4, 1280, 720, true, None);

    let t0 = Instant::now();
    let jpeg = extract_single_frame(&bins, &src, 2.25, 640, FrameFormat::Jpeg, 0)
        .expect("extract jpeg frame");
    let seek_ms = t0.elapsed().as_millis();
    assert_eq!(jpeg.width, 640);
    assert_eq!(jpeg.height, 360);
    assert!((jpeg.timestamp_sec - 2.25).abs() < 0.01);
    let raw_jpeg = BASE64.decode(&jpeg.data_base64).expect("decode jpeg base64");
    assert!(raw_jpeg.len() > 1000);
    assert_eq!(&raw_jpeg[..2], &[0xFF, 0xD8]);
    assert!(seek_ms < 5000, "single seek took too long: {seek_ms}ms");
    println!(
        "[metric] single_seek_jpeg_ms={seek_ms} used_hwaccel={} bytes={}",
        jpeg.used_hwaccel,
        raw_jpeg.len()
    );

    let rgba = extract_single_frame(&bins, &src, 1.0, 320, FrameFormat::Rgba, 1)
        .expect("extract rgba frame");
    let raw_rgba = BASE64.decode(&rgba.data_base64).expect("decode rgba base64");
    assert_eq!(raw_rgba.len(), (rgba.width as usize) * (rgba.height as usize) * 4);

    let candidates = extract_candidate_frames(&bins, &src, 16, 320, FrameFormat::Jpeg)
        .expect("extract 16 candidate frames");
    assert_eq!(candidates.len(), 16);
    assert!(candidates[15].timestamp_sec > candidates[0].timestamp_sec);

    let audio = extract_audio_clip(&bins.ffmpeg, &src, 0.5, 1.5).expect("extract wav audio");
    let wav_bytes = BASE64.decode(&audio.data_base64).expect("decode wav");
    assert_eq!(&wav_bytes[..4], b"RIFF");
}

#[test]
fn frame_stream_pushes_frames_and_cancels_immediately_without_leaking_children() {
    let bins = require_binaries();
    let dir = TempTestDir::new("stream");
    let src = dir.path().join("long_court.mp4");
    generate_synthetic_video(&bins.ffmpeg, &src, 6, 640, 360, false, None);

    let manager = Arc::new(FrameStreamManager::new());
    let received = Arc::new(AtomicUsize::new(0));
    let received_cb = Arc::clone(&received);

    manager
        .start_stream(
            bins,
            StreamControlRequest {
                stream_id: "player_1".to_string(),
                path: src.display().to_string(),
                start_sec: 0.0,
                duration_sec: Some(6.0),
                fps: 15.0,
                playback_rate: 1.5,
                max_width: 320,
                format: FrameFormat::Jpeg,
                rotate_180: false,
            },
            move |payload| {
                if !payload.eof && !payload.data_base64.is_empty() {
                    received_cb.fetch_add(1, Ordering::SeqCst);
                }
            },
        )
        .expect("start stream");

    let wait_start = Instant::now();
    while received.load(Ordering::SeqCst) < 3 && wait_start.elapsed() < Duration::from_secs(5) {
        std::thread::sleep(Duration::from_millis(30));
    }
    assert!(
        received.load(Ordering::SeqCst) >= 3,
        "expected >= 3 streamed frames"
    );

    assert!(manager.pause("player_1"));
    assert!(manager.set_rate("player_1", 2.0));
    assert!(manager.resume("player_1"));

    let cancel_t0 = Instant::now();
    assert!(manager.cancel("player_1"));
    let elapsed = cancel_t0.elapsed();
    assert!(
        elapsed < Duration::from_secs(5),
        "stream cancel took too long: {elapsed:?}"
    );
    assert_eq!(manager.active_count(), 0);
}

#[test]
fn desktop_export_lossless_copy_with_180_metadata_and_9x16_1080x1920_crop_and_cancel() {
    let bins = require_binaries();
    let dir = TempTestDir::new("export");
    let src = dir.path().join("game_with_audio.mp4");
    generate_synthetic_video(&bins.ffmpeg, &src, 4, 1280, 720, true, None);

    // 1. Original aspect ratio lossless -c copy with 180° metadata (zero re-encoding)
    let copy_out = dir.path().join("clip_copy_rot180.mp4");
    let cancel_false = Arc::new(AtomicBool::new(false));
    let copy_outcome = export_desktop_video(
        &bins,
        &DesktopExportJobSpec {
            job_id: "job_copy".to_string(),
            session_id: "sess_test".to_string(),
            segments: vec![ExportSegmentSpec {
                source_path: src.display().to_string(),
                start_sec: 0.5,
                end_sec: 2.5,
                rim_anchor_x: 0.5,
                rotate_180: true,
            }],
            output_path: copy_out.display().to_string(),
            aspect_ratio: AspectRatio::Original,
            prefer_stream_copy: true,
            threads: Some(4),
        },
        &cancel_false,
        |_| {},
    )
    .expect("lossless stream copy export");

    assert!(copy_outcome.stream_copy_used);
    assert_eq!(copy_outcome.encoder_used, "copy");
    assert_eq!(copy_outcome.rotation_metadata_deg, 180);
    assert!(!copy_outcome.cancelled);

    let copy_probe = probe_media(&bins.ffprobe, &copy_out).expect("probe stream copy output");
    assert_eq!(copy_probe.width, 1280);
    assert_eq!(copy_probe.height, 720);
    assert_eq!(copy_probe.rotation_deg, 180);
    assert!(copy_probe.has_audio);

    // 2. Multi-segment merge + 9:16 rim-anchor crop export -> strict 1080x1920
    let best_enc = detect_best_h264_encoder(&bins.ffmpeg);
    assert!(
        best_enc.name == "h264_videotoolbox"
            || best_enc.name == "h264_nvenc"
            || best_enc.name == "h264_qsv"
            || best_enc.name == "h264_amf"
            || best_enc.name == "libx264"
    );

    let vertical_out = dir.path().join("reel_9x16.mp4");
    let progress_events = Arc::new(Mutex::new(Vec::<f64>::new()));
    let progress_cb = Arc::clone(&progress_events);

    let vertical_outcome = export_desktop_video(
        &bins,
        &DesktopExportJobSpec {
            job_id: "job_vertical".to_string(),
            session_id: "sess_test".to_string(),
            segments: vec![
                ExportSegmentSpec {
                    source_path: src.display().to_string(),
                    start_sec: 0.2,
                    end_sec: 1.4,
                    rim_anchor_x: 0.62,
                    rotate_180: false,
                },
                ExportSegmentSpec {
                    source_path: src.display().to_string(),
                    start_sec: 2.0,
                    end_sec: 3.2,
                    rim_anchor_x: 0.38,
                    rotate_180: true,
                },
            ],
            output_path: vertical_out.display().to_string(),
            aspect_ratio: AspectRatio::Vertical9x16,
            prefer_stream_copy: false,
            threads: Some(4),
        },
        &cancel_false,
        move |evt| {
            if let Ok(mut guard) = progress_cb.lock() {
                guard.push(evt.progress_pct);
            }
        },
    )
    .expect("9:16 vertical export");

    assert!(!vertical_outcome.stream_copy_used);
    assert!(!vertical_outcome.cancelled);
    let vertical_probe = probe_media(&bins.ffprobe, &vertical_out).expect("probe 9:16 output");
    assert_eq!(vertical_probe.width, 1080);
    assert_eq!(vertical_probe.height, 1920);
    assert!(vertical_probe.has_audio);
    assert!(vertical_probe.duration_sec >= 2.0);
    println!(
        "[metric] copy_ms={} vertical_9x16_ms={} encoder={} dims={}x{}",
        copy_outcome.elapsed_ms,
        vertical_outcome.elapsed_ms,
        vertical_outcome.encoder_used,
        vertical_probe.width,
        vertical_probe.height
    );
    assert!(progress_events
        .lock()
        .expect("lock progress")
        .iter()
        .any(|p| *p >= 100.0));

    // 3. Cancellation immediately stops export and cleans up partial file
    let cancelled_out = dir.path().join("cancelled_reel.mp4");
    let cancel_now = Arc::new(AtomicBool::new(true));
    let cancel_outcome = export_desktop_video(
        &bins,
        &DesktopExportJobSpec {
            job_id: "job_cancel".to_string(),
            session_id: "sess_test".to_string(),
            segments: vec![ExportSegmentSpec {
                source_path: src.display().to_string(),
                start_sec: 0.0,
                end_sec: 4.0,
                rim_anchor_x: 0.5,
                rotate_180: false,
            }],
            output_path: cancelled_out.display().to_string(),
            aspect_ratio: AspectRatio::Vertical9x16,
            prefer_stream_copy: false,
            threads: Some(4),
        },
        &cancel_now,
        |_| {},
    )
    .expect("cancelled export should exit cleanly");

    assert!(cancel_outcome.cancelled);
    assert!(
        !cancelled_out.exists(),
        "partial cancelled file must be deleted"
    );
}

#[test]
fn locator_prefers_bundled_ffmpeg_when_present_and_falls_back_to_path() {
    let dir = TempTestDir::new("locator");
    let bundled_dir = dir.path().join("ffmpeg");
    fs::create_dir_all(&bundled_dir).expect("create fake bundled ffmpeg dir");
    #[cfg(target_os = "windows")]
    let (ff_name, fp_name) = ("ffmpeg.exe", "ffprobe.exe");
    #[cfg(not(target_os = "windows"))]
    let (ff_name, fp_name) = ("ffmpeg", "ffprobe");

    fs::write(bundled_dir.join(ff_name), b"stub").expect("write fake ffmpeg");
    fs::write(bundled_dir.join(fp_name), b"stub").expect("write fake ffprobe");

    let resolved = resolve_ffmpeg_binaries(Some(dir.path())).expect("resolve bundled binaries");
    assert!(resolved.from_bundled);
    assert!(resolved.ffmpeg.starts_with(&bundled_dir));

    let empty_dir = TempTestDir::new("locator_empty");
    let fallback = resolve_ffmpeg_binaries(Some(empty_dir.path())).expect("fallback to PATH");
    assert!(!fallback.from_bundled);
    assert!(fallback.ffmpeg.exists());
}
