extends Node
# Native menu ownership and rule projection. The protocol bridge sends raw
# received state/typed requests only; it never constructs these menu models.
signal request(message: Dictionary)
signal options_requested
signal target_changed(active: bool)
signal dm_scene_capture_changed(active: bool)
const Rules=preload("res://systems/native_data/game_ui_rules.gd")
const Cursor=preload("res://systems/native_data/mouse_cursor.gd")
const FeatRadial=preload("res://systems/native_data/feat_radial.gd")
const AbilityRadial=preload("res://systems/native_data/ability_radial.gd")
const SpellRadial=preload("res://systems/native_data/spell_radial.gd")
const ItemRadial=preload("res://systems/native_data/item_radial.gd")
const QuickbarRadial=preload("res://systems/native_data/quickbar_radial.gd")
const QuickbarAssociates=preload("res://systems/native_quickbar_associate_commands.gd")
const CreatureRadial=preload("res://systems/native_data/creature_radial.gd")
const OtherCreatureRadial=preload("res://systems/native_data/other_creature_radial.gd")
const AssociateCreatureRadial=preload("res://systems/native_data/associate_creature_radial.gd")
const RecordTarget=preload("res://systems/native_data/character_record_target.gd")
const PlayerIdentity=preload("res://systems/native_data/player_identity.gd")
const DmScenePick=preload("res://systems/native_render/stock_dm_scene_pick.gd")
const Art=preload("res://systems/native_ui_art.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const Cache=preload("res://systems/native_data/prepared_cache.gd")
const Draggable=preload("res://systems/draggable_panel.gd")
const Preparation=preload("res://systems/native_data/spell_preparation.gd")
const SpellbookSearch=preload("res://systems/native_data/spellbook_search.gd")
const Quickcast=preload("res://systems/native_quickcast.gd")
const SpellTargetDescriptor=preload("res://systems/native_data/spell_targeting_descriptor.gd")
const SpellTargetVisual=preload("res://systems/native_render/native_target_preview_shader.gd")
const INVALID:=2130706432
const PARTY_COMMANDS=[[0,"Attack nearest","IR_ATTACKNEAREST"],[22,"Follow","IR_FOLLOW"],[10,"Stand ground","IR_STANDGROUND"],[9,"Guard","IR_GUARD"],[4,"Heal me","IR_HEALME"]]
var rules:=Rules.new()
var party_details=preload("res://systems/native_data/party_details.gd").new()
var feat_rules:=FeatRadial.new()
var ability_rules:=AbilityRadial.new()
var spell_rules:=SpellRadial.new()
var self_cast_confirmation_query:=Callable()
var ability_tables_pending: Array=[]
var radial_history: Array=[]
var art
var owner_ui
var objects: Dictionary={}
var state: Dictionary={}
var raw_data_retirement_enabled:=not OS.get_cmdline_user_args().has("--ui-data-retirement=main")
var raw_data_retirements:=0
var actor_id:=-1
var area_id:=-1
var generation:=-1
var serial:=0
var dirty:=true
var text_revision:=-1
var signatures: Dictionary={}
var party
var party_frame
var quickbar
var quickbar_frame
var sheet
var sheet_frame
var sheet_context: Dictionary={}
# A self record keeps its own disclosure. sheet_context denotes an associate
# throughout gameplay (including level-up and shortcut permissions).
var _self_sheet: Dictionary={}
var book
var book_frame
var alloy_spells
var preparation: Preparation
var preparation_check_at:=0
var journal
var journal_frame
var area_map
var map_frame
var players
var players_frame
var buffs
var buff_frame
var action_queue
var level_up
var level_owner
var level_rules_waiting:=false
var radial
var alloy_menu
enum MenuRoot { PLAIN=1, CREATURE=2, TRAP=5, ITEM=6, PLACEABLE=7, DOOR=8, QUICKBAR=9 }
var _menu_request:=0
var _menu_view:=0
var _menu_root: Array=[]
var _menu_callbacks: Dictionary={}
var _menu_waits_for_classes:=false
var _self_request: Dictionary={}
var target: Dictionary={}
var _preview_caster: Dictionary={}
var target_notice := ""
var preparing_notice := ""
const PREPARING_NOTICE := "Preparing spell and feat menus…"
var target_prompt: Label
var script_pointer:=RefCounted.new()
var script_pointer_version:=-1
var startup_notice: Label
var book_class:=0
var book_level:=0
var book_meta:=0
var family_path: Array=[]
var family_domain:=false
var sort_spells_query := Callable()
var book_search_source: Array = []
var book_search_rows: Array[Dictionary] = []
var book_search_presented := ""
var quickcast: Quickcast
var radial_stack: Array=[]
var radial_target:=INVALID
var radial_position:=Vector3.ZERO
var radial_serial:=0
var radial_entries: Dictionary={}
var quick_bindings: Array=[]
var pending_shortcuts: Dictionary={}
var shortcut_context: Dictionary={}
var shortcut_rules:=QuickbarRadial.new()
var creature_radial:=CreatureRadial.new()
var other_creature_radial:=OtherCreatureRadial.new()
var associate_creature_radial:=AssociateCreatureRadial.new()
# Scalar private disclosure scope; this is not an entity/player state store.
var world_context: Dictionary={}
var world_radial_coverage: Dictionary={}
var shortcut_dialogs
var shortcut_timings: Array=[]
var item_art: Dictionary={}
var quickbar_item_keys: Dictionary={}
var quickbar_secondary_keys: Dictionary={}
var quickbar_item_retry: Array=[]
var quickbar_retry_at:=0
var quickbar_item_tables_wait:=false
var quickbar_icon_errors: Dictionary={}
var quickbar_art_view:=-1
var quickbar_binding_art:=false
var theme_ready:=false
var quick_chat
var dm_creator
var dm_chooser
var dm_scene_query := Callable()
var dm_scene_capture_active := false
var dm_creator_text_prompt
var dm_creator_layout:=""
var dm_creator_commit_serial:=0
const DM_CREATOR_TARGET:=-459
var map_cells: Array=[]
var map_jobs: Dictionary={}
var map_queue: Array=[]
var map_definition: Dictionary={}
var map_set_job:=-1
var map_view:=-1
var map_tile_queued: Dictionary={}
var closed:=false
var spellbook_warmup_released_world := -1
const SPELLBOOK_ENTRY_ICON_LIMIT := 32
var spellbook_prime_generation := -1
var spellbook_prime_actor := -1
func configure(ui,catalog,cache_path: String,layout: String="user://native-menu-layout.cfg") -> void:
	dm_creator_layout=layout
	owner_ui=ui; rules.text=ui.text; feat_rules.rules=rules; ability_rules.rules=rules; ability_rules.feats=feat_rules; spell_rules.rules=rules; spell_rules.abilities=ability_rules; art=Art.new(); add_child(art); art.configure(catalog,cache_path)
	if not ui.alloy_party:
		art.assets.completed.connect(map_prepared)
		art.loaded.connect(map_art_ready)
	party=preload("res://systems/server_party.gd").new(); party.alloy_party=ui.alloy_party
	if party.alloy_party: party.alloy_party_pick=ui.alloy_party_pick
	ui.controls.add_child(party); party.setup(); party.panel_requested.connect(panel)
	party.portrait_selected.connect(func(index,_point):
		if index>=party.rows.size(): return
		if party.rows[index].self: panel("character")
		else: request.emit({"kind":"examine","targetId":party.rows[index].id}))
	party.portrait_menu.connect(func(index,point): if index<party.rows.size(): open_radial({"id":int(party.rows[index].id),"position":Vector3.ZERO,"origin":"portrait"},point))
	party.request.connect(func(_message): request_rest())
	party_frame=preload("res://systems/native_party_frame.gd").new(); add_child(party_frame); party_frame.configure(party,catalog,cache_path,ui.text,ui.inventory.frame_skin,ui.popup_options,ui.popup_fonts)
	party_frame.locator_context=party_locator_context
	quickbar=preload("res://systems/server_quickbar.gd").new()
	quickbar.alloy_quickbar=ui.alloy_party
	ui.controls.add_child(quickbar)
	quickbar.retained_item_icons=not quickbar.alloy_quickbar and ui.inventory.retained_item_icons
	quickbar.setup()
	quickbar.request.connect(input_request)
	quickbar.set_key_bindings(ui.key_bindings)
	quickbar.inventory_requested.connect(func(): panel("inventory")); quickbar.character_requested.connect(func(): panel("character")); quickbar.spellbook_requested.connect(func(): panel("spells")); quickbar.map_requested.connect(func(): panel("map")); quickbar.journal_requested.connect(func(): panel("journal")); quickbar.options_requested.connect(func(): options_requested.emit()); quickbar.level_requested.connect(func(): panel("level-up"))
	quickbar.assignment_requested.connect(shortcut_menu)
	if not quickbar.alloy_quickbar: quickbar.rendered.connect(bind_quickbar_art)
	shortcut_rules.rules=rules
	shortcut_dialogs=preload("res://systems/native_quickbar_context.gd").new();add_child(shortcut_dialogs);shortcut_dialogs.configure(self,catalog,cache_path)
	quickbar_frame=preload("res://systems/native_quickbar_frame.gd").new(); add_child(quickbar_frame); quickbar_frame.configure(quickbar,catalog,cache_path,ui.text,ui.inventory.frame_skin,ui.inventory.icons.pool if quickbar.retained_item_icons else null,ui.popup_options,ui.popup_fonts)
	if not quickbar.alloy_quickbar: quickbar.admission_check=quickbar_item_icons_ready
	if not quickbar.alloy_quickbar:
		for button in quickbar.pages[0].get_parent().get_children():
			if not button is Button or not quickbar.pages.has(button): button.hide()
	sheet=preload("res://systems/server_character_sheet.gd").new(); ui.controls.add_child(sheet); sheet.setup(layout,ui.alloy_party); sheet.request.connect(input_request); sheet.level_requested.connect(func(): if sheet_context.is_empty() and _self_sheet_valid():panel("level-up"))
	if not ui.alloy_party: sheet.rendered.connect(bind_sheet_art)
	sheet_frame=preload("res://systems/native_character_sheet_frame.gd").new(); add_child(sheet_frame); sheet_frame.configure(sheet,catalog,cache_path,ui.text,ui.inventory.frame_skin,ui.popup_fonts,bool(ui.popup_preferences.largeFont),self if ui.alloy_party else null)
	if ui.alloy_party:
		alloy_spells=preload("res://tools/alloy/cx_spellbook.gd").new()
		add_child(alloy_spells)
		alloy_spells.setup(self)
	else:
		preparation=Preparation.new()
		book=preload("res://systems/server_spellbook.gd").new(); ui.controls.add_child(book); book.setup(layout); book.request.connect(input_request)
		book.rendered.connect(bind_book_art)
		quickcast=Quickcast.new(); add_child(quickcast); quickcast.configure(self,layout)
		book_frame=preload("res://systems/native_spellbook_frame.gd").new(); add_child(book_frame)
		var entry_icon_gate := Callable()
		if get_tree().has_method("retain_world_diagnostics"):
			entry_icon_gate=entry_spellbook_warmup_allowed
		book_frame.configure(book,catalog,cache_path,ui.text,ui.inventory.frame_skin,refresh_book,entry_icon_gate)
	journal=preload("res://systems/server_journal.gd").new(); ui.controls.add_child(journal); journal.setup(layout,ui.alloy_party); journal.request.connect(input_request)
	journal_frame=preload("res://systems/native_journal_frame.gd").new(); add_child(journal_frame); journal_frame.configure(self,catalog,cache_path)
	area_map=preload("res://systems/server_map.gd").new(); ui.controls.add_child(area_map); area_map.setup(layout); area_map.request.connect(input_request)
	map_frame=preload("res://systems/native_map_frame.gd").new(); add_child(map_frame); map_frame.configure(self,catalog,cache_path)
	players=preload("res://systems/server_players.gd").new(); ui.controls.add_child(players); players.setup(layout,ui.alloy_party); players.request.connect(input_request)
	players_frame=preload("res://systems/native_players_frame.gd").new(); add_child(players_frame); players_frame.configure(self,catalog,cache_path)
	level_up=preload("res://systems/server_level_up.gd").new(ui.alloy_party); ui.controls.add_child(level_up); level_up.setup(layout)
	level_owner=preload("res://systems/native_level_up.gd").new(); level_owner.configure(self,level_up); level_up.request.connect(level_owner.input)
	if ui.alloy_party:
		buffs=preload("res://tools/alloy/cx_effect_bar.gd").new()
		ui.controls.add_child(buffs)
		buffs.setup(self)
		action_queue=preload("res://tools/alloy/cx_action_queue.gd").new()
	else:
		buffs=load("res://systems/server_buffs.gd").new(); ui.controls.add_child(buffs); buffs.setup()
		buff_frame=load("res://systems/native_effect_bar.gd").new(); add_child(buff_frame); buff_frame.configure(buffs,art,catalog,cache_path,ui.inventory.item_tooltips)
		buffs.effect_selected.connect(func(id):command({"kind":"native-panel","panel":"effect","open":true,"effectId":id}))
		action_queue=load("res://systems/server_action_queue.gd").new()
		action_queue.cancel_requested.connect(func(id,group): command({"kind":"native-cancel-action","actionId":id,"groupId":group,"requestId":action_queue.cancel_request_serial}))
	ui.controls.add_child(action_queue)
	action_queue.setup(self)
	if ui.alloy_party:
		alloy_menu=preload("res://tools/alloy/cx_item_menu.gd").new()
		add_child(alloy_menu)
		alloy_menu.setup(self,ui.inventory.alloy_inventory)
		quickbar.suppress_chords=ui.inventory.alloy_inventory.suppress_chords
		ui.inventory.item_context.opened.connect(cancel)
	else:
		radial=preload("res://systems/server_radial.gd").new(); add_child(radial); radial.request.connect(input_request)
		radial.key_bindings=ui.key_bindings
		radial.preview_provider=radial_preview
		radial.configure_art(art)
		radial.configure_text(ui.inventory.frame_skin.fonts)
		radial.configure_count_font(ui.popup_options,ui.popup_fonts)
		ui.inventory.item_context.opened.connect(radial.reset)
		quickbar.radial_valid=func(data): return owner_ui.inventory.item_context.can_shortcut(data) if data.get("kind","")=="item-radial-entry" else can_radial_shortcut(data)
	quickbar.record_valid=sheet.can_drag; quickbar.inventory_valid=func(data): return owner_ui.inventory.ui.can_shortcut(data)
	owner_ui.inventory.ability_requested.connect(use_inventory_item)
	if not quickbar.alloy_quickbar:
		if owner_ui.inventory.retained_item_icons:owner_ui.inventory.icons.prepared.connect(item_icon_prepared)
		else:owner_ui.inventory.icons.completed.connect(item_icon_ready)
	if ui.alloy_party:
		quick_chat = preload("res://systems/native_data/quick_chat_menu.gd").new()
		add_child(quick_chat)
		quick_chat.configure(ui)
	else:
		var quick_chat_layer := CanvasLayer.new()
		quick_chat_layer.layer = ui.layer.layer + 1
		add_child(quick_chat_layer)
		quick_chat = preload("res://systems/native_quick_chat.gd").new()
		quick_chat_layer.add_child(quick_chat)
		quick_chat.configure(ui,quick_chat_layer)
	quick_chat.request.connect(command)
	owner_ui.inventory.item_context.ability_selected.connect(item_menu_ability)
	owner_ui.inventory.item_context.spell_entries=func():return spell_branches(8)
	owner_ui.inventory.item_context.spell_menu=func(menu):return spell_entries(menu,8)
	if not ui.alloy_party:
		target_prompt=Label.new(); target_prompt.add_theme_color_override("font_shadow_color",Color.BLACK); target_prompt.add_theme_constant_override("shadow_offset_x",2); target_prompt.add_theme_constant_override("shadow_offset_y",2); target_prompt.position=Vector2(20,65); target_prompt.hide(); ui.controls.add_child(target_prompt)
		startup_notice=Label.new(); startup_notice.text=PREPARING_NOTICE; startup_notice.mouse_filter=Control.MOUSE_FILTER_IGNORE; startup_notice.position=Vector2(12,40); startup_notice.hide(); ui.controls.add_child(startup_notice)
		ui.inventory.frame_skin.font_style(startup_notice,{"AurString_Font":"fnt_dialog16x16"}); startup_notice.add_theme_color_override("font_color",Color(1,0.85,0.5)); startup_notice.add_theme_color_override("font_shadow_color",Color.BLACK); startup_notice.add_theme_constant_override("shadow_offset_x",2); startup_notice.add_theme_constant_override("shadow_offset_y",2)

func show_notice(message: String) -> void:
	if closed: return
	target_notice = message
	if is_instance_valid(target_prompt):
		target_prompt.text = message
		target_prompt.show()

func clear_notice(expected := "") -> void:
	if not expected.is_empty() and target_notice != expected: return
	target_notice = ""
	if is_instance_valid(target_prompt): target_prompt.hide()

func _set_preparing(active: bool) -> void:
	preparing_notice = PREPARING_NOTICE if active else ""
	if is_instance_valid(startup_notice): startup_notice.visible = active

func command(value: Dictionary) -> void:
	if closed or not objects.has(actor_id): return
	# Original8055c0 handles Keen Senses locally: GUI message0xc3 resolves
	# TLK66728 in6cb2e0, rather than sending an impossible Search toggle.
	if value.get("kind","")=="native-activity" and int(value.get("activityId",-1))==0 and rules.feats(actor()).has(240):
		owner_ui.chat.append_message({"system":true,"text":owner_ui.text.raw({"strRef":66728})}); return
	var message:=value.duplicate(); message.actorId=actor_id; message.areaId=area_id; message.generation=generation; request.emit(message)
func request_rest() -> void:
	if closed: return
	var area: Dictionary=state.get("area",{})
	if area.is_empty() or int(area.get("id",-1))!=area_id: return
	# Stock Action107 and both Rest buttons consult the area first, then
	# CNWCCreature+420, which receives player state bit 12.
	var feedback_ref:=-1
	if int(area.get("fields",{}).get("100",0))!=0: feedback_ref=10492
	else:
		var controlled:=actor()
		if controlled.get("objectType")!=5 or controlled.get("replicationRemoved",false): return
		if int(controlled.get("playerState",{}).get("playerFlags",0))&0x1000: feedback_ref=7951
	if feedback_ref>=0:
		owner_ui.chat.append_message({"system":true,"text":owner_ui.text.raw({"strRef":feedback_ref})})
	else:
		command({"kind":"native-rest"})
func entry_spellbook_warmup_allowed() -> bool:
	# The live SceneTree owns the currently admitted scene and its world epoch.
	var client := get_tree()
	if client==null or not client.has_method("retain_world_diagnostics"): return true
	var current: Variant=client.get("world")
	if not current is Node3D or not is_instance_valid(current) or current.get("generation")!=client.get("epoch"): return false
	var world_id: int=current.get_instance_id()
	if spellbook_warmup_released_world==world_id: return true
	# An exhausted or unusable world stream should not strand optional UI work.
	# Neither readiness path scans desired objects.
	var terrain: Variant=current.get("terrain")
	var terrain_failed: bool=is_instance_valid(terrain) and not terrain.diagnostics.get("errors",[]).is_empty()
	var hard_failure: bool=terrain_failed or not current.stats.errors.is_empty() or current.failed_objects.has(current.controlled_id)
	var soft_failure: bool=not current.failed_objects.is_empty() or current.base_scenery_unaddressable_omitted \
		or not current.base_scenery_omitted.is_empty()
	var control_ready: bool=current.ready_for_control()
	# A soft failure can appear between disclosures. A drained queue then
	# proves neither that control is ready nor that initial scene work ended.
	if (hard_failure or (control_ready and soft_failure)) and current.batches.is_empty() \
		or control_ready and current.object_visuals_complete():
		spellbook_warmup_released_world=world_id
		return true
	return false

func prime_entry_spellbook_icons() -> void:
	if closed or generation<0 or actor_id<0 or (spellbook_prime_generation==generation and spellbook_prime_actor==actor_id): return
	if not is_instance_valid(book_frame) or not book_frame.background_icons_allowed.is_valid() or book.wanted: return
	var current:=actor()
	if int(current.get("objectType",0))!=5 or current.get("replicationRemoved",false): return
	var names: Variant=rules.entry_spellbook_icons(current,book_class,book_level,SPELLBOOK_ENTRY_ICON_LIMIT)
	if names==null: return
	spellbook_prime_generation=generation
	spellbook_prime_actor=actor_id
	book_frame.prime_entry_icons(names)

func set_world(epoch: int,area: int,controlled: int,raw_objects: Dictionary,header: Dictionary) -> void:
	var began:=Timing.begin()
	if epoch!=generation or controlled!=actor_id: rules.party_indicators.reset()
	retain_replaced_raw_state(raw_objects)
	Timing.finish("snapshot_ui_desktop_retain_ms",began); began=Timing.begin()
	if epoch!=generation or area!=area_id or controlled!=actor_id:
		_set_preparing(false)
		clear_self_action()
		if is_instance_valid(book_frame): book_frame.retire_entry_icons()
		if is_instance_valid(quick_chat): quick_chat.dismiss()
		retire_shortcut_context()
		sheet_context.clear();_self_sheet.clear()
		for view in [party,quickbar,sheet,book,journal,area_map,players,buffs,radial,level_up,action_queue]:
			if is_instance_valid(view): view.reset()
		Timing.finish("snapshot_ui_desktop_views_ms",began); began=Timing.begin()
		if is_instance_valid(quickcast): quickcast.retire()
		if is_instance_valid(book):
			book_search_source.clear(); book_search_rows.clear(); book_search_presented = ""
			family_path.clear(); family_domain=false
		signatures.clear(); radial_stack.clear(); radial_entries.clear(); pending_shortcuts.clear(); map_jobs.clear(); map_queue.clear(); map_tile_queued.clear(); map_definition.clear(); map_set_job=-1; map_view=-1; cancel_target(false)
	Timing.finish("snapshot_ui_desktop_transient_ms",began); began=Timing.begin()
	objects=raw_objects; generation=epoch; area_id=area; actor_id=controlled
	if is_instance_valid(book_frame): prime_entry_spellbook_icons()
	if is_instance_valid(quick_chat) and quick_chat.visible and quick_chat.lease.ticket.get("scope") != quick_chat_scope(): quick_chat.dismiss()
	if is_instance_valid(book) and preparation.observe(actor(),[generation,area_id,actor_id],Time.get_ticks_msec()) and not book.loadouts.active():
		signatures.erase("book")
	Timing.finish("snapshot_ui_desktop_objects_ms",began); began=Timing.begin()
	state=header; dirty=true
	if not _preview_caster.is_empty() and not target_preview_scope_current():
		_retire_target_preview()
	if is_instance_valid(dm_creator): dm_creator.observe_scope()
	if is_instance_valid(dm_chooser): dm_chooser.observe_scope()
	refresh_dm_scene_capture()
	if is_instance_valid(level_owner):level_owner.observe_received()
	if not world_context.is_empty() and not world_scope_valid():cancel()
	if (not sheet_context.is_empty() and not sheet_scope_valid()) or (not _self_sheet.is_empty() and not _self_sheet_valid()):
		retire_sheet_target()
	var roster: Array=[controlled]
	for member in header.get("party",[]):
		var id:=int(member.get("id",INVALID)) if member is Dictionary else int(member)
		if not roster.has(id): roster.append(id)
	party_details.observe(roster,objects,owner_ui.text)
	# An input event can arrive before the next desktop update. Retire
	# superseded party controls now, even when the player has disappeared
	# and _process will wait for a fresh disclosure.
	if is_instance_valid(party) and party.alloy_party and not party.rows.is_empty():
		for row in party.rows:
			if not roster.has(row.id) or row.identity != _party_identity(row.id):
				sync_party()
				break
	if is_instance_valid(journal_frame) and journal_frame.observe(): signatures.erase("journal")
	Timing.finish("snapshot_ui_desktop_header_ms",began)
func retain_replaced_raw_state(replacement: Dictionary) -> void:
	if not raw_data_retirement_enabled or objects.is_empty() or is_same(objects,replacement): return
	# Only raw JSON protocol maps enter this packet. UI controls, projected menu
	# state and GPU resources remain on main. A same-map incremental update is
	# still live and never schedules disposal. The session owner fences two
	# frames and bounds pending packets before dropping these extra references.
	var ancestor:=get_parent()
	while is_instance_valid(ancestor):
		var owner=ancestor.get_meta("native_data_retirement") if ancestor.has_meta("native_data_retirement") else null
		if is_instance_valid(owner) and not owner.closed:
			owner.defer_release({"ui_objects":objects,"ui_header":state})
			raw_data_retirements+=1; return
		ancestor=ancestor.get_parent()
func actor() -> Dictionary: return objects.get(actor_id,{})
func quick_chat_scope() -> Array:
	if closed or not owner_ui.presentation_admitted or owner_ui.playing_options_active: return []
	var member := world_action_target(actor_id)
	if member.get("type") != 5: return []
	if owner_ui.alloy_party and (world_member_lifetime(actor_id) == null or not CreatureRadial.integer(member.native,9007199254740991) or member.native <= 0): return []
	return [generation,area_id,actor_id,member.native,member.lifetime]
func dm_creator_scope() -> Array:
	if closed or not owner_ui.presentation_admitted or generation<0 or area_id<0:return []
	var permission:=PlayerIdentity.permission(state.get("gameMasterPermission"))
	if permission.source!=PlayerIdentity.RECEIVED_PERMISSION or not permission.permission:return []
	var current:=actor()
	if current.get("objectType")!=5 or current.get("replicationRemoved",false):return []
	return [generation,area_id,actor_id]
func dm_creator_input_allowed() -> bool:
	return owner_ui.presentation_enabled and not owner_ui.playing_options_active and not owner_ui.modal_order.has_live_top()
func toggle_dm_creator() -> void:
	if dm_creator_scope().is_empty() or not dm_creator_input_allowed():return
	if not is_instance_valid(dm_creator):
		dm_creator=preload("res://systems/native_dm_creator_panel.gd").new()
		owner_ui.controls.add_child(dm_creator)
		if owner_ui.alloy_party:
			dm_creator.setup(dm_creator_scope,dm_creator_input_allowed,dm_creator_layout,owner_ui)
		else:
			dm_creator.setup(dm_creator_scope,dm_creator_input_allowed,dm_creator_layout)
		owner_ui.modal_order.changed.connect(dm_creator.observe_scope)
		dm_creator.tree_requested.connect(func(request_id:int): command({"kind":"native-dm-creator-tree","requestId":request_id}))
		dm_creator.retired.connect(retire_dm_creator)
		dm_creator.placement_requested.connect(arm_dm_placement)
		dm_creator.input_suspended.connect(cancel_dm_placement)
	dm_creator.toggle()
func toggle_dm_chooser() -> bool:
	if dm_creator_scope().is_empty() or not dm_creator_input_allowed():
		return false
	if not is_instance_valid(dm_chooser):
		dm_chooser = preload("res://systems/native_dm_chooser_panel.gd").new()
		owner_ui.controls.add_child(dm_chooser)
		if owner_ui.alloy_party:
			dm_chooser.setup(dm_creator_scope, dm_creator_input_allowed, dm_creator_layout, owner_ui)
		else:
			dm_chooser.setup(dm_creator_scope, dm_creator_input_allowed, dm_creator_layout)
		owner_ui.modal_order.changed.connect(dm_chooser.observe_scope)
		dm_chooser.areas_requested.connect(func(request_id: int):
			command({"kind": "native-dm-chooser-areas", "requestId": request_id})
		)
	return dm_chooser.toggle()
func refresh_dm_scene_capture() -> void:
	if not dm_scene_query.is_valid():
		return
	var grant: Variant = state.get("gameMasterPermission")
	var active: bool = grant is Dictionary and grant.get("source") == PlayerIdentity.RECEIVED_PERMISSION \
		and grant.get("permission") == 1 and not dm_creator_scope().is_empty()
	if dm_scene_capture_active != active:
		dm_scene_capture_active = active
		dm_scene_capture_changed.emit(active)
func dispatch_dm_scene_action(action: int) -> bool:
	if not dm_scene_query.is_valid() or not dm_creator_input_allowed() or dm_creator_scope().is_empty():
		return false
	var current := actor()
	if not DmScenePick.allows_control_mode(current.get("replicated", {})):
		return true
	var hit: Dictionary = dm_scene_query.call(action, get_viewport().get_mouse_position())
	if not hit.get("available", false):
		return true
	if action == 103:
		if hit.get("kind") == DmScenePick.Kind.BSP and hit.get("position") is Vector3:
			var point: Vector3 = hit.position
			command({"kind": "native-dm-jump-to-point", "x": point.x, "y": -point.z})
		return true
	if hit.get("kind") != DmScenePick.Kind.GOB or not hit.has("targetId") or int(hit.get("targetType", 0)) <= 4:
		return true
	var lifetime: Variant = current.get("clientKnownLifetime")
	if not PlayerIdentity.integer(lifetime, 0x1fffffffffffff) or int(lifetime) == 0:
		return true
	command({
		"kind": "native-dm-instant-kill" if action == 100 else "native-dm-object-debug",
		"actorLifetime": int(lifetime), "targetId": hit.targetId,
		"targetType": hit.targetType, "targetLifetime": hit.targetLifetime,
	})
	return true
func retire_dm_creator(request_id: int,previous: Array) -> void:
	if is_instance_valid(dm_creator_text_prompt):dm_creator_text_prompt.dismiss()
	cancel_dm_placement()
	if previous==dm_creator_scope():command({"kind":"native-dm-creator-retire","requestId":request_id})
func cancel_dm_placement() -> void:
	if int(target.get("type",0))==DM_CREATOR_TARGET:cancel_target(false)
func dm_placement_current(request_id: int) -> bool:
	return is_instance_valid(dm_creator) and dm_creator.same_owner() and dm_creator_input_allowed() and request_id==dm_creator.serial
func arm_dm_placement(request_id: int,object_type: int,resref: String) -> void:
	if not dm_placement_current(request_id) or dm_creator.selected_placement()!={"type":object_type,"resref":resref}:return
	cancel_target(true)
	if not dm_placement_current(request_id):return
	if object_type in [12,15]:
		open_dm_creator_text_prompt(request_id,object_type)
		return
	target={"type":DM_CREATOR_TARGET,"requestId":request_id,"objectType":object_type,"resref":resref}
	var caption: String={5:"Choose where to place the creature",6:"Choose where to create the item",7:"Choose where to place the trigger or trap",9:"Choose where to place the object",13:"Choose where to place the encounter"}[object_type]
	show_target_prompt(caption)
func open_dm_creator_text_prompt(request_id: int,object_type: int) -> void:
	if not is_instance_valid(dm_creator_text_prompt):
		var surface: Control=owner_ui.modal_surfaces.create_root(owner_ui.controls,owner_ui.layer)
		if surface==null:return
		if owner_ui.alloy_party:
			dm_creator_text_prompt=preload("res://tools/alloy/cx_dm_popup.gd").new()
			surface.add_child(dm_creator_text_prompt)
			dm_creator_text_prompt.setup(surface,owner_ui)
		else:
			surface.theme=owner_ui.controls.theme
			dm_creator_text_prompt=preload("res://systems/native_dm_creator_text_prompt.gd").new()
			surface.add_child(dm_creator_text_prompt)
			dm_creator_text_prompt.configure(surface,owner_ui.modal_order,owner_ui.modal_surfaces,owner_ui.text)
		dm_creator_text_prompt.accepted.connect(arm_dm_named_placement)
	dm_creator_text_prompt.open(dm_creator_scope(),request_id,object_type)
func arm_dm_named_placement(request_id: int,object_type: int,value: String) -> void:
	if not dm_placement_current(request_id):return
	target={"type":DM_CREATOR_TARGET,"requestId":request_id,"objectType":object_type,"resref":"","name":value,"initial":true}
	show_target_prompt("Choose where to place the waypoint" if object_type==12 else "Choose where to place the portal")
static func _dm_recipient_types(template_type: int) -> PackedInt32Array:
	match template_type:
		6: return PackedInt32Array([5,9])
		7: return PackedInt32Array([9,10])
	return PackedInt32Array()
func dm_recipient_lifetime(id: int, template_type: int) -> int:
	var object: Dictionary=objects.get(id,{})
	var token: Variant=object.get("clientKnownLifetime")
	if not _dm_recipient_types(template_type).has(int(object.get("objectType",0))) or int(object.get("areaId",-1))!=area_id or object.get("replicationRemoved",false) or object.get("destroyed",false):return -1
	return int(token) if PlayerIdentity.integer(token,9007199254740991) and token>0 else -1
func dm_placement_world_click(hit: Dictionary) -> bool:
	var order=action_pointer_order()
	var request_id:=int(target.requestId)
	if not dm_placement_current(request_id) or not is_instance_valid(order) or not order.has_pointer_owner(self):
		cancel_target(false)
		return true
	var id:=int(hit.get("id",-1))
	if not target_cursor(id,not hit.is_empty()).get("valid",false):return true
	var object_type:=int(target.objectType)
	var recipient:=dm_recipient_lifetime(id,object_type) if object_type in [6,7] and id>=0 else -1
	var message:={"kind":"native-dm-creator-placement","requestId":request_id,"objectType":object_type,"resref":str(target.resref)}
	if recipient>0:
		message.targetId=id
		message.targetLifetime=recipient
	else:
		var point: Variant=hit.get("position")
		if not point is Vector3 or not point.is_finite():return true
		message.position=[point.x,-point.z,point.y]
		if object_type==9:
			var basis: Variant=owner_ui.spell_target_origin()
			if not basis is Vector3 or not basis.is_finite():return true
			message.creaturePosition=[basis.x,-basis.z,basis.y]
		if object_type in [12,15]:message.name=target.name
	dm_creator_commit_serial+=1
	message.commitSerial=dm_creator_commit_serial
	if not hit.get("shift_pressed",false):cancel_target(false)
	elif object_type in [12,15]:target.initial=false
	owner_ui.gui_sound_requested.emit("gui_dm_drop")
	if dm_placement_current(request_id):command(message)
	return true
func _process(_delta: float) -> void:
	if not shortcut_context.is_empty() and not shortcut_scope_valid(shortcut_context):retire_shortcut_context()
	if closed or not objects.has(actor_id) or not owner_ui.hud_ready: return
	if not quickbar_item_retry.is_empty() and not quickbar_binding_art and is_instance_valid(quickbar_frame) and Time.get_ticks_msec()>=quickbar_retry_at:
		quickbar_retry_at=Time.get_ticks_msec()+100;quickbar_frame.try_admit()
	if text_revision!=int(rules.text.revision): text_revision=int(rules.text.revision); dirty=true
	if dirty: ensure_ability_tables()
	_set_preparing(not owner_ui.tables_ready)
	if not owner_ui.tables_ready:
		if dirty:
			dirty=false; sync_party()
		if quickbar.quickbar_id < 0 or (not quickbar.visible and not quickbar.quickbar_hidden):
			# Prepare original slot geometry without inventing usable spells.
			var rows: Array=[]
			for index in 36: rows.append({"empty":true,"label":"Loading shortcut rules…","enabled":false,"uses":null,"icon":"","itemIcon":false})
			serial+=1; quickbar.receive({"kind":"quickbar-view","quickbarId":serial,"rows":rows})
		return
	if level_rules_waiting and not level_owner.draft.is_empty() and class_tables_ready(int(level_owner.draft.classId)):
		level_rules_waiting=false; level_owner.render()
	if is_instance_valid(radial) and not theme_ready and owner_ui.skin_owner.announced:
		theme_ready=true; radial.stage.theme=owner_ui.skin_owner.theme()
	if not party.alloy_party: pump_map_art()
	if is_instance_valid(book) and (not preparation.pending.is_empty() or book.loadouts.active()) and (dirty or Time.get_ticks_msec()>=preparation_check_at):
		preparation_check_at=Time.get_ticks_msec()+250
		if preparation.observe(actor(),[generation,area_id,actor_id],Time.get_ticks_msec()) and not book.loadouts.active():
			signatures.erase("book")
			dirty = true
		if book.loadouts.active(): pump_spellbook_loadout()
	if not dirty: return
	var began:=Timing.begin(); dirty=false; sync(); Timing.finish("callback_ui",began)
func changed(key: String,value: Variant) -> bool:
	var digest:=Cache.digest(var_to_bytes(value))
	if signatures.get(key)==digest: return false
	signatures[key]=digest; return true
func sync_script_target() -> void:
	var script_mode: Variant=state.get("scriptTargeting")
	if changed("script-target",script_mode):
		retire_script_pointer()
		if script_mode is Dictionary and not script_mode.is_empty():
			target={"type":45,"version":int(script_mode.version),"objectMask":int(script_mode.objectMask),"cursor":int(script_mode.get("cursor",29)),"badCursor":int(script_mode.get("badCursor",31))}
			show_target_prompt("Choose a server target · Esc or right-click to cancel")
		elif int(target.get("type",0))==45: cancel_target(false)
func sync() -> void:
	var current:=actor()
	sync_script_target()
	var actions: Array=current.get("playerState",{}).get("actionQueue",[])
	if changed("action-queue",[current.get("nativeLifetime"),current.get("clientKnownLifetime"),actions,rules.text.revision]): action_queue.present(rules.queued_actions(actions))
	sync_party()
	var shortcut_items: Array=[]
	for binding in state.get("quickbar",[]):
		if int(binding.get("type",0))==1:
			shortcut_items.append(objects.get(int(binding.get("itemId",-1)),{}).get("item",{}))
			if quickbar.alloy_quickbar: shortcut_items.append(objects.get(int(binding.get("secondaryItemId",-1)),{}).get("item",{}))
	var effects: Dictionary = current.get("playerState", {})
	var shortcut_inputs_changed := changed("shortcuts", [state.get("quickbar", []), effects.get("featUses", {}),
		effects.get("specialAbilities", []), effects.get("playerFlags", 0), effects.get("fields9E8", []), shortcut_items])
	var spellbooks_changed := changed("shortcut-spellbooks", effects.get("spellbooks", {}))
	if shortcut_inputs_changed or spellbooks_changed: refresh_quickbar(not shortcut_inputs_changed)
	if changed("buffs",[current.get("nativeLifetime"),current.get("clientKnownLifetime"),effects.get("effectIcons",{}),effects.get("effectIconSerials",{}),rules.text.revision]):
		var rows: Array=rules.effect_icons(effects)
		if party.alloy_party:
			buffs.present(rows)
		else:
			serial+=1
			buffs.receive({"kind":"buff-begin","viewId":serial,"actorId":actor_id,"count":rows.size()}); buffs.receive({"kind":"buff-rows","viewId":serial,"rows":rows}); buffs.receive({"kind":"buff-commit","viewId":serial})
	if sheet.wanted: refresh_sheet(true)
	# A loadout keeps its cover view while each write waits for replication.
	# Rebuild once from the final authoritative slots, including any partial result.
	if is_instance_valid(book) and book.wanted and not book.loadouts.active() and changed("book", [effects.get("spellbooks", {}),
		current.get("replicated", {}).get("stats", {}).get("classes", []), rules.feats(current)]):
		refresh_book()
	if journal.wanted and changed("journal",[state.get("journal",{}),rules.text.revision,journal_frame.minutes_per_hour]): refresh_journal(journal.page)
	if players.wanted and changed("players",[players_frame.rows(),current.get("replicated",{}).get("party",{}),
			current.get("nativeLifetime"),current.get("clientKnownLifetime"),rules.text.revision]): refresh_players()
	if area_map.wanted: refresh_map()
func party_position(id: int) -> Variant:
	var object: Dictionary=objects.get(id,{})
	if int(object.get("objectType",0))!=5 or object.get("replicationRemoved",false) or object.get("destroyed",false): return null
	var data: Dictionary=object.get("replicated",{})
	if int(data.get("areaId",object.get("areaId",-1)))!=area_id: return null
	if is_instance_valid(owner_ui.world_registry):
		var instance=owner_ui.world_registry.native_owners.get(id)
		if is_instance_valid(instance):
			var rendered: Vector3=instance.global_position
			if rendered.is_finite(): return Vector2(rendered.x,-rendered.z)
	var received: Array=data.get("position",[])
	if received.size()!=3: return null
	var position:=Vector2(float(received[0]),float(received[1]))
	return position if position.is_finite() else null
func party_locator_context() -> Dictionary:
	if closed or owner_ui.closed or not owner_ui.presentation_enabled or not is_instance_valid(owner_ui.world_camera): return {}
	var yaw:=float(owner_ui.world_camera_yaw.call()) if owner_ui.world_camera_yaw.is_valid() else NAN
	if not is_finite(yaw):
		var q: Quaternion=Quaternion(Vector3.RIGHT,PI/2)*owner_ui.world_camera.global_basis.get_rotation_quaternion()
		yaw=preload("res://systems/game_camera_state.gd").quaternion_yaw([q.w,q.x,q.y,q.z])
	return {"yaw":yaw,"area":area_id,"actor":party_position(actor_id),"position":party_position}
func _party_identity(id: int) -> Array:
	var source: Dictionary = objects.get(id, {})
	if source.get("id") != id or source.get("objectType") != 5 or source.get("replicationRemoved", false) or source.get("destroyed", false):
		return []
	return preload("res://systems/native_data/overhead_speech_anchor.gd").witness(source)

func sync_party() -> void:
	var party_rows:=rules.party(objects,actor_id,state.get("party",[]),state.get("players",[]))
	if party.alloy_party:
		for row in party_rows:
			row.identity = _party_identity(row.id)
			row.available = not row.identity.is_empty()
	if changed("party",party_rows):
		serial+=1; var hud_actions: Array=[]
		for index in Rules.HUD_ACTIONS.size():
			var source: Array=Rules.HUD_ACTIONS[index]; hud_actions.append({"index":index,"id":source[0],"label":source[1],"key":source[3]})
		party.receive({"kind":"party-view","viewId":serial,"actorId":actor_id,"rows":party_rows,"actions":hud_actions})
		if not party.alloy_party:
			for row in party_rows:
				var button: Button=party.cards[int(row.entryId)].get_node("Box/Portrait"); art.bind_portrait(button.get_node("Image"),str(row.portraitKey)); button.text=""
			for index in hud_actions.size():
				if party_frame.layout_ready: continue
				var button: Button=party.action_buttons[index]
				for definition in [["up","normal"],["hilite","hover"],["down","pressed"]]:
					var style:=StyleBoxTexture.new(); button.add_theme_stylebox_override(definition[1],style); art.bind(style,str(Rules.HUD_ACTIONS[index][2]),"texture",true,str(definition[0]))
				button.text=""
	for index in party.action_buttons:
		party.action_buttons[index].disabled=not owner_ui.panel_ready(str(Rules.HUD_ACTIONS[int(index)][0])) \
			or (party.alloy_party and not party_rows[0].available)
	owner_ui.mark_hud_started()
func panel(id: String) -> void:
	if not owner_ui.panel_ready(id): return
	var access=owner_ui.get("gui_panel_access")
	if id=="character" and not sheet_context.is_empty():
		# Original6fc400 retargets a different displayed character to controlled;
		# its already-open close bypass applies only to the controlled record.
		if is_instance_valid(access) and not access.character_target(actor_id):return
		force_self_character_record();return
	if is_instance_valid(access) and not access.ordinary(id): return
	match id:
		"options": options_requested.emit()
		"inventory":
			owner_ui.toggle_inventory()
		"character":
			if sheet.wanted: sheet.close_sheet()
			else: sheet.open()
		"spells":
			if owner_ui.alloy_party: alloy_spells.toggle_book()
			elif book.main_window_wanted(): book.request_window_close()
			else: book.open()
		"map":
			if area_map.wanted: area_map.close_map()
			else: area_map.open()
		"journal":
			if journal.wanted: journal.close_journal()
			else: journal.open()
		"pvp":
			if players.wanted: players.close_players()
			else: players.open()
		"rest": request_rest()
		"level-up": level_up.open()
func sheet_scope_valid() -> bool:
	return not closed and RecordTarget.valid(sheet_context,get_instance_id(),generation,area_id,actor_id,objects) and RecordTarget.admission(actor_id,int(sheet_context.target),objects,state).available
func _begin_self_sheet() -> bool:
	if not owner_ui.alloy_party: return true
	if not _self_sheet.is_empty(): return _self_sheet_valid()
	var lifetime: Variant=RecordTarget.lifetime(objects,actor_id,area_id)
	if closed or lifetime==null: return false
	_self_sheet={"target":actor_id,"actorLifetime":lifetime,"targetLifetime":lifetime,"nativeLifetime":actor().get("nativeLifetime")}
	return true
func _self_sheet_valid() -> bool:
	if not owner_ui.alloy_party: return true
	return not closed and not _self_sheet.is_empty() and _self_sheet.target==actor_id \
		and _self_sheet.actorLifetime==RecordTarget.lifetime(objects,actor_id,area_id) \
		and _self_sheet.nativeLifetime==actor().get("nativeLifetime")
func sheet_character() -> Dictionary:
	if sheet_context.is_empty():return actor() if _self_sheet_valid() else {}
	return objects.get(int(sheet_context.target),{}) if sheet_scope_valid() else {}
func current_sheet_target() -> Variant:
	if closed or not is_instance_valid(sheet) or not sheet.wanted:return null
	if not sheet_context.is_empty():return int(sheet_context.target) if sheet_scope_valid() else null
	if not _self_sheet_valid():return null
	var current:=actor()
	return actor_id if not current.is_empty() and current.get("id")==actor_id and current.get("objectType")==5 and current.get("replicationRemoved")!=true and current.get("destroyed")!=true else null
func sheet_request_scope() -> Dictionary:
	# close_sheet emits after wanted=false; retain its exact lease until
	# this synchronous request has captured both disclosure tokens.
	if sheet_context.is_empty() and owner_ui.alloy_party:
		return RecordTarget.request_scope(_self_sheet) if _self_sheet_valid() else {}
	if sheet_context.is_empty():return {"targetId":actor_id} if not actor().is_empty() else {}
	return RecordTarget.request_scope(sheet_context) if sheet_scope_valid() else {}
func retire_sheet_target() -> void:
	if sheet_context.is_empty() and _self_sheet.is_empty():return
	sheet_context.clear();_self_sheet.clear();signatures.erase("sheet")
	if is_instance_valid(sheet):sheet.reset()
func force_self_character_record() -> bool:
	if closed or not is_instance_valid(sheet) or actor().is_empty():return false
	if not _self_sheet.is_empty() and not _self_sheet_valid():retire_sheet_target()
	if sheet.wanted and sheet_context.is_empty() and current_sheet_target()==actor_id:return true
	if not owner_ui.panel_ready("character") or not _begin_self_sheet():return false
	var retarget:=not sheet_context.is_empty();sheet_context.clear();signatures.erase("sheet")
	if retarget:sheet.page=0
	if sheet.wanted:input_request({"kind":"sheet-page","page":sheet.page})
	else:sheet.open()
	return true
func open_character_record(target_id: int) -> bool:
	if closed or target_id==actor_id or not is_instance_valid(sheet):return false
	var admission:=RecordTarget.admission(actor_id,target_id,objects,state)
	var scope:=RecordTarget.capture(get_instance_id(),generation,area_id,actor_id,target_id,objects)
	if not admission.available or scope.is_empty():return false
	var access=owner_ui.get("gui_panel_access")
	if not is_instance_valid(access) or not access.character_target(target_id):return false
	if not RecordTarget.valid(scope,get_instance_id(),generation,area_id,actor_id,objects) or not RecordTarget.admission(actor_id,target_id,objects,state).available:return false
	var same:bool=sheet.wanted and current_sheet_target()==target_id
	if same:return true
	if not owner_ui.panel_ready("character"):return false
	_self_sheet.clear();sheet_context=scope
	sheet.page=0;signatures.erase("sheet")
	if sheet.wanted:input_request({"kind":"sheet-page","page":0})
	else:sheet.open()
	return true
func sheet_hands(displayed: Dictionary) -> Dictionary:
	var slots: Dictionary=displayed.get("clientEquipmentSlots",{})
	var appearance: Dictionary=displayed.get("appearance",{})
	var disclosed: Array=appearance.get("equipment",[])
	var hands: Dictionary={}
	for slot in [16,32]:
		var known_id: Variant=slots.get(str(slot),slots.get(slot))
		if known_id!=null:
			if int(known_id)==INVALID:
				hands[slot]={}
				continue
			var item: Dictionary=objects.get(int(known_id),{})
			if item.get("item") is Dictionary and not item.get("replicationRemoved",false):
				hands[slot]=item.item
				continue
		for entry in disclosed:
			if int(entry.get("slot",0))==slot and (known_id==null or int(entry.get("id",INVALID))==int(known_id)) and entry.get("item") is Dictionary:
				hands[slot]=entry.item
				break
		if known_id==null and not hands.has(slot) and appearance.has("equipment"): hands[slot]={}
	return hands
func refresh_sheet(only_if_changed:=false) -> void:
	var displayed:=sheet_character()
	if displayed.is_empty():
		if not only_if_changed: retire_sheet_target()
		return
	# An explicit tab change publishes immediately. Record that same page's
	# inputs now so a later quickbar update cannot retire the active rows.
	var hands:=sheet_hands(displayed) if sheet.page==0 else {}
	var replicated: Dictionary=displayed.get("replicated",{})
	# Portraits can arrive alone (object update bit 32). Only page 0 owns
	# the image, and its resource is independent of the text/ability model.
	var portrait_changed: bool=sheet.page==0 and changed("sheet_portrait",sheet_portrait())
	var revised:=changed("sheet",[sheet.page,displayed.id,sheet_context,displayed.get("inventoryStats",{}),
		replicated.get("name"),replicated.get("stats",{}),replicated.get("hitPoints",{}),
		displayed.get("playerState",{}),hands,rules.text.revision])
	if only_if_changed and not revised and not portrait_changed: return
	var foreign:=not sheet_context.is_empty();var identity:=str(generation)+":"+str(displayed.id)
	if foreign:identity+=":"+str(sheet_context.actorLifetime)+":"+str(sheet_context.targetLifetime)
	elif not _self_sheet.is_empty():identity+=":"+str(_self_sheet.actorLifetime)+":"+str(_self_sheet.nativeLifetime)
	var engine_text: bool=sheet.alloy_inputs!=null
	var model:=rules.record(displayed,identity,hands,engine_text)
	var entries:Array=rules.record_entries(displayed,sheet.page,engine_text) if sheet.page>0 else []
	if foreign:
		# Original nonself record hides progression. The controlled armor/mode
		# buffer is not the NPC's current armor result; leave unproved data null.
		model.experience=null;model.nextExperience=null;model.armorClass=null
		for value in entries:value.canDrag=false
	var can_level: bool=not foreign and displayed.get("playerState",{}).get("combat",{}).get("canLevelUp",false)
	# Player visibility can change while a shortcut is held. Keep the current
	# CX view only if its entire disclosure (including identity) is unchanged.
	if engine_text and only_if_changed and not portrait_changed and sheet.view_id>=0 and sheet.state.get("page")==sheet.page \
			and sheet.state.model==model and sheet.state.entries==entries and sheet.state.canLevelUp==can_level:
		return
	serial+=1; sheet.receive({"kind":"sheet-view","viewId":serial,"page":sheet.page,"model":model,"canLevelUp":can_level,"entries":entries})
func inspect_sheet_entry(message: Dictionary) -> void:
	if not sheet.wanted or int(message.get("viewId",-1))!=sheet.view_id or int(message.get("page",-1))!=sheet.page or sheet.page not in [1,2]: return
	var scope:=sheet_request_scope()
	if scope.is_empty():
		retire_sheet_target()
		return
	var id:=int(message.get("entryId",-1))
	if not sheet.entry_data.has(id): return
	var row: Dictionary=sheet.entry_data[id]
	# CCharPageFeats9c04b0 returns without GUI4 when GetFeat is unavailable.
	if sheet.page==2 and rules.record_feat_definition(int(row.id)).is_empty(): return
	# Active server TLK overrides/custom tokens can arrive after the previous
	# click. Resolve this row again without rebuilding the whole record/list.
	var description: Variant=rules.record_description("skills" if sheet.page==1 else "feat",int(row.id),sheet.alloy_inputs!=null)
	sheet.receive({"kind":"sheet-description","viewId":sheet.view_id,"page":sheet.page,"entryId":id,"description":description})
	if sheet.page==1: command({"kind":"native-panel","panel":"skill","open":true,"skillId":int(row.id)}.merged(scope))
	else: command({"kind":"native-panel","panel":"feat","open":true,"featId":int(row.id)}.merged(scope))
func sheet_portrait() -> String:
	var displayed:=sheet_character()
	var resource:=rules.portrait(displayed) if not displayed.is_empty() else ""
	if sheet_context.is_empty() and resource.is_empty() and not party.rows.is_empty() and not str(party.rows[0].portraitKey).is_empty():
		resource=str(party.rows[0].portraitKey).left(-1)+"l"
	return resource

func bind_sheet_art() -> void:
	if closed or sheet.state.is_empty(): return
	if sheet.page==0:
		if sheet.image_nodes.has("portrait"):
			var resource:=sheet_portrait()
			if not sheet_context.is_empty() and resource.is_empty(): sheet.image_nodes.portrait.texture=null
			else: art.bind_portrait(sheet.image_nodes.portrait,resource)
		for key in ["Str","Dex","Con","Int","Wis","Cha"]:
			if sheet.image_nodes.has("ability:"+key): art.bind(sheet.image_nodes["ability:"+key],"gui_chrsht_"+key.to_lower())
		return
	for entry in sheet.state.get("entries",[]):
		if sheet.image_nodes.has("entry:"+str(entry.entryId)): art.bind(sheet.image_nodes["entry:"+str(entry.entryId)],str(entry.icon))
func refresh_book() -> void:
	if not is_instance_valid(book): return
	serial += 1
	var sorted: bool = sort_spells_query.call() if sort_spells_query.is_valid() else true
	var model: Dictionary
	if is_instance_valid(book_frame) and book_frame.layout_ready:
		model = rules.spellbook_tree(actor(), book_class, book_level, book_meta, family_path, family_domain, sorted)
	else:
		model = rules.spellbook(actor(), book_class, book_level, book_meta, family_path, family_domain, sorted)
	preparation.decorate(model)
	model.kind = "spellbook-view"
	model.viewId = serial
	book_class = int(model.classIndex)
	book.receive(model)
	if not preparation.notice.is_empty(): book.notice.text=preparation.notice
	if book.enhancements_open(): refresh_spellbook_tools()
func set_quickcast_enabled(enabled: bool) -> void:
	if is_instance_valid(quickcast): quickcast.set_enabled(enabled)

func set_quickcast_identity(scope: String) -> void:
	if is_instance_valid(quickcast): quickcast.set_identity(scope)

func set_quickcast_target_compatibility(enabled: bool) -> void:
	if is_instance_valid(quickcast):
		quickcast.compatibility = enabled
		quickcast.paint()

func refresh_spellbook_search(query: String) -> void:
	if not is_instance_valid(book): return
	query = query.strip_edges().to_lower()
	if query.is_empty():
		book_search_presented = ""
		book.enhancement_tools.show_results([], "")
		return
	var current := actor()
	var knowledge: Dictionary = {}
	for key in current.get("playerState", {}).get("spellbooks", {}):
		knowledge[key] = current.playerState.spellbooks[key].get("known", [])
	var source := [generation, actor_id, rules.text.revision, current.get("replicated", {}).get("stats", {}).get("classes", []), knowledge]
	if source != book_search_source:
		book_search_source = source.duplicate(true)
		book_search_rows = SpellbookSearch.build(current, rules)
		book_search_presented = ""
	if book_search_presented == query: return
	book_search_presented = query
	book.enhancement_tools.show_results(book_search_rows.filter(func(row: Dictionary) -> bool: return str(row.name).to_lower().contains(query)), query)

func refresh_spellbook_tools() -> void:
	if not is_instance_valid(book) or not book.enhancements_open(): return
	refresh_spellbook_search(book.enhancement_tools.search.text)
	var current := actor()
	var owner: Dictionary = book.loadouts.class_rules(current, rules, book_class)
	var class_id := int(owner.classRow.id) if not owner.is_empty() else -1
	var available: bool = not book.loadouts.identity.is_empty() and not owner.is_empty() and not owner.book.get("memorized", {}).is_empty()
	var message: String = book.loadouts.status
	if message.is_empty() and not available: message = "Loadouts need this character’s received memorization slots."
	book.enhancement_tools.show_loadouts(book_class, book.loadouts.presets(class_id), available, book.loadouts.active(), message)

func book_tools_request(message: Dictionary) -> void:
	if not is_instance_valid(book) or not book.enhancements_open() or not book.main_window_wanted(): return
	match message.kind:
		"book-tools-open":
			book_search_presented = ""
			refresh_spellbook_tools()
		"book-search": refresh_spellbook_search(str(message.text))
		"book-search-jump":
			refresh_spellbook_search(book.enhancement_tools.search.text)
			var location: Dictionary = message.location
			if not book_search_rows.has(location): return
			book_class = int(location.classIndex)
			book_level = int(location.level)
			book_meta = 0
			family_path = location.family_path.duplicate()
			family_domain = bool(location.domain)
			book.search_jump = location.duplicate(true)
			if is_instance_valid(book_frame) and book_frame.layout_ready:
				book_frame.expanded["%d:%d:0" % [book_class, book_level]] = true
			book.enhancement_tools.hide()
			refresh_book()
		"book-loadout-save":
			if int(message.classIndex) != book_class or book.loadouts.active() or not preparation.pending.is_empty(): return
			var error: String = book.loadouts.save(str(message.name), actor(), rules, book_class)
			book.loadouts.status = "Saved this class’s loadout." if error.is_empty() else error
			refresh_spellbook_tools()
		"book-loadout-apply":
			if book.loadouts.active():
				book.loadouts.stop("Loadout cancelled.")
				signatures.erase("book")
				dirty = true
			elif int(message.classIndex) != book_class or not preparation.pending.is_empty():
				book.loadouts.status = "Wait for the current preparation change."
			else:
				var owner: Dictionary = book.loadouts.class_rules(actor(), rules, book_class)
				var presets: Array = book.loadouts.presets(int(owner.classRow.id)) if not owner.is_empty() else []
				var at := int(message.get("preset", -1))
				if at >= 0 and at < presets.size() and presets[at] is Dictionary:
					book.loadouts.begin(actor(), rules, book_class, presets[at], [generation,area_id,actor_id])
					if book.loadouts.active():
						book.lock_loadout_actions()
						pump_spellbook_loadout()
			refresh_spellbook_tools()

func pump_spellbook_loadout() -> void:
	if not is_instance_valid(book) or not book.loadouts.active(): return
	var previous_status: String = book.loadouts.status
	var value: Dictionary = book.loadouts.advance(actor(), [generation,area_id,actor_id], preparation, Time.get_ticks_msec())
	if not value.is_empty(): command(value)
	if not book.loadouts.active():
		signatures.erase("book")
		dirty = true
	if previous_status != book.loadouts.status and book.enhancements_open():
		book.enhancement_tools.show_loadout_status(book.loadouts.status)

func bind_book_art() -> void:
	if not is_instance_valid(book): return
	for id in book.widgets:
		if book.widgets[id].is_visible_in_tree(): art.bind(book.widgets[id].image,str(book.rows[id].icon))
func prewarm_quickbar_item_icons() -> void:
	quickbar_item_keys.clear(); quickbar_secondary_keys.clear(); quickbar_item_retry.clear(); quickbar_icon_errors.clear(); quickbar_item_tables_wait=false
	if not owner_ui.inventory.icon_tables_ready():
		for binding in quick_bindings:
			if int(binding.get("type",0))==1: quickbar_item_tables_wait=true; break
		return
	var gender:=int(actor().get("appearance",{}).get("gender",0))
	for index in mini(36,quick_bindings.size()):
		if int(quick_bindings[index].get("type",0))!=1: continue
		request_quickbar_item(index,false,gender)
		if owner_ui.inventory.retained_item_icons:request_quickbar_item(index,true,gender)
func quickbar_item(index: int,secondary: bool=false) -> Dictionary:
	if index<0 or index>=quick_bindings.size() or int(quick_bindings[index].get("type",0))!=1:return {}
	var id:=int(quick_bindings[index].get("secondaryItemId",INVALID)) if secondary else int(quick_bindings[index].get("itemId",INVALID))
	return objects.get(id,{}).get("item",{})
func request_quickbar_item(index: int,secondary: bool,gender: int) -> void:
	var item: Dictionary=quickbar_item(index,secondary)
	if item.is_empty():return
	var icons=owner_ui.inventory.icons
	var key: String=icons.request(item,owner_ui.text.tables,gender,"small") if owner_ui.inventory.retained_item_icons else icons.request(item,owner_ui.text.tables,gender)
	if not key.is_empty():
		if secondary:quickbar_secondary_keys[index]=key
		else:quickbar_item_keys[index]=key
	elif icons.last_request_error=="Native asset queue is full":quickbar_item_retry.append({"index":index,"secondary":secondary})
	elif not icons.last_request_error.is_empty():quickbar_icon_errors[str(index)+(":secondary" if secondary else "")]=icons.last_request_error
func quickbar_item_icons_ready() -> bool:
	if quickbar_item_tables_wait:
		if not owner_ui.inventory.icon_tables_ready(): return false
		prewarm_quickbar_item_icons(); call_deferred("bind_quickbar_art"); return false
	if quickbar_binding_art or quickbar_art_view!=quickbar.quickbar_id: return false
	if not quickbar_item_retry.is_empty():
		var retry: Array=quickbar_item_retry.duplicate(); quickbar_item_retry.clear()
		var gender:=int(actor().get("appearance",{}).get("gender",0))
		for job in retry:request_quickbar_item(int(job.index),bool(job.secondary),gender)
		if not quickbar_item_retry.is_empty(): return false
	for key in quickbar_item_keys.values()+quickbar_secondary_keys.values():
		if owner_ui.inventory.retained_item_icons:
			if not owner_ui.inventory.icons.bundles.has(key) and not owner_ui.inventory.icons.failed.has(key):return false
		else:
			if not owner_ui.inventory.icons.textures.has(key) and not owner_ui.inventory.icons.failed.has(key): return false
	if owner_ui.inventory.retained_item_icons:
		for index in quickbar.buttons:
			if quickbar_item_keys.has(index) and not quickbar_frame.item_icon_presented(int(index)):return false
			if quickbar_secondary_keys.has(index) and not quickbar_frame.item_icon_presented(int(index),true):return false
	return true
func refresh_quickbar(reuse_unchanged: bool = false) -> void:
	var bindings: Array = state.get("quickbar", [])
	var rows: Array = []
	for index in 36:
		var binding: Dictionary = bindings[index] if index < bindings.size() else {"type":0}
		rows.append(shortcut_row(binding))
	if reuse_unchanged and bindings == quick_bindings and quickbar.update_spell_counts(rows): return
	quick_bindings = bindings.duplicate(true)
	if not quickbar.alloy_quickbar:
		prewarm_quickbar_item_icons()
		quickbar_art_view=-1
	serial+=1; quickbar.receive({"kind":"quickbar-view","quickbarId":serial,"rows":rows})
	if not shortcut_context.is_empty() and not shortcut_scope_valid(shortcut_context):retire_shortcut_context()
func bind_quickbar_art() -> void:
	quickbar_binding_art=true
	item_art.clear()
	for index in quickbar.buttons:
		if owner_ui.inventory.icon_tables_ready():
			for secondary in ([true,false] if owner_ui.inventory.retained_item_icons else [false]):
				var item: Dictionary=quickbar_item(int(index),secondary)
				if item.is_empty():continue
				var key: String=owner_ui.inventory.icons.request(item,owner_ui.text.tables,int(actor().get("appearance",{}).get("gender",0)),"small") if owner_ui.inventory.retained_item_icons else owner_ui.inventory.icons.request(item,owner_ui.text.tables,int(actor().get("appearance",{}).get("gender",0)))
				if key.is_empty():continue
				if not item_art.has(key):item_art[key]=[]
				item_art[key].append({"index":index,"view":quickbar.quickbar_id,"secondary":secondary})
				if not owner_ui.inventory.retained_item_icons and owner_ui.inventory.icons.textures.has(key):item_icon_ready(key,owner_ui.inventory.icons.textures[key],"")
		var row: Dictionary=quickbar.rows[index]
		if not owner_ui.inventory.retained_item_icons or not bool(row.get("itemIcon",false)):art.bind(quickbar.buttons[index].image,str(row.get("icon","")))
	quickbar_binding_art=false; quickbar_art_view=quickbar.quickbar_id
	if owner_ui.inventory.retained_item_icons:call_deferred("bind_retained_quickbar_art")
	if is_instance_valid(quickbar_frame): quickbar_frame.try_admit()
func bind_retained_quickbar_art() -> void:
	if closed or not owner_ui.inventory.retained_item_icons or not is_instance_valid(quickbar_frame):return
	for secondary in [true,false]:
		for key in item_art:
			if not owner_ui.inventory.icons.bundles.has(key):continue
			for job in item_art[key]:
				if bool(job.secondary)!=secondary or int(job.view)!=quickbar.quickbar_id or not quickbar.buttons.has(int(job.index)):continue
				var button: Button=quickbar.buttons[int(job.index)]
				quickbar_frame.bind_item_icon(int(job.index),str(key),owner_ui.inventory.icons.bundles[key],button.modulate.a,secondary)
	quickbar_frame.try_admit()
func item_icon_prepared(key: String,_bundle: Dictionary,error: String) -> void:
	if closed:return
	if not error.is_empty() and (quickbar_item_keys.values().has(key) or quickbar_secondary_keys.values().has(key)): show_notice("Shortcut icon unavailable: "+error)
	if item_art.has(key):call_deferred("bind_retained_quickbar_art")
func shortcut_row(binding: Dictionary) -> Dictionary:
	var type:=int(binding.get("type",0)); var id:=int(binding.get("intParam",0)); var table:="spells" if type in [2,44] else "feat" if type==4 else "skills" if type==3 else ""
	if type==4: id&=65535
	var action_icon:=""
	var uses: Variant=null
	var spell_shortcut: Dictionary={}
	if type==2: spell_shortcut=spell_rules.shortcut(actor(),binding); uses=spell_shortcut.uses
	elif type==4:
		uses=feat_rules.remaining(feat_rules.context(actor(),actor_id),id)
		if uses==100: uses=null
	elif type==44:
		uses=0; var source:=id; var visited: Dictionary={}
		while source>=0 and not visited.has(source):
			visited[source]=true
			for ability in actor().get("playerState",{}).get("specialAbilities",[]):
				if ability is Dictionary and int(ability.get("spell",-1))==source and int(ability.get("level",0))==int(binding.get("domainLevel",0)) and Rules.flag(ability.get("state",false)): uses=int(uses)+1
			if int(uses)>0: break
			source=Rules.number(Rules.cell(rules.row("spells",source),"Master"),-1)
	var label:="Empty" if type==0 else rules.title(table,id,"FEAT" if type==4 else "Name") if not table.is_empty() else str(binding.get("commandLabel","Action"))
	if type==4:
		var value:=feat_rules.leaf(feat_rules.context(actor(),actor_id,true),int(binding.intParam))
		if not value.is_empty() and not value.get("submenu",false): label=owner_ui.text.raw({"strRef":int(value.labelRef)}); action_icon=str(value.icon)
		else:
			var info:=feat_rules.feat(id); var spell:=feat_rules.target_spell(id,int(binding.get("auxiliary",(int(binding.intParam)>>16)&65535)))
			if not info.is_empty() and spell>=0 and spell!=int(info.spellId): label=rules.title("spells",spell); action_icon=rules.icon("spells",spell)
	if type==42:
		var value:=shortcut_rules.command(id)
		if not value.is_empty():label=owner_ui.text.raw({"strRef":int(value.labelRef)});action_icon=str(value.icon)
	elif type==39:
		var value:=shortcut_rules.associate(binding);label=""
		if not value.is_empty():
			label=owner_ui.text.raw({"strRef":int(value.labelRef)});action_icon=str(value.icon)
			var associate_id:=int(binding.get("associateId",INVALID));var associate_object: Dictionary=objects.get(associate_id,{})
			if not associate_object.is_empty() and not associate_object.get("replicationRemoved",false):
				var associate_name: String=owner_ui.text.name(associate_object.get("replicated",{}).get("name",associate_object.get("appearance",{}).get("name",{})),associate_id)
				if not associate_name.is_empty():label+=" : "+associate_name
	elif type==38: label="Possess Familiar"; action_icon="IFE_POSSESS"
	elif type==10:
		var activity: Dictionary=ability_rules.activity(actor(),id)
		label=owner_ui.text.raw({"strRef":int(activity.get("labelRef",0))}); action_icon=str(activity.get("icon",""))
	elif type==8:
		var value:=shortcut_rules.emote(id)
		if not value.is_empty():label=owner_ui.text.raw({"strRef":int(value.labelRef)});action_icon=str(value.icon)
	elif type in [6,7,18,40,41,43]:
		var value: Array={6:[1072,"IR_DIALOG"],7:[1056,"IR_ATTACK"],18:[0,"IR_TEXTMACRO"],40:[549,"IR_EXAMINE"],41:[263,"IR_BARTER"],43:[8272,"IR_SKILLSELF"]}[type]
		label=str(binding.get("commandLabel","")) if type==18 else owner_ui.text.raw({"strRef":int(value[0])});action_icon=str(value[1])
	if type==1:
		var item: Dictionary=objects.get(int(binding.get("itemId",-1)),{}).get("item",{}); label=owner_ui.text.name(item.get("name"),int(binding.get("itemId",-1)))
		var base:=rules.row("baseitems",int(item.get("baseItem",-1))); var resolved:=item_binding(binding); var index:=int(resolved.get("intParam",255))&65535
		if Rules.number(Rules.cell(base,"Stacking"),0)>1: uses=item.get("stackSize",item.get("field454"))
		if index<item.get("properties",[]).size():
			var property: Dictionary=item.properties[index]
			if int(property.type)==15:
				var cost:=int(property.get("costValue",0))
				if cost in [7,13]: uses="*"
				elif cost!=1: uses=item.get("propertyUses",item.get("field351",[])).get(str(index),0) if item.get("propertyUses",item.get("field351",[])) is Dictionary else item.get("propertyUses",item.get("field351",[]))[index] if index<item.get("propertyUses",item.get("field351",[])).size() else 0

	return {"empty":type==0,"label":label,"enabled":bool(spell_shortcut.enabled) if type==2 else type!=0 and (uses==null or uses is String and uses=="*" or int(uses)>0),"uses":uses,"itemIcon":type==1,"icon":action_icon if type==4 and not action_icon.is_empty() else rules.icon(table,id) if not table.is_empty() else action_icon}
func assign(index: int,binding: Dictionary) -> void:
	if index<0 or index>=36: return
	var button: Dictionary=item_binding(binding) if int(binding.get("type",0))==1 else FeatRadial.binding(int(binding.intParam),int(binding.get("auxiliary",(int(binding.intParam)>>16)&65535))) if int(binding.get("type",0))==4 else binding
	command({"kind":"native-quickbar-assign","index":index,"button":button})
func swap_quickbar_slots(source: int, target: int) -> void:
	if quickbar.quickbar_lock_slots or source == target or source < 0 or target < 0:
		return
	if source >= quick_bindings.size() or target >= quick_bindings.size() or source >= 36 or target >= 36:
		return
	var source_binding: Dictionary = quick_bindings[source]
	var target_binding: Dictionary = quick_bindings[target]
	assign(target, source_binding)
	assign(source, target_binding)

func activate(binding: Dictionary,source_index: int=-1) -> void:
	if source_index>=0 and (source_index>=quick_bindings.size() or quick_bindings[source_index]!=binding):return
	var shortcut_index:=source_index if source_index>=0 else quick_bindings.find(binding)
	match int(binding.get("type",0)):
		2: begin_target(spell_rules.shortcut(actor(),binding).binding)
		44,4,3: begin_target(binding)
		6,7,40,41:begin_target(binding)
		8:play_emote(int(binding.get("intParam",-1)))
		18:execute_macro(str(binding.get("commandLine","")))
		10:
			if int(binding.get("intParam",0))==5 and (ability_rules.player_flags(actor())&512)==0: begin_target(binding)
			else:
				cancel_target(); command({"kind":"native-activity","activityId":int(binding.get("intParam",0))})
				if int(binding.get("intParam",0))==5:
					# Native AQ31 maps to server ActionCounterSpell50. Cancel the
					# received group too: its queued action can otherwise restore
					# mode4 after the native mode toggle, even with no new target.
					var groups: Dictionary={}
					for queued in actor().get("playerState",{}).get("actionQueue",[]):
						if int(queued.get("type",-1))==31 and not groups.has(int(queued.group)):
							groups[int(queued.group)]=true; command({"kind":"native-cancel-action","actionId":31,"groupId":int(queued.group)})
		42: cancel_target(); command({"kind":"native-quickchat","quickChat":int(binding.intParam)&65535})
		38: cancel_target(); command({"kind":"native-possess"})
		43: cancel_target(); command({"kind":"native-quickbar-activate","index":shortcut_index})
		39:
			cancel_target()
			if int(binding.get("associateType",0)) not in [1,2,3]:return
			if shortcut_index>=0:command({"kind":"native-quickbar-activate","index":shortcut_index})
			else:
				var id:=int(binding.get("associateId",INVALID)) if int(binding.associateType)==1 else int(actor().get("companionId" if int(binding.associateType)==2 else "familiarId",INVALID))
				command({"kind":"native-associate","targetId":id,"command":(int(binding.intParam)&65535)-65536 if int(binding.intParam)&32768 else int(binding.intParam)&65535})
		1:
			var prepared:=item_binding(binding)
			if int(prepared.intParam)&65535!=255: begin_target(prepared)
			else: command({"kind":"native-quickbar-activate","index":shortcut_index})
		_: command({"kind":"native-quickbar-activate","index":shortcut_index})
func execute_macro(line: String) -> void:
	# Original85c8f0 invokes87b590 with mode0, independently of the open chat
	# prompt. Reuse that native dispatcher without clearing the user's edit.
	var message:=preload("res://systems/native_data/chat_prompt.gd").dispatch(line,0,state.get("players",[]),owner_ui.text)
	if message.has("error") or message.has("error_ref"):
		owner_ui.chat.append_message({"system":true,"text":owner_ui.text.raw({"strRef":int(message.error_ref)}) if message.has("error_ref") else str(message.error)})
	elif not message.is_empty():command(message)
func play_emote(id: int) -> void:
	var value:=shortcut_rules.emote(id)
	if value.is_empty():return
	var duration:=10.0 if id in [18,20] else 0.0
	if id not in [18,20] and preload("res://systems/native_data/character_record_values.gd").cfg(owner_ui.text.tables,"MOTE_ANIMATIONS_USE_MDL_TIMINGS",0)!=0:
		var registry=owner_ui.world_registry
		if is_instance_valid(registry):
			var body=registry.native_owners.get(actor_id)
			if is_instance_valid(body) and is_instance_valid(body.rigs):duration=maxf(0,body.rigs.clip_length(actor_id,int(value.animation)))
	var position: Array=actor().get("replicated",{}).get("position",[])
	if position.size()==3:command({"kind":"native-emote","animation":int(value.animation),"position":position.duplicate(),"duration":duration,"voice":int(value.voice)})
func confirm_self_cast(field: String) -> bool:
	return self_cast_confirmation_query.is_valid() and bool(self_cast_confirmation_query.call(field))
func inventory_targeting_active() -> bool:
	if not is_instance_valid(owner_ui):return false
	var inventory: Variant=owner_ui.get("inventory")
	if is_instance_valid(inventory) and is_instance_valid(inventory.ui) and inventory.ui.wanted:return true
	var windows: Variant=owner_ui.get("inventory_windows")
	return is_instance_valid(windows) and is_instance_valid(windows.alternate) and is_instance_valid(windows.alternate.ui) and windows.alternate.ui.wanted
func item_target_property(binding: Dictionary) -> Dictionary:
	var item: Dictionary=objects.get(int(binding.get("itemId",-1)),{}).get("item",{})
	var index:=int(binding.get("intParam",0))&65535
	var properties: Array=item.get("properties",[])
	return properties[index] if index<properties.size() else {}
func cast_target_spell_id(binding: Dictionary) -> int:
	var type:=int(binding.get("type",0))
	var spell_id:=int(binding.get("spellId",binding.get("intParam",-1)))
	if type in [2,44]:spell_id&=65535
	var variant:=((int(binding.get("intParam",0))>>16)&65535) if type==1 else 0
	if type not in [1,2,44] or variant==255:return spell_id
	var spell:=rules.row("spells",spell_id)
	var children:=ItemRadial.spell_child_slots(spell)
	if children.is_empty():return spell_id
	var slot:=variant&255
	return int(children[slot]) if slot<children.size() else -1
func cast_target_spell(binding: Dictionary) -> Dictionary:
	return rules.row("spells",cast_target_spell_id(binding))
func target_preview_descriptor() -> Dictionary:
	var type:=int(target.get("type",0))
	if type==45:
		var data: Variant=state.get("scriptTargetingData")
		return data if data is Dictionary and _target_input_current() else {}
	if type not in [1,2,4,44] or type==1 and int(item_target_property(target).get("type",-1))!=15:
		return {}
	var spell_id:=cast_target_spell_id(target)
	if spell_id<0: return {}
	var overrides: Variant=state.get("spellTargetingOverrides")
	var override: Variant=overrides.get(str(spell_id),overrides.get(spell_id)) if overrides is Dictionary else null
	var feat_id: int=(int(target.get("intParam",0))&65535) if type==4 else -1
	return SpellTargetDescriptor.for_spell(spell_id,rules.row("spells",spell_id),rules.text.tables.get("ranges",{}),override if override is Dictionary else {},feat_id)
# Replacing just the visual model keeps the caster. Reusing an object ID
# after a disclosure ends cannot transfer a latched preview to a new owner.
func target_preview_scope_current(world_caster: Variant=null) -> bool:
	if not _target_input_current(): return false
	if not SpellTargetVisual.alloy_output: return true
	return not _preview_caster.is_empty() and _preview_caster.id==actor_id \
		and _preview_caster.known==world_member_lifetime(actor_id) \
		and _preview_caster.native==actor().get("nativeLifetime") \
		and (world_caster==null or (world_caster.get("id")==actor_id \
			and world_caster.get("clientKnownLifetime")==_preview_caster.known \
			and world_caster.get("nativeLifetime")==_preview_caster.native))
func _retire_target_preview() -> void:
	_preview_caster.clear()
	SpellTargetVisual.reset(get_instance_id())
func _target_input_current() -> bool:
	if target.is_empty() or not objects.has(actor_id): return false
	if int(target.get("type",0))!=45: return true
	var mode: Variant=state.get("scriptTargeting")
	return mode is Dictionary and int(mode.get("version",-1))==int(target.get("version",-2)) \
		and int(mode.get("areaId",area_id))==area_id and int(mode.get("actorId",actor_id))==actor_id
func show_target_prompt(prompt: String) -> void:
	var order=action_pointer_order()
	if is_instance_valid(order):
		var type:=int(target.get("type",0))
		if type==45 and _target_input_current():
			var admitted_target:=target
			script_pointer_version=int(target.version)
			if not order.acquire_pointer(script_pointer,lose_script_pointer.bind(script_pointer_version)):
				if is_same(admitted_target,target) and not target.is_empty():cancel_target(false)
				return
		# Item/spell and CGuiCreatureActionTarget share this native slot.
		# Direct casts and immediate mode changes never reach the prompt.
		elif type in [1,2,3,4,6,7,10,40,41,44,DM_CREATOR_TARGET] and _target_input_current():
			var admitted_target:=target
			if not order.acquire_pointer(self,lose_local_target.bind(admitted_target)):
				if is_same(admitted_target,target) and not target.is_empty():cancel_target(false)
				return
		else:
			order.release_pointer(self)
			retire_script_pointer()
	var preview:=target_preview_descriptor()
	_preview_caster.clear()
	if SpellTargetVisual.alloy_output and not preview.is_empty():
		var known: Variant=world_member_lifetime(actor_id)
		if known!=null:
			_preview_caster={"id":actor_id,"known":known,"native":actor().get("nativeLifetime")}
		else:
			preview={}
	SpellTargetVisual.begin(preview,get_instance_id())
	show_notice(prompt)
	target_changed.emit(true)
func action_pointer_order() -> Object:
	return owner_ui.get("modal_order") if is_instance_valid(owner_ui) else null
func lose_local_target(previous: Dictionary) -> void:
	if is_same(previous,target):cancel_target(false)
func retire_script_pointer() -> void:
	script_pointer_version=-1
	var order=action_pointer_order()
	if is_instance_valid(order):order.release_pointer(script_pointer)
func lose_script_pointer(version: int) -> void:
	if version!=script_pointer_version:return
	if int(target.get("type",0))==45 and int(target.get("version",-1))==version:
		cancel_target(true)
	else:
		retire_script_pointer()
		report_script_target_cancel(version)
func report_script_target_cancel(version: int) -> void:
	if version<0 or closed or not is_instance_valid(owner_ui) or bool(owner_ui.get("closed")):return
	var mode: Variant=state.get("scriptTargeting")
	if mode is Dictionary and int(mode.get("version",-1))==version and int(mode.get("areaId",-1))==area_id and int(mode.get("actorId",-1))==actor_id:
		command({"kind":"native-script-target","version":version,"cancel":true,"targetId":INVALID,"position":[0,0,0]})
func begin_target(binding: Dictionary, from_cx_spell: bool=false) -> void:
	target=binding.duplicate(true); var type:=int(binding.get("type",0)); var id:=int(binding.get("intParam",0))
	if type in [6,7,40,41]:
		show_target_prompt("Choose a target for "+str(shortcut_row(binding).label)+" · Esc or right-click to cancel")
		return
	if type==10:
		show_target_prompt("Choose a creature to counterspell · Esc or right-click to cancel")
		return
	if type==3 and id==10: cancel_target(); command({"kind":"native-mode","modeId":2}); return
	if type==3 and id==22: cast_target(actor_id,Vector3.ZERO); return
	if type==4:
		var auxiliary:=int(binding.get("auxiliary",(id>>16)&65535))&65535; id&=65535
		var info:=feat_rules.feat(id)
		if info.is_empty(): cancel_target(); return
		if auxiliary==0 and FeatRadial.MODES.has(id): cancel_target(); command({"kind":"native-mode","modeId":FeatRadial.MODES[id]}); return
		target.spellId=feat_rules.target_spell(id,auxiliary)
		if int(info.targetSelf)!=0 and not confirm_self_cast("confirm_self_cast_feats"):
			cast_target(actor_id,Vector3.ZERO); return
	elif type in [2,44] and not from_cx_spell and not confirm_self_cast("confirm_self_cast_spells"):
		var mask:=Rules.number(Rules.cell(cast_target_spell(target),"TargetType"),0)&65535
		if mask in [1,5] or mask==9 and not inventory_targeting_active():
			var position: Array=actor().get("replicated",{}).get("position",[])
			var point:=Vector3(position[0],position[2],-position[1]) if position.size()==3 else Vector3.ZERO
			cast_target(actor_id,point); return
	elif type==1 and not confirm_self_cast("confirm_self_cast_items") and int(item_target_property(target).get("type",-1))==15:
		var spell:=cast_target_spell(target)
		var item: Dictionary=objects.get(int(target.get("itemId",-1)),{}).get("item",{})
		var base:=rules.row("baseitems",int(item.get("baseItem",-1)))
		var mask:=Rules.number(Rules.cell(spell,"TargetType"),0)&65535
		if not spell.is_empty() and not base.is_empty() and ((Rules.number(Rules.cell(base,"QBBehaviour"),0)&255)==2 or mask==1 or mask==9 and not inventory_targeting_active()):
			cast_target(actor_id,Vector3.ZERO); return
	elif type==3 and Rules.number(Rules.cell(rules.row("skills",id),"TargetType"),-1)==1:
		cast_target(actor_id,Vector3.ZERO); return
	var label := rules.title("spells", id) if from_cx_spell else str(shortcut_row(binding).label)
	show_target_prompt("Choose a target for "+label+" · Esc or right-click to cancel")
func cancel_target(notify_script: bool=false) -> void:
	var version:=int(target.get("version",-1)) if notify_script and int(target.get("type",0))==45 else -1
	var order=action_pointer_order()
	if is_instance_valid(order):order.release_pointer(self)
	retire_script_pointer()
	target.clear()
	if is_instance_valid(quickcast) and not quickcast.aiming.is_empty(): quickcast.retire_target()
	_retire_target_preview()
	clear_notice()
	target_changed.emit(false)
	if version>=0:report_script_target_cancel(version)
func _dm_hit_types(family: int) -> PackedInt32Array:
	# Placement accepts ground and trigger hits as points. Only item/trap
	# recipients carry object IDs. The first named placement also accepts
	# a creature's point until Shift placement clears target.initial.
	var kinds:=PackedInt32Array([2,7])
	kinds.append_array(_dm_recipient_types(family))
	if family in [12,15] and target.get("initial",false): kinds.append(5)
	return kinds
func dm_creator_hit_allowed(id: int,family: int) -> bool:
	var object: Dictionary=objects.get(id,{})
	var object_type:=2 if id<0 else int(object.get("objectType",0))
	if not _dm_hit_types(family).has(object_type):return false
	if id<0 or object_type==7:return true
	if family in [6,7]:return dm_recipient_lifetime(id,family)>0
	return object_type==5 and int(object.get("areaId",-1))==area_id and not object.get("replicationRemoved",false) and not object.get("destroyed",false)
func _target_spell_mask() -> int:
	if int(target.get("type",0)) not in [1,2,4,44]:return 0
	return Rules.number(Rules.cell(cast_target_spell(target),"TargetType"),0)&65535
func _target_property_type() -> int:
	return int(item_target_property(target).get("type",-1)) if int(target.get("type",0))==1 else -1
func target_allowed_types() -> PackedInt32Array:
	# This is the active binding's kind list. The pointer lease, script
	# version and individual object checks still govern each actual action.
	if target.is_empty():return PackedInt32Array()
	if int(target.get("type",0))==DM_CREATOR_TARGET:return _dm_hit_types(int(target.objectType))
	return Cursor.target_types(target,_target_spell_mask(),_target_property_type())
func target_cursor(id: int,has_ground: bool=false) -> Dictionary:
	if int(target.get("type",0))==DM_CREATOR_TARGET:
		var family:=int(target.objectType)
		var valid: bool=has_ground and dm_placement_current(int(target.requestId)) and dm_creator_hit_allowed(id,family)
		return {"valid":valid,"id":47 if valid else 27,"centered":false,"allow_pressed":true}
	if target.is_empty(): return {}
	var object: Dictionary=objects.get(id,{})
	var kind:=int(object.get("objectType",2 if has_ground else 0))
	return Cursor.target(target,kind,id==actor_id,_target_spell_mask(),_target_property_type())
func cast_target(id: int,point: Vector3) -> void:
	if target.is_empty(): return
	var binding:=target.duplicate(); var type:=int(binding.get("type",0))
	if type in [6,7,40,41]:
		if not target_cursor(id).get("valid",false):return
		cancel_target()
		if type==40:command({"kind":"examine","targetId":id})
		elif type==41:command({"kind":"native-barter","operation":"start","targetId":id})
		else:command({"kind":"interact","targetId":id,"action":"conversation.start" if type==6 else "combat.attack"})
		return
	if type==10:
		if not target_cursor(id).get("valid",false): return
		cancel_target(); command({"kind":"native-activity","activityId":int(binding.intParam),"targetId":id}); return
	if type==45:
		var kind:=int(objects.get(id,{}).get("objectType",2))
		if not target_allowed_types().has(kind): show_notice("Choose a valid target for the server action."); return
		cancel_target(false); command({"kind":"native-script-target","version":int(binding.version),"targetId":INVALID if id<0 else id,"position":[point.x,-point.z,point.y]}); return
	if type==3 and (not objects.has(id) or not target_allowed_types().has(int(objects[id].get("objectType",0)))): show_notice("Choose a valid target for this skill."); return
	var quickcast_request := quickcast.cast_receipt(binding) if type==2 and binding.has("quickcastId") and is_instance_valid(quickcast) else -1
	cancel_target()
	if quickcast_request == -2: return
	var message:={"kind":"native-item-ability" if type==1 else "native-cast" if type==2 else "native-spell-like" if type==44 else "native-feat" if type==4 else "native-skill","targetId":INVALID if id<0 else id,"position":[point.x,-point.z,point.y]}
	if type==1: message.itemId=int(binding.itemId); message.propertyIndex=int(binding.intParam)&255; message.variant=(int(binding.intParam)>>16)&255
	elif type in [2,44]: message.spellId=int(binding.intParam); message.classIndex=int(binding.get("classIndex",0)); message.domainLevel=int(binding.get("domainLevel",0)); message.metamagic=int(binding.get("metamagic",0)); message.casterLevel=int(binding.get("domainLevel",0)); message.spontaneous=int(binding.get("spontaneous",0))
	elif type==4: message.featId=int(binding.intParam)&65535; message.auxiliary=int(binding.get("auxiliary",(int(binding.intParam)>>16)&65535))
	else: message.packedSkill=int(binding.intParam); message.position=[0,0,0]
	if quickcast_request>=0: message.requestId=quickcast_request
	command(message)
func world_click(hit: Dictionary) -> bool:
	if target.is_empty(): return false
	if int(target.get("type",0))==DM_CREATOR_TARGET:return dm_placement_world_click(hit)
	var cursor:=target_cursor(int(hit.get("id",-1)),not hit.is_empty())
	if not cursor.get("valid",false): show_notice("Choose a valid target for this action."); return true
	cast_target(int(hit.get("id",-1)),hit.get("position",Vector3.ZERO)); return true
func input_request(message: Dictionary) -> void:
	var kind:=str(message.kind)
	if is_instance_valid(alloy_menu) and (kind.begins_with("radial-") or kind=="item-radial-shortcut"): return
	if not is_instance_valid(book) and (kind.begins_with("book-") or kind.begins_with("spellbook-") or kind=="quickbar-assign"): return
	if kind.begins_with("quickbar-") and not owner_ui.tables_ready: return
	match kind:
		"sheet-open","sheet-page":
			if kind=="sheet-page" and (not sheet.wanted or message.has("viewId") and int(message.viewId)!=sheet.view_id):return
			if kind=="sheet-open" and sheet_context.is_empty() and owner_ui.alloy_party:
				if not sheet.wanted:return
				if not _begin_self_sheet():
					_self_sheet.clear();signatures.erase("sheet");sheet.reset()
					return
			var scope:=sheet_request_scope()
			if scope.is_empty():
				retire_sheet_target()
				return
			sheet.page=int(message.get("page",0)); command({"kind":"native-panel","panel":"character","open":true,"page":sheet.page}.merged(scope)); refresh_sheet()
		"sheet-close":
			var scope:=sheet_request_scope()
			if not scope.is_empty():command({"kind":"native-panel","panel":"character","open":false}.merged(scope))
			sheet_context.clear();_self_sheet.clear();signatures.erase("sheet")
		"sheet-select": inspect_sheet_entry(message)
		"spellbook-open","spellbook-query":
			book_class=int(message.get("classIndex",book_class)); book_level=int(message.get("level",book_level)); book_meta=int(message.get("metamagic",book_meta)); family_path.clear(); family_domain=false; refresh_book()
		"book-family":
			if int(message.viewId)==book.view_id and book.rows.has(int(message.entryId)):
				var entry: Dictionary=book.rows[int(message.entryId)]; book_class=int(entry.classIndex); book_level=int(entry.level); book_meta=int(entry.metamagic); family_domain=bool(entry.get("domain",false)); family_path.append(int(entry.spellId)); refresh_book()
		"book-family-back":
			if int(message.get("viewId",-1))==book.view_id and not family_path.is_empty():
				family_path.pop_back()
				if family_path.is_empty(): family_domain=false
				refresh_book()
		"book-family-close":
			if int(message.get("viewId",-1))==book.view_id: family_path.clear(); family_domain=false; refresh_book()
		"book-inspect":
			if int(message.viewId)==book.view_id and book.rows.has(int(message.entryId)): book.receive({"kind":"book-description","viewId":book.view_id,"entryId":message.entryId,"rich":rules.description("spells",int(book.rows[int(message.entryId)].spellId))})
		"book-activate":
			if not book.loadouts.active() and int(message.viewId)==book.view_id and book.rows.has(int(message.entryId)) and book.rows[int(message.entryId)].canCast: activate(book.rows[int(message.entryId)].binding)
		"book-tools-open","book-search","book-search-jump","book-loadout-save","book-loadout-apply": book_tools_request(message)
		"book-quickcast-open":
			if is_instance_valid(quickcast) and book.main_window_wanted(): quickcast.open_panel()
		"book-prepare","book-clear":
			if not book.loadouts.active(): prepare_spell(message)
		"quickbar-activate":
			var index:=int(message.index)
			if int(message.quickbarId)!=quickbar.quickbar_id or index<0 or index>=quick_bindings.size(): return
			# The accepted header can change a binding before its control is redrawn.
			var accepted: Array=state.get("quickbar",quick_bindings)
			if index<accepted.size() and accepted[index]==quick_bindings[index]: activate(quick_bindings[index],index)
		"quickbar-clear":
			if int(message.quickbarId)==quickbar.quickbar_id: assign(int(message.index),{"type":0})
		"quickbar-move":
			if int(message.quickbarId) == quickbar.quickbar_id:
				swap_quickbar_slots(int(message.sourceIndex), int(message.index))
		"quickbar-assign":
			if not book.loadouts.active() and int(message.viewId)==book.view_id and book.rows.has(int(message.entryId)) and book.rows[int(message.entryId)].canDrag: assign(int(message.index),book.rows[int(message.entryId)].binding)
		"sheet-assign":
			if int(message.viewId)==sheet.view_id and (not owner_ui.alloy_party or current_sheet_target()==actor_id):
				for entry in sheet.state.entries:
					if int(entry.entryId)==int(message.entryId) and entry.canDrag: assign(int(message.index),entry.binding)
		"inventory-shortcut":
			if int(message.viewId)==owner_ui.inventory.ui.view_id and owner_ui.inventory.views.has(int(message.entryId)): assign(int(message.index),{"type":1,"itemId":owner_ui.inventory.views[int(message.entryId)].row.itemId,"intParam":16711935})
		"journal-open":
			var opening_lifetime: Variant=message.get("journalLifetime")
			if not closed and objects.has(actor_id) and opening_lifetime is int and opening_lifetime>0 and journal.wanted and opening_lifetime==journal.journal_lifetime:
				command({"kind":"native-panel","panel":"journal","open":true,"journalLifetime":journal.journal_lifetime}); refresh_journal(int(message.get("page",0)))
		"journal-page":
			if journal.wanted and int(message.get("viewId",-1))==journal.view_id: refresh_journal(int(message.get("page",0)))
		"journal-close":
			var closing_lifetime: Variant=message.get("journalLifetime")
			if not closed and objects.has(actor_id) and closing_lifetime is int and closing_lifetime>0 and not journal.wanted and closing_lifetime==journal.journal_lifetime:
				command({"kind":"native-panel","panel":"journal","open":false,"journalLifetime":journal.journal_lifetime})
		"players-open": refresh_players()
		"players-attitude":
			if int(message.viewId)==players.view_id and int(message.entryId)>=0 and int(message.entryId)<players.rows.size():
				var player: Dictionary=players.rows[int(message.entryId)]
				command({"kind":"native-player-attitude","playerId":player.playerId,"targetId":player.characterId,"likes":message.likes})
		"map-open": refresh_map(true)
		"radial-select": radial_select(message)
		"radial-back":
			if int(message.get("requestId",-1))==radial.request_id and int(message.get("menuId",-1))==radial.menu_id and radial_stack.size()>1: radial_stack.pop_back(); show_radial(radial_stack[-1])
		"radial-shortcut":
			if can_radial_shortcut(message) and radial_entries.has(int(message.slot)): assign(int(message.index),radial_entries[int(message.slot)].binding)
		"item-radial-shortcut":
			var source: Dictionary=message.duplicate(); source.kind="item-radial-entry"
			var binding: Dictionary=owner_ui.inventory.item_context.binding(source)
			if int(message.get("quickbarId",-1))==quickbar.quickbar_id and not binding.is_empty(): assign(int(message.index),binding)
		"radial-cancel":
			if int(message.get("requestId",-1))==radial.request_id:
				radial_stack.clear(); pending_shortcuts.clear(); shortcut_context.clear(); world_context.clear()
func prepare_spell(message: Dictionary) -> void:
	if not is_instance_valid(book): return
	if int(message.get("viewId",-1))!=book.view_id or not book.rows.has(int(message.entryId)): return
	var entry: Dictionary=book.rows[int(message.entryId)]
	if not book.wanted or not bool(book.state.get("prepared",false)) or int(entry.spellId)<0 or bool(entry.get("pending",false)): return
	if message.kind=="book-clear" and not book.state.memory.any(func(row):return int(row.entryId)==int(entry.entryId)): return
	var destination: Dictionary=book.rows.get(int(message.get("destinationId",-1)),{})
	for row in [entry,destination]:
		if not row.is_empty() and int(row.get("slot",-1))>=0:
			var actual:=Preparation.slot(actor(),row)
			var expected: Array=[-1,0,false] if int(row.spellId)<0 else [int(row.spellId),int(row.metamagic),bool(row.domain)]
			if actual.is_empty() or actual.slice(0,3)!=expected:
				refresh_book(); book.notice.text="Spell preparations changed on the server. Select the current slot and try again."; return
	if message.has("destinationId") and (destination.is_empty() or int(destination.get("slot",-1))<0): return
	if not destination.is_empty() and (int(destination.classIndex)!=int(entry.classIndex) or int(destination.level)!=int(entry.level)): return
	var slot:=int(destination.get("slot",entry.get("slot",-1)))
	if slot<0 and message.kind!="book-clear":
		for candidate in book.state.memory:
			if int(candidate.spellId)<0 and not candidate.get("pending",false) and int(candidate.level)==int(entry.level) and int(candidate.classIndex)==int(entry.classIndex): slot=int(candidate.slot); destination=candidate; break
	if slot<0: book.notice.text="No available preparation slot at this spell level."; return
	if destination.is_empty() and message.kind!="book-clear": destination=entry
	var plan:=Preparation.plan(entry,destination,message.kind=="book-clear",rules.meta_cost)
	if not str(plan.error).is_empty(): book.notice.text=plan.error; return
	var result:=preparation.submit(actor(),[generation,area_id,actor_id],plan.writes,Time.get_ticks_msec())
	if not str(result.error).is_empty(): book.notice.text=result.error; return
	for value in result.requests: command(value)
	if not result.requests.is_empty(): refresh_book()
func refresh_journal(page: int=0) -> void:
	serial+=1; var entries: Array=[]; var data: Dictionary=state.get("journal",{})
	journal_frame.observe()
	var engine_text: bool=journal.alloy_inputs!=null
	if page<2: entries=journal_frame.model.rows(page,owner_ui.text,actor_id,(journal_frame.minutes_per_hour*1440000)&0xffffffff,engine_text)
	elif page==3:
		for entry in data.get("worldEntries",[]):
			var source: Dictionary=entry[1] if entry is Array else entry; var row:=source.duplicate(true)
			row.key="world:"+str(entry[0] if entry is Array else source.get("id",0))
			var title: Dictionary=source.get("title",{"text":str(source.get("tag","Journal entry"))})
			var description: Dictionary=source.get("description",{"strRef":source.get("strRef",-1)})
			row.title=owner_ui.text.resolve(title,actor_id) if engine_text else owner_ui.text.rich(title,actor_id)
			row.description=owner_ui.text.resolve(description,actor_id) if engine_text else owner_ui.text.rich(description,actor_id)
			entries.append(row)
	journal.receive({"kind":"journal-view","viewId":serial,"page":page,"entries":entries,"loaded":data.get("loaded",false)})
func refresh_players() -> void:
	serial+=1; var rows: Array=[]
	rows=players_frame.rows()
	players.receive({"kind":"players-view","viewId":serial,"rows":rows})
func refresh_map(reopening: bool=false) -> void:
	var area: Dictionary=state.get("area",{}); var exploration: Array=actor().get("playerState",{}).get("mapExploration",{}).get(str(area_id),[])
	var area_changed:=changed("map-area",[area_id,area.get("width",0),area.get("height",0),area.get("tileset",""),area.get("tiles",[])])
	var rebuild: bool=area_changed or area_map.view_id<0
	if rebuild:
		map_jobs.clear(); map_queue.clear(); map_tile_queued.clear(); map_set_job=-1; map_definition.clear()
		serial+=1; map_view=serial; map_cells=[]
		for tile in area.get("tiles",[]): map_cells.append(map_cells.size())
		var controls:={"pin":map_cells.size(),"hilite":map_cells.size()+1,"down":map_cells.size()+2,"player":map_cells.size()+3}
		area_map.receive({"kind":"map-view","viewId":map_view,"width":int(area.get("width",0)),"height":int(area.get("height",0)),"cells":map_cells,"controls":controls})
		if not party.alloy_party:
			for definition in [["pin","CTL_MAP_PIN","up"],["hilite","CTL_MAP_PIN","hilite"],["down","CTL_MAP_PIN","down"],["player","CTL_MAP_XMARKER","up"]]:
				map_queue.append({"index":controls[definition[0]],"model":definition[1],"clip":definition[2],"overrides":{},"turn":0})
		signatures.erase("map-exploration")
	elif reopening:
		# A fresh input lifetime leaves the area's prepared tiles and layout intact.
		serial+=1; map_view=serial; area_map.view_id=map_view
	if not party.alloy_party and (rebuild or reopening) and map_set_job<0 and map_definition.is_empty():
		map_set_job=art.assets.request(str(area.get("tileset","")),2013,"bytes")
	var pins:=map_pins(area,exploration)
	if changed("map-exploration",[exploration,pins]):
		var exploration_changed: bool=area_map.board.explored!=exploration
		area_map.receive({"kind":"map-state","viewId":map_view,"explored":exploration,"pins":pins})
		if exploration_changed and not party.alloy_party: prepare_map_level(map_frame.level)
	refresh_map_marker()

func refresh_map_marker() -> void:
	var received: Dictionary = actor().get("replicated", {})
	var pose: Array = received.get("position", [])
	if pose.size() == 3:
		var board = area_map.board
		board.point = map_point(pose, state.get("area", {}))
		var direction: Vector3=preload("res://systems/network_motion.gd").facing(received.get("orientation",[0,1,0]))
		board.heading=rad_to_deg(atan2(-direction.x,direction.y))
		board.queue_redraw()
func map_point(position: Array,area: Dictionary) -> Array:
	return [(float(position[0])/10.0-float(area.get("width",0))/2.0)*0.16,(float(position[1])/10.0-float(area.get("height",0))/2.0)*0.16] if position.size()>=2 else []
func map_pins(area: Dictionary,explored: Array) -> Array:
	var entries: Dictionary={}; var result: Array=[]; var width:=int(area.get("width",0))
	for pin in area.get("mapPins",[]): entries["0:"+str(pin.get("id",entries.size()))]={"type":0,"reference":int(pin.get("id",0))&0xffffffff,"value":pin}
	for entry in state.get("mapPins",[]):
		var pin: Dictionary=entry[1] if entry is Array else entry
		if int(pin.get("areaId",area_id))==area_id:
			var reference:=int(pin.get("id",entry[0] if entry is Array else entries.size()))&0xffffffff; entries["0:"+str(reference)]={"type":0,"reference":reference,"value":pin}
	for pin in area.get("playerMapPins",[]):
		var reference:=int(pin.get("index",entries.size()))&0xffffffff; entries["1:"+str(reference)]={"type":1,"reference":reference,"value":pin}
	for key in entries:
		var entry: Dictionary=entries[key]; var pin: Dictionary=entry.value
		var position: Array=pin.get("position",[])
		if position.size()<2: continue
		var x:=floori(float(position[0])/10.0); var y:=floori(float(position[1])/10.0); var index:=y*width+x
		var visible: bool=Rules.flag(pin.get("enabled",true)) and x>=0 and x<width and y>=0 and y<int(area.get("height",0)) and index<explored.size() and int(explored[index])==1
		var source: Variant=pin.get("name",pin.get("text",{}))
		result.append({"key":key,"type":entry.type,"reference":entry.reference,"viewId":map_view,"scope":[generation,area_id,actor_id],"position":position.duplicate(),"text":owner_ui.text.raw(source),"visible":visible,"point":map_point(position,area),"rich":owner_ui.text.rich(source,actor_id)})
	return map_frame.apply_overlays(result) if is_instance_valid(map_frame) else result
func map_prepared(id: int,result: Dictionary) -> void:
	if closed or id!=map_set_job or area_map.view_id!=map_view: return
	map_set_job=-1
	if not str(result.error).is_empty(): area_map.note.text="Map artwork unavailable: "+str(result.error); return
	map_definition=preload("res://systems/native_data/area_definition.gd").new().parse_set(result.bytes.get_string_from_utf8())
	prepare_map_level(map_frame.level)
func prepare_map_level(level: int) -> void:
	if map_definition.is_empty() or area_map.view_id!=map_view or level<0 or level>2: return
	var area: Dictionary=state.get("area",{}); var tiles: Array=map_definition.get("tiles",[])
	var exploration: Array=actor().get("playerState",{}).get("mapExploration",{}).get(str(area_id),[])
	for index in area.get("tiles",[]).size():
		var key:=str(level)+":"+str(index)
		if map_tile_queued.has(key) or index>=exploration.size() or int(exploration[index])!=1: continue
		var tile: Dictionary=area.tiles[index]; var fields: Dictionary=tile.get("fields",{}); var tile_id:=int(fields.get("14",tile.get("id",0))); var turn:=int(fields.get("24",tile.get("orientation",0)))
		if tile_id<0 or tile_id>=tiles.size(): continue
		var raster:=str(tiles[tile_id].get("fields",{}).get("ImageMap2D","")).left(16)
		if raster.is_empty() or raster=="****": continue
		map_tile_queued[key]=true
		map_queue.append({"index":index,"bank":level,"model":preload("res://systems/native_data/area_map_layout.gd").ICONS[level],"clip":"","overrides":{"gui_replace01":raster},"turn":turn})
func pump_map_art() -> void:
	if map_queue.is_empty() or closed or not area_map.wanted or area_map.view_id!=map_view or art.models.pending.size()>=80: return
	for count in mini(2,map_queue.size()):
		var job: Dictionary=map_queue.pop_front(); var key: String=art.request_model(str(job.model),str(job.clip),job.overrides,int(job.turn))
		if key.is_empty(): area_map.note.text="Some installed map artwork could not be loaded."; continue
		if not map_jobs.has(key): map_jobs[key]=[]
		map_jobs[key].append({"index":job.index,"bank":int(job.get("bank",-1))})
		if art.textures.has(key): map_art_ready(key,art.textures[key],art.bounds.get(key,{}))
func map_art_ready(key: String,texture: Texture2D,bounds: Dictionary) -> void:
	if closed or area_map.view_id!=map_view or not map_jobs.has(key) or bounds.is_empty(): return
	# Jobs belong to the area's tile data. A fresh input lifetime can reuse them.
	for job in map_jobs[key]:
		var image: Dictionary={"texture":texture,"min":bounds.min,"max":bounds.max}; var bank:=int(job.get("bank",-1))
		if bank>=0:
			var pixels: int=preload("res://systems/native_data/area_map_layout.gd").PIXELS[bank]
			if not area_map.board.tile_banks.has(pixels): area_map.board.tile_banks[pixels]={}
			area_map.board.tile_banks[pixels][int(job.index)]=image
		if bank in [-1,1]: area_map.board.art[int(job.index)]=image
	map_jobs.erase(key); area_map.board.queue_redraw()
func entry(slot: int,label: String,action: String,icon: String="",extra: Dictionary={}) -> Dictionary:
	var value:={"slot":slot,"label":label,"action":action,"icon":icon,"submenu":extra.has("children") or extra.has("menu"),"disabled":false,"canDrag":extra.has("binding"),"uses":null}; value.merge(extra,true); return value
func player_target(id: int) -> bool:
	for entry in state.get("players",[]):
		var player: Dictionary=entry[1] if entry is Array else entry
		if int(player.get("objectId",-1))==id or int(player.get("character",{}).get("id",-1))==id: return true
	return false
func world_member_lifetime(id: int) -> Variant:
	var source: Variant=objects.get(id)
	if not source is Dictionary or source.get("id")!=id or source.get("objectType")!=5 or source.get("areaId")!=area_id or source.get("replicationRemoved")==true or source.get("destroyed")==true:return null
	var lifetime: Variant=source.get("clientKnownLifetime")
	return int(lifetime) if CreatureRadial.integer(lifetime,9007199254740991) and lifetime>0 else null
func capture_world_scope(id: int) -> Dictionary:
	var actor_lifetime: Variant=world_member_lifetime(actor_id);var target_lifetime: Variant=world_member_lifetime(id)
	if closed or actor_lifetime==null or target_lifetime==null:return {}
	return {"owner":get_instance_id(),"generation":generation,"area":area_id,"actor":actor_id,"target":id,"actorLifetime":actor_lifetime,"targetLifetime":target_lifetime}
func radial_door_open(source: Dictionary) -> bool:
	return preload("res://systems/native_data/object_animation.gd").door_state(source.get("replicated",{}))>0
func world_action_target(id: int) -> Dictionary:
	if id<0:return {"ground":true}
	var source: Variant=objects.get(id)
	if not source is Dictionary or source.get("id")!=id or source.get("areaId",area_id)!=area_id or source.get("replicationRemoved")==true or source.get("destroyed")==true:return {}
	var kind:=int(source.get("objectType",-1))
	if kind not in [5,6,7,9,10]:return {}
	if kind==6 and source.get("equipmentOwnerId")!=null:return {}
	# Retain only identity and state that affects these actions. Movement,
	# hover animation and changes on other rows must not retire a submenu.
	var result:={"type":kind,"area":source.get("areaId"),"lifetime":source.get("clientKnownLifetime"),"native":source.get("nativeLifetime")}
	if kind in [6,7,9]:
		result.eligible=preload("res://systems/native_interaction_policy.gd").eligible(source,area_id)
	if kind==10:result.open=radial_door_open(source)
	return result
func world_scope_valid() -> bool:
	if world_context.is_empty():return true
	if closed or world_context.get("owner")!=get_instance_id() or world_context.get("generation")!=generation or world_context.get("area")!=area_id or world_context.get("actor")!=actor_id or world_context.get("target")!=radial_target:
		return false
	if world_context.has("actionTarget"):
		return world_context.actionTarget.get("eligible",true) and world_action_target(actor_id)==world_context.actionActor and world_action_target(radial_target)==world_context.actionTarget
	if world_member_lifetime(actor_id)!=world_context.get("actorLifetime") or world_member_lifetime(radial_target)!=world_context.get("targetLifetime"):
		return false
	if not world_context.get("ownedAssociate",false):
		return true
	# Losing ownership does not end the disclosed creature's lifetime.
	var permission:=PlayerIdentity.permission(state.get("gameMasterPermission"))
	var admission:=AssociateCreatureRadial.admission(actor(),objects[radial_target],{"dmPermission":permission.permission if permission.available else null})
	return admission.available and admission.owned
func can_radial_shortcut(data: Dictionary) -> bool:
	if not is_instance_valid(radial): return false
	if not world_context.is_empty() and not world_scope_valid():retire_current_radial(radial.request_id);return false
	var value: Variant=radial_entries.get(int(data.get("slot",-1)))
	if value is Dictionary and not QuickbarAssociates.entry_valid(self,value):retire_current_radial(radial.request_id);return false
	return radial.can_shortcut(data)
func owned_associate_creature(object:Dictionary,portrait:String,origin:String,point:Vector2) -> bool:
	var permission:=PlayerIdentity.permission(state.get("gameMasterPermission"))
	if permission.available and permission.permission:return false # DM contexts remain separate.
	var master:Variant=object.get("replicated",{}).get("master")
	if CreatureRadial.integer(master,4294967295) and int(master)!=actor_id:return false
	var missing:Array=[]
	if not permission.available:missing.append("connection.permission")
	if not CreatureRadial.integer(master,4294967295):missing.append("clicked.replicated.master")
	var scope:=capture_world_scope(radial_target)
	if scope.is_empty():missing.append("current-creature-disclosure-lifetime")
	associate_creature_radial.rules=rules
	var model:=associate_creature_radial.project(actor(),object,{"dmPermission":permission.permission if permission.available else null})
	for key in model.missing:
		if not missing.has(key):missing.append(key)
	if not missing.is_empty() or not model.available:
		world_radial_coverage={"coverage":"owned-associate-context-unavailable","origin":origin,"missing":missing,"pending":model.pending};cancel();return true
	scope.ownedAssociate=true
	world_context=scope
	world_radial_coverage={"coverage":model.coverage,"origin":origin,"missing":[],"pending":[],"permissionSource":permission.source}
	_open_root({"title":owner_ui.text.name(null,radial_target),"entries":model.entries,"center":portrait,"portraitCenter":true},point,MenuRoot.CREATURE)
	return true
func normal_other_creature(object: Dictionary,portrait: String,point: Vector2) -> bool:
	# Only the proved world-origin normal993790 path is specialized here.
	# Portraits, owned associates and DM roots retain separate source owners.
	var permission: Dictionary=PlayerIdentity.permission(state.get("gameMasterPermission"))
	if permission.available and permission.permission:
		world_radial_coverage={"coverage":"legacy-dm-context-unaccepted","missing":[],"pending":["dm-root"]};return false
	var missing: Array=[]
	if not permission.available:missing.append("connection.permission")
	var master: Variant=object.get("replicated",{}).get("master")
	if not CreatureRadial.integer(master,4294967295):missing.append("clicked.replicated.master")
	elif permission.available and int(master)==actor_id:
		world_radial_coverage={"coverage":"legacy-owned-associate-unaccepted","missing":[],"pending":["owned-associate-root"]};return false
	var context: Dictionary=PlayerIdentity.normal_context(state,radial_target)
	for key in context.missing:
		if not missing.has(key):missing.append(key)
	var scope: Dictionary=capture_world_scope(radial_target)
	if scope.is_empty():missing.append("current-creature-disclosure-lifetime")
	if not missing.is_empty():
		world_radial_coverage={"coverage":"normal-other-context-unavailable","missing":missing,"pending":[]};cancel();return true
	context.skills={"0":rules.skill_admission(actor(),0),"13":rules.skill_admission(actor(),13)}
	other_creature_radial.rules=rules
	var model: Dictionary=other_creature_radial.project(actor(),object,context)
	world_context=scope
	world_radial_coverage={"coverage":model.coverage,"missing":model.missing.duplicate(),"pending":model.pending.duplicate(),"permissionSource":permission.source,"playerSource":context.playerLookup.source}
	var center: String=portrait if model.portrait and not portrait.is_empty() else "ir_examine"
	_open_root({"title":owner_ui.text.name(null,radial_target),"entries":model.entries,"center":center,"portraitCenter":model.portrait and not portrait.is_empty()},point,MenuRoot.CREATURE)
	return true
func open_keyboard_self_radial() -> void:
	if not owner_ui.presentation_admitted or actor().is_empty() or not target.is_empty(): return
	if is_instance_valid(owner_ui.modal_order) and owner_ui.modal_order.has_live_top(): return
	if radial_active() or owner_ui.inventory.item_context.active(): return
	var chat_wheel=owner_ui.chat_skin.context if is_instance_valid(owner_ui.chat_skin) else null
	if is_instance_valid(chat_wheel) and chat_wheel.active: return
	# Action62 establishes the logical center before invoking the creature menu.
	var viewport:=get_viewport()
	var point:=(viewport.get_visible_rect().size*0.5).floor()
	if not owner_ui.mouse_cursor.hardware_enabled:
		owner_ui.mouse_cursor.anchor_software_pointer(point)
	elif DisplayServer.get_name()!="headless" and get_window().has_focus() and Input.mouse_mode==Input.MOUSE_MODE_VISIBLE:
		viewport.warp_mouse(point)
	open_radial({"id":actor_id,"origin":"keyboard"},point)

func open_radial(hit: Dictionary,point: Vector2) -> void:
	if not target.is_empty(): cancel_target(); return
	if actor().is_empty():return
	var origin:=str(hit.get("origin","world"))
	if origin not in ["world","portrait","keyboard"]:return
	if origin=="world":
		var clicked_id:=int(hit.get("id",-1));var clicked: Dictionary=objects.get(clicked_id,{})
		var source_kind: String="ground" if clicked_id<0 else {7:"trigger",5:"creature",6:"item",9:"placeable",10:"door"}.get(int(clicked.get("objectType",-1)),"")
		var world_point: Variant=hit.get("position",Vector3.ZERO)
		if source_kind.is_empty() or not world_point is Vector3 or not world_point.is_finite():return
		var access=owner_ui.get("gui_panel_access")
		if not is_instance_valid(access) or not access.context_attempt(source_kind,INVALID if clicked_id<0 else clicked_id,Vector3(world_point.x,-world_point.z,world_point.y)):return
	# Portrait851020 and keyboard Action62 use their own admission rules.
	retire_shortcut_context(false)
	world_radial_coverage.clear()
	owner_ui.inventory.item_context.cancel()
	radial_target = int(hit.get("id", -1))
	radial_position = hit.get("position", Vector3.ZERO)
	radial_stack.clear()
	pending_shortcuts.clear()
	var object: Dictionary = objects.get(radial_target, {})
	var kind := int(object.get("objectType", 0))
	if is_instance_valid(radial):
		var drawer_context := "%s:%d" % [origin, kind]
		if radial_target == actor_id:
			drawer_context = "self"
		elif radial_target < 0:
			drawer_context = "world:ground"
		radial.set_drawer_context(drawer_context)
		radial.open_at(point, radial_target, radial_position, false, origin == "keyboard")
	var entries: Array = []
	var portrait:=rules.portrait(object) if is_instance_valid(radial) and kind==5 else ""
	if origin=="portrait" and kind!=5:
		var permission:=PlayerIdentity.permission(state.get("gameMasterPermission"))
		if not permission.available or not permission.permission:
			world_radial_coverage={"coverage":"portrait-canonical-creature-unavailable","missing":["clicked.canonical-creature"],"pending":[]};cancel();return
	if origin in ["world","portrait"] and kind==5 and radial_target!=actor_id and owned_associate_creature(object,portrait,origin,point):return
	if origin=="world" and kind==5 and radial_target!=actor_id and normal_other_creature(object,portrait,point):return
	var action_actor:=world_action_target(actor_id)
	var action_target:=world_action_target(radial_target)
	if action_actor.get("type")!=5 or action_target.is_empty():
		cancel();return
	world_context={"owner":get_instance_id(),"generation":generation,"area":area_id,"actor":actor_id,"target":radial_target,"actionActor":action_actor,"actionTarget":action_target}
	if radial_target==actor_id:
		creature_radial.rules=rules
		var model:=creature_radial.normal_self(actor(),{"partyOwnerPresent":is_instance_valid(party)})
		world_radial_coverage={"coverage":model.coverage,"origin":origin,"missing":model.missing,"pending":model.pending}
		_open_root({"title":owner_ui.text.name(null,radial_target),"entries":model.entries,"center":portrait if not portrait.is_empty() else "ir_examine","portraitCenter":not portrait.is_empty()},point,MenuRoot.CREATURE,origin=="keyboard")
		return
	if kind==5: entries.append(entry(3,"Special attacks","branch","ir_xattack",{"menu":{"kind":"world-attacks"}} if is_instance_valid(alloy_menu) else {"children":special_attacks()}))
	if radial_target<0:
		entries.append(entry(1,"Cast spell","branch","ir_cast",{"menu":{"kind":"spell-root"}} if is_instance_valid(alloy_menu) else {"children":spell_branches()})); entries.append(entry(6,"Special abilities","branch","ir_xability",{"menu":{"kind":"abilities"}}))
		entries.append(entry(2,"Move to","move","ir_moveto"))
	else:
		entries.append(entry(0,"Examine","examine","ir_examine"))
		if kind==5:
			entries.append(entry(7,owner_ui.text.raw({"strRef":0x107}),"barter","ir_barter") if player_target(radial_target) else entry(7,"Talk","interact","ir_dialog",{"interaction":"conversation.start"})); entries.append(entry(2,"Attack","interact","ir_attack",{"interaction":"combat.attack"}))
			if int(object.get("replicated",{}).get("master",-1))==actor_id: entries.append(entry(5,"Companion commands","branch","IR_COMMAND",{"menu":{"kind":"party-commands"}} if is_instance_valid(alloy_menu) else {"children":party_commands(radial_target)}))
		elif kind==10:
			var open:=radial_door_open(object)
			entries.append(entry(2,"Close" if open else "Open","interact","ir_use",{"interaction":"door.close" if open else "door.open"}))
		elif kind==9: entries.append(entry(2,"Use","interact","ir_use",{"interaction":"object.use"}))
		elif kind==6: entries.append(entry(2,"Pick up","pickup","ir_pickup"))
		entries.append(entry(1,"Cast spell","branch","ir_cast",{"menu":{"kind":"spell-root"}} if is_instance_valid(alloy_menu) else {"children":spell_branches()})); entries.append(entry(6,"Special abilities","branch","ir_xability",{"menu":{"kind":"abilities"}}))
	var root_kind: int={5:MenuRoot.CREATURE,6:MenuRoot.ITEM,9:MenuRoot.PLACEABLE,10:MenuRoot.DOOR}.get(kind,MenuRoot.PLAIN)
	if kind==7 and object.get("replicated",{}).get("isTrap",false): root_kind=MenuRoot.TRAP
	_open_root({"title":owner_ui.text.name(null,radial_target) if radial_target>=0 else "Ground","entries":entries,"center":portrait if not portrait.is_empty() else "ir_examine","portraitCenter":not portrait.is_empty()},point,root_kind)
func party_commands(id: int=-1) -> Array:
	var result: Array=[]
	for row in PARTY_COMMANDS: result.append(entry(result.size(),str(row[1]),"power",str(row[2]),{"handler":"creature:chat","binding":{"type":42,"intParam":int(row[0])}}))
	if id>=0:
		var type:=int(objects.get(id,{}).get("replicated",{}).get("field908",0))
		for command_id in [-9] if type==2 else [-8] if type==3 else [-18,-19,-20] if type==1 else []:
			var description: Array={-8:["Unsummon","IFE_NOFAMILIAR"],-9:["Unsummon","IFE_NOFAMILIAR"],-18:["Unlock","IR_UNLOCK"],-19:["Inventory","IR_INVENTORY"],-20:["Disarm trap","IR_HAND_TRAP"]}[command_id]
			result.append(entry(result.size(),str(description[0]),"power",str(description[1]),{"binding":{"type":39,"intParam":command_id,"associateType":1,"associateId":id}}))
		if type==3: result.append(entry(result.size(),"Possess familiar","power","IFE_POSSESS",{"binding":{"type":38}}))
	return result
func spell_branches(target_mask: int=0) -> Array:
	return spell_entries({"kind":"spell-root"},target_mask)
func spell_entries(menu: Dictionary,target_mask: int=0) -> Array:
	var ctx:=feat_context(); ctx.filter=target_mask if target_mask else 65535
	var object: Dictionary=objects.get(radial_target,{})
	ctx.targetBit=8 if target_mask==8 else 4 if radial_target<0 or radial_target==INVALID else (1 if radial_target==actor_id else 2) if int(object.get("objectType",0))==5 else {6:8,10:16,9:32,7:64}.get(int(object.get("objectType",0)),0)
	var result:=spell_rules.menu(ctx,menu)
	for at in result.size():
		if result[at].has("epicFeat"): result[at]=decorate_feat(feat_rules.leaf(ctx,int(result[at].epicFeat)),int(result[at].slot),ctx,true)
	return result.filter(func(value):return not value.is_empty())
func spell_radial(binding: Dictionary,path: Array,target_mask: int=0,uses: Variant=null) -> Dictionary:
	var id:=int(binding.intParam); var children: Array=[]
	if path.size()<16:
		var slots: Dictionary=rules.spell_child_slots(id,path)
		for child in slots:
			var next:=binding.duplicate(); next.intParam=child; var value:=spell_radial(next,path+[id],target_mask,uses)
			if not value.is_empty():
				value.slot=slots[child]
				children.append(value)
	if target_mask and children.is_empty() and (Rules.number(Rules.cell(rules.row("spells",id),"TargetType"),0)&target_mask)==0: return {}
	var disabled: bool=not pending_shortcuts.has("index") and (not radial_spell_allowed(id) or uses!=null and int(uses)<1)
	var extra: Dictionary={"children":children} if not children.is_empty() else {"handler":"spell:sla","binding":binding}
	extra.disabled=disabled; extra.uses=uses
	return entry(0,rules.title("spells",id),"branch" if not children.is_empty() else "power",rules.icon("spells",id),extra)
func radial_spell_allowed(id: int) -> bool:
	var mask:=Rules.number(Rules.cell(rules.row("spells",id),"TargetType"),0)&65535
	if radial_target<0: return (mask&4)!=0
	var object: Dictionary=objects.get(radial_target,{})
	var bit: int=(1 if radial_target==actor_id else 2) if int(object.get("objectType",0))==5 else {6:8,10:16,9:32,7:64}.get(int(object.get("objectType",0)),0)
	return (mask&bit)!=0
func feat_context() -> Dictionary:
	var ctx:=feat_rules.context(actor(),radial_target,pending_shortcuts.has("index"))
	var familiar_id:=int(actor().get("familiarId",INVALID))
	if objects.has(familiar_id) and not objects[familiar_id].get("replicationRemoved",false): ctx.familiar={"id":familiar_id}
	return ctx
func ensure_ability_tables() -> bool:
	ability_tables_pending.clear()
	if not rules.text.tables.has("classes"): return false
	for name in spell_rules.dependencies(actor()):
		if name.is_empty() or owner_ui.text.tables.has(name): continue
		ability_tables_pending.append(name)
		if owner_ui.table_jobs.values().has(name): continue
		if not owner_ui.catalog.has_resource(name,2017): owner_ui.text.publish_table(name,{}); continue
		var request_id: int=owner_ui.assets.request(name,2017,"2da",{"immutable_source":true})
		if request_id>=0: owner_ui.table_jobs[request_id]=name
	return ability_tables_pending.is_empty()
func ability_table_ready() -> void:
	# Retire only a menu that borrowed the pending class row. CX caches
	# materialized children until their root closes.
	if _menu_waits_for_classes and ensure_ability_tables(): cancel()
	dirty=true
	if is_instance_valid(book_frame): prime_entry_spellbook_icons()
	if is_instance_valid(radial) and radial.active and not radial_stack.is_empty() and (str(radial_stack[-1].get("kind","")).begins_with("spell-") or str(radial_stack[-1].get("kind","")) in ["abilities","class-abilities","ability-classes"]):
		show_radial(radial_stack[-1])
func class_ability_entry(descriptor: Dictionary,slot: int) -> Dictionary:
	var index:=int(descriptor.classIndex); var cls: Dictionary=ability_rules.class_row(actor(),index)
	var label:=rules.title("classes",int(ability_rules.classes(actor())[index].id)); var icon:=str(Rules.cell(cls,"Icon","ir_xability"))
	if descriptor.group: return entry(slot,label,"branch",icon,{"menu":{"kind":"class-abilities","classIndex":index,"start":0,"title":label,"center":icon}})
	var value:=feat_radial(int(descriptor.firstFeat))
	if value.is_empty(): return {}
	value.slot=slot; value.label=str(value.label)+" ("+label+")"; return value
func ability_entries(menu: Dictionary) -> Array:
	if menu.get("kind")=="party-commands": return party_commands(radial_target)
	if str(menu.get("kind","")).begins_with("spell-"): return spell_entries(menu)
	var quick_kind:=str(menu.get("kind",""))
	if quick_kind=="associate-actions":
		# Original98f8e0 takes the type captured by its root creator. Its
		# canonical entity lifetime is still checked at selection/drop boundaries.
		if int(menu.get("targetId",-1))!=radial_target or not CreatureRadial.integer(menu.get("associateType"),65535):return []
		associate_creature_radial.rules=rules
		return associate_creature_radial.action_rows(int(menu.associateType),radial_target)
	if quick_kind=="world-attacks":return special_attacks()
	if quick_kind=="world-commands":creature_radial.rules=rules;return creature_radial.commands()
	if quick_kind in ["world-emotes","world-emotes-more","world-emotes-last"]:
		creature_radial.rules=rules
		var world_classes: Array=ability_rules.classes(actor());var world_first: int=int(world_classes[0].get("id",255)) if not world_classes.is_empty() else 255
		return creature_radial.emotes(["world-emotes","world-emotes-more","world-emotes-last"].find(quick_kind),world_first,actor())
	if quick_kind=="quickbar-actions":return shortcut_rules.actions(actor())
	if quick_kind=="quickbar-attacks":return special_attacks()
	if quick_kind=="quickbar-commands":return shortcut_rules.commands()+QuickbarAssociates.entries(self,menu)
	if quick_kind in ["quickbar-associates-more","quickbar-associate-member"]:return QuickbarAssociates.entries(self,menu)
	if quick_kind in ["quickbar-emotes","quickbar-emotes-more","quickbar-emotes-last"]:
		var classes: Array=ability_rules.classes(actor());var first: int=int(classes[0].get("id",255)) if not classes.is_empty() else 255
		return shortcut_rules.emotes(["quickbar-emotes","quickbar-emotes-more","quickbar-emotes-last"].find(quick_kind),first)
	var ctx:=feat_context(); var result: Array=[]; var kind:=str(menu.get("kind",""))
	if kind in ["abilities","ability-classes"]:
		if kind=="abilities":
			result=[entry(0,owner_ui.text.raw({"strRef":84543}),"power","ir_craft",{"handler":"creature:skill","binding":{"type":3,"intParam":22}}),entry(1,owner_ui.text.raw({"strRef":342}),"power","isk_taunt",{"handler":"creature:skill","binding":{"type":3,"intParam":18},"disabled":not ctx.assignment and ctx.self})]
			for activity_id in [0,1]:
				var activity: Dictionary=ability_rules.activity(actor(),activity_id)
				result.append(entry(2 if activity_id==0 else 6,owner_ui.text.raw({"strRef":int(activity.labelRef)}),"activity",str(activity.icon),{"handler":"creature:mode","activityId":activity_id,"binding":{"type":10,"intParam":activity_id},"disabled":not ctx.assignment and not ctx.self}))
		if not ensure_ability_tables():
			if _menu_request>0: _menu_waits_for_classes=true
			result.append(entry(4,"Preparing class abilities…","none","IR_MORE_SP_AB",{"disabled":true}))
			return result
		var descriptors:=ability_rules.descriptors(ctx)
		if kind=="ability-classes":
			for descriptor in descriptors: result.append(class_ability_entry(descriptor,int(descriptor.classIndex)))
		elif descriptors.size()<=3 and not ability_rules.grouped(actor()):
			for descriptor in descriptors: result.append(class_ability_entry(descriptor,5-int(descriptor.classIndex)))
		else:
			result.append(entry(4,"Class abilities","branch","IR_MORE_SP_AB",{"menu":{"kind":"ability-classes","title":"Class abilities","center":"IR_MORE_SP_AB"}}))
			if ctx.owned.has(1089): var value:=feat_radial(1089); value.slot=3; result.append(value)
		if kind=="abilities" and not actor().get("playerState",{}).get("specialAbilities",[]).is_empty(): result.append(entry(7,"Innate abilities","branch","IR_MORE_SP_AB",{"menu":{"kind":"innate","start":0,"title":"Innate abilities","center":"IR_MORE_SP_AB"}}))
	elif kind=="class-abilities":
		for source in ability_rules.class_page(ctx,int(menu.classIndex),int(menu.get("start",0))):
			if source.has("next"):
				var next:=menu.duplicate(); next.start=int(source.next); result.append(entry(7,"More special abilities","branch","IR_MORE_SP_AB",{"menu":next}))
			elif source.get("domain",false):
				var id:=int(source.featId); result.append(entry(int(source.slot),rules.title("feat",id,"FEAT"),"power",rules.icon("feat",id),{"handler":"creature:feat","binding":FeatRadial.binding(id),"uses":source.uses,"disabled":source.disabled}))
			else: result.append(decorate_feat(feat_rules.leaf(ctx,int(source.featId)),int(source.slot),ctx))
	elif kind=="innate":
		for source in ability_rules.innate_page(actor(),int(menu.get("start",0))):
			if source.has("next"):
				var next:=menu.duplicate(); next.start=int(source.next); result.append(entry(7,"More innate abilities","branch","IR_MORE_SP_AB",{"menu":next}))
			else:
				var value:=spell_radial({"type":44,"intParam":int(source.spellId),"domainLevel":int(source.domainLevel)},[],0,int(source.uses))
				value.slot=int(source.slot); result.append(value)
	return result.filter(func(value):return not value.is_empty())
func feat_entries() -> Array:
	var result: Array=[]; var seen: Dictionary={}; var ctx:=feat_context()
	for id in rules.feats(actor()):
		var value:=feat_rules.leaf(ctx,int(id))
		if value.is_empty() or seen.has(int(value.featId)): continue
		seen[int(value.featId)]=true
		var data:=rules.row("feat",int(value.featId))
		if Rules.number(Rules.cell(data,"SpellId"),-1)>=0 or Rules.number(Rules.cell(data,"UsesPerDay"),0)!=0: result.append(decorate_feat(value,0,ctx))
	return result
func feat_radial(id: int) -> Dictionary:
	var ctx:=feat_context(); return decorate_feat(feat_rules.leaf(ctx,id),0,ctx)
func decorate_feat(value: Dictionary,slot: int,ctx: Dictionary,spell_menu: bool=false) -> Dictionary:
	if value.is_empty(): return {}
	var id:=int(value.featId); var label:=rules.title("feat",id,"FEAT"); var icon:=str(value.get("icon",rules.icon("feat",id)))
	if value.has("labelRef"):
		var resolved: String=owner_ui.text.raw({"strRef":int(value.labelRef)})
		if not resolved.is_empty(): label=resolved
	if value.get("submenu",false):
		var children: Array=[]
		for child in feat_rules.variants(ctx,id): children.append(decorate_feat(child,int(child.slot),ctx,spell_menu))
		return entry(slot,label,"branch",icon,{"children":children})
	var result:=entry(slot,label,"power",icon,{"binding":{"type":38} if value.action=="associate.possessFamiliar" else FeatRadial.binding(id,int(value.auxiliary)),"uses":value.uses,"disabled":bool(value.disabled)})
	if value.action!="associate.possessFamiliar": result.handler="spell:sfeat" if spell_menu else "creature:feat"
	return result
func special_attacks() -> Array:
	var ctx:=feat_context(); var result: Array=[]
	for value in feat_rules.special(ctx): result.append(decorate_special(value,ctx))
	return result
func decorate_special(value: Dictionary,ctx: Dictionary) -> Dictionary:
	if value.get("kind","")=="group":
		var children: Array=[]
		for child in value.children: children.append(decorate_special(child,ctx))
		return entry(int(value.slot),owner_ui.text.raw({"strRef":int(value.labelRef)}),"branch",str(value.icon),{"children":children})
	if value.get("kind","")=="parry": return entry(int(value.slot),rules.title("skills",10),"mode",str(value.icon),{"handler":"creature:skill","binding":{"type":3,"intParam":10},"modeId":2,"disabled":value.disabled})
	return decorate_feat(value,int(value.slot),ctx)
func use_radial_feat(binding: Dictionary,self_point: Variant=null) -> void:
	var context:=feat_context() if self_point==null else feat_rules.context(actor(),actor_id)
	var selection:=feat_rules.select(context,int(binding.intParam))
	match str(selection.mode):
		"mode": cancel_target(); command({"kind":"native-mode","modeId":int(selection.modeId)})
		"target": begin_target(FeatRadial.binding(int(selection.featId),int(selection.auxiliary)))
		"use":
			target=FeatRadial.binding(int(selection.featId),int(selection.auxiliary))
			if self_point==null: cast_target(radial_target,radial_position)
			else: cast_target(actor_id,self_point)
func item_binding(binding: Dictionary) -> Dictionary:
	var result:=binding.duplicate(true); var item: Dictionary=objects.get(int(binding.get("itemId",-1)),{}).get("item",{}); var packed:=int(result.get("intParam",16711935)); var base:=rules.row("baseitems",int(item.get("baseItem",-1)))
	if packed&255==255 and Rules.number(Rules.cell(base,"QBBehaviour"),0) in [1,2]:
		for index in item.get("properties",[]).size():
			var property: Dictionary=item.properties[index]
			if int(property.type)!=15: continue
			var spell:=Rules.number(Rules.cell(rules.row("iprp_spells",int(property.subtype)),"SpellIndex"))
			if spell<0: continue
			packed=index|16711680; result.intParam=packed; break
	var index:=packed&65535
	if index<item.get("properties",[]).size():
		var property: Dictionary=item.properties[index]
		if int(property.type)==15: result.spellId=Rules.number(Rules.cell(rules.row("iprp_spells",int(property.subtype)),"SpellIndex"))
	return result
func use_inventory_item(id: int) -> void:
	var context=owner_ui.inventory.item_context
	var choices: Array=context.policy.powers(objects.get(id,{}).get("item",{}))
	if choices.size()==1 and choices[0].action=="use" and not choices[0].disabled:
		begin_target(item_binding({"type":1,"itemId":id,"intParam":int(choices[0].payload),"spellId":int(choices[0].get("spellId",-1))})); return
	owner_ui.inventory.item_context.open_inventory(id,get_viewport().get_mouse_position(),true)
func item_menu_ability(binding: Dictionary) -> void:
	if binding.has("itemTarget"):
		target=binding.duplicate(true)
		var id:=int(binding.itemTarget)
		if target_cursor(id).get("valid",false): cast_target(id,Vector3.ZERO)
		else: cancel_target()
	else: begin_target(item_binding(binding))
func item_icon_ready(key: String,texture: Texture2D,error: String) -> void:
	if closed: return
	if not error.is_empty() and quickbar_item_keys.values().has(key): show_notice("Shortcut icon unavailable: "+error)
	if texture!=null and error.is_empty():
		for job in item_art.get(key,[]):
			if int(job.view)==quickbar.quickbar_id and quickbar.buttons.has(int(job.index)): quickbar.buttons[int(job.index)].image.texture=texture
	if not quickbar_binding_art and is_instance_valid(quickbar_frame): quickbar_frame.try_admit()
func radial_active() -> bool:
	if is_instance_valid(alloy_menu): return alloy_menu.active
	return is_instance_valid(radial) and radial.active

func radial_request_id() -> int:
	# The gameplay admission outlives CX's dismissal until its leaf is delivered.
	if is_instance_valid(alloy_menu): return _menu_request
	return radial.request_id if is_instance_valid(radial) and radial.active else 0

func cancel() -> void:
	_menu_request=0
	_menu_view=0
	_menu_root=[]
	_menu_callbacks.clear()
	_menu_waits_for_classes=false
	if is_instance_valid(alloy_menu): alloy_menu.cancel()
	if is_instance_valid(radial): radial.reset()
	radial_stack.clear(); radial_entries.clear(); pending_shortcuts.clear()
	shortcut_context.clear(); world_context.clear()

func is_current() -> bool:
	if closed or not is_instance_valid(alloy_menu) or _menu_request==0: return false
	var player=owner_ui.inventory.alloy_inventory
	if not is_instance_valid(player) or not player._current() or player.view!=_menu_view or player.player!=actor_id or player.generation!=generation: return false
	if not shortcut_context.is_empty():
		if not shortcut_scope_valid(shortcut_context): return false
		# CX retains each requested branch. A party member can leave while
		# the shortcut itself is still empty and otherwise unchanged.
		for action: Dictionary in _menu_callbacks.values():
			if action.has("associateScope") and not action.disabled and not QuickbarAssociates.entry_valid(self,action):
				return false
		return true
	return not world_context.is_empty() and world_scope_valid()

func _open_root(menu: Dictionary,point: Vector2,kind: int,keyboard: bool=false) -> void:
	if is_instance_valid(radial):
		show_radial(menu,true)
		return
	radial_serial+=1
	_menu_request=radial_serial
	_menu_view=owner_ui.inventory.alloy_inventory.view
	if not is_current(): cancel(); return
	# CX borrows the root on admission and asks for each creator's children on demand.
	_menu_root=menu.entries
	var target_id:=0 if radial_target<0 or kind==MenuRoot.QUICKBAR else radial_target
	alloy_menu.open_target(point,target_id,kind,str(menu.title),keyboard)
	_menu_root=[]

func get_slots(parent_id: int) -> Array:
	if not is_current(): return []
	var actions: Array=_menu_root
	if parent_id!=0:
		var parent: Dictionary=_menu_callbacks.get(parent_id,{})
		if parent.is_empty() or not QuickbarAssociates.entry_valid(self,parent): return []
		actions=ability_entries(parent.menu) if parent.has("menu") else parent.get("children",[])
	var slots: Array=[]
	for item in actions:
		radial_serial+=1
		_menu_callbacks[radial_serial]=item
		slots.append(menu_slot(item,radial_serial))
	return slots

# Only the gameplay owner knows which menu member a leaf invokes. CX owns
# the persisted key, the packed spell id and the decision to offer a pin.
func menu_slot(item: Dictionary,callback_id: int,from_item: bool=false) -> Array:
	var binding: Dictionary=item.get("binding",{})
	var count: Variant=item.get("uses")
	var handler:=str(item.action if pending_shortcuts.has("index") else item.get("handler",item.action))
	var param:=int(item.get("payload" if from_item else "command",binding.get("intParam",0)))
	var child:=bool(item.get("submenu",false)) or item.has("menu") or item.has("children")
	return [int(item.slot),str(item.label),str(item.icon),"" if count==null else str(count),
		int(item.get("disabled",false)),handler,param,int(child),callback_id,int(binding.get("classIndex",0)),
		int(binding.get("domainLevel",0)),int(binding.get("metamagic",0)),int(binding.get("spontaneous",0))]

# The subject of a pinned self action is independent of the held menu.
# Retain the player admission, never the held target or a callback into it.
func _self_scope(id: int) -> Array:
	if closed or id!=actor_id or not is_instance_valid(alloy_menu) or not is_instance_valid(owner_ui): return []
	var player=owner_ui.inventory.alloy_inventory
	if not is_instance_valid(player) or not player._current() or player.player!=id or player.generation!=generation: return []
	var lifetime: Variant=world_member_lifetime(id)
	if lifetime==null: return []
	var source: Dictionary=objects[id].get("replicated",{})
	var position: Variant=source.get("position")
	if not source.get("stats") is Dictionary or not position is Array or position.size()!=3: return []
	return [generation,area_id,id,player.view,lifetime,objects[id].get("nativeLifetime")]

func _self_leaf(key: String,param: int,spell: int,class_index: int,domain: int,meta: int,spontaneous: int) -> Dictionary:
	if key in ["cast","sla","sfeat"] and not spell_rules.target_allowed({"targetBit":1},param&65535): return {}
	match key:
		"cast","sla":
			if spell!=(param&65535): return {}
			var binding:={"type":2 if key=="cast" else 44,"intParam":spell,"domainLevel":domain}
			if key=="cast":
				binding.classIndex=class_index
				binding.metamagic=meta
				binding.spontaneous=spontaneous
			return {"action":"power","binding":binding}
		"feat","sfeat":
			if feat_rules.remaining(feat_rules.context(actor(),actor_id),param&65535)==0: return {}
			return {"action":"power","binding":FeatRadial.binding(param,param>>16)}
		"chat":
			if not shortcut_rules.command(param).is_empty(): return {"action":"power","binding":{"type":42,"intParam":param}}
		"skill":
			if not rules.row("skills",param&255).is_empty(): return {"action":"power","binding":{"type":3,"intParam":param}}
		"mode":
			if param in [0,1]: return {"action":"activity","activityId":param}
			if param==2: return {"action":"mode","modeId":param}
		"emote":
			if not shortcut_rules.emote(param).is_empty(): return {"action":"world-emote","binding":{"type":8,"intParam":param}}
		"rest": return {"action":"rest"}
		"sheet": return {"action":"panel","panel":"character"}
	return {}

func self_action(actor: int,key: String,param: int,spell: int,class_index: int,domain: int,meta: int,spontaneous: int,activate: int) -> int:
	var scope:=_self_scope(actor)
	if scope.is_empty() or activate not in [0,1]: return 0
	if _self_leaf(key,param,spell,class_index,domain,meta,spontaneous).is_empty(): return 0
	if activate==1:
		if not _self_request.is_empty(): return 0
		_self_request={"scope":scope,"key":key,"param":param,"spell":spell,"classIndex":class_index,
			"domain":domain,"meta":meta,"spontaneous":spontaneous}
	return 1

func clear_self_action() -> void:
	_self_request={}

func dispatch_self_action() -> bool:
	var pending:=_self_request
	clear_self_action()
	if pending.is_empty() or pending.scope!=_self_scope(actor_id): return false
	var leaf:=_self_leaf(pending.key,pending.param,pending.spell,pending.classIndex,pending.domain,pending.meta,pending.spontaneous)
	if leaf.is_empty(): return false
	var point: Array=actor().replicated.position
	_dispatch_radial(leaf,Vector3(point[0],point[2],-point[1]))
	return true

func dispatch_leaf(id: int) -> bool:
	if not _menu_callbacks.has(id): return false
	var item: Dictionary=_menu_callbacks[id]
	if not is_current():
		cancel()
		return true
	if item.get("disabled",false) or item.has("menu") or item.has("children"): return false
	_dispatch_radial(item)
	return true

func show_radial(menu: Dictionary,push: bool=false) -> void:
	if not is_instance_valid(radial): return
	if push: radial_stack.append(menu)
	radial_entries.clear(); radial_serial+=1; var entries: Array=[]; var source: Array=ability_entries(menu) if menu.has("kind") else menu.entries
	var physical:=source.size()<=8; var slots: Dictionary={}
	for item in source:
		var slot:=int(item.get("slot",-1))
		if slot<0 or slot>7 or slots.has(slot): physical=false
		slots[slot]=true
	for index in mini(source.size(),8):
		var item: Dictionary=source[index].duplicate(true); item.slot=int(item.slot) if physical else index; radial_entries[int(item.slot)]=item; entries.append(item)
	if source.size()>8:
		entries.resize(7); radial_entries.erase(7); var more:=entry(7,"More…","branch","IR_MORE_SP_AB",{"children":source.slice(7)}); entries.append(more); radial_entries[7]=more
	radial.receive({"kind":"action-menu","requestId":radial.request_id,"menuId":radial_serial,"depth":maxi(0,radial_stack.size()-1),"title":menu.get("title","Special abilities"),"entries":entries})
	var record:={"actor_id":actor_id,"area_id":area_id,"generation":generation,"menu_id":radial_serial,"depth":maxi(0,radial_stack.size()-1),"title":menu.get("title","Special abilities"),"entries":[]}
	for value in entries: record.entries.append({"slot":int(value.slot),"label":str(value.label),"submenu":bool(value.get("submenu",false)),"disabled":bool(value.get("disabled",false)),"binding":value.get("binding",{}).duplicate()})
	radial_history.append(record)
	if radial_history.size()>64: radial_history.pop_front()
	radial.set_center(str(menu.get("center","ir_use")),bool(menu.get("portraitCenter",false)))
	for slot in radial_entries: radial.bind_action_icon(int(slot),str(radial_entries[slot].icon))
func radial_preview(slot: int,request_id: int,menu_id: int) -> Array:
	if not is_instance_valid(radial) or not radial.active or request_id!=radial.request_id or menu_id!=radial.menu_id or not radial_entries.has(slot): return []
	var parent: Dictionary=radial_entries[slot]; var values: Array=ability_entries(parent.menu) if parent.has("menu") else parent.get("children",[])
	var result: Array=[]; var slots: Dictionary={}; var physical:=values.size()<=8
	for value in values:
		var at:=int(value.get("slot",-1))
		if at<0 or at>7 or slots.has(at): physical=false
		slots[at]=true
	for index in mini(values.size(),8 if values.size()<=8 else 7):
		var value: Dictionary=values[index].duplicate(); value.slot=int(value.slot) if physical else index; result.append(value)
	if values.size()>8: result.append(entry(7,"More…","branch","IR_MORE_SP_AB",{"children":values.slice(7)}))
	return result
func radial_select(message: Dictionary) -> void:
	if not is_instance_valid(radial) or not radial.active or int(message.requestId)!=radial.request_id or int(message.menuId)!=radial.menu_id or not radial_entries.has(int(message.slot)): return
	if not world_context.is_empty() and not world_scope_valid():retire_current_radial(radial.request_id);return
	if not shortcut_context.is_empty() and not shortcut_scope_valid(shortcut_context):retire_shortcut_context();return
	var item: Dictionary=radial_entries[int(message.slot)]
	if not QuickbarAssociates.entry_valid(self,item):retire_current_radial(radial.request_id);return
	if item.get("disabled",false): return
	if item.has("menu"): show_radial(item.menu,true); return
	if item.has("children"): show_radial({"title":item.label,"entries":item.children,"center":item.icon},true); return
	_dispatch_radial(item)
func _dispatch_radial(item: Dictionary,self_point: Variant=null) -> void:
	if self_point==null and pending_shortcuts.has("index") and item.has("binding"): assign(int(pending_shortcuts.index),item.binding)
	else:
		match str(item.action):
			"associate-record":open_character_record(int(item.targetId))
			"world-attack":
				if radial_target==actor_id:begin_target({"type":7})
				else:command({"kind":"interact","targetId":radial_target,"action":"combat.attack"})
			"world-skill":command({"kind":"native-skill","targetId":radial_target,"packedSkill":int(item.binding.intParam),"position":[0,0,0]})
			"world-disengage":cancel_target();command({"kind":"native-disengage"})
			"world-cancel-polymorph":cancel_target();command({"kind":"native-cancel-polymorph"})
			"world-party":
				var party_message:={"kind":"native-party","operation":str(item.operation)}
				if item.has("targetId"):party_message.targetId=int(item.targetId)
				command(party_message)
			"world-associate":command({"kind":"native-associate","targetId":int(item.targetId),"command":int(item.command)})
			"world-emote":
				var emote_flags: Variant=actor().get("replicated",{}).get("field8E0")
				if CreatureRadial.integer(emote_flags,65535) and (int(emote_flags)&16)==0:activate(item.binding)
			"quickbar-clear":assign(int(shortcut_context.index),{"type":0})
			"quickbar-use":activate(shortcut_context.binding,int(shortcut_context.index))
			"quickbar-examine":
				if is_instance_valid(shortcut_dialogs):shortcut_dialogs.examine(shortcut_context,shortcut_rules.information(shortcut_context.binding))
			"quickbar-macro","quickbar-macro-line","quickbar-macro-label":
				if is_instance_valid(shortcut_dialogs):shortcut_dialogs.edit_macro(shortcut_context,"new" if item.action=="quickbar-macro" else "line" if item.action=="quickbar-macro-line" else "label")
			"activity": command({"kind":"native-activity","activityId":int(item.activityId),"targetId":radial_target if int(item.activityId)==5 else INVALID})
			"barter": command({"kind":"native-barter","operation":"start","targetId":radial_target})
			"barter-remove": owner_ui.barter.remove_item(radial_target)
			"mode": cancel_target(); command({"kind":"native-mode","modeId":int(item.modeId)})
			"power":
				if int(item.binding.get("type",0))==4: use_radial_feat(item.binding,self_point)
				elif int(item.binding.get("type",0)) in [38,39,42]: activate(item.binding)
				elif self_point!=null:
					if int(item.binding.type)==3 and int(item.binding.intParam)==10: begin_target(item.binding)
					else: target=item.binding.duplicate(); cast_target(actor_id,self_point)
				elif radial_target<0: begin_target(item.binding)
				else: target=item.binding.duplicate(); cast_target(radial_target,radial_position)
			"panel": panel(str(item.panel))
			"rest": request_rest()
			"examine":
				var selected_object: Dictionary=objects.get(radial_target,{})
				var selected_type: Variant=selected_object.get("objectType")
				if (selected_object.get("id") == radial_target and selected_object.get("areaId") == area_id
						and CreatureRadial.integer(selected_type,10) and int(selected_type) in [5,6,7,9,10]
						and not selected_object.get("replicationRemoved",false) and not selected_object.get("destroyed",false)):
					command({"kind":"examine","targetId":radial_target})
			"interact": command({"kind":"interact","targetId":radial_target,"action":item.interaction})
			"pickup": command({"kind":"pickup","targetId":radial_target})
			"clear":
				if pending_shortcuts.has("index"): assign(int(pending_shortcuts.index),{"type":0})
			"move": command({"kind":"walk","position":[radial_position.x,-radial_position.z,radial_position.y]})
	if self_point==null: cancel()
func barter_item_menu(id: int,point: Vector2,removable: bool) -> void:
	owner_ui.inventory.item_context.open_trade(owner_ui.barter,id,point)
func shortcut_menu(index: int,point: Vector2) -> void:
	if not owner_ui.tables_ready or index<0 or index>=mini(36,quick_bindings.size()): return
	var began:=Time.get_ticks_usec() if is_instance_valid(radial) else 0;retire_shortcut_context()
	owner_ui.inventory.item_context.cancel()
	shortcut_context={"generation":generation,"area":area_id,"actor":actor_id,"index":index,"binding":quick_bindings[index].duplicate(true)}
	if owner_ui.alloy_party: shortcut_context.actionActor=world_action_target(actor_id)
	var binding: Dictionary=shortcut_context.binding;var type:=int(binding.get("type",0));shortcut_rules.rules=rules
	if type==1:
		var identity:=shortcut_context.duplicate(true)
		var texture: Texture2D=quickbar.buttons[index].image.texture if is_instance_valid(quickbar) and not quickbar.alloy_quickbar and quickbar.buttons.has(index) else null
		owner_ui.inventory.item_context.open_quickbar(int(binding.get("itemId",INVALID)),point,func():return shortcut_scope_valid(identity),func():if shortcut_scope_valid(identity):assign(index,{"type":0}),binding,texture)
		if is_instance_valid(radial): finish_shortcut_timing(index,type,began,owner_ui.inventory.item_context.entries.size())
		return
	if is_instance_valid(radial):
		radial.set_drawer_context("quickbar:%d" % type)
		radial.open_at(point,actor_id,Vector3.ZERO,false)
		radial_stack.clear()
	pending_shortcuts={"index":index} if type==0 else {}
	radial_target=actor_id; radial_position=Vector3.ZERO
	var row:=shortcut_row(binding);_open_root({"title":str(row.label),"entries":shortcut_rules.empty() if type==0 else shortcut_rules.bound(binding,bool(row.enabled),str(row.icon),str(row.label)),"center":"" if type==0 else str(row.icon)},point,MenuRoot.QUICKBAR)
	if is_instance_valid(radial): finish_shortcut_timing(index,type,began,radial_entries.size())
func finish_shortcut_timing(index: int,type: int,began: int,count: int) -> void:
	var elapsed:=Time.get_ticks_usec()-began;shortcut_timings.append({"index":index,"type":type,"build_usec":elapsed,"entries":count});if shortcut_timings.size()>64:shortcut_timings.pop_front()
	Timing.finish("ui_shortcut_root_ms",began)
func shortcut_scope_valid(value: Dictionary) -> bool:
	var index:=int(value.get("index",-1))
	if closed or value.get("generation")!=generation or value.get("area")!=area_id or value.get("actor")!=actor_id or not objects.has(actor_id):return false
	if index<0 or index>=mini(36,quick_bindings.size()) or quick_bindings[index]!=value.get("binding"):return false
	if not value.has("actionActor"):return true
	# A new header can arrive between a button press and the control refresh.
	var accepted: Array=state.get("quickbar",quick_bindings)
	return index<accepted.size() and accepted[index]==value.binding and not value.actionActor.is_empty() and value.actionActor==world_action_target(actor_id)
func retire_current_radial(expected_request_id: int) -> bool:
	if closed or expected_request_id<=0 or expected_request_id!=radial_request_id(): return false
	cancel()
	return true
func retire_shortcut_context(reset_wheel: bool=true) -> void:
	if is_instance_valid(alloy_menu):
		cancel()
	else:
		shortcut_context.clear();pending_shortcuts.clear();world_context.clear()
		if reset_wheel and is_instance_valid(radial):radial.reset();radial_stack.clear();radial_entries.clear()
	if is_instance_valid(shortcut_dialogs):shortcut_dialogs.clear()
# The quickbar needs coverage by other windows. Omit only its own CX hit
# while asking the live desktop for the current pointer owner.
func quickbar_covered(point: Vector2) -> bool:
	# UiHost resolves its own windows, and CX receives NUI coverage separately.
	return owner_ui.blocks_pointer(point, true)

func quickbar_drag_binding(data: Dictionary) -> Dictionary:
	var entry_id := int(data.get("entryId", -1))
	match data.get("kind", ""):
		"spell":
			if is_instance_valid(book) and int(data.viewId) == book.view_id and not book.loadouts.active() and book.rows.has(entry_id) and book.rows[entry_id].canDrag:
				return book.rows[entry_id].binding
		"record-entry":
			if sheet.can_drag(data) and (not owner_ui.alloy_party or current_sheet_target()==actor_id):
				for entry in sheet.state.entries:
					if int(entry.entryId) == entry_id: return entry.binding
		"native-inventory-item":
			if owner_ui.inventory.ui.can_shortcut(data) and owner_ui.inventory.views.has(entry_id):
				return {"type":1, "itemId":owner_ui.inventory.views[entry_id].row.itemId, "intParam":16711935}
		"radial-entry":
			if can_radial_shortcut(data) and radial_entries.has(int(data.slot)):
				return radial_entries[int(data.slot)].binding
		"item-radial-entry":
			return owner_ui.inventory.item_context.binding(data)
	return {}

func blocks_pointer(point: Vector2, for_cx_bar := false) -> bool:
	if is_instance_valid(dm_creator_text_prompt) and dm_creator_text_prompt.active():return true
	if is_instance_valid(dm_creator) and dm_creator.blocks_pointer(point):return true
	if is_instance_valid(dm_chooser) and dm_chooser.blocks_pointer(point): return true
	if is_instance_valid(shortcut_dialogs) and shortcut_dialogs.blocks_pointer(point):return true
	if is_instance_valid(players_frame) and players_frame.popup.blocks_pointer(point): return true
	if is_instance_valid(map_frame) and map_frame.blocks_pointer(point): return true
	if not for_cx_bar and is_instance_valid(alloy_spells) and alloy_spells.blocks_pointer(point): return true
	if is_instance_valid(quickcast):
		if is_instance_valid(quickcast.wheel) and quickcast.wheel.blocks_pointer(point): return true
		if is_instance_valid(quickcast.panel) and quickcast.panel.is_visible_in_tree() and (quickcast.panel.get_global_transform_with_canvas()*Rect2(Vector2.ZERO,quickcast.panel.size)).has_point(point): return true
	if is_instance_valid(book) and book.enhancements_open() and book.enhancement_tools.is_visible_in_tree():
		if (book.enhancement_tools.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, book.enhancement_tools.size)).has_point(point): return true
	if is_instance_valid(book_frame) and book_frame.layout_ready and book_frame.blocks_pointer(point): return true
	if is_instance_valid(journal_frame) and journal_frame.blocks_pointer(point): return true
	if action_queue.blocks_pointer(point) or party.blocks_pointer(point) or buffs.blocks_pointer(point) or (alloy_menu.blocks_pointer(point) if is_instance_valid(alloy_menu) else radial.blocks_pointer(point)): return true
	if not for_cx_bar and quickbar.blocks_pointer(point): return true
	for view in [sheet,book,journal,area_map,players,level_up]:
		if is_instance_valid(view) and view.visible and view.get_global_rect().has_point(point): return true
	return false
func panel_input_ready() -> bool:
	if not owner_ui.alloy_party: return true
	# Logical gameplay admission survives minimize. Resume panel input only
	# after CX has presented the current world at the restored window size.
	var window:=get_window()
	if window.mode==Window.MODE_MINIMIZED or not window.has_focus(): return false
	var session:=get_tree()
	var renderer=session.get("_alloy_renderer")
	return is_instance_valid(renderer) and renderer.world_presented(session.get("world"),generation)

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo: return
	if not panel_input_ready(): return
	if is_instance_valid(alloy_spells) and alloy_spells.keyboard: return
	var bindings=owner_ui.key_bindings
	if is_instance_valid(bindings) and bindings.blocked(): return
	var focus:=get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit",false)): return
	if is_instance_valid(quickcast) and quickcast.shortcut(event):
		get_viewport().set_input_as_handled()
		return
	if event.keycode==KEY_ESCAPE and not target.is_empty(): cancel_target(true); get_viewport().set_input_as_handled(); return
	if event.keycode==KEY_ESCAPE:
		if owner_ui.alloy_party and owner_ui.examine.allows_pointer_capture():
			owner_ui.examine.close_requested.emit()
			get_viewport().set_input_as_handled()
			return
		var candidates: Array=owner_ui.controls.get_children(); candidates.reverse()
		if owner_ui.inventory_revealed(): candidates.push_front(owner_ui.inventory.ui)
		for view in candidates:
			if (view == dm_creator or view == dm_chooser) and not dm_creator_input_allowed(): continue
			if view is Draggable and view.is_visible_in_tree():
				view.close_requested.emit()
				if view.close_hides: view.hide()
				get_viewport().set_input_as_handled(); return
	if is_instance_valid(bindings):
		var command_shortcut: int = bindings.action(event, [71, 96])
		if command_shortcut != -1:
			if owner_ui.presentation_admitted and not owner_ui.playing_options_active and not owner_ui.modal_order.has_live_top():
				command({"kind":"native-quick-save" if command_shortcut == 71 else "native-pause-toggle"})
			get_viewport().set_input_as_handled()
			return
		if bindings.action_matches(73,event) and dm_creator_input_allowed() and not dm_creator_scope().is_empty():
			toggle_dm_creator()
			get_viewport().set_input_as_handled()
			return
		if bindings.action_matches(74, event) and toggle_dm_chooser():
			get_viewport().set_input_as_handled()
			return
		if dm_scene_query.is_valid() and not dm_creator_scope().is_empty():
			var dm_action: int = bindings.action(event, [100,103,104])
			if dm_action != -1 and dispatch_dm_scene_action(dm_action):
				get_viewport().set_input_as_handled()
				return
		if bindings.action_matches(102,event):
			var permission := PlayerIdentity.permission(state.get("gameMasterPermission"))
			if permission.available and permission.permission:
				if owner_ui.presentation_admitted and not owner_ui.playing_options_active and not owner_ui.modal_order.has_live_top():
					command({"kind":"native-dm-area-debug"})
				get_viewport().set_input_as_handled()
				return
		var actions:={65:"journal",66:"character",67:"spells",68:"map",69:"pvp",107:"rest"}
		var selected: int=bindings.action(event,actions.keys())
		if actions.has(selected):
			# The stock HUD shortcuts check the live modal stack before
			# invoking their panel-owned toggles. Rest has its own admission.
			if selected==107 or (owner_ui.presentation_admitted and not owner_ui.modal_order.has_live_top()):
				panel(str(actions[selected]))
			get_viewport().set_input_as_handled()
		elif bindings.action_matches(62,event): open_keyboard_self_radial(); get_viewport().set_input_as_handled()
		elif bindings.action_matches(64,event):
			if is_instance_valid(quick_chat): quick_chat.open(quick_chat_scope())
			get_viewport().set_input_as_handled()
	else:
		var panels:={KEY_C:"character",KEY_M:"map",KEY_J:"journal",KEY_O:"options",KEY_R:"rest"}
		if panels.has(event.keycode): panel(str(panels[event.keycode])); get_viewport().set_input_as_handled()
func class_tables_ready(class_id: int) -> bool:
	var ready:=true; var cls:=rules.row("classes",class_id)
	for field in ["StatGainTable","SpellGainTable","SpellKnownTable","AttackBonusTable","SavingThrowTable","SkillsTable","FeatsTable","BonusFeatsTable"]:
		var name:=str(Rules.cell(cls,field,"")).to_lower()
		if name.is_empty() or name=="****" or owner_ui.text.tables.has(name): continue
		ready=false
		if not owner_ui.table_jobs.values().has(name) and owner_ui.catalog.has_resource(name,2017):
			var id: int=owner_ui.assets.request(name,2017,"2da")
			if id>=0: owner_ui.table_jobs[id]=name
		elif not owner_ui.catalog.has_resource(name,2017): owner_ui.text.tables[name]={}
	if not ready: level_rules_waiting=true
	return ready
func receive(message: Dictionary) -> void:
	if message.kind!="native-action-result": return
	if is_instance_valid(quickcast) and quickcast.receive(message): return
	if message.action == "native-dm-chooser-areas":
		if is_instance_valid(dm_chooser): dm_chooser.receive(message)
		return
	if message.action=="native-dm-creator-tree":
		if is_instance_valid(dm_creator):dm_creator.receive(message)
		return
	if message.action in ["native-players","native-party","native-player-attitude"]: players_frame.receive(message); return
	if message.action=="native-map": map_frame.receive(message); return
	if message.action=="native-prepare" and is_instance_valid(book):
		if not message.accepted:
			var scope := [int(message.get("generation",-1)),int(message.get("areaId",-1)),int(message.get("actorId",-1))]
			var id := int(message.get("requestId",-1))
			var reason := str(message.get("text","Spell preparation could not be sent."))
			var was_applying: bool = book.loadouts.active()
			book.loadouts.reject(id, scope, reason)
			var rejected := preparation.reject(id, scope, reason)
			if was_applying and not book.loadouts.active():
				signatures.erase("book")
				dirty = true
				if book.enhancements_open(): book.enhancement_tools.show_loadout_status(book.loadouts.status)
			elif rejected and book.wanted and not book.loadouts.active():
				refresh_book()
			elif book.enhancements_open():
				refresh_spellbook_tools()
		return # Transport acceptance is not a server preparation confirmation.
	# Level-up owns its request/view/lifetime correlation and current error
	# presentation. An old refusal must not show a global prompt over a new UI.
	if message.action=="native-level-up":level_owner.receive_result(message);return
	if not message.accepted:
		if message.action=="native-cancel-action" and message.has("requestId") and not action_queue.rejected(int(message.requestId)): return
		show_notice(str(message.get("text","The action was not accepted.")))
		return
func radial_diagnostic() -> Dictionary:
	var current:=actor(); var tables: Array=[]
	for index in ability_rules.classes(current).size():
		var name:=ability_rules.class_table(current,index)
		tables.append({"class_index":index,"resource":name,"loaded":owner_ui.text.tables.has(name),"rows":owner_ui.text.tables.get(name,{}).get("orderedRows",[]).size()})
	return {"actor_id":actor_id,"area_id":area_id,"generation":generation,"classes":ability_rules.classes(current).duplicate(true),"feats":rules.feats(current).slice(0,512),"innate":current.get("playerState",{}).get("specialAbilities",[]).slice(0,512),"class_tables":tables,"pending_class_tables":ability_tables_pending.duplicate(),"errors":ability_rules.errors+spell_rules.errors,"active":radial_active(),"path":radial_stack.map(func(menu):return str(menu.get("title",menu.get("kind","Menu")))),"history":radial_history.duplicate(true),"worldContext":world_radial_coverage.duplicate(true)}
func snapshot() -> Dictionary:
	var menus: Dictionary={}
	for pair in [["character",sheet],["spells",book],["journal",journal],["map",area_map],["players",players],["level_up",level_up]]: menus[pair[0]]=is_instance_valid(pair[1]) and pair[1].visible
	if is_instance_valid(alloy_spells): menus.spells=alloy_spells.opened
	return {"native_only":true,"menus":menus,"radial_diagnostics":radial_diagnostic(),"party_members":party.rows.size(),"party_skin":party_frame.snapshot(),"players_skin":players_frame.snapshot(),"quickbar_slots":quickbar.rows.size(),"quickbar_skin":quickbar_frame.snapshot(),"journal_skin":journal_frame.snapshot(),"buffs":buffs.buttons.size(),"queued_actions":action_queue.rows.size(),"cancel_pending":action_queue.pending.size(),"radial":radial_active(),"targeting":not target.is_empty(),"map_art":area_map.board.art.size(),"map_skin":map_frame.snapshot(),"art":art.models.snapshot(),"missing_art":art.failed.keys(),"raw_data_retirement_enabled":raw_data_retirement_enabled,"raw_data_retirements":raw_data_retirements,"radial_skin":radial.skin_snapshot() if is_instance_valid(radial) else {},"stale_art_bindings":art.stale_bindings,"full_binary_parity":false}
func close() -> void:
	if closed: return
	clear_self_action()
	if is_instance_valid(dm_creator): dm_creator.dismiss()
	if is_instance_valid(dm_chooser): dm_chooser.dismiss()
	self_cast_confirmation_query=Callable()
	dm_scene_query=Callable()
	if dm_scene_capture_active:
		dm_scene_capture_active = false
		dm_scene_capture_changed.emit(false)
	if is_instance_valid(quick_chat): quick_chat.close()
	if level_owner!=null:level_owner.close()
	if is_instance_valid(alloy_menu): cancel()
	if is_instance_valid(alloy_spells): alloy_spells.close()
	closed=true; cancel_target(false); _set_preparing(false); objects.clear(); state.clear(); world_context.clear(); sheet_context.clear(); _self_sheet.clear()
	rules.party_indicators.reset()
	party_details.reset()
	if preparation!=null: preparation.reset()
	if is_instance_valid(sheet_frame): sheet_frame.close()
	if is_instance_valid(quickbar_frame): quickbar_frame.close()
	if is_instance_valid(party_frame): party_frame.close()
	if is_instance_valid(book_frame): book_frame.close()
	if is_instance_valid(quickcast): quickcast.close()
	if is_instance_valid(journal_frame): journal_frame.close()
	if is_instance_valid(map_frame): map_frame.close()
	if is_instance_valid(players_frame): players_frame.close()
	if is_instance_valid(action_queue): action_queue.close()
	if is_instance_valid(buff_frame): buff_frame.close()
	elif is_instance_valid(buffs): buffs.close()
	if is_instance_valid(art): art.close()
	if is_instance_valid(shortcut_dialogs):shortcut_dialogs.close()
	if is_instance_valid(radial): radial.reset()
func _exit_tree() -> void: close()
