extends SceneTree
## Check the independently selected Godot control and shared request lifetime.
const Creator = preload("res://systems/native_dm_creator_panel.gd")
var scope := [1, 20, 22]
var issues: Array[String] = []
var requests := []
var placement := []
var retired := []

func _initialize() -> void:
	call_deferred("run")

func check(valid: bool, label: String) -> void:
	if not valid: issues.append(label)

func run() -> void:
	var panel := Creator.new()
	root.add_child(panel)
	panel.setup(func(): return scope, func(): return true, "")
	panel.tree_requested.connect(func(id): requests.append(id))
	panel.retired.connect(func(id,old): retired.append([id,old]))
	panel.placement_requested.connect(func(id,kind,resref): placement.append([id,kind,resref]))
	check(panel.toggle() and requests == [1] and panel.waiting and panel.alloy == null and panel.tree is Tree, "Godot admission")
	var reply := {"requestId":1,"generation":1,"areaId":20,"actorId":22,"accepted":true,
		"fragmentIndex":0,"lastFragment":false,"fragment":"["}
	panel.receive(reply)
	var stale := reply.duplicate()
	stale.requestId = 0
	panel.receive(stale)
	check(panel.fragments.size() == 1 and panel.waiting, "stale fragment")
	reply.fragmentIndex = 1
	reply.lastFragment = true
	reply.fragment = JSON.stringify([{"kind":"entry","label":"Waypoint","type":12,"resref":""},
		{"kind":"entry","label":"Portal","type":15,"resref":""},{"kind":"entry","label":"Invalid","type":99,"resref":""}]).substr(1)
	panel.receive(reply)
	await process_frame
	check(not panel.waiting and panel.tree.visible and panel.tree.get_root().get_child_count() == 2, "named entries")
	for row in panel.tree.get_root().get_children():
		row.select(0)
		panel.request_placement()
	check(placement == [[1,12,""],[1,15,""]], "waypoint and portal")
	scope = []
	panel.observe_scope()
	panel.request_placement()
	check(not panel.active() and not panel.visible and retired == [[1,[1,20,22]]] and placement.size() == 2, "withdraw")
	panel.queue_free()
	await process_frame
	print(JSON.stringify({"failures":issues,"requests":requests.size(),"retired":retired.size(),"placements":placement.size()}))
	quit(0 if issues.is_empty() else 1)
