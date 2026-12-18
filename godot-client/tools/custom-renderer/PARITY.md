# DensePerf renderer goal

A player can join DensePerf through the regular client using the custom renderer, play, change areas, disconnect and rejoin. The custom renderer draws the live world throughout. The existing Godot renderer is the explicit comparison reference for features, images and timing.

## Renderer ownership

No automatic fallback. Once the custom renderer is selected, it owns every world draw for the session. Missing features, initialization failures and rendering errors must be reported directly. Stop the affected run if it cannot render correctly. Never switch renderers or route individual objects, effects or shadow passes through the Godot scene renderer to conceal missing support. Godot can still host the application and provide RenderingDevice, input, presentation and UI. A user-facing choice at startup remains undecided.

## Current evidence

The standalone preview draws original terrain, cached directional shadows and four shadowed test lamps. It supports camera controls, grouped draws and optional GPU culling of point shadow casters. The [test notes and timings](README.md) cover static terrain. The client comparison still shows differences in materials and lighting. Live gameplay and parity remain unverified.

Both offline DensePerf areas load all 80 authored placeables. Their initial transforms and 224 casting meshes matched the client. The 48 braziers and 32 chests are usable objects shown in a frozen pose. Local light emission, particles, animation, interaction, nonzero rotations and live visibility still need coverage.

The regular launcher accepts `-CustomRenderer` for the session. Both startup choices passed the main menu check on the secondary display. The custom world pass consumes the current camera and published terrain and placeable instances. It has been tested with client streams and simulated admission records. Its lighting remains approximate, and the preview shadow passes have yet to be connected. A normal server join, area changes, disconnect and rejoin remain unverified.

## Coverage to verify

Use the current Godot client as the feature inventory. Expand this list as additional features surface. Record what was compared and any visible or behavioral differences before checking off an item.

- [x] Draw the 80 offline DensePerf placeables, verify their poses and caster counts against the client, and check visible geometry and shadow contributions in each path.
- [x] Select custom rendering at normal client startup and verify the main menu opens and closes with each selection.
- [x] Check custom rendering from real client meshes in a local fixture. Verify camera response, hidden and stale placeables, world retirement and explicit material failure with viewport 3D disabled.
- [ ] Match placeable materials, emitted lights, effects, interaction states, visibility and depth in the live client.
- [ ] Cover terrain, doors, area boundaries, material variants, transparency, water, grass and other scenery.
- [ ] Render characters, equipment, attachments, animation and moving shadow casters.
- [ ] Match lighting, shadow selection, environment, effects, particles and postprocessing.
- [ ] Connect to the normal client flow, preserving server visibility, gameplay, networking, camera controls, picking, interactions and UI. Verify the selected renderer owns the live world draws.
- [ ] Demonstrate join, play, area transitions, disconnect and rejoin on DensePerf. Verify renderer ownership and resource cleanup across transitions. Exercise initialization and rendering failures to confirm no silent switch occurs.
- [ ] Resolve remaining feature and image gaps. Record repeatable performance comparisons and explain residual regressions.

## Comparison method

Use the secondary display for all graphical tests. Compare both renderers at meaningful milestones under equivalent geometry, camera, lighting, viewport and quality settings. Check images and behavior before interpreting speed differences. Keep renderer development first.

Measure idle, camera motion, player movement and busy scenes in DensePerf with matched populations, including a walk with four active point shadows. Report mean, p95 and p99 frame times, movement cost relative to idle, and measured CPU and GPU costs. Aim for lower frame times without losing quality or features. A faster preview alone cannot establish live parity.
