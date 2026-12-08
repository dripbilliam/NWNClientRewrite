# NWNAnalog

NWNAnalog is an independent multiplayer client for **Neverwinter Nights: Enhanced Edition**. It rebuilds the world and interface in desktop Godot, reads resources from your own installation, and connects to unchanged original servers and is meant to play along side unchanged original clients.

**You need a legitimate NWN:EE installation and a valid multiplayer CD key.** This repository supplies client code and tooling. It does not include the original game, base archives, modules, models, textures, audio, or working keys. Server and Workshop content must come from their respective providers.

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

## Current state

# Development

This initially started out as something I hand made using Node and Electron. To which, I managed to actually get working, but Three.js was not able to quickly enough deal with unpacking resources, transforming them into a format that it could use and render the world withoug dropping below 30 fps. Due to this, a good portion of the dev process *after* this fact was handed over to AI, much more so when it came to the field of optimizing that code translated into Godot, C++ and Godots engine patching

Due to my lack of fluency with Gadot, there is a good chance anything that needs to be concerned with CPU frametime issues is not written or even drafted conceptually by me. However, while alot of the code I written has been bastardized by the AI, it does frankly run 10000000% faster and better.

At this time I use a Linear board, but as those cannot be publicly shared, ticket work and progress can be seen here:
https://github.com/dripbilliam/NWNClientRewrite/issues

# Playability
The native client is playable, with working paths for server browsing, character selection and creation, movement, combat and casting, inventory and equipment, merchants, player trade, chat, conversations, server NUI, and area/server travel.

The main remaining areas are interface edge cases, visibility and (Stacking) effects, audio coverage, and consistent loading/frame times in dense scenes. 

**Multiplayer is the current scope.** Native offline campaigns, campaign save/load, LAN discovery/hosting, and full DM tooling are later work if they will even be tackled at all. 

## Start the client

### From a development checkout

Use PowerShell 7 from the repository root. The [development guide](docs/development.md#setup-and-launch) explains Windows compiler requirements, native helpers, and the expected game-install layout.

```powershell
npm ci
.\godot-client\tools\setup.ps1
.\godot-client\join-native.ps1
```

The launcher opens the main menu. Choose **Multiplayer** to browse or connect; starting the application does not join a server.

Normal gameplay verifies an exact Core E engine and movement DLL from the prepared workspace. Setup builds the separate Standard engine; it does not recreate that accepted Core E pair. If the pair is unavailable, explicitly launch Standard:

```powershell
.\godot-client\join-native.ps1 -PerformanceRuntime standard
```

Native helpers and external build dependencies may still need preparation on a fresh checkout. Follow the [setup checklist and troubleshooting](docs/development.md), rather than treating `npm ci` as a complete installation.

### From a portable preview

Extract the entire Windows x64 preview ZIP, open `NWNAnalog.exe`, and use **Settings** to select the supported game installation, its NWN Documents folder, and a writable application data folder. Enter your own key through Login Profiles. The preview bundles its runtime; players do not need Node, Godot, or a checkout.

The [Windows preview guide](PORTABLE-WINDOWS.md#runnable-windows-preview) covers building the ZIP, storage, importing preferences, backup/restore, and remaining release checks. Preview tooling does not establish clean-machine release certification.

## Find your way around

| If you want to… | Read |
| --- | --- |
| Launch locally, choose a runtime, or use an owned test server | [Native launch guide](godot-client/README.md) |
| Prepare a checkout or diagnose startup | [Development](docs/development.md) |
| Understand which process owns which behavior | [Architecture](docs/architecture.md) |
| Find a feature, limitation, or source owner | [Topic guides](docs/README.md) |
| Review remaining compatibility work | [Playable parity](docs/parity.md) |
| Understand performance settings and measurement | [Performance](docs/performance.md) · [Generated flags](godot-client/CLIENT-FLAGS.md) |
| Inspect client-known entities | [Read-only Entity API](godot-client/ENTITY-API.md) |
| Build native components | [Native build reference](godot-client/native/README.md) |
| Read the public technical overview | [Wiki](https://dripbilliam.github.io/NWNClientRewrite/) · [Wiki source and preview](wiki/README.md) |

Public work is visible in [GitHub Issues](https://github.com/dripbilliam/NWNClientRewrite/issues) and the [GitHub project board](https://github.com/users/dripbilliam/projects/3). The [manual Linear sync tool](scripts/linear-project-sync/README.md) explains board maintenance.

## Repository layout

| Directory | Purpose |
| --- | --- |
| `godot-client/` | Active Godot application, resource pipeline, UI, rendering, and launch tools |
| `godot-client/native/` | GDExtensions, helper sources, and engine patches |
| `electron/` | Multiplayer transport/session services, settings, vault, content integration, and the legacy shell |
| `src/` | Shared format/protocol modules and the retained Three.js reference client |
| `scripts/`, `tooling/` | Build, owned-server, research, and maintenance tools |
| `docs/` | Detailed guides and preserved research history |
| `wiki/site/` | Static technical wiki published through GitHub Pages |

`npm start` builds and opens the **legacy Electron/Three.js reference viewer**. `npm run dev` and `npm run build` also belong to that frontend. Use `join-native.ps1` for the current client.

## Development background

The project began as a hand-built Node/Electron client. It reached working multiplayer and rendering, but preparing resources and drawing complex worlds through Three.js exposed substantial loading and frame-time limits. The active frontend moved to Godot while retaining the established protocol and content services.

AI assistance has played a large role in the Godot migration, optimization, and reverse-engineering workflow. Research follows the original pipeline from resource lookup and decoding through animation, UI composition, and draw ordering. The [research guide](docs/research.md) explains the pinned original binary, evidence standards, and limits of decompiled observations.

## Credits and research references

Thank you to the authors, maintainers, and contributors of these projects, which provided research and reference material:

- [Neverwinter.nim](https://github.com/niv/neverwinter.nim), by Bernhard Stoeckner (niv) and contributors: NWN:EE data formats and NWSync tooling. [MIT license and notices](https://github.com/niv/neverwinter.nim/blob/master/LICENCE).
- [NWNX:EE Unified](https://github.com/nwnxee/unified): engine interfaces and the NWN Extender framework. [GPLv3 license](https://github.com/nwnxee/unified/blob/master/LICENSE).
- [xoreos](https://github.com/xoreos/xoreos): an open-source reimplementation of BioWare's Aurora engine and derivatives. [GPLv3-or-later license](https://github.com/xoreos/xoreos/blob/master/COPYING) · [Authors and notices](https://github.com/xoreos/xoreos/blob/master/AUTHORS).

Those links describe the upstream projects and their notices. Original NWN:EE content remains external and must come from your own installation.
