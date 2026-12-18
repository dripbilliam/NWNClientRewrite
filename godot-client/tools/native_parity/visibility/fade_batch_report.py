"""Check and summarize one directory of paired fade_batch.gd reports.

    python -B fade_batch_report.py PATH [--pairs N] [--json]

Pair before-N.json with after-N.json by trial number, starting at 1. CPU
measures advance(), motion measures observe(), and rendered wall spans the
whole interval. Wall includes CPU work. Never sum those measurements.
"""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re


SIDES = ("before", "after")
STATS = ("mean", "p95", "p99")
COUNTS = ("session_reads", "steps", "batch_hits", "terminal_reads", "positions",
          "alpha_publications", "surface_publications", "multimodel_calls", "multimodel_writes")
WARMUP, SAMPLES = 48, 384


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def scenarios(rendered, version=1):
    # Identical order matters for the render and resource history of each run.
    rows = [("settled23", 23, 0, False, False, 0)]
    if not rendered:
        rows.append(("fall6", 6, 6, False, False, 0))
    rows.extend([("rise17", 17, 17, True, False, 0),
                 ("fall23", 23, 23, False, False, 0),
                 ("fall23-split", 23, 23, False, True, 0)])
    if not rendered:
        rows.extend([("rise38", 38, 38, True, False, 0),
                     ("fall23-move6", 23, 23, False, False, 6)])
    if version >= 2:
        if rendered:
            rows.append(("fall23-move6", 23, 23, False, False, 6))
        rows.append(("rise16-fx4", 16, 16, True, False, 0))
    if version >= 3:
        rows.extend([("tint19", 19, 19, True, False, 0), ("tint19-split", 19, 19, True, True, 0)])
    if version >= 4:
        rows.extend([("rise16-fx4-stream", 16, 16, True, True, 0), ("tint19-stream", 19, 19, True, True, 0)])
    return rows


def unique_keys(pairs):
    obj = {}
    for key, value in pairs:
        require(key not in obj, f"Duplicate JSON field {key}")
        obj[key] = value
    return obj


def read(path):
    report = json.loads(path.read_bytes(), object_pairs_hook=unique_keys)
    require(isinstance(report, dict) and report.get("success") is True and report.get("failures") == [],
            f"{path.name}: missing success or reported failures")
    rendered = report.get("rendered")
    require(type(rendered) is bool and report.get("warmup") == WARMUP and report.get("samples") == SAMPLES
            and report.get("clock_us") == 4000, f"{path.name}: unexpected mode or cadence")
    require(isinstance(report.get("driver"), str) and report["driver"] and isinstance(report.get("gpu"), str)
            and not (rendered and report["driver"].lower() == "headless"), f"{path.name}: invalid renderer")
    version = report.get("version", 1)
    require(version in (1, 2, 3, 4), "Unknown fade report version")
    rows = scenarios(rendered, version)
    keys = set(COUNTS)
    if version >= 2:
        keys.update(("effect_queries", "effect_members"))
    # Construction of count+1 objects, scope, optional split enrollments,
    # warm and measured advances, four work checks and viewport size.
    checks = sum(n + 2 + 4*n*split + WARMUP + SAMPLES + 4 + (version >= 2) + rendered
                 + n*name.startswith("tint") + 2*(version >= 3 and name.startswith("rise16-fx4")) + 2*name.endswith("-stream")
                 for name, n, _, _, split, _ in rows)
    require(report.get("checks") == checks and isinstance(report.get("cases"), list)
            and len(report["cases"]) == len(rows), f"{path.name}: expected {checks} checks and {len(rows)} scenarios")
    result = {}
    for case, (name, n, active, rising, split, moving) in zip(report["cases"], rows):
        where = f"{path.name}/{name}"
        require(isinstance(case, dict) and case.get("actors") == n and case.get("active") == active
                and case.get("rising") is rising and case.get("split") is split and case.get("moving") == moving,
                f"{where}: input or scenario order changed")
        counts = case.get("counts")
        require(isinstance(counts, dict) and set(counts) == keys
                and all(type(x) is int and x >= 0 for x in counts.values()), f"{where}: invalid work counters")
        expected = active * SAMPLES
        attached = name.startswith("rise16-fx4")
        if version >= 4:
            subscribed = name.endswith("-stream")
            require(case.get("subscribed") is subscribed and case.get("verified_stream") is subscribed,
                    f"{where}: highlight state or enrollment unverified")
        if version >= 3:
            require(case.get("tinted") is name.startswith("tint"), f"{where}: unexpected tint input")
            require(case.get("verified_attached") is attached, f"{where}: effect attachment unverified")
        if version >= 2:
            require(case.get("attached") is attached and counts["effect_members"] == (4 * expected if attached else 0)
                    and counts["effect_queries"] == (expected if attached else 0), f"{where}: changed effect membership")
        require(counts["steps"] == counts["alpha_publications"] == expected
                and (counts["batch_hits"] == expected or (attached and counts["batch_hits"] == 0))
                and counts["surface_publications"] == 4 * expected and counts["positions"] == moving * SAMPLES
                and counts["terminal_reads"] == 0 and counts["session_reads"] >= SAMPLES,
                f"{where}: lost or changed work {counts}")
        calls, writes = counts["multimodel_calls"], counts["multimodel_writes"]
        require((calls, writes) == (0, 0) or (split and calls == expected and writes == 4 * expected),
                f"{where}: inconsistent multi-model run {calls}/{writes}")
        for key, needed in (("cpu_us", True), ("wall_us", rendered), ("motion_us", moving > 0)):
            values = case.get(key)
            require(isinstance(values, list) and len(values) == (SAMPLES if needed else 0)
                    and all(type(t) is int and 0 <= t < 2**63 for t in values)
                    and (not needed or any(values)), f"{where}: invalid {key}")
        if rendered:
            motion = case["motion_us"] or [0] * SAMPLES
            require(all(wall >= cpu + move for wall, cpu, move in zip(case["wall_us"], case["cpu_us"], motion)),
                    f"{where}: frame shorter than enclosed CPU work")
        require(("image_sha256" in case) == rendered, f"{where}: wrong image evidence for mode")
        for key in (["output_sha256", "image_sha256"] if rendered else ["output_sha256"]):
            value = case.get(key)
            require(isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value)
                    and value not in ("0" * 64, sha256(b"").hexdigest()), f"{where}: missing or empty {key}")
        result[name] = case
    return {k: report[k] for k in ("driver", "gpu", "rendered", "warmup", "samples", "clock_us", "checks")}, result


def image_warnings(cases):
    # A hash alone cannot detect every blank image. Test known flat RGB(A)8
    # values and require different visual scenarios to be distinguishable.
    blanks = {sha256(bytes(pixel) * (640 * 360)).hexdigest()
              for c in (0, 51, 76, 77, 128, 255)
              for pixel in ((c, c, c), (c, c, c, 255), (c, c, c, 0))}
    seen, warnings = {}, []
    for name, case in cases.items():
        digest = case["image_sha256"]
        if digest in blanks:
            warnings.append(f"{name}: image matches a known flat 640x360 frame")
        # Grouping changes the data layout, not the four meshes per actor.
        visual = name.removesuffix("-stream").removesuffix("-split").removesuffix("-move6")
        if seen.setdefault(digest, visual) != visual:
            warnings.append(f"{name}: identical image to {seen[digest]} despite different scene inputs")
    if len(seen) == 1:
        warnings.append("All scenario images are identical. Rendered visibility is unproven.")
    return warnings


def summarize(intervals):
    values = sorted(intervals)
    n = len(values)
    return {"mean": sum(values) / (1000 * n),
            "p95": values[(95*n - 1) // 100] / 1000,
            "p99": values[(99*n - 1) // 100] / 1000}


def compare(pairs):
    # Pooled quantiles come from all raw samples, not the quantiles of runs.
    pooled = {side: summarize(t for pair in pairs for t in pair[side]) for side in SIDES}
    runs = [{side: summarize(pair[side]) for side in SIDES} for pair in pairs]
    delta, percent, decisions = {}, {}, {}
    for stat in STATS:
        old = pooled["before"][stat]
        delta[stat] = pooled["after"][stat] - old
        percent[stat] = delta[stat] * 100 / old if old else None
        diffs = [r["after"][stat] - r["before"][stat] for r in runs]
        decisions[stat] = {"after_wins": sum(d < 0 for d in diffs), "ties": diffs.count(0),
                           "before_wins": sum(d > 0 for d in diffs)}
    return {"pooled_ms": pooled, "after_minus_before_ms": delta, "change_pct": percent,
            "paired": decisions, "trials_ms": runs}


def analyze(directory, expected_pairs=None):
    files = {}
    for path in directory.iterdir():
        if path.suffix.lower() != ".json" or not path.name.lower().startswith(("before-", "after-")):
            continue
        match = re.fullmatch(r"(before|after)-([1-9][0-9]*)\.json", path.name)
        require(match is not None, f"Malformed trial filename {path.name}")
        files.setdefault(int(match[2]), {})[match[1]] = path
    require(files and sorted(files) == list(range(1, len(files)+1)), "Expected contiguous trial pairs starting at 1")
    require(2 <= len(files) <= 12 and len(files) % 2 == 0, "Need an even number of alternating pairs (2-12)")
    if expected_pairs is not None:
        require(len(files) == expected_pairs, f"Expected {expected_pairs} pairs, got {len(files)}")
    setup, grouped = None, {}
    for number in sorted(files):
        require(set(files[number]) == set(SIDES), f"Trial {number}: need both before and after")
        for side in SIDES:
            path = files[number][side]
            settings, cases = read(path)
            if setup is None:
                setup = settings
                grouped = {name: {s: [] for s in SIDES} for name in cases}
            require(settings == setup, f"{path.name}: mixed renderer, cadence or fixture")
            for name, case in cases.items():
                arms = grouped[name]
                if arms["before"]:
                    for key in ("output_sha256", "image_sha256"):
                        require(case.get(key) == arms["before"][0].get(key), f"{path.name}/{name}: {key} mismatch")
                require(not arms[side] or case["counts"] == arms[side][0]["counts"],
                        f"{path.name}/{name}: unstable counters for {side}")
                arms[side].append(case)
    warnings = image_warnings(cases) if setup["rendered"] else []
    if setup["rendered"] and "rise16-fx4" in cases and "verified_attached" not in cases["rise16-fx4"]:
        warnings.append("Legacy rise16-fx4 allowed detachment before measurement. Exclude it from attached-effect claims.")
    output = {}
    for name, arms in grouped.items():
        reference = arms["before"][0]
        metrics = {}
        for metric in ("cpu", "wall", "motion"):
            key = metric + "_us"
            if reference[key]:
                metrics[metric] = compare([{s: arms[s][i][key] for s in SIDES} for i in range(len(files))])
        output[name] = {"metrics": metrics, "counts_per_trial": {s: arms[s][0]["counts"] for s in SIDES},
                        "output_sha256": reference["output_sha256"], "image_sha256": reference.get("image_sha256")}
    return {"setup": setup, "pairs": len(files), "warnings": warnings, "cases": output}


def display(report):
    setup = report["setup"]
    print(f'{report["pairs"]} pairs, {SAMPLES} samples per trial, {setup["driver"]}, rendered={setup["rendered"]}')
    for message in report["warnings"]:
        print("WARNING", message)
    print("Scenario      scope    before ms (mean/p95/p99)     after ms (mean/p95/p99)     mean diff     after wins (mean/p95/p99)")
    for name, case in report["cases"].items():
        for metric, info in case["metrics"].items():
            times = [" / ".join(f"{info['pooled_ms'][s][stat]:.4f}" for stat in STATS) for s in SIDES]
            wins = "/".join(str(info["paired"][stat]["after_wins"]) for stat in STATS)
            print(f"{name:<13} {metric:<7}  {times[0]:<29} {times[1]:<29} {info['change_pct']['mean']:+7.2f}%    {wins}")
    print("Per trial       session reads     alpha publications   surface publications   multi calls   multi writes")
    for name, case in report["cases"].items():
        counts = case["counts_per_trial"]
        def pair(key):
            return f"{counts['before'][key]}->{counts['after'][key]}"
        print(f"{name:<14} {pair('session_reads'):<18}{pair('alpha_publications'):<21}"
              f"{pair('surface_publications'):<23}{pair('multimodel_calls'):<14}{pair('multimodel_writes')}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--pairs", type=int, help="verify the complete planned pair count")
    parser.add_argument("--json", action="store_true", help="print the complete machine-readable report")
    args = parser.parse_args()
    try:
        result = analyze(args.directory, args.pairs)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    if args.json:
        print(json.dumps(result, indent=2, allow_nan=False))
    else:
        display(result)


if __name__ == "__main__":
    main()
