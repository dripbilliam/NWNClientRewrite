extends SceneTree
# Only the offline ChatSendCheck emits this fixture. Exercise the same desktop
# request path as live chat with the installed player's admitted area and ID.
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var players: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var events: Array = JSON.parse_string(FileAccess.get_file_as_string(path + ".sends"))
	var ui := Gameplay.new()
	ui.desktop = Gameplay.Desktop.new()
	ui.add_child(ui.desktop)
	ui.chat = Chat.new()
	ui.add_child(ui.chat)
	ui.chat.setup(ui)
	var install := OS.get_cmdline_user_args()[1]
	var female := install.path_join("lang/en/data/dialogf.tlk")
	var absent := not FileAccess.file_exists(female)
	if not ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")) \
			or (not absent and not ui.text.female.open_file(female)) or not ui.text.publish_native_family(false, absent):
		push_error("Missing installed talk table for command feedback")
		quit(1)
		return
	ui.generation = 1
	ui.chat.generation = ui.generation
	ui.feedback.text = ui.text
	ui.alloy_plates = preload("res://tools/alloy/cx_nameplates.gd").new()
	ui.alloy_plates.setup(ui)
	ui.feedback.combat_text = ui.alloy_plates.combat_feedback
	var installed: String = ui.text.raw({"strRef":61899})
	var commands := []
	ui.desktop.request.connect(func(message: Dictionary): commands.append(message))
	for player in players:
		if not player.has("chatSpeech"): continue
		var inventory: Dictionary = player.trade.inventory
		ui.desktop.actor_id = int(inventory.player)
		ui.desktop.area_id = int(inventory.areaId)
		ui.desktop.generation = 1
		ui.desktop.objects[ui.desktop.actor_id] = {"id":ui.desktop.actor_id, "objectType":5}
		# An ID has changed owner since the editor submitted its request.
		ui.desktop.state.players = [[23, {"name":"Replacement"}]]
	for row in events:
		row[1] = int(row[1])
		row[2] = int(row[2])
		if not ui.chat._outgoing(row).is_empty():
			quit(1)
			return
	if commands.size() != 41 or ui.chat.keyboard or not _feedback(ui, 0, installed):
		push_error("Missing outgoing chat requests or stuck keyboard")
		quit(1)
		return
	var out := FileAccess.open(path + ".commands", FileAccess.WRITE)
	out.store_string(JSON.stringify(commands))
	out.close()
	var count := commands.size()
	commands.clear()
	var parties: Array = JSON.parse_string(FileAccess.get_file_as_string(path + ".party"))
	ui.desktop.state.players = [[0, {"name":"Changed"}], [7, {"name":"Reused"}]]
	var replacement := "Local response €"
	ui.receive({"kind":"tlk-overrides", "entries":[{"strRef":61899, "text":replacement}]}, ui.generation)
	for row in parties:
		row[1] = int(row[1])
		row[2] = int(row[2])
		if not ui.chat._outgoing(row).is_empty():
			quit(1)
			return
	if commands.size() != 19 or ui.chat.keyboard or not _feedback(ui, 3, replacement):
		push_error("Missing outgoing party requests or stuck keyboard")
		quit(1)
		return
	out = FileAccess.open(path + ".party-commands", FileAccess.WRITE)
	out.store_string(JSON.stringify(commands))
	out.close()
	var party_count := commands.size()
	commands.clear()
	var clicks: Array = JSON.parse_string(FileAccess.get_file_as_string(path + ".roster.clicks"))
	for row in clicks:
		row[1] = int(row[1])
		row[2] = int(row[2])
		if not ui.chat._outgoing(row).is_empty():
			quit(1)
			return
	if commands.size() != 5 or ui.chat.keyboard or commands[0].panel != "chat-reply":
		push_error("Unexpected CX portrait request order or stuck keyboard")
		quit(1)
		return
	out = FileAccess.open(path + ".click-commands", FileAccess.WRITE)
	out.store_string(JSON.stringify(commands))
	out.close()
	var lines := []
	for index in [0, 3]:
		var line: Dictionary = ui.chat._pending[index].duplicate()
		line.raw = Marshalls.raw_to_base64(line.raw)
		lines.append(line)
	ui.receive({"kind":"tlk-overrides", "entries":[{"strRef":61899, "text":""}]}, ui.generation)
	var miss: Array = parties.filter(func(item): return item[0] == "feedback")[0]
	if ui.text.raw({"strRef":61899}) != installed:
		push_error("Clearing a temporary feedback override did not restore the installed string")
		quit(1)
		return
	ui.chat.retire()
	if ui.chat._outgoing(miss).is_empty() or ui.chat._pending.size() != 6 or commands.size() != 5:
		push_error("A retired local message reached chat or the session")
		quit(1)
		return
	out = FileAccess.open(path + ".feedback", FileAccess.WRITE)
	out.store_string(JSON.stringify(lines))
	out.close()
	ui.free()
	print("CX chat desktop requests=", count, " party=", party_count, " feedback=6 stale=refused reply=1 focus=4")
	quit(0)

func _feedback(ui, start: int, text: String) -> bool:
	if text.is_empty() or ui.chat._pending.size() != start + 3: return false
	var line: String = ui.feedback.color([255, 255, 1]) + text + "</c>"
	var encoded := Chat.Codec.encode(line, 0, true, true)
	if not encoded.ready: return false
	for i in range(start, start + 3):
		var row: Dictionary = ui.chat._pending[i]
		if row.mask != 128 or row.minor != -1 or row.player != Chat.Reply.NO_PLAYER \
				or row.portrait != "" or row.notice_epoch != ui.generation or row.raw != encoded.bytes:
			return false
	return true