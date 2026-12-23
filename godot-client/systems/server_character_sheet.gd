extends "res://systems/draggable_panel.gd"

signal request(message: Dictionary)
signal level_requested
const HudButton = preload("res://tools/alloy/cx_hud_strip.gd").HudButton

var wanted := false
var view_id := -1
var page := 0
var state: Dictionary = {}
var tabs: Array = []
var entry_nodes: Dictionary = {}
var entry_data: Dictionary = {}
var selected: Dictionary = {}
var scrolls: Dictionary = {}
var level_button: BaseButton
var native_skin
var alloy_inputs: Control

func setup(storage: String = "user://native-menu-layout.cfg") -> void:
	configure_placement("Character Record", "character-sheet", Vector2(110, 80), storage)
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	alloy_inputs = Control.new()
	alloy_inputs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(alloy_inputs)
	close_button = HudButton.new()
	close_button.pressed.connect(request_window_close)
	alloy_inputs.add_child(close_button)
	for index in 3:
		var button := HudButton.new()
		button.pressed.connect(_choose.bind(index))
		alloy_inputs.add_child(button)
		tabs.append(button)
	level_button = HudButton.new()
	level_button.pressed.connect(level_requested.emit)
	alloy_inputs.add_child(level_button)
	level_button.hide()
	close_requested.connect(close_sheet)
	reset()

func _choose(index: int) -> void:
	if wanted and view_id >= 0:
		request.emit({"kind":"sheet-page", "viewId":view_id, "page":index})

func reset() -> void:
	_retire_view()
	page = 0
	selected.clear()
	scrolls.clear()

func _retire_view() -> void:
	if is_instance_valid(native_skin): native_skin.alloy_header.cancel_input()
	wanted = false
	view_id = -1
	if is_instance_valid(level_button): level_button.hide()
	state.clear()
	entry_nodes.clear()
	entry_data.clear()
	hide()

func open() -> void:
	wanted = true
	present_if_ready()
	request.emit({"kind":"sheet-open", "page":page})

func present_if_ready() -> void:
	if not wanted or not is_instance_valid(native_skin) or not native_skin.display_ready():
		hide()
		return
	show()
	move_to_front()

func close_sheet() -> void:
	if is_instance_valid(native_skin): native_skin.alloy_header.cancel_input()
	wanted = false
	hide()
	request.emit({"kind":"sheet-close"})

func receive(message: Dictionary) -> void:
	match message.kind:
		"sheet-closed":
			_retire_view()
		"sheet-view":
			if not wanted: return
			if not state.is_empty() and state.model.identity != message.model.identity:
				# The header survives a subject change. A held press belongs to the old record.
				native_skin.alloy_header.cancel_input()
				selected.clear()
				scrolls.clear()
			state = message.duplicate(true)
			view_id = int(message.viewId)
			page = int(message.page)
		"sheet-description":
			if not wanted or int(message.get("viewId", -1)) != view_id or int(message.get("page", -1)) != page: return
			var id := int(message.get("entryId", -1))
			if not entry_data.has(id) or not native_skin.alloy_header.current_record(view_id): return
			entry_data[id].description = message.description
			if int(selected.get(str(page), -1)) == int(entry_data[id].id):
				native_skin.alloy_header.publish_description(entry_data[id], true)

func value(raw: Variant) -> String:
	return preload("res://systems/native_data/game_numbers.gd").text(raw)

# Called once CX has opened the corresponding record and retired its previous rows.
func render() -> void:
	entry_nodes.clear()
	entry_data.clear()
	if not is_instance_valid(native_skin) or not native_skin.layout_ready or not native_skin.alloy_header.current_record(view_id):
		hide()
		return
	for row in state.get("entries", []): entry_data[int(row.entryId)] = row
	native_skin.render()
	_clamp()
	present_if_ready()

func inspect_entry(id: int) -> void:
	if not wanted or not entry_data.has(id) or not native_skin.alloy_header.current_record(view_id): return
	select_entry(id, true)
	request.emit({"kind":"sheet-select", "viewId":view_id, "page":page, "entryId":id})

func select_entry(id: int, inspect := false) -> void:
	if not wanted or not entry_data.has(id) or not native_skin.alloy_header.current_record(view_id): return
	var row: Dictionary = entry_data[id]
	selected[str(page)] = int(row.id)
	# A click refreshes TLK data through inspect_sheet_entry. Restoring the
	# selection uses the current server data without another skill request.
	if not inspect: native_skin.alloy_header.publish_description(row, false)

func can_drag(data: Dictionary) -> bool:
	if not wanted or view_id < 0 or int(data.get("viewId", -1)) != view_id or not is_instance_valid(native_skin) \
			or not native_skin.alloy_header.current_record(view_id): return false
	var row: Dictionary = entry_data.get(int(data.get("entryId", -1)), {})
	return row.get("canDrag", false)
