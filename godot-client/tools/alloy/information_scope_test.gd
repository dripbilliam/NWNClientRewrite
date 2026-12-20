extends SceneTree
## Deterministic record lifetime regressions. The isolated DensePerf visit
## separately drives real CX controls, model loads, picks and teardown.
var failures: Array[String] = []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var ui = preload("res://systems/native_gameplay_ui.gd").new()
	var desktop = preload("res://systems/native_game_desktop.gd").new()
	var dialogs = preload("res://systems/native_quickbar_context.gd").new()
	var panel = preload("res://tools/alloy/cx_examine_panel.gd").new()
	var skin = preload("res://tools/alloy/cx_examine.gd").new()
	root.add_child(panel)
	panel.setup("")
	desktop.owner_ui = ui
	ui.desktop = desktop
	ui.examine = panel
	ui.alloy_party = true
	desktop.shortcut_dialogs = dialogs
	dialogs.desktop = desktop
	panel.native_skin = skin
	skin.panel = panel
	skin.owner_ui = ui
	desktop.rules.text = ui.text
	desktop.shortcut_rules.rules = desktop.rules
	ui.text.overrides = {4850:"Stealth",40067:"First",4851:"Stop",100:"Light",101:"Description"}
	ui.text.tables.spells = {"orderedRows":[{"Name":100,"SpellDesc":101,"IconResRef":"is_light"}]}
	ui.generation = 3
	ui.area_id = 7
	ui.controlled_id = 99
	desktop.generation = ui.generation
	desktop.area_id = ui.area_id
	desktop.actor_id = ui.controlled_id
	var actor := {"id":99,"areaId":7,"objectType":5,"nativeLifetime":2,"clientKnownLifetime":4}
	var mode := {"type":10,"intParam":1}
	desktop.objects[99] = actor
	desktop.quick_bindings = [mode]
	desktop.state.quickbar = [mode]
	var scope := {"actor":99,"generation":3,"area":7,"index":0,"binding":mode,"actionActor":desktop.world_action_target(99)}
	var info: Dictionary = desktop.shortcut_rules.information(mode)
	var original: Dictionary = scope.duplicate(true)
	dialogs.examine(original, info)
	original.clear()
	check(panel.state.get("shortcut") == scope and panel.current_information(), "Menu cleanup retired its disclosure")
	var first: int = panel.view_id
	ui.text.overrides[40067] = "Second"
	ui.text.mark_changed()
	check(not panel.current_information(), "Old language accepted input")
	panel.refresh_information()
	check(panel.view_id > first and panel.state.get("cx_body") == "Second", "Language change did not replace the document")
	desktop.state.quickbar = [{"type":0}]
	check(not desktop.shortcut_scope_valid(scope), "Earlier binding accepted after new header")
	panel.refresh_information()
	check(panel.state.is_empty(), "Information survived a withdrawn binding")
	desktop.state.quickbar = [mode]
	for key in ["nativeLifetime","clientKnownLifetime","destroyed","replicationRemoved","areaId"]:
		dialogs.examine(scope, info)
		check(panel.admission_pending, "Missing admission before " + key)
		desktop.objects[99] = actor.duplicate()
		desktop.objects[99][key] = true if key in ["destroyed","replicationRemoved"] else 8
		ui.text.mark_changed()
		check(not desktop.shortcut_scope_valid(scope), "Old shortcut accepted on " + key)
		panel.refresh_information()
		check(panel.state.is_empty() and not panel.admission_pending, "Language change resurrected " + key)
		desktop.objects[99] = actor
	for form in ["shortcut","spell"]:
		if form == "shortcut": dialogs.examine(scope, info)
		else: panel.present_spell(0)
		check(panel.admission_pending, "Missing " + form)
		ui.begin_examine_request(0)
		check(panel.state.is_empty(), "Object number shadowed by " + form)
	panel.present_spell(0)
	desktop.objects.erase(99)
	panel.refresh_information()
	check(panel.state.is_empty(), "Spell page retained after actor removal")
	desktop.objects[99] = actor
	panel.present_spell(0)
	desktop.objects[99] = actor.duplicate()
	desktop.objects[99].clientKnownLifetime += 1
	ui.text.mark_changed()
	panel.refresh_information()
	check(panel.state.is_empty(), "Spell page survived same-ID replacement")
	panel.free()
	skin.free()
	dialogs.free()
	desktop.free()
	ui.free()
	print(JSON.stringify({"success":failures.is_empty(), "checks":checks, "failures":failures}))
	quit(0 if failures.is_empty() else 1)
