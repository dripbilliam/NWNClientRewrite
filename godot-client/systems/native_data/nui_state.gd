extends RefCounted
# Connection-owned raw NUI data. No projected controls or JS layout state.
const UNDEFINED: StringName=&"__native_nui_missing__"
const BindObservers=preload("res://systems/native_data/nui_bind_observers.gd")
const LayoutTargets=preload("res://systems/native_data/nui_layout_targets.gd")
const LayoutErrors=preload("res://systems/native_data/nui_layout_errors.gd")
const LAYOUT_ERROR_TITLE := "Error layoutupdate"
const LAYOUT_CONSTRUCTION_ERROR_TITLE := "Error constructing window from json"
const LAYOUT_TARGET_MISSING := "NuiSetLayout failed: element id '%s' not found"
const LAYOUT_TARGET_NOT_GROUP := "NuiSetLayout failed: targeted element id '%s' not a single group"
var windows: Dictionary={}
var version:=0
var serial:=0
var failure:=""
var observer_admission:=false
var _dirty_debug_windows: Dictionary = {}
static func missing(value: Variant) -> bool: return typeof(value)==TYPE_STRING_NAME and value==UNDEFINED
static func is_bind(value: Variant) -> bool: return value is Dictionary and value.get("bind") is String
static func value(window: Dictionary,source: Variant,index: int=-1) -> Variant:
	if not is_bind(source): return source
	var observer: BindObservers = window.get("observer")
	var found: Variant=observer.value(source,UNDEFINED) if observer != null else window.bindings.get(source.bind,UNDEFINED)
	return found[index] if index>=0 and found is Array and index<found.size() else (UNDEFINED if index>=0 and found is Array else found)
static func at(window: Dictionary,element: Dictionary,key: String,index: int=-1) -> Variant: return value(window,element.get(key,UNDEFINED),index)
static func strict_false(value: Variant) -> bool: return value is bool and not value
static func truth(value: Variant) -> bool:
	if missing(value) or value==null: return false
	if value is bool: return value
	if value is int or value is float: return value!=0 and not is_nan(float(value))
	if value is String: return not value.is_empty()
	return true
static func number(value: Variant,fallback: float=0.0) -> float:
	if missing(value): return fallback
	if value==null: return 0.0
	if value is bool: return 1.0 if value else 0.0
	if value is float or value is int: return float(value) if is_finite(float(value)) else fallback
	if value is String:
		var text: String=value.strip_edges()
		if text.is_empty(): return 0
		if text.is_valid_float(): return float(text) if is_finite(float(text)) else fallback
	return fallback
static func text(value: Variant,format: Dictionary={}) -> String:
	if value==null or missing(value): return ""
	var result:=""
	if value is float or value is int:
		if int(number(format.get("number_flags",0)))&1: result=("-%x"%(-int(value))) if value<0 else "%x"%int(value)
		elif value is float and value!=floor(float(value)): result=("%."+str(clampi(int(number(format.get("number_precision",0))),0,64))+"f")%value
		else: result=str(int(value))
	elif value is String: result=value
	elif value is bool: result="true" if value else "false"
	elif value is Dictionary and value.has("native64"): result=str(value.native64)
	elif value is Dictionary: result="[object Object]"
	else: result=str(value)
	var flags:=int(number(format.get("text_flags",0)))
	if flags&1: result=result.to_lower()
	if flags&2: result=result.to_upper()
	return result
func receive(message: Dictionary) -> bool:
	failure=""
	match str(message.kind):
		"nui-create":
			var token:=int(message.get("token",0))
			var authored: Variant = message.get("layout",{})
			if token==0 or (not observer_admission and not authored is Dictionary): failure="Invalid raw NUI window identity/layout"; return false
			version+=1; serial+=1
			var ready: bool = int(message.get("format",1)) != 0 if observer_admission else authored.has("root")
			windows[token]={"token":token,"serial":int(message.get("nativeSerial",serial)),"name":message.get("id",""),"layout":copy_value(authored),"bindings":{},"layouts":{},"version":version,"ready":ready}
			if observer_admission:
				windows[token].merge({"observer":BindObservers.new(),"layout_targets":LayoutTargets.new(),"pending_layouts":[],"pending_binds":[]})
		"nui-destroy":
			if windows.erase(int(message.token)): version+=1
		"nui-binds":
			var changed:=false
			for update in message.updates:
				if not windows.has(int(update.token)): continue
				if not update.get("bind") is String: failure="Invalid raw NUI binding name"; return false
				if observer_admission:
					var pending: Dictionary = {"bind":update.bind,"value":copy_value(update.value)}
					if message.get("stockNuiEchoComplete",false) == true: pending.stockEcho = true
					windows[int(update.token)].pending_binds.append(pending)
					continue
				windows[int(update.token)].bindings[update.bind]=copy_value(update.value); windows[int(update.token)].version=version+1; changed=true
			if changed: version+=1
		"nui-layout":
			if not windows.has(int(message.token)): return true
			if observer_admission:
				windows[int(message.token)].pending_layouts.append({"element":str(message.element),"layout":copy_value(message.layout)})
			else:
				version+=1; windows[int(message.token)].layouts[str(message.element)]=copy_value(message.layout); windows[int(message.token)].version=version
		_: return false
	return true

# This companion consumes the ordinary owner's already accepted structure.
# Only names reach it, and only while the local diagnostic is enabled.
func track_debug_window(message: Dictionary, live_windows: Dictionary) -> void:
	if message.kind=="nui-binds":
		for update: Dictionary in message.updates:
			var token:=int(update.token)
			if _debug_window_matches(token,live_windows):
				windows[token].debug_names.append(update.bind)
				_dirty_debug_windows[token]=true
		return
	var token:=int(message.get("token",0))
	match message.kind:
		"nui-create":
			var live: Dictionary=live_windows.get(token,{})
			if live.is_empty(): return
			var layout: Variant=live.layout
			windows[token]={"token":token,"serial":live.serial,"layout":layout.duplicate() if layout is Dictionary else layout,
				"bindings":{},"layouts":{},"ready":live.ready and int(message.get("format",1))!=0,
				"observer":BindObservers.new(),"layout_targets":LayoutTargets.new(),"pending_layouts":[],"debug_names":[]}
			_dirty_debug_windows[token]=true
		"nui-layout":
			if not _debug_window_matches(token,live_windows): return
			var element:=str(message.element)
			windows[token].pending_layouts.append({"element":element,"layout":live_windows[token].layouts[element]})
			_dirty_debug_windows[token]=true
		"nui-destroy":
			retire_debug_window(token)

func retire_debug_window(token: int) -> void:
	windows.erase(token)
	_dirty_debug_windows.erase(token)

func prepare_debug_resource(live: Dictionary) -> void:
	var token: int=live.token
	var window: Dictionary=windows.get(token,{})
	if window.is_empty() or int(window.serial)!=int(live.serial): return
	var layout: Variant=live.layout
	window.layout=layout.duplicate() if layout is Dictionary else layout
	window.ready=true
	_dirty_debug_windows[token]=true

func flush_debug_windows(live_windows: Dictionary, enabled: bool) -> int:
	if _dirty_debug_windows.is_empty(): return 0
	var absent:=0
	for token: int in _dirty_debug_windows.keys():
		_dirty_debug_windows.erase(token)
		if not _debug_window_matches(token,live_windows):
			windows.erase(token)
			continue
		var window: Dictionary=windows[token]
		if not window.ready:
			if not enabled: window.debug_names.clear()
			continue
		if _prepare_observed_layout(window) and enabled:
			var observer: BindObservers=window.observer
			for name: String in window.debug_names:
				if observer.admission(name)==BindObservers.Admission.ABSENT: absent+=1
		window.pending_layouts.clear()
		window.debug_names.clear()
	return absent

func _debug_window_matches(token: int, live_windows: Dictionary) -> bool:
	return windows.has(token) and live_windows.has(token) and windows[token].serial==live_windows[token].serial

func flush_observer_admission() -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if not observer_admission: return events
	for window: Dictionary in windows.values():
		if not window.ready: continue
		if window.has("observers_ready") and window.pending_layouts.is_empty() and window.pending_binds.is_empty(): continue
		if not _prepare_observed_layout(window):
			window.pending_layouts.clear()
			window.pending_binds.clear()
			continue
		var observer: BindObservers = window.observer
		for update: Dictionary in window.pending_binds:
			match observer.admission(update.bind):
				BindObservers.Admission.ACTIVE:
					observer.receive_value(update.bind,update.value)
					version+=1; window.version=version
				BindObservers.Admission.ABSENT:
					var payload := {"bind":update.bind,"value":update.value}
					var emission := {"token":window.token,"serial":window.serial,"event":{"type":"unknown-bind","element":"_window_","index":-1,"payload":payload}}
					if update.get("stockEcho",false) == true: emission.stockEcho = true
					events.append(emission)
		window.pending_binds.clear()
	return events

func _prepare_observed_layout(window: Dictionary) -> bool:
	var observer: BindObservers = window.observer
	var targets: LayoutTargets = window.layout_targets
	if not window.has("observers_ready"):
		var error := LayoutErrors.window_error(window.layout)
		if not error.is_empty():
			_reset_observed_layout(window,error,LAYOUT_CONSTRUCTION_ERROR_TITLE)
			return false
		if window.layout.root is Dictionary and window.layout.root.get("type") != "group":
			window.layout.root=_observed_root(window.layout.root,false)
		window.observers_ready=observer.refresh(window.layout,window.layout.root,true)
		if window.observers_ready: targets.reset(window.layout.root)
	if not window.observers_ready: return false
	for update: Dictionary in window.pending_layouts:
		var selectors: Variant = [] if update.element == "_window_" else targets.path(update.element)
		if selectors == null:
			_reset_observed_layout(window,LAYOUT_TARGET_MISSING % update.element)
			return false
		var next: Dictionary = window.layout.duplicate(true)
		var target := targets.resolve(next.root,selectors)
		if target.get("type") != "group":
			_reset_observed_layout(window,LAYOUT_TARGET_NOT_GROUP % update.element)
			return false
		var error := LayoutErrors.body_error(update.layout)
		if not error.is_empty():
			_reset_observed_layout(window,"NuiSetLayout failed: " + error)
			return false
		target.children=[update.layout]
		if not observer.refresh(next, next.root): return false
		targets.replace_child(selectors,update.layout)
		window.layout=next
		version+=1; window.version=version
	window.pending_layouts.clear()
	return true

func _reset_observed_layout(window: Dictionary, report: String, title := LAYOUT_ERROR_TITLE) -> void:
	var geometry: Variant = at(window,window.layout,"geometry") if window.layout is Dictionary else null
	var layout := {"title":title, "root":_observed_root({"type":"text","value":report},true)}
	# Stock rebuilds the scripted property owner and root on the same
	# physical window. Keep the existing rectangle without its old bind.
	if geometry is Dictionary: layout.geometry=copy_value(geometry)
	var observer: BindObservers = window.observer
	window.observers_ready=observer.refresh(layout,layout.root,true)
	window.layout_targets.reset(layout.root)
	window.layout=layout
	window.layouts.clear()
	version+=1; window.version=version

static func _observed_root(child: Dictionary, border: bool) -> Dictionary:
	return {"type":"group","border":border,"scrollbars":4,"children":[child]}

static func copy_value(value: Variant) -> Variant: return value.duplicate(true) if value is Array or value is Dictionary else value
func local_bind(token: int,key: String,content: Variant,source: Dictionary={}) -> bool:
	if not windows.has(token): return false
	var window: Dictionary=windows[token]
	var observer: BindObservers=window.get("observer")
	var copied: Variant=copy_value(content)
	if observer == null:
		window.bindings[key]=copied
	elif source.is_empty() or not observer.edit_value(source,copied):
		return false
	version+=1; window.version=version
	return true
func clear() -> void: windows.clear(); version+=1

static func equal(left: Variant,right: Variant) -> bool:
	var a:=typeof(left); var b:=typeof(right)
	if a in [TYPE_INT,TYPE_FLOAT] and b in [TYPE_INT,TYPE_FLOAT]: return float(left)==float(right)
	return left==right if a==b else false
