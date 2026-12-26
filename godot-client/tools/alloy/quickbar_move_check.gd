extends SceneTree

# Use the source and destination captured at the CX swap callback. Exercise
# the same desktop signal and per-slot requests as a live custom quickbar.
const Desktop = preload("res://systems/native_game_desktop.gd")
const SlotPanel = preload("res://systems/server_quickbar.gd")
const Frame = preload("res://systems/native_quickbar_frame.gd")
const Bar = preload("res://tools/alloy/cx_quickbar.gd")
const PREFIX := "CX quickbar move data="

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var desktop := Desktop.new()
	var panel := SlotPanel.new()
	root.add_child(panel)
	panel.setup()
	var frame := Frame.new()
	panel.add_child(frame)
	frame.configure(panel, null, null)
	panel.apply_cx_flags(SlotPanel.CX_CUSTOM)
	desktop.owner_ui = {"tables_ready":true}
	desktop.quickbar = panel
	desktop.quickbar_frame = frame
	desktop.area_id = 0x80000001
	desktop.actor_id = 0xffffffff
	desktop.generation = 2
	desktop.objects[desktop.actor_id] = {"objectType":5}
	panel.request.connect(desktop.input_request)
	var sends := []
	desktop.request.connect(func(message): sends.append(message.duplicate(true)))
	var bar := Bar.new(desktop)
	var count := 0
	var stale := 0
	for path in OS.get_cmdline_user_args():
		var visits := 0
		for line in FileAccess.get_file_as_string(path).split("\n"):
			if not line.begins_with(PREFIX): continue
			var data: Dictionary = JSON.parse_string(line.trim_prefix(PREFIX))
			var src := int(data.source)
			var dst := int(data.target)
			if src == dst or data.button.type != 2 or data.empty != 0:
				push_error("Expected installed CX spell and empty neighbor")
				quit(1)
				return
			desktop.quick_bindings = []
			for i in 36: desktop.quick_bindings.append({"type":0})
			desktop.quick_bindings[src] = data.button
			var original := desktop.quick_bindings.duplicate(true)
			desktop.state.quickbar = original.duplicate(true)
			panel.receive({"kind":"quickbar-view", "quickbarId":count + 1, "rows":original})
			bar.view = panel.quickbar_id
			bar._submit_swap(src, dst)
			if sends.size() != 2 or sends[0].index != dst or sends[1].index != src \
					or sends[0].button != original[src] or sends[1].button != original[dst] \
					or desktop.quick_bindings != original or desktop.state.quickbar != original:
				push_error("Move did not preserve both bindings")
				quit(1)
				return
			print("CX quickbar assignments=", JSON.stringify(sends))
			sends.clear()
			for index in [src, dst]:
				desktop.state.quickbar[index] = original[dst if index == src else src].duplicate(true)
				bar._submit_swap(src, dst)
				stale += sends.size()
				sends.clear()
				desktop.state.quickbar[index] = original[index].duplicate(true)
			bar.view -= 1
			bar._submit_swap(src, dst)
			if not sends.is_empty():
				push_error("An old quickbar view sent a move")
				quit(1)
				return
			count += 1
			visits += 1
		if visits != 2:
			push_error("Missing callback inputs in " + path)
			quit(1)
			return
	panel.free()
	desktop.free()
	print("CX quickbar commands visits=", count, " assignments=", count * 2, " stale=", stale)
	quit(0 if count == 4 and stale == 0 else 1)