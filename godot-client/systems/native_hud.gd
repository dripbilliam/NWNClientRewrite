extends CanvasLayer
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Plate=preload("res://systems/native_nameplate.gd")
const PlateState=preload("res://systems/native_data/nameplate_state.gd")
const UiRules=preload("res://systems/native_data/game_ui_rules.gd")
const Rich=preload("res://systems/native_data/rich_text.gd")
const NameplateAnchor=preload("res://systems/native_data/nameplate_anchor.gd")
const SpeechAnchor=preload("res://systems/native_data/overhead_speech_anchor.gd")
const SpeechScope=preload("res://systems/native_data/overhead_speech_scope.gd")
const PopupEnhancements = preload("res://systems/native_data/overhead_enhancements.gd")
const PopupReply = preload("res://systems/native_data/chat_reply.gd")

signal examine_requested(id: int)

const DraggablePanel = preload("res://systems/draggable_panel.gd")
var registry
var camera: Camera3D
var root: Control
var panels: Dictionary = {}
var nameplates: Dictionary = {}
var nameplate_signatures: Dictionary={}
var nameplate_values: Dictionary={}
var nameplate_shown: Dictionary={}
var caption_source: Array=[]
var caption_hover:=-1
var caption_members: Array=[]
var tab_caption_scope: Array=[]
var tab_caption_roster: Array=[]
var tab_pointer_id:=-1
var tab_pointer_witness: Array=[]
var mouseover_feedback_enabled := true
var nameplate_ui: WeakRef
var nameplate_source
var nameplate_source_owned:=false
var alloy_nameplates := false
var nameplate_rules: UiRules
var details: Label
var object_list: ItemList
var object_ids: Array = []
var current_id := -1
var metrics: Label
var nameplate_root: Control
var storage := "user://native-menu-layout.cfg"
var live_mode := false
var instructions: Label
var refresh_queued:=false
var overhead_enhancement: Dictionary = {}

func set_overhead_enhancements(values: Dictionary) -> void:
	var settings := PopupEnhancements.clean(values)
	if overhead_enhancement == settings:
		return
	var changed_titles: bool = overhead_enhancement.get("titles", true) != settings.get("titles", true)
	overhead_enhancement = settings
	var ui = nameplate_ui.get_ref() if nameplate_ui != null else null
	_apply_overhead_settings(ui)
	for id in nameplates:
		var plate: Control = nameplates[id]
		if not is_instance_valid(plate):
			continue
		plate.set_enhanced_portrait(settings.get("portraits", true))
		if changed_titles:
			plate.remove_meta("hover_signature")
			if is_instance_valid(ui) and is_instance_valid(ui.overhead_popup_registry):
				ui.overhead_popup_registry.leave_hover(id)
	if changed_titles:
		nameplate_signatures.clear()

func _apply_overhead_settings(ui) -> void:
	if not is_instance_valid(ui):
		return
	if is_instance_valid(ui.get("overhead")):
		ui.overhead.set_overhead_enhancements(overhead_enhancement)
	if is_instance_valid(ui.get("overhead_popup_registry")):
		ui.overhead_popup_registry.set_overhead_enhancements(overhead_enhancement, _popup_tell_identity, _popup_tell_composer)
	var row_style := int(overhead_enhancement.get("floating_style", 0))
	var active: Variant = ui.get("floating_rows")
	if active is Array:
		for row in active:
			if is_instance_valid(row.label):
				PopupEnhancements.floating_style(row.label, row_style)

func _popup_tell_identity(id: int, scope: Array, witness: Array) -> Dictionary:
	var ui = nameplate_ui.get_ref() if nameplate_ui != null else null
	if not is_instance_valid(ui) or ui.closed or not ui.presentation_enabled or id == ui.controlled_id or not is_instance_valid(ui.desktop) or not is_instance_valid(ui.chat) or not ui.desktop.target.is_empty():
		return {}
	var current: Dictionary = ui.overhead_context()
	if scope.size() != 3 or scope != [current.get("connection"), current.get("generation"), current.get("areaId")]:
		return {}
	var row: Dictionary = ui.text.objects.get(id, {})
	if int(row.get("objectType", 0)) != 5 or int(row.get("areaId", -1)) != int(current.areaId) or row.get("replicationRemoved", false) or row.get("destroyed", false) or not SpeechAnchor.matches_witness(row, witness):
		return {}
	var roster: Array = ui.desktop.state.get("players", [])
	var player_id := PopupReply.for_speaker(roster, id)
	if player_id == PopupReply.NO_PLAYER:
		return {}
	var player := PopupReply.player(roster, player_id)
	var account: Variant = player.get("name")
	if not account is String or account.is_empty():
		return {}
	return {"scope": scope.duplicate(), "witness": witness.duplicate(), "player": player_id, "character": player.get("character", {}).get("id"), "account": account}

func _popup_tell_composer(account: String) -> void:
	var ui = nameplate_ui.get_ref() if nameplate_ui != null else null
	if is_instance_valid(ui) and not ui.closed and ui.presentation_enabled and is_instance_valid(ui.chat):
		ui.chat.prime_player(account)

func enable_live_mode() -> void:
	live_mode = true
	panels.details.set_caption("Object details · local server")
	panels.objects.set_caption("World objects · local server")
	instructions.text = "Middle drag: orbit · Wheel: zoom\nW/S: forward/back · A/D: turn · Q/E: strafe\nShift: walk · Enter: chat · Hold Tab: highlights\nHome: initial view · Left click: move / interact\nRight click: actions · I: inventory · X: examine · B: spellbook\nF1–F12: shortcuts · Ctrl+Alt+F1/F2/F3: debug\n\nNative movement/animation. Effects / full menus pending."

func configure(value, view: Camera3D, settings: String = "user://native-menu-layout.cfg") -> void:
	registry = value
	camera = view
	storage = settings
	root = Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	if not alloy_nameplates:
		metrics = Label.new()
		metrics.position = Vector2(16, 16)
		metrics.mouse_filter = Control.MOUSE_FILTER_IGNORE
		metrics.add_theme_color_override("font_shadow_color", Color.BLACK)
		metrics.add_theme_constant_override("shadow_offset_x", 2)
		metrics.add_theme_constant_override("shadow_offset_y", 2)
		root.add_child(metrics)
		nameplate_rules = UiRules.new()
		nameplate_root = Control.new()
		nameplate_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		nameplate_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(nameplate_root)
	var inspect = _panel("Object details · captured state", "details", Vector2(36, 160))
	details = Label.new()
	details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.custom_minimum_size = Vector2(310, 180)
	inspect.content.add_child(details)
	var objects = _panel("World objects · captured state", "objects", Vector2(400, 160))
	object_list = ItemList.new()
	object_list.custom_minimum_size = Vector2(320, 330)
	object_list.focus_mode = Control.FOCUS_NONE
	objects.content.add_child(object_list)
	object_list.item_selected.connect(func(index): inspect_entity(int(object_ids[index])))
	for id in registry.eligible_ids():
		object_ids.append(id)
		object_list.add_item(_name(id))
	var help = _panel("Controls", "help", Vector2(36, 420))
	instructions = Label.new()
	instructions.text = "Middle drag: orbit · Wheel: zoom\nWASD: pan inspection camera · Shift: faster\nHome: captured view · Hold Tab: highlights\nLeft click: select · Right click / I: details\nF1: controls · F2: objects · F3: performance\n\nOffline captured state. No server actions."
	help.content.add_child(instructions)
	for panel in panels.values():
		panel.hide()

func _panel(caption: String, key: String, initial: Vector2):
	var panel = DraggablePanel.new()
	panel.configure(caption, key, initial, storage)
	root.add_child(panel)
	panels[key] = panel
	return panel

func _name(id: int) -> String:
	var row: Dictionary = registry.entities.get(id, {})
	var value := str(row.get("name", ""))
	return value if not value.is_empty() else "Object %s" % id

func refresh_entities() -> void:
	object_list.clear()
	object_ids.clear()
	for id in registry.eligible_ids():
		object_ids.append(id)
		object_list.add_item(_name(id))
	for id in nameplates.keys():
		if not registry.entities.has(id):
			drop_nameplate(id)
	if current_id >= 0 and not registry.entities.has(current_id):
		current_id = -1
		panels.details.hide()
func queue_refresh_entities() -> void:
	if refresh_queued: return
	refresh_queued=true; _flush_entities.call_deferred()
func _flush_entities() -> void:
	var began:=Timing.begin(); refresh_queued=false
	if is_inside_tree(): refresh_entities()
	Timing.finish("hud_deferred_refresh_ms",began)

func inspect_entity(id: int) -> void:
	if not registry.entities.has(id):
		return
	current_id = id
	if live_mode:
		examine_requested.emit(id)
		return
	var row: Dictionary = registry.entities[id]
	details.text = "%s\nID: %s · type: %s\n\nModels:\n%s\n\nRead-only captured state.\nInteraction and movement await the live bridge." % [_name(id), id, row.get("type", "?"), "\n".join(row.get("resources", []))]
	panels.details.show()
	panels.details.move_to_front()

func toggle_panel(key: String) -> void:
	var panel = panels[key]
	panel.visible = not panel.visible
	if panel.visible:
		panel.move_to_front()

func blocks_pointer(point: Vector2) -> bool:
	for panel in panels.values():
		if panel.visible and panel.get_global_rect().has_point(point):
			return true
	return false

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var children := root.get_children()
		children.reverse()
		for panel in children:
			if panel is PanelContainer and panel.visible and panel.get_global_rect().has_point(event.position):
				panel.move_to_front()
				break

func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if live_mode and event.keycode != KEY_X: return
	match event.keycode:
		KEY_F1: toggle_panel("help")
		KEY_F2: toggle_panel("objects")
		KEY_F3: metrics.visible = not metrics.visible
		KEY_I:
			if not live_mode: inspect_entity(current_id)
		KEY_X:
			if live_mode: inspect_entity(current_id)

func bind_gameplay(ui) -> void:
	if alloy_nameplates: return
	clear_nameplates(); release_nameplate_source(); nameplate_ui=weakref(ui)
	if not overhead_enhancement.is_empty():
		_apply_overhead_settings(ui)
	if is_instance_valid(ui.get("overhead_popup_source")):
		nameplate_source=ui.overhead_popup_source;nameplate_source_owned=false;return
	if ui.get("catalog")!=null:
		nameplate_source=preload("res://systems/native_nameplate_resources.gd").new(); add_child(nameplate_source)
		nameplate_source_owned=true
		var assets=ui.get("assets"); var cache_path: String=str(assets.cache_directory) if is_instance_valid(assets) else ""
		nameplate_source.configure(ui.catalog,cache_path)
func release_nameplate_source() -> void:
	if nameplate_source_owned and is_instance_valid(nameplate_source): nameplate_source.close(); nameplate_source.queue_free()
	nameplate_source=null;nameplate_source_owned=false
func drop_nameplate(id: int) -> void:
	var plate: Control=nameplates.get(id)
	nameplates.erase(id)
	nameplate_signatures.erase(id); nameplate_values.erase(id); nameplate_shown.erase(id)
	if not is_instance_valid(plate) or plate.is_queued_for_deletion():return
	plate.close()
	if is_instance_valid(plate) and not plate.is_queued_for_deletion():plate.queue_free()

func _nameplate_is_current(id: int,plate: Control) -> bool:
	return is_instance_valid(plate) and not plate.is_queued_for_deletion() and plate.get_parent()==nameplate_root and nameplates.get(id)==plate
func clear_nameplates() -> void:
	for id in nameplates.keys(): drop_nameplate(int(id))
	caption_source=[]
	caption_members=[]
	tab_caption_scope=[]
	tab_caption_roster=[]
	tab_pointer_id=-1
	tab_pointer_witness=[]

func _caption_ids(ids: Array,hovered: int) -> Array:
	if not mouseover_feedback_enabled:return []
	# The live registry replaces the read-only target list on any membership
	# or type change. Keep its ordering for popup construction and overlap.
	if not live_mode or not ids.is_read_only():
		return PlateState.visible_ids(ids,registry.entities,hovered)
	if not is_same(ids,caption_source) or hovered!=caption_hover:
		caption_members=PlateState.visible_ids(ids,registry.entities,hovered)
		caption_source=ids
		caption_hover=hovered
	return caption_members
func _caption_source(id: int,raw: Dictionary,ui) -> Dictionary:
	var state: Dictionary=raw.get("replicated",{})
	if state.has("name") and (int(raw.get("objectType",0))!=5 or state.has("portrait") or state.has("portraitRef")):return raw
	return nameplate_rules.presentation_object(ui.text.objects,id,ui.desktop.state.get("players",[]))

func _write_tab_caption_before_projection(id: int,raw: Dictionary,ui,popup_registry) -> void:
	# The stock creature writer constructs/latches +0xb8 before projection.
	# Do not construct a view while the anchor is still pending.
	var value:=PlateState.project(_caption_source(id,raw,ui),ui.controlled_id,ui.text,overhead_enhancement.get("titles", true))
	var state: Dictionary=ui.overhead_nameplate_state(id,raw,value)
	if not state.get("record",{}).is_empty() and not state.get("claimed",false):
		popup_registry.write_hover(id,raw,value,false,true)

func _new_nameplate(id: int,raw: Dictionary,ui) -> Control:
	var plate:=Plate.new(); nameplate_root.add_child(plate)
	var constructed_popup: Dictionary=ui.overhead_popup_registry.caption_record(id,raw) if is_instance_valid(ui) and is_instance_valid(ui.get("overhead_popup_registry")) and ui.overhead_popup_registry.has_method("caption_record") else {}
	var fonts=ui.popup_fonts if is_instance_valid(ui) and is_instance_valid(ui.get("popup_fonts")) else ui.inventory.frame_skin.fonts if is_instance_valid(ui) else null
	plate.configure(ui.desktop.art if is_instance_valid(ui) else null,fonts,nameplate_source,str(constructed_popup.get("font",Plate.FONT)))
	if not overhead_enhancement.get("portraits", true):
		plate.set_enhanced_portrait(false)
	if not constructed_popup.is_empty():plate.set_popup_preferences(int(constructed_popup.mode),str(constructed_popup.font));ui.overhead_popup_registry.bind_view(id,raw,"hover",plate)
	nameplates[id]=plate
	if is_instance_valid(ui) and is_instance_valid(ui.get("overhead_popup_registry")):ui.overhead_popup_registry.register(id,raw)
	return plate

func labels(ids: Array,hovered: int=-1) -> void:
	_labels(ids,hovered,false,false)

func labels_with_tab_sweep(ids: Array,hovered: int,tab_held: bool,tab_sweep: bool) -> void:
	_labels(ids,hovered,tab_held,tab_sweep)

func _labels(ids: Array,hovered: int,tab_held: bool,tab_sweep: bool) -> void:
	var prior_shown:=nameplate_shown
	nameplate_shown={}
	var ui=nameplate_ui.get_ref() if nameplate_ui!=null else null
	if nameplate_ui!=null and (not is_instance_valid(ui) or ui.closed): clear_nameplates(); release_nameplate_source(); return
	if is_instance_valid(ui) and not ui.presentation_enabled:
		for id in prior_shown:
			if nameplates.has(id):nameplates[id].hide()
		return
	var viewport:=get_viewport().get_visible_rect()
	var context: Dictionary=ui.overhead_context() if is_instance_valid(ui) else {}
	# Only explicit absence of an admitted connection permits the inspection
	# AABB path. Pending native scope/model data cannot borrow that fallback.
	var native_projection: bool=is_instance_valid(ui) and context.get("connection")!=null
	var current:=SpeechScope.context(context.get("connection"),context.get("generation"),context.get("areaId")) if native_projection else {}
	# The native preference gates the caption writer for both ordinary and
	# highlight-key mouse-over events. Hit testing and speech own other paths.
	var scope: Array=[]
	if native_projection and SpeechScope.current_context(current) and ui.overhead_anchor_query.is_valid():
		scope=[current.connection,current.generation,current.areaId]
	var caption_ids:=_caption_ids(ids,hovered) if not native_projection or not scope.is_empty() else []
	var popup_registry=ui.get("overhead_popup_registry") if is_instance_valid(ui) else null
	var stock_tab: bool=tab_held and not scope.is_empty() and is_instance_valid(popup_registry)
	if not tab_caption_scope.is_empty() and tab_caption_scope==scope and is_instance_valid(popup_registry):
		if not stock_tab:
			for id in tab_caption_roster:
				var discharged: Dictionary=ui.text.objects.get(id,{})
				if int(discharged.get("objectType",0))!=5:continue
				popup_registry.release_tab_creature(id,SpeechAnchor.witness(discharged),scope)
				if id==hovered:prior_shown.erase(id)
		elif tab_pointer_id>=0 and tab_pointer_id!=hovered and not popup_registry.retained_hover_slot(tab_pointer_id,tab_pointer_witness,scope).is_empty():
			popup_registry.leave_hover(tab_pointer_id)
			prior_shown.erase(tab_pointer_id)
	var pointer_row: Dictionary=ui.text.objects.get(hovered,{}) if stock_tab and hovered>=0 else {}
	var pointer_allowed: bool=not pointer_row.is_empty() and int(pointer_row.get("objectType",0)) in [5,6,9] and PlateState.permits_caption(pointer_row,false)
	if stock_tab:
		tab_caption_scope=scope
		tab_caption_roster=ids
		tab_pointer_witness=SpeechAnchor.witness(pointer_row)
		tab_pointer_id=hovered
	else:
		tab_caption_scope=[]
		tab_caption_roster=[]
		tab_pointer_id=-1
		tab_pointer_witness=[]
	var swept_pointer: bool=stock_tab and tab_sweep and pointer_allowed
	# The ordinary pointer can become available between area sweeps.
	if stock_tab and mouseover_feedback_enabled and pointer_allowed and not caption_ids.has(hovered):
		caption_ids=caption_ids.duplicate()
		caption_ids.append(hovered)
	# The separate +0x220 producer runs after the bulk +0x108 writers,
	# including when the global ordinary mouseover setting is disabled.
	for index in caption_ids.size()+int(swept_pointer):
		var forced: bool=index==caption_ids.size()
		var id:int=hovered if forced else int(caption_ids[index])
		var raw: Dictionary=ui.text.objects.get(id,{}) if is_instance_valid(ui) else {}
		if is_instance_valid(ui) and (raw.is_empty() or int(raw.get("areaId",-1))!=ui.area_id):continue
		var tab_slot: Dictionary=popup_registry.retained_hover_row(id,raw,scope) if stock_tab else {}
		var witness: Array=tab_slot.witness if not tab_slot.is_empty() else SpeechAnchor.witness(raw) if native_projection else []
		var tab_latched: bool=not tab_slot.is_empty() and tab_slot.hover_latched
		if stock_tab and not forced and not tab_latched:
			var ordinary_pointer: bool=id==hovered and pointer_allowed and not tab_sweep
			var bulk_writer: bool=tab_sweep and int(raw.get("objectType",0))==5 and PlateState.permits_caption(raw,true)
			if not ordinary_pointer and not bulk_writer:continue
		var screen: Vector2
		if native_projection:
			var anchor: Dictionary=ui.overhead_anchor(id,witness,scope)
			if not anchor.get("ready",false) or not anchor.get("screen") is Vector2 or not anchor.screen.is_finite():
				if stock_tab and not forced and not anchor.get("retired",false) and not witness.is_empty() and int(raw.get("objectType",0))==5:
					if tab_sweep and not tab_latched:
						_write_tab_caption_before_projection(id,raw,ui,popup_registry)
					if tab_latched:
						# Loss of projection hides a view, but does not release the writer.
						if nameplates.has(id):nameplates[id].hide()
						prior_shown.erase(id)
				continue
			screen=anchor.screen # Raw native head projection; Plate owns one truncation.
		else:
			# Explicit offline/debug inspection retains its older AABB, culling
			# and footprint policy. This branch is not native popup acceptance.
			var point: Vector3=registry.nameplate_position(id,camera.global_position)
			screen=preload("res://systems/native_data/gui_projection.gd").world_point(camera,point,true)
			if not screen.is_finite() or not viewport.has_point(screen):continue
			screen=NameplateAnchor.screen(screen)
		var plate: Control=nameplates.get(id)
		if not _nameplate_is_current(id,plate):
			if nameplates.has(id):drop_nameplate(id)
			prior_shown.erase(id)
			plate=null
		if tab_latched and not forced and plate!=null:
			var retained: Dictionary=tab_slot.caption
			if plate.get_meta("native_popup_witness",[])==witness and plate.get_meta("native_popup_scope",[])==scope:
				nameplate_shown[id]=true
				if int(retained.timedFlag)!=0:
					plate.hide()
					continue
				if not retained.sceneActive:
					popup_registry.project_speech(id,raw,true)
					if not _nameplate_is_current(id,plate):continue
				plate.presentation_active=retained.sceneActive and not retained.hidden
				var proposed: Variant=plate.prepare_native_position(screen)
				if proposed is Vector2 and _nameplate_is_current(id,plate) and not popup_registry.offer_retained_hover(id,tab_slot,plate,proposed):
					plate.position=proposed
				continue
		if tab_latched and not forced and tab_slot.get("hover_waiting_projection",false):
			var record: Dictionary=tab_slot.caption
			# Expiry and speech keep their existing claim over the shared slot.
			if record.writer!="hover" or int(record.timedFlag)!=0 or float(record.remaining)<=0.0 or record.hidden or int(record.mode)==0:continue
			if plate==null:plate=_new_nameplate(id,raw,ui)
			if not _nameplate_is_current(id,plate):continue
			if popup_registry.view_for(id,"hover")!=plate:popup_registry.bind_view(id,raw,"hover",plate)
			if not _nameplate_is_current(id,plate) or not is_same(popup_registry.retained_hover_slot(id,witness,scope),tab_slot):continue
			tab_slot.erase("hover_waiting_projection")
			plate.apply_popup_state(record,true,false)
			if not _nameplate_is_current(id,plate):continue
			if plate.get_index()!=0:
				nameplate_root.move_child(plate,0)
				if not _nameplate_is_current(id,plate):continue
			nameplate_shown[id]=true
			var proposed: Variant=plate.prepare_native_position(screen)
			if proposed is Vector2 and _nameplate_is_current(id,plate) and not popup_registry.offer_retained_hover(id,tab_slot,plate,proposed):
				plate.position=proposed
			continue
		var source: Dictionary={}; var signature: int
		if is_instance_valid(ui):
			source=_caption_source(id,raw,ui)
			signature=PlateState.signature(source,ui.controlled_id,ui.text.revision)
		else:
			signature=hash([_name(id),registry.entities[id].get("type"),registry.entities[id].get("color")])
		if plate==null:
			plate=_new_nameplate(id,raw,ui)
			if not _nameplate_is_current(id,plate):continue
		if nameplate_signatures.get(id)!=signature:
			nameplate_signatures[id]=signature
			var value:=PlateState.project(source,ui.controlled_id,ui.text,overhead_enhancement.get("titles", true)) if is_instance_valid(ui) else {"available":true,"creature":int(registry.entities[id].get("type",0))==5,"name":Rich.parse(_name(id)),"condition":Rich.parse(""),"portrait":"","color":Color(str(registry.entities[id].get("color","#cfffff"))),"condition_color":Color("#80ff80")}
			nameplate_values[id]=value
		# Original object+b8 owns both speech and its cached hover caption. Keep
		# the current exact-lifetime caption, but never draw two simultaneous
		# popups for that visual. Expiry simply releases the speech priority.
		if prior_shown.has(id):nameplate_shown[id]=true
		var current_value: Dictionary=nameplate_values.get(id,{})
		var popup_state: Dictionary=ui.overhead_nameplate_state(id,raw,current_value) if is_instance_valid(ui) else {}
		if not _nameplate_is_current(id,plate):continue
		if not forced and popup_state.get("claimed",false):
			plate.hide()
			continue
		var popup_record: Dictionary=popup_state.get("record",{})
		if not popup_record.is_empty():
			var previous_identity: Array=plate.get_meta("native_popup_witness",[])
			var current_identity: Array=popup_registry.slots[id].witness
			if previous_identity!=current_identity:prior_shown.erase(id);nameplate_shown.erase(id)
			if popup_registry.view_for(id,"hover")!=plate:
				popup_registry.bind_view(id,ui.text.objects.get(id,{}),"hover",plate)
				if not _nameplate_is_current(id,plate):continue
			plate.set_popup_preferences(int(popup_record.mode),str(popup_record.font))
			if not _nameplate_is_current(id,plate):continue
		# Speech expiry retires its timed popup even if Tab/mouse hover never
		# left this actor. A current known hover caption is a separate writer
		# from cached restoration (which may lack relation text). Re-admit that
		# current caption once; writer=hover prevents per-frame timer resets.
		var hover_caption: Dictionary=current_value.get("caption",current_value.get("name",{}))
		var fresh_hover_known: bool=current_value.get("available",false) and hover_caption.get("nativeRawBytes") is PackedByteArray
		var expired_caption: bool=not popup_record.is_empty() and popup_record.get("writer")=="cached-name" and fresh_hover_known and int(popup_record.get("timedFlag",0))==0 and not popup_record.get("guiRegistered",false)
		var new_presentation: bool=not prior_shown.has(id) or plate.get_meta("hover_signature",-1)!=signature or expired_caption
		if forced or new_presentation:
			if new_presentation:
				plate.set_content(current_value)
				# Keep the caption stamp on the same view after content callbacks.
				if not _nameplate_is_current(id,plate):continue
				plate.set_meta("hover_signature",signature)
			if not popup_record.is_empty():
				var written: bool=popup_registry.write_hover(id,raw,current_value,forced)
				if not _nameplate_is_current(id,plate):continue
				if written and stock_tab and int(popup_record.mode)!=0 and plate.get_index()!=0:
					# RenderSceneViewFirst puts the just-written view at index zero.
					nameplate_root.move_child(plate,0)
					if not _nameplate_is_current(id,plate):continue
		nameplate_shown[id]=true
		if not popup_record.is_empty():
			if not popup_record.sceneActive:
				popup_registry.project_speech(id,ui.text.objects.get(id,{}),true)
				if not _nameplate_is_current(id,plate):continue
			plate.presentation_active=popup_record.sceneActive and not popup_record.hidden
		plate.place(screen,viewport,native_projection)
		if is_instance_valid(ui) and is_instance_valid(popup_registry) and _nameplate_is_current(id,plate):popup_registry.offer(id,ui.text.objects.get(id,{}),plate)

	for id in prior_shown:
		if nameplate_shown.has(id):continue
		if nameplates.has(id):nameplates[id].hide()
		if is_instance_valid(popup_registry) and popup_registry.has_method("leave_hover"):
			popup_registry.leave_hover(int(id))

func _exit_tree() -> void:
	if not alloy_nameplates:
		clear_nameplates()
		release_nameplate_source()

func update_metrics() -> void:
	if metrics == null: return
	if live_mode:
		metrics.text = "%.1f FPS" % Engine.get_frames_per_second()
		return
	metrics.text = "NATIVE GODOT · captured-world prototype\n%.1f FPS · %s objects · %s picking surfaces\nMiddle drag / wheel / WASD camera · F1 controls\nFrozen animation; no server connection." % [Engine.get_frames_per_second(), registry.entities.size(), registry.stats.colliders]
