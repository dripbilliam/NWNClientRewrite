extends "res://native_live_world.gd"

# Use the live receiver and terrain signal without entering a session.
var _owner := 8
var _errors: Array[String] = []
const AREA := 0x80000002

func native_text_connection() -> Variant:
	return _owner

func fail(reason: String) -> void:
	_errors.append(reason)

func _expect(ok: bool, reason: String) -> void:
	if not ok: _errors.append(reason)

func _change(g: int, edit: Dictionary, area: int = AREA, connection: int = _owner) -> void:
	var row := {"x":0, "y":0}
	row.merge(edit)
	receive({"kind":"raw-area-tile-lights", "generation":g, "areaId":area,
		"connection":connection, "tiles":[row]})

func _enter(g: int) -> void:
	if is_instance_valid(world): world.free()
	epoch = g
	world = World.new()
	world.generation = g
	world.area_id = AREA
	world.set_meta(&"alloy_world_output", true)
	world.terrain = World.Terrain.new()
	world.add_child(world.terrain)
	bind_area_tile_lights()

func _publish() -> Dictionary:
	var cell := {"main_lights":[0,0], "source_lights":[0,0],
		"fields":{"wire_fields":{"28":0,"29":0,"2a":0,"2b":0}}}
	world.terrain.definition = {"width":1,"height":1,"tiles":[cell]}
	world.terrain.definition_ready.emit(world.terrain.definition)
	return cell

func _initialize() -> void:
	_change(1, {"main1":25,"main2":17})
	_enter(1)
	_change(1, {"source1":5,"source2":6})
	_expect(pending_area_tile_lights.size() == 2, "pending grid")
	var first := _publish()
	_expect(first.main_lights == [25,17] and first.source_lights == [5,6], "release in order")
	_change(1, {"main1":1,"main2":2}, AREA+1)
	_change(1, {"main1":2,"main2":3}, AREA, _owner-1)
	_expect(first.main_lights == [25,17] and pending_area_tile_lights.is_empty(), "wrong scope")
	_change(1, {"main1":4,"main2":17})
	_expect(first.fields.wire_fields["28"] == 4 and first.source_lights == [5,6], "live update")
	_change(2, {"main1":27,"main2":4})
	world.retiring = true
	_change(1, {"main1":8,"main2":9})
	_expect(first.main_lights == [4,17], "retired grid")
	_enter(2)
	var second := _publish()
	_change(1, {"main1":9,"main2":9})
	_expect(second.main_lights == [27,4] and pending_area_tile_lights.is_empty(), "travel")
	_change(3, {"main1":17,"main2":25})
	_owner += 1
	_enter(3)
	var third := _publish()
	_expect(third.main_lights == [0,0] and pending_area_tile_lights.is_empty(), "reused area on rejoin")
	_change(3, {"main1":4,"main2":27})
	_expect(third.main_lights == [4,27], "new connection")
	world.free()
	for reason in _errors: push_error(reason)
	if _errors.is_empty(): print("Alloy tile light scope verified")
	quit(0 if _errors.is_empty() else 1)
