extends RefCounted
## Only connection facts and delivery receipts. CX owns the conversation,
## including hit testing, availability, continue, abort and local termination.
signal page_received(serial: int, labels: Array)
const BACKEND := &"NwnAlloy"
var _messages: Array[Dictionary] = []
var _serial := 0

func retire() -> void:
	_messages.clear()
	_serial = 0

func entry(ui, message: Dictionary, body: String) -> void:
	var speaker := int(message.speakerId)
	var object: Dictionary = ui.text.objects.get(speaker, {})
	var portrait: String = ui.desktop.rules.portrait(object, 3) if not object.is_empty() else ""
	if not portrait.is_empty(): portrait = ui.desktop.art.portrait_resource(portrait)
	_messages.append({"kind":"dialog-entry", "serial":ui.conversation.serial, "owner":int(message.ownerId),
		"speaker":speaker, "name":ui.text.name(null, speaker), "portrait":portrait, "body":body})

func replies(panel, message: Dictionary, labels: Array) -> void:
	_messages.append({"kind":"dialog-replies", "serial":panel.serial, "page":int(message.entryId),
		"ids":message.replies.map(func(row): return int(row.id)), "labels":labels,
		"old":int(message.secondCount), "more":int(message.end)})
	page_received.emit(panel.serial, labels)

func rejected(panel) -> void:
	_messages.append({"kind":"dialog-error", "serial":panel.serial, "page":panel.entry_id})

func end() -> void:
	_messages.append({"kind":"dialog-close"})

func sync(chat) -> String:
	# The network can deliver the first node before the area catalog exists.
	for item in _messages:
		var problem: String
		match item.kind:
			"dialog-entry":
				problem = ClassDB.class_call_static(BACKEND, &"cx_dialog_entry", chat.generation, chat.view,
						item.serial, item.owner, item.speaker, item.body, item.name, item.portrait)
				_serial = item.serial
			"dialog-replies":
				problem = ClassDB.class_call_static(BACKEND, &"cx_dialog_replies", chat.generation, chat.view,
						item.serial, item.page, item.old, item.more, item.ids, item.labels)
				_serial = item.serial
			"dialog-error":
				problem = ClassDB.class_call_static(BACKEND, &"cx_dialog_reject", chat.generation, chat.view,
						item.serial, item.page)
			"dialog-close":
				problem = ClassDB.class_call_static(BACKEND, &"cx_dialog_close", chat.generation, chat.view)
				_serial = 0
		if not problem.is_empty(): return problem
	_messages.clear()
	return ""

func waiting(ui) -> bool:
	var panel = ui.conversation
	return panel.entry_id < 0 or _serial != panel.serial or ui.dialogue_change_queued() \
			or (panel.pending and panel.custom_panel_active())

func receive(chat) -> String:
	if _serial == 0: return ""
	var event: Variant = ClassDB.class_call_static(BACKEND, &"cx_dialog_event", chat.generation, chat.view)
	if not event is Array: return str(event)
	if event.is_empty(): return ""
	if event.size() != 6: return "Incomplete CX conversation action"
	var ui = chat.ui
	var panel = ui.conversation
	if event[0] != panel.serial or not panel.opened or panel.actor_id != ui.controlled_id \
			or panel.owner_id != event[1] or panel.entry_id != event[2] or ui.dialogue_change_queued():
		return ""
	if event[5]:
		panel.reset()
		_serial = 0
	elif not panel.receive_cx(event[1], event[2], event[3], bool(event[4])):
		return ClassDB.class_call_static(BACKEND, &"cx_dialog_reject", chat.generation, chat.view, event[0], event[2])
	return ""
