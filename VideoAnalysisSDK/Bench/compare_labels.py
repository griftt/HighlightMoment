#!/usr/bin/env python3
"""Compare BallTrackerBench results against human review labels.

Usage:
  python3 Bench/compare_labels.py \
    --labels ~/Downloads/label-0207-sample-judgement.json \
    --result legacy=/tmp/0207_legacy.json \
    --result byteTrack=/tmp/0207_byteTrack.json \
    --result ocSort=/tmp/0207_ocSort.json \
    [--tolerance 1.5]

Matching is one-to-one but globally nearest-first: all (label, event) pairs
inside the tolerance are sorted by |delta| and assigned greedily.  Compared
with iterating labels in time order, this stops a duplicated label from
stealing the event that belongs to its twin.

Human labels are not exact event timestamps; the same goal may be labelled
twice (e.g. 380.55 and 381.85) or shifted by a few seconds.  `--report-tolerances`
prints recall/false-retention at several tolerances, and the `unique` rows
merge labels closer than `--cluster-gap` seconds so one goal counts once.
"""

import argparse
import json


def load_events(path):
    with open(path) as f:
        data = json.load(f)
    return sorted(data.get("events", []), key=lambda e: e["t"]), data


def global_match(labels, events, tolerance):
    """One-to-one assignment, globally nearest pairs first."""
    pairs = []
    for label_index, label in enumerate(labels):
        for event_index, event in enumerate(events):
            delta = abs(event["t"] - label["t"])
            if delta <= tolerance:
                pairs.append((delta, label_index, event_index))
    pairs.sort()

    matched = {}
    used_events = set()
    for delta, label_index, event_index in pairs:
        if label_index in matched or event_index in used_events:
            continue
        matched[label_index] = (events[event_index], delta)
        used_events.add(event_index)

    extras = [event for index, event in enumerate(events) if index not in used_events]
    return matched, extras


def cluster_times(times, gap):
    groups = []
    for time in sorted(times):
        if groups and time - groups[-1][-1] <= gap:
            groups[-1].append(time)
        else:
            groups.append([time])
    return [sum(group) / len(group) for group in groups]


def coverage(centers, events, tolerance):
    """How many cluster centers have any event within tolerance (reuse allowed)."""
    hit = 0
    for center in centers:
        if any(abs(event["t"] - center) <= tolerance for event in events):
            hit += 1
    return hit


def summarize(name, labels, events, tolerance, cluster_gap):
    matched, extras = global_match(labels, events, tolerance)

    true_labels = [label for label in labels if label.get("judge") == "yes"]
    false_labels = [label for label in labels if label.get("judge") == "no"]

    true_hit = 0
    missing_true = []
    false_hit = 0
    retained_false = []
    for index, label in enumerate(labels):
        is_true = label.get("judge") == "yes"
        if index in matched:
            if is_true:
                true_hit += 1
            else:
                false_hit += 1
        else:
            if is_true:
                missing_true.append(label["t"])
            else:
                retained_false.append(label["t"])

    unique_true = cluster_times([l["t"] for l in true_labels], cluster_gap)
    unique_false = cluster_times([l["t"] for l in false_labels], cluster_gap)
    unique_true_hit = coverage(unique_true, events, tolerance)
    unique_false_hit = coverage(unique_false, events, tolerance)

    deltas = [delta for _, delta in matched.values()]
    mean_delta = sum(deltas) / len(deltas) if deltas else 0.0

    print(f"\n=== {name} ===")
    print(f"labeled true goals : {true_hit}/{len(true_labels)} matched")
    print(f"labeled false goals: {false_hit}/{len(false_labels)} still emitted")
    print(f"unique true goals  : {unique_true_hit}/{len(unique_true)} covered "
          f"(labels merged within {cluster_gap:g}s)")
    print(f"unique false goals : {unique_false_hit}/{len(unique_false)} still emitted")
    print(f"emitted events     : {len(events)} (unlabeled extras: {len(extras)})")
    print(f"mean match delta   : {mean_delta:.2f}s")
    if missing_true:
        print("missing true       :", ", ".join(f"{t:.2f}" for t in missing_true))
    if retained_false:
        print("retained false     :", ", ".join(f"{t:.2f}" for t in retained_false))
    if extras:
        print("unlabeled extras   :", ", ".join(f"{e['t']:.2f}" for e in extras[:30]))
        if len(extras) > 30:
            print(f"                     ... and {len(extras) - 30} more")

    return {
        "tracker": name,
        "true_matched": true_hit,
        "true_total": len(true_labels),
        "false_matched": false_hit,
        "false_total": len(false_labels),
        "unique_true_matched": unique_true_hit,
        "unique_true_total": len(unique_true),
        "emitted": len(events),
        "extras": len(extras),
        "mean_delta": mean_delta,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--labels", required=True)
    parser.add_argument("--result", action="append", default=[],
                        help="name=path, repeat per tracker")
    parser.add_argument("--tolerance", type=float, default=1.5)
    parser.add_argument("--cluster-gap", type=float, default=2.0)
    parser.add_argument("--report-tolerances", default="",
                        help="comma separated, e.g. 1.5,2.5,4.0")
    args = parser.parse_args()

    with open(args.labels) as f:
        labels = json.load(f)

    tolerances = [args.tolerance]
    if args.report_tolerances:
        tolerances = [float(x) for x in args.report_tolerances.split(",")]

    groups = {}
    for item in args.result:
        name, path = item.split("=", 1)
        events, data = load_events(path)
        print(
            f"\n[{name}] tracker={data.get('tracker')} "
            f"events={len(events)} "
            f"elapsed={data.get('elapsedSeconds', 0):.0f}s "
            f"fps={data.get('averageFPS', 0):.1f}"
        )
        for tolerance in tolerances:
            if len(tolerances) > 1:
                print(f"\n--- tolerance {tolerance:g}s ---")
            groups[(name, tolerance)] = summarize(
                name, labels, events, tolerance, args.cluster_gap
            )

    if len(groups) > 1:
        print("\n=== summary ===")
        header = (f"{'tracker':<12} {'tol':<5} {'true':<10} {'unique':<10} "
                  f"{'false':<10} {'emitted':<8} {'extras':<7} {'delta':<6}")
        print(header)
        print("-" * len(header))
        for (name, tolerance), row in sorted(groups.items()):
            print(
                f"{name:<12} {tolerance:<5g} "
                f"{row['true_matched']}/{row['true_total']:<8} "
                f"{row['unique_true_matched']}/{row['unique_true_total']:<8} "
                f"{row['false_matched']}/{row['false_total']:<8} "
                f"{row['emitted']:<8} {row['extras']:<7} {row['mean_delta']:<6.2f}"
            )


if __name__ == "__main__":
    main()
