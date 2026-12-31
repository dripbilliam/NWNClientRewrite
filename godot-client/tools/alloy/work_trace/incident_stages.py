"""Rank Alloy frame-drop stages by saved peak mean minus all-interval mean.

Use frame-drops-*.jsonl files from the same build and workload. Exclude the
first coverage window per visit and require complete focused 10 s windows
with one engine update per present, no retries and no reported queue loss.
"""
import argparse
from collections import Counter
from glob import glob
import json
import math
from pathlib import Path


def integer(n):
    return type(n) is int and n >= 0


def duration(n):
    return type(n) in (int, float) and 0 <= n < math.inf


def stages(data, gap, mean, budget):
    # FrameDropGap.Move closes the previous stage. StageTimes omits zeros.
    # UI and request have separate clocks. Never add their parent, the whole
    # gap, scene work within it, GC pauses or overlapping CPU/GPU counters.
    result = gap["meanStagesMs" if mean else "stagesMs"].copy()
    if not isinstance(result, dict) or not result:
        raise ValueError
    for key in ("uiQueueMs", "worldRequestMs", "presentMs"):
        result[key] = data["mean" + key[0].upper() + key[1:] if mean else key]
    if not all(duration(v) for v in result.values()) or sum(result.values()) > budget + .001 * len(result):
        raise ValueError
    return result


def segments(path):
    # Drops may follow their coverage record. A fresh start can reuse both
    # generation and frame numbers, so buffer just one visit at a time.
    rows = []
    with path.open(encoding="utf-8-sig") as stream:
        for line in stream:
            try:
                row = json.loads(line)
                if not isinstance(row, dict) or not isinstance(row.get("Kind"), str):
                    raise ValueError
            except ValueError:
                row = {"Kind": "malformed"}
            if row["Kind"] == "start" and rows:
                yield rows
                rows = []
            rows.append(row)
    if rows:
        yield rows


def windows(rows, skipped):
    start = rows[0]
    previous = start.get("Frame")
    generation = start.get("Generation")
    # Losses may be reported after the affected window. Reject that visit.
    lost = any(r.get("QueueLosses") != 0 or r["Kind"] == "malformed" for r in rows)
    for index, row in enumerate(r for r in rows if r["Kind"] == "coverage"):
        low, previous = previous, row.get("Frame")
        if lost:
            skipped["loss or malformed record"] += 1
            continue
        if index == 0:
            skipped["first"] += 1
            continue
        try:
            detail = row["Detail"]
            a = detail["all"]
            n, slow, elapsed = a["intervals"], a["slowFrames"], a["elapsedMs"]
            if (start["Kind"] != "start" or not integer(generation) or row["Generation"] != generation
                    or not integer(low) or not integer(previous) or not integer(n) or not n
                    or previous - low != n or not integer(slow) or slow > n or not duration(elapsed)
                    or not duration(a["worstMs"]) or not integer(detail["focused"]["intervals"])
                    or not all(integer(a[k]) for k in ("multipleUpdates", "engineUpdates", "textureRetries"))):
                raise ValueError
            if elapsed < 10000:
                skipped["partial"] += 1
            elif detail["focused"]["intervals"] != n:
                skipped["unfocused"] += 1
            elif a["textureRetries"] != 0:
                skipped["retry"] += 1
            elif a["multipleUpdates"] != 0 or a["engineUpdates"] != n:
                skipped["updates"] += 1
            else:
                yield low, previous, a, stages(a, a, True, elapsed / n)
        except (KeyError, TypeError, ValueError, AttributeError):
            skipped["incomplete"] += 1


def peak(row):
    d = row["Detail"]
    g = d["betweenDraws"]
    ms = d["intervalMs"]
    if (not duration(ms) or ms < 18 or g["previousFocused"] is not True or g["focused"] is not True
            or d["textureRetries"] != 0 or g["engineUpdates"] != 1):
        raise ValueError
    return ms, stages(d, g, False, ms)


def native_window(a, b, generation, frames):
    # FrameDropLog.RequestSnapshot reads a cumulative CX FrameZones thread row.
    # LiveTiming GPU totals arrive later on slot reuse, with gaps. Keep them
    # separate from CPU zones and never charge them to a particular incident.
    left, right = a["timing"], b["timing"]
    q, r = left["world_request"], right["world_request"]

    def delta(x, y, key, count=False):
        lo, hi = x[key], y[key]
        if not duration(lo) or not duration(hi) or hi < lo or (count and (int(lo) != lo or int(hi) != hi)):
            raise ValueError
        return int(hi - lo) if count else hi - lo

    def group(x, y):
        if not isinstance(x, dict) or not isinstance(y, dict) or not y or x.keys() != y.keys():
            raise ValueError
        return {key: delta(x, y, key) for key in y}

    if (q["generation"] != generation or not duration(q["hz"]) or not q["hz"]
            or any(q[k] != r[k] for k in ("generation", "segment", "thread", "row", "hz"))
            or delta(q, r, "frames", True) != frames or delta(left, right, "gpu_frames", True) != frames):
        raise ValueError
    intervals = delta(left, right, "gpu_intervals", True)
    if not 0 < intervals <= frames:
        raise ValueError
    return dict(frames=frames, graphicsIntervals=intervals, requestMs=delta(q, r, "request_ms"),
                graphicsMs=delta(left, right, "gpu_graphics_ms"), draws=delta(left, right, "vk_draws", True),
                zones=group(q["zones_ms"], r["zones_ms"]), passes=group(a["gpuPassMs"], b["gpuPassMs"]))


def native_means(samples):
    frames = sum(s["frames"] for s in samples)
    intervals = sum(s["graphicsIntervals"] for s in samples)

    def ranked(group):
        if any(s[group].keys() != samples[0][group].keys() for s in samples):
            raise ValueError(f"native {group} labels differ between walks")
        costs = {k: sum(s[group][k] for s in samples) / frames for k in samples[0][group]}
        return dict(sorted(costs.items(), key=lambda pair: -pair[1]))

    return dict(frames=frames, graphicsIntervals=intervals,
                requestMsPerFrame=sum(s["requestMs"] for s in samples) / frames,
                graphicsMsPerInterval=sum(s["graphicsMs"] for s in samples) / intervals,
                drawsPerFrame=sum(s["draws"] for s in samples) / frames,
                zonesMsPerFrame=ranked("zones"), passesMsPerFrame=ranked("passes"))


def walk_ranges(path, phase, native):
    """First visit only. The first stamp is the present preceding the walk."""
    report = json.loads(path.read_text(encoding="utf-8-sig"))
    ranges = []
    try:
        visit = report["visits"][0]
        generation = visit["generation"]
        if report["success"] is not True or not duration(generation) or int(generation) != generation:
            raise ValueError
        for name in (("crowd", "map") if phase == "both" else (phase,)):
            a, b = visit[name + "Window"]
            lo, hi = a["frame"], b["frame"]
            size = a["width"], a["height"]
            if (not all(duration(v) and v == int(v) for v in (lo, hi, *size)) or lo >= hi
                    or min(size) <= 0 or size != (b["width"], b["height"])
                    or a["shadows"] != 4 or b["shadows"] != 4
                    or any(b[k] - a[k] != hi - lo for k in ("atBudget", "sun"))
                    or (ranges and lo < ranges[-1][2])):
                raise ValueError
            if native is not None:
                native.append(native_window(a, b, generation, int(hi - lo)))
            ranges.append((name, int(lo), int(hi), size))
    except (KeyError, ValueError, TypeError, IndexError) as exc:
        raise ValueError(f"{path}: invalid {phase} walk, viewport, shadows or timing counters") from exc
    return int(generation), ranges


def analyze(paths, trials=None, phase="both", native=False):
    native_samples = [] if native else None
    if native and not trials:
        raise ValueError("native timings require paired trials")
    if trials and len(paths) != len(trials):
        raise ValueError("pair each log with one trial in the same order")
    viewport = None
    skipped, total = Counter(), Counter()
    samples, coverage = [], []
    drops = 0
    worst = None
    for index, path in enumerate(paths):
        if trials:
            generation, ranges = walk_ranges(trials[index], phase, native_samples)
            for _, _, _, size in ranges:
                if viewport and viewport != size:
                    raise ValueError("walk viewports differ")
                viewport = size
        start_count = len(coverage)
        for segment, rows in enumerate(segments(path), 1):
            records = [r for r in rows if r["Kind"] == "drop"]
            drops += len(records)
            occurrences = Counter(r["Frame"] for r in records if integer(r.get("Frame"))
                                  and r.get("Generation") == rows[0].get("Generation"))
            for low, end, a, baseline in windows(rows, skipped):
                context = dict(file=str(path), segment=segment, generation=rows[0]["Generation"])
                if trials:
                    name = next((name for name, lo, hi, _ in ranges if lo <= low and end <= hi), None)
                    if segment != 1 or context["generation"] != generation or not name:
                        skipped["outside walk or crossing boundary"] += 1
                        continue
                    context.update(walk=name, report=str(trials[index]))
                matched = []
                for r in records:
                    frame = r.get("Frame")
                    if (r.get("Generation") != context["generation"] or not integer(frame)
                            or not low < frame <= end or occurrences[frame] != 1):
                        continue
                    try:
                        ms, values = peak(r)
                    except (KeyError, TypeError, ValueError, AttributeError):
                        continue
                    if ms <= a["worstMs"]:
                        matched.append((frame, ms, values))
                if len(matched) > a["slowFrames"]:
                    skipped["inconsistent peaks"] += 1
                    continue
                n = a["intervals"]
                total.update({k: v * n for k, v in baseline.items()})
                coverage.append(dict(context, first=low+1, last=end, intervals=n, slow=a["slowFrames"],
                                     elapsedMs=a["elapsedMs"], peaks=len(matched)))
                for frame, ms, values in matched:
                    samples.append(values)
                    if not worst or ms > worst["intervalMs"]:
                        ranked = sorted(values.items(), key=lambda kv: -kv[1])
                        worst = dict(context, frame=frame, intervalMs=ms, stagesMs=dict(ranked))

        if trials and {c["walk"] for c in coverage[start_count:]} != {x[0] for x in ranges}:
            raise ValueError(f"{path}: no complete eligible window for a requested walk")

    intervals = sum(c["intervals"] for c in coverage)
    ranking = []
    for key in sorted(set(total).union(*samples)):
        values = [s.get(key, 0) for s in samples]
        mean = total[key] / intervals
        saved = sum(values) / len(values) if values else None
        ranking.append(dict(stage=key, allMs=mean, peakMs=saved, excessMs=saved-mean if values else None,
                            atLeast2Ms=sum(v >= 2 for v in values), maxMs=max(values, default=None)))
    ranking.sort(key=lambda r: -(r["excessMs"] if samples else r["allMs"]))
    return dict(intervals=intervals, slow=sum(c["slow"] for c in coverage), peaks=len(samples),
                excludedPeaks=drops-len(samples), windows=coverage, skippedWindows=dict(skipped),
                viewport=viewport, stages=ranking, worstPeak=worst,
                native=native_means(native_samples) if native_samples else None)


def display(report):
    print(f"{len(report['windows'])} windows, {report['intervals']} intervals, {report['slow']} >=18 ms, "
          f"{report['peaks']} saved peaks ({report['excludedPeaks']} excluded).")
    if report["viewport"]:
        print("Walk windows", dict(Counter(w["walk"] for w in report["windows"])), "viewport", report["viewport"])
    print("Skipped windows", report["skippedWindows"])
    print("All intervals include slow frames. Selected incident peaks do not measure frequency or CPU usage.")
    print("| Stage | All ms | Peak mean ms | Difference ms | Peaks >=2 ms | Peak max ms |")
    print("|---|---:|---:|---:|---:|---:|")
    for row in report["stages"]:
        cells = ["-" if v is None else f"{v:.3f}" if type(v) is float else str(v) for v in row.values()]
        print("| " + " | ".join(cells) + " |")
    n = report["native"]
    if n:
        print(f"Full walk endpoints, {n['frames']} presents, {n['graphicsIntervals']} graphics intervals. "
              f"Request {n['requestMsPerFrame']:.3f} ms/present, {n['drawsPerFrame']:.1f} draws/present, "
              f"graphics {n['graphicsMsPerInterval']:.3f} ms/reported interval.")
        print("CPU zones nest. GPU timestamps are delayed and can include waits. Do not sum these rows.")
        for title, group in (("CX zones", "zonesMsPerFrame"), ("GPU passes", "passesMsPerFrame")):
            print(f"{title} in ms/present (first 10 of {len(n[group])})")
            print(", ".join(f"{k} {v:.3f}" for k, v in list(n[group].items())[:10]))
    w = report["worstPeak"]
    if w:
        print(f"Worst saved peak {w['intervalMs']:.3f} ms in {w['file']}, segment {w['segment']}, "
              f"generation {w['generation']}, frame {w['frame']}.")
        print(", ".join(f"{k} {v:.3f} ms" for k, v in list(w["stagesMs"].items())[:5]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="+", help="frame-drops JSONL files or glob patterns")
    parser.add_argument("--trial", action="append", type=Path, help="matching native.alloy.json, once per log in log order")
    parser.add_argument("--walk", choices=("crowd", "map", "both"), help="only complete windows inside these trial frames")
    parser.add_argument("--native", action="store_true", help="include full-walk CX zones and delayed GPU pass totals")
    parser.add_argument("--json", type=Path, help="also write a JSON report")
    args = parser.parse_args()
    paths = []
    for pattern in args.logs:
        matches = [pattern] if Path(pattern).is_file() else sorted(glob(pattern))
        if not matches:
            parser.error(f"no logs matching {pattern}")
        paths.extend(Path(p).resolve() for p in matches)
    if args.walk and not args.trial:
        parser.error("--walk requires --trial")
    inputs = paths + [p.resolve() for p in args.trial or []]
    if len(inputs) != len(set(inputs)) or (args.json and args.json.resolve() in inputs):
        parser.error("input and output paths must be distinct")
    try:
        report = analyze(paths, args.trial, args.walk or "both", args.native)
        display(report)
        if args.json:
            args.json.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    if not report["windows"]:
        parser.error("no eligible coverage windows")


if __name__ == "__main__":
    main()
