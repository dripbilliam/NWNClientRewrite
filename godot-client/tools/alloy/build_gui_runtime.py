"""Link the existing Win64 client with the stock font exports used by CX GuiPass and UiHost.

Use the same local toolchain, reconstruction and link receipt as the accepted
Core E client. Prove the unmodified link first. Never write its executable.
"""
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
CLIENT = HERE.parents[1]
CACHE = CLIENT / ".cache"
SEED = CACHE / "core-e-atlas-reconstruction/ready"
CXX = CACHE / "core-e-atlas-tools/w64devkit/bin/x86_64-w64-mingw32-g++.exe"
STB = CLIENT.parent / "references/xoreos/external/imgui"
RECEIPT = CACHE / "rig-parity-dec16/visit-feet-retry1/build.json"
PIN = json.loads((HERE / "gui-runtime.json").read_bytes())
BASE = PIN["baseSha256"]
OUTPUT = CLIENT / PIN["relative"]


def verify(path, expected):
    if sha256(path.read_bytes()).hexdigest() != expected:
        raise ValueError(f"Unexpected input: {path}")


def build(stage):
    verify(RECEIPT, "bdbd6e0e94b404be913ee521c8b88d22adad4fd0a32f493199ababb52faf2375")
    verify(CXX, "03e15580dda29518716dc6f6840d5ea055f526ddc8f59f14192b8d3e3eeea622")
    verify(STB / "imstb_truetype.h", "a9090a7639d903f2cdb8aec7bef89a409a4c7270fa4816568a21511897d99273")
    receipt = json.loads(RECEIPT.read_bytes())
    link = receipt["commands"]["link"]
    if Path(link[0]) != CXX or link[1] != "-o" or receipt["sha256"] != BASE:
        raise ValueError("Expected the accepted Core E link recipe")
    env = dict(os.environ, PATH=str(CXX.parent) + os.pathsep + os.environ["PATH"],
               TMPDIR=str(stage), TEMP=str(stage), TMP=str(stage))

    def run(*args):
        job = subprocess.run([CXX, *args], cwd=SEED, env=env, capture_output=True,
                             creationflags=subprocess.CREATE_NO_WINDOW)
        if job.returncode:
            raise RuntimeError((job.stderr or job.stdout).decode(errors="replace"))

    # The PE export directory includes the output basename.
    baseline = stage / Path(link[2]).name
    run("-o", baseline, *link[3:])
    verify(baseline, BASE)
    obj = stage / "gui_truetype.o"
    run("-O2", "-DNDEBUG", "-std=c++17", "-I", SEED, "-I", STB, "-c", HERE / "gui_truetype.cpp", "-o", obj)
    client = stage / OUTPUT.name
    run("-o", client, obj, HERE / "gui_truetype.def", *link[3:])
    digest = PIN["sha256"]
    verify(client, digest)
    if OUTPUT.exists():
        verify(OUTPUT, digest)
    else:
        client.rename(OUTPUT)
    print(digest, OUTPUT.stat().st_size, OUTPUT)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir=CACHE, prefix="alloy-gui-") as work:
        build(Path(work))
