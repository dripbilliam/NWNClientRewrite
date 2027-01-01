# Work diagnostics

In the **Alloy settings** open **General → Performance → Work diagnostics** and choose **Work capture**. A mode change takes effect on the next live world tick. Selecting Off or leaving the area finishes that file. Neither the previous Godot timing logger nor a restart is required.

| Mode | What is recorded |
| --- | --- |
| Off | Default. No capture file, writer, frame ring or Tracy startup. The client polls the mode. |
| Counters | Per-operation counts and bytes grouped by thread, site, actor lifetime, immediate source, resource and outcome. The value field keeps the last observation in a bucket. No individual span times or parent IDs. |
| Timing | Timed spans and renderer observations. Standalone instant notices outside the renderer are omitted. |
| Entity | Enter a decimal or 0x hex object ID. Captures that ID, its direct effects as a source and selected descendants. Unknown IDs are -1. An invalid filter turns capture off. Filter by lifetime in the report. Ancestors outside the selection can be missing. |
| Full | Timed spans, instant events and links across frames and jobs. Use a short capture for detailed attribution. |
| Hitches | Full details around slow frames. The default threshold is 20 ms. Also triggers on a doubled rolling mean after warmup or a sudden total or per-operation count spike. |
| Benchmark | Presentation, render call spans and renderer gauges. Gameplay markers and bridge spans are disabled. Use matching instrumentation for comparative runs. |

From the repository root, this reads the most recently updated capture. Omit the two optional filters to see the entire scene.

```powershell
py -3 godot-client/tools/alloy/work_trace/report.py --source 751 --entity 757 --markdown .cache/cause.md
```

Each session writes `work-*.jsonl` in `.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64/host-data/logs`. The background writer flushes every eight frames and on triggers. Live reports use complete lines only. A missing footer identifies an open or interrupted capture. In Hitches, a quiet file can contain only a header until a trigger. A completed quiet file has no frame records.

## What to check first

1. Use Counters to check how often a particular resource or function runs. **Units** count work. **Samples** count records. Filter by operation, outcome in the CSV, resource, entity and lifetime. Reported calls need not correspond to physical reads.
2. Use Full or Entity to inspect a suspicious operation. A source is the actor or event responsible when known. The subject is the affected actor. The parent is the immediate calling scope or explicit scheduling request. Follow an example event with `--event` to see the causal chain.
3. Check per-frame totals against a controlled fixture, including empty frames. Then inspect repeated calls, unchanged results, invalidations, queued work without an observed receipt and time between submission and completion. A missing parent can mean a capture started late or an older job outlived the retained history.
4. Use Benchmark or a separate matched run for performance comparisons. Full capture adds formatting, synchronization, allocation and disk overhead. An intervention requires evidence of unnecessary work and a separate correctness check.

## Coverage and limits

- The live path covers wire decode, ordered dispatch, raw snapshot commit and continuation, paired JSON submission and join, movement, visibility, actor publication, combat, reaction queues, animation callbacks, effects, model and texture requests, bridge calls and CX world submission and present. A numeric token crosses deferred calls. Scope stacks stay on their own thread. No network message bodies, filenames from resource paths or scene references are retained by the recorder.
- The OS thread ID, wall time, managed allocations, presenting thread CPU and process GC pause deltas are separate observations. The native catalog worker reports actual read scope and the owner records delivered bytes and waits. The paired JSON join measures caller delay. Godot worker internals, kernel-only movement, server and JavaScript execution, driver allocations and unexposed CX or Rust internals have no inferred cost.
- Draw, scene, light, shadow, model cache and texture catalog statistics reuse available CX observations. Period totals may reset. Texture sharing, uploads and resident bytes are catalog-wide. Existing detailed profiling supplies delayed Vulkan waits, commands, GPU samples and passes when enabled. No additional query consumes them. A texture lookup, a replacement call, a cache miss and a GPU upload are different operations.
- Events are grouped by completion between successful world presentations. Warmup and incomplete intervals stay out of frame-time summaries even with `--include-boundaries`. There is no invented frame for a job still in flight. Compare only closed captures with no drops.
- The limits are 128 nested scopes per thread, 65,536 retained links, 8,192 rows per frame, 384 queued frames and 196,608 queued rows. Hitches retains up to two seconds before and after a trigger, with at most 300 frames or 98,304 preceding rows and a one-second cooldown. Sessions stop at the first frame crossing 512 MiB. Check loss counts and truncation before interpreting results. Toggle off and on for a new session.

## Reports

Run from this folder with Python 3.11+ and its standard library. The tools read v1 JSONL, index one frame at a time in a temporary SQLite database and leave the capture untouched.

```powershell
py -3 report.py work.jsonl --markdown report.md --json report.json --per-frame calls.csv
py -3 report.py work.jsonl --generation 3 --entity 42 --life 11 --source 9 --source-life 8
py -3 report.py work.jsonl --resource armor --frame 608 --top 50
py -3 report.py work.jsonl --event 471 --chrome cause.json
py -3 compare.py manifest.json --markdown comparison.md --json comparison.json
py -3 -m unittest -v
```

Use an event ID from a candidate row with `--event` to show its ancestors and the entire causal root. Other filters are exact and combine with that root. `--op` selects a single operation. Chrome trace JSON opens in Perfetto and contains flows across threads and frames. Counters have no timestamps, so they appear as instant markers at frame start. The per-frame CSV includes all observed groups. Markdown shows ranked rows. JSON retains all frames, operations and target identities and caps detailed rankings at `--top` (default 25).

### Frame costs

`frameCosts` in the JSON report separates the frame owner's work from other threads. Each operation includes mean, p95 and peak units, self time and managed self allocations across clean frames. Quiet frames count as zero. The peak for units can belong to a different frame, entity or immediate source than the time peak. The report ranks operations by the difference in average self time between frames of at least 18 ms and shorter frames. Check both group sizes before interpreting a difference.

The breakdown excludes partial, warmup, invalid and loss-marked frames even when boundary rows are requested. Ambiguous overlaps or work crossing frame boundaries withhold costs for the affected thread and frame. An operation with missing cost samples retains its counts and leaves that cost distribution blank. Counters alone cannot explain elapsed time. Timed spans include waits. Adding up work from concurrent threads overstates elapsed frame time.

The `world.*` spans cover party updates, lighting, environment, props, actors, effects, targeting, lamps, view lights, highlights, chat, nameplates and the current target. A stopped stage records its exit. Use the existing frame, render and GPU observations for presentation. The new spans end before drawing.

### Saved frame drops and native zones

Run [incident_stages.py](incident_stages.py) in this directory on existing Alloy frame-drop logs. It uses the render frame number, generation and visit to associate a saved incident with its coverage window. A drop can be written after its window ends. The baseline weights the window means by their interval counts, including slow frames. Only the saved peak of an incident has detailed stage data. Its mean cannot be applied to all slow frames.

```powershell
py -3.12 incident_stages.py frame-drops.jsonl
py -3.12 incident_stages.py frame-drops.jsonl --trial run.native.alloy.json --walk crowd --native --json crowd.json
py -3.12 incident_stages.py a.jsonl b.jsonl --trial a.native.alloy.json --trial b.native.alloy.json --walk both --native --json both.json
```

For gameplay, pair each log with its own first-visit report in the same order. Check the original run identifiers and time ranges before pooling files. Filenames alone cannot establish that they belong together. Choose `crowd`, `map` or `both` according to which windows the driver saved. The filter accepts complete ten-second windows inside those endpoints, with one update per present, continuous focus, no texture retries and no reported loss. It excludes the first window of each visit, partial windows and transitions. Without a trial, a focused window may include test actions and resizing.

`--native` also reads the complete walk endpoints. CX's CPU counters must cover the same thread, row, segment, generation, frequency and presentation count. The JSON includes every recorded zone and pass. Zones nest and may span other work on that thread. GPU query pairs arrive late and can include waits. Individual pass totals use presentations as the denominator. Overall graphics time uses reported graphics intervals. Neither can be attributed to an individual saved peak. Do not sum these timings.

### Snapshot processing

Snapshot wire, commit and acknowledgement keys use `c<connection>/g<generation>/s<serial>/t<process frame>`. Match the first three fields across delayed reads. The header becomes a parent only after validation. A superseded header cannot claim the next chunk. `protocol.motion` reports each accepted actor with `c<connection>/g<generation>/d<disclosure>/r<revision>/t<process frame>`. An unknown number is -1. The disclosure tag belongs to the wire and remains distinct from a renderer lifetime. The process frame identifies the engine update. Use the recorder's presentation boundaries to detect multiple updates before one successful presentation. A commit can finish without an acknowledgement after a callback changes the current owner. Keep `protocol.decode`, deferred delivery and synchronous application separate when checking a burst.

Follow `protocol.raw-world-end` into `snapshot.core`, then compare the header, world and UI deltas, wind/voice/look, transition and combat scopes. The UI splits object disclosure, names, speech, inventory, desktop and panel work. Visibility, entity API publication, the final steps and acknowledgment have separate spans. The staged entry path keeps its existing measurements.

On the receiver, `delta.row` identifies the actor and lifetime. `delta.model_key` records the packed byte count and whether hashing ran. `delta.prior_key` counts the planner's prior-key copies. Combat, notifications, collision and perception have independent spans. `visibility.lookup` records the string key and numeric fallback separately. `lamp.area` reports a scan or reuse and `lamp.area_row` identifies the valid rows visited. Counter mode measures calls only. Use a timed work trace to compare costs.

### Actor playback, wind and movement

- `animation.ensure`, `animation.pivot` and `animation.validate` separate readiness, the gameplay pivot and validation of a playback request. `pose.scale`, `pose.cast`, `pose.special` and `pose.equipment` record observer calls. Each call can exit early. A call count alone does not indicate a changed scale or a new effect.
- `actor.placement`, `actor.colours` and `actor.wind` separate publication checks from `actor.advance`. Advancement covers the whole scene. It leaves the caller's source intact so that a footfall by another creature retains its actual owner.
- `animation.recipient` counts initial owner lookups on callback entry, excluding checks after a synchronous signal. `animation.serial` and `animation.normalize` capture reads of playback serials and conversions of event names to lowercase. `animation.replacement_serial` is a separate read in playback dispatch for the local replacement queue.
- `walk-two` expects 16 scene advances, 64 actor publications, 96 body and robe requests, 100 arrivals and two primary footstep calls from 757. In `callback-listener` only 751 has a raw listener and it must receive the robe and body events, in order. `callback-detached` removes it. Both actors still send the same requests.
- Seven `wind-*` stages check the default player, transfer of control, pause, two visible creatures, steady visibility, unloading and disabling wind. `wind.query` separates the unloaded marker, client mode and visibility provider. The independent `fixture.wind_mode` callback confirms actual calls by owner.
- `floor-shared` sends two actors through the same installed test floor 16 times each. One uses the first ray and one needs the second. `motion.tile_read` groups the surface definition, dimensions and tile array by inherited actor. [The floor fixture](../motion_floor_check.gd) also checks the property getter directly. Run that script with `--before-tile-reuse` on the instrumented control, then pass `--expected=<control digest>` to the updated script to compare the full projection results and callback transcript.

## Reading the evidence

- Frame metrics cover the selected frame numbers and generations. Entity and resource filters narrow work only. Warmup and partial frames are excluded unless `--include-boundaries` is set. Losses, discontinuities, trigger records and missing links describe the whole file. End losses are cumulative.
- Samples count recorded rows. Units sum the producer's count, including coalesced counters. Rates divide by selected frames, including quiet ones. Gauge values are snapshots. Period and catalog totals can reset. Vulkan pass reports can arrive late.
- Self time subtracts the union of contained, same-thread direct children before filtering. Inclusive spans overlap. Neither their sum nor thread totals are frame latency. Self allocations exclude known nested allocations. Unknown, overlapping or inconsistent allocation samples are omitted. Check timed and allocation sample coverage. `bytes` is producer-reported traffic.
- Identity is area generation, entity and lifetime. A -1 field is unknown. Source IDs and root links are separate evidence. The deferred gap runs from parent end to child start. It can include other work.
- Repeats share a frame, operation, site, owner, source, resource, result, value, count and byte size. Distinct inputs can still look identical. Missing receipts mean no observed applied, consumed, discarded, rejected or failed descendant of a submission or queue event. Uninstrumented consumers and window boundaries can hide work. These rankings alone establish neither waste nor savings.

## Reproducible checks

The isolated host suite runs `work_trace_host_check.gd` against the installed game catalog, with two simultaneous ice texture owners in a private profile. The fixture labels its synthetic cause and performs 0, 1, 2, 4, 8, 16, 32, 64 and 128 probes. The 255 probes run in addition to 44 normal checks. One intentional rejection tests missing texture handling. The fixture never presents a player frame.

```powershell
py -3 report.py $fixture --include-boundaries --expect ice-checks.json --markdown checks.md
```

An expectation file is a list of `{"match":{"op":"fixture.target","source":751,"entity":757},"units":1}` entries. The report checks the whole closed file independently of display filters. It exits with status 1 on count differences. The signed delta and an example event identify the first places to inspect. Omitted fields are unrestricted. The script rejects dropped or interrupted captures.

The recorder tests live under [trace-test](../../../../alloy-host/updates/trace-test/). Run the project with .NET 10. The default run checks counts, allocation, identity, filtering, worker ancestry, overflow and synthetic hitch triggers. `--keep <directory>` preserves fixtures. Use `--measure` only with other games closed. It reports the median and p95 cost of the producer and frame seal across nine sizes. It excludes writer shutdown and cannot establish a gameplay gain.

### Expected versus observed ice lookups

Run this from the repository root with a completed isolated host build. Its host and extension must match the installed client. The test uses two headless processes, new private profiles, Counters and Python 3.12. An older host-session directory needs the current test scripts staged.

```powershell
pwsh -File godot-client/tools/alloy/work_trace/check-ice.ps1 -BuildRoot $buildRoot -Install $gameRoot
```

The [fixture](../ice_lookup_check.gd) reads installed models and resource availability before it issues the first request. Two wizards share ice (effect 465). The control submits the texture once per wizard. The normal path runs both placement and attachment. Each path checks the native texture and restores both appearances. Two fresh processes reverse the order so each path runs both cold and warm.

| Catalog operation for both actors | Cold before | Cold expected | Cold observed | Warm before | Warm expected | Warm observed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| MTR resolution | 1 | 1 | 1 | 0 | 0 | 0 |
| TXI resolution | 51 | 1 | 1 | 50 | 0 | 0 |
| Format probes | 204 | 4 | 4 | 200 | 0 | 0 |
| TGA location | 51 | 1 | 1 | 50 | 0 | 0 |
| **Total** | **307** | **7** | **7** | **300** | **0** | **0** |

The first cold submission resolves the material, sidecar, four candidate image formats and one winning location. CX shares the result with the second owner. Both control runs matched the expected counts. The baseline comes from `b95de766`. Catalog counts include only the receipt side of each request. Physical reads, uploads and frame times were outside this check.

[VisualWorld._begin](../../../systems/visual_world.gd) still starts the runtime and selects attachments. [EffectWorld](../../../systems/native_render/effect_world.gd) updates both program activations and signals the [presenter](../live_world.gd) twice. Only a successful first submission during this start can satisfy the initial attachment. A different program, actor profile, presenter, model, key, placement revision, texture or intervening write requires another submission. The receipt expires at selection. Nothing is cached across starts.

At `136ac38a`, the presenter sent 15 model indices per actor. The host returned immediately for 19 grafts. The presenter now uses the successfully admitted plan and sends only the five and six independent roots. Together these require 11 bridge calls and 11 CX replacements, down from 30 and 11. Restoring bitmaps and palettes still visits all 30 pieces. In v0.18.6, `Alloy/Seam/ObjectTex.cs` lines 71–77 and 141–155 walk 25 eligible mesh slots per actor, including 11 non-rendering robe meshes. When the override is already present, `SourceChanged` and `LocateFor` in `Alloy/Db/TexRegistry.Load.cs` and `Winner` in `Alloy/TexLoad.cs` check the resource again. Each slot needs one TXI request, four format probes and one TGA location. The duplicate cost 2 × 25 × 6 = 300 catalog calls.

The source IDs below identify test actions. Each trace keeps the actual actor and lifetime separately.

- 111 and 121 are the control submissions. 211 and 221 are placement. 212 and 222 must retain their callbacks and issue zero native requests.
- 311 and 312 restore the appearance between placement and attachment. The second submission must put the ice back.
- 411 selects the effect again after detachment. This must trigger all 150 source checks for one wizard.
- 511 and 512 remove and readmit the CX actor while keeping the same gameplay node. Admission replays the texture. Attachment must still reach CX and perform 150 source checks.

Run `py -3.12 ice_lookup.py first.jsonl second.jsonl` in this folder to compare saved trials. Use `--baseline` for the original six-callback recordings or `--per-piece` for recordings made at `136ac38a`. Unexpected order, lost events or a mismatch in any callback's predicted work fails the check.

## Effect and lighting counts

To include the five additional headless trials, supply installed DensePerf area headers. Use the same game and build as above. Add `-NativeMotion` to the last command when the isolated project has the native movement kernel loaded. This switch checks which path ran. It does not select a different runtime.

```powershell
$areas = Join-Path $buildRoot '.cache/host-session/work-areas.json'
node godot-client/tools/alloy/weather_inputs.mjs --install $gameRoot --dense .cache/alloy-host/denseperf/modules/DensePerf.mod --output $areas
pwsh -File godot-client/tools/alloy/work_trace/check-ice.ps1 -BuildRoot $buildRoot -Install $gameRoot -WindowAreas $areas
```

[Publication counts](publication_counts.py) rejects missing or repeated updates, incomplete captures and unexpected work per owner. Run `py -3.12 publication_counts.py effects.jsonl lights.jsonl crowd.jsonl positions.jsonl` for the 110 stages, adding `--native-motion` for a kernel capture. The four files cover 72 effect and movement stages, 5 lighting stages, 29 crowded owner stages and 4 voice stages. Splitting them keeps each trial below the counter limit. The idle trial performs its own assertions directly against the installed native runs.

For the 110 stages at `f0cbb0b8` keep all four files and use `--before-robe`. `--before-owner` checks the intermediate two-piece idle build before passive owner reuse. Add `--audio-control` only for the instrumented control which calls `advance()` and visits and ticks every blank voice. Earlier versions omit the positions file. Use `--alpha-control` for 106 stages before the live class fix, `--before-live-alpha` for 94 after initial idle retention, `--before-idle` for the preceding 94, or `--crowd-control` for the instrumented crowd baseline.

Older versions use just the first two files. Use `--baseline` only for `136ac38a` with the same fixtures and the trace markers for lamp plans, lamp definitions and rig searches. Use `--original` for the 23 updates at `88596083`. Use `--before-expansion` for the 43 updates at `359b5f12`. Use `--before-walk` for the 52-stage control before clip and visibility changes or `--prior` for `f314d057`. Use `--before-delta` for the 61-stage instrumented control before the receiver changes. Use `--before-poses` for the 61 stages at `6fbf3018` and `--before-actors` for the 71-stage instrumented control. Use `--before-effects` for the 71 stages at `0a3ab797` and `--effect-control` for the instrumented shield and program control. Use `--before-crowd` for the 77 stages at `a381981d`.

### Crowd, rig and owner controls

- [Idle playback](../idle_playback_check.gd) expects 50 initial requests for 48 primary pieces and two following robes, then zero requests on seven unchanged steps. It checks 384 primary and 16 robe observations. Reasserting in robe-first order at a fixed native phase must preserve each run and all sampled hand poses. Same-name writes, swapped body and robe writers, replaced writers, listeners and changed runs invalidate retention. Native start times may differ across admissions. Compare within one session.
- [Voice positions](../effect_position_check.gd) verify 128 independent clocks and destinations, with 16 or 32 moving actors. Expect 256 preparations per 1,024 writes in grouped order and 1,024 when interleaved. Both now need 256 disclosure reads. The custom writer can move the pivot on every call and still needs four preparations. The all-blank native case has zero `audio.visit` and `audio.tick` events. In the control, each voice contributes one of each per step. Mixed, delayed, withdrawn, callback-created and custom voices have independent checks.
- [Opacity owners](../alpha_owner_count_check.gd) repeat all six cases on the base world, the gameplay world with pending appearances and a derived test class. Only the exact built-in owners may reuse a checked constant write. All three must perform 39 writes each.

- `animation.rig_read` counts the actor dictionary probes in playback, clip length and primary length, including the old repeated lookup inside name resolution. A single call needs one current rig. The checker derives each actor's calls from the existing stationary, turning, walking, correction, side change and callback steps. Replacements, gait selection and animation requests are still resolved for each call.
- [Crowd owners](../effect_owner_count_check.gd) use 48 actors with three separate durations each. The 16 ordinary steps need 768 source observations, 768 native lifetime reads and 768 disclosure reads. Queued routing still requires a second check. Only even actors fall back to the alias in the alias stages. [Ordered callbacks](../retained_duration_check.gd) change a future owner’s disclosure or native lifetime while both pivots stay put. Its clock must retire before it ticks again.
- `effect.order` records each physical list snapshot with its size. Replacing three IDs at the same list size requires a new snapshot on the next walk. All three new durations must start, then each must follow its own actor for four more updates.
- [Shared parts](../effect_part_count_check.gd) run six bursts with self targets, separate sources, replaced names and membership, mutable arrays and a new actor using the old ID. `effect.part_list` distinguishes indexing from copying, and `rig.part_index` counts actual index builds. The check verifies each chosen anchor and independent definition state before model admission.
- [Opacity owners](../alpha_owner_count_check.gd) check the 17 selected models on every steady write. A nested write must see the new roster immediately while the outer write finishes on its original states. First-touch metadata, a custom model owner that clears its input, a replaced lease and a custom selector that changes disclosure all require the guarded path. `effect.alpha_recheck` records the check before or after publication and whether the owner changed.

### Earlier publication controls

- `shields-idle` publishes four shields per wizard for 32 ticks. Expect 256 unchanged pose decisions, 64 anchor searches and zero new snapshots or CX pose calls. Moving shield 2 and restoring it each require exactly one snapshot and one submission. The checker verifies `effect.attachment` by serial on the other shield and beam stages too.
- `alpha-steady`, `alpha-pulse` and `color-cycle` each move one actor through 32 steps. Durations 1 and 2 can share a binding. Duration 3 invokes a synchronous callback, so duration 4 must validate its binding again. Expect three `effect.duration` and one successful `effect.passive` per step. The control also tried the passive path on duration 3 and failed every time.
- Each program must produce 32 accepted writes on actor 1, effect 3, visual 2. The checker counts `effect.alpha_word` at the command boundary. Constant alpha needs no encode or decode there. A pulse still decodes one command per step. The actor owner retains its own precision checks. The fixture checks all 17 alpha words on each opacity step, all four clock increments and all four live voice positions. These tests use the real backend with a controlled target. Only the shield and beam figures above count CX pose calls.

- Five `delta-lamps-*` stages send 48 rows, repeat the same acknowledged array 32 times, replace it with equal data, edit it in place through the ordinary API and restore the earlier value. Only the repeat stage can skip the scan. [UI header checks](../ui_header_check.gd) exercise real wire framing and reject reuse on direct input, a fresh array or a completed commit.
- The four `delta-*` actor stages start with four admitted creatures, change only names for 16 updates, verify a settled planner and exercise invalidation on a separate actor. Each name update still requires four combat synchronizations, four notifications and six native animation requests and callbacks. A new ID, changed equipment, a nested edit, a different disclosure lifetime and reappearance after removal must all hash. [Work trace checks](../work_trace_check.gd) independently count the actual visibility reads with tracing on and off.

- A bow with six installed arrow models is offered before binding, then retried on binding. The first successful offer must send six prefetches. All 32 unchanged advances must run without revisiting the hints. Re-equipping the bow and replacing the ammunition table each revisit the six accepted hints without another native prefetch.
- Four actors advance through 51 syncs, including stationary updates at fixed and fractional intervals, a turn, a correction, a changed step and a fresh native admission. Each `motion.input` compares the exact scalar inputs with the previous accepted submission for that admission. `motion.field` names the inputs that changed, including the step when it changes alongside other inputs. The trace omits raw motion values. Multiple fields can change in one submission. It never skips the native call. The diagnostic comparison has its own span.
- On stationary ticks, owners 752 and 753 may retain the proven primary run. The other two bodies and two robes still issue requests and callbacks. The checks name the actor, model slot, clip, query site and callback role. The four separate `swap-*` samples read a walking actor's time and length after each advance. The installed `equipment_pixels_check.gd` exercises actual replacements.
- Three walking stages cover one moving wizard, the second joining and both moving together. `animation.times` distinguishes the primary gait lookup from general validation and follower lookup. `animation.clip_reuse` records a successful same-binding primary lookup used by immediate repeat playback. `walk-side` changes the side through the normal playback setter and requires the independent read even when both sides resolve to the same clip.
- Five `look-*` stages each check 16 ticks with two observers sharing two roster positions. `look.point` counts collected positions. `look.distance` identifies each observer and candidate. `look.visibility` counts individual numeric and string probes. `look.roster` separates empty and listed exits from searches. The fixture checks the selected ID even when no candidate is visible. These trials exercise target selection, without requesting a head turn.
- Counts are totals per stage and owner. They cannot establish event order within a coalesced counter. Keep the standalone gait, playback, selection, footfall and equipment tests for behavior.

- [Effect and lamp fixture](../publication_count_check.gd) gives each wizard four independent shields on one hand. Each pass should search two rig nodes, check eight poses and submit only the changed poses. Recreating the chest affects neither hand. Recreating one wizard affects four shields. A scale change affects just its own shield. A beam needs one new reference when only its far endpoint returns, and a pose and reference when its caster returns.
- All 48 lamps share appearance 267. One definition lookup serves all placements until either table changes. Switching lamp 10000 off and on must withdraw and add just that lamp. The initial 48 plans and two later enabled switch inputs account for 50 plan evaluations. All 48 IDs must be removed at teardown.
- [Blackout fixture](../light_publication_check.gd) checks 32 unchanged syncs, withdrawal of a different actor and readmission of the actual light owner. Only first use and owner replacement need both a view-light submission and a selection. The inherited check verifies CX fog, visibility and light state. Curve-backed lights retain host validation.
- Each test update has a unique marker ID. Calls with their own entity inherit this marker as source. Other calls inherit it as entity. Pose serials, lamp IDs, rig owners and the selected actor are checked individually. The synthetic markers are local to these tests.

These counters measure specific work in controlled updates. They do not measure live frame time or GPU cost.

## Optional NWNAnalog Tracy client

From this directory run `pwsh -File ./build-tracy.ps1` with the pinned local Tracy 0.13.0 SDK and MSVC. The helper verifies the local source digest and writes only to `.cache/alloy-host/work-tracy`. Set `$env:NWNANALOG_WORK_TRACY='1'` in the launch shell before starting NWNAnalog and select a timed capture mode. A matching 0.13.0 collector can connect on loopback. The bridge emits zones, event IDs, object and source IDs, and frame marks. The local listener remains loaded until exit. Clear the variable for later launches. The JSONL recorder works independently when no DLL or collector is present. The installed NWN client uses its own 0.10 tools.

## Matched comparisons

Create a manifest with one independently verified record per run. Paths are relative to the manifest. This example shows the shape of **one** record with illustrative values. Add the other records from their own evidence.

```json
{
  "kind": "scaling",
  "axis": "actors",
  "runs": [{
    "role": "analog", "path": "a.jsonl", "session": "header-session", "build": "header-build",
    "live": true, "verified": true, "evidence": "trial-a-receipt", "lost": 0,
    "frames": 300, "focusedFrames": 300, "shadowFrames": 300,
    "conditions": {
      "hardware": "test-machine", "scene": "room", "camera": "route-A",
      "viewport": "1280x800", "renderSize": "1280x800", "quality": "preset-A",
      "pointShadows": 4, "warmupFrames": 60, "measurement": "steady walk",
      "counts": {"actors": 0, "effects": 0}
    }
  }]
}
```

Provide only the measured window, or set `generation` and `firstFrame` on a work record to select exactly `frames` contiguous intervals. The reader checks header IDs, frame coverage, losses and end markers. Every work trace interval must show four bound cube lights. Synthetic, triggered, hitch and entity-filtered captures are ineligible. The live and verified flags attest to independent evidence of warmup, focus, workload, quality and other external facts. The tool cannot authenticate those assertions. All conditions must match, including extra fields.

For scaling, vary only the named count on a single build and mode. Missing levels from 0, 1, 2, 4, 8, 16, 32, 64 and 128 are listed. Slopes use adjacent measured levels. Repeated trials have equal weight.

For a stock pair, set `kind` to `stock`, replace `axis` with `"zones": {"analog.operation": "exact stock zone"}`, and use roles `analog` and `stock`. Map only equivalent units and scopes. Missing metrics stay unknown.

### GPU and retail control preflight

From this folder run `py -3.12 preflight.py controls.json` for one [research control](../../../../alloy-host/FRAME-RESEARCH-2027-01-01.md#recommended-sequence-and-stop-conditions). This checks the declared metadata only. It reads no captures, cannot authenticate the installed binaries or live populations and makes no timing claim. Use separate manifests for each control. See [synthetic examples](test_preflight.py).

| `kind` | Runs in order | Output / world render / effective scale |
|---|---|---|
| `window` | One client build, full → half → half → full | Half uses 1720×685 / 1720×685 / 100% |
| `internal` | One client build, full → half → half → full, `aa` set to `fsr` throughout | Half uses 3440×1369 / 1720×684 / 50% |
| `stock` | One `stock` and one `analog`, either order | Both full |

Full means 3440×1369 / 3440×1369 / 100%. CX rounds 1369 × 0.5 to even for internal scale. Window resizing can also change UI and presentation work.

For a later authorized comparison only, use the existing private secondary-display crowd trial with `NWNANALOG_ALLOY_CROWD_SAMPLE=1`. Set `NWNANALOG_ALLOY_CROWD_CONTROL` to `full`, `window` or `internal` for that process. Run the two four-session sequences separately. Each named control requests FSR through the isolated CX profile. Ordinary launches have no override. Do not change the user profile. The [host check](../crowd_control.cjs) requires the selected control, observed output, internal dimensions, sun coverage and four active point shadows at both ends. Inspect `visits[0].crowdWindow` for these dimensions. The ordinary visit dimensions apply outside that interval.

Verify actual FSR activation in the matching CX log using the `PostStack: FSR 3.1 upscales the world from` line for the recorded sizes. Reject a refusal or fallback. Check resolution controls separately from stock. Effective dimensions alone cannot establish the AA path. The sample's `effects` field counts effect models, and `poseOwners` covers all pieces. Neither supplies the missing population fields below.

Use the run records above with equal frame coverage, four active point shadows throughout and distinct paths and sessions. Omit `axis` and `zones`. Add the following fields from each run's evidence.

- Set `cxVersion` to `v0.18.6` and `cxCommit` to the full commit in [PINS](preflight.py) for retail (`d5083fdb`) or standalone (`86a020f8`). Keep the client build identifier in `build`.
- In `conditions`, record observed output as `viewport`, world render dimensions as `renderSize` (both e.g. `3440x1369`) and integer `scalePercent`. Include `serverContent`, `route`, `sun`, `aa` and `hud` alongside camera and quality. Use matching quality identifiers covering all settings outside the controlled dimensions and scale.
- In `conditions.counts`, report exact `actors`, `garments`, `effects`, `effectModels`, `emitters`, `particles` and `hudElements` for equivalent observations. Never substitute authored totals, rounded means or zero for unknown observations. Omit an unavailable field to fail the check.

### Stock Tracy export

The installed NWN:EE client uses Tracy 0.10, protocol 64. Use its bundled collector and exporter. For a dedicated private fixture already listening on the selected loopback port, the [existing capture driver](../../native_parity/capture_rig_stock.ps1) uses the following collector arguments. Leave user sessions alone.

```powershell
$tools = 'Z:\FullDecomp\NwnRootInstall\bin\win32\tracy'
& "$tools\capture.exe" -a 127.0.0.1 -p $port -s $seconds -o stock.tracy
& "$tools\csvexport.exe" -s '|' stock.tracy | Set-Content -Encoding utf8 stock-zones.csv
```

For a saved trace, only the export command is needed. Use `"format": "tracy"` on the stock record with the inclusive summary. The parser also accepts 0.13 summaries from the corresponding exporter. Pipes or tabs avoid unquoted C++ commas. Distinguish duplicate names by source, for example `"GUI [libsource\\guiman\\guiman.cpp:1352]"` in JSON. Self-time exports can share the same header and are unsuitable here.

The entire trace must match the independently verified measurement window. Summaries establish only calls and inclusive zone time. They cannot verify focus, shadows, build, losses or frame coverage. The archived `godot-client/.cache/crowd-cycle3/nativeZones.csv` is an import check only. It supplies no matched v0.18.6 evidence.
