extends "res://native_session_world.gd"

# Exercise the production workflow without starting a renderer or a connection.
const LevelCheck = preload("res://tools/alloy/level_class_check.gd")
const Creator = preload("res://systems/native_creation.gd")
const CreationUI = preload("res://systems/native_gameplay_ui.gd")
const Tail = preload("res://systems/native_creation_tail.gd")
const CreationPanel = preload("res://tools/alloy/cx_browser_dialog.gd")
const Order = preload("res://systems/native_data/modal_order.gd")
var _issues: Array[String] = []

func _initialize() -> void:
	_check_creator.call_deferred()

func _expect(ok: bool, message: String) -> void:
	if not ok: _issues.append(message)

func _visit_creator() -> void:
	var creator := Creator.new()
	gameplay_ui.creator = creator
	root.add_child(creator)
	creator.configure(gameplay_ui)
	creator.configure_source(gameplay_ui.text, catalog)
	var front = creator.source_frontend
	_expect("view" not in creator and "preview" not in creator and "source_fallback" not in creator
			and not creator.has_method("input") and not creator.has_method("_attach_creation_media"),
			"Legacy wizard attached")
	_expect("surface" not in front and "status_view" not in front and "summary_view" not in front.main,
			"Duplicate creation surface")
	creator.open(42)
	var scope := creator.summary_identity()
	_expect(creator.phase == "loading" and front.main.scope == scope, "Loading draft was not bound")
	creator.result({"operation":"native-creation-begin","connection":43,"draft":creator.draft_scope,"accepted":false})
	_expect(not creator.begin_refused, "Stale connection affected current draft")
	creator.result({"operation":"native-creation-begin","connection":42,"draft":creator.draft_scope,"accepted":false})
	_expect(creator.begin_refused and front.main.scope == scope, "Creation refusal lost its CX owner")
	creator.finish_view()
	_expect(creator.phase == "closed" and scope != creator.summary_identity(), "Draft did not retire")
	creator.open(42)
	creator.result({"operation":"native-creation-begin","connection":42,"draft":scope[1],"accepted":false})
	_expect(not creator.begin_refused and front.main.scope != scope, "Retired draft changed the new draft")
	var player := preload("res://systems/creation_audio.gd").new()
	creator.add_child(player)
	creator._attach_creation_voice(player)
	var tail := Tail.new()
	creator.tail = tail
	creator.add_child(tail)
	tail.configure(creator, gameplay_ui.text, catalog)
	tail.configure_information(gameplay_ui.text, catalog)
	var panels := [front.main, front.gender, front.portrait, front.race, front.race.subrace,
			front.class_chooser, front.alignment, front.attributes, front.packages, front.skills,
			front.feats, front.school, front.domains, front.spells, front.associate,
			tail.appearance, tail.information]
	for panel in panels:
		_expect(panel is CreationPanel and panel.is_inside_tree() and panel._renderer == _alloy_renderer,
				"Missing CX panel binding")
	for kind in ["Control","CanvasLayer","SubViewport","Light3D","Camera3D"]:
		_expect(creator.find_children("*", kind, true, false).is_empty(), "Godot creation node " + kind)
	creator.close()
	creator.close()
	for panel in panels:
		_expect(panel._closed and panel._renderer == null, "Panel retained its renderer")
	creator.free()
	gameplay_ui.creator = null
	for panel in panels: _expect(not is_instance_valid(panel), "Panel outlived the creator")

func _visit_level() -> void:
	# Capture requests locally. No connection or level mutations are needed to
	# exercise the production admission, modal leases and stale-reply guards.
	var desktop := preload("res://systems/native_game_desktop.gd").new()
	var request := preload("res://systems/server_level_up.gd").new()
	var level := preload("res://systems/native_level_up.gd").new()
	var sent: Array = []
	world = World.new()
	world.generation = 7
	world.area_id = 55
	world.controlled_id = 81
	desktop.generation = world.generation
	desktop.area_id = world.area_id
	desktop.actor_id = world.controlled_id
	desktop.objects[81] = {"id":81,"areaId":55,"objectType":5,"nativeLifetime":9,"clientKnownLifetime":3}
	gameplay_ui.desktop = desktop
	desktop.owner_ui = gameplay_ui
	desktop.level_owner = level
	desktop.level_up = request
	desktop.request.connect(func(message): sent.append(message))
	root.add_child(request)
	level.configure(desktop, request)
	request.request.connect(level.input)
	level.configure_source(gameplay_ui.text, catalog, "")
	var runtime = level.source_runtime
	var front = runtime.frontend
	_expect(LevelCheck._no_editor(level) and LevelCheck._bindings(front) and not level.has_method("source_fallback")
			and not runtime.has_signal("fallback_requested"), "Unexpected level editor or panel bindings")
	var panels := []
	for stage in ["class","attributes","skills","feats","spells","domains","school","associate","summary"]:
		var panel = front.ensure_pane(stage)
		panels.append(panel)
		_expect(panel is CreationPanel and panel.level_stage == stage and panel.get_parent() == front
				and panel._renderer == _alloy_renderer and panel.art_ready() and panel.role == LevelCheck.PAGES[stage], "Missing CX level panel " + stage)
		if stage in ["feats","spells","associate"]:
			_expect(panel.popup.modal_lease.order == gameplay_ui.modal_order, "Missing level child lease " + stage)
	for kind in ["Control","CanvasLayer","SubViewport"]:
		_expect(request.find_children("*", kind, true, false).is_empty(), "Godot level node " + kind)
	request.open()
	request.open()
	var first: Array = front.ticket.duplicate()
	var chooser = front.panes["class"]
	_expect(sent.size() == 1 and sent[0].operation == "begin" and front.alloy_dialog() == chooser
			and chooser.modal_lease.active, "Level request did not open a single class chooser")
	var old: Dictionary = sent[0].levelRequest
	chooser.finished.emit(false, -1, first)
	_expect(sent.size() == 2 and sent[1].operation == "cancel" and not request.wanted and not front.owns(first)
			and not chooser.modal_lease.active, "Level cancellation retained the class chooser")
	request.open()
	var current: Array = front.ticket.duplicate()
	chooser.finished.emit(false, -1, first)
	level.receive_result({"operation":"begin","levelRequest":old,"accepted":false,"text":"retired"})
	_expect(front.owns(current) and current != first and sent.size() == 3 and chooser.waiting_message != "retired",
			"Stale level request affected a new entry")
	level.receive_result({"operation":"begin","levelRequest":sent[2].levelRequest,"accepted":false,"text":"denied"})
	_expect(chooser.waiting_message == "denied" and front.alloy_dialog() == chooser, "Current refusal was lost")
	front.present_summary("Review", true, [7,55,81])
	var summary = front.panes.summary
	_expect(front.alloy_dialog() == summary and summary.modal_lease.active and not chooser.modal_lease.active,
			"CX review did not replace the chooser")
	desktop.objects[81].clientKnownLifetime = 4
	_expect(front.alloy_dialog() == null, "Level page survived actor replacement")
	level.observe_received()
	_expect(not request.wanted and not summary.modal_lease.active and not level.reply_scope.is_open(),
			"Actor replacement retained a level request")
	for panel in panels:
		_expect(LevelCheck._released(panel), "Level page retained input " + panel.level_stage)
		if "popup" in panel: _expect(LevelCheck._released(panel.popup), "Level child retained input " + panel.level_stage)
	level.close()
	level.close()
	for panel in panels: _expect(panel._closed and panel._renderer == null, "Level panel retained renderer")
	request.free()
	for panel in panels: _expect(not is_instance_valid(panel), "Level panel outlived the request")
	desktop.free()
	gameplay_ui.desktop = null
	world.free()
	world = null

func _check_creator() -> void:
	if DisplayServer.get_name() != "headless" or not catalog.mount_install(OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")):
		push_error("Expected headless installed catalog")
		quit(1)
		return
	catalog.build_resource_index()
	_alloy_renderer = preload("res://tools/alloy/live_world.gd").new()
	server_browser = Browser.new()
	render_menu = MainMenu.new()
	render_menu.pregame = preload("res://systems/native_pregame_menu.gd").new()
	gameplay_ui = CreationUI.new()
	gameplay_ui.alloy_party = true
	gameplay_ui.catalog = catalog
	gameplay_ui.assets = CreationUI.Assets.new()
	gameplay_ui.modal_order = Order.new()
	_visit_creator()
	_visit_level()
	gameplay_ui.assets.free()
	gameplay_ui.free()
	render_menu.pregame.free()
	render_menu.free()
	server_browser.free()
	_alloy_renderer.free()
	render_pool.clear()
	catalog = null
	for reason in _issues: push_error(reason)
	if _issues.is_empty(): print("Alloy bindings verified across 17 creation and 9 level-up panels, refusal, reopening and teardown")
	quit(0 if _issues.is_empty() else 1)

