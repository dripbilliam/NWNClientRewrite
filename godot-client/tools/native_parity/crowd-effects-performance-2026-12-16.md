# Nearby player effects and frame time

Measured on 16 December 2026 with the workspace Core E build of Godot 4.7.2. Times are milliseconds. A game was open on the same PC. These results cover an offline workload with six logical actors. No visual detail, shadow, particle, visibility, update rate or gameplay settings were reduced.

## Live capture before the changes

The latest detailed log was `godot-client/reports/native-session-1797406127934.performance.jsonl`. The summary uses 18 non-overlapping 240-frame windows from the steady part of the session. The 2,424 retained individual frame intervals in the corresponding native report had a median of 12.73 ms, p95 of 15.61 ms and p99 of 18.48 ms. Two exceeded 50 ms.

| Main thread | Mean ms | Detail |
| --- | ---: | --- |
| Frame interval | 13.19 | Roughly 76 FPS |
| Instrumented callback envelope | 11.47 | Includes the rows below |
| Creature and model rigs | 3.58 | Animation 2.59, skinning 0.41, attachments 0.22 |
| Particles | 2.42 | Native presentation 2.26, including simulation 0.88 |
| Effects | 1.79 | Visual update 1.38, record preparation 0.21 |
| World | 1.16 | Pose inputs 0.89 |

Rendering ran concurrently. Render CPU averaged 7.17 ms and GPU time averaged 7.01 ms. Adding those numbers to the callbacks would double-count overlapping work. The scene averaged roughly 17,200 draws. The quieter capture `native-session-1797393411658` averaged 9.71 ms per frame, 1.65 ms in rigs, 2.21 ms in particles and 0.90 ms in effects. The scene and workloads differ, so this comparison only guides investigation.

Three large UI callbacks coincided with incoming speech. A separate large hitch contained a 42.46 ms interval between the deferred fence and render submission. The capture cannot establish the cause of that wait.

## What changed

- A constructed rig indexes the lowest physical part index per lowercase name on demand. The table belongs to immutable construction data. Root queries continue to use the live parent graph. Node replacement stays visible through the current node array.
- A fully admitted set of public effects with live hosts and matching lifetimes can skip repeated preparation. Queued, pending, private, incomplete or changed sets retain ordered processing. Every effect continues to advance.
- Successive effect tints update the two shader parameters directly on the typed enhanced material. Changes to material ownership, the shader, outlines or authored color take the full composition path. A synchronous callback that replaces the tint wins.
- Chat can append a portrait or multiline row while retaining existing layout. Selection, layout changes and complex trimming can still trigger a rebuild.
- Detailed profiling now separates native model playback, creature bodies, AnimationPlayer, foot placement and bounds inside animation time. Attachments and skinning appear separately. These timings overlap their parents.

Ghidra confirmed that the original client's `Gob::Reset` resolves active clip names and scales and reapplies the hierarchy. It also identified `Gob::Animate` as a separate function. The MCP transport disconnected before the body of Animate could be retrieved, and the local bridge was unavailable. There is no original-client timing comparison here. The name index addresses measured work in this client. The reset code alone does not establish the original client's per-frame lookup policy.

## Paired results

The baseline used the working files from immediately before this pass, including earlier optimizations. The test drives 96 duration programs on six actors, two timed tint programs per actor, 16 material bindings per actor and 48 original duration animations on 234 nodes. The graphical test uses proxy geometry, 114 draws, Forward+ Vulkan at 1280 × 720 on an RTX 5070 Ti. It excludes the live map, networking, gameplay, full avatar meshes, scenery emitters and spell particle simulation. Its frame times apply only to this test scene.

| Workload | Before mean | After mean | Before p95 | After p95 |
| --- | ---: | ---: | ---: | ---: |
| Headless combined CPU | 3.498 | 2.979 | 4.147 | 3.508 |
| Rendered scene, CPU updates | 3.287 | 2.797 | 3.672 | 3.169 |
| Rendered scene, frame interval | 4.373 | 4.027 | 6.881 | 8.185 |
| Chat addition with 90 prior rows | 13.251 | 2.942 | 15.310 | 3.942 |
| 60 mixed part lookups across six rigs | 0.320 | 0.064 | 0.404 | 0.088 |

The rows are independent experiments and cannot be added together. Crowd means use three equal 240-frame trials per version after 90 warm-up frames. The crowd p95 column reports the median of the three trial p95s. The headless run alternated order on every frame. The new path won 652 of 720 measured pairs and matched all 810 state digests including warm-up. The chat test used 36 additions per arm compared with forced rebuilds. The lookup test used three sets of 200 batches after 20 warm-ups.

For rendered comparisons, both versions ran inside one renderer. Each trial alternated the order of 12 pairs of 25-frame blocks. The first five frames per block were excluded to let the switch settle. All 37 block-end digests matched, and draw count stayed at 114. The three rendered p95 pairs were 5.480 → 5.671, 6.881 → 8.185 and 8.765 → 8.736. **CPU time improved in every trial. Rendered tail latency remains unresolved.** The game running alongside the test could affect both versions.

## Reproduction and next live check

Run the following from the workspace in PowerShell. Use the same installed assets and build for comparisons. Omit `--headless` and add `--resolution 1280x720` before `--script` and `--wall` after the install argument for rendered frame timing.

```powershell
$engine = '.\godot-client\.tools\native-core\Godot_native_core_e_atlas_win64.exe'
& $engine --headless --path godot-client --disable-vsync --max-fps 0 --script res://tools/native_parity/crowd_materials_probe.gd -- --install=Z:/FullDecomp/NwnRootInstall
```

The one-version probe also compares consecutive tint updates with full composition, including reentrant visibility callbacks. The paired harnesses and captured logs are local to this workspace in `godot-client/.cache/crowd-dec16` under `paired.gd`, `paired1.log`, `paired-render.gd` and `gpu-blocks.log`. They depend on the preserved pre-change files in that directory and `.cache/group-session-effects/base`. The standalone probe above uses the current workspace and needs no baseline snapshot.

The rig, effect preparation, effect group, actor alpha, animation, steady body and chat append checks passed. The older phase selection assertion about a fake runtime and the older chat reply fixture failures also occurred on their respective baselines. The headless engine logged a certificate-store warning during offline tests.

For a live comparison, use the next client launch, restore the same camera, resolution, lighting and nearby effects, and wait for models to finish loading. Capture at least 60 seconds with detailed profiling enabled, then check pacing with profiling off. Compare similar actor and effect counts. Track p95, p99, frames over 16.67 and 33.33 ms, and the newly separated animation rows. Compare speech frames separately. If the largest stalls still sit outside callbacks, investigate render submission and scheduling before changing animation quality.
