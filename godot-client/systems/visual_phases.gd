extends RefCounted

# Native-frame counterpart of visual_phase_control.js / visual_phase_update.js.
# Field offsets retain the reviewed original owner identity. Assets, playback,
# placement/programs and audio remain explicit synchronous platform providers.
var state: Dictionary
var providers: Dictionary
var disposed := false
var clock_host_position: Callable
var clock_sound_position: Callable
var passive_duration_id := -1
var _direct_programs := false
static var scalar_values:=preload("res://systems/native_data/scalar_representation.gd").configured()

func _init(value: Dictionary, services: Dictionary) -> void:
	# A derived phase can override _word and change a later slot.
	var script: Script = get_script()
	_direct_programs = script != null and script.get_base_script() == null
	state = value
	providers = services

static func constructor_state() -> Dictionary:
	return {"vector18": [0, 0, 0], "sourceAnchor28": "", "targetAnchor38": "", "point48": [0, 0, 0], "target54": 0x7f000000, "source58": 0x7f000000,
		"modelRemaining5c": [0, 0, 0], "modelStates68": [0, 0, 0], "models88": [null, null, null], "extraModelsA0": [null, null, null], "proceduralB8": null,
		"retireRemainingC0": [0, 0, 0], "programRemainingCc": 0, "programsD0": [0, 0, 0], "updateProgramD8": 0, "retiredDc": [0, 0, 0], "retiringE8": 0,
		"closedEc": 0, "startedF0": 0, "finishedF4": 0, "visualF8": 0, "programPhaseFa": 0, "alphaPhaseFb": 0, "durationFc": 0, "field100": 1, "field104": 0, "shadow108": 0,
		"scope10c": 0, "programType10d": 0, "field110": 0, "attached114": 0, "sound118": null, "orient120": 0, "controllers128": null}

static func f32(value: float) -> float:
	return Color(value,0,0,0).r if scalar_values else PackedFloat32Array([value])[0]

static func milliseconds_long(seconds: float) -> int:
	var value := f32(f32(seconds) * 1000.0)
	# CVTTSS2SI is a signed 64-bit conversion followed by a low-DWORD store.
	if not is_finite(value) or value < -9223372036854775808.0 or value >= 9223372036854775808.0:
		return -9223372036854775807 - 1
	return int(value)

static func milliseconds(seconds: float) -> int:
	return milliseconds_long(seconds) & 0xffffffff

# Per-slot lifetime. A missing impact on a lasting effect starts duration
# immediately. A played impact that rounds down to zero has no expiry tick.
static func starts_in_duration(played: bool, duration: int) -> bool:
	return not played and (duration & 255) == 1

static func impact_time(played: bool, length: float) -> int:
	return milliseconds(length) if played else 1000

static func model_time_left(remaining: int, delta: int) -> int:
	return ((remaining - delta) & 0xffffffff) if remaining > delta else 0

func _call(method: String, args: Array = []) -> Variant:
	assert(providers.has(method), "Native visual provider unavailable: " + method)
	return providers[method].callv(args)

func _word(index: int) -> int:
	return int(state.programsD0[index]) & 65535

func _render() -> Variant:
	var target: Variant = _call("clientObject", [state.target54])
	return _call("renderObject", [target]) if target != null else null

func _visual_string(column: String) -> String:
	var entry: Dictionary = _call("visualString", [int(state.visualF8) & 65535, column])
	return str(entry.value) if entry.found else ""

# The same game mixer serves the area and CX's separately owned NUI effects.
static func positional_sound(play: Callable, name: String, position: Array) -> Variant:
	return play.call(name, position.map(func(value): return f32(float(value))), f32(1.5), 11, 0, 0)

static func configure_duration(sound: Variant, setting: Callable) -> void:
	setting.call(sound, "setting1401d9e90", 1)
	setting.call(sound, "setting1401da060", 11)
	setting.call(sound, "setting1401d9f90", 1)

# Start/restart140970e20..14097152b. No browser or network tick owns this clock.
func start() -> void:
	if disposed or not state.closedEc or state.finishedF4:
		return
	state.startedF0 = 1
	for index in 3:
		state.modelRemaining5c[index] = 0
		var model: Variant = state.models88[index]
		if model == null:
			continue
		var played := bool(_call("playAnimation", [model, "impact", 1, 1, 0]))
		if starts_in_duration(played, int(state.durationFc)):
			state.modelStates68[index] = 2
			_call("playAnimation", [state.models88[index], "duration", 1, 0, 0])
		else:
			state.modelStates68[index] = 1
			var length := 0.0
			if played:
				var info: Dictionary = _call("animationInfo", [state.models88[index], "impact"])
				length = float(info.length)
			state.modelRemaining5c[index] = impact_time(played, length)
	state.programPhaseFa = 0
	for index in 3:
		if _word(index) != 65535:
			_call("clearProgram", [state])
			_call("loadProgram", [state, _word(index)])
			_call("startProgram", [state, _word(index)])
			state.programPhaseFa = index + 1
			state.programType10d = int(_call("programType", [state, _word(index)])) & 255
			break
	if (int(state.scope10c) & 255) == 0:
		var type: Dictionary = _call("visualInt", [int(state.visualF8) & 65535, "ShakeType"])
		var duration: Dictionary = _call("visualFloat", [int(state.visualF8) & 65535, "ShakeDuration"])
		var delay: Dictionary = _call("visualFloat", [int(state.visualF8) & 65535, "ShakeDelay"])
		var kind := int(type.value) if type.found else 0
		var seconds := f32(float(duration.value)) if duration.found else 0.0
		var wait := f32(float(delay.value)) if delay.found else 0.0
		if _call("controlledClient") != null:
			if kind == 1:
				_call("shakeOnce", [_call("controlledClient"), milliseconds_long(wait)])
			elif kind == 2:
				_call("shakeLoop", [_call("controlledClient"), milliseconds_long(wait), milliseconds_long(seconds)])
	var render: Variant = _render()
	var impact := _visual_string("SoundImpact")
	var duration_sound := _visual_string("SoundDuration")
	if render != null:
		positional_sound(providers.positionalSound, impact, render.position38)
	state.sound118 = _call("createSound", [duration_sound])
	if state.sound118 != null:
		configure_duration(state.sound118, providers.soundSetting)
		_call("playSound", [state.sound118])
	state.closedEc = 0

# Stop/cessation140971530..140971955. Preserve writes to retirement slot ZERO
# inside every physical model iteration; do not regularize this native quirk.
func stop(requested: int = 1) -> void:
	if disposed:
		return
	state.finishedF4 = requested
	if state.closedEc:
		return
	state.closedEc = 1
	var played := false
	for index in 3:
		state.modelRemaining5c[index] = 0
		var model: Variant = state.models88[index]
		if model == null:
			continue
		var info: Dictionary = _call("animationInfo", [model, "cessation"])
		if _call("playAnimation", [state.models88[index], "cessation", 1, 1, 0]):
			state.modelStates68[index] = 3
			var length := milliseconds(float(info.length))
			state.modelRemaining5c[index] = length
			state.retireRemainingC0[0] = (length + 3000) & 0xffffffff
			played = true
		else:
			state.retiredDc[0] = 1
			state.retireRemainingC0[0] = 3000
	if requested != 0 and not played:
		state.retiringE8 = 1
	if (int(state.programPhaseFa) & 255) == 2:
		if (int(_call("programType", [state, _word(1)])) & 255) != 4 or (int(_call("programType", [state, _word(2)])) & 255) != 4:
			_call("stopProgram", [state, _word(1)])
			if state.proceduralB8 != null:
				_call("detachProcedural", [state.proceduralB8, 0, 0, 0])
				_call("unsceneProcedural", [state.proceduralB8, 0])
				if state.proceduralB8 != null:
					_call("destroyProcedural", [state.proceduralB8, 1])
				state.proceduralB8 = null
		if _word(2) == 65535:
			state.programPhaseFa = 0
		else:
			state.programPhaseFa = 3
			state.programType10d = int(_call("programType", [state, _word(2)])) & 255
			state.programRemainingCc = 1000
	if _word(2) != 65535:
		if (int(_call("programType", [state, _word(1)])) & 255) != 4 or (int(_call("programType", [state, _word(2)])) & 255) != 4:
			_call("loadProgram", [state, _word(2)])
		_call("startProgram", [state, _word(2)])
	var render: Variant = _render()
	var cessation := _visual_string("SoundCessation")
	if render != null:
		positional_sound(providers.positionalSound, cessation, render.position38)
	if state.sound118 != null:
		_call("stopSound", [state.sound118])
		if state.sound118 != null:
			_call("destroySound", [state.sound118, 1])
		state.sound118 = null
	if state.attached114:
		_call("detach", [state])

func passive_duration(bound_model: bool = false) -> bool:
	# A lasting model with no program stays at phase zero, even after
	# impact. In that phase finishedF4 can retire the entry, unlike phase 2.
	if passive_duration_id < 0 or state.retiringE8: return false
	# Only a bound model with no programs can prove all three sentinels
	# together. Read the live list every time, retaining WORD conversion
	# and the original lookup order for all other representations.
	const EMPTY_PROGRAMS := [65535, 65535, 65535]
	var programs: Variant = state.programsD0 if bound_model and _direct_programs and passive_duration_id == 65535 else null
	var empty: bool = programs is Array and programs == EMPTY_PROGRAMS
	if not empty and _word(1) != passive_duration_id: return false
	if state.programPhaseFa != 2:
		if not bound_model or state.programPhaseFa != 0 or passive_duration_id != 65535 \
				or (not empty and (_word(0) != 65535 or _word(2) != 65535)) or state.durationFc != 1 \
				or not state.startedF0 or state.finishedF4 or state.closedEc: return false
	var timers: Array = state.modelRemaining5c
	return timers[0] == 0 and timers[1] == 0 and timers[2] == 0

# Update140971a80..140971e10. Unsigned milliseconds and physical pointer alias
# comparisons are retained, including callback-driven field replacement.
func update_milliseconds(delta: int) -> void:
	assert(delta >= 0 and delta <= 0xffffffff, "Visual phase delta must be a DWORD")
	if disposed:
		return
	if state.sound118 == null and passive_duration(): return
	# Resolve the host before updating the program. The native path keeps
	# the render handle so sound reads the post-callback position.
	var direct_sound_position := clock_host_position.is_valid() and clock_sound_position.is_valid()
	var render: Variant = clock_host_position.call(state.target54) if direct_sound_position else _render()
	if render == null:
		return
	var phase := int(state.programPhaseFa) & 255
	if phase == 1 or phase == 3:
		var remaining := int(state.programRemainingCc) & 0xffffffff
		if remaining <= delta:
			state.programRemainingCc = 0
			if phase == 1:
				_call("stopProgram", [state, _word(0)])
				_call("clearProgram", [state])
				if (int(state.durationFc) & 255) == 0:
					state.programPhaseFa = 0
					state.finishedF4 = 1
				else:
					state.programPhaseFa = 2
					state.programType10d = int(_call("programType", [state, _word(1)])) & 255
					_call("loadProgram", [state, _word(1)])
					_call("startProgram", [state, _word(1)])
					if not state.attached114:
						_call("detach", [state])
			else:
				if state.attached114:
					_call("stopProgram", [state, _word(2)])
				_call("clearProgram", [state])
				state.programPhaseFa = 0
		else:
			state.programRemainingCc = (remaining - delta) & 0xffffffff
			if state.updateProgramD8 and state.attached114:
				_call("updateProgram", [state, _call("currentProgram", [state]), delta])
	elif phase == 2 and state.updateProgramD8 and state.attached114:
		_call("updateProgram", [state, _word(1), delta])
	finish_program_step(delta, render, direct_sound_position)

# 0x140971c3b onwards. The program can change any of these slots during
# publication. Both the direct duration path and ordinary clocks read them
# only afterwards. The native render object stays the same through the call.
func finish_program_step(delta: int, render: Variant, direct_sound_position: bool) -> void:
	for index in 3:
		var remaining := int(state.modelRemaining5c[index]) & 0xffffffff
		if remaining == 0:
			continue
		state.finishedF4 = 0
		state.modelRemaining5c[index] = model_time_left(remaining, delta)
		if state.modelRemaining5c[index] != 0:
			continue
		var model_state := int(state.modelStates68[index]) & 65535
		if model_state == 1 and (int(state.durationFc) & 255) != 0:
			state.modelStates68[index] = 2
			_call("playAnimation", [state.models88[index], "duration", 1, 0, 0])
		elif model_state == 1 or model_state == 3:
			for alias in 3:
				if is_same(state.models88[alias], state.models88[index]):
					state.retireRemainingC0[alias] = 3000
					break
			state.finishedF4 = 1
			state.retiringE8 = 1
	if state.sound118 != null:
		if direct_sound_position:
			if render is Vector3:
				clock_sound_position.call(int(state.sound118), render)
			elif is_instance_valid(render):
				clock_sound_position.call(int(state.sound118), render.global_position)
		else:
			_call("updateSound", [state.sound118, render.position38.map(func(value): return f32(float(value))), 0])
	if state.retiringE8:
		for index in 3:
			if not state.retiredDc[index]:
				var remaining := int(state.retireRemainingC0[index]) & 0xffffffff
				if remaining <= delta:
					state.retiredDc[index] = 1
				else:
					state.retireRemainingC0[index] = (remaining - delta) & 0xffffffff

func is_retired() -> bool:
	return disposed or (state.finishedF4 != 0 and (int(state.programPhaseFa) & 255) == 0 and state.retiredDc.all(func(value): return value != 0))

func has_cessation() -> bool:
	for index in 3:
		if state.models88[index] != null and (int(state.modelStates68[index]) & 65535) == 3:
			return true
	return false

func dispose() -> void:
	if disposed:
		return
	disposed = true
	if state.sound118 != null:
		_call("destroySound", [state.sound118, 1])
	# Cleanup calls the lower clear owner directly, not the phase-level
	# clearProgram callback. Re-read B8 after each platform callback.
	if state.proceduralB8 != null:
		_call("setParent", [state.proceduralB8, 0, 0, 0])
		_call("setScene", [state.proceduralB8, 0])
		if state.proceduralB8 != null:
			_call("destroyModel", [state.proceduralB8, 1])
		state.proceduralB8 = null
	for index in 3:
		if state.models88[index] != null:
			_call("destroyModel", [state.models88[index], 1])
			state.models88[index] = null
		if state.extraModelsA0[index] != null:
			_call("destroyModel", [state.extraModelsA0[index], 1])
			state.extraModelsA0[index] = null
	_call("destroyControllers", [state.controllers128])
	state.sourceAnchor28 = ""
	state.targetAnchor38 = ""
