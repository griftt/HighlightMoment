from __future__ import annotations


def build_result(
    video: dict,
    config: dict,
    model: dict,
    summary: dict,
    events: list[dict],
    warnings: list[dict],
) -> dict:
    return {
        "schemaVersion": 1,
        "video": video,
        "config": config,
        "model": model,
        "summary": summary,
        "events": events,
        "warnings": warnings,
    }
