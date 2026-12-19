from __future__ import annotations

import base64
import json
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Optional

DECISIONS_URL = "https://generativelanguage.googleapis.com/v1beta/decisions"
DEFAULT_DECISION_MODEL = "gemini-decision-2"
DEFAULT_RESOLUTION = "high"
PROMPT_VERSION = "2026-12-19-v4"

QUESTIONS = {
    "is_goal": {
        "type": "noul",
        "instructions": (
            "请判断该无声视频片段中篮球是否有效投进目标篮筐得分。"
            "以下均属于有效进球：空心入网、打板后落入篮筐、碰篮圈颠动后最终掉进篮网、"
            "以及上篮/补篮/扣篮把球送过篮圈。"
            "请重点依据三类视觉证据判断："
            "1) 轨迹：球从篮圈上方进入并穿过篮圈内部向下落出球网底端（落网后被篮下球员接住发球仍算进球）；"
            "2) 球网：球穿过时球网被明显撑开、翻起或向两侧剧烈抖动（注意排除微风或篮架轻震）；"
            "3) 球后反应：球垂直落在篮下、球员平静捡球发球或退防，而非向篮筐外弹开引发争抢篮板。"
            "以下明确不算进球：打铁或打板后弹开未落入网内；球仅擦到篮圈外侧、"
            "或从篮筐前方/后方/侧面掠过未穿过篮圈内部（即使视觉上与篮网短暂重叠）；"
            "三不沾；球在进筐前被封盖或接走。"
            "注意：正面或远景视角下，切勿仅凭球靠近篮网或短暂重合就判进球，必须确认球真正从篮圈上方穿过网底。"
        ),
    },
    "outcome": {
        "type": "choice",
        "instructions": "仅根据画面视觉证据，目标篮筐附近最可能发生了什么？",
        "criteria": {
            "made_swish_or_clean": "明确进球：空心入网、上篮或扣篮直接穿过篮圈内部落出球网",
            "made_bank_or_bounce": "明确进球：打板或碰篮圈颠动后，最终穿过篮圈落入球网得分",
            "rim_or_board_miss": "未进球：打铁或打板后弹开，未穿过篮圈落出球网",
            "grazed_or_passed_outside": "未进球：球从篮筐侧面、前方、后方掠过或擦到篮圈外侧掉落，未穿过篮圈内部",
            "no_shot_or_unclear": "无有效投篮、球在进筐前被封盖或接走，或严重遮挡无法判断",
        },
    },
}

RETRYABLE_HTTP_STATUS = {408, 409, 425, 429, 500, 502, 503, 504}
FATAL_HTTP_STATUS = {400, 401, 403, 404}


@dataclass(frozen=True)
class DecisionAnswer:
    probability: float
    outcome: Optional[str]
    outcome_probabilities: dict
    is_goal_confidence: Optional[float]
    usage: dict = field(default_factory=dict)


class GeminiError(Exception):
    def __init__(
        self,
        message: str,
        *,
        retryable: bool = False,
        fatal: bool = False,
        status: Optional[int] = None,
        body: str = "",
    ) -> None:
        super().__init__(message)
        self.message = message
        self.retryable = retryable
        self.fatal = fatal
        self.status = status
        self.body = body


def build_payload(
    clip_bytes: bytes,
    model: str = DEFAULT_DECISION_MODEL,
    resolution: str = DEFAULT_RESOLUTION,
) -> dict:
    encoded = base64.b64encode(clip_bytes).decode("ascii")
    return {
        "model": model,
        "input": [
            {
                "type": "video",
                "data": encoded,
                "mime_type": "video/mp4",
                "resolution": resolution,
            }
        ],
        "questions": QUESTIONS,
    }


def parse_response(data: dict) -> DecisionAnswer:
    try:
        answers = data["answers"]
        is_goal = answers["is_goal"]
        raw_probability = is_goal["noul"]
        probability = float(raw_probability)
    except (KeyError, TypeError, ValueError) as exc:
        raise GeminiError(
            f"malformed decision response: {exc}",
            retryable=False,
        ) from exc
    if not 0.0 <= probability <= 1.0:
        raise GeminiError(
            f"decision probability out of range: {probability}",
            retryable=False,
        )
    outcome_block = answers.get("outcome") or {}
    outcome = outcome_block.get("choice")
    if outcome is not None:
        outcome = str(outcome)
    probabilities = outcome_block.get("probabilities") or {}
    if not isinstance(probabilities, dict):
        probabilities = {}
    confidence = is_goal.get("confidence")
    try:
        confidence_value = float(confidence) if confidence is not None else None
    except (TypeError, ValueError):
        confidence_value = None
    usage = data.get("usage") or {}
    if not isinstance(usage, dict):
        usage = {}
    return DecisionAnswer(
        probability=round(probability, 6),
        outcome=outcome,
        outcome_probabilities={
            str(key): float(value)
            for key, value in probabilities.items()
            if isinstance(value, (int, float))
        },
        is_goal_confidence=confidence_value,
        usage=usage,
    )


def _is_spending_cap(body: str) -> bool:
    lowered = body.lower()
    markers = (
        "spending cap",
        "spending limit",
        "monthly spending",
        "billing account",
        "budget exhausted",
        "budget exceeded",
    )
    return any(marker in lowered for marker in markers)


def classify_http_error(status: int, body: str) -> GeminiError:
    if status in FATAL_HTTP_STATUS or _is_spending_cap(body):
        return GeminiError(
            f"decision API rejected request (HTTP {status}): {body[:300]}",
            retryable=False,
            fatal=True,
            status=status,
            body=body,
        )
    if status in RETRYABLE_HTTP_STATUS or status >= 500:
        return GeminiError(
            f"decision API temporarily unavailable (HTTP {status}): {body[:300]}",
            retryable=True,
            status=status,
            body=body,
        )
    return GeminiError(
        f"decision API error (HTTP {status}): {body[:300]}",
        retryable=False,
        status=status,
        body=body,
    )


def _post_json(url: str, api_key: str, payload: dict, timeout: float) -> dict:
    request = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "x-goog-api-key": api_key,
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        raw = response.read().decode("utf-8")
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise GeminiError("decision API returned non-object JSON", retryable=False)
    return data


class DecisionClient:
    """Thread-safe Decision 2 client with bounded retries and fail-fast on fatal errors."""

    def __init__(
        self,
        api_key: str,
        *,
        model: str = DEFAULT_DECISION_MODEL,
        resolution: str = DEFAULT_RESOLUTION,
        timeout: float = 180.0,
        max_attempts: int = 3,
        retry_backoff: float = 1.0,
        url: str = DECISIONS_URL,
        opener: Optional[Callable[[str, str, dict, float], dict]] = None,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        if not api_key or not api_key.strip():
            raise ValueError("api_key is required")
        self.api_key = api_key.strip()
        self.model = model
        self.resolution = resolution
        self.timeout = timeout
        self.max_attempts = max(1, int(max_attempts))
        self.retry_backoff = retry_backoff
        self.url = url
        self._opener = opener or _post_json
        self._sleep = sleep
        self._custom_sleep = sleep is not time.sleep
        self._stop_event = threading.Event()
        self.fatal_error: Optional[GeminiError] = None
        self._lock = threading.Lock()

    @property
    def stopped(self) -> bool:
        return self._stop_event.is_set()

    def _mark_fatal(self, error: GeminiError) -> None:
        with self._lock:
            if self.fatal_error is None:
                self.fatal_error = error
        self._stop_event.set()

    def evaluate_bytes(self, clip_bytes: bytes) -> DecisionAnswer:
        if self.stopped:
            raise self.fatal_error or GeminiError(
                "decision client stopped", fatal=True
            )
        payload = build_payload(clip_bytes, self.model, self.resolution)
        last_error: Optional[GeminiError] = None
        for attempt in range(self.max_attempts):
            if self.stopped:
                raise self.fatal_error or GeminiError(
                    "decision client stopped", fatal=True
                )
            try:
                data = self._opener(self.url, self.api_key, payload, self.timeout)
                return parse_response(data)
            except urllib.error.HTTPError as exc:
                try:
                    body = exc.read().decode("utf-8", errors="replace")
                except Exception:  # noqa: BLE001
                    body = ""
                error = classify_http_error(int(exc.code), body)
            except GeminiError as exc:
                error = exc
            except (urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError) as exc:
                error = GeminiError(
                    f"decision API request failed: {exc}",
                    retryable=True,
                )
            if error.fatal:
                self._mark_fatal(error)
                raise error
            last_error = error
            if not error.retryable or attempt + 1 >= self.max_attempts:
                raise error
            delay = self.retry_backoff * (2**attempt)
            if self._custom_sleep:
                self._sleep(delay)
                if self.stopped:
                    raise self.fatal_error or GeminiError(
                        "decision client stopped", fatal=True
                    )
            elif self._stop_event.wait(delay):
                raise self.fatal_error or GeminiError(
                    "decision client stopped", fatal=True
                )
        raise last_error or GeminiError("decision request failed")

    def evaluate_clip(self, clip_path: Path) -> DecisionAnswer:
        return self.evaluate_bytes(Path(clip_path).read_bytes())
