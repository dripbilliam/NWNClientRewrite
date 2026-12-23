# DensePerf renderer goal

> Historical experiment. The current goal is `alloy-host/GOAL.md` and all graphical launches use Alloy.

A player can join DensePerf through the regular client using the custom renderer, play, change areas, disconnect and rejoin. The custom renderer draws the live world throughout. The existing Godot renderer is the explicit comparison reference for features, images and timing.

## Renderer ownership

No automatic fallback. Once the custom renderer is selected, it owns every world draw for the session. Missing features, initialization failures and rendering errors must be reported directly. Stop the affected run if it cannot render correctly. Never switch renderers or route individual objects, effects or shadow passes through the Godot scene renderer to conceal missing support. Godot can still host the application and provide RenderingDevice, input, presentation and UI. Use `-CustomRenderer` at startup to select the custom path. Omitting it selects the regular Godot client.

## Current evidence

The standalone preview draws original terrain, cached directional shadows and four shadowed test lamps. It supports camera controls, grouped draws and optional GPU culling of point shadow casters. The [test notes and timings](README.md) separate this preview from the live route. The live client uses area light, admitted point lights, separate scenery and actor depth maps for up to four selected lamps, grass with wind, planar fog, postprocessing, the selection glow and native particle effects including brazier flames. It separates native ambient, diffuse and emissive terms, and handles direct highlights, reflective alpha masks and scene reflections for ordinary unmapped materials. Directional shadows, weather, HDR, material and lighting effects remain incomplete.

Both offline DensePerf areas load all 80 authored placeables. Their initial transforms and 224 casting meshes matched the client. The 48 braziers and 32 chests are shown in a frozen pose for the offline check. The live check separately verifies particle submissions, local lights and the server Examine response for a picked brazier. Object use, wider rotation coverage and animated interaction states remain open.

The regular launcher accepts `-CustomRenderer` for the session. On December 18 the live custom trial used the menu, joined the stock local DensePerf module, walked 1.49 units, activated the registered travel trigger, rendered the second area on the same connection and rejoined through the menu. Both areas reported 100 terrain tiles, 80 placeables and the controlled player with viewport 3D disabled. In the first visit 41 of 48 actors were submitted and seven were outside the camera. The second area received a new render target. Disconnect returned to the menu, retired the texture and left zero workers on final exit.

The GPU pose test covers a synthetic four-weight skin, movement and retirement. The shared mesh test checks tint, opacity, culling and revocation. The point shadow test isolates contributions from each lamp and a moving actor, checks lamp retirement and reorder, and compares full images after restoration. Live screenshots show the player and surrounding creatures. Equipment changes, attachment accuracy across poses, palette and material fidelity, shadow fidelity, hidden creature transitions and interactions still need direct comparisons.

## Coverage to verify

Use the current Godot client as the feature inventory. Expand this list as additional features surface. Record what was compared and any visible or behavioral differences before checking off an item.

- [x] Draw the 80 offline DensePerf placeables, verify their poses and caster counts against the client, and check visible geometry and shadow contributions in each path.
- [x] Select custom rendering at normal client startup and verify the main menu opens and closes with each selection.
- [x] Check custom rendering from real client meshes in a local fixture. Verify camera response, hidden and stale placeables, world retirement and explicit material failure with viewport 3D disabled.
- [x] Draw live actors and verify a weighted GPU bone pose against expected pixels.
- [x] Render four selected point-light shadows during a live walk, using a separate actor map and retaining scenery depth when only the camera moves.
- [x] Draw the currently visible grass bins using the native wind positions, atlas, scene lighting, deformation function and fade. Verify RGB changes on all three custom captures with grass enabled.
- [x] Apply planar area fog and the existing color and sharpening programs to the custom image before UI. Check image restoration and verify live program dispatches.
- [x] Draw native particle packets on the custom target and verify their RGB contribution on join, area change and rejoin. Check placement visibility and revocation in both area fixtures.
- [x] Turn and reverse the live follow camera through 120 timed frames on each client and compare four-light shadow behavior.
- [x] Measure a three-unit walk while turning out and back, verify particle submissions and report times grouped by the population and lighting on each frame.
- [x] Compare grouped and individual rigid shadows against the same camera, geometry and lights, including motion, changed casting flags and removal.
- [x] Check selective actor face updates through a cube seam, departure and reentry against all 24 faces. Compare opaque terrain and prop batches to individual scenery draws as the lamp moves.
- [x] Verify a short ground click, server position, travel to the second area, disconnect and rejoin through the normal local session with the custom renderer selected.
- [x] Open and close the HUD area map on both clients after join, travel and rejoin. Match the explored tiles to the current player and area and check the marker position against the controlled character.
- [x] Pick a live placeable, draw the native glow, clear it and verify that the server opens Examine for the same object on both clients. Check that custom glow rejects stale identities.
- [x] Exercise group highlighting and release through the live input policy on both clients. Verify visible custom RGB changes and preserve absolute pose rows when excluding a stale member.
- [x] Compare installed door poses and a dropped armor model against Godot in a fixture. Verify removal on invalid model key, equipment ownership and loss of the world position.
- [x] Compare changing actor membership to full reconstruction and verify unchanged shadow commands survive another actor's blend changes.
- [x] Exercise a fast opacity change through two independent material caches. Check retained color, shader type, emission flag, texture and blend against the original materials in both fixtures and during live interactions.
- [x] Track native surface changes independently per stream. Compare complete material responses after shared-owner changes with reconstruction, verify removal of subscriptions and [count work on live walks](README.md#december-18-material-changes-during-movement).
- [x] Verify [scenery checks and slow frame details](README.md#december-18-scenery-checks-and-slow-frame-details) across both areas and join delayed shadow work to the measured custom submissions.
- [x] Check [actor material reuse](README.md#december-18-retaining-actor-materials-during-membership-changes) against full reconstruction during 100 roster changes in each area.
- [x] Identify the [first click shader](README.md#december-18-first-click-shader) and verify that both clients have it before publishing the walk destination.
- [ ] Reduce the extra time before drawing and the spikes on actor arrival and departure. Keep checking the complete frame, including long process intervals without a roster change.
- [x] Check independent ambient, diffuse and emissive colors in a mixed draw. Exercise stationary prop uniform changes, fast opacity writes, texture swaps, direct highlights and flat and cube scene reflections in the GPU fixture.
- [x] Verify full and partial scene reflection masks, opacity changes and mask removal against expected fixture pixels.
- [x] Verify quality 1 vertex and quality 2 fragment reflection coordinates, footprint-based mip bias and a filter change on the same scene texture against the two area fixtures.
- [x] Compare oblique albedo detail, mip bias and live filter and addressing changes with Godot on two shared panels. Verify a stationary off-camera masked caster refreshes on a sampler change.
- [x] Check native and standard cutout thresholds in one draw, unshaded sRGB filtering and tint against Godot, and stationary actor shadow changes against complete reference frames.
- [x] Match the [lit standard control and transparent blend](README.md#december-18-lit-materials-and-water) under the same directional lighting and filtering. Compare area, door poses and armor on the ground in both offline areas.
- [ ] Match point-light attenuation, shadowing and specular energy for ordinary materials. Compare enhanced live water, emission and mapped roughness separately.
- [ ] Verify mapped materials, reflection masks, named environment maps, anisotropic sampling, water, weather and HDR against the Godot reference.
- [x] Compare overlapping props under tint, blend and cutout changes against full reconstruction with four shadowed lights. Check that a tint-only change leaves the scenery shadow maps intact.
- [ ] Exercise live door opening, transition hover, ground item pickup, equipment updates and alternate selection styles.
- [ ] Match placeable materials, emitted lights, effects, interaction states, visibility and depth in the live client.
- [x] Confirm exposed background at the authored DensePerf stream joins on both clients. Reorient the same tiles in memory and verify zero exposed pixels in the test view, then restore the original image.
- [ ] Cover terrain, doors, area boundaries, material variants, transparency, water, grass and other scenery.
- [ ] Render characters, equipment, attachments, animation and moving shadow casters.
- [ ] Match lighting, shadow selection, environment, effects, particles and postprocessing.
- [ ] Connect to the normal client flow, preserving server visibility, gameplay, networking, camera controls, picking, interactions and UI. Verify the selected renderer owns the live world draws.
- [x] Confirm custom texture replacement on live area change, return to the menu, rejoin and worker shutdown. Verify that the area fixture stops on an unsupported material with viewport 3D disabled.
- [ ] Exercise additional initialization and rendering failures during real sessions to confirm clean shutdown with no silent renderer switch.
- [ ] Resolve remaining feature and image gaps. Record repeatable performance comparisons and explain residual regressions.

## Comparison method

Use the secondary display for all graphical tests. Compare both renderers at meaningful milestones under equivalent geometry, camera, lighting, viewport and quality settings. Check images and behavior before interpreting speed differences. Keep renderer development first.

Measure idle, camera motion, player movement and busy scenes in DensePerf with matched populations, including a walk with four active point shadows. Report mean, p95 and p99 frame times, movement cost relative to idle, and measured CPU and GPU costs. Aim for lower frame times without losing quality or features. A faster preview alone cannot establish live parity.
