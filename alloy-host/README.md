# NWNAnalog Alloy host

This branch runs the NWNCX:EE Alloy renderer directly. NWNAnalog owns resource access, the scene lifetime, the camera, the frame boundary and the window. Alloy owns the scene records, draw recipes, mesh arena, shaders, Vulkan device, passes and swapchain.

The backend creates and mutates Alloy records directly. A Godot scene, converted render packet stream or CPU image handoff must never sit between the backend and Alloy. An Alloy failure must be visible to the caller. This executable has no Godot path. The existing game client is unchanged.

## Build

Use Windows x64, PowerShell 7.2 or newer, Git for Windows, Python 3.12 with the Windows launcher, MSVC x64 C++ build tools and a Windows SDK. The runtime checks need an Alloy-capable Vulkan driver. From the repository root, use the existing local CX checkout. On a new machine without that checkout, fetch the pinned revision once.

```powershell
git clone https://github.com/nwncxee/cx.git references/cx
git -C references/cx checkout --detach f95ec922b75d9b34d6577016e6deb6f0a8e84281
```

```powershell
./alloy-host/build.ps1
./alloy-host/verify.ps1
./alloy-host/verify.ps1 -Show
./alloy-host/verify.ps1 -DeferredReferences
```

- The build checks the revision and source tree. It prepares .NET SDK 10.0.405, locked NuGet dependencies, Rust 1.95.0, FidelityFX and xatlas under `.cache`. Use `-RebuildNative` on the build script to rebuild the three DLLs.
- Verification builds first. It runs the scene lifecycle, installed model and offscreen Vulkan checks in separate processes. The default model is `plc_x0_jar` in the Steam installation. Use `-Key 'D:\Games\Neverwinter Nights\data\nwn_base.key' -Model plc_x0_jar` to specify another installation. No game assets are stored in this branch.
- `-Show` additionally runs a 960×540 preview for 120 presents on a verified secondary monitor. It fails if no suitable secondary monitor exists. The host checks the acquired window image, Vulkan faults, skipped draws and actual presentation count. No frame readback takes place in the preview.
- `-DeferredReferences` additionally runs Alloy's original deferred walk tests. These compare authored G-buffer inputs with upstream recordings. A mismatch returns a failure. This check currently fails on the test GPU.
- Logs and the 640×360 offscreen diagnostic image `world.png` are under `.cache/alloy-host`. The image coverage check detects a missing or badly framed object. It cannot establish lighting accuracy.

## Source and scope

The project compiles [NWNCX:EE at f95ec922](https://github.com/nwncxee/cx/tree/f95ec922b75d9b34d6577016e6deb6f0a8e84281) in the same assembly as the host. The original repository stays unmodified. The original GLSL resources are embedded by filename. The native builds use CX's Rust worker code, CX's FidelityFX sources and pinned SDK patch, and its vendored xatlas. See [CX's MIT license](../references/cx/LICENSE) (copyright 2026 Michał Piasecki) and its third-party notices before distributing builds.

`InstalledScene` uses CX's own KEY/BIF reader and MDL parser. `InstalledTextures` submits resource bytes to Alloy's own texture jobs and checks residency. This initial preview supports a single base KEY, static models and DDS/TGA textures. It loads resources synchronously. It has no NWN executable hooks and no live network session. The host provides its Win32 window handle directly for Vulkan surface creation. The renderer records the world with `BeginOwnedFrame`, `CullPassVk.Record` and `VkRecordFrame`.

## Findings from the first run

The RTX 5070 Ti presented the textured jar on the secondary display. Its four visible mesh slots used 2,682 indices. All five texture images including `solid_noise` reached Vulkan. The model's light extends far beyond the mesh, so the preview camera fits the rendered triangles.

Open issues remain. The current upstream shader misses the E3–E7 recordings, while the older E9 shader matches the wall exactly. The recordings predate changes to shadow sampling and light gathering. The upstream rain splash compute stage also rejects `uViz` during prewarming and selects per-vertex splash evaluation. The preview contains no rain. A second model, `plc_i05`, triggered Vulkan image alias faults between the G-buffer and reflections. These findings remain open. No shader, light limit, recording or tolerance was changed to make a check pass.

The next integration target is a live DensePerf session. The backend must apply server-authorized object creation, changes and removal directly to Alloy records. The normal UI, area changes, equipment, animation, lighting, shadows, targeting and rejoin still need verification. Compare matched Godot and Alloy frames only with equivalent visible content, quality and four active point-light shadows. This preview provides no game performance result.
