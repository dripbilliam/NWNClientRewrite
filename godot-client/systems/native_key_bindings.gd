extends Node
# Replacement preferences and pending edits. Original action IDs/defaults and
# table policy come from Keymap; editable36-slot hotbars are a user extension.
signal changed
signal capture_changed(active: bool)
signal gameplay_suspension_changed(active: bool)
signal edited
signal cancel_requested
signal screen_capture_requested
signal highlight_changed(enabled: bool)
signal highlight_refresh_requested
signal nearby_conflicts_changed
signal target_conflicts_changed
const Rules=preload("res://systems/native_data/keymap_rules.gd")
const Highlight=preload("res://systems/native_data/tooltip_highlight.gd")
const TooltipPreferences=preload("res://systems/native_data/tooltip_preferences.gd")
const SHIFT:=1
const CTRL:=2
const ALT:=4
const META:=8
const MOUSE_SHORTCUT_BUTTONS := [MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2]
const NEARBY_CONFLICT_COLOR := Color(1.0, 0.72, 0.31)
const DRIVE_ACTIONS := [87, 88, 89, 90, 91, 92, 93]
# These standard actions have an installed gameplay input owner.
const SUPPORTED_ACTIONS := [37,38,39,40,41,42,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69,70,71,73,74,87,88,89,90,91,92,93,94,96,97,100,102,103,104,105,106,107]
const NATIVE_KEYS=[KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN,KEY_PAGEUP,KEY_PAGEDOWN,KEY_KP_SUBTRACT,KEY_KP_ADD,KEY_PRINT,KEY_INSERT,KEY_DELETE,KEY_HOME,KEY_END,KEY_KP_0,KEY_KP_1,KEY_KP_2,KEY_KP_3,KEY_KP_4,KEY_KP_5,KEY_KP_6,KEY_KP_7,KEY_KP_8,KEY_KP_9,KEY_KP_PERIOD,KEY_KP_MULTIPLY,KEY_KP_DIVIDE,KEY_KP_ENTER,KEY_APOSTROPHE,KEY_TAB,KEY_BACKSPACE,KEY_BRACKETLEFT,KEY_BRACKETRIGHT,KEY_BACKSLASH,KEY_SEMICOLON,KEY_QUOTELEFT,KEY_COMMA,KEY_PERIOD,KEY_SLASH,KEY_SPACE,KEY_A,KEY_B,KEY_C,KEY_D,KEY_E,KEY_F,KEY_G,KEY_H,KEY_I,KEY_J,KEY_K,KEY_L,KEY_M,KEY_N,KEY_O,KEY_P,KEY_Q,KEY_R,KEY_S,KEY_T,KEY_U,KEY_V,KEY_W,KEY_X,KEY_Y,KEY_Z]
var path:=""
var table: Dictionary={}
var language:=0
var active: Dictionary={}
var pending: Dictionary={}
var bindings_ready:=false
var closed:=false
var capturing:=false
var gameplay_shortcuts_suspended:=false
var gameplay_capture_query: Callable
var capture_kind:=""
var capture_index:=-1
var revision:=0
var failure:=""
var highlight_policy:=Highlight.new()
var highlighted:=false
var highlight_key:=0
var _highlight_suppressed:=false
var keyhole_toggle: Callable
var nearby_shortcut_claims: Callable
var _nearby_advisory_enabled := false
var _nearby_advisory: Dictionary = {}
var target_shortcut_claims: Callable
var _target_advisory_enabled := false
var _target_advisory: Dictionary = {}
func _ready() -> void:
	get_viewport().gui_focus_changed.connect(highlight_focus)
	get_window().focus_exited.connect(clear_highlight)
	set_process(false)
func highlight_focus(control: Control) -> void:
	if control is LineEdit or control is TextEdit or (is_instance_valid(control) and control.get_meta(&"alloy_edit", false)): clear_highlight()
func apply_highlight(value: int) -> void:
	if value<0: return
	var previous:=highlighted; highlighted=bool(value)
	var viewport:=get_viewport()
	if is_instance_valid(viewport) and viewport.has_meta("native_tooltip_router"):
		var router: Object=viewport.get_meta("native_tooltip_router").get_ref()
		if is_instance_valid(router) and not router.closed: router.instant_mode(highlighted)
	if highlighted!=previous: highlight_changed.emit(highlighted)
	set_process(highlight_policy.held!=0)
func set_highlight_suppressed(suppressed: bool) -> void:
	if suppressed==_highlight_suppressed:return
	_highlight_suppressed=suppressed
	if suppressed:clear_highlight()
func clear_highlight() -> void:
	highlight_key=0; highlight_policy.clear(); apply_highlight(0)
func _process(_delta: float) -> void:
	var value:=highlight_policy.advance(Time.get_ticks_msec())
	if value<0:return
	apply_highlight(value)
	highlight_refresh_requested.emit()
func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or blocked(): return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false)): return
	if action_matches(94,event):
		screen_capture_requested.emit()
		get_viewport().set_input_as_handled()
		return
	if keyhole_toggle.is_valid() and action_matches(108,event) and keyhole_toggle.call():
		get_viewport().set_input_as_handled()
		return
	if _highlight_suppressed or not action_matches(97,event): return
	highlight_key=physical(event)
	apply_highlight(highlight_policy.key(true,Time.get_ticks_msec(),TooltipPreferences.doubletap_ms))
	get_viewport().set_input_as_handled()
func configure(storage: String) -> void: path=storage
static func physical(event: InputEventKey) -> int: return int(event.physical_keycode) if event.physical_keycode!=0 else int(event.keycode)
static func chord(event: InputEventKey) -> Dictionary:
	return {"key":physical(event),"modifiers":(SHIFT if event.shift_pressed else 0)|(CTRL if event.ctrl_pressed else 0)|(ALT if event.alt_pressed else 0)|(META if event.meta_pressed else 0)}
static func native_key(code: int) -> int:
	if code>=40 and code<=104: return int(NATIVE_KEYS[code-40])
	if code>=12 and code<=23: return KEY_F1+code-12
	if code>=30 and code<=39: return KEY_0+code-30
	return KEY_ESCAPE if code==10 else KEY_ENTER if code==11 else 0
static func native_chord(binding: int) -> Dictionary:
	return {"key":native_key(binding&255),"modifiers":SHIFT if binding>>8==2 else CTRL if binding>>8==3 else 0}
static func hotbar_defaults() -> Array:
	var rows: Array=[]
	for index in 36: rows.append({"key":KEY_F1+index%12,"modifiers":CTRL if index>=24 else SHIFT if index>=12 else 0})
	return rows
static func valid_chord(value: Variant) -> bool:
	if not value is Dictionary or not value.get("key") is int or not value.get("modifiers") is int: return false
	var key:=int(value.key)
	return key>=0 and key<(1<<23) and key not in [KEY_ESCAPE,KEY_SHIFT,KEY_CTRL,KEY_ALT,KEY_META] and int(value.modifiers)>=0 and int(value.modifiers)<=15 and (key!=0 or int(value.modifiers)==0)
static func token(value: Dictionary) -> String: return str(int(value.key))+":"+str(int(value.modifiers))
func profile() -> Dictionary:
	var saved:=ConfigFile.new(); var normal: Dictionary={}; var hotbar: Array=hotbar_defaults()
	if not path.is_empty() and saved.load(path)==OK:
		for action in range(Rules.FIRST,Rules.LAST+1):
			var name:="Action"+str(action)
			if saved.has_section_key("Keymapping",name): normal[name]=str(saved.get_value("Keymapping",name))
		for index in 36:
			var value: Variant=saved.get_value("HotbarKeymapping","Slot"+str(index),hotbar[index])
			if valid_chord(value): hotbar[index]={"key":int(value.key),"modifiers":int(value.modifiers)}
	return {"normal":normal,"hotbar":hotbar}
func install(source: Dictionary,locale: int=0) -> void:
	retire(); table=source; language=locale; failure=""
	var saved:=profile(); var normal:=Rules.populate(table,language,saved.normal)
	bindings_ready=not table.get("rowLabels",[]).is_empty() and normal.errors.is_empty()
	if not bindings_ready: failure="Active Keymap.2DA is unavailable" if normal.errors.is_empty() else str(normal.errors); return
	active={"normal":normal,"hotbar":saved.hotbar}; changed.emit()
func begin() -> int:
	retire()
	if bindings_ready and not closed: pending=active.duplicate(true)
	return revision
func defaults(ticket: int) -> void:
	if not valid_transaction(ticket): return
	stop_capture(); pending={"normal":Rules.populate(table,language,{},true),"hotbar":hotbar_defaults()}; edited.emit()
func valid_transaction(ticket: int) -> bool: return bindings_ready and not closed and ticket==revision and not pending.is_empty()
# The game owns its editable keymap and the localized descriptions of pending
# changes. Both startup choices read the same transaction, including advisories.
func settings_rows(page: int, text) -> Array:
	var rows := []
	for row in pending.normal.rows:
		if int(row.page) == page:
			rows.append({"kind":"normal", "index":int(row.action), "text":text.raw({"strRef":int(row.strRef)})})
	if page == 1:
		rows.append({"kind":"heading", "text":"Hotbar key bindings"})
		for index in 36:
			rows.append({"kind":"hotbar", "index":index, "text":hotbar_slot_caption(index)})
	return rows

func settings_entry(kind: String, index: int, text, advisories: Dictionary) -> Dictionary:
	var resolve := func(ref): return text.raw({"strRef":ref})
	var disabled := kind == "normal" and not supports_configurable_action(index)
	var capture := capturing and capture_kind == kind and capture_index == index
	var label: String = Rules.key_label(int(pending.normal.values.get(index, 0)), resolve) if kind == "normal" else caption(pending.hotbar[index], resolve)
	# Key names are one line. The installed Right Arrow TLK entry ends in CRLF.
	label = label.trim_suffix("\n").trim_suffix("\r")
	var tooltip := "This action is not available in the native client yet." if disabled else "Click to bind. Right-click to clear." if kind == "hotbar" else "Click to bind."
	var conflicts: Array = [] if disabled else advisories.get(kind + ":" + str(index), [])
	if not conflicts.is_empty():
		var shortcuts: PackedStringArray = []
		for conflict in conflicts:
			var shortcut := caption(conflict.chord, resolve)
			var priority := "takes priority" if conflict.enabled else "will take priority if you enable " + str(conflict.feature)
			shortcuts.append("%s (%s) %s during gameplay." % [conflict.name, shortcut, priority])
		tooltip += "\n\n%s\nThis binding is still saved." % "\n".join(shortcuts)
		label = "! " + label
	return {"disabled":disabled, "capturing":capture, "conflict":not conflicts.is_empty(),
		"binding":"" if capture else label, "tooltip":tooltip}

func start_capture(kind: String,index: int,ticket: int) -> bool:
	if not valid_transaction(ticket) or kind not in ["normal","hotbar"]: return false
	if kind=="hotbar" and (index<0 or index>=36): return false
	if kind=="normal" and not pending.normal.rows.any(func(row):return int(row.action)==index): return false
	clear_highlight(); stop_capture(); capture_kind=kind; capture_index=index; capturing=true; capture_changed.emit(true); edited.emit(); return true
func stop_capture() -> void:
	var was:=capturing; capturing=false; capture_kind=""; capture_index=-1
	if was: capture_changed.emit(false)
func assign(kind: String,index: int,value: Dictionary,ticket: int) -> bool:
	if not valid_transaction(ticket) or not valid_chord(value) or int(value.key)==0: return false
	var native:=0
	if kind=="normal":
		var at:=NATIVE_KEYS.find(int(value.key))
		if at<0 or int(value.modifiers)!=0 or not pending.normal.rows.any(func(row):return int(row.action)==index): return false
		native=at+40
	elif kind!="hotbar" or index<0 or index>=36: return false
	if kind=="normal":
		# Stock capture compares the complete encoded value on all four pages.
		pending.normal=Rules.assign(pending.normal,index,native)
	else:
		for row in pending.normal.rows:
			if native_chord(int(row.binding))==value: row.binding=0; pending.normal.values[int(row.action)]=0
	for slot in 36:
		if pending.hotbar[slot]==value: pending.hotbar[slot]={"key":0,"modifiers":0}
	if kind=="hotbar": pending.hotbar[index]={"key":int(value.key),"modifiers":int(value.modifiers)}
	stop_capture(); edited.emit(); return true
func unbind(kind: String,index: int,ticket: int) -> bool:
	if not valid_transaction(ticket): return false
	if kind=="hotbar" and index>=0 and index<36: pending.hotbar[index]={"key":0,"modifiers":0}
	elif kind=="normal" and pending.normal.values.has(index):
		pending.normal.values[index]=0
		for row in pending.normal.rows:
			if int(row.action)==index: row.binding=0
	else: return false
	stop_capture(); edited.emit(); return true
func commit(ticket: int) -> bool:
	if not valid_transaction(ticket): return false
	stop_capture(); failure=""
	var writes:=Rules.writes(pending.normal)
	var saved:=ConfigFile.new()
	if not path.is_empty():
		var loaded:=saved.load(path)
		if loaded not in [OK,ERR_FILE_NOT_FOUND]: failure="Key preferences could not be read"; return false
		for name in writes: saved.set_value("Keymapping",name,writes[name])
		for index in 36: saved.set_value("HotbarKeymapping","Slot"+str(index),pending.hotbar[index])
		var target:=ProjectSettings.globalize_path(path)
		var temporary:=target+".%d.keys.tmp"%OS.get_process_id()
		var error:=saved.save(temporary)
		if error==OK: error=DirAccess.rename_absolute(temporary,target)
		if error!=OK:
			if FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
			failure="Key preferences could not be saved"; return false
	# OK refreshes input from the saved mapping. Raw Defaults can show a
	# duplicate on two rows, but input and a reopened editor keep the first.
	clear_highlight(); active={"normal":Rules.populate(table,language,writes),"hotbar":pending.hotbar.duplicate(true)}
	pending.clear(); revision+=1; changed.emit(); return true
func retire() -> void:
	clear_highlight(); stop_capture(); pending.clear(); revision+=1
func set_gameplay_shortcuts_suspended(value: bool) -> void:
	if gameplay_shortcuts_suspended==value: return
	gameplay_shortcuts_suspended=value
	if value: clear_highlight()
	gameplay_suspension_changed.emit(value)
func blocked() -> bool:
	return closed or not bindings_ready or capturing or gameplay_shortcuts_suspended \
		or (gameplay_capture_query.is_valid() and gameplay_capture_query.call())
static func hotbar_page(event: InputEventKey, selected_page: int=0) -> int:
	# Godot's Windows backend omits each modifier's own flag on its key edge.
	var key:=physical(event)
	var ctrl_held:=event.pressed if key==KEY_CTRL else event.ctrl_pressed
	var shift_held:=event.pressed if key==KEY_SHIFT else event.shift_pressed
	if ctrl_held: return 2
	if shift_held: return 1
	return clampi(selected_page,0,2)
func hotbar_index(event: InputEventKey,page: int=0) -> int:
	if blocked() or _enhancement_claims(event): return -1
	return _mapped_hotbar_index(event, page)

func _mapped_hotbar_index(event: InputEventKey, page: int = 0) -> int:
	return _hotbar_index_for_mapping(event, page, active.hotbar)

static func _hotbar_index_for_mapping(event: InputEventKey, page: int, hotbar: Array) -> int:
	var value:=chord(event); var defaults_list:=hotbar_defaults()
	# An explicit custom chord wins over the original active-page F-key alias.
	for index in 36:
		if hotbar[index]!=defaults_list[index] and int(hotbar[index].key)!=0 and hotbar[index]==value: return index
	var key:=int(value.key)
	if key>=KEY_F1 and key<=KEY_F12 and not event.alt_pressed and not event.meta_pressed:
		var index: int=hotbar_page(event,page)*12+key-KEY_F1
		if hotbar[index]==defaults_list[index]: return index
		return -1
	for index in 36:
		if int(hotbar[index].key)!=0 and hotbar[index]==value: return index
	return -1
func _enhancement_claims(event: InputEventKey) -> bool:
	return (nearby_shortcut_claims.is_valid() and nearby_shortcut_claims.call(event)) \
		or (target_shortcut_claims.is_valid() and target_shortcut_claims.call(event))

func action_matches(action: int,event: InputEventKey,movement: bool=false) -> bool:
	if blocked() or _enhancement_claims(event) or _mapped_hotbar_index(event)>=0: return false
	return _matches_normal(int(active.normal.values.get(action,0)), chord(event), movement)

static func _matches_normal(binding: int, value: Dictionary, movement: bool) -> bool:
	if binding <= 0 or not Rules.remappable(binding): return false
	var wanted := native_chord(binding)
	var modifiers := int(value.modifiers)
	if movement and int(wanted.modifiers) == 0: modifiers &= ~SHIFT
	return int(wanted.key) == int(value.key) and int(wanted.modifiers) == modifiers

static func mouse_shortcut_chord(value: Variant) -> Dictionary:
	if value is Dictionary and value.get("mouse_button") is int and value.mouse_button in MOUSE_SHORTCUT_BUTTONS:
		var modifiers: Variant = value.get("modifiers")
		if modifiers is int and modifiers >= 0 and modifiers <= 15:
			return {"mouse_button": value.mouse_button, "modifiers": modifiers}
	return {}

func set_nearby_shortcut_advisory(enabled: bool, values: Dictionary) -> void:
	var assignments: Dictionary = {}
	for role in ["use", "cycle"]:
		var value: Variant = values.get(role)
		if valid_chord(value) and int(value.key) != 0:
			assignments[role] = {"key": int(value.key), "modifiers": int(value.modifiers)}
		else:
			var mouse_chord := mouse_shortcut_chord(value)
			if not mouse_chord.is_empty(): assignments[role] = mouse_chord
	if enabled == _nearby_advisory_enabled and assignments == _nearby_advisory: return
	_nearby_advisory_enabled = enabled
	_nearby_advisory = assignments
	nearby_conflicts_changed.emit()
	edited.emit()

func nearby_advisory_enabled() -> bool:
	return _nearby_advisory_enabled

func set_target_shortcut_advisory(enabled: bool, values: Dictionary) -> void:
	var assignments: Dictionary = {}
	for role in ["hostile", "all", "clear", "lock"]:
		var value: Variant = values.get(role)
		if valid_chord(value) and int(value.key) not in [0, KEY_TAB]:
			assignments[role] = {"key": int(value.key), "modifiers": int(value.modifiers)}
		else:
			var mouse_chord := mouse_shortcut_chord(value)
			if not mouse_chord.is_empty(): assignments[role] = mouse_chord
	if enabled == _target_advisory_enabled and assignments == _target_advisory: return
	_target_advisory_enabled = enabled
	_target_advisory = assignments
	target_conflicts_changed.emit()
	edited.emit()

func claims_world_shortcut_chord(value: Dictionary) -> bool:
	return (_nearby_advisory_enabled and _nearby_advisory.values().has(value)) \
		or (_target_advisory_enabled and _target_advisory.values().has(value))

func nearby_roles_for_chord(value: Dictionary) -> PackedStringArray:
	var roles: PackedStringArray = []
	for role: String in _nearby_advisory:
		if value == _nearby_advisory[role]: roles.append(nearby_role_caption(role))
	return roles

static func nearby_role_caption(role: String) -> String:
	return "Nearby Interact" if role == "use" else "Cycle Nearby Targets"

static func hotbar_slot_caption(index: int) -> String:
	return "Hotbar %d · Slot %d" % [index / 12 + 1, index % 12 + 1]

func supports_configurable_action(action: int) -> bool:
	return action in SUPPORTED_ACTIONS or (action == 108 and keyhole_toggle.is_valid())

func conflicts_for_nearby(value: Dictionary, mapping: Dictionary = {}) -> Array[Dictionary]:
	var conflicts: Array[Dictionary] = []
	if not valid_chord(value) or int(value.key) == 0: return conflicts
	if mapping.is_empty(): mapping = active
	if not mapping.has_all(["normal", "hotbar"]): return conflicts

	# F-key aliases follow the current bank, so list each slot the chord can
	# claim across all selected banks. Custom slots use the normal precedence.
	var event := InputEventKey.new()
	event.physical_keycode = int(value.key)
	event.shift_pressed = bool(int(value.modifiers) & SHIFT)
	event.ctrl_pressed = bool(int(value.modifiers) & CTRL)
	event.alt_pressed = bool(int(value.modifiers) & ALT)
	event.meta_pressed = bool(int(value.modifiers) & META)
	var slots: Array[int] = []
	for page in 3:
		var slot := _hotbar_index_for_mapping(event, page, mapping.hotbar)
		if slot >= 0 and slot not in slots:
			slots.append(slot)
			conflicts.append({"kind": "hotbar", "index": slot})

	# Stock dispatch checks hotbar bank zero before it tests a game action.
	if _hotbar_index_for_mapping(event, 0, mapping.hotbar) >= 0: return conflicts
	for row in mapping.normal.rows:
		var index := int(row.action)
		var binding := int(mapping.normal.values.get(index, 0))
		if supports_configurable_action(index) and _matches_normal(binding, value, index in DRIVE_ACTIONS):
			conflicts.append({"kind": "normal", "index": index, "strRef": int(row.strRef)})
	return conflicts

func enhancement_advisory_rows(mapping: Dictionary) -> Dictionary:
	var rows: Dictionary = {}
	for role: String in _nearby_advisory:
		_add_advisories(rows, mapping, _nearby_advisory[role], nearby_role_caption(role),
			_nearby_advisory_enabled, "Nearby Interaction")
	const TARGET_ROLES := {"hostile": "Cycle hostile targets", "all": "Cycle all targets", "clear": "Clear target", "lock": "Lock or unlock target"}
	for role: String in _target_advisory:
		var value: Dictionary = _target_advisory[role]
		if _nearby_advisory_enabled and not nearby_roles_for_chord(value).is_empty(): continue
		_add_advisories(rows, mapping, value, TARGET_ROLES[role], _target_advisory_enabled, "Target Selection")
	return rows

func _add_advisories(rows: Dictionary, mapping: Dictionary, value: Dictionary, label: String, enabled: bool, feature: String) -> void:
	for conflict in conflicts_for_nearby(value, mapping):
		var id := "%s:%d" % [conflict.kind, conflict.index]
		if not rows.has(id): rows[id] = []
		rows[id].append({"name": label, "chord": value, "enabled": enabled, "feature": feature})
func action(event: InputEventKey,allowed: Array,movement: bool=false) -> int:
	for id in allowed:
		if action_matches(int(id),event,movement): return int(id)
	return -1
func caption(value: Dictionary,resolve: Callable) -> String:
	return chord_caption(value, resolve)

static func chord_caption(value: Dictionary, resolve: Callable) -> String:
	var mouse := mouse_shortcut_chord(value)
	var key := int(value.get("key", 0))
	if key == 0 and mouse.is_empty(): return ""
	var at := NATIVE_KEYS.find(key)
	var ref := Rules.label_ref(at + 40) if at >= 0 else -1
	var label := str(resolve.call(ref)).strip_edges() if ref >= 0 and resolve.is_valid() else ""
	if not mouse.is_empty(): label = "Mouse 4" if mouse.mouse_button == MOUSE_BUTTON_XBUTTON1 else "Mouse 5"
	var modifiers := int(value.modifiers)
	var parts: PackedStringArray = []
	if modifiers & CTRL: parts.append(_modifier_caption(resolve, 52917, "Ctrl"))
	if modifiers & ALT: parts.append("Alt")
	if modifiers & SHIFT: parts.append(_modifier_caption(resolve, 52919, "Shift"))
	if modifiers & META: parts.append("Meta")
	parts.append(label if not label.is_empty() else OS.get_keycode_string(key))
	return " + ".join(parts)

static func _modifier_caption(resolve: Callable, ref: int, fallback: String) -> String:
	var label := str(resolve.call(ref)).strip_edges() if resolve.is_valid() else ""
	return label if not label.is_empty() else fallback
func _input(event: InputEvent) -> void:
	if not event is InputEventKey: return
	# Observe owned release before a text widget can consume it. Do not take
	# that event away from the GUI; focus/capture retirement clears ownership.
	if not event.pressed and physical(event)==highlight_key:
		highlight_key=0; apply_highlight(highlight_policy.key(false,Time.get_ticks_msec(),TooltipPreferences.doubletap_ms))
	if not capturing: return
	get_viewport().set_input_as_handled()
	if not event.pressed or event.echo: return
	if physical(event)==KEY_ESCAPE: cancel_requested.emit(); return
	var value:=chord(event)
	if capture_kind=="normal": value.modifiers=0
	assign(capture_kind,capture_index,value,revision)
func snapshot() -> Dictionary:
	return {"ready":bindings_ready,"capturing":capturing,"pending":not pending.is_empty(),"revision":revision,"failure":failure,"hotbar_slots":active.get("hotbar",[]).size(),"highlight":{"enabled":highlighted,"held":highlight_policy.held,"phase":highlight_policy.phase,"doubletap_ms":TooltipPreferences.doubletap_ms},"native_only":true,"full_key_settings_parity":false}
func close() -> void:
	if closed: return
	retire(); closed=true; bindings_ready=false; active.clear(); table={}
func _exit_tree() -> void: close()
