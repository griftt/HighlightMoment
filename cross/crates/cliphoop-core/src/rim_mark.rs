use std::ops::RangeInclusive;

use serde::{Deserialize, Serialize};

use crate::geometry::{Point, Rect};

/// Manually marked rim rectangle in normalized coordinates (0..=1, top-left origin, y downward).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct RimMarkBox {
    pub rect: Rect,
}

impl RimMarkBox {
    /// Minimum normalized side length to filter accidental taps/drags.
    pub const MINIMUM_SIDE: f64 = 0.003;

    pub const fn new(rect: Rect) -> Self {
        Self { rect }
    }

    pub fn is_usable(self) -> bool {
        self.rect.width >= Self::MINIMUM_SIDE && self.rect.height >= Self::MINIMUM_SIDE
    }

    /// Constructs a mark from drag start/end points, ordering corners and clamping to `[0, 1]^2`.
    pub fn from_drag(a: Point, b: Point) -> Self {
        let x = a.x.min(b.x);
        let y = a.y.min(b.y);
        let w = (a.x - b.x).abs();
        let h = (a.y - b.y).abs();
        let bounds = Rect::new(0.0, 0.0, 1.0, 1.0);
        let clamped = Rect::new(x, y, w, h)
            .intersection(bounds)
            .unwrap_or_else(Rect::zero);
        Self { rect: clamped }
    }

    /// Maps the box across a 180-degree frame rotation.
    pub fn rotated_180(self) -> Self {
        Self {
            rect: self.rect.rotated_180(),
        }
    }

    /// Converts a view-space drag rectangle into a normalized `RimMarkBox`; returns `None` if too small.
    pub fn from_view_rect(view_rect: Rect, image_frame: Rect) -> Option<Self> {
        if image_frame.width <= 0.0 || image_frame.height <= 0.0 {
            return None;
        }
        let normalized = Rect::new(
            (view_rect.min_x() - image_frame.min_x()) / image_frame.width,
            (view_rect.min_y() - image_frame.min_y()) / image_frame.height,
            view_rect.width / image_frame.width,
            view_rect.height / image_frame.height,
        );
        let mark_box = Self::from_drag(
            Point::new(normalized.min_x(), normalized.min_y()),
            Point::new(normalized.max_x(), normalized.max_y()),
        );
        mark_box.is_usable().then_some(mark_box)
    }

    /// Projects the normalized box back into view coordinates inside `image_frame`.
    pub fn view_rect(self, image_frame: Rect) -> Rect {
        Rect::new(
            image_frame.min_x() + self.rect.min_x() * image_frame.width,
            image_frame.min_y() + self.rect.min_y() * image_frame.height,
            self.rect.width * image_frame.width,
            self.rect.height * image_frame.height,
        )
    }
}

/// Single timestamped manual rim mark.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct RimMark {
    pub time: f64,
    pub mark_box: RimMarkBox,
}

/// Multi-frame manual rim marking quality tier.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RimMarkTier {
    None = 0,
    Usable = 1,
    Standard = 2,
    Excellent = 3,
    Perfect = 4,
}

impl RimMarkTier {
    /// Minimum number of marks required to enter this tier.
    pub const fn threshold(self) -> usize {
        match self {
            Self::None => 0,
            Self::Usable => 1,
            Self::Standard => RimMarkSet::STANDARD_COUNT,
            Self::Excellent => RimMarkSet::EXCELLENT_COUNT,
            Self::Perfect => RimMarkSet::PERFECT_COUNT,
        }
    }
}

/// Multi-frame rim mark collection with per-edge median merging, consistency check, and tiering.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct RimMarkSet {
    marks: Vec<RimMark>,
}

impl RimMarkSet {
    pub const STANDARD_COUNT: usize = 3;
    pub const EXCELLENT_COUNT: usize = 8;
    pub const PERFECT_COUNT: usize = 12;
    pub const SUGGESTED_FRAMES: usize = 16;
    pub const CONSISTENCY_TOLERANCE: f64 = 0.05;

    pub fn new() -> Self {
        Self { marks: Vec::new() }
    }

    pub fn marks(&self) -> &[RimMark] {
        &self.marks
    }

    pub fn count(&self) -> usize {
        self.marks.len()
    }

    pub fn is_empty(&self) -> bool {
        self.marks.is_empty()
    }

    pub fn set(&mut self, mark_box: RimMarkBox, at_time: f64) {
        if let Some(index) = self.index_for(at_time) {
            self.marks[index] = RimMark {
                time: at_time,
                mark_box,
            };
        } else {
            self.marks.push(RimMark {
                time: at_time,
                mark_box,
            });
        }
    }

    pub fn remove(&mut self, at_time: f64) {
        if let Some(index) = self.index_for(at_time) {
            self.marks.remove(index);
        }
    }

    pub fn prune(&mut self, range: RangeInclusive<f64>) {
        self.marks.retain(|m| range.contains(&m.time));
    }

    pub fn box_at(&self, time: f64) -> Option<RimMarkBox> {
        self.index_for(time).map(|i| self.marks[i].mark_box)
    }

    pub fn tier(&self) -> RimMarkTier {
        let count = self.count();
        if count == 0 {
            RimMarkTier::None
        } else if count < Self::STANDARD_COUNT {
            RimMarkTier::Usable
        } else if count < Self::EXCELLENT_COUNT {
            RimMarkTier::Standard
        } else if count < Self::PERFECT_COUNT {
            RimMarkTier::Excellent
        } else {
            RimMarkTier::Perfect
        }
    }

    pub fn next_tier(&self) -> Option<RimMarkTier> {
        match self.tier() {
            RimMarkTier::None | RimMarkTier::Usable => Some(RimMarkTier::Standard),
            RimMarkTier::Standard => Some(RimMarkTier::Excellent),
            RimMarkTier::Excellent => Some(RimMarkTier::Perfect),
            RimMarkTier::Perfect => None,
        }
    }

    pub fn marks_to_next_tier(&self) -> usize {
        let Some(target) = self.next_tier() else {
            return 0;
        };
        target.threshold().saturating_sub(self.count())
    }

    /// Merges all marks via per-edge median (`min_x`, `min_y`, `max_x`, `max_y`).
    pub fn merged_box(&self) -> Option<RimMarkBox> {
        if self.marks.is_empty() {
            return None;
        }
        let min_x = median(&self.marks.iter().map(|m| m.mark_box.rect.min_x()).collect::<Vec<_>>());
        let min_y = median(&self.marks.iter().map(|m| m.mark_box.rect.min_y()).collect::<Vec<_>>());
        let max_x = median(&self.marks.iter().map(|m| m.mark_box.rect.max_x()).collect::<Vec<_>>());
        let max_y = median(&self.marks.iter().map(|m| m.mark_box.rect.max_y()).collect::<Vec<_>>());
        Some(RimMarkBox::new(Rect::new(
            min_x,
            min_y,
            max_x - min_x,
            max_y - min_y,
        )))
    }

    /// Returns true if all mark centers lie within `CONSISTENCY_TOLERANCE` of the merged median center.
    pub fn is_consistent(&self) -> bool {
        if self.count() < 2 {
            return true;
        }
        let Some(merged) = self.merged_box() else {
            return true;
        };
        let cx = merged.rect.mid_x();
        let cy = merged.rect.mid_y();
        self.marks.iter().all(|m| {
            (m.mark_box.rect.mid_x() - cx).hypot(m.mark_box.rect.mid_y() - cy)
                <= Self::CONSISTENCY_TOLERANCE
        })
    }

    fn index_for(&self, time: f64) -> Option<usize> {
        self.marks.iter().position(|m| (m.time - time).abs() < 0.01)
    }
}

fn median(values: &[f64]) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    let mut sorted = values.to_vec();
    sorted.sort_by(f64::total_cmp);
    let mid = sorted.len() / 2;
    if sorted.len() % 2 == 0 {
        (sorted[mid - 1] + sorted[mid]) / 2.0
    } else {
        sorted[mid]
    }
}
