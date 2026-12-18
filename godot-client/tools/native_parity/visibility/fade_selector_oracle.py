"""Regenerate #530 synthetic selector cases with python -B fade_selector_oracle.py.

Offline Unicorn only. Uses the same local installation, heap and Win64 stack
as capture_reveal_fade_oracle.py. Executes GetPrev and the type getter intact.
"""
import importlib
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
OUTPUT = ROOT / "godot-client/.cache/visibility-dec16/selector-oracle.json"
SHA = "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a"
SELECT, TYPE, PREV = 0x140763420, 0x14096C450, 0x140169180
RANGES = ((SELECT, 0x1407634CC), (TYPE, 0x14096C457),
          (PREV, 0x14016918B), (0x1401691CD, 0x1401691E8))


def member(alpha, scope=3, kind=5, finished=0, attached=1):
    bits = struct.unpack("<I", struct.pack("<f", alpha))[0]
    return dict(programType10d=kind, finishedF4=finished, attached114=attached,
                scope10c=scope, field100_word=bits)


def inputs():
    yield "empty", []
    yield "other-type", [member(0.25, 0, 4)]
    yield "finished", [member(0.25, 0, finished=0x100)]
    yield "detached", [member(0.25, 0, attached=0)]
    yield "scope-255", [member(0.25, 255)]
    yield "scope-254", [member(0.875, 254, attached=0x100)]
    yield "tie-tail", [member(0.125), member(0.625)]
    yield "tie-swapped", [member(0.625), member(0.125)]
    yield "zero-early", [member(0.125, 0), member(0.625, 1), member(0.5, 3)]
    yield "zero-late", [member(0.25, 0), member(0.5, 0), member(0.75, 255)]
    yield "positive-zero", [member(-0.0, 1), member(0.0, 1)]
    yield "negative-zero", [member(0.0, 1), member(-0.0, 1)]
    yield "mixed-reverse", [member(0.25, 5), member(0.125, 3), member(0.625, 3),
                            member(0.5, 0, 4), member(0.75, 0, attached=0),
                            member(0.875, 0, finished=1), member(0.375, 254)]
    yield "non-alpha-only", [member(0.5, 1, 0), member(0.25, 255), member(0.75, 2, 6),
                             member(0.75, 2, finished=1), member(0.25, 1, attached=0)]
    yield "own-field100", [member(0.75, 6), member(0.37, 2), member(0.5, 4)]
    yield "unsigned", [member(0.375, 127), member(0.125, 128)]
    yield "unclamped", [member(1.25, 0), member(0.125, 2)]


def require(test, message):
    if not test:
        raise ValueError(message)


def capture():
    sys.path.insert(0, str(ROOT / "scripts"))
    m = importlib.import_module("inspect-native-intratile-coordinator")
    require(m.digest == SHA, "Unexpected nwmain.exe")
    from unicorn import UC_HOOK_CODE
    from unicorn.x86_const import (UC_X86_REG_RAX, UC_X86_REG_RBX, UC_X86_REG_RCX,
                                  UC_X86_REG_RDI, UC_X86_REG_RDX, UC_X86_REG_RIP,
                                  UC_X86_REG_RSP, UC_X86_REG_XMM0)
    u = m.u
    u.hook_del(m.hook_handle)
    actor, chain, nodes, items = [m.heap + n * 0x1000 for n in (1, 2, 3, 4)]
    sp = m.stack + 0x1FE08
    result = []
    visited, previous, winners, priorities = [], [], [], []

    def observe(cpu, pc, size, _):
        require(any(lo <= pc and pc + size - 1 <= hi for lo, hi in RANGES),
                f"Unexpected selector dependency at {pc:#x}")
        if pc == TYPE:
            visited.append(cpu.reg_read(UC_X86_REG_RCX))
        elif pc == PREV:
            require(cpu.reg_read(UC_X86_REG_RCX) == chain, "Wrong list")
            previous.append(m.q(cpu.reg_read(UC_X86_REG_RDX)))
        elif pc == 0x14076348E:
            winners.append(cpu.reg_read(UC_X86_REG_RBX))
        elif pc == 0x1407634B5:
            priorities.append(cpu.reg_read(UC_X86_REG_RDI) & 255)

    u.hook_add(UC_HOOK_CODE, observe)
    for name, members in inputs():
        for log in (visited, previous, winners, priorities):
            log.clear()
        u.mem_write(m.heap, bytes(0x6000))
        u.mem_write(sp - 0x200, bytes([0xA5]) * 0x300)
        links = [nodes + i * 0x20 for i in range(len(members))]
        records = [items + i * 0x140 for i in range(len(members))]
        m.wq(actor + 0x80, chain)
        m.wq(chain, links[0] if links else 0)
        m.wq(chain + 8, links[-1] if links else 0)
        m.wi(chain + 0x10, len(links))
        for i, (row, link, item) in enumerate(zip(members, links, records)):
            m.wq(link, links[i-1] if i else 0)
            m.wq(link + 8, links[i+1] if i+1 < len(links) else 0)
            m.wq(link + 0x10, item)
            m.wi(item + 0xF4, row["finishedF4"])
            m.wi(item + 0x100, row["field100_word"])
            m.wi(item + 0x104, 0x3E100000)  # Distinct neighboring field.
            u.mem_write(item + 0x10C, bytes([row["scope10c"], row["programType10d"]]))
            m.wi(item + 0x114, row["attached114"])
        m.wq(sp, m.stop)
        u.reg_write(UC_X86_REG_RSP, sp)
        u.reg_write(UC_X86_REG_RCX, actor)
        u.reg_write(UC_X86_REG_RAX, 0)
        u.reg_write(UC_X86_REG_XMM0, 0xDEADBEEF)
        u.emu_start(SELECT, m.stop, count=2048)
        require(u.reg_read(UC_X86_REG_RIP) == m.stop and u.reg_read(UC_X86_REG_RSP) == sp + 8,
                f"{name}: incomplete return")
        require(visited == records[::-1] and previous == links[::-1], f"{name}: traversal")
        chosen = members[records.index(winners[-1])] if winners else None
        word = u.reg_read(UC_X86_REG_XMM0) & 0xFFFFFFFF
        require(priorities == [chosen["scope10c"] if chosen else 255], f"{name}: priority")
        require(word == (chosen["field100_word"] if chosen else 0xBF800000), f"{name}: output")
        result.append(dict(name=name, members=members, expected_word=word,
                           selected=bool(winners), scope=priorities[0] if winners else None))
    return dict(version=1, sha256=m.digest, address=hex(SELECT), cases=result)


if __name__ == "__main__":
    payload = capture()
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(f"Verified {len(payload['cases'])} native selector cases")
