import pytest

from highlightmoment_cli.config import AnalysisConfig
from highlightmoment_cli.domain import BoundingBox, DetectedEvent, DetectedObject, GoalStage2Outcome, GoalVerdict
from highlightmoment_cli.logic.analysis_logic import AnalysisLogicService


def ball(x: float, y: float, width: float = 0.10) -> DetectedObject:
    return DetectedObject(
        label="ball",
        confidence=0.95,
        bbox=BoundingBox(x - width / 2, y - width / 2, width, width),
    )


def make_service(**overrides) -> AnalysisLogicService:
    params = dict(
        event_window=2.5,
        event_cooldown=0.0,
        sensitivity="balanced",
        periodic_recalibration_interval=None,
        initial_calibrated_box=BoundingBox(0.40, 0.10, 0.20, 0.05),
        emit_ambiguous_goals=True,
    )
    params.update(overrides)
    return AnalysisLogicService(AnalysisConfig(**params))


def test_made_after_stage_two():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125)], 0.00) is None
    event = None
    for t in (0.04, 0.08, 0.12):
        emitted = service.process_frame([ball(0.50, 0.32)], t)
        if emitted is not None:
            event = emitted
            break
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.MADE
    assert event.evidence.stage2_outcome is GoalStage2Outcome.CONFIRMED


def test_confirmation_waits_for_second_net_frame():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.17)], 0.08) is None
    event = service.process_frame([ball(0.50, 0.20)], 0.12)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.MADE
    assert event.evidence.below_zone_frames == 2


def test_ambiguous_when_ball_disappears():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    assert service.process_frame([], 0.10) is None
    event = service.process_frame([], 1.20)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS
    assert event.timestamp == pytest.approx(0.00)
    assert event.evidence.stage2_outcome is GoalStage2Outcome.INSUFFICIENT_FRAMES


def test_lateral_exit_is_missed():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    for t in (0.04, 0.08, 0.12):
        assert service.process_frame([ball(0.76, 0.13)], t) is None
    assert service.last_missed_evidence.stage2_outcome is GoalStage2Outcome.LATERAL_EXIT
    assert service.process_frame([], 2.0) is None


def test_rebound_is_missed():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    for i, y in enumerate((0.11, 0.09, 0.07)):
        assert service.process_frame([ball(0.50, y)], 0.04 * (i + 1)) is None
    assert service.last_missed_evidence.stage2_outcome is GoalStage2Outcome.REBOUND


def test_flush_at_video_end_returns_ambiguous():
    service = make_service()
    service.process_frame([ball(0.50, 0.125)], 0.00)
    event = service.flush_pending_goal(3.0)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS


def test_distant_ball_passing_beside_net_is_not_confirmed():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125, width=0.10)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.17, width=0.04)], 0.08) is None
    assert service.process_frame([ball(0.50, 0.20, width=0.04)], 0.12) is None
    event = service.process_frame([], 1.20)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS


def test_ball_outside_rim_drifting_into_center_below_net_is_not_confirmed():
    service = make_service(sensitivity="highRecall", ball_tracker="legacy", emit_ambiguous_goals=False)
    assert service.process_frame([ball(0.35, 0.12)], 0.00) is None
    assert service.process_frame([ball(0.37, 0.145)], 0.04) is None
    assert service.process_frame([ball(0.41, 0.18)], 0.08) is None
    assert service.process_frame([ball(0.43, 0.22)], 0.12) is None
    assert service.process_frame([ball(0.45, 0.26)], 0.16) is None


def test_deep_jump_below_net_does_not_trigger_rim_crossing():
    service = make_service(sensitivity="highRecall", ball_tracker="legacy", emit_ambiguous_goals=False)
    assert service.process_frame([ball(0.50, 0.09)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.45)], 0.30) is None
    assert service.process_frame([ball(0.50, 0.25)], 0.40) is None
    assert service.process_frame([ball(0.50, 0.27)], 0.44) is None


def test_dropped_without_event_when_emit_ambiguous_disabled():
    service = make_service(emit_ambiguous_goals=False)
    service.process_frame([ball(0.50, 0.125)], 0.00)
    assert service.process_frame([], 0.10) is None
    assert service.process_frame([], 1.20) is None
    assert service.last_missed_evidence.stage2_outcome is GoalStage2Outcome.INSUFFICIENT_FRAMES


def test_high_recall_fallback_made_without_stage_one():
    service = make_service(sensitivity="highRecall")
    assert service.process_frame([ball(0.50, 0.17)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.19)], 0.04) is None
    assert service.process_frame([ball(0.50, 0.22)], 0.08) is None
    event = service.process_frame([ball(0.50, 0.25)], 0.12)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.MADE
    assert event.evidence.stage1_passed is False
    assert event.evidence.entry_offset is None


def test_proximity_entry_catches_side_rising_ball():
    service = make_service(sensitivity="highRecall")
    assert service.process_frame([ball(0.30, 0.16)], 0.00) is None
    assert service.process_frame([ball(0.30, 0.145)], 0.04) is None
    assert service.process_frame([], 0.10) is None
    event = service.process_frame([], 1.20)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS
    assert event.timestamp == pytest.approx(0.04)


def test_rising_under_rim_underside_still_rejected():
    service = make_service(sensitivity="highRecall")
    assert service.process_frame([ball(0.50, 0.17)], 0.00) is None
    assert service.process_frame([ball(0.50, 0.145)], 0.04) is None
    assert service.process_frame([], 0.10) is None
    assert service.process_frame([], 0.65) is None


def test_ambiguous_when_window_expires_with_ball_still_visible():
    service = make_service()
    assert service.process_frame([ball(0.50, 0.125)], 0.00) is None
    event = None
    t = 0.04
    while t <= 1.20 + 1e-9:
        emitted = service.process_frame([ball(0.50, 0.125)], t)
        if emitted is not None:
            event = emitted
            break
        t = round(t + 0.04, 6)
    assert isinstance(event, DetectedEvent)
    assert event.verdict is GoalVerdict.AMBIGUOUS
    assert event.timestamp == pytest.approx(1.12)
    assert event.evidence.stage2_outcome is GoalStage2Outcome.INSUFFICIENT_FRAMES


def test_rim_overlapping_ball_detection_is_ignored():
    service = make_service()
    # 篮筐本身被误检为 basketball：框与已锁定篮筐框几乎重合
    rim_like = DetectedObject(
        label="basketball",
        confidence=0.33,
        bbox=BoundingBox(0.40, 0.10, 0.20, 0.05),
    )
    assert service.process_frame([rim_like], 0.00) is None
    assert service._pending_goal is None
    # 没有进入 pending 时，篮网区下落球不应确认成进球
    for t in (0.04, 0.08, 0.12):
        assert service.process_frame([ball(0.50, 0.32)], t) is None


def test_normal_ball_at_rim_center_is_not_filtered():
    service = make_service()
    # 正常篮球框（宽约篮筐一半）在筐口中心仍应作为阶段 1 进筐候选
    assert service.process_frame([ball(0.50, 0.125, width=0.05)], 0.00) is None
    assert service._pending_goal is not None
