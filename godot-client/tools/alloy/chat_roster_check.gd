extends RefCounted
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")

static func write(path: String, updates: Array) -> bool:
	var ui := Gameplay.new()
	ui.chat = Chat.new()
	ui.add_child(ui.chat)
	ui.chat.setup(ui)
	var records := []
	for update in updates:
		var players: Array = Gameplay.desktop_world_header(update).players
		var fields: Array = ui.chat.roster_inputs(players)
		if fields.size() != 5:
			ui.free()
			return false
		records.append({"local":Chat.Reply.for_speaker(players, int(update.controlledId)),
				"players":Array(fields[0]), "characters":fields[1], "accounts":fields[2],
				"creatures":Array(fields[3]), "party":Array(fields[4])})
	ui.free()
	if records.size() != 7 or records[0].creatures == records[1].creatures or records[1].creatures == records[2].creatures:
		return false
	var out := FileAccess.open(path + ".roster", FileAccess.WRITE)
	out.store_string(JSON.stringify(records))
	out.close()
	print("CX roster input snapshots=", records.size())
	return true