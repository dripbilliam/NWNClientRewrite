# Native client launch guide

The client opens a Godot main menu backed by the retained multiplayer host. Choose **Multiplayer** to browse or enter an address; launching does not join. You need your own supported NWN:EE installation, valid multiplayer key, and required server content.

Reviewed against the launcher on **December 4, 2026**. Commands run from the repository root in PowerShell 7.

## Normal launch and first setup

Follow the [development checklist](../docs/development.md#setup-and-launch) for compilers, native helpers, and external sources.

```powershell
npm ci
.\godot-client\tools\setup.ps1
.\godot-client\join-native.ps1
```

Development expects the original installation at `../FullDecomp/NwnRootInstall` and discovers a NWN Documents folder. Its hidden Electron bootstrap brokers protected settings; Godot renders the world/UI and Node owns multiplayer services. The [portable preview](../PORTABLE-WINDOWS.md#runnable-windows-preview) provides explicit folder selection without a checkout.

## Runtime selection

| Route | Selection/use |
| --- | --- |
| `.\godot-client\join-native.ps1` | Ordinary policy: verified Core E engine/movement DLL, separate rendering thread, built-in light input, detailed profiling off |
| `.\godot-client\join-native.ps1 -PerformanceRuntime standard` | Explicit Standard engine prepared by setup |
| `-EngineRuntime editor` or `-EngineRuntime release` | Explicit development/historical routes; release may prepare a test package |
| `-RenderProfile legacy` | Diagnostic rollback; changes lighting/particle composition |

The ordinary policy is resolved centrally. PowerShell's literal parameter defaults are not the final gameplay defaults. Explicit selections and `NWN_GODOT_RUNTIME` remain authoritative.

Core E is an exact accepted engine/DLL pair checked against [its pin](tools/accepted-core-e-movement.json). Setup builds Standard and does not recreate that pair. Rebuilding a shared DLL can invalidate it; do not edit hashes to bypass verification. [Engine recipe](client-runtime-lock.json) · [Official API pin](runtime-lock.json) · [Native builds](native/README.md)

## Flag discovery

```powershell
.\godot-client\join-native.ps1 -ListFlags
node .\godot-client\tools\native-client-flags.cjs --list-flags --json
```

These commands start no client and build no native outputs. [CLIENT-FLAGS.md](CLIENT-FLAGS.md) is generated from the registry/parser inventories. Some listed controls belong to isolated or native-only entry points; listing does not prove ordinary forwarding or binary support.

Runtime, render thread, loading pipeline, collision, preparation workers, render profile, and saved quality settings are separate choices. Inspect the startup manifest and actual native observations.

## Owned localhost work

For ordinary client use restricted to owned localhost:

```powershell
.\godot-client\join-native.ps1 -LocalOnly
```

For DensePerf, generate the base fixture only if needed, then start its owned server:

```powershell
node .\scripts\create-dense-server-fixture.mjs
.\scripts\dense-performance-server.ps1 -Action Start
.\godot-client\join-native.ps1 -LocalOnly -Server 127.0.0.1:5123
```

Connect to `127.0.0.1:5123` in Multiplayer. `-Server` supplies the address without bypassing the menu. The script uses the pinned installation and writes under `runtime-logs/`.

Use `-Action Status` and `-Action Stop` for its owned instance. Prepared variants are `-Showcase` (5133), `-SettingsHub` (5134), and `-NWSyncLab` (5136); retain the same variant switch for Start/Status/Stop. See [server configuration](../scripts/dense-performance-server.ps1).

`join-local.ps1` is the guarded Prelude smoke harness on UDP 5121. Feature modes such as ActionCheck/CreationCheck require exclusive fixtures/credentials/runtime selections; they are not ordinary shortcuts.

## Options and prework

The native options shell provides categories, search, draft/save/cancel, graphics presets, display/key controls, and storage management. Disabled controls explain unimplemented or role-inapplicable behavior. See [interface](../docs/interface.md).

**Options → Prework** prepares selected content, supports cancel/inspection/clear, and does not join a server. Downloads, verified raw bytes, prepared data, and GPU resources are different tiers; see [storage](../docs/resources.md).

`-ParticleSimReuse` remains an explicit experiment combining quaternion-basis reuse and eligible pool traversal fusion. Scoped shadows-off results include faster movement and slower idle frames.

```powershell
.\godot-client\join-native.ps1 -PerformanceRuntime standard -ParticleSimReuse
```

Direct bootstrap experiments need a current kernel and `--particle-sim-reuse=on`. Prepare a compatible isolated route before rebuilding shared outputs.

## Other routes and references

| Entry | Purpose |
| --- | --- |
| `npm start` | Legacy Electron/Three.js reference viewer |
| `.\godot-client\run.ps1` | Historical capture viewer with prepared local replay |
| Extracted `NWNAnalog.exe` | Portable Windows preview |
| [Entity API](ENTITY-API.md) | Read-only queries and optional authenticated loopback service |

For failures, record run name, runtime, stage, and sanitized error; start with [troubleshooting](../docs/development.md#troubleshooting). [Architecture](../docs/architecture.md), [parity](../docs/parity.md), and [performance](../docs/performance.md) describe ownership and acceptance limits.
