extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Raw protocol UI messages in; native original TLK/2DA/texture readers and
# Godot controls out. No spans, PNG URLs or rendering-ready layouts from JS.
signal request(message: Dictionary)
signal options_requested
signal journal_sent(receipt: Dictionary)
signal gui_sound_requested(resource: String)
signal speech_received(current: Dictionary, receipt: Dictionary)
signal speech_source_retired(current: Dictionary, witness: Array)
signal quick_chat_received(current: Dictionary, metadata: Dictionary, body: String, raw: PackedByteArray)
const Desktop=preload("res://systems/native_game_desktop.gd")
const StockWindowSlots = preload("res://systems/native_stock_window_slots.gd")
var door_checks := preload("res://systems/arelith_door_checks.gd").new()
var crafting_dialog := preload("res://systems/arelith_crafting_dialog.gd").new()
var desktop
var gui_panel_access
var modal_order
var modal_surfaces
var modal_radials_bound:=false
var radial_preferences: Dictionary={}
var context_drawer_enabled:=false
var drawer_customization_enabled := false
var drawer_hover_enabled := false
var drawer_profile := ""

func set_drawer_customization(enabled: bool, hover_expand: bool, profile: String) -> void:
	drawer_customization_enabled = enabled
	drawer_hover_enabled = hover_expand
	drawer_profile = profile
	if alloy_party: return
	if is_instance_valid(desktop):
		apply_drawer_customization(desktop.radial)
	if is_instance_valid(inventory) and is_instance_valid(inventory.item_context):
		apply_drawer_customization(inventory.item_context.wheel)
	if is_instance_valid(chat_skin):
		apply_drawer_customization(chat_skin.context)

func apply_drawer_customization(wheel) -> void:
	if not is_instance_valid(wheel):
		return
	wheel.set_drawer_profile(drawer_profile)
	wheel.set_drawer_customization(drawer_customization_enabled, drawer_hover_enabled)

func set_context_drawer_enabled(enabled: bool) -> void:
	context_drawer_enabled=enabled
	if alloy_party: return
	if is_instance_valid(desktop) and is_instance_valid(desktop.radial): desktop.radial.set_drawer_style(enabled)
	if is_instance_valid(inventory) and is_instance_valid(inventory.item_context): inventory.item_context.wheel.set_drawer_style(enabled)
	if is_instance_valid(chat_skin) and is_instance_valid(chat_skin.context): chat_skin.context.set_drawer_style(enabled)

func set_radial_preferences(value: Dictionary) -> void:
	if value==radial_preferences or not is_instance_valid(desktop): return
	var grouping_only:=not radial_preferences.is_empty()
	for key in value:
		if key not in ["group_spells","group_abilities"] and value[key]!=radial_preferences.get(key):
			grouping_only=false
			break
	radial_preferences=value.duplicate()
	desktop.ability_rules.always_subradial=bool(value.get("group_abilities",false)); desktop.spell_rules.always_subradial=bool(value.get("group_spells",false))
	# The shipped constructors read these two choices on the next open.
	if alloy_party or grouping_only:return
	for wheel in [desktop.radial,inventory.item_context.wheel]:
		wheel.submenu_previews=bool(value.get("submenu_previews",true)); wheel.submenu_preview_mode=clampi(int(value.get("submenu_mode",int(wheel.submenu_previews))),0,2); wheel.text_preview_mode=clampi(int(value.get("text_mode",1)),0,2)
		wheel.hide_icons=bool(value.get("hide_icons",false)); wheel.text_in_center=bool(value.get("text_in_center",false)); wheel.center_align_text=bool(value.get("center_align_text",false)); wheel.use_screen_center=bool(value.get("screen_center",false)); wheel.left_mirrors_right=bool(value.get("left_mirror",true)); wheel.reset()
	desktop.radial_stack.clear(); desktop.radial_entries.clear(); desktop.pending_shortcuts.clear()
var mouse_cursor
var creator
var nui
const Assets=preload("res://systems/native_data/asset_service.gd")
const TextOwner=preload("res://systems/native_data/talk_text.gd")
const SpeechHeader=preload("res://systems/native_data/ordinary_speech_header_receipt.gd")
const SpeechScope=preload("res://systems/native_data/overhead_speech_scope.gd")
const ChatReply=preload("res://systems/native_data/chat_reply.gd")
const ChatPreferences=preload("res://systems/native_data/chat_preferences.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const TextEncoding=preload("res://systems/native_data/native_text_encoding.gd")
const CaptionState=preload("res://systems/native_data/popup_caption_state.gd")
const ActorNames=preload("res://systems/native_data/actor_name_state.gd")
const DmDebug=preload("res://systems/native_data/stock_dm_object_debug_projection.gd")
var dm_debug_waiting: Dictionary = {}
var actor_names=ActorNames.new()
var actor_name_history_complete:=false
const Rich=preload("res://systems/native_data/rich_text.gd")
const Pool=preload("res://systems/native_render/resource_pool.gd")
const Chat=preload("res://systems/server_chat.gd")
const Conversation=preload("res://systems/server_conversation.gd")
const Examine=preload("res://systems/server_examine.gd")
const ItemPropertyText=preload("res://systems/native_data/item_property_text.gd")
const ExamineContent=preload("res://systems/native_data/examine_content.gd")
const Numbers=preload("res://systems/native_data/game_numbers.gd")
const SpeechText=preload("res://systems/native_data/ordinary_speech_text_receipt.gd")
const ControlFonts=preload("res://systems/native_control_fonts.gd")
const UiSkin=preload("res://systems/native_ui_skin.gd")
const InventoryOwner=preload("res://systems/native_inventory.gd")
var feedback=preload("res://systems/native_data/combat_feedback.gd").new()
var floating_rows: Array=[]
var overhead
var popup_fonts
var script_floating
var script_floating_anchor_query:=Callable()
var script_floating_object_delta_query:=Callable()
var overhead_popup_source
var overhead_popup_registry
var popup_options
var _font_settings
var popup_preferences:={"mode":2,"largeFont":true}
var native_connection_query:=Callable()
var overhead_anchor_query:=Callable()
var world_camera: Camera3D
var world_camera_yaw: Callable
var world_registry
var text:=TextOwner.new()
const StockSpellColumns=preload("res://systems/native_data/stock_spell_column_source.gd")
var _stock_spell_scope: Array=[]
var _stock_spell_catalog: WeakRef
var _stock_spell_generation := 0
var _stock_spell_job := -1
var _stock_spell_waiting := false
var _stock_spell_classes: Dictionary={}
var pool:=Pool.new()
var assets
var catalog
var layer: CanvasLayer
var controls: Control
var stock_window_slots: StockWindowSlots
var window_layers
var key_bindings
var chat
var chat_skin
var conversation
var conversation_skin
var examine
var examine_skin
var skin_owner
var inventory
var inventory_windows
var barter
var generation:=-1
var area_id:=-1
var controlled_id:=-1
var closed:=false
var alloy_party:=false
var alloy_interact
var alloy_plates
var _alloy_inventory_revealed:=false
var alloy_party_pick: Callable
var _alloy_tooltips: Node
var presentation_enabled:=true
var presentation_admitted:=true
var gui_suspended:=false
var screenshot_gui_hidden := false
var playing_options_active:=false
var inventory_reveal_surface: Control
var tables_ready:=false
var hud_ready:=false
var bindings_installed:=false
const HUD_TABLES=["stringtokens","portraits"]
const EARLY_TABLES=["stringtokens","portraits","keymap","damagelevels"]
var startup_at:=0
var startup_jobs: Dictionary={}
var startup_finished: Array=[]
var startup_marks: Dictionary={}
var table_jobs: Dictionary={}
var tlk_jobs: Dictionary={}
var custom_tlk_requested:=false
var custom_tlk_female_absent:=false
var custom_tlk_primary_loaded:=false
var custom_tlk_female_loaded:=false
var custom_tlk_load_failed:=false
var portrait_jobs: Dictionary={}
var examine_jobs: Dictionary={}
var examine_pending: Dictionary={}
var examine_message: Dictionary={}
var examine_request_scope: Array=[]
var examine_requested_target:=-1
var examine_superseded_targets: Dictionary={}
var queue: Array=[]
var pending_speech_logs: Array=[]
var speech_text_logging_enabled:=Callable()
var pending_quick_chat: Array=[]
var quick_chat_talk_color:=ChatPreferences.TALK_COLOR
var speech_text_revision:=-1
var revision:=0
var stats:={"messages":0,"speech":0,"dialogs":0,"examines":0,"portraits":0,"stale_messages":0,"errors":[],"native_only":true,"full_ui_migration":false}
func configure(source,install: String,cache_path: String,layout: String="user://native-menu-layout.cfg",custom_tlk: Dictionary={},language: String="en",nui_observer_version: int=0) -> void:
	if alloy_party:
		_alloy_tooltips=preload("res://systems/native_tooltip_router.gd").acquire(get_viewport())
		_alloy_tooltips.bind_alloy(self)
	modal_order=preload("res://systems/native_data/modal_order.gd").new()
	modal_surfaces=preload("res://systems/native_modal_surfaces.gd").new();add_child(modal_surfaces);modal_surfaces.configure(modal_order)
	startup_at=Time.get_ticks_msec()
	catalog=source; feedback.text=text
	_stock_spell_generation+=1
	_stock_spell_scope=[get_instance_id(),_stock_spell_generation]
	_stock_spell_catalog=weakref(catalog)
	var recorded: bool=catalog.has_method("talk_path")
	text.retire_native_family(false)
	var locale=preload("res://systems/native_data/game_language.gd")
	var base_loaded: bool=text.base.open_file(catalog.talk_path("base") if recorded else locale.talk_path(install,language))
	if not base_loaded: stats.errors.append(text.base.failure)
	var female_path: String=catalog.talk_path("female") if recorded else locale.talk_path(install,language,true)
	var female_loaded:=false
	if FileAccess.file_exists(female_path):
		female_loaded=text.female.open_file(female_path)
		if not female_loaded:stats.errors.append(text.female.failure)
	var female_absent:=native_female_absent(recorded,"female",female_path)
	if base_loaded and (female_loaded or female_absent):text.publish_native_family(false,female_absent)
	assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	key_bindings=preload("res://systems/native_key_bindings.gd").new(); add_child(key_bindings); key_bindings.configure(layout)
	# Portrait/name projection and movement bindings do not depend on every
	# class/feat/spell table. Dispatch these before optional/custom text work.
	for name in EARLY_TABLES: request_startup_table(name)
	if not custom_tlk.is_empty():
		text.retire_native_family(true);custom_tlk_requested=true;custom_tlk_primary_loaded=false;custom_tlk_female_loaded=false;custom_tlk_load_failed=false
		var name:=str(custom_tlk.get("name","")).get_file().trim_suffix(".tlk").to_lower()
		var path:=str(custom_tlk.get("path","")) if custom_tlk.get("path") is String else ""
		if recorded: path=catalog.talk_path("custom")
		var custom_female_path: String=catalog.talk_path("custom_female") if recorded else path.trim_suffix(".tlk")+"f.tlk" if not path.is_empty() else ""
		var female_resource: bool=catalog.has_resource(name+"f",2018)
		custom_tlk_female_absent=not female_resource and native_female_absent(recorded,"custom_female",custom_female_path)
		if catalog.has_resource(name,2018): tlk_jobs[assets.request(name,2018,"bytes")]=false
		elif not path.is_empty():
			custom_tlk_primary_loaded=text.custom.open_file(path)
			if not custom_tlk_primary_loaded:custom_tlk_load_failed=true;stats.errors.append(text.custom.failure)
		else:custom_tlk_load_failed=true
		if female_resource: tlk_jobs[assets.request(name+"f",2018,"bytes")]=true
		elif not custom_female_path.is_empty() and FileAccess.file_exists(custom_female_path):
			custom_tlk_female_loaded=text.custom_female.open_file(custom_female_path)
			if not custom_tlk_female_loaded:custom_tlk_load_failed=true;stats.errors.append(text.custom_female.failure)
		elif not custom_tlk_female_absent:custom_tlk_load_failed=true
		publish_custom_native_family()
	for name in ["racialtypes","classes","baseitems","armor","itempropdef","iprp_costtable","iprp_paramtable","iprp_damagecost","damagetypes","damagetypegroups","effecticons","traps","encumbrance","capart","parts_robe","cloakmodel","iprp_spells","spells","feat","skills","exptable","domains","ranges","actions","ruleset","hen_familiar","hen_companion","spellschools","masterfeats"]: request_startup_table(name)
	if alloy_party:
		request_startup_table("iprp_visualfx")
		request_startup_table("parts_chest")
	layer=CanvasLayer.new(); layer.layer=10; add_child(layer); controls=Control.new(); controls.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); controls.mouse_filter=Control.MOUSE_FILTER_IGNORE; layer.add_child(controls)
	if not alloy_party:
		chat=Chat.new(); controls.add_child(chat); chat.setup(); chat.request.connect(func(message):
			desktop.command(message))
		chat.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT); chat.position=Vector2(10,maxf(0,get_viewport().get_visible_rect().size.y-280)); chat.size=Vector2(520,260)
		get_viewport().size_changed.connect(func(): chat.position.y=maxf(0,get_viewport().get_visible_rect().size.y-280))
	conversation=Conversation.new(); controls.add_child(conversation); conversation.setup(layout,alloy_party); conversation.request.connect(request.emit)
	var examine_surface: Control=modal_surfaces.create_root(controls,layer)
	examine=preload("res://tools/alloy/cx_examine_panel.gd").new() if alloy_party else Examine.new()
	examine_surface.add_child(examine); examine.setup(layout);examine.set_modal_order(modal_order,modal_surfaces,examine_surface.get_parent())
	inventory=InventoryOwner.new(); inventory.alloy_session=alloy_party; add_child(inventory); inventory.configure(controls,catalog,cache_path,text,layout); inventory.request.connect(request.emit)
	if not alloy_party:
		inventory.gold.set_modal_order(modal_order,modal_surfaces,layer)
		inventory.gold.world_pick=func(point): return world_registry.pick(world_camera,point) if is_instance_valid(world_registry) and is_instance_valid(world_camera) else {}
		inventory.gold.world_blocked=blocks_pointer
	inventory.stack_dialog.set_modal_order(modal_order,modal_surfaces,layer)
	inventory_windows=preload("res://systems/native_inventory_windows.gd").new(); add_child(inventory_windows); inventory_windows.configure(self,catalog,cache_path,layout)
	skin_owner=ControlFonts.new() if alloy_party else UiSkin.new()
	add_child(skin_owner)
	skin_owner.fonts_ready.connect(func(): controls.theme=skin_owner.theme())
	skin_owner.configure(catalog,cache_path)
	if not alloy_party:
		popup_fonts=preload("res://systems/native_popup_fonts.gd").new();add_child(popup_fonts);popup_fonts.configure(catalog,cache_path)
		popup_options=preload("res://systems/native_chat_options.gd").acquire(get_viewport(),layout)
		popup_preferences=_popup_preferences(popup_options.values)
	desktop=Desktop.new(); add_child(desktop); desktop.configure(self,catalog,cache_path,layout); desktop.request.connect(request.emit); desktop.options_requested.connect(options_requested.emit)
	if alloy_party:
		_font_settings = get_tree().get("render_settings")
		_font_settings.large_dialog_font_changed.connect(_alloy_font_changed)
		_alloy_font_changed(_font_settings.large_dialog_font)
	else:
		popup_options.settings_changed.connect(popup_preferences_changed)
	if not alloy_party:
		overhead_popup_source=preload("res://systems/native_nameplate_resources.gd").new();add_child(overhead_popup_source);overhead_popup_source.configure(catalog,cache_path)
		var speech_overlay:=Control.new();controls.add_child(speech_overlay);controls.move_child(speech_overlay,0);speech_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		overhead=preload("res://systems/native_overhead_speech.gd").new();add_child(overhead)
		overhead.configure(speech_overlay,text,popup_fonts,desktop.art,overhead_popup_source,overhead_context,overhead_source,overhead_anchor,popup_settings)
		overhead_popup_registry=preload("res://systems/native_overhead_popup_registry.gd").new();add_child(overhead_popup_registry);overhead_popup_registry.configure(overhead_context,overhead_source,popup_settings,popup_name_caption,popup_restoration);overhead.bind_popup_registry(overhead_popup_registry)
	script_floating=preload("res://systems/native_script_floating.gd").new();add_child(script_floating)
	if alloy_party:
		alloy_plates=preload("res://tools/alloy/cx_nameplates.gd").new()
		alloy_plates.setup(self)
		feedback.combat_text=alloy_plates.combat_feedback
		script_floating.combat_text=alloy_plates.combat_text
		speech_source_retired.connect(script_floating.withdraw)
		# Retain only native receipt, object timing and the independent chat echo.
		script_floating.configure(null,text,null,null,null,overhead_context,overhead_source,Callable())
	else:
		# Script floaties sit behind ordinary Godot popups and never capture input.
		var script_overlay:=Control.new();controls.add_child(script_overlay);controls.move_child(script_overlay,0);script_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT);script_overlay.mouse_filter=Control.MOUSE_FILTER_IGNORE
		script_floating.configure(script_overlay,text,inventory.frame_skin.fonts,desktop.art,catalog,overhead_context,overhead_source,script_floating_anchor,cache_path)
	script_floating.alloy_chat=alloy_party
	script_floating.object_delta_ms_reader=script_floating_object_delta
	script_floating.log_message.connect(func(row):chat.append_message(row))
	if not alloy_party:
		desktop.shortcut_dialogs.information.set_modal_order(modal_order)
		modal_surfaces.bind_layer(desktop.shortcut_dialogs.information,desktop.shortcut_dialogs)
		desktop.shortcut_dialogs.edit.set_modal_owner(modal_order,"other")
		modal_surfaces.bind_layer(desktop.shortcut_dialogs.edit,desktop.shortcut_dialogs)
	gui_panel_access=preload("res://systems/native_gui_panel_access.gd").new(); add_child(gui_panel_access); gui_panel_access.configure(self)
	if not alloy_party:
		chat_skin=preload("res://systems/native_chat_hud.gd").new(); add_child(chat_skin); chat_skin.context_prepared.connect(bind_modal_radials); chat_skin.configure(self,catalog,cache_path,layout)
	bind_modal_radials()
	mouse_cursor=preload("res://systems/native_mouse_cursor.gd").new(); add_child(mouse_cursor); mouse_cursor.configure(self,catalog,cache_path,false,alloy_party)
	if not alloy_party: mouse_cursor.target_presentation_origin=spell_target_origin
	if not alloy_party:
		conversation_skin=preload("res://systems/native_conversation_frame.gd").new(); add_child(conversation_skin); conversation_skin.configure(self,catalog,cache_path)
	barter=preload("res://systems/native_barter.gd").new(); add_child(barter); barter.configure(self,catalog,cache_path,layout)
	examine_skin=preload("res://tools/alloy/cx_examine.gd").new() if alloy_party else preload("res://systems/native_examine_frame.gd").new()
	add_child(examine_skin); examine_skin.configure(self,catalog,cache_path)
	nui=preload("res://tools/alloy/cx_nui.gd").new() if alloy_party else preload("res://systems/native_nui.gd").new()
	add_child(nui)
	nui.configure(self,nui_observer_version)
	nui.request.connect(request.emit)
	creator=preload("res://systems/native_creation.gd").new(); add_child(creator); creator.configure(self,alloy_party); creator.request.connect(request.emit)
	window_layers=preload("res://systems/native_window_layers.gd").new(); add_child(window_layers); window_layers.configure(controls)
	configure_stock_window_slots()
	if alloy_party:
		# Keep CX chat last so input reaches it before desktop shortcuts.
		chat=preload("res://tools/alloy/cx_chat.gd").new()
		add_child(chat)
		chat.setup(self)
		stock_window_slots.chat_bounds = chat.main_window_bounds

func configure_stock_window_slots() -> void:
	stock_window_slots = StockWindowSlots.new()
	add_child(stock_window_slots)
	stock_window_slots.configure(controls, stock_window_eviction_ready)
	if not alloy_party:
		stock_window_slots.watch(inventory.ui, StockWindowSlots.REGULAR_PRIORITY,
			func() -> bool: return inventory.ui.wanted and not inventory.use_combined_backpack(), close_stock_inventory)
		var alternate = inventory_windows.alternate
		stock_window_slots.watch(alternate.ui, StockWindowSlots.REGULAR_PRIORITY, func() -> bool: return alternate.ui.wanted)
	stock_window_slots.watch(desktop.sheet, StockWindowSlots.REGULAR_PRIORITY, func() -> bool: return desktop.sheet.wanted)
	if not alloy_party:
		stock_window_slots.watch(desktop.book, StockWindowSlots.REGULAR_PRIORITY, desktop.book.main_window_wanted, desktop.book.close_main_slot)
	stock_window_slots.watch(desktop.area_map, StockWindowSlots.REGULAR_PRIORITY, func() -> bool: return desktop.area_map.wanted)
	stock_window_slots.watch(desktop.journal, StockWindowSlots.REGULAR_PRIORITY, func() -> bool: return desktop.journal.wanted)
	stock_window_slots.watch(desktop.players, StockWindowSlots.REGULAR_PRIORITY, func() -> bool: return desktop.players.wanted)
	if not alloy_party:
		stock_window_slots.watch(conversation, StockWindowSlots.DIALOGUE_PRIORITY, func() -> bool: return conversation.opened)
	stock_window_slots.watch(barter.view, StockWindowSlots.REGULAR_PRIORITY, barter.active, Callable(), null,
		func() -> int: return int(barter.state.get("serial", -1)))
	stock_window_slots.set_map(desktop.area_map, desktop.area_map.open)
	if not alloy_party:
		stock_window_slots.set_dialogue(conversation, inventory.ui, desktop.sheet)
		desktop.book_frame.native_slot_windows_changed.connect(watch_stock_memorization, CONNECT_DEFERRED)
		watch_stock_memorization()
	if alloy_party:
		# CX owns its inventory window independently of the stock panel slots.
		stock_window_slots.watch(inventory.store_skin, StockWindowSlots.REGULAR_PRIORITY, Callable(), Callable(), null,
			func() -> int: return int(inventory.store.get("generation", -1)))
	else:
		controls.child_entered_tree.connect(func(child: Node):
			if child == inventory.ui.store_panel: watch_stock_store.call_deferred(child))
	stock_window_slots.set_enabled(true)

func watch_stock_memorization() -> void:
	if closed or alloy_party or not is_instance_valid(desktop.book_frame) or not is_instance_valid(desktop.book_frame.memory): return
	stock_window_slots.watch(desktop.book_frame.memory, StockWindowSlots.MEMORIZATION_PRIORITY,
		desktop.book_frame.memory_slot_wanted, desktop.book_frame.close_memory_slot, desktop.book)
	stock_window_slots.request_refresh()

func watch_stock_store(child: Node) -> void:
	if closed or not is_instance_valid(child) or child != inventory.ui.store_panel: return
	stock_window_slots.set_shop(child, inventory.ui)
	stock_window_slots.watch(child)

func set_native_window_placement(enabled: bool) -> void:
	if is_instance_valid(stock_window_slots): stock_window_slots.set_enabled(enabled)

func set_manual_minimap_placement(enabled: bool) -> void:
	if is_instance_valid(stock_window_slots): stock_window_slots.set_manual_minimap(enabled)

func stock_window_eviction_ready() -> bool:
	if closed or not presentation_admitted or playing_options_active or get_viewport().gui_is_dragging(): return false
	if alloy_party and (inventory.alloy_inventory.dragging or inventory.alloy_inventory.keyboard or desktop.alloy_spells.keyboard): return false
	if alloy_party:
		var merchant = inventory.store_skin
		if is_instance_valid(merchant) and (merchant.has_pointer_capture() or
				is_instance_valid(merchant.confirmation) and merchant.confirmation.visible): return false
		if inventory.stack_dialog.wanted: return false
	else:
		if is_instance_valid(inventory.ui.store_panel) and inventory.ui.store_panel.selection.visible: return false
		for amount in [inventory.gold, inventory.stack_dialog, inventory_windows.alternate.gold, inventory_windows.alternate.stack_dialog]:
			if is_instance_valid(amount) and is_instance_valid(amount.modal) and amount.modal.visible: return false
	return barter.pending.is_empty() and inventory.pending.is_empty() and inventory_windows.alternate.pending.is_empty() \
		and inventory.ui.active_item_drag().is_empty() and inventory_windows.alternate.ui.active_item_drag().is_empty() \
		and (alloy_party or not desktop.book.carries_spell())

func close_stock_inventory() -> void:
	if inventory.active_container_id() != InventoryOwner.INVALID:
		inventory.ui.request.emit({"kind": "inventory-container", "operation": "close", "viewId": inventory.ui.view_id})
	inventory.ui.request_window_close()

func set_gameplay_visible(value: bool) -> void:
	if closed or value==presentation_admitted: return
	presentation_admitted=value
	if not value and is_instance_valid(stock_window_slots): stock_window_slots.end_gameplay_scope()
	apply_gameplay_visibility()
	if is_instance_valid(desktop): desktop.refresh_dm_scene_capture()
func set_gui_suspended(value: bool) -> void:
	if closed or value==gui_suspended: return
	gui_suspended=value
	apply_gameplay_visibility()
func set_screenshot_gui_hidden(value: bool) -> void:
	if closed or value == screenshot_gui_hidden: return
	screenshot_gui_hidden = value
	apply_gameplay_visibility()

func set_playing_options_active(value: bool) -> void:
	if closed or value==playing_options_active: return
	playing_options_active=value
	apply_gameplay_visibility()
func apply_gameplay_visibility() -> void:
	var value:=presentation_admitted and not playing_options_active and not gui_suspended and not screenshot_gui_hidden
	if not value and alloy_party and is_instance_valid(chat): chat.suspend_input()
	presentation_enabled=value
	if is_instance_valid(modal_surfaces):modal_surfaces.set_created_visible(value)
	# Catalog/font/art owners remain live for the independent pregame chooser,
	# creator and loading screen. Hide only the gameplay canvases; CanvasLayer
	# children (including NUI windows) do not inherit a Control's visibility.
	var canvases: Array=[layer]
	if alloy_party:
		if not value and desktop.radial_active(): desktop.cancel()
		if not value and is_instance_valid(desktop.shortcut_dialogs): desktop.shortcut_dialogs.edit.pause_input()
	else:
		canvases.append_array([desktop.radial,inventory.item_context.wheel])
	if is_instance_valid(chat_skin) and is_instance_valid(chat_skin.context):
		canvases.append(chat_skin.context)
		if not presentation_admitted: chat_skin.context.reset()
	if not value:
		var focus:=get_viewport().gui_get_focus_owner()
		for canvas in canvases:
			if is_instance_valid(focus) and canvas.is_ancestor_of(focus): focus.release_focus(); break
	for canvas in canvases:
		canvas.visible=value
		canvas.process_mode=Node.PROCESS_MODE_INHERIT if value else Node.PROCESS_MODE_DISABLED
	if value or playing_options_active or not presentation_admitted:
		restore_inventory_parent()
	project_inventory_visibility()
	if is_instance_valid(stock_window_slots): stock_window_slots.request_refresh()
	# These input owners are siblings of the hidden canvas. Their preparation
	# and received-state callbacks continue, but hidden menus cannot take keys.
	set_process_unhandled_key_input(presentation_admitted)
	desktop.set_process_unhandled_key_input(presentation_admitted and not playing_options_active)
	mouse_cursor.set_process_input(presentation_admitted)
	if not presentation_admitted:
		# A local targeting gesture belongs to the gameplay view being hidden.
		# Script targeting is still owned by the received server state.
		if not desktop.target.is_empty() and int(desktop.target.get("type",0))!=45:
			desktop.cancel_target()
		mouse_cursor.select(preload("res://systems/native_data/mouse_cursor.gd").selection())
	if is_instance_valid(desktop.quick_chat) and (playing_options_active or not presentation_admitted):
		desktop.quick_chat.dismiss()
func inventory_revealed() -> bool:
	if alloy_party: return _alloy_inventory_revealed and inventory.ui.wanted and not screenshot_gui_hidden and not playing_options_active and presentation_admitted
	return is_instance_valid(inventory_reveal_surface) and inventory.ui.get_parent()==inventory_reveal_surface
func restore_inventory_parent() -> void:
	if alloy_party:
		_alloy_inventory_revealed=false
		return
	if inventory_revealed(): inventory.ui.set_visibility_parent(controls)
func project_inventory_visibility() -> void:
	var revealed:=inventory_revealed()
	var interactive:=presentation_enabled or revealed
	if is_instance_valid(inventory_reveal_surface):
		inventory_reveal_surface.get_parent().visible=revealed
		inventory_reveal_surface.get_parent().process_mode=Node.PROCESS_MODE_PAUSABLE if revealed else Node.PROCESS_MODE_DISABLED
	if alloy_party:
		if not interactive and inventory.item_context.active(): inventory.item_context.cancel()
	else:
		inventory.item_context.wheel.visible=interactive
		inventory.item_context.wheel.process_mode=Node.PROCESS_MODE_INHERIT if interactive else Node.PROCESS_MODE_DISABLED
	for dialog in [inventory.stack_dialog] if alloy_party else [inventory.gold,inventory.stack_dialog]:
		if is_instance_valid(dialog.modal_surface):
			dialog.modal_surface.get_parent().visible=interactive
			dialog.modal_surface.get_parent().process_mode=Node.PROCESS_MODE_PAUSABLE if revealed else Node.PROCESS_MODE_INHERIT
		dialog.process_mode=Node.PROCESS_MODE_PAUSABLE if revealed else Node.PROCESS_MODE_INHERIT
	if not alloy_party: inventory.gold.set_process_input(interactive)
func toggle_inventory() -> void:
	var active: bool=inventory.ui.wanted and (presentation_enabled or inventory_revealed())
	var container_id: int=inventory.active_container_id()
	if is_instance_valid(gui_panel_access) and not gui_panel_access.inventory_toggle(active,container_id!=InventoryOwner.INVALID): return
	if container_id!=InventoryOwner.INVALID:
		inventory.activate_open_container(container_id)
		return
	if alloy_party:
		if inventory.alloy_inventory.toggle() and inventory.ui.wanted:
			_alloy_inventory_revealed=gui_suspended
			project_inventory_visibility()
		return
	if active:
		inventory.ui.close_inventory()
		restore_inventory_parent()
		project_inventory_visibility()
		return
	if int(inventory.objects.get(controlled_id,{}).get("replicated",{}).get("field908",0))==3:
		if preload("res://systems/native_data/character_record_values.gd").cfg(text.tables,"ALL_ASSOCIATES_CAN_INTERACT",0)==0:
			chat.append_message({"system":true,"text":text.raw({"strRef":68708})})
			return
	if gui_suspended and not inventory_revealed():
		# Stock 0x14085829a clears suspension on the existing inventory.
		# Keep the other HUD and script windows on their suspended surfaces.
		if not is_instance_valid(inventory_reveal_surface):
			inventory_reveal_surface=modal_surfaces.create_root(controls,layer)
			if not is_instance_valid(inventory_reveal_surface): return
			inventory_reveal_surface.theme=controls.theme
		inventory.ui.set_visibility_parent(inventory_reveal_surface)
		project_inventory_visibility()
	if inventory.ui.wanted:
		inventory.refresh_open_window()
	else:
		inventory.ui.open()
func bind_modal_radials() -> void:
	# A Godot modal lease would prevent input from reaching CX's UiHost.
	if closed or alloy_party: return
	if is_instance_valid(chat_skin) and is_instance_valid(chat_skin.context):
		chat_skin.context.set_drawer_style(context_drawer_enabled)
		apply_drawer_customization(chat_skin.context)
		chat_skin.context.visible=presentation_enabled
		chat_skin.context.process_mode=Node.PROCESS_MODE_INHERIT if presentation_enabled else Node.PROCESS_MODE_DISABLED
	if not is_instance_valid(modal_order): return
	# Bookkeeping only: coverage remains unavailable until verified non-radial
	# modal owners opt in. No53/2 close or input gate is enabled by these leases.
	# Chat creates its wheel only after its asynchronous source models prepare.
	# Repeated completion/bind calls must not retire or promote an existing lease.
	var count:=0
	if is_instance_valid(desktop) and bind_modal_radial(desktop.radial,desktop.retire_current_radial): count+=1
	if is_instance_valid(inventory) and is_instance_valid(inventory.item_context) and bind_modal_radial(inventory.item_context.wheel,retire_item_radial): count+=1
	if is_instance_valid(chat_skin) and bind_modal_radial(chat_skin.context,retire_chat_radial): count+=1
	modal_radials_bound=count==3
func bind_modal_radial(wheel,retire: Callable) -> bool:
	if not is_instance_valid(wheel): return false
	wheel.key_bindings=key_bindings
	if is_instance_valid(modal_surfaces):modal_surfaces.bind_layer(wheel,wheel)
	if wheel.modal_owner_order!=modal_order or wheel.modal_owner_retire!=retire:
		wheel.set_modal_owner(modal_order,retire)
	return wheel.modal_owner_order==modal_order and wheel.modal_owner_retire==retire
func retire_item_radial(expected_request_id: int) -> bool:
	if closed or alloy_party or not is_instance_valid(inventory) or not is_instance_valid(inventory.item_context): return false
	var wheel=inventory.item_context.wheel
	if not is_instance_valid(wheel) or not wheel.active or wheel.request_id!=expected_request_id: return false
	inventory.item_context.cancel(); return true
func retire_chat_radial(expected_request_id: int) -> bool:
	if closed or not is_instance_valid(chat_skin) or not is_instance_valid(chat_skin.context): return false
	var wheel=chat_skin.context
	if not wheel.active or wheel.request_id!=expected_request_id: return false
	wheel.reset(); return true
func request_startup_table(name: String) -> void:
	# UI rule projection only reads these graphs. Borrow the decoder's immutable
	# source instead of deep-copying aliased physical/keyed/ordered row views at
	# both cache levels. Mutable consumers retain Assets' existing copy default.
	var scoped_spell := name=="spells" and not _stock_spell_scope.is_empty()
	var options := {"immutable_source":true}
	if scoped_spell:
		if not text.tables.has("classes"):
			_stock_spell_waiting=true
			return
		_stock_spell_waiting=false
		_stock_spell_classes=text.tables.classes
		var columns:=StockSpellColumns.detachable_columns(_stock_spell_classes)
		if not columns.is_empty():options[StockSpellColumns.DETACH_COLUMNS]=columns
	var id: int=assets.request(name,2017,"2da",options)
	if scoped_spell:
		if id<0:
			_stock_spell_classes={}
			stats.errors.append({"resource":name,"reason":assets.failure})
			text.publish_table(name,{})
			return
		_stock_spell_job=id
	table_jobs[id]=name; startup_jobs[id]={"name":name,"queued_ms":Time.get_ticks_msec()-startup_at}
func mark_hud_started() -> void:
	if not startup_marks.has("hud_presented_ms"): startup_marks.hud_presented_ms=Time.get_ticks_msec()-startup_at
func panel_ready(id: String) -> bool:
	if tables_ready or id in ["options","rest"]: return true
	if id in ["map","inventory"]: return hud_ready
	if id=="journal": return hud_ready and tlk_jobs.is_empty()
	if id=="pvp": return hud_ready and tlk_jobs.is_empty() and text.tables.has("classes")
	return false
func startup_snapshot() -> Dictionary:
	var slow:=startup_finished.duplicate(); slow.sort_custom(func(a,b):return float(a.worker_ms)>float(b.worker_ms)); slow=slow.slice(0,6)
	var result:=startup_marks.duplicate()
	result.merge({"gameplay_visible":presentation_enabled,"gameplay_canvas_visible":layer.visible if is_instance_valid(layer) else false,"chat_visible_in_tree":is_instance_valid(chat) and (chat.active() if alloy_party else chat.is_visible_in_tree())})
	result.merge({"configured_ticks_ms":startup_at,"elapsed_ms":Time.get_ticks_msec()-startup_at,"hud_ready":hud_ready,"tables_ready":tables_ready,"pending_tables":table_jobs.values(),"pending_custom_text":tlk_jobs.size(),"completed_tables":startup_finished.size(),"slowest_tables":slow})
	if is_instance_valid(desktop): result.merge({"party_visible":desktop.party.visible,"quickbar_visible":desktop.quickbar.visible,"party_layout_ready":desktop.party_frame.layout_ready,"quickbar_layout_ready":desktop.quickbar_frame.layout_ready})
	if is_instance_valid(desktop) and desktop.radial_active(): result.radial=desktop.radial_diagnostic()
	return result
func set_inventory_backdrop_opacity(opacity: float) -> void:
	inventory.frame_skin.set_backdrop_opacity(opacity)
	if not alloy_party: inventory_windows.alternate.frame_skin.set_backdrop_opacity(opacity)

func desktop_world_header(header: Dictionary) -> Dictionary:
	var ui: Dictionary = header.get("ui", {})
	return {
		"area": header.get("area", {}), "module": header.get("module", {}),
		"scriptTargeting": ui.get("scriptTargeting"), "scriptTargetingData": ui.get("scriptTargetingData"),
		"spellTargetingOverrides": ui.get("spellTargetingOverrides", {}),
		"playerAttitudes": ui.get("playerAttitudes", []), "partyInviteNotice": ui.get("partyInviteNotice"),
		"partyListRevision": ui.get("partyListRevision", 0), "party": ui.get("party", []),
		"quickbar": ui.get("quickbar", []), "players": ui.get("players", []),
		"playerRosterKnown": ui.get("playerRosterKnown"), "gameMasterPermission": ui.get("gameMasterPermission"),
		"journal": ui.get("journal", {}), "mapPins": ui.get("mapPins", []),
	}
func spell_target_origin() -> Variant:
	# The current area registry already holds the presented actor. The cursor
	# asks only during an admitted spell hover, with no extra pose or pick.
	if closed or not is_instance_valid(world_registry): return null
	var actor: Variant = world_registry.native_owners.get(controlled_id)
	if is_instance_valid(actor) and actor.is_inside_tree() and not actor.is_queued_for_deletion():
		return actor.global_position
	return null

func show_dm_area_debug(message: Dictionary, terrain: Dictionary) -> void:
	if closed or not presentation_admitted or int(message.get("areaId",-1))!=area_id: return
	var permission := preload("res://systems/native_data/player_identity.gd").permission(desktop.state.get("gameMasterPermission"))
	if not permission.available or not permission.permission: return
	var player: Variant = spell_target_origin()
	if not player is Vector3: return
	var mouse: Variant = null
	if is_instance_valid(world_registry) and is_instance_valid(world_camera):
		mouse = world_registry.pick(world_camera, get_viewport().get_mouse_position(), -1, true).get("position")
	var module_name := str(desktop.state.get("module", {}).get("resourceName", ""))
	var area_name := text.raw(desktop.state.get("area", {}).get("name"))
	var lines := preload("res://systems/native_data/dm_area_debug.gd").rows(module_name, area_name, str(message.get("areaTag", "")), player, mouse, terrain)
	for line: Dictionary in lines:
		chat.append_message({"text":line.text,"rich":line,"system":true})

func show_dm_object_debug(message: Dictionary) -> void:
	if closed or desktop.dm_creator_scope() != [generation,area_id,controlled_id]:
		return
	var target_id: Variant = message.get("targetId")
	if not Desktop.PlayerIdentity.integer(target_id, 0xffffffff) or message.get("areaGeneration") != generation \
			or message.get("areaId") != area_id or message.get("actorId") != controlled_id:
		return
	var owner: Dictionary = text.objects.get(int(target_id), {})
	if owner.is_empty() or owner.get("areaId") != area_id or owner.get("objectType") != message.get("targetType") \
			or owner.get("clientKnownLifetime") != message.get("targetLifetime") \
			or desktop.actor().get("clientKnownLifetime") != message.get("actorLifetime") \
			or owner.get("replicationRemoved", false) or owner.get("destroyed", false):
		return
	var table: String = {
		"dm-creature-debug-info": "appearance", "dm-item-debug-info": "itemprops",
		"dm-placeable-debug-info": "placeables", "dm-door-debug-info": "doortypes",
	}.get(message.kind, "")
	if not table.is_empty() and not text.tables.has(table) and catalog.has_resource(table, 2017):
		if not dm_debug_waiting.has(table):
			dm_debug_waiting[table] = []
		dm_debug_waiting[table].append(message)
		if not table_jobs.values().has(table):
			request_startup_table(table)
		return
	var lines: Array[Dictionary] = []
	match message.kind:
		"dm-trigger-debug-info":
			lines = DmDebug.trigger(message, text)
		"dm-placeable-debug-info", "dm-door-debug-info":
			lines = DmDebug.environment_rules(message, owner, area_id, text, text.tables.get(table, {}))
		"dm-item-debug-info":
			lines = DmDebug.item(message, owner, text, text.tables.get(table, {}))
		"dm-creature-debug-info":
			var position: Variant = null
			var instance: Node3D = world_registry.native_owners.get(int(target_id)) if is_instance_valid(world_registry) else null
			if is_instance_valid(instance) and not instance.is_queued_for_deletion():
				var local := instance.global_position
				position = Vector3(local.x, -local.z, local.y)
			lines = DmDebug.creature(message, owner, desktop.state.get("area", {}), position,
				actor_names.name(owner, actor_name_context()), text, text.tables.get(table, {}))
	for line: Dictionary in lines:
		chat.append_message({"text": line.text, "rich": line, "system": true})

# A removal can erase the only record of the lifetime before the next
# frame. Publish the old identity here, including on same-ID replacement.
func _retire_speech_source(previous: Dictionary, next: Dictionary) -> void:
	const Anchor=preload("res://systems/native_data/overhead_speech_anchor.gd")
	var witness:=Anchor.witness(previous)
	if witness.is_empty():return
	if Anchor.matches_witness(next,witness) and next.get("areaId")==area_id \
			and not next.get("replicationRemoved",false) and not next.get("destroyed",false):return
	speech_source_retired.emit(overhead_context(),witness)

func _snapshot_disclosures(objects: Array, same_scope: bool) -> void:
	var previous: Dictionary=text.objects
	text.objects={}
	for object in objects: text.objects[int(object.id)]=object
	if same_scope and alloy_party and speech_source_retired.has_connections():
		for id in previous:_retire_speech_source(previous[id],text.objects.get(id,{}))

func _update_disclosures(objects: Array, removed: Array) -> Array:
	var observe:=alloy_party and speech_source_retired.has_connections()
	for value in removed:
		var id:=int(value)
		if observe and text.objects.has(id):_retire_speech_source(text.objects[id],{})
		text.objects.erase(id)
	var changed_ids: Array=[]
	for object in objects:
		var id:=int(object.id)
		if observe and text.objects.has(id):_retire_speech_source(text.objects[id],object)
		text.objects[id]=object
		changed_ids.append(id)
	return changed_ids

func set_world(epoch: int,area: int,controlled: int,objects: Array,raw_inventory: Dictionary={},header: Dictionary={}) -> void:
	var began:=Timing.begin()
	if generation != epoch or area_id != area or controlled_id != controlled:
		if alloy_party and generation == epoch and conversation.opened: chat.dialog.end()
		crafting_dialog.reset()
		stock_window_slots.end_gameplay_scope()
	if inventory_revealed() and [generation,area_id,controlled_id]!=[epoch,area,controlled]:
		restore_inventory_parent()
		project_inventory_visibility()
	if generation!=epoch:
		conversation.reset(); examine.reset(); examine_message.clear(); clear_examine_requests();pending_speech_logs.clear();pending_quick_chat.clear()
		if not alloy_party: clear_floating()
	elif alloy_party and (area_id!=area or controlled_id!=controlled):
		conversation.reset()
		examine.reset(); examine_message.clear(); clear_examine_requests()
	Timing.finish("snapshot_ui_reset_ms",began); began=Timing.begin()
	var same_scope:=generation==epoch and area_id==area
	generation=epoch; area_id=area; controlled_id=controlled
	_snapshot_disclosures(objects,same_scope)
	observe_actor_names(header,objects)
	if is_instance_valid(overhead):overhead.observe_sources()
	if is_instance_valid(script_floating):script_floating.observe_sources()
	if is_instance_valid(overhead_popup_registry):overhead_popup_registry.observe_snapshot()
	drain_speech_logs()
	Timing.finish("snapshot_ui_object_map_ms",began); began=Timing.begin()
	inventory.set_world(epoch,area,controlled,objects,raw_inventory)
	if is_instance_valid(inventory_windows): inventory_windows.synchronize(epoch,area,controlled,raw_inventory)
	Timing.finish("snapshot_ui_inventory_ms",began); began=Timing.begin()
	desktop.set_world(epoch,area,controlled,text.objects,desktop_world_header(header))
	if not dm_debug_waiting.is_empty() and desktop.dm_creator_scope().is_empty(): dm_debug_waiting.clear()
	Timing.finish("snapshot_ui_desktop_ms",began)
	if is_instance_valid(gui_panel_access): gui_panel_access.observe_header(header.get("ui",{}).get("guiPanelAccess"))
	barter.set_world(epoch,area,controlled,text.objects,header.get("ui",{}).get("barter",{}))
	examine_skin.sync()
func mirror_world_movement(epoch: int, area: int, rows: Array) -> void:
	if epoch != generation or area != area_id: return
	var controlled_pose_changed := false
	for row in rows:
		var id := int(row.id)
		var known: Dictionary = text.objects.get(id, {})
		if known.is_empty() or known.get("clientKnownLifetime") != row.clientKnownLifetime: continue
		if id == controlled_id:
			var before: Dictionary = known.get("replicated", {})
			var after: Dictionary = row.replicated
			controlled_pose_changed = controlled_pose_changed or before.get("position") != after.get("position") \
				or before.get("orientation") != after.get("orientation")
		text.objects[id] = row
		if is_instance_valid(inventory) and is_same(inventory.objects.get(id), known):
			inventory.objects[id] = row
	if controlled_pose_changed and is_instance_valid(desktop) and desktop.area_map.wanted:
		desktop.refresh_map_marker()

func update_world(epoch: int,area: int,controlled: int,objects: Array,removed: Array,raw_inventory: Dictionary={},header: Dictionary={}) -> void:
	if epoch!=generation or area!=area_id: return
	var began:=Timing.begin()
	if controlled_id != controlled:
		if alloy_party and conversation.opened:
			chat.dialog.end()
			conversation.reset()
		crafting_dialog.reset()
	if alloy_party and controlled_id!=controlled:
		examine.reset(); examine_message.clear(); clear_examine_requests()
	if inventory_revealed() and controlled_id!=controlled:
		restore_inventory_parent()
		project_inventory_visibility()
	controlled_id=controlled
	var changed_ids:=_update_disclosures(objects,removed)
	Timing.finish("snapshot_ui_object_map_ms",began); began=Timing.begin()
	observe_actor_names(header,objects,removed)
	Timing.finish("snapshot_ui_actor_names_ms",began); began=Timing.begin()
	if is_instance_valid(overhead):overhead.observe_sources(changed_ids,removed)
	if is_instance_valid(script_floating):script_floating.observe_sources(changed_ids,removed)
	if is_instance_valid(overhead_popup_registry):overhead_popup_registry.observe(changed_ids,removed)
	drain_speech_logs()
	Timing.finish("snapshot_ui_speech_ms",began); began=Timing.begin()
	inventory.update_world(epoch,area,controlled,objects,removed,raw_inventory)
	if is_instance_valid(inventory_windows): inventory_windows.synchronize(epoch,area,controlled,raw_inventory)
	Timing.finish("snapshot_ui_inventory_ms",began); began=Timing.begin()
	desktop.set_world(epoch,area,controlled,text.objects,desktop_world_header(header))
	if not dm_debug_waiting.is_empty() and desktop.dm_creator_scope().is_empty(): dm_debug_waiting.clear()
	Timing.finish("snapshot_ui_desktop_ms",began)
	if is_instance_valid(gui_panel_access): gui_panel_access.observe_header(header.get("ui",{}).get("guiPanelAccess"))
	barter.set_world(epoch,area,controlled,text.objects,header.get("ui",{}).get("barter",{}))
	examine_skin.sync()
func receive(message: Dictionary,epoch: int,transport_connection: Variant=null) -> void:
	if closed: return
	if message.get("major") == 33 and message.get("minor") in [1,2,3,6,7]:
		if epoch == generation: show_dm_object_debug(message)
		return
	if transport_connection!=null and message.get("kind")=="combat-feedback" and preload("res://systems/native_data/overhead_speech_scope.gd").integer(message.get("type"),93,94) and is_instance_valid(script_floating):
		# The native common log tail belongs to the admitted connection, even
		# while its widget's area/creature is unavailable. Never recover an
		# explicit malformed envelope through the weaker legacy queue.
		var received_script: Dictionary=script_floating.receive(message,transport_connection,epoch)
		if not received_script.get("ready",false):stats.stale_messages+=1
		return
	if message.get("kind")=="combat-feedback" and preload("res://systems/native_data/overhead_speech_scope.gd").integer(message.get("type"),93,94) and message.has("nativeTextEvent") and is_instance_valid(script_floating):
		# Native script prompts and their optional log echo do not wait on
		# unrelated menus/tables or enter the legacy combat-floaty renderer.
		var provenance: Variant=message.nativeTextEvent
		if not preload("res://systems/native_data/overhead_speech_scope.gd").valid_header(provenance) or int(provenance.generation)!=epoch:
			stats.stale_messages+=1;return
		if provenance.has("areaId") and provenance.areaId==null:
			# A captured-but-unknown area cannot anchor a widget. Its log still
			# belongs to the already accepted connection and generation.
			var accepted: Variant=native_connection_query.call() if native_connection_query.is_valid() else null
			if not preload("res://systems/native_data/overhead_speech_scope.gd").integer(accepted,0,9007199254740991) or provenance.get("connection")!=accepted:stats.stale_messages+=1;return
		else:script_floating.receive(message);return
	# If provenance capture failed, the Host still forwards the original
	# packet. Preserve its existing log queue; present() suppresses the old
	# widget path for93/94 rather than inventing a source reference.
	# Ordinary overhead speech is independent of inventory/class/feat tables.
	# Keep the unchanged chat-log queue, but publish speech at receipt so cold
	# optional menus cannot postpone it or restart its native GUI-delta timer.
	var speech_receipt: Dictionary={}
	if message.get("kind")=="server-speech":
		speech_receipt=capture_speech_text(message)
		if alloy_party: speech_received.emit(overhead_context(),speech_receipt)
		elif is_instance_valid(overhead):overhead.receive(message,speech_receipt)
	if message.get("kind")=="gui-panel-access-event":
		if is_instance_valid(gui_panel_access): gui_panel_access.receive_event(message.get("event"))
		return # Connection-scoped; outer session admission rejects old connections.
	if message.get("kind")=="inventory-window-status":
		if epoch==generation and is_instance_valid(inventory_windows):
			inventory_windows.observe(message.get("windows",{}))
			stock_window_slots.resume_pending_placement()
		return
	if str(message.kind).begins_with("barter-"):
		if epoch==generation:
			barter.receive(message)
			stock_window_slots.request_refresh()
		if message.kind!="barter-reject": return
	if str(message.kind).begins_with("nui-"): nui.receive(message); return
	if message.kind=="native-action-result":
		if epoch == generation and message.get("action") == "native-panel" and message.get("journalSend") is Dictionary:
			journal_sent.emit(message.journalSend)
		if message.get("action") == "native-chat" and message.has("craftingRequestId"):
			if epoch == generation: crafting_dialog.chat_result(message)
			return
		if message.get("action","") in ["native-chat","native-chat-party"]:
			if epoch==generation and int(message.get("areaId",-1))==area_id and int(message.get("actorId",-1))==controlled_id and not message.get("accepted",false):
				chat.append_message({"system":true,"category":"client-notice","text":str(message.get("text","Chat request could not be sent."))})
			return
		if epoch==generation:
			barter.receive(message)
			desktop.receive(message); inventory.receive(message)
			examine_skin.receive(message)
			stock_window_slots.resume_pending_placement()
		return
	# Native CC/11 types 50 and 51 announce acquired and lost items.
	# Invalidate at receipt, before presentation can spread a burst over
	# many frames. Continue through the normal chat queue unmodified.
	if epoch == generation and message.kind == "combat-feedback" and int(message.get("type", -1)) in [50, 51] and is_instance_valid(inventory):
		inventory.observe_item_feedback(Time.get_ticks_msec())
	if message.kind in ["inventory-result","inventory-ack","inventory-command-result","store-transaction","store-close"]:
		if epoch==generation:
			if message.get("inventoryRole","")=="alternate" or bool(message.get("alternate",false)):
				if is_instance_valid(inventory_windows): inventory_windows.receive(message)
			else: inventory.receive(message)
			stock_window_slots.resume_pending_placement()
			examine_skin.receive(message)
		return
	if message.kind=="custom-token":
		if int(message.id)>=0: text.custom_tokens[int(message.id)]=str(message.text)
		text.mark_changed()
		floating_text_data_changed()
		return
	if message.kind=="tlk-overrides":
		for row in message.entries:
			text.set_native_override(int(row.strRef),str(row.text))
		text.mark_changed()
		floating_text_data_changed()
		return
	if queue.size()>=512: stats.errors.append("Native UI protocol queue exceeds bound"); return
	var queued := {"generation":epoch,"message":message.duplicate(true),"speechText":speech_receipt}
	if alloy_party and message.kind=="examine" and epoch==generation:
		queued.examine_scope=[area_id,controlled_id]
		if message.get("type")=="item" and not message.get("close",false):
			queued.examine_item=examine_skin.item_identity(int(message.targetId))
	queue.append(queued)
func capture_speech_text(message: Dictionary) -> Dictionary:
	var receipt:=SpeechText.capture(message,text,overhead_context())
	receipt.header=SpeechHeader.capture(message,text,overhead_context())
	if SpeechHeader.native_actor_mode(receipt.header)=="native":
		# Copies a ready stored value, or seals the exact event's pending P
		# publication before the menu queue or a newer raw snapshot can change it.
		SpeechHeader.prepare_name(receipt.header,text,overhead_context(),{},actor_names)
	return receipt
func actor_name_context() -> Dictionary:
	var current:=overhead_context();current.actorNameHistoryComplete=actor_name_history_complete;return current
func observe_actor_names(header: Dictionary,objects: Array,removed: Array=[]) -> void:
	var history: Variant=header.get("actorNameHistory")
	actor_name_history_complete=history is Dictionary and preload("res://systems/native_data/overhead_speech_scope.gd").integer(history.get("version"),1,1) and history.get("complete") is bool and history.complete
	var current:=actor_name_context()
	for id in removed:actor_names.retire(int(id))
	actor_names.observe_world(objects,text,current)
func overhead_context() -> Dictionary:
	return {"connection":native_connection_query.call() if native_connection_query.is_valid() else null,"generation":generation if generation>=0 else null,"areaId":area_id if area_id>=0 else null,"enabled":not closed and presentation_enabled}
func overhead_source(id: int) -> Dictionary:return text.objects.get(id,{})
static func popup_settings_from(value: Dictionary)->Dictionary:
	var cleaned:=ChatPreferences.clean(value)
	return {"mode":cleaned[ChatPreferences.TEXT_BUBBLE_KEY],"largeFont":cleaned[DialogFont.KEY]}
func _alloy_font_changed(large: bool) -> void:
	if closed: return
	var values := {DialogFont.KEY:large}
	desktop.party_frame.apply_dialog_preferences(values)
	desktop.quickbar_frame.apply_dialog_preferences(values)
	popup_preferences_changed(values)

func _popup_preferences(values: Dictionary) -> Dictionary:
	if alloy_party: return {"largeFont":values[DialogFont.KEY]}
	return popup_settings_from(values)
func popup_settings()->Dictionary:return popup_preferences.duplicate()
func popup_visual_ready(id: int,visual_source: Dictionary,visual_scope: Array)->void:
	if closed or not is_instance_valid(overhead):return
	var current:=overhead_context()
	if visual_scope!=[current.connection,current.generation,current.areaId]:return
	overhead.popup_visual_ready(id,visual_source,visual_scope)
func popup_preferences_changed(value: Dictionary)->void:
	if closed:return
	var next:=_popup_preferences(value)
	if next==popup_preferences:return
	popup_preferences=next
	if is_instance_valid(desktop) and is_instance_valid(desktop.sheet_frame): desktop.sheet_frame.set_large_dialog_font(bool(next.largeFont))
	if is_instance_valid(overhead_popup_registry):overhead_popup_registry.apply_preferences(next)
func popup_name_caption(id: int)->Dictionary:
	return preload("res://systems/native_data/popup_name_cache.gd").capture(text.objects.get(id,{}),text)
func popup_restoration(_id: int,record: Dictionary)->Dictionary:
	# Exact known bypasses of6e9900's CR/relative-level decoration branch.
	# Target stats+90 has no certified received owner; never substitute missing
	# CR with0, appearance data or an Examine-only disclosure.
	if record.cachedRaw.is_empty() or record.cacheOwnerId==0x7f000000 or record.cacheOwnerId==controlled_id:return {"ready":true,"rawBytes":record.cachedRaw,"rich":record.cachedRich}
	return {"ready":false,"reason":"Native CR-relative popup restoration provider is unavailable."}
func overhead_anchor(id: int,witness: Array,scope: Array) -> Dictionary:
	return overhead_anchor_query.call(id,witness,scope) if overhead_anchor_query.is_valid() else {"ready":false}
func script_floating_anchor(id: int,witness: Array,scope: Array,height: float) -> Dictionary:
	return script_floating_anchor_query.call(id,witness,scope,height) if script_floating_anchor_query.is_valid() else {"ready":false}
func script_floating_object_delta(id: int,witness: Array,scope: Array) -> Variant:
	return script_floating_object_delta_query.call(id,witness,scope) if script_floating_object_delta_query.is_valid() else null
func floating_text_data_changed() -> void:
	if is_instance_valid(script_floating):script_floating.data_changed()
	actor_names.data_changed(text,actor_name_context())
	drain_speech_logs()
	drain_quick_chat()
func overhead_nameplate_state(id: int,row: Dictionary,caption: Dictionary) -> Dictionary:
	var has_speech:=is_instance_valid(overhead)
	if has_speech and not caption.is_empty():
		overhead.update_owner_caption(id,preload("res://systems/native_data/overhead_speech_anchor.gd").witness(row),caption)
	if is_instance_valid(overhead_popup_registry):
		# One registration supplies both the speech-priority check and the
		# caption's existing preferences and lifetime for the hover view.
		var record: Dictionary=overhead_popup_registry.caption_record(id,row)
		return {"claimed":has_speech and int(record.get("timedFlag",0))!=0,"record":record}
	return {"claimed":has_speech and overhead.has_popup(id,row),"record":{}}
func native_female_absent(recorded: bool,key: String,path: String)->bool:
	if not path.is_empty():return not FileAccess.file_exists(path)
	if not recorded:return true # Explicitly no file path and no resource candidate.
	# Recorded path lookup can also fail hash validation. A present manifest
	# entry with an unreadable body is not proof of absence and must not alias.
	var manifest: Variant=catalog.get("manifest")
	if not manifest is Dictionary or not manifest.get("talk") is Dictionary:return false
	var primary: String="custom" if key=="custom_female" else "base"
	return manifest.talk.has(primary) and not manifest.talk.has(key)
func publish_custom_native_family()->void:
	if custom_tlk_requested and tlk_jobs.is_empty() and not custom_tlk_load_failed and custom_tlk_primary_loaded and (custom_tlk_female_absent or custom_tlk_female_loaded):text.publish_native_family(true,custom_tlk_female_absent)
func prepared(id: int,result: Dictionary) -> void:
	if closed: return
	if examine_jobs.has(id):
		var name:=str(examine_jobs[id]); examine_jobs.erase(id); examine_pending.erase(name)
		if not str(result.error).is_empty(): stats.errors.append({"resource":name,"reason":result.error}); text.publish_table(name,{})
		else: text.publish_table(name,result.value)
		refresh_examine_properties(); return
	if tlk_jobs.has(id):
		var female: bool=tlk_jobs[id]; tlk_jobs.erase(id)
		var target=text.custom_female if female else text.custom
		if not str(result.error).is_empty():custom_tlk_load_failed=true;stats.errors.append(result.error)
		elif not target.open_bytes(result.bytes):custom_tlk_load_failed=true;stats.errors.append(target.failure)
		elif female:custom_tlk_female_loaded=true
		else:custom_tlk_primary_loaded=true
		publish_custom_native_family()
		text.mark_changed()
		floating_text_data_changed()
		if is_instance_valid(desktop): desktop.signatures.erase("party"); desktop.dirty=true
		if is_instance_valid(gui_panel_access): gui_panel_access.drain()
		return
	if table_jobs.has(id):
		var name:=str(table_jobs[id])
		var scoped_spell:=id==_stock_spell_job and name=="spells"
		var class_source: Dictionary={}
		if scoped_spell:
			class_source=_stock_spell_classes
			_stock_spell_job=-1
			_stock_spell_classes={}
		table_jobs.erase(id)
		if startup_jobs.has(id):
			var row: Dictionary=startup_jobs[id]; startup_jobs.erase(id)
			row.merge({"completed_ms":Time.get_ticks_msec()-startup_at,"worker_ms":float(result.get("worker_ms",0)),"read_ms":float(result.get("read_ms",0)),"queue_ms":float(result.get("phases",{}).get("service_queue_ms",0)),"decode_ms":float(result.get("timings",{}).get("decode_ms",0)),"memory_decode_hit":bool(result.get("memory_decode_hit",false)),"bytes":result.get("bytes",PackedByteArray()).size(),"error":str(result.get("error",""))}); startup_finished.append(row)
		if not str(result.error).is_empty(): stats.errors.append({"resource":name,"reason":result.error}); text.publish_table(name,{})
		elif scoped_spell:
			if _stock_spell_catalog==null or _stock_spell_catalog.get_ref()!=catalog \
				or not is_same(text.tables.get("classes"),class_source) \
				or not text.adopt_stock_spell_rules(_stock_spell_scope,StockSpellColumns.publication(
					_stock_spell_scope,result.sha256,class_source,result.value,result.get("stock_detached_spell_fields",{}))):
				stats.errors.append({"resource":name,"reason":"Stale SPELLS source publication"})
				text.publish_table(name,{})
		else: text.publish_table(name,result.value)
		if dm_debug_waiting.has(name):
			var ready: Array = dm_debug_waiting[name]
			dm_debug_waiting.erase(name)
			for reply in ready: show_dm_object_debug(reply)
		if name=="classes" and _stock_spell_waiting:request_startup_table("spells")
		floating_text_data_changed()
		if is_instance_valid(desktop): desktop.ability_table_ready()
		if is_instance_valid(gui_panel_access): gui_panel_access.drain()
		return
	if not portrait_jobs.has(id): return
	var job: Dictionary=portrait_jobs[id]; portrait_jobs.erase(id)
	if int(job.generation)!=generation or not examine.visible or int(examine.state.get("revision",-1))!=int(job.revision): return
	if not str(result.error).is_empty(): stats.errors.append({"portrait":job.name,"reason":result.error}); return
	var texture=pool.texture(result)
	if texture==null: stats.errors.append(pool.failure); return
	if examine.set_native_portrait(preload("res://systems/native_ui_art.gd").portrait_texture(texture),int(job.target),int(job.revision)):
		examine.portrait.flip_v=true; stats.portraits+=1
func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_ui",began)
func _profile_process(_delta: float) -> void:
	if closed: return
	if not alloy_party: update_floating()
	if not bindings_installed and not table_jobs.values().has("keymap"):
		key_bindings.install(text.tables.get("keymap",{}),text.base.language); bindings_installed=true; startup_marks.bindings_ready_ms=Time.get_ticks_msec()-startup_at
	if not hud_ready and not HUD_TABLES.any(func(name):return table_jobs.values().has(name)):
		text.import_tokens(); hud_ready=true; startup_marks.hud_rules_ready_ms=Time.get_ticks_msec()-startup_at
		floating_text_data_changed()
		if is_instance_valid(desktop): desktop.dirty=true
		if is_instance_valid(gui_panel_access): gui_panel_access.drain()
	if not table_jobs.is_empty() or not tlk_jobs.is_empty(): return
	if not tables_ready:
		tables_ready=true; startup_marks.all_rules_ready_ms=Time.get_ticks_msec()-startup_at; barter.refresh()
		if is_instance_valid(desktop): desktop.signatures.erase("party"); desktop.dirty=true
		if is_instance_valid(gui_panel_access): gui_panel_access.drain()
	if speech_text_revision!=text.revision:
		speech_text_revision=text.revision;actor_names.data_changed(text,actor_name_context());drain_speech_logs()
		drain_quick_chat()
	if queue.is_empty() or int(queue[0].generation)>generation: return
	var next: Dictionary=queue.pop_front()
	if int(next.generation)!=generation: stats.stale_messages+=1; return
	if next.has("examine_scope") and (next.examine_scope!=[area_id,controlled_id] or \
			next.has("examine_item") and next.examine_item!=examine_skin.item_identity(int(next.message.targetId)) or \
			next.message.has("inventoryAdmission") and not examine_skin.current_inventory_item(next.message) or \
			next.message.has("merchantAdmission") and not examine_skin.current_merchant_item(int(next.message.targetId),int(next.message.merchantAdmission))):
		stats.stale_messages+=1
		return
	present(next.message,next.get("speechText",{})); stats.messages+=1
func speech(message: Dictionary,receipt: Dictionary={},include_diagnostic: bool=false) -> Dictionary:
	var channel:=int(message.channel)
	if channel==7: return {}
	var system:=channel in [5,15]; var object: Dictionary=text.objects.get(int(message.get("objectId",-1)),{})
	# System channels take the direct AppendToMsgBuffer branch at 0x14077dee2.
	include_diagnostic=include_diagnostic and not system
	var remote:=channel>=0 and channel<31 and ((0x401e4054>>channel)&1)!=0
	if receipt.is_empty():receipt=capture_speech_text(message)
	if not receipt.has("header"):receipt.header=SpeechHeader.capture(message,text,overhead_context())
	if object.is_empty() and not system and channel not in [11,12] and not remote and SpeechHeader.native_actor_mode(receipt.header)=="legacy":return {}
	var context:=int(message.get("contextId",controlled_id));var raw: String
	var source_bytes: Variant
	if channel in SpeechText.CHANNELS:
		if receipt.is_empty():receipt=SpeechText.capture(message,text,overhead_context())
		var resolved:=SpeechText.prepare(receipt,text,overhead_context(),true)
		if not resolved.get("ready",false):return {"pending":true} if resolved.get("pending",false) else {}
		raw=str(resolved.body)
		if alloy_party: source_bytes=resolved.get("bytes")
	elif channel in [1,2,3,4,5,6,14,17,18,19,20,22,30]:
		raw=text.raw(message.text,0) # Native literal body; font markup is parsed below.
		var event: Variant=message.get("nativeTextEvent")
		if event is Dictionary and event.get("nativeByteProjection")=="windows-1252" and (message.text is String or message.text is Dictionary and message.text.has("text")):
			if alloy_party: source_bytes=preload("res://systems/native_data/native_text_encoding.gd").encode(raw,0).get("bytes")
			raw=preload("res://systems/native_data/native_text_encoding.gd").display_transport_text(raw)
	else:raw=text.resolve(message.text,context)
	if raw.is_empty() and (not include_diagnostic or (channel in SpeechText.CHANNELS and str(receipt.get("fetchedBody","")).is_empty())):return {}
	# Callers of the older body-only receipt API have no captured header yet.
	# Actual receive() captures both at the same boundary before any queue.
	var header_state: Dictionary={}
	if channel in SpeechText.LOCALIZED:
		header_state={"nativeB8":0,"nativeBC":0}
		if receipt.has("context"):header_state.context=receipt.context
	var name:=""
	var native_name_resolved:=false
	if not system and (remote and message.has("speakerName") or SpeechHeader.native_actor_mode(receipt.header)!="legacy"):
		var named:=SpeechHeader.prepare_name(receipt.header,text,overhead_context(),header_state,actor_names)
		if not named.get("ready",false):return {"pending":true} if named.get("pending",false) else {}
		name=str(named.name);native_name_resolved=true
	elif not system:
		# Canonical actor stored-name provenance is a separate remaining port:
		# U/party labels are not proof of stats+40 or P/actor cached bytes.
		name=text.name(null,int(message.get("objectId",-1)))
		if name.is_empty():name=text.raw({"strRef":5189})
	# Receiver name selection precedes the channel-label fetch. Base labels
	# use gender0/parseFlag0; only runtime overrides invoke native ParseStr.
	var prepared_prefix:=SpeechHeader.prepare_prefix(receipt.header,text,overhead_context(),header_state)
	if not prepared_prefix.get("ready",false):return {"pending":true} if prepared_prefix.get("pending",false) else {}
	var prefix:=str(prepared_prefix.prefix)
	var diagnostic:=""
	if include_diagnostic:
		# HandleServerToPlayerChat logs the pre-ParseStr body of 11/12.
		# Other channels use their decoded body before combat/pane formatting.
		var body:=str(receipt.get("fetchedBody",raw)) if channel in SpeechText.LOCALIZED else raw
		diagnostic=speech_diagnostic(message,object,name,prefix,body)
	if raw.is_empty():return {"speechDiagnostic":diagnostic,"onlyDiagnostic":true}
	if channel in [14,30]: prefix="["+prefix+"] "
	var result:={"kind":"chat","channel":channel,"system":system,"objectId":message.get("objectId",-1),"nativeNameResolved":native_name_resolved}
	if alloy_party:
		var header: String=(name+": " if not name.is_empty() or native_name_resolved else "")+prefix
		result.cx_raw=header+raw
		if source_bytes is PackedByteArray:
			result.cx_header=header
			result.cx_body=source_bytes
	else:
		result.name=Rich.parse(name)
		result.rich=Rich.parse(prefix+raw)
		result.text=Rich.parse(raw).text
	if not system: result.reply=ChatReply.presentation(int(message.get("objectId",-1)),text.objects,desktop.state.get("players",[]) if is_instance_valid(desktop) else [],text)
	if include_diagnostic:result.speechDiagnostic=diagnostic
	return result

func speech_diagnostic(message: Dictionary,object: Dictionary,name: String,prefix: String,body: String) -> String:
	# Receiver 0x14077ce08 through 0x14077e8b4. The name is formatted
	# in a separate copy from the rendered line and retains the TLK spaces.
	var channel:=int(message.channel)
	match channel:
		1,8,11,12,17: name+=": [Talk]"
		2,3,4,6,9,10,18,19,20,22: name+=": "+prefix
		14,30: name+=": ["+prefix+"] "
	var envelope: Variant=message.get("nativeTextEvent")
	if envelope is Dictionary and envelope.get("speakerPeer") is Dictionary:
		var current:=overhead_context()
		var event:=SpeechScope.event(message,SpeechScope.context(current.connection,current.generation,current.areaId))
		var peer: Dictionary=envelope.speakerPeer
		if event.get("anchor",false) and event.source.objectType==5 and int(event.source.id)==int(message.get("objectId",-1)) and int(object.get("objectType",0))==5 and peer.get("account") is String:
			return "[%s] %s %s " % [TextEncoding.display_transport_text(peer.account),name,body]
	return "%s %s " % [name,body]

func publish_speech_row(row: Dictionary) -> void:
	var diagnostic: String=row.get("speechDiagnostic","")
	row.erase("speechDiagnostic")
	if not row.get("onlyDiagnostic",false):
		chat.append_message(row)
		stats.speech+=1
	if not diagnostic.is_empty():print(diagnostic)

func collect_speech_row(message: Dictionary,receipt: Dictionary) -> Dictionary:
	return speech(message,receipt,speech_text_logging_enabled.is_valid() and speech_text_logging_enabled.call())

func drain_speech_logs() -> void:
	if closed or pending_speech_logs.is_empty() or not table_jobs.is_empty() or not tlk_jobs.is_empty():return
	var waiting: Array=pending_speech_logs;pending_speech_logs=[]
	for entry in waiting:
		if int(entry.generation)!=generation or entry.connection!=overhead_context().connection:continue
		var row:=collect_speech_row(entry.message,entry.receipt)
		if row.get("pending",false):pending_speech_logs.append(entry)
		elif not row.is_empty():publish_speech_row(row)

func log_local_emote(animation: int, voice: int) -> void:
	var reference:=Desktop.QuickbarRadial.emote_log_reference(animation,voice)
	var label:=text.raw({"strRef":reference}) if reference>=0 else "Unknown"
	print("[EMOTE] [%s] ** %s **" % [Chat.log_timestamp(),label])

func receive_quick_chat_caption(str_ref: int,metadata: Dictionary,hide_log: bool) -> void:
	if closed or not is_instance_valid(chat):return
	var caption:={"strRef":str_ref,"metadata":metadata,"hideLog":hide_log}
	if not publish_quick_chat(caption) and pending_quick_chat.size()<256:
		pending_quick_chat.append(caption)

func drain_quick_chat() -> void:
	if pending_quick_chat.is_empty():return
	var waiting: Array=[]
	for caption in pending_quick_chat:
		if not publish_quick_chat(caption):waiting.append(caption)
	pending_quick_chat=waiting

func publish_quick_chat(caption: Dictionary) -> bool:
	var metadata: Dictionary=caption.metadata
	var current:=overhead_context()
	var scope:=SpeechScope.context(current.connection,current.generation,current.areaId)
	var message:={"nativeTextEvent":metadata,"channel":1}
	var received:=SpeechScope.event(message,scope)
	if not received.get("ready",false) or not received.get("anchor",false):return true
	var id:=int(received.source.id)
	var speaker:=overhead_source(id)
	if not SpeechScope.received_source(received,speaker,scope).get("ready",false):return true
	if not caption.has("body"):
		if int(caption.strRef)&0x01000000 and not tlk_jobs.is_empty():return false
		var selected:=text.fetch_native_reference(int(caption.strRef),0)
		if not selected.get("found",false) or str(selected.text).is_empty():return true
		caption.body=str(selected.text)
		if selected.get("bytes") is PackedByteArray:
			caption.bodyBytes=selected.bytes
			if selected.get("override",false):
				caption.body=TextEncoding.decode(selected.bytes,int(text.base.language),true,true).get("text",caption.body)
	if not caption.has("header"):
		message.objectId=id
		caption.header=SpeechHeader.capture(message,text,current)
	var name: String
	match SpeechHeader.native_actor_mode(caption.header):
		"native":
			var named:=SpeechHeader.stored_actor(caption.header,text,current,actor_names)
			if not named.get("ready",false):return not named.get("pending",false)
			name=str(named.text)
		"legacy":
			name=text.name(null,id)
		_:
			return true
	var body: String=caption.body
	var controlled: Variant=metadata.get("controlledId")
	var is_self: bool=controlled!=null and id==int(controlled)
	var peer: Variant=metadata.get("speakerPeer")
	var has_peer: bool=peer is Dictionary and SpeechScope.integer(peer.get("id"),0,SpeechScope.MAX_ID)
	var prefix:="<c"+String.chr(0x8f)+String.chr(0x7f)+String.chr(0xff)+">"
	var line:=prefix+name+": "+quick_chat_talk_color+body
	# Quick Chat 22/0 uses the Talk mask and only gives the controlled
	# speaker a reply link. The caption and explicit SSF WAV are independent.
	if not caption.hideLog and (not is_self or has_peer):
		var players: Array=[[int(peer.id),{"objectId":id,"name":str(peer.account)}]] if is_self and has_peer else []
		var reply:=ChatReply.presentation(id,text.objects,players,text)
		if alloy_party:
			var row:={"kind":"chat","channel":1,"objectId":id,"cx_raw":line,"reply":reply}
			if caption.has("bodyBytes"):
				row.cx_header=prefix+name+": "+quick_chat_talk_color
				row.cx_body=caption.bodyBytes
			chat.append_message(row)
		else:
			chat.append_message({"kind":"chat","channel":1,"chat_mask":2,"objectId":id,"rich":Rich.parse(line),"text":Rich.parse(body).text,"reply":reply})
		stats.speech+=1
	if alloy_party or is_instance_valid(overhead):
		var bracketed: bool=not is_self and controlled!=null and has_peer
		var raw:=PackedByteArray()
		# Retain the TLK byte stream for a later bubble refit. Rich spans
		# carry the decoded display text, including localized codepages.
		if caption.has("bodyBytes"):
			var encoded_name:=TextEncoding.encode(name,int(text.base.language),true)
			if encoded_name.get("ready",false):
				var before:=CaptionState.encoded("[" if bracketed else prefix)
				var after:=CaptionState.encoded("]: " if bracketed else ": "+quick_chat_talk_color)
				raw=before.bytes+encoded_name.bytes+after.bytes+caption.bodyBytes
		var popup: String="["+name+"]: "+body if bracketed else line
		if alloy_party:quick_chat_received.emit(current,metadata,popup,raw)
		elif is_instance_valid(overhead):overhead.quick_chat(metadata,popup,raw)
	return true
func clear_floating() -> void:
	for row in floating_rows:
		if is_instance_valid(row.label): row.label.queue_free()
	floating_rows.clear()
func apply_combat_feedback_preferences(values: Dictionary) -> void:
	feedback.floating_feedback_enabled = values.floatingFeedback
	feedback.damage_totals_only = values.damageTotalsOnly
	feedback.damage_totals_prefix = feedback.DamageTotalsColor.prefix(values.get("damageTotalsColor", feedback.DamageTotalsColor.DEFAULT))

func add_floating(row: Dictionary) -> void:
	if floating_rows.size()>=64:
		var old: Dictionary=floating_rows.pop_front(); old.label.queue_free()
	var label:=preload("res://systems/server_text.gd").label({})
	label.push_paragraph(HORIZONTAL_ALIGNMENT_CENTER); preload("res://systems/server_text.gd").append(label,row.rich); label.pop()
	label.mouse_filter=Control.MOUSE_FILTER_IGNORE; label.scroll_active=false; label.custom_minimum_size.x=500
	var style: int = overhead.enhancement.get("floating_style", 0) if is_instance_valid(overhead) else 0
	preload("res://systems/native_data/overhead_enhancements.gd").floating_style(label, style)
	controls.add_child(label)
	if row.has("font") and is_instance_valid(popup_fonts):
		popup_fonts.bind(label,DialogFont.stock_font_name(str(row.font),bool(popup_preferences.largeFont)))
	floating_rows.append({"id":int(row.objectId),"label":label,"at":Time.get_ticks_msec()})
func update_floating() -> void:
	var now:=Time.get_ticks_msec()
	for index in range(floating_rows.size()-1,-1,-1):
		var row: Dictionary=floating_rows[index]; var elapsed: float=(now-int(row.at))/1000.0
		var actor: Dictionary=text.objects.get(int(row.id),{}); var pose: Array=actor.get("replicated",{}).get("position",[])
		if elapsed>4.5 or actor.is_empty(): row.label.queue_free(); floating_rows.remove_at(index); continue
		if not is_instance_valid(world_camera) or pose.size()!=3: row.label.hide(); continue
		var point:=Vector3(pose[0],pose[2]+2.4,-pose[1])
		if is_instance_valid(world_registry) and world_registry.bounds.has(int(row.id)):
			var bounds: AABB=world_registry.bounds[int(row.id)]; point.y=maxf(point.y,bounds.end.y+0.3)
		var screen:=preload("res://systems/native_data/gui_projection.gd").world_point(world_camera,point,true)
		row.label.visible=screen.is_finite()
		if not row.label.visible:continue
		row.label.position=screen-Vector2(250,elapsed*14+(floating_rows.size()-index-1)*20); row.label.modulate.a=minf(1.0,(4.5-elapsed)*2)
func dialogue_change_queued() -> bool:
	# The host may already have replaced the conversation while the UI
	# is still presenting one queued message per frame.
	for frame in queue:
		if frame.generation == generation and frame.message.kind in ["dialog-entry", "dialog-replies", "dialog-close", "dialog-error"]:
			return true
	return false

func present(message: Dictionary,speech_receipt: Dictionary={}) -> void:
	match str(message.kind):
		"barter-reject":
			if int(message.operation)==1:
				var ref: int={1:0x1a8a,2:0x1a8b,3:0x1a8c,4:0x1a8d,5:0x2848,6:0x107cb}.get(int(message.reason),1)
				var content: String=text.resolve({"strRef":ref},int(message.targetId),{"nativeB8":1})
				var rejected:={"category":"barter-reject","system":true,"color":"#ffff00","targetId":int(message.targetId),"operation":int(message.operation),"reason":int(message.reason)}
				if alloy_party:
					rejected.cx_raw=content
				else:
					rejected.rich=Rich.parse(content)
					rejected.text=rejected.rich.text
				chat.append_message(rejected)
		"combat-feedback","spell-feedback","skill-feedback","counterspell-feedback","attack-feedback","damage-feedback","initiative-feedback","whirlwind-feedback":
			feedback.controlled=controlled_id
			var literal_feedback: bool = message.kind == "combat-feedback" and int(message.get("type", -1)) == 204
			for row in feedback.format(message,alloy_party):
				if literal_feedback:
					door_checks.observe_server_message(row)
				chat.append_message(row)
			if not alloy_party:
				if message.kind=="combat-feedback" and int(message.get("type",-1)) in [93,94]:feedback.floating.clear()
				else:
					for row in feedback.floating: add_floating(row)
			for resource in feedback.sounds: gui_sound_requested.emit(str(resource))
		"server-speech":
			var row:=collect_speech_row(message,speech_receipt)
			if row.get("pending",false):
				if pending_speech_logs.size()<512:pending_speech_logs.append({"generation":generation,"connection":overhead_context().connection,"message":message.duplicate(true),"receipt":speech_receipt if not speech_receipt.is_empty() else capture_speech_text(message)})
			elif not row.is_empty():publish_speech_row(row)
		"dialog-close":
			if alloy_party: chat.dialog.end()
			crafting_dialog.cancel()
			conversation.reset()
			door_checks.confirmed_close(message.get("wireDialogClose") == true)
		"dialog-entry","dialog-selected":
			var row:=message.duplicate(true)
			var body:=text.resolve(message.text,int(message.tokenObjectId))
			stats.dialogs+=1
			if message.kind == "dialog-entry":
				door_checks.entry(message)
				if alloy_party: row.actorId = controlled_id
			if not alloy_party or crafting_dialog.enabled or not door_checks.candidate.is_empty():
				row.rich=Rich.parse(body)
			if message.kind == "dialog-entry": crafting_dialog.observe_entry(row)
			conversation.present(row)
			if alloy_party and message.kind == "dialog-entry": chat.dialog.entry(self, message, body)
		"dialog-replies":
			if alloy_party and not conversation.opened: return
			var choices: Array=message.replies if alloy_party or not message.replies.is_empty() else [{"id":4294967295,"text":{"text":""}}]
			var replies: Array=[]
			var labels: Array=[]
			var helpers: bool = conversation.crafting_panel_active() or not door_checks.candidate.is_empty()
			for index in choices.size():
				var row: Dictionary=choices[index]
				var label:=text.resolve(row.text,int(message.tokenObjectId))
				if label.is_empty(): label=text.raw({"strRef":0x6ce if bool(message.end) or message.replies.is_empty() else 0x6cd})
				if alloy_party: labels.append(label)
				if alloy_party and not helpers:
					replies.append({"id":row.id})
				else:
					replies.append({"id":row.id,"rich":Rich.parse(label),"available":message.replies.is_empty() or index<int(message.get("firstCount",message.replies.size()-int(message.get("secondCount",0))))})
			var presented := {"kind":"dialog-replies","entryId":message.entryId,"end":message.end,
				"localEnd":message.replies.is_empty(),"replies":replies}
			stats.dialogs+=1
			crafting_dialog.cancel()
			if conversation.opened:
				var door_controls := door_checks.presented_replies(conversation.entry_rich, replies, int(message.entryId))
				if not door_controls.is_empty():
					presented.door_checks = door_controls
			conversation.present(presented)
			if alloy_party: chat.dialog.replies(conversation, message, labels)
		"examine": present_examine(message)
		"dialog-error":
			if int(message.get("entryId", -1)) == conversation.entry_id:
				crafting_dialog.cancel()
				if alloy_party and conversation.pending: chat.dialog.rejected(conversation)
			conversation.present(message)
			door_checks.rejected_reply(int(message.get("entryId", -1)))
func clear_examine_requests() -> void:
	examine_request_scope.clear()
	examine_requested_target=-1
	examine_superseded_targets.clear()
func begin_examine_request(target_id: int) -> void:
	if closed or target_id<0 or not is_instance_valid(examine):return
	var scope: Array=[generation,area_id,controlled_id]
	if examine_request_scope!=scope:
		clear_examine_requests()
		examine_request_scope=scope
	if examine_requested_target>=0 and examine_requested_target!=target_id:
		examine_superseded_targets[examine_requested_target]=true
	examine_requested_target=target_id
	examine_superseded_targets.erase(target_id)
	if examine.state.is_empty() or (examine.state.get("type") not in ["shortcut","spell"] and int(examine.state.targetId)==target_id):return
	# Retire the old presentation while the server owns the replacement record.
	examine.reset()
	examine_message.clear()
func _examine_text(value: String) -> Variant:
	return value if alloy_party else Rich.parse(value)

func present_examine(message: Dictionary) -> void:
	var id:=int(message.targetId)
	if examine_request_scope!=[generation,area_id,controlled_id] or id==examine_requested_target or bool(message.get("close",false)):
		clear_examine_requests()
	elif examine_superseded_targets.has(id):
		# Apply the received record to other owners without reopening Examine.
		inventory.receive(message)
		return
	revision+=1
	examine_message=message.duplicate(true)
	inventory.receive(message)
	var output:={"kind":"examine","type":message.type,"identified":bool(message.get("identified",true)),"targetId":id,"revision":revision,"warnings":[],"facts":[],"properties":[],"effects":[]}
	output.close=bool(message.get("close",false)) or (message.type=="trap" and not message.get("success",false))
	var title: String=text.name(message.get("name"),id)
	if alloy_party:
		output.cx_title=title
		if message.has("merchantAdmission"): output.merchantAdmission=message.merchantAdmission
		if message.has("inventoryAdmission"):
			output.inventoryAdmission = message.inventoryAdmission
			output.actorId = message.actorId
			output.actorLifetime = message.actorLifetime
	else: output.name=Rich.parse(title)
	if message.has("description") and not (alloy_party and message.type=="item"):
		output.description=_examine_text(text.resolve(message.description,id))
	if message.type=="item":
		var native_content:=ExamineContent.item(message,text,id,alloy_party); output.nativeBody=native_content.rich; output.propertyHeading=native_content.property_heading; output.propertyCount=message.get("properties",[]).size() if bool(message.get("identified",false)) else 0
	if message.type=="item" and not alloy_party:
		var item: Dictionary=text.objects.get(id,{}).get("item",{})
		if item.has("baseItem"): output.facts.append({"name":"Item type","rich":Rich.parse(text.label("baseitems",int(item.baseItem)))})
		if bool(message.get("identified",false)) and int(message.get("charges",0))>0: output.facts.append({"name":"Charges","rich":Rich.parse(Numbers.text(message.charges))})
		if message.has("weight"): output.facts.append({"name":"Weight","rich":Rich.parse(Numbers.tenths(message.weight))})
		if message.has("value"): output.facts.append({"name":"Value","rich":Rich.parse(Numbers.text(message.value))})
		if not bool(message.get("identified",false)): output.facts.append({"name":"Identification","rich":Rich.parse("Unidentified")})
		if message.has("canUse") and not message.canUse: output.facts.append({"name":"Use","rich":Rich.parse("Cannot use")})
		if message.has("minimumLevel"): output.facts.append({"name":"Required level","rich":Rich.parse(Numbers.text(message.minimumLevel))})
	if message.type=="creature" and message.get("hasDetails",false):
		output.condition=_examine_text(text.label("damagelevels",int(message.damageLevel),"STRING_REF"))
		if int(message.reaction)<=2: output.reaction=_examine_text(text.resolve({"strRef":[0x1918,0x1919,0x1917][int(message.reaction)]},id))
		var rating:=ExamineContent.challenge_rating(message,text,controlled_id,alloy_party)
		if not rating.is_empty(): output.facts.append(rating)
		if message.has("playerLevel"): output.facts.append({"name":"Level","rich":_examine_text(Numbers.text(message.playerLevel))})
	for effect in message.get("effects",[]):
		var label:=text.label("effecticons",int(effect),"StrRef")
		if not label.is_empty(): output.effects.append(_examine_text(label))
	if message.type=="item" and bool(message.get("identified",false)):
		var details:=ItemPropertyText.project(message.get("properties",[]),text,int(message.get("actorId",controlled_id)),alloy_party)
		output.properties=details.properties; output.warnings=details.warnings
	var portrait:=_examine_portrait(message) if not output.close and message.has("portraitId") else {}
	if alloy_party: output.cx_portrait=portrait.get("name","")
	examine.present(output); stats.examines+=1
	if not output.close: request_examine_tables()
	if alloy_party or portrait.is_empty(): return
	var job: int=assets.request(portrait.name,int(portrait.type),"raster")
	if job>=0: portrait_jobs[job]={"name":portrait.name,"target":id,"revision":revision,"generation":generation}

func _examine_portrait(message: Dictionary) -> Dictionary:
	var base:=str(message.get("portrait","")); var portrait_id:=int(message.portraitId)
	if portrait_id<=65533:
		var rows: Array=text.tables.get("portraits",{}).get("orderedRows",[])
		if portrait_id<rows.size(): base="po_"+str(rows[portrait_id].get("BaseResRef",""))
	if base.is_empty() or base.ends_with("****"): return {}
	for suffix in ["l","h","m","s","t"]:
		var name: String=base+str(suffix); var location: Dictionary=catalog.raster_location(name)
		if not location.is_empty(): return {"name":name,"type":location.type}
	return {}

func request_examine_tables() -> void:
	if examine_message.get("type","")!="item" or not examine_message.get("identified",false) or not examine.visible: return
	var requested:=0
	for name in ItemPropertyText.dependencies(examine_message.get("properties",[]),text.tables):
		if examine_pending.has(name): continue
		if requested>=8: break
		var job: int=assets.request(name,2017,"2da")
		if job<0: stats.errors.append({"resource":name,"reason":assets.failure}); continue
		examine_jobs[job]=name; examine_pending[name]=true; requested+=1
func refresh_examine_properties() -> void:
	if examine_message.get("type","")!="item" or not examine_message.get("identified",false): return
	if not examine.visible and not (alloy_party and examine.admission_pending): return
	var details:=ItemPropertyText.project(examine_message.get("properties",[]),text,int(examine_message.get("actorId",controlled_id)),alloy_party)
	if examine.refresh_properties(details.properties,details.warnings,int(examine_message.targetId),revision): request_examine_tables()
func blocks_pointer(point: Vector2, for_cx_bar := false) -> bool:
	if not alloy_party and is_instance_valid(desktop) and is_instance_valid(desktop.quick_chat) and desktop.quick_chat.blocks_pointer(point): return true
	if not presentation_enabled:
		if alloy_party and presentation_admitted and not playing_options_active and is_instance_valid(chat) \
				and is_instance_valid(conversation) and conversation.opened and chat.blocks_pointer(point): return true
		return inventory_revealed() and inventory.blocks_pointer(point)
	if is_instance_valid(barter) and barter.blocks_pointer(point): return true
	if not for_cx_bar and is_instance_valid(nui) and nui.blocks_pointer(point): return true
	if is_instance_valid(desktop) and desktop.blocks_pointer(point, for_cx_bar): return true
	if is_instance_valid(inventory) and inventory.blocks_pointer(point): return true
	if is_instance_valid(inventory_windows) and inventory_windows.blocks_pointer(point): return true
	if not for_cx_bar and is_instance_valid(chat) and chat.blocks_pointer(point): return true
	if is_instance_valid(conversation) and conversation.visible and conversation.get_global_rect().has_point(point): return true
	if not is_instance_valid(examine) or not examine.visible: return false
	return examine.blocks_pointer(point) if alloy_party else examine.get_global_rect().has_point(point)
func _unhandled_key_input(event: InputEvent) -> void:
	if not presentation_admitted or playing_options_active: return
	if alloy_party and (not desktop.panel_input_ready() or inventory.alloy_inventory.keyboard or desktop.alloy_spells.keyboard): return
	if is_instance_valid(creator) and creator.phase!="closed": return
	if not event is InputEventKey or not event.pressed or event.echo: return
	if is_instance_valid(key_bindings) and key_bindings.blocked(): return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit",false)): return
	if is_instance_valid(key_bindings) and key_bindings.action_matches(61,event):
		set_gui_suspended(not gui_suspended)
		get_viewport().set_input_as_handled(); return
	if key_bindings.action_matches(63,event) if is_instance_valid(key_bindings) else event.keycode==KEY_I:
		if not modal_order.has_live_top(): desktop.panel("inventory")
		get_viewport().set_input_as_handled(); return
	if is_instance_valid(key_bindings):
		var tab_action: int=key_bindings.action(event,[105,106])
		if tab_action!=-1 and (presentation_enabled or inventory_revealed()):
			inventory.cycle_backpack_tab(-1 if tab_action==105 else 1)
			get_viewport().set_input_as_handled(); return
	if not presentation_enabled: return
	if not alloy_party and event.keycode==KEY_ENTER and not get_viewport().gui_get_focus_owner() is LineEdit:
		chat.entry.grab_focus(); get_viewport().set_input_as_handled()
func snapshot() -> Dictionary:
	if is_instance_valid(mouse_cursor): stats.mouse_cursor=mouse_cursor.snapshot()
	if is_instance_valid(inventory_windows): stats.inventory_windows=inventory_windows.snapshot()
	var state:=stats.duplicate(true); state.merge({"startup":startup_snapshot(),"queued":queue.size(),"pending_tables":table_jobs.size(),"pending_portraits":portrait_jobs.size(),"tables_ready":tables_ready,"tlk_reads":text.base.reads+text.female.reads+text.custom.reads+text.custom_female.reads,"token_diagnostics":text.diagnostics.duplicate(),"feedback_diagnostics":feedback.diagnostics.duplicate(),"floating":floating_rows.size(),"nui":nui.snapshot(),"skin":skin_owner.snapshot() if is_instance_valid(skin_owner) else {},"inventory":inventory.snapshot() if is_instance_valid(inventory) else {},"barter":barter.snapshot() if is_instance_valid(barter) else {},"examine":examine_skin.snapshot() if is_instance_valid(examine_skin) else {},"desktop":desktop.snapshot() if is_instance_valid(desktop) else {},"creation":{"phase":creator.phase,"native_only":true},"scope":"Native gameplay desktop, character creation and original-data UI projection. Full binary visual parity and public-server transfers remain incomplete; native NUI is locally verified."}); state.window_layers=window_layers.snapshot() if is_instance_valid(window_layers) else {}; return state
func close() -> void:
	if closed: return
	crafting_dialog.reset()
	if alloy_interact != null:
		var issue: String = alloy_interact.close()
		if not issue.is_empty(): push_error(issue)
		alloy_interact = null
	if alloy_plates != null:
		speech_source_retired.disconnect(script_floating.withdraw)
		feedback.combat_text = Callable()
		alloy_plates.close()
		alloy_plates = null
	if alloy_party and is_instance_valid(chat): chat.close()
	closed=true; world_camera_yaw=Callable()
	if not alloy_party: clear_floating()
	dm_debug_waiting.clear()
	speech_text_logging_enabled=Callable()
	if is_instance_valid(popup_options) and popup_options.settings_changed.is_connected(popup_preferences_changed):popup_options.settings_changed.disconnect(popup_preferences_changed)
	popup_options=null
	if is_instance_valid(_font_settings) and _font_settings.large_dialog_font_changed.is_connected(_alloy_font_changed):
		_font_settings.large_dialog_font_changed.disconnect(_alloy_font_changed)
	_font_settings = null
	native_connection_query=Callable();overhead_anchor_query=Callable()
	script_floating_anchor_query=Callable();script_floating_object_delta_query=Callable()
	if is_instance_valid(script_floating):script_floating.close()
	if is_instance_valid(overhead):overhead.close()
	if is_instance_valid(overhead_popup_registry):overhead_popup_registry.close()
	if is_instance_valid(overhead_popup_source):overhead_popup_source.close()
	if is_instance_valid(popup_fonts):popup_fonts.close()
	modal_radials_bound=false
	if is_instance_valid(modal_order): modal_order.close()
	if is_instance_valid(mouse_cursor): mouse_cursor.close()
	if is_instance_valid(key_bindings): key_bindings.close()
	if is_instance_valid(window_layers): window_layers.close()
	if is_instance_valid(creator): creator.close()
	if is_instance_valid(nui): nui.close()
	if is_instance_valid(barter): barter.close()
	if is_instance_valid(examine_skin): examine_skin.close()
	if is_instance_valid(conversation_skin): conversation_skin.close()
	if is_instance_valid(chat_skin): chat_skin.close()
	if is_instance_valid(gui_panel_access): gui_panel_access.close()
	if is_instance_valid(desktop): desktop.close()
	if is_instance_valid(assets): assets.close()
	_stock_spell_job=-1
	_stock_spell_waiting=false
	_stock_spell_classes={}
	_stock_spell_scope.clear()
	_stock_spell_catalog=null
	if is_instance_valid(skin_owner): skin_owner.close()
	if is_instance_valid(inventory_windows): inventory_windows.close()
	if is_instance_valid(inventory): inventory.close()
	if is_instance_valid(_alloy_tooltips): _alloy_tooltips.unbind_alloy(self)
	if is_instance_valid(examine):examine.close_modal_owner()
	if is_instance_valid(modal_surfaces):modal_surfaces.close()
	actor_names.close();actor_name_history_complete=false
	text.close(); table_jobs.clear(); portrait_jobs.clear(); examine_jobs.clear(); examine_pending.clear(); examine_message.clear(); clear_examine_requests(); queue.clear();pending_speech_logs.clear();pending_quick_chat.clear(); pool.clear(); catalog=null
func _exit_tree() -> void: close()
