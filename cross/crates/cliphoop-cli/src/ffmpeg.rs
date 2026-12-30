use std::io::{BufReader, Read};
use std::path::Path;
use std::process::{Child, ChildStdout, Command, Stdio};

use cliphoop_core::{
    ClipFrameDecoder, ClipGroupingInput, FrameSource, VideoAnalysisError, VideoFrame, VideoMetadata,
};
use serde_json::Value;

/// Hardware decoding acceleration preference for FFmpeg subprocesses.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HwAccelMode {
    Auto,
    None,
    VideoToolbox,
    D3d11va,
    Vaapi,
}

impl HwAccelMode {
    pub fn resolve_arg(self) -> Option<&'static str> {
        match self {
            Self::None => None,
            Self::VideoToolbox => Some("videotoolbox"),
            Self::D3d11va => Some("d3d11va"),
            Self::Vaapi => Some("vaapi"),
            Self::Auto => {
                #[cfg(target_os = "macos")]
                {
                    Some("videotoolbox")
                }
                #[cfg(target_os = "windows")]
                {
                    Some("d3d11va")
                }
                #[cfg(target_os = "linux")]
                {
                    Some("auto")
                }
                #[cfg(not(any(target_os = "macos", target_os = "windows", target_os = "linux")))]
                {
                    None
                }
            }
        }
    }
}

/// FFmpeg decode tuning options (platform hwaccel with CPU fallback + thread cap).
#[derive(Debug, Clone, Copy)]
pub struct FfmpegDecodeOptions {
    pub hwaccel: HwAccelMode,
    pub threads: usize,
}

impl Default for FfmpegDecodeOptions {
    fn default() -> Self {
        Self {
            hwaccel: HwAccelMode::Auto,
            threads: 4,
        }
    }
}

/// Returns the first line of `ffmpeg -version`, if FFmpeg is installed on PATH.
pub fn ffmpeg_version() -> Option<String> {
    let output = Command::new("ffmpeg").arg("-version").output().ok()?;
    if !output.status.success() {
        return None;
    }
    let stdout = String::from_utf8_lossy(&output.stdout);
    stdout.lines().next().map(|s| s.trim().to_string())
}

/// Probes display dimensions, frame rate, and duration via `ffprobe`.
pub fn probe_video(path: &Path) -> Result<VideoMetadata, VideoAnalysisError> {
    let output = Command::new("ffprobe")
        .args([
            "-v",
            "error",
            "-select_streams",
            "v:0",
            "-show_entries",
            "stream=width,height,r_frame_rate,avg_frame_rate,duration:stream_tags=rotate:stream_side_data=rotation:format=duration",
            "-of",
            "json",
        ])
        .arg(path)
        .output()
        .map_err(|e| VideoAnalysisError::VideoLoadFailed(format!("ffprobe spawn failed: {e}")))?;

    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(VideoAnalysisError::VideoLoadFailed(format!(
            "ffprobe failed: {}",
            stderr.trim()
        )));
    }

    let root: Value = serde_json::from_slice(&output.stdout)
        .map_err(|e| VideoAnalysisError::VideoLoadFailed(format!("ffprobe JSON error: {e}")))?;

    let stream = root
        .get("streams")
        .and_then(Value::as_array)
        .and_then(|arr| arr.first())
        .ok_or(VideoAnalysisError::VideoTrackNotFound)?;

    let raw_w = stream.get("width").and_then(Value::as_u64).unwrap_or(0) as usize;
    let raw_h = stream.get("height").and_then(Value::as_u64).unwrap_or(0) as usize;
    if raw_w == 0 || raw_h == 0 {
        return Err(VideoAnalysisError::VideoTrackNotFound);
    }

    let rotation = extract_rotation_degrees(stream);
    let swaps_axes = rotation.abs() % 180 == 90;
    let (width, height) = if swaps_axes {
        (raw_h, raw_w)
    } else {
        (raw_w, raw_h)
    };

    let fps = stream
        .get("avg_frame_rate")
        .and_then(Value::as_str)
        .and_then(parse_fraction)
        .filter(|&v| v > 1.0 && v < 1000.0)
        .or_else(|| {
            stream
                .get("r_frame_rate")
                .and_then(Value::as_str)
                .and_then(parse_fraction)
                .filter(|&v| v > 1.0 && v < 1000.0)
        })
        .unwrap_or(30.0);

    let duration = stream
        .get("duration")
        .and_then(parse_json_f64)
        .or_else(|| {
            root.get("format")
                .and_then(|f| f.get("duration"))
                .and_then(parse_json_f64)
        })
        .unwrap_or(0.0);

    Ok(VideoMetadata {
        width,
        height,
        fps,
        duration,
    })
}

/// Computes 720p-capped even dimensions preserving display aspect ratio.
pub fn compute_720p_size(display_w: usize, display_h: usize) -> (usize, usize) {
    let w = display_w as f64;
    let h = display_h as f64;
    let (max_w, max_h) = if display_w >= display_h {
        (1280.0, 720.0)
    } else {
        (720.0, 1280.0)
    };
    let scale = (max_w / w).min(max_h / h).min(1.0);
    let out_w = ((((w * scale) / 2.0).round() as usize) * 2).max(2);
    let out_h = ((((h * scale) / 2.0).round() as usize) * 2).max(2);
    (out_w, out_h)
}

/// FFmpeg subprocess RGB24 frame decoder with 720p cap, platform hwaccel + CPU fallback, and thread limit.
pub struct FfmpegFrameSource {
    child: Child,
    stdout: BufReader<ChildStdout>,
    metadata: VideoMetadata,
    start_time: f64,
    frame_index: usize,
    frame_bytes: usize,
    rotate180: bool,
    active_hwaccel: Option<&'static str>,
    prefetched_first: Option<VideoFrame>,
}

impl FfmpegFrameSource {
    pub fn open(
        path: &Path,
        start_time: Option<f64>,
        end_time: Option<f64>,
        rotate180: bool,
        decode_opts: FfmpegDecodeOptions,
    ) -> Result<Self, VideoAnalysisError> {
        Self::open_with_cap(path, start_time, end_time, rotate180, decode_opts, Some(720))
    }

    pub fn open_with_cap(
        path: &Path,
        start_time: Option<f64>,
        end_time: Option<f64>,
        rotate180: bool,
        decode_opts: FfmpegDecodeOptions,
        max_short_side: Option<usize>,
    ) -> Result<Self, VideoAnalysisError> {
        Self::open_sampled(
            path,
            start_time,
            end_time,
            rotate180,
            decode_opts,
            max_short_side,
            None,
        )
    }

    /// Opens the decoder with an optional sampled frame rate (`fps=` filter), used by the
    /// wide-recall 8 fps rim/ball scanner.
    #[allow(clippy::too_many_arguments)]
    pub fn open_sampled(
        path: &Path,
        start_time: Option<f64>,
        end_time: Option<f64>,
        rotate180: bool,
        decode_opts: FfmpegDecodeOptions,
        max_short_side: Option<usize>,
        max_fps: Option<f64>,
    ) -> Result<Self, VideoAnalysisError> {
        if !path.exists() {
            return Err(VideoAnalysisError::VideoLoadFailed(format!(
                "video not found: {}",
                path.display()
            )));
        }
        let probed = probe_video(path)?;
        let (out_w, out_h) = match max_short_side {
            Some(720) => compute_720p_size(probed.width, probed.height),
            Some(cap) => {
                let scale = (cap as f64 / probed.width.min(probed.height) as f64).min(1.0);
                let ow = ((((probed.width as f64 * scale) / 2.0).round() as usize) * 2).max(2);
                let oh = ((((probed.height as f64 * scale) / 2.0).round() as usize) * 2).max(2);
                (ow, oh)
            }
            None => (probed.width, probed.height),
        };
        let start = start_time.unwrap_or(0.0).max(0.0);

        let mut filters: Vec<String> = Vec::new();
        let effective_fps = if let Some(target) = max_fps.filter(|f| f.is_finite() && *f > 0.0) {
            let target = target.min(probed.fps).max(1.0);
            if target < probed.fps - 1e-3 || probed.fps > 32.0 {
                filters.push(format!("fps={target:.4}"));
            }
            target
        } else if probed.fps > 32.0 {
            filters.push("fps=30".to_string());
            30.0
        } else {
            probed.fps
        };
        if out_w != probed.width || out_h != probed.height {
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

        let frame_bytes = out_w * out_h * 3;
        let metadata = VideoMetadata {
            width: out_w,
            height: out_h,
            fps: effective_fps,
            duration: probed.duration,
        };
        let threads = decode_opts.threads.max(1);

        // Try hardware-accelerated decode first; automatically fall back to pure CPU if first frame fails.
        if let Some(hw) = decode_opts.hwaccel.resolve_arg() {
            if let Ok(mut src) = Self::spawn(
                path,
                start,
                duration_arg,
                &filters,
                Some(hw),
                threads,
                metadata.clone(),
                frame_bytes,
                rotate180,
            ) {
                if let Ok(Some(first)) = src.read_raw_frame() {
                    src.prefetched_first = Some(first);
                    return Ok(src);
                }
            }
        }

        Self::spawn(
            path,
            start,
            duration_arg,
            &filters,
            None,
            threads,
            metadata,
            frame_bytes,
            rotate180,
        )
    }

    pub fn active_hwaccel(&self) -> Option<&'static str> {
        self.active_hwaccel
    }

    #[allow(clippy::too_many_arguments)]
    fn spawn(
        path: &Path,
        start: f64,
        duration_arg: Option<f64>,
        filters: &[String],
        hwaccel: Option<&'static str>,
        threads: usize,
        metadata: VideoMetadata,
        frame_bytes: usize,
        rotate180: bool,
    ) -> Result<Self, VideoAnalysisError> {
        let mut cmd = Command::new("ffmpeg");
        cmd.args(["-hide_banner", "-loglevel", "error"]);
        if let Some(hw) = hwaccel {
            cmd.args(["-hwaccel", hw]);
        }
        cmd.args(["-threads", &threads.to_string()]);
        if start > 0.0 {
            cmd.args(["-ss", &format!("{start:.6}")]);
        }
        cmd.arg("-i").arg(path);
        if let Some(dur) = duration_arg {
            cmd.args(["-t", &format!("{dur:.6}")]);
        }
        if !filters.is_empty() {
            cmd.args(["-vf", &filters.join(",")]);
        }
        cmd.args([
            "-threads",
            &threads.to_string(),
            "-f",
            "rawvideo",
            "-pix_fmt",
            "rgb24",
            "pipe:1",
        ]);
        cmd.stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());

        let mut child = cmd.spawn().map_err(|e| {
            VideoAnalysisError::ReaderCreationFailed(format!("ffmpeg spawn failed: {e}"))
        })?;
        let stdout = child.stdout.take().ok_or_else(|| {
            VideoAnalysisError::ReaderCreationFailed("failed to capture ffmpeg stdout".to_string())
        })?;

        Ok(Self {
            child,
            stdout: BufReader::with_capacity(frame_bytes * 2, stdout),
            metadata,
            start_time: start,
            frame_index: 0,
            frame_bytes,
            rotate180,
            active_hwaccel: hwaccel,
            prefetched_first: None,
        })
    }

    fn read_raw_frame(&mut self) -> Result<Option<VideoFrame>, VideoAnalysisError> {
        let mut buf = vec![0u8; self.frame_bytes];
        let mut offset = 0usize;
        while offset < self.frame_bytes {
            match self.stdout.read(&mut buf[offset..]) {
                Ok(0) => return Ok(None),
                Ok(n) => offset += n,
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(e) => {
                    return Err(VideoAnalysisError::VideoLoadFailed(format!(
                        "ffmpeg pipe read failed: {e}"
                    )));
                }
            }
        }

        let timestamp = self.start_time + (self.frame_index as f64 / self.metadata.fps.max(1.0));
        self.frame_index += 1;
        Ok(Some(VideoFrame {
            width: self.metadata.width,
            height: self.metadata.height,
            data: buf,
            timestamp,
        }))
    }
}

impl FrameSource for FfmpegFrameSource {
    fn metadata(&self) -> &VideoMetadata {
        &self.metadata
    }

    fn next_frame(&mut self) -> Result<Option<VideoFrame>, VideoAnalysisError> {
        if let Some(first) = self.prefetched_first.take() {
            return Ok(Some(first));
        }
        self.read_raw_frame()
    }

    fn applied_rotate180(&self) -> bool {
        self.rotate180
    }
}

impl Drop for FfmpegFrameSource {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/// FFmpeg-backed `ClipFrameDecoder` for `SerialShooterGroupingPipeline`.
pub struct FfmpegClipDecoder {
    pub options: FfmpegDecodeOptions,
}

impl FfmpegClipDecoder {
    pub fn new(options: FfmpegDecodeOptions) -> Self {
        Self { options }
    }
}

impl ClipFrameDecoder for FfmpegClipDecoder {
    fn open_stream(
        &self,
        input: &ClipGroupingInput,
        start_time: Option<f64>,
        end_time: Option<f64>,
        max_short_side: Option<usize>,
    ) -> Result<Box<dyn FrameSource>, VideoAnalysisError> {
        let src = FfmpegFrameSource::open_with_cap(
            Path::new(&input.video_path),
            start_time,
            end_time,
            input.rotate180,
            self.options,
            max_short_side,
        )?;
        Ok(Box::new(src))
    }
}

fn extract_rotation_degrees(stream: &Value) -> i64 {
    if let Some(rot) = stream
        .get("tags")
        .and_then(|t| t.get("rotate"))
        .and_then(Value::as_str)
        .and_then(|s| s.parse::<i64>().ok())
    {
        return rot;
    }
    if let Some(side_data) = stream.get("side_data_list").and_then(Value::as_array) {
        for item in side_data {
            if let Some(rot) = item.get("rotation").and_then(Value::as_i64) {
                return rot;
            }
        }
    }
    0
}

fn parse_fraction(s: &str) -> Option<f64> {
    if let Some((num, den)) = s.split_once('/') {
        let n: f64 = num.parse().ok()?;
        let d: f64 = den.parse().ok()?;
        if d > 0.0 {
            Some(n / d)
        } else {
            None
        }
    } else {
        s.parse::<f64>().ok()
    }
}

fn parse_json_f64(v: &Value) -> Option<f64> {
    v.as_f64()
        .or_else(|| v.as_str().and_then(|s| s.parse::<f64>().ok()))
}
