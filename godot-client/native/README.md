# Native components and build contracts

This directory contains the compiled kernels, helper sources, and engine patches used by the Godot client. It has grown beyond the original particle-vertex experiment: the native boundary now supports simulation, scene/geometry work, resource indexes, movement/support, animation publication inputs, lighting, clocks, and rendering services.

Reviewed against builders/descriptors on **December 4, 2026**.

## Runtime pieces

| Piece | Source/descriptor | Role |
| --- | --- | --- |
| Particle/native kernel | [particle_kernel.cpp](particle_kernel.cpp), [particle_kernel.gdextension](particle_kernel.gdextension) and included headers | Particle simulation/vertices/records/streams plus registered hot-path services |
| Resource index | [resource_index.cpp](resource_index.cpp), [resource_index.gdextension](resource_index.gdextension) | Compiled metadata/index/accounting support |
| Highlight geometry | `highlight_geometry.gdextension` (local descriptor) | Separate highlight geometry library; prepared output required by preview packaging |
| Display helper | [window_modes.c](window_modes.c) | Windows mode discovery/application |
| Profile helper | [windows_profile.c](windows_profile.c) | Current-user protected profile operations |
| Engine patches | [engine_patches/](engine_patches/) | Selected Godot capabilities, packed data, animation/renderer behavior |

The particle/resource descriptors use the direct C GDExtension ABI. They point at `res://.cache/native-kernel/nwn-particle-kernel.dll` and `res://.cache/native-resource-index/nwn-resource-index.dll`; generated binaries/API files are not distributed as source.

A header's presence does not prove its path is selected. Use the registered API, callers, runtime arguments, and actual capability observations together.

## Build and reuse

From repository root in PowerShell 7:

```powershell
.\godot-client\tools\build-particle-kernel.ps1
.\godot-client\tools\build-resource-index.ps1
.\godot-client\tools\build-window-modes.ps1
```

MSVC x64 and the Windows SDK are required. Builders verify the pinned official Godot 4.7.2 console executable, dump its C ABI header/API JSON when needed, check precision/version/relevant type sizes, then compile. The particle path uses strict floating-point optimization rather than fast-math reassociation.

Normal launch uses [ensure-particle-kernel.ps1](../tools/ensure-particle-kernel.ps1) and [ensure-resource-index.ps1](../tools/ensure-resource-index.ps1) to verify/reuse manifests or rebuild when inputs change. `-CheckOnly` verifies preparation without authorizing compilation. Kernel inputs include included `.hpp/.inc` files, not just the main translation unit.

Build manifests identify source, API/header, compiler, engine, and resulting DLL. Preserve them with accepted artifacts. A source-only change and an installed native change are different states.

## Standard versus accepted Core E

[client-runtime-lock.json](../client-runtime-lock.json) defines the reproducible Standard engine recipe. [runtime-lock.json](../runtime-lock.json) pins the official editor/API input. The accepted Core E executable is a separate custom build checked by [native-performance-runtime.cjs](../tools/native-performance-runtime.cjs).

Ordinary gameplay requires the **exact accepted Core E engine/movement DLL pair** in [accepted-core-e-movement.json](../tools/accepted-core-e-movement.json). Rebuilding the DLL from current source does not automatically re-accept it. Hash/size/capability rejection is intentional; use a compatible prepared bundle or explicit Standard route, not modified proof hashes.

Do not rebuild shared outputs beneath a running retained client. Both primary GDExtensions declare `reloadable = false`. Keep ABI compatibility, registration, engine features, runtime identity, and actual world-owner observations separate.

## Threading, arithmetic, and ownership

The original vertex-only API retained no scene state, but newer native services have explicit records, pose/scene boundaries, handles, caches, and lifecycle. Do not extend the historical “stateless static method” description to the whole DLL.

Each API needs its own threading/ownership contract. Data-only worker operations cannot mutate live scene owners. Render publication must use the supported Godot/RenderingDevice boundary. Validate field layouts, counts, byte widths, owner lifetimes, and capability ABI before crossing typed/native boundaries.

Particle arithmetic preserves original coordinate/quaternion conventions, rounding, RNG/event order, atlas/colour packing, and emitter behavior where required. Optimizing a shared buffer or pose input must preserve exact lifetime and invalidation, including negative transforms, attachment changes, cancellation, pause, and travel.

## Other executable helpers

[build-network-crypto.ps1](../../scripts/build-network-crypto.ps1) builds the crypto pipe helper from a clean pinned libhydrogen checkout. [build-content-reader.ps1](../../scripts/build-content-reader.ps1) builds the read-only SQLite/Zstandard NWSync helper. They are separate executables under `tooling/native/`, not GDExtensions.

The portable builder copies these, the DPAPI helper, display helper, native libraries, and app-local runtime DLLs. See [Portable Windows](../../PORTABLE-WINDOWS.md) for its current payload rather than assuming a PCK contains executable dependencies.

## Evidence and limitations

Earlier vertex/arithmetic fixtures checked exact original words, malformed input, GPU surfaces, attachment/lifecycle behavior, and small owned-server paths. Their large isolated arithmetic improvements are historical component results, not current whole-game FPS.

Current acceptance must pin the actual source/engine/DLL, verify required capabilities, exercise the real consumer, compare visual/server outcomes where relevant, and confirm cleanup. Headless parsing, class availability, graphical pixels, and representative performance are different gates.

[Rendering](../../docs/rendering.md) explains integration; [storage](../../docs/resources.md) explains resource/index residency; [performance](../../docs/performance.md) explains measurement.
