use serde::{Deserialize, Serialize};

/// 2D point (top-left origin, y downward).
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

impl Point {
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }

    pub fn distance_to(self, other: Self) -> f64 {
        (self.x - other.x).hypot(self.y - other.y)
    }

    /// Maps a normalized (0..=1) point across a 180-degree rotation.
    pub fn rotated_180(self) -> Self {
        Self {
            x: 1.0 - self.x,
            y: 1.0 - self.y,
        }
    }
}

/// 2D dimensions.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub const fn new(width: f64, height: f64) -> Self {
        Self { width, height }
    }
}

/// Axis-aligned rectangle (top-left origin, y downward), matching normalized CoreGraphics coordinates
/// after Vision bottom-left flipping.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    pub const fn zero() -> Self {
        Self::new(0.0, 0.0, 0.0, 0.0)
    }

    pub fn min_x(self) -> f64 {
        self.x.min(self.x + self.width)
    }

    pub fn max_x(self) -> f64 {
        self.x.max(self.x + self.width)
    }

    pub fn min_y(self) -> f64 {
        self.y.min(self.y + self.height)
    }

    pub fn max_y(self) -> f64 {
        self.y.max(self.y + self.height)
    }

    pub fn mid_x(self) -> f64 {
        self.min_x() + self.width.abs() * 0.5
    }

    pub fn mid_y(self) -> f64 {
        self.min_y() + self.height.abs() * 0.5
    }

    pub fn center(self) -> Point {
        Point::new(self.mid_x(), self.mid_y())
    }

    pub fn is_empty(self) -> bool {
        self.width <= 0.0 || self.height <= 0.0
    }

    /// CoreGraphics `CGRect.contains(CGPoint)` semantics: `[min_x, max_x) x [min_y, max_y)`.
    pub fn contains_point(self, p: Point) -> bool {
        if self.is_empty() {
            return false;
        }
        p.x >= self.min_x() && p.x < self.max_x() && p.y >= self.min_y() && p.y < self.max_y()
    }

    /// CoreGraphics `CGRect.contains(CGRect)` semantics.
    pub fn contains_rect(self, other: Self) -> bool {
        if self.is_empty() || other.is_empty() {
            return false;
        }
        other.min_x() >= self.min_x()
            && other.max_x() <= self.max_x()
            && other.min_y() >= self.min_y()
            && other.max_y() <= self.max_y()
    }

    /// CoreGraphics `CGRect.intersection(_:)` semantics; returns `None` when disjoint (null rect).
    pub fn intersection(self, other: Self) -> Option<Self> {
        let x0 = self.min_x().max(other.min_x());
        let y0 = self.min_y().max(other.min_y());
        let x1 = self.max_x().min(other.max_x());
        let y1 = self.max_y().min(other.max_y());
        if x1 < x0 || y1 < y0 {
            None
        } else {
            Some(Self::new(x0, y0, x1 - x0, y1 - y0))
        }
    }

    /// CoreGraphics `CGRect.insetBy(dx:dy:)` semantics.
    pub fn inset_by(self, dx: f64, dy: f64) -> Self {
        Self::new(
            self.x + dx,
            self.y + dy,
            self.width - 2.0 * dx,
            self.height - 2.0 * dy,
        )
    }

    /// Maps a normalized (0..=1) rect across a 180-degree rotation.
    pub fn rotated_180(self) -> Self {
        Self::new(
            1.0 - self.max_x(),
            1.0 - self.max_y(),
            self.width,
            self.height,
        )
    }

    pub fn iou(self, other: Self) -> f64 {
        let Some(inter) = self.intersection(other) else {
            return 0.0;
        };
        if inter.is_empty() {
            return 0.0;
        }
        let inter_area = inter.width * inter.height;
        let union_area = self.width * self.height + other.width * other.height - inter_area;
        if union_area <= 0.0 {
            0.0
        } else {
            inter_area / union_area
        }
    }
}
