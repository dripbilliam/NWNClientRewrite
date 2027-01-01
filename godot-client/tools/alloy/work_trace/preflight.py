"""Check declared #57 control metadata. Reads only the manifest, never the captures."""

import argparse
import json
from os.path import normcase, normpath
from pathlib import Path

from capture import integer, label, require
from compare import conditions


PINS = {
    "analog": "86a020f8c7c822f5876a8599828edd24bb0abf2a",
    "stock": "d5083fdb8aa0116b9e72f11ae6988de428d88d2f",
}
FULL = ("3440x1369", "3440x1369", 100)
WINDOW = ("1720x685", "1720x685", 100)
# CX rust/cx_core/src/alloy/pass/post.rs render_size rounds 1369 * 0.5 to even.
INTERNAL = ("3440x1369", "1720x684", 50)
PLANS = {
    "window": (FULL, WINDOW, WINDOW, FULL),
    "internal": (FULL, INTERNAL, INTERNAL, FULL),
    "stock": (FULL, FULL),
}
POPULATION = "actors garments effects effectModels emitters particles hudElements".split()


def checked_settings(run, plan, expected):
    settings = conditions(run, None)
    role = run.get("role")
    require(role in ("analog", "stock"), "expected analog or stock role")
    require(run.get("cxVersion") == "v0.18.6", "expected cxVersion v0.18.6")
    require(run.get("cxCommit") == PINS[role], f"expected {role} cxCommit {PINS[role]}")
    for key in ("serverContent", "route", "sun", "aa", "hud"):
        require(label(settings, key, True).strip().lower() not in ("unknown", "?", "n/a"),
                f"unknown {key}")
    for key in POPULATION:
        integer(settings["counts"], key, 1 if key == "actors" else 0)

    observed = (settings["viewport"], settings["renderSize"], integer(settings, "scalePercent"))
    require(observed == expected, f"expected output/render/scale {expected}, found {observed}")
    if plan == "internal":
        # PostChain._scale ignores the stored scale outside FSR.
        require(settings["aa"] == "fsr", "internal control requires aa=fsr throughout")
    for key in ("viewport", "renderSize", "scalePercent"):
        del settings[key]
    return settings


def check_match(reference, current, prefix=""):
    for key in sorted(current.keys() | reference.keys()):
        name = prefix + key
        require(key in reference and key in current, f"missing {name} in one run")
        a, b = reference[key], current[key]
        if isinstance(a, dict) and isinstance(b, dict):
            check_match(a, b, name + ".")
        else:
            require(type(a) is type(b) and a == b, f"{name} differs from run 1 ({a!r} vs {b!r})")


def preflight(manifest):
    require(isinstance(manifest, dict), "expected a manifest")
    plan = label(manifest, "kind", True)
    require(plan in PLANS, "expected window, internal or stock")
    runs = manifest.get("runs")
    require(isinstance(runs, list) and len(runs) == len(PLANS[plan]),
            f"{plan} requires {len(PLANS[plan])} ordered runs")
    sessions, paths, roles = set(), set(), set()
    for index, (run, expected) in enumerate(zip(runs, PLANS[plan]), 1):
        try:
            current = checked_settings(run, plan, expected)
            path = normcase(normpath(run["path"]))
            require(run["session"] not in sessions and path not in paths,
                    "repeated session or path")
            sessions.add(run["session"])
            paths.add(path)
            roles.add(run["role"])
            if index == 1:
                reference = current
                continue
            if plan != "stock":
                require(run["build"] == runs[0]["build"], "client build changed")
            check_match(reference, current)
        except ValueError as error:
            raise ValueError(f"run {index}: {error}") from error
    if plan == "stock":
        require(roles == set(PINS), "stock requires both clients")
    else:
        require(len(roles) == 1, "resolution controls require one client")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    try:
        manifest = json.loads(args.manifest.read_text(encoding="utf-8-sig"))
        preflight(manifest)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    print(f"{manifest['kind']} metadata matched for {len(manifest['runs'])} declared runs. "
          "No evidence files read or timing results verified.")


if __name__ == "__main__":
    main()
