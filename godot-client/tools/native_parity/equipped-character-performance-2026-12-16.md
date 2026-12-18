# Equipped characters and effects, 16 December 2026

## Live baseline

The latest detailed session before these changes was `native-session-1797408882358`. Its 48 ready windows with at least 150 frames averaged 13.25 ms per frame, essentially level with 13.19 ms in `native-session-1797406127934`. The rolling windows overlap and the scenes differ. The previous work did not establish a live FPS gain.

| Group | Mean ms per frame | Detail |
| --- | ---: | --- |
| Rigs | 3.09 | Animation 2.23, including 0.90 body playback and 0.21 feet. Skin 0.38 and attachments 0.16. |
| Particles | 2.60 | Separate simulation and rendering work |
| Effects | 2.24 | Clocks 0.83, selection 0.41, bindings 0.33, record preparation 0.23 |
| World updates | 1.13 | Pose work 0.80 with about 15 movement rows |

The last snapshot contained 67 effect entries, 40 effect models and five pending events. A nonempty queue forced a full preparation pass even when the waiting events had no effect on other characters. Only one effect per frame reached the existing quiet clock on average. Duration programs can still own a positional sound handle even with no audible clip.

## Changes

* Index authored cue times once per prepared clip. For a single fully blended run, check whether the time window can contain a cue before collecting events. Keep original cue order, callback replacement, overlay and wrap handling.
* Avoid repeated stance and animation speed calculations while checking the actual playback on each following model. Sample both feet normally. Skip the solve only on a level surface with zero lift and identity tilt.
* Observe queued targets independently of prepared effects. Newly available models, missing hosts, recycled identities and partial admissions still take the preparation path.
* Use a shorter update for a stable public duration only when its binding, both lifetime fields, membership, program type, selection candidates and model timers allow it. Keep the fractional clock, position of the sound source, status updates and physical list order. Tint, alpha, beam, retirement and arbitration work still run when needed.

## Paired results

All times are milliseconds. Each cell is the mean of three trial statistics. The p95 and p99 columns average each trial's percentile.

| Workload | Mean before → after | p95 before → after | p99 before → after |
| --- | ---: | ---: | ---: |
| Rendered, standard | 4.147 → 3.590 | 4.673 → 4.075 | 5.094 → 4.368 |
| Rendered, extra tints and slopes | 6.421 → 5.827 | 7.677 → 6.754 | 9.567 → 7.298 |
| Headless CPU, standard | 2.653 → 2.024 | 4.406 → 3.491 | 5.432 → 4.194 |
| Headless CPU, extra tints and slopes | 6.617 → 5.919 | 8.977 → 8.073 | 9.422 → 8.456 |

In the standard rendered run, rig CPU fell from 1.518 to 1.426 ms and effects from 1.217 to 0.781 ms. Both versions issued 269 draw calls per measured frame. With extra tints and slopes, rig CPU fell from 1.788 to 1.660 ms and effects from 2.977 to 2.540 ms. The largest savings came from effect processing.

The probe loads 12 equipped wizard bodies and three stone golems through the installed creature asset pipeline. It exercises 35 body and garment playbacks, 1,618 nodes, 36 attachments, 20 skinned meshes, 12 foot-placement controllers and three walk loops. Six characters carry 64 synthetic duration programs. One drives colour in the standard case and 13 drive colour in the heavier case. Three reservations wait for models and five additional events wait for targets. This models queue pressure. The identities and reasons for the live pending events are unknown.

The local comparison loaded pre-change scripts and current scripts in the same process with independent scenes. After warming each for 90 frames, headless runs alternated order each frame. Vulkan Forward+ runs at 1280×720 on an RTX 5070 Ti alternated scene order by block, displaying only the active scene. Each of 12 blocks per trial discarded five frames after switching, then measured 20. Each version contributed 720 measured frames per workload. Timing excluded detailed instrumentation, character installation and state hashing. Machine load varied, so compare the two sides within each workload.

All 226 paired state comparisons matched across the four runs. Samples include node transforms, bone poses, clip times, animation cues, effect clocks, colour writes, sound positions and mesh state. Separate combat-pose checks matched 1,440 frame states. The render probe advances rigs directly, so the combat-pose change is measured separately. The six-body playback comparison also preserved 168 animation cues.

## Repeat the standalone probe

From the repository root in PowerShell, use the local installation and verified native Godot build. Adjust the installation path as needed.

```powershell
$engine = '.\godot-client\.tools\native-core\Godot_native_core_e_atlas_win64.exe'
$probe = 'res://tools/native_parity/equipped_character_probe.gd'
$game = @('--install=Z:/FullDecomp/NwnRootInstall', '--rig-skin-publisher=native', '--skeleton-force-pass=once')
& $engine --headless --path godot-client --script $probe -- @game --short --details
& $engine --path godot-client --windowed --resolution 1280x720 --disable-vsync --script $probe -- @game --wall
& $engine --path godot-client --windowed --resolution 1280x720 --disable-vsync --script $probe -- @game --wall --heavy-tint --slopes
```

The standalone probe measures the checked-out scripts. The two-version harness and raw logs for this run are local under `godot-client/.cache/characters-dec16/` in `pair.gd`, `pair-final.log`, `pair-tints.log`, `char-pair-gpu-final.log` and `char-pair-gpu-tint.log`.

## Next live comparison

No updated live session was sampled. The probe omits the area's terrain, full lighting and shadow workload, live particle emitters, streaming and network activity. The live session averaged about 10,571 draws per frame. Neither the percentage nor the absolute frame time transfers directly.

After a normal relaunch, compare the same area, camera, population and graphics settings. Check mean, p95 and p99 frame time alongside rig, particle, render CPU and GPU costs. Check `count_effect_prepared_records_reused` and `count_effect_passive_updates` while the queue has pending work. In a detailed standalone standard run these averaged 67 and 63, respectively. Compare total effect time including `effect_passive_update_ms`, since work moved out of the ordinary clock and selection timers. Low reuse points to changing bindings, incomplete admissions, model timers or selection conflicts. If reuse is high and frame time stays flat, inspect particle and render costs next.
