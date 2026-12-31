use std::collections::BTreeSet;

use crate::geometry::Rect;
use crate::models::{BoundingBox, DetectedObject, InferenceConfig};

/// Default 4-class label map for `yolo26s_4cls_v2` (aligned with `manifest.json`).
pub const DEFAULT_GOAL_CLASS_NAMES: [&str; 4] = ["basketball", "rim", "person", "hoop"];

/// Parameters describing the aspect-preserving black-border centered letterbox transform
/// (and optional normalized ROI crop) so model outputs map cleanly back to full-frame `[0, 1]` coords.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LetterboxParams {
    pub input_width: usize,
    pub input_height: usize,
    pub crop_x: f64,
    pub crop_y: f64,
    pub crop_w: f64,
    pub crop_h: f64,
    pub scale: f64,
    pub scaled_w: f64,
    pub scaled_h: f64,
    pub pad_x: f64,
    pub pad_y: f64,
    pub roi: Option<Rect>,
}

impl LetterboxParams {
    pub fn compute(src_w: usize, src_h: usize, roi: Option<Rect>, dst_w: usize, dst_h: usize) -> Self {
        let src_wf = (src_w.max(1)) as f64;
        let src_hf = (src_h.max(1)) as f64;
        let (crop_x, crop_y, crop_w, crop_h) = if let Some(r) = roi {
            let cx = (r.min_x().clamp(0.0, 1.0) * src_wf).clamp(0.0, src_wf - 1.0);
            let cy = (r.min_y().clamp(0.0, 1.0) * src_hf).clamp(0.0, src_hf - 1.0);
            let cw = (r.width.clamp(0.0, 1.0) * src_wf).clamp(1.0, src_wf - cx);
            let ch = (r.height.clamp(0.0, 1.0) * src_hf).clamp(1.0, src_hf - cy);
            (cx, cy, cw, ch)
        } else {
            (0.0, 0.0, src_wf, src_hf)
        };

        let dst_wf = dst_w.max(1) as f64;
        let dst_hf = dst_h.max(1) as f64;
        let scale = (dst_wf / crop_w).min(dst_hf / crop_h);
        let scaled_w = (crop_w * scale).max(1e-6);
        let scaled_h = (crop_h * scale).max(1e-6);
        let pad_x = (dst_wf - scaled_w) * 0.5;
        let pad_y = (dst_hf - scaled_h) * 0.5;

        Self {
            input_width: dst_w,
            input_height: dst_h,
            crop_x,
            crop_y,
            crop_w,
            crop_h,
            scale,
            scaled_w,
            scaled_h,
            pad_x,
            pad_y,
            roi,
        }
    }

    /// Maps model-space `(x1, y1, x2, y2)` in `0..dst_w x 0..dst_h` back to full-frame normalized `[0, 1]` bbox.
    pub fn unmap_xyxy(&self, x1: f64, y1: f64, x2: f64, y2: f64) -> BoundingBox {
        let nx1 = ((x1 - self.pad_x) / self.scaled_w).clamp(0.0, 1.0);
        let ny1 = ((y1 - self.pad_y) / self.scaled_h).clamp(0.0, 1.0);
        let nx2 = ((x2 - self.pad_x) / self.scaled_w).clamp(0.0, 1.0);
        let ny2 = ((y2 - self.pad_y) / self.scaled_h).clamp(0.0, 1.0);
        let nw = (nx2 - nx1).max(0.0);
        let nh = (ny2 - ny1).max(0.0);

        if let Some(roi) = self.roi {
            let fx1 = (roi.min_x() + nx1 * roi.width).clamp(0.0, 1.0);
            let fy1 = (roi.min_y() + ny1 * roi.height).clamp(0.0, 1.0);
            let fx2 = (roi.min_x() + (nx1 + nw) * roi.width).clamp(0.0, 1.0);
            let fy2 = (roi.min_y() + (ny1 + nh) * roi.height).clamp(0.0, 1.0);
            BoundingBox::new(fx1, fy1, (fx2 - fx1).max(0.0), (fy2 - fy1).max(0.0))
        } else {
            BoundingBox::new(nx1, ny1, nw, nh)
        }
    }
}

/// Converts packed RGB24 (`width * height * 3`) with optional normalized ROI into a centered black-border
/// `(0, 0, 0)` letterboxed NCHW `f32` tensor scaled to `0.0..=1.0`.
///
/// Reuses `out_nchw` (which must have length `3 * dst_w * dst_h`) to avoid per-frame allocations.
pub fn letterbox_rgb_to_nchw(
    rgb: &[u8],
    src_w: usize,
    src_h: usize,
    roi: Option<Rect>,
    dst_w: usize,
    dst_h: usize,
    out_nchw: &mut [f32],
) -> LetterboxParams {
    let plane = dst_w * dst_h;
    assert_eq!(
        out_nchw.len(),
        3 * plane,
        "out_nchw buffer length must equal 3 * dst_w * dst_h"
    );
    let params = LetterboxParams::compute(src_w, src_h, roi, dst_w, dst_h);
    out_nchw.fill(0.0);

    if src_w == 0 || src_h == 0 || rgb.len() < src_w * src_h * 3 {
        return params;
    }

    let x_start = (params.pad_x.floor() as isize).clamp(0, dst_w as isize) as usize;
    let x_end = ((params.pad_x + params.scaled_w).ceil() as isize).clamp(0, dst_w as isize) as usize;
    let y_start = (params.pad_y.floor() as isize).clamp(0, dst_h as isize) as usize;
    let y_end = ((params.pad_y + params.scaled_h).ceil() as isize).clamp(0, dst_h as isize) as usize;

    let inv_scale = 1.0 / params.scale;
    let max_sx = (src_w - 1) as f64;
    let max_sy = (src_h - 1) as f64;
    let inv_255 = 1.0_f32 / 255.0_f32;

    // Precompute x interpolation indices and weights once per frame.
    let active_w = x_end.saturating_sub(x_start);
    let mut x0_lut = Vec::with_capacity(active_w);
    let mut x1_lut = Vec::with_capacity(active_w);
    let mut wx_lut = Vec::with_capacity(active_w);
    for dx in x_start..x_end {
        let sx = (params.crop_x + (dx as f64 + 0.5 - params.pad_x) * inv_scale - 0.5)
            .clamp(0.0, max_sx);
        let x0 = sx.floor() as usize;
        let x1 = (x0 + 1).min(src_w - 1);
        let wx = (sx - x0 as f64) as f32;
        x0_lut.push(x0 * 3);
        x1_lut.push(x1 * 3);
        wx_lut.push(wx);
    }

    let (r_plane, gb_planes) = out_nchw.split_at_mut(plane);
    let (g_plane, b_plane) = gb_planes.split_at_mut(plane);
    let row_stride = src_w * 3;

    for dy in y_start..y_end {
        let sy = (params.crop_y + (dy as f64 + 0.5 - params.pad_y) * inv_scale - 0.5)
            .clamp(0.0, max_sy);
        let y0 = sy.floor() as usize;
        let y1 = (y0 + 1).min(src_h - 1);
        let wy = (sy - y0 as f64) as f32;
        let wy0 = 1.0 - wy;

        let row0 = &rgb[y0 * row_stride..(y0 + 1) * row_stride];
        let row1 = &rgb[y1 * row_stride..(y1 + 1) * row_stride];
        let dst_row_offset = dy * dst_w;

        for (i, dx) in (x_start..x_end).enumerate() {
            let i0 = x0_lut[i];
            let i1 = x1_lut[i];
            let wx = wx_lut[i];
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

            let dst_idx = dst_row_offset + dx;
            r_plane[dst_idx] = r * inv_255;
            g_plane[dst_idx] = g * inv_255;
            b_plane[dst_idx] = b * inv_255;
        }
    }

    params
}

/// Parses static YOLO detection outputs in either:
/// - Raw `[1, 4 + num_classes, N]` layout (e.g. `[1, 8, 8400]`, `cx, cy, w, h` + class scores), or
/// - Post-NMS `[1, N, 6]` layout (`x1, y1, x2, y2, conf, class_id`).
///
/// Then applies optional label filtering, fast class-aware NMS, and `max_detections` truncation.
pub fn parse_yolo_output(
    data: &[f32],
    shape: &[usize],
    letterbox: &LetterboxParams,
    class_names: &[&str],
    config: &InferenceConfig,
    label_filter: Option<&BTreeSet<String>>,
    timestamp: Option<f64>,
) -> Vec<DetectedObject> {
    if shape.len() < 3 {
        return Vec::new();
    }

    let d1 = shape[1];
    let d2 = shape[2];
    let min_conf = config.confidence_threshold;
    let mut detections = Vec::new();

    if d2 == 6 && d1 > 0 && data.len() >= d1 * 6 {
        // Post-NMS [1, N, 6]: x1, y1, x2, y2, conf, class_id
        for i in 0..d1 {
            let base = i * 6;
            let conf = data[base + 4];
            if conf < min_conf {
                continue;
            }
            let x1 = f64::from(data[base]);
            let y1 = f64::from(data[base + 1]);
            let x2 = f64::from(data[base + 2]);
            let y2 = f64::from(data[base + 3]);
            let class_id = data[base + 5].round().max(0.0) as usize;
            let label = class_label(class_names, class_id);
            if !label_allowed(&label, label_filter) {
                continue;
            }
            let bbox = letterbox.unmap_xyxy(x1, y1, x2, y2);
            if bbox.width <= 0.0 || bbox.height <= 0.0 {
                continue;
            }
            detections.push(DetectedObject::new(label, conf, bbox, timestamp));
        }
    } else if d1 >= 5 && d2 > 0 && data.len() >= d1 * d2 {
        // Raw YOLO [1, 4 + C, N]: channel-first
        let num_classes = d1 - 4;
        let num_anchors = d2;
        let cx_row = &data[0..num_anchors];
        let cy_row = &data[num_anchors..2 * num_anchors];
        let w_row = &data[2 * num_anchors..3 * num_anchors];
        let h_row = &data[3 * num_anchors..4 * num_anchors];

        for anchor in 0..num_anchors {
            let mut best_class = 0usize;
            let mut best_score = f32::NEG_INFINITY;
            for cls in 0..num_classes {
                let score = data[(4 + cls) * num_anchors + anchor];
                if score > best_score {
                    best_score = score;
                    best_class = cls;
                }
            }
            if best_score < min_conf {
                continue;
            }
            let label = class_label(class_names, best_class);
            if !label_allowed(&label, label_filter) {
                continue;
            }
            let cx = f64::from(cx_row[anchor]);
            let cy = f64::from(cy_row[anchor]);
            let bw = f64::from(w_row[anchor]);
            let bh = f64::from(h_row[anchor]);
            if bw <= 0.0 || bh <= 0.0 {
                continue;
            }
            let bbox = letterbox.unmap_xyxy(
                cx - bw * 0.5,
                cy - bh * 0.5,
                cx + bw * 0.5,
                cy + bh * 0.5,
            );
            detections.push(DetectedObject::new(label, best_score, bbox, timestamp));
        }
    }

    apply_class_aware_nms(&mut detections, config.nms_threshold, config.max_detections)
}

/// Fast class-aware greedy NMS (aligned with `CoreMLInferenceService.applyNMS`).
pub fn apply_class_aware_nms(
    objects: &mut [DetectedObject],
    iou_threshold: f32,
    max_detections: usize,
) -> Vec<DetectedObject> {
    if objects.is_empty() || max_detections == 0 {
        return Vec::new();
    }
    objects.sort_by(|a, b| b.confidence.total_cmp(&a.confidence));

    let iou_thresh = f64::from(iou_threshold);
    let mut suppressed = vec![false; objects.len()];
    let mut selected = Vec::with_capacity(objects.len().min(max_detections));

    for i in 0..objects.len() {
        if suppressed[i] {
            continue;
        }
        let current = &objects[i];
        selected.push(current.clone());
        if selected.len() >= max_detections {
            break;
        }
        for j in (i + 1)..objects.len() {
            if suppressed[j] {
                continue;
            }
            if !current.label.eq_ignore_ascii_case(&objects[j].label) {
                continue;
            }
            if current.bounding_box.iou(objects[j].bounding_box) > iou_thresh {
                suppressed[j] = true;
            }
        }
    }

    selected
}

fn class_label(class_names: &[&str], class_id: usize) -> String {
    class_names
        .get(class_id)
        .map(|s| (*s).to_string())
        .unwrap_or_else(|| format!("class_{class_id}"))
}

fn label_allowed(label: &str, filter: Option<&BTreeSet<String>>) -> bool {
    let Some(allowed) = filter else {
        return true;
    };
    allowed.contains(&label.to_lowercase())
}
