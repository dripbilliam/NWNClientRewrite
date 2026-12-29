extends "res://tools/alloy/live_check.gd"
## One private GodotNui6 session. Send test inputs at the native pointer
## boundary by default. The optional focus trial uses the root viewport.
## Server responses and CX widget hits gate each successive action.
var _controls := ["check", "row", "next", "third"]
var _responses := ["watch", "replacement", "child", "grandchild"]
const DAGGER := ["wswdg_b_012", "wswdg_m_032", "wswdg_t_042"]
const LONGSWORD := ["wswls_b_061", "wswls_m_011", "wswls_t_011"]
const HELD_STEPS := {"pending":"Resref", "watch":"Resref", "borrow":"None",
	"withdraw":"Item", "return dagger":"Look", "clear dagger":"Model", "borrow armor":"Model",
	"clear armor":"None", "borrow cloak":"Item", "withdraw cloak":"Item", "clear cloak":"None",
	"unanswered":"Resref", "expired":"None", "clear mirror":"Resref",
	"before cover":"Resref", "after cover":"Resref"}
var _value_since := {}
var _held_pixel := Vector2i.ZERO
var _held_wait := ""
var _watch_wait := ""
var _visit := {}
var _action := 0
var _at := Vector2.ZERO
var _submitted := 0
var _row := -1
var _focused_trial := false
var _travel_trial := false
var _readout_trial := false

func _ready() -> void:
	if OS.get_environment("NWNANALOG_ALLOY_NUI_MODEL_CHECK") == "1":
		_focused_trial = OS.get_environment("NWNANALOG_NUI_TRIAL_FOCUS") == "1"
		_travel_trial = OS.get_environment("NWNANALOG_ALLOY_NUI_TRAVEL_CHECK") == "1"
		_readout_trial = _travel_trial and OS.get_environment("NWNANALOG_NUI_TRIAL_READOUT") == "1"
		result.held = {}
		result.poseForms = []
		result.auraForms = []
		_responses = ["watch", "borrow", "withdraw", "return dagger", "clear dagger", "borrow armor", "clear armor", "borrow cloak", "withdraw cloak", "clear cloak", "effects", "clear effects", "bad effect", "release shield", "mirror", "add shield", "add glow", "drop shield", "drop glow", "add blue light", "drop blue light", "add darkness", "drop darkness", "clear mirror", "replacement", "child", "grandchild"]
		_controls = []
		for i in _responses.size() - 3: _controls.append("check")
		_controls.append_array(["row", "next", "third"])
	result.merge({"kind":"server-nui", "endpoint":"127.0.0.1:5135", "fixtureRequests":0, "hits":[]}, true)
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_NUI_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		_fail("Expected the isolated server NUI visit")

func _readout_ready(state: Dictionary) -> bool:
	if "graphics_statistics" in session or "metrics" in session.hud \
			or "session_telemetry" in session:
		_fail("Unexpected Godot statistics or telemetry owner")
		return false
	if not _readout_trial: return true
	var readout: Variant = state.device.readout
	return readout is Dictionary and readout.bound and readout.drawn and readout.worker and readout.reply

func _local_fonts_ready(ui) -> bool:
	var owner = ui.skin_owner
	if not is_instance_valid(owner) or owner.get_script() != preload("res://systems/native_control_fonts.gd") \
			or owner.has_method("install_nui") or "pool" in owner or "skin" in owner or "images" in owner:
		_fail("Godot NUI skin owner still mounted in Alloy")
		return false
	if not owner.done: return false
	if not owner.announced or not owner.stats.errors.is_empty() or owner.stats.images != 0 \
			or owner.stats.fonts != 2 or owner.fonts.size() != 2 or not owner.fonts.has_all(["fnt_default","fnt_maintext"]) \
			or ui.controls.theme == null or ui.controls.theme.default_font != owner.fonts.fnt_maintext:
		_fail("Expected only the two local control fonts without NUI images")
		return false
	return true

func _enter(world, ui, state: Dictionary) -> void:
	if not is_instance_valid(world) or not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_enabled: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	if state.get("partyPanel") == null or state.chat == null or not state.chat.active or state.chat.roster != 1 \
			or ui.desktop.actor_id != world.controlled_id or not is_instance_valid(ui.nui): return
	if not _local_fonts_ready(ui): return
	_visit = {"epoch":session.epoch, "connection":session.session_connection, "area_id":world.area_id, "controlled":{"id":world.controlled_id}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or session.session_connection != previous_connection:
		_fail("Expected the isolated character and connection")
		return
	if not state.get("nui") is Dictionary or not state.nui.live or state.nui.windows != 0 or state.nui.probe == null \
			or ui.nui.get_script().resource_path != "res://tools/alloy/cx_nui.gd" or ui.nui.get_child_count() != 0:
		_fail("Expected the native session without Godot NUI controls")
		return
	if _travel_trial and result.visits.size() == 2:
		if not _readout_ready(state): return
		if state.generation != session.epoch or state.retired != 2 or state.faults != 0 \
				or state.device.session == result.visits[0].device.session or state.nui.messages or state.nui.pending:
			_fail("Rejoin inherited the old NUI connection")
			return
		result.visits.append(_visit_sample(world, state))
		_advance("disconnect")
		return
	if not _readout_ready(state): return
	result.generation = session.epoch
	result.pointerSource = "native"
	result.focusAtEntry = session.root.has_focus()
	result.fixtureRequests += 1
	result.startCommands = state.nui.commands
	ui.desktop.command({"kind":"chat", "channel":1, "text":"-native-nui"})
	_advance("open root", 35)

func _portrait(probe: Dictionary) -> bool:
	return probe.portraitUses > 0 and probe.portraitTexture > 0 and probe.portraitTexture != probe.jarTexture \
			and probe.portraitWidth == 256 and probe.portraitHeight == 400

func _sword(probe: Dictionary) -> bool:
	return probe.swordUses > 0 and probe.swordTexture > 0 and probe.missingSwordVisits > 0 \
			and probe.swordTexture != probe.jarTexture and probe.swordTexture != probe.portraitTexture \
			and probe.swordParts == ["wswls_b_061", "wswls_m_011", "wswls_t_011"]

func _hound(probe: Dictionary) -> bool:
	return probe.houndTarget == "app:179" and probe.houndAnim == "ctaunt" and probe.houndRows > 179 \
			and probe.houndRace == "c_hellhound" and probe.houndMesh == probe.houndRace \
			and probe.houndClip == "ctaunt" and probe.houndMoved and probe.houndTexture > 0 and probe.houndUses > 1

const AURA_STEPS := ["effects", "clear effects", "bad effect", "release shield"]
var _aura_start := {}

func _aura(probe: Dictionary, index: int) -> bool:
	var run: Variant = probe.get("sampleRun")
	if not run is Dictionary or run.shell != result.poseForms[0].shell or run.retired != result.poseForms[0].retired \
			or run.clip != "ctaunt" or run.rate != 1 or not run.loop or not is_finite(run.time): return false
	var rgb: Array = [[0,1,0], [], [1,0,0], []][index]
	if run.pieces != 4 or run.shellEnabled != run.enabled or run.enabled != (0 if index == 0 else 4): return false
	if rgb.is_empty():
		if run.rows != null or run.highlight != null or not _same_rows(run.emission, [0,0,0]) \
				or not _same_rows(run.tint, [1,1,1,1]): return false
	else:
		if not _same_rows(run.rows, [549,352] if index == 0 else [548]) or not _same_rows(run.highlight, rgb) \
				or not _same_rows(run.emission, rgb) or not _same_rows(run.tint, rgb + [1]): return false
	if _aura_start.is_empty():
		_aura_start = run.duplicate(true)
		return false
	if run.uses < _aura_start.uses + 3: return false
	if index == 0 and run.time != _aura_start.time:
		_fail("Disabled CX pose advanced during a preview freeze")
		return false
	if index != 0 and run.time == _aura_start.time: return false
	run = run.duplicate(true)
	run.start = _aura_start.time
	run.firstUse = _aura_start.uses
	result.auraForms.append(run)
	_aura_start = {}
	return true

const POSE_STEPS := ["clear dagger", "borrow armor", "clear armor", "borrow cloak"]
var _pose_start := {}

# Each server bind needs a fresh pair of live CX samples on the same model.
func _pose_form(probe: Dictionary, index: int) -> bool:
	var run: Variant = probe.get("sampleRun")
	if not run is Dictionary or run.shell <= 0 or run.clip != "ctaunt" or not is_finite(run.time): return false
	if run.rate != [1.0, 1.5, 1.5, 1.0][index] or run.loop != (index != 2): return false
	if index != result.poseForms.size() or (index > 0 and (run.shell != result.poseForms[0].shell \
			or run.retired != result.poseForms[0].retired)):
		_fail("Named animation change replaced the preview model at " + step)
		return false
	if _pose_start.is_empty():
		_pose_start = run.duplicate()
		return false
	if _pose_start.shell != run.shell:
		_fail("Named animation owner changed during " + step)
		return false
	if _pose_start.time == run.time: return false
	result.poseForms.append({"shell":run.shell, "clip":run.clip, "rate":run.rate, "loop":run.loop,
		"retired":run.retired, "start":_pose_start.time, "end":run.time})
	_pose_start = {}
	return true

func _item_state(probe: Dictionary) -> Dictionary:
	return {"worn":probe.itemWorn, "disclosed":probe.itemDisclosed, "bound":probe.equippedBound,
		"texture":probe.equippedTexture, "retired":probe.retiredEquippedPieces,
		"admissions":probe.itemAdmissions, "created":probe.createdEquippedPieces, "uses":probe.currentUses}

func _blank_release(probe: Dictionary) -> Dictionary:
	return {"target":probe.blankTarget, "wear":probe.blankWear, "pieces":probe.blankParts,
		"rendered":probe.blankRendered, "texture":probe.blankTexture, "uses":probe.blankUses,
		"retired":probe.blankRetired, "retiredParts":probe.blankRetiredParts, "refused":probe.blankRefused,
		"npcUses":probe.npc.uses}

func _actor_image(actor: Dictionary, kind: String, previous: Dictionary = {}) -> bool:
	return actor.kind == kind and actor.live > 1 and actor.pieces == actor.live + actor.forearmParts + (3 - actor.liveRight.size() if actor.bound else 0) and actor.matches \
			and actor.moving and actor.clip and actor.clip == actor.idle and actor.rendered and actor.texture > 0 \
			and actor.retired > previous.get("retired", -1) and actor.uses > previous.get("uses", 0)

func _redressed(actor: Dictionary, kind: String, prior: Dictionary) -> bool:
	return _actor_image(actor, kind, prior) and actor.headBound and actor.sameBody \
			and actor.usesSinceBuild >= 2 and actor.viewIndex == prior.viewIndex and actor.texture == prior.texture

func _dagger(npc: Dictionary, prior: Dictionary, returning: bool) -> bool:
	return _redressed(npc, "Creature", prior) and npc.requested and npc.held and npc.disclosed \
			and npc.baseItem == 22 and npc.bound and not npc.waiting and not npc.handEmpty \
			and npc.freshOwner == returning and npc.rightModels == DAGGER and npc.liveRight == LONGSWORD

func _item_models(probe: Dictionary) -> bool:
	# JSON transports numbers as floats. Compare each exact numeric value.
	var expected := [0, 256, 517, 774, 1027, 1028, 1281, 1282, 1536, 1536]
	if probe.helmRows.size() != expected.size(): return false
	for i in expected.size():
		if probe.helmRows[i] != expected[i]: return false
	return probe.helmPlt and probe.helmTexture > 0 and probe.helmUses > 0 \
			and probe.equippedBound and probe.equippedTexture > 0 and probe.equippedUses > 0 \
			and probe.suppliedBase == 16 and probe.suppliedModels == 19 and probe.suppliedColors == 6 \
			and probe.equippedParts == ["gi_armor01"] and probe.equippedTexture != probe.helmTexture

# CX stats arrive through JSON. Compare scalar numbers exactly, without
# truncating fractions or relying on equal Variant types inside two arrays.
static func _same_rows(actual: Variant, expected: Array) -> bool:
	if not actual is Array or actual.size() != expected.size(): return false
	for i in expected.size():
		if not (actual[i] is int or actual[i] is float) or actual[i] != expected[i]: return false
	return true

# The listed red and blue highlights are sampled at publication, independent
# of frame rate. Both other channels advance together toward white.
static func _color_pulse(actor: Dictionary, primary: int) -> bool:
	var pulse: Variant = actor.get("colorPulse")
	if not pulse is Dictionary or not (pulse.get("samples") is int or pulse.get("samples") is float) \
			or pulse.samples < 2 or not _same_rows(pulse.get("first"), [1,0,0] if primary == 0 else [0,0,1]): return false
	var rgb: Variant = pulse.get("last")
	if not rgb is Array or rgb.size() != 3: return false
	for channel: Variant in rgb:
		if not (channel is int or channel is float) or not is_finite(channel): return false
	return absf(rgb[primary] - 1.0) <= 1e-6 and absf(rgb[1] - rgb[2 - primary]) <= 1e-6 \
			and rgb[1] > 0.001 and rgb[2 - primary] > 0.001 and maxf(rgb[1], rgb[2 - primary]) <= 1.000001

# Listed effects have no live-source id. Check the ordered preview objects
# separately from the live Wizard's existing shells.
static func _listed_lights(actor: Dictionary, rows: Array, retired: int, initial: Dictionary = {}, prior: Dictionary = {}) -> bool:
	if not actor.has("worldHighlight"): return false
	var highlight: Variant = actor.worldHighlight
	if highlight != null:
		if not highlight is Array or highlight.size() != 3: return false
		for channel: Variant in highlight:
			if not (channel is int or channel is float) or not is_finite(channel): return false
	if not initial.is_empty() and initial.worldHighlight != highlight: return false
	var world_shells: Variant = actor.get("worldLightShells")
	var lights: Variant = actor.get("listedLights")
	if not world_shells is Array or world_shells.is_empty(): return false
	var shells: Array = []
	for shell: Variant in world_shells:
		if not (shell is float or shell is int) or shell <= 0 or shell in shells: return false
		shells.append(shell)
	if not initial.is_empty() and not _same_rows(world_shells, initial.worldLightShells): return false
	if actor.get("retiredListedLights") != retired or not lights is Array or lights.size() != rows.size(): return false
	for released: Dictionary in prior.get("listedLights", []): shells.append(released.shell)
	var clips := {175:"white_15m", 243:"low_light_vision", 153:"blue_5m"}
	for i in rows.size():
		var light: Dictionary = lights[i]
		var attached := i == rows.size() - 1
		if light.row != rows[i] or light.model != "fx_light_clr" or light.clip != clips[rows[i]] \
				or light.attached != attached or light.detached != (not attached) or light.lightParts <= 0 \
				or light.shell <= 0 or light.shell in shells: return false
		shells.append(light.shell)
	return true

# Observe the actual mixer. A preview can be outside the listener's range,
# so a decoded positional loop may be parked until the listener approaches.
func _preview_audio(ui, count: int, active: bool) -> bool:
	var records: Array = ui.chat.nui_audio_history
	var audio = session.world.effects.world_audio
	var sample := {"driver":AudioServer.get_driver_name(), "history":records.duplicate(true),
		"clips":[], "loops":[]}
	result.soundProbe = sample
	if sample.driver != "Dummy" or records.size() != count: return false
	for i in count:
		var record: Dictionary = records[i]
		var live := active and i == count - 1
		if record.row != 147 or record.released == live or audio.voices.has(record.loop) != live: return false
	if active:
		for name in ["sdr_eleshield", "sdr_eleshieldlp"]:
			var resource: Dictionary = audio.resources.get(audio.by_name.get(name), {})
			if resource.get("stream") == null: return false
			sample.clips.append({"name":resource.name, "resource":resource.id,
				"seconds":resource.stream.get_length(), "channels":resource.metadata.channels})
	var ready := not active
	for voice: Dictionary in audio.snapshot().voices:
		if voice.name != "sdr_eleshieldlp": continue
		sample.loops.append(voice)
		if active and voice.id == records.back().loop and voice.stage in ["playing", "parked"]:
			ready = true
	if not ready: return false
	if not result.has("audio"): result.audio = {}
	result.audio[step] = sample
	return true

func _mirror_source(ui) -> Array:
	var rows := []
	var world = session.world
	var effects = world.effects
	var sources: Variant = ui.chat.nui_effect_sources(world.controlled_id)
	if not sources is Array: return []
	var entries: Array = effects._selection_entries(world.controlled_id, 0)
	if sources.size() != entries.size(): return []
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var data: Dictionary = entry.runtime.state
		var raw: Variant = effects.records[entry.id].record.get("networkTransform")
		var keys: Array = raw.get("keys", []) if raw is Dictionary else []
		var map_count: int = raw.get("entries", []).size() if raw is Dictionary else 0
		if raw is Dictionary and raw.has("legacy"): map_count = 1
		var source: Array = sources[i]
		if source.size() != 10 or source[0] != entry.id or source[1] != data.visualF8 \
				or source[2] != data.updateProgramD8 or source[3] != data.durationFc \
				or source[4] != data.source58 or source[5] != data.sourceAnchor28 or source[6] != map_count \
				or source[7] != (keys[0] if not keys.is_empty() else 0) \
				or source[8].size() != map_count * 640: return []
		var light: Array = source[9]
		if not light.is_empty() and (light.size() != 8 or light[7] != data.attached114): return []
		rows.append({"id":source[0], "row":source[1], "shown":source[2], "lasting":source[3],
			"source":source[4], "node":source[5], "keys":keys, "count":source[6], "hasMap":raw != null,
			"scope":source[7], "declaredBytes":source[8].size(), "light":not light.is_empty(),
			"attached":null if light.is_empty() else light[7]})
	return rows

# Wait for the native duration request on the actual admitted shield.
static func _shield_clips(actor: Dictionary, retired: int, shield: bool) -> bool:
	var runs: Variant = actor.get("modelClips")
	if not runs is Array or actor.get("retiredClipRiders") != retired: return false
	if not shield: return runs.is_empty()
	if runs.size() != 2 or runs[0].shell <= 0 or runs[0].shell != runs[1].shell: return false
	for i in 2:
		var name: String = ["impact", "duration"][i]
		if not runs[i].played or runs[i].authored != name or runs[i].clip != name or runs[i].length <= 0: return false
	return true

# lightStates reads current scene attachment. The mirrored receipt records
# the shell at admission, before a later light can displace that attachment.
static func _mirror_lights(actor: Dictionary, rows: Array, index: int, previous: Dictionary) -> bool:
	var expected := [0, 0, 1] if index == 5 else ([1, 0, 0] if index == 7 else [1, 0])
	var lights: Variant = actor.get("lightStates")
	if not lights is Array or actor.retiredMirrorObjects != [0,0,0,3,5,5,8,8,11,13][index]: return false
	for i in rows.size():
		if rows[i].light != (i < expected.size()): return false
		if rows[i].light and rows[i].attached != expected[i]: return false
	if index == 9: return lights.is_empty() and actor.mirrored == null
	if lights.size() != expected.size() or not actor.mirrored is Array or actor.mirrored.size() != rows.size(): return false
	var prior: Array = [] if index == 0 else previous.lightStates
	var shells := []
	for i in lights.size():
		var light: Dictionary = lights[i]
		var receipt: Dictionary = actor.mirrored[i]
		var active: bool = expected[i] == 1
		if light.id != rows[i].id or light.id != receipt.id or light.shell != receipt.shell \
				or light.shell <= 0 or light.shell in shells or light.attached != active or light.detached != (not active):
			return false
		if rows[i].row == 247 and (receipt.requested != "darkness" or receipt.clip != null \
				or receipt.runs != 0 or not receipt.missing): return false
		shells.append(light.shell)
		if index in [1, 2, 5, 7] and i < prior.size():
			if light.shell != prior[i].shell: return false
		else:
			for released: Dictionary in prior:
				if light.shell == released.shell: return false
	return true

func _held_pointer(ui, held: Dictionary, phase: String) -> bool:
	# The hit stays at the injected press. A focused window can supply
	# newer positions until CX stops reading the pointer on release.
	if not held.has_all(["window", "reads", "inputX", "inputY"]) or not held.window is bool:
		_fail("Missing held pointer input at " + phase)
		return false
	if _focused_trial and (not session.root.has_focus() or ui.nui._lost or not held.window): return false
	if held.reads <= 0 or held.x != held.inputX or held.y != held.inputY:
		_fail("CX held pointer differs from the consumed input at " + phase)
		return false
	if held.window:
		if not result.has("windowPixels"): result.windowPixels = {}
		result.windowPixels[phase] = [held.inputX, held.inputY]
	return true

# Do not release the first press until the pending image was drawn. Later
# receipts must be confirmed by the server, even when the image is unchanged.
func _held_ready(ui, probe: Dictionary, phase: String) -> bool:
	var held: Variant = probe.get("held")
	if not held is Dictionary or not held.has_all(["active", "pending", "kind", "name", "cursor", "x", "y", "vertices"]) \
			or not held.name is String or not held.active is bool or not held.pending is bool:
		_fail("Missing CX held-image receipt at " + phase)
		return false
	var kind: String = HELD_STEPS[phase]
	var active := kind != "None"
	var pending := phase in ["pending", "unanswered"]
	_held_wait = "Expected CX held image %s at %s, observed %s pending=%s cursor=%s vertices=%s pixel=(%s,%s)" % \
			[kind, phase, held.kind, held.pending, held.cursor, held.vertices, held.x, held.y]
	_held_wait += " slots=%s portrait=%s" % [probe.modelSlots, probe.portraitTexture]
	if held.active != active or held.pending != pending or held.kind != kind: return false
	if held.cursor != (25 if active else -1): return false
	# The held jar needs its own slot. Wait for the real server portrait
	# to leave, then for the held slot to expire before restoring it.
	if phase in ["clear dagger", "withdraw cloak"] or not active:
		if held.vertices != 0: return false
	elif held.vertices <= 0: return false
	match phase:
		"clear dagger", "borrow cloak":
			if probe.modelSlots != 8 or probe.portraitTexture <= 0: return false
		"borrow armor":
			if probe.modelSlots != 8 or probe.portraitTexture != 0: return false
		"clear armor":
			if probe.modelSlots != 7 or probe.portraitTexture != 0: return false
	if not _held_pointer(ui, held, phase): return false
	if pending and not held.window and (held.x != _held_pixel.x or held.y != _held_pixel.y): return false
	match kind:
		"None":
			if held.name != "": return false
		"Resref":
			if held.name != "is_light": return false
		"Item":
			if not held.name.begins_with("@item:") or held.name.length() <= 6: return false
		"Look":
			if not held.name.begins_with("@look:") or held.name.length() <= 6: return false
		"Model":
			if held.name != "@model:jar": return false
	# Exercise the real CX cursor selector without publishing an OS cursor
	# over another window.
	var requested := int(ui.mouse_cursor.desired.id)
	var selected: int = ui.nui._cursor_at(_held_pixel, requested)
	if selected < 0 or (active and selected != held.cursor):
		_fail("CX held cursor selection failed at " + phase)
		return false
	result.held[phase] = held.duplicate(true)
	result.held[phase].requested = requested
	result.held[phase].selected = selected
	result.held[phase].slots = probe.modelSlots
	if phase in ["clear dagger", "borrow armor", "clear armor", "borrow cloak"]:
		result.held[phase].portraitTexture = probe.portraitTexture
	_held_wait = ""
	return true

# Use real hit positions and wait for CX to publish each new hit before
# releasing. Do not move the desktop pointer.
const MENU_IDS := {"clear effects":"inspect", "bad effect":"away", "release shield":"escape",
	"mirror":"enter", "add shield":"keypad", "add glow":"withdraw"}

func _menu_pointer(ui, point: Vector2i, button: int, down: bool, wheel := 0) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_chat_hit", ui.chat.generation,
			ui.chat.view, point.x, point.y)
	var value: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_chat_pointer", ui.chat.generation,
			ui.chat.view, button, int(down), point.x, point.y, wheel, 0, 0)
	result.popupDispatch = {"x":point.x, "y":point.y, "hit":hit, "flags":value,
		"button":button, "down":down, "wheel":wheel, "focused":ui.chat._focused}
	if not value is int:
		_fail("Menu pointer dispatch failed " + str(value))
		return false
	return bool(value & 1)

func _menu_click(ui, point: Vector2i) -> bool:
	if not _menu_pointer(ui, point, 0, false) or not _menu_pointer(ui, point, 1, true): return false
	return _menu_pointer(ui, point, 1, false)

func _menu_trial(ui, native: Dictionary, id: String) -> bool:
	var menu: Dictionary = native.probe.menu
	if result.has("menuReleases") and id in result.menuReleases: return true
	if not result.has("menus"): result.menus = {}
	result.menuLast = menu
	if result.menus.has(id):
		if id == "withdraw" and menu.open:
			if menu.first == "withdraw" and menu.grabbed: result.menuHeld = true
			if menu.first == "changed" and not result.has("menuReplacement"):
				if menu.grabbed:
					_fail("Replacement row inherited the original CX grab")
					return false
				if not result.get("menuHeld", false):
					_fail("The replacement arrived before the menu press")
					return false
				# Use the replacement's actual position, even when CX has
				# repositioned the popup since the original press.
				var at := Vector2i(menu.x, roundi(lerpf(menu.top, menu.bottom, 0.25)))
				if not _menu_pointer(ui, at, 0, false):
					_fail("No motion on the replacement row")
					return false
				result.menuStaleRelease = _menu_pointer(ui, at, 1, false)
				result.menuReplacement = true
			return false
		if menu.open or menu.count != 0 or menu.modal: return false
		if id == "withdraw" and (not result.get("menuReplacement", false) or result.menuStaleRelease):
			_fail("The replacement inherited a previous menu press")
			return false
		if menu.grabbed:
			_fail("CX retained a pointer grab after closing " + id)
			return false
		if not result.has("menuReleases"): result.menuReleases = []
		result.menuReleases.append(id)
		if id == "withdraw": result.menuWithdrawn = true
		result.erase("menuLast")
		return true
	if native.windows != 2 or not menu.open or menu.first != id or not menu.modal or menu.count != 2 \
			or menu.x <= 0 or menu.top < 0 or menu.bottom <= menu.top or menu.popupFloats <= 0: return false
	var first := Vector2i(menu.x, roundi(lerpf(menu.top, menu.bottom, 0.25)))
	var second := Vector2i(menu.x, roundi(lerpf(menu.top, menu.bottom, 0.75)))
	_submitted = native.submitted
	if id == "inspect" and not result.has("menuFocusReleased"):
		var moved := _menu_pointer(ui, first, 0, false)
		result.menuFocusMotion = result.popupDispatch
		var pressed := _menu_pointer(ui, first, 1, true)
		result.menuFocusPress = result.popupDispatch
		if not moved or not pressed:
			_fail("CX popup motion=%s press=%s" % [moved, pressed])
			return false
		ui.nui._pointer(first, -3, false)
		var detached: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_chat_hit", ui.chat.generation,
				ui.chat.view, first.x, first.y)
		if not detached is int or detached == 3 or not ui.nui._failure.is_empty():
			_fail("Focus loss left the popup press live")
			return false
		result.menuFocusReleased = true
		return false
	result.menus[id] = menu
	match id:
		"inspect":
			if _menu_pointer(ui, first, 1, false):
				_fail("Reattached popup accepted a stale release")
				return false
			if not menu.disabled or not _menu_pointer(ui, first, 0, false, 1) or not _menu_click(ui, second):
				_fail("The CX menu did not capture the wheel and disabled row")
				return false
			var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_chat_hit", ui.chat.generation,
					ui.chat.view, first.x, first.y)
			if hit != 3 or not _menu_click(ui, first):
				_fail("Disabled row closed the menu or CX missed Inspect")
				return false
			result.menuDisabled = true
		"away":
			var outside := Vector2i(1, 1) if menu.top > 1 else Vector2i(1, menu.bottom + 10)
			var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_chat_hit", ui.chat.generation,
					ui.chat.view, outside.x, outside.y)
			if hit != 3 or not _menu_pointer(ui, outside, 1, true):
				_fail("Click-away did not reach CX")
				return false
			_menu_pointer(ui, outside, 1, false)
		"escape", "enter", "keypad":
			if _focused_trial and (not session.root.has_focus() or not ui.chat._focused):
				_fail("Focused menu test lost window or HUD focus before " + id)
				return false
			if not _menu_pointer(ui, first, 0, false):
				_fail("Menu did not take hover before " + id)
				return false
			var index := ["escape", "enter", "keypad"].find(id)
			var key: Key = [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER][index]
			var event := InputEventKey.new()
			event.physical_keycode = key
			event.keycode = key
			event.pressed = true
			if menu.keys[index] != key or not _menu_event(ui, event, key):
				_fail("CX did not take " + id)
				return false
			event.echo = true
			if not _menu_event(ui, event, key):
				_fail("Repeated menu key escaped capture")
				return false
			event.echo = false
			event.pressed = false
			if not _menu_event(ui, event, key) or ui.nui.key_input(event) or ui.nui._menu_key(key, 0):
				_fail("Closed popup kept a key or lost its release")
				return false
			if not result.has("menuKeys"): result.menuKeys = {}
			result.menuKeys[id] = key
			if _focused_trial: result.editor[id] = true
		"withdraw":
			if not _menu_pointer(ui, first, 0, false) or not _menu_pointer(ui, first, 1, true):
				_fail("CX could not start a held menu press")
	return false

const CARD_IDS := ["check", "look_pic", "item_pic"]
func _hover_card(ui, native: Dictionary, id: String) -> void:
	var target: Dictionary = native.probe.points[id]
	if not ui.nui._pointer(Vector2i(target.x, target.y), -2, false):
		_fail("Missing CX card element " + id)
		return
	_submitted = native.submitted
	_advance("card " + id, 12)

const GESTURES := ["click", "drop", "escape", "focus"]
func _drag_trial(ui, native: Dictionary) -> void:
	if native.submitted <= _submitted: return
	var probe: Dictionary = native.probe
	result.dragLast = {"step":step, "drag":probe.drag, "held":probe.held, "hit":probe.hovered, "windows":native.windows}
	if probe.drag.declarations != 2 or probe.drag.picks != 2 or native.windows != 2: return
	var index: int = result.drag.size()
	var gesture: String = GESTURES[index]
	var source := "look_pic" if gesture in ["click", "escape"] else "item_pic"
	var target := "item_pic" if source == "look_pic" else "look_pic"
	var src: Dictionary = probe.points[source]
	var dst: Dictionary = probe.points[target]
	var start := Vector2i(src.x, src.y)
	var end := Vector2i(dst.x, dst.y)
	_submitted = native.submitted
	match step:
		"item drag start":
			if not ui.nui._pointer(start, -2, false):
				_fail("Missing server item coverage")
				return
			_advance("item drag hover", 10)
		"item drag hover":
			if probe.hovered != source: return
			if not ui.nui._pointer(start, 0, true):
				_fail("Item press refused")
				return
			_advance("item drag press", 10)
		"item drag press":
			if probe.drag.active or probe.held.active or probe.held.pending or probe.held.vertices != 0:
				_fail("The declared drag source also began a pick")
				return
			if gesture == "click":
				ui.nui._pointer(start, 0, false)
				_advance("item drag released", 10)
			else:
				ui.nui._pointer(end, -2, false)
				_advance("item drag travel", 10)
		"item drag travel":
			if probe.hovered != target or not probe.drag.active or not probe.held.active or probe.held.vertices <= 0: return
			if not _held_pointer(ui, probe.held, "drag " + gesture): return
			if probe.held.pending or probe.held.cursor != 25 or (not probe.held.window and Vector2i(probe.held.x, probe.held.y) != end):
				_fail("Wrong carried image position or state")
				return
			result.dragCarry[gesture] = {"from":source, "to":probe.hovered, "image":probe.held.duplicate(true)}
			if gesture == "escape":
				if not ui.nui._escape(0) or ui.nui._escape(0) or not ui.nui._failure.is_empty():
					_fail("CX did not consume exactly one drag Escape")
					return
			if gesture == "focus": ui.nui._pointer(end, -3, false)
			ui.nui._pointer(end, 0, false)
			_advance("item drag released", 10)
		"item drag released":
			if probe.drag.active or probe.held.active or probe.held.pending or probe.held.cursor != -1 or probe.held.vertices != 0: return
			result.drag.append(gesture)
			if result.drag.size() < GESTURES.size():
				_advance("item drag start", 10)
			else:
				result.dragReleased = probe.drag.duplicate(true)
				result.erase("dragLast")
				_advance("clear cloak", 15)

# Only the opt-in loopback check activates its own window. No desktop
# input injection. Both mouse and keyboard events go through the viewport.
func _edit_click(point: Dictionary) -> void:
	var pos: Vector2 = session.root.get_final_transform().affine_inverse() * Vector2(point.x, point.y)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = pos
		click.global_position = pos
		click.pressed = down
		session.root.push_input(click, true)
		if down and session._alloy_renderer.area_clock_version == 18:
			var nui = session.gameplay_ui.nui
			if nui._buttons.get(0) != nui.Press.HUD:
				_fail("CX missed the editor press or delivered it outside the HUD")
				return
			result.editorHudPresses = result.get("editorHudPresses", 0) + 1

func _edit_trial(ui, native: Dictionary) -> void:
	var probe: Dictionary = native.probe
	var points: Dictionary = probe.points
	if native.submitted <= _submitted: return
	if step == "editor focus":
		if not session.root.has_focus() or not ui.chat._focused or not points.has("edit"): return
		if ui.nui.editing() or ui.key_bindings.blocked() or not session.keyboard.enabled():
			_fail("Gameplay keys were unavailable before editing")
			return
		var event := InputEventKey.new()
		event.physical_keycode = KEY_W
		event.keycode = KEY_W
		event.pressed = true
		if not ui.key_bindings.action_matches(90, event, true):
			_fail("Expected the private profile's forward binding")
			return
		result.editor = {"focused":true, "binding":90}
		_edit_click(points.edit)
		result.editor.down = ui.nui._buttons.has(0)
		_submitted = native.submitted
		_advance("editor key", 12)
		return
	if not session.root.has_focus() or not ui.chat._focused or ui.chat.keyboard or ui.playing_options_active:
		_fail("Private editor lost focus to another window")
		return
	if step == "editor key":
		if not ui.nui.editing(): return
		if not ui.key_bindings.blocked() or session.keyboard.enabled():
			_fail("Gameplay still owns keys while the NUI field is active")
			return
		result.editor.blocked = true
		var letter := InputEventKey.new()
		letter.physical_keycode = KEY_W
		letter.keycode = KEY_W
		letter.unicode = 119
		letter.pressed = true
		session.root.push_input(letter, true)
		result.editor.captured = ui.nui._keys.has(KEY_W)
		result.editor.moved = session.keyboard.physical_held.has(KEY_W) or session.keyboard.moving
		letter.pressed = false
		letter.unicode = 0
		session.root.push_input(letter, true)
		if not result.editor.captured or ui.nui._keys.has(KEY_W) or result.editor.moved:
			_fail("A bound letter failed to reach only the native field")
			return
		result.editor.released = true
		_submitted = native.submitted
		_advance("editor leave", 12)
		return
	if step == "editor leave":
		if native.submitted < _submitted + 2: return
		if not ui.nui.editing() or not points.has("original"):
			_fail("Edit lost before leaving the field")
			return
		_edit_click(points.original)
		_submitted = native.submitted
		_advance("editor restore", 12)
		return
	if ui.nui.editing() or ui.key_bindings.blocked() or not session.keyboard.enabled(): return
	result.editor.restored = ui.nui._buttons.is_empty() and ui.nui._keys.is_empty()
	_submitted = native.submitted
	_advance("open root", 15)

func _menu_event(ui, event: InputEventKey, key: Key) -> bool:
	if not _focused_trial:
		return ui.nui._menu_down(event, key) if event.pressed else ui.nui.key_input(event)
	if not session.root.has_focus() or not ui.chat._focused: return false
	session.root.push_input(event, true)
	return ui.nui._menu_keys.has(key) == event.pressed and not ui.chat.keyboard \
			and not ui.playing_options_active and not session.keyboard.moving

const LocalCheck = preload("res://tools/alloy/config_check.gd")
const MenuPointer = preload("res://tools/alloy/hud_tooltip_check.gd")

func _local_options(pregame: bool) -> String:
	var child = session.stock_options
	var owner = session.render_settings
	var menu = session.render_menu
	var window: Window = session.root
	var field := "show_pregenerated" if pregame else "client/block_gameplay_input_in_options"
	if child is Control or owner is CanvasItem or "content" in owner or "client_option_nodes" in owner \
			or child.visible or not owner.stock_edit_originals.is_empty():
		return "Competing Game Options controls or transaction"
	if pregame:
		var ui = menu.pregame
		if not session.probe_pre_main_click(ui, "optionsbutton") or not await session.await_pregame_page(ui, ui.options, "options"):
			return "Missing pregame Options parent"
		if not session.probe_pre_main_click(ui, "gamebutton"): return "Pregame Game Options missed"
	else:
		var panel = menu.native_frame
		for i in 90:
			if session.closing: return "Lost Options parent"
			if panel.presented and panel.button_admitted("gamebutton"): break
			await RenderingServer.frame_post_draw
		var target: Rect2 = panel.bounds("gamebutton")
		var at := target.get_center()
		if not target.has_area() or panel.pick(at) != 1: return "Missing native Game Options hit"
		MenuPointer.Tips._move(window, at)
		MenuPointer._button(window, at, true)
		MenuPointer._button(window, at, false)
	var issue := await LocalCheck.wait_for(session, child, "@search")
	if not issue.is_empty(): return issue
	var view: int = child.view
	var original: Dictionary = owner.stock_edit_originals
	var fact := field.trim_prefix("client/")
	if view <= 0 or not original.has(fact) or not original[fact] is bool:
		return "No draft of " + fact
	var before: bool = original[fact]
	var submitted := -1
	var commands := -1
	if pregame:
		if session.world != null or child._pre != session._alloy_renderer._main_view or child._pre <= 0 or child._connection != -1:
			return "Missing local pregame context"
	else:
		var live: Dictionary = session._alloy_renderer.stats().nui
		submitted = live.submitted
		commands = live.commands
		if child._pre != 0 or child._connection != session.session_connection or not live.live \
				or live.windows != 4 or live.probe.modelSlots != 0 or view <= result.config.pregame.view:
			return "Local settings lost the active session or covered models"
	if pregame:
		var preset: Dictionary = owner.window_appearance.duplicate(true)
		issue = await LocalCheck.find(session, child, "client/window_appearance")
		if not issue.is_empty(): return issue
		issue = await LocalCheck.click(session, child, "client/window_appearance")
		if not issue.is_empty(): return issue
		issue = await LocalCheck.click(session, child, "appearance/enabled")
		if not issue.is_empty(): return issue
		if child._appearance == null or child._appearance.fields()[0].value == preset.enabled:
			return "No utility appearance preview"
		issue = await LocalCheck.click(session, child, "@cancel")
		if not issue.is_empty(): return issue
		if child._appearance != null or owner.window_appearance != preset or child.view != view \
				or not is_same(original, owner.stock_edit_originals):
			return "Utility preset closed or changed its owner"
		issue = await LocalCheck.click(session, child, "@licences")
		if not issue.is_empty(): return issue
		if not child.licences_open(): return "Missing native licence window"
		issue = await LocalCheck.click(session, child, "@back")
		if not issue.is_empty(): return issue
		if child.licences_open() or child.view != view or not is_same(original, owner.stock_edit_originals):
			return "Licences replaced the settings owner"
		result.utility = {"edited":true, "cancelled":true, "parent":view, "licences":true}
	issue = await LocalCheck.find(session, child, field)
	if not issue.is_empty(): return issue
	issue = await LocalCheck.click(session, child, field)
	if not issue.is_empty(): return issue
	for tick in 30:
		if owner.stock_values()[fact] != before: break
		await session.process_frame
	var preview: bool = owner.stock_values()[fact]
	if preview == before or (not pregame and session.playing_options_blocks_gameplay() != preview):
		return "The native setting did not preview " + fact
	var water: Dictionary
	if not pregame:
		water = session._alloy_renderer.stats().waterNoise
		if (session._alloy_renderer.area_clock_version == 18 and not water.shinyBound) \
				or "water_wave_quality" in owner or "water_reflection_quality" in owner or water.shiny != owner.stock_shiny_water \
				or not water.resident or water.failed or "_stock_water_factory" in session or "_stock_water_installed_profile" in session:
			return "Missing native water before preview"
		issue = await LocalCheck.find(session, child, "stock_shiny_water")
		if not issue.is_empty(): return issue
		issue = await LocalCheck.click(session, child, "stock_shiny_water")
		if not issue.is_empty(): return issue
		var changed: Dictionary = session._alloy_renderer.stats().waterNoise
		if (session._alloy_renderer.area_clock_version == 18 and not changed.shinyBound) \
				or changed.shiny == water.shiny or changed.shiny != owner.stock_shiny_water or changed.id != water.id \
				or changed.failed or not changed.resident: return "Missing live water preview"
		result.settingWater = {"before":water.shiny, "preview":changed.shiny, "id":water.id}
	issue = await LocalCheck.click(session, child, "@cancel")
	if not issue.is_empty(): return issue
	for tick in 90:
		if not child.visible: break
		await session.process_frame
	if child.visible or child.view != 0 or not owner.stock_edit_originals.is_empty() or owner.stock_values()[fact] != before:
		return "Game Options did not roll back " + fact
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"config_flags", view)
	if not stale is String or not "Stale local Game Options" in stale: return "Retired settings accepted input"
	if pregame:
		var ui = menu.pregame
		if not await session.await_pregame_page(ui, ui.options, "options") or not session.probe_pre_main_click(ui,"closebutton") \
				or not await session.await_pregame_page(ui, ui.main, "main"):
			return "Missing pregame parent after transaction"
	else:
		for tick in 90:
			if menu.modal_lease.active and menu.native_frame.presented: break
			await RenderingServer.frame_post_draw
		var live: Dictionary = session._alloy_renderer.stats().nui
		if not menu.modal_lease.active or not menu.native_frame.presented or live.windows != 4 \
				or live.probe.modelSlots != 0 or live.pending != 0 or live.commands <= commands or live.submitted != submitted:
			return "Server windows received local input or lost their owner"
		var back: Dictionary = session._alloy_renderer.stats().waterNoise
		if (session._alloy_renderer.area_clock_version == 18 and not back.shinyBound) \
				or back.shiny != water.shiny or back.shiny != owner.stock_shiny_water or back.id != water.id \
				or back.failed or not back.resident: return "Missing live water rollback"
		result.settingWater.restored = back.shiny
		result.settingWater.restoredId = back.id
	result.config["pregame" if pregame else "playing"] = {"field":field, "view":view, "before":before,
		"preview":preview, "restored":owner.stock_values()[fact], "stale":true, "serverWindows":0 if pregame else 4}
	return ""

func _check_local(pregame: bool) -> void:
	_advance("config pregame" if pregame else "config playing", 35)
	var issue := await _local_options(pregame)
	if not issue.is_empty():
		_fail(issue)
		return
	if pregame:
		_advance("main menu")
	else:
		session.render_menu.dismiss()
		_advance("resume model", 20)

func _interact(ui, native: Dictionary, inventory: Variant) -> void:
	if step.begins_with("editor "):
		_edit_trial(ui, native)
		return
	if step.begins_with("item drag "):
		_drag_trial(ui, native)
		return
	var probe: Dictionary = native.probe
	var points: Dictionary = probe.points
	if step == "grandchild":
		if native.windows != 4 or native.jui != 1 or native.submitted <= _submitted or native.pending != 0: return
		if native.commands <= result.startCommands or native.widgets <= 0 or ui.nui.get_child_count() != 0:
			_fail("Missing CX submissions or old NUI controls still mounted")
			return
		if result.has("model") and (probe.modelUses < result.model.uses or probe.modelWidth != 64 or probe.modelHeight != 64):
			_fail("Lost the server NUI jar model receipt")
			return
		if result.has("model"):
			if not probe.actor.equipmentTarget or probe.actor.pieces != 0 or probe.actor.retired <= result.actorBack.retired: return
		result.receipt = native
		result.transport = ui.nui.snapshot()
		if result.has("model"):
			if probe.modelOnPolicyChange != true or probe.modelSlots != 8 or probe.jarTexture <= 0:
				_fail("The jar lost its rendered image on the server background change")
				return
			if not _portrait(probe) or probe.portraitUses < result.model.portraitUses:
				_fail("Lost the cropped server NUI portrait")
				return
			if not _sword(probe) or probe.swordUses < result.model.swordUses or probe.missingSwordVisits < result.model.missingSwordVisits:
				_fail("Lost the server NUI sword or missing-part receipt")
				return
			if not _hound(probe):
				_fail("Lost the server's animated creature model")
				return
			if not _item_models(probe):
				_fail("Lost the helmet or equipped preview on a server change")
				return
			if not _held_ready(ui, probe, "before cover"): return
			session.open_game_options()
			_advance("cover model", 20)
			return
		_advance("disconnect")
		return
	if step == "cover model":
		result.cover = {"modal":session.render_menu.modal_lease.active, "slots":probe.modelSlots,
			"hasInventory":inventory is Dictionary, "windows":native.windows}
		if not session.render_menu.modal_lease.active or probe.modelSlots != 0: return
		if native.windows != 4 or probe.jarTexture != 0 or probe.portraitTexture != 0 or probe.swordTexture != 0:
			_fail("The suspended windows retained a model or lost their server owner")
			return
		if probe.retiredEquippedPieces != result.receipt.probe.retiredEquippedPieces + 1 \
				or probe.retiredEquippedPieces != probe.createdEquippedPieces or probe.helmTexture != 0 or probe.equippedTexture != 0:
			_fail("An item view outlived its NUI window")
			return
		if probe.houndRetired != result.receipt.probe.houndRetired + 1 or probe.houndTexture != 0:
			_fail("The hound outlived the NUI view")
			return
		result.blankCovered = _blank_release(probe)
		if result.blankCovered != result.blankReturn:
			_fail("The dismissed appearance changed while the NUI was covered")
			return
		if probe.retiredSwordPieces != result.receipt.probe.retiredSwordPieces + 3:
			_fail("CX did not release all three sword pieces with the model slots")
			return
		result.held.covered = probe.held.duplicate(true)
		if probe.held.active or probe.held.pending or probe.held.cursor != -1 or probe.held.vertices != 0:
			_fail("The covered NUI retained a hold")
			return
		if probe.menu.open or probe.menu.attached or probe.skin != null:
			_fail("The suspended HUD retained its CX menu window or skin")
			return
		if probe.cards.attached or probe.cards.icons or probe.cards.looks or probe.cards.floats or probe.cards.images:
			_fail("The server card kept a window, draw or icon owner under options")
			return
		result.cardsHidden = probe.cards
		result.menuHidden = true
		result.hiddenSlots = probe.modelSlots
		result.hiddenSwordTexture = probe.swordTexture
		if _focused_trial:
			_check_local(false)
			return
		session.render_menu.dismiss()
		_advance("resume model", 20)
		return
	if step == "resume model":
		var before: Dictionary = result.receipt.probe
		if session.render_menu.modal_lease.active or probe.modelUses <= before.modelUses or probe.portraitUses <= before.portraitUses: return
		if probe.swordUses <= before.swordUses or probe.missingSwordVisits <= before.missingSwordVisits: return
		if native.windows != 4 or probe.modelSlots != 8 or probe.jarTexture <= 0 or probe.jarTexture == before.jarTexture \
				or probe.modelWidth != 64 or probe.modelHeight != 64:
			_fail("NUI did not reacquire the original model through a fresh CX image")
			return
		if not _portrait(probe) or probe.portraitTexture == before.portraitTexture:
			_fail("NUI did not reacquire the cropped portrait through a fresh CX image")
			return
		if not _sword(probe) or probe.swordTexture == before.swordTexture:
			_fail("NUI did not reacquire the three-part sword through a fresh CX image")
			return
		if probe.helmUses <= before.helmUses or probe.equippedUses <= before.equippedUses: return
		if not _item_models(probe) or probe.helmTexture == before.helmTexture or probe.equippedTexture == before.equippedTexture:
			_fail("Expected fresh helmet and equipped previews")
			return
		if not _hound(probe) or probe.houndUses <= before.houndUses or probe.houndTexture == before.houndTexture: return
		if _blank_release(probe) != result.blankReturn:
			_fail("An old appearance or NPC image returned on resume")
			return
		if not _held_ready(ui, probe, "after cover"): return
		if not probe.skin is Dictionary or not probe.menu.attached: return
		if not probe.cards.attached or probe.cards.looks != 1: return
		result.resumed = native
		if _travel_trial:
			var current: Dictionary = session._alloy_renderer.stats()
			if not _readout_ready(current): return
			result.visits.append(_visit_sample(session.world, current))
			_advance("trigger", 20)
			return
		_advance("disconnect")
		return
	if step.begins_with("card "):
		if native.submitted <= _submitted: return
		var card_id: String = CARD_IDS[result.cards.size()]
		var entry: Dictionary = probe.cards
		result.lastCard = {"hovered":probe.hovered, "card":entry}
		if probe.hovered != card_id or not entry.attached or entry.count != CARD_IDS.size() \
				or entry.key != card_id or entry.looks != 1 or entry.text <= 0 or entry.floats <= entry.images \
				or entry.slots != (2 if card_id == "check" else 1) or entry.images < entry.slots * 48: return
		if card_id == "check" and entry.icons != 2: return
		if card_id == "item_pic" and (not entry.named or not entry.stacked): return
		result.cards[card_id] = entry
		result.erase("lastCard")
		if result.cards.size() < CARD_IDS.size():
			_hover_card(ui, native, CARD_IDS[result.cards.size()])
		else:
			_submitted = native.submitted
			_advance("open root", 15)
		return
	if step == "probe model":
		if native.submitted <= _submitted: return
		if probe.hovered != "model_pic":
			result.lastHit = {"expected":"model_pic", "actual":probe.hovered, "point":points.get("model_pic")}
			return
		result.modelInput = {"start":probe.jarEye, "hit":probe.hovered, "spot":probe.jarSpot, "drag":probe.jarDrag,
				"zoom":probe.jarZoom}
		var pixel: Vector2i = ui.nui._pixel(_at)
		if not ui.nui._pointer(pixel, -2, false, 1) or not ui.nui._pointer(pixel, 0, true):
			_fail("Model image did not receive native input")
			return
		_submitted = native.submitted
		_advance("turn model", 15)
		return
	if step == "turn model":
		if native.submitted <= _submitted: return
		result.modelInput.zoomed = probe.jarEye
		ui.nui._pointer(ui.nui._pixel(_at) + Vector2i(16, 0), -2, false)
		_submitted = native.submitted
		_advance("drag beyond model", 15)
		return
	if step == "drag beyond model":
		if native.submitted <= _submitted: return
		result.modelInput.turned = probe.jarEye
		ui.nui._pointer(ui.nui._pixel(_at) + Vector2i(80, 0), -2, false)
		_submitted = native.submitted
		_advance("release model", 15)
		return
	if step == "release model":
		if native.submitted <= _submitted: return
		result.modelInput.beyond = probe.jarEye
		result.modelInput.wheels = probe.modelWheels
		ui.nui._pointer(ui.nui._pixel(_at) + Vector2i(80, 0), 0, false)
		if not result.modelInput.spot or probe.modelWheels != 1:
			_fail("CX did not route the wheel to the jar image")
			return
		# CX delivers one pointer position per input frame. Finish the release
		# before sending the wheel at the neighboring image.
		_submitted = native.submitted
		_advance("wheel beside model", 15)
		return
	if step == "wheel beside model":
		if native.submitted <= _submitted: return
		var portrait: Dictionary = points.model_portrait
		_at = session.root.get_final_transform().affine_inverse() * Vector2(portrait.x, portrait.y)
		if not ui.nui._pointer(ui.nui._pixel(_at), -2, false, 1):
			_fail("Missing NUI coverage at portrait")
			return
		_submitted = native.submitted
		_advance("beside model", 15)
		return
	if step == "beside model":
		if native.submitted <= _submitted: return
		result.modelInput.released = probe.jarEye
		result.modelInput.neighbor = probe.hovered
		result.modelInput.neighborSpot = probe.jarSpot
		result.modelInput.neighborWheels = probe.modelWheels
		if probe.hovered != "model_portrait" or probe.jarSpot or probe.modelWheels != 1:
			_fail("CX routed a neighboring image to the jar")
			return
		# A plain image has no checkbox bind or click callback. Wait
		# for CX to expire its pending pick before leaving that image.
		_held_pixel = ui.nui._pixel(_at)
		if not ui.nui._pointer(_held_pixel, 0, true):
			_fail("Lost the portrait before pickup")
			return
		_submitted = native.submitted
		_advance("unanswered", 15)
		return
	if step == "unanswered":
		if native.submitted <= _submitted or not _held_ready(ui, probe, step): return
		result.held.unanswered.submitted = native.submitted
		if not ui.nui._pointer(_held_pixel, 0, false):
			_fail("Lost portrait on release")
			return
		_advance("expired", 15)
		return
	if step == "expired":
		if probe.watched or probe.held.active and not probe.held.pending:
			_fail("Unexpected reply to the portrait pickup")
			return
		if not _held_ready(ui, probe, step): return
		result.held.expired.elapsed = probe.held.sincePress
		result.held.expired.submitted = native.submitted
		var jar: Dictionary = points.model_pic
		_at = session.root.get_final_transform().affine_inverse() * Vector2(jar.x, jar.y)
		ui.nui._pointer(ui.nui._pixel(_at), -2, false)
		_submitted = native.submitted
		_advance("revisit jar", 15)
		return
	if step == "revisit jar":
		if native.submitted <= _submitted or probe.hovered != "model_pic": return
		if _focused_trial and session._alloy_renderer.area_clock_version == 18:
			MenuPointer._button(session.root, _at, true)
			if ui.nui._buttons.get(0) != ui.nui.Press.HUD:
				_fail("The active HUD did not forward the model press")
				return
		elif not ui.nui._pointer(ui.nui._pixel(_at), 0, true):
			_fail("Lost jar before second press")
			return
		ui.nui._pointer(ui.nui._pixel(_at) - Vector2i(15, 0), -2, false)
		_submitted = native.submitted
		_advance("cancel model", 15)
		return
	if step == "cancel model":
		if native.submitted <= _submitted: return
		result.modelInput.beforeCancel = probe.jarEye
		if _focused_trial and session._alloy_renderer.area_clock_version == 18:
			# The next viewport motion has no mouse buttons held.
			MenuPointer.Tips._move(session.root, _at)
			if ui.nui._buttons.has(0) or not ui.nui._failure.is_empty():
				_fail("The HUD kept a cancelled model press")
				return
			result.modelInput.hudCancelled = true
		else:
			ui.nui._pointer(ui.nui._pixel(_at), -3, false)
		ui.nui._pointer(ui.nui._pixel(_at) - Vector2i(70, 0), -2, false)
		_submitted = native.submitted
		_advance("after cancel", 15)
		return
	if step == "after cancel":
		if native.submitted <= _submitted: return
		result.modelInput.afterCancel = probe.jarEye
		_submitted = native.submitted
		_advance("open root", 15)
		return
	var id: String = _controls[_action]
	if step == "hover " + id:
		if native.submitted <= _submitted: return
		if probe.hovered != id or int(probe.index) != _row:
			result.lastHit = {"expected":id, "actual":probe.hovered, "index":probe.index, "point":points.get(id)}
			return
		if not ui.nui.blocks_pointer(_at):
			_fail("CX hover without native pointer coverage")
			return
		result.hits.append({"id":id, "row":_row})
		_submitted = native.submitted
		var press_pixel: Vector2i = ui.nui._pixel(_at)
		if _action == 0 and result.has("held"): _held_pixel = press_pixel
		if not ui.nui._pointer(press_pixel, 0, true):
			_fail("CX declined the native press")
			return
		_advance("press " + id, 15)
		return
	if step == "press " + id:
		if native.submitted <= _submitted: return
		if _action == 0 and result.has("held") and not _held_ready(ui, probe, "pending"): return
		if not ui.nui._pointer(ui.nui._pixel(_at), 0, false):
			_fail("CX declined the native release")
			return
		_submitted = native.submitted
		_action += 1
		_advance(_responses[_action - 1], 30)
		return
	if native.submitted <= _submitted or not points.has(id): return
	if MENU_IDS.has(step) and not _menu_trial(ui, native, MENU_IDS[step]): return
	if step in ["effects", "clear effects", "bad effect"]:
		# Observe the independent object update before the next server edit.
		if not _value_since.has(step): _value_since[step] = Time.get_ticks_msec()
		if Time.get_ticks_msec() - _value_since[step] < 1600: return
	match step:
		"open root":
			if not probe.opened or not points.has("original") or native.windows != 1: return
			if OS.get_environment("NWNANALOG_ALLOY_NUI_ITEM_CHECK") == "1":
				result.item = {"bound":probe.itemBound, "uses":probe.itemUses, "width":probe.itemWidth, "height":probe.itemHeight}
				if not probe.itemBound or probe.itemUses < 2: return
			if OS.get_environment("NWNANALOG_ALLOY_NUI_LOOK_CHECK") == "1":
				result.look = {"uses":probe.lookUses, "width":probe.lookWidth, "height":probe.lookHeight}
				if probe.lookUses < 2: return
			if OS.get_environment("NWNANALOG_ALLOY_NUI_MODEL_CHECK") == "1":
				if not probe.skin is Dictionary or not probe.menu.attached: return
				result.skin = probe.skin
				if not probe.skin is Dictionary or probe.skin.size <= 0 or probe.skin.bytes <= 0:
					_fail("The server window has no CX menu font declaration")
					return
				result.model = {"uses":probe.modelUses, "width":probe.modelWidth, "height":probe.modelHeight,
					"portraitUses":probe.portraitUses, "portraitTexture":probe.portraitTexture,
					"portraitWidth":probe.portraitWidth, "portraitHeight":probe.portraitHeight,
					"jarTexture":probe.jarTexture, "swordTexture":probe.swordTexture, "swordUses":probe.swordUses,
					"swordParts":probe.swordParts, "missingSwordVisits":probe.missingSwordVisits,
					"helmTexture":probe.helmTexture, "helmUses":probe.helmUses, "helmPlt":probe.helmPlt, "helmRows":probe.helmRows,
					"equippedBound":probe.equippedBound, "equippedTexture":probe.equippedTexture, "equippedParts":probe.equippedParts,
					"equippedVisits":probe.equippedVisits, "equippedUses":probe.equippedUses,
					"suppliedBase":probe.suppliedBase, "suppliedModels":probe.suppliedModels, "suppliedColors":probe.suppliedColors}
				if probe.modelUses <= 0 or probe.portraitUses <= 0 or probe.swordUses <= 0 or probe.missingSwordVisits <= 0: return
				if probe.modelWidth != 64 or probe.modelHeight != 64:
					_fail("Unexpected size for the server NUI jar model")
					return
				if not _portrait(probe) or probe.modelSlots != 8:
					_fail("Expected eight server NUI model slots with the original portrait crop")
					return
				if not _sword(probe):
					_fail("Expected the three installed sword parts and rejection of the missing part")
					return
				if not _item_models(probe):
					if probe.equippedVisits < 20: return
					_fail("Missing server NUI helmet palette or equipped item preview")
					return
				if probe.blankTarget != "model:nwn_absent_56" or probe.blankUses != 0 or probe.blankTexture != 0 or probe.npc.uses != 0:
					_fail("Invalid initial absent target")
					return
				result.appearance = {"hand":probe.sampleHand, "visits":probe.houndVisits, "uses":probe.houndUses, "rows":probe.houndRows,
					"target":probe.houndTarget, "anim":probe.houndAnim, "race":probe.houndRace, "mesh":probe.houndMesh,
					"clip":probe.houndClip, "moved":probe.houndMoved, "texture":probe.houndTexture}
				if not _hound(probe):
					if probe.houndVisits < 40: return
					_fail("Missing CX appearance or named pose for app:179")
					return
				if _focused_trial and not result.has("editor"):
					_submitted = native.submitted
					if not session.root.has_focus():
						session.root.unfocusable = false
						session.root.grab_focus()
					_advance("editor focus", 12)
					return
				if not result.has("cards"):
					result.cards = {}
					_hover_card(ui, native, CARD_IDS[0])
					return
				if not result.has("modelInput"):
					if not points.has("model_pic"): return
					var jar: Dictionary = points.model_pic
					_at = session.root.get_final_transform().affine_inverse() * Vector2(jar.x, jar.y)
					if not ui.nui._pointer(ui.nui._pixel(_at), -2, false):
						_fail("Missing NUI coverage at jar")
						return
					_submitted = native.submitted
					_advance("probe model", 15)
					return
		"watch":
			# The menu response, item creation, equipment and previews arrive
			# independently. Use the response deadline, never a different
			# model's draw count, to bound this wait.
			_watch_wait = ""
			if not probe.watched: return
			if result.has("model"):
				if not probe.itemWorn or not probe.itemDisclosed or not _item_models(probe): return
				result.ground = probe.ground
				if not probe.ground.bound or not probe.ground.iconBound or probe.ground.uses < 2 \
						or probe.ground.iconUses < 2 or probe.ground.texture <= 0 or probe.ground.retired != 3 \
						or probe.ground.parts != LONGSWORD or not probe.ground.registered or probe.ground.empty:
					_watch_wait = "Missing disclosed loose item model or icon"
					return
				result.actorNpc = probe.npc
				if not _actor_image(probe.npc, "Creature") or not probe.npc.headBound or probe.npc.rightHandParts != 3 \
						or probe.npc.headModel != "helm_001" or probe.npc.liveHead != "helm_003" or not probe.npc.separateHead \
						or probe.npc.liveRight != LONGSWORD or probe.npc.rightModels != LONGSWORD:
					_watch_wait = "Missing NPC preview, distinct head or three weapon parts"
					return
				# A GE hand can arrive before the server transfers the item
				# out of the backpack. Test an actual equipment withdrawal.
				result.daggerEquipped = false
				var boxes: Array = ui.inventory.inventories.get("I", {}).get("entries", [])
				for box: Dictionary in boxes:
					if box.get("slot") != 16: continue
					var dagger: Dictionary = ui.inventory.objects.get(int(box.id), {})
					var where: Variant = dagger.get("inventoryLocation")
					result.daggerEquipped = where is Dictionary and where.get("channel") == "I" \
							and where.get("ownerId") == ui.controlled_id and where.get("slot") == 16 \
							and dagger.get("inventoryLocationStatus") == "current" \
							and dagger.get("item", {}).get("baseItem") == 22
					break
				# If the initial inventory snapshot arrived before ActionEquipItem,
				# a closed backpack may never be sent a move. Ask for the real
				# inventory once after seeing the equipped model, then close it
				# before the controlled withdrawal. Never promote a GE to a GI.
				if not result.has("inventoryRefresh"):
					if probe.actor.liveRight != DAGGER or not inventory is Dictionary: return
					result.inventoryRefresh = "opening"
					result.equippedBeforeRefresh = result.daggerEquipped
					ui.toggle_inventory()
					return
				if not result.daggerEquipped or not inventory is Dictionary: return
				if result.inventoryRefresh == "opening":
					if not inventory.open or inventory.owner != ui.controlled_id or inventory.awaiting >= 0: return
					result.inventoryRefresh = "closing"
					ui.toggle_inventory()
					return
				if result.inventoryRefresh == "closing":
					if inventory.open or ui.inventory.ui.wanted: return
					result.inventoryRefresh = "closed"
				result.actorWorn = probe.actor
				if not _actor_image(probe.actor, "Player") or not probe.actor.wear.begins_with("@look:") \
						or probe.actor.forearmParts != 1 or probe.actor.forearmModel != "ashto_011" \
						or probe.actor.liveRight != DAGGER or probe.actor.rightModels != DAGGER:
					_watch_wait = "Missing preview-only shield on the equipped player"
					return
				if probe.actor.texture == probe.npc.texture or probe.actor.appearance == probe.npc.appearance:
					_fail("Actor previews shared the same target")
					return
		"borrow":
			result.groundRemoved = probe.ground
			if probe.ground.target != result.ground.target or probe.ground.icon != result.ground.icon:
				_fail("The server changed the loose item bindings during withdrawal")
				return
			if probe.ground.bound or probe.ground.iconBound or probe.ground.texture != 0 \
					or not probe.ground.parts.is_empty() or probe.ground.retired != 6 \
					or probe.ground.registered or not probe.ground.empty: return
			result.borrowPlayer = probe.actor
			result.borrowNpc = probe.npc
			if not _redressed(probe.actor, "Player", result.actorWorn) or probe.actor.wear != "zz" \
					or not probe.actor.rejectedWear or probe.actor.waiting or not probe.actor.handEmpty \
					or probe.actor.forearmParts != 0 or probe.actor.rightModels != DAGGER: return
			if probe.npc.bound and probe.npc.usesSinceBuild > 8 and probe.npc.liveHead == "helm_003" and not probe.npc.headBound:
				_fail("Missing head after restoring the equipped NPC helmet")
				return
			if not _dagger(probe.npc, result.actorNpc, false) or probe.npc.headModel != probe.npc.liveHead: return
		"withdraw":
			result.withdrawPlayer = probe.actor
			result.withdrawNpc = probe.npc
			result.ogre = {"hand":probe.sampleHand, "target":probe.houndTarget, "mesh":probe.houndMesh, "race":probe.houndRace,
				"clip":probe.houndClip, "moved":probe.houndMoved, "texture":probe.houndTexture,
				"retired":probe.houndRetired, "uses":probe.houndUses, "rows":probe.houndRows}
			if probe.houndTarget != "app:127" or probe.houndMesh != "c_ogrea" or probe.houndTexture <= 0 \
					or probe.houndClip != "ctaunt" or not probe.houndMoved or probe.houndRetired < 1: return
			if probe.actor.liveRight.size() or not _actor_image(probe.actor, "Player", result.borrowPlayer): return
			if not probe.actor.requested or not probe.actor.bound or probe.actor.waiting or probe.actor.held \
					or probe.actor.baseItem != 1 or probe.actor.rightModels != LONGSWORD:
				if probe.actor.usesSinceBuild > 100: _fail("Missing disclosed NPC sword in the player preview")
				return
			if not _redressed(probe.npc, "Creature", result.borrowNpc) or probe.npc.wear != result.borrowNpc.wear \
					or probe.npc.held or probe.npc.disclosed or probe.npc.bound or not probe.npc.waiting \
					or not probe.npc.handEmpty or probe.npc.rightModels != LONGSWORD or probe.npc.liveRight != LONGSWORD: return
		"return dagger":
			result.returnPlayer = probe.actor
			result.returnNpc = probe.npc
			result.wornIcon = probe.wornIcon
			if probe.wornIcon.uses < 2 or not probe.wornIcon.matchingSource: return
			if not _actor_image(probe.actor, "Player", result.withdrawPlayer) or probe.actor.liveRight != DAGGER: return
			if probe.actor.wear != result.withdrawPlayer.wear or not probe.actor.bound or probe.actor.held \
					or probe.actor.rightModels != LONGSWORD or probe.actor.freshOwner: return
			if not _dagger(probe.npc, result.withdrawNpc, true) or probe.npc.wear != result.borrowNpc.wear: return
		"clear dagger":
			result.clearPlayer = probe.actor
			result.clearNpc = probe.npc
			if not _hound(probe) or probe.houndRetired <= result.ogre.retired: return
			if not _redressed(probe.npc, "Creature", result.returnNpc) or probe.npc.wear != "" \
					or not probe.npc.handEmpty or probe.npc.waiting or probe.npc.rightModels != LONGSWORD: return
			if not _actor_image(probe.actor, "Player", result.returnPlayer) or probe.actor.forearmParts != 1 \
					or probe.actor.wear != result.actorWorn.wear or probe.actor.forearmModel != "ashto_011": return
			if not probe.itemWorn or not probe.itemDisclosed or not _item_models(probe): return
		"borrow armor":
			result.armorNpc = probe.npc
			if not probe.npc.requested or probe.npc.baseItem != 16 or not probe.npc.held: return
			if probe.npc.rejectedWear:
				if probe.npc.uses > result.clearNpc.uses + 8: _fail("CX refused disclosed chest equipment: " + str(probe.npc.reason))
				return
			if not probe.npc.dressed or not probe.npc.armorBound or probe.npc.pieces <= 1 \
					or not probe.npc.rendered or probe.npc.usesSinceBuild < 2: return
			if probe.npc.armorModels == probe.npc.wearerModels or probe.npc.rightModels != LONGSWORD \
					or probe.npc.headModel != probe.npc.liveHead or not probe.npc.headBound: return
			if not probe.npc.sameBody or not probe.npc.moving or not probe.itemWorn: return
		"clear armor":
			result.clearArmor = probe.npc
			if not _redressed(probe.npc, "Creature", result.armorNpc) or probe.npc.wear != "" \
					or probe.npc.dressed or probe.npc.rejectedWear or probe.npc.waiting or not probe.itemWorn: return
		"borrow cloak":
			result.cloakNpc = probe.npc
			if not probe.npc.requested or probe.npc.baseItem != 80 or not probe.npc.disclosed or probe.npc.held: return
			if probe.npc.rejectedWear:
				if probe.npc.uses > result.clearArmor.uses + 8: _fail("CX refused disclosed cloak: " + str(probe.npc.reason))
				return
			if probe.npc.dressed and probe.npc.cloakBound and probe.npc.usesSinceBuild >= 3 and not probe.npc.cloakModel:
				_fail("CX selected the disclosed cloak but its viewport has no cloak mesh")
				return
			if not probe.npc.dressed or not probe.npc.cloakBound or probe.npc.cloakSlot != 3 \
					or not str(probe.npc.cloakModel).ends_with("_cloak_002") or not probe.npc.sameBody \
					or not probe.npc.rendered or probe.npc.usesSinceBuild < 2 or not probe.npc.moving \
					or probe.npc.headModel != probe.npc.liveHead or not probe.npc.headBound \
					or probe.npc.rightModels != LONGSWORD or not probe.itemWorn: return
		"withdraw cloak":
			result.withdrawCloak = probe.npc
			if not _redressed(probe.npc, "Creature", result.cloakNpc) or probe.npc.wear != result.cloakNpc.wear \
					or not probe.npc.waiting or probe.npc.disclosed or probe.npc.dressed or probe.npc.cloakBound \
					or probe.npc.rightModels != LONGSWORD or not probe.itemWorn: return
		"clear cloak":
			result.clearCloak = probe.npc
			if not _redressed(probe.npc, "Creature", result.cloakNpc) or probe.npc.wear != "" \
					or probe.npc.dressed or probe.npc.waiting or probe.npc.rejectedWear or not probe.itemWorn: return
			if not probe.actor.previewDiffuse is Array or probe.actor.previewDiffuse.is_empty() or not probe.actor.worldDiffuse is Array or probe.actor.worldDiffuse.is_empty(): return
			if not probe.actor.has("colorPulse") or probe.actor.colorPulse != null: return
			if not _listed_lights(probe.actor, [], 0): return
			if not _shield_clips(probe.actor, 0, false): return
			result.beforeEffects = probe.actor
		"effects":
			result.firstParams = [probe.npc.bodyParams, probe.npc.headParams]
			result.effects = probe.actor
			if probe.actor.effects != "147,408,351,175,243,153,512" or probe.actor.uses <= result.beforeEffects.uses + 3: return
			if not probe.actor.previewDiffuse is Array or not probe.actor.previewDiffuse.has("vdu_tex_stone"): return
			if not probe.actor.mounted or probe.actor.extras != ["vdr_eleshield"]:
				_fail("CX received the effect list without the elemental shield on the player preview")
				return
			if probe.actor.shiftWrite != [0.25, 0.25, 1.0, 0.5] or probe.actor.listedRows != [147.0, 408.0, 351.0, 175.0, 243.0, 153.0, 512.0] \
					or probe.actor.dollTint != [1.0, 1.0, 1.0, 1.0] or probe.actor.worldTint != result.beforeEffects.worldTint:
				_fail("Incorrect player preview or live tint after CX effect bind")
				return
			if not _color_pulse(probe.actor, 0) or probe.actor.colorPulse.opacity != 0.5: return
			if not _listed_lights(probe.actor, [175,243,153], 0, result.beforeEffects): return
			if not _shield_clips(probe.actor, 0, true): return
			if not _preview_audio(ui, 0, false): return
		"clear effects":
			result.nextParams = [probe.npc.bodyParams, probe.npc.headParams]
			result.clearEffects = probe.actor
			if not probe.actor.has("colorPulse") or probe.actor.colorPulse != null: return
			if not _listed_lights(probe.actor, [], 3, result.beforeEffects): return
			if not _shield_clips(probe.actor, 1, false): return
			if probe.actor.previewDiffuse != result.beforeEffects.previewDiffuse: return
			if probe.actor.effects != "" or probe.actor.extras != result.beforeEffects.extras \
					or not probe.actor.releasedEffect or probe.actor.dollTint != result.beforeEffects.dollTint \
					or probe.actor.worldTint != result.beforeEffects.worldTint or probe.actor.uses <= result.effects.uses + 2: return
		"bad effect":
			result.resetParams = [probe.npc.bodyParams, probe.npc.headParams]
			result.badEffect = probe.actor
			if probe.actor.effects != "147,295,465,175,513,65000" or not probe.actor.mounted or probe.actor.uses <= result.clearEffects.uses + 3: return
			if probe.actor.extras != ["vdr_eleshield"] or probe.actor.dollTint != result.beforeEffects.dollTint:
				_fail("Invalid effect row interfered with the valid shield")
				return
			if not probe.actor.previewDiffuse is Array or not probe.actor.previewDiffuse.has("vdu_tex_ice"): return
			if not _same_rows(probe.actor.listedRows, [147,295,465,175,513]) \
					or not _listed_lights(probe.actor, [175], 3, result.beforeEffects, result.effects): return
			if not _color_pulse(probe.actor, 2): return
			if not _shield_clips(probe.actor, 1, true): return
			# The installed quick pulse reaches its authored minimum before rising again.
			var pulse: Variant = probe.actor.pulse
			if pulse == null or not is_equal_approx(pulse.lowest, 0.3) or pulse.last <= 0.4 or probe.actor.colorPulse.opacity != pulse.last: return
			if not _preview_audio(ui, 1, true): return
		"release shield":
			result.releaseShield = probe.actor
			if not probe.actor.has("colorPulse") or probe.actor.colorPulse != null: return
			if not _listed_lights(probe.actor, [], 4, result.beforeEffects): return
			if not _shield_clips(probe.actor, 2, false): return
			if probe.actor.effects != "" or not probe.actor.releasedEffect or not probe.actor.extras.is_empty() \
					or probe.actor.uses <= result.badEffect.uses + 2: return
			if probe.actor.previewDiffuse != result.beforeEffects.previewDiffuse: return
			if probe.actor.pulse != null:
				_fail("Preview alpha program survived the clear")
				return
			if not _preview_audio(ui, 1, false): return
		"mirror", "add shield", "add glow", "drop shield", "drop glow", "add blue light", "drop blue light", "add darkness", "drop darkness", "clear mirror":
			var states := ["mirror", "add shield", "add glow", "drop shield", "drop glow", "add blue light", "drop blue light", "add darkness", "drop darkness", "clear mirror"]
			var index := states.find(step)
			if index == 0: result.mirror = []
			var previous: Dictionary = result.releaseShield if index == 0 else result.mirror[index - 1].actor
			var rows := _mirror_source(ui)
			result.mirrorProbe = {"actor":probe.actor, "rows":rows}
			if probe.actor.effects != ("" if step == "clear mirror" else "all") or probe.actor.uses <= previous.uses + 3: return
			# The private wizard already has two lights. Observe those before adding the test effects.
			var wanted: Array = [[175,243], [175,243,147], [175,243,147,408], [175,243,408],
				[175,243], [175,243,153], [175,243], [175,243,247], [175,243], [175,243]][index]
			if not _same_rows(rows.map(func(v): return v.row), wanted): return
			var ids := {}
			for source: Dictionary in rows:
				if source.shown != 1 or source.lasting != 1 or source.source != 0x7f000000 or source.node.is_empty(): return
				if source.id <= 0 or ids.has(source.id):
					_fail("Invalid or duplicate physical effect identity")
					return
				ids[source.id] = true
				if index > 0:
					for retained: Dictionary in result.mirror[index - 1].rows:
						if retained.row == source.row and retained.id != source.id:
							_fail("A retained player effect changed identity")
							return
			# Clearing the binding withdraws the writes from the preview, while
			# both original effects remain on the real actor.
			var matches: bool = probe.actor.has("listedRows") and (probe.actor.listedRows == null if step == "clear mirror" \
					else _same_rows(probe.actor.listedRows, wanted))
			if not matches or probe.actor.mounted != wanted.has(147) or not _mirror_lights(probe.actor, rows, index, previous):
				if probe.actor.uses > previous.uses + 90: _fail("CX did not mirror the player's active effect rows at " + step)
				return
			if not _preview_audio(ui, 1 if index == 0 else 2, index in [1, 2]): return
			if not probe.actor.has("colorPulse") or probe.actor.colorPulse != null: return
			if not _shield_clips(probe.actor, 2 if index < 3 else 3, wanted.has(147)): return
			# Inspect only the player view. An attached effect or a tint write
			# alone does not establish a mesh or emissive draw in this layer.
			if step != "clear mirror":
				var draws: Variant = probe.actor.get("previewDraws")
				if not draws is Dictionary or draws.issued <= 0 or draws.rect[2] <= 0 or draws.rect[3] <= 0 \
						or (draws.effectDraws > 0) != wanted.has(147) or (draws.blue > 0) != wanted.has(408):
					if probe.actor.uses > previous.uses + 90:
						_fail("CX preview draw mismatch at %s (expected %s, observed %s)" % [step, wanted, draws])
					return
			result.mirror.append(result.mirrorProbe)
			if step == "clear mirror":
				result.beforeMove = _item_state(probe)
				result.beforeMove.retiredHounds = probe.houndRetired
		"replacement":
			if not points.has("replaced") or points.has("original"): return
			if result.has("model"):
				result.afterRemoval = _item_state(probe)
				result.idle = {"hand":probe.sampleHand, "target":probe.houndTarget, "mesh":probe.houndMesh,
					"pose":probe.houndAnim, "expected":probe.idleClip, "clip":probe.houndClip,
					"moved":probe.houndMoved, "texture":probe.houndTexture, "retired":probe.houndRetired}
				if probe.houndTarget != "app:179" or probe.houndMesh != "c_hellhound" \
						or probe.houndAnim != "1" or probe.idleClip != "cpause1" or probe.houndClip != probe.idleClip \
						or not probe.houndMoved or probe.houndRetired <= result.beforeMove.retiredHounds or probe.houndTexture <= 0:
					# A visit to the old model while the server handles the click
					# tells us nothing about progression of the new animation.
					if probe.houndRetired > result.beforeMove.retiredHounds and probe.houndUsesSinceBuild > 80:
						_fail("Missing CX preview idle after the server pose change")
					return
				result.blank = {"target":probe.blankTarget, "type":probe.blankType, "body":probe.blankBody,
					"mesh":probe.blankMesh, "expected":probe.blankIdle, "clip":probe.blankClip, "moved":probe.blankMoved,
					"nodes":probe.blankNodes, "meshes":probe.blankMeshes, "rendered":probe.blankRendered,
					"wear":probe.blankWear, "refused":probe.blankRefused, "equipped":probe.blankEquipped,
					"attached":probe.blankAttached, "shield":probe.blankShield, "rows":probe.blankRows, "rootRows":probe.blankRootRows,
					"pieces":probe.blankParts, "npcUses":probe.npc.uses, "retiredParts":probe.blankRetiredParts,
					"texture":probe.blankTexture, "uses":probe.blankUses, "retired":probe.blankRetired}
				# The installed root is a skeleton. Only the equipped shield supplies a mesh.
				if probe.blankTarget != "app:6" or probe.blankType != "P" or probe.blankBody != "pmh0" or probe.blankMesh != probe.blankBody \
						or not probe.blankMoved or probe.blankIdle != "pause1" or probe.blankClip != probe.blankIdle or probe.blankTexture <= 0 \
						or probe.blankNodes != 56 or probe.blankMeshes != 0 or not probe.blankRendered or probe.blankUses < 2 \
						or probe.blankParts != 2 or not probe.blankEquipped or not probe.blankAttached or probe.blankShield != "ashto_011" \
						or probe.blankWear != result.actorWorn.wear or probe.blankRows != probe.blankRootRows \
						or probe.blankRefused != null or probe.blankRetired != 0 or probe.blankRetiredParts != 0 \
						or probe.blankTexture == probe.actor.texture or probe.npc.texture != 0:
					# The row can arrive after many draws of the other widget.
					# Count this image only. The response deadline also covers zero uses.
					if probe.blankUses > 80:
						_fail("Missing live left-forearm shield on the blank modular appearance")
					return
				if probe.npc.pieces != 0 or probe.npc.retired <= result.clearNpc.retired: return
				result.actorRemoved = probe.actor
				if probe.itemWorn or not probe.equippedBound: return
				if probe.actor.wear.begins_with("@look:0011") and probe.actor.rejectedWear:
					_fail("CX refused the helmet in the player preview")
					return
				if not _actor_image(probe.actor, "Player", result.clearPlayer) or probe.actor.originalOutfit: return
				if probe.actor.headModel != "helm_001" or not probe.actor.headBound or not probe.actor.separateHead \
						or probe.actor.liveHead == probe.actor.headModel or probe.actor.forearmParts != 0: return
				if probe.retiredEquippedPieces <= result.beforeMove.retired: return
				if probe.itemDisclosed:
					if probe.itemAdmissions <= result.beforeMove.admissions or probe.currentUses < 2 or not _item_models(probe): return
				elif probe.equippedTexture != 0: return
		"child":
			if native.windows != 3 or not points.has("toolbar_0"): return
			if result.has("model"):
				result.actorBack = probe.actor
				if not _actor_image(probe.actor, "Creature", result.actorRemoved) or not probe.actor.originalOutfit: return
				if probe.actor.wear != "" or probe.actor.headModel != result.actorWorn.headModel: return
				result.afterReturn = _item_state(probe)
				if probe.blankTarget != "model:nwn_absent_56" or probe.blankWear != "" or probe.blankTexture != 0 \
						or probe.blankRendered or probe.blankParts != 0 or probe.blankRetired != 1 or probe.blankRetiredParts != 2: return
				result.blankReturn = _blank_release(probe)
				if probe.blankRefused != null or probe.blankUses < result.blank.uses or probe.npc.uses != result.blank.npcUses:
					_fail("Unexpected shield refusal or stale NPC image on appearance retirement")
					return
				if not _hound(probe) or probe.houndRetired <= result.idle.retired: return
				if not probe.itemWorn or not probe.itemDisclosed or not _item_models(probe): return
				if probe.currentUses < 2 or probe.itemAdmissions < result.afterRemoval.admissions: return
				if probe.itemAdmissions == result.afterRemoval.admissions:
					if not result.afterRemoval.disclosed or probe.currentUses <= result.afterRemoval.uses: return
				if probe.retiredEquippedPieces + probe.equippedParts.size() != probe.createdEquippedPieces: return
		_:
			_fail("Unexpected trial step")
			return
	if result.has("held") and HELD_STEPS.has(step) and not result.held.has(step) and not _held_ready(ui, probe, step): return
	if result.has("auraForms") and step in AURA_STEPS and not _aura(probe, AURA_STEPS.find(step)): return
	if result.has("poseForms") and step in POSE_STEPS and not _pose_form(probe, POSE_STEPS.find(step)): return
	if step == "clear cloak" and not result.has("drag"):
		result.drag = []
		result.dragCarry = {}
		_submitted = native.submitted
		_advance("item drag start", 15)
		return
	if step == "effects":
		if native.windows != 2 or probe.drag.declarations != 0 or probe.drag.picks != 1: return
		result.dragCleared = probe.drag.duplicate(true)
	if step == "drop shield":
		if native.windows != 1 or probe.drag.declarations != 0: return
		result.dragClosed = true
	var point: Dictionary = points[id]
	_row = int(point.row)
	if id == "row": result.rowIndex = _row
	_at = session.root.get_final_transform().affine_inverse() * Vector2(point.x, point.y)
	if not session.root.get_visible_rect().has_point(_at):
		_fail("Server NUI control outside the test viewport")
		return
	_submitted = native.submitted
	if not ui.nui._interactive() or not ui.nui._pointer(ui.nui._pixel(_at), -2, false):
		_fail("Expected native pointer coverage at " + id)
		return
	_advance("hover " + id, 15)

# Lifetime check on the same installed module and disposable player. Only
# connection documents cross the area boundary. Never create them on rejoin.
func _visit_sample(world, state: Dictionary) -> Dictionary:
	var body: Dictionary = state.nui
	var probe: Dictionary = body.probe
	return {"generation":session.epoch, "area_id":world.area_id, "connection":session.session_connection,
		"actor":world.controlled_id, "device":state.device, "retired":state.retired,
		"windows":body.windows, "pending":body.pending, "documents":body.documents, "messages":body.messages,
		"submitted":body.submitted, "jui":body.jui, "slots":probe.modelSlots, "jar":probe.jarTexture,
		"creature":probe.houndTexture, "uses":probe.houndUses, "retiredModels":probe.houndRetired,
		"run":probe.sampleRun, "transport":session.gameplay_ui.nui.snapshot(),
		"localFonts":session.gameplay_ui.skin_owner.fonts.keys(),
		"localImages":session.gameplay_ui.skin_owner.stats.images}

func _travel_visit(world, ui, state: Dictionary) -> void:
	var before: Dictionary = result.visits[0]
	if session.session_connection != before.connection:
		_fail("Lost the NUI connection during area change")
		return
	if session.epoch <= before.generation or not is_instance_valid(world) or world.area_id == before.area_id: return
	if not world.ready_for_control() or not is_instance_valid(ui) or not ui.presentation_enabled: return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	var current := {"epoch":session.epoch, "connection":before.connection, "area_id":world.area_id, "controlled":{"id":before.actor}}
	if not PartyMemberCheck._scope(self, session, world, current) or state.generation != session.epoch \
			or state.retired != 1 or state.faults != 0 or state.device.session != before.device.session \
			or not is_instance_valid(ui.nui) or ui.nui.get_child_count() or ui.nui.get_script().resource_path != "res://tools/alloy/cx_nui.gd" \
			or not state.nui is Dictionary or not state.nui.live or state.nui.windows != 4 or state.nui.documents != before.documents:
		_fail("Changed native NUI session, windows or actor on travel")
		return
	if not _local_fonts_ready(ui): return
	var body: Dictionary = state.nui
	if body.pending != 0 or body.submitted <= before.submitted or not body.probe is Dictionary: return
	var probe: Dictionary = body.probe
	if not _hound(probe) or not probe.sampleRun is Dictionary or probe.jarTexture <= 0 or probe.houndUses <= before.uses + 1: return
	if probe.houndRetired != before.retiredModels + 1 or probe.houndTexture == before.creature \
			or probe.jarTexture == before.jar or probe.sampleRun.shell == before.run.shell:
		_fail("NUI travel reused a retired model or texture")
		return
	if not _readout_ready(state): return
	result.visits.append(_visit_sample(world, state))
	_traveling = false
	_advance("disconnect")

func _finish_nui() -> void:
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.retired_stats()
	var current: Dictionary = session._alloy_renderer.stats()
	var expected: int = result.visits.size() if _travel_trial else 1
	if state.is_empty() or state.generation != -1 or state.retired != expected or state.faults != 0 or state.get("catalog") != null \
			or state.textures != 0 or state.textureReferences != 0 or state.actors != 0 \
			or current.is_empty() or current.nui != null or current.device == null or current.device.connection != -1 \
			or not current.device.pingRetired or current.device.readout != null or current.faults != 0:
		_fail("The live server NUI visit retained a session or area owner")
		return
	if _readout_trial:
		if not result.has("readoutReleases"): result.readoutReleases = []
		result.readoutReleases.append({"retired":current.device.pingRetired,
			"readout":current.device.readout, "connection":current.device.connection})
	if _travel_trial and result.visits.size() == 2:
		result.firstRelease = {"retired":state.retired, "faults":state.faults, "nui":current.nui, "connection":current.device.connection}
		_advance("main menu")
		return
	result.retirement = state
	result.final = {"generation":current.generation, "nui":current.nui, "faults":current.faults}
	result.success = true
	_advance("disconnected")
	set_process(false)
	session.shutdown()

func _process(delta: float) -> void:
	if session.closing: return
	if step.begins_with("config "):
		if Time.get_ticks_msec() >= deadline: _fail("Timeout in " + step)
		return
	if _focused_trial and step == "main menu" and not result.has("config") \
			and session.report.get("startup_menu", {}).get("ready", false):
		var menu = session.render_menu
		if is_instance_valid(menu) and is_instance_valid(menu.pregame) and is_instance_valid(menu.pregame.main) \
				and menu.pregame.main.is_visible_in_tree() and menu.pregame.main.button_admitted("optionsbutton"):
			if not session.root.has_focus():
				if Time.get_ticks_msec() >= deadline: _fail("No focus for private settings check")
				session.root.unfocusable = false
				session.root.grab_focus()
				return
			result.config = {}
			_check_local(true)
			return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "trigger", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		if step == "watch" and not _watch_wait.is_empty():
			_fail(_watch_wait)
			return
		_fail(_held_wait if not _held_wait.is_empty() else "NUI timeout waiting for " + step)
		return
	if step == "return to menu":
		_finish_nui()
		return
	var world = session.world
	var ui = session.gameplay_ui
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "travel" and _travel_trial:
		_travel_visit(world, ui, state)
		return
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) \
			or state.generation != result.generation or state.faults != 0 or not state.nui is Dictionary or not state.nui.live:
		_fail("Lost the isolated NUI connection")
		return
	_interact(ui, state.nui, state.inventory)
