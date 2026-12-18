# Effect processing in NWN:EE and NWNAnalog

Investigation for [issue #527](https://github.com/dripbilliam/NWNClientRewrite/issues/527) on 16 December 2026.

## What the native client does

I inspected the installed x64 client in Ghidra 11.3.2, using the existing analysis database in read-only mode. The executable SHA-256 was `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. The addresses below are virtual addresses for this build.

Ghidra initially truncated the phase update at `0x140971ab6` and the list walk at `0x140767360`. The calls there enter memory-release helpers. I restored fallthrough in the temporary analysis and checked the assembly, including the saved successor at `0x140767365`. I discarded the temporary changes. I also checked the unsigned branch and floating-point conversion instructions because the decompiler displayed an incorrect constant divisor for the colour interpolation.

| Operation | Native evidence | NWNAnalog change |
| --- | --- | --- |
| Walk the owner list | `0x140767240` advances each active or ending record in physical order. The caller supplies a millisecond step. The continuation after unlink uses the saved successor. | A single ordered pass for the production effect owner. Keep the existing per-effect fractional time conversion to support effects started on different frames. Preserve each owner's insertion order and leave global scheduling with the world controller. |
| Resolve and advance | `0x140971a80` resolves the target and render object. Impact and cessation expire before a possible program tick. A duration reads the program at +0xd2. After the program it reads all three live model timers, moves the sound and processes retirement. | Reuse the complete, current public admission for bound durations. Leave impact, cessation, beams, private effects, missing hosts and changed bindings on the full path. Reuse checks between adjacent passive programs only while there is no possible callback or status change. Every clock advances. |
| Dispatch programs | `0x140972090` dispatches updates for types 5 and 6. `0x14096c340` looks up the program type. | Read the immutable duration parameters once, dispatch alpha and colour directly, and avoid the generic provider argument lists. Re-read mutable fields after any callback. |
| Alpha | `0x140971ecf` and `0x140971f67` both read the duration row. A zero period publishes without advancing the counter. The timed path adds the step at `0x14097206a` after publication. | Preserve the type-5 pulse arithmetic and ordered renderer commands. Resolve the duration parameters even when the active program is in its impact or cessation phase. |
| Colour | `0x1409721d0` through `0x1409722df` compare unsigned elapsed time with the period, subtract at most once, blend in single precision, publish slot 3, then add to the live counter. `0x140966170` picks the first active highlight slot. | Preserve every colour write, including two writes to the same actor in a frame. Reuse matching diffuse and emission conversions within one actor while preserving each part's opacity, uniforms and notifications. |
| Selection | `0x1407672c8` reads the updated type from `0x14096c450`. `0x140761d90` resolves scope, controlled-object rules, view gates and the last eligible equal-priority row in two passes. | Elide a selector invocation only when the winner and attachments already match. Run the full selector for ambiguous gates, restartable lights and changes. Keep the original ordered list available for reentrant actions. |
| Expiry | `0x14096c5d0` requires all three retired flags, finished and phase zero. For a non-duration record, `0x140762c10` scans backwards for a competitor. `0x140767317` reselects the updated type before removal. | Remove the additional transient/removed test and the unconditional all-type refresh after expiry. Confirm identity again after callbacks to avoid deleting a replacement. |
| Explicit block | `0x140765760` sets the owner block, skips row 355 and suspends or restores the other programs. `0x14096c4e0` detaches geometry, stops the active program, and clears update and attachment flags. `0x1409702e0` places the retained program on restore. | Respect the explicit visibility block in the owner loop and selector. Keep the external stop path available. Ordinary offscreen or hidden actors continue to advance. |
| Duration audio | `0x140970e20` assigns a sound handle even for an empty resource. `0x140971d2c` checks the handle once per tick. `0x1401da020` and `0x1401e15a0` store XYZ before deciding whether playback needs a device update. | Keep per-voice storage and all updates. Change XYZ in place after the program, preserving public snapshot copies. A known position writer allows adjacent passive clocks to share the actor check. An arbitrary callback breaks the run. |
| Creation and removal | At `0x1407622c6` the owner appends the record before the block check. Row 355 still starts while blocked. The add path reads the type after starting, placing and detaching the new program at `0x140762309`. Manual removal at `0x140762ad0` detaches a competitor, stops with argument 1, then reads the type at `0x140762b7b`. | Install a blocked row without running its clock. Start a waiting program when the owner unblocks. Select only the affected type after either transition. Keep the legacy all-type refresh on custom presenters. |

See the project's [type 5 and 6 rendering analysis](../stock-render-tree/scene-progfx-type5-6-model-color.md), [zero-alpha visibility analysis](../stock-render-tree/scene-progfx-zero-alpha-shadow-state.md) and [emitter lifecycle](../stock-render-tree/original-particle-effect-lifecycle.md). Particle simulation and drawing are separate from the owner program loop.

## Saved measurements before this work

These are the [previously recorded sessions](native-area-comparison-2026-12-16.md), in milliseconds per frame. The rows are nested. The two populations and client revisions differ.

| Scope | Recent recording | Older crowded window |
| --- | ---: | ---: |
| Whole effects callback | 2.244 | 4.705 |
| Visual update inside that callback | 1.872 | 4.137 |
| Clocks inside visual update | 0.833 | 2.024 |
| Selection inside visual update | 0.408 | 1.007 |
| Binding inside visual update | 0.333 | 0.627 |
| Colour publication inside clocks | 0.235 | 0.759 |

The native trace does not expose a separate CPU zone for the entire effect loop. The native 0.343 ms emitter rendering pass measures drawing. It cannot establish a target for these callbacks.

## Issue coverage

- [#527](https://github.com/dripbilliam/NWNClientRewrite/issues/527) Reduce per-frame visual effect processing in crowded scenes
- [#528](https://github.com/dripbilliam/NWNClientRewrite/issues/528) Bring crowded character animation and rig updates closer to the native frame budget
- [#529](https://github.com/dripbilliam/NWNClientRewrite/issues/529) Separate creature AI, motion and pose costs for native comparisons
- [#530](https://github.com/dripbilliam/NWNClientRewrite/issues/530) Reduce visibility and reveal processing during crowded world updates
- [#531](https://github.com/dripbilliam/NWNClientRewrite/issues/531) Measure emitter rendering separately from particle update and submission
- [#532](https://github.com/dripbilliam/NWNClientRewrite/issues/532) Isolate inventory refresh spikes and GUI drawing time in crowded scenes
- [#533](https://github.com/dripbilliam/NWNClientRewrite/issues/533) Measure world rendering and GPU passes on the same boundaries as the native client
- [#534](https://github.com/dripbilliam/NWNClientRewrite/issues/534) Establish repeatable crowded frame pacing and area-entry comparisons
- [#535](https://github.com/dripbilliam/NWNClientRewrite/issues/535) Reduce per-effect sound positioning work for crowds
- [#536](https://github.com/dripbilliam/NWNClientRewrite/issues/536) Reduce repeated actor tint processing across equipped models

## Verification procedure

The checks in `tools/native_parity` run with the project's Core E engine and its existing matching native kernel. The lifecycle check uses the frozen local scripts from before this change when present. Its `--reference` option compares against the uncached selector on a clean checkout.

- `visual_effect_lifecycle_check.gd` covers six actors with sixteen effects each. Add `--spread` for twenty-four actors with four effects each. Compare exact state bytes, status and colour output, timers, callback mutations, binding replacement, and the number of actor and model registry reads. The counted frame is outside the timed section.
- `native_effect_order_check.gd` exercises the same-pass retirement change against Ghidra-derived expectations, including a non-transient expiry, live model timer replacement and synchronous cancellation.
- `effect_block_order_check.gd` drives a type-5 row 355 through block and unblock with another hidden actor as a control.
- `effect_pulse_clock_check.gd` checks duration-row pulse timing, feedback into the clock and colour precision.
- `effect_sound_follow_check.gd` checks sound callbacks at the beginning and middle of a run, post-callback movement, storage reuse and snapshot isolation.
- `effect_tint_transfer_check.gd` compares the shared transfer with independent material composition, including slot changes, replacement, signed zero and observer order.

Timing is opt-in. The local before/after harness under `.cache/effects-native-dec16/equipped` selects a frozen or live character stream and effect owner in the same process. It compares the two at the same simulated frame, with identical models, phase data and shader checks. A synthetic scene supplies a controlled performance comparison. It does not establish a live frame rate.

### Limits of the comparison

The work targets owner updates, program dispatch and tint composition. It preserves individual shader writes and model notifications. Material submission, particle drawing, animation and rig evaluation still have their own costs. No native CPU duration has been inferred from the native emitter draw zone. The non-targetable item route for colour effects through the alternate native object slots remains outside the tested actor path.

## Measured work and correctness on 16 December

These fresh counts compare the frozen pre-change code with the new code in Core E. The actor and model counts are reads of the desired-object and instance registries during one steady frame. The position counts track array replacements on that frame. The selector counts cover the full lifecycle scenario, including admission, phase changes, a lost model, its replacement and removal. No frames or visible effects are dropped.

| Work | 6 actors × 16 effects | 24 actors × 4 effects |
| --- | ---: | ---: |
| Desired-object registry reads | 234 → 54 | 648 → 216 |
| Instance registry reads | 163 → 37 | 361 → 145 |
| Combined reads | 397 → 91 (−77.1%) | 1,009 → 361 (−64.2%) |
| Position array replacements | 96 → 0 | 96 → 0 |
| Compiled selector calls | 310 → 116 (−62.6%) | 166 → 104 (−37.3%) |
| Matched comparisons | 91 of 91 | 91 of 91 |
| Colour publications retained | 843 | 3,255 |

The comparison includes serialized state, clocks, status, voice positions and writer history. The frozen implementation supplies a regression reference. Separate tests exercise intentional differences from the old implementation using the control flow observed in the installed executable. In particular, the first of two invisibility stops briefly restores ordinary programs before selection attaches the other blocker. Both transitions must occur within the same call.

The existing membership, no-action, lifetime, selection, phase, snapshot and reveal-clock suites passed 61,596 checks. The alpha runtime and actor alpha suites passed another 189 checks. The headless Windows process also reported that it could not read the root certificate store. These fixtures are offline and completed successfully.

Six additional highlight, material and perception suites passed 165 checks, bringing the existing suite total to 61,950. Two local, ignored highlight tests originally crashed with a stale installation directory. These fixtures now accept `--install` and stop on a failed mount. Both passed with the current install and original texture checksum. Each lifecycle workload also matched the uncached GDScript reference for 91 comparisons. The dedicated tint check retains 24 model writes from one target snapshot and uses one transfer for five identical parts. The dedicated sound check verifies that a custom move can change the next timer and the next position within the same tick.

### Equipped character state comparison

Three headless comparisons used the installed assets for twelve equipped characters and three stone golems. Six characters carried 64 active effect programs, including 13 changing tints. Twelve characters faded during the test. Three effect reservations waited for models and five events waited for actors. The programs were synthetic. The scene did not reproduce the saved session's 40 effect models, particle draws or other area rendering.

| Scenario | Matching whole-scene steps | Compiled selector calls | Voice position arrays replaced on final step |
| --- | ---: | ---: | ---: |
| Level ground | 64/64 | 116 → 64 | 64 → 0 |
| Sloped foot placement | 64/64 | 116 → 64 | 64 → 0 |
| Optional native skin publisher | 64/64 | 116 → 64 | 64 → 0 |

Each run retained 665 tint writes. The byte comparison included 1,300 bone transforms, 269 shader materials with diffuse, emission and alpha inputs, rig nodes, animation state, effect clocks, audio positions and the remaining effects queue. The 44.8% reduction in selector calls covers admission and subsequent updates. It does not predict a frame rate.

The check needs the local pre-change source snapshot under `.cache/effects-native-dec16/equipped`. From the `godot-client` directory, run the Core E executable with these arguments. Append `--slopes` or `--rig-skin-publisher=native` for the other cases.

```text
--headless --path . --script res://tools/native_parity/equipped_effect_state_check.gd -- --install=Z:/FullDecomp/NwnRootInstall --heavy-tint
```

## Fresh paired timings on 16 December

The comparisons below use the pre-change NWNAnalog scripts and the modified scripts in the same Core E process. The installed NWN:EE binary supplied the implementation evidence. Its saved trace has no equivalent whole-effects CPU zone. None of the percentages below use the native emitter time or a saved session as the denominator.

### Effect processing without rendering

The headless check timed the complete effect owner `advance()` with 96 active programs. Each version warmed up for 90 steps, then ran three trials of 240 steps. The first version to run alternated on each pair. State comparisons ran outside the timed intervals.

| Workload | Mean ms before → after | Mean reduction | p95 ms before → after | p99 ms before → after | Faster pairs |
| --- | ---: | ---: | ---: | ---: | ---: |
| 6 actors × 16 effects | 0.675 → 0.416 | 38.4% | 0.826 → 0.542 | 0.907 → 0.642 | 718 / 720 |
| 24 actors × 4 effects | 1.430 → 0.812 | 43.2% | 1.688 → 1.003 | 1.873 → 1.166 | 719 / 720 |

Each actor has two changing colour programs, so the second workload also has four times as many colour updates. Compare each row with its own baseline.

### Rendered equipped scene

Two independent offline runs used the fifteen-character scene above on the RTX 5070 Ti, Vulkan Forward+, 1280 × 720 with VSync disabled. Each run had a 90-step warmup per version and three trials. Every trial alternated twelve blocks per version and omitted the first five frames of each 25-frame block. This leaves 240 samples per trial and 1,440 samples per version. The table averages trial means and trial percentiles, with percentage changes computed before rounding. The [per-trial CSV](native-effect-timings-2026-12-16.csv) includes both runs and both headless workloads.

| Scope | Mean ms before → after | Mean reduction | p95 ms before → after | p99 ms before → after |
| --- | ---: | ---: | ---: | ---: |
| Effect CPU | 1.728 → 1.361 | **21.2%** | 1.919 → 1.535 | 2.061 → 1.651 |
| Rig CPU | 1.721 → 1.713 | 0.5% | 1.872 → 1.878 | 2.045 → 2.057 |
| Fade CPU | 0.904 → 0.891 | 1.4% | 0.987 → 0.974 | 1.065 → 1.020 |
| Combined CPU | 4.353 → 3.965 | 8.9% | 4.702 → 4.340 | 5.036 → 4.641 |
| Elapsed frame | 5.465 → 5.061 | **7.4%** | 5.976 → 5.622 | 6.356 → 6.270 |

The elapsed interval starts before the rig updates and ends at the next process-frame callback. It includes CPU work and renderer waits. It is neither an isolated GPU timer nor a multiplayer area replay. Combined CPU is the sum of the three CPU rows.

Effect CPU dropped by 0.367 ms on average and elapsed frame time by 0.404 ms. Both means and both p95s improved in all six trials. Effect p99 also improved in every trial. Whole-frame p99 improved in four of six. The slowest observed frame rose from 7.312 to 10.746 ms. The logs cannot attribute that outlier to a specific subsystem. The remaining average rig cost exceeds the effect CPU cost in this scene.

Both runs matched all 37 serialized state comparisons apiece. Both warmup image pairs matched all 2,764,800 bytes. Every measured frame submitted 269 draws per version. Pixel readback occurred only at warmup. The steady-state check retained all 13 tint updates each step. No inference about actual multiplayer FPS follows from this scene alone.

The four raw logs are local to `.cache/effects-native-dec16` as `paired-group.log`, `paired-spread.log`, `paired-render.log` and `paired-render-second.log`. The CSV leaves individual win counts empty for block-alternated rendered tests and maximums empty for headless trials, where the harness did not collect those values.
