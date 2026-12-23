extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

var alloy_inputs: Control
var wanted := false
var journal_lifetime := 0
var view_id := -1
var page := 0
var tabs: Array = []
var state: Dictionary = {}
var positions: Dictionary = {}
var native_skin

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure_placement("Journal", "journal", Vector2(250, 100), storage)
	# The inherited placement container must not paint over the CX window.
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	alloy_inputs = Control.new()
	alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(alloy_inputs)
	close_button = HudButton.new()
	close_button.pressed.connect(request_window_close)
	alloy_inputs.add_child(close_button)
	for index in 4:
		var button := HudButton.new()
		button.pressed.connect(choose.bind(index))
		alloy_inputs.add_child(button)
		tabs.append(button)
	set_meta("native_window_extras", [weakref(tabs[3])])
	close_requested.connect(close_journal)
	reset()

func reset() -> void:
	if is_instance_valid(native_skin): native_skin.reset_view()
	journal_lifetime += 1
	wanted = false
	view_id = -1
	page = 0
	state.clear()
	positions.clear()
	hide()

func open() -> void:
	if wanted:
		present_if_ready()
		return
	journal_lifetime += 1
	wanted = true
	request.emit({"kind":"journal-open", "page":page, "journalLifetime":journal_lifetime})

func present_if_ready() -> void:
	if not wanted or not is_instance_valid(native_skin) or not native_skin.display_ready() \
			or not native_skin.alloy_header.current_record(view_id):
		hide()
		return
	show()
	move_to_front()

func close_journal() -> void:
	var was_wanted := wanted
	if is_instance_valid(native_skin): native_skin.reset_view()
	wanted = false
	hide()
	if was_wanted: request.emit({"kind":"journal-close", "journalLifetime":journal_lifetime})

func choose(index: int) -> void:
	if wanted and view_id >= 0 and index >= 0 and index < tabs.size() and index != page:
		request.emit({"kind":"journal-page", "viewId":view_id, "page":index})

func receive(message: Dictionary) -> void:
	if message.kind == "journal-closed":
		reset()
		return
	if not wanted or message.kind != "journal-view": return
	page = int(message.page)
	view_id = int(message.viewId)
	state = message.duplicate(true)
	native_skin.begin_alloy_page()
