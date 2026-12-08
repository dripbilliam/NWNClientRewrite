# Development and validation

The supported development workflow is Windows x64 with PowerShell 7. The active application is Godot; npm frontend commands still operate the earlier Electron/Three.js viewer. Commands run from the repository root unless stated otherwise. Reviewed against build/launch scripts on **December 4, 2026**.

## Prerequisites

| Input | Purpose |
| --- | --- |
| PowerShell 7 (`pwsh`), Git for Windows, Node.js/npm | Launch/build orchestration and protocol host. Node 22 is the documented tooling baseline. |
| MSVC x64 tools and Windows SDK | Extensions, display/profile helpers, crypto helper, and content reader. Builders discover Visual Studio through `vswhere.exe`. |
| Network access during setup | Pinned Godot/engine-build downloads and npm dependencies |
| Owned supported NWN:EE installation and key | Resources, network build identity, authentication |
| NWN Documents/profile and required server content | Local HAK/TLK/content and optional installed NWSync reuse |
| Local `references/` sources where required | Separately built helpers below; these sources are ignored by Git |

Development currently derives the installation from `../FullDecomp/NwnRootInstall` relative to the repository root. The bootstrap probes Windows Documents for `Neverwinter Nights.0` and `Neverwinter Nights`. These are workspace assumptions. The [portable launcher](../PORTABLE-WINDOWS.md) provides explicit game/profile/data selection.

## Setup and launch

```powershell
npm ci
.\godot-client\tools\setup.ps1
```

Setup verifies/downloads the pinned official Godot executables, prepares the patched **Standard** runtime, and builds the Windows profile helper. It refreshes the NWSync reader when both expected SQLite/Zstandard source trees exist. The Standard recipe downloads its own compiler/Python/SCons inputs, separately from MSVC helper builds.

Prepare the following runtime and helper inputs before multiplayer:

| Component | Entry | Input/output |
| --- | --- | --- |
| Standard engine | [ensure-client-runtime.ps1](../godot-client/tools/ensure-client-runtime.ps1) | `client-runtime-lock.json`; output `.tools/client-runtime/` under Godot |
| Particle/native kernel | [ensure-particle-kernel.ps1](../godot-client/tools/ensure-particle-kernel.ps1) | Verified engine API and MSVC; `.cache/native-kernel/` |
| Resource index | [ensure-resource-index.ps1](../godot-client/tools/ensure-resource-index.ps1) | Verified engine API and MSVC; `.cache/native-resource-index/` |
| Display/profile helpers | [build-window-modes.ps1](../godot-client/tools/build-window-modes.ps1) | MSVC/SDK; Godot cache/tools roots |
| Network crypto | [build-network-crypto.ps1](../scripts/build-network-crypto.ps1) | Clean `references/libhydrogen` at the builder's enforced revision; `tooling/native/` |
| NWSync reader | [build-content-reader.ps1](../scripts/build-content-reader.ps1) | SQLite in `references/nwnxee-unified/NWNXLib/External/sqlite3`, Zstandard in `references/neverwinter.nim/neverwinter/private/zstd/lib`; `tooling/native/content-reader/` |

The launcher checks/builds display, particle, and resource-index components. Crypto/content-reader preparation is separate. See [native builds](../godot-client/native/README.md) for ABI/manifest contracts.

On a prepared workspace:

```powershell
.\godot-client\join-native.ps1
```

Ordinary gameplay verifies the exact accepted **Core E engine and movement DLL**. These artifacts are pinned by [accepted-core-e-movement.json](../godot-client/tools/accepted-core-e-movement.json). Prepare that pair separately. For a checkout using the runtime built by setup, select Standard explicitly:

```powershell
.\godot-client\join-native.ps1 -PerformanceRuntime standard
```

The launcher opens the main menu; Multiplayer starts server admission. [The launch guide](../godot-client/README.md) covers localhost fixtures and flag discovery. [Portable Windows](../PORTABLE-WINDOWS.md#runnable-windows-preview) covers preview packaging.

## Troubleshooting

| Symptom | Inspect next |
| --- | --- |
| Verified executable/DLL mismatch | Selected pair and accepted pin. Rebuilding a shared DLL can invalidate Core E. Prepare a compatible bundle or explicitly select Standard; retain the existing pin and prepare a matching bundle. |
| Missing official engine/API | Setup output, `runtime-lock.json`, engine expected by the builder |
| MSVC/SDK unavailable | C++ build tools, `vswhere.exe`, SDK headers/libraries |
| Missing crypto/NWSync helper | External source tree and corresponding builder above |
| Unsupported game build/missing archives | Installation's `bin/win32/nwmain.exe`, `build.txt`, base data; [research baseline](research.md#original-target) |
| Menu works, entry stalls | Run identifier, host/native reports, content/admission stage; [networking](networking.md). Capture the failed run before retrying, including the last completed entry stage. |
| Portable startup failure | Data folder's `logs/startup-error.txt` and `portable-*.host.log`; [portable troubleshooting](../PORTABLE-WINDOWS.md#troubleshooting) |

Issue reports should include the run name, runtime, stage, and sanitized error. Keep keys, protected credential records, tokens, and private server data out of reports.

## Validation by change type

Local tests, fixtures, captures, and generated reports are ignored and were removed from version control. `npm test` invokes Node test discovery; a fresh clone does not contain the historical full suite. Use available harnesses deliberately and report unavailable fixtures.

| Change | Appropriate validation |
| --- | --- |
| JavaScript/protocol | Relevant local tests with `node --test <file>`; inspect side effects first |
| Native data/rules/controls | Feature-specific headless/copied-source harness with current pins |
| Rendering/UI/audio | Graphical/device fixture with matching settings and visual/listening review |
| Multiplayer | Unchanged owned server, real controls, received results, independent exports where applicable |
| Interoperability | Original and replacement clients together on the same owned server |
| Wiki | `npm run build --prefix wiki`, then `npm run check --prefix wiki` |
| Markdown | Relative links, heading anchors, command paths, generated-flag consistency |

Use fresh names and retain failed receipts. Inspect a harness's network and graphics setup before running it. Use graphical runs for FPS and received server results for action checks. See [performance](performance.md).

## Workspace and historical evidence

Preserve dirty/staged work, profiles, unrelated processes, and accepted artifacts. Do not rebuild shared DLLs or replace a runtime during a retained session. Public-server login/chat/gameplay remain user-controlled unless authorized for the task. Preserve focus/pointer; use unfocused secondary-monitor fixtures when available and avoid competing GPU work during manual play.

Original executables/analysis databases are read-only inputs. Keep generated evidence local with source paths and SHA-256 manifests. Older reports may live under `backups/repo-evidence/`; consult [the archive guide](archive.md). Reproduce old checkpoints in an isolated historical tree with their pinned sources/fixtures. Do not restore old notes over current guides or rewrite receipt hashes for later code.
