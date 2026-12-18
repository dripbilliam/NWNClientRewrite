# DensePerf renderer goal

A player can select the custom renderer, join DensePerf through the regular client, play, change areas, disconnect and rejoin. The custom renderer draws the live world throughout. The existing Godot renderer remains available as a fallback and as the reference for features, images and timing.

## Current evidence

The standalone preview draws original terrain, cached directional shadows and four shadowed test lamps. It supports camera controls, grouped draws and optional GPU culling of point shadow casters. The [test notes and timings](README.md) cover static terrain. The client comparison still shows differences in materials and lighting. Live gameplay and parity remain unverified.

## Coverage to verify

Use the current Godot client as the feature inventory. Expand this list as additional features surface. Record what was compared and any visible or behavioral differences before checking off an item.

- [ ] Render real placeables in their authored poses and verify materials, visibility, depth and shadows against the client. Start here.
- [ ] Cover terrain, doors, area boundaries, material variants, transparency, water, grass and other scenery.
- [ ] Render characters, equipment, attachments, animation and moving shadow casters.
- [ ] Match lighting, shadow selection, environment, effects, particles and postprocessing.
- [ ] Connect to the normal client flow, preserving server visibility, gameplay, networking, camera controls, picking, interactions and UI. Verify the selected renderer owns the live world draws.
- [ ] Demonstrate join, play, area transitions, disconnect and rejoin on DensePerf. Verify fallback and resource cleanup across transitions.
- [ ] Resolve remaining feature and image gaps. Record repeatable performance comparisons and explain residual regressions.

## Comparison method

Use the secondary display for all graphical tests. Compare both renderers at meaningful milestones under equivalent geometry, camera, lighting, viewport and quality settings. Check images and behavior before interpreting speed differences. Keep renderer development first.

Measure idle, camera motion, player movement and busy scenes in DensePerf with matched populations, including a walk with four active point shadows. Report mean, p95 and p99 frame times, movement cost relative to idle, and measured CPU and GPU costs. Aim for lower frame times without losing quality or features. A faster preview alone cannot establish live parity.
