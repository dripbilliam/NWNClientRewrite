"""Offline observations of the two installed NWN:EE point-to-point movement routines.

Execute only the pinned PE's movement, vector, normalization, quaternion, segment,
hit-clear and landing code in the fixture's private Unicorn address space. Supply
deterministic target accessors, wind displacement, scene contact and scalar math
providers. This captures movement and call order for synthetic live entries. It
does not exercise scene traversal, controller timing, real wind, lifetime setup,
rendering, or frame times. Run as a script with the same environment as
inspect-native-particle-movement.py.
"""

import importlib
import json
import math
import struct

# The shared loader pins the PE digest and prepends the local research dependencies.
m = importlib.import_module("inspect-native-intratile-coordinator")
from unicorn import UC_HOOK_CODE
from unicorn.x86_const import (
    UC_X86_REG_R8, UC_X86_REG_R9, UC_X86_REG_RCX, UC_X86_REG_RDX,
    UC_X86_REG_RIP, UC_X86_REG_RSP, UC_X86_REG_XMM0, UC_X86_REG_XMM1,
    UC_X86_REG_XMM3,
)

u = m.u
if m.digest != "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a":
    raise RuntimeError("This fixture requires NWN:EE 89.8193.37-17")
u.hook_del(m.hook_handle)

ENTRY = {"bezier": 0x140066940, "gravity": 0x140067340}
RANGES = (
    (0x140066940, 0x140067340), (0x140067340, 0x140068010),
    (0x14022B0C0, 0x14022B0E6), (0x14022AB00, 0x14022AC34),
    (0x14022AE90, 0x14022B0BB), (0x14022B180, 0x14022B1B0),
    (0x14022E1C0, 0x14022E2ED), (0x14022DB30, 0x14022DBF2),
    (0x140230920, 0x1402309F5), (0x140231AA0, 0x140231C16),
    (0x1400C5A90, 0x1400C5B44),
)
EMITTER, NODE, OWNER, HIT, SCENE, SCENE_VT, ACTIVE, TARGET, TARGET_VT = (
    m.heap + n * 0x1000 for n in range(9)
)
CONTACT, POSITION, ROTATION = (m.stop + n * 0x10 for n in range(1, 4))
IDENTITY = [1, 0, 0, 0]
TURN = [0.5, 0.5, 0.5, 0.5]
ZERO = [0, 0, 0]


def vector(address, values):
    for index, value in enumerate(values):
        m.wf(address + 4 * index, value)


def read(address, n=3):
    return [m.rf(address + 4 * index) for index in range(n)]


def bits(value):
    return int.from_bytes(struct.pack("<f", value), "little")


def snapshot(p):
    return dict(position=read(p + 0x10), quaternion=read(p + 0x34, 4),
                velocity=read(p + 0x58), inheritedSpeed=m.rf(p + 0x20),
                trail=read(p + 0x64), direction=read(p + 0x4C),
                stopped=u.mem_read(p + 0x70, 1)[0], age=m.rf(p + 0x74))


def observe(case):
    calls = []
    particles = []

    def hook(cpu, ip, _size, _data):
        if ip == m.stop:
            cpu.emu_stop()
            return
        if ip == 0x1400C5A90:
            calls.append(["clearHit"])
            return  # execute the real hit-clear body with no active owner binding
        if ip == 0x140067F73:
            calls.append(["arrivedBeforeStep"])
            return
        if ip == 0x140067B0F:
            calls.append(["arrivedOnSegment"])
            return
        if any(start <= ip < end for start, end in RANGES):
            return
        obj, out, sample, destination = (cpu.reg_read(r) for r in (
            UC_X86_REG_RCX, UC_X86_REG_RDX, UC_X86_REG_R8, UC_X86_REG_R9))
        if ip in (POSITION, ROTATION):
            assert obj == TARGET
            key = "target" if ip == POSITION else "targetQuaternion"
            calls.append([key, case[key]])
            vector(out, case[key])
            m.finish(out)
        elif ip == 0x1400C9B90:
            assert obj == SCENE
            calls.append(["wind", read(sample), m.xmm(UC_X86_REG_XMM3)])
            vector(out, case["wind"])
            m.finish(out)
        elif ip == CONTACT:
            assert obj == SCENE
            assert destination - 0x10 in particles
            assert m.q(cpu.reg_read(UC_X86_REG_RSP) + 0x28) == HIT
            calls.append(["collide", read(out), read(sample), particles.index(destination - 0x10)])
            if case["collision"]:
                vector(HIT + 0x5C, case["normal"])
                vector(destination, case["contact"])
            m.finish(int(case["collision"]))
        elif ip in (0x140C7D6D8, 0x140C7C810):
            a = m.xmm(UC_X86_REG_XMM0)
            value = math.sqrt(a) if ip == 0x140C7D6D8 else math.pow(a, m.xmm(UC_X86_REG_XMM1))
            cpu.reg_write(UC_X86_REG_XMM0, bits(value))
            m.finish()
        else:
            raise RuntimeError(f"Unexpected native dependency {ip:#x}")

    u.mem_write(m.heap, bytes(0x100000))
    u.mem_write(m.stack, bytes(0x20000))
    m.wq(EMITTER + 8, NODE)
    m.wi(NODE + 0x174, case["flags"])
    m.wq(EMITTER + 0x50, OWNER)
    m.wq(EMITTER + 0x1F0, HIT)
    m.wq(EMITTER + 0x1C0, TARGET)
    m.wq(0x14140AC50, SCENE)
    m.wq(SCENE, SCENE_VT)
    m.wq(SCENE_VT + 0x58, CONTACT)
    m.wq(TARGET, TARGET_VT)
    m.wq(TARGET_VT + 0xC0, POSITION)
    m.wq(TARGET_VT + 0xC8, ROTATION)
    for off, key in (
        (0x1E0, "origin"), (0x19C, "previous"), (0x10C, "reference"),
        (0x118, "referenceQuaternion"), (0x1D0, "quaternion"),
        (0x178, "previousQuaternion"),
    ):
        vector(EMITTER + off, case[key])
    w, x, y, z = case["quaternion"]
    vector(EMITTER + 0x158, [2 * (x*z + w*y), 2 * (y*z - w*x), 1 - 2 * (x*x + y*y)])
    vector(OWNER + 0xA8, case["owner"])
    vector(OWNER + 0xB4, case["ownerQuaternion"])
    for off, key in (
        (0x78, "bounce"), (0x94, "combineTime"), (0x98, "drag"),
        (0xA8, "gravity"), (0xAC, "life"), (0xB0, "mass"),
        (0xB4, "bezier2"), (0xB8, "bezier3"), (0xD8, "threshold"),
    ):
        m.wf(EMITTER + off, case[key])
    m.wq(EMITTER + 0x188, ACTIVE)
    m.wi(EMITTER + 0x190, len(case["particles"]))
    for i, item in enumerate(case["particles"]):
        p = m.heap + 0x10000 + i * 0x100
        particles.append(p)
        m.wq(ACTIVE + i * 8, p)
        m.wq(p + 8, EMITTER)
        for off, key in (
            (0x10, "position"), (0x24, "inheritedDirection"), (0x34, "quaternion"),
            (0x4C, "direction"), (0x58, "velocity"), (0x64, "trail"),
        ):
            vector(p + off, item[key])
        m.wf(p + 0x20, item["inheritedSpeed"])
        u.mem_write(p + 0x70, bytes([item["stopped"]]))
        m.wf(p + 0x74, item["age"])
    rsp = m.stack + 0x1FE08
    m.wq(rsp, m.stop)
    u.reg_write(UC_X86_REG_RSP, rsp)
    u.reg_write(UC_X86_REG_RCX, EMITTER)
    u.reg_write(UC_X86_REG_XMM1, bits(case["delta"]))
    handle = u.hook_add(UC_HOOK_CODE, hook)
    try:
        u.emu_start(ENTRY[case["mode"]], m.stop, count=100000)
        if u.reg_read(UC_X86_REG_RIP) != m.stop:
            raise RuntimeError("Movement did not return within the instruction limit")
    except Exception as exc:
        raise RuntimeError(f'{case["name"]}: {u.reg_read(UC_X86_REG_RIP):#x} {calls}') from exc
    finally:
        u.hook_del(handle)
    return dict(case=case, calls=calls, reference=read(EMITTER + 0x10C),
                referenceQuaternion=read(EMITTER + 0x118, 4),
                particles=[snapshot(p) for p in particles])


def particle(**overrides):
    return dict(position=[1, 2, 3], velocity=[4, 0, 0], age=0, stopped=0,
                quaternion=IDENTITY, trail=[-2, 0, 2], direction=[0, 0, 1],
                inheritedSpeed=0, inheritedDirection=[0, 1, 0]) | overrides


def cases():
    for mode, base in (("bezier", 3), ("gravity", 1)):
        def make(label, flags, *items, **overrides):
            return dict(name=mode + "_" + label, mode=mode, flags=base | flags, delta=0.25,
                        particles=list(items), origin=[4, 5, 6], previous=[1, 1, 1],
                        owner=[3, 4, 5], ownerQuaternion=TURN, reference=[1, 1, 1],
                        referenceQuaternion=IDENTITY, quaternion=TURN, previousQuaternion=IDENTITY,
                        target=[8, 4, 9], targetQuaternion=TURN, life=4, mass=0,
                        combineTime=1, drag=1, gravity=0, bezier2=2, bezier3=-1,
                        threshold=0.125, wind=[0.125, -0.25, 0.5], collision=False,
                        bounce=0.5, normal=[0, 1, 0], contact=[2, 2, 3]) | overrides

        yield make("empty", 0x100)
        yield make("stopped", 0x14, particle(stopped=1), particle(position=[-2, 1, 0]))
        yield make("equal_endpoints", 0x10, particle(velocity=ZERO))
        yield make("wind", 4, particle())
        yield make("plain", 0, particle(age=2, inheritedSpeed=0.5), mass=0.125, gravity=1, drag=0.5)
        yield make("hit", 0x10, particle(velocity=[4, -2, 0]), collision=True)
        yield make("settle", 0x10, particle(velocity=[0, -0.5, 0]), collision=True)
        for flags in (0x40, 0x100, 0x400, 0x140, 0x500, 0x540):
            yield make(f"rotate_{flags:x}", flags | 0x14, particle(), particle(age=2))
        yield make("reference_rotated", 0x114, particle(), referenceQuaternion=TURN,
                   ownerQuaternion=IDENTITY)
        if mode == "gravity":
            # Mask 0x100 makes a completed loop observable through the saved reference.
            # Identity owner and matching reference position suppress spatial carry.
            for label, target in (("prior", [1, 2, 3]), ("prior_edge", [1.125, 2, 3]),
                                  ("segment", [1.5, 2, 3]), ("segment_edge", [1.5, 2.125, 3]),
                                  ("outside", [1.5, 2.25, 3])):
                yield make(label, 0x110, particle(), particle(position=[3, 2, 3]),
                           owner=[1, 1, 1], ownerQuaternion=IDENTITY, target=target)
            yield make("prior_wind", 0x114, particle(), particle(position=[3, 2, 3]),
                       target=[5, 4, 6])
        else:
            yield make("negative_life", 0, particle(age=2), life=-4)
            yield make("upper_cap", 0, particle(age=5))


def verify(rows):
    records = {row["case"]["name"]: row for row in rows}

    def events(name, kind):
        return [event for event in records[name]["calls"] if event[0] == kind]

    for mode in ENTRY:
        assert events(mode + "_wind", "wind") == [["wind", [1, 2, 3], 0.25]]
        assert len(events(mode + "_stopped", "collide")) == 2
        assert events(mode + "_equal_endpoints", "collide")[0][1:3] == [[1, 2, 3], [1, 2, 3]]
        assert records[mode + "_hit"]["particles"][0]["velocity"] == [2, 1, 0]
        assert records[mode + "_settle"]["particles"][0]["stopped"] == 1
        assert events(mode + "_rotate_40", "wind")[0][1] == [6, 5, 7]
    for name in ("gravity_prior", "gravity_prior_edge", "gravity_prior_wind"):
        assert events(name, "arrivedBeforeStep") and not events(name, "collide")
        assert len(events(name, "target")) == 1
        assert records[name]["particles"][0]["age"] == 4
        assert records[name]["particles"][1]["position"] == [3, 2, 3]
    for name in ("gravity_segment", "gravity_segment_edge"):
        assert events(name, "arrivedOnSegment") and len(events(name, "collide")) == 2
    assert not events("gravity_outside", "arrivedOnSegment")
    assert records["gravity_prior_wind"]["reference"] == [1, 1, 1]
    assert records["gravity_empty"]["reference"] == [3, 4, 5]
    assert records["bezier_empty"]["reference"] == [1, 1, 1]


if __name__ == "__main__":
    observations = [observe(case) for case in cases()]
    verify(observations)
    data = dict(binarySha256=m.digest, limits=__doc__,
                entry={mode: hex(address) for mode, address in ENTRY.items()}, rows=observations)
    output = m.root / "backups/particle-simulation-20261217/target-movement.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    print(json.dumps(dict(output=str(output), rows=len(observations), verified=True)))
