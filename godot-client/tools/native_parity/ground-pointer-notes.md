# Ground and loot pointer investigation

Session `native-session-1797488157933` describes intermittent missed movement and small bone piles that are hard to select. The saved session does not include the mouse ray and all of the candidate surfaces for each click. The tests below isolate two omissions that can reproduce these symptoms.

## Stock path

Inspected the local NWN:EE `Z:\FullDecomp\NwnRootInstall\bin\win32\nwmain.exe`, SHA-256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. Used Ghidra via REA for the movement functions and checked the selector and mesh branch with disassembly of the same PE.

- `0x1406f02c0` runs the left button path. When its scene selection misses, `0x1406f0509–0x1406f058f` projects onto the current actor's native Z plane and clears R15D. The group and single-waypoint paths pass the marker flag at `0x1406f0ccd` and `0x1406f0cee`. The rewrite previously discarded every empty pick.
- `0x1406f3650` calls `0x1406f1c20` first. That function returns when the marker flag is off. Otherwise it starts `gui_walkto` before the duplicate and movement gates. A marker alone therefore does not prove that a command was sent. `0x1407e6f80` handles the same-tile shortcut, tile budget and cached failures. The new local fallback goes through the existing waypoint dispatcher.
- Selection at `0x1406eb4cc` and `0x1406ec18e` sets `CHitInfo+0x20` to one. Mesh hit testing checks this at `0x140090604`, reads the local authored min and max at offsets `+0xc0` through `+0xd4`, and calls box intersection at `0x140090764`. It exits at `0x1400907d6`, skipping the triangle path. `0x1406eb54c–0x1406eb67e` classifies world entities, including items and placeables. `0x1406eb990` chooses a priority slot. This evidence supports testing each Part's authored box and provides no basis for adding a screen-space halo.

## Live scope and limits

The projection runs for unclaimed left clicks while the camera is in scene, the world is controllable, and the walkmesh is registered. It rejects invalid or upward rays and off-map coordinates. It does not synthesize hover, right-click, or spell targets. Direct WOK hits preserve their actual elevation. The normal client still makes the clearance and reachability decision before sending any approved movement command. The local tests intercept the final send.

Only already eligible ground items and appearance rows marked `BodyBag` receive the supplemental Part pick. A closer hit, the walkable floor, and current transforms limit each ray. The box fallback leaves ordinary scenery and explicit nearest-geometry queries alone. This is a narrow correction to the loot path. It does not implement the full stock priority loop, camera-inside-box path or non-WOK scenery occlusion. There is no enlargement in pixels or change to interaction authority.

The installed base game maps `bodybag.2da` row 5 to `placeables.2da` row 199 (`BB_Bones`). Its `gi_bones.mdl` SHA-256 is `3af9e3b9e0e12fbb9233728f24f16a9b8515c727e0ae211afae5643923027673`. The ten displayed parts have no dedicated invisible hit mesh. A vertical ray through the model origin misses the triangles, passing through the authored local boxes for parts 10 and 9. A separate offline source audit on a 0.005-unit grid across the posed model found 5,623 of 29,750 rays intersected triangles above floor level, compared with 10,725 for the authored boxes. This measures geometric coverage. The user's actual click locations, camera angles, and server-specific model overrides remain unknown.

## Repeating the checks

Run these scripts from the Godot project directory with the default native-core executable, `--headless --audio-driver Dummy --script res://tools/native_parity/<script>`. Supply the installed base game path after `--` for the last check. No renderer or server connection is needed.

- `drawer_lifetime_check.gd` opens real drawer controls with local inventory data. It checks nested menus across refreshes, safe request handling, replacement and removal, action policy changes, outside clicks, Escape and creature scope stability. An unrelated inventory repaint previously changed all view IDs and could invalidate a still-valid drawer. The menu now renews just its own view ID when the captured subject and action inputs still agree. The general stale-action gate stays strict.
- `ground_pointer_check.gd` exercises input dispatch with a real camera, synthetic area and intercepted command sink. The final cases use the live world type and stock region solver with synthetic A and H tile layouts. Direct physical clearance is stubbed to exercise denial, cached rejection, area replacement, detour and clear dispatch.
- `loot_pointer_check.gd -- "--install=<NWN:EE install directory>"` exercises the live selection registry and local physics. The optional install path enables actual decoded `gi_bones` geometry and provenance. Other fixtures cover sparse geometry, exclusion, movement, lifetime, actors, door, ramp, floor and origin transitions. The stock model in isolation does not reproduce a specific live area.

## Additional offline coverage

`world_drawer_check.gd` runs the live Desktop and ServerRadial drawer stack with an intercepted command sink. It sends replacement snapshots and delayed cancellations while a submenu is open. The creature fixture projects a fixed action menu to isolate lifetime behavior. The separate stock self/ground/object routing test uses desktop policy and GUI panel access. The saved game lacks request IDs and dismissal reasons, so these reproductions cannot identify every closure the player saw.

The legacy ground and object menu branches did not capture the source context used by creature menus. A late cancellation also cleared the active stack without matching its request. Desktop now scopes those branches to the controlled actor, area, generation, target, available lifetime tokens, and the target’s relevant action state. The disclosure run token comes from `src/network_entity_lifetimes.js`. It survives a repeated add of the same object and changes after accepted removal. Replacement without a token and with identical input fields cannot be distinguished.

`loot_pointer_check.gd` found that a direct triangle hit could select a hidden owner even though the supplemental bounds rejected it. Selection now retries behind the hidden owner while retaining existing exclusions. A hidden hit Part belonging to a visible owner is still allowed. Transition targets retain their existing policy. Elevated walkable WOK surfaces also bound direct creature, door, item and placeable hits, following the terrain-first ordering documented in `systems/native_render/stock_dm_scene_pick.gd`. This does not establish parity with all native BSP geometry.

`installed_area_pointer_check.gd -- "--install=<NWN:EE install directory>"` uses the installed original ramp, door and table data. It stacks two placements of the same slope four units apart, tests a creature collider on either side of the upper floor and routes a right click through live input into the door target. The door uses original Part boxes in its base pose. The completely separate collision query uses the indexed clearance owner and toggles the DWK state through closed, open, closed and removal. The actor position, map layout and snapshots are fixtures. No live server or rendered client is involved.

| Installed asset | SHA-256 from nwn_base.key resource |
| --- | --- |
| ttr01_o20_01.wok | `517e19c3508a6de48b6edfc25bcdc078b7c8c26c5a2711225c8532af991bec61` |
| t_door01.mdl | `161e6431ae683675d1479fdefb775e8403f45cd254361ac8672eaa5e10195a2f` |
| t_door01.dwk | `a3e529a9a735ddb1f3a5a02c0439033aa7be5a0258a863eff08d2ef6598743c7` |
