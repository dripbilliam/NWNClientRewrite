extends Node
## Quick Chat's gameplay owner. Category indices are the installed GFF child
## indices, including children whose language entry is missing.
signal request(message: Dictionary)
signal page_changed
signal dismissed

const Lease = preload("res://systems/native_data/modal_lease.gd")
var lease = Lease.new()
var ui
var visible := false
var categories: Array = []
var page: Array = []
var page_revision := 0
var source_job := -1

func configure(gameplay, panel: Control = null, canvas: CanvasLayer = null) -> void:
	ui = gameplay
	if panel != null:
		lease.configure(panel, ui.modal_order, ui.modal_surfaces, canvas)
		lease.bind_input(panel)
	else:
		lease.configure(self, ui.modal_order)
	set_process_input(false)
	ui.assets.completed.connect(prepared)
	source_job = ui.assets.request("quickchat", 2037, "gff", {"immutable_source":true})
	if source_job < 0: _source_error(ui.assets.failure)

func _source_error(reason: String) -> void:
	var message := "QUICKCHAT.gff: " + reason
	ui.stats.errors.append(message)
	push_error(message)

func prepared(id: int, result: Dictionary) -> void:
	if id != source_job: return
	source_job = -1
	if not result.error.is_empty():
		_source_error(result.error)
		return
	var rows: Variant = result.value.root.get("CategoryList") if result.value.get("type") == "GFF " else null
	if not rows is Array or rows.is_empty():
		_source_error("Missing CategoryList")
		return
	categories = rows

func open(scope: Array) -> void:
	if ui.alloy_party and (not is_instance_valid(ui.chat) or not ui.chat.active()): return
	if categories.is_empty() or visible or ui.key_bindings.blocked() or scope.is_empty() or scope != ui.desktop.quick_chat_scope(): return
	lease.activate(scope, "other", func(_ticket): dismiss())
	if not lease.admits() or scope != ui.desktop.quick_chat_scope():
		lease.retire()
		return
	visible = true
	ui.key_bindings.set_gameplay_shortcuts_suspended(true)
	present(categories)
	set_process_input(true)
	notify(scope, "open")

func present(rows: Array) -> void:
	page = rows
	page_revision += 1
	if ui.alloy_party:
		ui.chat.voice_page(page_revision, page)
	else:
		page_changed.emit()

func _current() -> bool:
	if not visible or not lease.admits(): return false
	if lease.ticket.scope != ui.desktop.quick_chat_scope():
		dismiss()
		return false
	return true

func select_row(index: int, revision: int) -> void:
	if revision != page_revision or not _current() or index < 0 or index >= page.size(): return
	var scope: Array = lease.ticket.scope
	var row: Dictionary = page[index]
	var hotkey := int(row.get("Hotkey", 0))
	var children: Array = row.get("CategoryList", [])
	if not children.is_empty():
		notify(scope, "select", hotkey)
		if revision == page_revision and _current(): present(children)
		return
	var sounds: Array = row.get("ActionList", [])
	var sound := -1
	if not sounds.is_empty():
		var selected: Dictionary = sounds[0 if sounds.size() == 1 else randi() % sounds.size()]
		sound = int(selected.get("SoundID", -1))
	dismiss()
	notify(scope, "select", hotkey, sound)

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or not _current(): return
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return
	if ui.alloy_party and not ui.presentation_enabled and event.keycode != KEY_ESCAPE: return
	var key: int = event.unicode
	if key == 0 and event.keycode > 0 and event.keycode < 128: key = event.keycode
	if event.keycode != KEY_ESCAPE and (key < 32 or key > 255): return
	get_viewport().set_input_as_handled()
	if key >= 97 and key <= 122: key -= 32
	if event.keycode != KEY_ESCAPE:
		for index in page.size():
			var row: Variant = page[index]
			if row is Dictionary and int(row.get("Hotkey", 0)) == key:
				select_row(index, page_revision)
				return
	cancel()

func cancel() -> void:
	if not _current(): return
	var scope: Array = lease.ticket.scope
	dismiss()
	notify(scope, "dismiss")

func notify(scope: Array, operation: String, hotkey: int = 0, sound: int = -1) -> void:
	if scope != ui.desktop.quick_chat_scope(): return
	var message := {"kind":"native-panel", "panel":"quick-chat-menu", "operation":operation, "selection":hotkey, "open":operation!="dismiss"}
	if sound >= 0 and sound <= 65535: message.quickChat = sound
	request.emit(message)

func dismiss() -> void:
	if not visible: return
	visible = false
	set_process_input(false)
	page = []
	page_revision += 1
	if ui.alloy_party:
		if is_instance_valid(ui.chat): ui.chat.voice_page(page_revision, page)
	else:
		dismissed.emit()
	lease.retire()
	if is_instance_valid(ui.key_bindings): ui.key_bindings.set_gameplay_shortcuts_suspended(false)

func close() -> void:
	dismiss()
	lease.close()
	if is_instance_valid(ui.assets) and ui.assets.completed.is_connected(prepared): ui.assets.completed.disconnect(prepared)
	source_job = -1
