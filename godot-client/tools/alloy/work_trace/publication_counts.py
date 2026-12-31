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


def bow_predictions():
    # Installed base item 8. The first offer happens before the scene binds.
    arrows = ("wamar_001", "wamar_fxacid", "wamar_fxfrost", "wamar_fxelect", "wamar_fxfire", "wamar_fxsonic")
    result = {}
    for step in ("early", "first", "steady", "away", "return", "reload", "end"):
        counts = Counter()
        counts["fixture.bow.tick", "751", "checked"] = 32 if step == "steady" else 1
        if step == "early":
            counts["projectile.prefetch", "751", "pending"] = 1
        if step in ("first", "return", "reload"):
            counts["projectile.prefetch", "751", "ready"] = 1
            counts.update(("effect.hint", name, "new" if step == "first" else "known") for name in arrows)
        if step == "first":
            counts["bridge.effect_prefetch", "751", "returned"] = len(arrows)
            counts.update(("resource.model.prefetch", name, "") for name in arrows)
        result["bow-" + step] = counts
    return result


def motion_predictions():
    # Actor 751 turns, then corrects its position. 757 is readmitted under
    # the same gameplay ID. The two other actors remain stationary.
    result = {}
    for phase, steps in (("prime", 1), ("steady", 8), ("fractional", 30), ("resume", 1),
                         ("turn", 4), ("correct", 4), ("quantum", 1), ("quantum-repeat", 1), ("readmit", 1)):
        counts = Counter({("bridge.advance_world_scene", "", "returned"): steps})
        for actor in ("751", "752", "753", "757"):
            counts["bridge.actor_motion", actor, "returned"] = steps
            counts["motion.publish", actor, "submitted"] = steps
            changed = first = pose = 0
            # Starting from 16 ms, the fractional pattern is 16,17,17.
            step_only = 19 if phase == "fractional" else int(phase in ("prime", "resume", "quantum"))
            if actor == "751" and phase in ("turn", "correct", "quantum", "quantum-repeat"):
                changed = 1 if phase == "turn" else steps
                pose, step_only = steps, 0
            if actor == "757" and phase == "readmit":
                first = pose = 1
            counts["bridge.actor_pose", actor, "returned"] = pose
            counts["motion.input", actor, "first"] = first
            counts["motion.input", actor, "changed"] = changed
            counts["motion.input", actor, "step-only"] = step_only
            counts["motion.input", actor, "identical"] = steps - first - changed - step_only
            if phase in ("steady", "fractional"):
                # Each wizard has a separate robe playback owner.
                pieces = {"751": (0, 11), "757": (0, 10)}.get(actor, (0,))
                for op in ("bridge.request_animation", "bridge.animation_times", "bridge.callback.animation"):
                    counts[op, actor, "accepted" if op.endswith(".animation") else "returned"] = steps * len(pieces)
                for piece in pieces:
                    key = f"{actor}/{piece}"
                    counts["animation.arrival", key + ":startpause1", "follower" if piece else "primary"] = steps
                    site = "_auxiliary_clip" if piece else "_model_clip_length"
                    counts["animation.times", key + ":pause1", site] = steps
        result["motion-" + phase] = +counts
    for tick in range(4):
        result[f"swap-{tick}"] = Counter({("bridge.animation_times", "757", "returned"): 1,
                                         ("animation.times", "757/0:walk", "playback_state"): 1})
    return result


def extra_counts(db, name, label):
    if name.startswith("bow-"):
        ops = ("fixture.bow.tick", "projectile.prefetch", "effect.hint", "resource.model.prefetch", "bridge.effect_prefetch")
    elif name.startswith("motion-"):
        ops = ("motion.input", "motion.publish", "bridge.actor_motion", "bridge.actor_pose",
               "bridge.actor_wind", "bridge.advance_world_scene")
        if name in ("motion-steady", "motion-fractional"):
            ops += ("animation.arrival", "animation.times", "bridge.animation_times",
                    "bridge.request_animation", "bridge.callback.animation")
    elif name.startswith("swap-"):
        ops = ("animation.times", "bridge.animation_times")
    else:
        return Counter()
    counts = Counter()
    for op, entity, resource, site, result, count in db.execute("""
            SELECT op,entity,resource,site,result,count FROM events WHERE entity=? OR source=?""", (label, label)):
        if op not in ops:
            continue
        key = str(entity)
        if op in ("effect.hint", "resource.model.prefetch"):
            key = resource
        elif op == "bridge.advance_world_scene":
            key = ""
        elif op in ("animation.times", "animation.arrival"):
            key += "/" + resource
            if op == "animation.times" and result == "read":
                result = site.rsplit(":", 1)[-1]
        counts[op, key, result] += count
    return counts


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
            observed = extra_counts(db, name, label)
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
            for (op, _, result), count in observed.items():
                if op not in ("effect.pose", "fixture.light.sync", "motion.publish"):
                    totals[op + "." + result if op == "motion.input" else op] += count
            print(f"| {name} | " + (", ".join(f"{k} {v}" for k, v in sorted(totals.items())) or "0") + " |")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("effects", type=Path)
    parser.add_argument("lights", type=Path)
    parser.add_argument("--baseline", action="store_true", help="check 136ac38a with lamp and rig counters")
    parser.add_argument("--original", action="store_true", help="check 88596083 before the motion and bow fixtures")
    args = parser.parse_args()
    print("| Controlled update | Verified calls |\n| --- | --- |")
    try:
        effects, lights = predictions(args.baseline)
        if not args.baseline and not args.original:
            effects = {**bow_predictions(), **effects, **motion_predictions()}
        verify(args.effects, effects)
        verify(args.lights, lights)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
