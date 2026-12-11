# Rendering and presentation

NWNAnalog reconstructs a live Godot scene from the resources and state available to the current multiplayer session. Resource lookup, model preparation, scene construction, animation, visibility, lighting, and final image processing are separate owners. Understanding their boundaries explains both the visible result and the places where a load or frame can stall.

Source review: **December 8, 2026**. Each section identifies the implementation owners, their inputs and outputs, and the conditions that select a rendering path.

For a browser-friendly walkthrough, read the [rendering wiki](https://dripbilliam.github.io/NWNClientRewrite/rendering.html). [Resources and storage](resources.md) covers disk formats, cache budgets, and durable data in greater depth.

## Reading map

- [Runtime selection and capability gates](#runtime-selection-and-capability-gates)
- [Resource-to-frame data flow](#resource-to-frame-data-flow)
- [Coordinates, model data, and geometry](#coordinates-model-data-and-geometry)
- [Workers and dependency preparation](#workers-and-dependency-preparation)
- [Shared resources and private placements](#shared-resources-and-private-placements)
- [Streaming, staging, and publication budgets](#streaming-staging-and-publication-budgets)
- [Terrain, objects, creatures, and readiness](#terrain-objects-creatures-and-readiness)
- [Rigs, playback, attachments, and skins](#rigs-playback-attachments-and-skins)
- [Textures, palettes, and animated sampling](#textures-palettes-and-animated-sampling)
- [Material selection and shader variants](#material-selection-and-shader-variants)
- [Transparency, draw order, and framebuffer dependencies](#transparency-draw-order-and-framebuffer-dependencies)
- [Lighting, shadows, visibility, water, and grass](#lighting-inputs-selection-and-publication)
- [Particles, effects, sky, and weather](#particle-simulation-and-drawing)
- [Compositor stages, colour, and image processing](#compositor-ownership-and-order)
- [Retirement, diagnosis, and source map](#travel-cancellation-and-retirement)

## Runtime selection and capability gates

The normal frontend uses Godot Forward+ and a selected custom engine/native-library bundle. [native-render-configuration.cjs](../godot-client/tools/native-render-configuration.cjs) resolves the coordinated rendering profile; [native-performance-runtime.cjs](../godot-client/tools/native-performance-runtime.cjs) verifies the accepted Core E executable and movement DLL.

| Selection | Behavior | Runtime inputs |
| --- | --- | --- |
| Gameplay profile | Enhanced lighting history, native surface output, compiled batched particle presentation, pooled particle lighting | Saved effects/quality preferences, actual admitted scene, supported engine methods |
| Legacy profile | Godot lighting, individual particle presentation, scene particle lighting | Explicit profile selection and saved graphics settings |
| Core E runtime | Exact accepted engine/DLL pair and its selected native services | Actual capabilities and current-source/runtime compatibility |
| Standard runtime | Separately prepared patched engine route | Engine capability probes and compatible native libraries |
| Loading/draw selections | Ordinary, packed, streamed, or supported grouping/publication choices | Actual registry selection and per-surface eligibility |

Selection proceeds through three checks. The launcher parses the requested flags, the runtime probes the required classes/methods and ABI versions, and each consumer checks its material or scene inputs. Startup reports record the request and capabilities; world/view reports record the selected consumer path and rejection reason.

Saved particle visibility, collision, shadows, shader quality, anisotropy, and postprocessing settings also affect the frame. Capture those values with the startup/native reports when reproducing a result. The [generated flag reference](../godot-client/CLIENT-FLAGS.md) lists supported selections and their owners.

Shader-dependent paths hash the **winning installed resource bytes**. If an override changes a required shader or include, the consumer reports an unsupported profile and declines that source-specific path.

## Resource-to-frame data flow

The rendering pipeline begins before there is any visible geometry.

```mermaid
flowchart TD
    Sources[Owned install and admitted server content] --> Catalog[Ordered session catalog]
    Received[Accepted server state] --> Desired[Current desired appearances and poses]
    Catalog --> Workers[Read, decode, resolve dependencies]
    Workers <--> Cache[Valid raw and prepared data]
    Workers --> Pool[Shared render resources and templates]
    Desired --> Streams[Terrain, object, and creature streams]
    Pool --> Streams
    Streams --> Instances[Private live placements]
    Instances --> Pose[Motion, rigs, attachments, visibility]
    Pose --> View[View collection, lighting, and draw inputs]
    View --> Render[Scene drawing and compositor effects]
    Render --> Image[Final world image]
    UI[Native interface and private preview views] --> Screen[Presented screen]
    Image --> Screen
```

A resource request contains a name and numeric type. The session catalog chooses the winning layer under active base/module/HAK/override/Workshop/NWSync rules. Workers read that provider's bytes and prepare dependencies. A prepared bundle then supplies reusable resources and the data needed to construct placements.

Received state updates the desired appearance signature and pose. On completion, the world compares the job's signature and lifetime with the current request. A mismatch discards the result and leaves the current request queued for preparation.

The handoff between stages is:

| Stage | Output | Consumer |
| --- | --- | --- |
| Catalog | Winning provider/index binding | Asset jobs read the selected archive or loose-file payload |
| Worker | Parsed/prepared data and dependency identities | Resource pool builds or reuses meshes, textures, materials, and templates |
| Resource pool | Compatible render resources and templates | Streams construct placements with private transforms and playback |
| Stream construction | Staged placement or actor | World adoption checks the current desired signature and lifetime |
| World adoption | Placement bound to current identity and received state | Motion, animation, visibility, and view collection update the instance |
| Render submission | Draw inputs for the current view | RenderingDevice and the compositor produce the world image |

The native pipeline reads original model resources directly and retains their hierarchy and ownership through preparation and placement. Later appearance, pose, and material updates target those retained owners.

## Coordinates, model data, and geometry

Original and Godot coordinate spaces meet at explicit conversion boundaries. The ordinary native-to-engine position convention maps original `(x, y, z)` into Godot `(x, z, -y)`. Quaternion conversion preserves the original component order and float operations before constructing the engine rotation.

Positions, direction vectors, normals, transforms, winding, and bounds need consistent treatment. A model can appear approximately correct while its normal mapping, mirrored culling, attachment orientation, collision, or shadow volume is wrong. The mapped-material preparation code retains source-index provenance and supplies the tangent/normal channels expected by its shader route.

Binary and ASCII model preparation preserves hierarchy, node names, rigid mesh data, skins, animation controllers, supermodel dependencies, attachment hooks, lights, emitters, and render metadata. Visible meshes, collision, picking, and shadow preparation consume the channels and topology required by their respective algorithms.

A tileset placement also has area position/orientation and authored tile identity. Grouped drawing retains the source tile identity for fog, lighting, support, and view collection. [Terrain support and movement](gameplay.md#movement-and-reconciliation) therefore remain separate from drawing.

## Workers and dependency preparation

[asset_service.gd](../godot-client/systems/native_data/asset_service.gd) maintains bounded pending/running jobs. Catalog forks provide immutable lookup state and independent payload handles, avoiding shared file-seek positions. Jobs decode original formats and resolve the model's actual dependencies, including inherited model data, texture/TXI inputs, palettes, and output-specific preparation.

Preparation produces mesh arrays, expanded or packed animation inputs, skin metadata, raster/mipmap data, and model recipes. Scene owners consume these packets and construct or update live nodes on the main thread.

The ordinary worker contract uses data, file access, and RefCounted parsers. Explicit immutable texture-preparation routes have additional RenderingDevice checks. [raster_upload_preparation.gd](../godot-client/systems/native_data/raster_upload_preparation.gd) validates dimensions, format, mip layout, byte counts, and retained source bytes before accepting a prepared packet. Such a packet may avoid repeated CPU image work, while final ownership/publication still follows the supported rendering boundary.

Cache keys include the winning resource binding and the dependencies used to produce the output: model, textures, palettes, inherited data, decoder, and output variant. Raw-byte hits skip source reads; decoded/prework hits skip parsing or expansion; mesh/GPU-resource hits skip compatible construction or upload. Record the hit tier when measuring loading.

## Shared resources and private placements

[resource_pool.gd](../godot-client/systems/native_render/resource_pool.gd) retains compatible GPU resources and model templates by content/output identity. Repeated tiles and objects can reuse textures, mesh data, and construction templates. Compatible animation data and prepared track templates can also be reused.

Private placements retain their transform, object identity, current appearance, local hierarchy, visibility, playback, skin output, and attachment bindings. Two creatures can share a base model without sharing their gait, equipment state, tint edits, or cue interval. Replacing one model must leave another valid consumer intact.

Materials and palettes share immutable inputs while retaining appearance-specific overrides. Published mutable buffers remain stable for their consumers' lifetime. Cache reuse checks palette dependencies and applies the requesting actor's overrides.

UI previews use the same resource-sharing pattern. The [item-icon scene service](../godot-client/systems/native_item_icon_scene_service.gd) can retain compatible scenes and batch changed bindings into a shared viewport. Inventory actions remain in the server-inventory owner. Each private icon/character viewport supplies its own camera and image-processing configuration.

## Streaming, staging, and publication budgets

The world separates the **desired appearance**, **inflight preparation**, **staged instance**, and **installed instance**. [base_stream_schedule.gd](../godot-client/systems/native_render/base_stream_schedule.gd) keeps sparse pending metadata updated at receive/removal boundaries. It sorts by the current priority origin when inputs change and filters installed, inflight, obsolete, or exact-failed work.

```mermaid
flowchart LR
    Desired[Desired ID and appearance signature] --> Queue[Queued preparation]
    Queue --> Prepared[Prepared data]
    Prepared --> Staged[Incremental construction]
    Staged --> Adopted[Adopted into current world]
    Adopted --> Retiring[Retiring]
    Queue --> Guard{Identity still current?}
    Staged --> Guard
    Guard -->|No| Discard[Discard stale private work]
```

Template building, cloning, raster completion, and world adoption cooperate through shared pool accounting. The controlled character has priority in adoption; background work still obeys admission, ordering, retry, and lifetime policy. Before adoption, the world rechecks the result's appearance signature against the latest desired row.

The scheduling policy is more nuanced than a fixed 3 ms limit:

- The pool's ordinary publication budget is **3,000 microseconds**.
- Entry publication can use a separate allowance, defaulting to **15,000 microseconds** in the current pool configuration.
- Known background scenery can receive an expanded allowance up to that loading budget. Its allowance/capacity tapers as the pending population falls, using a 32-object ramp in this implementation.
- Time budgets and count limits are separate. Ordinary constants include 16 publication units, 64 completion units, and eight world adoptions; loading can admit larger configured capacities.
- New-area commitment has a separate staging budget from asset completion and draw publication.

The budget is checked between work units. An individual driver call, shader compilation, upload, synchronous conversion, or recursive destruction can overrun the remaining slice. The 15 ms loading allowance trades frame time for preparation throughput. Reports should record the phase, effective allowance, units completed, and longest work unit.

## Terrain, objects, creatures, and readiness

The main streams are [area_stream.gd](../godot-client/systems/native_render/area_stream.gd), [object_stream.gd](../godot-client/systems/native_render/object_stream.gd), and [creature_stream.gd](../godot-client/systems/native_render/creature_stream.gd). Terrain definitions expand tileset placements; object/creature streams resolve received appearance and model/equipment inputs. Borders and sky have additional owners.

World adoption compares the completed row's identity with the current desired signature, retires obsolete results, binds the new instance, and synchronizes its current pose/combat state. Removing an entity, changing its equipment, or moving to another area can invalidate work at any of those stages.

Readiness has two milestones: **player-ready** and **world-complete**. Required terrain/collision and the controlled character may be ready while distant objects, creatures, textures, shadows, or effects are still pending. Scenery population accounting distinguishes resolved instances, intentionally hidden results, failures, and unknown/unresolved entries. Measure entry time and background-completion time separately.

Population reports retain separate counters for resolved instances, rejected decorative textures, unsupported models, failed appearances, and intentionally hidden objects. Use these counters to check scene completeness before comparing frame times.

## Rigs, playback, attachments, and skins

[model_rigs.gd](../godot-client/systems/model_rigs.gd) bridges prepared animation data to private playback. [combat_animation.gd](../godot-client/systems/combat_animation.gd) and native combat-presentation owners supply the relevant action/base-animation decisions. These owners select playback from received action state and the current model.

A useful breakdown is:

1. Resolve the selected clip and inherited data for the current model hierarchy.
2. Materialize or reuse compatible track data.
3. Advance the private playback owner and blend/evaluate the required channels.
4. Restore or apply manual fields and overrides under their own ownership.
5. Emit cues for the traversed interval, carrying the playback serial/model identity.
6. Synchronize attached equipment/effects and publish skin poses where needed.
7. Expose resulting transforms/bounds to other current consumers.

Prepared clip data is shared. Each actor owns playback position, blend state, events, and output transforms. Event delivery follows the traversed time interval, including loop wrap and reverse traversal, and carries the playback serial through clip replacement. Repeated cue names remain valid events.

The accepted Core E bundle requests native skin publication where the ABI is supported. The publisher writes skin pose output; rigid hierarchy and attachment updates retain their own consumers. Engine AnimationPlayer paths and other admitted playback owners can coexist.

Offscreen rigs can supply attachment origins, shadows, bounds, audio cues, effect events, and clock progress. Evaluation can be suspended when those consumers and the playback state permit it. The [rig pipeline dossier](rig-pipeline/README.md) follows load/bind, controllers, and pose consumers with historical measurement scope.

## Textures, palettes, and animated sampling

Texture preparation distinguishes the source representation, decoded image data, sampler policy, and live texture handle. Compressed formats and mip chains retain format-specific byte counts. CPU preparation decompresses or generates mipmaps where supported. Texture publication then uploads the prepared image through the selected rendering path.

Anisotropy is a viewport/sampler policy in [native_texture_anisotropy.gd](../godot-client/systems/native_render/native_texture_anisotropy.gd). Eligible world and particle consumers receive the selected level. Some authored resources explicitly exclude anisotropic sampling, so applying one filter to every texture would change semantics.

Palette textures have a different identity from ordinary RGBA images. Source pixels encode a palette entry and material category; the appearance supplies selected palette rows. [native_plt_shader.gd](../godot-client/systems/native_render/native_plt_shader.gd) has a device-gated conversion path using an indexed image, palette bank, row-selection constants, and generated output/mips. Consumers select this path through device and preparation checks, and key its output by appearance and palette dependencies.

Animated texture owners keep stable material bindings:

- [native_texture_frame_view.gd](../godot-client/systems/native_render/native_texture_frame_view.gd) retains frame resources behind a stable texture proxy. Advancing a supported cycle selects a retained frame through the proxy.
- [native_texture_arturo_view.gd](../godot-client/systems/native_render/native_texture_arturo_view.gd) retains a stable sampler/base and registers a generation-bound controller with the engine. The engine selects the sampled version at draw time, allowing different draws in one list to use different controller state.
- Retirement removes generation-bound registrations while keeping the underlying resource alive for its legitimate consumers.

Test texture controllers over several frames and include palette/appearance changes to exercise proxy updates and output reuse.

## Material selection and shader variants

[native_model_material.gd](../godot-client/systems/native_render/native_model_material.gd) is a ShaderMaterial facade that composes supported original material behavior. Its inputs include diffuse/emissive colour, textures/filtering, transparency/scissor, ambient data, surface-output mode, reflections, garment policy, quality route, tile fog, target preview, and terrain cutaway integration.

The material builds a key for the **final combination** and reuses a compatible Shader. Configuration suppresses intermediate variants while setters are populated: compiling every transient combination would spend time on shaders that are never drawn.

| Material concern | Why it changes the route |
| --- | --- |
| Opaque, cutout, or blended alpha | Depth writes, discard, transparency sorting, shadow/AO eligibility |
| Quality/vertex/mapped path | Lighting equations, required vertex channels, source-profile support |
| Reflection/environment input | Map dimensionality, authored mask, companion identity, sampler policy |
| Clothing/palette policy | Layer blend and appearance-dependent colour/material behavior |
| Surface output and world fog | Expected colour transfer and frame-scoped environment inputs |
| Tile fog/cutaway/target projection | Additional per-placement or scene inputs and depth constraints |
| Two-sided or mirrored geometry | Culling, basis, winding, and eligibility for specialized drawing |

Original mapped-material support is conditional. [native_stock_normal_draw.gd](../godot-client/systems/native_render/native_stock_normal_draw.gd) verifies winning shader/include hashes and texture dependencies, then supplies source-derived tangent/normal channels. Its geometry preparation and shader translation use the verified source program's tangent, normal, and texture conventions.

Shader reuse is also subject to provenance. [native_material_contract.gd](../godot-client/systems/native_render/native_material_contract.gd) registers supported generated programs and checks their properties for specialized consumers. Unknown or mutated shaders leave the specialized path and use the ordinary renderer.

The **low-quality material lighting route** selects early lighting for eligible material consumers. Normal gameplay always uses Enhanced Lighting; Game Options and the Low/Good/Best presets cannot disable it, and the old saved `graphics.lighting.enhanced` preference is ignored. The launcher's explicit `legacy` **render profile** remains available for historical tests and rollback, selecting the broader lighting and particle configuration. [native_stock_legacy_lighting_runtime.gd](../godot-client/systems/native_render/native_stock_legacy_lighting_runtime.gd) retains source/capability-gated non-enhanced lighting support for dedicated fixtures.

## Transparency, draw order, and framebuffer dependencies

The world contains opaque geometry, alpha-scissored cutouts, ordinary blended surfaces, additive effects, framebuffer-sampling materials, and water. Their draw phases account for blend mode, depth behavior, and framebuffer dependencies.

[native_stock_draw_phase.gd](../godot-client/systems/native_render/native_stock_draw_phase.gd) translates supported material/framebuffer routes into draw phases. Stock bucket numbers and custom engine transport phase numbers are separate namespaces. Use the named bucket/phase mapping when tracing early-screen, late-water, and additive draws.

Framebuffer-dependent effects care **when** scene colour/depth was captured. Sampling a copy that already contains the water being drawn can produce feedback; sampling a copy from before required opaque contributors can omit objects from the reflection/distortion. Capture timing determines which objects appear in the sampled image.

Optional ordered routes carry view/world/frame evidence and withdraw admission when their complete input scope is unavailable. The ordinary renderer remains available for unsupported surfaces. A material's presence in an ordered list is distinct from a render acknowledgment proving that list was actually consumed.

## Lighting inputs, selection, and publication

[focus_lighting.gd](../godot-client/systems/native_render/focus_lighting.gd) gathers current light inputs, applies supported selection/history rules, and publishes admitted light state. Input registration, ranking, fade/history, light slots, shadow admission, and final colour transfer are related but separate operations.

The gameplay configuration starts with a **32-light maximum** and **one point-shadow light**, unless preferences or explicit selections change them. The limits apply to admitted shading lights and point-shadow lights respectively. A light can affect shading without owning a shadow map.

The built-in registry and typed/native readers reduce repeated script collection where supported. They still require current membership, transform/radius/colour inputs, owner lifetime, and relevant scene/view identity. Stable inputs can reuse decisions; changing the camera, area, light radius, visibility, or effect attachment can invalidate a prior result.

Area ambient/diffuse data, sun direction, time/fade state, finite lights, and material response arrive at different boundaries. The light palette and surface-state carriers publish GPU inputs to compatible materials. Palette publication preserves the bytes sampled by each current draw.

The final contrast/midpoint stage also consumes admitted lighting. [native_postprocess.gd](../godot-client/systems/native_render/native_postprocess.gd) captures that frame state and avoids repeating the same admitted-light calculation per screen pixel. Setup waits until the current world, area, camera, and fade/history inputs are available.

## Shadow systems and their gates

Several shadow mechanisms coexist:

| Route | Inputs/owner | Boundary |
| --- | --- | --- |
| Godot point/directional shadows | Admitted engine lights and scene casters | Engine atlas/map budget and configured caster eligibility |
| Compiled particle shadow sampling | Current particle scene inputs and available shadow textures | Current depth textures, transforms, and particle draw settings |
| Original-style ordered shadow path | Retained authored topology, area light/clock, BSP/view scope | Engine/renderer ABI, complete topology, current world/camera, and ordering evidence |
| Creature/placeable shadow presentation | Actor/object-specific received and prepared inputs | Private lifetime and route-specific eligibility |

[stock_shadow_session_view.gd](../godot-client/systems/native_render/stock_shadow_session_view.gd) binds world, area, light clock, retained parts, and current view. It checks the required Forward+/Vulkan/native boundary. Incomplete tile/border topology, mismatched placements, or stale generation rejects the specialized view.

Shadow geometry, visible geometry, and picking geometry may share original source information while retaining different output constraints. Validate caster topology and shadow silhouettes with shadows enabled, and retain the same settings during performance comparisons.

## Visibility, alpha, fog, and cutaway

There are several independent questions:

1. Did the server disclose the object/state to this client?
2. Does the current entity/model lifetime permit presentation?
3. What reveal/fade opacity applies to that owner?
4. What authored alpha/translucency belongs to the material?
5. Is the geometry admitted to the current camera's draw collection?
6. What area/tile fog modifies the admitted draw?
7. Does a camera cutaway change the relevant terrain/surface draw?

[native_scene_visibility_runtime.gd](../godot-client/systems/native_render/native_scene_visibility_runtime.gd) adapts received/lifecycle boundaries to private native visibility state. [native_scene_visibility.gd](../godot-client/systems/native_render/native_scene_visibility.gd) and the actor-alpha owners keep reveal/disclosure state distinct from authored opacity. Multiplying two unrelated fade handoffs can make an otherwise correct model too dark; replacing a model must preserve only the intended current fade.

Tile fog stores per-tile draw factors; minimap exploration has a separate state owner. [native_tile_fog.gd](../godot-client/systems/native_render/native_tile_fog.gd) accepts explicit area/draw scope and collected tile IDs. It retains per-tile factors and publishes them to supported material/batch owners using the supplied collection. Its fog packet adjusts colour and range using the retained factor and original float operations.

BSP/view collection supplies draw order, fog, cutaway, shadows, and grass through consumer-specific inputs. To diagnose a missing surface, trace its resource/preparation result, material state, visibility lifetime, and current view collection.

One large-area black-surface regression exhausted instance-uniform capacity. Allocating tile-fog uniforms only for active consumers resolved that failure.

## Camera projection, LOD, and interaction views

[camera_fov_projection.gd](../godot-client/systems/native_render/camera_fov_projection.gd) uses a vertical field of view and Godot `KEEP_HEIGHT`. Its baseline is 45 degrees, with validated preference bounds. For aspect ratio `a`, horizontal extent follows `2 * atan(tan(vertical / 2) * a)`. Keeping vertical projection constant is important when comparing ultrawide and ordinary views.

The active camera, viewport, projection, view transform, render-target size, and sample count are part of many rendering contracts. A camera change can invalidate a water copy, fog/view certificate, shadow fit, or postprocess input while the world remains active.

Model LOD is another independent mechanism. [native_model_lod_instance.gd](../godot-client/systems/native_render/native_model_lod_instance.gd) uses authored bounds, view admission, distance/scale preferences, and available tier trees. Tier selection can update the visible representation while bound/caster state follows its own required timing. LOD tests cover tier transitions, updated bounds, attachments, and shadow consumers.

Picking, hover, selection highlights, and target previews can use original bounds or specialized geometry. Action dispatch checks the current target and server-controlled eligibility. Private preview/icon cameras are separate views and need their own resources/output policy.

## Static drawing and batching

Optional instancing/merging paths change how compatible surfaces draw while retaining original gameplay/tile ownership. Each grouping path checks surface, material, transform, and ownership compatibility before enrollment.

[static_scenery_batches.gd](../godot-client/systems/native_render/static_scenery_batches.gd), for example, rejects dynamic model families, skins/blend shapes, scripted meshes, overlays, unsupported transparency/sorting, dynamic tile fog, unknown shader contracts, and mirrored/sheared/singular transforms. Supported members retain compatible material and draw properties.

A batch needs more than matching texture names. It must preserve per-placement transforms, render layers, shadow behavior, material equations, fog/lighting inputs, culling bounds, and withdrawal on source mutation. Rebuilding groups is also work and can move cost from draw submission into publication.

Draw grouping, merged geometry, source/prework caches, and custom native draw-cache paths solve different problems. They must be selected and measured independently. Compare enrolled/rejected surface counts and scene population alongside draw-call and frame-time measurements.

## Water and scene-copy lifetime

[native_stock_water_source.gd](../godot-client/systems/native_render/native_stock_water_source.gd) validates the winning water program/include dependencies and material route. [native_stock_water_view.gd](../godot-client/systems/native_render/native_stock_water_view.gd) owns the current world's admitted water parts, material publication, view scope, and frame inputs.

Water can depend on a companion environment/cube map, material framebuffer mode, current light state, world time, wind, camera, and scene colour/depth. The water view binds these inputs when preparing the current draw.

The supported pre-water copy route uses [stock_water_copy_effect.gd](../godot-client/systems/native_render/stock_water_copy_effect.gd) and [stock_water_copy_offer.gd](../godot-client/systems/native_render/stock_water_copy_offer.gd). It checks the custom callback boundary, current world/generation/camera, viewport/sample compatibility, expected frame, and draw/copy acknowledgment. A frame or view mismatch invalidates the copy offer.

Ordered water can also interact with ambient occlusion and late transparent drawing. A correct capture boundary has to include exactly the relevant earlier contributors, and reuse is valid only while its proof matches. Resizing, changing MSAA, switching camera, retiring the world, or replacing admitted parts can invalidate the copy/effect resources.

## Ambient occlusion and complete-scene evidence

[native_stock_ambient_occlusion.gd](../godot-client/systems/native_render/native_stock_ambient_occlusion.gd) provides source- and device-gated ambient-occlusion routes, including managed engine support and a separate verified raw attachment route. Each route specifies its required depth attachment and sample layout.

Depth sampling includes attachment format, sample layout, camera projection, and the original reduction convention. The reduction reads a specified multisample depth sample using the original sampling convention. The implementation carries explicit sample/target information and rebuilds resources when that view changes.

The ordered scene certificate in [stock_ao_opaque_frame.gd](../godot-client/systems/native_render/stock_ao_opaque_frame.gd) combines terrain, ordinary placeable, opaque actor, grass, and water evidence. It checks complete current population and rejects unsupported contributors or stale frame/world/view state. A terrain-only fixture exercises the terrain contribution; a populated test also exercises placeable, actor, grass, and water inputs.

AO diagnostics record capability availability, scene population, the submitted frame/view, and draw acknowledgment. Use those fields to locate a failure before comparing the final image.

## Grass, sky, and weather

Grass has its own source extraction, atlas/geometry preparation, view collection, wind/light publication, and draw receiver. [native_grass_world.gd](../godot-client/systems/native_render/native_grass_world.gd) ties its source to a world, area, terrain generation, and terrain owner. The source records completion separately from its grass bins. An empty completed source marks a grass-free area; pending atlas or tile work keeps the source incomplete.

Compiled BSP traversal, retained bins, unchanged upload reuse, and calm-wind reuse reduce repeated work without changing the authored distribution or legitimate view/lighting inputs. Current camera, terrain, wind, or material changes can invalidate a retained draw.

[sky_world.gd](../godot-client/systems/native_render/sky_world.gd) selects original SkyBoxes table rows and dawn/day/dusk/night models through native assets. It stages requested phase models and rejects stale request revisions. Area/environment state advances the active phases and their presentation.

Precipitation combines density/kind, fall direction, wind, interior/cover state, camera focus, texture/model inputs, and particle visibility preferences. The batched particle owner prepares directional cover information. Lightning, weather audio, and weather timers have additional consumers and tests. Sky/weather/effects can also affect whether an optional complete-scene route is eligible.

## Particle simulation and drawing

The gameplay composition uses a compiled particle stream coordinated by [particle_stream_group.gd](../godot-client/systems/native_render/particle_stream_group.gd). Native simulation/presentation and a render effect cooperate, while individual/other supported routes remain separate selections.

An emitter's behavior includes original timing, random draws, creation/update/death rules, attachment pose, target motion, wind, collision/bounce, colour/size/alpha, texture/atlas state, and transparency ordering. Moving arithmetic into native code or batching quads must preserve those inputs and their lifetime.

A practical breakdown is:

| Work | Responsibility |
| --- | --- |
| Registration | Bind the emitter/model lifetime, supported setup, scene inputs, and native record |
| Frame capture | Sample current clocks, attachment/target/view/light inputs through supported boundaries |
| Simulation | Advance eligible particles with required RNG/update/collision semantics |
| Geometry | Produce quad/line/other supported output and packed per-particle data |
| Draw preparation | Preserve material/texture/sort groups and relevant visibility/shadow inputs |
| Compositor draw | Render the admitted stream at the camera effect boundary |
| Retirement | Remove membership, pending controls, native records, and render resources safely |

The world owner tracks pending registrations/removals and defers closing if a step is running. Transform-dependent visibility and moving shadow inputs can be refreshed at `frame_pre_draw`, after scene transforms have flushed. The early simulation step and late view/transform refresh serve separate dependencies.

Soft-particle depth sampling, point/directional shadow inputs, pooled lighting, and weather are device/route-specific additions. Check the selected route and emitter registration when tracing these features. The native library owns arithmetic, stateful records, scene/pose bindings, and render services.

[particle_visibility.gd](../godot-client/systems/native_render/particle_visibility.gd) retains preferences independently of resources. Disabling particles can keep emitters/assets alive while suppressing simulation/drawing; newly registered emitters inherit the current controls. Particle shadows and collision are additional preferences. Effects-off observations are therefore a different workload even when model counts match.

## Procedural effects, selection, and world feedback

[effect_world.gd](../godot-client/systems/native_render/effect_world.gd), model-effect owners, projectiles, cast/equipped-attack effects, blood, and camera effects consume received action/event and prepared resource state. They can create additional models, emitters, lights, sounds, and attachment dependencies.

A cue-to-effect chain has at least three identities: the received event/actor lifetime, current playback/model, and spawned effect owner. Cancellation, equipment replacement, target removal, or travel can invalidate part of that chain. Keeping an old effect alive to avoid a hitch can be wrong even if its resources remain cached.

Selection presentation is another owner. [selection_highlight.gd](../godot-client/systems/native_render/selection_highlight.gd) tracks sparse current entities and supports existing material/skin channels and retained bounds-based drawing as appropriate. Each highlight style selects the material channels or retained geometry required for hover, whole-body, outline, or per-part presentation.

Effects and highlights can change draw order, depth/alpha eligibility, and complete-scene certification. Keep their visibility and settings consistent throughout representative measurements.

## Compositor ownership and order

[camera_effects.gd](../godot-client/systems/native_render/camera_effects.gd) installs independently owned effects into the **current** camera stack. Removal edits the current stack, preserving effects installed by other owners.

The helper preserves relevant relative dependencies: scene-particle effects precede HDR bloom where applicable, and final-colour effects follow other scene contributions. Each installed effect then applies its source, device, and view checks.

```mermaid
flowchart LR
    Opaque[Current opaque scene] --> Conditional[Eligible ordered AO and pre-water copy]
    Conditional --> Water[Water and later scene drawing]
    Water --> Transparent[Transparent scene contributions]
    Transparent --> Particles[Admitted scene particle effect]
    Particles --> Bloom[Eligible HDR bloom]
    Bloom --> Final[Final colour and supported spatial stages]
    Final --> UI[Later interface composition]
```

The diagram shows the ordering dependencies between eligible passes. Specialized callbacks, MSAA attachments, source profiles, and camera/view checks select the installed branches.

[native_scene_output.gd](../godot-client/systems/native_render/native_scene_output.gd) binds the current world/area/camera to final output, water, bloom, and AO services. It waits for a real admitted lighting/fog frame before configuring the tonal chain. Coverage diagnostics list visible world materials, unsupported contracts, and private viewports.

## Colour transfer, gamma, and spatial postprocessing

The surface-output route and Godot's usual linear framebuffer have different colour expectations. [native_gamma_effect.gd](../godot-client/systems/native_render/native_gamma_effect.gd) implements the display-space gamma operation with the required reversible transfer around the framebuffer representation. A gamma value of 2.2 leaves this power operation neutral. The surrounding transfer depends on the framebuffer format.

The implementation distinguishes HDR and LDR scene formats, transfer-only output, and enabled tonal/spatial programs. Applying the same conversion twice, forgetting it when optional postprocessing is bypassed, or processing the UI as if it were the 3D surface can produce plausible but wrong brightness.

Supported image-processing families include:

| Family | Data it needs beyond colour |
| --- | --- |
| Contrast/midpoint and vibrance | Current admitted light/area state and validated source parameters |
| Gamma/tonal transfer | Framebuffer colour representation, selected surface policy, gamma |
| Sharpen | Current scene image and supported depth/fog/view inputs |
| Toon/edge processing | Neighboring colour/depth and selected edge parameters |
| Depth of field | Valid depth, camera/projection/optical inputs, and route-specific focus data |
| HDR bloom | Supported scene format, validated program/profile, current camera/viewport resources |

The generic postprocess mask and specialized spatial paths have separate admission. Each spatial family checks the required engine methods, framebuffer format, and current view before activation. [native_depth_of_field.gd](../godot-client/systems/native_render/native_depth_of_field.gd), [native_sharpen.gd](../godot-client/systems/native_render/native_sharpen.gd), and [native_toon.gd](../godot-client/systems/native_render/native_toon.gd) hold the family-specific implementations.

[native_bloom.gd](../godot-client/systems/native_render/native_bloom.gd) maintains its own device pipelines and per-view resources, including a downscaled image chain. Bloom availability depends on both source validation and viewport/runtime support. Camera, target-size, scene-format, and multisampling changes invalidate the affected per-view resources.

## Frame work is distributed

Frame work is split across scene processing, pre-draw updates, render-thread callbacks, and GPU execution. World motion/adoption, individual rig playback, area environment, focus lighting, particle scene preparation, late transform flushes, render-thread callbacks, and GPU execution occupy different boundaries.

Useful relationships visible in the implementation include:

- The world updates motion and current priority before adopting completed appearance work.
- Private rigs advance their own playback and dispatch current-serial cues.
- Focus lighting publishes admitted scene/light history.
- Surface-output particles use a later process priority than focus-light preparation; final scene-output setup waits for valid area/light state.
- `frame_pre_draw` consumers can use flushed transforms and current view evidence.
- Compositor callbacks consume prepared state on the render thread; scene-node updates remain with their scene owners.

These relationships explain why adding overlapping callback totals can overstate a frame's cost, and why optimizing preparation may leave render-thread submission or GPU time unchanged.

## Travel, cancellation, and retirement

Every asynchronous result must match the connection, area generation, catalog, appearance signature, and private owner required by its consumer. Numeric object IDs, resource names, or camera nodes can be reused while those logical lifetimes change.

[world_retirement.gd](../godot-client/systems/native_render/world_retirement.gd) starts retirement without reparenting the world, because an early `_exit_tree` can close services while workers are still running. It disables/hides the old presentation, waits for owned workers, performs incremental cleanup where available, and releases the world through its owner.

The current retirement manager retains at most two old worlds before safely forcing a drain. Incremental cleanup uses a nominal 2 ms slice. Final resource destruction runs to completion and can produce a longer travel frame.

GPU resources have additional ownership. Camera effects must detach from the right current stack; device handles must retire through supported render-thread paths; retained data releases references to retired scenes. Shared immutable caches survive while valid; connection/model-specific state is cleared with its owner.

## Diagnose a rendering problem by stage

| Symptom | First questions | Relevant owners |
| --- | --- | --- |
| Missing/wrong model | Correct resource winner/type? Current desired signature? Decode failure or stale result? | Catalog, asset service, appearance streams |
| Long entry with low CPU afterward | Cold reads/decode, dependency expansion, staged build, upload, or shader first use? | Asset service, pool, publication counters |
| Character pose/equipment mismatch | Correct clip/model lifetime? Current attachments/skin publication? Old cue serial? | Rigs, combat, actor/model owners |
| Black or unexpectedly invisible scenery | Material/profile failure, uniform capacity, alpha/disclosure, fog factor, or view admission? | Material, visibility, tile fog, source provenance |
| Wrong shiny/mapped/water result | Verified winning shader/material companions? Correct tangent basis, sampling, and scene-copy frame? | Mapped materials, water source/view/copy |
| AO/bloom unavailable | Source profile, capability ABI, format/MSAA, current scope, and complete scene admitted? | Scene output, AO/bloom, ordered view owners |
| Particles missing/different | Preference enabled? Family registered? Valid clocks/pose/texture/sort/depth inputs? | Visibility preference, emitter/stream/render effect |
| Area travel spike/leak | Workers retired? Old callbacks/effect stack detached? Private resources released? | World retirement, pool, compositor owners |

Useful measurements distinguish source reads, decoded-cache hits, worker time, completion consumption, template/clone steps, world adoptions, publication allowance, failed/missing assets, pending scenery, render-thread work, GPU time, and retired workers/worlds. Record these counters alongside population and frame-time measurements.

## Validation and source map

Use component tests for parsing, arithmetic, and ownership contracts; graphical fixtures for pixels and animation; original-server sessions for action outcomes; and matched runs for loading and frame times.

For a rendering change, compare the same resources, scene population, camera/projection, resolution, quality/effects/shadows, input, runtime, and cache phase. Exercise equipment/appearance changes, motion, reveal, pause, resizing, travel, and retirement. Separate unprofiled FPS observations from attribution captures. Keep incomplete population, diagnostic rollbacks, and disabled effects explicit.

The [performance guide](performance.md) defines measurement procedure and reporting fields; [parity](parity.md) lists remaining compatibility work.

| Area | Source starting points |
| --- | --- |
| Session to native world | [native_session_world.gd](../godot-client/native_session_world.gd), [live_world.gd](../godot-client/systems/native_render/live_world.gd) |
| Preparation and catalog | [asset_service.gd](../godot-client/systems/native_data/asset_service.gd), [resource_catalog.gd](../godot-client/systems/native_data/resource_catalog.gd) |
| Resource/template publication | [resource_pool.gd](../godot-client/systems/native_render/resource_pool.gd), [model_template.gd](../godot-client/systems/native_render/model_template.gd) |
| Animation and poses | [model_rigs.gd](../godot-client/systems/model_rigs.gd), [combat_animation.gd](../godot-client/systems/combat_animation.gd) |
| Materials and textures | [native_model_material.gd](../godot-client/systems/native_render/native_model_material.gd), [native_plt_shader.gd](../godot-client/systems/native_render/native_plt_shader.gd) |
| View and visibility | [native_scene_visibility_runtime.gd](../godot-client/systems/native_render/native_scene_visibility_runtime.gd), [stock_second_story_scene.gd](../godot-client/systems/native_render/stock_second_story_scene.gd) |
| Lights and shadows | [focus_lighting.gd](../godot-client/systems/native_render/focus_lighting.gd), [stock_shadow_session_view.gd](../godot-client/systems/native_render/stock_shadow_session_view.gd) |
| Water and AO | [native_stock_water_view.gd](../godot-client/systems/native_render/native_stock_water_view.gd), [native_stock_ambient_occlusion.gd](../godot-client/systems/native_render/native_stock_ambient_occlusion.gd) |
| Particle stream | [particle_stream_group.gd](../godot-client/systems/native_render/particle_stream_group.gd), [particle_stream_effect.gd](../godot-client/systems/native_render/particle_stream_effect.gd) |
| Final output | [native_scene_output.gd](../godot-client/systems/native_render/native_scene_output.gd), [native_gamma_effect.gd](../godot-client/systems/native_render/native_gamma_effect.gd), [camera_effects.gd](../godot-client/systems/native_render/camera_effects.gd) |
| Cleanup | [world_retirement.gd](../godot-client/systems/native_render/world_retirement.gd) |
