# GOAL — COMPLETE NATIVE ALLOY INTEGRATION

## Mandatory update rule — keep changes out of CX/Alloy source files

**Do not directly edit existing CX/Alloy source files by default. Protect the original upstream checkout at all times. Keep standalone access in separate, clearly named bridge files whenever a patch is necessary. Apply this to existing exceptions as they are carried forward, as well as to new work.**

1. First use the unmodified upstream entry points. Change the authoritative NWNAnalog producer and use the native data, events and lifetimes CX already expects. Remove a previous patch if upstream now supplies the capability.
2. When standalone access still requires code, keep it in an isolated, project-owned bridge file for that one subsystem. Prefer NWNAnalog files compiled alongside CX or a separate standalone source module. Use an existing extension point or partial declaration where available. Keep bridge files separate from upstream changes so a later update can carry them forward independently.
3. A bridge may expose or bind real native inputs and callbacks and connect startup and release. It must never take ownership of CX behavior, make renderer decisions, translate scene or UI representations, impersonate the game, bypass an existing method, patch generated source or supply a fallback. Moving copied CX logic to a bridge is prohibited.
4. Only if the unchanged API and a separate bridge cannot reach the required operation may an authorized exception touch an existing file on the separate standalone branch. Demonstrate the failed alternatives, identify the smallest necessary declaration or call site and keep all separable access in the bridge. Apply section 4 and verify the project push and matching CX bundle before the change. An earlier exception authorizes only its recorded scope. No direct changes to the pristine checkout.
5. For each affected entry record the upstream owner, bridge path, any unavoidable in-file change and its reason. Review the diff against the actual release, check the pristine tree and matching bundle, and verify that removing the duplicate backend leaves CX executing the real operation. Do not treat a successful merge, a bridge filename or a clean build as proof.

## User direction — update CX/Alloy before returning to Phase 2, 24 December 2026

**The upstream update is the active prerequisite. Suspend Phase 2 at #39 until the updated client satisfies the native integration requirements below.** Preserve the existing three phases, the entire inventory, the absolute and final directives, all twenty sections and the user’s later instructions. Earlier results describe the versions actually exercised.

- Write project changes only on `main`. Push and verify project checkpoints only on `origin/main`. Leave the former project branch unchanged. Preserve project `8958ca73`, original CX v0.16.5 (`f95ec922`) and standalone `f8a1ad94` as the known working baseline. Use isolated source and build trees during migration. Keep upstream sources pristine and standalone changes separate.
- Start with v0.16.6 (`3fd19032`) to exercise the walking and streaming changes in isolation. Continue to the reviewed stable v0.18.6 (`d5083fdb8aa0116b9e72f11ae6988de428d88d2f`), including the native Rust backend and render passes. The intermediate release is not the destination. Assess the four reviewed changes through `c235efae` separately for applicability and record the result. Keep unreleased code out of the stable pin.
- Follow the existing inventory and execution loop. Resolve one dependency or affected function at a time with subagents on that topic. Read the new original implementation and its callers. Retain only necessary, previously approved standalone access within its scope, retire superseded changes, and change NWNAnalog to provide native inputs. Apply section 4 to every new exception, including the verified pre-change project push and matching bundle. No translation layer, fabricated engine state, parallel implementation or renderer fallback.
- Carry new or moved CX responsibilities into the corresponding existing entries. Reconnect all applicable functionality, including new capabilities, remove duplicate ownership and verify with real data, failure cases and teardown. Record version-specific evidence and gaps by ID. Preserve server authority, gameplay, UI, enhancements and diagnostics. Previous passes, a clean merge, compilation or registration alone cannot establish updated ownership.
- Verify reproducible builds with matching source pins and standalone bundle, native device and frame ownership, focused output, window transitions and isolated DensePerf entry, travel, rejoin, movement, interaction, shadows and shutdown on the updated build. Respect running games and prefer a secondary display. Keep timing and optimization in Phase 3.
- Once the update and affected Phase 1 obligations are verified, resume Phase 2 at #39 and recheck earlier evidence invalidated by the update. Continue through Phase 3 and section 20. Do not stop at the update.

## User direction — retire the original Godot renderer

Alloy is the sole rendering path for this client. Remove the original Godot renderer, its startup option, duplicate presentation code, work done for unused controls and renderer fallback paths. This direction supersedes all earlier instructions in this document to preserve an independently selectable Godot client or run new comparisons against it, including historical approval notes. Keep the existing server, gameplay, input, UI features, custom enhancements and debug tools working through their proper owners. The Godot runtime can continue to host the application and backend services that Alloy does not provide. Headless data checks do not constitute a rendering path.

## User direction — focused verification, 24 December 2026

Comprehensive visual parity is no longer required. Once the correct data, ownership and behavior are verified, trust Alloy to render it. Use targeted output checks for reported issues, missing inputs or content, and usability. This supersedes earlier comprehensive visual comparison requirements. Keep functional verification, lifetime and failure checks, server authority and the performance phase intact.

## ABSOLUTE DIRECTIVE — ALLOY OWNS EVERYTHING ALLOY CAN DO

**ANY AND ALL functionality that Alloy provides WILL be performed by Alloy. NO EXCEPTIONS without explicit user authorization.**

This is the highest-priority directive of this entire goal.

If Alloy implements a function, system, calculation, behavior, decision, process or capability, Alloy must be responsible for executing it.

This applies to everything, including:

- Rendering and presentation
- Frame management and scheduling
- Geometry and mesh processing
- Materials and textures
- Resource loading, decoding and caching
- Animation and skeletal processing
- Transform calculations
- Scene management
- Lighting and shadows
- Terrain construction and processing
- Collision and geometry queries
- Raycasting, picking and hit detection
- Camera calculations and obstruction handling
- Visibility and culling
- Level of detail
- Weather and environmental effects
- Particles and visual effects
- Highlighting and targeting
- Post-processing
- Resource ownership and lifetime management
- Every other capability implemented by Alloy

**This list is explicitly non-exhaustive.**

The absence of a capability from this list or the existing inventory does not authorize implementing it elsewhere.

The fact that a capability might traditionally be considered gameplay, physics, engine functionality or backend functionality does not exempt it from this directive.

If Alloy already performs it, Alloy performs it here.

Our backend supplies authoritative game data, resources, events and the native inputs Alloy requires. Alloy determines how its functionality operates.

Server authority remains intact. Alloy performs its existing client-side responsibilities.

There is no discretion to decide that a custom implementation would be easier, faster, simpler, more appropriate or more convenient.

**USE ALLOY.**

---

# 1. OBJECTIVE

Take EVERY function previously identified in the Alloy function inventory as requiring external integration and connect it to our engine/backend.

The authoritative inventory is:

`alloy-host/CX-FUNCTIONS.txt`

The working branch is:

`main`

Work through the existing inventory ONE FUNCTION AT A TIME, in the order provided, until every required integration has been accounted for and completed.

The discovery and classification phase has already been performed.

- DO NOT restart it.
- DO NOT create a new integration strategy.
- DO NOT expand the scope of the task.
- DO NOT redesign the renderer.
- DO NOT generate another general inventory.

The existing integration inventory IS your task list.

The ultimate objective is for NWNAnalog to use the complete original CX/Alloy implementation for every capability available within it.

---

# 2. MANDATORY PHASE ORDER

This goal consists of three strictly ordered phases.

## PHASE 1 — COMPLETE NATIVE INTEGRATION

- Connect every required original Alloy implementation.
- Supply all required native backend inputs.
- Eliminate duplicate functionality.
- Eliminate translation layers.
- Transfer ownership of every applicable responsibility to Alloy.
- Disconnect corresponding legacy implementations.
- Verify native execution, inputs, ownership and lifecycle.
- Record visual discrepancies without investigating or correcting them.

## PHASE 2 — FUNCTIONAL CORRECTNESS AND TARGETED OUTPUT CHECKS

Begins ONLY after Phase 1 is complete.

- Verify functional parity with real content and confirm that Alloy receives the right inputs.
- Resolve missing content, incorrect input and reported usability problems, including the hard-to-read translucent Alloy settings panel.
- Verify complete DensePerf gameplay.
- Use targeted output checks where needed to validate these findings.

## PHASE 3 — PERFORMANCE

Begins after functional correctness and the targeted checks in Phase 2 are established.

- Profile performance, including the reported sharp drops during walking. Do not collect frame times while a user game is open.
- Compare matched frame times.
- Identify remaining bottlenecks.
- Optimize backend behavior where appropriate.
- Verify performance improvements without sacrificing functionality or fidelity.

**DO NOT PREMATURELY ENTER A LATER PHASE.**

An incomplete integration is never an appropriate foundation for visual polishing or performance optimization.

---

# 3. MANDATORY EXECUTION LOOP

Starting with the first incomplete integration entry:

1. Identify the current inventory function.
2. Read its original CX/Alloy implementation.
3. Read its existing callers and execution requirements.
4. Identify exactly what our backend must provide.
5. Identify any existing Alloy functionality related to the required operation.
6. Identify any existing backend functionality that satisfies those requirements.
7. Identify any existing backend or Godot functionality that duplicates Alloy.
8. Make the necessary changes to our backend.
9. Connect the original Alloy implementation.
10. Confirm the original implementation is executing.
11. Disconnect the corresponding duplicate execution paths.
12. Verify the connection again with those paths disconnected.
13. Update the existing inventory with the result.
14. Immediately proceed to the next incomplete function.

Repeat until the entire integration inventory is complete.

- Do not work on multiple integration entries simultaneously.
- Do not jump between unrelated functions.
- Do not stop after completing a batch.
- Do not stop to produce a progress report instead of continuing work.
- Do not request confirmation between functions.
- Do not abandon the execution loop because another task appears more interesting or important.

---

# 4. ALLOY IS IMMUTABLE

**The mandatory bridge-file rule at the top of this goal applies to every standalone change. Recheck old in-file patches before porting them. Keep access separate and native. A bridge does not expand the scope of any exception.**

Alloy is an existing, functioning renderer.

**Our backend is responsible for accommodating Alloy.**

Under absolutely no circumstances may you independently:

- Modify Alloy.
- Rewrite an existing Alloy function.
- Reimplement an existing Alloy function in our backend.
- Copy Alloy's implementation into another location.
- Create an equivalent or substitute implementation.
- Bypass existing Alloy functionality.
- Introduce fallback implementations.
- Manually reproduce behavior already handled by Alloy.
- Replace Alloy's internal execution paths.
- Override private Alloy state to bypass an initialization requirement.
- Modify generated copies of Alloy source.
- Modify Alloy through build-time source substitutions.
- Introduce host partial classes that replace or circumvent Alloy behavior.
- Fabricate original-engine services, objects or handles.
- Change Alloy's algorithms, shaders or internal decisions.

These restrictions apply across the ENTIRE repository, including generated files, build scripts, dependencies, extensions and intermediate outputs.

If Alloy already implements something, USE THAT IMPLEMENTATION.

If you cannot currently use that implementation, resolve the backend integration issue preventing you from using it.

Difficulty accessing an existing implementation is NEVER justification for recreating it.

### Existing approved exceptions

Previously explicitly authorized exceptions retain only their originally approved scope.

They do not establish permission for any additional modifications.

The user subsequently approved the following 17 standalone access and startup changes after reviewing their dependencies. Apply them on the separate CX branch or in NWNAnalog's approved layout initializer. Keep the original executable startup, algorithms, shaders and pinned checkout intact. These approvals supersede the corresponding requests for permission in the historical inventory evidence.

1. Bind the object and part layouts from CX's pinned build table for CX-owned objects.
2. Share the existing skinned-mesh query registration with standalone startup.
3. Give the CX emitter service the standalone simulation clock and teardown.
4. Bind real actor and callback layouts for the original object factory and slot 11.
5. Use the CX scene layout, constructor, geometry, focus, animation and destruction.
6. Share native renderer pass registration with standalone startup.
7. Start CasterPass for CX arena-owned triangle batches only, without original executable primitive hooks.
8. Deliver area load, success and failure to the original LightmapBake lifecycle.
9. Bind the session texture catalog and actual missing-resource results to TexRegistry.
10. Feed the tileset's GENERAL.EnvMap CResRef to AlloyEnvMap's own selection and adoption path.
11. Release AlloyEnvMap's held texture at session disconnect.
12. Supply real scene, camera, directed and follow state to stock camera obstruction and keyhole handling.
13. Supply viewport, screen and GUI scale to SeamFrame.Latch.
14. Admit and remove native triggers using live IDs, geometry and payload.
15. Expose native trigger state and colour setters for the same IDs.
16. Supply area reset, tileset, placement and weather state to CX's weather service.
17. Deliver real actor contacts to CX's footfall service using its clock, cover and body state.

Four subsequent approvals are separate and limited to these exact changes on the standalone branch.

- Have CX allocate the three standalone Vulkan G-buffer images without aliasing at creation or resize. Keep the original game, reflections and validation unchanged.
- Let ShaderResource.ChainUp recognize the attached standalone shader reader. Retain the original byte reader, shader selection, shader sources and compilation.
- Release only Pixels and Ripple on recycled standalone catalog jobs. Leave active texture slots, decoding and original-game jobs unchanged.
- Let DbTriggers.Cast read the eligible IDs for the current standalone pick before testing standalone trigger intersections. Preserve original game queries and intersection math.

The user separately approved nine additional standalone changes after the direct source build exposed the following dependencies. These are limited to the separate CX branch. Preserve original executable startup, algorithms and shaders.

1. Bind and unbind the standalone frame clock in seconds for FrameDelta. Keep its existing step calculation.
2. Let AlloyGate check the actual pinned layouts, registered draw and world pass with clock in place of the original executable identity and two GL hooks.
3. Skip the original executable's UI recording when that UI is uninitialized in standalone mode. Preserve the session gate, GUI flush and frame release.
4. Let ScreenOwner and the Vulkan backend accept the standalone Win32 window, presentation interval, resize events and log. Omit the absent engine GL reset. CX owns surface creation, validation, resizing and presentation.
5. Keep the first standalone frame callback exception within the managed dispatcher until Rust returns. Skip later managed callbacks during the failed walk, restore nested state and rethrow.
6. Let MtrFeed.Attach recognize the attached standalone resource catalog.
7. Read palette bytes through the attached standalone catalog before CX's original decode, composition, grading and publication.
8. Bind the standalone scene, grass material records and settings to GrassField. Use the scene database for enrollment and retire bindings with their scene.
9. Let GrassField hold and release native catalog atlas IDs, use its existing Vulkan readback in the absence of original CPU textures and retire pending reads on scene teardown.

The user separately approved standalone GuiPass startup and teardown on the separate CX branch for entry 39. Use the existing pinned window dimensions, stock registration and flush. Preserve the original startup, drawing logic, shaders, fonts and input.

The user approved two further standalone inputs for entry 39 on the separate CX branch.

- Feed the actual panel viewport and window scale to GuiUpscale, font baking and GUI animation. Preserve CX projection, picking, drawing, shaders and original-game startup.
- Let Native.Codepoint use the standalone session's active 256-entry code page. Preserve the original font baker, supported character set and text implementation.

The user separately approved only the standalone EditSelect inputs on the separate CX branch. Supply the actual focused CX text ID, pointer events and modifiers, backspace and clipboard callbacks. Keep CX selection logic, the original game handlers and startup intact.

The user approved three further #39 exceptions limited to the separate CX branch. Preserve original startup, algorithms, shaders, drawing, composition and the pinned checkout.

- Start and release standalone UiHost using the session, HUD visibility and window scale. Preserve the existing layer order and recording.
- Start and release CX's customizable quickbar with actual slot and key settings, pointer, modifier, coverage and focus state and callbacks for activation, binding, rearranging, dragging and tooltip content. Keep CX's grouped movement, layout, hits and drawing.
- Allow standalone TextRig and RadialIcons to use the actual catalog, item IDs, icon resources, dimensions and palette inputs, and release those resources with the session.

The user then approved only standalone lookup and resource lifetime for window skins through Skin.Exists and TextRig.ResolveSized. Use the attached catalog and CX texture IDs and dimensions. Preserve skin selection, layout and drawing.

The user separately approved only the standalone item-spell inputs for QuickbarNative.ItemSpellIcon. Supply the real base item, active properties, spell rows and sub-spell IDs. Preserve CX suppression, property checks and sub-spell selection.

The user separately approved three #39 chat exceptions on the separate CX branch. Keep the original startup, chat logic and rendering intact.

- Standalone ChatService startup and teardown with incoming text, channel, sender, portrait name, roster and clock inputs. CX owns message processing, tabs and layout.
- Standalone focus, keyboard, text, pointer and clipboard input and callbacks for chat and typing requests through NWNAnalog's existing server connection. CX owns editing, commands and recipient selection. Use isolated DensePerf for the live checks.
- Standalone speaker portrait lookup through the active catalog and release of chat portraits and window artwork on teardown. Keep CX portrait size selection and drawing.

The user approved four more narrowly scoped standalone chat inputs on the separate branch for entry 39.

- Supply the controlled actor ID and position and current area creature IDs, visibility, names and positions to CX completion. Preserve its eligibility checks, sorting, roster handling and completion logic.
- Supply only FilterChannel's six TLK channel names, 66751 through 66756, from the active language and server overrides. Preserve CX tab and channel decisions.
- Supply the current chat keys and clipboard callbacks to the chat settings editor only. Preserve other editors, the original game and the existing editing logic.
- Supply actual window foreground state to CX's optional chat notifications and use the existing poll and session teardown. Preserve the default off setting. Do not emit desktop notifications in tests.

The user subsequently approved only the standalone compass visibility connection on the separate branch for entry 39. Supply the client's preference to QuickbarService.ApplyCompass and return its applied visibility to the current standalone HUD for both bar modes. Preserve the original visibility rule and original game path.

The user separately approved the actual stock GUI hit input for standalone chat and the existing CX RoutePress and RouteWheel paths for that case on the separate branch. Preserve server window handling, pointer motion, grab handling and the original game path.

The user subsequently authorized the complete inventory handoff for #39. Use the separate branch for standalone InventoryService lifecycle, player panel visibility, existing UiHost windows and frame callback. Supply actual player, equipment, repository, container, property, page, catalog, language and label inputs. Connect the existing CX keyboard, pointer, focus, modal, drag, target and action handlers to the client's real inputs and server-authorized inventory, container, store, barter, quickbar and gold requests. Retain the original game path, CX decisions and independently selected Godot comparison.

The user separately approved using a second instance of CX's inventory window on the standalone branch for an actual server-disclosed henchman, with independent items, pages and resource lifetimes and existing read-only permissions. Keep the controlled player separate. Permit only the existing owner- and receipt-checked window and page requests. Verify using a separate local GodotQuick3 test server.

The user also approved cancellation of only the standalone pending item press or drag matching a withdrawn inventory item. Keep ordinary input, unrelated controls and original-game behavior intact.

The user subsequently approved two standalone inventory overlap fixes on the separate CX branch. Keep the open player gold prompt above the second inventory and route a player release covered by that inventory through CX's existing blocked-drop check. Preserve original-game behavior, drop rules and server permissions.

The user separately approved only the standalone item menu inputs and lifecycle on the separate CX branch. Allow RadialService startup and teardown for item menus, real item action slots, child menus, activation callbacks, character identity and window input. Retain CX placement, navigation, pins, drawing and normal-game behavior. Server authority and independent Godot selection remain intact.

After distinguishing these from inventory, the user also approved standalone world, portrait, keyboard and non-item quickbar menu connections to the same RadialService. Supply the actual menu kind, target, gameplay slots and child menus, activation callbacks and session lifetime. CX retains navigation, pins and drawing. No dummy inventory items or changes to original-game behavior.

The user separately approved only the standalone SelfActions connection on that branch. Give CX's existing “Everywhere (as self)” pins the actual player identity, allowed action IDs, target validity and server-checked callbacks. Retain CX's handler allowlist, pin storage and selection rules. Preserve original startup and never fabricate original game objects or addresses.

The user separately approved three spellbook connections for #39 on the standalone CX branch. Keep original-game startup, CX layout, navigation, drawing, spell aggregation, target selection and profile rules intact.

- Start and release SpellbookService and its spellbook, Quickcast, spell wheel and shared menu through UiHost with live window input, modal state and catalog artwork.
- Let SpellbookNative read the server-disclosed player, classes, feats, slots, known and prepared spells, uses, target facts and active game tables.
- Connect spell cast, cursor, examine, prepare, unprepare, quickbar and sound outputs to NWNAnalog callbacks. The server continues to authorize gameplay. Test actions on an isolated server.

The user explicitly approved two #49 and two #50 changes on the separate standalone CX branch. Preserve the pinned checkout, original startup, CX algorithms, selection, input and drawing rules and server authority. Verify the pre-change project push with its matching bundle before editing.

- For #49 let TabTargetService start and stop with actual session, object, camera and window event inputs and action callbacks. Keep CX lock, cycling, click, cast and release decisions.
- For #49 register and release the target frame with the existing standalone UI and supply real name, portrait, reaction, condition and mouse inputs. Keep layout, dragging, countdown, close and drawing in CX.
- For #50 let MouseLookService and pointer capture start and release with the actual window, pointer, key, focus and camera inputs and callbacks. The original service requires WinMessageHandler, SDL, module and camera symbols that the standalone window cannot provide. Keep the existing CX controls, sensitivity, cursor rules and crosshair.
- For #50 connect the original target and feedback paths to real CX camera and picks, live object and cursor data, server-checked target actions, outgoing action and queue facts. Preserve CX selection, aim, walk suppression and crosshair feedback rules. Do not synthesize engine objects or substitute real network messages.

The user explicitly approved six more standalone changes. Verify a pre-change project push with the matching CX bundle before editing the separate CX branch. Preserve original executable startup, shaders, server authority, and existing CX rules.

- For #50 let the existing feedback classifier take just six minor IDs from the standalone protocol. The original IDs for cancel, talk, item, use, cast and selected differ from the server's 20, 8, 9, 11, 18 and 37. Keep normal defaults, offsets and actual wire packets.
- For #51 connect CameraService startup and release, the actual camera, controlled player, movement, mode, locks and camera state. The original requires executable hooks and a module layout probe. Preserve CX gates, recentering, smoothing and projection.
- For #51 register and release the real native follow state with the CX scene camera, including input impulses and collision results. The original requires the game's behavior constructor and virtual method addresses. Keep the solver intact. No imitation engine pointers.
- For #52 connect CameraDriveService lifecycle, the live six held keys and walk, creature and camera facts and the existing movement sender's steering, send and stop callbacks. The original requires UpdateDriveMode and game memory. Keep CX heading, facing, turn rate and cancellation.
- For #53 connect FreeCameraService startup, teardown, window and pointer events, chat focus, HUD visibility and cursor callbacks. The original requires WinMessageHandler, SDL and HUD toggle functions. Preserve CX controls, speed, roll, field of view and release rules.
- For #53 supply the real controlled creature, combat state, camera, server distance limit and held movement keys and connect the chase-state outputs otherwise accessed through the original module. Keep CX entry, combat exit and leash rules unchanged.

The user explicitly approved two standalone connections for #54 and #55. Before each change, push the project checkpoint and verify the remote commit and matching standalone CX bundle. Keep the pinned source and original executable path intact.

- #54 may start and stop HotkeyServerLinkService with the standalone connection, receive the real server device frames through CX's original Rust dispatcher and return CX's UI events through that session. The original receiver requires HandleServerToPlayerMessage. Preserve policy decisions and consent checks. No new key capture, simulated consent, or original-game message objects.
- #55 may connect HotkeyHandshakeService to the real accepted login, CX announcement and device-property outputs and disconnect. Its normal path requires HandleServerToPlayerLogin and the game's device API. Keep CX's own live capability tests, session resets and announcement rules. No advertised key list or invented capabilities.

The user explicitly approved two #39 barter connections on the separate standalone branch. Verify a project push with the matching bundle before editing. Keep the original executable path and server authority intact.

- Supply the real CX trade grid hit, item dimensions, occupied cells and offer callback to InventoryNative.Offer. Its normal inputs are the original game's GUI manager, item, multi-inventory box and message functions. Keep the offer decision, cell choice and pending handling in CX.
- Open CX's inventory gold prompt from barter. Supply the actual partner, grid cell, lock state and trade lifetime to its drop path and cancel when the active trade ends. Preserve the existing amount entry, carrying and ordinary world destinations.

The user authorized the existing second built-in test participant only for isolated local barter verification with disposable characters, including offers, gold, exchange and cancellation. Do not change the selected login, disclose login information, or use the participant on any external server.

The user explicitly approved three #39 conversation connections on the separate standalone branch. Verify the pre-change project push and matching bundle before edits. Preserve the original executable, CX decisions and server authority.

- Start and release DialogService with the real session, HUD visibility and window inputs. The original service requires the game's GUI, message object and five hooks. Keep its own UiHost window, layout, picking, animation and drawing.
- Supply the existing entry and reply paths with the decoded server text, speaker identity and portrait, reply IDs, availability counts, page flags and close events. Keep Interact notification and selection in CX.
- Use existing window key and clipboard callbacks. Connect only CX's reply, abort, local close and rejection handling to the current game session. CX decides what to send. Use one disposable character on an isolated local server for live verification.

The user explicitly approved three #39 nameplate connections on the separate standalone branch. Verify the pre-change project push and matching bundle before editing. Preserve original executable startup and CX decisions. Use isolated DensePerf for live checks.

- Connect NameplateService startup, HUD and session lifetime, hover and highlight events, speech and quick-chat input and teardown. The ordinary bubble and feedback hooks require the original game. CX keeps its window, channel rules, duration, queue and drawing.
- Allow PlateTable to read actual object IDs and lifetimes, names, reactions, health, visibility, caption overrides, CX camera and projected anchors, and active damage labels. The original table requires game pointers. Keep selection, placement and release in CX.
- Supply the standalone catalog for portrait lookup and release and connect optional name clicks to CX's existing Tell editor. A click must not send chat.

The user explicitly approved two #39 floating combat text connections limited to the separate standalone CX branch. Verify the project push and matching standalone bundle before editing. Preserve the original game startup and hooks.

- Start and release CombatTextService, its window and font ownership with the standalone UI. Give its existing capture path actual composed text, font and colour from gameplay feedback in place of the unavailable ShowFloatyText hook. Keep classification, colour parsing, stacking, animation and drawing in CX.
- Supply the existing standalone nameplate identities and live anchors for pending and active combat text and withdraw the exact retired target. Preserve the original game's pointer access and remove matching Godot labels in Alloy mode.

For subsequent small exceptions only, the user authorized proceeding after a successful Git push of the pre-change checkpoint. Document the exact need and scope. Push the current NWNAnalog branch with its matching standalone bundle to the project remote and verify the remote commit before making each such change. A local commit alone does not satisfy this condition. Larger exceptions still require explicit approval.

Small standalone keyboard exception for #39 under the pre-change push rule. The spellbook search, loadout name and radial rename controls use shared TextInput, which compares SDL key codes and calls original clipboard functions. The standalone spell menu also checks SDL arrow codes in CascadeMenu. NWNAnalog supplies actual window keys and clipboard callbacks to SpellbookWindowInput, but these controls cannot receive them. After the verified checkpoint, pass those same inputs only to these three spell editors and the spell context menu. Preserve CX editing, selection, navigation and original defaults for all other callers.

Small standalone spell binding exception for #39 under the same pre-change push rule. CX's KeyNames.Code normally queries SDL. Without SDL it gives lowercase ASCII for letters and cannot resolve named function keys. The desktop sends physical window key codes to the shared CX keyboard dispatcher. Changing those events would break other controls and the open wheel. After a separately verified checkpoint, supply the actual window key name lookup to KeyNames only when SpellbookService reads its two standalone bindings. Keep CX chord parsing, mouse buttons, modifiers, ownership and dispatch intact. Do not install a global lookup or a key translation table.

Small #39 standalone model access exception under the pre-change push rule. NWNAnalog needs the authored local height of HeadConjure and nested placeable head_hit nodes. DbAnim.PartWorld is the animated, placed pose. Dynamic props already carry their placement at tree creation and static trees can be flattened. ModelDef.Find locates the node, but DbAnim.RestWorld, which computes the authored transform through its original parent chain, is private. After a verified project push, change only that method's accessibility from private to internal on the separate standalone branch for the NWNAnalog input reader. Preserve its body, all existing users, model and animation ownership, shaders, original startup and the pinned checkout. This does not authorize any changes to the nameplate service or table.

Small #40 standalone GobGlow attachment and release exception under the pre-change push rule. GobGlow.Attach resolves the four Scene highlight statics and DeltaT solely from named symbols in the original executable. NWNAnalog has the LoadArea values and the real pinned presentation clock, but cannot supply them there without imitating the executable. After a verified push, share the existing attachment logic with those five standalone inputs on the separate CX branch and release that scene's binding, texture and pulse state before its catalog retires. Preserve the original executable path, highlight staging, pulse, draw code and shaders. Use the existing scene texture slot and remove the host's private writes and manual Begin calls.

Small #41 standalone runtime and shader-table binding exception under the pre-change push rule. AlloyRenderer.Initialize reads GLRender's runtime and four table pointers solely from the original executable's exports. DbKeyhole.Standalone accepts camera data and the two numeric arrays but cannot bind those arrays or the runtime to the renderer. After a verified push, let the separate CX branch bind and release the same five native inputs for a real world camera using the renderer's own initialization path. Use the same I/F arrays as DbKeyhole and keep V/V4 bound for the camera's lifetime. Runtime follows the live camera owner. Preserve DbKeyhole.Write, shader upload, scriptable slots, shader sources and original startup. Remove the two host partials' private writes.

Small #42 standalone catalog-release exception under the pre-change push rule. FrameSnapshot.OwnNoise latches a private TexId and a one-shot request for solid_noise. Closing the texture registry cannot reset either, even after a failed load. The host currently writes both fields through a partial class. After a verified push, let the standalone TexRegistry.Catalog lifetime notify FrameSnapshot when its source is detached or replaced. FrameSnapshot releases its own ID and clears its request, with read-only access to that ID and request state for verification. Leave acquisition, selection, water rendering, shaders and the original game path intact.

Small #47 standalone water-setting input under the pre-change push rule. The user requested a working control. NWNAnalog already saves graphics.water.shiny. PartTable.Resolve can only look up g_nEnableBumpyWater in the original executable, along with other functions standalone CX does not use. There is no supported configuration entry, and writing the internal symbol pointer from the host would bypass initialization. After the verified push, let PartTable on the separate branch bind and release the live standalone setting at its own input boundary. Leave BumpyWaterOn, DrawRecipe classification and reclassification, shader code, original startup and the renderer's separate master switch intact.

Small #44 standalone settings window draw and release exception under the pre-change push rule. KnobPanelService.Initialize already registers its actual window without using the hooks argument. Draw still requires NullGl.Active or Gl.Init, neither available in the standalone Vulkan recorder. Close only releases input. The window, two native skins, face owners and batch remain private across areas with no teardown. After the verified push let the same Draw run in the active standalone UiHost and GUI recorder, and let the service close, unregister and release only its own standalone resources. Expose its actual window, panel and submitted vertex count for input ownership and verification. Preserve Initialize, Open, layout, Emit, ordinary startup, original graphics checks and shaders. This does not authorize changing settings or keyboard rules.

Small #44 standalone settings keyboard input under the same pre-change push rule. KnobPanel.Edit and its waiting key row compare SDL constants for Escape, Enter, editing and function keys. KnobPanelService polls SDL modifiers. NWNAnalog already supplies actual key codes, clipboard callbacks and held modifiers through the spell window, but the panel has no access to them. Emulating SDL or rewriting the key events in the host would be a translation layer. After this verified checkpoint, allow only the service's own standalone panel to read those same live inputs and release them on detach. Preserve the existing UiHost dispatcher, field editing, waiting, confirmation, control actions, stock defaults and all other panel instances. Key name and conflict lookups remain separate.

Small #44 standalone settings draw observation correction under the pre-change push rule. The existing standalone counter reads only the last overlay batch. In native skin mode KnobPanel.Emit submits its body and clears that batch before returning, so an empty tooltip gives zero even for a full panel. After verifying the checkpoint, measure the existing service's own contribution to the active UiHost layer's recorded vertex count around Emit and DrawBatch. Keep drawing, recording, artwork and all other windows unchanged.

Small #44 standalone spell widget closure under the same pre-change push rule. CX's Quickcast and radial settings call SpellbookService.Relayout. Turning a widget off stops drawing but the window remains open and its CX hit tests still accept input. The host used to close both from a shared Godot preference. With that duplicate disconnected, NWNAnalog receives no before-change event and OpenRadialAt returns once disabled. After the verified push let CX on the standalone branch close only a disabled open widget using its own existing close paths and keyboard release. Do not change the original executable or any layout, toggle, casting or hit-test rules.

Small #44 standalone spellbook default under the pre-change push rule. The standalone client has no stock spellbook. SpellbookKnobs uses an original-game master default of false. The host currently forces Enabled.V true on every admission, overriding the player's saved Off choice. A one-time write only for absent keys would also undo a saved Off because KnobFile.Compose omits values equal to the declared default. After a verified push, use the armed standalone AlloyGate as the default for only this master on the standalone branch. Remove the host override. Preserve standard game startup, the CX preference reader, command gate, master handler, UI and all other defaults.

Small #44 standalone key capture inputs under the pre-change push rule. KnobPanel.KeyRow waits for modifiers by SDL key number and asks SDL for a non-printable key name. Without SDL it cannot bind a physical function key. It also checks competing CX bindings using SDL codes even though the spell service reads the window's codes. After the verified checkpoint, let only the standalone service panel pass the actual window modifier keys and native key name and code lookups to KeyNames and the panel's existing KeyClash checks. Keep CX's chord syntax, mouse handling, conflict decisions and confirmation. Preserve other panels and original executable startup. No changes to InteractInput.GameKeyAction. Bare game action conflict labels depend on the same real world as #46.

Small #46 standalone Interact inputs and feedback lifetime under the pre-change push rule. InteractInput.Use registers the original chord and resets its Rust state. Its KeysChanged and KeyDown read SDL names and modifier numbers even though the existing settings panel uses actual window codes. Expose only the active IInteractWorld's optional KeyNames.WindowKeys input to those two reads on the separate CX branch. FeedbackLine.Register creates an anonymous window and privately holds its face, timestamp and batch. NWNAnalog cannot release them when an area ends. After the verified push allow that service to unregister and release its own standalone window, face and cached line on teardown. Keep feedback registration, drawing, all key, eligibility, cycling, action and queue rules, the Rust core, original startup and pinned checkout intact.

Small #39 standalone inventory cell access under the pre-change push rule. Dragging a disclosed B offer back into the player's R backpack requires InventoryWindow.StoreCell for the real scaled footprint, page and occupancy. Its only release caller always posts Buy. HitTest alone returns a point, and sending a purchase or duplicating CX's placement math in the client is unacceptable. After a verified project checkpoint with the matching bundle, expose only StoreCell as internal on the separate standalone branch. Keep the method body, all existing callers and the original executable unchanged. Reuse it with the actual item and CX hit for the server-authorized barter removal.

Small #39 conversation portrait input under the verified pre-change push rule. TextRig.DrawPortrait refuses all textures without the game's AurTextureGet and AurTex. The standalone catalog already selects, holds and releases portraits. Accept only that selected standalone texture in the existing DrawPortrait call for DialogService on the separate branch through TextRig.ResolveTid. Preserve the original game path, crop, quad, clipping and draw logic. Do not add a second drawing path.

Small #39 standalone stock panel input access under the verified pre-change push rule. DialogService.TakeEntry explicitly returns a node to the game when its window is disabled or the HUD is hidden. The standalone replies and key inputs currently reject that result. Supplying the installed PNL_DIALOG scene to Alloy alone cannot reach the private MakeReplies, Select and SendEscape decisions. After the verified checkpoint let only those standalone nodes reuse the same message fields, reply publication, key handling and choice methods, exposing CX's actual reply rows and accepting the picked row from the installed panel. Do not build a second CX window or change TakeEntry, selection, abort, availability, drawing, original executable behavior or the pinned source.

Small #39 tooltip scene input under the verified pre-change push rule. The first live nameplate trial stopped in the action menu. DbGui refused the tooltip as a vanilla speech bubble because both use PNL_BUBBLE. TooltipProbe.Scene is the existing assembly-visible scene ID read by DbGui. Only the original game's ShowTooltipText hook sets it. After a verified checkpoint, publish the actual standalone tooltip scene ID in that field on placement and release it on teardown. Put both comparison columns in that same scene using their own native controls. No CX source edits, renamed scenes, suppression overrides, fake game objects or changes to DbGui's rule.

Small #39 standalone VoiceMenu category input under the verified pre-change push rule. VoiceMenu.NewWindow is callable, but Draw reads only the original executable's CQuickChat and Observe closes the window on every frame without it. Supplying ready-made visible rows or replacing DrawContent would bypass the original Rows selection and observer. After a verified project push with matching bundle, let VoiceMenu on the separate branch read only the active standalone category, its real child indices, hotkeys and localized text, and release this input on retirement. Keep the original Draw, Observe, Rows, mouse handling, VoicePanel, settings and executable hooks. Use existing NewWindow and Panel.Select for registration and the game selection callback. No simulated game pointers. Include read-only verification of that category’s submitted vertex count. The chatbox and chooser share an overlapping UiDrawList and adjacent batches can merge without retaining a window ID.

Small #39 standalone in-game Options gear connection under the pre-change push rule. UiHostService.Initialize privately registers the settings gear after original executable hooks. DrawGear requires GL even during Vulkan recording and ResumeFromOptions requires a game panel pointer. The client cannot attach this private window or perform its release action without impersonating those services. Share its existing registration with InstallStandalone, accept the active standalone GUI recorder, take real Options visibility and the normal Resume callback, and release the gear window, cached references and callback at teardown. Expose the original UiInputService.MenuWindowAt hit and the gear's own submitted vertices for the live pointer and verification. Preserve CX's original gear, glyph baking, settings, hit, press and release behavior, the original game path and the pinned checkout. No change to pregame startup.

The user explicitly approved only the #39 standalone main-menu flag and release after the verified pre-change push. UiHostService.RefreshGate reads the lifetime of the real CMainMenuPanel from the original executable. Standalone Record skips that method and SetStandaloneState has no menu input. GameGate defines the UI host as the sole writer. Neither opening a pretend module nor using the in-game Options flag represents pregame. After a verified project checkpoint with matching bundle, give only UiHostService.SetStandaloneState the actual main menu lifetime on the separate branch and clear AtMainMenu on release. Exclude movies, loading, server browser and character creation. Keep the flag while the main menu is hidden by its pregame Options child. Preserve the original RefreshGate, settings window, gear, recording, hit and key decisions, executable startup and pinned checkout.

The user subsequently authorized self-approval of necessary exceptions of any size only after trying to avoid the exception. This supersedes the earlier size limit and the requirement to obtain a separate user reply for a demonstrated necessary exception. It does not waive the pre-change checkpoint rule. Document the actual backend or existing-CX approach tried, its result, the dependency and the minimum change. Before every exception, push the NWNAnalog pre-change checkpoint with its matching standalone bundle and verify the remote commit. Preserve the pinned checkout and original game behavior. Record the exact approved scope and verify the result before continuing. This authorization applies to the Alloy integration only.

Self-approved #39 standalone module retirement exception after verifying project checkpoint 29cb62063d8baa1e1eb1f8d2a85f02f5ba9bd210 with standalone bundle 388b8a318a901e3807fa0c22da07d183dabcce0e. In gear39pregame-j the host called DbFeed.ModuleEdge before closing its world catalog and cleared GameGate.InModule at EndCatalog. The first subsequent menu PostPresent repeated the unload, detaching two live menu models and two textures from lookup on both returns (live-57476.log lines 8433 and 11036). Only AlloyRenderer.EndFrame consumes the module transition. The last actual world PostPresent has completed before the client learns of disconnection. Calling it early or adding an extra EndFrame would advance the camera, wind and frame identity without a presentation. After a verified pre-change push, expose only CX's existing module departure and latch update at standalone retirement on the separate branch. Keep EndFrame's original order and behavior, retain catalog cleanup for unpresented areas, and retire the actual world resources before attaching the next catalog. No fabricated frame, private host writes, shader edits or changes to the pinned checkout.

Self-approved #39 standalone shadow retirement exception after verifying project checkpoint ea488ab1cf086fba7a2dd951b0fa055dc9413b83 with standalone bundle e51e79ba52ed5797924b8c775eed7c0063569b33. The renderer transition does not clear CasterPass's separate private module state. Removing NWNAnalog's manual OnPassSlot at disconnect with only the renderer transition installed failed water_noise_check on DensePerf with “CX retained shadow views after module exit” (edge39-water_noise_check-f57dbabf6508462c930c9e3dbb9778ea). The public pass increments the caster frame and freshness counters even with the module closed. ShadowInvalidate and the pass registry do not release the previous caster set. After the next verified checkpoint, let the standalone renderer notify CasterPass of that actual departure through the existing module release, without stepping a pass. Invalidate the outgoing frame's cover and collection continuity, clear the last-view count, preserve the stock game path and leave all shadow algorithms, assets and shaders intact. Remove the host's extra pass and verify teardown and real re-entry.

Self-approved #39 standalone GUI startup exception after verifying project checkpoint fd5e4c5e0fdbf82504c760c8e7be9982d31d6461 with standalone bundle 990dd2b0f0c77dea984b18ed7f9e348aa15e2be7. On a fresh cache with no pregame flush, LightmapBake.CompileNotice reaches LoadScreen.Notice and GuiPassVk.ReplayNow while the first GuiPassVk.Make is compiling shaders. TakeNow uses Ensure, but only the later regular flush calls Stage to allocate the loose uniform buffer. Chapter 1 cold baked_lights_check logged two GUI builds around “REFUSED UpdateBuffer: stale buffer” in live-19000. Calling GuiPassVk.PrewarmWindows from NWNAnalog after catalog attachment gave the same result in live-30156 lines 287–292. It requires the already-initialized device and does not allocate that buffer. The only existing caller of both Ensure and Stage submits a GUI frame. After a verified pre-change push, expose only the existing device initialization and staging for standalone startup with the actual attached catalog on the device thread, before an area can request a compile notice. No manual flush, fake frame, synthetic window, suppressed notice or change to cold shader selection, source, original startup or recording.

Self-approved #39 standalone EditSelect keyboard input after verifying project checkpoint e8084032baa919718ad2813a52b9ecc064a09802 with standalone bundle acda93bca2ba50c155e0e07660b206f9a4782913. The client-side attempt in alloy-pregame39ay passed unmodified window keycodes and modifier masks from cx_note_input.gd into the existing editor. Both Settings and player-name Login windows opened, but the first Ctrl+A replacement in probe_profile_name failed with an editor input error. EditSelect.OnKey compares SDL lowercase A (97), special keys and SDL modifier bits. The window sends A (65) and its own modifiers. Neither FocusStandalone nor UiInputService accepts the window key set, and Chat and settings key inputs apply only to their own controls. Retaining the SDL rewrite or taking over word and selection operations in the client would defeat the handoff. After a verified push with matching bundle, let only standalone EditSelect read the actual key values and modifier masks supplied with its focused document, and release those inputs with that focus. Preserve the original executable defaults, selection, movement, deletion, clipboard and paste semantics and the pinned source. Use the same window values for the ordinary editing operations that CX leaves to the client.

Self-approved #39 loading panel identity input after verifying project checkpoint 28417f6b4206559d05dc13a85d17e5d8c0aea36e with standalone bundle c4e24c3f919abcfea92ba7b11af36e8fd7fa0a1c. In gear39load-a NWNAnalog supplied the actual installed status bar shell to LoadScreen.EngineStatus. All seven views drew and accepted hits, but Bar() returned zero and PanelUp stayed false. Rust live_bar() reads only the original game's AppManager. Passing a valid status alone skips LoadBarState and leaves UiHost and the compile notice unaware of the active screen. The original LoadBarService hook requires StatusBarSetStatus and game memory. After the verified checkpoint, allow only the real CX status object identity to be attached to and detached from that same lookup on the standalone branch through RustHost, with exact ownership and no original executable hook or trampoline. End the load while still bound and clear before destroying that object. Keep the original game lookup, existing engine and bake progress rules, hold conditions, UI gates, draw code and pinned source unchanged.

#50 target mode. Existing MouseLookService.StartStandalone and the real window_aim_start were exercised with camera, viewport, object and hover data in gear39tab49-a. Aim was live while target_fire_ready was false. The remaining original activation, takes_an_object, target_fire and aim_assist_resolve paths depend on the original game's CActionTarget, action handler, GUI hit and pick hooks. The client has the real activation and action owner but no way to bind them. For the already approved #50 targeting input only, after a verified project push, supply current target-mode ownership, actual allowed types, hover, existing CX pick and action callback at the standalone MouseLook boundary. Readiness must require those current connections and end on release. Keep original activation order, TabTarget first refusal, aiming and walk rules, server validation, original startup and shaders. Do not represent standalone actions as original executable addresses. No feedback classifier or TabTarget changes covered by this checkpoint.

#50 feedback protocol input. After verifying fca05a57 with bundle 11bf36f3 the approved targeting change ran in gear39act50-c with standalone e000ee4b. Its action camera was live but feedback stayed unavailable. Before touching the classifier, the local fb50-ceeb5e3b probe submitted the unmodified results of NWNAnalog's actual cancel, talk, item, use, spell, selected, drive orientation and split writers to the compiled CX core. The first six gave offset -1. Item 6/9 also matched MINOR_CANCEL_ACTION. Drive orientation 6/28 incorrectly gave offset 7 and stack split 6/23 gave 0. There is no existing caller parameter for the six IDs. The wire format and server cannot change to suit the original game's numbering. After a separately verified push with matching bundle, use only the approved six standalone minor ID inputs in the existing CX feedback classifier, early cancel check and corresponding diagnostic names. Keep the stock defaults, offsets, lengths, flag checks and original-game path. No packet edits, opcode remapping or second classifier. Enabling standalone feedback, supplying queue data and delivering player requests are separate from this exception.

#50 standalone action feedback. After the six protocol ID inputs, the existing CX crosshair was exercised with a real player, camera and action on isolated DensePerf. MouseLookReport showed feedbackOn true and feedbackReady false even when action mode and the crosshair were active. The existing ActionFeedbackSample returns immediately in this case. Only the original SendPlayerToServerMessage hook can set that readiness and call private latch_feedback. It needs a game symbol and original memory, as do the queue and creature reads in sample_feedback. The existing sender diagnostic carries only lengths, never the action fields. After a separately verified pre-change push and matching bundle, apply the approved standalone feedback connection only. Allow the window service to bind and release its live sample reader, take the intact player or group input bytes with the six already-supplied protocol IDs at the original latch, and read the actual current panel, current action, queued count, AI state and target. Keep the original game path, header and target checks, counters, cancellation, pulse, animation and drawing in CX. No logged packet bodies, no changes to the server, no diagnostic or synthetic packets in the game path.

#49 standalone target selection service. With the #50 target and feedback connections active, the released MouseLook surface was tested on real DensePerf. On entry, travel and rejoin gear39act50-i reported targetFireReady and aimReady true but tabReady false. Sending the native object types, hover and admitted action to window_activate can reach mouse firing only. activate_target_mode offers TabTarget first refusal only on the original CActionTarget path. TabTargetService.Initialize requires the original HookService, and tab_target.rs init, on_activate and resolve_pending need original object addresses, SDL keyboard state and the current executable action pointer. The public lock is read-only. Using the old client selector to feed that field or calling tab_decide separately would repeat CX decisions. For the already approved #49 service connection only, after a verified checkpoint with matching bundle, expose the real admitted window and area lifetime, player, object identity, visibility, camera, GUI hits, keys, pointer and activation callbacks to the same CX service on the standalone branch. Use the actual admitted target serial and object types for open, release and cancellation. Keep CX's own activation order, lock, candidate, cycling, highlight, camera, expiry, click and cast logic. No simulated pointers, separate selector, original-game changes or changes to TabTargetFrame under this checkpoint.

#49 standalone target frame. In gear39tab49-d NWNAnalog directly registered the unchanged TabTargetFrame.Init on the isolated rejoin. With Frame enabled, the live UiHost window was still 0 by 0 through three real CX selections and 18 highlight updates. CameraService.App was null. Draw needs a CNWCObject for the name, portrait, reaction and damage, SDL for the pointer and the original texture manager for DrawPortrait. There is no release for the private registered window and its assets. The temporary registration probe was removed. After a separately verified project push and matching bundle use only the approved target frame inputs and lifetime. On the standalone branch let this same registered window use the lock's disclosed object and identity, current pointer and catalog portrait, retire the drag, window and assets with their owner, and observe its actual geometry and submitted vertices. Keep CX's original layout, eligibility, picking, countdown, drag, release, close, painting, executable startup and pinned checkout. No host target frame or fake game pointers.

Self-approved #56 standalone NUI input exception after verifying project checkpoint 3f766939cc5ae251594f60548092737d9aa335ff with matching standalone bundle 860c2848b3b916d2f4b807369a41ad025910cd5c. NWNAnalog built a real Nuklear context from the pinned upstream header, baked the packaged font, acquired its actual Vulkan texture through VkTextures.Device and supplied the GodotNui6 grandchild JUI to native widgets. Two isolated lifetimes in input-0caeabdd9 each queued 320 bytes with a 131072-byte resident atlas. GuiPass.Capturing was true, RspShim.Armed false, GuiCapture.LayerN zero and NuiFlush.Stats reported unarmed. Both SymbolMap.Require for nk_sdl_render and EngineLayout.Require for NkContext and NkWindow refused the standalone process. The original installation requires nwmain's SDL hook and GL cache callbacks. There is no entry for a native window context, and OnNk, Convert and Record are private. Upstream versions 4.09.1, 4.10.7, 4.12.0, 4.12.8 and 4.13.4 have compatible draw buffer sizes but different context layouts. The 4.13.4 command count is at 0x3350, while the game table says 0x5160, past this entire 0x4938-byte context. NK_WINDOW_HIDDEN is 0x2000 instead of 0x4000. Passing the original offsets or reporting the game build would be invalid.

The minimum approved recorder change lets standalone CX bind and release the real context, command buffer, null texture, native field offsets and hidden flag, nk_convert and nk_clear, and current window dimensions and clock. Let CX call the same NuiWindows policy, conversion, recording, loading gate and clear at its own frame boundary before SeamDraw consumes the layers. Retire snapshots, commands and connections before their source. Surface failures directly. Preserve original game startup and GL behavior, conversion policy, layer order and shaders. No fake engine symbols, Godot control projection or host draw calls. This scope would not cover additional widget, solver or model input exceptions.

Self-approved #56 standalone NUI widget and hit inputs after verifying project checkpoint 515ecd2299a283cb02f0e4005f3ccafb049d92c2 with matching standalone bundle 67dc2c4ab3855c003c7106eeeb71acafe1e10e3d. In isolated trial-a0c61188 the actual child JSON from GodotNui6.mod drew six frames for each of two contexts. Ordinary Nuklear input over the third button delivered exactly one activation per press, hold and release sequence. CX recorded three draws per frame but NuiService.Activity reported zero widgets, Counting false, NuiHitTest.Armed false and no hit on both attempts. The existing NuiWidgetInit and NuiHitInit require original executable hooks, Widget::Render, a StatefulWidget vtable, JsonWindow and ID tree pointers, the list index global, NkLayoutWidgetSpace and nk_sdl_render. The Rust views resolve offsets only for original executable identities. This Nuklear build uses 0x6000 for hidden or closed, while the game uses 0x4400. NuiHitPublish alone cannot observe widgets. Calling Begin and Record from NWNAnalog would transfer culling, hit selection and element ownership to the host.

Supply standalone CX's existing widget and hit path with the actual Nuklear context, native panel and window offsets and flags, widget space function, current window and element identity, server element ID, row, stateful and layout facts, image key and original widget body callback. Let that path observe the same queue before conversion and release its own context, pending hits and watcher on detach. Keep culling, depth, clip, occlusion, hit publication and eligibility in CX. No synthetic game pointers, changes to the original executable path, solver changes, JSON policy changes, model changes or shader changes.

Self-approved #56 standalone widget failure cleanup after verifying project checkpoint 0a803c694c97bba05e1073bb09b4d6524a28fff1 with matching standalone bundle 9c7a7cf9bea8714af5ffe708b2a4b8000f83949d. In input-5ac2daf77 the client handled a deliberate exception from the widget under the native pointer, drew the next visible label and completed the normal CX submission. Both contexts then published the failed element 1 as a hit. The identical failure with the pointer elsewhere published nothing. The UI callback already reports failure and rethrows on the managed side, but the Rust render path commits a candidate before the client can observe the error. Calling publish again would discard all hits and could not restore a previous candidate. Only CX owns this pending state. Limit the change to unwinding that unsuccessful standalone widget capture, retaining prior valid candidates and the ordinary depth rules. Preserve successful callbacks, the original game, the renderer and shaders.

Self-approved #56 standalone CxWindows lifecycle and inputs after verifying project checkpoint 28bc617c8ecdce42fa0c9acd0e2919730202edfa with matching standalone bundle 9b16742f796df9cb71d8f338f5d3a4c6a2d88099. input-c6d5786f4 passed the installed grandchild JUI with test-only opacity, background bind and invalid card style, plus a headless policy bind, to CX's own CxTranslate. Both contexts got two settings, one refusal and a headless plan. NuiCxArmed, the policy capability and the actual opacity hold all remained false. CxTranslate reads the plan but cannot own it. CxWindows.Init delegates to Rust nui_cx_windows::init which requires JsonWindow constructor/update hooks, the original C++ ID and binding data, a deque, dynamic binding destructor and NuiEventPush. Sending the results to ServerPolicy from NWNAnalog would bypass ownership, updates, refusal routing and expiry.

Limit the standalone change to the real session, original window ID and serial lifetime, authored JSON, ordered bind updates, registration of bind names and refusal event output on that same service. Use the existing CX ownership, headless gate, policy checks, application, release, refusal and queue decisions with the actual standalone window and connection. Keep original game pointers and callbacks confined to the original path. No synthetic game objects, change to client permissions, changes to shaders, solver, model or visual work. The diagnostic does not establish live server behavior.

Self-approved #56 standalone NUI item image inputs after verifying project checkpoint 0a9eef870f10b035caa28e3cbb475c496459b97c with matching standalone bundle 70f07cbd21149d60b5e1dd90b3c46cf58e2e2ac5. In module-91188f, NWNAnalog published the installed ihelm_001 PLT, its ten palette rows and two by two cells to RadialIcons. ImageNames identified the server item with a cache suffix and IconFrames read a 64 by 64 sheet and crop. The AppManager and GetGameObject pair, NkLoadImg and ExoResManGet were all unavailable and CX reported no itemicon capability. NuiItemIcons.Prepare still requires CNWCItem.GuiIcon. Its sources require the game raster and palette pointers and it can only deliver its result by intercepting the game's synchronous resource read. Supplying more layers to the quickbar cannot reach this service.

After a verified pre-change push, limit the standalone exception to this service's lifetime, capability, actual disclosed item and icon source, access to the attached CX catalog and master palette, and delivery and retirement of the plain resource name or generated TGA with its real owner. Keep ImageNames, crop, layer order, composition, transparency for unknown items, hashing, original executable behavior and shaders in CX. No invented game pointers or host composition. No @look, model, solver or other service changes.

Self-approved #56 standalone NUI appearance images after verifying project checkpoint 7b0f95aa6035764e9db5c67c1de7b9028afed96f with matching standalone bundle 9053275ee715f0a33edd45556b7bb8a08ec70cb4. In module-f46bfe NWNAnalog passed CX's shipped nuiheld.nss @look sample to its original parser, read the 133484-byte baseitems.2da through the attached CX catalog and tried the standalone image service. Parsing succeeded and rejected a trailing half byte. The original table lookup still returned no cell for base item 57, the Rules, GetBaseItem, NwcCreateItem and IdentityVisualTransform requirements failed, and neither an image nor lookicon capability was available. MintLook dereferences the missing rules pointer and requires a real CNWCMessage-created item. A look has no disclosed object ID. Publishing this as an inventory item would invent an identity.

After a verified pre-change push, limit the exception to standalone @look image input, capability and retirement in NuiItemIcons. Feed the original parser, row checks and default icon lookup with actual base item, item visual effect and cloak table facts. Allow the same client item artwork producer used for real inventory to provide the icon layers, cell sizes and palette rows for the parsed appearance. Use the existing FromIcon and NUI image lifetime with no fabricated object or original executable address. Preserve original parsing, guards, composition, game behavior, shaders and the pinned checkout. No model or held-image changes.

Self-approved #56 standalone named NUI model views after verifying project checkpoint d1ddf5b175f20aea67e8530240f18407235f6a0d with matching standalone bundle 47688c4cfb490bfcb646fd64405115ab0e8eb7a8. In module-346922 the installed plc_x0_jar model was live in the CX scene database. CxWindows accepted the literal @model:jar, model:plc_x0_jar target and 64x64 size. NuiModelDoll.Init rejected the missing original object and CGuiViewport functions, NuiModelView.Show returned texture 0 and dimensions 0x0 and there was no modelview capability. Loaded requires a genuine game-owned shared image. Calling Claim and setting a target in the host would bypass CX's policy, fitting, orbit and lifetime decisions.

After a verified pre-change push limit standalone access to the existing NuiModelView registration, actual window image lifetime, named catalog model, native scene and camera, view submission, retirement and associated bounds and pose access. Use normal CX scene and object identities and the window's native image ownership instead of game pointers. Keep CX's frame callback, target parsing, slot limits, fit, orbit, animation, shading, texture creation and GUI redirect. Refuse unsupported targets and leave the full modelview capability unadvertised. This scope excludes creature and item constructors, game startup, held images, pointer hooks, other services, the pinned checkout and shaders.

Self-approved #56 standalone named model factory input after verifying project checkpoint 017ee623a38a0497af95ba363c06a64dd240a768 with matching standalone bundle b62a75634d2e7be58bbab562c13295aa494bc3b6. In gui39nui-model-a3, ServerNuiViewport reached CX's registered NewCAurObject directly. The model rendered, but the host retained the resource name preparation that belongs to NuiModelTarget.NewModel. The original entry calls ModelFeed.Present with the original game's ResLocate and then an unconditional EngineFn.NewAurObject. Module-7ad4b0 demonstrated that this pointer is null even though both paths name the same symbol. The generated accessor calls Native.Sym and accepts no factory. Changing private symbol memory would affect other services and the original game.

After a verified pre-change push, let only NuiModelTarget.NewModel take CX's registered standalone NewCAurObject and use its existing ObjectFns.ResourcePresent catalog input. Return the actual model shell to the existing viewport owner. Keep original name preparation, checks, return behavior, game startup and other targets. Remove NWNAnalog's duplicate name preparation and second resref validation. No changes to shaders, viewport behavior, original checkout or object factory.

Self-approved #56 standalone image validity correction after verifying project checkpoint 7dbda885995b4d663567f8f23f2265f5bd61c5f2 with matching standalone bundle 82828fa77c05b1f851801e348831aed1722931e5. With the original server checkbox response bound to nui.root.background, gui39nui-model-b1 completed all 12 sends and reached a clean menu return but the first updated window lost its rendered model. The receipt showed watched=true and modelOnPolicyChange=false. The 64x64 jar was unchanged and appeared 20 times around the gap. StandaloneImage.Resolve checks the global policy epoch. CxWindows consumes the real update before building the native command list, and the original CX model service processes that epoch at PrePresent. Deferring policy changes in NWNAnalog, manually stepping CX or caching a texture in the client would send stale data or duplicate ownership.

After a verified pre-change push, limit this correction to the standalone image's invalidation on a changed target. Compare the target that produced its last drawing with the current target through CX's original policy access. Keep the guards on released images, unrendered models and retired contexts. Preserve the normal frame order, original executable path, all target decisions, shaders and pinned checkout.

Self-approved #56 standalone NUI model stand-in access after verifying project checkpoint 0ed7945f4502427384ceec57ada284af3d019b5c with matching standalone bundle fc37665a6a0ae7ebd1c343763711d485b175a652. In module-2ade19 the actual server policy supplied the installed po_crimprpht_h and 0,0,256,400 crop. CX decoded a 256x512 type 10 portrait and validated the region. The original raster symbols and NuiModelView.Prepare were unavailable and the native window still returned texture zero at the default 256x256 after three submissions. The original ModelImage requires game raster and synthetic resource pointers. Standalone Read and Teardown exclude stand-ins and Resolve requires a drawn model. The existing standalone icon catalog cannot by itself deliver a server-specified image to this view.

After a verified pre-change push, limit the change to standalone model stand-in admission from CX's attached catalog, slot ownership, successful upload reporting and withdrawal at policy change, replacement, draw or retirement. Reuse CX's existing ModelImage, crop, sizing, texture jobs and Vulkan upload. Keep the original executable image and resource path, algorithms, model selection, shaders and pinned checkout intact. No invented art for unspecified images, other target types or changes to the advertised capability.

Self-approved #56 standalone model image tracking after verifying project checkpoint 3337e516d0d26108360458a719a55006a8cdd7db with matching standalone bundle e8f143850653794777e1ead52ea12a280b821758. In gui39nui-model-d1 on unchanged CX e8f14385, the server requested drag 1 and zoom 1,5. The real Nuklear pointer and widget hit identified model_pic on the rendered jar. NuiImageSpot.PointerOn returned false and the original OnWheel consumed zero of one notch. The Rust standalone flush calls flush_hits only. The original on_flush also calls track_spots, which needs eleven command and buffer fields unavailable in the standalone table. Calling Track in NWNAnalog would use absent offsets and duplicate scheduling. The widget bounds cannot identify the actual image drawn within them.

After a verified pre-change push, allow only CX's standalone Rust widget binding to take the actual eleven additional Nuklear offsets from the same native library and let its own flush run track_spots after flush_hits using the real inactive flags. Preserve command walking, image and pointer tests, original game behavior and pinned sources. NWNAnalog supplies the native layout and input events only. No SDL, drag state, other services or rendering changes.

Self-approved #56 standalone NUI model drag input after verifying project checkpoint aed6b21b6fd63eb77f7f6f1872fd11966c2b3b79 with matching standalone bundle 9f8504856a85c170151874a3a6799a0d6ca0d296. With the original image tracker connected, gui39nui-model-d3 moved the actual pointer over model_pic, whose server settings included drag 1, dragrange -45,45 and zoom 1,5. Wheel zoom moved the CX camera from x 3 to 2.75. The real press, held motion at 16 and 80 pixels and release all left it at (2.75, 0, 0.2873155). Both SDL_GetMouseState and SDL_CaptureMouse were absent. OnPress exits without the former and Turn requires it. Our window already captures the pointer on button down and releases on button up. Supplying a synthetic SDL function, taking a second OS capture or calculating angles in NWNAnalog would duplicate ownership.

After a verified pre-change push, let only NuiModelView's standalone drag read the actual window context's horizontal pointer and left button state for the admitted press. Keep capture with that same native window and revoke the input at release, cancellation, replacement or teardown. Preserve CX's existing spot selection, drag, limits, wheel, orbit and original executable behavior. No other services, renderer or shader changes on the separate branch.

Self-approved #56 standalone NUI item appearance model input after verifying project checkpoint fd46b2affe5f642f88f4a67473c279c12c443ec3 with matching standalone bundle eca79e5763dbe8eb21d7e8dc5601204ec64f1b7b. In module-fee5ec the installed catalog provided all three sword meshes from the original showcase/creatures.policy. CxWindows accepted item:@look and CX parsed the complete sword appearance. The game ItemLoadModel symbol was absent. NewItemModel returned zero and the same 48x96 native view supplied no image after three submissions. WearItem and MintLookForModel require original game rules and a CNWCItem. Reusing the working icon or labelling the root as a named model would lose its other pieces, model validation and upright item framing.

After a verified pre-change push, let standalone NuiModelTarget.NewItemModel, WearItem, the original appearance parser and checks use actual base item ModelType, ItemClass, active rows and the CX catalog. Supply the real dropped item model owner instead of CNWCItem through the existing viewport and use the installed part definitions for CX's bounds union and framing. Limit this to server-declared @look item targets, including refusal and retirement. Preserve all existing model name, validation, fit and turn decisions, original game behavior, pinned source and shaders. No hex item lookup, creature, wear or capability changes.

Self-approved #56 standalone NUI disclosed item model access after verifying project checkpoint dd16a0b604318526b100d1ea8ea66fa142b75b15 with matching standalone bundle 5acd3f9dd3c6b0742e75782bba5a0c945687540d. In gui39nui-model-f1, NWNAnalog supplied the actual equipped item's inventory admission, base item 16, all 19 model words and six colors. The server used ObjectToString on the same item for real_icon and equipped_model. CX resolved the 64x128 icon 18 times but the 72x88 target had zero images in 20 visits (live-3660). WearItem only passes known hex IDs to the original game. Known requires RadialIcons.Item, AppManager and GetGameObject. MintCopy then requires CNWCItem and the original item model loader. Publishing more icon data cannot satisfy those dereferences. Encoding an @look in NWNAnalog would duplicate the item copy and lose identity on withdrawal.

After a verified pre-change push, allow only CX's existing hex item model lookup and MintCopy to use the current disclosed item identity, base row, gender, model words and colors from the admitted inventory. Reuse the existing standalone item viewport and resource checks. Require the owner to remain current before using a held image, and let CX retire and reacquire the copy when that exact admission or appearance changes. Preserve server authority, original game lookup, model naming, camera, pinned source and shaders. No hex-to-appearance strings, invented game objects, creature changes or capability announcement.

Self-approved #56 standalone NUI appearance row access after verifying project checkpoint f769a3b29efcee66af30b53b024b3277db602927 with matching standalone bundle 84ee0da6c2ee3c80cb63137386abc2c8a31d7462. In gui39nui-model-h1 the server supplied CX's showcase target app:179 with ctaunt and size 280x300. The newly attached live table had 2012 rows and returned c_hellhound. The installed model is 68204 bytes and its c_wolf supermodel holds the clip. With CX 84ee0da6, 40 widget visits produced zero images, mesh or runs. NuiModelView.Read rejects appearance rows in standalone. Passing that guard alone would lead to original CCAppearanceInfo offsets, a missing AppManager dereference and the original game creature allocator, object array and AI master. Rewriting app:179 into model:c_hellhound in NWNAnalog would discard the target kind, row guards and creature framing.

After a verified pre-change push, allow the separate standalone CX branch to admit a real app: row, read the actual appearance count and raw cells in NuiModelTarget and use the native appearance owner for the blank creature's installed model and bounds. Keep the existing row guard, view and model ownership, creature framing, named animation dispatch, scene submission and retirement. Use the real creature data producer where needed. Refuse unsupported appearances and idle inputs explicitly until available. No fake creature pointer, ID or game object, target rewrite, player or live actor lookup, gear, effects, new animation decisions, shader edits or capability announcement. Preserve the original game path and pinned checkout.

Self-approved #56 standalone NUI appearance idle input after verifying project checkpoint b6b61412c6adfe69757860148dd81880c4179a3a with matching standalone bundle 2dc39acc2ad98f0751da7479845baa4baf944c6d. In gui39nui-model-i1 on CX 2dc39acc, the real server switched app:179 from ctaunt to anim 1. NWNAnalog supplied cpause1 from the existing unequipped appearance lookup. CX retired the named pose, rejected the idle build and returned no clip and texture 0 (live-12376). The ordinary BuildFromInfo requires the original creature allocator, AppManager, object array and AI master. The standalone lookup cannot reach the model on its own. Replacing the server value with the name would lose CX's idle mode, rebuild and pose rules.

After a verified pre-change push, allow standalone NuiModelView to read just the blank appearance's own idle clip from the existing session appearance input at first build of an idle doll. Play it through NuiModelPose on the real slot, reject absent input and retire a failed build. Preserve the original pose mode, ordinary named and still paths, scene tick, game startup, shaders and pinned checkout. No actor, gear, policy, AI or capability changes.

Self-approved #56 standalone NUI modular blank body input after verifying project checkpoint 604df564083c2835be5aa7762a3c78b605139441 with matching standalone bundle 218d8484140429a2e4b6e1e5000f515150cb6c47. In gui39nui-model-j1 with CX 218d8484 the local server changed a missing target to app:6. The existing native actor rules and primary catalog returned MODELTYPE P, pmh0 and pause1. The same live lookup produced cpause1 for app:179. CX rejected the modular target with zero image uses and no clip (live-54676). The standalone Blank explicitly rejects P. Original Blank clears the appearance record except for row and invalid helm. BuildFromInfo still needs game-only creature registration. Sending the name as a model target would bypass the existing appearance guard, idle and BodyBox framing.

After a verified pre-change push, let the same standalone Blank read the primary root model for a modular row from the current session's existing actor appearance producer. Supply the raw row cells to CX's existing BodyBox before mesh bounds. Preserve the blank record semantics with no invented head, equipment, colour, other body parts or world identity. Keep the original row and name checks, target, pose and lifetime, original game behavior, shaders and pinned checkout. This does not cover live creature targets, wear, effects or a capability announcement.

Self-approved #56 standalone NUI disclosed creature targets after verifying project checkpoint 3fce352b6a462eaeda851a7de2f637cec458630a with matching standalone bundle 50e1b3476ac317cedb3f4f533897747012b39653. In gui39nui-model-k1 on CX 50e1b347 the server switched the invalid item to player in an existing image. The real admitted creature had row 1, 12 pieces and the equipped idle pause1. CX parsed Player but the image produced no body, clip, texture or uses in over 100 widget visits (live-22784). NuiModelView.Read explicitly refuses both live target kinds in standalone. Resolve requires the original AppManager and game object array. The original InfoOf and Dress paths require CNWCCreature, a CCAppearanceInfo pointer and NwcCreatureSetAppearance. Neither an app row nor a named resource carries the actual outfit and actor lifetime. The original world actor cannot be moved into a second scene.

After a verified pre-change push, let standalone NuiModelView receive the real player or disclosed object admission and use that exact owner's existing appearance, native viewport, equipped idle input, table row and separate head. Preserve CX target parsing, server ID rules, original named and still poses, bounds, framing, controls and drawing. Invalidate stale images and rebuild on admission change, release with the slot. Do not fabricate a creature pointer or identifier, publish modelview capability, add wear overrides, copy effects, alter shaders or change original executable behavior or the pinned checkout.

Self-approved #56 standalone NUI hand preview inputs after verifying project checkpoint 70ec4a4cca747336cc91f9951c2382b74ebc66b2 with matching standalone bundle 49e853688eda61d4777854e644028e77e9f0b278. In gui39nui-model-l1 with CX 49e85368, NWNAnalog sent the original ladder/model-wear.policy shield to the player's model through the live server binding. CX held the entire @look value and drew the twelve player parts 96 times, with zero attachments on lforearm (live-58564). NuiModelView.Read clears all standalone wear. Plan calls WearItem without a context and reads CNWCItem and EquipMask through the original game. The existing standalone item overload opens an independent ground item viewport and returns no CNWCItem. Sync and Put use the original game object array and NwcCreatureEquip. Equipping the character on the server would alter gameplay. Adding the shield in the host would bypass CX's slot selection, validity and lifetime.

After a verified pre-change push, limit the exception to hand overrides on standalone player and disclosed creature previews. Supply the current window, base item slot mask and existing validated item inputs to NuiModelGear and its existing plan and hand sync, including real item identity and withdrawal. Allow the creature viewport to receive the selected hand models and the game's native equipment attachment inputs for those copies only. Withdraw stale images and clear hand state on change, failure or release. Preserve CX item parsing, model checks, hand selection, refusal and retry rules, game startup, server authority, shaders and pinned checkout. No invented items, body overrides, effects or modelview announcement.

Self-approved #56 standalone helmet preview input after verifying project checkpoint 97a390b4ea32676bf03db3be094b6bb1208c549f with matching standalone bundle 401c183c3c54f51bc99cbc140143ec0335616b2e. On unchanged CX 401c183c, isolated gui39nui-model-n1 sent the same installed helmet to the working item target and the player wear binding. The active server trial received the exact model.missing_sword.wear refusal “no standalone hand model” after the valid shield and sword. The head remained pme0_head001 (live-36624). Plan discards every standalone non-hand before HeadSlot. SetHelm, Swap and the original helmet ID require a registered CNWCItem, live game object array and NwcCreatureSetAppearance. The standalone viewport currently receives only two hands. Supplying more palette data cannot reach this branch. A host-side helmet selector would duplicate CX selection.

After a verified pre-change push, let only the separate standalone branch pass its already validated head-slot wear model through NuiModelGear.Plan to the real creature viewport, including invalidation for the actual disclosed item, replacement, refusal, withdrawal and release. Supply the native wearer’s existing helmet attachment, scale and palette inputs to that viewport. Keep slot priority, item validation, retry rules, original game registration, other body slots, effects, shaders, the pinned checkout and capability announcement unchanged. No synthetic item or helmet ID, gameplay equipment changes or host parsing of wear.

Self-approved #56 standalone NUI armor preview input after verifying project checkpoint 87f19767c07657dbe99f89806b0483fdd2808d65 with matching standalone bundle f07149f234de7c9c3adfc992c8d2be091f952467. In gui39nui-model-p1 on unchanged standalone CX f07149f2, the server bound the player's actual worn chest item to the NPC's preview. The server and client witnessed type 16, the real owner and slot and all 19 model words. The ordinary item view already displayed that very item. CX sent model.absent.wear for the same hex ID with “no standalone hand model”. No dressing reached the 20-piece actor (live-13368). Standalone Plan rejects chest slots and zero independent models before the original armor reads from CNWCItem. Stock Dress and the original game constructor require a registered game creature and an appearance pointer. The existing standalone ICreature.Open accepts two hands and a helmet only. An item viewport or fabricated helmet would bypass armor, per-part colors and wearer-specific selection.

After a verified pre-change push, let only CX's standalone chest slot in NuiModelGear use the already validated item or look to fill the original armor fields, check the actual item's identity on replacement and withdrawal, and supply the selected armor to the registered creature viewport for its lifetime. Retain the original slot, body key, part color, retry and release rules. Use NWNAnalog's existing creature appearance producer with these inputs on the actual actor. Keep the live outfit, server authority, original game behavior, other wear slots, effects, shaders, pinned checkout and advertised capabilities unchanged. No fake game objects, private host writes or host-side wear selection.

Self-approved #56 standalone NUI cloak preview input after verifying project checkpoint 9a6b9f325e6ba940a06f2a6f07d630844210aa18 with matching standalone bundle 91086e0c6d64bf3320c100d4b4e9e55fc29f34ff. In isolated gui39nui-model-q1 on unchanged CX 91086e0c, the private server supplied a real loose x2_it_mcloak001 through the existing disclosed item route after restoring the chest. The NPC preview received the exact raw hex ID 19, base item 80 and no equipment owner. CX reported “no standalone hand model” and the original 20 pieces remained. NuiItemIcons checks cloakmodel rows and deliberately emits no independent mesh names for cloaks. NuiModelGear.Plan rejects this before its cloak branch, which reads an original CNWCItem. The current standalone viewport receives Dressing only when Armor is set. An invented chest, renamed model or gameplay equip would bypass CX’s choice and lifetime.

After a verified pre-change push, let only the existing standalone cloak slot accept its validated item or look in Plan, fill Dressing.CloakModel and CloakColors, guard its actual item identity and release, and send the dressing to the existing creature viewport even for a cloak alone. Use the wearer’s ordinary native inputs and installed cloak table. Preserve slot priority, body key, retry and refusal behavior, live equipment, original executable path, pinned source, shaders, effects and capability announcements. No synthetic item or alternate renderer.

Self-approved #56 standalone NUI listed preview effect inputs after verifying project checkpoint 526eb6997e4d78a7bd03744e00cbfd2faf352f0d with matching standalone bundle 6bda85ded865827d957426d9f9b473fabadb0c54. Isolated gui39nui-model-r1 on CX 6bda85de sent the original ladder/model-vfx.policy list 147,408 to the existing player image. Between uses 267 and 272 the live CX policy changed from empty to the exact list. View 4 remained rendered with its 16 pieces, no additional shield mesh, original creature absent and effect row count -1. NuiModelVfx.Wear exits on a null game creature. EngineFn.ObjAddVisualEffect, ObjKillAllVisualEffects, the original transform and sound hooks and original visualeffects table cannot operate on a native CX scene. Calling them with a model shell or independently selecting server effects in the host would violate ownership.

After a verified pre-change push, allow only standalone NuiModelView and NuiModelVfx to receive the active visualeffects row count and the preview owner’s real add and clear operations for the listed effects on creature previews. Use the original Wear loop, guard, refusal, mute, build, policy update and retirement rules. NWNAnalog supplies the game-side visual effect inputs through the existing native producer and the actual CX viewport. Preserve the original executable, transform and sound paths, pinned checkout, shaders, equipment, server authority and capability announcement. No synthetic game creature, alternate rendering, mirrored target list or other service changes.

Self-approved #56 standalone NUI mirrored preview effect inputs after verifying project checkpoint 3067453506be74b5bc9aec6ae42e8f64b667581b with matching standalone bundle 3cb3111ac81e3ce8d65e11686bcf179f41798b85. In private gui39nui-model-s2 on unchanged CX 3cb3111a, the player policy held the original ladder value all. Current physical effects 175 and 243 were already present. After server A147 that same player had three shown, lasting, sourceless records on handconjure with a single scope-zero transform each. After 91 more uses the same native preview still had no effect rows or attachments. NuiModelVfx.Follow returns immediately on the two absent original game creature pointers. The working listed effect callback cannot supply an ordered live source. ObjectVisualTransformData.Fingerprint requires a game map node, even for a single scope. A host-generated list string, synthetic MSVC tree or stand-in creature would discard ownership or invent engine state.

After a verified pre-change push, give only the standalone preview's existing creature admission a synchronous ordered effect read for CX's own Read and Follow. Supply the real source owner, row, shown, lasting, source ID, node name, transform count, scope and native declared lerps. Share the same CX fingerprint body with these native inputs. Carry the current source through the existing Wear and viewport add for the lifetime of that call. Keep the original game pointer path, maximum walk, filtering, part mapping, duplicate rule, append and replacement decisions, clearing, mute and retirement in CX. No invented handles, host mirroring policy, visual transform evaluator changes, original startup changes, shaders or modelview capability announcement.

Self-approved #56 standalone preview transform inputs after verifying project checkpoint 7741a8610a03feec4d06e8355fa6d13692babc46 with matching standalone bundle ede0f5f4c9447b45e376a9f13d90efae0e0cec46. In gui39nui-model-t1 and t2 on unchanged standalone ede0f5f4, NWNAnalog bound the public ObjectBridge visual adjust and scale inputs to CX VisualXform and passed real declared bytes to the registered Gob slot 28. The isolated server scaled the shield to 2.2 and raised it by 1.5 as in the CX showcase. It added 90 degrees of yaw in t2. The actual shell contained 2.2, 1.5 and 90 while the adjust call returned 1, 0 and identity (live-43108). The tightened receipt rejects t2. Store, Sample and Adjust depend on original game LerpFloatRefresh and LerpFloatLerped. Rotation calls the original YawPitchRoll address. No input accepts the equivalent existing game curves. Replacing ObjectVisualAdjust with client calculations, installing original game exports or computing a Godot pose would bypass CX.

After a verified pre-change push, allow only standalone NUI effect shells to bind and release a game-owned refreshed lerp reader in VisualXform, sampled by the existing Store, Sample and Adjust path. Use the original CX BehaviorMath.YawPitchRoll for the same shells when their angles are nonzero, including the object getter. Share the original object visual callback registration with standalone startup. Keep the original game lookups and behavior, CX composition, clock and interpolation ownership, shaders, pin, world state and capability announcement unchanged. Do not supply a matrix or an adjusted pose.

Self-approved #56 standalone NUI held-image session and resource inputs after verifying project checkpoint 29b2f8b02ba6926ca81ee628747d0d4fa0aefa44 with matching standalone bundle 50299c58ef656c98b58bbd4e8cc6d0560ee6974f. In isolated gui39nui-held-x1 on CX 50299c58 the host ran the original HeldImageService.Initialize in the native module between closed server windows with the catalog, icons, widget hits and UiHost attached. The captured repeat reported host=True icons=True hits=True pointer=False enabled=True image=False pick=False. RadialIcons.Init refused the missing original AurTextureFind. HeldImageService did not register its window. It reads the SDL mouse function directly. Its item and look branches require CNWCItem.GuiIcon or MintLook and its model branch needs a game-only owned view from Show. The existing standalone icon, appearance and viewport owners cannot be passed to this service. A client window or writing private ready or pick state would bypass the service.

After a verified pre-change push, allow the separate standalone branch to bind and release this same HeldImageService window with the real NUI context and current physical pointer. Give it access to the existing standalone resource holds, disclosed item and appearance images, icon frame and cell facts and CX model views in place of original-game objects. Retire those holds with the visible area and session. Allow read-only observation of the actual hold, pending state and submitted vertices for verification. Keep the existing Frame, HeldImageModel, picks, confirmation, expiry, cursor, sizing and drawing decisions, the original game path, shaders and pinned source unchanged. Use the existing CX press and cursor paths. Do not advertise support before the inputs are verified. No drag service or card changes.

Self-approved #56 standalone held-image and pickup announcements after verifying project checkpoint 8ec769d54a38ac4bfe5060b13ec6e813417efde7 with matching standalone bundle e7f17a6888ac2d3c0e6250768f2d846c2ba88124. The normal client already starts HeldImageService on the bound Nuklear context before HotkeyHandshakeService.AcceptStandalone. The private server trial saw successful 54/1 sends of CX_ENABLED and cx_cap_itemicon, but neither cx_cap_heldpick nor cx_cap_heldimage. Actual pending, confirmed, expired, withdrawn and suspended images were exercised. Only the original executable startup registers these two capabilities, behind the failed SDL and Aurora icon checks recorded above. Its window-ready gate remains false at login before area artwork exists. Recreating the version and predicate rules in NWNAnalog or setting private readiness would bypass CX.

After a verified pre-change push, share only HeldImageService’s two existing capability registrations and refresh listeners with the standalone service. For standalone advertisement use the attached service and bound live NUI context as installation readiness across area and menu transitions. Keep the CX versions, settings, hit-test gate, login and withdrawal logic. Stop listening at disconnect. Keep draw and press readiness, the original game, pin and shaders unchanged. No other services.

Self-approved #56 preserving the standalone drag registration through NUI reconnect after verifying project checkpoint 772e67a14e8bfe3c41144e0b441e1c64ec6c7725 with matching standalone bundle 2f1c4e10938092ea6bb6ad96da50254a5082f8dc. With two actual consecutive Nuklear contexts and the original ItemDragService.Init on each admission, private drag-z1 printed one cx_cap_drag=1 for the first and two for the second. Init installs a static DragOwns predicate and appends a capability and two refresh listeners. Initializing once avoids duplicate output but HeldImageService.StopStandalone and StartStandalone each discard that predicate. Only Init creates it. The backend has no way to retain it through those resets, and supplying another predicate would duplicate CX’s press decision.

After a verified pre-change push, retain just the existing process-wide DragOwns delegate in the two fresh standalone HeldState allocations at start and stop, as HideStandalone already does. NWNAnalog will call stock ItemDragService.Init once, send actual press, motion, release and cancellation inputs, and release any gesture on input loss. Keep per-connection policy, item state and window teardown separate. No changes to the original executable path, gesture rules, capability versions, menu, drawing or pinned source.

Self-approved #56 server-menu skin and font resource input after verifying project checkpoint 7469bc2639eb591437429477c7af6a645df21f53 with matching standalone bundle 5f31595ad8c37d63db2c9378f1d77e3c99d17527. The first private menu-aa1 test used only the base key, which contains the typeface but not the skin. In menu-aa2 CX KeyBif opened the actual retail skin (4905 bytes), CX parsed fnt_maintext at 17 px, and the base catalog returned that exact font (790424 bytes). The original NuiSkinFontLoad.Read still returned false for the same font, specifically requiring g_pExoResMan, g_pExoBase, CExoResMan::GetKeyEntry or CExoAliasList::ResolveFileName. Ensure returned zero. Registering or baking the font ourselves would bypass the CX loader.

After a verified pre-change push, let the standalone resource catalog expose the existing resref and type storage-kind input along with its byte reader to NuiSkinFontLoad.Read. Use CX's existing SourceOf with that kind. Keep source priority, parsing, declaration, size, baking and original-game resource access unchanged. No new font choice, alternate face or menu lifecycle changes in this exception.

Self-approved #56 standalone server-item menu owner and release after verifying project checkpoint 91e69206320850a224b0684af737ea7256f073d2 with matching standalone bundle 9151e916cda084a17077220db0315dd6977824c9. In the native menu-aa2 test, ItemMenuService.Init created a registered CX popup. After the host called the original UiHost.Unregister, its window list correctly reported attached=False but ItemMenuService still retained the window and announced menu=1. Its private state includes the current cascade, pointer, press, atlas and face owner. Reinitializing would also append another capability and setting handler. The host cannot release these by detaching the window. Simulating a click-away would issue a server event on disconnect.

After a verified pre-change push, attach ItemMenuService to the actual standalone Nuklear connection, with one CX availability entry and balanced listener, make its original window live only while the catalog is visible, close and release its own face, atlas, popup and press without sending an action on teardown, and retire the declaration and resource holds with the session. Use only the current CX menu rows for icon lifetime through the existing standalone holds. Retain the ordinary game startup, CX parsing, positioning, modal and event rules, drawing, pin and shaders. No keyboard changes in this exception.

User-approved #56 standalone server-item menu key inputs after verifying project checkpoint d6fbdbce9790c77dd98f44d65201c43762c46a0a with matching standalone bundle 1f859e972abffed0f585714d148e187631cd5ad3. In the isolated ab2 live visit, CX opened the actual server menu at the pointer, handled Inspect and click-away, and released on a server command. With those popups open the real InventoryService.StandaloneInput supplied Escape 4194305, Return 4194309 and keypad Enter 4194310. The unmodified CascadeMenu.Takes invoked by ItemMenuService.OnKey rejected each one. Its stock SDL codes are 0x1B, 0x0D and 0x40000058. Sending made-up SDL events, dispatching actions ourselves or remapping keys in the host would violate native ownership. The existing overloads already used by RadialService accept the real three inputs.

Separately from the lifecycle change, let only the standalone server item menu use those existing Escape, Return and keypad Enter inputs in the original CascadeMenu.Takes and Key calls. Supply actual window key events and modifiers to the CX modal dispatch in NWNAnalog. Retain stock decisions for the keys, hover, activation and dismissal. Keep other windows, the original game, pin and shaders unchanged.

Self-approved #56 standalone server hover-card service lifetime and data access after verifying project checkpoint 6e33ecf4bd57d831bef3322cb7f95b7dced81c2b with matching standalone bundle 70cdb5aa3f7945dace954527db5bea3a29a6f8c3. Private cards-ad1 used the original CardService.Initialize under the actual UiHost and an armed NUI session. CardSelfCheck passed. CX registered one AboveNui window and advertised card=9. After unregistering it and connecting a new session with no card window, CX still advertised card=9. Its private state retains the presenter, skin and readiness. Repeating Initialize adds listeners and capability entries. CardService has no owner or release input.

The same run reported AurTex.Ready false. DrawResref and DrawCropped return immediately even for the installed icons. DrawModel passes no context to NuiModelView.Show, which accepts standalone viewports only with the bound context. Subject calls RadialIcons.Item, which dereferences the original executable's app manager before any null test. CardLooks.Sync calls the executable's MintLook even before a hover, then Draw dereferences a CNWCItem. The original pointer calls are unsafe to attempt here. Existing CX standalone icon ownership, the catalog, the same appearance provider used by HeldImageService and the live subject records are available, but these calls do not accept them. Substituting pointers or parsing server declarations again in NWNAnalog is excluded.

After a verified pre-change push, connect only this service and its card artwork to the bound NUI context, active catalog, disclosed item names, stacks and existing CX item and appearance image sources. Supply the context to the stock model lookup. Share stock startup, release the card popup, presenter, appearance, art and listeners at the owning lifetime, retain one capability entry and keep declarations scoped to the server. Permit read-only draw observations for the private checks. Preserve CardPresenter, CardRegistry, PanelLayout, matching, hover timing, placement, the original executable path and pinned checkout. No keyboard or unrelated panel changes.

Self-approved #56 standalone appearance-row wardrobe input after verifying project checkpoint e2b3dec77138b7a84ea294cc1cde9590beeaf605 with matching standalone bundle 20d6088409793a685056a93bcf4903f37b8b3feb. In private model-af1 the server used its existing doll_wear binding to send the same valid shield used by the player preview to app:6. The client and server recorded “wear requires a creature” for model.absent.wear. CX built and advanced pmh0 but the slot never rendered a piece. Pinned NuiModelView.BuildDoll and NuiModelDoll.BuildFromInfo dress a blank creature through CX gear. Standalone NuiModelView.Read clears this wear before Plan, Serve skips its Sync and the only opening callback takes a model name and dimensions. Supplying the actor instead would replace the server target and require an invented world identity.

After a verified push, admit appearance rows to the existing standalone gear plan, sync and lifetime checks. Give the standalone appearance interface a row-owned viewport input with the existing model, dimensions and CX-selected hands, helmet and dressing. NWNAnalog will use the row, active catalog and existing body and attachment inputs with no world ID. Keep live creature disclosure, gameplay, mirror ownership, other target kinds, gear rules, capability reporting, shaders, the original game path and pinned checkout unchanged.

Self-approved #56 standalone modelview capability lifetime after verifying project checkpoint 06faee9a53c9f893db71df90c31b89a881930e05 with matching standalone bundle cdd1da280aa8acafb23ddc462785066b3e318582. The pre-change private travel trials drew player, creature, item and model previews in windows, held images and cards and exercised CX's vfx=all follow path, but both live logins omitted cx_cap_modelview. NuiModelView.InstallStandalone explicitly withholds it. The same CreateServerNui bindings exercised before the exception in nui-modelgate-before produced an empty capability list for modelview. Only NuiModelView.Init registers the version and knobs. Its original NuiModelDoll.Init requires the original application, engine allocator and object hooks. Setting _s.Ready would enable the incompatible engine-only Prepare path. Sending a property from NWNAnalog or repeating the gate in our host would take the availability decision away from CX.

After a verified pre-change push, share only the existing CX registration with the standalone device. Let it read actual installed viewport and appearance providers, the matching live Nuklear context and its disclosed-item and look bindings. An area need not be loaded at login. Keep version 9 and the two CX knobs, balance the change subscription, and require no claim on partial owners or after release. No changes to the engine path's readiness, rendering, model behavior, shader, protocol, or pinned checkout.

Self-approved #57 standalone ServerPing endpoint and worker lifetime after verifying project checkpoint 092616a40bb126cd68bf5b028e888463e6c14634 with matching standalone bundle fb10aa831525f9cdfbe6ce035af603e39dbc2721. On unchanged standalone fb10aa83 in private GodotNui6 fb1, stock FpsOverlayService.Initialize registered the actual noninteractive UiHost window and defaulted off. On both accepted loopback connections PlayerIdentity.ServerAddress() was empty. Its original AppManager, internal app and net layer are unavailable. No parameter of ServerPing.Refresh or ReadEndpoint accepts the connected NetworkPeer. The worker loops forever, including between admissions, without a release or a way to revoke an in-flight reply. Host-side ping, setting LastMs or duplicating the display would move CX responsibilities into NWNAnalog.

After a verified pre-change push, allow only ServerPing on the separate standalone branch to use the accepted peer's resolved IPv4 endpoint and own an interruptible worker lifetime. End its work on disable or withdrawal, retire any in-flight socket, clear the previous reply and wait for shutdown before another admission. Preserve CX's parser, protocol, reply check, display, bake cadence, game gate and original executable startup. No timing capture, standalone replacement overlay, or alteration of the pinned source.

Self-approved #58 standalone movie admission, decoded frame input and release after verifying project checkpoint dbf48b631240c0fc5028d906cb24f9d2974feffc with matching standalone bundle 1abb9c30e3c30ed115966c91b6fff0e117c365a9. Tried CX's native symbol preflight with unchanged standalone 1abb9c30 in the isolated installed-content host. SymbolMap.Require returned false separately for MovieShowFrame, GlDirectCreateSubTexture, ScreenWidth and ScreenHeight. Vulkan and the movie knob were active. No Movie.frame was registered. HookService.Install uses that same resolver and returns null before the registration in MovieService.Initialize. MovieFrame.RgbaVk also requires the original GL upload hook and Draw dereferences original-game screen symbols. Supplying decoded pixels alone cannot enter either private callback. Supplying invented pointers, writing private state or presenting the picture ourselves would violate ownership.

After a verified pre-change push, allow only the separate standalone CX movie entry to share Initialize and its frame callbacks, accept the real decoder's tight RGBA rows and actual screen dimensions instead of the two unavailable hooks and globals, report refused draws and own cancellation and release of pending, staged and device resources. Keep the original game path, MovieRows, Stage, DrawPending, letterbox fit, Vulkan upload, shaders, command recording, UI suppression and presentation order. NWNAnalog supplies decoded data, media clock, audio and skips. No substitute quad or fallback.

Self-approved #62 standalone garment eligibility after verifying project checkpoint 8e967f36d974b23f5beaa005f80a0c8b1b56d5d2 with matching standalone bundle 0e07135cb3c069dccc75db8cdcdd2c6eb8cf2485. The old backend wrote ObjFlag.Creature on every model without setting the real Gob kind. CX's SlotCreatureObj and shadow caster lookup stop at the first such flag. With the stock SetExternalDataType on the actual wearer alone and standalone CX 0e07135c unchanged, all 24 tested receiver slots resolve to that wearer. Ordinary playback, stock motion, feet, loose item and keyhole checks passed. Both procedural playback and procedural playback with door withdrawals failed at frame 26, robe joint 0, with rotation error 7.3611736e-05. The existing actor registrations, attachment, SetSynchronizeAnimations and Character flag were present. Synchronization advances clip time only. DbAnim.StepObject runs the pose callbacks only on a creature, and standalone Wearer, ReadActor and DbObjectShell require the garment itself to carry that same kind. No backend input can meet both requirements. Restoring the child creature bit would split the caster owner again. A second pose pass or a client copy of the rotations would violate native ownership.

Limit the change to standalone eligibility for the existing pose callbacks and actor reads. Admit the live registered attachment only through the existing wearer check, requiring its actual creature owner, the owner's root socket and a non-graft. Keep player, footstep and owner identity checks creature-only. Preserve original game startup and execution, the frame guard, pose solver, animation clocks, draw and caster code, shaders and pinned checkout. No other exception is included.

Self-approved #58 standalone movie display dimensions after verifying project e287ba3048e7df60f8e25438b1781a61461a1b1f with matching standalone bundle 6eea90a28edb031e3ea3ab2ea8e861dedf1bc04c. On unchanged standalone 6eea90a2, the isolated firstorig run put the installed wotclogo first so CX reported its actual Vulkan destination. The decoder supplied 720×480 tight RGBA and a 720×540 display size. CX drew 1200×800 into 1280×800, using 3:2 instead of 4:3. The onlydisplay run passed the actual display dimensions through the existing pair, retaining the original rows. The preceding two clips passed, then MovieFrame.StageStandalone correctly rejected the incomplete 720×540 buffer. Both trials used the no-server client on display 1 and released the worker. The normal clip order has been restored.

ShowStandalone has one pair for both the row extent and MoviePlate.Fit. RgbaVk requires the real pixel extent. The WebCodecs copy returns the visible rows without resampling. Resizing the decoded picture in NWNAnalog, fabricating screen dimensions or changing playback to use a second renderer would duplicate or bypass CX presentation. After the pre-change checkpoint, permit only the real, positive display width and height on the pending standalone frame and use them as the frame inputs to the existing MoviePlate.Fit. Preserve the row dimensions, byte checks, original game hook, actual screen size, fit calculation, upload, shaders, ordering and release.

### 39. Standalone inventory pointer cancellation on focus loss

Phase 2 reproduced a stale Move in the real CX InventoryWindow after UiHost.ClearPointerGrabs. With only a press before focus loss, motion and release afterward moved item 101 to column 4, row 12. The NWNAnalog attempt to call Hide and Show on the same CX views preserved the page and search text and prevented that move. These calls also blur search, interrupt Take All and change the scroll target. They cannot reach the private GoldPrompt. The isolated --check-inventory-focus run changed its amount from 617 to 1188 on motion alone after capture loss. Closing the repository would lose server and window state. A synthetic release can commit a move, purchase or drop. A focus change is not an item withdrawal.

After pushing and verifying this checkpoint and its bundle, permit only a standalone loss-of-pointer input to InventoryService on the separate branch. Let CX release the player and associate presses, drags, title and scrollbar gestures, the corresponding move latch and the prompt's slider and title gestures. Reuse the stock resets. Leave inventory membership, selection, search, page, automatic transfers, gold, server commands, drawing and original-game behavior intact. NWNAnalog must supply only real focus or surface loss and remove the window hide/show attempt.

### 40. Standalone modular creature geometry in grass

Self-approved for #25 after verifying project 2393a63c35a91433dd6aa45aa671b2ad7bffb8e9 and matching standalone bundle 315f51b18bba10aa73d9187c9da23994f37146c8. On the same DensePerf patch CX counted five single-model creatures, four after moving one away, five on return and zero after withdrawal. Supplying the production outfit with fifteen installed body grafts on each of five pmh0 skeletons still yielded zero. HitBounds.Refresh records bounds per object and the skeleton contains no mesh. Neither attaching equipment nor admitting the real grafts gives the skeleton geometry of its own. Supplying a synthetic box, changing the rig or preselecting actors in NWNAnalog would change collision or duplicate CX ownership.

Permit only GrassField.WalkPushers on the separate standalone branch to recognize an otherwise eligible creature with empty root bounds when a visible graft belonging to that root in the active scene has valid CX geometry. Count the existing root once at its existing position. Keep empty rigs, references and held equipment excluded. Preserve original-game behavior, collision data, culling, field math, shaders and all lifetimes.

### 41. Standalone world wind lifetime and inputs

Self-approved for #24 after verifying project e82776db4dc2e8da49b00406191b0c61ea2c24e2 on origin/perf/alloy-renderer with matching CX bundle 55bc385a74e9654acabaeec853ea70640fc9144f. An installed wizard received CX's SetWind flag and strength 2.5 through the live Gob. With zero sources at rest, a move from (5,5,0) to (5.25,5,0) still yielded zero. AlloyWind reported that AddPointSourceWind was unhooked. The service requires two original game hooks and the engine delta clock before accepting even CX's own movement sources. The slot input alone cannot start it.

Permit only standalone AlloyWind attachment to the real CX world and frame clock, field initialization, area vector and angle updates, and revocation at scene release. CX retains its tick, movement detection, gust simulation, sampling and drawing. No synthetic sources, changes to the original game's hooks or modifications to shaders. Standalone commit 45b3b227e2b721d7b564d9b19d3f9c2373c611db.

Self-approved #39 standalone CX quickbar key input and persistence. Project d2d364d03a2a920423968f15fa0708884fe78d78 and its 45b3b227e2b721d7b564d9b19d3f9c2373c611db bundle were verified on origin. With unchanged CX, the installed HUD admitted a live B shortcut through SetStandaloneKey. Setting the first advanced row through QuickbarKnobs.Keys then lost it. KeyNames.Code returned 98 for B and zero for F1. The actual window sends 66 for B. Republishing the game’s 36 stock shortcuts on admission overwrites the advanced rows. BindKey also returns to the separate stock Controls editor before its normal CX row save. The backend cannot repair this by sending slot numbers without a second key parser and competing persistence.

Verified project checkpoint 062025f41640d37cab399ef2a817092c534c9881 on origin with the matching 45b3b227 bundle before approval and edits. Standalone change f8a1ad9430eb18d61e8d81f4b4941d72e62f15f1 lets CX use the real window key lookup for quickbar rows and conflict checks, load those rows on admission, and let its existing bind path reach CX’s own row writer. The service exposes its actual chord match to gameplay input instead of taking per-slot assignments. Original game behavior, row grammar, activation and binding rules, stock bar Controls, gameplay and server authority stay intact. No new renderer, key translator or parallel key store.

### 42. Standalone data layout input for v0.18.6 startup

Before the change, #41 called the stock renderer initializer with its actual HookService. TexStream.SelfCheck faulted in Drain. The release's ClientBuilds.Offset can read only Current, which is absent in NWNAnalog. A separate test used our existing ParticleLayout and the actual native UI layout through NuklearLayout.Bridge.cs. The list count was restored to byte 8, but the registry still marked all 1,176 rows missing. The texture no-drain flag read byte 0 instead of 235. Direct assignments in our partial constructor run after CX registers the rows. They cannot correct that registration. Duplicating the table, editing generated views, claiming an executable identity or disabling checks is out of scope.

Subject to the verified pre-change checkpoint, allow one data source input at ClientBuilds.Offset on the separate v0.18.6 branch. Keep the input in a separate record layout bridge. Only the actual release's parsed data table may supply record offsets. Keep the original lookup when no standalone input is selected. Do not change Current, address lookup, build identity, Require, algorithms, self-checks or the original startup. Verify absent and invalid inputs, every declared row and the unchanged executable gate. Retire the matching manual record assignments as this input replaces them. Keep real native UI positions distinct.

### 43. Standalone Rust record input for v0.18.6 startup

For #41 the managed layout input in section 4.42 restored all 1,176 rows after verified project 2e45fda5 and bundle d5083fdb. TexStream and RspShim passed. Weather.BodyExamples then faulted in cxrs_anim_pose_gob_of. The original CX example installed its model callback at the release table's Windows byte 320. The generated Rust accessor used zero. The earlier test runtime and the fresh release DLL both embedded the table but reported 1,176 unresolved and 1,176 missing. Its immutable global registry chooses records only through the loaded executable identity. The public TSV parser returns an independent record. Supplying that to C# does not install it in Rust.

Only after a verified project push with the matching managed bridge bundle, allow Rust's existing offset population to read the one valid embedded release table in standalone builds. Put the source selection in a separate record layout bridge module. Limit builds.rs to declaring and connecting it and separating the existing executable address gate from offset population. Keep identity, current_index, symbol addresses, game validation, generated views, fixtures and original startup intact. Verify all offsets, rejection cases and the absence of game addresses before repeating the real startup test.

### 44. Carry the approved frame clock input forward for #41

After verified project 59ba62b9 with CX b90ffd1c, the standalone Rust bridge selected the release records at compile time. All 1,176 offset pairs and active offsets matched. Existing executable checks, address arrays and lookup by name stayed closed. The real initializer passed the weather example that previously faulted. The released FramePump, SeamDraw and SceneInputs can run against the same live HookService. Do not port the former AttachStandaloneWorldPasses implementation.

FrameDelta.Resolve still reads only Native.Sym(SymbolMap.DeltaT). The isolated control supplied the release services and actual offsets, but Ready stayed false. The client already owns pinned elapsed seconds through WindowInputs. There is no public data setter, the pointer is private and FrameDelta is not partial. Apply the existing frame clock approval after a matching push. Limit the standalone source change to the partial declaration. Carry bind and unbind in a separate bridge with the existing owner checks. Keep CX's original Resolve and Rust delta calculation unchanged. Test missing, invalid, second-owner, update and release behavior. This does not authorize changing the renderer verdict, arming, scene drawing or other clocks.

### 45. Carry forward the approved AlloyGate inputs for #41

Project 457e476c with standalone 79a0a6c9 preceded the FrameDelta partial declaration. FrameClock.cs and FrameDelta.Bridge.cs bind actual elapsed seconds without touching the CX integrator. The CPU clock checks passed for two owners, wrong release, invalid input, pinned storage and release. Preserve that ownership.

The original gate requires EngineLayout.Require (an executable key) and the original draw funnel and RenderSinglePass hooks. The first sealed Start reached Choice at the draw funnel even with the batch setting, actual DbFeed.Draw, SeamDraw.Pass and FrameDelta.Ready. There is no input to set those three terms. Do not impersonate those hooks, set a gate verdict, re-register the gate, or bypass a failed renderer.

After the matching pre-change push, apply only the approved layout, draw and world inputs. Put the data access in a separate bridge and limit AlloyGate.cs to consuming those inputs. Preserve its evaluation order, latch, original build behavior, renderer readiness, module, device and HDR gates. Check both the missing prerequisites and real callback registration. A working gate alone does not establish a rendered frame.

### 46. Standalone database startup at the original renderer hook sites

The #41 control supplied actual records, the shared HookService, frame clock, batch mode, DB draw and world pass, with the existing frame registry sealed after startup. The original initializer stopped at the native GL primitive, matrix and AurTex guard. The renderer stayed unarmed and PostPresent did not advance its frame. The database path uses its own geometry. There is no existing data setter for these original engine pointers. Substituting fake pointers or setting either managed or Rust readiness externally is prohibited. RspShim.Install also unconditionally resolves original DeltaT, losing the client's clock before it attempts to intercept GL.

After a verified project push with matching bundle, allow only the native scene input at that source check and separation of the original GL shim installation on the standalone branch. Keep the binding and validation in a separate bridge. Use the original AlloyRenderer.Initialize for pass registration, all self-checks, shader inputs when available, the pass install walk, skinning, managed and Rust arming and the end-of-frame callback. The original game must still take its own checks and install its own shim. Do not simulate RspShim, force a verdict, skip a failure or claim working presentation. Verify negative and positive startup paths, including actual callback execution and release.

### 47. Carry the #41 world shader inputs in separate native bridge files

The real v0.18.6 initialization advanced PostPresent on the database input after checkpoint 84f62350 with standalone bb765abd. It logged unresolved GLRender runtime, I/V/V4 and F exports. AlloyRenderer.cs resolves all five only through Native.Sym, before a camera exists. Its original uniform reader skips those tables when absent. No executable symbol exists here. The golden oracle's temporary pointer substitutions are tests and must never supply production state.

After verifying a matching push, carry forward only the earlier #41 camera-owned table and runtime binding. The v0.18.6 renderer is already partial. Leave its original symbol assignments and shader code intact. Isolate the native input lifetime in a separate bridge. Use the actual world camera, pinned storage and actual clock, area and target inputs from NWNAnalog. Require common numeric tables with DbKeyhole, correct follow ownership, cancellation without removing scriptable lanes, and release on camera withdrawal. No private writes from HostTarget or HostRuntime. This scope covers input ownership. Check the native terms with the original FeatureTerms and DbKeyhole.Write. Verify the camera state reads separately before changing their sources. Preserve the original camera and uniform calculations. No authorization for a new camera solver, synthetic game object or change to the shader implementation.

### 48. Share the #41 camera inputs with the original keyhole reader

Retain the earlier keyhole camera and shader input approvals only. After 7344d672 and CX 1eff223f the separate ShaderInputs.Bridge.cs delivered all five inputs to the original FeatureTerms, with no changes to an existing CX source file. DbKeyhole.Write also filled the camera runtime through the stock Rust pitch function. But on both live test cameras, setting the two keyhole integers to 1 and the vertical offset to 0.75 in those same tables left WriteCameraState reading 0, 0 and 0 from the original game. Its aperture stayed closed with a valid world scene, follow, camera and CX view volume. Merely binding the native shader tables cannot supply these function-only reads. The original app cutscene pointer is also absent. Do not replace global function pointers or simulate an executable.

After a verified project push and matching standalone bundle, supply just the existing two integer inputs, float offset and camera mode facts to DbKeyhole on the standalone branch. Isolate reads and ownership in a separate keyhole input bridge. Limit changes in the original file to unavoidable input sites. Retain the upstream PhotoModeService check, original game path, follow gate, cutaway calculation, projection, Rust pitch and dissolve cache. Verify both flags, offset, directed cameras, losing follow, stale owner and replacement. No authorisation to move camera decisions or keyhole math into the host.

### 49. Carry forward approved window inputs for #41 and #24

Verified project 84e18a18b8e08d0ce2b314335f77bd972aa824b2 and bundle 510aa23262eeca857baf17d13f0046d05fab37d4 before adding only the partial declaration to the separate branch's SeamFrame. On this v0.18.6 baseline, PresentTarget.Ensure made a real 640 by 360 Vulkan target. RenderSnapshot.RequestView recorded no view. The explicit DbCamera.SetViewPort retry recorded one view but the latched rect and both screen dimensions remained zero. SeamFrame.Attach resolves private viewport, screen and GUI scale fields only from executable symbols, and there is no public input. Keep Attach and Latch intact. Do not copy the previous startup condition, replace the sampler or introduce a synthetic camera.

Apply existing approval 13 only for the real window, physical target dimensions and GUI scale. After publishing and verifying a further project checkpoint with the partial declaration bundle, keep the binding and release in NWNAnalog's separate SeamFrame.Bridge.cs. The window retains its pinned storage, and CX performs sampling on first view. Share the client's window producer with the isolated startup checks. Verify A/B/A changes, scale and input validation, wrong owners, repeated views, snapshot release and teardown. No changes to the original game, GUI policy or camera calculations. The original HUD input exception is separate.

### 50. Carry forward only the #41 and #27 shadow startup input

Existing approval 7 permits CX arena triangle submission without the original executable's primitive hooks. The stock v0.18.6 CasterPass.Initialize was exercised with the actual HookService, shadow.enabled and shadow.casters on and stage 4. It logged "primitive-type table unresolved" and never armed. The remaining ChainVdoRepack call also needs the original game. Neither input exists in the database path. The old setup helper no longer exists, and a separate partial cannot enter Initialize between those checks and CasterGather.Init without replacing the original startup logic or supplying fabricated pointers.

Rechecked the authorized push of b3fc3fd32d14f8119a69f4b438970b7118d02f0d and matching bundle 5911d667233c5bc03fc8abc656dc7e3eccb71db7 before the standalone change. Keep only an instance condition around the two game hook requirements in CasterPass.cs. CasterPass.Bridge.cs supplies the arena source only with the active CX database pass, refuses a second owner and calls Initialize. Leave both normal hook checks and the original shader, settings, self-check, gather, Rust service and pool startup intact. CasterRange in this release already uses DbCasterRange and MeshArenaDraw, so discard the prior standalone range patch. Do not write any arm bit or call OnPassSlot from the host. NWNAnalog's CasterTelemetry.Bridge.cs reads the existing Rust snapshot without draining counters. No other shadow behavior or module edge covered here.

### 51. Bind the two v0.18.6 Rust database shadow services only

The unmodified cxrs_p18_scene_inputs_init and cxrs_p18_pass_light_caster_init functions both received real non-null HookService and FrameRegistry owners. The executable check was false, shadow stage -1 and caster Armed 0. CasterPass logged a managed success and a native failure. The public APIs for both Rust services reach init_single_service and with_host_context, which refuse to construct their inputs without an original executable. Changing game identity, editing the common gate, setting armed state or reimplementing cadence would violate ownership. Neither service requires original engine symbols or installs game hooks.

Applied the user's narrow standalone exception rule only after publishing and reverifying 5cb302ba4954c631905487c0d18c9307c61edef0 and CX bundle 6e4af5813e4a827fc44bb11c56fbecb842f20602. In the separate CX branch, host/services/shadow_bridge.rs supplies the real hook manager, frame host, symbols, records and logging to the existing SceneInputsRustService and CasterPassRustService initialize methods. In-file changes are limited to one module declaration and the imports in scene_sim.rs and pass_light.rs. The bridge accepts only those service types. Original game and unselected builds retain the original service path. An incomplete standalone table is refused. No changes to the common loader, executable checks, service bodies, shadow formulas, settings or shaders. No other Rust services covered.

### 52. Give the v0.18.6 CX UI refresh the standalone session facts for #41 and #39

Verified project dc3056e56c93d1271e14d424058122cfc6298244 and CX 62fb64cec19b5c0ab8a742b34543eb6a0f4684dd before adapting the previously approved UiHost and main-menu lifetime inputs. The actual preview handoff set InModule for the admitted world. UiHostService.RefreshGateForDbFrame immediately cleared it with the same live database scene. UiHost's Rust refresh reads the original game's chat window and panels. Direct flag setters do not survive it, and calling game_gate_compute in our client would duplicate ownership and miss server policy release.

Only the two Rust session_bridge.rs files receive the standalone module presence, modal coverage, HUD, main menu and options visibility. In the existing files, declare the modules and let refresh_gate consume those facts at its one input site. Remember actual module presence in GateSig for the existing departure check because the original window pointer always stays null. The original path still computes presence from the chat window. Keep the existing game_gate_compute, fade input, flag publication and native panel and server-policy callbacks. Never supply dummy window addresses. Release inputs on departure and window shutdown. No permission for unrelated UI rules or policy changes.

### 53. Supply only the standalone rectangle at GuiPass.Install for #41 and #39

In v0.18.6 the GL shim is absent here, so normal startup does not invoke GuiPass.Install. Calling the unmodified installer with our actual hooks and a sized Vulkan target still produced a 0x0 GUI and Capturing false. The two pointers are overwritten by Native.Sym at entry and checked immediately. No upstream setter exists between those operations. Preloading them cannot work. The old standalone installer replicated the registration steps and would miss changes to them.

Reverified pushed project 37917c5b76066ec32ce5c733c370eff3a1851b63 and standalone 77d1e7fc6c4b37a55ecb83f94162bf2e05e9df06 before using the existing GUI lifecycle approval. On the separate CX branch GuiPass.cs gains only partial and BindWindowExtents() between symbol resolution and validation. GuiPass.Bridge.cs binds the same live pinned client rectangle as SeamFrame, calls the stock installer and releases the binding on shutdown or failure. No changes to capture, layers, shaders, timing, font or screen ownership. ScreenOwner still requires the separate window connection.

### 54. Supply native Win32 ownership to ScreenOwner and VkBackend for #41

In a separate client with a real hidden HWND, a 640x360 Vulkan target and two GUI draws, stock ScreenOwner.Present(hwnd) returned false, the P16 SDL handle was zero, the Rust owner was false and the present count stayed zero. The original install requires GL hooks before registering both pacing callbacks. The HWND argument is unused and the Vulkan present retrieves handles only from SDL. There is no native input between the private symbol lookups and submission. A fake SDL window or alternate swap implementation is prohibited.

Reverified project 8d0860a44eabd85b1aff3037568da356e195256e and CX bundle 5057c70f60c410470acd35f8a28076945aa579ef before applying existing window permission 4. ScreenOwner.Bridge.cs and VkBackend.Window.Bridge.cs bind a real process and thread-owned HWND and interval, reject wrong owners and release the binding. GuiPass.Bridge.cs identifies the standalone installation. The separate ScreenOwner.cs uses partial, the original two pacing registrations shared with standalone at install, the window check at Present and the screen status guard. VkBackend.Present.cs takes the supplied handle and interval at the native input site and releases the input at ReleaseWindow. Preserve existing GL hooks for the original game. No managed swapchain or stale bit ported. Rust owns sizing, mode selection, acquire, submit, pacing, present and release. No Rust changes in this checkpoint.

### 55. Withdraw the standalone Win32 identity on Vulkan window release for #41

The v0.18.6 Rust release_window drops the surface but retains its NativeWindow. On two separate two-window trials the next screen() attempted to recreate the surface over the destroyed HWND. The next present supplied the new handle too late. Confirmed ERROR_SURFACE_LOST_KHR between release and the second first present, even with ten successful presents and zero device faults. VkBackend.ReleaseWindow had already run before DestroyWindow. The public resize only sizes the spare image. The sole other identity change is inside present itself. Fabricating an extra frame, resetting the renderer or keeping a dead session alive would violate ownership and lifecycle.

Applied the narrow release exception after reverifying pushed project eeef9639e3be4f39fea58827154f95614d9ec930 and standalone aab915677e6de11c315dac71af64abc6dddf5ae3. In the separate branch rust/cx_vk/src/device/present.rs adds only a module declaration and a release call. The adjacent present/window_bridge.rs uses the existing SwapState::forget_window for the absent window only in a complete standalone build with no original executable selected. It runs before the early return for an absent surface. No changes to surface destruction, pacing, swapchain decisions, normal game release or rendering.

### 56. Read the Rust window extent and held list for #41

A v0.18.6 build probe against the real VkBackend failed on all five old presentation accessors. The first frame may be on a spare until Rust acquires at present. During a resize the target was 800x600 while the window still held 640x360. An image can outlive the submit that drains the held list. Neither ScreenNow, FrameSize nor the return value of a previous submission answers both questions. Discarding the existing guards and diagnostics, maintaining parallel state or inferring it from the target would conceal failures.

Reverified pushed project 5ddca04eaff3f5a6271eb57c78180c75263f95d8 and bundle 63fb4261b4f04345f33afb10b969ded3f557f274 before the read-only standalone exception. Only expose the existing window_bridge module and declare a child module of graphics/vk_device.rs on the separate branch. device/present/window_bridge.rs uses Device::game, Recorder::holds and the current swap extent. graphics/vk_device/window_bridge.rs uses the original device, argument and output helpers. NWNAnalog WindowTelemetry.Bridge.cs reads those three words. No new frame state, scheduling, acquisition or resize decisions. Use the real standalone HWND for the attachment check and the actual present count for success. No old pre-acquisition requirement on the updated client.

### 57. Carry the approved managed frame exception boundary for #41

NWNAnalog FrameRegistryProbe failed at all three EnableStandaloneCallbackGuard calls against the v0.18.6 registry. Its private DispatchManaged invokes managed callbacks directly inside an unmanaged Rust walk. A catch around Run would be above that native boundary and too late. Third-party managed callbacks are registered inside CX. Our backend cannot wrap them or select the private dispatch function. Substituting a second frame planner or reaching into the callback array would bypass CX.

Reverified pushed project 12129530a9c337e682ee34ac1fe7cb57f30ece44 with CX aab06fd72446610135e9c33d9b2c49b5d7a0caa5 before carrying approval 5. The separate FrameRegistry.cs gains partial, one call from DispatchManaged and a scope in Run. FrameRegistry.Bridge.cs holds the opt-in guard, nested failure lifetime and stack-preserving rethrow. The existing Run still owns the callback table and restores it before the exception is rethrown. No duplicated walk or Rust edits. Only guarded registries catch exceptions and skip later managed callbacks of the failed walk.

### 58. Carry the catalog byte input for #43 under #41

The installed nwn_base.key contains gui_cg_color.mtr with 49 bytes. In a v0.18.6 startup process KeyBif read all 49, but TexRegistry.ReadResourceBytes returned null because ResLocate requires the original Exo resource manager, base and two functions. The sole alternate input, ResourceStandIn, is explicitly for self-checks and must be null in a session. FreshLooseOverride only supplies shader reads. A backend-only partial cannot change which source this method calls.

Reverified pushed project 419a33405340f6468ec70644f9fe19155386451a and standalone 3228e6bf266ea674b89764db79ff7d7f93cbe083 before carrying the existing catalog permission 9. Only one standalone read at the beginning of TexRegistry.ReadResourceBytes in TexRegistry.Load.cs, with a separate TexRegistry.Catalog.Bridge.cs for attachment and cache invalidation. NWNAnalog CatalogInputs.Bridge.cs supplies the owning session's original byte arrays and keeps missing and unreadable results distinct. No original executable, resource stand-in, raster winner, new decode path or material decisions. The original 0.16 client keeps its earlier binding in its own build. The MtrFeed startup requirement is separate.

### 59. Recognize the attached catalog in MtrFeed.Attach for #43

After §4.58, TexRegistry read all 7 installed MTRs and 734 TXIs, yet MtrFeed reported armed=false. Its only production initializer unconditionally requires ResLocate.Attach before assigning the parser, cache and tile callbacks. A bridge cannot get between that check and its return. ArmForCheck is a self-test, omits the parser and tile bindings, and would take over the service's state.

Reverified pushed project 544fc77023d4cd0bca7864b43e726744568e7ef8 and matching bundle a55d7fad3e75e7909b3e4c6df8d022f97448c2f9 before carrying material startup approval 6. On the separate branch the standalone condition in MtrFeed.cs accepts the existing TexRegistry.Catalog.Bridge.cs reader. Original builds retain their guard. NWNAnalog MaterialFeed.Bridge.cs contains the existing client call and assertions so isolated checks and production call the same method. No copied service registration, private writes, material parsing, cache changes or Rust changes.

### 60. Carry the file location and texture table inputs for #43

With §4.58 active, ReadResourceBytes returned an installed 699084-byte DDS, yet the released TexRegistry.Acquire marked the slot failed with zero jobs. Enqueue, urgent promotion and synchronous acquisition check the original resource manager. LocateFor and TryLocateResource directly require CExoKeyTable and entry pointers. TexLoad.Winner returns before its Rust format decision without that manager. A session cannot install ResourceStandIn, supply fake pointers or bypass the queue. The unchanged Handles.Read and Rust read bounds accepted all three real locations from the NWNAnalog producer at 52fd5b94.

Reverified pushed project 52fd5b941b1ed82d1a45f7ffa30accbe6b3b55f8 and bundle 9b129cf699ea36ecde6ef51b76e9a0660ab9222e before carrying catalog approval 9. TexRegistry.Files.Bridge.cs holds the typed file interface, file readiness and input access. TexRegistry.Catalog.Bridge.cs binds and releases it with the session. Only standalone builds allow binding. The separate TexRegistry.Load.cs consumes readiness, PLT presence and file inputs in the two original lookups, including source checks. TexLoad.cs receives key table kinds at Winner. The physical location kind and key table kind have different meanings in CX. Preserve its type loop, Pick in Rust, queues, TXI interpretation, decoders, streaming decisions, Vulkan upload and retirement. No job byte override. Upstream already clears Pixels and Ripple on recycle. Do not port either old release patch.

### 61. Supply the palette file location for #43 through the existing file bridge

The real session in adba2e20 supplied three DDS locations with zero host raster reads, but all seven palettes stopped at unresolved Exo resource-manager functions. With the standalone bridge already attached, a direct check found every installed default TGA and InstalledPalettes.Load still failed. ReadTga is private, calls the original manager unconditionally and has no input for a typed location. Calling Compose from the host would miss private slot state, grading and lifetime. The old standalone byte path is unnecessary.

Reverified pushed project adba2e20949240c9a0951a06342a87ce81953530 and matching bundle e98035d53864927c8508571d7f3cd3e21106eac3 before carrying the approved palette access (7). Only the separate branch uses one guarded call in PltPalettes.ReadTga to TexRegistry.Files.Bridge.cs. It uses the existing TryLocateResource and refuses an absent catalog. The original build retains the original lookup. Preserve Handles.Read, NWSync, RasterReader, Rust composition and grading, refusal, publication and Vulkan upload.

### 62. Return the solid_noise lease to FrameSnapshot for #42

After two native world presentations the five direct texture test IDs were invalid and the queue was empty. The production RequireRetiredTable assertion still reported one solid_noise reference after module retirement and catalog detach. The member is not visible via the catalog table once it is detached. FrameSnapshot.OwnNoise sets a private one-shot flag and stores its own TexId. Neither the public release of another reference nor the normal module edge can drop this one, or clear the failed request case.

Reverified pushed project f7e9f4e31b53bcf36d183bf50404a2cecf13c6f0 and matching bundle 3e3bfed163bfbb0e32de96735000607031265782 before carrying the existing #42 permission. All changes on the separate branch are in bridge files. FrameSnapshot.Catalog.Bridge.cs uses the existing partial declaration for the release and read-only observation. TexRegistry.Catalog.Bridge.cs notifies it before catalog detach or replacement. Preserve the original early departure call in NWNAnalog. No direct changes to released source files, acquisition, water decisions, frame timing, shader code or Rust.

### 63. Deliver standalone module departure to the v0.18.6 renderer for #41 and #43

The last real world presentation can precede server disconnect. Releasing the session and retiring the database was insufficient. With the next menu already populated, the first real menu PostPresent evicted its lookup for pmh0_head001 and changed the locfile texture ID from 5242881 to 2097155. Rust now owns the prior module flag. The existing content check does not consume it. A second EndFrame would tick sequence, camera, wind, benchmark and period counters without a presentation. A host-only release or condition would duplicate or suppress a native decision.

Reverified pushed project efd7317cef3e05cde0feff78121a38c7c1ab383e and matching bundle afd3e257a29f516786db4d976fadefa1c69a08ff before carrying the existing module retirement permission. On the separate CX branch only, renderer.rs declares a child module to access its private state lock. renderer/module_bridge.rs consumes only the module fields of renderer_eval_end_frame_edges with the real closed GameGate. It leaves device and content transitions and presentation state alone. The session_bridge.rs export is restricted to the standalone build with valid records. AlloyRenderer.Module.Bridge.cs calls the existing release block extracted intact from EndFrame in AlloyRenderer.cs. Extraction is required because the entire six-call release was inline, with no callable entry. No host flag manipulation, copied release, original-game startup, shader or frame cadence change. The distinct CasterPass departure needs its own check.

### 64. Retire the standalone caster set through bridge files for #41 and #27

The renderer handed off the catalog successfully, but its module release does not own the caster set. In the installed-world test with the same area-light producer as the client the first two frames were insufficient to prove a bake. The next two produced eight queued views and four fresh sun cascades. All four cascades remained after the accepted renderer departure at caster slot 4. The public pass would advance the shadow slot, counters and freshness at disconnect. In the original game CasterPass.Lifecycle observes the transition only inside that pass.

Reverified pushed project 3a0c1e90b708167f9b898b4db11479d5d024f4c1 and bundle 81f207291168092622f72790be3bba4b6f4a6640 before carrying the existing shadow retirement permission. Only two standalone bridge files change. AlloyRenderer.Module.Bridge.cs sends the validated module edge to CasterPass.Module.Bridge.cs. The existing partial declaration exposes private Release, which already invokes P18PassLightCasterResetArea. Retire the elapsed module, last-view count and continuity stamps there. No extra pass, external state writes, duplicate Rust reset or changes to released files, shadow algorithms or shaders.

### 65. Supply the actual shader catalog and native location for #41 and #43

On v0.18.6 the v0.16.5 shader callback read 176 loose bytes through both ShaderResource.Override and VanillaShader.ChainText. FileLocation identified kind 3. ChainUp still returned false, Unseen wore no custom look and FromContent reported false. Another request for the same override caused another host read. Rust only keeps an answer when the upstream callback sets SAYS_KEEP. The diagnostic FreshLooseOverride disables that bit. The other diagnostic, Winner.Content, would require NWNAnalog to decide whether a shader is content. Neither class is partial and both query the original game's resource manager directly. No location callback reaches either lookup.

Reverified pushed project 8e167cecd5e531a20e881199c13ef06c218c009b with matching standalone bundle 6f4edd9acb49f565f57617fd51ac9b0e7398b1df. Carry the earlier availability permission and approve only the required native shader location and winning kind inputs on the separate CX branch. TexRegistry.Shaders.Bridge.cs supplies the attached file service and calls the existing TryLocateResource. ShaderResource.cs has two standalone guards for ChainUp and the location at the head of the fresh read. ResLocate.cs has a single guarded winning-kind call restricted to SHD. The original code remains intact in the original build. CatalogInputs.Bridge.cs disconnects the old callback for v0.18.6. Preserve the CX file read, storage rules, Rust cache policy, hot reload, selection, compilation and shaders. Do not silence diagnostics for genuinely unavailable resources.

### 66. Share the v0.18.6 area load result with LightmapBake for #41

Project 61a5fbedc4893babd32505e76150e0df96f3c2f3 exercised the original entry with the installed model, four real charts, a matching scene ID and the live area light producer. LightmapBake.Install refused to enable baking without CNWCArea::LoadArea. OnAreaLoaded alone only marked an edge. A partial file cannot enter the unmanaged callback or share the inline before/after resets around its original executable call. Writing those flags ourselves would duplicate the load decision and miss the new acknowledgement reset.

Reverified that push and matching bundle d1c3f5d70b499d0fe3f79dfbe1b111a182d7101f before carrying existing permission 8. LightmapBake.Area.Bridge.cs binds the real begin, completion and cancellation events. Only in the separate standalone tree, LightmapBake.Lights.cs selects InstallHold without the unavailable game hooks and extracts the original start and finish operations for both callers. Keep the original game callback, including its return and area diagnostic, intact. No new lighting policy, host scheduling or substitution of a game pointer. The separate AreaLoaded send and hold still need verification.

### 67. Deliver the once-per-area acknowledgement in a project bridge for #41

Before the binding, OnAreaLoaded left the hold off with HoldSeconds at three. The only original caller of AreaLoadedSent was the unmanaged game message callback. Its message pointer, forwarding call, duplicate sends on control changes and hook-slot availability are specific to that executable. The client has already sent the message when live_world.gd observes the acknowledged generation. LiveBakeInputs accepts only one acknowledgement for a complete current area and rejects an incomplete or duplicate one. A failure or cancellation never sends that event.

Reverified pushed project bdf53ec60a6094d799f098a751702cf300910785 with bundle ef768f1833ab95d35cd117d34b336a8ea1733bc2. AreaAcknowledgement.Bridge.cs in NWNAnalog supplies the installed surface to CX's HoldCanFollow and passes its result into the existing post-send method. LoadingPanel consumes the same CX result. No private state writes, engine substitutes, extra send, injected tick or changes to either CX tree. The original pinned build keeps its own compile-time binding. Rust, LightmapBake and LoadScreen own the decision, timing, bar, release and cancellation.

### 68. Carry forward the #39 loading bar identity for the v0.18.6 #41 startup

The installed LOAD_SCREEN supplied ctl_loadstatus and all three model parts to the original EngineStatus, but PanelUp remained false and status 100 went through unchanged with shown zero. CX's Rust live_bar in world/load_bar.rs only consults AppManager. Its installer needs the original game's status hook. A managed binding alone cannot feed the single lookup shared by engine_status, bake_step, end and PanelUp. No published native setter is available.

Reverified pushed project d3f504292cc17b19220ccb624185962ae447e1f0 and matching standalone ef768f1833ab95d35cd117d34b336a8ea1733bc2 before carrying the previously authorized loading control input forward. In the separate branch only, load_bar.rs declares panel_bridge and consults it at the identity lookup. The new load_bar/panel_bridge.rs owns one exact shell binding and rejects a game hook or the wrong build. The existing ui/session_bridge.rs exports the binding. NWNAnalog LoadingBar.Bridge.cs passes the real shell, checks its DbId generation and ends the current load before releasing the identity. No synthetic AppManager, hook slot, progress policy or renderer fallback. Artwork during a hold, movement and skip input are outside this change.

### 69. Bind the existing native loading cover to the client input owner for #41 and #39

Without the early window input, native_session_world rejects presses during entry and the Back hit and Escape handlers can run before the cover. The installed control test used the original UiInputService.PumpKeyDown, RoutePress and RouteRelease first. They consumed Escape, passed an ordinary key after lifting the cover, and held a mouse press through panel destruction. A release gate based on PanelUp or Held alone therefore fails. HasPointerGrab names no owner and TakePointerGrab removes a different window's grab. Dispatching to every window again on all gameplay events would duplicate the existing chat, menu and inventory paths.

Reverified pushed 8737493c7ca30e8ba18b7b56ce549906d850fac3 and matching standalone 2e484105718bedc299ff07f2f8d0baeadb0fa0b9. Only NWNAnalog changed. LoadingCover.Bridge.cs uses the existing partial declarations to read the installed window's SuppressChords and match its reference to the stock per-button grab snapshot, without taking it. The original input service, Window callbacks and Rust cover rules own consumption, release of the hold and the paired release. The client supplies the actual key, window button, modifiers, coordinates, modal and focus facts and preceding GUI hits. No game hook, input replay, duplicate pressed-state storage or message delays.

### 70. Supply the requested loading art and player identity for #41 and #39 on v0.18.6

The original standalone trial at 3aa1c8ac used the installed ls_load texture, actual LOAD_SCREEN scene and controls and CX's own TextRig atlas. GuiPass issued five draws. LoadScreen.HitSkip found the caption only at the backdrop position returned by the stock layout. UiHostService.LiveInternal was null. The bar shell supplies neither a game application nor CGuiAreaLoadscreen.WaitingForPlayer. A project partial declaration cannot change the inputs before EngineArtUp returns early. Calling LoadScreen.Draw directly would skip that decision.

Reverified pushed project 3aa1c8ac592e4da59e1f5fa1369a72853cbccc72 and matching standalone 2e484105718bedc299ff07f2f8d0baeadb0fa0b9 before the exception. The separate branch adds one standalone data read in LightmapBake.Hold.cs. NWNAnalog's LoadingCover.Bridge.cs and LoadingBar.Bridge.cs supply the current requested panel, bound control, resident bitmap and controlled creature model identity for the active area. A hidden or absent panel supplies no art. Presentation or control release ends the loan. Keep the original game lookup, wait latch, hold, caption placement, submission, input decisions, shader and network timing unchanged.

### 71. Deliver the v0.18.6 loading control output for #41 and #39

The installed ctl_loadstatus clip reached its end on repeated engine input while native progress was 0.825. After suppressing redundant inputs it stayed at 65 percent through both 0.825 and completion. CX load_bar::bake_step and end publish through call_orig. Its only recipient is an original-game SetStatus trampoline. The existing initialization callback only reports hold availability. A project bridge cannot recover the conditional fill from a snapshot because end clears state first. The project must supply the missing control setter.

Reverified pushed project 65c13fd9d94a98d31ef128830023218ce2ec9f1e with standalone 5e824aa71c1121a75502a724502f03bdb11ef2c3 before the exception. Limit it to the standalone status output. In the separate branch load_bar.rs adds one selected-build delivery call in call_orig when the game trampoline is absent. The load_bar/panel_bridge.rs and ui/session_bridge.rs modules bind the actual shell and setter as a pair. They invoke the setter outside the lock and remove it at detach. NWNAnalog's LoadingBar.Bridge.cs validates the current DbId generation and samples the installed control through DbAnim. The original game path, CX progress and fill decisions, baked light processing, frame order and server sends stay unchanged.

### 72. Supply the current held movement inputs to #41 and #39 on v0.18.6

On two additional installed-area entries, live_world.gd's input format was supplied through the project frame bridge to PrePresent with the cover up. Held strafe and walk-forward each left Held true until CX logged baseline in. No key event was sent. The existing key-down path would lift the cover for an unrelated reason. The original PlayerDriving reads only DriveWalk and DriveKeys through UiHostService.LiveInternal. This is null without the original game. A separate partial declaration cannot supply those fields past the private null check, and the previous drive command can be stale after stop(false).

Reverified the pushed NWNAnalog checkpoint 5a5b3045613706dd34210fd8a0c3d7dc86bddd90 and matching standalone ba99521e9d4d1f54f905a82d633b3c73f01af840 before the exception. Limit it to the input source inside PlayerDriving in LightmapBake.Hold.cs on the standalone branch. The original game still reads its application. Both use the same CX test and release path. LoadingDrive.Bridge.cs lends the six unsteered held slots and the separate walk-forward flag to the original frame registry at the world PrePresent, including when no loading panel remains. Dispose clears the input on return or exception. Do not set CX hold flags, steer a player, synthesize an event or change the original server acknowledgement or release logic.

### 73. Attach the actual grass materials at world admission on v0.18.6 for #41 and #43

Carried the existing §4 items 8 and 9 after reverifying published project 34405587f1e6a958f14cbd004ea1e06bf29e7201 with matching standalone 75977edd3f71b119a926acd8848cec3ac263eb8c. NWNAnalog supplies its live CAurGrassInfo array through the public CX EngineList items and count. GrassAtlas.Bridge.cs binds the scene, settings, native atlas references and release. This eliminates former edits to GrassInfo, the diagnostics count and any need to change the new border material reader. World destruction now revokes GrassField.Forget through the CX pass registry.

A real world with an attached catalog still logged unresolved globals, off=True, gameBins=False, reader=True and world=True. Renderer initialization installs the sealed registry before an area can exist. GrassField.Install sets the resolution failure latch from original executable globals and requires its reload detour. The registry offers no per-world source argument. The project binding rejected this failed installation. Clearing the latch later would bypass an initialization failure.

Reverified the pushed checkpoint a9c9190098469afd2b2fa2a5dd7b4ef37b48df56 and matching CX bundle 75977edd3f71b119a926acd8848cec3ac263eb8c. Limit the standalone startup change to GrassField.Install on the separate branch. Keep the registered installer and log, defer the standalone inputs to the actual world and retain the original executable initialization for the game. No game symbols, simulated bins, private latch writes, scheduling changes, new drawing code or shader changes. Atlas sampling, blade readback and a live scene draw require separate verification.

### 74. Bind the grass atlas for #41 and #43 on v0.18.6

Carried §4 item 9 after reverifying pushed project 38a21a2830e8af147cdc822a3e8ed66f2f22640d and standalone 257e2f8a6d3c1a8fbaa91d98a59694172e479ce7. The installed world supplied an eligible surface with 35 grass faces, the material list, a full atlas and a live texture handle. Both private atlas consumers still used the original AurTextureGet function, absent from the standalone process. There is no CAurTexture or game CPU copy behind this registry entry. The renderer cannot submit it until those reads and the world gate are connected. Do not fabricate a texture pointer, call a missing function or introduce a second decoder.

GrassAtlas.Bridge.cs reads the currently resident texture ID from the native registry for the live material. Limit the separate branch changes to the source read in GrassField.Samplers.cs and the absent original CPU image input in GrassField.Blades.cs. TexScan already accepts a null image and CX handles Vulkan readback, classification and buffer ownership. Preserve the original game reads, all presence decisions and the active scene release. Test the sampler on both the held material and an unused slot before engaging the world gate. The draw and blade checks remain separate requirements.

### 75. Accept the live grass scene for #41 on v0.18.6

With §4.74 active, the installed tile had a resident atlas matched by the original sampler, yet GrassField.HostRecorded failed because GrassField.VkOn still required a bin list from the original executable. CX's Collect uses only CollectDb and the current database scene. No bin object exists for this input. A project bridge can identify the scene but cannot satisfy the private original pointer condition. An invented list or forced enable flag would be invalid.

Carried §4 item 8 after reverifying pushed project 7bfa2c74d7d2c3437636b576cbbf2f6b44a706bf and standalone 4a73f2303367602cc027a423002acb78b10200ba. The separate branch reads only the presence of the active standalone scene in place of the original bin address in GrassField.Vk.cs. GrassAtlas.Bridge.cs supplies the exact scene identity and validity from the live pass. Leave the original game input, enabled setting, failure latches, collection, shader selection, classification, scatter, submission and revocation with CX. The startup check uses both stock grass styles on TTR01 and leaves on the actual frame with a pending Vulkan read.

### 76. Standalone character facts and native pose lifetime on v0.18.6

Reverified pushed 204f2715160b675280e53a1762fa1a4bbf25e3a0 and matching CX 0ca7c80fc90f9ac40f973aa3f00e741aea6b0436. Carry forward the approved #23A standalone pose service and data access only. Stock PoseService.Initialize armed the DB ray but neither animation callback. Its Rust init checks original-game functions before using the DB. Actor motion and gait normally read the original executable's creature records, which a CX object shell does not contain. The v0.18.6 near-player check also consumes area population. NWNAnalog supplies the actual creature count and player, never ranks or distances.

Keep the main client's model handles, stock BuildDbVtable, RigMap, PoseRig and SceneRay. PoseInputs.Bridge.cs and services/anim/pose/standalone_bridge.rs bind the actual world and expose actor data, contact delivery, retirement and release. Limit in-file Rust access to the missing pose startup and object reads in pose.rs and the locomotion inputs in anim/bridge.rs. Use CX's existing gait, skating, ranking and pose rules, without imitating original-game memory. No original checkout or managed CX changes. The actor test at this checkpoint still stops before pose::init because the FFI host context has a separate original-game gate.

### 77. Give the bound pose service its standalone host context on v0.18.6

Reverified pushed 2e964f1c52524f235f26dec0454533c1a5e675c5 with matching CX ba5a7771237c011255abdc4003d8d6bd245aa041. After #23A's input binding, the mounted player reached the stock managed PoseService.Initialize and failed before pose::init. The only cxrs_anim_pose_init caller in Rust uses with_ffi_host_ctx, whose with_host_context will only run on the original executable. The actual client owns a HookService and FrameRegistry but cannot provide that executable. Reusing the general service context would affect every service.

Approve only the remaining #23A standalone startup access. The separate rust/cx_ffi/src/host/services/pose_bridge.rs uses those actual host objects, log, symbols and build records to call pose::init for the bound world. Declare that module in host/services.rs, expose just the binding predicate from pose/standalone_bridge.rs through pose.rs, and select the entry only at the existing pose initialization export in anim/service.rs. Absent bindings and the original game retain their regular checks. The general context, managed CX sources, SceneRay, solver, shaders and original startup are unchanged. No game handles are synthesized.

### 78. Carry the world wind binding into an NWNAnalog file for v0.18.6

Reverified pushed e8d7c43d708d004880e70a5c00e241735475b629 and matching CX ef934e47d51302cce24274d30ec64511d674efce. The original AlloyWind.Attach could not locate DeltaT and Install declined this executable before installing the WindManager hooks. On eight installed pmh0 actors, slot 56 succeeded and the previous position followed a quarter-unit move through scene slot 5. No source appeared. SceneSlots.SetGlobalWind only resolves the scene. SeedWind requires the original constructor and there is no manager for SyncTuning.

Carry forward only §4.41 in alloy-host/AlloyWind.Bridge.cs. The current upstream class is already partial. Bind the actual world and pinned clock after renderer startup, initialize the pair with CX Fill, supply the active area vector and angles and release them with CX Revoke. The host supplies world steps only for the matching scene. Leave CX detection, gusts, noise, sampling, frame handling, hooks and Rust intact. No changes to existing vendor files or the standalone bundle.

### 79. Share the CX area weather receiver on v0.18.6

Reverified pushed b0f827e31d09c7bf46ad4ca830a191b89216afec with CX ef934e47d51302cce24274d30ec64511d674efce. The preceding eight installed worlds recorded Weather.Install standing down for the missing AreaSetWeather symbol. That left the weather service off before the first area. OnSetWeather returns without an original function. OnLoadArea invokes the original load chain and cancels placement in its absence. No input-only bridge can deliver a real game function or preserve those callbacks by resetting the private off flag.

Apply only existing section 4 permission 16 for #38, required by #20. Keep standalone access in managed/Alloy/Pass/Weather.Area.Bridge.cs on the separate branch. Require no original hook recipients before sending the real tileset and placement through CX's unchanged handlers. Weather.cs selects standalone inputs only for the missing game hook registration. Both paths retain InstallDraw, InstallStorm and ArmWetStep. Share the existing reset and density handling in BeginAreaWeather and ReceiveWeather, including the upstream resets for storms and foot dust. Preserve the original callbacks and their return values. The updated NWNAnalog startup uses the pass registry directly. No changes to shader code, weather classification, wetness, placement decisions, storm logic, original-game inputs or Rust.

### 80. Share CX foot contact with the standalone pose owner on v0.18.6

Verified the push of 83ed6316ec915c3044271cce66d443eebee60271 with bundle e79f1cdc22a8ded81b76f51dd0d584590750a1be before carrying forward permission 17. The existing pose input delivered five landings per installed Curst run in eight separate worlds. Weather.WetStep still rejected C2DAGetCExoStringEntry. Weather.Footstep dereferences an original CNWCObject and StepSound requires game tables and sound pointers. Calling the accessible StepDown in isolation loses eligibility, cover, timing and sound selection. A project-only partial would have to repeat those decisions.

Use only the separate branch's Weather.WetStep.cs to share the existing weather and dust gates, cover read, visibility check, timed contact, sound selection, variant pick and successful sound count with the original path. NWNAnalog's alloy-host/WeatherFootstep.Bridge.cs supplies a live CX body, its transform and alpha, the game facts, and a synchronous sound receiver. Preserve the ordinary sound request when CX leaves sound to the game. Do not arm original-game symbols, forge a creature pointer or change weather classification, track timing, animation, pose or audio playback rules. Weather.Feet uses the current shell directly. No carry-forward of the old synthetic rig key. Separately verify per-foot terrain and custom surface rows before crediting the updated entry.

### 81. Supply the surface under each planted foot on v0.18.6

Self-approved the two standalone input sites for #20 after verifying project 985945bdfe800fd2f9a88a2bc2118a1cc057050f and matching CX 5a965e111ab1ea415bbd991dc2dc27e5fa9bc044. The existing call already supplied the actor's material. The installed inlet gave different materials at different coordinates. The original SurfaceAt always returns that center material without an original area and armed game hooks. The client cannot anticipate the positions CX computes inside OwnFeet or FootDown. Four visits also confirmed the stock numeric lookup on row 3 gave None while CX classified the installed snow definition as Snow when tested as a custom replacement. Supplying an original C2DA pointer or fabricating an area is not an option.

Only the two missing reads in Weather.Tracks.cs on the separate branch may use the current contact's actual terrain query and loaded surface entries. Use the project-owned WeatherGround.Bridge.cs and WeatherFootstep.Bridge.cs to lend them during the synchronous contact only, including failure cleanup. Keep weather and material precedence, geometry, footprint decisions, textures, sounds and Rust unchanged. Keep the original game hooks and the unmodified upstream checkout. Use NWNAnalog's physical WOK query and the active ordered Label, Name and Sound cells. A second parser using printed numeric labels disagrees with gameplay for custom rows. Keep the original CX classifier. The versioned native client binding must reject incompatible hosts.

### 82. Supply the existing world frame clock to the v0.18.6 emitter service

Confirmed project f2aeb8f9ed959a94404c752c8b77b86974480a90 and matching CX 49f180ad824a8c57041ac8f66f57fb99df836caf before carrying forward the approved emitter clock and teardown (§4, existing exception 3). The installed plc_i05 published five emitters in each of four submitted worlds. FrameDelta already had the game delta of 0.016 seconds. EmitterSim.Install still reported DeltaT missing. Its original-game camera, animation and renderer lookups do not supply this independent pointer. DbDrawView calls StepDb, which exits before reading any part without its own active clock.

Use the project-owned EmitterClock.Bridge.cs to lend the same pinned seconds only during a simulating world PrePresent. Verify scene, clock, owner and release, and use CX Reset before retirement. No second clock or simulation driver. Leave the original service, step, pool, shaders and both CX checkouts intact. This access does not authorize any change to Particles.Install.

### 83. Limit original particle helper requirements to their original source on v0.18.6

Self-approved only the particle installation condition under #41 after pushing and confirming c228bb222cfc8863e5f6e4c440d7d0a53b92f4cd with CX 49f180ad824a8c57041ac8f66f57fb99df836caf. The project clock bridge alone gave four working simulations with 54, 23, 23 and 23 live particles sampled and zero GPU groups. The sealed pass registry calls Particles.Install directly. It latches the pass off when the original game's texture binder, four emitter helpers or AurTex are absent. All five helpers are used only by this startup test. The sole Enroll caller supplies real database parts. A partial cannot supply an original-game texture manager or replace an init-only installer. Clearing the resolution latch later would bypass CX's refusal.

Use the existing WorldSource.UsesGlShim in the standalone branch's Particles.Install condition. The standalone database and native clock have already passed WorldSource.Attach. Retain the unmodified original-game requirements and all existing setup, configuration, resolution latch, enrollment, grouping, shader, drawing and lifetime decisions. No direct modification of the release checkout.

### 84. Require the original beam primitive table only with its original source on v0.18.6

Self-approved only the Beams.Install startup condition under #41 after publishing and verifying project cab5c1b0309732dee50571f89b83bbefe3da8c5f with CX a7ebe45a3201773f0603e271bddd1169a2b283cf. All four installed ruin checks supplied the authored shaft, its native recipe range and sun while the existing user setting was enabled. Install disabled the pass for the missing original-game primitive table. That table has no other reader in Beams. EnrollDb consumes native parts and StageVk uses the arena ranges. No backend input or separate partial can provide the original executable address or change the init-only pass installer. Faking the table or clearing the refusal flag would violate ownership.

Use the existing WorldSource.UsesGlShim in the separate branch's Beams.Install condition. Keep the original game's requirement, all symbol reads, settings, enrollment, direction, alpha, shader and Vulkan paths unchanged. Leave the pristine release untouched. The stock daylight value alone cannot verify changing light at night or during transitions.

### 85. Supply the CX day/night service with standalone area data on v0.18.6

Self-approved after pushing and verifying project 18a41c0537ba98814505e0c7937ee365ef7ca15d with CX 7db3eb27db7cfa9c8f1e09b92da20cf28b596f45. The real startup call rejected the missing original executable. The unbound beam pass returned daylight 0.05 even though CX's own steady night projection is zero. Calling only DayNightMachine.Advance would force the owned policy. The individual exposed blending methods do not return the light role picked in seed. It cannot be inferred from the resulting direction because moon and sun can be identical. Repeating the midpoint rule, changing the policy in NWNAnalog or fabricating area pointers is prohibited.

On the separate CX branch expose the existing Rust seed and return its existing night choice. Add the day/night service's native standalone bridge module declaration to reach the private check_owned policy. Limit the bridge to accepting real area readings, lending per-area memory, invoking the existing seed, check_owned and advance and returning their results. Keep math, rules, normal startup and original game callbacks unchanged. No shader or pristine release changes.

### 86. Bind the CX projection result during a standalone area presentation on v0.18.6

Self-approved only the projection input after publishing and verifying 61851561ab85321b8585ffd0b644485f10139076 with CX b01d486cdc01ecfb5f895b2235a1ee6e5c10d104. The service now returns the correct projection including zero at night. The unbound real StageVk still reads daylight 0.05. Its sole input is Beams._alpha, normally an original executable global. FrameHoist.Night and the area light records cannot carry this value. Neither a synthetic game global nor a host alpha calculation is acceptable.

Use a separate NWNAnalog BeamProjection.Bridge.cs partial to lend only the scene's actual CX projection value to that field for the duration of PrePresent. Reject conflicting owners and always clear it on unwind. Keep the original beam enable rules, signed dusk handling, uniform staging, shaders, and original executable startup unchanged. No CX source edits.

### 87. Receive the standalone area at the normal CX fog read on v0.18.6

Self-approved after pushing and verifying project cc9d122c6a54c442f31d9ae206d157fa5861fd6f with CX b01d486cdc01ecfb5f895b2235a1ee6e5c10d104. The installed area supplied fog amount 15. All 376 observed world views used the scene shell with amount 0. Supplying the public Building.Hoist before publication also lost the value in 333 observed views before a separate particle check stopped the trial. FrameHoist.Fold overwrites the record from SceneInputs.CurrentArea, which needs the original application and module pointers. Neither FrameHoist nor RenderSnapshot has a partial or a callback before the per-view loop. The existing Fold subscriber runs after FoldFog and ReachFog and the latter can only extend a projection. Do not fabricate a game area or repeat those operations.

Permit one standalone-only call after the absent-area reset in managed/Alloy/Db/FrameHoist.cs on the separate branch. Keep the native frame-scoped input and release in managed/Alloy/Db/StandaloneArea.Bridge.cs. Accept only the actual current world and its area facts and let CX read its own SkyEngine.World output for exteriors. Keep existing game startup, original area reads, sky calculations, fog selection, camera calculations and shaders unchanged. Remove the late project write on this build.

### 88. Feed the native automatic lightning tint on v0.18.6

Self-approved only after pushing and verifying aec1b1beeb0695860af98079b2d234f138fca214 with matching CX dc88db2008f46b25b1e8fc809006fe502c952a14. CX decoded an isolated green panel with mean (0, 1, 0.1254902). Its normal reset notification and three subsequent submitted world frames left automatic lightning at default in rain with chance 80. Weather.InstallStorm could not chain the original area update or acquire the original table reader. A project partial can reach RefreshStormColorGameThread but cannot supply the CNWCArea pointer it directly reads or the original rule, C2DA and string function pointers. Driving inspection and selection helpers separately would repeat CX decisions. Do not fabricate those pointers.

Permit only extraction of the managed body of OnStormAreaUpdate in Weather.Storm.cs, the area and ModelLightning reads in Weather.StormColor.cs and the associated standalone reset in Weather.Area.Bridge.cs on the separate branch. Keep real scene validation, the synchronous loan of area facts and physical weather cells and watcher release in Weather.Storm.Bridge.cs. Use CX’s existing enable gates, row, model and texture acquisition, precedence, palette, dirty flags and publication. Preserve the original game, explicit color, native storm scheduling and shaders. This does not grant a thunder callback or any other service changes.

### 89. Supply the live area thunder output on v0.18.6

Self-approved only after pushing and verifying a2ac11e595f297f0be78d74e4734639182465fdc with matching CX 860e871369fe6881611e4f286f55a84726c06bc9. In two installed Vulkan catalogs all eight requested audible bolts queued a future event and the next area update drained each one without a listener. The stock service needs both the original ThunderFn and the ambient sound object read directly through a CNWCArea pointer. The existing standalone bridge explicitly rejects those functions and has no such pointer. A project callback by itself cannot reach the dispatch. Reading the queue to play it independently would duplicate CX’s scheduler.

Permit only a synchronous area output supplied through Weather.Storm.Bridge.cs and used for availability, ambient pointer access and dispatch in the separate branch’s Weather.Storm.cs. Keep the original game path, time, queue, enable checks, epochs, choice of thunder, strike and lighting code intact. NWNAnalog owns the area sound device and installed audio resources. Supply no original-game handles and retain no callback inside CX.

### 90. Carry forward the named preview model factory input on v0.18.6

Verified project 5188a8edbf11cf8ff674c934464b4af6cf7dcc32 and matching CX 4e6d02d420de7c3616175608dae9dd162e320526 before carrying forward just the existing #56 named-model approval. In six isolated GUI scenes the registered CX factory loaded the character and its attached lights. EngineFn.NewAurObject was null on every visit. The unmodified NuiModelTarget.NewModel unconditionally calls it after checking the original ResLocate catalog. The generated function pointer has no external setter. A project-only bridge has no way to give this non-partial type the real inputs. Manually preparing the name and calling NewCAurObject would skip NewModel.

Permit only the optional registered factory argument to NewModel and selection of the existing ObjectFns.ResourcePresent input and factory on the separate standalone branch. Keep CX’s name preparation, absence handling, object construction and original startup. The project binds only the actual factory and checks returned model lifetime in NuiModelFactory.Bridge.cs. No approval for other targets, item rules, preview policies, service lifecycle or VFX changes.

### 91. Carry forward the named model viewport input on v0.18.6

The pre-change push a77bcd640edc6512cb4c2c378c5d82ad144fe6dd and matching CX 7d80334a9a5514732f17c036915b1170a1b20927 were verified. In both installed catalog controls CX read plc_x0_jar and measured its mesh. NuiModelDoll.Init failed on the missing AppManager, GuiViewportCtor and GuiViewportGetCamera were null and Show returned 0 at 0x0. The approved NewModel input alone cannot reach the draw. Show in NuiModelView refuses a non-game session. BuildModel unconditionally enters the original allocator and CGuiViewport constructor. Destroy dereferences the game application even for a raw model. A separate file cannot supply these private call sites or replace the non-partial doll. Setting Ready or writing slot fields from the client would bypass the original lifecycle.

Carry forward only the #56 named model view approval for this #41 dependency. Supply the real mounted model, scene, camera, scene submission, installed mesh, session and area lifetime through separate bridge files. Allow only the readiness test for owned views, named input at BuildDoll and MeasuredBox, submission after Orbit, refusal before unavailable game-only target access and the mounted input and release in NuiModelDoll on the separate standalone branch. Keep Frame, Serve, parsing, fitting, pose, lighting, texture jobs, renderer and original game unchanged in behavior. Withhold the full capability. No creature, item, gear, effect, native window image, pointer, original checkout or shader changes under this approval.

### 92. Bind the native window style layout on v0.18.6

Verified pre-change push 6b69b3edef25a7b0427e3a6471a5d73ca294f18e with matching CX 823c1a54105595600af57808ccfc7973de8d0c12. Self-approved the necessary Rust layout input for the existing #56 recorder scope. Two installed #41 preview runs queued the real lit texture through nk_image. Original NuiFlush.Install requires the absent nk_sdl_render. The existing native layout input in ParticleLayout reaches only managed fields. The unchanged Rust exports construct NkOffs from the executable table. The window list offset there is 0x6720, beyond our entire 0x4938-byte context. The checked NWNAnalog DLL returns 0x4908. Four other offsets differ, as does NK_WINDOW_HIDDEN (0x2000 vs 0x4000). Passing a live pointer into the incompatible walk is unsafe. The private window style state retains snapshots after finish. An external file alone cannot supply the hidden bit at apply, restore the proper offsets at finish or release that state.

Carry only the actual context identity, five differing offsets, sizes, hidden flag and matching release through separate window bridge files. Keep the remaining fields checked against the native queue. Allow module declarations in the two Rust window files, attachment to window style state and selection of those inputs at apply and finish. Preserve the original game, layout registry, styling, time, fades, snapshot and drawing rules. No change to the C# recorder, widget hooks, image ownership, document policy or capability announcement under this exception.

### 93. Connect the native window recorder on v0.18.6

Verified the pre-change push 61bf6210656e4092b2118f5b566c3b6f06784a9d and matching standalone 952f72ec1bfdf1fbcdedf5dca8346bac5c9bc303. Self-approved carrying forward only the recorder portion of the existing #56 native window exception for #41. Both installed contexts queued a real image and passed Rust opacity, fade and lifetime checks. In both, the untouched NuiFlush.Install still rejected the missing nk_sdl_render hook and reported unarmed. No native layer or command was recorded. The only entry calls the original refresh and GL cache functions. Prepare, conversion, layout and clearing are private in a non-partial type. Changing the backend alone cannot enter them. Reimplementing the queue walk, writing private fields from outside the owner or supplying fake callbacks would violate the goal.

Allow a partial declaration on the separate standalone branch and shared method boundaries for the existing buffer setup, window style subscription, recording and finish. A recorder without an original hook must fail explicitly on conversion or layer refusal. Supply only NWNAnalog's real context and lifetime, convert and clear functions, null texture, commands, actual window dimensions and clock. Keep standalone registration, release, input guards and counters in the project bridge. Keep CX conversion, growth, drawing, layering, load gate, Rust style logic, shaders and original game behavior. No widget service, document, image owner, input routing or new capability under this approval.

### 94. Bind the server window document to v0.18.6 CX

Verified project push 9857d4f0ca06e4b371241839600ff66367a737e3 and matching standalone bundle 123a591eb2f07068a6937f51e817eee64fd860d8 before this exception. Self-approved carrying forward only the existing #56 CxWindows document access for the #41 model window dependency. Both installed catalogs passed the server model fixture to unchanged CxWindows.Init and CxTranslate.Translate. Rust returned the two correct model settings with no refusal. NuiCxArmed stayed false and neither policy was held. The original init requires JsonWindow constructor and update hooks, C++ JSON and a bind deque. Its registration stores a callback before rejecting the hooks. Depending on that failed startup cannot provide a working lifetime. CxTranslate alone has no window ownership, update or release. The actual OnPolicySet callback is private on a non-partial type. Direct client calls to ServerPolicy would bypass the existing window service.

Allow a partial declaration for the existing managed callback and Rust module declarations on the separate branch. Share the existing Rust admission, tick, bind ingestion, event fields and release with the real window context, serial, server ID and JSON, ordered updates, registration and refusal callbacks. Keep standalone access in dedicated project and Rust bridge files. Preserve the original hook path and CX gates, policy ownership, expiry, refusal and headless behavior. No fabricated game pointers, rendering changes, widget image lifetime or blanket server UI capability claim.

### 95. Bind individual named model images to their actual windows

Verified project fe6923028056f43282d76502bbf2a9b81d8e20c6 and matching standalone c406d409fcd7e49a248d801d64be3ba737bf4fe3 before this exception. Self-approved only the existing #56 standalone named image lifetime for the #41 lighting preview. Both installed sessions recognized @model:jar but original Prepare returned false. Loaded needs a genuine C++ shared image and Alive dereferences the original control block. The card Show method shared one key and kept the texture after the window and context closed. That is correct for cards. It cannot supply independent widget lifetimes. A bridge alone cannot add a context to the sealed ViewData or let Serve use CX's existing texture jobs for a window without reading game pointers or imposing the card timeout.

Allow the separate branch to expose the window owner on ViewData, share native image admission and use the existing texture creation path in Serve for that owner. Keep access, lifetime and invalidation in a separate project bridge. On release CX drops the slot immediately. A transparent stand-in job for a retired slot otherwise calls ViewOf with no owner and selects slot zero. Carry forward only the existing standalone queued image identity check before that upload. Keep the original C++ path, stock card lifecycle, texture allocation, renderer, camera, lighting and shaders. No new artwork provider, creature, effect, item, pointer or capability claim.

### 96. Connect model stand-in artwork on v0.18.6

Verified project push 8a427940015dfccc3785dfdf872d62904b2890f8 and matching standalone ad8735d3b8eab2bdb3e56b36b6fa3abc485e98e9 before this exception. Self-approved carrying forward only the existing #56 model stand-in approval for the #41 model window. Both installed catalogs resolved po_crimprpht_h as a 256 by 512 type 10 TGA and validated the server's 256 by 400 crop. Both original raster symbols and Prepare were unavailable. The real window still had no pending pixels and no texture after three submissions. TexLoad.Winner already uses the attached catalog. The raw branch of NuiItemIcons.AddPlain calls missing game raster functions. ModelImage writes an unallocated game resref even after a DDS read. A bridge alone cannot supply that input or bypass the unsafe write. The hook-only Prepare owns the sizing code. Serve associates a texture only after a model builds. ViewStandin returns no success and a texture ID can outlive the pixels it identified.

Limit the separate-branch changes to sharing ordinary layer ingestion and preparation, selecting real catalog input for the absent game raster, avoiding the game-only synthetic resource output, assigning the window texture before a model exists, and reporting when the existing upload succeeded or a later model pass replaced it. Keep all separable access in dedicated bridges. Reuse CX's original format selection, decoding, layer blending, crop, sizing, texture jobs, slot mapping, Rust GUI pass and shaders. No new render path, model selection, creature, item or capability changes.

### 97. Connect the native item-image input and resource lookup on v0.18.6

Self-approved the existing #56 disclosed item image scope for #41 after verifying project 7b7900706f5452d20ab0e9aa6deb44a54dfa39fc and separate CX 1b6d0df8726c453dea593b48c077431fdf24c265. In both installed catalogs the NWNAnalog-only item callback returned the installed sword identity. CX parsed the 64 by 64 helm and had its master palette. IconFrames.Read still returned an unknown frame because ResLocate.Attach required the original resource manager. The original AppManager and GetGameObject, image hooks, and layered raster and palette symbol checks all failed. Calling RadialIcons.Item directly would dereference an absent application manager. A project-only partial can own the actual catalog and result lifetime but cannot supply the private, pointer-only inputs inside Prepare, FromIcon, Composite, AddPlt and IconFrames. Supplying layers or allocating a texture in the client cannot activate those decisions.

Limit changes on the separate branch to recognizing a mounted catalog in the frame reader, sharing the existing item preparation with the disclosed source, reading the real names, cells, kind and palette rows in place of unavailable pointer fields, and letting the same PLT path read the attached catalog and master. Keep the source fields and PLT byte access in separate bridge files. Use CX's own admission, unknown-item transparency, frame scan, cropping, layer order, palette lookup, Rust composition and emission, names and texture ownership. No game pointers, copied renderer or layer rules, new look or model behavior, or changes to the pinned checkout, original startup, Rust or shaders. Verify the original absence and real window pixels with both catalogs.

### 98. Bind an admitted actor to the existing standalone player viewport on v0.18.6

Self-approved the prior #56 disclosed creature source scope for #41 after verifying project 7d3948392c7f13d178a4771142fc7c7adb548e7b and matching standalone a1bd3e404b690c633d279c509588cd3851ea6063. The project-only lookup returned the exact active actor in each installed catalog. CX parsed player while the world pose service was using c_curst from appearance row 16. Both windows refused the target, with zero attempted opens. AppManager, GetGameObject and NwcCreatureSetAppearance were individually unavailable. NamedInputs rejects the source. Relaxing it alone would send Resolve to the unconditional pointer dereference in NuiModelDoll.App. Serve requires a nonzero game pointer and BuildDoll, MeasuredBox and HeadAxis assume a CNWCCreature. A partial declaration alone cannot feed those in-method reads.

On the separate branch limit the exception to standalone source access at those boundaries and release, reusing the existing viewport, body table, equipped idle and head. Keep separable bindings in bridge files. Check identity before returning an image and in each frame, including withdrawal without a policy change. Keep original parsing, scene ownership, animation, fitting, camera, lighting, drawing and refusal paths. No generated creature pointers, replacement object IDs, wear overrides, copied effects, modelview announcement, shaders, original executable changes or edits to the pristine checkout. Verify the actual window and world lifetimes. Live disclosed object and modular outfit verification remain required.

### 99. Supply refreshed effect samples to the v0.18.6 visual transform

Self-approved this narrow carry-forward for #41 and #56 after verifying project ffe12501a99b8ebc02d4dd509751accbfb6320df and matching standalone c02fe8c232febee6afcb5e3d143f32e28a5d8c67. The project-only trial reached the real client curve reader and Gob slot 28 on six installed fx_light_clr objects. All 640 bytes survived, but VisualXform.Adjust returned identity instead of scale 2.2, yaw 90 and height 1.5. LerpFloatRefresh, LerpFloatLerped and YawPitchRoll were all absent. The ObjectBridge delegates alone cannot feed the independent orientation, scale and animation-speed getters. In this release Adjust also samples the original executable directly before calling Rust. The only upstream registration for the three visual callbacks is inline in the original game seam installer, which requires game hooks and controls whether Alloy starts. Copying those callbacks would duplicate the adjusted scale rule.

Limit the separate branch to VisualXform.Bridge.cs for the exact live shell reader, withdrawal and CX BehaviorMath rotation, the partial declaration and sample sites in VisualXform, the shell argument in the adjusted orientation getter and sharing the unchanged visual callback registration in SeamService. Only the existing standalone effect owners, including the preview and its live source, can bind. Preserve the stock Rust visual adjustment, scale sanitization and animation, lighting, executable path, shaders and pristine pin. Do not supply an adjusted pose or matrix or add effect decisions in the client. Require withdrawal before shell retirement. Keep the unbound control, verify the attached model in both installed trials and leave the networked effect checks open.

### 100. Supply real appearance rows to the v0.18.6 lit model window

Self-approved the existing #56 appearance input scope for #41 after verifying project 5a5286d745ad01d4b09876c8d40a6f3e8ac6a392 and standalone b16426c8843fec7d1ed61cc5a7e16b33530c368a. Both installed trials bound the project-only NuiAppearance.Bridge.cs table, parsed 15100 rows and found c_curst at row 16. CX's original Rules path returned -1 and the standalone window refused app:16 with zero opens. Enabling the target alone leads to BuildFromInfo, which requires the original game application, allocator and creature registration. The normal guard accepts an unknown table count. A partial declaration cannot feed those reads, redirect the original game allocation or provide the missing row inside MeasuredBox.

On the separate standalone branch allow just the appearance window input gate, current row count and cell reads in NuiModelTarget, and the appearance source, mounted opening and release sites of NuiModelView. Keep separable inputs and lifetimes in named bridge files. Reject a missing standalone count and release a replaced table's view even if the policy did not change. Preserve the actual app: target and CX parser, row guard, framing, camera, animation, lighting and drawing. No fabricated actor, row conversion, copied render decision, wear or effects extension, announcement, shader change or edit to the original game or pristine pin. The installed trials do not establish live modular outfit or network coverage.

### 101. Reuse the v0.18.6 object factory's skinned mesh query

Reapply approved startup exception 2 for #41 after verifying project 8304676d7c229c35857f772d3349d1ce734cc07a and matching bundle d902248a4e786bd7a443552470e98b500c2a6b6b. Both installed sessions used the project bridge and the actual factory with a robe containing one skinned mesh and a rigid jar. After binding bounds and the light queries both objects still had a refusal on creation. Gob slot 79 reported zero for both. ObjectFns calls NoteSkinned before handing over the object. The only assignment of the query in this release is an inline anonymous function inside SeamService.Initialize. Calling Initialize would require the game scene hooks and turn off standalone Alloy on refusal. The previous standalone RegisterSkinnedMeshQuery method does not exist upstream. A separate project bridge alone would have to reproduce the mesh test.

On the separate standalone branch extract just that unchanged assignment into the existing approved registration entry and have the original initializer call it at the same site. Keep the standalone call in NWNAnalog's SceneLifetime.Bridge.cs before factory admission for the client and the installed trial. No new query logic, manual object flags, skin solver, lighting, shaders, changes to the pristine source or changes to original game behavior. Verify both installed objects through the public slot and check release.

### 102. Supply installed item appearances to the v0.18.6 lit window

Reapply the approved #56 standalone item appearance access only after verifying project fff358de2441817b5dce1bb4c121c05c63e84017 and matching bundle a13c91d675a2764f64f02942f5d2ffa1d0892592. Both installed sessions bound the project ILookInput on the actual window. CX's Rust parser, the installed base item row, CX's ItemModels and the registered factory resolved and loaded all three sword parts. The original ItemLoadModel was absent and NewItemModel returned zero. The standalone guard refused the target back to window 3 before a single input read or model admission. A project bridge alone cannot supply the private LoadModel, rules, CNWBaseItem and CNWCItem addresses, or pass installed pieces to MeasuredBox. Mounting just a named model would omit two pieces and skip CX's item framing.

Limit access to literal item:@look requests, the installed base row and table bounds, catalog presence, real dropped-item parts and their lifetime. Keep window binding in NWNAnalog's NuiItemModel.Bridge.cs. Share the input declarations through the separate standalone item bridge. Allow only the input parameter through NewItemModel, WearItem, MintLookForModel and its two existing checks and the mounted sources at the view's admission and bounds call sites. Preserve the Rust parser, equip-slot cloak check, model names, bounds union, upright framing, lights, shaders and original game behavior. No hex object access, outfit overrides, capability announcement or pristine source changes.

### 103. Supply the disclosed item identity to the v0.18.6 lit window

Reapply only the approved #56 disclosed item model access after verifying project 8492c8ef0d7fbbada66831bd92679d5ce0e8567d and matching standalone d75c1f911af92a5c05e0a197b064829c86b0ea6b. In both installed trials the window's Known lookup returned the exact published nw_wswls001 appearance, and CX found its three installed models. The same document requested item:2a. It received the unbound refusal and no image after three submissions. The model made zero item reads and zero opens. The live item bridge cannot enter WearItem's original RadialIcons.Item lookup or MintCopy's CNWCItem dereferences. Turning it into a literal would lose the lifetime of that particular item and duplicate the copy.

Permit the separate standalone branch's WearItem to pass the ID it already parses to the current disclosure lookup on the model load. Let MintCopy accept the live base row, gender, model words and colors and use the very same validation and mounted item path as the literal. Keep identity and withdrawal on NWNAnalog's window and session bridges. Check the same admission before exposing or refreshing an image and permit a later admission without a policy change. No extra item visibility, outfits, changes to original game access, lighting, shaders, private state overrides or pristine edits.

### 104. Supply player and disclosed creature hand inputs to the v0.18.6 lit preview

Carry forward only the approved #56 hand override access after verifying project 82bae2ff48311948e9e338a77121f61d13ddb8f4 and matching standalone 9e5d6185ea86428a89bb81c79d2f92f16d38d3c5. Both installed sessions supplied the player's active window with the showcase sword. The Rust parser and the installed slot mask selected the right hand. NamedInputs refused wear, the image became unavailable, and NwcCreatureEquip was absent. Supplying a catalog or opening another independent item viewport cannot connect Gear.Plan to the model load, or Sync to the preview. Plan reads game item pointers directly, Sync calls the game's Put, and Serve only syncs nonzero game creatures after building the doll.

Limit access to passing the validated model, slot mask and real item identity through the existing item bridge, selection and release in NuiModelGear, and one mounted sync before building in NuiModelView. Keep separable state, input and lifetime in named bridge files. Use existing CX parsing, slot priority, refusal, retry and sync. Redress only the preview on change and withdraw obsolete images immediately. No appearance-row wear, body gear, effects, live equipment changes, new capability announcement, shader, original-game or upstream edits.

### 105. Admit row-only hand inputs to the existing v0.18.6 preview

Reapply the hand portion of the approved #56 appearance-row access after verifying f81d4009544eb519eea10ba605979ede1b4391a8 with matching standalone a10d1e4ec0a432f36b4633267edc08253ce1fc4d. In both installed sessions the active appearance table, real attachment producer and OpenBlank callback were available. The same sword that worked on the player received a wear refusal on app:179. NamedInputs allows only targets following a creature. A row has no actor. Giving it an actor would change the server's choice.

Admit row wear in NuiModelView.Bridge.cs. Change only the existing standalone hand call condition in Serve to let the project bridge guard a row after a failed build or lost table. BindCreature's false result stops only creature targets. Serve otherwise reaches pointer-based Plan before it checks BuildFailed, including after the input has been released. Keeping a dummy item or a failed view's callbacks alive is not an alternative. Use the same Plan, Sync, lifetime and actual window, table and model inputs as the admitted creature. Preserve all CX lighting, framing and animation, row checks, other target kinds and original game behavior. No new body gear, VFX, advertised capability or world identity.

### 106. Supply the validated helmet to the v0.18.6 mounted preview

Carry forward only the #56 head-slot access after verifying project a2c96139013096fedb7c31b79a5c4d67674e3c77 and matching standalone 4e1027b662bc106fd7f76f8f9bc09fbe836b1481. Both installed Vulkan sessions found the modular root, idle and head socket, the base item head mask and the six-color helm_001. Even with the actual attachment producer available the window received a body equipment refusal and no head. NuiModelGear.Plan rejects standalone body gear before its HeadSlot branch. SetHelm then requires a registered CNWCItem. The project cannot supply that pointer or select the helmet itself.

On the separate branch let the existing standalone input retain the validated helmet selected by Plan and compare its disclosed identity with the existing body key. Refuse a helmet without geometry. Use the actual mounted view instead of registering an original-game item. Pass the result and CX's existing dirty state to the admitted creature or installed row. Keep CX slot priority, validation, retry, framing, lighting and lifetime. No live equipment change, invented ID, armor, cloak, effects, capability announcement, shader or original game edit.

### 107. Read validated chest fields for the standalone v0.18.6 mounted preview

After verifying project f1e58a170d401706245558956e3c9b064fab2c7b with unchanged standalone bundle b4a45c1e62cd8d7b1a2f4d1197ae77a9123cd1d8, carry only the #56 chest input to the separate branch. The project connected both mounted sources to the existing Dressing output. Both installed Vulkan sessions prepared 18 pieces from nw_aarcl001 with all 19 model words and six colors. With the real inventory identity and slot mask, NuiModelGear.Plan still refused the chest before its ChestSlot block and mounted no armor. The block reads a CNWCItem that does not exist here. A separate caller cannot reach that read or the winning token without selecting the outfit itself.

In Plan allow just this slot to read the validated wearable fields from the existing HandInput bridge. Compare the selected disclosed owner with the body key so a reused ID retires its prior copy. Clear the standalone dressing on final release. Keep CX's item validation, slot selection, per-part color parsing, retry, lights, posing, framing and drawing. No changes to cloak or effects, original executable behavior, live gear, server authority, capability announcements, shaders or upstream checkout.

### 108. Connect the v0.18.6 mounted cloak slot to the validated wearable

After verifying project 74d6b53145db3fafa99958661f0b66c8f5b11f7e with matching standalone b1a3591980358a28c5f70ebb58665244dd2922be, carry forward only standalone #56 cloak input access. In both installed Vulkan sessions the project accepted cloak-only dressing and the native appearance producer found x2_it_mcloak001 row 3 with six colors and pmh0_cloak_002. With the disclosed identity, the window still reported a body equipment refusal and zero cloak mounts. NuiModelGear.Plan rejects standalone CloakSlot before the original game item and table reads. A project bridge alone cannot reach that branch, choose the winning item or provide a CNWCItem.

On the separate branch supply the same validated row, actual cloak table count and colors to the existing Plan check and dressing. Track the winning owner's identity alongside the current body key and clear the dressing on final release. Keep the inputs and lifetime in the existing named standalone bridges wherever possible. Retain CX slot order, both validation checks, retry, light, animation and release. No gameplay equip, synthetic identity in the client, host selection, shader change, effects, announcement, original game behavior change or pristine source edit.

### 109. Supply the mounted scene for explicit model-view effects on v0.18.6

Self-approved only after verifying project a52851142af8c2b62f8adb97511d34589a8e0d3f on the published branch with standalone bundle 2d2e08310b67368beca6dd454df144e7bf46db75. For #41 with #56 both installed Vulkan runs supplied the actual visualeffects row count, a mounted app:16 and an effect-capable viewport via NWNAnalog's NuiAppearance.Bridge.cs and NuiEffectInputs.Bridge.cs. NamedInputs refused the four-row list before any addition. Even with the gate open, NuiModelVfx.Wear exits on a null original-game creature and depends on game-only transform, sound and add/clear calls. A separate partial cannot reach the inside of its loop. Invoking the receiver from the host would bypass CX's own list and row rules.

Allow standalone NuiModelView bridge access to the actual table count and current player, creature or appearance viewport's add and clear operations for explicit lists only. Narrow call sites in NuiModelView.cs may deliver changed lists and mute state after the current mount is known, including on a rebuild, so a replaced owner never receives new effects. NuiModelVfx.cs may take that receiver in its existing Wear loop at the original-game access points. Retain CX's parser, guard, order, refusal and lighting. No fabricated creature, mirror support, capability announcement, shader or original-game behavior change. Keep the release checkout pristine.

### 110. Connect the mounted player to the v0.18.6 effect mirror

Self-approved for #41 with #56 after verifying project cbd13f5d075da3c6564b2c63ef66a3fc170a86d0 and matching standalone bundle 4cb3a3043eaa9bf3025dd202f9f19c6a186362b4 on the published branch. Both Vulkan controls had the real ordered player effects 175, 243 and 153 including their physical attachments and transform declarations. NamedInputs rejected all with zero reads. Even with the gate open, Follow requires two original-game pointers. Read walks an engine list, and ObjectVisualTransformData.Fingerprint requires an original tree. The Rust plan accepts fingerprints only. Supplying a forged list or tree, computing a second fingerprint, or having the host replay a list would bypass CX. A separate partial cannot reach the body of the existing getter or the service's selection loop.

Permit only the current admitted actor's physical records and synchronous add/clear access through the standalone effect bridges. Connect the mounted lifecycle in NuiModelView and the existing Follow, Read and Wear sites in NuiModelVfx. Share the original VisualTransform.cs fingerprint body with a named bridge for count, scope and declared native lerps. Keep the original pointer path, filtering, part selection, maximum walk, transform comparison, duplicate rules, Rust plan, mute and release policy in CX. No changes to the pristine tree, shaders, server, transform playback or capability announcement. No mirror for a bare appearance.

### 111. Supply the current physical source for a retained CX mirror row

Self-approved only after verifying project b9f6405ae00f8d1f174268972a1a3797e1906435 with matching standalone 506aadb1ebbb050d4484615ed7b33214ee4d871c. Both #41 with #56 installed sessions on the unchanged branch reproduced the same result. A removed and readmitted 175 kept its row, node and transform. On the next replacement together with a new 153, the character detached 175 but the preview kept both attached. The original physical ID no longer existed. The project event sees raw records before selection and the existing CX add callback only runs on new effects. The selected indices exist solely inside Follow. Guessing the retained record in NWNAnalog or replaying Read and Plan there would duplicate CX decisions.

Permit only the standalone effect bridge to receive CX's actual worn ordinal on add and the corresponding selected source for rows CX retains. In NuiModelVfx.Wear pass the existing loop index. In Follow notify that bridge after the existing Rust plan, before returning unchanged or appending. Replace the stale ID event in the updated client. Keep the original equality, duplicate filtering, add and replay decisions, transforms, sound, server and shaders unchanged. No pristine source edit.

### 112. Supply the active language table to Native.Codepoint on v0.18.6

Carry forward only the approved 256-entry code page input for #41 with #39 after verifying project push 9f95d0b31b9dc44055cce1a231fb2ca99e7e920d with standalone 413a75b5521d1e3215ed175203152cc773fd6c33. Both installed document controls returned 128 for byte 128 with the real table specifying 8364. Native.Codepoint has no input other than the generated read-only EncodingSingleCharToUtf8 game export. A separate project reader cannot serve CX's own glyph and clipboard callers. No replacement engine symbol. In the isolated standalone branch only, permit one read at the start of Codepoint under NWNANALOG_STANDALONE. Keep binding and release in Native.Codepage.Bridge.cs and the real language producer in NWNAnalog. Preserve original startup, font baking, character set, Rust and shaders. EditSelect access is separate.

### 113. Reconnect the focused window document to v0.18.6 EditSelect

Carry forward the approved EditSelect focus, pointer, keyboard, modifier, backspace and clipboard access for #41 with #39. Verified the pre-change project push 81ab609042fdcccb29e5f7a4f24bae82ff85353f and matching standalone c259684c28107b55ec6f47fd93f0bf6fea4456b4. In both installed catalog trials, after the language connection, EditSelect.Install lacked original game hooks. Ctrl+A on a visible map_pin_text document left its anchor at -1. Active requires CGuiMan, a CGuiEdit and its vtable. The click body is private to a game hook, OnKey tests SDL constants, and Delete and Copy require game or SDL functions. Rust's range and word functions cannot supply those inputs. A separate bridge alone cannot reach those sites. On the separate standalone branch permit a partial declaration, a shared click entry, focus and key source reads and the two callbacks. Keep binding, validation and release separate in EditSelect.Bridge.cs. Use the actual window codes directly. Keep the user setting, normal game handlers, selection behavior, Rust functions, clipboard conversion and rendering intact. No fabricated pointers or clipboard injection.

### 114. Let the v0.18.6 single-line Rust classifier read the window's ten keys

Self-approved this single-line field input only after verifying project a2b9049efe1329349724b98b354e3f1b3faf7238 and standalone bundle 1b82b8cdba87f92615d91d26533ba2f9b9f72d25. Both installed trials passed the actual settings and debug key sets to TextInput.Key with CX modifier bits. Ctrl+A, Shift+Left and Backspace were all declined. The sole entry calls the Rust classifier with fixed SDL constants. The sealed class then calls process-wide clipboard delegates. No unchanged API or project bridge can provide a per-call key set and private clipboard without translating keys or duplicating the classifier. Keep the ten codes and per-field clipboard on the caller. On the isolated standalone branch permit only a shared action entry in TextInput.cs, key inputs to the existing text_key_classify in widgets.rs and the bridge module declarations. Keep access in named bridge files. Preserve the existing Rust rules and original SDL defaults, managed action body, original clipboard and multiline behavior. No general keyboard hook, settings row dispatch, spelling rules or shader change.

### 115. Supply the current window keys to the v0.18.6 CX settings editor

Carry forward the narrow #44 keyboard and keyboard-owner release access under the user's checkpoint rule. Self-approved only the necessary access for the new search field, existing row editor and service ownership. Project 045559a40df32ba62b70ef85d07c452e3b74cf95 was pushed and verified with the matching standalone 1f79e13328d61b66a6e88c652274cbee3d81cc42 bundle. In both installed menu sessions UiHost delivered real input but repeated Escape never closed the window. The public service has no raw window key input or teardown and its private static panel cannot be bound by a separate file alone. The Rust router compares SDL constants directly. Search checks three of those again and forwards the rest to an unbound field. Supplying SDL substitutes or reproducing the switch in the host would bypass native ownership.

Use project KnobPanel.Keys.Bridge.cs for the current owner, named key inputs, field and clipboard callbacks, access to the existing service and symmetric release. Allow only the partial declaration in KnobPanelService, key source call sites in KnobPanel.Edit and KnobPanel.Search, and registration and parameter access for settings_keys_bridge.rs in the standalone Rust modules. Keep the original dispatch, priorities, selection, actions, defaults and original-game startup. No changes to key capture, conflict policy, rendering, shaders or the pristine release.

### 116. Connect the v0.18.6 settings shortcut capture to the current window

Self-approved the necessary #44 input access only after pushing and verifying project c2005255d40f76003ebb0bacb713e887d525fe6e with standalone 4597e087636499498e430ea0035569851b9bd1ce. The stock waiting row remained open through both real Escape and F12 in both installed catalogs even with the editor and the window name callbacks bound. Rust key_capture_on_key and mod_bit_of compare fixed SDL codes. KeyNames has no provider for the current window, and the private row and service read SDL directly. A separate file cannot supply those inputs by itself. Replacing events, assigning knob values from the backend or duplicating the capture state machine would bypass CX.

Carry only input declarations, per-call key values, names, live modifier reads and lookup callbacks in named bridge files for KnobPanel, KeyNames and Rust capture. The standalone branch may parameterize the existing comparisons in cx_core ui knob_panel, connect the FFI beside its existing state sanitizer, and allow the scoped calls in KeyNames, KnobPanel.KeyRow and KnobPanelService for this owner. Keep the original parser, key priority, hold, release, mouse handling, choice, conflict and confirmation rules. No changes to other panels, game mapping, command execution, rendering, original startup or pristine sources. The world action lookup and actual frame draw require separate verification.

### 117. Admit the registered CX settings window to its v0.18.6 Vulkan recorder

Self-approved only the necessary #44 draw gate and existing submission observation after verifying pushed project a94a881281786411b3f36e5ca78705b2c0679867 and matching standalone 3c566ebc05ad45389ca60126faf8e30ade4daeec. With no draw changes, both installed menu catalogs presented real frames through SeamDraw, UiHost and GuiPass. The open service still emitted zero commands with zero changed center pixels. Its Shift capture stayed pending after release. KnobPanelService.Draw returns at NullGl.Active or Gl.Init. The former needs the original SDL window creation and import hooks. The latter logged unresolved SDL_GL_GetProcAddress. No public input, registration or project-only bridge can reach the rest of this private method. A host draw call or imitation of either flag would bypass ownership.

Allow one guarded entry in KnobPanelService.Draw on the separate branch. The project KnobPanel.Recorder.Bridge.cs may check the actual active GuiPass, Vulkan and TextRig recording for this window's own band and observe that band's submitted float count around the original call. Reset the observation on release. Preserve CX's surface transitions, held-key poll, layout, emission, layer order and original-game guard. No changes to skin lookups, application settings, shaders, GL flags or the pristine release.

### 118. Connect the v0.18.6 settings skins to the current CX texture catalog

Rechecked the approved standalone skin lookup and lifetime exception for #44 after verifying pushed project 9142ffdaa205a8bcadb01148d8b73a3d8a65392e and matching standalone 02dde1e6a7ef7af63e26375d6398a5f3b64bd201. Both installed menus asked for the native skin but CX reported all fourteen parts missing and submitted only text. Skin.Exists calls ResLocate.Attach, which needs the original game addresses. Skin.Begin calls TextRig.ResolveSized(string), which requires the original game's texture pointer. Both calls are private or statically bound inside a sealed class. A separate project file cannot supply either input on its own. The existing project overload already accepts real CX texture IDs.

Allow the separate standalone Skin.cs only the partial declaration and guarded access points for catalog presence, retirement on re-probe and the ID overload at Begin. Keep access and references in NWNAnalog's Skin.Catalog.Bridge.cs. Release before catalog retirement, including both the settings frame and the clipped rows. Preserve the original type list, Rust validation, policy, whole-skin refusal, native theme choice, layout, slicing, drawing and original-game path. No texture substitute, shader, opacity, GL hook or pristine source change.

### 119. Supply the current window key state to the native v0.18.6 settings peek

Self-approved only the missing #44 physical key input after verifying project 9bd95f6da902c6a0387c12862c7f383365658a88 and matching standalone f80b4c6cd4256e4a5a0992cfc2e9603addf7590a. With the upstream hold poll unchanged both installed settings windows entered peek but drew again on the first presentation. Godot's in-process F12 poll still read down. KnobPanelService.Draw statically passes an int to KpPeekHolds. Its sole native entry calls the original game's SDL keyboard and focus functions. No current callback can deliver the window state to it. Suppressing the draw in the client or emulating SDL would bypass CX.

Allow only the hold input at that call site on the separate branch and a standalone entry in the existing Rust input bridge calling the unchanged core peek_holds with the actual down bit. Keep the focused owner and C# binding in named NWNAnalog files. Deliver repeats through the existing CX PeekEats before the owner check, including in the pregame and spell window input paths. Preserve CX's chord parsing, start, hold, consumption, release and drawing decisions, original startup and the pristine tree. No event latch, global key logging or keyboard interception.

### 120. Connect the active spell catalog to v0.18.6 SpellbookNative

Carry forward only the approved #39 spell table access after verifying pushed project f2340b767b634a4811c023e15ca1a6d5cb77dd9e and matching standalone d9f632ce0febd7c33798f935e2b720c4d958d106. On entry and reentry in both installed sessions, the real producer returned 840 physical spell rows and 751 named spells. The unchanged GetSpellInfo resolved none. It is static on a non-partial class. After its cache check it reads only a CNWRules pointer from original-game startup. No API admits standalone rows. A separate bridge alone would have to forge a rules object, prefill the private cache or construct SpellInfo itself.

Limit the separate source branch to the read in SpellbookNative.GetSpellInfo and letting its existing ReadValidSubSpells loop take the raw child span. Keep the engine overload. Put the live table, physical fields including FeatID, ownership, replacement and release in NWNAnalog's SpellCatalog.Bridge.cs. Use CX's existing ClearCaches, icon decoding, names, fallback IDs, validation, sub-radial selection and cache. No original executable change, shader, fabricated pointer, private cache writes, spell selection, action, snapshot or window exception here.

### 121. Read the standalone player's actual class and target facts in v0.18.6

Carry forward the approved #39 SpellbookNative player, class, feat, known and prepared slot, use, rule and target inputs only. Verified project 9bc5d7c0862cdbe5c386c71ced74837796452a09 and matching standalone 78c302eec84c54bb3bb6c4bbd7e08191804f2f1f. In both installed sessions with a working spell catalog, the original FillSnapshot returned no player on entry or reentry. The four Chapter 1 server profiles had 122 prepared and 116 known entries. The only caller of private AggregateReadySpells is FillSnapshot. Its inputs are an output object and a target ID. A bridge alone cannot supply the hardwired player, stats, rules and target pointers. Prefilling its output would also be cleared at the start of the call. No game memory proxies, fabricated slots or alternate aggregation.

Use NWNAnalog SpellSnapshot.Bridge.cs for raw facts, scope validation and access to the current owner in SpellCatalog.Bridge.cs. Allow only the original-game data reads in SpellbookNative.FillSnapshot and its class name, spell level, domain, feat and target readers on the separate branch. Retain CX's own class and slot walks, signed costs, level and domain gates, target precedence, grouping and cache. No authority, actions, live extension or live catalog binding changes. Verify the stock build as well as the registered server characters, withdrawal and owner replacement. Spell UI startup and the pending live client binding are separate.

### 122. Admit and retire the v0.18.6 spellbook service with a live player

Use the explicit standalone SpellbookService lifecycle permission after verifying project 7a4412f5f203d5f18bceee163ae73fb2cb798b64 and matching bundle 5c790332a1b477622ccec39b933223daecd7e09d. With the published game, settings and Wizard admitted, Initialize stood down and ToggleSpellbook added no window on four real attempts. The original Attach requires original-game symbols. A project partial can call CreateWindows but cannot reach the service's initialization block, including the enabled, initial font and Quickcast settings decisions, without copying them or setting Ready itself. The original static readonly state includes the character, four windows, pooled snapshot and buff callbacks. Closing modals leaves the Quickcast window, snap sources and state alive. CommandRegistry has no removal API and refuses registration of the same name twice.

Keep admission, service state lifetime, cleanup, command registration lifetime and recording the typeface and size of each actual deferred request in the project SpellbookService.Bridge.cs. The separate service source may use those inputs at the original-game Attach check, state declaration, command registration and the two face request sites only. The original service runs its own initialization, callbacks, master and Quickcast settings, windows and drawing. Preserve the original executable and pristine source. This is confined to the service lifecycle. No live binding changes, alternate startup policy, shortcut or action exception, or claim of interactive completion.

### 123. Supply the spellbook with its actual standalone catalog images

Use the explicit standalone spell artwork approval after verifying project afcf7f9268cb3e06cba109d03075db88b0f4de1d with bundle 5055b0cfa4965d08a875b3a03e79c2a0b9864b54. With the real loading control released, Quickcast reached DrawIcons, ResolveTid and ResolveTexture and faulted at the original AurTextureGet call with 0xC0000005. Unclipped DrawIcon returns before lookup without that same function. The installed skin was also refused because its catalog was unbound. A project partial alone cannot supply a CAurTexture pointer or change the original private DrawIcons calls. TextRig already accepts real Vulkan names at DrawIconTid and DrawIconRegion. WindowTextures.Bridge.cs resolves them for a held registry ID. ServerWindowTextures requires a NUI document, which these windows do not own.

Bind the six real skins and hold plain icon references for the active player and catalog in a project SpellbookArtwork.Bridge.cs. Release them with that owner. Limit changes on the separate CX branch to the six name-based texture inputs in SpellbookService.cs, using those names to supply the same TextRig routines with the actual ID for unclipped and clipped icons. This keeps unrelated windows out of the spellbook lifetime and leaves TextRig itself unchanged. Preserve CX clipping, UVs, drag state, layout, rendering, skins and all original-game calls. No live client binding, input or action edits.

### 124. Supply physical keys to the standalone spellbook and spell wheel

Use the explicit spell window input approval after verifying project 5f27ae5436b9758b9de7ef244c1e94efeed06940 with matching standalone bundle 7ad21b95cde2faaeb8daddb58489814b16ad2900. With unchanged CX windows and the actual keys published by cx_spellbook.gd, the popup drew and paged with the mouse, but Tab, F2 and Escape were refused. The book search accepted a pointer click and UTF-8 text. Its keyboard owner consumed Backspace, Enter, keypad Enter and Escape without changing the text or releasing focus. Reproduced on four installed visits. UiHost already owns the keyboard walk, so replacing dispatch or substituting SDL key numbers would bypass it or translate events. The two original Key methods compare SDL constants internally and select the original-game TextInput overload. A project partial cannot supply those private comparisons or field arguments alone.

Keep window facts, key and text admission, owner lifetime and the existing ITextInputKeys callbacks in the project SpellbookWindow.Bridge.cs. Only the keyboard comparisons and three editor calls in SpellbookWindow.Key and SpellRadialWindow.Key may take these inputs on the separate standalone branch. Use the existing TextInput window overload and CX Rust field classifier. Preserve physical events, UiHost, focus and movement rules, page cycling, editor behavior, spell actions, original game and pristine checkout. This does not change the live spell-table binding, chord parser, quickbar, modal stack, buff bindings or game actions.

### 125. Deliver the standalone spell examination request

Use the explicitly approved spell examine callback after verifying project 38b93573ae114380ec905e74157ec6d17159dc35 with matching standalone 1bb4b93f89744697a3f92a30b332938da00cadcb. The original v0.18.6 context action closed the actual menu for installed spell 37 with zero requests on all four visits. The active player had a bound Examine callback. The leaf handler calls SpellbookNative.ExamineSpell directly and the original method requires an original-game operator new, CSpellInfoPanel constructor and modal activation. A project partial cannot supply this private engine state. Rebinding a book callback would miss Quickcast, child and radial menu calls. A second menu handler would duplicate the selection.

Allow one standalone call at that original examine output in SpellbookNative.cs on the separate branch. Keep the owner check, callback, admission and lifetime in NWNAnalog spell bridge files. Preserve the actual spell argument, CX selection, original game, clean release and server authority. This does not cover context key handling, live table bindings, a replacement examine panel, casts or other actions.

### 126. Supply the standalone spell context menu with three physical window keys

Use the approved spell menu input scope and the pre-change rule after verifying project ed722a0306a799ff7e5d1e87bbc76ffb4547f45f with matching standalone bundle 2adfd54d52367d7dfab7ffad4d0a87034ee6f13d. All four installed wizard visits accepted the pointer and delivered the correct Examine request. The same visible popup ignored both physical Enter keys, and TakesKey refused the physical Escape code. The prior release's parameterized calls are gone. v0.18.6 compares the three SDL constants inside Rust cascade_takes_key and C# CascadeMenu.Key. DispatchCtxKey also compares the SDL Escape during a drag. A partial alone cannot feed the fixed comparisons. Converting events to SDL or deciding which keys to consume in the project would bypass CX's Rust predicate, numeric shortcuts or movement policy.

Only for this input, let the separate branch pass three native codes to the existing Rust predicate, keeping the original wrapper, signature and contract. Add the standalone FFI bridge and its module declaration. Let the original CascadeMenu admission, row drag and Key switch and SpellbookService drag cancellation use the corresponding codes. Keep per-instance binding in the project CascadeMenu.Bridge.cs with only the spell service supplying it. Preserve original SDL callers and self-checks, UiHost ordering, modifiers, movement, numeric shortcuts, action selection, rendering and server authority. No other window input, live spell-table change, original-game behavior change or pristine edit.

### 127. Connect the two original spell cast outputs to the active standalone player

Carry forward only the approved direct spell cast and cursor callbacks after verified project 56c322ef3c29f3394d303e614b4295b3f89aae33 with matching bundle cd7b8960399b1b335915d36ab13f7a31fe334259. With both callbacks supplied to the installed Wizard on all four visits, the original context paths for Ray of Frost produced neither a direct cast nor a cursor with self, an actual Chapter 1 door or no object. SpellbookNative.CastSpell checks private symbol readiness and the two output functions require an original creature or an allocated CGuiSpellActionTarget. A separate partial cannot supply those calls. Selecting an action before CX or forcing readiness flags would bypass its own dispatcher or call invalid pointers.

Only on the separate branch let SpellbookNative read paired standalone output availability, check the current spell service snapshot and use the two active outputs in DirectCast and ActivateNativeTargetCursor. Keep receiver validation and lifetime in project SpellbookCast.Bridge.cs. Reject both together if either is unavailable. Otherwise the original game can choose an unintended direct action when no cursor exists. Retain CX metamagic checks, targeting, Rust classification, packing, spontaneous flag and original game handling unchanged. Do not enable abilities, feat calls or automatic buff control, implement target policy, touch the live bindings, emit live requests from tests or change server authority. Keep the pristine source untouched.

### 128. Connect preparation requests for the current standalone spellbook

Carry forward just the approved prepare and unprepare callbacks after verifying project a89e67570e537b35845043a2be06cd79cf6b5f75 and matching standalone 3b1a221c2387214b571de93e2a93b3c3a9ab4b36. On both installed catalogs at entry and reentry the project callback pair alone received nothing from Forget, a known spell click after withdrawal or applying the real 34-entry saved loadout. The stock non-partial SpellbookNative requires the original GetNWCMessage, SendSpellMemorize and SendSpellUnmemorize symbols. Its private readiness gate also prevents planning. Rebinding window actions would miss context Forget and the native loadout planner. Simulating a game message or computing slot operations externally is forbidden.

Limit the separate CX branch to SpellbookNative.MemReady, the two native request exits and gating ApplyMemLoadout on the current session, snapshot and class. Keep receiver ownership, paired availability and release in the project spell bridges. Preserve CX metamagic validation, slot choice, storage, Rust planning, operation counts, the original-game paths and server authorization. Verify the actual requests and server state separately from the planned operation count. No edits to the live extension or spell table bindings, no messages to a running server, and no changes to the pristine source.

### 129. Supply the active area audio device to CX UI sound

The old spell callback produced zero requests with both settings enabled and all four WAVs installed on all four visits. Verified the pre-change project 39f4e0d2f4ef93f78a75ad78dc69ded78a641e78 with matching f8ad0eb933dcd4be5d7eb06e611342e853759902. The approved spell sound callback now reaches the shared UI service. Its managed Sink replaces the Rust call for every window and is only a self-check. The public Rust entry accepts only a resref. The private play_ui_sound_with route queries original ExoResMan and PlayGuiSound and can deliver generated PCM only through the original OpenAL buffer hook. The existing SoundHostCallbacks cannot provide these. Never simulate an OpenAL function, use Sink in the client or choose which sounds to play in the project.

Self-approve only the standalone UI sound catalog and device connection required by #39. Keep its native attachment, release, thread and lifetime checks in a separate Rust ui_output_bridge.rs and NWNAnalog bridge files. Limit existing Rust source changes on the separate branch to declaring the module and giving sound.rs the actual WAV storage kind, raw output and genuine mono sample output capability and destination. Preserve CX classification, synthesis, cache, content override, settings and shutdown decisions. Leave original-game and managed CX code untouched. Reuse the existing area audio owner and server catalog. No changes to spell-table bindings, Steam Audio algorithms, positions, shaders or game authority. Test installed sounds, loose override, settings and release on the isolated audio driver.

### 130. Supply the current stock button hit and assignment to the v0.18.6 spell drop

The user approved standalone spell window input and quickbar action callbacks. Verified 2c3993d204325b4e926f19da0fd27b9a7a2861a9 with unchanged faef69e9ee72c274e35dc6706f6ec0b612b29f01. On four installed wizard drags the shared CX scene query hit stock slots 1 and 25. QuickbarNative.SlotAtScreen instead returned -1, consulted the supplied pick zero times and emitted nothing. Its modal, coverage and stock lookups read original game functions. Its only AssignSpell path requires original quick button setters, pointers and sender. A partial class cannot provide those calls or override these existing methods. Calling RouteQuickbarDrop or invoking the callbacks ourselves would bypass CX.

Keep the access in the existing project SpellbookWindow.Bridge.cs with the current window and spell player. Allow only the standalone branches at the two QuickbarNative input and output sites on the separate update branch. Supply the current modal and NUI coverage, the real stock button hit and the packed assignment callback. Use CX's own covered SlotAt overload for its custom bar. Leave window order, Rust routing, secondary spell menus, packing, both CX sound calls and original-game behavior untouched. No edits to the pending live spell-table bindings. Verify the stock route and rejection and release in isolation. The custom bar requires its actual service startup before live verification.

### 131. Supply item properties and native spell columns for the v0.18.6 custom quickbar

The user separately authorized the standalone item-spell inputs. Project c479116a34104fa4bd191e84ccd8729d309c9734 and bundle a17f256e141819ac9f2e581ad4baf15281c7077b were pushed and verified before this change. QuickbarSpell.Bridge.cs and the project producers supplied real server properties, spell indices and child spans. In both installed catalogs on entry and reentry the actual cleric had four server items but the original Panel was absent. Even direct access from a test partial returned empty from the private ItemSpellIcon on both enchanted items. The original methods only accept game pointers. A partial alone cannot supply values at the CNWCItem, CNWSpellArray and C2DA reads. A substitute game object, host icon selection or copy of the older implementation is disallowed.

On the separate update branch only, allow QuickbarNative.ItemSpellIcon, TryReadCastSpellProp and SpellIconResRef to borrow the current QuickbarSpell.Bridge.cs inputs when supplied. The physical SpellIndex column replaces only the original C2DA pointer access. Do not invent a table address or retain references to released rows. Keep the original pointer cache for the original game. Preserve CX's item checks, Rust unpacking and suppression, child selection, decoding and button cache. No changes to generated views, live spellbook table bindings, quickbar layout, shaders or original startup. Verify restored items, the installed blueprints, rejected inputs, replacement and release.

### 132. Return the #41 and #27 area clock read and held time to v0.18.6 CX

Self-approved under the user's checkpoint rule after verifying published project 7e5804c576159107ad92b2468208349cc8546bdd and matching bundle 039c28739dc9fcc14f45810987edf38ac79f4469. Without the host-prepared phase and normalized time, the installed Chapter 1 quarter-dusk reading fell to steady night in all eight controls. The existing bridge accepts only a completed DayNightReading. The public progress function rebases a fraction. It cannot read seconds. Only the private on_update_day_night_cycle callback reads transition length and elapsed time and writes held seconds, via pointers that do not exist here. A project-only call or a standalone file alone would require repeating those expressions or inventing game pointers.

Keep the raw input entry and tests in day_night/standalone_bridge.rs on the separate update branch. Allow only extracting the original time read and held-time write expressions into shared private functions in cx_host's day_night.rs. Keep the original lazy module reads. Use phase_from_flags, phase_to_u8, seed, check_owned and advance unchanged. NWNAnalog supplies the active game clock, area flags and palette data and consumes the held seconds. Remove host phase selection and normalized progress from the updated build and the script multiplication on its output. Preserve the pinned release, the retained build, original startup, lighting algorithms, shaders and server authority.

### 133. Supply held CX texture IDs to the #39 custom quickbar in v0.18.6

Within the approved standalone icon access and lifetime scope, after verifying published project 4f83c1e9e40ceb207e062ced82547039d07dcf40 and matching bundle 3fef060ce4600584a0fc9b30abe72a364a89e5c2. The project-only QuickbarArtwork.Bridge.cs acquired the installed cleric icons in TexRegistry. All 16 calls through QuickbarService.DrawSquareIcon still recorded nothing. TextRig.DrawIcon(string) requires the original game's texture function and AurTex before it looks up any name. There is no standalone reader on that call. The existing TextRig.DrawIconTid produced the correct icon, texture and bounds in the same recorder. A separate file cannot change overload selection in this private static caller.

Allow only the DrawSquareIcon call in managed/Services/Quickbar/QuickbarService.Cx.cs on the separate update branch to use TextRig.DrawIconTid with the button or drag's current CX texture ID in standalone mode. The project bridge owns the references for the live view. CX retains selection, layout, texture management, recording and drawing. Keep the original game call, TextRig, icon geometry, foreground item path, shaders and pristine sources intact.

### 134. Activate the v0.18.6 #39 quickbar service with the live window and button records

Within the approved standalone quickbar lifecycle, window key and slot inputs, after verifying published project 75234a3a7fd2e4450ec60746ce2035e7724b9736 and matching bundle f9dc934a6ca4c7477c573abd67219a87b5e70a9a. In a separate profile process, Initialize stopped after registering the snap source. Both reposition symbols were absent, the button hooks failed independently and no models callback or windows existed. In populated areas QuickbarNative.Read returned the default value even for the restored cleric buttons. A separate partial could call NewWindow but would have to reconstruct InitCx, the mover registrations and the tick. It cannot supply a QuickSlot to the existing Read calls. A manufactured panel would violate the ownership rule.

Keep the input object, view changes, slot access, startup checks and cleanup in project-owned QuickbarInput.Bridge.cs and QuickbarService.Bridge.cs. On the separate update branch allow only standalone entry at the original hook gates in QuickbarService.Initialize and InitCx, retaining the chord consumer for cleanup, requiring a live view for the custom bar, using the window's key lookup for active row parsing, and letting QuickbarNative.Read take the current real button. Keep the original registration order, model scheduling, layout, drawing, key parsing, Rust decisions, original game startup and pinned tree intact. This does not authorize substitutes for the missing Rust viewport, pointer input or item artwork.

### 135. Connect physical quickbar shortcuts and binding to v0.18.6 CX for #39

Within the approved standalone quickbar input and activation scope after verifying published project d8942e09cb07c246507b4824891b0b8b5bc9edf4 and matching bundle b51c77f7a76d1272a93780103b4f9ab121ece736. On four installed visits the unmodified chord matched the actual slot, but QuickbarNative.Press returned at the missing game button pointer. ChordGateClear stayed open while unfocused, typing or modal. Binding consumed the physical Escape without leaving the mode. A project-only caller cannot supply a button to Press, replace the SDL constants, names and pointer in the private BindKey callback or give the two-argument gate the four environment facts read from game state. Sending an imitation SDL key, inventing a game pointer or matching the shortcut again in our host is prohibited.

Keep the window event, active button access and callback in QuickbarKeys.Bridge.cs and QuickbarInput.Bridge.cs. On the separate update branch allow only a standalone input and output at QuickbarNative.Press, standalone key facts and pointer reads in QuickbarService.BindKey and a module declaration for quickbar_keys_bridge.rs exposing the existing Rust arbiter with all six inputs. Preserve UiHost dispatch, Chords, QuickbarCanPress, binding decisions and persistence, sound, original-game paths, pristine release and server authority. Pointer actions, drag and swaps remain separate.

### 136. Preserve the current window key reader for v0.18.6 #39 quickbar conflicts

Self-approved under the checkpoint rule after verifying project a3b73d8964cde2bb6a9253cf92089c20576f9b77 and matching bundle 8b0225b17cddbfc56a3bfbeb3e9fa6408ec3cc71. On four installed visits the active bar matched physical F2 while the registered quickbar text row itself returned false for that same code. The first KeyHolder probe used Peek, which correctly ignores gameplay bindings because it has settings scope. That probe alone could not prove a missing warning. Check the gameplay scope with Quickcast and retain Peek as a negative control. KeyHolder forwards that reader only for single-key rows. QuickbarKnobs supplies a two-argument text-row callback that hardcodes KeyNames.Code. Changing the project input alone cannot reach the closed call to QuickbarKeys.Holds. A replacement conflict search, a global current player or a forced callback overwrite would bypass the original service or mix settings and gameplay lifetimes.

Allow only two standalone call sites on the separate update branch. Register the original QuickbarKeys.Holds with a typed key reader at QuickbarKnobs and supply KeyHolder's current key lookup for that registered text row in KnobGroup. Keep the per-call access in the project QuickbarKeys.Bridge.cs. The ordinary two-argument callback continues to use the original key reader, including server policy checks. Keep conflict ordering, modifier rules, confirmation, scope, server restrictions and the original game intact.

### 137. Supply the physical window to CX's Rust quickbar viewport read for #41 and #39

Self-approved under the checkpoint rule after verifying published project 71a7c871fba12ac3c62f04112e783c648ef04ea1 and matching bundle 5e45faad09e5882e53a7ca4fb4e32630ab5bf498. With the backend already supplying real screen dimensions, installed visits and reentries reached TextRig at 640 by 360. RustHost.QuickbarRefreshViewport returned zero on each axis. The API has output pointers only. WindowSnap.Sync calls it before QuickbarService.Tick and while no bar is active. The only other native writer is a game panel reposition hook. No backend-only size change can populate CGuiMan without impersonating that engine. Writing snap values from the client would bypass Rust.

Use WindowSurface.cs and a separate QuickbarViewport.Bridge.cs to publish the physical client extent with GuiPass and withdraw it with the window. On the separate CX branch allow only the viewport_bridge module declaration and its input read in hud/quickbar.rs when the original symbol is absent. The native module accepts a dimension pair only for the selected standalone records and retains no window pointer. Leave the original game poll, changed and dirty flags, grid, scale, alignment and layout logic intact. This exception does not change stock bar presence or pointer handling.

### 138. Leave no stock snap target after a standalone quickbar withdraws in #39

Self-approved after verifying remote project 839405b0ed1373aff0a0056dca34af99bfcc97b5 and matching bundle d2a7344e076d423a2498c76c3e25f32b97597c92 under the checkpoint rule. After connecting the actual 640 by 360 screen, QuickbarService.SnapRectOut and QuickbarService.WriteSnapRects both reported a stock bar at (-80, 324, 800, 36) with no active panel. This happened both before a view and after a further present following withdrawal. The view windows, press and models inputs were already withdrawn. Removing a snap registration cannot cover HudPanelDraw.Room, which invokes WriteSnapRects directly. Clearing the Rust screen would break the live WindowSnap grid used by the other windows. There is no panel input in the stock query.

In the separate standalone branch allow only StockSnapRectOut to read the existing QuickbarInput.Active view lifetime before reporting a panel. Keep the real window input available until window teardown. No changes to the stock geometry, scale, grid, custom bar layout, original game, or Rust policy.

### 139. Read the active quickbar pointer, modifiers and tooltip source in #39

Self-approved only for the previously authorized pointer, modifier, coverage and tooltip inputs after verifying project f2b823677698b0c67ab80c3c4bfd678c0b544025 and matching bundle 189f56a608f83b0a3307a8a05e596a620a13dbb5. On all four installed visits Shift plus Ctrl, Ctrl and neither all returned plain. The assigned spell never requested its name. The bar still took hits while covered or unfocused and QuickbarNative.EngineDragging missed the active external drag. The window and QuickbarInput.Bridge.cs have the actual values. The explicit SlotAt overload cannot supply the state polled in DrawBar. Dispatching events does not change SDL or supply an original CGuiQuickButton or CGuiMan.

Keep the original window hit delegate and use its public binding in QuickbarService.Bridge.cs to supply focus, modal, GUI and NUI coverage through the CX window. Allow only the separate standalone branch to source HeldSet and DrawBar from the active view in QuickbarService.Cx.cs, plus the text and external drag flag reads in QuickbarNative.cs. Preserve CX modifier priority, layout, layer order, hover cache, decoding and drawing. No changes to SDL, original hooks, slot swaps or server actions.

### 140. Connect standalone slot drag inputs and the native quickbar move request in #39

Self-approved in the previous quickbar input and rearrangement scope after verifying project 79480fb5bb6b21c8936c0c8b06f1b9323a72e67e and matching bundle 900110de33c3c8ed0d3ee14136e805699b4f5c94. Both installed catalogs on entry and reentry accepted the spell and neighbor hits. A real held pointer across frames failed to capture or draw a shortcut and no move arrived. A direct call to QuickbarNative.Swap also failed. SwapReady requires the original setters, TypeOf requires a CGuiQuickButton, and swap_slots_with reads and writes the original CPanelQuickBar. No stand-alone game panel exists. ApplySnapshot depends on that panel too and excludes command macros. DrawSlotDrag reads SDL independently of DrawBar. The only CX slot-drag hit entry is an UnmanagedCallersOnly callback. The previous client repeated its hit decision. Calling it across an unmanaged boundary from a managed window query would let managed failures escape that boundary.

On the separate branch allow QuickbarNative to read active slots and callback availability and use the existing Rust-backed Movable checks before sending a single swap to the server-owned buttons. Share the existing hit body between its native callback and the managed query. Allow DrawSlotDrag to use the same pointer input as DrawBar. QuickbarInput.Bridge.cs and QuickbarService.Bridge.cs retain the input lifetime. No changes to TrackSlotDrag, button policy, icon drawing, the original panel transaction or the server protocol.

### 141. Connect item-cell and icon source reads for the custom quickbar in #39

Self-approved under the existing quickbar, standalone icon access and lifetime scope after verifying project 51c0445ca2c7b590542dd68966eb2209b6e7eb08 and matching bundle 3a60b7ff1762f8ad144c6bae9ae354db25b6302b. Before any change to CX, the installed cleric supplied a real paired button and two enchanted shortcuts on both visits in both Vulkan sessions. PlayerItemIcons and ItemArtwork held all ten resident textures. The original button loop drew both spell backgrounds but zero item layers, returned none of the four cell dimensions and saw none of the three rotation flags. QuickbarNative.ItemCells asks the original application and rules table. RadialIcons.CanRotate and the cell-aware Draw require the original object manager and a CGuiIcon. A separate file cannot reach these reads. DrawGuiIcon also requires that pointer and the private layer and palette scratch. A replacement drawer, fabricated pointers or forcing the ready flag would bypass CX.

Allow only the standalone cell, rotation and item artwork inputs at those three sites on the separate CX branch. Share the existing DrawGuiIcon cell drawing body with the held layer IDs and CX IconFrames.Of result. Bind those source fields, including palette rows and texture lifetime, in NWNAnalog ItemArtwork.Bridge.cs. Do not change the original game inputs, button decisions, layout, pairing, frame detection, rotation, layer drawing, shaders or Rust rules. Unverified armor selection, other windows and lifetimes remain separate checks.

### 142. Supply the #39 armor candidates to the native v0.18.6 radial layer walk

Self-approved under the user checkpoint rule after verifying published project 9e39369a76066d519422e026cadb490761b73637 and matching bundle 2e2b97bcf1c400b58a5ad951ff6a19acb1d2bc2e. On the installed nw_aarcl001 item the eager standalone registry rejected the entire icon on the genuinely absent ipm_belt000. With early acquisition and filtering removed, the same five candidate names and palette blocks reached the live item record, yet the separate bridge alone left zero held pairs and zero of four armor layers drawn after four Vulkan presentations. IconFrames can measure the frame and NuiItemIcons can composite a window image. Neither returns a live layer set. The radial walk takes original CGuiIcon and CArmorIcon pointers, then invokes the original texture finder. The existing Rust predicate does not perform the walk. Replicating the loop, manufacturing pointers or preselecting valid layers in our host would defeat the handoff.

Allow only the existing standalone item record as an armor source inside RadialIcons on the separate update branch. Bind the received names and schemes to the original walk and omit the original-engine texture lookup for that source. Keep CX CxPlt, Pair, the compacted row index, loading and default rules, drawing, Rust and original-game reads intact. The project bridge releases the existing cache on last owner departure. No new cache, replacement artwork, pristine source or retained renderer changes.

### 143. Let the #39 radial row builder read its standalone menu source on v0.18.6

Self-approved under the existing item action and child menu input scope after verifying project d1547337b53e6a99e0dc5c5fea2f73dcd48a6c54 with bundle 756d17abcb29e65784a6e71000a678a4ca7f9606. The real installed item creator and both children reached the gameplay callback on four visits. Original startup refused the missing ActivateInternal export. With the project bridge and typed action lifetimes in place, compiling the two actual RadialTree.BuildItems calls still failed with CS1503 for the root and child because it only accepts an original CRadialMenu address. Passing an invented pointer or building our own CascadeItem array would bypass CX.

Allow only the standalone parameter type on RadialTree.BuildItems in the separate update branch. RadialTree.Bridge.cs in NWNAnalog exposes each original slot and its real action and child callbacks, retaining child identity until withdrawal. Keep the original reader available for genuine engine calls via its actual pointer. Preserve the entire CX row-building body, slot order, labels, counts, original startup and pinned tree. This does not authorize altering navigation, layout, drawing, pin policy or activation rules.

### 144. Admit the #39 radial service to the standalone host lifetime on v0.18.6

Self-approved under the original menu lifecycle scope after verifying project bf49da3e3be89ca50239ac252a899fcd38f0513c and matching bundle 37bc46e4386689f4633c93c7dd991b07e7e4c154. In both real Vulkan sessions RadialService.Initialize stopped on missing CRadialMenu.ActivateInternal. The real item actions and BuildItems now work but the unchanged startup still leaves zero menu windows and zero service callbacks. NewWindow alone only constructs a window. Duplicating its assignment and post-present registration in a partial would bypass the rest of Initialize, including the shared theme provider, initialization checks and service ordering.

Allow only standalone registration lifetime access at RadialService.Initialize on the separate update branch. For a bound standalone host, omit original symbol, layout, original tree/thread hooks and allow the existing post-present registration to survive a window detach and reattach. Use the same NewWindow and FrameRegistry registration as the original. Supply and release the session owner, window and retained resources in the project RadialService.Bridge.cs. Do not change the pristine tree, the original game path, frame ordering, menu policy or navigation. Opening, drawing and activating a supplied tree remain separate work.

### 145. Keep the #39 native menu owner through the v0.18.6 cascade

Self-approved under the item and general menu input and lifetime scope after verifying project f223472ede6a198a284bcfaff07deedca80bfe02 and matching bundle 3d110908469f55f8e213f81c3902f19c6a4349f2. The project-only RadialService.Bridge.cs build failed at OpenCascade with CS1503, RadialMenuRef cannot convert to nint. The unchanged level array, hoist tag and HeaderItem retain or dereference original game pointers. Entering at OpenRows would skip ItemsFor, pin resolution and CX open behavior. Escape and outside presses close CascadeMenu before the service checks its original held pointer, so a standalone tree would survive dismissal.

Allow only typed menu access in RadialService, RadialRowTag and RadialIcons.HeaderItem on the separate update branch. Supply actual root identity, kind, target, item name, screen point and viewport, retain the same source to leaf invocation and release it with the root. Keep the owner, key inputs, skin and cleanup in the project bridge. Preserve original pointer semantics and CX layout, promotion, pin rules, input, Rust invoke bracket, drawing and action decisions. Artwork resolution, trade data and self actions are separate checks.

### 146. Preserve #39 menu handler identity for CX pins and self actions on v0.18.6

Under the approved menu and SelfActions scope, verified project 88ce7cd54b1fb283d94cb8c6e910b3788641f550 and matching bundle 174e04d3e8a5e711665d6a0a9a9855ca9bc0650f. The project-only test passed the installed Chapter 1 player, all five actual creature commands and their activation callback to the standalone input. On every row CX had an empty FnToken, no KeyOf result and Ready false. The upstream slot cannot carry an action name. RadialPins only recognizes function addresses, and SelfActions requires original-game menu constructors, an actor pointer and callback addresses. The bridge cannot fabricate those, and supplying saved pins alone would bypass CX validation.

Self-approve only the RadialSlot and SelfActions partial declarations and standalone input reads in RadialPins and SelfActions on the separate branch. Keep handler names and player lifetime in the project bridges. Let CX use its existing Table, pin matching, Rust parameter check, serialization, Resolve and Fire with those inputs. Only activation entries have an entry name. Keep original-game symbol handling, allowed handlers, server authority and menu policy intact. Artwork lifetime and gameplay delivery still need independent verification.

### 147. Supply the store facts and handler identity for item menu promotion on v0.18.6

Self-approved under the checkpoint rule after verifying published project 9d3bec1f476cdf653c6b6ed05e2b95e805a41133 with matching CX bundle 5750f975cf22641b84a3fe17c7e98fa2e19094a6. The project-only MenuOnly run supplied real buy and sell entries from the installed shop, backpack and equipment. Even after a fresh merchant admission, FindTradeSlot returned -1, StoreIsOpen returned false and the equipped item was missed. No input in these original Rust exports accepts an open store record, creature slots or named callback. A managed bridge alone would need to invent a function address, decide which items count as worn or move the row outside CX.

Allow only the three input sites in standalone RadialService, the Rust store module declaration and shared store, worn-item and handler queries needed to accept those native facts. Use separate MenuTradeInput.Bridge.cs and menu_bridge.rs files. Preserve the original game queries. Keep the real equipment masks and the item's reported equipment slot separate so CX decides the hidden helmet case. No stored pointers, global menu flags, inferred action from a slot or label, changes to promotion, pin priority, trade execution or server authority.

### 148. Supply the v0.18.6 non-cell menu title and named row icon inputs for #41 with #39

Self-approved after verifying project d416c0b81a076fc9a5444678a297cfd9a3260e57 and standalone CX 6ceabe07614f6e4f56932235f844c2a604f1ba32. MenuOnly on the installed merchant and player gear reported header=False and named=False. The real icon records include the cloak, wand, armor and helm. Registering them cannot satisfy the original RadialIcons.Init hook or TextRig.DrawIcon's game texture gate. The installed quickbar control also demonstrated the missing original-game lookup with resident images. LevelPainter is private, takes no texture resolver and directly calls those routines. The connected Draw with cell dimensions applies SnapToCells and a different crop and cannot be used for the title. A bridge alone cannot connect either lookup.

Allow only the separate branch LevelPainter named texture input to TextRig.DrawIconTid and the non-cell RadialIcons.Draw layer, frame and diagnostic kind reads, sharing the existing standalone cell layer input via ItemArtwork.Bridge.cs. MenuArtwork.Bridge.cs on the project holds the actual requested names for the root lifetime. Keep disclosed inventory ownership of the title. Preserve CX icon framing, layer composition, palettes, geometry, skin, pins, menu actions, shaders and original-game operation. No global TextRig changes or fabricated pointers. No claim of graphics verification from the headless control.

### 149. Expose the existing Rust worn-slot input to the #39 inventory on v0.18.6

Self-approved only after verifying project a1d6aca189201217e7d0fbe4f5bf1fe33828565b and matching standalone bundle d400330947fa4e53e4c1e4045873a86a3a1e16cf. The installed Chapter 1 control supplied the original equipment boxes and all eighteen private creature slots to InventoryNative.WornIds. It returned the same helmet before and after NetworkWorld applied the unequip receipt. The original Rust inventory calls settle_worn_head before resolve_worn_ids but its exported managed entry accepts no item slot. The original fill requires a game application, player and item pointer. The standalone store export returns one membership bit, not the settled slots. Converting that bit back to a slot change would move the decision into the client.

Extend only the separate standalone store/menu_bridge.rs file to expose that same settled creature array to inventory, with checked count and disclosure. Borrow a private copy of the actual slots. Keep both CX rules, raw equipment boxes and server authority intact. NWNAnalog supplies the item slot only when disclosed. No edits to an upstream file, inventory window, classifier, original startup or shader.

### 150. Supply the #39 inventory repository to the v0.18.6 backpack reader

Self-approved only after the main push of 308104c098b45e58b0d71b27a31247e01b3023fa with matching bundle fd3514138e8769a0690f878748833bea7bf15367 was verified. The installed player had two repository items and seven equipped. Calling InventoryNative.TrackBagAdd for each real bag ID left BagSeq unchanged and Fill returned no items. That entry only clears barter tracking. The only recorder is inside on_add_item, which requires a game panel and box. The exported fill accepts only output buffers and exits before its item loop without the original application and creature. The managed InventoryNative is non-partial with private FromRust and scratch buffers. A project bridge alone cannot lend the original reader any of these inputs. Rebuilding a grid from the exported individual helpers or porting the old managed repository would duplicate the Rust owner.

Allow just this backpack data connection on the separate branch. Share the existing add, equip counter, barter membership, page arrival and prune operations, item facts and backpack fill in inventory.rs with inventory/inventory_bridge.rs. Supply one real CX repository per disclosed owner, release it with the view, and remove withdrawn membership before numeric ID reuse. The bridge borrows the live rows, property types, equipment, gold and weight for the call. Add a reader overload to InventoryNative.Fill so original and standalone calls share the one managed result consumer. Keep CX decisions, stock hooks and defaults, original-game startup and shaders intact. Missing character label inputs stay absent. No panel or UI startup change is covered here.

### 151. Start the #39 inventory service with a standalone player and the actual backpack stream

Self-approved after verifying origin/main 69092c58a915ab8cf64295d81ee12ca1d4c96c69 and matching v0.18.6 bundle 82e8e3f69f2cd77c0a90646aeccd7eacc17cf059. In the installed test, InventoryService.Initialize with the real host hooks created no window or frame callback. InventoryNative.Attach requires original-game symbols and nine panel hooks. A separate InventoryService.NewWindow(view) received all nine clicks, but it has no service registration. Draw, SyncKeyboard, OnAction and AskBag use the private static service view. The detached callback never reached that view or the server policy. Direct calls to the unbound reader returned zero of two items. The original non-partial InventoryNative sends Status and SelectPanel only to the missing game message object. Neither a separate window nor more server rows can connect these operations.

Allow this service lifetime and backpack connection only. On the separate branch, let the real Initialize accept the standalone service owner instead of requiring the hook set. Keep the one process frame registration across restarts. Allow the standalone inventory and gold prompt instances to be replaced on withdrawal because Hide retains the model, search text and host window. Give InventoryNative access to the admitted owner, the already connected CX repository, and status and page callbacks. Keep registration, visibility, AskBag, layout, input, page choices, action policy, draw and the original game path in CX. Keep the separable binding, view admission and release in NWNAnalog bridge files. No invented panels, alternate renderer, original checkout or shader changes. This does not approve a new item action, container, targeting or tooltip implementation.

### 152. Connect #39 inventory right clicks to the native item menu in v0.18.6

Self-approved after verifying origin/main ee5e188c49fe7d7f16bbc964f428edf80e487279 and its matching standalone bundle d2534b498b1f6a3036edd108bb3f182a1fb3218f. With only NWNAnalog supplying the item callback, the installed service accepted nine right clicks on each of three admissions. None reached that callback. InventoryService.OnAction already performs the policy check, supplies any loot override and marks the action pending. InventoryNative.Radial can only call InvActivateRadial. Its Rust target activate_radial returns at item_ptr without the original application, before selecting flags. The exposed player_wears_from helper alone cannot choose those flags. Intercepting the press or replacing the action would bypass CX, and deciding ground, equipped or possessed in our backend would duplicate its rule.

Allow just the existing Invoke path to use the actual item membership, resolved creature slots and inventory menu callback. Share the original Rust flag expression between activate_radial and inventory/inventory_bridge.rs. Connect InventoryNative.Radial at the original game call and retain the existing OpenAt lifetime. Keep the view and callback binding in NWNAnalog. Preserve OnAction, overrides, policy, original game activation, shaders and server authority. No additional item commands, item presentation or picking changes.

### 153. Release the exact withdrawn inventory gesture on v0.18.6

The user approved cancellation only for the item whose membership ended. Reverified origin/main c416f7cefd297b2c4087404ac173029345e570e1 and the matching bundle 285220d78947c29ab5ae97a235dd54fbbf57848b before carrying that access forward. With the installed cleric, all three attempts using only repository withdrawal, InventoryNative.Fill and InventoryWindow.Tick removed the item from every slot but left DragIcon pointing at it. Tick checks a missing sticky item, not an ordinary held drag or a pending press. The public CancelGestures used to clean up the experiment also discards unrelated gestures and search focus. CancelStickyGrab cannot address a press or hold. Neither entry identifies which item the server withdrew.

Use the existing InventoryWindow partial declaration from NWNAnalog only. In InventoryWithdrawal.Bridge.cs compare the exact ID with the active press or drag and call CX CancelGrab, including its Rust grab cancellation and sticky window notification. Keep unrelated input, other owners and pending release routing intact. No other cancellation, state override, upstream file change, new icon lifetime or alternate drag rule.

### 154. End the remembered inventory click when that item leaves the view

Self-approved only after verifying origin/main e8db0b90e601f11b767787f25214783d1e08279c and matching bundle 285220d78947c29ab5ae97a235dd54fbbf57848b. On three installed consumable tests the exact CX cancellation cleared the sticky carry, yet the next press with count two after a withdrawal and same-ID admission invoked Aim on the replacement in every CX log. InventoryWindow.MouseButton compares the number with _lastClickOid. CancelGrab and CancelGestures do not clear it. The only built-in clears execute the double click. The client cannot suppress a count without tracking a second click history and replacing CX decisions. Hiding the panel or sending a synthetic click is inappropriate.

Permit only clearing that exact retired click reference in the existing project-side InventoryWithdrawal.Bridge.cs partial with CX’s own invalid object value. Leave other items, actual double-click timing and actions, every standalone CX source file and all pristine sources untouched.

### 155. Bind the inventory window's six physical keys at admission

Self-approved after verifying origin/main ee380637f3c60167a0d98c85d47a58d7faa22ec4 with matching standalone bundle 285220d78947c29ab5ae97a235dd54fbbf57848b. The installed headless run obtained all 22 physical key settings from cx_inventory.gd. UiHost dispatched Escape, Enter, Backspace, Page Up, Page Down and Ctrl+F to a registered unbound CX inventory. None was consumed. All nine item hits reached the same window. InventoryWindow.Key captures six compile-time SDL constants with no binding input. A partial alone cannot supply these reads. Rewriting incoming keys as SDL codes or handling search and paging in NWNAnalog would duplicate or translate CX decisions.

Permit a standalone-only local binding of these six values at the start of InventoryWindow.Key in the separate update checkout. Keep validation, per-window values and the real modifier and UTF-8 inputs in the NWNAnalog InventoryKeys.Bridge.cs file. Use CX's own keyboard owner and modal suppression state, DispatchKey, DispatchText and original inventory handlers. Require actual settings at every player admission. Preserve the detached self-check defaults, original game, pristine trees and quantity prompt. This does not authorize edits to pointer routing or the gold prompt.

### 156. Supply actual inventory pointer modifiers at the SDL read

Self-approved after verifying origin/main 154d24f1d8b168c68c35490e521fec627f141df7 and its matching standalone bundle 685e23aed63ca566177e03ed89b5b119ae564c0d. In three installed admissions the NWNAnalog pointer input held Ctrl during a left press on equipped gear. UiInputService.RoutePress reached CX, but InventoryNative.Mods returned zero and subsequent pointer motion dragged the item. Both normal and sticky inventory window callbacks use this getter. The Rust read polls the original SDL_GetModState or returns zero. There is no modifier parameter on RoutePress or the registered button delegate. Replacing the handler with a direct call to MouseButton would bypass CX routing, capture and keyboard synchronization. Fabricating an SDL function would impersonate the original game.

Permit only the conditional InventoryNative.Mods input in the separate standalone checkout when a player repository is attached. HudPointer.cs supplies the window modifier facts from the client. Preserve the original Rust read on its existing path, input order, CX gesture and action rules, server decisions, other services and pristine checkouts. This covers no changes to inventory command outputs.

### 157. Deliver the inventory Unequip request after CX policy and placement

Self-approved after verifying origin/main d760ae83a6da36cd85efe4f512561049ad7749c7 and matching standalone bundle 86d0f2432d3b1b6737916e037ebbdf986d5cd350. Three installed Ctrl presses reached InventoryService.OnAction and each produced one pending slot. The NWNAnalog event queue received zero commands. InventoryNative.Unequip calls RustHost.InvSendUnequip and the Rust sender requires both the original game's message pointer and SendInvUnequip function. Its callbacks expose no output for this operation. Forcing ServerPolicy.Route to Server would override the server policy, skip pending state and change the destination. Replacing OnAction with a host delegate would duplicate placement, wire row calculation, policy and lifetime rules.

Permit only a standalone output at InventoryNative.Unequip on the separate branch. Forward its four resolved arguments through the player inventory's existing NWNAnalog event writer. Keep action selection, repository placement, coordinates, policy, pending state and the original game path in CX. Keep all other action outputs, server authority and pristine trees unchanged.

### 158. Deliver inventory-only pointer interruption to the registered CX windows

Self-approved after verifying origin/main ba7cfdc601597b79461c53112fae5be774bf27ef and matching standalone bundle b0bb80ba054670b50aa58f35d965f06c4691ae51. With the installed cleric, all three modal interruptions kept a dragged item and the Rust pointer grab. UiInputService.OnWindowEvent cleared both on real focus loss but also clears every other window, the NUI and engine button masks and haptics. UiHost.TakePointerGrab removes an unknown owner before it can be identified. Unregister would remove the panel from the live registry and re-registering would change its stacking order. Waiting for a release cannot work when a newly opened panel consumes it.

Permit only a project-owned InventoryPointer.Bridge.cs binding for the attached player inventory to UiHost's existing per-window grab release and the registered inventory and gold focus-loss callbacks. The sticky window shares the same inventory gestures. Read the native top window for player coverage. Keep OS focus loss with UiInputService and leave other windows, grab arbitration, menu actions, visibility and all CX source files unchanged. This access alone does not solve the missing modal read.

### 159. Supply the real stock modal fact at CX's existing modal reader

Self-approved after verifying origin/main 74f71af756cf66447fa521de54dbd12d4a9c078b and matching standalone bundle b0bb80ba054670b50aa58f35d965f06c4691ae51. After section 4.158 the three installed gestures ended, yet every subsequent covered hit and right-click still succeeded. Native.ModalPanelUp reported false with Modal true. That method resolves the original CGuiMan global and its modal-count offset. Neither is a client input here. The native reader has no callback and Native is not partial. A client veto would also block other windows and would miss CX's hit test, draw ordering, tooltip and model refresh. Changing just the inventory hit override would leave UiHost's ordinary dispatch walk active. Faking a game pointer or changing GameGate would corrupt ownership.

Permit a single guarded input at Native.ModalPanelUp on the isolated standalone branch. The project bridge exposes the active gameplay panel state already published through the primary inventory. No stored second flag, no original game pointers and no state from a retired player. All callers of the shared reader see the same stock modal state while attached. Preserve CX's own response to that input and the original game implementation. This does not authorize changes to visibility, other services or drawing.

### 160. Supply independent inventory visibility to the CX inventory service

Self-approved after verifying origin/main 6f5d146059d575527ccc452d357def2e2e7ec2e1 and matching standalone bundle e323d634c7d28b75ea9e7e6c1ae6ba1c019cfc68. The installed window accepted a revealed click, yet its registered DrawContent closed that same open window with GameGate.InWorld true, GameGate.InGame false and Revealed true. InventoryService.Draw checks only the global HUD gate before any layout. The associated prompt, hover and tooltip reads also have no input for independent panel visibility. UiHost has no per-panel visibility input. Omitting the draw would prevent a reveal, reopening through OnSetVisible would send additional status and page requests, and setting InGame would expose the whole HUD.

Permit the separate branch's InventoryService.Visibility.Bridge.cs and only the panel visibility reads for the player inventory, its prompt, hover and tooltip. Supply the actual reveal flag while in world, keep an unrevealed suspended panel dormant, and preserve the existing close on world departure. Use the same attached input for the inventory hit and keyboard queries. No global gate writes, synthetic session or changed render, layout, item, warm-up or command rules. Leave original-game visibility, pristine trees and other HUD windows unchanged.

### 161. Expose the suspended inventory windows to CX's own input planner

Self-approved after verifying origin/main 3445832a5d78eb68998b8aab74fe6fe5073e3054 and matching standalone bundle 65a8453d8bb356ff48430f76ac87d090a535e997. The dedicated inventory query and reveal route declined hidden input. All three shared HUD routes still hit invisible equipment and issued one right-click menu each. UiHost.Fill builds rows from the registered windows and exposes no input eligibility delegate. Rust registry.eligible uses the row's Faded field for both the hit plan and ordinary dispatch. Changing Window.HitTestOverride alone would leave PLAN_ROUTE live. PanelBlocked belongs to server restrictions. Re-registering the windows every time the HUD toggles would mutate the active registry, change stacking order and skip the server panel checks that still apply while hidden. Blocking the whole HUD would swallow unrelated input.

Permit a single standalone read in UiHost.Fill of the existing inventory visibility for the attached player, its carry window and its gold window only. Use the existing per-window interruption when HUD or reveal loss cuts an active gesture before the next release. Remove the redundant standalone hit guard and rely on UiHost. Keep Rust's selection, layer order, capture, keyboard, drawing and original game unchanged.

### 162. Feed the admitted player into CX's Rust inventory toggle

Self-approved after verifying origin/main ea6b6f424a78b3b8b03f6bdecbaeaa098f78dac2 and matching standalone bundle 1054ba9e755ef699cd6557388708c424bcd01a63. Three installed player windows were enabled and registered. MyPanel was null, IsMyPanel and Ours both rejected the owner, and no standalone ToggleDisplay export exists. Direct SetStandaloneVisible opens the inventory without the private Rust familiar refusal or level-up guard. The existing Rust repository module can borrow the real owner but cannot call the hook with an inventory address. The hook reads an original CGuiPanel, creature, rules and trampoline. Inventing their addresses or treating the open CX window as the original stock panel would invalidate this path. A C# or GDScript check would duplicate the Rust decisions.

Permit only shared ownership, familiar and toggle input points extracted from the current Rust inventory.rs on the separate branch. Keep the same armed, enabled, key, level-up and refusal logic and original hooks. Use the existing inventory_bridge.rs for a synchronous repository call and the original visibility arguments. InventoryToggle.Bridge.cs binds that call to the attached player and CX OnSetVisible. Supply raw associate type and ruleset integer from the client, isolating the retained version's previous boolean contract. No changes to warm-up, level-up entry or gameplay authorization in this exception.

### 163. Run the CX inventory close chain on level-up entry

Self-approved after verifying origin/main 5bd0544a5fe0d7cd6061e2c8a3b4baff8f54505a and matching standalone bundle a4bd1d99b3883c002fc8a88662e2896c3aa90d07. All three installed cleric admissions reopened when the direct close was followed by a popup toggle. Reordering LevelOpen alone does not establish the guard. CX orders inventory at 50 before spellbook at 20. The active repository toggle can read LEVELING_UP but only the private original-game hook sets it around the next callback. That hook reads a game slot and a process-wide visibility trampoline, neither available here. The bridge cannot call it with a real GUI address or supply its continuation. Writing those slots or the guard in a bridge would bypass CX.

Permit only extraction of the existing close arguments and level-up sequence in inventory.rs on the separate branch. Keep the original hooks, order, suppression and release. Bind synchronous visibility and next callbacks on a live repository in inventory_bridge.rs and the project InventoryLevelUp.Bridge.cs. The main client supplies its actual level request lifetime and downstream spellbook close. No new possession, warm-up, spellbook policy, server or original-game behavior.

### 164. Expose the CX inventory close before familiar possession

Self-approved after verifying origin/main fe6cc2e58d0a84b7fd023d042fec218a0f051c87 and matching standalone bundle 5fd3ce8a251b18cad2da084fb3c7f408f0b72540. With the installed player inventory open both the direct sender and a changed quickbar slot sent possession without status. The original SendPossessFamiliar hook closes inventory before the game send. It requires the original message pointer and trampoline. The standalone visibility input requires the client to choose show and notify itself. The toggle can open the window, and the level-up call adds suppression that possession does not have.

Permit only a new repository export in inventory_bridge.rs on the separate branch and its managed binding. Use the existing close_for_from and borrowed Visibility output. Keep inventory.rs and the original hooks unchanged. NWNAnalog supplies the current inventory owner, delivers the status through the regular server queue before the possession request and checks for stale control or slot changes. No changes to familiar eligibility, unpossession or server authority.

### 165. Supply the player and container facts for CX worn-slot warm-up

Self-approved after verifying origin/main cb3ee9b72a75e2bdd0539262dbca25670fe5ddef with matching standalone bundle 20b955a2a0fadca8e42be6ab5f1ff6ad885ed2ac. UiHost drew the closed inventory for the installed player three times with an active game gate and service. No request was emitted. Both InventoryNative.CanWarmup and ContainerMode go straight to a Rust function requiring the original CPanelInventory. The former rejects a null panel, then needs the original creature and message pointers. The existing standalone repository is not that game panel. A bridge alone cannot intercept the nonpartial facade or call its pointer-dependent eligibility rule. Feeding only a readiness bit would make the stock Rust state machine send a close over a newly opened chest.

Permit two standalone input selectors in InventoryNative.cs and shared can_warmup inputs in inventory.rs on the separate branch. Bind only the attached player repository, current control facts, actual status callback and disclosed container in inventory_bridge.rs and the project InventoryWarmup.Bridge.cs. Keep original-game behavior, InventoryService.Draw, WarmupTick, WornWarmup, the Rust state machine, timeout and server policy unchanged. No standalone clock, additional refresh, forced status or fabricated game panel.

### 166. Supply the active container to the CX loot reader and its panel callbacks

Self-approved after verifying origin/main b506dd7b6381879cab44807bc58ce1166270fa8a and the matching v0.18.6 bundle 6449949c95935be26ec3636a80b972993a7ce9b7. On three admissions the installed two-item placeable reached ContainerMode and the current repository, but InventoryNative.FillLoot returned closed and no items. The nonpartial facade accepts only an original panel. Rust reads that panel and the global game object table and obtains arrivals only through its private panel hook. Both page arrows and close use the same missing game panel. No usable external source or callback is accepted there. A project bridge alone cannot supply these reads, and a pretend panel or separate loot implementation is forbidden.

Allow only the managed FillLoot, LootStep and CloseContainer source selectors in InventoryNative.cs and the corresponding shared input sites for fill_loot, actual page receipt, opening identity, panel commands and close in inventory.rs on the separate branch. Use inventory_bridge.rs and the project InventoryLoot.Bridge.cs for the active repository, existing item/property loans, title, grid, page count, page arrival, receipt lifetime, withdrawal and callbacks. A new opening must retire the former container even if the server reuses its ID between draws. Preserve the original game entry points and their reads. Leave LootStream, page choice, grace and retry, membership, row math, item decoding, model updates, layout, drawing and server authority in their existing owners.

### 167. Connect the inventory merchant release and item target outputs

Self-approved after verifying origin/main 66fab656933cb5781257a0179f7623ab09f78cf4 with matching standalone bundle 4223ab241423e8e3468464db5fa5cd1d2ebd0fd4. InventoryWindow has public StoreDrag, EngineDragging and Targeting inputs. Those supplied an installed merchant item to the original release handler on three admissions. The CX server policy sent the actual placed coordinates. Normal Buy still emitted nothing and CX consumed the item target click without submitting it. InventoryNative.Buy requires the original game message object. FireTarget requires a native targeting mode and object pointers. No output delegate exists for these two calls. Intercepting the window action would bypass CX policy, placement, target and pending rules.

Permit only the Buy and FireTarget output selectors on the separate branch in InventoryNative.cs. Bind the existing window inputs, merchant view lifetime and outbound requests in the project inventory bridge. Keep the stock C# window, CX event routing and policy, Rust, original game hooks and server validation intact. No emulated game objects, new click handling, layout or drag rules.

### 168. Supply the world drop selected for the current CX inventory pointer event

Self-approved after verifying origin/main db36cc094b77369e562495dcc882eb8f43a5e666 and matching v0.18.6 bundle 283d74dc44758928cce8e50a54634be7834bb001. Three installed cleric admissions reproduced barter with self and gold addressed to self even when given the real player ID. The existing pick reads CGuiMan and the Rust drop classifiers read the original application, creature and item pointers. Neither the pick nor the player and source facts have standalone parameters. The original senders need the absent message object and produced no item or gold event. Substituting an inventory action callback would bypass DropInWorld, DropGold, their policy and pending rules. Supplying an invented GUI or creature pointer is prohibited.

Permit only the InventoryNative.cs selectors for PickWorld, DropVerb, GoldTarget, DropOn and SendGold on the separate branch. Share the Rust drop_verb input read in inventory.rs so its existing ownership and verb rules accept player, associate, master and base item facts. Keep the new Rust calls in inventory_bridge.rs and use gold_target_with_player unchanged. Bind the current CX hit and the authorized send outputs in a project bridge with pointer and owner lifetime. Preserve original-game startup, core rules, policy, coordinates, server authority and the existing window. No new GUI target rules, gold prompt, quickbar, portrait or trading-panel changes in this exception.

### 169. Respect the disclosed associate inventory's inspection permission

Self-approved after verifying origin/main 66a71852e1aed11449be8ba579139a9fd9d2a863 and matching v0.18.6 bundle ca717715d706a06cf543f4826e6a7932808db13c. The user approved a second read-only window for the disclosed henchman. Three installed Chapter 1 checks admitted real equipment and bag items into a separate model with the original controlled player. All three dispatched Radial through the existing CX window. Global inventory.readonly would also lock the player and still allows the item menu. Layout overwrites ReadOnly and uses it immediately for take-all and gesture cancellation. Intercepting the pointer outside CX would bypass its own hit test and focus changes. Filtering the resulting action is too late to prevent a gesture.

Permit just two standalone selectors in InventoryWindow.cs on the separate branch. Include the disclosed inspection restriction when CX sets the layout permissions, and consume occupied-item presses after the native item hit and before targeting, retaining CX button release ownership. Bind the role to the actual owner and player IDs in InventoryAssociate.Bridge.cs. Keep player policy, original-game input, search, hover, tabs, refresh and closing unchanged. This does not authorize other service changes, player drop routing, drawing or new outbound commands.

### 170. Give the second CX inventory owner its own window lifetime and page receipts

Self-approved after verifying origin/main 716b8ed24b4b36c71fafbe5a8cbb78bf8131f880 and matching v0.18.6 bundle f2cfa7484b62ca5f86d737a6c31cb9a626817200. The approved second window accepted the installed creature's gear and changed its page. In all three checks the unchanged native panel request still called the player sender. The bag counter also belonged to the player. The original service can register a second window but OnSetVisible, Open, Close, Refresh, AskBag and BagStream use one static player model and one request counter. Handing the player repository to the associate, swapping globals or recreating page policy outside CX would violate ownership.

Permit only sharing these existing service routines with explicit window, page source and callback arguments in InventoryService.cs on the separate branch. Give the second window its actual repository, counter, status and page outputs, keyboard release and server panel identity. Keep player-only adoption, equipment warm-up, container, layout persistence and status-on-open with the player. A disclosed associate can request pages and close its own window. No server-open echo or player refresh on its behalf. Bind the admitted owner, keys, registration and release in InventoryAssociate.Bridge.cs and InventoryInputs.cs. Keep stock selection, delay, arrival, pruning, page ordering, original-game calls and server authorization. This exception does not change the draw loop, drag routing, Rust, protocol or shaders.

### 171. Draw each disclosed inventory with its own CX frame state

Self-approved after verifying origin/main 92f36d03e14d725f635cf0f0e5fb073c770a1195 and matching v0.18.6 bundle 7513e0bf93c5220be60f4f8a7eb90d2cfead8b3f. The bridge registered both CX windows with separate real item layers, equipment, keys, repositories and page arrivals. Four hidden installed Vulkan observations showed that the two stock content and overlay callbacks both chose the player. They emitted twelve player bag quads for six layers and zero for the three associate layers. The second window had zero height and no model rows. A bridge alone cannot supply a window to the private static Draw, DrawTip, Layout and Faces methods. Swapping player globals or reproducing those routines would violate ownership. The second catalog later reported a preview window release failure. This does not authorize a change to that path.

Permit only sharing the existing InventoryService.cs draw and layout routines on the separate standalone branch with the actual view, surface and per-window scale state. Bind the existing associate repository, page stream, labels and callbacks in the project bridges. Keep player-only warmup, adoption, container, server panel events and placement settings with the player. A container can change its fit independently. Scope the pending standalone face requests, atlas state, layout and holder release to their actual window so late work cannot recreate a retired holder. Keep native font baking, existing skin, emission, clipping, item drawing, frame scheduling, original-game behavior and shaders. No change to input policy, command routing, Rust or the network.

### 172. Bind the second search owner and disclosed inventory names in the project bridges

Self-approved after verifying origin/main f70111bc1fb59de7f8cd6c3b960d8835fc0d9a52 and matching v0.18.6 bundle 8ff25ae0fffd122ac59d3ca4ee1cef4a4bef3209. Both views received actual settings and registered through NewWindow. Three installed admissions and six routed presses or shortcuts focused the second search without a single keyboard claim or accepted text. The existing service callbacks sync only the player, both inventory windows are non-focusable, and the player NameOf still requires CNWCItem pointers. The lookup matched zero of nine disclosed names in each admission. The player-only HUD reveal can also outlive the ordinary HUD and its second editor.

Use only NWNAnalog bridge files to connect each registered inventory to CX's existing SyncKeyboard, real control and focus-loss callbacks and actual per-owner item names. Read the registered keyboard owner through UiHost's own plan, including when the player inventory is closed. Bind the associate's own HUD lifetime to the existing suspended-window input and release facilities, including loss of an active grab. Keep the existing controlled player endpoint, original callbacks, native event order, editing, search, highlighting, server authority and permitted status and page actions. No change to CX source, original game, Rust, gold prompt or drag decisions.

### 173. Supply the existing CX top-window hit to the two player carry paths

Self-approved within the previously authorized inventory overlap scope after verifying origin/main 58aecdbee7fcdf96977a336c9af1724f927e7190 and matching v0.18.6 bundle 8ff25ae0fffd122ac59d3ca4ee1cef4a4bef3209. Reproduced with both actual registered windows, the normal client input route and installed gear. Opening the disclosed read-only inventory after pickup put it on top according to UiHost.HitTest. Both the captured release and click-to-carry still sent Unequip for a covered cell and ghosted the worn items. The surface hit is already correct. The captured release goes to its owner and the popup carry takes the next press. Neither asks the surface to pick a destination. InventoryWindow reads its own non-virtual HitTest and Contains internally. Filtering OnAction would be too late for Rust's same-item double click and would bypass CX's drop handling. Changing global Contains would recurse through UiHost.HitTest.

On the isolated update branch expose only the two destination reads in InventoryWindow.MouseButton and Release for standalone. Supply one coherent local hit and containment result from the project InventoryAssociate.Bridge.cs using the existing native top associate hit at the real pointer position. The sticky path needs that same result before ItemUnder and when calling Drop. CX retains the grab state, double click, item handling, Drop, DropInWorld, blocked-window check, pending marks and policy. No changes to original-game behavior, Rust, window order, drag rules, gold, server authority, pristine sources or the retained client.

### 174. Supply the installed purse, two labels and window keys to the CX player gold prompt

Self-approved after verifying origin/main 7bd7239dd889eadf6f2bd4a374cd74e649ccc535 and matching v0.18.6 bundle e7fb26effe54ade6d00ae013c7bbf465dca0e8ce. The backend already supplies all three inputs. The installed player and CX repository each had 3900. The registered button press reached OpenGold but InventoryNative.Gold read zero from the absent original creature. Both opening and drawing call that getter. Going straight to ShowGold would skip CX policy and panel checks and the next DrawGold would clamp it to zero. The real QuantityPrompt with the same balance saw 67 and 553 instead of the installed Cancel and Drop, and ignored keypad 1, Escape and keypad Enter. Its private TLK reads, constant SDL switch labels and different numeric keypad order have no binding points. Synthesizing SDL events or reproducing its editor would violate native ownership.

On the separate update branch allow the standalone InventoryNative.Gold getter to read the admitted player purse. Make QuantityPrompt partial and let its two ShowGold label reads and Key comparisons take the attached window inputs. Use guarded comparisons for the existing switch labels so they can use instance keys. Preserve all original key values for the original game and unbound CX checks, all case bodies, Rust digit handling, mode rules and callbacks. Keep per-instance binding, actual keypad codes, label source, release and the connection to the popup's existing Escape callback in NWNAnalog InventoryGold.Bridge.cs. No host editor, SDL translation, new window, ordering rule, gold debit, original startup change or pristine edit. Cursor drawing, face jobs and trade-specific actions are outside this exception.

### 175. Give DrawGold the actual pointer and the catalog texture for its named icon

Self-approved after verifying origin/main 23eefe659843553cdcce7764d7e82235074e2172 and matching v0.18.6 bundle 3d9b619959da1703c4bafcf1e6f3a3a85b4160a9. The two installed Vulkan catalogs on entry and reentry emitted the 594-vertex popup and confirmed a real carry. Even with the player pointer supplied, every visit produced zero prompt icon vertices and zero carry vertices. DrawGold checks EngineFn.SdlGetMouseState directly. The prompt calls TextRig.DrawIcon with a method-local rectangle, which returns before drawing without the original texture manager. Existing player, skin, catalog and pointer registration cannot satisfy those checks. A separate host draw would repeat CX placement and rendering.

Only in InventoryService.Gold.cs on the isolated branch select the active player pointer in place of the SDL read and use TextRig.DrawIconTid for the same icon name, rectangle and alpha with the session texture ID. Keep the durable pointer separate from the single-use world hit and release the prompt texture reference with the player registration in project bridges. CX continues to own the prompt, cursor skin, amount text, coordinates, draws, residency and release. No extra render pass, skin override, global texture change, fake original handle, trade change or pristine edit.

### 176. Publish the stock modal state to the existing CX gold input gate

Self-approved after verifying origin/main 540332cb1a395a24d846e37f91689650beb55b13 and matching v0.18.6 bundle c61372f799cd239c75ed6bbf6507585a0c99fdc6. On all three installed admissions a stock modal arrived during a one-gold carry. The client already supplied modal, focus loss and GUI coverage. The registered gold popup still suppressed shortcuts and captured the GUI press, losing the carry. Its native DropUnderGui changes the band but capture precedes ordinary GUI dispatch. Existing drag and search cancellation does not retire a prompt or carry.

Use only InventoryPointer.Bridge.cs to supply the same modal fact to the gold surface through the existing SuspendedForInput connection. Let UiHost and Rust exclude this surface and resume it when the modal leaves. No synthetic Escape, host drop policy, new input path or CX source changes. Other windows, drawing and game authority stay unchanged.

### 177. Retire the player gold prompt font job with its own inventory registration

Self-approved after verifying origin/main 8a97c98a222e130f4168b8c95a0f4fefa613d350 and matching v0.18.6 bundle c61372f799cd239c75ed6bbf6507585a0c99fdc6. With CX's bake lock held on three installed admissions, changing the actual gold FacePair typeface enqueued its native worker. The existing project release removed every live holder and queued ticket, then the worker recreated two early requests for the retired inventory.gold owner on each run. The private ThreadPool job in QuantityPrompt.FacePair.Ensure has no owner-bound admission check. Releasing again after a delay cannot protect a new registration with the same name. There is no callback or ticket to invalidate from the backend.

On the isolated update branch make only the nested FacePair declaration partial and allow the standalone queue call to accept a per-instance submission callback. Set that callback only on the player gold pair in InventoryGold.Bridge.cs. Use the existing TextRig.QueueInventoryFaces and release tickets from section 4.171, passing CX's actual typeface, both sizes and owner without changes. Leave original game jobs, unrelated prompts, face selection, scale, atlas, font generation, draw and pristine sources unchanged.

### 178. Carry forward the standalone inventory gold connection to the current trade

Self-approved in the existing user-approved barter gold scope after verifying origin/main 5d80257ad16779bd6fd1a8c14d0c533533728e4b and matching v0.18.6 bundle 60191dd3d74465ffab99572e14decd4599cedb17. The existing NWNAnalog barter window already submits server serial, partner, lock, a CX grid hit and the gold button. Focused compilation found the missing BarterGridHit input in BarterPanel and missing SetBarter, CanBarter and OpenStandaloneBarterGold in BarterInputs. The native v0.18.6 gold release only checks UiHost and then picks a world object. A GUI hit cannot become such an object. InvOffer in Rust requires a game item and an original multi-inventory box. Calling the sender outside CX would bypass policy, and the normal engine cannot tell a trade-origin carry from a separate player carry after the dialog closes.

Carry forward only the existing f8a1ad94 trade receipt, player inventory prompt entry, cancellation, actual grid and gold offer callback in a separate standalone CX InventoryService.Barter.Bridge.cs. Select this input at the two points in InventoryService.Gold.cs that have no extension point: clearing the trade origin when prompt and carry end, and reading the tagged trade destination after UiHost coverage and before a world pick. Keep CX Layout, OpenGold, GoldEscape, DropCell, Routed, current input ordering and the normal world route. Supply the native GUI hit for the same dispatch only and the real panel hit and offer queue in NWNAnalog. Preserve the original-game path, pristine sources and authority. No fake trade objects, automatic placement, host cell calculation, item transfer, Rust change or unrelated UI change.

### 179. Connect the standalone CX Reclaim action to the inventory sender

Self-approved under the inventory handoff after verifying origin/main 061ae34a51f0ebe7c3ccd8f1d33778b6a9777f74 and matching standalone v0.18.6 bundle 05309ec43d16ab4f0fa795cf3700cb596391477a. With only project-side inputs, InventoryInteraction.Bridge.cs bound the existing InventoryWindow.BarterDrag delegate. The installed menu check with a previously verified two-player 2x2 trade receipt and controlled pointer produced the original inventory.reclaim server-policy event for the recorded backpack cell (2,4). Returning to the default policy reached the original Reclaim action, logged no connection to the server and yielded exactly zero outbound callbacks. Rust send_barter_remove requires the original game message pointer and send function. There is no standalone sender registration on that call. Replacing Act or forcing a server policy would bypass the native route.

Limit the separate branch change to the standalone output selector on InventoryNative.Reclaim next to Buy. Forward the actual item and CX wire coordinates to the admitted player input. Keep all external input and lifetime code in the NWNAnalog project, including InventoryInteraction.Bridge.cs. Preserve native BoxDrag, StoreRelease, StoreCell, policy, coordinate conversion, MarkPending, Rust and the original game path. No host placement or prediction of the server result in the upgrade.

### 180. Connect CX item offers to the admitted backpack and trade grid

Self-approved within the user's existing trade grid, callback and inventory authorization after verifying project 990c6932c8c37727e7b488421d4c11ef2cae04c0 on origin/main and matching v0.18.6 bundle 31100ed3929cc897f25acaf168c5002dadf5c5bc. With only the project inputs, three admissions of the installed cleric produced CX Drop for a held 1x3 item over a controlled trade panel and zero inventory.offer events under server policy. The actual callback, GUI tag, cell hit and trade identity were available. InventoryService.Gold.cs reads the original GUI manager and passes its box to Rust. The stock Rust offer requires real game item and model pointers, a multi-box cell-free function and message sender. The standalone client has none. Exposed DropCell and FitsGrid alone would require a second implementation of the occupied-cell decision.

Limit the separate CX branch change to the trade hit and offer call in DropInWorld and sharing the existing placement block in inventory.rs. Keep the original game lookup, send and bookkeeping. Put native access in the inventory bridges, using the current owner repository, disclosed item, actual CX hit and grid rectangles with the existing Rust fits_grid predicate. Keep CX OffersOn, Routed, placement, occupied-cell handling and MarkPending. NWNAnalog supplies the inputs and sends the chosen cell. Only a server receipt changes trade membership. No new extension binding, imitation game objects, client-side placement or changes to unrelated drops.

### 181. Connect CX inventory releases to quickbar slots and item assignment

Self-approved under the inventory and quickbar authorization after verifying project 62d449b9bcae0c5dde892cce3d98aeed94d75438 on origin/main with matching v0.18.6 bundle 8c39b9f04fec5bd37ca1663ce9f90b3a75142295. Both installed catalog sessions picked stock buttons 1 and 25 and carried an installed item over each. Despite delivering the slot with the exact pointer edge in InventoryWorld.Bridge.cs, all four drops missed inventory.quickbar policy and produced no assignment. DropInWorld requires a nonzero original GUI button. Rust quick_button_at requires the original GUI manager, application and button address, and assign_quick_button requires the original item and setter. SpellbookService's window cannot provide those pointers. No existing item callback can replace these calls from outside the private method.

Limit the separate branch change to selecting the real standalone slot and item callback at these two calls in InventoryService.Gold.cs. Expose the existing Rust QUICK_ITEM_PROP through inventory_bridge.rs for a live repository. Keep all other access in the project inventory bridge. Use CX stock or custom slot hits from the matching release, CX ResolveDropSlot, AssignsQuickbar, Routed and QuickAdd. NWNAnalog supplies the published source, normal item binding and sender. No dummy buttons, extra hit testing, spell dependency, original-game changes or new shortcut policy. Check cancellation, policy, stale sources, both bar modes and release. The engine-specific item drop sound needs separate evidence.

### 182. Borrow the existing conversation rows for the stock panel in v0.18.6

Carry forward only the approved #39 stock conversation row access after verifying project 1c5899e6a8c4d4b4aff6eed800846bdc3fe7580d on origin/main and matching v0.18.6 bundle 43bc73118c8112febae8bb5131978bc5b9cadfd4. The full host build against the unmodified declaration failed at ConversationPanel.cs line 111 with CS0122. DialogService.Reply is private, and Rust's count alone cannot supply the rows CX created, including its local End row. The older standalone source widened that declaration. Keep it private. Allow only a read-only span in the project DialogReplies.Bridge.cs partial to expose length, text, server index and selectability for CX's own rows. The panel and diagnostic receipt consume those fields during their current call. No copied reply list, private state writes, ownership decisions, hook or CX file edits. Startup, dispatch and action access are separate dependencies.

### 183. Attach the v0.18.6 conversation service to the real standalone GUI

Self-approved under the conversation startup and session input scope after checking origin/main faf8f8a14491e92f17a12cbd71ab99a5fde73a31 and its v0.18.6 bundle 43bc73118c8112febae8bb5131978bc5b9cadfd4. In both hidden Chapter 1 catalog runs, calling DialogService.Initialize with the actual HookService, registered frames, GameGate.InModule and ready TextRig atlas registered the two snap sources but produced no window. DialogPaintBlocked returned NoGui (1). DialogRegisterCallbacks alone in the previous control still selected stock. The FFI host context requires the original game build and DialogInit then needs its hooks. A separate NewWindow would miss the private service window, and any non-null input to the current Rust gate must be a real CGuiInGame.

Permit only this standalone GUI lifetime. Supply GuiPass attachment alongside the existing module fact in the two standalone session bridge files. In the separate branch let cxrs_dialog_init register CX's existing callbacks for this active standalone module before original hook discovery. Let the null GUI arm of dialog::paint_blocked_reason use these facts in the existing paint_block_reason. Leave the game path, ownership latch, settings and dialog rules intact. Keep registration, skin lifetime and teardown in project DialogService.Bridge.cs. No alternate windows, fabricated pointers, managed CX source changes or additional message handling under this exception.

### 184. Supply the disclosed speaker for the current v0.18.6 conversation entry

Carry the approved incoming conversation input forward after verifying 787b44ae17789ad6432ae0b4d456f8777e96ec45 on origin/main with bundle d6fc277321725328ee87769ec124247c96298bb2. In all eight delivered pages, CX received the server owner, speaker ID and dialog body through Rust and presented the replies, but the 14-character speaker name came back empty. OnRustShowEntry resolves the two speaker fields unconditionally through Native.ObjectName and DialogResolvePortrait. These require original-game objects, a name getter and a portrait virtual call. Neither the native byte inputs nor registering callbacks can supply those original objects. A different handler would replace the service's own entry processing.

On the separate branch allow only a conditional around those two reads in OnRustShowEntry. In DialogSpeaker.Bridge.cs lend the actual display name and portrait resource for that owner and speaker only during the synchronous dispatch. Keep original lookup outside active standalone delivery. The existing body and reply callbacks, selection, rendering and original executable remain intact. No global actor map, private field writes or duplicate encoding of names. Portrait texture resolution, stock node handoff and action handling are separate checks.

### 185. Give the v0.18.6 dialog its active catalog during CX portrait lookup

Verified b1ee8a16db1dc672327933e7c96b157b3c31a98c on origin/main with standalone bundle 8d518b9e82282e18a29bb128a9d6d47711ccc5b4. Both mounted catalogs accepted the installed speaker name, medium portrait and CX layout on both pages across entry and reentry. All eight pages recorded zero portrait commands. DrawPortrait requires the original AurTextureGet function and CAurTexture layout. ResolvePortraitTid uses that getter directly for each name selected by CX. Supplying a valid resource name or owning the image separately cannot reach these reads. Feeding registry texture IDs to Own would treat them as original-game GL names.

Carry only the approved dialog portrait lookup and lifetime forward. Permit the standalone TextRig readiness check and the two resource reads in ResolvePortraitTid to accept the active dialog catalog on the separate branch. Scope it in DialogPortrait.Bridge.cs to the existing window callback. Hold CX registry references for the current portrait and release them on replacement, retirement or teardown. Preserve CX's own name preparation, medium preference, misses, geometry, clipping and recording. Keep other windows, the original game and pristine checkout unchanged. Stock panel delivery and actions remain separate.

### 186. Deliver CX's stock dialog choice to the installed panel in v0.18.6

Verified 458bdfa5d3a6906f0d4549d9c7387fa08a99afa9 on origin/main with standalone bundle 74f84a84f99e8d2c782ec38389bed26ecbe12a51. In both catalogs on entry and reentry CX chose stock for the disabled window and the panel received no current text. The Rust on_show_entry and on_show_replies handlers return to the original game's entry and reply trampolines in this case. Those hooks are unavailable to the client. Changing the server data, re-registering ordinary overlay callbacks or mounting the GUI model cannot supply the missing game functions.

Carry forward only the approved standalone stock node input. First use a project bridge to deliver the original borrowed entry and replies to the same CX message callbacks only when Rust returns ownership to our panel. Retire stale CX overlay content with its existing Close. Expose the delivered speaker, body, page and rows to the installed panel, bound to a real current entry. No additional reply data, selection policy, fake GUI object, Rust ownership writes, second window or alternate rendering. Check relayout, entry ownership across a settings change, repeated visits and release. No CX source edit under this bridge scope.

### 187. Separate v0.18.6 stock node publication from opening the CX overlay

Verified 6a2e3615ab65e6c62b7bd1184c9582765b31b9af on origin/main with matching bundle 74f84a84f99e8d2c782ec38389bed26ecbe12a51. Section 4.186 restored current text and reply rows, but OnRustShowEntry always continued into overlay visibility, keyboard suppression and activation. All eight stock deliveries also built an overlay, including after explicitly requesting relayout. All four first pages inherited page 1 from the preceding entry before replies arrived. The CX Close call cleared the previous content but did not clear that page number. Hiding the window after publication would still run its sound, focus and layout work. Duplicating the two message handlers or replacing the Rust choice would break CX ownership.

Self-approved only the two guarded points in the separate DialogService.cs. After accepting an entry clear the previous standalone reply page until its server page arrives, and stop before overlay activation for a stock node. Keep the same node out of RebuildLocked on replies and later settings changes. Leave the decision, reply decoding and classification, original executable, Rust and drawing code intact. Keep the data lifetime and checks in project bridge files. No key or action exception here.

### 188. Give CX the row picked on the installed v0.18.6 dialog

Verified dd53cd8c1d73236170fc14897b2de07342f2ece2 on origin/main with standalone bundle 161d0de2a4a794fa7a22213d654ee5cfbfbbb619. All 12 picks resolved to the offered row through the installed panel. ChatInputs.CxChatPointer still reports CS0117 for the missing StockPick. The panel has no independent action table. CX's Select is private and consumes a display row. Sending the row as a reply index or calling the protocol directly would bypass its availability, local End and pending rules.

Use the approved project-side partial DialogStock.Bridge.cs to give Select only the row hit on a currently open stock page. Keep all CX choice rules. Exercise the real sender with one selection per installed page before considering any change to that boundary. No source edits, new outbound sender, key handling or alternate panel under this exception.

### 189. Deliver the selected CX v0.18.6 reply to the current standalone session

Verified 0ba3ae81d291c9e73c6f69aa6855cecf30e1e0db on origin/main with matching bundle 161d0de2a4a794fa7a22213d654ee5cfbfbbb619. All eight stock picks reached Select and entered the waiting state. Each produced exactly one unresolved sender refusal. Rust's send_reply requires the original SendDialogReply symbol and a CNWCMessage. Its dialog callback table provides only incoming events. The public selection call returns no chosen IDs. Reading the displayed row again in the host would duplicate CX's choice and could send the wrong ID.

Carry forward only the approved reply output. In the separate DialogService.SendReply expose its exact owner, server reply ID, abort byte and page to a required callback on an active standalone window. Use the existing NWNAnalog receipt and release that callback with the window. Keep the original Rust message path for the game. Leave selection, authority, keys, rejection, clipboard and local termination alone. Test actual picks and server decisions separately from live transport.

### 190. Bind server close and CX's local End Dialog result on v0.18.6

Self-approved the project bridge access only after verifying project 6b4f3f3c533eebb063b2fda9d8c7c93fada80619 on origin/main with standalone bundle ea0e58f11348ab0bd0d10c5581836a526b301b07. Both catalogs including reentry confirmed that the public Close dropped every overlay frame immediately. The Rust close hook has no standalone dispatch export. CX delivered the eight explicitly offered terminal IDs, but local End closed silently in all eight cases. The local and offered rows had identical IDs and text. The host must not classify rows from these fields or infer the result from an empty queue.

For the approved close input and local result only, expose the owner and page of CX's open EndDialog node read-only in DialogService.Bridge.cs and connect CX's SoftClose for server dismissal. Keep Close for the installed panel's records and teardown. Observe only a close during the same input dispatch for the same receipt. Leave the stock latch, node classifier, Select, animation and action handling in CX. No edits to either CX checkout or changes to network packets.

### 191. Restore opt-in v0.18.6 dialogue evidence from the active CX window

Self-approved read-only project bridge access after verifying e240b9f346e434be9b3256576f81702f4de7d495 on origin/main with matching standalone bundle ea0e58f11348ab0bd0d10c5581836a526b301b07. ConversationInputs.cs line 41 still failed with CS0117. MouseOverUi and SnapRectOut describe the whole panel. They cannot supply the server IDs, current selectable rows or individual hits required by the existing live check. The public draw list contains other windows and can merge commands.

Expose diagnostics only when the client requests them. Observe the current CX frame, row IDs, speaker and private HitTestContent in DialogDiagnostics.Bridge.cs and measure only the original draw inside the attached window callback. Refuse stale layout and draw evidence and release the observer with the window. No input routing, ownership changes or edits to CX sources.

### 192. Pass physical Escape and Copy values and actual presentation to the CX v0.18.6 dialogue classifier

Verified project 89d763b71a8f518caeadcd710ec165656434aa9f on origin/main with matching bundle ea0e58f11348ab0bd0d10c5581836a526b301b07. The client tried the raw values through UiHost.DispatchKeyPumpSwallow and stock HandleKey on both mounted catalogs twice. The overlay took digits only. The installed stock panel took no keys because HandleKey supplies only the overlay visibility. Neither owner accepted Escape 4194305 or Ctrl+C 67. The original Rust entry compares against constants 27 and 99. The callback has no parameters for the actual bindings. Substituting SDL values in NWNAnalog would translate events. Pretending the overlay was visible would also create an extra draw owner.

Self-approved under the existing conversation key input scope. Keep the same Rust classifier body and original SDL entry. Parameterize its two key values only and add a separate standalone FFI bridge module with one registration line. On the isolated branch let the existing managed HandleKey classification call accept this input from DialogKeys.Bridge.cs for the active client window, including CX's actual stock or overlay presentation. Keep the action switch, digits, escape and choice rules, UI order, clipboard, visibility state and original game path intact. Check the original Rust defaults and the physical window path. Clipboard delivery and higher-window Escape precedence require separate checks.

### 193. Deliver the CX v0.18.6 dialogue selection through the standalone clipboard

Verified project 2621014bb7b12b8368aa378109e97f60ebc9b28a on origin/main with matching bundle f94015beb83dfa9c931cbf2d35413411f636bb64. On both catalogs and both owners CX took Ctrl+C. The direct SelectableText.Copy control returned false with nonempty dialog content and no SDL symbol. The only output of the original private DialogService.Copy calls this static SDL writer. Neither the public key result nor a project partial can receive the local selection. Reading the selection again in the client would duplicate CX's decision. Redirecting a global engine symbol would affect unrelated controls.

Self-approved under the existing conversation clipboard scope. On the isolated branch add one standalone output at the end of DialogService.Copy. Deliver its finished text and whether it came from raw message bytes through DialogKeys.Bridge.cs. Bind and release the callback with that window. Use the existing client clipboard queue and CX color parser on raw messages only. Keep the original game path, SelectableText, keyboard classifier, selection and all other clipboard users unchanged. Verify the queued text before OS delivery without accessing the user's clipboard.

### 194. Bind the v0.18.6 conversation key handler to the actual presentation

Verified project 7003421a1adcc076f1a2dc8f40686f21f12bc701 on origin/main with bundle 8848dcd58463bdf83fba2aae435d7bd894197e8a. Both installed catalogs showed the same wrong owner. Direct stock dispatch skipped the popup and inventory. The overlay modal walk skipped the higher inventory. UiHost.DispatchKey accepted their actual keys and resolved both layers. With the overlay preference above NUI but a stock conversation active, even this walk delivered Escape to the dormant overlay through the stock visibility input. Supplying different inventory keys or reordering windows in the client would bypass CX's own keyboard owner.

Self-approved project-only window binding. Keep the overlay's existing HandleKey on its actual visible window. Give the installed stock handler only inputs unconsumed by CX's normal key dispatch. Keep all key choices, focus and layer ordering in CX. Check both settings against the installed inventory and Quickbar popup. No change to the standalone source branch. The earlier input pump for server windows needs separate layout and binding checks.

### 195. Supply the v0.18.6 server window layout to CX's conversation Escape walk

Verified project e1a04988ffcbd72ddd0d5564673bb2c6ee1989e3 on origin/main with matching bundle 8848dcd58463bdf83fba2aae435d7bd894197e8a. On the installed conversations UiHost.DispatchKey correctly ordered CX windows but has no server window input. The earlier CX pump calls EscNui.CloseOver, whose sole export accepts only the context and rectangle. The checked nwnnui.dll reported current 0x4920 and begin 0x4908 inside 0x4938 bytes. The original executable expects 0x6738 and 0x6720. Window next is 0x210 vs 0x1c0. Hidden and closed together are 0x6000 vs 0xc000. Minimized is 0x8000 vs 0x10000. The original walk would read out of bounds. Section 92 applies its layout only to the style recorder. The generated views and CX's visibility predicate have no input for these differences. Neither a managed offset change nor any of the upstream Nuklear versions tried under section 4 makes the layouts agree. Do not run the incompatible pointer walk or rebuild the window list.

Self-approved for this standalone Escape read and close only. Extend the existing checked Rust and managed layout bridge with the current field and real window status bits. Require its matching active, unlinked owner for the standalone Escape walk. On the isolated branch let the existing platform walk borrow these fields, including both next reads and the final close bits. Parameterize the same core visibility and closability predicates with the real mask, keeping original defaults and specifications. Preserve CX's window selection, ordering, intersection, cycle guard, original game inputs, generated files, and all other operations. Test the actual Nuklear queue, rejection and release. Physical key admission and live server output are separate steps.

### 196. Give the v0.18.6 CX key pump the active conversation window binding and stock rectangle

Verified project 430efbc2e2447fc22c549273d3319d8bdec010e9 on origin/main with matching bundle fcaa971a800d7504691b13eae709e5e7a8eb0e5f. The 7003421a trial passed the physical key to UiInputService.PumpKeyDown and RouteKeyDown. The pump skipped an inventory over the active overlay on all four visits. Ordinary UiHost dispatch restored CX window order but cannot see the server context, target, cutscene or modal gate. The separate native server close walk now works. PumpKeyDown and RouteKeyDown check their private SDL Escape constant. UiHost tests another constant and TryEscape passes that constant on to the winner even if a physical Escape initiated the call. Translating keys to 27 in the host would break the physical handlers. Calling individual bands from the client would duplicate the CX pump. The installed panel has no overlay frame from which CX could obtain its stock rectangle.

Self-approved for this key input only. On the isolated branch let the two private key declarations read an event-scoped physical Escape binding in standalone mode. Keep both SDL values and original behavior outside that call. Bind the existing stock camera rectangle to the CX window's EscArea and stock presentation to DropUnderGui. Keep the stock and overlay handler in the CX window walk, removing the client's separate stock invocation. Use the original CX input pump and key-down service, with the actual modal, cutscene, keyboard, target, NUI editor and current server context facts. Keep all priority, overlap, cancellation and send decisions in CX. No changes to keyboard policy, server authorization, generated sources or game startup.

### 197. Bind the v0.18.6 chat surface and keyboard owner to the current session

Verified project 7dc7393192dc3deef5755edd8df18ca91f6d5291 on origin/main with matching bundle 54c65b6d47e50bd895468539ef6d99b9e5076f54. ChatWindowCheck ran ChatService.Initialize in both installed catalogs. Both had chat enabled and a snap registration but no windows, layout or keyboard capture after Open and physical Enter. The original AppendToMsgBuffer check precedes InitRender. NewSurfaces by itself would leave Open without a layout and KeyboardMode without its window. Calling InitRender externally would bypass Initialize, still request the original Quick Chat hooks and lose the upper window and slash registration. Its static store only adds observers, so repeated admission would also accumulate OnIngest callbacks.

Self-approved for standalone chat lifecycle only. In the isolated ChatService.Initialize let the attached session supply startup in place of the original symbol and executable hook requirements. In InitRender retain the two original surface handles and original slash consumer for teardown, bind the process-wide static observer once, and leave Quick Chat registration to the existing client lifetime. Contain the session, registration and release access in ChatService.Bridge.cs. Use the real roster through IPlayerResolver, real window focus through CX and normal CX reset, layout, command, input and draw methods. Keep the original game path unchanged. This does not authorize editing keyboard rules, message processing, art or server decisions.

### 198. Bind physical keys, committed text and clipboard to the original v0.18.6 chat editor

Verified project bb79cb0e066b5d5a5c4bc11c3f60bd0390677f8e on origin/main with matching standalone bundle df716005c9ec3e05cf0502c958a4c823f40e6f53. On four real chat surface visits the original CX pump and key handler consumed physical Backspace 4194308 but kept the one typed character. In two more visits physical Select All and Copy selected and copied nothing. DispatchText added four characters for one unsupported scalar. Our active language table encoded one. The key and clipboard checks are inside ChatService.Edit.cs. Its original EngineTyped receives UTF-8 bytes without the original encoder. Its private Paste returns without SDL and Copy has no client sink. A bridge alone cannot change those reads. Translating to SDL, faking function pointers or mimicking editing outside CX would lose the native routing and selection rules.

Self-approved only for these chat key, text and clipboard inputs. Use native bindings from our existing window key set and existing code page, pass committed text independently of key consumption, and supply clipboard data and the copy sink through ChatKeys.Bridge.cs. In the isolated ChatService.Edit.cs let the original comparisons read the active keys, retain all original cases with runtime labels where constants cannot be used, and supply the standalone bytes and clipboard at the existing reads. Keep slash with the original chord consumer. Preserve original defaults and logic, including history, expansion, undo, selection, settings, draft, submit and cancel. No changes to the editor, Rust policy, sending, skins or original startup.

### 199. Connect current area facts to the v0.18.6 chat name walk

Verified project 9beb4b5f3d6c929d48cf3f5133993bd70b2a4955 on origin/main with matching standalone bundle f64686457b991505ad7f39526bbb33a674c02b59. The project moved its existing native input callback to ChatCompletion.cs and exercised sixteen real Chapter 1 creatures, including the visible merchant. With the original ChatService.Complete.cs, two physical Tab presses in separate live editor admissions made zero area reads and kept Mer. The private CompletionNamesFn goes straight to original application, module and creature pointers. HandleTab accepts prepared names only. A project callback there would have to redo CX visibility and nearest selection. OnlineNames is for the player roster and cannot supply positions or creature visibility.

Self-approved under the existing chat completion scope only. Read the admitted area from ChatService.Bridge.cs and ChatCompletion.cs at the original object walk in isolated ChatService.Complete.cs. Let CX use the controlled ID, position, creature IDs, visibility, byte names and positions in place of executable pointers. Retain the original distance calculation, sorting, roster, cleaning, token and cycle logic. No extra editor or candidate provider, no invented game pointers, no changes to Rust, original-game startup, send actions or UI settings.

### 200. Supply the server calendar to the existing v0.18.6 chat clock

Verified project 8511eb47c1a4df12a0f1da71b52179e0845d678d on origin/main and matching standalone bundle 5d6f0b18e4ca0f536a35e863ad446e9d304b60c4. Restoring the server clock in the desktop header and feeding it to the connection gave 13, 23 and 0 at two minutes per hour. The unchanged CX window produced six lines with invalid game time on two visits. PollGameClock reads exclusively through GameModule and clears its private hour on every frame without an original executable. A separate input field cannot reach the read. Writing CX clock fields externally would bypass its own validation and anchor logic.

Self-approved under the chat clock input only. Bind hour and MinutesPerHour to the real chat session in ChatClock.Bridge.cs. Use the same PollGameClock when the input arrives before pending messages and during the existing frame poll. On the isolated branch change only the CNWCModule read in ChatService.Config.cs for the standalone build. Preserve the original hour checks, rate defaults, monotonic anchor, interpolation, formatting and reset. Keep the clock across a same-module area move and retire it with the connection. No alteration to game startup, animation clocks, server messages, time policy or Rust.

### 201. Deliver a counted incoming chat line to the existing v0.18.6 Rust dispatch

Verified project 2a920e4e02ba66c0eef54b506cbe63389311d8a7 on origin/main with bundle 4c1fbd1779dbf44b49bccc784be415d241e6e042. With the original chat.rs, ChatInitTap returned false on two installed visits. ChatServerMinor remained -1. InboundChannel.Filed alone produced 0x400 and 0x402 and added zero messages. The two original game hooks alone call the private dispatch_ingest. The public init installs executable hooks and stores process-wide callbacks. Calling the managed callback from our host would skip CX portrait handling, filing and the original log-before-UI ordering.

Self-approved for incoming line delivery only. In the isolated Rust branch use a separate chat/ingest_bridge.rs for a borrowed message, original flags, real minor, player ID, portrait bytes and callback. Allow only dispatch_ingest to receive that call's minor and UI sink as an optional input and keep original hook calls on their normal sources. No global callback writes, no invented application or player pointers. Call the existing OnRustIngest from this dispatcher via a project bridge. Reject foreign or retired sessions, invalid inputs and failed callbacks. The client must not replay an accepted prefix after an ambiguous failure. No changes to managed upstream, channel decisions, logs, notifications, sending, textures or original game startup.

### 202. Connect the v0.18.6 chat sender and focus notifications to the window connection

Verified project 176ee8fd7ad55acd42f48f2ddcf379a0d603fbbb on origin/main with matching bundle 53621de2f4928110de22849868caa3e9e2440daa. With the actual client event queue and unchanged ChatService.Send.cs, two offline installed visits opened the original editor, latched focus, submitted Talk with Enter and released the latch. CX logged the missing CNWCMessage on both visits. Neither send nor either focus edge reached the queue. ClientApi.Message requires an original-game object. EngineFn.NotifyServerGuiEvent and the senders resolve original code addresses and expose no callback registration. A project partial cannot intercept these private methods. Invoking the client queue from the key handler would bypass CX command handling, tell reconciliation, echo tracking and the Rust focus latch.

Self-approved for those chat outputs only. Keep connection access and transport in separate project files. In the isolated branch let NotifyChatBar deliver its existing event and mode to that connection. Give Send the same output, the actual wire bytes for tell echoes and conditional access to the original message, string allocations and sender symbols. Preserve CX channel and target decisions, the original by-name and by-ID branches, empty-text suppression for ID tells, missing-player behavior, reconciliation and sent ledger. Do not install artificial message pointers, replace engine function addresses or change the original game, Rust, portrait, party-action, console or feedback handlers. Server validation stays authoritative.

### 203. Deliver CX's chosen party chat operation to the window session

Verified project a29ba5738c119b147e8dca0b4508b52989365fe7 on origin/main with matching CX bundle 638ccdd37770257d1185dcae4a0da5c660bfb4f5. In two installed offline visits the editor resolved the selected party object, then the unmodified private PartyAction logged dropped actions 4 and 6. It requires ClientApi.Message and EngineFn.SendPartyAction. The existing resolver only answers a lookup, and accepting an invitation never queries it. A command handler or key interception would reimplement CX's parsing, selection and cancellation. No party callback exists for a project partial to attach.

Self-approved for the final party request output only. Add one standalone call in PartyAction on the isolated CX branch. Put the connection and delivery in the project bridge. Keep the action and object chosen by CX, bind the disclosed account and player to the invite only, and validate them at the existing server request boundary. Do not change CX parsing, resolver decisions, missing-name feedback, the original game sender, Rust or party membership.

### 204. Deliver CX's missing-recipient feedback to the active chat area

Verified project bfe0b68eb2bc5dc793aa4163c31bd11d60c811f7 on origin/main and matching standalone bundle 1b375f2b390990b19083c9430366497ced268e7d. Across two catalog runs, four editor visits logged 24 calls to the unchanged TellNobody. The admitted outputs contained only typing, chat and party requests. Its private output needs PlayerIdentity.App and EngineFn.AddFeedbackMessage. The original application is absent and a project partial has no callback. A roster miss cannot distinguish a silent bare invite from the spaced command and must not decide feedback. EchoLocal would put it in Talk.

Self-approved for one standalone output in ChatService.Send.cs TellNobody on the isolated branch only. Send the existing numeric FeedbackTellNobody through ChatSend.Bridge.cs to the admitted area. Use the existing NWNAnalog feedback descriptor, active talk table and overrides, and CX's regular input and history. No name or message body on the event, no additional packet, no changes to recipient resolution, channel selection, timing, original game or Rust.

### 205. Let the v0.18.6 chat portrait pass see its attached catalog

Verified project 3cb902e15e641ab89af95e13af5c11264c32185f on origin/main with matching standalone bundle d9e1b7d360c0a1e3b76eff7e1c90f09486aaf892. The installed peer hit opened the correct Tell editor but no portrait was drawn in two visits. After binding ChatPortraits.Bridge.cs for both layers to the same TextRig catalog as dialog, two more visits again recorded zero portrait commands. The private ChatRenderer.DrawPortraits returns when _aurGet or AurTex.Ready is missing before it can call TextRig.ResolvePortraitTid. No caller can supply these original-game functions or force that pass through the existing catalog API.

Carry the approved chat artwork lifetime forward. Self-approved for the isolated readiness check only. Allow DrawPortraits to proceed when its project catalog is attached in standalone mode. Preserve the original checks otherwise and keep the size selection, missing images, quad generation, clipping and drawing in CX. No original-game pointer simulation, no changes to dialog behavior, command routing, Rust or shaders. The portrait reply event is separate.

### 206. Send CX's portrait reply event through the admitted chat connection

Verified project 18f359e942bc35a8328f06f09e97c3d80e590832 on origin/main with matching CX bundle b54f1ef5d471486d9c8a5716a844d40b430e076b. On all four installed visits RouteHudPointer pressed the live CX portrait after a remote control change. The Tell editor opened for the correct account and the only queued event was typing. TryPortraitClick resolves both player and current creature, but NotifyGuiEvent returns without the original EngineFn.NotifyServerGuiEvent. No callback receives the chosen identity. Checking pointer hits in NWNAnalog would duplicate CX selection. Reconstructing the player from the creature later could address a different account.

Self-approved solely for a standalone output at the existing TryPortraitClick notification in the isolated branch. Give ChatSend.Bridge.cs the live player ID, account and current creature already selected by CX. Keep CX's event ordering, eligibility, Tell prefill and original sender. Preserve the actor and area through desktop dispatch and validate the recipient again before writing the existing GUI request. No chat transmission on click and no changes to layout, player resolution, original startup or Rust.

### 207. Attach and release the v0.18.6 target frame with the current HUD

Verified project b450a9338a96f870ab2da83e3c740c1ea5680b97 on origin/main with matching CX bundle 6837bf2f990465f81d2b8003c204516795c30532. The installed check called RustHost.TabTargetInit and TabTargetFrame.Init directly. The former declined the session without the original game. The latter registered a WindowFrame, but UiHost.Unregister left its private S.Window occupied and the next Init registered nothing. The stock class is non-partial. Its close hover reads only EngineFn.SdlGetMouseState, which is absent here. Public window events alone cannot retire the private frame or supply that mouse read.

Apply the approved #49 frame lifetime and mouse access only. On the isolated branch allow a partial declaration and a conditional source for the actual pointer at that SDL read. Keep registration, catalog binding, per-window release, observation and area ownership in NWNAnalog's TargetFrame.Bridge.cs. Reuse v0.18.6 Init, WindowFrame, CancelDrag, UiHost and the existing portrait recorder. Do not port the old mover or change selection, anchoring, lock logic, frame geometry or original-game behavior. Target metadata at Draw and native Rust startup remain separate dependencies.

### 208. Let CX consume the disclosed target name fields without an original object pointer

Verified project 022c3c0dc02e8c91f4646326bab90e25508ae383 on origin/main with matching CX bundle ea4b9b348794a6db7c579ef7739763559eb32583. The installed cleric and inventory container supplied nonempty fields on two area visits. NameplateNative.GameObject returned null for each real ID. NameplateNative.CreatureName and PlaceableName returned empty. The existing Rust entry points in services/hud/nameplate.rs must dereference an original game object or stats before they reach the only implementations. A bridge alone cannot supply the fields. Rebuilding the name in NWNAnalog or fabricating a stats object would bypass the required owner.

Apply the approved #49 name input on the isolated branch. Share only the existing field-consuming portions of creature_name_bytes and placeable_name_bytes with nameplate/name_bridge.rs. Leave original object checks and lazy access intact. Keep the same bounded_latin1, trimming, override, first and last, separator and copy behavior. Allow only the standalone field ABI and tests in that module plus a project-owned managed caller. Keep the target draw, lock, original game interfaces, selection and other nameplate behavior separate.

### 209. Supply the selected target directly to the v0.18.6 frame

Verified project e5c909f2ec28168b2bf4f29ff3d6f3c8d939eb8b on origin/main with matching CX bundle 6fb5d67923844e4d1cdfa0fd791fe07f3d72bdc8. The unmodified target lookup requires CameraService.App and Rust resolve_target_ptr returns zero for that missing pointer. Direct Init, area inputs, window release and the new name readers were tried independently. The two inventory IDs had no original object, while the native CX name readers supplied with actual fields succeeded. Even after a lock the original Draw exits before layout at obj.IsNull. A partial file cannot supply CNWCObject without impersonating the game. The older gear39tab49-d evidence also demonstrates this under an actual lock on the baseline.

Use the existing #49 approval for the locked target data only. On the isolated branch let TabTargetFrame read the current disclosure instead of original game pointers when that input is attached. Connect the actual type, reaction, condition, CX name field readers and catalog portrait. Keep the original selection, refresh rules, labels, placement, drag implementation, close and drawing. Keep the lifetime, withdrawal and window handlers in TargetFrame.Bridge.cs. Do not create target state, set a synthetic lock or change Rust acquisition. The lock and damage label providers remain separate dependencies.

### 210. Isolate the v0.18.6 chat outputs at compile time

Verified project fe28181dcd9167230e22a65d88b34a51b778f549 on origin/main with matching CX bundle 799df8839d04a0dcc0f8deb073a91040c26549e2. Building the isolated CX tree with VulkanCheck.csproj and the original game configuration failed with six CS0103 diagnostics in ChatService.Send.cs. The earlier output connections in NotifyChatBar, PartyAction, TellNobody and Send refer to WindowSender, StandaloneActive, SendWindowParty and SendWindowFeedback. These exist only in the standalone project bindings. Changing the NWNAnalog producer cannot make those references compile without dragging the host into the original game or adding dummy callbacks.

Limit the isolated branch change to conditional compilation of the existing standalone output sites in ChatService.Send.cs. Preserve the release text in the original configuration and the previous standalone text when selected. Keep the actual bindings in ChatSend.Bridge.cs. Check both versions against their prior source, build the original configuration and repeat the installed chat and lifetime checks. No change to dispatch, recipient selection, wire data, memory ownership, or the pristine release.

### 211. Bind the v0.18.6 target key reader to the admitting window

Verified project 86b8262f0410ac3a8e1d6ae42f4bb85cbeaea1cd on origin/main with matching CX bundle b8250c1b4f795c5f3c7cbee8f27a046fcee4e545. On all four installed visits KeyNames.Code returned different values from the actual window for Tab, Backspace and F. The existing KeyNames.WindowKeys.Code supplied the correct values. CameraKnobs registers TabTargetService.KeysChanged directly on all five settings and its local Code always selects the SDL overload. A window callback alone cannot change that call. A host rewrite of the five bindings or replacing the change handlers would duplicate CX's work and miss policy updates.

Use the approved #49 window input exception only for that local key lookup in the isolated TabTargetService.cs. Select the attached KeyNames.WindowKeys reader for standalone builds, unbound while detached. Keep the owner, admission, rollback and release in NWNAnalog's TargetKeys.Bridge.cs. Preserve the existing five settings, CX parsing, ordering, callbacks, native setter and the original game path. Do not claim the key events, acquisition, actions or the mouse service from this lookup.

### 212. Admit the real v0.18.6 action target in CX MouseLook

Verified origin/main ca0bf3c890b5fc10ba11512e6b3d5a33e21c7a8e with matching bundle f418a9fc73b3047d0cf4f7af0bab7d4853ef2cfe. Under #50 the client now supplies the current action, cursor pairs, hovered kind and installed spell fields. The installed checks passed 751 prompts on each visit. The unchanged Rust service still refused startup and CxMouseActivate still failed to compile at ActivateStandalone. The only public TargetFire operation requires an original action address and a game object address. CoverPick is read during grading only. The ordered pair predicates, hover rules and activation handler are private to mouse_look.rs. Calling the core verdict from our client would bypass those predicates, TabTarget and the action-camera gates.

Apply the approved #50 target input and callback access only on the isolated branch. Share the existing activation handler and hover test between game pointers and a synchronous borrowed window action. Keep the original trampoline, spell consumption, TabTarget first refusal, gates and core verdicts. Limit the changes in existing Rust files to exposing the new modules and sharing the original input, decision and dispatch sites. Keep standalone ownership, data access and bindings in separate target bridge files. Never pass a serial as a pointer. Require a current owner and real aim and TabTarget connections before dispatch. Do not set readiness to run tests. The read-only check may report the native classification of installed inputs without sending actions. This exception does not cover TabTarget implementation, pointer capture, aim startup or feedback.

### 213. Give the v0.18.6 MouseLook aim tick its standalone object and camera reader

Verified origin/main 181f045ad1685fb5971b8d1ab7b9b16e6f7d697a and matching standalone bundle 51373af1c577b120d2cc2d128565b4bf89e3849b. The hidden session supplied real camera dimensions and object facts. Stock MouseLookInit still returned false with AssistReady zero. The aim exports read a target and cursor only. The existing private on_aim_assist_tick uses the original module, area and app pointers after its gates. A callback alone cannot supply these pointers and performing the projection or ranking in NWNAnalog would duplicate CX.

Use the approved #50 standalone aim input and lifetime exception on the isolated branch. Register the native tick once with the existing CX frame host before seal. Borrow the real window, camera, player and disclosed rows synchronously from their current owner. Retire the reader and clear any selected point with the same owner. Keep the native action and mode gates, projection, ranking and publication in CX. Limit existing source changes to the module declarations, the input and readiness sites and sharing the original scan. Put access and validation in named bridge files. A read-only diagnostic may run that scan without publishing or changing the action camera. Do not set flags to simulate capture or a camera mode. This does not cover pointer capture, feedback, TabTarget or the camera solver.

### 214. Pass the six standalone protocol IDs to v0.18.6 action feedback

Verified origin/main 2e7373ee428dc2b2f653739de7b6c0f13a7288e8 with matching bundle f029fac3ef8d6dd867be37360db9950a41218a24. Rechecked the original Rust core with eleven current writer packets using installed Chapter 1 IDs. Cancel 6/20 was ignored and both item packets 6/9 matched the original cancel number. Talk, use, both spell packets and target selection returned offset -1. Drive 6/28 and split 6/23 incorrectly reported target and cast. Attack remained correct. The six numbers are already delivered at device admission. Neither the unchanged core nor its private latch takes them. Rewriting the samples to fit the original numbers would corrupt their identities. The managed report separately calls ActionFeedback.Name with that same wire byte.

Carry forward only the approved #50 six inputs for cancel, dialog, item, use, cast and selected, including the early cancel comparison and diagnostic labels. Use a separate protocol bridge. Keep the original caller defaults and contract. Share the existing classifier without translating packets, remapping opcodes, changing offsets or adding host decisions. The standalone lifetime follows actual login and disconnect. Test current writers and unchanged defaults including unrelated controls. The separate player feedback connection, queue and AI access, readiness and pulse are outside this exception.

### 215. Admit real standalone action feedback in the v0.18.6 MouseLook service

Verified origin/main f24cdc53cf32e77a61386aab0fc4ec91129362bd with matching bundle 816d9bd562878501e495f769cb9302851aea3c89. The thirteen current writer labels passed on four visits with FeedbackReady still zero. CxMouseRequest still fails to compile at RequestStandalone. The two available feedback exports only report a label or sample. Only the original game send hook sets the service ready and enters the private latch. The only queue and actor readers in the service expect original-game pointers. Supplying the six IDs did not make those functions available. Reproducing the latch in the host or fabricating a panel address would bypass CX.

Use the approved standalone feedback input and lifetime exception on the isolated branch. The existing window binding owns a synchronous queue and actor reader. Deliver intact packets and the admitted six IDs to the native latch. Keep the original rules for lengths, offsets, cancellation, pending count, attacking and mode gating, counters, pulse and drawing. Only connect readiness and sample inputs in the original service. Keep the separate reader, registration and lifetime in named bridge files. Clear feedback on retirement and reject stale reads. No pointer capture, camera mode overrides, logging of packet bodies or changes to the wire.

### 216. Keep v0.18.6 MouseLook request delivery attached while the HUD is hidden

Verified origin/main e18654e58e050669b54100fd0be629bf9d77d8d9 with matching bundle 60c979a373724a8fbae9dc508c02d52fa892bfc5. The original on_send_player_msg receives orders independently of HUD visibility. The standalone client already checks connection, area, generation, controlled actor and lifetime in cx_interact.gd and cx_interact_data.gd. It keeps that admission during HUD suspension. In MouseQueueCheck a real attack packet accepted in the world failed on that same owner after PublishSession hid the HUD. Requiring InGame for delivery would drop accepted requests. Suppressing the error, delaying the packet or claiming that the HUD is visible would bypass CX or give it false inputs.

Limit the correction to the request check in the isolated mouse_look/feedback_bridge.rs. Use the actual attached module, matching owner and presentation thread for incoming player requests. Retain the existing stricter conditions for reading queue facts, targeting, rendering and all input grabs. No new original source edits, data fields, settings or protocol changes.

### 217. Give the v0.18.6 MouseLook controls the current window and its actual key codes

Verified origin/main 49cbf1a2777222c8d38a6e7255c486fd4c7383e3 with matching bundle 38b98ecb44c295378de58227dda7b05aa758ae5f. TargetFrameCheck.Original found that RustHost.MouseLookInit requires the original window, SDL and camera hooks. Calling Initialize would leave a permanent anonymous toggle and crosshair even when those hooks fail. Existing action and cursor knob callbacks call ParseKey and CursorKeysChanged on every bind. Testing the unchanged entry in an installed world with the window key table produced an F binding of 102 while the window delivered 70. The Alt pair is also hardcoded to SDL values. Passing the window to Interact or supplying a new binding only at startup cannot fix those subsequent lookups. Replacing the knob callbacks or converting the window events would bypass CX.

Carry forward the approved MouseLook startup, release and key input scope. Keep ownership in alloy-host/MouseLookService.Bridge.cs. Attach the original Crosshair window and ActionToggle to UiHost, remove the exact registrations on withdrawal or failure, and reuse that same CX window on reentry. Only the two key lookups in the isolated managed/Services/Camera/MouseLookService.cs need conditional access to the current WindowKeys and its Alt input. No changes to the upstream checkout, original-game path, key parser, toggle behavior, draw code, modes, event pump or pointer capture. The native active camera remains a separate dependency.

### 218. Expose the original v0.18.6 MouseLook walk and self-pick results to its current window

Verified origin/main 776ec1f9ae26310d65533fc8448dea9dfdd6ac29 with matching bundle fb089e5cbef7adacfc665b013056b47d734e5c8c. Host compilation rejects WalkAllowed and HideStandalone. The DLL has no production walk verdict or self-pick reader. Its walk-past function deliberately bypasses the check. The walk hook returns zero both for a refusal and when an original-game trampoline is absent. The private hide_player hook reads an original creature pointer. Calling the test hook or treating a disclosed ID as an address cannot provide the missing result. Reading ActionHeld and reproducing the decision in NWNAnalog would also skip CX counters.

Carry forward only the approved walk and pick access from the pinned standalone MouseLook service. Keep the shared original checks and counters in the isolated camera/mouse_look.rs, with lazy original player lookup and unchanged explicit target overrides. The existing target_bridge.rs and mouse_target_bridge.rs supply the actual controlled actor and hit IDs and validate the window, generation, player, module and presentation thread. Use the same owner during HUD suspension. MouseActivation.Bridge.cs returns the CX results to the two existing entry points. Keep stale ownership distinct from a valid negative verdict. No fabricated game objects, state forcing, changes to Interact's intentional walk-past route, server authorization, pointer capture or camera modes.

### 219. Deliver CX Windows capture and restore requests to the v0.18.6 standalone pointer owner

Verified origin/main 042c99f875286620b94ceae6d9f20f3fbac17729 with matching bundle f601b3f744ea1eb2638113c3381852609501fb8e. TargetFrameCheck.Original still returns false at MouseLook startup with no original-game context. The existing pointer exports only initialize hooks, release, read an SDL event and inspect counters. The Windows begin and end paths in pointer_capture.rs address the keyboard-focused SDL window and directly set relative mode and warp it. The client owns a different window. Reading stats alone cannot recover the restore position after release or prevent touching an unrelated SDL window. Recalculating the restore from the incoming event would duplicate the CX capture plan.

Carry forward the approved standalone pointer ownership and output access on the isolated branch. Attach and detach with the exact target owner in target_bridge.rs. Keep the Windows relative mode and one-shot restore destination in ui/pointer_capture/window_bridge.rs. Only intercept the SDL window lookup and relative mode and warp sinks in pointer_capture.rs. Preserve CX active state, plan_capture_end, release order, cursor holds, motion handling, Linux capture and the original-game path. No host-initiated OS capture for the private checks. The actual window event dispatch and HUD visibility service still need their own inputs.

### 220. Bind v0.18.6 MouseLook to actual client window events

Verified origin/main 599ac4b7f98359e71c79cdbe529c36de69ab6f0b and matching standalone bundle d404b57987bc53786ea5f6ac791ba796b9b351a4 before approval. Running the current production producer against the release still gives CS0426 and CS0117 for WindowInput and Window in CxMouseWindow. Original startup in the installed session refused the mouse hook. The only exported event probe cxrs_test_mouse_look_win_msg takes an SDL event address. The installed client supplies a borrowed physical window event, not SDL memory. A managed binding alone cannot reach the private drag state, replay a deferred press or return the camera impulses that are sent directly to CNWCModule.

Carry forward only the approved MouseLook window and camera input and output access on the isolated branch. Keep event access and lifetime in mouse_look/event_bridge.rs, target_bridge.rs and the native and managed MouseWindow bindings. In mouse_look.rs let the same handler borrow either event source, use the actual viewport and cursor and deliver the existing turn, tilt and deferred press to the owning window. Preserve the current decision order, mode, focus, HUD and UI gates, action, drag, movement and picking rules. Reject other owners, threads and retired windows. No SDL impersonation, forced camera mode, new control rules or changes to the original checkout. Active camera and HUD cursor inputs require separate verification.

### 221. Attach the native v0.18.6 MouseLook HUD cursor callback to the current window

Verified origin/main 7bf5cbcb5e4998b7c3bc9c450aaab91ec1d02d99 with matching bundle 0772f4eff3e01a079754240bcb6999e228409efc before approval. The installed original startup check still returns false before the PostPresent registration at priority 61. The available cxrs_mouse_look_sync_action can release action capture and reset keys. It cannot register the HUD callback, read the HUD-only verdict or supply the missing original-game cutscene and native-dialog pointers. The public capture statistics combine software and HUD holds. Using that combined flag would suppress the software pointer whenever software mode is on.

Use separate native and managed MouseLook HUD bridge files on the isolated branch and in NWNAnalog. Register the original on_hud_cursor_tick with its original order, supply the current camera cutscene and stock dialog facts on the admitting thread, clear them on withdrawal and expose only CX's HUD suppression flag to the live software model. In mouse_look.rs limit edits to the module, the unavailable reads and the standalone lifetime guard. Preserve the stock rules, actual window focus, GameGate, keyboard ownership, action and crosshair decisions, original game and all menus. No forced action state. The system cursor visibility sink and software mode input to PointerCapture are a separate dependency.

### 222. Supply CX's Windows system cursor sink and software mode from the v0.18.6 client window

Before approval verified origin/main a05071a64ce5be7c896503b4e9f7f858c22f0b24 with matching bundle cffd3ab544f6996c2076098c87decdb331bae079. Checked the actual linked DLL exports against the original and standalone sources. The cursor exports can end capture, report statistics and deliver deltas. They cannot deliver the software mode or bind a visibility sink. Section 221 reached the native hold on the installed frames, but show_raw could only query the SDL chain or original symbols. With neither, even its initial query returns zero. The client publishes its own window shapes and still blanked them independently. An external reader of the statistics would have to reconstruct the release and visibility decisions. The stock refresh input requires CExoInput and GetMouseMode.

Use the existing set_software_cursor with the publishing window's actual software cursor lifecycle. Supply its actual shape visibility query, hide and restore callback in a separate native visibility_bridge.rs with the corresponding FFI and client bindings. Only declare that module and direct show_raw to the attached sink in the existing isolated pointer_capture.rs. Preserve the original hold, deferred visibility, Windows relative capture, warp handling, Linux and original game paths. Bind one window independently of players and menus, retain its current hardware shapes through a hold and release it on shutdown. Remove the v0.18.6 client's independent blanking decision. Do not change desktop mouse mode or touch the pristine checkout.

### 223. Recognize the registered v0.18.6 native camera follow record

Verified origin/main 178f9912f69fc8f8f360cd5ed253b72df6b66d1a and its matching f08783e3e0ac765f7ffe3309b9bbfb8ac4b7c030 bundle. Rechecked the two isolated lookup files against the pristine release. With the production world camera and an installed plc_x0_jar, CX CameraSlots.Table[21] accepted the target but could not resolve operator new. No behavior was allocated. Table[29] installed the actual native follow record in all three readers. DbAnim.IsCameraFollow still rejected it because Kind requires an original-game Control address. DbCamera.BehaviorFollow would dereference the same absent virtual table through Views.g.cs AsBehaviorCameraFollowFn. A separate allocator cannot make either lookup recognize the record without manufacturing an engine vtable.

Carry forward only the approved #51 standalone registration and release with its two exact identity checks in DbAnim.Behavior.cs and DbCamera.cs. Isolate lifetime and layout access in WindowFollow.Bridge.cs. Use the original camera slots to install and clear the record. Keep the original solver, table dispatch, camera service and game path intact. The live actor, prop, static cell and area already release before destruction. Do not restore the previous CameraSlots refactor or broad destruction hooks here.

### 224. Give v0.18.6 CameraService the standalone world and player inputs

Verified main 78e6692e5542e1ba649699ceb7097f63be3f928f against origin and its matching 0651c66410b8b36ee313206b56c8f665a4dee419 bundle. The managed and native service sources matched v0.18.6. Stock CameraService.Initialize left module zero, both DB edges absent, no frame registration and mode -1. Supplying its public DB edge callbacks directly around the live scene walk with the registered native follow produced live 1, probe 0, mode -1 and gate 1. The original first_call requires a CNWCModule probe. Even with that probe, check_gate, recenter, settle_collision and clear_predicted access the original game's module, player or options.

Use the approved #51 standalone service access only. Put the binding, real scene camera and target lifetime, validated player facts and frame registration in a separate window_bridge.rs, its exports in follow_bridge.rs and the window callbacks in a project bridge. In the isolated service.rs expose the module and allow the missing reads, writes, probe and release to use that bound input. Keep the existing database solver callbacks, frame handler, gate classification, profile, chase rules, recentering, targeting, collision decisions, FOV and mode publication. Use the actual registered follow allocation directly through the release's own typed views. Do not reinstate the legacy copies of its fields, synthesize game objects or set the active mode from the host. Leave the original executable path and pristine trees untouched.

### 225. Supply the actual drive slots and sender result to v0.18.6 CameraDriveService

Verified published main f731a73c394806e4f71b7b255602187e00ae5ce0 and its matching standalone bundle 9f8edeb57f5c3b78745f1b6ffbec32ee4d3fc5d9. The release managed service, Rust drive service and core matched upstream. CameraDriveService.Initialize ran its math checks successfully but left live and probe zero. Calling RustHost.CameraDriveInit with the actual standalone HookService and frame registry returned false. CameraDriveRustService requires original-game symbols and UpdateDriveMode. The public exports supply stats and math only. A separate project file cannot call the private update, supply the original memory reads or report a result from our sender. Computing the same decisions from the exported helpers would duplicate the service.

Use the approved #52 scope. Keep the managed window binding in NWNAnalog. Place the standalone input, thread and ticket lifetime in drive/window_bridge.rs and narrow exports in camera/drive_bridge.rs on the isolated branch. Add only the module declarations and the necessary access in drive.rs to share the existing hook decisions before and after the real sender. Supply the actual camera rotation, six held keys, walk, creature facts, chase state and send or interruption receipt. Preserve the release drive_ctx, mode gates, steering, turn rate, key handoff, cancellation on every transition out of active steering and the original game hook. No game pointer emulation, core changes or second drive solver.

### 226. Connect v0.18.6 Photo Mode startup and the bound flight camera for #53

Verified published main e1a548d7f95f16eeb504bdd394a913dd3dad2bf4 and matching bundle e247e3b4358a39fe3097e0992ec3c09b329db5f0. The managed photo service, panel, Rust free_cam service and vertical exports matched the release. Running PhotoModeService.Initialize passed both stock self-checks. Commands registered and respected general.commands, including refusal of /pm with text. The original layout check then stopped initialization. RustHost.FreeCamInit returned false with the real standalone hook manager. FreeCamToggle returned outcome 2 refusal 0, armed 0, with neither PhotoMode nor PhotoPanel.tick registered. The two managed callbacks are private unmanaged entries, and the original private Rust handler and arm step are behind three original-game symbols. The public toggle cannot supply the missing player, GUI or module reads. Calling frame directly would bypass the camera service and write to a missing module.

Use the approved standalone #53 lifecycle, camera, player, held movement, HUD and server limit inputs. On the isolated branch, limit PhotoModeService.cs to a conditional standalone registration at the game-only hook site. Use the original callbacks, command registration, key configuration, panel attachment and report. Keep standalone bindings in the project photo bridge, camera/photo_bridge.rs and free_cam/flight_bridge.rs. Share the real camera lease and chase field writer with service/window_bridge.rs and prevent its release while still borrowed by Photo Mode. Give free_cam.rs only the necessary reads and writes at toggle, frame, notice and release where original game state is missing. Use the existing native CamSink, camera scene edges, key_axes, lease of the actual scene camera, existing player lifetime and stock settings. No independent camera update, lens or leash rules, replacement sky tools or command handling. Preserve original-game activation, upstream sources and the pinned build. Handle distinct pointer and hotkey event dependencies separately.

Within the same camera lease, a worker-thread stop was refused but a direct worker FreeCamToggle bypassed that stop. The installed scene returned outcome 0 and active false without access to the owning camera or HUD. The window cannot restore either once CX has already cleared active. Check the native lease owner in toggle and leave before consuming the existing state. Off-owner standalone calls have no armed camera. Discard an unpolled HUD instruction only on the next successful admission.

### 227. Supply v0.18.6 Photo Mode with its real window events for #53

Verified published main 73a2cfd8ebfd062300c8259465a0c2ee77288a12 and matching standalone bundle f6bb5326d3e5f3e898cb1b8a6111e16d9d7ab56f. On the installed camera, all four runs reported that Tab, the stock toolset key, was unavailable. Our actual window resolves Tab to 4194306 and C to 67. Off-device KeyNames.Code resolves those names to 0 and 99. Public Rust exports only set keys. They cannot route a press, focus loss, motion or wheel. The private WinMessageHandler expects an SDL event and the game keyboard list. Binding an individual key outside CX would bypass its settings updates, and translating a press to a toggle would skip its keyboard owner, repeats, text, drive conflicts, undo, pointer capture and panel rules.

Use PhotoModeService's original key callbacks with the active Interact key reader. Defer binding until the reader exists. On the separate branch, give the original free_cam.rs event handler direct access to window fields through free_cam/photo_input_bridge.rs and the photo_bridge.rs export. Supply the actual modifiers, key identities, seven raw movement bindings, physical keys, pointer, window dimensions and stock GUI hit. Expose just the existing keyboard descriptor lookup from platform/sdl.rs to both callers so CX still owns modifier rejection. Use the existing pointer_capture lifetime and return only the release belonging to the photo gesture. Keep all key handling, timeline actions, gesture rules, speed and look calculations in CX. No synthetic SDL event, separate window hook or client-side binding decisions. Keep original-game event forwarding intact. Path projection and the actual panel presentation are separate checks.

### 228. Supply the live Photo Mode path view for v0.18.6 #53

Verified published main 4414c4de0ef9895755cef0f81d57d9bcc516c18e and matching standalone bundle aa375f2d85e8d7565f24b3c477e81cb7ded332d5 before this exception. With only NWNAnalog test changes, the installed Vulkan scene drew the original PhotoPanel, hid it, restored it and accepted two K points 0.64000034 metres apart. The stock path and marker exports both returned zero. In free_cam.rs, on_screen returns before reading a camera when the original module is absent. No export binds that module or supplies a projector. The existing DB reader returns position and field of view only. The shell does not publish current near and private view dimensions. The SDL lookup would assume 1920 by 1080 for this 640 by 360 target.

Authorize only the projector source at that private read on the isolated branch. Use PhotoWindow.Bridge.cs, camera/photo_bridge.rs and free_cam/flight_bridge.rs to borrow the actual camera pose, view angle, dimensions, near and presentation size from the owning DB camera at request time. Scope the reader to the existing camera, player and thread lease. Use the original CX Projector::from_camera, screen operation, path sampling, guide drawing and key selection. Keep the original module path intact. No replacement math, synthesized game handles, persistent pose copy, shader change or other camera policy.

### 229. Use the standalone window's field inputs in the v0.18.6 PhotoPanel for #53

Before approval, verified published main 7e50339240d2797f10ae6a7612712adeb9de8038 against matching standalone bundle 74c67060d8bd709c67a966dc6297ff77a1698999 and the pristine release. With only a project test change, the real UiHost route pressed and released the field of view on the presented panel at 548,181. The panel requested the keyboard. Passing the actual Escape, Enter and keypad Enter values 4194305, 4194309 and 4194310 to UiHost.DispatchKey returned consumed three times, leaving that field active every time. PhotoPanel.Controls.cs OnKey compares private SDL constants and calls TextInput.Key with the original game's keyboard and clipboard. A partial alone cannot change those reads. Rewriting incoming keys or committing a value in the client would bypass the native field and its rules.

Authorize only the input reads in that one OnKey method on the separate branch. Bind its Enter, keypad Enter, Escape, Tab, up and down values and its existing TextInput field overload through PhotoEditor.Bridge.cs using the window's installed editor table and per-event clipboard. Keep the original SDL path, focus, text, nudge, commit, cancel and selection decisions in CX. Use the existing UiHost dispatch for pointer and text. Do not introduce a second panel, key translation, independent clipboard poll, or synthetic game event.

### 230. Bind v0.18.6 HotkeyServerLinkService to the accepted connection for #54

Before carrying forward the approved receiver access, verified published main c9ce709d918785bfd1c80d2678d1efba6b43be7c and matching standalone bundle 6b467ac0647ce3f2448ceca8b702058e32e7d128 against the pristine release. Compiling LiveServerLink with unmodified v0.18.6 found StartStandalone, ReceiveStandalone and StopStandalone missing. Initialize requires original game symbols. Its only Rust entry sets callbacks and then installs HandleServerToPlayerMessage. Calling on_inbound directly would set the live game message pointer, pass unrelated traffic to original-game observers and return success even for an unhandled envelope without a trampoline. The three private callbacks on the nonpartial managed type and the dispatcher inside that private Rust hook cannot be reached by an external binding alone.

Use only the approved connection lifetime, raw frames and CX UI event output. Expose the exact shared packet dispatch in isolated server_link.rs and declare the separate server_link_bridge.rs module in services.rs. Allow a partial declaration, share the existing /policy registration and contain standalone callback failures for the two unguarded unmanaged callbacks in HotkeyServerLinkService.cs. Keep lifecycle, binding and error reporting in project HotkeyServerLink.Bridge.cs. Preserve the original game hook, observer fallthrough, packet limits, policy containment and consent decisions. No new key capture, grant, fake message object, duplicate parser or per-area policy reset.

### 231. Keep v0.18.6 server policy on the accepted connection during area retirement for #54

Self-approved after verifying origin/main 6a2e62b419e92df77be9c5451ec5067f1dcebf42 and matching isolated bundle e08da2ac74b56d56c377336f0046ab382fcef39c against the pristine release. With the connection bridge alone, CX retained free.enabled through camera rebind but dropped it on all four installed departures (sessionDelta=1, held=False, sender=True). ReleaseSession must publish the real area departure. AlloyRenderer and CasterPass both reject retirement while GameGate.InModule is true. UiHostService.RefreshGate immediately calls ServerPolicy.Clear on that same edge. It is private and the class is nonpartial. Reading the edge ahead of CX would consume it and replaying held values would duplicate policy and lose the session.

Allow only the connection ownership input at that one Clear call on the isolated branch. HotkeyServerLink.Bridge.cs supplies the active receiver and consumes a single pending departure if disconnect already released the holds while the area was still open. Preserve the original gate, native panel sync, renderer and caster retirement. Keep stock clearing for modules without a device owner, normal startup and all policy and consent decisions. Test area first, disconnect first and an unconnected module.

### 232. Supply v0.18.6 accepted login and connection outputs for #55

Verified published main f852390c742ae7f79dc01f3a5947cc0cf439ecf3 and matching standalone bundle 4ba6c0d187a3f012a8f13ef920435bd01c180e64 against the pristine release. LiveServerLink cannot find AcceptStandalone or StopStandalone. The unchanged HotkeyHandshakeInit refused startup with real hook and frame owners. Project assembly metadata alone corrected the native packed version from zero to 18006 but the hook still declined. The original requires HandleServerToPlayerLogin and nine other game symbols. Calling private on_login would install an original-game message pointer and send output through engine memory. Calling Advertise alone would miss Rust's login and the unified managed reset. Capabilities retains private LoggedIn and Send for Refresh and Tell with no disconnect entry.

Carry forward only the approved login, existing device properties and contact callbacks and withdrawal. Share the accepted branch of isolated handshake.rs between the original hook and a named login_bridge.rs declared in services.rs. Share the private managed accepted body and add partial declarations on HotkeyHandshakeService and Capabilities so project HotkeyHandshake.Bridge.cs can bind the real outputs and detach them. Preserve CX's own collection, version packing, withdrawal values, login ordering, contact selection and session reset. With a managed callback only ServerPolicy.Clear clears policy. Use the existing OnClear consent callback. Keep the original game path and no-callback behavior. No fake message handle, advertised key list, replacement policy decisions or stored credentials.

### 233. Reuse the v0.18.6 NUI recorder announcement for #56

Verified published main 6e789bf23ceb597d7a78dd3c2cc8cd9f48b2bcd8 and matching standalone bundle 0dac4cbbe53e0bda2da12d50002663063908f9bc against the pristine release. Stock NuiFlush.Install returned unarmed without nk_sdl_render and the other original engine symbols. The existing bridge still recorded real server windows, but with a live context, GUI and NUI enabled the installed session collected zero cx_cap_nuirender entries. Even a partial cannot call the inline registration after the hook guard. Declaring another predicate or emitting the property from NWNAnalog would duplicate CX.

Self-approved only sharing that exact registration in a private helper in the isolated NuiFlush.cs. Leave the original call at the same point. NuiFlush.Bridge.cs binds the shared registration once, attaches and detaches CX refresh notifications for the GUI and NUI settings and refreshes on accepted owner changes, unwinding on failed admission. Use stock CxWindows.Init directly with the existing hook owner for its separate policy registration. No hook simulation, predicate changes, alternate drawing, changes to Rust or new game symbols.

### 234. Supply v0.18.6 NUI item image availability and literal appearance data for #56

Verified published main 3bbac260b39c00ac554ff4c70207aef337647446 with matching isolated bundle a842a3e50d6cbd8be7df3611f1c807e70ccb8acb. The stock NuiItemIcons.Init control registered both names but announced neither. RadialIcons.Init stopped at AurTextureFind. The game hook alone sets _ready and an original CreateItem pointer gates lookicon. All six installed owners in the previous two runs omitted both properties despite disclosed-item drawing. On an owner with the actual item inputs, the Rust parser accepted a helmet and its installed base row was known, yet the image path returned no image. The current partial can reach the parser, row check and FromIcon separately. It cannot supply the real rows to the original Prepare appearance branch or LookStandIn. The former reads the game's rules pointer and mints a game item, the latter dereferences the game's table. Publishing a fake item, declaring parallel versions and gates, or copying the stand-in policy into a bridge would bypass CX.

Self-approved only the existing #56 item and appearance-image scope. In the isolated NuiItemIcons.cs share the inline capability registration with actual readiness inputs and allow its original appearance branch and default icon read to take real row and icon data instead of the original object. Preserve the original game callers, lookup, disposal, capability names, versions, knob gates, row checks, Rust parser, composition and default icon decision. Keep context and catalog identity, item disclosure, appearance access, setting subscriptions, validation, image acquisition and release in NWNAnalog and separate project bridges. Supply the primary artwork without a second default selection. No model capability, alternate rendering, invented pointers or changes to the pristine release.

### 235. Self-approved #56 v0.18.6 standalone widget rendering and live hit input

Verified pushed main baf69bdb7c34b858aa6c85e6b86aadfad083b392 with matching isolated bundle b2028ac2a9a62c25bab14cb301845409eb00e21f before this exception. The unmodified Rust widget and hit initializers both declined without the original game. The installed GodotNui6 child accepted exactly one click through the real native queue, yet CX saw zero widgets, no counting, no armed hit service and no hit. The selected executable record places nk_context.current at 26424 while our native library reports 18720. The hidden/closed mask is 0x6000 versus CX's game value 0x4400. The existing window style bridge supplies neither these generated view reads nor the private widget callback and original-game id-list access.

Limit access to a project widget input bridge, the real queue's bind, flush and release, and separate Rust widget, hit and FFI bridge modules on nwnanalog/update-v0186. Permit their declarations, a scoped native field lookup in builds::offset for the bound Nuklear layout, and the smallest shared call sites in widget.rs and hit_test.rs needed to use the same layout query, cull, active hit, record, publish and watch operations with our live native inputs. Supply the actual context, field table, stateful and layout flags, window and element identities, row, token, image and synchronous draw callback. Restore parent capture on nested return, discard failed callback hits and clear per-owner state on release. No generated code edits, substitute hit tests, synthetic executable objects, original-game behavior changes or additional overlay services.

For the carry-forward on perf/alloy-renderer, reverified pushed 181d2fe747ac3dadce7bd629707ebc85d36bc577 and the matching b2028ac2 bundle before touching the isolated patch. The original widget and hit entry points again refused startup with the real host. The pending extraction had moved counters past the trampoline check and changed the game status test to Counting. A standalone caller cannot restore the original hook order or the predicate in take_status. Within this same widget scope, retain the original order by sharing only the two counter increments, retain the original trampoline check and add only the attached standalone owner to the status read. Keep the hit bridge private to the NUI modules. This grants no new game behavior, replacement hooks or other services.

### 236. Carry the #56 model window pointer input to v0.18.6

Verified perf/alloy-renderer checkpoints ba3eb2f827f462ad03d3997900b0a75720a6b6a0 and 6a39e772c972c6a7ef105d423122fbd0a2de1f1f on origin with the matching standalone bundle 3f898b4a15fb4060fe6b5aaa0c50857f92dd8abe. In both installed sessions the real Nuklear image and button reached CX. NuiImageSpot.PointerOn and OnWheel succeeded on the jar. The camera moved from x 1.7648873 to 1.5148873. OnPress with drag 1 and a 16-pixel held movement left AnyDragging false and the camera unchanged. The generated SDL read was absent. ServerNuiSession already supplies its own native pointer and captures on the window. A separate partial alone cannot feed OnPress or Turn, which read SDL directly. A 55/4 bind can also replace a target inside Serve without a structural window notification. Teardown does not end a drag. Writing private drag state, emulating SDL, or choosing and turning the view in the host would bypass CX.

Self-approved only the prior standalone model drag input for this release. Keep ownership validation and the view's borrowed horizontal position and left-button reader in the project NuiModelPointer.Bridge.cs. On the isolated update branch allow the smallest input and capture sites in NuiModelView.OnPress, Turn and EndDrag and release the same standalone loan on target teardown. Keep game SDL input and capture, original view selection, wheel, turn limits, orbit, policy and presentation unchanged. No held-image, card or capability changes.

### 237. Supply the #56 v0.18.6 held-image and card model owner at creation

Verified origin/perf/alloy-renderer at 078103e649a2fbde09473a0502eb976065fc177f with bundle c99e1f678b469af3e2006f91cb615e4b115dd5e7. In the installed control the window showed the real app:179 appearance, but NuiModelView.Show for that same key returned zero and the document received the CX refusal "game object source is not bound". The original Show has no context input. NamedInputs requires one for the real table. Reusing the widget texture would defeat the independent owned slot and linger. Changing Show to take an extra parameter as in the earlier release would also change the held and card callers.

Self-approved only the native owner input through the existing standalone partial declarations. The project NuiModelOwner.Bridge.cs supplies the admitted service context to the existing WindowContext field on construction. Reject conflicting or lingering owners before attachment, use CX ReleaseAreaViews at suspension and detach, and retain the independent contextless control. ServerNuiSession connects and releases that input with the held and card services. Keep Show, slot selection, model policy, expiry, render and game entry points intact. No CX source file edits, ownership of unrelated windows, new announcements or drawing changes.

### 238. Carry the #56 held-image session and native inputs to v0.18.6

Verified project b2779d119729549e27b5a7f381e83416998ea83c on origin/perf/alloy-renderer and matching separate CX bundle c99e1f678b469af3e2006f91cb615e4b115dd5e7. In both installed catalogs the unmodified HeldImageService.Initialize ran under a live NuiFlush and armed widget hits with item and look providers. The SDL reader was absent, RadialIcons.Init failed and CX registered no window. The only Window creation is behind this gate. The sealed non-partial service owns the private Frame, HeldState and Changed. The existing context, pointer and shared Show input cannot be passed there by a separate file alone. Sending a new window or running a host frame callback would bypass the CX service. Original DrawIcon rejected the available is_light without AurTex and _aurGet. The item and look inputs require executable object pointers or MintLook. Calling those functions without the original app manager is unsafe. The installed helm produced a 64x64 frame from IconFrames.Of with its source, but Size only accepts the game icon and Of(0) returned unknown. The equal base-cell size in this case is no proof of a frame. The existing CX image service already crops and composes these icons and TextRig accepts the resulting texture.

Self-approved only this release's held window lifecycle and native input sites on nwnanalog/update-v0186. Share setup and the original Window creation through a partial declaration. Supply the pointer and held art to Frame, Changed and DrawItem. Admit the existing icon source through IconFrames.Size to its existing Of call. Preserve the original game path. Keep all separable inputs, listener and window lifetime, owner validation, holds and read-only draw observations in project HeldImage.Bridge.cs. Keep the existing process-wide drag predicate through service resets as required by the earlier two-context trial. No duplicate drag registration. Keep CX's window band and fade, policy, pick, confirmation, cursor, offsets, scaling, model, sizing and drawing decisions. No changes to the game hooks, other services, capabilities or shaders.

### 239. Carry the #56 CX held-image capability registration to v0.18.6

Verified origin/perf/alloy-renderer at 24bb60d7ebf9f3c238baf210583738c8020ed28a and matching CX bundle 08c4dff132e4296b4f74c073a380ce352ceaba6f. Both installed trials attached the service to the real recorder with item, look and hit inputs. The Rust login path accepted the admission and sent drag, itemicon and lookicon once, with neither heldpick nor heldimage. Collect still omitted both after the actual window drew, including after a hide and restore. The only registrations are inline after the original SDL and radial symbol checks. A bridge cannot reach them. Advertising new properties from NWNAnalog would duplicate CX versions and rules. Holding the window ready during login would misstate whether drawing and pressing are available. Adding a second master Enabled listener had already caused duplicate refreshes during the drag trial.

Self-approved only sharing the two registrations in HeldImageService with a readiness callback on nwnanalog/update-v0186. Keep the game readiness, versions, knobs and hit gate. In HeldImage.Bridge.cs register once with the currently attached service and live bound recorder as the installation input. Subscribe to HeldImage changes for that session only. The recorder or stock drag service already owns the master setting notification. Preserve frame, press, login, disconnect and wire behavior. No other capability, service or shader changes.

### 240. Supply the #56 item menu font loader with its native file locations on v0.18.6

Verified project af61b8d3968b4fa49690e57afba6dd2449175229 on origin/perf/alloy-renderer and bundle 382ea31a8754a167cc2f2c672b012efd00d37fe8. The isolated session returned nui_skin (4905 bytes) and fnt_maintext (790424 bytes) through the mounted catalog. CX Handles read the same bytes from the two BIF locations and the CX parser selected 17 px. With those inputs active, NuiSkinFontLoad.Read still returned false for the font, naming the missing original resource manager, and Ensure returned zero. Its only lookup goes directly through ResLocate.Attach, Find and Locate. A separate file cannot pass an existing native location through that entry. Calling Declare in the host would take validation and face ownership away from the loader. The catalog's format-selection table kind is also distinct from a physical file kind for ERF and loose files.

Self-approved only a standalone file-location input at the direct ResLocate block in NuiSkinFont.Load.cs on nwnanalog/update-v0186. Project NuiSkinInput.Bridge.cs supplies the typed file lookup using the existing TexRegistry location owner with failure checks. Keep the actual file reads, SourceOf, parser, metrics, SFNT validation, declaration, refont, NWSync path and original executable lookup intact. No menu lifetime, announcements, keyboard, art rendering or shader changes here.

### 241. Carry the #56 server item menu owner and artwork input to v0.18.6

Verified a9c08ad09d5e6f1d35b32e1f2d71c8652f2089f8 on origin/perf/alloy-renderer and the matching isolated bundle 73014268834e353fe71b768562335b2bfd02df55. Both installed trials with the original ItemMenuService, CX-loaded retail font and real item catalog accepted the enabled Inspect row and its is_light resref. NewWindow opened the cascade but left MenuWindow null and the popup nonmodal. Init made it modal and drew text. DrawIcon requires the old engine's _aurGet and AurTex and submitted no icon. Unregister removed the window but left MenuWindow, IsOpen and menu=1 intact. Init adds a permanent registration and setting listener. A separate file cannot retire the private readonly MenuState, including the cascade's retained atlas, supply the window owner or bind the texture at the private painter. Calling Dismiss would send a server action.

Self-approved only a partial declaration and standalone state lifetime, shared policy initialization and capability registration with an installation input, and the native texture input to the existing icon draw in ItemMenuService.cs on nwnanalog/update-v0186. Keep the connection, popup and resource lifetimes in project ItemMenu.Bridge.cs. Use NewWindow and Close, the existing recorder's master notification and ServerWindowTextures for the icons CX paints. Retire the face, declaration, holds and grab when hidden. Preserve the server policy through suspension and release it on disconnect. Keep the original game path, cascade, menu rules, geometry, colors, command emission and shaders. No key changes here.

### 242. Carry the #56 server item menu navigation input to v0.18.6

Verified origin/perf/alloy-renderer at 21168db1fa79a1e60dfe60e1925bfcbdae116947 with matching bundle 4eb985796f8a67ff5c864a678184f893cb0a1203. In both installed sessions the test supplied the real inventory window codes to the popup's own CascadeMenu.WindowKeys. While the CX popup was modal and hovered on the enabled Inspect row, UiHost.DispatchKeyPumpSwallow refused Escape 4194305, Enter 4194309 and keypad Enter 4194310. All left the menu open with no event. The mouse still picked the same row. ItemMenuService.OnKey calls the static CascadeMenu.Takes before Menu.Key, so that gate still checks only the executable's SDL codes. A separate bridge can bind the instance but cannot change that gate. Sending substitute codes or handling the keys in the host would bypass CX.

Apply the previously approved physical key input scope after this new trial and checkpoint. Allow only the standalone key predicate at ItemMenuService.OnKey on nwnanalog/update-v0186 to use the existing per-instance TakesNavigation. Project ItemMenu.Bridge.cs binds the same window source and validated inputs as the radial menu via CascadeMenu.Bridge.cs. Keep the original executable path, Rust comparison, key dispatch, hover and activation, event emission and unrelated shortcuts unchanged. No key translation or other CX changes.

### 243. Reconnect the #56 hover card window, capability and resref inputs to v0.18.6

Verified origin/perf/alloy-renderer at 174ecfd982c572824899a3319910aa09f40d851d with matching bundle cbbe8bc2450cd89a6c2dc9a346bdf98504a32f38 before this exception. The unchanged CardService.Initialize created the AboveNui window with a live child hit on third. CardRegistry held a card and the presenter laid out two icons. ServerWindowTextures supplied is_light at 32 by 32, yet both DrawResref and DrawCropped declined the missing AurTex and only text was recorded. Unregister removed the window while both listeners and the policy remained. A new recorder with hit testing armed and no card popup still announced card=10. The original service's extra master listener caused duplicate zero withdrawals for item and look on both trials. Its private state, window construction, versioned Rust readiness and hardwired texture lookups are unreachable from a separate file.

Self-approved only the partial declaration, sharing the existing startup, single registration, listener inputs and window creation, and admitting native texture availability and IDs into the two resref paths in CardService.cs on nwnanalog/update-v0186. Project CardService.Bridge.cs binds the recorder, real area catalog, skin and texture holds, balances the card and font notifications, and retires the popup, presenter and server policy at their respective lifetimes. Keep the original game's tooltip hook, master listener and resource path. Keep the Rust predicate, original hover priority, layout, placement, sizing, crop, timing, drawing and shader behavior. No item subject, appearance mint, stock GUI or model changes in this exception.

### 244. Supply the #56 v0.18.6 hover card with disclosed subjects and item artwork

Verified origin/perf/alloy-renderer at 6c64c546869703dcfa9999c2e5ba4d7e8f7122c7 with matching isolated bundle e9d98dc5a7cac6fc4398d55adb741a54475bc4bc before carrying this access forward. On two installed admissions the CX presenter requested server item 16f1. The title and stack were available on the player record and the retained artwork was keyed by client ID 800016f1 only. A subject-free @item:16f1 in the actual popup still drew six vertices with only the retained art present. A raw lookup cannot supply the subject and a retained icon is insufficient proof of current disclosure. The original game data provider calls RadialIcons.Item, which dereferences its app manager slot before the first null check. Do not invoke that pointer path here.

Use the existing CardPresenter.SubjectOf input and the project item-image binding for CX's native object ID. Limit this access to the current server connection's subject records and the current area's disclosure check at the existing ItemArtwork.ForHandle input during card drawing. Keep the project's private test observations and preserve the session's original debug policy state across area suspension. The original presenter chooses the subject, builds views and expands fields through CX. RadialIcons.Draw continues to request the actual item layers on each draw. No additional upstream edits, appearance mint, new hit handling, manual view invalidation or substitute items.

### 245. Bind the native #56 hover card appearance input on v0.18.6

Verified origin/perf/alloy-renderer at 3f198f8c803a2286a934989273c44db8c25aae90 and its matching e9d98dc5a7cac6fc4398d55adb741a54475bc4bc bundle before this exception. The installed two-login control drove the original malformed look path, then supplied the real server appearance provider and the matching ihelm_001 source. CX laid out the key and produced a resident layered NUI image with two by two cells. No CNWCItem exists for it. The original Sync fixes the factory and destructor to pointers. A valid MintLook calls LookRowsKnown through the unavailable rules slot, then builds a game item. Draw dereferences the item's cells and GUI icon. RadialIcons accepts only an item handle or GUI pointer at its cell draw. The live NUI image API would apply different enablement, compose a second raster and admit a default for a failed mint. A project-only reimplementation of collection, validation or drawing would violate native ownership.

Self-approved only the following inseparable typed inputs on nwnanalog/update-v0186. In CardLooks.cs allow a partial declaration, the typed collection at Sync and source at Draw, and share the existing reconciliation body between real pointers and project-owned layers. In NuiItemIcons.cs share MintLook's existing parse, row validation and refusal path with a supplied appearance row. In RadialIcons.cs expose the existing standalone cell draw to the same typed layer source without an item handle. Keep all owner checks, publication and release in project bridges. Preserve original-game calls, collection, generation checks, failed mint retention, cell cropping, palette and layer ordering. Allow read-only popup observations for the established private checks. No substitute item, texture handle, composed NUI raster, extra hover input, model or shader change.

### 246. Restore the #56 modelview registration lifetime for v0.18.6

Verified origin/perf/alloy-renderer at a5cac23fcaf314fd84b0be2ab3147eff2e683dab with matching isolated bundle 3cbc8703e826427be52916e773f835bfd7770a3e before this exception. Calling the original NuiModelView.Init on the installed Vulkan device stopped at the missing original application manager in NuiModelDoll.Init. It registered neither the frame nor the capability. The existing standalone frame with a real server-bound context rendered the installed jar through the card and retired the actual scene. The two accepted logins sent no modelview property, including on master and model setting changes. Collect had no entry while the model was visible. The original version and knobs are inline behind executable readiness. A bridge alone would have to repeat the gate, or set Ready and wrongly admit the engine's shared pointer and image loader.

Carry forward only the modelview registration exception. On nwnanalog/update-v0186 share the original registration in NuiModelView.cs through a readiness input. Retain version 9, both original setting checks and original game initialization. Project NuiModelSession.Bridge.cs and NuiItemInputs.Bridge.cs supply the installed viewport, creature and appearance providers and matching live recorder, disclosure and look bindings without requiring an area at login. Balance the model-specific listener at device lifetime. The recorder and drag service already own the master refresh. No additional frame registration, image loader, drawing or protocol changes.

### 247. Connect #56 v0.18.6 NUI feedback to the real recorder lifetime

Verified origin/perf/alloy-renderer at d34fe31dc113a128fbeea7b9a9c68c2437e73c8e with matching isolated bundle f9dec29df78ff949b534e7b1ac34cb0a76772989 before this exception. The original NuiHapticsService.Init created the two overlays but could not chain nk_sdl_render. Pressing the installed third button gave 30 feedback vertices and no shadow. A second trial supplied the live context directly to SnapshotContext. The existing bound offsets matched. CX returned the full shadow through collapse with an unchanged bottom of 276 across all three states. The original constants 0x4400 and 0x10000 do not match this Nuklear library's hidden/closed and minimized bits 0x6000 and 0x8000. The public snapshot also lacks the private capture gates, hydration and reset paths. The class is not partial and its windows cannot be retired or registered again through the original Init.

Self-approve only the partial declaration, sharing the existing window registration and supplying the actual context slot and two flag inputs to CaptureLive and SnapshotContext in managed/Services/Nui/NuiHapticsService.cs on nwnanalog/update-v0186. Keep the original executable inputs and behavior. Project NuiHaptics.Bridge.cs owns the binding, validation, read-only checks and balanced release of the original callbacks and transient state. NuiFlush.Bridge.cs supplies the live queue before clearing it. ServerNuiSession.cs supplies the original press, motion, release and cancellation inputs. No replacement sounds, shadows, press decisions, hit tests, window walks, loader or draw logic.

### 248. Give #56 v0.18.6 window placement the live server queue

Verified origin/perf/alloy-renderer at 585e70b06dbd028d5dbe1ffda14511ecb6581caa with matching isolated bundle af1e914eb5957c72546518ab60b5d8934bf90f2c before this exception. RendererSession called the original NuiWindowPlace.Init, including its CX window callback. With all applicable settings enabled, the original getter returned zero snap rectangles for the open 420 by 180 server child. Two real draws left a 680 by 390 window unchanged on a 640 by 360 surface. Rust requires executable class rows and SDL's context. Its only render entry is the original JsonWindow hook. The viewport comes from the game's screen symbols. A separate native query in nui/context.c measured active, left button, clicked and delta at 18712/364/372/476 instead of 26416/268/276/348. The existing widget layout and the exported init, placing and rectangles functions cannot deliver these fields or start a frame. Shift suppression takes only SDL modifiers internally. The test override is not a live input.

Self-approve only the queue lifetime and inputs on nwnanalog/update-v0186. Use project NuiPlacement.Bridge.cs, Rust window_place/placement_bridge.rs and hot/placement_inputs.rs. Limit existing files to module declarations, native admission and sharing the original per-sequence render, window getter and visibility masks in window_place.rs, hot.rs, the four layout reads in the existing widget bridge, and sharing the original snap modifier check in ui_input.rs. Call the original pass from the server window builder with the actual context, viewport and window modifiers. Reset the placement state on owner change. Preserve original game execution, the CX rectangle callback, tracker, grid, snapping, fit ledger, bounds writes and feedback. No synthetic game layout, generated file changes, replacement rules or other placement systems.

### 249. Admit the #56 v0.18.6 native placement callback without an executable host

Verified origin/perf/alloy-renderer at 1c2177fd9b7de293c1c89453969973bdffbdae8f with matching isolated bundle 8117698d547ca06a9a901e1a2cb2e52e5d9eb1ac before this exception. With the original managed registration, a genuine hook and frame owner, and validated native placement fields, the installed run refused the first queue attachment in RecorderCapabilityCheck. The exported cxrs_nui_place_init never delivered its rectangle callback. with_ffi_host_ctx calls runtime/service.rs with_host_context, which returns None before the closure whenever there is no recognized game image. The existing standalone case inside window_place::init was unreachable. Also WindowSnap.GridShown still calls snap_suppressed with SDL modifiers while the native pass had the actual modifiers. The quickbar sample is only delivered by the active custom bar.

Self-approve only the placement registration at cxrs_nui_place_init in rust/cx_ffi/src/nui/hot.rs and sharing its existing callback store in window_place.rs on nwnanalog/update-v0186. Use the same managed callback. Keep the normal executable path, host validation and all other services intact. Let the original snap_suppressed in ui_input.rs consume the bound queue's actual modifiers for both the pass and its grid. Keep separable registration and inputs in the placement bridges and the client window sample. Release the placement binding when the last server window withdraws. No changes to the original modifier rule, placement decisions, grid or test overrides.

### 250. Supply #56 v0.18.6 server window input to the original CX loading service

Verified origin/perf/alloy-renderer at f3de88637b3518ae3b367dcb0baa286d2d3110e4 with matching isolated bundle 86fc62cded48491e3993713b4a3549c3a234e0ef before this exception. With the live game gate and loader enabled, the installed GodotNui6 root produced zero active slots on construction and first Tick, and zero holds. Its event script waits for open before sending the 17 binds. The new NWNAnalog native JSON input passed the original Rust reader on the actual nested list and other binds. It cannot reach hydration through the exposed status, rectangles or plan. The existing standalone document bridge only enters policy admission and tick. The executable hooks require JsonWindow fields, a C++ update deque, class rows and an SDL context. A window serial is never an executable object.

Self-approve only sharing the native scanner admission, update inputs, closed write and render and rectangle context in rust/cx_host/src/services/nui/hydration.rs on nwnanalog/update-v0186. Keep all separable access in hydration/hydration_bridge.rs and the standalone document, FFI, widget and NWNAnalog bridges. Bind the genuine native JSON only for admission, the existing ordered server updates before drain, actual close state, panel bounds and live queue sequence, with ordinary serial checks, release and teardown. Keep open delivery during the hold. Preserve executable behavior, original logic, HUD and policy decisions, clocks, limits, hash, bind scan, state transitions, clip selection and overlay drawing.

### 251. Connect the #56 v0.18.6 scrollbar behavior and drawing pair to the native queue

Verified origin/perf/alloy-renderer at 2f7d0104710c44fba17c828cf8ad2561b2eee447 with matching isolated bundle 685201780cd51fee8a5770ec5686deb8ff09e3e2 before this exception. The NWNAnalog header and managed bridges supplied the actual two functions and mouse fields. With the active hook owner the original RustHost.NuiScrollbarsInit returned false. The installed GodotNui6 2000-row list jumped straight to row 4 with smooth on, then stayed at 4 without further input. with_host_context requires a recognized game and both generated symbols require executable addresses. The native exports have individual math probes but no registration of the private paired callbacks. Nuklear rewrites the cursor between behavior and draw and its style callbacks receive no cursor. Placement releases its fields on suspension. The click sound also uses an executable-only PlayGuiSound.

Self-approve only a child bridge declaration in rust/cx_host/src/services/nui/scrollbars.rs on nwnanalog/update-v0186 and the click cue connection there to CX's existing UI audio output while the standalone pair is bound. Use scrollbars/scrollbar_bridge.rs, the existing widget field bridge and NWNAnalog's NuiScrollbars bridges to provide the queue lifetime, actual mouse offsets and original handlers through the CX hook manager on the project's own nwnnui library. Release hooks, latch and glide state with that queue. Preserve original executable initialization, callback pairing, settings, sound decisions, motion, geometry, wheel and drag processing, draw and all other services.

### 252. Supply #56 v0.18.6 native scrollbar visibility inputs through the existing bridges

Verified origin/perf/alloy-renderer at 71b39d399f386a393ddccc1d04bb9fb36796df6e with matching isolated bundle 21e441dfaff665ee3d346cd417afdb6c2971cc17 before this exception. The project supplied both real Nuklear panel functions and their layout. RustHost.NuiScrollbarHideInit declined without the executable. With HoverBars enabled the installed list stayed at alpha 255 for eight spaced frames after departure. The earlier pair starts inside the scrollbar and cannot see the pre-call panel, style, target or command range. Executable style offsets differ from the native context. The original registration depends on the executable identity and both generated symbols.

Self-approve only extending scrollbars/scrollbar_bridge.rs and widget/widget_bridge.rs on nwnanalog/update-v0186 to register CX's original two panel callbacks on NWNAnalog's own native functions, bind the verified style and size fields, validate the existing buffer and panel offsets and release all corresponding references and fade state with the queue. No additional edits to original CX files. Preserve CX's fit, hover, alpha, timing, scrolling and command processing, including ordinary executable startup.

### 253. Bind #56 v0.18.6 indexed NUI solver registration to the project's Kiwi library

Verified origin/perf/alloy-renderer at 10a478704c55ef38650822355ff521578d6aaeb5 with matching isolated bundle f5a7757c26b4e7cd0e2fc4c8ae84caa5f0f0030e before this exception. The project compiled real release Kiwi methods and CX's unchanged exception frames. On the active standalone widget queue the original RustHost.NuiSolverInit declined with nui.solve enabled. The executable key required at runtime/service.rs:134 is absent. The public optimize callback and HookService.InstallAt cannot supply solver.rs's private substitute trampoline, notice and index lifetime. The public core Cassowary solver has no such index registration.

Self-approve only a child module declaration in rust/cx_host/src/services/nui/solver.rs and a separate solver/index_bridge.rs on nwnanalog/update-v0186 for the real substitute callback and original, registration with the active queue, notices and release of that queue's index state. Supply the native addresses, records, controls, CX optimize thunk and actual server layout constraints from NWNAnalog. Keep the executable initialization and all solving, substitution, checking and indexing behavior intact. This scope does not authorize changing the fast solver, error reporting algorithms or the original checkout.

### 254. Register #56 v0.18.6 Rust Kiwi lifecycle and native group identities

Verified origin/perf/alloy-renderer at 8a0d2ea8b2dd4d5408e25f3b333153dfaa97ad15 with matching isolated bundle e203ff74d1f4e3bd353edfa4f94371a9b4a951f4 before this exception. With the actual indexed solver and Kiwi inputs in place, an isolated CX settings file set perf.enabled at boot. The original RustHost.NuiFastSolverInit failed with all five CX thunks present, zero originals and no Rust constraints or suggestions on GodotNui6. The normal executable key, symbols and game group types are absent. The public callbacks cannot register the real owning types or arm the lifecycle and destructor. A separate SolverImpl allocation has no fixed offset from its owner. Use an embedded member and actual native row and column constraint methods on NWNAnalog's groups to satisfy the unchanged check.

Self-approve only a child module declaration in rust/cx_host/src/services/nui/fast_solver.rs and separate fast_solver/group_bridge.rs on nwnanalog/update-v0186. Bind the original private lifecycle installer, non-deleting destructor, notice and registration state to the project's own Kiwi methods and active queue. Accept the real compiler-generated owner type pointers and common member offset from live groups before their first edit variable, expose tracked count for release checks and retire the registration only with no remaining solvers. Preserve CX's boot and live settings, ownership predicate, solver, rebuild, check, replay, native exception frames and executable behavior. No game objects, generated source changes or synthetic type identities.

### 255. Bind #56 v0.18.6 CX layout error capture to actual Kiwi rules and server IDs

Verified origin/perf/alloy-renderer at b243793111c240320f3ee1d0776d78119c1a06cf with matching isolated bundle 83901df7ba1af989446de0bf49f319ebec2c844e before this exception. On a live installed widget queue with Explain enabled, a valid HookService and notice callback, RustHost.NuiLayoutErrorsInit returned false despite the available after-optimize pointer. The executable key is missing. The original registration needs KiwiCreateRow, NuiHandleError and game vtables. An external bridge can supply the real method and share CX's optimize thunk, but cannot bind the private handlers, originals, capture, group field reads or ID list. The game offsets and vtables are invalid on NWNAnalog's Group, Box and window. The self-check export hardcodes example data.

Self-approve only a child module declaration and narrow native input lookups in rust/cx_host/src/services/nui/layout_errors.rs on nwnanalog/update-v0186. Keep standalone hook registration, queue ownership, actual group and element fields, variable addresses, JSON IDs, notification callback and release in separate layout_errors/error_bridge.rs and project bridges. Bind the real Kiwi createRow and after-optimize callback, the active window and its native exception message. Share CX's existing walk, proof, reporting, settings, throttling and counters. Do not change game behavior, generated layouts, solver decisions or diagnostic text. Preserve the pristine checkout.

### 256. Bind #56 v0.18.6 CX inline color hooks to the active Nuklear queue

Verified origin/perf/alloy-renderer at e8a34c84185e4f4eeeb039e8ffc3eb7aa1dbd837 with matching standalone bundle 4ef57c76148fc489c4937c7d304e6981b00b16d5 before this exception. On the installed secondary-display queue, even with the five native addresses exposed and colortokens enabled, RustHost.NuiColorInit declined without the game executable key. The actual font still measured 100.60403 for tagged Hi versus 14.154362 for Hi and the explicit CX Width call. The latter and Plan cannot register the private callbacks, trampoline slots and context in color.rs. Calling them separately at every site would duplicate CX's handling of edit regions, wrapped blocks, command offsets and glyph submission. With the installed table mapping 128 to U+20AC, direct Plan kept ffc8c8c8 instead of ff6c6f80. The game-only encoding lookup in codepoint_of cannot read the existing session input.

Self-approve only a Windows child module declaration and one scoped codepoint input lookup in rust/cx_host/src/services/nui/color.rs on nwnanalog/update-v0186. Keep the native function, queue, session codepoint and release bindings in color/color_bridge.rs and the separate project bridges. Register CX's own width, edit, text block, clear and draw-list text callbacks on the actual Nuklear library. Leave recognition, mapping, measurement, wrapping state, per-piece placement, settings, clearing and original game behavior unchanged. No generated changes or edits to the pristine checkout.

### 257. Bind the original #56 v0.18.6 /nui report through its public status slot

Verified origin/perf/alloy-renderer at 92de86386940601715a1ba3e0c3c24c5d389955a and matching standalone bundle 7128d2674b1bad383dca9e3c4924f6b8c58341b8. The isolated --nui-status-original client with Settings.Load, UiCategory.Declare and real HookService reported a 324-character settings list with commands enabled. NuiService.Initialize registered the correct report but then tried all the original executable services. With no matching game executable, the solver changed from healthy to broken, counting stayed off and two feedback windows were registered without a queue. Standalone initialization needs a healthy solver and registers the feedback pair for the real context. The default closed command gate correctly declined /nui.

Self-approve only project-side access in NuiStatus.Bridge.cs to bind the exact private static string NuiService.Status() callback to the existing public NuiKnobs.G.Status slot during standalone registration. The original class is sealed and non-partial. Keep the group, command, gate, counters, formatting, resets, chat reply, game behavior and both CX trees unchanged. No new command, private field access, replacement report or separate status state.

### 258. Carry forward only the #46 v0.18.6 Interact window key inputs

Verified origin/perf/alloy-renderer at fd68430f676420b5206f6f71ed6e1fb45356d2e6 and matching standalone bundle 7128d2674b1bad383dca9e3c4924f6b8c58341b8 before this exception. StartupCheck --interact-original used map_shortcut_check.gd and the actual KeyNames.WindowKeys reader. F9 round-tripped as 4194340 while KeyNames.Code returned 0. An open transition door in the original CX test world received no action on this press. Ctrl was 4194326 and the original IsModifier reported false. The original door, transition, activatable and saved settings suites passed. InteractInputs.cs already has the window keys. IInteractWorld exposes no such input and InteractInput's private state reads the one-argument methods directly at KeysChanged and KeyDown. A separate extension cannot inject the window into these calls. No SDL translation, private cache writes or global replacement permitted.

Self-approve only the existing #46 scope for these two reads on nwnanalog/update-v0186. Keep the optional world interface and access to the existing KeyNames parser and modifier test in managed/Services/Interact/InteractKeys.Bridge.cs. Permit only the two call sites in InteractInput.cs to supply their active world to those reads. Leave InteractCore.cs, the original engine world, registration, chord priority, consumption, Rust gates, classification, selection, queue, feedback and action decisions unchanged. No feedback lifetime hook in this exception.

### 259. Carry forward only the #46 v0.18.6 standalone Interact feedback lifetime

Verified origin/perf/alloy-renderer at f49672ed9b50ae49b1649865e34c2d24bbe2fd4c with matching standalone bundle 2bd57ea13acffa04fbd8d5b246df56865f501f70 before this exception. InteractFeedbackCheck exercised unchanged FeedbackLine.Register, a CX press refusal and the installed Vulkan presentation. Capturing the actual window and calling UiHost.Unregister removed it. Reopening immediately still drew the same 312 text vertices without another message. Repeating with public TextRig.ReleaseFace removed the measured 24px interact owner, yet reopening drew all 312 vertices and reacquired no face. Register still sees the previous held size. There is no public reset of the line, batch, timestamp or held size. The class is nonpartial and this data is private.

Self-approve only the partial declaration of FeedbackLine on nwnanalog/update-v0186. Keep the standalone lifecycle in alloy-host/InteractFeedback.Bridge.cs. Permit calling unchanged Register, retaining and unregistering its exact window, unwinding failed registration and retiring the standalone line, batch, timestamp and held face on release. Preserve the original game startup, Show, sizing, timing, rendering, input, queue and all Interact decisions. No other service or source edits authorized by this exception.

### 260. Self-approved #46 v0.18.6 raw Interact object and roster inputs

Verified origin/perf/alloy-renderer at cdc61a47e7ff2adf811c11bc77f3950da512a45f and matching standalone bundle 7d3335922697cc4024caefd38026a16c9233b00d before this exception. The backend fed already classified Things to IInteractWorld.Things. Its AI, loot, master, roster, attitude, bag, item and trigger decisions overlap CX. A separate RawInteractProbe in the installed StartupCheck build tried the unmodified readers with raw position, flags, roster and vertices. Read and ReadTrigger failed CS0122, TabTargetService.Dead(short) failed CS1503 and PlayerIdentity.IsPlayerCreature(id, roster) failed CS1501. Even a partial alone cannot provide the original CGameObject, CNWCObject, area casts and player pointers. Rust dead_of dereferences CNWCCreature. No engine memory or object handles may be fabricated.

Permit only the shared input sites of InteractEngineWorld.Refresh, Read and ReadTrigger in InteractService.cs on nwnanalog/update-v0186 to accept real disclosed scalar fields and borrowed polygon data, and the PlayerIdentity.PlayerOf roster walk to accept real player creature IDs. Keep the original type switch, filters, classifications, roster bound and decisions in CX. In tab_target.rs share only the existing dead_of AI flag predicate, with a separate Interact FFI bridge module and its declaration. Put raw access in named Interact bridge files. Retain original game reads and behavior, server disclosure, identity and lifetime checks. No changes to selection, actions, camera, target ranking, renderer, generated views or pristine source.

### 261. Self-approved #46 v0.18.6 game binding inputs for CX conflict warnings

Verified origin/perf/alloy-renderer at 8abb6d0b0b91f674ffceaae64abbc065f4c20ac4 and matching standalone bundle 3400a1123970ef9befed10aa5f0caa08447703f2 before this exception. The installed keymap exposed 51 rows and W (87) as binding 101, action 90, reference 52976, Drive Mode Forward Run. RawBindingProbe called the unchanged InteractEngineWorld.GameKeyAction on the same W and received null. GameKeymap.ActionOf without the original ExoInput returned zero. A separate probe with live-format key slots and description inputs failed CS1501 and Name failed CS0122. The SDL scancode reader, linked description nodes, rules table and TLK calls require the original process. The Rust drive reader also depends on that process and covers only drive actions. IInteractWorld alone leaves the duplicate scan in cx_interact_data.gd.

Permit only GameKeymap.cs on nwnanalog/update-v0186 to share its existing Action, ActionOf and Name operations with the current window's real key slots, ordered full bindings and actions, table cell and localized text. Isolate input access and the two description sources in a named keymap bridge. Preserve the original game calls, slot and action limits, first match, walk limit, modifier handling, spelling, key conflict priority, settings and acceptance behavior. No manufactured game records, replacement lookup or changes to the original checkout.

### 262. Self-approved #46 v0.18.6 Interact press inputs

Verified origin/perf/alloy-renderer at 43c1a567d7ec3fad4fd1993645bc5440be0dd621 and matching standalone bundle 156713282a4f4d2345853976d5645effe7aa7515 before this exception. Direct InteractEngineWorld reads on the installed build returned an empty queue, invalid crosshair and false sight without the original panel, player and area pointers. A separate raw input probe failed CS1955 for Crosshair and CS0122 for EyeHeight and MaxActionQueue. The NWNAnalog receiver retains all server actions in order. The previous press path exposed every row, while RefreshQueue admits the current action and at most 64 following it. The host also duplicated the hover gate and one-metre eye offsets. Lock is publicly readable and requires no change.

On nwnanalog/update-v0186 permit only an optional native press source in InteractEngineWorld, its declaration and shared input sites for Crosshair, Sees and RefreshQueue. Bind actual current and queued action fields, the live hovered object ID and the existing CX area walkmesh ray in a named press bridge. Keep eye height, button admission, action camera gate and queue bounds in the original CX methods. Release the borrowed press data on all exits. Preserve the original game path, hit query, lock, Rust selection, cancellation and server authority. No fabricated player, panel or area, no new targeting mode and no changes to the pristine checkout.

### 263. Self-approved #46 v0.18.6 Interact keyboard admission

Verified origin/perf/alloy-renderer at 6c9563c4b814d3728af4fc7f5ef59b07ab3e3894 and matching standalone bundle 6c8512321cc81fd580787029b2d57fd5ef593f7c before this exception. InteractKeyCheck.CheckWindow twice observed module=True world=True photo=False app=0 free=False with a press source and an admitted window chord. InteractEngineWorld.KeysFree reads the original app directly after its module and Photo Mode checks. No separate extension or current press input can reach the remaining original-game pointer reads. The host's own Photo Mode veto duplicates the Interact decision.

On nwnanalog/update-v0186 permit one optional input read in InteractEngineWorld.KeysFree after the original module and Photo Mode checks. InteractPress.Bridge.cs may expose only whether this press is still active after actual actor, area and CX window admission. Keep press lifetime checking independent of refusal. Remove the host photo decision. Preserve original game pointers and checks for the game, Photo Mode, Rust gates, chord arbitration, key release, repeat and all action behavior.

### 264. Carry forward only the #47 v0.18.6 PartTable water input

Verified origin/perf/alloy-renderer at 50c94a022a2bec6902a10790ef9cbe0e2d0ba269 and matching isolated bundle dd43ba4ee07e85eebc3e97aebf363a5ec1c18d3c before this exception. Original PartTable.Resolve in StartupCheck --water-original with the stable Rust library returned false. Native.Sym(SymbolMap.EnableBumpyWater) returned zero and BumpyWaterResolved and BumpyWaterOn both stayed false. The Windows resolver only asks for the game's export. The existing LiveWater.cs bind and release both fail CS0117. A separate PartTable declaration reading BumpyWaterResolved failed CS0260. The previous #47 scope requires PartTable itself to own this input and forbids assigning its internal pointer from the host.

On nwnanalog/update-v0186 self-approve only the partial declaration in managed/Alloy/Scene/PartTable.cs. Keep the bind and exact-owner release of the pinned live graphics.water.shiny setting in a named PartTable water bridge. Refuse null, duplicate and foreign ownership. Preserve Resolve and original startup, BumpyWaterResolved, BumpyWaterOn, recipe classification and reclassification, mist, water and fluid settings, passes and shaders. No other symbols, simulated engine services or changes to the pristine checkout.

### 265. Carry forward only the #49 v0.18.6 native target frame callback registration

Verified origin/perf/alloy-renderer at cce3e0283dba26a2b3bff43d793430ed4d20d99f and matching isolated bundle 22104b16754e01c134c2004377ddcc3996871c00 before this exception. TargetFrameCheck.Original ran TabTargetService.Initialize without a game executable. There was no target callback, lock or readiness. MouseAimCheck repeated RustHost.TabTargetInit on both installed visits with the actual Wizard, the mouse action owner and aim reader live. Both still refused. The original camera/tab_target.rs init at 1764 requires GetGameObject, executable classes, symbols and hooks before it registers the frame. A separate Rust crate linked to cx_host could read stats and lock but failed E0603 on on_frame_end and E0425 on window_present. No free-standing project binding can register the original private handler.

On nwnanalog/update-v0186 self-approve only a child module declaration in rust/cx_host/src/services/camera/tab_target.rs. Keep the export and attachment to the real unsealed frame registry in tab_target/window_bridge.rs. Require the standalone build, existing aim registration and no duplicate. Register the unchanged private on_frame_end at the original PostPresent priority 61. Use the existing managed partial service and the live renderer's hooks. No replacement frame tick, readiness override, selection, input dispatch, state injection, executable hook, generated code or pristine source change. Area admission and any further necessary access require their own demonstrated scope.

### 266. Carry forward #49 v0.18.6 window prompt ownership, key input and Preview release

Verified origin/perf/alloy-renderer at 2fea6729bb478eb513bf1d78b08e40d358d39099 and matching isolated bundle 8d4f5e8b9450c8728eebffdc20e20856e63ab9ec before this exception. On both visits in each installed catalog, the registered frame, actual Wizard, active aim reader, door hover and spell 14 reached WindowAction.activate but it refused without a bound Tab owner. A separate Rust binding to bind_tab failed E0308 because on_activate takes a game action pointer rather than the owner, serial and native action predicates. The release probe failed E0603 on resolve_pending, E0308 on resolve_cursor_or_self with the live WindowAction and E0624 on prompt. The original private WinMessage handler needs an SDL event and keyboard state. The standalone owner has physical key events and an action serial. It cannot supply a game action address, SDL events or CClientExoAppInternal.action_target. Passing a cursor click alone would skip CX's existing self-cast decision.

On nwnanalog/update-v0186 self-approve only the window lifecycle, key and action inputs needed to run these existing handlers. Keep the typed action and key access, sealed frame and owner checks, release and exports in tab_target/window_bridge and the existing mouse_look/target_bridge.rs. In camera/tab_target.rs allow the minimum shared input sites for readiness, pending identity, activation, arm, key dispatch, release, clear and fire. In camera/mouse_look.rs share resolve_cursor_or_self with a synchronously borrowed current prompt. Use real physical keys, focus, UI gates, modifiers, matching serial, current hover, allowed pairs and the existing fire callback. Drop stale input on withdrawal, loss of focus or teardown. Never retain borrowed prompt data or give a serial to a game-pointer API. Keep the original game path, timing, decisions, chord and cast rules. No forced readiness, synthetic objects, separate key interpreter, duplicate self-cast rule, selection or camera implementation. Area selection, clicks, queue, attack and frame object access require their own demonstrated scope.

### 267. Carry forward #49 v0.18.6 live candidate, lock identity and aim inputs

Verified origin/perf/alloy-renderer at dfbace6932feb703c229bda6ff856d4950693d6c and matching isolated bundle d33cce6bf9afbbf2c5a70fb1f9c7f5b91742d589 before this exception. Both visits in both installed catalogs accepted the physical release and advanced CX cycles with Objects enabled and the All filter. The real Wizard, visible door under the cursor and working aim projection were present but the lock stayed zero. ResolveTarget had no game object. The original pick_for_filter exits without the game module and app before reading any candidate. A separate crate failed E0425 on window_area and E0603 on pick_for_filter, creature_tracking_for and set_lock_with. Even a child module cannot supply the game addresses, party panel, CNWCArea object list and CClientExoApp lookups these handlers read directly. The existing action bridge cannot make a disclosed object into a game pointer.

On nwnanalog/update-v0186 self-approve only the raw window reader and lock identity access needed by selection, aim_point and the existing fire_at_lock operation. Keep access, callback lifetime and physical field reads in camera/tab_target/window_bridge, using the admitted owner, live scene, controlled player, ordered objects and party IDs, two actual disclosure lifetimes, native camera and present extent. In camera/tab_target.rs share only the required object, party, projection, selection and lock read or lifetime sites. Preserve both the game access and CX's existing resolution, visibility, eligibility, ranking, filter, ring, tracking, cast and camera rules. Reject a stale disclosure on refresh and before use. No synthesized addresses, second selection pass, generated code, change to the original game, or alternate click, combat, highlight or frame implementation. The remaining frame, click and combat dependencies need separate proof.

### 268. Carry forward #49 v0.18.6 PostPresent lock, actor and highlight inputs

Verified origin/perf/alloy-renderer at a5f57b286f7a739dc8f862b3b02e6a041df0862b and matching isolated bundle c38ff78cc12fe3e40ee05562bdb09f0dca4980b5 before this exception. On entry and re-entry in both installed catalogs the real door lock, active turn mode and Interact result were present. The first actual PostPresent cleared the lock without one area read. The original camera/tab_target.rs on_frame_end checks the game module and app before any target lookup. The standalone reader, key and activation connection cannot supply their addresses. A separate Rust crate failed E0425 on window_present and E0603 on on_frame_end, observe_attack_target, pick_nearest_hostile_live, check_tracked_queue, hilite, un_hilite and feedback_bridge::read. Calling a second selector or maintaining the lock in the host would bypass CX.

On nwnanalog/update-v0186 self-approve only the native input and output sites required to run the same PostPresent handler. Keep access in camera/tab_target/window_bridge. Bind the current window and player, existing MouseActor and area facts, projection, party, disclosure identities, combat, attack observation, actual override and palette RGB, exact highlight and mouse-over/off callbacks. In camera/tab_target.rs share only the necessary game or window object access for the frame, tracked target validity, in_view, attack observation, retarget candidate reads, highlight publication, release and associated lock lifetimes. Keep the game path and CX's follow, invalidation, retarget, timing, filtering, combat, highlight and camera decisions unchanged. Never use a stale row, fabricated address, alternate frame loop, second colour selector or synthetic game action. This is not permission for attack dispatch, action queue cancellation access, click handling, changes to other CX services, generated sources or the pristine checkout.

### 269. Carry forward #49 v0.18.6 standalone default-action and party portrait inputs

Verified the project push on origin/perf/alloy-renderer at e5f32c3bbea2c50a3db6d453a62c743b1d150ba1 with matching standalone bundle e12fd04e791625a95a613e30f7cd07d6a5f570d8 before this exception. In all four installed visits TabTargetCore.Click on the disclosed door returned LockOnly with no change to lock or click count. Its public FFI supplies a verdict only. The game default-action and portrait handlers require CNWCObject and CPanelPartyMember addresses and the game app. A separate Rust caller could read stats and lock but failed E0425 on window_click and window_portrait and E0603 on on_default_action, on_party_portrait_click and set_lock_with. A project-only call cannot update the private click history, tracking and lock or preserve the original passthrough decision.

On nwnanalog/update-v0186 self-approve the camera/tab_target/window_bridge click input module, its declaration and the minimum sharing of the original on_default_action and on_party_portrait_click bodies in camera/tab_target.rs. Supply only the current owner, physical source, modifier, scene, player, raw object and party facts, and the exact disclosed identity. Return consumption to the actual caller. Preserve the original game callbacks, eligibility, timing, click history, double-click, held action, filter, tracking and lock decisions inside CX. Never synthesize an address, duplicate the verdict or send an extra action. No permission here for attack dispatch, cancellation, other services, generated code or the pristine checkout.

### 270. Carry forward #49 v0.18.6 locked attack input and dispatch

Verified origin/perf/alloy-renderer at 391c150c025cdcffd66e9e7b0697414d59422690 and the matching standalone bundle a7de557c89859346affb1a49f213efb0b285d139 before this exception. The isolated installed Wizard pressed the server-enforceable F6 attack binding on the admitted door in each of four visits. CX consumed the press, held the same lock and never advanced AttackKeys. The original camera/tab_target.rs attack_locked returns on a null CClientExoApp before the attack lookup. It then requires game object addresses, SendInputAttack and the game's NWC message. A separate crate failed E0425 on window_attack and E0603 on attack_locked. The existing Interact default action on this door is an open, close or transition request. Calling that or selecting a target again in NWNAnalog would not send CX's attack.

On nwnanalog/update-v0186 self-approve only a scoped attack callback in camera/tab_target/window_bridge with its area and admission bindings, and the minimum access sites in camera/tab_target.rs attack_locked for the current owner, typed objects and delivery to the existing server request. Supply the current id and both lifetimes. Use the original CX key, automatic hostile pick, eligibility, timer and accepted send counter. Preserve game dispatch, command validation and server authority. No queue cancellation, other services, fake app or message pointers, host attack decision, generated code or pristine edits.

### 271. Carry forward #49 v0.18.6 tracked target queue inputs and cancellation

Verified origin/perf/alloy-renderer at 2993941256787e58ce0f8738f8b15a5db2c25c4a and matching isolated bundle 024d4a6196002974139de290f75ee076de7dd01f before this exception. The external Rust caller could read the lock and cancellation count but failed E0425 on window_queue and E0603 on check_tracked_queue, resolve_cancel_mask and cancel_actions_for_target. The available CancelMaskAdd and ShouldCancelQueuedAction take a caller-supplied invalid ID or row. They cannot receive the original tracked invalidation, enumerate the live panel or send the original decision. The installed portrait withdrawal path has no queue binding. In camera/tab_target.rs the engine-only ACTION_QUEUE_READY gate requires six game classes, GetNWCMessage and SendInputCancelAction. The code then reads CGuiInGame buttons and the CNWRules actions table. The HUD's separate action_queue.cancel expects its own row ID and the same unavailable game message. Our existing Interact.cancel_action needs a live press, absent on a PostPresent withdrawal.

On nwnanalog/update-v0186 self-approve only a separate camera/tab_target/window_bridge/area/queue.rs bridge, its declaration and owner bindings in area and admission and minimal shared sites in tab_target.rs for cancel_actions_for_target and the label input to the existing mask calculation. Supply the actual displayed current and queued action fields, serial, installed actions.2da LABEL bytes and owner-checked native cancel callback. Preserve CX's tracked ring and invalidation, original classification and matching, limit, deduplication, order and accepted delivery count. Keep game access and sending intact. No custom cancellation policy, manufactured game objects or table handles, substitute UI service, generated edits, other CX changes or pristine edits.

### 272. Carry forward #40 v0.18.6 scene glow startup and release

Verified origin/perf/alloy-renderer at a3a50c517ee750add4a31034fa2be0ec858d6682 and matching isolated bundle cdebf9f7421242251d1951d82e7c5d4983ae4c08 before this exception. In WorldSessionCheck the unmodified GobGlow.Attach resolved zero of five Native.Sym inputs in eight installed worlds. With the scene texture fxpa_dot02 set through slot 38, all twelve submitted samples had one installed 14-part plc_x0_jar root, zero quads and no held texture. CX reported glow disabled. SymbolMap.Resolve requires the executable exports through RustHost.ResolveSymbol. Neither the window clock nor the four LoadArea values can register there. A separate same-assembly project caller failed CS1501 on supplying the five pointers and CS0117 on standalone attach and release. The class is nonpartial and its binding and texture are private. Reusing the old inline standalone body would miss the bridge requirement.

On nwnanalog/update-v0186 self-approve only making managed/Alloy/Pass/GobGlow.cs partial and sharing the existing five-input Attach binding with the unchanged game symbol lookups. Put all standalone ownership, admission and release in alloy-host/GobGlow.Bridge.cs. Bind the four existing area settings and pinned window DeltaT for one real world and release its texture, clock references and pulse state before retirement. Keep the original Begin, staging, highlight decisions, draw and shaders intact. No symbol substitution, fabricated game state, manual pulse or Begin, other CX changes, generated or pristine edits.

### 273. Self-approved #50 v0.18.6 standalone MouseLook window input and results

Verified origin/perf/alloy-renderer at e85d9c252067c9824f5927ecb8cf2e320084cc51 and matching isolated bundle d096e959c86e1625f2cb17e8157606f0b30da7eb before these changes. Both installed catalogs exercised the real mode 1 camera, controlled actor, attached pointer, window events, HUD and Photo Mode. On all four visits the first PostPresent read the controlled creature. Hiding the HUD retained action capture in world and hid the crosshair, but no second scan ran. The standalone reader requires target_bridge::live(), which includes InGame. Original on_aim_assist_tick uses the live module and held action even with the HUD hidden. Publishing the actual HUD inputs before every event and presenting did not restore the read. Falsifying HUD visibility or manually scanning would bypass CX.

The same visits returned window flags 3 and zero turns for both held and Alt-freed subpixel motion. Godot recorded fractional movement with integer delta (0,0). Comparing returned pixels cannot distinguish clearing from normal forwarding. The actual clear_relative operation has no output flag. Also camera_controller.gd sends immediate and deferred dialogue framing directly to the stock camera. The built DLL exposes action_allowed_in but no dialogue camera decision. A separate project Rust caller using current mode and the actual cx_host library failed E0603 on pub(crate) should_suppress_dialog_camera. The original hook requires the executable module. Testing the state in the host would copy its rule.

Limit changes on nwnanalog/update-v0186 to existing standalone bridge files only. In mouse_look/aim_bridge.rs admit the current on-thread reader during InWorld with the attached live module, retaining the checks around the callback. Keep target dispatch, feedback, TabTarget and queue restrictions. In mouse_look/event_bridge.rs return a flags bit solely from CX clearing this borrowed event, without changing the window structure, SDL behavior or mouse calculations. In mouse_look/target_bridge.rs and cx_ffi/src/camera/mouse_target_bridge.rs expose only the original should_suppress_dialog_camera decision for actual window dialogue camera requests using current native mode. Preserve close requests, gameplay and dialogue delivery. No changes to upstream files, generated sources, game hooks or pristine checkout.

### 274. Self-approved #52 v0.18.6 standalone permission and wire direction access

Verified origin/perf/alloy-renderer at a1fe67edbdf7c8030c243e1fa20b8d3a812546d9 with matching isolated bundle e18fb8cd217d44e9973224e7d8f508090e150ecc before this change. CameraDriveCheck with the installed Wizard, actual AI word and both drive-enable inputs passed the same key through the real service with steering disabled. Both reported Why 4, active 0 and turn left 1 on all four attempts. DriveWhy and the key slots therefore cannot tell the ordinary movement sender whether this creature is permitted to move. Removing the duplicated permission test alone would admit denied movement. A project-only Rust caller with the actual cx_host library failed E0603 on drive::drivable. That private function holds the original creature check from wanted shared under section 4.225.

The inactive sender also calculates heading and wire facing locally. The installed DLL exports CameraDriveHeading and CameraDriveTenths, which the project can use directly. Its export table has no heading_dir_xy, the public CX core function used by drive.rs for the wire direction. With steering disabled the current service supplies no facing. Feeding a manufactured movement through active steering to obtain a direction would change the camera and movement state.

Limit changes on nwnanalog/update-v0186 to the two existing standalone bridge files. In cx_host services/camera/drive/window_bridge.rs allow access to the existing drivable result with the actual creature type, AI flags and enabled input. In cx_ffi src/camera/drive_bridge.rs expose that result and a checked call to cx_core::camera::drive::heading_dir_xy for a valid wire bearing. No other native changes. Keep normal UpdateDriveMode, active steering, gates, camera, prediction, message dispatch and server movement authority intact. No upstream source file, generated file, original-game hook or pristine checkout changes.

### 275. Self-approved #57 v0.18.6 standalone ServerPing endpoint and worker lifetime

Reverified the pre-change push on origin/perf/alloy-renderer at 3159db4d6c2c57ee071d964e1d9a3701f9100bf2 with the matching standalone bundle 696621b39986e15ab391074f64dc54aa93b4c60c against d5083fdb. The isolated unmodified FpsOverlayService.Initialize registered its real pointer-capturing window with the default switch off. PlayerIdentity.ServerAddress returned a zero-length address while CX parsed the private trial endpoint successfully. ServerAddress needs the missing original internal app and net layer. The full project reported CS0117 on admission, release and lifetime observations. A separate project-only probe compiled alongside this CX failed CS0122 on both ServerPing._thread and ServerPing.Parse. Every Refresh replaces the address, and Loop retains a local socket across an unconditional loop. A subscription to the real visibility knob alone cannot supply a peer or end a blocked receive.

Carry forward only the prior #57 endpoint and cancellation scope on nwnanalog/update-v0186. Allow the ServerPing partial declaration and guarded connections at Refresh and Loop for admission, socket interruption, cancellation and interruptible waits. Keep the actual lifetime and visibility subscription in ServerPing.Bridge.cs. Use only the accepted peer, stop and join on disable or withdrawal and clear replies before readmission. Keep the original probe, matching, cadence, game gate and Rust implementation. Permit the project readout window to bind and retire its own actual skin through Skin.Catalog.Bridge.cs during the existing catalog lifetime. No FpsOverlayService edits, original-game behavior changes, generated files, timing collection or pristine checkout changes.

### 276. Self-approved #58 v0.18.6 standalone movie admission, display inputs and release

Reverified the pre-change push on origin/perf/alloy-renderer at cef655818c5e6df67778dc3049318ced8e823727 with matching isolated bundle 2d869c565588241253ecfb0ccbca6cff34627d14. With Renderer.On, OnVulkan and Movie true, an unsealed registry and real HookService, the untouched MovieService.SelfCheck passed but Initialize could not resolve CExoMoviePlayerInternal.ShowFrame. Neither Movie.frame nor Movie.onscreen registered. A separate partial MovieService probe observed missing screen symbols. Its attempt to call MovieFrame.Stage failed CS0122. MovieFrame is not partial and RgbaVk requires the unavailable original GL upload hook. On the previously verified installed anamorphic input, stock MovieRows required 1382400 bytes for 720x480 but 1555200 for the display pair 720x540. DrawVk uses the same pair for upload and fit. Substituting either pair loses the other input.

The stable Rust owner provides registration, pending frame, draw decisions, coverage, sizing and counts. The installed export table lacks the existing read-only armed, pending and drawn probes and movie_set_idle_count. The available movie_reset unregisters the draw callback and clears the total. Advancing nonexistent presents on clip exit is not a valid lifetime input. The direct Rust draw thunk also runs outside the existing managed slot guard.

Limit access on nwnanalog/update-v0186 to separate movie bridges and the following connections. Guard the unavailable original hooks at MovieService.Initialize and MovieFrame.Install, allow the original staged decoder source at RgbaVk, make MovieFrame partial, and bind the actual pinned window dimensions in place of unresolved symbol fields. Feed only the decoder display pair to the original MoviePlate.Fit call. Route the standalone draw thunk through the existing guarded frame callback bridge and reject failed native registration. Allow one module declaration for a Rust FFI bridge exposing existing movie observations and per-clip withdrawal via the original pending and idle APIs. Keep decoder admission, explicit image and row release and shutdown in named bridges. No replacement queue, clock, plate, counter, GL stand-in, codec, shader, private game object, original-game behavior or pristine checkout changes.

### 277. Self-approved #58 v0.18.6 native movie registration context

Verified origin/perf/alloy-renderer at 7114da92dbd371d28e3a0172e91e1092778beaec with matching isolated bundle f69f2debc50c0a6ff50163fe03ad7296ee561e99 before this exception. After section 4.276, the real renderer window startup and Vulkan device succeeded, but MovieService.Initialize threw CX refused native movie registration. The original cxrs_p18_seam_assets_movie_init delegates to the general init_rust_service. It calls init_single_service and with_host_context returns None for the absent executable key. No project-supplied hooks or viewport can provide that executable. The existing standalone bridge accepts only SceneInputsRustService and CasterPassRustService. The unmodified entry point has no context parameter. Calling the service separately would bypass its callback registration.

On nwnanalog/update-v0186 allow only the movie initializer call site in cx_ffi/src/alloy/seam_assets.rs to use the existing scoped context bridge. Admit MovieRustService only in addition to the existing two services, with its trait implementation and tests in the standalone movie bridge. Preserve original pointer validation, callback installation, record checks, identified executable path and the native MovieRustService implementation. No change to the general service loader, executable identification, other services, original game or pristine checkout.

### 278. Self-approved #62 v0.18.6 registered attachment pose input

Verified origin/perf/alloy-renderer at d7e33f177f26497ae14b35b167ad887345d04af7 with matching isolated bundle 0392e21be19e43573e4f1c369ebd8ddd6e6e2623 before this exception. The native root-only type, AttachAt, SetSynchronizeAnimations and original play calls advanced installed pme0_robe005 pause1 to 0.01599. The project PoseInputs.Bridge.cs supplied the same registered owner for the elf and robe. CX counted one posed wearer, zero attachments posed and zero requests for the garment. Both existing callback pointers are behind the private DbAnim.PoseLayer(int) predicate, which reads only the object's own creature bit. A separate input bridge has no call before that decision. Setting the robe's creature type would introduce a second receiver owner. Calling the service outside the original step would bypass CX's queue and frame guard.

Keep the registered wearer lookup in NWNAnalog PoseInputs.Bridge.cs using the existing source, active world, real live object IDs and actual creature owner. On nwnanalog/update-v0186 permit only the standalone condition at the PoseLayer call in managed/Alloy/Db/DbAnim.cs for an attached, non-grafted model with that distinct registered wearer while the native callbacks are armed. Keep the original creature gate, callbacks, order, clocks, Rust solver, attachment transforms, original game and pristine checkout unchanged. No wearer scheduling change is authorized here.

### 279. Self-approved #62 v0.18.6 registered wearer dependency

Verified origin/perf/alloy-renderer at bfe3dc2a96aea3a497ff8f139ab0577344804cc4 with matching isolated bundle f1f23fc71b716a2f113e7797032d6c15cf77cac1 before this exception. After section 4.278 the installed elf and robe passed 44 steps and 440 comparisons. Two runs with animated door removal failed at frame 5 on joint 0. The first removal changed the first input from wearer to robe with no behavior and exactly one native step and one follow. ObjectSlots.AttachAt installs no CAurBehavior. SetSynchronizeAnimations supplies the rate, not a dependency. BehaviorControl returns on the observed null behavior and Base requires the game's dependency list. The registered wearer bridge has no call before RateStep. The DB pending attachment flush applies height only. External Animate would clear the stamp. Do not construct an engine behavior, schedule from NWNAnalog or copy a pose.

On nwnanalog/update-v0186 permit only the registered attachment dependency in managed/Alloy/Db/DbAnim.Wearer.Bridge.cs and its one standalone call inside DbAnim.StepObject after the original scene guard and before individual rates. Use the original MaxAttach limit, StepObject with the incoming delta and depth, and liveness recheck after possible callbacks. Reuse the same registration result at the section 4.278 pose gate. Use only the existing project PoseInputs.Bridge.cs registry for live non-grafted attachments of distinct creature owners. Preserve original engine behavior, visibility, rate, queue, pose and solver code and the pristine checkout.

### 280. Self-approved #63 v0.18.6 controlled model for character detail

Verified origin/perf/alloy-renderer at 510af16572738c749d1aff7fe6b7f6cc519039a9 with matching isolated bundle 5dc1bfe858b0ef6d5f327a9c1643129cdb6a439e before this exception. The installed Curst Swordsman's real model and player were already bound to PoseInputs.Bridge.cs. The ordinary world and camera passes classified all 20 player records correctly, then none when WindowFollow bound a separate placeable. All four placement records acquired player status. Returning the camera restored the counts. CameraService.PlayerCreature returned zero on each visit. The private AlloyRenderer.ResolvePlayerRoot reads the body only via the original game creature's GetModel before its own camera and rate queries. It never consults the existing bridge's live player reader. The renderer exposes no player model input. Changing the camera would discard the real attachment, a scene shell cannot serve as a CNWCCreature, and SetPlayerRootForCheck is a private-state override for self-checks.

On nwnanalog/update-v0186 allow only the standalone body input at that lookup in managed/Alloy/Scene/AlloyRenderer.Db.cs. Share the actual validated player model shell with the Rust pose reader through NWNAnalog PoseInputs.Bridge.cs. Keep the original executable lookup in its own build. Preserve all native scene validation, root resolution, camera and rate queries, classification, culling, shadows and detail choices. No cached host identity, camera edits, synthetic creature, render overrides or pristine changes.

### 281. Self-approved #39 v0.18.6 standalone merchant drop and single sale output

Verified origin/perf/alloy-renderer at 0467692b963f6515e891e2de46c3e9f1125ec450 with matching isolated bundle c8fa2335b12973ebe507d4131f8d5bd84fb0a57d before this exception. InventoryLifecycleCheck passed the installed player's owned backpack item 2147489528 through the real pointer dispatch with StoreBoxTag 53746f72 available at the exact release pixel in InventoryWorld.Bridge.cs. Cancellation and NUI stayed quiet. A regular release with inventory.sell routed to the server produced zero policy messages. Private InventoryService.DropInWorld preserved only the barter tag. Rust inventory.rs gui_object_at clears the supplied tag before asking the original CGuiMan for a game object. Testing InventoryNative.Sell independently on that item reported no connection and queued zero commands. Rust send_sell requires the original client message object and game function. Neither lookup accepts our existing bridge callbacks. Bulk selling starts a different quantity workflow.

On nwnanalog/update-v0186 allow only preserving the actual standalone StoreBoxTag at the existing tag lookup in managed/Services/Inventory/InventoryService.Gold.cs and binding the standalone InventoryNative.Sell sender in InventoryNative.cs to the project inventory bridge. Carry the current store view and retire withdrawn actions in NWNAnalog. Preserve CX hit ordering, SellsOn, policy, pending and all original game paths. No fabricated GUI object, direct backend decision to sell, new price or quantity behavior, Rust or pristine edits.

### 282. Self-approved #39 v0.18.6 standalone settings gear recorder, input and lifetime

Verified origin/perf/alloy-renderer at 2a80c7bf21bdc3fbe50be9d697033122ef4b5741 with matching isolated bundle 84351f0251ae564d56a538822a84fe41bf91a0b1 before this exception. Both installed catalogs accepted UiHostService.Initialize and registered a single gear. On all four sampled calls in each session the gear window had its BelowNui recorder, TextRig ready and Vulkan active. NullGl and Gl.Init were false with SDL_GL_GetProcAddress unresolved. DrawGear returned before asking for the icon, leaving an empty rectangle. Publishing the real session fields set OptionsOpen and UiHostGearSurface but Rust UiHostResumeFromOptions returned false. Its only destination is the original client's GUI modal panel. No public callback enters either private call site. Unregister alone cannot release the service's private gear, cached face, tooltip artwork or observe its actual hover. Motion returns false regardless. Direct MenuWindowAt calls in LoadingSession and CustomQuickbar failed CS0122.

Allow only a partial declaration on managed/Ui/UiHostService.cs on nwnanalog/update-v0186, the active Vulkan window recorder at DrawGear's GL check and the application's synchronous Resume callback at ResumeFromOptions. Keep startup through the original Initialize. Keep access, actual per-window vertex observation, hover, catalog binding, release and the exact UiInputService.MenuWindowAt delegate in project bridge files. Preserve original game registration, all native gear and panel decisions, actual glyph baking, layout, drawing, press, release, routing and existing session gates. No simulated engine panel, hidden GL context, replacement hit test, Rust or pristine edits.

### 283. Self-approved #39 v0.18.6 standalone compass destination

Verified origin/perf/alloy-renderer at c40580526c8eef5c101a3715d7aab5055a0938c6 with matching isolated bundle d74abf908e986c243b9306ea7b520237f97a7e42 before this exception. QuickbarCompass.Bridge.cs invoked the original ApplyCompass and read its applied result, supplying no state override. In both installed catalogs on entry and reentry, Enabled was true and Compass was false. Before the custom view and again after a presented frame with the registered window the result remained true, with InGameGui zero. The method requires LiveGuiInGame before applying a change. It cannot reach a game GUI through the original app manager here. Waiting for the original window tick fails the same way and the stock HUD need not have a custom window at all.

On nwnanalog/update-v0186 permit only conditional exclusion of the original GUI pointer requirement and the two original GUI notifications inside managed/Services/Quickbar/QuickbarService.cs ApplyCompass for the standalone target. Keep the one existing rule, edge check, assignment and Sleep reset. QuickbarCompass.Bridge.cs returns the applied state synchronously before HUD presentation. Keep the CX preference and server control authoritative, preserve the original game path and do not change any Rust code, generated views, pristine sources or other bar behavior.

### 284. Self-approved #39 v0.18.6 standalone Quick Chat category access

Verified origin/perf/alloy-renderer at 0244214fd4b07522722a3c3ad02812ff0bf32ca8 with matching isolated bundle da906acf485da8c38d33d940ac6b9a201df9afd6 before this exception. ChatVoice.cs supplied the installed QUICKCHAT.gff root and kept the original NewWindow, Observe, DrawContent and Panel.Select. On entry and return in both catalogs the owner had five children but LiveInternal was null. The original observer and two presented frames left the panel closed with no rows or vertices. UseSeams cannot supply Current or ChildList. The Rust hooks require the original executable. Calling Panel.Show with prefiltered rows would bypass CX. The private ThemedSkin and scaled face also have no public window release.

On nwnanalog/update-v0186 limit managed/Services/Chat/VoiceMenu.cs to a partial declaration and raw category presence, identity and child field access at Observe and Rows. Keep the binding and release of input, existing catalog skin and held face in the project VoiceMenu.Bridge.cs. Use the installed child order, hotkey and localized text including missing translations. Keep CX in charge of the one observer, row filtering, opening and selection sounds, window draw, native Rust panel, hits, placement and selection. ChatVoice.cs registers the original window, routes the child index and revision, and retires only that window and its inputs. No simulated pointers, altered game hooks, Rust edits or changes to the original checkout.

### 285. Self-approved #39 v0.18.6 spell shortcut key lookup

Verified origin/perf/alloy-renderer at 593a32232c970e267b85c62c3c2428bb79a54fc1 and matching isolated CX bundle d87206c975d3e9723189f223e3baaa47c6917162 before this exception. SpellbookWindows bound the installed player's physical keys before the original Initialize. On entry and return in both catalogs, Shift+F12 parsed through the window as 4194343 and modifier 3. RefreshKeys stored 0 and the registered spell consumer did not resolve. The three-argument KeyNames.ParseChord always passes null for the window. The private RefreshKeys, BuffReloadKeys and BuffSetKey call that same overload directly. A separate bridge alone cannot provide its fourth argument. Replacing the stored chord, overwriting the service's codes after parsing, registering another consumer or changing everyone's key source would bypass CX or mix owners.

On nwnanalog/update-v0186 keep the window access in managed/Services/Spellbook/SpellbookKeys.Bridge.cs. Only the three parser calls in SpellbookService.RefreshKeys and one each in SpellbookService.AutoBuff.cs BuffReloadKeys and BuffSetKey may receive the existing KeyNames.WindowKeys of the same admitted player. Unattached and original game calls keep the null source. Preserve parser, format, storage, assignments, priorities, modifier rules, conflicts, dispatch and actions. This does not authorize capture, mouse state or dispatch changes. No edits to the pristine tree.

### 286. Self-approved #39 v0.18.6 spell key delivery and native press lifetime

Verified origin/perf/alloy-renderer at 5b8edac29ff86db2fe0c718e66817b7fa0470ab5 with matching isolated bundle b85512a4ba5d3760ae036055e71bbc9498c3999d before this exception. On entry and return in two installed catalogs UiHost resolved Shift+F12 to the real spellbook consumer. StandaloneKey and DispatchKey returned false and left Quickcast open. Direct FireChords then toggled twice with no release. The existing window gate has no key state. The DLL exports no UI press or release for the set. Compiling a separate caller against the actual cx_host rlib failed E0603 at ui_input.rs:105 because keys_down is private. The SDL and engine hooks need the original executable. An event repeat flag cannot express a second down without a release, the set capacity or focus clears. A host set, replacement consumer or replay of the bound action would take over CX behavior.

On nwnanalog/update-v0186 allow only module declarations in rust/cx_host/src/services/ui/ui_input.rs and rust/cx_ffi/src/ui/mod.rs. Separate window key bridge files may expose only the existing set's press, release and clear for standalone use. In NWNAnalog bind those exports, pass the actual key, keyboard mode, focus, dialog and NUI facts, release on key up and clear on focus loss or owner retirement. Allow the project spell window bridge to compare the existing private consumer to the result of UiHost.ResolveChord. Preserve the ordinary window walk, CX Rust freshness and gate, FireChords, original gameplay continuation and other consumers. No private code assignment, new binding decisions, SDL hook changes or pristine edits.

### 287. Self-approved #39 v0.18.6 physical shortcut capture in the Buffs tab

Verified origin/perf/alloy-renderer at 4d5890cb334e61e8d4a7a5b6df4ddc86b5959db8 with matching isolated bundle bf337dc17625c29ebe6ab2898168f440c080cf4e before this exception. The installed multiclass player's real callbacks accepted Shift+F11, reloaded it and refused Shift+F12. Clicking Buffs and Key through the original hits and sending physical Shift 4194325 through UiHost took the key but immediately stopped capture on all four visits. BuffKeyCaptureKey calls the SDL-only modifier and formatting overloads and compares three SDL constants. Supplying the settings key reader, registering shortcuts and binding the window editor could not change these internal calls. Filtering modifiers, translating physical key codes or saving a replacement string in the host would take over the editor.

Only the modifier input, Escape, Backspace and Delete comparisons and formatter input of SpellbookWindow.Buffs.cs may take the bound window on nwnanalog/update-v0186. Keep the active book identity and access to KeyNames' existing private window modifier overload in the separate project SpellbookCapture.Bridge.cs. Only the admitted book can use that reader. Preserve original SDL inputs on detached capture, CX capture state, formatting, conflict checks, storage, audio, keyboard release and the pristine checkout.

### 288. Self-approved #39 v0.18.6 window modifiers on claimed spell mouse presses

Verified origin/perf/alloy-renderer at 5ce34b6c6d511bbe8e63a73deaec079805fd6096 with matching isolated bundle 3c61b05b6e32e5a425bf6d8026e3a0915a1db82c before this exception. Both installed catalogs on entry and return had live player and window bindings, a parsed Shift+F12 and two successful keyboard toggles. With Shift still held the window supplied 3 while SpellbookNative.GetModState returned 0 on all four visits. That nonpartial getter reads only the generated original-game SDL symbol. Neither the window key reader nor TryChordMouseDown can supply the modifier to the claimed Quickcast and radial handlers, which read it internally. A separate bridge alone cannot bind that symbol or change this read.

Limit the change on nwnanalog/update-v0186 to the standalone input of SpellbookNative.GetModState in SpellbookNative.cs, reading the admitted window's existing Modifiers from the project SpellbookWindow.Bridge.cs. Preserve the SDL input otherwise. No edits to generated code, either mouse handler, radial behavior, Rust self-cast decision, chord handling, or pristine sources.

### 289. Self-approved #39 v0.18.6 release of the engine hold for a successful spell shortcut

Verified origin/perf/alloy-renderer at 8e068426c79a9c8ea040ff96692fc3bbbfe3e88c with matching isolated bundle 6f3f1be7b8ccf85a37b77b37d0344aa60557befc before this exception. On both visits to both installed catalogs a real unclaimed Shift+Mouse4 press reached TryChordMouseDown, opened the wheel and hit its CX window. The next motion and release both went to Engine. RoutePress records the button even for Unclaimed. UiInputService.CbMouseDown clears it after a successful spell chord, but is a private unmanaged callback requiring the original game's GUI and input probes. The nonpartial service exposes no separate single-button clear. Calling RouteRelease early would deliver a nonexistent release, and SwapEngineHeld would require the host to manipulate CX's private mask.

Permit only a checked typed binding in the NWNAnalog SpellbookPointer.Bridge.cs file to the existing private static bool UiInputService.ClearEngineButton(byte) after CX takes the exact unclaimed spell shortcut. Preserve the original pointer outcome, current input owner, CX Rust gate, TryChordMouseDown, ranked gameplay dispatch for an unmatched press, genuine motion and release. No direct state access, duplicate button tracking, forced release, service or generated file edits, or CX checkout changes.

### 290. Self-approved #39 v0.18.6 read-only spell window observations

Verified origin/perf/alloy-renderer at 9251d975cba373e9a62600b55757a686cf635215 with matching isolated bundle 6f3f1be7b8ccf85a37b77b37d0344aa60557befc before this exception. The full host compile with the v0.18.6 service and window bridges still reports 15 missing members in SpellbookInputs and SpellbookCheck. The former standalone service fields and counters do not exist upstream. Four registered windows and a live player already passed the installed check, yet registration persists for closed windows and UiHost.DrawFrame calls DrawContent even when a service returns without drawing. Its recorded layers are shared. Keyboard ownership cannot identify open windows with selective key handling. No public API returns the four underlying spell objects or the exact populated service snapshot.

Allow the separate NWNAnalog SpellbookDiagnostics.Bridge.cs to expose only those current service objects and snapshot for existing status and checks. Observe the four public Window.DrawContent callbacks in the lifetime of the admitted service, preserving each real call exactly once and counting only actual recorded output. Restore callbacks and retire counts on release including failed admission. Use existing project-held spell artwork, resident-only registry reads, SpellbookNative.GetSpellInfo and UiHost.HitTest. No acquisition for a diagnostic, duplicate snapshot, inferred window state, drawing changes, original CX edits or new standalone CX patch.

### 291. Self-approved #39 v0.18.6 scope the existing spell editor bindings to their own windows

Verified origin/perf/alloy-renderer at d9690b8a67861133381f469b63b67ce8b22e64f6 with matching isolated bundle 6f3f1be7b8ccf85a37b77b37d0344aa60557befc before this exception. The installed player admitted a physical Escape of 4194305. A separate open book and wheel like those created inside Spellbook.SelfCheck both ignored their own SDL Escape of 27 on entry and return. Both threw the released-window error without the player. The project CaptureInput binding is scoped to the actual book, but 4.124 reads WindowInput before that callback and independently in the wheel. The static getter cannot identify the caller. These separate windows send keys directly, outside UiHost. Changing a caller, fabricating an SDL window, translating key codes or replacing the self-check would not supply the correct native inputs.

Narrow only the standalone halves of the previously approved 4.124 comparisons and three editor calls in SpellbookWindow.Key and SpellRadialWindow.Key on nwnanalog/update-v0186. Pass the actual instance to the project SpellbookWindow.Bridge.cs to identify the admitted book or wheel and select the existing TextInput overload. Detached instances keep their own original constants and original editor overloads. Leave capture, callbacks, navigation, storage, the self-check itself, original-game branches and pristine sources unchanged.

### 292. Connect the v0.18.6 nameplate service to the active area

Carry the explicit #39 nameplate startup and release approval forward after verifying origin/perf/alloy-renderer at d27d431e7d1271cb39e3840a9e4d5f43889a550f and the matching standalone bundle 36597b0642e871f9b0662af1ef6491308cc0e337. With the real hook manager and standalone records, the original Initialize left zero windows and no capability in both installed catalogs. The Rust host context requires the original build key before it can install the bubble and feedback hooks. NewWindow alone reached Draw and invalidated the caption generation on both first entries. Its separate hook readiness check still refused the service on all four visits. A separate file cannot supply those two checks or reach the private table, hit buffers and master edge in the sealed nonpartial service. Repeating Initialize would also register the same capability and change subscription again.

On nwnanalog/update-v0186 allow only the NameplateService partial declaration, the bound source input at capability registration and Draw, and separation of the original window registration and status assignment from the executable hook block so both paths use them. Leave the original executable startup and Rust hook flags intact. Register the existing policy and options once. Keep the live camera, catalog and area admission, original ApplyMaster call before the first event, and release of that window, service state, skin and published hits in project NameplateService.Bridge.cs. This does not change the table, anchor selection, speech, captions, portrait lookup, input decisions or drawing.

### 293. Use the existing DbAnim partial for #39 model hooks

Verified origin/perf/alloy-renderer at 182e212bc4b43b43bb99765238b4a1d3ba28c894 with matching standalone bundle 114411a123fe77331f4b2c0a634dac42f3ef5203 before carrying forward the approved rest-pose read. The full v0.18.6 host compile rejected all four DbAnim.RestWorld calls with CS0122 in NameplateInputs, BrowserChooserRows, KeySettingsRows and PlayersRows. ModelDef.Find identifies the node, whose Position is relative to its parent. PartWorld needs a live part and includes placement and pose. The list row callers can have only an acquired model, and the overhead hook requires its authored position even after flattening or animation.

Use only a project ModelRest.Bridge.cs accessor on the existing partial DbAnim to read the translation from its own RestWorld. Keep model acquisition, node lookup and release with their callers. No copy of the parent walk, change to CX accessibility, source edit, change to a pin or modification to a model.

### 294. Supply disclosed objects to the v0.18.6 nameplate table

Verified origin/perf/alloy-renderer at bf58a3d18d63b4970c29c6f83073384bab63dbfa and matching standalone bundle 114411a123fe77331f4b2c0a634dac42f3ef5203 before this carry-forward of the user's #39 feedback and plate input approvals. NameplateWindowCheck supplied the installed Wizard, two lifetimes and area to the active service on four visits. Original GameObject returned null, Ready was false and Note and Refresh retained no entry. AppManager is absent. A project partial can call Bank but cannot supply a pointer for RawName, the Rust feedback hook and override reads or the object and viewport reads inside Refresh. An ID alone also cannot protect a pending note or a pooled entry from a later disclosure with that number. The live lookup, queue and native validation must stay in CX.

On nwnanalog/update-v0186 permit only the PlateTable capture split for real fields through its existing name rules and note code, the pending and entry identity declarations and checks at application and release, and the bound input reads in Refresh. Use the original pointer API in the executable. Keep all separate input, withdrawal, active ID, observation and DbCamera access in project PlateTable.Bridge.cs. Use the existing Rust name bridge. In the isolated Rust nameplate host share only the feedback admission expression and override mode and length checks with a named standalone bridge. No changes to decisions, text or placement algorithms, no fake engine state, no copied table or alternate draw. Speech delivery, caption resources, portrait ownership and hit input are separate checks.

### 295. Bind v0.18.6 overhead speech and area highlight events

Verified origin/perf/alloy-renderer at 5970b8215ce43aa5951e5f9cc188ca9244c6c84a and matching standalone bundle 17e6f37105fe0af85d84bfa2d24c3fc136da2b61 before carrying forward the user's #39 speech, quick-chat and highlight approvals. With 77 received lines and the correct two disclosures the original GameObject reads were null and public NoteBubble accepted neither the Tell nor the installed SSF line on four visits. The original executable owns the hook. StyleOf unconditionally uses its unavailable hook flag, which produced a neutral Tell even with channel styles enabled. Passing the actual channel availability to the same native rule returned e8a8ff. No public caller or partial can provide this argument inside StyleOf. The previous held bit also cannot deliver a release between two speech receipts.

Allow only the source of that availability argument in standalone NameplateService.StyleOf on nwnanalog/update-v0186. Keep the executable query intact. Extend the separate Rust plate_bridge.rs only for the original bank, mode, text-copy and hilite dismissal operations unavailable through the managed API. Keep real byte records, speaker inputs, time of receipt, discrete highlight events and read-only style observation in project PlateSpeech.Bridge.cs. Use the existing Capture, NoteBubble and NoteDismissBubbles paths. Keep channel filtering, timing, formatting, blank-line handling, queue, fading and styling in CX. No hook flag or mode writes, copied algorithms, alternate clocks or retired Godot popup preferences.

### 296. Bind the active damage table and language to v0.18.6 BandWords

Verified origin/perf/alloy-renderer at 3233629af4402daf2910ed7b0fa4ad3604fd0d40 with matching isolated bundle e79edcd14404448c18a5ab2c05254c0adf0b0611 before this change under the #39 damage label approval. On four visits NameplateBandCheck supplied the six installed damagelevels rows and localized words. Stale and the next draw advanced the native generation, but the original Rust reader returned -1 and Native.TlkText returned the digits 6409. Neither public API accepts the active sources. A project bridge cannot supply the missing executable Rules, TlkTable, C2DA or string functions. BandWords.Read is private on a nonpartial class. Stale leaves both previous arrays available when the source has been withdrawn. The upstream Rust reader keeps the physical row limit and invalid cell test inside its pointer-only walk. Returning a backend word list would bypass the CX row walk, native cell and language readers.

On nwnanalog/update-v0186 permit only a partial declaration and the two standalone source calls inside BandWords.Read, plus sharing the existing Rust damage row walk and column name with a separate band_bridge.rs module. Preserve executable access and the same managed read loop, Refresh, generation and PlateLayout. Use the existing CX column lookup, blank and integer readers, TLK image, reference split, lookup and engine text conversion. The project BandWords.Bridge.cs binds the actual physical table, active language, server overrides, publication and release. Permit only clearing stale captions on source withdrawal and teardown, with the original Stale signal on changes. No cache injection, new caption logic, invented game objects, damage estimation or independent resolver.

### 297. Bind the scoped portrait catalog to the v0.18.6 nameplate window

Verified origin/perf/alloy-renderer at 74ca08117d5fad3931d7bd5acf6744b47534308e and matching standalone bundle 672bd8f5cd8cb7de376da10a25b15c51b575c1df before this carry-forward of the #39 portrait approval. NameplatePortraitCheck wrapped the registered window with the existing ChatPortraits catalog and exercised a real medium portrait on the retained Wizard disclosure. The texture was resident at 64x128 on all four visits. The actual plate had its key and submitted 1554 vertices but the catalog held nothing and there was no portrait command. DrawPortraits exits on AurTex.Ready. The original ResolveTid then requires the unavailable _aurGet function. A project wrapper cannot supply either game resource. The existing TextRig.ResolvePortraitTid already reads the active catalog and accepts the medium key unchanged.

Permit only the standalone readiness and texture input at the two calls in NameplateService.DrawPortraits on nwnanalog/update-v0186. Bind the existing ChatPortraits owner at window startup and release in project NameplateService.Bridge.cs. Keep the original executable reads, requested medium resref, visibility, draw order, geometry, sampler and rendering. No texture manager flags or pointers, new lookup rules, independent cache or changes to TextRig.

### 298. Bind the scene and disclosure lifetime for v0.18.6 nameplate clicks

Verified origin/perf/alloy-renderer at 65d8e6d60c5e6402bc0c86f650a01d513c19669a and matching standalone bundle da7b641aef4fe8c7c07bcf581606e727991744d8 before this narrow carry-forward of the #39 name click approval. NameplateTellCheck used the registered window, project PlateInput and the normal HUD press and release. With the original click handler the Wizard's name opened the exact unsent Tell draft even during a cutscene, after either lifetime changed and after the entry and object were withdrawn, on four visits. CxPlatesFrame already supplies Cutscene. The window callback accepts only button and coordinates, PointerUnder has no cutscene value and the direct RustHost.UiCutsceneMode call reads the unavailable original app_internal through sdl.rs. Suppressing presses in a wrapper would replace CX's own cutscene decision.

On nwnanalog/update-v0186 allow only selection of that one cutscene input in NameplateService.OnPlateClick. Keep the original source for the executable. Use the project WindowPlateInputs bridge for the area bit. In a separate project NameplateTell.Bridge.cs allow lifecycle access to the published hit buffer, retiring only contacts whose last drawn table identity is no longer disclosed, and observing accepted presses for the existing diagnostic. Forward the original callback, including every release. Do not change hit construction, coordinates, opt-in, click order, cutscene rule, grab, Flatten, StartTell, player lookup, text, routing or transmission. Deliver already queued withdrawals from the backend before the next press or frame.

### 299. Read the v0.18.6 nameplate window's published diagnostics

Verified the pushed project at origin/perf/alloy-renderer 046ff4b90a9a91db550aabae02a3b4a12757959e and matching standalone bundle aee6465fadf763804dd306f6c5ef3ab94034b0ae before this #39 diagnostic access. The existing LiveClient statistics call failed with CS0117 for NameplateService.StandaloneStats. On four visits the project window observer recorded real vertices and portrait commands but no object IDs or name rectangles in the draw list. UiHost.HitTest returned no window even at the Wizard glyph that opened Tell. The same table row remained active when hidden or behind the camera with zero vertices. Status and the public rows thus cannot identify the actual per-object output, and predicting the layout would duplicate CX.

Permit read-only access through project NameplateStats.Bridge.cs to NameplateService's published spans, visible entries, hit buffer, table counts and accepted presses. Observe the existing window recording for nonempty draws and actual portrait quads only when diagnostics are selected. Stop observing on area release. Preserve the existing live diagnostic fields. No writes to CX buffers, new drawing, regenerated hit tests or changes to existing CX files.

### 300. Connect the v0.18.6 nameplate command's diagnostic inputs

Verified the pre-change project at origin/perf/alloy-renderer ec5082ec32eaee2289e6bb535761e7c88250324c and matching standalone bundle aee6465fadf763804dd306f6c5ef3ab94034b0ae. In four registered /nameplate command trials status received 1/3/1/0 in the area but always reported zero. The original /nameplate probe log showed visible=1, missing camera and viewport and no live object for Wizard 5871. The project WindowPlateInputs bridge successfully resolved that entry, anchor and camera on those same frames. Status and Probe call NameplateNative directly, which requires AppManager, module camera and game object pointers. The command group exposes no data readers and substituting the command would duplicate its handler.

On nwnanalog/update-v0186 permit only the input alias for Status and Probe in NameplateService and selection of the disclosed entry in place of the unavailable object pointer. Reuse project WindowPlateInputs in PlateTable.Bridge.cs for the current object, position, anchor, camera and viewport. Add only the actual feedback word and raw camera viewport fields there. Keep the original executable path, independent GL query, command gate, probe timing, projection, calculation and reporting. No original engine globals or synthetic GL viewport.

### 301. Bind the v0.18.6 combat text window to the active area

Carry the explicit #39 startup and release approval forward after verifying origin/perf/alloy-renderer at 9e630acb3019b8740a5c0bbf0fe9f9cfc478bce1 and matching standalone bundle 85166a31f16858fdeb152995583883a5927bdbf3. RendererSession tried the unchanged Initialize with its real hook manager. The standalone process has no game build key for Rust with_host_context, so it cannot install ShowFloatyText. In four visits there was no armed hook, window or status. A separate caller of NewWindow and RequestPeakFace registered an empty UnderGui callback but left status absent. Both RequestPeakFace and DrawFrame require the hook. A separate read-only project caller failed CS0122 on Status and the table. The service rejected a separate partial declaration with CS0260.

On nwnanalog/update-v0186 permit only the partial declaration in CombatTextService, sharing the original window and font registration block and selecting the actual area source for the two readiness checks. Keep the real executable hook, registration order, knob callbacks, font choice and draw behavior intact. Use project CombatTextService.Bridge.cs for standalone admission, release of the window, table, callbacks, face and area references. This scope excludes capture, lifetime keys, projection and draw diagnostics. No game hook flag is set by NWNAnalog.

### 302. Supply borrowed gameplay strings to v0.18.6 Rust combat capture

Verified origin/perf/alloy-renderer at 766ee8f8bda0cf806bc30671022c17feb639b48a and its matching standalone bundle db5d7bddb978b132b4ae86b85d17cf9f0e54544b before carrying forward the approved floating text input. In four visits the public classifier recognized both original packet fonts but the table stayed empty. The active area has a projected anchor and no CNWCObject. Without a game build key the original initializer cannot install the hook or register its callback. A separate rustc caller failed E0603 on the hook, byte reader, limit and knob. The hook also consumes game-owned CExoStrings on Win64. Neither borrowed packet data nor a project partial can supply an executable object, trampoline and destructors.

On nwnanalog/update-v0186 allow combat_text.rs to declare a separate window_bridge.rs and share its existing eligibility and capture blocks with that module. Keep the hook's color read, lazy bubble and identity lookup, unfreeze, forwarding and by-value destruction in the executable path. The separate module may bind the real active source, object and bubble availability, borrowed records, RGB and one synchronous callback under the selected record table, without setting any hook state. Use project CombatTextCapture.Bridge.cs to lend inputs and the existing OnRustNoteFloaty callback. Exercise the entry isolated from gameplay until exact identity and withdrawal are connected. No changes to the cap, classification, parser, admission, identity, drawing or original game startup.

### 303. Supply the complete target key to the v0.18.6 Rust floaty slot selector

Verified origin/perf/alloy-renderer at cadab211f7fdd1c7e470b01b962be5dc40640627 with matching standalone bundle 73ba8b60694294d9c0719a18ccdc034e0dde316c before carrying the approved pending and active target identity into Rust. Four native controls used the original public Note and Advance with one number and three distinct identities, including changes of 2^32 to either lifetime. CX shared a stack and evicted the earlier target. The original Rust ABI and choose_admit_slot accept only u32 keys. A direct Rust bridge call with the actual identity fields failed E0308. Neither selecting one field nor narrowing the serials can distinguish the cases in CatalogProbe. Synthetic replacement IDs, changes to occupancy and external admission logic are excluded.

On nwnanalog/update-v0186 permit only the input key type of choose_admit_slot in rust/cx_core/src/services/combat_text.rs to admit equality on either the original u32 or the actual complete target. Use a separate combat_text/slot_bridge.rs beneath cx_host and project FloatyIdentity.Bridge.cs for the typed ABI and tests. Preserve the original game export and numeric callers. No edits to the selector's comparison, allocation, cap, stack, eviction, overflow rules or verification conditions. Verify the combat module with the upstream Verus pin. This step excludes changes to the managed table, callback, withdrawal, draws and counters.

### 304. Retain the approved combat target through the CX managed queue and lifetime

Verified origin/perf/alloy-renderer at e56cdd7ff012e853b121280a05cc6e6cf4cc65cc and matching standalone bundle a2e2c8d9b72841e6a5097974ec05c74aec885082 before this change. The unchanged FloatyTable stores just the object number. The numeric control wrongly shared stack rows between distinct runs and evicted another lifetime. A project caller could neither withdraw a specific target nor access the ring, tail or Retire (CS1061 and CS0122). Separate partial declarations of FloatyTable and Slot failed CS0260. The new typed Rust entry distinguishes all five fields but cannot recover an identity lost before the drain. A second queue or ID lookup at draw would not preserve the arrival identity.

On nwnanalog/update-v0186 allow only partial declarations in FloatyTable.cs, sharing the original enqueue operation and its success result, attaching the actual key at publication and slot adoption, passing that key to the selected Rust input, and notifying retirement, expiry and area clear. Use project FloatyTable.Bridge.cs and CombatTextCapture.Bridge.cs for the borrowed callback identity, limited to the current table on this synchronous call, exact withdrawal from pending and live storage, the existing active-ID and lifetime checks and the release of retired entries. Keep the original game API, Rust decisions, callback, color parser, ring lock, capacity, drop order and clocks unchanged. Use the existing NWNAnalog combat event, withdrawal and active-object producers to supply raw bytes and actual identities. No changes to game hooks, drawing or projection in this step.

### 305. Use the current nameplate frame for the v0.18.6 combat draw

Verified origin/perf/alloy-renderer at 51f26b7cfd7473fa5d7e5b50168dbf6c4c561df0 with matching standalone bundle f3d7694ff7bf2fbbd4e3a79262b07dca772707a5 before carrying the approved combat anchor input forward. In four visits the original draw advanced a real scripted banner. The published target had a projected point but no executable object, and the combat window submitted zero vertices. Separate callers passing the identity to NameplateNative.GameObject, the object to AnchorRaw and the live slot to WindowPlateInputs.GameObject failed CS1503. A partial NameplateNative failed CS0260. That facade requires game pointers and its numeric lookup alone cannot preserve the captured disclosure. An unrelated projection or a fabricated object cannot supply this input.

On nwnanalog/update-v0186 permit only selecting the existing plate frame input in CombatTextService.cs and resolving the actual slot identity in place of the game pointer in the standalone draw. Use the project nameplate bridge and CombatTextAnchor.Bridge.cs for the exact disclosed target. Keep the original executable pointer checks and CX viewport, projection, clipping, behind-camera test, text placement, animation, glyphs, batch and lifetime decisions. No changes to the table, rendering algorithms, shaders or diagnostic counters.

### 306. Observe the end of each emitted v0.18.6 combat slot

Verified origin/perf/alloy-renderer at 4a9aa7eb5c2209e799999450a8c17689534a661a with matching standalone bundle e80e0232f6c5740b9c19ac102c1ca9a8a6285247 before this exception. The existing live combat check needs vertices attributed to each disclosed damage number and banner. Wrapping the actual combat window measured the layer changes for each separate receipt in four visits. DrawFrame retains the end of each slot only in its local n and passes a single batch to TextRig.DrawBatch. That call records one text command without target identities. The separate read-only observer trial could read VertN but failed CS1061 on Slot.Vertices and the table counters and CS0103 on _spans. Status reports live and overflow only. The existing partials can read the accepted ring, withdrawals and expiry. A batch total alone cannot attribute mixed, clipped or skipped slots without duplicating CX decisions.

On nwnanalog/update-v0186 permit only one standalone observation immediately after CombatTextService.EmitSlot, passing the actual slot and cumulative float count. Keep all accounting, frame and area lifetime, comparison with the recorded batch, and existing diagnostic output in the separate project CombatTextStats.Bridge.cs and project lifecycle and capture bindings. No in-file table change. Preserve the executable, original callback, capture and policy, queue, ordering, placement, text, glyphs, batch and draws.

### 307. Feed the installed tileset environment map and end its hold for #25

Verified origin/perf/alloy-renderer at fc352fecf28353ff842a6d15ac1f6102e7d12593 and its matching isolated CX bundle at 3a2948077d2510fb9cfc16d01358cb78ead41228 before this exception. Both installed v0.18.6 sessions reached AlloyEnvMap.Install and stood down at the CNWTileSet layout requirement (no-codeview). The live SET reader already supplies GENERAL.EnvMap. The game-only hook needs an actual tileset manager and object to call the accessor. Revoke and ModuleUnloaded mark the request dirty and cannot supply the name or end its hold before catalog retirement. A separate access trial compiled with the host sources failed CS0122 on Want, Hold and _armed. A separate partial bridge trial failed CS0260 at managed/Alloy/Scene/AlloyEnvMap.cs line 15. Supplying a texture ID would skip CX acquisition and fallback.

I approve only adding partial to that declaration on nwnanalog/update-v0186. Carry forward items 10 and 11 in NWNAnalog alloy-host/AlloyEnvMap.Bridge.cs alone. Guard the original slot, attached catalog and buffers, arm standalone input and pass the bounded 17-byte CResRef to Want. On disconnect disarm standalone input, clear its area names and latches and call Hold to drop the current texture before catalog release. Keep the original hook, startup, frame, Rust resref and choice operations, refusal, registry, shaders and pristine checkout unchanged.

### 308. Share native trigger admission and release for #30

Verified origin/perf/alloy-renderer at 5d5199dc8fd4f0b670d9dfc00ade3fac9e9fa4e1 with matching CX bundle edc718d2ac81cd81a9208cb81077e6904ed73726 before this exception. With Renderer.On true, the isolated original DbTriggersService could not chain AurPartTriggerCreate or the other four game exports. No PartTrigger object exists from which Add could read Tris, Points or Payload. A standalone access trial against the host sources failed CS0122 for Add and Find. A separate partial declaration failed CS0260 at DbTriggers.cs line 21. A declaration change alone cannot feed Add without fabricating a PartTrigger. AddForCheck creates a synthetic identity, lacks the outline and skips ordinary publication. The prior standalone zero key failed the real Rust upsert. The existing gameplay producer has the actual indexed world polygon. CX has no callable admission of that data.

I approve only making managed/Alloy/Db/DbTriggers.cs partial on nwnanalog/update-v0186 and separating its existing copy, bounds and publication into one shared CX operation. Accept flat game vertices or indices into the supplied native outline. Preserve the game path and reject a refused standalone Rust registration before publishing the entry, version or counters. No second publisher. Keep item 14 input, validation and removal in NWNAnalog alloy-host/DbTriggers.Admission.Bridge.cs using the actual world, object ID as payload and stable address of the owned outline for the Rust key. Use existing Rust service startup, Remove and SceneRevoke. No change to Rust, game hook behavior, setter logic, selection, hit tests, shaders or pristine checkout.

### 309. Start the native DbTriggersRustService for #30

Verified origin/perf/alloy-renderer at d65085c01e001177942fabe9b276ff12682e10b8 with matching isolated bundle fda3481f40edf520c57947cbe830e20fd8fee9ac before this exception. The installed startup failed at RustHost.P17DbTriggerInit. The isolated --trigger-original run confirmed nonzero hook and frame handles, an unsealed registry, complete standalone record layouts, no executable build key and a false initializer result. The original cx_ffi/src/alloy/db.rs export reaches init_single_service, which requires a matching executable. A separate Rust caller failed E0603 on the private shadow_bridge module. Its typed service context does not currently admit DbTriggersRustService. The public insert would allocate storage lazily without initializing the service. Do not impersonate a game build, omit startup or change the general loader.

I approve one native module for the original DbTriggersRustService in the isolated standalone bridge only. Register trigger_bridge in the existing standalone-only host/services/shadow_bridge.rs. Use the real HookManager, FrameHost and existing complete standalone record checks, reject invalid inputs and confirm native arming. Bind its startup from NWNAnalog. Leave the original CX files, registry operations, executable checks, service implementation, selectors and pristine checkout unchanged.

### 310. Standalone trigger highlight access for #31

Verified origin/perf/alloy-renderer at ca33396ccf92e6f471bb94f54061737334a0b0f5 with matching isolated bundle 3289359a48d8a5930913664a80316457d3622223 before this exception. In the installed standalone process the original DbTriggersService found no AurPartTriggerSetHighlight export. An ordinary caller taking the address of DbTriggers.OnSetHighlight failed CS0122. The Rust-only API does not update the managed state. The previous standalone helper does not call the new Rust registry. Neither route reaches the complete owner.

I approve only approval 15 highlight access in NWNAnalog alloy-host/DbTriggers.Highlight.Bridge.cs through the existing partial declaration. Require an absent game setter slot and a current #30 entry. Pass its real registered key, on, signed height and half to the unchanged OnSetHighlight using CX's generated AurPartTriggerSetHighlightFn. Keep all validation of the network fields in the existing producer and LiveTriggers. CX and Rust own the state and calculation. No new CX source edits, original game calls, color changes or drawing changes.

### 311. Standalone trigger color and alpha access for #32

Verified origin/perf/alloy-renderer at 4d1a0f101c7d3b5b775c594c78b077b2e85c685d with matching isolated bundle 3289359a48d8a5930913664a80316457d3622223 before this exception. DbTriggersService could not chain AurPartTriggerSetHighlightParams in the installed standalone process. The additional ordinary host caller using the generated function pointer type failed CS0122 at OnSetParams. Assigning Entry.Colour directly would replace CX's own operation. The earlier in-file helper is unnecessary with the partial declaration from #30.

I approve only approval 15 color access through NWNAnalog alloy-host/DbTriggers.Params.Bridge.cs. Require the game slot to be absent, resolve the registered key for the current scene and object, then pass the RGB address and alpha synchronously to the original OnSetParams through AurPartTriggerSetHighlightParamsFn. The last two ABI positions are read only by the absent game chain and stay at default. No in-file CX changes, new native exports, manual enrollment, shader changes or drawing decisions.

### 312. Bind trigger eligibility to the current #33 pick

Verified origin/perf/alloy-renderer at ae35b733965fa7b521765b1e3567f78e9e893ad0 with matching CX bundle 3289359a48d8a5930913664a80316457d3622223 before this exception. The --trigger-picks trial issued HitQuery.Pick with all object slots ignored in CX worlds using both installed exits and the controlled raised copies. The closer payload still won from both directions. Bit 30 off lost both. Ignore and IgnoreBits apply to object slots. DbTriggers.Cast tests the separate list and shortens the segment before returning, so rejecting the winner loses the farther eligible transition. Removing and reinserting live prisms would corrupt their lifetime. An external partial HitQuery trial failed CS0260 at HitTest.cs line 16. A bridge alone cannot provide a query field or reach the loop before the box test. The former zero-key check no longer identifies a registered trigger. Do not store ambient filter state.

I approve carrying the earlier eligible-ID input forward only by making HitQuery partial in managed/Alloy/Db/HitTest.cs and adding one standalone-only eligibility guard to DbTriggers.Cast before its box test in managed/Alloy/Db/DbTriggers.cs on nwnanalog/update-v0186. Keep the nullable IDs and membership check in NWNAnalog alloy-host/HitQuery.Triggers.Bridge.cs. Null preserves the original query. An explicit empty set admits no triggers. Keep original surface masks, cast order, intersections, hit records and Rust implementation. No other CX edits or changes to the pristine checkout.

### 313. Expose the installed preview archive location for #41

Verified origin/perf/alloy-renderer at f159f7d6b9af2da5e0dec616197c6c73803417bc and the matching CX bundle 1d7112749cdf07e950dd638c290e6288f1ae7c84 before this exception. The unmodified client-profile viewport control reached Vulkan and refused all seven default palettes. InstalledScene supplies the bytes, but TexRegistry.LocatePalette requires the real physical location for the worker. The CLI opens a single explicit KEY. It has neither the live ResourceCatalog callback nor the original executable globals required by ResLocate.Attach. The native resource index exports a Godot extension initializer only. A public bridge compiled with the release KeyBif failed CS1061 for Bif and Offset on its resource rows and CS0122 for _byName, _bifNames and Table(int). Reading the whole image or duplicating the archive parser would bypass the native location and read path.

I approve only a read-only NWNAnalog bridge in alloy-host/InstalledTextureFiles.Bridge.cs for the v0.18.6 InstalledScene preview. Bind the existing KeyBif name index, path list and original Table(int) lookup for the single mounted KEY. Pass its physical path, offset, size and type through TexRegistry.ITextureFiles. No mutation, new parser, texture selection, decoding, worker changes, live catalog changes or edits to any CX file. The native registry must handle all requests, failures and retirement.

### 314. Carry forward the three standalone G-buffer allocations for #41

Verified origin/perf/alloy-renderer at 66850dcca425126a2b059b3cdfc71601b72379f0 with matching bundle 1d7112749cdf07e950dd638c290e6288f1ae7c84 before this exception. The original v0.18.6 allocation path passed the 48-lamp window and the lit jar, but the installed dry plc_i05 streaming control emitted three unread writes at SSR before the first emitter step and another three at OIT. In a frame without lighting work CX deliberately returns idle from the deferred pass. Rust records an attachment write even for a discarded store. A dummy light, resetting alias state, switching off effects or ignoring a refusal would change behavior. The private VkSceneTargets drops previous targets on resize and invokes the local Made with fixed lane names. The separate Targets.Bridge.cs trial returned CS1739 on both VkEnsure and VkSceneTargets and CS0103 on Made. No caller or public setting can supply these three arguments.

I approve only the prior three-allocation exception on nwnanalog/update-v0186. Route the three alias arguments of G0, G1 and G2 in managed/Alloy/AlloyRenderer.VkColour.cs through the separate managed/Alloy/AlloyRenderer.GBuffer.Bridge.cs. A standalone build supplies no alias for these three allocations. The game retains the original lanes. Keep creation, failed allocation retries, resizing, memory ownership, G3, all other aliases, passes, shaders and Rust validation intact. No pristine checkout edits.

### 315. Restore the standalone panel viewport input for #41

Verified origin/perf/alloy-renderer at 9e3800b39b37255f6f0d144646c7ee843ebd3155 and the matching CX bundle e73ccd444959224bd18f4724bc1eed57d91ef154 before this exception. On the isolated 5135 launcher the Multiplayer center at 110% returned slot 1 instead of 2 on three successive presentations. Both the window transform and SeamFrame reported 1.1. RenderSnapshot and the hit ray share GuiUpscale.Ask. The original implementation needs the game executable's CameraUpscaleViewport and camera shell. Neither exists in the native client. The Rust panel service provides offsets for known panels in a module and cannot supply a window scale. The separate GuiInput.Bridge.cs probe produced CS1501 on the three-argument binding, CS1739 on Ask and CS0117 on SeamFrame.PanelRect. A host-only change to the click would leave drawing and input on different camera transforms.

I approve only the earlier standalone viewport input for the v0.18.6 client. Bind and release NWNAnalog's existing WindowInputs.PanelRect with its real viewport in alloy-host/SeamFrame.Bridge.cs and WindowSurface.cs. On nwnanalog/update-v0186 only, let managed/Alloy/Seam/GuiUpscale.cs accept this native camera input where the original executable and shell are absent. Keep binding and field access separate. Preserve CX camera and scene validation, original game operation, scale-one behavior, world and perspective handling, Rust panel offsets, projection, picking, text, animation and drawing. No fabricated handles, input correction, scale override, shader changes or edits to the pristine checkout.

### 316. Observe the native grass walkmesh registrations for #41

Verified origin/perf/alloy-renderer at f28ef29d3afd895f4c29f50d0ef377db905411ba and matching bundle 0300fc5af88916a646a52e30cb0755fc04dcc96b before this exception. Live 5135 trial 1798515173330 returned 840 registrations for 100 DensePerf tiles. GrassField.EnrolDb now admits both walkmeshes and eligible border visuals. The total cannot establish whether the required walkmeshes were registered. Calling MeshDefHas again could count candidates the native registry never admitted. A read-only external probe compiled against this release failed CS0117 for GrassField.AabbEnrolled and CS0122 for GrassField._bg.

I approve only moving the existing read of _bg.AabbEnrolled in the isolated grass check into a named read-only project bridge, alloy-host/GrassRegistration.Bridge.cs, shared by the check and the host report. Keep the original total. Verify both native counters during use and retirement. No private writes, alternate enumeration, new enrollment decisions, changes to grass behavior, or edits to any CX file.

### 317. Supply visible body grafts to standalone grass on v0.18.6 for #41

Verified origin/perf/alloy-renderer at 6598453fc5afc7e16c44a78d9530a187c89a058b and matching CX bundle 0300fc5af88916a646a52e30cb0755fc04dcc96b before this exception. The installed DensePerf control reproduced §4.40 with normal actor admission. Five single-model ogres registered 5, 4, 5 and 0 across movement and withdrawal. Five pmh0 skeletons with fifteen installed body grafts each registered zero. HitBounds.Refresh keeps per-object bounds. Both paths in WalkPushers use the private VisitPusherObject which skips attachments and returns on empty root bounds before using the creature position. Neither Gob.Append nor an external reader of SceneDb.Pieces can supply this local test. No callback is offered there. Giving a skeleton invented hit geometry would change collision.

I approve only carrying §4.40 to this version. Keep the native visible graft observation in the project-owned alloy-host/GrassGraft.Bridge.cs. On nwnanalog/update-v0186 only, permit one standalone condition at the empty-root rejection in managed/Alloy/Pass/GrassField.Push.cs for an otherwise eligible creature with a visible, directly attached body graft with valid CX geometry in this scene. Keep bare rigs, weapon-only attachments and reference models excluded. Preserve original game behavior, attachment and hit data, grid, culling, displacement, shaders and lifetime. No edits to the pristine checkout.

### 318. Bind the standalone model compiler to the session catalog for #41 on v0.18.6

Verified origin/perf/alloy-renderer at 7f06351d288611deacd4b7c44777b54c210e7dfe and matching CX bundle 0cf1091a0710ff4c2145d87f914c6e7af0a0b111 before this exception. The unchanged single-model API compiled and reopened a placed jar through ModelCache. NWNAnalog then supplied real enumeration through model_catalog.bridge.inl and ModelCatalog.Bridge.cs, and real locations through TextureFiles.Bridge.cs. The installed run returned 32,872 names and the BIF location yet ResLocate.OfType(2002) returned zero and ModelFeed.TryParseFresh failed for the same model with unresolved game globals. OfType only accepts the original resource manager and its string list. TryParseFresh insists on the private ModelFeed.Source and Token. The worker token from the session IModelSource cannot supply that synchronous operation. No native callback for these inputs exists. Making a game resource manager, populating the cache for every model or copying the parse path would violate the goal.

I approve only the paired catalog inputs to the standalone batch and fresh model read path. On nwnanalog/update-v0186 only, allow one model-type input in managed/Alloy/ResLocate.cs and a partial declaration and input site in managed/Alloy/ModelFeed.cs for the real location of the current session model. Keep the private token binding in a separate project-owned bridge. Retain the original parser, material sync hint, binary filter, model and supermodel decisions, worker cache, serializer and file writer. Other resource types and original game behavior stay unchanged. No changes to the pristine checkout.

### 319. Standalone native model compiler entry points for #41 on v0.18.6

Verified origin/perf/alloy-renderer at 3cceed4a3757f0ce9fe8b512358cdfcad244fb6b and matching CX bundle 34d334f6b1483fd80e3f40caa7065b90a16adbdd before this exception. With the session catalog attached and both original compile modes writing correctly to explicit test paths, Program.ConfigureDirectories published the real MODELCOMPILER alias. EngineLink.AliasPath resolved it. After ModelCompile.Attach and Install, ResolveDir still returned null, ChatRunConsole("compilemodel") returned false and Install reported that Rust could not install the game hooks. The standalone host also returned its generic usage and exit 2 for --compile-model. cxrs_mdl_compile_init receives the callbacks before init_single_service correctly refuses the unrecognized executable. Rust resolve_model_compiler_dir only reads the original game globals. on_func_interp and on_emit_startup_info are private, have no exported invocation and have no production child module. The normal chat call requires a game FuncInterp symbol and game message buffer. A project-only binding cannot invoke those handlers or reach the directory used by write_compiled_mdl. An alternate parser or fabricated game identity is prohibited.

I approve only the following access on nwnanalog/update-v0186. In rust/cx_host/src/services/alloy/model_compile.rs allow a named child module and one standalone input for the real compiler directory. In rust/cx_host/src/services/hud/chat.rs allow a named child and a call on the unresolved FuncInterp path for the existing model commands only. Put the access and release in separate bridge files. Use the original Rust console pipeline, handler, command matching, formatting, ingest and registered managed callbacks. Permit only the dedicated, explicitly requested headless compiler process to deliver the original startup event for a real headless plan. Never deliver it in the live client. Preserve build checks, original hooks and game behavior, permissions, server commands, parsing, serialization and file policy. No change to the pristine checkout.

### 320. Return the native compiler exit code for clean standalone shutdown on v0.18.6 for #41

Verified origin/perf/alloy-renderer at 7751fb3203fe323665d75565ecc645eab9bb7205 and matching CX bundle 95fd3b86e179677a888d766bac2e987a8846c9b1 before this exception. The dedicated headless process invoked the unmodified OnHeadlessStartupInfo via the original Rust handler. A waited child wrote identical installed models with explicit and default destinations and returned 0 for each. A missing model returned 1. Each of these three processes logged twelve teardown errors, including static strings, live navigation RIDs and a live allocator. A refused plan returned through the extension and SceneTree normally without those errors. ModelCompile.cs calls Environment.Exit after its own flush. Callers and separate bindings cannot unwind a managed finally or finish a Godot invocation after that call. The callback has no exit sink and executing the mode switch separately would copy or bypass CX behavior.

I approve only one conditional handoff immediately before Environment.Exit in managed/Alloy/ModelCompile.cs on nwnanalog/update-v0186. Keep the receiving scope inside a separate project-owned model compiler bridge. Only the dedicated standalone CLI call on its admitting thread may accept the original exit code after the original flush and return to the application for release and exit. Preserve the original process exit otherwise. No change to arguments, compilation, native callbacks, results, game startup or the pristine checkout.

### 321. Expose the existing #39 key bridge inputs to the v0.18.6 Rust verifier

Verified origin/perf/alloy-renderer at 531e3466f35fc0c97f308eb4001c39f3c1492773 and its matching standalone bundle d7ed89183f5471656f79b53dce587dcd19406115 against clean d5083fdb before this change. Verus 0.2026.11.29.f823b28 with the crate's Rust 2024 edition verified 384 obligations across ui::widgets and ui::knob_panel on the pristine release. The standalone crate stopped at twelve diagnostics. Its §114–116 bridge types, SDL defaults and four shared key functions are invisible to the original contracts. A verifier-only attempt using --no-external-by-default stopped on 45 errors, including unrelated trait implementations in content_pool and draw_recipe. NWNAnalog key delivery already passes installed field and shortcut checks. It cannot expose Rust declarations to the verifier.

I approve only verifier declarations under verus_keep_ghost for TextKeys, SettingsKeys, CaptureKeys and their original SDL values in text_keys_bridge.rs, settings_keys_bridge.rs and capture_keys_bridge.rs on nwnanalog/update-v0186. First check the bridge files alone. Preserve the existing data layout, values, original contracts and execution. No assumed function results, new runtime path, input conversion, upstream source change or change to the pristine checkout.

### 322. Verify the four existing #39 standalone Rust key functions with the original contracts

Verified origin/perf/alloy-renderer at 18cb7a97bfad711bc293c8a7335eddef6a47992c with matching bundle 71d5b4b603fad1283c66520359c036eb5aba5a94 before authorizing this exception. The §321 bridge-only run resolved the eight type and default references. Verus still refused exactly text_key_classify_with, edit_key_dispatch_with, mod_bit_of_with and key_capture_on_key_with because their declarations have no verifier attributes. The verifier suggested assuming the functions. That would leave the bodies unproved. Neither the NWNAnalog caller nor a separate Rust declaration can add a verification contract to an existing function body. The six focused Cargo runs passed all 25 tests but cannot restore those proofs.

I approve only verus_keep_ghost annotations on those four existing standalone helper declarations in rust/cx_core/src/ui/widgets.rs and knob_panel.rs on nwnanalog/update-v0186, with proof-only input facts and contracts in the corresponding three named bridge files. Verify the native result bounds, editing priority, modifier mask and capture state for the shared paths and keep the stock entry guarantees intact. No change to executable behavior, no assumed results, no weaker original preconditions or postconditions and no change to the pristine release.

### 323. End the withdrawn inventory item tooltip lifetime for #39

Verified origin/main at 62b5d7f80dbf8d0dc7d1f596db7006a1c1b9b0f6 with matching standalone bundle 7e246fc4f0fcfa26beef12651eeca320f964397b before authorizing this exception. On stable v0.18.6 the NWNAnalog inventory producer already removes the old membership and publishes the replacement before the next pointer event. The original reader and native caption composer return the new data. In the two panel runs 1798543801077 and 1798545048745 the first subsequent motion on the same slot still missed the new read in both the player and associate windows. InventoryWindow.HoverTip returns early for the retained numeric key and store state. Replacing input rows cannot retire the private tooltip. SuppressItemTip would also reject the first legitimate hover, and closing the entire window would discard unrelated interactions. The existing press, drag and last-click exceptions do not retire the tooltip.

I approve only calling the original tooltip Cut method for a matching uint key during WithdrawStandaloneItem in the project-owned InventoryWithdrawal.Bridge.cs partial. Keep CX in charge of hover, delays, composing, caching and drawing. Preserve unrelated keys, same-membership caption updates, merchant hover, input routing and both window lifetimes. No edit to upstream files, the separate standalone checkout or the pristine checkout.

### 324. Bind the latched window scale for #39 GUI animation

Verified origin/main at 6195fb479ac75d54ceba8e92f4e8b97b70d4803d with matching standalone bundle 7e246fc4f0fcfa26beef12651eeca320f964397b before authorizing this exception. The earlier approved scale input reached SeamFrame.Latch and GuiUpscale in the main run 1798571170259. At the same 125% viewport, both portrait queries were correct but DbAnim.GuiScaleNow returned 1. The original DbAnim.Behavior.cs reads EngineFn.GetGuiScale once and caches the absent original process symbol. Repeatedly publishing the window input cannot populate that separate reader. TestGuiScale is for off-device tests. The old standalone client consumed SeamFrame.GuiScale so all views of a snapshot shared the first latch.

I approve only the GUI animation input in the project-owned DbAnimScale.Bridge.cs partial. Bind the existing GetGuiScaleFn slot to read the active CX latch on successful window admission, reject an existing reader and restore the prior lookup state on verified owner release in SeamFrame.Bridge.cs. Keep the old in-file animation change removed. Preserve original resolution, self-checks, animation, transforms and calculations. This does not authorize changing font access, generated symbols or either CX checkout.

### 325. Supply the #39 font baker with the same latched window scale

Verified origin/main at 28aab5cbf48f069808bd2ebf912dc26d77a528be with matching standalone bundle 7e246fc4f0fcfa26beef12651eeca320f964397b before authorizing this exception. The user approved the actual window scale input for font baking. In offscreen run 1798571356202, SeamFrame and the separate DbAnim bridge both reached 1.25, but TextFontBake.GuiScale still read 1. Its public method refused a raw scale argument (WindowFontScaleProbe.cs, CS1501). A separate partial declaration compiled alongside the original TextFontBake.cs failed at line 12 (CS0260). No scale reader field exists there. Views.g.cs:5383-5387 and 5535 cache the original process symbol resolved through SymbolMap.GetGuiScale. The Rust platform image lookup searches the main executable, so exporting a function from the extension cannot supply it. A same-name EngineFn shim would shadow unrelated engine functions. Directly setting the grid would bypass CX and be overwritten by FollowScale.

I approve only a conditional raw input at managed/Alloy/Db/TextFontBake.cs in GuiScale on nwnanalog/update-v0186. The separately named project bridge SeamFrame.Bridge.cs may expose the existing CX latch for the lifetime of the bound window only. Keep the original engine expression when unbound and in original builds. Keep FollowScale, the Rust P19TailsTextBakeGuiScale calculation, TextObjects.SetGuiToPixel, font refresh decisions and release intact. No generated, shader, Rust, pristine or original-game changes.

### 326. Connect the #39 chat window skin to its own area catalog

Verified origin/main at 8a9594a29b5ffdc8cda87d5d76e21715efbc68ee with matching standalone bundle 4fef6aec342987ac6c8c1df2f6b5a72df79b2746 before authorizing this exception. The earlier chat artwork approval covers the actual chat portraits and window art. With installed data and both portrait bands already bound, session.txt:1477,3787 and storm-model.txt:1478,3789 refused the native ui parts on the first draw of each admission. Earlier live checks recorded two text commands and no skin commands on all six entries. ChatService.OnFrame calls ChatSkin.Probe before the original DrawArt. The private shared Skin cannot be bound via Begin, which returns null until Arm succeeds. NativeChrome.NewSkin would create a different owner. The existing project CatalogHas hook is reached during Arm, but its only late binding is the FPS readout. Calling BindCatalog there would also invalidate the just-latched probe epoch. The separate settings panel can draw inside that same window and must keep its own two skin owners.

I approve only the existing project-owned Skin.Catalog.Bridge.cs and ChatService.Bridge.cs for the admitted primary chat draw to claim the actual shared Skin, guarded by its current recording owner and area catalog. Use the existing KnobPanel artwork binding for chat settings. Rearm the original probe at admission and release only these recorded owners with chat portraits on rollback, travel and disconnect. Do not change Theme, the native verdict, policy, names, geometry, draw order, FPS ownership or other windows. No edits to either CX checkout.

### 327. Bind the #53 Photo Mode panel to its admitted camera catalog

Verified origin/main at 2dc06e2eca37b053a3851ccd3fd538b5f00a8f2d with matching standalone bundle 4fef6aec342987ac6c8c1df2f6b5a72df79b2746 before authorizing this exception. After the #39 chat connection the installed session and storm-model logs still show a refused ui skin immediately before all four photo panel checks at session.txt:2429,4737 and storm-model.txt:2431,4740. Live checks 8112 and 41888 had the same refusal while other owners resolved art. Camera inputs, registration, rendering and catalog publication alone left this window without a catalog. PhotoPanel.Attach registers a Window whose Draw calls its private S.Skin.Begin. That Window exposes no reference to the actual ThemedSkin.Raw. Neither the FPS nor the chat draw owns this skin. Binding a newly created skin would affect another instance. Identifying and intercepting a registered draw by its delegate type would require replacing a callback to infer the same ownership that the existing partial can access directly.

I approve only a project-owned PhotoPanel partial in PhotoWindow.Bridge.cs exposing the actual S.Skin.Raw for its existing BindCatalog and ReleaseStandalone calls. Bind the current area catalog during validated PhotoWindow.Sync, release a new binding on refused admission, and release it on successful StopStandalone. Preserve wrong-camera and stale-player refusal. Keep the binding across Tab visibility changes within a camera lifetime. Keep CX in charge of visibility, the theme, probe, module edge, draws, editor, input, timeline, capture and release decisions. No CX source edit or generated changes.

### 328. Attribute #39 live chat evidence to the actual CX recorder

Verified origin/main at 9d689277b45cf1f0e82c7b254bb7c507102db0cd with matching standalone bundle 4fef6aec342987ac6c8c1df2f6b5a72df79b2746 before authorizing this exception. The two original private GUI trials i39on6d8fcb9769 and i39off8ab934d771 recorded two text commands and no skin commands on each of six visits. The opt-in live chat check requires a positive count at all three visits. I traced that count through ChatConnection.Stats and the unmodified v0.18.6 UiHost.DrawFrame and UiDrawList.Add. Stats used any vertex in the chat rectangle from any window. Constraining it to the native layer alone would still admit another window on that layer. UiCmd contains no window identity. The native batcher can also extend a preceding command, so comparing command counts before and after the draw loses merged vertices. The installed catalog checks can wrap a single draw to observe a particular frame texture, but the live report is read after the draw has returned.

I approve only the existing project-owned ChatPortraits.Bridge.cs recorder to retain the current native frame number and the first and ending vertex offsets of its existing callback. Expose the main chat recorder through ChatService.Bridge.cs using the existing choice of chat band. Intersect the diagnostic counts in ChatInputs.cs with that recorded range in its own layer and frame. Forget the range on release. Verify the live check refuses a missing skin at each visit. No new draw, changes to rendering, host-generated artwork, geometry, input, registration, texture ownership or changes to either CX checkout.

### 329. Verify the six #39 chat channel labels on v0.18.6

The earlier chat approval covers the six channel names from the active TLK, including server overrides. Under standalone CX 4fef6aec the installed check tlk39native attached the same NWNAnalog ChatConnection.ChannelLabel reader as the live client. All six direct reads matched installed data. On entry and after area replacement FilterChannel.Editable made zero calls and returned the six numbers 66751 through 66756. The settings tab and notification title both ask FilterChannel for the words.

The project reader alone cannot supply the private FilterChannel.Word call. It calls Native.TlkText directly. Neither nonpartial class exposes an input for it. The original function needs the executable's CTlkTable global, GetSimpleString and ExoString destructor. Supplying invented engine objects or replacing the general text reader is outside scope.

I verified `origin/main` at `a34495dc72e10395bc66fc6805b1267338152367` and the matching standalone bundle `4fef6aec342987ac6c8c1df2f6b5a72df79b2746` before approving the following change. The installed check repeated the result eight times across two catalogs. I approve only a standalone binding at the existing `FilterChannel.Word` call on `nwnanalog/update-v0186`. The separate NWNAnalog `ChatService.Bridge.cs` supplies access to the active chat connection's existing six-word reader. Its lifetime ends at area release and disconnect. Keep `Native.TlkText` unchanged for the original game. Preserve channel selection, tab and filter logic, notification decisions, settings, input, UI drawing, and the pristine checkout.

### 330. Verify #18 door placement and visual transforms on v0.18.6

The type 10 creation record and update mask 0x100000 carry visualTransform. The client supplies only the raw door placement. CX DoorFade.LocalBounds uses that raw position and orientation. HitTest needs the adjusted PartWorld. Baking the visual offset into the placement would move the fade test and duplicate CX composition.

In installed door_picking_check f9da2a9a on project c783796e and unchanged standalone 147b58a5, live-51852, the project supplied a 90 degree rotation and 3.5 metre lift through the installed t_door01 shell's original Gob slot 28. Slot 29 returned every one of the 640 bytes. Both LerpFloatRefresh and LerpFloatLerped were absent. VisualXform.Adjust left the position at (4, 5, 0). The separate effect reader is restricted to effect owners by §99. An effect serial cannot identify a gameplay door.

The proposed scope is to use that existing reader with the actual root channels of a disclosed dynamic door, through a separate NWNAnalog door bridge. Bind on admission or changed declaration, restore identity on reset, and release before withdrawal or rollback. No CX edits, new hook, computed pose, change to the fade or picking rules, or change to the original executable.

I verified `origin/main` at `d66490604499ed3d00c026e26e3f5978a44883a7` with matching standalone bundle `147b58a5f74d4f5fbcadc71520b550eec2e90d8d`. Under section 4 I approve only the extension of §99's existing standalone sample binding and release to the type 10 root input described above. Keep access in project `DoorVisual.Bridge.cs`, use the existing native channel owner and original setter, and retain the unbound control. Leave both CX trees unchanged.

### 331. Verify the #33 dynamic placeable root in CX picking on v0.18.6

The dynamic type 9 placement reaches HitQuery.Pick through WorldPick and HitTest.TestPart. CX DbXform composes the part matrices using ObjectBridge.ObjectVisualAdjust. NWNAnalog instead folded the instantaneous root channels into the placement and a second Godot matrix in object_stream.gd. It discarded timed transforms. Drive collision reads the replicated PWK placement. The static ClientArea record is separate. Neither requires a precomposed visual pose.

On project 79d89e5c, matching standalone 147b58a5, the installed door_picking_check in pick33control reached the actual dynamic plc_a08 chest, ID 742. DoorOwnerCheck verified its kind via Gob slot 33 and submitted a 90 degree rotation and 3.5 m lift through slot 28 with no reader. Slot 29 returned the same 640 bytes. In live-45840 both original LerpFloat functions were absent and VisualXform.Adjust returned the original position (7, 5, 0) and orientation. The §330 bridge also refused this chest as a door. §99's reader covers effect shells and §330 added only dynamic doors. The original declaration alone cannot reach the Rust adjustment.

The proposed scope is to share the existing standalone sample registration and release with the dynamic type 9 root using a project placement bridge, validating each actual owner kind. Bind only the authoritative channels on admission or change, keep the placement raw, release before rollback or withdrawal and restore identity on reset. Use CX's composed output for dependent gameplay queries. No change to either CX tree, game startup, physics, visibility rules, Rust, pick decisions or shaders.

After verifying `origin/main` at `8f23cdeb3f4eb5a6e5a2074180d7292ef1628b16` with its matching standalone bundle `147b58a5f74d4f5fbcadc71520b550eec2e90d8d`, I approve only the §99 sample binding and release for the dynamic type 9 root described above. Share §330's door binding in project `PlacementVisual.Bridge.cs` with the separate type check for each owner. Keep both unbound controls, the original CX composition and hit test, the authoritatively positioned PWK and the separate static placement path. No new CX modification.

### 332. Supply the installed NWSync store to the #39 loading screen on v0.18.6

On the ordinary main client the server accepted a character. The GUI loading model named ls_arelith and ls_loader. The catalog reported kind 5 for the installed assets, but CX logged that neither manifest hook was available and its reader stood down. TexRegistry.NwSyncWork refused the textures. LoadingBarBinding.ArtTexture then reported the failed LOAD_SCREEN bitmap, and the session ended. The installed metadata for the single manifest contains the DDS and TGA.

I tested the unmodified NwSyncReader.Attach, Open with the actual installed directory and manifest, and TryRead on the actual ls_arelith DDS. In the separate store39negative run on 29 December, project 9bc64e5b plus the new StartupCheck probe and standalone 147b58a5, Open armed the reader. TryRead logged nosym, returned Closed with zero bytes and disarmed it. Both EngineFn.Sqlite3OpenV2 and EngineFn.ZstdDecompressDCtx were null. On Windows SymbolMap resolves the former from the original main executable and the latter from a matching game's build address. Loading a library alongside this client does not provide either route. The existing process-based helper builds SQLite without thread safety and cannot serve as the CX worker library. Reporting this store as a loose file would lose the original NWSync read, cache, retry and scheduling paths.

The proposed exception is limited to the external SQLite and Zstandard ABI inputs on the existing partial NwSyncReader. Provide those standard functions directly from the project's libraries in a separate named NWNAnalog bridge with thread-safe SQLite. Keep the original game memory function and all other consumers unchanged. Use CX's own Attach, Open, Close, thread release and real catalog lifetime. No edit to CX, private-state assignment, substituted asset, new reader, lookup rule, game hook, failure suppression or change to LOAD_SCREEN.

After verifying `origin/main` at `deeec122003f6c07acc87142bb951f39504e1fdf` and matching CX bundle `147b58a5f74d4f5fbcadc71520b550eec2e90d8d`, I authorize only those standard library inputs to CX's installed manifest reader in project `NwSyncReader.Bridge.cs`. Scope the typed exports to that partial class alone and forward the unrelated game allocator reference unchanged. The backend supplies the catalog's installed directory, active manifest and lifetime. Preserve the original game and both CX trees, CX's read and decode paths, and failure reporting.

### 333. Send #39 inventory drag results through the active player connection

The 29 December main v0.18.6 session live-47504 used the installed standalone inventory with the real player, backpack, loot panel and NWNAnalog session. The player could pick up an item through the separate gameplay action. Five Take actions, including an automatic 255,255 and four positioned drops, and three Move actions each reached the original InventoryService.OnAction. Every one immediately logged that there was no connection and the action was not sent. CX marked the item pending and the old position returned. A prior drag-cancellation test and a test with a window action observer never exercised these senders.

The unmodified Drop and LootDrop choose Move, Take or Put for repositories, Equip for a worn slot and Merge for compatible stacks. OnAction checks ServerPolicy, computes the wire coordinates and chooses the destination. InventoryNative.Move, Equip and Merge call fixed RustHost exports. The first line of all three Rust senders in cx_host/src/services/hud/inventory.rs reads the same msg_ptr. The live failure proves that raw_message_ptr cannot obtain the original executable’s CNWCMessage from CClientExoApp here. Each sender also needs its matching game function. No item, pointer, server receipt or connection input on the existing standalone bridge supplies those game-only pointers. The fixed exports expose no outgoing callback. InventoryNative is not partial. Substituting an Act delegate would skip OnAction. Overriding the server route would change both the protocol and pending behavior. Neither is a valid connection.

Proposed scope on the separate branch only, pending a verified checkpoint. Add a standalone output selector at each of InventoryNative.Move, Equip and Merge. Forward only their final arguments into the attached player’s input. Keep the external callbacks and lifetime checks in a separate NWNAnalog inventory bridge. Keep the original game senders intact. No changes to drop selection, policy, fitting, slot or stack rules, coordinates, pending behavior, original startup, Rust, shaders or pristine sources.

After verifying `origin/main` at `60f9b6676a564c53e05d366aab367a8c519865e1` and matching standalone bundle `147b58a5f74d4f5fbcadc71520b550eec2e90d8d`, I approve only the three standalone output selectors in InventoryNative.Move, Equip and Merge on `nwnanalog/update-v0186`. Bind the final arguments to the current NWNAnalog player connection through InventoryMove.Bridge.cs. Preserve CX's Drop, LootDrop, OnAction, policy and pending behavior, all original game senders and both pristine checkouts.

Existing unauthorized modifications encountered while integrating the current entry must be addressed.

If an additional Alloy-side modification is genuinely unavoidable:

1. Identify the exact technical dependency.
2. Demonstrate why backend changes cannot satisfy it.
3. Explain the smallest necessary exception.
4. Record the failed attempt to avoid the exception and its narrow scope. Push and verify the pre-change checkpoint and matching bundle for every exception.
5. Only after this verification may you approve and make that specific change. If the need is unproven, keep the original implementation intact.

Continue independently achievable inventory work while awaiting a decision.

---

# 5. NATIVE INTEGRATION ONLY

Our backend must natively produce the inputs, state, ownership and lifecycle expected by Alloy.

**NO TRANSLATION LAYERS.**

Do not introduce:

- Renderer translation systems.
- Godot-to-Alloy scene conversion.
- Godot draw-list conversion.
- Intermediate rendering representations.
- Compatibility implementations.
- Parallel scene representations for rendering.
- Duplicate calculations.
- Duplicate resource decisions.
- Duplicate scheduling decisions.
- Duplicate state ownership.
- Custom implementations that imitate Alloy behavior.

Where incompatibilities exist, change our backend at the authoritative source.

If the server or backend currently produces data in a format unsuitable for Alloy, modify the backend to natively provide what Alloy requires.

Preserve server authority, networking semantics and gameplay rules.

Necessary native function bindings may transport inputs and results across language boundaries. They must contain no substitute behavior, semantic conversion or independent rendering decisions.

Alloy must retain ownership of every responsibility it already implements.

---

# 6. MANDATORY EXISTING-FUNCTIONALITY CHECK

Before introducing ANY new functionality, establish whether CX/Alloy already provides it.

This requirement applies even when the proposed functionality appears unrelated to rendering.

Consult the existing function inventory and inspect the relevant original source.

Determine:

1. Does Alloy already implement this operation?
2. Does Alloy already perform an equivalent calculation?
3. Does Alloy already own the relevant data or state?
4. Does Alloy already provide a service that performs this responsibility?
5. Does Alloy normally invoke this functionality through another execution path?
6. Are we about to duplicate something Alloy already does?

If the answer to ANY of these questions is yes, use the existing Alloy implementation.

If the answer is uncertain, investigate the relevant original implementation before writing any substitute code.

**Uncertainty is not permission to implement something yourself.**

The absence of a direct public entry point does not authorize recreation.

The absence of an existing backend connection does not authorize recreation.

The existence of a working Godot implementation does not authorize retaining it in Alloy mode.

---

# 7. INTERNAL FUNCTIONS

Functions previously classified as internal to Alloy are outside the independent implementation scope.

Leave them alone.

Allow Alloy to invoke them through its existing execution paths.

You may inspect them when necessary to understand the requirements of the current integration entry.

You may not independently:

- Recreate them.
- Replace them.
- Bypass them.
- Duplicate their decisions.
- Manually orchestrate internal operations already managed by Alloy.

If an internal function is not executing because a required upstream connection is missing, establish the correct upstream connection.

Do not independently invoke every internal helper merely to claim coverage.

**The objective is complete native ownership through Alloy's intended execution paths.**

---

# 8. BACKEND IMPLEMENTATION

You may modify or introduce backend functionality where genuinely necessary to satisfy the requirements of the current inventory entry.

Before introducing new functionality, verify that it does not already exist within CX/Alloy or our own engine.

Reuse existing functionality wherever available.

Where both Alloy and our backend implement the same responsibility, Alloy takes precedence in Alloy mode.

All new code must have a direct, demonstrable relationship to the current integration entry.

Implement only what is necessary to establish the correct native connection.

Do not introduce functionality to compensate for incomplete integration elsewhere.

---

# 9. COMPLETE REMOVAL OF DUPLICATE FUNCTIONALITY

Once an Alloy capability is connected, fully disconnect the corresponding legacy implementation in Alloy mode.

This applies to:

- Godot rendering methods
- Godot processing methods
- Existing custom renderer implementations
- Custom backend implementations
- Intermediate processing systems
- Duplicate calculations
- Duplicate resource preparation
- Duplicate decision-making
- Duplicate ownership
- Previously introduced workarounds

Disabling the final output while continuing to perform the underlying duplicate work is insufficient.

The old implementation must cease executing the responsibility transferred to Alloy.

Verify the original Alloy implementation again after disconnection.

If the functionality stops working when the old implementation is disconnected, the integration is incomplete.

Resolve the missing Alloy connection.

**Do not reconnect the old implementation as a fallback.**

Remove the retired renderer's code and runtime dependencies as each responsibility is handed over. A hidden fallback or duplicate startup work still counts as an incomplete removal.

---

# 10. STRICT SCOPE CONTROL

At all times, you must be able to identify the specific inventory entry currently being integrated.

Every investigation, code change and debugging action must directly contribute to completing that entry.

If an action does not contribute to completing the current entry, DO NOT DO IT.

The following activities are explicitly outside the scope of Phase 1:

- Rediscovering Alloy's architecture.
- Repeating the function inventory.
- Exploring unrelated rendering behavior.
- General codebase cleanup.
- Unrelated refactoring.
- Performance optimization.
- Architectural redesign.
- Speculative improvements.
- Investigating unrelated visual discrepancies.
- Implementing features outside the inventory.
- Preparing systems for hypothetical future requirements.
- Developing alternative rendering techniques.
- Improving existing Alloy algorithms.

If you discover an unrelated issue, record it briefly and continue with the current integration entry.

---

# 11. ABSOLUTE PROHIBITION ON PREMATURE VISUAL DEBUGGING

**DO NOT ATTEMPT TO FIX VISUAL ISSUES UNTIL EVERYTHING IS PLUGGED IN.**

The current objective is complete native Alloy integration.

Visual correctness is a separate phase.

Until every required integration is complete, the following activities are prohibited:

- Debugging visual discrepancies.
- Correcting lighting appearance.
- Correcting shadow appearance.
- Adjusting colors or materials.
- Adjusting animation alignment or blending.
- Correcting terrain seams.
- Correcting graphical artifacts.
- Tuning rendering parameters.
- Comparing visual fidelity against Godot.
- Investigating why an otherwise connected feature looks incorrect.
- Performance profiling or optimization.

An incorrect visual result does not automatically constitute an integration failure.

If a visual issue is encountered:

1. Confirm the original Alloy implementation is executing.
2. Confirm the required backend inputs are being supplied correctly.
3. Confirm the required dependencies and initialization are present.
4. Confirm the corresponding legacy implementation is disconnected.
5. Record the discrepancy in the deferred visual issues list.
6. Immediately continue with the next integration entry.

**Do not investigate the visual discrepancy further during Phase 1.**

The only exception is when an issue demonstrably prevents integration itself, such as:

- A crash.
- A missing required input.
- An invalid resource.
- Failed initialization.
- An unreachable Alloy execution path.
- Invalid ownership or lifetime.
- Failure to execute the original implementation.

Even then, resolve only the integration failure.

Do not spend time polishing an incomplete renderer.

---

# 12. MANDATORY INTEGRATION VERIFICATION

During Phase 1, VERIFIED means **verified native integration**.

An integration may receive VERIFIED status only when:

- The original Alloy implementation is demonstrably executing.
- Its intended execution path is being used.
- Real application data reaches that implementation.
- Required inputs and dependencies are supplied.
- Alloy owns the applicable behavior and decisions.
- The corresponding legacy implementation is disconnected.
- Verification succeeds again after disconnection.
- Relevant creation, update, destruction and failure scenarios have been exercised.

Visual perfection is not a Phase 1 verification requirement.

Compilation, registration, mock objects, synthetic fixtures and isolated unit tests alone are insufficient evidence.

A successful visual result produced by a duplicate implementation is a failed integration.

A successful test of a substitute implementation is a failed integration.

**Verification must establish that Alloy itself is performing the responsibility.**

---

# 13. CLASSIFICATION ERRORS

The existing inventory is authoritative for execution order.

However, an incorrect classification does not override the absolute requirement that Alloy perform every capability it provides.

If working on the current entry reveals that another existing Alloy function requires external integration:

1. Correct its classification in the existing inventory.
2. Record the evidence for the correction.
3. Add it to the integration queue.
4. Continue with the current entry.

If a previously classified internal function actually requires an external connection, correct its classification.

If a previously unresolved function is established as necessary, add it to the integration queue.

If a previously connected function is discovered to be bypassed, duplicated or incorrectly connected, return it to the integration queue.

The classifications of the initial inventory do not place an artificial limit on the number of required integrations.

This provision does not authorize restarting discovery or conducting another general inventory.

**Never implement missing functionality yourself merely because its existing Alloy implementation was incorrectly classified.**

---

# 14. SUBAGENT DISCIPLINE

Use subagents throughout the integration process.

All subagents must inherit every restriction and directive in this goal.

Subagents must remain focused exclusively on the current active integration entry.

Responsibilities may include:

- Investigating the original Alloy implementation.
- Identifying required native backend inputs.
- Identifying existing duplicate functionality.
- Implementing the backend connection.
- Independently verifying the connection.
- Verifying the removal of legacy execution paths.

Subagents may work concurrently on different aspects of the SAME integration entry.

They may not independently begin subsequent integration entries.

The primary agent remains responsible for independently verifying their conclusions and ensuring compliance with this goal.

Subagents are not permitted to circumvent restrictions imposed on the primary agent.

---

# 15. DEPENDENCIES AND BLOCKERS

If the current function depends on another incomplete inventory entry:

1. Complete as much of the current connection as possible.
2. Record the specific dependency.
3. Mark the entry as AWAITING DEPENDENCY.
4. Continue to the next inventory entry.

Do not descend into unrelated chains of investigation.

The following do not constitute genuine technical blockers:

- Difficulty.
- Complexity.
- Unfamiliarity.
- Missing backend functionality.
- Inconvenient dependencies.
- The amount of required work.
- An existing Godot implementation being easier to use.
- Alloy expecting inputs that our backend does not currently provide.

A genuine technical blocker requires documented evidence identifying:

- The exact condition preventing completion.
- The original Alloy implementation involved.
- The required missing capability.
- Why authorized backend changes cannot resolve it.
- What specifically would allow work to continue.

Once the initial pass is complete, revisit all outstanding entries in their original order and resolve their dependencies.

Continue until every technically achievable integration is complete.

Outstanding blockers must never be silently treated as completed integrations.

Do not advance to visual debugging while unresolved required integrations remain.

---

# 16. DEBUGGING DISCIPLINE

If an integration produces incorrect behavior, FIRST establish whether the original Alloy implementation is actually executing.

Then verify:

1. Inputs.
2. Dependencies.
3. State.
4. Initialization.
5. Execution order.
6. Ownership.
7. Lifetime.
8. Removal of duplicate execution paths.

Do not attempt to correct Alloy's behavior externally.

Do not spend extended periods debugging custom implementations of functionality that Alloy already provides.

If you discover an existing backend implementation that duplicates an Alloy function, replace that redundant execution path with the original Alloy implementation.

After two unsuccessful speculative fixes, stop guessing and obtain new evidence from the original implementation before proceeding.

Never use debugging difficulty as justification for implementing a substitute.

The prohibition on premature visual debugging remains in effect throughout this process.

---

# 17. PROGRESS TRACKING

Maintain the existing function inventory as the authoritative record of progress.

Use the following statuses:

| Status | Meaning |
|---|---|
| PENDING | Integration has not started. |
| IN PROGRESS | The single currently active integration entry. |
| CONNECTED | The original Alloy implementation is connected and awaits verification. |
| VERIFIED | Native execution and ownership have been verified with duplicate paths disconnected. |
| AWAITING DEPENDENCY | Another identified integration must be completed first. |
| BLOCKED | A documented technical condition prevents completion. |

Only ONE entry may be IN PROGRESS at any given time.

For each completed entry, record:

- Original Alloy function.
- Original source location.
- Backend connection location.
- Changes required.
- Native inputs supplied.
- Ownership transferred.
- Legacy execution paths disconnected.
- Verification performed.
- Remaining dependencies, if any.
- Deferred visual issues, if any.

Maintain a separate deferred visual issues section without investigating those issues during Phase 1.

When resuming after context compaction, interruption or a new session:

1. Read this goal.
2. Consult the existing inventory.
3. Identify the current phase.
4. Identify the first outstanding integration entry.
5. Resume execution immediately.

Do not restart discovery.

Do not reinterpret the objective.

Do not create a replacement work plan.

---

# 18. EXISTING EXECUTION CONSTRAINTS

- Preserve server authority.
- Preserve gameplay and networking behavior.
- Preserve existing UI functionality.
- Use Alloy for every graphical client launch and fail explicitly if it cannot initialize.
- No automatic renderer fallback.
- No silent error recovery through alternative implementations.
- Respect already running user games.
- Do not collect frame times while the user has another game open.
- Open visible tests on a secondary monitor whenever possible.
- Do not introduce runtime monitor restrictions.
- Do not terminate the client because a preferred monitor is unavailable.
- Do not disturb unrelated running applications.
- Do not substitute replay results for real DensePerf integration.

---

# 19. PHASE 1 COMPLETION CONDITIONS

Phase 1 is complete ONLY when:

- Every required integration entry has been addressed.
- Every required native connection has been established and verified.
- Every identified classification error has been corrected.
- All outstanding dependencies have been revisited.
- Original Alloy implementations are being used.
- Alloy owns every applicable capability it provides.
- No unauthorized Alloy modifications have been introduced.
- Existing unauthorized substitutions have been resolved.
- No substitute implementations remain active.
- No duplicate Godot execution paths remain active for transferred responsibilities.
- No semantic translation layers remain.
- Integration verification has been performed using real application data.
- All genuine blockers have been resolved or explicitly adjudicated by the user.

Do not declare Phase 1 complete based on:

- Compilation success.
- Successful startup.
- Successful registration.
- Partial rendering.
- Individual subsystem completion.
- Successful isolated tests.
- An arbitrary percentage of inventory entries.
- The exhaustion of the originally identified integration queue while known missing connections remain.

**Visual debugging remains prohibited until these conditions are satisfied.**

---

# 20. FINAL COMPLETION CONDITIONS

The overall goal is complete only after all three phases have been fulfilled.

The finished client must demonstrate:

- Reliable DensePerf entry.
- Reliable area travel.
- Reliable disconnection and rejoining.
- Correct player and NPC movement.
- Correct interaction and selection.
- Correct animation and equipment behavior.
- Correct terrain rendering.
- Correct lighting and shadows.
- Correct environmental effects.
- Correct combat and visual effects.
- Reliable window movement, resizing, maximizing and fullscreen transitions.
- Functional parity.
- Correct native inputs and focused verification of reported output and usability issues.
- Matched Alloy performance measurements under equivalent conditions, using existing reference captures where applicable.
- Stable resource ownership and teardown.

All applicable functionality must remain under Alloy's native ownership throughout.

---

# FINAL DIRECTIVE

You have already been provided with the working renderer.

You have already been provided with its source code.

You have already been provided with the function inventory.

You have already been provided with the integration task list.

Your job is to work through that list.

**IF ALLOY DOES IT, ALLOY WILL DO IT.**

Do not recreate it.

Do not imitate it.

Do not bypass it.

Do not compensate for it.

Do not replace it.

Do not modify it without explicit authorization.

Do not spend hours debugging visual issues while the renderer remains incompletely integrated.

**Take the first function.**

**Read the original implementation.**

**Make our backend accommodate it.**

**Plug it in.**

**Unplug the duplicate implementation.**

**Verify Alloy is doing the work.**

**Mark it complete.**

**Move to the next function.**

**REPEAT UNTIL FINISHED.**

**DO NOT DEVIATE FROM THIS OBJECTIVE.**
