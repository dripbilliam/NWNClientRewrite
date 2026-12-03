# Native client launch guide

From the repository root in PowerShell 7, start the normal client:

```powershell
.\godot-client\join-native.ps1
```

The PowerShell launcher opens the Godot main menu through the hidden Electron settings broker. Choose Multiplayer to browse servers or enter an address. Launching the client does not join a server.

Run the [development setup](../docs/development.md#setup-and-launch) before the first launch from a fresh checkout. Setup builds the standard Windows engine and can refresh the NWSync reader when its SQLite and Zstandard source trees are present. The default launch verifies the installed Core E executable and movement DLL. If that pair is unavailable, use `.\godot-client\join-native.ps1 -PerformanceRuntime standard` to select the engine built by setup. [Core E pin](tools/accepted-core-e-movement.json) · [Standard engine recipe](client-runtime-lock.json) · [Official editor pin](runtime-lock.json)

## Other launch routes

| Route | Purpose |
| --- | --- |
| `.\godot-client\join-native.ps1 -LocalOnly` | Normal client restricted to owned localhost |
| `.\godot-client\join-local.ps1` | Local Prelude smoke harness on UDP 5121 with the saved local test guard |
| `npm start` | Legacy Electron/Three.js reference viewer |
| `.\godot-client\run.ps1` | Historical capture viewer using a prepared local replay |
| [Portable Windows preview](../PORTABLE-WINDOWS.md#runnable-windows-preview) | Build the ZIP and open the extracted `NWNAnalog.exe` |

## Private DensePerf server

The [DensePerf launcher](../scripts/dense-performance-server.ps1) uses the pinned owned installation under `../FullDecomp/NwnRootInstall` and keeps its data in `runtime-logs/`. If the base module is missing, run `node scripts/create-dense-server-fixture.mjs` from the repository root to generate it. Then start the server and open the localhost client:

```powershell
.\scripts\dense-performance-server.ps1 -Action Start
.\godot-client\join-native.ps1 -LocalOnly -Server 127.0.0.1:5123
```

In the client's Multiplayer menu, connect to `127.0.0.1:5123`. Use the server script's `-Action Status` and `-Action Stop` to inspect or stop its owned instance. Select one of `-Showcase` (5133), `-SettingsHub` (5134), or `-NWSyncLab` (5136) for a prepared variant and use the same switch for its status and stop commands. [Fixture builders and server configuration](../scripts/dense-performance-server.ps1)

## Configuration and preparation

Use `.\godot-client\join-native.ps1 -ListFlags` to list launch parameters without starting the client or building native outputs. [CLIENT-FLAGS](CLIENT-FLAGS.md) documents supported controls. The startup manifest records actual engine, thread, light, collision, and loading selections.

Normal gameplay rendering uses the integrated profile. `-RenderProfile legacy` remains a diagnostic rollback. Retain the user's preferences, including particle settings; do not count effects-off results as full-effect acceptance.

To try combined particle simulation reuse with the standard client, add
`-ParticleSimReuse` to the PowerShell launcher. It enables quaternion basis
reuse and eligible pool traversal fusion for that launch. This can improve
movement and has shown slower idle frames in a shadows-off test.

```powershell
.\godot-client\join-native.ps1 -PerformanceRuntime standard -ParticleSimReuse
```

For direct bootstrap launches, rebuild the kernel through
`godot-client/tools/ensure-particle-kernel.ps1` and pass `--particle-sim-reuse=on`.

Main Menu → Options → Prework offers Prepare assets, Cancel preparation, Clear saved prework and saved-file inspection for selected installed/downloaded content. Preparing content is separate from joining.

## Development references

- [Architecture and ownership](../docs/architecture.md)
- [Development and validation](../docs/development.md)
- [Remaining parity work](../docs/parity.md)
- [Current performance](../docs/performance.md)
- [Entity API](ENTITY-API.md)
- [Compiled extensions](native/README.md)
- [Archived feature notes](../docs/archive.md)

Godot owns resource/model/texture preparation, animation, rendering and UI. Transitional Node/Electron services still own protocol/authentication/download/credential responsibilities. This is unfinished multiplayer-first migration, not a complete native single-player campaign replacement.

Feature tests have separate entry paths and limits. Normal-entry evidence, real original-server outcomes, paired original-client checks and representative visual/performance acceptance are required before declaring parity.
