# Development and validation

## Setup and launch

The Windows development route uses PowerShell 7 (`pwsh` on PATH), Node.js/npm, Git for Windows, MSVC x64, and the Windows SDK. Your NWN:EE installation, content, and credentials are external inputs. Some native helpers require separately obtained source checkouts in the ignored `references/` directory.

From the repository root, run the setup once for a fresh checkout:

```powershell
npm ci
.\godot-client\tools\setup.ps1
```

Start the client with `.\godot-client\join-native.ps1`. Normal gameplay selects the verified Core E executable and movement DLL, which are local build artifacts. If the verified pair is unavailable, use the prepared standard runtime with `.\godot-client\join-native.ps1 -PerformanceRuntime standard`. [Accepted Core E movement pin](../godot-client/tools/accepted-core-e-movement.json) · [Standard engine build recipe](../godot-client/client-runtime-lock.json)

The client opens the main menu and leaves server selection to the player. For owned localhost work, use the [private-server launch commands](../godot-client/README.md#private-denseperf-server). For the legacy Electron/Three.js viewer, use `npm start`. Its development server and build are `npm run dev` and `npm run build`. The [portable preview](../PORTABLE-WINDOWS.md#runnable-windows-preview) has a separate build and launcher.

## Checks

| Change | Appropriate validation |
| --- | --- |
| JavaScript/protocol | Run available local Node tests explicitly with `node --test <file>`. The full suite is local-only. |
| Native data or controls | Feature-specific copied-source/headless harness |
| Rendering or presentation | Actual graphical fixture with matching source/runtime/settings and visual review |
| Multiplayer behavior | Unchanged owned original server, real controls, received results and independent exports where applicable |
| Interoperability | Original and replacement clients together on the same owned server |
| Wiki/docs | `npm run build --prefix wiki`, then `npm run check --prefix wiki` |

Use fresh run names. Inspect each harness before running it: a filename containing “test” does not imply socket-free or GPU-free execution. Source, engine, extension and settings pins must match the actual run. Do not patch old pins to make changed sources pass.

Keep cold/warm loading, input periods, quiet periods, profiling and menu caps separate. Headless timings, fixture counts and screenshots alone do not establish playable performance.

## Workspace constraints

Preserve existing dirty/staged work, accepted artifacts, failed receipts, unrelated processes and saved profiles. Do not rebuild shared native outputs during a retained session or replace a running client automatically.

Automated server tests use owned localhost fixtures. Public-server login, chat and gameplay remain user-controlled unless explicitly authorized for the particular task. Preserve foreground focus and pointer; graphical fixtures should launch unfocused on a discovered secondary monitor when available. Do not run competing GPU workloads during the user's game or manual comparison.

The original executable and analysis databases are read-only inputs. Do not patch or inject into the game.

## Tooling layout

Godot runtime owners live under `godot-client/systems/`. Historical comparison harnesses live under `godot-client/tools/native_parity/` and `godot-client/tools/native-render-gap/`. Local generated evidence archives live under `backups/repo-evidence/` with repository-relative paths and SHA-256 manifests.

## Historical tools

The [documentation archive](archive.md) preserves the exact original paths and bytes. Older seal/checkpoint scripts may intentionally require those original Markdown inputs. Restore the needed notes into an isolated historical source tree when reproducing a checkpoint; do not recreate hundreds of live notes or rewrite a receipt's historical hashes.

Operational test-input notes remain beside their harnesses. Their presence is a reproducibility exception, not a pattern for new documentation.
