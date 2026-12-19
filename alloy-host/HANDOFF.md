# Alloy native handoff

User direction, 18 December 2026 — actual NWNCX:EE Alloy, no translation layers, one meta topic at a time. Use subagents on that same topic. Make the authoritative backend supply native CX inputs. Unplug the corresponding legacy Godot rendering methods in Alloy mode before verifying each handoff. Never let a failed Alloy draw fall back to Godot. Leave the separately selected Godot client available for comparison. Keep the original reference checkout intact.

The source audit is [the local b90 inventory](../godot-client/reports/alloy-handoff-inventory-b90.md). The durable index below records its IDs for use even without local reports. Baseline `cf8b542` includes the placement and main light changes tested in b90. Preserve normal networking, disclosure, gameplay queries, audio, UI, animation events and object retirement. Do not treat those requirements as a reason to keep a second render scene.

## Active topic — resource sourcing and asset loading

Work through 11–19 together as one resource ownership problem. The first step is 11, one session catalog for original resource bytes and raster priority. Require an actual layer conflict, an alias that could be applied twice, a missing resource, a corrupt winner, rebinding and a live area change. Test original CX consumption after disconnecting the independent live KEY lookup. Check resource changes and asset lifetime next. Keep raw data raw. No baked Godot texture, scene conversion, new intermediate format or hidden recovery from a lower layer.

For every step, record what was disconnected, evidence from tests with that code unavailable, and outstanding conditions. Never claim a native feature solely because it compiled, an isolated probe passed or the number of submitted draws was positive. Run graphical tests on the secondary screen only. On closure, verify the separately selected Godot path still works.

### Verified step — one source for active area reads

The live client opens a Vulkan window without any KEY path. Each area binds the authoritative session catalog until native retirement. The only isolated KEY provider is the explicitly launched standalone model probe. The native interface conveys resource names, numeric types and original byte buffers. No raster pixels or model packets are produced by the interface. CX consumes original MDL, PLT, TXI and raster sources. ModuleEdge retires per-catalog CX caches. A selected unsupported format fails explicitly.

The headless catalog test covered a loose TGA versus an archive DDS, same-layer format order, single-hop typed aliases, clear and restore, an absent resource, a corrupt winning resource with valid data underneath, native rejection and successful rebinding. The actor inputs, 23 tile-order checks, 44 renderer checks and isolated CX scene check passed. Secondary-display DensePerf run b91 completed walk, camera, interaction, travel and rejoin. Each of the three samples used 17,343,614 catalog bytes, 65 model reads, 48 PLTs, 31 rasters and 7 TXIs with four point shadows, no skipped draws and no Vulkan faults. No MTR or separate WOK resources were read in this content. This run does not prove live overrides or complete feature or performance parity.

### Verified step — CX material lookup and particle texture ownership

The host build now checks the normalized source hashes of four CX files and compiles copies in the intermediate build directory with direct access to the area catalog. The original checkout is unchanged. CX MtrFeed owns material resolution, misses, render hints, shader source reads and late tangents. The headless test loaded authored MTR and SHD fixtures through this code and queried a present and absent material 100 times with only two material reads. This establishes source selection. A custom shader still needs a visible program and pixel check.

The ordinary Godot emitter atlas preparation is disconnected in Alloy world model jobs, including cached bundles. The headless test replaces the old loader with an error and checks normal and UI jobs separately. Live b92 on the secondary monitor passed with 10 emitter-bearing deliveries per sample, zero Godot emitter textures, and 2,775, 2,631 and 2,837 CX GPU particles across entry, travel and rejoin. Four point maps stayed active and no draws were skipped. The headless catalog and actor tests, 23 tile-order checks, 44 renderer tests and isolated scene check passed. The engine logged three Unicode warnings before world entry and no script errors. Do not use b91 or b92 for performance comparison because another game was running.

### Headless and offscreen verification — CX texture jobs and palette loading

Removed the host's UploadInstalled routine, the synthetic BIF location, the direct decoder and upload calls, and manual removal of upload receipts. The session supplies encoded bytes and the selected resource type at CX offer time. The catalog stays on the owning thread. CX Acquire, the normal full-image worker queue, Drain and Tick own decode, revision checks, Vulkan upload and completion. In the live path, a pending attempt returns to the game loop before acquiring a swapchain image. It does not count as a present. The next presented frame includes the elapsed animation time after initial admission. Record pending attempts and texture work separately when evaluating delivery. Queue progress is checked on active ticks only. Retirement releases water noise, cancels work still queued and reclaims completed jobs and stale receipts before the next catalog opens.

The host stopped writing private CX palette fields. CX LoadDefaults and SetPalette now consume the seven original catalog TGAs and own orientation, grading and publication. Six pinned source files are bound at build time in the intermediate directory. The reference checkout is unchanged.

The headless test checked an exact worker pixel and sampler flags, a two-cell cycle beside a DDS, a missing source TGA, a corrupt winning TGA, an absent raster, superseded revisions, and all seven palette banks including row order, alpha and empty padding. It retired 137 requests in one batch with nine waiting behind the full queue and a real unfiled failure receipt. Repeat catalog binding, the CPU scene check, actor and emitter checks, 23 tile-order checks and 44 renderer tests passed. Two 640×360 offscreen Vulkan draws of plc_x0_jar and pmh0_head001 produced 37,132 and 40,393 non-background pixels with no skips or Vulkan faults. The two intentional texture refusals in the headless log are the missing-raster and missing-cycle tests.

The offscreen model probes use the explicit standalone KEY. Live admission and performance with the new texture jobs still need separate verification.

### Headless verification — native actor palettes and disconnected Godot materials

CreatureAppearance and ItemAppearance now choose the ten absolute PLT rows for each accepted creature model. The native call supplies those rows to CX PltColors.SetRows. The host no longer converts selectors, selects banks or clamps rows to the source TGA height. For an item the backend supplies the selected palette resource name. CX PartSlots.ForEach finds eligible empty UV slots on the original part tree. TexRegistry.Swap and ObjectTex.Free own their references. The old Godot list of node and slot indices and the part_texture call are gone.

The shared NWNAnalog actor installer used to prepare Godot materials while building the gameplay rig. In Alloy mode the asset worker skips raster and enhanced material preparation. Both immediate and staged installation skip Godot material creation, texture upload, material enrollment, keyhole binding and shadow setup for these actors. EntityRegistry still reads pick geometry on the animated rig. These MeshInstance3D nodes have no render layers or material override and cast no shadows. Gameplay still uses the rig, equipment anchors, visibility and opacity state. This remaining geometry and animation work is tracked separately.

The worker tests disabled the Godot material inputs on cold and cached requests. The installer tests used a test-only resource pool that counts calls and refuses material and texture requests in Alloy mode. Both installers made zero such calls and kept picking, equipment and opacity working. Both separately selected Godot controls reached the original methods. Sixteen incompatible inputs were rejected before installation. The renderer suite passed 44 checks, tile order passed 23 and network creature models passed five.

All ten rows matched for each of 152 complete unmasked body schemes in the local native-robe-part-plan-v1 recording. This included 609 inherited and 303 explicit overrides. The CX tests exercised the texture queue, empty and occupied slots, authored materials, missing UVs, release, staged palette words and 20 resolved RGBA values including padded row 1791. Worn body parts and cloaks use bank 2 for both metals. The existing bank 2 and 3 choices for other model types still need independent confirmation. Ground items are a separate admission path.

Ordinary live verification on the secondary display is pending for these changes. Another game was open and normal startup can take focus. Check admitted rows and visual output, including non-body models, and compare the separately selected Godot client. Within this topic the host still pins model dependencies for the area. Also open are server changes and development reloads, full model and alternate resource ownership, remaining Godot asset processing, and material and shader output checks.

### Texture ownership and first use

Removed the host's InstalledNames and PreloadedModels collections, its model and emitter scan, and the extra diffuse, glow and water acquisitions. CX DrawRecipe owns authored textures and ObjectTex owns instance overrides. GobGlow, FrameSnapshot and EmitterSim hold their own references. Each active grass material holds its own atlas until release. Diagnostics count real registry slots, references, resident and idle bytes, uploads, shared acquisitions and early and late waits. Retirement checks detached slots too.

The headless test used two actors sharing a palette. Removing the first left the second intact. Removing the second made the texture idle. A separate two-placement fixture observed one CX recipe, one job and one catalog raster read. The recipe remained cached at zero model owners and released the texture on actual CX eviction. The installed CPU checks now bind their explicit KEY to recipe requests. They both passed. The client suites passed 44 renderer, 23 tile order and five network creature checks, the actor and catalog checks and 152 palette cases.

In a two-frame offscreen brazier probe the dormant scene held four textures. Actual particle simulation requested two more. Five particles reached two GPU groups with zero missing textures. The second draw waited once and advanced the draw sequence once. The jar and head offscreen checks had 37,132 and 40,393 non-background pixels and zero skipped draws. These checks do not prove identical pixels, live performance or normal window presentation.

The first-use test exposed a frame ownership dependency in findings 06 and 09. The host was advancing the jitter index on an attempt that exited before recording. Delaying that increment fixed the observed case. Hand back the actual frame and presentation entry points to CX and run the same test with the host increment and recording path disconnected. The active resource topic remains open. The client still holds models for the area, independently of the removed texture preload references. Verify shared model and supermodel release, pending admission, equipment churn, travel and live residency in the ordinary client.

### CX frame ownership during texture admission

Findings 06, 09 and 15 intersect whenever a new recipe or emitter requests an atlas during the draw. The host no longer increments the renderer sequence, publishes its own snapshot, directly steps emitters, writes the camera record twice, builds a Vulkan command list, calls individual colour or culling stages, or submits and presents the device itself. The application requests a CX view and signals the frame phases at its own tick and swap point. CX FrameRegistry runs the texture tick, SeamDraw, the registered world pass, FramePump and EndFrame. The CX world pass runs the simulation, DbKeyhole writes the camera fields, VulkanFrame records and submits, and ScreenOwner presents the attached secondary window. The session gate follows the world lifetime.

The host compiles pinned CX sources with build-time changes. The renderer registration block is shared with the upstream initializer. Win32 surface ownership, session clock, lighting and viewport inputs replace nwmain-specific hooks and memory. The desktop UI remains in Godot. The resource check in the world pass runs before acquisition. FramePump drains pending work without counting a present if no frame is held. A rejected frame or incorrect target cannot present through another renderer. The registry probe exercises failure and recovery, including a nested callback across Rust.

The release build passed with 180 warnings. The two-frame offscreen brazier check went from four to six textures. The wait kept the frame sequence at one, and both counters reached two on completion. Five particles reached two GPU groups with no missing textures. The jar and head covered 37,129 and 40,382 pixels, respectively. The new hidden secondary-display jar check rejected two invalid window handles and completed three real ScreenOwner presents at 640 × 360 with zero skipped draws or Vulkan faults. The headless and CPU suites passed again. These are functional checks. There is no new DensePerf or comparative FPS result.

Still open in the resource topic are per-placement model cache ownership, supermodels, walkmeshes, content changes, child models, non-body palettes and custom program output. Check catalog retirement against CX's full module-unload path because there are no Alloy menu frames to signal it. Verify live area changes, equipment churn and rejoin with the normal client on the secondary display. Preserve the separately selectable Godot path.

Godot still controls the outer tick, UI, input, session, audio, gameplay camera and queries. Its presenter checks node membership and publishes actors, props, lights, environment, camera and targeting state. The remaining ownership work includes duplicated rigs, state publication, host shadow scheduling and unlit target allocation. Check the particle wind source separately from shader wind. Resolve the collision between the host timing collector and VulkanFrame's periodic counter reads before interpreting GPU totals. The driver's image wait now falls within recording time.

### Native model source and placement ownership

For findings 11, 13, 14, 15 and part of 17, the session catalog now implements the original CX IModelSource. ModelCache, MdlParser, ObjectSlots, PartTree, TileBuild and TexLoad are compiled from the pinned sources without rewriting those files. The new model and format changes are entirely in NWNAnalog. The area and actor model dictionaries, manual supermodel recursion and insertion, separate walkmesh preparation and bulk model releases are gone. Both the native and managed synchronous session read paths reject types 2002 and 2016.

Locate takes a binding revision and requests the original typed bytes from an independent session catalog fork on the Godot worker pool. It passes the original name so each lookup applies aliases once. The CX model worker receives the bytes without calling the blocked scene thread. StillValid checks the original catalog and binding revision before CX publishes. Rejected data has no second source. CX owns the cache, parse, supermodel links, eviction and mesh lifetimes. Actor pieces, props and lamps release through ObjectSlots.DestroyRecord. TileBuild takes its own references for tiles and separate floors. The catalog now returns the winning storage kind per resource type. CX TexLoad.Pick uses its own FormatOrder and KindOrder. The independent Godot client keeps its own format selector.

The portable headless test loaded two different models under the same name on successive catalogs, with a damaged catalog in between. It checked two actors sharing one model, a graft, a prop, unposed removal, duplicates, idle eviction and reacquisition, supermodel ownership, invalid and cyclic parent chains, and two tiles sharing one typed walkmesh. An invalid winning MDL was refused with a valid lower copy present. References were checked before removing the source, since changing sources clears even held models. The CPU test now loads VMA from the same library location as the live client and requires a real allocated tile range. CX reports one shared walkmesh range still held during eviction of the first fixture. Its triangle matches the cached tile geometry. Before the module edge only the tile plan holds the range. After CX drains the releases, both mesh and holder counts return to baseline.

An additional headless run used the installed base KEY through the session catalog for two jars, an attached light including a colour update, and a head. The CPU scene, installed models, offscreen jar, head and brazier, hidden three-present secondary-window check, headless input tests, 44 renderer checks, 23 tile-order checks, 152 palette rows and five creature network checks passed. The live check now requires resident CX models and matching worker and delivery counts. A new ordinary DensePerf run is pending. No performance conclusion follows from these checks.

**Remaining source changes to remove.** The checkout is clean, but the existing build still rewrites 16 intermediate copies. Resource code includes MtrFeed, TexRegistry, TexRegistry.Load, PltPalettes, ShaderResource and VanillaShader. Frame code includes FrameRegistry, FramePump, FrameDelta, SeamFrame, FrameHoist, ScreenOwner, AlloyGate, SeamDraw, AlloyRenderer and AlloyRenderer.DbPass. The build also substitutes the grass texture lookup for GrassField.Samplers. Inspect actual compiled inputs when verifying this requirement. Preserving the reference checkout alone does not establish an unchanged build. In particular, test a real shader override and include against CX's content-origin decision.

Still open are live changes to already resident assets, nested tile references and release, reference children and alternate models, residual Godot parsing and rig work, full mounted-content coverage, and ordinary live travel, equipment changes and rejoin. The revision check protects in-flight reads only.

## Remaining topics in order

1. Native object ownership, lifetime, duplicated render work, props and animation. Retain the game’s interaction and disclosure authority.
2. Native frame services, timing and renderer lifecycle. Remove semantic repacking and ensure CX receives its own native inputs directly.
3. Combat, effects and particles, including spawned and retiring visuals.
4. Terrain, camera and visibility.
5. Lighting, shadows, sky and atmosphere.
6. Selection, targeting, world feedback and deliberate UI ownership.
7. Graphics settings and final parity. Exercise content missing from DensePerf. Compare matched idle, walking, camera and busy phases with equal resolution and effective settings, four active point maps, comparable population and active NPC counts. Record frame time distributions, CPU and GPU scopes, screenshots and unresolved differences.

## Findings at baseline

Each label is the original audit classification. A status is a work state. The findings have different sizes.

| ID | Finding | Classification | Status |
| --- | --- | --- | --- |
| 01 | Server state and session transport | Keep | Preserve and verify |
| 02 | Renderer selection and failures | Live | Regression check |
| 03 | GDScript to C++ to .NET | Bridge | Open |
| 04 | Scene membership and admission | Duplicate | Open |
| 05 | Lifetime and identity | Bridge | Open |
| 06 | Frame ownership and synchronization | Bridge | CX registry and hidden ScreenOwner presents verified. Live synchronization pending |
| 07 | Desktop composition and display | Partial | Open |
| 08 | CX engine, shaders and actual draw | Live | Regression check |
| 09 | Custom frame assembly and resource policy | Bridge | Native CX view, pass and Vulkan recording verified in probes. Host policies and live checks remain |
| 10 | Renderer lifecycle beyond normal travel | Partial | Open |
| 11 | Resource selection and precedence | Duplicate | Session binding verified in b91 and b92. Full mounted-content coverage pending |
| 12 | Server resource changes and development reloads | Missing | Open |
| 13 | Model, supermodel and walkmesh preparation | Duplicate | Native IModelSource and per-placement owners tested. Remaining client preparation and live coverage open |
| 14 | Materials and texture format selection | Bridge | CX chooses format from native storage kinds. Material source, other paths and live checks open |
| 15 | Texture loading and residency | Duplicate | Preloads removed, native admission and model releases tested. Live churn and remaining source edits open |
| 16 | PLT palettes, dyes and item slot binding | Bridge | Backend rows and CX binding tested headlessly. Non-body bank choices and live output pending |
| 17 | Child reference models and alternate models | Missing | General model source connected. Nested references, alternate models and destruction open |
| 18 | Visual quality and recovery policy | Partial | Open |
| 19 | Custom material programs | Missing | CX shader reads tested. Program output pending |
| 20 | Actor installation and model plans | Duplicate | Open |
| 21 | Equipment and multi-piece attachment hierarchy | Partial | Open |
| 22 | Player and creature motion | Live | Regression check |
| 23 | Animation playback and skinning | Duplicate | Open |
| 24 | Head and gaze tracking | Partial | Open |
| 25 | Opacity, per-part visibility and material effects | Partial | Open |
| 26 | Retained visual fades on removal | Missing | Open |
| 27 | Gore, death and replacement models | Verify | Open |
| 28 | Prop placement, doors and state changes | Partial | Open |
| 29 | Dropped and ground items | Missing | Open |
| 30 | Static scenery and door classification | Partial | Open |
| 31 | Cast, impact and attached visual effects | Missing | Open |
| 32 | Persistent area visuals | Missing | Open |
| 33 | Projectiles, ranged attacks and linked impacts | Missing | Open |
| 34 | Footsteps, carried lights and secondary effects | Missing | Open |
| 35 | Model sprite particles | Live | Regression check |
| 36 | Animated emitter parameters and detonation | Missing | Open |
| 37 | Destruction chunks | Missing | Open |
| 38 | Beams, halos and flare enrollment | Missing | Open |
| 39 | Actual combat and animated equipment | Verify | Open |
| 40 | Tile placement and main lights | Live | Regression check |
| 41 | Terrain meshes, LOD, collision and lighting | Duplicate | Open |
| 42 | Border terrain and source-light flames | Missing | Open |
| 43 | Tile exploration and fog of war | Missing | Open |
| 44 | Roof, second story and door fades | Missing | Open |
| 45 | Camera obstruction cutaway | Missing | Open |
| 46 | Follow and detached cameras | Partial | Open |
| 47 | Hit testing, interaction, motion and visibility authority | Keep | Preserve and verify |
| 48 | Ground cover and grass textures | Partial | Open |
| 49 | Water, reflections and transparency | Verify | Open |
| 50 | Area sun, ambient, fog and attenuation | Partial | Open |
| 51 | Local light selection and fixture ownership | Duplicate | Open |
| 52 | Dynamic sun and point shadows | Live | Regression check |
| 53 | Custom shadow scheduling and budgets | Bridge | Open |
| 54 | Overhead sky visibility and rain occlusion | Missing | Open |
| 55 | Lightmap and mesh chart work | Partial | Open |
| 56 | Sky models and transitions | Missing | Open |
| 57 | Area environment map | Missing | Open |
| 58 | Weather, precipitation and surface accumulation | Missing | Open |
| 59 | Ground mist, airborne particles and lamp dust | Missing | Open |
| 60 | Wind, gusts and flexible meshes | Partial | Open |
| 61 | Blindness and light restrictions | Partial | Open |
| 62 | HUD, controls, menus and map | Keep | Preserve and verify |
| 63 | 3D previews outside the main world | Partial | Open |
| 64 | Spell and feat targeting | Bridge | Open |
| 65 | Glow selection | Bridge | Open |
| 66 | Outline and non-glow styles | Missing | Open |
| 67 | World action and walking markers | Missing | Open |
| 68 | Trap geometry and trigger highlighting | Missing | Open |
| 69 | Frame delta for temporal effects | Partial | Open |
| 70 | Shader runtime data | Partial | Open |
| 71 | Resolution, scaling, frame pacing and antialiasing | Partial | Open |
| 72 | Graphics menu and quality changes | Partial | Open |
| 73 | Conditional passes and reference-image parity | Verify | Open |
| 74 | Performance attribution | Verify | Open |
