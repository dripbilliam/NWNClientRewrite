extends RefCounted

const Categories = preload("res://systems/native_data/chat_categories.gd")
const Reply = preload("res://systems/native_data/chat_reply.gd")
const Prompt = preload("res://systems/native_data/chat_prompt.gd")
const TABS = [
	["all", "All", 0, 0], ["talk", "Talk", 1, 1], ["whisper", "Whisper", 8, 3],
	["shout", "Shout", 4, 2], ["party", "Party", 0x40, 6], ["tells", "Tells", 2, 4],
	["combat", "Combat", Categories.COMBAT, -1], ["server", "Server", Categories.SERVER | Categories.NOTICE, -1],
	["dm", "DM", 0x400, 14],
]
const PIN_PREFIX = "account:"
const MAX_PINS = 20
const MAX_SNIPPETS = 30
const MAX_SENT = 100

var storage := ""
var section := ""
var routing := 0
var notify := false
var retain_sent := false
var pins: Dictionary = {}
var snippets: Array[String] = []
var sent: Array[Dictionary] = []
var drafts: Dictionary = {}
var active := "all"

func load_profile(path: String, profile: String) -> void:
	if profile.is_empty():
		return
	storage = path.get_basename() + ".chat-enhancements.cfg" if not path.is_empty() else ""
	section = "chat-" + profile.sha256_text()
	var file := ConfigFile.new()
	if storage.is_empty() or file.load(storage) != OK:
		return
	var route: Variant = file.get_value(section, "routing", 0)
	routing = clampi(route, 0, 2) if route is int else 0
	notify = file.get_value(section, "notify", false) == true
	retain_sent = file.get_value(section, "retain_sent", false) == true
	var saved_pins: Variant = file.get_value(section, "pins", {})
	if saved_pins is Dictionary:
		for account in saved_pins:
			if not account is String or not saved_pins[account] is String:
				continue
			if pins.size() == MAX_PINS:
				break
			if not account.is_empty():
				pins[account] = saved_pins[account]
	var saved_snippets: Variant = file.get_value(section, "snippets", [])
	if saved_snippets is Array:
		for value in saved_snippets.slice(0, MAX_SNIPPETS):
			if value is String and not value.is_empty():
				snippets.append(single_line(value))
	var saved_sent: Variant = file.get_value(section, "sent", [])
	if retain_sent and saved_sent is Array:
		for row in saved_sent.slice(-MAX_SENT):
			if row is Dictionary and row.get("text") is String and row.get("tab") is String:
				sent.append(row)
	var saved_drafts: Variant = file.get_value(section, "drafts", {})
	if saved_drafts is Dictionary:
		for tab in saved_drafts:
			var draft: Variant = saved_drafts[tab]
			if tab is String and has_tab(tab) and draft is Dictionary and draft.get("text") is String and draft.get("caret") is int:
				drafts[tab] = draft
	var last: Variant = file.get_value(section, "active", "all")
	if last is String and has_tab(last):
		active = last

func save_profile() -> bool:
	if storage.is_empty() or section.is_empty():
		return true
	var file := ConfigFile.new()
	if file.load(storage) not in [OK, ERR_FILE_NOT_FOUND]:
		return false
	for key in ["routing", "notify", "retain_sent", "pins", "snippets", "sent", "drafts", "active"]:
		file.set_value(section, key, get(key))
	var target := ProjectSettings.globalize_path(storage)
	var staging := target + ".%d.tmp" % OS.get_process_id()
	var error := file.save(staging)
	if error == OK:
		error = DirAccess.rename_absolute(staging, target)
	if error != OK and FileAccess.file_exists(staging):
		DirAccess.remove_absolute(staging)
	return error == OK

static func single_line(value: String) -> String:
	return value.replace("\r", " ").replace("\n", " ")

static func channel_tab(tab: String) -> Array:
	for row in TABS:
		if row[0] == tab:
			return row
	return []

func has_tab(tab: String) -> bool:
	return not channel_tab(tab).is_empty() or (tab.begins_with(PIN_PREFIX) and pins.has(tab.trim_prefix(PIN_PREFIX)))

func tabs() -> Array:
	var rows := TABS.duplicate()
	for account in pins:
		rows.append([PIN_PREFIX + account, pins[account], 2, 4])
	return rows

func add_pin(account: String, label: String) -> bool:
	if account.is_empty() or pins.has(account) or pins.size() >= MAX_PINS:
		return false
	pins[account] = label
	return true

func remove_pin(account: String) -> void:
	if not pins.erase(account):
		return
	var tab := PIN_PREFIX + account
	drafts.erase(tab)
	if active == tab:
		active = "tells"

static func tell_account(row: Dictionary) -> String:
	# A name in markup or body text never identifies a peer.
	if int(row.get("channel", 0)) not in [4, 20]:
		return ""
	return str(row.get("reply", {}).get("player_account", ""))

func accepts(tab: String, row: Dictionary) -> bool:
	var bits := Categories.bits(row)
	var is_tell := (bits & 2) != 0 or int(row.get("channel", 0)) == 20
	var account := tell_account(row) if is_tell else ""
	var pinned := not account.is_empty() and pins.has(account)
	if tab.begins_with(PIN_PREFIX):
		return is_tell and pinned and tab == PIN_PREFIX + account
	if tab == "all":
		return not is_tell or routing == 0 or (routing == 2 and not pinned)
	if tab == "tells":
		return is_tell and (routing != 2 or not pinned)
	var channel := int(row.get("channel", 0))
	if tab == "dm" and channel in [14, 30]:
		return true
	if tab == "shout" and channel in [14, 30]:
		return false
	var definition := channel_tab(tab)
	return not definition.is_empty() and (bits & int(definition[2])) != 0

func compose(value: String, mode: int, players: Array, text) -> Dictionary:
	var line := value.strip_edges()
	if line.is_empty():
		return {}
	if value.begins_with("/") or value.begins_with("##") or active == "all":
		return Prompt.dispatch(value, mode, players, text)
	if active.begins_with(PIN_PREFIX):
		var account := active.trim_prefix(PIN_PREFIX)
		var id := Reply.account_id(players, account)
		if id < 0 or id == Reply.NO_PLAYER or id == 0xffffffff:
			return {"error": "That player is no longer available for tells."}
		return {"kind": "chat", "channel": 4, "playerId": id, "playerAccount": account, "text": single_line(value)}
	var definition := channel_tab(active)
	var channel := int(definition[3]) if not definition.is_empty() else -1
	if channel == 4:
		return {"error": "Select a pinned player or use /t or /tp to choose a recipient."}
	if channel < 0:
		return {"error": "Choose a chat channel or use a chat command."}
	return {"kind": "chat", "channel": channel, "text": single_line(value)}

func remember(value: String) -> bool:
	if not retain_sent:
		return false
	var item := {"tab": active, "text": value}
	if not sent.is_empty() and sent.back() == item:
		return false
	sent.append(item)
	if sent.size() > MAX_SENT:
		sent.pop_front()
	return true

static func roster(players: Array, text) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for pair in players:
		if not pair is Array or pair.size() != 2 or not pair[1] is Dictionary:
			continue
		var account := str(pair[1].get("name", ""))
		if account.is_empty():
			continue
		var character := Reply.character_name(pair[1], text)
		rows.append({"account": account, "character": character, "label": character if not character.is_empty() else account})
	rows.sort_custom(func(a, b): return a.label.naturalnocasecmp_to(b.label) < 0)
	return rows

static func name_completion(value: String, players: Array, text) -> Dictionary:
	if not value.begins_with("/"):
		return {}
	var space := value.find(" ")
	var command := value.left(space).to_lower() if space >= 0 else value.to_lower()
	if command not in ["/t", "/tell", "/tp", "/tellplayer", "/invite"]:
		return {}
	var prefix := value.substr(space + 1) if space >= 0 else ""
	if prefix.count('"') > 1 or (command != "/invite" and not prefix.begins_with('"') and prefix.contains(" ")):
		return {}
	var names: Array[String] = []
	var unquoted := prefix.trim_prefix('"').to_lower()
	for player in roster(players, text):
		var name: String = player.account if command in ["/tp", "/tellplayer"] else player.character
		if not name.is_empty() and not name.contains('"') and name.to_lower().begins_with(unquoted) and not name in names:
			names.append(name)
	return {"command": command, "names": names} if not names.is_empty() else {}
