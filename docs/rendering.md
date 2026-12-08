# Rendering and presentation

NWNAnalog reconstructs a live Godot scene from the resources and state available to the current multiplayer session. Resource lookup, model preparation, scene construction, animation, visibility, lighting, and final image processing are separate owners. Understanding their boundaries explains both the visible result and the places where a load or frame can stall.

This guide was expanded against the implementation on **December 8, 2026**. It describes source behavior and capability gates. It does not declare every optional route active, or turn historical component results into complete visual/performance acceptance.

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

| Choice | What it selects | What still needs checking |
| --- | --- | --- |
| Gameplay profile | Enhanced lighting history, native surface output, compiled batched particle presentation, pooled particle lighting | Saved effects/quality preferences, actual admitted scene, supported engine methods |
| Legacy profile | Godot lighting, individual particle presentation, scene particle lighting | Different output/workload; useful as a diagnostic baseline |
| Core E runtime | Exact accepted engine/DLL pair and its selected native services | Actual capabilities and current-source/runtime compatibility |
| Standard runtime | Separately prepared patched engine route | Its own available features; no automatic Core E equivalence |
| Loading/draw selections | Ordinary, packed, streamed, or supported grouping/publication choices | Actual registry selection and per-surface eligibility |

The three useful levels are **requested**, **available**, and **used**. A flag expresses intent. An ABI/class/method probe establishes availability. A current world/view observation establishes use. A material, actor, or complete scene can still fail an eligibility check after the engine exposes the required method.

Saved settings are another input. Particle visibility, collision, shadow preferences, shader quality, anisotropy, postprocessing, and other controls can change the effective image without changing the profile's name. Read actual startup/native observations and the current [generated flag reference](../godot-client/CLIENT-FLAGS.md), rather than treating a remembered command as a complete configuration.

Shader-dependent paths also validate the **winning installed resource bytes**. A server override of a familiar shader name can invalidate a source-specific translation. This is why several features report an unsupported profile instead of silently interpreting changed source as the verified program.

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

Received entity state independently establishes which appearances and positions are wanted. A completed model job has to meet that current request before the world adopts it. A correct decoded model can be stale by the time it arrives.

The stages have deliberately different outputs:

| Stage | Output | It does not establish |
| --- | --- | --- |
| Catalog | Winning provider/index binding | Decoded model, uploaded texture, or visible object |
| Worker | Parsed/prepared data and dependency identities | Current actor identity or permission to publish |
| Resource pool | Compatible mesh/texture/material/template resources | A private actor's clock, transform, or reveal state |
| Stream construction | A staged placement or actor | That the current world still wants it |
| World adoption | Placement bound to current identity/state | Complete background scenery or every effect |
| Render submission | Draw inputs for an admitted view | Final pixels, GPU completion, or sustained frame pacing |

A whole-area GLB export is not required by this path. The native pipeline retains original model and resource distinctions so subsequent state changes can update the appropriate owner.

## Coordinates, model data, and geometry

Original and Godot coordinate spaces meet at explicit conversion boundaries. The ordinary native-to-engine position convention maps original `(x, y, z)` into Godot `(x, z, -y)`. Original quaternion ordering and float behavior must be preserved before conversion; copying quaternion components into a different convention is not a position conversion.

Positions, direction vectors, normals, transforms, winding, and bounds need consistent treatment. A model can appear approximately correct while its normal mapping, mirrored culling, attachment orientation, collision, or shadow volume is wrong. The mapped-material preparation code retains source-index provenance and supplies the tangent/normal channels expected by its shader route.

Binary and ASCII model preparation preserves hierarchy, node names, rigid mesh data, skins, animation controllers, supermodel dependencies, attachment hooks, lights, emitters, and render metadata. Different consumers need different parts of that data. A collision surface, a visible mesh, a picking region, and a shadow caster are not interchangeable copies.

A tileset placement also has area position/orientation and authored tile identity. Grouping visible triangles must not erase which original tile supplied fog, lighting, support, or view-collection state. [Terrain support and movement](gameplay.md#movement-and-reconciliation) therefore remain separate from drawing.

## Workers and dependency preparation

[asset_service.gd](../godot-client/systems/native_data/asset_service.gd) maintains bounded pending/running jobs. Catalog forks provide immutable lookup state and independent payload handles, avoiding shared file-seek positions. Jobs decode original formats and resolve the model's actual dependencies, including inherited model data, texture/TXI inputs, palettes, and output-specific preparation.

Preparation can include mesh arrays, expanded or packed animation inputs, skin metadata, raster/mipmap data, and model recipes. It produces data that another stage can consume; it does not authorize a worker to mutate the live scene tree.

The ordinary worker contract uses data, file access, and RefCounted parsers. Explicit immutable texture-preparation routes have additional RenderingDevice checks. [raster_upload_preparation.gd](../godot-client/systems/native_data/raster_upload_preparation.gd) validates dimensions, format, mip layout, byte counts, and retained source bytes before accepting a prepared packet. Such a packet may avoid repeated CPU image work, while final ownership/publication still follows the supported rendering boundary.

Cache identity covers the output's real inputs. Reusing a resref alone is unsafe after a catalog change. Reusing only a model hash is insufficient if a texture, palette, inherited model, or decoder/output variant changed. Raw-byte, decoded-memory, prework, mesh-resource, and GPU-resource hits remove different work; none implies all later stages are warm.

## Shared resources and private placements

[resource_pool.gd](../godot-client/systems/native_render/resource_pool.gd) retains compatible GPU resources and model templates by content/output identity. Repeated tiles and objects can reuse textures, mesh data, and construction templates. Compatible animation data and prepared track templates can also be reused.

Private placements retain their transform, object identity, current appearance, local hierarchy, visibility, playback, skin output, and attachment bindings. Two creatures can share a base model without sharing their gait, equipment state, tint edits, or cue interval. Replacing one model must leave another valid consumer intact.

Material and palette ownership deserve particular care. Shared immutable inputs are safe; a mutable buffer published for one appearance must not later be overwritten before another consumer finishes with it. A cache hit does not remove the obligation to give an actor the right private overrides.

The UI follows the same distinction. The [item-icon scene service](../godot-client/systems/native_item_icon_scene_service.gd) can retain compatible scenes and batch changed bindings into a shared viewport. The resulting preview owns no server inventory. A private icon/character viewport also has its own camera and image-processing scope, rather than automatically inheriting the world camera's effects.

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

Template building, cloning, raster completion, and world adoption cooperate through shared pool accounting. The controlled character has priority in adoption; background work still obeys admission, ordering, retry, and lifetime policy. A closer completed result does not get to replace a newer appearance just because it finished first.

The scheduling policy is more nuanced than a fixed 3 ms limit:

- The pool's ordinary publication budget is **3,000 microseconds**.
- Entry publication can use a separate allowance, defaulting to **15,000 microseconds** in the current pool configuration.
- Known background scenery can receive an expanded allowance up to that loading budget. Its allowance/capacity tapers as the pending population falls, using a 32-object ramp in this implementation.
- Time budgets and count limits are separate. Ordinary constants include 16 publication units, 64 completion units, and eight world adoptions; loading can admit larger configured capacities.
- New-area commitment has its own staging policy; it is not the same timer as asset completion or draw publication.

These are cooperative CPU scheduling controls. They cannot interrupt a single driver call, shader compilation, material/mesh upload, synchronous resource conversion, or recursive destruction. A 3 ms selection is not a maximum frame time; a 15 ms loading allowance can also be a deliberate throughput/frame-pacing tradeoff. Record the **effective phase and allowance**, not only the base constant.

## Terrain, objects, creatures, and readiness

The main streams are [area_stream.gd](../godot-client/systems/native_render/area_stream.gd), [object_stream.gd](../godot-client/systems/native_render/object_stream.gd), and [creature_stream.gd](../godot-client/systems/native_render/creature_stream.gd). Terrain definitions expand tileset placements; object/creature streams resolve received appearance and model/equipment inputs. Borders and sky have additional owners.

World adoption compares the completed row's identity with the current desired signature, retires obsolete results, binds the new instance, and synchronizes its current pose/combat state. Removing an entity, changing its equipment, or moving to another area can invalidate work at any of those stages.

**Player-ready** and **world-complete** mean different things. Required terrain/collision and the controlled character may be ready while distant objects, creatures, textures, shadows, or effects are still pending. Scenery population accounting distinguishes resolved instances, intentionally hidden results, failures, and unknown/unresolved entries. A shorter loading screen is not proof of less total work or complete rendering.

A successful decode with a rejected decorative texture, an unsupported model, a failed appearance, and an intentionally non-rendering object should remain distinguishable in diagnostics. Silently counting all of them as completed visible scenery would make both correctness and performance comparisons misleading.

## Rigs, playback, attachments, and skins

[model_rigs.gd](../godot-client/systems/model_rigs.gd) bridges prepared animation data to private playback. [combat_animation.gd](../godot-client/systems/combat_animation.gd) and native combat-presentation owners supply the relevant action/base-animation decisions. Those choices depend on received state and the current model, not just on a timer inside a mesh.

A useful breakdown is:

1. Resolve the selected clip and inherited data for the current model hierarchy.
2. Materialize or reuse compatible track data.
3. Advance the private playback owner and blend/evaluate the required channels.
4. Restore or apply manual fields and overrides under their own ownership.
5. Emit cues for the traversed interval, carrying the playback serial/model identity.
6. Synchronize attached equipment/effects and publish skin poses where needed.
7. Expose resulting transforms/bounds to other current consumers.

Prepared clip data can be shared; active playback position, blend, events, and output transforms cannot be borrowed from another actor. Loop wrap, reverse traversal, clip replacement, and repeated cue names all affect event delivery. The implementation's event interval rules are more specific than “play each event once,” so broad deduplication can erase legitimate cues.

The accepted Core E bundle requests native skin publication where the ABI is supported. This changes the cost of publishing a pose without changing server action authority or making rigid hierarchy, attachment, and skin consumers identical. Engine AnimationPlayer paths and other admitted playback owners can coexist.

Offscreen does not automatically mean idle. A rig can still supply attachment origins, shadows, bounds, audio cues, effect events, or clock progress. Skipping evaluation requires proof that the relevant consumers and writers permit it. The [rig pipeline dossier](rig-pipeline/README.md) follows load/bind, controllers, and pose consumers with historical measurement scope.

## Textures, palettes, and animated sampling

Texture preparation distinguishes the source representation, decoded image data, sampler policy, and live texture handle. Compressed formats and mip chains retain format-specific byte counts. CPU preparation can decompress or generate mipmaps when supported; receiving a complete image packet does not imply that its GPU upload has finished.

Anisotropy is a viewport/sampler policy in [native_texture_anisotropy.gd](../godot-client/systems/native_render/native_texture_anisotropy.gd). Eligible world and particle consumers receive the selected level. Some authored resources explicitly exclude anisotropic sampling, so applying one filter to every texture would change semantics.

Palette textures have a different identity from ordinary RGBA images. Source pixels encode a palette entry and material category; the appearance supplies selected palette rows. [native_plt_shader.gd](../godot-client/systems/native_render/native_plt_shader.gd) has a device-gated conversion path using an indexed image, palette bank, row-selection constants, and generated output/mips. That does not mean every palette consumer always uses GPU conversion. A selected output still has to belong to the correct appearance and palette dependencies.

Animated textures are not necessarily implemented by replacing every material each tick:

- [native_texture_frame_view.gd](../godot-client/systems/native_render/native_texture_frame_view.gd) retains frame resources behind a stable texture proxy. Advancing a supported cycle changes the selected view rather than re-uploading every frame's pixels.
- [native_texture_arturo_view.gd](../godot-client/systems/native_render/native_texture_arturo_view.gd) retains a stable sampler/base and registers a generation-bound controller with the engine. Draw-specific sampling can differ within the same list, so replacing one global image once per scene frame would be insufficient.
- Retirement removes generation-bound registrations while keeping the underlying resource alive for its legitimate consumers.

These distinctions explain why a screenshot can look right at one instant while animated water, a multi-frame texture, or a palette change is still incorrect.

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

Original mapped-material support is conditional. [native_stock_normal_draw.gd](../godot-client/systems/native_render/native_stock_normal_draw.gd) verifies winning shader/include hashes and texture dependencies, then supplies source-derived tangent/normal channels. A material with a normal-map filename is not automatically equivalent to a generic Godot normal material.

Shader reuse is also subject to provenance. [native_material_contract.gd](../godot-client/systems/native_render/native_material_contract.gd) registers supported generated programs and checks their properties for specialized consumers. An unknown or mutated shader does not retain the original program's eligibility merely because it is still attached to the same mesh.

The material facade and runtime profile are separate. In particular, a stock-style **low-quality material lighting route** is not the same switch as the launcher's `legacy` **render profile**. [native_stock_legacy_lighting_runtime.gd](../godot-client/systems/native_render/native_stock_legacy_lighting_runtime.gd) manages source/capability-gated early lighting and affected terrain/actor/water/grass consumers.

## Transparency, draw order, and framebuffer dependencies

The world contains opaque geometry, alpha-scissored cutouts, ordinary blended surfaces, additive effects, framebuffer-sampling materials, and water. A single scene-tree order or “transparent last” rule does not capture all of those dependencies.

[native_stock_draw_phase.gd](../godot-client/systems/native_render/native_stock_draw_phase.gd) translates supported material/framebuffer routes into draw phases. Stock bucket numbers and custom engine transport phase numbers are separate namespaces. An early-screen route, late water route, and additive route must not be conflated because some numeric values happen to match.

Framebuffer-dependent effects care **when** scene colour/depth was captured. Sampling a copy that already contains the water being drawn can produce feedback; sampling a copy from before required opaque contributors can omit objects from the reflection/distortion. Correct source pixels and shader arithmetic do not fix a wrong capture boundary.

Optional ordered routes carry view/world/frame evidence and withdraw admission when their complete input scope is unavailable. The ordinary renderer remains available for unsupported surfaces. A material's presence in an ordered list is distinct from a render acknowledgment proving that list was actually consumed.

## Lighting inputs, selection, and publication

[focus_lighting.gd](../godot-client/systems/native_render/focus_lighting.gd) gathers current light inputs, applies supported selection/history rules, and publishes admitted light state. Input registration, ranking, fade/history, light slots, shadow admission, and final colour transfer are related but separate operations.

The gameplay configuration starts with a **32-light maximum** and **one point-shadow light**, unless preferences or explicit selections change them. These are policy defaults, not a count of every emitter, authored lamp, or visible lit surface. A light can affect shading without owning a shadow map.

The built-in registry and typed/native readers reduce repeated script collection where supported. They still require current membership, transform/radius/colour inputs, owner lifetime, and relevant scene/view identity. Stable inputs can reuse decisions; changing the camera, area, light radius, visibility, or effect attachment can invalidate a prior result.

Area ambient/diffuse data, sun direction, time/fade state, finite lights, and material response arrive at different boundaries. The light palette and surface-state carriers publish GPU inputs to compatible materials. Updating a shared palette safely means preserving the bytes each draw is entitled to sample; it is not simply avoiding an API call.

The final contrast/midpoint stage also consumes admitted lighting. [native_postprocess.gd](../godot-client/systems/native_render/native_postprocess.gd) captures that frame state and avoids repeating the same admitted-light calculation per screen pixel. It waits for actual world/area/camera and fade/history state instead of fabricating a neutral frame to finish startup.

## Shadow systems and their gates

Several shadow mechanisms coexist:

| Route | Inputs/owner | Boundary |
| --- | --- | --- |
| Godot point/directional shadows | Admitted engine lights and scene casters | Engine atlas/map budget and configured caster eligibility |
| Compiled particle shadow sampling | Current particle scene inputs and available shadow textures | Particle-specific draw path; not proof of mesh shadow equivalence |
| Original-style ordered shadow path | Retained authored topology, area light/clock, BSP/view scope | Engine/renderer ABI, complete topology, current world/camera, and ordering evidence |
| Creature/placeable shadow presentation | Actor/object-specific received and prepared inputs | Private lifetime and route-specific eligibility |

[stock_shadow_session_view.gd](../godot-client/systems/native_render/stock_shadow_session_view.gd) binds world, area, light clock, retained parts, and current view. It checks the required Forward+/Vulkan/native boundary. Incomplete tile/border topology, mismatched placements, or stale generation prevents the specialized route from claiming the view.

Shadow geometry, visible geometry, and picking geometry may share original source information while retaining different output constraints. A correct lit mesh does not guarantee an equivalent shadow silhouette, and disabling shadows can substantially change the measured workload.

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

Tile fog is not the minimap's exploration state. [native_tile_fog.gd](../godot-client/systems/native_render/native_tile_fog.gd) accepts explicit area/draw scope and collected tile IDs. It retains per-tile factors and publishes them to supported material/batch owners without inventing a second room-visibility map. Its fog packet adjusts colour and range using the retained factor and original float operations.

A physical BSP/view collection can feed several consumers—draw order, fog, cutaway, shadows, grass—without making those consumers identical. A source file implementing collection does not prove complete normal-route LOS, concealment, or every area/role configuration. Avoid interpreting a missing surface as intentional visibility before checking failed resources, material allocation, and scope.

The historical large-area black-surface regression involved instance-uniform exhaustion. Avoiding inactive tile-fog uniform allocation addressed that case; the lesson is to distinguish resource/material failure from an authoritative visibility decision.

## Camera projection, LOD, and interaction views

[camera_fov_projection.gd](../godot-client/systems/native_render/camera_fov_projection.gd) uses a vertical field of view and Godot `KEEP_HEIGHT`. Its baseline is 45 degrees, with validated preference bounds. For aspect ratio `a`, horizontal extent follows `2 * atan(tan(vertical / 2) * a)`. Keeping vertical projection constant is important when comparing ultrawide and ordinary views.

The active camera, viewport, projection, view transform, render-target size, and sample count are part of many rendering contracts. A camera change can invalidate a water copy, fog/view certificate, shadow fit, or postprocess input even if the world has not changed.

Model LOD is another independent mechanism. [native_model_lod_instance.gd](../godot-client/systems/native_render/native_model_lod_instance.gd) uses authored bounds, view admission, distance/scale preferences, and available tier trees. Tier selection can update the visible representation while bound/caster state follows its own required timing. LOD correctness includes transitions and consumers, not merely fewer triangles.

Picking, hover, selection highlights, and target previews can use original bounds or specialized geometry. Their presentation must not authorize a hidden/ineligible server action. Private preview/icon cameras are separate views and need their own resources/output policy.

## Static drawing and batching

Optional instancing/merging paths change how compatible surfaces draw while retaining original gameplay/tile ownership. They are not a license to combine every visible mesh.

[static_scenery_batches.gd](../godot-client/systems/native_render/static_scenery_batches.gd), for example, rejects dynamic model families, skins/blend shapes, scripted meshes, overlays, unsupported transparency/sorting, dynamic tile fog, unknown shader contracts, and mirrored/sheared/singular transforms. Supported members retain compatible material and draw properties.

A batch needs more than matching texture names. It must preserve per-placement transforms, render layers, shadow behavior, material equations, fog/lighting inputs, culling bounds, and withdrawal on source mutation. Rebuilding groups is also work and can move cost from draw submission into publication.

Draw grouping, merged geometry, source/prework caches, and custom native draw-cache paths solve different problems. They must be selected and measured independently. A benchmark that silently loses a rejected family is not an accepted batching improvement.

## Water and scene-copy lifetime

[native_stock_water_source.gd](../godot-client/systems/native_render/native_stock_water_source.gd) validates the winning water program/include dependencies and material route. [native_stock_water_view.gd](../godot-client/systems/native_render/native_stock_water_view.gd) owns the current world's admitted water parts, material publication, view scope, and frame inputs.

Water can depend on a companion environment/cube map, material framebuffer mode, current light state, world time, wind, camera, and scene colour/depth. These inputs are bound together; a prepared water texture by itself is not an active water draw.

The supported pre-water copy route uses [stock_water_copy_effect.gd](../godot-client/systems/native_render/stock_water_copy_effect.gd) and [stock_water_copy_offer.gd](../godot-client/systems/native_render/stock_water_copy_offer.gd). It checks the custom callback boundary, current world/generation/camera, viewport/sample compatibility, expected frame, and draw/copy acknowledgment. A previous frame's copy cannot masquerade as the current view.

Ordered water can also interact with ambient occlusion and late transparent drawing. A correct capture boundary has to include exactly the relevant earlier contributors, and reuse is valid only while its proof matches. Resizing, changing MSAA, switching camera, retiring the world, or replacing admitted parts can invalidate the copy/effect resources.

## Ambient occlusion and complete-scene evidence

[native_stock_ambient_occlusion.gd](../godot-client/systems/native_render/native_stock_ambient_occlusion.gd) provides source- and device-gated ambient-occlusion routes, including managed engine support and a separate verified raw attachment route. It does not treat arbitrary depth buffers as interchangeable.

Depth sampling includes attachment format, sample layout, camera projection, and the original reduction convention. Multisample depth selection cannot be replaced by an arbitrary resolved texture without changing the result. The implementation carries explicit sample/target information and rebuilds resources when that view changes.

The ordered scene certificate in [stock_ao_opaque_frame.gd](../godot-client/systems/native_render/stock_ao_opaque_frame.gd) combines terrain, ordinary placeable, opaque actor, grass, and water evidence. It checks complete current population and rejects unsupported contributors or stale frame/world/view state. A single terrain-only fixture is therefore a narrower case than complete scene acceptance.

This is a recurring design pattern: **producer available**, **scope complete**, **draw consumed**, and **pixels correct** are four different statements. Diagnostics should preserve which one was established.

## Grass, sky, and weather

Grass has its own source extraction, atlas/geometry preparation, view collection, wind/light publication, and draw receiver. [native_grass_world.gd](../godot-client/systems/native_render/native_grass_world.gd) ties its source to a world, area, terrain generation, and terrain owner. Source completion and the absence of grass are explicitly witnessed; an empty result while work is still pending is not proof that the area has no grass.

Compiled BSP traversal, retained bins, unchanged upload reuse, and calm-wind reuse reduce repeated work without changing the authored distribution or legitimate view/lighting inputs. Current camera, terrain, wind, or material changes can invalidate a retained draw.

[sky_world.gd](../godot-client/systems/native_render/sky_world.gd) selects original SkyBoxes table rows and dawn/day/dusk/night models through native assets. It stages requested phase models and rejects stale request revisions. Area/environment state advances phase presentation; it is not a frozen background image.

Precipitation combines density/kind, fall direction, wind, interior/cover state, camera focus, texture/model inputs, and particle visibility preferences. The batched particle owner can prepare directional cover information; rain/snow visuals alone do not establish lightning/audio/timer equivalence. Sky/weather/effects can also affect whether an optional complete-scene route is eligible.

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

The world owner tracks pending registrations/removals and defers closing if a step is running. Transform-dependent visibility and moving shadow inputs can be refreshed at `frame_pre_draw`, after scene transforms have flushed. This is different from doing all particle work in one early `_process` callback.

Soft-particle depth sampling, point/directional shadow inputs, pooled lighting, and weather are device/route-specific additions. Their presence in source does not prove that every emitter family is active or equivalent. The native library now contains stateful records and scene/pose/render services as well as arithmetic; the historical “one stateless vertex function” description is insufficient.

[particle_visibility.gd](../godot-client/systems/native_render/particle_visibility.gd) retains preferences independently of resources. Disabling particles can keep emitters/assets alive while suppressing simulation/drawing; newly registered emitters inherit the current controls. Particle shadows and collision are additional preferences. Effects-off observations are therefore a different workload even when model counts match.

## Procedural effects, selection, and world feedback

[effect_world.gd](../godot-client/systems/native_render/effect_world.gd), model-effect owners, projectiles, cast/equipped-attack effects, blood, and camera effects consume received action/event and prepared resource state. They can create additional models, emitters, lights, sounds, and attachment dependencies.

A cue-to-effect chain has at least three identities: the received event/actor lifetime, current playback/model, and spawned effect owner. Cancellation, equipment replacement, target removal, or travel can invalidate part of that chain. Keeping an old effect alive to avoid a hitch can be wrong even if its resources remain cached.

Selection presentation is another owner. [selection_highlight.gd](../godot-client/systems/native_render/selection_highlight.gd) tracks sparse current entities and supports existing material/skin channels and retained bounds-based drawing as appropriate. Highlight style, hover, whole-body treatment, outline support, and per-part material behavior should not be reduced to one universal overlay assumption.

Effects and highlights can change draw order, depth/alpha eligibility, and complete-scene certification. Their cost and visibility need to be included in representative comparisons, rather than enabled only after the measured interval.

## Compositor ownership and order

[camera_effects.gd](../godot-client/systems/native_render/camera_effects.gd) installs independently owned effects into the **current** camera stack. Removing one effect does not restore a stale whole-stack snapshot captured before another owner joined.

The helper preserves relevant relative dependencies: scene-particle effects precede HDR bloom where applicable, and final-colour effects follow other scene contributions. These are relationships, not a claim that every optional effect executes in every view.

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

This diagram is a **dependency guide** for admitted routes. Specialized callbacks, MSAA attachments, source profiles, and camera/view certificates still determine which branches are actually installed. The order in which nodes were added to the tree is not a substitute for those render boundaries.

[native_scene_output.gd](../godot-client/systems/native_render/native_scene_output.gd) binds the current world/area/camera to final output, water, bloom, and AO services. It waits for a real admitted lighting/fog frame before configuring the tonal chain. Its coverage diagnostics count visible world materials and report private viewports separately; that count is not a pixel-equivalence result.

## Colour transfer, gamma, and spatial postprocessing

The surface-output route and Godot's usual linear framebuffer have different colour expectations. [native_gamma_effect.gd](../godot-client/systems/native_render/native_gamma_effect.gd) implements the display-space gamma operation with the required reversible transfer around the framebuffer representation. Neutral gamma is 2.2 for this operation, not an instruction to apply an extra display conversion everywhere.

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

The generic postprocess mask and specialized spatial paths have separate admission. A shader containing a depth-of-field branch does not mean that branch is selectable on every engine/format/view. [native_depth_of_field.gd](../godot-client/systems/native_render/native_depth_of_field.gd), [native_sharpen.gd](../godot-client/systems/native_render/native_sharpen.gd), and [native_toon.gd](../godot-client/systems/native_render/native_toon.gd) hold the family-specific implementations.

[native_bloom.gd](../godot-client/systems/native_render/native_bloom.gd) maintains its own device pipelines and per-view resources, including a downscaled image chain. Bloom availability depends on both source validation and viewport/runtime support. Changing camera, target size, scene format, or multisampling can require rebuilding associated resources rather than reusing an old RID.

## Frame work is distributed

There is no single script callback that performs all rendering in order. World motion/adoption, individual rig playback, area environment, focus lighting, particle scene preparation, late transform flushes, render-thread callbacks, and GPU execution occupy different boundaries.

Useful relationships visible in the implementation include:

- The world updates motion and current priority before adopting completed appearance work.
- Private rigs advance their own playback and dispatch current-serial cues.
- Focus lighting publishes admitted scene/light history.
- Surface-output particles use a later process priority than focus-light preparation; final scene-output setup waits for valid area/light state.
- `frame_pre_draw` consumers can use flushed transforms and current view evidence.
- Compositor callbacks execute on the rendering boundary, not in the same context as arbitrary scene-node mutation.

These relationships explain why adding overlapping callback totals can overstate a frame's cost, and why optimizing preparation may leave render-thread submission or GPU time unchanged.

## Travel, cancellation, and retirement

Every asynchronous result must match the connection, area generation, catalog, appearance signature, and private owner required by its consumer. Numeric object IDs, resource names, or camera nodes can be reused while those logical lifetimes change.

[world_retirement.gd](../godot-client/systems/native_render/world_retirement.gd) starts retirement without reparenting the world, because an early `_exit_tree` can close services while workers are still running. It disables/hides the old presentation, waits for owned workers, performs incremental cleanup where available, and releases the world through its owner.

The current retirement manager retains at most two old worlds before safely forcing a drain. Its incremental cleanup budget is nominally 2 ms; it cannot preempt a final indivisible destruction. This is bounded retention, not a promise that travel has no cleanup spike.

GPU resources have additional ownership. Camera effects must detach from the right current stack; device handles must retire through supported render-thread paths; retained data must not keep an entire dead scene alive. Shared immutable caches may survive travel, while connection/model-specific state must not leak into the next world.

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

Useful measurements distinguish source reads, decoded-cache hits, worker time, completion consumption, template/clone steps, world adoptions, publication allowance, failed/missing assets, pending scenery, render-thread work, GPU time, and retired workers/worlds. An object count or average FPS cannot replace this breakdown.

## Validation and source map

A documentation/source review establishes how the code is organized. Component tests establish specific contracts. Visual acceptance needs actual graphical output. Multiplayer correctness needs received outcomes. Performance acceptance needs representative matched runs.

For a rendering change, compare the same resources, scene population, camera/projection, resolution, quality/effects/shadows, input, runtime, and cache phase. Exercise equipment/appearance changes, motion, reveal, pause, resizing, travel, and retirement. Separate unprofiled FPS observations from attribution captures. Keep incomplete population, diagnostic rollbacks, and disabled effects explicit.

The [performance guide](performance.md) explains measurement scope; [parity](parity.md) tracks broader acceptance. None of the source/capability descriptions above claims exhaustive original-client pixel equivalence.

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
