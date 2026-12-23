# Custom world renderer

> Historical prototype, retired on the Alloy branch. The launch instructions below describe a removed experiment. Only the offline report reader remains in this directory. The live map check now lives in `tools/alloy/`.

## Experimental client startup

Select the custom renderer once, at startup. The flag is optional. Leaving it out starts the regular Godot client. A failure in custom mode ends the run with an error and keeps viewport 3D disabled.

```powershell
.\godot-client\join-native.ps1 -LocalOnly -Server 127.0.0.1:5123 -CustomRenderer
```

The command opens the normal client for a local DensePerf server. Select a character in the usual menus. The existing session owns the camera, input, gameplay and 2D UI. The custom renderer draws published terrain, placeables, creatures, doors and ground items, including rigid attachments and four-weight skinned meshes. It supports cutouts, alpha blending, native ambient and emissive response, direct highlights, reflective alpha masks and area reflections on ordinary unmapped materials, and the native particle stream. Lighting, shadows, grass, fog, selection feedback, water and material effects still differ from the reference. The separate static preview below exercises the experimental shadow passes.

The normal session loads `admitted_world.gd` only when selected. It takes current placements from the active area's terrain stream and objects from the live world's admitted instances. It never reads offline object placement data. It disables the viewport's 3D scene while the custom RenderingDevice pass presents its own color target below the UI. Area changes, disconnects and size changes invalidate that target and its mesh cache.

The [live comparison before marker warmup](#december-18-retaining-actor-materials-during-membership-changes) includes full and matched phase timings for both clients. The current custom path still has longer walk frames.

## Live DensePerf check

Start the local DensePerf server on port 5123 first. The ordinary launch configuration defaults to one point shadow and respects saved preferences. Both comparison commands explicitly request four and keep the normal verified native runtime and separate render thread. The following two commands open separate self-closing runs on a secondary screen. Each uses the normal menu, loopback browser and installed test wizard. Run them one at a time.

```powershell
$join = '.\godot-client\join-native.ps1'
& $join -LocalOnly -Server 127.0.0.1:5123 -DenseRendererCheck -ShadowLights 4 -CustomRenderer -Run ('dense-custom-' + [guid]::NewGuid().ToString('N'))
& $join -LocalOnly -Server 127.0.0.1:5123 -DenseRendererCheck -ShadowLights 4 -Run ('dense-godot-' + [guid]::NewGuid().ToString('N'))
```

The first visit samples 120 frames after loading, clicks the ground, checks server and displayed movement, turns the camera out and back and then walks back while turning. Outside the timing windows the client picks an eligible placeable, holds the hover for six visible frames, clears it, invokes the native Tab action, checks the group glow and releases the key. The client verifies three cleared frames after each selection and requests Examine from the server. The custom test also rejects a missing or mismatched replicated owner. The visit then uses the area's transition. It requires a new ready area on the same connection. A custom run also requires a different GPU texture with viewport 3D still disabled. The test disconnects through the menu, reconnects, captures another visit and exits. Outside the timed phases it opens and closes the area map through the party HUD on join, after travel and after rejoining. Each view must match the current epoch, area and player. It checks explored tile art and the visible player marker. Under `godot-client/reports`, inspect the run's `.native.world.png`, `.native.highlight.png`, `.native.tab.png`, `.native.examine.png`, `.native.map.png`, `.native.travel.png`, `.native.travel.map.png`, `.native.rejoined.png`, `.native.rejoined.map.png` and `.native.dense.json`. The host's final `.json` determines success, including clean shutdown. The intermediate report alone can survive a crash.

The walk samples frames with displayed motion. It excludes the screenshot, loading intervals and the stop at the destination. The initial and second visits can differ in population and cache state. Compare each separately. The measured CPU preparation cost includes collecting and validating the live mesh list. Times from the frozen scene below measure a different workload.

## December 18 interaction and animated object checks

The custom selection pass shares the client's procedural glow texture, geometry rows and sampler. It checks replicated ownership independently on every draw. Both clients picked the same seven-part brazier (ID 2147483684), highlighted it in cyan, cleared the selection and received the matching Examine panel. Runs `c60cbcb2e3fb432e89874f3336dab2ec` and `adfd7410a3cc451d8d22b4a22c484d52` recorded 3,983 and 3,955 changed RGB pixels in the isolated custom glow pass. The Godot reference was `6427ccb8454a4f61b5ee1f724033049e`. These checks use the real physics picker and HUD action. They do not drive the desktop pointer. Alternate highlight styles, other object classes and full material fidelity remain open.

Commit `5ef450f` admits installed doors and ground items through the same pose and caster stream as creatures. It counts them separately. The synchronous actor installer publishes readiness after successful helper setup, matching the staged installer. A ground item needs a replicated world position and no equipment owner. A stale model key removes a door. Door movement comes from the existing door rig.

Run both paths with a new screenshot stem to collect matching views. These checks use installed models and fixture object rows, so live door use and item pickup still require server tests.

```powershell
$run = '.\godot-client\tools\custom-renderer\run.ps1'
& $run -Admitted -Options @('--check','--area=dense_a','--png=custom.png')
& $run -Admitted -Options @('--check','--area=dense_a','--client','--png=reference.png')
& $run -Admitted -Options @('--check','--area=dense_a','--bench=actors')
```

In the first check at 960 × 720 against a black background, the intersection divided by union of the nonblack masks (maximum RGB channel above 5) was 99.82% closed, 99.78% opening and 99.91% open for `t_door01`, and over 99.99% for `gi_armor01`. The door was darker on custom. Mean absolute per-channel error on the mask union was respectively 22.08, 22.48, 23.38 and 8.60 out of 255. That first fixture used different lighting formulas on the two paths. See the equal lighting comparison below. Equipping the item removed all its independent pixels and restoring it returned the exact original frame. Removing its position also cleared the model.

## December 18 actor preparation and shadow reuse

Every actor must still pass the current world, replication, model, hierarchy and visibility checks. During a membership change the native reader verifies surviving rigid parts at their old pose offsets. The renderer remaps verified rows into the new layout, checks mutable materials and rebuilds the grouped draws. Invalid packets force fresh custom records. At `d63f68f` the `--bench=actors` fixture alternates between 47 and 48 owners, each with 16 textured parts, and verifies poses, draw order, culling, blend modes and shadow commands against full reconstruction. It times only CPU collection and preparation, with eight warmups and 100 alternating pairs per run.

| Run | Full preparation mean / p95 / p99 (ms) | With 752 parts retained (ms) |
| --- | --- | --- |
| 1 | 12.057 / 12.670 / 13.147 | 11.070 / 11.755 / 13.008 |
| 2 | 12.731 / 13.948 / 14.100 | 11.506 / 12.352 / 13.502 |
| 3 | 12.131 / 13.171 / 13.880 | 11.201 / 12.528 / 14.231 |

Tail costs still matter. In live run `6a8987337dc64c25964e8ffa5d11e8a6`, three membership changes retained 736–752 parts but still took 9.36–9.82 ms in actor preparation. Those frames lasted 30.61–36.61 ms.

At `e252462` each point light keeps six projection matrices. Slot acquisition, movement or radius changes replace them. The rigid pass compares all geometry ranges and pose addresses before skipping a repeated upload. Changing a pose still redraws the affected map. Both area checks exercised movement with an unchanged list, restoration, changes in light radius and casting flags, and comparison to individual draws.

Commit `535bc09` follows the per-owner cast updates in Alloy's `Scene/AlloyRenderer.Casters.cs` and `Pass/CasterPass.List.cs`. A fade replaces only the command lists for the affected owners, including an empty list when the last part stops casting. A new layout, changed texture binding or changed solid pass invalidates the corresponding cached commands. The fixture changes the middle member of an instanced draw through blended, cutout and opaque modes and checks both neighbors against full reconstruction.

## December 18 first click shader

A separate diagnostic run can add `-DetailedProfiling on` to the loopback DensePerf command. Read `walk.reference_publications` and `walk.slowest_intervals` in the completed report. The former keeps the process frame, shaders used by the published model, whether each appeared since the click, and whole-frame reference publication and material shader assignment costs. Callback totals overlap subphases. Profiling changes CPU cost, so `compare_dense.cjs` rejects these runs.

The first ground click publishes a model called `gui_walkto`. In the profiled custom run `c98361360e74405d85e7ceea723297de`, process frame 895 was the third moving sample. Installing references took 15.972 ms, including 13.926 ms assigning shaders. There was one new shader, an unblended cutout with the ordinary mip sampler, a diffuse probe and the current target program. The corresponding world GPU time was 1.082 ms. An independent Godot run `95937626f6604193929d21e93b8fdd1f` spent 15.999 ms in the wider reference callback at its third sample.

The existing startup warmup now requests that exact program under the native standard lighting policy. Both clients completed 26 warmup recipes including six native families. Their diagnostic marker frames each reused the pre-click shader and reported zero new assignments to uncached programs. Custom `4fbf46b76ebd4108b9e154bb52ea54f2` spent 1.493 ms in reference publication, Godot `20bc7e3bba2c459a9ae3b5cb941a0caf` spent 1.410 ms. Both reported 0.002 ms of shader assignment. The work moves to startup. Across all recipes, the longest warmup steps in those runs were 26.198 and 24.098 ms. The measurements do not establish the incremental startup cost or whole-frame gains. Reference publication alone does not prove the custom pass draws the marker.

## December 18 retaining actor materials during membership changes

When an actor arrives or leaves, validate the materials before reusing their records. Keep polling and subscriptions intact across roster changes. Rebuild the list of destinations in the current order and remove a material only when its last owner leaves. The cold path still reconstructs the material state when a shader or sampler changes. The fixtures compare membership, counters, live subscriptions, poses, lighting bytes and draws with full reconstruction. Changing the color of a departed material must have no effect until reentry.

The verified separate-thread fixture alternates 47 and 48 actors with 752 retained parts. Run `run.ps1 -Admitted -Verified -Separate -Options @('--check','--bench=actors','--area=dense_a')` from this directory and repeat for `dense_b`. Each area checks 100 measured pairs against full reconstruction. The material stage includes the preparation of owner slots. Times are milliseconds, with mean / p95 / p99 for the entire preparation including collection.

| Area | Material stage mean before / after | Before | After | Full reconstruction in same run |
| --- | --- | --- | --- | --- |
| A | 1.248 / 0.467 | 6.423 / 8.072 / 8.780 | 5.433 / 5.898 / 6.076 | 11.615 / 13.538 / 14.879 |
| B | 1.220 / 0.462 | 6.175 / 6.730 / 7.127 | 5.382 / 5.805 / 5.994 | 11.216 / 11.974 / 12.438 |

The live runs used screen 2, the verified client with a separate render thread, 1280 × 800, full grass, VSync off, a 160 FPS cap and unfocused windows. The table gives included runs and medians of each run's mean / p95 / p99 in ms for 128 instances, 32 admitted lights, four active point shadows and 336 emitters. CPU and GPU times cover the custom world pass or the full Godot viewport respectively. They overlap main-thread work. Custom composition and UI took a further 0.067 / 0.073 / 0.076 ms of viewport GPU time on the walk. Only one matched run per client qualifies for orbit and busy.

| Phase | Client | Runs | Wall | Preparation | CPU | GPU |
| --- | --- | ---: | --- | --- | --- | --- |
| idle | Custom | 2 | 16.364 / 21.526 / 22.997 | 2.732 / 3.340 / 3.909 | 1.693 / 2.689 / 3.023 | 1.111 / 1.270 / 1.371 |
| idle | Godot | 2 | 12.242 / 14.640 / 15.904 | — | 3.542 / 4.280 / 4.820 | 4.027 / 4.254 / 4.349 |
| walk | Custom | 2 | 18.434 / 21.591 / 38.303 | 2.814 / 3.359 / 6.136 | 1.787 / 3.016 / 3.687 | 1.158 / 1.331 / 1.345 |
| walk | Godot | 2 | 13.432 / 16.204 / 24.075 | — | 3.476 / 4.133 / 4.994 | 4.125 / 4.408 / 4.486 |
| orbit | Custom | 1 | 18.710 / 21.925 / 32.621 | 3.098 / 3.549 / 9.082 | 1.942 / 3.033 / 4.218 | 1.162 / 1.322 / 1.365 |
| orbit | Godot | 1 | 11.483 / 12.677 / 14.123 | — | 3.550 / 4.214 / 4.344 | 4.139 / 4.386 / 4.421 |
| busy | Custom | 1 | 19.758 / 22.725 / 25.113 | 3.022 / 3.644 / 4.430 | 2.008 / 3.252 / 3.318 | 1.205 / 1.346 / 1.389 |
| busy | Godot | 1 | 16.428 / 21.409 / 23.389 | — | 3.484 / 4.197 / 4.842 | 4.151 / 4.444 / 4.523 |

Use `node godot-client/tools/custom-renderer/compare_dense.cjs --instances=128` with these four final `godot-client/reports/dense-client-<custom or godot>-<suffix>.json` paths. Counts are matching frames / total frames. A phase needs at least 30 matching frames covering at least half the phase. The first reference was also used in the preceding diagnostic comparison. Actor cache changes affect only the custom path.

| Client | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | ---: | ---: | ---: | ---: |
| Custom | `98e97038e85b409dbacf794917d3f0a1` | 120/120 | 42/81 | 19/120 | 0/112 |
| Godot | `94a02a6ce2934ed0845eeaa99b71a0bf` | 83/120 | 91/91 | 19/120 | 0/146 |
| Godot | `d537644c9e4c487ba1db8e7792c0b710` | 120/120 | 114/114 | 120/120 | 87/134 |
| Custom | `d1ebcd29823047d4aee90905a1537132` | 120/120 | 72/74 | 80/120 | 58/103 |

All four walks had their longest complete process interval on the third moving sample. Process callbacks and intervening waits took 24.304–29.830 ms. One custom walk also rebuilt the roster on that sample, adding 5.829 ms of actor work in the later pre-draw phase. The other used 0.063 ms of actor work. Their corresponding world GPU times were 1.068 and 1.075 ms. Across all 11 sampled custom roster changes the material stage took 0.612–0.761 ms and the whole actor rebuild took 4.657–5.991 ms. The custom walk still averaged 5.002 ms longer than the reference. The difference cannot be attributed to the roster change alone. Short phases make p99 sensitive to a single frame, especially when one cohort has fewer than 100 samples.

## December 18 scenery checks and slow frame details

In Alloy, `AlloyRenderer.Batches.cs` separates stable scenery from changing slots. Here we keep checking ownership, replicated visibility, mesh lists, camera masks, material changes and exact per-part state. The native reader compares one 88-byte row at a time against retained data. It rejects the first mismatch and only builds another snapshot during full admission. No scene pointers survive the call.

Run `run.ps1 -Admitted -Verified -Separate -Options @('--check','--bench=scenery','--area=dense_a')` from this directory. Repeat for `dense_b`. The test alternates which method runs first for each pair on 2,500 terrain parts and 512 prop parts. After 20 warmups it times 200 pairs. The direct check avoids allocating and copying 265,056 bytes per complete validation. Timings in ms are mean / p95 / p99 of the two mesh checks combined.

| Area | Recreate and compare | Compare in place |
| --- | --- | --- |
| A | 0.315 / 0.326 / 0.333 | 0.297 / 0.307 / 0.324 |
| B | 0.323 / 0.393 / 0.484 | 0.309 / 0.385 / 0.463 |

Both areas retained the five image comparison results below. The fixture checks each byte of a saved row, short and oversized inputs, resource lifetimes, invalid IDs, queued deletion and replacement of a material. A reparent preserving world position must still withdraw the draw. This small saving cannot explain multi-millisecond walk spikes.

The opt-in live check now reports the three longest complete process-to-process intervals per phase in `slowest_intervals`. All times there are microseconds. The wall sample and callback boundaries have slightly different endpoints. Each custom submission ID joins its delayed world recording, GPU and shadow work. Untagged viewport timings remain aggregate. The interval from the start of process callbacks through the late callback includes engine work and potential waits. It does not identify which subsystem caused a stall.

One four-shadow run per renderer on secondary screen 2 completed join, interaction, travel, disconnect and rejoin. Both walks had 128 instances, 32 lights and 336 emitters throughout at 1280 × 800, full grass, VSync off and a 160 FPS cap. Both had their longest walk interval on sample 3. Of 30 retained slow intervals, all 15 custom records included matching submission timings and shadow counts. The single-pair result varied from the repeated comparison and does not establish a speed advantage.

| Client | Walk wall ms, mean / p95 / p99 | Process in slowest interval (ms) | Late to pre-draw (ms) | Remaining time (ms) |
| --- | --- | ---: | ---: | ---: |
| Custom `6ee17a49861a4aa2a7e7ce8da6469fda` | 14.436 / 16.842 / 30.631 | 24.410 | 3.952 | 2.244 |
| Godot `94a02a6ce2934ed0845eeaa99b71a0bf` | 15.122 / 18.358 / 31.495 | 28.021 | 1.480 | 1.991 |

Custom submission 528 recorded 6 scenery faces and 23 actor faces in that walk interval. Preparation took 2.692 ms with no actor rebuild, world recording 1.647 ms and the world GPU pass 1.078 ms. A different event occurred during walking and turning. Submission 860 rebuilt actor draws in 6.705 ms despite retaining 752 of 779 parts. Its 33.049 ms interval included 12.839 ms from late process to pre-draw. Costs can overlap and are not additive.

## December 18 lit materials and water

The ordinary BaseMaterial3D path now samples albedo in linear light, applies tint, evaluates the diffuse and specular responses with scalar roughness and metallic values, and adds emission. The energy table for GGX is integrated on the GPU on first use of lit standard materials in a pass. Resizing or replacing that pass can incur this cost again. Standard scenes now blend transparent surfaces through an sRGB view of the color target. The native output mode keeps its display-space blend. Changing modes recreates the pass. The fixture requires a new texture and checks that switching back recovers the original image.

For each of `dense_a` and `dense_b`, capture the two clients with a common camera, white ambient at 0.25 and a directional light at 0.75. Run from the repository root on a system with a secondary display.

```powershell
$run = '.\godot-client\tools\custom-renderer\run.ps1'
foreach ($area in 'dense_a', 'dense_b') {
    $folder = New-Item -ItemType Directory -Path (Join-Path '.cache' ([guid]::NewGuid().ToString('N')))
    $ref = Join-Path $folder.FullName 'godot.png'
    $out = Join-Path $folder.FullName 'custom.png'
    & $run -Admitted -Verified -Separate -Options @('--check', "--area=$area", '--client', "--png=$ref")
    & $run -Admitted -Verified -Separate -Options @('--check', "--area=$area", "--png=$out", "--reference=$ref")
}
```

Both areas returned the same results at 960 × 720. Mean absolute RGB error is in byte values averaged over three channels at all pixels where either frame has visible color. The test rejects empty frames and requires a mean at most 0.5 and at most 0.2% of those pixels differing by more than 3 in any channel. These fixture thresholds allow for rasterization differences. The peak column shows remaining individual differences.

| Frame | Pixels | Initial mean | New mean | Peak | Pixels over 3 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Area | 685166 | 11.7541 | 0.1536 | 76 | 497 |
| Closed door | 111687 | 5.8145 | 0.0624 | 36 | 1 |
| Opening door | 113519 | 5.9198 | 0.0659 | 67 | 2 |
| Open door | 67810 | 9.7967 | 0.0632 | 76 | 3 |
| Armor on ground | 120944 | 5.2039 | 0.0753 | 131 | 10 |

Matching the fixture lighting and material response first brought the area mean to 1.8495. Correcting the blend for transparent water reduced it to 0.1536. The backlit sample now matches at RGB (62, 37, 78). Seven front-lit changes on adjacent instances of one mesh matched the Godot samples without geometry rebuilds. Red at half opacity over black differed by one byte. The verified client executable passed on the separate thread and shut down cleanly. The stock editor executable with the separate thread reported a RenderingDevice finalization error and two leaked ObjectDB instances at exit even with the Godot reference alone.

Live verification used 1280 × 800 on screen 2 with 32 lights, four active point shadows, full grass and 336 emitters. The custom run `c002c1fc76694e009680135b51b99355` completed interaction, travel and rejoin with viewport 3D disabled and native output active. All three snapshots had zero ordinary lit or unshaded materials. The 128-instance walk measured 17.910 / 25.254 / 32.581 ms wall time, 2.741 / 3.543 / 3.701 ms preparation, 1.813 / 3.137 / 3.650 ms world recording and 1.195 / 1.384 / 1.427 ms world GPU time (mean / p95 / p99). This is a smoke test. Use the repeated live comparison below for performance. These image checks do not establish parity for enhanced live water, point lights, mapped materials or weather.

## December 18 material changes during movement

The custom path follows the changed-record approach in Alloy's `Scene/AlloyRenderer.DbStage.cs`. The native material now notifies its observers when its surface revision advances. Each drawing stream queues that material once, even when a fade and a color edit touch it together. Only the next preparation reads the final values. Retained materials keep their subscriptions when an actor arrives. Departures drop their subscriptions. Standard materials and enabled native emission uniforms stay on the polling list because they can change without advancing this revision. Mesh validation, camera exclusions, server visibility and the shadow roster remain independent.

The fixtures check two independent consumers, successive writes in one frame, removal, re-registration, and uniform-only changes. The separate native opacity test passed all 402 assertions. During live checks the interaction audit still inspects the complete stream, outside the timed phases.

Four custom and four reference runs used the same launcher settings on secondary screen 2. Each ran with four active point shadows, 32 admitted lights, full grass, 336 emitters, 1280 × 800, VSync off, a 160 FPS limit and the separate render thread. Every visit exercised joining the first area, walking, camera turning, simultaneous walking and turning, hover, Tab, Examine, maps, travel, disconnect and rejoin. The separate menu client and server stayed open. The test windows ran unfocused. The tables show the medians of each run's mean / p95 / p99, in milliseconds. The renderers still differ in feature and visual coverage.

Custom CPU and GPU columns cover recording and executing the custom world pass. The Godot columns cover the viewport including the UI. The separate custom viewport cost for composition and UI was 0.064 / 0.066 / 0.071 ms on the walk. These measurements overlap. The CPU and GPU columns have different scopes across clients.

| Phase | Client | Wall | Actor matching | Preparation | Recording or viewport CPU | World or viewport GPU |
| --- | --- | --- | --- | --- | --- | --- |
| idle | Custom | 16.156 / 19.940 / 21.678 | 0.021 / 0.024 / 0.079 | 2.748 / 3.271 / 3.604 | 1.651 / 2.340 / 3.006 | 1.037 / 1.179 / 1.279 |
| idle | Godot | 13.650 / 16.332 / 18.728 | — | — | 3.591 / 4.300 / 4.814 | 3.990 / 4.232 / 4.288 |
| walk | Custom | 19.244 / 24.170 / 36.810 | 0.025 / 0.117 / 0.159 | 2.935 / 3.702 / 9.471 | 1.904 / 3.170 / 4.679 | 1.140 / 1.264 / 1.341 |
| walk | Godot | 15.719 / 19.822 / 30.447 | — | — | 3.533 / 4.355 / 5.011 | 4.086 / 4.334 / 4.412 |
| orbit | Custom | 17.539 / 20.664 / 22.309 | 0.022 / 0.025 / 0.099 | 2.904 / 3.492 / 3.774 | 1.913 / 3.294 / 3.756 | 1.136 / 1.265 / 1.309 |
| orbit | Godot | 14.415 / 17.037 / 18.645 | — | — | 3.544 / 4.066 / 4.345 | 4.136 / 4.400 / 4.438 |
| busy | Custom | 19.076 / 23.340 / 27.804 | 0.034 / 0.082 / 0.160 | 3.064 / 3.675 / 8.982 | 2.033 / 3.405 / 3.885 | 1.154 / 1.281 / 1.321 |
| busy | Godot | 15.255 / 18.834 / 21.401 | — | — | 3.482 / 4.073 / 4.389 | 4.148 / 4.431 / 4.514 |

The custom walk took 3.088 ms more than idle, compared with 2.069 ms on Godot. Relative to the previous three custom runs with the material samplers, actor matching changed from 0.450 / 0.518 / 0.587 to 0.025 / 0.117 / 0.159 ms. The single immediate control after the cutout changes, before adding notifications, measured 0.483 / 0.565 / 0.653 ms. Scene preparation changed from 3.597 / 4.171 / 4.521 to 2.935 / 3.702 / 9.471 ms against the earlier three runs. The p99 preparation time worsened. Populations, actor changes and other shader changes limit the attribution of whole-frame differences.

The material counters sum checks and resident material counts only on submissions that successfully reused the actor layout. Each checked entry is a single material in one frame. Rebuild columns cover the separate layout changes within sampled frames. Of 6 roster changes in the broader walk test windows, 5 coincided with sampled motion. The walk samples exclude stationary and drain frames.

| Phase | Checked | Resident | Share | Rebuilds | Rebuild actor time | Rebuild frame time |
| --- | --- | --- | --- | --- | --- | --- |
| idle | 256 | 364,320 | 0.07% | 0 | — | — |
| walk | 672 | 221,206 | 0.30% | 5 | 5.883–6.635 | 25.148–33.459 |
| orbit | 400 | 363,962 | 0.11% | 2 | 6.060–6.486 | 23.466–24.635 |
| busy | 1,984 | 344,936 | 0.58% | 9 | 5.957–7.187 | 24.156–34.316 |

On the walk, the late process to pre-draw interval took 4.229 / 5.344 / 11.425 ms on custom and 1.278 / 1.528 / 2.215 ms on Godot. The process callback intervals were 12.568 / 15.331 / 30.077 and 12.218 / 13.927 / 27.355 ms. Custom admission took 2.158 / 2.445 / 2.689 ms, including 0.755 / 0.879 / 1.067 ms verifying terrain. In the first custom walk two rebuilds took 5.883 and 6.233 ms of actor work on 25.900 and 28.660 ms frames. The 36.014 ms maximum was a different sample.

The following comparisons require the listed population, 32 lights, four shadows and 336 emitters on at least 30 frames and half of each phase. Parentheses give qualifying runs. A dash means no qualifying runs. Only one Godot walk qualified at 128 and one custom walk at 129. The gap therefore has substantial uncertainty. The custom walk was slower at both populations.

| Phase | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- |
| idle | 15.694 / 20.497 / 21.812 (3) | 10.940 / 13.192 / 14.047 (1) | — | 14.046 / 16.905 / 18.909 (3) |
| walk | 19.340 / 23.312 / 36.014 (3) | 11.873 / 13.913 / 16.084 (1) | 18.739 / 25.105 / 31.728 (1) | 16.455 / 20.531 / 31.018 (3) |
| orbit | 18.047 / 21.084 / 22.440 (2) | 13.914 / 17.159 / 18.693 (3) | 17.148 / 19.525 / 21.049 (1) | 14.632 / 16.973 / 18.596 (1) |
| busy | 19.176 / 23.127 / 30.348 (2) | 13.198 / 15.521 / 17.864 (2) | — | 15.378 / 18.666 / 22.609 (1) |

Counts below give frames with 128 instances / frames with 129 instances / all frames. Other populations such as 127 occur in the full totals. The two additional runs were included because only one of the first three Godot walks met the 128-instance criterion. Reproduce with `node godot-client/tools/custom-renderer/compare_dense.cjs` and `--instances=128` or `--instances=129`, passing all eight final `godot-client/reports/dense-client-<custom or godot>-<suffix>.json` paths.

| Client | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `5bc3965f6f0c46b2b5626dc629b44257` | 120 / 0 / 120 | 72 / 1 / 73 | 120 / 0 / 120 | 67 / 0 / 116 |
| Godot | `6d501a54cbc945c684a5224cf09f4622` | 120 / 0 / 120 | 120 / 0 / 120 | 120 / 0 / 120 | 151 / 42 / 193 |
| Godot | `b4d206f2a57d4d7db853e6f1ce0b1434` | 0 / 120 / 120 | 0 / 73 / 73 | 0 / 120 / 120 | 0 / 147 / 147 |
| Custom | `712b7182e2194c47b5d10a7516925763` | 120 / 0 / 120 | 41 / 0 / 75 | 0 / 0 / 120 | 43 / 2 / 117 |
| Custom | `f9f3b27c1cf0476b843939e3bd7d8615` | 0 / 0 / 120 | 44 / 0 / 74 | 76 / 0 / 120 | 12 / 0 / 114 |
| Godot | `c52c7c4077114808b9ec86eb247df97d` | 0 / 120 / 120 | 0 / 83 / 83 | 77 / 43 / 120 | 93 / 0 / 137 |
| Godot | `522888ab3623435baf2d60e7344ced45` | 0 / 120 / 120 | 39 / 49 / 88 | 120 / 0 / 120 | 40 / 44 / 130 |
| Custom | `34fe91341f964b2e9d4d5d7e007aa178` | 120 / 0 / 120 | 15 / 58 / 73 | 6 / 114 / 120 | 88 / 30 / 118 |

The separate `--bench=actors` fixture uses standard materials and alternates 47 and 48 actors over 100 measured pairs per area. Dense A took 7.370 / 7.925 / 8.082 ms retaining 752 parts and 15.436 / 16.201 / 17.061 ms with full reconstruction. Dense B took 7.376 / 8.070 / 8.777 and 15.603 / 16.844 / 18.099 ms. The retained means regressed from 5.378 and 5.451 ms at `4cc5a65`, before later sampler, coverage and revision changes. The separate correctness test now also repeats the shared-material sequence with native materials and verifies the complete per-instance lighting buffer against a fresh build. It checks that a shared surface has one subscription, and zero after the last owner leaves.

## December 18 surface coverage and unshaded colors

Visible and shadow draws now read the same per-instance alpha rule from the existing material response buffer. Ordinary native scissor compares the raw sample against 0.035. Standard cutouts use effective alpha and the material's editable threshold. Garment cutouts retain their inclusive 0.2 test, accounting for reflective masks. The two texture views on a shared binding let an unshaded standard surface decode sRGB before filtering while its native neighbor reads the original texels. Switching between lit and unshaded updates only the material response. An edited cutoff also invalidates the stationary shadow.

The old fixed threshold discarded a 10% sample on the native surface. In both Dense A and Dense B, the corrected client and Godot returned 1/0, 1/1, 0/0 and 0/1 on the two red panels while the alpha and standard threshold changed. Both panels stayed in a single custom draw. For a stationary actor, switching 0.035 → 0.5 → 0.035 reproduced the opaque, actor-free and original images byte for byte, including the shadow.

The first cutout fix exposed a second problem. An unshaded surface reached red 0.533 instead of 1.000. With the unshaded correction, both clients also matched on a filtered black/white midpoint, 0.737 gray, and on a tinted result of (0.475, 0.302, 0.584). The lit control returned to its initial value without a layout rebuild. At this stage the [lit standard control](#december-18-lit-materials-and-water) differed at (0.173, 0.114, 0.212) on custom versus (0.243, 0.145, 0.306) on Godot. The narrow checks cover ordinary scissor and unshaded albedo. They do not establish equivalence for lit standard materials, garment shading or layered effects.

Live trials `2b433b6cc42c474c8026118897d16530` (custom) and `9a44a025cf3c46058efcc23137ac0d16` (Godot) both passed the local join, interaction, travel and rejoin sequence with four selected point shadows. The walks had 128 and 129 instances respectively, so these runs are functional checks. The custom walk took 18.982 / 22.723 / 37.489 ms (mean / p95 / p99) with 0.483 / 0.565 / 0.653 ms spent checking actor state. It recorded 224 tint changes in 74 frames and no actor rebuilds.

## December 18 live comparison with material samplers

With the albedo changes at `0f1d818`, an enabled emission uniform can still change without a material revision. The revised path rereads just that uniform when the revision stays unchanged. The GPU fixtures check a direct red-to-green change, verify the revision stayed fixed and confirm that disabling emission stops reads for that material. During untimed interactions the client compares live uniform values with the cached values.

The custom trials below use the same scene settings before and after that change. These are full phases, including actor arrivals and departures. Each cell gives the median of the per-run mean / p95 / p99 in milliseconds. All three initial custom captures reported zero enabled emission readers among 763, 747 and 763 actor materials. Walk actor checks changed from 0.479 to 0.450 ms. Overall preparation changed from 3.581 to 3.597 ms. These data do not demonstrate a speedup from isolating the uniform reads.

| Phase | Check | Actor matching | All actor work | Preparation | Recording CPU | World GPU | Wall |
| --- | --- | --- | --- | --- | --- | --- | --- |
| idle | Before | 0.487 / 0.531 / 0.572 | 0.569 / 0.677 / 1.170 | 3.500 / 3.999 / 4.324 | 1.633 / 2.347 / 2.861 | 0.938 / 0.967 / 0.975 | 17.669 / 20.610 / 22.053 |
| idle | Revised | 0.468 / 0.515 / 0.543 | 0.613 / 0.943 / 1.223 | 3.506 / 4.065 / 4.402 | 1.674 / 2.785 / 2.903 | 0.954 / 0.983 / 1.058 | 16.998 / 20.230 / 24.092 |
| walk | Before | 0.479 / 0.530 / 0.612 | 0.605 / 1.231 / 1.447 | 3.581 / 4.240 / 4.489 | 1.892 / 3.254 / 3.422 | 1.088 / 1.247 / 1.331 | 19.515 / 24.395 / 38.540 |
| walk | Revised | 0.450 / 0.518 / 0.587 | 0.596 / 1.152 / 1.299 | 3.597 / 4.171 / 4.521 | 1.867 / 2.957 / 3.267 | 1.048 / 1.226 / 1.331 | 19.324 / 23.067 / 34.404 |
| orbit | Before | 0.476 / 0.522 / 0.606 | 0.667 / 1.011 / 1.301 | 3.721 / 4.352 / 4.485 | 1.981 / 3.135 / 3.810 | 1.020 / 1.220 / 1.287 | 18.983 / 22.850 / 23.757 |
| orbit | Revised | 0.459 / 0.515 / 0.553 | 0.694 / 0.987 / 5.897 | 3.654 / 4.062 / 8.977 | 1.896 / 3.217 / 3.559 | 0.994 / 1.194 / 1.251 | 18.398 / 21.612 / 25.468 |
| busy | Before | 0.478 / 0.556 / 0.609 | 0.754 / 1.221 / 5.825 | 3.834 / 4.345 / 8.931 | 2.055 / 3.141 / 3.774 | 1.080 / 1.270 / 1.319 | 19.541 / 24.604 / 26.981 |
| busy | Revised | 0.468 / 0.542 / 0.594 | 0.732 / 1.200 / 5.937 | 3.771 / 4.274 / 9.031 | 1.975 / 3.163 / 3.596 | 1.079 / 1.254 / 1.286 | 19.088 / 23.332 / 30.213 |

Custom report suffixes in order of execution, three before and three after the revision change, were `43d7408e83e44fcd8690eeec129fefc1`, `94e53f67f9914a0ba41e860f3f98bdec`, `297e6b2b76084d788170d6e16fcb7049`, `af4d34b1c806434380c6cfbe66cd23a4`, `518cd1cbf14c4424a2dc0c37634684e3`, `ab3b6fdfd0c44dabba1d3120bb225b3d`.
Walks recorded 192, 416, 208, 112, 240, 160 material updates and 0, 1, 3, 0, 2, 0 actor membership rebuilds, respectively.

The following paired clients ran at 1280 × 800 on secondary screen 2 with full grass, the verified native runtime, a separate render thread, VSync off, a 160 FPS limit and four point shadows. The separate menu window remained open. All six visits passed movement, camera turn, simultaneous motion and turn, picking, hover, Tab, Examine, area maps, travel, disconnect, rejoin and final host shutdown. The custom captures showed the 16× albedo sampler. The clients still differ in other rendering features. An additional Godot attempt (`8965326bd29a43a4992f2644b29cf1ed`) ended before movement. Its physics probe hit object 2147483742 about 1.20 units from the intended ground point. The unchanged test rejected the click. The six-run tables include only completed visits.

The matched columns require the indicated population, 32 admitted lights, four active shadows and 336 emitters in at least 30 frames and half the phase. Parentheses give the number of qualifying runs. A dash means no qualifying run. Full columns include population changes. In the 128-instance walks, two runs per client qualified. The custom mean was 3.256 ms slower. The custom world GPU pass took 1.048 ms in the full walks. The late process to pre-draw interval averaged 5.088 ms on custom and 1.203 ms on Godot, including the custom scene preparation.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 16.998 / 20.230 / 24.092 | 11.305 / 13.593 / 15.960 | 16.317 / 19.759 / 21.047 (2) | 11.184 / 13.017 / 14.422 (2) | 16.838 / 20.177 / 22.438 (1) | 13.536 / 16.250 / 18.440 (1) |
| Walk | 19.324 / 23.067 / 34.404 | 15.350 / 18.788 / 32.019 | 17.499 / 20.403 / 33.968 (2) | 14.243 / 18.654 / 27.783 (2) | — | 15.350 / 18.788 / 32.019 (1) |
| Orbit | 18.398 / 21.612 / 25.468 | 14.049 / 16.145 / 18.727 | 16.939 / 19.305 / 21.824 (2) | 12.719 / 14.291 / 16.346 (2) | — | 14.756 / 17.611 / 18.727 (1) |
| Busy | 19.088 / 23.332 / 30.213 | 15.988 / 19.213 / 22.002 | 17.242 / 21.700 / 26.631 (1) | 15.852 / 19.107 / 22.002 (3) | 18.895 / 22.134 / 31.515 (1) | — |

From full idle to walk the change was 2.326 ms on custom and 4.045 ms on Godot. These times describe the current clients with remaining image and feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.506 / 4.065 / 4.402 | 2.088 / 2.355 / 2.443 | 0.468 / 0.515 / 0.543 | 1.674 / 2.785 / 2.903 | 0.954 / 0.983 / 1.058 | 0.275 / 0.314 / 0.363 | 0.090 / 0.284 / 0.368 | 3.635 / 4.348 / 5.066 | 4.057 / 4.316 / 4.381 |
| Walk | 3.597 / 4.171 / 4.521 | 2.123 / 2.391 / 2.712 | 0.450 / 0.518 / 0.587 | 1.867 / 2.957 / 3.267 | 1.048 / 1.226 / 1.331 | 0.275 / 0.305 / 0.399 | 0.086 / 0.227 / 0.339 | 3.447 / 4.108 / 4.659 | 4.134 / 4.391 / 4.432 |
| Orbit | 3.654 / 4.062 / 8.977 | 2.155 / 2.383 / 2.711 | 0.459 / 0.515 / 0.553 | 1.896 / 3.217 / 3.559 | 0.994 / 1.194 / 1.251 | 0.275 / 0.307 / 0.341 | 0.119 / 0.293 / 0.328 | 3.581 / 4.233 / 4.369 | 4.121 / 4.365 / 4.444 |
| Busy | 3.771 / 4.274 / 9.031 | 2.202 / 2.398 / 2.470 | 0.468 / 0.542 / 0.594 | 1.975 / 3.163 / 3.596 | 1.079 / 1.254 / 1.286 | 0.275 / 0.304 / 0.364 | 0.077 / 0.092 / 0.238 | 3.498 / 4.134 / 4.697 | 4.131 / 4.400 / 4.446 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `af4d34b1c806434380c6cfbe66cd23a4` | 120 / 0 / 120 | 90 / 0 / 90 | 120 / 0 / 120 | 130 / 0 / 130 |
| Godot | `63ce0de51a484d87aee673700f1cc35d` | 120 / 0 / 120 | 81 / 0 / 81 | 120 / 0 / 120 | 136 / 8 / 144 |
| Godot | `3f7a8ec9c37748689b6508e8cdf0e521` | 0 / 120 / 120 | 0 / 87 / 87 | 0 / 120 / 120 | 90 / 14 / 133 |
| Custom | `518cd1cbf14c4424a2dc0c37634684e3` | 118 / 0 / 120 | 0 / 0 / 69 | 0 / 0 / 120 | 5 / 0 / 104 |
| Custom | `ab3b6fdfd0c44dabba1d3120bb225b3d` | 5 / 115 / 120 | 70 / 0 / 70 | 74 / 46 / 120 | 50 / 65 / 115 |
| Godot | `e73aac73fb0a4247bc66f4384a7d4c00` | 120 / 0 / 120 | 112 / 0 / 112 | 120 / 0 / 120 | 109 / 0 / 131 |

Time between callbacks in the full phases is shown below. The late process to pre-draw interval includes the custom main-thread scene preparation. The pre-draw to physics interval ends at the first physics callback or the next process callback when there is no physics tick. These windows overlap the other measurements.

| Phase | Client | Physics to process | Process | Late process to pre-draw | Pre-draw to physics |
| --- | --- | --- | --- | --- | --- |
| idle | Custom | 1.802 / 4.605 / 6.967 | 10.389 / 11.746 / 12.274 | 4.736 / 5.547 / 6.157 | 0.042 / 0.034 / 0.990 |
| idle | Godot | 1.170 / 2.407 / 2.733 | 8.460 / 10.326 / 12.416 | 1.182 / 1.386 / 1.536 | 0.489 / 2.045 / 2.304 |
| walk | Custom | 2.187 / 5.587 / 6.258 | 11.850 / 13.568 / 26.992 | 5.088 / 5.992 / 6.911 | 0.032 / 0.036 / 0.397 |
| walk | Godot | 1.881 / 3.435 / 7.428 | 12.129 / 13.857 / 26.820 | 1.203 / 1.497 / 2.028 | 0.136 / 1.306 / 1.608 |
| orbit | Custom | 2.385 / 5.351 / 6.217 | 10.786 / 12.127 / 13.929 | 5.022 / 5.705 / 11.427 | 0.026 / 0.035 / 0.048 |
| orbit | Godot | 1.860 / 3.445 / 5.176 | 10.614 / 12.000 / 12.723 | 1.234 / 1.659 / 1.696 | 0.340 / 1.681 / 2.218 |
| busy | Custom | 2.638 / 5.400 / 9.092 | 11.107 / 13.115 / 14.753 | 5.315 / 6.368 / 11.729 | 0.029 / 0.035 / 0.054 |
| busy | Godot | 2.458 / 6.035 / 8.160 | 11.902 / 14.174 / 15.776 | 1.319 / 2.134 / 2.437 | 0.130 / 0.166 / 1.981 |

## December 18 albedo sampling

The renderer now retains the material's filter and address mode alongside the texture. It splits instances at a change of sampler within an existing group, preserving the order of transparent surfaces. Changes to viewport anisotropy and mip bias invalidate the affected bindings, including those used only by an off-camera shadow caster. The area reflection sampler uses the same viewport policy. As in Alloy's `OwnedTextures.Vk.cs` and `VkTextures.cs`, a texture can be used with more than one sampler.

The Dense A and Dense B checks use two oblique panels with the same texture and mesh. Each panel covers one texel across the stripes and eight along them per pixel. With only the left material eligible, the red standard deviation at 8× was 0.500 on the left and 0.000 on the right for both clients. The old custom image had zero contrast on both sides. Returning to 1× restored the original contrast without rebuilding the actors. Both clients also passed an in-place nearest-filter change, a mip bias change and swapped repeat and clamp settings. The gray panel means were 0.502 on custom and 0.506 on Godot. The custom fixtures additionally check mixed-filter prop fades against a full rebuild and shadow invalidation for a stationary off-camera cutout. Use the client mesh commands below to reproduce. The comparison panel is saved with the `.sampling.png` suffix.

Custom trial `43d7408e83e44fcd8690eeec129fefc1` applied 16× filtering to 1,301 native materials at the initial capture. The reference was `a02a7176fbad478b8a066d0208981395`. Both completed travel and rejoin. On a distant patch of grass at x = 1117–1145, y = 99–119, the mean absolute difference in green between each pixel and its right and lower neighbors rose from 8.19 to 10.80 on custom. Godot measured 10.83 in both pairs. The earlier images were `b7a52f18967e4f5ca5f82b903f6a379b` and `0b84190f004f47dab8a362f2c9462bdb`. This checks local detail in a single view. Lighting, moving actors, shadows and overall image equivalence remain separate comparisons.

## December 18 material updates and live comparison

Alloy's `Scene/AlloyRenderer.DbStage.cs` tracks surface changes before updating resident records. In this client each drawing stream keeps its own last observed revision. Writing the backing albedo, including an in-place alpha fade, advances the surface revision independently of the native opacity batch's certificate. Native materials with enabled emission still read the live uniform. Other material classes keep the full property checks. Mesh identity, area membership, camera masks, ownership, disclosure and visibility are checked as before.

Both area fixtures exercise an independent second reader on the same material, detect the pending opacity change in each cache and check the resulting blend and pose on the next frame. The isolated native opacity test passed 402 checks with extra revision assertions for scalar and batched fades. The live checks compare the cached values with current materials during interactions, maps and travel outside the sampled intervals.

The first table compares three full custom runs at `7f81de5` with three after the revision change. All tables give the median of per-run mean / p95 / p99 in milliseconds. The scene population and the number of changes vary. On walks, actor checks fell from 0.553 to 0.464 ms and overall preparation from 3.861 to 3.655 ms. Average walk wall time barely changed. The p99 of preparation rose from 5.150 to 9.176 ms. Two revised walks included changes to the actor roster, compared with one before.

| Phase | Check | Actor matching | All actor work | Preparation | Recording CPU | World GPU | Wall |
| --- | --- | --- | --- | --- | --- | --- | --- |
| idle | Before | 0.547 / 0.606 / 0.680 | 0.677 / 1.065 / 1.286 | 3.617 / 4.470 / 4.845 | 1.605 / 2.468 / 2.863 | 0.933 / 0.962 / 1.176 | 16.847 / 20.410 / 21.921 |
| idle | Revised | 0.478 / 0.524 / 0.586 | 0.557 / 0.626 / 1.151 | 3.510 / 4.027 / 4.366 | 1.559 / 2.234 / 2.537 | 0.933 / 0.967 / 0.996 | 16.999 / 19.403 / 21.341 |
| walk | Before | 0.553 / 0.623 / 0.687 | 0.697 / 1.239 / 1.405 | 3.861 / 4.365 / 5.150 | 1.685 / 2.583 / 3.029 | 1.035 / 1.243 / 1.348 | 19.570 / 24.618 / 35.142 |
| walk | Revised | 0.464 / 0.529 / 0.695 | 0.675 / 1.149 / 5.966 | 3.655 / 4.097 / 9.176 | 1.738 / 2.546 / 3.053 | 0.996 / 1.186 / 1.273 | 19.563 / 23.315 / 35.108 |
| orbit | Before | 0.549 / 0.607 / 0.715 | 0.793 / 1.255 / 1.421 | 3.982 / 4.663 / 5.127 | 1.825 / 2.721 / 3.094 | 1.000 / 1.216 / 1.307 | 19.961 / 24.023 / 27.559 |
| orbit | Revised | 0.462 / 0.517 / 0.548 | 0.652 / 0.976 / 1.280 | 3.654 / 4.155 / 4.385 | 1.737 / 2.730 / 3.077 | 0.997 / 1.173 / 1.246 | 18.904 / 21.907 / 24.191 |
| busy | Before | 0.574 / 0.679 / 0.771 | 0.878 / 1.411 / 6.144 | 4.134 / 4.893 / 9.276 | 1.943 / 3.064 / 3.358 | 1.086 / 1.260 / 1.293 | 21.282 / 25.422 / 28.693 |
| busy | Revised | 0.466 / 0.528 / 0.575 | 0.736 / 1.228 / 5.510 | 3.782 / 4.447 / 8.802 | 1.847 / 2.700 / 3.294 | 1.062 / 1.257 / 1.274 | 20.109 / 25.034 / 27.422 |

Custom report suffixes in order of execution, three before and three after the revision change, were `3466b9b9ce1d49a18ea0b6ec89314899`, `a07477dd21914dc7988cf7214f13f1d9`, `6c79f93d8c3e4aa897bcd56139d97fee`, `b7a52f18967e4f5ca5f82b903f6a379b`, `c23601424e5e48ada87f2b7480adfcb1`, `ceca8133aedd4ba5861ecccbd9412739`.
Walks recorded 192, 128, 944, 112, 208, 240 material updates and 0, 0, 2, 0, 1, 1 actor membership rebuilds, respectively.

All six final live reports in this comparison passed the ground click, orbit, walk while turning, selection, Tab, Examine, HUD maps, travel, disconnect, rejoin and shutdown. The clients used 1280 × 800 on secondary screen 2 with the verified native runtime, separate render thread, full grass, four point shadows, VSync off and a 160 FPS cap. A separate client stayed at the menu. The first pair's images show the same stream gap near the braziers. Distant grass appears softer in the custom image. Lighting and material equivalence remain open.

Full windows include all populations. Matched columns require the indicated instance count, 32 lights, four active shadows and 336 emitters in at least 30 frames and half the phase. Parentheses give the number of qualifying runs. A dash means no run qualified. Two runs per renderer qualified for each phase at 128 instances. Each renderer had one qualifying 129-instance walk. The custom client took longer on average in both walk comparisons.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 16.999 / 19.403 / 21.341 | 13.647 / 16.201 / 17.479 | 16.586 / 19.371 / 21.881 (2) | 12.143 / 14.183 / 15.697 (2) | 17.299 / 19.661 / 22.604 (2) | 13.647 / 16.201 / 17.479 (1) |
| Walk | 19.563 / 23.315 / 35.108 | 15.524 / 18.744 / 33.066 | 17.716 / 20.730 / 29.931 (2) | 14.794 / 18.440 / 28.566 (2) | 19.146 / 22.596 / 33.165 (1) | 15.524 / 18.918 / 33.188 (1) |
| Orbit | 18.904 / 21.907 / 24.191 | 14.396 / 17.933 / 20.977 | 17.216 / 19.854 / 21.439 (2) | 14.148 / 17.865 / 21.712 (2) | — | 14.918 / 17.984 / 19.721 (1) |
| Busy | 20.109 / 25.034 / 27.422 | 15.295 / 18.572 / 21.201 | 20.603 / 25.115 / 30.520 (2) | 15.079 / 18.572 / 20.891 (2) | — | 15.315 / 18.343 / 20.863 (1) |

From full idle to walk the change was 2.564 ms on custom and 1.877 ms on Godot. These times describe the current clients with remaining image and feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.510 / 4.027 / 4.366 | 2.117 / 2.389 / 2.649 | 0.478 / 0.524 / 0.586 | 1.559 / 2.234 / 2.537 | 0.933 / 0.967 / 0.996 | 0.270 / 0.323 / 0.363 | 0.085 / 0.251 / 0.290 | 3.466 / 4.179 / 4.329 | 4.047 / 4.275 / 4.334 |
| Walk | 3.655 / 4.097 / 9.176 | 2.156 / 2.419 / 3.040 | 0.464 / 0.529 / 0.695 | 1.738 / 2.546 / 3.053 | 0.996 / 1.186 / 1.273 | 0.270 / 0.296 / 0.395 | 0.134 / 0.246 / 0.330 | 3.576 / 4.203 / 5.018 | 4.113 / 4.350 / 4.446 |
| Orbit | 3.654 / 4.155 / 4.385 | 2.206 / 2.392 / 2.704 | 0.462 / 0.517 / 0.548 | 1.737 / 2.730 / 3.077 | 0.997 / 1.173 / 1.246 | 0.266 / 0.288 / 0.333 | 0.138 / 0.315 / 0.375 | 3.614 / 4.233 / 4.734 | 4.114 / 4.380 / 4.430 |
| Busy | 3.782 / 4.447 / 8.802 | 2.236 / 2.443 / 2.534 | 0.466 / 0.528 / 0.575 | 1.847 / 2.700 / 3.294 | 1.062 / 1.257 / 1.274 | 0.268 / 0.292 / 0.319 | 0.081 / 0.208 / 0.299 | 3.530 / 4.209 / 4.450 | 4.123 / 4.412 / 4.470 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `b7a52f18967e4f5ca5f82b903f6a379b` | 120 / 0 / 120 | 89 / 0 / 89 | 120 / 0 / 120 | 62 / 14 / 104 |
| Godot | `0b84190f004f47dab8a362f2c9462bdb` | 120 / 0 / 120 | 101 / 0 / 101 | 120 / 0 / 120 | 80 / 64 / 144 |
| Godot | `c238994d00e0406fa3a1dbd71a8d94ed` | 120 / 0 / 120 | 85 / 0 / 85 | 120 / 0 / 120 | 125 / 3 / 143 |
| Custom | `c23601424e5e48ada87f2b7480adfcb1` | 60 / 60 / 120 | 27 / 46 / 73 | 90 / 30 / 120 | 104 / 0 / 113 |
| Custom | `ceca8133aedd4ba5861ecccbd9412739` | 0 / 120 / 120 | 44 / 26 / 70 | 48 / 0 / 120 | 29 / 0 / 105 |
| Godot | `af0d3f54bf0f45bc86f72e19f7c90109` | 0 / 120 / 120 | 0 / 86 / 86 | 0 / 120 / 120 | 0 / 134 / 134 |

The four timing intervals below cover the full windows. Late process to pre-draw includes the custom scene preparation on the main thread. The interval from pre-draw to physics ends at the next physics tick or process callback, whichever occurs first. These intervals overlap the CPU and GPU measurements above.

| Phase | Client | Physics to process | Process | Late process to pre-draw | Pre-draw to physics |
| --- | --- | --- | --- | --- | --- |
| idle | Custom | 1.776 / 3.987 / 5.380 | 10.506 / 11.612 / 12.210 | 4.719 / 5.393 / 5.767 | 0.027 / 0.038 / 0.078 |
| idle | Godot | 1.455 / 2.847 / 4.755 | 10.674 / 12.386 / 13.130 | 1.150 / 1.256 / 1.445 | 0.329 / 1.198 / 4.130 |
| walk | Custom | 2.306 / 5.456 / 7.357 | 12.131 / 13.902 / 27.420 | 4.928 / 5.758 / 10.897 | 0.027 / 0.037 / 0.056 |
| walk | Godot | 1.888 / 4.351 / 7.627 | 12.178 / 13.814 / 29.561 | 1.228 / 1.529 / 2.016 | 0.188 / 1.377 / 5.381 |
| orbit | Custom | 2.422 / 5.214 / 6.187 | 11.342 / 12.371 / 12.836 | 5.112 / 5.712 / 7.251 | 0.027 / 0.035 / 0.050 |
| orbit | Godot | 2.054 / 4.678 / 7.291 | 10.824 / 12.981 / 14.229 | 1.227 / 1.639 / 1.977 | 0.292 / 1.719 / 2.170 |
| busy | Custom | 2.796 / 6.471 / 8.810 | 12.192 / 14.371 / 15.602 | 5.239 / 6.611 / 11.083 | 0.029 / 0.037 / 0.083 |
| busy | Godot | 2.348 / 5.844 / 8.468 | 11.394 / 13.252 / 14.748 | 1.308 / 2.072 / 2.779 | 0.207 / 1.635 / 2.243 |

## December 18 scene reflection sampling

Ordinary unmapped native surfaces use the area texture or cubemap. For flat maps, quality 1 interpolates the projected texture coordinates of the vertices. Quality 2 uses the corrected fragment normal. The roughness term biases the footprint chosen by the sampler. Scene maps inherit the spatial shader's repeat policy and the active area and viewport's anisotropic filter settings. A filter change with the same texture IDs replaces the sampler and descriptor.

The previous fixed LOD returned blue from a lower mip of a magnified red texture. Both area fixtures now return red at qualities 1 and 2, including after switching the area filter on and off at 4×. A second surface has opposing normal Z components and a red gradient map. Its red channel follows the distinct vertex and fragment coordinates, with a tolerance of 0.012 per channel. These checks compare GPU pixels with calculated values. Three full custom visits (`3466b9b9ce1d49a18ea0b6ec89314899`, `a07477dd21914dc7988cf7214f13f1d9`, `6c79f93d8c3e4aa897bcd56139d97fee`) completed with the flat area environment and 16× anisotropy at the initial capture. Direct image equivalence, the visual effect of filtering on oblique geometry, mapped normals and named reflection textures still need comparison with Godot.

## December 18 area map and live comparison

With the renderer at `553e248` both clients completed the ground click, camera turn, walk while turning, hover, Tab, Examine, area transfer, disconnect, rejoin and final shutdown in all six runs. The HUD map check opens the real control and verifies a fresh view in each state. Each first area showed 15 explored tiles, the destination showed nine, and rejoining showed nine. The first pair's screenshots show the player marker over the explored terrain at zoom 16 in all three states. Each desktop owns its view counter. Pins, zoom controls and other map layouts remain untested.

The paired runs used 1280 × 800 on secondary screen 2, full grass, VSync off, a 160 FPS cap, the verified native runtime and four point shadows. A separate client remained at the menu. The table gives medians of per-run mean / p95 / p99 in milliseconds. Full windows include population changes. Matched samples require the indicated instance count, 32 lights, four shadows and 336 emitters for at least 30 frames and at least half the phase. Parentheses give qualifying runs. A dash means none. The custom client was slower in mean wall time for both matched walk populations. The matched sets are small.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 18.606 / 21.568 / 22.764 | 13.359 / 16.213 / 17.217 | — | 12.930 / 16.378 / 19.489 (2) | 18.606 / 21.568 / 22.764 (3) | 13.239 / 16.081 / 17.217 (1) |
| Walk | 19.719 / 24.839 / 35.174 | 15.529 / 18.998 / 31.249 | 19.426 / 24.711 / 28.601 (1) | 16.457 / 20.840 / 32.373 (2) | 18.280 / 21.311 / 24.261 (1) | 14.481 / 16.928 / 20.120 (1) |
| Orbit | 19.769 / 22.655 / 25.442 | 14.128 / 16.529 / 20.167 | 19.769 / 22.655 / 25.442 (1) | 14.128 / 16.235 / 18.574 (1) | 19.480 / 22.310 / 24.277 (2) | 14.058 / 16.529 / 20.167 (1) |
| Busy | 20.429 / 25.027 / 26.830 | 15.148 / 19.856 / 23.041 | 20.273 / 25.710 / 28.357 (1) | 14.980 / 18.292 / 23.041 (1) | 20.515 / 23.867 / 25.784 (2) | 14.383 / 20.110 / 23.398 (1) |

From full idle to walk the change was 1.113 ms on custom and 2.170 ms on Godot. These times describe the current clients with remaining image and feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.666 / 4.070 / 4.659 | 2.157 / 2.413 / 2.448 | 0.558 / 0.603 / 0.635 | 1.572 / 2.380 / 2.625 | 0.986 / 1.004 / 1.010 | 0.279 / 0.318 / 0.384 | 0.178 / 0.370 / 0.417 | 3.599 / 4.300 / 4.696 | 4.002 / 4.224 / 4.286 |
| Walk | 3.812 / 4.474 / 9.475 | 2.189 / 2.496 / 2.922 | 0.543 / 0.605 / 0.641 | 1.719 / 2.654 / 3.416 | 1.093 / 1.298 / 1.343 | 0.278 / 0.306 / 0.437 | 0.078 / 0.081 / 0.213 | 3.513 / 4.158 / 5.227 | 4.134 / 4.337 / 4.476 |
| Orbit | 3.823 / 4.414 / 4.596 | 2.243 / 2.428 / 2.566 | 0.559 / 0.632 / 0.676 | 1.753 / 2.592 / 3.242 | 1.097 / 1.294 / 1.341 | 0.277 / 0.305 / 0.384 | 0.086 / 0.211 / 0.338 | 3.630 / 4.280 / 4.412 | 4.116 / 4.387 / 4.493 |
| Busy | 4.021 / 4.717 / 9.018 | 2.281 / 2.510 / 2.812 | 0.553 / 0.606 / 0.661 | 1.919 / 3.058 / 3.563 | 1.133 / 1.302 / 1.348 | 0.285 / 0.335 / 0.445 | 0.075 / 0.082 / 0.083 | 3.520 / 4.244 / 5.195 | 4.139 / 4.435 / 4.522 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `b402b304f50b443aa9187c25f124272c` | 0 / 120 / 120 | 0 / 73 / 73 | 0 / 120 / 120 | 36 / 72 / 108 |
| Godot | `6c853d9f8c3841b1bec73f90e38e6d45` | 120 / 0 / 120 | 77 / 0 / 77 | 120 / 0 / 120 | 142 / 3 / 145 |
| Godot | `7fef378c0bfe46d0b82ba90b3f9714ae` | 120 / 0 / 120 | 92 / 0 / 92 | 0 / 0 / 120 | 23 / 63 / 138 |
| Custom | `8bf30adabc904ab6a1bb49a30c0ee3a1` | 0 / 120 / 120 | 29 / 0 / 68 | 0 / 120 / 120 | 9 / 66 / 107 |
| Custom | `370b6e77f3f6483a95a738172ea1fa7d` | 0 / 120 / 120 | 54 / 19 / 73 | 120 / 0 / 120 | 79 / 20 / 110 |
| Godot | `cf87031786a24191b889cadb251165fd` | 50 / 70 / 120 | 30 / 65 / 95 | 0 / 120 / 120 | 69 / 79 / 148 |

## December 18 native resource reads

Rigid terrain, props and actor poses now read mesh, override and skin references through Godot's typed method bindings. The pinned engine returns an owning reference. A scoped wrapper releases it on success and every rejection. The actor check retains the mesh through its surface count call. The reader keeps no object pointers between calls. The separate v2 filename lets an existing client keep its original nonreloadable module. Startup verifies the new file and the host records its digest. The normal client remains independently selectable at launch.

Both secondary-display area checks verified exact resource identities and stable reference counts over 32 repeated admitted, missing-override and skinned reads through each reader. Existing mask, reparenting, changed material, changed mesh, visibility, cast and pose checks also passed. The timed client still checks the active replicated identity, area and eligibility before drawing.

Three ordinary custom checks per version used the same verified runtime and four-shadow setup as the scenery comparison below. Full phase timings are medians of per-visit mean / p95 / p99 in milliseconds. The five stages split admission. Total preparation includes admission. Quantiles and medians cannot be added. The scene population varied between visits.

| Phase | Reader | Terrain | Replication | Props | Actor packet | Actor list | All admission | All preparation | Wall |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | Before | 0.793 / 0.925 / 0.977 | 0.496 / 0.528 / 0.678 | 0.217 / 0.263 / 0.270 | 0.619 / 0.673 / 0.720 | 0.158 / 0.173 / 0.206 | 2.288 / 2.544 / 2.849 | 3.782 / 4.134 / 4.602 | 17.413 / 20.628 / 21.645 |
| Idle | Direct | 0.700 / 0.834 / 0.880 | 0.482 / 0.520 / 0.543 | 0.182 / 0.224 / 0.226 | 0.532 / 0.596 / 0.615 | 0.152 / 0.167 / 0.175 | 2.063 / 2.319 / 2.440 | 3.568 / 4.229 / 4.371 | 18.090 / 20.437 / 21.808 |
| Walk | Before | 0.843 / 0.955 / 1.258 | 0.495 / 0.539 / 0.689 | 0.238 / 0.280 / 0.365 | 0.626 / 0.711 / 0.821 | 0.148 / 0.169 / 0.245 | 2.358 / 2.813 / 3.140 | 3.934 / 4.634 / 5.515 | 20.245 / 24.559 / 36.428 |
| Walk | Direct | 0.742 / 0.868 / 0.959 | 0.480 / 0.525 / 0.560 | 0.190 / 0.223 / 0.256 | 0.550 / 0.626 / 0.676 | 0.150 / 0.169 / 0.190 | 2.136 / 2.392 / 2.497 | 3.688 / 4.208 / 8.936 | 18.570 / 23.690 / 34.374 |
| Orbit | Before | 0.859 / 0.957 / 1.115 | 0.501 / 0.550 / 0.586 | 0.246 / 0.287 / 0.315 | 0.641 / 0.720 / 0.897 | 0.150 / 0.174 / 0.230 | 2.408 / 2.678 / 2.938 | 4.021 / 4.697 / 6.028 | 19.427 / 23.416 / 28.954 |
| Orbit | Direct | 0.794 / 0.895 / 1.155 | 0.492 / 0.539 / 0.649 | 0.204 / 0.230 / 0.255 | 0.552 / 0.635 / 0.674 | 0.149 / 0.174 / 0.195 | 2.194 / 2.496 / 2.681 | 3.708 / 4.219 / 4.427 | 18.553 / 21.255 / 23.815 |
| Busy | Before | 0.876 / 0.966 / 1.004 | 0.510 / 0.554 / 0.692 | 0.254 / 0.285 / 0.376 | 0.652 / 0.735 / 0.782 | 0.154 / 0.176 / 0.205 | 2.457 / 2.679 / 2.973 | 4.173 / 4.789 / 9.337 | 21.175 / 25.617 / 30.526 |
| Busy | Direct | 0.790 / 0.884 / 1.085 | 0.494 / 0.536 / 0.556 | 0.208 / 0.233 / 0.248 | 0.591 / 0.658 / 0.766 | 0.152 / 0.172 / 0.185 | 2.247 / 2.458 / 2.714 | 3.958 / 4.642 / 8.384 | 20.523 / 25.141 / 31.540 |

Before runs used `b9547f77fbdf4dda9d5dac7c11935025`, `501ea3dc20ff44eb906dcd8f0c1e2f8c`, `5023033a84dd40a780ff3cbc3d018aa9`. Direct runs used `bafc90abe47744918e0ceb11262f5a04`, `f5889008797c4814a7dd835b74253567`, `eef3839d1b084266a1904cbda6023793`.

Walking admission fell by 0.222 ms and full preparation by 0.246 ms. The larger wall time difference cannot be attributed to this change. The direct runs included two walk frames with roster changes across three runs versus one before, and the preparation p99 rose. Idle wall time and busy p99 also rose. Detailed stage counters run only under `-DenseRendererCheck`.

## December 18 scenery shadows and reflection masks

Alloy's `Pass/CasterPass.Cube.cs` and `Pass/CasterPass.List.cs` account for faces a caster just left. At `8317fcb` each actor face holds the previous ordered command groups. The custom pass checks membership and the exact pose bytes referenced by each group, including skin palettes and cutout opacity. Interleaved ranges can include an unrelated part and cause an extra update. Moving a lamp or changing its range still refreshes that slot's six faces.

In both area checks one triangle stayed on the four negative X faces while the other moved within its faces, crossed a seam, left the lights and returned. The custom pass refreshed 4, 5, 4 and 4 faces respectively. All four images matched submitting both actors on all 24 faces. This saves work for isolated motion. The live walks below retained **zero occupied actor faces** during updates. The crowd kept those faces changing.

The custom depth pass now keeps separate terrain and prop ranges on the GPU. Each occupied face draws opaque rigid terrain once and opaque rigid props once. Cutouts and weighted meshes retain their material and pose bindings. An empty group draws nothing and the face still clears. In both offline areas moving one lamp took 12 scenery draws, down from 192, with byte-identical images and no new span uploads during light movement, reorder or replacement.

Live run `8f3a19af38d943129a7a1e716cbe9f2b` before grouping drew 26,640 scenery batches on 444 faces. In the first grouped run exactly 444 faces took 888 draws. The next two runs took 840 draws on 420 faces and 768 on 384. Each walk had one slot change and 63–73 lamp position changes. The counters include the time waiting for movement and for the result to settle. The timing windows include displayed motion only.

At `a6fd432` ordinary native scene reflections use texture alpha for surface specularity, roughness and metallic tint. Instance opacity still drives the fade. The GPU check covers a zero-alpha reflective texel at both fragment quality levels, a partial mask, white environment, a fade over the scene and switching the mask off without rebuilding actor geometry. The adjacent standard surface stays magenta. This checks selected pixels against the material equations. Direct material comparisons, named maps, authored normals, quality-one vertex interpolation and sampler differences remain open.

The following comparison reuses the preceding three Godot reference visits and three new custom visits with the same settings. All six joined, walked, turned, checked hover, group highlight and Examine, traveled, disconnected and rejoined with a clean shutdown. The 1280 × 800 captures on screen 2 show similar terrain, braziers, props and UI. Both show a black triangular gap beside the water. Character placement and lighting differ. The camera captures are from separate sessions.

Entries show medians of per-run mean / p95 / p99 wall time in milliseconds. The verified runtime used full grass, four active shadows, VSync off and a 160 FPS cap. Full windows include population changes. Matching requires the indicated instance count, 32 lights, four active shadows and 336 emitters for at least half the phase and 30 frames. Parentheses show qualifying runs. A dash means no match. The individual matched walks are too few to infer a trend. The large draw reduction has yet to produce a repeatable end-to-end speedup.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 17.706 / 20.406 / 23.382 | 11.638 / 14.730 / 15.648 | — | 11.056 / 13.136 / 15.123 (2) | 18.113 / 21.229 / 24.071 (2) | 12.246 / 14.977 / 15.648 (1) |
| Walk | 19.205 / 23.994 / 34.593 | 14.947 / 18.606 / 30.189 | 19.943 / 26.920 / 27.978 (1) | 13.144 / 16.543 / 21.138 (1) | 18.024 / 22.789 / 23.705 (1) | 14.947 / 18.850 / 30.189 (1) |
| Orbit | 18.768 / 21.822 / 26.037 | 14.972 / 17.420 / 20.115 | 19.008 / 21.812 / 25.497 (2) | 14.623 / 17.602 / 20.128 (1) | — | 14.972 / 16.724 / 20.134 (1) |
| Busy | 19.629 / 24.170 / 27.921 | 15.069 / 18.683 / 20.447 | 19.856 / 23.645 / 25.726 (3) | 16.318 / 20.405 / 21.761 (1) | — | 14.991 / 18.380 / 19.963 (1) |

From full idle to walk the change was 1.499 ms on custom and 3.309 ms on Godot. These times describe the current clients with remaining image and feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.849 / 4.304 / 4.712 | 2.348 / 2.617 / 2.692 | 0.538 / 0.591 / 0.630 | 1.534 / 2.318 / 2.527 | 0.989 / 1.002 / 1.100 | 0.264 / 0.288 / 0.328 | 0.182 / 0.321 / 0.392 | 3.531 / 4.191 / 4.541 | 4.023 / 4.263 / 4.300 |
| Walk | 3.950 / 4.538 / 9.675 | 2.343 / 2.586 / 3.012 | 0.521 / 0.599 / 0.647 | 1.716 / 2.700 / 3.315 | 1.125 / 1.290 / 1.367 | 0.261 / 0.291 / 0.324 | 0.083 / 0.081 / 0.308 | 3.431 / 4.041 / 4.600 | 4.137 / 4.397 / 4.431 |
| Orbit | 4.043 / 4.570 / 7.519 | 2.395 / 2.681 / 3.135 | 0.554 / 0.607 / 0.740 | 1.775 / 2.586 / 3.298 | 1.115 / 1.301 / 1.346 | 0.256 / 0.272 / 0.282 | 0.080 / 0.082 / 0.087 | 3.535 / 4.116 / 4.339 | 4.138 / 4.384 / 4.439 |
| Busy | 4.109 / 4.591 / 9.303 | 2.413 / 2.644 / 2.778 | 0.538 / 0.608 / 0.644 | 1.862 / 2.709 / 3.161 | 1.159 / 1.359 / 1.394 | 0.262 / 0.282 / 0.293 | 0.077 / 0.080 / 0.080 | 3.497 / 4.154 / 4.497 | 4.157 / 4.402 / 4.460 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `c536e4a01a804ea1b6e7d0f144ac5ef1` | 0 / 0 / 120 | 0 / 0 / 73 | 34 / 0 / 120 | 60 / 0 / 112 |
| Custom | `1153fa9fcb8842c590ce6cff8363491c` | 0 / 120 / 120 | 50 / 19 / 69 | 81 / 39 / 120 | 102 / 10 / 112 |
| Custom | `28b9572d8a5f4f62ac2dcf670c55d553` | 0 / 120 / 120 | 10 / 53 / 63 | 101 / 0 / 120 | 70 / 0 / 107 |
| Godot | `8cdec4aff5354c95bb3a9ed29cfb6efd` | 120 / 0 / 120 | 104 / 0 / 104 | 86 / 0 / 120 | 42 / 15 / 145 |
| Godot | `bf8b194659d344699234ddd54efb19b0` | 0 / 120 / 120 | 0 / 87 / 87 | 0 / 120 / 120 | 0 / 141 / 141 |
| Godot | `cc67c20fffc24717977d57eae42c4181` | 120 / 0 / 120 | 32 / 0 / 85 | 52 / 0 / 120 | 101 / 25 / 126 |

### Main-thread intervals

Separate diagnostics `e76a8689953e4ad88b24bad0e73509e9` (custom) and `bc412f1257214e22bf67c94268c810fe` (Godot) recorded 881 frames across the four phases. These visits are outside the timing tables above. Their populations and roster changes varied. Use these numbers to locate work within a frame. Matched population results are in the preceding table.

The check timestamps the process signal, a late process callback, the pre-draw signal and the first physics signal before the next process signal. When physics does not tick, the final interval is zero. The pre-draw sample must have the same custom frame tag as the displayed trial sample. Asynchronous post-draw callbacks can cross a frame boundary and are excluded. The four mean intervals add up to the phase wall mean within 0.006 ms. The independent wall timer starts in the trial code. Custom preparation is already inside the late-to-pre-draw interval. Intervals include any scheduling and waits.

| Renderer | Phase | Frames | Process to late (ms) | Late to pre-draw | Pre-draw to physics | Physics to process | Custom preparation (included in late to pre-draw) | Wall mean |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Custom | Idle | 120 | 11.243 | 5.048 | 0.027 | 1.842 | 3.851 | 18.165 |
| Custom | Walk | 68 | 12.989 | 5.881 | 0.027 | 2.411 | 4.286 | 21.308 |
| Custom | Orbit | 120 | 11.718 | 5.641 | 0.028 | 2.565 | 4.135 | 19.952 |
| Custom | Busy | 110 | 11.591 | 5.807 | 0.028 | 2.893 | 4.213 | 20.319 |
| Godot | Idle | 120 | 8.039 | 1.158 | 0.511 | 1.111 | — | 10.820 |
| Godot | Walk | 83 | 12.725 | 1.199 | 0.107 | 2.083 | — | 16.115 |
| Godot | Orbit | 120 | 10.660 | 1.242 | 0.277 | 1.959 | — | 14.138 |
| Godot | Busy | 140 | 11.697 | 1.277 | 0.230 | 2.303 | — | 15.507 |

On this walk the process-to-late interval averaged 12.989 ms for custom and 12.725 ms for Godot. The late-to-pre-draw interval averaged 5.881 and 1.199 ms. Custom preparation accounted for 4.286 ms of that interval. Current admission checks and pose preparation are the clearest remaining CPU costs to investigate. Preserve the per-frame replicated world, identity, visibility and removal checks.

## December 18 actor packing and group highlights

At `4cc5a65` adjacent retained rigid poses copy together. Verified material entries get new offsets in the compact pose table. An unchanged single-instance caster list can keep its commands after a roster change. Merged groups still rebuild from the current admitted parts. Both area checks compared reordered owners, changes in casting flags, blend modes, shared materials and skin palettes against fresh custom records.

Each `--bench=actors` check takes 100 alternating pairs after eight warmups, keeping 752 parts as a 48th actor joins or leaves. This measures CPU collection and preparation. Times are mean / p95 / p99 in milliseconds.

| Area | Previous retained | Retained after packing | Full rebuild in same run |
| --- | --- | --- | --- |
| dense_a | 7.257 / 7.822 / 7.989 | 5.378 / 5.794 / 6.315 | 12.850 / 13.510 / 16.472 |
| dense_b | 7.495 / 8.043 / 8.199 | 5.451 / 5.954 / 6.238 | 12.832 / 13.900 / 15.413 |

The four custom walk frames with a roster change retained 752 parts. Actor preparation took 6.003–6.222 ms and the complete frames took 23.912–34.454 ms. Across all four phases, 12 changes took 5.620–6.500 ms for actors. CPU collection remains significant and the full custom walk is still slower.

Outside the timed windows each client picked the same brazier, held and released hover, exercised the Tab action through the native key policy and physics sweep, then received the matching Examine panel. All six visits highlighted all 127–129 eligible owners and cleared the glow. The three isolated custom group passes changed 212,686, 190,819 and 216,132 RGB pixels. Removing one replicated owner from a copy of the admission list excluded only its geometry and preserved every other pose row. The images show labels and colored glow in both clients. Actors move between runs and pulse and label opacity differ, so these checks do not establish pixel parity.

Six loopback visits used the verified runtime at 1280 × 800 on secondary screen 2 with full grass, VSync off, a 160 FPS cap and four active shadows. The separate menu client stayed open. Values below are medians of each run's mean / p95 / p99 in milliseconds. Full windows include population changes. A matched window needs the indicated population, 32 admitted lights, four active point shadows and 336 emitters for at least 30 frames and at least half of the phase. Parentheses give qualifying run counts. A dash indicates none. Single-run comparisons are tentative.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 16.872 / 19.699 / 22.919 | 11.638 / 14.730 / 15.648 | 17.247 / 20.334 / 22.919 (3) | 11.056 / 13.136 / 15.123 (2) | — | 12.246 / 14.977 / 15.648 (1) |
| Walk | 19.963 / 25.918 / 36.653 | 14.947 / 18.606 / 30.189 | 19.953 / 24.408 / 35.273 (2) | 13.144 / 16.543 / 21.138 (1) | 19.249 / 26.118 / 28.324 (1) | 14.947 / 18.850 / 30.189 (1) |
| Orbit | 19.393 / 22.616 / 24.191 | 14.972 / 17.420 / 20.115 | 19.393 / 22.616 / 24.191 (3) | 14.623 / 17.602 / 20.128 (1) | — | 14.972 / 16.724 / 20.134 (1) |
| Busy | 20.237 / 24.659 / 27.674 | 15.069 / 18.683 / 20.447 | 20.103 / 24.691 / 26.082 (2) | 16.318 / 20.405 / 21.761 (1) | — | 14.991 / 18.380 / 19.963 (1) |

From full idle to walk the change was 3.091 ms on custom and 3.309 ms on Godot. These times describe the current clients with remaining image and feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.745 / 4.225 / 4.545 | 2.247 / 2.536 / 2.607 | 0.543 / 0.584 / 0.604 | 1.516 / 2.261 / 2.473 | 0.959 / 1.002 / 1.215 | 0.268 / 0.293 / 0.378 | 0.139 / 0.306 / 0.378 | 3.531 / 4.191 / 4.541 | 4.023 / 4.263 / 4.300 |
| Walk | 3.970 / 4.580 / 9.429 | 2.358 / 2.634 / 2.959 | 0.533 / 0.604 / 0.675 | 1.750 / 2.633 / 3.201 | 1.075 / 1.251 / 1.326 | 0.274 / 0.327 / 0.384 | 0.075 / 0.082 / 0.090 | 3.431 / 4.041 / 4.600 | 4.137 / 4.397 / 4.431 |
| Orbit | 3.970 / 4.474 / 4.889 | 2.362 / 2.602 / 2.820 | 0.546 / 0.600 / 0.625 | 1.731 / 2.547 / 3.126 | 1.036 / 1.246 / 1.358 | 0.267 / 0.289 / 0.349 | 0.102 / 0.294 / 0.332 | 3.535 / 4.116 / 4.339 | 4.138 / 4.384 / 4.439 |
| Busy | 4.086 / 4.664 / 9.006 | 2.401 / 2.679 / 2.776 | 0.546 / 0.608 / 0.648 | 1.860 / 2.664 / 3.086 | 1.095 / 1.268 / 1.332 | 0.272 / 0.302 / 0.432 | 0.076 / 0.079 / 0.081 | 3.497 / 4.154 / 4.497 | 4.157 / 4.402 / 4.460 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Godot | `8cdec4aff5354c95bb3a9ed29cfb6efd` | 120 / 0 / 120 | 104 / 0 / 104 | 86 / 0 / 120 | 42 / 15 / 145 |
| Custom | `29956960f10e41508f6b4268968023f1` | 67 / 53 / 120 | 66 / 0 / 66 | 120 / 0 / 120 | 79 / 30 / 109 |
| Custom | `d23b43ee003e4fc19dd8d4d61e1ce0b7` | 120 / 0 / 120 | 77 / 0 / 77 | 120 / 0 / 120 | 45 / 0 / 111 |
| Godot | `bf8b194659d344699234ddd54efb19b0` | 0 / 120 / 120 | 0 / 87 / 87 | 0 / 120 / 120 | 0 / 141 / 141 |
| Godot | `cc67c20fffc24717977d57eae42c4181` | 120 / 0 / 120 | 32 / 0 / 85 | 52 / 0 / 120 | 101 / 25 / 126 |
| Custom | `96bd4c6143cf4b1295e424ce2adc8024` | 120 / 0 / 120 | 30 / 39 / 69 | 88 / 32 / 120 | 110 / 0 / 110 |

## December 18 prop tint and blend changes

The diagnostic custom run `ae0c4fa8bd454befb18d33c94e82af27` identified 29 full prop rebuilds during 120 idle frames. On the 19 tint changes, preparing terrain and props averaged 4.70 ms. On the 10 blend changes it averaged 4.72 ms. Six more tint changes in the busy phase averaged 4.61 ms. These timings include both scenery streams and exclude scene admission and actor preparation.

At `fa55b58`, a validated rigid prop retains its pose address while its material fades. Tint-only changes upload the revised pose data without touching shadow commands. A blend change regroups color draws and casters using original source order and the existing geometry and texture identities. Only adjacent pose rows can share one run. Mesh, texture, transform, visibility or owner changes still go through full validation. The GPU check compares five transitions on three overlapping instances with cold draws in both areas. The full images were identical. Color-only changes refreshed zero scenery shadow faces. Changes involving the caster mode refreshed 24.

Run `.\run.ps1 -Admitted -Options @('--check','--area=dense_a','--bench=props')` from this directory, then repeat with `dense_b`. The benchmark changes one opaque part of the 512-part fixture. It alternates which path runs first, verifies ordered effective draw inputs against reconstruction, discards eight warmup pairs and times 100 pairs. Values show mean / p95 / p99 in ms for prop preparation alone. Neither render submission nor GPU time is included.

| Change | Complete reconstruction | Retained layout |
| --- | --- | --- |
| Dense A tint | 3.328 / 3.537 / 3.642 | 0.023 / 0.031 / 0.038 |
| Dense A blend | 3.341 / 3.578 / 3.934 | 0.592 / 0.630 / 0.645 |
| Dense B tint | 3.341 / 3.515 / 3.577 | 0.023 / 0.030 / 0.033 |
| Dense B blend | 3.364 / 3.600 / 3.760 | 0.602 / 0.647 / 0.693 |

The host rejected custom run `f610dd9b299e468898c6a365a0e0a98a` because the offline benchmark source changed during the check. The comparison excludes the rejected visit.

Across the three accepted custom runs, ten measured busy frames contained a tint update. Terrain and prop preparation on those frames averaged 0.371 ms and peaked at 0.404 ms. No complete scenery rebuild occurred in any of the four timed phases. No live blend transition fell within those windows, so the blend comparison above is controlled only. Roster changes still cost time. Four walk samples with a recorded actor layout change took 7.12–7.90 ms in actor preparation and 27.52–34.89 ms for the whole frame.

The full windows retain population changes. A matched window needs at least 30 frames and at least half of the phase at the indicated population, 32 admitted lights, four active shadows and 336 emitters. The table reports medians of run means, p95s and p99s in milliseconds. Counts in parentheses show how many runs qualified. All six runs used 1280 × 800 on secondary screen 2, full grass, verified native runtime, VSync off, a 160 FPS cap and four active shadows. A separate menu client remained open. Each visit checked interaction, travel, disconnect and rejoin.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 17.279 / 20.551 / 21.449 | 14.084 / 16.982 / 19.020 | 15.941 / 18.319 / 19.335 (2) | 14.017 / 17.266 / 19.721 (2) | 17.279 / 20.551 / 21.449 (1) | 14.084 / 16.982 / 18.837 (1) |
| Walk | 19.201 / 24.046 / 34.888 | 15.854 / 19.874 / 30.515 | 17.490 / 21.252 / 34.618 (2) | 15.813 / 19.421 / 23.135 (3) | 21.690 / 25.620 / 36.195 (1) | — |
| Orbit | 19.036 / 21.439 / 23.325 | 15.035 / 18.679 / 20.459 | 17.231 / 19.054 / 20.166 (2) | 14.320 / 17.199 / 19.780 (2) | — | 15.759 / 19.792 / 20.459 (1) |
| Busy | 19.350 / 23.090 / 28.469 | 15.274 / 18.584 / 20.694 | 18.194 / 23.090 / 28.469 (1) | 15.192 / 18.976 / 20.139 (1) | 19.350 / 23.034 / 27.289 (1) | 14.936 / 18.188 / 22.231 (2) |

From full idle to walk the change was 1.922 ms on custom and 1.770 ms on Godot. These times describe the current clients with remaining image and feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.798 / 4.211 / 5.232 | 2.281 / 2.536 / 2.677 | 0.544 / 0.600 / 0.694 | 1.432 / 2.121 / 2.450 | 0.934 / 0.956 / 0.965 | 0.283 / 0.310 / 0.372 | 0.110 / 0.312 / 0.387 | 3.483 / 4.158 / 4.352 | 4.043 / 4.262 / 4.310 |
| Walk | 3.964 / 4.408 / 10.949 | 2.319 / 2.677 / 3.002 | 0.534 / 0.582 / 0.635 | 1.622 / 2.547 / 3.094 | 1.093 / 1.255 / 1.318 | 0.286 / 0.314 / 0.389 | 0.085 / 0.086 / 0.322 | 3.477 / 4.152 / 4.522 | 4.152 / 4.386 / 4.618 |
| Orbit | 3.895 / 4.368 / 4.635 | 2.350 / 2.598 / 2.784 | 0.542 / 0.582 / 0.614 | 1.756 / 2.639 / 2.822 | 1.014 / 1.238 / 1.319 | 0.281 / 0.302 / 0.317 | 0.121 / 0.300 / 0.332 | 3.555 / 4.201 / 4.312 | 4.114 / 4.381 / 4.509 |
| Busy | 4.020 / 4.532 / 4.664 | 2.387 / 2.651 / 2.789 | 0.550 / 0.616 / 0.663 | 1.899 / 2.714 / 3.184 | 1.098 / 1.265 / 1.311 | 0.285 / 0.307 / 0.348 | 0.076 / 0.081 / 0.082 | 3.434 / 4.039 / 4.273 | 4.175 / 4.476 / 4.545 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `5e5962abe58447528404e2031d245d9c` | 120 / 0 / 120 | 92 / 0 / 92 | 120 / 0 / 120 | 126 / 0 / 126 |
| Godot | `9fce6bf9d44e48d78670323e9218bb56` | 120 / 0 / 120 | 72 / 13 / 85 | 120 / 0 / 120 | 99 / 43 / 142 |
| Custom | `5ccfe8a20f7b45e88c8e408451a9b76b` | 0 / 120 / 120 | 19 / 31 / 62 | 0 / 0 / 120 | 19 / 34 / 98 |
| Godot | `1572a3cc85d64854a3c5c93b5c9353a8` | 0 / 120 / 120 | 53 / 32 / 85 | 6 / 114 / 120 | 0 / 142 / 142 |
| Custom | `2ee32158dad24bb0ad0d766289cff49c` | 108 / 0 / 120 | 76 / 0 / 76 | 120 / 0 / 120 | 0 / 116 / 116 |
| Godot | `b32053f213a94e0ab06de12ad1c97eca` | 120 / 0 / 120 | 71 / 16 / 87 | 98 / 0 / 120 | 59 / 95 / 154 |

For matched 128-instance walks the two qualifying custom trials spent 3.825 ms preparing the frame, 1.597 ms recording world draws and 1.080 ms on the world GPU pass by the same median-of-means measure. The three Godot trials spent 3.465 ms CPU and 4.168 ms GPU on the viewport including the world. The custom mean wall time was 1.677 ms longer, with a p99 gap of 11.483 ms. One busy run per client qualified at 128 instances. A long walk tail, roster changes and incomplete image parity remain open.

## December 18 retained actor draws and material lighting

The actor stream now follows Alloy's separation of resident draw records from per-view submission. On an arrival or departure the packet reader first validates the remaining actors against this frame's allowed list. A part can borrow its previous draw only after geometry, material identity, pose offset and live material checks. A second instance joining the same group converts a borrowed draw back into a group. Actors that leave the roster lose their records. The regression compares the resulting pose bytes, batches and caster lists against reconstruction.

| Actor preparation test | Mean / p95 / p99 in ms |
| --- | --- |
| Prior retained path, 752 surviving parts | 11.477 / 12.309 / 15.936 |
| Retained draws at `75e600c`, Dense A | 7.000 / 7.575 / 7.816 |
| Reconstruct every actor, same Dense A run | 12.233 / 12.868 / 13.536 |
| Retained draws at `75e600c`, Dense B | 6.937 / 7.384 / 7.955 |
| Reconstruct every actor, same Dense B run | 12.071 / 12.665 / 13.232 |

Each test alternated 100 pairs after warmup. This synthetic workload assigns 16 private materials per actor. It measures collection and layout preparation, excluding GPU work. In live runs `d34e7f1072a14d43aee3374329eb2e9d` and `fdb71ad570424323b71e39af4947b900` six roster changes each took 8.77–10.47 ms and 6.62–7.22 ms respectively in actor preparation. These events had different populations. Full frames still took 26.24–35.86 ms in the latter run.

At `936aba0` the installed object check supplies the same ambient and directional light to both renderers. The original check used a fixed vertex fill on custom. That mismatch affected the test itself. Repeating the comparison after the material changes gave the following results against Godot at 960 × 720. The error is the average absolute difference per RGB channel over the union of the two masks.

| Installed object | Mask intersection / union | Earlier error out of 255 | Equal lighting error out of 255 |
| --- | --- | --- | --- |
| Closed door | 99.87% | 22.08 | 5.81 |
| Opening door | 99.85% | 22.48 | 5.92 |
| Open door | 99.92% | 23.38 | 9.80 |
| Dropped armor | >99.99% | 8.60 | 5.20 |

The live color pass at `b98067c` stores the native ambient and emission terms after the pose buffer. A mixed draw can use different materials on the same mesh and texture. A stationary prop can update only its lighting data. Shader selection, texture changes and scene retirement invalidate the appropriate records. Enabled emission is read from the actual shader parameter, including hover changes. Opacity is checked directly because a batched fade can bypass the albedo setter.

At `d1f8680` ordinary unmapped native surfaces also use direct highlights, the two fragment quality levels, translucent lighting, and the area environment texture or cubemap. The Dense A and Dense B pixel checks exercise mixed instancing, ambient versus direct diffuse, uniform-only emission, red and blue environment swaps and direct highlights on a channel with zero diffuse. The live draw in `dcbca4ebc8124ef9b3e44686950de309` used 1,285 native materials including 570 on the standard shading path, and a 2D scene environment. The black gap beside the water is visible in both clients. Masked and named reflections, normal and detail maps, anisotropic sampling, weather, water, full HDR, directional shadows and differences in grass shading still need work. Quality 1 currently computes environment UVs per fragment.

## December 18 live comparison with native materials

At `75a64a3` a surface revision lets the client skip repeated texture, shading and material reads while the tint is unchanged and emission is disabled. In two 128-instance walks without roster changes, the time checking actor materials fell from 0.916 ms at `d1f8680` to 0.540 ms. These are individual walks. The runs below include the full scene and roster changes. The last pair also records scenery invalidation reasons at `e11ed99`.

The two launch choices used 1280 × 800 on secondary screen 2, full grass, VSync off, 160 FPS cap, four active point shadows, 32 admitted lights and the verified native runtime. A separate client remained at its menu. Each final report confirmed a walk, camera turn, walk while turning, hover and Examine, travel, disconnect, rejoin and clean shutdown. The table gives medians of per-run mean / p95 / p99 in milliseconds. Full windows include population changes. Each populated matched cell gives the number of qualifying runs in parentheses. A match requires the indicated instance count, 32 lights, four shadows and 336 emitters for at least 30 frames and at least half the phase. A dash means no qualifying run. Single runs provide limited evidence.

| Phase | Full custom | Full Godot | 128 custom | 128 Godot | 129 custom | 129 Godot |
| --- | --- | --- | --- | --- | --- | --- |
| Idle | 17.755 / 21.518 / 23.984 | 13.353 / 15.774 / 17.762 | 17.518 / 20.584 / 22.617 (3) | 13.230 / 16.000 / 17.288 (3) | 19.348 / 23.559 / 25.213 (1) | — |
| Walk | 19.040 / 23.190 / 34.733 | 15.673 / 19.542 / 34.915 | 18.751 / 22.966 / 36.799 (3) | 12.006 / 14.311 / 17.489 (1) | — | — |
| Orbit | 19.748 / 23.590 / 25.138 | 14.788 / 17.515 / 19.870 | 20.301 / 24.001 / 26.666 (2) | 14.641 / 17.756 / 19.953 (3) | — | — |
| Busy | 20.962 / 26.087 / 34.639 | 15.296 / 19.715 / 22.354 | — | 14.854 / 19.574 / 20.766 (3) | 19.705 / 23.293 / 24.970 (1) | — |

From full idle to walk the change was 1.285 ms on custom and 2.320 ms on Godot. Only one reference walk passed the 128-instance threshold, and no custom busy run did. The full windows show the cost with changing populations and remaining feature differences.

| Phase | Custom preparation | Of which admission | Of which actor checks | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 4.192 / 8.085 / 8.361 | 2.265 / 2.523 / 2.816 | 0.554 / 0.599 / 0.633 | 1.518 / 2.188 / 2.528 | 0.948 / 1.024 / 1.240 | 0.266 / 0.284 / 0.358 | 0.089 / 0.191 / 0.314 | 3.514 / 4.210 / 4.595 | 4.041 / 4.281 / 4.337 |
| Walk | 3.870 / 4.383 / 4.774 | 2.298 / 2.531 / 2.878 | 0.547 / 0.591 / 0.611 | 1.645 / 2.456 / 2.790 | 1.080 / 1.265 / 1.315 | 0.272 / 0.318 / 0.408 | 0.088 / 0.184 / 0.345 | 3.480 / 4.188 / 5.000 | 4.151 / 4.396 / 4.508 |
| Orbit | 3.998 / 4.490 / 4.847 | 2.369 / 2.614 / 2.867 | 0.541 / 0.595 / 0.635 | 1.749 / 2.585 / 3.033 | 1.023 / 1.225 / 1.292 | 0.268 / 0.286 / 0.347 | 0.123 / 0.311 / 0.390 | 3.517 / 4.132 / 4.361 | 4.142 / 4.395 / 4.503 |
| Busy | 4.337 / 8.008 / 10.848 | 2.395 / 2.627 / 2.852 | 0.548 / 0.623 / 0.657 | 1.865 / 2.745 / 3.244 | 1.103 / 1.292 / 1.353 | 0.272 / 0.296 / 0.371 | 0.076 / 0.080 / 0.081 | 3.469 / 4.040 / 4.284 | 4.158 / 4.415 / 4.492 |

These are full-window measurements in milliseconds. The custom viewport covers composition and UI. The Godot viewport includes its world. Preparation includes both admission and actor checks. CPU and GPU work overlaps, so the columns cannot be added to obtain wall time.

For each phase the sample counts show 128 instances / 129 instances / all frames. To reproduce both summaries, pass these final reports to `node godot-client/tools/custom-renderer/compare_dense.cjs` with `--instances=128` and again with `--instances=129`. Use paths of the form `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`.

| Renderer | Report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `1a45bf0371f647c697e0a20fc80f057d` | 120 / 0 / 120 | 91 / 0 / 91 | 97 / 0 / 120 | 22 / 10 / 107 |
| Godot | `ebf08328f19c41978449acc182b29b65` | 0 / 0 / 120 | 0 / 0 / 75 | 117 / 0 / 120 | 113 / 32 / 145 |
| Godot | `fef845bb64c9469dbbc35fe9abacfe5e` | 120 / 0 / 120 | 30 / 0 / 86 | 0 / 0 / 120 | 2 / 0 / 138 |
| Custom | `419498f5e6a1428bb4c7a2a5be93cb45` | 11 / 109 / 120 | 71 / 0 / 71 | 94 / 26 / 120 | 0 / 109 / 109 |
| Custom | `d564e0d932464b4b98d3210197044fe1` | 120 / 0 / 120 | 0 / 0 / 68 | 0 / 0 / 120 | 19 / 10 / 104 |
| Godot | `6e664d14104140e1b55905916d5cba74` | 120 / 0 / 120 | 0 / 0 / 95 | 118 / 0 / 120 | 143 / 0 / 153 |
| Custom | `ae0c4fa8bd454befb18d33c94e82af27` | 120 / 0 / 120 | 77 / 0 / 77 | 15 / 0 / 120 | 42 / 0 / 105 |
| Godot | `b8d7957cc97d4e548782ae1bbe6245fc` | 120 / 0 / 120 | 113 / 0 / 113 | 120 / 0 / 120 | 142 / 17 / 159 |

To check live color, compare the first three custom and Godot world captures in the table with earlier custom captures `d34e7f1072a14d43aee3374329eb2e9d`, `c85209dbb0294e6abe0c654fd50f4fd7` and `fdb71ad570424323b71e39af4947b900`. Use the median RGB image of each group in the HUD-free region x = 0–1199 and y = 90–367. Across the crop, average absolute RGB channel error from Godot fell from 5.03 to 4.50 out of 255. Requiring every channel to vary by at most five within each group left 211,189 of 333,600 pixels. On that subset the error fell from 4.61 to 3.91. This checks stationary scenery at a fixed viewpoint. It cannot establish animation or effect parity.

## December 18 follow-up with per-owner shadow updates

The eight runs used renderer code from `535bc09`. Both clients ran unfocused at 1280 × 800 on secondary screen 2, with a 160 FPS cap, VSync off, full grass and four point shadows. A separate menu client stayed open. Every host confirmed travel, interaction, rejoin and clean exit. Each cell reports the median across runs of the mean / p95 / p99 in milliseconds. The full columns retain population changes. A matched phase requires at least 30 frames and half of its samples at 128 instances, 32 admitted lights, four shadows and 336 emitters. Only one custom idle run and one Godot busy run qualified, so prefer the full columns for those comparisons. Three runs per client qualified for walking.

| Phase | Custom matched | Godot matched | Custom full | Godot full |
| --- | --- | --- | --- | --- |
| Idle | 17.822 / 21.609 / 22.695 | 12.940 / 16.059 / 19.136 | 18.505 / 21.925 / 24.479 | 13.476 / 16.333 / 19.483 |
| Walk | 19.384 / 24.195 / 32.017 | 15.172 / 18.693 / 30.494 | 19.976 / 24.348 / 37.082 | 15.639 / 19.727 / 30.925 |
| Orbit | 19.125 / 22.553 / 24.791 | 14.884 / 18.402 / 20.583 | 19.101 / 22.553 / 24.880 | 15.116 / 18.195 / 20.738 |
| Busy | 20.701 / 25.354 / 31.864 | 15.026 / 17.802 / 19.785 | 20.714 / 25.088 / 31.151 | 15.115 / 18.334 / 21.546 |

| Matched phase | Custom preparation | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 3.784 / 4.337 / 4.656 | 1.535 / 2.492 / 2.638 | 0.632 / 0.645 / 0.650 | 0.281 / 0.302 / 0.388 | 0.086 / 0.087 / 0.088 | 3.526 / 4.182 / 4.506 | 3.877 / 4.121 / 4.202 |
| Walk | 3.920 / 4.591 / 12.554 | 1.691 / 2.824 / 3.362 | 0.676 / 0.687 / 0.708 | 0.272 / 0.331 / 0.413 | 0.083 / 0.088 / 0.090 | 3.399 / 4.059 / 4.994 | 4.100 / 4.337 / 4.452 |
| Orbit | 3.902 / 4.470 / 4.778 | 1.754 / 2.731 / 3.247 | 0.653 / 0.671 / 0.675 | 0.270 / 0.292 / 0.368 | 0.083 / 0.085 / 0.086 | 3.536 / 4.100 / 4.293 | 4.058 / 4.348 / 4.419 |
| Busy | 4.176 / 4.694 / 12.593 | 1.839 / 2.821 / 3.784 | 0.681 / 0.698 / 0.764 | 0.267 / 0.292 / 0.441 | 0.080 / 0.083 / 0.083 | 3.499 / 4.176 / 4.589 | 4.060 / 4.317 / 4.401 |

Across the full runs, walking added 1.471 ms over idle for custom and 2.163 ms for Godot. With matching populations the corresponding changes were 1.562 ms and 2.232 ms. These are differences between medians, with changes in which phases qualify.

The custom viewport measures composition and UI. Godot's viewport includes the world. Timings overlap. Custom actor preparation p95 during matched walks was 1.269 ms, previously 2.105 ms in the earlier sample below. The runs differ in roster churn, so this is an observation across builds. The 16 roster rebuilds across the full sample still cost 8.69–10.16 ms in actor preparation, with 28.59–41.29 ms frame times. Across 480 orbit frames the custom renderer recorded 88,121 actor shadow draws and no scenery face refreshes.

The table shows qualifying frames / total frames. An asterisk marks a phase omitted from the matched columns. To reproduce the summary, pass the listed final host reports to `node godot-client/tools/custom-renderer/compare_dense.cjs`. Each path is `godot-client/reports/dense-client-<custom or godot>-<suffix>.json`. The command rejects shutdown failures, inconsistent settings and missing timing samples. A missing matched result appears as `null`.

| Client | Local report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `910950249bf74899a7e5f2e2c76c39d9` | 0/120* | 51/73 | 120/120 | 72/110 |
| Godot | `f1d534ee1b3f4ba58f55f17a8e864d30` | 120/120 | 23/89* | 0/120* | 31/139* |
| Godot | `b30fa84c12eb4269b12625b78950ad4f` | 120/120 | 90/90 | 120/120 | 120/152 |
| Custom | `53d4b753e7234a4c8764cb02712f73ab` | 120/120 | 77/77 | 97/120 | 0/108* |
| Custom | `57834805d3bd4140874d8ac2e73634d1` | 0/120* | 36/70 | 22/120* | 77/108 |
| Godot | `c2ea55491ba8459996795a79266f1768` | 120/120 | 94/94 | 98/120 | 43/151* |
| Godot | `2650288e925b4f8ea45aa5f945b66150` | 0/120* | 67/91 | 66/120 | 10/145* |
| Custom | `3194917b91974bd0bf199b271319aaa2` | 0/120* | 28/67* | 0/120* | 32/100* |

## December 18 live movement and camera stress test

At `2b080a8` the opaque rigid pass grouped triangle ranges by lamp face. Each range indexes the original positions and pose rows. The cutout and weighted paths keep their texture and skin bindings. This follows the separation in Alloy's `CasterPass.Vk.cs` and the per-view lists in `CasterGatherVk.cs`. In both area fixtures a mixed caster produced identical pixels before and after batching, including after one part moved and another stopped casting. Draws in this check fell from 15 to 10. The eight live custom camera turns submitted 170,208 actor shadow draws over 960 frames, or 177 per frame. Scenery shadow faces required zero refreshes during those turns. The earlier three turns averaged 2,503 actor draws per frame. Mobile populations varied between trials.

The main thread checks rigid placeable snapshots only after verifying current server membership, visibility, model keys and hierarchy. The frozen area A/B camera tests measured 0.852 and 0.835 ms mean preparation, previously 1.692 and 1.664 ms. Both initial images retained the same SHA-256 hash. Changing ownership, masking a part, hiding a placement and revoking its key all invalidated the draw.

The busy phase sends a three-unit waypoint back through spawn. It drives the same out-and-back camera turn from actual distance traveled and times intervals where both the camera and displayed actor moved. The server and display must agree on arrival. Particle and shadow draw totals include settling time. Nothing reads back the image during the timed phases.

These measurements used a 1280 × 800 secondary window on screen 2, VSync off, a 160 FPS limit, full grass density and four selected shadow lights. A separate client remained at the menu, which can affect timings. Material and lighting differences remain. Each cell lists the median of the per-run mean / p95 / p99 in ms. The matched columns use frames with 128 live instances, 32 admitted lights, four active shadows and 336 emitter members. Each phase independently needs at least 30 such samples and half its frames to contribute to matched statistics. The full columns include every measured frame of all eight custom and three Godot runs, including population changes. Small samples limit tail comparisons, especially for the two matching Godot walks.

| Phase | Custom matched | Godot matched | Custom full | Godot full |
| --- | --- | --- | --- | --- |
| Idle | 18.435 / 23.802 / 25.968 | 14.171 / 17.005 / 19.622 | 18.216 / 22.549 / 23.811 | 14.171 / 17.005 / 19.622 |
| Walk | 19.935 / 24.433 / 33.405 | 15.289 / 19.050 / 30.569 | 20.068 / 24.666 / 34.596 | 14.678 / 18.649 / 30.977 |
| Orbit | 18.796 / 23.026 / 26.724 | 15.053 / 18.463 / 20.065 | 19.313 / 23.048 / 27.013 | 15.006 / 18.463 / 19.473 |
| Busy | 19.909 / 23.995 / 30.063 | 14.813 / 17.920 / 20.460 | 20.439 / 25.176 / 30.966 | 14.813 / 18.279 / 21.036 |

The matched mean rose 1.500 ms from idle to walking on custom and 1.118 ms on Godot. Preparation includes scene admission and actor updates. In the busy phase those steps took 2.376 ms and 0.858 ms on average. Actor updates reached 9.873 ms at p99. The custom viewport covers composition and UI, while the Godot viewport covers its scene and UI. These measurements overlap and cannot be summed to reconstruct wall time.

| Matched phase | Custom preparation | Custom recording CPU | Custom world GPU | Custom viewport CPU | Custom viewport GPU | Godot viewport CPU | Godot viewport GPU |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Idle | 4.210 / 5.985 / 6.197 | 1.660 / 3.144 / 3.615 | 0.644 / 0.706 / 0.723 | 0.274 / 0.349 / 0.477 | 0.080 / 0.082 / 0.083 | 3.498 / 4.190 / 4.708 | 4.038 / 4.290 / 4.361 |
| Walk | 3.966 / 5.268 / 5.828 | 1.819 / 3.389 / 3.830 | 0.676 / 0.687 / 0.720 | 0.266 / 0.342 / 0.385 | 0.081 / 0.083 / 0.088 | 3.467 / 4.038 / 6.502 | 4.085 / 4.367 / 4.409 |
| Orbit | 4.041 / 4.933 / 5.756 | 1.806 / 3.233 / 3.916 | 0.654 / 0.670 / 0.674 | 0.259 / 0.299 / 0.379 | 0.081 / 0.083 / 0.083 | 3.581 / 4.109 / 4.420 | 4.122 / 4.415 / 4.466 |
| Busy | 4.172 / 5.509 / 13.422 | 1.945 / 3.545 / 3.854 | 0.694 / 0.718 / 0.776 | 0.271 / 0.315 / 0.392 | 0.082 / 0.084 / 0.086 | 3.505 / 4.093 / 4.197 | 4.129 / 4.367 / 4.431 |

Counts show matching frames out of the full phase. An asterisk marks a phase excluded from the matched columns.

| Client | Local report suffix | Idle | Walk | Orbit | Busy |
| --- | --- | --- | --- | --- | --- |
| Custom | `700bbcd9cf9e4ad7878304663b507316` | 120/120 | 91/91 | 120/120 | 109/109 |
| Godot | `61e9a62034dd4b77b7085ffecc02aca3` | 120/120 | 93/93 | 84/120 | 117/152 |
| Godot | `1f022a1bea774956906b242b8b81c1e0` | 120/120 | 20/97* | 71/120 | 105/147 |
| Godot | `7fa6cd0a58da4132a5345660807402fb` | 120/120 | 89/89 | 120/120 | 153/153 |
| Custom | `5c132f61478b4c31b1ff55edea141666` | 0/120* | 44/69 | 105/120 | 102/102 |
| Custom | `7bee35522991431795ec8cc973f6627e` | 18/120* | 0/76* | 17/120* | 118/118 |
| Custom | `0bd553b8d19a49f29ed51488390ae527` | 120/120 | 72/72 | 120/120 | 93/103 |
| Custom | `b25b65810ae244558a7790dbc1de69ee` | 26/120* | 35/62 | 93/120 | 95/105 |
| Custom | `d9a954fcefdd49f9b9c26f9e81448bc8` | 120/120 | 72/72 | 120/120 | 34/102* |
| Custom | `61e30b3bd0bd4a4697bfab92701a8197` | 0/120* | 0/71* | 41/120* | 0/107* |
| Custom | `65492ff1a7f046e2aaac2883971ac45c` | 120/120 | 24/61* | 29/120* | 26/93* |

## December 18 live camera comparison

After the ground click and before travel, the test calls the same orbit method as middle-button mouse motion. It sends 60 horizontal four-pixel impulses and 60 in reverse without capturing the desktop cursor. It measures the actual camera orientation, guards against a frozen view or a failed return, and drains pending GPU observations before changing areas. The custom renderer uses the live area's published background color. The uncovered dark triangle next to the water appears in both clients.

The following table gives medians of three runs per renderer in ms. The six first visits had 128 live instances and four active point shadow sources at 1280 × 800, screen 2, VSync off, 160 FPS limit. The camera sweeps also began with 128 instances. They reached 54 degrees and reversed over 120 samples each. The three custom turns reused every scenery shadow face and issued 901,216 actor shadow draws. The moving casters still update while the camera rotates.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 16.112 | 19.395 | 20.059 |
| Godot idle | 10.644 | 12.415 | 12.826 |
| Custom walk | 20.394 | 24.538 | 34.429 |
| Godot walk | 11.645 | 13.916 | 16.433 |
| Custom camera | 20.160 | 23.892 | 28.288 |
| Godot camera | 13.851 | 17.306 | 21.792 |
| Custom camera, CPU preparation | 4.787 | 5.879 | 6.845 |
| Custom camera, render thread recording | 1.961 | 3.168 | 3.550 |
| Custom camera, world GPU | 0.765 | 0.782 | 0.787 |
| Custom camera, composition and UI CPU | 0.268 | 0.295 | 0.320 |
| Custom camera, composition and UI GPU | 0.091 | 0.093 | 0.093 |
| Godot camera, world and UI CPU | 3.599 | 4.254 | 4.369 |
| Godot camera, world and UI GPU | 4.131 | 4.368 | 4.435 |
| Custom walk, CPU preparation | 4.608 | 5.827 | 6.177 |
| Custom walk, render thread recording | 1.860 | 3.227 | 3.693 |
| Custom walk, world GPU | 0.773 | 0.795 | 0.846 |
| Custom walk, composition and UI CPU | 0.274 | 0.296 | 0.340 |
| Custom walk, composition and UI GPU | 0.092 | 0.094 | 0.110 |
| Godot walk, world and UI CPU | 3.448 | 4.154 | 4.656 |
| Godot walk, world and UI GPU | 4.138 | 4.382 | 4.442 |

Custom run suffixes were `e47ed77c0d244d8f9703d6cce309315b`, `ee448d1178974dc6a6d307e51eb791d8`, `bad4f46f11274d4d831efe04e6e2f567`. Godot run suffixes were `4b97068135b940a1a2223f838a0b118b`, `1631977ce32b4ab2aa5f3eef1581e2ad`, `76249416ae7d4fe4b4e201e1bc7542d9`. Frame times include the live client, server traffic and moving actors. The CPU columns measure different portions of each client and can overlap. The custom world GPU counter excludes composition and UI. The latest walking mean is 3.47 ms slower than the previous three-run median with the same command recorder. The recording time stayed within 0.05 ms of its earlier mean. The total improvement is variable across sessions. A separate busy-scene test and complete image parity remain outstanding.

## December 18 render-thread command recording

Each stream caches compact draw records for opaque, blended and per-owner shadow lists. A visibility change replaces the affected lists. Changes to texture bindings invalidate affected commands. A pose-only submission keeps the commands and binds the current pose storage. The custom extension checks the active rendering device and thread, validates the record layout and records the same ordered calls using the Godot extension interface. It keeps no resource handles between calls. Both offline fixtures reproduced their previous initial image hashes exactly and passed the moving actor, light, tint, visibility and restoration checks.

Using the same 128-instance conditions and the same three Godot runs as the live grass table, the median walk mean fell from 21.164 to 16.929 ms after the command change. Render-thread recording fell from 4.186 to 1.810 ms. The effect on the slowest frames remains unresolved. Walk p99 increased from 35.135 to 35.666 ms and one run still averaged 21.774 ms. These are short walks, so p99 is sensitive to individual spikes.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 15.073 | 16.666 | 17.347 |
| Godot idle | 10.791 | 12.355 | 13.207 |
| Custom walk | 16.929 | 19.979 | 35.666 |
| Godot walk | 11.875 | 14.086 | 17.980 |
| Custom walk, CPU preparation | 4.549 | 5.714 | 5.897 |
| Custom walk, render thread recording | 1.810 | 2.731 | 3.402 |
| Custom walk, world GPU | 0.771 | 0.786 | 0.850 |
| Custom walk, composition and UI CPU | 0.273 | 0.325 | 0.445 |
| Custom walk, composition and UI GPU | 0.087 | 0.089 | 0.094 |
| Godot walk, world and UI CPU | 3.490 | 4.174 | 4.755 |
| Godot walk, world and UI GPU | 4.112 | 4.370 | 4.438 |

Custom report suffixes were `8c5b336660074fc9bd93f8cb687a8290`, `59ae9e46dd7f4c6987f7f857e3d909f8`, `e412dab2ac404bc1acb0381bf24b3234`. The first-visit camera framing, active lights, terrain, grass and emitter settings matched the controls. The characters and flame animation were live in each run.

## December 18 batched rigid poses

The custom extension reads current rigid transforms, verifies the mesh and material IDs, layers, shadow mode, visibility and ancestry, and computes per-actor bounds. It writes into a copy of the current pose layout. The main thread checks the replication ledger and the complete ordered mesh list first. A stale layout requires a fresh inspection of the live nodes. Skinned parts, partial actors and unsupported layouts continue to use the same custom renderer's per-part checks.

Both fixtures compare exact pose and bound bytes for rotated, nonuniformly scaled parts, mesh and material changes, hidden and reparented parts, freed IDs and overlapping destinations. The image fixture mixes two batched actors with one independently inspected actor. It checks movement, clipping, tint and visibility. These checks run with the 3D viewport disabled.

Three more 128-instance runs used the conditions below. Median preparation during the walk changed from 5.967 to 4.823 ms. The walk mean / p95 / p99 were 21.164 / 25.037 / 35.135 ms, including 4.186 ms of render-thread recording and 0.765 ms on the world GPU on average. The complete movement and settling windows recorded 775,170 actor shadow draws and 41,664 scenery shadow draws across 301 frames. The extra draws come primarily from actors. Report suffixes were `c51a1ac8f16649d8848e764655bec397`, `1de6bccc147f4c84bcdf5d04abd25564`, `9ea768e3ba1d4d1e881d03d6fb8a865a`.

## December 18 live grass

The normal grass system selects the visible bins, updates the wind simulation and supplies the original atlas, character positions, distance fade and light texture. The custom framebuffer uses the same camera without enabling the 3D viewport. It draws the bins in publication order with alpha blending and depth writes before soft particles. It discards bins absent from a new publication and updates only the position buffer for wind changes. Legacy grass lighting remains unsupported.

In the first implementation the normal camera check rejected a disabled 3D viewport. The new test caught the empty pass. The grass camera now explicitly allows the active custom root while retaining the regular viewport checks for every other consumer. Both areas and the rejoin drew 74 groups with 10,404 vertices in run `3047c5404a1242cd9b7dc8f67aaf8e7e`. The same-frame RGB checks found 228,278, 231,914 and 228,478 changed pixels respectively. The image comparison described below measured 8.11 average absolute channel error against the earlier reference after the grass shader's final conversion. Wind and parting use the native data and displacement function. Their behavior during movement still needs a direct comparison.

### Live frame times with grass, particles and output effects

Median of three independent runs per renderer for each statistic, in milliseconds. The first visit used 128 live instances, 100 terrain tiles, full grass at density 1, 336 registered emitters, four active shadow sources, 1280 × 800 on secondary screen 2, VSync off and a 160 FPS cap. The custom world timing covered 206 of 206 moving frames. The world and viewport CPU counters overlap other work. They cannot be added to obtain frame time.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 16.648 | 19.661 | 20.275 |
| Godot idle | 10.791 | 12.355 | 13.207 |
| Custom walk | 21.048 | 27.852 | 33.994 |
| Godot walk | 11.875 | 14.086 | 17.980 |
| Custom walk, CPU preparation | 5.967 | 7.303 | 7.609 |
| Custom walk, render thread recording | 4.085 | 4.584 | 4.751 |
| Custom walk, world GPU | 0.757 | 0.773 | 0.836 |
| Custom walk, composition and UI CPU | 0.267 | 0.294 | 0.485 |
| Custom walk, composition and UI GPU | 0.089 | 0.092 | 0.097 |
| Godot walk, world and UI CPU | 3.490 | 4.174 | 4.755 |
| Godot walk, world and UI GPU | 4.112 | 4.370 | 4.438 |

Custom report suffixes were `112d73fbe3f44a0da142847a1502401c`, `690058851fdd4c4aa7f3d0423f43e932`, `82021effd5d14ff2a3c783ea503bbcf3`. Godot report suffixes were `e1161cb7309c41e59488ff32895743ce`, `6f9c4032ab444719928b2008882e2985`, `142c743c7e9c42e5868a56a98ab6b84a`. These runs include live actors and variable motion. Low custom GPU time alone does not establish a win. The renderer still has less visual coverage, and the custom walk takes longer.

## December 18 display color and distance fog

The custom pass applies the live area's planar mesh fog after lighting and passes its display-space color and sampled reverse-Z depth to the client's existing compute programs. They run after particles and before the UI, using the selected camera projection, settings and changing scene inputs. The original Godot camera callback uses the same programs through its existing render buffers. The custom test in each area checks that fog changes the image, retiring it restores the original, the gamma transfer matches a midtone within 2/255 and neutral gamma restores the full image.

In custom run `a6cbab03173d461095fd97cc17d0994b`, the session recorded 1,334 postprocess passes and 694 midpoint dispatches, with mask 29 (sharpen, contrast, vibrance, gamma), gamma 1.2 and reduced flashes enabled. On the first-visit image, mean absolute RGB channel error against Godot run `7d303fb5ad10472c9bae2561577d1a13` fell from 41.41 to 11.52 out of 255 compared with the preceding particle-only run. This uses a fixed 1,190 × 278 crop at (0, 92) to avoid the HUD. Live actors and flames move between captures. This single comparison predates the mesh fog change. It does not establish parity. The custom RGBA8 scene clips bright highlights. Per-tile fog factors, HDR output and bloom still need work.

## December 18 live particles

Before this change the native stream reported 336 members and 19,302 vertices in a DensePerf session but zero draws. The disabled 3D viewport never ran its camera compositor. The custom pass now draws the existing stream into its own framebuffer after transparent surfaces. Geometry and particles use the same reverse-Z projection. Soft particles sample a separate copy of scene depth. The two point-shadow maps retain forward depth. No native runtime or asset changes are required.

Replicated emitters follow the admitted placement instance and server object ID. Both area fixtures check hiding, a late visibility notification, a second instance with the same ID, a mismatched placement key, restoration and removal. When particles are enabled the live check requires positive stream geometry and draws on both clients. It also compares RGB immediately before and after the custom particle draw outside the measured windows. Run `dense-client-custom-bc4a72de08eb45df80fb569f92058f3c` found 158,153 changed pixels on join, 156,957 in Dense B and 159,061 on rejoin. The check demonstrates contribution to the image. It cannot establish pixel parity with the reference. Particle sun shadows, dedicated weather depth and effects outside the shared stream still require work.

## December 18 posed shadow bounds

Skinned parts and rigid equipment now have independent shadow bounds. Each skin slot tracks the vertices that actually use it. The renderer transforms those bounds using the same matrices supplied to the GPU, accounts for quantized weight sums, and tests the resulting box against each light's six faces. The camera still retains skinned actors conservatively. This change does not restrict server visibility checks.

In both DensePerf fixtures the mixed test actor needed five of 24 faces at the start. Its first and moved poses produced byte-identical images to a full six-face submission per lamp. Toggling only the skinned part's casting flag changed visible pixels. The live scene has many other moving casters, so five faces is specific to the fixture.

Three subsequent custom runs used the same four-light launch, screen, resolution, character and 128-instance initial population as the checkpoint below. The Godot comparison reuses those three reference runs. Values are medians of three run statistics in milliseconds. All three new runs kept four lights during the walk, passed travel and rejoined. Their individual walk means were 22.66, 16.78, 20.93 ms. World timing covered 212 of 212 movement frames.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 16.443 | 19.644 | 20.914 |
| Godot idle | 10.537 | 11.475 | 12.931 |
| Custom walk | 20.932 | 28.327 | 34.399 |
| Godot walk | 11.851 | 14.435 | 15.219 |
| Custom walk, CPU preparation | 5.870 | 7.001 | 12.309 |
| Custom walk, render thread recording | 3.623 | 4.026 | 4.265 |
| Custom walk, world GPU | 0.545 | 0.562 | 0.576 |
| Custom walk, composition and UI CPU | 0.278 | 0.298 | 0.368 |
| Custom walk, composition and UI GPU | 0.090 | 0.092 | 0.098 |
| Godot walk, world and UI CPU | 3.478 | 4.268 | 4.848 |
| Godot walk, world and UI GPU | 4.117 | 4.382 | 4.416 |

The actor passes submitted 2,103, 2,921, 2,242 faces across their respective walk and settle windows. Scenery draws again matched six times the lamp changes in each run. The per-run p99 for these short custom walks is the single slowest moving frame. Render-thread recording changed from 3.976 to 3.623 ms. The median walk mean changed from 21.427 to 20.932 ms. Walking p95 rose from 26.781 to 28.327 ms, so the small mean change does not demonstrate smoother motion. The custom client remains slower than the more complete Godot client. Overlapping CPU and GPU times do not account for all wall time.

## December 18 live split point shadows

The custom renderer uses the same ordered focus-light data as the particle renderer. In both startup modes during these captures, all four selected OmniLight3D nodes were visible, admitted and shadow-enabled, yet their base RIDs were zero. The particle packet omits zero RIDs. The custom packet now carries the light node's instance ID in those last eight bytes. The particle packet still uses its original RID convention. Both use the same radiance, attenuation, visibility and fade logic.

The split comes from studying `references/cx/managed/Alloy/Pass/CasterPass.Cube.cs`, `CasterPass.List.cs` and `Shaders/cx_localshadow.glsl`. The custom world owns four stable light slots. Lamp order alone cannot invalidate a slot. Each lamp has six 512×512 D32 scenery faces and six 256×256 actor faces (30 MiB total across four lamps). The receiver takes the lesser of both comparison results. The two passes share the color pass's geometry, transforms and skinning. Rigid bounds include equipment. This first version submitted skinned actors to all faces. A change to one lamp's origin, range or owner refreshes that slot. A change to the terrain or prop stream refreshes all active scenery slots. Moving actors redraw occupied actor faces, including faces that need clearing. There is no one-frame visibility grace period.

Both admitted fixtures require all four shadow contributions to be visible independently, changing only the shadow flag while holding radiance constant. They verify 24 new scenery faces on first use, zero additional faces for a camera move or light reordering, and six for one reactivated lamp. The actor test changes only its casting flag to isolate shadow pixels, moves it, hides it, reveals it, then requires byte-for-byte restoration after removal. Unsupported cases include dedicated shadow-only proxies, blended casters, directional shadows and reproducing Godot's bias, filtering and resolution policy. The material, effects and grass gaps remain visible.

The six runs on the RTX 5070 Ti used `-ShadowLights 4` with the live check commands above in custom, Godot, Godot, custom, custom, Godot order. All passed the walk, travel, disconnect, rejoin and final host exit. Each initial capture had 128 instances at 1280×800 with VSync off, a 160 FPS limit, and the window unfocused on screen 2. The same four sources were selected at capture and the active count stayed at four during every walk. Custom counts come from the submitted lamp packet. Godot counts come from the light budget. Differences in coverage prevent a quality-matched comparison.

These milliseconds are medians of three run statistics per mode. Each idle window has 120 frames. The custom world timestamps matched 194 of 194 moving frames. Each short custom walk had fewer than 100 frames, so p99 is the maximum within it. Render-thread and GPU times can overlap and the viewport and world scopes differ.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 18.756 | 22.819 | 24.163 |
| Godot idle | 10.537 | 11.475 | 12.931 |
| Custom walk | 21.427 | 26.781 | 37.725 |
| Godot walk | 11.851 | 14.435 | 15.219 |
| Custom walk, CPU preparation | 5.745 | 7.104 | 7.810 |
| Custom walk, render thread recording | 3.976 | 4.528 | 4.787 |
| Custom walk, world GPU | 0.567 | 0.581 | 0.592 |
| Custom walk, composition and UI CPU | 0.277 | 0.302 | 0.343 |
| Custom walk, composition and UI GPU | 0.090 | 0.092 | 0.099 |
| Godot walk, world and UI CPU | 3.478 | 4.268 | 4.848 |
| Godot walk, world and UI GPU | 4.117 | 4.382 | 4.416 |

The custom walk averaged 9.58 ms longer. The individual custom walk means were 20.42, 21.43 and 22.03 ms. The highest individual walking frame was 49.78 ms. All three runs attributed every scenery face refresh to lamp movement or replacement. The three checks saw 69, 64 and 61 position changes plus one replacement each, yielding 420, 390 and 372 scenery faces. No range-only changes occurred. The actor pass drew 2,520, 2,448 and 2,472 faces. Face counters include the settle interval and deferred reporting, whereas frame times include displayed motion only. At this stage a single skinned surface prevented culling its entire actor from the lamp views. A change to the actor pose buffer still invalidates occupied actor faces across all four lamps.

## December 18 actor visibility and fade changes

The local Alloy source at `references/cx/managed/Alloy` (checkout `f95ec922`) separates resident draw records from the list sent to each view. See `DrawRecordBlock.cs`, `AlloyRenderer.Batches.cs` (RouteParts) and `AlloyRenderer.Bones.cs`. This renderer retains admitted actor slots while the camera moves. It splits visible runs at gaps or changes of blend mode, and updates tint and opacity at their actual offsets. Texture bindings stay on the render thread. A hidden, retired or revoked actor still leaves the resident list. This uses the existing game session and RenderingDevice. It does not load CX.Engine or its Vulkan swapchain.

The first three live trials retaining actor slots alone regressed to a 22.49 ms median walk mean, 28.53 ms p95 and 38.42 ms p99. A diagnostic walk then found all seven actor rebuilds started with color changes. Updating tints and blend membership independently handled 112 material changes and eight visibility or blend list updates with zero actor rebuilds in one subsequent walk (83 frames, 16.62 / 19.31 / 33.39 ms). These runs had no point shadow maps. One run cannot establish a speedup. The fixture checks blended and opaque pixels, splitting and restoring a shared three-instance draw, and actual removal through the visibility ledger.

## December 18 native terrain reader

On Windows, the custom launcher builds `terrain-reader-v2.dll` in the project cache on first use or after a source change. It requires the project’s pinned 4.7.2 extension API, MSVC x64 and the Windows SDK. This is a separate GDExtension. The original client still uses its exact accepted engine and native kernel pair. The reader checks rigid meshes from fully published tiles in one scene-thread call. It never retains object pointers. A changed or incomplete snapshot requires fresh visibility checks. The renderer checks each unique material for in-place edits independently.

In three additional live runs with the same 128 instances and 32 lamps, all three short walks, travel checks and reconnects passed. The first two walks averaged 19.62 and 19.56 ms. The third averaged 16.51 ms. The following table uses the median of each run statistic in milliseconds.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 15.70 | 19.09 | 20.14 |
| Custom walk | 19.56 | 25.07 | 32.07 |
| Walk CPU preparation | 5.58 | 9.29 | 10.20 |
| Walk render thread recording | 1.45 | 1.81 | 2.14 |
| Walk world GPU | 0.220 | 0.227 | 0.288 |

World timing covered 228 of 231 movement frames. Median preparation fell 2.03 ms compared with the lit version below. Median walk time rose 0.58 ms. This change improves idle and preparation but does not establish a movement win. A follow-up Godot run with the restored pinned DLL averaged 10.99 ms idle and 11.82 ms walking. Both DensePerf areas passed the additional tests for terrain transforms, layers, visibility, shadow-only meshes and material replacement.

## December 18 live lighting checkpoint

Three alternating runs per startup mode completed a walk, trigger crossing, disconnect, rejoin and clean exit on display 2. Each first capture had 128 instances at 1280×800 with the same test wizard. The window was unfocused with VSync off and a 160 FPS limit. These are the medians of the three first-visit means, p95s and p99s, in milliseconds. Each idle sample had 120 frames. The short walks included 73–76 frames in custom mode and 115–119 in Godot. The custom p99 is effectively the slowest walking frame in each run.

| Phase | Mean | p95 | p99 |
| --- | ---: | ---: | ---: |
| Custom idle | 17.65 | 20.24 | 21.51 |
| Godot idle | 10.92 | 12.36 | 12.76 |
| Custom walk | 18.98 | 23.77 | 34.62 |
| Godot walk | 12.02 | 14.26 | 16.86 |
| Custom walk, CPU preparation | 7.62 | 11.41 | 12.14 |
| Custom walk, render thread recording | 1.45 | 1.77 | 2.19 |
| Custom walk, world GPU | 0.216 | 0.223 | 0.227 |

The custom shader consumed the focus lighting owner's area and point-light data. Each capture reported 32 lamps, zero active point shadow sources, 100 terrain tiles, 80 placeables, 40 actors submitted, eight rigid actors outside the camera, one skinned part and 694 draws. It lacks shadow maps and the reference's fire, vegetation, fog and postprocessing. This is a performance diagnosis with different visual coverage. The requested four-shadow comparison is pending.

The custom world timer matched 222 of 225 walking frames by submission ID. The other three were omitted from world timings. The root viewport timers cover UI and composition alone in custom mode (0.29 ms CPU, 0.09 ms GPU) and the world plus UI in Godot (3.45 ms CPU, 4.12 ms GPU). CPU and GPU intervals can overlap. The custom walk was 6.96 ms slower on average. That gap warrants reducing CPU preparation before attributing the slowdown to the engine.

## December 18 DensePerf stream gaps

The black wedges at stream ends are exposed background. Both areas use 100 copies of rural tile 50 (`ttr01_g01_01`) with orientation equal to the tile index modulo four. Every second internal column boundary pairs a stream mouth with a flat edge, for 40 mismatches per area. The water is one unit below the grass. Both live clients show the same visible gap near two braziers.

The terrain-only test aims the camera at (40, 0, −45) at 960 × 720. It counts pixels that follow both black and magenta clear colors. It then changes only the in-memory rotations, alternating rows of 0/1 and 2/3 quarter turns to pair the streams while retaining 25 tiles of each rotation. Finally it restores the original transforms and compares the image bytes. The server, module, live clients and timed workload retain the original layout.

| Renderer | Areas | Original | Joined | Restored |
| --- | --- | --- | --- | --- |
| Custom | Each of dense_a and dense_b | 9,950 | 0 | 9,950 |
| Godot | Each of dense_a and dense_b | 9,949 | 0 | 9,949 |

Run these commands from the repository root. Add `--png=<absolute path>.png` to either options array to save separate `.authored.png` and `.joined.png` captures.

```powershell
$run = '.\godot-client\tools\custom-renderer\run.ps1'
foreach ($area in 'dense_a','dense_b') {
    & $run -Admitted -Options @('--check','--stream-joins',"--area=$area")
    & $run -Admitted -Options @('--check','--stream-joins',"--area=$area",'--client')
}
```

## Client mesh checks

Run from the repository root with a secondary monitor attached. Each run closes itself. The last command is a separate Godot reference capture.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
& $preview -Admitted -Options @('--area=dense_a', '--check')
& $preview -Admitted -Options @('--area=dense_b', '--check')
& $preview -Admitted -Options @('--area=dense_a', '--check', '--bench=submit')
& $preview -Admitted -Options @('--area=dense_a', '--client', '--check')
```

The fixture loads the local DensePerf module into the client's AreaStream and ObjectStream, supplies test admission records and uses a perspective camera. Each area has 100 tiles and 80 placeables with 3,012 surfaces and 42,748 triangles. The custom pass groups them into 59 draws and reuses all uploaded geometry on the next frame. The test compares pixels after hiding, revoking and restoring placeables, moving the camera, changing the generation and clearing the world. It deliberately submits an unsupported material at the end. A passing test reports the rejected material and verifies that the custom texture was cleared while the viewport's 3D scene stayed disabled.

The skinning check projects a triangle to known pixels. It moves one weighted bone with a nonidentity bind transform and verifies exact image restoration on retirement. Both paths show a gap beside the water in the initial camera view. Materials and lighting differ, especially on the braziers and the water. The test counts draws and checks images. It does not establish speed or live gameplay parity.

The optional `-Separate` fixture switch exercises the experimental render thread. Godot 4.7.2 logged a RenderingDevice finalization error and two leaked objects at standalone shutdown in both custom and reference runs. Full client trials with the separate thread exited cleanly. Keep that fixture shutdown issue open.

## Static preview

The preview disables the Godot viewport's 3D scene in custom mode. A valid custom frame is required for presentation. Explicit client comparisons run as separate processes. Errors stop the affected run without switching renderers. See the [DensePerf checklist](PARITY.md) for remaining work.

## Offline DensePerf placeables

The local module used by the DensePerf host is distinct from the default terrain fixture. From the repository root, use the following commands with either `dense_a` or `dense_b`.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
$module = (Resolve-Path '.\runtime-logs\dense-performance-server\modules\DensePerf.mod').Path
$area = @("--module=$module", '--area=dense_a', '--placeables')
& $preview -Options ($area + @('--points=cached', '--gpu-shadows', '--check'))
& $preview -Options ($area + @('--points=cached', '--check'))
& $preview -Options ($area + @('--points=client', '--check'))
& $preview -Options ($area + @('--sun=cached', '--check'))
```

Remove `--check` for an interactive preview. The offline fixture reads the GIT Placeable List and the installed placeables.2da. The custom renderer draws grouped instances. The explicit client control uses ObjectStream to resolve the same appearance IDs and original positions. Neither joins the server. Live admission must use the server's object set, never the offline GIT.

On December 18 both areas had 100 tiles and 80 placeables using five prop models. The 48 braziers and 32 chests contributed 512 surfaces and 224 shadow casters. Both paths matched on all 80 initial poses and 42,748 total triangles. All objects have zero bearing in this fixture. Indexed and GPU shadow draws produced identical initial custom images. The initial GPU shadow pass submitted 28,141 of 301,920 candidate triangle instances.

The checks hide the placeables, disable only their shadow casting, then restore the scene. Each intervention must change the image and restoring the scene must recover the exact original. They pause the simulation clock for these stills because the client image changes even at rest. Timed phases use the normal clock. The comparison uses four test lights and leaves emitted light, particle motion, interactions and live visibility unverified. The client and custom lighting and materials still look different.

## Terrain

Run from the repository root with an installed game and a prepared Godot client. The preview reads the module's ARE and the tileset's SET, then loads each distinct tile model once. It never joins a server. Drag with the left mouse button to orbit and scroll to zoom.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
& $preview -Options @('--area=dense_a')
& $preview -Options @('--area=dense_a', '--check')
& $preview -Options @('--area=dense_a', '--bench=grouped')
& $preview -Triangle -Options @('--check')
```

The launcher selects the largest non-primary display for every graphical run and stops if none is available. The defaults use the same local installation and GodotFeedback1.mod as native-area.ps1. Override them with `--install=<game root>` and `--module=<archive>` in the options array. Leave out `--area` to draw a single tile.

Use `--check` for two views and a return to the original angle. Each view must have identical pixel bytes with individual and grouped draws. The return must restore the first frame. This checks instancing against the same custom shaders. It cannot verify material or lighting parity with the gameplay client.

## December 18, 2026

On the RTX 5070 Ti with Godot 4.7.2, Forward+ and Vulkan, both image comparisons passed for the following areas.

| Area | Tiles | Unique models | Triangles | Individual draws | Grouped draws |
| --- | ---: | ---: | ---: | ---: | ---: |
| GodotFeedback1.mod / dense_a | 100 | 1 | 36,100 | 2,500 | 25 |
| Chapter1.nwm / graveyard | 64 | 32 | 17,603 | 1,062 | 531 |

The six dense_a runs below each used a fresh hidden window at 960×720, VSync disabled. Future runs use a visible secondary display, so collect fresh controls before comparing timings. Select `--bench=individual` or `--bench=grouped` in the order shown. Each invocation runs the image checks first. Each phase discards 60 warmup frames, then records 300 intervals between consecutive `frame_post_draw` callbacks. The camera rotates through one full turn in the second phase. Both phases submit all terrain every frame. Columns are milliseconds and include engine scheduling and waits.

| Run | Mode | Idle mean | p95 | p99 | Orbit mean | p95 | p99 |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | individual | 1.470 | 2.880 | 3.028 | 1.490 | 2.868 | 3.006 |
| 2 | grouped | 0.822 | 2.851 | 3.429 | 1.018 | 2.873 | 3.312 |
| 3 | grouped | 0.269 | 0.513 | 2.467 | 0.249 | 0.476 | 1.843 |
| 4 | individual | 0.727 | 1.439 | 2.680 | 0.783 | 1.691 | 2.851 |
| 5 | individual | 0.801 | 1.814 | 2.803 | 0.775 | 1.698 | 2.805 |
| 6 | grouped | 1.792 | 2.948 | 3.224 | 0.772 | 2.872 | 3.002 |

Fewer draw commands produced no reliable frame-time improvement here. The variation across processes exceeds the difference between the median orbit means. These runs omit actors, placeables, gameplay shadows, effects, and simulation. They measure neither GPU execution time nor the live movement penalty.

## Static sun shadows

Use the right mouse button to rotate the sun. The default `--sun=off` skips shadow mapping. Both enabled modes cover the fixed terrain bounds with one 2048×2048 directional depth map. The `cached` mode rebuilds it when the light turns and reuses it when the camera turns. The `redraw` control rebuilds the same map every frame. This assumes immutable terrain. Moving casters and the client's point lights are outside this test.

```powershell
$area = @('--module=Z:/FullDecomp/NwnRootInstall/data/nwm/Chapter1.nwm', '--area=graveyard')
& $preview -Options ($area + @('--sun=cached', '--check'))
& $preview -Options ($area + @('--sun=redraw', '--bench=grouped'))
& $preview -Options ($area + @('--sun=cached', '--bench=grouped'))
```

On December 18, six visible runs on the secondary monitor used the same hardware, resolution, timing method and camera path as above. The order was redraw, cached, cached, redraw, redraw, cached. All six initial images matched byte for byte. Each run checked that shadows changed the image, that a fresh map matched after camera and light turns, and that restoring the light restored the image. The graveyard had 440 placed caster surfaces.

Each timing column below is the median of three runs, in milliseconds. Depth passes count both phases including warmup, after the image checks populated the cache.

| Custom mode | Depth passes | Idle mean | p95 | p99 | Orbit mean | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Redraw | 720 | 0.950 | 1.713 | 2.351 | 0.941 | 1.579 | 2.263 |
| Cached | 0 | 0.776 | 1.337 | 2.282 | 0.787 | 1.561 | 2.228 |

Caching saved about 0.15 ms on average during the orbit in this preview. The high percentiles varied across runs. This comparison isolates redraws within the custom renderer. It gives no speedup estimate against the Godot client.

## Godot client terrain comparison

Use the client as a control when both paths can render the same scene. Start with shadows off. Compare captured images as well as frame times. Keep the resolution, display, camera, assets and included effects the same. Collect the controls together because absolute frame times vary between sessions.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
$area = @('--module=Z:/FullDecomp/NwnRootInstall/data/nwm/Chapter1.nwm', '--area=graveyard')
& $preview -Options ($area + @('--client', '--check', '--png=client.png'))
& $preview -Options ($area + @('--check', '--png=custom.png'))
foreach ($mode in @('client','grouped','grouped','client','client','grouped')) {
    & $preview -Options ($area + @("--bench=$mode"))
}
```

The client control uses the game's `AreaStream` and native materials in Forward+, with the tile order and terrain batching settings from `live_world.gd`. It disables tile lights and uses one unshadowed directional light and ambient illumination. The custom path uses simplified vertex lighting with the same sun direction. Both load the original module locally. The control excludes the rest of the live world, including simulation, point lights, creatures and placeables. The PNG paths above are relative to the Godot project directory.

Both paths share the projection, the 960×720 viewport and the timing loop. The client check verifies tile publication, visible mesh surface and triangle counts against the custom input, and projection of the terrain bounds at two angles. Each path must restore its own original image after the camera turn.

On December 18, 2026 the graveyard had 64 tiles, 1,062 placed surfaces and 17,603 triangles on both paths. Maximum projection difference was 0.000098 pixel. The table gives the median of each statistic in milliseconds across three runs per path, in the order above, on the secondary display.

| Terrain path | Idle mean | p95 | p99 | Orbit mean | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Godot client | 1.734 | 3.055 | 3.361 | 1.702 | 3.195 | 3.522 |
| Custom grouped | 1.467 | 2.870 | 2.971 | 1.479 | 2.828 | 3.070 |

The custom orbit mean was 0.223 ms lower. Orbit means ranged from 1.690 to 1.724 ms for the client and 1.380 to 1.621 ms for the custom renderer. Neither path reproduced a consistent movement penalty. The materials and lighting still differ, and these timings cover terrain only.

The first comparison revealed dark outlines around the custom foliage. The fragment shader now sets the output alpha of surviving cutout pixels to one, keeping partial alpha for blended surfaces. Comparing the first unshadowed frame before and after this change, 10,114 of 10,130 changed pixels came closer to the client. Mean absolute RGB error on those changed pixels fell from 22.84 to 10.16 per channel on a 0–255 scale. The table uses fresh timings after the correction. The sun checks also passed again.

## Four point lights on static terrain

Run this preview on the secondary display. Drag left to orbit, use the wheel to zoom and drag right to move the first lamp. The four warm test lamps have fixed offsets from the terrain bounds. This lighting setup is independent of the gameplay client's light selection.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
$area = @('--module=Z:/FullDecomp/NwnRootInstall/data/nwm/Chapter1.nwm', '--area=graveyard')
& $preview -Options ($area + @('--points=cached'))
& $preview -Options ($area + @('--points=cached', '--check'))
& $preview -Options ($area + @('--points=redraw', '--bench=grouped'))
& $preview -Options ($area + @('--points=cached', '--bench=grouped'))
```

Each lamp uses six 512×512 perspective depth views in a shared D32 array. The 24 slices take 24 MiB before allocation overhead. The cached pass builds all faces once, retains them across camera changes and updates six faces when the first lamp moves. Both modes submit every static caster to each refreshed face. The image check compares against a full rebuild after a camera turn and after moving a lamp five units. It also confirms that shadowing affects the image and that returning the lamp restores the original frame.

On December 18, 2026 six runs used the same graveyard, hardware, resolution and sampling procedure as the client comparison. The order was redraw, cached, cached, redraw, redraw, cached. All six first frames had identical PNG hashes. Values are medians of the three runs per mode in milliseconds. Face counts include both warmups and exclude the preceding image checks.

| Custom point shadows | Faces drawn | Idle mean | p95 | p99 | Orbit mean | p95 | p99 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Redraw every frame | 17,280 | 5.190 | 5.840 | 6.222 | 5.128 | 5.569 | 6.425 |
| Cached | 0 | 1.571 | 2.743 | 3.085 | 1.505 | 2.888 | 3.231 |

These timings compare two custom passes with stationary lights. Moving the first lamp was a separate image check. The reference forces a full rebuild even when nothing changes. Godot may reuse its own shadow maps, so this difference cannot establish a speedup over the client. Animated casters, combined sun and point shadows, live light admission, and gameplay integration remain outside this preview.

## Moving lamp and GPU shadow culling

Point benchmarks now include a third phase. The first lamp travels from its original X position to +5 units, then −5 units and back over 300 measured frames. The camera stays fixed during this phase. The two earlier phases still use stationary lights. The earlier table excludes this new phase.

`--points=client` loads the same terrain through the client's AreaStream and adds four shadowed OmniLight3D nodes in cube mode. The positions, ranges, terrain, camera, viewport and path match the custom preview. The client uses its own materials, attenuation, shadow atlas, filtering and bias. Its illumination looks warmer and brighter in places. Each run disables and restores each shadow individually to verify all four contribute to the image. Both renderers are offline previews with static terrain.

`--gpu-shadows` is opt-in. A compute shader tests each static caster's world bounds against the six 90° views of each dirty lamp, keeping boxes that straddle face boundaries. It appends triangle corners to separate ranges per bitmap and face, then the depth pass issues indirect draws. The original indexed path provides the unculled reference. Only the preflight check reads the indirect commands back. The expanded geometry costs 48 bytes per caster corner, plus 4 bytes per corner per face for visible indices and 48 bytes per placed surface for bounds and ranges. This prototype rejects empty caster sets, more than 1,000,000 corners or more than 65,535 placed caster surfaces.

To reproduce the December 18 trials, run from the repository root with the original Chapter 1 archive installed. Each run uses a fresh secondary-monitor window. The launcher stops if the display is unavailable.

```powershell
$preview = '.\godot-client\tools\custom-renderer\run.ps1'
$area = @('--module=Z:/FullDecomp/NwnRootInstall/data/nwm/Chapter1.nwm', '--area=graveyard')
$modes = @{
    client = @('--points=client', '--bench=client')
    cached = @('--points=cached', '--bench=grouped')
    gpu = @('--points=cached', '--bench=grouped', '--gpu-shadows')
}
foreach ($mode in @('gpu','client','cached','client','cached','gpu','cached','gpu','client')) {
    & $preview -Options ($area + $modes[$mode])
}
```

The graveyard has 440 placed caster surfaces. On the first frame, the GPU submitted 20,522 of 201,192 possible shadow triangles across the 24 views, with 21 indirect commands per face. Both cached paths refreshed 2,160 faces during the moving phase including warmup. The two custom paths produced identical initial PNG hashes across all six custom runs. The GPU checks also matched the unculled reference after camera rotation, lamp movement in both directions and moving one lamp beyond the terrain.

The table gives the median of each statistic across three processes per path on the RTX 5070 Ti. All columns are milliseconds between consecutive post-draw callbacks with 60 warmup and 300 measured frames per phase. The last column is the median of each run's moving mean minus its own idle mean.

| Path | Idle mean | p95 | p99 | Orbit mean | p95 | p99 | Lamp mean | p95 | p99 | Lamp − idle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Godot client | 1.881 | 3.044 | 3.147 | 1.909 | 2.818 | 3.285 | 1.995 | 2.965 | 3.252 | 0.166 |
| Custom cached | 1.665 | 3.281 | 3.507 | 1.673 | 3.090 | 3.539 | 2.167 | 2.970 | 3.186 | 0.502 |
| Custom cached + GPU | 1.662 | 3.019 | 3.468 | 1.637 | 3.087 | 3.391 | 1.701 | 3.058 | 3.377 | 0.047 |

GPU culling reduced the custom moving-lamp mean by about 0.47 ms. The GPU path's moving p99 exceeded both controls, and individual runs varied. The indexed pass serves as an explicit correctness control. These observations do not identify GPU execution time or the cause of the full client's movement slowdown.
