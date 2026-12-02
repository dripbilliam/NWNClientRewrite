extends "res://native_live_world.gd"

const Cursor=preload("res://systems/native_data/mouse_cursor.gd")

class Feedback extends RefCounted:
	var points: Array = []
	func begin_walk(point: Array) -> void: points.append(point)

class ClickWorldState extends RefCounted:
	var desired: Dictionary={}
	var area_id:=10
	var controlled_id:=99
	var targeting_feedback := Feedback.new()
	func ready_for_control() -> bool: return true

class ExactClickWorld extends World:
	func ready_for_control() -> bool: return true

class CollisionProbe extends RefCounted:
	var answers: Array[int] = []
	var probes: Array = []
	func stock_click_clearance(_id: int, start: Vector3, end: Vector3) -> int:
		probes.append([start,end])
		return answers.pop_front() if not answers.is_empty() else -1

class RegionSurface extends RefCounted:
	var definition := {"width":8,"height":1,"tiles":[{},{},{},{},{},{},{},{}],"tileset":{"tiles":[]}}
	func stock_walkable_mesh(_resource: String) -> Dictionary: return {}

class ClickDesktop extends RefCounted:
	var state: Dictionary={"players":[[42,{"objectId":104,"character":{"id":104}}]]}
	func world_click(_hit: Dictionary) -> bool: return false

class ClickUi extends RefCounted:
	signal gui_sound_requested(resource: String)
	var desktop:=ClickDesktop.new()

var commands: Array[Dictionary]=[]
var clock_ms := 0
var session_owner: Variant
var checks:=0
var failures: Array[String]=[]

func _initialize() -> void: call_deferred("run_click_test")
func send(value: Dictionary) -> void: commands.append(value)
func ground_click_ticks_ms() -> int: return clock_ms
func native_text_connection() -> Variant: return session_owner

func check(passed: bool,label: String) -> void:
	checks+=1
	if not passed: failures.append(label)

func received_creature(id: int,reaction: int) -> Dictionary:
	return {"id":id,"objectType":5,"areaId":10,"replicated":{"reaction":reaction}}

func hit(id: int) -> Dictionary:
	return {"id":id,"entity":{"type":5},"position":Vector3.ZERO}

func verify_exact_waypoint() -> void:
	var exact := ExactClickWorld.new()
	world = exact
	exact.controlled_id = 99
	exact.area_id = 10
	exact.surface = RegionSurface.new()
	var collision := CollisionProbe.new()
	exact.drive_collision = collision
	var actor := received_creature(99,0)
	actor.replicated.field8D4 = 2
	actor.nativeClockOwner = {"version":1,"source":"native-client-clock-owner-v1","connection":23,"epoch":4,"physicalCurrent":true,"physicalToken":"exact-pointer"}
	exact.desired[99] = {"object":actor}
	var origin := Vector3(4.0,4.0,0.0)
	var display := Vector3(3.6,4.0,0.0)
	var state: Dictionary = exact.motion.ensure(99,{"position":origin,"animation":0})
	state.render = display
	state.factor = 0.75
	state.path = [origin,Vector3(3,4,0)]
	var original_path: Array = state.path
	session_owner = 23
	clock_ms += 1001
	collision.answers.assign([1,1])
	var destination := Vector3(7,4,0)
	world_action({"position":Vector3(destination.x,destination.z,-destination.y)})
	check(collision.probes == [[display,destination],[origin,destination]], "Click validates the displayed pose before the shared planner uses the predicted pose")
	check(commands.back().clientPath == true and commands.back().sequence == 1 and state.driveSequence == 1,
		"An accepted local click sends the stock path flag and records the issued byte")
	check(is_same(original_path,state.path) and state.path == [origin,destination] and state.script == 0
		and state.factor == 0.75 and state.animation == 4 and state.active,
		"Ordinary click reuses two-point path storage and clears the held flag without replacing its factor")

	clock_ms += 1001
	var before := commands.size()
	var sounds: Array = []
	gameplay_ui.gui_sound_requested.connect(func(resource): sounds.append(resource))
	collision.answers.assign([0])
	collision.probes.clear()
	world_action({"position":Vector3(70,0,-4)})
	check(commands.size() == before and collision.probes.size() == 1 and state.driveSequence == 1 and sounds == ["gui_nowalk"],
		"Rejected line and region do not send or consume a movement sequence")

	clock_ms += 1001
	collision.answers.assign([1,0])
	collision.probes.clear()
	world_action({"position":Vector3(8,0,-4)})
	check(commands.back().sequence == 2 and not commands.back().get("clientPath",false)
		and collision.probes.size() == 2 and state.path == [origin,destination],
		"A rejected ordinary forecast sends the waypoint without a slide or an invented local path")
	var associate := received_creature(101,0)
	associate.replicated.takesCommands = true
	exact.desired[101] = {"object":associate}
	var sent := commands.size()
	world_action(hit(101).merged({"ctrl_pressed":true}))
	check(commands.size() == sent and stock_group_selection.is_selected(101),
		"Ctrl-creature toggles explicit group membership without sending an interaction")
	collision.probes.clear()
	world_action({"position":Vector3(8,0,-4),"shift_pressed":true,"double_click":true})
	check(commands.size() == sent + 1 and commands.back().kind == "walk-group" and commands.back().selectionIds == [101]
		and commands.back().sequence == 3 and commands.back().run and state.driveSequence == 2 and collision.probes.is_empty(),
		"Shift-ground runs the group sender before repeat and prediction, using the same generated byte")
	exact.surface = null
	exact.drive_collision = null
	exact.free()
	world = null

func run_click_test() -> void:
	var scope:=ClickWorldState.new()
	world=scope
	gameplay_ui=ClickUi.new()
	epoch=1
	var actor:=received_creature(99,0)
	actor.replicated.animation=9
	actor.playerState={"actionQueue":[{"type":1,"group":7}]}
	scope.desired[99]={"object":actor}
	for id in [100,101,102,103,104]:
		var hostile: bool=id<102 or id==104
		var target:=received_creature(id,2 if hostile else id-102)
		scope.desired[id]={"object":target}
		var expected_cursor:=1 if id==104 else 7 if hostile else 11
		check(Cursor.world(hit(id),{id:target},99,{},[104]).id==expected_cursor,"Cursor matches received reaction and roster ownership for target %d"%id)
		world_action(hit(id))
	check(commands==[
		{"generation":1,"areaId":10,"kind":"interact","targetId":100,"action":"combat.attack"},
		{"generation":1,"areaId":10,"kind":"interact","targetId":101,"action":"combat.attack"},
		{"generation":1,"areaId":10,"kind":"interact","targetId":102,"action":"conversation.start"},
		{"generation":1,"areaId":10,"kind":"interact","targetId":103,"action":"conversation.start"},
		{"generation":1,"areaId":10,"kind":"interact","targetId":104,"action":"conversation.start"}],
		"Normal clicks retarget hostile NPCs during a pending attack and keep talk defaults for other NPCs and known players")
	scope.desired[101].object.replicationRemoved=true
	world_action(hit(101))
	world_action(hit(99))
	check(commands.size()==5,"Ordinary clicks reject removed targets and the controlled creature")
	clock_ms = 5000
	world_action({"position":Vector3(1,2,-3)})
	clock_ms = 5500
	world_action({"position":Vector3(1.05,18,-3)})
	clock_ms = 6000
	world_action({"position":Vector3(1,2,-3)})
	check(commands.size()==6 and commands.back().position==[1.0,3.0,2.0]
		and scope.targeting_feedback.points.size()==3,
		"Near repeat clicks through 1000 ms still publish feedback, without duplicating a waypoint")
	clock_ms = 6001
	world_action({"position":Vector3(1,2,-3)})
	check(commands.size()==7,"Suppressed clicks did not refresh the last sent time")
	clock_ms = 6002
	world_action({"position":Vector3(1.11,2,-3)})
	check(commands.size()==8,"Farther XY within the repeat period still sends")
	clock_ms = 0xfffffff0
	world_action({"position":Vector3(20,2,-40)})
	clock_ms = 0x100000010
	world_action({"position":Vector3(20,100,-40)})
	check(commands.size()==9 and scope.targeting_feedback.points.size()==7,
		"The stock DWORD clock wraps and ignores Z for the repeat click")
	session_owner = 23
	actor.nativeClockOwner = {"version":1,"source":"native-client-clock-owner-v1","connection":23,"epoch":4,"physicalCurrent":true,"physicalToken":"physical-a"}
	var sequence := reserve_stock_move_sequence(99)
	player_command({"kind":"drive","operation":"drive","actorId":99,"sequence":sequence})
	clock_ms += 1001
	world_action({"position":Vector3(40,2,-40)})
	check(sequence == 1 and commands[-2].sequence == 1 and commands.back().sequence == 2
		and commands.back().sequenceOwner == {"connection":23,"epoch":4,"physicalToken":"physical-a"},
		"Held movement and the following click share the currently admitted physical owner")
	actor.nativeClockOwner.physicalToken = "physical-b"
	clock_ms += 1001
	world_action({"position":Vector3(50,2,-40)})
	check(commands.back().sequence == 1 and commands.back().sequenceOwner.physicalToken == "physical-b",
		"A replacement physical actor starts its own movement sequence")
	actor.nativeClockOwner.physicalCurrent = false
	var before := commands.size()
	clock_ms += 1001
	world_action({"position":Vector3(60,2,-40)})
	check(commands.size() == before, "Retired movement owners cannot submit a stock waypoint")
	verify_exact_waypoint()
	gameplay_ui=null
	world=null
	print(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
