extends SceneTree

# Exercise the spellbook and the NUI pointer route together. Refuse the
# target owner before the test would need a live server spell session.
const Book = preload("res://tools/alloy/cx_spellbook.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")

class ProbeNui:
	extends "res://tools/alloy/cx_nui.gd"
	var hit := false
	func _pointer(pixel: Vector2i, button: int, down: bool, scroll := 0) -> bool:
		_ui.trace.append(["nui", pixel, button, down, scroll, hit])
		return hit

class Owner:
	extends Node
	var closed := false
	var presentation_enabled := true
	var playing_options_active := false
	var gui_suspended := false
	var modal := false
	var trace := []
	var native_connection_query: Callable
	var nui
	var chat
	var mouse_cursor
	var modal_order
	var alloy_interact
	var generation := 19
	var controlled_id := 83
	var actor_id := 83
	var source := {"id":83, "nativeLifetime":1, "clientKnownLifetime":2}
	var owner_ui
	var quickbar_frame
	var cx_bar
	var alloy_pick: Callable
	func actor() -> Dictionary: return source
	func has_live_top() -> bool: return modal
	func alloy_keyboard_mode(_viewport: Viewport) -> bool:
		trace.append("keyboard")
		return false
	func sync_target_owner() -> String:
		trace.append("owner")
		return "intentional target refusal"
	func pick(point: Vector2) -> int:
		trace.append(["pick", point])
		return 7
	func connection() -> int: return 17

class Device:
	extends RefCounted
	var _device_connection := 17
	var _presenting := false
	var _main_presenting := false

var _alloy_renderer := Device.new()
var _bad := 0
var _checks := 0

func _initialize() -> void:
	call_deferred("_run")

func _expect(result: Variant, trace: Array, wanted: Array, label: String) -> void:
	_checks += 1
	if result != "intentional target refusal" or trace != wanted:
		_bad += 1
		printerr("SPELL_NUI ", label, " result=", result, " trace=", trace, " expected=", wanted)
	trace.clear()

func _run() -> void:
	var ui := Owner.new()
	root.add_child(ui)
	ui.owner_ui = ui
	ui.modal_order = ui
	ui.alloy_interact = ui
	ui.quickbar_frame = ui
	ui.alloy_pick = ui.pick
	ui.native_connection_query = ui.connection
	ui.chat = Chat.new()
	ui.add_child(ui.chat)
	ui.chat.setup(ui)
	var nui := ProbeNui.new()
	ui.nui = nui
	ui.add_child(nui)
	nui._ui = ui
	nui._admitted = true
	nui._connection = 17
	nui._can_send = true
	nui._received = 1
	var book := Book.new()
	ui.add_child(book)
	book.setup(ui)
	book.view = 31
	book.generation = ui.generation
	book.installed = true
	book._player = ui.controlled_id
	book._lifetime = Lifetime.token(ui.source)
	var point := Vector2(17.625, 12.125)
	var pixel := Vector2i((book.get_viewport().get_final_transform() * point).floor())
	var tail := ["owner"]
	if ClassDB.class_has_method(&"NwnAlloy", &"cx_spell_catalog"): tail.push_front("keyboard")
	for hit in [false, true]:
		nui.hit = hit
		_expect(book._state(point), ui.trace, [["nui", pixel, -1, false, 0, hit]] + tail, "closed %s" % hit)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = point
	_expect(book.pointer_state(release, true), ui.trace, [["pick", point], ["nui", pixel, -1, false, 0, true]] + tail, "release")
	ui.modal = true
	_expect(book._state(point), ui.trace, tail, "modal")
	ui.modal = false
	_alloy_renderer._presenting = true
	_expect(book._state(point), ui.trace, tail, "inside draw")
	_alloy_renderer._presenting = false
	nui._connection = 18
	_expect(book._state(point), ui.trace, tail, "other connection")
	nui._connection = 17
	ui.nui = null
	_expect(book._state(point), ui.trace, tail, "no NUI")
	ui.nui = nui
	ui.source.clientKnownLifetime = 3
	_checks += 1
	if book.pointer_state(release, false) != 0 or not ui.trace.is_empty():
		_bad += 1
		printerr("SPELL_NUI stale disclosure was used")
	book.view = 0
	book.installed = false
	ui.free()
	print("SPELL_NUI checks=", _checks, " failures=", _bad)
	quit(0 if _bad == 0 else 1)
