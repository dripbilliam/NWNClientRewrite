# Project documentation

These guides describe the active Godot client, its retained multiplayer services, and the boundaries that still need compatibility work. The main guides were reviewed against source and the issue tracker on **December 4, 2026**. Run-specific evidence keeps its original date and source identity.

The [rendering guide](rendering.md) and its [GitHub Pages article](https://dripbilliam.github.io/NWNClientRewrite/rendering.html) received a deeper source review on **December 8, 2026**. They follow preparation, publication, materials/textures, animation, ordered scene drawing, lighting/shadows, water/AO, particles, final colour, and retirement.

## Choose a starting point

- **Playing or trying the preview:** [Project overview](../README.md), [native launch guide](../godot-client/README.md), and [Windows portable preview](../PORTABLE-WINDOWS.md).
- **Setting up or contributing:** [Development](development.md), then [architecture](architecture.md). These explain prerequisites, ownership, validation, and local artifacts.
- **Investigating a feature:** use the topic table below. Each guide connects behavior to source owners and identifies the remaining boundary.
- **Checking progress:** [Playable parity](parity.md) explains current priorities and historical issue mappings. Consult the linked tracker for changing issue states.
- **Reading a higher-level overview:** the [technical wiki](https://dripbilliam.github.io/NWNClientRewrite/) follows runtime, session, rendering, and interface flow.

## Topic guides

| Guide | What it explains |
| --- | --- |
| [Architecture](architecture.md) | Startup, process boundaries, native ownership, authority, and lifetime rules |
| [Development](development.md) | Windows setup, dependencies, runtime selection, troubleshooting, and checks |
| [Networking](networking.md) | Browser/admission, replication, NWSync, transfers, and recovery |
| [Characters](characters.md) | Vault policy, creation drafts, active rules, BIC output, and progression |
| [Gameplay](gameplay.md) | Prediction, collision, actions, combat, travel, and recovery |
| [Interface](interface.md) | Windows/input, options transactions, icons, text, NUI, and usability |
| [Rendering](rendering.md) | Detailed resource-to-frame flow, staging/budgets, rigs/skins, shader variants, texture controllers, visibility, ordered water/AO, lighting/shadows, particles, compositor/colour, and cleanup |
| [Performance](performance.md) | Runtime policy, loading stages, frame times, and reproducible comparisons |
| [Resources and storage](resources.md) | Precedence, native formats, memory/disk caches, writable data, and audio |
| [Clocks](clocks.md) | Clock domains, pause behavior, event timing, and lifecycle |
| [Research](research.md) | Original binary, observed versus inferred behavior, and retained evidence |
| [Archived notes](archive.md) | Reading original notes/workbenches without overwriting current sources |

## Operational references

The [Entity API](../godot-client/ENTITY-API.md) documents read-only handles, queries, events, and the opt-in loopback service. [Client flags](../godot-client/CLIENT-FLAGS.md) are generated from the supported registry and parser inventories. The [native build reference](../godot-client/native/README.md) covers engine/extension contracts. The [rig pipeline guide](rig-pipeline/README.md) gives a deeper research comparison; its numerical measurements retain their original scope.

The [performance queue](../scripts/performance-queue/README.md) is a retained reference-client workbench, not the default native benchmark. Local test trees and generated evidence are no longer part of a fresh clone. A local report path describes where evidence was recorded; it does not promise that report is distributed.

## Keeping these guides useful

Describe durable behavior in its topic guide: the path a reader can use, the owner implementing it, and any material limitation. Put changing task status in the tracker and run-specific hashes/counts/timings in JSON or log receipts. A completed component issue does not establish client parity, and an old failure is not automatically a current defect.

Use the [archive reader](archive.md) for earlier milestones, commands, native addresses, and source pins. Preserve historical bytes and failed receipts. Avoid another per-run goal, handoff, or “latest status” document when an existing guide can explain the behavior.
