use std::collections::HashMap;
use std::io::Read;
use std::path::Path;
use std::process::{Child, Command, Stdio};
use std::sync::{
    atomic::{AtomicBool, AtomicU32, Ordering},
    Arc, Mutex,
};
use std::thread;
use std::time::{Duration, Instant};

use base64::{engine::general_purpose::STANDARD as BASE64, Engine};

use crate::media::locator::{preferred_hwaccel, FfmpegBinaries};
use crate::media::probe::probe_media;
use crate::media::types::{
    FrameFormat, StreamControlRequest, StreamFramePayload, DEFAULT_FFMPEG_THREADS,
};

struct ActiveStream {
    paused: Arc<AtomicBool>,
    cancelled: Arc<AtomicBool>,
    rate_milli: Arc<AtomicU32>,
    child: Arc<Mutex<Option<Child>>>,
}

impl ActiveStream {
    fn kill_child(&self) {
        self.cancelled.store(true, Ordering::SeqCst);
        self.paused.store(false, Ordering::SeqCst);
        let child = self.child.lock().ok().and_then(|mut guard| guard.take());
        if let Some(mut child) = child {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

impl Drop for ActiveStream {
    fn drop(&mut self) {
        self.kill_child();
    }
}

#[derive(Default)]
pub struct FrameStreamManager {
    streams: Mutex<HashMap<String, Arc<ActiveStream>>>,
}

impl Drop for FrameStreamManager {
    fn drop(&mut self) {
        self.cancel_all();
    }
}

impl FrameStreamManager {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn active_count(&self) -> usize {
        self.streams.lock().map(|m| m.len()).unwrap_or(0)
    }

    pub fn pause(&self, stream_id: &str) -> bool {
        if let Ok(guard) = self.streams.lock() {
            if let Some(handle) = guard.get(stream_id) {
                handle.paused.store(true, Ordering::SeqCst);
                return true;
            }
        }
        false
    }

    pub fn resume(&self, stream_id: &str) -> bool {
        if let Ok(guard) = self.streams.lock() {
            if let Some(handle) = guard.get(stream_id) {
                handle.paused.store(false, Ordering::SeqCst);
                return true;
            }
        }
        false
    }

    pub fn set_rate(&self, stream_id: &str, rate: f64) -> bool {
        let clamped = (rate.clamp(0.25, 4.0) * 1000.0).round() as u32;
        if let Ok(guard) = self.streams.lock() {
            if let Some(handle) = guard.get(stream_id) {
                handle.rate_milli.store(clamped, Ordering::SeqCst);
                return true;
            }
        }
        false
    }

    pub fn cancel(&self, stream_id: &str) -> bool {
        let removed = self
            .streams
            .lock()
            .ok()
            .and_then(|mut m| m.remove(stream_id));
        if let Some(handle) = removed {
            handle.kill_child();
            true
        } else {
            false
        }
    }

    pub fn cancel_all(&self) {
        let all: Vec<Arc<ActiveStream>> = self
            .streams
            .lock()
            .map(|mut m| m.drain().map(|(_, v)| v).collect())
            .unwrap_or_default();
        for handle in all {
            handle.kill_child();
        }
    }

    pub fn start_stream<F>(
        self: &Arc<Self>,
        binaries: FfmpegBinaries,
        request: StreamControlRequest,
        on_frame: F,
    ) -> Result<(), String>
    where
        F: Fn(StreamFramePayload) + Send + 'static,
    {
        let media_path = Path::new(&request.path);
        let meta = probe_media(&binaries.ffprobe, media_path)?;
        let (eff_w, eff_h) = if meta.rotation_deg == 90 || meta.rotation_deg == 270 {
            (meta.height, meta.width)
        } else {
            (meta.width, meta.height)
        };
        let target_w = if request.max_width > 0 && eff_w > request.max_width {
            (request.max_width & !1).max(2)
        } else {
            (eff_w & !1).max(2)
        };
        let target_h = if eff_w > 0 && eff_h > 0 {
            (((eff_h as f64) * (target_w as f64) / (eff_w as f64)).round() as u32 & !1).max(2)
        } else {
            360
        };

        // Cancel any previous stream sharing this stream_id before spawning a new one
        self.cancel(&request.stream_id);

        let paused = Arc::new(AtomicBool::new(false));
        let cancelled = Arc::new(AtomicBool::new(false));
        let rate_milli = Arc::new(AtomicU32::new(
            (request.playback_rate.clamp(0.25, 4.0) * 1000.0).round() as u32,
        ));
        let child_slot: Arc<Mutex<Option<Child>>> = Arc::new(Mutex::new(None));

        let handle = Arc::new(ActiveStream {
            paused: Arc::clone(&paused),
            cancelled: Arc::clone(&cancelled),
            rate_milli: Arc::clone(&rate_milli),
            child: Arc::clone(&child_slot),
        });

        if let Ok(mut guard) = self.streams.lock() {
            guard.insert(request.stream_id.clone(), Arc::clone(&handle));
        }

        let manager_ref = Arc::clone(self);
        let duration_sec = meta.duration_sec.max(0.1);
        let out_fps = request.fps.clamp(1.0, 60.0);

        thread::spawn(move || {
            let hw = preferred_hwaccel();
            let mut emitted_any = false;

            if let Some(accel) = hw {
                emitted_any = run_stream_loop(
                    &binaries.ffmpeg,
                    &request,
                    target_w,
                    target_h,
                    duration_sec,
                    out_fps,
                    Some(accel),
                    &paused,
                    &cancelled,
                    &rate_milli,
                    &child_slot,
                    &on_frame,
                );
            }

            if !emitted_any && !cancelled.load(Ordering::SeqCst) {
                let _ = run_stream_loop(
                    &binaries.ffmpeg,
                    &request,
                    target_w,
                    target_h,
                    duration_sec,
                    out_fps,
                    None,
                    &paused,
                    &cancelled,
                    &rate_milli,
                    &child_slot,
                    &on_frame,
                );
            }

            if !cancelled.load(Ordering::SeqCst) {
                on_frame(StreamFramePayload {
                    stream_id: request.stream_id.clone(),
                    seq: u64::MAX,
                    timestamp_sec: duration_sec,
                    duration_sec,
                    width: target_w,
                    height: target_h,
                    format: request.format,
                    data_base64: String::new(),
                    eof: true,
                    used_hwaccel: hw.is_some() && emitted_any,
                });
            }

            handle.kill_child();
            if let Ok(mut guard) = manager_ref.streams.lock() {
                if let Some(existing) = guard.get(&request.stream_id) {
                    if Arc::ptr_eq(existing, &handle) {
                        guard.remove(&request.stream_id);
                    }
                }
            }
        });

        Ok(())
    }
}

#[allow(clippy::too_many_arguments)]
fn run_stream_loop<F>(
    ffmpeg_bin: &Path,
    request: &StreamControlRequest,
    width: u32,
    height: u32,
    duration_sec: f64,
    out_fps: f64,
    hwaccel: Option<&str>,
    paused: &Arc<AtomicBool>,
    cancelled: &Arc<AtomicBool>,
    rate_milli: &Arc<AtomicU32>,
    child_slot: &Arc<Mutex<Option<Child>>>,
    on_frame: &F,
) -> bool
where
    F: Fn(StreamFramePayload),
{
    let mut cmd = Command::new(ffmpeg_bin);
    cmd.args([
        "-hide_banner",
        "-v",
        "error",
        "-threads",
        &DEFAULT_FFMPEG_THREADS.to_string(),
    ]);

    if let Some(accel) = hwaccel {
        cmd.args(["-hwaccel", accel]);
    }

    cmd.args(["-ss", &format!("{:.3}", request.start_sec.max(0.0))]);
    if let Some(dur) = request.duration_sec {
        if dur > 0.0 {
            cmd.args(["-t", &format!("{dur:.3}")]);
        }
    }
    cmd.args(["-i", &request.path, "-an", "-sn"]);

    let mut vf_parts = vec![
        format!("fps={out_fps:.2}"),
        format!("scale={width}:{height}:flags=fast_bilinear"),
    ];
    if request.rotate_180 {
        vf_parts.push("hflip,vflip".to_string());
    }
    cmd.args(["-vf", &vf_parts.join(",")]);

    match request.format {
        FrameFormat::Rgba => {
            cmd.args(["-f", "rawvideo", "-pix_fmt", "rgba", "pipe:1"]);
        }
        FrameFormat::Webp | FrameFormat::Jpeg => {
            // MJPEG pipe gives crisp SOI/EOI framing with zero temp files
            cmd.args(["-f", "image2pipe", "-vcodec", "mjpeg", "-q:v", "5", "pipe:1"]);
        }
    }

    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

    let Ok(mut child) = cmd.spawn() else {
        return false;
    };

    let Some(mut stdout) = child.stdout.take() else {
        let _ = child.kill();
        let _ = child.wait();
        return false;
    };

    if let Ok(mut slot) = child_slot.lock() {
        *slot = Some(child);
    }

    let mut emitted = false;
    let mut seq: u64 = 0;

    if request.format == FrameFormat::Rgba {
        let frame_size = (width as usize) * (height as usize) * 4;
        let mut frame_buf = vec![0u8; frame_size];
        while !cancelled.load(Ordering::SeqCst) {
            wait_while_paused(paused, cancelled);
            if cancelled.load(Ordering::SeqCst) {
                break;
            }
            let tick_start = Instant::now();
            if stdout.read_exact(&mut frame_buf).is_err() {
                break;
            }
            emitted = true;
            let ts = request.start_sec + (seq as f64) / out_fps;
            on_frame(StreamFramePayload {
                stream_id: request.stream_id.clone(),
                seq,
                timestamp_sec: ts,
                duration_sec,
                width,
                height,
                format: FrameFormat::Rgba,
                data_base64: BASE64.encode(&frame_buf),
                eof: false,
                used_hwaccel: hwaccel.is_some(),
            });
            seq += 1;
            pace_frame(tick_start, out_fps, rate_milli, cancelled);
        }
    } else {
        let mut chunk = [0u8; 32 * 1024];
        let mut buffer: Vec<u8> = Vec::with_capacity(128 * 1024);

        while !cancelled.load(Ordering::SeqCst) {
            wait_while_paused(paused, cancelled);
            if cancelled.load(Ordering::SeqCst) {
                break;
            }

            let n = match stdout.read(&mut chunk) {
                Ok(0) => break,
                Ok(n) => n,
                Err(_) => break,
            };
            buffer.extend_from_slice(&chunk[..n]);

            while let Some(jpeg) = extract_next_jpeg(&mut buffer) {
                wait_while_paused(paused, cancelled);
                if cancelled.load(Ordering::SeqCst) {
                    break;
                }
                let tick_start = Instant::now();
                emitted = true;
                let ts = request.start_sec + (seq as f64) / out_fps;
                on_frame(StreamFramePayload {
                    stream_id: request.stream_id.clone(),
                    seq,
                    timestamp_sec: ts,
                    duration_sec,
                    width,
                    height,
                    format: FrameFormat::Jpeg,
                    data_base64: BASE64.encode(&jpeg),
                    eof: false,
                    used_hwaccel: hwaccel.is_some(),
                });
                seq += 1;
                pace_frame(tick_start, out_fps, rate_milli, cancelled);
            }
        }
    }

    drop(stdout);
    let remaining_child = child_slot.lock().ok().and_then(|mut slot| slot.take());
    if let Some(mut c) = remaining_child {
        if cancelled.load(Ordering::SeqCst) {
            let _ = c.kill();
            let _ = c.wait();
        } else {
            loop {
                match c.try_wait() {
                    Ok(Some(_)) | Err(_) => break,
                    Ok(None) => {
                        if cancelled.load(Ordering::SeqCst) {
                            let _ = c.kill();
                            let _ = c.wait();
                            break;
                        }
                        thread::sleep(Duration::from_millis(10));
                    }
                }
            }
        }
    }

    emitted
}

fn wait_while_paused(paused: &Arc<AtomicBool>, cancelled: &Arc<AtomicBool>) {
    while paused.load(Ordering::SeqCst) && !cancelled.load(Ordering::SeqCst) {
        thread::sleep(Duration::from_millis(30));
    }
}

fn pace_frame(
    tick_start: Instant,
    out_fps: f64,
    rate_milli: &Arc<AtomicU32>,
    cancelled: &Arc<AtomicBool>,
) {
    let rate = (rate_milli.load(Ordering::SeqCst) as f64 / 1000.0).max(0.25);
    let target = Duration::from_secs_f64(1.0 / (out_fps * rate));
    while !cancelled.load(Ordering::SeqCst) {
        let elapsed = tick_start.elapsed();
        if elapsed >= target {
            break;
        }
        let remain = target - elapsed;
        thread::sleep(remain.min(Duration::from_millis(20)));
    }
}

fn extract_next_jpeg(buf: &mut Vec<u8>) -> Option<Vec<u8>> {
    let soi = buf.windows(2).position(|w| w == [0xFF, 0xD8])?;
    if soi > 0 {
        buf.drain(..soi);
    }
    let eoi_rel = buf[2..].windows(2).position(|w| w == [0xFF, 0xD9])?;
    let end = 2 + eoi_rel + 2;
    let frame = buf[..end].to_vec();
    buf.drain(..end);
    Some(frame)
}
