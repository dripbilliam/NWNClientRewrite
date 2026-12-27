extends SceneTree

const Roster = preload("res://tools/alloy/chat_roster_check.gd")
const Ingest = preload("res://tools/alloy/chat_ingest_check.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var inputs: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var readings := []
	var received := false
	for player in inputs:
		if player.has("chatSpeech"):
			received = Ingest.write(OS.get_cmdline_user_args()[1], path, player.chatSpeech) and Roster.write(path, player.chatRoster)
		for snapshot in player.get("chatClock", []):
			var clock := Chat.module_clock(Gameplay.desktop_world_header(snapshot))
			if clock.x != int(snapshot.time.hour) or clock.y != int(snapshot.module.minutesPerHour):
				quit(1)
				return
			readings.append([clock.x, clock.y])
	if not received or readings.size() != 3 or readings[1][0] != 23 or readings[2][0] != 0 \
			or Chat.module_clock(Gameplay.desktop_world_header({})) != Vector2i(-1, 0):
		quit(1)
		return
	var out := FileAccess.open(path + ".clock", FileAccess.WRITE)
	out.store_string(JSON.stringify(readings))
	out.close()
	print("CX chat module readings ", readings)
	quit(0)