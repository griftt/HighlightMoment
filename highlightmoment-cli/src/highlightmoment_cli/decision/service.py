from __future__ import annotations

import os
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import asdict, dataclass, field, replace
from pathlib import Path
from typing import Callable, Optional

from ..config import AnalysisConfig, ClipConfig
from ..domain import BoundingBox
from ..errors import ErrorCode, HMError, WarningCode
from ..output.schema import build_result
from ..video.reader import probe_video
from ..video.thumbs import save_thumbnail
from .cache import DecisionCache, cache_key, file_sha256
from .clips import (
    ClipResult,
    clip_path_for,
    cut_clip,
    cut_review_clips,
    should_use_rim_roi,
)
from .config import DecisionConfig, classify
from .gemini import (
    PROMPT_VERSION,
    DecisionAnswer,
    DecisionClient,
    GeminiError,
)
from .rim import detect_rim_box
from .scanner import Candidate, scan_candidates, scan_dynamic_candidates

DEFAULT_API_KEY_ENV = "GEMINI_API_KEY"


@dataclass
class CandidateDecision:
    candidate: Candidate
    clip_result: ClipResult
    probability: Optional[float] = None
    outcome: Optional[str] = None
    outcome_probabilities: dict = field(default_factory=dict)
    is_goal_confidence: Optional[float] = None
    usage: dict = field(default_factory=dict)
    cached: bool = False
    status: str = "pending"
    error: Optional[str] = None

    def to_dict(self) -> dict:
        return {
            "index": self.candidate.index,
            "timestamp": self.candidate.timestamp,
            "source": self.candidate.source,
            "candidateConfidence": self.candidate.confidence,
            "candidateDistance": self.candidate.distance,
            "clip": str(self.clip_result.path) if self.clip_result.path else None,
            "probability": self.probability,
            "outcome": self.outcome,
            "outcomeProbabilities": self.outcome_probabilities,
            "isGoalConfidence": self.is_goal_confidence,
            "cached": self.cached,
            "status": self.status,
            "error": self.error,
            "usage": self.usage,
        }


def resolve_api_key(
    api_key: Optional[str],
    api_key_file: Optional[str] = None,
) -> str:
    if api_key and api_key.strip():
        return api_key.strip()
    if api_key_file:
        path = Path(api_key_file)
        try:
            value = path.read_text(encoding="utf-8").strip()
        except OSError as exc:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                f"cannot read decision API key file: {path}: {exc}",
                hint="检查 --decision-api-key-file 路径与文件权限",
                cause=exc,
            ) from exc
        if not value:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                f"decision API key file is empty: {path}",
                hint="在文件中写入 GEMINI_API_KEY，或改用环境变量 GEMINI_API_KEY",
            )
        return value
    value = os.environ.get(DEFAULT_API_KEY_ENV, "").strip()
    if value:
        return value
    raise HMError(
        ErrorCode.INVALID_ARGUMENT,
        "decision mode requires an API key",
        hint=(
            f"设置环境变量 {DEFAULT_API_KEY_ENV}，或传入 "
            "--decision-api-key-file PATH"
        ),
    )


def _log(logger, method: str, message: str, **fields) -> None:
    if logger is None:
        return
    getattr(logger, method)("decision", message, **fields)


def _update_progress(
    progress_cb: Optional[Callable[[float], None]],
    value: float,
) -> None:
    if progress_cb is not None:
        progress_cb(max(0.0, min(1.0, value)))


def _cache_value(answer: DecisionAnswer) -> dict:
    return {
        "probability": answer.probability,
        "outcome": answer.outcome,
        "outcomeProbabilities": answer.outcome_probabilities,
        "isGoalConfidence": answer.is_goal_confidence,
        "usage": answer.usage,
    }


def _answer_from_cache(value: dict) -> DecisionAnswer:
    return DecisionAnswer(
        probability=float(value["probability"]),
        outcome=value.get("outcome"),
        outcome_probabilities=dict(value.get("outcomeProbabilities") or {}),
        is_goal_confidence=value.get("isGoalConfidence"),
        usage=dict(value.get("usage") or {}),
    )


def _evaluate_candidate(
    candidate: Candidate,
    clip_result: ClipResult,
    client: DecisionClient,
    cache: DecisionCache,
    config: DecisionConfig,
) -> CandidateDecision:
    decision = CandidateDecision(candidate=candidate, clip_result=clip_result)
    review_path = clip_result.decision_path or clip_result.path
    if clip_result.error or review_path is None:
        decision.status = "error"
        decision.error = clip_result.error or "clip missing"
        return decision
    clip_path = Path(review_path)
    try:
        digest = file_sha256(clip_path)
    except OSError as exc:
        decision.status = "error"
        decision.error = f"cannot hash clip: {exc}"
        return decision
    key = cache_key(digest, config.model, PROMPT_VERSION, config.resolution)
    cached_value = cache.get(key)
    try:
        if cached_value is not None:
            answer = _answer_from_cache(cached_value)
            decision.cached = True
        else:
            answer = client.evaluate_clip(clip_path)
            cache.put(key, _cache_value(answer))
    except GeminiError as exc:
        decision.status = "error"
        decision.error = exc.message
        return decision
    except Exception as exc:  # noqa: BLE001
        decision.status = "error"
        decision.error = f"{type(exc).__name__}: {exc}"
        return decision
    decision.probability = answer.probability
    decision.outcome = answer.outcome
    decision.outcome_probabilities = answer.outcome_probabilities
    decision.is_goal_confidence = answer.is_goal_confidence
    decision.usage = answer.usage
    decision.status = classify(
        answer.probability,
        answer.outcome,
        config.confirm_threshold,
        config.review_threshold,
    )
    return decision


def _sum_usage(decisions: list[CandidateDecision]) -> dict:
    totals: dict[str, float] = {}
    api_calls = 0
    cached_calls = 0
    for decision in decisions:
        if decision.cached:
            cached_calls += 1
        elif decision.probability is not None:
            api_calls += 1
        for key, value in (decision.usage or {}).items():
            if isinstance(value, (int, float)):
                totals[key] = totals.get(key, 0) + value
    result = {
        "apiCalls": api_calls,
        "cachedCalls": cached_calls,
        "inputTokens": int(
            totals.get(
                "input_tokens",
                totals.get(
                    "inputTokens",
                    totals.get("total_input_tokens", 0),
                ),
            )
        ),
        "totalTokens": int(totals.get("total_tokens", totals.get("totalTokens", 0))),
    }
    if "input_tokens_by_modality" in totals:
        result["inputTokensByModality"] = totals["input_tokens_by_modality"]
    return result


def analyze_video_with_decision(
    video_path: Path,
    config: AnalysisConfig,
    inference,
    out_dir: Path,
    logger,
    model_name: str,
    model_sha256: str,
    provider: str,
    emit_clips: bool = True,
    emit_thumbs: bool = True,
    clip_config: Optional[ClipConfig] = None,
    progress_cb: Optional[Callable[[float], None]] = None,
    warnings: Optional[list[dict]] = None,
    decision_config: Optional[DecisionConfig] = None,
    api_key: Optional[str] = None,
    cache: Optional[DecisionCache] = None,
    client: Optional[DecisionClient] = None,
) -> dict:
    start_clock = time.perf_counter()
    video_path = Path(video_path)
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    decision_config = decision_config or DecisionConfig()
    if clip_config is None:
        clip_config = ClipConfig()
    if warnings is None:
        warnings = []

    if decision_config.review_threshold > decision_config.confirm_threshold:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "decision review threshold must not exceed confirm threshold",
        )
    if decision_config.max_candidates < 1:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "decision max candidates must be >= 1",
        )
    if decision_config.sample_fps <= 0:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "decision sample fps must be > 0",
        )
    if decision_config.clip_height <= 0:
        raise HMError(
            ErrorCode.INVALID_ARGUMENT,
            "decision clip height must be > 0",
        )
    is_dynamic_camera = config.camera_mode == "dynamic"
    rim_box: Optional[BoundingBox] = config.initial_calibrated_box
    rim_source = "manual" if rim_box is not None else ("dynamic" if is_dynamic_camera else "auto")
    if rim_box is None and not is_dynamic_camera:
        _log(logger, "info", "auto detecting rim", stage="calibrating")
        rim_box = detect_rim_box(
            video_path,
            inference,
            start_time=config.start_time,
            end_time=config.end_time,
            rotate180=config.rotate180,
            target_labels=config.target_labels,
            hoop_fallback_labels=config.hoop_fallback_labels,
            logger=logger,
        )
        if rim_box is None:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                "cannot locate the rim automatically",
                hint=(
                    "检查画面是否倒置（倒置时加 --rotate180）或换更清晰的片段；"
                    "也可用 --rim-box x,y,w,h 手动指定篮筐位置"
                ),
            )
        _log(
            logger,
            "info",
            "rim auto-detected",
            stage="calibrating",
            x=round(rim_box.x, 4),
            y=round(rim_box.y, 4),
            width=round(rim_box.width, 4),
            height=round(rim_box.height, 4),
        )
    if client is None:
        resolved_key = resolve_api_key(
            api_key, decision_config.api_key_file
        )
        client = DecisionClient(
            resolved_key,
            model=decision_config.model,
            resolution=decision_config.resolution,
            timeout=decision_config.api_timeout,
            max_attempts=decision_config.max_attempts,
        )
    if cache is None:
        cache = DecisionCache(
            Path(decision_config.cache_dir) if decision_config.cache_dir else None
        )

    meta = probe_video(video_path)
    duration = meta.duration
    _log(
        logger,
        "info",
        "decision pipeline started",
        stage="scanning",
        camera_mode=config.camera_mode,
        model=decision_config.model,
        resolution=decision_config.resolution,
        video=str(video_path),
        duration=round(duration, 3),
        fps=round(meta.fps, 3),
        width=meta.width,
        height=meta.height,
    )

    # Phase 1: lightweight rim-ROI candidate scan.
    _log(logger, "info", "candidate scan started", stage="scanning")
    scan_stats: dict = {}
    last_scan_report = {"percent": -1, "at": -1e9}

    def scan_progress(fraction: float) -> None:
        _update_progress(progress_cb, 0.35 * fraction)
        percent = int(round(fraction * 100))
        now = time.monotonic()
        if (
            percent >= last_scan_report["percent"] + 1
            or percent >= 100
            or now - last_scan_report["at"] >= 2.0
        ):
            reported = max(last_scan_report["percent"], percent)
            last_scan_report["percent"] = reported
            last_scan_report["at"] = now
            _log(
                logger,
                "info",
                f"scanning candidates {reported}%",
                stage="scanning",
                percent=reported,
            )

    if is_dynamic_camera:
        summary_rim, candidates = scan_dynamic_candidates(
            video_path,
            inference,
            analysis_config=config,
            sample_fps=decision_config.sample_fps,
            trigger_margin_x=decision_config.trigger_margin_x,
            trigger_margin_y=decision_config.trigger_margin_y,
            cluster_gap=decision_config.cluster_gap,
            max_cluster_span=decision_config.max_cluster_span,
            start_time=config.start_time,
            end_time=config.end_time,
            rotate180=config.rotate180,
            progress_cb=scan_progress,
            stats_out=scan_stats,
            logger=logger,
        )
        if summary_rim is None:
            raise HMError(
                ErrorCode.INVALID_ARGUMENT,
                "cannot locate the rim automatically in dynamic camera mode",
                hint=(
                    "动态机位全片未检测到篮筐；检查画面是否倒置（--rotate180），"
                    "或改用固定机位 + --rim-box 手动指定篮筐位置"
                ),
            )
        rim_box = summary_rim
    else:
        assert rim_box is not None
        candidates = scan_candidates(
            video_path,
            rim_box,
            inference,
            sample_fps=decision_config.sample_fps,
            trigger_margin_x=decision_config.trigger_margin_x,
            trigger_margin_y=decision_config.trigger_margin_y,
            crop_margin_x=decision_config.crop_margin_x,
            crop_margin_y=decision_config.crop_margin_y,
            cluster_gap=decision_config.cluster_gap,
            max_cluster_span=decision_config.max_cluster_span,
            start_time=config.start_time,
            end_time=config.end_time,
            rotate180=config.rotate180,
            progress_cb=scan_progress,
            stats_out=scan_stats,
            logger=logger,
        )
    total_candidates = len(candidates)
    truncated = total_candidates > decision_config.max_candidates
    if truncated:
        _log(
            logger,
            "warn",
            "candidate cap reached; extra candidates skipped",
            total=total_candidates,
            max=decision_config.max_candidates,
        )
        candidates = candidates[: decision_config.max_candidates]
    candidates = [
        replace(candidate, index=index)
        for index, candidate in enumerate(candidates, start=1)
    ]
    _log(
        logger,
        "info",
        "candidate scan finished",
        stage="cutting",
        frames=scan_stats.get("frames", 0),
        hits=scan_stats.get("hits", 0),
        candidates=total_candidates,
        kept=len(candidates),
        truncated=truncated,
    )
    _update_progress(progress_cb, 0.35)

    # Phase 2: cut centered candidate clips in parallel.
    clips_dir = out_dir / "decision_clips"
    if candidates:
        _log(
            logger,
            "info",
            "cutting candidate clips",
            stage="cutting",
            count=len(candidates),
            workers=decision_config.clip_workers,
        )
        def cut_progress(done: int, total: int) -> None:
            fraction = done / max(1, total)
            _update_progress(progress_cb, 0.35 + 0.15 * fraction)
            percent = int(round(fraction * 100))
            _log(
                logger,
                "info",
                f"cutting candidates {percent}%",
                stage="cutting",
                done=done,
                total=total,
                percent=percent,
            )

        clip_results = cut_review_clips(
            video_path,
            candidates,
            clips_dir,
            duration=duration,
            pre=decision_config.pre_seconds,
            post=decision_config.post_seconds,
            rotate180=config.rotate180,
            height=decision_config.clip_height,
            rim_box=rim_box,
            frame_width=meta.width,
            frame_height=meta.height,
            source_fps=meta.fps,
            is_dynamic_camera=is_dynamic_camera,
            workers=decision_config.clip_workers,
            logger=logger,
            progress_cb=cut_progress,
        )
        cut_failures = sum(1 for item in clip_results.values() if item.error)
        _log(
            logger,
            "info",
            "candidate clips ready",
            stage="evaluating",
            count=len(clip_results),
            failed=cut_failures,
        )
    else:
        clip_results = {}
    _update_progress(progress_cb, 0.5)

    # Phase 3: verify each candidate with Decision 2 (concurrency + cache).
    decisions: list[CandidateDecision] = []
    if candidates:
        _log(
            logger,
            "info",
            "evaluating candidates",
            stage="evaluating",
            model=decision_config.model,
            count=len(candidates),
            concurrency=decision_config.concurrency,
        )
        results_by_index: dict[int, CandidateDecision] = {}
        with ThreadPoolExecutor(
            max_workers=max(1, int(decision_config.concurrency))
        ) as pool:
            futures = {
                pool.submit(
                    _evaluate_candidate,
                    candidate,
                    clip_results[candidate.index],
                    client,
                    cache,
                    decision_config,
                ): candidate
                for candidate in candidates
            }
            completed = 0
            for future in as_completed(futures):
                candidate = futures[future]
                try:
                    decision = future.result()
                except Exception as exc:  # noqa: BLE001
                    decision = CandidateDecision(
                        candidate=candidate,
                        clip_result=clip_results[candidate.index],
                        status="error",
                        error=f"{type(exc).__name__}: {exc}",
                    )
                results_by_index[candidate.index] = decision
                completed += 1
                _update_progress(
                    progress_cb,
                    0.5 + 0.45 * (completed / max(1, len(candidates))),
                )
                _log(
                    logger,
                    "info",
                    "candidate evaluated",
                    stage="evaluating",
                    index=candidate.index,
                    timestamp=round(candidate.timestamp, 3),
                    probability=decision.probability,
                    outcome=decision.outcome,
                    status=decision.status,
                    cached=decision.cached,
                    error=decision.error,
                )
        decisions = [
            results_by_index[candidate.index] for candidate in candidates
        ]

    if client.fatal_error is not None:
        raise HMError(
            ErrorCode.MODEL_INFERENCE_FAILED,
            f"decision API aborted: {client.fatal_error.message}",
            hint=(
                "检查 GEMINI_API_KEY 是否有效、Google AI Studio 账单/额度是否可用；"
                "修复后重跑，已完成的结果会走缓存"
            ),
            cause=client.fatal_error,
        )
    _update_progress(progress_cb, 0.95)

    usage = _sum_usage(decisions)
    confirmed_count = sum(1 for item in decisions if item.status == "confirmed")
    review_count = sum(1 for item in decisions if item.status == "review")
    rejected_count = sum(1 for item in decisions if item.status == "rejected")
    error_count = sum(1 for item in decisions if item.status == "error")
    _log(
        logger,
        "info",
        "candidate evaluation finished",
        stage="exporting",
        confirmed=confirmed_count,
        review=review_count,
        rejected=rejected_count,
        errors=error_count,
        **usage,
    )

    # Phase 4: export confirmed events only (review candidates are diagnostic).
    selected = [item for item in decisions if item.status == "confirmed"]
    final_clips: dict[int, Path] = {}
    final_clip_errors: dict[int, str] = {}
    if selected and emit_clips:
        _log(
            logger,
            "info",
            "cutting confirmed clips",
            stage="exporting",
            count=len(selected),
            workers=decision_config.clip_workers,
        )

        def cut_confirmed(item: CandidateDecision) -> tuple[int, Optional[Path], Optional[str]]:
            candidate = item.candidate
            existing = item.clip_result.path
            if existing is not None and Path(existing).exists():
                return candidate.index, Path(existing), None
            output = clip_path_for(
                clips_dir,
                candidate.index,
                candidate.timestamp,
                decision_config.pre_seconds,
                decision_config.post_seconds,
                config.rotate180,
                height=decision_config.clip_height,
            )
            try:
                path = cut_clip(
                    video_path,
                    candidate.timestamp,
                    output,
                    duration=duration,
                    pre=decision_config.pre_seconds,
                    post=decision_config.post_seconds,
                    rotate180=config.rotate180,
                    height=decision_config.clip_height,
                )
                return candidate.index, path, None
            except HMError as exc:
                return candidate.index, None, exc.message
            except Exception as exc:  # noqa: BLE001
                return candidate.index, None, f"{type(exc).__name__}: {exc}"

        total_confirmed = len(selected)
        with ThreadPoolExecutor(
            max_workers=max(1, int(decision_config.clip_workers))
        ) as pool:
            futures = {
                pool.submit(cut_confirmed, item): item for item in selected
            }
            confirmed_done = 0
            for future in as_completed(futures):
                try:
                    candidate_index, path, error = future.result()
                except Exception as exc:  # noqa: BLE001
                    candidate_index = futures[future].candidate.index
                    path = None
                    error = f"{type(exc).__name__}: {exc}"
                confirmed_done += 1
                if path is not None:
                    final_clips[candidate_index] = path
                elif error is not None:
                    final_clip_errors[candidate_index] = error
                fraction = confirmed_done / max(1, total_confirmed)
                _update_progress(progress_cb, 0.95 + 0.03 * fraction)
                _log(
                    logger,
                    "info",
                    f"exporting confirmed clips {confirmed_done}/{total_confirmed}",
                    stage="exporting",
                    done=confirmed_done,
                    total=total_confirmed,
                    percent=int(round(fraction * 100)),
                )
        _log(
            logger,
            "info",
            "confirmed clips ready",
            stage="exporting",
            count=len(final_clips),
            failed=len(final_clip_errors),
        )
    events_out: list[dict] = []
    thumb_jobs: list[tuple[dict, Path]] = []
    for offset, item in enumerate(selected):
        index = config.starting_event_index + offset + 1
        candidate = item.candidate
        clip_result = item.clip_result
        clip_path = final_clips.get(candidate.index) if emit_clips else None
        if emit_clips and candidate.index in final_clip_errors:
            warnings.append(
                {
                    "code": WarningCode.CLIP_FAILED.value,
                    "message": (
                        f"clip failed for #{index}: "
                        f"{final_clip_errors[candidate.index]}"
                    ),
                    "index": index,
                }
            )
        clip_start = (
            clip_result.start
            if clip_result.start is not None
            else max(0.0, candidate.timestamp - decision_config.pre_seconds)
        )
        clip_end = (
            clip_result.end
            if clip_result.end is not None
            else min(duration, candidate.timestamp + decision_config.post_seconds)
        )
        if clip_path is not None:
            item.clip_result = replace(item.clip_result, path=clip_path)
        event_dict = {
            "index": index,
            "timestamp": candidate.timestamp,
            "start": clip_start,
            "end": clip_end,
            "confidence": item.probability,
            "status": "confirmed",
            "clip": str(clip_path) if clip_path is not None else None,
            "thumb": None,
            "evidence": {
                "probability": item.probability,
                "outcome": item.outcome,
                "outcomeProbabilities": item.outcome_probabilities,
                "isGoalConfidence": item.is_goal_confidence,
                "cached": item.cached,
                "candidateConfidence": candidate.confidence,
                "candidateDistance": candidate.distance,
            },
        }
        events_out.append(event_dict)
        if emit_thumbs:
            thumb_jobs.append(
                (event_dict, out_dir / "thumbs" / f"{index:03d}.jpg")
            )
        _log(
            logger,
            "info",
            f"event #{index} {event_dict['status']}",
            stage="exporting",
            timestamp=round(candidate.timestamp, 3),
            probability=item.probability,
            outcome=item.outcome,
        )
        if clip_path is not None:
            _log(
                logger,
                "info",
                "clip exported",
                stage="exporting",
                index=index,
                path=str(clip_path),
            )

    if thumb_jobs:
        total_thumbs = len(thumb_jobs)

        def make_thumb(event_dict: dict, output: Path) -> None:
            try:
                save_thumbnail(
                    video_path,
                    event_dict["timestamp"],
                    output,
                    rotate180=clip_config.rotate180,
                )
                event_dict["thumb"] = str(output)
            except Exception as exc:  # noqa: BLE001
                warnings.append(
                    {
                        "code": WarningCode.THUMBNAIL_FAILED.value,
                        "message": f"thumbnail failed for #{event_dict['index']}: {exc}",
                        "index": event_dict["index"],
                    }
                )

        with ThreadPoolExecutor(max_workers=min(4, total_thumbs)) as pool:
            futures = {
                pool.submit(make_thumb, event_dict, output): event_dict
                for event_dict, output in thumb_jobs
            }
            thumbs_done = 0
            for future in as_completed(futures):
                event_dict = futures[future]
                try:
                    future.result()
                except Exception:  # noqa: BLE001
                    pass
                thumbs_done += 1
                if event_dict.get("thumb"):
                    _log(
                        logger,
                        "info",
                        "thumbnail exported",
                        stage="exporting",
                        index=event_dict["index"],
                        path=event_dict["thumb"],
                    )
                fraction = thumbs_done / max(1, total_thumbs)
                _update_progress(progress_cb, 0.98 + 0.015 * fraction)
                _log(
                    logger,
                    "info",
                    f"exporting thumbnails {thumbs_done}/{total_thumbs}",
                    stage="exporting",
                    done=thumbs_done,
                    total=total_thumbs,
                    percent=int(round(fraction * 100)),
                )

    _update_progress(progress_cb, 1.0)
    elapsed = time.perf_counter() - start_clock
    effective_provider = provider or getattr(inference, "provider", "unknown")
    video_info = {
        "path": str(video_path),
        "duration": meta.duration,
        "fps": meta.fps,
        "width": meta.width,
        "height": meta.height,
        "rotate180": config.rotate180,
    }
    config_info = {
        "cameraMode": config.camera_mode,
        "sensitivity": config.sensitivity,
        "frameSkip": config.frame_skip,
        "startTime": config.start_time,
        "endTime": config.end_time,
        "rimBox": asdict(rim_box),
        "rimBoxSource": rim_source,
        "decisionModel": decision_config.model,
    }
    model_info = {
        "name": model_name,
        "sha256": model_sha256,
        "decisionModel": decision_config.model,
    }
    summary = {
        "goals": len(events_out),
        "confirmed": confirmed_count,
        "ambiguous": 0,
        "candidates": len(candidates),
        "rejected": rejected_count,
        "errors": error_count,
        "elapsedSec": round(elapsed, 3),
        "provider": effective_provider,
        "log": str(logger.log_path) if logger is not None else "",
    }
    decision_info = {
        "model": decision_config.model,
        "resolution": decision_config.resolution,
        "promptVersion": PROMPT_VERSION,
        "thresholds": {
            "confirm": decision_config.confirm_threshold,
            "review": decision_config.review_threshold,
        },
        "scan": {
            "sampleFps": decision_config.sample_fps,
            "triggerMarginX": decision_config.trigger_margin_x,
            "triggerMarginY": decision_config.trigger_margin_y,
            "cropMarginX": decision_config.crop_margin_x,
            "cropMarginY": decision_config.crop_margin_y,
            "clusterGap": decision_config.cluster_gap,
            "frames": scan_stats.get("frames", 0),
            "hits": scan_stats.get("hits", 0),
            "candidates": total_candidates,
            "kept": len(candidates),
            "truncated": truncated,
        },
        "clip": {
            "pre": decision_config.pre_seconds,
            "post": decision_config.post_seconds,
            "height": decision_config.clip_height,
            "crf": 26,
            "audio": "aac 64k mono",
            "reviewMode": (
                "roi_2x"
                if (
                    any(
                        should_use_rim_roi(
                            item.candidate.rim_box or rim_box,
                            meta.width,
                            meta.height,
                        )
                        for item in decisions
                    )
                    if decisions
                    else should_use_rim_roi(rim_box, meta.width, meta.height)
                )
                else "full_1.5x"
            ),
        },
        "usage": usage,
        "candidates": [item.to_dict() for item in decisions],
    }
    result = build_result(
        video=video_info,
        config=config_info,
        model=model_info,
        summary=summary,
        events=events_out,
        warnings=warnings,
    )
    result["decision"] = decision_info
    _log(
        logger,
        "info",
        "decision pipeline finished",
        stage="completed",
        goals=len(events_out),
        confirmed=confirmed_count,
        ambiguous=0,
        errors=error_count,
        elapsed_sec=round(elapsed, 3),
    )
    return result
