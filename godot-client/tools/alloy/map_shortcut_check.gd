extends SceneTree
## Run headless with -- --install=<NWN install>. Use the installed default map
## action without loading a profile or opening a network or rendering session.
const Codec = preload("res://systems/native_data/native_text_encoding.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Desktop = preload("res://systems/native_game_desktop.gd")
const Map = preload("res://systems/server_map.gd")
const MapPanel = preload("res://tools/alloy/map_panel.gd")
var requests: Array[String] = []
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)

func _key(chord: Dictionary, echo := false) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = chord.key
		event.physical_keycode = chord.key
		event.shift_pressed = bool(chord.modifiers & Bindings.SHIFT)
		event.ctrl_pressed = bool(chord.modifiers & Bindings.CTRL)
		event.pressed = down
		event.echo = echo and down
		root.push_input(event, true)

const Look = preload("res://tools/alloy/cx_mouse_look.gd")

# Exercise the same physical pixels, key codes, button order and cursor IDs
# as the live window. No input is sent to the desktop.
func _mouse_fields(event: InputEvent, kind := Look.SYNC) -> PackedInt32Array:
	var source := Look.window_event(event) if event != null else Vector2i(kind, 0)
	var focused := kind != Look.LOST and root.has_focus()
	var pos: Vector2 = event.position if event is InputEventMouse else root.get_mouse_position()
	var pick := Look.Cursor.selection()
	var pressed: bool = event is InputEventMouseButton and event.pressed
	var cursor := 0 if kind == Look.LOST else Look.Cursor.variant(pick.id, pick.allow_pressed, pressed)
	return Look.window_fields(source.x, source.y, event, root.get_final_transform(), pos, root.size,
			focused, not focused, false, cursor)

# Optional input file for the offline host probe. Keep installed font data
# local to the test, outside both checkouts.
func _write_inputs(catalog, editor, ui) -> void:
	var bindings = ui.key_bindings
	var path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--note-inputs="): path = arg.trim_prefix("--note-inputs=")
	if path.is_empty(): return
	var font: String = editor._controls.pintextedit.Obj_Caption.AurString_Font.to_lower()
	var metrics: PackedByteArray = catalog.read_resource(font, 2022)
	var table := Codec.codepage_table(Codec.LANGUAGE_CODES[0])
	_check(not metrics.is_empty() and not table.is_empty(), "Missing note font or language table")
	if metrics.is_empty() or table.is_empty(): return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		failures.append("Could not create private note inputs")
		return
	var source := preload("res://tools/alloy/pre_main_keys.gd").WindowSource.new()
	var find := source.window_key("F")
	var slash := source.window_key("Slash")
	_check(find == KEY_F and slash == KEY_SLASH, "Missing settings search keys")
	var codes := {}
	var names := {}
	for key in preload("res://tools/alloy/pre_main_keys.gd").KEYS + [KEY_F, KEY_SLASH, KEY_SPACE, KEY_TAB,
			KEY_Z, KEY_Y, KEY_P, KEY_K, KEY_R, KEY_Q, KEY_E, KEY_S, KEY_W, KEY_D,
			KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6, KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_F11]:
		var label := source.window_key_name(key)
		var code := source.window_key(label)
		_check(not label.is_empty() and code == key, "Settings key did not round trip " + label)
		codes[label] = code
		names[str(key)] = label
	# Poll the same physical key on down, repeat and release in this headless
	# process only. No operating system keyboard events are sent.
	var mouse := [_mouse_fields(null)]
	var observed := []
	for step in 3:
		var press := InputEventKey.new()
		press.keycode = KEY_F12
		press.physical_keycode = KEY_F12
		press.pressed = step != 2
		press.echo = step == 1
		Input.parse_input_event(press)
		Input.flush_buffered_events()
		observed.append(source.window_key_down(KEY_F12))
		mouse.append(_mouse_fields(press))
	_check(observed == [1, 1, 0], "Window did not expose physical F12 down, repeat and release")
	for down in [true, false]:
		var alt := InputEventKey.new()
		alt.keycode = KEY_ALT
		alt.physical_keycode = KEY_ALT
		alt.pressed = down
		mouse.append(_mouse_fields(alt))
	for button in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2]:
		for down in [true, false]:
			var click := InputEventMouseButton.new()
			click.position = root.get_visible_rect().get_center()
			click.button_index = button
			click.pressed = down
			mouse.append(_mouse_fields(click))
	var motion := InputEventMouseMotion.new()
	motion.position = root.get_visible_rect().get_center() + Vector2(11, -4)
	motion.screen_relative = Vector2(11, -4)
	mouse.append(_mouse_fields(motion))
	mouse.append(_mouse_fields(null, Look.LOST))
	motion.screen_relative = Vector2(0.25, -0.25)
	var fractional := _mouse_fields(motion)
	_check(fractional[6] == 0 and fractional[7] == 0 and motion.screen_relative != Vector2.ZERO, "Missing fractional pointer motion")
	var digits := PackedInt32Array()
	for digit in [KEY_0, KEY_1, KEY_2]:
		var press := InputEventKey.new()
		press.keycode = digit
		press.physical_keycode = digit
		press.pressed = true
		digits.append(Bindings.physical(press))
	var photo_key := InputEventKey.new()
	photo_key.physical_keycode = KEY_F12
	photo_key.keycode = KEY_F12
	photo_key.pressed = true
	var photo := PackedInt32Array()
	preload("res://tools/alloy/photo_fields.gd").append(photo, photo_key, 0, bindings)
	_check(photo.size() == 117 and photo[1] == KEY_F12 and photo[4] == 0 and photo[12 + 10] == KEY_ESCAPE, "Photo Mode physical key inputs")
	photo_key.physical_keycode = KEY_Y
	photo_key.keycode = KEY_Z
	var layout := PackedInt32Array()
	var ticket: int = bindings.begin()
	_check(bindings.start_capture("hotbar", 0, ticket), "No shortcut capture")
	preload("res://tools/alloy/photo_fields.gd").append(layout, photo_key, 0, bindings)
	bindings.retire()
	_check(layout[4] == 1 and not bindings.blocked(), "Photo Mode missed binding capture")
	var inputs := {"photo_key":photo, "photo_layout":[Bindings.physical(photo_key),layout[1],layout[4]], "dialog_digits":digits, "peek_observed":observed, "mouse_window":mouse, "mouse_fractional":fractional, "settings_codes":codes, "settings_names":names, "settings_find":find, "settings_slash":slash, "font":font, "txi":metrics.get_string_from_ascii(), "single":PackedInt32Array(table.single),
			"settings_keys":preload("res://tools/alloy/pre_main_keys.gd").KEYS,
			"spell_keys":preload("res://tools/alloy/cx_spellbook.gd").KEYS,
			"debug_keys":preload("res://tools/alloy/cx_debug_selector.gd").INPUT_KEYS,
			"keys":preload("res://tools/alloy/cx_note_input.gd").KEYS, "shift":KEY_MASK_SHIFT, "ctrl":KEY_MASK_CTRL}
	var menu := preload("res://systems/native_pregame_menu.gd").new()
	menu.wanted = true
	menu.button_audio_failure = "gui_open"
	inputs.pre_main = {"tag":preload("res://tools/alloy/cx_pre_main.gd").TAGS[0],
			"description":menu.UNAVAILABLE, "notice":menu.startup_indicator().text}
	menu.free()
	var game := preload("res://tools/alloy/cx_interact_data.gd").new()
	game.ui = ui
	inputs.game_keys = game.game_key_inputs()
	inputs.game_cells = {}
	inputs.game_text = {}
	for row: Dictionary in bindings.active.normal.rows:
		var name := "Action" + str(int(row.action))
		var cell := game.game_key_cell(name, "ActionStrRef")
		inputs.game_cells[name] = cell
		if cell[0] != 0 and cell[1] >= 0:
			inputs.game_text[str(cell[1])] = game.game_key_text(cell[1])
	_check(game.game_key_cell("Action90", "Missing") == PackedInt32Array([0, 0]), "Missing keymap cell resolved")
	game.ui = null
	_check(game.game_key_inputs().is_empty() and game.game_key_cell("Action90", "ActionStrRef").is_empty()
			and game.game_key_text(52976).is_empty(), "Detached Interact keymap was readable")
	_check(file.store_string(JSON.stringify(inputs)), "Could not write private note inputs")
	file.close()

func _note(catalog, ui, desktop, panel) -> void:
	var parser := preload("res://systems/native_data/gff_document.gd").new()
	var gui := parser.parse(catalog.read_resource("map_pin_text", 2047), "GUI ")
	_check(parser.failure.is_empty(), "Installed map note layout unavailable " + parser.failure)
	if not parser.failure.is_empty(): return
	ui.controls = Control.new()
	root.add_child(ui.controls)
	var skin := preload("res://systems/native_map_frame.gd").new()
	var editor := preload("res://tools/alloy/map_note.gd").new()
	desktop.map_frame = skin
	desktop.add_child(skin)
	skin.set_process(false)
	skin.desktop = desktop
	skin.panel = panel
	skin.editor = editor
	panel.native_skin = skin
	skin.add_child(editor)
	editor.configure(skin, gui.root)
	_check(editor.layout_ready, "Map note controls unavailable " + editor.failure)
	if editor.layout_ready:
		_check(preload("res://tools/alloy/map_note_check.gd").inputs_only(skin), "Retained Godot map or note controls")
		_write_inputs(catalog, editor, ui)
		desktop.generation = 7
		desktop.actor_id = 23
		desktop.area_id = 41
		desktop.map_view = 5
		panel.set_area(desktop.map_view, 1, 1)
		var exploration := [1]
		panel.set_disclosure(desktop.map_view, exploration, [])
		exploration[0] = 0
		panel.set_disclosure(desktop.map_view - 1, exploration, [])
		_check(panel.view_id == desktop.map_view and panel.board.explored == [1] and not panel.visible,
				"Stale exploration accepted or map shown before native admission")
		# Open a new note before its first native draw. No document or
		# synthetic native handles are needed to exercise the modal.
		editor.open({"type":-1, "scope":skin.scope(), "viewId":panel.view_id})
		var serial := editor.serial
		# Exercise the input stage with the map serial, without allocating
		# a renderer, a native scene or a note document.
		skin.alloy_view = panel.view_id
		skin.stage = panel.alloy_inputs
		var source := MapPanel.PinButton.new()
		source.owner_ref = weakref(skin)
		skin.stage.add_child(source)
		skin.buttons.pinbutton = source
		panel.dragging = true
		editor.panel.dragging = true
		panel.board.panning = true
		panel.board.pressed_pin = 0
		_check(MapPanel._can_retain(skin, panel, 7, 23), "Same owner lost the live map")
		_check(not MapPanel._can_retain(skin, panel, 7, 24) and not MapPanel._can_retain(skin, panel, 8, 23), "Wrong owner retained a map")
		desktop.area_id += 1
		_check(not MapPanel._can_retain(skin, panel, 7, 23), "Area change retained a map")
		desktop.area_id -= 1
		desktop.map_view += 1
		_check(not MapPanel._can_retain(skin, panel, 7, 23), "New map view retained old controls")
		desktop.map_view -= 1
		for sample in 2:
			_check(MapPanel.suspend(ui, 7, 23).is_empty(), "Map suspension failed")
			_check(not panel.dragging and not panel.board.panning and panel.board.pressed_pin < 0 and not skin.stage.visible, "Map kept a pointer gesture")
			_check(not editor.panel.dragging and editor.edit.has_focus() and serial == editor.serial, "Note lost focus or continued dragging")
		_check(editor.modal_lease.active and editor.modal_lease.admits() and not editor.state.is_empty(), "No live note modal")
		_key({"key":KEY_ESCAPE, "modifiers":0})
		_check(editor.modal_lease.active and serial == editor.serial and not editor.state.is_empty(), "Hidden Escape discarded the note")
		panel.close_map()
		_check(not MapPanel._can_retain(skin, panel, 7, 23), "Closed map still eligible for retention")
		_check(not panel.wanted and editor.state.is_empty() and not editor.modal_lease.active, "Explicit close kept a stale editor")
		var closed: Array = panel.board.explored.duplicate()
		panel.set_disclosure(desktop.map_view, [0], [])
		_check(panel.board.explored == closed and not panel.visible, "Closed map accepted disclosure")
		editor.close()
	desktop.map_frame = null
	skin.free()
	ui.controls.free()

# A non-encodable key reaches the same input method as an ordinary edit,
# stopping before an actual CX write. The test never opens a profile file.
func _journal(ui, desktop) -> void:
	var frame := preload("res://systems/native_journal_frame.gd").new()
	var journal := preload("res://systems/server_journal.gd").new()
	var header_type = preload("res://tools/alloy/cx_journal.gd")
	ui.inventory = preload("res://systems/native_inventory.gd").new()
	ui.inventory.item_tooltips = preload("res://systems/native_item_tooltip.gd").new()
	ui.inventory.alloy_inventory = preload("res://tools/alloy/cx_inventory.gd").new()
	ui.chat = preload("res://tools/alloy/cx_chat.gd").new()
	desktop.alloy_spells = preload("res://tools/alloy/cx_spellbook.gd").new()
	root.add_child(journal)
	journal.setup("")
	journal.native_skin = frame
	frame.panel = journal
	frame.desktop = desktop
	frame.notes.key = "private-headless"
	frame.alloy_header = header_type.new(frame)
	var header = frame.alloy_header
	journal.open()
	journal.receive({"kind":"journal-view", "page":2, "viewId":17})
	header.view = 1
	header._record = journal.view_id
	header._generation = desktop.generation
	header._owner = desktop.actor_id
	header._lifetime = journal.journal_lifetime
	frame.layout_ready = true
	journal.show()
	var notes := preload("res://tools/alloy/cx_journal_notes.gd").new(frame, desktop.generation, header.view, header.pick, header._bounds)
	header.notes = notes
	notes._editable = true
	notes.body.focus_mode = Control.FOCUS_ALL
	notes.body.show()
	notes.body.grab_focus()
	_check(notes.body.has_focus() and notes._admitted(), "No journal keyboard owner")
	var typed := InputEventKey.new()
	typed.keycode = KEY_Y
	typed.pressed = true
	var fields := PackedInt32Array()
	preload("res://tools/alloy/photo_fields.gd").append(fields, typed, 0, ui.key_bindings, root.gui_get_focus_owner())
	_check(fields[4] == 1 and not ui.key_bindings.blocked(), "Journal keyboard ownership was lost")
	var renderer := preload("res://tools/alloy/live_world.gd").new()
	header._pixel = renderer._hud_pixel
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_UNKNOWN
	key.unicode = 0x1f30d
	root.push_input(key, true)
	_check(notes._notice.is_empty(), "Hidden journal handled a typed character")
	_check(frame.notes.drafts.is_empty() and frame.notes.writes == 0, "Hidden journal wrote a draft")
	header._pixel = Callable()
	renderer.free()
	journal.receive({"kind":"journal-view", "page":2, "viewId":18})
	_check(header.minimize(desktop.generation, desktop.actor_id).is_empty() and header.current_record(18)
			and notes.current() and notes.body.has_focus(), "Journal refresh replaced the current note")
	frame.notes.key = "different-headless"
	_check(not header._retain_notes() and not notes.current(), "Another character inherited personal notes")
	frame.notes.key = notes.identity
	desktop.actor_id += 1
	_check(not header._retain_notes() and not notes.current(), "Another actor inherited personal notes")
	desktop.actor_id -= 1
	desktop.generation += 1
	_check(not header._retain_notes() and not notes.current(), "Another generation inherited personal notes")
	desktop.generation -= 1
	journal.receive({"kind":"journal-view", "page":1, "viewId":19})
	_check(not header._retain_notes() and not notes.current(), "A quest page retained the note editor")
	journal.receive({"kind":"journal-view", "page":2, "viewId":20})
	_check(header._retain_notes() and notes.current(), "Current owner did not reacquire personal notes")
	journal.close_journal()
	_check(not header._retain_notes() and not notes.current(), "Closed journal retained personal notes")
	journal.open()
	journal.receive({"kind":"journal-view", "page":2, "viewId":20})
	_check(not header._retain_notes() and not notes.current(), "Reopened journal inherited a retired document")
	header._clear_page()
	journal.free()
	frame.free()
	desktop.alloy_spells.free()
	ui.chat.free()
	ui.inventory.alloy_inventory.free()
	ui.inventory.item_tooltips.free()
	ui.inventory.free()

func _run() -> void:
	var install := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--install="): install = arg.trim_prefix("--install=")
	var catalog := Catalog.new()
	if install.is_empty() or not catalog.mount_install(install):
		print("Missing installation ", catalog.failure)
		quit(2)
		return
	var ui := Gameplay.new()
	var desktop := Desktop.new()
	var panel := Map.new()
	var keys := Bindings.new()
	ui.key_bindings = keys
	ui.modal_order = preload("res://systems/native_data/modal_order.gd").new()
	ui.desktop = desktop
	ui.hud_ready = true
	desktop.owner_ui = ui
	desktop.area_map = panel
	root.add_child(desktop)
	desktop.set_process(false)
	root.add_child(panel)
	panel.setup("")
	panel.request.connect(func(command): requests.append(command.kind))
	_check(ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")), "Missing installed key labels")
	keys.install(Table.new().parse(catalog.read_resource("keymap", 2017).get_string_from_ascii()))
	_check(keys.bindings_ready and not keys.blocked(), "Installed keymap unavailable")
	_check(root.mode == Window.MODE_MINIMIZED, "Test requires a minimized headless window")
	if failures.is_empty():
		var chord := Bindings.native_chord(keys.active.normal.values.get(68, 0))
		_check(chord.key != 0, "Missing installed Map action")
		ui.alloy_party = true
		# Check the installed binding and its panel independently of window
		# admission. The live session verifies delivery after a CX presentation.
		var event := InputEventKey.new()
		event.keycode = chord.key
		event.physical_keycode = chord.key
		event.ctrl_pressed = bool(chord.modifiers & Bindings.CTRL)
		event.shift_pressed = bool(chord.modifiers & Bindings.SHIFT)
		event.pressed = true
		_check(keys.action(event, [65,66,67,68,69,107]) == 68, "Map chord resolved to a different panel")
		desktop.panel("map")
		desktop.panel("map")
		_check(requests == ["map-open", "map-close"] and not panel.wanted, "Map panel did not toggle")
		_check(not desktop.panel_input_ready(), "Hidden desktop admitted panel input")
		requests.clear()
		_key(chord, true)
		_key(chord)
		_check(requests.is_empty() and not panel.wanted, "Hidden Map key opened the map")
		panel.open()
		requests.clear()
		_key(chord)
		_check(requests.is_empty() and panel.wanted, "Hidden Map key closed an existing map")
		_note(catalog, ui, desktop, panel)
		_journal(ui, desktop)
		print("Installed Map key ", OS.get_keycode_string(chord.key), " window mode ", root.mode)
	desktop.free()
	panel.free()
	keys.free()
	ui.free()
	print("Map shortcut lifetime ", "PASS" if failures.is_empty() else str(failures))
	quit(0 if failures.is_empty() else 1)
