extends RefCounted

const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")

static func write(install: String, path: String, speech: Dictionary) -> bool:
	var ui := Gameplay.new()
	ui.chat = Chat.new()
	ui.add_child(ui.chat)
	ui.chat.setup(ui)
	var ok := _receive(ui, install, speech)
	if ok:
		var lines := []
		for pending in ui.chat._pending:
			var line: Dictionary = pending.duplicate()
			line.raw = Marshalls.raw_to_base64(pending.raw)
			lines.append(line)
		var out := FileAccess.open(path + ".lines", FileAccess.WRITE)
		out.store_string(JSON.stringify(lines))
		out.close()
		ui.chat._pending.clear()
		ok = _delayed(ui, path, speech)
	ui.free()
	return ok

static func _delayed(ui, path: String, speech: Dictionary) -> bool:
	var message: Dictionary = speech.delayed
	var id := int(message.objectId)
	var event: Dictionary = message.nativeTextEvent
	ui.generation = int(event.generation)
	ui.area_id = int(event.areaId)
	ui.native_connection_query = func(): return int(event.connection)
	ui.desktop = Gameplay.Desktop.new()
	ui.add_child(ui.desktop)
	ui.text.objects[id] = speech.actor
	var receipt: Dictionary = ui.capture_speech_text(message)
	ui.desktop.state.players = [[7, {"objectId":id, "name":"Replacement"}]]
	var row: Dictionary = ui.collect_speech_row(message, receipt)
	if row.get("reply",{}).get("player_account") != "Peer": return false
	ui.publish_speech_row(row)
	var pending: Dictionary = ui.chat._pending[0].duplicate()
	if pending.player != 7 or pending.account != "Peer" or pending.portrait.is_empty(): return false
	pending.raw = Marshalls.raw_to_base64(pending.raw)
	var out := FileAccess.open(path + ".speaker", FileAccess.WRITE)
	out.store_string(JSON.stringify(pending))
	out.close()
	ui.generation += 1
	if ui.capture_speech_text(message).reply.player_id != Chat.Reply.NO_PLAYER: return false
	return true

static func _receive(ui, install: String, speech: Dictionary) -> bool:
	var catalog := Catalog.new()
	if not catalog.mount_install(install): return false
	var table := Table.new()
	ui.text.publish_table("portraits", table.parse(catalog.read_resource("portraits", 2017).get_string_from_ascii()))
	if not table.failure.is_empty() or not ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")):
		return false
	var female := install.path_join("lang/en/data/dialogf.tlk")
	var absent := not FileAccess.file_exists(female)
	if not absent and not ui.text.female.open_file(female): return false
	if not ui.text.publish_native_family(false, absent): return false
	for message in speech.messages:
		ui.text.objects[int(message.objectId)] = speech.actor
		var row: Dictionary = ui.collect_speech_row(message, ui.capture_speech_text(message))
		if row.get("cx_body") != "Monks".to_ascii_buffer() or not str(row.get("cx_header", "")).begins_with("Merchant: "):
			push_error("Missing installed speaker or speech body")
			return false
		ui.publish_speech_row(row)
	var lines: Array = ui.chat._pending
	return lines.size() == 2 and lines[0].mask == 1 and lines[0].minor == 8 and lines[1].mask == 8 \
			and lines[1].minor == 10 and lines[0].raw != lines[1].raw and not lines[0].portrait.is_empty() \
			and lines[0].portrait == lines[1].portrait and lines[0].player == Chat.Reply.NO_PLAYER \
			and lines[1].player == Chat.Reply.NO_PLAYER