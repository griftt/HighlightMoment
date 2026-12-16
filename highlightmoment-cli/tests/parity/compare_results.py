#!/usr/bin/env python3
import argparse
import json
from pathlib import Path


def load_events(path: Path) -> list[float]:
    data = json.loads(path.read_text(encoding="utf-8"))
    events = data.get("events", data if isinstance(data, list) else [])
    out = []
    for item in events:
        if isinstance(item, dict):
            ts = item.get("timestamp")
            if ts is not None:
                out.append(float(ts))
    return sorted(out)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--swift", required=True, help="Swift 结果 JSON")
    parser.add_argument("--python", required=True, help="Python 结果 JSON")
    parser.add_argument("--tolerance", type=float, default=1.0)
    args = parser.parse_args()
    swift_ts = load_events(Path(args.swift))
    py_ts = load_events(Path(args.python))
    matched = 0
    used = set()
    for ts in swift_ts:
        for i, other in enumerate(py_ts):
            if i in used:
                continue
            if abs(ts - other) <= args.tolerance:
                used.add(i)
                matched += 1
                break
    print(json.dumps({
        "swiftEvents": len(swift_ts),
        "pythonEvents": len(py_ts),
        "matched": matched,
        "unmatchedSwift": len(swift_ts) - matched,
        "unmatchedPython": len(py_ts) - matched,
    }, ensure_ascii=False, indent=2))
    return 0 if len(swift_ts) == len(py_ts) and matched == len(swift_ts) else 1


if __name__ == "__main__":
    raise SystemExit(main())
