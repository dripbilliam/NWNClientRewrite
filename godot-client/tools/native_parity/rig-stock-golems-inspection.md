# Golem idle comparison for #528

Use one looping `cpause1` run at speed 1 per golem for the neutral replay. This is the expected base animation. The recording proves which hierarchies ran but does not expose their live clip times, speeds, weights or overlay lists.

## Scene and model checks

The captured offline module matches the #488 pose fixture's SHA-256. Its area contains exactly two creatures. Each has faction 0, all 13 script fields empty, no conversation or authored animation override, and creature-only equipment in slots `0x10000` and `0x20000`. Neither has a held item. The fixture builder clears creature scripts in `prepare-stock-pose.mjs` lines 53–76 and prepends a camera snap to the original entry script in lines 123–129. This does not rule out engine-driven pose changes.

Both installed models match their fixture digests. Each has its own neutral clip, a 0.5 s authored transition, no idle events and no supermodel.

| Appearance | Parts | Neutral length at speed 1 | Position / rotation controllers | Skin meshes |
| --- | ---: | ---: | ---: | ---: |
| 89 · Iron | 40 | 3.00000 s | 1 / 20 | 0 |
| 468 · Demonflesh | 38 | 3.33333 s | 2 / 31 | 2 |

For the second idle capture, each model appeared once under `Scene::Animate` in every one of 909 world windows, including 60 warmup windows. The check matched the complete ordered Part names and parent indices against the installed models using the nearest enclosing Gob in the [offline event cache](nwn_tracy_rigs.md). Neither traversal contained a nested Gob or a dangling mesh. A second run on the same Gob would not require another hierarchy.

## Native dispatch

Addresses refer to the installed x64 executable with SHA-256 prefix `3b7cb1252e0edb2c`.

- Both appearance rows have `MODELTYPE=L`. The tests at `0x140979BC2–0x140979C57` select body type 3, stored at animation owner +DE by `0x14080A2DA`. Action 0 enters `0x140961AEC`. A body type other than 1 selects the `cpause1` literal at `0x140E6EF10` before replacement rules.
- Ordinary playback clears flags at `0x1407645EC` and forwards them at `0x140765438–0x140765444`. The neutral route leaves bit 0 clear. The dispatcher substitutes 1.0 for zero speed at `0x140966C01`. A queued one-shot takes a different route at `0x1407FD31D–0x1407FD332` with flags 1.
- `Gob::PlayAnimation` stores flags at `0x1400528B3`. With bit 0 clear, `Gob::Animate` branches at `0x14004E543` to the loop path. For forward playback `0x14004E700–0x14004E762` wraps only after time exceeds the clip length, subtracts the duration once and clamps any remaining overshoot.

## Wing skin boundary

Demonflesh has two eye emitters and two skinned wings on the same model. Each wing has 44 vertices and 34 faces. All ten wing drivers have idle rotation keys. Applying the 64-slot walk in `ExecuteSkinGPU` at `0x1400DEB90` to a complete gathered pose yields ten valid entries per wing before the second root stops the walk. Only five have positive vertex weights. Retain both palettes in a reconstruction. These counts describe possible submissions to `SetBoneMatrix` at `0x1400DEE43`. The recorded animation visits cannot establish draw visibility, render-pass multiplicity or actual skin CPU time.
