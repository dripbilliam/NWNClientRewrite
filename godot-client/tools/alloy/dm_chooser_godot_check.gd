extends SceneTree
## Exercise the independently selected Godot tree with the real request guards.
const Chooser = preload("res://systems/native_dm_chooser_panel.gd")
var scope := [1, 20, 22]
var allowed := false
var issues: Array[String] = []
var requests: Array[int] = []

func _initialize() -> void:
	call_deferred("run")

func check(valid: bool, label: String) -> void:
	if not valid: issues.append(label)

func fragment(request: int, index: int, last: bool, text: String) -> Dictionary:
	return {"kind":"native-action-result", "action":"native-dm-chooser-areas",
		"generation":1, "areaId":20, "actorId":22, "requestId":request, "accepted":true,
		"fragmentIndex":index, "lastFragment":last, "fragment":text}

func run() -> void:
	var panel := Chooser.new()
	root.add_child(panel)
	panel.setup(func(): return scope, func(): return allowed, "")
	panel.areas_requested.connect(func(id: int): requests.append(id))
	check(not panel.toggle() and requests.is_empty(), "input guard")
	allowed = true
	check(panel.toggle() and requests == [1] and panel.waiting and panel.input_admitted, "admission")
	check(panel.alloy == null and panel.alloy_inputs == null and panel.tree is Tree \
			and panel._status is Label and not panel.tree.visible and panel._status.visible, "Godot ownership")
	var areas := [{"id":20, "name":"First", "tag":"a"}, {"id":21, "name":"Second", "tag":"b"}]
	var payload := JSON.stringify(areas)
	panel.receive(fragment(1, 0, false, payload.left(3)))
	var last := fragment(1, 1, true, payload.substr(3))
	for key in ["generation", "areaId", "actorId", "requestId", "action", "kind"]:
		var stale := last.duplicate()
		if key in ["action", "kind"]: stale[key] = "other"
		else: stale[key] = 0
		panel.receive(stale)
	check(panel.waiting and panel._fragments.size() == 1 and not panel.tree.visible, "stale fragment guards")
	panel.receive(last)
	await process_frame
	var top := panel.tree.get_root()
	check(not panel.waiting and panel.tree.visible and not panel._status.visible and top != null \
			and top.get_child_count() == 2, "complete tree")
	if top != null and top.get_child_count() == 2:
		for i in areas.size():
			var item := top.get_child(i)
			check(item.get_text(0) == areas[i].name and item.get_metadata(0) == areas[i].id, "area identity")
		top.get_child(1).select(0)
		check(panel.tree.get_selected() == top.get_child(1) and requests == [1], "selection only")
	allowed = false
	panel.dragging = true
	panel.observe_scope()
	check(not panel.input_admitted and not panel.dragging and panel.close_button.disabled \
			and not panel.toggle() and panel.tree.get_root() == top, "suspended input")
	allowed = true
	panel.observe_scope()
	check(panel.input_admitted and not panel.close_button.disabled, "resumed input")
	panel.request_window_close()
	check(not panel.visible and not panel.same_owner() and panel.tree.get_root() == null, "close")
	check(panel.toggle() and panel.serial == 2, "reopen")
	panel.receive(last)
	check(panel.waiting and panel._fragments.is_empty(), "stale on reopen")
	panel.receive(fragment(2, 1, true, payload))
	check(not panel.waiting and not panel.tree.visible and panel._status.text == "Area list unavailable.", "out of order")
	panel.dismiss()
	check(panel.toggle(), "invalid row admission")
	panel.receive(fragment(3, 0, true, JSON.stringify([areas[0], {"id":-1, "name":"Invalid", "tag":"x"}])))
	check(not panel.waiting and panel.tree.get_root() == null and panel._status.text == "Area list unavailable.", "all rows validated")
	panel.dismiss()
	check(panel.toggle(), "empty admission")
	panel.receive(fragment(4, 0, true, "[]"))
	check(not panel.waiting and not panel.tree.visible and panel._status.text == "No areas available.", "empty reply")
	panel.dismiss()
	check(panel.toggle(), "withdrawal admission")
	panel.receive(fragment(5, 0, false, payload.left(3)))
	scope = []
	panel.observe_scope()
	panel.receive(fragment(5, 1, true, payload.substr(3)))
	check(not panel.waiting and panel._fragments.is_empty() and not panel.visible and not panel.toggle() \
			and panel.tree.get_root() == null and requests == [1, 2, 3, 4, 5], "withdrawal")
	panel.queue_free()
	await process_frame
	print(JSON.stringify({"failures":issues, "requests":requests.size()}))
	quit(0 if issues.is_empty() else 1)
