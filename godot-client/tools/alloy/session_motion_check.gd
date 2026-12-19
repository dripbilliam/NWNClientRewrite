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

func _check_session_motion() -> void:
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
