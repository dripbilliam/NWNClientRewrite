# Custom world renderer

## Experimental client startup

Select the custom renderer once, at startup. The flag is optional. Leaving it out starts the regular Godot client. A failure in custom mode ends the run with an error and keeps viewport 3D disabled.

```powershell
.\godot-client\join-native.ps1 -LocalOnly -Server 127.0.0.1:5123 -CustomRenderer
```

The command opens the normal client for a local DensePerf server. Select a character in the usual menus. The existing session owns the camera, input, gameplay and 2D UI. The custom renderer draws published terrain, placeables, creatures, doors and ground items, including rigid attachments and four-weight skinned meshes. It supports cutouts, alpha blending, basic diffuse shading and the native particle stream. Lighting, shadows, grass, fog, selection feedback, water and material effects still differ from the reference. The separate static preview below exercises the experimental shadow passes.

The normal session loads `admitted_world.gd` only when selected. It takes current placements from the active area's terrain stream and objects from the live world's admitted instances. It never reads offline object placement data. It disables the viewport's 3D scene while the custom RenderingDevice pass presents its own color target below the UI. Area changes, disconnects and size changes invalidate that target and its mesh cache.

## Live DensePerf check

Start the local DensePerf server on port 5123 first. The ordinary launch configuration defaults to one point shadow and respects saved preferences. Both comparison commands explicitly request four and keep the normal verified native runtime and separate render thread. The following two commands open separate self-closing runs on a secondary screen. Each uses the normal menu, loopback browser and installed test wizard. Run them one at a time.

```powershell
$join = '.\godot-client\join-native.ps1'
& $join -LocalOnly -Server 127.0.0.1:5123 -DenseRendererCheck -ShadowLights 4 -CustomRenderer -Run ('dense-custom-' + [guid]::NewGuid().ToString('N'))
& $join -LocalOnly -Server 127.0.0.1:5123 -DenseRendererCheck -ShadowLights 4 -Run ('dense-godot-' + [guid]::NewGuid().ToString('N'))
```

The first visit samples 120 frames after loading, clicks the ground, checks server and displayed movement, turns the camera out and back and then walks back while turning. Outside the timing windows the client picks an eligible placeable, holds the hover for six visible frames, verifies three cleared frames and requests Examine from the server. The custom test also rejects a missing or mismatched replicated owner. The visit then uses the area's transition. It requires a new ready area on the same connection. A custom run also requires a different GPU texture with viewport 3D still disabled. The test disconnects through the menu, reconnects, captures another visit and exits. Under `godot-client/reports`, inspect the run's `.native.world.png`, `.native.highlight.png`, `.native.examine.png`, `.native.travel.png`, `.native.rejoined.png` and `.native.dense.json`. The host's final `.json` determines success, including clean shutdown. The intermediate report alone can survive a crash.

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

At 960 × 720 against a black background, the intersection divided by union of the nonblack masks (maximum RGB channel above 5) was 99.82% closed, 99.78% opening and 99.91% open for `t_door01`, and over 99.99% for `gi_armor01`. The door was darker on custom. Mean absolute per-channel error on the mask union was respectively 22.08, 22.48, 23.38 and 8.60 out of 255. These fixtures use different lighting formulas on the two paths. They isolate pose and coverage more effectively than live color accuracy. Equipping the item removed all its independent pixels and restoring it returned the exact original frame. Removing its position also cleared the model.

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

On Windows, the custom launcher builds `terrain-reader.dll` in the project cache on first use or after a source change. It requires the project’s pinned 4.7.2 extension API, MSVC x64 and the Windows SDK. This is a separate GDExtension. The original client still uses its exact accepted engine and native kernel pair. The reader checks rigid meshes from fully published tiles in one scene-thread call. It never retains object pointers. A changed or incomplete snapshot requires fresh visibility checks. The renderer checks each unique material for in-place edits independently.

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
