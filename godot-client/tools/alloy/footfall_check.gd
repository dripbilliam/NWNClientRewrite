extends "res://tools/alloy/actor_callback_check.gd"

# The same equipped elf walks on the original DensePerf grass WOK on
# separate arrivals. CX decides whether the ground is wet or snow covered.
const Terrain := preload("res://systems/native_render/area_stream.gd")
const Effects := preload("res://systems/native_render/effect_world.gd")
const AT := Vector3(9,1,0)
const SurfaceTable := preload("res://systems/native_data/two_da.gd")
var _fx: Effects
var _material := -1
var _row := -1
var _size := -1
var _roof := false

func _creature(id: int) -> Dictionary:
	var actor := super._creature(id)
	actor.replicated.position = [AT.x,AT.y,AT.z]
	return actor

func _owners() -> bool:
	_world.catalog = _catalog
	if not await _load_population(): return false
	var stream := Terrain.new()
	_world.terrain = stream
	_world.add_child(stream)
	stream.definition_ready.connect(_world._terrain_definition_ready, CONNECT_ONE_SHOT)
	# The installed tnoi_a08 house spans this same grass point. Use
	# ClientArea publication so CX admits its actual floor and roof meshes.
	var statics := [{"id":1001, "appearance":15370, "position":[9,1,0], "orientation":[0,1,0]}] if _roof else []
	stream.open_network_area(_catalog, {"resRef":"footfall","tileset":"ttr01","width":1,"height":1,"staticPlaceables":statics,
		"fields":{"8":0},"tiles":[{"fields":{"14":50,"18":0,"24":0,"2c":255}}]}, _world.pool)
	_fx = Effects.new()
	_world.effects = _fx
	_world.add_child(_fx)
	_fx.configure(_world)
	_fx.set_process(false)
	if not _check(_fx.footstep_tables_pending(),"missing rule-table requests"): return false
	for attempt in 6000:
		if not stream.failure.is_empty(): break
		if stream.done and is_instance_valid(_world.surface) and _world.surface.done \
				and _fx.tables_ready() and _fx.tables.has("footstepsounds") and _fx.tables.has("prioritygroups"): break
		await process_frame
	if not _check(stream.done and stream.failure.is_empty() and stream.completed_tiles == 1
			and stream.definition.tiles[0].model == "ttr01_g01_01" and _world.surface.ready()
			and _world.surface.meshes.has("ttr01_g01_01") and _fx.tables_ready()
			and _fx.tables.has("footstepsounds") and _fx._footstep_profiles.has(17)
			and not _fx.footstep_tables_pending() and _fx._footstep_rigs == _world.combat.rigs, "installed terrain and footstep tables " + stream.failure): return false
	_material = _world.surface.material_at(_actor.global_position)
	var race: int = _world.desired[WIZARD_ID].object.appearance.appearance
	_row = int(Effects.Definition.query(_fx.tables.appearance,race,"FootstepType","integer").value)
	_size = int(Effects.Definition.query(_fx.tables.appearance,race,"SizeCategory","integer").value)
	return _check(_material == 3 and _row >= 0 and _size > 0, "grass, walker type and size " + str([_material,_row,_size]))

func _sync_step(delta: float, disclosed: bool) -> bool:
	if not _ok(ClassDB.class_call_static(BACKEND, &"camera", _world.generation, 5.0, 5.0,
			16.0, 1.0, 0.0, 0.0, 0.0, 45.0, 0)): return false
	return _check(_presenter._sync_actors(_world,delta,AT) and _presenter.owns_actor(WIZARD_ID,_actor) == disclosed
			and _actor.rigs._actor_events_bound == disclosed, "footfall actor ownership " + _presenter._fault)

func _view() -> bool:
	return _ok(ClassDB.class_call_static(BACKEND,&"check_environment_frame",_world.generation))

func _arrive(kind: int) -> bool:
	var gen := _world.generation
	var stream: Terrain = _world.terrain
	_presenter = Presenter.new()
	_presenter._root = root
	_presenter._generation = gen
	_presenter._owner_id = _world.get_instance_id()
	if not _ok(stream.begin_alloy_area(gen,false)): return false
	if not _ok(ClassDB.class_call_static(BACKEND,&"grass_options",gen,0,900.0,225.0,0.0,0.0,0)): return false
	for attempt in 2:
		if not _ok(stream.publish_alloy_tiles(gen)): return false
	if not _check(stream.alloy_tiles_ready and not stream.diagnostics.has("tile_lights"), "terrain publication"): return false
	_world.placeable_lights = preload("res://systems/native_render/placeable_lights.gd").new()
	_world.placeable_lights.world = _world
	_world.add_child(_world.placeable_lights)
	_actor.rigs.model_event.connect(_model_cue)
	_actor.rigs.animation_event.connect(_gameplay_cue)
	_actor.rigs.animation_event.connect(func(id: int, name: String, _serial: int):
		if name.nocasecmp_to("snd_footstep") != 0 or not _actor.rigs.alloy_actor_bound(id): return
		_reject(gen-1,id)
		_reject(gen,TRANSFER_ID)
		_reject(gen,id,2))
	if not _check(_presenter._bind_objects(_world), "bind " + _presenter._fault) or not _sync_step(0.0,true): return false
	# Native foot coordinates use the area's original XY material query.
	if not _check(_fx.actor_step_surface(WIZARD_ID, AT.x, AT.y) == _material
			and _fx.actor_step_surface(WIZARD_ID, 2.0, 2.35) == 1
			and _fx.actor_step_surface(WIZARD_ID, 2.0, 3.70) == 6
			and _fx.actor_step_surface(TRANSFER_ID, AT.x, AT.y) == -1
			and _fx.actor_step_surface(WIZARD_ID, NAN, AT.y) == -1, "live foot terrain inputs"): return false
	var installed: Dictionary = _world.surface.table
	var names: Array = _fx.actor_step_row(WIZARD_ID, _material)
	if not _check(names.size() == 3 and str(names[1]).to_lower() == "grass"
			and _fx.actor_step_row(TRANSFER_ID, _material).is_empty(), "installed material fields"): return false
	_world.surface.table = SurfaceTable.new().parse("2DA V2.0\n\nLabel Name Sound\n19 Stone Stone ST\n; comment\nHere Sand Sand SD\n19 Snow Snow SW\n")
	var custom: bool = _fx.actor_step_row(WIZARD_ID, 1) == ["Sand","Sand","SD"] \
			and _fx.actor_step_row(WIZARD_ID, 2) == ["Snow","Snow","SW"]
	_world.surface.table = installed
	if not _check(custom and _fx.actor_step_row(WIZARD_ID, _material) == names, "physical surface row order"): return false
	# Use the same installed area clock as the other standalone actor tests.
	var lighting := preload("res://tools/alloy/actor_lifetime_check.gd").sample_actor_clock(
			stream.definition.tileset_name, gen, 0)
	if not _ok(lighting): return false
	if not _check(_presenter._request_weather(kind,0.0 if kind == 0 else 100.0) == 0
			and _presenter._sync_weather_placement(gen), "weather " + _presenter._fault): return false
	if not _view(): return false
	var wx: Dictionary = _stats().weather
	return _check(wx.enabled and wx.placed and wx.type == kind and wx.tileset == "ttr01"
			and wx.contacts == 0 and wx.unvoiced == 0 and wx.splashes == 0
			and wx.wetSteps == 0 and wx.snowSteps == 0 and wx.sheltered == 0, "arrival " + str(wx))

func _reject(gen: int, id: int, soft := 0) -> bool:
	var error: String = ClassDB.class_call_static(BACKEND,&"actor_footstep",gen,id,-1,_row,_size,soft,0,_material,_fx)
	return _check(not error.is_empty(),"accepted invalid contact " + str([gen,id,soft]))

func _audio(kind: int, prior: int) -> bool:
	var audio = _fx.world_audio
	var column: String = ["Grass","Puddles","Snow"][kind]
	var names := []
	for i in 3:
		var name := str(Effects.Definition.query(_fx.tables.footstepsounds,_row,column+str(i),"string").value).to_lower()
		if not name.is_empty(): names.append(name)
	if not _check(audio.serial == prior+2 and not names.is_empty(), "paired sound requests " + str([column,names,audio.stats])): return false
	for id in [prior+1,prior+2]:
		var voice: Dictionary = audio.voices.get(id,{})
		if not _check(voice.get("name") in names and voice.profile.priority == 17 and voice.profile.positional
				and voice.oneShot and voice.requested and voice.position == [AT.x,AT.y,AT.z]
				and _catalog.has_resource(voice.name,4), "wrong footstep " + str([column,names,voice])): return false
	return true

func _walk(kind: int) -> bool:
	var gen := _world.generation
	if _roof:
		# CX's static set omits newly moving casters. Await the normal
		# transition and command completion without forcing either.
		var result: String = ""
		for tick in 240:
			result = ClassDB.class_call_static(BACKEND,&"check_cover_open",gen,AT.x,AT.y,AT.z)
			if not result.is_empty(): break
			if not _view(): return false
		var above: String = ClassDB.class_call_static(BACKEND,&"check_cover_open",gen,AT.x,AT.y,16.0)
		if not _check(result == "sheltered" and above.is_empty() and _stats().coverRead,
				"installed house shelter " + result + " " + str(_stats().lighting.rainCover)): return false
	var sound := 0 if _roof else kind
	var prior: int = _fx.world_audio.serial
	var before: Dictionary = _stats().weather
	if not _reject(gen-1,WIZARD_ID) or not _reject(gen,TRANSFER_ID) or not _reject(gen,WIZARD_ID,2): return false
	if not _start_walk() or not _sync_step(0.2,true): return false
	if not _check(_stats().weather.contacts == 0 and _fx.world_audio.serial == prior, "contact before walk key"): return false
	if not _sync_step(0.2,true): return false
	if not _check(_raw.count([0,"snd_footstep"]) == 2 and _cues.count("snd_footstep") == 2,
			"paired authored cues " + str([_raw,_cues])) or not _audio(sound,prior): return false
	# Splashes are counted when the native pass submits live feet. The
	# print count persists across visits, so compare it to this arrival.
	if not _view(): return false
	var wx: Dictionary = _stats().weather
	print("CX footfall ",wx)
	if not _check(wx.contacts == 2 and wx.unvoiced == 0 and wx.stepBody == WIZARD_ID and wx.stepOpen != _roof
			and wx.sheltered == (2 if _roof else 0)
			and wx.wetSteps == (2 if sound == 1 else 0) and wx.snowSteps == (2 if sound == 2 else 0)
			and wx.prints == before.prints + int(sound == 2) and wx.splashes == int(sound == 1),
			"weather contact or paired mark " + str(wx)): return false
	return _check(not _world._footstep_scene_enabled and not _world.has_meta(&"native_snow_footsteps")
			and not _world.motion.objects[WIZARD_ID].has("footstep_surface") and _fx.models.is_empty()
			and _fx._resources.is_empty() and "bundles" not in _fx, "Godot footstep visuals remained active")

func _withdraw() -> bool:
	# Advance through the second authored pair using the hidden gameplay
	# cursor only. Neither withdrawal nor re-entry may replay either mark.
	var before: Dictionary = _stats().weather
	var voices: int = _fx.world_audio.serial
	_cues.clear()
	if not _check(_actor.set_renderer_disclosure_opacity(0.0),"hide") or not _sync_step(0.0,false): return false
	if not _reject(_world.generation,WIZARD_ID): return false
	if not _check(_fx.actor_step_surface(WIZARD_ID, AT.x, AT.y) == -1
			and _fx.actor_step_row(WIZARD_ID, _material).is_empty(), "withdrawn foot terrain owner"): return false
	for i in 5:
		_actor.rigs._update(0.1)
		if not _sync_step(0.1,false): return false
	if not _check(_cues.count("snd_footstep") == 2 and _stats().actors == 0 and _stats().actorEventOwners == 0,
			"hidden cursor " + str(_cues)): return false
	if not _check(_actor.set_renderer_disclosure_opacity(1.0),"redisclose") or not _sync_step(0.0,true): return false
	var wx: Dictionary = _stats().weather
	return _check(wx.contacts == before.contacts and wx.prints == before.prints and wx.wetSteps == before.wetSteps
			and wx.snowSteps == before.snowSteps and _fx.world_audio.serial == voices and _cues.count("snd_footstep") == 2, "disclosure replay " + str(wx))

func _visit(index: int) -> void:
	_roof = index >= 3
	var kind := index - 2 if _roof else index
	if index > 0:
		_world = World.new()
		_registry = Registry.new()
	_prepare_pose_world(GENERATION+index)
	if await _owners():
		if _arrive(kind) and _walk(kind) and _withdraw(): _samples += 1
	_world.receive_delta([],_world.instances.keys(),-1)
	if is_instance_valid(_presenter):
		if not _failed:
			var gone := _stats()
			_check(gone.actorEventOwners == 0 and gone.actors == 0 and gone.pieces == 0
					and _presenter.actor_count() == 0 and _reject(_world.generation,WIZARD_ID), "removed actor")
		_presenter.retire(_world)
		var retired := _stats()
		_check(retired.generation == -1 and retired.weather == null and retired.cxCallbacks == 0
				and retired.presents == 0 and retired.faults == 0 and retired.modelRetirement.remaining == 0
				and retired.modelRetirement.held.is_empty() and _reject(_world.generation,WIZARD_ID), "weather retirement")
		_presenter.free()
	_world.close()
	if is_instance_valid(_fx):
		_check(_fx.closed and _fx._footstep_rigs == null and _fx.world_audio.closed
				and _fx.world_audio.voices.is_empty(), "retained audio or rig listener")
	_world.free()
	_registry.free()
	await process_frame

func _arrivals() -> int:
	return 5

func _run() -> void:
	root.disable_3d = true
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if not _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1" and _catalog.mount_install(install),
			"headless installed catalog " + _catalog.failure):
		quit(1)
		return
	_catalog.build_resource_index()
	if not GDExtensionManager.is_extension_loaded(Presenter.EXTENSION):
		if not _check(GDExtensionManager.load_extension(Presenter.EXTENSION) == GDExtensionManager.LOAD_STATUS_OK, "load Alloy"):
			quit(1)
			return
	if _ok(ClassDB.class_call_static(BACKEND,&"start_offscreen_check",4)):
		for index in _arrivals():
			await _visit(index)
			if _failed: break
		_ok(ClassDB.class_call_static(BACKEND,&"shutdown"))
	if not _failed and _check(_samples == _arrivals(),"incomplete visits"): print("Alloy footfall contacts verified")
	quit(1 if _failed else 0)
