extends SceneTree

# Run the same script in baseline and candidate trees. Target IDs, ranges,
# callback order and collection counts must match, even on a rejected point.
const Targets := preload("res://systems/native_render/creature_look_targets.gd")
const ACTOR := 77
const MOVE := {"position":Vector3.ZERO, "orientation":Vector3.UP, "animation":2}
const SHOW := [true,false]
const HIDE := [false,false]

class World:
	var reads := []
	var sources := {1:{"object":{"objectType":5}}, 2:{"object":{"objectType":5}},
		77:{"object":{"objectType":5}}}
	var points := {}
	var instances := {}
	var desired: Dictionary:
		get:
			reads.append("desired")
			return sources
	var controlled_id: int:
		get:
			reads.append("controlled")
			return 1
	func motion_target_position(id: int) -> Variant:
		reads.append(id)
		return points[id]

var world := World.new()
var targets := Targets.new()
var failures := []
var trace := []

func _expect(label: String, first: float, second: float, records: Dictionary, expected: int,
		flags: Variant = SHOW, retain := false) -> void:
	if not retain: targets.begin_frame()
	world.points[1] = Vector3(0,first,0)
	world.points[2] = Vector3(0,second,0)
	world.sources[ACTOR].object.playerState = {"visibility":records}
	world.reads.clear()
	var selected := targets.select(world, ACTOR, {"visibility":flags}, MOVE)
	var limit := 5.0 if expected in [1,2] else 0.0
	var order := ["controlled","desired","controlled"] if retain else [
		"controlled",1,"desired",2,"desired","desired","controlled"]
	trace.append([selected, targets.range_limit, world.reads.duplicate()])
	if selected != expected or targets.range_limit != limit or world.reads != order:
		failures.append([label, trace.back()])

func _initialize() -> void:
	targets.set_roster([{"objectId":1,"isDM":false},{"objectId":2,"isDM":false}])
	for id in [1,2]: world.instances[id] = Node3D.new()
	_expect("strict limit", 5, 6, {1:SHOW, 2:SHOW}, Targets.END)
	_expect("tie in roster order", 3, 3, {"1":SHOW, 2:SHOW}, 1)
	_expect("numeric null shadows a visible string", 1, 3, {1:null, "1":SHOW, 2:SHOW}, 2)
	_expect("string null shadows observed flags", 1, 3, {"1":null, 2:SHOW}, 2)
	_expect("integer wins", 1, 3, {1:SHOW, "1":HIDE, 2:SHOW}, 1, HIDE)
	_expect("nearest hidden", 3, 1, {1:[0,1], "2":HIDE}, 1)
	_expect("both hidden", 1, 2, {1:HIDE, 2:HIDE}, Targets.END)
	_expect("nearest behind does not retry", 3, -1, {1:SHOW, 2:SHOW}, Targets.END)
	_expect("unmatched noncontrolled", 3, 1, {1:SHOW}, 2, null)
	_expect("no creature perception", 3, 1, {}, Targets.END, null)
	_expect("first point visible", 1, 3, {}, 1)
	_expect("same-frame observation changed", 1, 3, {1:HIDE, 2:SHOW}, 2, SHOW, true)
	var removed: Node3D = world.instances[1]
	world.instances.erase(1)
	_expect("owner withdrawn after collection", 1, 3, {1:SHOW, 2:SHOW}, Targets.KEEP, SHOW, true)
	removed.free()
	world.instances[2].free()
	var hash_context := HashingContext.new()
	hash_context.start(HashingContext.HASH_SHA256)
	hash_context.update(var_to_bytes(trace))
	var digest := hash_context.finish().hex_encode()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--expected=") and arg.trim_prefix("--expected=") != digest:
			failures.append("baseline trace mismatch")
	print("POSE_SELECT_CHECK cases=", trace.size(), " sha256=", digest, " failures=", failures)
	quit(0 if failures.is_empty() else 1)
