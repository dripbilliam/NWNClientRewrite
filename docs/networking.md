# Networking and multiplayer

The target is interoperability with unchanged original NWN:EE servers. JavaScript retains transport/authentication, admission, canonical replication, and downloads. Godot owns presentation, controls, and preparation. Reviewed on **December 4, 2026**.

## Menu to admission

Launching opens the menu without joining. Multiplayer handles browser/address selection, password/key policy, content, local/server vaults, characters, and world admission.

| Owner | Responsibility |
| --- | --- |
| [network_peer.mjs](../electron/network_peer.mjs) | Authentication, encrypted peer transport, reliability |
| [network_game_session.mjs](../electron/network_game_session.mjs) | Session, requests, canonical received state |
| [network_game_messages.js](../src/network_game_messages.js) | Server-message decoding |
| [native-session-host.cjs](../godot-client/tools/native-session-host.cjs) | Browser/lobby/services, processes, native bridge |
| [native_session_world.gd](../godot-client/native_session_world.gd) | Native frames, menus, entry/travel/retirement |

A successful send is not acknowledgment. Preserve message order, widths, bounds, rejection, and correlation. Content failures must remain visible/cancellable.

## Browser and vault completion

[NWN-40](https://linear.app/nwnanalog/issue/NWN-40) is **Done** for the supported player workflow. The [completion record](../evidence/nwn-40-completion.md) covers game-type/advanced filters, details/password/status, activation, local/server/Workshop policy, unusual entries, permitted deletion, rejection, resource failure, and reconnect.

Preview/Play stays tied to displayed file identity or saved revision, including replacement while loading. Server-vault policy hides/rejects local choices. Retired sessions cannot replace current rejection/selection state.

Customize, general reliability, DM/admin tools, LAN/hosting, and all public-server content are outside that completion.

## State and publication

Full/delta frames and ACKs are ordered. Reset requires a fresh full world before dependent deltas. Connection, area generation, catalog, and actor/disclosure lifetime fence queued work. Reused IDs do not revive old references.

Rendering can lag reception during preparation. Player-ready and complete population differ. The [Entity API](../godot-client/ENTITY-API.md) publishes accepted client-known state independently of visual admission and preserves unavailable information.

## Content and travel

NWSync download/admission and native lookup are separate. App-owned downloads and installed SQLite reuse remain different stores. New catalogs preserve active precedence and retire old preparation; see [storage](resources.md).

Direct A→B→A routes have scoped character transfer/arrival/catalog/retirement evidence. Broader cancel, failed destination, retry, and continuity remain under [NWN-16](https://linear.app/nwnanalog/issue/NWN-16).

The expanded proof-capture fix [NWN-15](https://linear.app/nwnanalog/issue/NWN-15) is **Done**. November's 70,321-character proof against a 32,768 capture boundary is historical validation failure, not a current blocker or production corruption evidence.

## Remaining reliability

[NWN-14](https://linear.app/nwnanalog/issue/NWN-14) tracks intermittent disconnects/stalled entry. Later success does not explain an earlier failure or prove a shared timeout cause. [NWN-17](https://linear.app/nwnanalog/issue/NWN-17) tracks crash/shutdown lifetimes; [NWN-55](https://linear.app/nwnanalog/issue/NWN-55) covers required messages.

Pair original/replacement clients on the same owned server and compare both views plus authoritative inventory, consumption, party changes, and travel. Two replacement clients do not establish original-client interoperability.

Use current pins, fresh run names, real controls, and received/exported witnesses. Preserve failures and identify transport, admission, content, bridge, or publication stage before interpreting a retry.
