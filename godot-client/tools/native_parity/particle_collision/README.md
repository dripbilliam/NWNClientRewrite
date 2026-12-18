# Particle collision eligibility

NWN:EE 89.8193.37-17 x64 · 17 December 2026

## Scope

The former CX path issued a two-sided scene trace when spawning eligible sprites and again on movement. A hit changed position, trail, velocity and inherited direction. Clearing the authored bounce bit could admit an effect to this path. The default client now follows the stock collision decision. There is no extra slide preference. Particles without authored bounce can cross geometry, with existing depth and material handling unchanged.

This change removes only that additional path. Existing authored movement, indexed contacts, callback fallbacks, vertical walkmesh sampling, item or world interaction, lighting and renderer submission are unaffected. The profiling timer `particle_native_direct_scene_ms` is **inside** `particle_native_simulation_ms`. Count it once. `count_particle_direct_scene_queries` counts completed direct segments. A segment may check both the terrain and static indices. Provider fallback and index acquisition are separate.

## Stock evidence

Ghidra 12.1.4 and prior disassembly agree on `nwmain.exe` SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. Verify that identity before using these virtual addresses.

| Path | Evidence |
|---|---|
| Flag and hit record | Text parser `14009a030`, serialized flag copy `14007b241`, source +0x174 bit 0x10. Emitter constructor `140060420` creates CHitInfo at +0x1f0, mode 1 with bit 30 excluded. |
| Creation and reuse | Fountain `140064b30`, Explosion `1400647c0` and Single `140065cd0`. Initialize `140066450` and randomize `1400660c0` never trace an emitter-to-spawn segment. Continuing Single tail-dispatches movement at `140065ea4`. |
| Movement | Standard `140068010` skips stopped particles. `140068418..41d` skips scene work when the bounce bit is clear. Scene calls at `1400684ba`, `140067cf0` (Gravity) and `140067054` (Bézier) require that bit. Scratch clearing at `1400c5a90` does no trace. |
| Authored segment | Scene +0x58 → `1400c9c90` → BSP `140229710` → callback `1400d9f20` → Part `14008fd80`. Particle mode skips the general Gob sweep at `1400c9d57`. Part geometry and children shorten the endpoint synchronously. No separate slide after a miss. |
| Output | Caller consumes a contact before geometry and draw. Particle and chunk lifetimes stay with their existing owners. No additional scene queries are necessary when the bit is clear. |

The installed stock binary has **no independent visual-slide operation**. Its conditional work count is zero. There is no measured stock time for general simulation or for a positive authored hit in the saved Tracy trace. The emitter drawing zone cannot answer either question. This test establishes the absence of the extra queries, without making a timing claim about the rest of the simulation or the different geometry backends.

## Reproduction

Use independently built projects with matching native DLL manifests. Keep the same input script, resource index and engine in both. Supply a new report name per invocation. Use `--legacy` only with the old slide implementation. The additional `--profile` switch includes the nested diagnostic samples. In a performance run compare like instrumentation levels.

```powershell
$client = (Resolve-Path 'godot-client').Path
$engine = Join-Path $client '.tools/Godot_v4.7.2-stable_win64_console.exe'
$report = Join-Path $env:TEMP ("collision-" + [guid]::NewGuid().ToString('N') + ".json")
& $engine --headless --path $client --script res://tools/native_parity/particle_collision/cohort.gd -- "--report=$report" --profile
```

For the fixed workload add `--bench`. For the untimed explosion and vertical controls use `res://tools/native_parity/particle_visual_collision_edges.gd` with its own report and no benchmark switch.

## Measurement

The controlled CPU test used 2,155 fountain emitters at 60 simulation steps per second, 4,310 live particles and 25,860 vertices per measured step. All 24 trials kept that workload with no fallbacks. Each trial had 120 warmup and 240 measured steps. Six pairs alternated order for each instrumentation level. The following are milliseconds across 1,440 samples per variant. The dispatch timer excludes GPU rendering and the rest of the game.

| CPU scope | Mean | Median | p95 | p99 |
|---|---:|---:|---:|---:|
| Unprofiled dispatch before | 4.2995 | 4.2380 | 4.9860 | 5.7150 |
| Unprofiled dispatch after | 1.6088 | 1.5285 | 2.3490 | 2.9650 |
| Profiled dispatch before | 5.1528 | 5.0880 | 5.8520 | 6.5150 |
| Profiled dispatch after | 2.4380 | 2.3400 | 3.4050 | 4.3020 |
| Simulation before, profiled | 3.1885 | 3.1566 | 3.5095 | 3.9333 |
| Simulation after, profiled | 0.8357 | 0.8090 | 1.2333 | 1.4961 |
| Direct trace before, nested | 1.9065 | 1.8812 | 2.0741 | 2.2724 |
| Direct trace after, nested | 0 | 0 | 0 | 0 |

The old profiled fixture averaged 3,511.2 segments and 636.7 contacts per step. The new one had zero of each. The same authored control kept 160 queries, 32 hits and 32 stops, with equal final state and geometry hashes. Non-bouncing particles matched the control moving through free space. Two 32-particle explosions went from 64 extra queries to zero. The vertical control still made 11 open or five blocked provider calls with the same single floor hit.

The CPU trial used synthetic surfaces with five overlapping wall bounds and a floor. The Dec 17 gameplay session recorded a 33.15 ms inclusive simulation sample in another area. That is a saved baseline with no nested timer and no equivalent replay. Do not extrapolate the controlled speedup into a new FPS for that session.


## Whole-frame checks

The saved recording `capture-bdMCsB` is a lighter area than the reported one. The checksum of its sealed timeline is `b4544a33ce9a572a2c35f6ad8ac18e92b7c572fdf1fbbeb22a55cfb818b1128b`. Generation 1 had 905 entities and 48 tiles. The staged projects used the same Core E executable, source scene, startup flags, preferences and separate render thread on the same unfocused secondary display at 3440×1369. Particles were enabled, authored bounce disabled. No public game connections. Each pair alternated order. Measurements exclude setup, five seconds of settling and all profiling runs.

All 12 accepted runs retained 1,426 CX members, 203 culled, 89 final particle draws and zero fallbacks. The camera followed the same replay. The largest position difference from the first sample was 0.000032 world units and the largest quaternion component-vector distance was below 0.00000062. The final live count varied with elapsed animation time from 1,270 to 1,307 before and 1,282 to 1,309 after. For strict identical simulation inputs, use the fixed-step cohort.

| Clean frames, 12 seconds per run | Frames | Mean | Median | p95 | p99 |
|---|---:|---:|---:|---:|---:|
| Before | 7,593 | 9.485 | 9.143 | 10.623 | 14.470 |
| After | 7,910 | 9.106 | 8.776 | 10.325 | 14.018 |

Each column is the arithmetic mean of six per-run statistics in ms. The paired savings in mean frame time were 0.408, 0.436, 0.391, 0.311, 0.374 and 0.359 ms. Both tail statistics improved in each pair. The whole-frame saving in this replay was 4.0%. There is no measured FPS result for area 2147623028.

Separate detailed preflights (`pvc-1217-probe2` and `pvc-1217-probe3`) averaged 428.77 direct segments, 9.24 hits and 0.353 ms inside the trace timer before, all zero after. The last 240-frame windows reported simulation 0.918 → 0.556 ms, full particle callback 2.447 → 2.082 ms, asynchronous render CPU 4.946 → 4.916 ms and GPU 5.731 → 5.723 ms. The 0.907 ms outside callbacks in each observation includes engine work and possible waits. Those figures overlap. Inspection of both screenshots showed the circle, beams, equipment effects, lit environment and characters. These are independently animated samples. Byte identity was checked on the controlled state and geometry cases.

### Failures and reproducibility

- The first rendered probe was rejected. It used a different engine and encountered replay catalog, UI and asset errors. For all accepted runs private staging supplied the verified engine, clock, highlight and worker dependencies and identical replay-only guards for the read-only resource catalog, decoder result and a freed window reference. The normal client's unrelated UI and asset files were untouched.
- The original fifth candidate exited with Windows status `0xc0000005` while the area was streaming. Its last observation had 444 entities, three pending batches, 737 registered emitters and zero static queries. There was no steady window. Both halves of that pair were excluded. The rerun is labeled `5r`. No faulting module could be identified from the saved event and engine logs, so the cause is unresolved.
- The original 236-check profile fixture failed the same eight assertions on both versions. The updated fixture verifies explicit early-cull, direct collision, source and profile values and both the archived and current unsupported-fog messages. It passed all 236 checks. The initially unstaged vertices reference was restored and all 983 checks passed on each build. The sandboxed headless client logged a certificate store warning. The fixture uses no network.
- The original timed scripts were local to this checkout. The adjacent reusable fixture removes inherited dependencies on ignored test scripts. Both isolated builds repeated 811 cohort checks with identical hashes to the original fixture and passed another 182 edge checks. Clear an output path by choosing a new name for every trial.
- Local evidence under `backups/particle-visual-contact-20261217/` includes the read-only Ghidra extraction, isolated projects, raw results in `runs/paired1`, trial sequence in `RunContactChecks.py`, `StageCore.py`, `CoreReplay.ps1`, and `runs/rendered-summary.json`. Raw rendered reports use `godot-client/reports/pvc-1217-clean-*`. The local research set is under `docs/research/particle-visual-collision-*.md`.
- DLL hashes are `ccf63c57943425359324c8621e7b75ed038a85b78570fc7d6b6444e41522ba70` before, `c59b2aa3258c605c75287f048c82495ff7dca6c9623b84f8f2f2d5ba6b8fd5d9` with counters added to the old path, and `2f1fe679f718722516a516397661372fd86a6bad7bd29c534f988b969a2cfa06` after. All were built with the same optimized MSVC and strict floating-point settings.

The removed visual-only pass has no positive stock timing denominator. Both stock and the candidate omit it entirely. Other timing boundaries require their own measurements. In particular, existing point-to-point target motion has stopped, threshold and equal-endpoint differences separate from this extra pass. No general authored-collision or simulation parity claim is made.


### Local acceptance

The replacement pair and three independent short candidate starts passed after the single unexplained access violation. Default selection was updated only after the paired runs, identical source and binary checks and independent review. The original local DLL, build manifest and two matching selector files are preserved in the release receipt directory. The normal check-only builder and Core E runtime verifier both accepted the candidate. Existing processes keep their loaded DLL until restart.

The visual slide branch meets the zero-work criterion. Stock has no call at that boundary and the candidate produced zero extra segments and 0.000 ms in its indexed timer with authored collision disabled. The measured fixed-workload count, state and geometry controls were retained. This criterion is specific to the removed pass. The positive authored cases verify regression behavior independently. Point-to-point trajectory differences and the cost of the remaining simulation stay in the simulation investigation.
