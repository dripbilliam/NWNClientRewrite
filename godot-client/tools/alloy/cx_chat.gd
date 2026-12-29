extends Node

# Transport for CX's two chat windows. The connection may receive lines
# before the area's catalog exists. CX is the only history and edit owner.
const BACKEND := &"NwnAlloy"
const Categories = preload("res://systems/native_data/chat_categories.gd")
const Reply = preload("res://systems/native_data/chat_reply.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const Log = preload("res://systems/server_chat.gd")
const Codec = preload("res://systems/native_data/native_text_encoding.gd")
const Binary = preload("res://systems/native_data/binary_data.gd")
const KEYS := preload("res://tools/alloy/cx_note_input.gd").KEYS
const Icons := preload("res://tools/alloy/quickbar_icons.gd")
const ItemAppearance := preload("res://systems/native_data/item_appearance.gd")
const Rules := preload("res://systems/native_data/game_ui_rules.gd")
const Animations := preload("res://systems/native_data/animation_lookup.gd")
const CreatureStream := preload("res://systems/native_render/creature_stream.gd")
const EntityLifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
const ActorAlpha = preload("res://systems/native_render/actor_alpha/actor-alpha-owner.gd")
const VisualDefinition := preload("res://systems/native_data/visual_definition.gd")
const EffectTransform := preload("res://systems/native_data/effect_transform.gd")

var ui
var dialog = preload("res://tools/alloy/cx_conversation.gd").new()
var generation := -1
var view := 0
var keyboard := false
var chat_window_logging_enabled: Callable
var _pending: Array[Dictionary] = []
var _roster := []
var _local := -1
var _failure := ""
var _opened := false
var _focused := false
var nui_audio_history: Array[Dictionary] = []

func setup(owner_ui) -> void:
	ui = owner_ui
	view = get_instance_id()

func _attached() -> bool:
	return _opened and generation >= 0 and is_instance_valid(ui) and not ui.closed and ui.generation == generation \
		and is_instance_valid(ui.desktop) and ui.desktop.generation == generation

func active() -> bool:
	return _attached() and ui.presentation_enabled

func append_message(row: Dictionary) -> void:
	if chat_window_logging_enabled.is_valid() and chat_window_logging_enabled.call():
		Log.log_chat_window_row({"text":row.cx_raw} if row.has("cx_raw") else row)
	_queue_line(row)

# A local command rejection is for the active area only. It is not a chat log entry.
func local_notice(text: String, epoch: int) -> void:
	if not text.is_empty() and active() and epoch == generation:
		_queue_line({"system":true, "text":text}, epoch)

func _queue_line(row: Dictionary, notice_epoch := -1) -> void:
	var source: String = row.get("cx_header", row.get("cx_raw", row.get("text", "")))
	var encoded := Codec.encode(source, 0, true, true)
	if not encoded.ready:
		_failure = encoded.reason
		return
	var raw: PackedByteArray = encoded.bytes
	if row.has("cx_body"): raw.append_array(row.cx_body)
	var speaker: Dictionary = row.get("reply", {})
	_pending.append({"mask":Categories.bits(row), "minor":int(row.get("channel", -1)),
		"player":int(speaker.get("player_id", Reply.NO_PLAYER)), "portrait":str(speaker.get("portrait", "")),
		"account":Codec.display_transport_text(str(speaker.get("player_account",""))),
		"raw":raw, "notice_epoch":notice_epoch})

# The server updates the module hour independently of the world animation timer.
static func module_clock(state: Dictionary) -> Vector2i:
	return Vector2i(int(state.get("time", {}).get("hour", -1)), int(state.get("module", {}).get("minutesPerHour", 0)))

func _state(focused: bool, window_lost := false) -> String:
	_focused = focused
	var clock := module_clock(ui.desktop.state)
	return ClassDB.class_call_static(BACKEND, &"cx_chat_state", generation, view, int(focused), clock.x, clock.y,
			int(not window_lost and get_window().has_focus()), int(ui.playing_options_active or ui.modal_order.has_live_top()))

func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT]:
		if _attached() and is_inside_tree():
			var renderer = get_tree().get("_alloy_renderer")
			if is_instance_valid(renderer): renderer.options_focus_lost()
			if is_instance_valid(renderer) and renderer.hold_focus_release(_release_focus.bind(generation, view)):
				return
		_release_focus(generation, view)

func _release_focus(epoch: int, owner: int) -> void:
	if epoch != generation or owner != view: return
	if is_instance_valid(ui) and ui.alloy_interact != null: ui.alloy_interact.release_mouse()
	# The Photo Mode editor can own a field or grab with chat and the HUD hidden.
	# Preserve the physical loss even if focus returned during the managed draw.
	suspend_input(true)

func suspend_input(window_lost := false) -> void:
	if _attached() and (window_lost or _focused or ui.conversation.opened or ui.inventory_revealed()) and _failure.is_empty():
		_failure = _state(false, window_lost)
		if _failure.is_empty(): _failure = _receive()
		keyboard = false

static func _signed_id(id: int) -> int:
	return id - 0x100000000 if id > 0x7fffffff else id

func roster_inputs(players: Array) -> Array:
	var ids := PackedInt32Array()
	var creatures := PackedInt32Array()
	var party := PackedInt32Array()
	var names: Array[String] = []
	var accounts: Array[String] = []
	for pair in players:
		if not pair is Array or pair.size() != 2 or not pair[1] is Dictionary: return []
		var character: Dictionary = pair[1].get("character", {})
		ids.append(_signed_id(int(pair[0])))
		creatures.append(_signed_id(Reply.creature(pair[1])))
		party.append(_signed_id(int(character.get("id", Reply.INVALID))))
		names.append(Reply.character_name(pair[1], ui.text, true))
		accounts.append(Codec.display_transport_text(str(pair[1].get("name", ""))))
	return [ids, names, accounts, creatures, party]

func _publish_roster() -> String:
	var players: Array = ui.desktop.state.get("players", [])
	var next := roster_inputs(players)
	if next.is_empty(): return "Invalid player roster for chat"
	var local := Reply.for_speaker(players, ui.desktop.actor_id)
	if next == _roster and local == _local: return ""
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_chat_roster", generation, view, local,
			next[0], next[1], next[2], next[3], next[4])
	if error.is_empty():
		_roster = next
		_local = local
	return error

func sync(epoch: int) -> String:
	if not _failure.is_empty(): return _failure
	if ui.closed or ui.generation != epoch or ui.desktop.generation != epoch: return "Stale CX chat owner"
	var error := ""
	if generation != epoch:
		error = ClassDB.class_call_static(BACKEND, &"cx_chat_begin", epoch, view, self, PackedInt32Array(KEYS))
		if not error.is_empty(): return error
		generation = epoch
		_opened = true
	error = _state(get_window().has_focus() and ui.presentation_enabled)
	if not error.is_empty(): return error
	error = _publish_roster()
	if not error.is_empty(): return error
	for i in _pending.size():
		var line := _pending[i]
		if line.notice_epoch >= 0 and line.notice_epoch != generation: continue
		error = ClassDB.class_call_static(BACKEND, &"cx_chat_speaker_line", generation, view,
				line.mask, line.minor, line.player, line.portrait, line.raw, line.account)
		if not error.is_empty():
			# A callback can fail after appending. Report the failure and never
			# resubmit the accepted prefix or the uncertain line.
			_pending = _pending.slice(i + 1)
			_failure = error
			return error
	_pending.clear()
	return _receive()

func retire() -> void:
	nui_audio_history.clear()
	dialog.retire()
	suspend_input()
	generation = -1
	keyboard = false
	_focused = false
	_roster.clear()
	_local = -1

func close() -> void:
	retire()
	if _opened:
		_opened = false
		var error: String = ClassDB.class_call_static(BACKEND, &"cx_chat_close", view)
		if not error.is_empty(): push_error("CX chat disconnect: " + error)
	_pending.clear()
	ui = null

func _exit_tree() -> void:
	close()

func channel_label(strref: int) -> Variant:
	if not _attached() or strref < 66751 or strref > 66756: return null
	var entry: Dictionary = ui.text.fetch_reference(strref)
	return str(entry.text) if entry.get("found", false) else null

# CX asks once at the start of a completion cycle. Use the same actor names,
# visibility and current NWN coordinates as the live area, including self.
func completion_area() -> Variant:
	if not active(): return null
	var world = get_tree().get("world")
	if not is_instance_valid(world) or world.generation != generation or world.area_id != ui.area_id: return null
	var origin: Variant = world.motion.objects.get(world.controlled_id, {}).get("render")
	if not origin is Vector3 or not origin.is_finite(): return null
	var rows: Array = []
	var context: Dictionary = ui.actor_name_context()
	for id in world.motion.objects:
		var source: Dictionary = ui.text.objects.get(id, {})
		if source.get("objectType") != 5 or source.get("areaId") != world.area_id: continue
		var position: Variant = world.motion.objects[id].get("render")
		if not position is Vector3 or not position.is_finite(): return null
		var visible: bool = world.alloy_placement_current(id, world.instances.get(id))
		var stored: Dictionary = ui.actor_names.name(source, context)
		rows.append([int(id), visible, str(stored.get("name", "")), position])
	return [world.controlled_id, origin, rows]

func nui_label(strref: int) -> Variant:
	if not _attached(): return null
	var entry: Dictionary = ui.text.fetch_reference(strref)
	return str(entry.text) if entry.get("found", false) else ""

# Borrow the active area's installed table. A missing table or cell (-1)
# is distinct from a retired connection (null).
func _appearance_tables(body := false) -> Variant:
	if not _attached() or not is_inside_tree(): return null
	var world = get_tree().get("world")
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation \
			or world.area_id != ui.area_id: return null
	if body:
		if not is_instance_valid(ui.catalog) or world.catalog != ui.catalog: return null
		if not CreatureStream.has_resident_actor_rules(world.catalog): return {}
		return world.catalog.get_meta(CreatureStream.ACTOR_RULES_META).tables
	if not is_instance_valid(world.effects) or world.effects.world != world: return {}
	return world.effects.tables

func nui_effect_rows() -> int:
	var tables: Variant = _appearance_tables()
	if tables == null: return -2
	var world = get_tree().get("world")
	if not is_instance_valid(world.effects): return -1
	if world.effects.closed or world.effects.world != world or world.catalog != ui.catalog: return -2
	var rows: Variant = tables.get("visualeffects", {}).get("orderedRows")
	return rows.size() if rows is Array else -1

func nui_effect(appearance: int, row: int, part: int, mute: bool, prior: PackedInt32Array = PackedInt32Array()) -> Variant:
	if row < 0 or row > 65535 or part < 0 or part > 255 or appearance < 0 or appearance > 65535: return null
	var tables: Variant = _appearance_tables()
	if tables == null: return null
	var world = get_tree().get("world")
	var effects = world.effects
	if not is_instance_valid(effects) or effects.closed or effects.world != world or world.catalog != ui.catalog \
			or not effects.tables_ready() or not is_instance_valid(effects.blood): return null
	# Part identifies the source node. The three body mounts are fixed by
	# the effect model slots. Source-dependent programs remain unsupported.
	return VisualDefinition.new().preview(appearance, row, mute, tables,
		{"quality64":int(effects.high_quality_visuals), "violence40":effects.blood.gore()}, prior)

# CX plays both clips and submits the scene. A mounted lasting effect only
# needs the game's remaining impact time and fractional clock until expiry.
class ModelPhase extends RefCounted:
	var _remaining: int
	var _elapsed_ms := 0.0

	func _init(remaining: int) -> void:
		_remaining = remaining

	func advance(delta_seconds: float) -> Variant:
		if _remaining == 0 or not is_finite(delta_seconds) or delta_seconds < 0.0: return null
		var elapsed := VisualDefinition.Clock.accumulate_ms(_elapsed_ms, delta_seconds)
		if not is_finite(elapsed): return null
		var step := VisualDefinition.Clock.whole_step(floorf(elapsed), floorf(_elapsed_ms))
		_elapsed_ms = elapsed
		_remaining = VisualDefinition.Phases.model_time_left(_remaining, step)
		return _remaining == 0

func nui_model_phase(played: bool, length: float) -> Variant:
	if not is_finite(length) or (played and length < 0.0): return null
	if VisualDefinition.Phases.starts_in_duration(played, 1): return true
	var remaining := VisualDefinition.Phases.impact_time(played, length)
	if remaining == 0: return false
	return ModelPhase.new(remaining)

# The effect's one-shot completes independently. Only its duration source
# follows the preview and is retired by CX's ClearEffects.
class EffectAudio extends RefCounted:
	var chat
	var audio
	var generation: int
	var duration := -1
	var receipt: Dictionary

	func move(x: float, y: float, z: float) -> bool:
		if not is_finite(x) or not is_finite(y) or not is_finite(z) \
				or not is_instance_valid(chat) or chat.generation != generation \
				or not is_instance_valid(audio) or audio.closed: return false
		var effects = chat._nui_effect_manager()
		if effects == null or effects.world_audio != audio or audio.client != effects: return false
		if duration >= 0:
			if not audio.voices.has(duration): return false
			audio.move(duration, [x, y, z])
		return true

	func release() -> bool:
		# Release on the opening mixer, even after chat has detached. An
		# already closed mixer destroys all of its own voices on shutdown.
		if duration >= 0 and is_instance_valid(audio) and not audio.closed:
			audio.stop(duration)
			audio.destroy(duration)
		if not receipt.is_empty(): receipt.released = true
		duration = -1
		chat = null
		audio = null
		return true

func nui_effect_audio(row: int, x: float, y: float, z: float) -> Variant:
	if row < 0 or row > 65535 or not is_finite(x) or not is_finite(y) or not is_finite(z): return null
	var effects = _nui_effect_manager()
	if effects == null or effects.world.generation != generation or effects.world.area_id != ui.area_id \
			or not effects.tables_ready(): return null
	var table: Dictionary = effects.tables.visualeffects
	if row >= table.get("orderedRows", []).size(): return null
	var sounds := VisualDefinition.start_sounds(table, row)
	if not sounds.SoundImpact.found and not sounds.SoundDuration.found: return 0
	var audio = effects.world_audio
	if not is_instance_valid(audio) or audio.closed or audio.client != effects: return null
	var voice := EffectAudio.new()
	voice.chat = self
	voice.audio = audio
	voice.generation = generation
	var impact := -1
	var position := [x, y, z]
	if sounds.SoundImpact.found:
		impact = VisualDefinition.Phases.positional_sound(audio.one_shot, sounds.SoundImpact.value, position)
		if impact < 0: return null
	if sounds.SoundDuration.found:
		voice.duration = audio.create_sound(sounds.SoundDuration.value)
		if voice.duration < 0: return null
		VisualDefinition.Phases.configure_duration(voice.duration, audio.setting)
		audio.move(voice.duration, position)
		audio.play(voice.duration)
	if OS.get_environment("NWNANALOG_ALLOY_NUI_MODEL_CHECK") == "1" \
			and OS.get_environment("NWNANALOG_ALLOY_NUI_CHECK") == "1":
		voice.receipt = {"row":row, "impact":impact, "loop":voice.duration, "released":false,
			"impactName":sounds.SoundImpact.value if impact >= 0 else "",
			"loopName":sounds.SoundDuration.value if voice.duration >= 0 else ""}
		nui_audio_history.append(voice.receipt)
	return voice

static func _effect_transform(source: Variant) -> Variant:
	return EffectTransform.declaration(source)

static func _effect_curves(source: Variant, clock: Callable = Callable()) -> EffectTransform.EffectCurves:
	return EffectTransform.curves(source, clock)

func _nui_effect_manager() -> Variant:
	if not _attached() or not is_inside_tree(): return null
	var world = get_tree().get("world")
	if not is_instance_valid(world) or world.closed or world.retiring or world.catalog != ui.catalog: return null
	var effects = world.effects
	if not is_instance_valid(effects) or effects.closed or effects.world != world \
			or effects.world_scope.get("ticket") != generation: return null
	return effects

static func _effect_record(effects, entry: Dictionary, id: int) -> Variant:
	var runtime = entry.runtime
	var physical := int(entry.id)
	if physical <= 0 or not is_instance_valid(runtime) or runtime.closed or runtime.manager != effects \
			or runtime.effect_id != physical or runtime.state.target54 != id or entry.binding != effects.world.instances[id]:
		return null
	return effects.records[physical].record

func nui_effect_curves(physical: int) -> Variant:
	if physical <= 0: return null
	var effects = _nui_effect_manager()
	if effects == null or not effects.records.has(physical): return null
	var id := int(effects.records[physical].actor)
	if _nui_actor_world(id) != effects.world: return null
	for entry: Dictionary in effects._selection_entries(id, 0):
		if entry.id != physical: continue
		var record: Variant = _effect_record(effects, entry, id)
		if record == null: return null
		return _effect_curves(record.get("networkTransform"), effects.world._actor_visual_timer)
	return null

# Borrow the current physical list, in the owner's order, for this read only.
# CX decides which effects to wear and whether a change requires a rebuild.
func nui_effect_sources(id: int) -> Variant:
	var effects = _nui_effect_manager()
	if effects == null or _nui_actor_world(id) != effects.world: return null
	return current_effect_sources(effects, id)

static func current_effect_sources(effects, id: int) -> Variant:
	var result := []
	for entry: Dictionary in effects._selection_entries(id, 0):
		var record: Variant = _effect_record(effects, entry, id)
		if record == null: return null
		var runtime = entry.runtime
		var physical := int(entry.id)
		var transform: Variant = _effect_transform(record.get("networkTransform"))
		if transform == null: return null
		var state: Dictionary = runtime.state
		var light := []
		if effects.alloy_view_lights.has(physical):
			if effects.alloy_view_lights[physical] != runtime: return null
			var program: Variant = runtime.definition.get("alloy_view_programs", {}).get(runtime.current_program())
			var host: Variant = runtime.definition.hosts.get(str(id))
			if program == null or host == null or host.id != id or program.get("resource", "").is_empty(): return null
			var offset: Vector2 = runtime.type4_offset(host)
			light = [program.resource, program.string.param1.value, float(program.float.param2.value),
				runtime._slot_anchor(host, 0), runtime.type4_head(host), offset.x, offset.y, int(state.attached114)]
		result.append([physical, int(state.visualF8), int(state.updateProgramD8), int(state.durationFc),
			int(state.source58), state.sourceAnchor28, transform[0], transform[1], transform[2], light])
	return result

func nui_appearance(row: int, column: String) -> Variant:
	var tables: Variant = _appearance_tables()
	if tables == null: return null
	var rows: Variant = tables.get("appearance", {}).get("orderedRows")
	if not rows is Array: return -1
	if row == -1 and column.is_empty(): return rows.size()
	if row < 0 or row >= rows.size() or column.is_empty(): return -1
	if not rows[row] is Dictionary: return null
	var value: Variant = Rules.cell(rows[row], column)
	if value == null or value in ["", "****"]: return -1
	return value

func nui_appearance_resource(row: int, body: int) -> Variant:
	if body not in [0, 1]: return null
	var tables: Variant = _appearance_tables(body == 1)
	if tables == null: return null
	if body == 1:
		var model: String = CreatureStream.Appearance.new().blank_body(row, tables, ui.catalog)
		if model.is_empty(): return -1
		return model
	var lookup := Animations.new()
	var context := lookup.appearance_context(row, tables)
	if context.is_empty(): return -1
	var clip := lookup.name_for(0, context)
	if not lookup.failure.is_empty() or clip.is_empty(): return -1
	return clip

# Read only the current admission. These callbacks run inside CX, so they
# cannot submit actor operations or start another model lookup.
func _nui_actor_world(id: int, kind: int = 5) -> Variant:
	if not _attached() or not is_inside_tree(): return null
	var world = get_tree().get("world")
	if not is_instance_valid(world) or world.generation != generation or world.area_id != ui.area_id: return null
	var renderer = get_tree().get("_alloy_renderer")
	if not is_instance_valid(renderer) or not renderer.owns_nui_actor(world, id, kind): return null
	return world

# Read the item again when CX requests its icon. Keep the original properties
# and part colors on the catalog path and the exact wire lengths for models.
func _nui_item_read(item: Dictionary, life: Array, gender: int, icon_gender: int,
		owner_native: int = 0, owner_known: int = 0, owner_id: int = 0, slot: int = 0) -> Variant:
	if icon_gender >= 0:
		if icon_gender != gender: return []
		if not is_instance_valid(ui.catalog): return null
		var icon: Variant = Icons.item_icon(ui, item, icon_gender)
		if icon is String: return null
		return [icon.kind, icon.width, icon.height, icon.names, icon.rows, icon.rotate]
	return [owner_native, owner_known, life[0][2], life[1][2], owner_id, slot,
		int(item.baseItem), gender, PackedInt32Array(item.parts), PackedInt32Array(item.get("colors", []))]

# Read the subject on the same game-thread call as its admission witness.
# Only active item properties carry a name and stack. A model or proxy alone
# cannot supply either field.
func nui_card_world_item(id: int) -> Array:
	var row: Array = nui_world_item(id)
	if row.is_empty(): return []
	var item: Dictionary = ui.text.objects[id].item
	var stack: Variant = item.get("stackSize", item.get("field454"))
	if stack == null or item.get("name") == null: return []
	row.append(ui.text.resolve(item.name, ui.controlled_id))
	row.append(int(stack))
	return row

func nui_world_item(id: int, icon_gender: int = -1) -> Variant:
	if not _attached(): return []
	var source: Dictionary = ui.text.objects.get(id, {})
	if source.get("id") != id or source.get("objectType") != 6 or source.get("replicationRemoved", false) \
			or source.get("destroyed", false): return []
	var item_life := EntityLifetime.token(source)
	var item: Dictionary = source.get("item", {})
	if not item_life[0][1] or not item_life[1][1] or not item.has("baseItem") or item.get("parts", []).is_empty(): return []
	if source.get("equipmentOwnerId") == null:
		# A ground admission explicitly clears both owners. An update alone
		# can create a proxy without either field and must not qualify.
		if not source.has_all(["equipmentOwnerId", "inventoryLocation"]) or source.inventoryLocation != null \
				or source.get("equipped", false) or source.get("areaId") != ui.area_id: return []
		var ground = _nui_actor_world(id, 6)
		if ground == null or not EntityLifetime.matches(ground.desired[id].object, item_life): return []
		# Loose item packets carry no wearer. Use the ordinary item icon default.
		return _nui_item_read(item, item_life, int(item.get("gender", 0)), icon_gender)
	# Equipment can outlive its link in the registry. Require both directions.
	var owner_id := int(source.equipmentOwnerId)
	if owner_id == ui.controlled_id: return []
	var world = _nui_actor_world(owner_id)
	if world == null or world.controlled_id != ui.controlled_id: return []
	var actor: Dictionary = ui.text.objects.get(owner_id, {})
	if actor.get("id") != owner_id or actor.get("objectType") != 5 or actor.get("areaId") != world.area_id \
			or actor.get("replicationRemoved", false) or actor.get("destroyed", false): return []
	var owner_life := EntityLifetime.token(actor)
	if not owner_life[0][1] or not owner_life[1][1] or not EntityLifetime.matches(world.desired[owner_id].object, owner_life): return []
	var appearance: Dictionary = actor.get("appearance", {})
	var gender: Variant = item.get("gender", appearance.get("gender"))
	if gender == null: return []
	var slots: Dictionary = actor.get("clientEquipmentSlots", {})
	for entry: Dictionary in appearance.get("equipment", []):
		if entry.get("id") != id: continue
		var slot := int(entry.slot)
		if slots.get(str(slot), slots.get(slot)) != id: continue
		if slot <= 0: return []
		return _nui_item_read(item, item_life, int(gender), icon_gender, owner_life[0][2], owner_life[1][2], owner_id, slot)
	return []

# CX selects the creature, its actual helmet, or a disclosed item override.
# A blank @look has no item owner. Keep the server's native list in wire order.
func nui_material_params(id: int, source: int) -> Variant:
	if source < 0 or source > 2 or id < 0 or id > 0xffffffff or not _attached() or not is_inside_tree(): return null
	var world = get_tree().get("world")
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation \
			or world.area_id != ui.area_id or world.controlled_id != ui.controlled_id: return null
	var record: Dictionary = ui.text.objects.get(id, {})
	if source != 2:
		if _nui_actor_world(id) == null or record.get("id") != id or record.get("objectType") != 5 \
				or record.get("areaId") != world.area_id or record.get("replicationRemoved", false) \
				or record.get("destroyed", false): return PackedByteArray()
		var life := EntityLifetime.token(record)
		if not life[0][1] or not life[1][1] or not EntityLifetime.matches(world.desired[id].object, life):
			return PackedByteArray()
		if source == 1:
			# Private equipment (including the controlled actor) outlives the inventory window.
			var slots: Dictionary = record.get("clientEquipmentSlots", {})
			var head: Variant = slots.get("1", slots.get(1))
			if not head is int or head == 0x7f000000: return PackedByteArray()
			if CreatureStream.Appearance.new().equipped(record, 1).get("id") != head: return PackedByteArray()
			record = ui.text.objects.get(head, {})
			if record.get("equipmentOwnerId") != id: return PackedByteArray()
			id = head
	if source != 0:
		# For an item override CX already checked its live inventory or world owner.
		if record.get("id") != id or record.get("objectType") != 6 or record.get("replicationRemoved", false) \
				or record.get("destroyed", false) or not record.get("item") is Dictionary: return PackedByteArray()
		var item_life := EntityLifetime.token(record)
		if not item_life[0][1] or not item_life[1][1]: return PackedByteArray()
	var rows: Variant = record.get("replicated", {}).get("materialShaderParams", [])
	if not (rows is Array or rows is PackedByteArray) or rows.size() % 108 != 0: return null
	return rows if rows is PackedByteArray else PackedByteArray(rows)

func nui_creature_count(id: int) -> int:
	var world = _nui_actor_world(id)
	return 0 if world == null else world.alloy_creature_models[id].size()

func nui_creature_idle(id: int) -> Variant:
	var world = _nui_actor_world(id)
	if world == null: return -1
	var clip: String = world.instances[id].rigs.clip_name(id, 0)
	if clip in ["", "null"]: return -1
	return clip

# CX supplies only the chest and cloak fields it chose for this viewport.
func nui_armored_models(id: Variant, parts: PackedInt32Array, colors: PackedInt32Array,
		part_colors: PackedInt32Array, cloak_row: int, cloak_colors: PackedInt32Array, appearance: int) -> Variant:
	if appearance < 0 or appearance > 0xffff or (id != null and not id is int): return []
	var tables: Variant = _appearance_tables(true)
	if tables == null or tables.is_empty(): return []
	var world = get_tree().get("world") if id == null else _nui_actor_world(id)
	if world == null: return []
	var producer := CreatureStream.Appearance.new()
	var render_cloaks: bool = not world.render_cloaks_query.is_valid() or world.render_cloaks_query.call()
	var models := producer.armored_models(null if id == null else world.desired[id].object, tables, ui.catalog,
		[] if id == null else world.alloy_creature_models[id], parts, colors, part_colors, cloak_row, cloak_colors,
		render_cloaks, appearance)
	for warning in producer.warnings: push_warning(warning)
	if models.is_empty() and not producer.failure.is_empty(): push_error(producer.failure)
	return models

func nui_creature_piece(id: Variant, index: int, dressed: Array = []) -> Variant:
	var pieces: Array = dressed
	if id == null:
		var tables: Variant = _appearance_tables(true)
		if pieces.is_empty() or tables == null or tables.is_empty(): return null
	else:
		if not id is int: return null
		var world = _nui_actor_world(id)
		if world == null: return null
		if pieces.is_empty(): pieces = world.alloy_creature_models[id]
	if index < 0 or index >= pieces.size(): return null
	var piece: Dictionary = pieces[index]
	return [piece.model, piece.anchor, float(piece.get("scale", 1.0)), int(piece.follow),
		piece.bitmap, int(piece.is_plt), str(piece.get("reflectionMap", "")), piece.parent_model,
		int(piece.get("graft", false)), piece.get("itemPalette", ""), piece.get("plt_rows", []),
		int(piece.get("nativeVisualScope", -1)), int(piece.get("equipmentSlot", 0)),
		int(piece.get("optional_appearance_anchor", false)), int(ActorAlpha.primary_model(index, piece))]

func nui_look_row(base_item: int) -> Variant:
	if not _attached() or base_item < 0 or base_item > 0xffff: return null
	var tables: Dictionary = ui.text.tables
	var bases: Variant = tables.get("baseitems", {}).get("orderedRows")
	if not bases is Array: return null
	var known: bool = base_item < bases.size()
	var icon := ""
	var model_type := -1
	var item_class := ""
	var equip_slots := 0
	if known:
		if not bases[base_item] is Dictionary: return null
		icon = str(bases[base_item].get("DefaultIcon", ""))
		model_type = ItemAppearance.model_type_of(bases[base_item])
		item_class = str(bases[base_item].get("ItemClass", ""))
		if item_class == "****": item_class = ""
		equip_slots = Icons.ItemIcon.number(bases[base_item].get("EquipableSlots")) & 0xffffffff
	var effects: Variant = tables.get("iprp_visualfx", {}).get("orderedRows")
	var cloaks: Variant = tables.get("cloakmodel", {}).get("orderedRows")
	return [known, icon, effects.size() if effects is Array else -1, cloaks.size() if cloaks is Array else -1,
		model_type, item_class, equip_slots]

func nui_hand(actor_id: Variant, appearance: int, slot: int, base_item: int) -> Variant:
	if actor_id != null and not actor_id is int: return null
	var tables: Variant = _appearance_tables(true)
	if not tables is Dictionary or base_item < 0 or base_item > 0xffff: return null
	var planner := CreatureStream.Appearance.new()
	var row := planner.row(tables, "appearance", appearance)
	if row.is_empty(): return null
	var attachment: Dictionary
	if slot == 1:
		var actor: Dictionary
		if actor_id == null:
			actor = CreatureStream.Appearance.blank_appearance(appearance)
		else:
			var world = _nui_actor_world(actor_id)
			if world == null: return null
			actor = world.desired[actor_id].object
			if actor.get("appearance", {}).get("appearance") != appearance: return null
		attachment = CreatureStream.helmet_attachment(actor, row, planner)
	else:
		attachment = CreatureStream.hand_attachment(row, planner, slot, base_item)
	if attachment.is_empty(): return null
	return [attachment.anchor, attachment.scale, attachment.both]

# CX already resolved ordinary model names. Worn and ground items use
# the same palette. Only a ground item can request a special model.
func nui_look_world(base_item: int, models: PackedInt32Array, colors: PackedInt32Array, need_name: int) -> Variant:
	if not _attached() or not is_instance_valid(ui.catalog): return null
	if base_item < 0 or base_item > 0xffff or models.size() != 19 or colors.size() != 6 or need_name not in [0, 1]:
		return null
	var tables: Dictionary = ui.text.tables
	var producer := ItemAppearance.new()
	var type := ItemAppearance.model_type_of(producer.row(tables, "baseitems", base_item))
	if type < 0: return []
	var special := ""
	if need_name:
		special = producer.special_ground_model(type, base_item, Array(models), tables, true)
		if special.is_empty(): return []
	return [special, PackedInt32Array(ItemAppearance.master_palette_rows(type, Array(colors)))]

# CX has already parsed and validated the look. Keep the same appearance fields
# as a network item, including the six channels per part in their original order.
func nui_look_icon(base_item: int, gender: int, visual_effect: int, models: PackedInt32Array,
		colors: PackedInt32Array, part_colors: PackedInt32Array) -> Variant:
	if not _attached() or not is_instance_valid(ui.catalog): return null
	if base_item < 0 or base_item > 0xffff or gender < 0 or gender > 255 or visual_effect < 0 or visual_effect > 255:
		return null
	if models.size() != 19 or colors.size() != 6 or part_colors.size() != 114: return null
	for model in models:
		if model < 0 or model > 0xffff: return null
	for values in [colors, part_colors]:
		for value in values:
			if value < 0 or value > 255: return null
	var parts: Array = []
	for i in 19:
		parts.append(Array(part_colors.slice(i * 6, (i + 1) * 6)))
	return Icons.look_icon(ui, {"baseItem":base_item, "parts":Array(models), "colors":Array(colors),
		"partColors":parts, "field462":visual_effect}, gender)

func main_window_bounds() -> Rect2:
	if not _attached(): return Rect2()
	var rect: Variant = ClassDB.class_call_static(BACKEND, &"cx_chat_bounds", generation, view)
	if rect is Rect2:
		return get_viewport().get_final_transform().affine_inverse() * rect
	_failure = str(rect)
	return Rect2()

func blocks_pointer(point: Vector2) -> bool:
	if not _attached() or (not ui.presentation_enabled and not ui.conversation.opened): return false
	var at := Vector2i((get_viewport().get_final_transform() * point).floor())
	var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_chat_hit", generation, view, at.x, at.y)
	if hit is int: return hit != 0
	_failure = str(hit)
	return false

# The game publishes an installed category on each key or selection edge.
# Keep every child, including empty translations. CX chooses visible rows.
func voice_page(revision: int, rows: Array) -> void:
	if not _attached():
		if not rows.is_empty(): _failure = "Quick Chat opened without a live CX owner"
		return
	var hotkeys := PackedInt32Array()
	var labels := []
	for row in rows:
		if not row is Dictionary:
			_failure = "Invalid QUICKCHAT.gff category child"
			return
		hotkeys.append(int(row.get("Hotkey", 0)))
		labels.append(ui.text.raw({"strRef":row.get("Text", -1)}))
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_voice_page", generation, view, revision, hotkeys, labels)
	if not error.is_empty(): _failure = error

func prime_tell(name: String) -> void:
	_tell(name, false)

func prime_player(account: String) -> void:
	_tell(Codec.display_transport_text(account), true)

func _tell(name: String, by_account: bool) -> void:
	if not active(): return
	_failure = ClassDB.class_call_static(BACKEND, &"cx_chat_tell", generation, view, name, int(by_account))
	if _failure.is_empty(): _failure = _receive()

func _outgoing(event: Array) -> String:
	# Local command feedback stays on this area and never enters the desktop request stream.
	if event[0] == "feedback":
		if generation < 0 or generation != ui.generation or generation != ui.desktop.generation:
			return "Stale CX chat feedback"
		for row in ui.feedback.format({"kind":"combat-feedback", "type":event[1]}):
			_queue_line(row, generation)
		return _failure
	if event[0] == "typing":
		if event[1] not in [1, 2]: return "Unexpected CX chat focus event"
		keyboard = event[1] == 1
		if keyboard and is_instance_valid(ui.key_bindings) and ui.key_bindings.area_highlight_applied.has_connections():
			ui.key_bindings.clear_highlight()
		ui.desktop.command({"kind":"native-panel", "panel":"chat-focus", "open":keyboard, "mode":event[2]})
		return ""
	if event[0] == "reply":
		var account := Codec.encode(event[3], 0, true)
		if not account.ready: return account.reason
		ui.desktop.command({"kind":"native-panel", "panel":"chat-reply", "open":true,
				"playerId":int(event[1]) & 0xffffffff, "targetId":event[2],
				"playerAccount":Binary.new(account.bytes).text(0, account.bytes.size())})
		return ""
	if event[0] in ["invite", "accept"]:
		var request := {"kind":"native-chat-party", "operation":event[0], "targetId":event[2]}
		if event[0] == "invite":
			var account := Codec.encode(event[3], 0, true)
			if not account.ready: return account.reason
			request.playerId = int(event[1]) & 0xffffffff
			request.playerAccount = Binary.new(account.bytes).text(0, account.bytes.size())
		ui.desktop.command(request)
		return ""
	# The network API carries engine bytes in a lossless CP1252 string.
	var body := Codec.encode(event[4], 0, true)
	if not body.ready: return body.reason
	var message := {"kind":"chat", "channel":event[1], "text":Binary.new(body.bytes).text(0,body.bytes.size())}
	if event[1] == 4:
		var recipient := Codec.encode(event[3], 0, true)
		if not recipient.ready: return recipient.reason
		var name := Binary.new(recipient.bytes).text(0,recipient.bytes.size())
		if event[2] >= 0:
			# Keep the account from submission for the session's live ID check.
			message.playerId = event[2]
			message.playerAccount = name
		else:
			# CX can explicitly request by-name delivery with an empty target.
			message.recipient = name
	ui.desktop.command(message)
	return ""

func _receive() -> String:
	while _attached():
		var event: Variant = ClassDB.class_call_static(BACKEND, &"cx_chat_event", generation, view)
		if not event is Array: return str(event)
		if event.is_empty(): return dialog.receive(self)
		match event[0]:
			"voice":
				var menu = ui.desktop.quick_chat
				if is_instance_valid(menu): menu.select_row(event[1], event[2])
				if not _failure.is_empty(): return _failure
			"notice":
				append_message({"text":event[4], "system":true})
			"copy":
				DisplayServer.clipboard_set(event[4])
			"typing", "send", "invite", "accept", "feedback", "reply":
				var error := _outgoing(event)
				if not error.is_empty(): return error
			_:
				return "Unexpected CX chat event"
	return ""

# UiInputService uses different stock controls for a press and for a wheel
# notch. Do not include CX windows or NUI in the stock GUI hit.
func _stock_gui_hit(point: Vector2, wheel: bool) -> bool:
	if is_instance_valid(ui.examine_skin) and ui.examine.allows_pointer_capture():
		var examine_slot: int = ui.examine_skin.pick(point)
		return examine_slot >= 0 and (not wheel or examine_slot >= 9)
	if is_instance_valid(ui.barter) and ui.barter.active():
		var barter_slot: int = ui.barter.view.pick(point)
		if barter_slot >= 0 and (not wheel or barter_slot in [8, 9] or barter_slot >= 32): return true
	var merchant = ui.inventory.store_skin
	if is_instance_valid(merchant) and merchant.allows_pointer_capture():
		var stock_slot: int = merchant.pick(point)
		if stock_slot >= 0 and (not wheel or stock_slot == 9 or stock_slot >= 32): return true
	var desktop = ui.desktop
	for dm_panel in [desktop.dm_creator, desktop.dm_chooser]:
		if is_instance_valid(dm_panel) and dm_panel.alloy != null:
			var dm_slot: int = dm_panel.alloy.pick(point)
			if dm_slot >= 0 and (not wheel or dm_slot >= 16): return true
	var players = desktop.players_frame
	if is_instance_valid(players) and players.alloy_header != null:
		if players.popup.alloy.pick(point) >= 0: return not wheel
		var player_slot: int = players.alloy_header.pick(point)
		if player_slot >= 0 and (not wheel or player_slot >= 16): return true
	var journal = desktop.journal_frame
	if is_instance_valid(journal) and journal.alloy_header != null:
		var journal_slot: int = journal.alloy_header.pick(point)
		if journal_slot >= 0 and (not wheel or journal_slot >= 16): return true
	var sheet = desktop.sheet_frame
	if is_instance_valid(sheet) and sheet.alloy_header != null:
		var slot: int = sheet.alloy_header.pick(point)
		if slot >= 0 and (not wheel or slot >= 32 or slot in [9, 11, 12, 13, 14, 16, 18, 19, 20, 21]): return true
	var map = desktop.map_frame
	if is_instance_valid(map) and map.layout_ready and map.panel.is_visible_in_tree() and map.alloy_view >= 0:
		# CX supplies the scroll viewport bounds. Unmarked terrain has no pin ID.
		if map.panel.scroll.get_global_rect().has_point(point): return true
		if not wheel and (map.drag_header.get_global_rect().has_point(point) or map.alloy_pick.call(point) != ""):
			return true
	var party = desktop.party
	if not wheel:
		return party.blocks_pointer(point) or desktop.buffs.blocks_pointer(point) or desktop.action_queue.blocks_pointer(point) \
			or (desktop.quickbar_frame.cx_bar == null and desktop.quickbar.blocks_pointer(point))
	if not party.is_visible_in_tree() or not desktop.party_frame.layout_ready or party.rows.size() < 2: return false
	if party.scroll.call(&"_has_point", party.scroll.get_global_transform_with_canvas().affine_inverse() * point):
		return true
	var rail = desktop.party_frame.member_bar
	if not is_instance_valid(rail) or not rail.is_visible_in_tree() or not rail.input_ready(): return false
	for control: Control in [rail, rail.up, rail.down]:
		if control.call(&"_has_point", control.get_global_transform_with_canvas().affine_inverse() * point): return true
	return false

func _window_key(event: InputEventKey, key: int, entered: String, paste: String, editing: bool) -> Variant:
	var modal: bool = ui.playing_options_active or ui.modal_order.has_live_top()
	var targeting: bool = is_instance_valid(ui.desktop) and not ui.desktop.target.is_empty()
	return ClassDB.class_call_static(BACKEND, &"cx_chat_key", generation, view, key,
		int(event.shift_pressed), int(event.ctrl_pressed), int(event.alt_pressed), int(modal),
		int(get_tree().camera_cutscene), int(keyboard or editing), int(targeting), entered, paste)

func _flush_plate_input(button: int, down: bool) -> bool:
	if not down or button <= 0 or ui.alloy_plates == null: return true
	_failure = ui.alloy_plates.flush_withdrawals(ui.generation)
	return _failure.is_empty()

func _window_pointer(button: int, down: bool, at: Vector2i, wheel: int, event: InputEventMouse, stock: bool) -> Variant:
	return ClassDB.class_call_static(BACKEND, &"cx_chat_pointer", generation, view,
		button, int(down), at.x, at.y, wheel, int(event.shift_pressed), int(stock))

# Photo Mode stays in-world with the HUD suspended. The camera handler
# gets the event first, then the existing window route before keyboard drive.
func photo_input(event: InputEvent, field: bool, button: int, wheel: int, pixel: Vector2i) -> bool:
	if not _attached() or not ui.gui_suspended or not _failure.is_empty() or not get_window().has_focus(): return false
	if ui.playing_options_active or ui.modal_order.has_live_top() or ui.conversation.opened or ui.inventory_revealed():
		return false
	var dispatched: Variant
	if event is InputEventKey and event.pressed and field:
		var key := Bindings.physical(event)
		var paste := DisplayServer.clipboard_get() if event.ctrl_pressed and key == KEY_V else ""
		var entered := String.chr(event.unicode) if event.unicode >= 32 and event.unicode != 127 else ""
		dispatched = _window_key(event, key, entered, paste, false)
	elif event is InputEventMouse:
		var down: bool = event is InputEventMouseButton and event.pressed
		if not _flush_plate_input(button, down): return true
		dispatched = _window_pointer(button, down, pixel, wheel, event, false)
	else:
		return false
	if not dispatched is int:
		_failure = str(dispatched)
		return true
	if event is InputEventKey:
		_failure = _receive()
	return bool(dispatched & 1)

# These physical presses belong to a stock dialog or editor. Pair them
# with the existing release above all overlays without dispatching again.
func _held_key(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and is_instance_valid(ui.desktop) \
			and is_instance_valid(ui.desktop.alloy_spells):
		ui.desktop.alloy_spells.held_key(Bindings.physical(event))

func _input(event: InputEvent) -> void:
	# Key-up must reach CX even during an area load or after a modal opened.
	if event is InputEventKey and not event.pressed:
		if is_instance_valid(ui) and ui.alloy_interact != null: ui.alloy_interact.release(Bindings.physical(event))
		if is_instance_valid(ui) and is_instance_valid(ui.nui) and ui.nui.key_input(event):
			get_viewport().set_input_as_handled()
		return
	# CX tests Escape against modal and keyboard ownership before the
	# focused editor receives the key. No other window is dispatched here.
	if event is InputEventKey and is_instance_valid(ui) and is_instance_valid(ui.nui) \
			and ui.nui.drag_escape(event):
		get_viewport().set_input_as_handled()
		return
	# A captured NUI drag can cross a chat window before button up.
	if event is InputEventMouseMotion and is_instance_valid(ui) \
			and is_instance_valid(ui.nui) and ui.nui.held_motion(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and not event.pressed and is_instance_valid(ui) \
			and is_instance_valid(ui.nui) and ui.nui.pointer_release(event):
		get_viewport().set_input_as_handled()
		return
	if not is_instance_valid(ui) or ui.closed or not _failure.is_empty() or not ui.presentation_admitted: return
	var button := 0
	var wheel := 0
	var down := false
	if event is InputEventMouseButton:
		down = event.pressed
		match event.button_index:
			MOUSE_BUTTON_LEFT: button = 1
			MOUSE_BUTTON_MIDDLE: button = 2
			MOUSE_BUTTON_RIGHT: button = 3
			MOUSE_BUTTON_XBUTTON1: button = 4
			MOUSE_BUTTON_XBUTTON2: button = 5
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if not down: return
				wheel = 1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1
			_: return
	if ui.playing_options_active:
		_held_key(event)
		if event is InputEventMouseMotion or event is InputEventMouseButton:
			var renderer = get_tree().get("_alloy_renderer")
			if is_instance_valid(renderer) and renderer.options_pointer(event, button, down, wheel):
				get_viewport().set_input_as_handled()
		return
	# Keep key and captured drag releases above the active level-up page.
	if is_instance_valid(ui.desktop) and is_instance_valid(ui.desktop.level_owner):
		var owner = ui.desktop.level_owner
		if owner.ui.wanted and is_instance_valid(owner.source_runtime):
			var front = owner.source_runtime.frontend
			var pane = front.alloy_notice()
			if pane == null: pane = front.alloy_dialog()
			if pane != null and pane.level_input(event):
				get_viewport().set_input_as_handled()
				return
	var voice_only: bool = ui.modal_order.has_live_top()
	if voice_only:
		_held_key(event)
		var menu = ui.desktop.quick_chat
		if not event is InputEventMouse or not is_instance_valid(menu) or not menu.visible or not menu.lease.admits(): return
		# Only the current CX chooser can accept presses through this lease.
		# Let CX receive motion and release for a drag outside its rectangle.
		if event is InputEventMouseButton and event.pressed:
			var pixel := Vector2i((get_viewport().get_final_transform() * event.position).floor())
			var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_chat_hit", generation, view, pixel.x, pixel.y)
			if not hit is int: _failure = str(hit)
			if hit != 2: return
	# Window focus notifications can trail minimize. UiHost owns both the
	# regular HUD and the independently revealed inventory.
	if get_window().mode == Window.MODE_MINIMIZED: return
	var inventory = null if voice_only else ui.inventory.alloy_inventory
	# The installed PNL_DIALOG can be admitted during HUD suspension.
	# Keep all unrelated shortcuts and hidden HUD widgets inactive.
	var inventory_only: bool = is_instance_valid(inventory) and inventory.revealed()
	var dialog_only: bool = not ui.presentation_enabled and ui.conversation.opened and _attached() \
			and (not inventory_only or (event is InputEventMouse and blocks_pointer(event.position)))
	if dialog_only:
		if not get_window().has_focus(): return
		inventory_only = false
		inventory = null
	elif inventory_only:
		if not inventory._current() or not get_window().has_focus(): return
	elif not active() or not _focused:
		# CX's camera remains in-world while the HUD is hidden. Offer the
		# same physical button to its chord dispatcher, without waking chat.
		if ui.gui_suspended and not voice_only and not ui.conversation.opened and down and button > 0 \
				and ui.alloy_interact != null and not ui.blocks_pointer(event.position) \
				and ui.alloy_interact.press(-button, false):
			get_viewport().set_input_as_handled()
		return
	if not _flush_plate_input(button, down): return
	# The server menu has a modal CX popup, including click-away. Give
	# it the event before the bar, inventory, or a stock dialog can act.
	if not voice_only and not inventory_only and not dialog_only and event is InputEventMouse:
		var pixel := Vector2i((get_viewport().get_final_transform() * event.position).floor())
		var hit: Variant = ClassDB.class_call_static(BACKEND, &"cx_chat_hit", generation, view, pixel.x, pixel.y)
		if not hit is int:
			_failure = str(hit)
			return
		if hit == 3:
			var stock := down and _stock_gui_hit(event.position, wheel != 0)
			var taken: Variant = ClassDB.class_call_static(BACKEND, &"cx_chat_pointer", generation, view,
				button, int(down), pixel.x, pixel.y, wheel, int(event.shift_pressed), int(stock))
			if not taken is int: _failure = str(taken)
			elif taken & 1: get_viewport().set_input_as_handled()
			return
	var dispatched: Variant
	var bar = null if voice_only or inventory_only or dialog_only else ui.desktop.quickbar_frame.cx_bar
	var spells = null if voice_only or inventory_only or dialog_only else ui.desktop.alloy_spells
	if event is InputEventKey:
		if not event.pressed: return
		var key := Bindings.physical(event)
		# CX's modal server popup gets the real key before any editor or shortcut.
		if not dialog_only and not inventory_only and is_instance_valid(ui.nui) and ui.nui.menu_input(event, key):
			get_viewport().set_input_as_handled()
			return
		var focus := get_viewport().gui_get_focus_owner()
		var editing: bool = focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) \
				and focus.get_meta(&"alloy_edit", false))
		if not keyboard and editing:
			_held_key(event)
			return
		if not keyboard and not dialog_only and not inventory_only and is_instance_valid(ui.nui) and ui.nui.key_input(event):
			_held_key(event)
			get_viewport().set_input_as_handled()
			return
		if event.echo and key in [KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]: return
		var paste := DisplayServer.clipboard_get() if keyboard and event.ctrl_pressed and key == KEY_V else ""
		var entered := String.chr(event.unicode) if event.unicode >= 32 and event.unicode != 127 else ""
		var in_dialog: bool = not inventory_only and ui.conversation.opened
		# An entry alone has no accepted page. Never let a key close a
		# stale window while its server replacement is waiting to publish.
		if in_dialog and not keyboard and dialog.waiting(ui):
			get_viewport().set_input_as_handled()
			return
		if not in_dialog and not keyboard and is_instance_valid(spells) and spells.key_input(event, key, entered):
			# The shared UiHost walk may have just focused or closed an inventory window.
			# Drain its receipt without dispatching the key a second time.
			if is_instance_valid(inventory) and inventory.generation == generation:
				_failure = inventory.receive()
			get_viewport().set_input_as_handled()
			return
		if not in_dialog and not keyboard and is_instance_valid(inventory) and inventory.key_input(key, event.shift_pressed,
				event.ctrl_pressed, event.alt_pressed, entered):
			get_viewport().set_input_as_handled()
			return
		if inventory_only: return
		dispatched = _window_key(event, key, entered, paste, editing)
	elif event is InputEventMouseMotion or event is InputEventMouseButton:
		if event is InputEventMouseButton and event.pressed:
			if ui.presentation_enabled and ui.conversation.is_visible_in_tree() and ui.conversation.custom_panel_active() \
					and ui.conversation.get_global_rect().has_point(event.position): return
			if not inventory_only and ui.conversation.opened and dialog.waiting(ui) and blocks_pointer(event.position):
				get_viewport().set_input_as_handled()
				return
		if is_instance_valid(inventory):
			_failure = inventory.pointer_input(event)
			if not _failure.is_empty(): return
		if bar != null and bar.pointer_input(event): return
		var at := Vector2i((get_viewport().get_final_transform() * event.position).floor())
		if inventory_only:
			dispatched = ClassDB.class_call_static(BACKEND, &"cx_inv_pointer", inventory.generation,
					inventory.player, inventory.view, button, int(down), at.x, at.y, wheel)
			if not dispatched is int:
				_failure = str(dispatched)
				return
			_failure = inventory.receive()
			if dispatched & 1: get_viewport().set_input_as_handled()
			return
		var stock := down and not dialog_only and _stock_gui_hit(event.position, wheel != 0)
		var spell_view := 0
		var native_spells := ClassDB.class_has_method(BACKEND, &"cx_spell_catalog")
		if is_instance_valid(spells):
			var owner_view: Variant = spells.pointer_state(event, stock)
			if not owner_view is int:
				_failure = str(owner_view)
				return
			spell_view = owner_view
		if native_spells and spell_view != 0:
			dispatched = ClassDB.class_call_static(BACKEND, &"cx_spell_pointer", generation, view,
					button, int(down), at.x, at.y, wheel, int(event.shift_pressed), int(stock), spell_view)
		else:
			dispatched = _window_pointer(button, down, at, wheel, event, stock)
		# The native HUD already delivered this press to the server window.
		if dispatched is int and dispatched & 8:
			ui.nui.capture_press(event, at, true)
		# UiHost gets first refusal. For a drag from our trade, CX picks
		# the destination from the window position on the actual release.
		if not voice_only and not dialog_only and dispatched is int and button == 1 and not down and get_viewport().gui_is_dragging() \
				and is_instance_valid(ui.barter) and ui.barter.active():
			if ui.barter.view.release_offer(event.position, bool(dispatched & 1) or blocks_pointer(event.position)):
				dispatched |= 1
		if dispatched is int and is_instance_valid(spells):
			# v0.18 reports CX's Unclaimed press separately from a stock or NUI hit.
			var unclaimed: bool = bool(dispatched & 4) if native_spells \
					else down and button > 0 and not (dispatched & 1)
			if not native_spells and unclaimed and spells.legacy_mouse_chord(button, at):
				dispatched |= 1
			if unclaimed and not (dispatched & 1) and not stock \
					and ui.alloy_interact != null and not ui.blocks_pointer(event.position) and ui.alloy_interact.press(-button, false):
				dispatched |= 1
			_failure = spells.receive()
			if not _failure.is_empty(): return
		if is_instance_valid(inventory) and inventory.generation == generation:
			_failure = inventory.receive()
			if not _failure.is_empty(): return
		if bar != null and bar == ui.desktop.quickbar_frame.cx_bar:
			_failure = bar._receive()
			if not _failure.is_empty(): return
	else: return
	if not dispatched is int:
		_failure = str(dispatched)
		return
	keyboard = bool(dispatched & 2)
	if (dispatched & 1) or (event is InputEventKey and keyboard): get_viewport().set_input_as_handled()
	_failure = _receive()
