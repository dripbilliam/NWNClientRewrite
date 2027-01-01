extends "res://native_session_world.gd"

# The session, world and entity API run their ordinary message handlers.
# No network, gameplay window, REST server or GPU setup is necessary here.
const EntitiesForMotion := preload("res://systems/client_api/entities.gd")
const MotionBinding := preload("res://systems/client_api/native_binding.gd")
const SUBJECT := 745
var _bad_motion := false
var _updates := []

func _initialize() -> void:
	call_deferred("_check_session_motion")

func _expect_motion(ok: bool, reason: String) -> void:
	if not ok:
		_bad_motion = true
		push_error("Session motion ownership — " + reason)

func _motion_record(lifetime: int, revision: int, x: int) -> Dictionary:
	return {"id":SUBJECT, "revision":revision, "created":true, "clientKnownLifetime":lifetime,
		"changes":{"position":[x,4,1]}, "initial":{"position":[x,4,1],"animation":0}}

func _disclose_motion(lifetime: int, x: int) -> void:
	var actor := {"id":SUBJECT, "objectType":5, "areaId":world.area_id,
		"nativeLifetime":6, "clientKnownLifetime":lifetime, "appearance":{"appearance":0},
		"replicated":{"position":[x,4,1],"animation":0}}
	world.receive_delta([actor], [], SUBJECT)
	_expect_motion(entity_api_binding.commit(session_connection, epoch, world.area_id,
		{"controlledId":SUBJECT,"objects":[actor]}), "entity publication")

func _entry_result(binding: RefCounted, rows: Array) -> bool:
	var started: bool = binding.begin_entry_commit(4,31,78,{"controlledId":1,"objects":rows})
	_expect_motion(started, "staged area entry admitted for validation")
	if not started: return false
	for step in 256:
		var result: Dictionary = binding.entry_commit_step()
		if result.done: return result.accepted
	_expect_motion(false, "staged area entry did not complete")
	binding.cancel_entry_commit()
	return false

func _check_entity_boundaries() -> void:
	var entities := EntitiesForMotion.new()
	var binding := MotionBinding.new(entities)
	var sources := {}
	binding.bind_sources(func(id: int): return sources.get(id))
	var events := []
	entities.scope_changed.connect(func(_event): events.append("scope"))
	entities.entity_removed.connect(func(event): events.append("-%d" % event.object_id))
	entities.entity_added.connect(func(event): events.append("+%d" % event.object_id))
	entities.entity_updated.connect(func(event): events.append("=%d" % event.object_id))
	entities.controlled_entity_changed.connect(func(_event): events.append("control"))
	var expected := []
	for id in range(1,17):
		sources[id] = {"id":id,"objectType":5,"areaId":77,"clientKnownLifetime":id,"nativeLifetime":id}
		expected.append("=%d" % id)
	_expect_motion(binding.commit(4,30,77,{"controlledId":1,"objects":sources.values()}), "initial tagged actors")
	var original := entities.list_references()
	_expect_motion(original.size() == 16, "all tagged actors disclosed")
	for tick in range(1,17):
		events.clear()
		var rows := []
		for id in range(16,0,-1):
			# Wire numbers arrive as floats. The disclosure survives native replacement.
			sources[id] = sources[id].merged({"nativeLifetime":id+tick,"clientKnownLifetime":float(id)},true)
			rows.append(sources[id])
		_expect_motion(binding.commit(4,30,77,{"bridgeMode":"delta","controlledId":1,"objects":rows}),
				"tagged delta " + str(tick))
		_expect_motion(events == expected and entities.list_references() == original,
				"stable references and sorted updates " + str(tick))

	# An invalid disclosure cannot hide behind a valid duplicate. Even the
	# earlier replacement and explicit removal must remain unpublished.
	events.clear()
	var old_scope := entities.get_scope()
	var revision: int = entities.diagnostics().revision
	var invalid := [null,false,true,"1",0,-1,-1.0,1.5,NAN,INF,-INF,9007199254740992]
	for value in invalid:
		var bad := [{"id":2,"clientKnownLifetime":92},{"id":1,"nativeLifetime":1,"clientKnownLifetime":value},
				{"id":1,"nativeLifetime":1,"clientKnownLifetime":1}]
		_expect_motion(not binding.commit(4,30,77,{"bridgeMode":"delta","controlledId":2,
				"removedObjectIds":[3],"objects":bad}), "reject invalid delta tag " + str(value))
		_expect_motion(not _entry_result(binding,bad), "reject invalid entry tag " + str(value))
		_expect_motion(events.is_empty() and entities.get_scope() == old_scope and entities.list_references() == original \
				and entities.diagnostics().revision == revision, "atomic disclosure rejection " + str(value))

	# The new area has one legacy renderer lifetime, one tagged lifetime of
	# the same numeric value as its renderer, and the largest exact wire tag.
	var entering := [{"id":3,"areaId":78,"clientKnownLifetime":9007199254740991},
			{"id":1,"areaId":78,"clientKnownLifetime":17},
			{"id":4,"areaId":78,"replicationRemoved":true,"clientKnownLifetime":0},
			{"id":2,"areaId":78,"nativeLifetime":2},
			{"id":1,"areaId":78,"nativeLifetime":1,"clientKnownLifetime":1}]
	sources.clear()
	for row in entering:
		if not row.get("replicationRemoved",false): sources[row.id] = row
	_expect_motion(_entry_result(binding,entering), "staged entry with an exempt removed row")
	expected = ["scope"]
	for id in range(1,17): expected.append("-%d" % id)
	expected.append_array(["+1","+2","+3","control"])
	_expect_motion(events == expected and entities.get_reference(4) == null, "ordered scope replacement")
	var tagged: Variant = entities.get_reference(1)
	var legacy: Variant = entities.get_reference(2)
	_expect_motion(entities.resolve(tagged,false) != null and entities.resolve(legacy,false) != null \
			and entities.resolve(original[0],false) == null, "entry last row wins and old references expire")

	events.clear()
	sources[1] = {"id":1,"areaId":78,"nativeLifetime":1}
	sources[2] = {"id":2,"areaId":78,"nativeLifetime":2,"clientKnownLifetime":2}
	_expect_motion(entities.resolve(tagged,false) == null and entities.resolve(legacy,false) == null,
			"lookup refuses an equal number from a different identity source")
	_expect_motion(binding.commit(4,31,78,{"bridgeMode":"delta","controlledId":1,"objects":sources.values()}),
			"identity source changes")
	_expect_motion(events == ["-1","-2","+1","+2","=3","control"] and entities.get_reference(1) != tagged \
			and entities.get_reference(2) != legacy, "same number cannot cross identity sources")

	events.clear()
	legacy = entities.get_reference(1)
	sources.erase(3)
	var removed := {"id":3,"replicationRemoved":true,"clientKnownLifetime":-1}
	_expect_motion(binding.commit(4,31,78,{"bridgeMode":"delta","controlledId":1,"objects":[removed,sources[1]]}) \
			and events == ["-3","=1"] and entities.get_reference(1) == legacy, "legacy reuse and removed exemption")
	events.clear()
	sources[2] = {"id":2,"areaId":78,"nativeLifetime":-2}
	_expect_motion(binding.commit(4,31,78,{"bridgeMode":"delta","controlledId":1,"objects":[sources[2]]}) \
			and events == ["-2","+2"], "negative renderer lifetime cannot alias a positive disclosure")

func _check_session_motion() -> void:
	_check_entity_boundaries()
	session_connection = 4
	epoch = 30
	world = World.new()
	world.set_meta(&"alloy_world_output", true)
	world.generation = epoch
	world.area_id = 77
	root.add_child(world)
	world.set_process(false)
	var entities := EntitiesForMotion.new()
	entity_api_binding = MotionBinding.new(entities)
	entity_api_binding.bind_sources(entity_api_received, entity_api_presentation)
	entities.entity_updated.connect(func(event: Dictionary):
		if event.get("source") == "presentation_input": _updates.append(event.input_revision))
	var packet := {"kind":"movement", "areaId":world.area_id, "generation":epoch, "connection":session_connection}
	# First contact can precede the first snapshot for this number.
	receive(packet.merged({"records":[_motion_record(1, 1, 3)]}))
	_expect_motion(world.motion.objects.has(SUBJECT) and world.motion.objects[SUBJECT].render.x == 3, "first contact")
	_disclose_motion(1, 3)
	var original: Variant = entities.get_reference(SUBJECT)
	receive(packet.merged({"records":[_motion_record(2, 2, 8)]}))
	_expect_motion(_updates.is_empty() and world.motion.objects[SUBJECT].render.x == 3, "replacement arrived early")
	_disclose_motion(2, 8)
	_expect_motion(original != entities.get_reference(SUBJECT) and world.motion.objects[SUBJECT].render.x == 8,
		"replacement snapshot and entity identity")
	var late := _motion_record(1, 90, 15)
	var current := _motion_record(2, 3, 9)
	var mixed := packet.merged({"records":[late, current]})
	for old in [{"connection":3}, {"generation":29}, {"areaId":76}]:
		receive(mixed.merged(old, true))
	_expect_motion(_updates.is_empty() and world.motion.objects[SUBJECT].render.x == 8, "obsolete scope")
	receive(mixed)
	receive(mixed)
	_expect_motion(_updates == [3] and mixed.records.size() == 2 and world.motion.objects[SUBJECT].render.x == 9,
		"observer accepted obsolete movement or rejected a current row " + str(_updates))
	world.close()
	world.free()
	world = null
	entity_api_binding = null
	if not _bad_motion: print("Alloy session movement and entity notifications verified")
	quit(1 if _bad_motion else 0)
