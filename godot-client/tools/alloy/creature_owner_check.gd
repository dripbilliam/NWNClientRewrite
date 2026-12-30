extends SceneTree

# Exercise the real stream completion and world adoption paths without an
# installed campaign, a renderer or a frame clock driving the gameplay rig.
const World := preload("res://systems/native_render/live_world.gd")
const Stream := preload("res://systems/native_render/creature_stream.gd")
const Actor := preload("res://systems/native_render/actor_instance.gd")
const Effects := preload("res://systems/native_render/effect_world.gd")
const Model := preload("res://systems/native_data/actor_model.gd")
const ID := 761
const SOURCE := """newmodel auditbody
setsupermodel auditbody NULL
classification CHARACTER
beginmodelgeom auditbody
node dummy auditbody
  parent NULL
endnode
endmodelgeom auditbody
donemodel auditbody
"""
var _world := World.new()
var _failed := false
var _visibility := preload("res://systems/native_render/native_scene_visibility_bridge.gd").new()

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Creature model ownership — " + label)
		_failed = true
	return ok

func _source(appearance: int, known: int = 1) -> Dictionary:
	return {"id":ID, "objectType":5, "areaId":2, "nativeLifetime":42, "clientKnownLifetime":known,
		"nativeClockOwner":{"version":1, "source":"native-client-clock-owner-v1", "physicalCurrent":true,
			"connection":7, "epoch":3, "physicalToken":"body761"},
		"appearance":{"appearance":appearance},
		"replicated":{"position":[5,5,0], "orientation":[0,1,0], "animation":0, "walkRate":2000, "runRate":4000}}

func _prepare(name: String) -> Dictionary:
	var stream := Stream.new()
	stream.publication_keys = {ID:_world.desired[ID].key}
	stream.admission_parent = _world
	_world.add_child(stream)
	_world.batches.append({"owner":stream, "actors":true, "keys":stream.publication_keys})
	var parser := Model.new()
	var bytes := SOURCE.replace("auditbody", name).to_ascii_buffer()
	var mdl := parser.parse(bytes)
	if not _check(not mdl.is_empty(), "parse " + parser.failure): return {}
	mdl.rig_asset = parser.rig_asset(mdl)
	var models := [{"model":name, "anchor":"", "follow":true, "bitmap":"", "is_plt":false,
		"plt_rows":[0,0,0,0,0,0,0,0,0,0]}]
	var piece: Dictionary = models[0].duplicate()
	piece.bundle = {"resource_name":name, "value":mdl, "sha256":name.sha256_text(), "alloy_actor_materials":true}
	var actor := Actor.new()
	actor.actor_alpha_enabled = true
	_world.add_child(actor)
	if not _check(actor.install([piece], _world.pool, ID, {}, 0, {}, models), "install " + actor.failure): return {}
	stream._finish_actor({"id":ID, "kind":5, "pieces":models, "position":Vector3.ZERO, "rotation":0.0}, actor)
	stream.done = true
	_check(is_same(stream.alloy_creature_models.get(ID), models), "stream copied the model array")
	return {"stream":stream, "actor":actor, "models":models}

func _owns(entry: Dictionary) -> bool:
	return _world.instances.get(ID) == entry.actor and is_same(_world.alloy_creature_models.get(ID), entry.models) \
		and _world.alloy_placement_current(ID, entry.actor)

func _event(operation: String) -> Dictionary:
	return {"version":2, "operation":operation, "objectId":ID, "objectType":5, "areaId":2,
		"deletionFlag":0, "ownership":"retained", "constructionHistoryComplete":true, "lifecycleEpoch":3,
		"physicalToken":"body761", "recordIndex":0, "transaction":10 if operation == "remove" else 11}

func _return_actor(current: Dictionary) -> void:
	var clock := {"available":true, "phase":"receive", "frame":10, "snapshot_us":0, "now_day":8,
		"now_ms":400, "day_length":1440000}
	_world.observe_animating_creature_removal(_event("remove"), 7, clock, true)
	var removal := _source(2)
	removal.replicationRemoved = true
	removal.deletionFlag = 0
	_world.receive_delta([removal], [], 1)
	if not _check(_world.instances.is_empty() and _world.alloy_creature_models.is_empty()
			and _world._departing_creature_visuals.has(ID), "retained actor still admitted"): return
	var receipt := {"version":1, "source":"native-animation-return-v1", "objectId":ID,
		"areaId":2, "connection":7, "lifecycleEpoch":3, "physicalToken":"body761", "deletionFlag":0,
		"previousKnownLifetime":1, "knownLifetime":2, "removalTransaction":10, "removalRecordIndex":0,
		"previousReturnTransaction":null, "previousReturnRecordIndex":null, "createTransaction":11, "createRecordIndex":0}
	_world.observe_animating_creature_add(_event("create"), 7, clock)
	var returning := _source(2, 2)
	returning.nativeAnimationReturn = receipt
	var invalid: Dictionary = returning.duplicate(true)
	invalid.nativeAnimationReturn.physicalToken = "wrong"
	_check(_world._try_resume_departing_animation(ID, invalid, _world.signature(invalid)).is_empty()
			and _world.alloy_creature_models.is_empty(), "bad physical token reused models")
	_world.receive_delta([returning], [], 1)
	var shells := _world.take_same_packet_actor_shells()
	if not _check(shells.size() == 1 and not _world.alloy_placement_current(ID, current.actor),
			"return was missing or bypassed its lease"): return
	_check(_world.publish_same_packet_actor_shell(shells[0]) and _owns(current),
			"verified return did not recover its models")

func _placement_kinds(current: Dictionary) -> void:
	# Keep the same instance, key and row while the disclosure changes.
	var wanted: Dictionary = _world.desired[ID]
	var original: Dictionary = wanted.object
	var source := original.duplicate()
	wanted.object = source
	source.objectType = 7
	_check(not _owns(current), "unsupported world kind admitted")
	source.objectType = 6
	_check(_owns(current), "loose item rejected")
	source.equipped = true
	_check(not _owns(current), "equipped item admitted")
	source.equipped = false
	source.inventoryLocation = {"channel":"inventory"}
	_check(not _owns(current), "contained item admitted")
	source.inventoryLocation = null
	_check(_owns(current), "returned loose item rejected")
	source.objectType = 9
	_check(_owns(current), "animated placeable rejected")
	source.objectType = 10
	_check(_owns(current), "door rejected")
	wanted.object = original
	_check(_owns(current), "restored actor rejected")

func _exercise() -> void:
	_world.receive_delta([_source(1)], [], 1)
	var stale := _prepare("auditold")
	_world.receive_delta([_source(2)], [], 1)
	var current := _prepare("auditcurrent")
	if _failed: return
	_check(_world.alloy_creature_models.is_empty(), "stream leaked before adoption")
	_world._profile_process(0.0)
	if not _check(_owns(current) and stale.actor.retired and stale.stream.alloy_creature_models.is_empty()
			and current.stream.alloy_creature_models.is_empty(), "overlapping stream ownership"): return
	_placement_kinds(current)
	if _failed: return
	_return_actor(current)
	if _failed: return
	_world.receive_delta([], [ID], 1)
	_check(_world.alloy_creature_models.is_empty(), "plain removal kept a model")
	_world.receive_delta([_source(3, 3)], [], 1)
	var next := _prepare("auditnew")
	if _failed: return
	_world._profile_process(0.0)
	if not _check(_owns(next) and not is_same(next.models, current.models), "ID recycling"): return
	# A new disclosure of the same physical shell sends instance_removed
	# without retiring the model, then gates it until the lease commits.
	var same := _source(3, 4)
	var rows := [same]
	var proof := {"generation":9, "area_id":2, "physical_token":"body761", "lifecycle_epoch":3, "connection":7,
		"motion_unchanged":true, "old_lifetime":World.EntityLifetime.token(_source(3, 3)),
		"new_lifetime":World.EntityLifetime.token(same)}
	# Mode adoption is complete only after the actual visibility owner has
	# accepted the installed actor. No caster flags exist on this empty rig.
	var controlled := _source(1)
	controlled.id = 1
	controlled.nativeClockOwner.physicalToken = "body1"
	_world.desired[1] = {"object":controlled, "key":_world.signature(controlled)}
	var scope := {"connection_epoch":7,"area_generation":9,"area_id":2,"controlled_id":1,
		"controlled_lifetime":World.EntityLifetime.token(controlled)}
	var area := {"width":1,"height":1,"flags":0,"states":[1]}
	var ports := {"scope_current":func(value: Dictionary): return value == scope,
		"scope_current_is_pure":true,"stock_tile_grid":true,
		"tile_center":func(_index: int, x: int, y: int): return [float(x * 10 + 5),float(y * 10 + 5)]}
	if not _check(_visibility.configure(_world,scope,area,ports).available, "visibility scope"): return
	if not _check(_visibility.observe(_world.desired[ID].object,[5,5,0],"mode").available, "visibility entry"): return
	var old: Array = proof.old_lifetime
	var incoming: Array = proof.new_lifetime
	var wrong := Actor.new()
	var wrong_ready := _visibility.model_ready(ID,old,wrong)
	wrong.free()
	_check(not wrong_ready.available and not _visibility.can_rebind_actor_shell(ID,old,next.actor),
			"observation or a different actor granted a lease")
	var before: int = _visibility.stats.alpha_publications
	_check(_visibility.model_ready(ID,old,next.actor).available and _visibility.stats.alpha_publications == before + 1
			and _visibility.can_rebind_actor_shell(ID,old,next.actor), "model adoption without a shadow baseline")
	_world.stage_same_packet_actor_shells(rows, {ID:proof})
	_world.receive_delta(rows, [], 1)
	var shells := _world.take_same_packet_actor_shells()
	if not _check(shells.size() == 1 and not _world.alloy_placement_current(ID, next.actor),
			"same-packet lease bypassed"): return
	_check(not _visibility.model_ready(ID,old,next.actor).available
			and not _visibility.rebind_actor_shell(ID,incoming,old,next.actor), "stale lifetime rebound")
	var installed: String = _world.installed[ID]
	_world.installed[ID] = "superseded"
	_check(not _visibility.rebind_actor_shell(ID,old,incoming,next.actor), "uninstalled model rebound")
	_world.installed[ID] = installed
	_check(_visibility.rebind_actor_shell(ID,old,incoming,next.actor)
			and not _visibility.rebind_actor_shell(ID,old,incoming,next.actor)
			and _visibility.can_rebind_actor_shell(ID,incoming,next.actor), "shell identity transfer")
	_visibility.close()
	_world.desired.erase(1)
	_check(_world.publish_same_packet_actor_shell(shells[0]) and _owns(next), "shell lost its models")
	# An incoming appearance can change while its predecessor is being removed.
	_world.receive_delta([_source(4, 4)], [], 1)
	var obsolete := _prepare("auditstale")
	if _failed: return
	_world.instance_removed.connect(func(_id: int): _world.receive_delta([_source(5, 4)], [], 1), CONNECT_ONE_SHOT)
	_world._profile_process(0.0)
	_check(obsolete.actor.retired and _world.alloy_creature_models.is_empty() and _world.instances.is_empty(),
			"callback published a superseded appearance")
	var last := _prepare("auditfinal")
	if _failed: return
	_world._profile_process(0.0)
	_check(_owns(last), "last replacement failed")
	_world.begin_retirement()
	_check(_world.alloy_creature_models.is_empty() and not _world.alloy_placement_current(ID, last.actor),
			"retiring world still admitted its models")

func _run() -> void:
	root.disable_3d = true
	_world.area_id = 2
	_world.generation = 9
	_world.motion.stock_gait_presentation = true
	_world.set_meta(&"alloy_world_output", true)
	root.add_child(_world)
	_world.set_process(false)
	var effects := Effects.new()
	effects.world = _world
	_world.effects = effects
	_exercise()
	_visibility.close()
	_world.effects = null
	effects.free()
	_world.close()
	_world.free()
	await process_frame
	if not _failed: print("Alloy creature model ownership verified")
	quit(1 if _failed else 0)
