# Working on perf/alloy-renderer

This guidance applies only to the Alloy integration on this branch. The user wants the actual NWNCX:EE Alloy renderer, including its own passes and shaders. Read alloy-host/README.md for the build, source pin and measured results.

- When an input is missing, change its authoritative NWNAnalog producer to supply what Alloy consumes. Do not add a scene translator, convert Godot draw lists or reproduce Alloy features in a different renderer. Keep the original CX checkout unchanged and check that live calls reach the CX implementation.
- Select the renderer explicitly at startup. An Alloy error must be visible. Never switch automatically to Godot, draw the Godot world offscreen or substitute a replay for live DensePerf.
- Preserve networking, visibility, object lifetimes, input, picking, combat events and the normal UI. A successful draw alone does not establish parity. Identify exactly what still runs in Godot and which features were verified.
- Run every graphical test on a secondary monitor. Compare the separately selected Godot client at the same viewport and quality settings, with four active point-light shadows. Report frame times, sample coverage and remaining visual differences.
- Follow the active topic in alloy-host/HANDOFF.md. Use subagents for parallel work on that topic only. Finish and verify it before starting another topic. Record the native owner, the old methods disconnected in Alloy mode, observed tests and unresolved conditions. The separately selected Godot client must remain usable. Do not add or move semantic translation layers.
