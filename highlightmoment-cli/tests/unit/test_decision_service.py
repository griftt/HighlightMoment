from pathlib import Path

import pytest

from highlightmoment_cli.config import AnalysisConfig
from highlightmoment_cli.decision import service
from highlightmoment_cli.decision.cache import DecisionCache
from highlightmoment_cli.decision.clips import ClipResult
from highlightmoment_cli.decision.config import DecisionConfig, classify
from highlightmoment_cli.decision.gemini import DecisionAnswer, GeminiError
from highlightmoment_cli.decision.scanner import Candidate
from highlightmoment_cli.domain import BoundingBox
from highlightmoment_cli.errors import ErrorCode, HMError


@pytest.mark.parametrize(
    ("prob", "outcome", "expected"),
    [
        (0.9, "made_swish_or_clean", "confirmed"),
        (0.85, "made_bank_or_bounce", "confirmed"),
        (0.9, "rim_or_board_miss", "review"),
        (0.84, "made_bank_or_bounce", "review"),
        (0.6, "rim_or_board_miss", "review"),
        (0.45, "grazed_or_passed_outside", "review"),
        (0.44, "made_swish_or_clean", "rejected"),
        (0.1, "no_shot_or_unclear", "rejected"),
        (None, None, "error"),
    ],
)
def test_classify_thresholds(prob, outcome, expected):
    assert classify(prob, outcome, 0.85, 0.45) == expected


def test_classify_routes_missing_outcome_to_review():
    assert classify(0.9, None, 0.85, 0.45) == "review"
    assert classify(0.6, None, 0.85, 0.45) == "review"
    assert classify(0.4, None, 0.85, 0.45) == "rejected"


class _FakeInference:
    provider = "cpu"


class _FakeClient:
    def __init__(self, answers):
        self.answers = answers
        self.calls = []
        self.fatal_error = None

    def evaluate_clip(self, clip_path):
        self.calls.append(Path(clip_path))
        value = self.answers[Path(clip_path).name]
        if isinstance(value, Exception):
            if getattr(value, "fatal", False):
                self.fatal_error = value
            raise value
        return value


def _answer(prob, outcome):
    return DecisionAnswer(
        probability=prob,
        outcome=outcome,
        outcome_probabilities={outcome: prob},
        is_goal_confidence=0.9,
        usage={"input_tokens": 2000, "total_tokens": 2000},
    )


def _setup(monkeypatch, tmp_path, candidates, answers, **config_overrides):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"video")

    meta = type(
        "Meta",
        (),
        {"duration": 60.0, "fps": 30.0, "width": 1920, "height": 1080},
    )()
    monkeypatch.setattr(service, "probe_video", lambda path: meta)

    scan_calls = {}

    def fake_scan(*args, **kwargs):
        scan_calls.update(kwargs)
        kwargs["stats_out"].update({"frames": 100, "hits": 7})
        return list(candidates)

    monkeypatch.setattr(service, "scan_candidates", fake_scan)

    clips_dir = tmp_path / "out" / "decision_clips"

    def fake_cut(video_arg, cands, clips_dir_arg, **kwargs):
        results = {}
        clips_dir_arg = Path(clips_dir_arg)
        clips_dir_arg.mkdir(parents=True, exist_ok=True)
        for candidate in cands:
            path = clips_dir_arg / f"cand_{candidate.index:03d}.mp4"
            path.write_bytes(f"clip-{candidate.index}".encode())
            results[candidate.index] = ClipResult(
                index=candidate.index,
                timestamp=candidate.timestamp,
                path=path,
                start=max(0.0, candidate.timestamp - 3.0),
                end=min(60.0, candidate.timestamp + 3.0),
            )
        return results

    monkeypatch.setattr(service, "cut_review_clips", fake_cut)
    client = _FakeClient(answers)
    config = AnalysisConfig(
        initial_calibrated_box=BoundingBox(0.4, 0.2, 0.1, 0.05)
    )
    decision_config = DecisionConfig(
        concurrency=2,
        clip_workers=2,
        cache_dir=str(tmp_path / "cache"),
        **config_overrides,
    )
    return video, config, client, decision_config, scan_calls


def test_analyze_video_with_decision_exports_only_confirmed(tmp_path, monkeypatch):
    candidates = [
        Candidate(timestamp=10.0, confidence=0.9, distance=0.1, index=99),
        Candidate(timestamp=20.0, confidence=0.8, distance=0.2, index=99),
        Candidate(timestamp=30.0, confidence=0.7, distance=0.3, index=99),
        Candidate(timestamp=40.0, confidence=0.6, distance=0.4, index=99),
    ]
    answers = {
        "cand_001.mp4": _answer(0.95, "made_goal"),
        "cand_002.mp4": _answer(0.60, "rim_miss_or_rebound"),
        "cand_003.mp4": _answer(0.20, "rim_miss_or_rebound"),
        "cand_004.mp4": GeminiError("temporary failure", retryable=False),
    }
    video, config, client, decision_config, scan_calls = _setup(
        monkeypatch, tmp_path, candidates, answers
    )
    out = tmp_path / "out"
    result = service.analyze_video_with_decision(
        video_path=video,
        config=config,
        inference=_FakeInference(),
        out_dir=out,
        logger=None,
        model_name="yolo",
        model_sha256="sha",
        provider="cpu",
        emit_clips=True,
        emit_thumbs=False,
        decision_config=decision_config,
        api_key="unused",
        cache=DecisionCache(tmp_path / "cache"),
        client=client,
    )
    assert scan_calls["sample_fps"] == 8.0
    assert [event["index"] for event in result["events"]] == [1]
    assert [event["timestamp"] for event in result["events"]] == [10.0]
    assert [event["status"] for event in result["events"]] == ["confirmed"]
    first = result["events"][0]
    assert first["start"] == pytest.approx(7.0)
    assert first["end"] == pytest.approx(13.0)
    assert first["confidence"] == pytest.approx(0.95)
    assert Path(first["clip"]).is_file()
    assert first["evidence"]["outcome"] == "made_goal"
    assert first["evidence"]["probability"] == pytest.approx(0.95)
    assert result["summary"]["goals"] == 1
    assert result["summary"]["confirmed"] == 1
    assert result["summary"]["ambiguous"] == 0
    assert result["summary"]["candidates"] == 4
    assert result["summary"]["rejected"] == 1
    assert result["summary"]["errors"] == 1
    decision = result["decision"]
    assert decision["model"] == "gemini-decision-2"
    assert decision["thresholds"] == {"confirm": 0.85, "review": 0.45}
    assert decision["scan"]["frames"] == 100
    assert decision["scan"]["hits"] == 7
    assert decision["scan"]["candidates"] == 4
    assert decision["usage"]["apiCalls"] == 3
    assert decision["usage"]["inputTokens"] == 6000
    statuses = {item["index"]: item["status"] for item in decision["candidates"]}
    assert statuses == {1: "confirmed", 2: "review", 3: "rejected", 4: "error"}
    assert decision["candidates"][3]["error"] == "temporary failure"
    assert result["config"]["decisionModel"] == "gemini-decision-2"
    assert result["config"]["rimBox"]["x"] == pytest.approx(0.4)


def test_analyze_video_with_decision_uses_cache_on_second_run(tmp_path, monkeypatch):
    candidates = [
        Candidate(timestamp=10.0, confidence=0.9, distance=0.1),
        Candidate(timestamp=20.0, confidence=0.8, distance=0.2),
    ]
    answers = {
        "cand_001.mp4": _answer(0.95, "made_goal"),
        "cand_002.mp4": _answer(0.10, "rim_miss_or_rebound"),
    }
    video, config, client, decision_config, _ = _setup(
        monkeypatch, tmp_path, candidates, answers
    )
    cache = DecisionCache(tmp_path / "cache")
    kwargs = dict(
        video_path=video,
        config=config,
        inference=_FakeInference(),
        out_dir=tmp_path / "out",
        logger=None,
        model_name="yolo",
        model_sha256="sha",
        provider="cpu",
        emit_clips=False,
        emit_thumbs=False,
        decision_config=decision_config,
        api_key="unused",
        cache=cache,
        client=client,
    )
    first = service.analyze_video_with_decision(**kwargs)
    assert len(client.calls) == 2
    assert first["decision"]["usage"]["apiCalls"] == 2
    assert first["decision"]["usage"]["cachedCalls"] == 0
    assert first["events"][0]["clip"] is None  # emit_clips False

    second_client = _FakeClient({})
    second = service.analyze_video_with_decision(**{**kwargs, "client": second_client})
    assert second_client.calls == []
    assert second["decision"]["usage"]["apiCalls"] == 0
    assert second["decision"]["usage"]["cachedCalls"] == 2
    assert second["summary"]["confirmed"] == 1
    assert second["decision"]["candidates"][0]["cached"] is True


def test_analyze_video_with_decision_auto_detects_rim(tmp_path, monkeypatch):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    detected = BoundingBox(0.4, 0.2, 0.1, 0.05)
    calls = {}

    def fake_detect_rim(*args, **kwargs):
        calls.update(kwargs)
        return detected

    monkeypatch.setattr(service, "detect_rim_box", fake_detect_rim)
    monkeypatch.setattr(
        service,
        "probe_video",
        lambda path: type(
            "Meta",
            (),
            {"duration": 60.0, "fps": 30.0, "width": 1920, "height": 1080},
        )(),
    )
    monkeypatch.setattr(service, "scan_candidates", lambda *a, **k: [])
    config = AnalysisConfig()
    result = service.analyze_video_with_decision(
        video_path=video,
        config=config,
        inference=_FakeInference(),
        out_dir=tmp_path / "out",
        logger=None,
        model_name="yolo",
        model_sha256="sha",
        provider="cpu",
        decision_config=DecisionConfig(),
        api_key="key",
        cache=DecisionCache(tmp_path / "cache"),
        client=_FakeClient({}),
    )
    assert calls["target_labels"] == config.target_labels
    assert result["config"]["rimBoxSource"] == "auto"
    assert result["config"]["rimBox"]["x"] == pytest.approx(0.4)


def test_analyze_video_with_decision_fails_when_rim_not_found(tmp_path, monkeypatch):
    video = tmp_path / "game.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(service, "detect_rim_box", lambda *a, **k: None)
    config = AnalysisConfig()
    with pytest.raises(HMError) as excinfo:
        service.analyze_video_with_decision(
            video_path=video,
            config=config,
            inference=_FakeInference(),
            out_dir=tmp_path / "out",
            logger=None,
            model_name="yolo",
            model_sha256="sha",
            provider="cpu",
            decision_config=DecisionConfig(),
            api_key="key",
            cache=DecisionCache(tmp_path / "cache"),
            client=_FakeClient({}),
        )
    assert excinfo.value.code is ErrorCode.INVALID_ARGUMENT
    assert "--rim-box" in excinfo.value.hint


def test_analyze_video_with_decision_aborts_on_fatal_api_error(tmp_path, monkeypatch):
    candidates = [Candidate(timestamp=10.0, confidence=0.9, distance=0.1)]
    fatal = GeminiError("invalid api key", fatal=True)
    answers = {"cand_001.mp4": fatal}
    video, config, client, decision_config, _ = _setup(
        monkeypatch, tmp_path, candidates, answers
    )
    with pytest.raises(HMError) as excinfo:
        service.analyze_video_with_decision(
            video_path=video,
            config=config,
            inference=_FakeInference(),
            out_dir=tmp_path / "out",
            logger=None,
            model_name="yolo",
            model_sha256="sha",
            provider="cpu",
            decision_config=decision_config,
            api_key="unused",
            cache=DecisionCache(tmp_path / "cache"),
            client=client,
        )
    assert excinfo.value.code is ErrorCode.MODEL_INFERENCE_FAILED
    assert "invalid api key" in excinfo.value.message


def test_analyze_video_with_decision_truncates_to_max_candidates(tmp_path, monkeypatch):
    candidates = [
        Candidate(timestamp=float(ts), confidence=0.9, distance=0.1)
        for ts in (10.0, 20.0, 30.0)
    ]
    answers = {
        "cand_001.mp4": _answer(0.95, "made_goal"),
        "cand_002.mp4": _answer(0.1, "rim_miss_or_rebound"),
    }
    video, config, client, decision_config, _ = _setup(
        monkeypatch, tmp_path, candidates, answers, max_candidates=2
    )
    result = service.analyze_video_with_decision(
        video_path=video,
        config=config,
        inference=_FakeInference(),
        out_dir=tmp_path / "out",
        logger=None,
        model_name="yolo",
        model_sha256="sha",
        provider="cpu",
        emit_clips=False,
        emit_thumbs=False,
        decision_config=decision_config,
        api_key="unused",
        cache=DecisionCache(tmp_path / "cache"),
        client=client,
    )
    assert result["decision"]["scan"]["truncated"] is True
    assert result["decision"]["scan"]["candidates"] == 3
    assert result["decision"]["scan"]["kept"] == 2
    assert result["summary"]["candidates"] == 2
    assert len(client.calls) == 2


def test_resolve_api_key_from_env_and_file(tmp_path, monkeypatch):
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    with pytest.raises(HMError) as excinfo:
        service.resolve_api_key(None)
    assert excinfo.value.code is ErrorCode.INVALID_ARGUMENT

    monkeypatch.setenv("GEMINI_API_KEY", "env-key")
    assert service.resolve_api_key(None) == "env-key"

    key_file = tmp_path / "key.txt"
    key_file.write_text("file-key\n", encoding="utf-8")
    assert service.resolve_api_key(None, str(key_file)) == "file-key"

    empty_file = tmp_path / "empty.txt"
    empty_file.write_text("  \n", encoding="utf-8")
    with pytest.raises(HMError):
        service.resolve_api_key(None, str(empty_file))
    with pytest.raises(HMError):
        service.resolve_api_key(None, str(tmp_path / "missing.txt"))


def test_sum_usage_reads_total_input_tokens():
    from types import SimpleNamespace

    item = SimpleNamespace(
        cached=False,
        probability=0.9,
        usage={"total_tokens": 2163, "total_input_tokens": 2163},
    )
    usage = service._sum_usage([item])
    assert usage["apiCalls"] == 1
    assert usage["inputTokens"] == 2163
    assert usage["totalTokens"] == 2163


def test_analyze_video_with_decision_cuts_deliverable_clips_lazily(
    tmp_path, monkeypatch
):
    candidates = [
        Candidate(timestamp=10.0, confidence=0.9, distance=0.1),
        Candidate(timestamp=20.0, confidence=0.8, distance=0.2),
        Candidate(timestamp=30.0, confidence=0.7, distance=0.3),
    ]
    answers = {
        "cand_001_review.mp4": _answer(0.95, "made_goal"),
        "cand_002_review.mp4": _answer(0.10, "rim_miss_or_rebound"),
        "cand_003_review.mp4": _answer(0.96, "made_goal"),
    }
    video, config, client, decision_config, _ = _setup(
        monkeypatch, tmp_path, candidates, answers
    )

    def fake_review_cut(video_arg, cands, clips_dir_arg, **kwargs):
        clips_dir_arg = Path(clips_dir_arg)
        clips_dir_arg.mkdir(parents=True, exist_ok=True)
        results = {}
        for candidate in cands:
            review = clips_dir_arg / f"cand_{candidate.index:03d}_review.mp4"
            review.write_bytes(f"review-{candidate.index}".encode())
            results[candidate.index] = ClipResult(
                index=candidate.index,
                timestamp=candidate.timestamp,
                path=None,
                start=max(0.0, candidate.timestamp - 3.0),
                end=min(60.0, candidate.timestamp + 3.0),
                decision_path=review,
            )
        return results

    monkeypatch.setattr(service, "cut_review_clips", fake_review_cut)
    cut_calls = []

    def fake_final_cut(video_arg, timestamp, output, **kwargs):
        cut_calls.append(timestamp)
        Path(output).parent.mkdir(parents=True, exist_ok=True)
        Path(output).write_bytes(b"clip")
        return Path(output)

    monkeypatch.setattr(service, "cut_clip", fake_final_cut)

    result = service.analyze_video_with_decision(
        video_path=video,
        config=config,
        inference=_FakeInference(),
        out_dir=tmp_path / "out",
        logger=None,
        model_name="yolo",
        model_sha256="sha",
        provider="cpu",
        emit_clips=True,
        emit_thumbs=False,
        decision_config=decision_config,
        api_key="unused",
        cache=DecisionCache(tmp_path / "cache"),
        client=client,
    )
    assert cut_calls == [10.0, 30.0]
    assert [event["timestamp"] for event in result["events"]] == [10.0, 30.0]
    assert all(Path(event["clip"]).is_file() for event in result["events"])
    statuses = {
        item["index"]: (item["status"], item["clip"])
        for item in result["decision"]["candidates"]
    }
    assert statuses[1][0] == "confirmed" and statuses[1][1] is not None
    assert statuses[2] == ("rejected", None)
    assert statuses[3][0] == "confirmed" and statuses[3][1] is not None
