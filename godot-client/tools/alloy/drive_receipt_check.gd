extends SceneTree

# Check the synchronous sender result handed to CX. A waypoint request has a
# sequence and can start movement, but it carries no steering heading.
const Keyboard = preload("res://systems/native_keyboard.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var keyboard := Keyboard.new()
	root.add_child(keyboard)
	keyboard.set_process(false)
	keyboard.require_focus = false
	var actor := {"id": 71, "identity": "3/71/1", "ready_waypoint_mode": 2,
		"state": {"position": Vector3(2, 3, 0), "orientation": Vector3.RIGHT, "lifetime": 1}}
	var requests: Array[Dictionary] = []
	keyboard.context_query = func(): return actor
	keyboard.owner_identity = actor.identity
	keyboard.transmit = func(packet: Dictionary) -> bool:
		requests.append(packet)
		return true
	keyboard.ready_waypoint_ground = func(_actor, point, _z): return point
	keyboard.reserve_stock_sequence = func(_id): return 1 + requests.size()
	var step := {"abort": false, "active": true, "keys": PackedInt32Array([1,0,0,0,0,0]),
		"walk": 0, "changed": true, "direction": Vector3.RIGHT, "tenths": 0}
	keyboard._forward_ready_at_us = 1000
	var waypoint: bool = keyboard._schedule_input(actor, 1.0, step)
	var moved: bool = keyboard.moving and actor.state.get("driveSequence") == 1
	var heading: bool = keyboard._schedule_input(actor, 5.0, step)
	step.changed = false
	var preview: bool = keyboard._schedule_input(actor, 6.0, step)
	keyboard.free()
	print("CX drive receipts waypoint=%s heading=%s preview=%s moved=%s requests=%s" %
		[waypoint, heading, preview, moved, requests.size()])
	if requests.size() != 2 or requests[0].operation != "ready-waypoint" or requests[0].has("heading") \
			or requests[1].operation != "drive" or requests[1].heading != step.tenths or not requests[1].transmit \
			or not moved or waypoint or not heading or preview:
		quit(1)
		return
	quit(0)