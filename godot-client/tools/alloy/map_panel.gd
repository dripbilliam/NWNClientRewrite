extends RefCounted

const BACKEND := &"NwnAlloy"
const Plan = preload("res://systems/native_data/area_map_layout.gd")
const MapFrame = preload("res://systems/native_map_frame.gd")
const Panbar = preload("res://systems/native_map_panbar.gd")

# Keep the map's drag/drop and keyboard actions. Only the CX view can
# identify the button under the pointer, including its close control.
class MapButton extends MapFrame.PinSource:
	var model: String

	func native_tooltip_content() -> Dictionary:
		return preload("res://systems/native_item_tooltip.gd").label_content(self)

	func _get_tooltip(_point: Vector2) -> String:
		return ""

	func _has_point(local: Vector2) -> bool:
		var skin = owner_ref.get_ref()
		if not is_instance_valid(skin) or not is_visible_in_tree() or not skin.layout_ready \
				or not skin.alloy_pick.is_valid() or skin.alloy_view != skin.panel.view_id:
			return false
		return skin.alloy_pick.call(get_global_transform_with_canvas() * local) == model

	func _get_drag_data(_at: Vector2) -> Variant:
		return null

class PinButton extends MapButton:
	var pointer := Vector2.INF
	var _payload: Dictionary = {}
	var drag_shown := false

	func _input(event: InputEvent) -> void:
		# Use the event's viewport coordinates even when the OS cursor hasn't moved.
		if event is InputEventMouse and is_visible_in_tree(): pointer = event.position

	func _get_drag_data(_at: Vector2) -> Variant:
		var data: Variant = pin_drag_data()
		if data == null or not owner_ref.get_ref().valid_drag(data): return null
		_payload = data
		return data

	func _owns_drag(window: Viewport) -> bool:
		return not _payload.is_empty() and window.gui_is_dragging() and is_same(window.gui_get_drag_data(), _payload)

	func cancel_pin_drag() -> void:
		if is_inside_tree() and _owns_drag(get_viewport()): get_viewport().gui_cancel_drag()
		_payload = {}

	func _notification(what: int) -> void:
		if what == NOTIFICATION_DRAG_END:
			_payload = {}
		elif what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_EXIT_TREE]:
			cancel_pin_drag()

	func sync_drag(generation: int, view: int, retiring := false) -> String:
		var window := get_viewport()
		var active := _owns_drag(window)
		if active and (retiring or not is_visible_in_tree() or not owner_ref.get_ref().valid_drag(_payload)):
			cancel_pin_drag()
			active = false
		var region := window.get_visible_rect()
		var visible_drag := active and region.has_point(pointer)
		if not visible_drag and not drag_shown: return ""
		var at := Vector2i(pointer) if visible_drag else Vector2i.ZERO
		var extent := Vector2i(region.size) if visible_drag else Vector2i.ZERO
		var error: String = ClassDB.class_call_static(BACKEND, &"map_drag", generation, view,
				at.x, at.y, extent.x, extent.y)
		if error.is_empty(): drag_shown = visible_drag
		return error

# The live party has already checked the controlled actor and area. Only the
# exact open map can keep its CX scene, note document and modal lease.
static func _can_retain(skin, panel, generation: int, owner: int) -> bool:
	return not skin.closed and skin.alloy_view >= 0 and is_instance_valid(panel) \
			and panel.wanted and skin.panel == panel and panel.native_skin == skin \
			and skin.alloy_view == panel.view_id \
			and panel.view_id == skin.desktop.map_view and skin.context == skin.scope() \
			and skin.desktop.generation == generation and skin.desktop.actor_id == owner \
			and is_instance_valid(skin.stage) and is_instance_valid(skin.editor)

static func suspend(ui, generation: int, owner: int) -> String:
	var skin = ui.desktop.map_frame
	if not is_instance_valid(skin): return ""
	if not _can_retain(skin, ui.desktop.area_map, generation, owner):
		return release(ui, generation)
	# Hide only the input controls. Keeping the panel open avoids a new view,
	# a scroll reset and a stock window slot change on restore.
	var issue: String = skin.editor.suspend(generation, skin.alloy_view)
	if not issue.is_empty() or not skin.stage.visible: return issue
	issue = skin.buttons.pinbutton.sync_drag(generation, skin.alloy_view, true)
	if not issue.is_empty(): return issue
	skin.panel.dragging = false
	skin.panel.board.reset_pointer()
	skin.stage.hide()
	return ""

static func release(ui, generation: int) -> String:
	if not is_instance_valid(ui) or not is_instance_valid(ui.desktop): return ""
	var skin = ui.desktop.map_frame
	if not is_instance_valid(skin) or skin.alloy_view < 0: return ""
	if skin.buttons.has("pinbutton"):
		var issue: String = skin.buttons.pinbutton.sync_drag(generation, skin.alloy_view, true)
		if not issue.is_empty(): return issue
	var result: String = skin.editor.release(generation, skin.alloy_view)
	if not result.is_empty(): return result
	result = ClassDB.class_call_static(BACKEND, &"close_map", generation, skin.alloy_view)
	if not result.is_empty(): return result
	skin.alloy_retired_view = skin.alloy_view
	skin.alloy_view = -1
	skin.alloy_controls.clear()
	skin.alloy_explored = []
	skin.alloy_pins.clear()
	skin.layout_ready = false
	skin.panel.board.reset_pointer()
	skin.panel.hide()
	return ""

static func sync(ui, world, generation: int, pixel: Callable) -> String:
	if not is_instance_valid(ui) or ui.closed or not ui.presentation_enabled or not is_instance_valid(ui.desktop):
		return release(ui, generation)
	var desktop = ui.desktop
	var skin = desktop.map_frame
	var panel = desktop.area_map
	if desktop.closed or not is_instance_valid(skin) or skin.closed or not panel.wanted:
		return release(ui, generation)
	if not skin.failure.is_empty(): return skin.failure
	if desktop.generation != generation or desktop.actor_id != world.controlled_id or desktop.area_id != world.area_id:
		return release(ui, generation)
	var board = panel.board
	if panel.view_id < 0 or panel.view_id != desktop.map_view or board.columns < 1:
		return release(ui, generation)
	if not is_instance_valid(skin.editor) or not skin.editor.layout_ready: return ""
	if skin.alloy_view < 0 and skin.alloy_retired_view == panel.view_id:
		# A hidden HUD can be resumed without another map-open input. Its
		# former CX view was retired with the previous player panel.
		desktop.refresh_map(true)
	var view: int = panel.view_id
	var shape := [board.columns, board.rows, skin.level]
	var result := ""
	if skin.alloy_view != view or not skin.layout_ready or skin.shape_signature != shape:
		var target := Plan.frame(board.columns, board.rows, skin.level, Vector2i(21, 24))
		if not target.error.is_empty(): return target.error
		if skin.alloy_view >= 0 and skin.buttons.has("pinbutton"):
			result = skin.buttons.pinbutton.sync_drag(generation, skin.alloy_view, true)
			if not result.is_empty(): return result
		result = ClassDB.class_call_static(BACKEND, &"map_panel", generation, view, desktop.actor_id,
				target.resource, board.columns, board.rows, target.pixels)
		if not result.is_empty(): return result
		skin.alloy_view = view
		# Zoom can replace the native scene while retaining the same view ID.
		skin.alloy_controls.clear()
		skin.alloy_explored = []
		skin.alloy_pins.clear()
		result = _publish_layout(skin, generation, view, target)
		if not result.is_empty(): return result
		skin.shape_signature = shape
		panel.present_if_ready()
	skin.stage.show()
	var at: Vector2 = panel.get_global_transform_with_canvas().origin
	var height := roundi(panel.get_viewport().get_visible_rect().size.y)
	result = ClassDB.class_call_static(BACKEND, &"map_viewport", generation, view,
			roundi(at.x), height - roundi(at.y) - roundi(panel.size.y),
			panel.scroll.scroll_horizontal, panel.scroll.scroll_vertical)
	if not result.is_empty(): return result
	result = _controls(skin, generation, view)
	if not result.is_empty(): return result
	result = _tiles(skin, world.terrain.definition, generation, view)
	if not result.is_empty(): return result
	result = _pins(skin, generation, view)
	if not result.is_empty(): return result
	var position: Array = desktop.actor().get("replicated", {}).get("position", [])
	if position.size() != 3: return "Missing controlled position for the native map"
	result = ClassDB.class_call_static(BACKEND, &"map_player", generation, view, position[0], position[1], board.heading)
	if not result.is_empty(): return result
	return skin.editor.sync(generation, view, pixel)

static func _make_inputs(skin) -> void:
	var panel = skin.panel
	var stage: Control = panel.alloy_inputs
	skin.stage = stage
	skin.tooltips = skin.desktop.owner_ui.inventory.item_tooltips
	if is_instance_valid(skin.tooltips): skin.tooltips.register_control(panel.board)
	skin.drag_header = Control.new()
	stage.add_child(skin.drag_header)
	skin.drag_header.gui_input.connect(panel._title_input)
	for hook in Plan.TOOLS:
		var button: MapButton = PinButton.new() if hook == "pinbutton" else MapButton.new()
		button.owner_ref = weakref(skin)
		button.model = Plan.TOOLS[hook]
		button.focus_mode = Control.FOCUS_NONE
		stage.add_child(button)
		skin.buttons[hook] = button
		if Plan.TOOLTIPS.has(hook):
			button.tooltip_text = skin.desktop.owner_ui.text.raw({"strRef": Plan.TOOLTIPS[hook]})
			if is_instance_valid(skin.tooltips): skin.tooltips.register_control(button)
	skin.buttons.xbutton.pressed.connect(panel.request_window_close)
	skin.buttons.upbutton.pressed.connect(func(): skin.set_level(skin.level + 1))
	skin.buttons.downbutton.pressed.connect(func(): skin.set_level(skin.level - 1))
	for horizontal in [false, true]:
		var bar := Panbar.new()
		stage.add_child(bar)
		bar.configure_alloy(panel.scroll.get_h_scroll_bar() if horizontal else panel.scroll.get_v_scroll_bar(),
				horizontal, skin.alloy_pick)
		skin.bars.append(bar)

static func _publish_layout(skin, generation: int, view: int, target: Dictionary) -> String:
	if not skin.alloy_pick.is_valid(): return "Missing CX map input owner"
	var panel = skin.panel
	var bounds := {}
	for name in [target.resource, "viewport", "horizontalindicator", "verticalindicator"] + Plan.TOOLS.values():
		var rect: Variant = ClassDB.class_call_static(BACKEND, &"map_bounds", generation, view, name)
		if not rect is Rect2: return str(rect)
		bounds[name] = rect
	if not is_instance_valid(skin.stage): _make_inputs(skin)
	panel.board.alloy_pick = skin.alloy_pick
	panel.board.zoom = target.pixels
	panel.board.resize_map()
	var size: Vector2 = bounds[target.resource].size
	skin.definition = {"resource":target.resource, "size":size, "viewport":bounds.viewport}
	panel.custom_minimum_size = size
	panel.size = size
	skin.stage.size = size
	panel.scroll.position = bounds.viewport.position
	panel.scroll.size = bounds.viewport.size
	skin.drag_header.position = Vector2(55, 1)
	skin.drag_header.size = Vector2(maxf(1, size.x - 73), 17)
	for hook in Plan.TOOLS:
		var rect: Rect2 = bounds[Plan.TOOLS[hook]]
		skin.buttons[hook].position = rect.position
		skin.buttons[hook].size = rect.size
	skin.buttons.upbutton.disabled = not target.zoom_in
	skin.buttons.downbutton.disabled = not target.zoom_out
	skin.bars[0].arrange_alloy(bounds.verticalindicator)
	skin.bars[1].arrange_alloy(bounds.horizontalindicator)
	skin.displayed_level = skin.level
	skin.auto_center = true
	skin.layout_ready = true
	panel._clamp()
	return ""

static func _controls(skin, generation: int, view: int) -> String:
	# CX retains these frozen samples until the layout is replaced. Remember
	# only accepted inputs, keyed by button model or numeric panbar axis.
	var sent: Dictionary = skin.alloy_controls
	for button: MapButton in skin.buttons.values():
		var clip: String
		match button.get_draw_mode():
			BaseButton.DRAW_NORMAL: clip = "up"
			BaseButton.DRAW_HOVER: clip = "up" if button.model == "ctl_btn_x" else "hilite"
			BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED: clip = "down"
			BaseButton.DRAW_DISABLED: clip = "disabled"
			_: return "Unknown map control state for " + button.model
		if sent.get(button.model) == clip: continue
		sent.erase(button.model)
		var result: String = ClassDB.class_call_static(BACKEND, &"map_button", generation, view, button.model, clip)
		if not result.is_empty(): return result
		sent[button.model] = clip
	for bar in skin.bars:
		var axis := int(bar.horizontal)
		var pose: Array = bar.alloy_pose()
		if sent.get(axis) == pose: continue
		# SetMapBar can retire its object when the native call fails.
		sent.erase(axis)
		var result: String = ClassDB.class_call_static(BACKEND, &"map_bar", generation, view, axis,
				pose[0], pose[1], pose[2])
		if not result.is_empty(): return result
		sent[axis] = pose
	return skin.buttons.pinbutton.sync_drag(generation, view)

static func _tiles(skin, definition: Dictionary, generation: int, view: int) -> String:
	# A disclosure replaces the explored array. Tile definitions already
	# belong to the accepted area, including the winning SET and orientations.
	var explored: Array = skin.panel.board.explored
	var previous: Array = skin.alloy_explored
	if is_same(previous, explored): return ""
	for i in definition.tiles.size():
		var visible: bool = i < explored.size() and int(explored[i]) == 1
		if visible == (i < previous.size() and int(previous[i]) == 1): continue
		var tile: Dictionary = definition.tiles[i]
		var image := ""
		if visible:
			image = str(definition.tileset.tiles[tile.tile_id].fields.get("ImageMap2D", ""))
			if image == "****" or image.is_empty(): continue
		var result: String = ClassDB.class_call_static(BACKEND, &"map_tile", generation, view, i, image, tile.orientation)
		if not result.is_empty(): return result
	skin.alloy_explored = explored
	return ""

static func _pins(skin, generation: int, view: int) -> String:
	var board = skin.panel.board
	var current := {}
	for i in board.pins.size():
		var pin: Dictionary = board.pins[i]
		if not pin.visible: continue
		if pin.viewId != view or pin.scope != skin.scope(): return "Stale map pin receipt"
		var clip: String = "down" if i == board.pressed_pin else "hilite" if i == board.hovered else "up"
		var result: String = ClassDB.class_call_static(BACKEND, &"map_pin", generation, view, pin.type,
				pin.reference, pin.position[0], pin.position[1], clip)
		if not result.is_empty(): return result
		current[pin.key] = [pin.type, pin.reference]
	for key in skin.alloy_pins:
		if current.has(key): continue
		var entry: Array = skin.alloy_pins[key]
		var result: String = ClassDB.class_call_static(BACKEND, &"map_pin", generation, view,
				entry[0], entry[1], 0.0, 0.0, "")
		if not result.is_empty(): return result
	skin.alloy_pins = current
	return ""
