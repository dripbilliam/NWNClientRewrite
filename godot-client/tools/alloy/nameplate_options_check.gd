extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://tools/alloy/cx_config.gd")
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
	saved.set_value("chat-hud", BUBBLES, 1)
	saved.set_value("enhancements", "overhead_enhancements_enabled", true)
	saved.set_value("enhancements", "overhead_preferences", ORIGINAL)
	if saved.save(path) != OK:
		printerr("Cannot seed private nameplate preferences")
		quit(1)
		return

	var settings := Settings.new()
	root.add_child(settings)
	settings.native_config = true
	settings.alloy_spellbook = true
	settings.alloy_interact = true
	settings.alloy_nameplates = true
	settings.setup(path, layout)
	settings.use_alloy_shiny_water()
	var options := Options.new()
	root.add_child(options)
	options.setup(settings, layout)
	options._draft.open()
	var fields := {}
	for row: Dictionary in JSON.parse_string(options._data()).fields: fields[row.id] = row
	_check(settings.content == null and settings.client_option_nodes.is_empty(), "Legacy controls created")
	for key in ORIGINAL:
		_check(not fields.has("client/overhead_" + key) and not settings.overhead_enhancements.has(key),
				"Wrong nameplate option owner for " + key)
	_check(not fields.has("text_bubble_mode") and not settings.stock_values().has("text_bubble_mode")
			and not settings.stock_edit_originals.has("text_bubble_mode"), "Obsolete speech popup option")
	for key in ["floating_feedback", "mouseover_feedback", "damage_totals_only", "damage_totals_color"]:
		_check(fields.has(key), "Missing shared feedback control " + key)
	var events := []
	settings.text_bubble_mode_changed.connect(func(mode): events.append(mode))
	settings.overhead_enhancements_changed.connect(func(): events.append("overhead"))
	settings.set_text_bubble_mode(0)
	settings.set_overhead_preference(true, "portraits")
	settings.set_overhead_preference(2, "floating_style")
	settings._set_client_feature_toggle(true, "overhead_enhancements_enabled")
	_check(events.is_empty() and settings.overhead_enhancements.is_empty() and not settings.overhead_enhancements_enabled,
			"Obsolete caption or combat style settings accepted a write")
	options._action("mouseover_feedback", false)
	options._action("@save", null)
	_check(saved.load(path) == OK and saved.get_value("interface", "ui.mouseover-feedback") == false
			and saved.get_value("chat-hud", BUBBLES) == 1 and saved.get_value("enhancements", "overhead_preferences") == ORIGINAL
			and saved.get_value("enhancements", "overhead_enhancements_enabled") and events.is_empty(),
			"Unexpected changes to feedback or caption preferences")
	options.free()
	settings.free()
	if not _failed: print("Nameplate options ownership verified")
	quit(1 if _failed else 0)
