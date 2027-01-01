"""Check per-owner CX calls for controlled actor, effect and light changes."""
import argparse
from collections import Counter
from pathlib import Path

from capture import capture, require


def predictions(baseline, effect_checks=False, control=False):
    # Four shields per wizard followed by one beam. Only a new anchor or
    # changed pose requires placement. The far endpoint can change alone.
    first, second = set(range(1, 5)), set(range(5, 9))
    both = first | second
    poses = {"initial": both, "steady": set(), "shields-idle": set(), "unrelated-chest": set(),
             "first-wizard": first, "second-and-chest": second,
             "both-wizards": both, "one-scale": {1}, "shields-shift": {2}, "shields-back": {2},
             "beam-initial": {9}, "beam-742": set(), "beam-757": set(), "beam-751": {9}}
    effects = {}
    for name, changed in poses.items():
        if name.startswith("shields-") and not effect_checks:
            continue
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
        if effect_checks:
            snapshots = serials if control else changed
            counts.update(("effect.attachment", str(i), "built") for i in snapshots)
        repeats = 32 if name == "shields-idle" else 1
        effects[name] = +Counter({key: n * repeats for key, n in counts.items()})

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


def idle_key(actor):
    return "animation.idle_retained", actor + "/pause1", "active"


def expect_idle(counts, actor, steps):
    # The two single-model controls can keep their live idle only after
    # the first regular observation. The wizards have separate robe runs.
    if actor not in ("752", "753"):
        return False
    counts[idle_key(actor)] = steps
    counts["bridge.actor_runs", actor, "returned"] = steps
    return True


def motion_predictions(with_fields, retain_idle=False, retain_robes=False):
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
                # Read every piece before handing playback back to gameplay.
                counts["bridge.actor_runs", actor, "returned"] = 15
            counts["bridge.actor_pose", actor, "returned"] = pose
            counts["motion.input", actor, "first"] = first
            counts["motion.input", actor, "changed"] = changed
            counts["motion.input", actor, "step-only"] = step_only
            counts["motion.input", actor, "identical"] = steps - first - changed - step_only
            if with_fields:
                # The shorter step also lands during the first wizard's correction.
                if phase in ("prime", "fractional", "resume", "quantum"):
                    counts["motion.field", actor + "/step_ms", "changed"] = 19 if phase == "fractional" else 1
                if actor == "751":
                    if phase == "turn":
                        counts["motion.field", "751/animation", "changed"] = 1
                    if phase == "correct":
                        counts["motion.field", "751/desired_x", "changed"] = 1
                    if phase in ("correct", "quantum", "quantum-repeat"):
                        counts["motion.field", "751/correction_ms", "changed"] = steps
            if retain_idle and phase not in ("prime", "readmit") and expect_idle(counts, actor, steps):
                continue
            # A robe and its body each require their own active native run.
            # Only 751 turns and corrects. Neither admission can use a receipt.
            if retain_robes and phase not in ("prime", "readmit") and (
                    actor == "757" or (actor == "751" and phase in ("steady", "fractional", "resume"))):
                counts[idle_key(actor)] = steps
                counts["bridge.actor_runs", actor, "returned"] = steps * 2
                continue
            if phase in ("prime", "steady", "fractional"):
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
    return result


def swap_predictions():
    result = {}
    for tick in range(4):
        result[f"swap-{tick}"] = Counter({("bridge.animation_times", "757", "returned"): 1,
                                         ("animation.times", "757/0:walk", "playback_state"): 1})
    return result


def look_predictions(previous):
    # Two observers share roster positions. Only 757 is within five metres.
    # Candidate 753 is closer, but null blocks the visible text record.
    end = str(0x7f000000)
    result = {}
    for name in ("numeric", "string", "shadow", "unmatched", "none"):
        counts = Counter()
        selected = {"shadow": "752", "none": end}.get(name, "753")
        for actor in ("751", "757"):
            counts["look.roster", actor + "/2", "search"] = 16
            counts["fixture.look", actor + "/" + (selected if actor == "757" else end), "selected"] = 16
        for candidate in ("752", "753"):
            counts["look.point", candidate, "read"] = 16
            for actor in ("751", "757"):
                counts["look.distance", actor + "/" + candidate, "tested"] = 16
            if name == "none":
                continue
            missing = name == "unmatched" and candidate == "753"
            key = "757/" + candidate
            counts["look.visibility", key, "number"] = 32 if previous and not missing else 16
            if previous or missing or name == "string":
                counts["look.visibility", key, "string"] = 32 if previous and name == "string" else 16
        result["look-" + name] = counts
    return result


def walk_predictions(before_walk, retain_idle=False, native_motion=False):
    result = {}
    for phase, steps in (("one", 16), ("join", 1), ("two", 16)):
        counts = Counter({("bridge.advance_world_scene", "", "returned"): steps})
        for actor, robe in (("751", 11), ("752", 0), ("753", 0), ("757", 10)):
            # 751 is still correcting position in the first window. Both
            # wizards publish poses, even before the second walk begins.
            correcting = actor == "751" and phase == "one"
            joining = actor == "751" and phase == "join"
            # Native settlement bypasses the script callback for stationary
            # rows only. Both paths still publish every motion input below.
            if robe or not native_motion:
                counts["motion.update", actor, "changed" if robe else "unchanged"] = steps
            counts["motion.input", actor, "changed" if robe else "identical"] = steps
            counts["motion.publish", actor, "submitted"] = steps
            counts["bridge.actor_motion", actor, "returned"] = steps
            counts["pose.apply", actor, "changed" if robe else "skipped"] = steps
            counts["pose.publish", actor, "submitted" if robe else "skipped"] = steps
            if robe:
                counts["bridge.actor_pose", actor, "returned"] = steps
                if not correcting:
                    counts["motion.field", actor + "/desired_y", "changed"] = steps
                    # 757 reaches constant speed seven steps before the end.
                    counts["motion.field", actor + "/speed_factor", "changed"] = steps - (7 if actor == "757" and phase == "two" else 0)
            if actor == "751":
                counts["motion.field", "751/correction_ms", "changed"] = 6 if phase == "two" else steps
                if joining:
                    counts["motion.field", "751/animation", "changed"] = 1
                    counts["motion.field", "751/waypoints", "changed"] = 1

            if retain_idle and expect_idle(counts, actor, steps):
                continue
            # Both models report each footstep. Only the primary consumes it.
            feet = 2 if correcting or (actor == "757" and phase == "two") else 0
            pieces = (0, robe) if robe else (0,)
            requests = 0 if correcting else steps * len(pieces)
            counts["bridge.callback.animation", actor, "accepted"] = requests + (feet + int(joining)) * len(pieces)
            if feet:
                counts["animation.callback", actor + "/0:snd_footstep", "consumed"] = feet
                counts["bridge.actor_footstep", actor, "returned"] = feet
            clip = "walk" if robe else "pause1"
            for piece in pieces:
                key = f"{actor}/{piece}:"
                role = "follower" if piece else "primary"
                if feet:
                    counts["animation.arrival", key + "snd_footstep", role] = feet
                if joining:
                    counts["animation.arrival", key + "donepauseturn", role] = 1
                if not correcting:
                    counts["animation.arrival", key + "start" + clip, role] = steps
                    counts["animation.request", key + clip, "submitted"] = steps
            if correcting:
                continue
            counts["bridge.request_animation", actor + "/" + clip, "returned"] = requests
            # The gait read can serve an existing walk, but not a clip change.
            reuse = robe and not joining and not before_walk
            counts["bridge.animation_times", actor, "returned"] = requests + (steps if robe and not reuse else 0)
            if robe:
                counts["animation.gait", actor + "/2", "read"] = steps
                counts["animation.times", actor + "/0:walk", "primary_clip_length"] = steps
                counts["animation.times", f"{actor}/{robe}:walk", "_auxiliary_clip"] = steps
            if reuse:
                counts["animation.clip_reuse", actor + "/2", "primary"] = steps
            else:
                counts["animation.times", actor + "/0:" + clip, "_model_clip_length"] = steps
            # 757 settles at a constant rate for the last seven ticks.
            repeats = 7 if actor == "757" and phase == "two" else 0
            playback = ("2:clip" if joining else "2:rate") if robe else "0:repeat"
            counts["animation.playback", actor + "/" + playback, "applied"] = steps - repeats
            if repeats:
                counts["animation.playback", actor + "/2:repeat", "applied"] = repeats
        result["walk-" + phase] = counts
    # A separate pose evaluation on a different side must always revalidate.
    result["walk-side"] = Counter({
        ("pose.apply", "757", "unchanged"): 1,
        ("animation.gait", "757/2", "read"): 1,
        ("animation.times", "757/0:walk", "primary_clip_length"): 1,
        ("animation.times", "757/0:walk", "_model_clip_length"): 1,
        ("animation.times", "757/10:walk", "_auxiliary_clip"): 1,
        ("bridge.animation_times", "757", "returned"): 3,
        ("animation.playback", "757/2:repeat", "applied"): 1,
        ("animation.request", "757/0:walk", "submitted"): 1,
        ("animation.request", "757/10:walk", "submitted"): 1,
        ("bridge.request_animation", "757/walk", "returned"): 2,
        ("animation.arrival", "757/0:startwalk", "primary"): 1,
        ("animation.arrival", "757/10:startwalk", "follower"): 1,
        ("bridge.callback.animation", "757", "accepted"): 2,
    })
    return result


def delta_predictions(before):
    result = {}
    # Only the second and later consecutive uses of the same acknowledged
    # list can skip scanning. A plain mutable call also clears the proof.
    for stage in ("prime", "repeat", "replace", "mutate", "restore"):
        n = 32 if stage == "repeat" else 1
        reuse = not before and stage == "repeat"
        counts = Counter({("fixture.header", "", "sent"): n,
                          ("lamp.area", "", "reused" if reuse else "scanned"): n})
        if not reuse:
            for lamp in range(10000, 10048):
                counts["lamp.area_row", str(lamp), "visited"] = n
        result["delta-lamps-" + stage] = counts

    # Both walkers have a garment. The two idle actors have one model each.
    # Admission has already seeded all four model keys via receive_delta.
    for stage, n in (("prime", 1), ("stable", 16), ("quiet", 1)):
        counts = Counter({("delta.perception", "751", "observed"): n})
        for actor, robe in (("751", 11), ("752", None), ("753", None), ("757", 10)):
            if before or stage == "quiet":
                counts["delta.prior_key", actor, "read"] = n
            counts["delta.row", actor, "received"] = n
            counts["delta.model_key", actor, "hashed" if before else "reused"] = n
            counts["delta.combat", actor, "synced"] = n
            counts["delta.notify", actor, "emitted"] = n
            counts["pose.apply", actor, "unchanged"] = n
            clip = "walk" if robe else "pause1"
            for slot in ([0, robe] if robe else [0]):
                part = f"{actor}/{slot}:"
                site = "_auxiliary_clip" if slot else ("primary_clip_length" if robe else "_model_clip_length")
                counts["animation.times", part + clip, site] = n
                counts["animation.request", part + clip, "submitted"] = n
                counts["animation.arrival", part + "start" + clip, "follower" if slot else "primary"] = n
                counts["bridge.animation_times", actor, "returned"] += n
                counts["bridge.request_animation", actor + "/" + clip, "returned"] += n
                counts["bridge.callback.animation", actor, "accepted"] += n
        result["delta-" + stage] = counts

    # New actor, rename, equipment, nested edit, lifetime, re-add after removal.
    invalidation = Counter({("delta.row", "758", "received"): 6,
                            ("delta.model_key", "758", "hashed"): 6 if before else 5,
                            ("delta.perception", "751", "observed"): 8})
    if before:
        invalidation["delta.prior_key", "758", "read"] = 6
    else:
        invalidation["delta.model_key", "758", "reused"] = 1
    result["delta-invalidate"] = invalidation
    return result


# Raw lifecycle consumers are optional. Every issued request reaches CX.
POSE_OPS = ("pose.scale", "pose.cast", "pose.special", "pose.equipment", "animation.ensure", "animation.pivot",
            "animation.validate", "animation.recipient", "animation.serial", "animation.normalize",
            "animation.replacement_serial")


def pose_predictions(counts, before, ticks=1, listeners=(), walkers_only=False):
    for actor, robe in (("751", 11), ("752", 0), ("753", 0), ("757", 10)):
        if walkers_only and not robe:
            continue
        counts["pose.scale", actor, "absent"] = ticks
        for op in ("pose.cast", "pose.special", "pose.equipment"):
            counts[op, actor, "observed"] = ticks
        counts["animation.ensure", actor, "ready"] = ticks
        counts["animation.pivot", actor, "checked"] = ticks
        if counts[idle_key(actor)]:
            continue
        counts["animation.validate", actor, "gait" if robe else "lookup"] = ticks
        if before and robe:
            counts["animation.replacement_serial", actor + "/0", "read"] = ticks
        for slot in ([0, robe] if robe else [0]):
            key = f"{actor}/{slot}"
            counts["animation.recipient", key, "read"] = ticks
            if before:
                counts["animation.recipient", key, "rechecked"] = ticks
            if before or actor in listeners:
                counts["animation.serial", key, "read"] = ticks
                if not slot:
                    counts["animation.normalize", key, "lowercase"] = ticks


def actor_predictions(effects, before):
    pose_predictions(effects["delta-stable"], before, 16)
    walk = effects["walk-two"]
    pose_predictions(walk, before, 16)
    walk["actor.advance", "", "advanced"] = 16
    # 757 has two authored footfalls, each with a separate robe arrival.
    # Unlike start/loop these must still go through gameplay cue selection.
    for slot in (0, 10):
        key = f"757/{slot}"
        walk["animation.recipient", key, "read"] += 2
        if before:
            walk["animation.recipient", key, "rechecked"] += 2
        walk["animation.serial", key, "read"] += 2
        if not slot:
            walk["animation.normalize", key, "lowercase"] += 2
    ids = ("751", "752", "753", "757")
    for actor in ids:
        for op, outcome in (("actor.placement", "current"), ("actor.wind", "unchanged"), ("actor.colours", "checked")):
            walk[op, actor, outcome] = 16

    for stage, listeners in (("listener", ("751",)), ("detached", ())):
        counts = Counter()
        pose_predictions(counts, before, listeners=listeners, walkers_only=True)
        for actor, robe in (("751", 11), ("757", 10)):
            counts["bridge.request_animation", actor + "/walk", "returned"] = 2
            counts["bridge.callback.animation", actor, "accepted"] = 2
            for slot in (0, robe):
                key = f"{actor}/{slot}"
                counts["animation.request", key + ":walk", "submitted"] = 1
                counts["animation.arrival", key + ":startwalk", "follower" if slot else "primary"] = 1
                if actor in listeners:
                    counts["animation.callback", key + ":startwalk", "consumed"] = 1
        effects["callback-" + stage] = counts

    # Check queries independently of changes to native state, including
    # disabling the previous player and missing visibility on a retired model.
    enabled = set()
    for stage, player, selected, repeats in (
            ("player", "751", {"751"}, 16), ("handoff", "757", {"757"}, 1),
            ("paused", "757", set(), 1), ("visible", None, {"751", "757"}, 1),
            ("steady", None, {"751", "757"}, 4), ("unloaded", None, {"757"}, 1),
            ("off", None, set(), 1)):
        counts = Counter()
        for actor in ids:
            changed = actor in (enabled ^ selected)
            if changed:
                counts["actor.wind", actor, "enabled" if actor in selected else "disabled"] = 1
                counts["bridge.actor_wind", actor, "returned"] = 1
            if repeats > changed:
                counts["actor.wind", actor, "unchanged"] = repeats - changed
            if stage == "off" or (not before and player and actor != player):
                continue
            counts["wind.query", actor, "unloaded"] = repeats
            if stage == "unloaded" and actor == "751":
                continue
            counts["wind.query", actor, "client"] = repeats
            counts["fixture.wind_mode", actor, "called"] = repeats
            if not player:
                counts["wind.query", actor, "visibility"] = repeats
        effects["wind-" + stage] = counts
        enabled = selected

    counts = Counter()
    for actor in ("751", "757"):
        counts["fixture.projection", actor, "projected"] = 16
        counts["motion.support", actor, "applied"] = 16
        for field in ("definition", "width", "height", "tiles"):
            per_probe = (3 if field == "tiles" else 2) if before else 1
            counts["motion.tile_read", actor + "/" + field, "read"] = 16 * per_probe
    effects["floor-shared"] = counts


PROGRAM_STAGES = ("alpha-steady", "alpha-pulse", "color-cycle")


def program_predictions(effects, control):
    # Four simultaneous durations. The first two share the passive path,
    # the third is a callback boundary, and the fourth needs a new proof.
    active = "1/fx:3:v:2"
    for name in PROGRAM_STAGES:
        counts = Counter()
        for i in (1, 3, 4):
            counts["effect.duration", f"1/fx:{i}:v:{i-1}", "applied"] = 32
        counts["effect.passive", "1/fx:2:v:1", "applied"] = 32
        if control:
            counts["effect.passive", active, "skipped"] = 32
        write = "effect.color_write" if name == "color-cycle" else "effect.alpha_write"
        counts[write, active, "accepted"] = 32
        if name == "alpha-pulse" or (name == "alpha-steady" and control):
            counts["effect.alpha_word", active, "decoded"] = 32
        if name == "alpha-steady" and control:
            counts["effect.alpha_word", active, "encoded"] = 32
        effects[name] = counts


def rig_predictions(effects, control):
    def reads(name, actor, dispatch, length, primary):
        if effects[name][idle_key(actor)]:
            return
        # The old nested clip_name call repeated both has and the subscript.
        for site, calls, probes in (("dispatch", dispatch, 4), ("length", length, 4), ("primary", primary, 3)):
            if calls:
                effects[name]["animation.rig_read", actor + "/" + site, "read"] = calls * (probes if control else 1)

    for actor in ("751", "752", "753", "757"):
        walker = actor in ("751", "757")
        for phase in ("prime", "steady", "fractional", "resume", "turn", "correct", "quantum", "quantum-repeat"):
            name = "motion-" + phase
            ticks = effects[name]["bridge.actor_motion", actor, "returned"]
            if actor == "751" and phase == "turn":
                # Turn preparation reads the length once before dispatch.
                reads(name, actor, 2, 3, 0)
            elif actor != "751" or phase not in ("correct", "quantum", "quantum-repeat"):
                reads(name, actor, ticks, ticks, 0)
        for phase, ticks in (("one", 16), ("join", 1), ("two", 16)):
            if phase == "one" and actor == "751":
                continue  # correction is still in progress
            joining = actor == "751" and phase == "join"
            reads("walk-" + phase, actor, ticks, ticks if joining or not walker else 0, ticks if walker else 0)
        for phase, ticks in (("prime", 1), ("stable", 16), ("quiet", 1)):
            reads("delta-" + phase, actor, ticks, 0 if walker else ticks, ticks if walker else 0)
        if walker:
            for phase in ("listener", "detached"):
                reads("callback-" + phase, actor, 1, 0, 1)
    reads("walk-side", "757", 1, 1, 1)


def crowd_predictions(control, reuse_owners=False):
    expected = {}
    actors = 48
    for phase, ticks in (("bound", 16), ("alias", 4), ("queued", 4), ("replace", 3), ("restored", 4)):
        counts = Counter()
        if control or phase == "replace":
            counts["effect.order", str(actors * 3), "built"] = ticks if control else 1
        if phase == "replace":
            # The three new IDs replace the previous three at the same size.
            # They enter in two batches and must each take one first step.
            for i, visual in enumerate((0, 1, 3)):
                counts["effect.advance", f"1/fx:{145+i}:v:{visual}", "applied"] = 1
        else:
            queued = phase == "queued"
            if queued:
                counts["effect.owner", "71/desired", "read"] = ticks
            for actor in range(1, actors + 1):
                prefix = f"{actor}/"
                counts["effect.owner", prefix + "desired", "read"] = ticks * (2 if control or queued else 1)
                counts["effect.owner", prefix + "nativeLifetime", "read"] = ticks * (3 if control else 2 if queued else 1)
                # The settled record walk covers the passive clocks. Queued
                # events still require fresh evidence for each lead.
                reads = ticks if reuse_owners and not queued else ticks * 2
                counts["effect.input", prefix + "clientKnownLifetime", "read"] = reads
                if control or (phase != "bound" and actor % 2 == 0):
                    counts["effect.input", prefix + "disclosureLifetime", "read"] = reads
                base = 145 if phase == "restored" and actor == 1 else (actor - 1) * 3 + 1
                for index, visual in enumerate((0, 1, 3)):
                    op = "effect.duration" if index == 0 else "effect.passive"
                    counts[op, prefix + f"fx:{base+index}:v:{visual}", "applied"] = ticks
        expected["crowd-" + phase] = counts

    for phase, n in (("self", 8), ("pair", 8), ("names", 1), ("members", 1), ("mutable", 4), ("rebind", 1)):
        source = "762" if phase == "pair" else "761"
        counts = Counter({("fixture.parts", "761/" + source, "prepared"): n})
        if control or phase == "mutable":
            for actor in ("761", source):
                counts["effect.part_list", actor + "/0", "copied"] += n
        else:
            for actor in {"761", source}:
                counts["effect.part_list", actor + "/0", "indexed"] = n
        if control and phase == "pair":
            for actor in ("761", "762"):
                counts["rig.part_index", actor + "/0", "built"] = 1
        elif not control and phase != "mutable":
            counts["rig.part_index", source + "/0", "built"] = 1
        expected["parts-" + phase] = counts

    expected.update(alpha_predictions("alpha-", direct=not control))
    return expected


def alpha_predictions(prefix, *, direct):
    expected = {}
    active = "1/fx:3:v:2"
    for phase, calls in (("owner", 32), ("nested", 2), ("first-touch", 1), ("custom-layer", 1),
                         ("changed", 2), ("custom", 2)):
        writes = calls - int(phase == "custom")
        counts = Counter({("effect.alpha_write", active, "accepted"): writes})
        if not direct or phase not in ("owner", "nested"):
            counts["effect.alpha_indices", active, "selected"] = calls
            counts["effect.alpha_recheck", active + ":before", "current"] = writes
        if phase in ("changed", "custom"):
            counts["effect.alpha_recheck", active + ":after", "current"] = 1
            when = "before" if phase == "custom" else "after"
            counts["effect.alpha_recheck", active + ":" + when, "changed"] = 1
        expected[prefix + phase] = counts
    return expected


def position_predictions(audio_control=False, reuse_owners=False):
    stages = {}
    for case in ("grouped", "interleaved", "moving", "writer"):
        counts = Counter()
        writer = case == "writer"
        ticks = 1 if writer else 8
        for actor in range(1, 2 if writer else 33):
            # One settled walk. Custom callbacks force four ordinary
            # validations and end reuse before the three later attempts.
            leads = 4 if case == "interleaved" else 1
            reads = (8 if reuse_owners else 9) if writer else ticks * (1 if reuse_owners else 1 + leads)
            counts["effect.input", f"{actor}/clientKnownLifetime", "read"] = reads
        for i in range(4 if writer else 128):
            owner = 1 + (i % 32 if case == "interleaved" else i // 4)
            key = f"{owner}/voice:{i + 1}"
            counts["effect.position_write", key, "written"] = ticks
            if audio_control:
                for op in ("audio.visit", "audio.tick"):
                    counts[op, f"voice:{i + 1}", "checked"] = ticks
            if writer or case == "interleaved" or i % 4 == 0:
                counts["effect.position_prepare", key, "prepared"] = ticks
        stages["position-" + case] = counts
    return stages


def extra_counts(db, name, label, actor_checks):
    if name == "crowd-replace":
        ops = ("effect.order", "effect.advance")
    elif name.startswith("crowd-"):
        ops = ("effect.order", "effect.owner", "effect.input", "effect.duration", "effect.passive",
               "effect.advance", "effect.release", "effect.start")
    elif name.startswith("position-"):
        ops = ("effect.position_prepare", "effect.position_write", "audio.visit", "audio.tick", "effect.input")
    elif name.startswith("parts-"):
        ops = ("effect.part_list", "rig.part_index", "fixture.parts")
    elif name.startswith("alpha-") and name not in PROGRAM_STAGES:
        ops = ("effect.alpha_indices", "effect.alpha_recheck", "effect.alpha_write", "effect.alpha_word")
    elif name in PROGRAM_STAGES:
        ops = ("effect.duration", "effect.passive", "effect.alpha_word", "effect.alpha_write",
               "effect.color_write", "effect.advance", "effect.start", "effect.release")
    elif name.startswith("bow-"):
        ops = ("fixture.bow.tick", "projectile.prefetch", "effect.hint", "resource.model.prefetch", "bridge.effect_prefetch")
    elif name.startswith("motion-"):
        ops = ("motion.input", "motion.field", "motion.publish", "bridge.actor_motion", "bridge.actor_pose",
               "bridge.actor_wind", "bridge.advance_world_scene")
        if name in ("motion-prime", "motion-steady", "motion-fractional"):
            ops += ("animation.arrival", "animation.times", "bridge.animation_times",
                    "bridge.request_animation", "bridge.callback.animation")
    elif name.startswith("swap-"):
        ops = ("animation.times", "bridge.animation_times")
    elif name.startswith("look-"):
        ops = ("look.roster", "look.point", "look.distance", "look.visibility", "fixture.look")
    elif name.startswith("callback-"):
        ops = POSE_OPS + ("animation.request", "animation.arrival", "animation.callback",
                          "bridge.request_animation", "bridge.callback.animation")
    elif name.startswith("wind-"):
        ops = ("wind.query", "fixture.wind_mode", "actor.wind", "bridge.actor_wind")
    elif name == "floor-shared":
        ops = ("fixture.projection", "motion.support", "motion.tile_read")
    elif name.startswith("delta-"):
        ops = ("fixture.header", "lamp.area", "lamp.area_row", "delta.row", "delta.model_key", "delta.prior_key",
               "delta.combat", "delta.notify", "delta.perception", "pose.apply", "animation.request",
               "animation.arrival", "animation.times", "bridge.animation_times", "bridge.request_animation",
               "bridge.callback.animation")
    elif name.startswith("walk-"):
        ops = ("motion.update", "motion.input", "motion.field", "motion.publish", "pose.apply", "pose.publish",
               "bridge.actor_motion", "bridge.actor_pose", "bridge.actor_wind", "bridge.advance_world_scene",
               "animation.times", "animation.clip_reuse", "animation.gait", "animation.playback",
               "animation.request", "animation.arrival", "animation.callback", "bridge.actor_footstep",
               "bridge.animation_times", "bridge.request_animation", "bridge.callback.animation")
    else:
        return Counter()
    if name.startswith(("walk-", "motion-", "delta-", "callback-")):
        ops += ("animation.rig_read", "animation.idle_retained", "bridge.actor_runs")
    if actor_checks and name in ("walk-two", "delta-stable"):
        ops += POSE_OPS
        if name == "walk-two":
            ops += ("actor.advance", "actor.placement", "actor.wind", "actor.colours")
    counts = Counter()
    for op, entity, resource, site, result, count in db.execute("""
            SELECT op,entity,resource,site,result,count FROM events WHERE entity=? OR source=?""", (label, label)):
        if op not in ops:
            continue
        key = str(entity)
        if op in ("effect.order", "audio.visit", "audio.tick"):
            key = resource
        elif name in PROGRAM_STAGES or name.startswith(("parts-", "crowd-", "alpha-", "position-")) or op == "animation.rig_read":
            key += "/" + resource
        elif op in ("effect.hint", "resource.model.prefetch"):
            key = resource
        elif op in ("bridge.advance_world_scene", "actor.advance", "fixture.header", "lamp.area"):
            key = ""
        elif op in ("animation.request", "animation.callback"):
            # Ignore the session-local model handle, retain the slot and clip/event.
            key += "/" + resource.partition(":")[2]
        elif op in ("animation.recipient", "animation.serial", "animation.normalize", "animation.replacement_serial",
                    "motion.tile_read", "look.roster", "look.distance", "look.visibility", "fixture.look", "motion.field"):
            key += "/" + resource
        elif op in ("animation.times", "animation.arrival", "animation.clip_reuse", "animation.gait",
                    "animation.playback", "animation.idle_retained") or (op == "bridge.request_animation" and
                                              name.startswith(("walk-", "delta-", "callback-"))):
            key += "/" + resource
            if op == "animation.times" and result == "read":
                result = site.rsplit(":", 1)[-1]
        counts[op, key, result] += count
    return counts


def verify(path, expected, motion_mode=None):
    with capture(path) as (db, info):
        require(info["header"]["mode"] == "counters" and info["closed"] and not info["truncated"]
                and not info["frameLosses"] and not info["endLosses"], f"{path}: incomplete counters")
        phases = list(db.execute("SELECT resource,entity,result,count FROM events WHERE op='fixture.update' ORDER BY id"))
        require([r[0] for r in phases] == list(expected), f"{path}: missing or unexpected updates")
        # Older script captures predate the marker. Never infer native
        # settlement from the absence of per-actor script callbacks.
        markers = Counter(tuple(r) for r in db.execute(
            "SELECT entity,resource,result,count FROM events WHERE op='fixture.motion_batch'"))
        if motion_mode or markers:
            wanted = Counter((label, motion_mode or "script", "active", 1)
                             for name, label, _, _ in phases if name in ("walk-one", "walk-join", "walk-two"))
            require(markers == wanted, f"{path}: motion batch missing {wanted - markers}, extra {markers - wanted}")
        for name, label, outcome, n in phases:
            require((outcome, n) == ("checked", 1), f"{name}: update failed or repeated")
            # A call with its own subject inherits the marker as source.
            # A call without one inherits the marker as subject.
            observed = extra_counts(db, name, label, "floor-shared" in expected)
            for op, entity, resource, result, count in db.execute("""
                SELECT op,entity,resource,result,count FROM events WHERE (entity=? OR source=?)
                AND op IN ('effect.pose','effect.attachment','effect.anchor_scan','bridge.effect_pose','bridge.effect_reference','lamp.definition',
                           'lamp.plan','bridge.light','bridge.unlight','fixture.light.sync','bridge.view_light',
                           'bridge.blind_lights','bridge.remove_view_light')""", (label, label)):
                key = str(entity) if op in ("lamp.plan", "bridge.light", "bridge.unlight", "bridge.view_light") else resource
                observed[op, key, result] += count
            wanted = expected[name]
            require(observed == wanted, f"{name}: missing {wanted - observed}, extra {observed - wanted}")
            totals = Counter()
            for (op, _, result), count in observed.items():
                if op not in ("effect.pose", "fixture.light.sync", "motion.publish"):
                    totals[op + "." + result if op in ("motion.input", "delta.model_key", "lamp.area") else op] += count
            print(f"| {name} | " + (", ".join(f"{k} {v}" for k, v in sorted(totals.items())) or "0") + " |")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("effects", type=Path)
    parser.add_argument("lights", type=Path)
    parser.add_argument("crowd", type=Path, nargs="?", help="separate crowded owner and rig capture")
    parser.add_argument("positions", type=Path, nargs="?", help="separate voice ownership and conversion capture")
    parser.add_argument("--native-motion", action="store_true", help="require the marked native motion batch for walk stages")
    version = parser.add_mutually_exclusive_group()
    version.add_argument("--baseline", action="store_true", help="check 136ac38a with lamp and rig counters")
    version.add_argument("--original", action="store_true", help="check 88596083 before the motion and bow fixtures")
    version.add_argument("--before-expansion", action="store_true", help="check the 43 updates at 359b5f12")
    version.add_argument("--before-walk", action="store_true", help="check the expanded fixture before clip and visibility changes")
    version.add_argument("--prior", action="store_true", help="check the 52 updates at f314d057")
    version.add_argument("--before-delta", action="store_true", help="check the expanded fixture before delta optimizations")
    version.add_argument("--before-actors", action="store_true", help="check the instrumented actor and floor control")
    version.add_argument("--before-poses", action="store_true", help="check the 61 updates at 6fbf3018")
    version.add_argument("--before-effects", action="store_true", help="check the 71 updates at 0a3ab797")
    version.add_argument("--effect-control", action="store_true", help="check the instrumented shield and program control")
    version.add_argument("--before-crowd", action="store_true", help="check the 77 updates at a381981d")
    version.add_argument("--crowd-control", action="store_true", help="check the instrumented 94-stage control")
    version.add_argument("--before-idle", action="store_true", help="check the 94 stages before idle retention")
    version.add_argument("--before-live-alpha", action="store_true", help="check 94 stages with idle retention and only the base alpha fixture")
    version.add_argument("--alpha-control", action="store_true", help="check 106 stages before the live world alpha change")
    version.add_argument("--before-robe", action="store_true", help="check the 110 stages at f0cbb0b8")
    version.add_argument("--before-owner", action="store_true", help="check robe retention before passive owner reuse")
    parser.add_argument("--audio-control", action="store_true", help="expect a scan and tick per blank voice in the instrumented control")
    args = parser.parse_args()
    print("| Controlled update | Verified calls |\n| --- | --- |")
    try:
        effect_checks = not (args.baseline or args.original or args.before_expansion or args.before_walk
                             or args.prior or args.before_delta or args.before_actors or args.before_poses
                             or args.before_effects)
        crowd_checks = effect_checks and not (args.before_effects or args.effect_control or args.before_crowd)
        retain_idle = crowd_checks and not (args.crowd_control or args.before_idle)
        retain_robes = retain_idle and not (args.before_live_alpha or args.alpha_control or args.before_robe)
        reuse_owners = retain_robes and not args.before_owner
        require(not args.audio_control or args.positions, "audio control requires the position fixture")
        require(not args.native_motion or crowd_checks, "Native motion requires the marked 94-stage fixture")
        effects, lights = predictions(args.baseline, effect_checks, args.effect_control)
        if not args.baseline and not args.original:
            effects = {**bow_predictions(), **effects, **motion_predictions(not args.before_expansion, retain_idle, retain_robes)}
            if not args.before_expansion:
                effects.update(look_predictions(args.before_walk))
            effects.update(swap_predictions())
            if not args.before_expansion:
                effects.update(walk_predictions(args.before_walk, retain_idle, args.native_motion))
                if not args.before_walk and not args.prior:
                    effects.update(delta_predictions(args.before_delta))
                    if not args.before_delta and not args.before_poses:
                        actor_predictions(effects, args.before_actors)
        if effect_checks:
            program_predictions(effects, args.effect_control)
        require(crowd_checks == bool(args.crowd), "Supply the third capture for the current suite or select a historical version")
        if crowd_checks:
            rig_predictions(effects, args.crowd_control)
        motion_mode = "kernel" if args.native_motion else "script" if retain_idle else None
        verify(args.effects, effects, motion_mode)
        verify(args.lights, lights)
        if crowd_checks:
            crowd = crowd_predictions(args.crowd_control, reuse_owners)
            if retain_idle and not args.before_live_alpha:
                crowd.update(alpha_predictions("alpha-live-", direct=not args.alpha_control))
                crowd.update(alpha_predictions("alpha-subclass-", direct=False))
            verify(args.crowd, crowd)
        require(bool(args.positions) == (retain_idle and not args.before_live_alpha and not args.alpha_control),
                "Supply the separate position capture for the current suite only")
        if args.positions:
            verify(args.positions, position_predictions(args.audio_control, reuse_owners))
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
