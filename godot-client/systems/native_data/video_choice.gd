extends RefCounted
## One game-owned display choice for both presentation backends. Applying a
## scale can signal its result before the window service returns, or later.
const Plan=preload("res://systems/native_data/video_options_layout.gd")
var pending_scale:=1.0
var displayed_scale:=1.0
var applied:=false
var applying:=""
var close_after_apply:=false
var selected_mode: Dictionary={}
var attempted_mode_id: Array=[]
var local_error:=""
var mode_signature: Array=[]
var settings

func begin(service) -> void:
	settings = service
	displayed_scale=settings.applied_scale; pending_scale=displayed_scale
	if applying.is_empty(): applied=false
	close_after_apply=false; local_error=""
	attempted_mode_id=Plan.mode_id(settings.active_selection)
	# CVideoModePanel only selects its current/nearest row on opening in
	# fullscreen. Ordinary windowed panels open without a selected row.
	selected_mode=settings.active_selection if not settings.current().windowed else {}
	if selected_mode.is_empty() and not settings.current().windowed:
		var mode: Dictionary=settings.current()
		selected_mode=Plan.mode_for_startup(settings.modes(),Vector2i(mode.width,mode.height),int(mode.refresh),settings.screen_info().get("current",{}))

func step(arrow: int) -> void:
	if arrow == 0 or settings.mode_change_pending(): return
	var current: Dictionary=settings.current()
	pending_scale=Plan.scale_step(pending_scale,arrow>0,float(current.minimum),draft_maximum(current))

func draft_maximum(current: Dictionary) -> float:
	if selected_mode.is_empty(): return float(current.maximum)
	return Plan.desired_scale(int(selected_mode.width),int(selected_mode.height),current.unconstrained)

func select_mode(row: Dictionary) -> void:
	if settings.mode_change_pending() or row.is_empty() or mode_signature.is_empty(): return
	var selected_id := Plan.mode_id(row)
	var available_rows: Array = mode_signature[0]
	if not available_rows.any(func(available): return Plan.mode_id(available) == selected_id): return
	selected_mode=row
	local_error=""
	pending_scale=minf(pending_scale,draft_maximum(settings.current()))

func apply_choice(tag: String) -> void:
	if settings.mode_change_pending(): return
	var selected_id:=Plan.mode_id(selected_mode)
	var changed_mode:=not selected_id.is_empty() and selected_id!=attempted_mode_id
	var previous_id:=attempted_mode_id
	if changed_mode or selected_id.is_empty(): local_error=""
	if changed_mode:
		attempted_mode_id=selected_id
	applying=tag
	if not settings.apply_video_choice(pending_scale,selected_mode if changed_mode else {}):
		attempted_mode_id=previous_id
		applying=""

func resolve(accepted: bool) -> bool:
	if applying.is_empty(): return false
	var tag:=applying
	applying=""
	if accepted:
		applied=true
		if not settings.display_error.is_empty(): local_error=settings.display_error
		pending_scale=settings.applied_scale
	var should_close:=close_after_apply or (accepted and tag=="okbutton")
	close_after_apply=false
	return should_close

# An outstanding display request belongs to the window even after the
# originating page disappears. Keep only this draft until its one reply.
func retire_pending() -> void:
	assert(not applying.is_empty())
	close_after_apply = true
	settings.video_applied.connect(_settle_retired.bind(self), CONNECT_ONE_SHOT)

static func _settle_retired(accepted: bool, draft) -> void:
	if draft.resolve(accepted) and not draft.finish():
		push_error(draft.local_error)

func finish() -> bool:
	if not applying.is_empty():
		close_after_apply = true
		return false
	if applied and settings.commit() != OK:
		local_error = "The display settings could not be saved"
		return false
	applied = false
	return true

func scale_changed(service) -> void:
	settings = service
	# The original label refresh seeds New UI Scale again when the effective
	# scale changes by 0.09 or more, such as when an automatic scale resizes.
	if absf(Plan.f(displayed_scale-settings.applied_scale))>=0.09:
		displayed_scale=settings.applied_scale
		pending_scale=displayed_scale
	else:
		pending_scale=minf(pending_scale,draft_maximum(settings.current()))

func read(service, text_owner, visible: bool) -> Dictionary:
	settings = service
	var labels := {}
	var current: Dictionary=settings.current()
	labels.currres = "%s : %dx%d"%[text_owner.raw({"strRef":0x1b5a1 if current.windowed else 0x1b59c}),current.width,current.height]
	labels.currscale = "%s : %.1f"%[text_owner.raw({"strRef":0x1b59d}),displayed_scale if visible else current.scale]
	labels.newres = text_owner.raw({"strRef":0x1b5a3 if current.windowed else 0x1b5a2})
	var state_error: String=local_error if not local_error.is_empty() else settings.display_error
	if not state_error.is_empty(): labels.newres = state_error
	var rows: Array = settings.modes()
	var signature := [rows, settings.error, settings.query_ready]
	var changed := signature != mode_signature
	if changed: mode_signature = signature.duplicate(true)
	var chosen:=Plan.mode_id(selected_mode)
	if not chosen.is_empty() and not rows.any(func(row): return Plan.mode_id(row)==chosen): selected_mode={}
	var maximum:=draft_maximum(current)
	pending_scale=minf(pending_scale,maximum)
	labels.intlabel = "%s (%s:%.1f,%s:%.1f)"%[text_owner.raw({"strRef":0x1b59e}),text_owner.raw({"strRef":0x1b59f}),current.minimum,text_owner.raw({"strRef":0x1b5a0}),maximum]
	labels.intedit = "%.1f"%pending_scale
	var selected := -1
	if not selected_mode.is_empty():
		for i in rows.size():
			if Plan.mode_id(rows[i]) == chosen:
				selected = i
				break
	return {"labels":labels, "rows":rows, "changed":changed, "selected":selected,
		"pending":settings.mode_change_pending()}

func status() -> String:
	if not settings.error.is_empty(): return settings.error
	return "No display modes available for this monitor." if settings.query_ready else "Reading display modes…"
