# Stock modular idle for #528

**Use two looping `pause1` runs per actor, one on the body and one on the robe, at speed 1.** Keep the head as an independently visited attachment with no authored clip. This is the neutral dispatch expected from the installed executable and model data. The recordings establish the hierarchy, admission and dependency order. They do not contain the live animation list, clip times, weights, speed multipliers or targets.

## Controlled scene

[The local generator](rig_modular_crowd.mjs) replaces only the Creature List of the [#488 crowd](rig_golem_crowd.mjs). The resulting module has SHA-256 `6f3e7581887d4993c3f8a236d96c74897698f8701516fd94f3aa9c1e295bedb5`. Each neutral human NPC retains the test UTC's gameplay state and 13 empty creature scripts. Appearance 6, gender 0, phenotype 0, head 24 and clothing reproduce the installed Palemaster visual. The sole equipped item is its property-free torso slot 2 robe. The existing player is outside this selection.

The installed `pmh0` skeleton has the same ordered 56 base paths as male human signatures 4, 8 and 13 in the earlier live sample. They had 76, 76 and 88 body Parts and 12, 15 and 15 robe Parts. This control uses 74 and 13 respectively, with a two-Part head and no dangly geometry. It isolates repeated modular bodies, independent attachments and one skin per robe. It cannot establish the cost of varied equipment, flexible meshes or active players.

## Neutral dispatch

Addresses are preferred image VAs for x64 `nwmain.exe` SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. The evidence comes from the local Ghidra exports under `.cache/rig-parity-dec16/ghidra` and `agent-native`, checked against the installed PE's instructions, jump table and virtual tables.

* The human row has `MODELTYPE=P`. The P test at `0x140979B7B–B8E` takes the path through the L test at `0x140979BD1`. With no L, `0x140979C11` selects body type 1. The call at `0x140979C57` reaches `0x14080A2D0`, storing the byte in the creature at +2FC and animation owner at +DE.
* The Parts table at `0x140E755E8` resolves +58 to `0x140961540` and +80 to the receiver adjustor at `0x14099F8C0`. The action-0 jump entry at `0x140963E88` selects `0x140961AEC`. Type 1 copies the `pause1` literal from `0x140E6EF08` before replacement rules. Other body types take the adjacent `cpause1` path. The ordinary base dispatcher at `0x140966B40` has an override at +E4. No held item, override or one-shot was authored for this control.
* The creature constructor calls `0x140761760` at `0x1407FB164`. The store at `0x1407618CD` initializes +60 to 1.0. Ordinary dispatch zeroes the flags register at `0x1407645EC` and passes flags, +60 and action at `0x140765438–444`. The ordinary neutral route leaves bit 0 clear. Rate zero defaults to 1.0 at `0x14099F9BE–C5` and `0x140966C01`. Action 0 does not select reverse playback. State can still change independently. For example, `0x1407FD38E–3A9` can switch idle action 0 to 1 when the creature's +37E byte is 2, 3 or 14.
* `0x14099F8D0` requests the robe before the inherited body path through `0x14099DFC0`, `0x14099CC20`, `0x14099A300` and `0x140966B40`. The ordinary named robe call at `0x14099FAB5` retries `default` at `0x14099FADF` on rejection. Action 0 is outside the garment exclusion list. The body request reaches its own +30 at `0x140966D34`.
* On the Gob tables at `0x140D81440` and `0x140D88A00`, +38 resolves to `Gob::GetAnimation` at `0x1400510B0`. The call at `0x14099FA14` supplies the body's matching run time (+14) and clip length (+90) if active. Without a running match the time output is −1. If lookup fails entirely, `0x14099FA1C` restores the caller's start time. The selected time is passed to the garment and the inherited request. This is a request-time lookup. The per-frame attachment traversal does not repeat this transfer.
* +E0 on those tables resolves to `0x14008F860`, returning Gob+1C0. The named robe request at `0x14099FA66–A9F` therefore multiplies the normalized rate by the **body's** +400 lerp (+1C0 +240). Each recipient's `Gob::PlayAnimation` also multiplies by its **own** +400 lerp at `0x14005289A–8B7`. The constructor at `0x140086AF9–B00` calls `0x140086810`. Instructions `0x140086988–9A6` initialize the lerp's +4 and +8 to 1 and +C to 0. `LerpFloat::Lerped` at `0x1402E9A80` returns +4 with +C clear. These defaults justify unit speed without assuming a shared clock or equal rates for modified creatures.

## Authored runs and work

`FindAnimation` at `0x140050F80` searches the local model, follows its supermodel and permits a terminal default. Neither `pmh0_robe005` nor `pmh0` defines its own clip. The robe inherits from `pmh0`, which inherits from `a_ba`. The installed `a_ba` SHA-256 is `a38c9f0de00a7e401419d1e668ad1b9d825cfc9635712cdb9ae63e840104ee2b`. Its `pause1` has 55 nodes, 2.0 s duration, 0.7 s transition and zero events. All three model animation scales are 1.0.

The head loader at `0x14099B470` creates the head Gob. Its skin test at `0x14099B3DC` reaches `Gob::ContainsSkinnedMeshes` at `0x14008D110`. The rigid `pmh0_head024` follows the `head_g` anchor at `0x14099B41E–425`. The model has zero animations and a null supermodel. The skinned-head synchronization path at `0x14099B404–413` is inapplicable. The robe attaches to `root` via `0x14099EAC0–EB00`. Attachment alone provides no evidence for an active look-at run.

For a new positive-speed run with no explicit positive start, `0x14005283B–88C` starts just below zero and initializes weight zero and the authored transition unless flag 2 suppresses the transition. Reusing a matching run can preserve time and weight. At `0x14004E543` flag bit 0 clear means looping. Forward playback wraps only after exceeding the length, subtracting once and clamping any remaining overshoot at `0x14004E700–762`. A frame ending exactly at 2.0 s still samples the terminal key.

| Scope per actor | Physical Parts | Keyed Parts | Position / rotation channels |
| --- | ---: | ---: | ---: |
| Body | 74 | 46 | 1 / 46 |
| Head | 2 | 0 | 0 / 0 |
| Robe | 13 | 11 | 1 / 11 |
| Twelve actors | 1,068 | 684 | 24 / 684 |

These counts come from intersecting the installed clip paths with the three physical trees, then counting controller records. `AnimateHierarchy` at `0x14004FE90` matches children by identifier under the corresponding parent. Manual ownership at Part+60 suppresses control on that node while preserving recursion. The [replay](rig_stock_modular.gd) checks 24 active body/robe applications and 684 grouped poses. Its 1,392 transform writes include 684 scale publications alongside 708 authored channels. The Tracy Part count measures the subsequent physical traversal and cannot independently verify these channel counts.

## Visit order and bounds

[The modular reader](nwn_tracy_rig_modular.py) checked 912, 913, 912 and 932 complete world windows across the four offline captures. Of 3,669 windows, 240 are warmup and 3,429 remain. Every window contained the following work for the selected actors.

1. Scene traversal at `0x1400C56BC–6FD` walks Gobs in reverse. A robe's attachment behavior invokes the body with the same delta at `0x140054BB9`. The body performs its full 74-Part traversal inside the robe. Attachment control rechecks the owner before reading the anchor transform at `0x140054DB4`. The robe traverses its own 13 Parts.
2. Each head also requests the same body before traversing its own two Parts. Its nested body call has no root traversal. A separate direct body visit has no root traversal either. The generation check at `0x14004E11D–12F` precedes behavior and run processing. Thus there are 36 rooted Gobs, 12 nested no-root revisits already inside those scopes and 12 direct no-root revisits outside the selected union. Summing inclusive body and robe times would double-count the body.
3. After behavior, the scene pause gate at `0x14004E304` permits a force override at Gob+1A. The independent enable check at `0x14004E328` requires Gob+1D. With an active model the visibility gate at `0x14004E424–44F` skips the run and root work when in-view +1B is false, +F0 is zero and model+92 bit 0 is clear. The captures establish successful traversal. They cannot identify which gate admitted a particular visit.
4. Run evaluation at `0x14004E858` and events at `0x14004E871` precede the root Part call at `0x14004E8B2`. Even a head with zero runs advances its own Gob+188 after this call. Every fifth admitted visit, `0x14004E8EE` calls `Gob::GetMinimumSphere` at `0x14008EE60`. A duplicate return never advances the counter. The sphere uses the authored mesh bounds, including the robe skin. Skin palette work enters the draw path separately at `0x1400DEB40`.

All four post-root exports independently place each actor's three roles in agreement, with different phase offsets between copies. These phase estimates use the repeating post-root interval because the trace omits the counters themselves. [The bounds fixture](rig_bounds_fixture.gd) checks all 36 counters separately. Copy numbers follow the first traversal order and cannot identify a particular spawn position.

## Remaining differences

The replay advances a rig directly, uses the preceding swap interval as a delta estimate and seeds actors with a synthetic 10 ms per-ID stagger. It does not replay native duplicate dispatches or native Tracy label formatting. The rig publishes its skin in the update callback, while the native client prepares it for draw. Remove the separately observed publisher interval only for a scope comparison and retain inclusive CPU figures as well.

The [stock camera](rig_stock_golems.gd) places actor origins 24.037 to 28.903 units away in the replay. All exceed the 24-unit limit in [foot placement](../../systems/native_render/foot_placement.gd). Twelve handlers are configured, but none reaches a floor query or leg solve at those positions. This control gives no evidence about close-range support costs.
