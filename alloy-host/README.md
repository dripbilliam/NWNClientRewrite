# NWNAnalog Alloy host

Every graphical launch uses NWNCX:EE Alloy. CX owns the render database, camera solver, frame recording, shaders, Vulkan passes and presentation. NWNAnalog supplies the window, input, accepted game data and resource access. The Godot application runtime still hosts client services and tools.

The backend creates and updates Alloy records directly. If Alloy cannot start or present the scene, the client reports the failure. There is no second renderer.

Use [the function inventory](CX-FUNCTIONS.txt) for current status, [the three phases](GOAL.md#2-mandatory-phase-order) for sequence and [the completion requirements](GOAL.md#19-phase-1-completion-conditions) for acceptance. [The handoff ledger](HANDOFF.md) contains historical results. The live world uses the area’s session catalog. The standalone preview alone opens a KEY file explicitly.

<a id="what-remains"></a>

## Integration status

**1 January 2027 UTC · Phase 3 performance (#57).** See [the latest five results and remaining comparisons](#january-1-performance-follow-up) and [the join regression check](#january-1-join-and-work-checks). Frame-time comparisons remain on hold.

**31 December 2026 · Work diagnostics (#57).** In Alloy, open **General → Performance → Work diagnostics**. Capture defaults to Off. Use Counters for repeated work, Entity for a single actor and the work it causes, Full for ancestry and timed spans, or Hitches for a rolling capture. The [capture and report guide](../godot-client/tools/alloy/work_trace/README.md) covers live reads, expected counts, overhead checks, Tracy and the conditions for a matched stock comparison. See [live crowd frame times](#december-31-live-crowd-frame-times) for the six-run comparison and [crowd and rig checks](#december-31-crowd-and-rig-checks) for the operation counts.

**29 December 2026 · All three phases complete.** The [function inventory](CX-FUNCTIONS.txt) records 63 verified native integrations. See the [functional checks](#focused-output-checks-on-v0186) and [matched measurements](#walking-measurements-on-v0186). The client uses the stable CX v0.18.6 renderer and native Rust. Godot still hosts the application, networking interface, gameplay state and input services. Only Alloy renders the client.

**Loading screen on the main client.** The server accepted the character, then the client stopped because CX could not open its NWSync source. With [the installed store binding](SessionStore.Bridge.cs), CX loaded, presented and released `ls_arelith` on entry and `ls_loader` on readmission in the offline artSession39e run. The ordinary menu and browser also passed. These checks did not log in to an external server.

**Private downloads.** The network client supplies verified NWSync data to CX in a session-owned SQLite store when required file resources are absent from the installed store. Installed databases stay read-only. In private43sessionA and private43sessionB, CX read two versions of the same TGA from separate downloads and released both through the normal module lifecycle. CX’s reader supports a single active manifest. The two catalogs were tested in sequence.

1. **Updated to v0.18.6.** The v0.16.6 exercise is complete. The [four unreleased changes](updates/POST-RELEASE.md) were reviewed separately and remain outside the stable build. The updated Rust client passed installed-content, window and offline menu checks. Both private DensePerf runs passed with streaming on and off. Across six area entries CX handled inventory tooltips, search, page changes, drag cancellation and Examine. The 16-slot preview and equipment restoration checks also passed.
2. **Functional checks passed.** The inventory, settings, animation, equipment, spell effects and live area changes passed. Repeated joins also cleared the earlier shutdown, texture and quickbar hover checks.
3. **Walking performance measured.** Matched walking frames averaged 14.62 ms after the change, down from 15.39 ms. The slowest frames can still exceed 16.67 ms. See the coverage and camera-orbit result below.

See [the full phase order](GOAL.md#2-mandatory-phase-order) and [the final acceptance criteria](GOAL.md#20-final-completion-conditions). The [baseline notes below](#direct-integration-status) describe earlier builds.

**Inventory search after action menus.** In `projection-4e2691a77`, Ctrl+F never reached the inventory. With TabTarget enabled and lock-on assigned to F, CX takes that key even with Ctrl held. `projection-33ec5f886` confirmed the handler. The original Rust chain gives TabTarget priority 50 and UI input priority 0. To exercise both services, use `tabtarget.enabled=1` and `tabtarget.lockkey=F14` in the private HUD trial profile. This leaves player bindings and CX dispatch unchanged.

`projection-718fd95d3` and `projection-e550f63ca` passed on the secondary display. Across entry, travel and rejoin in each run, CX accepted Ctrl+F, received text, released search on Escape, changed pages, cancelled a drag and opened Examine. All six quickbar tooltips drew and cleared. Each area had four shadow lights, zero failed or in-flight texture jobs and zero pending receipts at the checkpoint. Each process exited with code 0, three retired areas, no live texture references and no public connections.

**Camera cuts.** CX decides when a camera mode change resets the picture history. A mode change withdrawn before the next camera solve keeps that history. The two installed catalogs also verified that playback resets history on a jump to the recorded path and keeps it on the next smooth frame.

### Final Phase 1 connections on 29 December

`main` now contains the 200 earlier Alloy commits and the tested v0.18.6 update at `2dfae72e`, including standalone CX `7e246fc4` at that checkpoint. The current [bundle](updates/v0.18.6.bundle) pins standalone CX `86a020f8` with the native font scale, chat channel inputs and inventory drag callbacks. Write project changes only on `main`. Before each new exception, verify the checkpoint on `origin/main` and its matching standalone bundle as specified in [section 4](GOAL.md#4-alloy-is-immutable).

| Entry | Evidence | Next step |
| --- | --- | --- |
| #39 chat | Verified in `desk396b7a51701058` and `desk3914d0e0c14f7a`. All six visits recorded native text and skin commands. CX handled name completion, all six channel names and settings overlap. The same chat view survived travel. Each menu return released it and rejoining created a new view. | Verified. The live HUD checks resumed here. |
| #53 camera | In `win53-d3d066974` and `win53-6791e7686`, Windows confirmed capture, clipping and return to the original pixel on button release and server attachment. Both later lost focus after summon. `solo53-8f1696add` and `solo53-630fc65e4` passed travel, rejoin, combat refusal, possession and return to the wizard. The panel used its catalog and released its skin on teardown. | Phase 1 verified in separate trials. Keep focus changes in the functional checks. |

**Secondary display checks.** The isolated v0.18.6 client passed all nine window states on secondary displays, including 150% UI scale, monitor movement, fullscreen and restoration. CX ran the Rust world pass on three area loads and released every model. The input desktop and foreground window were unchanged at the start and end. No frame times were collected.

**Private chat verification.** After the earlier code 2 key rejection, the same client entered DensePerf using unchanged authentication. The disposable profile in [check-chat-desktop.py](../godot-client/tools/alloy/check-chat-desktop.py) selects CX name completion for Tab. The v0.18.6 default cycles channels. The script requires Python 3.12 with pywin32 and the local `-RendererTrial` server. Run `--streaming On` and `--streaming Off` separately. It verifies the native game window is on a secondary monitor and a separate non-input desktop.

**Focused camera verification.** Run [interact46/check.ps1](../godot-client/tools/alloy/interact46/check.ps1) with `-Flight -RequirePointer` from the project root in a fresh PowerShell process. Use an idle secondary display and Python 3.12 with pywin32. Wait for Photo Mode after rejoin, then keep the pointer over clear world space away from the exact center. The trial waits up to 15 seconds. The test dispatches button and motion events through the game window. A read-only Windows probe checks foreground ownership, capture, clipping and the cursor pixel before, during and after both gestures. Server attachment must restore the pointer before button-up. Ordinary `-Flight` runs can skip physical capture.

The earlier private DM checks were `i39on6d8fcb9769` and `i39off8ab934d771`. They predate the chat and photo panel catalog fixes. Each loaded 1,024 requested assets, travelled, disconnected and rejoined. The two runs ended with no public connections, engine errors, Unicode warnings or reported leaks. Both catalogs also passed the Quick Chat ownership and dialog rollback tests twice. All 40 inventory input tests passed, including server caption changes and a late update after deletion. In offscreen run `1798571170259`, both windows read the replacement tooltip on the first motion after an item ID was reused. Changes and clears during the same item lifetime kept CX's normal hover cache intact. In `1798571806000` the viewport, animation and font scale all reached 125%. CX changed and restored its text grid, and the party panel passed through release. The full tile and panel trial `1798572846742` passed after restoring the referenced child's default playback request. All 70 models, including 14 merchant models, were evicted with no surviving references. See [entry #39 in the inventory](CX-FUNCTIONS.txt#L40) for the source paths and test evidence.

### January 1 performance follow-up

This follows the [five research priorities](FRAME-RESEARCH-2027-01-01.md) from `875076c4` and the [earlier functional baseline](#january-1-join-and-work-checks) at `f0cbb0b8`. The new checks ran headless without a server, graphics window or frame-time collection. No CX code or installed binaries changed. Both movement paths passed the 110 expected-count stages. The integrated native run also passed the two shared-ice orders and the 48-actor playback check.

| Controlled work | Earlier baseline | This change | Preserved result |
| --- | ---: | ---: | --- |
| Idle requests, 48 actors over eight steps | 78 after the first reduction from 400 | 50 | All 48 primary pieces and two robes start once |
| Disclosure reads, 48 actors × 3 durations × 16 steps | 1,536 | 768 | 2,304 clocks advance |
| Disclosure reads, 32 actors × 4 interleaved effects × 8 steps | 1,280 | 256 | 1,024 voice positions written in order |
| Blank duration voices in one 128-voice, eight-step control | 1,024 visits and 1,024 tick calls | 0 of each | All handles, clocks and writes retained |
| Receiver context dictionaries for 16 one-actor deltas | 160 | 32 | 128 current-owner checks |
| Entity indexing and validation for 16 actors × 16 deltas | 512 source row visits and 512 formatted tokens | 256 visits and 0 formatted tokens | 256 ordered updates with stable references |

**1. Animation.** [Model rigs](../godot-client/systems/model_rigs.gd) now accept an exact single following robe and primary pair after a successful ordinary rest dispatch. The backend checks both active `pause1` runs separately before skipping another decision. No times are copied between them. The fixture counts 350 retained piece updates and reasserts all 50 requests at the same native phase. A negative control exposed a Godot callable equality issue when the body writer replaced the robe writer. Per-piece admission callbacks now distinguish both, even on the same rig. Changed playback, queue, stance, movement, correction, listeners, cues and lifetime continue through the ordinary paths. CX owns the clock, fade, blending, garment playback, pose and skinning. Live run inspection still has a cost.

**2. Effects.** [The record walk](../godot-client/systems/native_render/effect_world.gd) already verified the current lifetime and disclosure. Only an uninterrupted sequence of passive clocks uses that result. No proof survives a queue, resume, possible callback, changed status or the end of the walk. Bypassing invalidation in a test let a stale clock advance. The corrected version retires the future owner on the same tick after a writer changes either identity field. All three opacity fixtures including the actual gameplay class still deliver 39 writes each. Grouped voices retain 256 preparations for 1,024 writes. Interleaved voices still prepare 1,024 positions. The blank-voice control calls the actual audio advance in both versions. Mixed and delayed voices preserve callback order, including retirement and insertion during a callback.

**3. Native emitters.** The [paired check](updates/check-emitter-population.ps1) built pristine v0.18.6 `d5083fdb` and shipped standalone `86a020f8` separately, each with its matching Rust library. Their complete owner and node count reports matched byte for byte. Five brazier nodes, three jar nodes and three per shield account for all 32 registered emitters with eight shields. Membership followed 8 → 32 → 32 → 29 → 32 → 8 → 0. Revision changes were 8, 24, 0, 3, 3, 24 and 8. The replacement had a new identity. There was no duplicate registration in this case. This exercises the installed models, native scene admission and record fold. Pristine `EmitterSim.StepDb` needs an armed engine clock. No clock was fabricated. Visible particles, active simulation, culling and retail cost remain open.

```powershell
pwsh -File alloy-host/updates/check-emitter-population.ps1 -StockRoot .cache/cx18 -StandaloneRoot .cache/alloy-main-39 -Key ../FullDecomp/NwnRootInstall/data/nwn_base.key
```

**4. Delivery.** [The receiver](../godot-client/native_session_world.gd) compares live scalar context fields at every return from callbacks. The [entity registry](../godot-client/systems/client_api/entities.gd) builds its last-wins index while validating, before mutating any published state. Its private numeric lifetime comparison keeps disclosure and renderer identities disjoint. Wire fields and public references are unchanged. Temporary counters in isolated copies measured the two passes and string formatting. Both versions passed the same 16 × 16 observer test. Twelve malformed disclosures failed atomically even when hidden by later rows. A separate sender check verifies exact UTF-8 chunk boundaries, including paired multibyte rows. The protocol trace now retains accepted header ancestry across reads and identifies numeric serials and admitted movement revisions. The [receipt test](../godot-client/tools/alloy/bridge_receipt_check.gd) covers cancellation, stale owners, reentrant delivery and acknowledgement order. No live spike reduction has been measured. The ignored local inline-source assertion described below still fails. Its other 23 tests pass.

**5. Graphics budget from saved evidence.** The two earlier crowd sessions `70716c036b` and `608b9dc75c` averaged 15.437 ms elapsed and 15.320 ms presenting-thread CPU over 3,890 clean intervals. The wider graphics windows cover 4,677 presentations and 4,662 positive reads. The same banked GPU total is **11.015 ms per positive read or 10.979 ms per presentation**. The 35 named passes sum to 10.967 ms per presentation. The largest are deferred walk (3.591), water (1.890), post (1.445) and G-buffer (1.109). Across 269 archived crowd windows the difference between the graphics total and summed pass costs was 0.008–0.039 ms per presentation.

[LiveTiming](LiveTiming.cs) reads the native Vulkan bank on slot reuse. A read can contain multiple submissions and waits. CPU and GPU work overlap. If the current graphics cost must serialize, getting below the 110–120 FPS budgets would require 1.89–2.65 ms less graphics time per presentation. The presenting thread independently needs about 6.23–6.99 ms less CPU work. These estimates are conditional. Neither the hard throughput limit nor a new FPS result follows from them.

**Next authorized comparison.** The [control guide](../godot-client/tools/alloy/work_trace/README.md#gpu-and-retail-control-preflight) describes separate full/half/half/full sequences. The previous host forced full scale and the sampler rejected reduced targets. The explicit private controls now select the trial profile and check actual dimensions. Synthetic host tests and headless script compilation passed. The windows have not been exercised. Compare elapsed time, CPU, graphics coverage and low-latency sleep for each sequence. A graphics reduction with flat elapsed time points to continuing CPU pressure. A corresponding elapsed reduction warrants comparison of the expensive passes with retail. Then match original NWN + Alloy against NWNAnalog on the same route with observed populations, camera, four active point shadows and quality. Keep a short separate diagnostic for protocol spikes and deferred presentations. Do not enable diagnostic tracing in acceptance runs.

### January 1 join and work checks

These results describe the earlier checkpoint at `f0cbb0b8`. See the [follow-up](#january-1-performance-follow-up) for current counts.

**Server join.** The failing session reached its first world presentation and then reported `cx_chat_state during cx_interact_begin`. The presenter now holds real focus releases through interaction setup and suspension. It delivers them after the managed call returns, provided the same owner and generation are still live. The [party lifetime test](../godot-client/tools/alloy/party_lifetime_check.gd) injects focus changes during admission. Removing the new guard reproduced the premature chat and mouse calls. With the guard, active and suspended admission, refusal, stale chat views and retirement passed. The installed actor callback test also confirmed that CX still rejects genuine nested calls. The focus event was inferred from the call path. No external server was joined.

**Controlled work.** These are functional checks of the [January 1 findings](FRAME-RESEARCH-2027-01-01.md). No timing or FPS trial was run. Both script and native movement passed the [110-stage counter checks](../godot-client/tools/alloy/work_trace/README.md#effect-and-lighting-counts). The full headless runner also passed both shared-ice trials and the independent 48-actor playback check.

| Controlled input | Earlier work | Current work | What stayed intact |
| --- | --- | --- | --- |
| 48 stationary actors, eight ticks | 400 playback requests | 78 requests | 384 primary run observations, 44 same-phase hand and run checks, garment requests, listeners and custom writers |
| Two idle actors during movement and gait trials | 166 requests | 2 requests and 164 CX run inspections | All 166 readiness and pivot checks, plus all 96 separate stable packet requests |
| 32 actors, four consecutive effects each, eight steps | 1,024 coordinate preparations | 256 preparations | 1,024 independent voice writes and clock advances, with 16 or all 32 actors moving |
| Gameplay world, six opacity cases | 40 index selections and 43 ownership checks | 6 selections and 9 checks | 39 accepted writes in each of the base, gameplay and custom worlds |
| 16 changed actors in a 48-row snapshot, motion plus metadata | 16 extra full wire encodes | 0 extra full wire encodes | 16 projections, 16 prior parses, 16 replay comparisons, 16 emitted rows, exact chunk boundaries and unmarked acknowledgement base |

Only the ordinary rest producer can omit a decision. The receipt requires the same admitted primary writer, object, revision, side, stance and movement state. CX still owns the actual run, time, blend, animation and callbacks. The read-only `actor_runs` call allocates results, so the request reduction alone does not establish a net saving. Interleaved effect owners still require 1,024 preparations. A custom sound writer can move the pivot between calls. No voice array is shared or omitted.

**Emitter membership.** The installed models supplied five brazier and three jar nodes. Eight independent shield records added three each. The [windowless installed-model test](updates/EmitterPopulationCheck.cs) observed 8 → 32 → 32 → 29 → 32 → 8 → 0 registered parts through admission, a steady fold, removal, replacement and teardown. The replacement had a new native identity. Use the same isolated v0.18.6 `StartupCheck.csproj` build inputs as [the session check](updates/check-texture-session.ps1) with `-p:StartupObject=CX.Alloy.EmitterPopulationCheck`, and pass the installed `data/nwn_base.key` as its only argument. This checks scene membership. It cannot establish visible particles, GPU cost or the population of a retail session.

The shipped [bundle](updates/v0.18.6.bundle) identifies `86a020f8`. The earlier research used `b2028ac2` for its source comparison. I compared the shipped revision directly to pristine `d5083fdb`. The files for run queues, DB inputs, record folding, the emitter step, the DB pass and model definitions matched byte for byte. Neither checkout changed.

**Networking.** The reader borrows complete input during the synchronous scan and retains only privately owned incomplete data. The [mixed reader](../godot-client/tools/alloy/parallel_bridge_check.gd) passed 1,033 checks and [header restoration](../godot-client/tools/alloy/ui_header_check.gd) passed 21. The [session receipt check](../godot-client/tools/alloy/bridge_receipt_check.gd) passed 18 checks including movement before and after a paired delta, acknowledgement after commit, stale input and 129 latest receipts split into 128 and 1. It observes output at the send boundary and substitutes only the renderer admission and test observers. The sender retains the canonical prior-row replay because it protects field removal and metadata. An existing revision field or custom serializer takes the ordinary encoding path.

The 20 tracked sender tests passed across delta framing, movement identity, chunk pairing and UI reuse. An older local source assertion in `test/native-client-clock-world.test.js` still expects movement record construction inline in the session host. That file's host input matches the earlier baseline. The [current producer test](../godot-client/tools/alloy/motion_identity_check.mjs) exercises the actual serial and disclosure behavior.

**Later comparisons.** The [control preflight](../godot-client/tools/alloy/work_trace/README.md#gpu-and-retail-control-preflight) checks declared dimensions, pins, quality, camera, route, workload and four active point shadows. Seven synthetic controls passed. Matched retail and full-quality live results, presentation spikes and any FPS gain remain unmeasured for this batch.

## Focused output checks on v0.18.6

**Inventory drag and drop (#39).** In two one-player GodotQuick3 sessions (`b83961199e` and `1a81dc8441`), the Wizard dragged the same dagger from backpack (6,5) to (7,5), back to (6,5), into the chest at (0,4) and back to the original backpack cell. Each drag went through CX's HUD, a native 12/9 request, a successful server result and a matching repository update. The previous client marked the item pending without sending the request. NWNAnalog now delivers CX's commands through the active session and orders page requests behind deposits so the server can publish the item before switching pages. CX owns hit testing, placement, policy and pending presentation. Both trials closed the windows and released the area with zero faults and no public connections. Equipment masks, merge order and closed bag destinations were checked separately at the sender and packet boundaries.

Run [the isolated inventory test](../godot-client/tools/alloy/check-associate-inventory.ps1) with `-Transfer` on a secondary display using an unused local UDP port 5135. It uses a fresh character session and a private server with autosave off.

**DensePerf entry, travel and rejoin.** Two private live runs (`projection-b9d9929c6` and `projection-75679a264`) each loaded the first area, walked to a server position, used the world and inventory menus, travelled, returned to the menu, then rejoined and cast two spells. The server, client and CX agreed on 1.4801 m of movement in each run. Each of the six area checks verified 100 tiles, 80 props, actor ownership, fog, terrain alignment and four point shadow maps throughout 120 samples. The server selected clear weather. CX drew particles and recorded footprints. The installed weather checks separately exercise rain and snow. Both runs closed all three area lifetimes, with zero actor pose owners, effect models, listeners, texture references, faults or public connections. Both clients exited with code 0.

**Live spell models and effects, inventory #45.** The installed host passed [effect_models_check.gd](../godot-client/tools/alloy/effect_models_check.gd) with staged and packed Wizard models (`4b295a98` and `f7422b60`). Both exercised a visible shield, loss and recovery of its hand attachment, object ID reuse, a projectile and six sword cues. CX created and released the weapon effect.

In the isolated DensePerf session `projection-b9d9929c6`, the server sent three icon updates. A single click sent the Haste request. Mage Armor kept its button when the server withdrew Haste and CX rejected both stale views. [effect_bar_check.gd](../godot-client/tools/alloy/effect_bar_check.gd) now follows each server spell ID and caster lifetime to the model that CX placed on that actor. It reads the model’s world pose from CX and checks that both temporary models retire. In `projection-75679a264`, Haste (`vco_mehanelec02`, serial 1) and Mage Armor (`vco_smhanelec01`, serial 5) both attached at `handconjure` on lifetime 353. CX returned a seven-component root pose for each.

**Equipment and lifetime.** The main installation passed the shield, bow, dye and restoration sequence in `live-15868` with zero clock error. All 35 tracked models were evicted. A separate remote actor arrived with 24 model handles in `live-44008`. The installed `actor_lifetime_check` trial `b4e28c2b` completed 36 swaps over three visits, refused 44 stale requests and left no owners. Each visit deliberately submits one invalid prop pose to check refusal.

**Moving strike and reappearance, inventory #62 and handoff section 23.** The old check stopped at sample 159 because an 80-tick offset no longer gave the same gait phase. At tick 30 the slash had already reached 0.58052 seconds. [PlaybackCheck.cs](PlaybackCheck.cs) now uses CX’s actual clip times. It pairs the full-weight slash nearest the authored half-second pose with the nearest fully blended run phase, then tests the original blade pixel thresholds and wrist displacement. Every visible frame also checks the hand against the solved CX wrist. The pose test checks the moving feet and Rust’s stride, contact and attachment counters. A straight, constant-speed run need not deflect the wrist.

All seven installed pilot runs (`bladeG`) passed 207 frames each. The authored and late-admission controls matched at all 67 wrist samples. Stock motion passed independently. With native stride, the uninterrupted and returning actors reached the selected slash at different ticks. On redisclosure both the body and robe resumed their actual saved clocks. The submitted blade crossed the original threshold in each case, with a matched wrist displacement of 0.660 m and 0.685 m respectively. Neither the clocks nor CX’s placement changed.

The [v0.18.6 host check](updates/check-host.ps1) runs both procedural cases with and without 16 animated door removals. Each pair must have identical 67-sample wrist traces. The old comparison of uninterrupted and returning actors by tick belongs to the v0.16.5 build. During the 12-tick withdrawal, gameplay continues at the requested rates and CX has no actor to pace. On v0.18.6 the returning slash starts at 0.200 seconds while the uninterrupted slash has reached 0.232 seconds. Comparing those two poses as if their clocks matched gave a peak wrist difference of 0.795 m.

## Walking measurements on v0.18.6

### December 31 work diagnostics

The NWNAnalog host registers live controls through CX KnobGroup. The existing settings owner handles persistence. The recorder tracks operations, immediate sources, entity lifetimes, resource keys, job parents, OS thread IDs, wall time and managed allocations. The Godot protocol and presentation markers and the native extension share the same host session. CX continues to handle animation, effects, caching, rendering and presentation. All renderer observations come from published state or the existing profiling consumer. There are no new CX or Rust source changes.

The headless test used the real v0.18.6 client, an isolated profile, installed resources and two wizards. An explicitly labelled test trigger from object 751 applied ice to both actors. A concurrent effect on object 757 retained source 751 and both lifetimes. Counts for that trigger were reproducible across two builds.

| Observation for vdu_tex_ice | Actor 751 | Actor 757 |
| --- | ---: | ---: |
| Object texture replacement calls | 10 | 12 |
| Located texture file inputs | 25 | 25 |
| Missing TXI lookups | 25 | 25 |

These counts include multiple model parts. A lookup is insufficient to establish physical I/O, duplicate uploads or avoidable work. The wider fixture made 299 native texture checks, including 255 explicit probes across nine levels, and verified a single intentional refusal. After enabling the bridge immediately on area admission, all 27 model dispatches had matching catalog worker reads. The final run observed 24 worker thread IDs and zero lost rows. No player frames were sampled.

The recorder tests exercised a late callback after object reuse, counters, privacy, entity filters, overflow, partial shutdown, thresholds, per-operation spikes and quiet windows. With pre-existing strings, 16,384 disabled managed instrumentation calls allocated zero bytes on the producer thread. The cold counter test submitted 1,020 operations grouped into 765 rows and allocated 194,144 producer bytes including nine seals. This does not measure Godot or bridge overhead. The 45 gameplay checks, motion and visibility checks, 15 offline tests and headless host suite passed. The optional local Tracy DLL built and exposed its four entry points. The offline importer read 265 archived stock zones. No connected Tracy session, matched stock v0.18.6 comparison or elapsed-time overhead run was collected while another game was open.

**[Paired ice lookup experiment](../godot-client/tools/alloy/work_trace/README.md#expected-versus-observed-ice-lookups).** At `b95de766`, effect 465 sent the same texture twice per wizard. Placement and attachment caused 307 cold catalog calls and 300 warm. A single submission per owner required seven cold calls or zero warm. The extra 300 came from six resource checks on each of 50 already-bound mesh slots.

**Programmed texture startup (#48).** At `136ac38a`, NWNAnalog kept both gameplay callbacks and let the initial attachment reuse the successful placement submission during that same start. Both cache orders matched the control at seven cold and zero warm. Bridge calls fell from 60 to 30 and native replacements from 22 to 11. Restoring the appearance between callbacks forced a new write. Later selection and same-node native readmission each triggered the expected 150 catalog checks on one wizard. Staged and packed character assembly passed with real CX texture and restoration checks. The original 299 host checks and 182 lifecycle comparisons passed. No CX or Rust changes. These headless tests measure work at startup. They provide no live frame-time estimate.

### December 31 effect and lighting counts

These [headless checks](../godot-client/tools/alloy/work_trace/README.md#effect-and-lighting-counts) use installed v0.18.6 assets and CX. The control used the NWNAnalog scripts at `136ac38a` with the same test fixtures and count markers. The checks match individual effect serials and lamp IDs as well as total work.

| Controlled event | Counted work | Previous | Expected | Observed |
| --- | --- | ---: | ---: | ---: |
| Two wizards receive ice | Texture replacement calls across the bridge | 30 | 11 | 11 |
| Seven updates of eight shields on two hands | Rig searches | 56 | 14 | 14 |
| Same seven updates | Native effect poses | 48 | 25 | 25 |
| Four beam updates | Poses / endpoint bindings | 4 / 4 | 2 / 3 | 2 / 3 |
| 32 unchanged blackout updates | View-light calls / selection calls | 32 / 32 | 0 / 0 | 0 / 0 |
| 48 lamps sharing one appearance, one switch | Lamp plans evaluated | 290 | 50 | 50 |
| Same lamp sequence | Appearance definitions resolved | 290 | 1 | 1 |

The actor plan already identifies the 19 grafts that CX processes with their roots. All 11 native replacements remain. Restoration still sends all 30 bitmap and palette inputs. The paired cold and warm catalog counts remain seven and zero.

Only effects sharing a physical node within one synchronous update share its lookup. Every effect still checks its own pose. Replacing a chest no longer resends eight unrelated shields. Replacing a wizard rebinds that wizard's four shields. Replacing the far end of a beam rebinds just that reference. CX still owns the actual attachments and transforms.

View lights retain native curve validation. Recreating the selected light's owner replays membership and selection. Live switches update a copy of the ordered static lamp map. Changed area packets or tables invalidate the saved static plans. The native lamp checks saw 48 adds, one removal, one add and 48 final removals. The lamp sequence still walks the map to compare placements and manage pending work.

All 23 controlled updates passed. The old scripts failed the new expectations. The existing installed prop light, caster, staged and packed effects, fog, vision and attachment checks also passed. These are counts of specific operations. No live frame times, GPU savings or comparison with stock NWN were measured in this batch.

### December 31 projectile and actor counts

The extended [work checks](../godot-client/tools/alloy/work_trace/README.md#effect-and-lighting-counts) now cover 43 controlled updates. The comparisons below used the same installed assets, fixture inputs and count markers with and without each NWNAnalog change. The host, native Rust and CX sources are unchanged.

| Controlled event | Counted work | Before | Expected after | Observed after |
| --- | --- | ---: | ---: | ---: |
| 32 unchanged bow updates | Calls to the script's `ensure_models` | 32 | 0 | 0 |
| Same updates, six arrow models | Script checks for accepted model hints | 192 | 0 | 0 |
| Same updates | Native model prefetch requests | 0 | 0 | 0 |
| Four walking equipment handoff samples | Native time and length queries | 12 | 4 | 4 |

`projectile_world.gd` retries pending hints and remembers successful ones for the current equipment, pair of tables and area generation. The first bound update still prefetches all six models. Both re-equipping and table replacement revisit the hints. Actual projectile acquisition is unchanged.

The active primary animation owner returns both fields in one CX call. `model_rigs.gd` and `native_render/live_world.gd` consume that single result only for the same bound, following primary piece, event owner and matching clip. Other rigs keep the independent checks. Each sample saw a new walking time below the clip length. The installed equipment tests separately exercise real replacements, changed bodies and clips, a replacement during removal and a new disclosure.

Across 51 scene advances, four actors supplied 204 motion rows. Comparing exact inputs within each admission found 109 identical, 87 with only a different millisecond step, seven with changed gameplay fields and one fresh admission. All 32 stationary inputs at fixed 16 ms repeated. At a nominal 60 Hz only 44 of 120 repeated because the integer step varies. The backend still sends all motion inputs. CX receives the step for procedural movement. The 11 pose submissions and zero wind changes matched the scripted events.

The 38 stationary steps each have four bodies and two robes. The fixture predicted and observed 228 clip reads, 228 playback requests and 228 callbacks. It checks actor, slot, query site and event role. CX still handles playback state and callbacks.

The [frame cost report](../godot-client/tools/alloy/work_trace/README.md#frame-costs) separates frame-owner and other thread work and tracks 13 world stages. Offline tests verify attribution and missing-data handling. The installed functional checks ran headless with no live timing while a user game was open. These results establish call reductions only. The live cost of repeated motion and the impact on frame pacing remain unmeasured.

### December 31 walking and visibility counts

The [expanded check](../godot-client/tools/alloy/work_trace/README.md#effect-and-lighting-counts) now covers 52 stages. It compared the NWNAnalog behavior at `359b5f12` with the updated scripts using the same markers, installed v0.18.6 content and windowless native host. Both versions passed their own expectations and failed the other's.

| Controlled event | Work counted | Before | Expected | Observed |
| --- | --- | ---: | ---: | ---: |
| One wizard walking for 16 ticks | Walking body clip queries | 32 | 16 | 16 |
| Second wizard joins for one tick | Walking body clip queries | 4 | 3 | 3 |
| Two wizards walking for 16 ticks | Walking body clip queries | 64 | 32 | 32 |
| All three stages with robes and two controls | All native animation queries | 216 | 167 | 167 |
| Same stages | Playback requests / callbacks | 166 / 176 | 166 / 176 | 166 / 176 |
| Alternate model side, same clip | Body / robe queries | 2 / 1 | 2 / 1 | 2 / 1 |
| Visibility with numeric keys | Dictionary reads | 96 | 32 | 32 |
| Visibility with string keys | Dictionary reads | 128 | 64 | 64 |
| Explicit numeric null over visible string | Dictionary reads | 96 | 32 | 32 |
| One unmatched candidate | Dictionary reads | 80 | 48 | 48 |
| No visibility table or flags | Dictionary reads | 0 | 0 | 0 |

CX `DbAnim.GetAnimation` still resolves the primary length. The immediate base request can use that positive result on a repeated gait with the same active binding and model side. No length survives the request. The first transition, a side change, custom providers and independent robe playback retain separate checks. Both runs kept 33 scene advances, 132 motion submissions, 66 pose submissions and four primary footstep calls. The four corresponding robe arrivals stayed on the followers.

`motion.field` identifies each changed input. In the earlier 51-sync fixture the step changed 88 times, including 87 step-only changes and one concurrent correction. The first turn changed the animation once while all four turn ticks moved the pose. All 109 identical motion submissions remain. The earlier motion path averaged 0.154 ms per frame in instrumented walks. Any production comparison needs a live cost check. The detailed field comparison runs only during tracing.

For each visibility case, two observers share two positions across 16 updates. One is out of range. Numeric keys take precedence even when null. A missing numeric key permits one text lookup. The 160 selections, 160 position reads and 320 distance checks were unchanged. The visibility table is optional and these cases do not estimate its frequency in live play. CX retains head movement and fade.

The existing actor checks passed, including 972 gait requests, 80 provider comparisons, 132 playback rows, 13 target cases, native movement, equipment and footfalls. These tests establish functional counts. No live performance comparison ran while the user's game was open.

### December 31 live crowd frame times

**The eight batches produced no repeatable FPS gain in the live crowd.** The current build averaged 0.174 ms slower than the original baseline and 0.240 ms faster than the build immediately before the last batch. Both comparisons reversed direction on the second pass. The first two eligible windows of every run gave a similar overall result at equal duration, 15.348 ms before all eight batches and 15.527 ms on the current build. With two runs per build, the variation is too large to attribute either small difference to the code.

| NWNAnalog build | Run means (ms) | Intervals / time | Pooled ms | FPS | ≥18 ms | Worst ms | Mean actors / effect models |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Before eight batches `5606baec` | 15.816 / 14.916 | 3,278 / 50.03 s | 15.263 | 65.52 | 216 (6.59%) | 23.29 | 47.67 / 96.00 |
| Before last batch `a381981d` | 16.206 / 15.181 | 3,832 / 60.07 s | 15.677 | 63.79 | 340 (8.87%) | 28.93 | 47.58 / 94.80 |
| Current `bdb986df` | 15.435 / 15.439 | 3,890 / 60.05 s | 15.437 | 64.78 | 272 (6.99%) | 25.44 | 47.84 / 96.00 |

The live DensePerf module `fd0f9c79` had 48 walkers, with four effects requested on each of 32 walkers. All six sessions ran on the secondary display at 3440×1369, native scale, four active point shadows and sun shadows, with the same v0.18.6 client and Rust renderer. Each session started a fresh private server. The order was baseline, current, preceding, preceding, current, baseline. Movement, area travel, rejoin and disconnect passed in each session, with zero final faults and no remaining texture references. This compares NWNAnalog revisions only.

[The incident analyzer](../godot-client/tools/alloy/work_trace/incident_stages.py) selected 17 complete, focused ten-second windows inside the six 36-second crowd samples. Each interval had one engine update per presentation, with no texture retries or log losses. For each build, mean frame time is total elapsed time divided by accepted intervals. The three builds contributed 11,000 intervals in total. The first baseline session contributed two windows and each other session contributed three. None of the accepted intervals reached 30 ms.

| Selected stages (mean ms per interval) | Before eight batches | Before last batch | Current |
| --- | ---: | ---: | ---: |
| Motion | 1.333 | 1.298 | 1.283 |
| Pose inputs | 2.623 | 2.693 | 2.679 |
| Actors | 2.126 | 2.236 | 2.170 |
| Effect sources and records | 0.174 | 0.176 | 0.167 |
| Effect visuals | 1.736 | 1.710 | 1.697 |
| Protocol | 0.285 | 0.294 | 0.289 |
| World request | 2.914 | 2.996 | 2.970 |
| Present | 0.989 | 1.008 | 1.009 |

The last change shifted some work between effect sources and records. Together those stages fell by just 0.010 ms from the preceding build. Motion and effect visuals together fell by about 0.090 ms from the original baseline. Pose inputs and actor processing still cost 4.85 ms together. The current main thread used 15.32 ms of CPU time per interval. Delayed GPU timings across the longer walks averaged 11.01 ms over 4,662 reported graphics intervals for 4,677 presentations. These clocks overlap.

**Protocol processing showed the largest increase at the saved incident peaks.** It averaged 0.289 ms across all 3,890 current intervals and 3.252 ms at 51 saved incident peaks. It took at least 2 ms at 41 of those peaks and 6.598 ms in the worst 25.443 ms frame. The logger groups incidents, so the 51 peaks describe only a subset of the 272 slow intervals. They do not establish a network or server cause.

In the separate 1280×800 movement and camera test, [matching by instance and active NPC counts](../godot-client/tools/alloy/compare_live.cjs) retained only 100 equivalent frames against the original baseline (15.607 to 15.415 ms) and 105 against the preceding build (15.272 to 15.559 ms). Coverage was 36–38% and effect counts could differ. These short samples are excluded from the crowd totals.

### December 31 crowd and rig checks

The [94-stage publication check](../godot-client/tools/alloy/work_trace/README.md#crowd-rig-and-owner-controls) covers 72 actor and scene updates, five lighting updates and 17 new crowd and model cases. The saved walks had roughly 48 actors and 96 effect models. The new owner test uses 48 actors with three durations each, including separate clocks and voices. These are operation counts in the windowless v0.18.6 client.

| Work counted | Control | Expected | Observed |
| --- | ---: | ---: | ---: |
| Rig reads during animation dispatch | 1,540 | 385 | 385 |
| Rig reads for clip length and primary clip length | 1,188 / 273 | 297 / 91 | 297 / 91 |
| Owner table reads across 28 crowd updates | 2,692 | 1,540 | 1,540 |
| Native lifetime reads in those record checks | 4,032 | 1,536 | 1,536 |
| Legacy disclosure reads in record and duration checks | 2,688 | 576 | 576 |
| Canonical disclosure reads | 2,688 | 2,688 | 2,688 |
| Effect list snapshots over those 28 updates | 28 | 0 | 0 |
| Snapshots during three updates after replacing three effects | 3 | 1 | 1 |
| Copied part lists across 23 prepared definitions | 46 | 8 | 8 |
| Authored part index builds across six bursts | 2 | 5 | 5 |
| Opacity selection copies / target rechecks across six cases | 40 / 43 | 6 / 9 | 6 / 9 |
| Accepted opacity writes / rejected stale checks | 39 / 2 | 39 / 2 | 39 / 2 |

[Model rigs](../godot-client/systems/model_rigs.gd) read the actor once per playback or length call. Clip replacements and side still resolve live. The two captures each recorded 570 native animation requests, 580 callbacks and 575 time queries across the actor stages. Preparing effects now shares the same immutable authored-name index used for part lookup. The extra index builds cover first use and replacement of names, membership or the actor. Mutable rigs retain their original list reads.

[Effect ownership](../godot-client/systems/native_render/effect_world.gd) combines observation and validation only when the event queue is empty. Queued changes keep a fresh check after routing. The alias remains available when the wire field is absent. [The ordered list](../godot-client/systems/visual_world.gd) retains only IDs until insertion or removal, including same-size replacement. Every step still resolves the live entry. All 4,032 clock increments and voice positions matched across the 28 updates.

The built-in opacity owner can use the current selection directly for one constant write after first touch. Nested callbacks still finish the original write on its own model snapshot. First touch, custom selectors, a custom owner that mutates its input and predecessor leases keep their safeguards.

The combined trial exceeded the recorder's 8,192-row limit. That trace was rejected. Separate crowd captures completed without losses. The two ice orders, 23 focused checks and 25 diagnostics tests passed. No CX changes or live timing runs were made. The user’s game remained open.

### December 31 effect poses and active programs

The [77-stage check](../godot-client/tools/alloy/work_trace/README.md#effect-and-lighting-counts) adds three shield updates and three program runs. The earlier capture at `745f71ac57` had 867 constant opacity publications across 62 samples, each covering 17 models. That observation guided the fixture. The figures below are operation counts from the isolated v0.18.6 client.

| Operation | Instrumented control | Expected | Observed |
| --- | ---: | ---: | ---: |
| Attachment snapshots across all shield and beam stages | 332 | 29 | 29 |
| Of those, eight stationary shields over 32 updates | 256 | 0 | 0 |
| Of those, moving one shield and restoring it | 16 | 2 | 2 |
| CX pose calls / beam reference calls | 29 / 3 | 29 / 3 | 29 / 3 |
| Failed passive attempts on active programs | 96 | 0 | 0 |
| Clock advances / voice positions checked | 384 / 384 | 384 / 384 | 384 / 384 |
| Constant opacity command encodes / decodes | 32 / 32 | 0 / 0 | 0 / 0 |
| Pulse command decodes | 32 | 32 | 32 |
| Accepted constant / pulse / colour writes | 32 / 32 / 32 | 32 / 32 / 32 | 32 / 32 / 32 |

[Effect models](../godot-client/systems/native_render/effect_model.gd) compare the live target, visibility, anchor flags, transform and revision against the last accepted pose before building a snapshot. CX receives the same placements. [The effect list](../godot-client/systems/native_render/effect_world.gd) ends a passive run at an ordinary active program whose clock cannot accept it. The ordered list still visits that program and rechecks the next owner after the callback.

[Constant opacity](../godot-client/systems/visual_runtime.gd) now passes the already exact float directly through the existing ordered publication loop. The model owner still validates the current roster and applies its usual precision rules. A nested write of 0.75 during model selection preserved the outer signed zero on all 17 parts. Pulse state, stop commands and custom managers retain their existing command paths.

The three program runs use an isolated actor and a controlled colour callback. The shield and beam tests use installed models and count actual CX submissions. No CX source changed. No live timing or FPS comparison ran while the user's game was open.

### December 31 actor callback and floor checks

The [71-stage publication check](../godot-client/tools/alloy/work_trace/README.md#actor-playback-wind-and-movement) now measures repeated work in actor poses, callbacks and ground queries. Earlier walking logs put pose inputs at 2.511 ms and actors at 2.058 ms per presented interval. The four first visits in the saved trials below recorded 488,592 tile probes across 488,631 movement support queries. These figures guided the choice of tests. The following counts come from controlled, windowless v0.18.6 runs.

| Test and operation | Control | Expected | Observed |
| --- | ---: | ---: | ---: |
| Two walkers and two stationary actors, 16 ticks, initial recipient lookups | 200 | 100 | 100 |
| Same ticks, callback serial reads | 100 | 4 | 4 |
| Same ticks, event names converted to lowercase | 66 | 2 | 2 |
| Same ticks, reads for a local replacement queue | 32 | 0 | 0 |
| Native requests / arrivals / primary footstep calls | 96 / 100 / 2 | 96 / 100 / 2 | 96 / 100 / 2 |
| 16 name updates on four actors, callback serial reads | 96 | 0 | 0 |
| Player wind, 16 passes over four owners, client-mode calls | 64 | 16 | 16 |
| Same passes, unloaded-marker checks | 64 | 16 | 16 |
| Two actors sharing a floor, 32 probes, tile field reads | 288 | 128 | 128 |
| Ground rays / readiness reads / scope checks | 48 / 160 / 192 | 48 / 160 / 192 | 48 / 160 / 192 |

CX still decides playback and sends each callback. The [rig](../godot-client/systems/model_rigs.gd) checks raw model listeners at every arrival. When none are attached, lowercase start and loop events require no serial or gameplay routing. Connected listeners receive the original order and serials. Weapon completions and footfalls retain their normal checks. The scene advance leaves attribution to the actual recipients. Both primary footstep calls and both matching robe arrivals belonged to 757.

The [world](../godot-client/systems/native_render/live_world.gd) rejects unrelated wind candidates early in player mode. Transferring control still disables the old owner and enables the new one. The [support scene](../godot-client/systems/native_render/native_client_support_scene.gd) reads each terrain field once per probe, including fresh reads at a seam. A separate getter counted 64 then 32 definition reads. The full floor transcript matched byte for byte, including nested requests, invalidations, changed transforms, withdrawal and replacement.

Both instrumented versions passed their own expectations and rejected the other set. The native checks also covered actor withdrawal, callback reentry, add-ins, footsteps, the compiled movement route and offscreen creature rendering. No CX source changed. A user game was open, so these are work reductions with no new frame timing or measured FPS change.

### December 31 snapshot costs and native zones

**Protocol processing showed the largest increase on slow walking frames.** The [analysis tool](../godot-client/tools/alloy/work_trace/README.md#saved-frame-drops-and-native-zones) matched four saved v0.18.6 DensePerf runs to the driver's crowd and map windows. The trial and process pairs in chronological order were `3814f7e975` / 26808, `1e892f26b7` / 15296, `605bf18b1a` / 40944 and `ff8007a28a` / 40728. Each used 3440×1369, four shadowed point lights and continuous sun shadow coverage.

Of 36 complete focused windows, 24 lay entirely inside the walking samples. The 11 saved peaks above 40 ms all fell outside those samples. The driver restores and resizes the window between phases. The logs cannot isolate the cause of those stalls. For example, the 58.832 ms peak at frame 3211 in process 40728 followed the crowd endpoint at 3143 and preceded the map start at 3493.

The 24 windows contained 16,160 presented intervals, including 866 at least 18 ms long. Detailed records cover 204 selected incident peaks. The table compares their means with the averages over all intervals, including slow ones. Protocol exceeded or equaled 2 ms on 89 of 100 crowd peaks and 98 of 104 map peaks. The longest saved peak in these windows was 24.653 ms.

| Stage | All intervals, ms | Saved peaks, ms | Maximum among peaks, ms |
| --- | ---: | ---: | ---: |
| Protocol | 0.277 | 3.630 | 8.320 |
| World request | 2.837 | 3.120 | 6.480 |
| Pose inputs | 2.511 | 2.567 | 4.564 |
| Actors | 2.058 | 2.499 | 5.611 |
| Effect visuals | 1.737 | 2.036 | 2.988 |
| Movement | 1.264 | 1.305 | 2.338 |
| Presentation | 0.980 | 1.010 | 1.429 |

**Sustained costs.** The full eight walks include 22,706 presentations. Across those endpoints, world requests averaged 2.833 ms per presentation. Among the 79 CX CPU zones, Alloy averaged 1.919 ms, Vulkan 1.545 ms, Anim 1.214 ms and Seam 0.713 ms. The zones nest. Graphics averaged 10.826 ms over 22,630 reported intervals. Among 35 GPU labels the largest totals per presentation were deferred point lighting (`def walk`, 3.522 ms), water (1.858 ms), post (1.399 ms) and G-buffer (1.105 ms). GPU timestamps arrive late and can include waits. CPU and GPU times overlap.

**Backend changes and controlled verification.** [Publication counts](../godot-client/tools/alloy/work_trace/README.md#effect-and-lighting-counts) now checks 61 stages. The instrumented control and updated receiver each passed their own expectations and failed the other's. These runs used the installed content in the windowless v0.18.6 host.

| Controlled event | Control | Expected | Observed |
| --- | ---: | ---: | ---: |
| 32 repeated acknowledged headers, 48 lamp rows visited per scan | 1,536 | 0 | 0 |
| Fresh equal list, mutable edit and restoration, rows visited | 144 | 144 | 144 |
| 16 name updates on four installed actors, model hashes | 64 | 0 | 0 |
| Same updates with an unsettled planner, prior keys copied | 64 | 0 | 0 |
| One settled update, prior keys copied | 4 | 4 | 4 |
| Same 16 updates, combat synchronizations / notifications | 64 / 64 | 64 / 64 | 64 / 64 |
| Native clip reads / requests / callbacks | 96 / 96 / 96 | 96 / 96 / 96 | 96 / 96 / 96 |
| Separate perception fixture, dictionary reads per three deliveries | 18 | 12 | 12 |

Across the four full trial sessions, the bridge reported area reuse on all 2,550 deltas and UI reuse on 2,503. This establishes how often the reference path was used. Only the controlled fixture establishes the count of lamp rows saved.

The lamp owner accepts reuse only after scanning the same acknowledged array in a validated wire commit. Mutable input clears that proof. Ordinary switch, table and native light updates remain live. The actor receiver still serializes model inputs. It retains the last exact byte sequence alongside the digest on each desired actor row, 9,252 bytes of payload across these four actors. It avoids hashing only on a byte match. Nested gear changes, lifetime changes and ID reuse all recomputed the key. The two walkers and their robes plus two idle bodies still make six playback requests per update. CX refreshes active runs and delivers animation events even when the gameplay transform is unchanged.

The [new snapshot spans](../godot-client/tools/alloy/work_trace/README.md#snapshot-processing) break down synchronous commits. These counters exercise the receiver and separate header and perception checks. They do not measure the full live UI or establish an FPS gain. The timing observations above predate these edits. No new timing was collected while a user game was open.

### December 31 actor worker scaling

The live client already uses the C++ movement kernel. I tested a private
version that sends path arithmetic to persistent workers. Each worker
gets only numbers and waypoints. The gameplay thread checks the result
against the current inputs before accepting it. A terrain or facing
callback can replace another actor or start a nested update.

The [movement regression](../godot-client/tools/alloy/scaling_motion_check.gd)
checks 15 and 48 moving actors in a 48-actor scene. It covers replacements,
nested movement, signed zeros, corrections, crossing waypoints and finishing
a path. All variants matched the original state and notification trace.
In the callback tests, 57 of 795 calculations had to be redone after an
input changed. The extra work also includes copying, waiting and validation.

| 48 moving actors | Median µs per update |
| --- | ---: |
| Original kernel | 317.6 |
| Serial with refactored calculation | 320.2 |
| 4 workers | 374.3 |
| 8 workers | 403.2 |
| 12 workers | 413.6 |
| 16 workers | 431.1 |

Each row is the median of three headless runs with 64 warmup updates and
12 blocks of 64 measured updates. Each run delivered 39,936 notifications.
This isolates movement without scene or terrain queries. The optional
`--motion-bench` flag also checks the final state of each block.

The fastest worker configuration completed 118,274 live path calculations
in 8,207 batches. All results were accepted. The movement stage averaged
1.293 ms on main and 1.316 ms with four workers. Frame times across the
two map states were 15.075 vs 14.944 ms over 3,983 vs 4,017 focused
intervals. Those sessions were `7579da0946` and `9132ee20ac`. Other stages
varied. The isolated slowdown and lack of a live movement gain ruled out
shipping the worker pool.

These tests used the same live DensePerf fixture, secondary display at
3440×1369, four point shadows and sunlight. CX v0.18.6 and Rust were
unchanged. Live terrain queries, actor callbacks and sound writes still
require ordered access to current owners.

A separate version passed a resolved clip name through a single repeated
playback request. It retained the live CX read, callback and binding
checks. Across six sessions in original, changed, changed, original,
original, changed order, pose inputs averaged 2.537 vs 2.524 ms. The
changed version took longer in all three closed-map comparisons.

| Build | Focused intervals | Frame ms | FPS | ≥18 ms | P95 closed / open, ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original | 12,169 | 14.803 | 67.55 | 4.63% | 17.74 / 17.63 |
| Changed | 12,100 | 14.887 | 67.17 | 5.77% | 17.91 / 17.78 |

Each map state had three ten-second focused windows per session. P95
uses the wider 42-second observation windows. Sessions were `7579da0946`,
`1e892f26b7`, `605bf18b1a`, `7c3b603f3a`, `623afdf418`, `ff8007a28a`.
The first session also served as the movement control. All passed travel,
rejoin and shutdown with zero position error and no lost log records.
Neither experiment showed a repeatable frame-time gain. Main retains
the original playback, movement, CX and Rust binaries.

### December 31 world updates and actor input

`raw-world-end` commits a received world update. On 277 updates per build
matched by object count, movement markers and perception candidates, mean
commit time fell from 2.534 to 2.342 ms. Including the preceding decode,
mean time fell from 3.148 to 2.680 ms. Across 407 original and 406 updated
single-delta observations, 94 and 30 respectively took at least 4 ms including
decode. The separate attribution runs were `96c51b8d32` and `c5dc235dfa`.

The session host now reuses the UI of an identical acknowledged header in
the same area. The reader can parse two complete large JSON lines in
parallel once per read during gameplay, joining before validation and ordered
delivery. The desktop hands superseded rows to the existing two-frame
retirement queue. Repeated base playback can reuse one actor validation
before callbacks. Every native request and gameplay completion remains live.
The client checks JSON lifetimes against exact integer tokens and keeps full
normalization for wide and malformed values.

The table compares `0b3bf174` with these changes on the same private DensePerf
module at 3440×1369 on the secondary monitor. Both used the same v0.18.6
managed and Rust binaries, four active point shadows and sunlight. Each row
covers three sessions with three complete ten-second focused windows per
session. Actor and effect counts are approximate live means. These sessions
omit the extra attribution timers.

| Map | Build | Intervals | Actors / effects | ms/frame | FPS | ≥18 ms | Protocol ms | Pose inputs ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| closed | Original | 6,078 | 47.88 / 95.74 | 14.819 | 67.48 | 374 (6.15%) | 0.308 | 2.595 |
| closed | Updated | 6,062 | 47.55 / 95.89 | 14.858 | 67.30 | 382 (6.30%) | 0.274 | 2.552 |
| open | Original | 6,067 | 47.85 / 96.00 | 14.848 | 67.35 | 393 (6.48%) | 0.302 | 2.598 |
| open | Updated | 6,061 | 47.53 / 95.98 | 14.860 | 67.29 | 348 (5.74%) | 0.273 | 2.513 |

Combined FPS was 67.41 vs 67.30. Protocol processing on the worst saved
frame of each slow burst averaged 4.668 vs 3.908 ms (167 vs 157 logged
peaks). The slow-frame rate fell from 6.32% to 6.02% overall but rose
slightly with the map closed. The targeted savings did not raise sustained
FPS. The wider 42-second observation windows contained no gap of 33 ms or
more. This comparison does not establish whether rarer long hitches remain.

Run order was original, updated, updated, original, original, updated.
The session IDs were `b566713266`, `f7a00b2e09`, `3616dd8ca8`, `8592f14750`,
`6820b7536b` and `1a23b14171`. All passed travel, return, rejoin and shutdown
without lost log records, position errors or texture retries in the sampled windows.

### December 31 effect clock follow-up

The native effect owner retains its ordinary reader and writer method
references for validation. It still checks the current target and mutable
callbacks before advancing each effect. CX retains model motion and rendering.
The existing duration regression now also substitutes a lambda, a bound
method, a second writer of the same class and a replacement audio owner.

The isolated 48-owner check updated three passive effects per owner for
840 steps after 120 warmups. Final phase, clock and sound data were identical.
Median time was 758, 715, 719 and 742 microseconds in original, updated,
updated, original order. The smaller mixed-program test was inconclusive.

Six live sessions compared the world-update build above with and without
this follow-up. EffectVisuals averaged 1.749 vs 1.713 ms across both map
states. Closed-map time per effect was 12.00 vs 11.74 microseconds and
open-map time was 12.02 vs 11.98. The original arm had 12,184 focused
intervals at 67.65 FPS. The updated arm had 12,316 at 68.37 FPS. Other
stages and actor populations varied too. These results support a small
saving in the effect loop. They do not isolate an FPS gain.

Runs were `ef880255d5`, `00d5981b39`, `eeffeb36a3`, `e996b888ce`,
`761bd3e2f5`, `8bf4538f8e` in the same order as the world-update comparison.

A final single pair against `0b3bf174` (`4d541d0c8e` and `8c19d1bf4c`) included all 15 production files.
The original averaged 67.51 FPS and 14.812 ms over 4,053 intervals.
The updated client averaged 67.88 FPS and 14.732 ms over 4,077.
The share of native intervals at or above 18 ms was 6.00% vs 3.56%.
A single pair cannot establish a sustained frame-rate change.

### December 30 sustained FPS after redraw changes

**The crowded walk improved from 59.09 to 67.35 FPS (1.14×).** The fraction at or above 18 ms fell by 64.6% relative to the original. For this workload 2× means 118.18 FPS or 8.46 ms per frame. The update is still 6.39 ms over that budget. The lighter route improved from 70.56 to 93.49 FPS (1.33×). Its longest interval increased from 32.53 to 34.20 ms.

This directly compares the [first sustained Alloy logger](https://github.com/dripbilliam/NWNClientRewrite/commit/93fbf8933fa4cb29fb36fa62a9e138297134719e) with [the updated client](https://github.com/dripbilliam/NWNClientRewrite/commit/be9e1ccb865ad2f9eb87407be83f57cda1ccd3a8). We verified 3,082 original and 3,105 updated files against those commits. Each route ran original, updated, updated, original in isolation at 3440×1369 with the normal processor count, uncapped, on the secondary monitor. Four point shadows and four sun cascades were active throughout. These are fresh runs of private walking routes. We did not replay the player's session.

| Route | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Mean CPU on main thread |
|---|---:|---:|---:|---:|---:|---:|---:|
| Crowd, original | 3,548 | 60.043 | 59.09 | 16.92 | 518 (14.60%) | 27.12 ms | 16.77 ms |
| Crowd, updated | 4,044 | 60.044 | 67.35 | 14.85 | 209 (5.17%) | 23.36 ms | 14.78 ms |
| Light, original | 4,239 | 60.080 | 70.56 | 14.17 | 1,397 (32.96%) | 32.53 ms | 8.32 ms |
| Light, updated | 5,613 | 60.040 | 93.49 | 10.70 | 55 (0.98%) | 34.20 ms | 8.06 ms |

The crowd pairs measured 59.70 versus 67.64 and 58.49 versus 67.06 FPS. The original averaged 47.81 actors, 807.7 animated pieces and 95.91 active effect models. The update averaged 47.94 actors, 809.6 pieces and 95.78 models. The light walks held 21 actors, 352 pieces and zero active effect models. The two updated crowd walks had 4,848 CX presentations and 358 application draws. The two updated light walks had 6,699 presentations and 283 application draws.

Crowd effect processing fell from 2.624 to 1.671 ms, pose inputs from 2.899 to 2.597 ms, motion from 1.574 to 1.267 ms and actor publication and scene advance from 2.168 to 2.074 ms. Protocol work averaged 0.313 ms in the update but took over 2 ms at 47 of 51 saved incident peaks. The single longest interval spent only 0.015 ms in protocol and 6.883 ms on UI and native requests. CX graphics averaged 11.06 ms over the updated crowd walks and overlaps the CPU work.

We checked 24 complete ten-second windows and 17,444 focused intervals against the raw logs and the trial start and end times. No merged updates or lost records were reported. Each session passed travel, disconnect and rejoin. The [installed launcher check](#december-30-application-window-redraws) used a separate stock route. The crowd run suffixes were `0240e6e8b9`, `e697e20135`, `2372e83bb9`, `c26c98834f`. The light suffixes were `11d5cff48b`, `392316615a`, `a4a665855e`, `e85f6f0da2`.

**Perception checks.** The staged and immediate receivers passed 79 assertions, including replacement of the whole live owner table from a removal callback. They also agreed when a numeric key, its decimal string, a leading-zero string and explicit null were present together.

Two isolated experiments tested whether repeated dictionary reads explained the protocol stalls. Each process replayed synthetic inputs for 48 owners with 264,624 observations. A remote batch updated five actors. A controlled batch included the observer and its visibility map. We compared medians of 24 measured batches per build and input type, with 384 updates per batch. Combining owner lookups and retaining decimal IDs saved 0.23 µs per remote update and 1.56 µs per controlled update. Holding the table during the lifetime scan and refreshing it after every removal saved 2.36 and 2.23 µs respectively. Neither experiment changed the production receiver. The measurements cover only the receiver and exclude decoding, drawing and live callbacks.

### December 30 Players and map updates

The desktop now reads the roster once per dirty evaluation. Changes to custom
text tokens leave the view and held actions intact when the unexpanded labels
and player data are unchanged. A new view, party or actor lifetime, changed
roster, raw text override or language change still refreshes the list.
The map resends changed controls and resets its saved inputs on layout
replacement or release. Pin dragging still runs on every update.

`PlayersBounds.Bridge.cs` reads the current CX hit boxes together after
scroll placement. It validates the owner, view and count before a single
`HitFeed.Sync()`. Individual picks still use CX. Build the host and extension
together for the new `pvp_row_boxes` binding.

A 36-player headless fixture ran 2,400 updates per case per build against
`15f0ae05`. Median update cost for an unrelated token fell from 361 to
219 µs and unnecessary publications fell from 2,400 to zero. Character name
changes fell from 357 to 224 µs with all 2,400 publications preserved. Identical
dirty inputs stayed at 218 µs median, with p95 rising from 302 to 385 µs.
These are desktop update costs. Both clients passed the live local Players
test with one peer, including hover, selection, an unsent account Tell,
attitude changes and withdrawal during a held Invite. The 306 row checks
cover synthetic scrolling and stale inputs. Live multirow scrolling and
the paired DensePerf comparison remain open. A user game interrupted timing.

### December 30 actor frame costs

**Keep the current animation path.** A private change reduced the script work to look up clip names, check for replacements and decide when a pole overlay needs an owner check. It left every CX animation query and request in place. It saved 0.024 ms in the crowd pose stage, with no consistent FPS gain. Only the [additional clip-map cases](../godot-client/tools/alloy/pose_base_check.gd) are retained.

**Where time goes.** Private probes in two reference walks (`f1d929497d` and `586fc22bf1`) counted 4,653 presentations, 222,857 actor updates, 221,269 animation requests and 295,741 animation time queries. Per presented frame, actor validity checks averaged 0.332 ms, pose submission 0.187 ms, motion 0.154 ms, colours and wind 0.039 ms, and scene and camera advancement 1.401 ms. The last figure included 1.323 ms in the native call. Inside pose preparation, base playback and movement cues cost 1.688 ms, including 0.656 ms in the playback setter. The request bridge accounted for 0.252 ms. These overlapping figures include timer overhead and are excluded from the comparison below.

The corresponding instrumented candidate walks (`35072a97ce`, `f3dec1d30d`) measured 1.703 ms for base playback and movement cues. A synthetic test had suggested a larger saving. The median for 48 walking actors went from 0.512 to 0.477 ms, using test doubles for native queries and playback. Each process counted 69,168 queries and 69,168 requests. Both versions matched the 132 baseline callback and state records. The additional tests exercise late replacements, side changes, missing names, an explicit stop and non-string names.

**Live comparison without probes.** All 12 sessions used the same uncapped 3440×1369 secondary window, default processor count, four point shadows and four sun cascades. Each passed travel, disconnect and rejoin. The raw logs contained 27,246 focused intervals in 36 complete windows, with no merged updates, texture retries or dropped records.

| Walk | Intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs |
|---|---:|---:|---:|---:|---:|---:|---:|
| Crowd, current | 8,019 | 120.130 | 66.75 | 14.98 | 464 (5.79%) | 24.02 ms | 2.618 ms |
| Crowd, experiment | 7,987 | 120.093 | 66.51 | 15.04 | 433 (5.42%) | 25.42 ms | 2.594 ms |
| Light, current | 5,626 | 60.031 | 93.72 | 10.67 | 55 (0.98%) | 31.78 ms | 1.278 ms |
| Light, experiment | 5,614 | 60.046 | 93.50 | 10.70 | 60 (1.07%) | 31.78 ms | 1.279 ms |

The crowd averaged 47.93 versus 47.96 actors and 95.77 versus 95.91 effect models. The experiment ran first and last in `5bacb15dfc`, `009510e9e3`, `0d0f7a3cdb`, `464bee6f1b`, then in the middle in `8a67bd07c1`, `1452e8de77`, `3bf212e59e`, `79d116bf05`. The last pair replaced `c1d656cadf` (66.39 FPS) and `18674bd38e` (66.96 FPS) because the latter ended at 45 actors, below the 46-actor cutoff. The light runs held 21 actors and zero active effect models. They were `45164e0e36`, `1a426d42c8`, `e4a4b0c753`, `695497f2a7`, with the experiment in the middle.

**GPU lighting.** Across the four updated sessions in the [direct comparison](#december-30-sustained-fps-after-redraw-changes), each of eight visits reported 48 distinct placed lamps, one equipped light (program 302), zero invalid owners and four shadow cubes. Early CX period samples reported a mean of 32.6 light list entries walked per deferred pixel and a maximum of 49. These samples do not cover every frame. Across the longer walks the deferred point-light pass averaged 3.65 and 3.64 ms per presentation in the crowded sessions and 3.33 and 3.10 ms in the light sessions. We found no duplicated active lights. The original CX pass and settings remain unchanged.

### December 30 application window redraws

**The light walk improved from 70.93 to 93.94 FPS.** Frames taking at least 18 ms fell from 33.07% to 0.73%. The effect-heavy crowd moved from 66.78 to 67.47 FPS. The order of the runs affected that smaller difference. The crowd still needs about 6.3 ms less per frame to reach the [original matched 2× target](#december-30-normal-processor-count).

**What changed.** CX presents the game before the engine submits its separate transparent application window. Even an identical follow FOV used to resend the camera projection, and moving CPU picking anchors with no mesh queued rendering transforms. The backend now avoids the identical FOV setter outside interpolation and suppresses renderer notifications only on these empty anchors. Their current global transforms remain available for picking. CX still receives the frame inputs and renders the world, effects, shadows and HUD.

After a successful, aligned native presentation and the HUD callbacks, the engine can reuse an unchanged transparent surface. This uses the engine's own change and force-redraw checks with zero idle delay. It requires a single focused, drawable, uncapped window with VSync off. Resize, loss of focus, retirement, errors and shutdown cancel reuse. A scheduled preview, screenshot, draw listener, loading screen or options page keeps ordinary drawing. The private timing observer only records actual draws. The engine's prior idle policy is respected and normal drawing is restored at the next presenter tick. A refresh at least every 250 ms services deferred releases. No CX, quality, logging threshold, frame cap or saved setting changed.

**Matched walks.** Both versions used the normal launcher processor count, 3440×1369 on the secondary monitor, four point shadow maps, four sun cascades and the same private DensePerf modules. Controls used [189ca461](https://github.com/dripbilliam/NWNClientRewrite/commit/189ca4613e83b613b552e870c0045fc1d6c83a72) with the application draw counter and a post-walk callback check. FPS uses the total focused intervals divided by their elapsed time. CX presents and application window draws cover the longer walks, including partial windows.

| Walk | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | CX presents | Application draws |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Light, prior | 4,258 | 60.034 | 70.93 | 14.10 | 1,408 (33.07%) | 32.41 ms | 5,120 | 5,120 |
| Light, updated | 5,639 | 60.030 | 93.94 | 10.65 | 41 (0.73%) | 33.44 ms | 6,701 | 283 |
| Crowd, prior | 8,019 | 120.079 | 66.78 | 14.97 | 456 (5.69%) | 30.47 ms | 9,604 | 9,604 |
| Crowd, updated | 8,102 | 120.085 | 67.47 | 14.82 | 446 (5.50%) | 24.80 ms | 9,708 | 658 |
| Installed, stock | 2,479 | 30.030 | 82.55 | 12.11 | 24 (0.97%) | 33.18 ms | 2,970 | 176 |

The light route held 21 actors, 352 animated pieces and no active effect models. Both updated walks exceeded 93 FPS. The light route's worst interval was 1.03 ms longer. A pre-draw marker now fires only when an application draw occurs, so marker frequency cannot measure game FPS.

The crowd averaged 47.34 versus 48.20 actors, 800.3 versus 814.5 animated pieces and 95.57 versus 95.87 active effect models. In the first group, with the update first and last, the prior and updated versions measured 67.13 and 66.92 FPS. In the reverse order they measured 66.43 and 68.02 FPS. The combined change was about 1%. Updated main-thread CPU time averaged 14.71 ms. CX graphics time averaged 11.05 ms over the walks. These overlap, and both exceed the 8.50 ms target. The installed launcher used the stock route with 47.32 actors and zero active effect models.

**Checks.** All 13 sessions passed the live presentation, draw callback, travel, disconnect and rejoin checks. The raw logs contained 39 complete ten-second windows with 28,497 focused intervals, no merged updates, texture retries or dropped records. Only generation one windows wholly inside the walk were counted. The callback check runs after timing and uses the same post-draw await as capture without reading or writing images. Earlier diagnostic assertions failed because a previous draw's deferred signal can already be queued, and because even an unchanged client can take two ticks to deliver a signal. Those attempts are excluded. The final check measures next-tick submission independently from callback arrival. Focused tests also covered caps, draw listeners, idle policy restoration, follow movement at constant and changing FOV, hidden and moving CPU hit geometry and rig inputs. Pixel output and physical input-to-display latency were not measured.

Crowd trials in order were `a0ef9f8726`, `21dda27368`, `1048a052d1`, `968e1c3f63`, `00aeebc91b`, `5313d51d37`, `7fdb8d650b`, `6788f8ab5b`. Light trials were `57b1223a71`, `14d093388d`, `6aa05281c8`, `df2a3bfaa0`, with the update in the middle. The installed run was `e4c35d88f7`.

### December 30 normal processor count

**The walking crowd improved from 58.82 to 65.43 FPS (1.11×).** The proportion of frames taking at least 18 ms fell from 15.71% to 6.41%, a relative reduction of 59.2%. Both pairs improved. The 2× target for this reference is 117.63 FPS or 8.50 ms per frame. The gap is still 6.78 ms.

**Launch conditions.** The [earlier comparison](#december-30-baseline-recheck) set `DOTNET_PROCESSOR_COUNT=4` on both builds. The normal launcher does not set that variable. It can affect CX worker counts, including the limit in `Core/StagePool.cs`. We ran this entire comparison without the override, checking that each launching process saw 24 logical processors. That count does not imply 24 rendering threads. No player settings changed. The results below use only the new sessions.

We checked 3,082 files against the [first sustained logger](https://github.com/dripbilliam/NWNClientRewrite/commit/93fbf8933fa4cb29fb36fa62a9e138297134719e) and 3,103 against [the updated client](https://github.com/dripbilliam/NWNClientRewrite/commit/00a96262b46ccad0676cbb8a1fb5c43d9b9f36f3). Both routes ran original, updated, updated, original on the private loopback DensePerf server. Each used the uncapped 3440×1369 secondary display with four active point shadow maps and four sun cascades.

| Route and build | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Main-thread CPU |
|---|---:|---:|---:|---:|---:|---:|---:|
| Crowd, original | 3,532 | 60.051 | 58.82 | 17.00 | 555 (15.71%) | 29.55 ms | 16.89 ms |
| Crowd, updated | 3,930 | 60.063 | 65.43 | 15.28 | 252 (6.41%) | 30.10 ms | 15.16 ms |
| Light, original | 4,238 | 60.078 | 70.54 | 14.18 | 1,397 (32.96%) | 33.38 ms | 8.37 ms |
| Light, updated | 4,249 | 60.031 | 70.78 | 14.13 | 1,405 (33.07%) | 34.94 ms | 8.18 ms |
| Installed launcher, stock | 2,260 | 30.020 | 75.28 | 13.28 | 168 (7.43%) | 32.36 ms | 12.29 ms |

**Crowd.** The first pair measured 58.37 versus 64.63 FPS and the second 59.26 versus 66.23 FPS. The original averaged 47.61 actors, 804.1 animated pieces and 96 active effect models. The update averaged 47.77 actors, 806.9 pieces and 96 models. Mean effect processing went from 2.694 to 1.726 ms, pose inputs from 2.910 to 2.606 ms, actor publication and scene advance from 2.192 to 2.080 ms and motion from 1.539 to 1.299 ms.

Protocol work averaged 0.325 ms on the update and took over 2 ms at 50 of 54 saved incident peaks. The worst interval (`741239f648`, frame 2316) included 14.441 ms after presentation but only 0.015 ms in protocol, no texture retry and no measured GC pause. CX recorded 11.08 ms of graphics time over 4,704 updated presentations spanning the longer walks. CPU and GPU work overlap. Both measured times are above the 8.50 ms target.

**Light and installed checks.** The light route held 21 actors, 352 animated pieces and zero active effect models. The difference in throughput was small, and the [recurring UI wait](#december-30-ui-queue-measurements) persists. The installed client passed on a different route with 47.61 actors and zero active effect models.

All nine sessions passed travel, disconnect and rejoin. We checked 27 complete ten-second windows with 18,209 focused intervals and no lost records or merged updates. Windows reused a process ID, so we matched every raw Alloy log to both its process ID and the interval between engine start and the trial report. Startup, partial windows, menus, travel and loading are excluded. The crowd runs in order were `2769ce2e60`, `b4ddcd6dff`, `741239f648`, `74ea95411c`. Light runs were `c1db0d1b29`, `8101f3cc5a`, `564ce4627d`, `b8df78d977`. The installed run was `4b33ebc787`.

**Separate bridge experiment.** A private native extension measured the cost of passing the seven animation arguments and returning the clip name, with no CX animation or drawing involved. Godot's UTF-8 call returns the full byte count even when the buffer is smaller. Supplying 64 bytes on the first call avoided a second encoding for short names. Both versions passed 30 cases including non-ASCII text and the 131,072-byte limit. In four runs with the original first and last, the median over 48 batches of 32,000 calls per version fell from 0.364 to 0.325 µs per call. Even 200 such calls would save less than 0.008 ms. Neither probe nor change was installed.

### December 30 scenery updates

**The world receiver spends less time on moving actors. The live walks show no clear FPS gain.** When no prepared metadata is active, only a placeable can contribute to the static scenery counts. The [world receiver](../godot-client/systems/native_render/live_world.gd) can give other types their usual zero contribution directly. It also avoids a progress scan when both the flags and reason are empty and avoids building a temporary record for an already stamped zero. It still removes any previous contribution for that ID, updates the streaming schedule and publishes the actual row. CX, movement, callback order and snapshot acknowledgments are unchanged.

The [scenery test](../godot-client/tools/alloy/scenery_delta_check.gd) covers switching a single ID between an actor and a placeable, a malformed static record, clearing the unresolved reason, movement, scheduling, removal, a prepared full snapshot and a nested update during removal. It and the [session motion check](../godot-client/tools/alloy/session_motion_check.gd) passed on both versions. A separate experiment replacing the snapshot callback checks saved just 4 µs per group of eight. The old, untracked session test referenced a retired label and renderer dependencies. After adapting its setup in a private copy it exited with an access violation on the reference. We did not change the session checks or count this test as passing.

**Data-only comparison.** Six runs compared the two versions in both orders. Each began with 48 synthetic actors and ran 21 batches of 360 four-row updates through the actual world receiver with no assets or rendering. We omitted the first batch from the timings. Across 60 timed batches per version, median time per update fell from 90.34 to 72.61 µs. All six runs produced the same digest of desired rows, counts, revisions, scheduling and retirement state. At one update per 13 frames this difference would save about 0.0014 ms per frame, assuming similar costs.

**Crowded walk.** Four private DensePerf walks compared `93ea4625` to the revised world script. The revision ran first and last. We checked 3,102 files per copy and kept the uncapped 3440×1369 secondary display, four point shadow maps, four sun cascades and identical scene settings.

| Walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Protocol per frame |
|---|---:|---:|---:|---:|---:|---:|---:|
| Reference, `d1284d095c` and `b911e2e681` | 3,916 | 60.055 | 65.21 | 15.34 | 279 (7.12%) | 25.22 ms | 0.337 ms |
| Revised, `b28149cff6` and `1bd22fd558` | 3,921 | 60.019 | 65.33 | 15.31 | 269 (6.86%) | 29.39 ms | 0.326 ms |

The two reference walks averaged 47.80 actors and 95.78 active effect models. The revised walks averaged 47.92 actors and 95.79 models. The revision was slower in the first pair (63.92 versus 64.84 FPS) and faster in the second (66.74 versus 65.58 FPS). Protocol work exceeded 2 ms at 51 of 55 saved reference peaks and 53 of 56 revised peaks. The worst revised interval (`1bd22fd558`, frame 1031) included 14.223 ms between ticks, 0.016 ms of protocol work and no measured GC pause.

**Light control and installed launcher.** With 21 actors, 352 animated pieces and no active effect models, the reference (`eea1f7db65`, `346354f650`) gave 70.90 FPS or 14.10 ms per frame. Of 4,258 intervals, 1,413 (33.18%) took at least 18 ms. The revision (`11dcaebeda`, `6ff3e2c705`) gave 70.60 FPS or 14.17 ms, with 1,404 of 4,239 (33.12%) at or above 18 ms. The [periodic UI wait](#december-30-ui-queue-measurements) remains. The installed launcher (`a57a8cfdd1`) averaged 75.15 FPS or 13.31 ms on the stock route with 48.03 actors and no active effect models. Of its 2,257 intervals, 149 (6.60%) reached 18 ms.

We checked 18,591 focused intervals across 27 complete ten-second windows against the raw Alloy records. All nine sessions passed travel, disconnect and rejoin. There were no lost records, texture retries or combined updates in these windows. We excluded startup, menus, travel, loading and partial windows. The [direct comparison against the original logger](#december-30-baseline-recheck) remains the measure of cumulative progress toward 2×.

### December 30 baseline recheck

**Crowded walking improved from 59.26 to 65.18 FPS (1.10×).** The slow-frame rate fell by 56.1% relative to the reference. Doubling this reference would require 118.52 FPS or 8.44 ms per frame. The measured 15.34 ms leaves 6.90 ms to remove.

We compared the [first sustained logger build](https://github.com/dripbilliam/NWNClientRewrite/commit/93fbf8933fa4cb29fb36fa62a9e138297134719e) directly with [the current runtime](https://github.com/dripbilliam/NWNClientRewrite/commit/128037f8114ba869db00ab5a5baa3d15f0d267c3). The original ran first and last. Both pairs improved, from 59.88 to 64.98 FPS and from 58.65 to 65.39 FPS. We checked 3,082 reference and 3,102 updated files against their commits. All four private DensePerf sessions used the same uncapped 3440×1369 secondary screen, four active point shadow maps and four sun cascades.

| Walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Main-thread CPU |
|---|---:|---:|---:|---:|---:|---:|---:|
| Reference, `cb0f5110ea` and `7f9bedee93` | 3,558 | 60.038 | 59.26 | 16.87 | 542 (15.23%) | 29.089 ms | 16.70 ms |
| Updated, `b2e8f1e1bd` and `d785f27bd2` | 3,915 | 60.060 | 65.18 | 15.34 | 262 (6.69%) | 25.985 ms | 15.25 ms |

Across the 12 complete ten-second windows, the reference and update averaged 48.03 and 48.20 actors, 811.3 and 813.9 animated pieces and 95.22 and 95.80 active effect models. All 7,473 intervals were focused. No records were lost and no updates were combined. All four sessions passed travel, disconnect and rejoin. We excluded startup, menus, travel, loading and partial windows.

Effect processing fell from 2.605 to 1.789 ms, pose inputs from 2.908 to 2.618 ms and motion from 1.519 to 1.333 ms. Protocol work averaged 0.335 ms on the updated build and exceeded 2 ms in 50 of 56 saved peaks. Its worst frame (`d785f27bd2`, frame 841) spent 10.968 ms after presentation and 0.016 ms on protocol work. Over the longer walks, CX reported 11.04 ms of graphics time across 4,701 updated presentations. Graphics and CPU work overlap. These results cover the controlled route. The [light-scene waits](#december-30-ui-queue-measurements) and the gap to 2× remain open.

### December 30 effect clock measurements

**The effect clock change reduced the cost of checking a model with no program.** In [the phase owner](../godot-client/systems/visual_phases.gd), a bound model can check the live array of three absent program IDs at once. This only applies to the original phase script. Derived readers keep their calls in order, including any change to a later slot. Other representations keep the original 16-bit conversions. The check never retains a previous frame's program list. The same clock, sound, model timers, retirement checks and CX renderer remain active.

The [retained duration check](../godot-client/tools/alloy/retained_duration_check.gd) now changes the program list between ticks and inside a custom reader. It checks high bits, signed and packed values, active durations and restored bindings. A first draft failed the custom-reader check. The original and revised versions passed it, the 10 retained and 41 partial duration comparisons, and the alpha, lifecycle and sound callback tests.

In four isolated runs per build, each run made 145,920 updates. The serialized clock, effect state and final sound position produced the same digest in all eight runs. Across the 72 timed batches per build and path, the median per lead check fell from 4.24 to 3.96 µs and the follower check from 6.77 to 6.57 µs. These are CPU measurements with rendering disabled.

**Eight live walks.** We compared `eedcb1e5` with the revised scripts in two sets of four sessions. The changed build ran first and last in the first set. We reversed the order in the second. All runs used the uncapped 3440×1369 secondary display, four active point shadow maps, four sun cascades and a private loopback DensePerf server. We verified 3,102 files in each copy, allowing only the phase script and its test to differ.

| Walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|
| Reference | 7,874 | 120.082 | 65.57 | 15.25 | 542 (6.88%) | 25.85 ms | 1.736 ms |
| Revised | 7,946 | 120.078 | 66.17 | 15.11 | 482 (6.07%) | 28.36 ms | 1.704 ms |

The reference averaged 47.96 actors, 95.87 active effect models and 144.31 effect entries. The revision averaged 48.00, 95.78 and 143.83 respectively. The first four walks measured 65.86 versus 65.63 FPS and the second four 65.28 versus 66.71. The effect stage took less time in both sets. Other costs and effect counts also varied, so the pooled difference cannot be attributed entirely to this change. Protocol work exceeded 2 ms at 102 of 109 saved peaks on the revised build but averaged 0.315 ms across all its intervals. The worst interval, frame 1090 of `fb4040d672`, included 11.429 ms after presentation.

The reference sessions were `7b0b821656`, `c45943f16b`, `e7a3c52d8f` and `db13c3b555`. The revised sessions were `bfaa3da532`, `fb4040d672`, `8c3c2ec06b` and `2a94844270`.

**Light control and installed client.** With 21 actors, 352 animated pieces and no active effect models, the reference (`7c48e0bdd3`, `a6b899ce58`) gave 70.66 FPS or 14.15 ms over 4,243 intervals. The revision (`728a9859b8`, `018409ece2`) gave 71.06 FPS or 14.07 ms over 4,270 intervals. Both had 33.14% of intervals at or above 18 ms. The installed launcher (`1f474abaae`) passed entry, travel, disconnect and rejoin. It ran at 77.05 FPS or 12.98 ms over 2,313 intervals, with 76 at or above 18 ms (3.29%). This stock route averaged 48.08 actors and no effect models.

We checked 26,646 focused intervals across 39 complete ten-second windows directly against the Alloy logs. All 13 sessions recorded two visits. There were no lost records, merged updates or texture retries in these windows. Startup, loading, travel, menus and partial windows are excluded. The [earlier baseline comparison](#december-30-cumulative-verification) remains the direct test against the first logger build. The 2× target is still open.

### December 30 UI queue measurements

**The extra UI frame slot delayed the UI.** The faster light-scene result came with an estimated increase of 5.40–5.87 ms in the mean time from the game update marker to the end of the UI viewport on the GPU. The client keeps the original two slots. There is no change to the renderer, driver, graphics settings or player profile.

The game and UI windows have distinct Vulkan devices. CX presents the world and Godot submits the transparent UI. In the pinned UI runtime, `frame_queue_size` sets the frame slots. `swapchain_image_count` requests a minimum number of presentation images. Device limits can change the image count. We varied one setting at a time in private copies on the 3440×1369 secondary screen. Each light walk held 21 actors, 352 animated pieces, zero active effect models, four point shadow maps and four sun cascades.

The [reference walks](#december-30-cumulative-verification) on the updated client averaged 70.92 FPS with 33.15% of intervals taking at least 18 ms. A request for four images instead of three (`5b003e6b33`) gave 70.69 FPS and 469 slow intervals out of 1,414, or 33.17%. Three frame slots with the default image request (`3be57919ef`) gave 75.04 FPS and 554 slow intervals out of 2,252, or 24.60%. These single trials prompted the separate timing check below.

**Time to finish the UI viewport.** Private probes paired the first tick marker, worker queue, UI draw and GPU timestamps by frame and presentation count. The two-slot and three-slot runs read back each measured viewport one and two draws later respectively. The tick marker comes from enqueueing the callback behind the previous UI draw. The viewport CPU start and end markers uniquely matched the original worker draw. Across 78 saved incidents, timing from the update's end to pre-draw agreed with Alloy's log within 0.008 ms.

| UI slots and requested images | Focused intervals | Worker waits over 5 ms | Mean pre-draw to GPU end | Mean tick to GPU end | 95th percentile tick to GPU end |
|---|---:|---:|---:|---:|---:|
| 2 slots, 3 images, `735ba32622` | 2,149 | 711 | 19.46–19.70 ms | 33.19–33.43 ms | 42.25–42.49 ms |
| 3 slots, 3 images, `d745fdef64` | 1,503 | 363 | 25.74–25.97 ms | 38.83–39.06 ms | 53.65–53.88 ms |
| 2 slots, 2 images, `e236344038` | 2,139 | 709 | 19.54–19.78 ms | 33.34–33.58 ms | 42.51–42.75 ms |

For each sample, we bounded the offset between CPU and GPU clocks over 64 adjacent draws. The viewport GPU start follows its CPU recording start, and GPU completion precedes the worker reading its timestamp. Assuming a stable offset across those 64 draws, all bounds intersected and the widest interval was under 0.252 ms. This measures UI work through the viewport end marker. It does not measure full input-to-display latency or the world window's display time.

With two slots, 696 of 710 long waits with three more frames to observe recurred three frames later. With three slots, 346 of 362 recurred four frames later. Asking for just two presentation images left 709 of 2,139 intervals at or above 18 ms (33.15%). The viewport work itself averaged under 0.010 ms GPU time in all three runs. The different recurrence and readback delay tie the waits to frame buffering without identifying an individual blocking Vulkan call.

**GPU clocks.** Two more private trials matched 116 device samples per route to three full ten-second windows each. The light route (`3730f559d9`, 2,135 focused intervals) measured 8.04 ms of main-thread CPU time in 14.06 ms per frame. The walking crowd (`e18f5ad914`, 1,988 focused intervals, 47.85 actors, 96 effect models) measured 15.04 ms in 15.10 ms. The GPU stayed in P0 at 2,842–2,850 MHz with mean utilization of 79.9% and 76.5% respectively. These device-wide readings at roughly 0.26-second intervals cannot resolve individual stalls. All diagnostic runs are excluded from the cumulative FPS comparison.

### December 30 cumulative verification

**Crowded gameplay averaged 58.42 FPS on the reference and 65.31 FPS on the update.** That is a 1.118× speedup. The share of intervals taking at least 18 ms fell by 11.59 percentage points, or 62.4% relative to the reference. Twice the reference speed would be 116.83 FPS, or 8.56 ms per frame. The measured 15.31 ms leaves 6.75 ms to remove. This confirms an improvement on the controlled route. It does not establish a twofold gain or predict the exact FPS in a live multiplayer session.

We compared [the first sustained logger on the spell catalog baseline](https://github.com/dripbilliam/NWNClientRewrite/commit/93fbf8933fa4cb29fb36fa62a9e138297134719e) with [the latest movement and bridge changes](https://github.com/dripbilliam/NWNClientRewrite/commit/3c40cd45241af1646be2a12148ed02cffd9cdc56). Each private copy matched its commit across 3,082 reference or 3,102 updated source, project and launch files. All runs used native CX v0.18.6 with its Rust library, the same uncapped 3440×1369 secondary-monitor setup, four active point shadow maps and four sun cascades. The extra diagnostic timers used below were absent. Each trial ran in its own live DensePerf session on loopback. No player recording or replay was used.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `0d596d1521` and `0b24bcb753` | 3,509 | 60.068 | 58.42 | 17.12 | 652 (18.58%) | 32.17 ms | 2.930 ms | 1.576 ms | 2.705 ms |
| Changed, `b641968ddc` and `029e31199c` | 3,921 | 60.040 | 65.31 | 15.31 | 274 (6.99%) | 29.30 ms | 2.615 ms | 1.282 ms | 1.716 ms |

The updated build ran first and last. Throughput improved in both pairs, from 58.68 to 65.24 FPS and from 58.15 to 65.37 FPS. We repeated the second pair because the updated walk ended at 45 actors, below the minimum of 46. The excluded pair measured 58.51 FPS (`d3134852cc`) and 66.90 FPS (`764466a2ac`). The accepted trials averaged 48.25 and 47.69 actors, 815.3 and 805.8 animated pieces, and 96.00 and 95.83 active effect models. Piece counts and model counts are separate from the number of actors or active spells.

**Where the remaining time goes.** Main-thread CPU time fell from 16.97 to 15.16 ms. The largest measured reduction was in effect visuals, at 0.99 ms per frame. CX recorded 11.04 ms of elapsed graphics time across the 4,696 updated presentations in the longer walks, including partial coverage windows. The deferred point-light dispatch, water and post-processing accounted for 3.64, 1.91 and 1.46 ms respectively. CPU and GPU times overlap.

Protocol work averaged 0.320 ms across the updated crowd intervals. It exceeded 2 ms in 54 of the 57 saved incident peaks. The worst interval, 29.30 ms at frame 2978 in `b641968ddc`, included 14.398 ms after presentation and 0.014 ms of protocol work. The incident logger saves selected peaks. The slow-frame counts in the tables come from the complete coverage windows.

**Light control.** Each session held 21 actors, 352 animated pieces and zero active effect models. The reference ran first and last. CPU time fell by 0.40 ms but the share of slow intervals rose by 0.26 percentage points. The light-scene pacing issue remains open.

| Light control | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Main-thread CPU |
|---|---:|---:|---:|---:|---:|---:|---:|
| Reference, `769772a73a` and `d2ef29b1a8` | 4,229 | 60.048 | 70.43 | 14.20 | 1,391 (32.89%) | 36.11 ms | 8.48 ms |
| Changed, `c53cd3bda6` and `9cef915aa0` | 4,259 | 60.053 | 70.92 | 14.10 | 1,412 (33.15%) | 33.70 ms | 8.08 ms |

All 58 recorded light-scene peaks on the updated build spent over 4 ms combined after presentation and between updates. Of those peaks, 56 took at least 25 ms and followed intervals under 9 ms. The updated averages across full coverage were 2.33 ms after presentation and 3.75 ms between updates.

**Installed client.** The workspace launcher passed entry, area travel, disconnect and rejoin with a private profile and the verified v0.18.6 installation (`2a7c1468e6`). This stock route averaged 48.3 actors, 816.3 animated pieces and no active effect models. It ran at 75.26 FPS or 13.29 ms per frame over 2,259 focused intervals in 30.015 seconds. Of these, 154 took at least 18 ms (6.82%). The worst was 38.075 ms at frame 1395, including 23.643 ms between updates. Before the latest movement change the same launcher route (`10602fd573`) measured 75.88 FPS and 5.62% slow. These two single runs were about 40 minutes apart. They warrant continued pacing checks.

We independently recalculated the tables and latest launcher result from 27 complete ten-second windows in nine sessions. All 18,177 intervals were focused. No coverage records were lost and no intervals combined multiple updates. We excluded startup, unfocused frames, menus, loading, travel and incomplete windows from throughput. The session records verified both visits and the render settings. These checks do not establish visual parity in every scene.

**Stock route follow-up.** To check the two single launcher results above, we alternated the stock DensePerf route before and after the movement change. Both versions used the same module bytes. The previous version (`e3ec3fa6`, 3,101 source, project and launch files checked) ran first and last. The current version used the installed launcher. We verified a further 12 complete windows and 9,091 focused intervals from the logs. These are separate from the nine sessions above.

| Stock route, no active effect models | Focused intervals | Mean actors | FPS | ms/frame | ≥18 ms | Worst | Motion |
|---|---:|---:|---:|---:|---:|---:|---:|
| Before, `444b8b1499` and `0f39580158` | 4,520 | 47.45 | 75.29 | 13.28 | 315 (6.97%) | 32.86 ms | 1.355 ms |
| Installed, `a8e72af857` and `0fa8dad8cc` | 4,571 | 47.80 | 76.15 | 13.13 | 275 (6.02%) | 33.20 ms | 1.283 ms |

The earlier increase in slow intervals did not recur across the two pairs together. One pair improved and one worsened. Main-thread CPU time averaged 12.13 and 12.14 ms. Neither build reported a texture retry. This comparison does not establish a consistent pacing improvement.

**Travel timeout.** An additional installed run (`dd724d622c`) timed out waiting for the second area after sending the exit command. It exited with a test failure and completed teardown. We excluded the whole run. The native report showed one area, zero rejected movement receipts, no stale movement records and no failed object admissions. Both installed retries sent the same trigger, destination and command sequence, reached the second area and completed disconnect and rejoin. The cause of the timeout is unresolved.

### December 30 movement checks

On the outdoor route, the [movement controller](../godot-client/systems/native_data/native_client_support.gd) now constructs the second vertical ray only when the first misses. The endpoints keep the original precision. The [scene adapter](../godot-client/systems/native_render/native_client_support_scene.gd) continues to call the scope and readiness providers on each boundary. When the provider returns the same read-only three-field success record, the adapter reuses the validated revision. A replacement, a mutable record or a malformed response goes through validation. The expected revision and the world lifetime are always checked.

The [new test](../godot-client/tools/alloy/support_receipt_check.gd) passed 20 checks including a revision change in place, a previous receipt returning after a replacement, a floating-point revision and a change of provider between the two windows. Before and after the change, the floor test produced the same callback and projection digest. The 629 motion checks, 38 controller checks, 27 scene checks, 28 part checks and 1,104 vertical comparisons passed on both versions. On synthetic geometry the medians for 15 floor queries fell from 357.56 and 354.47 µs to 329.06 and 331.77 µs in opposite test orders.

**Live movement.** We sampled every 17th update in four private trials, using Alloy presentation numbers to select the first visit's complete focused windows. We discarded the preliminary probe `758c78af8b` because its engine counter included loading. The reference `e3ec3fa6` ran first and last (`c55bd15f6c`, `c9c4500915`). The change ran in the middle (`7bfe6cc92a`, `ed9786fe23`). The 7,882 focused intervals yielded 463 samples, 7,182 rays and 28,718 scene readiness checks. The last reference walk had fewer actors on average. We grouped samples by object count, support requests, rays, readiness and owner checks, positions sent and callback-free visibility results. Weighting by the smaller count in each of 38 shared groups gave 127 samples per build and 15.71 floor queries per sample.

| Mean elapsed time per matched sample | Reference | Changed |
|---|---:|---:|
| Whole movement step | 1.474 ms | 1.453 ms |
| Floor queries within movement | 0.720 ms | 0.692 ms |
| Scene readiness within floor queries | 0.267 ms | 0.246 ms |
| Physical traces within floor queries | 0.191 ms | 0.189 ms |
| Position publication within movement | 0.395 ms | 0.398 ms |

The individual pairs saved 0.024 and 0.033 ms on floor queries. The timing calls add overhead and the categories overlap. These diagnostic runs are excluded from the sustained FPS results. There are no extra timing calls in the shipped path.

### December 30 bridge timing

**Reusing the local bridge's encoded rows, December 30.** The native sender already serialized every object to compare it with the acknowledged state. When a row changed, the framer used to serialize it again to find its size, then once more to send the chunk. [The native host](../godot-client/tools/native-session-host.cjs) now opts into the same owned-row path used by full snapshots. The header, row order, frame bounds and acknowledgement rules are unchanged.

[The planner](../godot-client/tools/raw-world-deltas.cjs) retains a slot only for an emitted row. A movement receipt can add a revision to the outgoing row. In that case [the framer](../godot-client/tools/raw-world-frames.cjs) encodes that row once, and the acknowledgement keeps the original unannotated bytes. Callers without the new opt-in retain mutable deltas. All 26 framing, delta and movement tests passed, including the [three new checks](../godot-client/tools/alloy/delta_framing_check.mjs) for byte identity, motion-only and mixed rows, and editing a planned delta.

Private runs `c04874d73a`, `72687fa78d`, `8d8d369525` and `5128d4711e` alternated reference, changed, changed, reference. Host and receiver measurements matched by generation and serial for 586 updates in 7,870 focused intervals. The receiver timer agreed with all 104 saved peaks with protocol time of at least 0.6 ms within 9 µs. The timing probes stored counts and elapsed times. They are absent from the release and excluded from the FPS comparison.

We kept the 572 updates with a complete begin, object list and end in one interval. We grouped them by emitted, motion-annotated and scanned row counts, sparse versus census planning and 4 KiB payload bands. The smaller count in each of the 32 shared groups gave equal weight to each build, 235 updates per build. Mean payloads were 24,012 and 24,007 bytes.

| Per comparable update | Reference | Changed |
|---|---:|---:|
| Sender framing | 0.301 ms | 0.133 ms |
| Sender from planning to socket enqueue, including framing | 1.055 ms | 0.888 ms |
| Client decoding | 0.633 ms | 0.653 ms |
| Client protocol stage, including decoding | 3.324 ms | 3.442 ms |

The framing time fell by 55.8%. The two pairs separately saved 0.181 and 0.158 ms. The sender runs in a separate process, so those savings cannot be subtracted from client frame time. The client protocol stage was 0.117 ms slower on the matched sample.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `a41685953c` and `541232bd9e` | 3,916 | 60.043 | 65.22 | 15.33 | 275 (7.02%) | 28.22 ms | 2.624 ms | 1.375 ms | 1.728 ms |
| Changed, `d316e1b7de` and `f3c096dcea` | 3,928 | 60.044 | 65.42 | 15.29 | 255 (6.49%) | 25.94 ms | 2.618 ms | 1.344 ms | 1.670 ms |

The comparison without extra timers used the uncapped 3440×1369 outdoor DensePerf route on the secondary display with four active point shadow maps and four sun cascades. We compared the sender with `08f2715b`. The changed build ran first and last. We repeated the second pair because the reference in `ad53e0ebc6` finished with 45 actors, below the minimum of 46. The excluded pair ran at 65.97 FPS for the reference and 66.34 FPS for the change (`11642ce9e1`).

All 7,844 intervals in the table were focused. There were no lost records or combined updates. The two builds averaged 48.31 and 48.03 actors and 95.63 and 95.81 active effect models. Mean protocol time across these intervals was 0.328 and 0.326 ms. The two reference walks ran at 64.877 and 65.562 FPS. The changed walks ran at 64.705 and 66.132 FPS. Travel, disconnect and rejoin passed. The repeatable saving was in the sender. These runs do not establish a client throughput gain.

### December 30 follow-up measurements

**Walking crowd.** A fresh comparison of the first sustained logger build (`93fbf893`, based on `50314926`) with `3b8aa7e6` measured 59.59 and 65.39 FPS, a 9.7% improvement. The share of intervals at or above 18 ms fell by 50.4% relative to the reference. Doubling the reference would take 119.18 FPS. The updated mean is 6.90 ms above that frame budget. This repeat is separate from the morning result.

The updated build ran first and last. The four trials used the same uncapped 3440×1369 DensePerf route on the secondary display with four active point shadow maps and four sun cascades. We checked 2,311 reference files and 2,330 updated files against their commits. Every session passed travel, disconnect and rejoin. We kept the complete ten-second coverage windows from the first walk. They contained 7,505 focused intervals, with no lost records or combined updates. The updated build reported no texture retries. The two builds averaged 47.28 and 47.80 actors, 799.1 and 807.6 animated pieces and 96.00 and 95.79 active effect models.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `dad7b97a04` and `b5f812bcf8` | 3,579 | 60.061 | 59.59 | 16.78 | 476 (13.30%) | 26.73 ms | 2.879 ms | 1.552 ms | 2.565 ms |
| Changed, `f709a43848` and `acb6ef8cec` | 3,926 | 60.037 | 65.39 | 15.29 | 259 (6.60%) | 24.72 ms | 2.612 ms | 1.310 ms | 1.729 ms |

Main-thread CPU time averaged 16.72 and 15.14 ms per frame. Protocol work averaged 0.329 ms across all updated intervals and exceeded 2 ms in 51 of the 53 saved incident peaks. During the longer walks that include the partial windows, CX recorded 11.03 ms of elapsed graphics time per frame across 4,722 presentations. This overlaps CPU work. The `def walk`, water and post-processing labels averaged 3.63, 1.90 and 1.46 ms respectively.

**Light control.** The comparison here starts at the morning build `03a6dad1`. This isolates the latest look, gait and visibility changes. All four sessions kept 21 actors, 352 animated pieces and zero active effect models. The first and last sessions used the morning build. The updated sessions used `3b8aa7e6`. The small difference in throughput is within the spread of the reference trials. The slow-frame rate is still about one in three.

| Light control | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Between updates | After present |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Morning, `bc1661127f` and `b4d0a52468` | 4,276 | 60.070 | 71.18 | 14.05 | 1,415 (33.09%) | 33.91 ms | 3.705 ms | 2.270 ms |
| Updated, `69371dae36` and `300f564953` | 4,290 | 60.043 | 71.45 | 14.00 | 1,416 (33.01%) | 34.64 ms | 3.707 ms | 2.303 ms |

**Installed client.** The workspace launcher with the verified v0.18.6 release, native Rust library and updated scripts passed entry, travel, disconnect and rejoin (`65a5714885`). This route averaged 46.9 actors, 791.9 animated pieces and no active effect models. It ran at 75.87 FPS (13.18 ms per frame) across 2,278 focused intervals in 30.026 seconds, with 131 intervals of at least 18 ms (5.75%) and a worst interval of 29.93 ms. It is a different load from either comparison.

**Where the light scene waits.** Private trial `2a48848bb0` placed worker callbacks around the normal UI draw and after the following game update. Each callback captured its time on the render thread. The probe used presentation counts, process frames, generation and thread IDs to pair all 2,142 focused intervals with the prior draw. The measured gap between updates matched all 29 saved incident peaks within 0.001 ms. The first attempt (`9be9a2a4da`) lacked the extra timestamps because the visit was already recorded. Both trials are excluded from the performance tables.

A marker queued after the update took over 5 ms to reach the UI render thread 705 times. For these 705 waits the mean delay was 10.871 ms, including 10.866 ms inside the preceding draw. Of 704 delays with at least three more intervals to observe, 683 recurred three frames later (97.0%). None recurred one or two frames later. The three ten-second windows had 234, 237 and 234 long waits. Each count matched the number of intervals at or above 18 ms. The normal log retains selected peaks, so equal counts alone cannot identify every slow frame.

At the 29 peaks the preceding post-present work averaged 7.107 ms and the gap between updates averaged 11.669 ms. These are separate delays. The markers establish when the earlier UI draw finishes, without identifying the blocking call inside it. The measurements preserve the existing draw order, UI and input processing, caps and quality.

**Crowd timing diagnostic.** The same markers on the effect-heavy route (`7d5531516c`) covered 1,970 focused intervals. There was only one worker delay over 5 ms. In that interval, frame 1580, the previous UI draw covered 13.055 ms of a 13.060 ms delay. The ordinary Alloy log recorded 27.450 ms between presentations, 13.102 ms between updates and 0.015 ms of protocol work. The other two windows had no such waits. Protocol work exceeded 2 ms in 27 of the 30 saved peaks. This diagnostic is excluded from the comparison. Its 128 slow intervals show why the light-scene cadence alone cannot explain the crowded slowdown.

**What CX times.** The `def walk` GPU label measures a full-viewport deferred point-light dispatch. The Rust code in `rust/cx_alloy/src/deferred/mod.rs` uses the frame width and height. At 3440×1369 the 16×16 shader runs 215×86 workgroups. The control reduces the actor count and keeps the same lighting and area. CX reported 3.627 ms for this label on the lighter diagnostic and 3.650 ms on the crowded one. The timestamps in `rust/cx_vk/src/device/timing.rs` span the top to the bottom of the graphics pipeline and can include waits. We found one dispatch and no duplicate list from NWNAnalog. We kept lighting and presentation unchanged.

**Changes ruled out.** Two private tests compared a typed phase lookup and a move of passive-clock validation to the visual owner. The original and both variants passed the 10 retained-duration and 41 partial-duration checks. All six timed runs agreed on final clock, effect state and sound position after 130,560 updates each. The original follower medians were 6.72 and 6.81 µs. The phase lookup took 6.74 and 6.71 µs, and moving validation took 6.86 and 6.91 µs. Neither experiment showed a consistent saving on followers. Neither was shipped.

### December 30 morning results

**The walking crowd went from 59.18 to 65.19 FPS, a 10.2% gain.** The share of intervals at or above 18 ms fell from 14.69% to 7.25%, a 50.7% relative reduction. Doubling the measured reference would require 118.36 FPS, or 8.45 ms per frame. The updated mean is still 6.89 ms above the time budget for 2×.

The reference was `93fbf893`, the first sustained logger build on top of `50314926` with the spell catalog fix. The updated client was `03a6dad1`. We checked 2,311 reference and 2,327 updated source and project files against their commits in each fixture. All 12 private DensePerf sessions used native Alloy v0.18.6 with CX Rust, the secondary screen, 3440×1369 at native scale, uncapped, with four active point shadow maps and four sun cascades. Each session passed travel, disconnect and rejoin.

We used complete ten-second coverage windows inside the first walking sample. All 22,918 recorded intervals were focused. No coverage records were lost, no interval combined multiple updates and no updated window reported a texture retry. Warmup, menus, loading, travel, diagnostic builds and the separate indoor stress fixtures are excluded. We calculated FPS from total presented intervals and elapsed seconds, including stalls.

| Scene and build | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst frame | Main-thread CPU |
|---|---:|---:|---:|---:|---:|---:|---:|
| Crowd, reference | 7,109 | 120.129 | 59.18 | 16.90 | 1,044 (14.69%) | 28.65 ms | 16.78 ms |
| Crowd, updated | 7,176 | 110.083 | 65.19 | 15.34 | 520 (7.25%) | 35.70 ms | 15.17 ms |
| Light, reference | 4,309 | 60.103 | 71.69 | 13.95 | 1,421 (32.98%) | 34.33 ms | 8.34 ms |
| Light, updated | 4,324 | 60.040 | 72.02 | 13.89 | 1,428 (33.02%) | 32.04 ms | 8.04 ms |

The moving crowd averaged 47.88 and 47.83 actors with 96.00 and 95.52 active effect models. The corresponding animated piece counts were 809.2 and 807.2. A single effect can own several models. The lighter control kept 21 actors, 352 animated pieces and zero active effect models.

Each build ran four times in the crowd. The second set reversed the test order. Reference sessions ranged from 58.39 to 59.91 FPS and updated sessions from 64.16 to 66.42 FPS. Only two complete ten-second windows fit inside run `201e2312c8`. The other seven runs had three. Using the first two windows from every run gave 59.04 and 64.97 FPS, a 10.0% gain.

**Where the time went.** In the crowd, effect visuals went from 2.636 to 1.709 ms, pose inputs from 2.886 to 2.644 ms and motion from 1.554 to 1.351 ms. Actor publication and scene advance still took 2.062 ms. The protocol stage averaged 0.335 ms across all updated intervals. It exceeded 2 ms in 98 of 101 saved incident peaks. Peaks are selected and do not measure the rate across all frames.

Across the complete walking samples on the updated build (9,430 presentations), CX reported 10.91 ms of elapsed graphics time per frame. This timing can include queue delays. The CPU world request averaged 2.912 ms, with 0.037 ms outside the measured CX zones. CPU and GPU times overlap. The largest reported GPU passes were `def walk` (3.58 ms), water (1.89 ms) and post-processing (1.42 ms). The measured GPU interval alone exceeds the 8.45 ms target. The CPU and graphics costs both need further work. These private runs cannot establish the speed of a specific player session.

**Remaining stalls.** The worst updated crowd interval was 35.70 ms, longer than the 28.65 ms reference maximum. In `8640c36fa8` at frame 2414, 15.14 ms passed between updates and 5.46 ms went to protocol work. One update occurred, with no texture retry. The clocks do not explain what delayed the next update.

Light-scene pacing remains unresolved. The new control averaged 3.61 ms between updates and 2.23 ms after presentation. Main-thread CPU time fell by 0.30 ms per frame and the slow-frame rate barely changed. All 117 saved control peaks across both builds included more than 4 ms combined after presentation and between updates. The earlier UI worker probes below found outstanding GPU work during long waits. They do not establish the cause of an individual wait in these trials.

**How much time goes to driver pacing?** During the complete walks on the updated build, CX spent an average of 0.027 ms per presentation in its low-latency wait in the crowd (9,430 presentations), 2.173 ms in the light control (5,203) and 0.272 ms in the separate launcher checks (5,565). The wait is too small to explain the sustained crowded slowdown. The light control spent 2.186 ms per presentation in the full frame-end callback sequence, including that wait. This leaves a separate gap between updates to investigate.

These figures use the change in `sleep_ms` divided by the change in `gpu_frames` across each walk, pooled by presentation count. They cover a longer interval than the complete ten-second windows in the table. CX's `ScreenOwner.OnLowLatencySleep` wraps the Vulkan call in `Pace`. Rust's `latency::sleep_with` records the wait inside it. [LiveTiming](LiveTiming.cs) reads that counter after the post-present callbacks in [LiveClient](LiveClient.cs). The enclosing `Pace` measurements averaged 0.028, 2.175 and 0.274 ms respectively. Adding `Pace` to the wait would count the same time twice. No latency or display settings changed.

**Input checks.** The [perception test](../godot-client/tools/alloy/perception_witness_check.gd) now covers integer, floating-point and JSON lifetime values on both sides of 2⁵³. The original and updated receivers each passed all 71 assertions, including retirement of an actor whose disclosure lifetime changes by one.

**Installed launcher.** Two additional runs (`ece9328052` and `0340212376`) used the workspace launcher, private profiles and the standard four-shadow DensePerf server at 3440×1369. Both passed area travel and rejoin. They averaged 47.75 actors with no active effect models, 77.21 FPS and 12.95 ms per frame across 4,635 focused intervals. The slow rate was 206 of 4,635 (4.44%), up from 135 of 4,558 (2.96%) in the two earlier launcher checks (`5f215af9cc` and `6d5cecd868`, 75.92 FPS). The runs were hours apart. This is a pacing concern that needs an interleaved check. In 38 of 47 updated incident peaks the combined time after presentation and between updates exceeded 4 ms. These launcher checks are separate from the matched trials.

<details>
<summary>Individual trials in run order</summary>

Each ID is the suffix of a private Alloy report. Frame numbers are inclusive in the first visit. Counts use the original 18 ms threshold. The actor and model columns are averages.

| Scene | Build | ID | Frames | Intervals | Seconds | FPS | ≥18 ms | Actors | Effect models | Worst ms |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Crowd | Updated | `8640c36fa8` | 1334–3259 | 1,926 | 30.017 | 64.16 | 161 | 47.91 | 96.00 | 35.70 |
| Crowd | Reference | `480f3f6504` | 506–2286 | 1,781 | 30.033 | 59.30 | 254 | 48.13 | 96.00 | 26.75 |
| Crowd | Reference | `b8bab31358` | 515–2313 | 1,799 | 30.028 | 59.91 | 249 | 47.93 | 96.00 | 24.96 |
| Crowd | Updated | `690981a151` | 543–2537 | 1,995 | 30.037 | 66.42 | 112 | 47.90 | 96.00 | 23.21 |
| Light | Reference | `64ee134507` | 747–2898 | 2,152 | 30.042 | 71.63 | 710 | 21.00 | 0.00 | 32.97 |
| Light | Updated | `2839a4ea1c` | 2381–4536 | 2,156 | 30.016 | 71.83 | 711 | 21.00 | 0.00 | 32.04 |
| Light | Updated | `7862482e1d` | 764–2931 | 2,168 | 30.023 | 72.21 | 717 | 21.00 | 0.00 | 31.92 |
| Light | Reference | `f69c52a0f2` | 751–2907 | 2,157 | 30.061 | 71.75 | 711 | 21.00 | 0.00 | 34.33 |
| Crowd | Reference | `7b250a42cc` | 495–2248 | 1,754 | 30.038 | 58.39 | 313 | 47.88 | 96.00 | 28.65 |
| Crowd | Updated | `201e2312c8` | 1299–2588 | 1,290 | 20.013 | 64.46 | 108 | 48.07 | 95.17 | 24.97 |
| Crowd | Updated | `d06ba1ed01` | 546–2510 | 1,965 | 30.017 | 65.46 | 139 | 47.52 | 94.80 | 23.63 |
| Crowd | Reference | `6627358e15` | 465–2239 | 1,775 | 30.031 | 59.11 | 228 | 47.60 | 96.00 | 26.45 |

</details>

### Full-width actor and effect trials, 30 December

The private 5135 trial used the original DensePerf module (`fec1d0e6`) with the first area's 48 walkers. In an isolated copy, changing only the 32 nearest walkers' spawn scripts to the Settings Hub's existing `live_fx_walk` (`181402e1`) produced `fd0f9c79`. Each of those walkers requests effects 277, 224, 550 and 267 once. This yields about 96 effect models. All 48 braziers, walking heartbeats and the second area stay intact. Results use whole focused intervals in the first visit's maximized window at 3440×1369, native scale, four point maps and four sun cascades. Walking, interaction, travel and rejoin ran separately in the same sessions. The private desktop's one-frame zero GPU readings gave no usable GPU comparison.

| Workload and run suffixes | Intervals | Seconds | FPS | ms/frame | ≥18 ms | Pose inputs |
|---|---:|---:|---:|---:|---:|---:|
| Original crowd, 5f215af9cc and 6d5cecd868 | 4,558 | 60.034 | 75.92 | 13.17 | 135 | 2.855 ms |
| Heavy baseline, 138f21f74b and 600fe00369 | 3,553 | 60.068 | 59.15 | 16.91 | 557 | 2.888 ms |
| Heavy with clock reads by value, 0be0287130 and ea249b523b | 2,928 | 50.049 | 58.50 | 17.09 | 519 | 2.832 ms |
| Heavy, same build between trials, 3d8aa2725a | 1,779 | 30.016 | 59.27 | 16.87 | 234 | 2.841 ms |
| Heavy with retained effect bindings, 61402ea933 and b388ad6b86 | 3,201 | 50.052 | 63.95 | 15.64 | 278 | 2.754 ms |
| Heavy, same build between movement trials, 848db77355 | 1,872 | 30.015 | 62.37 | 16.03 | 197 | 2.809 ms |
| Heavy with movement changes, a0b4638a33 and 7a43854f70 | 3,726 | 60.053 | 62.05 | 16.12 | 414 | 2.840 ms |
| Heavy, timing breakdown, 2d02598d06 | 1,866 | 30.026 | 62.15 | 16.09 | 204 | 2.834 ms |
| Original crowd, timing breakdown, c637489283 | 2,274 | 30.018 | 75.75 | 13.20 | 78 | 2.785 ms |
| 20 walkers, timing breakdown, d00b7050e0 | 2,127 | 30.037 | 70.81 | 14.12 | 699 | 1.330 ms |
| Heavy, control between playback trials, db8e975472 | 1,864 | 30.014 | 62.10 | 16.10 | 289 | 2.866 ms |
| Heavy, single recipient and actor checks, 1c32cc8d90 and 02702b1953 | 3,798 | 60.037 | 63.26 | 15.81 | 339 | 2.730 ms |

The [installed crowd check](../godot-client/tools/alloy/creature_pixels_check.gd) found one playback recipient on each of 48 walkers. NWNAnalog now takes the direct path for repeat requests when the binding proves all the other recipient lists are empty. The test verifies repeated CX starts, speed changes, rejected clips and separate garment routing on the Wizard. Actor admission reads the typed instance and rechecks ownership after removal. The measured change was small. Both arms averaged 96 effect models and about 48 actors, with complete presentation coverage. No measured interval reached 30 ms.

The private 20-walker scheduling comparison kept both the CX scene and Godot UI active. The two runs with a separate UI render thread (`d00b7050e0`, `a1fba6a33a`) averaged 70.95 FPS, 14.09 ms per frame and 1,398 of 4,261 intervals at or above 18 ms. The two single-threaded `safe` runs (`79775f41df`, `a3f7d02261`) averaged 64.73 FPS, 15.45 ms per frame and 1,906 of 3,888 at or above 18 ms. The shorter post-present wait came with more time between pre-draw and the next tick. The launcher retains the separate render thread.

The new bridge returns the two floats supplied by `DbAnim.GetAnimation` as a value. Each query still reads the current CX owner, run and add-in chain. In nine alternating batches of 25,000 queries per interface against the same active add-in, median time per call was 0.324 µs with the value and 0.748 µs with the writable array. The live trials show no overall FPS improvement from this change alone. The actor callback, withdrawal, add-in, part pose, equipment clock and bound playback checks exercise the installed data.

For effects with no program, NWNAnalog can use a still-valid actor binding when the sound writer and host reader are known and there are no timers or pending callbacks. Each clock and sound position still advances. The [duration check](../godot-client/tools/alloy/retained_duration_check.gd) covers expiry, sound, changes of actor during a callback and return to ordinary processing. Across the two runs surrounding the comparison, visual effect updates averaged 1.736 ms against 2.636 ms on the intervening run. The two optimized runs had no missing presents or intervals above 30 ms in the measured windows.

The [movement check](../godot-client/tools/alloy/motion_support_check.gd) exercises native path updates, nested callbacks, stale owners and revision changes at the terrain query boundaries. A separate four-way headless trial rotated the same 48 rows with 15 moving on an empty published BSP through 12 measured batches of 64 updates each. Median cost per update was 1.330 ms originally, 1.300 ms with only movement changes, 1.266 ms with only support changes and 1.249 ms with both. Each arm produced identical motion state, 12,480 notifications and 174,720 surface reads including warmup. The live trials show no measurable FPS gain for this step.

The [position visibility check](../godot-client/tools/alloy/motion_visibility_check.gd) covers changes of connection, generation, movement owner and disclosure during delivery, along with tile crossings and nested movement. The stock session now shares the connection check only across consecutive positions with no intervening callback. A separate alternating headless comparison used 16 moving actors and 12 measured batches of 64 updates per arm. Median update time fell from 0.556 to 0.405 ms. Including warmup, both arms produced identical owner snapshots and movement state for 13,312 position observations each. Connection reads fell from 26,637 to 845.

In the outdoor 48-walker trials the original code in `4ef0e4a1a8` gave 64.19 FPS (15.58 ms per frame, 172 of 1,927 intervals at least 18 ms). The two trials with shared visibility checks, `dcf0511ebe` and `b106fbca42`, gave 62.89 FPS (15.90 ms, 364 of 3,777). Movement averaged 1.404 ms on the control and 1.386 ms after the change. Resident counts varied with walking and average pose, actor and effect costs were higher on the two new runs. This pair shows no overall gain.

**Live Load effect comparison.** The server classifies this area as an exterior, so CX runs the sun pass. The private module `c63b3b34` adds the Settings Hub's 48-tile Live Load room before the unchanged DensePerf A and B route. It retains 890 props and gives 32 walkers the original `live_fx_walk` spawn script. A fresh stock profile supplies the smoke plumes at appearance 15197. Both sessions used a maximized 3440×1369 native viewport, four active point maps and four sun cascades, with 33 actors, 556 posed pieces, 96 effect models and 130 effect entries throughout the measured windows. Both completed travel and rejoin, including five area retirements. All intervals were focused, with zero log losses or missing presentations.

| Main revision and run suffix | Intervals | Seconds | FPS | ms/frame | ≥18 ms | Effect updates |
|---|---:|---:|---:|---:|---:|---:|
| `93fbf893`, `e7152af499` | 2,200 | 30.010 | 73.31 | 13.64 | 4 | 1.964 ms |
| `9e7789f7`, `3e96e08ab4` | 2,377 | 30.022 | 79.17 | 12.63 | 7 | 1.126 ms |

This pair shows an 8% throughput increase. Both worst intervals were below 20 ms. The original player session had a different map, an internal resolution of 3096×1232 and a 160 FPS cap. Its CX caster log reported up to 28 active point maps and no sun cascades. The private pairs alone cannot establish the improvement in that session.

The additional light workload (`69a5af1e`) includes 92 more stock braziers near the room entrance. The trial still uses the server's exterior area flags and a native 3440×1369 viewport. This pair tests 28 active point maps with four sun cascades to match the player's point-light budget. All 33 actors, 556 posed pieces and 96 effect models remained present across the measured windows. The comparison alternated the control with shared checks twice.

| Live Load with 140 lamps | Intervals | Seconds | FPS | ms/frame | ≥18 ms | Movement |
|---|---:|---:|---:|---:|---:|---:|
| Control, 81c6e2025e and 97eb6fbc51 | 4,481 | 60.047 | 74.62 | 13.40 | 9 | 1.332 ms |
| Shared visibility checks, bb1d6c9798 and 05eb096510 | 4,547 | 60.049 | 75.72 | 13.21 | 10 | 1.181 ms |

**Effect updates during new arrivals.** Public effects still start in physical order, including the two starts per update limit. A waiting effect now leaves the already running siblings eligible for their ordinary clock and sound updates. For a partially admitted owner, each effect must match the exact entry the owner admitted. A private target or a possible callback ends the shared record check. The [lifetime checks](../godot-client/tools/alloy/partial_duration_check.gd) cover the private and public owners retiring in either order, changes in disclosure during a callback, a replacement under the same ID and a custom reader returning no host. The latter case exposed a color program advancing without its host. Custom lookups now follow the ordinary phase path.

An isolated comparison gave 12 owners eight active durations each. With one more duration waiting per owner and a private target sharing an ID, median time per update went from 1.433 to 0.798 ms. With all 96 ready it went from 0.577 to 0.543 ms. Each median used 12 batches of six steps. All 80 comparisons across five workloads matched uncached execution, including effect order, callbacks, clocks and sound positions. These are update timings only.

The private server's interior fixture (`9d254f9d`) changes only the area flag from the 140-lamp test. CX logged 28 active point maps, 168 dynamic faces per frame and zero sun cascades. Run `adcad776c0` measured 71.19 FPS, 14.05 ms/frame, with 42 of 2,137 focused intervals at least 18 ms. Shadow baking accounted for 0.21 ms of elapsed GPU time. The burst fixture (`0ea7b615`) also sends 13 visual effects from one server heartbeat. In a separate diagnostic run (`c47e6c7368`), 2,384 of 2,530 updates had a private target, 36 had active and waiting effects on the same public actor, and 342,213 records reused validated inputs. All 221 prepared effects started, with no failures or overflow. That run is excluded from the speed comparison.

| Interior burst | Focused intervals | Seconds | Mean models | FPS | ms/frame | ≥18 ms | Records | Visual updates |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Control, `94b772c58f` and `c5a6fbb99c` | 4,218 | 60.021 | 109.80 | 70.28 | 14.23 | 54 (1.28%) | 0.520 ms | 1.319 ms |
| Shared checks, `61cf7a75db` and `1bffa9da56` | 4,264 | 60.038 | 109.97 | 71.02 | 14.08 | 44 (1.03%) | 0.278 ms | 1.318 ms |

The two runs per arm used the same maximized 3440×1369 native viewport, 33 actors, 556 posed pieces, 28 active point maps and identical server scripts, in control, changed, changed, control order. All four completed travel and rejoin with no log losses or missed presentations inside the measured windows. Throughput rose about 1%. The repeatable saving is in record checks. The visual update cost stayed effectively unchanged.

**Actor callbacks and missed presentations.** In the live player's log, 23 focused incident records after the first coverage window had at least 80 effect models. The eight longest intervals (32.96–55.85 ms) each included a texture retry and two engine updates. The retry work itself took 0.14–1.46 ms. These were the peaks saved by the logger, so they do not give the frequency of retries or identify the texture that blocked a frame.

With **Log frame drops** enabled, the coverage summaries and the individual peaks now count texture retries. The existing world admission check records `programWaits` for programmed texture owners and `nonWorldWaits` for other scenes, including interface panels. A retry outside either check remains unclassified. The counts use the actual rejection before deferred upload work. No additional traversal, texture name or inventory content is collected. Sampler, residency and readiness checks remain unchanged.

The animation callback now takes its own short ASCII snapshot on the stack. Longer and non-ASCII names keep the Latin-1 to UTF-8 conversion. In an isolated managed callback test, the 128 bytes allocated per short name fell to zero and median time moved from 0.215 to 0.192 µs. Those measurements exclude the game payload and Director capture. The [callback check](ActorEventCheck.cs) covers nested delivery, empty names, the 63/64 byte boundary, embedded terminators, longer input, non-ASCII names and rejection.

Private crowd trials with logging enabled read CX’s existing cumulative frame counters. In a separate diagnostic run (`aa57b7d8aa`), 2,680 presentations and request samples on the same thread and generation averaged 2.984 ms per world request. The Alloy, Seam, Shadow and UI counters accounted for 1.773, 0.954, 0.165 and 0.055 ms respectively, leaving 0.037 ms. Emitter work is included in Seam. The animation counter also measures scene advancement outside the request and must not be added. This instrumented run is excluded from FPS comparisons.

Across that entire private run, including loading, panel interactions and travel, 45 texture retries fell within 9,597 focused intervals. Twenty-six waits came from non-world slots, none came from the programmed texture check and 19 remain unclassified. No retries occurred inside the three steady interior coverage windows (2,228 intervals). The 34 build checks and six additional animation checks passed, including actor withdrawal and restoration and add-in animation playback.

**Matched gameplay on December 30.** The reference uses the first sustained logger build (`93fbf893`, including the spell catalog fix). The updated build includes all subsequent optimizations through the callback change. Each private server fixture ran in reference, updated, updated, reference order. These are cumulative comparisons. They cannot isolate the effect of a single commit.

Both clients used the verified native runtime on the secondary display at 3440×1369, native render scale, uncapped, with 28 active point-light shadow maps, 140 placed lights, 959 visible props at both boundaries and no sun cascades in this interior. The player's original capture used a different internal scale and a frame cap. These tests reproduce the load pattern with loopback gameplay, without replaying the player's session.

The first room visit provided three complete ten-second coverage windows per trial. All intervals in the tables were focused. There were no lost log records or combined engine updates. All eight runs passed movement, UI, travel, return, rejoin and teardown. Startup, travel and the later DensePerf route are excluded from FPS.

The spell fixture (`80721972`) ran 32 walkers plus the player, 556 animated pieces, 104 permanent visual requests and a heartbeat script that emits 13 impacts. Every trial had 197 effect starts and 78 retirements, with no failures, overflow or pending work at the end of the room sample. Mean active effect model counts were 107.60 and 107.38. Models and logical effects are counted separately.

| Sustained spell effects | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Effect records and visuals |
|---|---:|---:|---:|---:|---:|---:|---:|
| Reference, `a98ca7ff82` and `23d239eaeb` | 3,633 | 60.044 | 60.51 | 16.53 | 412 (11.34%) | 24.52 ms | 2.596 ms |
| Updated, `a34257ba51` and `b36809373f` | 4,030 | 60.046 | 67.12 | 14.90 | 114 (2.83%) | 23.30 ms | 1.804 ms |

The spell-heavy ratio was 1.11×. Main-thread CPU time went from 16.38 to 14.81 ms, pose inputs from 2.13 to 1.97 ms and motion from 1.43 to 1.21 ms. Reaching 120 FPS here would require another 6.57 ms off the average interval.

The light control (`c2ff32f5`) used 12 walkers and the player, 216 animated pieces, 16 permanent visual requests on four walkers, 18 accepted effects in the log and 12 active models.

| Light interior | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Effect records and visuals |
|---|---:|---:|---:|---:|---:|---:|---:|
| Reference, `08509f00b8` and `be97ff56ef` | 6,231 | 60.036 | 103.79 | 9.63 | 59 (0.95%) | 20.52 ms | 0.363 ms |
| Updated, `42cb418cae` and `50443e89b0` | 6,074 | 60.044 | 101.16 | 9.89 | 97 (1.60%) | 22.56 ms | 0.257 ms |

**The light control showed a pacing regression.** The original trials ran at 105.70 and 101.87 FPS, the two updated trials at 101.53 and 100.79 FPS. Presentation intervals increased by 0.25 ms on average despite less main-thread CPU work (8.00 to 7.62 ms). The updated build logged 39 incident peaks across 97 slow intervals. Of those peaks, 37 included at least 5 ms between the previous update and pre-draw and 35 followed an interval under 8 ms. All had one engine update and zero texture retries. The private trial measured 7.69 and 7.66 ms of GPU work per frame at the two sets of sample boundaries. CPU, GPU and pacing intervals overlap. The cause of the longer wait remains open.

**Waiting for the UI render thread.** A separate timing trial in the light room (`187e2b7da7`) enqueued one marker on the existing Godot UI render thread after each main update. It left drawing, presentation and synchronization unchanged. All 3,033 focused intervals in the three coverage windows had an ordered marker pair on distinct threads. At each of 16 saved peaks the measured interval agreed with the Alloy log within 0.002 ms. The delay to worker service averaged 7.867 ms of the 7.909 ms from the end of the update to pre-draw in those peaks. Across all 3,033 intervals the same worker delay averaged 1.599 ms with a median of 0.014 ms. This includes previously queued UI work and scheduling. It does not identify the GPU or desktop compositor as the cause.

With the marker disconnected (`81e8042dd0`), 15 of 17 saved peaks still had a pre-draw delay of at least 5 ms. The two trials recorded 45 of 3,033 and 54 of 3,015 intervals at least 18 ms, respectively. Neither trial is included in the matched speed comparison.

**Effect attachments.** The [model publisher](../godot-client/systems/native_render/effect_model.gd) still resolves the current endpoint against the exact admitted actor, prop or effect. It reads the rig once per endpoint and uses the live authored name when the node belongs to an actor piece. Only the immutable “unbound” values are shared. The [attachment checks](../godot-client/tools/alloy/effect_attachment_check.gd) cover renamed and reparented nodes, reordered parts, disappearing pieces, a reused ID and withdrawn owners.

An isolated 96-model comparison ran original, changed, changed, original. Each run used 13 batches of 16 publications and agreed on the 302 lookups, 406 captured argument sets for the native interface and 4,073 recorded events. Median publication time with a rig anchor was 0.400, 0.321, 0.322 and 0.393 ms respectively. With both endpoints on the rig it was 0.711, 0.564, 0.553 and 0.696 ms. The fixture records the arguments without launching CX. Its timings cover endpoint resolution and publication by the script.

The paired spell fixture used the same native settings and full focused coverage criteria as above. It reused the final updated run from that comparison as the first control. The two builds averaged 107.52 and 107.42 effect models. Each started all 197 effects without failures or overflow. The number of retirements recorded at the final sample was 78, 78, 88, 80 in table order. The NPC casts its impacts on a live heartbeat, so the endpoint counts can vary. All four sessions completed travel, reentry and shutdown.

| Attachment comparison | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Effect publication stage |
|---|---:|---:|---:|---:|---:|---:|---:|
| Previous, `b36809373f` and `030eb3e82d` | 4,011 | 60.038 | 66.81 | 14.97 | 136 (3.39%) | 23.30 ms | 0.589 ms |
| Attachment change, `68e9d3a700` and `c3980e03fd` | 3,960 | 60.022 | 65.98 | 15.16 | 147 (3.71%) | 22.08 ms | 0.546 ms |

The publication stage includes targeting and lights as well as effect attachment. CX emitter work averaged 1.497 and 1.647 ms over the complete sample boundaries. That work is part of world drawing. These results do not establish a sustained FPS gain from the attachment change. All 15 attachment cases, the installed elemental shield check and six effect lifetime, ordering and sound checks passed.

With the same interior and 96 persistent models, two runs per build maintained 33 actors, 556 animated pieces and 130 effect entries. All four completed travel and reentry. The previous build (`0c6b7bdac8`, `f27d725c9a`) averaged 75.47 FPS or 13.25 ms per frame, with 5 of 4,531 intervals at least 18 ms. The change (`93a7008ecd`, `82ae2a2afe`) averaged 75.33 FPS or 13.28 ms, with 5 of 4,522 such intervals. Effect publication went from 0.536 to 0.503 ms. The faster build for whole frames changed when the order was reversed. The narrower publication saving held in both orders and in the separate attachment fixture.

**Fog and scene changes, rejected trial.** Skipping identical fog submissions left both of CX’s scene and emitter counters unchanged across 5,328 presentations in the fixed interior. Emitter time fell from 0.742 to 0.730 ms, but the previous client averaged 75.64 FPS (`82ae2a2afe`, `5d7421f72f`) and the trial averaged 73.62 FPS (`e3ec3b0e90`, `8b92e030b1`). The proportion of focused intervals at least 18 ms rose from 8/4,541 to 32/4,420.

With spell effects, the trial still logged 38,572 scene changes and 740 emitter revisions over 4,730 presentations. In control, trial, trial, control order (`9ac909a456`, `53de022828`, `9716b53199`, `7d4cd332b5`), each session started all 197 effects and completed travel and rejoin. The controls averaged 65.69 FPS (15.22 ms, 136/3,944 at least 18 ms) and the trial averaged 65.62 FPS (15.24 ms, 172/3,941). All eight runs used the same 3440×1369 viewport, 28 point maps, 33 actors and 556 posed pieces. The measured intervals were all focused with no missed presentations or log loss. Neither test established a frame-time improvement. The client keeps the original fog submissions.

**Spellbook pointer coverage.** The per-frame spellbook sync still called a removed chat method. In the release client the target owner received the event without the NUI pointer query. [The spellbook](../godot-client/tools/alloy/cx_spellbook.gd) now passes the original viewport point to the same server-window input route as the quickbar. CX checks whether a window covers the physical pixel. The spellbook still receives the separate GUI coverage bit, modifier states, mouse position, quickbar slot and keyboard mode. The [isolated input test](../godot-client/tools/alloy/spell_nui_check.gd) failed three of eight checks before the change and passed all eight afterward. It checks query order at a deliberate target refusal, button release and suppression during a modal, drawing, missing or changed connection and stale disclosure. This corrects an input defect found while measuring frame time.

**Live check.** Private DensePerf run `45fdcf703a` exercised the master switch, search, settings, Quickcast, the spell wheel, travel and rejoin. Both Wizard visits passed with no public connections. The test now scrolls until CX reports a hit on the Quickcast control. In v0.18.6 changing the widget preference retains the open bit. The test verifies that Quickcast submits no content and exposes no drawn spell icons while disabled, draws Light again when re-enabled, and closes through CX before checking pointer release. The full 34-check client build passed with the original fog path. This run measures functionality only.

**Movement and animation inputs, December 30.** In the live actor path NWNAnalog supplies the current rig and actor ID for one gait request, keeping every length and retained-time query in its original order. Custom providers still use the callable interface. Animation admission reads live equipment and cue state across callbacks. The motion path keeps the original single-precision turn math and uses the compiled terrain hit directly for a single floor. The first query, multiple hits, unsupported shapes, custom providers and changed ownership or revision retain their original checks. CX still owns playback, poses and rendering.

The pre-change build `ec9fc8b6` supplied the reference gait outputs and callback order. The [gait check](../godot-client/tools/alloy/pose_input_check.gd) repeated 40 combinations twice, including reverse handoffs and run-to-walk transitions. The [turn check](../godot-client/tools/alloy/motion_face_check.gd) matched 4,680 cases byte for byte. The [floor check](../godot-client/tools/alloy/motion_floor_check.gd) passed 20 checks including owner and revision changes. Other checks included 132 pose rows, 629 movement checks, 1,104 vertical support comparisons, equipment, actor withdrawal and restoration, loose items, playback and animation callbacks.

In isolated tests the two original medians for 15 floor queries were 384.53 and 382.88 µs. With the change they were 354.97 and 359.08 µs. The corresponding medians for 15 moving turns went from 23.69 and 23.88 µs to 16.95 and 16.56 µs. The isolated 33-request gait check took 182.45 and 181.45 µs on the original build, 152.4 and 150.8 µs in the first comparison and 147.6 µs in the final check.

**Outdoor movement check against `ec9fc8b6`.** Two runs of the previous client surrounded two runs of the changed client. Each used the same 48-walker DensePerf server fixture, spawn scripts, four point maps, four sun cascades, 3440×1369 viewport and native scale. Every timed interval was focused. All four runs passed travel and rejoin. No timed interval reached 30 ms.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `e5485b0db5` and `f06e8aec79` | 3,851 | 60.032 | 64.15 | 15.59 | 295 (7.66%) | 27.04 ms | 2.712 ms | 1.379 ms | 1.828 ms |
| Changed, `fb0aa252b5` and `c02eb31aeb` | 3,936 | 60.051 | 65.54 | 15.26 | 265 (6.73%) | 25.08 ms | 2.608 ms | 1.295 ms | 1.773 ms |

Motion and pose inputs together fell from 4.091 to 3.903 ms. The live counts varied slightly with walker positions, averaging 47.97 actors and 96.00 effect models on the reference and 47.75 actors and 95.37 models on the changed build.

Of the 112 incident peaks saved during this comparison, 103 spent more than 2 ms in the protocol stage. That stage averaged 4.458 ms across the peaks, with a 7.922 ms maximum. In the corresponding spell comparison, 67 of 82 peaks exceeded 2 ms in that stage. All 194 peaks had one engine update and no texture retries. The logger saves peaks selectively, so these counts do not give the frequency across all frames.

**Cumulative outdoor check.** The first sustained logger build `93fbf893` and the movement candidate ran in changed, reference, reference, changed order, on the isolated `fd0f9c79` fixture at 3440×1369 and native scale. The reference copy matched 1,694 tracked source and project files checked against that commit. Through the first visit, all timed intervals were focused with no dropped records, combined updates or missing shadow submissions. The four point-light maps and four sun cascades stayed active. Both builds completed travel and rejoin.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `bce0ccee4c` and `f954a9eca4` | 3,579 | 60.066 | 59.58 | 16.78 | 481 (13.44%) | 29.83 ms | 2.887 ms | 1.538 ms | 2.571 ms |
| Changed, `36c1aafb10` and `deb1d666c5` | 3,806 | 60.056 | 63.37 | 15.78 | 363 (9.54%) | 27.56 ms | 2.680 ms | 1.361 ms | 1.848 ms |

The cumulative ratio was 1.064×. Average actor counts were 47.75 and 48.08, with 95.96 and 95.76 active effect models. Main-thread CPU time went from 16.66 to 15.60 ms. The two changed trials averaged 11.03 ms of GPU graphics time per frame at their measurement boundaries. Wall-clock GPU timestamps include work queued elsewhere. CPU and GPU measurements overlap.

**Four-shadow control.** The same cumulative builds also ran a lighter outdoor DensePerf fixture. It kept 20 walkers, the player, 352 animated pieces, zero active effect models, the 3440×1369 viewport at native scale, four point maps and four sun cascades. Two reference runs surrounded the two updated runs. All four completed travel and rejoin. The table includes every focused interval in complete coverage windows during the first crowd sample.

| Outdoor control | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Main-thread CPU | Between updates |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `a0eb542cbc` and `988d884d51` | 4,286 | 60.044 | 71.38 | 14.01 | 1410 (32.90%) | 31.53 ms | 8.54 ms | 3.75 ms |
| Changed, `c580f05c75` and `8367e143a7` | 4,326 | 60.069 | 72.02 | 13.88 | 1432 (33.10%) | 34.27 ms | 8.10 ms | 3.70 ms |

On this control main-thread CPU time fell by 0.44 ms while the time between frames fell by only 0.12 ms. The share of intervals reaching 18 ms rose by 0.20 percentage points. The lighter scene still has a pacing problem. Time spent between updates and after presentation accounted for 5.85 ms per changed interval on average.

**Supplemental stress tests with 28 point maps.** These earlier indoor runs use a different lighting budget and are excluded from the four-shadow comparisons. The four spell trials ran in original, changed, changed, original order. All received 124 deliveries, started 197 effects and retired 78 without failures, stale deliveries, overflow or pending starts at the measurement boundary. Every timed interval was focused. The viewport, lights, actor count, animated pieces and shadow maps matched the earlier spell fixture.

| Sustained spell effects | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Effect records and visuals |
|---|---:|---:|---:|---:|---:|---:|---:|
| Before, `59004ad3ae` and `6d268492b5` | 3,963 | 60.052 | 65.99 | 15.15 | 139 (3.51%) | 25.39 ms | 1.814 ms |
| Movement, `dad788023e` and `aaf22e7925` | 3,931 | 60.041 | 65.47 | 15.27 | 209 (5.32%) | 29.29 ms | 1.835 ms |

Motion and pose inputs together fell from 3.263 to 3.179 ms. The mean native request increased from 3.783 to 3.900 ms. CX emitter timing across the surrounding room window rose from 1.569 to 1.660 ms. This result did not show a sustained FPS gain and the slow-frame rate increased.

A separate light-room sequence ended on a login timeout during rejoin in `f5e2a7b8c7`. The earlier successful runs `6084dfd221` and `6d4895ca86` do not make a complete comparison. The sequence is excluded. No changes were made to server authentication, timeouts or player settings.

**Timing the UI render thread.** Private builds added callbacks immediately before and after the normal UI draw. They recorded scalar timestamps on the existing worker and paired them by generation, update, presentation and thread. The initial trial (`9a461b03d5`) had 629 waits above 5 ms in 3,029 focused intervals. The mean wait was 7.257 ms, including 7.252 ms inside the preceding draw.

A second trial (`cef7a9289f`) read the UI viewport timestamps. The measurement matched the earlier draw by CPU timestamp containment for every one of the 2,986 focused intervals. The 21 logged incident peaks agreed with the probe within 0.002 ms. Of 626 waits above 5 ms, a mean 6.526 of 6.536 ms fell after the viewport CPU end marker and before the worker returned from drawing. The viewport content alone averaged 0.047 ms CPU and 0.009 ms GPU over these waits.

The two devices submit independently. For each long wait we bounded the clock offset over 64 consecutive UI draws using viewport submission order and completion before frame-slot reuse. We used integer nanoseconds and required increasing timestamps, one frame of readback lag and a nonempty intersection narrower than 2 ms. All 626 windows passed. With a stable offset within each window, the bounds put the older viewport's GPU completion at least 5.972 ms into the wait on average. The mean uncertainty was 0.183 ms. Earlier GPU work remained outstanding. This does not identify the blocking call or establish the cost of rendering the UI.

With the viewport timestamps disabled and worker markers retained (`9e3da43dff`), 527 of 2,977 focused intervals still waited above 5 ms. The two trials recorded 67 and 71 intervals at least 18 ms. The counts varied with instrumentation, so these trials are excluded from the FPS comparison. We kept both windows, queues, same-frame input checks and presentation order unchanged.

**Lifetime checks during network updates, December 30.** In the private outdoor trial `dbf379db9e`, 142 of 1,945 consecutive intervals spent over 2 ms in protocol work. Completing a world update took 2.89 ms on average within those 142 intervals. A second trial (`66e40abffa`) traced 1,982 intervals, including 145 over 2 ms in protocol. These showed 1.84 ms in world changes and 0.32 ms in scene visibility after the UI received its data.

NWNAnalog still delivers both visibility observations. A physical creature now validates the two lifetime fields without constructing a dummy session dictionary or discarding a normalized copy. Scope admission still makes fresh rows and freezes them on request. Token creation builds both ordered rows directly and preserves the priority of an explicit null over an older alias. Perception checks both live lifetime fields on every pass. Only an exact match of the original numeric values and types can avoid normalization. Each removal callback can affect the next actor. The receiver reads the next live object after the callback.

The [scope](../godot-client/tools/alloy/scope_token_check.gd), [perception](../godot-client/tools/alloy/perception_witness_check.gd) and [lifetime](../godot-client/tools/alloy/lifetime_token_check.gd) checks passed 314, 17 and 147 assertions. They cover detached data, malformed fields, JSON values, ID reuse, in-place edits, reentry and the original token byte trace. Four existing checks passed 72 further assertions on perception, JSON fields, reentry and disclosure. All seven ran with drawing disabled.

We added temporary clocks to two private reference runs (`ab085e44dc`, `7a46ef3e74`) and two changed runs (`d302d2616c`, `ba3a9bd8f4`). We matched all 104 saved incident peaks with at least 0.6 ms of protocol work to their exact frame within 0.010 ms. The probes recorded 289 and 292 update intervals. We grouped by the number of completed messages, raw and accepted rows, bridge calls and controlled updates. To compare equal mixes we weighted each shared group by the smaller count across builds. This covered 271 and 273 observations in 29 groups with 239 total weight per build.

| Mean times for matching update mixes | Perception | State visibility | Accepted rows | World completion | Movement messages | Total protocol |
|---|---:|---:|---:|---:|---:|---:|
| Before | 0.349 ms | 0.311 ms | 0.223 ms | 2.719 ms | 0.004 ms | 3.428 ms |
| Changed | 0.317 ms | 0.287 ms | 0.203 ms | 2.633 ms | 0.240 ms | 3.586 ms |

The three inner operations saved 0.075 ms together. The overall protocol time increased with more simultaneous movement messages. The outer timings include their children. None of the trials with extra timers enter the FPS comparison.

**Outdoor check after removing the temporary clocks.** Both builds used the walking crowd, four point maps, four sun cascades and the native 3440×1369 viewport. The two reference runs of `526a3813` surrounded the updated runs. Every interval in the complete coverage windows was focused. All four runs completed travel and rejoin.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `3ec80e3cfb` and `f28f5afee3` | 3,909 | 60.046 | 65.10 | 15.36 | 307 (7.85%) | 24.83 ms | 2.630 ms | 1.340 ms | 1.757 ms |
| Changed, `debc371f5d` and `b2a451d1db` | 3,888 | 60.035 | 64.76 | 15.44 | 288 (7.41%) | 26.77 ms | 2.655 ms | 1.313 ms | 1.809 ms |

Mean protocol time across all intervals fell from 0.349 to 0.343 ms. Of the 113 incident peaks, 110 spent at least 2 ms in protocol. None of these peaks had a missing presentation or a texture retry. The builds averaged 47.95 and 48.32 actors, each with 96 active effect models. Reference and changed main-thread CPU times were 15.226 and 15.223 ms. The mean world and UI request increased from 2.842 to 2.926 ms. The slow-frame rate decreased, but the change in lifetime handling did not produce a sustained FPS gain.

**Constant alpha updates, December 30.** We sampled the real effect walk once every 31 frames in a separate walking crowd run (`3efd9d3593`). The 64 samples within 1,962 focused intervals accounted for every slot, clock and recorded microsecond. They averaged 143.1 effect records, 94.9 passive followers and 13.9 Type 5 programs. Type 5 accounted for 0.598 ms per sampled frame. Searches that found no passive followers cost less than 0.001 ms per sampled frame, so we left that search unchanged.

With more detailed markers (`745f71ac57`), 62 samples within 1,945 focused intervals recorded 867 Type 5 publications. Every one used a constant alpha with 17 models in the exact order requested. The backend now reuses its constant update check when the inputs already have the exact precision and types the state copy would produce. It still sends every command. The complete ordered integer selection takes a fresh snapshot of the current models. Other selections retain individual validation before writing. An interrupted update still completes on its original models, and a nested update sees replacements immediately. No model list is retained between writes.

The [model order check](../godot-client/tools/alloy/actor_alpha_order_check.gd) matched the original state and callback trace, including duplicate indices, changed models, invalid requests, signed zeros and closure during publication. The [bound alpha check](../godot-client/tools/alloy/bound_alpha_check.gd) verified 98 combinations of state and counter values, plus reentry for constant and pulsing programs. Five existing checks verified the visual runtime, pulse and colour, blocking, retained durations and partial admission.

In a data-only comparison, each run warmed up and then timed 15 batches of 64 groups of 14 constant updates. Both versions delivered all 14,336 writes per run including warmup. Two original medians were 252.67 and 248.56 µs per group. The changed medians were 208.69 and 205.98 µs. Separate selection tests on a 15-of-17 subset took 66.97 and 67.61 µs before and 68.84 and 70.69 µs after. We rejected two other trials that preallocated the selection or replaced the existing key check with a conditional lookup. None of the diagnostic or isolated runs contribute to the FPS comparison.

The same four-shadow exterior crowd ran with the temporary markers removed at 3440×1369, native scale. Two runs of `85821f34` surrounded two changed runs. Every timed interval was focused. All four passed travel and rejoin.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `ca59f8acf1` and `82e216d5ce` | 3,887 | 60.030 | 64.75 | 15.44 | 313 (8.05%) | 26.27 ms | 2.662 ms | 1.336 ms | 1.758 ms |
| Changed, `018c4ee6f0` and `66ec33bf50` | 3,895 | 60.049 | 64.86 | 15.42 | 290 (7.45%) | 26.04 ms | 2.655 ms | 1.321 ms | 1.721 ms |

Effect visuals averaged 0.037 ms less per interval. Actors averaged 47.93 and 48.10, with 96.00 and 95.78 active effect models. The world and UI request averaged 2.851 and 2.934 ms. The mean frame time decreased by 0.027 ms and slow intervals fell from 313 to 290. The small FPS difference is within the variation between individual runs.

**Look targets and gait inputs, December 30.** Private sampling on the walking crowd (`a8a8d20d1e`) recorded 2,896 roster candidates, 363 nearest eligible points and 269 look requests in 63 sampled updates. The roster scan now checks the original strict distance limit before looking up visibility for a candidate. Only a closer visible point can displace the current winner. CX continues to own head movement. The gait provider groups independent single-precision conversions and retains every clip query, rounding step and callback in order.

The [target test](../godot-client/tools/alloy/pose_select_check.gd) matched all 13 cases, including a tie, the range boundary and a change to visibility during the same frame. The [gait test](../godot-client/tools/alloy/gait_rounding_check.gd) matched the reference trace over 972 requests with live provider changes. The original 80 gait cases and 132 playback rows also matched. A separate attempt to reuse rig lookups showed little benefit and was discarded.

In four alternating data checks, the two reference medians for 48 target selections were 62.77 and 63.06 µs. The changed medians were 57.95 and 56.96 µs. The corresponding medians for 16 gait requests were 47.88 and 47.99 µs before, 45.80 and 44.95 µs after. These measurements cover input preparation in isolation.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `0799711139` and `6b73f854dd` | 3,939 | 60.069 | 65.58 | 15.25 | 270 (6.86%) | 26.60 ms | 2.598 ms | 1.328 ms | 1.730 ms |
| Changed, `d50f4d4a5a` and `5e5938d8e3` | 3,947 | 60.040 | 65.74 | 15.21 | 270 (6.84%) | 27.96 ms | 2.621 ms | 1.260 ms | 1.729 ms |

The live order was reference, changed, changed, reference. Each session used the full-width four-shadow setup above and passed travel and rejoin. All 7,886 covered intervals were focused. Mean actor counts were 47.53 and 48.06, with 95.67 and 95.91 effect models. Pose inputs averaged 54.7 and 54.5 µs per actor. The difference in sustained FPS is within run-to-run variation. Both builds logged 270 intervals of at least 18 ms.

**Checking the session once per position observation, December 30.** During an ordinary world update a creature's position can be observed once from the state signal and again on acceptance. Both deliveries still run. The stock visibility bridge had already verified the connection, world, area, controlled actor and disclosure lifetime. The observer now uses this check until the next callback. It still validates the incoming row against the current source and runs the tile and reveal queries. The second delivery starts with a fresh check. Custom worlds and instance getters, admission and explicit movement retain their own guards.

The [position test](../godot-client/tools/alloy/position_receipt_check.gd) compared the full results for 81 checks, including repeated coordinates, signed zero, inclusive tile edges, a four-tile corner, reentry, replacement and world retirement inside a reveal notification. The original and updated clients returned identical traces. The seven pairs of ordinary deliveries went from 140 to 112 connection reads. The existing motion and perception checks passed another 63 and 71 assertions respectively.

Private trials `640dca4c82`, `635b6e0465`, `a89adee035` and `5a5ef82cac` ran in reference, changed, changed, reference order. They captured 589 world-update frames and 5,270 calls through the visibility bridge in 7,898 focused intervals. All 102 recorded peaks with protocol time of at least 0.6 ms matched the private timer within 8 µs. These runs are excluded from the FPS comparison.

We grouped updates by the number of completed snapshots, received and accepted rows, visibility calls and controlled-actor updates. We weighted both arms by the smaller count per group. Across 30 groups (weight 246 per build), time spent on the two visibility observations fell from 0.513 to 0.421 ms per update. In the two pairs separately the savings were 0.091 and 0.093 ms. Adding movement record count and 4 KiB snapshot size bands left 43 groups (weight 212 per build). The corresponding figures were 0.511 and 0.419 ms, with 40.91 and 30.25 µs per bridge call. Mean total protocol time on those update frames went from 3.469 to 3.388 ms. The visibility saving applies to frames with updates, around one in thirteen on this route.

| Outdoor walking crowd | Focused intervals | Seconds | FPS | ms/frame | ≥18 ms | Worst | Pose inputs | Motion | Effect visuals |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Reference, `4011d0b1a1` and `249b0171e1` | 3,959 | 60.047 | 65.93 | 15.17 | 254 (6.42%) | 30.08 ms | 2.564 ms | 1.275 ms | 1.767 ms |
| Changed, `0df0511cef` and `4f7aa1cafa` | 3,917 | 60.027 | 65.25 | 15.32 | 270 (6.89%) | 30.12 ms | 2.613 ms | 1.299 ms | 1.746 ms |

The four runs without the extra timers used the same 3440×1369 walk with four active point shadows and four sun cascades. The changed client ran first and last at 66.28 and 64.23 FPS. The reference ran at 65.98 and 65.89 FPS. Every measured interval was focused and had one present. Both clients passed travel, disconnect and rejoin. The change removed repeated reads and reduced work on comparable update frames. Across the walk its expected saving is only about 0.007 ms per frame. Overall FPS was 1.0% lower in this set, with 16 more intervals of at least 18 ms. There is no demonstrated overall speedup from this change.

**What changed in #22.** In `p3-rigdiag-ee5d0e9cd`, about 47 repeated base animation requests per walking frame took 2.91 ms. Finding equipment and dispatching the requests before the main body took 1.53 ms. An actor’s piece indices and attachment scopes are fixed for a given binding. NWNAnalog indexes the existing part records at successful admission and releases those lists at withdrawal. The robe, cloak, wielded items, tail, wings and body still receive their requests in the original order. CX still resolves add-ins and clips and runs its live queue and synchronous callbacks. Repeating a request can change playback, so none are suppressed.

In the follow-up diagnostic `p3-afterdiag-da4004ced`, 47.6 repeated requests per walking frame took 1.27 ms. The equipment portion fell to 0.11 ms and total pose input time fell from 4.95 to 3.24 ms. These diagnostic figures include extra timing calls. The comparison below excludes both instrumented runs.

**Method.** Six private DensePerf sessions used the verified Windows x64 client at `87a7f08f`, CX v0.18.6 with native Rust `A6434245`, and the same trial settings. The only runtime difference between the groups was [the actor input change](../godot-client/systems/model_rigs.gd). The machine had an i7-13700KF and RTX 5070 Ti. Each session used screen 1 on a private desktop, 1280×800 output and scene, VSync off, Full grass at 1×, four point maps and four sun cascades. Detailed profiling was off. Each client travelled, rejoined and shut down with no engine errors, faults, public connections or retained texture references.

The live check recorded each moving interval during the ground click. It also checked all presents during that window, including the wait for movement and settling. [compare_live.cjs](../godot-client/tools/alloy/compare_live.cjs) matched frames by instance count and active NPC paths. Each shared group contributes its smaller sample count, weighted across all its frames. The table gives mean, p95 and p99 in milliseconds. A lower value is better. Coverage is the matched count divided by each side’s full sample count.

| Live interval | Before (ms) | After (ms) | Matched / before / after | Coverage before / after |
| --- | ---: | ---: | ---: | ---: |
| Standing | 15.64 / 19.11 / 24.20 | 14.11 / 17.52 / 19.40 | 148 / 360 / 360 | 41.1% / 41.1% |
| Walking | 15.39 / 19.91 / 22.60 | 14.62 / 18.56 / 20.48 | 113 / 240 / 254 | 47.1% / 44.5% |
| Camera orbit | 15.34 / 18.31 / 20.86 | 13.82 / 17.54 / 23.20 | 187 / 360 / 360 | 51.9% / 51.9% |
| Busy movement | 15.65 / 19.08 / 21.35 | 14.07 / 17.59 / 19.82 | 202 / 445 / 484 | 45.4% / 41.7% |

**Interpretation.** Matched walking time fell 5.1% on average and 6.8% at p95. Including every moving frame, the mean fell from 15.66 to 14.10 ms. The three full movement windows per build covered 384 and 434 presents respectively, including stationary intervals. The graphics queue averaged 3.41–3.50 ms per frame across those windows. There is still CPU work in animation requests, movement, publication and recording. Walking p95 exceeds the 16.67 ms budget for 60 FPS. Matched orbit p99 rose from 20.86 to 23.20 ms. Its full-sample p99 went from 20.86 to 20.92 ms. Crowd overlap and short windows limit the conclusions about rare stalls.

**Reproduction.** The reports under the isolated checkout’s `godot-client/reports` use the prefix `alloy-live-p3-`. The trial order was `basea-cf7eb0861`, `baseb-6b9bd3acb`, `partsa-07bfd63c5`, `partsb-2b4d4116d`, `basec-55ce7965f`, `partsc-6aa5b56e3`. Pass the outer JSON reports to `compare_live.cjs --alloy-only` in alternating baseline and changed order. The earlier Alloy b64–b66 captures also used 1280×800, Full grass and four point shadows. Against the new runs, 64 equivalent walking frames matched (30.3% and 25.2%). Their means were 19.15 and 13.87 ms. Those captures predate the CX update, so the six current sessions provide the comparison for this change.

**Functional rechecks.** The installed callback trial `5a5b0bc4` exercised an add-in, a new actor with the same network ID, synchronous reentry and stale unbind. Weak references proved that the old piece list retired and that the new one survived a stale withdrawal. Packed effects `7125ac95` and the shield, bow, dye and restoration in `de354747` passed. Lifetime trial `a86dbc5d` completed 36 swaps and rejected 44 stale requests. The launcher and comparison suites passed 44 tests.

## Direct integration status

The project builds CX from the pinned sources and the approved standalone bundle. Its managed host runs in the client process through the GDExtension. Server authority and disclosure rules stay in effect across menu, world and area changes.

The backend now supplies accepted animations, resolved actor materials, placements, changed lamps, the area light and fog, and the camera. Normal follow uses the NWN position and the complete scalar-first quaternion, including camera obstruction corrections. Detached mode has its own camera controls and uses their rolled view. The host sets DbCamera directly. Point shadows use the controlled actor's NWN motion position. A missing follow camera during entry delays the first draw until the player has been anchored. An invalid active view fails the session. Standalone startup reads CX’s own skinning setting under the approved exception. The installed crowd check now verifies skinned draw slots, bone motion and visible deformation. Earlier live measurements predate this correction. The client keeps gameplay bones, bounds, attachments and animation events for picking and simulation.

**Historical client observations through b89.** These notes describe earlier builds with Godot gameplay objects and camera input. The area backend submits tiles and palettes. The presenter still checks world and entity lifetimes. Verify new features against actual CX output before counting them as complete. The b83 live check compared camera position, field of view and all three basis axes 366 times over three visits. It confirmed four point shadows, four sun cascades and no Godot directional light. The b81 performance comparison below predates this camera and environment change.

The gameplay backend also passes the accepted look target, authored part names, angular limits and range to CX. DbAnim owns the rendered head turn and fade. In live check b89, CX reported two actors looking at a target in each of the entry, travel and rejoin samples. The 712, 282 and 280 accepted requests include repeated selections. The isolated scene check verifies that a named look starts and fades out. The current combat and spell checks are documented above.

The b88 comparison covers three runs per renderer before the head tracking change. At 1280×800 with four active point shadows, live walking averaged 68.6 FPS on Alloy and 73.3 on Godot. Matching instance and moving NPC counts left 44 equivalent walking frames per renderer, averaging 65.8 and 74.0 FPS respectively. The local report `godot-client/reports/alloy-live-compare-b88.html` includes percentiles and both client captures.

The [creature handoff](HANDOFF.md) covers both installation modes. `./alloy-host/verify.ps1 -ModelLifetime` runs the installed 51-character offscreen check with staged publication, plus ownership and helper tests. Godot retains gameplay transforms and CPU picking. Alloy owns the rendered bodies, meshes, skins and shadows. A separate root attachment lets the wizard's robe use its own bone indices. The [idle](../.cache/alloy-host/creature-0.png), [walk](../.cache/alloy-host/creature-40.png) and [crowd](../.cache/alloy-host/creature-crowd.png) captures come from controlled inputs.

The equipment exercise in the same suite changes a moving character from [sword and shield](../.cache/alloy-host/outfit-shield.png) to a [bow](../.cache/alloy-host/outfit-bow.png), [dyes the armor](../.cache/alloy-host/outfit-dye.png) and restores the first outfit. Each model names its physical parent. The test checks the selected cloak PLT, hand motion, gait timing, scale, selection and release. See item 21 in [the ledger](HANDOFF.md) for the limits of this controlled test.

The movement check exercises the installed actors through offscreen Alloy. Inspect the [turn](../.cache/alloy-host/pose-turning.png), [correction](../.cache/alloy-host/pose-correction.png), [teleport](../.cache/alloy-host/pose-teleport.png), [scale change](../.cache/alloy-host/pose-scaled.png) and [transfer of control](../.cache/alloy-host/pose-transferred.png). The checks cover selection, native draw records, visible movement, stale messages and release. Item 22 in [the ledger](HANDOFF.md) records the clock test and remaining live checks.

The playback test uses a [running wizard](../.cache/alloy-host/playback-run-30.png) and a [moving strike](../.cache/alloy-host/playback-strike-30.png) at the same gait phase. Compare the [uninterrupted windup](../.cache/alloy-host/playback-strike-12.png) with [withdrawal](../.cache/alloy-host/playback-hidden-11.png), [reappearance](../.cache/alloy-host/playback-late-1.png) and [the resumed strike](../.cache/alloy-host/playback-continued-18.png). Both cameras follow the same path so CX has the same reflection history. Under the approved exception for item 23, only a new matching run receives its existing time, blend and transition duration. CX advances existing actors once per gameplay update even if the window or textures delay presentation.

## Launch the installed client

From the main project root, with `../FullDecomp/NwnRootInstall/data/nwn_base.key` available, run

```powershell
pwsh -File ./godot-client/join-native.ps1 -DetailedProfiling off
```

The ordinary launcher resolves the game installation relative to the checkout. A nested test checkout looks under a different parent. The 29 December main installation passed the full host checks. The local shortcut `.cache/Play NWNAnalog.cmd` starts this command from the main checkout. In `alloy-menu33-cbed3f84b` and the final `alloy-menu33-47e8472c7` run, that shortcut reached the menu and server browser on a private desktop on the secondary display with the normal game data path and exited with code 0.

**Settings readability.** The ordinary launcher uses the stock `nui_windowh.tga` from the game archive. To keep a loose replacement for one session, use `-StockWindowBackground:$false`. CX controls the panel opacity under **Interface → Windows & HUD → Settings panel opacity**. Its default is 0.97. The separate **See-through while dragging** setting applies during slider changes.

In the v0.18.6 offline display check on 29 December, the two menu pages differed at 76 high-contrast sample points behind the settings panel. The stock background showed 0 of those changes (`alloy-panel39-41a85e8d9`). The loose replacement showed 69 (`alloy-panel39-0a11b7f43`). Both focused secondary-window tests retained the menu through catalog release and replacement with all 2,560 samples matching and no workers remaining at exit. In DensePerf `projection-d4fdabe0b`, all 21 open samples across entry, travel and rejoin used the archive source and the native frame. The in-game check verifies submission, input and release. The offline menu check measures the pixels.

### Log intermittent frame drops

In **Alloy Settings → General → Performance**, use **Log frame drops**. It starts on and changes immediately. CX saves the choice as `framedrops.enabled` in the normal settings profile. The ordinary shortcut can keep detailed profiling off.

After entering the world, look in `.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64/host-data/logs/` for the latest `frame-drops-<UTC>-<PID>.jsonl`. Each line is a JSON record. The writer runs in the background, starts a new segment in the same file at 8 MiB and reports any skipped queue entries in `QueueLosses`. Turning logging off finishes the pending incident and stops sampling. Loading, a hidden or unaligned game window, the options menu and area changes reset the baseline. Offscreen and functional checks skip live collection.

- A `drop` records a gap of at least 18 ms between successful world presentation returns. For comparison, 120 FPS is about 8.3 ms per frame and 50 FPS is 20 ms. Each one-second incident starts at the first slow frame, counts the slow frames in `SlowFrames` and keeps the longest interval. Use `Utc`, `Generation` and `Frame` to correlate records. A final incident can appear after a later frame or at shutdown.
- `Detail.intervalMs` covers the gap before the next draw plus surface work, inputs and textures, preparation, camera, UI and world request, and presentation. Scene steps and texture retries are included in `betweenDrawsMs`. Garbage collection and the CPU costs of the last Vulkan submission can overlap these stages. The interval describes what the application submitted. It cannot establish the exact time the monitor displayed a frame.
- `gpuAverage` preserves CX's periodic Vulkan queue and pass reports. Those averages cover multiple frames and can cross area boundaries. `alloySlow` carries a native slow-frame report when CX issues one. The logger leaves CX's GPU counters and FPS overlay alone.

For a long gap, start with `Detail.betweenDraws`. The `previousFocused` and `focused` values are the window focus supplied to CX at the two presentation boundaries. Missing focus is unknown. `engineUpdates` counts application updates between them and `maxFps` reports the last active engine cap (zero means uncapped). `threadCpuMs` is a coarse Windows CPU counter for the owner thread over that gap. It overlaps the wall times. `AtLeast100Ms` counts all intervals of 100 ms or longer in the incident, even when they occur back to back.

The `stagesMs` entries accumulate until the next successful presentation. `AfterPresent` includes host callbacks and window validation. `AfterDraw` covers the rest of the presenter callback. `BetweenTicks` includes the runtime and any wait until the next session tick. `Tick`, `Protocol`, `Session` and `Observation` separate the session start, message receipt, gameplay update and observation path. `BeforeWorld`, `World` and `AfterWorld` separate other node callbacks from motion and adoption. `Presenter`, `Environment`, `Actors`, `Effects` and `Hud` cover the late preparation of Alloy inputs. Texture retries are reported separately. The scripts only announce boundaries. The native host measures them with the same clock used for presentation.

The earlier `Presenter` measurement included the entire desktop update. New traces separate `Nui`, `Party`, `Actions` (including buffs), `Inventory`, `Quickbar`, `Spellbook`, `Interaction`, `Map` and `Panels` from the remaining `Presenter` work. `SpellCatalog` covers the first rules publication for a spellbook view, `SpellReload` a replacement and `SpellPlayer` the character and class inputs. These times are separate from the remaining `Spellbook` time. `customTokens` and `tlkOverrides` count received messages, including unchanged values. No text or token IDs are recorded.

Each `coverage` record summarizes approximately ten seconds or the remainder of an active segment. `Detail.all` covers every measured interval. `Detail.focused` is the subset with focus at both ends. Each includes the interval count, elapsed time, counts at 18 ms and 100 ms, worst interval, incoming message counts and catalog publication counts. To compare sessions, sum `slowFrames` and divide by the sum of `intervals` for the same subset. Divide 1,000 times the summed interval count by the elapsed milliseconds for sustained FPS. The `drop` incidents describe those same intervals. Avoid counting them twice.

`meanUiQueueMs` and `meanWorldRequestMs` split the combined `meanUiAndRequestMs`. `meanSceneWithinGapMs` is a subset of the time between draws. It includes the original CX scene advancement within the actor stage. `meanGcPauseMs` overlaps other stages. The private crowd window splits `BetweenTicks` at the main thread's pre-draw signal. Add `PreDrawToTick` back to compare with earlier traces. Ordinary logging does not connect to that signal.

The private window also snapshots the existing host timing totals at both ends. Divide each change in `timing` and `gpuPassMs` by the corresponding change in `frame`. The graphics timestamps are asynchronous and can overlap. They measure elapsed time, including stalls. Avoid summing the passes or adding the GPU time to CPU time. On this map, the 20-walker and heavy windows respectively averaged 10.89 and 11.00 ms of GPU timestamps. CX reported 1.949 and 0.027 ms in the low-latency wait. In the whole focused coverage records, the owner thread used 8.56 and 15.98 ms per frame. The live gameplay reference used a different map and a 3096×1232 scene inside its 3440×1369 window.

`meanStagesMs` divides the time in each stage by the interval count, including fast frames and intervals with multiple engine updates. `Motion`, `PoseInputs`, `Combat` and `FinishMotion` split out work formerly under `World`. Effect events, sources, record preparation, visual updates, projectiles, audio, area environment and model references split out work formerly under `AfterWorld`. Compare the combined times when using earlier traces. `meanUiAndRequestMs` includes the native world request. `meanThreadCpuMs` overlaps the wall times. The host samples the actor table once per 64 intervals in each subset. Pose owners count model pieces. Effect models, effect entries and voice records are separate counts. The latter two use the last observation in an interval.

For a sustained moving crowd, set `NWNANALOG_ALLOY_CROWD_SAMPLE=1` only in the timed private 5135 launch below. It requires a secondary window and four point shadows. On the first visit it maximizes the window, allows three seconds for resizing, observes 36 seconds of ordinary gameplay and restores the original geometry before the normal walk, interactions, travel and rejoin. The two `visits[0].crowdWindow` samples record presentation and shadow counters. For comparison use whole coverage records strictly between the samples in the first log segment. Each record ends at `Frame` and begins at `Frame - Detail.all.intervals`. Check focused coverage, dimensions, load, shadow deltas, queue losses and the full live result before accepting a run.

The host suite runs `--check-frame-drops` against the real CX settings panel in a temporary profile. It feeds synthetic intervals, checks both switch states and verifies incident grouping, retries, baseline resets, GPU report labeling and shutdown. It does not require a game window.

## Build the v0.18.6 client

Work from `main` on Windows x64 with PowerShell 7.2 or newer. Use an isolated build directory. Keep project `8958ca73` and its v0.16.5 build in a separate checkout. The build root contains a clean `references/cx` at `d5083fdb8aa0116b9e72f11ae6988de428d88d2f` and an independent `references/cx-standalone-pose` on `nwnanalog/update-v0186` matching [the standalone bundle](updates/v0.18.6.bundle). The GPU control and standalone checks use the project's pinned local toolchain, including Rust 1.95, .NET 10, MSVC, the Windows SDK and the native GUI runtime.

From the project root, with the isolated sources and dependencies ready, supply the installed game directory in `$install`. The default build root is `.cache/cx18`. Pass the same `-BuildRoot` to both scripts if using another location.

```powershell
./alloy-host/updates/build-vulkan.ps1
./alloy-host/updates/check-startup.ps1 -Key "$install/data/nwn_base.key" -InstallClient
./alloy-host/updates/client-build.ps1
```

The first script builds the pristine Rust control. The second builds the standalone runtime and exercises the installed game content. Add `-CheckWindowWorld` for a functional window run on a secondary display with the staged DensePerf module. Only `-InstallClient` publishes the tested host and extension into this checkout. It excludes test profiles, logs and shader caches. The last command verifies the client without launching it. The ordinary graphical launcher repeats that verification. If a source, bundle, runtime file or extension changed, rebuild and repeat the checks before launch. The separate NUI fixture has its own build path.

The build uses [build-content-reader.ps1](../scripts/build-content-reader.ps1) with `-AlloyStore` to supply thread-safe SQLite and Zstandard to CX. The sources are under `references/nwnxee-unified/NWNXLib/External/sqlite3` and `references/neverwinter.nim/neverwinter/private/zstd/lib`. If those directories are in a separate checkout, set `NWNANALOG_CONTENT_SOURCE_ROOT` to its project root for the build. The installed receipt covers `nwnsync_store.dll` and its license. The ordinary launcher needs no additional flags.

To exercise the installed loading artwork in [check-texture-session.ps1](updates/check-texture-session.ps1), set `NWNANALOG_CHECK_NWSYNC_ROOT` to the installed NWSync directory, `NWNANALOG_CHECK_NWSYNC_MANIFEST` to the active manifest containing `ls_arelith` and `ls_loader`, `NWNANALOG_CHECK_NWSYNC_HELPER` to the content reader executable and `NWNANALOG_CHECK_NWSYNC_CACHE` to an isolated cache directory. A cold shader compilation can exceed the arrival window of the stock weather test. For that case, set `NWNANALOG_CHECK_SHADER_CACHE` to the previous isolated run’s `cache/cx/shaders` directory. Only CX’s compiled shader modules are reused. Profiles and baked lighting start fresh.

**Private NWSync check.** Run `node --test alloy-host/updates/check-private-store.mjs` for transfer, mixed installed content, offline reuse, rejected downloads and cleanup. To run the GPU check, pass a fresh directory under the isolated build root to `node alloy-host/updates/prepare-private-store.mjs`. Set `NWNANALOG_CHECK_PRIVATE_NWSYNC` to the resulting `visits.json` path before running the texture session suite. The two loopback downloads include a 16×16 TGA with the same name and different colors. CX must upload the correct texture for each catalog, detach it while held and retire it on final release. The helper leaves its two stores in the isolated directory for the test to open. The ordinary launcher releases its own stores after the engine exits.

### Check DensePerf triggers

The headless trigger check uses the installed client, the staged `.cache/alloy-host/denseperf/modules/DensePerf.mod` and the same forward sequence of ClientArea messages as the window check. Run from the project root in a separate PowerShell session with `$install` set as above.

```powershell
$env:NWNANALOG_CATALOG_TEST_INSTALL = $install
$env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = '1'
$env:NWNANALOG_ALLOY_OFFSCREEN_CHECK = '1'
$env:NWNANALOG_ALLOY_OFFSCREEN_PROFILE_ID = [guid]::NewGuid().ToString('N')
$env:CX_SELFCHECK = $null
$env:NWNANALOG_WINDOW_AREAS = Join-Path $PWD '.cache/alloy-host/trigger_areas.json'
$module = Join-Path $PWD '.cache/alloy-host/denseperf/modules/DensePerf.mod'
$runtime = Get-Content ./godot-client/tools/alloy/gui-runtime.json -Raw | ConvertFrom-Json
$executable = Join-Path (Resolve-Path ./godot-client) $runtime.relative
node ./godot-client/tools/alloy/transition_inputs.mjs
if ($LASTEXITCODE) { throw 'Failed to decode DensePerf exits.' }
node ./godot-client/tools/alloy/weather_inputs.mjs --install $install --dense $module --output $env:NWNANALOG_WINDOW_AREAS
if ($LASTEXITCODE) { throw 'Missing DensePerf area packets.' }
& $executable --headless --audio-driver Dummy --path ./godot-client --script res://tools/alloy/transition_inputs_check.gd
```

Append `-- --creation-only` to the last command for pre-camera admission and scene revocation. The full check verifies both highlight flags, hover, withdrawal and return over three area visits.

### Compile models with CX

After installing the checked v0.18.6 client, open PowerShell in the project root. Set `$install` to the absolute installation path. This starts a separate headless session and writes one model to a new output directory.

```powershell
$runtime = Get-Content ./godot-client/tools/alloy/gui-runtime.json -Raw | ConvertFrom-Json
$executable = Join-Path (Resolve-Path ./godot-client) $runtime.relative
$output = Join-Path $PWD (New-Guid).ToString()
& $executable --headless --audio-driver Dummy --path ./godot-client --script res://tools/alloy/compile_models.gd -- "--install=$install" --compile-model plc_x0_jar --compile-out $output | Out-Host
```

Use `--sources=<absolute JSON path>` in place of `--install` to supply the client's session resource descriptor, including any selected archives. CX parses the compiler flags and chooses the models. For batch compilation, `--compile-all-ascii` and `--compile-all` can write many files. Use a separate output directory. The two loaded-model modes operate on the current resident cache, which starts empty in a dedicated process.

## Historical v0.16.5 build at project 8958ca73

Use Windows x64, PowerShell 7.2 or newer, Git for Windows, Python 3.12 with the Windows launcher, MSVC x64 C++ build tools and a Windows SDK. The runtime checks need an Alloy-capable Vulkan driver. From the repository root, use the existing local CX checkout. On a new machine without that checkout, fetch the pinned revision once.

```powershell
git clone https://github.com/nwncxee/cx.git references/cx
git -C references/cx checkout --detach f95ec922b75d9b34d6577016e6deb6f0a8e84281
```

```powershell
./alloy-host/build.ps1
./alloy-host/verify.ps1
./alloy-host/verify.ps1 -TilePixels
./alloy-host/verify.ps1 -ModelLifetime
./alloy-host/verify.ps1 -Stream -Present
./alloy-host/verify.ps1 -Show
./alloy-host/verify.ps1 -WindowWorld
./alloy-host/verify.ps1 -Model pmh0_head001 -Show
./alloy-host/verify.ps1 -Model plc_i05
./alloy-host/verify.ps1 -DeferredReferences
```

- The build also verifies the exact standalone tip in `build.ps1`, its approved pose ancestor `3a626f5a74ebc24dc83591b8dc9f5c43e0783cb5` and the original base. On a fresh checkout it imports [the incremental source bundle](standalone-pose.bundle) locally and checks it out at `references/cx-standalone-pose`. An existing worktree must match. The original checkout stays pinned. Review all [approved standalone changes](GOAL.md) with `git -C references/cx-standalone-pose diff f95ec922 HEAD`.
- The build checks the revision and source tree. It prepares .NET SDK 10.0.405, locked NuGet dependencies, Rust 1.95.0, FidelityFX and xatlas under `.cache`. Use `-RebuildNative` on the build script to rebuild the three DLLs.
- Verification builds first. It runs the scene lifecycle, installed model and offscreen Vulkan checks in separate processes. The default model is `plc_x0_jar` in the Steam installation. Use `-Key 'D:\Games\Neverwinter Nights\data\nwn_base.key' -Model plc_x0_jar` to specify another installation. No game assets are stored in this branch.
- `-WindowWorld` prefers a secondary display. It runs the headless loading checks and requires an aligned first present before control on each of three area visits. It uses the local DensePerf module, installed game assets and an isolated test population. It checks the production window path, test HUD input, actor selection, walking, four current shadow maps and retirement across A → B → A. The local module must be at `runtime-logs/dense-performance-server/modules/DensePerf.mod`. Use the live check below for server entry, travel and rejoin.
- `-Stream` exercises a dormant brazier, first-use atlas requests and a subsequent resident view. It checks texture owners, GPU particle groups and native frame counts.
- `-Present` runs three Vulkan presents on a hidden 640×360 window. It checks oversized preview creation, duplicate attachment, invalid targets, resize during a held frame and the CX frame count. Both preview modes prefer a secondary display. Display availability and window fit never prevent startup.
- `-Show` additionally runs a 960×540 preview for 120 presents and reports the display used. The host checks the acquired window image, Vulkan faults, skipped draws and actual presentation count. No frame readback takes place in the preview.
- `-DeferredReferences` additionally runs Alloy's original deferred walk tests. These compare authored G-buffer inputs with upstream recordings. A mismatch returns a failure. This check currently fails on the test GPU.
- Logs and the 640×360 offscreen diagnostic image `world.png` are under `.cache/alloy-host`. The image coverage check detects a missing or badly framed object. It cannot establish lighting accuracy.

## Standalone raster checks

Current status is recorded in the [handoff ledger](HANDOFF.md). The [source inventory](CAPABILITY-INVENTORY.md) and [filterable copy](CAPABILITY-INVENTORY.html) are snapshots. Keep the CX source unchanged and make the backend supply its native inputs.

The host option `--check-raster [specular.tga]` tests CX's pure parser and decoder. `--check-raster-loader [specular.tga]` runs the separate production ownership check. The latter requires the approved one-time standalone ownership setting. The original plugin hook initialization remains unchanged. The optional input must be the original encoded `wspsc_031_s` matching SHA-256 `CA362509EB275A0A7B9E1492842161AD082EBAAF34F84C9815AC7B9BFC075B2F`.

`./alloy-host/verify.ps1 -Raster <path>` checks those stages in order before running `--check-raster-gpu` on the native worker and its Vulkan mip chain. A loader refusal stops this verification. A pure codec pass alone cannot certify the world.

For a live reproduction, set `NWNANALOG_ALLOY_RASTER_CHECK` to the local directory containing the seven raw files listed in [the fixture](../godot-client/tools/alloy/raster_live_check.gd), then use the ordinary Alloy live check below. The optional test mounts those bytes on the local test catalog, places three client-only pieces and checks the original material. It requests a game rectangle capture, checks the shared image through reuse and restores the catalog. The test selects `NWNANALOG_ALLOY_TRACE_TEXTURE` for the active placement. The backend inspects the selected file digest and the matched parts and published CX texture IDs and image dimensions without acquiring extra references. Leave the variables unset during normal play.

## Source and scope

The project compiles [NWNCX:EE at f95ec922](https://github.com/nwncxee/cx/tree/f95ec922b75d9b34d6577016e6deb6f0a8e84281) in the same assembly as the host. The original repository stays unmodified. The original GLSL resources are embedded by filename. The native builds use CX's Rust worker code, CX's FidelityFX sources and pinned SDK patch, and its vendored xatlas. See [CX's MIT license](../references/cx/LICENSE) (copyright 2026 Michał Piasecki) and its third-party notices before distributing builds.

`InstalledScene` uses CX's own KEY/BIF reader and MDL parser. Alloy's recipes, per-instance overrides and passes acquire their own textures. The selected catalog supplies the original bytes to CX workers. Standalone checks wait for the jobs they trigger. The preview supports a single base KEY and DDS, TGA and PLT textures. It has no NWN executable hooks. The game client uses the same code in-process through its opt-in GDExtension. The host provides its Win32 window handle directly for Vulkan surface creation. The host triggers CX's registered phases. `SeamDraw` publishes the scene and dispatches `DbWorldPass`. `VulkanFrame` records and submits. `ScreenOwner` presents the attached window and CX advances its frame sequence at `PostPresent`. The build scripts bind the pinned sources to this client's viewport, area, resources, frame clock and Win32 surface. See [the handoff log](HANDOFF.md) for the remaining host responsibilities.

### Model source checks

The live session implements CX's IModelSource. The session provides the winning original bytes on an independent catalog worker. CX parses them on its own model workers, resolves supermodels and owns the model cache. Live MDL and WOK reads cannot use the synchronous resource call. CX chooses the texture format using its native table-kind ranking. The pinned checkout is unchanged. Other resource and frame code still compiles from modified copies listed in [HANDOFF.md](HANDOFF.md).

Use `./alloy-host/verify.ps1 -TilePixels` for the windowless 40A, 40B and 17A checks. It loads the installed replacement table, tests invalid and empty rows, and places a custom tile twice through the real area and catalog bindings. The two placements have different texture rows. The first changes to the second texture and then clears, while the neighbor stays green. Two nested child meshes keep their own colors on each placement. A fourth frame verifies removal of the first tile and both children. CX Vulkan readback checks six 32×32 patches per frame. See `.cache/alloy-host/tile-initial.png`, `tile-shared.png`, `tile-cleared.png` and `tile-deleted.png`. The same run checks eight installed tile pairs, including the TTR01 windmill, the day and night window, all three mill loops, the static DensePerf model and the two fx_ref occurrences on each TDE01 tile. It saves `windmill-before.png`, `windmill-after.png`, `window-day.png`, `window-night.png` and `tile-references.png` in the same directory. These checks never start a game window or a server.

The same command follows a committed placeable from a received appearance to the first CX draw for 04. See `admission-0.png` through `admission-3.png` for first draw, unchanged state, movement and removal with the gameplay proxy hidden. The check asserts actual object identity, native slot enrollment, rewrite counts and the old and new pixel regions.

For 28 the same command checks an installed door, chest, torch and jar through the session object stream. Compare `prop-closed.png`, `prop-opening_end.png`, `prop-open.png`, `prop-closed_again.png` and their sun-off controls. See [the handoff ledger](HANDOFF.md) for the physical DWK and PWK results, shadow receivers, light fading and the visible residual after abrupt removal. The message for ID 799 is an intentional wrong-rig test. Both prop scripts must emit their success markers after the negative checks.

The same command checks 17. It publishes the installed vim_raychain → fx_arrow reference and a nested moving model with an installed light, tests rollback of an incomplete graph and checks the ordinary Godot path independently. `object-before.png` and `object-after.png` show the child clip, `object-moved.png` shows the parent move and turn, and `object-retired.png` shows removal. It also runs both immediate and staged object publication, including an independent effect mounted under a static prop.

For 17B the same run checks authored level selection in the catalog, gameplay inputs, both directions of a camera sweep, shared-model ownership, primary animation and a visible sun shadow at each distance. Compare `lod-0.png`, `lod-1.png` and `lod-2.png` in the output directory. The installed models use a test-authored mapping. The images use a separate three-colour test actor.

Use `./alloy-host/verify.ps1 -ModelLifetime` for the installed model and equipment checks. This runs the Node motion and snapshot tests, headless client disclosure and entity notification checks, 64 swaps under eviction pressure and 36 offscreen equipment changes across three areas. The current lifetime test sends 22 stale requests against reused IDs on each return. Inspect `modelRetirement.scene` for CX ownership measured while both sources remain bound. Intentional errors include an invalid first prop pose. Check the final success marker and the actual retirement figures before the catalog is cleared. The stock “still held” counter is cumulative during the model walk and includes parents released recursively later in that call. The two weapon views are saved under `.cache/alloy-host` as `wswls.png` and `wspsc.png`.

After building the host and running `godot-client/tools/alloy/ensure-alloy.ps1`, run `res://tools/alloy/catalog_inputs_test.gd` through the project's headless Godot executable. Set `NWNANALOG_CATALOG_TEST_INSTALL` to the installation directory containing `data/nwn_base.key` to include the installed prop, lamp and actor checks. Leave it unset for portable fixtures.

## Findings from the first run

The RTX 5070 Ti presented the textured jar on the secondary display. Its four visible mesh slots used 2,682 indices. All five texture images including `solid_noise` reached Vulkan. The model's light extends far beyond the mesh, so the preview camera fits the rendered triangles.

Open issues remain. The current upstream shader misses the E3–E7 recordings, while the older E9 shader matches the wall exactly. The recordings predate changes to shadow sampling and light gathering. The upstream rain splash compute stage also rejects `uViz` during prewarming and selects per-vertex splash evaluation. The preview contains no rain. No shader, light limit, recording or tolerance was changed to make a check pass.

## Installed palettes and scenes without local lights

CX `PltPalettes.LoadDefaults` reads all seven palette TGAs from the session catalog in the live client or the explicitly selected KEY in standalone probes. CX composes the 256×1792 master and uploads it with its regular Vulkan code. The standalone head preview supplies ten fixed palette rows. The installed `pmh0_head001` preview decoded a skin and hair layer mask of 3 and presented 120 frames on the secondary monitor.

In a dry scene with zero local lights the deferred walk can leave the G-buffer unread. CX allocates G0, G1 and G2 separately from the reflection targets for standalone clients at creation and resize. This can cost up to 40 additional bytes per render pixel, about 39 MiB at 1280×800. Reflections and alias validation remain enabled. The original game still uses its existing allocation lanes.

## Check a new DensePerf grid without replacing the server module

From the repository root, build the authored terrain in a separate folder and compare it to the current local module. These two commands use the installed SET, model and walkmesh files. They do not run a client or start a server.

```powershell
node scripts/create-dense-server-fixture.mjs --stage
node scripts/verify-dense-terrain.mjs
```

The staged MOD and NWM live under `.cache/alloy-host/denseperf`. Omitting `--stage` writes the normal server fixture, so keep the switch for offline work. The checker compares all interior joins, validates the native tile fields, checks walkable starts and samples the player route. It also reports props above nonwalkable surfaces.

To compare client ground clicks, heights and materials with the server code, run these commands on the staged module in PowerShell 7. The headless script loads A, B and A again from the local files. Each visit checks 94 route positions and 48 creature starts against the movement support provider and three click ray lengths. The Node check requires the same module digest and all 426 samples. It checks WOK heights and materials against the server and reports the largest difference between movement support on the model and the walkmesh. Neither command opens a session.

```powershell
$env:NWNANALOG_CATALOG_TEST_INSTALL = (Resolve-Path '../FullDecomp/NwnRootInstall').Path
$log = '.cache/alloy-host/dense_terrain_inputs_check.log'
& ./godot-client/.tools/Godot_v4.7.2-stable_win64_console.exe --headless --path godot-client --script res://tools/alloy/dense_terrain_inputs_check.gd *> $log
if ($LASTEXITCODE) { throw "See $log" }
node scripts/verify-dense-terrain.mjs --client
```

Alloy worlds retain original MDL collision faces and the movement WOK. Ground selection reads the same indexed walkable faces with exact quarter turns. No Godot terrain uploads, material jobs or per-tile floor colliders are needed there. For the installed Chapter 1 ramp and landing, run `res://tools/alloy/terrain_physics_check.gd` with the same headless command and install variable. Repeat with `-- --model-template=packed` for the second loading mode.

When graphical checks resume, `./alloy-host/verify.ps1 -WindowWorld -StagedDensePerf` explicitly mounts the staged MOD. The launcher checks the reported file digest and stores the log in the staging directory. Plain `-WindowWorld` still selects the existing server module. Neither option changes the live server.

## Native HUD client

The Alloy launch uses `Godot_alloy_ui_win64.exe`. Its build starts from the Core E link receipt and reproduces the accepted executable byte for byte in a private directory. The second link adds fourteen C exports from the existing stb_truetype distribution in `references/xoreos/external/imgui`. CX looks up these names on the main executable. The host embeds the same five DejaVu Sans fonts as CX together with their license. CX owns font baking, layout, the Vulkan atlas, drawing and presentation.

`godot-client/tools/alloy/ensure-alloy.ps1` checks the executable against `gui-runtime.json` and builds a missing copy using `build_gui_runtime.py`. Rebuilding requires the local Win64 Core E toolchain and reconstruction under `godot-client/.cache/core-e-atlas-*`, the accepted link inputs under `godot-client/.cache/rig-parity-dec16`, and the pinned header. A missing dependency or mismatched build fails explicitly.

The native HUD currently covers the party panel, members, action queue, effect bar, stock and customizable quickbars, chat, compass, inventory, spellbook, Quickcast, spell wheel, area map, note editor and routed tooltip text, including comparison columns. CX's window service runs the customizable quickbar with a shared drag grip for the group. The CX setting **Use the CX quickbar** selects the customizable bar. Turning it off restores the installed MDL bar. CX still controls the stock bar’s alignment, black side bars and snap target. Named HUD layouts supply the group’s position. The game’s shortcut preferences control Shift-right-click binding and whether hidden shortcuts work. Edit stock bar keys in **Controls → Stock quickbar key bindings**. For the customizable bar use **Interface → Quickbar → Bind keys on the bar** in CX settings, or edit **CX quickbar keys** in Advanced. The two bars keep separate bindings. Changing bars leaves the other bar’s saved keys alone. The functional check switches through a single bank, three stacked banks, two side by side and back to the saved settings for each visit. The installed quickbar test uses a layered sword, PLT helm and second-hand attachment. The functional trial switches the wizard’s three shortcut pages using Shift and Ctrl input, then hides and restores the quickbar to check native retirement and player-only draws. The session supplies its active single-byte code page and logical panel rectangles. Other panels and overlapping HUD surfaces still need work.

In Alloy mode the action queue uses the installed `pnl_actionqueue`, `ctl_actionqueue` and `gui_icon_1x1l` models. The HUD supplies the active action table's icon names at admission. CX holds the textures and the Current control with the HUD. A replicated queue opens the view. CX handles model attachments, animation, icon replacement, rendering and hit testing. Empty queues release the live icons and queued controls, stop submitting the view and reject its old picks. Transparent window controls pass pointer events to the existing gameplay requests. The host checks the controlled actor, disclosure and widget serial before sending the original action type and group. Only a server update removes the action.

For isolated verification, add `NWNANALOG_ALLOY_ACTION_QUEUE_CHECK=1` to the functional check on 127.0.0.1 port 5135. The rejoined Wizard issues one terrain waypoint, clicks the native control twice before the reply and verifies a single matching cancellation send, withdrawal before arrival and rejection of the retired view. See `visits[1].actionQueueCheck` and `alloyActionQueueSends` in the client and host reports. Run `gui39dc` used the startup-selected Alloy client with four shadow lights and measurement disabled.

Add `NWNANALOG_ALLOY_QUEUED_LIGHT_CHECK=1` to the same action queue trial to exercise two simultaneous self casts. Leave the separate `NWNANALOG_ALLOY_SPELL_ACTION_CHECK` unset because that check spends one of the two prepared Light slots first. Runs `gui39df` and `gui39dg` verified each spell icon hit and the surviving button after the first cast finished. The client records the ordered server groups and native view IDs in `visits[1].actionQueueCheck.lights`.

The effect bar uses the installed `pnl_ig_plr_state` and `ctl_ig_plreffect` models. NWNAnalog supplies the server’s active icon IDs, addition serials and flash flags, the resource names from `effecticons.2da` and localized labels. CX attaches the controls at the model hooks, resolves images, plays the authored `flashing` clip when requested, draws the bar and picks each control. The client checks the current player disclosure and effect serial before sending GUI event 5 with the effect ID. A replacement with the same ID invalidates the old control.

Set `NWNANALOG_ALLOY_EFFECT_CHECK=1` for the isolated functional trial on 127.0.0.1 port 5135. On rejoin the Wizard casts Haste on self. The check requires a placed CX model on the caster, the server’s icon update, CX’s `ief_haste` image and tooltip, a hit on the live button, one matching send and retirement of the bar. The client records `visits[1].effectBarCheck` and the host records `alloyEffectSends`. Haste supplies a steady icon.

Add `NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK=1` to include Mage Armor and wait for Haste to expire naturally. The server withdrew and re-added Haste with a new serial alongside Mage Armor in this trial. The check matches the new controls to those additions, picks both and verifies that the same Mage Armor control remains after Haste expires. It also checks the Mage Armor model on the caster and the release of both temporary casting effects. DensePerf withdrew Haste without asking it to flash.

For a real flashing update, run `./godot-client/tools/alloy/check-associate-inventory.ps1 -EffectIcons`. This selects the existing authored `GodotBuffs1` fixture in a fresh directory and requires free UDP port 5135. The client requests two temporary icons once. The original server withdraws the short effect, re-adds it with the flash flag and later removes it. The check follows the original CX animation, remaining control, native picks and stale views through disconnect. Look for `alloyEffectFixture`, `alloyEffectUpdates` and `effectWireVerified` in the host report. This fixture has its own result and cannot satisfy the DensePerf checks.

### Character sheet window

The in-game character record uses CX’s installed `pnl_chrsht`, attached controls and title in Alloy mode. The gameplay client supplies the displayed character, window position, height and requested page. CX supplies the model bounds, text, poses, drawing and picks. The Character tab now uses the original CX statistics model.

For the isolated functional HUD trial on port 5135, enable `NWNANALOG_ALLOY_SELF_CHECK=1` with a fresh test profile and `NWNANALOG_ALLOY_SHEET_CHECK=1`. A pinned action opens the controlled character’s record. The test checks the native title and attachments, resizes and restores the window, opens Skills and Feats, returns to Character and closes it. Inspect `visits[0].characterSheet`, `alloySheetSends` and `sheetWireVerified` for the active views, stale input rejection and disclosure-scoped requests. The separate Godot fixture’s drag assertions require manual placement.

The Character tab now gives the original statistics model, portrait, shield, ability icons, statistics text and available level-up control to CX. NWNAnalog supplies the received record, localized labels, portrait name and ability adjustments. The installed model supplies the attachment points and portrait UVs. The detail list below the statistics and the Skills and Feats contents still use their original client controls.

The same opt-in test records `visits[0].characterSheet.statistics` and `sheetStatisticsVerified`. It checks all 25 CX text fields, the six attached icon models, the portrait texture, tab retirement and fresh object identities on return. `visits[0].sheetArt` observes both Godot art owners before the pin click. A portrait already cached by the character chooser must remain unchanged with no requests from the record window. The trial character lacks level-up permission, so this run tests the absence of that control.

In an untimed Alloy live check, set `NWNANALOG_ALLOY_ITEM_CHECK=1` alongside `NWNANALOG_ALLOY_FUNCTIONAL_CHECK=1` to add a third connection after the wizard’s entry, travel and rejoin. The installed cleric has two item spells on the first bank. The check requires CX to record Resurrection and Flame Strike in their respective slots and leave the paired weapon and shield without a spell image. It inspects the original inventory and never assigns shortcuts. The regular wizard check also reads three installed UTI resources against the active spell tables to cover an unassigned property, invalid indices, a suppressed potion and both protection sub-spells.

The standalone quickbar receives the base item and ordered active property list, the indices from `iprp_spells.2da` and the icon and sub-spell columns from `spells.2da`. The approved source change is confined to the data access in `QuickbarNative.cs` on the separate CX branch. CX selects, draws and releases the spell background. A hit query carries the coverage at the point being tested. The pointer used for drawing remains the last delivered window event until it leaves the window or focus is lost.

Run the installed tile check with the GUI executable to exercise the 125% HUD, CP1252, map controls, editor and retirement. On an isolated 5135 functional trial, set `NWNANALOG_ALLOY_MEMBER_CHECK=1` to summon and dismiss an associate with the installed Wizard on rejoin. Set `NWNANALOG_ALLOY_HUD_CHECK=1` to open inventory and hover equipped and comparable items, and `NWNANALOG_ALLOY_NOTE_CHECK=1` to edit and cancel a new map note without submitting it.

CX InventoryService owns the player window and a separate read-only window for an associate disclosed by the server. The session supplies the item records and the original repository coordinates. The controlled player stays the same when the associate opens. Alternate requests carry the actual owner, window serial and receipt. Item withdrawal cancels just the affected press or drag. Alloy mode skips construction of both Godot inventory frames and equipment layouts. Other windows, including the merchant, still use the common menu artwork and fonts.

The world, portrait, keyboard, item and quickbar menus share CX's RadialService in Alloy mode. The gameplay owner supplies actual root kinds, targets, action slots, child callbacks and the live character identity. CX owns placement, hits, the nested menus and pins. SelfActions uses the controlled player even on another object's menu. The host validates that player's disclosure again before issuing the selected command. No Godot item or desktop wheel is constructed. SpellbookService owns the book, Quickcast and the spell wheel in Alloy mode. The ordinary Spells panel and server panel 7 requests share the CX book. Use `/settings` to open the CX panel. Under Interface, Spellbook controls the book, Quickcast and the spell wheel. The standalone spellbook starts enabled unless the CX profile turns it off. When it is disabled, the Spells button opens that setting. General’s Enable chat commands switch controls `/qc` and `/srad`. `/settings` remains local with that switch off. No Godot book, spell preparation UI or Quickcast panel is constructed in Alloy mode.

On the isolated 127.0.0.1:5135 functional trial, set `NWNANALOG_ALLOY_SPELLBOOK_CHECK=1` for book, panel access, Quickcast, wheel, keyboard and disable checks. Use a new private trial profile with `general.commands=1` for `/qc` and `/srad`. The check asks CX whether it will handle each command before typing. Leave the regular player profile unchanged. Set `NWNANALOG_ALLOY_SPELL_ACTION_CHECK=1` as well for a real Wizard self-cast on rejoin. This spends one prepared Light. The check locates CX's submitted icon and menu rows, waits for the server to report the exact spent slot, forgets only the spent copy and prepares it again. The restored spell stays spent. The check also examines Light, enters targeting for Summon Creature VII and cancels without casting it. It drags the confirmed known Light onto an empty second-bank slot on the stock and customizable bars, verifies the submitted controls and restores the client-owned layout. The Cleric visit exercises the windows without casting.

For a binding test, add `NWNANALOG_ALLOY_SPELL_KEYS_CHECK=1` with a fresh private CX trial profile as described below for the self-pin test. The Wizard binds Ctrl+F8 using Quickcast’s Settings menu, tries the same shortcut for the spell wheel, cancels the conflict, exercises the binding and clears it with Backspace. The check then sets `/spellbook qckey Ctrl+J` and `/spellbook radkey Ctrl+K` through CX chat and toggles each window through viewport key events. CX parses and saves the bindings. The window supplies the physical key codes and names. The standalone settings panel is also reachable from a Quickcast icon's context menu. Use a private profile with `general.commands=1` for these local command checks. To test saved Off and recovery, also seed `spellbook.enabled=0` and set `NWNANALOG_ALLOY_SPELL_OFF_CHECK=1`. The check uses the live Spells button and the panel’s own master switch.

Nameplate anchor heights in Alloy mode come from CX’s installed model. The host uses ModelDef.Find and DbAnim.RestWorld for HeadConjure and the placeable head_hit hook. A model without that optional node receives the existing gameplay height. A missing or retired model supplies no hook. The live presenter releases the height with the instance and refreshes it on model reload. The standalone CX branch exposes the existing RestWorld method internally after project checkpoint 90c174d. The method body is unchanged.

For isolated input verification, set `NWNANALOG_ALLOY_PLATE_INPUT_CHECK=1` on the untimed 127.0.0.1:5135 functional trial. The check compares actual CX model hooks, disclosure IDs and active damage and portrait data at entry, travel and rejoin. It passes a CX-projected point to the normal world picker, presses and releases Tab through the viewport, and checks that the player portrait blocks hover between area sweeps. The desktop cursor stays in place. With the member check enabled it also requires a single withdrawal for the dismissed summon’s exact lifetime. With `NWNANALOG_ALLOY_CHAT_CHECK=1` and `NWNANALOG_ALLOY_SELF_TELL_CHECK=1`, it also checks the self-Tell receipt before chat formatting. Run `node godot-client/tools/alloy/plate_input_check.mjs` from the project root for original speech and Quick Chat sender packets, installed SSF and TLK data, delayed language and area publication, and removal during same-ID reuse. That test needs the local packet captures under `backups/animations` and the installed game data. Pass the install directory as its first argument to override the default. For offscreen checks use `res://tools/alloy/nameplate_pixels_check.gd` with the installed Wizard and `res://tools/alloy/prop_pixels_check.gd` with the installed chest. These check withdrawal, body rebuild and partial model reload. The programmed c_dummy now has its own CX root and rest hook. The installed Wizard test checks both a pair of queued replacements and a separate unload, which must leave no native model. Pass `-- --model-template=packed` to repeat the staged check with packed actor templates. These are input checks. Godot still draws the names and overhead speech until the standalone CX nameplate service can receive those inputs.

The isolated functional HUD check exercises a backpack right-click, the spell submenu, Escape at each level, and an Examine request and reply for the exact item. It checks the desktop menus before opening the inventory, including a picked placeable and its server reply. The Cleric visit checks three item menus without activating their bindings. Run `res://tools/alloy/menu_input_check.gd` headlessly for the matching, withdrawal and sparse spell-slot cases.

To include the Character Sheet self-pin test, set `NWNANALOG_ALLOY_SELF_CHECK=1` and set `NWNANALOG_ALLOY_SELF_PROFILE` to the absolute path of the new `.cache/alloy-host/trial-profiles/<run>` folder. Use a fresh run name beginning with `alloy-join-functional-gui39` on the isolated 5135 server. The test verifies the path of CX's loaded settings before editing pins, opens the player's record from a placeable and uses CX's Unpin on both tested roots. Other copies of the pin stay in the private trial folder.

To exercise a real henchman, leave UDP 5135 free and run `./godot-client/tools/alloy/check-associate-inventory.ps1`. The check uses the existing GodotQuick3 module in `runtime-logs/native-playability-actions-server/modules`, creates isolated server and client directories, and stops its own server on exit. It opens the player's inventory alone and uses CX cell hits to drag the installed wizard's dagger to an adjacent empty cell and back. The test uses CX's inventory-only pointer entry so the window can stay in the background. It requires both outgoing moves, matching server repository updates and the restored CX hit before requesting the henchman's inventory. It then checks the sword and both backpack pages and closes both owners separately. The report records the moves, page and close packets and resource teardown. DensePerf tests cover player travel and rejoin separately.

## Live DensePerf check

With the local DensePerf server already running on UDP 5123, run this from the repository root.

```powershell
./godot-client/join-native.ps1 -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5123 -ShadowLights 4 -Run alloy-live-check
```

An optional isolated instance uses a separate home and the same installed DensePerf module. Start it explicitly when the usual server should stay untouched.

```powershell
./scripts/dense-performance-server.ps1 -RendererTrial -Action Start
```

Wait for the trial process to bind UDP 5135 and log `Loading Module: DensePerf` in `runtime-logs/dense-performance-renderer-trial/logs/nwengineLog.txt`. Run the live check against that specific instance.

```powershell
./godot-client/join-native.ps1 -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run alloy-isolated-check
```

Use a fresh run name each time. With the functional check unset, the private trial creates its own CX profile with `post.scale=1` and its own video preferences with VSync off. This keeps the rendered scene at the output size. The private launcher and server in a nested worktree accept the same absolute `NWNANALOG_CATALOG_TEST_INSTALL` directory in either mode. The launcher verifies the local server’s executable, endpoint and module. A timed trial leaves the player’s settings alone. Never run it while another game is open.

For gameplay verification, set `$env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK='1'` in the trial shell before launch. This disables host frame profiling and omits periodic GPU and caster measurements from the test log. CX still maintains its internal counters. Functional reports cannot satisfy a timing comparison. The live check requires every presented camera view to have four fresh sun cascades and the requested point-shadow count.

To exercise a CX counter reset after rejoining, also set `$env:NWNANALOG_ALLOY_SHADOW_PERIOD_CHECK='1'`. The functional trial keeps checking the new area's camera until CX completes a reporting period. Inspect `visits[1].shadows.periodResets`, `areaDispatches` and `areaDrawCalls` in the live report. The last two are area totals and must keep increasing across a device reporting boundary. Close the trial shell or unset these variables before a timed comparison.

Stop only a trial you started with `./scripts/dense-performance-server.ps1 -RendererTrial -Action Stop`. The launcher checks the owner, build and module, plus the launch receipt for the trial. It never switches endpoints after a rejection. Login failure leaves the live check incomplete.

To check the menu without joining a server, run the default graphical launcher.

```powershell
./godot-client/join-native.ps1 -LocalOnly -MenuCheck -DetailedProfiling off -Run alloy-startup-check
```

Check `godot-client/reports/alloy-startup-check.json` for Alloy startup, menu readiness and a clean client exit. The accompanying `.native.json` records the shutdown acknowledgement and remaining workers.

Omit `-AlloyLiveCheck` for manual play. Existing shortcuts can still pass `-AlloyRenderer`. The live check prefers a secondary display and can also run on a single monitor. Set `$env:NWNANALOG_ALLOY_DISPLAY_CHECK='1'` for the additional window transition checks. It uses the normal browser, installed wizard and disconnect controls. The session backend passes the active area's tile IDs, SET models, elevations and orientations to Alloy's tile grid. It supplies the current camera every frame. The viewport stays opaque in menus. In each area the loading screen and gameplay input wait for the first aligned Vulkan present from that area. Failures stop the Alloy run.

The terrain check on display 2 at 1280×800 joined twice, placed all 100 tiles and loaded 11 textures on each visit, turned the camera about 21° and retired both scenes. The client-only screen capture showed the HUD over the landscape and a black gap along one riverbank. The live reports under `godot-client/reports` include the frame, draw, retirement and Vulkan counters. Keep the native sources unchanged during a check.

The live object path takes original appearance-table model names and world poses from the session. Each admitted server ID owns one Alloy object and its part tree. Removal, replacement, concealment and retirement revoke the object before the next draw. The DensePerf run published all 80 placeables with 512 resident mesh parts and 19 textures on both visits, then returned to zero published props and released the texture preload references. The chests and braziers are visible. DensePerf has no doors, so door publication remains unverified. The same riverbank gap appears in a stored Godot capture of the rotating tile layout.

## Local lights and movement

The client supplies tile palette colors to `TileBuild.SetTileLights`. Area message 4/5 updates existing cells and the initial colors of cells still loading. NWNAnalog consumes the public CX light change list after presentation so a second write reaches the stock lighting walk. The [ID 40 checks](HANDOFF.md#40--live-tile-lighting-inputs-and-cx-light-consumption) cover installed inputs, retirement and CPU lighting output. A live visual check remains open.

DensePerf assigns both main slots to row zero (black). Its braziers are ordinary props with separate `fx_placeable01` models. The backend places those lights according to the area and object updates, attaches dynamic lights to their owner's original part tree and sets `AuroraLight01` from the two appearance tables. Their installed model defines range and shadow eligibility.

The host schedules Alloy's caster gather, point-light cube bake and receiver binding after the light walk. It uses the original mesh arena and Vulkan programs. The host replaces the stock executable's hook scheduling and guards the active camera and area lifetime. The shadow budget includes Alloy's additional slots for fading lights. The check counts the actual maps bound to receivers and the views, dispatches and draw calls recorded for each visit.

The live path sets Alloy's render scale to 1.0. Two visits at 1280×800 showed 48 active placeable lights and four bound point-shadow maps through each 120-frame camera sample. Both server and client measured a 1.50-unit walk after the ground click, with four maps bound for all 134 presents during that check. An explicit zero-shadow control produced no shadow draw calls. That initial light check predates the live player.

The first captures were too bright. The host now gives Alloy the active NWN ambient and diffuse pair in SceneDb.Lights, the area's original sun vector and the three enhanced falloff settings. DbLights.Walk, AlloyLights.LatchAtten and the original shader compute the result. The matched DensePerf scene on first join, travel and rejoin reported ambient red 0.187, diffuse red 0.730 and lamp scale 0.333. The four point maps remained bound. The change removed much of the washout without changing exposure or shaders. The ground probe can wait for a wandering creature to clear its target before dispatching the same click.

Alloy now runs SunPass and CubePass in frame-graph order with the same staged caster set. The four 2048-pixel sun cascades follow the authored sun or moon shadow flag independently of the point budget. The first frame publishes new scene bounds. Each frame after that had fresh cascades on both visits and through travel. With four point maps the moving sample maintained the full budget for 106 presents. An explicit zero-point-light run kept the four cascades during all 89 walking presents and bound no cubes. Light fades, shadow opacity and point shadow receiver coverage still need work or verification. Compare frame times only with equivalent visible content, quality and four active point-light shadows.

## Area fog and camera follow

The backend supplies the active area sample, original display-space fog colour, signed fog range and camera clip planes. RenderSnapshot.Publish reads the SceneDb fog columns. Alloy can extend the projection for fog measured from a followed player. The host uses that published projection for the view volume and drawing.

The host owns a pinned 164-byte ShaderExposedRuntimeData record, with all 24 members validated against the pinned build table before use. The original DbKeyhole.Runtime writer fills the live camera and player fields. The host releases that record when the camera loses its subject or the area retires. The CPU test covers two different positions, a negative fog start and a detached subject. Other shader inputs including weather and calendar still need implementation.

In alloy-live-b21 the camera followed the active player on first join, area change and rejoin. All three checks agreed with the backend fog range of 29.90 to 45.00 and the black area colour. The authored amount is zero, which still produces a ramp. Alloy extended the far plane to 65.62. This fixture does not verify a coloured haze, sky dome or weather transition.

## Live creatures

For type 1 ProgFX, run `res://tools/alloy/program_texture_check.gd` with the installed catalog and offscreen checks enabled. Use `-- --skins` for the two Wizards, Satyr, Drow, chest and door. Append `--model-template=packed` for packed admission. The check reads actual CX texture IDs after Vulkan submission. It requires a deliberate missing-resource refusal for `no_such_vdu_48` and zero retained texture references at teardown. Both CX runs are included in `verify.ps1 -ModelLifetime`.

The backend retains the original ordered appearance plan before the normal actor is installed. Admission follows the session's instance identity, visibility and removal signals. The host acquires original MDLs and supermodels, grafts the pieces at their named parts, sets dye rows per piece and invokes Alloy's animation playback with the selected NWN clip and signed speed. The session supplies interpolated positions in NWN coordinates. Alloy computes its own joint transforms and shadow geometry.

On two visits the controlled wizard and the admitted crowd appeared, with 48–49 actors depending on replication. In one run the ground click yielded the same 1.50-unit displacement in the server, client and Alloy world transform. The wizard had 80 distinct local joint poses during the moving sample. The check saw walk, run and pause1. Four moving-caster pages were present. The head and body textures use the installed base KEY. Equipment-only material masks, independent attachment animations, partial fades, scripted rescaling, combat effects and target outlines still need validation or work.

## Live interaction and travel

Open `/settings` and choose **Controls → Interact**. CX starts with unbound keys. Assign the general Interact key or a specific action there. Earlier shortcut profiles stay archived.

For a selected transition trigger, both the pointer and the Transition key use CX's `InteractCore.WalkPoint`. The client supplies the controlled character's current position and the unraised outline from the server. The indexed trigger surface keeps its separate picking height. The network session requires the CX point and the movement sequence for the current character. The server decides whether to transfer the party.

For isolated checks, set `NWNANALOG_ALLOY_INTERACT_CHECK=1` alongside the functional and display checks on 127.0.0.1:5135 with a fresh trial profile. Set `interact.enabled=1`, `interact.transitionkey=F7`, `interact.activatablekey=F9` and `interact.cycle=1` in that profile's cx.cfg. The same test with `interact.doorkey=W` exercises a deliberately shared movement binding. A separate run without the W assignment can use the spell-key check to verify the real gameplay warning. To verify a second press on the same queued action, set `interact.cycle=0` and `NWNANALOG_ALLOY_INTERACT_DUPLICATE=1` for a fresh run. In v0.18.6 the second physical F9 cancels the old group and issues a fresh use on the same nearest target with Cycle off. With Cycle on it chooses the other eligible brazier. Both checks require a fresh server widget serial and no action on key echo. To exercise an ordinary creature hover with action camera off, add `NWNANALOG_ALLOY_MOUSE_INPUT_CHECK=1` to the cycling test. Both interactions must keep the crosshair invalid.

The test drives the live viewport. At spawn F7 requests feedback. At the exit the check compares the pointer and F7 walk points at the same player position, then checks the sent waypoint against the CX result. On rejoin F9 cycles through server-disclosed objects. The test checks the original action group, item serial, cancellation and replacement before waiting for withdrawal. The pressed key, area and owner are retired independently. Tab lock and the action camera are tracked separately in the function inventory.

The live check uses CX picking with HUD coverage. The picked placeable must still belong to the same server ID and instance when the normal examine panel displays the server response. The first run examined a Stress brazier. The check then clicked the replicated trigger, traveled from generation 1 to 2 on connection 1 and rejoined the first area on connection 3. Each scene presented 100 tiles, 80 props and 48 actors with four maps through the 120-frame camera sample. After the last disconnect three scenes had retired and the live scene counts were zero. The live check now also verifies target glow.

The backend checks scene membership, disclosure and the current owner before publishing a highlight. It supplies the five active channels, their glow requests and the saved style. CX uses `Highlight.ClaimDecision` and the root’s actual facade to decide outline ownership. `Renderer.Highlight` selects Glow or Outline. The same object can keep its color while changing styles, and CX leaves the spell effect channel on glow. Withdrawal clears the claim and scene membership, including for a static placement that survives a gameplay withdrawal.

`LiveHighlight.cs` supplies area settings and the window clock to `GobGlow.AttachStandalone`. Scene slot 38 supplies `fxpa_dot02`. CX acquires the texture, advances the pulse, draws and releases the texture. The installed door check compares outline pixels against the closed door and a separate ground patch, then checks withdrawal, effect glow and re-admission. The untimed live check changes the hovered placeable from Glow to Outline and back before checking Tab and release.

In alloy-live-b19, the physics picker selected the brazier later examined by the server. The test drives the client's hover mark and Tab policy directly. The secondary-display captures showed glow at the brazier with 21 quads, then 128 selected roots with 4,036 quads and the normal labels. Release cleared both sets. After travel and rejoin the final disconnect left zero highlighted roots, no quads and no resident glow texture. That historical run covered only Glow.

## Original model emitters

The host loads the installed emitter atlases and advances EmitterSim.StepDb with the live frame delta. Alloy simulates the original MDL emitters and runs its own particle colour and velocity passes. The 120-frame secondary preview of plc_i05 also checks for both groups. It uses a fixed 1/60 second step and ended with 12 additive flame and 40 blended smoke particles.

The first live attempt failed on particle birth. The standalone process had no particle record layout. The host now uses CX's build-table reader for the pinned 8193.37-17 particle fields only. It validates all field ranges and overlaps before allocating the pool. The CPU scene test also checks adjacent 120-byte slots through the original typed particle view. Executable detection is unchanged and no engine hooks are installed.

A full live run registered 336 emitters per area and drew 2,420–2,479 GPU particles at the camera checkpoints with no missing textures or lost births. The two continuous brazier sources produced visible flame and smoke. Wind, destruction chunks and triggered effects still need work or verification.

## Live frame measurements

The live check warms the scene and measures 120 idle intervals, a 1.5-unit ground click, a reversible 120-frame orbit and a three-unit return walk with a simultaneous camera sweep. The first walk samples moving intervals. The busy phase samples only simultaneous camera and actor movement. The session writes mean, p95 and p99 wall, publication and draw times in ms under each phase of the first visit. Publication includes direct session updates to Alloy. Draw includes the host animation, recording, waits and presentation. The walk check reads the player pose on each frame.

Divide window_totals by window_presents for averages over each whole phase including any settling frames. Vulkan query pairs arrive late on slot reuse and exclude async compute. Their phase estimates can include work near a boundary. gpu_intervals and gpu_shadow_intervals count positive readings. A missing reading is not a zero-cost frame. GPU and CPU work overlap. The shadow, command and wait costs are subsets. Optional -DetailedProfiling on adds the ordinary client profiler's callback measurements.

First diagnostic run at 1280×800 with four active point maps and four sun cascades. The Godot and Alloy scenes were not equivalent in appearance or exact replicated populations. This is not a matched speed claim.

| Phase | Godot mean / p95 / p99 ms | Alloy mean / p95 / p99 ms |
| --- | --- | --- |
| Idle | 13.61 / 16.71 / 19.20 | 19.17 / 23.31 / 27.89 |
| Walk | 15.22 / 19.98 / 20.47 | 20.69 / 26.70 / 30.45 |
| Orbit | 15.32 / 17.33 / 20.57 | 19.45 / 23.15 / 25.40 |
| Busy | 16.66 / 21.08 / 21.97 | 19.73 / 23.58 / 29.69 |

The first Alloy busy sample spent 1.02 ms publishing and 2.71 ms in Draw. The graphics queue estimate was 3.11 ms per present including 0.13 ms of shadow baking. The remaining client work merits separate profiling. One detailed run exited during the second area teardown with 0xc0000374 after invalid Unicode warnings. The next identical run and the detailed Godot reference exited cleanly. The cause of that intermittent failure remains unconfirmed.

## World presentation ownership

An Alloy world no longer installs the Godot particle stream, individual Godot emitter simulations, the Forward+ point-light budget or the legacy lighting and environment caster passes. Game UI previews are outside this world. A detailed rerun measured no Godot particle callback time while Alloy's flame and smoke remained active. The live check rejects the duplicate particle stream and point budget.

Fresh runs godot-live-b17 and alloy-live-b18 with detailed profiling off both exited successfully. The server replicated 125–127 instances during Godot's combined sweep and 128–129 during Alloy's. Light response, fog, material appearance and entity populations still differ. The dark riverbank gap is visible in both captures from the same camera.

| Phase | Godot mean / p95 / p99 ms | Alloy mean / p95 / p99 ms |
| --- | --- | --- |
| Idle | 15.08 / 18.29 / 19.78 | 15.86 / 20.48 / 23.86 |
| Walk | 15.75 / 18.48 / 21.69 | 20.24 / 25.34 / 28.07 |
| Orbit | 16.19 / 19.45 / 21.05 | 18.79 / 22.45 / 24.49 |
| Busy | 16.61 / 20.77 / 22.20 | 19.41 / 25.24 / 32.34 |

Alloy retained all four point maps and four sun cascades during the 107-present ground click and 159-present busy window. The busy window contained 117 samples with both movements. The estimated graphics-queue cost varied from 3.04 to 3.12 ms per present across the four windows. The detailed client profile identified world motion and pose updates, creature animation and continued asset preparation as significant CPU costs. UI composition, session logic and gameplay still run in Godot.

## Historical DensePerf crowd comparison

A similar instance count can hide very different workloads. For example, one detailed 240-frame window of alloy-live-b22 averaged 15.07 active movement paths. A godot-live-b26 window averaged 0.21 at about the same population. Client motion cost averaged 1.65 and 0.15 ms respectively. Those windows cannot isolate the renderer cost.

For both live checks, the player stands still until at least eight NPCs have active motion paths for 400 ms. Each timed interval records the instance count, active NPC paths excluding the player, and wall time in microseconds. After warmup, every interval meeting the original phase rules stays in the report. Alloy now samples just the controlled actor during the walk. Full residency and shadow checks occur at phase boundaries. The session checksums include the native host, extension, shaders embedded in the assembly, and live test scripts starting with b29.

The comparison tool accepts archived reports from the two clients with the same resolution and four active point maps.

```powershell
node godot-client/tools/alloy/compare_live.cjs godot-client/reports/godot-live-b28.json godot-client/reports/alloy-live-b27.json
```

The comparison groups samples by phase, exact instance count and exact active NPC count. Each group receives the smaller of its two frame counts as weight, distributed equally over every sample on each side. The sum of these weights is the equivalent sample count. Raw measurements remain available even when the two runs have no matching group. This controls two sources of variation. It cannot match character positions, occlusion, caster geometry, material quality, lighting or the work done by an individual moving NPC.

The table uses four runs of each renderer at 1280×800 with profiling off, four point maps and VSync off. The Godot run IDs end in b28, b29, b33 and b34. The Alloy run IDs end in b27, b30, b31 and b35. Two additional Godot connection attempts timed out before admission and contributed no samples. The local aggregate is godot-client/reports/alloy-live-compare-b35.json.

| Phase | Equivalent frames | Godot measured | Alloy measured | Godot mean / p95 / p99 ms | Alloy mean / p95 / p99 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Idle | 206 | 480 | 480 | 14.47 / 18.37 / 22.11 | 19.36 / 23.60 / 28.20 |
| Walk | 28 | 407 | 288 | 14.02 / 17.04 / 20.84 | 19.06 / 22.45 / 24.45 |
| Orbit | 208 | 480 | 480 | 13.96 / 17.13 / 20.63 | 18.37 / 22.21 / 25.42 |
| Busy | 220 | 589 | 487 | 15.38 / 20.15 / 22.80 | 17.62 / 22.22 / 24.38 |

Alloy was slower in all four matched subsets. The walk has very little overlap and its tail estimates are especially uncertain. Across all walking samples before matching, Godot averaged 14.00 ms and Alloy averaged 18.82 ms. The two renderers still differ visibly in lighting, flame brightness and materials. The captures also show a common riverbank gap. These checks measure the current integration and cannot establish the cause of the original movement stalls.

On alloy-live-b31 the whole walk window held four point maps and four sun cascades for 107 presents, with 69 moving intervals. Per moving frame, publication averaged 1.02 ms and the host draw averaged 2.69 ms. The estimated graphics work per present was 3.09 ms, including 0.13 ms of shadow baking. That estimate excludes UI and asynchronous compute. These scopes overlap and cannot be added. The full client still evaluates its existing actor poses, motion, gameplay and assets.

## Decoded data lifetime

The old release queue handed new payloads to workers as soon as 12 were waiting. This bypassed the required two process-frame boundaries 51 times in alloy-live-b21. The shared backend now groups detached data by frame, limits pending worker jobs independently and clears unexpired data on the scene thread at shutdown. The headless native_data_retirement_test.gd exercised 288 payloads with a one-worker limit. The first detailed rerun released 111 deferred payloads after at least two frames, cleared 46 at shutdown, and joined all 79 worker jobs. The live check now verifies the minimum delay, totals and clean drain.

The earlier profiler crash remains unresolved. Three different Unicode surrogate warnings occurred during the first area load in alloy-live-b30. That run completed all phases and exited successfully. The repeat b31 had no Unicode warnings. The release fix corrects a confirmed lifetime issue, while the source of these warnings remains unknown.

## Live actor and map checks

Alloy sessions retain the backend's authored actor poses, gameplay cues, visibility decisions and hit anchors. CX foot placement is checked on the installed ramp and stairs. The footfall check also exercises rain and snow. A headless script at godot-client/tools/alloy/actor_inputs_test.gd checks missing hand and optional anchors, attachment order and wearer scale. The backend now publishes only admitted model inputs. Scale and partial disclosure go to ObjectSlots.ApplyScale and ObjectSlots.Shift on the actor root, including on stationary frames. The isolated --check-scene probe verifies a graft receives the root scale once and follows the absolute fade without changing part alpha or world position.

The live trial ray-picks the lower leg of an active NPC and then its upper body after the same owner has moved at least 0.1 units. Both probes run after timing. In b44 the HUD map button showed 15 of 15 explored tiles before travel, 9 of 9 after travel and 9 of 9 on rejoin. The actor marker and current area matched each time. Alloy presented 15, 9 and 16 frames during those checks. The .map.png files record the UI plane alone. The full idle capture is godot-client/reports/alloy-live-b44.native.alloy.png. The matching Godot viewpoint in godot-live-b34.native.world.png has different NPCs, lighter terrain and less intense flame cores. Both captures show the riverbank gap.

The standalone renderer binds the world camera's pinned shader tables on creation. `DbKeyhole.Write` supplies the player and camera terms. Cancelling a spell clears its own fields and keeps the other shader values bound until camera teardown. The live trial checks the lit program's frame uniform bytes for the original and replacement ground points and for cancellation.

The session supplies the current scoped world timer's millisecond value, the complete area flag word and the accepted NWN area wind vector to the original shader runtime. It clears them with the camera. The b44 trial observed a progressing clock on all three visits. DensePerf used zero flags and calm wind. Only the isolated test exercises high flag bits, a stationary clock and changing nonzero wind. These checks do not establish synchronization with the server down to the millisecond or prove weather effects.

## Duplicate work measurements

Use node godot-client/tools/alloy/compare_live.cjs --alloy-only before.json after.json with additional alternating pairs to compare two Alloy builds. Both inputs must satisfy the same live report, dimensions and point shadow checks. Detailed runs b36 and b37 reported rig time of 3.38 to 3.62 ms before and 2.46 to 2.64 ms after. The leg solver accounted for 0.65–0.76 ms per frame before the change and zero afterward.

The comparison below uses three unprofiled runs per side at 1280×800 with four active point shadows. Runs b30, b31 and b35 preceded the leg and wind change. Runs b38, b39 and b40 followed it and preceded the actor visual and shader clock changes. The offline report is alloy-live-before-after-b40.json. Each row matches instance count and active NPC count.

| Phase | Equivalent frames | Before mean / p95 / p99 ms | After mean / p95 / p99 ms |
| --- | ---: | ---: | ---: |
| Idle | 94 | 18.28 / 22.60 / 27.77 | 17.35 / 21.54 / 22.50 |
| Walk | 46 | 19.37 / 23.50 / 24.94 | 17.43 / 19.87 / 21.13 |
| Orbit | 124 | 18.39 / 23.22 / 24.21 | 16.91 / 19.43 / 22.65 |
| Busy | 83 | 18.85 / 22.71 / 23.45 | 18.30 / 23.80 / 26.49 |

The mean improved in all four samples. Busy p95 and p99 regressed. Limited overlap and different positions make the tails especially uncertain. In a separate match against Godot b29, b33 and b34, Godot still led in every phase. That walk comparison had 58 equivalent frames and means of 14.09 ms for Godot and 17.77 ms for Alloy. The different shared populations explain the different Alloy mean. In b43, a later single walk with the shader clock connected, publication averaged 1.05 ms and host draw averaged 2.70 ms. GPU graphics averaged 3.11 ms across 114 presents including 0.13 ms of shadow work. These overlapping times exclude UI and asynchronous compute from the GPU figure.

## DensePerf comparison after playback and clock changes

The report alloy-live-compare-b50.json uses alternating Alloy b45, b47 and b49 and Godot b46, b48 and b50 at 1280×800 with profiling and VSync off and four active point shadow maps. These runs predate the spell preview check. Each row matches instance and active NPC counts. Equivalent frames indicate the shared sample size per renderer. Positions, illumination and material appearance still differ.

| Phase | Equivalent frames | Godot samples | Alloy samples | Godot mean / p95 / p99 ms | Alloy mean / p95 / p99 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Idle | 102 | 360 | 360 | 13.57 / 15.89 / 19.39 | 17.14 / 19.98 / 21.31 |
| Walk | 69 | 294 | 227 | 14.15 / 17.45 / 23.51 | 17.67 / 20.74 / 22.43 |
| Orbit | 63 | 360 | 360 | 14.60 / 18.89 / 23.27 | 17.88 / 22.25 / 28.52 |
| Busy | 110 | 432 | 378 | 14.92 / 19.37 / 21.85 | 17.34 / 22.18 / 26.13 |

The mean walk gap was 3.52 ms in Godot's favor. The low overlap makes individual tail comparisons uncertain.

## Spell targeting

The active desktop owns spell selection, palette, range, scope and hit validation. In Alloy mode it skips loading the Godot targeting shader. The host supplies the original CX target constants while the current desktop owns the activation. Cancellation clears the tables and releasing the camera detaches them. The host also waits for the matching session, area and world clock before publishing the next scene during travel.

The first preview capture in alloy-live-b51.native.alloy.target.png shows the Horrid Wilting prompt and terrain ring. That run stopped later during the clock transition. After the clock change, b52 and b53 passed travel and rejoin. The b53 test also required the Godot targeting shader to be unloaded. The test enters targeting from a real quickbar binding, picks a ground point, supplies the hover programmatically and cancels. On the current wizard it observed spell 367, radius 6.67, range 20 and a red preview, with inactive constants after cancellation. Casting, other shapes and effects still need verification. The ordinary Godot b54 live check also passed travel and rejoin.

## Independent model playback

In Alloy mode the appearance backend selects PLT rows and item palette resources. CreatureStream retains the accepted model order through attachment filtering. CX owns the part tree and binds the palette to eligible empty UV slots, preserving authored materials. The actor worker skips Godot raster and material preparation. Both installation paths keep geometry for picking and equipment on the gameplay rig with no Godot render layers, material overrides or shadow casting.

ModelRuns and ModelRigs issue accepted PlayAnimation calls to DbAnim using the original piece index, clip, signed speed, flags and start time. Admission seeds in-progress clips once. The binding ends when the combat rig, owner or area changes. Gameplay continues to own the selection, motion, visibility, cues and hit anchors. The native interface still crosses GDExtension and .NET. The backend still builds Godot rigs for gameplay.

The b74 DensePerf run recorded 48 playing actors, 811 models, 25 non-root playback requests and 89 distinct player joint poses during the walk. All 119 walking presents had four point maps and matched the backend player position. All 541 sampled presents passed the pose checks. Travel, disconnect and rejoin passed. The isolated probe checks an add-in overlay and named end. Live combat and appearance parity need further testing.

The headless actor_inputs_test.gd exercises mixed item materials, sparse indices, rejected clips, named ends, stale bindings, rate reversal, restart and stop. In --check-scene the body and a synchronized graft run the same named clip in opposite directions. The test samples the clocks and the actual part positions, checks that the graft loops beyond the body's one-shot and stops it without stopping the body. The graft has a distinct joint because CX also poses matching graft joints from the parent. The three visits of b55 observed 25, 26 and 25 accepted non-root clip requests at the camera checks. These counts include repeated plays and body parts. They do not identify unique equipment items.

The next comparison uses Alloy b55, b57, b59 and Godot b56, b60, b61 at 1280×800 with four active point lights casting shadows, VSync off and detailed profiling off. Godot b58 accepted the area trigger but timed out in travel. The retry passed. The comparison excludes incomplete sessions. The local report is alloy-live-compare-b61.html. Matching weights frames by instance and active NPC counts. FPS is 1,000 divided by the matched mean frame time. Small samples make p95 and p99 estimates especially uncertain.

| Phase | Equivalent frames | Godot FPS | Alloy FPS | Godot mean / p95 / p99 ms | Alloy mean / p95 / p99 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Idle | 142 | 69.1 | 55.7 | 14.46 / 17.58 / 21.00 | 17.94 / 22.57 / 25.12 |
| Walk | 35 | 69.7 | 58.7 | 14.35 / 16.93 / 21.02 | 17.04 / 19.63 / 22.94 |
| Orbit | 124 | 69.2 | 56.9 | 14.45 / 17.82 / 20.72 | 17.58 / 21.23 / 22.69 |
| Busy | 88 | 65.0 | 55.3 | 15.38 / 20.58 / 22.79 | 18.08 / 22.92 / 27.65 |

Across the three Alloy walks, the CPU spent 1.13–1.16 ms per moving frame publishing scene state and 2.68–2.76 ms in the synchronous world draw. GPU graphics averaged 3.11–3.15 ms per present, including 0.13–0.14 ms in the measured shadow pass. These measurements overlap. The GPU times exclude UI and asynchronous compute. The image pair godot-live-b56.native.world.png and alloy-live-b57.native.alloy.png shows differences in grass, fire and terrain contrast. Both images show the same gap at the riverbank. The client and camera agree on the broad layout, but the scene quality and NPC positions still differ.

### Live placement, lighting and motion checks

ObjectStream evaluates NWN placement and the local visual channels at pose publication. The Y-up collision and picking transform comes from the same local rotation. PlaceableLights publishes changed lamps directly, after attached owners become visible and receive their first pose. Removing the owner releases its lamp. World-space area lights have their own lifetime. The presenter no longer recreates actor clips, equipment texture choices, prop transforms or a second set of light plans. Gameplay still uses the existing client rigs and focus-light registry.

The b76–b78 sessions passed all nine DensePerf area visits with four point shadows at 1280 × 800. All 1,729 player pose samples passed, including 390 walking presents with zero position error. CX can reuse a valid grass shadow while the fit is unchanged. The b75 check sampled a zero redraw mask on rejoin. It was excluded. The DensePerf check now requires a valid sampled layer during any wait and a fresh draw within four frames. A mode or density change clears the prior proof.

Godot b79–b81 and Alloy b76–b78 used the same 1,370 shared source files. All moving frames averaged 69.2 FPS in Godot and 64.2 in Alloy. The population match left only 38 equivalent walking frames per side, averaging 72.6 and 63.8 FPS respectively. The Alloy publication step measured 0.83–0.85 ms per moving frame, compared with 1.20–1.25 ms in b64–b66. Run timing, other changes and the changing crowd prevent assigning the full frame-time difference to that step. See the local report in godot-client/reports/alloy-live-compare-b81.html. Combat overlays have isolated coverage only. Water, grass and flame shading still differ, and both clients show a gap at the riverbank.

### Native grass in the live world

The scene backend publishes the current area's SET grass records by NWN surface ID, followed by its tile models and placements. The host owns CAurGrassInfo storage and the pinned tile part list for that area. CX enrolls embedded AABB parts, bakes faces, classifies the Vulkan atlas and records its own scatter, draw, motion and sun shadow work. The Alloy client skips the Godot grass source.

The upstream pin remains unchanged. This host build excludes GrassField.Samplers.cs because its AurTex.Tid lookup calls the original executable's texture methods. HostGrass.cs implements that one lookup in the same partial class through the installed TexRegistry and VkTextures. It passes the resident image to the original CX level-zero readback and classifier. No Godot grass geometry or translated draw list enters the pass.

Full selects CX blades and Fast selects its texture cards. The client density scales the CX preset up to its native limit. CX also applies its own distance limits. The live check exercises Fast, half-density Full, Off and the restored settings after the timing windows. It verifies the selected mode, resident atlas, classified blades, visible patches, cascade request and a successful grass shadow recording in each area. Travel and disconnect invalidate outstanding atlas completions and reset the patch and culling caches. The live coverage here is DensePerf's embedded tile walkmeshes with a single installed atlas. Separate WOK-only tiles, additional atlases and equivalent appearance across both renderers remain unverified.

With Full grass, the three Alloy sessions b64–b66 averaged 51.7 FPS over 211 walking frames. The earlier Godot sessions b56, b60 and b61 averaged 64.5 FPS over 257 walking frames. Matching population and moving NPC counts left 59 equivalent frames per client, at 51.2 and 64.1 FPS respectively. The Alloy walking frame time in that subset was 19.55 ms mean, 23.63 ms p95 and 28.13 ms p99. Godot measured 15.61, 20.42 and 22.78 ms. Sessions used 1280 × 800 and four active point shadows. Foliage, shading and actor positions differ. The samples predate the settings-switch check. In b67, the post-rejoin check observed Fast cards with zero blades, 13,720 near blade records at half density, zero patches and a cleared cascade mask when disabled, then 27,440 near blade records with the original settings. All three visits recorded grass shadows. The per-area mask and shadow latch cleared on disconnect.
