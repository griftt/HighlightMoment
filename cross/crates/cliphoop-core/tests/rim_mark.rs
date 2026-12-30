use cliphoop_core::{Point, Rect, RimMarkBox, RimMarkSet, RimMarkTier};

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    (a - b).abs() <= eps
}

fn mark(x: f64, y: f64, w: f64, h: f64) -> RimMarkBox {
    RimMarkBox::new(Rect::new(x, y, w, h))
}

#[test]
fn rim_mark_box_rotation_usability_drag_and_view_mapping() {
    let b = mark(0.1, 0.2, 0.3, 0.4);
    let rot = b.rotated_180().rect;
    assert!(approx_eq(rot.min_x(), 0.6, 1e-9));
    assert!(approx_eq(rot.min_y(), 0.4, 1e-9));
    assert!(approx_eq(rot.width, 0.3, 1e-9));
    assert!(approx_eq(rot.height, 0.4, 1e-9));

    let twice = mark(0.12, 0.34, 0.21, 0.08).rotated_180().rotated_180();
    assert!(approx_eq(twice.rect.min_x(), 0.12, 1e-9));
    assert!(approx_eq(twice.rect.min_y(), 0.34, 1e-9));
    assert!(approx_eq(twice.rect.width, 0.21, 1e-9));
    assert!(approx_eq(twice.rect.height, 0.08, 1e-9));

    assert!(!mark(0.5, 0.5, 0.002, 0.1).is_usable());
    assert!(!mark(0.5, 0.5, 0.1, 0.002).is_usable());
    assert!(mark(0.5, 0.5, 0.02, 0.006).is_usable());
    assert!(mark(0.5, 0.5, 0.05, 0.05).is_usable());

    let dragged = RimMarkBox::from_drag(Point::new(0.4, 0.5), Point::new(0.2, 0.3));
    assert!(approx_eq(dragged.rect.min_x(), 0.2, 1e-9));
    assert!(approx_eq(dragged.rect.min_y(), 0.3, 1e-9));
    assert!(approx_eq(dragged.rect.width, 0.2, 1e-9));
    assert!(approx_eq(dragged.rect.height, 0.2, 1e-9));

    let clamped = RimMarkBox::from_drag(Point::new(-0.1, -0.1), Point::new(0.5, 0.5));
    assert!(approx_eq(clamped.rect.min_x(), 0.0, 1e-9));
    assert!(approx_eq(clamped.rect.min_y(), 0.0, 1e-9));
    assert!(approx_eq(clamped.rect.max_x(), 0.5, 1e-9));

    let image_frame = Rect::new(100.0, 50.0, 400.0, 200.0);
    let view_rect = Rect::new(200.0, 100.0, 100.0, 50.0);
    let mapped = RimMarkBox::from_view_rect(view_rect, image_frame).expect("mapped");
    assert!(approx_eq(mapped.rect.min_x(), 0.25, 1e-9));
    assert!(approx_eq(mapped.rect.min_y(), 0.25, 1e-9));
    assert!(approx_eq(mapped.rect.width, 0.25, 1e-9));
    assert!(approx_eq(mapped.rect.height, 0.25, 1e-9));

    let tiny = Rect::new(100.0, 100.0, 1.0, 0.5);
    assert!(RimMarkBox::from_view_rect(tiny, Rect::new(0.0, 0.0, 400.0, 200.0)).is_none());

    let frame2 = Rect::new(20.0, 10.0, 320.0, 180.0);
    let orig = mark(0.25, 0.5, 0.2, 0.1);
    let roundtrip = RimMarkBox::from_view_rect(orig.view_rect(frame2), frame2).expect("rt");
    assert!(approx_eq(roundtrip.rect.min_x(), orig.rect.min_x(), 1e-9));
    assert!(approx_eq(roundtrip.rect.min_y(), orig.rect.min_y(), 1e-9));
}

#[test]
fn rim_mark_set_tiers_median_consistency_and_pruning() {
    let mut set = RimMarkSet::new();
    assert_eq!(set.tier(), RimMarkTier::None);
    assert_eq!(set.next_tier(), Some(RimMarkTier::Standard));
    assert_eq!(set.marks_to_next_tier(), 3);
    assert_eq!(RimMarkSet::SUGGESTED_FRAMES, 16);

    set.set(mark(0.5, 0.5, 0.1, 0.1), 1.0);
    assert_eq!(set.tier(), RimMarkTier::Usable);
    assert_eq!(set.marks_to_next_tier(), 2);

    for i in 2..=RimMarkSet::STANDARD_COUNT {
        set.set(mark(0.5, 0.5, 0.1, 0.1), i as f64);
    }
    assert_eq!(set.tier(), RimMarkTier::Standard);
    assert_eq!(set.next_tier(), Some(RimMarkTier::Excellent));
    assert_eq!(set.marks_to_next_tier(), 5);

    for i in (RimMarkSet::STANDARD_COUNT + 1)..=RimMarkSet::EXCELLENT_COUNT {
        set.set(mark(0.5, 0.5, 0.1, 0.1), i as f64);
    }
    assert_eq!(set.tier(), RimMarkTier::Excellent);
    assert_eq!(set.next_tier(), Some(RimMarkTier::Perfect));

    for i in (RimMarkSet::EXCELLENT_COUNT + 1)..=RimMarkSet::PERFECT_COUNT {
        set.set(mark(0.5, 0.5, 0.1, 0.1), i as f64);
    }
    assert_eq!(set.tier(), RimMarkTier::Perfect);
    assert_eq!(set.next_tier(), None);
    assert_eq!(set.marks_to_next_tier(), 0);

    // Per-edge median ignores outlier
    let mut med = RimMarkSet::new();
    med.set(mark(0.40, 0.20, 0.10, 0.06), 1.0);
    med.set(mark(0.42, 0.22, 0.10, 0.06), 2.0);
    med.set(mark(0.90, 0.90, 0.05, 0.05), 3.0);
    let merged = med.merged_box().expect("merged");
    assert!(approx_eq(merged.rect.min_x(), 0.42, 1e-9));
    assert!(approx_eq(merged.rect.min_y(), 0.22, 1e-9));
    assert!(approx_eq(merged.rect.max_x(), 0.52, 1e-9));
    assert!(approx_eq(merged.rect.max_y(), 0.28, 1e-9));

    // Consistency tolerance = 0.05
    let mut cons = RimMarkSet::new();
    cons.set(mark(0.40, 0.40, 0.1, 0.1), 1.0);
    cons.set(mark(0.41, 0.41, 0.1, 0.1), 2.0);
    assert!(cons.is_consistent());
    cons.set(mark(0.80, 0.80, 0.1, 0.1), 3.0);
    assert!(!cons.is_consistent());

    // Replace same time (< 0.01s), remove, prune
    let mut ops = RimMarkSet::new();
    ops.set(mark(0.1, 0.1, 0.1, 0.1), 5.0);
    ops.set(mark(0.3, 0.3, 0.1, 0.1), 5.005);
    assert_eq!(ops.count(), 1);
    assert!(approx_eq(ops.box_at(5.0).expect("box").rect.min_x(), 0.3, 1e-9));

    ops.set(mark(0.2, 0.2, 0.1, 0.1), 15.0);
    ops.set(mark(0.2, 0.2, 0.1, 0.1), 25.0);
    ops.prune(10.0..=20.0);
    assert_eq!(ops.count(), 1);
    assert!(ops.box_at(5.0).is_none());
    assert!(ops.box_at(15.0).is_some());
    assert!(ops.box_at(25.0).is_none());

    ops.set(mark(0.2, 0.2, 0.1, 0.1), 10.0);
    ops.set(mark(0.2, 0.2, 0.1, 0.1), 20.0);
    ops.prune(10.0..=20.0);
    assert_eq!(ops.count(), 3);
    ops.remove(15.0);
    assert_eq!(ops.count(), 2);
}
