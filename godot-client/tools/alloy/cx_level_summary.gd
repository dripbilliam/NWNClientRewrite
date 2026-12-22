extends "res://tools/alloy/cx_creation_choice.gd"
## CG_LVLUP_SUMMARY belongs to the current level request. Its review and
## any later server notice share one read-only CX document.
signal submit_requested(ticket: Array)
signal cancelled(ticket: Array)

const SUMMARY := 36
const VIEWPORT := 28
var summary := ""
var submitted := false
var content_ready := false
var _body_dirty := false

func setup(creator, frontend, text, base_catalog) -> void:
	setup_choice(creator, frontend, text, base_catalog, SUMMARY, "summary", false)

func _owns_ticket() -> bool:
	return level_stage == "summary" and super._owns_ticket()

func set_context(content: String, ticket: Array, review_ready: bool) -> void:
	if _closed or not _front.owns(ticket) or _front.stage != "summary": return
	if visible: dismiss()
	scope = ticket.duplicate()
	summary = content
	content_ready = review_ready
	submitted = false
	refresh()

func refresh() -> void:
	if _closed: return
	presented = false
	_body_dirty = true

func _caption_slots() -> Array:
	return [0, 1, 4]

func _labels(first := false) -> String:
	var issue := super._labels(first)
	if not issue.is_empty() or not (first or _body_dirty): return issue
	issue = _label(6, summary)
	if issue.is_empty(): _body_dirty = false
	return issue

func sync() -> String:
	var issue := place_choice(3 if _is_button(0) else 2)
	if not issue.is_empty(): return issue
	return _window(0, VIEWPORT, THUMB)

func _list_index(slot: int) -> int:
	if slot in [6, VIEWPORT] or (slot >= THUMB and slot <= THUMB + HOOKS): return 0
	return -1

func bounds(tag: String) -> Rect2:
	match tag.to_lower():
		"okbutton": return slot_bounds(0)
		"cancelbutton": return slot_bounds(1)
		"title": return slot_bounds(4)
		"editbox": return slot_bounds(VIEWPORT)
		"cg_lvlup_summary": return slot_bounds(PANEL)
	return Rect2()

func _is_button(slot: int) -> bool:
	return slot == 1 or (slot == 0 and content_ready and not submitted)

func _activate(slot: int) -> void:
	if not available() or not _is_button(slot): return
	if slot == 0:
		# Keep the review open for a matching rejection or pending Cancel.
		submitted = true
		presented = false
		submit_requested.emit(scope.duplicate())
	else:
		var ticket := release_ticket()
		if not ticket.is_empty(): cancelled.emit(ticket)

func escape() -> bool:
	if not is_current() or _covered(): return false
	if available(): _activate(1)
	return true

func _key(event: InputEventKey) -> void:
	if event.pressed and not event.echo and event.keycode == KEY_ESCAPE: escape()

func dismiss() -> void:
	super.dismiss()
	_lists[0].top = 0
	summary = ""
	content_ready = false
	submitted = false
	_body_dirty = false
