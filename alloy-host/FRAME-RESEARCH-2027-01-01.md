# Why the walking crowd takes 15.44 ms

Phase 3, [inventory item 57](CX-FUNCTIONS.txt) · 1 January 2027 UTC · research on `main` at `13ce0668`, runtime `bdb986df` · CX/Alloy v0.18.6 including Rust

**Start with the work the client asks Alloy to do for stationary actors, then the per-effect work surrounding each CX submission. Run a resolution control before promising 110–120 FPS.** The presenting thread uses about 15.32 ms of CPU per 15.44 ms frame. The graphics queue separately spans about 11.01 ms. Those clocks overlap. Cutting 6–7 ms of CPU work alone might expose a second limit.

I verified three things the previous lookup counts missed.

* With 48 stationary actors, eight ordinary simulation updates issued **400 animation queries, 400 playback requests and 400 start callbacks**. No transform or animation input changed. A 16-walker control separated live gait work from repeated rest requests. The original game's idle tick can finish without requesting playback.
* With **the same 48 NPCs** in older live runs, adding four effects to each of 32 NPCs cost **2.94 ms of thread CPU, 1.93 ms of elapsed frame time and 0.015 ms of graphics time**. In a new count-only check, 768 of 1,024 effect voice writes received coordinates already converted for that owner in the same update.
* A recent opacity optimization was tested against the base world class. The actual gameplay class fails its exact script check. In a private correction test, both classes took the direct path and a custom subclass still took the defensive path. This is a test coverage defect with a narrow fix. Its FPS impact is unknown.

These are separate findings. No production code or CX files were changed. An open user game ruled out collecting fresh frame times. The timings below come from saved captures. The new tests were isolated, windowless functional checks and offline analysis. No new result establishes a speedup over stock NWN + Alloy or a doubling of FPS.

## What is consuming the frame

The [six previous runs](README.md#december-31-live-crowd-frame-times) compared `5606baec` before all eight batches, `a381981d` before the last batch, and `bdb986df`. The current arm used the release executable with the changed runtime scripts and the installed CX native pair. The run order was original, current, previous, previous, current, original. The current runs were `70716c036b` and `608b9dc75c`.

| Complete focused intervals | Original | Previous | Current |
|---|---:|---:|---:|
| Count | 3,278 | 3,832 | 3,890 |
| Mean frame, ms | 15.263 | 15.677 | 15.437 |
| FPS from elapsed time | 65.52 | 63.79 | 64.78 |
| At least 18 ms | 6.59% | 8.87% | 6.99% |

The first current run was 0.381 ms faster than its original neighbor. The second was 0.523 ms slower. The original runs alone differed by 0.900 ms. Treat sessions as the replication unit. Thousands of adjacent frames do not turn two runs into thousands of independent trials.

**Current frame budget** at 3440×1369 native, map closed, four active point-light shadows, continuous sun, about 47.84 actors, 808 pose owners, 96 effect models and 142.97 active effect entries. The following rows partition the elapsed interval, with rounding.

| Work | ms/frame | What it covers |
|---|---:|---|
| Movement | 1.283 | Path, support, correction, visibility notification and collision publication |
| Pose inputs | 2.679 | Gameplay pose, gait, base playback, cues, look, cast and equipment inputs, including synchronous native calls |
| Actor submission outside the scene step | 0.865 | Owner and placement checks, poses, motion, colours, wind and admission |
| Scene advance inside actor submission | 1.306 | Host checks, preparation, scene animation, event checks and camera work |
| Effect updates and submissions | 2.412 | Visuals 1.697, bindings/submission 0.526, sources, records and events ~0.189 |
| World request | 2.970 | CX pre-present work, fold, render preparation, Vulkan command recording, GUI and host checks |
| Present | 1.009 | Held work, Vulkan command translation, submission and presentation |
| Protocol | 0.289 | Reader, decode and ordered gameplay application within the logged stage |
| UI and interaction | 0.746 | Includes HUD, party, inventory, quickbar, spellbook, map and panels |
| Combat and audio | 0.381 | Includes final motion and projectiles |
| Environment | 0.246 | Environment and area environment |
| Session and update | 0.620 | Tick, observation and work around the world update |
| Frame boundaries | 0.596 | Includes 0.284 between ticks and 0.168 after draw |
| Unassigned | 0.035 | Difference after all recorded stages |
| **Total** | **15.437** | **9.091 ms for 110 FPS, 8.333 ms for 120 FPS** |

[FrameDropLog](FrameDropLog.cs#L149) accumulates the presenting thread's user and kernel time across presentations. The [per-incident thread counter](FrameDropGap.cs#L40) ends before the current draw and has coarse increments on this machine. Use the complete windows to establish CPU pressure. Subtracting two rounded readings on one spike cannot locate an individual wait. See [Microsoft's GetThreadTimes semantics](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-getthreadtimes).

**Why so many saved operations had little effect.** Movement improved by 0.050 ms and EffectVisuals by 0.040 ms in the pooled observations. EffectSources fell from 0.059 to 0.006 ms while EffectRecords rose from 0.115 to 0.161 ms. [The empty-queue path](../godot-client/systems/native_render/effect_world.gd#L1535) moved some source observation into record validation. Together those two stages changed by about 0.007 ms. The combined actor stages rose from 6.082 to 6.132 ms and all effect stages fell from 2.442 to 2.412 ms. Timing noise, population and other changes remain. There is no evidence of a large gain concealed by an FPS cap.

The arithmetic sets the scale of the work. Even removing 1 ms at this load would give about 69.3 FPS if everything else stayed fixed. All three actor stages excluding the scene step plus all five effect stages total 7.239 ms. Saving 6.346–7.104 ms there alone would require removing **88–98%** of that time, including mandatory simulation and native callbacks. Neither the confirmed idle issue nor an encoding optimization plausibly achieves this alone.

## Isolating what grows with the crowd

I looked for existing trials where the client stayed fixed and the server changed the workload. Of 367 archived reports, 269 sessions yielded 355 usable crowd or map segments. I paired the first visit with the first log segment using native PID and timestamp, then checked generation, dimensions, shadow budget, sun progression, release build, source stability, success and exit. Rejoining can repeat a generation number. I discarded partial windows and used the [incident analyzer](../godot-client/tools/alloy/work_trace/incident_stages.py) for focus, retries, updates and losses. I divided total elapsed time by total accepted intervals and weighted stage means by interval count. Native counters use the full endpoint spans, which include the partial edges. These historical comparisons overlap. Do not add their sample counts.

### Same 48 walkers, with and without spawned effects

I unpacked the server modules. The only changed resource in common was `dense_a:2023`. In that area the only differing field was `ScriptSpawn` for 32 of the 48 NPCs. The additional compiled `live_fx_walk` script applies effects 277, 224, 550 and 267, then starts the walk. The recorded client source manifests agree after excluding one unused test, `support_receipt_check.gd`. These are older builds and randomly walking actors. The paths and instantaneous visibility differ.

| Mean | Plain, 2 runs | Effects, 3 runs | Difference |
|---|---:|---:|---:|
| Focused intervals | 4,520 | 5,919 | |
| Actors | 47.45 | 48.12 | +0.67 |
| Effect models | 0 | 95.88 | +95.88 |
| Effect entries | 14.91 | 142.64 | +127.73 |
| Elapsed ms | 13.283 | 15.215 | +1.932 |
| Presenting thread CPU ms | 12.127 | 15.065 | +2.939 |
| Graphics ms | 11.117 | 11.131 | +0.015 |
| Effect stages ms | 0.798 | 2.342 | +1.544 |
| World request ms | 2.016 | 2.903 | +0.887 |
| All actor stages ms | 5.857 | 5.982 | +0.124 |
| Translated draws | 225.25 | 241.28 | +16.03 |

Differences use unrounded means. The plain runs were `444b8b1499 0f39580158`. The others were `d316e1b7de 11642ce9e1 f3c096dcea`. Even the fastest effects run used 2.736 ms more CPU than the slowest plain run. Across all six pairings the effect stages rose by 1.507–1.572 ms, world request by 0.812–1.027 ms and graphics by −0.023 to +0.056 ms. Those pairings share runs.

The extra world cost is traceable further. Across the two groups, CX's CPU timer around `AlloyRenderer.Frame.cs:348–356` and `VulkanFrame.Run` rose **0.483 ms**. The emitter walk in `Scene/EmitterSim.cs:350–492` rose **0.377 ms**. The emitter walk includes culling, state advancement and enrollment. `Framework/FrameZones.cs` distinguishes nested timers, and `Scene/AlloyRenderer.DbPass.cs` calls the walk outside the inner draw. Do not add these times on top of world request. Particle GPU time per presentation changed from 0.578 to 0.580 ms. Compare the number of active emitters, attached pieces and visible particles per owner against stock before attributing the rise to duplication. Each model can legitimately contain multiple emitters.

**This separates the cost of enabling effects from the cost we can save while keeping them.** Even deleting all of the measured difference would leave the old plain crowd near 75 FPS. Removing effects is not a proposed change.

### Same client per group, 20 plain walkers versus 48 with effects

I matched the complete recorded `sourceSha256` dictionaries, including native binaries, for **12 groups, 60 heavy runs and 34 light runs, 196,886 intervals**. I separately checked every server module (`fd0f9c79089842a0…` or `69479555fb21eb21…`) and installed client manifest (`ebcdef2f5000…`). The small module removes 28 NPCs from the plain area. These samples span older pacing changes. Each group gets one vote in the median.

| Heavy minus light | Median | Range |
|---|---:|---:|
| Presenting thread CPU ms | **+6.981** | +6.619 to +7.229 |
| All actor stages ms | +2.845 | +2.706 to +2.905 |
| ↳ Pose inputs alone | +1.353 | +1.314 to +1.380 |
| ↳ Scene advance alone | +0.457 | +0.374 to +0.493 |
| Effect stages ms | +2.013 | +1.935 to +2.094 |
| World request ms | +1.331 | +1.261 to +1.488 |
| Graphics ms | +0.123 | +0.036 to +0.795 |
| Elapsed ms | +1.237 | +0.843 to +4.459 |

The median increase was 26.92 actors, 457 pose owners, 95.79 effect models and 138.62 active effect entries. The heavier scene spent about 2.22 ms less in the recorded sleep path. Other waits also differ. CPU growth does not translate one for one to wall time. Both arms used the standalone client.

A later matched group (`d85ed7ab3d30…`, 9,980 heavy and 5,614 light intervals) makes the second limit visible. Elapsed time grew from **10.696 to 15.041 ms**, CPU from **8.160 to 14.908 ms**, graphics from **10.290 to 11.084 ms**, and sleep fell from **2.319 to 0.027 ms**. Even the 21-actor run averaged 93.5 FPS. A target of 110–120 at native resolution needs a check of graphics throughput and pacing as well as a faster gameplay loop.

### Control for draw counts

I matched 86 map-closed and map-open samples in the same sessions. Keeping mean actors and mean effect models within one of the prior window left 64 pairs, 133,192 closed and 128,605 open intervals. The median change was **+15.73 translated draws, −0.003 ms elapsed and +0.022 ms graphics**. Opening the map came second, so this cross-check cannot separate order effects. It does rule against treating an extra 16 draws as an explanation for the effects result. This test concerns a settled map. It excludes the act of rebuilding a map.

## Actor playback keeps going back through the entire request path

I started with a count known from the fixture. There are 48 actors, two with an extra animated garment. A single playback decision per actor can produce 50 piece requests. There should be one scene advance per tick. Stationary actors with unchanged primary runs should need no new *synthetic* starts after admission unless some state or contract requires one. Test that last prediction against the original game and preserve callback delivery.

I used the installed v0.18.6 pair with the actual gameplay class, no graphics or timing, eight 16 ms simulation steps. The mixed control used real path, terrain and footstep data. The closed recorder traces had no dropped frames or ends. Two independent instrumented copies agreed with timers disabled.

| Across eight steps | Stationary | 16 walking and 32 stationary |
|---|---:|---:|
| Time queries | 400 | 416 |
| Rest requests | 400 | 272 |
| Walk requests | 0 | 128 |
| Start callbacks | 400 | 400 |
| Other observed arrivals | 0 | 16 end-of-rest events, 2 footsteps |
| Exact repeat requests for stationary pieces after step one | 350 of 350 | 238 of 238 |

The 48 stationary actors retained their animation inputs, serials and transforms. The mixed probe compared generation, actor, slot, clip, rate, flags, start time, binding, rig identity and motion revision. There were 34 stationary pieces × 7 repeated ticks. On a checked mixed tick the trace recorded 48 pose applications, 50 queries, 50 requests, 50 callbacks, 48 motion inputs, 16 actor transform writes and one scene advance. Dirty transforms worked. Playback still ran.

[The normal update](../godot-client/systems/native_render/live_world.gd#L1762) traverses motion owners. [The unchanged test](../godot-client/systems/native_render/live_world.gd#L1900) controls state recording, while `combat.base_frame` still runs. [Combat playback](../godot-client/systems/combat_animation.gd#L236) can issue `_play_ensured` again. [The rig check](../godot-client/systems/model_rigs.gd#L1065) declines to claim a local run for a CX-bound actor. That preserves CX ownership. Stock CX `managed/Alloy/Db/DbAnim.Runs.cs:156–274` examines the queue, can reuse a run, applies flags and rate and can signal START. Equal calls can have observable effects.

**The original game narrows where it is safe to investigate.** I checked the saved creature tick and receive disassembly against the local executable with SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. The steady idle path at `1407fcd70` can finish without a new base request. The gait path at `1408114d0` can request every tick and at completion. Stance changes at `1407fd380/3a9`, cues at `1407fbd10` and the receive path at `140781e80 → 140783209` have independent reasons to request a run. A receive can reassert idle even without bit 4. The live stock request rate remains unmeasured.

**The second path is real.** In a four-actor control with two garments, I changed names only, ran the regular update and advanced CX. [Delta reception](../godot-client/systems/native_render/live_world.gd#L1158) calls `apply_pose` before notification, even when it omits transform publication.

| Changed owners | Pose applications | Time queries / requests / callbacks, each |
|---|---:|---:|
| None | 4 | 6 |
| One body only | 5 | 7 |
| One wearing a garment | 5 | 8 |
| All four | 8 | 12 |
| None again | 4 | 6 |

All five cases still had four motion submissions and one scene advance. Comparing the two passes with all four changed gave six identical query inputs and returns, but only four identical requests. Two rates changed. A registered listener saw garment slot 11 then body 0 on **both** passes. A blanket guard on actor ID, frame, name or clip would be wrong.

**First experiment to implement after research.** Count currently eligible synthetic idle decisions in a real, fully opened session. In an isolated candidate, let the upstream producer omit only a proven redundant idle decision on a regular tick. Require an acknowledged successful request after [binding and slot checks](../godot-client/systems/model_rigs.gd#L116), matching current native primary run, unchanged owner lifetime, revision and raw mirrors, same pieces, rate, flags and stance. Invalidate on admission, remap, action, queue, cue, path, correction, side change, listener or another writer. If current APIs cannot prove equivalence, keep issuing the request. Never filter a callback, forge a clock, suppress a packet event or stop scene advancement. Check run time, blend, pose, garment order, combat, footsteps, reentry and retirement. Prove any change in synthetic start counts matches original behavior.

The fixture does not open every live service, including the special-pose filtering path. Historical live trace `2af72df5d1` over 2,673 frames showed 47.10 motion inputs/frame, 15.76 gait requests, 11.26 byte-identical motion inputs, 16.90 differing only in step and 18.91 with other changes, plus 56 first observations. Those counts describe **motion inputs**. The number of disposable live idle playbacks remains unknown. Step can matter even when position does not change.

## Effects, sounds and the missed gameplay path

[The effect walk](../godot-client/systems/native_render/effect_world.gd#L1016) proves which host owns each visual and groups consecutive passive records. [Each clock](../godot-client/systems/visual_clock.gd#L42) retains its own fractional age. A sound handle triggers another host position read and [a conversion](../godot-client/systems/native_render/effect_audio.gd#L9) from the Godot pivot to `Color(x, -z, y)` for binary32 rounding, then three writes to the retained array, including the zero height offset. The native quiet-clock batch excludes attached sounds.

Historical live trace `2af72df5d1` recorded 144.29 voice XYZ requests and 95.94 passive followers per frame. Two independent older instrumented walks had all slot counts and time accounted for. These figures include instrumentation and predate the latest changes.

| Mean ms per sampled frame | `3efd9d3593`, 64 | `745f71ac57`, 62 |
|---|---:|---:|
| Lead and follower checks outside the clock | 0.540 | 0.536 |
| Lead and follower clocks including sound | 0.461 | 0.463 |
| Type 5 program including publication | 0.598 | 0.640 |
| Empty follower searches | <0.001 | <0.001 |

I ran four new count-only cases through real clock and sound code with synthetic records, eight fractional steps, staggered starting ages, no renderer. I counted each coordinate input after conversion against the first one for the same owner in that step.

| Setup | Clock steps and XYZ writes, each | Lead checks / followers | Same coordinates already seen this step | Same as previous step for handle |
|---|---:|---:|---:|---:|
| 48 owners × 3, 16 moving | 1,152 | 384 / 768 | 768 | 672 |
| 32 × 4, one Type 3, 16 moving | 1,024 | 256 / 768 | 768 | 448 |
| Same, interleaved by owner | 1,024 | 1,024 / 0 | 768 | 448 |
| Same, grouped and all moving | 1,024 | 256 / 768 | 768 | 0 |

**The repeat is within a tick, even while moving.** Test preparing one exact triple for an uninterrupted run of handle writes sharing a proven pivot. The grouped 32 × 4 fixture predicts 256 preparations instead of 1,024 with 1,024 distinct clock updates and 1,024 ordered voice writes. The interleaved case should fall back. Preserve precision, signed zero, independent age, callback ordering and lifetime invalidation. Do not sort records. The 0.46 ms includes much more than conversion. Removing 75% of coordinate preparations does not save 75% of that time.

The original paths at `140767240`, `140971a80` and `1401e15a0` preserve physical order and write position even before testing whether a sound plays. `140972090` updates only specific program types. An empty duration sound does not authorize dropping the write. The two current end snapshots each showed 145 blank voices after rejoin. They cannot establish the voice population inside the timed windows. The synthetic Type 3 case emitted `visual.program-start-unimplemented:3` and `visual.program-attach-unimplemented:3`. Check these against the original path and actual model admission before drawing a visual parity conclusion. A gameplay duration clock and CX's native emitter simulation perform different work.

### The opacity check missed the real class

[The launcher](../godot-client/native_live_world.gd#L6) creates [the pending-appearances subclass](../godot-client/systems/native_render/live_world_pending_appearances.gd). [The constant-opacity shortcut](../godot-client/systems/native_render/effect_world.gd#L513) requires the exact base script path. The [existing fixture](../godot-client/tools/alloy/alpha_owner_count_check.gd) used that base class. I exercised all three classes with the same 32 steady writes.

| Case | Base fixture | Gameplay subclass | Custom subclass |
|---|---:|---:|---:|
| Current direct writes | 32 | **0** | 0 |
| Current copies / rechecks, each | 0 | **32** | 32 |
| Isolated two-class check, direct writes | 32 | **32** | 0 |
| Isolated two-class check, copies / rechecks, each | 0 | **0** | 32 |

First-touch, changed owner, nested publication and custom paths passed their controls. Extend the regression to instantiate the gameplay class before adopting that narrow check. Keep the unknown subclass fallback. Across 867 earlier publications the measured index lookup was 614 µs total and pre-write revalidation 3,284 µs total, or **0.010 and 0.053 ms per sampled frame** respectively. These numbers put the defect in perspective. They do not measure today's saving.

## Why values get converted so many times

There is no runtime source-code translation in the traced frame. The client is crossing calling conventions, object lifetime boundaries and coordinate or text formats. Some of that work starts again because the **producer asks for the same operation again**.

### 1. Animation and movement

* [GDScript](../godot-client/systems/model_rigs.gd#L1436) sends generation, object, part and clip using a dynamic call. [Godot documents this API as variadic with a Variant result](https://docs.godotengine.org/en/stable/classes/class_classdb.html#class-classdb-method-class-call-static). [Static typing](https://docs.godotengine.org/en/stable/tutorials/scripting/gdscript/static_typing.html) helps local operations. It does not change that API.
* [C++](../godot-client/tools/alloy/alloy.cpp#L822) binds managed entry points once. Per invocation it unpacks and checks arguments, prepares [UTF-8 data](../godot-client/tools/alloy/alloy.cpp#L1503) and calls unmanaged entry points. [C#](LiveActorCalls.cs#L81) checks the area and owner, decodes the clip and asks CX for time and length. Two floats return through a Godot Vector2. The simple query does not require a second Rust animation calculation. On a [play request](LiveActorCalls.cs#L122) rate and time become native floats. [A callback](LiveActorEvents.cs#L143) can immediately travel back through the event name and five Variant arguments. This is synchronous, with reentry and possible retirement. Primitive values already suit the [documented .NET native interop approach](https://learn.microsoft.com/en-us/dotnet/standard/native-interop/best-practices).
* Across 4,653 historical presentations (`f1d929497d 586fc22bf1`), 221,269 whole requests took 1,172,668 µs, **5.30 µs/call or 0.252 ms/frame**. The 295,741 time queries took 290,502 µs, **0.98 µs/call or 0.062 ms/frame**. Even eliminating both entire measured spans would recover at most their sum of **0.314 ms** in that probe, under 5% of the required gain. That includes CX work and callbacks. Text and boundary conversion alone are a fraction of the total. Base playback and cues cost 1.688 ms including the 0.656 ms setter. Measure eligibility upstream of the setter. Do not add enclosing times.
* The [movement batch](../godot-client/native/world_motion_batch.hpp#L327) already uses a typed callback for part of the work. The gameplay pivot and [Alloy transform](../godot-client/tools/alloy/live_world.gd#L1414) both consume display position and facing. Share an unchanged yaw only across a proven stable observation. The [15 motion inputs](../godot-client/tools/alloy/live_world.gd#L1438) describe desired position, path, rates, factors and step. Desired and displayed positions can differ. [Motion](LiveActorMotion.cs) and [pose facts](PoseInputs.Bridge.cs#L132) reach CX and its Rust pose routines. The repeated reads around `pose.rs:3159–3165,3249–3255` need identity and revision counts. [Actor slot composition](ActorSlots.cs#L70) after a transform needs comparison to stock `ObjectSlots.Xform.cs:63` on the same dirty slots. Neither proves duplicate solving.
* Whole motion and pose submissions cost 0.154 and 0.187 ms/frame in the older actor probe. A different movement probe measured floor checks at 0.692 ms and publication at 0.398 ms inside 1.453 ms. More interesting than scalar conversion is a second ground query for the same mover and support revision. Key any count by transaction, subject, source, support ID, time, area, path segment and collision revision. Moving supports, steps, ramps, doors and correction callbacks invalidate simplistic reuse.

### 2. User interface

[The nameplate collector](../godot-client/tools/alloy/cx_nameplates.gd#L189) deduplicates within the active frame. [The 20 inputs](NameplateInputs.cs#L144) include six strings. Five text fields pass from UTF-8 through managed text, [the active game code page](WindowLanguage.Bridge.cs#L56) and a byte-preserving Latin-1 carrier for CX. The portrait is a plain resource name. This preserves byte lookup, replacements and localized text. Repeating static metadata each frame is a candidate when nameplates are active. Test a retained encoded value only for the same session, code page, disclosed lifetime and metadata revision. Keep screen anchor, focus, visibility, attitude, damage and withdrawals live. Measure as a separate populated overlay case. The ordinary closed-panel crowd's HUD stage averaged only 0.165 ms.

### 3. Protocol and the second JSON round trip

[The sender](../godot-client/tools/raw-world-deltas.cjs) projects and encodes a canonical row for comparison. When it has an accepted motion receipt, [the mirror check](../godot-client/tools/raw-world-motion.cjs#L108) parses the prior row, verifies lifetime and field presence, applies the confirmed motion and serializes again to check exact equivalence. [Wire framing](../godot-client/tools/raw-world-frames.cjs) then encodes a marked change if other fields still differ. The replay prevents an old facing lock, missing field or unconfirmed change from disappearing.

I counted actual JSON calls on 16 candidate rows in a 48-object fixture. All five cases and 31 related tests passed.

| Case | Comparison encodes | Previous parses | Replay encodes | Rows emitted |
|---|---:|---:|---:|---:|
| Unchanged | 16 | 0 | 0 | 0 |
| Metadata only | 16 | 0 | 0 | 16 |
| Unconfirmed motion | 16 | 0 | 0 | 16 |
| Confirmed motion only | 16 | 16 | 16 | 0 |
| Confirmed motion plus metadata | 16 | 16 | 16 | 16 |

The mixed case additionally encoded 16 marked wire rows. The two current **whole sessions** recorded 10,771 comparison encodes, 5,186 upserts, 2,726 marked and 54 suppressed. This implies at least 2,780 previous parses and replay encodes. Across 898 plans, area reuse was 722/722 and UI reuse 701/722 delta updates. Retaining an immutable canonical prior row could remove parsing if property order, omitted fields, all lifetime checks and exact output survive. Simply comparing motion fields is unsafe.

The sender runs in a separate Node process. Historical diagnostics across 933 plans averaged 0.219 ms for comparison encoding, 0.181 ms for motion comparison, 0.208 ms for header/area encoding and 0.139 ms for wire encoding **per plan**. These times cannot be subtracted from the presenting thread. [The receiver](../godot-client/native_live_world.gd#L1480) polls without blocking and [decodes with ordered delivery](../godot-client/systems/bridge_frames.gd#L95). The more important question for hitches is how much gameplay work lands in one delivery.

## Hitches require different tests

### Network bursts in the current crowd

Of 3,890 complete current intervals, 272 reached 18 ms. The incident recorder kept 51 selected peaks. **41 of 51 spent at least 2 ms in protocol, 16 spent at least 4 ms.** The mean was 3.252 ms on these peaks versus 0.289 ms across the complete windows. The largest, frame 1226 of `70716c036b`, took 25.443 ms including 6.598 ms of protocol. One engine update, no texture retry. Replacing each peak's protocol time with the overall mean arithmetically moves 32 of 51 below 18 ms. This arithmetic shows sensitivity to protocol spikes. It excludes the other 221 slow intervals.

`raw-world-end` completes an assembled world update and invokes gameplay. It omits work delivered alongside it. I compared archived delivery diagnostics `96c51b8d32` and `c5dc235dfa` for a single delta per read. I grouped by object count, marked rows and perception candidates and weighted each of the 66 shared groups by its smaller count, 277 observations per side. All recorded messages were delivered.

| Per matched read | Earlier ms | Later ms |
|---|---:|---:|
| Decode | 0.614 | 0.338 |
| World-end handling | 2.534 | 2.342 |
| Decode plus world-end | 3.148 | 2.680 |
| Movement in the same delivery | 0.009 | 0.354 |
| **Decode plus entire dispatch** | **3.216** | **3.106** |

Across all single-delta reads, the 4 ms count for decode plus world-end fell from 94/407 to 30/406. For the full delivery it fell from 102/407 to 84/406. **Movement shared 223 later delta reads versus three earlier and was present on 65 of the later 84 long reads.** The order of delivery changed the apparent saving. Across all reads and frames the two diagnostics used 0.301 and 0.256 ms/frame. These are two historical sessions with mixed crowd and map phases. Measure receipt to visible frame and total gameplay application before changing the decoder again. Preserve acknowledgments, catches for missing revisions, ordering and callback visibility.

### A different, ordinary session

I separately analyzed generation 3 of the older session with PID 7856. It predates the current changes and used 3096×1232 internal resolution on a 3440×1369 output. The local-shadow and sun counters showed 28/32 and zero versus 4/8 and four in the controlled scene. Graphics cost, workload, map and movement differ. This is unsuitable for a stock or FPS comparison.

* Over the first three coverage windows, 1,884 intervals averaged 15.94 ms, 331 reached 18 ms and there were 14 retry attempts. Two later clean windows had 1,812 intervals averaging 11.05 ms with only two reaching 18 ms. Population and load changed.
* There were 39 selected incidents. Seventeen had texture retries and those account for all selected incidents with multiple engine updates. Retry work itself peaked at 1.128 ms. A second full gameplay update before the next successful presentation can cost much more. Two incidents also spent about 18 ms on map work. Preserve simulation and delivery on retries. Identify only preparation that can be retained without stale resources or lifetimes.
* The largest **non-retry** example was frame 4808 at 71.643 ms. World request took **42.923 ms**, actors 18.487 ms including a 0.927 ms scene step, reported submission body 1.054 ms and managed GC pause zero. The long request needs CPU samples, scheduling and native markers on the same frame. There is no evidence identifying that 42.923 ms as a Vulkan wait.
* I joined all 23 graphics summaries by exact log text and frame. The only two 300-frame periods above 700 translated draws ended at frames 737 and 1037, with 807 and 1,328. Only these two showed `vk ui windows 0` among the four largest uploads, at 127 and 632 KB. The distinct GUI vertex stream remained 210 KB. The other periods ranged from 434 to 527 draws. The corresponding second 10-second window had 1.618 ms HUD work versus 0.383 and 0.347 either side. The underlying world overlay includes multiple producers. Count vertices by nameplate, combat text, map and highlight on the same frame. The 71.643 ms event fell in a later **509-draw** period. A period average cannot identify its instantaneous draw count.

### Graphics, timing reliability and worker limits

The current two full walks had 4,677 presentations with 4,662 delayed graphics measurements. CX periodically drains its timestamp bank in `managed/Alloy/Pass/VulkanFrame.cs:113`. The 15-sample shortfall is consistent with that cadence. Average graphics span was 11.015 ms. GPU pass totals divided by presentations were 3.591 ms for `def walk`, 1.890 water, 1.445 post, 1.109 G-buffer, 0.575 particles and 0.161 shadow bake. The small bake time does not include lighting work inside the deferred pass. On the CPU, acquisition averaged 0.003 ms, sleep 0.028 ms, timeline wait zero and command translation 0.684 ms for one list and about 242 translated draws. Translation here means Vulkan commands. It is separate from string encoding. Do not sum overlapping CPU and GPU clocks. [Khronos describes timestamp placement and overlap](https://docs.vulkan.org/samples/latest/samples/api/timestamp_queries/README.html).

**The large reported NVIDIA queue figure fails a consistency check.** In the ordinary session I dropped four periods at each end. The remaining 15 periods contained 4,370 reports at a weighted mean of 174.92 ms, totaling 764.39 seconds. Even counting the entire device lifetime up to the last retained period, two continuously occupied slots would provide only about 426 slot-seconds. Rust `graphics/vk/backend/latency.rs:124–153` derives the value from nonnegative GPU-start minus render-submit-end. `device/present.rs:448–450,535–540` gates reuse with two frames in flight. The sum cannot represent unique residence inside that two-slot interval under those assumptions. Check repeated reports, frame IDs, marker placement, queue and clock attribution first. [Khronos defines the GPU start and marker fields](https://docs.vulkan.org/refpages/latest/refpages/source/VkLatencyTimingsFrameReportNV.html) and [the application submission ID](https://docs.vulkan.org/refpages/latest/refpages/source/VkLatencySubmissionPresentIdNV.html). This test does not identify the cause of the discrepancy.

Stock CX `d5083fdb` and the installed standalone line `b2028ac2` both have a synchronous presentation boundary. Read `docs/owned-resource-lifetimes.md:204–212`, `Db/SeamDraw.cs:48–92` and `Db/RenderSnapshot.cs:148`. Publication folds state before a held snapshot is released. Moving the draw to a worker without separating that mutable state could race callbacks, resources and scene ownership. There is already parallel staging above its threshold of 512, with six workers and the owner. The [previous worker experiment](README.md#december-31-actor-worker-scaling) took 413.6 µs with 12 workers versus 317.6 µs for the original kernel. It measured that kernel alone. For further threading, first demonstrate sufficient immutable work and account for copying, waiting and ordered commit. Judge throughput by time per successful presentation.

### What actually differs from stock

I compared the Git objects at the v0.18.6 pin and standalone commit in the isolated build root. The files for the run queue, scene emitter step, DB view pass, frame draw, snapshot, seam, stage pool, frame zones and Vulkan frame are byte-identical. So are both latency files and the core Rust presentation file. The Rust device presentation diff adds the window bridge declaration and a release call at window teardown. The managed transform diff passes the shell into the rotation helper. Rust pose service changes include standalone binding and actor facts. The separate build worktree also contains four local Rust changes in NUI and build detection, left untouched. These comparisons cover named files, not all possible effects of compilation, other bridges, settings or different inputs.

**No matched retail NWN + Alloy timing exists in this analysis.** The original tick and stock CX establish possible behavior. Only a matched retail control can quantify the integration penalty. Comparing an ordinary play session to a purpose-built stress crowd cannot do that.

## Recommended sequence and stop conditions

These are proposed checks for the active performance item. The [inventory](CX-FUNCTIONS.txt) remains authoritative. No optimization here was installed.

1. **Establish the two limits first.** Once games are closed, run the isolated full, half, half, full diagnostic at 3440×1369 and 1720×685, keeping four active point shadows, sun, scene, route, quality settings and actual population. The prepared diagnostic changes window size, which also affects presentation and UI. Verify the effective render dimensions and repeat at fixed output with only internal scale changed before attributing an effect specifically to pixel cost. A reduction in graphics time with nearly unchanged elapsed time confirms CPU pressure. If elapsed follows graphics, examine deferred lighting, water, output scale and pacing against stock. Lower resolution is a diagnostic only. Follow with separately selected stock NWN + v0.18.6 on the same server content, camera, quality, crowd and movement wherever possible. Check actor, garment, effect, particle, shadow and UI counts before comparing. Reject a mismatch. Keep the separate Godot comparison required for parity distinct from both.
2. **Measure the producer before changing it.** Use the prepared count run and separate one-in-eight sampled run to split real idle, gait, correction, packet and listener work. Include owner, initiator, lifetime and revision. Keep these diagnostics out of FPS trials. Allow 30 minutes to prove eligible idle volume and bound the upstream work. If the eligible inclusive cost is below 0.1 ms/frame, stop pursuing that path. Otherwise test a single producer-side change under the actor checks above.
3. **Investigate the whole effects path.** Re-run the same 48 actors with and without the four authored effects as a diagnostic control, then restore all effects for acceptance. Attribute lead checks, clock work, opacity, model binding, emitter enrollment and Vulkan recording separately. Give the coordinate preparation and exact class fix one functional batch with separate controls. Stop after 30 minutes if the stage saving is negligible. Compare stock emitter populations and model admissions before investigating any native cost. Do not drop sound writes or blank-looking effects.
4. **Treat spikes independently.** In a bounded capture, join packet serial, movement revision, delta callback, engine update number, retries and presentation ID. Record all slow intervals or a loss-accounted histogram. Correlate the largest non-retry request with thread running, ready and waiting time and matching GPU timestamps. Use [Windows CPU analysis](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/cpu-analysis) to separate executing from descheduled threads. Stop investigating a cause if it is absent on repeated spikes. Investigate heavy overlays separately from map opening and steady map drawing.
5. **Acceptance requires full-quality replicated results.** Use private desktops on the secondary monitor without activation on the user's desktop. Defer on any user game. Use at least three independent order-balanced pairs with at least three complete focused windows per arm per session, original resolution, matched population and shadows. Compare run-level differences, thread CPU, GPU coverage, elapsed mean, ≥18 ms fraction, ≥30 ms counts and worst incidents. Require a repeatable improvement larger than between-run variation. Prioritize changes worth at least 0.5 ms sustained or a reproducible tail reduction. Verify movement, poses and cues, sound, hit tests, combat, inventory, HUD, travel, rejoin, retirements, no lost callbacks and zero faults. The final performance target remains **8.33–9.09 ms** at full quality.

The local evidence package contains per-run and per-group CSVs, full stage budgets, selected incident rows, counter results, protocol checks, source object hashes and a checker. Raw personal logs, resource archives, client binaries and user settings are excluded.
