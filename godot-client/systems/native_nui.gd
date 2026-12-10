extends Node
# Connection-owned native layout, binding, resource and input projection.
# The host transports decoded protocol values and encodes typed requests only.
signal request(message: Dictionary)
const State=preload("res://systems/native_data/nui_state.gd")
const Projector=preload("res://systems/native_data/nui_projector.gd")
const InboundNumbers=preload("res://systems/native_data/nui_inbound_numbers.gd")
const JuiJson=preload("res://systems/native_data/nui_jui_json.gd")
const ResourceIndex=preload("res://systems/native_data/resource_index_backend.gd")
const BridgeFrames=preload("res://systems/bridge_frames.gd")
const DebugLog=preload("res://systems/native_data/nui_debug_log.gd")
const OBSERVER_PROTOCOL_VERSION := 1
var state:=State.new()
var _legacy_debug_state: State
var projector:=Projector.new()
var ui
var view
var records: Dictionary={}
var image_ids: Dictionary={}
var jui_jobs: Dictionary={}
var image_jobs: Dictionary={}
var resource_serial:=0
var serial:=0
var installed:=false
var closed:=false
var diagnostics: Array=[]
var debug_unknown_bind:=false
var last_open_us:=-1
var last_projection_us:=-1
var last_commit_us:=-1
var last_recovery_create_serial:=0
static func supports_observer_protocol(version: int) -> bool:
	return version == OBSERVER_PROTOCOL_VERSION and ResourceIndex.jui_reals_available()

static func supports_debug_logging(version: Variant) -> bool:
	return (version is int or version is float) and (version==0 or version==OBSERVER_PROTOCOL_VERSION and ResourceIndex.jui_reals_available())

func configure(owner, negotiated_observer_version: int = 0) -> void:
	var private_fixture := negotiated_observer_version == 0 and DisplayServer.get_name() == "headless" \
		and OS.get_environment("NWN_PRIVATE_NATIVE_NUI_LAYOUT_OWNER") == "1"
	state.observer_admission = supports_observer_protocol(negotiated_observer_version) or private_fixture
	if not state.observer_admission and negotiated_observer_version==0:
		_legacy_debug_state=State.new()
	ui=owner; view=preload("res://systems/server_nui.gd").new(); add_child(view); view.setup(owner.layer); view.request.connect(input)
	ui.assets.completed.connect(resource_prepared)
	projector.text_lookup=func(ref):return ui.text.resolve({"strRef":ref},ui.controlled_id)
	projector.image_lookup=image_id; ui.desktop.art.loaded.connect(image_ready); ui.desktop.art.load_failed.connect(image_failed)
	DebugLog.attach(self)

func receive(message: Dictionary) -> void:
	if closed: return
	var recovery: bool=message.get("stockNuiLayoutRecovery",false)==true
	if recovery:
		if not state.observer_admission or not _layout_receipt_current(message): return
	if state.observer_admission and message.has("stockNuiNumbers"):
		message=InboundNumbers.apply(message)
	if not state.receive(message):
		if not state.failure.is_empty(): diagnostics.append(state.failure)
		return
	if _legacy_debug_state!=null and (message.kind!="nui-binds" or DebugLog.enabled()):
		_legacy_debug_state.track_debug_window(message,state.windows)
	if message.kind=="nui-create" and state.windows.has(int(message.token)):
		if recovery: last_recovery_create_serial=int(message.nativeSerial)
		state.windows[int(message.token)].received_us=Time.get_ticks_usec()
		if int(message.get("format",1))!=0: return
		var id: int=ui.assets.request(str(message.resref),2083,"bytes")
		if id<0:
			diagnostics.append(str(ui.assets.failure))
			if _legacy_debug_state!=null: _legacy_debug_state.retire_debug_window(int(message.token))
			return
		jui_jobs[id]={"token":int(message.token),"serial":int(state.windows[int(message.token)].serial)}
		ui.assets.prioritize(jui_jobs.keys())
func set_nui_scrolling(smooth: bool, virtual_rows: bool, clear_scrollbars: bool) -> void:
	if not is_instance_valid(view) or closed:
		return
	var needs_projection: bool = view.virtual_rows != virtual_rows
	view.set_nui_scrolling(smooth, virtual_rows, clear_scrollbars)
	if needs_projection:
		for record in records.values():
			record.dirty = true

func _layout_receipt_current(message: Dictionary) -> bool:
	if message.get("major")!=55: return false
	var token: Variant=message.get("token")
	var lifetime: Variant=message.get("nativeSerial")
	if not (token is int or token is float) or token==0 or token<-2147483648 or token>2147483647 or int(token)!=token: return false
	if not (lifetime is int or lifetime is float) or lifetime<=0 or lifetime>9007199254740991 or int(lifetime)!=lifetime: return false
	var current: Dictionary=state.windows.get(int(token),{})
	match message.get("kind"):
		"nui-create": return message.get("minor")==1 and message.get("format")==1 and lifetime>last_recovery_create_serial and (current.is_empty() or lifetime>current.serial)
		"nui-layout": return message.get("minor")==5 and not current.is_empty() and lifetime==current.serial
	return false
func resource_prepared(id: int,result: Dictionary) -> void:
	if closed or not jui_jobs.has(id): return
	var job: Dictionary=jui_jobs[id]; jui_jobs.erase(id)
	if not state.windows.has(int(job.token)) or int(state.windows[int(job.token)].serial)!=int(job.serial): return
	var typed := state.observer_admission and ResourceIndex.jui_reals_available()
	var failure := str(result.error)
	var layout: Variant
	if failure.is_empty():
		if typed:
			var parsed := JuiJson.parse(result.bytes,ResourceIndex.jui_reals)
			failure=str(parsed.get("error",""))
			layout=parsed.get("value")
		else:
			layout=JSON.parse_string(result.bytes.get_string_from_utf8())
			if not layout is Dictionary or not layout.has("root"): failure="Invalid native JUI layout"
	if not failure.is_empty() or (typed and layout==null):
		if not failure.is_empty(): diagnostics.append(failure)
		if typed: state.receive({"kind":"nui-destroy","token":job.token})
		elif _legacy_debug_state!=null: _legacy_debug_state.retire_debug_window(int(job.token))
		return
	state.version+=1; state.windows[int(job.token)].layout=layout; state.windows[int(job.token)].ready=true; state.windows[int(job.token)].version=state.version
	if _legacy_debug_state!=null:
		# The accepted v0 parse already has the names and valid property forms.
		# The passive observer reads it without changing display data or parsing it again.
		_legacy_debug_state.prepare_debug_resource(state.windows[int(job.token)])
func _process(_delta: float) -> void:
	if closed: return
	if state.observer_admission:
		for emission in state.flush_observer_admission():
			var window: Dictionary = state.windows.get(emission.token,{})
			if window.is_empty() or window.serial != emission.serial: continue
			DebugLog.record_unknown_bind(self)
			if debug_unknown_bind: diagnostics.append("Debug Nui: unknown-bind")
			if emission.get("stockEcho",false) == true: send_unknown_bind(window,emission.event)
			else: send_input(window,[emission.event])
	if _legacy_debug_state!=null:
		for ignored in _legacy_debug_state.flush_debug_windows(state.windows,DebugLog.enabled()):
			DebugLog.record_unknown_bind(self)
	if not ui.tables_ready: return
	if not installed:
		installed=ui.skin_owner.install_nui(view)
		if not installed: return
		for id in view.resources: resource_serial=maxi(resource_serial,int(id))
	for token in records.keys():
		if state.windows.has(token) and int(state.windows[token].serial) == int(records[token].serial): continue
		view.receive({"kind":"nui-remove","windowId":records[token].id})
		records.erase(token)
	for token in state.windows:
		var window: Dictionary=state.windows[token]
		if not window.ready: continue
		if not records.has(token): serial+=1; records[token]={"id":serial,"token":token,"serial":window.serial,"version":-1,"controls":{},"ranges":{},"acks":{},"opened":false,"dirty":true}
		var record: Dictionary=records[token]
		if int(record.version)==int(window.version) and not record.dirty: continue
		if view.virtual_rows or record.get("virtual_rows", false):
			record.virtual_rows = view.virtual_rows
			var realized: Variant = view.windows.get(record.id)
			if is_instance_valid(realized) and realized.body.size.y > 0.0:
				record.virtual_height = realized.body.size.y
		var started:=Time.get_ticks_usec()
		var result:=projector.project(window,record); record.dirty=false
		last_projection_us=Time.get_ticks_usec()-started
		if result.is_empty():
			diagnostics.append(projector.failure); record.version=window.version; continue
		started=Time.get_ticks_usec()
		view.receive(result.frame)
		view.receive({"kind":"nui-nodes","windowId":record.id,"version":window.version,"nodes":result.nodes})
		view.receive({"kind":"nui-commit","windowId":record.id,"version":window.version})
		last_commit_us=Time.get_ticks_usec()-started
func image_id(name: Variant,region: Variant) -> int:
	if not name is String or name.is_empty() or name=="****": return -1
	var rectangle: Variant=null
	if region is Dictionary and State.number(region.get("w"))>0 and State.number(region.get("h"))>0:
		rectangle={}
		for key in ["x","y","w","h"]: rectangle[key]=int(State.number(region.get(key)))&65535
	var source:=str(name).to_lower()
	var key:=source+":"+JSON.stringify(rectangle)
	if image_ids.has(key): return int(image_ids[key])
	if ui.desktop.art.failed.has(source): return -1
	resource_serial+=1
	var id:=resource_serial
	image_ids[key]=id
	view.native_image_regions[id]=rectangle
	if ui.desktop.art.textures.has(source):
		view.publish_native_image(id,ui.desktop.art.textures[source])
	elif image_jobs.has(source):
		image_jobs[source].ids.append(id)
	else:
		# One interest in the archive raster, even when a window uses many
		# crops of it. The holder itself never enters the scene tree.
		var holder:=TextureRect.new()
		image_jobs[source]={"ids":[id],"holder":holder}
		ui.desktop.art.bind(holder,source)
		# A hit in the shared raster cache binds synchronously.
		if holder.texture!=null: image_ready(source,holder.texture,{})
	return id
func image_ready(name: String,texture: Texture2D,_bounds: Dictionary) -> void:
	if closed or not image_jobs.has(name): return
	var job: Dictionary=image_jobs[name]
	image_jobs.erase(name)
	for id in job.ids: view.publish_native_image(int(id),texture)
	# NativeUiArt is still inside deliver(), which owns the holder binding.
	job.holder.queue_free()
func image_failed(name: String) -> void:
	if closed or not image_jobs.has(name): return
	var job: Dictionary=image_jobs[name]
	image_jobs.erase(name)
	for id in job.ids: view.discard_native_image(int(id))
	job.holder.queue_free()
func send_input(record: Dictionary,events: Array=[],binds: Array=[]) -> void:
	request.emit({"kind":"native-nui-input","token":int(record.token),"serial":int(record.serial),"events":events,"binds":binds})
func send_unknown_bind(window: Dictionary,event: Dictionary) -> void:
	var remaining := [8192]
	var tags: Variant = echo_number_tags(event.payload.value,remaining,0)
	if remaining[0] < 0:
		send_input(window,[event])
		return
	var typed := event.duplicate()
	typed.stockNuiEcho = [1,tags]
	# Include the maximum encoded width of the enclosing native command scope.
	var bound := {"kind":"native-nui-input","token":int(window.token),"serial":int(window.serial),"events":[typed],"binds":[]}
	for key in ["connection","generation","areaId"]:
		bound[key] = -9223372036854775807
	send_input(window,[typed] if JSON.stringify(bound).to_utf8_buffer().size() < BridgeFrames.MAX_JSON else [event])

static func echo_number_tags(value: Variant,remaining: Array,depth: int) -> Variant:
	if depth > 64:
		remaining[0] = -1
		return null
	if value is float:
		if not is_finite(value): return null
		remaining[0] -= 1
		var bytes := PackedByteArray()
		bytes.resize(8)
		bytes.encode_double(0,value)
		return "f:"+bytes.hex_encode()
	if value is int and (value < -9007199254740991 or value > 9007199254740991):
		remaining[0] -= 1
		return "i:"+str(value)
	if not (value is Dictionary or value is Array): return null
	var tags := []
	var keys: Variant = value.keys() if value is Dictionary else range(value.size())
	for key in keys:
		var child: Variant = echo_number_tags(value[key],remaining,depth+1)
		if remaining[0] < 0: return null
		if child != null: tags.append([key,child])
	return tags if not tags.is_empty() else null

func bind(record: Dictionary,window: Dictionary,source: Variant,value: Variant,index: int=-1) -> void:
	if not State.is_bind(source) or State.equal(State.value(window,source,index),value): return
	var whole:=false
	if index>=0:
		var before: Variant=State.value(window,source)
		if not before is Array or index>=before.size(): return
		var next: Array=before.duplicate(true); next[index]=value; value=next; whole=true
	if not state.local_bind(int(record.token),str(source.bind),value,source): return
	send_input(record,[],[{"bind":source.bind,"value":value,"index":index,"wholeValue":whole}])
func input(message: Dictionary) -> void:
	if closed: return
	var record: Dictionary={}
	for candidate in records.values():
		if int(candidate.id)==int(message.get("windowId",-1)): record=candidate; break
	if record.is_empty() or not state.windows.has(int(record.token)): return
	var window: Dictionary=state.windows[int(record.token)]
	if int(window.serial)!=int(record.serial): return
	var operation:=str(message.get("operation","")); var accepts:=not State.strict_false(State.at(window,window.layout,"accepts_input"))
	if operation=="open":
		if not record.opened:
			record.opened=true
			last_open_us=Time.get_ticks_usec()-int(window.get("received_us",Time.get_ticks_usec()))
			send_input(record,[{"type":"open","element":"_window_","index":-1,"payload":null}])
		return
	if not accepts: return
	if operation=="close":
		if not State.strict_false(State.at(window,window.layout,"closable")): send_input(record,[{"type":"close","element":"_window_","index":-1,"payload":null}]); receive({"kind":"nui-destroy","token":record.token})
		return
	if operation=="geometry":
		if message.get("resize",false) and State.strict_false(State.at(window,window.layout,"resizable")) or not message.get("geometry") is Dictionary: return
		for key in ["x","y","w","h"]:
			if not message.geometry.has(key) or not is_finite(State.number(message.geometry[key],NAN)): return
		if State.number(message.geometry.w)<80 or State.number(message.geometry.h)<30: return
		record.geometry=message.geometry.duplicate(true); record.dirty=true; bind(record,window,window.layout.get("geometry"),record.geometry); return
	if operation=="collapse":
		if State.strict_false(window.layout.get("collapsed")) or not message.get("value") is bool: return
		record.collapsed=message.value; record.dirty=true; bind(record,window,window.layout.get("collapsed"),message.value); return
	if record.get("structure",[])!=[window.layout,window.layouts]: return
	var control: Dictionary=record.controls.get(int(message.get("controlId",-1)),{})
	if control.is_empty(): return
	for ancestor in control.ancestors+[control]:
		if State.strict_false(State.at(window,ancestor.element,"enabled",int(ancestor.index))) or State.strict_false(State.at(window,ancestor.element,"visible",int(ancestor.index))): return
	var element: Dictionary=control.element; var index:=int(control.index); var kind:=str(element.type)
	if operation=="range":
		if kind!="list" or int(message.start)<0 or int(message.count)<1 or int(message.count)>4096: return
		record.ranges[str(control.path)]={"start":int(message.start),"count":int(message.count)}; record.dirty=true
	elif operation=="change":
		var value: Variant=message.get("value")
		match kind:
			"button_select","check":
				if not value is bool: return
			"combo","options","tabbar":
				var entries: Variant=State.at(window,element,"elements",index)
				if kind=="combo" and not State.equal(entries,control.get("choice_map")): return
				if not entries is Array or not value is int and not value is float or int(value)<0 or int(value)>=entries.size(): return
				value=entries[int(value)][1] if entries[int(value)] is Array else int(value)
			"slider","sliderf":
				if not value is int and not value is float or not is_finite(float(value)) or value<State.number(State.at(window,element,"min",index)) or value>State.number(State.at(window,element,"max",index),100) or kind=="slider" and value!=floor(float(value)): return
			"textedit":
				if not value is String or value.length()>int(State.number(State.at(window,element,"max",index),1024)): return
				var revision:=int(message.get("inputRevision",0))
				if revision<int(record.acks.get(int(control.id),0)): return
				record.acks[int(control.id)]=revision; record.dirty=true
			"color_picker":
				if not value is Dictionary: return
				for key in ["r","g","b","a"]:
					if not value.has(key) or State.number(value[key],-1)<0 or State.number(value[key],256)>255: return
			_: return
		bind(record,window,element.get("value"),value,index)
	elif operation=="event":
		var event:=str(message.get("event",""))
		if event not in ["click","focus","blur","mousedown","mouseup","mousescroll"]: return
		var ancestors: Array=control.ancestors+[control]; ancestors.reverse()
		for ancestor in ancestors:
			if not ancestor.element.get("id") is String or str(ancestor.element.id).is_empty(): continue
			var payload: Variant={"mouse_pos":message.get("position"),"mouse_scroll":message.get("scroll")} if event=="mousescroll" else {"mouse_btn":message.get("button"),"mouse_pos":message.get("position")} if event in ["mousedown","mouseup"] else null
			send_input(record,[{"type":event,"element":ancestor.element.id,"index":int(ancestor.index),"payload":payload}]); break
func blocks_pointer(point: Vector2) -> bool: return view.blocks_pointer(point)
func snapshot() -> Dictionary: return {"windows":records.size(),"native_only":true,"view":view.statistics.duplicate(true),"pending_images":image_jobs.size(),"pending_jui":jui_jobs.size(),"last_open_us":last_open_us,"last_projection_us":last_projection_us,"last_commit_us":last_commit_us,"diagnostics":diagnostics.duplicate()}
func close() -> void:
	if closed: return
	closed=true
	DebugLog.retire(self)
	for job in image_jobs.values(): job.holder.queue_free()
	jui_jobs.clear(); state.clear(); records.clear(); image_jobs.clear(); image_ids.clear(); view.reset()
	_legacy_debug_state=null
func _exit_tree() -> void: close()
