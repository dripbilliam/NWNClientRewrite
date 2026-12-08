# Gameplay and world behavior

The server owns multiplayer simulation and results. Native controls send original requests and present received movement, combat, inventory, dialogue, and effects. Offline simulation, script VM/scheduler, and campaign saves are later work.

Reviewed on **December 4, 2026**.

## Movement and reconciliation

Click movement and held-key drive have separate control paths. [keyboard_drive.gd](../godot-client/systems/keyboard_drive.gd) feeds held input into local preview/planning; [drive_collision_indexed.gd](../godot-client/systems/native_render/drive_collision_indexed.gd) provides the ordinary indexed collision route. Legacy collision remains a diagnostic selection.

Prediction improves local responsiveness while received paths and corrections remain authoritative. Keep received coordinates, predicted position, and displayed support height distinct. Walkmesh ordering, transformed/overlapping surfaces, door state, clearance, gait, and movement category can all affect the result.

Movement speed comes from the received category and active rules; 4 m/s is the stock PC running case. Bridge tests cover entry, deck, and exit support. Additional cases exercise actual placements, overlapping-surface ties, idle height, and latency correction.

Recent work moves repeated terrain/support/packing operations across native or retained-data boundaries. [NWN-41](https://linear.app/nwnanalog/issue/NWN-41) tracks the remaining collision, latency, and device cases.

## Targeting, interaction, and travel

World picking and context/radial choices need a current target and action eligibility. Hover art is presentation; the server still decides whether a door, item, creature, skill, or spell action succeeds. Retiring a selected owner must clear stale hover/gestures.

Doors, conversation, inventory/equipment, containers, merchants, item powers, quickbars, and player barter have working paths. Complete quantities/stacks, nested containers, refusals, paired equipment, role/range changes, and mixed-original-client outcomes remain broader scopes.

Portal, trigger, teleport, and zone-edge travel each need their own entry/arrival handling and tests. Travel creates a new area/catalog scope, retires pending presentation work, and preserves only valid connection-level state. [Networking](networking.md) covers cross-server continuity and recovery; [NWN-42](https://linear.app/nwnanalog/issue/NWN-42) tracks travel coverage.

## Combat and casting

[combat_animation.gd](../godot-client/systems/combat_animation.gd) connects received action/animation state with private model playback. Selection, queues, clips, cue events, attachment/effect origins, and interruption are related but distinct stages. Preserve literal event intervals; blanket deduplication can erase legitimate repeated events.

Scoped original-server evidence covers attack/cast paths, player cast-base/rest handoffs, bow/sling flight, selected deflection/parry/blood/shield effects, and first special-attack cases. Broad NPC/shape/multi-attack/blending/prolonged encounters remain under [NWN-43](https://linear.app/nwnanalog/issue/NWN-43).

Retained Stunning Fist and Stun→cancel→Quivering Palm failures belong to [NWN-44](https://linear.app/nwnanalog/issue/NWN-44). Test the request, received action result, animation, and effect together. The retained NPC test stopped at IPC before combat stimulus; rerunning it requires a working admission path.

## Party, associates, and recovery

Associate inventories can display/open/close/page, but the full permitted item/currency/context/container surface is still restricted. Enable actions according to the actual associate/control role, then verify server results and stale-owner guards.

Player identity and currently controlled object can differ during possession. Keep both identities explicit in controls and action routing. Party/associate/possession UI and authority remain under [NWN-30](https://linear.app/nwnanalog/issue/NWN-30).

Death/reaction, corpses, respawn, resurrection, and rest/recovery require complete workflow acceptance under [NWN-45](https://linear.app/nwnanalog/issue/NWN-45). Exercise the request, server reply, character-state change, and resulting UI.

## Verify behavior

Exercise the normal entry with current active content, real input, received results, and independent inventory/character/export witnesses where available. Include cancellation/rejection, repeated actions, travel, reconnect, and another original client when evaluating interoperability.

[Interface](interface.md) covers controls/gestures; [rendering](rendering.md) covers presentation; [parity](parity.md) maps remaining scopes. Use the linked owners to trace an action from input through its received result and presentation.
