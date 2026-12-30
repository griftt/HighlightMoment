use std::env;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::media::types::{HardwareEncoderInfo, MediaCapabilities, DEFAULT_FFMPEG_THREADS};

#[derive(Debug, Clone)]
pub struct FfmpegBinaries {
    pub ffmpeg: PathBuf,
    pub ffprobe: PathBuf,
    pub from_bundled: bool,
}

#[cfg(target_os = "windows")]
const FFMPEG_EXE: &str = "ffmpeg.exe";
#[cfg(not(target_os = "windows"))]
const FFMPEG_EXE: &str = "ffmpeg";

#[cfg(target_os = "windows")]
const FFPROBE_EXE: &str = "ffprobe.exe";
#[cfg(not(target_os = "windows"))]
const FFPROBE_EXE: &str = "ffprobe";

pub fn preferred_hwaccel() -> Option<&'static str> {
    #[cfg(target_os = "windows")]
    {
        Some("d3d11va")
    }
    #[cfg(target_os = "macos")]
    {
        Some("videotoolbox")
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    {
        None
    }
}

pub fn candidate_h264_encoders() -> &'static [&'static str] {
    #[cfg(target_os = "windows")]
    {
        &["h264_nvenc", "h264_qsv", "h264_amf", "libx264"]
    }
    #[cfg(target_os = "macos")]
    {
        &["h264_videotoolbox", "libx264"]
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    {
        &["libx264"]
    }
}

fn is_executable_file(path: &Path) -> bool {
    path.is_file()
}

fn find_in_path(binary_name: &str) -> Option<PathBuf> {
    if let Some(paths) = env::var_os("PATH") {
        for dir in env::split_paths(&paths) {
            let candidate = dir.join(binary_name);
            if is_executable_file(&candidate) {
                return Some(candidate);
            }
        }
    }

    #[cfg(target_os = "macos")]
    {
        for fallback_dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let candidate = Path::new(fallback_dir).join(binary_name);
            if is_executable_file(&candidate) {
                return Some(candidate);
            }
        }
    }

    None
}

pub fn resolve_ffmpeg_binaries(resource_dir: Option<&Path>) -> Result<FfmpegBinaries, String> {
    if let Some(res_dir) = resource_dir {
        let bundled_ffmpeg = res_dir.join("ffmpeg").join(FFMPEG_EXE);
        let bundled_ffprobe = res_dir.join("ffmpeg").join(FFPROBE_EXE);
        if is_executable_file(&bundled_ffmpeg) && is_executable_file(&bundled_ffprobe) {
            return Ok(FfmpegBinaries {
                ffmpeg: bundled_ffmpeg,
                ffprobe: bundled_ffprobe,
                from_bundled: true,
            });
        }
    }

    if let (Ok(ffmpeg_env), Ok(ffprobe_env)) = (
        env::var("CLIPHOOP_FFMPEG_PATH"),
        env::var("CLIPHOOP_FFPROBE_PATH"),
    ) {
        let ffmpeg = PathBuf::from(ffmpeg_env);
        let ffprobe = PathBuf::from(ffprobe_env);
        if is_executable_file(&ffmpeg) && is_executable_file(&ffprobe) {
            return Ok(FfmpegBinaries {
                ffmpeg,
                ffprobe,
                from_bundled: false,
            });
        }
    }

    let ffmpeg = find_in_path(FFMPEG_EXE).ok_or_else(|| {
        "FFmpeg binary not found in bundled resources or system PATH".to_string()
    })?;
    let ffprobe = find_in_path(FFPROBE_EXE).ok_or_else(|| {
        "FFprobe binary not found in bundled resources or system PATH".to_string()
    })?;

    Ok(FfmpegBinaries {
        ffmpeg,
        ffprobe,
        from_bundled: false,
    })
}

fn encoder_listed(ffmpeg_bin: &Path, encoder_name: &str) -> bool {
    let output = Command::new(ffmpeg_bin)
        .args(["-hide_banner", "-encoders"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output();

    match output {
        Ok(out) if out.status.success() => {
            String::from_utf8_lossy(&out.stdout).contains(encoder_name)
        }
        _ => false,
    }
}

fn encoder_smoke_test(ffmpeg_bin: &Path, encoder_name: &str) -> bool {
    let status = Command::new(ffmpeg_bin)
        .args([
            "-hide_banner",
            "-v",
            "error",
            "-threads",
            "2",
            "-f",
            "lavfi",
            "-i",
            "color=c=black:s=128x128:d=0.04:r=25",
            "-frames:v",
            "1",
            "-c:v",
            encoder_name,
            "-pix_fmt",
            "yuv420p",
            "-f",
            "null",
            "-",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();

    matches!(status, Ok(s) if s.success())
}

pub fn detect_best_h264_encoder(ffmpeg_bin: &Path) -> HardwareEncoderInfo {
    for &candidate in candidate_h264_encoders() {
        if candidate == "libx264" {
            return HardwareEncoderInfo {
                name: "libx264".to_string(),
                is_hardware: false,
                platform: env::consts::OS.to_string(),
            };
        }

        if encoder_listed(ffmpeg_bin, candidate) && encoder_smoke_test(ffmpeg_bin, candidate) {
            return HardwareEncoderInfo {
                name: candidate.to_string(),
                is_hardware: true,
                platform: env::consts::OS.to_string(),
            };
        }
    }

    HardwareEncoderInfo {
        name: "libx264".to_string(),
        is_hardware: false,
        platform: env::consts::OS.to_string(),
    }
}

pub fn detect_media_capabilities(resource_dir: Option<&Path>) -> MediaCapabilities {
    match resolve_ffmpeg_binaries(resource_dir) {
        Ok(bins) => {
            let best = detect_best_h264_encoder(&bins.ffmpeg);
            MediaCapabilities {
                available: true,
                ffmpeg_path: Some(bins.ffmpeg.display().to_string()),
                ffprobe_path: Some(bins.ffprobe.display().to_string()),
                from_bundled: bins.from_bundled,
                preferred_hwaccel: preferred_hwaccel().map(str::to_string),
                best_h264_encoder: Some(best),
                default_threads: DEFAULT_FFMPEG_THREADS,
            }
        }
        Err(_) => MediaCapabilities {
            available: false,
            ffmpeg_path: None,
            ffprobe_path: None,
            from_bundled: false,
            preferred_hwaccel: preferred_hwaccel().map(str::to_string),
            best_h264_encoder: None,
            default_threads: DEFAULT_FFMPEG_THREADS,
        },
    }
}
