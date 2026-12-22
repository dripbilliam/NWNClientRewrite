extends SceneTree

# Exercise the actual desktop and cursor with installed spell data. No cast,
# camera setup, engine window or rendering is needed for these input checks.
const Gameplay := preload("res://systems/native_gameplay_ui.gd")
const Desktop := preload("res://systems/native_game_desktop.gd")
const Cursor := preload("res://systems/native_mouse_cursor.gd")
const Modal := preload("res://systems/native_data/modal_order.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const TwoDA := preload("res://systems/native_data/two_da.gd")
const Target := preload("res://systems/native_render/native_target_preview_shader.gd")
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
	ui.alloy_party = not OS.get_cmdline_user_args().has("--godot-control")
	ui.modal_order = Modal.new()
	desktop.owner_ui = ui
	desktop.rules.text = ui.text
	if not ui.alloy_party:
		desktop.target_prompt = Label.new()
		desktop.add_child(desktop.target_prompt)
	pointer.focused = true
	pointer.target_preview_owner = desktop.get_instance_id()
	var source := {"id":ID, "areaId":AREA, "objectType":5, "clientKnownLifetime":1, "nativeLifetime":1}
	if ui.alloy_party:
		Target.use_alloy()
	else:
		if not _check(Target.load_profile(catalog), str(Target.source_profile)): return false
		source.replicated = {"position":[4, 8, 0]}
	desktop.set_world(1, AREA, ID, {ID:source}, {})
	if not _begin(): return false
	if not _check(not desktop.target_notice.is_empty() and (desktop.target_prompt == null if ui.alloy_party else
			desktop.target_prompt.visible and desktop.target_prompt.text == desktop.target_notice), "target notice owner"): return false
	if not ui.alloy_party:
		if not _check(Target.current.get("player") == Vector3(4, 8, 0), "Godot player origin"): return false
		desktop.cancel_target()
		return _check(Target.loaded() and Target.registered and not Target.current.enabled and not desktop.target_prompt.visible and desktop.target_notice.is_empty(), "Godot profile or cancellation")
	if not _check(not Target.loaded() and not Target.registered and not Target.current.has("player"),
			"Godot shader or player lookup active"): return false
	var previous := Target.current
	var stale := source.duplicate()
	stale.clientKnownLifetime += 1
	if not _check(desktop.target_preview_scope_current(source) and not desktop.target_preview_scope_current(stale),
			"world caster disclosure mismatch"): return false
	Target.set_alloy_hover(2, Vector3.ZERO, ui.get_instance_id())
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
	if passed and not failed: print("Target preview inputs verified for ", "Alloy" if Target.alloy_output else "Godot")
	quit(0 if passed and not failed else 1)
