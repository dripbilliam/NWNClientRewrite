# Portable NWNAnalog for Windows

The Windows x64 preview bundles Godot, a private Node multiplayer host, native extensions/helpers, and a Windows launcher. Extract the entire ZIP and open `NWNAnalog.exe`. Players need no checkout, separately installed Node/Godot, or compiler.

Reviewed against the builder/bootstrap/launcher on **December 4, 2026**. Preview tooling is implemented; clean-machine and complete multiplayer release acceptance remain separate.

## Runnable Windows preview

On a prepared Windows build workspace:

```powershell
node .\godot-client\tools\portable\build-preview.cjs
```

The default verifies/packages the accepted **Core E engine and movement DLL**. For the separately labeled Standard preview:

```powershell
node .\godot-client\tools\portable\build-preview.cjs --runtime=standard
```

`--output=<directory>` changes the output root; `--workspace=<directory>` selects the source workspace. Default output is a timestamped directory under `godot-client/.cache/portable-preview/` containing the staged `NWNAnalog/` folder and ZIP.

The builder requires prepared runtime/helper outputs, app-local VC runtime inputs, the .NET Framework compiler, and the license matching the Node executable being packaged. It copies `process.execPath`, rather than downloading another Node version.

[Builder](godot-client/tools/portable/build-preview.cjs) · [Accepted pin](godot-client/tools/accepted-core-e-movement.json) · [Build prerequisites](docs/development.md)

## First launch

1. Extract the **entire ZIP** to a writable folder and open `NWNAnalog.exe`.
2. In Settings, detect/browse to the supported game installation and existing NWN Documents folder.
3. Choose a writable NWNAnalog data folder separate from those original folders.
4. Optionally back up Documents before saving first-run setup.
5. Choose Play, enter your own key through Login Profiles, and select a server through Multiplayer.

Play, Settings, Back Up, and Exit are available from the launcher. You need a legitimate supported installation, valid multiplayer key, supported Vulkan driver, and .NET Framework 4.6.2 or newer. Original game assets are not supplied.

Folder detection is a convenience. Startup also validates the installed network build; a folder with `data/` and `bin/` is not sufficient evidence of compatibility. Update Settings after moving the original game or Documents folder.

## Actual payload

The preview ships a **reachable loose Godot project**, not the fixed production PCK proposed in older notes. The builder follows relative JS imports and Godot resource/preload references, then explicitly copies required native outputs. Imports under `tools/` remain dependencies.

```text
NWNAnalog/
  NWNAnalog.exe
  NWNAnalog.exe.config
  manifest.json
  README.txt
  launcher-data.txt                 # saved alternate data-root pointer, if used
  runtime/
    node/node.exe                  # private Node and license
    electron/                      # service modules, not Electron itself
    src/                           # reachable shared format/protocol modules
    godot-client/
      project.godot, main.tscn, ... # reachable scripts, shaders, data
      tools/                       # bootstrap/host/runtime dependencies
      native/                      # descriptors, notices, selected inputs
      .cache/                      # packaged DLLs/display helper and receipts
      .tools/native-core/          # Core E executable in default bundle
    engine/                        # Standard executable/receipt in Standard
    bin/nwn-windows-profile.exe
    tooling/native/                # crypto and content reader
  Data/                            # default writable root; may be elsewhere
```

The builder places VC runtime DLLs beside relevant executables/extensions, writes size/SHA-256 entries to `manifest.json`, records runtime identity, and verifies the staged Core E selection. Chromium is not the portable settings broker.

A manifest is not a signature, upstream provenance audit, or proof that all dynamic routes were exercised. Lazy imports and constructed resource paths still require packaging validation.

## Files and storage

`Data` means the **selected** data root. An alternate root is remembered in bundle-local `launcher-data.txt`; selected game/profile paths are in `Data/config/folders.txt`.

| Location | Contents |
| --- | --- |
| `Data/config/` | Host settings/login profiles, folder selection, import receipt, `network-characters/` vault |
| `Data/cache/nwsync/` | App-owned server downloads/manifests |
| `Data/Godot/` | Redirected APPDATA/LOCALAPPDATA; Godot's application subtree contains native preferences/layouts, prepared/raw caches, and appearance data |
| `Data/logs/` | Bootstrap/host diagnostics and startup errors |
| `Data/sessions/` | Redirected TEMP/TMP and session files |
| `Data/Backups/` | Copies of selected NWN Documents |

Native preferences/caches are not all directly under `Data/config/` or `Data/cache/`. The [storage guide](docs/resources.md) details actual paths, precedence, formats, memory budgets, and invalidation.

Changing the data-root selection does not migrate existing files. Preserve durable settings/vault/native preferences when moving data. Saving an alternate root writes a pointer beside the launcher; a fully read-only bundle workflow remains a release test.

Original archives, Workshop inputs, and installed NWSync remain external. App downloads are not a backup of those sources.

## Import prior NWNAnalog settings

Choose **Import Existing NWNAnalog Settings** in launcher Settings. Select game preferences and saved logins separately, with clients closed so settings are stable.

Each category imports once per data root. The importer backs up replaced portable preferences and retains existing portable logins. Compatible keys remain Windows-protected for the same account; legacy keys can require re-entry. This imports prior NWNAnalog settings, not every original-game preference.

New keys use the native current-user DPAPI helper. Another account/machine can require key re-entry without discarding nonsecret profiles or characters. [Bootstrap/import](godot-client/tools/portable-bootstrap.cjs) · [Protection](electron/windows_profile_protection.mjs)

## Backup and restore

**Back Up** copies selected **NWN Documents** into the data root's `Backups/`. It is also available from Client Options → Interface → Back up NWN Documents. Close the original game first for consistent files.

| Mode | Behavior |
| --- | --- |
| File Explorer | Default Windows copy/progress dialog |
| Quiet Copy | One rate-limited worker, 1–64 MiB/s (initially 8), per-file/overall progress, logging, Pause/Resume/Cancel |

NWSync inclusion is opt-in. Copies retain ordinary/hidden files and empty directories, skip links/offline cloud entries, and exclude package/data folders when nested in the source. Incomplete/canceled copies keep `.partial`; completed ones receive their final name.

For restore, exit both clients and copy required files from a **completed** backup through File Explorer. There is no general automatic restore transaction. Documents backup does not include the separate application data root: back that up separately for portable profiles, characters, and preferences.

[Quiet copy](godot-client/tools/portable/DocumentsBackup.cs) · [Shell copy](godot-client/tools/portable/DocumentsShellBackup.cs)

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Play exits before menu | `Data/logs/startup-error.txt`, then matching `portable-*.host.log` |
| Wrong/moved original folder | Settings → Browse; preserve original relative game layout |
| Protected key unavailable | Re-enter through Login Profiles for the current account |
| Core E mismatch | Complete extracted payload and accepted engine/DLL; do not mix builds |
| Missing DLL/helper | Re-extract the whole package and inspect logs |
| Import is skipped | Per-category receipt for this selected data root |
| Backup ends in `.partial` | Copy did not complete; do not treat it as finished |

A configured launcher supports `--menu-smoke` for headless startup checks. It does not establish graphical/multiplayer acceptance. The current builder also omits the optional Electron movie runtime referenced by the host; movie playback needs separate packaging/acceptance.

## Clean-machine acceptance

| Check | Required result |
| --- | --- |
| Cold start | Standard user, no checkout/Node/editor/compiler; menu from ZIP |
| Relocation | Spaces/Unicode, unrelated working directory, moved bundle/game/profile, changed drives |
| Dependency trace | Shipped runtime, declared external content, OS inputs; no hidden workspace/PATH dependencies |
| Writable paths | Writes stay in selected roots; read-only bundle selection/recovery exercised |
| Profiles/vault | Key re-entry preserves nonsecret data; correct vault policy |
| Content/gameplay | Browser/direct connect, auth, characters, cold/warm NWSync, cancel/reconnect/travel, actual server results |
| Presentation | Renderer/extensions/display, full resources/effects/audio, optional movies |
| Shutdown/update | No orphan helpers/listeners, safe cleanup, durable data, replacement/rollback |

Earlier Standard smoke evidence reached the logical menu from a Unicode path with unrelated working directory and system Node absent from PATH, verified 1,917 payload hashes, and exercised a disposable Documents backup. It does not certify the current Core E payload.

Production PCK delivery, stronger closure/launch verification, signing/provenance/notices, and optional self-extracting packaging remain future work. The folder ZIP is the current concrete preview route.
