extends RefCounted

const SKILL_SEARCH := 14
const SKILL_OPEN_LOCK := 9
const REQUIRED_CHECKS := 25
const MIN_SKILL := 107

const OCCUPIED_PROMPT := "This quarter is currently occupied. To leave a message for the owner, use a message object on the door."
const ACTION_LABELS := {
	"leave": "leave",
	"knock on door": "knock",
	"pick lock": "pick",
	"bash door": "bash",
	"disable trap": "disable_trap",
}
const REQUIRED_ACTIONS := ["leave", "knock", "pick", "bash"]

static func match_actions(rich: Dictionary, replies: Array) -> Dictionary:
	var prompt: Variant = rich.get("text")
	if not prompt is String or prompt.strip_edges() != OCCUPIED_PROMPT:
		return {}
	if replies.size() < REQUIRED_ACTIONS.size() or replies.size() > ACTION_LABELS.size():
		return {}
	var actions: Dictionary = {}
	var ids: Dictionary = {}
	for reply in replies:
		if not reply is Dictionary or not reply.get("rich") is Dictionary:
			return {}
		var label: Variant = reply.rich.get("text")
		if not label is String:
			return {}
		var action: String = ACTION_LABELS.get(_normalize_label(label), "")
		var reply_id: Variant = reply.get("id")
		if action.is_empty() or actions.has(action) or not _valid_reply_id(reply_id):
			return {}
		var id := int(reply_id)
		if ids.has(id):
			return {}
		actions[action] = id
		ids[id] = true
	for action in REQUIRED_ACTIONS:
		if not actions.has(action):
			return {}
	return actions

static func entry_allowed(action: String, search: int, open_lock: int, checks: int, trap_present: bool,
		block_pick: bool, block_bash: bool, disarmed: bool = false) -> bool:
	if action != "pick" and action != "bash":
		return true
	if trap_present or (not disarmed and checks < REQUIRED_CHECKS) or search < MIN_SKILL:
		return false
	if action == "pick":
		return not block_pick and open_lock >= MIN_SKILL
	return not block_bash

static func _normalize_label(label: String) -> String:
	var text := label.strip_edges()
	if text.begins_with("[") and text.ends_with("]"):
		text = text.substr(1, text.length() - 2).strip_edges()
	return text.to_lower()

static func _valid_reply_id(value: Variant) -> bool:
	if value is int:
		return value >= 0 and value < 0xffffffff
	if value is float:
		return is_finite(value) and value >= 0.0 and value < 4294967295.0 and value == floor(value)
	return false
