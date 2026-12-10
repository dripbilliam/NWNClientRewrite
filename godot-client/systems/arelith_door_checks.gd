extends RefCounted

const Policy = preload("res://systems/native_data/arelith_door_policy.gd")
const SKILL_TTL_MS := 15000
const REQUEST_INTERVAL_MS := 3000
const DOOR_REQUEST_TTL_MS := 12000
const DISARM_RESULT_TTL_MS := 20000

var conversation
var scope_query: Callable
var door_query: Callable
var reopen: Callable
var request_skills: Callable
var skill_scope: Array = []
var skills: Dictionary = {}
var last_skill_request := -REQUEST_INTERVAL_MS
var candidate: Array = []
var door: Array = []
var scope: Array = []
var actions: Dictionary = {}
var checks := 0
var observed_checks := 0
var closed_check: Dictionary = {}
var pending_disarm: Dictionary = {}
var disarmed_door: Dictionary = {}
var last_entry_id := -1
var overridden := false
var leave_available := false
var leaving := false
var qualified_leave := false
var repeat_requested := false
var recent_door_request: Dictionary = {}

func configure(view, current_scope: Callable, resolve_door: Callable, reopen_door: Callable,
		refresh_skills: Callable) -> void:
	conversation = view
	scope_query = current_scope
	door_query = resolve_door
	reopen = reopen_door
	request_skills = refresh_skills
	view.door_check_again_requested.connect(check_again)
	view.door_override_requested.connect(toggle_override)
	view.request.connect(reply_requested)
	view.door_reply_allowed = allow_reply

func deactivate() -> void:
	clear_prompt()
	recent_door_request = {}
	door = []
	scope = []
	skill_scope = []
	skills.clear()
	checks = 0
	observed_checks = 0
	closed_check = {}
	pending_disarm = {}
	disarmed_door = {}
	last_skill_request = -REQUEST_INTERVAL_MS
	refresh_display()

func clear_prompt() -> void:
	candidate = []
	actions = {}
	last_entry_id = -1
	overridden = false
	leave_available = false
	leaving = false
	qualified_leave = false
	repeat_requested = false

func observe_door_open(id: int) -> void:
	if not scope_query.is_valid():
		return
	var current: Dictionary = scope_query.call()
	if current.is_empty():
		return
	var target: Array = door_query.call(id)
	if not target.is_empty():
		recent_door_request = {"key": current.key, "target": target, "at": Time.get_ticks_msec()}

func entry(message: Dictionary) -> void:
	clear_prompt()
	var previous := recent_door_request
	recent_door_request = {}
	if not scope_query.is_valid():
		return
	var current: Dictionary = scope_query.call()
	if current.is_empty():
		return
	for field in ["ownerId", "speakerId"]:
		var target := int(message.get(field, -1))
		candidate = door_query.call(target)
		if not candidate.is_empty():
			return
	# Scripted conversations can use a helper speaker. Keep the actual door
	# interaction only while its identity and the following prompt both match.
	if previous.get("key", []) == current.key and Time.get_ticks_msec() - int(previous.at) <= DOOR_REQUEST_TTL_MS \
			and door_query.call(previous.target[0]) == previous.target:
		candidate = previous.target

func presented_replies(rich: Dictionary, replies: Array, entry_id: int) -> Dictionary:
	if candidate.is_empty():
		closed_check = {}
		return {}
	var current: Dictionary = scope_query.call()
	var same_target: bool = not current.is_empty() and door_query.call(candidate[0]) == candidate
	var matched: Dictionary = Policy.match_actions(rich, replies) if same_target else {}
	if matched.is_empty():
		closed_check = {}
		clear_prompt()
		return {}
	var new_prompt := actions.is_empty()
	# Only the next complete prompt after a server-confirmed close can credit
	# a cycle. A reply refresh or an extra receipt cannot credit it twice.
	if scope != current.key or door != candidate:
		scope = current.key
		door = candidate.duplicate()
		checks = 0
		observed_checks = 0
	elif closed_check.get("scope") == scope and closed_check.get("door") == door:
		observed_checks = mini(observed_checks + 1, 999999)
		if closed_check.qualified:
			checks = mini(checks + 1, Policy.REQUIRED_CHECKS)
	closed_check = {}
	if matched.has("disable_trap"):
		if new_prompt and disarmed_door.get("key") == scope and disarmed_door.get("target") == door:
			disarmed_door = {}
		checks = 0
		observed_checks = 0
		overridden = false
	if last_entry_id != entry_id or actions != matched:
		overridden = false
	last_entry_id = entry_id
	actions = matched
	leave_available = replies.any(func(row: Dictionary): return row.id == actions.leave and row.available)
	leaving = false
	qualified_leave = false
	repeat_requested = false
	if new_prompt:
		maybe_request_skills(current, true)
	return presentation(current)

func observe_skills(key: Array, rows: Array) -> void:
	if not scope_query.is_valid():
		return
	var current: Dictionary = scope_query.call()
	if current.is_empty() or current.key != key:
		return
	if skill_scope != key:
		skill_scope = key.duplicate()
		skills.clear()
	var now := Time.get_ticks_msec()
	for row: Variant in rows:
		if not row is Dictionary:
			continue
		var id := int(row.get("index", -1))
		if id not in [Policy.SKILL_SEARCH, Policy.SKILL_OPEN_LOCK]:
			continue
		var age: Variant = row.get("ageMs", 0)
		if not (age is int or age is float) or not is_finite(age) or age < 0 or age >= SKILL_TTL_MS:
			continue
		var value: Variant = row.get("value")
		var flag: Variant = row.get("flag")
		var admitted: bool = (flag is bool and flag) or ((flag is int or flag is float) and flag == 1)
		if admitted and (value is int or value is float) \
				and is_finite(value) and int(value) == value and value >= -128 and value <= 127:
			skills[id] = {"value": int(value), "at": now - int(age)}
		else:
			skills.erase(id)
	refresh_display()

func invalidate_skills(key: Array) -> void:
	if key == skill_scope:
		skills.clear()
		skill_scope = []
		refresh_display()

func skill(id: int, current: Dictionary) -> int:
	if current.get("key", []) != skill_scope:
		return -1
	var known: Dictionary = skills.get(id, {})
	if known.is_empty():
		return -1
	var current_stream := bool(current.get("skill_stream_active", false))
	return int(known.value) if current_stream or Time.get_ticks_msec() - int(known.at) <= SKILL_TTL_MS else -1

func has_confirmed_skills(current: Dictionary) -> bool:
	return skill(Policy.SKILL_SEARCH, current) != -1 and skill(Policy.SKILL_OPEN_LOCK, current) != -1

func maybe_request_skills(current: Dictionary, new_prompt: bool = false) -> void:
	var now := Time.get_ticks_msec()
	if (new_prompt or now - last_skill_request >= REQUEST_INTERVAL_MS) and request_skills.call(current.key, new_prompt):
		last_skill_request = now

func refresh_display() -> void:
	if not is_instance_valid(conversation) or not conversation.opened or conversation.entry_id < 0:
		return
	var current: Dictionary = scope_query.call()
	conversation.update_door_checks(presentation(current) if not actions.is_empty() else {})

func presentation(current: Dictionary) -> Dictionary:
	var blocked: Array[int] = []
	var search := skill(Policy.SKILL_SEARCH, current)
	var lock := skill(Policy.SKILL_OPEN_LOCK, current)
	var trap := actions.has("disable_trap")
	var disarmed := trap_disarmed(current)
	for action in ["pick", "bash"]:
		if not allowed(action, current):
			blocked.append(actions[action])
	var repeat_reason := repeat_block_reason(current, search)
	var status := ""
	if trap:
		status = "Trap detected. Disable it before opening the door."
	elif overridden:
		status = "Checks overridden for this prompt."
	elif disarmed:
		status = "Trap disarmed."
		if search == -1:
			status += " Waiting for a confirmed Search value."
		elif search < Policy.MIN_SKILL:
			status += " Search %d or higher is required." % Policy.MIN_SKILL
		elif lock < Policy.MIN_SKILL and not current.get("block_pick", false):
			status += " Pick Lock requires Open Lock %d or higher." % Policy.MIN_SKILL
	elif checks >= Policy.REQUIRED_CHECKS:
		status = "Required checks complete."
		if lock < Policy.MIN_SKILL and not current.get("block_pick", false):
			status = "Pick Lock requires Open Lock %d or higher." % Policy.MIN_SKILL
	elif repeat_reason.is_empty():
		status = "Check again ends and reopens this conversation once."
	return {"status": status, "can_repeat": repeat_reason.is_empty(), "repeat_reason": repeat_reason,
		"can_override": can_override(current), "overridden": overridden,
		"checks": checks, "required_checks": 0 if disarmed else Policy.REQUIRED_CHECKS,
		"observed_checks": 0 if disarmed else observed_checks,
		"search": search, "open_lock": lock, "minimum_skill": Policy.MIN_SKILL,
		"primary_reply_ids": [actions.pick, actions.bash], "trap_reply_id": actions.get("disable_trap", -1),
		"policy_blocked_ids": blocked}

func repeat_block_reason(current: Dictionary, search: int) -> String:
	if is_instance_valid(conversation) and conversation.pending:
		return "Waiting for the server."
	if not valid_door(current):
		return "The original door is no longer available."
	if actions.has("disable_trap"):
		return "Disable Trap is available."
	if trap_disarmed(current):
		return "The server confirmed the trap was disarmed."
	if not leave_available:
		return "The server has not offered Leave."
	if checks >= Policy.REQUIRED_CHECKS:
		return "The required checks are complete."
	if search == -1:
		return "Waiting for a confirmed Search value."
	if search < Policy.MIN_SKILL:
		return "Search %d or higher is required." % Policy.MIN_SKILL
	return ""

func valid_door(current: Dictionary) -> bool:
	return not door.is_empty() and not current.is_empty() and current.key == scope \
		and door_query.call(door[0]) == door

func trap_disarmed(current: Dictionary) -> bool:
	return not actions.has("disable_trap") and valid_door(current) \
		and disarmed_door.get("key") == scope and disarmed_door.get("target") == door

func can_override(current: Dictionary) -> bool:
	return valid_door(current) and not actions.has("disable_trap") \
		and not (current.get("block_pick", false) and current.get("block_bash", false))

func toggle_override() -> void:
	if not conversation.pending and can_override(scope_query.call()):
		overridden = not overridden
	refresh_display()

func allowed(action: String, current: Dictionary) -> bool:
	if not valid_door(current):
		return false
	var trap := actions.has("disable_trap")
	var block_pick := bool(current.get("block_pick", false))
	var block_bash := bool(current.get("block_bash", false))
	if overridden and not trap:
		return not (block_pick if action == "pick" else block_bash)
	return Policy.entry_allowed(action, skill(Policy.SKILL_SEARCH, current),
		skill(Policy.SKILL_OPEN_LOCK, current), checks, trap, block_pick, block_bash, trap_disarmed(current))

func allow_reply(id: int) -> bool:
	if actions.is_empty():
		return true
	for action in ["pick", "bash"]:
		if actions[action] == id:
			var current: Dictionary = scope_query.call()
			if allowed(action, current):
				return true
			if valid_door(current):
				maybe_request_skills(current)
			refresh_display()
			return false
	return true

func check_again() -> void:
	var current: Dictionary = scope_query.call()
	if actions.is_empty() or not presentation(current).can_repeat or not conversation.available(actions.leave):
		if valid_door(current):
			maybe_request_skills(current)
		refresh_display()
		return
	repeat_requested = true
	conversation.choose(actions.leave)
	if not conversation.pending:
		repeat_requested = false
		refresh_display()

func reply_requested(message: Dictionary) -> void:
	if actions.is_empty():
		return
	var current: Dictionary = scope_query.call()
	var reply_id := int(message.get("replyId", -1))
	var abort := bool(message.get("abort", false))
	if not abort and reply_id == actions.get("disable_trap", -2) and valid_door(current):
		track_disarm(int(message.get("entryId", -1)))
	leaving = abort or reply_id == actions.leave
	qualified_leave = leaving and skill(Policy.SKILL_SEARCH, current) >= Policy.MIN_SKILL
	if not leaving:
		repeat_requested = false

func track_disarm(entry_id: int) -> void:
	var now := Time.get_ticks_msec()
	# Server feedback does not name the door. Overlapping attempts at different doors are ambiguous.
	var ambiguous: bool = pending_disarm.get("key") == scope \
		and now - int(pending_disarm.at) <= DISARM_RESULT_TTL_MS \
		and (pending_disarm.get("ambiguous", false) or pending_disarm.get("target") != door)
	pending_disarm = {"key": scope.duplicate(), "target": door.duplicate(), "at": now,
		"entry_id": entry_id, "ambiguous": ambiguous}

func disarm_skill_hold_ms(key: Array) -> int:
	var now := Time.get_ticks_msec()
	var remaining := 0
	for receipt in [pending_disarm, disarmed_door]:
		if receipt.get("key") == key:
			remaining = maxi(remaining, int(receipt.at) + DISARM_RESULT_TTL_MS - now)
	return remaining

func observe_server_message(row: Dictionary) -> void:
	if pending_disarm.is_empty() or row.get("system") != true:
		return
	var body := str(row.get("text", "")).strip_edges().trim_suffix(".")
	if body not in ["You carefully disable the trap", "You fail to disable the trap"]:
		return
	var attempt := pending_disarm
	if attempt.ambiguous:
		return
	pending_disarm = {}
	var current: Dictionary = scope_query.call()
	if body == "You carefully disable the trap" and current.get("key") == attempt.key \
			and Time.get_ticks_msec() - int(attempt.at) <= DISARM_RESULT_TTL_MS \
			and door_query.call(attempt.target[0]) == attempt.target:
		disarmed_door = {"key": attempt.key, "target": attempt.target, "at": Time.get_ticks_msec()}
		refresh_display()

func confirmed_close(wire_close: bool) -> void:
	if actions.is_empty():
		clear_prompt()
		return
	var current: Dictionary = scope_query.call()
	var confirmed := wire_close and valid_door(current)
	var completed := confirmed and leaving and not actions.has("disable_trap")
	var reopen_after_close := completed and repeat_requested
	if completed:
		closed_check = {"scope": scope.duplicate(), "door": door.duplicate(), "qualified": qualified_leave}
	clear_prompt()
	if reopen_after_close:
		reopen.call_deferred(scope.duplicate(), door.duplicate())

func rejected_reply(entry_id: int) -> void:
	if is_instance_valid(conversation) and conversation.entry_id == entry_id:
		if pending_disarm.get("entry_id") == entry_id and not pending_disarm.ambiguous \
				and pending_disarm.key == scope and pending_disarm.target == door:
			pending_disarm = {}
		leaving = false
		qualified_leave = false
		repeat_requested = false
		refresh_display()
