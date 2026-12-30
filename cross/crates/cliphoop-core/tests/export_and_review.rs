use std::collections::{BTreeMap, BTreeSet};

use cliphoop_core::{
    compute_vertical_9x16_framing, plan_merge_segments, AssignmentSnapshot, ClipNumbering,
    ClipSelectionStatus, ExportMode, ExportPlanner, HighlightClip, ManualPlayerGroup,
    PlayerAssignmentSource, Rect, ReviewAction, ReviewUndoStack, SessionNameResolver, Size,
};

fn approx_eq(a: f64, b: f64, eps: f64) -> bool {
    (a - b).abs() <= eps
}

fn make_clip(
    n: usize,
    status: ClipSelectionStatus,
    group: Option<&str>,
    group_id: Option<&str>,
    session: &str,
    number: Option<usize>,
) -> HighlightClip {
    let mut c = HighlightClip::new(
        format!("id-{n}"),
        format!("c{n}"),
        format!("/tmp/c{n}.mp4"),
        1.0,
        0.0,
    );
    c.session_name = session.to_string();
    c.goal_timestamp = Some(n as f64);
    c.player_group_id = group_id.or(group).map(String::from);
    c.player_group_name = group.map(String::from);
    c.clip_number = number;
    c.selection_status = status;
    c
}

// MARK: - ExportPlanner Tests

#[test]
fn export_planner_single_merged_and_per_player() {
    let clips = vec![
        make_clip(1, ClipSelectionStatus::Keep, Some("张三"), None, "3月12日", Some(1)),
        make_clip(2, ClipSelectionStatus::Pending, Some("张三"), None, "3月12日", Some(2)),
        make_clip(3, ClipSelectionStatus::Excluded, None, None, "3月12日", Some(3)),
    ];
    let single = ExportPlanner::plan(&clips, ExportMode::Single, "3月12日");
    assert_eq!(
        single.files.iter().map(|f| f.name.as_str()).collect::<Vec<_>>(),
        vec!["3月12日_01.mp4"]
    );

    let merged = ExportPlanner::plan(&clips, ExportMode::Merged, "3月12日");
    assert_eq!(
        merged.files.iter().map(|f| f.name.as_str()).collect::<Vec<_>>(),
        vec!["3月12日_全场.mp4"]
    );

    // Per-player with unassigned, duplicate display names, and literal _2 suffix
    let per_clips = vec![
        make_clip(1, ClipSelectionStatus::Keep, Some("张三"), Some("a"), "3月12日", Some(1)),
        make_clip(2, ClipSelectionStatus::Keep, Some("张三"), Some("b"), "3月12日", Some(2)),
        make_clip(3, ClipSelectionStatus::Keep, Some("张三_2"), Some("c"), "3月12日", Some(3)),
        make_clip(4, ClipSelectionStatus::Keep, None, None, "3月12日", Some(4)),
    ];
    let per = ExportPlanner::plan(&per_clips, ExportMode::PerPlayer, "3月12日");
    let names: BTreeSet<&str> = per.files.iter().map(|f| f.name.as_str()).collect();
    assert_eq!(
        names,
        BTreeSet::from([
            "3月12日_张三.mp4",
            "3月12日_张三_2.mp4",
            "3月12日_张三_2_2.mp4",
            "3月12日_未分配.mp4",
        ])
    );

    // Case-insensitive deduplication
    let case_clips = vec![
        make_clip(1, ClipSelectionStatus::Keep, Some("Alice"), Some("a"), "Game", Some(1)),
        make_clip(2, ClipSelectionStatus::Keep, Some("alice"), Some("b"), "Game", Some(2)),
    ];
    let case_plan = ExportPlanner::plan(&case_clips, ExportMode::PerPlayer, "Game");
    assert_eq!(case_plan.files.len(), 2);
    let lower_set: BTreeSet<String> = case_plan
        .files
        .iter()
        .map(|f| f.name.to_lowercase())
        .collect();
    assert_eq!(lower_set.len(), 2);
}

#[test]
fn export_planner_sanitization_scoping_and_dedup() {
    let clips = vec![
        make_clip(1, ClipSelectionStatus::Keep, None, None, "3月12日", None),
        make_clip(2, ClipSelectionStatus::Keep, None, None, "3月12日", None),
        make_clip(3, ClipSelectionStatus::Keep, None, None, "3月12日", Some(1)),
        make_clip(4, ClipSelectionStatus::Keep, None, None, "3月12日", Some(1)),
    ];
    let plan = ExportPlanner::plan(&clips, ExportMode::Single, "3月12日");
    let names: BTreeSet<&str> = plan.files.iter().map(|f| f.name.as_str()).collect();
    assert_eq!(plan.files.len(), 4);
    assert_eq!(names.len(), 4);

    let unsafe_clips = vec![make_clip(
        1,
        ClipSelectionStatus::Keep,
        None,
        None,
        "3/12:主场比赛",
        Some(1),
    )];
    let sanitized = ExportPlanner::plan(&unsafe_clips, ExportMode::Single, "3/12:主场比赛");
    assert_eq!(sanitized.session_name, "3-12-主场比赛");
    assert_eq!(sanitized.files[0].name, "3-12-主场比赛_01.mp4");

    let dot_clips = vec![make_clip(1, ClipSelectionStatus::Keep, None, None, "..", Some(1))];
    let dot_plan = ExportPlanner::plan(&dot_clips, ExportMode::Single, "..");
    assert_eq!(dot_plan.session_name, "未命名");
    assert_eq!(dot_plan.files[0].name, "未命名_01.mp4");

    // Empty when no keep clips
    let no_keep = vec![
        make_clip(1, ClipSelectionStatus::Pending, None, None, "S", Some(1)),
        make_clip(2, ClipSelectionStatus::Excluded, None, None, "S", Some(2)),
    ];
    for mode in ExportMode::ALL {
        assert!(ExportPlanner::plan(&no_keep, mode, "S").files.is_empty());
    }
}

// MARK: - plan_merge_segments Tests

#[test]
fn plan_merge_segments_seamless_online_vs_offline_head_trim() {
    let rim = Rect::new(0.45, 0.25, 0.12, 0.04);

    let mut c1 = HighlightClip::new("1", "c1", "/clips/c1.mp4", 6.0, 100.0);
    c1.source_video_path = Some("/videos/game.mp4".into());
    c1.goal_timestamp = Some(10.0);
    c1.lead_time = Some(4.0);
    c1.trail_time = Some(2.0); // [6.0, 12.0]
    c1.rim_box = Some(rim);
    c1.session_name = "S1".into();

    let mut c2 = HighlightClip::new("2", "c2", "/clips/c2.mp4", 6.0, 105.0);
    c2.source_video_path = Some("/videos/./game.mp4".into());
    c2.goal_timestamp = Some(14.0);
    c2.lead_time = Some(4.0);
    c2.trail_time = Some(2.0); // [10.0, 16.0] -> overlaps c1 by 2.0s
    c2.session_name = "S1".into();

    // Online source: single seamless cut [6.0, 16.0] directly from /videos/game.mp4
    let online = plan_merge_segments(&[c2.clone(), c1.clone()], 4.0, |_| true);
    assert_eq!(online.overlap_count, 1);
    assert_eq!(online.segments.len(), 1);
    assert_eq!(online.segments[0].asset_path, "/videos/game.mp4");
    assert!(approx_eq(online.segments[0].trim_start, 6.0, 1e-9));
    assert!(approx_eq(online.segments[0].trim_duration.expect("dur"), 10.0, 1e-9));
    assert_eq!(online.segments[0].rim_box, Some(rim));
    assert!(approx_eq(online.estimated_duration, 10.0, 1e-9));

    // Offline source: keep c1 intact, head-trim 2.0s overlap off c2 (remaining 4.0s)
    let offline = plan_merge_segments(&[c2.clone(), c1.clone()], 4.0, |_| false);
    assert_eq!(offline.overlap_count, 1);
    assert_eq!(offline.segments.len(), 2);
    assert_eq!(offline.segments[0].asset_path, "/clips/c1.mp4");
    assert!(approx_eq(offline.segments[0].trim_start, 0.0, 1e-9));
    assert!(offline.segments[0].trim_duration.is_none());
    assert_eq!(offline.segments[1].asset_path, "/clips/c2.mp4");
    assert!(approx_eq(offline.segments[1].trim_start, 2.0, 1e-9));
    assert!(approx_eq(offline.segments[1].trim_duration.expect("dur"), 4.0, 1e-9));
    assert_eq!(offline.segments[1].rim_box, Some(rim)); // inherited merged rim
    assert!(approx_eq(offline.estimated_duration, 10.0, 1e-9));

    // Different rotate180 prevents merging
    let mut c2_rot = c2.clone();
    c2_rot.rotate180 = true;
    let split = plan_merge_segments(&[c1, c2_rot], 4.0, |_| true);
    assert_eq!(split.overlap_count, 0);
    assert_eq!(split.segments.len(), 2);
}

// MARK: - 9:16 Rim-Anchored Framing Tests

#[test]
fn vertical_9x16_framing_centers_rim_and_clamps_edges() {
    let landscape = Size::new(1920.0, 1080.0);
    // scale = max(1080/1920, 1920/1080) = 1920/1080 = 16/9
    // scaled_w = 1920 * 16/9 = 3413.3333..., scaled_h = 1920.0

    // Rim near center-right (midX = 0.60, midY = 0.30)
    let rim = Rect::new(0.55, 0.27, 0.10, 0.06);
    let f = compute_vertical_9x16_framing(landscape, Some(rim)).expect("framing");
    assert!(approx_eq(f.scale, 1920.0 / 1080.0, 1e-9));
    assert!(approx_eq(f.scaled_height, 1920.0, 1e-6));
    let expected_tx = (1080.0 * 0.5 - 0.60 * f.scaled_width).clamp(1080.0 - f.scaled_width, 0.0);
    assert!(approx_eq(f.tx, expected_tx, 1e-6));
    // scaled_h == render_h, so ty clamps to 0.0
    assert!(approx_eq(f.ty, 0.0, 1e-6));

    // Rim at far-left edge (midX = 0.05) clamps tx to 0.0
    let left_rim = Rect::new(0.0, 0.25, 0.10, 0.05);
    let fl = compute_vertical_9x16_framing(landscape, Some(left_rim)).expect("left");
    assert!(approx_eq(fl.tx, 0.0, 1e-9));

    // Rim at far-right edge (midX = 0.95) clamps tx to render_w - scaled_w
    let right_rim = Rect::new(0.90, 0.25, 0.10, 0.05);
    let fr = compute_vertical_9x16_framing(landscape, Some(right_rim)).expect("right");
    assert!(approx_eq(fr.tx, 1080.0 - fr.scaled_width, 1e-6));

    // Tall portrait source (1080x2400): scale = 1.0, scaled_h = 2400 > 1920, rim midY = 0.50 anchors to 0.32
    let tall = Size::new(1080.0, 2400.0);
    let mid_rim = Rect::new(0.45, 0.45, 0.10, 0.10); // midY = 0.50
    let ft = compute_vertical_9x16_framing(tall, Some(mid_rim)).expect("tall");
    assert!(approx_eq(ft.scale, 1.0, 1e-9));
    // desired_ty = 1920 * 0.32 - 0.50 * 2400 = 614.4 - 1200 = -585.6, clamped to [-480, 0] -> -480
    assert!(approx_eq(ft.ty, -480.0, 1e-6));

    // Rim at midY = 0.35 -> desired_ty = 614.4 - 840 = -225.6 (strictly inside [-480, 0])
    let upper_rim = Rect::new(0.45, 0.30, 0.10, 0.10); // midY = 0.35
    let fu = compute_vertical_9x16_framing(tall, Some(upper_rim)).expect("upper");
    assert!(approx_eq(fu.ty, 1920.0 * 0.32 - 0.35 * 2400.0, 1e-6));
    let crop = fu.source_crop_rect();
    assert!(approx_eq(crop.y, -fu.ty, 1e-6));
    assert!(approx_eq(crop.height, 1920.0, 1e-6));

    // Fallback center crop when rim_box is None
    let fallback = compute_vertical_9x16_framing(landscape, None).expect("fallback");
    assert!(approx_eq(fallback.tx, (1080.0 - fallback.scaled_width) / 2.0, 1e-6));
    assert!(approx_eq(fallback.ty, 0.0, 1e-6));
}

// MARK: - ClipNumbering & ReviewUndoStack Tests

#[test]
fn clip_numbering_orders_by_source_then_goal_and_session_resolver() {
    assert_eq!(SessionNameResolver::resolve(Some("  周六球局  "), "folder"), "周六球局");
    assert_eq!(SessionNameResolver::resolve(Some("   "), "folder"), "folder");
    assert_eq!(SessionNameResolver::resolve(None, "folder"), "folder");

    let mut a = HighlightClip::new("a", "a", "/tmp/a.mp4", 1.0, 0.0);
    a.source_video_path = Some("/tmp/v1.mp4".into());
    a.goal_timestamp = Some(30.0);

    let mut b = HighlightClip::new("b", "b", "/tmp/b.mp4", 1.0, 0.0);
    b.source_video_path = Some("/tmp/v1.mp4".into());
    b.goal_timestamp = Some(10.0);

    let mut c = HighlightClip::new("c", "c", "/tmp/c.mp4", 1.0, 0.0);
    c.source_video_path = Some("/tmp/v2.mp4".into());
    c.goal_timestamp = Some(5.0);

    let nums = ClipNumbering::numbers(
        &[c.clone(), a.clone(), b.clone()],
        &["/tmp/v1.mp4".into(), "/tmp/v2.mp4".into()],
    );
    assert_eq!(nums.get("b"), Some(&1));
    assert_eq!(nums.get("a"), Some(&2));
    assert_eq!(nums.get("c"), Some(&3));
}

#[test]
fn review_undo_stack_lifo_depth_cap_and_action_roundtrip() {
    let mut stack = ReviewUndoStack::new();
    let sel = ReviewAction::Selection {
        clip_id: "clip-1".into(),
        from: ClipSelectionStatus::Excluded,
        to: ClipSelectionStatus::Keep,
        before_exclusion: Some(ClipSelectionStatus::Pending),
    };
    stack.push(sel.clone());
    assert_eq!(stack.undo(), Some(sel));
    assert_eq!(stack.undo(), None);

    // Depth cap = 50, drops oldest 10
    for i in 0..60 {
        stack.push(ReviewAction::Selection {
            clip_id: format!("id-{i}"),
            from: ClipSelectionStatus::Keep,
            to: ClipSelectionStatus::Excluded,
            before_exclusion: None,
        });
    }
    let mut popped = Vec::new();
    while let Some(action) = stack.undo() {
        popped.push(action);
    }
    assert_eq!(popped.len(), 50);
    assert_eq!(
        popped.last(),
        Some(&ReviewAction::Selection {
            clip_id: "id-10".into(),
            from: ClipSelectionStatus::Keep,
            to: ClipSelectionStatus::Excluded,
            before_exclusion: None,
        })
    );

    // Assignment & merge actions round-trip
    let snap = AssignmentSnapshot {
        clip_id: "clip-2".into(),
        group_id: Some("manual-1".into()),
        group_name: Some("老王".into()),
        avatar_path: Some("/tmp/manual-1.jpg".into()),
        needs_review: true,
        slot: Some(3),
        source: PlayerAssignmentSource::Manual,
    };
    let merge = ReviewAction::Merge {
        session: "S1".into(),
        snapshot: vec![snap.clone()],
        removed_manual_groups: vec![ManualPlayerGroup {
            group_id: "manual-1".into(),
            display_name: "老王".into(),
            avatar_path: Some("/tmp/manual-1.jpg".into()),
            slot: Some(3),
        }],
        previous_slots: BTreeMap::from([("a".into(), 1), ("b".into(), 2)]),
    };
    stack.push(ReviewAction::Assignment { before: snap });
    stack.push(merge.clone());
    assert_eq!(stack.undo(), Some(merge));
    stack.clear();
    assert!(stack.is_empty());
}
