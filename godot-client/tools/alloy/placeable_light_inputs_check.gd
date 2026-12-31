extends SceneTree

const Lights := preload("res://systems/native_render/placeable_lights.gd")
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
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
	var error := ""

	func _publish_lamp(id: int, attached: bool, point: Vector3, color: Array) -> String:
		calls.append(["light", id, attached, point, color])
		return error

	func _unpublish_lamp(id: int) -> String:
		calls.append(["unlight", id])
		return error

var _failed := false

func _check(ok: bool, message: String) -> bool:
	if not ok:
		_failed = true
		push_error("Alloy placeable light inputs failed — " + message)
	return ok

func _catalog(missing := false) -> Catalog:
	var catalog := Catalog.new()
	var entries := {"placeables:2017":{"identity":"objects", "bytes":PLACEABLES.to_ascii_buffer()}}
	if not missing: entries["lightcolor:2017"] = {"identity":"colour", "bytes":COLOURS.to_ascii_buffer()}
	catalog.install_development_entries(entries)
	return catalog

func _row(on: bool, appearance := 1) -> Dictionary:
	return {"id":ID,"areaId":AREA,"objectType":9,"replicated":{"lightOn":on,"appearance":appearance}}

func _world(lamps: Lights, catalog: Catalog) -> World:
	var world := World.new()
	world.area_id = AREA
	world.generation = GENERATION
	world.set_meta(&"alloy_world_output", true)
	root.add_child(world)
	world.set_process(false)
	world.placeable_lights = lamps
	world.add_child(lamps)
	lamps.configure(world, catalog, "", [RECORD])
	var requested := lamps.requests.values()
	_check(requested.size() == 2 and requested.has("placeables") and requested.has("lightcolor"),
		"only the two gameplay tables may be requested")
	for method in ["anchor","install_light","apply","erase","set_focused_fixture","_fixture_lights","instance_ready","instance_removed"]:
		_check(not lamps.has_method(method), "retained Godot fixture operation " + method)
	for field in ["pool","bundle","instances","failed","focused_fixture","created","removed"]:
		_check(field not in lamps, "retained Godot fixture state " + field)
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
	_check(lamps.find_children("*", "Node3D", true, false).is_empty(), "Godot light or anchor created")

func _native() -> void:
	var lamps := Inputs.new()
	var world := _world(lamps, _catalog())
	await _drain(lamps)
	_check(lamps.errors.is_empty() and lamps.configurations.has(ID), "area plans before binding " + str(lamps.errors))
	world.remove_meta(&"alloy_world_output")
	_check(not lamps.bind_alloy(GENERATION).is_empty(), "bound outside Alloy")
	world.set_meta(&"alloy_world_output", true)
	_check(not lamps.bind_alloy(GENERATION - 1).is_empty() and lamps.bind_alloy(GENERATION).is_empty()
		and not lamps.bind_alloy(GENERATION).is_empty(), "generation ownership")
	_check(not lamps.publish_alloy(GENERATION - 1, {}).is_empty(), "stale publish")
	_publish(lamps, false, [AREA_CALL])
	var fixed_inputs := lamps.snapshot()
	_check(fixed_inputs.count == 1 and fixed_inputs.alloy_lamps == 1 and fixed_inputs.lights[0].id == ID
		and not fixed_inputs.lights[0].dynamic and fixed_inputs.lights[0].position == RECORD.position
		and fixed_inputs.lights[0].colour_row == 0 and fixed_inputs.lights[0].color == AREA_CALL[4], "fixed lamp facts")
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
	var changed := lamps.snapshot()
	_check(lamps._attached.get(ID) == false and changed.alloy_lamps == 1 and changed.count == 1
		and changed.lights[0].dynamic and not changed.lights[0].has("position")
		and changed.lights[0].color == PROP_CALL[4], "new owner pending while area lamp remains")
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

func _shared() -> void:
	var lamps := Inputs.new()
	var world := _world(lamps, _catalog())
	await _drain(lamps)
	_check(lamps.bind_alloy(GENERATION).is_empty(), "shared lamp binding")
	var second := {"id":ID+1, "appearance":65536, "position":[0,0,0]}
	lamps.receive_area([RECORD, second, {"id":ID+2, "appearance":2, "position":[0,0,0]}])
	_publish(lamps, false, [AREA_CALL, ["light",ID+1,false,Vector3(1,2,3),AREA_CALL[4]]])
	var first: Dictionary = lamps.configurations[ID]
	var other: Dictionary = lamps.configurations[ID+1]
	_check(not is_same(first.color, other.color) and not is_same(first.offset, other.offset)
		and not lamps.configurations.has(ID+2), "shared appearance leaked mutable lamp data or missing row")
	var fixed := {"id":ID+1, "areaId":AREA, "objectType":9, "lightState":second, "replicated":{"lightOn":true}}
	lamps.receive([fixed])
	_publish(lamps, false, [])
	second.position[0] = 7
	lamps.receive([fixed])
	_publish(lamps, false, [["light",ID+1,false,Vector3(8,2,3),AREA_CALL[4]]])
	# Updating either table must also invalidate a previous missing definition.
	var colors: Dictionary = lamps.tables.lightcolor.duplicate(true)
	colors.orderedRows[0].RED = "0.875"
	lamps.requests[501] = "lightcolor"
	lamps.prepared(501, {"value":colors})
	var rgb := [0.875,0.5,1.0]
	_publish(lamps, false, [["light",ID,false,Vector3(9,15,5),rgb], ["light",ID+1,false,Vector3(8,2,3),rgb]])
	var places: Dictionary = lamps.tables.placeables.duplicate(true)
	places.orderedRows[2].LightColor = "0"
	lamps.requests[502] = "placeables"
	lamps.prepared(502, {"value":places})
	_publish(lamps, false, [["light",ID+2,false,Vector3.ZERO,rgb]])
	# A live switch cannot mutate the stored area position. Removing the
	# switch reveals the original point until the next area packet arrives.
	lamps.receive([], [ID+1])
	_publish(lamps, false, [["light",ID+1,false,Vector3(1,2,3),rgb]])
	lamps.receive_area([RECORD, second])
	_publish(lamps, false, [["unlight",ID+2], ["light",ID+1,false,Vector3(8,2,3),rgb]])
	world.close()
	world.free()

func _missing_table() -> void:
	var lamps := Inputs.new()
	var world := _world(lamps, _catalog(true))
	_check(lamps.bind_alloy(GENERATION).is_empty(), "early bind")
	await _drain(lamps)
	_check(lamps.publish_alloy(GENERATION, {}).contains("lightcolor") and lamps.calls.is_empty(), "missing table")
	world.close()
	world.free()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	await _native()
	await _shared()
	await _missing_table()
	await process_frame
	if not _failed: print("Alloy placeable light inputs verified")
	quit(1 if _failed else 0)
