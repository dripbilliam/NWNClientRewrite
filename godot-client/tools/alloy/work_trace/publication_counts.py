"""Check per-owner CX calls for controlled effect and light changes."""
import argparse
from collections import Counter
from pathlib import Path

from capture import capture, require


def predictions(baseline):
    # Four shields per wizard followed by one beam. Only a new anchor or
    # changed pose requires placement. The far endpoint can change alone.
    first, second = set(range(1, 5)), set(range(5, 9))
    both = first | second
    poses = {"initial": both, "steady": set(), "unrelated-chest": set(),
             "first-wizard": first, "second-and-chest": second,
             "both-wizards": both, "one-scale": {1},
             "beam-initial": {9}, "beam-742": set(), "beam-757": set(), "beam-751": {9}}
    effects = {}
    for name, changed in poses.items():
        beam = name.startswith("beam-")
        serials = {9} if beam else both
        if baseline and name != "steady":
            changed = serials
        counts = Counter(("effect.pose", str(i), "submitted" if i in changed else "unchanged")
                         for i in serials)
        # One hand per wizard. A beam addresses the same two hands once.
        for owner in ("751", "757"):
            counts["effect.anchor_scan", owner, "searched"] = 4 if baseline and not beam else 1
        counts["bridge.effect_pose", "", "returned"] = len(changed)
        if beam and (baseline or name != "beam-742"):
            counts["bridge.effect_reference", "", "returned"] = 1
        effects[name] = +counts

    # One installed appearance, 48 distinct placements, one switch.
    lamps = range(10000, 10048)
    for name, reads, added, removed in [
        ("lamps-on", 48, lamps, []), ("lamp-off", 48, [], [10000]),
        ("lamp-still-off", 48, [], []), ("lamp-on", 49, [10000], []),
        ("lamp-still-on", 49, [], []), ("lamp-unmask", 48, [], []),
        ("lamps-clear", 0, [], lamps)
    ]:
        counts = Counter(("bridge.light", str(i), "returned") for i in added)
        counts.update(("bridge.unlight", str(i), "returned") for i in removed)
        if name == "lamps-on" or (baseline and reads):
            counts.update(("lamp.plan", str(i), "planned") for i in lamps)
        if name in ("lamp-on", "lamp-still-on"):
            counts["lamp.plan", "10000", "planned"] += 1
        counts["lamp.definition", "267", "resolved"] = reads if baseline else int(name == "lamps-on")
        effects[name] = +counts

    lights = {}
    for name in ("light-first", "light-stable", "light-rebind-757", "light-rebind-751", "light-settled"):
        repeats = 32 if name == "light-stable" else 1
        counts = Counter({("fixture.light.sync", name, "checked"): repeats})
        if baseline or name in ("light-first", "light-rebind-751"):
            counts["bridge.view_light", "751", "returned"] = repeats
            counts["bridge.blind_lights", "", "returned"] = repeats
        lights[name] = counts
    return effects, lights


def verify(path, expected):
    with capture(path) as (db, info):
        require(info["header"]["mode"] == "counters" and info["closed"] and not info["truncated"]
                and not info["frameLosses"] and not info["endLosses"], f"{path}: incomplete counters")
        phases = list(db.execute("SELECT resource,entity,result,count FROM events WHERE op='fixture.update' ORDER BY id"))
        require([r[0] for r in phases] == list(expected), f"{path}: missing or unexpected updates")
        for name, label, outcome, n in phases:
            require((outcome, n) == ("checked", 1), f"{name}: update failed or repeated")
            # A call with its own subject inherits the marker as source.
            # A call without one inherits the marker as subject.
            observed = Counter()
            for op, entity, resource, result, count in db.execute("""
                SELECT op,entity,resource,result,count FROM events WHERE (entity=? OR source=?)
                AND op IN ('effect.pose','effect.anchor_scan','bridge.effect_pose','bridge.effect_reference','lamp.definition',
                           'lamp.plan','bridge.light','bridge.unlight','fixture.light.sync','bridge.view_light',
                           'bridge.blind_lights','bridge.remove_view_light')""", (label, label)):
                key = str(entity) if op in ("lamp.plan", "bridge.light", "bridge.unlight", "bridge.view_light") else resource
                observed[op, key, result] += count
            wanted = expected[name]
            require(observed == wanted, f"{name}: missing {wanted - observed}, extra {observed - wanted}")
            totals = Counter()
            for (op, _, _), count in observed.items():
                if op not in ("effect.pose", "fixture.light.sync"):
                    totals[op] += count
            print(f"| {name} | " + (", ".join(f"{k} {v}" for k, v in sorted(totals.items())) or "0") + " |")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("effects", type=Path)
    parser.add_argument("lights", type=Path)
    parser.add_argument("--baseline", action="store_true", help="check 136ac38a with lamp and rig counters")
    args = parser.parse_args()
    print("| Controlled update | Verified calls |\n| --- | --- |")
    try:
        effects, lights = predictions(args.baseline)
        verify(args.effects, effects)
        verify(args.lights, lights)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
