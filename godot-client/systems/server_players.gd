extends "res://systems/draggable_panel.gd"

signal opened
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

var alloy_inputs: Control
var players_lifetime := 0
var wanted := false
var view_id := -1
var rows: Array = []
var native_skin

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure_placement("Players · PvP Attitude", "players", Vector2(180, 120), storage)
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	alloy_inputs = Control.new()
	alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(alloy_inputs)
	close_button = HudButton.new()
	close_button.pressed.connect(request_window_close)
	alloy_inputs.add_child(close_button)
	close_requested.connect(close_players)
	reset()

func reset() -> void:
	players_lifetime += 1
	if is_instance_valid(native_skin): native_skin.reset_view()
	wanted = false
	view_id = -1
	rows.clear()
	hide()

func open() -> void:
	if not wanted: players_lifetime += 1
	wanted = true
	opened.emit()

func close_players() -> void:
	wanted = false
	native_skin.release_players()
	view_id = -1
	rows.clear()
	hide()
