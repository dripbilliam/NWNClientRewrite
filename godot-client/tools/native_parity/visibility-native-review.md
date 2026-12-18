# Native client visibility and fade lifecycle · #530

The stock client tests a pair of bytes on each participating object's AI visit. When they agree and expiry is off, the fade function returns without reading the clock, resolving a target or submitting alpha. **An owner can be fully transparent and still be alive.** The scene detach and the deletion request each have a separate condition.

This is a static review of the installed x64 `nwmain.exe`, SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. Addresses use image base `0x140000000`. The links below point to saved Ghidra evidence. For the scheduler and release sites the local read-only extraction is `.cache/visibility-dec16/ghidra/<address>.{c,asm,refs}.txt` under the client. Recheck these by address against the same executable. No timings or live process observations are inferred.

## Which objects advance

`0x1406ac470` forwards through `this+8` to `0x1406db800`. When client `+0x30` and its `+0xf8` are present, the latter calls `0x140767d50` at `0x1406dc249` before `CGuiMan::UpdateAndRender`. The manager advances a cursor at `+0x18` modulo the live count at `+0x10`, looks up an ID from the array at `+8` through `0x1406d81f0`, and uses virtual `+0x18` to obtain the client owner. The indirect call at `0x140767ebb` is owner `+0xe8`.

The first missing owner ends this pass. After the first lookup, the initial count bounds the loop. It fetches the next slot even after the last call. With a stable complete roster this gives one visit per member and rotates the starting member. Later missing owners consume an iteration. Mutating the roster can change this sequence. There is no camera, distance or screen coverage test at this dispatch.

The installed PE's complete object locators confirm these four virtual tables. Each row is a direct call to the [fade function](visibility/evidence/native-visibility-alpha-owners-v1.json) at `0x140762e40` and its conditional unregister site.

| Client owner | Vtable | AI update | Fade call | Unregister call |
|---|---|---|---|---|
| CNWCCreature | `0x140e474e8` | `0x1407fbd10` | `0x1407fc56f` | `0x1407fc58e` |
| CNWCItem, secondary base at `+0x48` | `0x140e4cec0` | `0x14083c8e0` | `0x14083cb8d` | `0x14083cbb7` |
| CNWCDoor | `0x140e52f68` | `0x14086d640` | `0x14086d8ff` | `0x14086d91e` |
| CNWCPlaceable | `0x140e53950` | `0x140870030` | `0x1408702ef` | `0x14087030e` |

The four direct calls identify the checked update paths. They do not imply every instance is registered or that every AI update reaches the site. A separate render-wrapper `+0xe8` below takes alpha and scope.

### Registration and first disclosure

The base constructor's local decompile stops at `0x140761815`. Read the continuation at `0x14076181a` with `R14` cleared at `0x140761791`. It clears the area and wrapper, sets the unregistered index `+0x2c` to −1 at `0x1407618c6`, writes `0x0101` at `+0xa8` and binary32 1 at `+0xb0`, clears the timer fields, sets `+0xf4` to 1 and clears both gates with one 64-bit store at `0x140761987`. The [creature constructor](visibility/evidence/native-reveal-entry-and-color-v1.json) seeds `+0x230` to 1 at `0x1407fb560`.

`CClientAIMaster::AddObject` at `0x1407675d0` returns zero for an existing ID. On insertion it appends the ID, increments the count and stores the old count as owner index. Only a cursor of −1 is seeded with this index at `0x1407676b3–0x1407676b9`. The next visit increments **before** lookup. An unchanged list seeded with slot 0 and then extended therefore starts with slot 1 when it has multiple members.

`HandleServerToPlayerCreatureUpdate_Add` at `0x14077f870` (source descriptor `0x140e3e7d8`) has two distinct paths after a valid read.

* **Existing owner.** Clear `+0x104`, refresh perception through `0x140810800` if a local owner exists and query the existing area's stored position. Request shown only if that query returns 1. Otherwise request hidden. The call at `0x14077fa93` disables expiry, then `+0xb4` becomes 1. There is no immediate opacity reset in this branch.
* **New owner.** After a second lookup misses, construct the creature, set ID, area, position and facing, then add the external object and register it at `0x14077fc6f`. The position setter can already have evaluated the tile. The new-owner branch refreshes perception when available, calls `immediate(0)` at `0x14077fc89` and requests `shown` without expiry at `0x14077fc99`. It does so even if the earlier tile query was negative. The common `+0x138` call with the area's scene pointer follows at `0x14077fcab`. This ordering proves state changes before that handoff, without guaranteeing a renderable model or a frame presented between calls.

The [rewrite's entry path](../../systems/native_render/native_scene_visibility.gd) defers initial disclosure for non-controlled types 5, 9 and 10 until a visual is available. The measured baseline seeded a revealed actor at zero unless carrying opacity. After the paired trials, `_begin_ready_disclosure` was changed to let the creature's `immediate(0)` resolve its own target after the hooks. [The admission test](visibility/fade_admission_check.gd) distinguishes a detected creature at 0.5 from one with an effect target of 0.5 that must start at zero. Retained opacity remains separate. The rewrite still respects subsequent area visibility at delayed binding. The precise interleaving of Add and tile events before model readiness remains to be measured.

## What invalidates the target

* [Construction and area entry](visibility/evidence/native-reveal-entry-and-color-v1.json) at `0x140761760` initializes status and desired to 1, opacity to 1.0, expiry and gates `+0x104` and `+0x108` to zero. `0x140765470` skips unchanged area pointers, removes the ID from the old area and inserts it once in the new area. It writes `+0x30` after the entry operations. A null new area skips the fade setters. For types 6, 9 and 10, an all-zero position or an unrevealed tile snaps hidden and requests hidden. On a revealed tile only type 6 snaps shown, then all three request shown. `0x140766140` repeats this evaluation without editing the area list.
* [Tile changes](visibility/evidence/native-tile-reveal-owner-v1.json) at `0x140850120` short-circuit on equal tile state. With the third argument zero, walk the area's `+0x318` IDs in order, accept types 5, 6, 9 and 10 with a client owner and inclusive X and Y coordinates within center ±5.0001. Request the new Boolean target without expiry. The fog call depends on area `+8 & 3`. Store tile `+0x30` **after** these operations. Tile notification order and AI visit order are different.
* The area query at `0x1407daef0` returns revealed if the low two area bits are clear or the primary tile is unavailable. Otherwise it truncates each coordinate divided by 10 and checks at most one adjacent tile at a seam, testing X before Y at remainders ≤0.0001 or ≥9.9999. Only a valid hidden primary without a revealed chosen neighbor returns hidden.
* `0x14080ad90` updates creature position and compares the query with the prior value at `+0x230`. With an area and an equal value it skips both setters while forwarding position. On change it calls both setters with `prior != 1`, then stores the query. With no area it sets the prior to 1 and takes the hidden path. The separate `0x140766760` position path only invokes the two setters for types 6, 9 and 10 with an area and a positive reveal query.
* The [scheduled setter](visibility/evidence/native-reveal-fade-target-v1.json) `0x140765920` rejects `+0x104 == 1` or nonzero `+0x108`. It writes desired `+0xa9`, expiry enable `+0xac` and threshold `+0xa4`, sampling world time into `+0x9c/+0xa0` for enabled expiry. It can refresh shadow or auxiliary links even if desired is unchanged. The [immediate setter](visibility/evidence/native-immediate-reveal-admission-v1.json) `0x140765c80` rejects `+0x104 == 1`, writes status `+0xa8`, performs the link operations, writes desired, resolves opacity `+0xb0` and publishes it if a wrapper exists. The blocker `+0x108` can suppress show-side link work without suppressing that final immediate write.
* `0x140765760` changes the blocker. The blocked branches at `0x140763d60` and `0x140767240` request an immediate hide and also send an explicit zero when a wrapper exists. The second function is owner slot `+0x198`, called before fade by creature, door and placeable. A zero sent here is separate from a normal fade publication.

The [lower dispatch](visibility/evidence/native-reveal-actual-lowers-v1.json) distinguishes owner `+0x210/+0x218`, which reach Gob shadow on/off `0x14004ae30/0x14004ae20`, from `+0x1f8/+0x200`, which manage the wrapper's auxiliary link through `0x1409684e0/0x140965c80`. Creature overrides `0x14080f280/0x14080f1f0` also visit associated item IDs at `+0x318`, `+0x31c` and `+0x308` first. These slots have observable side effects even if the effective opacity word repeats.

### Position dispatch and map reads

The read-only Ghidra run rechecked the installed executable's SHA256. The saved `1407b84a3.c.txt` belongs to `0x1407b8380`. That dispatcher sends creature updates through `0x140781e80` and generic updates through `0x14079c050`. The generic code retains mask bit 0 at `0x14079c25b`, reads the three coordinates, and checks message overflow at `0x14079cb81`. With the position bit present it calls the owner's virtual `+0x128` at `0x14079cbb4`. The following orientation branch is independent. There is no comparison with the previous coordinates.

| Kind | Virtual table | Position slot | Behavior |
|---|---|---|---|
| Creature (5) | `0x140e474e8` | `0x14080ad90` | Skip both setters on equal area result. Store the new result at `+0x230` after a transition. |
| Item (6) | `0x140e4cec0` | `0x14083f170` | Store the point and mark `+0x26c`. Defer the area and height work. |
| Placeable (9) | `0x140e53950` | `0x140766760` | On a positive query, snap hidden and request shown. |
| Door (10) | `0x140e52f68` | `0x140766760` | Same as placeable. |

The base position routine updates XYZ and the optional secondary scene link, then tests area presence and calls `0x1407daef0` at `0x1407667fa`. A negative result skips both reveal setters. A positive result calls `0x140765c80` at `0x140766813` with true only for type 6, followed by `0x140765920(true,0,0)` at `0x140766823`. This path has no all-zero-vector exception. The wrapper position and owner notification follow at `0x14076684a` and `0x140766856`.

Item area binding also calls the virtual position setter. The [deferred item path](#deferred-item-position-after-the-fade-visit) below separates this from the immediate area-entry query.

[The binary query oracle](visibility/tile_query_oracle.py) executes `0x1407daef0` and its north-neighbor helper `0x1407db1c0` on constructed tile grids. [The script check](visibility/tile_query_check.gd) compares the selected primary, neighbor, actual dependencies and reveal decision. Of 127 cases, seven read no tile, 70 read only the primary and 50 read both. In 27 cases a neighbor was selected but its state was never read. All 697 checks passed. The local oracle JSON SHA256 is `de304b196560a92528a226d3a45e3c7f6e912dfa5f99f2bfd669d22ee8bbb968`.

The query rounds coordinates, quotient, product and remainder separately using binary32 channels. This removes the temporary packed arrays used for scalar narrowing. The query still tests one seam neighbor with X priority. The inclusive notification buckets remain separate from this query.

The rewrite tracks `nativeRevealPositionRevision` on staged live door, placeable and ground item updates in [NetworkWorld](../../../src/network_world.js). Only an accepted position field advances it. [Transport checks](visibility/reveal_position_check.mjs) cover repeated XYZ values, orientation, rejected updates and two writes within one snapshot. [Position checks](visibility/fade_position_check.gd) cover the position port, state signal, accepted-world echo, first model, seams, reentry, removal and blocking fields. The revision is scoped to the owner and consumed before callbacks. A repeated signal for the same revision cannot restart a fade. Older recordings can only establish changes in the narrowed coordinates.

From the repository root, run `node --test godot-client/tools/native_parity/visibility/reveal_position_check.mjs`. From the client directory, use `.cache/core-e-atlas-tools/python/python.exe -B tools/native_parity/visibility/tile_query_oracle.py` with the local Unicorn dependencies available. Run `fade_position_check.gd` and `tile_query_check.gd` in separate headless processes. The updated position check passed 69 assertions, and the existing comparison of typed motion with array-based observation passed 4,822.

**Remaining coverage limit.** Multiple updates coalesced into one raw world row retain their revision count and final position. The intermediate points and their order are unavailable. We do not replay the final position multiple times to simulate those intermediate points. The branch checks and map oracle are untimed and postdate the `clockproof` results.

### Deferred item position after the fade visit

The item Add dispatch at `0x1407b23e0` selects `0x14079fe30` with the world flag zero. One existing-owner branch calls `0x140766140` directly at `0x14079ffeb`. For a new world item, the scene call at `0x1407a01fd` precedes area slot `+0x118` at `0x1407a020c` and AI registration at `0x1407a0227`. Slot `+0x118` dispatches to `0x14083ed40`, which checks for a changed non-null area at `0x14083edfc`. The common routine `0x140765470` maintains area membership, applies the all-zero check and immediate entry decision, then stores the area at `0x140765725`. The item override calls the position slot at `0x14083ef34` only on a changed non-null area. Rebinding the same area leaves the dirty bit alone.

For an item the position slot at `0x14083f170` just replaces XYZ at `+0x38` and sets `+0x26c`. The item-specific tail at `0x1407a08f0` follows the generic update. In item AI, `R14` holds the client owner and `R13D` is zero. The fade call at `0x14083cb8d` runs before the dirty test at `0x14083cc05`. A successful deletion exits at `0x14083cc00`. A failed or null deletion falls through. A missing area at `+0x30` skips the work and keeps the flag. Otherwise `0x14083cc20` clears it before calling any surface services. Multiple position writes between visits therefore use the last point. The timestamp stores follow at `0x14083cda8`.

Ghidra split the body after two deallocator calls. The continuations at `0x14083cc69` and `0x14083ccd6` restore the missing instructions. The material lookup at `0x1407db100` uses the first inclusive tile from `0x1407db200` and tile material at `0x14084ee50`. The integer table lookup at `0x14083ccc6` asks for `IsWater`. Zero calls the support function at `0x14083cd07` with the temporary global at `0x14140afb8` set to one, then restores that global. Independently, a nonzero `0x141427864` requests another support pass with an output normal at `0x14083cd42`. A facing vector magnitude above 0.0001f permits rotation via `0x140841320`. The item adds 0.1f to Z and calls `0x140766760` at `0x14083cda3`.

With an area, `0x14083cf70` seeds Z at 9 and tries the original point, a negative offset and a positive offset. Each point with a tile gets a ray from the input height +1 to −1 relative to that height and, on a miss, from 90 to −9. The restores at `0x14083d2c4` and `0x14083d416` use rounded additions and subtractions. For instance, 16 can return as the preceding binary32 value. Only X and Y enter the reveal query at `0x1407daf17` and `0x1407daf1b`.

[The boundary check](visibility/item_query_equivalence.py) verified the executable hash and five constants, then tested 79,764 offset results across 19,941 binary32 inputs including both sides of 13,209 distinct query transitions. Each restored coordinate is monotone in the input. Testing the ends of every constant tile and neighbor interval covers its interior. At absolute coordinates of 65,536 and above neither offset reaches half the smaller adjacent spacing. All tile and neighbor choices were preserved. A second support call composes these same operations. This proof applies only to that map query. It does not establish identical XYZ, tile notification bounds, visual height or orientation.

NWNAnalog therefore uses the retained coordinates for this map decision, without extra collision rays. The [owner](../../systems/native_render/native_scene_visibility.gd) keeps a sparse set keyed by item identity. It merges pending items into the existing fade visit order only when needed and queries current tiles after that item's fade. A positive result immediately discloses the item and requests shown. A negative result consumes the dirty bit without issuing either setter. There is no zero-vector exclusion in this setter. Pending positions do not count as active fades. No item ground transform or collision behavior was changed here.

## Target and step

Owner `+0x58` resolves to `0x1407fd690` returning this for the creature and `0x1402961d0` returning null for the other three tables. [Target selection](visibility/evidence/native-visibility-alpha-owners-v1.json) at `0x1407630e0` uses this distinction.

1. For a creature with the local owner from `0x1406ac1a0`, take the first record matching ID `+8` from its `+0x3f0` array, count `+0x3f8`. The record byte `f` at `+4` qualifies for 0.5 when `(f & 0x10) != 0` or `(f & 1) == 0 && (f & 2) != 0`. Creature state `+0x3b0` with `+0x114 == 0` and `+0x110 != 0` also returns 0.5. Both take precedence over hidden. The [perception latch](visibility/evidence/native-visibility-dispatch-checkpoint-v1.json) at `0x140810970` separately uses the same predicate to set `+0x26c` once, clearing it on `(f & 0x11) == 1`.
2. Otherwise desired other than 1 returns zero. A creature with no local owner bypasses this check.
3. `0x140763420` walks the contribution list backwards, taking the strictly lowest qualifying scope below 255. Ties retain the first reverse encounter. A result of −1 maps to 1. The PE constants at `0x140d81930`, `0x140d82188` and `0x140d8109c` are 0.5, −1 and 1.

On `status != desired` the [clock](visibility/evidence/native-reveal-clock-v1.json) is `GetSnapshotTimeDifference` at `0x140597050`. The step uses the low 32 bits of the unsigned integer quotient by 1000, converted to binary32 and divided by `2000.0f` at `0x140e3c3d4`. Every add or subtract is binary32.

| Desired | First comparison | Advancing | Otherwise |
|---|---|---|---|
| 1 | opacity below target | Add step, status 2 | Read target again, assign it, status 1 |
| 0 | opacity above target | Subtract step, status 3 | Read target again, assign it, status 0 and process enabled detach |
| Other | No target lookup | No step | Keep state through the common clamp and submit |

The comparisons at `0x140762eb5` and `0x140762f11` use `COMISS` followed by `JC`, taking the advancing branch on unordered input. The common clamp limits ordered values to [0,1], so a partial target can be overshot until the next visit. Even a zero step or exact landing publishes while status remains transitional. The next visit settles and publishes again. At `0x140762fdb` the current wrapper at owner `+0x78` receives `+0xe8(alpha, 0xff)` when present.

### Primary clock demand

The installed `nwmain.exe` SHA256 was rechecked against the Ghidra image. At `0x140762e50`, equal status and desired jump to `0x140762fe9` before any snapshot read. The expiry flag alone sends a settled actor through world time and subtraction. A transition reads the two stored counters at `0x140597050` once. The getter consists of a load, a 64-bit subtract and a return. A hidden settlement with expiry restarts the world clock, detaches and then publishes opacity.

[The untimed clock audit](visibility/fade_clock_audit.py) checks the exact order of callbacks for all 3,365 fade rows in the original status and target oracle. The oracle executes the fade instructions with instrumented timer, target and wrapper boundaries. Rows are constructed inputs, so their proportions do not estimate gameplay frequency.

| Recorded input | Cases | Snapshot differences | World time reads | Elapsed subtractions | Detaches |
|---|---:|---:|---:|---:|---:|
| Matched without expiry | 420 | 0 | 0 | 0 | 0 |
| Matched with expiry | 425 | 0 | 425 | 425 | 0 |
| Mismatch without expiry | 1,260 | 1,260 | 0 | 0 | 0 |
| Mismatch with expiry | 1,260 | 1,260 | 180 | 0 | 180 |

Scene fades share a validated primary snapshot within an update. The session clock checks connection, frame, phase, history and initialization even on an empty scene. There is no calendar dependency in this owner. Departures keep the full calendar input. Callback-capable clocks keep their existing calls, including when the callback can retire the session.

## Handoff, detach and release

The [render handoff](visibility/evidence/native-animbase-alpha-draw-v1.json) at `0x140966a40` requires a Gob at wrapper `+0xc8` and scope 255. It stores opacity at wrapper `+0xd8`, takes the first active RGB of five slots or white and calls Gob `+0x178` with propagation enabled. `0x1400948d0` sets Gob `+0xf6`, writes RGB and alpha `+0x108` and sends `propagatecolorshift`. The [recipient](visibility/evidence/native-actor-alpha-propagation-v1.json) at `0x140056ca0` checks its own `+0x1c` before forwarding. Gob `+0x108` and client blocker `+0x108` belong to different objects.

`Gob::Render` at `0x1400a4280` processes a Gob with `+0x90` present, then requires `+0x1a4` and positive alpha. [Scene collection](visibility/evidence/native-presentation-procedures-v2.json) at `0x1400c38f0` also checks those gates. `PartTriMesh::Mat` at `0x1400a2f50` starts with Part `+0xa8`, multiplies by Gob alpha independently for Gob `+0x18` and `+0xf6` and applies the separate door factor `+0x10c` when model `+0x92 & 8`. [Scene::FadeDoors](visibility/evidence/native-presentation-procedures-v1.json) at `0x1400c9320` updates this latter factor on the selected Gob bucket using a box intersection and dot threshold 0.1, subtracting `DeltaT / 0.3` on a miss or a dot ≤0.1 and adding otherwise, capped at 1 and floored at `mindooralpha`. This is a separate clock.

For `CNWCMessage::HandleServerToPlayerCreatureUpdate_Delete` at `0x140781710`, the embedded source descriptor is `0x140e3ea88`. With a valid read and a found owner, the handler saves `+0x108`, clears the blocker, snaps shown and schedules hidden with expiry. The Boolean selects 45,000 ms when false and 0 when true at `0x140781802–0x14078180a`. Slot `+0x188` drains contributions at `0x140763a50`. The machine-code back edge at `0x140763aa8` repeats until empty. If previously blocked the handler then snaps hidden. Finally it clears `+0x26c` and sets `+0x104 = 1`.

* On ordinary hidden settlement **with expiry enabled**, `0x140762f56` restarts the world clock and `0x140762f64` calls wrapper `+8(null)` before the common alpha submission. This branch assumes the wrapper exists. The [scene lower](visibility/evidence/native-reveal-fade-target-v1.json) `0x140961060` delegates to Gob `+0x90`, `Gob::AttachToScene` at `0x1400c5780`. A previously blocked departure may already be settled and bypass this branch.
* Only the already-equal branch at `0x140762fe9` checks expiry. It reads world time, subtracts via `0x140597a20` and returns 1 when the unsigned millisecond result reaches `+0xa4`. A zero threshold still requires that equal-state visit.
* All four callers then unregister through `0x140767b40`. It uses owner `+0x2c`, repairs subsequent indices, compacts the array and marks the owner index −1. The caller attempts `CGameObjectArray::Delete` at `0x1402963d0` and invokes the deleting destructor with flag 1 only on status zero and non-null output. The item uses the primary object at client owner minus `0x48`.

### Classification and draw state

In the same installed executable, `PartTriMesh::IsPartRenderable` at `0x1400a2eb0` first tests the part enable byte, source and geometry fields. `PartTriMesh::GetIsOpaque` at `0x14008e710` tests part alpha, then the material when present, then the enabled Gob color shift and the separate door multiplier. `Material::GetIsOpaque` at `0x140083220` selects the classification at `+0x128` or `+0x12c` according to the presence of Gob `+0x480`. A value of −1 triggers classification. Some texture readiness failures return false without filling the slot. The Gob tests are still necessary after a material cache hit.

The GL renderer also retains draw state. Ghidra and the instructions at `0x1400b6c80` show four ordered equality comparisons against `0x14128eac8…0x14128ead4`. If all match, `SetColor4f` returns at `0x1400b6ce5`. Unequal or unordered components reach the counter and stores at `0x1400b6cbf`. Property 2 of `SetMaterialv` at `0x1400b75b0` similarly compares four floats at `0x1400b76d8` against `0x1414087e0…0x1414087ec` and can return at `0x1400b77f2`. `SetBlendFunc` at `0x1400b6910` returns when both blend modes match, otherwise updating the pair before the GL call.

Those caches belong to renderer state. Different Godot material resources can still need the same new alpha. NWNAnalog retains each material write and keeps a synchronous highlight observer as a boundary between groups. An experiment inspected the subscriber, bound model slot, owner and callable on each write to combine more models. [The measured comparison](visibility/fade-results-dec16.md#lookup-and-highlight-comparison-on-december-16-2026) showed increased CPU and whole-frame time on both subscribed workloads. The experiment was removed. No GPU savings are claimed.

### Other visibility callers

| Entry | Verified behavior and scope |
|---|---|
| `0x1407a8240`, placeable delete | Descriptor `0x140e3ee98` and the `+0xa0` type check identify a placeable. False drains contributions at `0x1407a838a` before requesting 45,000 ms expiry. True skips that drain and requests 0 ms. Both request hidden at `0x1407a839b` and set `+0x104`. This path omits the creature unblock and immediate-show sequence. |
| `0x1407ac670`, temporary internal owner | Descriptor `0x140e40848` identifies `HandleServerToPlayerSafeProjectileSpawn`. The missing-owner branch creates `c_dummy`. The successful internal insertion registers it at `0x1407acbb3`. The setter at `0x1407acc38` requests **shown with expiry**, adding 500 to the received 32-bit duration, then locks `+0x104`. A settled shown owner can therefore expire without a hidden transition. |
| `0x1408e0840`, GUI model | Copies the caller's `+0xf0` into creature state `+0x110` and, when nonzero, requests hidden without expiry at `0x1408e08b3` before internal insertion. Success registers at `0x1408e0908` and supplies a GUI logo resource. A creature AI visit alone cannot identify a world actor. |
| `0x140846bf0` and `0x140849f80`, local GUI | The first toggles the local creature's state `+0x114`, the second uses its argument. When enabling from a clear flag with status 1, call `immediate(2)` before setting the flag and requesting shown. When disabling from a set flag with status 0, call `immediate(1)` before clearing the flag and requesting hidden. Both final requests disable expiry. The store at `0x140765c9d` preserves the raw status byte, while `0x140765df9` writes a Boolean desired value. |

The [bridge](../../systems/native_render/native_scene_visibility_bridge.gd) tests `programType10d == 5` for the reverse alpha selection. `0x14096c450` confirms a byte load at `+0x10d`. The adjacent `+0x10c` is scope priority. The [scene owner's](../../systems/native_render/native_scene_visibility.gd) programmed immediate observer maps `value == 1` to a Boolean. It cannot represent the GUI's raw status 2 using that interface. Keep these GUI and temporary-owner paths separate from ordinary remote disclosure and [the rewrite's creature departure tracking](../../systems/native_render/live_world.gd).

## Rewrite checks and limits

[Scene visibility](../../systems/native_render/native_scene_visibility.gd) tracks unsettled or pending records. [The scalar fade kernel](../../systems/native_render/visibility/reveal_fade.gd) models the second target read and completion signal. [The departure path](../../systems/native_render/live_world.gd) owns separate lifecycle checks. Any batching should preserve setter and submission order, replacement checks after callbacks, partial targets, and the independent settled-expiry test. A stable registration sort alone cannot reproduce the manager cursor through removals.

The direct call graph establishes eligibility and branch order. It does not establish registration for every object, the frequency of each branch in a particular scene, or elapsed CPU cost. The two material multiplier predicates are independent in code. Their simultaneous use on a given asset requires separate evidence. The delete handler above is one confirmed source of timed removal. Other calls to the scheduled setter require their own argument and lifetime checks.

## What the stock profiler can measure

The installed executable has built-in Tracy 0.10. [The setup review](../../../docs/native-pipeline-comparison.md#original-client-profiler-availability) identifies `Instrumentation::SetupTracy` at `0x14030f0e0` and protocol 64. [The single-player fixture driver](capture_rig_stock.ps1) uses a fresh profile, an allowlisted module, `instrumentation.tracy.enabled` and `port`, and the installed `bin/win32/tracy/capture.exe`. Its matching exporter is `csvexport.exe`. These tools collect and export scopes already emitted by the game. [The separate Tracy bridge](../native-tracy/nwn_tracy_bridge.cpp) instruments the rewrite's diagnostic engine. Its source and the vendored Tracy library do not contain the stock game implementation.

The installed PE has the following static source descriptors. The counts are saved metadata from the full original capture, including loading and incomplete presentation intervals. They are **scope occurrence counts**, with no active fade or distinct actor count implied.

| Native scope | Descriptor address | Stock source and line | Recorded occurrences |
|---|---|---|---:|
| AI Update | `0x140e3c4e8` | `clientaimaster.cpp` 279 | 1,838 |
| CNWCCreature::AIUpdate | `0x140e47800` | `nwccreature.cpp` 1637 | 25,509 |
| CNWCItem::AIUpdate | `0x140e4d138` | `nwcitem.cpp` 620 | No descriptor in this capture |
| CNWCDoor::AIUpdate | `0x140e53190` | `nwcdoor.cpp` 147 | 12,782 |
| CNWCPlaceable::AIUpdate | `0x140e53b78` | `nwcplaceable.cpp` 141 | 372,504 |
| CNWCMessage::HandleServerToPlayerCreatureUpdate_Delete | `0x140e3ea88` | `nwchandlemessage.cpp` 4745 | 1 |

The metadata examined was `.cache/rig-parity-dec16/agent-native/native-rig/metadata.json` plus 28 `stock-*/checked/metadata.json` tables. None provided an actor fade update zone. The instructions at `0x140762e40` have no independent start/end events. `Fade Doors`, `Fade Buckets`, `Tilefade Cap` and `Screenfade` refer to other work. Eight tables reported zero CPU samples directly. For the other 21, the [separate sampling audit](native-rig-processing-2026-12-16.md) matched every trace hash to `.cache/rig-parity-dec16/stock-sampling-dec16.json` (receipt SHA256 `208c2518fdd13d36698956a69490aa95bca98874b995f0bacc6fe5cdd2e06eed`). Across those 38,920,089 zone events the sampling periods and sample counts were zero, including context-switch samples. None of the 29 recordings can attribute time to the fade routine through sampling.

### Reusing the private captures

1. Keep the original `.tracy` unchanged. The [offline reader](nwn_tracy_rigs.md) can export `events.npy` and `metadata.json` privately. The event fields include the parent index, source ID and start/end nanoseconds. Use the source table and numeric parent links alone. Keep labels, annotations and identifiers private.
2. Select the presentation thread, complete swap-to-swap intervals and longest run with exactly one `Scene::RenderSinglePass` per frame as in [the existing reader](nwn_tracy_rigs.py). Exclude open stacks and retain the same warmup and absolute frame IDs. Record the trace digest, profile, version and retained frame range.
3. Match `AI Update` by **file and line**. All 28 single-player controls also have `serveraimaster.cpp` line 280 with the same display name. The name-only [baseline exporter](nwn_tracy_baseline.py) discards this distinction. For example, the saved `stock-mh1` table contains 683 occurrences of **each** parent, 8,879 client creature and 2,049 client placeable visits. Keep `CNWC` calls under the client parent and exclude `CNWS` and unrelated client classes.
4. Per frame, count complete owner visits and use the union of their intervals inside the matching client AI parent as an **inclusive upper bound** on the synchronous fade calls they contain. Check nesting, missing owners and crossing intervals before using that bound. It includes other AI work and cannot establish a per-active-fade cost. It also excludes setters outside AI, model admission, later rendering and GPU work. Never add the parent duration to its children.

The [rewrite root](../../native_session_world.gd) measures `native_visibility_runtime.advance()` as `root_post_receive_visibility_ms`. The [owner](../../systems/native_render/native_scene_visibility.gd) separately records active rows, target requests, calculations, publication attempts and alpha-write attempts inside that interval. Creature departures run earlier under `root_post_receive_clock_ms`. [Model readiness](../../systems/native_render/native_scene_visibility_runtime.gd) has its own `instance_ready_visibility_model_ms`. Compare the same work on both sides, keeping these boundaries separate. The [saved report](visibility_saved_report.py) uses rolling windows, which cannot be treated as raw per-frame samples.

### Saved client AI parent intervals

[The read-only calculation](visibility_native_parents.py) uses the recorded event arrays and metadata. From the repository root, run `python -B godot-client/tools/native_parity/visibility_native_parents.py --all --json` with NumPy, or replace `--all` with `original stock-mh1` for two trials. It does not open raw traces or event text. The output identifies each metadata digest and the recorded stock trace digest when a receipt is present. The original metadata SHA-256 is `2f27f1bd29dd308ec16bb9caf168b476da812196d649ea42d669d82a092abbd6`.

Each retained frame had one client manager. The reader verified that all selected owner visits were disjoint direct children within that manager on the same thread, checked the saved frame boundaries and creature counts, and reproduced the combined union from per-class sums. For the original run the manager source ID is 142 and the creature, door and placeable IDs are 203, 204 and 205. In `stock-mh1` the client manager is 42, the server manager is 11, and the selected children are 43 and 45. The IDs vary across trials. None of these tables recorded an item AI descriptor.

**The original 0.139 ms figure covers all creature AI.** Across 1,766 settled frames, 24,724 creature visits averaged 0.139164 ms per frame, with p95 0.179463 and p99 0.248822 ms. The 12,362 door and 360,264 placeable visits averaged 0.008045 and 0.223507 ms per frame respectively. The combined parent mean was 0.370716 ms inside 0.408847 ms for the full client AI manager. These are loose ceilings for synchronous fade work nested in those owners. They give no active fade count and cannot bound immediate setters executed elsewhere.

Each row below is one recording. The warmup column is the mean combined parent time over that recording's first 60 world frames. Remaining columns use only the subsequent world frames. Visits count selected owner calls. All times are milliseconds per frame, with nearest-rank percentiles taken after summing synchronous owner intervals within each frame.

| Recording | Warmup mean | Settled frames | Visits | Creature mean | Combined mean | Combined p95 | Combined p99 |
|---|---:|---:|---:|---:|---:|---:|---:|
| original | 0.360881 | 1766 | 397350 | 0.139164 | 0.370716 | 0.460946 | 0.567459 |
| stock-crowd1 | 0.039538 | 852 | 13632 | 0.053194 | 0.057080 | 0.085874 | 0.152350 |
| stock-crowd2 | 0.039124 | 849 | 13584 | 0.049854 | 0.053630 | 0.077266 | 0.148007 |
| stock-crowd3 | 0.036502 | 848 | 13568 | 0.050049 | 0.053879 | 0.083189 | 0.124553 |
| stock-crowd4 | 0.037381 | 851 | 13616 | 0.051560 | 0.055400 | 0.081460 | 0.153031 |
| stock-idle2 | 0.024046 | 849 | 5094 | 0.023488 | 0.027607 | 0.034107 | 0.089644 |
| stock-idle3 | 0.021002 | 849 | 5094 | 0.022505 | 0.026674 | 0.035109 | 0.064558 |
| stock-mh1 | 0.035780 | 622 | 9952 | 0.044551 | 0.048678 | 0.069196 | 0.130530 |
| stock-mh2 | 0.034026 | 621 | 9936 | 0.043658 | 0.047446 | 0.065213 | 0.091824 |
| stock-mh3 | 0.035976 | 623 | 9968 | 0.045471 | 0.049305 | 0.072233 | 0.114652 |
| stock-mh4 | 0.038708 | 622 | 9952 | 0.046743 | 0.050766 | 0.071347 | 0.138856 |
| stock-mod1 | 0.033242 | 852 | 13632 | 0.044032 | 0.047824 | 0.061439 | 0.107419 |
| stock-mod2 | 0.033982 | 853 | 13648 | 0.044014 | 0.047894 | 0.060436 | 0.103201 |
| stock-mod3 | 0.035384 | 852 | 13632 | 0.046176 | 0.050080 | 0.066042 | 0.133394 |
| stock-mod4 | 0.035579 | 872 | 13952 | 0.046517 | 0.050603 | 0.076717 | 0.123681 |
| stock-mw1 | 0.079549 | 399 | 6384 | 0.095193 | 0.099068 | 0.127060 | 0.210847 |
| stock-mw2 | 0.082904 | 400 | 6400 | 0.092997 | 0.096864 | 0.135073 | 0.231801 |
| stock-mw3 | 0.083169 | 410 | 6560 | 0.095916 | 0.099692 | 0.136923 | 0.274740 |
| stock-mw4 | 0.080004 | 399 | 6384 | 0.092286 | 0.096002 | 0.135342 | 0.236642 |
| stock-sit1 | 0.038110 | 848 | 5088 | 0.033959 | 0.038226 | 0.057003 | 0.089224 |
| stock-sit2 | 0.038799 | 848 | 5088 | 0.032724 | 0.037031 | 0.057102 | 0.085127 |
| stock-ska0 | 0.035139 | 635 | 10160 | 0.045034 | 0.048840 | 0.072971 | 0.130939 |
| stock-ska1 | 0.035245 | 625 | 10000 | 0.043922 | 0.047631 | 0.059679 | 0.076184 |
| stock-ska2 | 0.035721 | 635 | 10160 | 0.047569 | 0.051404 | 0.078803 | 0.149183 |
| stock-ska3 | 0.034359 | 635 | 10160 | 0.044832 | 0.048668 | 0.067483 | 0.119094 |
| stock-ska4 | 0.034042 | 625 | 10000 | 0.043459 | 0.047456 | 0.069433 | 0.124082 |
| stock-ska5 | 0.035241 | 624 | 9984 | 0.044973 | 0.048777 | 0.067623 | 0.121091 |
| stock-ska6 | 0.036006 | 627 | 10032 | 0.045368 | 0.049128 | 0.067003 | 0.121677 |
| stock-ska7 | 0.036998 | 624 | 9984 | 0.045453 | 0.049263 | 0.072843 | 0.132269 |

### What direct measurement would require

No rebuildable stock client implementation of the four AI callers or the fade function was present in the inspected sources. A direct comparison requires an authorized profiling build exposing these events. A minimal opt-in design would bracket the shared fade function from entry through return, count calls by owner class, and aggregate matched idle, expiry checks, mismatches, target reads, wrapper submissions, detaches and completion requests per client AI tick. Mark immediate setters, actual unregister/delete and wrapper submission separately. Use static labels and counters without object names. Compare a counter-only run with the timed build to quantify instrumentation overhead on the short idle path.

A new single-player control would need an independently verified visible-to-hidden and hidden-to-visible sequence, a stable no-change window, known actor counts, matching snapshot deltas and a separate departure case. The existing driver starts its recording after module readiness, so initial disclosure may precede collection. Require an observed transition inside the recording and repeat it in the rewrite. Until those conditions hold, the parent bounds and rewrite stage readings must remain separate. No clients, collectors or benchmarks were run for this review.
