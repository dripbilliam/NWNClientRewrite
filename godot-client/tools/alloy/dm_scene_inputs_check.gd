extends SceneTree

# Command boundary only. Exercise the actual desktop and its permission gates
# without connecting a transport or issuing any actions against a live area.
const Desktop = preload("res://systems/native_game_desktop.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Identity = preload("res://systems/native_data/player_identity.gd")
var requests: Array[Dictionary] = []
var pick := {}
var queries := 0
var failed := false

func sample() -> Dictionary:
	queries += 1
	return pick

func expect(condition: bool, note: String) -> void:
	if condition: return
	failed = true
	push_error(note)

func _initialize() -> void:
	var ui := Gameplay.new()
	ui.modal_order = preload("res://systems/native_data/modal_order.gd").new()
	var desktop := Desktop.new()
	desktop.owner_ui = ui
	desktop.generation = 3
	desktop.area_id = 77
	desktop.actor_id = 21
	desktop.objects[21] = {"objectType":5, "clientKnownLifetime":11, "replicated":{}}
	desktop.request.connect(func(value: Dictionary): requests.append(value))
	desktop.dm_scene_query = sample
	desktop.dispatch_dm_scene_action(100)
	desktop.state.gameMasterPermission = {"source":Identity.RECEIVED_PERMISSION, "field114":1, "parameter":0, "permission":1}
	ui.playing_options_active = true
	desktop.dispatch_dm_scene_action(104)
	ui.playing_options_active = false
	desktop.objects[21].replicated = {"master":22, "field908":7}
	desktop.dispatch_dm_scene_action(103)
	expect(queries == 0 and requests.is_empty(), "Unpermitted input sampled the scene")
	desktop.objects[21].replicated = {}
	for action in [100,103,104]:
		desktop.dispatch_dm_scene_action(action)
	pick = {"id":-1, "position":Vector3(12,7,-45)}
	desktop.dispatch_dm_scene_action(100)
	desktop.dispatch_dm_scene_action(104)
	expect(requests.is_empty(), "A miss or static hit became an object action")
	desktop.dispatch_dm_scene_action(103)
	expect(requests == [{"kind":"native-dm-jump-to-point","x":12.0,"y":45.0,"actorId":21,"areaId":77,"generation":3}], "Ground hit lost its scope or coordinates")
	requests.clear()
	pick = {"id":32, "position":Vector3.ONE, "object":{"id":32, "objectType":5, "areaId":77, "nativeLifetime":6}}
	desktop.dispatch_dm_scene_action(103)
	for bad in [{"id":33},{"replicationRemoved":true},{"areaId":78},{"nativeLifetime":0},{"objectType":4}]:
		var original: Dictionary = pick.object
		pick.object = original.merged(bad,true)
		desktop.dispatch_dm_scene_action(100)
		desktop.dispatch_dm_scene_action(104)
		pick.object = original
	desktop.objects[21].clientKnownLifetime = 0
	desktop.dispatch_dm_scene_action(100)
	desktop.objects[21].clientKnownLifetime = 11
	expect(requests.is_empty(), "An object jump or stale target emitted a request")
	for action in [100,104]:
		desktop.dispatch_dm_scene_action(action)
		var kind := "native-dm-instant-kill" if action == 100 else "native-dm-object-debug"
		expect(requests == [{"kind":kind, "actorId":21,"actorLifetime":11,"targetId":32,"targetType":5,"targetLifetime":6,"areaId":77,"generation":3}], "Object command identity changed")
		requests.clear()
	desktop.free()
	ui.free()
	if not failed: print("Alloy DM scene command gates verified")
	quit(1 if failed else 0)
