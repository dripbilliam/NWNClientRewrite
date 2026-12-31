"""Compare single ice publications with normal effect startup in both cache orders."""
import argparse
from collections import Counter
from pathlib import Path

from capture import capture, require

ICE = "vdu_tex_ice"
# Test-only source labels assigned by ice_lookup_check.gd, never player IDs.
GUARDS = [311, 312, 411, 511, 512]
PASSES = {111: 751, 121: 757, 211: 751, 212: 751, 221: 757, 222: 757, **dict.fromkeys(GUARDS, 751)}
PATHS = {1: "Single", 2: "Normal", 3: "Intervening restore", 4: "Later reattach", 5: "Readmission"}
FIELDS = ("publish", "bridge", "replace", "material", "txi", "format", "location")


def predict(inputs, phase, cold, baseline=False, per_piece=False):
    # Both gameplay callbacks survive. Only an uninterrupted initial
    # attachment can use the successful placement's native submission.
    if phase in (212, 222) and not baseline:
        return (1, 0, 0, 0, 0, 0, 0)
    # One call per independent root. CX traverses its admitted grafts.
    # One cold offer resolves the material and TXI, tests four formats and
    # locates the winning TGA. Already-overridden slots revalidate their
    # source independently. They share the cached negative material result.
    # 312 follows a restore. 512 follows a model readmission which itself
    # replays the active effect, so the same override is already installed.
    checks = inputs["visible"] + inputs["hidden"] if phase in (212, 222, 411, 512) else 0
    resolutions = checks + int(cold)
    calls = inputs["owner"] + (inputs["graft"] if baseline or per_piece else 0)
    return (1, calls, inputs["owner"],
            int(cold), resolutions, 4 * resolutions, resolutions)


def read_trial(path, baseline=False, per_piece=False):
    with capture(path) as (db, info):
        header = info["header"]
        require(header["mode"] == "counters" and info["closed"] and not info["truncated"]
                and not info["frameLosses"] and not info["endLosses"], f"{path}: incomplete counters")
        inputs = {}
        for actor in (751, 757):
            inputs[actor] = dict(db.execute("""
                SELECT result, sum(count) FROM events WHERE op IN ('fixture.input','fixture.slot')
                AND entity=? GROUP BY result""", (actor,)))
            require(set(inputs[actor]) == {"owner","graft","visible","hidden"}, f"missing model census for {actor}")
        phases = [row[0] for row in db.execute("SELECT source FROM events WHERE op='fixture.publish' ORDER BY id")]
        guards = [] if baseline else GUARDS
        require(phases in ([111,121,211,212,221,222] + guards, [211,212,221,222,111,121] + guards),
                f"unexpected publication order {phases}")
        rows = []
        for phase in phases:
            actor = PASSES[phase]
            expected = predict(inputs[actor], phase, phase == phases[0], baseline, per_piece)
            obs = Counter()
            for e in db.execute("SELECT * FROM events WHERE source=?", (phase,)):
                op, result, n = e["op"], e["result"], e["count"]
                if op == "bridge.replace_actor_texture":
                    require(e["entity"] == actor and result == "returned", "bad bridge receipt")
                    obs["bridge"] += n
                if e["resource"] != ICE:
                    continue
                require(e["entity"] == actor and e["life"] == actor, "unexpected subject or lifetime")
                if op == "fixture.publish":
                    obs["publish"] += n
                elif op == "resource.texture.program":
                    obs["replace"] += n
                elif op == "resource.catalog.delivery":
                    require(result == "missing" and e["value"] in (2072, 2022), "unexpected ice sidecar")
                    obs["material" if e["value"] == 2072 else "txi"] += n
                elif op == "resource.catalog.kind":
                    obs["format"] += n
                elif op == "resource.file.location":
                    require((result,e["value"]) in (("missing",2022), ("found",3)), "unexpected ice location")
                    obs["txi" if result == "missing" else "location"] += n
            # Count receipts OR requests. Counting both would double every
            # catalog delivery and file location.
            actual = tuple(obs[k] for k in FIELDS)
            rows.append((phase, actor, expected, actual))
        return header, inputs, rows


def report(trials):
    require(len({h["session"] for h, _, _ in trials}) == 2 and
            len({h["build"] for h, _, _ in trials}) == 1, "need two sessions of the same build")
    require({rows[0][0] for _, _, rows in trials} == {111,211}, "need both cache orders")
    require(trials[0][1] == trials[1][1], "actor models changed between runs")
    out = ["# Two actors sharing ice", "", "The control publishes once per actor. The normal effect runs placement and attachment. "
           "Both paths check the installed CX texture on both actors and restore their appearances.", "",
           "| Cache | Single publication | Expected from current lifecycle | Observed | Extra vs single |",
           "| --- | ---: | ---: | ---: | ---: |"]
    totals = {}
    details = []
    passed = True
    for header, census, rows in trials:
        cold_order = rows[0][0] // 100
        details.extend(["", "## " + ("Control first" if cold_order == 1 else "Normal effect first"),
                        "", "Session `" + header["session"] + "`", "",
                        "Cells show predicted / observed. The last four columns count catalog calls.", "",
                        "| Path | Actor | Pass | Publications | Bridge calls | CX replacements | MTR | TXI | Formats | TGA locations |",
                        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"])
        for phase, actor, expected, actual in rows:
            branch = phase // 100
            cache = "Cold" if branch == cold_order else "Warm"
            key = cache, branch
            pred, seen = totals.get(key, (0,0))
            totals[key] = pred + sum(expected[3:]), seen + sum(actual[3:])
            passed &= actual == expected
            cells = [PATHS[branch], str(actor), str(phase % 10)]
            cells += [f"{a} / {b}" for a,b in zip(expected,actual)]
            details.append("| " + " | ".join(cells) + " |")
    for cache in ("Cold", "Warm"):
        _, control = totals[cache, 1]
        prediction, actual = totals[cache, 2]
        out.append(f"| {cache} | {control} | {prediction} | {actual} | {actual-control:+} |")
    out.extend(["", "## Model inputs", ""])
    for actor, slots in census.items():
        out.append(f"- Actor {actor} has {slots['owner']} independent roots and {slots['graft']} grafts. "
                   f"{slots['visible']} renderable and {slots['hidden']} other meshes each receive a diffuse slot check.")
    out.extend(["", "The totals cover only the initial pairs. The first application shares one texture. "
                "Reapplying it to an already-bound slot triggers a TXI query, four format probes and a "
                "location request. These are catalog operations. "
                "They do not establish physical reads, uploads or a frame-time cost.", *details, ""])
    return "\n".join(out), passed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("traces", nargs=2, type=Path)
    parser.add_argument("--baseline", action="store_true", help="validate pre-fix captures without reattachment cases")
    parser.add_argument("--per-piece", action="store_true", help="validate captures from 136ac38a before graft filtering")
    args = parser.parse_args()
    try:
        text, ok = report([read_trial(p, args.baseline, args.per_piece) for p in args.traces])
        print(text)
        if not ok:
            parser.exit(1, "Unexpected work in one or more phases.\n")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
