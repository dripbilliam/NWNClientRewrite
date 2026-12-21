extends "res://tools/alloy/live_check.gd"
## GodotBuffs1's own server script applies two temporary icons. Only the
## replicated state flag and withdrawal can advance the animation checks.
const Effects = preload("res://tools/alloy/effect_bar_check.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Presenter = preload("res://tools/alloy/live_world.gd")
var _visit := {}
var _lifetime: Array
var _bar: WeakRef
var _short: WeakRef
var _long: WeakRef
var _long_native := {}
var _short_native := {}
var _pixel := Vector2i.ZERO
var _last_present := -1

func _ready() -> void:
	result.kind = "effect-fixture"
	result.endpoint = "127.0.0.1:5135"
	result.samples = []
	result.receipts = []
	super._ready()
	if not is_processing(): return
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_EFFECT_FIXTURE_CHECK") != "1":
		_fail("Expected the isolated functional GodotBuffs1 trial")

func _enter(world, ui, state: Dictionary) -> void:
	if world.closed or world.retiring or world.generation != session.epoch or not is_instance_valid(ui) \
			or not ui.presentation_admitted or not is_instance_valid(ui.desktop): return
	var loading = session.loading_screen
	if not is_instance_valid(loading) or loading.blocks_input() or loading.epoch != session.epoch \
			or not loading.milestones.get("presented", false) or not session._alloy_renderer.world_presented(world, session.epoch): return
	var actor: int = world.controlled_id
	var desktop = ui.desktop
	var chat: Variant = state.get("chat")
	var party: Variant = state.get("partyPanel")
	if not chat is Dictionary or not chat.active or chat.view <= 0 or chat.roster != 1 \
			or not party is Dictionary or party.owner != actor or not party.capture or desktop.actor_id != actor \
			or desktop.state.get("players", []).size() != 1 or not ui.tables_ready: return
	var current: Dictionary = desktop.actor()
	_lifetime = Lifetime.token(current)
	if not current.has("playerState") or not _lifetime[0][1] or not _lifetime[1][1]: return
	_visit = {"epoch":session.epoch, "connection":session.session_connection, "area_id":world.area_id, "controlled":{"id":actor}}
	if not PartyMemberCheck._scope(self, session, world, _visit) or previous_connection != session.session_connection \
			or chat.editing or chat.keyboard or chat.length != 0 or result.has("fixtureRequests"):
		_fail("Expected one idle Wizard on the isolated 5135 connection")
		return
	var bar = desktop.buffs
	if not state.has("effectBar") or state.effectBar != null or desktop.buff_frame != null or not is_instance_valid(bar) \
			or bar.get("native_skin") != null or bar.native_view != -1 or not bar.buttons.is_empty() or not bar.rows.is_empty() \
			or not current.playerState.get("effectIcons", {}).is_empty():
		_fail("Expected an empty CX effect strip and no Godot effect bar")
		return
	_bar = weakref(bar)
	result.merge({"actor":actor, "lifetime":current.clientKnownLifetime, "generation":session.epoch,
		"connection":session.session_connection, "area_id":world.area_id, "fixtureRequests":1})
	_advance("effect additions", 35)
	desktop.command({"kind":"chat", "channel":1, "text":"-native-buffs-start"})

func _sample(panel: Dictionary, slot: Dictionary) -> String:
	if slot.clip != "flashing" or slot.runs != 1 or slot.length <= 0 or not is_finite(slot.time) \
			or not is_finite(slot.alpha) or slot.alpha < 0 or slot.alpha > 1:
		return "No valid CX flashing animation " + str(slot)
	if result.get("animated", false): return ""
	var samples: Array = result.samples
	if not samples.is_empty() and panel.presents <= samples.back().presents: return ""
	var sample := {"presents":panel.presents, "time":slot.time, "alpha":slot.alpha, "button":slot.button}
	if not samples.is_empty() and (is_equal_approx(slot.time, samples.back().time) \
			or is_equal_approx(slot.alpha, samples.back().alpha)): return ""
	samples.append(sample)
	if samples.size() >= 3:
		result.animated = true
		_advance("effect withdrawal", 25)
	return ""

func _effects(ui, state: Dictionary) -> String:
	var desktop = ui.desktop
	var bar = desktop.buffs
	if desktop.actor_id != result.actor or not Lifetime.matches(desktop.actor(), _lifetime) or not is_instance_valid(bar) \
			or _bar.get_ref() != bar or desktop.buff_frame != null or not bar.find_children("*", "TextureRect", true, false).is_empty():
		return "Effect owner changed or Godot art returned"
	var player: Dictionary = desktop.actor().playerState
	var icons: Dictionary = player.get("effectIcons", {})
	var serials: Dictionary = player.get("effectIconSerials", {})
	var receipt := {"icons":icons.duplicate(), "serials":serials.duplicate()}
	if result.receipts.is_empty() or result.receipts.back() != receipt:
		result.receipts.append(receipt)
		_record()
	if not icons.has("2"):
		return "Regenerating withdrawn before the short effect" if result.has("initial") else ""
	if Rules.flag(icons["2"]): return "Regenerating already flashing in the short fixture"
	var active := icons.has("1")
	var flashing := Rules.flag(icons.get("1", false))
	if result.has("initial") and not active and not result.has("flash"):
		return "The server withdrew Damage Resistance without a presented flash"
	var panel: Variant = state.effectBar
	if not panel is Dictionary or panel.presents < 1 or panel.view != bar.native_view or panel.buttons.size() != icons.size() \
			or not bar.is_visible_in_tree() or bar.buttons.size() != icons.size(): return ""
	if panel.owner != result.actor or bar.native_generation != result.generation or panel.scene == 0 or panel.camera == 0:
		return "Invalid native effect ownership"
	if not result.has("initial") and not active: return ""
	var ids := [2]
	if active:
		if not serials.has("1") or not serials.has("2") or serials["1"] == serials["2"]: return "Invalid effect serials"
		ids = [1, 2] if serials["1"] > serials["2"] else [2, 1]
	# A player update can arrive between the last present and this callback.
	if panel.buttons[0].id != ids[0] or panel.buttons[0].serial != serials.get(str(ids[0])): return ""
	var issue := Effects._verify_slots(session, panel, bar, ids, serials)
	if not issue.is_empty(): return issue
	var survivor: Dictionary = panel.buttons[ids.find(2)]
	if survivor.clip != null or survivor.runs != 0 or survivor.alpha != 1.0: return "Regenerating inherited the short animation"
	if not result.has("initial"):
		_short_native = panel.buttons[ids.find(1)]
		if flashing or _short_native.clip != null or _short_native.runs != 0 or _short_native.alpha != 1.0 \
				or _short_native.button == survivor.button: return "Missing two distinct steady effects before flashing"
		_short = weakref(bar.buttons[1])
		_long = weakref(bar.buttons[2])
		_long_native = survivor
		result.initial = panel
		var button: Button = bar.buttons[1]
		var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
		_pixel = Presenter._pointer_pixel(point, session.root.get_final_transform(), session.root.size)
		_advance("server flash", 25)
		return ""
	if panel.scene != result.initial.scene or panel.camera != result.initial.camera \
			or survivor.serial != _long_native.serial or survivor.button != _long_native.button or _long.get_ref() != bar.buttons[2]:
		return "The live Regenerating effect lost its native identity"
	if active:
		if not flashing: return "Damage Resistance lost its flash flag" if result.has("flash") else ""
		if not result.has("flash") and _short.get_ref() != null: return ""
		var slot: Dictionary = panel.buttons[ids.find(1)]
		if not result.has("flash"):
			if panel.view <= result.initial.view or slot.serial <= maxi(_short_native.serial, _long_native.serial) \
					or slot.button == _short_native.button: return "The flash update retained the old addition"
			_short = weakref(bar.buttons[1])
			result.flash = panel
			result.serverFlash = true
			_advance("CX flashing", 25)
		elif panel.view != result.flash.view or slot.button != result.flash.buttons[0].button or _short.get_ref() != bar.buttons[1]:
			return "The flashing effect was replaced during playback"
		return _sample(panel, slot)
	if not result.get("animated", false): return "Server expiry preceded multiple distinct CX animation samples"
	if _short.get_ref() != null: return ""
	if panel.view <= result.flash.view or bar.buttons.has(1) or serials.has("1"): return "Short effect survived withdrawal"
	for old in [result.initial.view, result.flash.view]:
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"effect_pick", result.generation,
			result.actor, int(old), _pixel.x, _pixel.y)
		if not stale is String or not stale.contains("Stale player effect view"): return "Expected a stale effect view, received " + str(stale)
	result.merge({"survivor":panel, "picks":true, "withdrawn":true, "preserved":true, "staleRejected":true, "legacyIdle":true})
	_advance("disconnect")
	return ""

func _finish_visit() -> void:
	var lobby = session.character_lobby
	var menu = session.render_menu
	if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false) or is_instance_valid(session.world) \
			or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) \
			or not menu.pregame.main.is_visible_in_tree(): return
	var state: Dictionary = session._alloy_renderer.retired_stats()
	if state.is_empty() or state.generation != -1 or state.retired != 1 or state.faults != 0 or state.get("catalog") != null \
			or not state.has("effectBar") or state.effectBar != null or state.partyPanel != null or state.textures != 0 \
			or state.textureReferences != 0 or state.actors != 0 or state.pieces != 0 or state.tiles != 0:
		_fail("Effect fixture left native resource owners after disconnect")
		return
	if _long.get_ref() != null or _bar.get_ref() != null: return
	result.final = state
	result.success = true
	_advance("disconnected")
	set_process(false)
	session.shutdown()

func _process(delta: float) -> void:
	if session.closing: return
	if step in ["main menu", "multiplayer", "direct connect", "character chooser", "disconnect"]:
		super._process(delta)
		return
	if Time.get_ticks_msec() >= deadline:
		_fail("Timed out waiting for " + step)
		return
	if step == "return to menu":
		_finish_visit()
		return
	var world = session.world
	var ui = session.gameplay_ui
	if not is_instance_valid(session._alloy_renderer) or not session.root.disable_3d or is_instance_valid(session._custom_renderer):
		_fail("Lost live Alloy ownership")
		return
	if step == "enter world" and (not is_instance_valid(world) or not world.ready_for_control()): return
	var state: Dictionary = session._alloy_renderer.stats()
	if step == "enter world":
		_enter(world, ui, state)
		return
	if not PartyMemberCheck._scope(self, session, world, _visit) or not is_instance_valid(ui) or not is_instance_valid(ui.desktop) \
			or state.generation != result.generation or state.faults != 0 or ui.desktop.state.get("players", []).size() != 1:
		_fail("Lost isolated GodotBuffs1 visit")
		return
	if state.presents <= _last_present: return
	_last_present = state.presents
	var issue := _effects(ui, state)
	if not issue.is_empty(): _fail(issue)
