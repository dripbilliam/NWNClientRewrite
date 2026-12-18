# Character animation and rig parity · 16 December 2026

Tracking [#528](https://github.com/dripbilliam/NWNClientRewrite/issues/528). Animation is the active topic. The observed **+1.414 ms** is the difference between two NWNAnalog crowd workloads. It does not measure a gap to native.

## Saved measurements

| Source and scope | Mean (ms) | p95 (ms) | p99 (ms) |
|---|---:|---:|---:|
| Native `Scene::Animate`, 1,766 settled world frames | 1.7683 | 2.0347 | 2.3890 |
| Native `Gob::Animate`, included in Scene | 1.760 | — | — |
| Native recursive `Part::Animate`, included in Gob | 1.271 | — | — |
| NWNAnalog `callback_rigs`, 48 ready reporting windows | 3.0901 | — | — |
| ↳ `actor_animation` | 2.2257 | — | — |
| ↳ `actor_skin` | 0.3766 | — | — |
| ↳ `actor_attachments` | 0.1608 | — | — |

Native source is the saved `nativetrace.tracy` area capture (see [area comparison](native-area-comparison-2026-12-16.md)). The rewrite data comes from `native-session-1797408882358.performance.jsonl`, averaging windows with ready state and at least 150 frames. These rows have different scope and workload. Do not sum inclusive rows, derive frame percentiles from window means, or use their ratio to declare parity. Native visited 417–418 Gobs per frame and roughly 3,407 recursive Parts. These counts include noncharacters. Native AI calls cannot identify the animated population.

Within the saved rewrite animation mean, body playback was 0.8989 ms, native model playback 0.3736 ms, foot placement application 0.2053 ms and AnimationPlayer 0.1576 ms. Restoration runs before the per-entry stopwatch. A separate busy window at tick 209976 of `native-session-1797383782551` recorded 4.5043 ms for the whole rig callback, 3.2918 ms for animation, 0.5279 ms for skin and 0.2037 ms for attachments. The recorded clients selected `--rig-skin-publisher=native --skeleton-force-pass=once`.

## Inspection of the installed client

SHA-256 of `bin/win32/nwmain.exe` matched the Ghidra project, `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. Addresses below use its preferred image base. Ghidra 11.3.2 read-only decompilations and instruction listings are local to `.cache/rig-parity-dec16/{ghidra,agent-native}`. Each address is a function entry unless identified as a call or instruction.

| Step | Native evidence | Rewrite consequence |
|---|---|---|
| Update | `140767d50` gets snapshot delta after AI. Call `140767fd3` enters module `1407cffc0`, then area `1407e7da0` via `1407d031b`. Call `1407e9054` dispatches to scene. | Keep the simulation timestep independent of profiling time. |
| Scene | `1400c5210`, loop `1400c56bc–6fd` traverses the scene array in reverse, rereading count after calls. `14004e11d–12f` guards repeat visits in the same scene generation. | Count actors and animation work, including dependency-triggered calls. Preserve callbacks that change ownership. |
| Admission | `14004dbd0` processes behavior and look-at before its model gate. Force animation bypasses scene pause. A modeled Gob outside the view volume skips runs, cues and recursive traversal when Gob +F0 is zero and model +92 bit 0 is clear. `140091a9d–aaf` sets +F0 for dynamic or dynamic-affecting lights. | A generic hidden-node check cannot reproduce these conditions. Keep unrelated visibility policies out of this pass. |
| Sampling | Calls `14004e858` and `14004e871` apply each run's hierarchy, then its events. `14004fe90` matches children by identifier starting at the corresponding child slot with wrap. A manual Part (+60) suppresses only its own controllers. `140051c50` writes sparse scalar/vector and quaternion channels into existing Part state. | Keep blend order, unkeyed channels, manual descendants and cue-time state. Do not reset every Part before a run. |
| Events | `14004fce0` traverses (old, new] forward and [new, old) backward with split wraps. `14004e9e0` is subsequent Part recursion. The sphere refresh at `14004e8ee` follows on every fifth admitted tick. | The recursive Part zone does not measure controller sampling. Test forward, reverse, wraps, ties and reentry separately. |
| Anchors | `14008c6f0` reads the target Part's world transform before selecting full, translation, rotation or no-orientation attachment behavior. `14008f870` composes the parent chain, owner scale, rotation and translation. | Read current anchors after pose changes. Preserve live world position, held orientation overrides and wearer scaling. |
| Draw | `1400deb40` checks renderability at `1400deb52` before `1400e0410` invokes `1400df000` and `1400deb90`. Bone gathering appends rigid positions and orientations in hierarchy order, recursing only through authored children. GPU execution walks 64 signed palette entries, skipping invalid indices and terminating at the second valid zero. | Native skin preparation is outside Scene animation. NWNAnalog publishes skeleton poses in the rig callback. Keep publication and draw submission separate in both clients. |

## Fresh offline checks and measurements

The two clients in this experiment are the **old and new rewrite**, both on Core E Atlas. The native NWN:EE recording above remains a separate reference. Runs used the same installed data, camera, 15 characters, 35 active body owners, 1,618 nodes, 36 attachments, 20 skinned meshes and 12 actors with foot placement. There were zero separate `native_owner` instances. The support surface includes flat and sloped areas. No server, AI, loading or unrelated world rendering was part of the timed loop.

### Native evidence and implementation

* `Gob::PlayAnimation` at `140052580` clears runs on null, searches for reusable runs by name, clamps the starting time, orders base and overlay runs, and can notify a replaced run synchronously. The initial positive clock word is `B727C5AC` (about −0.00001 s). `GetAnimation` at `1400510b0` checks live runs before looking up a model clip. `FindAnimation` at `140050f80` follows the model chain and looks up the terminal default. `Gob::Reset` at `140053110` recalculates scales, evaluates the root at zero and emits GobReset. Destruction at `1400889c0` clears animation runs before scene removal.
* At `140051dce`, the controller calls `140231cd0`. The latter flips the sign of the current WXYZ quaternion for a negative dot, then returns the adjusted current orientation for |dot| ≥ 1, even for weight 1. The finite interior at weight 1 has sine ratios 1 and +0. The fast path keeps the signed-zero multiply and add and avoids the redundant trigonometry. `140051530` uses the same routine between authored keys.
* Body bindings limited to position (+16), quaternion (+28) and uniform scale (+44) stage 32 bytes each way instead of 576. Staging preserves per-Part rollback if a later field or key is invalid. Other layouts retain full storage. In 240 updates the compact path served 213,600 controls, removing 232,396,800 bytes of requested copies in the source. This is a copy count, not a hardware bandwidth measurement.
* The native draw skips invalid palette entries. The production rig now maps unused slots to the identity bone, keeping each valid slot independent. The mesh retains all 65 shader binds, including the unweighted fallback, with original indices and inverse poses. The shared-skeleton path and legacy script path keep their previous full layout. Use `--rig-skin-palette=full` to compare.
* The client has a cosmetic two-joint foot solve. The inspected native path identified attack attachments and footstep cues, without an equivalent per-tick leg solve. Retaining this feature preserves visual quality. Six fixed basis fields replace three temporary arrays per corrected leg. `--rig-body-profile` with frame profiling explicitly enables the optional timing breakdown. Its overhead is excluded from the timings below.

### Matched results

Each row pools six trials of 240 samples per build in process order before, after, after, before. Each process alternated script arms, recording the matching script and DLL for the primary comparison. Headless measures the rig CPU loop. Rendered CPU measures the same loop under Vulkan Forward+ at 1280×720. Wall time spans the loop through the next process frame, including submission and waits. It is neither GPU-only nor live-area FPS.

| Metric (ms) | Before mean | After mean | Change | Before p95 | After p95 | Before p99 | After p99 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Rig CPU, headless | 1.1650 | 0.9977 | −14.36% | 1.545 | 1.308 | 2.124 | 1.550 |
| Rig CPU, rendered | 1.0942 | 0.9579 | −12.45% | 1.271 | 1.085 | 1.433 | 1.180 |
| Rendered frame interval | 1.7627 | 1.5835 | −10.17% | 2.117 | 1.858 | 2.495 | 2.102 |

Both builds recorded 269 draws in every measured frame. The slowest rendered frame increased from 3.948 to 7.356 ms. At that sample (`sparse1`, candidate trial 1, sample 51), rig CPU was 0.960 ms. The remaining 6.396 ms is outside the measured rig loop. The cause remains unresolved. The largest headless rig sample decreased from 3.170 to 2.017 ms.

Before compacting the palette, the first experimental pass (`run1 run2`) reduced mean rendered rig time by 4.77% and wall by 3.86%, with wall p99 increasing by 8.75%. That result is separate from the combined run above. Neither estimate should be added to the other.

### Independent equivalence

* Across 241 states, the ordered SHA-256 for node and attachment transforms, shader-slot poses, clocks and cues matched across both scripts and both builds at `8d633bdc745027524cd608e3806f565d533f0074f6ce0bed97b5aa5034f80682`. There were 176 cues, 2,400 corrected legs, 8,400 body applications, 435,600 scene transform writes and 4,800 forced skin updates per arm.
* The fixture reduced physical bones from 1,300 to 240 and slot publications from 307,200 to 52,800 (−82.81%). All 1,300 shader slots still compared exactly every frame. Vulkan readback compared 313,920 baked vertices across 240 mesh samples with zero error. The 12 paired images matched pixel for pixel within each build. Both runs returned baked-vertex hash `05826a866ee8c6e42c99087368c9c282bed57de734824cd54033a548d4a4a033`.
* The 90-case storage probe checks partial writes, invalid rows, manual suppression, sparse and full bindings, sign and endpoint behavior. Both DLLs returned `203336e5b73580b490119d96e991e6f981cb04f3d1a5460b73b957f894af968a`. The 3,406 steady-loop checks, manual/overlay/cue checks and foot placement checks passed. Separate graphical sparse-skin checks passed with both full and compact layouts including force callback reentry.

### Reproducing the local comparison

Source and raw logs live in `.cache/rig-parity-dec16`. The frozen pre-change scripts are in `initial/systems`, mirrored by `project_rig_baseline.py`. The combined run uses the initial extension `f5c72f5b3f82…` and the archived candidate `sparse/nwn-particle-kernel.dll` (`71d40769ad6d…`). The archived source and build manifest identify this iteration independently of later work.

Run `rig_parity_pair.gd` with `--install=<NWNRoot> --rig-skin-publisher=native --skeleton-force-pass=once` following Godot's argument separator. No other flags selects correctness. Use a graphical client with `--geometry` for mesh and image verification. Use `--timed --samples` for CPU, adding `--wall` in the graphical client or `--details --rig-body-profile` for a separate instrumented pass. Use `python rig_trial_report.py sparse1 sparse2 --script-only` to aggregate the raw logs.

## Follow-up build and measurements

Two more changes affect the body publication boundary. The owner validates each object's native Node3D type at configuration and looks up its generation-checked ObjectID before **each** setter, preserving deletion and close handling across callbacks. Ordinary body updates now request error reports only. Snapshots and opt-in measurements still return full counters.

The follow-up uses DLL `c702005f8262…` and the same original reference. Each row below is a fresh six-trial comparison with 1,440 measurements per side. All six paired means were lower in each scope. The rendered workload stayed at 269 draws.

| Metric (ms) | Before mean | After mean | Change | Before p95 | After p95 | Before p99 | After p99 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Rig CPU, headless | 1.1530 | 0.9645 | −16.35% | 1.509 | 1.236 | 2.115 | 1.605 |
| Rig CPU, rendered | 1.0944 | 0.9272 | −15.27% | 1.251 | 1.055 | 1.434 | 1.202 |
| Rendered frame interval | 1.7464 | 1.5473 | −11.40% | 2.104 | 1.835 | 2.433 | 2.196 |

Use `rig_trial_report.py fast1 fast2 --script-only` to recompute. The maximum frame went from 2.913 to 3.637 ms. The slower 7.356 ms outlier in the preceding build did not recur in this sample. In a separate comparison holding the new scripts constant, moving from the preceding DLL to this one reduced headless mean from 1.0087 to 0.9851 ms but raised p99 from 1.664 to 1.817 ms. These runs (`ab1`, `ab2`, side 1) do not establish a separate tail improvement for that change.

Pose, vertex and pixel comparisons repeated successfully on the follow-up build. Both palette modes passed the publisher's reentry, lifetime, continuation and graphical tests. The authored skin probe passed 133 checks. The older full sealed-catalog fixture could not run on the available capture because its availability list lacked the four corresponding payloads. Two models were also absent from the installed base data. Synthetic checks do not replace that coverage.

## Recovered native character scopes

[Offline Tracy reader and commands](nwn_tracy_rigs.md) describe how to re-export the original capture. The parser matched all source totals across 9,998,267 CPU events and all 1,826 world windows, including 60 warmup windows. The following 1,766 settled frames have exactly 13 complete humanoid hierarchy visits and 908 Part calls each. These signatures indicate a model layout. They cannot identify players, eligibility or active clip count.

| Saved interval union, ms | Mean | p95 | p99 |
|---|---:|---:|---:|
| 13 matching Gob scopes | 0.448516 | 0.513680 | 0.618537 |
| Their contained Part scopes | 0.345215 | 0.395753 | 0.489800 |
| Remaining Gob time, differenced per frame | 0.103301 | 0.125324 | 0.163108 |
| 10 modular body Gobs, 819 Parts | 0.396881 | 0.452551 | 0.544945 |
| Five reproduced body Gobs, 388 Parts | 0.186209 | 0.211725 | 0.273598 |

These are nested subsets. The remaining Gob time includes controllers, callbacks, bounds and instrumentation. Native skin preparation belongs to the draw path, and the trace lacks a separate timing for it. The fixed roots comprise two goblin models and a statue. On average, 295.196 of 417.144 world Gob visits reached a root Part. A missing root visit alone cannot distinguish a pause, repeated visit, missing model or view rejection.

The five reproduced signatures (4, 8, 9, 11, 12 in this export) match every authored Part's name and ancestor path after removing the rewrite's synthetic owner nodes. They use the actual installed character and modular body resources. The native sibling order and live clip set are separate questions. A sixth tree had a different final attachment despite having the correct number of parts. The timing guard rejects it.

## Trace-matched body layout comparison

The stock trace contains the hierarchy and the inclusive Gob duration. It does not record the running clips, blend weights or complete run list. To test sensitivity to this unknown, the replay runs idle and moving clips separately. The synthetic time steps, level-ground support and five admitted actors are fixed between builds. Every native selected interval is disjoint from the other four. The individual Gob scopes include their recursive Part work. The replay measures `ModelRigs._update` for those bodies including the client's foot placement, excluding unrelated equipment and skin drawing. Both sides have 388 authored Parts. The rewrite also has 56 model-owner wrappers and 444 total scene nodes. A ratio between these ranges is indicative only.

| Source, time in ms | Mean | p95 | p99 |
|---|---:|---:|---:|
| Saved native, five Gob scopes | 0.186209 | 0.211725 | 0.273598 |
| Saved native, contained root Part scopes | 0.140689 | 0.161887 | 0.210063 |
| Fresh idle, rendered rig CPU before | 0.161310 | 0.188 | 0.243 |
| Fresh idle, rendered rig CPU after | 0.149039 | 0.178 | 0.213 |
| Fresh moving, rendered rig CPU before | 0.170085 | 0.208 | 0.246 |
| Fresh moving, rendered rig CPU after | 0.156744 | 0.197 | 0.254 |

The candidate reduced all six paired CPU means in both cases. Idle wall mean fell from 0.441941 to 0.418782 ms and p99 from 0.882 to 0.796. Moving wall mean fell from 0.453277 to 0.443541 ms and p99 from 0.872 to 0.807, while wall p95 rose from 0.599 to 0.621 ms and rig CPU p99 rose from 0.246 to 0.254 ms. Both cases submitted 57 draws every measured frame. Both builds completed 1,200 body applications in each 240-step correctness replay. The time series hashes of poses, slots, clocks and events matched before and after for each motion.

Use `rig_trace_replay.gd` with the same install and publisher flags, plus `--hierarchies=<model-only export> --signature-ids=4,8,9,11,12 --pose=idle` or `--pose=moving`. A local `--models-dir=<directory>` can supply additional models. Inspect mismatched layouts with `--audit` outside measurements. The reporting commands for the two runs are `python rig_trial_report.py --trace idle1 idle2` and `python rig_trial_report.py --trace moving1 moving2`.

The relocated original catalog subsequently resolved the four recorded robe payloads. The complete 277-check graphical skin-preparation test passed.

## Twelve animated hierarchies and flexible geometry

**Saved native reference**. The relocated content manifest resolved the original modular resources, custom supermodels, textures and appearance table. The two goblin models load through appearance rows 87 and 5100. Both inherit their animations. The statue in signature 1 is a static placeable (row 6243) with no authored clips or supermodel. Its 26 Part visits remain in the 13-Gob totals and are excluded from the animated cohort. The twelve animated signatures are 2, 4, 7, 8, 9, 11, 12, 13, 14, 16, 10, 17. Each GDScript replay checked all 882 Part names and complete parent paths, plus the ten flexible mesh registrations. No character names or resources are distributed with this fixture.

| Saved CPU interval union per settled frame, ms | Mean | p95 | p99 | Max |
|---|---:|---:|---:|---:|
| 12 Gobs, 882 Parts | 0.437779 | 0.498898 | 0.598423 | 4.482319 |
| Contained Part work | 0.334983 | 0.382982 | 0.475625 | 0.654744 |
| Contained flexible Parts | 0.028879 | 0.037015 | 0.051707 | 0.173619 |

These intervals nest. All 17,660 selected flexible visits were inside Part recursion, ten in every settled frame. None of the 61,449 flexible visits across the entire capture had the separate render-bucket call site as its immediate parent.

### Additional Ghidra coverage

* Part construction at `140087d50` initializes the rotation W and scale to one, translation, child list and manual mask to zero. `140089d20` tears down owned child objects and material. The rewrite keeps independent pose values in the storage owner and weak scene IDs. Character deformation state belongs to the registered group, which releases it on selection loss, source replacement or closure.
* `1400531e0` and `1400532b0` search active runs in reverse and set the matching clock at +14, clamped to the clip. The fractional setter multiplies by the clip duration inside (0,1). `140052a30`, `140050cb0` and `140050d50` register, remove and deliver callbacks. Delivery walks backward, checks the live owner, accepts a wildcard or empty filter, and supplies registered context if event data is null. Never postpone publication past a cue without preserving the intermediate state.
* `140050000` resolves two Parts, retires a previous look-at and creates a special run with flags 8. `140050230` constructs the target controller under an ancestry chain. `140050650` updates rotation keys from the current and target pose, including its disengagement branch. The replay does not identify active native look-at runs. This remains a separate behavioral gap in character playback.
* In `PartDanglyMesh::Animate` at `14004ef50`, `14004f467–49c` requires the animating scene and clamps the supplied float to [0.0125, 0.035] seconds. In this installed binary, a single admitted visit advances once. `1400abac0` creates the velocity array lazily. At `14004f5ce`, travel above one unit copies the rest positions and retains velocity. The alternate branch at `14004f5ee` recognizes the previous rotation's three zero vector components as an initialization sentinel. Wind comes from `1400c9b90`, with ambient delta scaling and an unscaled point term. `14022b0c0`, `14022ab00` and `14022ae90` implement quaternion inversion, product and vector rotation. The velocity store precedes per-axis constraints. Pool unlock and dynamic-data commit precede the base Part call at `14004fc27`.
* The optional flexible mesh feature defaults off. With it enabled, the character solver now follows this one-step arithmetic. The previous script accumulated up to four 60 Hz steps and interpolated output. The world prop solver remains separate. Existing registration, group selection, distance and surface budgets still apply. The first activation can create only eight private meshes in one tick. Native admission beyond the selected rigs and exact CPU/GPU draw equivalence remain unproven.

### Fresh rewrite comparisons with the previous solver

Each pose has six trials of 240 samples per build. The ten-body no-wind diagnostic registered 779 vertices, selected ten groups and recorded **zero** uploads. Its 136-draw results cover selection without mesh deformation. One old-build process exited with 0xC0000005 and left an empty log before the last walking render run. The identical retry succeeded. No measurements from the failed launch were used.

| 10 bodies, rendered, ms | Original mean / p95 / p99 | C702005F mean / p95 / p99 |
|---|---:|---:|
| Idle CPU | 0.331430 / 0.399 / 0.470 | 0.312824 / 0.383 / 0.597 |
| Idle wall | 0.695399 / 0.818 / 1.038 | 0.697865 / 0.902 / 1.464 |
| Walking CPU | 0.347647 / 0.410 / 0.453 | 0.319781 / 0.383 / 0.461 |
| Walking wall | 0.719450 / 0.824 / 1.011 | 0.686115 / 0.806 / 1.076 |

The 12-body wind replay uses actual scene wind at power 1, fixed synthetic deltas, 12 body and foot controllers, 1,014 scene nodes, 779 constrained vertices, ten active flexible surfaces and 180 draws. Scene wind ticks precede the timed region. The wind samples, solving, mapping and vertex submissions are inside it. Power 1 and the idle and walk clips are explicit replay choices. The recording does not expose those settings. No held equipment, active skins or extra runs are implied by this fixture. The earlier equipped fixture covers those separate costs.

| 12 bodies with wind, rendered, ms | Original mean / p95 / p99 | C702005F mean / p95 / p99 |
|---|---:|---:|
| Idle CPU | 0.612433 / 0.723 / 0.840 | 0.575525 / 0.677 / 0.799 |
| Idle wall | 1.049917 / 1.260 / 1.582 | 1.003839 / 1.173 / 1.391 |
| Walking CPU | 0.631574 / 0.751 / 0.831 | 0.583482 / 0.686 / 0.737 |
| Walking wall | 1.083821 / 1.294 / 1.482 | 1.014236 / 1.167 / 1.358 |

All six paired means fell in both poses. The largest wall samples increased from 2.209 to 7.684 ms idle and from 2.904 to 6.282 ms walking. Frame intervals include waits and renderer work. These tests cannot separate GPU time from waiting.

### Character C++ solver

The C++ implementation keeps one velocity array and one set of constrained positions per active mesh group. Synthetic checks use an independent Python float32 implementation from the installed code and hand-checked cases, not captured game coordinates. Five cases run twice covered 32 visits. Position and velocity maximum error were zero, and eleven malformed configurations were rejected. The 12-character checks compared all 240 ticks with both builds. The body trajectory hashes are `a85563af79c5d8f5…` idle and `0dc152782766b2af…` walking, including all 2,880 body applications each. The flexible output deliberately differs from the old fixed-step code. Both C++ versions returned the same constrained position and velocity hashes, `701fea934e854b58…` and `c9e572477844b3f8…`. The replay checked every UV vertex mapping and displacement cap, plus the commitment count each tick. Two surfaces are deferred on the very first step by the existing eight-surface creation budget.

The first C++ build `3aff5c87` used the regular script wind query and separate vertex projection. Trials `cppidle1/2` and `cppmoving1/2` used six 240-frame samples per build and pose, with 180 draws each frame. All three noncandidate combinations agreed on admission, active surfaces and uploads by trial. The C++ path made 2,400 headless and 3,000 rendered uploads per measured trial including the five settling steps per rendered block. The original interpolated implementation missed one upload in the last walking trial. The profiler is disabled for the comparisons.

| 12 bodies with wind, ms | Original mean / p95 / p99 | First C++ mean / p95 / p99 |
|---|---:|---:|
| Idle headless CPU | 0.606310 / 0.821 / 1.146 | 0.451198 / 0.705 / 1.018 |
| Idle rendered CPU | 0.628556 / 0.783 / 1.092 | 0.451648 / 0.543 / 0.641 |
| Idle wall | 1.115936 / 1.471 / 2.345 | 0.886657 / 1.085 / 1.265 |
| Walking headless CPU | 0.635422 / 0.912 / 1.149 | 0.444746 / 0.594 / 0.734 |
| Walking rendered CPU | 0.740149 / 1.127 / 1.282 | 0.468769 / 0.542 / 0.593 |
| Walking wall | 1.337824 / 2.120 / 2.455 | 0.913882 / 1.073 / 1.272 |

The first three original walking trials were unusually slow (0.811–0.880 ms rendered CPU). The last three were 0.622–0.635 ms, while all six candidate trials were 0.463–0.475 ms. Retain all samples and repeat before attributing the full pooled change. Instrumented separately, the idle flexible manager alone dropped from 0.2401 to 0.1074 ms on the same kernel with the script switched. It includes Godot submission and admission work outside the native Part function.

The next build, `560652b7`, combines one scene wind lookup, integration and projection for a single private surface. General callbacks and multiple surfaces retain the reference path. Six direct-surface comparisons and ten invalid input checks pass. An invalid or retired nonzero scene token cannot silently advance the solver. A zero token selects a windless step.

### Repeated trials with direct surface uploads

The repeated wind runs used the same 12 hierarchies, 779 vertices, 180 draws and 1,440 observations per pose, build and mode. Wind power remained 1. The independent report passed its checks for all 16 timing logs. The original build is still `f5c72f5b`, with `560652b7` for the new runs. The active game was left alone.

| 12 bodies with wind, ms | Original mean / p95 / p99 | Direct C++ mean / p95 / p99 | Mean change |
|---|---:|---:|---:|
| Idle headless CPU | 0.597967 / 0.820 / 0.996 | 0.396929 / 0.579 / 0.797 | −33.62% |
| Idle rendered CPU | 0.608294 / 0.727 / 0.819 | 0.406370 / 0.482 / 0.593 | −33.20% |
| Idle wall | 1.054061 / 1.287 / 1.528 | 0.815895 / 0.969 / 1.152 | −22.60% |
| Walking headless CPU | 0.642615 / 0.921 / 1.326 | 0.415404 / 0.603 / 0.792 | −35.36% |
| Walking rendered CPU | 0.622651 / 0.737 / 0.815 | 0.414699 / 0.471 / 0.514 | −33.40% |
| Walking wall | 1.063878 / 1.252 / 1.489 | 0.828714 / 0.955 / 1.083 | −22.10% |

Walking trial CPU means ranged from 0.616 to 0.636 ms before and 0.411 to 0.417 ms after. The maximum rendered wall interval fell from 6.728 to 2.893 ms idle and 7.063 to 5.887 ms walking. Separate profile runs put the inclusive flexible manager at 0.23966 → 0.06505 ms idle and 0.26273 → 0.07478 ms walking on the same DLL. The saved native flexible subrange is smaller and does not include all of the same work. Comparing the total rendered CPU means to the saved native animated subset gives 92.8% and 94.7% respectively, subject to the workload and scope gaps below.

Use `run_rig_comparison.ps1` with the prepared frozen script projection, independent before and after projects, paths to the installation and pinned engine, and a fresh tag. For the 12-character run specify `-Pose moving -Hierarchies <skeleton_hierarchies.json> -Models <cohort-goblins> -Wind`. Use `-Timed -Details` to collect timed trials separately. The runner records paths, engine and extension hashes next to the raw logs, and refuses to overwrite an existing trial. Recheck with `python rig_trial_report.py --trace --signature-ids=2,4,7,8,9,11,12,13,14,16,10,17 --flexible --wind --native-flex directmoving1 directmoving2`. Substitute `directidle1 directidle2` for the other pose. The test assets remain local.

### Tested extension and private engine experiment

The workspace uses the existing Core E Atlas engine `ea745212…` with extension `4a195223…`. The directly tested DLL and build manifest are installed under `.cache/native-kernel`. The previous pair and original selector are retained in `.cache/rig-parity-dec16/initial`. The new [selection proof](../accepted-core-e-character-animation.json) references the predecessor and contains the four changed C++ hashes. All 69 inputs matched in the isolated build before installation. Run `tools/ensure-particle-kernel.ps1 -CheckOnly` from the project and `node tools/native_parity/check_rig_runtime.cjs` to verify the launcher selection. The verified loader checks exact binary hashes. A fresh link can have a different hash even for the same sources. The project does not distribute the local build cache.

A separate [engine experiment](build_rig_body_engine.py) combined eligible position, quaternion and unit-scale writes into one subtree invalidation. It retained Euler reconstruction, and declined changes with local notifications, interpolation, non-unit scale or potentially observable intermediate state. The private engine was `52e6d72a…`. The installed engine does not expose this optional method. The 240-case setter probe applied the combined method 144 times and checked scalar fallback and synchronous owner closure. On the equipped fixture, the private engine accepted 206,400 combined calls with unchanged poses, cues, 313,920 baked vertices and all 12 images.

The following 12-character pairs used synthetic deltas, wind off and the default engine thread choice. Each row reports a separate before/after run (1,440 samples per arm). The candidate extension was the same for both engines. These are not isolated estimates of the extra benefit of the engine method.

| Pose / candidate engine | Rendered CPU mean before → after, ms | Wall mean before → after, ms | Wall p99 before → after, ms |
|---|---:|---:|---:|
| Idle, Atlas | 0.358983 → 0.333435 | 0.771519 → 0.733110 | 1.095 → 1.053 |
| Walking, Atlas | 0.384960 → 0.349684 | 0.796996 → 0.760733 | 1.126 → 1.255 |
| Idle, private | 0.357372 → 0.334093 | 0.762158 → 0.772720 | 1.048 → 1.740 |
| Walking, private | 0.386938 → 0.340179 | 0.812032 → 0.757381 | 1.463 → 1.124 |

### Recorded cadence and separate render thread

`-Cadence <selected-12/rig_frames.csv>` uses the preceding native frame duration for the next animation step. These swap intervals are a proxy. The actual scene snapshot deltas and clips were not captured. Two consecutive halves consume all 1,766 settled rows, 883 per run. Each starts with 55 advances then runs three trials of 12 blocks of 23 advances, retaining the last 20 of each block. Exactly the same 1,440 native frame IDs were selected in each mode. The report rejects duplicates, a different frame list or SHA-256, incorrect admissions and missing per-trial uploads. The two CPU timing columns correspond to different applications. Native measured inclusive Gob visits. The rewrite timed rig callback work and the flexible manager, excluding the scene wind tick. These are close operational boundaries, with different internal work. Core E Atlas has no active stock shadow bounds callback in these runs. The native client refreshes its sphere every fifth admitted visit.

| Saved native CPU union for 1,440 matched IDs, ms | Mean | p95 | p99 |
|---|---:|---:|---:|
| 12 animated Gobs | 0.439892 | 0.498898 | 0.605580 |
| Their Part work | 0.335208 | 0.382717 | 0.464945 |
| Their flexible Parts | 0.028841 | 0.037002 | 0.050611 |

The experimental engine had mixed results with wind and recorded cadence. In `cadidle1/2` rendered rig CPU fell 0.545349 → 0.386403 ms and wall p99 fell 1.341 → 1.064 ms. In `cadmoving1/2` rig CPU fell 0.562880 → 0.442871 ms, while CPU p99 grew 0.734 → 1.022 ms and wall p99 grew 1.391 → 2.330 ms. These tail regressions are why the private engine remains experimental.

**Fresh Atlas results** below use `-RenderThread separate`, the ordinary thread selection. Trials `prodcadidle1/2` and `prodcadmoving1/2` had synthetic area wind enabled for both builds, 180 draws, ten selected surfaces and 2,760 updates per trial on the candidate. All six paired means improved per metric and pose.

| 12 bodies, power 1 wind, ms | Original mean / p95 / p99 | Installed build mean / p95 / p99 | Mean change |
|---|---:|---:|---:|
| Idle headless CPU | 0.519459 / 0.717 / 0.899 | 0.364519 / 0.543 / 0.703 | −29.83% |
| Idle rendered CPU | 0.562508 / 0.669 / 0.893 | 0.393646 / 0.458 / 0.610 | −30.02% |
| Idle wall | 0.674878 / 0.795 / 1.068 | 0.505104 / 0.603 / 0.870 | −25.16% |
| Walking headless CPU | 0.546683 / 0.759 / 0.924 | 0.381516 / 0.575 / 0.771 | −30.21% |
| Walking rendered CPU | 0.583349 / 0.692 / 0.890 | 0.405777 / 0.479 / 0.640 | −30.44% |
| Walking wall | 0.697490 / 0.823 / 1.073 | 0.525981 / 0.675 / 0.899 | −24.59% |

Rendered CPU means came to 89.5% and 92.2% of the selected saved native union. Walking CPU p99 still exceeds the native p99 by 5.7%. The separately instrumented flexible manager fell from 0.18335 to 0.06079 ms idle and from 0.18504 to 0.06238 ms walking. Its boundary covers scene admission and Godot publication. The old DLL also had a second startup exit 0xC0000005 before any log output in the abandoned `livecadmoving` series. Windows recorded both startup faults with unknown module. The complete fresh `prodcad` series replaced the abandoned attempt. The causes of the startup exits remain unknown.

Use the same 12-signature report options as above with `--cadence` and positional tags in order, e.g. `prodcadmoving1 prodcadmoving2`. To repeat locally after installation, set `-Before` to the retained `.cache/rig-parity-dec16/frozen` project and `-After` to the main project. Each includes the validated frozen scripts and uses its own DLL. A new trial requires a fresh tag.

### Installed-build checks and default wind setting

Tests against the installed bundle, with the same separate render thread and the default flexible mesh option **off**, isolate the improvements that do not rely on wind. The 12-character runs retain the 1,440 trace-window schedule and 180 draws. The equipped stress fixture has 15 actors, 20 skins, 36 attachments and 269 draws with synthetic steps. It has no matched native draw or skinning measurement.

| Installed tests, ms | Original mean / p95 / p99 | Current mean / p95 / p99 | Mean change |
|---|---:|---:|---:|
| Idle headless CPU | 0.317334 / 0.464 / 0.591 | 0.288049 / 0.433 / 0.570 | −9.23% |
| Idle rendered CPU | 0.338888 / 0.408 / 0.527 | 0.315006 / 0.384 / 0.507 | −7.05% |
| Idle wall | 0.460176 / 0.596 / 0.816 | 0.440697 / 0.629 / 0.871 | −4.23% |
| Walking headless CPU | 0.329960 / 0.470 / 0.642 | 0.295703 / 0.444 / 0.649 | −10.38% |
| Walking rendered CPU | 0.359637 / 0.428 / 0.633 | 0.319784 / 0.381 / 0.540 | −11.08% |
| Walking wall | 0.477764 / 0.613 / 0.868 | 0.441247 / 0.603 / 0.895 | −7.64% |
| Equipped headless CPU | 1.115279 / 1.386 / 1.671 | 0.964234 / 1.258 / 1.421 | −13.54% |
| Equipped rendered CPU | 1.063854 / 1.233 / 1.628 | 0.911992 / 1.099 / 1.431 | −14.27% |
| Equipped wall | 1.354389 / 1.575 / 2.032 | 1.181234 / 1.419 / 1.766 | −12.78% |

All six paired rendered rig CPU means improved in each fixture. Idle and walking wall p99 regressed by 0.055 ms and 0.027 ms respectively. The equipped maximum wall interval increased from 5.166 to 8.770 ms. For reproduction, use the same script with `-Cadence` and omit `-Wind` for `launchidle1/2` and `launchmoving1/2`. For `launchequipped1/2` select `-Pose equipped` without cadence, trace assets or wind.

All nine performance runtime tests, twenty client flags tests and `check_rig_runtime.cjs` passed. A separate legacy production-selection suite had the same three failures before and after the change. It expects older launch defaults and a legacy replay branch and requires a missing historical capsule source. Its matrix-staging fixture was excluded because its preference seeds are absent. These tests did not start a game.

### Skin publication and callbacks

Ghidra on the same installed executable confirmed the following path. `1400e0455` tests a nonempty vertex set. `1400e04af–4bb` clears the lengths of the position, rotation and index scratch arrays before climbing the parent chain. `1400e061d` calls GatherBones. It accumulates rigid positions and orientations through matching authored child links (`1400df130`, recursive call `1400df162`). `1400e0636` calls ExecuteSkinGPU. Inverse bind data at +300 and +2F0 modifies the working arrays. The 64-slot walk at +320 calls RenderInterface::SetBoneMatrix at `1400dee43`. The wrapper `1400bf000` leads to `1400b6950`. Valid slots increment generation, transpose and store 64 bytes per matrix. GLRender::SetUniforms (`1400b8380`) can avoid a later matching upload. There is no persistent pose reuse demonstrated before this handoff.

**Saved native scope limit**. Run `nwn_tracy_rig_buckets.py` against the decoded event cache. The 1,440 matched frame IDs contain 2,880 dynamic draw buckets with union mean/p95/p99 of 0.829663/0.960516/1.173832 ms. They contain mixed draws. The trace has no individual zones for RenderSkinned, GatherBones or ExecuteSkinGPU. Neither those buckets nor their parent can serve as a direct skin CPU measurement. The rewrite publishes the skin in the rig callback. Adding its duration to the measured callback would count that work twice.

**Rewrite**. The v2 publisher now captures every validated local Transform3D and parent before the first skeleton write. A live skin row requests its part, palette bones and ancestors. Resolve the chains iteratively in parent order from that snapshot. A new publication always reacquires all inputs. This differs from native full gathering on each draw but produces the same required rigid matrices without arithmetic on unused branches. Keep every slot setter and synchronous force call. A late failure resolves all remaining entries for the detached script continuation. A callback can change the next skin or overwrite the node itself without changing the snapshot. No weak node address is dereferenced after the first callback. Both scratch allocations must succeed before publishing.

**Independent checks**. Both executables produced the same 241-pose digest, baked-vertex digest and 12-image digest (`89cff10757580b235e98333de6105eba8608119514f78b5fe17e8304ca9d1d65`) at 1280×720. Across 240 updates, both sampled 369,600 locals. The new publisher composed 73,920 rigid transforms instead of 369,600, keeping 52,800 slot writes and 4,800 forces on the compact layout. The full layout still issued 307,200 writes. The callback remap fixture passed 82 assertions and the publisher, continuation and lifetime checks passed 202 across both layouts. They cover edits before launch, reentrant mutation, previously unused nodes, replaced skeletons, invalidation, original-matrix recovery and external scale edits.

### Repeated equipped runs, separate render thread

The private prototype (`gatherskin1/2`, engine `b797cf4e…`) reduced rendered rig CPU by 8.94%. It was superseded after adding checked scratch allocation. Only the following final-engine runs use `94ed0edba9c6754b7a405d894590924497514eb7e274fadc1c685a34316b115a`. Build with the pinned embedded Python and `-B tools/native_parity/build_rig_skin_engine.py`. It recompiles the publisher and its allocation site from a private copy, then relinks with the unmodified Atlas archives. The body setter prototype remains excluded.

Each row below is a fresh before/after measurement, in ms. Each comparison includes two separate ABBA collections, each with 6 trials of 240 frames per arm. The pool covers 2,880 samples per mode and arm, 15 actors, 20 skins, 269 draws and 12 held items. Mean/p95/p99/max are computed over raw frames. The standalone scene includes rendering in wall time. The CPU row with rendering enabled measures just the rig updates. Rendered timings do not separate GPU time from queue waits.

| Scope | Original | Final | Change in mean |
|---|---:|---:|---:|
| Cumulative, headless rig CPU | 1.156119 / 1.521 / 2.060 / 3.054 | 0.931001 / 1.290 / 1.857 / 2.877 | −19.47% |
| Cumulative, rendered rig CPU | 1.073843 / 1.252 / 1.653 / 2.001 | 0.856807 / 1.050 / 1.417 / 1.819 | −20.21% |
| Cumulative, frame wall | 1.382831 / 1.627 / 2.060 / 7.275 | 1.140640 / 1.406 / 1.833 / 7.442 | −17.51% |
| Engine only, headless rig CPU | 1.002859 / 1.383 / 1.948 / 2.738 | 0.945375 / 1.452 / 2.137 / 3.111 | −5.73% |
| Engine only, rendered rig CPU | 0.913172 / 1.055 / 1.409 / 1.759 | 0.834914 / 0.968 / 1.236 / 1.764 | −8.57% |
| Engine only, frame wall | 1.186758 / 1.371 / 1.755 / 10.537 | 1.120538 / 1.293 / 1.684 / 8.770 | −5.58% |

All 12 cumulative trials improved on mean rig CPU and frame wall. All 12 rendered engine-only trials improved on mean rig CPU, 11 of 12 on wall. The first engine-only headless p99 rose 1.609 → 2.203 and the repeat fell 2.276 → 2.118. Pooled headless engine-only tails are still higher. The single longest cumulative rendered frame increased from 7.275 to 7.442. Treat that hitch and the headless tail as unresolved. Separate instrumented final runs reported actor skin at 0.17477 and 0.17578 ms. The earlier installed kernel on unmodified Atlas reported 0.24223 ms. These instrumented samples are diagnostics outside the timing pool.

Recompute the cumulative comparison with `python rig_trial_report.py rigcumulative1 rigcumulative2 rigfullrepeat1 rigfullrepeat2`. The original uses the frozen DLL and original scripts with the old engine. The final side uses the current DLL and scripts with the new engine. For engine isolation run `python rig_trial_report.py --engine-only rigengine1 rigengine2 rigretest1 rigretest2`. This verifies matched project, DLL, engine identities and options, then compares the current script side on both engines. Do not add these gains together.

### Playback after a stop and clothing dispatch

`Gob::Animate` at `14004dbd0` retains the terminal pose for the tick that marks done. A subsequent admitted tick removes that run and emits Done. A flags-9 overlay can be the only live run (`140052580`). A stopped actor accepted a new overlay in the rewrite but failed to wake its rig, so its clock and cues never advanced. `request_moving_melee` now wakes the owner only on successful admission and honors explicit suspension. Retirement rechecks manual poses, skins, attachments and other active models and retains the periodic bounds callback. The scheduler no longer keeps an otherwise idle owner running after a natural completion. The new fixture reproduced ten failures before the fix. All 36 assertions in `rig_body_wake.gd` and all 3,406 steady-loop checks then passed.

The Parts load entry at `14099e778` adjusts the receiver and reaches `14099e790`. Recovered fall-through beyond the mislabelled deallocator at `14099e942` shows part 18 branching at `14099e982–986`, creating the robe at `14099eac0`, storing it at receiver −10h and attaching it to the body root at `14099eb00`. Playback at `14099f8d0` sends the robe and cloak before delegating via `14099dfc0`, `14099cc20`, `14099a300` and `140966b40`. Requests 1Dh, 1Eh, 22h, 26h–29h, 46h and 47h bypass both garments. The named calls at `14099fab5` and `14099fb2b` retry `default` at `14099fadf` and `14099fb64` only after rejection. Their fallback uses the signed rate with zero corrected to one. The named rate includes a lerped factor at +240h. Non-unit factors, base clock transfer through vtable +38h, and special body dispatch for these excluded IDs are not established by this fixture.

The rewrite retained the previous garment run when an authored default existed. The corrected ordinary creature path selects the robe, then the cloak, including deferred clips. Current-playback recognition checks the chosen clip. It preserves an existing run if both choices are missing. The 113 checks in `rig_parts_dispatch.gd` exercised rate direction, zero rate, missing or deferred fallback, excluded IDs, repeated requests and unaffected followers. The 50 checks in `native_rig_base_transition_test.gd` passed.

**Installed runtime**. The new verified pair uses `.tools/native-core/Godot_native_core_e_atlas_rig_win64.exe` and the same animation DLL. The previous Atlas file remains untouched. The descriptor `tools/accepted-core-e-character-rig.json` records both sources of the relink, kernel inputs, engine hash, evidence and predecessor. `node tools/native_parity/check_rig_runtime.cjs` revalidated it. `node tools/native_parity/rig_engine_probe.cjs --graphics` started only a temporary empty project. The actual seven required engine classes, publisher ABI 2, 16 flags and separate Vulkan render thread were confirmed. No connection, user profile or live game was used. The normal runtime and feature flag suites again passed 9 and 20 tests. The same three legacy production-selection failures remain. The portable preview now copies the selected executable under its verified name. A portable package has not been built.

### Twelve bodies with native head and robe dependencies

The model loader and settled call trees support a stricter comparison than a root-only replay. `nwn_tracy_rig_equipment.py` matches the body names to the model load groups. `nwn_tracy_rig_attached.py` checks independent runtime evidence in every settled frame. Eight head and seven robe Gobs each invoke the matching body as a dependency. Five nested body calls traverse the whole body and ten revisit a completed generation. The generation claim at `14004e11d–12f` precedes behavior dispatch. The dependency walk at `140054bb9` uses the same delta and the caller rechecks ownership before `140054db4` reads the anchor world transform. A head that contains skinned geometry takes a distinct attachment route at `14099b3dc–413`. Only an enabled synchronization flag causes the later collector call to `1400d4d80`, copying local P/Q and visiting matching child indices. This draw work is separate from animation. A registered head does not prove a look-at request.

**Saved native data**. For the 1,766 settled frames, the union across 27 body and attachment Gobs is 0.538255 / 0.617649 / 0.730865 ms (mean / p95 / p99). The 1,440 comparison windows are 0.540545 / 0.614156 / 0.746996 ms. Contained Parts are 0.403668 / 0.456815 / 0.562944 and contained dangly visits 0.054265 / 0.068642 / 0.087869 ms. They overlap the parent and each other. No other accessory, shell or held-item ownership is assumed.

**Replay validation**. Both builds match all 882 body and 122 additional physical Part names and parent paths. Each has 12 foot controllers, 19 body animation owners, 14 skins, 1,151 scene nodes and 206 draws. The locally recorded catalog, installed base resources and exact installed server overrides are described in the private `cohort-outfit-resources.json` receipt. Both idle and walking pose hashes match between script versions. On both engines the wind-off image hashes and 144,972 baked vertex positions per pose matched with maximum error zero. This verifies rewrite continuity. It does not compare native pixels or recover a live animation mix.

**Flexible mesh scope**. All 17 native authored dangling Parts are present. The head in signature 16 has 684 zero weights. The positive-weight branch at `14004f7b0` skips every vertex of that mesh. Native still services the buffer and Part callback (mean 0.002228 ms inclusive on the selected frames). The rewrite omits the static group. The fixture now checks the exact Part, all its weights and the other 16 groups, comprising 2,541 vertices with 529 eligible to move. Dynamic groups committed 3,816 updates after 16 private surface creations across 240 synthetic steps in both poses. The earlier accumulator interpolated at 60 Hz, so the full wind-on motion digest intentionally differs. The CPU solver and buffer checks above supply the independent arithmetic oracle.

### Fresh attached replay results

Mean / p95 / p99 / maximum milliseconds for each independent 1,440-frame arm. Each comparison runs the recorded two cadence halves, three trials per half. Draw count stayed at 206. Each row uses the original engine, DLL and scripts against the selected rig engine, updated DLL and current scripts. Default wind-off and explicit wind-on tests are separate. All six paired trial means improved in each row.

| Setting and scope | Original | Current | Mean change |
|---|---:|---:|---:|
| Idle, default, headless rig CPU | 0.577600 / 0.839 / 1.061 / 1.353 | 0.440835 / 0.637 / 0.809 / 0.971 | −23.68% |
| Idle, default, rendered rig CPU | 0.587178 / 0.697 / 0.893 / 1.133 | 0.462386 / 0.539 / 0.766 / 0.865 | −21.25% |
| Idle, default, frame wall | 0.828941 / 0.969 / 1.287 / 3.000 | 0.665822 / 0.781 / 1.098 / 4.163 | −19.68% |
| Walk, default, headless rig CPU | 0.586632 / 0.809 / 1.025 / 1.516 | 0.463335 / 0.686 / 0.921 / 3.050 | −21.02% |
| Walk, default, rendered rig CPU | 0.608804 / 0.701 / 0.995 / 1.199 | 0.479262 / 0.578 / 0.814 / 1.006 | −21.28% |
| Walk, default, frame wall | 0.830608 / 0.953 / 1.291 / 3.343 | 0.684349 / 0.830 / 1.096 / 1.318 | −17.61% |
| Idle, wind, headless rig CPU | 0.993054 / 1.296 / 1.588 / 2.175 | 0.559976 / 0.757 / 0.981 / 1.446 | −43.61% |
| Idle, wind, rendered rig CPU | 1.042017 / 1.288 / 1.529 / 1.863 | 0.616697 / 0.784 / 1.103 / 1.486 | −40.82% |
| Idle, wind, frame wall | 1.274757 / 1.560 / 1.841 / 2.279 | 0.821670 / 1.077 / 1.480 / 2.963 | −35.54% |
| Walk, wind, headless rig CPU | 1.013290 / 1.341 / 1.529 / 2.020 | 0.576485 / 0.777 / 0.991 / 2.773 | −43.11% |
| Walk, wind, rendered rig CPU | 1.071738 / 1.290 / 1.702 / 2.128 | 0.611403 / 0.717 / 0.969 / 1.092 | −42.95% |
| Walk, wind, frame wall | 1.300324 / 1.545 / 2.034 / 4.138 | 0.817214 / 0.954 / 1.248 / 1.460 | −37.15% |

Idle frame maxima and walking headless maxima increased in both settings. The 95th and 99th percentiles improved in all rows. The aggregate timings include Godot skin publication. The native animation zones exclude the draw-time skin operation. The next diagnostic separates these boundaries.

Use `run_rig_comparison.ps1` with `-Before godot-client/.cache/rig-parity-dec16/frozen -After godot-client`, unmodified Atlas as `-Engine`, new Atlas rig as `-CandidateEngine`, `-Pose idle` or `-Pose moving`, `-Timed -RenderThread separate`, the portable skeleton hierarchy, `-AttachedHierarchies` pointing to `agent-native/attached-12/attachment_hierarchies.json`, `-Cadence` pointing to the original selected-12 CSV and `-Models` pointing to `cohort-outfit`. Add `-Wind` to exercise the flexible mesh path. Recompute with `python rig_trial_report.py --trace --cadence --attached --signature-ids=2,4,7,8,9,11,12,13,14,16,10,17 normalidle1 normalidle2` or the `normalmoving` tags. For the `dressedidle` and `dressedmoving` tags add `--flexible --wind --native-flex`. The checker rejects mismatched cadence, pose, attachment count, draws, stationary vertex count, missed updates or different native frame intervals.

### Separate publication clock

Use `-SplitSkin` on the replay and `--split-skin` on the reporting command for the `splitidle` and `splitmoving` runs, both with wind enabled. Only this diagnostic places a clock around each native publisher's synchronous call. It validates seven successful calls per frame before sample admission. Subtract those observed microseconds from that same frame’s elapsed CPU before deriving percentiles. All mesh and skeleton work still runs. Observer dispatch and timing overhead remain on the animation side. Keep these runs separate from the ordinary timings.

| Source or workload | Mean ms | p95 ms | p99 ms | Max ms |
|---|---:|---:|---:|---:|
| Saved native 27-Gob interval union | 0.540545 | 0.614156 | 0.746996 | see attached CSV |
| Idle rendered CPU excluding publisher, original | 0.896532 | 1.132 | 1.344 | 1.760 |
| Idle rendered CPU excluding publisher, current | 0.521563 | 0.601 | 0.816 | 1.174 |
| Walk rendered CPU excluding publisher, original | 0.930483 | 1.164 | 1.559 | 2.155 |
| Walk rendered CPU excluding publisher, current | 0.550178 | 0.653 | 0.891 | 1.121 |
| Idle publisher, original | 0.157904 | 0.179 | 0.243 | 0.368 |
| Idle publisher, current | 0.074124 | 0.083 | 0.119 | 0.301 |
| Walk publisher, original | 0.158203 | 0.182 | 0.238 | 0.410 |
| Walk publisher, current | 0.074533 | 0.084 | 0.126 | 0.196 |

The two new animation means are 3.51% below and 1.78% above the native mean. The recorded p99 is lower than both replay p99s, especially walking (+19.28%). This is a direct comparison by physical layout, dependencies and frame cadence, subject to unknown clip selection and scene inputs. It cannot certify equivalent behavior in an arbitrary live area. Skin timing cannot be equated to draw-bucket time.

The 277-check sealed skin test passed on the selected engine. Two assertions in the old NWN-65 scheduling fixture failed on both the frozen pre-work scripts and current scripts against a still earlier baseline. They compare direction changes against a restart with a new serial. Ghidra `140052580` reuses the running clip when the replacement flag is absent. The independent `rig_reverse_check.gd` verifies retained phase, serial, cue order, attachment transforms and hidden/resumed playback on both the generic and stock paths. All 312 assertions passed.

### Head tracking and live animation ownership

The native AI call at `1407fc68a` reaches `14080fa60` before scene animation. It requires alive and can-use-legs bits in the replicated AI state and a permitted base animation. `140783a7a–140783baa` updates the action and clears its target when the action differs from 2. The four sources are the current actee, controlled cursor object, conversation or nearby speaker, and nearest eligible roster player for nonplayers. Evidence includes `1406f2830`, `140796504–1407966f4`, `14077eb6f`, `140767119`, `1407a98a2`, `1407a9b8c`, `1407842f2` and `1407b79fe`. The first passing horizontal bearing commits the slot. The later range and Gob checks can leave the existing run unchanged. The selector retains only roster IDs and DM status and refreshes positions lazily for one pass. An expired or replaced speaker loses eligibility. Received area order approximates native area order on tied speech distances.

`140803f20` reads HEADTRACK, HEAD_NAME, HEAD_ARC_H and HEAD_ARC_V. Defaults are head_g and 60°/30°. `14086e2cb` and `14087168c` select the door and placeable resource name prefixes. `140050000` requires both Parts and inserts a private flag-8 run at index zero. The two quaternion keys from `140050230` use times 0 and 0.25 seconds. `140050650` reads the pre-advance local orientation and both world poses, limits absolute arcs to 89°, and resets the active run before each admitted advance. The rewritten run reuses its allocation on repeat selection with identical physical Parts at index zero. The generic traversal still handles wrap, blend, competing overlays and inline cues. End and target loss latch matching exit keys once and preserve the ordinary transition. `140052570` and `14004dbd0` remove by identity on the following visit without a named Done event.

The two new pose operations build the current key pair before base advancement and publish only the rotation and scale of its target Part at the run's turn. They preserve live manual ownership. A changing key pool never enters the immutable clip cache. 4,096 seeded orientation cases gave 4,091 exact pairs and maximum quaternion error 0.000000067 against the scripted solver. Sixty-four independently changing pools reproduced the generic controller's stored bytes exactly. Bridge, target selection, actor lifetime, manual poses, missing Parts, operation errors, close/reentry and scheduling checks passed. On the installed 12-body trees, 960 active samples and 480 release samples per pose preserved the base clocks, including 287 walking cues. The 240-step walking comparison between the first scripted tracking implementation and the optimized one preserved 522 cues. Idle and walking each matched all local and skin transforms, 144,972 baked vertex samples and 12 images exactly.

### Fresh tracking sensitivity measurements

These results compare two implementations of the added tracking behavior. They do not measure the gain over a build with the behavior missing. Both arms keep 12 active targets, use the same engine, 206 draws, 1,440 matched cadence samples per pose and arm, and default wind off. Each cell is mean / p95 / p99 / maximum in milliseconds. Six of six trials improved on the mean for every measured row.

| Workload | Initial tracking | Optimized tracking | Mean difference |
|---|---:|---:|---:|
| Idle animation excluding measured skin publisher | 0.658656 / 0.766 / 0.998 / 1.283 | 0.500831 / 0.582 / 0.772 / 1.111 | −23.96% |
| Walking animation excluding measured skin publisher | 0.704844 / 0.838 / 1.143 / 1.560 | 0.531998 / 0.640 / 0.908 / 1.118 | −24.52% |
| Idle rig CPU | 0.733368 / 0.849 / 1.087 / 1.366 | 0.575100 / 0.664 / 0.873 / 1.220 | −21.58% |
| Walking rig CPU | 0.780685 / 0.918 / 1.276 / 1.668 | 0.606586 / 0.726 / 1.012 / 1.208 | −22.30% |
| Idle frame wall | 0.935053 / 1.077 / 1.384 / 4.826 | 0.768383 / 0.891 / 1.094 / 1.487 | −17.82% |
| Walking frame wall | 0.976088 / 1.157 / 1.591 / 3.425 | 0.801076 / 0.958 / 1.311 / 5.123 | −17.93% |

Run `rig_look_compare.gd` with the same attached cohort, `--timed --samples --split-skin --wall` and each cadence half. The cached `look-original` snapshot uses the 16-script projection in `look/.cache/rig-parity-dec16/look-before`. Raw logs are `verify-rig_look_compare-lookpair-{idle,moving}-dynamic{0,1}.log`. `rig_look_scene.gd` injects replicated local targets separately. Target selection with changing requests took about 0.085 ms for all 12 in that short diagnostic. The paired clock begins with the animation pass after selection. No controlled count of native tracking runs is available. The longer walking maximum remains an outlier to investigate.

The verified launcher now pairs Core E `94ed0edb…` with extension `ad1f21ea…`. The previous extension, source, manifest and selector were preserved at `.cache/rig-parity-dec16/look-previous`. The new 69-input manifest was checked against the workspace. Isolated test setup initially mislocated a staged actor variable, the asset archive and the reference projection. Two exits occurred after a script compilation failure and an unopened ZIP respectively. Corrected reruns passed, including the 277-check sealed test and 29,698 storage checks. The earlier render, CPU and GPU comparisons above omit the periodic minimum-sphere callback in the offline fixture. Native does include that callback. Recheck timing with periodic bounds before closing #528.

## Periodic character bounds and actual enrollment

**Installed NWN:EE evidence.** The Gob constructor clears the visit counter at +0x188 (0x140087018, constructor entry 0x140086fc9). NewCAurObject seeds the original model at 0x14009378f before Append at 0x14008c1a2. Reset 0x140053110 and LOD selection 0x140094d85 retain the counter and current sphere. In 0x14004dbd0 the safe owner is checked around the root traversal (0x14004e898, 0x14004e8b2). At 0x14004e8b8–0x14004e8ee a successful visit advances this counter even without an active run. Every fifth visit calls 0x14008ee60. The immediate path 0x14008ee10 does not advance the counter.

0x14008ef40 walks children in authored order. It merges each incoming child with the accumulated sphere, then 0x14008f250 merges the mesh in the opposite direction. The direction matters on containment ties. 0x14022ae90 does not renormalize a quaternion before rotating the sphere. Only translation applies at the root. The Gob applies its own scale (+0x1c0 × +0x49c). The Part traversal does not scale each mesh independently. The inspected Part dispatch tables, including PartSkin and PartDangly, read the authored sphere in the header at +0xd8/+0xdc, without a per-frame scan of deformed vertices. The local exports are under `.cache/rig-parity-dec16/agent-native/bounds` and `ghidra`.

**Rewrite.** [The packed solver](../../native/rig_bounds.hpp) binds child indices and mesh data once, then resolves weak Node3D IDs and reads current transforms on each due visit. The reverse evaluation order preserves the native forward merge order. The fallback in [native_stock_gob_bounds.gd](../../systems/native_render/native_stock_gob_bounds.gd) remains available with `--rig-bounds=script`. Both accept roundoff on a unit character Part. The previous exact scale check rejected a rotated Part on the first actor at 0.99999994. Genuine scale changes and stale bindings still fail. Admission of an idle character or its attachments wakes that rig until the final withdrawal. Explicit suspension still wins. The comparison covers unit-scale characters only.

**Applicability.** The normal verified Atlas runtime does not request the stock second-story receiver. The host checks `stockSecondStoryAbi == 2` before enabling that path. Seven saved Atlas captures contained 292 windows with animation data and none with a recorded bounds callback or stock-shadow stage. This optional evaluator does **not** explain the recorded default-client slowdown. The newest detailed capture (`native-session-1797408882358.performance.jsonl`) had 49 nonempty windows, with median window means of 2.1921 ms for actor animation, 0.87824 ms for body, 0.20077 for feet, 0.36803 for native-model animation and 0.15641 for player animation. The child times are inside the parent. These summaries include non-character models.

**Controlled admission experiment.** [The fixture](rig_bounds_fixture.gd) reconstructs 12 bodies, 8 heads and 7 robes using their original asset bytes and 1,004 Parts. It installs the regular after-pose callback independently of shadow-caster eligibility. Both sides use the corrected scale tolerance, continuous admission and counter zero on the first visit. This stresses synchronized refreshes. No new bounds were attached to default gameplay for this test. The 473 checks in [rig_bounds_check.gd](rig_bounds_check.gd) cover merge order, rounding, hidden visits, bindings, scale and LOD remap. [rig_body_wake.gd](rig_body_wake.gd) passed 46 assertions including independent admission and withdrawal. The walking comparison had identical full-precision poses, cues and spheres through 241 snapshots, 6,480 visits and 1,296 periodic writes.

The following fresh results used engine `94ed0edb…` and private extension `2f828b1d…`. Only the sphere evaluator differed between the two arms. All rows cover six paired trials, 1,440 accepted frames per arm, 206 draws per frame, 288 refresh frames, 7,776 sphere refreshes and 289,152 Part refreshes per arm. Subtract the seven skin publishers on the same frame before calculating the animation distribution. Wall intervals include the offline renderer and waits. These measurements have no network or gameplay component.

| Mode and metric, ms | Script mean / p95 / p99 | Packed mean / p95 / p99 |
|---|---:|---:|
| Wind off, idle animation | 1.673808 / 6.624 / 6.821 | 0.458735 / 0.613 / 0.748 |
| Wind off, walking animation | 1.699615 / 6.683 / 6.950 | 0.480255 / 0.645 / 0.806 |
| Wind on, idle animation | 1.841858 / 6.945 / 7.119 | 0.604477 / 0.785 / 0.969 |
| Wind on, walking animation | 1.822218 / 6.787 / 6.996 | 0.606156 / 0.773 / 0.919 |

Wind-on mean CPU including skin fell from 1.916896 to 0.675567 ms idle and 1.896155 to 0.675222 ms walking. Mean wall fell from 2.144631 to 0.881467 ms and 2.109244 to 0.864063 ms respectively. Considering all animation on due frames alone, the means were 6.840691 → 0.734313 ms and 6.692583 → 0.736326 ms. Those values include the rest of the animation pass. Non-refresh idle CPU p99 rose from 0.979 to 1.080 ms. All six overall CPU and wall trial means improved per pose. To recheck the retained logs run `python -B tools/native_parity/rig_bounds_report.py --trials steady fold` from the project. The script validates completion, workload, cadence, uploads, draws and paired frame IDs before aggregating.

## Grouped character pose writes, first experiment

Native controller dispatch at 0x140051cb0 reads fixed-size records in order. 0x140051326, 0x140051576 and 0x1400517c9 walk keys from the start until reaching a key at or after the requested time. 0x140051cf8, 0x140051d7d/8b and 0x140051dd8 still write selected values on exact repeats. The +0x60 manual flag is cleared at 0x140087d9d, set at 0x14009509c and 0x1400951ba, and suppresses control on that Part at 0x14004febb. Children continue. Part::GetWorld at 0x14008f870 composes the parent chain on demand.

The new clip binding predecodes validated, ordinary transform rows while retaining the immutable pool. It evaluates every row in order. Malformed, unsupported and wrapped ranges retain the checked path and manual masking. The old Godot bridge propagated dirtiness down the same subtree after each separate position, quaternion and scale write. [The private engine method](rig_body_batch.inc) preflights the whole publication, applies the same old-scale and quaternion-to-Euler steps in the same order, then walks an affected subtree just once when a prior ancestor in this publication already covered it. It follows current parent links, honors top-level boundaries and never assumes that a preexisting dirty bit proves coverage. A synchronous local notification, interpolation, an incompatible target or any invalid ID returns control to the scalar setters before mutation. Manual overrides, material and light callbacks stay on the ordinary path. The batching stops at each run boundary, before cues or later overlays.

In the first private experiment (`dd1ece22…`, extension `4e49e123…`) the two arms of [rig_batch_replay.gd](rig_batch_replay.gd) used the same typed controller code. Only the scene writer changed. Walking retained 137,760 controls and 280,080 transform writes in 4,560 publications. Idle retained 141,600 controls and 287,760 writes. The paired SHA-256 digests over poses, clocks, gear, bones and cues matched exactly. The 55 typed controls checks and 242 batch checks passed. These checks use a synthetic flat floor for the trace-layout replay. The separate equipped replay exercises corrections.

| 1,440 rendered samples per arm, ms | Scalar mean / p95 / p99 | Grouped mean / p95 / p99 |
|---|---:|---:|
| Default idle animation | 0.391816 / 0.459 / 0.678 | 0.352840 / 0.419 / 0.560 |
| Default walking animation | 0.407109 / 0.471 / 0.668 | 0.373469 / 0.445 / 0.657 |
| Default idle frame wall | 0.661683 / 0.792 / 1.119 | 0.615673 / 0.730 / 1.016 |
| Default walking frame wall | 0.671120 / 0.775 / 1.109 | 0.639822 / 0.756 / 1.061 |
| Wind and synchronized bounds, idle animation | 0.612483 / 0.818 / 1.116 | 0.564817 / 0.739 / 0.954 |
| Wind and synchronized bounds, walking animation | 0.618540 / 0.791 / 1.042 | 0.578202 / 0.758 / 0.955 |
| Wind and synchronized bounds, idle frame wall | 0.888749 / 1.147 / 1.582 | 0.833640 / 1.042 / 1.361 |
| Wind and synchronized bounds, walking frame wall | 0.886945 / 1.072 / 1.432 | 0.842166 / 1.036 / 1.357 |

Six of six paired means improved for both CPU and wall in each case. Worst walking wall increased from 3.670 to 4.735 ms on defaults. Worst wind-on idle wall increased from 7.765 to 8.513 ms. Saved native animation across the 27 matched roots was 0.540545 / 0.614156 / 0.746996 ms. In the synchronized wind-on stress case, the grouped mean is 104.5% and 107.0% of that reference, but p99 is about 128% of the saved p99. Workload uncertainty still prevents a parity claim. Logs use tags `transfer` and `transferfull` with `--add-bounds --flexible --wind` only for the latter.

## Recovered refresh phases and verified launcher

**Saved native evidence.** [The phase reader](nwn_tracy_rig_phases.py) locates the 27 root exits and their enclosing Gob exits, checks their unions against the existing attached export, and compares post-root residuals across 1,766 settled frames. This interval includes cleanup and recording overhead. It is not an isolated bounds zone. The same dominant residue appears in both halves and all eight shorter windows. All 12 bodies and 7 robes selected the same residue in 353 of 353 full cycles. The 8 heads selected it in 345–352 cycles. Each head and robe lined up with its own body. The inferred phases file has SHA-256 `b49ee9c78cde2fbd7ba6676e8318aef4d5c099dcbc923cb29bc467642b2a7f8f`.

**Fresh replay.** [rig_batch_replay.gd](rig_batch_replay.gd) with `--add-bounds --bounds-phases=PATH --flexible --wind --samples --timed --split-skin --wall` and both cadence halves advances the verified counters through warmup and every intervening step. The first half had 4,779 refreshes and 177,708 Part visits. The second had 4,774 and 177,524 respectively. Each accepted residue contains 288 frame IDs. The native column is the saved 27-Gob interval union. Rewrite columns are rendered CPU after same-frame synchronous publisher subtraction. The scene uses the real model layouts, a flat support response, power-one wind, and a chosen idle or walking animation. It has no injected look targets. The native recording does not resolve all those inputs.

| World frame mod 5 | Gobs / Parts due | Saved native mean / p95 / p99, ms | Grouped idle mean / p95 / p99, ms | Grouped walking mean / p95 / p99, ms |
|---|---:|---:|---:|---:|
| 0 | 22 / 820 | 0.566865 / 0.667357 / 0.863348 | 0.657312 / 0.745 / 0.888 | 0.666128 / 0.745 / 0.853 |
| 1 | 3 / 90 | 0.526340 / 0.589327 / 0.689174 | 0.547747 / 0.655 / 0.988 | 0.552194 / 0.636 / 0.807 |
| 2 | 2 / 94 | 0.528305 / 0.600238 / 0.678570 | 0.546781 / 0.630 / 0.817 | 0.550535 / 0.632 / 0.781 |
| 3 | 0 / 0 | 0.536998 / 0.587636 / 0.812512 | 0.523941 / 0.599 / 0.709 | 0.535264 / 0.623 / 0.802 |
| 4 | 0 / 0 | 0.544218 / 0.636059 / 0.878058 | 0.524806 / 0.602 / 0.878 | 0.533851 / 0.619 / 0.729 |
| All | 1,440 frames | 0.540545 / 0.614156 / 0.746996 | 0.560117 / 0.701 / 0.861 | 0.567594 / 0.701 / 0.802 |

The same candidate engine with scalar writes took 0.607864 / 0.764 / 0.996 ms idle and 0.615575 / 0.758 / 1.001 ms walking. The grouped means are within 3.62% and 5.01% of the saved mean. Both p95s are 14.14% higher. The largest remaining mean gap is the 22-Gob residue, while the two residues without bounds refreshes beat the saved means. The scalar fallback here also rereads manual ownership after a potential notification. The earlier `transfer` pair predates this guard and isolates grouping without the extra checks. Mean wall fell 0.895936 → 0.843826 and 0.882955 → 0.836267 ms. Walking wall maximum rose 1.935 → 4.006 ms. Reproduce with `python -B tools/native_parity/rig_bounds_report.py --batch transfer transferfull recovered`.

### Original build versus current build

These are fresh, separate, single-client trials with `run_rig_comparison.ps1`, before engine `ea745212…` and kernel `f5c72f5b…`, after engine `65cd1360…` and kernel `4eedd7e2…`. Each engine runs both the frozen and current scripts. [rig_trial_report.py](rig_trial_report.py) pairs original DLL and script 0 with candidate DLL and script 1. Use the attached 12-signature arguments, separate render thread and both cadence halves. `rootidle` and `rootmove` use default wind off. `rootwind` enables wind. All three split out skin in the same frames and render 206 draws. The equipped `rootgear` fixture has 15 actors, 36 attachments, 20 skins, mixed support and 269 draws using synthetic steps without split timers. None of these ordinary launcher runs force the optional shadow bounds callback. Each row has 1,440 samples per arm in six trials.

| Metric, ms | Original mean / p95 / p99 | Candidate mean / p95 / p99 | Mean change |
|---|---:|---:|---:|
| Idle rendered rig CPU | 0.584333 / 0.676 / 0.934 | 0.435858 / 0.530 / 0.771 | −25.41% |
| Idle frame wall | 0.806569 / 0.931 / 1.280 | 0.642984 / 0.799 / 1.160 | −20.28% |
| Walking rendered rig CPU | 0.604396 / 0.695 / 0.880 | 0.458101 / 0.567 / 0.831 | −24.21% |
| Walking frame wall | 0.826791 / 0.955 / 1.223 | 0.668613 / 0.862 / 1.232 | −19.13% |
| Equipped rendered rig CPU | 1.061541 / 1.220 / 1.632 | 0.834389 / 1.044 / 1.389 | −21.40% |
| Equipped frame wall | 1.367679 / 1.573 / 1.976 | 1.121387 / 1.418 / 1.831 | −18.01% |
| Wind walking rendered rig CPU | 1.069483 / 1.308 / 1.618 | 0.579024 / 0.669 / 0.888 | −45.86% |
| Wind walking frame wall | 1.294639 / 1.568 / 1.953 | 0.795732 / 0.932 / 1.272 | −38.54% |

Direct publisher mean fell 0.154792 → 0.074165 ms idle and 0.153337 → 0.073883 ms walking. The default walking wall p99 and animation-only p99 rose by 0.009 ms and 0.008 ms respectively. Equipped wall maximum rose 4.307 → 4.400 ms and wind wall maximum rose 2.352 → 4.579 ms. These are isolated scene timings, including waits in the wall column. They do not measure production FPS.

**Installed selection.** [The engine build](build_rig_batch_engine.py) retains the validated skin objects, compiles only the Node3D change and relinks the pinned Atlas archives. The former executable remains in place. The new executable lives at `.tools/native-core/Godot_native_core_e_atlas_batch_win64.exe`. The launcher and [source proof](../accepted-core-e-character-rig.json) pin both tested hashes. The previous selector and kernel live at `.cache/rig-parity-dec16/batch-previous`. All 70 manifest sources, both link receipts, nine runtime tests and twenty flag tests passed. The startup probe observed the expected seven classes and separate Vulkan render thread. The cache is local and is not a portable distribution.

The final writer declines degenerate quaternion inputs before mutation. [251 batch checks](rig_batch_pose_check.gd) and [50 refusal checks](rig_batch_refusal_check.gd) passed, including synchronous closure, changing manual ownership, stale IDs and resuming a previously masked Part. The rendered scalar/grouped pair matched all 24 images and 289,944 baked vertices exactly across idle and walking. Equipped output also matched all 12 original images and 313,920 baked vertices. The sealed 277-check skin run needs a renderer. Its initial headless attempt failed to bake skeletons and the corrected Vulkan run passed. The image tests run without the separate flexible solver, whose output is checked in the motion replay. The isolated rig bridge needed local copies of the root scripts before its tests could run.

## Repeated walking, periodic bounds and ground queries

All numbers below are fresh local comparisons. The saved Tracy interval above still excludes draw-time skinning. Frame wall includes waits. Neither the ground fixture nor the separate leg solve is a measured native Tracy zone. Keep their results separate from the animation comparison.

### Walking repeat after launcher selection

The fixed earlier build and grouped writer used the same 12 walking actors, 8 heads, 7 robes, 1,004 Parts and recorded delta sequence as before. Each run has six paired intervals covering 1,440 frames per arm. Times in ms give mean / p95 / p99. The split run subtracts publication on each sample before calculating the animation distribution.

| Measurement | Earlier | Grouped |
|---|---:|---:|
| Full rig CPU with skin timer | 0.614209 / 0.752 / 1.012 | 0.449599 / 0.538 / 0.764 |
| Animation without synchronous skin | 0.458842 / 0.583 / 0.813 | 0.376770 / 0.461 / 0.643 |
| Synchronous skin | 0.155367 / 0.178 / 0.245 | 0.072828 / 0.080 / 0.143 |
| Wall with skin timer | 0.843303 / 1.032 / 1.394 | 0.669016 / 0.852 / 1.081 |
| Full rig CPU without skin timer | 0.602703 / 0.704 / 0.903 | 0.434590 / 0.507 / 0.620 |
| Wall without skin timer | 0.821306 / 0.954 / 1.213 | 0.631275 / 0.741 / 0.986 |

The previous small p99 increase did not recur. The maximum wall time without the split timer still rose from 1.699 to 4.540 ms. Tags are `walkagain` and `walkstandard`.

### Optional periodic bounds

[The revised fold](../../native/rig_bounds.hpp) remembers the exact basis bits for the quaternion conversion and reuses child spheres only if their ordered contributions still match. It checks live Part identities, scale, ownership and pose before reuse. A failed update invalidates the fold. [895 checks](rig_bounds_check.gd) passed, including mutations, and the full walking and idle replays matched the script results. The production launcher currently lacks the separate stock shadow source needed to schedule these refreshes. These numbers apply to the admitted replay only.

With the recovered schedule and wind enabled, six paired walking trials compared the same grouped writer before and after the fold (`oldfold` and `newfold`). Animation on the busiest residue fell from 0.680181 / 0.849 / 1.137 to 0.647889 / 0.737 / 1.008 ms. Mean across all residues fell from 0.580071 / 0.725 / 0.962 to 0.566706 / 0.686 / 0.832 ms. Each of the six CPU means improved. Wall fell from 0.841228 / 1.018 / 1.368 to 0.833935 / 0.972 / 1.267 ms with only three of six means lower. Its maximum rose from 1.727 to 7.308 ms.

### Ground queries during walking

[Native inspection](rig-ground-inspection.md) covers the height controller, scene dispatch, tile selection, BSP split arithmetic, AABB ownership, ray shortening and returned normal. A vertical ray at a split takes the nonpositive branch. The fast path remembers the leaf and path length for an upright segment inside a verified 10-unit shell cell. It reads the current slot and current pose each time. It never caches a hit, floor normal or admission result. The broader scene walk, including the footstep lanes, remains separate. The compiled `trace_support` accepts local Vector3 endpoints and uses the same authored tree and mask as dispatch operation 3. An unprepared owner, older kernel, missing provenance or unexpected layout uses the existing route. The Godot affine transforms on scaled hierarchies still differ from stock Part scale handling.

[The floor fixture](rig_support_fixture.gd) adds one generated BSP tile beneath the walking workload. Each arm uses the same grouped animation writer and [real support adapter](../../systems/native_render/native_client_support_scene_parts.gd). The old arm walks the tree from its root with an array payload. The second reuses the route and accepts typed local vectors. Tests cover 1,551 [kernel ray pairs](rig_support_vectors_check.gd), 1,104 [scene comparisons](rig_vertical_support_check.gd) with 3,997 checks per geometry mode and 175 controller checks. The rotated and nonuniformly scaled case compares against the existing rewrite. It does not establish exact native transforms.

**Separate instrumented run.** Each step admitted 12 actors and 24 legs, with 2.671 ground queries and 21.329 sample reuses on average. The time inside the support callback fell from 0.15368 to 0.10288 ms flat and 0.15494 to 0.10528 ms sloped. Sloped terrain still spent 0.10841 ms on 24 leg corrections and 0.04205 ms on restoration. These values include detailed instrumentation overhead.

**Fresh rendered trials.** Each line covers 1,440 paired samples across both cadence halves, 206 draws, seven skin publishers and no wind or additional bounds callbacks. Each half makes 2,332 or 2,365 playback queries plus 24 setup queries and four scene checks per query. Every ray ran a compiled intersection. The first ray prepared the tree. All later rays used the typed operation on the candidate side. Times are mean / p95 / p99 / maximum in ms.

| Trial and scope | Array walk | Cached route and vectors |
|---|---:|---:|
| Flat animation | 0.540872 / 1.152 / 1.301 / 1.617 | 0.497812 / 0.915 / 1.047 / 1.612 |
| Flat wall | 0.817987 / 1.441 / 1.622 / 5.877 | 0.773940 / 1.203 / 1.368 / 2.032 |
| Slope animation | 0.689815 / 1.306 / 1.534 / 1.884 | 0.632783 / 1.058 / 1.263 / 1.863 |
| Slope wall | 0.954524 / 1.591 / 1.811 / 2.330 | 0.899921 / 1.325 / 1.613 / 5.248 |
| Repeat flat animation | 0.550774 / 1.159 / 1.358 / 1.936 | 0.495367 / 0.909 / 1.081 / 1.538 |
| Repeat flat wall | 0.832799 / 1.446 / 1.697 / 4.195 | 0.773022 / 1.206 / 1.440 / 1.869 |
| Repeat slope animation | 0.691490 / 1.321 / 1.491 / 2.222 | 0.638217 / 1.083 / 1.210 / 1.592 |
| Repeat slope wall | 0.960171 / 1.599 / 1.804 / 3.057 | 0.906404 / 1.358 / 1.555 / 3.081 |

The second run reproduced both p99 reductions. Slope wall maxima increased on both runs. Before adding the typed method, caching the route alone reduced mean animation by 0.015829 ms flat and 0.025929 ms sloped. From the project directory, use `python -B tools/native_parity/rig_support_report.py leaf1 typedleaf typedtwo` to verify the saved trials. The isolated tests used extension `287da85aa762bceacdaae9b28f773f679d5ad4b21647785790a2965622f7472b`. The launcher now verifies the same extension plus all 70 manifest inputs. The preceding files are in `.cache/rig-parity-dec16/foot-previous`. Both the compiled and scripted material policy tests pass with the original rays and distinct owner expectations. The 12 equipped images and all 313,920 sampled vertices matched the original. The 277-check Vulkan skin test passed.

## Leg correction and installed build

[Native ground inspection](rig-ground-inspection.md) traced the orientation change to the root of the separate shadow blob. The scene attachment is distinct from the body root. No individual leg corrections appeared in the traced native code. The rewrite retains its existing extra correction to keep visible foot placement and sampling unchanged. [The new engine method](rig_leg_solver.inc) applies one leg after its support callback. It preserves double scalar arithmetic, float32 transforms, the three public setter calls with intermediate joint reads, and the independent conditional restoration of each surviving joint before playback. Invalid chains, local notifications, physics interpolation and unsuitable scratch storage decline before mutation. The script implementation remains available via `--rig-leg-solver=script`.

[159 numerical cases](rig_leg_solver_check.gd) matched exactly, including all 143 applied and 16 skipped solves. The other 23 cases refused without changing the joints. A separate test replaced the knee pose and retired an ankle between updates. The combined 12-actor tests retained every cue and matched 24 rendered images and 289,944 baked vertices. Both engines also matched the original equipped state, 12 images and 313,920 vertices. The launcher selects `Godot_native_core_e_atlas_leg_win64.exe`, SHA-256 `1a27c9cc39a88a363c6d61965901dcb51449ac63dd30cd151ca23d41d6414da8`. [Its build](build_rig_leg_engine.py) reuses the verified skin objects, grouped writer and pinned Atlas inputs. The previous launcher files are in `.cache/rig-parity-dec16/leg-previous`.

### Separate solver trial

Both sides used the cached floor path. In the instrumented slope replay, 24 solves averaged 0.05503 ms, down from 0.10841 ms. Restoration averaged 0.04218 ms. The rendered timing trial with those phase counters disabled had 21,216 engine corrections per half including setup. The flat control had zero solves. CPU in the animation column excludes the measured skin call. All rows give mean / p95 / p99 / maximum, in ms, across 1,440 paired samples.

| Solver only, `joints1` | Script | Engine |
|---|---:|---:|
| Flat animation | 0.488983 / 0.913 / 1.038 / 1.490 | 0.487639 / 0.911 / 1.022 / 1.675 |
| Flat wall | 0.758804 / 1.196 / 1.344 / 1.979 | 0.768269 / 1.186 / 1.334 / 6.175 |
| Slope animation | 0.640233 / 1.087 / 1.215 / 1.761 | 0.577152 / 1.013 / 1.129 / 1.877 |
| Slope wall | 0.906281 / 1.366 / 1.540 / 2.096 | 0.847965 / 1.287 / 1.477 / 4.958 |

The slope mean improved in all six paired intervals. Flat wall increased 1.25% in the control. [The verifier](rig_support_report.py) checks counts and both arms. Use `--compare-legs joints1` to reproduce.

### Combined ground path and solver

Use `--compare-combined jointall jointlive` with the verifier. The first four rows use the staged build. The remainder repeat with the installed build. Frame wall includes render-thread and presentation waits.

| Terrain and scope | Full walk and script | Cached route, vectors and engine |
|---|---:|---:|
| Flat animation | 0.547476 / 1.147 / 1.335 / 1.936 | 0.488630 / 0.919 / 1.062 / 1.700 |
| Flat wall | 0.817878 / 1.422 / 1.656 / 2.295 | 0.761253 / 1.200 / 1.459 / 5.480 |
| Slope animation | 0.695308 / 1.327 / 1.501 / 1.916 | 0.580560 / 1.029 / 1.173 / 1.569 |
| Slope wall | 0.969862 / 1.605 / 1.827 / 9.151 | 0.851560 / 1.309 / 1.517 / 6.810 |
| Installed flat animation | 0.528576 / 1.123 / 1.284 / 1.725 | 0.478368 / 0.884 / 1.011 / 1.351 |
| Installed flat wall | 0.796102 / 1.388 / 1.594 / 7.478 | 0.743875 / 1.163 / 1.293 / 3.761 |
| Installed slope animation | 0.684840 / 1.312 / 1.505 / 2.034 | 0.576350 / 1.003 / 1.162 / 1.790 |
| Installed slope wall | 0.956619 / 1.591 / 1.797 / 2.420 | 0.850338 / 1.299 / 1.479 / 4.941 |

### Fresh full comparison to the frozen rewrite

[The paired runner](run_rig_comparison.ps1) used the frozen project and original Atlas before, installed launcher engine and extension after. The walking fixtures use the flat analytic response and split skin timer. The separate 15-actor equipped fixture includes uneven ground. These totals include the previous controller, skin and flexible mesh work. Do not add these reductions to the combined ground-path results.

| Trial | Frozen mean / p95 / p99 / maximum | Installed mean / p95 / p99 / maximum |
|---|---:|---:|
| Walking rig CPU | 0.604456 / 0.697 / 0.931 / 1.245 | 0.453069 / 0.538 / 0.692 / 0.847 |
| Walking wall | 0.820283 / 0.946 / 1.268 / 1.614 | 0.671683 / 0.806 / 1.028 / 5.453 |
| Equipped rig CPU | 1.037724 / 1.190 / 1.511 / 1.900 | 0.782764 / 0.931 / 1.330 / 1.688 |
| Equipped wall | 1.315597 / 1.517 / 1.915 / 2.305 | 1.045808 / 1.248 / 1.709 / 2.028 |
| Wind walking rig CPU | 1.068786 / 1.302 / 1.697 / 2.446 | 0.576561 / 0.656 / 0.829 / 1.228 |
| Wind walking wall | 1.298890 / 1.561 / 2.046 / 4.717 | 0.777002 / 0.901 / 1.170 / 9.009 |

The worst installed walking wall interval was frame 712 in `legfinals`. It spent 0.459 ms inside the measured rig CPU scope and 4.994 ms after it. In `legfinalw`, frame 1775 spent 0.622 ms inside rig and wind CPU and 8.387 ms after it. This latter interval includes the wait for the next process frame. A GPU duration cannot be assigned from these stamps. Both trials submitted 206 draws. The number of wall intervals at or over 2 ms changed from 0 to 1 walking, 12 to 2 equipped (`legfinale`), and 17 to 1 walking with wind. The p99 reductions and the individual outliers both matter.

[The run-clock test](rig_run_oracle_check.gd) checked 474 original clock cases including 25 paired runs, 1,557 applications, 1,089 inline cue samples and 1,896 frame endpoints. All 9,955 checks passed with synthetic linear position tracks at the recorded apply boundaries. [The bone matrix check](rig_bone_oracle_check.gd) passed both layouts with 108 submissions across 30 cases, 3,732 unassigned slots and maximum absolute coefficient error 0.000000238. The native observations start after gathering and end before GL submission. These checks establish arithmetic and ordering within those boundaries.

## Fresh native recordings and direct controller handoff

The [stock recording helper](capture_rig_stock.ps1) launched the installed offline client in separate temporary profiles with a private local module, test character, muted settings and the built-in 120 FPS limit. Each capture ran for eight seconds after the entry script and three additional seconds. Each discarded 60 initial presentation intervals. These are separate from the earlier saved crowded-area trace. The client remained capped and the isolated renderer replay ran uncapped. Compare animation costs across clients and wall intervals only between rewrite builds. A 960 × 720 replay with no area geometry cannot establish gameplay FPS.

- [Ghidra review](rig-stock-golems-inspection.md) covers dispatch, loop flags and wing submission. The original module and seated variant each contain two golems. The seated action affects only the unmeasured player. [The crowd generator](rig_golem_crowd.mjs) preserves the original appearances and creates six of each, replacing four uneven tiles with level grass. The resulting module's SHA-256 is `61f66d6ab53924d83c282f0d006a74f9c77c4a94934408e8eb89100f78ce25d9`.
- [The interval reader](nwn_tracy_rigs.py) validates aggregate event counts and durations against the stock Tracy export. Open final events are accepted only on a single final sibling chain per thread, with no incomplete selected world span. [The selector](nwn_tracy_rig_golems.py) checks stable, unique identities and exact ordered trees, excluding the player and all other scene work. Every selected body has a complete root visit, no nested Gob and no dangling mesh. Each pair has 38 Demonflesh Parts and 40 Iron Parts. Part measurements are inside the Gob measurement.
- [Phase inference](rig_golem_phases.py) uses the time from the end of root traversal to the end of each Gob visit. The peak median must exceed all other residues modulo five by a factor of ten and agree across both halves. For the 12-character recordings ten actors refresh together and two on a different frame. The exact identity within a set of interchangeable models is arbitrary. Clock phase and animation names are absent from Tracy. The replay assumes neutral cpause1 at speed 1 with a small actor-indexed startup stagger, using the preceding stock swap duration as the step. No claim of exact start times, weights, player clip or actual wing draws follows from that assumption.
- [The replay](rig_stock_golems.gd) verifies 12 applications, 306 keyed Parts, 630 transform-channel publications, six synchronous publishers and 384 draws per step for the crowd. Native has 324 authored position and quaternion channels. The rewrite also republishes scale alongside rotation to preserve Godot's local basis. The same-frame CPU measurement subtracts only the measured wing publisher. The full CPU measurement includes it. No native time for individual wing draws is available in these captures.
- Reproduce with [the paired runner](run_stock_rig_pair.ps1) on each export, using `-Pairs 6 -Bounds` and alternating which executable goes first, then reverse the order. The pair case uses `-Pairs 1`. [The report](rig_stock_report.py) checks cadence, executable, script, workload, inferred counters and calls. Across the four crowd recordings there are 3,640 visits per actor including warmup and 8,746 total refreshed spheres. The paired run uses the original scripted evaluator in the frozen executable and the compiled evaluator in the candidate. This exercises the work of the shadow source even when a production scene does not enroll those bounds.

### Direct body calls

Instead of passing a general input dictionary each tick, the extension accepts the already prepared controller bytes, phase, weight, scale and live manual overrides. The general entry remains available for profiling and older builds. [The API test](rig_body_direct_check.gd) passed 60 checks and [teardown during a setter](rig_body_direct_close_check.gd) passed 28. The installed kernel SHA-256 is `9844b1f1f7d47dcd39601d2f186f814b3d9417cf8e1c3ffc4facda7dda09ec44`. The runtime verifier checked 70 source hashes, the launcher passed all 29 tests and the engine probe verified the separate Vulkan rendering thread.

The dispatch-only walking comparison (`testgain`) used both calls on the same engine, 1,440 matched rows and 206 draws per arm. Default animation fell from 0.376741 to 0.357450 ms and wall mean from 0.642183 to 0.617296 ms. With the optional bounds work, animation fell from 0.566771 to 0.549806 ms and wall mean from 0.820538 to 0.801350 ms. The bounds-enabled wall p99 rose from 1.193 to 1.225 ms. The two poses each matched the original state for all 240 steps. All 12 equipped images and 313,920 baked vertices matched. The crowd state's SHA-256 was `187b88dbd551d8b113a38da88974e4868e9c935bc3f06ef2df2c5018ef565656` in both arms across 151,200 transform publications.

### Controlled bounds-enabled comparisons

Each cell gives mean / p95 / p99 in ms. Trials A and B reverse process order using the same four stock captures. Their shared native sample count remains 3,400 settled frames for the crowd and 3,394 for the pair. Stock animation uses the union of the selected Gob visits. The two executable replays include the bounds callback and all fifth-visit writes.

| Scope | Stock | Frozen | Direct body build |
|---|---:|---:|---:|
| Crowd animation A | 0.191080 / 0.266365 / 0.354884 | 0.912081 / 3.050 / 3.189 | 0.196318 / 0.262 / 0.344 |
| Crowd animation B | same | 0.912023 / 3.047 / 3.184 | 0.192351 / 0.255 / 0.339 |
| Crowd CPU including skin A | unavailable | 1.008837 / 3.146 / 3.296 | 0.246272 / 0.312 / 0.413 |
| Crowd CPU including skin B | unavailable | 1.008889 / 3.140 / 3.286 | 0.241665 / 0.305 / 0.415 |
| Crowd wall A | unlike scene | 1.542184 / 3.802 / 4.054 | 0.705701 / 0.899 / 1.167 |
| Crowd wall B | unlike scene | 1.543194 / 3.780 / 4.030 | 0.683259 / 0.871 / 1.172 |
| Pair animation A | 0.040313 / 0.049297 / 0.080508 | 0.169014 / 0.619 / 0.668 | 0.048867 / 0.071 / 0.101 |
| Pair animation B | same | 0.171177 / 0.630 / 0.693 | 0.047930 / 0.070 / 0.096 |
| Pair CPU including skin A | unavailable | 0.186609 / 0.635 / 0.686 | 0.059124 / 0.081 / 0.115 |
| Pair CPU including skin B | unavailable | 0.188693 / 0.646 / 0.709 | 0.057876 / 0.079 / 0.109 |
| Pair wall A | unlike scene | 0.402299 / 0.789 / 1.037 | 0.298347 / 0.508 / 0.631 |
| Pair wall B | unlike scene | 0.415530 / 0.826 / 1.067 | 0.297809 / 0.603 / 0.892 |

Crowd animation was 102.74% and 100.66% of stock. The pair missed at 121.22% and 118.89%. Across `crowdfull1` and `crowdfull2`, frames at or above 2 ms fell from 701 and 700 to 4 and 1. At worst the candidate spent 0.236 ms of 7.651 ms and 0.241 ms of 2.581 ms on the rig. The remaining time until the next frame includes render work and waits. The worst pair wall samples were 1.627 and 1.953 ms. Native crowd Part time alone was 0.146678 / 0.197800 / 0.275971 ms.

### Separate controls without bounds

These use different work from the stock captures. Earlier comparisons without the periodic callback do not qualify for the native timing gate. In `directb` and `directc`, pair animation went from 0.051301 and 0.050813 ms to 0.042370 and 0.042260 ms. The direct call trials `directd` and `directe` went from 0.049773 and 0.052205 to 0.038381 and 0.040901 ms. Wall p99 rose from 0.895 and 1.004 ms to 1.000 and 1.088 ms. The worst wall samples of 8.277 and 4.754 ms spent 0.046 and 0.060 ms inside rig CPU. The crowd control `crowdonly` went from 0.214876 to 0.161261 ms animation, 0.312789 to 0.214411 ms CPU including skin and 0.794299 to 0.675816 ms wall. Wall p99 went from 1.370 to 1.191 ms. That earlier control still used the fixed-model template race. The complete runs set both golems' actual race 10.

## Twelve modular human characters

[The modular fixture](rig_modular_crowd.mjs) takes the same crowd scene and changes only the creature list. It uses appearance 6, male, phenotype 0, head 24 and the installed Palemaster robe in chest slot 2. All 12 scripted poses are neutral. The separate player is outside the measured cohort. Module SHA-256 is `6f3e7581887d4993c3f8a236d96c74897698f8701516fd94f3aa9c1e295bedb5`. [Ghidra inspection](rig-stock-modular-inspection.md) establishes the expected pause1 on body and robe, a rigid head, the speed defaults, dependency order, pause gates and periodic work. Live speed, extra runs, blend weights and phase remain unrecorded. This fixture represents a human crowd wearing one particular robe. Camera distances exceed the 24-unit cosmetic foot-placement limit. All 12 handlers are configured but do no ground queries here. Use the separate moving and slope measurements for that cost.

The four fresh captures (`stock-mod1` through `stock-mod4`) contain 912, 913, 912 and 932 complete world frames. [The reader](nwn_tracy_rig_modular.py) verified 12 body hierarchies of 74 Parts, 12 two-Part heads and 12 robes of 13 Parts every frame. Each body runs inside its robe's visit. Each head includes a dependency revisit with no root. A further standalone empty visit per body lies outside the rooted intervals. The union of the 36 rooted calls includes their children. Adding only the 12 standalone intervals yields the full animation measurement. The per-role phase evidence agrees for all 48 actor instances across recordings. The duration of native skin processing is absent from these Tracy zones.

[The replay](rig_stock_modular.gd) verifies 24 active owners with 684 keyed Parts per step. The 708 native channels plus 684 coupled scale publications give 1,392 writes per step. Each arm has 12 skin publishers and 132 draws. Across a separate 240-step state check both scripts made 5,760 applications and 334,080 writes. Both state hashes were `dac8959f104f0972270173eefc91a9f3de67de5da98c01fe391a5894a79369e6`. The renderer matched all 12 images and all 202,176 baked vertices exactly. This checks the rewrite before and after. It is independent of the native hierarchy check.

Use `capture_rig_stock.ps1 -Motion modular` with the same private #488 inputs. Export the selected worlds with `nwn_tracy_rigs.py --private-events --model-trees --reference` against the stock CSV, then run `nwn_tracy_rig_modular.py` on the checked capture directories. Pass the resulting modular directory and `-ModularReceipt` with the builder's receipt to `run_stock_rig_pair.ps1`. Use `-Bounds` and alternate execution order. [The report](rig_modular_report.py) validates both builds, cadence, repeated draws, per-actor phase recovery and total refreshes. Omit `-Bounds` and pass `--without-bounds` to the report for the independent control.

### Fresh human crowd measurements

Times in ms are mean / p95 / p99 over 3,429 settled frames per arm. The two trials reuse the same native frames. In both cases the frame interval includes CPU and the wait for the next process frame. Replays use the direct body build above. The original executable uses scripted bounds when enrolled. The normal renderer without this enrollment has a smaller opportunity.

| Scope | Native | Frozen | Direct body |
|---|---:|---:|---:|
| Rooted animation | 0.408359 / 0.524613 / 0.655223 | — | — |
| Animation including standalone visits, modfirst | 0.412051 / 0.530160 / 0.658820 | 1.766375 / 4.861 / 5.103 | 0.365472 / 0.468 / 0.583 |
| Animation including standalone visits, modreverse | same | 1.763780 / 4.847 / 5.135 | 0.364987 / 0.461 / 0.606 |
| Rig CPU including skin, modfirst | unavailable | 1.971624 / 5.041 / 5.309 | 0.463703 / 0.562 / 0.743 |
| Rig CPU including skin, modreverse | unavailable | 1.970620 / 5.036 / 5.335 | 0.463116 / 0.552 / 0.733 |
| Replay wall, modfirst | unlike scene | 2.165693 / 5.274 / 5.579 | 0.623549 / 0.775 / 1.067 |
| Replay wall, modreverse | unlike scene | 2.160637 / 5.269 / 5.640 | 0.619682 / 0.759 / 0.993 |
| No bounds, animation | unlike work | 0.392621 / 0.456 / 0.631 | 0.304256 / 0.357 / 0.480 |
| No bounds, skin publisher | unavailable | 0.208009 / 0.223 / 0.292 | 0.105963 / 0.115 / 0.157 |
| No bounds, rig CPU including skin | unlike work | 0.600631 / 0.677 / 0.951 | 0.410219 / 0.475 / 0.621 |
| No bounds, replay wall | unlike scene | 0.775806 / 0.877 / 1.228 | 0.566218 / 0.660 / 0.912 |

With bounds enabled, intervals of at least 2 ms fell from 1,379 to 3 on the first pass and from 1,376 to 2 in reverse order. The worst wall intervals after the changes were 7.316 and 3.892 ms, with 0.422 and 0.431 ms inside rig CPU. The no-bounds control (`modplain`) had five such intervals on each arm. The worst grew from 6.449 to 6.921 ms, including 0.578 and 0.441 ms of rig CPU. No independent GPU clock is available.

The experimental engine with grouped reads (`5b0a108b…`) passed all 42 direct pose and 895 sphere checks. Its first replay measured 0.048153 ms for the pair, 0.192154 ms for the golem crowd and 0.360054 ms for the human crowd. The same two-character shortfall persisted, and the change on the crowds was small. The normal launcher retains the individually validated live reads.

## Retained loop and measuring skin publication

On a single cue-free base loop at speed 1, full weight and unit animation scale the owner can keep the prepared plan until the next run change. It still writes the live previous and current times before publication, calls the controller on every step and consults the live override dictionary. The ordinary walker handles wrap, blend, reverse, overlay and cue dispatch. Detailed profiling keeps the existing per-run reporting. [The loop comparison](rig_plain_loop_check.gd) passed 651 checks including inline replacement, look tracking, cancellation, closure and clock changes. An earlier single-owner key-list caching experiment measured 0.049179 ms on the small pair, with no clear benefit, and was removed.

The `gptrial`/`gprev`, `gctrial`/`gcrev` and `gmtrial`/`gmrev` repeats retained the same DLL (`9844b1f1…`) and the original publisher observer. Mean / p95 / p99 in ms. The previous direct body results above use the same observer. Trials use the same saved cadence in alternating orders. Do not pool stock samples across repeated replays.

| With retained plan | First | Reversed |
|---|---:|---:|
| Pair animation | 0.045148 / 0.066 / 0.082 | 0.045106 / 0.066 / 0.080 |
| Pair wall | 0.281629 / 0.480 / 0.608 | 0.285859 / 0.501 / 0.618 |
| Golem crowd animation | 0.182061 / 0.244 / 0.324 | 0.181996 / 0.241 / 0.307 |
| Golem crowd wall | 0.690474 / 0.950 / 1.184 | 0.689648 / 0.914 / 1.190 |
| Human crowd animation | 0.340686 / 0.433 / 0.563 | 0.339632 / 0.433 / 0.545 |
| Human crowd wall | 0.595803 / 0.726 / 0.991 | 0.590517 / 0.734 / 1.001 |

The smaller pair still exceeded 110% on the original residual. [The observation control](rig_stock_boundary.gd) runs the unwrapped publisher and measures the entire synchronous skin call inside ModelRigs, including the lookup and return path. The older observer subtracts only its underlying dynamic call and leaves some skin work inside animation. Full mode records only the outer rig interval. Both unwrapped modes check the same live publisher by snapshots outside the timed loop. Each pair completes one publication with 39 node reads, 20 writes and two forces per step. The camera, rendered draws and fifth-visit schedule stay fixed. The direct interval is the closer match to Gob animation, since native separately prepares the skin at draw time. This changes attribution only. No cross-frame or constant estimate of overhead was subtracted.

Use `run_stock_rig_pair.ps1 -Bounds -Boundary full`, `-Boundary direct` and `-Boundary wrapper` on the same project and cadence. Append the mode to a shared tag prefix. Alternate their order and validate the three logs with [rig_stock_boundary_report.py](rig_stock_boundary_report.py). Results are mean / p95 / p99 in ms, paired by the same workload.

| Scope | Pair A | Pair B | Crowd |
|---|---:|---:|---:|
| Stock Gob animation | 0.040313 / 0.049297 / 0.080508 | same | 0.191080 / 0.266365 / 0.354884 |
| Full rig CPU without observer | 0.054754 / 0.075 / 0.112 | 0.054225 / 0.075 / 0.098 | 0.222864 / 0.276 / 0.359 |
| Whole rig CPU with wrapper | 0.055000 / 0.076 / 0.099 | 0.053941 / 0.076 / 0.108 | 0.226539 / 0.283 / 0.379 |
| Whole rig CPU with direct timer | 0.053293 / 0.074 / 0.092 | 0.053423 / 0.075 / 0.097 | 0.224275 / 0.279 / 0.398 |
| Wrapper residual | 0.044847 / 0.066 / 0.085 | 0.043940 / 0.066 / 0.082 | 0.177439 / 0.238 / 0.299 |
| Direct animation residual | 0.041994 / 0.062 / 0.075 | 0.042088 / 0.063 / 0.077 | 0.170571 / 0.228 / 0.300 |
| Direct skin call | 0.011299 / 0.014 / 0.015 | 0.011334 / 0.014 / 0.017 | 0.053704 / 0.062 / 0.088 |
| Wall without observer | 0.293933 / 0.506 / 0.895 | 0.303432 / 0.598 / 0.990 | 0.663490 / 0.810 / 1.130 |

The direct residual is 104.17% and 104.40% of the small native pair, and 89.27% of the native crowd. Small-pair p95 remains higher than native in both passes. Direct and full CPU vary slightly across runs. This measurement does not identify a per-call native skin cost. No sampled native call stacks are present in these recordings, and scene draw buckets also contain other work.

## Quaternion interpolation in the installed build

Ghidra at `140231cd0` shows the shortest-path endpoint choice, angle and weighted sine interpolation. [BodyRow::sample_rotation](../../native/model_pose_storage.hpp) retains the two sign-adjusted endpoints, rounded angle and denominator for the last interval of an immutable multi-key rotation track. This costs 48 bytes per typed row. An interval change recomputes these values. Selection order, endpoint cases, both time-dependent sines, divisions, and the blend against the live previous pose stay in the per-sample path. No animation or appearance update is skipped.

[The segment comparison](rig_segment_check.gd) passed 4,106 checks per DLL including 4,096 seeded samples against the original model controller. The installed engine and DLL also matched the comparison build on 60 rendered frames and 820,728 pose values across the equipped, flat, slope and both crowd fixtures. The loop, close-callback, direct publication, ground and bounds checks were run separately from the timers.

### Isolated DLL change

Scripts, engine and scenes stay fixed. DLL hashes start with `9844b1f1` and `f194652b`. Use `rig_trial_report.py --kernel-only` for `segwalking1/2` and `segequip1/2`. Use `rig_stock_boundary_report.py --kernel-pair` for `segfirst` with six pairs and `segsmall` with one. Values are mean / p95 / p99 in ms. Wall includes waits.

| Scope | Previous | Segment cache |
|---|---:|---:|
| Walk CPU | 0.459911 / 0.584 / 0.749 | 0.419131 / 0.506 / 0.665 |
| Walk wall | 0.674885 / 0.856 / 1.177 | 0.623345 / 0.752 / 0.968 |
| Equipped CPU | 0.705816 / 0.823 / 1.075 | 0.676833 / 0.791 / 1.046 |
| Equipped wall | 0.962853 / 1.119 / 1.468 | 0.935657 / 1.092 / 1.385 |
| Twelve golems, direct animation | 0.174564 / 0.240 / 0.317 | 0.163574 / 0.222 / 0.277 |
| Twelve golems, CPU | 0.229206 / 0.293 / 0.399 | 0.217834 / 0.275 / 0.352 |
| Twelve golems, wall | 0.681076 / 0.906 / 1.190 | 0.664824 / 0.869 / 1.111 |
| Two golems, direct animation | 0.041272 / 0.063 / 0.077 | 0.040534 / 0.062 / 0.080 |
| Two golems, CPU | 0.052381 / 0.074 / 0.094 | 0.051854 / 0.073 / 0.101 |
| Two golems, wall | 0.281701 / 0.535 / 0.906 | 0.297849 / 0.599 / 0.962 |

The small-pair wall mean rose 5.73% and its CPU p99 rose 7 µs. Neither arm reached 2 ms wall. Twelve-golem frames of at least 2 ms increased from three to seven. The headless walk p99 rose from 0.756 to 0.809 ms. These are separate from the full-stack comparisons below.

### Frozen rewrite versus normal launcher

The launcher selected `Godot_native_core_e_atlas_leg_win64.exe` (`1a27c9cc39a88a363c6d61965901dcb51449ac63dd30cd151ca23d41d6414da8`) and kernel `f194652b7885c1bfbcf0b88dbc2153ab73a027c2822700888fbc8660a752b6f0`. The launcher checks passed along with all 70 source digests. The frozen engine and kernel hashes begin with `ea745212` and `f5c72f5b`. These trials change the engine, scripts and DLL together.

Each row uses 1,440 frames per side across both orders with separate render thread. Use the same `rig_trial_report.py` arguments as the walking, equipped and wind experiments above with `installedfinals1/2`, `installedfinale1/2` and `installedfinalw1/2`. All values in ms are mean / p95 / p99. Publisher and animation times are included in rig CPU.

| Scope | Frozen | Launcher | Mean change |
|---|---:|---:|---:|
| Walking, 206 draws, rig CPU | 0.608295 / 0.699 / 0.902 | 0.423772 / 0.522 / 0.732 | −30.33% |
| Walking wall | 0.844654 / 0.963 / 1.254 | 0.627546 / 0.768 / 1.065 | −25.70% |
| Equipped, 269 draws, rig CPU | 1.064906 / 1.238 / 1.614 | 0.683748 / 0.812 / 1.104 | −35.79% |
| Equipped wall | 1.369413 / 1.594 / 2.011 | 0.941022 / 1.099 / 1.494 | −31.28% |
| Wind, 206 draws, rig CPU | 1.070872 / 1.295 / 1.526 | 0.544366 / 0.637 / 0.844 | −49.17% |
| Wind wall | 1.313760 / 1.561 / 2.083 | 0.748663 / 0.871 / 1.137 | −43.01% |

Walking, equipped and wind wall intervals of 2 ms or more fell from 2, 15 and 15 to one each. Their worst wall intervals fell from 7.724, 9.258 and 9.058 to 4.293, 5.403 and 8.610 ms. The latter frames spent 0.450, 0.636 and 0.548 ms in rig CPU. Walking publisher mean fell from 0.154278 to 0.073401 ms. The saved 27-Gob comparison is a reconstructed workload. Its native Tracy mean of 0.540545 ms excludes draw-time skinning. The new walking and wind intervals excluding publication were 0.350371 and 0.471469 ms. Exact native motion and wind inputs remain unavailable.

### Launcher results at the native cadence

The four recordings for each fixture are the same stock captures used above. These are two new sets of rewrite launches on the same cadence with opposite order. Each entry is mean / p95 / p99 in ms. The first set uses `gpfinal`, `gcfinal`, `gmfinal`, `scopefinal` and `finalplain`. Add the suffix `r` for the second set. The rig interval includes publication and the replay interval includes the wait through the next frame. Neither is equivalent to a stock Gob interval.

| Scope | Frozen A | Launcher A | Frozen B | Launcher B |
|---|---:|---:|---:|---:|
| Two golems, animation with wrapper | 0.174952 / 0.638 / 0.736 | 0.044993 / 0.065 / 0.089 | 0.171164 / 0.629 / 0.677 | 0.044698 / 0.065 / 0.085 |
| Two golems, rig CPU | 0.192956 / 0.654 / 0.765 | 0.055335 / 0.075 / 0.104 | 0.188736 / 0.645 / 0.693 | 0.055024 / 0.074 / 0.104 |
| Two golems, wall | 0.423856 / 0.838 / 1.087 | 0.311070 / 0.512 / 0.628 | 0.431915 / 0.831 / 1.092 | 0.313631 / 0.585 / 0.849 |
| Twelve golems, animation with wrapper | 0.920174 / 3.071 / 3.255 | 0.173528 / 0.235 / 0.311 | 0.914081 / 3.055 / 3.184 | 0.171920 / 0.232 / 0.290 |
| Twelve golems, rig CPU | 1.017256 / 3.166 / 3.364 | 0.223679 / 0.283 / 0.386 | 1.011531 / 3.149 / 3.298 | 0.221574 / 0.278 / 0.357 |
| Twelve golems, wall | 1.550397 / 3.839 / 4.076 | 0.673889 / 0.893 / 1.145 | 1.539493 / 3.811 / 4.040 | 0.672033 / 0.891 / 1.100 |
| Twelve humans, animation with wrapper | 1.763010 / 4.828 / 5.032 | 0.325223 / 0.425 / 0.570 | 1.759396 / 4.818 / 5.080 | 0.322229 / 0.410 / 0.552 |
| Twelve humans, rig CPU | 1.969987 / 5.015 / 5.213 | 0.424065 / 0.521 / 0.726 | 1.965791 / 5.001 / 5.288 | 0.420385 / 0.501 / 0.694 |
| Twelve humans, wall | 2.166576 / 5.255 / 5.480 | 0.585736 / 0.754 / 1.044 | 2.163366 / 5.246 / 5.554 | 0.590324 / 0.757 / 1.019 |
| Twelve humans without bounds, animation | 0.395594 / 0.465 / 0.635 | 0.266085 / 0.317 / 0.429 | 0.392405 / 0.460 / 0.650 | 0.260353 / 0.304 / 0.425 |
| Twelve humans without bounds, skin | 0.209330 / 0.227 / 0.301 | 0.106658 / 0.117 / 0.160 | 0.208164 / 0.224 / 0.287 | 0.105731 / 0.114 / 0.154 |
| Twelve humans without bounds, rig CPU | 0.604924 / 0.691 / 0.958 | 0.372743 / 0.432 / 0.591 | 0.600569 / 0.683 / 0.939 | 0.366083 / 0.416 / 0.584 |
| Twelve humans without bounds, wall | 0.773435 / 0.893 / 1.202 | 0.546500 / 0.811 / 1.020 | 0.771454 / 0.883 / 1.184 | 0.531873 / 0.711 / 0.986 |

Settled sample counts per arm were 3,394 for the pair, 3,400 for the golem crowd and 3,429 for the humans. Draw counts in the rewrite stayed at 64, 384 and 132. With periodic bounds, native animation measured 0.040313 / 0.049297 / 0.080508, 0.191080 / 0.266365 / 0.354884 and 0.408359 / 0.524613 / 0.655223 for the three rooted scopes. The normal no-bounds control cannot be compared with those scopes.

The small pair's wrapper residual was **111.61% and 110.88%** of native. Timing the complete publication call directly gave **103.36% and 103.11%**, or 0.041666 / 0.063 / 0.086 and 0.041566 / 0.062 / 0.081. This scope still had slower p95 and p99 than the native pair. Full CPU without any inner clock was 0.054670 / 0.076 / 0.114 and 0.053834 / 0.073 / 0.095. In these calibration passes the wrapper residual was 109.36% and 109.95%. This spread matters when interpreting a few microseconds.

Wall intervals of at least 2 ms changed from 0 to 5 and 4 to 2 on the small pair, 691 to 1 and 692 to 2 on twelve golems, 1,372 to 1 and 1,376 to 1 on twelve humans. The largest launcher outlier, 13.279 ms, included 0.386 ms in the rig callback. Without bounds, humans had 1 to 2 and 2 to 1 such intervals. Their worst wall times grew from 5.369 to 5.601 and 4.765 to 5.187 ms, with 0.385 and 0.379 ms in rig CPU on the new side. The large reduction in periodic stalls cannot be applied to the default renderer without confirming enrollment.

## Live skin fields and callback lifetime

The engine builder [build_rig_gather_engine.py](build_rig_gather_engine.py) compiles the publisher and its allocating factory together. It rebuilds the original grouped pose and leg methods from the same includes. Run it without `--trial` to take the sources from the workspace. The selected engine is `Godot_native_core_e_atlas_gather_win64.exe` with SHA-256 `58bcccf0106350c527d5b0140704da1952d9df664e2fb92ea0480348f5dc3691`. The kernel remains `f194652b…`.

Previously each call constructed empty arrays for nodes, parents and skins, plus three temporary arrays per skin. Godot allocates an ArrayPrivate for an empty Array. The twelve one-skin humans incurred 72 of these empty arrays per frame. There were also 144 transient string keys per frame. The new engine holds the six field names per owner and initializes strong array references directly. Binding a live array this way keeps its storage while a listener runs. The owner still preflights all skins, checks the current ObjectID of every node, reads every live local transform and rebuilds the required rigid chains on every publication. The first skin can use the preflight result. Every later one is re-read after the preceding force signal. Bone writes and force order stay unchanged.

A freed Node can remain in a Variant. The source at `core/variant/variant.cpp:2024` returns the stored object address in the ordinary cast. The validated getter at line 2043 resolves the ObjectID first. The publisher now uses the validated form for source nodes and skeletons. Script continuation skips a retired target and finishes later ones from the original snapshot. A missing input node prevents partial matrices from being published. [The live-field test](rig_gather_live_check.gd) with `--validated-objects` passed 104 checks. It forces a callback to free the middle target and change the input to a later skin, checks actual native continuation and verifies recovery. The sealed model test passed 277 checks. Thirty independent helper cases reproduced 108 matrices within 0.000000238. The equipped, idle humans, walking humans, golem crowd, flat and slope checks matched 72 image pairs with zero position error across 1,022,904 baked vertex samples.

### Isolated publisher trials

Use `rig_stock_boundary_report.py --engine-pair` with `stablepair` and `srevpair`, plus `stablecrowd` and `srevcrowd` with `--pairs 6`. Each set includes four captures. Only the engine changed. The earlier private experiment (`c211e8d0…`, `gatherpair`, `gathercrowd`) lacked the ObjectID fix. It was never selected. The table shows the validated build. Values are mean / p95 / p99 in ms.

| Scope | Leg A | Gather A | Leg B | Gather B |
|---|---:|---:|---:|---:|
| Two golems, skin | 0.011495 / 0.014 / 0.016 | 0.009603 / 0.012 / 0.017 | 0.011797 / 0.014 / 0.023 | 0.009804 / 0.012 / 0.019 |
| Two golems, CPU | 0.052793 / 0.073 / 0.098 | 0.050576 / 0.072 / 0.099 | 0.054436 / 0.075 / 0.101 | 0.051777 / 0.072 / 0.096 |
| Two golems, wall | 0.290553 / 0.519 / 0.616 | 0.299171 / 0.596 / 0.980 | 0.289812 / 0.494 / 0.613 | 0.291712 / 0.499 / 0.620 |
| Twelve golems, skin | 0.054585 / 0.063 / 0.088 | 0.045535 / 0.054 / 0.072 | 0.053591 / 0.062 / 0.079 | 0.045564 / 0.054 / 0.075 |
| Twelve golems, CPU | 0.220326 / 0.278 / 0.393 | 0.207888 / 0.261 / 0.337 | 0.215806 / 0.268 / 0.347 | 0.208389 / 0.265 / 0.359 |
| Twelve golems, wall | 0.676383 / 0.916 / 1.154 | 0.649770 / 0.874 / 1.106 | 0.658791 / 0.833 / 1.051 | 0.655869 / 0.868 / 1.139 |

Small-pair skin means fell 16.45% and 16.90%. Crowd skin means fell 16.58% and 14.98%. The small-pair wall means rose 2.97% and 0.66%, with a substantially slower p99 on the first pass. Crowd wall means fell 3.93% and 0.44%. Crowd wall intervals of at least 2 ms went from 5 to 1 and 2 to 7. The direct animation means were 0.040973 and 0.041973 for the pair, 0.162353 and 0.162825 for the crowd. These are 101.64% and 104.12% of native pair animation, 84.97% and 85.21% of native crowd animation. Small-pair p95 was still 0.062–0.063 ms against 0.049297 ms native. The publisher savings hold across orders. Wall-time tail improvements do not.

## Controlled walking crowd and the pre-root spikes

### Reproduction and matching limits

[The private module builder](rig_modular_walk.mjs) retains the twelve verified human appearances and assigns parallel 17 m walks to separate NPCs. [The capture runner](capture_rig_stock.ps1) in `-Motion modular-walk -Seconds 4` mode verifies the module, private profile, all lane positions, current movement action, and forward progress at eight gates. Each `stock-mw1` through `stock-mw4` recording began after gate 02 and before 03, finished after gate 06 and before 08, and passed 96 movement observations. The installed executable was the previously checked `3b7cb125…`. Module SHA-256 was `349781ae7ebc2283585bf102df1fc588641585e01e837b511c918fc9ee5715ee`. No client or profile belonging to a running session was used.

Export world CSV and run the independent reader as for idle, then `nwn_tracy_rig_modular.py --walk` and [nwn_tracy_walk_cues.py](nwn_tracy_walk_cues.py) with all four capture labels. The latter has a `--check-only` mode. Each recording has 12 bodies, 12 heads, 12 robes, 1,068 Parts and a distinct fifth-visit schedule. Only 10, 10, 10 and 11 of the 12 actors have common phases across all three roles. The runner therefore passes all 36 recovered counters. It uses the preceding swap interval as the step proxy. All four runs exclude 60 warmup frames, leaving 399, 400, 410 and 399 settled samples.

Run `run_stock_rig_pair.ps1 -Walk -Bounds` with the modular export and the matching `modular-walk/receipt.json`, alternating before and after. Validate with `rig_modular_report.py --walk TAG stock-mw1 stock-mw2 stock-mw3 stock-mw4`. Omit `-Bounds` and add `--without-bounds` to the report for the control. The rewrite samples walk clips at lane midpoints. Actor translation, pathfinding and the normal downstream audio and effects consumers are outside this replay. Each actor has two active walk owners. Each frame has 24 applications, 1,344 transform writes and 132 draws. The current build uses 24 grouped publications over 660 poses per frame and preserves 648 recorded signals per capture. Signals count both model and animation listeners, including the separate robe. They are not sound counts.

### Installed callback and timing evidence

The same read-only Ghidra project associates `snd_Footstep` with `140800750` inside `140802cc0`. The registration passes the actor. The two-instruction callback moves R8 to RCX and jumps to `1408057c0`. The first decompilation stopped at `140805805`. The PE exception directory gives the body as `1408057c0–140805d14` exclusive. Restoring fall-through for the free helper inside the disposable analysis recovered the remaining paths through the return at `140805d13`.

* `14004fce0` delivers animation keys before recursive Part traversal. The callback checks the area and actor state, uses the override at +3BC or queries FootstepType, and handles the +238 override. `140805902` queries the material via `1407db100` and `14084ee50`, which transform the world point into tile coordinates then call GetSurfaceMaterial. The random result at `140805985` is reduced modulo three at `14080598a–99d`. The second table lookup is at `140805a2c`. A nonempty sound gets group 17 for the controlled actor, 18 for sizes 1–3 or 16 for the remaining sizes. The one-shot call at `140805b43` uses zero height offset, delay and volume override. Surface-specific water and visual checks follow, including `1407ff990` and the material-5 call to `1407ff770`. The tested grass path does not require a splash.
* `1401d9c40` calls `1401df170`, which prepares a one-shot source, applies its group and invokes `1401df2e0` synchronously. Group settings come from `1401e1610`. The demand wrapper `1401db740` tracks outstanding ownership at +90. The play path gets wave information, checks the listener and group capacity, then uses the first matching priority in the list if interruption is enabled. New sources join at the head. The 3D route calls `1401dc0b0`, checks the demand flag and calls `1401e0050` at `1401df6d3`. The latter can prepare OpenAL buffers, sources and playback within the caller. Shutdown at `1401e1f40` stops, unbinds, deletes and releases the wave. The trace does not separate those costs.
* The installed walk clip has paired keys at 0.30 and 0.80 seconds. Speed 1.75 m/s and stride 1.6 m predict 1.09375× playback and a 457.143 ms half-cycle. Across the recordings 383 within-actor intervals averaged 456.906 ms. This supports the rate and clustering used for replay. Exact clip names and starting phases are absent from Tracy. Initial offsets of 60, 135 and 235 ms approximate the ten simultaneous walkers and two singles. Nothing resynchronizes them later.
* The rewrite forwards each key through the current owner to ModelRigs. Only the primary model additionally signals the actor animation event. The normal client can request both sounds at a paired key. The replay records signals without open-world dispatch. Dropping duplicate keys to suppress the peaks would change behavior.

The analyst can see two direct resource demands before the root Part on a subset of native visits. Across settled frames, 1,516 frames with no such pair averaged 0.419224 ms rooted animation, 60 frames with a single pair averaged 0.984273 ms and 32 frames with ten pairs averaged 5.351820 ms. The latter have 4.851379 ms of mean excess over same-frame non-pulsing peers, of which 0.319540 ms was inside the direct demand zones. The uninstrumented intervals include more than the demand call. This pattern and the disassembly support the footstep explanation. Tracy lacks per-call resource names and the evidence cannot assign every gap to a particular driver, audio call or wait.

### Fresh paired results

Each side recorded 92 settled frames with its respective pulse or signal, overlapping on only 14. The closer comparison uses exactly the same 1,438 frames with neither condition. No per-frame time estimate was subtracted. All 1,608 frames remain in the other rows. Both orders use the same stock recordings. Each cell is mean / p95 / p99 in ms.

| Scope | Native | Frozen A | Gather A | Frozen B | Gather B |
|---|---:|---:|---:|---:|---:|
| Animation, neither signal nor pulse | 0.419666 / 0.531100 / 0.660325 | 1.756489 / 6.333 / 6.560 | 0.352271 / 0.476 / 0.638 | 1.747339 / 6.335 / 6.593 | 0.342764 / 0.460 / 0.558 |
| Animation, full sample with different downstream work | 0.538469 / 0.876289 / 5.341619 | 1.782976 / 6.349 / 6.650 | 0.359537 / 0.509 / 0.700 | 1.772570 / 6.345 / 6.621 | 0.350316 / 0.482 / 0.651 |
| Rig CPU including skin | unavailable | 1.987188 / 6.521 / 6.832 | 0.445920 / 0.586 / 0.774 | 1.976201 / 6.518 / 6.797 | 0.435789 / 0.553 / 0.743 |
| Publisher | unavailable | 0.204212 / 0.236 / 0.290 | 0.086383 / 0.103 / 0.145 | 0.203631 / 0.235 / 0.277 | 0.085473 / 0.099 / 0.123 |
| Replay wall | unlike scene | 2.182642 / 6.767 / 7.102 | 0.615994 / 0.864 / 1.063 | 2.172212 / 6.778 / 7.073 | 0.621079 / 0.906 / 1.064 |

For `walknew` and `walkrev`, wall intervals of 2 ms or more fell from 331 to 0 and 326 to 3. The respective worst frames fell from 9.255 to 1.708 and 8.086 to 5.885 ms, with 0.430 and 0.507 ms inside the new rig callback. The reverse launch also included the script-side lifetime guards and empty binding fallback. The measured bounds workload is conditional in normal play.

### Normal launcher without periodic bounds

`walkplain` and `walkplainr` measure the same 1,608 walking samples without enrolling the actors for periodic bounds. The stock scopes include that work. Only the two rewrite versions are comparable here. All values are mean / p95 / p99 in ms.

| Scope | Frozen A | Gather A | Frozen B | Gather B |
|---|---:|---:|---:|---:|
| Animation | 0.419404 / 0.603 / 0.751 | 0.296158 / 0.377 / 0.564 | 0.408769 / 0.523 / 0.699 | 0.299805 / 0.415 / 0.577 |
| Publisher | 0.209304 / 0.246 / 0.325 | 0.094575 / 0.101 / 0.128 | 0.205885 / 0.223 / 0.276 | 0.095808 / 0.108 / 0.149 |
| Rig CPU | 0.628708 / 0.847 / 1.049 | 0.390733 / 0.486 / 0.676 | 0.614654 / 0.746 / 0.939 | 0.395613 / 0.533 / 0.680 |
| Replay wall | 0.807257 / 1.040 / 1.350 | 0.563693 / 0.838 / 0.995 | 0.787849 / 0.959 / 1.179 | 0.569788 / 0.841 / 1.034 |

Wall intervals at or above 2 ms fell from 3 to 0 and 3 to 1. Maxima dropped from 8.973 to 1.505 and 4.681 to 4.211 ms. The single long interval on the second candidate run had 0.417 ms in the rig callback. No world rendering, networking or complete audio pipeline was timed here.

### Confirmed normal-launcher comparison

The regular launcher selected the new gather engine with the same kernel, native skin publisher and separate Vulkan render thread. Both launcher suites passed, 9 and 20 checks respectively. The 70-file kernel manifest and linked inputs passed verification. For each replay below compare 1,440 frames per side over both orders. The large area recording remains a separate historical baseline.

| Replay and scope | Frozen mean / p95 / p99 ms | Installed mean / p95 / p99 ms | Mean change |
|---|---:|---:|---:|
| Walking CPU | 0.612576 / 0.735 / 1.023 | 0.410509 / 0.488 / 0.669 | −32.99% |
| Walking wall | 0.845387 / 1.022 / 1.411 | 0.613945 / 0.765 / 1.054 | −27.38% |
| Equipped CPU | 1.056579 / 1.222 / 1.640 | 0.658960 / 0.757 / 1.031 | −37.63% |
| Equipped wall | 1.373157 / 1.591 / 2.156 | 0.936669 / 1.069 / 1.476 | −31.79% |
| Wind CPU | 1.088672 / 1.338 / 1.626 | 0.551525 / 0.680 / 0.956 | −49.34% |
| Wind wall | 1.326669 / 1.618 / 1.908 | 0.753551 / 0.922 / 1.228 | −43.20% |

Use the same arguments as `installedfinal` with `selectedgs1/2`, `selectedge1/2` and `selectedgw1/2`. Draw counts stayed 206, 269 and 206. Walking publisher mean dropped from 0.155349 to 0.063751 ms, with animation excluding that interval at 0.346758 ms. The wind publisher dropped from 0.158815 to 0.064999 ms. The walking maximum wall time grew from 2.620 to 4.470 ms, with 0.354 ms in the rig callback. Equipped and wind maxima fell from 8.553 to 8.446 and 6.377 to 1.479 ms. Counts at or above 2 ms fell from 3 to 1, 17 to 3 and 13 to 0. These are rig replays. They do not predict complete in-game frame times.

## Attachment lifetime and equipment controls

The installed x64 executable is the same SHA-256 `3b7cb125…bec73a` as the stock controls above. Ghidra 11.3.2, project `NWN-EE-8193.37-17`, decompilations and disassembly are under the private `ghidra/` folder. Relevant paths for ordinary position/orientation bindings follow.

- `Gob::AttachToObject` at 14008C540 and `Gob::AttachToPart` at 14008C6F0 read the target world pose through slot +18 at 14008C5AE and 14008C72E before selecting the behavior. Mode 0 constructs 140053B30. Mode 3 constructs 140053D10. Modes 1 and 2 have distinct translate/rotate controls at 140055010 and 140054F40. No such inputs were used in the twelve-lantern control.
- The base constructor sets the scene, reads the pose again, sends UpdateDependentPosition, registers the attachment and retains six callback handles at +40 through +68. Teardown at 140054390 unregisters the callbacks, repairs the swapped reference index and invokes the base teardown.
- In `Gob::Animate` the call at 14004E2E7 precedes the lifetime and playback gates. `CAurBehavior::Control` at 140054AD0 visits dependencies in reverse order, calling slot +28 at 140054BB9. The full attachment control at 140054CB0 checks ownership through +228, handles loss of the target and fetches the active Part at 140054DB4 into Gob +A8 and +B4. The no-orientation control at 140054ED0 saves the current orientation, runs the full base control and restores that orientation on success. `PropagateRender` at 140056D80 can call Control(0) again before rendering. The separate `UpdateGobPosition` at 140056F90 reads both outputs and redispatches the position callback. Neither a frozen animation clock nor a cached last visible state proves that a later read can be skipped.
- `Part::GetWorld` at 14008F870 returns the local position and quaternion when ownerless. In the owned path it walks parents through +48, accumulating scaled and rotated position and premultiplied orientation, then applies owner scale, rotation and translation. The Godot equivalent reads the live world transform, extracts orientation without bone scale and applies the piece and wearer scales. This preserves the prior Godot math. Equal quaternions bit for bit between the engines have not been observed.
- The two `actor_instance.gd` builders place each PQ owner under its actor with the selected physical anchor. Actor position and yaw have already been set before construction runs its first zero-time update. The paper lantern uses ordinary mode 0 and wearer scale 1. The independent mode-3 prop path in `visual_model.gd` seeds orientation on initial binding. The internal rig rows used here do not include mode-3 world orientation under a separately rotating actor. That case remains unverified against stock.

### Independent rejection and resume checks

The candidate DLL `e8399763…49e489` retained the segment and loop checks. Removing temporary arguments and simplifying result conversion gave only 0.88% and 0.36% mean rig CPU improvement in `dboptpair` and `dboptcrowd`. Replay wall time rose by 4.66% and 1.26%. The launcher retains `f194652b…52b6f0`. Run `rig_resume_publish_check.gd` to verify 74 suspension, replacement and synchronous publication assertions. The first resumed tick includes the held pose visible at skin force.

Separate 1280×720 instrumented equipment replays use `run_rig_comparison.ps1 -Pose equipped -RenderThread separate -Timed -StagesOnly` and `rig_stage_report.py TAG`. Each arm has 1,440 measured frames, 15 actors, 35 bodies, 12 feet solvers, 36 gear rows, 12 held rows, 20 skins, 1,618 nodes and 269 draws. Body and feet are children of animation. The instrumentation adds CPU cost. Keep these measurements separate from normal replays.

The `ephase` frozen and gather runs measured 0.074053 and 0.068783 ms in the attachment stage. A typed script-only attempt using one world transform read measured 0.073579 ms in `asnap` and other stages also rose. It did not demonstrate an improvement and was removed.

### Matched held-prop workload

Run `rig_modular_held.mjs` using the same verified modular source. The generated offline module SHA-256 is `44b7eed063fe4532805cf4a21426d666aa0f66e74b37d27210ae72e03ec1f8d7`. The only additional model is an original unlit paper lantern, 30 vertices and 56 faces, with no emitter, sound, light or animation. Four separate six-second `capture_rig_stock.ps1 -Motion modular-held` captures, tags mh1 through mh4, used a fresh disposable profile each time. Export world.csv with `nwn_tracy_baseline.py`, then run `nwn_tracy_rigs.py --private-events --model-trees` with the matching world reference into checked/. Use `nwn_tracy_rig_modular.py --held stock-mh1 stock-mh2 stock-mh3 stock-mh4`. No live multiplayer traces are needed.

The four traces had 682, 681, 683 and 682 world frames. Removing 60 warmup frames per trace gives 2,488 matched frames. Every actor has 74 body, 2 head, 13 robe and 2 lantern Parts. Each of the 48 rooted Gobs has a stable owner. Robes include the body visits, heads and lanterns each revisit a body without traversing its Parts, and twelve outside revisits are separate. The analyzer verifies the interval union every frame. The inferred five-visit refresh phase agreed for all four roles on every actor. Frame counts, owner dependencies and model trees are observed directly. The Tracy labels do not encode the anchor index, shader output or world pose. The rewrite verifies lhand against the assembled body tree and the base model's live named node. Index 14 in the assembled native tree is not a raw array offset in the 56-Part base asset.

Use `run_stock_rig_pair.ps1 -Held -Bounds -ModularReceipt godot-client/.cache/rig-parity-dec16/modular-held/receipt.json` on each modular export. Reverse even-numbered captures. Run `rig_modular_report.py --held holdgx stock-mh1 stock-mh2 stock-mh3 stock-mh4`. Each replay has 144 draws, 1,248 nodes, 12 publishers, 12 hand bindings, 24 active playback owners and 1,392 transform writes per frame. No cue signals occurred. The following are fresh measurements in ms, mean / p95 / p99.

| Scope | Native | Frozen | Gather |
|---|---:|---:|---:|
| Animation with periodic bounds | 0.435347 / 0.551591 / 0.687888 | 1.840413 / 4.952 / 5.227 | 0.365445 / 0.470 / 0.608 |
| Skin publisher | Unisolated | 0.204316 / 0.236 / 0.291 | 0.084762 / 0.100 / 0.141 |
| Complete rig CPU | Unisolated | 2.044729 / 5.129 / 5.426 | 0.450207 / 0.553 / 0.731 |
| Replay wall | Different application | 2.265335 / 5.391 / 5.759 | 0.624980 / 0.825 / 1.053 |

The twelve lantern Gobs alone took 0.018469 / 0.020385 / 0.036397 ms. Their mean includes 0.004696 dependency time, 0.005758 other work before the root, 0.007792 Part traversal and 0.000222 after the root. The pre-root remainder contains more than anchor math. Do not equate that interval with a script setter or add the nested costs to animation. Including outside body revisits raises the native animation mean to 0.438863 ms. Frozen and gather frames at or above 2 ms fell from 1,001 to 1. The latter had 0.476 ms of rig CPU and 5.392 ms outside the callback. Bounds are enabled for this comparison. It cannot quantify default in-game FPS.

### C++ attachment publication

[The engine publisher](../native-render-gap/particles/engine-module-v2/rig_skin_publisher.cpp) now processes ordinary internal rows in order on the main thread and returns the first row needing script. It holds the original outer Array, re-reads the nodes and fields for each row, checks the current object generation and uses the live world transform. No transform survives the call. A visibility or custom script callback still runs in script at its original position. [ModelRigs](../../systems/model_rigs.gd) continues in the live Array without replaying the prefix. The code does not create a second playback clock, skip paused anchor changes or change the renderer cadence.

The launcher selects `Godot_native_core_e_atlas_attach_win64.exe` SHA-256 `44ee93a564d1cae30e3ae8d3577f42c125e99ff120575e9906bd9140fdfd2719` with the same DLL as gather. [The builder](build_rig_attachment_engine.py) requires a fresh attach-checked output directory, reconstructs the verified publisher and factory and preserves the leg and body methods. The previous link receipts continue to reference the previous gather sources. The executable, ten contributing inputs and the linked publisher receipts are checked by [check_rig_runtime.cjs](check_rig_runtime.cjs). The script automatically handles engines without the new method.

Run `rig_attachment_live_check.gd` with no switches for 40 checks, then with `--rig-skin-publisher=native --require-native-attachments` for 56. Coverage includes ordinary and orientation-preserving rows, wearer scale, nonuniform scale, top-level ownership, removed anchors, script and visibility callbacks, read-only fields, appending to the original Array while replacing the outer field, and nested publication. The live field, continuation and lifetime cases passed, along with the 74 resume checks. The publisher probe reported ABI 2 and a three-argument sync method. Both launcher suites passed (9 and 20 checks). Seven rendered controls agreed across 84 images and 1,225,080 baked vertex samples with zero error. The lantern set had a distinct image digest from the unheld idle set. These comparisons establish preserved rewrite output, independent of the native event-tree checks.

### Engine-only results

Run `run_rig_comparison.ps1` on the same current project for both arms, with the gather and attachment executables. Select `-Pose equipped -RenderThread separate -Timed` and add `-StagesOnly` only for the stage series. Run `rig_stage_report.py ao1p --engine-only` and repeat with ao2p. Each row below measures 1,440 rendered frames per arm. Values are ms, mean / p95 / p99.

| Profiled stage | Gather | Attachment build |
|---|---:|---:|
| Attachment A | 0.072247 / 0.084 / 0.116 | 0.036114 / 0.044 / 0.066 |
| Attachment B | 0.071735 / 0.084 / 0.105 | 0.037344 / 0.047 / 0.066 |

Three independent alternating process series disabled the detail timers. Recompute with `rig_trial_report.py ao11 ao12 ao21 ao22 ao31 ao32 --engine-only`. Each pooled arm has 4,320 measured frames per mode and the same project, live scripts, native DLL, draw counts and replay options. This isolates the new method from the earlier frozen-to-current comparison.

| Unprofiled scope | Gather | Attachment build | Mean change |
|---|---:|---:|---:|
| Headless rig CPU | 0.727397 / 0.976 / 1.267 | 0.676211 / 0.929 / 1.298 | −7.04% |
| Rendered rig CPU | 0.676894 / 0.806 / 1.037 | 0.629603 / 0.762 / 1.020 | −6.99% |
| Replay wall | 0.941863 / 1.108 / 1.412 | 0.893224 / 1.067 / 1.421 | −5.16% |

Rendered CPU maximum rose from 1.379 to 1.986 ms. Wall p99 rose 0.009 ms, headless CPU p99 rose 0.031 ms, and wall intervals at or above 2 ms rose from four to seven. The worst wall intervals were 7.250 and 5.552 ms with 0.791 and 0.583 ms in rig work. The worst headless candidate block included a 2.457 ms sample and had a 15.06% mean increase. These runs support lower mean costs and lower rendered CPU p95 and p99. They do not establish universal hitch reduction.

In the separate four-role lantern comparison `holdcpp`, capture order was reversed relative to holdgx. All 2,488 matched frames were replayed on each build. Use the same held report with this tag. Native animation is the same stock sample, counted once.

| Scope | Native | Frozen | Attachment build |
|---|---:|---:|---:|
| Animation with periodic bounds | 0.435347 / 0.551591 / 0.687888 | 1.826908 / 4.928 / 5.094 | 0.347088 / 0.444 / 0.565 |
| Skin publisher | Unisolated | 0.202580 / 0.228 / 0.281 | 0.084331 / 0.099 / 0.141 |
| Complete rig CPU | Unisolated | 2.029488 / 5.107 / 5.292 | 0.431419 / 0.521 / 0.700 |
| Replay wall | Different application | 2.241270 / 5.365 / 5.581 | 0.601794 / 0.753 / 1.014 |

Animation means for the candidate in capture order were 0.344715, 0.349641, 0.342409 and 0.351598 ms. Average animation cost was 20.27% below the rooted native interval. Even the complete rig CPU mean is smaller than that native animation-only interval in this fixture. This provides a conservative bound, without claiming an isolated native skin measurement. Wall intervals at or above 2 ms fell from 997 to three, all three under 0.461 ms of rig CPU.

### Installed attachment engine versus the frozen rewrite

The same-launcher checks in `verifyatts`, `verifyatte` and `verifyattw` used the normal rig feature settings and no forced bounds work. This is the combined result of the rig changes against the original project. It differs from the attachment-only comparison above. The measurements contain 1,440 rendered frames per side per case. Values are ms, mean / p95 / p99.

| Scope | Frozen | Installed attachment build | Mean change |
|---|---:|---:|---:|
| Walking rig CPU | 0.608983 / 0.720 / 1.005 | 0.407360 / 0.480 / 0.691 | −33.11% |
| Walking replay wall | 0.821228 / 0.982 / 1.254 | 0.612937 / 0.762 / 1.033 | −25.36% |
| Equipped rig CPU | 1.071171 / 1.266 / 1.608 | 0.620644 / 0.739 / 0.981 | −42.06% |
| Equipped replay wall | 1.369135 / 1.625 / 1.952 | 0.893579 / 1.036 / 1.391 | −34.73% |
| Wind rig CPU | 1.075836 / 1.286 / 1.574 | 0.548726 / 0.655 / 0.926 | −49.00% |
| Wind replay wall | 1.319228 / 1.576 / 1.887 | 0.762318 / 0.936 / 1.239 | −42.21% |

Draw counts stayed at 206, 269 and 206. The separate walking publisher clock went from 0.154217 to 0.063673 ms. Intervals reaching 2 ms changed from 0 to 0, 12 to 4 and 11 to 1. Wall maxima grew from 1.695 to 1.979, 3.119 to 8.691 and 3.479 to 4.027 ms. The new maxima included only 0.467, 0.580 and 0.542 ms respectively in rig work. Replay wall time also includes rendering and waits. Neither this replay nor the stock control estimates FPS for a live multiplayer session.

## Repeated character rotation inputs

The Ghidra control path on the pinned native image has no intermediate Euler representation for ordinary Part updates. `AnimateHierarchy` checks the manual marker at 14004FEBB and calls through +18 at 14004FEE1. It still descends at 14004FF8E. `MdlNode::InternalControl` at 140051C50 walks the 12-byte records at +78/+80. The quaternion branch invokes 140051530, reads the previous 16-byte field, blends via 140231CD0 at 140051DCE, then writes the four components directly at 140051DD8. ReportKeys follows at 140051E05 when tracing. `Part::GetWorld` composes live quaternions. `GatherBones` at 1400DF000 uses rigid position and orientation. The Godot grouped writer must preserve the old scale and rotation order when emulating the normal setters.

The separate `build_rig_rotation_engine.py rotation-count` executable computes the full old setter result and also counts exact repeated quaternion, previous scale and Euler order inputs. It never supplies timings. The last complete diagnostic intervals had 125,871 hits in 212,992 equipped rotations, 128,626 in 155,648 walking rotations, 100,658 in 163,840 idle and lantern rotations, and 23,197 in 69,632 golem rotations using 1,024 slots. Moving to 4,096 still left 79,670 misses in the equipped case. The selected 1,024-entry main-thread table occupies 80 KiB, stores no object reference, compares all 32 input bytes including signed zeros, and admits only finite results. Any key miss computes the exact original basis and Euler conversion. Both paths write the requested new scale, update the same dirty mask and propagate global and interpolated transform dirtiness in the existing order.

The chosen `Godot_native_core_e_atlas_rotation_win64.exe` SHA-256 is `a5f7b649c1b8c62991490e89e0b165fb39e904c17e2d785ebe3cfe60d7e24574`. The launcher checks that counting is disabled and the factory inputs match the attachment receipt. The local staged invocation used `rotation-test`. Use `rotation-checked` with the accepted [grouped writer](rig_body_batch.inc) in a fresh output directory. [Repeat checks](rig_batch_repeat_check.gd) passed on both builds with 116 publications and 110 observations, including all Euler orders, changed previous scales, sign changes, reparenting, descendant notifications and consecutive writes without a read. The seven geometry controls again matched 84 images and 1,225,080 vertex samples, including the new lantern fixture. The launcher suites passed 29 checks and the runtime selection probe confirmed the new digest.

### Engine-only measurements with constant scripts and DLL

Fresh `rotae1/2` and `rotam1/2` use `rig_trial_report.py --engine-only`. Walking also takes the same trace, cadence, signature, attachment and publisher switches as verifyatts. All values are mean / p95 / p99 in ms over 1,440 rendered frames per arm. These rows measure the incremental change from the attachment engine.

| Scope | Attachment engine | Rotation engine | Mean change |
|---|---:|---:|---:|
| Equipped CPU | 0.622401 / 0.748 / 0.993 | 0.561906 / 0.671 / 0.902 | −9.72% |
| Equipped wall | 0.879366 / 1.045 / 1.314 | 0.821082 / 0.974 / 1.348 | −6.63% |
| Walking CPU | 0.412435 / 0.518 / 0.689 | 0.396696 / 0.471 / 0.654 | −3.82% |
| Walking wall | 0.624172 / 0.820 / 1.059 | 0.598413 / 0.739 / 1.039 | −4.13% |

Equipped CPU maximum dropped from 1.242 to 1.130 ms while the wall maximum increased from 1.621 to 4.977 ms. Walking maxima fell on both boundaries. The two direct-clock runs below use `rig_stock_boundary_report.py --engine-pair --by-refresh`, tags rg1pair, rg2pair, rg1crowd and rg2crowd. The same native samples and bounds schedules are reused between process orders. Each row is ms, mean / p95 / p99. Native and replay animation exclude the separately timed rewrite skin publisher.

| Cohort | Native | Attachment A | Rotation A | Attachment B | Rotation B |
|---|---:|---:|---:|---:|---:|
| Two golems, 3,394 frames | 0.040313 / 0.049297 / 0.080508 | 0.039681 / 0.061 / 0.075 | 0.037264 / 0.058 / 0.070 | 0.039650 / 0.060 / 0.068 | 0.037626 / 0.058 / 0.066 |
| Twelve golems, 3,400 frames | 0.191080 / 0.266365 / 0.354884 | 0.160806 / 0.218 / 0.285 | 0.149591 / 0.209 / 0.274 | 0.162047 / 0.220 / 0.267 | 0.149828 / 0.208 / 0.270 |

Two-character replay wall mean changed by +1.50% and −5.38%. The first p99 rose from 0.651 to 0.926 ms and the second fell from 0.950 to 0.792. Twelve-character wall means fell from 0.639809 to 0.632348 and 0.642037 to 0.637208 ms. The two crowd p99s rose by 0.012 and 0.020 ms. The worst rotation crowd frames had 0.185 and 0.215 ms in rig CPU, against 7.483 and 7.099 ms wall.

Timing by simultaneous refresh count explains the remaining small-cohort p95 exposure. On 2,718 frames with no refresh the two-character animation means were 39.662 µs native and 34.298 / 34.722 µs in the two new replays. On the other 676 frames with both refreshing they were 42.932 and 49.192 / 49.300 µs. On twelve characters the zero- and ten-refresh means differed by 11.144 µs native and 59.291 / 58.964 µs in the rewrite. These are differences between groups of complete animation intervals. They cannot be treated as a direct clock on the sphere calculation.

## Rejected second character bounds solver

Ghidra on the same stock image confirms how often the sphere must be refreshed. After the root +D0 call at 14004E8B2, Gob::Animate increments the signed short at +188 modulo five and calls +2C8 on zero at 14004E8EE. Gob::GetMinimumSphere (14008EE60) calls the root via +F0, accounts for root translation and uses the owner scale at +2D0 for center and radius. Ordinary Part::GetMinimumSphere (14008EF40) begins empty for the tested golems, has a separate emitter branch for +92 bit 0, processes children in array order at 14008F05C, rotates through 14022AE90 using the child's +1C quaternion, adds the +10 translation, and merges child then accumulator. The magnitude at 14008F100 evaluates sqrt((x² + y²) + z²). The mesh override (14008F250) merges accumulator then mesh header. The native loop already has the local pose. The Godot implementation also checks for a removed or reparented Part and unsupported scales.

A private direct engine version passed the mixed 895-check run and the 896-check character run, including a check that the engine implementation was active. The existing extension passed 895 in each mode. The trial retained the same refresh schedule, checks and sphere merge order. Its executable SHA-256 was `026a8802dcf8b0e79e5e0fc385b9505ed1dc2b36a562f7fa200cbe2eb3fc5190`. Its sources and builder are archived locally under `.cache/rig-parity-dec16/sphere-trial`. The builder expects its original tools/native_parity location. The launcher and runtime stay on the original extension. The `--all-characters` test option remains available.

| Mean animation time in ms | Selected A | Trial A | Selected B | Trial B |
|---|---:|---:|---:|---:|
| Two golems, 3,394 frames | 0.037647 | 0.037750 | 0.038097 | 0.038355 |
| Twelve golems, 3,400 frames | 0.150104 | 0.150262 | 0.148778 | 0.150993 |

Use the same engine-pair report with tags sg1pair, sg2pair, sg1crowd and sg2crowd. On two-character frames with both refreshing the means changed from 49.283 to 47.333 and 49.725 to 47.667 µs. The gain in this group did not carry over to the full run in either order. The second implementation was removed from the active paths.

## Selected launcher versus frozen original rewrite

The selected rotation executable, live scripts and f194652b kernel were measured against the original Atlas executable, frozen scripts and f5c72f5b kernel. The tags are selectedrots, selectedrote and selectedrotw, each with suffixes 1 and 2 for the process orders. Reuse the verifyatts, verifyatte and verifyattw report arguments. The following fresh rendered replays have 1,440 measured frames per side per workload. Values are mean / p95 / p99 in ms. These are before/after rewrite comparisons. They provide no new native timing.

| Workload | Scope | Frozen | Selected | Mean change |
|---|---|---:|---:|---:|
| Walking | Rig CPU | 0.605879 / 0.688 / 0.931 | 0.396772 / 0.467 / 0.598 | −34.51% |
| Walking | Frame wall | 0.829347 / 0.942 / 1.228 | 0.604165 / 0.732 / 0.910 | −27.15% |
| Equipped | Rig CPU | 1.067503 / 1.235 / 1.613 | 0.570672 / 0.683 / 0.861 | −46.54% |
| Equipped | Frame wall | 1.359847 / 1.575 / 1.978 | 0.836658 / 1.003 / 1.276 | −38.47% |
| Wind | Rig CPU | 1.082619 / 1.324 / 1.631 | 0.538919 / 0.700 / 0.950 | −50.22% |
| Wind | Frame wall | 1.325149 / 1.601 / 1.925 | 0.749960 / 0.970 / 1.351 | −43.41% |

Walking and wind held 206 draws throughout. Equipped held 269. Walking rig CPU outside publication fell from 0.451932 to 0.332662 ms and publication fell from 0.153947 to 0.064110 ms. Wind measured 0.924329 to 0.472956 ms and 0.158290 to 0.065964 ms on those same two boundaries.

| Workload | Frozen maximum wall / corresponding rig CPU | Selected maximum wall / corresponding rig CPU | Frames ≥ 2 ms, frozen → selected |
|---|---:|---:|---:|
| Walking | 6.195 / 0.573 | 3.761 / 0.366 | 1 → 1 |
| Equipped | 2.663 / 2.018 | 4.800 / 0.528 | 12 → 2 |
| Wind | 2.388 / 2.097 | 6.769 / 0.513 | 9 → 3 |

Both equipped and wind had higher isolated wall maxima. Most of those two frames elapsed outside the measured rig callback. These clocks do not identify the source of the remaining time.

## Selected rotation build on the controlled human traces

Replays `idrot`, `walkrot` and `holdrot` compare the original and selected rewrite on the same frame IDs as the recorded human cohorts. Use `rig_modular_report.py` with the four stock-mod, stock-mw or stock-mh captures, respectively, adding `--walk` and `--held` for the latter two. Each cohort alternated process order. All have twelve primary bodies, heads and robes. The held test includes twelve paper lanterns. Periodic bounds are enabled. Counts are 132, 132 and 144 draws per rendered frame in the rewrite. The walking replay advances the measured gait at fixed lane midpoints. The shared quiet subset omits a frame if either side delivered its corresponding footstep activity, as detailed earlier. The report now calculates skin, inclusive CPU and wall percentiles on those same quiet frame indices.

Values are mean / p95 / p99 in ms. Native references reuse four stock recordings per cohort. The native interval is the union of rooted Gob visits. The comparable rewrite animation interval excludes the measured publisher on each frame.

| Cohort | Native recorded | Frozen replay | Selected replay |
|---|---:|---:|---:|
| Idle, 3,429 frames | 0.408359 / 0.524613 / 0.655223 | 1.768743 / 4.859 / 5.083 | 0.261534 / 0.351 / 0.461 |
| Walking, 1,438 shared quiet frames | 0.419666 / 0.531100 / 0.660325 | 1.751056 / 6.306 / 6.660 | 0.278092 / 0.404 / 0.529 |
| Held, 2,488 frames | 0.435347 / 0.551591 / 0.687888 | 1.891121 / 5.047 / 6.072 | 0.291254 / 0.385 / 0.509 |

| Cohort | Scope | Frozen replay | Selected replay |
|---|---|---:|---:|
| Idle | Publisher | 0.206626 / 0.238 / 0.287 | 0.088928 / 0.105 / 0.145 |
| Idle | Inclusive CPU | 1.975369 / 5.046 / 5.290 | 0.350462 / 0.432 / 0.587 |
| Idle | Frame wall | 2.170664 / 5.286 / 5.565 | 0.513518 / 0.709 / 0.946 |
| Walking, quiet | Publisher | 0.204490 / 0.239 / 0.280 | 0.086987 / 0.103 / 0.138 |
| Walking, quiet | Inclusive CPU | 1.955547 / 6.481 / 6.850 | 0.365080 / 0.474 / 0.618 |
| Walking, quiet | Frame wall | 2.149047 / 6.728 / 7.151 | 0.546321 / 0.788 / 1.004 |
| Held | Publisher | 0.211888 / 0.277 / 0.351 | 0.083504 / 0.096 / 0.133 |
| Held | Inclusive CPU | 2.103009 / 5.240 / 6.345 | 0.374758 / 0.464 / 0.626 |
| Held | Frame wall | 2.311047 / 5.497 / 6.797 | 0.545037 / 0.745 / 0.995 |

On all 1,608 walking frames, animation means were 0.538469 ms native, 1.776652 frozen and 0.285641 selected, with different footstep processing. Inclusive replay CPU changed from 1.981111 / 6.494 / 6.880 to 0.372622 / 0.523 / 0.686 ms. Wall changed from 2.174941 / 6.747 / 7.166 to 0.552537 / 0.823 / 1.003 ms. Across all frames at or above 2 ms of wall time, idle counts fell from 1,378 to 3, walking from 326 to 1 and held from 1,000 to 2. The selected maximum wall / corresponding rig CPU was 5.631 / 0.338 ms idle, 6.864 / 0.370 ms walking and 6.913 / 0.450 ms held.

### Additional private trials

* A direct table caching only the rotation of identical rigid and palette matrices passed the pose, lifetime and continuation checks. In `sm1pair`, `sm1crowd` and `smwalk` the rendered publisher means changed by −0.65%, +0.20% and −0.06%. There was no consistent saving. This code remains outside the launcher.
* A second private experiment tagged grouped writes with a one-read lookup for the deferred basis rebuild. It matched scalar setters on 206 publications and 182 observations, including order, rotation, basis and scale changes before first read. With `eu1e` and `eu2e`, equipped CPU means changed from 0.572676 to 0.535732 and 0.559615 to 0.533085 ms, wall means from 0.832983 to 0.804781 and 0.822499 to 0.788360 ms. In `eu1m` and `eu2m`, walking CPU changed from 0.397320 to 0.404899 and 0.394012 to 0.393665 ms. Walking wall changed by +0.61% and +0.35%, with CPU p99 increasing from 0.575 to 0.719 and 0.678 to 0.680 ms. This remains experimental. The expanded [deferred read test](rig_batch_repeat_check.gd) passes on the selected rotation build as well.

## Playback after a player-only clip

**Native decision.** I checked the installed image in Ghidra again. At 140052632 Gob::PlayAnimation compares the requested name with existing runs. A reusable run is removed for reinsertion at 140052788. The ordinary model searches are at 1400527A1 and 1400527BC, on +80 then +68. FindAnimation at 140050F80 searches the model's +98 array of +A0 entries, follows the supermodel at +A8 and can try the default clip. At 1400527EB–7FB a miss with no reusable run returns zero. The next request still gets its own lookup. There is no write on that branch that disables animation for the entire model. FindAnimScale at 140050ED0 traverses the supermodel chain, multiplying +CC when the clip belongs to a higher model. This check does not establish an additional scale correction for already prepared client keys.

The new run gets a clamped start, the direction-dependent initial phase and, unless flag 2 is set, an initially zero weight and the incoming transition at +94 (14005287A–886). Insert at 140051B90 puts the run in order. Ghidra's first listing lost the fallthrough of the deallocator. Reconstructing the flow in the read-only project at 140052711, 14005299F and 140052A08 recovered the removal loop. After removal through 140052B30 and the +298 callback at 140052991 the count is reread at 1400529A4. Another outgoing run is handled when the signed test at 1400529AA succeeds. The start callback follows at 1400529D2. The local corrected listing is `ghidra/140052580.fixed.asm.txt`.

**Rewrite.** [ModelRigs](../../systems/model_rigs.gd) treated a prepared clip compiler rejection like a failed model binding. A single unsupported track could keep all subsequent idle and walk requests on AnimationPlayer. The [playback owner](../../systems/native_render/creature_body_playback.gd) now distinguishes an immutable clip compiler rejection recorded in the asset library. Only that name stays on the player. Model structure, unavailable storage, invalid bind and runtime interruption still fail over for the model. A departing owner closes and drops its overlay and cue state. A later supported request seeds its live pose from the physical Parts and uses the requested start, transition and rate. A repeated player-only request leaves its cursor alone.

Before the change the first [handoff regression](rig_clip_readmission_check.gd) failed 32 of 163 checks across all four eager/lazy and mesh/emitter cases. The expanded 239 checks pass, including non-immediate blending, repeated handoffs, synchronous changes during both cue signals, no double advance, invalid bind, simulated runtime failure and teardown. The separate run oracle passed 9,955 checks over 474 cases, 1,896 frames, 1,557 applications and 1,089 authored events. That oracle uses the captured clocks with synthetic position ramps.

### Setup and steady-state timings

[The headless playback replay](rig_clip_readmission_replay.gd) uses the equipped cohort's real prepared primary bodies and clips. Each starts on a synthetic copy with extra mesh-control metadata, then switches to the installed pause1, walk or cpause1. It measures 15 primary bodies, 747 nodes and 621 tracks. Each replay delivered 294 model cues and ended with all clocks at 0.4375 s. No shipping model was shown to enter this exact combination. The experiment measures the conditional cost and does not estimate its prevalence. It excludes feet, skinning, mesh drawing and the open game. No native comparator exists for this fallback.

Each series had four pairs in alternating process order, 120 warmup steps and 1,440 samples per run at a simulation delta of 1/64 s. The old ModelRigs source SHA-256 is `ad27ab135fe9815f92cac98b3b1589e677ca16f4ee38ecd1c19c654bfdb9c5f0`. Keep that file at `.cache/rig-parity-dec16/readmission-before/model_rigs.gd`. Use the same headless flags as rig_parity_pair with `--timed` and add `--readmission-before` on arm 0. [The report](rig_clip_readmission_report.py) takes tags ad2 ad3 ad4 ad5 for the original binding and packedrun0 packedrun1 packedrun2 packedrun3 for the selected one. Both arms within a series used the same engine and DLL. Timing logs identify the ModelRigs script and workload. The engine and DLL pins were checked separately.

| Binding | Scope | Model-wide fallback | Clip-local fallback |
|---|---|---:|---:|
| Original | Mean / p95 / p99 ms | 0.256339 / 0.344 / 0.457 | 0.110314 / 0.167 / 0.281 |
| Original | Mean switch, 4 observations | 7.637750 ms | 10.757750 ms |
| Packed | Mean / p95 / p99 ms | 0.257834 / 0.348 / 0.476 | 0.110497 / 0.166 / 0.271 |
| Packed | Mean switch, 4 observations | 7.838000 ms | 8.306500 ms |

The switch includes the fresh bind and first clip preparation for all 15 models. The selected implementation spends 0.4685 ms more on that switch and saves 0.147337 ms per subsequent update on average. Maximum steady samples in the second series were 1.286 and 0.862 ms. The four handoffs are too few for a meaningful percentile comparison.

### Packed body binding

[The kernel](../../native/model_pose_storage.hpp) now accepts one 48-byte row per physical Part, with a generation-checked weak ID, rig key, parent slot and the exact native position, quaternion and scale bytes at offsets 16–47. It constructs the ordered child lists, manual ownership and fields without a dictionary and 576-byte temporary per Part. The authoritative native Part state and deferred first publication are unchanged. The original dictionary path remains selectable via `--rig-body-binding=records` and is used automatically on older kernels. Both paths accept ordinary, packed 32-bit and packed 64-bit index arrays. [Direct checks](rig_bind_check.gd) passed 169 assertions, including invalid flags, length, topology, stale ID, nonfinite seed, retry, manual release and exact pose bytes.

The selected kernel SHA-256 is `5fd234f85daa60ed72cc04eacf799d9f81582b1e368fbe121fcbc6c2998583e7` on the rotation engine. The new manifest has 70 inputs. Only model_pose_storage.hpp changed within that set. The seven geometry checks matched 84 images and 1,225,080 vertex samples. The bone oracle checked 108 matrices and 3,732 unused slots with maximum difference 0.000000238.

[The isolated bind replay](rig_bind_replay.gd) uses the same equipped setup and `--timed`. Each sample binds 15 new owners to 747 existing Parts. Measurement excludes destruction, clip lookup and updates. The four runs bindcold0–3 ran records, packed, packed, records, discarding five iterations then retaining 100 each. Mean / p95 / p99 / max fell from 3.629135 / 4.258 / 4.624 / 5.031 to 1.152065 / 1.430 / 1.598 / 1.877 ms. Both runs per method used the same DLL and playback script. Mean setup time fell 68.26%.

Separate DLL-only tests with the same scripts and rotation engine used `rig_trial_report.py --kernel-only`. Each cell is rendered mean / p95 / p99 in ms over 1,440 frames per arm. The new function runs at binding time, so a large effect on these steady intervals would be unexpected.

| Replay | Scope | f194652b | 5fd234f8 |
|---|---|---:|---:|
| bindcoste | Rig CPU | 0.564568 / 0.684 / 0.877 | 0.558019 / 0.663 / 0.871 |
| bindcoste | Frame wall | 0.824775 / 1.001 / 1.288 | 0.821992 / 0.965 / 1.276 |
| bindcostm | Rig CPU | 0.392363 / 0.480 / 0.667 | 0.391758 / 0.462 / 0.670 |
| bindcostm | Frame wall | 0.599378 / 0.757 / 1.049 | 0.589515 / 0.740 / 1.062 |

Wall maxima increased from 5.816 to 6.858 ms equipped and from 1.521 to 2.257 ms walking. Headless mean CPU rose 0.63% and 0.21%, respectively. Neither these timings nor the separate re-entry benchmark establish a live FPS change.

## Launcher verification with packed binding

All new measurements below use engine a5f7b649 and DLL 5fd234f8 against the frozen original engine, kernel and script set. Native columns reuse the saved offline NWN:EE controls. Each timing cell is mean / p95 / p99 in ms. Each cohort below has four native recordings and uses their frame IDs in alternating build order. Animation is the rooted native Gob interval or rewrite CPU excluding the measured skin publisher on each frame. Replays include periodic bounds refresh. The golem pair still costs 0.012703 ms more at p95 than the recorded native interval. Its mean meets the target. No native skin timing is inferred.

| Report tag | Frames | Native animation | Original animation | Selected animation |
|---|---:|---:|---:|---:|
| fullpackpair | 3,394 | 0.040313 / 0.049297 / 0.080508 | 0.168115 / 0.622 / 0.666 | 0.040716 / 0.062 / 0.076 |
| fullpackcrowd | 3,400 | 0.191080 / 0.266365 / 0.354884 | 0.924073 / 3.067 / 3.324 | 0.163854 / 0.228 / 0.325 |
| idrotpacked | 3,429 | 0.408359 / 0.524613 / 0.655223 | 1.767536 / 4.848 / 5.100 | 0.268390 / 0.366 / 0.484 |
| walkrotpacked, quiet | 1,438 | 0.419666 / 0.531100 / 0.660325 | 1.764561 / 6.319 / 6.551 | 0.281647 / 0.404 / 0.525 |
| holdrotpacked | 2,488 | 0.435347 / 0.551591 / 0.687888 | 1.825014 / 4.906 / 5.129 | 0.290783 / 0.381 / 0.494 |

| Cohort | Original rig including skin | Selected rig including skin | Original frame | Selected frame |
|---|---:|---:|---:|---:|
| Two golems | 0.185356 / 0.637 / 0.684 | 0.049034 / 0.070 / 0.089 | 0.388711 / 0.788 / 0.867 | 0.282969 / 0.487 / 0.610 |
| Twelve golems | 1.022364 / 3.163 / 3.435 | 0.205768 / 0.270 / 0.385 | 1.569567 / 3.865 / 4.190 | 0.666449 / 0.951 / 1.194 |
| Twelve idle | 1.974107 / 5.026 / 5.288 | 0.358534 / 0.448 / 0.602 | 2.170606 / 5.275 / 5.556 | 0.533285 / 0.779 / 0.995 |
| Twelve walking, quiet | 1.971321 / 6.496 / 6.739 | 0.369480 / 0.495 / 0.641 | 2.166330 / 6.740 / 7.022 | 0.556479 / 0.881 / 1.061 |
| Twelve holding lanterns | 2.027918 / 5.089 / 5.331 | 0.374207 / 0.454 / 0.606 | 2.224733 / 5.329 / 5.614 | 0.548172 / 0.854 / 1.030 |

Draw counts were 64, 384, 132, 132 and 144 respectively. Across all 1,608 walking frames including the differently processed footstep activity, animation means were 0.538469 recorded, 1.789114 original and 0.289494 selected. Replay wall went from 2.191226 / 6.759 / 7.108 to 0.562674 / 0.885 / 1.067 ms. In cohort order, counts at or above 2 ms fell from 0, 702, 1,377, 331 and 997 to 0, 3, 1, 1 and 0. Maximum twelve-golem frame time rose from 6.092 to 7.930 ms, of which the new rig took 0.167 ms. These replays have no measured GPU completion boundary.

### Separate mixed-character replays

These rendered comparisons cover 1,440 frames per arm per row. Use the same rig_trial_report flags as the rotation tests, with two runs per tag. The 15-body equipped fixture is synthetic. The other two use twelve captured hierarchies and the recorded update cadence. CPU includes the publisher.

| Series | CPU original | CPU selected | Wall original | Wall selected |
|---|---:|---:|---:|---:|
| packedverifys, walking | 0.615567 / 0.721 / 1.022 | 0.436697 / 0.618 / 0.882 | 0.842666 / 0.985 / 1.380 | 0.665471 / 0.990 / 1.333 |
| packedtails, walking repeat | 0.594037 / 0.680 / 0.883 | 0.412865 / 0.535 / 0.673 | 0.805484 / 0.921 / 1.159 | 0.623421 / 0.817 / 1.040 |
| packedverifye, equipped | 1.082615 / 1.307 / 1.596 | 0.576337 / 0.718 / 0.950 | 1.403889 / 1.696 / 1.994 | 0.848000 / 1.040 / 1.409 |
| packedverifyw, wind | 1.098138 / 1.378 / 1.682 | 0.532272 / 0.632 / 0.872 | 1.369715 / 1.714 / 2.118 | 0.738640 / 0.882 / 1.214 |

Walking wall p95 rose 0.005 ms on the first pair of runs and fell 0.104 ms on the repeat. The selected build had 3 and 1 frames above 2 ms, versus zero for both controls. The worst frames were 3.666 and 4.295 ms with rig CPU of 0.421 and 0.497 ms respectively. The remainder is unattributed. Equipped and wind frames at or above 2 ms fell from 14 to 1 and 21 to 0. The draw counts remained 206 for walking and wind and 269 equipped.

## Binary body clip preparation

The selected DLL ccf63c57943425359324c8621e7b75ed038a85b78570fc7d6b6444e41522ba70 adds [model_body_prepare](../../native/model_body_plan.hpp). The engine remains a5f7b649. The launcher verified all 71 build inputs, the manifest and class capabilities. The launcher tests passed 29 checks, the installed headless run passed 25 suites, and the graphics probe observed a separate Vulkan render thread.

**Ghidra correspondence.** I inspected the hash-matched installed image again. The lookup at 140050F80 returns an existing Animation. Gob::Animate calls AnimateHierarchy at 14004E858. The walker 14004FE90 follows physical children, matching physical +30 to a child animation node's +34, even when manual ownership at +60 skips a parent's own control. MdlNode::InternalControl at 140051C50 steps through +78 records in 12-byte increments to the +80 count. The low nibble of byte A selects float, vector or quaternion. It calls GetVectorValue at 140051D2C. GetQuaternionValue at 140051530 reads the count, time and value word offsets at +4, +6 and +8 and obtains the binary32 key pool from node +88. Equal times stop the scan. A quaternion in the pool is XYZW and the destination starts with W.

The previous body compiler allocated a temporary dictionary hierarchy, looped over keys in script and submitted it to the general tree parser on each first clip. This work has no counterpart in native PlayAnimation. The direct compiler reads the admitted typed pools and emits the same immutable tables through Builder.publish. It keeps sparse routing ancestors, preorder node numbering, per-node authored controller order and postorder child lists. It does not merge distinct pools. Temporary references end before the compiler returns. The library owns the result and Plan.live only holds weak references. There is no cross-model cache keyed by a name. Mixed, eager, separate-time, Bezier, ASCII and nonstandard sources still use the prior checks and errors. The old compiler is selectable with `--rig-clip-compiler=records`.

The [differential check](rig_compile_check.gd) passed 336 checks across 57 direct plans, four successful generic fallbacks, 15 rejections and an event-only clip. Before the separate position-scale correction, seven visual fixtures matched exactly on 84 images and 1,225,080 baked vertices. The 240-frame body replay had zero observed pose error, with 1,618 nodes, 1,300 bones, 36 gear bindings, 2,400 leg corrections, 176 cues and 2,880 skin publications per arm.

### First playback versus settled cost

[rig_compile_replay.gd](rig_compile_replay.gd) under the headless equipped replay flags with `--timed` builds 15 plans from 747 Parts, 606 quaternion and 15 position tracks, 3,687 rows total. Asset decoding, owner binding, event indexing and release are outside the clock. Each process discarded five samples then retained 50, with records, direct, direct, records order (compilecold0–3). The SHA-256 across all 15 blobs was 2ed63a333907a902a752e0544e0ee10697dbe490da62e4fa8478153936421315 in both modes. These are repeated first preparations with available input data, not a disk load measurement.

| Headless scope | Prior mean / p95 / p99 / max ms | Direct mean / p95 / p99 / max ms |
|---|---:|---:|
| Preparation only, 100 samples per arm | 5.202030 / 5.520 / 5.586 / 6.416 | 0.822800 / 0.981 / 1.071 / 1.085 |
| Re-entry update, 5,760 per arm | 0.255931 / 0.341 / 0.470 / 0.758 | 0.110036 / 0.162 / 0.262 / 0.877 |

Preparation time fell 84.18%. The second row uses compad0–3 in the readmission report and compares the old model-wide fallback against clip-local recovery on the new build. Its 15-body switch mean fell from 8.0735 to 3.3320 ms across four pairs. Original individual switch times were 7.912, 8.675, 8.346 and 7.361. Recovery took 3.505, 3.152, 3.386 and 3.285. This conditional benchmark starts from the synthetic unsupported clip described earlier. Both sides produced 294 cues and a final clock of 0.4375 s. There is no frequency estimate for this case.

For steady intervals, cmpcoste, cmpagaine and cmpcostm used the production script in each respective project (side 1 in both logs), the same engine and 1,440 samples per arm. Only the compiler and its associated script changes differ between projects. The private copy of systems is independent. Use the paired report's load and check_publication, then compare (0,1) and (1,1). Each row contains mean / p95 / p99 in ms.

| Replay | Scope | 5fd234f8 | ccf63c57 |
|---|---|---:|---:|
| Equipped | Rendered rig CPU | 0.552116 / 0.641 / 0.850 | 0.562460 / 0.672 / 0.863 |
| Equipped | Wall | 0.796699 / 0.914 / 1.228 | 0.833131 / 0.967 / 1.300 |
| Equipped repeat | Rendered rig CPU | 0.554461 / 0.662 / 0.869 | 0.553991 / 0.653 / 0.832 |
| Equipped repeat | Wall | 0.811230 / 0.962 / 1.231 | 0.810701 / 0.938 / 1.249 |
| Walking | Rendered rig CPU | 0.390224 / 0.466 / 0.701 | 0.392506 / 0.477 / 0.651 |
| Walking | Wall | 0.590458 / 0.723 / 1.039 | 0.590165 / 0.737 / 0.978 |

Equipped headless CPU rose 2.88% and 2.58%. Its p99 rose from 1.009 to 1.110 and 0.979 to 1.159 ms. Walking headless means changed from 0.373894 to 0.373842 ms. In the three rows of wall comparisons the maxima rose from 2.691 to 9.123, 6.112 to 6.591 and 1.504 to 3.390 ms. Corresponding CPU on the new longest frames was 0.513, 0.516 and 0.461 ms. The selected build had 2, 4 and 1 frames at or above 2 ms versus 1, 1 and 0. The reason to keep the compiler is its measured preparation saving. The results give no evidence of a reduction in steady frame time from compilation alone.

### Native sample availability

The [Tracy reader](nwn_tracy_rigs.py) now checks the header period and both lists after each thread's message references. Older caches label sampling unknown. I re-read all 20 unmodified offline captures (28,921,822 CPU zones) and the original area capture (9,998,267 CPU zones, SHA-256 fe07c4c677f787d8718efc6456e874a663993a5cdc8df2a1c3a4540f4ed8a64f). Each had three threads, a zero sampling period and zero records of both kinds on each thread. The private result is stock-sampling-dec16.json. Run the reader on the source .tracy file, using a new output directory. Nine parser tests passed. The zone timings remain available. Without sampled stacks or a dedicated zone the captured draw interval cannot separate native bone gathering from materials and draw submission.

## Inherited playback scale on the installed launcher

### Native arithmetic

I reviewed the code and instructions in Ghidra for the same verified nwmain.exe (SHA-256 3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a). Gob::PlayAnimation at 0x14005288F–0x1400528A1 calls FindAnimScale (0x140050ED0) and stores the result on the run at +0x20. Lookup checks the current model's animation table (+0x98, count +0xA0), then walks the parent link (+0xA8). Each unsuccessful child contributes its +0xCC factor via MULSS at 0x140050F66. The first model owning the animation contributes no factor. A local override therefore terminates the search even when a parent defines the same clip.

Gob::Animate at 0x14004E7FF/804 copies the run value to 0x14128E218 for the evaluation through 0x14004E858. MdlNode::InternalControl (0x140051C50) calls GetVectorValue (0x140051750) at 0x140051D2C. Only the displacement at +0x10 receives that factor (0x140051807, 0x14005182F). Linear interpolation adds before scaling (ADDSS at 0x140051A81/AAC/AB5, MULSS at 0x140051AB0/ABA/AC2). The Bezier path likewise evaluates at 0x140051992 then multiplies at 0x1400519B0–9B9 before the weighted blend.

Previously the rewrite scaled position keys during preparation, accumulating inherited factors from the parent side in double precision, and passed 1 to the body sampler. The native sampler in model_control.hpp already applies the factor after interpolation. The change retains the original key pools, composes body_scale_chain child first, rounds each step to binary32 and hands the resolved factor to the run, including its retained loop. The detached track shell keeps shared input immutable. Expanded or mixed position tracks keep the previous baked path because there is no lossless inverse. AnimationPlayer still uses those baked keys. Named, prepared, shared, disk and preview identities include the new storage revision for affected assets. Stale inherited assets cannot populate a shared actor cache under the new identity.

### Distinguishing checks

* rig_inherited_scale_check.gd passed 135 checks including concurrent borrowers, three levels (0.66, 1.03, 1.25), nearer overrides, reverse, overlay, zero scale, current alias and retained playback. At the midpoint of 0.7 and 2.1 the two-level X result is 3f73a3ed. Old keys gave 3f73a3eb. Correcting only the factor order gave 3f73a3ec.
* rig_scale_cache_check.gd passed 32 checks with stale disk entries in both admission orders. The shared preparation suite passed 85 checks. The compiler suite passed 336. The clock oracle passed 9,955 checks across 474 cases.
* rig_native_scale_pair.gd compares the record compiler without retained loops against the direct compiler with retained loops. Both use native order. Both matched the independent interpolation calculation from installed source pools on all 2,160 sampled components per arm, with 12 nonunit primaries. 843 components per arm distinguished the old key order. Over 240 replay frames they matched exactly on 1,618 nodes, 1,300 bones, 36 gear items, 2,400 leg corrections, 176 cues and 2,880 skin publications per side. The seven rendered fixtures matched on all 84 images and 1,225,080 vertex samples. These compare rewrite paths. They do not establish pixel identity with stock NWN.
* The strict frozen equipped comparison intentionally still fails image equality under corrected arithmetic. The diagnostic option --pixel-deltas counted 53 of 11,059,200 pixels across two of 12 images, at most one byte level per channel. Maximum vertex distance was 0.00000035886748 and maximum pose component difference over 240 frames was 0.000003517. --rig-inherited-scale=keys restored the exact old poses, vertices and images. The acceptance receipt retains the legacy digests alongside the new ones. Both path checks passed on a fresh launch using rotation engine a5f7b649 and kernel ccf63c57.

### Cost of the scale correction

Private copies clip-compiler and scale-compiler used the same engine and kernel. Compare the selected side of each copy. Each arm had 1,440 frames. All timing triples are mean / p95 / p99 in ms.

| Scene | Scope | Keys | Run |
|---|---|---:|---:|
| 15 equipped, 269 draws | Rig CPU | 0.573723 / 0.683 / 0.977 | 0.572380 / 0.678 / 0.961 |
| 15 equipped | Wall | 0.850487 / 0.999 / 1.395 | 0.839599 / 0.988 / 1.339 |
| 15 equipped | Headless CPU | 0.618346 / 0.861 / 1.126 | 0.621450 / 0.850 / 1.136 |
| 12 walking, 206 draws | Rig CPU | 0.393684 / 0.467 / 0.662 | 0.389917 / 0.467 / 0.629 |
| 12 walking | Wall | 0.598226 / 0.727 / 0.998 | 0.584405 / 0.709 / 0.936 |
| 12 walking | Headless CPU | 0.382390 / 0.610 / 0.783 | 0.369869 / 0.521 / 0.693 |

Equipped maximum wall time fell from 7.615 to 4.291 ms with four versus one frames at or above 2 ms. Walking maximum fell from 2.580 to 1.125 ms with one versus zero such frames. I count this as a parity correction with approximately neutral steady cost. The two private prefixes are scalecoste and scalecostm.

The updated rig_compile_replay.gd verifies both the old key digest and the selected compiler path. Four alternating 100-sample batches (scaledabba0–3, records/direct/direct/records) prepared the same 15 bodies, 621 tracks and 3,687 rows. Digest 6872da6afaa7e71fe4d6f189f37e8cdc362ecde70926677a4f68b4acb683fc9d matched. Mean / p95 / p99 / max preparation was 5.44428 / 6.306 / 8.901 / 10.191 ms for records and 0.92324 / 1.177 / 1.340 / 1.654 ms for direct, an 83.04% reduction in mean preparation. This is one batch of clip builds and must stay separate from settled frame savings. An earlier all-direct launch was discarded.

### Final installed replay against saved retail traces

Engine a5f7b649 and kernel ccf63c57 ran after fresh launcher verification. The frozen rewrite used f5c72f5b. The new logs are idonativeorder, walkonativeorder, heldonativeorder and nativeorder. The native column is from the saved unmodified Tracy recordings. The other columns are fresh. Animation compares the rooted Gob span to rewrite animation with publication split out. Skin is the extra rewrite CPU span and is already part of wall time. Wall is the entire replay frame, excluding unrelated live game work. Each triple gives mean / p95 / p99 in ms.

| Workload | Frames | Saved retail animation | Frozen animation | Selected animation | Selected skin | Frozen wall | Selected wall |
|---|---:|---|---|---|---|---|---|
| 12 idle | 3429 | .408359 / .524613 / .655223 | 1.779065 / 4.849 / 5.102 | .268383 / .364 / .497 | .089491 / .106 / .148 | 2.199335 / 5.294 / 5.637 | .531510 / .763 / .995 |
| 12 walk, matched quiet | 1438 | .419666 / .531100 / .660325 | 1.784875 / 6.362 / 6.966 | .281910 / .405 / .533 | .087371 / .104 / .152 | 2.202946 / 6.812 / 7.564 | .552218 / .832 / 1.045 |
| 12 held lantern | 2488 | .435347 / .551591 / .687888 | 1.828933 / 4.906 / 5.106 | .295032 / .386 / .536 | .084279 / .098 / .153 | 2.233887 / 5.330 / 5.607 | .547988 / .730 / .990 |
| Two golems | 3394 | .040313 / .049297 / .080508 | .172813 / .632 / .685 | .043120 / .064 / .085 | .008552 / .010 / .012 | .421676 / .835 / 1.077 | .333334 / .612 / 1.007 |
| 12 golems | 3400 | .191080 / .266365 / .354884 | .915984 / 3.047 / 3.247 | .161755 / .222 / .293 | .041859 / .050 / .071 | 1.549696 / 3.811 / 4.096 | .653948 / .892 / 1.154 |

For walking, 1,438 of 1,608 frames had neither native demand pairs nor replay signals. Including events, the three animation means are .538469 / 1.807751 / .289474 ms. The event consumers differ and the actor positions are fixed. The quiet comparison is the defensible one. Even the two-golem mean is within 110% of retail (106.96%) but its p95 exceeds retail by .014703 ms. The installed two-golem maximum wall time rose from 1.720 to 3.049 ms, with .056 ms of rig CPU, and the crowd maximum rose from 7.653 to 8.254 ms, with .244 ms of rig CPU. Frames at or above 2 ms went from 0 to 2 and 698 to 1 respectively. Idle, all walking and held counts fell from 1,379, 337 and 997 to 3, 0 and 1. No selected rig CPU sample in any of those five cohorts reached 2 ms. The remaining long waits have no direct CPU or GPU attribution.

### Mixed workloads on the same installation

The ordervfys, ordervfye and ordervfyw pairs used two alternating launches and 1,440 measured frames per arm per row, with 206, 269 and 206 draws throughout. These are frozen versus selected rewrite measurements only. Triples give mean / p95 / p99 in ms.

| Scene | Frozen rig CPU | Selected rig CPU | Frozen wall | Selected wall |
|---|---|---|---|---|
| Walking 12 | .617078 / .743 / 1.066 | .399705 / .481 / .642 | .852166 / 1.031 / 1.379 | .604388 / .753 / .990 |
| Equipped 15 | 1.070017 / 1.249 / 1.618 | .569098 / .683 / .959 | 1.378591 / 1.613 / 2.074 | .828976 / .986 / 1.422 |
| Walking 12 with wind | 1.086526 / 1.342 / 1.635 | .539772 / .658 / .891 | 1.323997 / 1.613 / 1.947 | .756639 / .941 / 1.206 |

Mean rig CPU fell 35.23%, 46.81% and 50.32%. Corresponding mean wall reductions were 29.08%, 39.87% and 42.85%. Maximum wall times went from 1.717 to 1.336, 9.248 to 1.908 and 2.658 to 2.850 ms. Frames at or above 2 ms went from 0 to 0, 20 to 0 and 10 to 1. The selected wind outlier had .579 ms of rig CPU. Headless CPU means went from .587638 to .377474, 1.151385 to .630559 and 1.062104 to .505114 ms. Rendered publication in the two split rows fell from .155056 to .064543 and .158278 to .065876 ms. Those are components of the same rig CPU measured above.

## Private fused skeleton setter trial

[Builder](build_rig_palette_engine.py) and [trial](rig_palette_submit.inc) replace two translation units in a private link of the rotation engine. Run the builder using the pinned Python with -B. Engine c8c40087a9c19803013cc65f8e94ffea049ea2aaa10c59a7ae23d231b734a33e accepts --rig-palette=scalar and --rig-palette-proof. It offers up to 64 resolved slot transforms to Skeleton3D and performs one dirty pass, retaining the ordinary force boundary and leaving the unweighted bone untouched. Reentry, queued objects, dirty hierarchy order, out-of-tree objects, unsupported widths and editor saving keep the original setters. This engine remains private.

[Palette check](rig_palette_check.gd) passed 1,245 assertions in each mode. Proof showed 64 versus zero bulk slots. The lifetime, callback, continuation and attachment checks passed. All seven geometry checks passed, including 12/12 equipped images and 313,920 vertices with the installed digest.

Run the same project and kernel in both arms using the installed and private engine paths, then rig_trial_report.py with --engine-only. Each arm includes 1,440 measured frames across two orders. Mean / p95 / p99 in ms.

| Replay | Scope | Installed | Private |
|---|---|---|---|
| palettem | Rendered publish | .065120 / .076 / .089 | .062928 / .069 / .081 |
| palettem | Rendered rig CPU | .408130 / .532 / .642 | .396003 / .473 / .549 |
| palettem | Wall | .621649 / .820 / 1.026 | .608961 / .737 / .955 |
| palettee | Rendered rig CPU | .562031 / .676 / .904 | .567380 / .673 / .885 |
| palettee | Wall | .819863 / .969 / 1.323 | .834542 / .968 / 1.271 |

Walking saved .002192 ms on the affected publication stage, while work outside publication also became faster. Equipped CPU increased .95%, wall increased 1.79% and maximum wall rose from 3.776 to 4.847 ms. Walking headless maximum increased from .981 to 1.645 ms. The evidence does not support making the extra engine change the default.

## Ordinary creature requests with a tail or wings

### Retail code

Ghidra read-only review on the verified 3b7cb125 build recovered the TW vtable at 0x140E74980. Its +0x18 slot loads attachments, +0x80 plays the ordinary animation, +0x88 plays on a selected child, +0xB8 tears down a selected child and +0xC0 clears the group.

* Constructor stores at 0x140998B89–B97 clear the attachment pointers. Load at 0x140999090 creates tail, wings and cloak. NewCAurObject calls 0x14099930C and 0x14099939D store the first two at +0x1F0 and +0x1F8. The selector pairs are explicit at 0x14099A659/65E (FD = 253, tail) and 0x14099A6CF/6D4 (FC = 252, wings). Independent checks at 0x140999524/52D and 0x1409995D2/5DB agree. Body reload reattaches children before returning. The loader doesn't issue a play request. NewCAurObject builds the instance tree at 0x140093645 after the Gob constructor at 0x140093606 initializes an empty run list. The constructor clears +0xE8/+0xE0 at 0x140086A77/6A7E. CreateReferenceObjects (0x14008DB90) recursively creates and attaches referenced objects. The factory's +0x298 call sends _EmitterTarget through DoEvent (0x140050D50), and +0x2C0/+0x2C8 are box and sphere initialization (0x14008EA70 / 0x14008EE60). The +0x98 attachment call resolves to AttachToObject at 0x14008C540. None is an unconditional start of the default animation.
* Parts calls the head/wield adjustor at 0x14099FB93, which jumps to 0x14099CC20 at 0x14099DFCF. The original input rate saved into XMM9 at 0x14099F903 is restored at 0x14099FB8B. After the eligible held-item calls, Wield calls TW at 0x14099CE90. TW resolves the animation at 0x14099A33C. An exact zero rate becomes 1 at 0x14099A343–34A. It attempts the tail at 0x14099A390, retrying default at 0x14099A3B4 only on failure. It then independently attempts the wings at 0x14099A3E5 and retries at 0x14099A409. The same start, flags and incoming rate apply. The call into the primary at 0x14099A41E follows both. The earlier garment exclusions and reverse sign adjustment do not apply to these two players.
* Gob::PlayAnimation at 0x140052580 can first reuse an existing run. With no reusable run it searches +0x80 then +0x68 at 0x140052792–7C5. FindAnimation (0x140050F80) checks each level before its terminal default. Ordinary TW can retry a nearer default explicitly. With no match the no-run branch returns zero before assigning a new run, leaving other animations intact. The distinct scope-only route (0x14099A460) dispatches one child at 0x14099A515/579/5D2, retrying at 0x14099A5F8. The patch concerns ordinary body requests only. Single and group teardown detach, release and null the corresponding pointers at 0x14099AC60 and 0x14099AD60.

### Rewrite and scope

The live world observes a base animation even when an actor stands still. CombatAnimation.base_frame asks has_current_playback whether dispatch would change anything. Previously a missing follower always returned false even though set_playback left it alone. That repeated the entire request, including the body and robe, every world tick. The ordinary replay sets the base once and therefore could not expose this.

The selected path dispatches tail, then wing, after held items and before the primary. The query recognizes a running default or an already diagnosed miss only while the live name, deferred and indexed lookups still permit it. The miss marker lives on the individual model. An empty lazy library stays silent. New named clips override defaults immediately, even without a base or rate change. A stopped or externally edited active player still fails the query. Unrelated scopes retain their existing behavior.

[Parts dispatch](rig_parts_dispatch.gd) passed 160 checks including reverse installation order, garment exclusions, zero and signed speeds, fallback, retained runs and later admission. [Live follower check](rig_follower_live_check.gd) passed 54 checks per side, 146 with timing. Eleven identical observations went from eleven complete dispatches to one for materialized, indexed and deferred libraries. Both arms produced 0.1562400013 seconds on the primary and garment, 0.15625 on the independent player, serials 1/1/1 and pulse then echo. The two final playback state digests were identical between builds for both workloads.

### Measured live observation path

Run rig_follower_live_check.gd with --rig-follower-timing --rig-follower-raw on each project. Use --rig-follower-check=legacy on the previous tree and --rig-follower-check=selected --rig-follower-default on the updated tree. The switches select the expected behavior, while the code comes from --path. These are isolated CPU measurements. The fixture advances 15 lightweight body, robe and independent follower groups with no draw, feet or skin stage. A request every frame either misses both follower clips or finds the named one. The test deliberately makes all 15 actors take the same route. Neither the distribution nor the savings can be assigned to an arbitrary game session.

Both batches ran 120 warm-up and 1,440 measured steps per launch. Each row combines four launches per arm, 5,760 steps and 86,400 base observations. fclip used ABBABAAB and frev used BAABABBA. A was 0f514d2c and B was 16f26f2e. All figures are mean / p95 / p99 / maximum in ms. The base observation is inside the combined time.

| Batch | Scope | Previous | Selected |
|---|---|---|---|
| fclip | Double miss, base | 1.011972 / 1.305 / 1.600 / 4.150 | .134651 / .191 / .357 / 1.531 |
| fclip | Double miss, combined | 1.145312 / 1.487 / 1.838 / 4.367 | .254996 / .414 / .626 / 1.855 |
| frev | Double miss, base | 1.002866 / 1.281 / 1.530 / 5.212 | .131977 / .182 / .300 / .657 |
| frev | Double miss, combined | 1.134559 / 1.457 / 1.753 / 5.677 | .249424 / .403 / .559 / 1.847 |
| fclip | Named, combined | .256436 / .406 / .558 / .979 | .253345 / .417 / .576 / 1.297 |
| frev | Named, combined | .256693 / .410 / .569 / 1.042 | .249157 / .400 / .568 / 4.156 |

The combined double-miss cost dropped 77.74% and 78.02%. Matched requests stayed close. Their p99 moved up .018 ms and then down .001 ms. The 4.156 ms maximum remains an outlier. All selected launches reached the same final state digests as their controls. The first private experiment (flive, 3a148758) also removed redundant dispatch but cost .267748 ms combined on the miss path, with matched p99 of .643 ms. The selected version removes temporary empty dictionaries and unnecessary duplicate lookups.

### Installed resources

[Asset census](rig_follower_assets.gd) reads wingmodel and tailmodel through the installed catalog. It prepared 26 distinct c_wing models, 14 c_tail models and c_nulltail from the selected rows. These are deliberately narrow name filters. Other nonempty rows (11 in wingmodel, 473 in tailmodel) are excluded. Every selected projection had clips. For pause1, 15 wings matched by name and 11 resolved to default. All selected tails matched. All 41 supplied walk and run. For cpause1, cwalk and crun, 29 had neither the name nor default. The remaining 12 had default. These are lookup possibilities, with unknown frequency. The five c_nulltail attachments in the earlier 12-body selection have 170 projected clips including two tracks each on pause1, walk, run and default. Those attachments do not establish a double miss on ordinary idle or walking.

### Eleven installed wing models

The 11 wings that need a fallback on pause1 were actually installed on pmh0 through AssetService and ActorInstance in [rig_follower_installed.gd](rig_follower_installed.gd). The installed source digest was 37cb14f9ca173be147246e11207b208914768b10ca1f5ec81552a59d55b6fa13. The fixture has 616 body Parts and 154 wing Parts. This is CPU work for a chosen workload in a headless client. It includes physical rig and player updates and excludes rendering. The ordinary walking control selects named clips on every model.

Before the fix, all 11 idle wings were stopped. Afterward all 11 advanced default. In a separate perturbation test 0/88 authored channels were restored before and 88/88 after. Walking restored 110/110 in both builds. The body poses, serials and phases matched exactly on both requests. Idle delivered no cues, walking delivered the same 44 in order. Walking wing transforms also matched. Idle wing state is intentionally different. The native call order and clip choice come from Ghidra, while the measured times below compare the two rewrite builds.

Run the same --rig-follower-check selection as above, with --install pointing at the local installation, --rig-skin-publisher=native, --skeleton-force-pass=once and --rig-follower-timing. Each invocation checks 64 steps per request, then creates fresh actors for 120 warm-up and 720 measured steps per request. Pass the log files in launch order to [rig_follower_report.py](rig_follower_report.py). It validates source identity, count, output and raw timings. It also accepts the synthetic live trial files in a separate invocation. The records iwlive and iwrev use the same two orders as fclip and frev.

| Installed actors, 5,760 steps per arm | Previous mean / p95 / p99 / max in ms | Selected mean / p95 / p99 / max in ms |
|---|---|---|
| Idle request | .463523 / .627 / .781 / 1.873 | .093236 / .134 / .223 / 1.291 |
| Idle including rig | .661993 / .884 / 1.072 / 2.637 | .340554 / .474 / .635 / 1.916 |
| Walk request | .092203 / .128 / .214 / .399 | .088173 / .125 / .224 / .609 |
| Walk including rig | .368743 / .533 / .686 / 1.146 | .361283 / .524 / .695 / 1.356 |

Idle combined means improved by 48.59% and 48.52% in the two orders. The pooled reduction was 48.56% even with all 11 extra wing clocks advancing and the 88 tracks now active. Walking combined mean fell 2.02%, while p99 increased .009 ms and maximum increased .210 ms. The selection step is part of the combined measurement. The working tree uses model_rigs.gd 16f26f2e. It passed 5,966 assertions across the 11 JSON reports plus 16 playback reuse assertions and the separate rig checks.

### Unselected script experiment

A separate candidate (40558961) reduced the size of the GDScript update function and iterated a singleton dictionary without allocating keys. It passed [169 mutation and reentry checks](rig_single_update_check.gd) against the installed file. rig_stock_boundary_report.py --rigs-pair --by-refresh verifies paired source hashes and split timing. On the small golem pair in suprobe and surev the mean animation CPU changed .040088 → .040060 and .039404 → .037955 ms. However, frame p99 changed .858 → .945 and .623 → .980 ms. The crowd animation means changed .158484 → .152521 and .153263 → .149977 ms. The change stays outside the launcher due to the small-pair frame regressions.

On the 2,718 pair frames without refresh the installed animation means were .037134 and .036611 ms versus .039662 ms in the saved native captures. On the 676 frames refreshing both actors they were .051967 and .050635 ms versus .042932 ms native. Corresponding p95 was .066 and .064 ms versus .052293 ms. This split identifies a remaining disparity even when the overall mean qualifies.

## Follow-up hierarchy trial for periodic bounds

The Ghidra instruction at 0x14004E8B8 starts from the current Gob root at +D0. The counter at +188 advances modulo five. The zero branch calls +2C8 at 0x14004E8EE. The resolved GetMinimumSphere function (0x14008EE60) walks the live child array (+38, count +40, 0x14008EF40) in its existing order. The child rotation at +1C goes through 0x14022AE90 before the position at +10 is added. The mesh merge follows at 0x14008F250. The engine needs each current local transform on the refresh frame.

The [private trial builder](build_rig_tree_bounds_engine.py) tests a live child slot with object identity and parent validation for hierarchies up to 256 parts. Misses keep the usual lookup. The temporary table expires at return. The cadence, transform getters, merge order and geometry arithmetic remain unchanged. Use a separate project with the optional NwnRigCharacterBounds selector for both engines. The production engine falls through to NwnRigBounds. The measured test engine was e2e64a451532cbeb463e1bb769ce69cda77c80c6e3084137d1d50822f755b2fc. The production engine was a5f7b649.

[Tree checks](rig_tree_bounds_check.gd) passed 423 assertions on the production path and 424 on both the trial and its scalar control. These covered reordered, replaced and non-spatial siblings, internal children, detached roots, retargeting and reparenting. The broader sphere checks passed 895 assertions on each workload. The proof flag confirmed ten direct and one checked resolution on one fixture, 47 direct and one checked on another, and zero direct in scalar mode.

[Paired report](rig_stock_boundary_report.py) with --engine-pair --by-refresh used treelivepair, treerevpair, treelivecrowd and treerevcrowd. Each order reused the same saved native cadence and the same scripts on both engines. Fresh times below are in ms. The wall column is mean / p95 / p99 over the replay frame including waits.

| Actors, order | Frames | Installed animation mean | Private animation mean | Installed wall | Private wall |
|---|---:|---:|---:|---|---|
| 2, forward | 3,394 | .040916 | .038171 | .321212 / .594 / 1.023 | .298938 / .531 / .715 |
| 2, reverse | 3,394 | .037806 | .037625 | .277678 / .517 / .878 | .283143 / .520 / .699 |
| 12, forward | 3,400 | .157137 | .153340 | .665451 / .939 / 1.220 | .652004 / .930 / 1.277 |
| 12, reverse | 3,400 | .152444 | .151906 | .638596 / .837 / 1.086 | .650084 / .884 / 1.104 |

On the 676 two-actor refresh frames, animation means decreased .052876 → .048058 and .049503 → .047522. The p95s changed .068 → .062 and .062 → .063. The corresponding saved stock mean / p95 / p99 was .042932 / .052293 / .090544. With neither refreshing, animation means were .037941 → .035712 and .034896 → .035163 against .039662 in stock. On the larger workload the animation p99s changed .294 → .306 and .279 → .266.

The small-pair maximum wall time rose 1.592 → 6.228 in the first order with .047 ms of actual rig CPU in the longest interval. Intervals of 2 ms or more rose from zero to four in that order and remained zero in reverse. The crowd maxima were 9.399 → 7.980 and 2.991 → 6.763, the last including .188 of rig CPU. Both reverse-order wall means increased and the refresh split still misses the 110% target. Keep this experiment outside the launcher.

## CPU through skeleton publication on the previous installed captures

[rig_cpu_envelope_report.py](rig_cpu_envelope_report.py) revalidates the same 20 saved stock recordings and paired rewrite runs from the final installed replay above. It retains the common settled IDs and uses the inclusive CPU samples. These are a new calculation on saved data. The script excludes the first 60 intervals per capture and uses only quiet matched walking samples.

Let G be a frame's measured stock rooted animation interval. Any additional stock CPU preparing skin matrices outside that interval has nonnegative cost. Each mean and order statistic of G is therefore a lower bound on that statistic for G plus that preparation. Dividing the rewrite CPU through synchronous skin publication by this smaller number gives a conservative upper bound on the ratio for these activities. There is no estimate of native skinning here. Later rendering and GPU work on either side remain outside the calculation. A ratio over 110% is inconclusive.

| Workload | Samples | Stock rooted ms | Frozen CPU ms | Installed CPU ms | Installed upper bound by mean |
|---|---:|---|---|---|---:|
| Humans idle | 3,429 | .408359 / .524613 / .655223 | 1.987270 / 5.037 / 5.319 | .357874 / .445 / .617 | 87.64% |
| Humans walking | 1,438 | .419666 / .531100 / .660325 | 1.994349 / 6.544 / 7.188 | .369281 / .482 / .636 | 87.99% |
| Humans with lanterns | 2,488 | .435347 / .551591 / .687888 | 2.031757 / 5.086 / 5.311 | .379310 / .464 / .667 | 87.13% |
| Two golems | 3,394 | .040313 / .049297 / .080508 | .190569 / .648 / .702 | .051672 / .072 / .095 | 128.18% |
| Twelve golems | 3,400 | .191080 / .266365 / .354884 | 1.013118 / 3.140 / 3.356 | .203614 / .261 / .380 | 106.56% |

Triples are mean / p95 / p99. The maximum installed CPU samples were .859, .866, .870, .254 and .552 ms respectively. For the two golems the upper bound cannot establish the timing target. On this scope the installed p99 also exceeded the native rooted p99 on both golem populations. Timing standalone native skinning remains an open question.

## Ordinary base rate and first admission

### Installed code

A fresh read-only Ghidra pass over the pinned binary showed the following.

- SetBaseAnimation 0x140764300 requires a model at +78. The category test (0x140762530) and +74 timer can defer a new request while a finite action is active. The setter writes the current code at 0x140765364. It considers appearance and initial flags at +440, latches +444 at 0x14076541E and loads the raw +60 float at 0x14076543B for the +80 call. The separate queued type-5 request copies bits at 0x140765255. These are distinct entries.
- Primary playback tests the physical Gob pointer (+C8, 0x140966BEA). It does not require an existing run. UCOMISS followed by JP and JNZ at 0x140966BFA–BFF keeps unordered and nonzero inputs out of the exact-zero branch. Either signed zero becomes 1.0 at 0x140966C01. The primary reverse branch at 0x140966CD0–CD5 follows this substitution. Wrapper validation still applies to unsupported input in the rewrite.
- On Parts, 0x14099F9A4–AE reverses the garment rate **before** substituting +1 at 0x14099F9BE–C5. The original input goes on at 0x14099FB8B–93. The Wield thunk at 0x14099DFC0 leads to 0x14099CC20, which substitutes +1 at 0x14099CC7E–85 before sending to the item Gobs. TW also substitutes at 0x14099A343–34A before tail, wing and the call to primary at 0x14099A41E. The eight tested codes 3, 81, 83, 212, 238, 240, 256 and 258 therefore distinguish a zero input from an explicit unit input on garments even with the same body rate.
- This test controls the garment multiplier at one. Ghidra shows an additional factor from +E0 → +240 → LerpFloat::Lerped (0x1402E9A80) on named garment hits at 0x14099FA9F and 0x14099FB0D. The default fallbacks use the direct garment rate at 0x14099FAD5 and 0x14099FB5A. The multiplier's changing input remains a separate question.

### Why the repeat was expensive

ActorInstance._rig_model_source prepares an AnimationPlayer with its initial clip. Attaching the rig through CombatPresentation.sync marks the creature for playback. The first actual body dispatch adopts that player's clock. The old ordinary controller required a stock body owner before accepting zero, so a fresh actor receiving zero could never enter that path. If an owner already existed, the controller stored speed one after every request but compared it to raw zero on the next observation. This sent the request through clip validation, garment, item, wing and primary playback again. The visual code remained identical, so the existing plays counter did not increase.

The corrected path recognizes an eligible installed player awaiting adoption and compares the effective speed with the current base state. The per-model proof keeps the incoming zero distinction for reverse garments. Queued finite actions, the outstanding Add latch, stopped or replaced players and raw frozen ModelRigs.set_playback requests have independent behavior. Common side and animation identifiers reuse immutable string keys while retaining live mappings and clip availability checks.

### Reproduction and controls

[First playback](rig_first_rate_check.gd) uses the installed human body with the eleven installed wings. Use --rig-rate=legacy or --rig-rate=selected with the respective project, --install, --rig-skin-publisher=native and --skeleton-force-pass=once. There is no artificial prior body request. Across first installs and physical replacements under identical IDs, the previous version rejected all 44 signed-zero requests. The selected version matched unit input on both signs and on both physical generations. Its 1,503 checks include phases, serials, transforms and a transition to walking with 44 ordered cues. The shared output was 85061e0a7632f71afc0292531cf43908e0161c8e919c281610ad56ab5ac32a01.

[Reverse rate](rig_reverse_rate_check.gd) passed 379 legacy and 427 selected checks. The selected test switches signed zero and explicit one on all eight codes, checks primary and both garment signs, wing, phase, serials, reuse, Add, movement and cue barriers, and raw freezing. The reverse offset case exercises the API with an injected offset. The RUN → WALK transition obtains its nonzero start from the real selector.

Use [base profile](rig_base_profile_check.gd) without arguments for 31 checks or with --rig-base-profile or --rig-body-profile for 33. Detailed frame collection must be enabled to record costs. The profiler counts raw zero observations, overall observations, eligible repeats reused, repeats sent to play and those returning success. The last count includes repairs without a changed visual. In the four-observation control there were two zeros, three reuses and one successful repair after an external player speed edit. The repeat timer is inside rig_base_observe_ms. During live pose collection these are within world_pose_inputs_ms, separate from the rig callback. The previous saved area capture has no such counters.

### Fresh CPU timings and control tails

The steady-state pair compares the original follower correction with the complete ordinary-rate change. Both use the same installed engine and DLL. Controller, presentation, facade and rig SHA prefixes are 4033e60c / 3d11ac69 / b2680e0a / 16f26f2e before and a160f474 / 5860beb9 / 95e09bcb / 93cda615 after. The projects are follower and rate-direct under the private experiment directory. Use --before-project and --after-project on both reports to require all four source digests on *every* series. Use fresh headless launches in order ABBABAAB and then BAABABBA. Neither profiling nor rendering occurs inside this test.

- [Synthetic test](rig_zero_rate_check.gd) uses --rig-rate=legacy or --rig-rate=selected and --rig-rate-timing. Pass kd1zf kd1zr to [its report](rig_zero_rate_report.py). Each set of 15 actors has a body, a default-only robe and a matching wing. Each process discards 120 steps and records 1,440 at each speed. Both signs went from 11 dispatches per 11 observations to one, with identical clocks, serials and ordered cues. Both input rates on both arms ended with digest 7e1b0451f963f394fdffb119e3b8e933b61a678afb962601614bda8e590f040d.
- [Installed test](rig_follower_installed.gd) uses --rig-follower-check=selected --rig-installed-zero --rig-follower-timing, the same installation and publication options as above. Pass kd1if0 through kd1if7 then kd1ir0 through kd1ir7 in order to [its report](rig_follower_report.py). This deliberately creates a paused body before the initial idle observation, without stepping its clock. Both before and after can then run the same steady workload. Walking uses ordinary unit speed throughout. Each process records 720 steps per case after 120 warm-ups. Probe counts, body and wing states, transform digests and cues matched throughout.

Every entry is mean / p95 / p99 / maximum, in milliseconds per whole group. The combined interval already contains the observation.

| Workload | Steps per arm | Before | After |
|---|---:|---|---|
| Synthetic zero, observation | 11,520 | .936108 / 1.194 / 1.531 / 4.384 | .134017 / .185 / .307 / .864 |
| Synthetic zero, combined | 11,520 | 1.066180 / 1.371 / 1.761 / 4.622 | .252088 / .403 / .560 / 1.215 |
| Synthetic unit, observation | 11,520 | .130269 / .180 / .302 / 2.069 | .126475 / .184 / .315 / 3.577 |
| Synthetic unit, combined | 11,520 | .247811 / .401 / .548 / 2.229 | .245973 / .399 / .592 / 3.988 |
| Installed zero, observation | 5,760 | .459341 / .626 / .805 / 1.460 | .099914 / .151 / .269 / 1.434 |
| Installed zero, combined | 5,760 | .718813 / .951 / 1.162 / 2.393 | .351020 / .519 / .780 / 1.886 |
| Installed walk, observation | 5,760 | .087729 / .123 / .232 / .757 | .086080 / .124 / .220 / .587 |
| Installed walk, combined | 5,760 | .359488 / .526 / .690 / 1.655 | .360965 / .538 / .742 / 1.471 |

Combined zero-speed savings were 76.42% and 76.29% in the synthetic runs, 49.79% and 52.53% with installed assets. Unit observation means fell in both orders on both workloads. Combined synthetic unit mean fell .74%, while the walking control rose .41% (.001477 ms). Their p99s rose .044 and .052 ms respectively. An earlier variant using just cached numeric keys and the dispatch correction (kz1) had combined control means 2.75% and .50% higher than its corresponding baselines. The selected path also reduces redundant lookups and uses the typed target for regular rigs. This is a conditional CPU reduction. It cannot be added to the earlier follower change, extrapolated to the saved area's actor mix or converted to gameplay FPS.

### Activation and stability

The working tree now uses the rate-direct scripts. The launcher executable and kernel are unchanged. The verification covered 5,966 assertions in 11 reports, 16 playback-reuse checks, 84 exact rewrite image pairs and 1,225,080 equivalent vertex samples on the native-order controls, plus the separate first, reverse, body, profile and follower checks. Redo the old key-order control separately when comparing with the frozen original.

One isolated headless run of the old inherited-scale control (kdvissc-keys) exited with Windows code 0xC0000005. The Godot log was empty and the Windows report could not name a faulting module. No cause was established. In a separate repeat the old key order (kdold1, ABBABAAB) matched the old geometry exactly on all eight launches, and the native scale order (kdn1, BAABABBA) gave its expected 0.000003517 maximum difference from that older geometry on all eight. A is the unchanged project and B the selected one. After installation, kdactive2 passed the old and selected scale controls and both rendered comparisons. The original failure remains unexplained.

## Private retained-loop trial

[Generator](build_rig_steady_script.py) takes the installed systems/native_render/creature_body_playback.gd as --input and the same relative path in a fresh private copy of the rate-direct project as --output. The trial moved the retained non-wrapping branch into advance, retaining the two separate binary32 rounding steps for ordinary unit rates. A wrap still enters the general run walker. The trial hash was 38eb0ef4fc962028c02abefd03140c81ab87554574735f2171e53c1d7c1497dc. No launcher change.

Both --scalar-representation=value and --scalar-representation=packed passed 651 plain-loop, 169 single-update and 46 wake checks. [Boundary report](rig_stock_boundary_report.py) accepts --playback-pair --by-refresh to compare only this file across both projects. The engine, kernel, other system scripts, schedules and direct timing mode were the same. Measurements below are new rewrite runs. The native values reuse the same saved controls. The two orders alternate builds within each of four trace exports, reversing every comparison in the second order.

| Actors and order | Frames per build | Stock rooted | Installed animation | Trial animation | Installed wall | Trial wall |
|---|---:|---|---|---|---|---|
| 2 sts1pair | 3,394 | .040313 / .049297 / .080508 | .039754 / .060 / .073 | .039898 / .061 / .079 | .297034 / .523 / .920 | .312071 / .594 / 1.015 |
| 2 sts2pair | 3,394 | same | .040295 / .061 / .073 | .040419 / .061 / .087 | .304530 / .526 / .867 | .313119 / .551 / .997 |
| 12 sts1crowd | 3,400 | .191080 / .266365 / .354884 | .153684 / .214 / .271 | .153050 / .216 / .289 | .647256 / .887 / 1.121 | .652499 / .902 / 1.173 |
| 12 sts2crowd | 3,400 | same | .156652 / .219 / .322 | .155601 / .218 / .290 | .665892 / .924 / 1.178 | .663114 / .908 / 1.118 |

Times are mean / p95 / p99 in ms. Animation excludes publisher time on each frame. With both small-cohort bounds refreshing, installed animation means of .051206 and .052497 compared with stock .042932 and trial .051787 and .052611. Both small-cohort wall means increased. Trial crowd wall maxima were 8.789 and 12.667 ms, with .185 and .208 ms of actual rig work. Saving less than .0011 ms on crowd animation with those smaller-cohort regressions does not justify switching.

## Single-driver lamp controls

### Native draw path

Ghidra identified the installed 3b7cb125 client again. At 0x1400CD8D1 Scene::RenderDrawBucket dispatches the draw. PartSkin::Draw (0x1400DEB40) tests PartTriMesh::IsPartRenderable before invoking the preparation method. The zero-vertex check is at 0x1400E045E. It clears the two list lengths before calling GatherBones (0x1400DF000) at 0x1400E061D. The gather composes position and quaternion and checks the authored parent on descent at 0x1400DF130–162. ExecuteSkinGPU (0x1400DEB90, call at 0x1400E0636) visits up to 64 signed slots. It checks indices and stops on the second valid zero index. The matrix operation at 0x1400DEE43 goes through 0x1400BF000 to 0x1400B6950 before flat or environment mapped drawing. Rooted Gob animation does not include this draw work.

The rewrite publisher in rig_skin_publisher.cpp validates the current actor, snapshots local transforms once, resolves parent chains, writes physical slots and forces the skeleton before the next live skin row. The full snapshot permits an earlier skeleton callback to remap a later slot even to a previously unused node. A guard based on visibility alone would change those callbacks. A second skin on a previously skinned actor should add writes and forces without a second actor-wide snapshot.

### Fresh stock measurements

[Private fixtures](rig_skin_control.mjs) supply the same 12 actors and identical local model trees. Both lamps have one identity driver, a triangle surface of 30 vertices and 56 faces and no shadow. A is a rigid surface, B uses a single unit weight per vertex. Run the generator once into fresh private folders, then [capture](capture_rig_stock.ps1) with -Motion skin-rigid or skin-skin in ABBABAAB order, tags ska0 through ska7 and six seconds per capture. The test uses the separate offline profile. Export world.csv and the checked/ model trees and private events as for the previous controls. Pass stock-ska0 through stock-ska7 in order to [the native reader](nwn_tracy_skin_control.py).

The recordings have one client-module animation, 13 creature AI visits, 195 Gobs, 1,525 Parts, 41 nested Gobs, 977 skeletal Parts, eight bucket visits including two dynamic visits per frame. The hierarchy checks match all 12 bodies, heads, robes and lamps. The scene also animates outside the client module. The reader selects its one enclosed child and checks against the separately exported time series. After 60 initial intervals, the available counts are 635, 625, 635, 635, 625, 624, 627 and 624. Use 620 settled frames from each launch, 2,480 per variant, in complete five-frame cycles.

| Native interval | A rigid | B skinned |
|---|---|---|
| Rooted characters | .450973 / .627756 / .736741 | .436431 / .544939 / .681892 |
| Lamp Gobs within roots | .022970 / .031843 / .047779 | .022535 / .024675 / .044389 |
| Two dynamic buckets | .132755 / .181598 / .271002 | .136840 / .187793 / .279982 |
| All eight buckets | .275393 / .379228 / .486680 | .277151 / .373098 / .471175 |
| Wait zones | 6.418310 / 13.551497 / 13.899722 | 6.438397 / 13.618939 / 13.997846 |
| Capped frame | 8.906740 / 16.239099 / 16.695916 | 8.880675 / 16.267610 / 16.820068 |

Numbers are mean / p95 / p99 in ms, inclusive and overlapping. Skin minus rigid differences for the dynamic buckets in paired launch order were −.488, +5.365, +3.774 and +7.692 µs per frame. Mean +4.086 µs, sample standard deviation 3.448 µs. Other buckets shifted by −2.327 µs on average and rooted intervals shifted by −14.542 µs. Workload matching does not prove execution of each lamp's draw on the native renderer. No individual draw event, resulting native pixel comparison, CPU skin-only interval or GPU timing was available for these captures.

### Fresh rendered rewrite measurements

Run [export](nwn_tracy_skin_replay.py) on stock-ska0 and stock-ska1. Each yielded the body and attachment trees, 1,104 selected Parts per frame, including 36 lamp Parts, and all 48 inferred role phases. Use [the control runner](run_rig_skin_control.ps1) with the selected rotation executable, the corresponding modular/ directory as -Export, and -Geometry -Tag skg3 on ska0. Then use -Bounds -Order ABBABAAB -Tag skt1 on ska0 and -Bounds -Order BAABABBA -Tag skt2 on ska1. Run [the report](rig_skin_replay_report.py) with stock-ska0 skt1 stock-ska1 skt2.

The [geometry check](rig_stock_skin_control.gd) compared held vertices with the authored surface. Each arm matched 12/12 images against its internal reference. The image digest was identical across both variants, e211e466786f84eb30563743b20ae7cfa746a7d770e44f72f7be76e074edaf24. Hiding the lamps changed 372 pixels and reduced draws from 144 to 132 in each case. Restoring the lamps recovered the identical frame. Each rig cohort made 12 publication calls and read 1,260 nodes per step, with zero fallbacks or continuations. A produced 72 physical bone writes and 12 forces, B produced 84 and 24. All 16 timed launches kept 144 draws.

| Installed rewrite, 5,040 settled frames per arm | A rigid | B skinned |
|---|---|---|
| Split publisher | .085552 / .102 / .170 | .092136 / .107 / .140 |
| CPU excluding publisher | .302760 / .418 / .656 | .296319 / .390 / .508 |
| Total rig CPU | .388312 / .504 / .774 | .388455 / .473 / .632 |
| Uncapped replay wall | .560203 / .811 / 1.154 | .612271 / .771 / 1.032 |

CPU changed by −4.652 and +5.015 µs in the two orders. The publisher changed by +5.849 and +7.332 µs. Seven of eight adjacent comparisons showed more publisher time. The pooled publisher increase was 6.585 µs. Wall grew by 52.068 µs including time outside the callback. Wall maxima were 10.074 and 8.027 ms. These observations use the rewrite's own clock on an isolated 960 × 720 scene. Dividing the publisher difference by the dynamic bucket difference would mix different boundaries and unrelated work. This experiment establishes additional rewrite work with the same rendered output. It leaves the standalone native skin cost unresolved.

## Measuring how many matrices reach the renderer

### Installed binary and rewrite

Read-only Ghidra follow-up on the same installed win32 nwmain.exe (SHA-256 3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a). The call at 0x1400CD8D1 reaches PartSkin::Draw at 0x1400DEB40. RenderSkinned at 0x1400E0410 checks the lists and resets scratch state. Gather at 0x1400DF000 follows parents through +0x48. ExecuteSkinGPU at 0x1400DEB90 visits up to 64 authored slots, skips invalid entries and stops at a second valid zero. Repeated part indices can mutate the same gathered transform more than once. They need independent output slots.

The call at 0x1400DEE43 reaches SetBoneMatrix through the jump at 0x1400BF000 into 0x1400B6950. It bounds the index below 64, increments the generation at 0x1413D2704 (instruction 0x1400B6987), transposes through 0x14022E8F0 and stores four 16-byte rows at 0x1414075B0 + 64 × slot. This prepares a CPU table. It does not prove 64 uploads.

RenderEnvironmentMapped at 0x1400A45C0 can fall through to RenderFlat at 0x1400A4710. The +0x58 check precedes DrawVertexData (0x1400BEEC0 → 0x1400B59B0). The call at 0x1400B5AC0 selects the program via 0x1400B7A40. Both reuse and a fresh program lead to SetUniforms at 0x1400B8380. At 0x1400B9487 the code compares program +0x14 with the generation. On a mismatch it updates the counter and checks enable bit 0x200000. When enabled, four unrolled groups of 16 compare the matrices in 64-byte units against the program cache beginning at +0xC84 (0x1400B95B0–0x1400B9CB0). The assembly at 0x1400B9CB6–0x1400B9CD2 skips a zero count or absent matrix uniform (+0xB84). Otherwise it sends a single contiguous prefix through the highest changed slot. Indexed draws follow at 0x1400B5B35 or 0x1400B5B8E, nonindexed at 0x1400B5BCB. The transient enable resets and the generation advances. The native slots stay in authored order and can contain holes.

In the local engine, skeleton_3d.cpp lines 366–421 visit every Skin bind on update. Even after compacting the physical skeleton, the 65 renderer binds still meant 65 calls. rendering_server_default.h line 468 forwards each setter. mesh_storage.cpp lines 2390–2423 and 2502–2522 write 12 floats per bone and upload the dirty skeleton. Twelve extra one-driver meshes meant 780 setters and 37,440 bytes per update, for twelve extra physical pose writes. The renderer's slot numbers can be changed if every vertex reference is translated and CPU slot semantics are preserved. This is a Godot optimization. The native code uses its program-local prefix cache.

### Fresh diagnostic timestamps before changing binds

Repeat the two -Bounds orders above with -Viewport, tags skvp2 and skvp3, and [report](rig_skin_replay_report.py) with --viewport. [The viewport script](rig_stock_skin_viewport.gd) and [timestamp reader](rig_viewport_timestamps.gd) pair delayed GPU timestamps with their source frames using unique tags. GPU units are ns and CPU units µs before conversion. The diagnostic inserts timestamp work and may affect ordering. These runs are separate from the ordinary replays. Both arms have 144 draws, 60 warm-up frames per launch and 5,040 settled frames per arm.

| Scope in ms, mean / p95 / p99 | Rigid lamp | Single-driver lamp |
|---|---|---|
| Split publisher | .084020 / .098 / .139 | .092199 / .108 / .142 |
| Rig CPU | .378206 / .463 / .607 | .391300 / .477 / .655 |
| Root viewport GPU | .038682 / .048512 / .049760 | .040198 / .050272 / .051424 |
| Uncapped replay wall | .557490 / .748 / 1.004 | .632370 / .809 / 1.044 |

Mean main sync was .035169 → .032980, render setup .033489 → .036906, viewport CPU .075662 → .081057, render end .238087 → .246750 and inclusive render .357548 → .375413 ms. These intervals overlap. Setup can upload palettes before the root viewport dispatches visible mesh work (renderer_scene_cull.cpp lines 4447–4471 and 3546–3548, mesh_storage.cpp from line 1150). The viewport GPU difference was only about 1.52 µs in this test. It excludes some work and cannot isolate individual skin kernels or establish native GPU time.

### Two unselected engine experiments

The [prebuilt rotation trial](build_rig_prebuilt_engine.py) rebuilt exact Euler-derived bases in the batch path, retained the result with a separate dirty bit and cleared it on rotation order changes. The original lazy-read behavior remained observable. Engine acb8217a95d865eb33df78a741312397a91b035099a325b6075adb7fb58aff8a passed the [mode checks](rig_batch_rotation_mode_check.gd) and the existing repetition checks. Use the --engine-pair --by-refresh boundary report with pbf1pair, pbf2pair and their crowd equivalents. Publication on twelve golems fell about 29% while inclusive rig CPU rose .20% and .63%. It moved work across the measured boundary. In pbf1m, 12 walking actors, rig CPU changed .398326 → .401940 ms and wall .594607 → .623580 ms. In pbf1e, the 15 equipped actors, rig CPU changed .564496 → .530362 ms and wall .814240 → .791729 ms. Maximum equipped frame time increased from 1.636 to 7.797 ms.

The [queue trial](build_rig_render_queue_engine.py) put 65 renderer setters in [one queued command](rig_render_queue.inc), keeping all writes, redraw requests and signals. Engine 348c6aac7ee0c01ffa8143fa82a6d0111de3be44bc1c0d162605075243590978 fell back to scalar on the safe thread and with --rig-render-queue=scalar. The rqg1 geometry checks matched in all three modes. In rqe1e, CPU changed .566179 → .567231 ms and wall .838706 / .998 / 1.336 → .761836 / .968 / 1.234 ms. In rqe1m, CPU changed .394040 → .393335 ms and wall .592593 / .759 / .933 → .554964 / .730 / .915 ms. Maximum walking frame time rose from 1.777 to 6.617 ms. This optimization assumes no interleaved writes to the same skeleton RID and applies to unrelated 65-bind skins. Both experiments remain private.

### Compact binds and the cost of loading

The equipment fixture has 20 skinned meshes. With the native publisher, compact physical skeletons and ordinary independent construction, ModelRigs now exposes the authored slots, including holes and per-occurrence inverse poses, through slot_bones and inverse. The render_binds map translates every one of the 65 logical slots to the compact Skin. Missing slots and unweighted lanes point to the single final identity bind. Repeated real parts remain distinct. Weighted references to missing slots still fail. Construction with shared skeletons, script publication, --rig-skin-palette=full or --rig-render-binds=full preserves the 65-bind layout. The assembly checks both inverse table lengths before indexing them.

The [construction test](rig_render_bind_creation.gd) varies the bind switch in one process. It checks raw, weighted and optional baked results outside the timer. It covers _skin for all 20 meshes and excludes host allocation. There are 32 measured batches per variant. The submitted palette shrank from 1,300 to 240 entries, or 81.54% fewer. The number of physical pose writes, update cadence and shader work per vertex stay the same.

| Private variant, prepared skins | 65 bindings per mesh, mean ms | Compact, mean ms |
|---|---:|---:|
| Script conversion on installation, rbcl1 | 2.638 | 6.685 |
| Worker indices, rbcp1 | 2.733 | 2.659 |
| Worker indices, Vulkan rbcpv1 | 2.551 | 2.521 |
| C++ conversion on installation, rbm1b | 2.735 | 2.705 |
| C++ conversion on installation, Vulkan rbm1v | 2.573 | 2.541 |

The reboxed fallback in the last two runs changed 49.124 → 49.037 and 46.015 → 45.858 ms. Prepared C++ Vulkan p95 changed 2.768 → 2.704 and p99/max 3.022 → 3.231 ms. This test covers conversion and construction. It cannot predict map loading.

A separate [worker test](rig_render_bind_prepare.gd) against the exact earlier v1 decoder on two pinned golem wings and pmh0_robe005 used four warm-up pairs and 24 alternating pairs per row. Script preparation of alternate index streams increased the old means of .121042 / .126625 / 1.525167 ms to .143583 / .149542 / 1.722125 ms respectively, plus 26,508 packed bytes across the three rows (26,688 serialized). The new arrays were necessary on each existing cache miss. The original v1 key would leave old assets on the expensive main-thread script remap. A private v2 key correctly produced a miss and a new file on the first read and a hit on the second. Both are avoided by leaving the production worker and its v1 key untouched.

The worker version also ran the two held lamp orders as rbl1 and rbl2. All 5,040 frames per arm retained 144 draws. Rigid and skinned wall times were .536707 / .833 / 1.035 and .552095 / .797 / 1.040 ms, a difference of .015388 ms. Split publisher means were .085687 and .092900 ms. Separate diagnostic runs rbvl1 and rbvl2 measured viewport GPU .039102 / .048992 / .050176 and .040471 / .050816 / .051904 ms. Their wall means differed by .025481 ms. These are new recordings using the same cadences as the earlier lamp trials. They show where the work changed. Use the direct rewrite comparison below to measure the actual change.

### Repeated conversion and frame checks

[The builder](build_rig_render_bind_engine.py) verifies the rotation build and its publisher sources, recompiles only rig_skin_publisher.cpp with [the additional static method](rig_render_bind_remap.inc) and relinks against the original factory and rotation object. SHA-256 4abcc201c64b60d94de2d3594a8c399f38b89a326ca40565366697464a71679f, 91,110,400 bytes. Kernel ccf63c57 is unchanged. The scalar script fallback uses a private copy. The method is only needed once per prepared skin installation. Live pose reads and publication callbacks remain in their existing order.

[The API test](rig_render_bind_method_check.gd) passed 294 checks including bad indices, short or long tables, extreme signed values, input aliasing and a large upload. The [mesh oracle](rig_render_bind_check.gd) passed 2,286 headless and 2,294 Vulkan checks, covering empty, sparse and duplicate entries, the second zero terminator, unweighted vertices, invalid references, baked vertices and unchanged input. The [cache test](rig_render_bind_cache_check.gd) with --rig-bind-remap verified the same v1 files for the three skins, including all indices and bind order. No second cache entry was created. Authored model readback passed 277 checks, the sealed preparation catalog passed 296 with all four payloads, and the publisher test passed 672. The native bone oracle matched 108 matrices and 3,732 holes across 30 cases, max error 2.38e−7. Callback remapping passed 82 checks. Playback preserved 2,400 corrected legs, 176 cues and 2,160 samples per arm in each of three modes. The seven geometry replays matched the previous selected-scale digests (84 image pairs and 1,225,080 baked vertex samples). The held lamp probe rblgm3 matched all 12 earlier views on both arms and 372 pixels changed when hiding the lamps.

For the following fresh measurements, [run the comparison](run_rig_comparison.ps1) between rate-direct and bind-remap using the earlier rotation executable and the new executable, separate rendering, 1280 × 720, the earlier warm-up schedule and 240 measured steps per trial. Use -Timed, the earlier equipped, moving with cadence and wind with cadence settings respectively, tags rbm2e, rbm2m, rbm2w, then -ReverseFirst with rbm4w, rbm4m, rbm4e. [The pooled report](rig_render_bind_report.py) takes rbm2 rbm4. It checks the retained projects, engine choices, movement, surface uploads and draw counts. Each workload has 2,880 settled steps per arm per mode. Wind keeps 4,416 uploads per live trial. Both frozen controls also match each other by frame window. Values are mean / p95 / p99 / maximum in ms.

| Workload | Previous | C++ remap | Mean change |
|---|---|---|---:|
| 15 equipped, 269 draws, rendered rig CPU | .568156 / .676 / .937 / 1.350 | .579243 / .727 / 1.009 / 1.665 | +1.95% |
| Equipped wall | .841248 / .991 / 1.338 / 9.999 | .797843 / 1.015 / 1.385 / 9.200 | −5.16% |
| 12 walking, 206 draws, rendered rig CPU | .401887 / .491 / .698 / .996 | .397120 / .472 / .650 / .845 | −1.19% |
| Walking wall | .609408 / .772 / 1.046 / 1.472 | .555627 / .715 / .943 / 1.277 | −8.83% |
| With wind, 206 draws, rendered rig CPU | .529536 / .632 / .860 / 1.259 | .531346 / .638 / .854 / 1.144 | +.34% |
| Wind wall | .737851 / .888 / 1.190 / 7.448 | .695032 / .863 / 1.150 / 5.499 | −5.80% |

The frame mean improved in every half across both process orders for all three workloads. The rig CPU clock covers the synchronous callback. Much of the removed work happens after that clock ends. Headless CPU means changed −3.40%, +3.64% and −2.99%, respectively. Equipped wall intervals of at least 2 ms rose from 3 to 6, walking stayed at zero and wind rose from 2 to 3. The largest equipped intervals included .579 and .540 ms inside the respective callbacks. No interval was discarded. These short replays do not establish live FPS or a native rendering ratio.

Two further equipped orders (rbm5e, rbm6e, --fixtures=e) retained the same actors and draw count. Additional 2,880 frames per arm. Rig CPU .562336 / .668 / .865 / 1.198 → .565966 / .688 / .930 / 1.526 ms. Wall .822710 / .965 / 1.266 / 4.704 → .767108 / .937 / 1.271 / 6.441 ms (−6.76% by mean, −6.17% and −7.36% by order). Two intervals of at least 2 ms became three. The slower CPU tails and sparse outliers remain concerns. The arithmetic conversion runs only during installation. The gain during replay comes with submitting fewer binds per update.

### Saved recording comparison and current launcher

The two golem cohorts use the earlier stock frames, same clip, same Parts and exact cadence, including fifth-visit bounds. Both rewrite arms use the new engine with rate-direct versus bind-remap in separate retained projects. Run the [boundary report](rig_stock_boundary_report.py) with --rigs-pair --by-refresh and tags rbmg1pair, rbmg2pair and the crowd equivalents with --pairs 6. Each launch order replays the same four stock recordings per actor count. Stock is the union of selected rooted animation. The rewrite animation column subtracts the measured publisher interval for each frame. The wall interval includes the frame handoff.

| Actors | Stock animation | New animation | New CPU through publisher | Previous wall | New wall |
|---|---|---|---|---|---|
| 2, order 1 | .040313 / .049297 / .080508 | .039404 / .060 / .075 | .049019 / .069 / .089 | .298127 / .550 / .795 | .285930 / .501 / .639 |
| 2, order 2 | same | .039559 / .060 / .073 | .049283 / .069 / .092 | .303706 / .535 / .757 | .289341 / .499 / .648 |
| 12, order 1 | .191080 / .266365 / .354884 | .148415 / .204 / .247 | .193686 / .247 / .314 | .631330 / .824 / 1.108 | .598377 / .799 / 1.025 |
| 12, order 2 | same | .152450 / .212 / .272 | .198322 / .255 / .341 | .643778 / .878 / 1.125 | .627502 / .867 / 1.136 |

Per order, 3,394 or 3,400 frames respectively. The small group's 676 simultaneous refresh frames averaged .051251 and .051593 ms in rewrite animation versus .042932 native. These figures include all rooted animation in those frames. The publication-inclusive upper bound for the small group remains above the requested threshold. The 12-actor bound is 101.36% and 103.79%. The 64- and 384-draw replays check the rig workload in controlled scenes. Stock GPU and isolated skin CPU remain unmeasured.

The normal interactive preset now selects Godot_native_core_e_atlas_binds_win64.exe. The previous rotation engine and v1 skin cache remain intact. The 29 runtime/flag assertions, build-chain verification, cold headless and separate Vulkan thread observation passed, including the static two-argument method returning Variant type 30. The feature switches remain unchanged.

## Reading committed character rotations for periodic bounds

### What the stock executable reads

Ghidra on 3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a. The call at 0x14004E858 enters AnimateHierarchy (0x14004FE90). A manual Part at +60 suppresses its controller but traversal continues. The MdlNode +18 dispatch leads to InternalControl (0x140051C50). GetQuaternionValue (0x140051530) reads the values in XYZW and supplies WXYZ. In the interior interpolation path the 0x14005172C call to 0x140231CD0 is followed by the copy at 0x140051740. The final blend in InternalControl, including the calls at 0x140051DAE and 0x140051DCE, ends in the 16-byte store at 0x140051DD8 to Part +1C. The blend sign-adjusts one input for a negative dot and uses two sine ratios, with a separate return for absolute dot at least one or zero angle. No later normalization is part of this store.

Another run or an event can still affect the pose. The subsequent root animation at 0x14004E8B2 and the Part child visit at 0x14004EEBE precede the +188 modulo-five gate. At 0x14008F05C the child sphere call precedes the read of the current child +1C and rotation at 0x14008F077. The polynomial at 0x14022AE90 uses that quaternion as stored. W equal to one, a zero vector or XYZ all zero skips it. The child position at +10 is added afterward. Root translation and owner scaling are handled separately by 0x14008EE60.

The rewrite's grouped packet carries the post-blend WXYZ at offsets 24–39. The earlier bounds implementation obtained a quaternion from the physical Godot matrix, potentially after building it lazily from Euler angles. This loses the distinction between several nonunit inputs with the same basis. A [private typed Part](rig_bounds_control_variant.py) saves the committed quaternion at the write, checks authority at the read and uses current translation separately. Manual rotation, basis, quaternion, scale, order and transform edits invalidate the marker. The unmodified solver logic still validates object generation, ancestry, scale and child merge order. Untyped nodes and manual overrides use the projected physical pose. Render matrices are still built by the usual Godot code.

### Additional clock on settled frames

Use [rig_bounds_post_root.py](rig_bounds_post_root.py) with --visits to recover per-Gob windows for the pinned two and twelve actor captures. Stock includes the counter and epilogue from root Part exit to Gob exit. The [rewrite observer](rig_bounds_visit.gd) times only bounds.after_pose using integer microseconds. Keep zero measurements. The actor and seed schedule are checked against the stock exports. Subtract the same actor's average on the four adjoining visits (±1 and ±2) for each complete due window. Times are incremental CPU estimates in microseconds, mean / p95 / p99. These short windows have different clock overhead and do not isolate a single stock function.

Run [run_stock_rig_pair.ps1](run_stock_rig_pair.ps1) with -Bounds -Boundary direct -BoundsClock on idle2, idle3, sit1, sit2, and with -Pairs 6 on crowd1 through crowd4. Run [rig_bounds_visit_report.py](rig_bounds_visit_report.py) bn1 bn2 bn3 bn4 bn6 and again with --pairs 6. Captures use the same cadence, motions and 78 or 468 selected Parts after a 60-frame warmup. The first workload has 3,394 frames, the second 3,400. The following values use 1,352, 1,354 and 6,760 complete actor windows.

| CPU source | Two actors, 2 due | Twelve actors, 2 due | Twelve actors, 10 due |
|---|---|---|---|
| Saved stock | 1.5390 / 2.0470 / 2.7582 | 1.5640 / 2.1005 / 2.6603 | 1.1339 / 1.5005 / 2.3927 |
| bn1 installed 4abcc201 | 6.9218 / 9.25 / 10.25 | 6.4834 / 9.25 / 10.25 | 5.7817 / 8.75 / 10.75 |
| bn2 tree | 6.2119 / 8.5 / 11.25 | 5.7635 / 8 / 10.25 | 5.1740 / 7.75 / 9.5 |
| bn3 dirty Euler | 5.3515 / 7.25 / 8.25 | 5.4769 / 7.75 / 9.75 | 4.9051 / 7.25 / 9.75 |
| bn4 controller | 2.7552 / 4.25 / 5.25 | 2.7055 / 4.5 / 6.5 | 2.0706 / 4 / 5.5 |
| bn6 inline | 2.8388 / 4.5 / 5.5 | 2.5432 / 4.25 / 5.25 | 2.1327 / 4 / 5.75 |

The [build driver](build_rig_visit_engine.py) modes tree, dirty, control and inline use the same compact palette. Instrumented builds are separate. The dirty trial reused 7,175 of 28,672 and 3,950 of 20,480 dirty rotations over 1,024 refreshes per model. With the controller trial the direct reads were 28 of 30 nonzero non-root rotations on c_goldem and 20 of 34 on c_goliron. Control, control-read and inline all passed 2,013 fast-first, 895 mixed and 424 tree checks. The [independent scalar comparison](rig_bounds_control_check.gd) covers 53 visits and 33 grouped packets. Control and inline passed. Control-read forced a matrix read during bounds and failed two comparisons for an order edit after a bounds-only observation. This eager read changes which branch Node3D::set_rotation_order takes. The reference is the unobserved scalar tree. The passing path intentionally avoids imposing the old bounds reader's lazy matrix side effect.

### Fresh animation comparison without the bounds clock

Use --engine-pair --by-refresh on [rig_stock_boundary_report.py](rig_stock_boundary_report.py) with cbn1pair, cbn2pair, cbn1crowd and cbn2crowd and the appropriate pair count. Both arms use the same bound-control project. Its character solver selector falls back to the existing extension if the engine class is absent. Its private constructor gives the subtype to nonskeletal physical model slots only if present. Process orders alternate by recording and reverse between runs. These use the direct skin clock without the bounds observer. Mean / p95 / p99 in ms. Animation excludes the measured skin publisher on the same frame.

| Workload | Installed animation | Controller animation | Installed wall | Controller wall |
|---|---|---|---|---|
| Two A | .041180 / .060 / .080 | .039148 / .053 / .075 | .307348 / .534 / .731 | .302243 / .523 / .628 |
| Two B | .039092 / .059 / .072 | .038389 / .052 / .071 | .307303 / .599 / .916 | .306255 / .567 / .983 |
| Twelve A | .154826 / .218 / .293 | .144744 / .183 / .251 | .629439 / .863 / 1.096 | .617634 / .843 / 1.059 |
| Twelve B | .153420 / .212 / .292 | .148004 / .194 / .306 | .624019 / .867 / 1.115 | .635266 / .886 / 1.161 |

Both-refresh subset, 676 frames per order. Animation means .052667 → .044021 and .050380 → .042609 vs .042932 saved stock. Ten-refresh subset, 681 frames per order. Animation means .201254 → .162101 and .199523 → .164093. Across all frames with publication included the two-character means changed .051098 → .049379 and .048841 → .048552. Twelve-character means changed .201010 → .193471 and .199489 → .197260. The ordinary geometry suite with this engine matched all 84 image samples and 1,225,080 vertex samples. That suite checks rendering independently of forced enrollment.

The selected build lacks the stock shadow module. A private startup check reported constructor=true, solver=true, shadow=false and batch=true. The production watcher needs NwnStockShadowMesh and the active stock reception path. The trial constructor in bound-control is deliberately broader. With bounds absent, two equipped trials (cbx1e, cbx2e) changed wall .774197 → .825064 and .762345 → .756107. Two walking trials (cbx1m, cbx2m) changed wall .579277 → .568749 and .572000 → .546485. The new constructor and solver have no consistent whole-frame result across those workloads. The verified launcher remains unchanged.

### Actual watcher, actor stream and teardown

The private control engine registered the solver and grouped writer but was missing NwnStockShadowMesh. For this integration check only, [build_rig_enrollment_engine.py](build_rig_enrollment_engine.py) adds the unchanged project copy of that helper and forwards the module's initialization and teardown. Output 5db67343cae12a71bfccd1d2c2a52f4fdfe0855438d74718f693188ca2804ff8. The selected launcher does not include this module. The test explicitly supplies visibility, without selecting objects through the camera or changing render settings.

Run [rig_bounds_enrollment_check.gd](rig_bounds_enrollment_check.gd) with the bound-control project, installed assets, native publisher and one skeleton force pass. The test creates a local watched world and binds the resource pool before preparing the actual two creatures. The rigid c_goliron enrolled with 40 definitions. The winged c_goldem supplied zero definitions and did not enroll. This demonstrates why a two-Gob forced timing cannot predict a live reduction.

The integration test initially expected a grouped publication on tick one. The source at model_pose_storage.hpp:203 and :592–594 requests one full publication at configuration. The corrected check requires 65 evaluations including exactly 64 groups of 20 Parts and 1,300 typed control visits on each arm. The watcher admitted 60 ticks, including a three-tick pause four visits into a cycle. All 12 refreshes distinguished raw and projected rotations. Each result agreed with the independent script sphere from the respective stored controller bytes or the physical pose. Every tick's transforms and wing skin inputs agreed between the typed and ordinary trees. The two arms each completed 66 wing publications including setup. Both releases cleared the scope, admission, owned Parts and pose storage. Stale generations failed the final solver probe. No change to production admission.

## Pose conversion, control order and cue timing

These trials use the installed 4abcc201 engine and ccf63c57 extension as their reference unless otherwise noted. The paired runs use separate hidden processes, reversing launch order between sets. Each rendered arm supplies 2,880 settled frame samples per fixture with 269 draws for equipped and 206 for moving. The moving replay charges seven synchronous publishers to the inclusive CPU interval. Frame wall includes renderer and waits. No live frame rates are inferred.

### Deferred local basis and ordered controller experiments

The [deferred reader](rig_deferred_basis.inc) puts an index hint into spare dirty flags after grouped rotation. On demand it uses a per-thread entry only on identical signed Euler and scale bytes and order. Misses take the regular setter. A separate [proof build](build_rig_deferred_engine.py) counted 373,766 hits from 524,288 reads. The collision test exercised 648 cases. The independent 30-case bone oracle covered 108 matrices and 3,732 holes with maximum error 2.38e-7. In df1 and df2 the uncounted engine 6592fa83 produced the following ms, mean / p95 / p99.

| Fixture | Installed CPU | Trial CPU | Installed wall | Trial wall |
|---|---|---|---|---|
| Equipped | .556920 / .658 / .834 | .522485 / .620 / .813 | .753818 / .888 / 1.140 | .723880 / .857 / 1.129 |
| Moving | .393064 / .470 / .665 | .387607 / .464 / .661 | .550370 / .691 / .957 | .543625 / .692 / .960 |
| Wind | .530329 / .659 / .888 | .540690 / .730 / 1.090 | .700390 / .880 / 1.198 | .706552 / .991 / 1.414 |

Despite lower walking publisher time, the windy tails regressed. The two Golem direct comparisons (dfg1pair, dfg2pair) showed .040028 → .040600 and .040497 → .040317 ms animation against a saved .040313. Inclusive means were .049706 → .049949 and .050372 → .049522. With twelve (dfg1crowd, dfg2crowd), .152318 → .153722 and .153066 → .152535 vs saved .191080. Inclusive means were .198129 → .195333 and .198841 → .194154. These are seeded diagnostics, with the direct clock at the skin call.

The [flat loop](rig_flat_body_variant.py) keeps Part order from 0x140051C50, removing a second control staging pass for the fully typed case with no manual pose or callback. The separate instrumented variant handled 936 iterations and 4,140 rows in the [focused check](rig_flat_body_check.gd). Both builds retained the 1,024-step digest 7eed139c317326729d0b996d7d662366e06f9d9b4533ba1d65ac2c6d4c6474c0. On the equipped scene the trial handled all 8,400 calls and 222,000 rows in 240 frames. The [weight table](rig_segment_weights_variant.py) then reused identical interior weight inputs to the rotation arithmetic at 0x140231CD0 on 90,080 of 178,966 requests. The counter experiment uses one current scene with no interleaved duplicate samples.

| Fresh trial | Equipped CPU / wall change | Walking CPU / wall change |
|---|---|---|
| fb1 fb2, flat de62b5e4 vs ccf63c57 | −1.68% / −1.66% | −1.17% / −0.60% |
| fw1 fw2, weights 7dd8f7eb vs flat | +0.60% / +0.12% | +1.57% / +0.39% |
| ftl1 ftl2, script shortcut for level feet | +1.10% / +0.99% | −0.90% / −1.19% |

The flat loop showed opposite signs on walking wall time between orders. All three changes remain outside the launcher. Use rig_render_bind_report.py with both tags and --variant=kernel --fixtures=em, or --variant=feet for ftl. For df use --variant=engine --fixtures=emw. One incomplete earlier attempt (ft1e2-cpu-0) on the installed control exited with Windows 0xc0000005. The log was empty and Windows did not identify the faulting module. Both complete ftl orders are fresh launches.

### Retain the next authored event boundary

The native call at 0x14004E858 applies the hierarchy before 0x14004E871 dispatches events. AnimateEvents splits wraps at 0x14004FD5F and 0x14004FD80. Instructions 0x14004FDDC–0x14004FDF6 include the current forward endpoint and exclude the previous endpoint in storage order. The reverse interval at 0x14004FE2C–0x14004FE4E excludes the previous endpoint and includes the current endpoint in reverse order.

For an eligible one-run unit-rate loop we keep the first strictly later binary32 event as a boundary. Unchanged pose and clock updates are still required between events. At a crossing the ordinary steady path sees the original clock, updates the pose and performs dispatch. Inline delivery updates the cache before callbacks. Buffered delivery advances the scalar boundary. Wraps still use full traversal. The [cue oracle](rig_cue_loop_check.gd) passed 768 assertions, including 19 direct, 18 generic steady and 3 walker steps, with coincident events, replacement, cancellation, retirement, profiling switches, serial and time checks. The ordinary 3,406 playback checks passed. A [separately counted replay](rig_cue_trial_counts.gd) found 6,432 plain and 1,760 between-cue fast steps, 32 event and 48 plain wraps, 64 crossings and 64 other steps over 35 owners and 240 ticks.

Fresh ev1 and ev2 with --variant=playback --fixtures=em. Equipped CPU .570676 / .688 / .937 → .550834 / .677 / .923 ms, wall .779246 / .950 / 1.285 → .752314 / .936 / 1.242 ms. Walking CPU .393314 / .468 / .625 → .375909 / .469 / .653 ms. Walking wall .555536 / .710 / .956 → .548985 / .756 / .976 ms. Both CPU means fell in every half. Walking wall changed +0.39% and −2.82% with the count at or above 2 ms rising from 2 to 5. Check the tails independently before selection.

## Corrected visit order and first-owner CPU timing

I rechecked the raw native scene events behind the replay. The existing golem selector preserved the right hierarchies and fifth-visit counts, but the exported signature list had become the update order. Stock visits Iron first on all 3,394 settled two-owner frames. The old pair replay put Demonflesh first. On all 3,400 twelve-owner frames the native signatures begin 2,1,2,1,1,2,1,2,1,2,2,1. The twelve modular human body orders already match.

### Saved native and fresh rewrite results

Switched just the update order on the installed 4abcc201 engine, same owner IDs, playback, per-owner refresh seeds, draws, geometry and elapsed steps. Two opposite process orders, each with four distinct recordings. CPU ms per frame, mean / p95 / p99. Demonflesh excludes the separately timed publisher. Stock compares rooted Gob visits. Replay clocks are in whole microseconds.

| Owner | Saved stock | Old replay order A | Native order A | Native order B |
|---|---|---|---|---|
| Iron | .020413 / .023410 / .045433 | .014080 / .021 / .033 | .022944 / .037 / .050 | .025247 / .038 / .058 |
| Demonflesh | .019901 / .023254 / .040692 | .024508 / .039 / .052 | .014986 / .022 / .034 | .015754 / .023 / .040 |
| Pair | .040313 / .049297 / .080508 | .038587 / .060 / .076 | .037931 / .059 / .082 | .041002 / .062 / .095 |

The first-position estimate was 9.193 and 10.727 µs. Iron in the native position missed the +10% threshold in both runs even though the combined mean passed. Native-order rewrite CPU through skin measured .047389 and .051026 ms. Replay wall changed .289571 → .282126 and .351970 → .340146 ms. Stock was capped. No whole-game FPS comparison follows from those numbers.

With separate stage stamps on 6,772 steady visits per order per model, changing Iron from second to first added 9.928 µs. Of that, 2.515 was in apply_body, 2.112 in bounds, 1.505 in the owner lookup interval, 1.703 between returning from the owner and bounds and 1.008 getting to the pose call. The remaining 1.085 spans entry, dispatch and returns. Demonflesh paid a similar 10.089 µs. These are elapsed intervals with observer overhead. They do not establish a hardware cause.

Reproduce with rig_native_visit_order.py --humans, rig_pair_order_report.py seat and rig_stage_clock_report.py first. For the recorded order the paired launcher accepts -VisitOrder along with -IronClock, -Bounds and -Boundary direct. Save the JSON printed by rig_native_visit_order.py as UTF-8. Its median vectors and per-model counters tie the owner order to the saved schedule. Two otherwise identical signature 1 vectors in stock-crowd3 retain stable first appearance. The archived order map visit-orders.json has SHA-256 a437bab84c237d7f0b586717f943487d0d01de16b80d2bf09870796d15495e7f. The same script with --humans verified another twelve capture exports, all with body owners 0 to 11 in order. The private instrumentation is generated by rig_stage_clock_variant.py on a fresh clone of bind-remap. The four tag suffixes are the process order index, then 0 for Demonflesh first and 1 for Iron first. This mode uses -StageClock, -IronClock and optionally -IronFirst. Stamps are never enabled in seat trials. The periodic bounds hook is forced on in this diagnostic. Standalone native skin CPU and GPU remain unresolved.

## Character foot placement in the engine

### Checkpoints and matching ground work

The foot-placement trial keeps the existing cosmetic correction. In the installed x64 code [the support review](rig-ground-inspection.md) found actor grounding and separate shadow orientation, with no equivalent per-leg correction verified. Treat placement as additional work in the rewrite. Never subtract the whole placement cost to declare native parity.

The engine is built with [build_rig_feet_engine.py](build_rig_feet_engine.py) using the accepted remap object, the unchanged grouped pose writer and the same solver. [The new entry points](rig_feet_session.inc) execute camera and chain checks, sample lifetime, placement blending, both joints and conditional restores. Scripts still own eligibility and ground support. Misses re-enter script in leg order. The right foot must be fetched again after a callback on the left. Restore checks the current basis against the published basis independently on each joint. A joint with local notifications returns to the script before native restoration begins. The detailed profiling route uses the original script stages. Use --rig-feet-session=script to bypass the new session or --rig-leg-solver=script to bypass both compiled paths.

The first guard trial had a real bug. The [callback fixture](rig_foot_callback_check.gd) reproduced an access violation when the support function freed the current foot. A verbose replay established that the callback had returned, the native solver had declined the stale joint and the script fallback had entered. The typed getter was returning a freed object. The corrected getters test validity before conversion to Node3D. Script fallback rechecks the joint chain, including after support, and a newly configured pair cannot consume an old callback's result. The earlier empty control log ft1e2-cpu-0 predates that code and has no established cause.

Private fcl6 and fcl7 passed all 26 lifetime cases in compiled and fallback modes. A separate four-launch repeat fgr20–23 passed. The revised sampling implementation shares _refresh_floor between both paths and avoids a redundant timer and distance check on a confirmed miss. The final fsa3/fsa4 repeats also passed 26 per mode. The [admission oracle](rig_foot_admission_check.gd) with --require-session passed 15,201 checks across 156 steps, 122 support queries and one mandatory solve fallback. The pure script run passed 15,150. The ordinary [placement](rig_foot_placement_check.gd), profiling, 159 exact solver comparisons, 82 callback checks and 4,106 interpolation checks passed. The 240-step comparison retained 2,400 corrected legs and 176 cues with digest bf6896311eb8d0a9fd05f3f31d05e6d60cdb74905182da817ce09a5665974607. All 84 sampled images and 1,225,080 vertex samples in fsavis matched the prior renderer on equipped, golem, modular idle, walking, held, flat and sloped fixtures.

An independent world adapter trial restricted direct hit vectors and typed world identity reads to foot queries. The [fixture](rig_leg_query_check.gd) compared the original and trial callbacks on the actual pending owner, including changes of revision, nested queries and retirement. Two repetitions passed 1,771 checks each. Each timed arm issued 4,608 ground queries per terrain, split into alternating 192-query blocks. Flat means in µs/query were 30.590 → 30.538 and 31.191 → 30.811. Slope means were 31.026 → 31.108 and 31.418 → 30.863. The slope p95 over block means rose in both trials, from 34.568 → 37.443 and 34.880 → 37.792. That adapter remains private.

### Controlled ground results

The accepted-reference projection is bind-remap with script 3c82886c and engine 4abcc201. The candidate is feet-sample with script a6563561 and engine b7d056cb. They share the ccf63c57 extension. The first prototype (floor) saved 12.67% on slope frame time, before the newly tested callback case. The guard build (safer) saved 8.79% but slope frame p99 increased from 1.359 to 1.441 ms. Both have been superseded. All subsequent figures in this table use the guarded getters and single miss handling.

Run [the two-order runner](run_foot_session.ps1) with sample and repeat on fresh retained projects. Then run [rig_foot_session_report.py](rig_foot_session_report.py) sample repeat --pooled --check-exes. There were 32 launches. Each inner trial contained both the original script reference and the compiled, cached ground route. Use only the latter on both builds, with the 12-actor native moving cadence. Full checks include 27 Gobs, 1,004 Parts, 19 body owners, 7 skin publishers and 206 draws. Per half there are 2,332 or 2,365 playback queries plus 24 at setup. Every hit used a compiled floor trace with four scope checks. There were 21,216 compiled corrections on each sloped half and zero on flat. Both projects generated identical grouped counts throughout setup, settling and timing.

Fresh replay times, 5,760 settled frames per arm on each surface. Mean / p95 / p99 / max ms, nearest rank. Animation excludes measured publication on each frame. CPU includes it. Wall includes rendering and waits. These are separate nested measures. No stock per-leg time was inferred.

| Surface and interval | Before | Candidate | Mean change |
|---|---|---|---|
| Flat animation | .446089 / .864 / .992 / 1.530 | .415572 / .834 / .950 / 1.323 | −6.84% |
| Flat CPU | .510746 / .933 / 1.061 / 1.650 | .480039 / .899 / 1.022 / 1.458 | −6.01% |
| Flat wall | .663838 / 1.090 / 1.252 / 6.456 | .632785 / 1.058 / 1.205 / 11.308 | −4.68% |
| Slope animation | .532243 / .960 / 1.080 / 1.723 | .446913 / .870 / .986 / 1.534 | −16.03% |
| Slope CPU | .597219 / 1.028 / 1.151 / 1.829 | .511483 / .936 / 1.057 / 1.628 | −14.36% |
| Slope wall | .744951 / 1.186 / 1.332 / 8.232 | .662437 / 1.099 / 1.235 / 2.735 | −11.08% |

Flat frames at or above 2 ms dropped from 5 to 2, slope from 7 to 2. The candidate's worst flat frame was 11.308 ms (sample, order 1, frame 118). It spent .377 ms in rig CPU including .068 ms publication and 10.931 ms outside it. The separate repeat's worst flat frame was 2.310 ms. The cause of the longer wait remains unknown.

### Mixed crowd checks and callback correction

The first selected foot session (b7d056cb) was compared to 4abcc201 in 48 isolated launches, 2,880 retained frames per build per workload and mode. Run rig_render_bind_report.py fpr1 fpr2 --variant=session --fixtures=emw. All 1,088 other system scripts matched. Both launch orders reduced the CPU means. Wall time improved in three of four equipped halves and all walking halves. Times in ms are mean / p95 / p99. The two rightmost values are mean changes by launch order.

| Workload | Before | First session | Order A | Order B |
|---|---|---|---|---|
| Equipped, 269 draws, rig CPU | .562933 / .665 / .903 | .510128 / .645 / .862 | −11.75% | −7.02% |
| Equipped wall | .763300 / .908 / 1.218 | .718434 / .908 / 1.227 | −9.12% | −2.64% |
| Walking, 206 draws, rig CPU | .403165 / .495 / .719 | .368569 / .442 / .632 | −10.11% | −7.05% |
| Walking wall | .569812 / .758 / 1.003 | .533671 / .703 / .987 | −8.25% | −4.42% |
| Wind, 206 draws, rig CPU | .534551 / .660 / .892 | .498398 / .605 / .799 | −7.55% | −5.98% |
| Wind wall | .700620 / .892 / 1.194 | .662503 / .815 / 1.084 | −6.03% | −4.86% |

Wall observations ≥2 ms moved from 2 to 5 equipped, 2 to 1 walking and 3 to 5 with wind. The longest equipped wall sample increased from 6.244 to 7.321 ms, with .513 ms in the candidate rig interval. The higher equipped p99 remains a caveat. Do not add these changes to earlier results.

After the initial installation, review found that a live foot could change parents inside a floor callback. The early return on level ground could bypass the next validation. The expanded callback test produced failures on b7d056cb including wrong query counts, timers and smoothing. The corrected engine resolves the current chain again after sampling and the opposite chain before its cached timer or query. Both compiled and script paths passed all 120 checks. The admission and pure script tests passed 15,201 and 15,150 checks. Seven fixtures matched 84 of 84 images and 1,225,080 vertex samples against the retained renderer.

The [renewal report](rig_foot_refresh_report.py) joins eight untimed rclk runs to the 32 sample and repeat logs. The filenames identify the untimed runs. It checks actual support queries, both arms' per-leg bit masks, timer transitions, recorded deltas and sampled IDs. On 1,440 distinct retained frames, 3,595 renewals expired and 317 were triggered early by displacement. Twelve legs kept the same expiry throughout. The 162 sampled frames with at least twelve renewals account for 58 of 58 flat and 57 of 59 sloped animation observations at or above the first session's p99. A strong association with query count does not measure the isolated cost of a query. The cadence has been preserved.

### Final foot session with chain revalidation

The corrected engine is b0c0789aa404215f1009a55ea118a1474622709a3c94b477b18b1e3f4a4d381b with script a6563561 and extension ccf63c57. Rebuild the Node3D unit from this include using build_rig_feet_engine.py with a fresh retry index. The retained binary is visit-feet-retry1. Run run_foot_session.ps1 with tags chain and chainrepeat, then rig_foot_session_report.py chain chainrepeat --pooled --check-exes against the preserved logs. Each terrain has 5,760 settled frames per build over two repetitions and both launch orders. These are fresh comparisons against 4abcc201 with script 3c82886c. All workloads, counters and draw counts were checked as above. Values are mean / p95 / p99 / max in milliseconds.

| Surface and interval | Before | Corrected | Mean change |
|---|---|---|---|
| Flat animation | .448960 / .868 / 1.007 / 1.621 | .421233 / .848 / .973 / 1.893 | −6.18% |
| Flat rig CPU | .514380 / .937 / 1.079 / 1.725 | .486642 / .915 / 1.043 / 2.050 | −5.39% |
| Flat wall | .666905 / 1.094 / 1.297 / 9.053 | .640727 / 1.084 / 1.248 / 5.928 | −3.93% |
| Slope animation | .545570 / .980 / 1.133 / 2.230 | .448632 / .872 / 1.011 / 1.656 | −17.77% |
| Slope rig CPU | .611620 / 1.048 / 1.217 / 2.428 | .513150 / .936 / 1.087 / 1.737 | −16.10% |
| Slope wall | .766583 / 1.225 / 1.476 / 9.821 | .663786 / 1.097 / 1.278 / 1.975 | −13.41% |

Flat frames ≥2 ms stayed at 6 of 5,760. On slopes they fell from 10 to 0. Flat rig CPU maximum rose to 2.050 ms and flat publication p99 increased from .117 to .123 ms. The longest final flat wall sample spent .353 ms in rig CPU and 5.575 ms outside it. These are offline controlled workloads. Native per-leg correction has no demonstrated equivalent in the traced path. Keep native comparisons limited to matching boundaries. The first Iron visit, standalone draw-time skin costs and live area equivalence remain unresolved on #528.

The verified-native launcher selects b0c0789a. The runtime suite passed 29 of 29 tests and the installed source and binary checks passed. The project retains separate before and after executable files. No live session was restarted.

## Open comparisons

Repeated native captures cover the controlled offline fixtures. For the saved area the exact run and blend mix, head targets, wind inputs and additional attached items remain unknown. Standalone draw-time skin CPU, GPU time and the origin of waits remain open. The 15-actor fixture is a synthetic equipped workload. No result here measures the open game's FPS.
