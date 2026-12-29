extends "res://tools/alloy/tile_motion_check.gd"

const Presenter := preload("res://tools/alloy/live_world.gd")
const Actor := preload("res://systems/native_render/actor_instance.gd")
const AREA := {"generation":61, "set_name":"ttr01", "id":50, "model":"ttr01_g01_01", "loops":[0, 0, 0]}
const WEARER := 101
const NEIGHBOR := 102
const HUMAN := 6
const IDLE := {"walkRate":2000.0, "runRate":4000.0, "path":[],
	"script":0, "newPath":1, "factor":1.0, "acceleration":0.0, "position":Vector3(5,5,0), "correction":0}
const REST := {"render":Vector3(5, 5, 0), "orientation":Vector3(0, 1, 0)}
const MOVED := {"render":Vector3(6, 5, 0), "orientation":Vector3(1, 0, 0)}
const SWAPS := 12
const VISITS := 3
var _generation := 0
var _stale_requests := 0

func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failed = true
		push_error("Alloy actor lifetime — " + label)
	return ok

static func weapon_plan(weapon: String) -> Array:
	var plan := [{"model":"pmh0", "anchor":"", "parent_model":-1, "follow":false, "bitmap":"", "is_plt":false,
			"plt_rows":[0, 1, 2, 3, 4, 5, 6, 7, 176, 1791]}]
	for section: String in ["b", "m", "t"]:
		plan.append({"model":"%s_%s_011" % [weapon, section], "anchor":"rhand", "parent_model":0,
				"follow":false, "bitmap":"", "is_plt":false})
	return plan

static func wearer(id: int, piece_count := 4) -> Actor:
	var actor := Actor.new()
	actor.object_id = id
	# This check needs the actual binding callbacks but no active animation runs.
	actor.rigs = Actor.Rigs.new()
	actor.add_child(actor.rigs)
	var models := []
	for index in piece_count: models.append({})
	actor.rigs.entities[id] = {"models":models}
	return actor

func _counts(label: String, count: int) -> bool:
	var live := _stats()
	return _check(live.get("generation") == _generation and live.get("tiles") == 2
			and live.get("actors") == count and live.get("pieces") == 4 * count,
			"%s, expected %d actors and %d pieces, got %s and %s" % [
				label, count, 4 * count, live.get("actors"), live.get("pieces")])

func _admit(actor: Actor, motion: Dictionary, expected: String, count: int, plan: Array = []) -> bool:
	var error := Presenter.admit_actor(_generation, actor.object_id, actor, weapon_plan("wswls") if plan.is_empty() else plan,
			motion.merged(IDLE), HUMAN, 0, 0)
	var accepted := expected.is_empty()
	var matches := error.is_empty() if accepted else error.contains(expected) and not error.contains("rollback failed")
	var label := "admission" if accepted else expected
	var valid := _check(matches, label + " returned " + error)
	if not _counts(label, count): return false
	for row: Dictionary in actor.rigs.entities[actor.object_id].models:
		if not _check(row.has("play_animation") == accepted, label + " left incorrect rig bindings"): return false
	return valid

func _remove(actor: Actor) -> bool:
	actor.rigs.unbind_alloy_models(_generation, actor.object_id)
	var error: String = ClassDB.class_call_static(BACKEND, &"remove_actor", _generation, actor.object_id)
	var removed := _check(error.is_empty(), "remove_actor " + error)
	var gust: String = ClassDB.class_call_static(BACKEND, &"actor_wind", _generation, actor.object_id, 1)
	if not _check(gust.contains("No current CX creature wind owner"), "withdrawn actor accepted wind " + gust): return false
	return _counts("removal", 1) and removed

func _single_clip(actor: Actor) -> bool:
	# An ordinary player has a single clip. It cannot be turned into an
	# unverified layered queue or overwritten with a Gob's active run.
	var error: String = ClassDB.class_call_static(BACKEND, &"actor", _generation, WEARER)
	if not _check(error.is_empty(), "single clip actor " + error): return false
	error = Presenter._admit_alloy_pieces(_generation, WEARER, weapon_plan("wswls"))
	if error.is_empty(): error = Presenter.publish_actor_pose(_generation, WEARER, actor, REST)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"play_animation", _generation, WEARER, 0, "run", 1.2, 0, 0.0, 0)
	if _check(error.is_empty(), "single clip " + error):
		var invalid := IDLE.duplicate()
		invalid.correction = -1
		var rejected := Presenter.publish_actor_motion(_generation, WEARER, invalid, HUMAN, 24, 16)
		_check(rejected.contains("Invalid motion inputs for Alloy actor %d." % WEARER), "negative correction accepted " + rejected)
		var missing: String = ClassDB.class_call_static(BACKEND, &"seal_actor", _generation, WEARER)
		_check(missing.contains("Missing pose inputs for Alloy actor %d." % WEARER), "missing motion guard " + missing)
		var motion := Presenter.publish_actor_motion(_generation, WEARER, IDLE, HUMAN, 0, 0)
		_check(motion.is_empty(), "stationary motion after rejected seal " + motion)
		var add: String = ClassDB.class_call_static(BACKEND, &"play_animation", _generation, WEARER, 0, "1hslasho", 1.0, 9, 0.0, 0)
		var replace: String = ClassDB.class_call_static(BACKEND, &"play_animation", _generation, WEARER, 0, "run", 1.2, 0, 0.0, 1)
		var seed: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 0, "run", 1.2, 0, 0.24, 1.0, 0.2)
		var seal: String = ClassDB.class_call_static(BACKEND, &"seal_actor", _generation, WEARER)
		_check(add.contains("Invalid initial playback order") and replace.contains("Invalid initial playback order")
			and seed.contains("Incorrect initial queue order") and seal.is_empty(), "single clip guards " + str([add,replace,seed,seal]))
	return _remove(actor) and not _failed

func _queue_rollback(actor: Actor) -> bool:
	# Pause admission between the initial pose and the seal. Both installed
	# pmh0 clips come from a_ba, with running underneath the additive strike.
	var playing := int(_stats().playingActors)
	var error: String = ClassDB.class_call_static(BACKEND, &"actor", _generation, WEARER)
	if not _check(error.is_empty(), "queue actor " + error): return false
	error = Presenter._admit_alloy_pieces(_generation, WEARER, weapon_plan("wswls"))
	if error.is_empty(): error = Presenter.publish_actor_pose(_generation, WEARER, actor, REST)
	if error.is_empty(): error = Presenter.publish_actor_motion(_generation, WEARER, IDLE, HUMAN, 0, 0)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"play_animation", _generation, WEARER, 0, "run", 1.2, 0, 0.0, 1)
	if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"play_animation", _generation, WEARER, 0, "1hslasho", 1.0, 9, 0.0, 1)
	if _check(error.is_empty(), "open animation queue " + error):
		# The oldest run must match slot 1 and be accepted exactly once.
		var empty: String = ClassDB.class_call_static(BACKEND, &"seal_actor", _generation, WEARER)
		var order: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 0, "1hslasho", 1.0, 9, 0.2, 0.8, 0.25)
		var wrong: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 1, "walk", 1.2, 0, 0.24, 1.0, 0.2)
		var reverse: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 1, "run", -1.2, 0, 0.24, 1.0, 0.2)
		var flags: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 1, "run", 1.2, 1, 0.24, 1.0, 0.2)
		var first: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 1, "run", 1.2, 0, 0.24, 1.0, 0.2)
		var duplicate: String = ClassDB.class_call_static(BACKEND, &"seed_actor_run", _generation, WEARER, 0, 1, "run", 1.2, 0, 0.24, 1.0, 0.2)
		var seal: String = ClassDB.class_call_static(BACKEND, &"seal_actor", _generation, WEARER)
		var advance: String = ClassDB.class_call_static(BACKEND, &"advance_world_scene", _generation, 1.0 / 60.0, -1, 2, 0.0, 0.0, 0.0)
		_check(empty.contains("Incomplete initial animation queue")
			and order.contains("Incorrect initial queue order") and wrong.contains("Unexpected initial run")
			and reverse.contains("Unexpected initial run") and flags.contains("Unexpected initial run")
			and first.is_empty() and duplicate.contains("Incorrect initial queue order")
			and seal.contains("Incomplete initial animation queue") and advance.contains("Incomplete Alloy actor %d." % WEARER),
			"initial queue guards " + str([empty,order,wrong,reverse,flags,first,duplicate,seal,advance]))
	# Drop the incomplete queue before the normal swaps reclaim this ID.
	return _remove(actor) and _check(_stats().playingActors == playing, "partial queue survived removal") and not _failed

func _prop_rollback() -> bool:
	var presenter := preload("res://tools/alloy/live_world.gd").new()
	presenter._generation = _generation
	var node := Node3D.new()
	node.set_meta(presenter.Objects.MODEL_RESREF_META, "plc_x0_jar" if _generation % 2 else "plc_x0pot")
	var valid := true
	var pose := {"scale":1.0, "point":Vector3(5,5,0), "turn":Quaternion(0,0,0,0)}
	var wanted := {"object":{"objectType":9}, "model_pose":pose}
	# A zero quaternion reaches the host and fails after placement. Verify
	# that the native and session owners agree before reusing the ID.
	if presenter._publish_prop(103, wanted, node) or not presenter._fault.contains("Invalid world pose") \
			or presenter._placed.has(103) or _stats().get("props") != 0:
		valid = false
	presenter.free()
	presenter = preload("res://tools/alloy/live_world.gd").new()
	presenter._generation = _generation
	pose.turn = Quaternion.IDENTITY
	if not presenter._publish_prop(103, wanted, node) or not presenter._placed.has(103) or _stats().get("props") != 1:
		valid = false
	var error: String = ClassDB.class_call_static(BACKEND, &"light", _generation, 103, 1, 0, 0, 2, 1, 1, 1)
	presenter.free()
	node.free()
	return _check(valid and error.is_empty() and _stats().get("placeableLights") == 1, "prop rollback and ID reuse " + error)

# Keep the accepted prop and attached lamp until the real area teardown.
# The next visit reuses the IDs but swaps both the model and the weapon.
func _late_updates() -> bool:
	if _generation == AREA.generation: return true
	var old := _generation - 1
	var before := _stats()
	var results := [
		ClassDB.class_call_static(BACKEND, &"place", old, 103, "plc_x0_jar", 9),
		ClassDB.class_call_static(BACKEND, &"pose", old, 103, 0, 0, 0, 0, 0, 0, 1, 1),
		ClassDB.class_call_static(BACKEND, &"highlight", old, 103, 1,
				PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.ZERO,Vector3.ZERO,Vector3.ZERO]),
				PackedInt32Array([0,1,0,0,0]), PackedInt32Array([0,1,0,0,0])),
		ClassDB.class_call_static(BACKEND, &"light", old, 103, 1, 0, 0, 3, 1, 0, 0),
		ClassDB.class_call_static(BACKEND, &"unlight", old, 103),
		ClassDB.class_call_static(BACKEND, &"remove", old, 103),
		ClassDB.class_call_static(BACKEND, &"actor", old, WEARER),
		ClassDB.class_call_static(BACKEND, &"piece", old, WEARER, "pmh0", "", 1, 0, "", 0, "", -1, 0),
		ClassDB.class_call_static(BACKEND, &"piece", old, WEARER, "pmh0_footr001", "rfoot_g", 1, 0, "", 0, "", 0, 1),
		ClassDB.class_call_static(BACKEND, &"item_palette", old, WEARER, "pmh0"),
		ClassDB.class_call_static(BACKEND, &"dye", old, WEARER, 0, 1, 2, 3, 4, 5, 6, 7, 176, 1791),
		ClassDB.class_call_static(BACKEND, &"actor_pose", old, WEARER, 1, 2, 3, 0, 1, 1),
		Presenter.publish_actor_motion(old, WEARER, IDLE, HUMAN, 0, 0),
		ClassDB.class_call_static(BACKEND, &"play_animation", old, WEARER, 0, "default", 1, 0, 0, 0),
		ClassDB.class_call_static(BACKEND, &"seed_actor_run", old, WEARER, 0, 0, "run", 1.2, 0, 0.24, 1.0, 0.2),
		ClassDB.class_call_static(BACKEND, &"seal_actor", old, WEARER),
		ClassDB.class_call_static(BACKEND, &"advance_world_scene", old, 1.0 / 60.0, WEARER, 2, 0.0, 0.0, 0.0),
		ClassDB.class_call_static(BACKEND, &"begin_look_at", old, WEARER, NEIGHBOR, "", "", 0, 0, 5),
		ClassDB.class_call_static(BACKEND, &"end_look_at", old, WEARER),
		ClassDB.class_call_static(BACKEND, &"actor_wind", old, WEARER, 1),
		ClassDB.class_call_static(BACKEND, &"area_wind", old, 1.0, 0.0, 0.0, 0.0, 0.0),
		ClassDB.class_call_static(BACKEND, &"remove_actor", old, WEARER),
	]
	for message: String in results:
		if not _check(message.contains("targets an inactive area %d." % old), "stale generation returned " + message): return false
	_stale_requests += results.size()
	var after := _stats()
	for key: String in ["generation", "actors", "pieces", "props", "placeableLights", "actorMoves", "playingActors", "textureReferences", "wind"]:
		if not _check(before[key] == after[key], "stale update changed " + key): return false
	return _check(after.props == 1 and after.placeableLights == 1 and after.actors == 2, "owners lost after stale input")

func _exercise(actor: Actor, other: Actor, duplicate: Actor) -> bool:
	if not _prop_rollback(): return false
	if not _counts("empty area", 0): return false
	if not _admit(other, {"position":Vector3(15, 5, 0), "render":Vector3(15, 5, 0), "orientation":Vector3(0, 1, 0)}, "", 1): return false
	var wind_error: String = ClassDB.class_call_static(BACKEND, &"area_wind", _generation, 0.25, -0.125, 0.5, 1.0, 0.5)
	var current := _stats()
	if not _check(wind_error.is_empty() and current.wind.owned and current.wind.scene == current.worldScene
			and current.wind.x == 0.25 and current.wind.y == -0.125 and current.wind.z == 0.5, "area wind " + wind_error): return false
	for enabled in [1, 0]:
		wind_error = ClassDB.class_call_static(BACKEND, &"actor_wind", _generation, NEIGHBOR, enabled)
		if not _check(wind_error.is_empty(), "creature wind " + wind_error): return false
	if not _single_clip(actor) or not _queue_rollback(actor): return false
	var models: Array = actor.rigs.entities[WEARER].models
	# Reject a bad socket and a late palette after a real Gob::Append. Reuse
	# the actor immediately and leave the separately admitted neighbor live.
	var grafts := weapon_plan("wswls")
	grafts[1] = {"model":"pmh0_footr001", "anchor":"rfoot_g", "parent_model":0, "graft":true,
		"follow":false, "bitmap":"", "is_plt":false}
	grafts[2] = grafts[1].duplicate()
	grafts[2].model = "pmh0_footl001"
	grafts[2].anchor = "audit_bad_ankle"
	if not _admit(actor, REST, "audit_bad_ankle", 1, grafts): return false
	grafts[2].anchor = "lfoot_g"
	grafts[2].plt_rows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 1792]
	if not _admit(actor, REST, "PLT row 1792", 1, grafts): return false
	for turn in SWAPS:
		var weapon := "wswls" if turn % 2 == 0 else "wspsc"
		var plan := weapon_plan(weapon)
		match turn % 4:
			0:
				# Two weapon sections already belong to CX when the third fails.
				plan[3].model = "auditnone"
				if not _admit(actor, REST, "Alloy refused auditnone.mdl", 1, plan): return false
			1:
				plan[3].plt_rows = [0, 1, 2, 3, 4, 5, 6, 7, 8, 1792]
				if not _admit(actor, REST, "PLT row 1792", 1, plan): return false
			2:
				# Finite at the ABI, but the squared length overflows in ActorPose.
				var bad := {"render":Vector3(1e30, 0, 0), "orientation":Vector3(0, 1, 0)}
				if not _admit(actor, bad, "Invalid Alloy actor pose", 1, plan): return false
			3:
				models.pop_back()
				if not _admit(actor, REST, "Alloy model binding disagrees", 1, plan): return false
				models.append({})
		# Reuse this exact instance, ID and initial pose, including after a failed bind.
		if not _admit(actor, REST, "", 2, weapon_plan(weapon)): return false
		if turn == 0 and not _late_updates(): return false
		var pixels: String = ClassDB.class_call_static(BACKEND, &"check_equipment", WEARER, turn)
		if not _check(pixels.is_empty(), "equipped weapon " + pixels): return false
		if not _admit(duplicate, REST, "Duplicate Alloy actor", 2): return false
		var error := Presenter.publish_actor_pose(_generation, WEARER, actor, MOVED)
		if not _check(error.is_empty(), "move after duplicate " + error): return false
		if not _check(_stats().get("actorMoves") == turn + 1, "incumbent lost its initial pose"): return false
		if not _remove(actor): return false
	# Leave both fully equipped owners for the area retirement path.
	return _admit(actor, REST, "", 2)

# Reuse the offscreen two-tile area, installed catalog and day lighting.
# Sample the installed module header before checking the same placement ID
# across scene generations. The shared motion fixture has two physical tiles.
static func sample_actor_clock(tileset: String, generation: int, visit_index: int) -> String:
	var path := OS.get_environment("NWNANALOG_WINDOW_AREAS")
	if not FileAccess.file_exists(path): return "Missing DensePerf area headers"
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	if visit_index < 0 or visit_index >= data.areas.size(): return "Missing DensePerf actor visit"
	var visit: Dictionary = data.areas[visit_index]
	if data.moduleName != "DensePerf.mod" or visit.area.tileset != tileset:
		return "Unexpected DensePerf actor lighting header"
	var room := preload("res://systems/native_render/live_world.gd").new()
	room.set_meta(&"alloy_world_output", true)
	room.set_meta(&"alloy_area_clock", 18)
	room.generation = generation
	var clock := preload("res://systems/area_environment.gd").new()
	room.add_child(clock)
	clock.configure({}, room)
	clock.source = {"fields":visit.area.fields}
	var error := sample_network_light(room, clock, visit.area)
	room.free()
	return error

func _publish_motion(stream: AreaStream, generation: int) -> bool:
	for i in 3:
		var error := stream.publish_alloy_tiles(generation)
		if not _check(error.is_empty(), "publish_alloy_tiles " + error): return false
		if stream.alloy_tiles_ready: break
	if not _check(stream.alloy_tiles_ready and stream.instances.is_empty() and stream.requests.is_empty()
			and stream.assets.serial == 0, "expected two CX tiles without Godot terrain work"): return false
	var clock := sample_actor_clock(stream.definition.tileset_name, generation, generation - AREA.generation)
	if not _check(clock.is_empty(), "environment " + clock): return false
	var actor := wearer(WEARER)
	var other := wearer(NEIGHBOR)
	var duplicate := wearer(WEARER)
	var verified := _exercise(actor, other, duplicate)
	for owner: Actor in [actor, other, duplicate]:
		owner.rigs.unbind_alloy_models(generation, owner.object_id)
		owner.free()
	return verified

func _run_actors(install: String) -> void:
	var catalog := Catalog.new()
	if not _check(catalog.mount_install(install), "installed catalog " + catalog.failure): return
	catalog.build_resource_index()
	var raw := catalog.get_resource("lightcolor", 2017)
	if not _check(catalog.failure.is_empty(), "lightcolor.2da " + catalog.failure): return
	var table := Definition.TwoDA.new()
	var lights := table.parse(Definition.Binary.new(raw).text(0, raw.size()))
	if not _check(not lights.get("orderedRows", []).is_empty(), "LightColor rows " + table.failure): return
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if not _check(GDExtensionManager.load_extension(EXTENSION) == GDExtensionManager.LOAD_STATUS_OK,
				"load Alloy extension"): return
	for method in [&"start_offscreen_check", &"begin_area", &"grass_options", &"grass_material", &"place_tile",
			&"play_animation", &"seed_actor_run", &"seal_actor", &"actor_motion", &"advance_world_scene",
			&"tile_time", &"actor", &"piece", &"dye", &"actor_pose", &"remove_actor", &"check_equipment", &"stats", &"retire", &"shutdown"]:
		if not _check(ClassDB.class_has_method(BACKEND, method), "missing " + str(method)): return
	if not _start_offscreen(0): return
	var verified := true
	for visit in VISITS:
		var next := AREA.duplicate()
		_generation = AREA.generation + visit
		next.generation = _generation
		if not _motion_area(catalog, lights, next) or not _check(_stats().get("retired") == visit + 1, "visit count"):
			verified = false
			break
	var retired := _stats()
	var closed := _call(&"shutdown")
	if not _check(retired.get("generation") == -1 and retired.get("tiles") == 0 and retired.get("actors") == 0
			and not retired.wind.owned and retired.wind.scene == 0
			and retired.get("pieces") == 0 and retired.get("textureReferences") == 0, "area owners survived retirement"): return
	var models: Variant = retired.get("modelRetirement")
	if not _check(models is Dictionary and models.get("before", 0) > 0 and models.before == models.get("evicted")
			and models.get("remaining") == 0 and models.get("indexed") == 0 and models.get("held") is Array
			and models.held.is_empty(), "model retirement " + str(models)): return
	_finished = verified and closed and not _failed
	if _finished:
		print("Alloy actor lifetime verified, %d visits, %d swaps, %d stale requests refused, %d models evicted on last visit, zero retained owners" % [VISITS, VISITS * SWAPS, _stale_requests, models.evicted])

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(not install.is_empty(), "NWNANALOG_CATALOG_TEST_INSTALL is required") and \
			_check(OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1", "NWNANALOG_ALLOY_OFFSCREEN_CHECK=1 is required"):
		_run_actors(install)
	if not _failed: _check(_finished, "actor checks did not reach cleanup")
	quit(1 if _failed else 0)
