extends Node
# CX owns the journal views. Keep only server records and character-local notes here.
const TAB_REFS=[0xf809,0xf80b,0xf80a]
const Data=preload("res://systems/native_data/journal_state.gd")
const Notes=preload("res://systems/native_data/journal_notes.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
var desktop
var panel
var text_owner
var alloy_header
var model:=Data.new()
var notes:=Notes.new()
var layout_ready:=false
var closed:=false
var failure:=""
var source_signature:=""
var last_page:=-1
var note_deadline:=0
var minutes_per_hour:=5
var message_expanded: Dictionary={}
func configure(owner) -> void:
	desktop=owner
	panel=owner.journal
	panel.native_skin=self
	text_owner=owner.owner_ui.text
	var storage: String=panel.settings_path if not panel.settings_path.is_empty() else "user://native-menu-layout.cfg"
	notes.configure(ProjectSettings.globalize_path(storage+".journal-notes"))
	set_process(false)
	alloy_header=preload("res://tools/alloy/cx_journal.gd").new(self)

func observe() -> bool:
	var name: String=text_owner.name(null,desktop.actor_id)
	if name.is_empty():
		if model.context.is_empty() and notes.key.is_empty(): return false
		_cancel_alloy_save()
		model.reset("")
		notes.select("")
		message_expanded.clear()
		source_signature=""
		return true
	var dm:=false
	for pair in desktop.state.get("players",[]):
		var player: Dictionary=pair[1] if pair is Array else pair
		if int(player.get("objectId",-1))==desktop.actor_id: dm=bool(player.get("dm",false)); break
	var identity:=JSON.stringify([name,dm]); var changed:=model.context!=identity
	if changed: _cancel_alloy_save()
	model.reset(identity)
	notes.select(identity)
	if changed: source_signature=""; message_expanded.clear()
	var source: Dictionary=desktop.state.get("journal",{}); var signature:=Cache.digest(var_to_bytes(source.get("entries",[])))
	if signature!=source_signature: source_signature=signature; changed=model.observe(source) or changed
	minutes_per_hour=int(desktop.state.get("module",{}).get("minutesPerHour",5))&255
	return changed

# CX owns the editor. Only its accepted text enters the local character profile.
func edit_alloy_notes(new_text: String, identity: String) -> bool:
	if closed or alloy_header==null or identity.is_empty() or identity!=notes.key: return false
	if not layout_ready or not panel.is_visible_in_tree() or panel.page!=2 or not alloy_header.current_record(panel.view_id): return false
	if new_text!=notes.value:
		notes.edit(new_text)
		note_deadline=Time.get_ticks_msec()+250
		set_process(true)
	return true

func _cancel_alloy_save() -> void:
	note_deadline=0
	set_process(false)

func _flush_alloy_notes() -> void:
	_cancel_alloy_save()
	notes.flush()

func begin_alloy_page() -> void:
	if last_page==2 and panel.page!=2: _flush_alloy_notes()
	if not alloy_header.current_record(panel.view_id): layout_ready=false
	last_page=panel.page

func _process(_delta: float) -> void:
	if not closed and note_deadline>0 and Time.get_ticks_msec()>=note_deadline: _flush_alloy_notes()

func activate_alloy(panel_size: Vector2,extent: Vector2) -> String:
	if closed or alloy_header==null or not panel.wanted or panel.view_id<0:
		return "Journal page activation outside its live window"
	if not failure.is_empty(): return failure
	if not panel_size.is_finite() or not extent.is_finite() or panel_size.x<=0 or panel_size.y<=0 or extent.x<panel_size.x or extent.y<panel_size.y:
		return "Invalid Alloy journal window bounds"
	panel.custom_minimum_size=panel_size
	panel.size=panel_size
	panel.visual_extent=extent
	for at in 3: panel.tabs[at].tooltip_text=text_owner.raw({"strRef":TAB_REFS[at]})
	panel.tabs[3].tooltip_text="Received server messages"
	layout_ready=true
	panel._clamp()
	return ""

func display_ready() -> bool:
	return not closed and failure.is_empty() and layout_ready

func blocks_pointer(point: Vector2) -> bool:
	return panel.is_visible_in_tree() and alloy_header.pick(point)>=0

func sort_by(mode: int) -> void:
	if closed or not panel.wanted or panel.view_id<0 or panel.page>1: return
	if model.sort_by(panel.page,mode): desktop.refresh_journal(panel.page)
func expand(key: String,bound: int) -> void:
	if closed or not panel.wanted or panel.view_id!=bound: return
	if panel.page==3: message_expanded[key]=not bool(message_expanded.get(key,true))
	elif not model.expand(key): return
	desktop.refresh_journal(panel.page)
func reset_view() -> void:
	last_page=-1
	if alloy_header!=null: alloy_header.cancel_input()
	layout_ready=false
	_flush_alloy_notes()

func snapshot() -> Dictionary:
	var active: bool=display_ready() and alloy_header!=null and alloy_header.current_record(panel.view_id)
	return {"ready":layout_ready,"failure":failure,"pending":int(not closed and panel.wanted and not active),
		"records":model.records.size(),"rows":alloy_header.rows._buttons.size() if active and alloy_header.rows!=null else 0,
		"notes_ready":active and alloy_header.notes!=null and alloy_header.notes.current(),
		"notes_pending":notes.drafts.size(),"notes_writes":notes.writes,"notes_failure":notes.failure,
		"native_only":true,"full_journal_parity":false}

func close() -> void:
	if closed: return
	reset_view()
	closed=true
func _exit_tree() -> void: close()
