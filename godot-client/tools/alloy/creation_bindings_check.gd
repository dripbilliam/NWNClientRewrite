extends "res://native_session_world.gd"

# Exercise the production workflow without starting a renderer or a connection.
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
	gameplay_ui.assets.free()
	gameplay_ui.free()
	render_menu.pregame.free()
	render_menu.free()
	server_browser.free()
	_alloy_renderer.free()
	render_pool.clear()
	catalog = null
	for reason in _issues: push_error(reason)
	if _issues.is_empty(): print("Alloy creation bindings verified across 17 panels, refusal, reopening and teardown")
	quit(0 if _issues.is_empty() else 1)

