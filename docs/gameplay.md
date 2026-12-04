# Gameplay and world behavior

The server owns multiplayer simulation and results. Native controls send original requests and present received movement, combat, inventory, dialogue, and effects. Offline simulation, script VM/scheduler, and campaign saves are later work.

Reviewed on **December 4, 2026**.

## Movement and reconciliation

Click movement and held-key drive have separate control paths. [keyboard_drive.gd](../godot-client/systems/keyboard_drive.gd) feeds held input into local preview/planning; [drive_collision_indexed.gd](../godot-client/systems/native_render/drive_collision_indexed.gd) provides the ordinary indexed collision route. Legacy collision remains a diagnostic selection.

Prediction improves local responsiveness while received paths and corrections remain authoritative. Keep received coordinates, predicted position, and displayed support height distinct. Walkmesh ordering, transformed/overlapping surfaces, door state, clearance, gait, and movement category can all affect the result.

Stock PC running at 4 m/s is not a universal maximum. Use received categories and active rules. Bridge entry/deck/exit fixtures establish scoped support behavior, not every actual placement, tie, idle projection, or latency correction.

Recent work moves repeated terrain/support/packing operations across native or retained-data boundaries. It does not eliminate [NWN-41](https://linear.app/nwnanalog/issue/NWN-41)'s broader collision/latency/device acceptance.

## Targeting, interaction, and travel

World picking and context/radial choices need a current target and action eligibility. Hover art is presentation; the server still decides whether a door, item, creature, skill, or spell action succeeds. Retiring a selected owner must clear stale hover/gestures.

Doors, conversation, inventory/equipment, containers, merchants, item powers, quickbars, and player barter have working paths. Complete quantities/stacks, nested containers, refusals, paired equipment, role/range changes, and mixed-original-client outcomes remain broader scopes.

An open-door action is not acceptance of every portal, trigger, teleport, or zone edge. Travel creates a new area/catalog scope, retires pending presentation work, and preserves only valid connection-level state. [Networking](networking.md) covers cross-server continuity and recovery; [NWN-42](https://linear.app/nwnanalog/issue/NWN-42) tracks travel coverage.

## Combat and casting

[combat_animation.gd](../godot-client/systems/combat_animation.gd) connects received action/animation state with private model playback. Selection, queues, clips, cue events, attachment/effect origins, and interruption are related but distinct stages. Preserve literal event intervals; blanket deduplication can erase legitimate repeated events.

Scoped original-server evidence covers attack/cast paths, player cast-base/rest handoffs, bow/sling flight, selected deflection/parry/blood/shield effects, and first special-attack cases. Broad NPC/shape/multi-attack/blending/prolonged encounters remain under [NWN-43](https://linear.app/nwnanalog/issue/NWN-43).

Retained Stunning Fist and Stun→cancel→Quivering Palm failures belong to [NWN-44](https://linear.app/nwnanalog/issue/NWN-44). A component animation/weapon effect does not establish actual server and pixel outcome. A historical NPC test failing before stimulus proves no NPC combat result.

## Party, associates, and recovery

Associate inventories can display/open/close/page, but the full permitted item/currency/context/container surface is still restricted. Enable actions according to the actual associate/control role, then verify server results and stale-owner guards.

Player identity and currently controlled object can differ during possession. Do not infer one from the other. Party/associate/possession UI and authority remain under [NWN-30](https://linear.app/nwnanalog/issue/NWN-30).

Death/reaction, corpses, respawn, resurrection, and rest/recovery require complete workflow acceptance under [NWN-45](https://linear.app/nwnanalog/issue/NWN-45). Sending a rest/respawn request alone does not complete recovery.

## Verify behavior

Exercise the normal entry with current active content, real input, received results, and independent inventory/character/export witnesses where available. Include cancellation/rejection, repeated actions, travel, reconnect, and another original client when evaluating interoperability.

[Interface](interface.md) covers controls/gestures; [rendering](rendering.md) covers presentation; [parity](parity.md) maps remaining scopes. A packet sender, authored snapshot, or screenshot establishes only its own narrower boundary.
