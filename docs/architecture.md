# Architecture and ownership

The active application combines desktop Godot with a JavaScript multiplayer host and compiled native components. Godot owns the world, UI, local input, resource preparation, animation, and rendering. The host retains original-server transport, authentication, canonical state, vault/content services, and process coordination. The earlier Electron/Three.js frontend remains a reference application.

Reviewed against source on **December 4, 2026**. Packaging and language choice are separate: the portable preview runs without Electron while still using Node for multiplayer services.

## From launch to a world

1. **Verify the runtime.** Development checks native helpers and resolves the engine. Ordinary gameplay selects the accepted Core E engine/movement DLL; explicit runtime choices take precedence.
2. **Open settings and start the host.** Development uses a hidden Electron bootstrap as settings/credential broker. Portable uses its private Node bootstrap and Windows profile helper. Both retain the settings-broker contract.
3. **Open the native menu.** The host starts `native_session_world.gd` with an authenticated loopback bridge. The user chooses Multiplayer and a server; opening the menu does not join.
4. **Admit the connection/content.** The host handles authentication, policy, character selection, and required content. Godot constructs a session catalog of installed and admitted resources.
5. **Accept state and prepare presentation.** Full/delta frames feed client-known state. Workers prepare original formats; scene owners publish terrain, objects, creatures, effects, and UI.
6. **Apply received outcomes.** Native controls issue typed requests. Server responses update the world and menus; the server decides the result.

```mermaid
flowchart LR
    L[Development or portable launcher] --> H[Settings broker and Node host]
    S[Original NWN server] <--> H
    H <--> G[Godot session and UI]
    A[Owned installation and admitted content] --> C[Catalog and asset workers]
    C --> W[Scene publication and rendering]
    G --> W
```

## Source ownership

Paths are relative to the repository root.

| Owner | Responsibility |
| --- | --- |
| [join-native.ps1](../godot-client/join-native.ps1) | Development entry, helper checks, arguments, and isolated modes |
| [native-session-bootstrap.cjs](../godot-client/tools/native-session-bootstrap.cjs) | Development broker and protected startup |
| [portable-bootstrap.cjs](../godot-client/tools/portable-bootstrap.cjs) | Portable paths, settings, host startup, and preferences import |
| [native-session-host.cjs](../godot-client/tools/native-session-host.cjs) | Browser/admission, services, Godot process, and bridge |
| [network_peer.mjs](../electron/network_peer.mjs) | Authentication, encrypted peer transport, reliable delivery |
| [network_game_session.mjs](../electron/network_game_session.mjs) | Original-server session, requests, replicated state |
| [native_session_world.gd](../godot-client/native_session_world.gd) | Frames, menus, connection/area lifecycle |
| [native_live_world.gd](../godot-client/native_live_world.gd) | Live-world frontend integration |
| [native_data/](../godot-client/systems/native_data/) | Catalogs, format readers, active rules, text, preparation |
| [native_render/](../godot-client/systems/native_render/) | Streams, models, visibility, lighting, effects, collision |
| [native_game_desktop.gd](../godot-client/systems/native_game_desktop.gd) | Gameplay windows, input, scoped action dispatch |
| [native/](../godot-client/native/) | Compiled kernels, helpers, engine patches |

Production code currently lives under some `tools/` paths. A directory name does not make a module optional. The portable builder follows reachable host imports and Godot resources; removing a dependency requires checking its callers.

## State and lifetime boundaries

**Received state** is what the server disclosed. **Private presentation state** includes prediction, animation playback, prepared resources, and UI drafts. Diagnostics describe either layer without becoming gameplay state. A successful send or finished loading animation cannot fabricate an authoritative action result.

Async work belongs to a connection, area generation, resource catalog, and actor/model lifetime. A completion may publish only while those identities match. Reusing an object ID does not validate an old handle in a new area/connection. Reset requires a fresh full frame before dependent deltas can apply.

Shared decoded models, textures, and animation templates can outlive a placement while their resource identity remains valid. Actor transforms, clocks, skins, attachments, and visibility remain private. Travel retires those owners without destroying shared data still in use.

## Migration and delivery

The portable preview bundles Node, the engine, native libraries, and helpers with a Windows launcher. It ships a reachable loose Godot project, rather than the fixed player PCK proposed in earlier packaging notes. [Portable Windows](../PORTABLE-WINDOWS.md) describes the actual layout and release gates.

Fully native protocol/authentication/content services remain later work. Offline simulation, script execution, hosting, and campaign save/load also need additional owners. Continue with [networking](networking.md), [resources/storage](resources.md), or the [Entity API](../godot-client/ENTITY-API.md) for detailed boundaries.

The [rendering walkthrough](rendering.md) follows the native half from catalog/worker data into shared resources, private placements, animation/view state, draw dependencies, and final image processing. It also separates optional capability-gated routes from effective normal-client behavior and explains how retirement protects later worlds.
