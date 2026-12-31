"""Compare explicitly verified, matched windows. Never infer run conditions from filenames."""

import argparse
import csv
import json
import math
import re
import sqlite3
from collections import defaultdict
from pathlib import Path
from statistics import fmean

from capture import capture, frame_summary, integer, label, require
from report import METRICS, gauges, output, table


LEVELS = [0, 1, 2, 4, 8, 16, 32, 64, 128]
TRACY = "name src_file src_line total_ns total_perc counts mean_ns min_ns max_ns std_ns".split()


def tracy(path, frames):
    """NWN:EE Tracy 0.10 and project Tracy 0.13 inclusive zone summaries."""
    with path.open(encoding="utf-8-sig", newline="") as stream:
        header = stream.readline().rstrip("\r\n")
        delimiter = next((d for d in ("\t", "|", ",") if d.join(TRACY) == header), None)
        require(delimiter, "expected Tracy 0.10 or 0.13 summary CSV, TSV or pipe export")
        stream.seek(0)
        rows = csv.DictReader(stream, delimiter=delimiter, strict=True)
        grouped = defaultdict(list)
        for row in rows:
            require(None not in row and None not in row.values(), "ambiguous Tracy row, use TSV")
            name = label(row, "name", True)
            for key in ("counts", "total_ns", "min_ns", "max_ns", "mean_ns", "src_line"):
                require(row[key].isdigit(), f"invalid Tracy {key}")
            for key in ("total_perc", "std_ns"):
                require(math.isfinite(float(row[key])) and float(row[key])>=0, f"invalid Tracy {key}")
            grouped[name].append(dict(perFrame=int(row["counts"])/frames,
                                      inclusiveMsPerFrame=int(row["total_ns"])/1e6/frames,
                                      site=f"{row['src_file']}:{row['src_line']}"))
    # The stock client uses GUI and BSP for multiple unrelated zones.
    # Preserve all sites, including ones the comparison hasn't selected.
    operations, ambiguous = {}, []
    for name, sites in grouped.items():
        if len(sites) > 1:
            ambiguous.append(name)
        for site in sites:
            key = name if len(sites) == 1 else f"{name} [{site['site']}]"
            require(key not in operations, f"duplicate Tracy zone and source site {key!r}")
            operations[key] = site
    require(operations, "empty Tracy summary")
    # No wall times, entity attribution, exclusive costs or allocations in this export.
    return dict(mode="tracy-summary", summary=dict(frames=frames), operations=operations,
                ambiguousZones=ambiguous)


def work(path, run):
    with capture(path) as (db, info):
        h = info["header"]
        require(h["session"] == run["session"] and h.get("build") == run["build"],
                f"{path}: capture session or build mismatch")
        require(h["mode"] not in ("off", "hitch", "entity"), f"{path}: need full population coverage")
        require(info["closed"] and not info["truncated"] and not info["triggers"] and not info["endLosses"]
                and not info["frameLosses"] and not info["discontinuities"]
                and not info["missingParents"] and not info["missingRoots"] and not info["conflictingRoots"],
                f"{path}: unclosed, triggered, dropped or incomplete capture")
        frames = run["frames"]
        if "generation" in run or "firstFrame" in run:
            generation = integer(run, "generation")
            first = integer(run, "firstFrame")
            rows = list(db.execute("""
                SELECT * FROM frames WHERE generation=? AND frame>=? AND frame<? ORDER BY seq
            """, (generation, first, first+frames)))
        else:
            require(info["generations"] == 1, f"{path}: select one measured area")
            rows = list(db.execute("SELECT * FROM frames WHERE reason NOT IN ('warmup','partial') ORDER BY seq"))
        require(all(not r["reason"] for r in rows), f"{path}: warmup or partial frame in measurement window")
        summary = frame_summary(rows)
        require(summary["measured"] == len(rows) == frames, f"{path}: unmatched measured frames")
        require(rows[-1]["seq"]-rows[0]["seq"]+1 == frames, f"{path}: discontinuous selection")
        params = dict(frames=frames, scale=1000/h["frequency"], first=rows[0]["seq"], last=rows[-1]["seq"])
        readings = gauges(db, "x.seq BETWEEN :first AND :last", params)
        require(any(r["op"] == "render.view.cubeLights" for r in readings),
                f"{path}: missing renderer evidence for point shadows")
        for row in readings:
            if row["op"] == "render.view.cubeLights":
                require(row["activeFrames"] == frames and row["minimum"] == row["maximum"] == 4,
                        f"{path}: measured point shadows differ from manifest")
        operations = {}
        for r in db.execute(f"""
            SELECT x.op,{METRICS} FROM facts x WHERE x.seq BETWEEN :first AND :last GROUP BY x.op
        """, params):
            timed = r["timed"] == r["samples"]
            allocated = r["allocationSamples"] == r["samples"]
            operations[r["op"]] = dict(perFrame=r["perFrame"], activeFrames=r["activeFrames"],
                inclusiveMsPerFrame=r["inclusiveMs"]/frames if timed else None,
                selfMsPerFrame=r["selfMsPerFrame"] if timed else None,
                allocatedPerFrame=r["selfAllocated"]/frames if allocated else None,
                bytesPerFrame=r["bytes"]/frames)
        require(operations, f"{path}: no measured events")
        return dict(mode=h["mode"], summary=summary, operations=operations, gauges=readings)


def conditions(run, axis):
    require(isinstance(run, dict) and run.get("verified") is True, "unverified run")
    require(run.get("live") is True and run.get("synthetic", False) is False,
            "comparison requires verified live captures")
    for key in ("session", "build", "path", "evidence"):
        require(label(run, key, True).strip().lower() not in ("unknown", "?", "n/a"), f"unknown {key}")
    frames = integer(run, "frames", 1)
    require(integer(run, "lost") == 0 and integer(run, "focusedFrames") == frames
            and integer(run, "shadowFrames") == frames, "incomplete focus, shadows or lost samples")
    settings = run.get("conditions")
    require(isinstance(settings, dict), "missing conditions")
    for k in ("scene", "camera", "viewport", "renderSize", "hardware", "quality", "measurement"):
        value = label(settings, k, True)
        require(value.strip().lower() not in ("unknown", "?", "n/a"), f"unknown {k}")
    for k in ("viewport","renderSize"):
        require(re.fullmatch(r"[1-9][0-9]*x[1-9][0-9]*",settings[k]), f"{k} must be WIDTHxHEIGHT")
    require(integer(settings, "pointShadows") == 4, "need four active point shadows")
    integer(settings, "warmupFrames")
    require(isinstance(settings.get("counts"), dict) and settings["counts"], "missing counts")
    counts = dict(settings["counts"])
    for key in counts:
        integer(counts, key)
    if axis:
        require(axis in counts, f"missing scaling axis {axis}")
        counts.pop(axis)
    return dict(settings, counts=counts, frames=frames)


def compare(manifest, base, outputs=()):
    require(isinstance(manifest, dict), "expected a manifest")
    kind = manifest.get("kind")
    require(kind in ("stock", "scaling"), "kind must be stock or scaling")
    entries = manifest.get("runs")
    require(isinstance(entries, list) and len(entries) >= 2, "need at least two runs")
    axis = label(manifest, "axis", True) if kind == "scaling" else None
    sessions, paths, runs = set(), set(outputs), []
    reference = conditions(entries[0], axis)
    for entry in entries:
        require(conditions(entry, axis) == reference, "conditions or sample coverage differ")
        role = entry.get("role")
        require(role == "analog" or (kind == "stock" and role == "stock"), "invalid role")
        path = (base/entry["path"]).resolve()
        session = entry["session"]
        require(session not in sessions and path not in paths, "repeated session or path")
        paths.add(path)
        sessions.add(session)
        fmt = entry.get("format", "work")
        if fmt == "work":
            data = work(path, entry)
        else:
            require(fmt == "tracy" and role == "stock", "expected work capture or stock Tracy summary")
            require("generation" not in entry and "firstFrame" not in entry,
                    "Tracy summary must already match the measurement window")
            data = tracy(path, entry["frames"])
        runs.append(dict(entry, **data))
    if kind == "stock":
        return stock(runs, manifest.get("zones"))
    require(len({r["mode"] for r in runs}) == len({r["build"] for r in runs}) == 1,
            "scaling requires one build and capture mode")
    return scaling(runs, axis)


def delta(after, before):
    return None if before is None or after is None else after-before


def stock(runs, zones):
    require(len(runs) == 2 and {r["role"] for r in runs} == {"stock","analog"},
            "need one stock run and one analog run")
    analog, stock_run = sorted(runs, key=lambda r: r["role"])
    if stock_run["mode"] != "tracy-summary":
        require(analog["mode"] == stock_run["mode"], "capture modes differ")
    require(isinstance(zones, dict) and zones, "explicit analog operation to stock zone map required")
    require(all(isinstance(v, str) and v.strip() for v in zones.values())
            and len(set(zones.values())) == len(zones), "ambiguous stock zone map")
    rows = []
    for name, zone in zones.items():
        require(zone not in stock_run.get("ambiguousZones", ()),
                f"ambiguous Tracy zone {zone!r}, specify name [src_file:src_line]")
        a = analog["operations"].get(name, {})
        b = stock_run["operations"].get(zone, {})
        row = dict(op=name, stockZone=zone)
        for field, key in [("Units","perFrame"), ("InclusiveMs","inclusiveMsPerFrame"),
                           ("SelfMs","selfMsPerFrame"), ("Bytes","bytesPerFrame"),
                           ("Allocated","allocatedPerFrame")]:
            row["analog"+field] = a.get(key)
            row["stock"+field] = b.get(key)
            row["delta"+field] = delta(a.get(key), b.get(key))
        rows.append(row)
    require(any(row["deltaUnits"] is not None for row in rows), "no matched operation observations")
    return dict(kind="stock", runs=runs, rows=rows)


def scaling(runs, axis):
    levels = defaultdict(list)
    for r in runs:
        levels[r["conditions"]["counts"][axis]].append(r)
    require(len(levels) >= 2, "need distinct populations")
    names = sorted(set().union(*(r["operations"] for r in runs)))
    rows = []
    for name in names:
        previous = None
        for size, group in sorted(levels.items()):
            row = dict(op=name, size=size, trials=len(group))
            for field in ("perFrame","selfMsPerFrame","inclusiveMsPerFrame","bytesPerFrame","allocatedPerFrame"):
                observations = [r["operations"].get(name, {}).get(field) for r in group]
                row[field] = fmean(observations) if None not in observations else None
            for key, target in [("perFrame","unitsPerAddedEntity"), ("selfMsPerFrame","msPerAddedEntity")]:
                change = delta(row[key], previous[key]) if previous else None
                row[target] = change/(size-previous["size"]) if change is not None else None
            rows.append(row)
            previous = row
    return dict(kind="scaling", axis=axis, runs=runs, rows=rows,
                missingLevels=sorted(set(LEVELS)-levels.keys()))


def markdown(result):
    overview = [dict(role=r["role"], session=r["session"], build=r["build"], mode=r["mode"],
                     counts=r["conditions"]["counts"], **r["summary"]) for r in result["runs"]]
    out = ["# Matched work comparison\n",
           "All operation values are per measured frame. A dash means unavailable. "
           "Conditions and external coverage come from the verified manifest.\n",
           table("Coverage", overview, "role session build mode counts frames measured meanMs p95Ms p99Ms")]
    if result["kind"] == "stock":
        out.append("Deltas are Analog minus stock. Tracy summaries supply inclusive zone time and calls only.\n")
    else:
        out.append(f"Axis {result['axis']}. Missing levels {result['missingLevels']}. "
                   "Marginal values use adjacent measured sizes. Repeated trials have equal weight.\n")
    out.append(table("Operations", result["rows"]))
    return "\n".join(out)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--markdown", type=Path)
    args = parser.parse_args(argv)
    try:
        paths = [p.resolve() for p in (args.manifest,args.json,args.markdown) if p]
        require(len(set(paths)) == len(paths), "inputs and outputs must be distinct")
        manifest = json.loads(args.manifest.read_text(encoding="utf-8-sig"))
        output(args, compare(manifest, args.manifest.parent, paths), markdown)
    except (ValueError, OSError, sqlite3.Error, csv.Error) as ex:
        parser.error(str(ex))


if __name__ == "__main__":
    main()
