import base64
import io
import json
import urllib.error

import pytest

from highlightmoment_cli.decision import gemini
from highlightmoment_cli.decision.gemini import (
    DecisionClient,
    GeminiError,
    build_payload,
    classify_http_error,
    parse_response,
)


def test_build_payload_encodes_video_and_questions():
    payload = build_payload(b"abc", model="gemini-decision-2", resolution="high")
    assert payload["model"] == "gemini-decision-2"
    video = payload["input"][0]
    assert video["type"] == "video"
    assert video["mime_type"] == "video/mp4"
    assert video["resolution"] == "high"
    assert base64.b64decode(video["data"]) == b"abc"
    assert set(payload["questions"]) == {"is_goal", "outcome"}
    assert payload["questions"]["is_goal"]["type"] == "noul"


def test_parse_response_extracts_answers_and_usage():
    data = {
        "answers": {
            "is_goal": {"noul": 0.9123, "confidence": 0.88},
            "outcome": {
                "choice": "made_goal",
                "probabilities": {"made_goal": 0.9, "rim_miss_or_rebound": 0.1},
            },
        },
        "usage": {"total_tokens": 2070, "input_tokens": 2070},
    }
    answer = parse_response(data)
    assert answer.probability == pytest.approx(0.9123)
    assert answer.outcome == "made_goal"
    assert answer.outcome_probabilities["made_goal"] == pytest.approx(0.9)
    assert answer.is_goal_confidence == pytest.approx(0.88)
    assert answer.usage["total_tokens"] == 2070


@pytest.mark.parametrize(
    "data",
    [
        {},
        {"answers": {}},
        {"answers": {"is_goal": {}}},
        {"answers": {"is_goal": {"noul": "nope"}}},
        {"answers": {"is_goal": {"noul": 1.5}}},
    ],
)
def test_parse_response_rejects_malformed(data):
    with pytest.raises(GeminiError) as excinfo:
        parse_response(data)
    assert excinfo.value.retryable is False


def test_classify_http_error_marks_fatal_and_retryable():
    assert classify_http_error(401, "bad key").fatal is True
    assert classify_http_error(403, "forbidden").fatal is True
    spending = classify_http_error(
        429, '{"error": {"status": "RESOURCE_EXHAUSTED", "message": "Monthly spending cap reached"}}'
    )
    assert spending.fatal is True
    assert spending.retryable is False
    rate_limit = classify_http_error(429, "too many requests")
    assert rate_limit.retryable is True
    assert rate_limit.fatal is False
    assert classify_http_error(503, "unavailable").retryable is True


def _http_error(status: int, body: str):
    return urllib.error.HTTPError(
        gemini.DECISIONS_URL,
        status,
        "error",
        {},
        io.BytesIO(body.encode("utf-8")),
    )


def _ok_payload(prob=0.9, outcome="made_goal"):
    return {
        "answers": {
            "is_goal": {"noul": prob},
            "outcome": {"choice": outcome, "probabilities": {outcome: prob}},
        },
        "usage": {"total_tokens": 100},
    }


def test_client_retries_retryable_errors_then_succeeds():
    attempts = []
    sleeps = []

    def opener(url, key, payload, timeout):
        attempts.append(1)
        if len(attempts) < 3:
            raise _http_error(503, "try later")
        return _ok_payload()

    client = DecisionClient(
        "key",
        opener=opener,
        sleep=sleeps.append,
        max_attempts=3,
        retry_backoff=0.5,
    )
    answer = client.evaluate_bytes(b"video")
    assert answer.probability == pytest.approx(0.9)
    assert len(attempts) == 3
    assert sleeps == [0.5, 1.0]


def test_client_does_not_retry_fatal_error_and_stops():
    attempts = []

    def opener(url, key, payload, timeout):
        attempts.append(1)
        raise _http_error(401, "invalid api key")

    client = DecisionClient("key", opener=opener, sleep=lambda _: None)
    with pytest.raises(GeminiError) as excinfo:
        client.evaluate_bytes(b"video")
    assert excinfo.value.fatal is True
    assert len(attempts) == 1
    assert client.stopped is True
    assert client.fatal_error is not None
    with pytest.raises(GeminiError):
        client.evaluate_bytes(b"video")
    assert len(attempts) == 1


def test_client_retries_network_error_then_raises_after_max_attempts():
    attempts = []

    def opener(url, key, payload, timeout):
        attempts.append(1)
        raise urllib.error.URLError("offline")

    client = DecisionClient(
        "key", opener=opener, sleep=lambda _: None, max_attempts=3
    )
    with pytest.raises(GeminiError) as excinfo:
        client.evaluate_bytes(b"video")
    assert excinfo.value.retryable is True
    assert excinfo.value.fatal is False
    assert len(attempts) == 3


def test_client_requires_api_key():
    with pytest.raises(ValueError):
        DecisionClient("  ")


def test_client_sends_expected_payload():
    captured = {}

    def opener(url, key, payload, timeout):
        captured.update(url=url, key=key, payload=payload, timeout=timeout)
        return _ok_payload()

    client = DecisionClient(
        "secret", model="gemini-decision-2", resolution="low", opener=opener, timeout=42
    )
    client.evaluate_bytes(b"abc")
    assert captured["url"] == gemini.DECISIONS_URL
    assert captured["key"] == "secret"
    assert captured["timeout"] == 42
    assert captured["payload"]["model"] == "gemini-decision-2"
    assert captured["payload"]["input"][0]["resolution"] == "low"
    assert json.loads(json.dumps(captured["payload"]))["questions"] == gemini.QUESTIONS


def test_questions_use_v4_silent_goal_criteria():
    assert gemini.PROMPT_VERSION == "2026-12-19-v4"
    criteria = set(gemini.QUESTIONS["outcome"]["criteria"])
    assert criteria == {
        "made_swish_or_clean",
        "made_bank_or_bounce",
        "rim_or_board_miss",
        "grazed_or_passed_outside",
        "no_shot_or_unclear",
    }
    instructions = gemini.QUESTIONS["is_goal"]["instructions"]
    assert "打板" in instructions
    assert "球网" in instructions
    assert "无声" in instructions
    assert "声音" not in instructions
