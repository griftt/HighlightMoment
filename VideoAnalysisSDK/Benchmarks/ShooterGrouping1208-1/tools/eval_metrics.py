#!/usr/bin/env python3
"""计算每种策略相对 manual.json 的个人分组指标（与页面口径一致）。"""
import itertools
import json
import os
from collections import Counter, defaultdict


def load(base):
    manual = json.load(open(os.path.join(base, "manual.json"), encoding="utf-8"))
    manifest = json.load(open(os.path.join(base, "manifest.json"), encoding="utf-8"))
    clip_ids = {c["clipId"] for c in manifest}
    assign = {a["clipId"]: a["playerId"] for a in manual["assignments"] if a["clipId"] in clip_ids}
    return assign, {c["clipId"]: c["clipNumber"] for c in manifest}


def _c2(x):
    return x * (x - 1) / 2


def partition_metrics(result_path, assign):
    r = json.load(open(result_path, encoding="utf-8"))
    smap = {it["clipId"]: (it.get("groupId") or "__unassigned__") for it in r["items"]}
    ids = [i for i in assign if i in smap]
    n = len(ids)
    if not n:
        return None
    tp = fp = fn = 0
    for a, b in itertools.combinations(ids, 2):
        same_m = assign[a] == assign[b]
        same_s = smap[a] == smap[b]
        if same_m and same_s:
            tp += 1
        elif not same_m and same_s:
            fp += 1
        elif same_m and not same_s:
            fn += 1
    precision = tp / (tp + fp) if tp + fp else 0
    recall = tp / (tp + fn) if tp + fn else 0
    f1 = 2 * precision * recall / (precision + recall) if precision + recall else 0

    cont = Counter((assign[i], smap[i]) for i in ids)
    ca = Counter(assign[i] for i in ids)
    cb = Counter(smap[i] for i in ids)
    sum_ij = sum(_c2(v) for v in cont.values())
    sum_a = sum(_c2(v) for v in ca.values())
    sum_b = sum(_c2(v) for v in cb.values())
    total = _c2(n)
    expected = sum_a * sum_b / total if total else 0
    max_index = (sum_a + sum_b) / 2
    ari = (sum_ij - expected) / (max_index - expected) if max_index - expected else 1.0

    group_to_manual = {}
    for g in set(smap[i] for i in ids):
        group_to_manual[g] = Counter(assign[i] for i in ids if smap[i] == g).most_common(1)[0][0]
    accuracy = sum(1 for i in ids if group_to_manual[smap[i]] == assign[i]) / n

    manual_to_groups = defaultdict(set)
    for i in ids:
        manual_to_groups[assign[i]].add(smap[i])
    split = sum(1 for v in manual_to_groups.values() if len(v) > 1)
    strat_groups = defaultdict(set)
    for i in ids:
        strat_groups[smap[i]].add(assign[i])
    merged = sum(1 for g, v in strat_groups.items() if g != "__unassigned__" and len(v) > 1)
    unassigned = sum(1 for i in ids if smap[i] == "__unassigned__")
    review = sum(1 for it in r["items"] if it.get("needsReview") and it["clipId"] in ids)
    return {
        "groupCount": r["groupCount"],
        "f1": round(f1, 4),
        "precision": round(precision, 4),
        "recall": round(recall, 4),
        "accuracy": round(accuracy, 4),
        "ari": round(ari, 4),
        "splitPlayers": split,
        "mergedGroups": merged,
        "unassigned": unassigned,
        "review": review,
        "elapsedSeconds": round(r["elapsedSeconds"], 1),
    }


PERSON_STRATEGIES = ["standard", "mask_debackground", "clip_mask_tracking", "full_game_tracking"]


def evaluate(base):
    assign, _ = load(base)
    out = {}
    for key in PERSON_STRATEGIES:
        path = os.path.join(base, "results", f"{key}.json")
        if os.path.exists(path):
            m = partition_metrics(path, assign)
            if m:
                out[key] = m
    return out


def team_summary(base):
    """队服模式只分两队，单独汇总（组数、每队条数与队员分布）。"""
    path = os.path.join(base, "results", "team_uniform.json")
    if not os.path.exists(path):
        return None
    manual = json.load(open(os.path.join(base, "manual.json"), encoding="utf-8"))
    names = {a["clipId"]: a["playerName"] for a in manual["assignments"]}
    manifest = json.load(open(os.path.join(base, "manifest.json"), encoding="utf-8"))
    num = {c["clipId"]: c["clipNumber"] for c in manifest}
    r = json.load(open(path, encoding="utf-8"))
    groups = defaultdict(list)
    player_teams = defaultdict(Counter)
    for it in r["items"]:
        g = it.get("groupId") or "未分配"
        groups[g].append(num[it["clipId"]])
        if g != "未分配":
            player_teams[names[it["clipId"]]][g] += 1
    return {
        "groupCount": r["groupCount"],
        "elapsedSeconds": round(r["elapsedSeconds"], 1),
        "teams": {g: {"clipCount": len(v), "clips": sorted(v)} for g, v in groups.items()},
        "playerTeams": {p: dict(c) for p, c in player_teams.items()},
        "crossTeamPlayers": sorted([p for p, c in player_teams.items() if len(c) > 1]),
    }

