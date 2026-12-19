extends SceneTree
const Actor := preload("res://systems/native_render/actor_instance.gd")

const Objects = preload("res://systems/native_render/object_stream.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const ModelRuns = preload("res://systems/model_runs.gd")
const Phases = preload("res://tools/alloy/live_phases.gd")

const AreaDefinition = preload("res://systems/native_data/area_definition.gd")

class TileCatalog extends RefCounted:
	var failure := ""
	var reads := 0
	var table := '2DA V2.0\nDEFAULT: Spare\nALT textureName TEXTURENAME\n8 any AuditPixel ignored\n0 any AuditGrid ignored\n1 any **** ignored\n2 any "" ignored\n5 any\n'
	func get_resource(resref: String, kind: int) -> PackedByteArray:
		if resref == "testset" and kind == 2013:
			return "[TILES]\nCount=1\n[TILE0]\nModel=same\n".to_ascii_buffer()
		if resref == "replacetexture" and kind == 2017:
			reads += 1
			return table.to_ascii_buffer()
		failure = "Unexpected resource " + resref
		return PackedByteArray()

func _tile_packet() -> Dictionary:
	return {"width":2,"height":1,"tileset":"testset","tiles":[
		{"fields":{"14":0,"18":-1,"24":3,"28":0,"29":1}},
		{"fields":{"14":0,"18":2,"24":1,"28":1,"29":0,"2c":1}}]}

func _check_tile_rows() -> bool:
	var catalog := TileCatalog.new()
	var parser := AreaDefinition.new()
	var packet := _tile_packet()
	var ordinary := parser.load_network(catalog, packet)
	if ordinary.is_empty() or ordinary.tiles[0].has("replacement_texture") or catalog.reads != 0: return false
	var fields: Dictionary = packet.tiles[1].fields
	for key in ["28", "29", "2a", "2b", "2d", "2e", "2f"]:
		fields[key] = 255
		if parser.load_network(catalog, packet, true).is_empty(): return false
		for bad in [-1, 256, 1.5, "1", null]:
			fields[key] = bad
			if not parser.load_network(catalog, packet, true).is_empty() or parser.failure.is_empty(): return false
		fields.erase(key)
	var world := Node.new()
	var terrain := TerrainCheck.new()
	world.add_child(terrain)
	var options_ok := not terrain._tile_model_options().has(Assets.ALLOY_STATIC_GEOMETRY)
	world.set_meta("alloy_world_output", true)
	terrain.recover_invalid_visuals = true
	terrain.stock_shader_quality_pilot = true
	options_ok = options_ok and terrain._tile_model_options() == {Assets.ALLOY_STATIC_GEOMETRY:true}
	world.free()
	if not options_ok: return false
	for pair in [[0,"auditpixel"], [1,"auditgrid"], [2,""], [3,""], [4,"spare"], [255,"spare"]]:
		fields["2c"] = pair[0]
		var area := parser.load_network(catalog, packet, true)
		if area.is_empty() or area.tiles[1].replacement_texture != pair[1]: return false
	for bad in [-1, 256, 1.5, "1", null]:
		fields["2c"] = bad
		if not parser.load_network(catalog, packet, true).is_empty() or parser.failure.is_empty(): return false
	fields["2c"] = 1
	catalog.table = "2DA V2.0\n\nTEXTURENAME\n0 ****\n"
	if parser.load_network(catalog, packet, true).tiles[1].replacement_texture != "": return false
	catalog.table = "2DA V2.0\nDEFAULT: ****\nTEXTURENAME\n0 ****\n"
	var blanks := parser.load_network(catalog, packet, true)
	if blanks.tiles[0].replacement_texture != "" or blanks.tiles[1].replacement_texture != "****": return false
	catalog.table = "2DA V2.0\nDEFAULT: Extra\nUNRELATED\n0 ignore\n"
	if parser.load_network(catalog, packet, true).tiles[0].replacement_texture != "extra": return false
	catalog.table = "invalid"
	return parser.load_network(catalog, packet, true).is_empty() and not parser.failure.is_empty()

class TerrainCheck extends "res://systems/native_render/area_stream.gd":
	var refreshes := 0
	func refresh_server_texture(_source: String, _development: bool = false) -> void:
		refreshes += 1
	var calls := []
	var changes := []
	var flames := []
	var reject_color := false
	var reject_flames := false
	var reject_tile := -1
	func _place_alloy_tile(tile: Dictionary, colors: Array) -> String:
		if tile.index == reject_tile: return "placement rejected"
		calls.append([_alloy_generation, tile.index, tile.model, tile.height, tile.orientation, colors, tile.replacement_texture])
		return ""
	func _set_alloy_tile_lights(index: int, colors: Array) -> String:
		if reject_color: return "color rejected"
		changes.append([_alloy_generation, index, colors])
		return ""
	func _set_alloy_tile_flames(index: int, source1: int, source2: int) -> String:
		if index >= calls.size() or calls[index][1] != index: return "flames before tile"
		if reject_flames: return "flames rejected"
		flames.append([_alloy_generation, index, source1, source2])
		return ""

func _check_tile_changes(stream: TerrainCheck, a: Array, b: Array) -> bool:
	stream.calls.clear()
	stream.flames.clear()
	stream._alloy_generation = 52
	stream.reject_tile = 1
	for attempt in 3:
		if stream.publish_alloy_tiles(52) == "placement rejected": break
	if stream._alloy_cursor != 1 or stream.alloy_tiles_ready or stream.flames != [[52,0,0,0]]: return false
	var packet: Dictionary = stream.definition.network_area
	var before := stream.definition.duplicate(true)
	for bad in [null, {}, {"x":1,"y":0}, {"x":0,"y":1,"main2":1}, {"x":-1,"y":0,"main1":0},
			{"x":1,"y":0,"unknown":0}, {"x":0,"y":0,"source1":256}, {"x":1,"y":0,"source2":false},
			{"x":1,"y":0,"main1":0.5}, {"x":0,"y":0,"main2":"1"}]:
		if stream.apply_tile_light_changes([{"x":0,"y":0,"main1":1,"source2":2}, bad]).is_empty() \
				or stream.definition != before or not stream.changes.is_empty() or stream.flames.size() != 1: return false
	# One cell is already placed, the next has only a cached gameplay palette.
	var update := [{"x":0,"y":0,"main1":1,"source1":255}, {"x":1,"y":0,"main2":1,"source1":5,"source2":0},
		{"x":0,"y":0,"main2":0,"source2":23}]
	if not stream.apply_tile_light_changes(update).is_empty() or stream.changes != [[52,0,[b,a]]]: return false
	if not stream.apply_tile_light_changes(update).is_empty() or stream.changes.size() != 1: return false
	if stream.flames != [[52,0,0,0],[52,0,255,23]]: return false
	var fields: Dictionary = packet.tiles[0].fields
	if fields["28"] != 1 or fields["29"] != 0 or fields["2a"] != 255 or fields["2b"] != 23 \
			or stream.definition.area.Tile_List[0].Tile_MainLight2 != 0 \
			or stream.definition.tiles[0].source_lights != [255,23]: return false
	stream.reject_tile = -1
	for attempt in 2:
		if not stream.publish_alloy_tiles(52).is_empty(): return false
	if not stream.alloy_tiles_ready or stream.calls.size() != 2 or stream.calls[1][5] != [a,b]: return false
	if stream.flames.size() != 3 or stream.flames[2] != [52,1,5,0]: return false
	var palette := stream._tile_colors(1)
	var sources := [{"x":1,"y":0,"source2":3}, {"x":0,"y":0,"source1":0,"source2":0}]
	for attempt in 2:
		if not stream.apply_tile_light_changes(sources).is_empty(): return false
	if stream.changes.size() != 1 or stream.flames.slice(3) != [[52,1,5,3],[52,0,0,0]] \
			or not is_same(palette, stream._tile_colors(1)) or packet.tiles[1].fields["2b"] != 3: return false
	stream.reject_flames = true
	if stream.apply_tile_light_changes([{"x":1,"y":0,"source1":0}]) != "flames rejected" \
			or stream.definition.tiles[1].source_lights != [5,3] or packet.tiles[1].fields["2a"] != 5: return false
	stream.reject_color = true
	if stream.apply_tile_light_changes([{"x":1,"y":0,"main1":1}]) != "color rejected": return false
	return stream.definition.tiles[1].main_lights == [0,1] and stream._tile_colors(1) == [a,b]

func _check_tile_inputs() -> bool:
	var stream := TerrainCheck.new()
	stream.closed = false
	stream._alloy_generation = 51
	var catalog := TileCatalog.new()
	var packet := _tile_packet()
	packet.tiles[1].fields["2b"] = 255
	stream.definition = AreaDefinition.new().load_network(catalog, packet, true)
	if stream.definition.is_empty() or catalog.reads != 1:
		stream.free()
		return false
	stream.light_table_job = 1
	var ok := stream.publish_alloy_tiles(51).is_empty() and not stream.alloy_tiles_ready and stream.calls.is_empty()
	stream.light_table_job = -1
	ok = ok and not stream.publish_alloy_tiles(51).is_empty() and stream.calls.is_empty()
	stream.light_table = {"columns":["Red","GREEN","Blue"],"orderedRows":[
		{"Red":"1","GREEN":"0.25","Blue":"0.5"},{"Red":"0.5","GREEN":"1","Blue":"0"}]}
	var palette := stream._tile_colors(1)
	ok = ok and not stream.publish_alloy_tiles(52).is_empty() and stream.calls.is_empty()
	for attempt in 3:
		ok = ok and stream.publish_alloy_tiles(51).is_empty()
	var a := [1.0,0.25,0.5]
	var b := [0.5,1.0,0.0]
	ok = ok and stream.alloy_tiles_ready and stream.calls == [[51,0,"same",-1,3,[a,b],"auditpixel"],[51,1,"same",2,1,[b,a],"auditgrid"]] and stream.refreshes == 0
	ok = ok and stream.flames == [[51,0,0,0],[51,1,0,255]]
	ok = ok and is_same(palette, stream.calls[1][5]) and is_same(stream._tile_colors(0), stream.calls[0][5])
	var data := stream.detach_prepared_data()
	ok = ok and not stream.alloy_tiles_ready and not stream.publish_alloy_tiles(51).is_empty()
	stream.definition = data.definition
	stream.light_table = data.light_table
	ok = ok and stream.apply_tile_light_changes([{"x":1,"y":0,"main1":0}]).is_empty()
	ok = ok and stream._tile_colors(1) == [a,a] and _check_tile_changes(stream, a, b)
	stream.retire_scope()
	ok = ok and stream._tile_palettes.is_empty() and not stream.apply_tile_light_changes([{"x":0,"y":0,"main2":1}]).is_empty()
	stream.free()
	return ok

class LampCheck extends "res://systems/native_render/placeable_lights.gd":
	var calls := []
	func _publish_lamp(id: int, attached: bool, point: Vector3, color: Array) -> String:
		calls.append([id, attached, point, color])
		return ""
	func _unpublish_lamp(id: int) -> String:
		calls.append([id])
		return ""

func _check_lamps() -> bool:
	var lights := LampCheck.new()
	var world := preload("res://systems/native_render/live_world.gd").new()
	world.generation = 7
	world.set_meta(&"alloy_world_output", true)
	lights.world = world
	var color := [0.5, 0.25, 1.0]
	var plan := {"dynamic":false, "position":[11,20,3], "offset":[1,2,4], "color":color}
	lights.configurations[1] = plan
	lights.configurations[2] = plan.duplicate()
	lights.configurations[2].dynamic = true
	var ok := not lights.bind_alloy(6).is_empty() and lights.bind_alloy(7).is_empty()
	ok = ok and lights.publish_alloy(7, {}).is_empty() and lights.publish_alloy(7, {}).is_empty()
	ok = ok and lights.calls == [[1,false,Vector3(12,22,7),color]]
	ok = ok and lights.publish_alloy(7, {2:12}).is_empty() and lights.detach_alloy(7, 1).is_empty()
	ok = ok and lights.detach_alloy(7, 2).is_empty() and lights.publish_alloy(7, {}).is_empty()
	ok = ok and lights.calls.slice(1) == [[2,true,Vector3(1,2,4),color],[2]]
	ok = ok and lights.publish_alloy(7, {2:14}).is_empty()
	lights.erase(2)
	ok = ok and lights.publish_alloy(7, {}).is_empty() and lights.calls.size() == 5
	lights.unbind_alloy(7)
	ok = ok and not lights.publish_alloy(7, {}).is_empty() and lights._attached.is_empty()
	lights.free()
	world.free()
	return ok

func _check_camera() -> bool:
	const Live = preload("res://tools/alloy/live_check.gd")
	# A pure roll leaves the forward axis unchanged. A look-at reconstruction
	# would pass an eye-and-direction comparison but fail the side-axis check.
	var roll := Quaternion(Vector3.BACK, 0.36)
	var view := Transform3D(Basis(Quaternion(Vector3.RIGHT, -PI / 2) * roll), Vector3(1,3,-2))
	var frame := {"eyeX":1, "eyeY":2, "eyeZ":3, "rotX":roll.x, "rotY":roll.y,
		"rotZ":roll.z, "rotW":roll.w, "verticalFov":45}
	if not Live._camera_matches(frame, view, 45) or Live._camera_matches(frame, view, 55): return false
	frame.rotZ = 0
	frame.rotW = 1
	return not Live._camera_matches(frame, view, 45)

func _check_placement() -> bool:
	var channels := []
	for value in [1.5,0,0,30,40,50,1,2,4,0]: channels.append({"value":value})
	var source := {"objectType":9, "staticState":{"position":[10,20,3], "orientation":{"yaw":90}},
		"replicated":{"visualTransform":{"legacy":{"channels":channels}}}}
	var pose := Objects.pose(source, true)
	if not pose.model.point.is_equal_approx(Vector3(8,21,7)) or pose.model.scale != 1.5: return false
	var basis := Basis(Vector3.UP, deg_to_rad(30)) * Basis(Vector3.RIGHT, deg_to_rad(40)) * Basis(Vector3.FORWARD, deg_to_rad(50))
	var expected := Transform3D(basis.scaled(Vector3.ONE * 1.5), Vector3(1,4,-2))
	if not pose.visual.is_equal_approx(expected): return false
	var q: Quaternion = pose.model.turn
	if not Basis(Quaternion(q.x,q.z,-q.y,q.w)).is_equal_approx(Basis(Vector3.UP,PI/2) * basis): return false
	source.objectType = 10
	source.replicated.position = [9,12,3]
	var door := Objects.pose(source, true)
	return door.model.point == Vector3(9,12,3) and door.model.scale == 1.0 and door.visual == Transform3D.IDENTITY

class PlaybackCheck extends "res://systems/model_rigs.gd":
	var calls := []
	func _send_animation(clip: String, speed: float, flags: int, start: float, index: int, initial_run := false) -> String:
		if initial_run: return "A single player clip has no queue to seed"
		calls.append([_alloy_generation, _alloy_object, index, clip, speed, flags, start])
		return ""

func _check_item_slots() -> bool:
	var mesh := {"render":true, "uv":[[Vector2.ZERO]], "textures":[""]}
	var named := mesh.duplicate(true)
	named.material_name = "silver"
	var textured := mesh.duplicate(true)
	textured.textures[0] = "leather"
	var parts := [{"name":"blade","mesh":named}, {"name":"grip","mesh":textured}]
	var authored := {"nodes":parts}
	if not is_same(Assets.bind_item_palette(authored, "paint"), authored): return false
	parts.append({"name":"guard","mesh":mesh})
	var prepared := Assets.bind_item_palette(authored, "paint")
	return prepared.nodes[2].mesh.textures == ["paint"] \
		and mesh.textures == [""] and is_same(prepared.nodes[0], parts[0]) and is_same(prepared.nodes[1], parts[1])

func _check_runs() -> bool:
	var rigs := PlaybackCheck.new()
	root.add_child(rigs)
	var player := AnimationPlayer.new()
	rigs.add_child(player)
	var library := AnimationLibrary.new()
	library.add_animation("cast", Animation.new())
	player.add_animation_library("", library)
	var body := {"names":{"cast":"cast"}, "player":player, "loop":false, "clip":"", "speed":1.0}
	var item := {"clip":""}
	var models := [body, {}, item]
	rigs._play(body, "cast", false, 1.0, 0.25, false, false, true)
	rigs.entities[42] = {"models":models}
	var ok := not rigs.bind_alloy_models(7, 42, 2).is_empty()
	ok = ok and rigs.bind_alloy_models(7, 42, 3, Callable(), true).is_empty()
	ok = ok and rigs.calls == [[7,42,0,"cast",1.0,3,0.25]]
	rigs.calls.clear()
	rigs._play(body, "cast", false, -1.0)
	rigs._play(body, "cast", false, -1.0, 0.125, true)
	rigs._play(body, "cast", false, -1.0)
	rigs._stop_model_playback(body)
	ok = ok and rigs.calls == [[7,42,0,"cast",-1.0,3,0.0], [7,42,0,"cast",-1.0,65,0.125], [7,42,0,"",1.0,0,0.0]]
	rigs.calls.clear()
	rigs._play(body, "cast", false, 1.0, 0.0, true)
	player.advance(1.1)
	rigs.calls.clear()
	rigs._play(body, "cast", false, 1.5)
	ok = ok and not player.is_playing() and rigs.calls.is_empty()
	var events := []
	var gob := {"model68":{}, "runsE0":[], "play_animation":item.play_animation}
	var p := {
		"findAnimation":func(_m, name): return null if name == "absent" else {"name":name,"length90":1.0,"transition94":0.2},
		"createRun":func(_clip): return {},
		"animationScale":func(_m,_clip): return 1.0,
		"playbackScale":func(_gob): return 1.0,
		"event":func(name,_unused): events.append([name,rigs.calls.size()]),
		"destroyRun":func(_run,_size): pass
	}
	ok = ok and ModelRuns.play(gob, "absent", 1.0, 0, 0.0, p) == 0
	ok = ok and ModelRuns.play(gob, "walk", 1.0, 2, 0.0, p) == 1
	ok = ok and ModelRuns.play(gob, "strike", -1.0, 9, 0.125, p) == 1
	ok = ok and ModelRuns.play(gob, "strike", 1.0, 128, 0.0, p) == 1
	ok = ok and ModelRuns.play(gob, "strike", 1.0, 128, 0.0, p) == 0
	ok = ok and ModelRuns.play(gob, null, 1.0, 0, 0.0, p) == 1
	ok = ok and events == [["startwalk",1],["donestrike",3]] and rigs.calls == [
		[7,42,2,"walk",1.0,2,0.0], [7,42,2,"strike",-1.0,9,0.125],
		[7,42,2,"strike",1.0,128,0.0], [7,42,2,"",1.0,0,0.0]]
	rigs.unbind_alloy_models(6, 42)
	ok = ok and item.has("play_animation")
	rigs.unbind_alloy_models(7, 42)
	ok = ok and not item.has("play_animation") and not body.has("play_animation")
	ok = ok and rigs.bind_alloy_models(8, 42, 3).is_empty()
	rigs.calls.clear()
	gob.play_animation.call("stale", 1.0, 0, 0.0)
	ok = ok and rigs.calls.is_empty()
	rigs.unbind_alloy_models(8, 42)
	rigs.free()
	return ok

func _check_pose() -> bool:
	var a := {"generation":2, "frame":17, "id":3, "x":1, "y":2, "z":3, "forwardX":0.5, "forwardY":0}
	var p := Vector3(1,2,3)
	return Phases.pose_error(a,2,17,3,p,Vector2.RIGHT) == Vector2.ZERO \
		and Phases.pose_error(a,2,17,3,p,Vector2.UP).y > 89.0 \
		and Phases.pose_error(a,2,17,3,p+Vector3.UP,Vector2.RIGHT).x == 1.0 \
		and not Phases.pose_error(a,2,18,3,p,Vector2.RIGHT).is_finite() \
		and not Phases.pose_error(a,3,17,3,p,Vector2.RIGHT).is_finite()

func _check_playback() -> bool:
	var rigs := preload("res://systems/model_rigs.gd").new()
	root.add_child(rigs)
	var player := AnimationPlayer.new()
	rigs.add_child(player)
	var library := AnimationLibrary.new()
	library.add_animation("cast", Animation.new())
	player.add_animation_library("", library)
	var model := {"names":{"cast":"cast"}, "player":player, "loop":false, "clip":"", "speed":1.0}
	rigs._play(model, "cast", false, 1.0, 0.25, false, false, true)
	var passed: bool = model.base_run_flags == 3 and model.base_run_start == 0.25
	var serial: int = model.play_serial
	rigs._play(model, "cast", false, -1.0)
	passed = passed and model.play_serial == serial and model.speed == -1.0
	rigs._play(model, "cast", false, -1.0, 0.125, true)
	passed = passed and model.play_serial == serial + 1 and model.base_run_flags == 65 and model.base_run_start == 0.125
	rigs._play(model, "cast", true, -1.0)
	passed = passed and model.base_run_flags == 0
	rigs.free()
	return passed

# The right hand is absent. The cloak uses an anchor in an earlier body
# piece. Two held models share their resource name, so filtering by name
# would either admit a floating item or discard the equipped one.
func _initialize() -> void:
	var actor := Actor.new()
	var plan := [
		{"model":"body"}, {"model":"chest","anchor":"chest","partIndex":1},
		{"model":"blade","anchor":"right","attachment":"pq"},
		{"model":"blade","anchor":"left","attachment":"pq"},
		{"model":"cloak","anchor":"cape","optional_appearance_anchor":true},
		{"model":"wings","anchor":"wings","optional_appearance_anchor":true}
	]
	var pieces := plan.duplicate(true)
	pieces[0].bundle = {"value":{"nodes":[{"name":"chest"},{"name":"LEFT"}]}}
	pieces[1].bundle = {"value":{"nodes":[{"name":"Cape"}]}}
	var original := plan.duplicate(true)
	var accepted := actor.admitted_pieces(pieces, original)
	var passed: bool = accepted.size() == 4 and accepted[3].anchor_part == [1,0] \
		and original.map(func(row: Dictionary): return row.parent_model) == [-1,0,0,1] \
		and original.map(func(row: Dictionary): return row.model) == ["body","chest","blade","cloak"] \
		and original[2].anchor == "left" and original[3].anchor == "root" and plan.size() == pieces.size() \
		and actor.unattached_equipment.size() == 1 and actor.unattached_appearance.size() == 1
	actor.sync_creature_visual_scale({"legacy":{"channels":[{"value":0.5}]}})
	passed = passed and actor.renderer_visual_scale() == 0.5
	actor.sync_creature_visual_scale(null)
	passed = passed and actor.renderer_visual_scale() == 1.0
	actor.free()
	passed = _check_tile_rows() and _check_tile_inputs() and _check_camera() and _check_lamps() and _check_placement() and _check_item_slots() and _check_playback() and _check_runs() and _check_pose() and passed
	if passed: print("Alloy actor inputs verified")
	else: push_error("Alloy terrain, placement, lamps, admission, wearer scale or playback failed")
	quit(0 if passed else 1)
