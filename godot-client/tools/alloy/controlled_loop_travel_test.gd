extends SceneTree

# A client-area receipt reattaches the controlled creature without repeating
# its looping visual additions. Exercise the real owner before models load.
const World := preload("res://systems/native_render/live_world_pending_appearances.gd")
const Effects := preload("res://systems/native_render/effect_world.gd")
const Perception := preload("res://systems/native_render/perception_visuals.gd")
const PLAYER := 0xffffffff
const NPC := 0x80000017
const RING := 175
const A := 0x80000001
const B := 0x80000025
var _failed := false

func _check(ok: bool, reason: String) -> void:
	if not ok:
		_failed = true
		push_error(reason)

func _area(area: int, generation: int, lifetime := 14, disclosure := 31, controlled := PLAYER) -> Effects:
	var world := World.new()
	world.combat = preload("res://systems/native_render/combat_presentation.gd").new()
	world.add_child(world.combat)
	world.generation = generation
	world.area_id = area
	world.controlled_id = controlled
	world.set_meta(&"alloy_world_output", true)
	for id in [PLAYER, NPC]:
		var actor := {"id":id, "areaId":area, "objectType":5, "replicationRemoved":false,
			"nativeLifetime":lifetime if id == PLAYER else 15,
			"clientKnownLifetime":disclosure if id == PLAYER else 32,
			"replicated":{"position":[50,20,0], "orientation":[0,1,0], "animation":0}}
		world.desired[id] = world.received_desired_row(actor, world.signature(actor))
	var fx := Effects.new()
	world.effects = fx
	world.add_child(fx)
	fx.world = world
	fx.client = fx
	fx.world_scope = {"ticket":generation}
	fx.controlled_id = controlled
	fx.perception_visuals = Perception.new()
	fx.perception_visuals.configure(world, fx._apply_perception_visual, fx._remove_perception_visual)
	return fx

func _close(fx: Effects) -> void:
	var world: World = fx.world
	world.close()
	_check(fx.closed and fx._arriving_loops.is_empty() and fx.entries.is_empty() and fx.records.is_empty() and fx.queue.is_empty(),
		"Departure left reservations or queued receipts on the previous world")
	world.free()

func _loop(changes: Array, id := PLAYER) -> Dictionary:
	return {"kind":"loop", "id":id, "lifetime":14 if id == PLAYER else 15,
		"bodyPartsReceipt":{"revision":0, "disclosure":31 if id == PLAYER else 32}, "changes":changes}

func _change(action: String, visual: int) -> Dictionary:
	return {"action":action, "visualId":visual, "visualTransform":{"keys":[], "entries":[]}}

func _queue(fx: Effects, events: Array) -> void:
	fx.receive_raw({"kind":"raw-visual-events", "connection":1, "areaId":fx.world.area_id,
		"generation":fx.world.generation, "serial":fx.world.generation, "events":events})

func _members(fx: Effects, expected: Array, reason: String) -> void:
	var visuals := []
	for id in fx.entries:
		var entry: Dictionary = fx.entries[id]
		var row: Dictionary = fx.records.get(id, {})
		_check(entry.id == id and entry.actor == PLAYER and entry.privateToken == 0
			and not entry.transient and not entry.removed and entry.runtime == null
			and row.get("lifetime") == 14 and row.get("bodyPartsReceipt") == {"revision":0, "disclosure":31}
			and fx._bound(entry), reason + " ownership")
		visuals.append(entry.visual)
	_check(visuals == expected and fx.records.size() == expected.size(), reason + " " + str(visuals))

func _delayed_arrival(source: Dictionary, pending: Dictionary, initial_control: int) -> void:
	# A full area commit can precede the first controlled creature by a delta.
	var fx := _area(B, 2, 14, 31, initial_control)
	var row: Dictionary = fx.world.desired[PLAYER].object
	fx.world.desired.erase(PLAYER)
	var transfer := source.duplicate(true)
	fx.accept_controlled_loops(transfer)
	var incoming := _loop([_change("D", 6)])
	_queue(fx, [incoming])
	fx.world.receive_delta([], [], initial_control)
	_check(transfer.is_empty() and fx.entries.is_empty() and fx.queue == [incoming], "Applied effects without their actor")
	fx.world.receive_delta([row], [], PLAYER)
	_members(fx, [RING, RING, 6], "Late controlled row did not recover its loops")
	_check(fx.queue == [pending, incoming], "Carried changes did not precede new-area changes")
	fx.world.receive_delta([row], [], PLAYER)
	_members(fx, [RING, RING, 6], "Repeated player delta duplicated its loops")
	_close(fx)

func _reject_delayed(source: Dictionary) -> void:
	for reason in ["removed", "withdrawn", "different actor", "lifetime", "disclosure", "closed"]:
		var fx := _area(B, 2)
		var row: Dictionary = fx.world.desired[PLAYER].object
		fx.world.desired.erase(PLAYER)
		fx.accept_controlled_loops(source.duplicate(true))
		if reason == "closed":
			_close(fx)
			continue
		match reason:
			"removed": fx.world.receive_delta([], [PLAYER], PLAYER)
			"withdrawn":
				var gone := row.duplicate(true)
				gone.replicationRemoved = true
				fx.world.receive_delta([gone], [], PLAYER)
			"different actor": fx.world.receive_delta([], [], NPC)
			"lifetime", "disclosure":
				var newer := row.duplicate(true)
				newer["nativeLifetime" if reason == "lifetime" else "clientKnownLifetime"] = 99
				fx.world.receive_delta([newer], [], PLAYER)
		fx.world.receive_delta([row], [], PLAYER)
		_check(fx.entries.is_empty() and fx.records.is_empty() and fx.queue.is_empty(),
			"Revived old loops after " + reason)
		_close(fx)

func _initialize() -> void:
	if DisplayServer.get_name() != "headless":
		quit(1)
		return
	var first := _area(A, 1)
	var add := _change("A", RING)
	var remove := _change("D", RING)
	var marked := add.duplicate(true)
	marked.visualTransform = {"keys":[0], "entries":[{"key":0, "value":{"identity":true}}]}
	_check(first.route(_loop([add, marked, remove, add, _change("A", 6)])), "Initial player receipt")
	_check(first.route(_loop([add], NPC)), "Initial NPC receipt")
	first.reserve(PLAYER, 14, {"visualId":RING, "sourceId":0x7f000000}, true)
	var player: Dictionary = first.world.desired[PLAYER].object
	player.playerState = {"visibility":{str(PLAYER):[1,0,0]}}
	first.observe_perception([player], PLAYER)
	_check(first.perception_visuals.stats.applied == 1 and first.entries.size() == 6,
		"Expected two ring loops, network 6, NPC, transient and local perception 6")
	var pending := _loop([remove])
	var retired := _loop([add])
	retired.bodyPartsReceipt.disclosure = 30
	var recycled := _loop([add])
	recycled.lifetime = 13
	_queue(first, [_loop([add], NPC), pending, retired, recycled, {"kind":"instant", "id":PLAYER,
		"lifetime":14, "message":{"targetId":PLAYER,"sourceId":PLAYER,"visualId":RING}}])
	var transfer := first.controlled_loops_for_travel()
	_close(first)
	for initial_control in [PLAYER, 0x7f000000, -1]:
		_delayed_arrival(transfer, pending, initial_control)
	_reject_delayed(transfer)
	for stale in [_area(B, 2, 99), _area(B, 2, 14, 99), _area(B, 2, 14, 31, NPC)]:
		stale.accept_controlled_loops(transfer.duplicate(true))
		_check(stale.queue.is_empty() and stale.entries.is_empty() and stale.records.is_empty(),
			"Carried effects to another lifetime, disclosure or controlled actor")
		_close(stale)

	var second := _area(B, 2)
	var incoming := _loop([_change("D", 6)])
	_queue(second, [incoming])
	second.accept_controlled_loops(transfer)
	_check(transfer.is_empty(), "Accepted transfer can be applied twice")
	second.accept_controlled_loops(transfer)
	_members(second, [RING, RING, 6], "Active reservations after travel")
	_check(second.records.get(1, {}).get("record", {}).get("networkTransform") == marked.visualTransform,
		"First-match removal lost the surviving duplicate's transform or reused the old effect ID")
	_check(second.queue == [pending, incoming], "Queued loops must precede destination receipts")
	for event in second.queue:
		_check(second.route(event), "Destination deletion")
	second.queue.clear()
	_members(second, [RING], "Pending and destination changes")
	transfer = second.controlled_loops_for_travel()
	_close(second)

	var back := _area(A, 3)
	back.accept_controlled_loops(transfer)
	_members(back, [RING], "Reentry")
	_check(back.route(_loop([remove])), "Final ring removal")
	_members(back, [], "Removed loop")
	_check(back.controlled_loops_for_travel().is_empty(), "Removed loop escaped its owner")
	_check(back.route(_loop([add])), "Re-added ring")
	back.world.desired.erase(PLAYER)
	back.observe_source(PLAYER)
	_check(back.controlled_loops_for_travel().is_empty(), "Withdrawn actor carried an old loop")
	_close(back)
	if not _failed: print("Alloy controlled loop travel verified")
	quit(1 if _failed else 0)
