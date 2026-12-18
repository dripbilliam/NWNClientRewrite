"""Run an offline item visibility visit from the installed #530 binary.

Run from godot-client with .cache/core-e-atlas-tools/python/python.exe -B.
The game is never started. Use synthetic terrain and world services, a
non-creature owner with no render wrapper, an empty effect list, and real
machine code for position writes, fades, support probe ordering, the area
query and both reveal setters. The entry is after the rest of item AI.
"""
import importlib
import json
from pathlib import Path
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from tile_query_oracle import ROOT, SHA, require, word

OUT = ROOT / "godot-client/.cache/visibility-dec16/item-oracle.json"
AREA, SET = 0x14083ED40, 0x14083F170
VISIT, END = 0x14083CB8A, 0x14083CDA8
RAYS = (0x14083D0C9, 0x14083D153, 0x14083D230, 0x14083D299, 0x14083D382, 0x14083D3EB)


def cases():
    for name, position, flags, tiles in (
        ("center", [5, 5, 2], 1, [1, 0, 0, 0]),
        ("hidden", [15, 5, 2], 1, [1, 0, 0, 0]),
        ("west", [10, 5, 2], 1, [1, 0, 0, 0]),
        ("south", [5, 10, 2], 1, [1, 0, 0, 0]),
        ("both", [10, 10, 2], 1, [0, 1, 0, 0]),
        ("zero", [0, 0, 0], 1, [1, 0, 0, 0]),
        ("bypass", [16, 16, 5], 0, [0, 0, 0, 0]),
        ("east", [9.9999, 5, 2], 1, [0, 1, 0, 0]),
    ):
        # −1 = water, 0 = no hit, 1..6 select the short or long hit at
        # the primary XY or either of the two shifted coordinates.
        for support in range(-1, 7):
            yield dict(name=f"{name}/{support}", point=position, flags=flags,
                       tiles=tiles, support=support, active=support % 2 == 0,
                       extra_probe=support in (0, 6), gate=0)
    for gate in (0x104, 0x108):
        yield dict(name=f"gate{gate:x}", point=[5, 5, 0], flags=1, tiles=[1, 0, 0, 0],
                   support=1, active=True, extra_probe=False, gate=gate)


def capture():
    sys.path.insert(0, str(ROOT / "scripts"))
    m = importlib.import_module("inspect-native-intratile-coordinator")
    require(m.digest == SHA, "Unexpected binary")
    from unicorn import UC_HOOK_CODE
    from unicorn import x86_const as x
    u = m.u
    u.hook_del(m.hook_handle)
    actor, area, tiles, vec, fake, scratch = [m.heap + i * 4096 for i in range(1, 7)]
    sp = m.stack + 0x1F800
    def read32(addr):
        return struct.unpack("<I", u.mem_read(addr, 4))[0]

    def state():
        return list(u.mem_read(actor + 0xA8, 2)) + [read32(actor + 0xB0)]

    # All external service returns below are injected at call sites. The
    # test does not model real material heights, surface normals or scene hooks.
    services = {
        0x140762E6B: fake, 0x140762E73: 4000,  # snapshot microseconds
        0x140765CAD: fake, 0x140765992: fake,  # mode zero
        0x14083CC3D: 0,  # surface material index
        0x14083CC64: 0, 0x14083CC80: scratch, 0x14083CCD1: 0,  # string allocation
        0x14083D4AB: 0,  # no owned hit-info allocation in this fixture
    }
    def step(cpu, pc, size, _):
        if pc == 0x14083CC05:
            trace["after_fade"] = state()
        if pc == SET:
            trace["stores"] += 1
        if pc == 0x14083CF70:
            trace["probes"] += 1
        if pc == 0x1407DAEF0:
            trace["queries"] += 1
            trace["query_xyz"] = list(struct.unpack("<3f", u.mem_read(cpu.reg_read(x.UC_X86_REG_RDX), 12)))
        if pc in (0x140765C80, 0x140765920):
            trace["setters"].append([hex(pc), cpu.reg_read(x.UC_X86_REG_RDX) & 255])
        if pc == 0x14083CFE1:
            # Construct a fresh, unregistered hit result on every call.
            # This stack slot can already contain the area setter's locals.
            cpu.mem_write(cpu.reg_read(x.UC_X86_REG_RCX), bytes(0x80))
            result = cpu.reg_read(x.UC_X86_REG_RCX)
        elif pc == 0x14083CCC6:
            key = m.q(cpu.reg_read(x.UC_X86_REG_R8))
            require(bytes(u.mem_read(key, 7)) == b"IsWater", "unexpected surface key")
            m.wi(cpu.reg_read(x.UC_X86_REG_R9), int(case["support"] == -1))
            result = 1
        elif pc in RAYS:
            ray = RAYS.index(pc) + 1
            trace["rays"].append(ray)
            result = int(ray == case["support"])
            if result:
                m.wi(cpu.reg_read(x.UC_X86_REG_R9) + 8, word(2.5))
        elif pc in services:
            result = services[pc]
        else:
            return
        cpu.reg_write(x.UC_X86_REG_RAX, result)
        cpu.reg_write(x.UC_X86_REG_RIP, pc + size)

    u.hook_add(UC_HOOK_CODE, step)
    rows = []
    m.wq(0x1412DF970, fake)
    m.wq(0x1412DF8F8, fake)
    for case in cases():
        u.mem_write(m.heap, bytes(0x7000))
        u.mem_write(sp - 0x800, bytes(0xC00))
        m.wq(actor, 0x140E4CEC0)
        m.wi(actor + 0xC, 6)
        m.wq(actor + 0x80, fake + 0x500)
        m.wq(area + 0x318, scratch + 0x100)
        m.wi(area + 0x324, 16)
        m.wq(area + 0x248, fake)
        m.wq(fake, fake)
        m.wq(fake + 0x130, fake)
        m.wq(area + 0x298, tiles)
        u.mem_write(area + 8, struct.pack("<3I", case["flags"], 2, 2))
        for n, tile in enumerate(case["tiles"]):
            m.wi(tiles + n * 0x60 + 0x30, tile)
        # The new area takes the entry branch first, then re-dispatches
        # the current position once. An unchanged area must be quiet.
        trace = dict(queries=0, probes=0, rays=[], setters=[], stores=0)
        u.mem_write(actor + 0x38, struct.pack("<3f", *case["point"]))
        for attempt in range(2):
            m.wq(sp + 8, m.stop)
            u.reg_write(x.UC_X86_REG_RSP, sp + 8)
            u.reg_write(x.UC_X86_REG_RCX, actor)
            u.reg_write(x.UC_X86_REG_RDX, area)
            u.emu_start(AREA, m.stop, count=2000)
            require(u.reg_read(x.UC_X86_REG_RIP) == m.stop and m.q(actor + 0x30) == area
                    and read32(area + 0x320) == 1 and trace["stores"] == 1
                    and read32(actor + 0x26C) == 1 and len(trace["setters"]) == 2
                    and trace["queries"] == int(any(case["point"])), "area transition mismatch")
        entry = state()
        # Start the subsequent independent visibility visit in either
        # the settled hidden state or the first update of a rising fade.
        m.wi(actor + 0xB0, 0)
        m.wi(actor + 0x26C, 0)
        m.wi(0x141427864, int(case["extra_probe"]))
        m.wi(actor + 0xA8, int(case["active"]) << 8)
        if case["gate"]:
            m.wi(actor + case["gate"], 1)
        trace = dict(queries=0, probes=0, rays=[], setters=[], stores=0)
        # Two writes to a single dirty bit before the same visit.
        for pt in ([15, 15, 9], case["point"]):
            u.mem_write(vec, struct.pack("<3f", *pt))
            m.wq(sp + 8, m.stop)
            u.reg_write(x.UC_X86_REG_RSP, sp + 8)
            u.reg_write(x.UC_X86_REG_RCX, actor)
            u.reg_write(x.UC_X86_REG_RDX, vec)
            u.emu_start(SET, m.stop, count=32)
            require(u.reg_read(x.UC_X86_REG_RIP) == m.stop and read32(actor + 0x26C) == 1
                    and u.mem_read(actor + 0x38, 12) == u.mem_read(vec, 12), "setter mismatch")
        u.reg_write(x.UC_X86_REG_R14, actor)
        u.reg_write(x.UC_X86_REG_R13, 0)
        u.reg_write(x.UC_X86_REG_RBP, sp + 0xD9)
        u.reg_write(x.UC_X86_REG_RSP, sp)
        if not case["active"]:
            # A missing area must preserve the setter for a future AI visit.
            m.wq(actor + 0x30, 0)
            u.emu_start(VISIT, END, count=4000)
            require(u.reg_read(x.UC_X86_REG_RIP) == END and read32(actor + 0x26C) == 1
                    and trace["queries"] == 0 and trace["probes"] == 0, "lost pending position")
            m.wq(actor + 0x30, area)
        try:
            u.emu_start(VISIT, END, count=4000)
        except Exception:
            print(case["name"], hex(u.reg_read(x.UC_X86_REG_RIP)))
            raise
        require(u.reg_read(x.UC_X86_REG_RIP) == END and u.reg_read(x.UC_X86_REG_RSP) == sp
                and read32(actor + 0x26C) == 0, "incomplete item AI")
        require(trace["queries"] == 1 and trace["probes"] == int(case["support"] != -1)
                + int(case["extra_probe"]), "unexpected probe history")
        require(trace["setters"] in ([], [["0x140765c80", 1], ["0x140765920", 1]]),
                "wrong setter order or arguments")
        require(trace["stores"] == 2, "unexpected setter count")
        rows.append(dict(**case, **trace, area_state=entry, final=state()))
        probes = trace["probes"]
        u.emu_start(VISIT, END, count=4000)
        require(u.reg_read(x.UC_X86_REG_RIP) == END and trace["queries"] == 1
                and trace["probes"] == probes and read32(actor + 0x26C) == 0,
                "clean visit repeated position work")
    require(set(n for row in rows for n in row["rays"]) == set(range(1, 7)), "incomplete support paths")
    return dict(version=2, sha256=m.digest, entry=hex(VISIT), cases=rows)


if __name__ == "__main__":
    report = capture()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print("Verified", len(report["cases"]), "native item visits")
