extends Node
# Small presentation registry only: one construction ordinal per exact popup
# lifetime, shared by speech and hover captions. No replicated entity data is
# stored here. Original6e8360/6e8530 retain ordinals across deactivate/reactivate.
const Layout=preload("res://systems/native_data/overhead_popup_layout.gd")
const Scope=preload("res://systems/native_data/overhead_speech_scope.gd")
const Anchor=preload("res://systems/native_data/overhead_speech_anchor.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const F=preload("res://systems/native_render/particle_math.gd")
const CaptionState=preload("res://systems/native_data/popup_caption_state.gd")
const Enhancements = preload("res://systems/native_data/overhead_enhancements.gd")
signal popup_changed(id: int,witness: Array,record: Dictionary,mode_changed: bool,font_changed: bool)
signal popup_expired(id: int,witness: Array,record: Dictionary)
const NATIVE_TOGGLE_OFF_DEFAULT=true # Pinned141296dec initializer; no guessed setting key.
var context_reader:=Callable()
var source_reader:=Callable()
var settings_reader:=Callable()
var name_cache_reader:=Callable()
var restoration_reader:=Callable()
var gui_delta_reader:=Callable()
var scope: Array=[]
var slots: Dictionary={}
var offers: Dictionary={}
var offer_frame:=-1
var next_ordinal:=0
var closed:=false
var automatic:=true
var clocks: Dictionary={}
var preference:={"mode":2,"largeFont":true}
var diagnostics: Array=[]
var layout_inputs:=PackedFloat32Array()
var layout_identity:=PackedInt64Array()
var layout_positions:=PackedVector2Array()
var layout_mode:=-1
var enhancement: Dictionary = {}
var tell_identity_query: Callable
var tell_compose: Callable
var layout_visibility := PackedByteArray()
var layout_priority := PackedInt32Array()
var layout_viewport := Rect2()
var layout_solves := 0

func set_overhead_enhancements(value: Dictionary, identity: Callable = Callable(), compose: Callable = Callable()) -> void:
	if enhancement == value and tell_identity_query == identity and tell_compose == compose:
		return
	enhancement = value
	tell_identity_query = identity
	tell_compose = compose
	layout_mode = -1
	for id in slots:
		for kind in slots[id].views:
			var view: Control = view_for(id, kind)
			if is_instance_valid(view):
				view.modulate.a = 1.0
				_update_click_source(view, id, kind)

func _update_click_source(view: Control, id: int, kind: String) -> void:
	var can_tell: bool = enhancement.get("click_to_tell", false)
	if not can_tell and not view.has_meta("overhead_tell_id"):
		return
	view.remove_meta("overhead_tell_press")
	if not can_tell:
		view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return
	view.set_meta("overhead_tell_id", id)
	view.set_meta("overhead_tell_kind", kind)
	# An unresolved or non-player caption lets the event continue to world input.
	view.mouse_filter = Control.MOUSE_FILTER_PASS
	var handler := _overhead_click.bind(view)
	if not view.gui_input.is_connected(handler):
		view.gui_input.connect(handler)

func _overhead_click(event: InputEvent, view: Control) -> void:
	if not enhancement.get("click_to_tell", false) or not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not is_instance_valid(view) or not view.is_visible_in_tree() or view.modulate.a <= 0.05 or not tell_identity_query.is_valid() or not tell_compose.is_valid():
		return
	var id := int(view.get_meta("overhead_tell_id", -1))
	var kind := str(view.get_meta("overhead_tell_kind", ""))
	if view_for(id, kind) != view:
		return
	var token: Dictionary = tell_identity_query.call(id, scope, slots[id].witness)
	var pressed: Dictionary = view.get_meta("overhead_tell_press", {})
	view.remove_meta("overhead_tell_press")
	if event.pressed:
		if not token.is_empty():
			view.set_meta("overhead_tell_press", token)
			view.accept_event()
	elif not pressed.is_empty():
		view.accept_event()
		if pressed == token and Rect2(Vector2.ZERO, view.size).has_point(event.position):
			tell_compose.call(str(token.account))

func configure(current: Callable,sources: Callable,settings: Callable=Callable(),names: Callable=Callable(),restore: Callable=Callable()) -> void:
	context_reader=current;source_reader=sources;settings_reader=settings;name_cache_reader=names;restoration_reader=restore;process_priority=110
	if settings_reader.is_valid():
		var value: Variant=settings_reader.call()
		if value is Dictionary:preference={"mode":int(value.get("mode",2)),"largeFont":value.get("largeFont",true)==true}
	set_process(false)
func current_scope() -> Array:
	if closed or not context_reader.is_valid():return []
	var value: Variant=context_reader.call()
	if not value is Dictionary:return []
	var current:=Scope.context(value.get("connection"),value.get("generation"),value.get("areaId"))
	return [current.connection,current.generation,current.areaId] if Scope.current_context(current) else []
func synchronize_scope() -> bool:
	var current:=current_scope()
	if current!=scope:reset();scope=current
	return not scope.is_empty()
func register(id: int,row: Dictionary) -> bool:
	if not synchronize_scope() or int(row.get("id",-1))!=id or int(row.get("areaId",-1))!=int(scope[2]) or row.get("replicationRemoved",false) or row.get("destroyed",false):return false
	var identity:=Anchor.witness(row)
	if identity.is_empty():return false
	if slots.has(id) and slots[id].witness!=identity:retire(id)
	if not slots.has(id):
		slots[id]={"witness":identity,"ordinal":next_ordinal,"caption":CaptionState.create(int(preference.mode),bool(preference.largeFont)),"views":{},"hover_latched":false};next_ordinal+=1
		cache_name(id)
	return true
func cache_name(id: int)->void:
	if not slots.has(id) or not name_cache_reader.is_valid():return
	var value: Variant=name_cache_reader.call(id)
	if value is Dictionary and value.get("ready",false):
		var record: Dictionary=slots[id].caption
		if CaptionState.cache_name(record,value.get("rawBytes"),value.get("rich",{})).get("ready",false):record.cacheOwnerId=value.get("ownerId",record.cacheOwnerId)
func retained_hover_slot(id: int,witness: Array,caption_scope: Array) -> Dictionary:
	if closed or scope!=caption_scope or witness.is_empty():return {}
	var slot: Dictionary=slots.get(id,{})
	return slot if not slot.is_empty() and slot.witness==witness else {}

func retained_hover_row(id: int,row: Dictionary,caption_scope: Array) -> Dictionary:
	if closed or scope!=caption_scope:return {}
	var slot: Dictionary=slots.get(id,{})
	return slot if not slot.is_empty() and Anchor.matches_witness(row,slot.witness) else {}

func caption_record(id: int,row: Dictionary)->Dictionary:
	return slots[id].caption if register(id,row) else {}
func adopt_speech(id: int,row: Dictionary,record: Dictionary)->bool:
	if not register(id,row):return false
	var previous: Dictionary=slots[id].caption
	if not is_same(previous,record):
		record.cachedRaw=previous.cachedRaw.duplicate();record.cachedRich=previous.cachedRich.duplicate(true);record.cacheOwnerId=previous.cacheOwnerId;slots[id].caption=record
	track_clock(id);return true
func track_clock(id: int)->void:
	if slots.has(id) and slots[id].caption.guiRegistered:clocks[id]=true
	else:clocks.erase(id)
	update_processing()
func view_for(id: int,kind: String):
	if not slots.has(id):return null
	var ref: Variant=slots[id].views.get(kind);var view=ref.get_ref() if ref is WeakRef else null
	if not is_instance_valid(view) or view.get_meta("native_popup_witness",[])!=slots[id].witness or view.get_meta("native_popup_scope",[])!=scope:return null
	return view
func bind_view(id: int,row: Dictionary,kind: String,view: Control)->void:
	if not is_instance_valid(view) or not register(id,row):return
	var should_bind: bool = view_for(id, kind) != view
	view.set_meta("native_popup_witness",slots[id].witness.duplicate());view.set_meta("native_popup_scope",scope.duplicate());slots[id].views[kind]=weakref(view)
	view.set_meta("overhead_popup_kind", kind)
	if should_bind:
		_update_click_source(view, id, kind)
func unbind_view(id: int,kind: String,view: Control)->void:
	if not slots.has(id) or view_for(id,kind)!=view:return
	slots[id].views.erase(kind)
func notify_views(id: int,mode_changed: bool,font_changed: bool)->void:
	if not slots.has(id):return
	var slot: Dictionary=slots[id];var expected_scope:=scope.duplicate()
	for kind in slot.views.keys():
		if closed or scope!=expected_scope or not slots.has(id) or not is_same(slots[id],slot):return
		var view=view_for(id,str(kind))
		if is_instance_valid(view) and view.has_method("apply_popup_state"):view.apply_popup_state(slot.caption,mode_changed,font_changed)
	if not closed and scope==expected_scope and slots.has(id) and is_same(slots[id],slot):popup_changed.emit(id,slot.witness.duplicate(),slot.caption,mode_changed,font_changed)
func apply_preferences(value: Dictionary)->void:
	if closed:return
	var next:={"mode":int(value.get("mode",2)),"largeFont":value.get("largeFont",true)==true}
	var mode_changed: bool=next.mode!=preference.mode;var font_changed: bool=next.largeFont!=preference.largeFont
	if not mode_changed and not font_changed:return
	preference=next
	# A settings change can precede the first received area. Keep the preference
	# for later construction without adopting or inventing an area owner.
	if not synchronize_scope():return
	var ordered: Array=slots.keys();ordered.sort_custom(func(a,b):return int(slots[a].ordinal)<int(slots[b].ordinal))
	for raw_id in ordered:
		if closed or not slots.has(raw_id):continue
		var id:=int(raw_id);var record: Dictionary=slots[id].caption
		if font_changed:CaptionState.font_changed(record,bool(next.largeFont))
		if mode_changed:
			var result:=CaptionState.mode_changed(record,int(next.mode))
			if not result.get("ready",false) and not diagnostics.has(str(result.get("reason",""))):diagnostics.append(str(result.get("reason","")))
			if next.mode==0:offers.erase(id)
		track_clock(id);notify_views(id,mode_changed,font_changed)
	update_processing()
func hover_blocked(id: int,row: Dictionary)->bool:
	return register(id,row) and int(slots[id].caption.timedFlag)!=0
func write_hover(id: int,row: Dictionary,value: Dictionary,swept_pointer: bool=false,pending_projection: bool=false)->bool:
	if not register(id,row):return false
	var slot: Dictionary=slots[id]
	var record: Dictionary=slot.caption
	var timed: bool=int(record.timedFlag)!=0
	if timed and not swept_pointer:return false
	var rich: Dictionary=value.get("caption",value.get("name",{}));var raw: Variant=rich.get("nativeRawBytes")
	var result:=CaptionState.write(record,raw,rich,"hover",str(value.get("portrait","")),4.0,0,true,1)
	if not result.get("ready",false):return false
	slot.hover_latched=true
	if pending_projection and not is_instance_valid(view_for(id,"hover")):slot.hover_waiting_projection=true
	else:slot.erase("hover_waiting_projection")
	# Same native byte clamp as a direct SetText writer, including markup.
	record.remaining=maxf(F.f(4.0),minf(F.f(12.0),F.f(F.f(float(record.currentRaw.size()))*F.f(0.15))))
	track_clock(id)
	if timed:
		# Tab's extra pointer call reaches +0x220 directly. That writer
		# replaces the one shared bubble and clears its timed speech flag.
		popup_expired.emit(id,slot.witness.duplicate(),record)
	if not closed and is_same(slots.get(id),slot):notify_views(id,true,false)
	return true
func leave_hover(id: int)->void:
	if not slots.has(id):return
	var slot: Dictionary=slots[id]
	slot.hover_latched=false
	slot.erase("hover_waiting_projection")
	if int(slot.caption.timedFlag)==0:slot.caption.remaining=0.0
func release_tab_creature(id: int,witness: Array,caption_scope: Array) -> void:
	var slot:=retained_hover_slot(id,witness,caption_scope)
	if slot.is_empty():return
	slot.hover_latched=false
	slot.erase("hover_waiting_projection")
	# 0x1407db715 -> 0x14080ac40 always sets this creature bubble's
	# remaining time to zero. The GUI clock still owns actual expiry.
	slot.caption.remaining=0.0
func project_speech(id: int,row: Dictionary,eligible: bool)->void:
	if not register(id,row):return
	CaptionState.project_active(slots[id].caption,eligible,NATIVE_TOGGLE_OFF_DEFAULT);track_clock(id)
func advance_clocks(delta: float)->void:
	if not synchronize_scope():return
	for raw_id in clocks.keys():
		var id:=int(raw_id)
		if not slots.has(id):clocks.erase(id);continue
		var record: Dictionary=slots[id].caption
		# Delayed text can publish after Owner100 accounted this GUI frame in
		# request.elapsed. This is one clock, with that delta consumed once.
		if int(record.get("accountedGuiFrame",-1))==Engine.get_process_frames():record.accountedGuiFrame=-1;continue
		if CaptionState.advance(record,delta,NATIVE_TOGGLE_OFF_DEFAULT):
			var witness: Array=slots[id].witness.duplicate()
			if restoration_reader.is_valid():
				var restored: Variant=restoration_reader.call(id,record)
				if restored is Dictionary and restored.get("ready",false):record.currentRaw=restored.rawBytes.duplicate();record.currentRawKnown=true;record.currentRich=restored.rich.duplicate(true)
				else:
					record.currentRawKnown=false;record.currentRaw=PackedByteArray();record.currentRich={"text":"","spans":[]}
			notify_views(id,false,false)
			if not closed and slots.has(id) and slots[id].witness==witness:popup_expired.emit(id,witness,record)
			track_clock(id)
		elif not record.guiRegistered:
			clocks.erase(id)
	update_processing()
func update_processing()->void:
	var needed:=automatic and not closed and (not clocks.is_empty() or not offers.is_empty())
	if is_processing()!=needed:set_process(needed)
func offer(id: int,row: Dictionary,view: Control,mode: int=1) -> void:
	if not is_instance_valid(view) or not register(id,row):return
	_offer_registered(id,view,mode,view.position)
func offer_retained_hover(id: int,slot: Dictionary,view: Control,proposed: Vector2) -> bool:
	if closed or not is_instance_valid(view) or not is_same(slots.get(id),slot):return false
	_offer_registered(id,view,1,proposed)
	return true
func _offer_registered(id: int,view: Control,mode: int,proposed: Vector2) -> void:
	# Position is already rounded by its native view. Never call place() again
	# after overlap: negative offscreen coordinates must not round twice.
	# The slot owns the record across render frames with no new physics offer.
	# Only this frame's explicit offers enter the ordered layout queue.
	var slot: Dictionary=slots[id]
	var view_id:=view.get_instance_id()
	var entry: Variant=slot.get("layout_offer")
	if entry==null or int(entry.view_id)!=view_id:
		entry={"view":weakref(view),"witness":slot.witness,"ordinal":slot.ordinal,"view_id":view_id}
		slot.layout_offer=entry
	var frame:=Engine.get_process_frames()
	if frame!=offer_frame:
		# Offers from a different frame can never enter this layout.
		offers.clear()
		offer_frame=frame
	offers[id]=entry
	entry.mode=mode
	entry.position=proposed
	entry.size=view.size
	entry.frame=frame
	if not enhancement.is_empty():
		if view.has_method("stack_dimensions"):
			var extent: Vector2 = view.stack_dimensions()
			entry.position += Vector2((view.size.x - extent.x) * 0.5, view.size.y - extent.y)
			entry.size = extent
		if enhancement.fade:
			var now := Time.get_ticks_msec()
			if now - int(entry.get("last_seen_ms", -301)) > 300:
				entry.appeared_ms = now
			entry.last_seen_ms = now
			var record: Dictionary = slot.caption
			entry.remaining = float(record.remaining) if int(record.timedFlag) != 0 else INF
	update_processing()
func observe_snapshot() -> void:
	observe(slots.keys())
func observe(changed_ids: Array=[],removed_ids: Array=[]) -> void:
	if not synchronize_scope():return
	for raw_id in removed_ids:retire(int(raw_id))
	if not source_reader.is_valid():return
	for raw_id in changed_ids:
		var id:=int(raw_id)
		if not slots.has(id):continue
		var row: Variant=source_reader.call(id)
		if not row is Dictionary or Anchor.witness(row)!=slots[id].witness or int(row.get("areaId",-1))!=int(scope[2]):retire(id)
		else:cache_name(id)
func retire(id: int) -> void:
	if slots.has(id):
		for kind in slots[id].views:
			var view=view_for(id,str(kind))
			if is_instance_valid(view):view.hide();view.remove_meta("native_popup_witness");view.remove_meta("native_popup_scope")
	slots.erase(id);offers.erase(id);clocks.erase(id);update_processing()
func solve_positions(packed: PackedFloat32Array,mode: int) -> PackedVector2Array:
	var row_count:=int(packed.size()/5.0)
	if ClassDB.class_exists("NwnHighlightGeometry") and ClassDB.class_has_method("NwnHighlightGeometry","solve_popup_overlap"):
		var output: Dictionary=ClassDB.class_call_static("NwnHighlightGeometry","solve_popup_overlap",packed,mode,true,false)
		var bytes: Variant=output.get("positions")
		if bytes is PackedByteArray and bytes.size()==row_count*8:
			var values: PackedFloat32Array=bytes.to_float32_array()
			var native_positions:=PackedVector2Array()
			native_positions.resize(row_count)
			for index in row_count:
				native_positions[index]=Vector2(values[index*2],-values[index*2+1])
			return native_positions
	var rows: Array=[]
	for index in row_count:
		var at:=index*5
		rows.append({"active":int(packed[at+4]),"x":packed[at],"y":packed[at+1],"width":packed[at+2],"height":packed[at+3]})
	var arranged:=Layout.arrange(rows,mode)
	var positions:=PackedVector2Array()
	if arranged.get("ready",false):
		positions.resize(row_count)
		for index in row_count:
			var row: Dictionary=arranged.rows[index]
			positions[index]=Vector2(row.x,-float(row.y))
	return positions

func frame_layout() -> void:
	if not synchronize_scope():return
	if offer_frame!=Engine.get_process_frames():
		# A render-only frame has no current offers. Retain the last layout.
		offers.clear()
		update_processing()
		return
	var active: Array=[]
	for id in offers.keys():
		var entry: Dictionary=offers[id];var view=entry.view.get_ref()
		if not is_instance_valid(view) or not view.is_visible_in_tree() or not slots.has(id) or slots[id].witness!=entry.witness:
			offers.erase(id);continue
		active.append(entry)
	if active.is_empty():
		# A render frame without a physics offer retains the solved layout.
		update_processing()
		return
	active.sort_custom(func(a,b):return int(a.ordinal)<int(b.ordinal))
	var mode:=1
	if settings_reader.is_valid():
		var settings: Variant=settings_reader.call()
		if settings is Dictionary and Scope.integer(settings.get("mode"),0,2):mode=int(settings.mode)
	var keys:=PackedInt64Array()
	var rows:=PackedFloat32Array()
	var overlap: int = enhancement.get("overlap", 0)
	var priority := PackedInt32Array()
	var viewport := Rect2()
	if overlap == 2:
		priority.resize(active.size())
		viewport = get_viewport().get_visible_rect()
	keys.resize(active.size()*2)
	rows.resize(active.size()*5)
	for index in active.size():
		var entry: Dictionary=active[index]
		var dimensions: Vector2=entry.size;var position: Vector2=entry.position
		var at:=index*5
		rows[at]=position.x+dimensions.x*0.5
		rows[at+1]=-(position.y+dimensions.y)
		rows[at+2]=dimensions.x
		rows[at+3]=dimensions.y
		rows[at+4]=1.0
		keys[index*2]=int(entry.ordinal)
		keys[index*2+1]=int(entry.view_id)
		if overlap == 2:
			var view: Control = entry.view.get_ref()
			priority[index] = 1 if view.get_meta("overhead_popup_kind", "") == "speech" else 0
	# A new lifetime receives a new ordinal, and a speech/hover swap has
	# a different view ID. Layout inputs already use the native binary32 ABI.
	if mode != layout_mode or keys != layout_identity or rows != layout_inputs or priority != layout_priority or viewport != layout_viewport:
		var positions := PackedVector2Array()
		if overlap == 0:
			positions = solve_positions(rows, mode)
		else:
			positions.resize(active.size())
			for index in active.size():
				positions[index] = Vector2(rows[index * 5], -rows[index * 5 + 1])
		if positions.size() != active.size():
			update_processing()
			return
		layout_mode = mode
		layout_identity = keys
		layout_inputs = rows
		layout_positions = positions
		layout_priority = priority
		layout_viewport = viewport
		layout_visibility = Enhancements.declutter(rows, priority, viewport) if overlap == 2 else PackedByteArray()
		layout_solves += 1
	var fade: bool = enhancement.get("fade", false)
	var now := Time.get_ticks_msec() if fade else 0
	for index in active.size():
		var entry: Dictionary=active[index]
		var view: Control=entry.view.get_ref()
		var position:=layout_positions[index]-Vector2(view.size.x*0.5,view.size.y)
		if view.position!=position:view.position=position
		if overlap == 2 and not layout_visibility[index]:
			view.hide()
		if fade:
			view.modulate.a = Enhancements.alpha(float(now - int(entry.get("appeared_ms", now))) * 0.001, float(entry.get("remaining", INF)))
		if not enhancement.is_empty() and view.has_method("place_previous_views"):
			view.place_previous_views()
	update_processing()
func _process(delta: float) -> void:
	var began:=Timing.begin();var elapsed:=preload("res://systems/native_data/gui_clock_delta.gd").read(gui_delta_reader,delta)
	if elapsed.ready:advance_clocks(elapsed.seconds)
	frame_layout();Timing.finish("callback_overhead_layout",began)
func reset() -> void:
	for id in slots.keys():retire(int(id))
	layout_inputs.clear();layout_identity.clear();layout_positions.clear();layout_mode=-1
	layout_visibility.clear(); layout_priority.clear(); layout_viewport = Rect2()
	slots.clear();offers.clear();offer_frame=-1;clocks.clear();next_ordinal=0;scope=[];set_process(false)
func close() -> void:
	if closed:return
	reset();closed=true;context_reader=Callable();source_reader=Callable();settings_reader=Callable();name_cache_reader=Callable();restoration_reader=Callable();gui_delta_reader=Callable()
func _exit_tree() -> void:close()
