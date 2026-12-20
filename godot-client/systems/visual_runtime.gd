extends Node

const Phases = preload("res://systems/visual_phases.gd")
const Clock = preload("res://systems/visual_clock.gd")
const NativeEffectAudio = preload("res://systems/native_render/effect_audio.gd")
const Beam = preload("res://systems/visual_beam.gd")
const AlphaProgram=preload("res://systems/native_render/visibility/alpha_program.gd")
const ColorProgram=preload("res://systems/native_data/visual_color_program.gd")
enum AlphaPublication { ATTACH, UPDATE, STOP }

var manager
var effect_id := 0
var definition: Dictionary
var state: Dictionary
var phase
var clock
var models: Dictionary = {}
var closed := false
var beam_signature: Array = []
var pending_geometry := 0
var _geometry_anchors: Dictionary = {}
var color_first := Vector3.ZERO
var color_second := Vector3.ZERO
var _ordinary_phase_host_read := false
var _target_id := -1
var _target_token := 0
var _duration_id := -1
var _duration_type := 0
var _color_period := 0
var _alpha_parameters: Dictionary = {}

func configure(owner, id: int, data: Dictionary) -> bool:
	manager = owner
	var owner_script: Script = owner.get_script()
	_ordinary_phase_host_read = owner_script != null and owner_script.resource_path == "res://systems/native_render/effect_world.gd" and owner.client == owner
	effect_id = id
	definition = data
	state = data.state.duplicate(true)
	var handles := {}
	for index in 3:
		var row: Variant = state.models88[index]
		if row == null:
			continue
		if not handles.has(int(row.id)):
			handles[int(row.id)] = _new_model(str(row.resource))
		state.models88[index] = handles[int(row.id)]
	var p := {
		"clientObject": _view,
		"renderObject": func(view): return view,
		"playAnimation": _play,
		"animationInfo": func(model, clip): return {"length": model.clip_length(clip) if is_instance_valid(model) else 0.0},
		"programType": func(_effect, id): return _type(id),
		"loadProgram": _load_program,
		"clearProgram": _clear_program,
		"startProgram": _start_program,
		"stopProgram": _stop_program,
		"currentProgram": func(_effect): return current_program(),
		"updateProgram": _update_program,
		"detachProcedural": func(model, _a, _b, _c): _unparent(model),
		"unsceneProcedural": func(model, _scene): _unscene(model),
		"destroyProcedural": func(model, _flags): _destroy(model),
		"setParent": func(model, _parent, _name, _flags): _unparent(model),
		"setScene": func(model, _scene): _unscene(model),
		"destroyModel": func(model, _flags): _destroy(model),
		"destroyControllers": func(_controllers): pass,
		"detach": func(_effect): detach_models(),
		"visualString": func(_id, column): return definition.visual.string.get(column, {"found": false, "value": ""}),
		"visualInt": func(_id, column): return definition.visual.integer.get(column, {"found": false, "value": 0}),
		"visualFloat": func(_id, column): return definition.visual.float.get(column, {"found": false, "value": 0}),
		"controlledClient": func(): return manager.client,
		"shakeOnce": func(_client, _delay): _diagnose("visual.camera-shake-unimplemented", "once"),
		"shakeLoop": func(_client, _delay, _duration): _diagnose("visual.camera-shake-unimplemented", "loop"),
		"positionalSound": func(name, position, height, priority, delay, volume): manager.client.world_audio.one_shot(name,position,height,priority,delay,volume,effect_id),
		"createSound": func(name):return manager.client.world_audio.create_sound(name,effect_id),
		"soundSetting": func(sound, name, value): manager.client.world_audio.setting(sound,name,value),
		"playSound": func(sound): manager.client.world_audio.play(sound),
		"stopSound": func(sound): manager.client.world_audio.stop(sound),
		"destroySound": func(sound, _flags): manager.client.world_audio.destroy(sound),
		"updateSound": func(sound, position, _flags): manager.client.world_audio.move(sound,position),
	}
	phase = Phases.new(state, p)
	if _ordinary_phase_host_read:
		# These values come from immutable native definitions. The clock and
		# the host lookup itself remain private to this target and lifetime.
		_target_id = int(state.target54)
		_target_token = int(definition.hosts.get(str(_target_id), {}).get("privateToken", 0))
		_duration_id = int(state.programsD0[1]) & 65535
		_duration_type = _type(_duration_id)
		_color_period = int(_query(_duration_id, "integer", "param7"))
		if _duration_type == 5:
			var duration := _program(_duration_id)
			if duration.is_read_only():
				_alpha_parameters = AlphaProgram.duration_parameters(duration)
		if _duration_type != 5 and _duration_type != 6:
			phase.passive_duration_id = _duration_id
	var audio = manager.client.world_audio
	if is_instance_valid(audio) and audio.get_script() == NativeEffectAudio:
		phase.clock_host_position = _phase_host_position
		phase.clock_sound_position = audio.move_visual_clock
	clock = Clock.new()
	add_child(clock)
	clock.configure(phase)
	if ClassDB.class_exists("NwnParticleKernel") and ClassDB.class_has_method("NwnParticleKernel","advance_quiet_visual_clock"):
		clock.quiet_host_available=_phase_host_available
	clock.set_process(false) # The physical effect list advances clocks in order.
	return true

func _diagnose(code: String, detail: String) -> void:
	manager.diagnose(code, detail, effect_id)

func _new_model(resource: String):
	var model = manager.create_model(effect_id, resource)
	if model != null:
		if _ordinary_phase_host_read and definition.has("effect_channels"):
			model.configure_effect_transform(definition.effect_channels, null)
		models[model.get_instance_id()] = model
		model.visible = false
	return model

func _destroy(model) -> void:
	if not is_instance_valid(model):
		return
	var id: int = model.get_instance_id()
	if not models.has(id):
		return
	models.erase(id)
	manager.release_model(model)

func _unparent(model) -> void:
	if is_instance_valid(model):
		model.detach()

func _unscene(model) -> void:
	if is_instance_valid(model):
		model.visible = false

func _view(id: int) -> Variant:
	var row: Dictionary = definition.get("hosts", {}).get(str(id), {})
	var token := int(row.get("privateToken",0))
	var pivot: Node3D = manager.host(id,token)
	if pivot == null: return null
	var position: Vector3 = pivot.global_position
	return {"id": id, "privateToken":token, "type": int(row.get("type", 5)), "prefix": str(row.get("prefix", "")), "position38": [position.x, -position.z, position.y]}

func _host_token(id: int) -> int:
	if _ordinary_phase_host_read and id == _target_id:
		return _target_token
	return int(definition.get("hosts", {}).get(str(id), {}).get("privateToken", 0))

func _phase_host_position(id: int) -> Variant:
	var pivot: Node3D = manager.host(id, _host_token(id))
	# 0x140971a80 resolves the render object before program dispatch. Its
	# coordinates are consumed later, after the model callbacks. Keep the
	# live handle for native audio and avoid sampling silent objects.
	if _ordinary_phase_host_read: return pivot
	return pivot.global_position if pivot != null else null

func _phase_host_available(id: int) -> bool:
	return manager.host(id, _host_token(id)) != null

func _anchor(view: Dictionary, name: String) -> Node3D:
	return manager.anchor(int(view.id),int(view.get("privateToken",0)),name)

func _attach(model, view: Dictionary, name: String, flags: int, retry: bool = false) -> Node3D:
	if not is_instance_valid(model):
		return null
	var anchor := _anchor(view, name)
	if not is_instance_valid(anchor) or not anchor.is_inside_tree() or anchor.is_queued_for_deletion():
		if retry: return null
		model.detach()
		model.visible = false
		_diagnose("visual.native-anchor-unavailable", "%s/%s" % [view.id, name])
		return null
	model.attach_to(anchor, flags)
	model.visible = true
	return anchor

func _slot_anchor(view: Dictionary, index: int) -> String:
	if view.type == 9:
		return view.prefix + ["_ground", "_impact", "_head_hit"][index]
	if view.type == 10:
		return view.prefix + ["grnd", "impc", "hhit"][index]
	return ["root", "impact", "head"][index]

# The player can retain its identity while the rig replaces individual Parts.
# Invalidate only the affected slot. The next ordinary effect walk re-resolves
# it under the current owner and disclosure, without restarting its program.
func _part_exiting(index: int) -> void:
	_geometry_anchors.erase(index)
	if closed or not state.attached114: return
	var model = state.models88[index]
	if not is_instance_valid(model): return
	model.detach()
	model.visible = false
	pending_geometry |= 1 << index
	manager.record_player_effect(effect_id, "anchor-lost", index)

func _clear_geometry_anchors() -> void:
	for index in _geometry_anchors:
		var anchor: Node3D = _geometry_anchors[index]
		if is_instance_valid(anchor):
			anchor.tree_exiting.disconnect(_part_exiting.bind(index))
	_geometry_anchors.clear()
	pending_geometry = 0

func _geometry(view: Dictionary, retry: bool = false) -> void:
	if not retry: _clear_geometry_anchors()
	for index in 3:
		if retry and not (pending_geometry & (1 << index)): continue
		pending_geometry &= ~(1 << index)
		var model = state.models88[index]
		if not is_instance_valid(model):
			continue
		var part := _attach(model, view, _slot_anchor(view, index), 0 if state.orient120 else 3, retry)
		if _ordinary_phase_host_read and _target_token == 0:
			if part == null:
				pending_geometry |= 1 << index
				if not retry: manager.record_player_effect(effect_id, "anchor-missing", index)
				continue
			_geometry_anchors[index] = part
			if retry: manager.record_player_effect(effect_id, "anchor-restored", index)
			part.tree_exiting.connect(_part_exiting.bind(index), CONNECT_ONE_SHOT)
		if not state.orient120:
			model.reset_part_world_orientation("root")

func begin() -> void:
	clock.start()
	place_models()
	detach_models()

func place_models() -> void:
	if state.updateProgramD8:
		return
	var view: Variant = _view(int(state.target54))
	if view == null:
		return
	_geometry(view)
	if is_instance_valid(state.proceduralB8):
		_attach(state.proceduralB8, view, _slot_anchor(view, 0), 0)
	state.updateProgramD8 = 1
	state.attached114 = 1
	_start_program(state, current_program())
	_diagnose("visual.renderer-controller-parity-pending", "ASCII/inherited light controllers, native light admission/fades, depth/blend pipeline and specialized finalization pending")

func attach_models() -> void:
	var view: Variant = _view(int(state.target54))
	if view == null: return
	var texture_only: bool = definition.get("alloy_actor_texture", false) and _type(current_program()) == 1 and models.is_empty()
	if not texture_only and not definition.get("alloy_view_programs", {}).has(current_program()) and _anchor(view, "root") == null:
		return
	if _ordinary_phase_host_read and not state.attached114:
		manager.phase_admissions.erase(_target_id)
	state.attached114 = 1
	_geometry(view)
	var type := _type(current_program())
	if type == 4:
		_attach_type4(view)
	elif type == 7:
		_attach_beam()
	elif type == 5:
		_alpha_apply(AlphaProgram.attach(_alpha_state(),_program(current_program()),_view(int(state.target54))!=null))
	elif type == 1:
		_publish_actor_program(current_program(),type,true)
	elif type == 6:
		# Stock 0x14096f655 republishes the last sample on model rebind.
		var rgb: Array = state.vector18
		_publish_program_color(Vector3(float(rgb[0]), float(rgb[1]), float(rgb[2])))
	elif type in [2, 3]:
		_diagnose("visual.program-attach-unimplemented", str(type))
	elif is_instance_valid(state.proceduralB8):
		_attach(state.proceduralB8, view, str(state.targetAnchor38), 0)

func _detach_geometry() -> void:
	_clear_geometry_anchors()
	for model in state.models88:
		_unparent(model)
		_unscene(model)
	_unparent(state.proceduralB8)
	_unscene(state.proceduralB8)

func detach_models() -> void:
	if _ordinary_phase_host_read and state.attached114:
		manager.phase_admissions.erase(_target_id)
	state.attached114 = 0
	_detach_geometry()

func suspend_presentation() -> void:
	# 0x14096c4e0 detaches the render objects first, calls the current
	# program stop with D8 still set, then clears both admission fields.
	if not state.updateProgramD8: return
	_detach_geometry()
	_stop_program(state, current_program())
	state.updateProgramD8 = 0
	state.attached114 = 0
	manager.phase_admissions.erase(_target_id)

func current_program() -> int:
	var active := int(state.programPhaseFa) & 255
	return int(state.programsD0[active - 1]) & 65535 if active >= 1 and active <= 3 else 65535

func _program(id: int) -> Dictionary:
	return definition.programs.get(str(id & 65535), {})

func _type(id: int) -> int:
	return int(_program(id).get("type", {}).get("value", 0)) & 255

func _query(id: int, kind: String, column: String, fallback: Variant = 0) -> Variant:
	return _program(id).get(kind, {}).get(column, {}).get("value", fallback)

func _load_program(_effect: Dictionary, id: int) -> int:
	var type := _type(id)
	if definition.get("alloy_view_programs", {}).has(id):
		# The program has no Godot procedural model. The physical owner
		# is admitted after its target by the native scene publisher.
		return 1
	if type in [4, 7, 12]:
		var resource: Variant = _program(id).get("resource")
		state.proceduralB8 = _new_model(str(resource)) if resource != null else null
		if type == 4 and is_instance_valid(state.proceduralB8) and manager.has_method("register_carried_light"):
			manager.register_carried_light(state.proceduralB8)
		return 1 if is_instance_valid(state.proceduralB8) else 0
	if type == 5:
		_alpha_apply(AlphaProgram.load_program(_alpha_state(),_program(id)))
	return 1

func _alpha_state() -> Dictionary:
	return {"alpha_word":AlphaProgram.word(float(state.field100)),"minimum_word":AlphaProgram.word(float(state.field104)),"counter_ms":int(state.programRemainingCc)&0xffffffff,"phase":state.get("alphaPhaseFb",0)}

func _alpha_store(value: Dictionary) -> void:
	state.field100=AlphaProgram.scalar(int(value.alpha_word));state.field104=AlphaProgram.scalar(int(value.minimum_word))
	state.programRemainingCc=int(value.counter_ms);state.alphaPhaseFb=int(value.phase)

func _alpha_apply(result: Dictionary, publication: AlphaPublication = AlphaPublication.ATTACH) -> void:
	if not result.get("available",false):
		_diagnose("visual.alpha-state-unavailable",str(result.get("reason","unknown")));return
	if result.get("state") is Dictionary and not result.state.is_empty():_alpha_store(result.state)
	if not result.get("commands",[]).is_empty():
		if manager.has_method("alpha_commands"):
			var target := int(state.target54)
			var token := _host_token(target)
			var published: Dictionary
			if publication==AlphaPublication.STOP and manager.has_method("stop_alpha_commands"):
				published = manager.stop_alpha_commands(effect_id,target,token,result.commands)
			elif publication==AlphaPublication.UPDATE and manager.has_method("update_alpha_commands"):
				published = manager.update_alpha_commands(effect_id,target,token,result.commands)
			else:
				published = manager.alpha_commands(effect_id,target,token,result.commands)
			if not published.get("available",false):_diagnose("visual.alpha-renderer-unavailable",str(published.get("reason","unknown")))
		else:_diagnose("visual.alpha-renderer-unavailable","This visual manager has no native alpha endpoint")
	# Publication can reenter and alter the live counter. Add the existing
	# whole-millisecond clock delta only after the ordered renderer commands.
	if result.get("counter_delta_after_publish")!=null:
		var completed:=AlphaProgram.complete_update(_alpha_state(),result.counter_delta_after_publish)
		if not completed.is_empty():_alpha_store(completed)

func _publish_program_color(value: Variant) -> void:
	if not manager.has_method("color_highlight_command"):
		_diagnose("visual.color-renderer-unavailable", "Missing native color endpoint")
		return
	var target := int(state.target54)
	var token := _host_token(target)
	manager.color_highlight_command(effect_id, target, token, value)

func _constant_alpha_update(program: Dictionary, delta_ms: int) -> bool:
	# A zero period republishes the existing alpha without changing the clock.
	var parameters: Variant = program.get("integer")
	if not parameters is Dictionary:
		return false
	var period: Variant = parameters.get("param5")
	if not period is Dictionary or not period.get("found") is bool or not period.found:
		return false
	var value: Variant = period.get("value")
	if not (value is int or value is float) or value != 0:
		return false
	var alpha: Variant = state.field100
	var minimum: Variant = state.field104
	var counter: Variant = state.programRemainingCc
	var phase_value: Variant = state.get("alphaPhaseFb")
	if not alpha is float or not minimum is float or not counter is int or not phase_value is int:
		return false
	if delta_ms < 0 or delta_ms > 0xffffffff or counter < 0 or counter > 0xffffffff or phase_value < 0 or phase_value > 255:
		return false
	# The old state copy round-trips these fields through f32. Keep it when
	# either value would change or cannot be compared.
	var canonical := Color(alpha, minimum, 0.0, 0.0)
	if alpha != canonical.r or minimum != canonical.g:
		return false
	var target := int(state.target54)
	if _host_token(target) != 0:
		return false
	if manager.host(target, 0) != null:
		_alpha_apply({"available": true, "commands": [{"kind": "set_alpha", "scope": 255,
			"alpha_word": AlphaProgram.word(alpha)}]},AlphaPublication.UPDATE)
	return true

func _update_program(_effect: Dictionary,id: int,delta_ms: int) -> void:
	var type := _duration_type if id == _duration_id else _type(id)
	if type == 5:
		# The dispatcher chooses a type using the current program. Both
		# parameter lookups inside 0x140971e10 use the duration word at D2,
		# including when this tick belongs to impact or cessation.
		var duration := (int(state.programsD0[1]) & 65535) if _ordinary_phase_host_read else id
		var program := _program(duration)
		if _ordinary_phase_host_read and duration == 65535:
			# An absent duration row leaves the period initialized to zero.
			program = {"integer":{}}
		if not _ordinary_phase_host_read or not _constant_alpha_update(program, delta_ms):
			_alpha_apply(AlphaProgram.update(_alpha_state(),program,delta_ms,_phase_host_available(int(state.target54))),AlphaPublication.UPDATE)
	elif type == 6 and _phase_host_available(int(state.target54)):
		# The stock update reads Param7 from the duration row, even when
		# the current phase selected type 6 through its impact/stop row.
		var duration := int(state.programsD0[1])
		var period := _color_period if duration == _duration_id else int(_query(duration, "integer", "param7"))
		var rgb := ColorProgram.sample(state, color_first, color_second, period)
		_publish_program_color(rgb)
		# The model callback can reenter before the DWORD ADD at 0x1409722df.
		state.programRemainingCc = (int(state.programRemainingCc) + delta_ms) & 0xffffffff

func update_bound_alpha(step: int) -> void:
	# Bound, public phase 2 only. The owner resolved the current target.
	# Table cells belong to the immutable duration row. Keep only decoded
	# constants here, never a command, mutable clock or presentation result.
	if _alpha_parameters.is_empty() or not state.alphaPhaseFb is int or state.alphaPhaseFb < 0 or state.alphaPhaseFb > 255:
		_update_program(state, _duration_id, step)
		return
	var result: Dictionary = {"available":true}
	var current := _alpha_state()
	if _alpha_parameters.period != 0:
		AlphaProgram.advance_pulse(current, _alpha_parameters.period, _alpha_parameters.maximum)
		result.counter_delta_after_publish = step
	result.state = current
	result.commands = [{"kind":"set_alpha", "scope":255, "alpha_word":current.alpha_word}]
	_alpha_apply(result, AlphaPublication.UPDATE)

func _release_view_light() -> void:
	if definition.has("alloy_view_programs"): manager.alloy_view_lights.erase(effect_id)

func _clear_program(_effect: Dictionary) -> void:
	_release_view_light()
	beam_signature.clear()
	if is_instance_valid(state.proceduralB8):
		_unparent(state.proceduralB8)
		_unscene(state.proceduralB8)
		_destroy(state.proceduralB8)
	state.proceduralB8 = null

func _play(model, name: String, speed: float, flags: int, time: float) -> int:
	if not is_instance_valid(model):
		return 0
	var result: bool = model.play_effect_clip(name, speed, flags, time)
	if result and not model.playback_limitations.is_empty():
		_diagnose("visual.single-clip-profile", "original stacked runs/blend weights still pending")
	return 1 if result else 0

func type4_head(view: Dictionary) -> String:
	return "headconjure" if view.type == 5 else (view.prefix + "_head_hit" if view.type == 9 else (view.prefix + "hhit" if view.type == 10 else ""))

func type4_offset(view: Dictionary) -> Vector2:
	return Vector2(0.75, 0.5) if view.type == 5 else Vector2(0.375, 0.25)

func _attach_type4(view: Dictionary) -> void:
	var model = state.proceduralB8
	if not is_instance_valid(model):
		return
	var name := type4_head(view)
	var offset := type4_offset(view)
	var position := [0.0, 0.0, 0.0]
	var quaternion := [1.0, 0.0, 0.0, 0.0]
	if name != "":
		var node := _anchor(view, name)
		if node != null:
			position = [node.position.x, -node.position.z, node.position.y]
			quaternion = [node.quaternion.w, node.quaternion.x, -node.quaternion.z, node.quaternion.y]
		position[1] = Phases.f32(Phases.f32(position[1]) + offset.x)
		position[2] = Phases.f32(Phases.f32(position[2]) + offset.y)
	model.set_part_local_pose("root", position, quaternion)
	_attach(model, view, _slot_anchor(view, 0), 0)

func _start_program(_effect: Dictionary, id: int) -> void:
	if not state.updateProgramD8:
		return
	var type := _type(id)
	var view_light: bool = definition.get("alloy_view_programs", {}).has(id)
	if not view_light: _release_view_light()
	if type == 4 and (view_light or is_instance_valid(state.proceduralB8)):
		var view: Variant = _view(int(state.target54))
		if view == null:
			return
		if _ordinary_phase_host_read:
			manager.phase_admissions.erase(_target_id)
		state.field110 = int(_query(id, "integer", "param5"))
		state.scope10c = int(_query(id, "integer", "param4")) & 255
		state.shadow108 = 1 if int(_query(id, "integer", "param3")) != 0 else 0
		if view_light:
			_release_view_light()
			manager.alloy_view_lights[effect_id] = self
			return
		_attach_type4(view)
		_play(state.proceduralB8, str(_query(id, "string", "param1", "")), float(_query(id, "float", "param2")), 3, 0)
		if int(_query(id, "integer", "param6")):
			_diagnose("visual.selected-view-gui-unimplemented", "native view context registration pending")
	elif type == 7 and is_instance_valid(state.proceduralB8):
		Beam.start(state,id,_beam_providers())
		beam_signature = _beam_signature()
	elif type == 5:
		_alpha_apply(AlphaProgram.attach(_alpha_state(),_program(id),_view(int(state.target54))!=null))
	elif type == 6:
		# Stock 0x14096b200 loads endpoints without resetting the accumulator,
		# direction or last published sample.
		color_first = Vector3(
			Phases.f32(float(_query(id, "float", "param1"))),
			Phases.f32(float(_query(id, "float", "param2"))),
			Phases.f32(float(_query(id, "float", "param3"))))
		color_second = Vector3(
			Phases.f32(float(_query(id, "float", "param4"))),
			Phases.f32(float(_query(id, "float", "param5"))),
			Phases.f32(float(_query(id, "float", "param6"))))
	elif type in [1,8,9]:
		_publish_actor_program(id,type,true)
	elif type >= 1 and type <= 13:
		_diagnose("visual.program-start-unimplemented", str(type))

func _publish_actor_program(id: int,type: int,active: bool) -> void:
	if not manager.has_method("actor_gore_program"):
		_diagnose("visual.actor-program-unavailable",str(type))
		return
	var target:=int(state.target54)
	var token:=int(definition.get("hosts",{}).get(str(target),{}).get("privateToken",0))
	var result: Dictionary=manager.actor_gore_program(effect_id,target,token,type,_program(id),active)
	if not result.available: _diagnose("visual.actor-program-unavailable",str(result.reason))

func _stop_program(_effect: Dictionary, id: int) -> void:
	if not state.updateProgramD8:
		return
	if _type(id) == 7:
		Beam.stop(state,_beam_providers());beam_signature.clear()
	elif _type(id) == 4:
		_release_view_light()
		_unparent(state.proceduralB8)
		_unscene(state.proceduralB8)
	elif _type(id) == 5:
		_alpha_apply(AlphaProgram.stop(_program(id),bool(state.updateProgramD8),_view(int(state.target54))!=null),AlphaPublication.STOP)
	elif _type(id) == 6:
		_publish_program_color(null)
	elif _type(id) == 1:
		_publish_actor_program(id,1,false)
	elif _type(id) in [8,9]:
		pass # Both original phase-stop switch cells select the common return.
	elif _type(id) >= 1 and _type(id) <= 13:
		_diagnose("visual.program-stop-unimplemented", str(_type(id)))

func _beam_providers() -> Dictionary:
	return {"clientObject":_view,"renderObject":func(view):return view,"modelHandle":func(view,_part,_mode):return view if _anchor(view,"root") != null else null,
		"setParent":func(model,parent,name,flags):
			if not is_instance_valid(model):return
			if parent == null:model.detach();return
			_attach(model,parent,str(name),int(flags)),
		"reattachReferences":func(model,target,name):
			if not is_instance_valid(model):return
			var anchor: Node3D = _anchor(target,name) if target != null else null
			if target != null and anchor == null:model.visible = false;_diagnose("visual.beam-target-anchor-unavailable",str(name));return
			if not model.reattach_references(anchor):model.visible = false;_diagnose("visual.beam-reference-graph-unavailable",str(name)),
		"programString":func(id,column):return _program(id).get("string",{}).get(column,{"found":false,"value":""}),"playAnimation":_play,"setScene":func(model,_scene):_unscene(model)}

func _beam_signature() -> Array:
	if not is_instance_valid(state.proceduralB8):return []
	var target = _view(int(state.target54));var source = _view(int(state.source58))
	if target == null or source == null:return []
	var from := _anchor(source,str(state.sourceAnchor28));var to := _anchor(target,str(state.targetAnchor38))
	if not is_instance_valid(from) or not is_instance_valid(to):return []
	var signature: Array=[state.proceduralB8.get_instance_id(),from.get_instance_id(),to.get_instance_id()]
	if state.proceduralB8.has_method("reference_binding_signature"): signature.append(state.proceduralB8.reference_binding_signature())
	return signature

func _attach_beam() -> void:
	Beam.attach(state,_beam_providers());beam_signature = _beam_signature()

func refresh_bindings() -> void:
	if pending_geometry and state.attached114 and state.updateProgramD8 and not state.finishedF4:
		var view: Variant = _view(_target_id)
		if view != null: _geometry(view, true)
	if not state.attached114 or not is_instance_valid(state.proceduralB8) or _type(current_program()) != 7:return
	var signature := _beam_signature()
	if signature.is_empty():
		state.proceduralB8.detach();state.proceduralB8.visible = false;beam_signature.clear();return
	if signature != beam_signature:_attach_beam()

func close() -> void:
	if closed:
		return
	closed = true
	_release_view_light()
	_clear_geometry_anchors()
	if clock != null:
		clock.close()
	for model in models.values().duplicate():
		_destroy(model)
	models.clear()
	queue_free()
