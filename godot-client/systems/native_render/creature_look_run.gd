extends RefCounted

# Gob::BeginLookAtAnimate 140050000 and LookAtAnimation::Control 140050650.
# This clip is private to one body. Never add mutable keys to the shared
# prepared clip library, which retains its bound, immutable plans for life.
const DURATION := 0.25
var clip := {"name":"", "length90":DURATION, "transition94":DURATION, "events":[], "plan":null}
var run := {"clip0":clip, "speed8":1.0, "flagsC":8, "previous10":0.0, "time14":0.0,
	"weight18":1.0, "transition1c":DURATION, "scale20":1.0, "done24":0}
var input: Dictionary
var keys: Dictionary
# Node references do not own the target. A new object with the same network
# ID must be admitted with its own physical Part before it can be tracked.
var source: Node3D
var head: Node3D
var target: Node3D
var aim: Node3D
var limits: Vector2
var distance: float
var ending := false

func _init(slot: int, manual: Dictionary, actor: Node3D, part: Node3D,
		other: Node3D, target_part: Node3D, arcs: Vector2, radius: float) -> void:
	source = actor
	head = part
	target = other
	aim = target_part
	limits = arcs
	distance = radius
	keys = {"index":slot, "forward":Vector3.FORWARD, "delta":Vector3.ZERO,
		"horizontal":arcs.x, "vertical":arcs.y, "ending":false}
	input = {"index":slot, "time":0.0, "weight":1.0, "manual":manual, "profile":false,
		"values88":PackedFloat32Array([0, DURATION, 0,0,0,1, 0,0,0,1])}

static func live(node: Variant) -> bool:
	return is_instance_valid(node) and not node.is_queued_for_deletion() and node.is_inside_tree()

func control(storage: RefCounted) -> String:
	if run.flagsC == 9:
		return "" # Fade keys are latched only on the first deactivated visit.
	if not live(source) or not live(head):
		run.done24 = 1
		return ""
	if not ending and (not live(target) or not live(aim)
			or source.global_position.distance_to(target.global_position) > distance):
		ending = true
	# Sample the retained Part, before this tick's base or other overlays
	# publish. The controller owns wxyz in NWN axes, keys use xyzw.
	keys.ending = ending
	if ending:
		run.flagsC = 9
		clip.length90 = 0.0
	else:
		var world := head.global_transform
		keys.forward = -world.basis.z
		keys.delta = aim.global_position - world.origin
		keys.horizontal = limits.x
		keys.vertical = limits.y
	var result: Dictionary = storage.call(&"dispatch", 10, keys)
	if result.has("error"):
		return str(result.error)
	input.values88 = result.values88
	run.previous10 = 0.0
	run.time14 = 0.0
	run.weight18 = 1.0
	run.done24 = 0
	return ""

func apply(storage: RefCounted, phase: float, weight: float, detailed: bool) -> Dictionary:
	input.time = phase
	input.weight = weight
	input.profile = detailed
	return storage.call(&"dispatch", 9, input)
