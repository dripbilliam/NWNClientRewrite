# Native NWN and NWNAnalog crowd performance, 16 December 2026

## Findings

The native client averaged **8.612 ms per frame (116.1 FPS)** after area entry in the supplied capture. Its main thread spent **1.768 ms on world animation** and **0.409 ms on AI updates**. NWNAnalog's last detailed session before these patches averaged **13.252 ms (75.5 FPS)**. Rigs, particles and effects accounted for **7.929 ms** of its main-thread work.

The two recordings give useful budgets. They differ in capture tools, settings, frame boundaries and crowd composition. The trace cannot show the incremental cost of adding one character without a comparison scene. No fresh NWNAnalog recording covers the reported sustained 30 FPS.

## Native and NWNAnalog side by side

All values are mean milliseconds per frame. The two NWNAnalog columns are saved pre-patch measurements. Only the frame interval gives a common end-to-end measure. Native uses completed buffer swaps, while NWNAnalog uses the wall interval between profiler samples on successive frames. These captures did not replay the same scene under controlled conditions.

| Operation | Native | NWNAnalog latest | NWNAnalog slow crowd | What the NWNAnalog timer covers |
| --- | ---: | ---: | ---: | --- |
| Frame interval | 8.612 | 13.252 | 24.079 | Entire frame interval |
| World rendering, CPU | 4.150 | 6.090 | 5.821 | Whole viewport on a separate render thread, including other passes |
| World animation | 1.768 | 2.226 | 3.292 | Rig animation, including playback and foot placement. Skinning and attachments are separate |
| Creature AI | 0.139 | — | — | No equivalent creature AI measurement |
| Emitter rendering | 0.343 | — | — | No separate emitter drawing measurement. The 2.595 and 2.778 ms particle callbacks include simulation and preparation |
| GUI | 1.020 | 0.124 | 1.234 | Selected UI script callbacks only, excluding drawing |

The frame intervals differ by **4.640 ms (54%)** and **15.467 ms (180%)** from native. Rig animation alone took **0.457 ms** and **1.523 ms** longer than native's world animation in these samples. These differences describe the recordings. They cannot establish the cost of one additional player. Native logged 14 creature AI calls per frame. NWNAnalog processed 15.18 and 22.27 motion records per frame respectively, which count different activity.

For the NWNAnalog rows, the source counters are `wall_ms`, `render_cpu_ms` and `actor_animation`. The partial GUI total includes `callback_ui`, `callback_inventory`, `callback_icons`, `callback_fonts`, `callback_overhead_text`, `callback_overhead_layout` and `callback_script_floating`. A dash means the matching scope was unavailable. Rendering overlaps main-thread work, and native emitter drawing is part of world rendering. Adding the rows would double-count time.

### What increased in the slow crowd recording

Comparing the two NWNAnalog recordings with each other gives a clearer breakdown because their timers match. Of the **10.827 ms** longer frame interval, **9.471 ms** was inside the main callback interval and **1.356 ms** outside it. The largest increases in main-thread work were effects (+2.461 ms), the root callback (+1.998 ms, including +1.297 ms of visibility work), rigs (+1.414 ms), world updates (+1.208 ms) and inventory (+1.124 ms). Particle processing increased by 0.183 ms. Render CPU fell by 0.269 ms. The recordings differ in population, activity and software revision, so these differences describe where time went without isolating a single cause.

## Native recording

I used the NWN:EE installation's bundled `bin/win32/tracy/csvexport.exe` to read `nativetrace.tracy`. The earlier attempt with the NWNAnalog collector used an incompatible Tracy version. No changes to the game executable, client settings or active session were needed.

The file contains 9,998,267 CPU zone events from three threads. On the thread presenting frames, I used the end of one `SwapBuffers` call to the end of the next. I isolated the longest continuous sequence with one world render pass per interval. This excludes menus and loading-screen refreshes. I removed the first 60 of 1,826 world frames to separate area entry from play. This left 15.209 seconds of gameplay with 14 creature and 204 placeable AI calls in each of 1,766 frames. Four frames exceeded 16.67 ms and one exceeded 33.33 ms.

| Main thread measurement | Mean ms | p95 ms | p99 ms |
| --- | ---: | ---: | ---: |
| Frame interval | 8.612 | 10.446 | 11.789 |
| World render including shadows and emitters | 4.150 | 4.685 | 5.496 |
| ↳ Dynamic shadows | 1.214 | 1.394 | 1.660 |
| ↳ Dynamic geometry | 0.828 | 0.959 | 1.164 |
| ↳ Emitters render pass | 0.343 | 0.415 | 0.542 |
| World animation within Module Update | 1.768 | 2.035 | 2.389 |
| ↳ Gob animation, 417 calls per frame | 1.760 | 2.026 | 2.377 |
| ↳ Part animation, 3,407 calls per frame | 1.271 | 1.458 | 1.682 |
| All AI updates | 0.409 | 0.508 | 0.619 |
| ↳ All 14 creature updates | 0.139 | 0.179 | 0.248 |
| GUI | 1.020 | 1.238 | 1.501 |
| Frame limiter | 0.535 | 2.381 | 3.438 |
| Buffer swap | 0.309 | 0.439 | 0.643 |

Child rows are included in their parents. The analysis takes the union of recursive intervals within each zone, keeping the original invocation count. It excludes UI animation from world animation. The native render measurements are CPU-side elapsed times, including any waits. They do not measure GPU execution. The `Emitters` zone covers a rendering pass. It cannot directly measure all particle simulation or all visual-effect logic.

### Area entry

The first area message started 21.35 seconds after the first observed swap. The first presented world frame finished 3.46 seconds later. The area handler took 1.541 seconds, including 1.040 seconds in `LoadArea`. Static placeables took 684 ms and tiles took 340 ms inside area loading. Fourteen creature appearance updates took 541 ms across entry.

The first two world frame intervals took 320.84 and 205.82 ms. The first contained 257.31 ms of resource demand and 213.94 ms loading shaders and rewriting includes. Those spans overlap. After warmup, no creature model loads or appearance updates were observed. One later 45.23 ms frame contained 31.27 ms of resource demand.

## NWNAnalog live evidence

| Metric in ms | Latest detailed average | Slow crowd window | Slow entry window |
| --- | ---: | ---: | ---: |
| Wall interval | 13.25 | 24.08 | 34.25 |
| Main callback interval | 11.70 | 21.18 | 26.58 |
| Rigs | 3.09 | 4.50 | 1.80 |
| Effects | 2.24 | 4.70 | 1.52 |
| Particles | 2.60 | 2.78 | 1.88 |
| World updates | 1.13 | 2.34 | 4.41 |
| Root callback | 0.52 | 2.52 | 6.65 |
| ↳ Visibility after updates | 0.07 | 1.37 | 4.53 |
| Render CPU, concurrent | 6.09 | 5.82 | 9.10 |
| GPU, asynchronous | 6.60 | 7.37 | 7.32 |

The latest figures average 48 overlapping ready windows in session `1797408882358`. The older 240-frame windows are session `1797383782551` at tick 209976 and session `1797310895585` at tick 97302. The 34.25 ms window had only 676 of roughly 918 objects installed and 38 reveal fades active. It describes streaming into a different area. The other two recordings share an area ID. These sessions all predate the latest patches.

Of the latest 3.09 ms rig budget, 2.23 ms went to animation. Particle simulation took 0.93 ms, particle pose updates took 0.49 ms and eligibility checks took 0.45 ms. These figures are included in their respective totals above.

The 24.08 ms crowd window spent 11.99 ms on rigs, effects and particles. At 60 FPS this leaves just 4.68 ms for everything else on the main thread. The main callbacks spanned 21.18 ms while the GPU took 7.37 ms in parallel. That makes the main thread the first place to look for savings. The 34.25 ms window includes world adoption, object and reference construction, visibility, animations and other work that grows during entry.

The latest session's 42.46 ms hitch had a 26.04 ms physics step including 26.01 ms in pointer processing. Frame 17727 recorded an uncached actor shader assignment taking 13.29 ms in that same interval. A different capture showed 13.32 ms on a blended cutout. Other hitches included waits between render submission and physics. Attribution of those waits needs frame-pacing data.

## Changes and verification

* For a continuously fading stock material with unchanged effect colour, reuse the diffuse and emission already sent to the shader. Still update opacity, visibility and observers. A changed binding, custom material, shader replacement or callback can require full composition.
* Avoid per-surface array copies on single-material models and redundant conversion of three already rounded colour inputs. Preserve the original transfer function and check the resulting bytes.
* Request the two observed shader variants during bounded material warmup using the installed target source and active sampler policy. This moves first use earlier. It does not guarantee driver completion before play.

The paired offline test used 12 equipped characters and 3 golems, 64 duration programs with 13 colour programs, and an added stress case with 12 simultaneous in-flight fades. The two versions alternated order over three trials of 240 measured frames per version. The render scene kept 269 draw calls. The saved run started before the request to defer timing tests. A game was open, so the timing results are **provisional**.

| Rendered test | Before mean | After mean | Before p95 | After p95 |
| --- | ---: | ---: | ---: | ---: |
| Frame interval | 6.202 ms | 5.461 ms | 6.810 ms | 6.105 ms |
| Rig, effect and fade CPU | 4.834 ms | 4.119 ms | 5.301 ms | 4.598 ms |
| Effect CPU | 2.119 ms | 1.863 ms | 2.344 ms | 2.099 ms |
| Fade publication CPU | 1.402 ms | 0.975 ms | 1.513 ms | 1.088 ms |

The p95 values are means of the trial percentiles. All 37 rendered and 76 headless comparisons in the final paired runs matched, including shader inputs, poses and clocks. The standalone fade and colour checks, 178 material checks, 12 effect runtime checks, 7,216 reveal checks and 183 visibility checks passed. Both observed shader keys were verified against the installed target source. The older material prewarm suite still fails 36 source-text comparisons against an archived shader fixture. Its warmup checks pass.

## Reusing the baseline

The offline script needs Python and NumPy. Use a fresh output path when exporting another recording. The raw trace stays local.

```powershell
python godot-client/tools/native_parity/nwn_tracy_baseline.py .\capture.tracy --csvexport "Z:\FullDecomp\NwnRootInstall\bin\win32\tracy\csvexport.exe" --output .\world-frames.csv
```

The current per-frame export is [native-world-frames.csv](../../.cache/crowd-cycle3/native-world-frames.csv). Repeating the synthetic scene uses `equipped_character_probe.gd` with `--heavy-tint --fades`. The paired harness and logs are under `godot-client/.cache/crowd-cycle3`. Further timing runs require user approval.

For the next live comparison keep the same area, camera, resolution, shadow settings and visible population across clients. Compare a settled view with the first few seconds of entry separately. Record emitter and effect counts and first-use shader assignments. Use actual frame intervals and their percentiles. The biggest remaining question is how much of the rig, effect and particle work occurs on characters outside the visible group.
