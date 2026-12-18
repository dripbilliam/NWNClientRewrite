"""Read saved Tracy owner intervals for #530. Never collects or launches anything.

Run python -B visibility_native_parents.py original stock-mh1 or use --all.
Outputs per-trial warmup and settled loose ceilings. --json includes source
IDs and counts. No event text, hardware identifiers, capture labels or paths.
"""
import argparse
import csv
import hashlib
import json
import re

import numpy as np

from nwn_tracy_rigs import CACHE, EVENT, require

ARCHIVE = CACHE / "rig-parity-dec16"
STOCK = "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a"
CLIENT = ("AI Update", "game/clientcore/clientaimaster.cpp", 279)
OWNERS = {"Creature": 1637, "Item": 620, "Door": 147, "Placeable": 141}


def inspect(trial):
    require(re.fullmatch(r"original|stock-[a-z0-9-]+", trial), "Invalid trial")
    original = trial == "original"
    directory = ARCHIVE / ("agent-native/native-rig" if original else trial + "/checked")
    data = (directory / "metadata.json").read_bytes()
    meta = json.loads(data)
    events = np.load(directory / "events.npy", mmap_mode="r", allow_pickle=False)
    require(events.dtype == EVENT and events.shape == (meta["events"],), "Invalid event array")
    result = dict(trial=trial, metadata_sha256=hashlib.sha256(data).hexdigest())
    if not original:
        receipt = json.loads((directory.parent / "capture.json").read_text(encoding="utf-8-sig"))
        require(receipt["complete"] and receipt["engine"].lower() == STOCK, "Unverified build")
        result["receipt_trace_sha256"] = receipt["sha256"].lower()

    def source(label, path, line, optional=False):
        ids = [int(k) for k, v in meta["sources"].items()
               if (v["label"], v["file"].replace("\\", "/"), v["line"]) == (label, path, line)]
        require(len(ids) == 1 or (not ids and optional), f"Ambiguous or missing {label}")
        return ids[0] if ids else None

    swap = source("SwapBuffers", "libsource/aurora/aurrendergles2.cpp", 2210)
    scene = source("Scene::RenderSinglePass", "libsource/aurora/aurscene.cpp", 3140)
    ids = {"manager": source(*CLIENT)}
    for role, line in OWNERS.items():
        ids[role] = source(f"CNWC{role}::AIUpdate", f"game/clientcore/nwc{role.lower()}.cpp",
                           line, optional=role in ("Item", "Door"))
    result["source_ids"] = ids
    src = np.ascontiguousarray(events["src"])
    swaps = np.flatnonzero(src == swap)
    require(len(swaps) > 1, "Missing presentation boundaries")
    threads = [t for t in meta["threads"] if t["first"] <= swaps[0] and swaps[-1] < t["stop"]]
    require(len(threads) == 1, "Ambiguous presentation thread")
    first, stop = threads[0]["first"], threads[0]["stop"]
    starts, ends = events["start_ns"], events["end_ns"]
    swap_ends = ends[swaps]
    swap_ends = swap_ends[swap_ends != -1]
    require(np.all(np.diff(swap_ends) > 0), "Invalid swap cadence")
    rendered = starts[first + np.flatnonzero(src[first:stop] == scene)]
    runs = np.flatnonzero(np.diff(np.searchsorted(rendered, swap_ends)) == 1) + 1
    require(len(runs), "No world intervals")
    world = max(np.split(runs, np.flatnonzero(np.diff(runs) != 1) + 1), key=len)
    require(len(world) > 60, "No settled run")
    bounds = swap_ends[world[0] - 1:world[-1] + 1]
    with (directory / "rig_frames.csv").open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    require(len(rows) == len(world), "World frame count mismatch")
    for i, row in enumerate(rows):
        require((i, int(i < 60), bounds[i], bounds[i + 1]) ==
                tuple(int(row[k]) for k in ("world_frame", "warmup", "start_ns", "end_ns")),
                "World interval or warmup mismatch")

    def visits(key):
        if key is None:
            return np.array([], dtype=np.int64)
        ix = np.flatnonzero(src == key)
        require(len(ix) == meta["counts"][str(key)], "Source count mismatch")
        ix = ix[(first <= ix) & (ix < stop)]
        a, b = starts[ix], ends[ix]
        inside = (a >= bounds[0]) & (a < bounds[-1])
        require(not np.any((a < bounds[0]) & ((b > bounds[0]) | (b < 0))), "Crossing first swap")
        require(np.all((b[inside] >= a[inside]) & (b[inside] <= bounds[-1])), "Unclosed scope")
        return ix[inside]

    visits_by_role = {role: visits(key) for role, key in ids.items()}
    managers = visits_by_role.pop("manager")
    children = np.sort(np.concatenate(list(visits_by_role.values())))
    parent = events["parent"][children]
    require(np.all(np.isin(parent, managers)) and np.all(parent < children) and
            np.all(starts[parent] <= starts[children]) and np.all(ends[children] <= ends[parent]),
            "Owner outside direct client manager")

    def totals(ix):
        a, b = starts[ix], ends[ix]
        frame = np.searchsorted(bounds, a, side="right") - 1
        require(np.all(a[1:] >= b[:-1]) and np.all(b <= bounds[frame + 1]),
                "Overlapping or cross-frame scope")
        # Disjoint siblings on one thread. Their sum is their interval union.
        values = np.zeros(len(world), dtype=np.int64)
        np.add.at(values, frame, b - a)
        return np.bincount(frame, minlength=len(world)), values

    counts, ceiling = totals(children)
    visits_m, manager_time = totals(managers)
    require(np.all(visits_m == 1), "Unexpected client AI manager cadence")
    require(np.all(ceiling <= manager_time), "Owner union exceeds manager")
    by_class = {role: totals(ix) for role, ix in visits_by_role.items()}
    require(np.array_equal(by_class["Creature"][0], [int(row["creature_ai"]) for row in rows]),
            "Creature count mismatch")
    require(np.array_equal(sum(spans for _, spans in by_class.values()), ceiling),
            "Per-class unions do not reproduce the parent ceiling")

    def summary(spans):
        ns = np.sort(spans)
        n = len(ns)
        return dict(mean_ms=float(ns.mean() / 1e6), p95_ms=int(ns[(95*n-1)//100]) / 1e6,
                    p99_ms=int(ns[(99*n-1)//100]) / 1e6, max_ms=int(ns[-1]) / 1e6)

    for phase, split in (("warmup", slice(0, 60)), ("settled", slice(60, None))):
        result[phase] = dict(
            frames=len(ceiling[split]), manager_calls=int(visits_m[split].sum()),
            owner_calls=int(counts[split].sum()),
            calls={role: int(c[split].sum()) for role, (c, _) in by_class.items()},
            manager_mean_ms=float(manager_time[split].mean() / 1e6),
            class_ceiling={role: summary(spans[split]) if ids[role] is not None else None
                           for role, (_, spans) in by_class.items()},
            **{"ceiling_" + k: v for k, v in summary(ceiling[split]).items()})
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trials", nargs="*")
    parser.add_argument("--all", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    if args.all and args.trials:
        parser.error("Select either --all or individual trial names")
    trials = (["original"] + sorted(p.parent.parent.name
              for p in ARCHIVE.glob("stock-*/checked/metadata.json"))) if args.all else args.trials
    results = [inspect(name) for name in trials or ["original"]]
    if args.json:
        print(json.dumps(results, indent=2))
        return
    print("trial phase frames manager_calls owner_calls manager_ms loose_owner_ceiling_ms p95 p99 max")
    for r in results:
        for phase in ("warmup", "settled"):
            s = r[phase]
            print(r["trial"], phase, s["frames"], s["manager_calls"], s["owner_calls"],
                  *(f"{s[key]:.6f}" for key in ("manager_mean_ms", "ceiling_mean_ms",
                    "ceiling_p95_ms", "ceiling_p99_ms", "ceiling_max_ms")))


if __name__ == "__main__":
    main()
