extends Node

const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Model = preload("res://systems/native_data/quickcast_spells.gd")
const QuickcastPanel = preload("res://systems/quickcast_panel.gd")
const Radial = preload("res://systems/server_radial.gd")
const Bindings = preload("res://systems/native_key_bindings.gd")
const ALL_READY := "All ready spells"
const CUSTOM := "Unsaved layout"
const CAST_TIMEOUT_MS := 12000

var desktop
var storage := ""
var path := "user://native-quickcast.cfg"
var enabled := false
var compatibility := false
var identity := ""
var panel: QuickcastPanel
var wheel: Radial
var chord: Dictionary = {}
var layouts: Dictionary = {}
var layout_name := ALL_READY
var layout_slots: Array[Dictionary] = []
var rows: Dictionary = {}
var ready_rows: Array[Dictionary] = []
var source_signatures: Array = []
var picked: Dictionary = {}
var variant := -1
var slot_index := -1
var capture := false
var status := ""
var pages: Array[Dictionary] = []
var wheel_slots: Dictionary = {}
var wheel_scope: Array = []
var wheel_view := 0
var aiming: Dictionary = {}
var pending: Dictionary = {}
var serial := 0
var next_poll := 0
var row_revision := 0
var presentation: Array = []
var target_selection_query: Callable

func configure(owner, window_storage: String) -> void:
	desktop = owner
	storage = window_storage
	set_process(false)
	set_process_input(false)

func scope() -> Array: return [desktop.generation, desktop.area_id, desktop.actor_id]

func set_enabled(value: bool) -> void:
	enabled = value
	if is_instance_valid(desktop.book): desktop.book.quickcast_button.visible = enabled
	if not enabled: retire()

func set_identity(value: String) -> void:
	if identity == value: return
	retire()
	identity = value
	chord = {}
	layouts.clear()
	layout_name = ALL_READY
	layout_slots.clear()
	if identity.is_empty(): return
	var config := ConfigFile.new()
	if config.load(path) != OK: return
	var saved: Variant = config.get_value(identity.sha256_text(), "layout", {})
	if not saved is Dictionary: return
	var key_data: Variant = saved.get("chord")
	if key_data is Dictionary and valid_chord(key_data): chord = key_data
	var saved_layouts: Variant = saved.get("layouts")
	if saved_layouts is Dictionary:
		for name in saved_layouts.keys().slice(0, Model.MAX_LAYOUTS):
			if name is String and usable_name(name): layouts[name] = Model.normalize_layout(saved_layouts[name])
	var last := str(saved.get("selected", ALL_READY))
	if layouts.has(last): select_layout(last)

func persist() -> bool:
	if identity.is_empty():
		status = "A saved character is required to keep this layout."
		return false
	var config := ConfigFile.new()
	var error := config.load(path)
	if error != OK and error != ERR_FILE_NOT_FOUND:
		status = "Could not read the saved Quickcast layouts."
		return false
	config.set_value(identity.sha256_text(), "layout", {"chord":chord, "layouts":layouts, "selected":layout_name})
	var output := path + ".tmp"
	if config.save(output) != OK or DirAccess.rename_absolute(output, path) != OK:
		status = "Could not save the Quickcast layout."
		return false
	return true

func usable_name(name: String) -> bool:
	return not name.is_empty() and name.length()<=35 and name not in [ALL_READY, CUSTOM]

func session_ready() -> bool:
	return enabled and not desktop.closed and is_instance_valid(desktop.owner_ui) and desktop.owner_ui.presentation_admitted \
		and desktop.owner_ui.tables_ready and not desktop.owner_ui.playing_options_active and not desktop.actor().is_empty()

func modal_ready() -> bool:
	if desktop.owner_ui.alloy_party and (desktop.radial_active() or desktop.owner_ui.inventory.item_context.active()): return false
	var order = desktop.action_pointer_order()
	return not is_instance_valid(order) or not order.has_live_top()

func open_panel() -> void:
	if not session_ready() or not modal_ready(): return
	if not is_instance_valid(panel):
		panel = QuickcastPanel.new()
		desktop.owner_ui.controls.add_child(panel)
		panel.setup(storage)
		panel.request.connect(panel_input)
		panel.visibility_changed.connect(func():
			if not panel.visible:
				capture = false
				set_process_input(false)
			_update_poll())
	panel.show()
	panel.move_to_front()
	panel._clamp()
	refresh()
	paint()

func _update_poll() -> void:
	set_process(enabled and (not pending.is_empty() or is_instance_valid(panel) and panel.visible))

func _process(_delta: float) -> void:
	if Time.get_ticks_msec() < next_poll: return
	next_poll = Time.get_ticks_msec()+200
	if not session_ready():
		if desktop.actor().is_empty(): retire()
		return
	refresh()
	observe_cast()
	paint()

func refresh() -> void:
	if not session_ready(): return
	var actor: Dictionary = desktop.actor()
	var player: Dictionary = actor.get("playerState", {})
	var source := [scope(), desktop.rules.text.revision, actor.get("replicated", {}).get("stats", {}), desktop.rules.feats(actor),
		actor.get("clientAbilityCache",{}),player.get("abilities",{}),player.get("spellbooks", {}),
		player.get("playerFlags", 0), player.get("fields9E8", [])]
	if source != source_signatures:
		source_signatures = source.duplicate(true)
		row_revision += 1
		rows = Model.menus(actor, desktop.rules, desktop.spell_rules)
		ready_rows.assign(rows.values().filter(func(row: Dictionary) -> bool: return bool(row.available)))
		ready_rows.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:
			return int(a.level)<int(b.level) if a.level!=b.level else str(a.label).naturalnocasecmp_to(str(b.label))<0)

func _branches(entry: Dictionary) -> Array[Dictionary]:
	var choices: Array[Dictionary] = []
	if entry.is_empty(): return choices
	if entry.children.is_empty(): choices.append(entry)
	else:
		for child: Dictionary in entry.children: choices.append_array(_branches(child))
	return choices

func _picker_entries(row: Dictionary) -> Array[Dictionary]:
	var choices := _branches(row)
	if not row.is_empty() and not row.children.is_empty(): choices.push_front(row)
	return choices

func paint() -> void:
	if not is_instance_valid(panel) or not panel.visible: return
	var next := [row_revision, picked, variant, slot_index, compatibility, status, capture, chord, layout_slots,
		layouts.keys(),layout_name,pending.is_empty(),aiming.is_empty()]
	if next==presentation: return
	presentation = next.duplicate(true)
	var ready: Array = []
	for row in ready_rows:
		var target_types := Model.compatible_types(row) if compatibility else ""
		var hint := " · "+target_types if not target_types.is_empty() else ""
		ready.append({"caption":"%s  ·  %s" % [row.label, Model.ready_label(row)],
			"tooltip":"%s %d%s" % [row.className, row.level, hint]})
	var slots: Array = []
	for slot in layout_slots:
		var current := Model.entry(rows, slot)
		var available := bool(current.get("available", false))
		var name := str(current.get("label", slot.label))
		slots.append({"caption":name if available else name+" (unavailable)", "available":available,
			"tooltip":Model.compatible_types(current) if compatibility else ""})
	var names: Array = [ALL_READY] + layouts.keys()
	if layout_name == CUSTOM: names.append(CUSTOM)
	panel.show_lists(ready, slots, names, layout_name, slot_index)
	var ready_selected := ready_rows.find_custom(func(row: Dictionary) -> bool: return row.key==picked.get("key"))
	if ready_selected>=0: panel.ready_list.select(ready_selected)
	var root := Model.entry(rows, picked)
	var choices := _picker_entries(root)
	var picker: Array = []
	for row in choices: picker.append({"label":row.label if row.children.is_empty() else "All variants"})
	var selected := choices[variant] if variant>=0 and variant<choices.size() else {}
	var selected_ready := bool(selected.get("available", false))
	var leaf: bool = selected.get("children", []).is_empty()
	var tip := Model.compatible_types(selected) if compatibility else ""
	var shortcut_owner = desktop.owner_ui.key_bindings
	var key_caption := "Press a radial key…" if capture else ""
	if not capture and not chord.is_empty():
		key_caption = shortcut_owner.caption(chord, func(ref): return desktop.rules.text.raw({"strRef":ref})) if is_instance_valid(shortcut_owner) \
			else OS.get_keycode_string(int(chord.key))
	panel.show_picker(picker, variant, selected_ready, leaf and pending.is_empty() and aiming.is_empty(),
		"Compatible target types: "+tip if not tip.is_empty() else "", status, key_caption)

func select_layout(label: String) -> void:
	layout_name = label if layouts.has(label) else ALL_READY
	layout_slots = Model.normalize_layout(layouts.get(layout_name, []))
	slot_index = -1

func panel_input(message: Dictionary) -> void:
	if not session_ready() or not is_instance_valid(panel) or not panel.visible: return
	match str(message.kind):
		"select-ready":
			var index := int(message.index)
			if index<0 or index>=ready_rows.size(): return
			picked = Model.slot(ready_rows[index])
			variant = 0
		"select-variant": variant = int(message.index)
		"add-slot","cast-ready":
			var available := _picker_entries(Model.entry(rows, picked))
			var choice := int(message.variant)
			if choice<0 or choice>=available.size() or not available[choice].available: return
			if message.kind=="cast-ready":
				launch_spell(Model.slot(available[choice]))
			elif layout_slots.size()<Model.MAX_LAYOUT_SPELLS:
				var slot := Model.slot(available[choice])
				if not layout_slots.any(func(value: Dictionary) -> bool: return value.key==slot.key and value.spellId==slot.spellId):
					layout_slots.append(slot)
					layout_name = CUSTOM
					slot_index = layout_slots.size()-1
		"cast-slot":
			var index := int(message.index)
			if index>=0 and index<layout_slots.size():
				var current := Model.entry(rows,layout_slots[index])
				if not current.is_empty() and not current.children.is_empty():
					picked = layout_slots[index].duplicate()
					variant = 1
				else:
					launch_spell(layout_slots[index])
		"step-slot","remove-slot":
			var index := int(message.index)
			if index<0 or index>=layout_slots.size(): return
			slot_index = index
			if message.kind=="remove-slot":
				layout_slots.remove_at(index)
				slot_index = mini(index, layout_slots.size()-1)
			else:
				var destination := clampi(index+int(message.delta),0,layout_slots.size()-1)
				var moving := layout_slots[index]
				layout_slots.remove_at(index)
				layout_slots.insert(destination,moving)
				slot_index = destination
			layout_name = CUSTOM
		"select-layout":
			if message.name!=CUSTOM:
				select_layout(str(message.name))
				if not identity.is_empty(): persist()
		"save-layout":
			var name := str(message.name).strip_edges()
			if not usable_name(name):
				status = "Enter a unique layout name."
			elif not layouts.has(name) and layouts.size()>=Model.MAX_LAYOUTS:
				status = "This character already has %d saved layouts." % Model.MAX_LAYOUTS
			else:
				layouts[name] = layout_slots.duplicate(true)
				layout_name = name
				if persist(): status = "Saved radial layout."
		"open-radial": open_wheel()
		"bind-key":
			var focus := get_viewport().gui_get_focus_owner()
			if focus!=null: focus.release_focus()
			capture = true
			set_process_input(true)
			status = "Press a key combination or Esc to cancel."
		"clear-key":
			chord.clear()
			persist()
	paint()

static func valid_chord(value: Dictionary) -> bool:
	var key := int(value.get("key", 0))
	var modifiers := int(value.get("modifiers", 0))
	return key not in [0, KEY_ESCAPE, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_ENTER, KEY_TAB] \
		and modifiers>=0 and modifiers<16 and (modifiers!=0 or key>=KEY_F13 and key<=KEY_F24)

func conflicts(event: InputEventKey) -> bool:
	var bindings = desktop.owner_ui.key_bindings
	return is_instance_valid(bindings) and (bindings.claims_world_shortcut_chord(Bindings.chord(event)) \
		or bindings.hotbar_index(event)>=0 \
		or bindings.action(event,bindings.active.get("normal", {}).get("values", {}).keys())>=0)

func shortcut(event: InputEventKey) -> bool:
	if not enabled or chord.is_empty() or not event.pressed or event.echo or Bindings.chord(event)!=chord or not session_ready() or conflicts(event): return false
	if is_instance_valid(wheel) and wheel.active:
		_retire_wheel(wheel.request_id)
		return true
	return open_wheel()

func _input(event: InputEvent) -> void:
	if not capture or not event is InputEventKey or not event.pressed or event.echo: return
	if not session_ready() or not modal_ready() or not is_instance_valid(panel) or not panel.visible:
		capture = false
		set_process_input(false)
		return
	get_viewport().set_input_as_handled()
	if int(Bindings.physical(event)) in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]: return
	var value := Bindings.chord(event)
	if int(value.key)==KEY_ESCAPE:
		status = ""
	elif not valid_chord(value) or conflicts(event):
		status = "Choose an unused key combination or F13–F24."
	else:
		chord = value
		if persist(): status = "Radial key saved."
	capture = false
	set_process_input(false)
	paint()

func open_wheel() -> bool:
	if not session_ready() or not modal_ready() or not desktop.target.is_empty() or desktop.radial_active(): return false
	refresh()
	var choices: Array = ready_rows.map(Model.slot) if layout_name==ALL_READY else layout_slots
	if choices.is_empty():
		status = "No ready spells for this radial."
		paint()
		return false
	if not is_instance_valid(wheel):
		wheel = Radial.new()
		add_child(wheel)
		wheel.configure_art(desktop.art)
		wheel.configure_text(desktop.owner_ui.inventory.frame_skin.fonts)
		wheel.configure_count_font(desktop.owner_ui.popup_options, desktop.owner_ui.popup_fonts)
		wheel.key_bindings = desktop.owner_ui.key_bindings
		wheel.set_modal_owner(desktop.action_pointer_order(), _retire_wheel)
		wheel.request.connect(wheel_input)
	wheel.open_at(get_viewport().get_mouse_position(), -1, Vector3.ZERO, false)
	wheel_scope = scope()
	pages = [{"title":"Quickcast", "slots":choices}]
	show_page()
	return true

func show_page() -> void:
	if pages.is_empty() or not wheel.active: return
	wheel_slots.clear()
	var page: Dictionary = pages.back()
	var slots: Array = page.slots
	var visible_rows: Array = []
	for index in mini(slots.size(),8 if slots.size()<=8 else Model.PAGE_WIDTH):
		var slot: Dictionary = slots[index]
		var row := Model.entry(rows, slot)
		var label := str(row.get("label", slot.label))
		var parent: bool = not row.get("children", []).is_empty()
		var tip := Model.compatible_types(row) if compatibility else ""
		if not tip.is_empty() and not parent: label += " · "+tip
		visible_rows.append({"slot":index, "label":label, "icon":str(row.get("icon","IR_CAST")), "submenu":parent,
			"disabled":not bool(row.get("available", false)) or not parent and not pending.is_empty(),
			"uses":row.get("uses"), "canDrag":false})
		wheel_slots[index] = slot
	if slots.size()>8:
		visible_rows.append({"slot":7,"label":"More…","icon":"IR_MORE_SP_AB","submenu":true,"disabled":false,"canDrag":false})
	wheel_view += 1
	wheel.receive({"kind":"action-menu","requestId":wheel.request_id,"menuId":wheel_view,"depth":pages.size()-1,
		"title":page.title,"entries":visible_rows})
	wheel.set_center("IR_CAST", false)
	for row in visible_rows: wheel.bind_action_icon(int(row.slot),str(row.icon))

func _retire_wheel(id: int) -> bool:
	if not is_instance_valid(wheel) or id!=wheel.request_id: return false
	wheel.reset()
	pages.clear()
	return true

func wheel_input(request: Dictionary) -> void:
	if not is_instance_valid(wheel) or not wheel.active or int(request.get("requestId",-1))!=wheel.request_id: return
	if request.kind=="radial-cancel":
		_retire_wheel(wheel.request_id)
		return
	if not session_ready() or scope()!=wheel_scope or int(request.get("menuId",-1))!=wheel.menu_id or pages.is_empty():
		_retire_wheel(wheel.request_id)
		return
	if request.kind=="radial-back" and pages.size()>1:
		pages.pop_back()
	elif request.kind=="radial-select":
		var index := int(request.slot)
		refresh()
		if wheel_slots.has(index):
			var slot: Dictionary = wheel_slots[index]
			var row := Model.entry(rows,slot)
			if row.is_empty() or not bool(row.available):
				show_page()
				return
			if not row.children.is_empty():
				pages.append({"title":row.label,"slots":row.children.map(Model.slot)})
			else:
				_retire_wheel(wheel.request_id)
				launch_spell(slot)
				return
		elif index==7 and pages.back().slots.size()>8:
			pages.append({"title":pages.back().title,"slots":pages.back().slots.slice(Model.PAGE_WIDTH)})
	show_page()

func launch_spell(slot: Dictionary) -> void:
	if not session_ready() or not modal_ready() or not desktop.target.is_empty() or not pending.is_empty(): return
	refresh()
	var row := Model.entry(rows, slot)
	if row.is_empty() or not row.available or not row.children.is_empty(): return
	serial += 1
	aiming = {"id":serial, "slot":slot.duplicate(), "scope":scope()}
	var binding: Dictionary = row.binding.duplicate()
	binding.quickcastId = serial
	desktop.begin_target(binding)
	if int(desktop.target.get("quickcastId", -1)) == serial and target_selection_query.is_valid():
		target_selection_query.call(serial, _cast_selected_target)
	paint()

func _cast_selected_target(id: int, hit: Dictionary) -> void:
	if not session_ready() or not modal_ready() or aiming.is_empty() or int(aiming.id) != id:
		return
	if aiming.scope != scope() or int(desktop.target.get("quickcastId", -1)) != id:
		return
	var order = desktop.action_pointer_order()
	if is_instance_valid(order) and not order.has_pointer_owner(desktop): return
	if desktop.target_cursor(int(hit.get("id", -1))).get("valid", false):
		desktop.world_click(hit)

func _remaining(row: Dictionary) -> int:
	if row.is_empty(): return 0
	var uses: Variant = row.uses
	if str(uses)=="*": return -1
	if str(uses)=="S":
		var memory: Array = desktop.actor().get("playerState",{}).get("spellbooks",{}).get(str(int(row.binding.classIndex)),{}).get("memorized",{}).get(str(int(row.level)),[])
		return memory.filter(func(slot): return slot is Dictionary and Rules.flag(slot.get("ready",false)) and not Rules.flag(slot.get("domain",false))).size()
	return int(uses)

func cast_receipt(binding: Dictionary) -> int:
	var id := int(binding.get("quickcastId", -1))
	if id<0: return -1
	if not session_ready() or aiming.is_empty() or aiming.id!=id or aiming.scope!=scope(): return -2
	refresh()
	var row := Model.entry(rows, aiming.slot)
	if row.is_empty() or not bool(row.available):
		status = "That spell is no longer ready."
		paint()
		return -2
	pending = aiming.duplicate(true)
	pending.before = _remaining(row)
	pending.sent_at = Time.get_ticks_msec()
	status = "Waiting for the spell’s server update…"
	_update_poll()
	return id

func observe_cast() -> void:
	if pending.is_empty(): return
	if pending.scope != scope():
		pending.clear()
	elif int(pending.before)>=0 and _remaining(Model.entry(rows,pending.slot))<int(pending.before):
		pending.clear()
		status = ""
	elif Time.get_ticks_msec()-int(pending.sent_at)>=CAST_TIMEOUT_MS:
		pending.clear()
		status = "The server did not confirm a spell use."
	_update_poll()

func receive(message: Dictionary) -> bool:
	if message.action!="native-cast": return false
	var id := int(message.get("requestId", -1))
	if id<=0 or id>serial: return false
	if pending.is_empty() or int(pending.id)!=id: return true
	if pending.scope!=[int(message.get("generation",-1)),int(message.get("areaId",-1)),int(message.get("actorId",-1))]: return true
	if not bool(message.accepted) or int(pending.before)<0:
		pending.clear()
		status = "" if bool(message.accepted) else str(message.get("text","The cast could not be sent."))
	_update_poll()
	paint()
	return true

func retire_target() -> void:
	aiming.clear()
	paint()

func retire() -> void:
	capture = false
	set_process_input(false)
	pending.clear()
	aiming.clear()
	rows.clear()
	ready_rows.clear()
	source_signatures.clear()
	presentation.clear()
	if desktop.target.has("quickcastId"): desktop.cancel_target()
	picked.clear()
	variant = -1
	status = ""
	if is_instance_valid(wheel): _retire_wheel(wheel.request_id)
	if is_instance_valid(panel): panel.hide()
	_update_poll()

func close() -> void:
	retire()
	if is_instance_valid(panel): panel.queue_free()
