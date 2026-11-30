extends "res://native_live_world.gd"

const Cursor=preload("res://systems/native_data/mouse_cursor.gd")

class ClickWorldState extends RefCounted:
	var desired: Dictionary={}
	var area_id:=10
	var controlled_id:=99
	func ready_for_control() -> bool: return true

class ClickDesktop extends RefCounted:
	var state: Dictionary={"players":[[42,{"objectId":104,"character":{"id":104}}]]}
	func world_click(_hit: Dictionary) -> bool: return false

class ClickUi extends RefCounted:
	var desktop:=ClickDesktop.new()

var commands: Array[Dictionary]=[]
var checks:=0
var failures: Array[String]=[]

func _initialize() -> void: call_deferred("run_click_test")
func send(value: Dictionary) -> void: commands.append(value)

func check(passed: bool,label: String) -> void:
	checks+=1
	if not passed: failures.append(label)

func received_creature(id: int,reaction: int) -> Dictionary:
	return {"id":id,"objectType":5,"areaId":10,"replicated":{"reaction":reaction}}

func hit(id: int) -> Dictionary:
	return {"id":id,"entity":{"type":5},"position":Vector3.ZERO}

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
	gameplay_ui=null
	world=null
	print(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
