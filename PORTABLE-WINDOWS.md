# Portable NWNAnalog for Windows

Ship a Windows x64 ZIP that opens through `NWNAnalog.exe`. The folder contains a pinned Godot engine and game PCK, the existing multiplayer host and its private Node runtime, and the native components they call. The app discovers or asks for the user's supported Neverwinter Nights installation on first launch. The player needs neither a checkout nor a separately installed developer runtime.

This is a distribution plan for the current mixed client. Keep its protocol, character selection, NWSync, and scene publication behavior. A single-file download can be added later by extracting this same tested payload.

## Why the current launch needs the workspace

| Owner | What the current client uses | Portable replacement |
| --- | --- | --- |
| Developer launcher | `join-native.ps1` checks or builds the window-mode helper, particle kernel, and resource index, then locates Electron under `node_modules`. | Run those build and verification steps on the release machine. Start the packaged components by absolute paths resolved from the launcher. |
| Electron bootstrap | `native-session-bootstrap.cjs` opens a hidden settings broker, resolves Electron's Documents and app-data directories, and derives the game install from `../FullDecomp/NwnRootInstall`. It starts `node` through PATH. | Move path selection and the small broker to a packaged startup module. Launch a known private Node executable. Keep current broker operation names and endpoint behavior. |
| Multiplayer protocol host | `native-session-host.cjs` owns the browser, admission, network game session, character previews, vault and native world bridge. It loads the protocol modules in `electron/` and `src/`, and imports tools from the repository. Its normal startup prepares source-hash reports from the checkout. One recorded session loaded 184 tracked protocol modules and pinned 1,067 source files. | Create a production host entry point with a closed module list built from reachable imports and exercised lazy routes. Keep the wire implementation. Put source pinning, comparison branches, test fixture loaders and replay capture in the development launcher. Verify release files against a build manifest. |
| Godot | The standard launch uses the custom engine selected by `client-runtime-lock.json` with loose scripts from the project. The existing `NwnReleaseTest.pck` has a test boot scene that attaches a requested SceneTree script. | Ship that engine's supported production feature set with a fixed boot entry. Build a player PCK from an explicit allowlist of scenes, scripts, data, shaders, and published UI resources. Any `tools/` modules imported by production are real dependencies until moved or migrated. |
| GDExtensions | `nwn-particle-kernel.dll` and `nwn-resource-index.dll` currently live in `res://.cache/`. The release-test pack rewrites the extension descriptors to absolute DLL paths in this checkout. | Stage both DLLs and extension descriptors with paths that resolve in the exported layout. Pin the engine ABI and check the PE dependency closure on a clean machine, including any non-system DLLs. |
| Display helper | `native_window_settings.gd` executes `res://.cache/native-window/nwn-window-modes.exe` and verifies it with a build manifest, C source and PowerShell builder. | Ship the executable under `runtime/bin` and verify its hash using the release manifest. Source and compiler checks belong on the build machine. |
| Credential helper | `nwn-windows-profile.exe` already provides current-user DPAPI for version 3 login profiles. Older profiles can use Electron's safe storage. | Use the existing native helper and framed private pipes. Keep the protected format for newly entered keys. Players can re-enter keys in a fresh portable profile. |
| Network crypto helper | `electron/network_crypto.mjs` starts `tooling/native/nwn-network-crypto.exe` for the existing multiplayer handshake and session protection. | Ship this separately from the Windows credential helper and pass an explicit absolute executable path. Keep its pipe contract and owned test coverage. |
| Installed NWSync reader | The protocol host and Godot resource sources use `tooling/native/content-reader/nwn-content-reader.exe`. It reads the stock SQLite-backed NWSync store and exposes resources to the existing loaders. | Ship the verified reader, resolve its path centrally and pass it to both roles. Keep its source database read-only and downloads in app-owned storage. |
| Windows runtime and graphics | Inspection of the current PE import tables found `MSVCP140.dll`, `VCRUNTIME140.dll`, and `VCRUNTIME140_1.dll` in the extension libraries. The mode and profile helpers also use `VCRUNTIME140.dll`. The normal renderer selects Vulkan. | Support the inspected Windows x64 runtime closure. Supply the approved app-local VC++ files in the actual loader search directories or verify compatible statically linked builds. Validate OS and GPU driver dependencies dynamically on a clean machine. App-local runtimes need updates through the app release process. [Microsoft VC++ deployment documentation](https://learn.microsoft.com/en-us/cpp/windows/deployment-in-visual-cpp) |
| Original NWN data and build identity | The current client mounts the user's archives and localized tables and reads build identity from installed `bin/win32/nwmain.exe` and `build.txt`. The multiplayer reader currently accepts one exact original executable hash. | Validate the selected install before starting multiplayer and explain missing or unsupported builds clearly. Broaden supported builds only after separate compatibility validation. |
| Mods and local content | Workshop discovery reads Steam library metadata. The resource catalog can also read the stock profile's HAK, TLK, modules, music, ambient data and existing NWSync content. Local-vault admission uses the existing server policy and owned vault. | Offer an optional stock profile and Workshop/content folder. Preserve resource precedence, disabled mods and server-vault rules. External content remains at its selected location. |

The stock Electron browser renderer, Three.js viewer, Vite, VS Code, compilers, SCons, debugger, Tracy, REA/Ghidra, replay files, decompilation artifacts, reports, and test servers are development or research inputs. Verify the production dependency closure before dropping any currently imported module, including modules under directories with misleading names.

Source entry points include [the launcher](godot-client/join-native.ps1), [the bootstrap](godot-client/tools/native-session-bootstrap.cjs), [the host](godot-client/tools/native-session-host.cjs), [runtime selection](godot-client/tools/native-engine-runtime.cjs), [the pack generator](godot-client/tools/prepare-release-pack.gd), [installed network build](electron/installed_network_build.mjs), and [resource lookup](electron/installed_network_resources.mjs).

## Files and storage

Proposed first release layout

```text
NWNAnalog/
  NWNAnalog.exe
  release-manifest.json
  licenses/
  runtime/
    godot/
      NWNClient.exe
      NWNClient.pck
      native/
        nwn-particle-kernel.dll
        nwn-resource-index.dll
    node/
      node.exe
    host/
    bin/
      nwn-content-reader.exe
      nwn-network-crypto.exe
      nwn-windows-profile.exe
      nwn-window-modes.exe
  Data/
    config/
    vault/
    cache/
    logs/
    sessions/
```

The launcher establishes `appRoot` from its executable, independent of the current working directory. It passes a single resolved paths configuration to the host and Godot. `Data/` is created beside the app on first use. Offer an explicit alternate writable location, such as `%LOCALAPPDATA%\NWNAnalog`, for read-only install folders and shared or removable drives. If an alternate root is chosen for a read-only bundle, use a small per-user location file to remember the choice and show its path alongside the data root in startup diagnostics. Keep library paths, working files and external game assets separate.

| Data | Current location or behavior | Proposed location |
| --- | --- | --- |
| Install and optional stock profile | Sibling `FullDecomp/NwnRootInstall`. Bootstrap probes `Documents/Neverwinter Nights.0` and `Neverwinter Nights` for an existing NWSync database. | Record explicit `stockInstall`, `stockProfile`, and `modsRoot` in `Data/config/paths.json`. Offer validated discovery candidates and Browse. Moving the folder prompts for a new external path when needed. |
| Network settings and profiles | Electron app data, `client-settings.json`. | `Data/config/client-settings.json`, with versioned atomic saves and metadata-only startup diagnostics. Start clean on first launch. |
| Windows protected keys | DPAPI-protected records in `client-settings.json`, with an Electron legacy protection path. | Protect new values with the bundled helper. Copying a portable folder across accounts or machines can require signing in again. Keep the nonsecret profile name and other settings when a saved key cannot be opened. [Microsoft DPAPI documentation](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata) |
| Godot UI preferences | `user://native-options.cfg`, `native-menu-layout.cfg`, `native-character-lobby.cfg`, and other renderer-local preferences. | Route Godot's writable settings to `Data/config/`. Use the declared root consistently for layouts, key bindings, chat and per-character UI. |
| Local character vault | Electron settings directory, `network-characters/entries` and `blobs`. The install also supplies pregenerated BIC assets. | `Data/vault` retains the current UUID and hash-based layout. Keep pregenerated and optional stock local-vault input separate from the app-owned writable vault. Server-vault characters stay on the server. |
| Server content | Client cache under the selected stock profile's `replacement-client/server-content`. Installed NWSync reuse reads `stockProfile/nwsync`. | Write downloads and manifests to `Data/cache/nwsync`. Read-only stock reuse is optional. Preserve checksum validation, cancellation, and archive precedence on cold and warm joins. |
| Prepared assets and appearance | Godot `user://native-prepared-v2`, `native-original-bytes-v1`, and `character-appearance-v1`. | `Data/cache/` subdirectories for prepared data, original bytes and cached appearance. Use versioned caches and keep them replaceable independently of the app and vault. |
| Logs | Workspace `godot-client/reports` and runtime logs. | `Data/logs` with rotation. Gate full diagnostic captures behind a developer launch and keep credentials and tokens out of all logs. |
| Per-session files | OS Temp launch ticket for the loopback connection and checkout-relative BIC preview files. The Godot entry currently requires both a ticket and a report destination. | Use a fresh private session directory under `Data/sessions` or a declared per-user temp root. Keep tickets and preview blobs short-lived and clean them up after stop, crash recovery or a newer selection. |

The distributable should contain our runtime, authored payload and redistributable third-party files with their notices. Require the user's supported original game installation for base game binaries, archives, fonts, models, textures, dialogue and audio. Obtain server and Workshop content through their normal sources. Audit provenance and distribution terms for all shipped inputs before release.

Storage implementations include [Windows profile protection](electron/windows_profile_protection.mjs), [settings](electron/client_settings.mjs), [character vault](electron/network_character_vault.mjs), [NWSync content](electron/nwsync_content.mjs), and [the native client startup](godot-client/native_live_world.gd).

## Passing paths to the existing readers

The Godot catalog already mounts archives, loose directories and NWSync from supplied paths. It expects files such as `data/nwn_base.key` relative to the selected stock install. The host resource code also accepts explicit install, profile, mods and cache directories. Keep those interfaces and the game’s relative file layout. [Godot catalog](godot-client/systems/native_data/resource_catalog.gd) · [Session catalog](godot-client/systems/native_data/session_catalog.gd) · [Host resource setup](electron/installed_network_resources.mjs)

Resolve the bundle, writable data and selected stock paths once when launching. Today the bootstrap and host each derive a stock install from the checkout. The installed session also lets `NetworkPeer` and `NWSyncContent` use their default helper paths, although both support injection. Pass the packaged crypto and content-reader executables through those existing interfaces and forward the resolved paths during reconnect and portal travel. Pass the same roots and content-reader path to Godot when building its catalog. [Bootstrap](godot-client/tools/native-session-bootstrap.cjs) · [Installed session](electron/installed_network_session.mjs) · [Native session host](godot-client/tools/native-session-host.cjs)

## Folder versus one file

| Format | Consequences |
| --- | --- |
| Portable ZIP with EXE | One download and one executable to click after extraction. The PCK, engine, DLLs, helpers and Node host have explicit versions and paths. It supports independent diagnostics, signing and rollback. This is the first release target. |
| Self-extracting EXE | One executable to download. It still expands runtime files for execution, and needs a verified extraction cache, update and cleanup behavior, disk space and signing. Consider it after the ZIP passes the same relocation tests. |
| Single running binary | Embedding the Godot pack alone leaves the host, reader and native libraries to solve. A fully consolidated app needs further embedding or replacement of those processes and additional interoperability verification. Godot documents Windows signing and antivirus considerations for embedded packs. [Godot Windows export documentation](https://docs.godotengine.org/en/stable/tutorials/export/exporting_for_windows.html) |

Packaging the existing Electron broker with a private Node runtime is a reasonable short proof if needed. It carries Chromium even though the bootstrap creates no browser window. The target layout uses the existing DPAPI helper and protocol host in a private Node runtime, with a small Windows launcher. Neither option needs a protocol rewrite. [Electron application packaging](https://www.electronjs.org/docs/latest/tutorial/application-distribution/)

## Implementation sequence

1. **Centralize launch paths.** Introduce a versioned paths descriptor with app root, data root, install, optional profile and mods, resource reader, display helper, and engine/pack paths. Make the broker, host and native clients consume it. Start with a single supported install build and useful failure messages.
2. **Create a production entry and manifest.** Keep the developer launcher and existing diagnostics in their own entry. Make the production host load an enumerated module graph, use one fixed Godot boot scene and resolve the extension and helper paths in the actual exported layout. Use the pinned Windows release engine and its compatible DLLs. Verify hashes at build time and check immutable bundle files at launch without walking source trees.
3. **Provide the Windows launch experience.** Build `NWNAnalog.exe` as a GUI launcher that starts the private broker and host, then starts Godot with the same authenticated local bridge. Use absolute child paths, keep secrets on private IPC channels, supervise helper shutdown, and surface early failures where the player can see them.
4. **Package and rehearse.** Stage the allowlisted payload from clean build outputs, generate checksums and notices, test relocation, then verify in a clean Windows VM. Deliver the ZIP only when the complete multiplayer matrix passes. Optional compact packaging can reuse this manifest and payload.

## Clean-machine acceptance

| Check | Pass condition |
| --- | --- |
| Cold start | Extract the ZIP on a standard Windows user account with no checkout, Node installation, Godot editor, PowerShell build scripts or compiler. Double-click `NWNAnalog.exe` and reach the menu without a build. |
| Relocation | Launch from Downloads, a path with spaces and non-ASCII characters, and a shortcut with another working directory. Move the bundle and the stock install independently. Change drive letters and repeat after updates with prior user data present. |
| Access trace | Exercise launch, browser, local server join, travel and shutdown while collecting process and filesystem activity. App processes read the shipped runtime, declared game/profile/mod inputs and normal OS facilities. App-owned writes stay under the selected data and session roots. No reliance on workspace artifacts, junctions, hidden test inputs or PATH tools. |
| First-run paths | Browse to a supported install and verify asset loading. Exercise missing, incomplete, moved, unavailable and unsupported installs and a read-only app folder. Errors name the failing component and the corrective action. |
| Profiles and vault | Enter a test key, switch profiles, restart, and confirm no key appears in a report, process arguments or filesystem trace payload. Copy the app to a second Windows account or VM and confirm that key re-entry keeps the nonsecret profile and vault. Validate local- and server-vault selection with a server that enforces each policy. |
| Gameplay and content | On owned servers, exercise browser and direct connect, authentication, character list and preview, create/play/reconnect with a server-vault character, local export where allowed, cold NWSync download, warm reuse, stock-cache reuse, cancellation, area travel and disconnect. Verify asset precedence and compare the world with the current accepted client. |
| Native components | Verify the selected engine and both extensions load, resolution/display settings work, codecs and resource reading work with the installed game and NWSync, and the normal renderer feature set is enabled. Fail clearly when a required helper is missing or mismatched. |
| Shutdown and updates | Exit from menu or gameplay, interrupt startup and kill a child during a test. Confirm no orphaned listeners or helpers, safe preview/ticket cleanup, and durable vault/profile data. Replace the immutable payload and test rollback while retaining `Data/`. |

Public-server acceptance is outside this audit. All runtime gates above can begin with owned fixtures and are separate from any future live server test.

## Runnable Windows preview

From the repository root on the prepared Windows build machine, run:

```powershell
node godot-client/tools/portable/build-preview.cjs
```

The builder verifies and packages the exact accepted Core E engine and movement DLL. It writes the ZIP to `godot-client/.cache/portable-preview/`. Use `--runtime=standard` for a separately labeled Standard preview, or pass `--output=<directory>` to write the result elsewhere. The package records the selected runtime in its manifest, and the launcher uses it for Play and the headless menu smoke check.

Extract the full ZIP and open `NWNAnalog.exe` for Play, Settings, Back Up, and Exit. Settings offers detection and manual selection for the supported original game installation and its Documents folder, plus a separate writable application data folder. The selected data root holds settings, logs, downloads, and backups. The bundled private Node host and Windows profile protection support the existing multiplayer client. For gameplay from the development checkout, use the [normal client launcher](godot-client/README.md).

First-run setup can offer a Documents backup. Back Up is also available from the launcher or Client Options → Interface → Back up NWN Documents. File Explorer copy uses Windows' copy dialog by default. Quiet Copy uses one rate-limited worker (1–64 MiB/s, starting at 8 MiB/s) with overall and current-file progress, file logging, Pause, Resume, and Cancel. Include NWSync cache is an explicit opt-in.

Backups keep ordinary files, hidden files, and empty directories, and skip linked and offline cloud entries. The package and selected data folder are excluded when nested in the source. Incomplete or canceled copies retain their `.partial` suffix. Completed copies receive their final folder name.

An earlier Standard preview reached its logical menu and shut down cleanly in an offline smoke test from a Unicode path with an unrelated working directory and system Node absent from PATH. That test verified 1,917 payload hashes and a disposable Documents backup. [Clean-machine acceptance](#clean-machine-acceptance) remains the release gate.

## Evidence from the existing test package

- Copied the existing engine and PCK from release-test fixture `0ab32401253aba31` to a new folder containing spaces. Started the engine headless from an unrelated working directory with no `--path` or protocol host. The packed menu-builder fixture passed 40 checks and made zero public connections. The development checkout remained available to the process. [Relocation result](godot-client/.cache/portable%20audit%20bf558e42/relocation-summary.json)
- This historical pack is 221,673,744 bytes with 3,526 enumerated source inputs, including 1,276 test files and 1,449 tool files. Its extension descriptors still point at absolute paths in the workspace. The successful boot proves that a moved EXE can read its PCK. The absolute dependencies and the missing production host bundle prevent a clean-machine portability claim. [Pack generator](godot-client/tools/prepare-release-pack.gd)
- The launcher's broader build-dependent packaging script uses workspace-linked evidence and runtime files. The current release selector checks the package against a project cache location. Together these confirm where the production build and launcher must stop reusing development machinery. [Release-test preparation](godot-client/tools/prepare-release-test.ps1) · [Runtime verification](godot-client/tools/native-engine-runtime.cjs)
- Passed 42 headless checks with both the NWSync fixture and a copy of the SQLite helper under a path with spaces and a non-ASCII character. The probe exercised manifest mounting, direct SQLite payload reading and worker asset decoding. The original probe reached the reader count check with zero payload readers because the same bytes were already resident. The revised probe explicitly forces a SQLite payload read before checking the bound, and observed one reader. This exercises the supplied paths with the project still available. [Reader probe result](godot-client/.cache/portable%20data%20caf%C3%A9%2011250cd5/direct-sqlite-report.json) · [Reader probe log](godot-client/.cache/portable%20data%20caf%C3%A9%2011250cd5/direct-sqlite-engine.log)
