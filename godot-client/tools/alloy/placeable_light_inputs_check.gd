extends SceneTree

const Lights := preload("res://systems/native_render/placeable_lights.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const MODEL := preload("res://tools/alloy/actor_install_inputs_test.gd").SOURCE
const FX := """newmodel fx_placeable01
setsupermodel fx_placeable01 NULL
classification EFFECT
beginmodelgeom fx_placeable01
node dummy root
  parent NULL
endnode
node light auroralight01
  parent root
  color 1 1 1
  radius 5
  multiplier 1
  shadow 1
endnode
endmodelgeom fx_placeable01
donemodel fx_placeable01
"""
const PLACEABLES := """2DA V2.0

 ModelName LightColor LightOffsetX LightOffsetY LightOffsetZ
0 auditactor 0 1 2 3
1 auditactor 1 4 5 6
2 auditactor **** 0 0 0
"""
const COLOURS := """2DA V2.0

 RED GREEN BLUE
0 0.25 0.5 1
1 1.5 0.75 0
"""
const AREA := 11
const GENERATION := 26
const ID := 72
const RECORD := {"id":ID, "appearance":0, "position":[8,13,2]}
const AREA_CALL := ["light",ID,false,Vector3(9,15,5),[0.25,0.5,1.0]]
const PROP_CALL := ["light",ID,true,Vector3(4,5,6),[1.5,0.75,0.0]]
const DROP := ["unlight",ID]

# Observe only the outgoing native calls. The publisher owns all lamp state.
# An installed offscreen check exercises CX itself.
class Inputs extends Lights:
	var calls := []
	var forbidden := 0
	var error := ""

	func _publish_lamp(id: int, attached: bool, point: Vector3, color: Array) -> String:
		calls.append(["light", id, attached, point, color])
		return error

	func _unpublish_lamp(id: int) -> String:
		calls.append(["unlight", id])
		return error

	func anchor(_id: int) -> Node3D:
		forbidden += 1
		return null

	func install_light(_id: int, _plan: Dictionary) -> bool:
		forbidden += 1
		return false

var _failed := false

func _check(ok: bool, message: String) -> bool:
	if not ok:
		_failed = true
		push_error("Alloy placeable light inputs failed — " + message)
	return ok

func _catalog(godot: bool, missing := false) -> Catalog:
	var catalog := Catalog.new()
	var entries := {"placeables:2017":{"identity":"objects", "bytes":PLACEABLES.to_ascii_buffer()}}
	if not missing: entries["lightcolor:2017"] = {"identity":"colour", "bytes":COLOURS.to_ascii_buffer()}
	# The Alloy input owner has no access to either MDL in this check.
	if godot:
		entries["fx_placeable01:2002"] = {"identity":"fixture", "bytes":FX.to_ascii_buffer()}
		entries["auditactor:2002"] = {"identity":"prop", "bytes":MODEL.to_ascii_buffer()}
		entries["auditpaint:3"] = {"identity":"paint", "bytes":PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])}
		for name in ["genericdoors", "doortypes"]:
			entries[name + ":2017"] = {"identity":name, "bytes":PLACEABLES.to_ascii_buffer()}
	catalog.install_development_entries(entries)
	return catalog

func _row(on: bool, appearance := 1) -> Dictionary:
	return {"id":ID,"areaId":AREA,"objectType":9,"replicated":{"lightOn":on,"appearance":appearance}}

func _world(lamps: Lights, catalog: Catalog, native: bool) -> World:
	var world := World.new()
	world.area_id = AREA
	world.generation = GENERATION
	if native: world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	world.set_process(false)
	world.placeable_lights = lamps
	world.add_child(lamps)
	lamps.configure(world, catalog, world.pool, "", [RECORD])
	_check(lamps.requests.size() == (2 if native else 3) and lamps.requests.values().has("fx_placeable01") != native,
		"renderer-specific requests")
	_check(world.instance_ready.is_connected(lamps.instance_ready) != native
		and world.instance_removed.is_connected(lamps.instance_removed) != native, "Godot anchor hooks")
	return world

func _drain(lamps: Lights) -> void:
	var until := Time.get_ticks_msec() + 15000
	while not lamps.requests.is_empty() and Time.get_ticks_msec() < until: await process_frame
	_check(lamps.requests.is_empty(), "resource publication timed out")
	lamps._process(0)

func _publish(lamps: Inputs, posed: bool, expected: Array, pending := 0) -> void:
	var error := lamps.publish_alloy(GENERATION, {ID:true} if posed else {})
	_check(error == lamps.error and lamps.calls == expected and lamps.snapshot().alloy_pending == pending,
		"lamp input sequence %s expected %s, %s, %s" % [lamps.calls, expected, error, lamps.snapshot()])
	lamps.calls.clear()
	_check(lamps.instances.is_empty() and lamps.created == 0 and lamps.bundle.is_empty() and lamps.forbidden == 0
		and lamps.find_children("*", "OmniLight3D", true, false).is_empty(), "Godot light work reached Alloy")

func _native() -> void:
	var lamps := Inputs.new()
	var world := _world(lamps, _catalog(false), true)
	await _drain(lamps)
	_check(lamps.errors.is_empty() and lamps.configurations.has(ID), "area plans before binding " + str(lamps.errors))
	_check(not lamps.bind_alloy(GENERATION - 1).is_empty() and lamps.bind_alloy(GENERATION).is_empty()
		and not lamps.bind_alloy(GENERATION).is_empty(), "generation ownership")
	_check(not lamps.publish_alloy(GENERATION - 1, {}).is_empty(), "stale publish")
	_publish(lamps, false, [AREA_CALL])
	lamps.receive_area([RECORD.duplicate(true)])
	_publish(lamps, false, [])
	# A static 4/5 toggle can arrive without any 5/1 replicated pose.
	var fixed := {"id":ID, "areaId":AREA, "objectType":9, "lightState":RECORD,
		"replicated":{"lightOn":false}}
	lamps.receive([fixed])
	_publish(lamps, false, [DROP])
	fixed.replicated.lightOn = true
	lamps.receive([fixed])
	_publish(lamps, false, [AREA_CALL])
	lamps.receive([fixed],[],true)
	_publish(lamps, false, [])
	lamps.receive([_row(true)])
	_publish(lamps, false, [], 1)
	_check(lamps._attached.get(ID) == false, "existing area lamp retired too soon")
	_publish(lamps, true, [DROP, PROP_CALL])
	_check(lamps._attached.get(ID) == true and world.instances.is_empty(), "missing native prop ownership")
	var moved := _row(true)
	moved.replicated.position = [18,6,2]
	lamps.receive([moved], [], true)
	_publish(lamps, true, [])
	_check(not lamps.detach_alloy(GENERATION - 1, ID).is_empty(), "stale removal")
	_check(lamps.detach_alloy(GENERATION, ID).is_empty(), "parent release")
	_publish(lamps, false, [DROP], 1)
	_publish(lamps, false, [], 1)
	_publish(lamps, true, [PROP_CALL])
	lamps.receive([_row(false)])
	_publish(lamps, true, [DROP])
	lamps.receive([_row(false)])
	_publish(lamps, true, [])
	# A deleted override exposes the independent area record again.
	lamps.receive([], [ID])
	_publish(lamps, false, [AREA_CALL])
	lamps.receive([_row(true)])
	_publish(lamps, false, [], 1)
	lamps.receive_area([])
	_publish(lamps, false, [DROP], 1)
	lamps.receive([], [ID])
	_publish(lamps, true, [])
	lamps.receive([_row(true, 2)])
	_publish(lamps, true, [])
	lamps.receive([_row(true)])
	lamps.error = "native admission failed"
	_publish(lamps, true, [PROP_CALL], 1)
	_check(lamps._attached.is_empty(), "failed admission claimed ownership")
	lamps.error = ""
	_publish(lamps, true, [PROP_CALL])
	lamps.receive([], [], true)
	lamps.error = "native removal failed"
	_publish(lamps, true, [DROP], 1)
	_check(lamps._attached.get(ID) == true, "failed removal forgot ownership")
	lamps.error = ""
	_publish(lamps, false, [DROP])
	lamps.receive([_row(true)])
	_publish(lamps, false, [], 1)
	lamps.unbind_alloy(GENERATION)
	_check(lamps._pending_lights.is_empty() and lamps._attached.is_empty()
		and not lamps.publish_alloy(GENERATION, {}).is_empty(), "stale generation")
	_check(lamps.bind_alloy(GENERATION).is_empty(), "rebind")
	_publish(lamps, true, [PROP_CALL])
	world.close()
	_check(lamps.closed and lamps.configurations.is_empty() and lamps._attached.is_empty()
		and lamps._pending_lights.is_empty() and lamps.calls.is_empty(), "area teardown")
	world.free()

func _missing_table() -> void:
	var lamps := Inputs.new()
	var world := _world(lamps, _catalog(false, true), true)
	_check(lamps.bind_alloy(GENERATION).is_empty(), "early bind")
	await _drain(lamps)
	_check(lamps.publish_alloy(GENERATION, {}).contains("lightcolor") and lamps.calls.is_empty(), "missing table")
	world.close()
	world.free()

func _ordinary() -> void:
	var catalog := _catalog(true)
	var lamps := Lights.new()
	var world := _world(lamps, catalog, false)
	_check(not lamps.bind_alloy(GENERATION).is_empty(), "Godot accepted native binding")
	await _drain(lamps)
	if _check(lamps.errors.is_empty() and lamps.instances.has(ID) and not lamps.bundle.is_empty(), "Godot FX " + str(lamps.errors)):
		var fixture = lamps.instances[ID]
		var lights := lamps._fixture_lights(fixture)
		_check(lights.size() == 1 and lights[0] is OmniLight3D and fixture.position == Vector3(8,2,-13)
			and lights[0].get_meta("native_model_light_properties").color == AREA_CALL[4], "area fixture")
		var row := _row(true)
		row.replicated.position = [8,13,2]
		lamps.receive([row])
		lamps._process(0)
		_check(fixture.anchor_node == null and not lamps.configurations[ID].dynamic, "Godot waiting")
		var stream := Objects.new()
		stream.admission_parent = world
		world.add_child(stream)
		world.desired[ID] = {"object":row}
		stream.configure(catalog, world.pool, [row], AREA, "")
		var until := Time.get_ticks_msec() + 15000
		while not stream.done and Time.get_ticks_msec() < until: await process_frame
		if _check(stream.instances.has(ID), "ordinary prop " + str(stream.stats.errors)):
			var instance = stream.instances[ID]
			world.instances[ID] = instance
			world.instance_ready.emit(ID, row, instance)
			lamps._process(0)
			_check(lamps.instances[ID] == fixture and fixture.anchor_node == instance.parts[0] and lamps.created == 1
				and lights[0].get_meta("native_model_light_properties").color == PROP_CALL[4], "Godot attachment")
			world.instances.erase(ID)
			world.instance_removed.emit(ID)
			_check(fixture.anchor_node == null, "Godot release")
		lamps.receive([_row(false)])
		lamps._process(0)
		_check(lamps.instances.is_empty() and lamps.removed == 1 and lamps.errors.is_empty(), "Godot retirement")
		stream.close()
		stream.free()
	world.close()
	world.free()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	await _native()
	await _missing_table()
	await _ordinary()
	await process_frame
	if not _failed: print("Alloy placeable light inputs verified")
	quit(1 if _failed else 0)
