"""Read-only visibility report for player baseline windows and saved Tracy metadata.

    python -B tools/native_parity/visibility_saved_report.py
    python -B tools/native_parity/visibility_saved_report.py --session 1797463241029 --json

No executable, event/label dump, chat or live process is required. The player
log contains rolling summaries. Never concatenate those into a frame sample.
"""
import argparse
import collections
import hashlib
import json
import math
import re
from pathlib import Path
from statistics import median


PROJECT = Path(__file__).resolve().parents[2]
ARCHIVE = PROJECT / ".cache/rig-parity-dec16"
PREFIX = "count_visibility_fade_"
ACTIVE = PREFIX + "active_rows"
PUBLICATIONS = PREFIX + "publication_attempts"
WRITES = PREFIX + "alpha_write_attempts"
ROOT = "root_post_receive_visibility_ms"
MODEL = "instance_ready_visibility_model_ms"
PHASES = {
    "visibility_fade_target_lookup_ms": PREFIX + "target_requests",
    "visibility_fade_calculation_ms": PREFIX + "calculations",
    "visibility_fade_publication_ms": PUBLICATIONS,
}
CONTEXT = ("wall_ms", "accounted_callback_ms", "outside_callback_ms", ROOT, MODEL,
           "world_motion_visibility_observe_ms", "entry_visibility_commit_ms",
           "camera_keyhole_ms", "camera_draw_order_route_ms", "render_cpu_ms", "render_gpu_ms")
ZONE_PATTERN = re.compile(r"fade|visib|alpha|opacity|reveal|occlu|keyhole|transparent|perception|stealth|cull|fog", re.I)


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def validate(metric, frames, where):
    active = metric["active_samples"]
    require(type(active) is int and 0 <= active <= frames and metric["samples"] == frames,
            f"{where}: inconsistent sample counts")
    for name in ("mean", "p95", "max", "when_present_mean"):
        value = metric[name]
        require(type(value) in (float, int) and math.isfinite(value) and value >= 0, f"{where}: invalid {name}")
    require(metric["p95"] <= metric["max"] and metric["mean"] <= metric["max"] + 1e-8,
            f"{where}: inconsistent peak")
    require(math.isclose(metric["mean"] * frames, metric["when_present_mean"] * active, abs_tol=1e-5),
            f"{where}: inconsistent active mean")


def windows(path):
    data = path.read_bytes()
    rows = []
    seen = {}
    duplicates = 0
    lines = data.decode("utf-8-sig").splitlines()
    for index, line in enumerate(lines):
        row = json.loads(line)
        profile = row["frame_profile"]
        frames = profile["frames"]
        if not profile["enabled"] or not frames:
            continue
        require(type(frames) is int and frames > 0, f"Row {index}: invalid window length")
        metrics = {k: v for k, v in profile["metrics"].items()
                   if k in CONTEXT or k.startswith((PREFIX, "visibility_fade_"))}
        for key, metric in metrics.items():
            validate(metric, frames, f"Row {index} {key}")
        require("wall_ms" in metrics, f"Row {index}: missing wall interval")
        scope = (row["generation"], profile["mode"], profile["control_serial"])
        stamp = profile["captured_at_ms"]
        identity = (*scope, stamp)
        if identity in seen:
            require(seen[identity] == metrics, f"Row {index}: conflicting saved summary")
            duplicates += 1
            continue
        seen[identity] = metrics
        rows.append(dict(index=index, scope=scope, captured_ms=stamp, frames=frames, metrics=metrics))
    require(rows, "No completed profiling windows")
    return dict(sha256=hashlib.sha256(data).hexdigest(), records=len(lines), duplicates=duplicates,
                windows=len(rows)), rows


def mean(row, key):
    return row["metrics"].get(key, {}).get("mean")


def summarize(rows):
    # Use the union because the worker omits fields absent from the entire window.
    fields = sorted(set().union(*(r["metrics"] for r in rows)))
    fade_keys = {k for k in fields if k.startswith((PREFIX, "visibility_fade_"))}
    active = [r for r in rows if any((mean(r, key) or 0) > 0 for key in fade_keys)]
    count = max(r["frames"] for r in rows)
    quiet = [r for r in rows if r["frames"] == count and not fade_keys.intersection(r["metrics"])]
    controls = {}
    for key in CONTEXT:
        values = [mean(r, key) for r in quiet if key in r["metrics"]]
        if values:
            controls[key] = dict(windows=len(values), median_window_mean=median(values))
    result = dict(scope=rows[0]["scope"], window_sizes=collections.Counter(r["frames"] for r in rows),
                  fade_keys=sorted(fade_keys), quiet_full_windows=len(quiet), quiet=controls,
                  fade_indices=[r["index"] for r in active], fade_windows=active)
    if active:
        # Pick the busiest window using work counts, independent of its CPU time.
        peak = max(active, key=lambda r: mean(r, WRITES) or mean(r, PUBLICATIONS) or mean(r, ACTIVE) or 0)
        ratios = {}
        for stage, requests in PHASES.items():
            calls = mean(peak, requests)
            if calls and mean(peak, stage) is not None:
                ratios[stage] = 1000 * mean(peak, stage) / calls
        result.update(peak_index=peak["index"], peak_usec_per_attempt=ratios)
    return result


def tracy(paths):
    # These source tables contain static instrumentation names. Never read
    # private labels, event text or any multi-million-row capture exports.
    records = []
    for path in paths:
        meta = json.loads(path.read_bytes())
        sources, counts = meta["sources"], meta["counts"]
        matches = []
        for key, source in sources.items():
            if not ZONE_PATTERN.search(source["signature"] + " " + source["file"]):
                continue
            occurrences = counts.get(key, 0)
            require(type(occurrences) is int and occurrences >= 0, f"{path.name}: bad zone count")
            matches.append(dict(label=source["label"], source=source["file"].split("\\")[-1],
                                line=source["line"], occurrences=occurrences))
        records.append(dict(capture=path.parent.parent.name, source_count=len(sources), zones=matches))
    return records


def show(report):
    info = report["log"]
    print(f"{report['session']} SHA256 {info['sha256']}")
    print(f"{info['records']} snapshots, {info['windows']} distinct nonempty rolling windows. "
          "Means below are per frame in each window. Windows may overlap.")
    for group in report["profiles"]:
        generation, mode, serial = group["scope"]
        print(f"\nGeneration {generation}, mode {mode}, serial {serial}. Frame counts {dict(group['window_sizes'])}.")
        print(f"{group['quiet_full_windows']} full windows without fade markers. "
              f"Fade windows at zero-based rows {group['fade_indices']}")
        if not group["fade_windows"]:
            continue
        print("   row   end_ms   rows  alpha native   lookup    calc publish   root   model    wall")
        for row in group["fade_windows"]:
            cells = [mean(row, k) for k in (ACTIVE, WRITES, PREFIX + "native_steps", *PHASES, ROOT, MODEL, "wall_ms")]
            print(f"{row['index']:6} {row['captured_ms']:8} " +
                  " ".join(f"{v:7.3f}" if v is not None else "      -" for v in cells))
        peak = next(row for row in group["fade_windows"] if row["index"] == group["peak_index"])
        print(f"Busiest alpha window at row {peak['index']}. Counters denote attempts, not confirmed mesh writes.")
        print("metric                                       mean       p95       max    active   quiet median mean")
        for key in (*CONTEXT, *group["fade_keys"]):
            metric = peak["metrics"].get(key)
            if not metric:
                continue
            control = group["quiet"].get(key)
            quiet = f"{control['median_window_mean']:.6f} n={control['windows']}" if control else "-"
            print(f"{key:42} {metric['mean']:9.6f} {metric['p95']:9.4f} {metric['max']:9.4f} "
                  f"{metric['active_samples']:4}/{peak['frames']}  {quiet}")
        print("Window usec per attempt", {k: round(v, 3) for k, v in group["peak_usec_per_attempt"].items()})
        print("Fade stages are inside the root advance. Model readiness is separate. Render counters are asynchronous.")
    signatures = collections.Counter()
    for record in report["tracy"]:
        signatures[tuple(sorted({z["label"] for z in record["zones"]}))] += 1
    print(f"\n{len(report['tracy'])} Tracy source tables. Visibility-related name matches by capture count:")
    for names, count in signatures.items():
        print(f"  {count} x {', '.join(names) or '(none)'}")
    print("Static zone names cannot establish matching actor fade scope or duration.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--session", default="1797463241029")
    parser.add_argument("--reports", type=Path, default=PROJECT / "reports")
    parser.add_argument("--metadata", type=Path, action="append", help="saved Tracy metadata.json (repeatable)")
    parser.add_argument("--json", action="store_true", help="print only aggregated profile fields and source inventory")
    args = parser.parse_args()
    try:
        require(re.fullmatch(r"[0-9]+", args.session), "Use a numeric session ID")
        info, rows = windows(args.reports / f"native-session-{args.session}.performance.jsonl")
        groups = collections.defaultdict(list)
        for row in rows:
            groups[row["scope"]].append(row)
        paths = args.metadata or [*ARCHIVE.glob("agent-native/native-rig/metadata.json"),
                                  *sorted(ARCHIVE.glob("stock-*/checked/metadata.json"))]
        report = dict(session=args.session, log=info, profiles=[summarize(group) for group in groups.values()],
                      tracy=tracy(paths))
    except (OSError, ValueError, TypeError, KeyError) as exc:
        parser.error(str(exc))
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        show(report)


if __name__ == "__main__":
    main()
