#!/usr/bin/env python3
"""计算每种策略相对 manual.json 的个人分组指标（严格口径）。

修复点：
1. 排除「出画面」等非真实球员特殊标签参与个人聚类配对计分（避免把无法识别的切片当成同一真实球员）。
2. 严禁把所有 unassigned 合并进同一个假组：每条未分配切片作为独立失败项，不形成虚假 TP、不计入命中，并单独汇报 coverage。
3. 新增 B-Cubed F1、V-Measure（同质性/完整性调和平均）与 Hungarian 1-to-1 匹配准确率，消除单向 Purity 单球组 100% 虚高与 Pairwise F1 被高产球员 O(n^2) 垄断的失真。
"""
import itertools
import json
import math
import os
from collections import Counter, defaultdict

EXCLUDED_PLAYER_NAMES = {"出画面", "offscreen", "unknown", "无法辨认"}


def load(base, exclude_non_players=True):
    manual = json.load(open(os.path.join(base, "manual.json"), encoding="utf-8"))
    manifest = json.load(open(os.path.join(base, "manifest.json"), encoding="utf-8"))
    clip_ids = {c["clipId"] for c in manifest}
    player_names = {p["id"]: p.get("name", "") for p in manual.get("players", [])}

    assign = {}
    excluded_count = 0
    for a in manual["assignments"]:
        cid = a["clipId"]
        if cid not in clip_ids:
            continue
        pname = (a.get("playerName") or player_names.get(a["playerId"]) or "").strip()
        if exclude_non_players and pname.lower() in {x.lower() for x in EXCLUDED_PLAYER_NAMES}:
            excluded_count += 1
            continue
        assign[cid] = a["playerId"]
    return assign, {c["clipId"]: c["clipNumber"] for c in manifest}


def _c2(x):
    return x * (x - 1) / 2


def _result_meta(result):
    """兼容 group-bench 顶层字段与 20261223-50 runner 的 summary 嵌套字段。"""
    summary = result.get("summary") or {}
    group_count = result.get("groupCount", summary.get("groupCount"))
    elapsed_seconds = result.get("elapsedSeconds", summary.get("elapsedSeconds", 0.0))
    if group_count is None:
        group_count = len({it.get("groupId") for it in result.get("items", []) if it.get("groupId") is not None})
    return group_count, elapsed_seconds


def _entropy(counts, n):
    if n <= 0:
        return 0.0
    h = 0.0
    for c in counts.values():
        if c > 0:
            p = c / n
            h -= p * math.log(p)
    return h


def _hungarian_max_weight(matrix):
    """纯 Python Kuhn-Munkres 算法求矩形非负矩阵最大权 1-to-1 匹配总权。"""
    if not matrix or not matrix[0]:
        return 0
    rows = len(matrix)
    cols = len(matrix[0])
    transposed = False
    if rows > cols:
        matrix = [[matrix[r][c] for r in range(rows)] for c in range(cols)]
        rows, cols = cols, rows
        transposed = True
    max_val = max(max(row) for row in matrix)
    cost = [[max_val - v for v in row] for row in matrix]

    u = [0] * (rows + 1)
    v = [0] * (cols + 1)
    p = [0] * (cols + 1)
    way = [0] * (cols + 1)
    for i in range(1, rows + 1):
        p[0] = i
        j0 = 0
        minv = [float("inf")] * (cols + 1)
        used = [False] * (cols + 1)
        while True:
            used[j0] = True
            i0 = p[j0]
            delta = float("inf")
            j1 = 0
            for j in range(1, cols + 1):
                if not used[j]:
                    cur = cost[i0 - 1][j - 1] - u[i0] - v[j]
                    if cur < minv[j]:
                        minv[j] = cur
                        way[j] = j0
                    if minv[j] < delta:
                        delta = minv[j]
                        j1 = j
            for j in range(cols + 1):
                if used[j]:
                    u[p[j]] += delta
                    v[j] -= delta
                else:
                    minv[j] -= delta
            j0 = j1
            if p[j0] == 0:
                break
        while True:
            j1 = way[j0]
            p[j0] = p[j1]
            j0 = j1
            if j0 == 0:
                break

    total = 0
    for j in range(1, cols + 1):
        if p[j] > 0:
            total += matrix[p[j] - 1][j - 1]
    return total


def partition_metrics(result_path, assign):
    r = json.load(open(result_path, encoding="utf-8"))
    group_count, elapsed_seconds = _result_meta(r)
    raw_map = {it["clipId"]: it.get("groupId") for it in r["items"]}
    ids = [i for i in assign if i in raw_map]
    n = len(ids)
    if not n:
        return None

    # 每条 unassigned 分配唯一独立伪组，杜绝未分配切片互相配对刷出虚假 TP
    smap = {
        i: (raw_map[i] if raw_map[i] is not None else f"__unassigned_{i}__")
        for i in ids
    }
    assigned_ids = [i for i in ids if raw_map[i] is not None]
    unassigned = n - len(assigned_ids)
    coverage = len(assigned_ids) / n

    # 1. Pairwise Precision / Recall / F1（未分配项与其他项永远 same_s=False，仅贡献漏召回 FN）
    tp = fp = fn = 0
    for a, b in itertools.combinations(ids, 2):
        same_m = assign[a] == assign[b]
        same_s = (raw_map[a] is not None) and (raw_map[a] == raw_map[b])
        if same_m and same_s:
            tp += 1
        elif not same_m and same_s:
            fp += 1
        elif same_m and not same_s:
            fn += 1
    precision = tp / (tp + fp) if tp + fp else 0.0
    recall = tp / (tp + fn) if tp + fn else 0.0
    f1 = 2 * precision * recall / (precision + recall) if precision + recall else 0.0

    # 2. ARI（使用独立伪组 smap）
    cont = Counter((assign[i], smap[i]) for i in ids)
    ca = Counter(assign[i] for i in ids)
    cb = Counter(smap[i] for i in ids)
    sum_ij = sum(_c2(v) for v in cont.values())
    sum_a = sum(_c2(v) for v in ca.values())
    sum_b = sum(_c2(v) for v in cb.values())
    total = _c2(n)
    expected = sum_a * sum_b / total if total else 0.0
    max_index = (sum_a + sum_b) / 2
    ari = (sum_ij - expected) / (max_index - expected) if max_index - expected else 1.0

    # 3. B-Cubed Precision / Recall / F1（每条切片等权，彻底消除 O(n^2) 大户垄断；未分配项 P=R=0）
    bc_p_sum = 0.0
    bc_r_sum = 0.0
    for i in ids:
        if raw_map[i] is None:
            continue
        c_i = assign[i]
        g_i = smap[i]
        inter = cont[(c_i, g_i)]
        bc_p_sum += inter / cb[g_i]
        bc_r_sum += inter / ca[c_i]
    bc_p = bc_p_sum / n
    bc_r = bc_r_sum / n
    bc_f1 = 2 * bc_p * bc_r / (bc_p + bc_r) if (bc_p + bc_r) > 0 else 0.0

    # 4. V-Measure（Homogeneity & Completeness 调和平均，平衡纯度与完整性）
    h_c = _entropy(ca, n)
    h_k = _entropy(cb, n)
    h_c_given_k = 0.0
    for k, k_cnt in cb.items():
        sub = {c: cont[(c, k)] for c in ca if cont[(c, k)] > 0}
        h_c_given_k += (k_cnt / n) * _entropy(sub, k_cnt)
    h_k_given_c = 0.0
    for c, c_cnt in ca.items():
        sub = {k: cont[(c, k)] for k in cb if cont[(c, k)] > 0}
        h_k_given_c += (c_cnt / n) * _entropy(sub, c_cnt)
    homogeneity = 1.0 - (h_c_given_k / h_c) if h_c > 1e-12 else 1.0
    completeness = 1.0 - (h_k_given_c / h_k) if h_k > 1e-12 else 1.0
    # 全部未分配时人为归零（避免 homogeneity=1.0 造成假分）
    if len(assigned_ids) == 0:
        homogeneity = completeness = v_measure = 0.0
    else:
        v_measure = (
            2 * homogeneity * completeness / (homogeneity + completeness)
            if (homogeneity + completeness) > 0
            else 0.0
        )

    # 5. Purity（保留原 accuracy 字段兼容，但未分配项严格计 0 命中）
    assigned_groups = sorted(set(raw_map[i] for i in assigned_ids))
    group_to_manual = {}
    for g in assigned_groups:
        group_to_manual[g] = Counter(assign[i] for i in assigned_ids if raw_map[i] == g).most_common(1)[0][0]
    accuracy = sum(1 for i in assigned_ids if group_to_manual[raw_map[i]] == assign[i]) / n

    # 6. Hungarian 1-to-1 最优匹配准确率（杜绝单球拆碎刷 100% Purity）
    true_labels = sorted(ca.keys())
    if assigned_groups and true_labels:
        mat = [
            [cont[(c, g)] for g in assigned_groups]
            for c in true_labels
        ]
        hungarian_acc = _hungarian_max_weight(mat) / n
    else:
        hungarian_acc = 0.0

    manual_to_groups = defaultdict(set)
    for i in ids:
        manual_to_groups[assign[i]].add(smap[i])
    split = sum(1 for v in manual_to_groups.values() if len(v) > 1)
    strat_groups = defaultdict(set)
    for i in assigned_ids:
        strat_groups[raw_map[i]].add(assign[i])
    merged = sum(1 for v in strat_groups.values() if len(v) > 1)
    review = sum(1 for it in r["items"] if it.get("needsReview") and it["clipId"] in ids)
    return {
        "evaluatedClips": n,
        "groupCount": group_count,
        "detectorModelId": r.get("detectorModelId"),
        "bCubedF1": round(bc_f1, 4),
        "bCubedPrecision": round(bc_p, 4),
        "bCubedRecall": round(bc_r, 4),
        "vMeasure": round(v_measure, 4),
        "homogeneity": round(homogeneity, 4),
        "completeness": round(completeness, 4),
        "hungarianAccuracy": round(hungarian_acc, 4),
        "f1": round(f1, 4),
        "precision": round(precision, 4),
        "recall": round(recall, 4),
        "accuracy": round(accuracy, 4),
        "ari": round(ari, 4),
        "coverage": round(coverage, 4),
        "splitPlayers": split,
        "mergedGroups": merged,
        "unassigned": unassigned,
        "review": review,
        "elapsedSeconds": round(elapsed_seconds, 1),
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
    group_count, elapsed_seconds = _result_meta(r)
    groups = defaultdict(list)
    player_teams = defaultdict(Counter)
    for it in r["items"]:
        g = it.get("groupId") or "未分配"
        groups[g].append(num[it["clipId"]])
        if g != "未分配":
            pname = (names.get(it["clipId"]) or "").strip()
            if pname.lower() not in {x.lower() for x in EXCLUDED_PLAYER_NAMES}:
                player_teams[pname][g] += 1
    return {
        "groupCount": group_count,
        "elapsedSeconds": round(elapsed_seconds, 1),
        "teams": {g: {"clipCount": len(v), "clips": sorted(v)} for g, v in groups.items()},
        "playerTeams": {p: dict(c) for p, c in player_teams.items()},
        "crossTeamPlayers": sorted([p for p, c in player_teams.items() if len(c) > 1]),
    }


def _cli():
    import argparse

    parser = argparse.ArgumentParser(description="计算单个结果 JSON 或整个数据集 results/ 的指标")
    parser.add_argument(
        "--base",
        default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        help="数据集目录（含 manual.json / manifest.json）",
    )
    parser.add_argument("--result", help="单份结果 JSON；省略时评估 <base>/results/ 下的全部策略")
    args = parser.parse_args()
    base = os.path.abspath(args.base)
    if args.result:
        assign, _ = load(base)
        print(json.dumps(partition_metrics(args.result, assign), ensure_ascii=False, indent=2))
    else:
        print(json.dumps(evaluate(base), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    _cli()
