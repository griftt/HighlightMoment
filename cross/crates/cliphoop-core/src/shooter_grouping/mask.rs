use crate::geometry::Rect;
use crate::preprocess::LetterboxParams;
use crate::shooter_grouping::algorithms::{JerseyColorSample, SimpleIoUTracker};

/// Neutral gray fill (0.45 * 255 ≈ 115) matching `PersonMaskHelper.swift` & `manifest.json`.
pub const NEUTRAL_GRAY_U8: u8 = 115;

/// Owned packed RGB24 image buffer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RgbImage {
    pub width: usize,
    pub height: usize,
    pub data: Vec<u8>,
}

impl RgbImage {
    pub fn new(width: usize, height: usize, data: Vec<u8>) -> Self {
        Self {
            width,
            height,
            data,
        }
    }
}

/// Decoded single person instance mask in crop-aligned grid space.
#[derive(Debug, Clone)]
pub struct InstanceMask {
    pub confidence: f32,
    pub width: usize,
    pub height: usize,
    /// Soft probabilities in `[0.0, 1.0]` over the active (un-letterboxed) crop grid.
    pub alpha: Vec<f32>,
    pub area_ratio: f64,
    pub centroid_x: f64,
    pub centroid_y: f64,
}

/// Quality metrics for the selected center person instance (aligned with `PersonMaskHelper`).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CenterInstanceQuality {
    pub coverage: f64,
    pub center_offset: f64,
}

/// Picks the person instance closest to crop center `(0.5, 0.5)` with area bonus,
/// 1:1 matching `PersonMaskHelper.selectCenterInstance`:
/// - filters `area_ratio >= 0.03`
/// - minimizes `hypot(cx - 0.5, cy - 0.5) - min(0.15, area_ratio * 0.35)`.
pub fn select_center_instance(instances: &[InstanceMask]) -> Option<usize> {
    let mut best_idx: Option<usize> = None;
    let mut best_score = f64::INFINITY;

    for (idx, inst) in instances.iter().enumerate() {
        if inst.area_ratio < 0.03 {
            continue;
        }
        let dist = (inst.centroid_x - 0.5).hypot(inst.centroid_y - 0.5)
            - (inst.area_ratio * 0.35).min(0.15);
        if dist < best_score {
            best_score = dist;
            best_idx = Some(idx);
        }
    }
    best_idx.or_else(|| (!instances.is_empty()).then_some(0))
}

/// Measures coverage and center offset of the chosen center instance.
pub fn measure_center_instance_quality(instances: &[InstanceMask]) -> Option<CenterInstanceQuality> {
    let idx = select_center_instance(instances)?;
    let inst = &instances[idx];
    if inst.area_ratio <= 0.0 {
        return None;
    }
    Some(CenterInstanceQuality {
        coverage: inst.area_ratio,
        center_offset: (inst.centroid_x - 0.5).hypot(inst.centroid_y - 0.5),
    })
}

/// Blends the RGB crop with neutral gray `RGB(115, 115, 115)` using `mask` (bilinear upsampled).
pub fn apply_mask_neutral_gray(crop: &RgbImage, mask: &InstanceMask) -> RgbImage {
    if crop.width == 0 || crop.height == 0 || mask.width == 0 || mask.height == 0 {
        return crop.clone();
    }

    let mut out = vec![NEUTRAL_GRAY_U8; crop.width * crop.height * 3];
    let bg = f32::from(NEUTRAL_GRAY_U8);
    let mw = mask.width;
    let mh = mask.height;

    for y in 0..crop.height {
        let my = (((y as f64 + 0.5) * mh as f64 / crop.height as f64) - 0.5)
            .clamp(0.0, (mh - 1) as f64);
        let y0 = my.floor() as usize;
        let y1 = (y0 + 1).min(mh - 1);
        let wy = (my - y0 as f64) as f32;

        for x in 0..crop.width {
            let mx = (((x as f64 + 0.5) * mw as f64 / crop.width as f64) - 0.5)
                .clamp(0.0, (mw - 1) as f64);
            let x0 = mx.floor() as usize;
            let x1 = (x0 + 1).min(mw - 1);
            let wx = (mx - x0 as f64) as f32;

            let a00 = mask.alpha[y0 * mw + x0];
            let a01 = mask.alpha[y0 * mw + x1];
            let a10 = mask.alpha[y1 * mw + x0];
            let a11 = mask.alpha[y1 * mw + x1];
            let a = (a00 * (1.0 - wx) + a01 * wx) * (1.0 - wy)
                + (a10 * (1.0 - wx) + a11 * wx) * wy;
            let alpha = if a >= 0.5 { 1.0 } else { 0.0 };

            let idx = (y * crop.width + x) * 3;
            for c in 0..3 {
                let fg = f32::from(crop.data[idx + c]);
                out[idx + c] = (fg * alpha + bg * (1.0 - alpha)).round().clamp(0.0, 255.0) as u8;
            }
        }
    }

    RgbImage::new(crop.width, crop.height, out)
}

/// Decodes `yolo11n-seg-384` raw outputs (`output0 [1, 116, N]` + `output1 [1, 32, 96, 96]`)
/// into crop-aligned COCO class-0 (`person`) instance masks.
pub fn decode_yolo_seg_person_masks(
    det_data: &[f32],
    det_shape: &[usize],
    proto_data: &[f32],
    proto_shape: &[usize],
    letterbox: &LetterboxParams,
    conf_threshold: f32,
    iou_threshold: f64,
) -> Vec<InstanceMask> {
    if det_shape.len() < 3 || proto_shape.len() < 4 {
        return Vec::new();
    }
    let channels = det_shape[1];
    let num_anchors = det_shape[2];
    let num_protos = proto_shape[1];
    let proto_h = proto_shape[2];
    let proto_w = proto_shape[3];

    if channels < 4 + 80 + num_protos
        || num_anchors == 0
        || num_protos == 0
        || proto_h == 0
        || proto_w == 0
    {
        return Vec::new();
    }
    if det_data.len() < channels * num_anchors || proto_data.len() < num_protos * proto_h * proto_w
    {
        return Vec::new();
    }

    let mask_coeff_offset = channels - num_protos;

    // 1. Filter COCO class 0 (person) candidates
    struct Cand {
        conf: f32,
        box_in_input: Rect,
        coeffs: Vec<f32>,
    }

    let mut cands = Vec::new();
    for a in 0..num_anchors {
        let person_conf = det_data[4 * num_anchors + a];
        if person_conf < conf_threshold {
            continue;
        }
        let cx = f64::from(det_data[a]);
        let cy = f64::from(det_data[num_anchors + a]);
        let bw = f64::from(det_data[2 * num_anchors + a]);
        let bh = f64::from(det_data[3 * num_anchors + a]);
        if bw <= 1.0 || bh <= 1.0 {
            continue;
        }
        let rect = Rect::new(cx - bw * 0.5, cy - bh * 0.5, bw, bh);
        let mut coeffs = Vec::with_capacity(num_protos);
        for k in 0..num_protos {
            coeffs.push(det_data[(mask_coeff_offset + k) * num_anchors + a]);
        }
        cands.push(Cand {
            conf: person_conf,
            box_in_input: rect,
            coeffs,
        });
    }

    // 2. Person NMS
    cands.sort_by(|a, b| b.conf.total_cmp(&a.conf));
    let mut kept: Vec<Cand> = Vec::new();
    for cand in cands {
        let suppressed = kept
            .iter()
            .any(|k| SimpleIoUTracker::iou(k.box_in_input, cand.box_in_input) > iou_threshold);
        if !suppressed {
            kept.push(cand);
            if kept.len() >= 12 {
                break;
            }
        }
    }

    // 3. Reconstruct crop-aligned mask over active (non-letterbox) region of proto grid
    let scale_x = proto_w as f64 / letterbox.input_width.max(1) as f64;
    let scale_y = proto_h as f64 / letterbox.input_height.max(1) as f64;

    let active_x0 = (letterbox.pad_x * scale_x).floor().max(0.0) as usize;
    let active_x1 = ((letterbox.pad_x + letterbox.scaled_w) * scale_x)
        .ceil()
        .clamp(active_x0 as f64 + 1.0, proto_w as f64) as usize;
    let active_y0 = (letterbox.pad_y * scale_y).floor().max(0.0) as usize;
    let active_y1 = ((letterbox.pad_y + letterbox.scaled_h) * scale_y)
        .ceil()
        .clamp(active_y0 as f64 + 1.0, proto_h as f64) as usize;

    let out_w = active_x1.saturating_sub(active_x0);
    let out_h = active_y1.saturating_sub(active_y0);
    if out_w == 0 || out_h == 0 {
        return Vec::new();
    }

    let proto_plane = proto_h * proto_w;
    let mut masks = Vec::with_capacity(kept.len());

    for cand in kept {
        let bx0 = (cand.box_in_input.min_x() * scale_x).floor().max(0.0) as usize;
        let by0 = (cand.box_in_input.min_y() * scale_y).floor().max(0.0) as usize;
        let bx1 = (cand.box_in_input.max_x() * scale_x)
            .ceil()
            .clamp(0.0, proto_w as f64) as usize;
        let by1 = (cand.box_in_input.max_y() * scale_y)
            .ceil()
            .clamp(0.0, proto_h as f64) as usize;

        let mut alpha = vec![0.0_f32; out_w * out_h];
        let mut fg_count = 0usize;
        let mut sum_x = 0.0_f64;
        let mut sum_y = 0.0_f64;

        for oy in 0..out_h {
            let py = active_y0 + oy;
            if py < by0 || py >= by1 {
                continue;
            }
            let row_off = py * proto_w;
            for ox in 0..out_w {
                let px = active_x0 + ox;
                if px < bx0 || px >= bx1 {
                    continue;
                }
                let p_idx = row_off + px;
                let mut sum = 0.0_f32;
                for (k, &coeff) in cand.coeffs.iter().enumerate() {
                    sum += coeff * proto_data[k * proto_plane + p_idx];
                }
                let prob = 1.0 / (1.0 + (-sum).exp());
                alpha[oy * out_w + ox] = prob;
                if prob >= 0.5 {
                    fg_count += 1;
                    sum_x += (ox as f64 + 0.5) / out_w as f64;
                    sum_y += (oy as f64 + 0.5) / out_h as f64;
                }
            }
        }

        if fg_count == 0 {
            continue;
        }
        let area_ratio = fg_count as f64 / (out_w * out_h) as f64;
        masks.push(InstanceMask {
            confidence: cand.conf,
            width: out_w,
            height: out_h,
            alpha,
            area_ratio,
            centroid_x: sum_x / fg_count as f64,
            centroid_y: sum_y / fg_count as f64,
        });
    }

    masks
}

/// Crops a normalized top-left rectangle from an RGB24 frame.
pub fn crop_rgb(rgb: &[u8], width: usize, height: usize, norm_rect: Rect) -> Option<RgbImage> {
    if width < 2 || height < 2 || rgb.len() < width * height * 3 {
        return None;
    }
    let w = width as f64;
    let h = height as f64;
    let x0 = (norm_rect.min_x() * w).floor().clamp(0.0, w - 1.0) as usize;
    let y0 = (norm_rect.min_y() * h).floor().clamp(0.0, h - 1.0) as usize;
    let x1 = (norm_rect.max_x() * w).ceil().clamp((x0 + 1) as f64, w) as usize;
    let y1 = (norm_rect.max_y() * h).ceil().clamp((y0 + 1) as f64, h) as usize;
    let cw = x1.saturating_sub(x0);
    let ch = y1.saturating_sub(y0);
    if cw < 2 || ch < 2 {
        return None;
    }

    let mut out = vec![0u8; cw * ch * 3];
    let src_stride = width * 3;
    let dst_stride = cw * 3;
    for y in 0..ch {
        let src_start = (y0 + y) * src_stride + x0 * 3;
        let dst_start = y * dst_stride;
        out[dst_start..dst_start + dst_stride]
            .copy_from_slice(&rgb[src_start..src_start + dst_stride]);
    }
    Some(RgbImage::new(cw, ch, out))
}

/// Horizontally flips an RGB24 image (for OSNet TTA).
pub fn flip_rgb_horizontal(img: &RgbImage) -> RgbImage {
    let mut out = vec![0u8; img.data.len()];
    let row_stride = img.width * 3;
    for y in 0..img.height {
        let row_off = y * row_stride;
        for x in 0..img.width {
            let src = row_off + x * 3;
            let dst = row_off + (img.width - 1 - x) * 3;
            out[dst..dst + 3].copy_from_slice(&img.data[src..src + 3]);
        }
    }
    RgbImage::new(img.width, img.height, out)
}

/// Bilinearly stretches an RGB24 image into NCHW `f32` scaled to `0.0..=1.0`
/// (used by `yolo11n-pose` 640x640, `osnet` 128x256, and `dinov2` 224x224).
pub fn resize_rgb_stretch_to_nchw(
    rgb: &[u8],
    src_w: usize,
    src_h: usize,
    dst_w: usize,
    dst_h: usize,
    out_nchw: &mut [f32],
) {
    let plane = dst_w * dst_h;
    assert_eq!(out_nchw.len(), 3 * plane);
    if src_w == 0 || src_h == 0 || rgb.len() < src_w * src_h * 3 {
        out_nchw.fill(0.0);
        return;
    }

    let max_sx = (src_w - 1) as f64;
    let max_sy = (src_h - 1) as f64;
    let inv_255 = 1.0_f32 / 255.0_f32;

    let mut x0_lut = Vec::with_capacity(dst_w);
    let mut x1_lut = Vec::with_capacity(dst_w);
    let mut wx_lut = Vec::with_capacity(dst_w);
    for dx in 0..dst_w {
        let sx = (((dx as f64 + 0.5) * src_w as f64 / dst_w as f64) - 0.5).clamp(0.0, max_sx);
        let x0 = sx.floor() as usize;
        let x1 = (x0 + 1).min(src_w - 1);
        x0_lut.push(x0 * 3);
        x1_lut.push(x1 * 3);
        wx_lut.push((sx - x0 as f64) as f32);
    }

    let (r_plane, gb) = out_nchw.split_at_mut(plane);
    let (g_plane, b_plane) = gb.split_at_mut(plane);
    let row_stride = src_w * 3;

    for dy in 0..dst_h {
        let sy = (((dy as f64 + 0.5) * src_h as f64 / dst_h as f64) - 0.5).clamp(0.0, max_sy);
        let y0 = sy.floor() as usize;
        let y1 = (y0 + 1).min(src_h - 1);
        let wy = (sy - y0 as f64) as f32;
        let wy0 = 1.0 - wy;

        let row0 = &rgb[y0 * row_stride..(y0 + 1) * row_stride];
        let row1 = &rgb[y1 * row_stride..(y1 + 1) * row_stride];
        let dst_row = dy * dst_w;

        for dx in 0..dst_w {
            let i0 = x0_lut[dx];
            let i1 = x1_lut[dx];
            let wx = wx_lut[dx];
            let wx0 = 1.0 - wx;

            let w00 = wy0 * wx0;
            let w01 = wy0 * wx;
            let w10 = wy * wx0;
            let w11 = wy * wx;

            let r = row0[i0] as f32 * w00
                + row0[i1] as f32 * w01
                + row1[i0] as f32 * w10
                + row1[i1] as f32 * w11;
            let g = row0[i0 + 1] as f32 * w00
                + row0[i1 + 1] as f32 * w01
                + row1[i0 + 1] as f32 * w10
                + row1[i1 + 1] as f32 * w11;
            let b = row0[i0 + 2] as f32 * w00
                + row0[i1 + 2] as f32 * w01
                + row1[i0 + 2] as f32 * w10
                + row1[i1 + 2] as f32 * w11;

            let idx = dst_row + dx;
            r_plane[idx] = r * inv_255;
            g_plane[idx] = g * inv_255;
            b_plane[idx] = b * inv_255;
        }
    }
}

/// Computes average normalized sRGB color of an RGB24 image.
pub fn sample_average_color(img: &RgbImage) -> Option<JerseyColorSample> {
    let total = img.width * img.height;
    if img.width < 2 || img.height < 2 || img.data.len() < total * 3 {
        return None;
    }
    let (mut r_sum, mut g_sum, mut b_sum) = (0.0_f64, 0.0_f64, 0.0_f64);
    let (chunks, _) = img.data.as_chunks::<3>();
    for px in chunks.iter().take(total) {
        r_sum += f64::from(px[0]) / 255.0;
        g_sum += f64::from(px[1]) / 255.0;
        b_sum += f64::from(px[2]) / 255.0;
    }
    let n = total as f64;
    Some(JerseyColorSample::new(r_sum / n, g_sum / n, b_sum / n))
}

/// Fallback chest jersey color sampling (`x: 35%..65%, y: 30%..50%`) when Pose keypoints are unavailable.
pub fn extract_upper_jersey_color_fallback(crop: &RgbImage) -> Option<JerseyColorSample> {
    if crop.width < 12 || crop.height < 20 {
        return None;
    }
    let chest = crop_rgb(
        &crop.data,
        crop.width,
        crop.height,
        Rect::new(0.35, 0.30, 0.30, 0.20),
    )?;
    sample_average_color(&chest)
}
