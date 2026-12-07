# Rendering and presentation

The native client builds a Godot world directly from original NWN resources. It resolves the resources selected for the active session, prepares reusable data, creates private placements, and advances their rendering state as server updates arrive. Whole-area GLB conversion belongs to the historical viewer.

Reviewed against source on **December 4, 2026**. This guide describes the implemented pipeline; complete original-client visual and performance parity remains open.

## From resource name to a visible object

| Stage | What happens | Main owners |
| --- | --- | --- |
| Resolve | Select a resource by name/type from the ordered session catalog | [session_catalog.gd](../godot-client/systems/native_data/session_catalog.gd), [resource_catalog.gd](../godot-client/systems/native_data/resource_catalog.gd) |
| Read/decode | Read winning bytes, parse MDL/images/tables, resolve supermodels and texture dependencies | [asset_service.gd](../godot-client/systems/native_data/asset_service.gd) |
| Prepare | Produce data-only model bundles, packed animation keys, palettes, mesh/upload inputs, and dependency identities | [native_data/](../godot-client/systems/native_data/) |
| Publish | Reuse compatible resources/templates and incrementally construct live placements | [resource_pool.gd](../godot-client/systems/native_render/resource_pool.gd), [model_template.gd](../godot-client/systems/native_render/model_template.gd) |
| Animate | Select private playback, apply tracks, dispatch cues, and synchronize attachments/skins | [model_rigs.gd](../godot-client/systems/model_rigs.gd), [combat_animation.gd](../godot-client/systems/combat_animation.gd) |
| Present | Apply appearance, reveal, material controllers, lights, shadows, particles, and postprocessing | [native_render/](../godot-client/systems/native_render/) |
| Retire | Cancel publication, discard stale results, release private instances, and retain only valid shared resources | Area/object/creature streams and their resource pool |

The order matters. A cached model with the right name is insufficient if another HAK or NWSync manifest now supplies that name. A prepared model is also not a live actor: it has no current server identity, position, animation clock, or disclosure lifetime. [Resources and storage](resources.md) explains those identities and cache tiers.

## Worker preparation and scene publication

The asset service maintains bounded pending/running work and delivers completed bundles back to its scene owner. Workers normally operate on data, independent file readers, and RefCounted parsers. They prepare source geometry, texture bytes, palette data, and animation inputs without mutating another placement. Some explicit configurations allow immutable texture preparation through RenderingDevice; that does not transfer ownership of live scene nodes to workers.

Terrain, placeable/door objects, and creatures use separate streams: [area_stream.gd](../godot-client/systems/native_render/area_stream.gd), [object_stream.gd](../godot-client/systems/native_render/object_stream.gd), and [creature_stream.gd](../godot-client/systems/native_render/creature_stream.gd). Their [base schedule](../godot-client/systems/native_render/base_stream_schedule.gd) tracks pending appearance work and avoids repeatedly classifying already installed or inflight objects. Priority, proximity, failures, retries, and removal still influence admission.

Publication is cooperative. Template building and instance cloning can resume over multiple frames, with shared resource-pool accounting limiting work admitted in each pass. The area stream has a nominal 3 ms publication budget; staged entry commitment has its own policy. These are scheduling budgets, not hard frame-time guarantees. An individual mesh creation, material update, shader compilation, upload, or destruction can exceed a slice.

Player-ready admission and complete scenery are separate milestones. The client can become interactive while background appearances finish. A performance report must say whether it measured partial entry, complete world population, or settled play.

## Shared resources and private placements

The resource pool shares compatible native GPU resources by content identity: mesh data, textures, materials where safe, and model templates. Repeated tiles or objects can reuse prepared data without repeating the entire parse/build path. Reuse must include the inputs affecting output, such as texture dependencies, palette selection, render variants, and relevant preparation options.

Each placement still owns its transform, visibility, playback, attachment bindings, interaction identity, and lifetime. A creature changing equipment or appearance can invalidate its private model without changing another creature using the same base resource. Mutable tint, palette, or fade inputs must reach the intended instance; sharing a buffer or material is safe only when publication preserves that ownership.

The distinction also applies to UI. The [item-icon scene service](../godot-client/systems/native_item_icon_scene_service.gd) retains reusable icon scenes and batches changed bindings in a shared viewport. Its rendered preview does not own the server's inventory or authorize an item action.

## Models, rigs, and animation

Original model hierarchy and controller data feed Godot nodes and native render resources. Binary/ASCII models, supermodel inheritance, rigid parts, skinned meshes, equipment attachments, and material controllers have different preparation paths. Preserve original node identity and coordinate/quaternion conventions at conversion boundaries.

Packed clip data and compatible prepared track templates can be shared. Active players, blend state, cue intervals, manual overrides, and skeleton/attachment publication remain private. The normal Core E bundle requests the native rig skin publisher where its ABI is supported; selecting that capability does not move server animation decisions into the renderer.

A frame can contain several related consumers: combat pose selection, local hierarchy evaluation, attachment placement, skin output, effect origins, picking bounds, and shadow geometry. Skipping unchanged work requires an invalidation rule covering every relevant writer. An offscreen actor may still have audible cues, attachments, shadows, or clock progress, so camera visibility alone is not a universal animation stop condition.

The [rig pipeline dossier](rig-pipeline/README.md) follows loading, binding, playback, and pose consumers in more depth. Its measurements describe pinned runs, rather than a fresh timing of every current path.

## Materials, textures, and colour

The renderer interprets original texture/material inputs instead of treating all surfaces as generic Godot materials. The active paths include original alpha behavior, palette textures, environment/reflection inputs, animated texture controllers, water, and stock-style surface colour transfer. Equipment layers and clothing colour choices must remain tied to the actual appearance inputs.

[native-render-configuration.cjs](../godot-client/tools/native-render-configuration.cjs) defines two coordinated profiles:

| Profile | Default composition | Use |
| --- | --- | --- |
| `gameplay` | Enhanced light history, native surface output, CX particle presentation, pooled particle lighting | Ordinary gameplay |
| `legacy` | Godot lighting, individual particle presentation, scene particle lighting | Diagnostic baseline/rollback |

Explicit overrides and saved preferences can change the effective result. The launcher records the resolved profile and settings; the profile name alone does not prove that particles, shadows, or a quality option were enabled during a capture. Tonal postprocessing and gamma are distinct stages, and changing brightness alone cannot establish matching colour/contrast.

## Reveal, visibility, and tile fog

Server disclosure, creature reveal, authored alpha, camera/view eligibility, and tile fog are separate inputs. A reveal transition must preserve legitimate translucency and retire correctly when the entity, model, or area changes. Reusing an object ID cannot revive a previous reveal state.

The native scene-visibility owners and original draw/BSP research cover substantial parts of the pipeline, but full LOS/concealment/vision and draw-collected tile-fog acceptance remain open under [NWN-49](https://linear.app/nwnanalog/issue/NWN-49). An isolated collector or shader parameter does not prove the complete normal route is active.

Earlier black scenery was traced to exhausted instance-uniform capacity; removing inactive tile-fog uniform allocation addressed that specific regression. Preserve the distinction between a material/resource failure and an intended visibility decision. Missing collector evidence is not permission to hide rooms using guessed visibility.

## Lighting, shadows, terrain, and grass

Enhanced lighting separates input collection, finite-light ranking/history, and GPU publication. The normal policy requests the built-in light-input registry on Core E. The gameplay configuration starts with a 32-light selection and one point-shadow light unless preferences or explicit settings change those values. The supported ranges and capability checks live in the configuration/feature registry.

Light selection and shadow drawing are different costs. Original-style shadow paths have capability and admission gates, while Godot point shadows use a scene-wide map budget. A light can affect a surface without owning a shadow map. Reusing an unchanged ranking or lamp/sun publication is valid only while transforms, radius, colour, eligibility, and relevant view/world inputs remain unchanged.

Terrain draw, water, collision, and support-height lookup also have different owners. Recent native work includes compiled grass BSP traversal, resident grass state, calm-wind reuse, and narrowed moving draw planning. Rendered grass is presentation; walkmesh/support queries still decide local movement preview. A correct screenshot does not establish bridge or overlapping-surface collision behavior.

## Particles, effects, and weather

The integrated gameplay profile uses the **CX stream** for compiled particle simulation and batched geometry, coordinated by [particle_stream_group.gd](../godot-client/systems/native_render/particle_stream_group.gd). Original emitter clocks, random draws, attachments, ordering, target/wind state, texture lookup, tint, fog, and collision inputs continue to drive the result.

The native kernel now covers substantially more than its original vertex arithmetic. It contains simulation, record/pose/scene boundaries, geometry/upload support, and other hot-path services. See the [native reference](../godot-client/native/README.md). These paths are distinct from the separate GPUParticles3D replacement effort; old backend tickets cannot be used interchangeably.

Weather combines rain/snow visuals with cover, environment, clock, lightning, and sound concerns. Procedural effects and camera effects have their own scene owners. Family-specific working cases do not close all start/update/stop, attachment, travel, pause, and retirement behavior.

## Travel, cancellation, and validation

Every completion must match its connection, area generation, catalog, and instance lifetime before publication. Retirement cancels queued/staged work, prevents stale callbacks from attaching resources, and releases scene/GPU references through their owners. Shared immutable resources can survive only while their content identity and references remain valid.

For visual acceptance, use the normal entry, full world/effect population, matched camera and graphics settings, and actual screenshots or frame sequences. Check movement, equipment changes, reveal, pause, travel, and cleanup as well as a static view. For performance, follow [the measurement guide](performance.md); headless arithmetic and smaller partial scenes are different evidence scopes.
