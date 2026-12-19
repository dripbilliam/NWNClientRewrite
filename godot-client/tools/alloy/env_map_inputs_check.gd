extends "res://tools/alloy/tile_flames_check.gd"

# Real Chapter1 visits exercise repeated and changed SETs and full teardown.
# This check covers input and activation only, not residency or release.
var _observations := 0
var _unarmed := 0

func _exercise(stream: AreaStream, name: String, generation: int) -> bool:
	if not super._exercise(stream, name, generation): return false
	var tileset: Dictionary = stream.definition.tileset
	var expected := "tdc01__ref01" if name == DUNGEON else "tin01__ref01"
	var source: String = tileset.env_map
	if not _check(source.to_lower() == expected, "SET name %s supplied %s" % [name, source]): return false
	if not _check(stream.assets.catalog.has_resource(source.to_lower(),3) and stream.assets.catalog.has_resource(source.to_lower(),2033),
			"installed SET raster sources " + source): return false
	if not _check(not is_instance_valid(stream.get_parent().model_environment), "Godot environment owner"): return false
	var evidence: Dictionary = _stats()
	var state: String = evidence.environmentMap
	if state == "NONE (unarmed)": _unarmed += 1
	print("SET environment input ",generation," ",name," ",source," CX ",state)
	_observations += 1
	return true

func _initialize() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	if _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1","headless installed catalog required"):
		_run_flames(install)
	if not _failed and _check(_finished and _observations == 4,"environment input visits") \
			and _check(_unarmed == 0,"CX environment unarmed on %d area loads" % _unarmed):
		print("Alloy environment input activation verified")
	quit(1 if _failed else 0)
