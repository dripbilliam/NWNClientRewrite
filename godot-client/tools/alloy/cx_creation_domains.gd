extends "res://tools/alloy/cx_creation_choice_list.gd"
## CG_DOMAIN keeps one row per physical domain. The draft supplies the
## ordered choices and CX moves those rows between the list and its hooks.
signal finished(accepted: bool, selected: Array, ticket: Array)
signal recommendation_requested(ticket: Array)

const DOMAINS := 29
const DOMAIN_ADD := 2000
const DOMAIN_REMOVE := 3000
const TAGS := ["okbutton", "cancelbutton", "recommendbutton", "", "title",
		"domainname", "domaindesc", "domainlistbox", "cg_domain"]
const State = preload("res://systems/native_data/creation_domains_state.gd")
const Post = preload("res://systems/native_data/level_up_post_recommendation.gd")

var busy := false

func _init() -> void:
	state = State.new()

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, DOMAINS, "domains", true, "package-domains")

func set_context(value: Dictionary, recommended: bool, active_text, ticket: Array, preserve := false) -> void:
	if _closed: return
	bind_list(recommended, active_text, ticket)
	if level_stage.is_empty(): catalog = _creator.ui.catalog
	state.rebind(value, preserve)

func dismiss() -> void:
	busy = false
	super.dismiss()

func begin_recommendation() -> bool:
	if level_stage != "domains" or not is_current() or not _is_button(2): return false
	# Level Up clears begun choices before the package lookup. Keep the
	# physical CX rows mounted while the owner loads the recommendation.
	Post.begin_domains(state)
	_lists[1].top = 0
	presented = false
	return true

func apply_recommendation(value: Dictionary) -> Dictionary:
	if level_stage != "domains" or not is_current() or not busy or not state.model.get("ready", false):
		return {"ready":false, "reason":"The domain pane retired."}
	var applied := Post.apply("domains", value, state)
	_lists[1].top = 0
	presented = false
	return applied

func set_busy(value: bool, _message: String = "") -> void:
	if level_stage != "domains" or not is_current() or value == busy: return
	retire_input()
	busy = value
	presented = false

func _catalog_current() -> bool:
	return is_instance_valid(catalog) and is_instance_valid(_creator) and is_instance_valid(_creator.ui) \
			and catalog == _creator.ui.catalog

func _caption_slots() -> Array:
	return [0, 1, 2, 4]

func _help_sources() -> Array:
	return super._help_sources() if state.model.get("ready", false) else [-1, -1]

func _publish_rows() -> String:
	presented = false
	var entries: Array = state.model.entries if state.model.get("ready", false) else []
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", view, 0, entries.size(), -1)
	if not issue.is_empty(): return issue
	for index in entries.size():
		var entry: Dictionary = entries[index]
		issue = ClassDB.class_call_static(BACKEND, &"pre_list_row", view, 0, index,
				entry.id, entry.name, entry.icon, "", "", "", "")
		if not issue.is_empty(): return issue
	_rows_dirty = false
	return ""

func _place(x: int, y: int, pressed: int, hover: int, mask: int) -> String:
	var chosen: Array = state.chosen
	return ClassDB.class_call_static(BACKEND, &"pre_domains_place", view, x, y, pressed, hover, mask,
			chosen[0] if not chosen.is_empty() else -1, chosen[1] if chosen.size() == 2 else -1,
			state.selected_available, state.selected_chosen)

func bounds(tag: String) -> Rect2:
	var key := tag.to_lower()
	if key.is_empty(): return Rect2()
	if key in ["domaindesc", "helpbody"]: return slot_bounds(DETAIL_VIEWPORT)
	if not key.begins_with("domain:"): return slot_bounds(TAGS.find(key))
	var pair := key.split(":")
	if pair.size() > 3 or not pair[1].is_valid_int(): return Rect2()
	var id := int(pair[1])
	if pair.size() == 2 and not state.entry(id).is_empty(): return slot_bounds(ROW + id)
	if pair.size() == 3:
		if pair[2] == "add" and state.available_ids.has(id): return slot_bounds(DOMAIN_ADD + id)
		if pair[2] == "remove" and state.chosen.has(id): return slot_bounds(DOMAIN_REMOVE + id)
	return Rect2()

func _list_index(slot: int) -> int:
	if slot >= ROW and state.chosen.has(slot % ROW): return -1
	return super._list_index(slot)

func _is_button(slot: int) -> bool:
	if level_stage == "domains" and slot == 1: return true
	if busy or not state.model.get("ready", false): return false
	match slot:
		0: return state.can_accept()
		1: return true
		2:
			if level_stage == "domains": return can_recommend and not recommendation_requested.get_connections().is_empty()
			return can_recommend and state.can_recommend()
	if slot < ROW or slot >= DOMAIN_REMOVE + ROW: return false
	var id := slot % ROW
	if slot >= DOMAIN_REMOVE: return state.chosen.has(id)
	if slot >= DOMAIN_ADD: return not state.can_accept() and state.available_ids.has(id)
	return state.available_ids.has(id) or state.chosen.has(id)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot in [0, 1]:
		complete(slot == 0)
		return
	if slot == 2:
		if level_stage == "domains":
			recommendation_requested.emit(scope.duplicate())
			return
		state.recommend()
	else:
		var id := slot % ROW
		var chosen: int = state.chosen.find(id)
		if slot >= DOMAIN_REMOVE: state.remove(chosen)
		elif slot >= DOMAIN_ADD: state.add(state.available_ids.find(id))
		elif chosen >= 0: state.select_chosen(chosen)
		else: state.select_available(state.available_ids.find(id))
	# The two arrows for one id occupy different controls. Wait for the
	# next CX presentation before accepting a press at either location.
	presented = false
	_lists[1].top = 0

func complete(accepted: bool) -> void:
	if not available() or (accepted and not _is_button(0)): return
	var choices: Array = state.chosen.duplicate()
	var ticket := release_ticket()
	if ticket.is_empty(): return
	finished.emit(accepted, choices, ticket)
	if not visible and scope == ticket: scope = []

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): complete(false)
	return true
