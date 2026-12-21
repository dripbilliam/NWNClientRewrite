extends SceneTree
## Independent Godot Quick Chat. Use a fresh --report path for the private
## key profile and asset cache. No session, server or Options window required.
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Table = preload("res://systems/native_data/two_da.gd")

class InputWitness extends Node:
	var movement := 0
	func _unhandled_key_input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed and event.keycode == KEY_W:
			movement += 1

var surface := SubViewport.new()
var checks: Array[String] = []
var failures: Array[String] = []
var events: Array[Dictionary] = []
var suspensions: Array[bool] = []

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> bool:
	checks.append(label)
	if not ok:
		failures.append(label)
		print("FAIL ", label)
	return ok

func key(code: int, unicode: int = 0) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.keycode = code
		event.unicode = unicode if down else 0
		event.pressed = down
		surface.push_input(event, true)
		await process_frame
		await process_frame

func click(control: Control) -> void:
	var point := control.get_global_transform_with_canvas() * (control.size * 0.5)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	surface.push_input(motion, true)
	await process_frame
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		surface.push_input(event, true)
		await process_frame
		await process_frame

func exercise(ui) -> bool:
	var desktop = ui.desktop
	var chat = desktop.quick_chat
	var keys = ui.key_bindings
	var witness := InputWitness.new()
	surface.add_child(witness)
	desktop.request.connect(func(message):
		if message.get("panel") == "quick-chat-menu":
			events.append(message))
	keys.gameplay_suspension_changed.connect(func(value): suspensions.append(value))
	desktop.actor_id = 42
	ui.controlled_id = 42
	desktop.area_id = 77
	desktop.generation = 1
	ui.generation = 1
	desktop.objects[42] = {"id":42, "objectType":5, "areaId":77, "nativeLifetime":1, "clientKnownLifetime":1}
	var deadline := Time.get_ticks_msec() + 10000
	while chat.categories.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not check(not ui.alloy_party and chat is PanelContainer and chat.categories.size() == 5
			and keys.bindings_ready and keys.active.normal.values[64] == 100, "Installed Godot chooser and default V"):
		return false
	await key(KEY_V)
	if not check(chat.is_visible_in_tree() and chat.list.get_child_count() == 5 and chat.lease.admits()
			and keys.blocked() and events.size() == 1 and events[0].operation == "open", "Physical V opens five categories and takes input"):
		return false
	check(ui.blocks_pointer(chat.get_global_rect().get_center()) and not chat.blocks_pointer(Vector2(-1, -1)), "Chooser blocks only its own bounds")
	await key(KEY_W, 119)
	if not check(chat.visible and chat.list.get_child_count() == 9 and events.size() == 2
			and events[1].operation == "select" and events[1].selection == 87 and not events[1].has("quickChat")
			and witness.movement == 0, "Lowercase W chooses the branch without speech or movement"):
		return false
	var phrase: Button = chat.list.get_child(0)
	check(phrase.text == "E: " + ui.text.raw({"strRef":chat.page[0].Text}) and phrase.text.length() > 3, "First phrase uses installed TLK caption")
	await click(phrase)
	if not check(not chat.visible and events.size() == 3 and events[2].operation == "select"
			and events[2].selection == 69 and events[2].get("quickChat") == 0 and suspensions == [true, false]
			and chat.lease.ticket.is_empty() and not keys.blocked(), "Viewport click preserves zero SoundID and retires the lease"):
		return false
	await key(KEY_V)
	await key(KEY_W)
	await key(KEY_R)
	check(not chat.visible and events.size() == 6 and events.back().selection == 82
			and events.back().get("quickChat") in [1, 2, 3], "Alternate W R phrase uses its shipped sounds")
	for code in [KEY_T, KEY_ESCAPE]:
		var before := events.size()
		await key(KEY_V)
		await key(code)
		check(not chat.visible and not keys.blocked() and events.size() == before + 2
				and events.back().operation == "dismiss" and events.back().selection == 0
				and not events.back().has("quickChat"), "Dismiss without voice via " + OS.get_keycode_string(code))
	var edit := LineEdit.new()
	surface.add_child(edit)
	edit.grab_focus()
	var count := events.size()
	await key(KEY_V, 118)
	check(edit.has_focus() and not chat.visible and events.size() == count, "Focused text input retains V")
	edit.release_focus()
	edit.free()
	# Exercise the production key binding transaction without the video/options owner.
	var ticket: int = keys.begin()
	if not check(keys.assign("normal", 64, {"key":KEY_G, "modifiers":0}, ticket) and keys.commit(ticket), "Remap Quick Chat in isolated profile"):
		return false
	var saved := ConfigFile.new()
	check(saved.load(keys.path) == OK and int(saved.get_value("Keymapping", "Action64", 0)) == keys.active.normal.values[64]
			and keys.active.normal.values[64] != 100, "Action64 saved to private profile")
	await key(KEY_V)
	check(not chat.visible and events.size() == count, "Former V chord is inactive")
	await key(KEY_G)
	if not check(chat.visible and events.size() == count + 1 and events.back().operation == "open", "New G chord opens chooser"):
		return false
	var prior: Dictionary = chat.lease.ticket.duplicate(true)
	count = events.size()
	ui.set_gameplay_visible(false)
	await key(KEY_G)
	check(not chat.visible and chat.lease.ticket.is_empty() and not keys.blocked()
			and events.size() == count, "Retirement silently releases chooser and blocks reopen")
	desktop.generation += 1
	ui.generation = desktop.generation
	ui.set_gameplay_visible(true)
	await key(KEY_G)
	check(chat.visible and events.size() == count + 1 and events.back().generation == desktop.generation
			and not ui.modal_order.retire(prior) and chat.lease.admits(), "New admission rejects prior ticket and uses fresh generation")
	await key(KEY_ESCAPE)
	check(not chat.visible and not keys.blocked() and events.size() == count + 2
			and events.back().operation == "dismiss" and witness.movement == 0
			and events.all(func(e): return e.kind == "native-panel" and e.actorId == 42 and e.areaId == 77),
			"Final dismiss releases input with only scoped requests")
	return true

func run() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=", true, 1)
		if pair.size() == 2: args[pair[0]] = pair[1]
	if not args.has_all(["report", "install"]) or FileAccess.file_exists(args.report) \
			or FileAccess.file_exists(args.report + ".layout.cfg") or DirAccess.dir_exists_absolute(args.report + ".cache"):
		quit(2)
		return
	var catalog := Catalog.new()
	surface.size = Vector2i(1100, 800)
	surface.disable_3d = true
	surface.gui_disable_input = false
	surface.handle_input_locally = true
	surface.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(surface)
	surface.notify_mouse_entered()
	if check(catalog.mount_install(args.install), "Installed data mounted"):
		var ui := Gameplay.new()
		surface.add_child(ui)
		ui.configure(catalog, args.install, args.report + ".cache", args.report + ".layout.cfg")
		ui.key_bindings.install(Table.new().parse(catalog.read_resource("keymap", 2017).get_string_from_ascii()), ui.text.base.language)
		var completed: Variant = await exercise(ui)
		check(completed == true, "Chooser sequence reached final dismissal")
		ui.close()
	surface.free()
	await process_frame
	var file := FileAccess.open(args.report, FileAccess.WRITE)
	if file == null:
		quit(2)
		return
	file.store_string(JSON.stringify({"success":failures.is_empty(), "checks":checks, "failures":failures,
			"requests":events, "suspensions":suspensions}, "  "))
	file.close()
	print("Independent Quick Chat ", checks.size() - failures.size(), "/", checks.size())
	quit(0 if failures.is_empty() else 1)
