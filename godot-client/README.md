# Native client launch guide

The client opens the Alloy main menu. Choose **Multiplayer** to browse or enter an address. Joining requires your own supported NWN:EE installation, valid multiplayer key and the server’s required content.

Run the following commands from the repository root in PowerShell 7.

## Normal launch and first setup

Follow the [development checklist](../docs/development.md#setup-and-launch) for compilers, native helpers, and external sources.

```powershell
npm ci
.\godot-client\tools\setup.ps1
.\godot-client\join-native.ps1
```

Development expects the game at `../FullDecomp/NwnRootInstall` and discovers the NWN Documents folder. The Electron bootstrap handles protected settings and Node hosts multiplayer services.

## Graphical runtime

The launcher builds the [Alloy host](../alloy-host/README.md) and checks the pinned GUI runtime and native extension. CX renders the menu, HUD and world. Godot hosts the client scripts and application window. If startup fails, the launcher reports the error and stops.

Existing shortcuts can still pass `-AlloyRenderer`. Remove explicit `-EngineRuntime`, `-PerformanceRuntime standard`, `-RenderProfile`, `-Lighting` and `NWN_GODOT_RUNTIME` overrides for graphical play. The separate headless checks run without a graphical renderer.

## Flag discovery

```powershell
.\godot-client\join-native.ps1 -ListFlags
node .\godot-client\tools\native-client-flags.cjs --list-flags --json
```

These commands start no client and build no native outputs. [CLIENT-FLAGS.md](CLIENT-FLAGS.md) is generated from the registry/parser inventories. Some listed controls belong to isolated or native-only entry points; listing does not prove ordinary forwarding or binary support.

Consult the startup manifest for the runtime and features selected by a particular launch.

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

Use `-Action Status` and `-Action Stop` for the owned instance. `-Showcase` uses port 5133. `-SettingsHub` and `-NWSyncLab` both use the shared DensePerf hub on port 5134. See [server configuration](../scripts/dense-performance-server.ps1).

From Dense Performance spawn, head west to the **NWSync Load Leyline** at `(47.5, 39.5)` or continue to the **Animation Test Room** at `(40.5, 39.5)`. The NWSync room requires the prepared hub module and matching local NWSync cache. To rebuild the prepared module, add the owned recording directory and installed SQLite cache with the generator flags `--capture` and `--nwsync-directory`.

In `-SettingsHub`, take the **Settings Test Hub** portal from Dense Performance, then **Client Enhancement Gallery**. Eleven additional rooms cover inventory/loot, nearby interaction/context drawers, target selection, camera profiles and screenshots, chat tools, overhead captions, spellbook/Quickcast/buffs, quickbars and window appearance, outdoor audio, indoor audio, and visual accessibility. Each room has instructions, return travel and a reset viewpoint. Stations provide real server-created loot, NPC speech, a sample conversation, temporary buffs, positional sounds and area music changes. Change the corresponding **Client Options → Enhancements** settings yourself to compare them.

Use a spellcaster with ready spells for the spellbook room and a second player for tells/player-caption interactions. Sample loot is added on demand; repeated use adds another batch. Existing graphics rooms and the dense load labs remain available. The generator `scripts/create-settings-hub-fixture.mjs --output=<unused-directory>/DensePerfHub.mod` builds and checks the expanded module against the prepared Showcase baseline. It refuses to overwrite different existing outputs; replace an owned server's module only while that server is stopped, keeping a backup.

`join-local.ps1` is the guarded Prelude smoke harness on UDP 5121. Feature modes such as ActionCheck/CreationCheck require exclusive fixtures/credentials/runtime selections; they are not ordinary shortcuts.

## Options and prework

The native options shell provides categories, search, draft/save/cancel, graphics presets, display/key controls, and storage management. Disabled controls explain unimplemented or role-inapplicable behavior. See [interface](../docs/interface.md).

**Options → Prework** prepares selected content, supports cancel/inspection/clear, and does not join a server. Downloads, verified raw bytes, prepared data, and GPU resources are different tiers; see [storage](../docs/resources.md).


## Other routes and references

| Entry | Purpose |
| --- | --- |
| `npm start` | Legacy Electron/Three.js reference viewer |
| `.\godot-client\run.ps1` | Historical capture viewer with prepared local replay |
| Extracted `NWNAnalog.exe` | Portable Windows preview |
| [Entity API](ENTITY-API.md) | Read-only queries and optional authenticated loopback service |

For failures, record run name, runtime, stage, and sanitized error; start with [troubleshooting](../docs/development.md#troubleshooting). [Architecture](../docs/architecture.md), [parity](../docs/parity.md), and [performance](../docs/performance.md) describe ownership and acceptance limits.
