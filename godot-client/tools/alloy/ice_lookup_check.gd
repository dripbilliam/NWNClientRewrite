extends "res://tools/alloy/work_trace_host_check.gd"

# Each phase is an independent labelled fixture source. Bracket the existing
# presenter's synchronous signal handler, without changing the live client.
const NAME := "vdu_tex_ice"
var _phase := 0
var _ordinal := 0
var _open := 0

func _before_publication(id: int, _model: Node3D, restore: bool, name: String, _start: Variant) -> void:
	if not _phase or restore or name != NAME: return
	_ordinal += 1
	_open = Recorder.begin("fixture.publish", id, int(_world.desired[id].object.nativeLifetime),
			_phase + _ordinal, 1, NAME, "ice_lookup_check")

func _after_publication(id: int, model: Node3D, _restore: bool, _name: String, _start: Variant) -> void:
	if not _open: return
	Recorder.end(_open,"returned")
	_open = 0
	# Interrupt the real placement before the selector attaches its winner.
	# Each action invalidates the first submission without changing the node.
	if _ordinal != 1: return
	if _phase == 310:
		_world.alloy_program_texture.emit(id, model, true, "", null)
		_ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, id, ""))
	elif _phase == 510:
		_check(_presenter._remove_actor(id) and _presenter._sync_actors(_world, 0.0), _presenter._fault)
		_ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, id, NAME))

func _open_pose() -> bool:
	_world.alloy_program_texture.connect(_before_publication)
	if not super._open_pose(): return false
	_world.alloy_program_texture.connect(_after_publication)
	return true

func _pair(control: bool) -> bool:
	for id: int in [WIZARD_ID, TRANSFER_ID]:
		_phase = (100 if control else 200) + (10 if id == WIZARD_ID else 20)
		_ordinal = 0
		var actor = _world.instances[id]
		var before: int = actor.get_instance_id()
		if control:
			_world.alloy_program_texture.emit(id, actor, false, NAME, null)
			if not _ok(ClassDB.class_call_static(BACKEND, &"check_program_texture", GENERATION, id, NAME)): return false
		else:
			if not _event(id, ICE, "A") or not _expect(id, NAME): return false
		if not _check(_open == 0 and before == _world.instances[id].get_instance_id(), "changed owner"): return false
		print("ICE owner=", id, " control=", control, " publications=", _ordinal, " inputs=", actor.renderer_alpha_primary_models.size())
		_phase = 0
	for id: int in [TRANSFER_ID, WIZARD_ID]:
		if control:
			_world.alloy_program_texture.emit(id, _world.instances[id], true, "", null)
		elif not _event(id, ICE, "D"): return false
		if not _expect(id): return false
	return true

# Derive the expected fan-out before the first ice event. This uses a fork of
# the installed gameplay catalog, independently of CX replacement results.
# For this specific fixture every mesh leaves its diffuse slot overridable.
func _read_inputs() -> bool:
	var catalog = _catalog.fork()
	for id: int in [WIZARD_ID, TRANSFER_ID]:
		var life := int(_world.desired[id].object.nativeLifetime)
		var slots := 0
		var visible := 0
		var owners := 0
		for piece: Dictionary in _world.alloy_creature_models[id]:
			var name: String = piece.model
			var model := preload("res://systems/native_data/actor_model.gd").new().parse(catalog.get_resource(name, 2002))
			if not _check(model.has("nodes"), "Missing model data " + name): return false
			var graft := bool(piece.get("graft", false))
			if not graft: owners += 1
			Recorder.event("fixture.input", id, life, -1, -1, name, "ice_lookup_check", "graft" if graft else "owner")
			for node in model.nodes:
				if node.mesh.is_empty(): continue
				slots += 1
				var render := bool(node.mesh.get("render", false))
				if render: visible += 1
				Recorder.event("fixture.slot", id, life, -1, -1, name, "ice_lookup_check", "visible" if render else "hidden")
		print("ICE prediction owner=", id, " roots=", owners, " meshes=", slots, " render=", visible, " recheck calls=", 6 * slots)
		if not _check(slots == 25 and visible == 14 and owners == (5 if id == WIZARD_ID else 6),
				"Unexpected model set for ice prediction"): return false
	# The only available image in the stock fixture is TGA. Check this
	# precondition without submitting a texture request to the CX registry.
	for kind in [2072, 2022, 2073, 2033, 2059, 3]:
		if not _check((catalog.resource_kind(NAME, kind) != 0) == (kind == 3),
				"Unexpected ice resource type " + str(kind)): return false
	return true

func _check_reattach() -> bool:
	for phase in [310, 510]:
		_phase = phase
		_ordinal = 0
		var actor = _world.instances[WIZARD_ID]
		if not _event(WIZARD_ID, ICE, "A") or not _expect(WIZARD_ID, NAME): return false
		var entry: Dictionary = _fx.entries[_fx.next_effect]
		if not _check(_ordinal == 2 and _open == 0 and not entry.has("texture_start")
				and actor == _world.instances[WIZARD_ID], "Invalid initial attachment"): return false
		if phase == 310:
			# A later genuine attachment must recheck the same resource.
			_phase = 410
			_ordinal = 0
			entry.runtime.detach_models()
			_fx.select_actor(WIZARD_ID)
			if not _check(_ordinal == 1 and _open == 0, "Missing later attachment"): return false
			if not _expect(WIZARD_ID, NAME): return false
		_phase = 0
		if not _event(WIZARD_ID, ICE, "D") or not _expect(WIZARD_ID): return false
	return not _failed

func _retained_scenery() -> bool:
	if not _read_inputs(): return false
	# No other ice application precedes either cold trial. Start both actors
	# under the same mounted catalog, then retire the override in reverse.
	var direct := not OS.get_cmdline_user_args().has("--natural-first")
	if not _pair(direct) or not _pair(not direct) or not _check_reattach(): return false
	print("ICE shared pair verified")
	return true
