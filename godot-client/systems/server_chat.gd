extends RefCounted

# Client log formatting shared by CX chat and the emote log.
const LOG_WEEKDAYS := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
const LOG_MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
static func log_chat_window_row(row: Dictionary) -> void:
	# Stock AppendToMsgBuffer logs once per insertion before pane filtering.
	# The stored rich text already separates the color codes from the body.
	var body: Dictionary = row.get("rich", {})
	var line := str(body.get("text", row.get("text", "")))
	var name: Dictionary = row.get("name", {})
	var speaker := str(name.get("text", ""))
	if not speaker.is_empty() or (row.get("nativeNameResolved", false) and not row.get("system", false)):
		line=speaker+": "+line
	print("[CHAT WINDOW TEXT] [%s] %s" % [log_timestamp(),line])

static func log_timestamp() -> String:
	var local := Time.get_datetime_dict_from_system()
	return "%s %s %2d %02d:%02d:%02d" % [LOG_WEEKDAYS[local.weekday], LOG_MONTHS[local.month-1],
		local.day, local.hour, local.minute, local.second]
