<a id="top"></a>

# Alloy capability inventory

> **Original snapshot.** See [current handoffs and exceptions](HANDOFF.md) for subsequent changes. Finding 15A now has an approved standalone ownership setting and passing loader and Vulkan checks.

NWNAnalog   /   perf/alloy-renderer   /   18 December 2026

**102 findings** across 74 original topics and 28 narrower checks. The counts describe overlapping questions. They cannot be used as a completion percentage.

[Incident](#incident) · [Ownership](#frame) · [Priorities](#order) · [Live evidence](#evidence) · [Findings](#inventory) · [47 registrations](#registry) · [30 calls](#abi) · [Build exceptions](#build) · [Method](#method)

<a id="incident"></a>

## Who decodes the texture?

**The original game owns nothing in this client.** NWNAnalog supplies the encoded bytes. CX parses the header and normally decodes the pixels. For the failed request nobody produced pixels. Godot did not receive the job and the original NWN executable was never asked to decode it.

In the original plugin, `RasterReader.Initialize` sets `_own = _armed && mode == 2` after installing both game hooks. The standalone startup never establishes that state. The field defaults to false. It is a configuration flag, not a check for a running game.

**What failed.** `PrepareTga` returns early for `t.Beyond && !_own`. `Beyond` means a color map or a type 11 grayscale RLE image. The ordinary TGA path can work. Here the header reached the guard and the function returned before `DecodeTga`. The error text describes the plugin’s normal arrangement and is misleading in this client.

[RasterReader.cs:33](../references/cx/managed/Alloy/RasterReader.cs#L33) · [RasterReader.cs:169](../references/cx/managed/Alloy/RasterReader.cs#L169) · [RasterReader.Decode.cs:57](../references/cx/managed/Alloy/RasterReader.Decode.cs#L57) · [TexRegistry.Load.cs:572](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L572)

**Why play stopped.** A texture worker returned the refusal. `LiveClient.Draw` checked `TexturesReady`, which ran the start callbacks. `TexRegistry.Tick` processed the failed receipt in `FileArrival`. The host’s generated loader records the failure and throws. The mounted session reached its UI and then ended without a confirmed world present. This failure is distinct from the earlier window alignment problem.

**Which file.** The only installed NWSync match found for `wspsc_031_s` is the specular map named as `texture2` in `wspsc_031.mtr`. The uncompressed type 1 TGA is 512 × 512 with 8-bit indices and a 256-entry, 24-bit palette. Its 262,956 bytes match the cached copy, SHA-1 `ef38300c9bdf276ecbbd2c305cae1869d7ca394e`. The one mounted manifest and three model reads match the same installed set. No digest of the actual failed lookup was recorded. This strongly identifies the asset while leaving runtime aliases unresolved.

**Decisive check.** Supply standalone ownership explicitly at the existing CX raster entry. Preserve the engine-hook rules for plugin mode. Log the winning input, compare decoded colors and alpha, check the uploaded mip chain, and require a visible world after rejoining the same area. Exercise type 11 separately. Use corrupt input as a negative control. No alternate decoder, placeholder or lower-priority copy should hide a failure.

[build-cx-resources.ps1:118](../alloy-host/build-cx-resources.ps1#L118) · [InstalledTextures.cs:57](../alloy-host/InstalledTextures.cs#L57) · [LiveClient.cs:218](../alloy-host/LiveClient.cs#L218) · [Failure log · line 28](../godot-client/reports/alloy-browser-20261218-205126.engine.log#L28) · [Manifest count](../godot-client/reports/alloy-browser-20261218-205126.native.json#L2955) · [Model reads](../godot-client/reports/alloy-browser-20261218-205126.native.json#L33728)

<a id="frame"></a>

## Who owns the frame?

**CX already does real rendering.** Its scene database, model parser, animation, mesh arena, draw recipes, Vulkan command recording, device and world presentation are in use. The ordinary client disables the Godot root 3D viewport. No Godot draw-list conversion or CPU world image copy was identified.

**The handoff is incomplete.** Game code still scans nodes for admission, builds actor and terrain information, controls some resources, schedules shadows, packs targeting and selection, supplies frame time and orchestrates the frame. The 30 extension calls expose a language boundary. The duplicate decisions on either side are the work to investigate.

**The UI is separate.** Godot owns the main window, desktop, input and some 3D preview subviews. CX presents through its own surface under that transparent HUD. A visible HUD is insufficient evidence of a world present. Session authority, legal visibility, combat results, collision and navigation remain game responsibilities.

**Startup matters.** Registration, attachment, installation and use are four different events. The host executes CX registration and attachment. The original executable’s hook-install walk is separate. Some installations become unnecessary because the host supplies database records directly. Others leave a reader, event source or callback unconfigured. Check the producers individually.

[AlloyRenderer.cs:272](../references/cx/managed/Alloy/AlloyRenderer.cs#L272) · [AlloyRenderer.cs:400](../references/cx/managed/Alloy/AlloyRenderer.cs#L400) · [WorldDraw.cs:22](../alloy-host/WorldDraw.cs#L22) · [WorldDraw.cs:174](../alloy-host/WorldDraw.cs#L174) · [SecondaryWindow.cs:41](../alloy-host/SecondaryWindow.cs#L41) · [alloy/live_world.gd:124](../godot-client/tools/alloy/live_world.gd#L124)

<a id="order"></a>

## What to resolve first

**1 · Enter the failing area (15A).** Fix ownership at the CX boundary first. Retest the same content from a cold cache and through travel. Require a visible world and a clean failure on malformed input.

**2 · Keep that world visible (06–07, 69).** Use secondary display selection only for initial placement. Move, maximize, restore, toggle fullscreen and change DPI. Verify both the composed image and the Vulkan extent. A skipped fixture cannot count as success.

**3 · Prove resource ownership (11–19B).** Check real material choices, references, eviction, aliases, previews and source changes, including repeated dependents. Retire duplicate resource preparation only after the native consumers have their inputs.

**4 · Complete one visible object lifetime at a time (20–45, 63–68).** Start with a dropped item, then a door, then one cast through projectile and impact. Repeat through removal and travel. Trace ownership to the backend event, native ID and final release.

**5 · Verify the rendered scene (46–61, 70–73C).** Test occlusion and shadows, then sky, weather, lighting, AA and post settings in controlled areas. Capture which passes really ran and compare pixels with the same camera.

**6 · Compare performance (74).** Match actual workload and quality. For each handoff disable the old renderer-only producer, repeat the same scene and record CPU, GPU and frame pacing. Keep gameplay data required for interaction. No fallback renderer should be activated by these checks.

<a id="evidence"></a>

## What the live evidence establishes

**DensePerf b94 · local, 1280 × 800.** At the first checkpoint CX had presented 258 frames. It showed 100 tiles, 48 actors, 811 actor pieces, 80 props, 48 local lights, four bound point maps, four sun cascades and 2,721 GPU particles. The checkpoint reported 73 textures, 65 worker model parses and 65 resident models. It recorded zero successful MTR payloads and zero separate WOK reads. Those last two paths need other content.

**Scope.** Entry, travel and rejoin completed. The report recorded no missing particle textures, Vulkan faults or skipped draws and the final area owners were released. The checks included movement, hover, tab selection, examine and a canceled targeting preview. That does not exercise a full attack, spell impact or every shadow and material path.

| Phase | Frames | Mean ms | p95 ms | p99 ms | FPS from mean |
| --- | --- | --- | --- | --- | --- |
| idle | 120 | 15.834 | 18.972 | 20.985 | 63.2 |
| walk | 82 | 17.120 | 20.715 | 34.520 | 58.4 |
| orbit | 120 | 14.680 | 17.370 | 18.944 | 68.1 |
| busy | 140 | 16.069 | 19.503 | 21.748 | 62.2 |

**Timing limits.** These are wall-frame samples, with FPS calculated as 1,000 divided by mean milliseconds. Walking averaged 1.29 ms slower than idle in this short run. With only 82 samples its p99 is sensitive to individual frames. No matched successful Godot run establishes a speed advantage or the cause of the difference.

**Windows and screenshots.** The b94 Alloy and b96 Godot images both show a dark triangle at the same bend. The cause is open. Exposure, water, grass and flame appearance also differ. The b96 Godot run lost its secondary display and is excluded from timing. Earlier window tests exposed movement failures and the desktop behind the HUD. The b99 exercise stopped at its requirement for a windowed client and two suitable secondary monitors. The current live code no longer requires that arrangement. A successful full sequence remains outstanding.

[Local Alloy data](../godot-client/reports/alloy-live-b94.native.alloy.json) · [Alloy image](../godot-client/reports/alloy-live-b94.native.alloy.2-map.png) · [Godot image](../godot-client/reports/godot-live-b96.native.png) · [Window test](../godot-client/reports/alloy-live-b99.native.alloy.json)

<a id="inventory"></a>

## Findings by subsystem

| Status | Count | How to read it |
| --- | --- | --- |
| Failed | 1 | The running client rejected a real input. |
| Missing | 37 | No live producer or required binding was found. |
| Partial | 28 | A usable path exists with specific missing cases. |
| Host | 11 | NWNAnalog supplies or duplicates behavior that CX also owns. |
| Verify | 15 | Code is reachable or plausible. Effective output is unproven. |
| Live | 7 | A live run demonstrated the specific behavior described. |
| Game | 3 | This responsibility belongs to gameplay or the UI. Keep its authority. |

**Reading a finding.** The first paragraph describes current behavior. The check is a proposed test. “Live” applies only to the behavior named. “Host” calls out decisions or duplication worth reviewing. A missing producer may be a single input to an otherwise functioning pass.

[Session and frame ownership](#area-0) · [Assets and shader programs](#area-1) · [Characters and placeables](#area-2) · [Combat, effects and particles](#area-3) · [Terrain, visibility and cameras](#area-4) · [Lighting, sky and weather](#area-5) · [Interface and feedback](#area-6) · [Quality, performance and evidence](#area-7)

<a id="area-0"></a>

### Session and frame ownership

<a id="item-01"></a>

#### 01 · Server authority and disclosure — Game

The session supplies network state, movement and events. CX draws accepted objects. The renderer cannot determine which creatures the server permits a player to see.

**Check** · Hide, reveal and remove a moving target. Check that no mesh, light, shadow or pick survives disclosure loss.

[native-session-host.cjs:891](../godot-client/tools/native-session-host.cjs#L891) · [raw-world-frames.cjs:10](../godot-client/tools/raw-world-frames.cjs#L10) · [raw-visual-events.cjs:3](../godot-client/tools/raw-visual-events.cjs#L3)

<a id="item-02"></a>

#### 02 · Renderer selection and error handling — Live

Alloy disables the root Godot 3D view. A renderer error is reported to the session. The server-enabled run demonstrates that a fault can end play. LocalOnly disables server browsing independently of the renderer.

**Check** · Start both backends separately. Force an asset refusal and verify that no second world renderer starts.

[alloy/live_world.gd:46](../godot-client/tools/alloy/live_world.gd#L46) · [native-session-host.cjs:105](../godot-client/tools/native-session-host.cjs#L105) · [server-endpoint.mjs:17](../godot-client/tools/server-endpoint.mjs#L17)

<a id="item-03"></a>

#### 03 · Native call surface — Host

The extension exposes 30 calls including a catalog test and two diagnostics. It marshals IDs, scalars, names and callbacks. The presentation layer also decides membership and reconstructs some state. The language boundary alone does not explain frame time.

**Check** · Measure calls and payloads for a stationary versus moving crowd. Trace where each render decision originated.

[alloy.cpp:404](../godot-client/tools/alloy/alloy.cpp#L404) · [alloy.cpp:488](../godot-client/tools/alloy/alloy.cpp#L488) · [LiveClient.cs:128](../alloy-host/LiveClient.cs#L128)

<a id="item-04"></a>

#### 04 · Scene admission and dirty updates — Host

CX has scene records and dirty lists. Our presenter also scans Godot objects, checks installation, parent and visibility, then maintains its own placed and actor sets. This can delay or omit valid content.

**Check** · Trace one entity from authorized appearance to its first draw. Remove dependence on a visible Godot node while retaining the hit proxy.

[alloy/live_world.gd:36](../godot-client/tools/alloy/live_world.gd#L36) · [alloy/live_world.gd:130](../godot-client/tools/alloy/live_world.gd#L130) · [DbFeed.cs](../references/cx/managed/Alloy/Db/DbFeed.cs)

<a id="item-05"></a>

#### 05 · Object identity and destruction — Partial

The host associates network IDs and generations with DbIds. CX destroys linked model pieces. Travel and rejoin released area resources in b94. Late changes, reuse of an ID and hidden replacements remain separate risks.

**Check** · Reuse an ID across an area change and send a stale update. Check object, model, mesh and texture references before clearing the source.

[LiveProps.cs:61](../alloy-host/LiveProps.cs#L61) · [LiveActors.cs:402](../alloy-host/LiveActors.cs#L402) · [ObjectSlots.cs:201](../references/cx/managed/Alloy/Seam/ObjectSlots.cs#L201)

<a id="item-06"></a>

#### 06 · Start, draw, present and retirement — Host

CX runs Start, PrePresent, SeamDraw, the world pass, Vulkan submission and ScreenOwner presentation. NWNAnalog still decides when to request a frame and invokes the phases. The UI runs on a second presentation path.

**Check** · Trace one normal frame and one late texture request. Count acquisitions, resolves, submissions, presents and frame advances independently.

[WorldDraw.cs:22](../alloy-host/WorldDraw.cs#L22) · [WorldDraw.cs:174](../alloy-host/WorldDraw.cs#L174) · [LiveClient.cs:199](../alloy-host/LiveClient.cs#L199) · [InstalledTextures.cs:53](../alloy-host/InstalledTextures.cs#L53)

<a id="item-07"></a>

#### 07 · Game window, monitor changes and fullscreen — Partial

CX presents through its own Win32 surface under the transparent Godot HUD. When the surfaces lose alignment the desktop can show through. The current client tracks the Win32 client rectangle and flags a stale swapchain after resize. Successful move, maximize and fullscreen coverage is still missing.

**Check** · Inspect the composited image after move, maximize, fullscreen, restore, minimize and DPI changes. Verify the actual swapchain extent and uninterrupted session.

[SecondaryWindow.cs:41](../alloy-host/SecondaryWindow.cs#L41) · [SecondaryWindow.cs:125](../alloy-host/SecondaryWindow.cs#L125) · [LiveClient.cs:205](../alloy-host/LiveClient.cs#L205) · [alloy/live_check.gd:122](../godot-client/tools/alloy/live_check.gd#L122)

<a id="item-08"></a>

#### 08 · Actual Vulkan world renderer — Live

CX builds recipes, batches, shaders and Vulkan commands. The b94 scene rendered and presented. No conversion of Godot draw lists or transfer of a CPU world image was found. The compiled source exceptions appear in the build appendix.

**Check** · Recheck with a pass trace and an independent capture of the world plus HUD, including an interior and custom content.

[NWNAnalog.AlloyHost.csproj:24](../alloy-host/NWNAnalog.AlloyHost.csproj#L24) · [WorldDraw.cs:174](../alloy-host/WorldDraw.cs#L174) · [AlloyRenderer.VkPasses.cs:53](../references/cx/managed/Alloy/AlloyRenderer.VkPasses.cs#L53)

<a id="item-09"></a>

#### 09 · View admission and resource policy — Host

The host requests a single perspective world view, checks texture readiness, schedules shadows and provides separate unlit G-buffer attachments to avoid alias faults. Multi-view support cannot be inferred from the world draw.

**Check** · Run empty and fully lit rooms, cross a texture boundary and compare memory use, render targets and per-view work.

[WorldDraw.cs:49](../alloy-host/WorldDraw.cs#L49) · [WorldDraw.cs:149](../alloy-host/WorldDraw.cs#L149) · [build-cx-resources.ps1:203](../alloy-host/build-cx-resources.ps1#L203)

<a id="item-10"></a>

#### 10 · Services, reload and device lifecycle — Partial

The extracted startup calls RenderPasses.Register and PassRegistry.Attach. The original game’s separate Install walk does not run. Registered passes can still lack their engine data. Module retirement is exercised. Device loss and full recreation are unproven.

**Check** · Count active producers after rejoin and graphics context recreation. Check for stale descriptors, callbacks and old content programs.

[AlloyRenderer.cs:272](../references/cx/managed/Alloy/AlloyRenderer.cs#L272) · [AlloyRenderer.cs:400](../references/cx/managed/Alloy/AlloyRenderer.cs#L400) · [WorldDraw.cs:22](../alloy-host/WorldDraw.cs#L22) · [LiveClient.cs:270](../alloy-host/LiveClient.cs#L270)

<a id="area-1"></a>

### Assets and shader programs

<a id="item-11"></a>

#### 11 · One authoritative resource winner — Partial

Live areas now use the mounted session catalog. Only the standalone model test explicitly opens a KEY. KEY/BIF, ERF, loose precedence and typed aliases have fixture coverage. A mixed public module with NWSync, HAK and overrides still needs end-to-end proof.

**Check** · Place different versions of one model and texture in each source. Confirm the winning bytes, lookup origin and rendered result, then travel.

[SessionCatalog.cs:25](../alloy-host/SessionCatalog.cs#L25) · [SessionModels.cs:74](../alloy-host/SessionModels.cs#L74) · [resource_catalog.gd](../godot-client/systems/native_data/resource_catalog.gd) · [CatalogProbe.cs:25](../alloy-host/CatalogProbe.cs#L25)

<a id="item-12"></a>

#### 12 · Change an asset that is already visible — Missing

A server alias updates the catalog and may refresh a Godot terrain texture. In-flight model validity is checked. No complete live path invalidates already resident CX models, their supermodel dependents, recipes, texture slots and programs together.

**Check** · Change and then clear an alias while two objects share the resource. Confirm a late worker cannot publish the old version.

[native_session_world.gd:2479](../godot-client/native_session_world.gd#L2479) · [SessionModels.cs:91](../alloy-host/SessionModels.cs#L91) · [ModelCache.cs](../references/cx/managed/Alloy/Mdl/ModelCache.cs) · [TexRegistry.Load.cs:314](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L314)

<a id="item-12A"></a>

#### 12A · Development reload and live replacement — Missing

The original model reload code can rebuild dependents, including referenced objects. Development asset changes in NWNAnalog have no equivalent complete CX notification in the extension. A fresh load on the next area is insufficient.

**Check** · Edit an equipped part, a tile, its texture and an included shader in place. Verify bounds, poses, slots and shadows after replacement.

[native_session_world.gd:2211](../godot-client/native_session_world.gd#L2211) · [ModelHotReload.cs:399](../references/cx/managed/Alloy/Seam/ModelHotReload.cs#L399) · [alloy.cpp:414](../godot-client/tools/alloy/alloy.cpp#L414)

<a id="item-13"></a>

#### 13 · Models, inheritance and walkmeshes — Live

The session implements IModelSource. CX owns MdlParser, ModelCache and supermodel links. The live synchronous model and walkmesh reads are rejected. b94 recorded 65 worker parses and 65 resident models. Its separate walkmesh count was zero.

**Check** · Retain the portable WOK and damaged-supermodel tests. Exercise a live tile with a separate floor and confirm collision and release.

[SessionModels.cs:15](../alloy-host/SessionModels.cs#L15) · [SessionCatalog.cs:46](../alloy-host/SessionCatalog.cs#L46) · [LiveArea.cs:79](../alloy-host/LiveArea.cs#L79) · [CatalogModelProbe.cs:152](../alloy-host/CatalogModelProbe.cs#L152)

<a id="item-13A"></a>

#### 13A · Native model ownership under churn — Partial

Props, actor pieces, lamps and tiles have per-placement references. Model eviction and reacquisition work in fixture tests. Godot still prepares supporting scene data. There is no proof yet for rapid replacement under sustained pressure.

**Check** · Track peak holders, idle eviction and reacquisition during repeated gear swaps and travel. Check counts before the cache is reset.

[LiveActors.cs:110](../alloy-host/LiveActors.cs#L110) · [LiveLights.cs](../alloy-host/LiveLights.cs) · [LiveProps.cs:67](../alloy-host/LiveProps.cs#L67) · [CatalogModelProbe.cs:140](../alloy-host/CatalogModelProbe.cs#L140)

<a id="item-14"></a>

#### 14 · Format selection, material rules and TXI — Partial

CX ranks storage and format using TexLoad.Pick. Recipes and MtrFeed can consume original material bytes and sampler instructions. Actor slot choices still originate in gameplay preparation. Mixed material rules and procedural textures need visual comparison.

**Check** · Use identical names in different containers with an MTR, TXI and a cycle sheet. Check texture identity, sampler state and animation.

[TexLoad.cs:28](../references/cx/managed/Alloy/TexLoad.cs#L28) · [CatalogRaster.cs:9](../alloy-host/CatalogRaster.cs#L9) · [InstalledTextures.cs:163](../alloy-host/InstalledTextures.cs#L163) · [MtrFeed.cs:210](../references/cx/managed/Alloy/MtrFeed.cs#L210)

<a id="item-14A"></a>

#### 14A · Selected formats versus actual decoders — Partial

The winner list includes KTX, DDS, 4PC and TGA. Our raster reader accepts only DDS and TGA plus the distinct PLT route. Selection support by itself does not establish a compatible CX decoder for every winner. The ordinary 2D slot rejects multi-face DDS.

**Check** · Test a winning KTX and 4PC explicitly. Distinguish an upstream limitation from a missing input and check that an unrelated lower file is never substituted.

[TexLoad.cs:29](../references/cx/managed/Alloy/TexLoad.cs#L29) · [InstalledTextures.cs:170](../alloy-host/InstalledTextures.cs#L170) · [TexRegistry.Load.cs:617](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L617)

<a id="item-15"></a>

#### 15 · Texture streaming and residency — Partial

Area-wide host preloads are gone. CX owns references, decode workers, uploads and revisions. The current host still reads entire encoded textures on the session thread and waits for outstanding work before accepting frames.

**Check** · Measure cold entry, on-screen gear changes and late emitter requests. Separate source I/O, decoding, upload and admission stalls.

[InstalledTextures.cs:53](../alloy-host/InstalledTextures.cs#L53) · [InstalledTextures.cs:163](../alloy-host/InstalledTextures.cs#L163) · [build-cx-resources.ps1:69](../alloy-host/build-cx-resources.ps1#L69) · [TexRegistry.Load.cs:157](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L157)

<a id="item-15A"></a>

#### 15A · Color-mapped and grayscale RLE TGA — Failed

The client stopped on wspsc_031_s. Its installed match is a color-mapped type 1 TGA. The CX reader parsed the header and rejected the ownership check before decoding. Type 11 grayscale RLE shares the guard but was not separately observed failing. See the incident analysis.

**Check** · Use the exact winning bytes plus valid indexed and type 11 fixtures. Check pixels, alpha, mip upload and a world present. Corrupt data must still fail visibly.

[RasterReader.cs:33](../references/cx/managed/Alloy/RasterReader.cs#L33) · [RasterReader.cs:164](../references/cx/managed/Alloy/RasterReader.cs#L164) · [RasterReader.Decode.cs:57](../references/cx/managed/Alloy/RasterReader.Decode.cs#L57) · [TexRegistry.Load.cs:572](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L572) · [RasterReader.cs:169](../references/cx/managed/Alloy/RasterReader.cs#L169) · [build-cx-resources.ps1:118](../alloy-host/build-cx-resources.ps1#L118) · [InstalledTextures.cs:57](../alloy-host/InstalledTextures.cs#L57) · [LiveClient.cs:218](../alloy-host/LiveClient.cs#L218)

<a id="item-15B"></a>

#### 15B · Priority texture previews and source tracking — Missing

The generated loader hardcodes fast=false, stores encoded catalog bytes and bypasses native location reads and source-change detection. CX has a priority path, preview receipts, full replacements and source tracking. The host supplies no equivalent live evidence.

**Check** · Load a large eligible DDS beside a TGA and PLT. Trace first visibility, preview replacement and final full-quality image. Never count a preview as final.

[build-cx-resources.ps1:69](../alloy-host/build-cx-resources.ps1#L69) · [TexRegistry.Load.cs:157](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L157) · [TexRegistry.Load.cs:302](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs#L302)

<a id="item-15C"></a>

#### 15C · Native read locations and NWSync — Verify

CX can read supported typed file locations on workers and has an NWSync reader. Its normal lookup relies on the original resource manager. Our session resolves and copies resources itself. An installed archive test cannot prove the NWSync or compressed archive path.

**Check** · Audit storage kind, successful raw byte count and winning source for a synchronized-only asset. Verify cancellation at disconnect.

[ResLocate.cs:79](../references/cx/managed/Alloy/ResLocate.cs#L79) · [TexLoad.Read.cs:195](../references/cx/managed/Alloy/TexLoad.Read.cs#L195) · [RenderPasses.cs:336](../references/cx/managed/Alloy/Core/RenderPasses.cs#L336) · [SessionCatalog.cs:48](../alloy-host/SessionCatalog.cs#L48)

<a id="item-16"></a>

#### 16 · PLT master palettes and dyes — Partial

CX builds and uploads the seven-slot master, resolves PLT layers and consumes ten global dye rows. Captured schemes and fixture pixels have coverage. Item overrides, non-body banks and live recoloring under equipment changes need direct output evidence.

**Check** · Show two actors using one PLT in different colors, swap an item, update one dye and remove each wearer independently.

[PltPalettes.cs:65](../references/cx/managed/Alloy/Db/PltPalettes.cs#L65) · [InstalledPalettes.cs:6](../alloy-host/InstalledPalettes.cs#L6) · [LiveActors.cs:180](../alloy-host/LiveActors.cs#L180) · [palette_inputs_test.gd:114](../godot-client/tools/alloy/palette_inputs_test.gd#L114)

<a id="item-17"></a>

#### 17 · Referenced objects and attachment links — Missing

CX can create a real child object from a reference node. The host builds object trees without binding PartTree.OnReference. Ordinary equipment grafts do not create the reference child or populate its PartRefObj link.

**Check** · Place a parent with a nested moving child and attached light. Confirm inherited transform, visibility, animation and recursive release.

[PartTree.cs:116](../references/cx/managed/Alloy/Db/PartTree.cs#L116) · [ObjectFns.cs:27](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L27) · [ObjectFns.cs:314](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L314) · [LiveProps.cs:67](../alloy-host/LiveProps.cs#L67)

<a id="item-17A"></a>

#### 17A · Nested tile references — Partial

CX expands tile references inline through ResolveModel. The default resolver acquires a model per occurrence. PartTree.Free clears parts and mesh ranges, and TileBuild releases the root. No paired release was identified for those nested acquisitions. This is a lifetime risk pending a measured reference count. Missing or over-depth children can be skipped.

**Check** · Prove or disprove a leak with repeated submodels, a missing child and a cycle. Inspect live part and model counts before detaching the catalog.

[PartTree.cs:25](../references/cx/managed/Alloy/Db/PartTree.cs#L25) · [PartTree.cs:134](../references/cx/managed/Alloy/Db/PartTree.cs#L134) · [PartTree.cs:203](../references/cx/managed/Alloy/Db/PartTree.cs#L203) · [TileBuild.cs:188](../references/cx/managed/Alloy/Db/TileBuild.cs#L188) · [LiveArea.cs:79](../alloy-host/LiveArea.cs#L79)

<a id="item-17B"></a>

#### 17B · Authored model LODs — Missing

ObjectFns can parse resource type 2078, acquire alternate models and publish distances to DbAnim. Live allocation does not publish these alternate records. Automatic mesh simplification is a different feature.

**Check** · Cross both thresholds repeatedly with different silhouettes and an animated character. Inspect selected model, shadow caster, hysteresis and release.

[ObjectFns.cs:76](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L76) · [ObjectFns.cs:158](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L158) · [DbAnim.Lod.cs:134](../references/cx/managed/Alloy/Db/DbAnim.Lod.cs#L134) · [LiveProps.cs:67](../alloy-host/LiveProps.cs#L67)

<a id="item-18"></a>

#### 18 · Unsupported or damaged content — Partial

A malformed winning MDL is refused in the fixture even when a lower copy exists. Worker failures can terminate the client. Missing assets, corrupt assets and a decoder left unarmed currently converge on similar user-visible failures.

**Check** · Include the resource type, winning source, owning object and failure stage in diagnostics. Confirm safe cleanup on a partial load, with no renderer change.

[CatalogModelProbe.cs:168](../alloy-host/CatalogModelProbe.cs#L168) · [build-cx-resources.ps1:116](../alloy-host/build-cx-resources.ps1#L116) · [LiveClient.cs:32](../alloy-host/LiveClient.cs#L32)

<a id="item-19"></a>

#### 19 · Custom shader pairs and material registration — Partial

MtrFeed warms shader text and DrawRecipe calls ContentPrograms.Register. This corrects the earlier missing-registration diagnosis. The headless fixture reads two shader strings. DensePerf reported zero successful material payloads at the first checkpoint, so it cannot prove a custom pair drew.

**Check** · Supply a valid vertex and fragment pair with a distinctive output and texture. Check the selected program, bindings and pixels across rejoin.

[MtrFeed.cs:234](../references/cx/managed/Alloy/MtrFeed.cs#L234) · [DrawRecipe.cs:871](../references/cx/managed/Alloy/Db/DrawRecipe.cs#L871) · [ContentPrograms.cs:101](../references/cx/managed/Alloy/Core/ContentPrograms.cs#L101) · [CatalogProbe.cs:53](../alloy-host/CatalogProbe.cs#L53)

<a id="item-19A"></a>

#### 19A · Shader origin, overrides and includes — Missing

The build redirects byte reads to the catalog, but VanillaShader.FromContent still asks ResLocate.WinningKind. With no original engine resource manager that lookup can report zero. A content-only override may be skipped even when its text is available.

**Check** · Compare the same shader in a base archive and a content layer. Include a second override, verify the actual splice and repeat after clearing it.

[VanillaShader.cs:150](../references/cx/managed/Alloy/Core/VanillaShader.cs#L150) · [VanillaShader.cs:221](../references/cx/managed/Alloy/Core/VanillaShader.cs#L221) · [VanillaShader.cs:402](../references/cx/managed/Alloy/Core/VanillaShader.cs#L402) · [ResLocate.cs:120](../references/cx/managed/Alloy/ResLocate.cs#L120) · [build-cx-resources.ps1:147](../alloy-host/build-cx-resources.ps1#L147)

<a id="item-19B"></a>

#### 19B · Shader cold start and hot replacement — Verify

The cold prewarm path can reach included library lookup. Our catalog enforces owner-thread access. Existing warm-cache success does not settle that race. CX also distinguishes text, opt-in SPIR-V and stale compiled programs.

**Check** · Run a cold content module with an overridden library. Record lookup threads, active stage identity, shader rejections and the next module’s identities.

[AlloyRenderer.VkColour.cs:498](../references/cx/managed/Alloy/AlloyRenderer.VkColour.cs#L498) · [ShaderSource.cs:98](../references/cx/managed/Alloy/Core/ShaderSource.cs#L98) · [ShaderBinary.cs:52](../references/cx/managed/Alloy/Core/ShaderBinary.cs#L52) · [Programs.cs:39](../references/cx/managed/Alloy/Programs.cs#L39) · [SessionCatalog.cs:35](../alloy-host/SessionCatalog.cs#L35)

<a id="area-2"></a>

### Characters and placeables

<a id="item-20"></a>

#### 20 · Creature assembly and duplicate preparation — Host

The actor installer now skips Godot materials, shadow helpers and emitter texture work for marked bundles. The presenter still reads piece plans from nodes and waits for rigs. Hidden mesh geometry and bones serve picking and gameplay.

**Check** · Profile a crowded join with render-only tasks unreachable. Verify hit bounds, animation cues, attachment points and published CX bodies.

[creature_stream.gd:567](../godot-client/systems/native_render/creature_stream.gd#L567) · [actor_instance.gd:441](../godot-client/systems/native_render/actor_instance.gd#L441) · [actor_instance.gd:686](../godot-client/systems/native_render/actor_instance.gd#L686) · [alloy/live_world.gd:175](../godot-client/tools/alloy/live_world.gd#L175)

<a id="item-21"></a>

#### 21 · Equipment, anchors and hot swaps — Partial

CX has linked pieces, attachment lookup and recursive teardown. Existing grafts can resolve an anchor on an earlier piece. The live piece input lacks an explicit parent identity for ambiguous anchors. Palette and material changes primarily happen during assembly.

**Check** · Equip and replace a bow, shield and colored armor mid-animation. Check duplicate anchor names, hand changes and release of the old item.

[LiveActors.cs:110](../alloy-host/LiveActors.cs#L110) · [LiveActors.cs:180](../alloy-host/LiveActors.cs#L180) · [ObjectSlots.Xform.cs:314](../references/cx/managed/Alloy/Seam/ObjectSlots.Xform.cs#L314) · [alloy.cpp:432](../godot-client/tools/alloy/alloy.cpp#L432)

<a id="item-22"></a>

#### 22 · Movement, facing and visual scale — Live

Game interpolation supplies position, yaw, scale and disclosure opacity. CX transforms the actor and attached pieces. DensePerf sampled the moving controlled actor and picked moving NPCs. It did not cover every transform or correction.

**Check** · Compare the accepted game pose with the submitted frame during a turn, server correction, teleport and ownership change.

[actor_instance.gd:97](../godot-client/systems/native_render/actor_instance.gd#L97) · [LiveActors.cs:266](../alloy-host/LiveActors.cs#L266) · [alloy/live_phases.gd:100](../godot-client/tools/alloy/live_phases.gd#L100)

<a id="item-23"></a>

#### 23 · Clip playback, skinning and game rigs — Partial

CX plays accepted clips and skins rendered pieces. The game still seeds queues, tracks cues and maintains bones for interaction. The Alloy path suppresses legacy skin uploads. Overlapping and interrupted runs need confirmation across both consumers.

**Check** · Exercise a reverse clip, interruption and layered attack while running. Compare hands, attachment transforms, sound cue count and the visible strike.

[model_rigs.gd:35](../godot-client/systems/model_rigs.gd#L35) · [model_rigs.gd:1571](../godot-client/systems/model_rigs.gd#L1571) · [LiveActors.cs:309](../alloy-host/LiveActors.cs#L309) · [DbAnim.Events.cs:40](../references/cx/managed/Alloy/Db/DbAnim.Events.cs#L40)

<a id="item-23A"></a>

#### 23A · Pose service and foot placement — Missing

The game skips its own foot placement in Alloy mode. CX has a separate pose service and before/after pose callbacks. The lifecycle entry for pose exposes statistics. I found no equivalent host service activation for foot IK, gait adjustment and reactions.

**Check** · Use stairs, slopes and turning in place. Inspect foot height, callbacks and contact frames before claiming the native solve is active.

[native_render/live_world.gd:1535](../godot-client/systems/native_render/live_world.gd#L1535) · [DbAnim.PoseLayer.cs:15](../references/cx/managed/Alloy/Db/DbAnim.PoseLayer.cs#L15) · [RenderPasses.cs:91](../references/cx/managed/Alloy/Core/RenderPasses.cs#L91) · [PoseService.cs:190](../references/cx/managed/Services/Anim/PoseService.cs#L190)

<a id="item-23B"></a>

#### 23B · Animation from an add-in model — Missing

An additive playback flag is not the name or lifetime of an alternate animation model. CX can load an add-in model. The host checks clips against the current body and its ancestors.

**Check** · Play a clip present only in a separate model, then replace the actor. Verify the clip source and cache references.

[DbAnim.Api.cs:29](../references/cx/managed/Alloy/Db/DbAnim.Api.cs#L29) · [LiveActors.cs:334](../alloy-host/LiveActors.cs#L334) · [alloy.cpp:439](../godot-client/tools/alloy/alloy.cpp#L439)

<a id="item-24"></a>

#### 24 · Head and gaze tracking — Partial

Named parts, limits, range and owner IDs reach CX. b94 recorded active tracking. Arbitrary effect targets, replacement during a look and duplicate game-side calculations remain unverified.

**Check** · Move the target past the angle limit, conceal it, replace it and observe decay to neutral without another look request.

[LiveActors.cs:354](../alloy-host/LiveActors.cs#L354) · [DbAnim.LookAt.cs:55](../references/cx/managed/Alloy/Db/DbAnim.LookAt.cs#L55) · [model_rigs.gd:944](../godot-client/systems/model_rigs.gd#L944)

<a id="item-25"></a>

#### 25 · Part visibility, opacity and material effects — Partial

Body opacity reaches linked pieces. The game can also drive local alpha, part visibility, timed colors and texture changes. The host has no general post-placement channel for those operations.

**Check** · Apply invisibility to the actor and a temporary effect to one weapon. Clear them separately and verify color, alpha, hit state and shadow casting.

[ObjectSlots.Visual.cs:68](../references/cx/managed/Alloy/Seam/ObjectSlots.Visual.cs#L68) · [ObjectSlots.Tree.cs:37](../references/cx/managed/Alloy/Seam/ObjectSlots.Tree.cs#L37) · [ObjectTex.cs:152](../references/cx/managed/Alloy/Seam/ObjectTex.cs#L152) · [effect_world.gd:398](../godot-client/systems/native_render/effect_world.gd#L398) · [LiveActors.cs:266](../alloy-host/LiveActors.cs#L266)

<a id="item-26"></a>

#### 26 · Permitted departure fades — Missing

The game can distinguish immediate concealment from a visible departure fade. Current removal destroys the native actor at once. CX has opacity control, but lacks the remaining permitted visual lifetime here.

**Check** · Compare an authorized fade with a hard hide and immediate ID reuse. A hidden entity must never linger in the image.

[native_render/live_world.gd:1920](../godot-client/systems/native_render/live_world.gd#L1920) · [alloy/live_world.gd:135](../godot-client/tools/alloy/live_world.gd#L135) · [ObjectSlots.Visual.cs:68](../references/cx/managed/Alloy/Seam/ObjectSlots.Visual.cs#L68)

<a id="item-27"></a>

#### 27 · Corpse and special replacement poses — Verify

The game can substitute a manually posed dummy on death. CX supports local part transforms, but the substitute does not follow the normal actor plan and rig path. A successful standing character says little about this case.

**Check** · Check death, corpse replacement, disappearance and resurrection with equipment and shadows, including a model without the normal rig.

[actor_gore_model.gd:61](../godot-client/systems/native_render/actor_gore_model.gd#L61) · [native_render/live_world.gd:1546](../godot-client/systems/native_render/live_world.gd#L1546) · [ObjectSlots.Xform.cs:459](../references/cx/managed/Alloy/Seam/ObjectSlots.Xform.cs#L459)

<a id="item-28"></a>

#### 28 · Animated doors and stateful props — Partial

Generic place and pose work for props and doors. PlayAnimation looks up an actor body. No corresponding live prop clip route was found for opening, closing, use, damage or destruction.

**Check** · Use a real swinging door and a lootable chest. Check changing geometry, collision timing, animated lights and shadows.

[LiveProps.cs:95](../alloy-host/LiveProps.cs#L95) · [LiveActors.cs:320](../alloy-host/LiveActors.cs#L320) · [DbAnim.Api.cs:17](../references/cx/managed/Alloy/Db/DbAnim.Api.cs#L17) · [door_instance.gd:36](../godot-client/systems/native_render/door_instance.gd#L36)

<a id="item-29"></a>

#### 29 · Dropped and ground items — Missing

The presenter admits actors and two prop classes. It omits ground item type 6. An equipped model or inventory icon does not create the pickup in the world.

**Check** · Drop two distinct items, inspect them, hover and pick them up. Check visibility, model ownership and prompt removal.

[creature_stream.gd:163](../godot-client/systems/native_render/creature_stream.gd#L163) · [alloy/live_world.gd:124](../godot-client/tools/alloy/live_world.gd#L124) · [LiveProps.cs:95](../alloy-host/LiveProps.cs#L95)

<a id="item-30"></a>

#### 30 · Static scenery and door classification — Missing

The host validates prop kind, then creates a generic model. It does not use the dedicated static placement option or assign the door class used by CX fades. Static placement would be wrong for mobile objects.

**Check** · Compare fixed scenery, a moving prop and an obstructing door. Check actual CX class, static participation and gameplay selection.

[LiveProps.cs:95](../alloy-host/LiveProps.cs#L95) · [DbFeed.Records.cs:463](../references/cx/managed/Alloy/Db/DbFeed.Records.cs#L463) · [HitFeed.cs:50](../references/cx/managed/Alloy/Db/HitFeed.cs#L50) · [TileBuild.cs:464](../references/cx/managed/Alloy/Db/TileBuild.cs#L464) · [DoorFade.cs:97](../references/cx/managed/Alloy/Scene/DoorFade.cs#L97)

<a id="area-3"></a>

### Combat, effects and particles

<a id="item-31"></a>

#### 31 · Cast, explosion, impact and attached effects — Missing

CX can place models, attach them to parts and run emitters. The game receives effect events. No full route creates, updates and destroys the corresponding native visual instances. Spell aiming uses a different path.

**Check** · Cast on a moving target, interrupt, hit, dispel and conceal it. Count one native effect lifetime per permitted event and compare audio timing.

[raw-visual-events.cjs:3](../godot-client/tools/raw-visual-events.cjs#L3) · [effect_world.gd:273](../godot-client/systems/native_render/effect_world.gd#L273) · [ObjectFns.cs:292](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L292) · [alloy.cpp:414](../godot-client/tools/alloy/alloy.cpp#L414)

<a id="item-32"></a>

#### 32 · Persistent and overlapping area effects — Missing

The game tracks transient area visuals and persistent type 11 owners with a duration clip separately. Neither has a matching live CX scene owner. Particle emitters on existing scenery cannot cover independently timed areas.

**Check** · Overlap two areas, expire one, walk out of range and return. Verify ownership after travel.

[area_effect_visuals.gd:28](../godot-client/systems/native_render/area_effect_visuals.gd#L28) · [area_effect_visuals.gd:94](../godot-client/systems/native_render/area_effect_visuals.gd#L94) · [effect_world.gd:1114](../godot-client/systems/native_render/effect_world.gd#L1114) · [native_render/live_world.gd:1193](../godot-client/systems/native_render/live_world.gd#L1193) · [alloy/live_world.gd:124](../godot-client/tools/alloy/live_world.gd#L124)

<a id="item-33"></a>

#### 33 · Projectiles, trails and linked impacts — Missing

The game owns target validation, flight timing and impact decisions. CX has model, trail and point-to-point emitter primitives. The extension has no projectile lifecycle or changing endpoint relationship.

**Check** · Fire arrows and a linked spell at a moving creature. Check flight, occlusion, endpoint updates and exactly one impact or cancellation.

[projectile_world.gd:102](../godot-client/systems/native_render/projectile_world.gd#L102) · [EmitterSim.Source.cs:186](../references/cx/managed/Alloy/Scene/EmitterSim.Source.cs#L186) · [EmitterSim.Step.cs:347](../references/cx/managed/Alloy/Scene/EmitterSim.Step.cs#L347) · [alloy.cpp:414](../godot-client/tools/alloy/alloy.cpp#L414)

<a id="item-34"></a>

#### 34 · Carried lights and contact effects — Missing

The lamp path uses a placeable light model. It does not bind all weapon, torch, effect or foot-contact owners. Gameplay sounds can work while a light, splash, print or dust effect is absent.

**Check** · Equip a torch and cross dry ground and water. Inspect the attached light position, visual contacts, sounds and cleanup.

[effect_world.gd:150](../godot-client/systems/native_render/effect_world.gd#L150) · [effect_world.gd:1416](../godot-client/systems/native_render/effect_world.gd#L1416) · [LiveLights.cs:47](../alloy-host/LiveLights.cs#L47) · [DbInputs.cs:101](../references/cx/managed/Alloy/Db/DbInputs.cs#L101)

<a id="item-35"></a>

#### 35 · Authored sprite particles — Live

Actual CX simulation and GPU groups run for admitted models. The b94 first checkpoint recorded 2,721 GPU particles and zero missing particle textures. This covers the brazier scene, not the entire effects system.

**Check** · Retain the two-frame cold atlas test and compare smoke, flame, occlusion and particle teardown in a live area.

[HostEmitters.cs:15](../alloy-host/HostEmitters.cs#L15) · [WorldDraw.cs:194](../alloy-host/WorldDraw.cs#L194) · [AlloyRenderer.DbPass.cs:143](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbPass.cs#L143)

<a id="item-36"></a>

#### 36 · Emitter animation and detonation — Verify

The attachment block now registers DbEmitterChannels. CX animation events can trigger DetonateEvent before returning for an object without an engine facade. Authored events are reachable. A game-driven explosion still needs a source.

**Check** · Play a keyed emission-rate change and a detonate cue through a crossfade. Confirm the expected births exactly once, including after object reuse.

[AlloyRenderer.cs:276](../references/cx/managed/Alloy/AlloyRenderer.cs#L276) · [DbEmitterChannels.cs:75](../references/cx/managed/Alloy/Db/DbEmitterChannels.cs#L75) · [DbAnim.Events.cs:40](../references/cx/managed/Alloy/Db/DbAnim.Events.cs#L40)

<a id="item-37"></a>

#### 37 · Destruction chunks and model particles — Missing

CX requests chunk objects through spawn, movement, visibility and destruction callbacks. ObjectFns normally supplies them. The host starts the sprite simulator without those object callbacks.

**Check** · Destroy a placeable with physical model chunks. Count created, moved, hidden and released DbIds, including an area change during flight.

[ObjectFns.cs:27](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L27) · [DbInputs.cs:459](../references/cx/managed/Alloy/Db/DbInputs.cs#L459) · [EmitterSim.cs:955](../references/cx/managed/Alloy/Scene/EmitterSim.cs#L955) · [HostEmitters.cs:15](../alloy-host/HostEmitters.cs#L15)

<a id="item-38"></a>

#### 38 · Authored shafts, halos and lens flares — Verify

The current world pass enrolls Beams and Halos. Shafts require the appropriate authored mesh and sun. Flares need qualifying dynamic light records, radius and textures. Calling the enrollment functions alone proves neither effect drew.

**Check** · Use an outdoor shaft and a flare-bearing light. Move an occluder through the line of sight and record enrolled, drawn and released counts.

[AlloyRenderer.DbPass.cs:143](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbPass.cs#L143) · [Beams.Db.cs:22](../references/cx/managed/Alloy/Pass/Beams.Db.cs#L22) · [Halos.cs:98](../references/cx/managed/Alloy/Pass/Halos.cs#L98) · [Halos.cs:183](../references/cx/managed/Alloy/Pass/Halos.cs#L183)

<a id="item-38A"></a>

#### 38A · Emitted beams between objects — Missing

CX can read the referenced target from PartRefObj. Without the child link or a live endpoint producer, the authored static beam pass cannot supply caster-to-target lightning.

**Check** · Move both endpoints independently, then remove the target. Check that the visible beam follows and stops.

[EmitterSim.Source.cs:266](../references/cx/managed/Alloy/Scene/EmitterSim.Source.cs#L266) · [ObjectFns.cs:326](../references/cx/managed/Alloy/Seam/ObjectFns.cs#L326) · [PartTree.cs:116](../references/cx/managed/Alloy/Db/PartTree.cs#L116)

<a id="item-39"></a>

#### 39 · Combat and weapon timing — Verify

Isolated animation probes and the targeting disk are evidence for individual components. DensePerf canceled its targeting preview. No captured full hit, blocked attack, bow release or spell impact proves combat parity.

**Check** · Record attack, block, reaction and weapon swap against accepted events. Check frame order, attachment, cue count and server result.

[SceneProbe.cs:274](../alloy-host/SceneProbe.cs#L274) · [LiveActors.cs:309](../alloy-host/LiveActors.cs#L309) · [alloy/live_check.gd:743](../godot-client/tools/alloy/live_check.gd#L743)

<a id="area-4"></a>

### Terrain, visibility and cameras

<a id="item-40"></a>

#### 40 · Tile grid and main colors — Live

CX receives model, elevation, orientation and the two main tile colors. The b94 run drew all 100 placements. Its black main slots cannot test nonzero animated lighting or source fixtures.

**Check** · Inspect a rotated raised tile with two distinct main colors, then change each independently.

[area_stream.gd:227](../godot-client/systems/native_render/area_stream.gd#L227) · [LiveArea.cs:71](../alloy-host/LiveArea.cs#L71) · [TileBuild.Lights.cs](../references/cx/managed/Alloy/Db/TileBuild.Lights.cs)

<a id="item-40A"></a>

#### 40A · Per-tile texture replacement — Missing

The server supplies Tile_ReplaceTex and the client retains tile fields. CX supports a per-placement texture change. The live placement call passes no replacement choice.

**Check** · Place the same tile twice with different textures, clear one replacement and check recipes and release.

[area_message_pack.js:131](../src/area_message_pack.js#L131) · [area_definition.gd:91](../godot-client/systems/native_data/area_definition.gd#L91) · [area_stream.gd:227](../godot-client/systems/native_render/area_stream.gd#L227) · [TileBuild.cs:691](../references/cx/managed/Alloy/Db/TileBuild.cs#L691)

<a id="item-40B"></a>

#### 40B · Per-tile animation loops — Missing

Server tile loop bits survive in area data. CX can identify an animated tile and play clips. No loop choices accompany the current tile inputs.

**Check** · Toggle each loop on a windmill or moving tile, check adjacent identical placements and a day to night transition.

[area_message_metadata.js:43](../src/area_message_metadata.js#L43) · [area_stream.gd:227](../godot-client/systems/native_render/area_stream.gd#L227) · [TileBuild.cs:164](../references/cx/managed/Alloy/Db/TileBuild.cs#L164) · [ObjectSlots.Anim.cs:25](../references/cx/managed/Alloy/Seam/ObjectSlots.Anim.cs#L25)

<a id="item-41"></a>

#### 41 · Terrain construction, LOD and collision — Host

CX places, merges and stitches terrain. The client also prepares terrain nodes and spatial data. Collision, navigation and picking are legitimate consumers, but some mesh creation and light work may serve only the disabled renderer.

**Check** · Disable each render-only terrain job separately. Verify movement height, navigation, interaction rays, seam normals and draws on rotated elevation changes.

[area_stream.gd:644](../godot-client/systems/native_render/area_stream.gd#L644) · [LiveArea.cs:99](../alloy-host/LiveArea.cs#L99) · [TileBuild.Stitch.cs:155](../references/cx/managed/Alloy/Db/TileBuild.Stitch.cs#L155) · [TileBuild.Plan.cs](../references/cx/managed/Alloy/Db/TileBuild.Plan.cs)

<a id="item-42"></a>

#### 42 · Area border beyond the inner grid — Missing

CX supports an outer border. The host initializes a grid with border zero. A populated inner area can still show abrupt edges at long range.

**Check** · Move a detached camera to all four edges. Test authored borders, height, frustum and retirement independently from gameplay bounds.

[LiveArea.cs:45](../alloy-host/LiveArea.cs#L45) · [AreaBorder.cs:9](../references/cx/managed/Alloy/Pass/AreaBorder.cs#L9) · [RenderPasses.cs:130](../references/cx/managed/Alloy/Core/RenderPasses.cs#L130)

<a id="item-42A"></a>

#### 42A · Tile source lights and flames — Missing

A tile’s main colors, attached flames and freestanding braziers have different owners. CX has tile-attached light objects. The accepted source slots have no equivalent publication alongside the two main colors.

**Check** · Use both source slots, change their activation at night, replace the tile and count released emitters and lights.

[area_message_pack.js:131](../src/area_message_pack.js#L131) · [TileBuild.Lights.cs:51](../references/cx/managed/Alloy/Db/TileBuild.Lights.cs#L51) · [SceneSlots.cs:395](../references/cx/managed/Alloy/Seam/SceneSlots.cs#L395) · [area_stream.gd:227](../godot-client/systems/native_render/area_stream.gd#L227)

<a id="item-43"></a>

#### 43 · Exploration and tile fog of war — Missing

CX can use visibility flags per tile. Game exploration and the minimap update, but there is no corresponding live publication to the CX tile visibility path. Distance fog is a separate calculation.

**Check** · Visit an unexplored interior. Compare revealed geometry and map changes while preserving server disclosure.

[native_scene_visibility_runtime.gd:249](../godot-client/systems/native_render/native_scene_visibility_runtime.gd#L249) · [native_tile_fog.gd:80](../godot-client/systems/native_render/native_tile_fog.gd#L80) · [SceneFns.cs:179](../references/cx/managed/Alloy/Seam/SceneFns.cs#L179) · [TileBuild.Fade.cs:57](../references/cx/managed/Alloy/Db/TileBuild.Fade.cs#L57)

<a id="item-44"></a>

#### 44 · Roofs, second stories and door fades — Missing

The stock scene tick updates tile and door fades from camera and focus. The host does not run that path. DoorFade also requires a correctly classified, nonstatic door. A single fade call is insufficient.

**Check** · Walk under a roof and behind an open and closed door. Vary floor visibility and camera angle, then restore the unobstructed view.

[SceneSlots.cs:299](../references/cx/managed/Alloy/Seam/SceneSlots.cs#L299) · [DoorFade.cs:76](../references/cx/managed/Alloy/Scene/DoorFade.cs#L76) · [DbFeed.Records.cs:463](../references/cx/managed/Alloy/Db/DbFeed.Records.cs#L463) · [LiveProps.cs:95](../alloy-host/LiveProps.cs#L95)

<a id="item-45"></a>

#### 45 · Camera cutaway and obstructing walls — Missing

The world pass now calls DbKeyhole.Write. The host explicitly has no camera facade, so the original writer clears the enabling fields. A collision-adjusted camera can still leave the player hidden by a wall.

**Check** · Move behind an occluding wall. Inspect cutaway fields and the pixels around the player as the wall clears.

[AlloyRenderer.DbPass.cs:110](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbPass.cs#L110) · [DbKeyhole.cs:19](../references/cx/managed/Alloy/Db/DbKeyhole.cs#L19) · [HostRuntime.cs:21](../alloy-host/HostRuntime.cs#L21)

<a id="item-46"></a>

#### 46 · Follow, detached and scripted cameras — Partial

The game controls the camera and supplies position, quaternion, FOV and clip planes. CX creates the view and projection. Detached mode still derives its input from a Godot transform. Scripted cuts and multiple views are not covered.

**Check** · Check a rolled free camera, target transition, clip change and return to follow. Compare all axes and pick rays on the same frame.

[camera_controller.gd:270](../godot-client/systems/camera_controller.gd#L270) · [LiveArea.cs:161](../alloy-host/LiveArea.cs#L161) · [LiveEnvironment.cs:122](../alloy-host/LiveEnvironment.cs#L122) · [DbCamera.cs:309](../references/cx/managed/Alloy/Db/DbCamera.cs#L309)

<a id="item-46A"></a>

#### 46A · Temporal history reset on camera cuts — Missing

CX has CameraCut to reset temporal effects. Area revocation is a separate path. I found no live same-area signal for a snap, teleport or detached-camera transition.

**Check** · Inspect the first two frames after a large cut. Compare AA history, reflections, occlusion and velocity with a clean view.

[AlloyRenderer.Motion.cs:63](../references/cx/managed/Alloy/AlloyRenderer.Motion.cs#L63) · [CameraService.cs:31](../references/cx/managed/Services/Camera/CameraService.cs#L31) · [camera_controller.gd:336](../godot-client/systems/camera_controller.gd#L336) · [AlloyRenderer.AreaEdge.cs:17](../references/cx/managed/Alloy/AlloyRenderer.AreaEdge.cs#L17)

<a id="item-47"></a>

#### 47 · Interaction and permitted entities — Game

Game navigation, collision, input and disclosure remain authoritative. CX offers camera segments, geometry hits and bounce queries. These can validate rendered geometry without replacing permission checks. DensePerf picked and examined the same object.

**Check** · Compare rays on an animated hand, door and moving NPC. Check a concealed target cannot be selected through either path.

[DbCamera.cs:447](../references/cx/managed/Alloy/Db/DbCamera.cs#L447) · [HitTest.cs:81](../references/cx/managed/Alloy/Db/HitTest.cs#L81) · [alloy/live_check.gd:793](../godot-client/tools/alloy/live_check.gd#L793)

<a id="item-48"></a>

#### 48 · Grass, footprints and interaction — Partial

CX grass and casters ran in b94. The host supplies grass records and settings, replaces the original sampler and applies density limits. Creature parting, prop suppression, unusual atlases and all quality levels lack complete proof.

**Check** · Walk a crowd through grass, check per-actor bounds and the push field, change atlases, then verify color and shadow passes follow the same blades.

[HostGrass.cs:56](../alloy-host/HostGrass.cs#L56) · [HostGrass.cs:176](../alloy-host/HostGrass.cs#L176) · [GrassField.Samplers.cs:16](../references/cx/managed/Alloy/Pass/GrassField.Samplers.cs#L16) · [GrassField.Push.cs:154](../references/cx/managed/Alloy/Pass/GrassField.Push.cs#L154)

<a id="item-49"></a>

#### 49 · Water, reflections and shoreline gaps — Verify

CX has water noise, depth, screen-space and planar reflection paths. Both client captures show a triangular black gap at the same bend. The cause is unresolved. The observed grass, exposure, water and flame responses also differ.

**Check** · Compare the same camera and tile transforms. Check mesh edges, coverage, depth and water separately. Verify actual reflection dispatch and plane height.

[AlloyRenderer.VkWater.cs:96](../references/cx/managed/Alloy/AlloyRenderer.VkWater.cs#L96) · [AlloyRenderer.VkSsr.cs:94](../references/cx/managed/Alloy/AlloyRenderer.VkSsr.cs#L94) · [HostFrameSnapshot.cs](../alloy-host/HostFrameSnapshot.cs) · [TileBuild.Stitch.cs:353](../references/cx/managed/Alloy/Db/TileBuild.Stitch.cs#L353)

<a id="area-5"></a>

### Lighting, sky and weather

<a id="item-50"></a>

#### 50 · Area lighting, attenuation and distance fog — Partial

The host creates ambient and directional records and supplies lighting, night, distance fog and attenuation to the frame fold. A supplied color does not establish matching exposure, interiors or transitions.

**Check** · Capture fixed materials outdoors at noon and dusk and inside with no lamps. Compare accepted inputs, folded light records and pixel values.

[area_environment.gd:431](../godot-client/systems/area_environment.gd#L431) · [LiveEnvironment.cs:75](../alloy-host/LiveEnvironment.cs#L75) · [LiveEnvironment.cs:140](../alloy-host/LiveEnvironment.cs#L140) · [bind-frame-inputs.ps1:24](../alloy-host/bind-frame-inputs.ps1#L24)

<a id="item-51"></a>

#### 51 · Local light sources and selection — Host

PlaceableLights tracks game objects and helpers. The host also creates CX light-bearing models. CX handles lighting and shadow selection. Repeated game-side work and dynamic attachments still need separation.

**Check** · Move past more eligible lights than slots. Check owner IDs, positions, selection changes, helper costs and disappearing lamps.

[placeable_lights.gd:121](../godot-client/systems/native_render/placeable_lights.gd#L121) · [focus_lighting.gd:103](../godot-client/systems/native_render/focus_lighting.gd#L103) · [LiveLights.cs:47](../alloy-host/LiveLights.cs#L47) · [DbLights.cs:145](../references/cx/managed/Alloy/Db/DbLights.cs#L145)

<a id="item-52"></a>

#### 52 · Sun cascades and point shadows — Live

The first b94 checkpoint recorded four bound point maps, four cascades and 48 local lights. Real caster gathering and Vulkan work ran. This does not establish equal resolution, filtering or cost to Godot.

**Check** · Compare caster lists and effective map sizes while stationary, walking, orbiting and crossing a slot boundary.

[HostShadows.cs:96](../alloy-host/HostShadows.cs#L96) · [HostShadows.cs:219](../alloy-host/HostShadows.cs#L219) · [WorldDraw.cs:154](../alloy-host/WorldDraw.cs#L154)

<a id="item-53"></a>

#### 53 · Shadow scheduling and page budgets — Host

NWNAnalog initializes pools, reserves fading slots, selects focus and submits shadow work. This custom schedule uses CX code but omits portions of its normal scheduler. The light cap is sampled at area opening.

**Check** · Record page invalidations, queue depth, rebakes and GPU duration by light. Compare a moving camera with stationary casters and vice versa.

[HostShadows.cs:42](../alloy-host/HostShadows.cs#L42) · [HostShadows.cs:110](../alloy-host/HostShadows.cs#L110) · [CasterPass.cs:316](../references/cx/managed/Alloy/Pass/CasterPass.cs#L316) · [alloy/live_world.gd:96](../godot-client/tools/alloy/live_world.gd#L96)

<a id="item-54"></a>

#### 54 · Overhead sky visibility and rain shelter — Missing

The ordinary caster schedule offers sky and cover passes. The host’s local and sun sequence omits those calls. The unrelated alpha coverage pass cannot represent a roof blocking rain.

**Check** · Compare open ground, a roof and a moving doorway during precipitation. Inspect both visibility and cover textures and their consumers.

[CasterPass.cs:332](../references/cx/managed/Alloy/Pass/CasterPass.cs#L332) · [SceneInputs.cs:301](../references/cx/managed/Alloy/Scene/SceneInputs.cs#L301) · [HostShadows.cs:138](../alloy-host/HostShadows.cs#L138) · [SkyView.cs](../references/cx/managed/Alloy/Pass/SkyView.cs)

<a id="item-55"></a>

#### 55 · Mesh charts and baked lighting — Partial

The current world pass reaches chart work. The static-light bake also needs a settled light set, area identity and lightmap cube jobs. The original load path and cube queue are missing. The GPU bake call alone does not populate them.

**Check** · Inspect chart offers, page allocations, queued and completed cubes, cache identity and sampled lighting before and after a static light change.

[AlloyRenderer.DbPass.cs:83](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbPass.cs#L83) · [AlloyRenderer.Batches.cs:1989](../references/cx/managed/Alloy/AlloyRenderer.Batches.cs#L1989) · [LightmapBake.Lights.cs:315](../references/cx/managed/Alloy/Pass/LightmapBake.Lights.cs#L315) · [CasterPass.cs:332](../references/cx/managed/Alloy/Pass/CasterPass.cs#L332) · [ModelLoad.AreaKey.cs:102](../references/cx/managed/Alloy/ModelLoad.AreaKey.cs#L102)

<a id="item-56"></a>

#### 56 · Sky models and transitions — Missing

CX stages sky model roles separately from ordinary geometry. The object named sky in the host owns lights. It supplies neither the normal sky pair nor the transition state.

**Check** · Observe dawn, dusk, interior entry and travel between two sky styles. Verify role count, blend inputs and the actual sky draw.

[DbSky.cs:35](../references/cx/managed/Alloy/Db/DbSky.cs#L35) · [AlloyRenderer.DbSky.cs:26](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbSky.cs#L26) · [LiveEnvironment.cs:75](../alloy-host/LiveEnvironment.cs#L75) · [area_environment.gd:431](../godot-client/systems/area_environment.gd#L431)

<a id="item-57"></a>

#### 57 · Named area environment map — Missing

An item’s environment name does not populate the tileset-wide reflection resource. The original environment service expects a game-side source. The host has no equivalent active-area binding.

**Check** · Use two areas with different cubemaps and one reflective item. Check material and water sampling after travel.

[AlloyEnvMap.cs:43](../references/cx/managed/Alloy/Scene/AlloyEnvMap.cs#L43) · [AlloyEnvMap.cs:166](../references/cx/managed/Alloy/Scene/AlloyEnvMap.cs#L166) · [LiveActors.cs:166](../alloy-host/LiveActors.cs#L166) · [AlloyRenderer.VkWater.cs:125](../references/cx/managed/Alloy/AlloyRenderer.VkWater.cs#L125)

<a id="item-57A"></a>

#### 57A · Dynamically captured environment probe — Verify

CX also has a separate six-face Vulkan probe. It can be gated on lighting, area settling and arena availability. A missing named cubemap does not prove this path is absent or active.

**Check** · Track six captures, valid faces, refresh after travel and actual material reads. Compare a mirror with a rough surface.

[AlloyRenderer.VkPasses.cs:350](../references/cx/managed/Alloy/AlloyRenderer.VkPasses.cs#L350) · [AlloyRenderer.VkProbe.cs:83](../references/cx/managed/Alloy/AlloyRenderer.VkProbe.cs#L83) · [EnvProbe.cs](../references/cx/managed/Alloy/Pass/EnvProbe.cs)

<a id="item-58"></a>

#### 58 · Precipitation, transitions and accumulation — Missing

The Alloy route skips the old weather stream. It provides time, flags and wind, but lacks the ordinary CX weather type, density, tileset and area events. Rain, snow and surface accumulation therefore lack essential inputs.

**Check** · Drive clear to rain to snow and back under a roof. Capture rates, sheltered regions, wetness, accumulation and reset on travel.

[Weather.cs:109](../references/cx/managed/Alloy/Pass/Weather.cs#L109) · [Weather.Vk.cs:14](../references/cx/managed/Alloy/Pass/Weather.Vk.cs#L14) · [Weather.Surface.cs](../references/cx/managed/Alloy/Pass/Weather.Surface.cs) · [HostRuntime.cs:42](../alloy-host/HostRuntime.cs#L42)

<a id="item-58A"></a>

#### 58A · Footprints, splashes and wet steps — Missing

CX exposes contact-driven effects including StepDown, track shapes and splashes. No verified path supplies authorized contacts and surface state from the game. Audible footsteps are separate.

**Check** · Walk a character and a creature across snow and water. Confirm alternating contacts, shape, lifetime and suppression when hidden.

[Weather.WetStep.cs:75](../references/cx/managed/Alloy/Pass/Weather.WetStep.cs#L75) · [Weather.Tracks.cs:99](../references/cx/managed/Alloy/Pass/Weather.Tracks.cs#L99) · [effect_world.gd:150](../godot-client/systems/native_render/effect_world.gd#L150)

<a id="item-59"></a>

#### 59 · Ground mist, airborne motes and lamp dust — Partial

The database pass calls GroundMist.Frame, AirScene.Frame and Lamps. Air defaults off and mist checks AirScene.On. The area input for corners, terrain, trees and tilesets is missing. Some motes need static lights.

**Check** · Count emitters and actual draws in a forest, cave and lamp-lit room. Compare with and without the authored area features.

[AlloyRenderer.DbPass.cs:137](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbPass.cs#L137) · [AirScene.cs:230](../references/cx/managed/Alloy/Air/AirScene.cs#L230) · [AirArea.cs:38](../references/cx/managed/Alloy/Air/AirArea.cs#L38) · [AirScene.Motes.cs:289](../references/cx/managed/Alloy/Air/AirScene.Motes.cs#L289) · [Air.cs:26](../references/cx/managed/Alloy/Air/Air.cs#L26) · [GroundMist.cs:675](../references/cx/managed/Alloy/Mist/GroundMist.cs#L675)

<a id="item-60"></a>

#### 60 · Wind, gusts and flexible meshes — Partial

The runtime receives an area wind vector and grass has a wind setting. The original wind manager, moving gust sources and update timer are separate. Particle and dangling-mesh responses cannot be inferred from moving grass.

**Check** · Sweep a localized gust past smoke, a cape and grass. Compare response time, direction and return to rest.

[AlloyWind.cs:71](../references/cx/managed/Alloy/Scene/AlloyWind.cs#L71) · [AlloyWind.cs:198](../references/cx/managed/Alloy/Scene/AlloyWind.cs#L198) · [EmitterSim.Move.cs:393](../references/cx/managed/Alloy/Scene/EmitterSim.Move.cs#L393) · [DbAnim.Dangly.cs:358](../references/cx/managed/Alloy/Db/DbAnim.Dangly.cs#L358) · [HostRuntime.cs:42](../alloy-host/HostRuntime.cs#L42)

<a id="item-61"></a>

#### 61 · Blindness and restricted lighting — Partial

The blind flag changes the fog color. The scene’s BlindLights selector independently limits lighting and has no matching host write. Server visibility remains a separate obligation.

**Check** · Apply and clear blindness with nearby lights and hidden entities. Check selected lights, fog, visibility, targets and recovery.

[LiveEnvironment.cs:122](../alloy-host/LiveEnvironment.cs#L122) · [DbLights.cs:145](../references/cx/managed/Alloy/Db/DbLights.cs#L145) · [SceneSlots.cs:585](../references/cx/managed/Alloy/Seam/SceneSlots.cs#L585)

<a id="area-6"></a>

### Interface and feedback

<a id="item-62"></a>

#### 62 · Desktop, text, UI and map — Game

The ordinary Godot desktop owns input, chat, map and windows. The host removes the CX UI-window recording call and does not install the normal game GUI interception. CX has GUI rendering primitives. Those do not implement our client’s game rules or UI state.

**Check** · Keep the existing UI functional. If changing composition, verify focus, text, tooltips and layered windows through resize, travel and disconnect.

[SecondaryWindow.cs:122](../alloy-host/SecondaryWindow.cs#L122) · [build-cx-resources.ps1:197](../alloy-host/build-cx-resources.ps1#L197) · [GuiPass.cs:34](../references/cx/managed/Alloy/Pass/GuiPass.cs#L34) · [DbGui.cs:113](../references/cx/managed/Alloy/Db/DbGui.cs#L113)

<a id="item-63"></a>

#### 63 · Secondary 3D views and previews — Missing

The host accepts one perspective world view. CX can draw panel models and projected window overlays. Character creation, selection and item previews still use dedicated Godot subviewports. Disabling the root world does not disable those views.

**Check** · Compare character and item previews with the same equipped and dyed model in the world. Check clipping, UI depth, scaling and cleanup.

[WorldDraw.cs:184](../alloy-host/WorldDraw.cs#L184) · [DbGui.cs:208](../references/cx/managed/Alloy/Db/DbGui.cs#L208) · [GuiPassVk.Windows.cs:145](../references/cx/managed/Alloy/Pass/GuiPassVk.Windows.cs#L145) · [creation_preview.gd:29](../godot-client/systems/creation_preview.gd#L29) · [native_item_icons.gd:63](../godot-client/systems/native_item_icons.gd#L63)

<a id="item-64"></a>

#### 64 · Spell and feat targeting — Host

A real CX targeting footprint was exercised. The presenter interprets the target dictionary. HostTarget packs flags, shape, ranges and colors into pinned shader inputs. This covers aiming, not casting or impact.

**Check** · Compare cone, line, circle, invalid range and cancel cases. Confirm targeting rules and actual effects have independent lifetimes.

[native_target_preview_shader.gd:135](../godot-client/systems/native_render/native_target_preview_shader.gd#L135) · [alloy/live_world.gd:233](../godot-client/tools/alloy/live_world.gd#L233) · [HostTarget.cs:9](../alloy-host/HostTarget.cs#L9)

<a id="item-65"></a>

#### 65 · Selection and highlights — Host

The presenter rebuilds eligible highlight owners and colors. The host supplies private glow state and submits DbScene roots. b94 recorded hover and tab results. The visible technique still depends on CX style and geometry.

**Check** · Select one item, then a crowd. Hide a highlighted actor and verify the root, mask, outline and glow clear independently.

[alloy/live_world.gd:262](../godot-client/tools/alloy/live_world.gd#L262) · [HostGlow.cs:42](../alloy-host/HostGlow.cs#L42) · [LiveHighlight.cs:24](../alloy-host/LiveHighlight.cs#L24)

<a id="item-66"></a>

#### 66 · Outline versus glow styles — Partial

The client forwards requests identified as glow. CX defaults to outline and can suppress glow on masked geometry. The client’s selection choice is not mapped consistently to the native effect. A root counter alone cannot identify the visible style.

**Check** · Compare outline, glow and disabled selection on opaque, transparent and partly hidden targets. Verify emitted pixels as well as counts.

[Renderer.cs:95](../references/cx/managed/Alloy/Core/Renderer.cs#L95) · [Renderer.cs:135](../references/cx/managed/Alloy/Core/Renderer.cs#L135) · [Highlight.Vk.cs:93](../references/cx/managed/Alloy/Highlight.Vk.cs#L93) · [alloy/live_world.gd:262](../godot-client/tools/alloy/live_world.gd#L262)

<a id="item-67"></a>

#### 67 · Click destination and action markers — Missing

The game creates transient models such as gui_walkto. The host has no corresponding marker lifecycle. Movement and a valid ground click can succeed without the visible marker.

**Check** · Click a valid and an invalid destination. Confirm position, expiry, replacement and cancellation on travel.

[targeting_feedback.gd:34](../godot-client/systems/native_render/targeting_feedback.gd#L34) · [targeting_feedback.gd:108](../godot-client/systems/native_render/targeting_feedback.gd#L108) · [alloy.cpp:414](../godot-client/tools/alloy/alloy.cpp#L414)

<a id="item-68"></a>

#### 68 · Discovered traps and trigger geometry — Missing

SeamDraw now calls TriggerHighlight.Enroll. The host does not supply DbTriggers prisms and their highlight state. CX expects suitable polygons, alpha and classification. A gameplay transition is not proof of a visible trap.

**Check** · Reveal one authorized trap, highlight it, disarm it and travel. Check enrolled and drawn counts. Undiscovered geometry must stay hidden.

[SeamDraw.cs:45](../references/cx/managed/Alloy/Db/SeamDraw.cs#L45) · [DbTriggers.cs:17](../references/cx/managed/Alloy/Db/DbTriggers.cs#L17) · [TriggerHighlight.cs:39](../references/cx/managed/Alloy/Pass/TriggerHighlight.cs#L39) · [trap_presentation.gd:65](../godot-client/systems/native_render/trap_presentation.gd#L65)

<a id="area-7"></a>

### Quality, performance and evidence

<a id="item-69"></a>

#### 69 · Temporal frame delta and loading pauses — Host

The host now supplies a frame delta to CX. The generated FrameDelta uses the supplied seconds and each caller’s minimum. Early waits bank elapsed time. Late waits must avoid advancing the resolve and presentation twice.

**Check** · Inject a late texture and a long pause. Verify elapsed simulation time, history index, jitter sequence and the first resumed frame.

[LiveClient.cs:205](../alloy-host/LiveClient.cs#L205) · [WorldDraw.cs:183](../alloy-host/WorldDraw.cs#L183) · [bind-frame-inputs.ps1:34](../alloy-host/bind-frame-inputs.ps1#L34) · [Fsr.cs:87](../references/cx/managed/Alloy/Pass/Fsr.cs#L87)

<a id="item-70"></a>

#### 70 · Exposed shader runtime inputs — Partial

The host supplies game time, area flags, wind, camera and player fields in a pinned runtime layout. It lacks complete calendar, weather, cursor, dialogue and cutscene inputs. Custom shaders can read defaults even when compilation succeeds.

**Check** · Render an instrumented material for each field and vary the corresponding game state. Check time rollover, dialogue and target changes.

[HostRuntime.cs:15](../alloy-host/HostRuntime.cs#L15) · [ParticleLayout.cs:77](../alloy-host/ParticleLayout.cs#L77) · [DbKeyhole.cs:19](../references/cx/managed/Alloy/Db/DbKeyhole.cs#L19)

<a id="item-71"></a>

#### 71 · Resolution, present interval and pacing — Partial

The host fixes Post.Scale to 1.0 and requests interval zero on the live window. Actual Vulkan present mode depends on available modes. A Godot VSync or MSAA setting cannot establish the effective Vulkan behavior.

**Check** · Record client, internal render and swapchain sizes, effective present mode and actual interval after changes and on a second display.

[LiveClient.cs:123](../alloy-host/LiveClient.cs#L123) · [SecondaryWindow.cs:30](../alloy-host/SecondaryWindow.cs#L30) · [VkBackend.Present.cs:156](../references/cx/managed/Graphics/Vulkan/VkBackend.Present.cs#L156) · [PostChain.cs:144](../references/cx/managed/Alloy/Pass/PostChain.cs#L144)

<a id="item-71A"></a>

#### 71A · FSR and motion history — Verify

CX has an independent FSR path. Scale 1.0 can still use temporal reconstruction. Settling after resize and device refusal change execution. A completed resolve or a configured default is insufficient proof. Some blended geometry has camera-only motion.

**Check** · Check actual dispatch and reset counts over steady motion, a camera cut, size changes and fast-moving transparent effects.

[Post.cs:27](../references/cx/managed/Alloy/Pass/Post.cs#L27) · [PostStack.Vk.cs:539](../references/cx/managed/Alloy/Pass/PostStack.Vk.cs#L539) · [VkBackend.Upscale.cs:68](../references/cx/managed/Graphics/Vulkan/VkBackend.Upscale.cs#L68) · [AlloyRenderer.Motion.cs:10](../references/cx/managed/Alloy/AlloyRenderer.Motion.cs#L10)

<a id="item-71B"></a>

#### 71B · Optional TAA and SMAA stages — Missing

The optional stage loop requires Post.Stack and a valid global shader parameter getter. The stock getter comes from the original engine. No host provider was located. FSR being unavailable therefore does not establish that TAA took over.

**Check** · Capture the effective AA stage, execution mask and resolved edge samples. Check steady state and the first frames after a resize.

[PostStack.cs:131](../references/cx/managed/Alloy/Pass/PostStack.cs#L131) · [PostStack.Vk.cs:149](../references/cx/managed/Alloy/Pass/PostStack.Vk.cs#L149) · [PostStack.Vk.cs:188](../references/cx/managed/Alloy/Pass/PostStack.Vk.cs#L188) · [PostChain.cs:144](../references/cx/managed/Alloy/Pass/PostChain.cs#L144)

<a id="item-71C"></a>

#### 71C · Optional gamma, toon, sharpen, vibrance and custom post — Missing

Those stages depend on the same missing shader parameter getter and stage mask. CX’s fixed exposure, tone mapping, dither and conditional bloom are separate from this optional chain.

**Check** · Vary a single control and inspect the executed and folded stage masks, selected shader and output. Check a custom post file independently.

[PostStack.cs:181](../references/cx/managed/Alloy/Pass/PostStack.cs#L181) · [PostStack.Vk.cs:188](../references/cx/managed/Alloy/Pass/PostStack.Vk.cs#L188) · [PostChainVk.cs:189](../references/cx/managed/Alloy/Pass/PostChainVk.cs#L189)

<a id="item-72"></a>

#### 72 · Graphics menu and presets — Partial

CX has Classic through Ultra presets and grouped quality controls. The live interface updates FOV, grass and some area lighting. The point cap is chosen on area open. Most settings lack a path from the user menu to the actual CX controls.

**Check** · For every option, record requested, effective and applied values, whether it is live or restart-only and an observable draw or image change.

[Quality.cs:15](../references/cx/managed/Alloy/Core/Quality.cs#L15) · [RenderCommands.cs:11](../references/cx/managed/Alloy/Core/RenderCommands.cs#L11) · [native_session_world.gd:1095](../godot-client/native_session_world.gd#L1095) · [alloy/live_world.gd:346](../godot-client/tools/alloy/live_world.gd#L346)

<a id="item-72A"></a>

#### 72A · Detail, filtering and memory control — Missing

CX exposes mesh detail, hysteresis, animation distance, residency, deletion and filtering controls. The live ABI has no general settings route for these. Defaults can still be active. A client menu change alone is insufficient.

**Check** · Use a receding crowd and large texture set. Check effective LOD, sampler filtering, eviction, memory and visible quality.

[Renderer.cs:57](../references/cx/managed/Alloy/Core/Renderer.cs#L57) · [Renderer.cs:135](../references/cx/managed/Alloy/Core/Renderer.cs#L135) · [Post.cs:42](../references/cx/managed/Alloy/Pass/Post.cs#L42) · [TexBudget.cs](../references/cx/managed/Alloy/Db/TexBudget.cs) · [alloy.cpp:414](../godot-client/tools/alloy/alloy.cpp#L414)

<a id="item-72B"></a>

#### 72B · Cutout coverage and transparency — Verify

CX can use a dedicated alpha coverage layer and order-independent transparency. Coverage samples apply to qualifying edges, not every pixel in the scene. Actual device support and chosen paths are unreported.

**Check** · Inspect overlapping foliage, hair, glass and smoke. Record selected sample count, coverage draw range, blend order and rejection reasons.

[AlloyRenderer.VkCover.cs:53](../references/cx/managed/Alloy/AlloyRenderer.VkCover.cs#L53) · [AlloyRenderer.VkCover.cs:117](../references/cx/managed/Alloy/AlloyRenderer.VkCover.cs#L117) · [AlloyRenderer.VkOit.cs:46](../references/cx/managed/Alloy/AlloyRenderer.VkOit.cs#L46) · [Renderer.cs:63](../references/cx/managed/Alloy/Core/Renderer.cs#L63)

<a id="item-72C"></a>

#### 72C · Depth of field and focus inputs — Verify

CX exposes player, pitch, dynamic and mouse focus behavior. Depth of field is off by default. Camera data is available but cursor and other focus inputs are incomplete. No working game-menu path was established.

**Check** · Focus a near prop and distant character, then switch camera modes. Check focus depth, acceptance and blur without blurring the HUD.

[Dof.cs:19](../references/cx/managed/Alloy/Pass/Dof.cs#L19) · [PostStack.Vk.cs:703](../references/cx/managed/Alloy/Pass/PostStack.Vk.cs#L703) · [HostRuntime.cs:15](../alloy-host/HostRuntime.cs#L15)

<a id="item-73"></a>

#### 73 · Visual reference coverage — Verify

The host’s optional deferred reference check has a documented mismatch. A visible jar and successful presents cannot certify the image. Upstream has additional checks for post, GUI, FSR, sky, glow, depth of field and highlights.

**Check** · Use tolerances and inspect differences per stage. Keep a failure visible until its source is explained. Require captures from the ordinary client as well.

[README.md:45](../alloy-host/README.md#L45) · [GpuProbe.cs:14](../alloy-host/GpuProbe.cs#L14) · [GpuGolden.cs:71](../references/cx/managed/Alloy/Golden/GpuGolden.cs#L71)

<a id="item-73A"></a>

#### 73A · GPU culling, depth and deferred lighting — Verify

The live record function can issue an indirect prepass, hierarchical depth, a visibility retest, color culling, clusters, G-buffer and deferred work. Their actual use is conditional. Zero skipped draws is not a visibility oracle.

**Check** · Measure submitted, rejected and retested geometry in a moving occluded crowd. Compare visible surfaces, active lights and pass timings.

[AlloyRenderer.VkPasses.cs:90](../references/cx/managed/Alloy/AlloyRenderer.VkPasses.cs#L90) · [AlloyRenderer.VkPasses.cs:125](../references/cx/managed/Alloy/AlloyRenderer.VkPasses.cs#L125) · [CullPassVk.cs](../references/cx/managed/Alloy/Pass/CullPassVk.cs)

<a id="item-73B"></a>

#### 73B · Ambient occlusion, fog volumes and decals — Verify

CX records AO, projected decals and optional fog volume work. AO is normally requested and volumetric fog normally disabled. Effective depth availability, decal ownership and fog inputs remain unproven. Distance fog can work independently.

**Check** · Use contact geometry, a textured floor decal, an interior and a fog boundary. Check depth, dispatch, blend result and first-frame history.

[AlloyRenderer.VkPasses.cs:125](../references/cx/managed/Alloy/AlloyRenderer.VkPasses.cs#L125) · [Ao.cs:20](../references/cx/managed/Alloy/Pass/Ao.cs#L20) · [VolumetricFog.cs:22](../references/cx/managed/Alloy/Pass/VolumetricFog.cs#L22) · [DecalLayer.cs:52](../references/cx/managed/Alloy/Pass/DecalLayer.cs#L52)

<a id="item-73C"></a>

#### 73C · Native frame capture and debugging controls — Missing

The original renderer can expose command-driven captures and diagnostics. Its FrameTap path takes a pre-encode HDR image and changes submission timing. Our host expects a held window image until presentation. Desktop screenshots cannot replace stage-level evidence.

**Check** · Exercise a dedicated capture with one submit and one present. Confirm which stages are included and separately capture the final desktop composition.

[RenderCommands.cs:11](../references/cx/managed/Alloy/Core/RenderCommands.cs#L11) · [FrameTap.Vk.cs:38](../references/cx/managed/Alloy/Pass/FrameTap.Vk.cs#L38) · [VulkanFrame.cs:67](../references/cx/managed/Alloy/Pass/VulkanFrame.cs#L67) · [WorldDraw.cs:204](../alloy-host/WorldDraw.cs#L204)

<a id="item-74"></a>

#### 74 · Performance attribution and parity — Verify

The live check measures idle, walking, orbit and combined movement. No equivalent successful Godot run accompanied the latest ownership changes. The newer server failure occurred before the first world frame. Neither result identifies a particular FPS cause.

**Check** · Pair successful runs with the same quality, viewport, effective shadows, effects and active population. Report matched coverage, CPU preparation, GPU passes, waits and tail times.

[compare_live.cjs:13](../godot-client/tools/alloy/compare_live.cjs#L13) · [LiveTiming.cs](../alloy-host/LiveTiming.cs) · [alloy/live_phases.gd:100](../godot-client/tools/alloy/live_phases.gd#L100)

<a id="registry"></a>

## CX registration index

The 47 names below come from the pinned RenderPasses.Register list. They include services, statistics and self-checks. Thirteen declare a separate Install action in the original executable. A dash in the Install column means no such action on that entry. Some functionality is reached directly from the database renderer. The index maps relevant checks, not a pass rate.

| CX entry | Install | What to check | Findings |
| --- | --- | --- | --- |
| [ownedtex](../references/cx/managed/Alloy/Core/RenderPasses.cs#L23) | Yes | Texture ownership hooks and the raster decoder have separate startup conditions. | [14](#item-14) · [15](#item-15) · [15A](#item-15A) |
| [enginepools](../references/cx/managed/Alloy/Core/RenderPasses.cs#L37) | Yes | Engine pool management has no original game process to supervise. | [09](#item-09) · [10](#item-10) · [72A](#item-72A) |
| [meshlod](../references/cx/managed/Alloy/Core/RenderPasses.cs#L46) | — | Automatic detail selection cannot create missing authored variants. | [17B](#item-17B) · [41](#item-41) · [72A](#item-72A) |
| [meshchart](../references/cx/managed/Alloy/Core/RenderPasses.cs#L56) | — | Chart generation is one prerequisite of baked lighting. | [55](#item-55) |
| [lightmap](../references/cx/managed/Alloy/Core/RenderPasses.cs#L68) | Yes | The settling and cube-job inputs are incomplete. | [54](#item-54) · [55](#item-55) |
| [water](../references/cx/managed/Alloy/Core/RenderPasses.cs#L81) | — | View-dependent surface geometry and depth need a matched capture. | [49](#item-49) |
| [ssr](../references/cx/managed/Alloy/Core/RenderPasses.cs#L88) | — | Screen-space reflections need a surface and usable scene depth. | [49](#item-49) |
| [pose](../references/cx/managed/Alloy/Core/RenderPasses.cs#L91) | — | The registration exposes statistics. The pose service needs its own initialization. | [23](#item-23) · [23A](#item-23A) |
| [sky](../references/cx/managed/Alloy/Core/RenderPasses.cs#L94) | — | The sky pair and transition state are missing. | [56](#item-56) |
| [native](../references/cx/managed/Alloy/Core/RenderPasses.cs#L104) | — | StageResources tracks native content-stage resources. Its GL checks do not establish a Vulkan material draw. | [19](#item-19) · [19A](#item-19A) · [19B](#item-19B) |
| [tilefade](../references/cx/managed/Alloy/Core/RenderPasses.cs#L114) | — | This entry checks ramp arithmetic. The scene still needs a visibility tick. | [43](#item-43) · [44](#item-44) |
| [grass](../references/cx/managed/Alloy/Core/RenderPasses.cs#L119) | Yes | Live grass uses host-provided samplers. | [48](#item-48) |
| [border](../references/cx/managed/Alloy/Core/RenderPasses.cs#L130) | Yes | The host requests zero border width. | [42](#item-42) |
| [beams](../references/cx/managed/Alloy/Core/RenderPasses.cs#L137) | Yes | Sun shafts and target-linked beams use different inputs. | [38](#item-38) · [38A](#item-38A) |
| [halos](../references/cx/managed/Alloy/Core/RenderPasses.cs#L145) | Yes | Flares need qualifying light records and textures. | [38](#item-38) |
| [emitsim](../references/cx/managed/Alloy/Core/RenderPasses.cs#L155) | Yes | Sprite emission works. Model chunks require additional callbacks. | [35](#item-35) · [36](#item-36) · [37](#item-37) |
| [particles](../references/cx/managed/Alloy/Core/RenderPasses.cs#L164) | Yes | Particle groups exist. Complete game effects need their own owners. | [31](#item-31) · [32](#item-32) · [33](#item-33) · [35](#item-35) |
| [weather](../references/cx/managed/Alloy/Core/RenderPasses.cs#L173) | Yes | Area transitions, accumulation and contact inputs are incomplete. | [58](#item-58) · [58A](#item-58A) · [60](#item-60) |
| [decals](../references/cx/managed/Alloy/Core/RenderPasses.cs#L184) | — | A decal pass requires actual placement requests. | [58A](#item-58A) · [73B](#item-73B) |
| [light](../references/cx/managed/Alloy/Core/RenderPasses.cs#L192) | — | Lighting runs under the host’s selection and scheduling policy. | [50](#item-50) · [51](#item-51) · [52](#item-52) · [53](#item-53) |
| [probe](../references/cx/managed/Alloy/Core/RenderPasses.cs#L200) | — | A dynamic probe is independent of a named environment map. | [57](#item-57) · [57A](#item-57A) |
| [fog](../references/cx/managed/Alloy/Core/RenderPasses.cs#L212) | — | Distance fog and blindness have distinct inputs. | [50](#item-50) · [61](#item-61) |
| [vfog](../references/cx/managed/Alloy/Core/RenderPasses.cs#L220) | — | Volumetric scattering must be explicitly demonstrated. | [73B](#item-73B) |
| [fsr](../references/cx/managed/Alloy/Core/RenderPasses.cs#L229) | — | Temporal history and effective reconstruction need measurement. | [46A](#item-46A) · [71A](#item-71A) |
| [dof](../references/cx/managed/Alloy/Core/RenderPasses.cs#L236) | — | Focus sources and an enabled effect are needed. | [72C](#item-72C) |
| [post](../references/cx/managed/Alloy/Core/RenderPasses.cs#L243) | — | Fixed post-processing can run independently of optional stages. | [71](#item-71) · [71A](#item-71A) · [71C](#item-71C) |
| [motion](../references/cx/managed/Alloy/Core/RenderPasses.cs#L255) | — | Check moving geometry as well as camera motion and discontinuities. | [46A](#item-46A) · [69](#item-69) · [71A](#item-71A) |
| [idtarget](../references/cx/managed/Alloy/Core/RenderPasses.cs#L265) | — | Picking and the visible highlight technique are separate tests. | [47](#item-47) · [65](#item-65) · [66](#item-66) |
| [deferred](../references/cx/managed/Alloy/Core/RenderPasses.cs#L270) | — | Inspect the actual depth, G-buffer and light passes. | [08](#item-08) · [73](#item-73) · [73A](#item-73A) |
| [defshadow](../references/cx/managed/Alloy/Core/RenderPasses.cs#L278) | — | Point and sun maps have evidence. Sky cover has a different schedule. | [52](#item-52) · [53](#item-53) · [54](#item-54) |
| [a2c](../references/cx/managed/Alloy/Core/RenderPasses.cs#L281) | — | Test cutout edges on the active device. | [72B](#item-72B) |
| [oit](../references/cx/managed/Alloy/Core/RenderPasses.cs#L282) | — | Verify ordering on overlapping transparent surfaces. | [72B](#item-72B) |
| [skyview](../references/cx/managed/Alloy/Core/RenderPasses.cs#L287) | — | Check overhead visibility separately from sky geometry. | [54](#item-54) · [56](#item-56) |
| [rhi](../references/cx/managed/Alloy/Core/RenderPasses.cs#L297) | — | Vulkan owns the world device and presentation surface. | [06](#item-06) · [07](#item-07) · [08](#item-08) |
| [ao](../references/cx/managed/Alloy/Core/RenderPasses.cs#L302) | — | Ambient occlusion needs a valid depth source and an executed dispatch. | [73B](#item-73B) |
| [poststack](../references/cx/managed/Alloy/Core/RenderPasses.cs#L312) | — | Optional stages lack the expected shader parameter provider. | [71B](#item-71B) · [71C](#item-71C) |
| [draw](../references/cx/managed/Alloy/Core/RenderPasses.cs#L327) | — | Self-checks cover culling, enrollment and targets. Live views and triggers still need producers. | [06](#item-06) · [08](#item-08) · [63](#item-63) · [68](#item-68) |
| [nwsyncread](../references/cx/managed/Alloy/Core/RenderPasses.cs#L336) | Yes | Host catalog reads do not establish use of CX’s native location reader. | [11](#item-11) · [15B](#item-15B) · [15C](#item-15C) |
| [view](../references/cx/managed/Alloy/Core/RenderPasses.cs#L351) | Yes | The engine normally installs camera, wind and environment services here. | [45](#item-45) · [46](#item-46) · [57](#item-57) · [60](#item-60) |
| [scenedb](../references/cx/managed/Alloy/Core/RenderPasses.cs#L367) | — | Native records still depend on host admission, lifetimes and type. | [04](#item-04) · [05](#item-05) · [17](#item-17) · [30](#item-30) |
| [mesharena](../references/cx/managed/Alloy/Core/RenderPasses.cs#L388) | — | GPU mesh storage does not retire duplicate game-side preparation. | [08](#item-08) · [13A](#item-13A) · [41](#item-41) |
| [dbtiles](../references/cx/managed/Alloy/Core/RenderPasses.cs#L402) | — | The inner grid works with a subset of tile inputs. | [17A](#item-17A) · [40](#item-40) · [40A](#item-40A) · [40B](#item-40B) · [42A](#item-42A) |
| [texreg](../references/cx/managed/Alloy/Core/RenderPasses.cs#L415) | — | Readiness, source priority and ownership affect first draw. | [12](#item-12) · [15](#item-15) · [15A](#item-15A) · [15B](#item-15B) · [16](#item-16) |
| [content](../references/cx/managed/Alloy/Core/RenderPasses.cs#L433) | — | Material programs need the correct source and a successful draw. | [14](#item-14) · [19](#item-19) · [19A](#item-19A) · [19B](#item-19B) |
| [modelcache](../references/cx/managed/Alloy/Core/RenderPasses.cs#L447) | — | Worker loads and resident model lifetimes require separate checks. | [12](#item-12) · [13](#item-13) · [13A](#item-13A) · [17A](#item-17A) |
| [dbanim](../references/cx/managed/Alloy/Core/RenderPasses.cs#L460) | — | Movement works. Add-in models, prop clips and event playback need coverage. | [22](#item-22) · [23](#item-23) · [23B](#item-23B) · [28](#item-28) · [36](#item-36) |
| [mdlparse](../references/cx/managed/Alloy/Core/RenderPasses.cs#L471) | Yes | Parsing a model is separate from the original engine’s comparison hook. | [13](#item-13) · [18](#item-18) |

<a id="abi"></a>

## Client calls into the host

The extension binds 27 ordinary operations, one catalog fixture and two diagnostic calls. The inventory also checks internal callbacks and database reads. A missing method name alone cannot prove a missing feature.

| Purpose | Bound calls |
| --- | --- |
| Lifecycle and presentation | [start](../godot-client/tools/alloy/alloy.cpp#L414) · [begin_area](../godot-client/tools/alloy/alloy.cpp#L415) · [draw](../godot-client/tools/alloy/alloy.cpp#L444) · [retire](../godot-client/tools/alloy/alloy.cpp#L446) · [shutdown](../godot-client/tools/alloy/alloy.cpp#L447) |
| Area and camera | [area_lights](../godot-client/tools/alloy/alloy.cpp#L420) · [area_fog](../godot-client/tools/alloy/alloy.cpp#L423) · [camera](../godot-client/tools/alloy/alloy.cpp#L443) · [grass_options](../godot-client/tools/alloy/alloy.cpp#L417) · [grass_material](../godot-client/tools/alloy/alloy.cpp#L418) |
| Tiles, objects and lighting | [place_tile](../godot-client/tools/alloy/alloy.cpp#L425) · [light](../godot-client/tools/alloy/alloy.cpp#L426) · [unlight](../godot-client/tools/alloy/alloy.cpp#L427) · [place](../godot-client/tools/alloy/alloy.cpp#L428) · [pose](../godot-client/tools/alloy/alloy.cpp#L429) · [remove](../godot-client/tools/alloy/alloy.cpp#L430) |
| Actor and equipment | [actor](../godot-client/tools/alloy/alloy.cpp#L431) · [piece](../godot-client/tools/alloy/alloy.cpp#L432) · [item_palette](../godot-client/tools/alloy/alloy.cpp#L433) · [dye](../godot-client/tools/alloy/alloy.cpp#L434) · [actor_pose](../godot-client/tools/alloy/alloy.cpp#L435) · [remove_actor](../godot-client/tools/alloy/alloy.cpp#L438) |
| Animation and gaze | [begin_look_at](../godot-client/tools/alloy/alloy.cpp#L436) · [end_look_at](../godot-client/tools/alloy/alloy.cpp#L437) · [play_animation](../godot-client/tools/alloy/alloy.cpp#L439) |
| Interaction | [highlight](../godot-client/tools/alloy/alloy.cpp#L440) · [target](../godot-client/tools/alloy/alloy.cpp#L441) |
| Fixture and diagnostics | [check_catalog](../godot-client/tools/alloy/alloy.cpp#L416) · [player_sample](../godot-client/tools/alloy/alloy.cpp#L448) · [stats](../godot-client/tools/alloy/alloy.cpp#L449) |

There are no dedicated calls for live resource invalidation, effect lifetimes, projectile endpoints, weather events, authored LODs or trigger geometry. Several values do travel indirectly. For example, draw includes elapsed time and area wind. An actor pose is not an independently owned effect.

<a id="build"></a>

## What the build changes

The pinned checkout is clean. The host project generates modified copies of 16 CX source files and excludes one original grass sampler in favor of a host implementation. This table covers source substitutions verified against the generated build files. Additional host classes supply inputs and policy. Real CX rendering and a byte-for-byte stock build are different claims.

[NWNAnalog.AlloyHost.csproj](../alloy-host/NWNAnalog.AlloyHost.csproj) · [build-cx-resources.ps1](../alloy-host/build-cx-resources.ps1) · [bind-frame-registry.ps1](../alloy-host/bind-frame-registry.ps1) · [bind-frame-inputs.ps1](../alloy-host/bind-frame-inputs.ps1) · [HostGrass.cs](../alloy-host/HostGrass.cs)

| Pinned source | Build | Reason or effect |
| --- | --- | --- |
| [GrassField.Samplers.cs](../references/cx/managed/Alloy/Pass/GrassField.Samplers.cs) | excluded | HostGrass supplies sampling data in place of the original engine sampler. |
| [MtrFeed.cs](../references/cx/managed/Alloy/MtrFeed.cs) | changed | Admit a mounted catalog as a material source and surface corrupt input. |
| [PltPalettes.cs](../references/cx/managed/Alloy/Db/PltPalettes.cs) | changed | Supply palette slots from raw catalog data. |
| [TexRegistry.cs](../references/cx/managed/Alloy/Db/TexRegistry.cs) | changed | Guard slot acquisition and roll back unsuccessful setup. |
| [TexRegistry.Load.cs](../references/cx/managed/Alloy/Db/TexRegistry.Load.cs) | changed | Read session bytes, disable fast previews and propagate a failed receipt as an exception. |
| [ShaderResource.cs](../references/cx/managed/Alloy/Core/ShaderResource.cs) | changed | Resolve shader text and library reads through the session catalog. |
| [VanillaShader.cs](../references/cx/managed/Alloy/Core/VanillaShader.cs) | changed | Adjust missing-source handling. The content-origin check still consults ResLocate. |
| [ScreenOwner.cs](../references/cx/managed/Alloy/ScreenOwner.cs) | changed | Use the host’s Vulkan window and present interval. |
| [AlloyGate.cs](../references/cx/managed/Alloy/Core/AlloyGate.cs) | changed | Check the standalone world pass, clock and host layout requirements. |
| [SeamDraw.cs](../references/cx/managed/Alloy/Db/SeamDraw.cs) | changed | Omit recording CX GUI windows for the game desktop. |
| [AlloyRenderer.DbPass.cs](../references/cx/managed/Alloy/Scene/AlloyRenderer.DbPass.cs) | changed | Check resource readiness during the world pass. |
| [SeamFrame.cs](../references/cx/managed/Alloy/Seam/SeamFrame.cs) | changed | Supply the full physical view rectangle for the live window. |
| [FrameHoist.cs](../references/cx/managed/Alloy/Db/FrameHoist.cs) | changed | Fold the area’s lighting from host state. |
| [FrameDelta.cs](../references/cx/managed/Alloy/Scene/FrameDelta.cs) | changed | Use elapsed seconds from the application clock. |
| [FrameRegistry.cs](../references/cx/managed/Framework/FrameRegistry.cs) | changed | Preserve callback exceptions until control returns from the native dispatcher. |
| [AlloyRenderer.cs](../references/cx/managed/Alloy/AlloyRenderer.cs) | changed | Expose the registration block for standalone startup and check callback registration. |
| [FramePump.cs](../references/cx/managed/Graphics/FramePump.cs) | changed | Check for a held image before counting a present and validate registration. |

<a id="method"></a>

## Scope and reproducibility

The snapshot is the local working tree on **perf/alloy-renderer** at base `fa606e0c39c85d0e0d34339d7c8d21f582c6b86f`, including uncommitted window handling, against **CX** `f95ec922b75d9b34d6577016e6deb6f0a8e84281`. The audit follows production emitters, extension bindings, host methods, generated changes and pinned consumers, then distinguishes live reports from fixture coverage and proposed checks. The six new reference-model fixtures were not run and supply no pass evidence.

Original numbers preserve the earlier inventory. Letter suffixes separate cases with different evidence. The live code now reaches material program registration, emitter channels, authored beams, halos, mist and trigger enrollment. Those calls were rechecked individually. Older broad claims of absence should not be carried forward.

Source references use paths relative to this file and line numbers from the snapshot. Report and screenshot links point to local test artifacts that may be absent from a fresh checkout. No server addresses or account details are required for this review. The scope is Alloy rendering in the ordinary NWNAnalog client, excluding unrelated CX game extensions.

**Terms.** CX is the pinned NWNCX:EE source containing Alloy. The host is NWNAnalog code that starts and feeds it. MDL and WOK contain models and walkmeshes. MTR, SHD and TXI describe materials, shaders and texture instructions. PLT supports palette layers. LOD means level of detail. A present submits an image for display. Visibility of the composed window is a separate check.

[Back to top](#top) · [Filterable copy](CAPABILITY-INVENTORY.html)
