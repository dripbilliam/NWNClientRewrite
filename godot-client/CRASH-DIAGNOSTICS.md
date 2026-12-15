# Client crash diagnostics

Each new native session writes `<run>.crash.json` before starting Godot and an
incremental `<run>.crash-context.jsonl` beside the ordinary session report.
The journal records UTC epoch milliseconds, action kinds, connection/area IDs,
phase transitions, process ID and exit status. It excludes command payloads,
credentials, chat and packets. It keeps up to 2 MiB plus one previous 2 MiB segment,
limits pending writes, and reports dropped records or disk errors without blocking
gameplay. The newest few asynchronous records can be lost if the host itself dies.

The manifest retains SHA256 identities and copies of the exact engine and declared
Windows extension DLLs in `godot-client/.tools/crash-symbols/<sha256>/`. Portable
sessions use `Data/logs/crash-symbols/`. These archives survive later build replacement.
The dump supplies the actual loaded module list; a declared extension is not proof
that it was loaded. Symbol manifests are referenced only for an exact binary hash.

## Enable automatic full dumps on Windows

Run once from **64-bit administrator PowerShell**:

```powershell
& 'Z:\NWNAnalog\godot-client\tools\enable-native-crash-dumps.ps1'
```

This sets per-executable `DumpType=2`, `DumpCount=3` and a dump directory under
`HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps` for
`Godot_native_core_e_win64.exe`, `Godot_native_core_e_atlas_win64.exe`, and
`Godot_client_win64.exe`. Other applications and global WER settings are unchanged.
Use `-DumpDirectory <absolute path>` for an installed/portable client and ensure
the account running the client can write there. Use `-ExecutableNames` for other
engine names. `-CheckOnly` verifies without changing settings. Local launcher
manifests record whether that executable's full-dump policy is configured.

Normal Windows gameplay also loads a small Node-API helper before spawning Godot.
It clears inherited `SEM_NOGPFAULTERRORBOX` and uses an inherited cleanup job without
libuv's `DIE_ON_UNHANDLED_EXCEPTION` flag. Godot is spawned detached from libuv's
default job but remains in the helper's job, so host exit still closes the engine.
The helper builds once with local MSVC/Windows SDK tools and records its source and
binary hashes in `.tools/crash-reporting/receipt.json`; packaged clients should ship
that helper and receipt. A missing compiler or failed job assignment is recorded
as `crashContext.processReporting: unavailable`, not claimed as working capture.
Owned/headless/debugger probes retain their original launch behavior.
Run `godot-client/tools/check-native-crash-dumps.ps1` to compile and crash an isolated probe through
the Node launcher and verify the saved dump's full-memory header. This never starts
or terminates a gameplay client. The probe's PDB and exact binary are retained with
its test receipt under `.cache/crash-dump-probe-*/`.

Dumps appear in `godot-client/reports/crash-dumps/`. Windows rotates old dumps
according to the per-executable count. Full dumps can be several GB and contain
process memory, including private data; keep them local when investigating.
WER capture is independent of ordinary error reporting, but attached debuggers,
custom crash handlers, forced termination, and power loss can prevent collection.
See [Microsoft's LocalDumps documentation](https://learn.microsoft.com/en-us/windows/win32/wer/collecting-user-mode-dumps).

## Keep symbols with future builds

`build-native-font-atlas-engine.ps1` now builds optimized code with separate MinGW
debug symbols and archives the exact executable and `.debugsymbols` together.
For a native particle DLL with an MSVC PDB, build a new isolated stage:

```powershell
& godot-client/tools/build-particle-kernel-symbols.ps1 -Stage crash-symbols-v1
```

That stage does not promote a replacement DLL into gameplay. A new binary still
requires the ordinary bundle validation. Its symbols only apply to that new build.
Other build owners can call `save-native-crash-symbols.ps1 -Binary <file> -Symbols <pdb-or-debugsymbols>`
immediately after linking, before replacing or stripping any artifact. Pass only
symbols emitted by that exact link; the archiver hashes and preserves the supplied
pair, it does not prove an arbitrary symbol file belongs to a binary.

The currently installed release engine was built without source-line symbols.
Retaining it now prevents future binary loss, but cannot recreate missing debug
information. Source lines become available after a symbol-enabled build is validated
and selected for gameplay. GNU `.debugsymbols` need a DWARF-aware tool such as GDB;
Windows CDB/WinDbg use MSVC PDBs. Function maps may help existing stripped builds,
but require a verified identical executable layout.

For a future crash, collect the `.dmp`, matching session `.json`, `.crash.json`, both
journal segments, engine log, and the binary-hash archive directories. Inspect the
exception thread and loaded modules against those exact artifacts before attributing
the fault to a subsystem. Do not use a nearby build's symbols.
