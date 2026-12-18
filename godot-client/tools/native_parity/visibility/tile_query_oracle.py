"""Offline #530 coordinate oracle. From the godot-client project directory:

    .cache/core-e-atlas-tools/python/python.exe -B tools/native_parity/visibility/tile_query_oracle.py

Execute the installed area query and its Y+ tile helper unchanged in Unicorn.
Only finite, signed-quotient-range positions and a populated grid are in scope.
"""
import importlib
import json
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[4]
OUTPUT = ROOT / "godot-client/.cache/visibility-dec16/tile-query-oracle.json"
SHA = "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a"
QUERY, GET_TILE = 0x1407DAEF0, 0x1407DB1C0
RANGES = ((QUERY, 0x1407DB0AD), (GET_TILE, 0x1407DB1F8))


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def word(value):
    return struct.unpack("<I", struct.pack("<f", value))[0]


def scalar(bits):
    return struct.unpack("<f", struct.pack("<I", bits))[0]


def inputs():
    for flags in (0, 1, 2, 3, 4, 0x80000000, 0x80000002, 0xFFFFFFFF):
        yield f"flags-{flags}", flags, 3, 2, [10, 10, 0]
    for name, x, y in (
        ("origin", -0.0, 0), ("center", 15, 15), ("negative", -0.125, -9.75),
        ("negative-x", -10, 5), ("negative-y", 5, -11), ("x-zero", 0, 10),
        ("outside-x", 30, 15), ("outside-y", 15, 20), ("corner", 20, 10),
        ("high-high", 9.9999, 9.9999), ("low-high", 10, 9.9999),
        ("high-low", 9.9999, 10), ("last-x", 29.99995, 10),
        ("last-y", 15, 19.99995), ("small-negative", -0.25, 10),
    ):
        yield name, 1, 3, 2, [x, y, -23.5]
    # Step by one representable coordinate around both tolerance boundaries
    # and exact grid seams. At larger coordinates one ULP exceeds 0.0001.
    for axis in (0, 1):
        for edge in (9.9999, 10.0, 10.0001, 1030.0):
            for offset in (-1, 0, 1):
                pos, dims = [5, 5, 131], [1, 1]
                pos[axis] = scalar(word(edge) + offset)
                dims[axis] = 104 if edge > 100 else 2
                yield f"axis-{axis}-{edge}-{offset:+d}", 1, *dims, pos


def capture():
    sys.path.insert(0, str(ROOT / "scripts"))
    m = importlib.import_module("inspect-native-intratile-coordinator")
    require(m.digest == SHA, "Unexpected nwmain.exe")
    from unicorn import UC_HOOK_CODE, UC_HOOK_MEM_READ
    from unicorn.x86_const import (UC_X86_REG_R8, UC_X86_REG_RAX, UC_X86_REG_RCX,
                                  UC_X86_REG_RDX, UC_X86_REG_RIP, UC_X86_REG_RSP)
    u = m.u
    u.hook_del(m.hook_handle)
    area, point, tiles, sp = m.heap, m.heap + 0x1000, m.heap + 0x2000, m.stack + 0x1FE08
    m.wq(area + 0x298, tiles)
    reads, seen, cases = [], set(), []

    def index(ptr):
        i, remainder = divmod(ptr - tiles, 0x60)
        require(remainder == 0 and 0 <= i < len(states), "Unexpected tile pointer")
        return i

    def observe(cpu, pc, size, _):
        nonlocal neighbor, primary
        require(any(lo <= pc and pc + size - 1 <= hi for lo, hi in RANGES),
                f"Unexpected tile-query dependency {pc:#x}")
        seen.add(pc)
        if pc == 0x1407DB041:  # All non-bypass branches have selected R8.
            ptr = cpu.reg_read(UC_X86_REG_R8)
            neighbor = index(ptr) if ptr else None
        elif pc == 0x1407DB075:
            primary = index(cpu.reg_read(UC_X86_REG_RCX))

    def read_state(cpu, access, address, size, value, _):
        require(size == 4, "Unexpected tile read size")
        reads.append(index(address - 0x30))

    u.hook_add(UC_HOOK_CODE, observe)
    u.hook_add(UC_HOOK_MEM_READ, read_state, begin=tiles, end=m.heap + 0xFFFFF)
    for name, flags, width, height, position in inputs():
        words = [word(v) for v in position]
        u.mem_write(point, struct.pack("<3I", *words))
        u.mem_write(area + 8, struct.pack("<3I", flags, width, height))
        for variant in ("hidden", "shown", "other"):
            states = [0] * (width * height)
            if variant == "shown":
                if primary is None:
                    break
                states[primary] = -2147483648
            elif variant == "other":
                # Keep the primary hidden and all other tiles revealed.
                states = [0 if i == primary else 256 for i in range(len(states))]
            for i, state in enumerate(states):
                m.wi(tiles + 0x60 * i + 0x30, state)
            primary = neighbor = None
            reads.clear()
            m.wq(sp, m.stop)
            u.reg_write(UC_X86_REG_RSP, sp)
            u.reg_write(UC_X86_REG_RCX, area)
            u.reg_write(UC_X86_REG_RDX, point)
            u.reg_write(UC_X86_REG_RAX, 0xDEADBEEF)
            u.emu_start(QUERY, m.stop, count=256)
            require(u.reg_read(UC_X86_REG_RIP) == m.stop and u.reg_read(UC_X86_REG_RSP) == sp + 8,
                    f"{name}: incomplete return")
            result = u.reg_read(UC_X86_REG_RAX)
            expected = [] if primary is None else [primary]
            if primary is not None and states[primary] == 0 and neighbor is not None:
                expected.append(neighbor)
            require(reads == expected and result == (not reads or states[reads[-1]] != 0),
                    f"{name}: inconsistent tile access")
            cases.append(dict(name=f"{name}-{variant}", flags=flags, width=width, height=height,
                              states=states, position=list(map(scalar, words)), position_words=words,
                              tile_index=primary, neighbor_index=neighbor, reads=reads.copy(),
                              revealed=bool(result)))
    require({GET_TILE, 0x1407DB1F5, 0x1407DB1F8, 0x1407DB080, 0x1407DB098, 0x1407DB0AD} <= seen,
            "Expected helper, neighbor, or return path missing")
    return dict(version=1, sha256=m.digest, address=hex(QUERY), cases=cases)


if __name__ == "__main__":
    payload = capture()
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Verified {len(payload['cases'])} native tile query cases")
