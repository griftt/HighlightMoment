use std::collections::HashMap;
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Mutex,
};
use std::time::Instant;

use crate::ipc::{AspectRatio, ExportProgressEvent};
use crate::media::locator::{detect_best_h264_encoder, preferred_hwaccel, FfmpegBinaries};
use crate::media::probe::probe_media;
use crate::media::types::{
    DesktopExportJobSpec, DesktopExportOutcome, ExportSegmentSpec, DEFAULT_FFMPEG_THREADS,
};

#[derive(Default)]
pub struct ExportCancelRegistry {
    flags: Mutex<HashMap<String, Arc<AtomicBool>>>,
}

impl ExportCancelRegistry {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register(&self, job_id: &str) -> Arc<AtomicBool> {
        let flag = Arc::new(AtomicBool::new(false));
        if let Ok(mut guard) = self.flags.lock() {
            guard.insert(job_id.to_string(), Arc::clone(&flag));
        }
        flag
    }

    pub fn cancel(&self, job_id: &str) -> bool {
        if let Ok(guard) = self.flags.lock() {
            if let Some(flag) = guard.get(job_id) {
                flag.store(true, Ordering::SeqCst);
                return true;
            }
        }
        false
    }

    pub fn unregister(&self, job_id: &str) {
        if let Ok(mut guard) = self.flags.lock() {
            guard.remove(job_id);
        }
    }
}

fn build_vertical_9x16_filter(
    src_w: u32,
    src_h: u32,
    rim_anchor_x: f64,
    rotate_180: bool,
) -> String {
    let w = src_w.max(16) as f64;
    let h = src_h.max(16) as f64;
    let target_ratio = 9.0 / 16.0;
    let src_ratio = w / h;

    let (crop_w, crop_h) = if src_ratio > target_ratio {
        let cw = ((h * target_ratio).floor() as u32 & !1).max(2);
        let ch = (src_h & !1).max(2);
        (cw.min(src_w), ch)
    } else {
        let cw = (src_w & !1).max(2);
        let ch = ((w / target_ratio).floor() as u32 & !1).max(2);
        (cw, ch.min(src_h))
    };

    let anchor = rim_anchor_x.clamp(0.0, 1.0);
    let max_x = src_w.saturating_sub(crop_w);
    let desired_x = (anchor * w - (crop_w as f64) / 2.0).round();
    let crop_x = (desired_x.clamp(0.0, max_x as f64) as u32) & !1;
    let crop_y = (src_h.saturating_sub(crop_h) / 2) & !1;

    let mut filters = Vec::new();
    if rotate_180 {
        filters.push("hflip,vflip".to_string());
    }
    filters.push(format!("crop={crop_w}:{crop_h}:{crop_x}:{crop_y}"));
    filters.push("scale=1080:1920:flags=lanczos".to_string());
    filters.push("setsar=1".to_string());
    filters.join(",")
}

fn encoder_quality_args(encoder_name: &str) -> Vec<&'static str> {
    match encoder_name {
        "h264_videotoolbox" => vec!["-b:v", "6M", "-allow_sw", "1"],
        "h264_nvenc" => vec!["-preset", "p4", "-cq", "22", "-b:v", "0"],
        "h264_qsv" => vec!["-preset", "medium", "-global_quality", "22"],
        "h264_amf" => vec!["-quality", "balanced", "-rc", "cqp", "-qp_i", "22", "-qp_p", "22"],
        _ => vec!["-preset", "veryfast", "-crf", "21"],
    }
}

fn run_monitored_ffmpeg<F>(
    mut cmd: Command,
    total_duration_sec: f64,
    session_id: &str,
    output_path: &Path,
    cancel_flag: &Arc<AtomicBool>,
    on_progress: &F,
) -> Result<bool, String>
where
    F: Fn(ExportProgressEvent),
{
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Failed to spawn ffmpeg exporter: {e}"))?;

    let stdout = child
        .stdout
        .take()
        .ok_or_else(|| "Failed to capture ffmpeg progress stdout".to_string())?;
    let mut stderr = child.stderr.take();

    let file_name = output_path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("export.mp4")
        .to_string();

    let reader = BufReader::new(stdout);
    let safe_total_us = (total_duration_sec.max(0.1) * 1_000_000.0).max(1.0);

    for line in reader.lines() {
        if cancel_flag.load(Ordering::SeqCst) {
            let _ = child.kill();
            let _ = child.wait();
            let _ = fs::remove_file(output_path);
            return Ok(true);
        }
        if let Ok(text) = line {
            if let Some(raw_us) = text.strip_prefix("out_time_us=") {
                if let Ok(us) = raw_us.trim().parse::<f64>() {
                    let pct = ((us / safe_total_us) * 100.0).clamp(0.0, 99.0);
                    on_progress(ExportProgressEvent {
                        session_id: session_id.to_string(),
                        current_index: 1,
                        total_files: 1,
                        current_file_name: file_name.clone(),
                        progress_pct: pct,
                        done: false,
                        output_path: output_path.display().to_string(),
                    });
                }
            }
        }
    }

    if cancel_flag.load(Ordering::SeqCst) {
        let _ = child.kill();
        let _ = child.wait();
        let _ = fs::remove_file(output_path);
        return Ok(true);
    }

    let status = child
        .wait()
        .map_err(|e| format!("Failed waiting for ffmpeg export child: {e}"))?;

    if !status.success() {
        let mut err_buf = String::new();
        if let Some(ref mut s) = stderr {
            use std::io::Read;
            let _ = s.read_to_string(&mut err_buf);
        }
        return Err(format!("ffmpeg export failed: {}", err_buf.trim()));
    }

    on_progress(ExportProgressEvent {
        session_id: session_id.to_string(),
        current_index: 1,
        total_files: 1,
        current_file_name: file_name,
        progress_pct: 100.0,
        done: true,
        output_path: output_path.display().to_string(),
    });

    Ok(false)
}

fn export_single_stream_copy<F>(
    binaries: &FfmpegBinaries,
    segment: &ExportSegmentSpec,
    spec: &DesktopExportJobSpec,
    threads: u32,
    cancel_flag: &Arc<AtomicBool>,
    on_progress: &F,
) -> Result<DesktopExportOutcome, String>
where
    F: Fn(ExportProgressEvent),
{
    let started = Instant::now();
    let output_path = Path::new(&spec.output_path);
    if let Some(parent) = output_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed to create export dir: {e}"))?;
    }

    let src_meta = probe_media(&binaries.ffprobe, Path::new(&segment.source_path))?;
    let desired_rotation = if segment.rotate_180 {
        (src_meta.rotation_deg + 180).rem_euclid(360)
    } else {
        src_meta.rotation_deg
    };

    let duration_sec = (segment.end_sec - segment.start_sec).max(0.1);
    let mut cmd = Command::new(&binaries.ffmpeg);
    cmd.args([
        "-hide_banner",
        "-y",
        "-v",
        "error",
        "-threads",
        &threads.to_string(),
        "-ss",
        &format!("{:.3}", segment.start_sec.max(0.0)),
        "-t",
        &format!("{duration_sec:.3}"),
    ]);

    if segment.rotate_180 {
        cmd.args(["-display_rotation:v:0", &desired_rotation.to_string()]);
    }

    cmd.args(["-i", &segment.source_path])
        .args([
            "-c",
            "copy",
            "-avoid_negative_ts",
            "make_zero",
            "-movflags",
            "+faststart",
            "-progress",
            "pipe:1",
            "-nostats",
        ])
        .arg(output_path);

    let cancelled = run_monitored_ffmpeg(
        cmd,
        duration_sec,
        &spec.session_id,
        output_path,
        cancel_flag,
        on_progress,
    )?;

    Ok(DesktopExportOutcome {
        job_id: spec.job_id.clone(),
        output_path: spec.output_path.clone(),
        encoder_used: "copy".to_string(),
        stream_copy_used: true,
        rotation_metadata_deg: desired_rotation,
        elapsed_ms: started.elapsed().as_millis() as u64,
        cancelled,
    })
}

fn export_reencoded<F>(
    binaries: &FfmpegBinaries,
    spec: &DesktopExportJobSpec,
    encoder_name: &str,
    threads: u32,
    cancel_flag: &Arc<AtomicBool>,
    on_progress: &F,
) -> Result<DesktopExportOutcome, String>
where
    F: Fn(ExportProgressEvent),
{
    let started = Instant::now();
    let output_path = Path::new(&spec.output_path);
    if let Some(parent) = output_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed to create export dir: {e}"))?;
    }

    let first_meta = probe_media(&binaries.ffprobe, Path::new(&spec.segments[0].source_path))?;
    let all_have_audio = spec.segments.iter().all(|seg| {
        probe_media(&binaries.ffprobe, Path::new(&seg.source_path))
            .map(|m| m.has_audio)
            .unwrap_or(false)
    });

    let total_duration: f64 = spec
        .segments
        .iter()
        .map(|s| (s.end_sec - s.start_sec).max(0.1))
        .sum();

    let mut cmd = Command::new(&binaries.ffmpeg);
    cmd.args([
        "-hide_banner",
        "-y",
        "-v",
        "error",
        "-threads",
        &threads.to_string(),
    ]);

    if let Some(accel) = preferred_hwaccel() {
        // Software filters remain safe when hwaccel auto-transfers frames
        cmd.args(["-hwaccel", accel]);
    }

    for seg in &spec.segments {
        let seg_dur = (seg.end_sec - seg.start_sec).max(0.1);
        cmd.args([
            "-ss",
            &format!("{:.3}", seg.start_sec.max(0.0)),
            "-t",
            &format!("{seg_dur:.3}"),
            "-i",
            &seg.source_path,
        ]);
    }

    let mut filter_chains = Vec::new();
    let mut concat_inputs = String::new();

    for (idx, seg) in spec.segments.iter().enumerate() {
        let meta = if idx == 0 {
            first_meta.clone()
        } else {
            probe_media(&binaries.ffprobe, Path::new(&seg.source_path))?
        };
        let (eff_w, eff_h) = if meta.rotation_deg == 90 || meta.rotation_deg == 270 {
            (meta.height, meta.width)
        } else {
            (meta.width, meta.height)
        };

        let video_chain = match spec.aspect_ratio {
            AspectRatio::Vertical9x16 => {
                build_vertical_9x16_filter(eff_w, eff_h, seg.rim_anchor_x, seg.rotate_180)
            }
            AspectRatio::Original => {
                let mut parts = Vec::new();
                if seg.rotate_180 {
                    parts.push("hflip,vflip".to_string());
                }
                if spec.segments.len() > 1 {
                    let target_w = (first_meta.width & !1).max(2);
                    let target_h = (first_meta.height & !1).max(2);
                    parts.push(format!(
                        "scale={target_w}:{target_h}:force_original_aspect_ratio=decrease,pad={target_w}:{target_h}:(ow-iw)/2:(oh-ih)/2,setsar=1"
                    ));
                } else {
                    parts.push("setsar=1".to_string());
                }
                parts.join(",")
            }
        };

        filter_chains.push(format!("[{idx}:v]{video_chain},format=yuv420p[v{idx}]"));
        if all_have_audio {
            filter_chains.push(format!(
                "[{idx}:a]aresample=44100,aformat=channel_layouts=stereo[a{idx}]"
            ));
            concat_inputs.push_str(&format!("[v{idx}][a{idx}]"));
        } else {
            concat_inputs.push_str(&format!("[v{idx}]"));
        }
    }

    let n = spec.segments.len();
    if n > 1 {
        if all_have_audio {
            filter_chains.push(format!("{concat_inputs}concat=n={n}:v=1:a=1[vout][aout]"));
        } else {
            filter_chains.push(format!("{concat_inputs}concat=n={n}:v=1:a=0[vout]"));
        }
    } else {
        filter_chains.push("[v0]null[vout]".to_string());
        if all_have_audio {
            filter_chains.push("[a0]anull[aout]".to_string());
        }
    }

    cmd.args(["-filter_complex", &filter_chains.join(";")]);
    cmd.args(["-map", "[vout]"]);
    if all_have_audio {
        cmd.args(["-map", "[aout]", "-c:a", "aac", "-b:a", "160k"]);
    } else {
        cmd.args(["-an"]);
    }

    cmd.args(["-c:v", encoder_name]);
    cmd.args(encoder_quality_args(encoder_name));
    cmd.args([
        "-pix_fmt",
        "yuv420p",
        "-movflags",
        "+faststart",
        "-progress",
        "pipe:1",
        "-nostats",
    ])
    .arg(output_path);

    let cancelled = run_monitored_ffmpeg(
        cmd,
        total_duration,
        &spec.session_id,
        output_path,
        cancel_flag,
        on_progress,
    )?;

    Ok(DesktopExportOutcome {
        job_id: spec.job_id.clone(),
        output_path: spec.output_path.clone(),
        encoder_used: encoder_name.to_string(),
        stream_copy_used: false,
        rotation_metadata_deg: 0,
        elapsed_ms: started.elapsed().as_millis() as u64,
        cancelled,
    })
}

pub fn export_desktop_video<F>(
    binaries: &FfmpegBinaries,
    spec: &DesktopExportJobSpec,
    cancel_flag: &Arc<AtomicBool>,
    on_progress: F,
) -> Result<DesktopExportOutcome, String>
where
    F: Fn(ExportProgressEvent),
{
    if spec.segments.is_empty() {
        return Err("Export requires at least one video segment".to_string());
    }

    let threads = spec.threads.unwrap_or(DEFAULT_FFMPEG_THREADS).clamp(1, 8);

    // Original single-segment lossless direct copy (with metadata-only 180° rotation)
    if spec.prefer_stream_copy
        && spec.segments.len() == 1
        && spec.aspect_ratio == AspectRatio::Original
    {
        return export_single_stream_copy(
            binaries,
            &spec.segments[0],
            spec,
            threads,
            cancel_flag,
            &on_progress,
        );
    }

    let best = detect_best_h264_encoder(&binaries.ffmpeg);
    match export_reencoded(binaries, spec, &best.name, threads, cancel_flag, &on_progress) {
        Ok(outcome) => Ok(outcome),
        Err(hw_err) if best.is_hardware && !cancel_flag.load(Ordering::SeqCst) => {
            export_reencoded(binaries, spec, "libx264", threads, cancel_flag, &on_progress)
                .map_err(|sw_err| format!("HW encode failed ({hw_err}); libx264 fallback failed ({sw_err})"))
        }
        Err(err) => Err(err),
    }
}
