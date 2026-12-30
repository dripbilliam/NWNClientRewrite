extends Node
# Own the gameplay map view and note requests. CX owns both GUI scenes.
const Plan=preload("res://systems/native_data/area_map_layout.gd")
const NoteEditor=preload("res://tools/alloy/map_note.gd")

var alloy_view: int=-1
var alloy_retired_view: int=-1
var alloy_pick: Callable
var alloy_explored: Array=[]
var alloy_pins: Dictionary={}
var alloy_controls: Dictionary={}

class PinSource extends BaseButton:
	var owner_ref: WeakRef
	func pin_drag_data() -> Variant:
		var skin: Object=owner_ref.get_ref()
		if not is_instance_valid(skin) or not skin.layout_ready or not skin.panel.wanted: return null
		return {"kind":"native-map-note","viewId":skin.panel.view_id,"scope":skin.scope()}

var desktop
var panel
var editor
var _note_source
var _note_request:=-1
var _note_layout: Dictionary={}
var layout_ready:=false
var closed:=false
var failure:=""
var level:=1
var displayed_level:=-1
var definition: Dictionary={}
var stage: Control
var drag_header: Control
var tooltips
var buttons: Dictionary={}
var bars: Array=[]
var auto_center:=true
var context: Array=[]
var serial:=0
var pending: Dictionary={}
var overlays: Dictionary={}
var shape_signature: Array=[]
var claimed_adds: Dictionary={}

func configure(owner) -> void:
	desktop=owner; panel=owner.area_map; panel.native_skin=self
	panel.board.pin_action.connect(pin_selected); panel.board.panned.connect(pan); panel.board.note_dropped.connect(drop_note); panel.board.drag_source=valid_drag
	# The installed GUI provides the note control resrefs, fonts and captions.
	_note_source=owner.owner_ui.assets
	if not is_instance_valid(_note_source):
		report_failure("map_pin_text: gameplay asset service unavailable")
		return
	_note_request=_note_source.request("map_pin_text",2047,"gff")
	if _note_request<0:
		report_failure("map_pin_text: "+str(_note_source.failure))
		_note_source=null
		return
	_note_source.completed.connect(_note_prepared)

func _disconnect_note() -> void:
	if is_instance_valid(_note_source) and _note_source.completed.is_connected(_note_prepared):
		_note_source.completed.disconnect(_note_prepared)
	_note_source=null
	_note_request=-1

func _note_prepared(id: int,result: Dictionary) -> void:
	if closed or _note_request<0 or id!=_note_request: return
	_disconnect_note()
	var error:=str(result.get("error",""))
	if not error.is_empty():
		report_failure("map_pin_text: "+error)
		return
	var gui: Variant=result.get("value")
	if not gui is Dictionary or not gui.get("root") is Dictionary or gui.root.is_empty():
		report_failure("Missing map_pin_text GUI definition")
		return
	_note_layout=gui.root

func scope() -> Array: return [desktop.generation,desktop.area_id,desktop.actor_id]

func _process(_delta: float) -> void:
	if closed: return
	observe_pending()
	if not panel.wanted or panel.board.columns<1 or not failure.is_empty(): return
	if not is_instance_valid(editor):
		if _note_layout.is_empty(): return
		editor=NoteEditor.new()
		add_child(editor)
		editor.configure(self,_note_layout)
		_note_layout={}
		if not editor.failure.is_empty():
			report_failure(editor.failure)
			return
	if display_ready() and auto_center: follow_player()

func display_ready() -> bool:
	if closed or not failure.is_empty() or not layout_ready or shape_signature!=[panel.board.columns,panel.board.rows,level]: return false
	return alloy_view>=0 and alloy_view==panel.view_id and is_instance_valid(editor) and editor.layout_ready

func map_changed() -> void:
	var now:=scope()
	if context!=now: pending.clear(); overlays.clear(); claimed_adds.clear(); context=now
	close_editor(); auto_center=true; shape_signature=[]
	panel.present_if_ready()
func reset_view() -> void:
	pending.clear(); overlays.clear(); claimed_adds.clear(); context=[]; close_editor(); auto_center=true; shape_signature=[]
func report_failure(reason: String) -> void:
	if not failure.is_empty(): return
	failure=reason
	desktop.show_notice(reason)
func set_zoom(pixels: int) -> void:
	var desired:=Plan.PIXELS.find(pixels)
	if desired>=0: set_level(desired)
func set_level(value: int) -> void:
	level=clampi(value,0,2)
	panel.present_if_ready()
func follow_player() -> void:
	if panel.board.point.is_empty(): return
	var center: Vector2=panel.board.center(panel.board.point)
	# Original894af0 keeps the marker within the central20% of the view.
	var visible: Vector2=panel.scroll.size; var current:=Vector2(panel.scroll.scroll_horizontal,panel.scroll.scroll_vertical)
	for axis in 2:
		var difference: float=center[axis]-(current[axis]+visible[axis]/2)
		var limit: float=visible[axis]*0.1
		if absf(difference)>limit: current[axis]+=difference-signf(difference)*limit
	panel.scroll.scroll_horizontal=roundi(current.x); panel.scroll.scroll_vertical=roundi(current.y)
func pan(relative: Vector2) -> void:
	if not layout_ready: return
	auto_center=false; panel.scroll.scroll_horizontal-=roundi(relative.x); panel.scroll.scroll_vertical-=roundi(relative.y)
func valid_drag(data: Dictionary) -> bool:
	if closed or alloy_view<0 or alloy_view!=panel.view_id or not is_instance_valid(editor) or not editor.state.is_empty() or not desktop.panel_input_ready(): return false
	return panel.wanted and layout_ready and data.get("kind","")=="native-map-note" and int(data.get("viewId",-1))==panel.view_id and data.get("scope",[])==scope()
func drop_note(at: Vector2,data: Dictionary) -> void:
	if not valid_drag(data) or not editor.layout_ready: return
	var local: Vector2=at-panel.board.origin()-Vector2(panel.board.columns,panel.board.rows)*panel.board.zoom/2.0
	var world:=Plan.local_to_world(panel.board.columns,panel.board.rows,panel.board.zoom,[local.x/100.0,-local.y/100.0,0])
	editor.open({"viewId":panel.view_id,"scope":scope(),"type":-1,"position":world,"text":""})
func pin_selected(pin: Dictionary) -> void:
	if not panel.wanted or not layout_ready or not pin.get("visible",false): return
	if pin.get("scope",[])!=scope() or int(pin.get("viewId",-1))!=panel.view_id or pin not in panel.board.pins: return
	if int(pin.get("type",-1))==1: editor.open({"viewId":panel.view_id,"scope":scope(),"type":1,"reference":pin.reference,"position":pin.position,"text":pin.text})
	elif int(pin.get("type",-1))==0: send({"operation":"click","reference":int(pin.reference),"editorSerial":-1})
func send(value: Dictionary) -> void:
	serial+=1; var operation:=value.duplicate(true); operation.scope=scope(); operation.requestId=serial; operation.deadline=Time.get_ticks_msec()+15000; operation.sent=false; operation.before=panel.board.pins.map(func(pin):return pin.get("key","")); pending[serial]=operation
	var message: Dictionary={"kind":"native-map","operation":value.operation,"requestId":serial}
	for key in ["reference","position","text"]:
		if value.has(key): message[key]=value[key]
	desktop.command(message)
func submit_note(value: Dictionary) -> bool:
	if not panel.wanted or not layout_ready or value.get("scope",[])!=scope() or int(value.get("viewId",-1))!=panel.view_id: return false
	send(value); return true
func receive(message: Dictionary) -> void:
	var id:=int(message.get("requestId",-1))
	if not pending.has(id): return
	var operation: Dictionary=pending[id]
	if operation.scope!=[int(message.get("generation",-1)),int(message.get("areaId",-1)),int(message.get("actorId",-1))] or operation.scope!=scope(): return
	if not message.get("accepted",false):
		pending.erase(id)
		if is_instance_valid(editor) and int(operation.get("editorSerial",-1))==editor.serial: editor.reject(str(message.get("text","Map note could not be sent.")))
		else: desktop.show_notice(str(message.get("text","Map action could not be sent.")))
		return
	operation.sent=true
	if operation.operation=="add": return # Only received Added is confirmation.
	if operation.operation in ["change","delete"]:
		overlays[str(operation.reference)]=operation.duplicate(true); desktop.signatures.erase("map-exploration"); desktop.dirty=true
	if is_instance_valid(editor) and int(operation.get("editorSerial",-1))==editor.serial: editor.cancel()
	pending.erase(id)
func apply_overlays(rows: Array) -> Array:
	var result: Array=[]; var present: Dictionary={}
	for original in rows:
		var row: Dictionary=original
		if int(row.get("type",-1))==1: present[str(row.reference)]=true
		if int(row.get("type",-1))==1 and overlays.has(str(row.reference)):
			var operation: Dictionary=overlays[str(row.reference)]
			if operation.operation=="delete": continue
			if row.text==operation.text: overlays.erase(str(row.reference))
			else: row=row.duplicate(true); row.text=operation.text; row.rich=desktop.owner_ui.text.rich({"text":row.text},desktop.actor_id); row.unconfirmed=true
		result.append(row)
	for key in overlays.keys():
		if not present.has(key): overlays.erase(key)
	return result
func observe_pending() -> void:
	for id in pending.keys():
		var operation: Dictionary=pending[id]
		if operation.scope!=scope(): pending.erase(id); continue
		if operation.operation!="add": continue
		var confirmed:=false
		var confirmed_key:=""
		for pin in panel.board.pins:
			if int(pin.get("type",-1))!=1 or pin.get("key","") in operation.before or claimed_adds.has(pin.get("key","")) or pin.get("text","")!=operation.text or pin.get("position",[]).size()!=3: continue
			confirmed=true
			for axis in 3:
				if absf(float(pin.position[axis])-float(operation.position[axis]))>0.0001: confirmed=false
			if confirmed: confirmed_key=str(pin.key); break
		if confirmed:
			claimed_adds[confirmed_key]=id; pending.erase(id)
			if is_instance_valid(editor) and int(operation.get("editorSerial",-1))==editor.serial: editor.cancel()
		elif Time.get_ticks_msec()>=int(operation.deadline) and not operation.get("uncertain",false):
			operation.uncertain=true
			if is_instance_valid(editor) and int(operation.get("editorSerial",-1))==editor.serial: editor.uncertain("The server has not confirmed this note. Close this window to keep waiting.")
func close_editor() -> void:
	if is_instance_valid(editor): editor.cancel()
func blocks_pointer(point: Vector2) -> bool:
	return (panel.visible and panel.get_global_rect().has_point(point)) or (is_instance_valid(editor) and is_instance_valid(editor.panel) and editor.panel.visible and editor.panel.get_global_rect().has_point(point))
func snapshot() -> Dictionary:
	return {"ready":layout_ready,"failure":failure,"pending_assets":int(_note_request>=0),"level":level,"displayed_level":displayed_level,"resource":definition.get("resource",""),"pending_actions":pending.size(),"claimed_adds":claimed_adds.size(),"unconfirmed_edits":overlays.size(),"native_only":true,"full_map_parity":false}

func close() -> void:
	if closed: return
	closed=true
	_disconnect_note()
	_note_layout={}
	pending.clear(); overlays.clear(); claimed_adds.clear()
	if is_instance_valid(tooltips):
		if is_instance_valid(panel): tooltips.unregister_control(panel.board)
		for button in buttons.values(): tooltips.unregister_control(button)
	tooltips=null
	for bar in bars:
		if is_instance_valid(bar): bar.close()
	if is_instance_valid(editor): editor.close()
	if is_instance_valid(panel):
		panel.board.alloy_pick=Callable()
		panel.board.drag_source=Callable()
		panel.native_skin=null
