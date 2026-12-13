#!/usr/bin/env python3
"""Compare BallTrackerBench results against clip-level audit labels.

The audit file (goal-audit-labels.json) stores one entry per exported clip.
The clip filename contains the source-video timestamp, e.g. clip_6_391s.mp4.

Usage:
  python3 Bench/compare_clip_labels.py \
    --labels ~/Downloads/goal-audit-labels.json \
    --session 1208_1 \
    --result legacy=/tmp/0211_legacy.json \
    --result ocSort=/tmp/0211_ocSort.json \
    [--tolerance 1.5]
"""

import argparse
import json
import re


TIMESTAMP_RE = re.compile(r"_(\d+(?:\.\d+)?)s\.mp4$")


def load_labels(path, session):
    with open(path) as f:
        data = json.load(f)
    labels = []
    for entry in data.get("labels", []):
        if entry.get("session") != session:
            continue
        match = TIMESTAMP_RE.search(entry.get("key", ""))
        if not match:
            continue
        labels.append({
            "t": float(match.group(1)),
            "judge": "yes" if entry.get("label") == "true" else "no",
            "raw": entry,
        })
    return sorted(labels, key=lambda x: x["t"])


def load_events(path):
    with open(path) as f:
        data = json.load(f)
    return sorted(data.get("events", []), key=lambda e: e["t"]), data


def match(labels, events, tolerance):
    used = [False] * len(events)
    matched = {}
    for label in labels:
        best_index = None
        best_delta = tolerance + 1e-9
        for index, event in enumerate(events):
            if used[index]:
                continue
            delta = abs(event["t"] - label["t"])
            if delta <= best_delta:
                best_delta = delta
                best_index = index
        if best_index is not None:
            used[best_index] = True
            matched[id(label)] = (events[best_index], best_delta)
    extras = [event for index, event in enumerate(events) if not used[index]]
    return matched, extras


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--labels", required=True)
    parser.add_argument("--session", required=True)
    parser.add_argument("--result", action="append", default=[])
    parser.add_argument("--tolerance", type=float, default=1.5)
    args = parser.parse_args()

    labels = load_labels(args.labels, args.session)
    true_labels = [label for label in labels if label["judge"] == "yes"]
    false_labels = [label for label in labels if label["judge"] == "no"]
    print(f"session={args.session} clips={len(labels)} true={len(true_labels)} false={len(false_labels)}")

    rows = []
    for item in args.result:
        name, path = item.split("=", 1)
        events, data = load_events(path)
        matched, extras = match(labels, events, args.tolerance)
        true_matched = sum(1 for label in true_labels if id(label) in matched)
        false_matched = sum(1 for label in false_labels if id(label) in matched)
        missing_true = [label["t"] for label in true_labels if id(label) not in matched]
        retained_false = [label["t"] for label in false_labels if id(label) in matched]
        deltas = [delta for _, delta in matched.values()]
        mean_delta = sum(deltas) / len(deltas) if deltas else 0.0

        print(f"\n=== {name} ===")
        print(f"tracker={data.get('tracker')} events={len(events)} "
              f"elapsed={data.get('elapsedSeconds', 0):.0f}s fps={data.get('averageFPS', 0):.1f}")
        print(f"true  matched: {true_matched}/{len(true_labels)}")
        print(f"false retained: {false_matched}/{len(false_labels)}")
        print(f"unlabeled extras: {len(extras)}")
        print(f"mean delta: {mean_delta:.2f}s")
        if missing_true:
            print("missing true:", ", ".join(f"{t:.2f}" for t in missing_true))
        if retained_false:
            print("retained false:", ", ".join(f"{t:.2f}" for t in retained_false))

        rows.append((name, true_matched, len(true_labels), false_matched,
                     len(false_labels), len(events), len(extras), mean_delta))

    if len(rows) > 1:
        print("\n=== summary ===")
        header = f"{'tracker':<12} {'true':<10} {'false':<10} {'emitted':<8} {'extras':<7} {'delta':<6}"
        print(header)
        print("-" * len(header))
        for row in rows:
            name, tm, tt, fm, ft, emitted, extras, delta = row
            print(f"{name:<12} {f'{tm}/{tt}':<10} {f'{fm}/{ft}':<10} "
                  f"{emitted:<8} {extras:<7} {delta:<6.2f}")


if __name__ == "__main__":
    main()
