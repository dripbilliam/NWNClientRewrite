extends SceneTree

# Exercise the actual desktop and cursor with installed spell data. No cast,
# camera setup, engine window or rendering is needed for these input checks.
const Gameplay := preload("res://systems/native_gameplay_ui.gd")
const Desktop := preload("res://systems/native_game_desktop.gd")
const Cursor := preload("res://systems/native_mouse_cursor.gd")
const Modal := preload("res://systems/native_data/modal_order.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const TwoDA := preload("res://systems/native_data/two_da.gd")
const Target := preload("res://systems/native_data/spell_target_input.gd")
const ID := 751
const AREA := 37
const SPELL := 58
const HIT := {"id":-1, "position":Vector3(11.0, 0.5, -6.0)}

var ui := Gameplay.new()
var desktop := Desktop.new()
var pointer := Cursor.new()
var failed := false

func _check(condition: bool, stage: String) -> bool:
	if not condition:
		push_error("Target preview " + stage)
		failed = true
	return condition

func _aim() -> void:
	pointer.present_target_preview(desktop, HIT, desktop.target_cursor(-1, true))

func _begin() -> bool:
	desktop.begin_target({"type":2, "intParam":SPELL}, true)
	if not _check(ui.modal_order.has_pointer_owner(desktop) and desktop.target_preview_scope_current()
			and Target.has_activation(desktop.get_instance_id()), "caster admission"): return false
	_aim()
	return _check(Target.current.get("enabled", false) and Target.current.type == 2
			and Target.current.spellId == SPELL and Target.current.point == Vector3(11, 6, 0.5),
			"installed ground spell " + str(Target.current))

func _run() -> bool:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var catalog := Catalog.new()
	if not _check(DisplayServer.get_name() == "headless" and not install.is_empty()
			and catalog.mount_install(install), "catalog " + catalog.failure): return false
	catalog.build_resource_index()
	for name in ["spells", "ranges"]:
		var table := TwoDA.new().parse(catalog.get_resource(name, 2017).get_string_from_ascii())
		if not _check(not table.get("orderedRows", []).is_empty(), name + ".2da"): return false
		ui.text.publish_table(name, table)
	if not _check(ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")), ui.text.base.failure): return false
	ui.alloy_party = true
	ui.modal_order = Modal.new()
	desktop.owner_ui = ui
	desktop.rules.text = ui.text
	pointer.focused = true
	pointer.target_preview_owner = desktop.get_instance_id()
	var source := {"id":ID, "areaId":AREA, "objectType":5, "clientKnownLifetime":1, "nativeLifetime":1}
	Target.reset()
	desktop.set_world(1, AREA, ID, {ID:source}, {})
	if not _begin(): return false
	if not _check(not desktop.target_notice.is_empty() and "target_prompt" not in desktop, "target notice owner"): return false
	if not _check(not Target.current.has("player") and not pointer.has_method("publish_software")
			and "software_pointer" not in pointer and "textures" not in pointer,
			"Godot cursor or player lookup active"): return false
	var input_script: Script = Target
	for method: Dictionary in input_script.get_script_method_list():
		if not _check(method.name not in [&"code", &"load_profile", &"ensure", &"use_alloy"],
				"Godot target shader entry " + str(method.name)): return false
	var previous := Target.current
	var stale := source.duplicate()
	stale.clientKnownLifetime += 1
	if not _check(desktop.target_preview_scope_current(source) and not desktop.target_preview_scope_current(stale),
			"world caster disclosure mismatch"): return false
	Target.set_hover(2, Vector3.ZERO, ui.get_instance_id())
	if not _check(Target.current == previous, "foreign owner moved the point"): return false
	pointer.set_publishing(false)
	if not _check(not Target.current.enabled and Target.has_activation(desktop.get_instance_id()),
			"unpublished cursor"): return false
	pointer.set_publishing(true)
	_aim()
	if not _check(Target.current == previous, "reactivation"): return false
	source = source.duplicate(true)
	source.appearance = {"appearance":1}
	desktop.set_world(1, AREA, ID, {ID:source}, {})
	if not _check(desktop.target_preview_scope_current() and Target.current == previous,
			"same disclosure lost the preview"): return false
	for key in ["clientKnownLifetime", "nativeLifetime", "replicationRemoved"]:
		source[key] = true if key == "replicationRemoved" else 2
		if not _check(not desktop.target_preview_scope_current(), "accepted changed " + key): return false
		desktop.set_world(1, AREA, ID, {ID:source}, {})
		_aim()
		if not _check(not Target.current.enabled and not Target.has_activation(desktop.get_instance_id())
				and ui.modal_order.has_pointer_owner(desktop) and not desktop.target.is_empty(),
				"retired activation or gameplay capture " + key): return false
		source.erase("replicationRemoved")
		desktop.set_world(1, AREA, ID, {ID:source}, {})
		_aim()
		if not _check(not Target.current.enabled, "stale reactivation " + key): return false
		desktop.cancel_target()
		if not _begin(): return false
	desktop.set_world(2, AREA, ID, {ID:source}, {})
	return _check(not Target.current.enabled and not Target.has_activation(desktop.get_instance_id())
			and not ui.modal_order.has_pointer_capture() and desktop.target.is_empty() and desktop.target_notice.is_empty(), "generation retirement")

func _initialize() -> void:
	var passed := _run()
	pointer.close()
	desktop.close()
	ui.text.base.close()
	pointer.free()
	desktop.free()
	ui.free()
	if passed and not failed: print("Target preview inputs verified for Alloy")
	quit(0 if passed and not failed else 1)
