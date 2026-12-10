# NWNAnalog

NWNAnalog is an independent multiplayer client for **Neverwinter Nights: Enhanced Edition**. It reads resources from an owned game installation, reconstructs the world and interface and connects to unchanged original servers alongside original clients.

You need a legitimate NWN:EE installation, a valid multiplayer CD key. 


## Why this client exists

The goal is to let players change how their client presents and controls the game, while respecting server rules. Examples of the customization we want to enable include:

- Free cam and noclip detached camera movement, to setup amazing photos.
- (re)Shaders perhaps?
- Buff Timer Icons for important things like making sure short term buffs have an obvious and explicit (second) timer for you to watch.
- Different inventory and bag layouts, organization and interaction, while preserving server authority.
- ~~Different inventory and bag layouts, organization and interaction, while preserving server authority.~~ (Could not figure out a way to make it pretty without shrinking it to impossible sizes)
- Alternative dialogue presentation, text layouts and input workflows.
- Better Chat?
- Better Targetting?

These are examples of the intended modding direction, not a promise that every customization is available or will be. Fair client side modding must respect server rules and the information the client is allowed to receive. 


## Project scope

The client supports server browsing, character selection and creation, movement, combat and casting, inventory and equipment, merchants, player trade, chat, conversations, server NUI, and area/server travel.

Current work includes interface edge cases, visibility and stacked effects. 

Development focuses on multiplayer. Offline campaigns, campaign save/load, LAN discovery/hosting, and full DM tooling remain later work if they will be touched at all.

## Run from a development checkout

Use PowerShell 7 from the repository root. The [development guide](docs/development.md#setup-and-launch) lists Windows compiler requirements, external helper sources, and the expected game-install layout.

```powershell
npm ci
.\godot-client\tools\setup.ps1
.\godot-client\join-native.ps1
```

The launcher opens the main menu. Choose **Multiplayer** to browse or connect.

Ordinary gameplay verifies the accepted Core E engine and movement DLL in the prepared workspace. Setup builds the separate Standard runtime. If the accepted pair is unavailable, select Standard explicitly:

```powershell
.\godot-client\join-native.ps1 -PerformanceRuntime standard
```

Follow the helper-build checklist in [development](docs/development.md) before the first multiplayer session. The [native launch guide](godot-client/README.md) covers owned localhost fixtures and flag discovery.

## Run a portable preview

Extract the complete Windows x64 preview ZIP and open `NWNAnalog.exe`. In **Settings**, select the game installation, NWN Documents folder, and a writable application data folder. Enter your own key through Login Profiles.

The package includes the engine, native libraries, and private Node host. [Portable Windows](PORTABLE-WINDOWS.md#runnable-windows-preview) covers building the ZIP, folder layout, settings import, backup/restore, and release tests.

## Developer documentation

| Topic | Guide |
| --- | --- |
| Startup, processes, state, and lifetimes | [Architecture](docs/architecture.md) |
| Checkout preparation, commands, and troubleshooting | [Development](docs/development.md) |
| Resource preparation, scene publication, animation, materials, and image processing | [Rendering](docs/rendering.md) |
| Resource precedence, caches, data paths, and invalidation | [Resources and storage](docs/resources.md) |
| Protocol, admission, replication, and travel | [Networking](docs/networking.md) |
| Gameplay controls, characters, UI, and other topics | [Documentation index](docs/README.md) |
| Frame-time/loading measurement | [Performance](docs/performance.md) |
| Supported selections | [Generated client flags](godot-client/CLIENT-FLAGS.md) |
| Read-only entity queries and loopback API | [Entity API](godot-client/ENTITY-API.md) |
| Compiled libraries and engine/helper contracts | [Native builds](godot-client/native/README.md) |
| Public technical articles | [GitHub Pages wiki](https://dripbilliam.github.io/NWNClientRewrite/) · [Wiki development](wiki/README.md) |

Public work is tracked in [GitHub Issues](https://github.com/dripbilliam/NWNClientRewrite/issues) and the [GitHub project board](https://github.com/users/dripbilliam/projects/3). The [Linear sync utility](scripts/linear-project-sync/README.md) maintains the public mirror.

## Repository layout

| Directory | Contents |
| --- | --- |
| `godot-client/` | Active frontend, native resource pipeline, UI, rendering, and launch tools |
| `godot-client/native/` | GDExtensions, native helper sources, and engine patches |
| `electron/` | Transport/session services, settings, vault, content integration, and legacy desktop shell |
| `src/` | Shared format/protocol modules and the Three.js reference frontend |
| `scripts/`, `tooling/` | Build, owned-server, research, and maintenance tools |
| `docs/` | Topic guides and archived research |
| `wiki/site/` | Static GitHub Pages source |

`npm start` builds and opens the legacy Electron/Three.js viewer. `npm run dev` and `npm run build` also target that frontend. Use `join-native.ps1` for the active client.

## Development background

The project began as a hand-built Node/Electron client. Resource preparation and complex Three.js scenes led to the move to Godot, C++, and custom engine patches. AI assistance has contributed substantially to that migration, optimization, and reverse-engineering work.

Research traces the original pipeline from resource requests through preparation, animation, UI, and drawing. The [research guide](docs/research.md) records the target binary and procedures for extending that work.

## Credits and research references

The following projects provided reference material on NWN formats, tooling, and engine interfaces:

- [Neverwinter.nim](https://github.com/niv/neverwinter.nim), by Bernhard Stoeckner (niv) and contributors. [MIT license and notices](https://github.com/niv/neverwinter.nim/blob/master/LICENCE).
- [NWNX:EE Unified](https://github.com/nwnxee/unified). [GPLv3 license](https://github.com/nwnxee/unified/blob/master/LICENSE).
- [xoreos](https://github.com/xoreos/xoreos). [GPLv3-or-later license](https://github.com/xoreos/xoreos/blob/master/COPYING) · [Authors and notices](https://github.com/xoreos/xoreos/blob/master/AUTHORS).

Thanks to their authors, maintainers, and contributors.
