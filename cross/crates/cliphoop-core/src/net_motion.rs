use serde::{Deserialize, Serialize};

use crate::geometry::{Point, Rect};

/// Single frame motion sample taken in the net strip directly below the rim.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NetMotionSample {
    pub timestamp: f64,
    /// Fraction (0..=1) of unmasked pixels whose frame diff exceeds the threshold.
    pub active_fraction: f64,
    /// Mean absolute luma difference (0..=255) over unmasked pixels.
    pub mean_difference: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum NetMotionDecision {
    Pass,
    Reject,
    /// Insufficient samples; treated as pass upstream to avoid discarding true goals.
    InsufficientData,
}

/// Ball position sighting used to verify downward rim crossing before promoting an ambiguous event.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BallSighting {
    pub timestamp: f64,
    pub center: Point,
}

/// Pure net-motion and ball-trajectory verification rules, aligned with `NetMotionGate`.
pub struct NetMotionGate;

impl NetMotionGate {
    pub const POST_WINDOW_START: f64 = 0.30;
    pub const POST_WINDOW_END: f64 = 0.90;
    pub const MINIMUM_SAMPLES: usize = 5;

    pub const TRANSIENT_WINDOW_START: f64 = -0.10;
    pub const TRANSIENT_WINDOW_END: f64 = 0.35;
    pub const TRANSIENT_PEAK_THRESHOLD: f64 = 0.12;

    pub const PROMOTION_REAPPEAR_START: f64 = 0.05;
    pub const PROMOTION_REAPPEAR_END: f64 = 1.60;
    pub const PROMOTION_REAPPEAR_BELOW_FACTOR: f64 = 0.30;
    pub const PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR: f64 = 1.0;

    pub const PROMOTION_CROSSING_HALF_WIDTH_FACTOR: f64 = 1.50;
    pub const STATIC_SIGHTING_RADIUS: f64 = 0.004;
    pub const STATIC_SIGHTING_SPAN: f64 = 0.50;

    /// Checks whether the ball reappears below the net within the promotion window after `anchor`.
    pub fn ball_reappears_below_rim(
        anchor: f64,
        rim_box: Rect,
        sightings: &[BallSighting],
    ) -> bool {
        let below_y = rim_box.max_y() + rim_box.height * Self::PROMOTION_REAPPEAR_BELOW_FACTOR;
        let half_width = rim_box.width * Self::PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR;
        sightings.iter().any(|s| {
            s.timestamp > anchor + Self::PROMOTION_REAPPEAR_START
                && s.timestamp <= anchor + Self::PROMOTION_REAPPEAR_END
                && s.center.y >= below_y
                && (s.center.x - rim_box.mid_x()).abs() <= half_width
        })
    }

    /// Strengthened promotion check: ball must be near the rim opening before descending below net.
    /// Edge-clipped rims (`min_y <= 0.05` or `max_y >= 0.95`) fall back to `ball_reappears_below_rim`.
    pub fn ball_crosses_rim_downward(
        anchor: f64,
        rim_box: Rect,
        sightings: &[BallSighting],
    ) -> bool {
        if rim_box.min_y() <= 0.05 || rim_box.max_y() >= 0.95 {
            return Self::ball_reappears_below_rim(anchor, rim_box, sightings);
        }

        let moving: Vec<BallSighting> = sightings
            .iter()
            .copied()
            .filter(|s| !Self::is_static(*s, sightings))
            .collect();

        let opening_half_width = rim_box.width * Self::PROMOTION_CROSSING_HALF_WIDTH_FACTOR;
        let near_rim = moving
            .iter()
            .copied()
            .filter(|s| {
                s.timestamp >= anchor - 0.60
                    && s.timestamp <= anchor + 0.25
                    && s.center.y <= rim_box.max_y() + rim_box.height * 0.50
                    && (s.center.x - rim_box.mid_x()).abs() <= opening_half_width
            })
            .min_by(|a, b| (a.timestamp - anchor).abs().total_cmp(&(b.timestamp - anchor).abs()));

        let Some(near_rim) = near_rim else {
            return false;
        };

        let below_y = rim_box.max_y() + rim_box.height * Self::PROMOTION_REAPPEAR_BELOW_FACTOR;
        let below_half_width = rim_box.width * Self::PROMOTION_REAPPEAR_HALF_WIDTH_FACTOR;
        moving.iter().any(|s| {
            s.timestamp > near_rim.timestamp + Self::PROMOTION_REAPPEAR_START
                && s.timestamp <= near_rim.timestamp + Self::PROMOTION_REAPPEAR_END
                && s.center.y >= below_y
                && (s.center.x - rim_box.mid_x()).abs() <= below_half_width
        })
    }

    /// Identifies stationary false detections stuck within `STATIC_SIGHTING_RADIUS` for >= `STATIC_SIGHTING_SPAN`.
    pub fn is_static(sighting: BallSighting, sightings: &[BallSighting]) -> bool {
        let mut min_ts = sighting.timestamp;
        let mut max_ts = sighting.timestamp;
        for other in sightings {
            if other.center.distance_to(sighting.center) <= Self::STATIC_SIGHTING_RADIUS {
                min_ts = min_ts.min(other.timestamp);
                max_ts = max_ts.max(other.timestamp);
            }
        }
        max_ts - min_ts >= Self::STATIC_SIGHTING_SPAN
    }

    /// Checks whether the ball moves downward (increasing y) before the anchor.
    /// Returns `true` when sightings are too sparse (`span < 0.10s`).
    pub fn ball_descends_before_anchor(anchor: f64, sightings: &[BallSighting]) -> bool {
        let mut window: Vec<BallSighting> = sightings
            .iter()
            .copied()
            .filter(|s| s.timestamp >= anchor - 0.45 && s.timestamp <= anchor + 0.10)
            .collect();
        window.sort_by(|a, b| a.timestamp.total_cmp(&b.timestamp));
        let (Some(first), Some(last)) = (window.first(), window.last()) else {
            return true;
        };
        if last.timestamp - first.timestamp < 0.10 {
            return true;
        }
        last.center.y >= first.center.y
    }

    /// Mean active pixel fraction in the post-goal residual window (`+0.30..=+0.90s`).
    pub fn average_activity(
        event_timestamp: f64,
        samples: &[NetMotionSample],
    ) -> Option<(f64, usize)> {
        let window: Vec<&NetMotionSample> = samples
            .iter()
            .filter(|s| {
                s.timestamp >= event_timestamp + Self::POST_WINDOW_START
                    && s.timestamp <= event_timestamp + Self::POST_WINDOW_END
            })
            .collect();
        if window.len() < Self::MINIMUM_SAMPLES {
            return None;
        }
        let sum: f64 = window.iter().map(|s| s.active_fraction).sum();
        Some((sum / window.len() as f64, window.len()))
    }

    /// Peak active pixel fraction in the transient swish window (`-0.10..=+0.35s`).
    pub fn transient_peak(event_timestamp: f64, samples: &[NetMotionSample]) -> Option<f64> {
        let window: Vec<&NetMotionSample> = samples
            .iter()
            .filter(|s| {
                s.timestamp >= event_timestamp + Self::TRANSIENT_WINDOW_START
                    && s.timestamp <= event_timestamp + Self::TRANSIENT_WINDOW_END
            })
            .collect();
        if window.len() < Self::MINIMUM_SAMPLES {
            return None;
        }
        window
            .iter()
            .map(|s| s.active_fraction)
            .max_by(f64::total_cmp)
    }

    pub fn decide(
        event_timestamp: f64,
        samples: &[NetMotionSample],
        threshold: f64,
    ) -> NetMotionDecision {
        let Some((mean, _)) = Self::average_activity(event_timestamp, samples) else {
            return NetMotionDecision::InsufficientData;
        };
        if mean >= threshold {
            NetMotionDecision::Pass
        } else {
            NetMotionDecision::Reject
        }
    }
}

/// Platform-independent luma-plane frame differencer for the net strip directly below the rim.
#[derive(Debug, Clone)]
pub struct NetMotionSampler {
    previous_pixels: Option<Vec<u8>>,
    previous_mask: Option<Vec<bool>>,
    previous_timestamp: Option<f64>,
    previous_rim_box: Option<Rect>,
}

impl Default for NetMotionSampler {
    fn default() -> Self {
        Self::new()
    }
}

impl NetMotionSampler {
    pub const OUTPUT_WIDTH: usize = 80;
    pub const OUTPUT_HEIGHT: usize = 60;
    pub const DIFF_THRESHOLD: i32 = 18;
    pub const MINIMUM_VISIBLE_RATIO: f64 = 0.25;

    pub fn new() -> Self {
        Self {
            previous_pixels: None,
            previous_mask: None,
            previous_timestamp: None,
            previous_rim_box: None,
        }
    }

    pub fn reset(&mut self) {
        self.previous_pixels = None;
        self.previous_mask = None;
        self.previous_timestamp = None;
        self.previous_rim_box = None;
    }

    /// Samples an 8-bit grayscale luma plane (such as NV12/I420 Y-plane) over the net strip.
    #[allow(clippy::too_many_arguments)]
    pub fn sample_luma(
        &mut self,
        luma: &[u8],
        width: usize,
        height: usize,
        bytes_per_row: usize,
        timestamp: f64,
        rim_box: Rect,
        rotate180: bool,
        ball_boxes: &[Rect],
    ) -> Option<NetMotionSample> {
        if rim_box.width <= 0.001 || rim_box.height <= 0.001 {
            return None;
        }
        if width == 0 || height == 0 || bytes_per_row < width {
            return None;
        }
        let required_len = (height - 1)
            .checked_mul(bytes_per_row)?
            .checked_add(width)?;
        if luma.len() < required_len {
            return None;
        }

        let rim = if rotate180 {
            rim_box.rotated_180()
        } else {
            rim_box
        };
        let balls: Vec<Rect> = ball_boxes
            .iter()
            .map(|b| if rotate180 { b.rotated_180() } else { *b })
            .collect();
        let (x0, y0, x1, y1) = Self::pixel_region(rim, width, height)?;

        if let Some(prev_rim) = self.previous_rim_box {
            if (prev_rim.min_x() - rim.min_x()).abs() > 0.002
                || (prev_rim.min_y() - rim.min_y()).abs() > 0.002
                || (prev_rim.width - rim.width).abs() > 0.002
            {
                self.reset();
            }
        }
        self.previous_rim_box = Some(rim);

        let region_width = x1 - x0;
        let region_height = y1 - y0;
        let pixel_count = Self::OUTPUT_WIDTH * Self::OUTPUT_HEIGHT;
        let mut pixels = vec![0u8; pixel_count];
        let mut mask = vec![false; pixel_count];

        for output_y in 0..Self::OUTPUT_HEIGHT {
            let source_y = (height - 1).min(
                y0 + (((output_y as f64 + 0.5) * region_height as f64)
                    / Self::OUTPUT_HEIGHT as f64) as usize,
            );
            let normalized_y = (source_y as f64 + 0.5) / height as f64;
            for output_x in 0..Self::OUTPUT_WIDTH {
                let source_x = (width - 1).min(
                    x0 + (((output_x as f64 + 0.5) * region_width as f64)
                        / Self::OUTPUT_WIDTH as f64) as usize,
                );
                let idx = output_y * Self::OUTPUT_WIDTH + output_x;
                pixels[idx] = luma[source_y * bytes_per_row + source_x];

                let normalized_x = (source_x as f64 + 0.5) / width as f64;
                let point = Point::new(normalized_x, normalized_y);
                mask[idx] = balls.iter().any(|box_rect| {
                    box_rect
                        .inset_by(-box_rect.width * 0.2, -box_rect.height * 0.2)
                        .contains_point(point)
                });
            }
        }

        let prev_pixels = self.previous_pixels.replace(pixels);
        let prev_mask = self.previous_mask.replace(mask);
        let prev_ts = self.previous_timestamp.replace(timestamp);

        let (Some(prev_pixels), Some(prev_mask), Some(prev_ts)) = (prev_pixels, prev_mask, prev_ts)
        else {
            return None;
        };
        if timestamp <= prev_ts || timestamp - prev_ts > 0.2 {
            return None;
        }

        let cur_pixels = self.previous_pixels.as_ref()?;
        let cur_mask = self.previous_mask.as_ref()?;

        let mut active = 0usize;
        let mut total_diff = 0i64;
        let mut counted = 0usize;
        for idx in 0..pixel_count {
            if cur_mask[idx] || prev_mask[idx] {
                continue;
            }
            let diff = (i32::from(cur_pixels[idx]) - i32::from(prev_pixels[idx])).abs();
            total_diff += i64::from(diff);
            if diff > Self::DIFF_THRESHOLD {
                active += 1;
            }
            counted += 1;
        }

        if (counted as f64) < (pixel_count as f64) * Self::MINIMUM_VISIBLE_RATIO {
            return None;
        }

        Some(NetMotionSample {
            timestamp,
            active_fraction: active as f64 / counted as f64,
            mean_difference: total_diff as f64 / counted as f64,
        })
    }

    /// Net strip directly below the rim: width = rim width, downward = max(4% frame, 2.5 * rim height).
    pub fn pixel_region(
        rim: Rect,
        width: usize,
        height: usize,
    ) -> Option<(usize, usize, usize, usize)> {
        let w = width as f64;
        let h = height as f64;
        let x0 = ((rim.min_x() * w).floor() as isize).clamp(0, (width as isize) - 1) as usize;
        let x1 = ((rim.max_x() * w).ceil() as isize).clamp((x0 as isize) + 1, width as isize)
            as usize;
        let y0 = ((rim.max_y() * h).floor() as isize).clamp(0, (height as isize) - 1) as usize;
        let region_height = 0.04f64.max(rim.height * 2.5);
        let y1 = (((rim.max_y() + region_height) * h).ceil() as isize)
            .clamp((y0 as isize) + 1, height as isize) as usize;
        if x1 > x0 && y1 > y0 {
            Some((x0, y0, x1, y1))
        } else {
            None
        }
    }
}
