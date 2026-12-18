# Controlled player effect continuity • 17 December 2026

## Evidence

The saved [session review](../../reports/native-session-1797488157933.review.md) documents ten failed effect definitions across five visits. No per-player records from this session assign those failures to the controlled character. The detached-node camera error had no script stack, so its connection to the effect loss is unknown.

Ghidra opened the local x64 NWN:EE client at `Z:\FullDecomp\NwnRootInstall\bin\win32\nwmain.exe`, SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. Addresses are for this build.

| Code | Observation |
|---|---|
| `0x140763cb0` | The owner walks the physical list at +0x80. Instructions at 0x140763ce0 and 0x140763ce9 require a zero finished field +0xf4 and a nonzero placed field +0xd8 before the call at 0x140763cf5. A cleared +0x114 does not bar replacement. |
| `0x14096ed70` | Reacquire the target model, set +0x114 and rebind existing slots +0x88, +0x90 and +0x98 to the root, impact and head parts for a creature. Reapply the active program. This differs from the initial start and placement at `0x1409702e0`. |
| `0x1409688b0` | Initial placement selects map key zero or the identity and invokes model slot +0xd8. Nonzero scopes belong to other uses of visual transform data and cannot suppress the entire loop. |
| `Gob::SetVisualTransformData` at `0x140095890` | Each model copies its own curves at +0x1c0, +0x280, +0x340 and +0x400. |
| `0x14008e200`, `0x14008e2c0`, `0x14008e390` | Adjusted orientation uses yaw, pitch and roll in that order. The register moves before 0x14008e282 pass +0x280, +0x2c0 and +0x300, clarifying the duplicated pseudocode argument. Position rotates the XYZ offset by the raw orientation. The scale is uniform, using channel 0. |

## Reproduction and remaining check

Before the fix, the headless [binding check](player_effect_binding_check.gd) caught three failures. An effect could remain at a removed part's old position, fail to follow the replacement part on the same actor, or stay hidden when a replacement actor published the part late. It uses a real visual owner, clock and effect model with a synthetic actor and part. The [pixel check](player_effect_pixels_check.gd) adds a plain box to that model to isolate its visibility from asset loading and material choices.

The saved session cannot be replayed as an exact item-use sequence. A live confirmation should correlate the controlled player's loop IDs, anchor changes and legitimate removals with the inventory action journal. Confirm looting and using items in the ordinary and scrolling layouts separately. The reproduced defect establishes the failure mode. Its connection to inventory activity remains unverified.

## Verification boundaries

Run `player_effect_binding_check.gd`, `visual_effect_lifecycle_check.gd -- --reference`, `native_effect_order_check.gd` and `effect_block_order_check.gd` with the project's verified engine in headless mode. These checks passed after the correction, including 91 lifecycle comparisons. `player_effect_pixels_check.gd` in headless mode checks only the scenario. Use its rendered version only with explicit batch approval.

The approved GPU check passed all seven stages on 17 December. The marker was visible initially and after a simulated inventory-stat change. It disappeared while the original anchor was absent, returned on the new anchor, disappeared while the replacement actor was incomplete, returned on its late part and disappeared after the remove event. The synthetic marker isolates the model's lifetime. Real items, Arelith server changes and an authored effect asset remain separate verification needs.

The controller path handles actor-loop root data and leaves area visuals on their separate loader. Per-model copies use the existing VisualCurve owner. Real-time channels use the existing monotonic clock. World-time curves without a supplied world clock currently use the same endpoint fallback as creature-scale presentation. A malformed root controller still rejects the effect explicitly.

The next saved report includes a bounded `player_effect_history` under each area's effects. Compare `ticks_ms` to the session-relative action timeline, then match visual ID, physical effect ID, actor lifetime, host, phase, slot and pending mask. Look for lost or missing anchors followed by a restoration on the same physical effect, or a legitimate retirement event.

## Follow-up on player disclosures and item-use traffic

The session reviewed above remains the most recent saved gameplay report available in this workspace. Separate local Prelude recordings support a narrower comparison. [The offline decoder check](player_effect_recorded_use_check.mjs) uses the real network world, combat identity and raw visual event bridge on the recorded packets. Run `node godot-client/tools/native_parity/player_effect_recorded_use_check.mjs` from the repository root with the original local module and recordings present. Packet positions below are zero-based.

| Saved input under `backups/animations/` | Decoded inventory and visual evidence |
| --- | --- |
| `local-network-renderer-v80.json` | 65 packets. The player receives loop adds 175 and 243 at 20. At 24 and 62 the server publishes equipped and backpack items. The potion stack changes from 3 to 2 to 1, with separate instant effect 66 at 34, 46 and 57. No player loop delete. |
| `local-network-container-v98.json` | 42 packets. The same two player loop adds arrive at 20. Container add and repository delete at 32 are followed by container delete and repository add for that item at 35. No player loop delete. |

Both recordings retain the controlled character's client object, disclosure and body revision. Earlier v79 and v97 snapshots independently showed the same respective patterns. These recordings establish the event sequence through the bridge. They contain no observation of Arelith's scrolling layout or gameplay pixels. A separate effect-sound recording v141 encountered missing build-comparison data at 118 and provides no conclusion about its remaining packets.

### Route through the default client

1. `src/network_object_updates.js:159–165` decodes effect changes on the creature update bit 8. `src/network_world.js:606–654,709–750` maintains GUI inventory rows, equipment and appearance separately from the loop change list. Each loop change carries the body revision at that record. Ordinary inventory updates have no implied loop removal.
2. `godot-client/tools/native-session-host.cjs:831` forwards visual events independently of the later raw world image. `raw-visual-events.cjs:5–25` resolves the target and includes the client disclosure for creature events. `raw-combat-events.cjs:3–6` assigns a separate lifetime by canonical object identity. `native_live_world.gd:815–818,1173–1179` queues and flushes these events for the matching area. Choosing a different inventory layout does not select a different visual event route.
3. `systems/native_render/effect_world.gd` rejects retired native lifetimes in `advance`, then uses disclosure identity in `route`. `_bound` checks both identities for existing records. A body change alone can require rebinding while the player still owns an active effect.

The [headless check](player_effect_binding_check.gd) now also reproduces a retained object with a new disclosure. Before the correction, an older loop delete could remove the new owner's matching visual. An older add could also create another copy. A future receipt already waited for its world snapshot, but the earlier receipt passed through. The corrected route drops an explicitly older loop disclosure before reserving or removing an effect. It preserves legacy unscoped events, pending future events and current removals. This case explains a specific way the symptom can occur. The two saved Prelude recordings did not exercise this replacement, and there is no evidence that the reported Arelith failure followed this sequence.
