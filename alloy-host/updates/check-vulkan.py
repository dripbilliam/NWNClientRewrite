"""Exercise CX's Windows Rust library in isolation. No client window or game hooks."""
import ctypes as c
import re
import subprocess
import sys
import tempfile
from pathlib import Path


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


def check_block(api):
    ptr, u64, out = c.c_void_p, c.c_uint64, c.POINTER(c.c_uint64)
    create = api("tc_vblock_create", ptr, u64)
    alloc = api("tc_vblock_alloc", c.c_uint8, ptr, u64, u64, c.c_uint8, out, out)
    used = api("tc_vblock_used", u64, ptr)
    free = api("tc_vblock_free", None, ptr, u64)
    destroy = api("tc_vblock_destroy", None, ptr)
    block = create(4096)
    require(block, "VMA block unavailable")
    try:
        for _ in range(2):
            handle, offset = u64(), u64()
            require(alloc(block, 4096, 1, 0, c.byref(handle), c.byref(offset)), "VMA allocation failed")
            try:
                require(handle.value and not offset.value and used(block) == 4096, "Invalid VMA state")
                extra = u64()
                require(not alloc(block, 1, 1, 0, c.byref(extra), c.byref(offset)), "VMA overcommit")
            finally:
                free(block, handle)
            require(used(block) == 0, "VMA allocation remained live")
    finally:
        destroy(block)


def check(cx, binary, folder, missing):
    dll = c.CDLL(str(binary.resolve(strict=True)))

    def api(name, result, *args):
        func = getattr(dll, "cxrs_vk_" + name)
        func.argtypes, func.restype = args, result
        return func

    path = bytes(str(folder.resolve(strict=True)), "utf-8")
    init = api("tc_init", c.c_uint8, c.c_char_p, c.c_size_t)
    ok = init(path, len(path))
    buf = c.create_string_buffer(4096)
    length = api("tc_refusal", c.c_size_t, c.c_void_p, c.c_size_t)(buf, len(buf))
    if missing:
        why = buf.value.lower()
        require(not ok and b"shaderc" in why and b"vma" in why, f"Unexpected refusal {why!r}")
        print("CX rejected missing shaderc and VMA")
        return
    require(ok and not length and api("tc_has_loader", c.c_uint8)(), f"Toolchain failed {buf.value!r}")

    imports = set()
    for source in (cx / "managed").rglob("*.cs"):
        imports.update(re.findall(r"\bextern\s+\S+\s+(cxrs_\w+)\s*\(", source.read_text(encoding="utf-8-sig")))
    require("cxrs_vk_dev_create" in imports and "cxrs_prog_precompile" in imports, "Missing CX declarations")
    for name in sorted(imports):
        getattr(dll, name)

    check_block(api)
    print(f"CX resolved {len(imports)} distinct cxrs_ declarations, VMA exhaustion and reuse passed")


if __name__ == "__main__":
    # Toolchain::init remembers the first result for the process.
    if len(sys.argv) == 4:
        with tempfile.TemporaryDirectory() as empty:
            subprocess.run([sys.executable, "-B", __file__, *sys.argv[1:3], empty, "--missing"], check=True)
        check(*map(Path, sys.argv[1:]), missing=False)
    elif len(sys.argv) == 5 and sys.argv[4] == "--missing":
        check(*map(Path, sys.argv[1:4]), missing=True)
    else:
        sys.exit("Usage: check-vulkan.py CX_ROOT CX_DLL RUNTIME_FOLDER")
