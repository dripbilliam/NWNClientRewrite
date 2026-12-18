"""Project the saved rig sources into a separate Godot script namespace.

Run once before rig_parity_pair.gd. For a fresh baseline, first save the
pre-change systems/*.gd files under INITIAL, preserving relative paths.
Both arms deliberately share installed data, the engine and its extensions.
"""
import hashlib
import json
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[2]
CACHE = PROJECT / ".cache" / "rig-parity-dec16"
INITIAL = CACHE / "initial"
BASELINE = CACHE / "baseline"
PREFIX = "res://" + BASELINE.relative_to(PROJECT).as_posix() + "/"


def project() -> None:
    sources = {
        path.relative_to(INITIAL).as_posix(): path.read_bytes()
        for path in sorted((INITIAL / "systems").rglob("*.gd"))
    }
    if "systems/model_rigs.gd" not in sources:
        raise SystemExit(f"Missing frozen rig sources in {INITIAL}")
    manifest = {}
    for name, raw in sources.items():
        # Replace exact resource paths, including extends and script identity
        # checks. Only files in the snapshot belong to this projection.
        script = raw.decode("utf-8")
        for dep in sources:
            script = script.replace("res://" + dep, PREFIX + dep)
        destination = BASELINE / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        data = script.encode("utf-8")
        destination.write_bytes(data)
        manifest[name] = [hashlib.sha256(raw).hexdigest(), hashlib.sha256(data).hexdigest()]
    (BASELINE / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"Projected {len(manifest)} frozen scripts to {BASELINE}")


if __name__ == "__main__":
    project()
