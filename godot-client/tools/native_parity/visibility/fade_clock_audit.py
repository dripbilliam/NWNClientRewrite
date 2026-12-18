"""Audit clock demand and callback ordering in existing, untimed #530 PE observations."""

from collections import Counter
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
ORACLE = ROOT / ".cache/native-presentation-parity/render-agent/reveal-fade-original-v1/observations.json"
PE = "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a"


def expected_calls(row):
    case = row["case"]
    original = case["state"]
    expires = bool(original["expiry_enabled"])
    desired = original["desired"]
    if original["status"] == desired:
        # 0x140762fe9. Only expiry work survives the equal-state jump.
        if expires:
            return ["world_timer", "world_time", "world_timer", "world_elapsed"]
        return []
    result = ["world_timer", "snapshot_difference"]
    if desired in (0, 1):
        result.append("target_alpha")
        if row["state"]["status"] == desired:
            result.append("target_alpha")
            if desired == 0 and expires:
                # 0x140762f56/64. Detach precedes the common alpha handoff.
                result.extend(["world_timer", "world_time", "render_owner_virtual8"])
    if case["render_owner_present"]:
        result.append("set_alpha")
    return result


def audit(data):
    if data["binarySha256"] != PE or data["cases"] != len(data["rows"]):
        raise ValueError("Unexpected native image or observation count")
    groups = {}
    for i, row in enumerate(data["rows"]):
        case = row["case"]
        if case["operation"] != "fade":
            continue
        calls = [entry["kind"] for entry in row["calls"]]
        expected = expected_calls(row)
        if calls != expected:
            raise ValueError(f"Row {i} expected {expected}, observed {calls}")
        state = case["state"]
        phase = "matched" if state["status"] == state["desired"] else "transition"
        name = phase + ("-expiry" if state["expiry_enabled"] else "-normal")
        counter = groups.setdefault(name, Counter())
        counter["rows"] += 1
        counter.update(calls)
    sizes = {k: v["rows"] for k, v in groups.items()}
    if sizes != {"matched-normal": 420, "matched-expiry": 425,
                 "transition-normal": 1260, "transition-expiry": 1260}:
        raise ValueError(f"Incomplete branch coverage {sizes}")
    return groups


if __name__ == "__main__":
    print(json.dumps(audit(json.loads(ORACLE.read_bytes())), indent=2, sort_keys=True))
