extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://tools/alloy/cx_config.gd")
const Chat := preload("res://systems/native_data/chat_preferences.gd")
const Portable := preload("res://systems/native_data/portable_preferences_schema.gd")
const BUBBLES := "ui.text-bubble-mode"
const ORIGINAL := {"portraits":false, "titles":false, "fade":false, "overlap":2,
	"speech_stack":3, "click_to_tell":true, "floating_style":1}

var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> void:
	if ok: return
	_failed = true
	printerr(message)

func _run() -> void:
	var scratch := DirAccess.create_temp("alloy-nameplate-options")
	if scratch == null:
		printerr("Cannot create private nameplate preferences")
		quit(1)
		return
	var path := scratch.get_current_dir().path_join("preferences.cfg")
	var layout := scratch.get_current_dir().path_join("menu.cfg")
	var saved := ConfigFile.new()
	saved.set_value("feedback", "floating", false)
	saved.set_value("chat-hud", BUBBLES, 1)
	saved.set_value("enhancements", "overhead_enhancements_enabled", true)
	saved.set_value("enhancements", "overhead_preferences", ORIGINAL)
	if saved.save(path) != OK:
		printerr("Cannot seed private nameplate preferences")
		quit(1)
		return

	var settings := Settings.new()
	root.add_child(settings)
	settings.setup(path, layout)
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options._draft.open()
	var fields := {}
	for row: Dictionary in JSON.parse_string(options._data()).fields: fields[row.id] = row
	_check(not settings.is_class("CanvasItem") and "content" not in settings and "client_option_nodes" not in settings,
			"Legacy settings view or control builder present")
	_check("alloy_nameplates" not in settings and "overhead_enhancements" not in settings
			and "overhead_enhancements_enabled" not in settings and not settings.has_method("set_overhead_preference")
			and not settings.has_signal("overhead_enhancements_changed")
			and not Settings.CLIENT_FEATURE_TOGGLE_SECTIONS.has("overhead_enhancements_enabled"),
			"Obsolete overhead owner or callback")
	for key in ORIGINAL:
		var id := "overhead_" + str(key)
		_check(not fields.has("client/" + id) and not options._client._actions.has(id), "Obsolete control " + id)
		options._action("client/" + id, ORIGINAL[key])
	_check(not fields.has("client/overhead_enhancements_enabled") and "text_bubble_mode" not in settings
			and not settings.has_signal("text_bubble_mode_changed") and not settings.has_method("set_text_bubble_mode")
			and not fields.has("text_bubble_mode") and not Settings.STOCK_CONFIG_KEYS.has("text_bubble_mode")
			and not settings.stock_values().has("text_bubble_mode") and not settings.stock_edit_originals.has("text_bubble_mode")
			and not options._draft.defaults.has("text_bubble_mode") and not options._draft.setters.has("text_bubble_mode")
			and not Chat.DEFAULTS.has(BUBBLES), "Obsolete speech popup option")
	var rules := Portable.rules()
	_check(rules.settings.has("enhancements/overhead_enhancements_enabled")
			and rules.settings.has("chat-hud/" + BUBBLES) and rules.layout.has("chat-hud/" + BUBBLES)
			and Portable.canonical(rules.settings.get("enhancements/overhead_preferences"), ORIGINAL, true) == ORIGINAL,
			"Older preference bundles lost caption settings compatibility")
	_check(not fields.has("floating_feedback") and not options._draft.setters.has("floating_feedback")
			and not settings.combat_feedback_values().has("floatingFeedback"), "Retired combat text gate")
	options._action("floating_feedback", true)
	for key in ["mouseover_feedback", "damage_totals_only", "damage_totals_color"]:
		_check(fields.has(key), "Missing shared feedback control " + key)
	options._action("text_bubble_mode", 0)
	options._action("client/overhead_enhancements_enabled", false)
	settings._set_client_feature_toggle(false, "overhead_enhancements_enabled")
	_check(options._draft.error.is_empty() and options._draft.can_save(), "Retired controls changed the live options draft")
	options._action("mouseover_feedback", false)
	options._draft.request_cancel()
	_check(settings.mouseover_feedback_enabled, "Cancel did not restore mouseover feedback")
	options._draft.open()
	options._action("mouseover_feedback", false)
	options._action("@save", null)
	_check(saved.load(path) == OK and saved.get_value("interface", "ui.mouseover-feedback") == false
			and saved.get_value("feedback", "floating") == false
			and saved.get_value("chat-hud", BUBBLES) == 1 and saved.get_value("enhancements", "overhead_preferences") == ORIGINAL
			and saved.get_value("enhancements", "overhead_enhancements_enabled"),
			"Unexpected changes to feedback or caption preferences")
	options.free()
	settings.free()
	if not _failed: print("Nameplate options ownership verified")
	quit(1 if _failed else 0)
