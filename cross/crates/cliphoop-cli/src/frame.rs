use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use cliphoop_core::{Rect, RimMarkBox};
use serde::Serialize;

use crate::ffmpeg::{compute_720p_size, probe_video, HwAccelMode};

pub const DEFAULT_GRID_STEP: f64 = 0.1;

/// Pure RGB24 image buffer for zero-dependency grid, label, rim-box, and contact-sheet rendering.
#[derive(Debug, Clone)]
pub struct RgbImage {
    pub width: usize,
    pub height: usize,
    pub data: Vec<u8>,
}

impl RgbImage {
    pub fn new(width: usize, height: usize, bg: [u8; 3]) -> Self {
        let mut data = vec![0u8; width * height * 3];
        for px in data.as_chunks_mut::<3>().0 {
            *px = bg;
        }
        Self {
            width,
            height,
            data,
        }
    }

    pub fn from_raw(width: usize, height: usize, data: Vec<u8>) -> Result<Self, String> {
        let expected = width * height * 3;
        if data.len() != expected {
            return Err(format!(
                "RGB buffer size mismatch: expected {expected} bytes for {width}x{height}, got {}",
                data.len()
            ));
        }
        Ok(Self {
            width,
            height,
            data,
        })
    }

    #[inline]
    pub fn pixel(&self, x: usize, y: usize) -> [u8; 3] {
        let idx = (y * self.width + x) * 3;
        [self.data[idx], self.data[idx + 1], self.data[idx + 2]]
    }

    #[inline]
    pub fn set_pixel(&mut self, x: usize, y: usize, rgb: [u8; 3]) {
        if x < self.width && y < self.height {
            let idx = (y * self.width + x) * 3;
            self.data[idx] = rgb[0];
            self.data[idx + 1] = rgb[1];
            self.data[idx + 2] = rgb[2];
        }
    }

    #[inline]
    pub fn blend_pixel(&mut self, x: usize, y: usize, rgb: [u8; 3], alpha: f32) {
        if x < self.width && y < self.height {
            let idx = (y * self.width + x) * 3;
            let inv = 1.0 - alpha;
            for c in 0..3 {
                let blended = self.data[idx + c] as f32 * inv + rgb[c] as f32 * alpha;
                self.data[idx + c] = blended.round().clamp(0.0, 255.0) as u8;
            }
        }
    }

    pub fn fill_rect_alpha(&mut self, x: usize, y: usize, w: usize, h: usize, rgb: [u8; 3], alpha: f32) {
        let x_end = (x + w).min(self.width);
        let y_end = (y + h).min(self.height);
        for py in y..y_end {
            for px in x..x_end {
                self.blend_pixel(px, py, rgb, alpha);
            }
        }
    }

    pub fn draw_hline_alpha(&mut self, y: usize, x0: usize, x1: usize, rgb: [u8; 3], alpha: f32) {
        if y >= self.height {
            return;
        }
        let start = x0.min(self.width.saturating_sub(1));
        let end = x1.min(self.width.saturating_sub(1));
        for x in start..=end {
            self.blend_pixel(x, y, rgb, alpha);
        }
    }

    pub fn draw_vline_alpha(&mut self, x: usize, y0: usize, y1: usize, rgb: [u8; 3], alpha: f32) {
        if x >= self.width {
            return;
        }
        let start = y0.min(self.height.saturating_sub(1));
        let end = y1.min(self.height.saturating_sub(1));
        for y in start..=end {
            self.blend_pixel(x, y, rgb, alpha);
        }
    }

    pub fn draw_rect_outline(
        &mut self,
        x0: usize,
        y0: usize,
        x1: usize,
        y1: usize,
        thickness: usize,
        rgb: [u8; 3],
    ) {
        if self.width == 0 || self.height == 0 || x0 > x1 || y0 > y1 {
            return;
        }
        let x1 = x1.min(self.width - 1);
        let y1 = y1.min(self.height - 1);
        let t = thickness.max(1);
        for dt in 0..t {
            let ty = (y0 + dt).min(y1);
            let by = y1.saturating_sub(dt).max(y0);
            for x in x0..=x1 {
                self.set_pixel(x, ty, rgb);
                self.set_pixel(x, by, rgb);
            }
            let lx = (x0 + dt).min(x1);
            let rx = x1.saturating_sub(dt).max(x0);
            for y in y0..=y1 {
                self.set_pixel(lx, y, rgb);
                self.set_pixel(rx, y, rgb);
            }
        }
    }

    pub fn resize_nearest(&self, dst_w: usize, dst_h: usize) -> Self {
        let mut out = Self::new(dst_w, dst_h, [0, 0, 0]);
        if self.width == 0 || self.height == 0 || dst_w == 0 || dst_h == 0 {
            return out;
        }
        for y in 0..dst_h {
            let sy = (y * self.height) / dst_h;
            for x in 0..dst_w {
                let sx = (x * self.width) / dst_w;
                out.set_pixel(x, y, self.pixel(sx, sy));
            }
        }
        out
    }

    pub fn blit(&mut self, src: &RgbImage, dst_x: usize, dst_y: usize) {
        for sy in 0..src.height {
            let ty = dst_y + sy;
            if ty >= self.height {
                break;
            }
            let copy_w = src.width.min(self.width.saturating_sub(dst_x));
            let src_start = sy * src.width * 3;
            let dst_start = (ty * self.width + dst_x) * 3;
            self.data[dst_start..dst_start + copy_w * 3]
                .copy_from_slice(&src.data[src_start..src_start + copy_w * 3]);
        }
    }
}

/// Compact 5x7 uppercase/digit/symbol bitmap font for crisp, font-free coordinate & timestamp labels.
fn glyph_5x7(ch: char) -> [u8; 7] {
    match ch.to_ascii_uppercase() {
        '0' => [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        '1' => [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        '2' => [0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F],
        '3' => [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E],
        '4' => [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
        '5' => [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        '6' => [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E],
        '7' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        '8' => [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
        '9' => [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        'A' => [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'B' => [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        'C' => [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        'D' => [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C],
        'E' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        'F' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        'G' => [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0E],
        'H' => [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'I' => [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        'L' => [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        'M' => [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        'N' => [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11],
        'O' => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'P' => [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        'R' => [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        'S' => [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E],
        'T' => [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        'U' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'V' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        'W' => [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11],
        'X' => [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        'Y' => [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04],
        'Z' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        '.' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C],
        ',' => [0x00, 0x00, 0x00, 0x00, 0x04, 0x04, 0x08],
        ':' => [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00],
        '-' => [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00],
        '=' => [0x00, 0x00, 0x1F, 0x00, 0x1F, 0x00, 0x00],
        '/' => [0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10],
        '#' => [0x0A, 0x1F, 0x0A, 0x0A, 0x1F, 0x0A, 0x00],
        ' ' => [0x00; 7],
        _ => [0x00; 7],
    }
}

pub fn draw_text_badge(
    img: &mut RgbImage,
    text: &str,
    x: usize,
    y: usize,
    scale: usize,
    fg: [u8; 3],
    bg: [u8; 3],
) {
    let s = scale.max(1);
    let char_w = 6 * s;
    let char_h = 7 * s;
    let pad_x = 3 * s;
    let pad_y = 2 * s;
    let box_w = text.chars().count() * char_w + pad_x * 2;
    let box_h = char_h + pad_y * 2;

    img.fill_rect_alpha(x, y, box_w, box_h, bg, 0.72);

    for (ci, ch) in text.chars().enumerate() {
        let bitmap = glyph_5x7(ch);
        let gx = x + pad_x + ci * char_w;
        let gy = y + pad_y;
        for (row_idx, &row_bits) in bitmap.iter().enumerate() {
            for col_idx in 0..5 {
                if (row_bits & (1 << (4 - col_idx))) != 0 {
                    for dy in 0..s {
                        for dx in 0..s {
                            img.set_pixel(gx + col_idx * s + dx, gy + row_idx * s + dy, fg);
                        }
                    }
                }
            }
        }
    }
}

/// Draws a normalized 0..1 coordinate grid (default 0.1 step) with high-contrast labels.
pub fn draw_normalized_grid(frame: &RgbImage, step: f64) -> Result<RgbImage, String> {
    if !step.is_finite() || step <= 0.0 || step > 1.0 {
        return Err(format!("invalid grid step: {step} (expected 0 < step <= 1)"));
    }
    let mut out = frame.clone();
    let w = out.width;
    let h = out.height;
    if w < 2 || h < 2 {
        return Ok(out);
    }

    let line_rgb = [255, 230, 0]; // high-visibility yellow for normalized calibration grid
    let steps = (1.0 / step).round() as usize;
    let scale = if w >= 900 { 2 } else { 1 };

    for idx in 0..=steps {
        let ratio = (idx as f64 * step).min(1.0);
        let x = ((ratio * (w - 1) as f64).round() as usize).min(w - 1);
        let y = ((ratio * (h - 1) as f64).round() as usize).min(h - 1);
        out.draw_vline_alpha(x, 0, h - 1, line_rgb, 0.55);
        out.draw_hline_alpha(y, 0, w - 1, line_rgb, 0.55);
    }

    for idx in 1..steps {
        let ratio = (idx as f64 * step).min(1.0);
        let x = ((ratio * (w - 1) as f64).round() as usize).min(w - 1);
        let y = ((ratio * (h - 1) as f64).round() as usize).min(h - 1);
        let label = format!("{ratio:.1}");
        draw_text_badge(
            &mut out,
            &label,
            x.saturating_add(3).min(w.saturating_sub(32)),
            4,
            scale,
            line_rgb,
            [12, 12, 12],
        );
        draw_text_badge(
            &mut out,
            &label,
            4,
            y.saturating_sub(10 * scale),
            scale,
            line_rgb,
            [12, 12, 12],
        );
    }

    draw_text_badge(
        &mut out,
        "NORMALIZED X,Y 0-1",
        6,
        h.saturating_sub(14 * scale + 6),
        scale,
        line_rgb,
        [12, 12, 12],
    );
    Ok(out)
}

/// Draws a clear high-contrast red rim rectangle (`frame-marked.jpg`) on top of an image.
pub fn draw_rim_box_red(frame: &RgbImage, rim_box: Rect) -> RgbImage {
    let mut out = frame.clone();
    let w = out.width;
    let h = out.height;
    if w < 2 || h < 2 {
        return out;
    }

    let x0 = ((rim_box.x * (w - 1) as f64).round().clamp(0.0, (w - 1) as f64)) as usize;
    let y0 = ((rim_box.y * (h - 1) as f64).round().clamp(0.0, (h - 1) as f64)) as usize;
    let x1 = ((rim_box.max_x() * (w - 1) as f64)
        .round()
        .clamp(0.0, (w - 1) as f64)) as usize;
    let y1 = ((rim_box.max_y() * (h - 1) as f64)
        .round()
        .clamp(0.0, (h - 1) as f64)) as usize;

    let thickness = if w >= 900 { 3 } else { 2 };
    // Subtle dark halo outside the red box so it pops even against orange basketballs/backboards.
    out.draw_rect_outline(
        x0.saturating_sub(1),
        y0.saturating_sub(1),
        (x1 + 1).min(w - 1),
        (y1 + 1).min(h - 1),
        1,
        [15, 15, 15],
    );
    // Vivid red border
    out.draw_rect_outline(x0, y0, x1, y1, thickness, [255, 38, 38]);

    let scale = if w >= 900 { 2 } else { 1 };
    let label = format!(
        "RIM {:.2},{:.2},{:.2},{:.2}",
        rim_box.x, rim_box.y, rim_box.width, rim_box.height
    );
    let badge_h = 11 * scale;
    let label_y = if y0 >= badge_h + 4 {
        y0 - badge_h - 4
    } else {
        (y1 + 4).min(h.saturating_sub(badge_h + 2))
    };
    draw_text_badge(
        &mut out,
        &label,
        x0.min(w.saturating_sub(120 * scale)),
        label_y,
        scale,
        [255, 255, 255],
        [210, 28, 28],
    );
    out
}

/// Composites multiple timestamped frames into a single multi-timestamp reference contact sheet.
pub fn compose_multi_grid(
    tiles: &[(f64, RgbImage)],
    grid_step: f64,
    rim_box: Option<Rect>,
) -> Result<RgbImage, String> {
    if tiles.is_empty() {
        return Err("cannot compose multi-timestamp grid from zero frames".to_string());
    }
    let count = tiles.len();
    let cols = match count {
        1 => 1,
        2..=4 => 2,
        5..=9 => 3,
        _ => 4,
    };
    let rows = count.div_ceil(cols);

    let ref_w = tiles[0].1.width.max(2);
    let ref_h = tiles[0].1.height.max(2);
    // Keep each tile readable (~640px wide max) while preserving aspect ratio.
    let tile_w = ref_w.min(640);
    let tile_h = ((ref_h as f64 * (tile_w as f64 / ref_w as f64)).round() as usize).max(2);
    let gap = 8usize;

    let canvas_w = cols * tile_w + (cols + 1) * gap;
    let canvas_h = rows * tile_h + (rows + 1) * gap;
    let mut canvas = RgbImage::new(canvas_w, canvas_h, [20, 22, 26]);

    for (idx, (ts, frame)) in tiles.iter().enumerate() {
        let mut tile = if frame.width == tile_w && frame.height == tile_h {
            frame.clone()
        } else {
            frame.resize_nearest(tile_w, tile_h)
        };
        tile = draw_normalized_grid(&tile, grid_step)?;
        if let Some(rb) = rim_box {
            tile = draw_rim_box_red(&tile, rb);
        }
        let ts_label = format!("#{} T={:.1}S", idx + 1, ts);
        draw_text_badge(&mut tile, &ts_label, 8, 22, 2, [255, 255, 255], [20, 20, 24]);

        let col = idx % cols;
        let row = idx / cols;
        let dx = gap + col * (tile_w + gap);
        let dy = gap + row * (tile_h + gap);
        canvas.blit(&tile, dx, dy);
    }

    Ok(canvas)
}

/// Decodes a single analysis-resolution RGB24 frame at `timestamp` via FFmpeg seek.
pub fn decode_frame_at(
    video_path: &Path,
    timestamp: f64,
    out_size: (usize, usize),
    src_size: (usize, usize),
    rotate180: bool,
    hwaccel: HwAccelMode,
    ffmpeg_threads: usize,
) -> Result<RgbImage, String> {
    let (out_w, out_h) = out_size;
    let (src_w, src_h) = src_size;
    let mut filters = Vec::new();
    if out_w != src_w || out_h != src_h {
        filters.push(format!("scale={out_w}:{out_h}"));
    }
    if rotate180 {
        filters.push("hflip".to_string());
        filters.push("vflip".to_string());
    }
    let threads = ffmpeg_threads.max(1).to_string();
    let expected_bytes = out_w * out_h * 3;

    let run_once = |hw_arg: Option<&str>| -> Result<Vec<u8>, String> {
        let mut cmd = Command::new("ffmpeg");
        cmd.args(["-hide_banner", "-v", "error", "-threads", &threads]);
        if let Some(hw) = hw_arg {
            cmd.args(["-hwaccel", hw]);
        }
        if timestamp > 0.0 {
            cmd.args(["-ss", &format!("{timestamp:.3}")]);
        }
        cmd.arg("-i").arg(video_path);
        if !filters.is_empty() {
            cmd.args(["-vf", &filters.join(",")]);
        }
        cmd.args([
            "-frames:v",
            "1",
            "-f",
            "rawvideo",
            "-pix_fmt",
            "rgb24",
            "pipe:1",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

        let out = cmd
            .output()
            .map_err(|e| format!("failed to spawn ffmpeg frame decode: {e}"))?;
        if !out.status.success() {
            let stderr = String::from_utf8_lossy(&out.stderr);
            return Err(format!(
                "ffmpeg frame decode at {timestamp:.3}s failed: {}",
                stderr.trim()
            ));
        }
        if out.stdout.len() < expected_bytes {
            return Err(format!(
                "ffmpeg decoded incomplete frame at {timestamp:.3}s ({} < {expected_bytes} bytes)",
                out.stdout.len()
            ));
        }
        Ok(out.stdout[..expected_bytes].to_vec())
    };

    let hw_arg = hwaccel.resolve_arg();
    let bytes = match run_once(hw_arg) {
        Ok(b) => b,
        Err(first_err) if hw_arg.is_some() => run_once(None)
            .map_err(|e2| format!("{first_err}; CPU decode fallback also failed: {e2}"))?,
        Err(err) => return Err(err),
    };

    RgbImage::from_raw(out_w, out_h, bytes)
}

/// Encodes an RGB24 image buffer to a JPEG file via FFmpeg stdin pipe.
pub fn write_jpeg(img: &RgbImage, out_path: &Path) -> Result<(), String> {
    if let Some(parent) = out_path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("failed to create directory {}: {e}", parent.display()))?;
        }
    }
    let size_arg = format!("{}x{}", img.width, img.height);
    let mut child = Command::new("ffmpeg")
        .args([
            "-hide_banner",
            "-y",
            "-v",
            "error",
            "-f",
            "rawvideo",
            "-pix_fmt",
            "rgb24",
            "-s",
            &size_arg,
            "-i",
            "pipe:0",
            "-frames:v",
            "1",
            "-q:v",
            "2",
        ])
        .arg(out_path)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("failed to spawn ffmpeg JPEG encoder: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(&img.data)
            .map_err(|e| format!("failed to pipe RGB frame to ffmpeg: {e}"))?;
    }
    let output = child
        .wait_with_output()
        .map_err(|e| format!("failed to wait for ffmpeg JPEG encoder: {e}"))?;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!(
            "ffmpeg JPEG encode failed for {}: {}",
            out_path.display(),
            stderr.trim()
        ));
    }
    Ok(())
}

/// Parses comma-separated timestamp list `--times 5,15,30,45`.
pub fn parse_times_list(spec: &str) -> Result<Vec<f64>, String> {
    let mut out = Vec::new();
    for part in spec.split(',') {
        let trimmed = part.trim();
        if trimmed.is_empty() {
            continue;
        }
        let val: f64 = trimmed
            .parse()
            .map_err(|e| format!("invalid timestamp '{trimmed}' in --times: {e}"))?;
        if !val.is_finite() || val < 0.0 {
            return Err(format!("invalid timestamp '{trimmed}' in --times: must be >= 0"));
        }
        out.push(val);
    }
    if out.is_empty() {
        return Err("--times must contain at least one timestamp".to_string());
    }
    Ok(out)
}

/// Computes evenly distributed sample timestamps in [10%, 90%] of video duration for multi-frame grid.
pub fn sample_evenly_spaced_times(duration: f64, count: usize) -> Vec<f64> {
    let n = count.clamp(1, 16);
    if !duration.is_finite() || duration <= 0.2 {
        return vec![0.0];
    }
    if n == 1 {
        return vec![(duration * 0.5).min(1.0)];
    }
    let start = duration * 0.1;
    let end = (duration * 0.9).max(start + 0.05).min((duration - 0.1).max(0.0));
    let span = (end - start).max(0.0);
    (0..n)
        .map(|i| {
            let frac = i as f64 / (n - 1) as f64;
            ((start + span * frac) * 1000.0).round() / 1000.0
        })
        .collect()
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FrameExportReport {
    pub schema_version: u32,
    pub video: String,
    pub time: f64,
    pub duration: f64,
    pub width: usize,
    pub height: usize,
    pub source_width: usize,
    pub source_height: usize,
    pub rotate180: bool,
    pub grid_step: f64,
    pub frame: String,
    pub grid: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub marked: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub rim_box: Option<Rect>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub multi_grid: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub multi_times: Option<Vec<f64>>,
}

#[derive(Debug, Clone)]
pub struct FrameExportOptions {
    pub video: PathBuf,
    pub out_dir: PathBuf,
    pub time: Option<f64>,
    pub times: Option<Vec<f64>>,
    pub grid_count: Option<usize>,
    pub grid_step: f64,
    pub rotate180: bool,
    pub rim_box: Option<RimMarkBox>,
    pub hwaccel: HwAccelMode,
    pub ffmpeg_threads: usize,
}

pub fn run_frame_export(opts: &FrameExportOptions) -> Result<FrameExportReport, String> {
    if !opts.video.is_file() {
        return Err(format!("video not found: {}", opts.video.display()));
    }
    let meta = probe_video(&opts.video).map_err(|e| e.to_string())?;
    let duration = meta.duration;
    let (out_w, out_h) = compute_720p_size(meta.width, meta.height);

    let validate_ts = |ts: f64| -> Result<f64, String> {
        if !ts.is_finite() || ts < 0.0 || (duration > 0.0 && ts >= duration) {
            return Err(format!(
                "timestamp {ts}s outside video duration {duration:.3}s"
            ));
        }
        Ok((ts * 1000.0).round() / 1000.0)
    };

    let multi_times: Option<Vec<f64>> = if let Some(ref explicit) = opts.times {
        let mut parsed = Vec::with_capacity(explicit.len());
        for &t in explicit {
            parsed.push(validate_ts(t)?);
        }
        Some(parsed)
    } else if let Some(cnt) = opts.grid_count {
        if cnt < 2 {
            return Err("--grid-count must be >= 2".to_string());
        }
        Some(sample_evenly_spaced_times(duration, cnt))
    } else {
        None
    };

    let primary_time = if let Some(t) = opts.time {
        validate_ts(t)?
    } else if let Some(ref mt) = multi_times {
        mt[0]
    } else {
        let default_t = if duration > 0.0 {
            1.0_f64.min((duration / 2.0).max(0.0))
        } else {
            0.0
        };
        (default_t * 1000.0).round() / 1000.0
    };

    std::fs::create_dir_all(&opts.out_dir).map_err(|e| {
        format!(
            "cannot create output directory {}: {e}",
            opts.out_dir.display()
        )
    })?;

    let primary_frame = decode_frame_at(
        &opts.video,
        primary_time,
        (out_w, out_h),
        (meta.width, meta.height),
        opts.rotate180,
        opts.hwaccel,
        opts.ffmpeg_threads,
    )?;

    let frame_path = opts.out_dir.join("frame.jpg");
    let grid_path = opts.out_dir.join("frame-grid.jpg");
    write_jpeg(&primary_frame, &frame_path)?;

    let grid_img = draw_normalized_grid(&primary_frame, opts.grid_step)?;
    write_jpeg(&grid_img, &grid_path)?;

    let (marked_path_str, rim_rect) = if let Some(mark) = opts.rim_box {
        let marked_img = draw_rim_box_red(&grid_img, mark.rect);
        let marked_path = opts.out_dir.join("frame-marked.jpg");
        write_jpeg(&marked_img, &marked_path)?;
        (Some(marked_path.display().to_string()), Some(mark.rect))
    } else {
        (None, None)
    };

    let multi_grid_path_str = if let Some(ref times) = multi_times {
        let mut tiles = Vec::with_capacity(times.len());
        for &ts in times {
            let img = if (ts - primary_time).abs() < 1e-3 {
                primary_frame.clone()
            } else {
                decode_frame_at(
                    &opts.video,
                    ts,
                    (out_w, out_h),
                    (meta.width, meta.height),
                    opts.rotate180,
                    opts.hwaccel,
                    opts.ffmpeg_threads,
                )?
            };
            tiles.push((ts, img));
        }
        let sheet = compose_multi_grid(&tiles, opts.grid_step, rim_rect)?;
        let sheet_path = opts.out_dir.join("frame-multi-grid.jpg");
        write_jpeg(&sheet, &sheet_path)?;
        Some(sheet_path.display().to_string())
    } else {
        None
    };

    Ok(FrameExportReport {
        schema_version: 1,
        video: opts.video.display().to_string(),
        time: primary_time,
        duration,
        width: out_w,
        height: out_h,
        source_width: meta.width,
        source_height: meta.height,
        rotate180: opts.rotate180,
        grid_step: opts.grid_step,
        frame: frame_path.display().to_string(),
        grid: grid_path.display().to_string(),
        marked: marked_path_str,
        rim_box: rim_rect,
        multi_grid: multi_grid_path_str,
        multi_times,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ffmpeg;

    #[test]
    fn draws_grid_red_rim_box_and_multi_sheet_offline() {
        let base = RgbImage::new(320, 180, [40, 50, 60]);
        let grid = draw_normalized_grid(&base, 0.1).expect("grid draws");
        assert_eq!(grid.width, 320);
        assert_eq!(grid.height, 180);
        // Line at x=0 should have yellow blend
        let px_on_grid = grid.pixel(0, 90);
        assert!(px_on_grid[0] > 100 && px_on_grid[1] > 100);

        let rb = Rect::new(0.4, 0.2, 0.2, 0.15);
        let marked = draw_rim_box_red(&grid, rb);
        let rx0 = (0.4 * 319.0_f64).round() as usize;
        let ry0 = (0.2 * 179.0_f64).round() as usize;
        let red_px = marked.pixel(rx0, ry0);
        assert_eq!(red_px, [255, 38, 38], "rim box border must be vivid red");

        let tiles = vec![
            (2.0, base.clone()),
            (4.0, base.clone()),
            (6.0, base.clone()),
            (8.0, base),
        ];
        let sheet = compose_multi_grid(&tiles, 0.1, Some(rb)).expect("multi-grid sheet");
        // 2x2 grid of 320x180 tiles with 8px gaps
        assert_eq!(sheet.width, 2 * 320 + 3 * 8);
        assert_eq!(sheet.height, 2 * 180 + 3 * 8);
    }

    #[test]
    fn parses_times_and_samples_evenly() {
        assert_eq!(parse_times_list("1, 5.5, 10").unwrap(), vec![1.0, 5.5, 10.0]);
        assert!(parse_times_list("-1,2").is_err());
        let sampled = sample_evenly_spaced_times(100.0, 5);
        assert_eq!(sampled, vec![10.0, 30.0, 50.0, 70.0, 90.0]);
    }

    #[test]
    fn synthetic_video_frame_export_single_marked_and_multi_grid() {
        if ffmpeg::ffmpeg_version().is_none() {
            return;
        }
        let tmp = std::env::temp_dir().join(format!(
            "cliphoop_frame_test_{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();

        let synth = tmp.join("synth.mp4");
        let status = Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc=duration=5:size=640x360:rate=30",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
            ])
            .arg(&synth)
            .status()
            .expect("ffmpeg synth");
        assert!(status.success());

        let out_dir = tmp.join("frames");
        let report = run_frame_export(&FrameExportOptions {
            video: synth.clone(),
            out_dir: out_dir.clone(),
            time: Some(1.5),
            times: None,
            grid_count: Some(4),
            grid_step: DEFAULT_GRID_STEP,
            rotate180: true,
            rim_box: Some(RimMarkBox::new(Rect::new(0.42, 0.18, 0.16, 0.10))),
            hwaccel: HwAccelMode::Auto,
            ffmpeg_threads: 2,
        })
        .expect("frame export");

        assert!(Path::new(&report.frame).is_file());
        assert!(Path::new(&report.grid).is_file());
        assert!(Path::new(report.marked.as_deref().unwrap()).is_file());
        assert!(Path::new(report.multi_grid.as_deref().unwrap()).is_file());
        assert_eq!(report.multi_times.as_ref().map(Vec::len), Some(4));
        assert!(report.rotate180);
        assert_eq!(report.width, 640);
        assert_eq!(report.height, 360);

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
