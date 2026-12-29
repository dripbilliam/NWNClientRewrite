extends SceneTree

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Definition := preload("res://systems/native_data/area_definition.gd")
const AreaStream := preload("res://systems/native_render/area_stream.gd")
const EXTENSION := "res://tools/alloy/alloy.gdextension"
const BACKEND := &"NwnAlloy"
const TextInputs = preload("res://tools/alloy/cx_note_input.gd")
const GENERATION := 41
const PartyLayout := preload("res://systems/native_data/party_bar_layout.gd")
const PartyHealth := preload("res://systems/native_data/party_health.gd")
const Portraits := preload("res://systems/native_data/portrait_resources.gd")
const TILESET := "[GENERAL]\nTransition=1\n[TILES]\nCount=1\n[TILE0]\nModel=auditquad\n"
# Deliberately reverse the labels. The wire byte selects a physical row.
const TABLE := "2DA V2.0\r\n\r\n  TextureName\r\n1 AuditRed\r\n0 AuditGreen\r\n"
const MODEL := """newmodel auditquad
setsupermodel auditquad null
classification tile
beginmodelgeom auditquad
  node dummy auditquad
    parent NULL
  endnode
  node trimesh floor
    parent auditquad
    render 1
    diffuse 1 1 1
    ambient 1 1 1
    texture0 replace_tex
    verts 4
      -{size} -{size} 0
       {size} -{size} 0
       {size}  {size} 0
      -{size}  {size} 0
    tverts 4
      0 0 0
      1 0 0
      1 1 0
      0 1 0
    faces 2
      0 1 2 1 0 1 2 1
      0 2 3 1 0 2 3 1
  endnode
endmodelgeom auditquad
donemodel auditquad
"""

# A separate object references a moving panel. Its own reference names
# the installed game light, so the second link must follow the animation.
const OBJECT_ROOT := """newmodel auditstand
setsupermodel auditstand null
classification character
beginmodelgeom auditstand
  node dummy auditstand
    parent NULL
  endnode
  node reference panel
    parent auditstand
    refModel auditpanel
    reattachable 0
  endnode
endmodelgeom auditstand
donemodel auditstand
"""
const PANEL_ANIMATION := """newanim default auditpanel
  length 1
  transtime 0
  animroot auditpanel
  node trimesh floor
    parent auditpanel
    positionkey 2
      0 -2 0 0
      1  2 0 0
  endnode
doneanim default auditpanel
donemodel auditpanel
"""

var _failed := false
var _pixels_verified := false
var _finished := false
var _files: Array[String] = []
var _inventory_words: Array[String] = []

func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failed = true
		push_error("Alloy tile pixels — " + label)
	return ok

func _tga(r: int, g: int, b: int) -> PackedByteArray:
	var bytes := PackedByteArray([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4, 0, 4, 0, 24, 0])
	for i in 16:
		bytes.append_array(PackedByteArray([b, g, r]))
	return bytes

# Two colored child meshes above the replaceable surface, each reached
# through a real MDL reference. The leaf's offset is relative to the child.
func _referencing(model: String, target: String, position: String) -> String:
	var reference := """  node reference marker
    parent auditquad
    position %s
    refModel %s
    reattachable 0
  endnode
""" % [position, target]
	return model.replace("endmodelgeom", reference + "endmodelgeom")

func _level(name: String, texture: String, width: float, height: float, animated := false) -> PackedByteArray:
	var model := MODEL.replace("classification tile", "classification character").replace("auditquad", name)
	model = model.replace("{size} -{size}", "{x} -{y}").replace("{size}  {size}", "{x}  {y}")
	model = model.format({"x":width, "y":height}).replace("replace_tex", texture)
	model = model.replace("render 1", "render 1\n    shadow 1")
	if animated:
		var clip := PANEL_ANIMATION.replace("auditpanel", name).replace("-2 0 0", "-0.25 0 0").replace(" 2 0 0", " 0.25 0 0")
		model = model.replace("donemodel " + name, clip)
	return model.to_ascii_buffer()

func _write_inputs(folder: String) -> bool:
	var marker := MODEL.format({"size":1.25})
	var mid := _referencing(marker, "auditleaf", "5 0 .125").replace("auditquad", "auditmid")
	var leaf := marker.replace("auditquad", "auditleaf").replace("replace_tex", "auditred")
	var panel := _referencing(MODEL.format({"size":0.65}), "fx_placeable01", "0 0 1")
	panel = panel.replace("classification tile", "classification character").replace("auditquad", "auditpanel")
	panel = panel.replace("parent auditpanel\n    position", "parent floor\n    position")
	panel = panel.replace("replace_tex", "auditblue").replace("donemodel auditpanel", PANEL_ANIMATION)
	var inputs := {
		"placeables.2da": "2DA V2.0\n\n ModelName VisibleModel\n0 auditfar 1\n".to_ascii_buffer(),
		"auditrepeat.lod": "auditnear\n8 auditnear\n14 auditnear\n".to_ascii_buffer(),
		"auditactor.lod": "auditnear\n8 auditmedium\n14 auditfar\n".to_ascii_buffer(),
		"auditnear.mdl": _level("auditnear", "auditred", 1.75, 0.8, true),
		"auditmedium.mdl": _level("auditmedium", "auditgreen", 1.25, 1.25),
		"auditfar.mdl": _level("auditfar", "auditblue", 0.8, 1.75),
		"auditstand.mdl": OBJECT_ROOT.to_ascii_buffer(),
		"auditpanel.mdl": panel.to_ascii_buffer(),
		"audittiles.set": TILESET.to_ascii_buffer(),
		"auditquad.mdl": _referencing(MODEL.format({"size":4}), "auditmid", "-2.5 2 .125").to_ascii_buffer(),
		"auditmid.mdl": mid.replace("replace_tex", "auditblue").to_ascii_buffer(),
		"auditleaf.mdl": leaf.to_ascii_buffer(),
		"auditblue.tga": _tga(0, 0, 255),
		"replacetexture.2da": TABLE.to_ascii_buffer(),
		"replace_tex.tga": _tga(0, 0, 255),
		"auditred.tga": _tga(255, 0, 0),
		"auditgreen.tga": _tga(0, 255, 0),
	}
	for name: String in inputs:
		var path := folder.path_join(name)
		var file := FileAccess.open(path, FileAccess.WRITE)
		if not _check(file != null, "open " + name): return false
		_files.append(path)
		var written := file.store_buffer(inputs[name])
		file.close()
		if not _check(written, "write " + name): return false
	return true

func _start_offscreen(shadow_lights: int) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND, &"start_offscreen_check", shadow_lights)
	if not _check(error.is_empty(), "start_offscreen_check " + error): return false
	var table := preload("res://systems/native_data/native_text_encoding.gd").codepage_table(1252)
	var points := PackedInt32Array(table.single)
	var keys := PackedInt32Array(TextInputs.KEYS)
	var window_keys := preload("res://tools/alloy/pre_main_keys.gd").WindowSource.new()
	error = ClassDB.class_call_static(BACKEND, &"hud_text_inputs", points, PackedInt32Array(), KEY_MASK_CTRL, KEY_MASK_SHIFT, window_keys)
	if not _check(error.contains("Missing window editor keys"), "accepted missing editor keys"): return false
	error = ClassDB.class_call_static(BACKEND, &"hud_text_inputs", points, keys, KEY_MASK_CTRL, KEY_MASK_CTRL, window_keys)
	if not _check(error.contains("Invalid window modifier masks"), "accepted overlapping editor masks"): return false
	error = ClassDB.class_call_static(BACKEND, &"hud_text_inputs", points, keys, KEY_MASK_CTRL, KEY_MASK_SHIFT, window_keys)
	if not _check(error.is_empty(), "hud_text_inputs " + error): return false
	error = ClassDB.class_call_static(BACKEND, &"hud_text_inputs", points, keys, KEY_MASK_CTRL, KEY_MASK_SHIFT,
			preload("res://tools/alloy/pre_main_keys.gd").WindowSource.new())
	if not _check(error.contains("HUD key owner changed"), "accepted a foreign HUD keyboard"): return false
	# Reject a replacement within this window. The next real map note uses
	# the original Ctrl+Shift+Left binding, including after a refused update.
	var replaced := keys.duplicate()
	replaced[replaced.find(KEY_LEFT)] = KEY_F7
	error = ClassDB.class_call_static(BACKEND, &"hud_text_inputs", points, replaced, KEY_MASK_CTRL, KEY_MASK_SHIFT, window_keys)
	return _check(error.contains("Editor key set changed"), "accepted a changed window key set")

func _call(method: StringName) -> bool:
	var result: Variant = ClassDB.class_call_static(BACKEND, method)
	return _check(result is String and result.is_empty(), str(method) + " returned " + str(result))

# Use the installed ClientArea packet and the normal area clock for lighting.
func _sample_area_light(room: Node, clock: Node, area: Dictionary) -> bool:
	var error := sample_area_light(room, clock, area)
	return _check(error.is_empty(), "CX area clock " + error)

static func sample_area_light(room: Node, clock: Node, area: Dictionary) -> String:
	if area.fields["8"] != room.terrain.definition.area.Flags or area.fields.e0 != clock.source.fields.e0:
		return "area header does not match the installed scene"
	return sample_network_light(room, clock, area)

# A raw tile packet has no ARE root. Its lighting comes from ClientArea.
static func sample_network_light(room: Node, clock: Node, area: Dictionary) -> String:
	if room.is_inside_tree():
		# LiveWorld acquired its light owner on entry and already bound the area.
		if room.area_id != area.id or not is_instance_valid(room.focus_lighting):
			return "missing live area lighting owner"
	else:
		room.area_id = int(area.id)
		room.focus_lighting = preload("res://systems/native_render/focus_lighting.gd").new()
		room.add_child(room.focus_lighting)
		room.focus_lighting.configure(room)
	clock.camera = Camera3D.new()
	room.add_child(clock.camera)
	if not clock.receive({"revision":1, "state":{"fields":area.fields,
			"time":{"timeOfDay":1, "transition":0}, "minutesPerHour":1, "elapsed":0}}):
		return "CX area header rejected"
	return clock.sample_cx_lighting(room, room.generation, 0.05)

func _check_scene_retirement(retired: Dictionary) -> void:
	var scene: Dictionary = retired.get("modelRetirement", {}).get("scene", {})
	if not _check(scene.get("sourcesBound") == true and scene.get("objectsBefore", 0) > 0
			and scene.get("meshOwnersBefore", 0) > 0 and scene.get("textureReferencesBefore", 0) > 0
			and scene.get("observedTextures", 0) > 0, "missing scene observations " + str(scene)): return
	for key: String in ["scenes", "cameras", "lights", "objects", "parts", "slots", "tiles", "recipes",
			"meshOwners", "chartOffers", "chartJobs", "validTextures", "textureBytes", "overReleases", "retiredInUse", "doubleRetires"]:
		if not _check(scene.get(key) == 0, "before detaching catalog, " + key + " " + str(scene)): return
	_check(retired.streaming.inFlight == 0 and retired.streaming.receipts == 0, "texture jobs survived retirement")

func _stats() -> Dictionary:
	var raw: Variant = ClassDB.class_call_static(BACKEND, &"stats")
	var value: Variant = JSON.parse_string(raw) if raw is String else null
	if not _check(value is Dictionary, "missing native stats"): return {}
	return value

# Exercise the actual disclosure and lifetime path against the native host
# before rendering the same ID again. No child receives a gameplay ID.
func _disclosure() -> bool:
	var world := preload("res://systems/native_render/live_world.gd").new()
	world.set_meta(&"alloy_world_output", true)
	world.area_id = 2
	world.generation = GENERATION
	root.add_child(world)
	var lamps := preload("res://systems/native_render/placeable_lights.gd").new()
	lamps.world = world
	world.add_child(lamps)
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	presenter._generation = GENERATION
	presenter._placeable_lights = lamps
	_check(lamps.bind_alloy(GENERATION).is_empty(), "bind placement lights")
	var instance := preload("res://systems/native_render/model_instance.gd").new()
	instance.set_meta(presenter.Objects.MODEL_RESREF_META, "auditstand")
	instance.set_meta(&"world_object_id", 84)
	world.add_child(instance)
	var source := {"id":84, "areaId":world.area_id, "objectType":9}
	world.instances[84] = instance
	world.installed[84] = "auditstand"
	world.desired[84] = {"key":"auditstand", "object":source, "model_pose":{
		"point":Vector3(5, 3, 2), "turn":Quaternion.IDENTITY, "scale":1.0}}
	presenter._object_changed(84, source, instance)
	for disclosed in [false, true, false, true]:
		if disclosed: world.hidden.erase(84)
		else: world.hidden[84] = true
		presenter._object_changed(84, source)
		_check(presenter._sync_props(world) and presenter.owns_prop(84, instance) == disclosed
			and _stats().get("props") == int(disclosed), "prop disclosure " + presenter._fault)
	presenter._object_removed(84)
	_check(_stats().get("props") == 0 and presenter.prop_count() == 0, "object removal " + presenter._fault)
	lamps.unbind_alloy(GENERATION)
	presenter.free()
	world.free()
	return not _failed

# Commit a gameplay placement through its real resource stream and measure
# the resulting CX object in place. No test code supplies its model pose.
func _admission(catalog: Catalog) -> bool:
	var world := preload("res://systems/native_render/live_world_pending_appearances.gd").new()
	world.set_meta(&"alloy_world_output", true)
	world.area_id = 2
	world.generation = GENERATION
	root.add_child(world)
	world.set_process(false)
	var lamps := preload("res://systems/native_render/placeable_lights.gd").new()
	lamps.world = world
	world.add_child(lamps)
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	presenter._generation = GENERATION
	presenter._owner_id = world.get_instance_id()
	presenter._placeable_lights = lamps
	_check(lamps.bind_alloy(GENERATION).is_empty(), "bind admission lights")
	world.instance_ready.connect(presenter._object_changed)
	world.instance_state_changed.connect(presenter._object_changed)
	world.instance_removed.connect(presenter._object_removed)
	var source := {"id":83, "areaId":2, "objectType":9, "nativeLifetime":1, "clientKnownLifetime":9,
		"replicated":{"appearance":0,"position":[5,3,2],"orientation":[0,1,0]}}
	world.receive_delta([source], [], -1)
	var stream := preload("res://systems/native_render/object_stream.gd").new()
	var keys := {83:world.desired[83].key}
	stream.publication_keys = keys
	stream.admission_parent = world
	stream.entry_publication_allowed = world.can_publish_entry_object.bind(-1)
	world.add_child(stream)
	stream.configure(catalog.fork(), world.pool, [source], 2, "")
	world.batches.append({"owner":stream,"actors":false,"keys":keys})
	var deadline := Time.get_ticks_msec() + 15000
	while not stream.done and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(stream.done and stream.stats.errors.is_empty(), "admission stream " + str(stream.stats.errors))
	_check(presenter._sync_props(world) and _stats().props == 0, "uncommitted prop was rendered")
	for frame in 20:
		world._profile_process(0.0)
		if world.batches.is_empty(): break
		await process_frame
	var proxy: Node3D = world.instances.get(83)
	if _check(is_instance_valid(proxy) and world.stats.errors.is_empty(), "admission failed " + str(world.stats.errors)):
		proxy.hide()
		for step in 4:
			if step == 1:
				_check(presenter._prop_dirty.is_empty() and presenter._sync_props(world), "idle scan")
				world.receive_delta([source.duplicate(true)], [], -1)
			if step == 2:
				var next := source.duplicate(true)
				next.replicated.position = [15,3,2]
				world.receive_delta([next], [], -1)
			if step == 3:
				_check(proxy.set_renderer_visibility_fade_word(0) and presenter._sync_props(world)
					and _stats().props == 0, "fade did not retire the native placement")
				_check(proxy.set_renderer_visibility_fade_word(0x3f800000) and presenter._sync_props(world)
					and _stats().props == 1, "restoring the fade did not re-admit the placement")
				_check(proxy.set_presentation_draw_enabled(false) and presenter._sync_props(world)
					and _stats().props == 0, "explicit draw gate did not retire the native placement")
				_check(proxy.set_presentation_draw_enabled(true) and presenter._sync_props(world)
					and _stats().props == 1, "explicit draw gate did not restore the native placement")
				world.receive_delta([], [83], -1)
			if not _check(presenter._sync_props(world), "presenter " + presenter._fault): break
			if not _check(presenter.prop_count() == int(step < 3) and (step == 3 or
					(presenter.owns_prop(83, proxy) and not proxy.is_visible_in_tree())), "unexpected owner at step %d" % step): break
			var error: String = ClassDB.class_call_static(BACKEND, &"check_admission", 83, step)
			if not _check(error.is_empty(), "admission pixels " + error): break
	lamps.unbind_alloy(GENERATION)
	world.close()
	world.free()
	presenter.free()
	return not _failed

func _publish(stream: AreaStream) -> void:
	# Publication is time-sliced. Each successful call places at least one tile
	# unless both are already placed and only the completion flag remains.
	for i in 3:
		var error := stream.publish_alloy_tiles(GENERATION)
		if not _check(error.is_empty(), "publish_alloy_tiles " + error): return
		if stream.alloy_tiles_ready: break
	if not _check(stream.alloy_tiles_ready, "both placements published"): return
	if not _check(stream.instances.is_empty() and stream.requests.is_empty() and stream.assets.serial == 0,
			"unexpected Godot terrain work"): return
	var live := _stats()
	if not _check(live.get("generation") == GENERATION and live.get("tiles") == 2,
			"native area did not receive both placements"): return
	if not await _admission(stream.assets.catalog): return
	# The final tile check removes a tile, leaving the scene unready for new panels.
	_pixels_verified = _disclosure() and _party_inputs(stream.assets.catalog) and _action_markers() and _call(&"check_tile_pixels")

# Exercise the live queue, pause and ground walk inputs. The managed check
# that follows reads the resulting CX object and its rendered pixels.
func _action_markers() -> bool:
	var world := preload("res://systems/native_render/live_world.gd").new()
	world.set_meta(&"alloy_world_output", true)
	world.area_id = 2
	world.generation = GENERATION
	world.controlled_id = 81
	var player := {"id":81, "areaId":2, "objectType":5, "nativeLifetime":1, "clientKnownLifetime":1,
			"playerState":{"actionQueue":[]}}
	world.desired[81] = {"object":player}
	root.add_child(world)
	world.set_process(false)
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	presenter._generation = GENERATION
	presenter._owner_id = world.get_instance_id()
	var feedback := preload("res://systems/native_render/targeting_feedback.gd").new()
	world.targeting_feedback = feedback
	world.add_child(feedback)
	feedback.configure(world, feedback.ONLY_WHEN_PAUSED, 0)
	var destination := [7.0, 5.0, 1.0]
	feedback.begin_walk(destination)
	_check(feedback.walk_marker.is_empty(), "unpaused walk with paused-only policy")
	feedback.set_pause_flags(2)
	feedback.begin_walk(destination)
	var issue: String = feedback.publish(GENERATION, presenter)
	_check(issue.is_empty() and not feedback.walk_marker.dirty, "walk publication " + issue)
	feedback.begin_walk(destination)
	_check(feedback.walk_marker.dirty, "same-point walk was ignored")
	player.playerState.actionQueue = [{"type":0,"widgetSerial":0},
			{"type":4,"widgetSerial":1,"position":[5.0, 5.0, 1.0]}]
	feedback.observe()
	issue = feedback.publish(GENERATION, presenter)
	_check(issue.is_empty() and feedback.markers.size() == 1 and feedback.get_child_count() == 0,
			"walk and action feedback " + issue)
	player.playerState.actionQueue = []
	feedback.observe()
	issue = feedback.publish(GENERATION, presenter)
	_check(issue.is_empty() and feedback.markers.is_empty() and not feedback.walk_marker.visible,
			"cancelled action marker " + issue)
	# The same numeric object ID must not take over an old widget.
	var target := {"id":82, "objectType":9, "areaId":2, "nativeLifetime":1, "clientKnownLifetime":1}
	world.desired[82] = {"object":target}
	player.playerState.actionQueue = [{"type":4,"widgetSerial":0,"target":82,"position":[2.0, 3.0, 1.0]}]
	feedback.observe()
	issue = feedback.publish(GENERATION, presenter)
	_check(issue.is_empty() and feedback.markers.has(0), "first serial " + issue)
	target.nativeLifetime = 2
	world.instance_state_changed.emit(82, target)
	issue = feedback.publish(GENERATION, presenter)
	_check(issue.is_empty() and feedback.markers.is_empty(), "reused marker target " + issue)
	player.playerState.actionQueue = []
	feedback.observe()
	feedback.begin_walk(destination)
	_check(not feedback.publish(GENERATION + 1, presenter).is_empty() and feedback.walk_marker.dirty,
			"stale generation consumed walk")
	issue = feedback.publish(GENERATION, presenter)
	_check(issue.is_empty(), "final walk " + issue)
	presenter.free()
	world.free()
	return not _failed

# Use the desktop's own layout before any Godot Control or art is built.
# Require CX capture, Vulkan submission and retirement for each panel lifetime.
func _party_inputs(catalog: Catalog) -> bool:
	var inventory_keys := PackedInt32Array(preload("res://tools/alloy/cx_inventory.gd").KEYS)
	var portraits: Array[String] = []
	for name in catalog.resource_names(3):
		var key := str(name).to_lower()
		if not key.begins_with("po_") or not key.ends_with("s"): continue
		var resource := Portraits.sized(key.left(-1), 3, catalog.has_resource)
		if resource not in portraits and not catalog.raster_location(resource).is_empty(): portraits.append(resource)
		if portraits.size() == 2: break
	if not _check(portraits.size() == 2, "missing installed player portraits"): return false
	# Portraits.sized returns the requested name even when no size exists.
	# A PLT with a matching name must never count as a portrait raster.
	var missing := Portraits.sized("po_nohud_", 3, catalog.has_resource)
	if not _check(not Portraits.exists(missing, catalog.has_resource) and not catalog.has_resource(missing, 6),
			"missing portrait unexpectedly installed"): return false
	var palette_only := ""
	for name in catalog.resource_names(6):
		var key := str(name).to_lower()
		if not Portraits.exists(key, catalog.has_resource) and not catalog.has_resource(key, 2072):
			palette_only = key
			break
	if not _check(not palette_only.is_empty(), "missing PLT-only resource"): return false
	var modes := [[{}, {}, {20:true}], [{21:true}, {20:true, 21:true}, {}]]
	var levels := [[75.0, 25.0, 50.0], [0.0, 40.0, 100.0]]
	var sizes := [Vector2i(640,360), Vector2i(1280,800), Vector2i(640,360)]
	for cycle in 2:
		for index in sizes.size():
			# Hold the first portrait through a same-clip health update.
			var portrait := portraits[0 if cycle == 0 and index < 2 else (index + 1) % 2]
			var pose := PartyHealth.sample(levels[cycle][index], PartyHealth.from_player_icons(modes[cycle][index]))
			if not _check(pose.error.is_empty(), pose.error): return false
			var size: Vector2i = sizes[index]
			var rect := Rect2i(PartyLayout.panel_rect(Rect2(Vector2.ZERO, Vector2(size))))
			if not _check(rect == Rect2i(size.x - 80, 0, 80, size.y), "incorrect party layout"): return false
			if index == 0:
				var invalid_portrait: String = [palette_only, missing][cycle]
				var rejected: String = ClassDB.class_call_static(BACKEND, &"check_party_panel", GENERATION,
						size.x, size.y, rect.position.x, rect.position.y, rect.size.x, rect.size.y, 0, invalid_portrait, pose.clip, pose.time, inventory_keys, _inventory_words)
				if not _check(rejected.contains("Missing CX portrait raster " + invalid_portrait + "."),
						"expected CX to reject portrait " + invalid_portrait + ", got " + rejected): return false
				# Fail after admission and a real texture binding, then use the same area again.
				var refused: String = ClassDB.class_call_static(BACKEND, &"check_party_panel", GENERATION,
						size.x, size.y, rect.position.x, rect.position.y, rect.size.x, rect.size.y, 0, portrait, "absent_hp", 0.0, inventory_keys, _inventory_words)
				if not _check(refused.contains("refused the party health clip"), "bad health clip " + refused): return false
			if index == 1:
				var stale: String = ClassDB.class_call_static(BACKEND, &"check_party_panel", GENERATION - 1,
						size.x, size.y, rect.position.x, rect.position.y, rect.size.x, rect.size.y, 2, portrait, pose.clip, pose.time, inventory_keys, _inventory_words)
				if not _check(stale.contains("stale party area"), "stale party resize " + stale): return false
				var invalid: String = ClassDB.class_call_static(BACKEND, &"check_party_panel", GENERATION,
						size.x, size.y, rect.position.x, rect.position.y, 0, rect.size.y, 0, portrait, pose.clip, pose.time, inventory_keys, _inventory_words)
				if not _check(invalid.contains("party viewport"), "invalid party viewport " + invalid): return false
			var issue: String = ClassDB.class_call_static(BACKEND, &"check_party_panel", GENERATION,
					size.x, size.y, rect.position.x, rect.position.y, rect.size.x, rect.size.y, index, portrait, pose.clip, pose.time, inventory_keys, _inventory_words)
			if not _check(issue.is_empty(), "party panel %d/%d " % [cycle,index] + issue): return false
	print("Alloy party panel inputs, native GUI draws and release verified.")
	return true

func _run(folder: String, install: String) -> void:
	if not _write_inputs(folder): return
	var talk := preload("res://systems/native_data/talk_text.gd").new()
	if not _check(talk.base.open_file(install.path_join("lang/en/data/dialog.tlk")), "inventory TLK"): return
	for ref in preload("res://tools/alloy/cx_inventory.gd").WORDS:
		var word: Dictionary = talk.fetch_reference(ref)
		if not _check(word.get("found", false), "inventory word %d" % ref): return
		_inventory_words.append(str(word.text))
	var catalog := Catalog.new()
	if not _check(catalog.mount_key(install.path_join("data/nwn_base.key"), install, 1),
			"installed archive " + catalog.failure): return
	if not _check(catalog.mount_directory(folder, 200), "fixture catalog " + catalog.failure): return
	catalog.build_resource_index()
	var state := {"resRef":"auditarea", "tileset":"audittiles", "width":2, "height":1, "tiles":[
		{"fields":{"14":0, "18":0, "24":0}},
		{"fields":{"14":0, "18":0, "24":0, "2c":1}},
	]}
	var parser := Definition.new()
	var definition := parser.load_network(catalog.fork(), state, true)
	if not _check(not definition.is_empty(), "load_network " + parser.failure): return
	if not _check(definition.tiles[0].get("replacement_texture") == "auditred" and
			definition.tiles[1].get("replacement_texture") == "auditgreen", "physical texture rows"): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"hud_text_inputs", &"begin_area", &"grass_options", &"place_tile", &"check_admission", &"action_marker", &"check_tile_pixels", &"check_party_panel", &"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _start_offscreen(0): return

	# Keep the stream outside the scene tree. Only the production catalog and
	# placement calls are needed, so no terrain preparation is started.
	var stream := AreaStream.new()
	stream.assets = AreaStream.Assets.new()
	stream.add_child(stream.assets)
	stream.assets.catalog = catalog
	stream.definition = definition
	stream.light_table = {"columns":["RED", "GREEN", "BLUE"], "orderedRows":[{"RED":"1", "GREEN":"1", "BLUE":"1"}]}
	var error := stream.begin_alloy_area(GENERATION, false)
	if _check(error.is_empty(), "begin_area " + error):
		var options: String = ClassDB.class_call_static(BACKEND, &"grass_options", GENERATION, 0, 900.0, 225.0, 0.0, 0.0, 0)
		if _check(options.is_empty(), "grass_options " + options): await _publish(stream)
		if _call(&"retire"):
			var retired := _stats()
			_check_scene_retirement(retired)
			_check(retired.get("generation") == -1 and retired.get("tiles") == 0
					and retired.get("textureReferences") == 0, "area or texture references survived retirement")
			var models: Dictionary = retired.get("modelRetirement", {})
			# The inventory overlap check opens both merchant panels. They add
			# 13 distinct panel and control models plus the stock item icon.
			const EXPECTED_MODELS := 46 + 9 + 1 + 14 # World and HUD, action markers, sun, merchant.
			_check(models.get("before") == EXPECTED_MODELS and models.observed == models.before
					and models.referenced == [] and models.evicted == models.before and models.remaining == 0
					and models.indexed == 0 and models.held == [], "world or panel models survived " + str(models))
	var closed := _call(&"shutdown")
	stream.free()
	_finished = closed and _pixels_verified and not _failed

func _initialize() -> void:
	call_deferred("_check_area")

func _check_area() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var folder := ProjectSettings.globalize_path("res://.cache/alloy").path_join(
			"tile-pixels-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if _check(not install.is_empty(), "NWNANALOG_CATALOG_TEST_INSTALL is required") and \
			_check(not DirAccess.dir_exists_absolute(folder) and DirAccess.make_dir_recursive_absolute(folder) == OK,
					"create isolated fixture"):
		await _run(folder, install)
		for path in _files:
			_check(DirAccess.remove_absolute(path) == OK, "remove " + path)
		_check(DirAccess.remove_absolute(folder) == OK, "remove fixture directory")
	if not _failed and _check(_finished, "test exited before pixel verification and cleanup"):
		print("Alloy tile pixels verified, walk playback and pixels, eight attached action markers, left red to green to blue, right green, nested blue and red markers, animated object, lamp, disclosure, three authored LODs, zero retained texture references")
	quit(1 if _failed else 0)
