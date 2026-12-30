extends SceneTree

class TestRoster:
	extends RefCounted
	var rows := []
	var view_id := 123
	var alloy_inputs := Control.new()

class Header:
	extends RefCounted
	var view := 1
	var live := true
	func current_record(id: int) -> bool: return live and id == 123

class Frame:
	extends RefCounted
	var panel := TestRoster.new()
	var pending := {}
	var alloy_header := Header.new()
	var picked := []
	func select_player(id: int, _always: bool) -> void: picked.append(id)
	func attitude_click(id: int) -> void: picked.append(-id)

class Rows:
	extends "res://tools/alloy/cx_players_rows.gd"
	var metrics := [0, 0, 0, 98]
	var batch := 0
	var sample := []
	var fail := ""
	func _metrics(_top: int) -> Variant: return metrics
	func fill() -> void:
		for i in _panel.rows.size() * 2:
			var button := HudButton.new()
			button.slot = 32+i
			body.add_child(button)
			_buttons.append(button)
	func _read_boxes(output: Array) -> String:
		batch += 1
		if not fail.is_empty(): return fail
		if sample.size() != output.size(): return "bad count"
		for i in output.size(): output[i] = sample[i]
		return ""

var errors := []
var checks := 0
var bounds_calls := []
var viewport := Rect2(23, 11, 180, 98)

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok: errors.append(reason)

func viewport_bounds(slot: int) -> Variant:
	bounds_calls.append(slot)
	return viewport if slot == 16 else null

func _initialize() -> void:
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension) and GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK:
		push_error("Could not load the Alloy extension for the Players bounds test")
		quit(1)
		return
	call_deferred("run")

func run() -> void:
	var frame := Frame.new()
	root.add_child(frame.panel.alloy_inputs)
	var rows := Rows.new(frame, 1, 1, Callable(), viewport_bounds, {})
	check(ClassDB.class_has_method(&"NwnAlloy", &"pvp_row_boxes"), "method registration")
	var boxes := [1, 2]
	var error: String = ClassDB.class_call_static(&"NwnAlloy", &"pvp_row_boxes", 1, 1, boxes)
	check(error.contains("owner thread") and boxes == [1, 2], "inactive host: " + error)
	var frozen := [0, 0]
	frozen.make_read_only()
	var typed: Array[Rect2] = [Rect2(), Rect2()]
	for invalid in [[], [0], frozen, typed]:
		error = ClassDB.class_call_static(&"NwnAlloy", &"pvp_row_boxes", 1, 1, invalid)
		check(error.contains("two writable"), "output validation: " + error)
	check(rows.sync() == "" and rows.batch == 0, "empty")
	for i in 36:
		frame.panel.rows.append({"playerId":200+i, "member":i%3 == 0})
		for j in 2:
			rows.sample.append(Rect2(23+j*90, 11+(i-1)*10, 90, 10))
	rows.fill()
	for step in 4:
		if step == 1: frame.pending.x = 1
		if step == 2: frame.pending.clear()
		for i in rows.sample.size():
			rows.sample[i].position.y -= 3.25
			rows.sample[i].size.x -= 0.25
		check(rows.sync() == "" and rows.batch == step + 1, "one batch")
		for i in rows.sample.size():
			var button = rows._buttons[i]
			var rect: Rect2 = rows.sample[i]
			check(button.slot == 32+i and button.position == rect.position-viewport.position
				and button.size == rect.size and button.visible == viewport.intersects(rect)
				and button.disabled == (i%2==1 and (frame.panel.rows[i>>1].member or step==1)), "slot %d" % i)
	check(bounds_calls == [16,16,16,16,16], "scalar viewport only")
	rows.metrics[3] = 0
	check(rows.sync() == "" and rows.batch == 4, "hidden")
	rows.metrics[3] = 98
	rows.fail = "read failed"
	check(rows.sync() == rows.fail, "keep error")
	rows.fail = ""
	var prior = rows.sample[1]
	rows.sample[1] = Rect2()
	check(rows.sync().contains("Invalid native"), "invalid rect")
	rows.sample[1] = prior
	rows._invoke(1, 201, false)
	frame.alloy_header.live = false
	check(rows.sync().contains("Stale") and rows.batch == 6, "stale record")
	rows._invoke(1, 201, true)
	check(frame.picked == [201], "stale hit")
	frame.alloy_header.live = true
	rows._buttons[1].resized.connect(rows.close, CONNECT_ONE_SHOT)
	rows.sample[1].size.x -= 1.0
	check(rows.sync().contains("Retired") and rows._boxes.is_empty(), "synchronous retirement")
	frame.panel.alloy_inputs.free()
	print("ROW_BOXES ", checks, " errors=",errors.slice(0,4))
	quit(0 if errors.is_empty() else 1)
