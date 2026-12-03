extends SceneTree
const Alpha = preload("res://tools/native_parity/visibility/alpha_program.gd")
const Fade = preload("res://tools/native_parity/visibility/reveal_fade.gd")
const CREATURE := 1 << 8
const PLAYER_KNOWN := 1 << 9
const PLAYER_PRESENT := 1 << 10
const PERCEPTION_KNOWN := 1 << 11
const FIRST_PERCEPTION := 1 << 12
const FIELDS_KNOWN := 1 << 15
const FIELDS_HALF := 1 << 16
const EFFECT_KNOWN := 1 << 17
const REREAD_TARGET := -2
var checks := 0
var failures: Array = []
func check(value: bool, label: String) -> void:
	checks += 1
	if not value and failures.size() < 24: failures.append(label)
func _initialize() -> void: call_deferred("run")
func native_batch(words: PackedInt64Array, snapshot: int) -> Variant:
	return ClassDB.class_call_static(&"NwnParticleKernel",&"scene_fade_resolve_batch",words,snapshot)

func native_target(facts: int) -> Variant:
	return ClassDB.class_call_static(&"NwnParticleKernel",&"scene_fade_resolve_target",facts)

func verify_native_targets() -> int:
	var inputs := PackedInt64Array()
	var expected := PackedInt64Array()
	for revealed in [0,1,2,255]:
		for creature in [false,true]:
			for player in [-1,0,1]:
				for perception in range(-2,8):
					for fields in [-1,0,1]:
						for effect in [-1,0xbf800000,0,0x3e800000,0x7fc12345]:
							var flags: int = revealed | (CREATURE if creature else 0)
							var input := {"is_creature":creature,"revealed":revealed}
							if player >= 0:
								input.player_info_present = player == 1
								flags |= PLAYER_KNOWN | (PLAYER_PRESENT if player == 1 else 0)
							if perception >= -1:
								input.matching_perception_present = perception >= 0
								flags |= PERCEPTION_KNOWN
								if perception >= 0:
									input.perception = [bool(perception & 1),bool(perception & 2),bool(perception & 4)]
									flags |= perception * FIRST_PERCEPTION
							if fields >= 0:
								input.creature110 = fields
								input.creature114 = 0
								flags |= FIELDS_KNOWN | (FIELDS_HALF if fields == 1 else 0)
							if effect >= 0:
								input.effect_override_word = effect
								flags |= EFFECT_KNOWN
							inputs.append(-1)
							inputs.append((flags << 32) | maxi(0,effect))
							var reference := Fade.target_alpha(input)
							expected.append(int(reference.alpha_word) if reference.available else -1)
	var output: Variant = native_batch(inputs,0)
	check(output is PackedInt64Array and output.size() == inputs.size(),"Packed native target corpus returns ordered pairs")
	if output is PackedInt64Array and output.size() == inputs.size():
		for index in expected.size():
			check(output[index * 2] == expected[index] and output[index * 2 + 1] == -1,"Native target matches pure result " + str(index))
			check(native_target(inputs[index * 2 + 1]) == expected[index],"Scalar native target matches pure result " + str(index))
	check(native_target(-1) == -1 and native_target(1 << 50) == -1,"Scalar native target rejects missing and unknown facts")
	return expected.size()

func verify_native_steps() -> int:
	var steps := 0
	for snapshot in [0,999,1000,16666,4294967295000,4294967296000,9223372036854775807]:
		var inputs := PackedInt64Array()
		var expected := PackedInt64Array()
		for desired in [0,1]:
			for opacity in [0,1,0x3e800000,0x3f800000,0x80000000,0xbf800000,0x7fc12345]:
				for target in [0,0x3f000000,0x3f800000,0x80000000,0x7fc54321]:
					inputs.append(opacity | (desired << 32))
					inputs.append(((1 | EFFECT_KNOWN) << 32) | target)
					var step := -1
					if opacity <= Alpha.ONE_WORD and target <= Alpha.ONE_WORD:
						var state := {"status":1-desired,"desired":desired,"opacity_word":opacity,"expiry_enabled":0,"expiry_ms":0,"start_day":0,"start_ms":0}
						var reference := Fade.update(state,{"snapshot_us":snapshot},[target],true)
						step = int(reference.state.opacity_word) | (int(reference.state.status) << 32) if reference.available else REREAD_TARGET
					expected.append(target)
					expected.append(step)
					steps += 1
		check(native_batch(inputs,snapshot) == expected,"Exact native target and fade words at snapshot " + str(snapshot))
	check(native_batch(PackedInt64Array(),0) == null,"Native combined batch rejects empty input")
	check(native_batch(PackedInt64Array([0]),0) == null,"Native combined batch rejects incomplete pairs")
	check(native_batch(PackedInt64Array([0,0]),-1) == null,"Native combined batch rejects negative clocks")
	check(native_batch(PackedInt64Array([0,-1,0,1 << 63]),0) == PackedInt64Array([-1,-1,-1,-1]),"Native combined batch preserves unavailable target facts")
	var oversized := PackedInt64Array()
	oversized.resize(8192 * 2 + 2)
	check(native_batch(oversized,0) == null,"Native combined batch retains the visibility row cap")
	return steps

func verify_native_stock_reveal(oracle: Dictionary) -> Dictionary:
	var target_input := PackedInt64Array()
	var target_expected := PackedInt64Array()
	var fade_groups: Dictionary = {}
	var fade_count := 0
	for row: Dictionary in oracle.rows:
		var input: Dictionary = row.case
		if input.operation == "target":
			var facts: Dictionary = input.input
			var flags := int(facts.revealed) | PLAYER_KNOWN | PERCEPTION_KNOWN | FIELDS_KNOWN | EFFECT_KNOWN
			if facts.is_creature: flags |= CREATURE
			if facts.player_info_present: flags |= PLAYER_PRESENT
			if facts.matching_perception_present:
				for index in 3:
					if facts.perception[index]: flags |= FIRST_PERCEPTION << index
			if facts.creature114 == 0 and facts.creature110 != 0: flags |= FIELDS_HALF
			target_input.append(-1)
			target_input.append((flags << 32) | int(facts.effect_override_word))
			target_expected.append(int(row.alpha_word))
			target_expected.append(-1)
			continue
		var state: Dictionary = input.state
		var opacity := int(state.opacity_word)
		var target := int(input.targets[0])
		if state.status == state.desired or state.desired > 1 or state.expiry_enabled != 0 or opacity > Alpha.ONE_WORD or target > Alpha.ONE_WORD:
			continue
		var snapshot := int(input.timing.snapshot_us)
		if not fade_groups.has(snapshot): fade_groups[snapshot] = {"input":PackedInt64Array(), "expected":PackedInt64Array()}
		var group: Dictionary = fade_groups[snapshot]
		var group_input: PackedInt64Array = group.input
		var group_expected: PackedInt64Array = group.expected
		group_input.append(opacity | (int(state.desired) << 32))
		group_input.append(((1 | EFFECT_KNOWN) << 32) | target)
		group_expected.append(target)
		group_expected.append(REREAD_TARGET if row.target_queries == 2 else int(row.state.opacity_word) | (int(row.state.status) << 32))
		group.input = group_input
		group.expected = group_expected
		fade_count += 1
	check(native_batch(target_input,0) == target_expected,"Native target words match the executed stock target body")
	for snapshot in fade_groups:
		var group: Dictionary = fade_groups[snapshot]
		check(native_batch(group.input,snapshot) == group.expected,"Native fade words and reread boundary match stock at " + str(snapshot))
	return {"targets":target_expected.size() / 2,"steps":fade_count}

func run() -> void:
	var report_path := ""
	var oracle_path := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="): report_path = argument.substr(9)
		if argument.begins_with("--oracle="): oracle_path = argument.substr(9)
	var native_target_cases := 0
	var native_step_cases := 0
	if "--require-native-target-batch" in OS.get_cmdline_user_args():
		var available := ClassDB.class_exists(&"NwnParticleKernel") and ClassDB.class_has_method(&"NwnParticleKernel",&"scene_fade_resolve_batch")
		check(available,"Native target-and-step method registered")
		available = available and ClassDB.class_has_method(&"NwnParticleKernel",&"scene_fade_resolve_target")
		check(available,"Scalar native target method registered")
		if available:
			native_target_cases = verify_native_targets()
			native_step_cases = verify_native_steps()
	if "--native-target-only" in OS.get_cmdline_user_args():
		var native_report := {"checks":checks,"failures":failures,"native_target_cases":native_target_cases,"native_step_cases":native_step_cases}
		FileAccess.open(report_path,FileAccess.WRITE).store_string(JSON.stringify(native_report,"	"))
		print(JSON.stringify(native_report))
		quit(0 if failures.is_empty() and native_target_cases > 0 else 1)
		return
	var oracle: Variant = JSON.parse_string(FileAccess.get_file_as_string(oracle_path))
	check(oracle is Dictionary and oracle.get("binarySha256") == "3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a", "oracle identity")
	var target_cases := 0
	var fade_cases := 0
	var native_stock_cases := {}
	if oracle is Dictionary:
		if native_target_cases > 0:
			native_stock_cases = verify_native_stock_reveal(oracle)
		for row in oracle.get("rows", []):
			var input: Dictionary = row.case
			if input.operation == "target":
				var result := Fade.target_alpha(input.input)
				check(result.available and result.alpha_word == int(row.alpha_word), "target/%s expected%s got%s" % [target_cases, str(row.alpha_word), str(result)])
				target_cases += 1
			else:
				var original: Dictionary = input.state.duplicate(true)
				var result := Fade.update(input.state, input.timing, input.targets, input.render_owner_present)
				check(result.available, "fade available/%s" % fade_cases)
				check(result.state == Fade.state_value(row.state), "fade state/%s expected%s got%s" % [fade_cases, str(row.state), str(result.state)])
				check(result.completion_requested == row.completion_requested and result.target_query_count == int(row.target_queries), "fade queries/completion/%s" % fade_cases)
				var commands: Array = []
				for event in row.calls:
					if event.kind in ["set_alpha", "render_owner_virtual8"]:
						var command: Dictionary = event.duplicate(true)
						for key in ["scope", "alpha_word", "argument"]:
							if command.has(key): command[key] = int(command[key])
						commands.append(command)
				check(commands == result.commands, "fade commands/%s expected%s got%s" % [fade_cases, str(commands), str(result.commands)])
				check(input.state == original, "fade input detached/%s" % fade_cases)
				fade_cases += 1
	check(not Fade.target_alpha({}).available, "missing target explicit")
	check(not Fade.update({}, {}, [], false).available, "missing fade state explicit")
	var hidden := {"is_creature": false, "revealed": 0}
	check(Fade.target_alpha(hidden).available and Fade.target_alpha(hidden).alpha_word == 0, "unused override may be unavailable")
	var present := {"is_creature": true, "revealed": 1, "player_info_present": true, "matching_perception_present": true, "perception": [1.0, 0.0, 0.0]}
	check(Fade.target_alpha(present).available and Fade.target_alpha(present).alpha_word == Alpha.word(0.5), "bridge floating wire flags")
	present.perception = null
	check(not Fade.target_alpha(present).available, "missing triple not false")
	var state := {"status": 2, "desired": 1, "opacity_word": 0, "expiry_enabled": 0, "expiry_ms": 0, "start_day": 0, "start_ms": 0}
	check(not Fade.update(state, {}, [Alpha.ONE_WORD], true).available, "missing snapshot explicit")
	var result := Fade.update(state, {"snapshot_us": 1000}, [Alpha.ONE_WORD], true)
	result.state.opacity_word = Alpha.ONE_WORD
	check(state.opacity_word == 0, "detached output")
	var report := {"checks": checks, "failures": failures, "original_target_cases": target_cases, "original_fade_cases": fade_cases, "native_target_cases": native_target_cases, "native_step_cases": native_step_cases, "native_stock_cases":native_stock_cases, "scope": "Pure target/reveal fade versus complete original CPU bodies; WorldTimer and renderer captured"}
	FileAccess.open(report_path, FileAccess.WRITE).store_string(JSON.stringify(report, "\t"))
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
