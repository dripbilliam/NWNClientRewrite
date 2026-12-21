extends SceneTree

const Settings := preload("res://systems/native_render_settings.gd")
const Options := preload("res://systems/native_stock_options.gd")
const Chat := preload("res://systems/native_chat_options.gd")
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

	for alloy in [true, false]:
		var settings := Settings.new()
		root.add_child(settings)
		settings.alloy_spellbook = alloy
		settings.alloy_interact = alloy
		settings.alloy_nameplates = alloy
		settings.setup(path, layout)
		var chat := Chat.new()
		root.add_child(chat)
		chat.setup(layout, alloy)
		chat.bind_stock_preferences(settings)
		var options := Options.new()
		root.add_child(options)
		options.setup(settings, layout)
		options.open()
		var nodes := settings.client_option_nodes
		for key in ORIGINAL:
			_check(nodes.has("overhead_" + key) != alloy and settings.overhead_enhancements.has(key) != alloy,
				"Wrong nameplate option owner for " + key)
		_check(options.controls.has("text_bubble_mode") != alloy and options.controls.has("text_bubble_mode_reset") != alloy
			and settings.stock_values().has("text_bubble_mode") != alloy and settings.stock_edit_originals.has("text_bubble_mode") != alloy
			and chat.fields.has(BUBBLES) != alloy, "Wrong speech popup editor or staged setting")
		_check(nodes.has("enhancements_overhead") != alloy and nodes.has("overhead_enhancements_enabled_toggle") != alloy
			and settings.overhead_enhancements_enabled != alloy, "Wrong overhead text preference owner")
		_check(options.controls.has("floating_feedback") and options.controls.has("mouseover_feedback")
			and options.controls.has("damage_totals_only") and options.controls.has("damage_totals_color")
			and chat.fields.has("ui.large-font"), "Shared mouseover, font or floating combat controls missing")
		var expected := ORIGINAL.merged({"floating_style":2}, true)
		if alloy and not _failed:
			var events := []
			settings.text_bubble_mode_changed.connect(func(mode): events.append(mode))
			settings.overhead_enhancements_changed.connect(func(): events.append("overhead"))
			settings.set_text_bubble_mode(0)
			chat.change(BUBBLES, 0)
			settings.set_overhead_preference(true, "portraits")
			settings.set_overhead_preference(2, "floating_style")
			settings._set_client_feature_toggle(true, "overhead_enhancements_enabled")
			_check(events.is_empty() and settings.overhead_enhancements.is_empty() and not settings.overhead_enhancements_enabled,
				"Obsolete caption or combat style settings accepted a write in Alloy")
			settings._set_client_feature_toggle(false, "overhead_enhancements_enabled")
			options.controls.mouseover_feedback.button_pressed = false
			options.controls.save.pressed.emit()
			_check(not options.visible and saved.load(path) == OK and saved.get_value("interface", "ui.mouseover-feedback") == false
				and saved.get_value("chat-hud", BUBBLES) == 1 and saved.get_value("enhancements", "overhead_preferences") == ORIGINAL
				and saved.get_value("enhancements", "overhead_enhancements_enabled") == true and events.is_empty(),
				"Alloy did not persist shared controls or changed the Godot caption profile")
		elif not _failed:
			_check(settings.overhead_enhancements == ORIGINAL and nodes.overhead_enhancements_enabled_toggle.button_pressed
				and not options.controls.mouseover_feedback.button_pressed
				and options.controls.text_bubble_mode.get_selected_id() == 1 and chat.fields[BUBBLES].get_selected_id() == 1
				and nodes.overhead_speech_stack.get_selected_id() == 3 and nodes.overhead_click_to_tell.button_pressed,
				"Godot did not recover its caption controls after the Alloy save")
			var style: OptionButton = nodes.overhead_floating_style
			_check(style.get_selected_id() == 1, "Saved Godot floating style not loaded")
			style.select(style.get_item_index(2))
			style.item_selected.emit(style.selected)
			nodes.overhead_enhancements_enabled_toggle.button_pressed = false
			nodes.overhead_portraits.button_pressed = true
			chat.fields[BUBBLES].item_selected.emit(0)
			options.controls.save.pressed.emit()
			_check(saved.load(path) == OK and saved.get_value("chat-hud", BUBBLES) == 0
				and saved.get_value("enhancements", "overhead_enhancements_enabled") == false
				and saved.get_value("enhancements", "overhead_preferences") == expected.merged({"portraits":true}, true),
				"Godot caption and speech controls did not save")
		options.free()
		chat.free()
		settings.free()
	if not _failed: print("Nameplate options ownership verified")
	quit(1 if _failed else 0)
