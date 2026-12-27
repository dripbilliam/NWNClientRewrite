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
	if commands.size() != 41 or ui.chat.keyboard:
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
	for row in parties:
		row[1] = int(row[1])
		row[2] = int(row[2])
		if not ui.chat._outgoing(row).is_empty():
			quit(1)
			return
	if commands.size() != 19 or ui.chat.keyboard:
		push_error("Missing outgoing party requests or stuck keyboard")
		quit(1)
		return
	out = FileAccess.open(path + ".party-commands", FileAccess.WRITE)
	out.store_string(JSON.stringify(commands))
	out.close()
	ui.free()
	print("CX chat desktop requests=", count, " party=", commands.size())
	quit(0)