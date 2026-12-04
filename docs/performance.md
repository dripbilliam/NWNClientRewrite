# Performance and loading

Measure the client the player launches with complete geometry/effects, correct movement/server authority, and representative frame pacing. A component speedup, replay, and online session answer different questions.

Reviewed on **December 4, 2026**. The November movement replay formerly called the “latest checkpoint” is historical.

## Normal configuration

The [feature registry](../godot-client/systems/native_data/client_feature_registry.json) applies ordinary-gameplay overrides on top of direct/conservative defaults:

| Selection | Ordinary policy |
| --- | --- |
| Runtime | Exact Core E engine and accepted movement DLL |
| Rendering thread | Separate |
| Light input | Built-in registry |
| Detailed profiling | Off |
| Collision | Indexed |
| Render composition | Gameplay: enhanced history/surface output, CX particles, pooled lighting |

Explicit choices take precedence. Loading presets do not independently choose an engine/thread/capability. Saved effects/quality settings influence output. Inspect startup manifests and actual world observations.

The [accepted pin](../godot-client/tools/accepted-core-e-movement.json) records the exact engine/DLL identities and a live user confirmation of no FPS loss while moving in a dense area. It explicitly contains **no numerical FPS capture**, so it supplies no new FPS headline.

Recent source work reduces repeated terrain support/material checks, grass traversal/uploads, movement packing, visibility checks, empty combat polls, and unchanged light publication. These are implementation changes, not a fresh measured aggregate speedup.

## Loading phases

| Phase | Work to distinguish |
| --- | --- |
| Catalog | Install/Workshop discovery, manifests/indexes, winning bindings |
| Preparation | Reads/decompression, decode, models, textures/palettes, rig/mesh inputs |
| Entry commitment | Canonical acceptance and staged new-world creation |
| Player-ready | Controlled character, required terrain/collision, usable controls |
| Background completion | Remaining appearances, scenery, lights/effects |
| First use | Shader/pipeline compilation and first icon/window/effect uploads |
| Steady play | Matched idle/moving/turning/combat/UI workloads |
| Retirement | Old-world destruction, workers, cache maintenance |

A warm download cache does not mean warm decoded memory, GPU resources, or shaders. Report retained tiers. [Storage](resources.md) and [rendering](rendering.md) explain each stage.

Publication is cooperative: nominal area/entry budgets cannot preempt indivisible engine/GPU operations. Background work and destruction can create long tails despite improved average throughput.

## Useful comparisons

1. Record source/runtime/DLL identity, driver, resolution, camera, graphics, and effective flags.
2. Match scene/content population and workload; separate moving, turning, idle, combat, menu caps, and uncapped gameplay.
3. Separate cold/warm/first-use/settled phases; verify both runs complete background population.
4. Preserve input timing/counts and report lateness. Late replay is not equivalent network timing.
5. Measure FPS without profiling, then run separate attribution. Match instrumentation within paired tests.
6. Report frame-time distributions/stalls and identify per-frame, rolling CPU, render-thread, or actual GPU metrics.
7. Verify visuals, received outcomes, and cleanup. Missing effects/scenery or lower quality cannot count as equivalent work.

Do not add parent/child maxima or costs from unrelated frames. Aggregate worker CPU is not necessarily equivalent main-thread stall time. Screenshots establish views; headless tests do not establish graphics FPS.

## Historical movement replay

The retained November application `e62371bcf4380f09ccd72a9a3eae432dc4751106353e369eb438a025d72c5d30` reported matched input FPS 77→89 and quiet 97→97. Quiet means were 9.566 ms control and 9.623 ms candidate. Its geometry/settings/camera, 360 input operations, DLL provenance, and cleanup gates passed.

This supports that pinned replay, with no quiet-speed gain/public-server guarantee. Earlier input baselines varied 68–77. A later manual run closed with finish ACK and zero workers, while automated gameplay-success remained false. The original-client 170–200 FPS observation lacked a fully matched live camera/effects comparison.

The [retained FPS note](../godot-client/NATIVE-FPS-MAX-GOAL.md) preserves historical paths and session restrictions. References to holding the PC, an uninstalled candidate, or a “current” application describe that session, not today's build or standing instructions. Earlier results remain in [the archive](archive.md).

## Remaining acceptance and tools

Dense-scene tails, entry consistency, rigs/effects, render-thread work, and cold/warm transitions remain under [NWN-54](https://linear.app/nwnanalog/issue/NWN-54). A faster component does not close whole-client performance acceptance.

Use [DensePerf launch guidance](../godot-client/README.md#owned-localhost-work) and [generated flags](../godot-client/CLIENT-FLAGS.md). The [performance queue](../scripts/performance-queue/README.md) is a historical reference-client workbench with local fixture dependencies. Local tests/reports are not all distributed in a clone.

This documentation refresh does not create a new gameplay/GPU/FPS acceptance result.
