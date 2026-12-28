# Changes after the v0.18.6 pin

The update target remains `d5083fdb8aa0116b9e72f11ae6988de428d88d2f`. The standalone bundle at this review is `c8fa2335b12973ebe507d4131f8d5bd84fb0a57d`. This is an applicability review of each local commit against its immediate parent. The numbers below refer to the existing CX-FUNCTIONS entries. The checks compare source, callers, standalone changes and exports of the built win-x64 `cx_rs.dll`. No unreleased code was applied or run.

## 7070ad33 · Scene tables and lifetime

**Relevant to #39, #41, #45, #60 and #61. Defer to a matching upstream release.** The scene, object, part, camera, light and tile tables now share Rust-owned row identity, dirty and pose clocks, column initialization and piece links. This affects repeated panel creation, actor replacement, travel and stale handle checks. Rows retire at their final generation instead of reusing an old identity. Scene and camera capacities increase to 4,096 each. The original publish path calls `SceneDb.Audit` after taking dirty rows.

`DbTable.cs` now binds `cxrs_scene_table`. The stable DLL exports `cxrs_db_table_new` and lacks that new entry point. The replacement `Col<T>` supports indexed access and the span used in `SceneProbe.cs`. Upstream changes `FreeRange` to take only the first row. No direct project call needs adapting. Both branches touch `DbKeyhole.cs`, `TexRegistry.Load.cs` and `cx_ffi/src/alloy/mod.rs`. Review the actual calls on a future update. Keep initialization, links and clocks in CX. For a future trial the host and VulkanCheck projects also need the new `golden/SceneOracle` embedded resource from `cx_managed.csproj`. Exercise the upstream oracle, row reuse, failed graft and retirement checks with the same managed and native revision.

**Also relevant to #43 and #48.** The `TexRegistry.ContextLost` change clears queued results that identify textures on the departed device. A surviving revision can otherwise accept a dead image. The change belongs in the upstream registry. A future recheck should lose the device between upload completion and filing the result, then confirm a fresh upload and release on the new device.

## 7c29e4ce · Texture ownership and recovery

**Relevant to #39 through #43, #47, #48, #56 and #59. Defer the entire change.** Rust owns the registry slots, device work, palette storage and worker scheduling. CX's `TexRegistry.Tick` files arrivals and asks Rust for due loads. `tex_slots/refused.rs` distinguishes permanent errors, temporarily unreadable stores and allocation pressure. A locked store gets a short fixed wait. Memory refusals back off until the next area resets the wait. `DrawRecipe.Pump` separately retries recipes refused a slot, with `DbTexturesGiven` dirtying their parts. A future update must leave all these decisions in CX.

The stable DLL lacks 53 of the 55 distinct import names in the new `TexRegistry.Native.cs`, including `cxrs_slots_next_again`. Recheck the existing catalog and file bindings at source. For example, synchronous loading and retry now call `ResourcesReady` in `TexRegistry.Device.cs`, which checks only the upstream test source or original resource manager. Carrying the old `TexRegistry.Load.cs` edits alone would miss that dependency. Recheck PLT file access against `PltPalettes` and the new Rust palette owner.

`TextureLifetime.Bridge.cs` and `CatalogTextureProbe.cs` inspect `_gate`, `_reminted`, `_samplerQ`, `_landed` or the old `_tbl` directly. The new storage breaks those observations. Use the future release's native lifetime evidence without consuming queue entries. The detached workers may outlive a session. Exercise the installed catalogs through pressure, a locked store, same-name replacement, a full table, overlapping eviction, area change, outstanding work at release and return to a new session. Include the upstream `TexOracle`, `TexDecodeOracle` and `TexHeapOracle` resources and a separate process-exit test. Session teardown must still retire the real catalog and pending uploads.

## fe8c0377 · Mesh ownership during recording

**Relevant to #13, #14, #19, #34, #36, #37, #39, #41, #45, #56 and #59 through #62. Defer with its Vulkan and Rust changes.** `cx_alloy::arena` owns mesh placement and workers. Rust checks range generations (`slot | generation << 20`, last generation 2,046), discards stale LOD results and retries levels refused space. Dynamic edits also update bounds and the change covers more than 4,096 moving meshes per frame. The new `MeshDef.Copy` clears the arena key so a changed copy cannot find the original through that shortcut.

Stable `MeshArena.ReclaimAtEdge` returns parked placements through `long.MaxValue` after waiting for submitted work. A list still being recorded is outside that wait. The new `VkBackend.Recording` limits `Device.Finished` to submitted work during recording. `MeshArena.Vk.cs` passes that limit to Rust. `Arena::passed` flags a refused completion request for retry without giving back the placement. This is a concrete upstream lifetime risk during travel. No failure is claimed from the current installed runs.

`LiveArea`, `LiveActors`, `LiveProps` and `ServerNuiCheck` can still ask `MeshArena.Draw` about an opaque range. The stable DLL lacks all 50 distinct imports in the new `MeshArena.Native.cs`. Review the standalone bindings in `Native.cs`, the Rust alloy module and Vulkan device with a paired release. Include `golden/ArenaOracle` and the upstream edge and thread checks. Exercise a departure while recording, allocate the next area's meshes before completion, check old draws and stale releases, then verify reclamation on submission completion or device loss. Do not schedule host waits or introduce separate range bookkeeping.

## c235efae · Corrections to the ports

**The risks apply to stable source. Keep the changes out of the pin.** Compared with `d5083fdb`, 56 of the 57 paths were unchanged immediately before this commit. The other path, `RustHost.AlloyTails.cs`, had only a tile fade signature change. The air drift code changed here is separate. The standalone variant touches the two Rust knob panel files, `anim/pose.rs` and `ui/ui_input.rs`. Its key, modifier and pose input changes do not implement the fixes below.

A managed-only update would require missing `cxrs_alloy_post_aux_ready` and `cxrs_alloy_stack_ready` exports. Matching symbol names alone would also miss changes in data layout. The existing `cxrs_sc_map_marker_id_valid` takes bytes and the new one takes UTF-16 units. The air call replaces gust masks with an impulse field and strength. Bloom and post stage bindings also change. `StageFrame` grows from 272 to 304 bytes.

The following are the eighteen changes in upstream order. Relevance to the source does not establish that the standalone session reaches a fault.

| Upstream change | Applicability and verification |
| --- | --- |
| Vulkan list accounting | #41. Held world commands and later UI commands have different timing coverage. A held or asynchronous list can be misreported as a mid-frame submit. Account for that limitation in Phase 3. |
| Splash crown buffer | #38 and #41. Recheck ownership across shader reload and weather shutdown. Stable recreates the buffer on program rebuild. |
| Chat log label | #39. A multibyte character across byte 16 can invalidate the session slice. Check the native log reader separately from incoming chat. |
| Post stage availability and overrides | #41. Exercise temporary pipeline refusal versus permanent failure, final presentation and content overrides reading engine and impulse blocks. CX owns readiness, retries and bindings. |
| Pending attachments | #60 and #62. `pose.rs` changes its queue and flush guard from hook frame to present count. Check withdrawal before a later flush when hooks are idle. A successful same-frame garment update cannot exclude this case. |
| Wave cache | Conditional on CX wave decoding. Copies and frees move outside the shared lock and worker affinity changes. A rendered world gives no audio coverage. |
| Stock panel release | #39. The SDL stock drop can swallow the managed mouse-up. The standalone `HudPointer` calls `RouteRelease` directly. Verify release after dragging through the actual input route. |
| Long settings values | #44. The existing edit length is capped before selection. Verify full selection and replacement when the saved value exceeds the typing limit. |
| UI code page | #39. Recheck tagged colour text and ordinary text against the real bound table. Demand for a lookup changes upstream. Keep the existing code page input. |
| NWSync shard scan | #43 and #59. Reconnect during the initial index scan. The installed catalogs without a mounted NWSync store do not exercise this. |
| Marker IDs | #39. Check non-ASCII server marker IDs at the 64-unit limit when the CX marker service is active. |
| Wind streak births | #38. Check new and surviving streaks in an impulse's calm region. The stable caller supplies samples for existing streaks. |
| Bubble overlap | #39. Native placement changes from left-edge sorting to engine order. Check crossing anchors in input order. |
| Ambient treble | Conditional on the CX mixer. A loop started with neutral treble must follow a later setting change. |
| Mixer clock | Conditional on the CX mixer. Windows switches to a fine clock. Keep mixer timing separate from render frame timing. |
| Water time | #41 and #47. An area held for hours can lose small steps in the single-precision accumulator. Upstream widens the accumulator and retains the shader input format. |
| NUI ties | #56. The fast solver changes pivot order and the infeasible row chosen on resize. Recheck nested layouts with equal optima in both native modes. |
| Waiting resolve | #41. Check stale frame suppression when resolve waits, TAA re-entry, absent bloom and reflection history reset. `VulkanFrame` now consults `PostChainVk.ResolveSat` before marking the scene painted. |

These findings identify upstream risks and future release checks. They supply no authorization to backport behavior or add host corrections, and do not establish live verification for any entry.
