#!/usr/bin/env python3
"""Pairwise event-set comparison between two BallTrackerBench runs.

Usage:
  python3 Bench/compare_events.py --a legacy=/tmp/a.json --b ocSort=/tmp/b.json [--tolerance 1.5]
"""

import argparse
import json


def load(path):
    with open(path) as f:
        data = json.load(f)
    return sorted(data.get("events", []), key=lambda e: e["t"]), data


def match(left, right, tolerance):
    used = [False] * len(right)
    common = []
    for event in left:
        best_index = None
        best_delta = tolerance + 1e-9
        for index, candidate in enumerate(right):
            if used[index]:
                continue
            delta = abs(candidate["t"] - event["t"])
            if delta <= best_delta:
                best_delta = delta
                best_index = index
        if best_index is not None:
            used[best_index] = True
            common.append((event, right[best_index], best_delta))
    only_left = [e for e in left if not any(c[0] is e for c in common)]
    only_right = [e for index, e in enumerate(right) if not used[index]]
    return common, only_left, only_right


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--a", required=True, help="name=path")
    parser.add_argument("--b", required=True, help="name=path")
    parser.add_argument("--tolerance", type=float, default=1.5)
    args = parser.parse_args()

    name_a, path_a = args.a.split("=", 1)
    name_b, path_b = args.b.split("=", 1)
    events_a, data_a = load(path_a)
    events_b, data_b = load(path_b)

    common, only_a, only_b = match(events_a, events_b, args.tolerance)

    print(f"A={name_a} events={len(events_a)}")
    print(f"B={name_b} events={len(events_b)}")
    print(f"common within {args.tolerance}s: {len(common)}")
    print(f"only A: {len(only_a)}")
    print(f"only B: {len(only_b)}")

    if only_a:
        print("\nonly A timestamps:", ", ".join(f"{e['t']:.2f}" for e in only_a[:80]))
    if only_b:
        print("\nonly B timestamps:", ", ".join(f"{e['t']:.2f}" for e in only_b[:80]))

    verdict_a = {}
    verdict_b = {}
    for event in events_a:
        verdict_a[event.get("verdict", "?")] = verdict_a.get(event.get("verdict", "?"), 0) + 1
    for event in events_b:
        verdict_b[event.get("verdict", "?")] = verdict_b.get(event.get("verdict", "?"), 0) + 1
    print(f"\nverdicts A: {verdict_a}")
    print(f"verdicts B: {verdict_b}")


if __name__ == "__main__":
    main()
