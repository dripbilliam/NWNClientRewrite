extends Node
## The active session supplies its own area definition and camera. No draw lists
## or Godot geometry are collected. Alloy owns its own Vulkan world window.
signal failed(reason: String)
signal pregame_retired(view: int)
const EXTENSION := "res://tools/alloy/alloy.gdextension"
const BACKEND := &"NwnAlloy"
const DropTrace := preload("res://tools/alloy/frame_drop.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const DirectorCapture := preload("res://tools/alloy/director_capture.gd")
var _record_replay := OS.get_environment("NWNANALOG_DIRECTOR_REPLAY") == "1" and "--offline-replay=true" in OS.get_cmdline_user_args()
var _replay_requested := false
const SecondStory := preload("res://systems/native_data/stock_second_story_preferences.gd")
const AnimatedModel := preload("res://systems/native_render/actor_instance.gd")
const Lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
const GoreModel := preload("res://systems/native_render/actor_gore_model.gd")
const Objects := preload("res://systems/native_render/object_stream.gd")
const Target := preload("res://systems/native_data/spell_target_input.gd")
const KeyholePolicy := preload("res://systems/native_render/native_keyhole_policy.gd")
const PartyLayout := preload("res://systems/native_data/party_bar_layout.gd")
const BubbleText := preload("res://systems/native_data/nameplate_text.gd")
const Tooltip := preload("res://systems/native_data/item_tooltip.gd")
const PARTY_ACTION_ORDER := ["map", "inventory", "journal", "character", "options", "spells", "rest", "pvp"]
const Bearing := preload("res://systems/native_data/party_locator.gd")
const TextEncoding = preload("res://systems/native_data/native_text_encoding.gd")
const PlacementInputs = preload("res://systems/native_data/effect_transform.gd")
const TextInputs = preload("res://tools/alloy/cx_note_input.gd")
const QuickbarPanel := preload("res://tools/alloy/quickbar_panel.gd")
const MapPanel := preload("res://tools/alloy/map_panel.gd")
const PartyScroll := preload("res://tools/alloy/party_scroll.gd")
const PartyHealth := preload("res://systems/native_data/party_health.gd")

var _started := false
var _device_connection := -1
var _fault := ""
var _owner_id := 0
var _generation := -1
var _area_acknowledged := false
var _weather_placed_generation := -1
var _frames := 0
var _presented_size := Vector2i.ZERO
var _presented_transform := Transform2D.IDENTITY
var _options_ticket: Dictionary = {}
var _options_tip: Dictionary = {}
var _party_tip_input: Dictionary = {}
var _party_card_id := 0
var functional_check := OS.get_cmdline_user_args().has("--alloy-live-check") \
	and OS.get_environment("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1"
var _profile := false
# Live check only. Match the actor's backend coordinates to the exact
# presented frame, even when the next simulation step precedes the probe.
var checked_player := -1
var checked_position := Vector3.INF
var checked_direction := Vector2.INF
var checked_view := Transform3D.IDENTITY
var checked_fov := 0.0
var publication_us := 0
var draw_us := 0
var published_world_ms := -1
var _target_visible := false
var frame_count: int:
	get: return _frames
var debug_selector
var _root: Window
var _redraw := preload("res://tools/alloy/application_redraw.gd").new()
# Coalesce publication, placement and gameplay draw changes until the frame.
# A full snapshot finishes installing its poses after its state signals.
var _prop_dirty: Dictionary[int, bool] = {}
var _placement_declarations: Dictionary[int, PackedByteArray] = {}
var _placed: Dictionary[int, int] = {}
# A withdrawn CX parent can be readmitted with the same node and network ID.
var placement_revision := 0
var _texture_write_serial := 0
# Only live owners have an admission stamp. Removing an unrelated object
# leaves a rider's parent and its optional beam endpoint intact.
var _admitted_at: Dictionary[int, int] = {}
# Keep only numbers for tracing. The desired row may already be a replacement
# when a previous physical owner is released.
var _trace_lifetimes: Dictionary[int, int] = {}
# Diagnostic snapshots belong to a single native admission. Keep exact raw
# scalar types and signed zeroes, never references to mutable movement rows.
var _trace_motion: Dictionary[int, Array] = {}
var _trace_revision := -1
var _trace_removed := -1
var _trace_removed_life := -1
# CreatureStream delivers both creature rigs (5) and ground items (6).
var _creatures: Dictionary[int, int] = {}
var _actors: Dictionary[int, Dictionary] = {}
var _highlight_inputs: Dictionary[int, Array] = {}
var _area_wind_signature: Array = []
var _placeable_lights
var _transition_targets
var _view_lights: Dictionary[int, Dictionary] = {}
var _selected_view_light := 0
var _vision_effect := 0
var _focus_color: Array[Vector3] = [Vector3.ZERO]

const CursorWindow := preload("res://tools/alloy/cursor_window.gd")
var cursor_window: CursorWindow
var area_clock_version := 0

func configure(viewport: Window) -> String:
	if DisplayServer.get_name() == "headless":
		return "Alloy requires a graphical client"
	if not GDExtensionManager.is_extension_loaded(EXTENSION):
		if GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
			return "Could not load the Alloy backend"
	for method in [&"start", &"device_open", &"device_receive", &"device_event", &"device_close",
			&"nui_receive", &"nui_event", &"nui_update", &"nui_debug", &"nui_pointer", &"nui_key",
			&"primary_model", &"begin_area", &"tileset_environment", &"area_loaded", &"grass_material", &"area_sky", &"tile_time", &"place_tile", &"place_border", &"place_static", &"set_tile_lights", &"action_marker", &"place", &"pose", &"placement_visual", &"placeable_point", &"remove",
			&"actor", &"item", &"piece", &"item_palette", &"dye", &"replace_actor_texture", &"restore_actor_texture", &"actor_pose", &"actor_motion", &"actor_footstep", &"bind_actor_events", &"unbind_actor_events", &"actor_runs", &"actor_part_pose", &"get_animation", &"load_add_in_animations", &"remove_add_in_animations", &"request_animation", &"play_animation", &"seed_actor_run", &"seal_actor", &"advance_world_scene", &"advance_world_follow", &"cx_drive_begin", &"cx_drive_end", &"cx_free_window", &"begin_look_at", &"end_look_at", &"remove_actor",
			&"animation_times", &"actor_wind", &"area_wind",
			&"weather_tileset", &"weather_placed", &"area_weather", &"shiny_water", &"particle_options", &"trigger_create", &"trigger_remove", &"trigger_highlight", &"trigger_params", &"trigger_bounds", &"nameplate_hook",
			&"cx_plates_frame", &"cx_plate_object", &"cx_plate_line", &"cx_combat_text", &"cx_plate_note", &"cx_plate_withdraw", &"cx_plate_speakers",
			&"loading_update", &"loading_draw", &"loading_pick", &"loading_art_ready", &"loading_close",
			&"loading_cover_owner", &"loading_cover_key", &"loading_cover_button",
			&"debug_sync", &"debug_event", &"debug_pointer", &"debug_key", &"debug_close",
			&"startup_draw", &"startup_close", &"movie_draw", &"movie_close", &"pre_main_open", &"pre_main_select", &"pre_main_ref", &"pre_main_label", &"pre_main_place", &"pre_main_bounds",
			&"pre_main_pick", &"pre_main_pointer", &"pre_main_press_lost", &"pre_main_draw", &"pre_main_close", &"panel_surface",
			&"pre_main_keys", &"pre_main_key", &"pre_keys_open", &"pre_video_open",
			&"level_open", &"level_presented", &"pre_login_open", &"pre_login_place", &"pre_login_drop",
			&"pre_record_begin", &"pre_record_field", &"pre_record_details", &"pre_record_row", &"pre_record_description", &"pre_lobby_info", &"pre_creation_place", &"pre_radio_place", &"pre_skills_place", &"pre_feats_place", &"pre_information_voice", &"pre_appearance_place", &"pre_appearance_begin", &"pre_appearance_piece", &"pre_appearance_pose", &"pre_appearance_color", &"pre_domains_place", &"pre_spells_place", &"pre_portrait_begin",
			&"pre_list_place", &"pre_list_begin", &"pre_list_row", &"pre_list_window", &"pre_list_rail",
			&"pre_browser_open", &"pre_browser_ref", &"pre_browser_label", &"pre_resource_progress", &"pre_browser_place", &"pre_details_place", &"pre_details_rail", &"pre_browser_bounds",
			&"pre_browser_pick", &"pre_browser_input", &"pre_browser_pointer", &"pre_browser_text", &"pre_browser_close",
			&"party_panel", &"desktop_notices", &"hud_compass", &"party_button", &"party_anchor", &"party_bounds", &"pick_party",
			&"measure_tooltip", &"place_tooltip", &"note_panel", &"note_control", &"note_view", &"note_clip", &"note_bounds",
			&"note_hit", &"note_input", &"note_pointer", &"note_text", &"note_metrics", &"note_scroll_span", &"note_scroll", &"note_close", &"party_member", &"party_locator", &"party_roster",
			&"party_scroll", &"party_scroll_span",
			&"cx_bar_flags", &"cx_tooltip_delay", &"cx_bar_open", &"cx_bar_state", &"cx_bar_slot", &"cx_bar_item", &"cx_bar_spell_tables", &"cx_bar_shortcut",
			&"cx_bar_bounds", &"cx_bar_pick", &"cx_bar_close", &"cx_bar_key", &"cx_bar_bind", &"cx_bar_event",
			&"cx_inv_begin", &"cx_inv_end", &"cx_inv_possess", &"cx_inv_show", &"cx_inv_stats",
			&"cx_inv_icon", &"cx_inv_item", &"cx_inv_remove", &"cx_inv_equipment",
			&"cx_inv_add", &"cx_inv_barter", &"cx_inv_loot", &"cx_inv_key",
			&"cx_inv_hit", &"cx_inv_flags", &"cx_inv_state", &"cx_inv_target",
			&"cx_inv_event", &"cx_inv_toggle", &"cx_inv_pointer",
			&"cx_menu_open", &"cx_menu_event", &"cx_menu_close", &"cx_menu_hit",
			&"cx_chat_begin", &"cx_chat_state", &"cx_voice_page", &"cx_chat_roster", &"cx_chat_speaker_line", &"cx_chat_key",
			&"cx_chat_pointer", &"cx_chat_hit", &"cx_chat_bounds", &"cx_chat_tell", &"cx_chat_event", &"cx_chat_close",
			&"quickbar_open", &"quickbar_origin", &"quickbar_button", &"quickbar_icon", &"quickbar_item",
			&"quickbar_bounds", &"quickbar_pick", &"quickbar_close",
			&"action_queue_art", &"action_queue_open", &"action_queue_button", &"action_queue_bounds", &"action_queue_pick", &"action_queue_close",
			&"effect_open", &"effect_button", &"effect_bounds", &"effect_pick", &"effect_close",
			&"effect_model", &"effect_pose", &"effect_reference", &"effect_play", &"effect_part", &"effect_info",
			&"effect_set_part", &"effect_curves", &"effect_prefetch", &"effect_advance", &"effect_reset_textures",
			&"effect_colour", &"effect_fades", &"equipment_colour",
			&"invite_open", &"invite_bounds", &"invite_ref", &"invite_label", &"invite_window", &"invite_pick", &"invite_close",
			&"pvp_open", &"pvp_bounds", &"pvp_ref", &"pvp_label", &"pvp_action", &"pvp_window", &"pvp_pick", &"pvp_close",
			&"pvp_row", &"pvp_rows", &"pvp_row_boxes", &"pvp_span", &"pvp_scroll",
			&"journal_note_open", &"journal_note_focus", &"journal_note_input", &"journal_note_pointer", &"journal_note_text", &"journal_note_metrics",
			&"journal_label_ref", &"journal_label", &"journal_row", &"journal_rows", &"journal_span", &"journal_scroll",
			&"journal_open", &"journal_bounds", &"journal_window", &"journal_pick", &"journal_close",
			&"sheet_open", &"sheet_character", &"sheet_field", &"sheet_details", &"sheet_entries", &"sheet_description",
			&"sheet_row", &"sheet_rows", &"sheet_row_span", &"sheet_row_scroll", &"sheet_drag", &"sheet_detail_metrics",
			&"sheet_detail_span", &"sheet_detail_scroll", &"sheet_bounds", &"sheet_window", &"sheet_pick", &"sheet_close",
			&"cursor_pixels", &"software_pointer", &"hud_text_inputs", &"map_panel", &"map_bounds", &"map_drag", &"map_viewport", &"map_tile", &"map_button",
			&"map_pin", &"map_player", &"map_bar", &"pick_map", &"close_map",
			&"light", &"unlight", &"view_light", &"remove_view_light", &"blind_lights", &"focus_lighting", &"highlight", &"target", &"camera", &"keyhole_inputs", &"map_to_screen", &"pick_segment", &"cast_ground", &"pick_world", &"cast_sight", &"draw", &"cx_options_pointer", &"cx_options_press_lost",
			&"options_open", &"options_ref", &"options_label", &"options_window", &"options_pick", &"options_bounds",
			&"options_close", &"keys_open", &"keys_ref", &"keys_label", &"keys_window", &"keys_pick", &"keys_bounds",
			&"keys_close", &"keys_rail", &"keys_page", &"keys_row",
			&"video_open", &"video_ref", &"video_label", &"video_window", &"video_pick", &"video_bounds",
			&"video_close", &"video_rail", &"video_modes", &"hide_world", &"retire", &"shutdown", &"stats", &"player_sample"]:
		if not ClassDB.class_has_method(BACKEND, method):
			return "Alloy is missing " + str(method)
	if not ClassDB.class_has_method(BACKEND, &"area_clock_version"):
		return "Rebuild the Alloy extension to identify its area clock"
	var version: Variant = ClassDB.class_call_static(BACKEND, &"area_clock_version")
	if not version is int or version not in [16, 18]: return "Unknown Alloy area clock interface"
	area_clock_version = version
	if not ClassDB.class_has_method(BACKEND, &"area_light_turn"): return "Alloy is missing area_light_turn"
	var live_inputs := [&"area_day_night", &"area_fog_range", &"weather_models", &"storm_audio", &"ui_audio", &"cx_plate_bands", &"cx_plate_language", &"cx_plate_override"]
	var legacy_inputs := [&"area_palette", &"area_lights", &"area_fog", &"cx_plate_word"]
	for method in live_inputs if version == 18 else legacy_inputs:
		if not ClassDB.class_has_method(BACKEND, method): return "Alloy is missing " + str(method)
	for method in legacy_inputs if version == 18 else live_inputs:
		if ClassDB.class_has_method(BACKEND, method): return "Conflicting Alloy input " + str(method)
	if version == 18:
		for method in [&"cursor_open", &"cursor_software", &"cursor_close", &"release_world_follow", &"cx_drive_permitted", &"cx_drive_wire", &"cx_plate_hilite"]:
			if not ClassDB.class_has_method(BACKEND, method): return "Alloy is missing " + str(method)
		cursor_window = CursorWindow.new()
		var cursor_error := cursor_window.open()
		if not cursor_error.is_empty(): return cursor_error
		cursor_window.failed.connect(_accept)
	_profile = OS.get_cmdline_user_args().has("--alloy-live-check") and not functional_check
	_root = viewport
	_root.disable_3d = true
	_root.focus_exited.connect(_redraw.cancel)
	_root.size_changed.connect(_redraw.cancel)
	process_priority = 999999
	return ""

var _pointer_active := false

# The pointer belongs to the same catalog as this frame, including the
# two sides of a loading transition. A movie has no catalog-backed scene.
func _sync_software_pointer(owner: int) -> bool:
	var session := get_tree()
	var ui = session.gameplay_ui
	var pointer = ui.mouse_cursor if is_instance_valid(ui) else session.pregame_pointer
	var rect := _root.get_visible_rect()
	var active: bool = is_instance_valid(pointer) and pointer.cx_visible and pointer.publishing \
			and not pointer.hardware_enabled and not pointer.closed and rect.has_point(pointer.cx_point) \
			and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE
	if not active and not _pointer_active: return true
	var point: Vector2i = pointer.cx_point if active else Vector2i.ZERO
	var name: String = pointer.cx_resource if active else ""
	if not _accept(ClassDB.class_call_static(BACKEND, &"software_pointer", owner, name,
			int(active and pointer.cx_centered), point.x, point.y, roundi(rect.size.x), roundi(rect.size.y))): return false
	_pointer_active = active
	return true

func _accept(reply: Variant) -> bool:
	if reply is String and reply.is_empty(): return true
	if _fault.is_empty():
		_redraw.cancel()
		_fault = "Alloy failed • " + str(reply).left(1600)
		printerr(_fault)
		set_process(false)
		failed.emit(_fault)
	return false

func player_sample() -> Dictionary:
	return _read_stats(&"player_sample")

func _world_pixels_current() -> bool:
	# A scale change can leave the physical window unchanged. The loading
	# gate and all picks must agree on the viewport of the last CX present.
	return _presented_size != Vector2i.ZERO and _root.size == _presented_size \
			and _root.get_final_transform() == _presented_transform

func world_presented(world, generation: int) -> bool:
	# Only a successful, aligned Draw opens this generation's window. The
	# managed frame counter can also include a present overtaken by a resize.
	return _frames > 0 and _fault.is_empty() and is_instance_valid(world) \
		and world.get_instance_id() == _owner_id and generation == _generation \
		and world.generation == generation and not world.closed and not world.retiring \
		and _root.visible and _root.mode != Window.MODE_MINIMIZED and _root.transparent \
		and _root.transparent_bg and _world_pixels_current()

func bind_camera(camera: Camera3D, registry, world) -> void:
	var owner: WeakRef = weakref(world)
	registry.bind_alloy_pointer(pick_segment.bind(owner))
	camera.set_meta(&"alloy_map_to_screen", map_to_screen.bind(owner))

func map_to_screen(camera: Camera3D, point: Vector3, front_only: bool, owner_ref: WeakRef) -> Vector2:
	if not world_presented(owner_ref.get_ref(), _generation) or not is_instance_valid(camera) \
			or camera != _root.get_camera_3d():
		return Vector2.INF
	return _map_point(_generation, point, front_only, _presented_transform, _presented_size)

func _map_point(generation: int, point: Vector3, front_only: bool, viewport_transform: Transform2D, size: Vector2i) -> Vector2:
	var output: Array[Vector3] = [Vector3.ZERO]
	var reply: String = ClassDB.class_call_static(BACKEND, &"map_to_screen", generation, point,
		size.x, size.y, int(front_only), output)
	if reply == "view_pending" or reply == "not_projected" or not _accept(reply): return Vector2.INF
	# CX returns fractional physical pixels from the bottom left. The widget
	# owns its logical coordinates and any final text rounding.
	var pixel := output[0]
	return viewport_transform.affine_inverse() * Vector2(pixel.x, size.y - pixel.y)

func pick_segment(camera: Camera3D, screen: Vector2, owner_ref: WeakRef) -> PackedVector3Array:
	if not world_presented(owner_ref.get_ref(), _generation) or not is_instance_valid(camera) \
			or camera != _root.get_camera_3d():
		return PackedVector3Array()
	return _pick_pixel(_generation, screen, _presented_transform, _presented_size)

static func _pointer_pixel(screen: Vector2, viewport_transform: Transform2D, size: Vector2i) -> Vector2i:
	var pixel := viewport_transform * screen
	if not pixel.is_finite() or not Rect2(Vector2.ZERO, Vector2(size)).has_point(pixel):
		return Vector2i(-1, -1)
	# CX takes integer native pixels with the bottom of the viewport at zero.
	return Vector2i(int(pixel.x), size.y - int(pixel.y))

func _pick_pixel(generation: int, screen: Vector2, viewport_transform: Transform2D, size: Vector2i) -> PackedVector3Array:
	var pixel := _pointer_pixel(screen, viewport_transform, size)
	if pixel.x < 0: return PackedVector3Array()
	var endpoints: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var reply: String = ClassDB.class_call_static(BACKEND, &"pick_segment", generation,
		pixel.x, pixel.y, size.x, size.y, endpoints)
	if reply == "view_pending" or not _accept(reply): return PackedVector3Array()
	return PackedVector3Array(endpoints)

static func window_sizes_match(state: Dictionary, size: Vector2i) -> bool:
	return state.width == size.x and state.height == size.y \
		and state.screenW == size.x and state.screenH == size.y \
		and state.swapWidth == size.x and state.swapHeight == size.y \
		and state.renderWidth > 0 and state.renderHeight > 0 \
		and state.renderWidth == state.targetRenderWidth and state.renderHeight == state.targetRenderHeight

func stats() -> Dictionary:
	var value := _read_stats(&"stats")
	if _follow_ready and _follow_receipt.get("generation") == _generation:
		value.cameraFollow = _follow_receipt.duplicate(true)
	return value

func _read_stats(method: StringName) -> Dictionary:
	if not _started: return {}
	var raw: Variant = ClassDB.class_call_static(BACKEND, method)
	if raw is String:
		var value: Variant = JSON.parse_string(raw)
		if value is Dictionary: return value
	_accept("Cannot read Alloy frame counters")
	return {}

static func publish_keyhole_inputs(generation: int, free_camera: bool, cutscene: bool, policy: KeyholePolicy) -> String:
	# CX reads the two enable slots independently and orders the diameters at upload.
	var values := policy.values
	return ClassDB.class_call_static(BACKEND, &"keyhole_inputs", generation, int(free_camera), int(cutscene),
		int(values.enabled), int(policy.draw_requested), values["min-diameter"], values["max-diameter"], values["min-z-offset"])

func sync_particles(enabled: bool, shadows: int = -1) -> bool:
	if not _owner_id: return true
	return _accept(ClassDB.class_call_static(BACKEND, &"particle_options", _generation, int(enabled), shadows))

func sync_shiny_water(enabled: bool) -> bool:
	# Edits outside an area are read from the preferences on the next admission.
	if not _owner_id: return true
	return _accept(ClassDB.class_call_static(BACKEND, &"shiny_water", _generation, int(enabled)))

func _ensure_started() -> bool:
	if _started: return true
	var handle := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, _root.get_window_id())
	_started = _accept(ClassDB.class_call_static(BACKEND, &"start", handle, int(get_tree().native_point_shadow_limit())))
	return _started

# Login can precede the first area by several network deliveries. Register the
# real camera settings before CX receives its first server hold.
func device_message(connection: int, message: Dictionary) -> void:
	if not _fault.is_empty(): return
	match message.kind:
		"cx-device-open":
			if _device_connection >= 0 or connection < 0:
				_accept("Invalid CX login lifetime")
				return
			var endpoint: Variant = message.get("endpoint")
			if not endpoint is String or endpoint.is_empty():
				_accept("Missing CX server endpoint")
				return
			if not _close_startup() or not _ensure_started(): return
			var minors: Variant = message.get("feedbackMinors")
			if not minors is Array or minors.size() != 6:
				_accept("Missing CX player request IDs")
				return
			for code in minors:
				if not (code is int or code is float) or code != int(code) or code <= 0 or code > 255:
					_accept("Invalid CX player request ID")
					return
			if _accept(ClassDB.class_call_static(BACKEND, &"device_open", connection, PackedByteArray(minors), endpoint)):
				_device_connection = connection
				var session = get_tree()
				if _device_events(session):
					session.send({"kind":"cx-login-complete", "connection":connection})
		"cx-device-close":
			close_device(connection)
		"cx-device":
			if connection != _device_connection or not message.get("data") is String:
				_accept("Invalid CX device delivery")
				return
			var bytes := Marshalls.base64_to_raw(message.data)
			_accept(ClassDB.class_call_static(BACKEND, &"device_receive", connection, bytes))

func close_device(connection: int) -> void:
	if _device_connection < 0 or connection != _device_connection: return
	_device_connection = -1
	_accept(ClassDB.class_call_static(BACKEND, &"device_close", connection))

func _device_events(session) -> bool:
	while _device_connection >= 0:
		var event: Variant = ClassDB.class_call_static(BACKEND, &"device_event", _device_connection)
		if not event is Array: return _accept(event)
		if event.is_empty(): break
		if event[0] == "cx-property":
			session.send({"kind":event[0], "connection":_device_connection, "value":event[1], "name":event[2]})
		else:
			session.send({"kind":event[0], "connection":_device_connection, "minor":event[1], "ascii":event[2]})
	return true

const PreMain = preload("res://tools/alloy/cx_pre_main.gd")
const MenuKeys = preload("res://tools/alloy/pre_main_keys.gd")
var _hud_keys := MenuKeys.WindowSource.new()
var _main_serial := 0
var _login
var _login_view := -1
var _login_revision := -1

# A live Level Up ticket uses the area's catalog, separate from the
# pregame chooser. The monotonically increasing view protects late hits.
var _level_panel
var _level_view := -1
var _level_revision := -1
var _level_notice
var _level_child_view := -1
var _level_child_revision := -1

func _release_level_notice() -> bool:
	if _level_child_view <= 0: return true
	if is_instance_valid(_level_notice):
		_level_notice.cancel_input()
		_level_notice.presented = false
		_level_notice.view = -1
	var view := _level_child_view
	_level_child_view = -1
	_level_child_revision = -1
	_level_notice = null
	return _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_close", view))

func _release_level() -> bool:
	if not _release_level_notice(): return false
	if _level_view <= 0: return true
	if is_instance_valid(_level_panel):
		_level_panel.cancel_input()
		_level_panel.presented = false
		_level_panel.view = -1
	var view := _level_view
	_level_view = -1
	_level_revision = -1
	_level_panel = null
	return _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_close", view))

func _sync_level(epoch: int, controlled: int) -> bool:
	var ui = get_tree().gameplay_ui
	var panel = null
	var notice = null
	if is_instance_valid(ui) and not ui.closed and ui.presentation_admitted and is_instance_valid(ui.desktop):
		var level = ui.desktop.level_owner
		if is_instance_valid(level) and level.ui.wanted and is_instance_valid(level.source_runtime):
			panel = level.source_runtime.frontend.alloy_dialog()
			notice = level.source_runtime.frontend.alloy_notice()
	if _level_child_view > 0 and (notice == null or notice != _level_notice or notice.revision != _level_child_revision):
		if not _release_level_notice(): return false
	if _level_view > 0 and (panel == null or panel != _level_panel or panel.revision != _level_revision):
		if not _release_level(): return false
	if panel == null: return true
	if _level_view <= 0:
		_main_serial += 1
		if not _accept(ClassDB.class_call_static(BACKEND, &"level_open", _main_serial, epoch, controlled,
				panel.role, ui.desktop.level_owner.ui.request_serial)): return false
		_level_panel = panel
		_level_view = _main_serial
		_level_revision = panel.revision
		panel.view = _level_view
		if not _accept(panel.admit()): return false
	if not _accept(panel.sync()): return false
	if notice == null: return true
	if _level_child_view <= 0:
		_main_serial += 1
		if not _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_open", _level_view, _main_serial, notice.role)): return false
		_level_panel.presented = false
		_level_notice = notice
		_level_child_view = _main_serial
		_level_child_revision = notice.revision
		notice.view = _level_child_view
		if not _accept(notice.admit()): return false
	return _accept(notice.sync())

func _level_presented(visible: bool) -> void:
	if is_instance_valid(_level_notice):
		_level_notice.presented = visible and _level_child_view == _level_notice.view \
			and _level_child_revision == _level_notice.revision and _level_notice.is_current()
	if is_instance_valid(_level_panel):
		_level_panel.presented = visible and _level_child_view <= 0 and _level_view == _level_panel.view \
			and _level_revision == _level_panel.revision and _level_panel.is_current()


func _release_profiles(retiring := false) -> bool:
	if _login_view < 0: return true
	var view := _login_view
	if is_instance_valid(_login):
		_login.cancel_input()
		_login.presented = false
		_login.view = -1
		if retiring and _login.visible: _login.close_panel()
	_login = null
	_login_view = -1
	_login_revision = -1
	return _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_close", view))

func _sync_profiles(owner: int, in_world: bool) -> bool:
	var profiles = get_tree().get("login_profiles")
	var active: bool = is_instance_valid(profiles) and profiles.visible
	if _login_view >= 0 and (not active or _login != profiles or _login_revision != profiles.revision):
		if not _release_profiles(): return false
	if not active: return true
	if _login_view < 0:
		_main_serial += 1
		if not _accept(ClassDB.class_call_static(BACKEND, &"pre_login_open", _main_serial, owner, int(in_world))): return false
		_login = profiles
		_login_revision = profiles.revision
		_login_view = _main_serial
		profiles.view = _login_view
		if not _accept(profiles.admit()): return false
	return _accept(profiles.sync())

func _profiles_presented(success: bool) -> void:
	if not success: _level_presented(false)
	if is_instance_valid(_login):
		_login.presented = success and _login.visible and _login.view == _login_view and _login.revision == _login_revision

var _main_view := -1
var _main_page: PreMain
var _splash_only := false
var _startup_splash
signal startup_presented(splash, view: int, menu_shown: bool)
var _dialog
var _dialog_view := -1
var _dialog_revision := -1
var _notice
var _notice_view := -1
var _notice_revision := -1
var _main_child
var _main_size := Vector2i.ZERO
var _main_transform := Transform2D.IDENTITY

func window_accepts_input() -> bool:
	# Cancel belongs to the current load. A retired cover must not pass
	# Escape or Options to the next page while its first draw waits.
	if loading_covers_world and (not is_instance_valid(_loading_panel) or not _loading_panel.blocks_input()): return false
	return is_instance_valid(_root) and _root.visible and _root.mode != Window.MODE_MINIMIZED \
			and _root.has_focus() and not _main_presenting and not _presenting and _fault.is_empty()

func _menu_pixels_current() -> bool:
	return _main_size != Vector2i.ZERO and _root.size == _main_size and _root.get_final_transform() == _main_transform

func local_input_ready() -> bool:
	if not window_accepts_input() or not _root.transparent_bg or _loading_owner: return false
	# The session can begin loading before this node's late frame callback
	# has assigned a loading ticket. Revoke pending local input first.
	if is_inside_tree() and get_tree().loading_blocks_gameplay(): return false
	if _main_view >= 0: return _menu_pixels_current()
	return _owner_id != 0 and _world_pixels_current()
var _retired_observation: Dictionary

func retired_stats() -> Dictionary:
	return _retired_observation.duplicate(true)

func _active_main_child(ui):
	if ui.page == "keys": return ui.keys
	if ui.page == "video": return ui.video
	return null

func _release_main_child() -> bool:
	var child = _main_child
	_main_child = null
	return not is_instance_valid(child) or _accept(child.release())

func _forget_notice() -> void:
	if is_instance_valid(_notice):
		_notice.presented = false
		_notice.view = -1
	_notice = null
	_notice_view = -1
	_notice_revision = -1

func _forget_dialog() -> void:
	_forget_notice()
	if is_instance_valid(_dialog):
		_dialog.cancel_input()
		_dialog.presented = false
		_dialog.view = -1
	_dialog = null
	_dialog_view = -1
	_dialog_revision = -1

func _admit_dialog(dialog, view: int) -> bool:
	_dialog = dialog
	_dialog_revision = dialog.revision
	_dialog_view = view
	dialog.view = view
	return _accept(dialog.admit())

# The window can retain a CX panel image across catalog and area admission.
# It grants neither a menu or loading hit nor world camera readiness.
var _panel_image_size := Vector2i.ZERO

func _keep_panel_image(keep: bool, retiring := false) -> void:
	if _panel_image_size == Vector2i.ZERO and not retiring: return
	keep = keep and _panel_image_size != Vector2i.ZERO and _root.visible and _root.mode != Window.MODE_MINIMIZED \
			and _root.size == _panel_image_size and _root.transparent_bg and _fault.is_empty()
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"panel_surface", _generation if _owner_id else -1, int(keep))
	if reply != "window_pending" and _accept(reply) and keep: return
	_panel_image_size = Vector2i.ZERO
	_root.transparent_bg = false
	if _loading_owner: _loading_lost()

var _startup_active := false

func _close_startup() -> bool:
	if not _startup_active: return true
	_startup_active = false
	return _accept(ClassDB.class_call_static(BACKEND, &"startup_close"))

func _startup_frame(indicator: Dictionary, delta: float) -> void:
	if _main_view >= 0 and not _close_main(true): return
	var size := _root.size
	if _root.mode == Window.MODE_MINIMIZED or not _root.visible or size.x <= 0 or size.y <= 0:
		_keep_panel_image(false)
		return
	if not _ensure_started(): return
	if not _root.transparent:
		_root.transparent = true
		if not _root.transparent:
			_accept("The startup window refused transparency")
			return
	_startup_active = true
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"startup_draw", size.x, size.y,
		delta, _root.content_scale_factor, indicator.text, indicator.completed, indicator.total)
	if reply == "window_pending" or not _accept(reply):
		_keep_panel_image(false)
		_root.transparent_bg = false
		return
	_panel_image_size = size
	_root.transparent_bg = true

func _close_main(replacing := false) -> bool:
	if not _close_startup(): return false
	if _main_view < 0:
		_keep_panel_image(replacing)
		return _fault.is_empty()
	var released := _loading_owner <= 0 or _close_loading_panel()
	released = _release_profiles(true) and released
	released = _release_main_child() and released
	_forget_dialog()
	var view := _main_view
	_main_view = -1
	_splash_only = false
	_startup_splash = null
	_main_size = Vector2i.ZERO
	if is_instance_valid(_main_page):
		_main_page.cancel_input()
		_main_page.view = -1
		_main_page.presented = false
	_main_page = null
	if not _accept(ClassDB.class_call_static(BACKEND, &"pre_main_close", view)): return false
	_keep_panel_image(replacing and released, true)
	pregame_retired.emit(view)
	return released and _fault.is_empty()

func _entry_covered(session, page: PreMain) -> bool:
	var profiles = session.get("login_profiles")
	return not page.input_allowed() or (is_instance_valid(profiles) and profiles.visible)

func release_chooser(chooser, gameplay) -> void:
	# The session catalog is retired synchronously, before the next UI tick.
	if not is_instance_valid(_dialog): return
	var front = gameplay.creator.source_frontend if is_instance_valid(gameplay) and is_instance_valid(gameplay.creator) else null
	if _dialog == chooser or (is_instance_valid(front) and _dialog.get_parent() == front): _close_main(not get_tree().get("closing"))

# While CX owns the movie rows, PanelSurface cannot inspect this image.
# Only a successful release can hand its last aligned extent to the menu.
var _movie_image_size := Vector2i.ZERO

# The decoder's clock drives startup, even before a menu catalog exists.
# An unavailable surface consumes no CX frame. The next decode can try again.
func movie_frame(rows: PackedByteArray, width: int, height: int, display: Vector2i, delta: float) -> bool:
	if not _fault.is_empty() or not _close_startup() or not _ensure_started(): return false
	# Playback owns the surface from this point, including release.
	_movie_image_size = Vector2i.ZERO
	_panel_image_size = Vector2i.ZERO
	var size := _root.size
	if _root.mode == Window.MODE_MINIMIZED or not _root.visible or size.x <= 0 or size.y <= 0:
		_root.transparent_bg = false
		return false
	if not _root.transparent:
		_root.transparent = true
		if not _root.transparent: return _accept("The movie window refused transparency")
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"movie_draw", size.x, size.y,
		delta, _root.content_scale_factor, width, height, display.x, display.y, rows)
	if reply in ["textures_pending", "window_pending"]:
		_root.transparent_bg = false
		return false
	_root.transparent_bg = _accept(reply)
	if _root.transparent_bg: _movie_image_size = size
	return _root.transparent_bg

func movie_close() -> void:
	if not _started: return
	var last := _movie_image_size
	_movie_image_size = Vector2i.ZERO
	if not _accept(ClassDB.class_call_static(BACKEND, &"movie_close")):
		_panel_image_size = Vector2i.ZERO
		_root.transparent_bg = false
		return
	# The worker sends clip-ended and then closes the queue separately.
	# A second close has no new image and must not discard the first one.
	if last != Vector2i.ZERO: _panel_image_size = last
	_keep_panel_image(not get_tree().get("closing"), true)

func movie_failed(reason: String) -> void:
	_accept("Movie playback failed • " + reason)

# Both upload and vault Play dismiss the chooser at "character".
# The server sends the loading announcement later, even on a local join.
func _waiting_for_lobby(session, lobby) -> bool:
	return is_instance_valid(lobby) and lobby.connection == session.session_connection \
			and lobby.connection != session.cancelled_connection \
			and lobby.state.get("phase") in ["connecting", "resources", "resources-unavailable", "character-selection", "character-rejected", "character"]

func _main_frame(session, delta: float) -> void:
	var menu = session.get("render_menu")
	var browser = session.get("server_browser")
	var lobby = session.get("character_lobby")
	var status = lobby.connect_status if is_instance_valid(lobby) else null
	var joining: bool = is_instance_valid(status) and status.visible
	var chooser = lobby.native_chooser if is_instance_valid(lobby) else null
	var selecting: bool = is_instance_valid(chooser) and chooser.visible
	var game = session.get("gameplay_ui")
	var creator = game.creator if is_instance_valid(game) and game.alloy_party else null
	var front = creator.source_frontend if is_instance_valid(creator) and creator.phase != "closed" else null
	var creation = front.alloy_dialog() if is_instance_valid(front) else null
	var creating: bool = is_instance_valid(creation) and creation.visible
	if (joining and selecting) or (creating and (joining or selecting)):
		_accept("Overlapping CX connection, selection or creation")
		return
	if (joining and not status.is_current()) or (selecting and not chooser.is_current()) or (creating and not creation.is_current()):
		# A direct join can precede the base catalog. Retire the last
		# interactive browser view while the status screen is waiting.
		_close_main(true)
		return
	var current: bool = not joining and not selecting and not creating and is_instance_valid(browser) and browser.wanted and browser.entry_menu is PreMain
	var entry: bool = current and browser.entry_menu.visible
	var dialog = status if joining else chooser if selecting else creation if creating else null
	var notice = null
	if selecting and is_instance_valid(lobby.confirmation) and lobby.confirmation.visible:
		if not lobby.confirmation.is_current():
			_accept("Expired CX character confirmation")
			return
		notice = lobby.confirmation
	if creating and (creation in [front.feats, front.spells, front.associate] \
			or is_instance_valid(creator.tail) and creation == creator.tail.information) and creation.popup.wanted:
		if not creation.popup.is_current():
			_accept("Expired CX character choice popup")
			return
		notice = creation.popup
	if current:
		var profile = browser.profile_dialog
		if is_instance_valid(profile) and profile.visible:
			# A browser error can also appear without an open player-name editor.
			if profile.external_notice:
				dialog = profile.notice
			else:
				dialog = profile
				if profile.notice.is_current(): notice = profile.notice
		elif is_instance_valid(browser.password_dialog) and browser.password_dialog.visible:
			dialog = browser.password_dialog
		elif is_instance_valid(browser.direct_dialog) and browser.direct_dialog.visible:
			dialog = browser.direct_dialog
		elif is_instance_valid(browser.filter_dialog) and browser.filter_dialog.visible:
			dialog = browser.filter_dialog
		elif is_instance_valid(browser.details_dialog) and browser.details_dialog.visible:
			dialog = browser.details_dialog
		else:
			dialog = browser.native_browser
		if not is_instance_valid(dialog) or not dialog.is_current():
			dialog = null
			notice = null
	var browsing: bool = entry or dialog != null
	var ui = creation if creating else chooser if selecting else browser if browsing and not joining else (menu.pregame if is_instance_valid(menu) else null)
	# Only the initial page has a pre-catalog lifetime. Keep its last
	# presentation under the transparent input window as the menu opens.
	var indicator: Dictionary = {}
	if not browsing and not current and _device_connection < 0 and is_instance_valid(ui):
		if is_instance_valid(ui.startup_movies) and ui.startup_movies.active:
			_close_main(true)
			return
		indicator = ui.startup_indicator()
		if not indicator.is_empty() and ui.page == "main" and (not is_instance_valid(ui.main) or not ui.main.visible):
			_startup_frame(indicator, delta)
			return
	if not _close_startup(): return
	if not browsing and (not is_instance_valid(ui) or ui.closed or not ui.wanted or not ui.main is PreMain):
		# The browser clears its pages before asking for the new list.
		# Connection, creation and return can also precede their first dialog.
		var pending: bool = current or session.return_to_browser or session.return_to_main_menu \
				or not session.pending_creator.is_empty() or is_instance_valid(front) \
				or _waiting_for_lobby(session, lobby)
		_close_main(pending)
		return
	var options: bool = not browsing and ui.page == "options"
	var page: PreMain = (browser.entry_menu if entry else null) if browsing else (ui.options if options else ui.main)
	var shown: bool = page != null and (entry or options or ui.page == "main") and page.visible
	# The original main-menu panel still exists underneath pregame Options.
	# Movie playback, loading and the browser have no such lifetime.
	var child: bool = not browsing and ui.page in ["options", "client-settings", "client-tools", "keys", "video", "storage"]
	var splash = ui.startup_splash if not browsing and ui.page == "main" else null
	var splash_active: bool = is_instance_valid(splash) and splash.is_native_active()
	if not shown and not child and dialog == null and not splash_active:
		_close_main(true)
		return
	# The server browser has its own catalog lifetime and never owns the
	# main-menu settings gear. A new browser context retires old picks.
	# A dialog opened from a list has no other CX page. Its
	# lifetime ends with the dialog. A request from Multiplayer shares
	# that page's catalog and only releases its own controls.
	if _main_view >= 0:
		var same_dialog: bool = dialog != null and dialog == _dialog and dialog.revision == _dialog_revision
		var keep: bool
		if not browsing: keep = is_instance_valid(_main_page) and _main_page in [ui.main, ui.options]
		elif entry: keep = _main_page == page and page.layout_ready
		else: keep = _main_page == null and same_dialog
		if not keep:
			if not _close_main(true): return
		elif _dialog_view > 0 and not same_dialog:
			if not _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_close", _dialog_view)): return
			_forget_dialog()
		elif _notice_view > 0 and (notice == null or notice != _notice or notice.revision != _notice_revision):
			if not _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_close", _notice_view)): return
			_forget_notice()
	if _main_size != Vector2i.ZERO and not _menu_pixels_current():
		pre_main_press_lost()
		_main_size = Vector2i.ZERO
	var active = null if browsing else _active_main_child(ui)
	if is_instance_valid(_main_child) and _main_child != active:
		if not _release_main_child(): return
	var size := _root.size
	if _root.mode == Window.MODE_MINIMIZED or not _root.visible or size.x <= 0 or size.y <= 0:
		_keep_panel_image(false)
		_profiles_presented(false)
		if is_instance_valid(_main_child): _main_child.presented = false
		if _main_view >= 0:
			_main_size = Vector2i.ZERO
			if is_instance_valid(_main_page): _main_page.presented = false
			if is_instance_valid(_dialog): _dialog.presented = false
			if is_instance_valid(_notice): _notice.presented = false
		return
	if _main_view < 0:
		if options or active != null:
			_accept("Pregame Options requires the active main-menu catalog")
			return
		if (not shown and dialog == null and not splash_active) or not _ensure_started() or not _publish_text_inputs(): return
		_main_serial += 1
		var role: int = dialog.role if page == null else int(entry)
		if not _accept(ClassDB.class_call_static(BACKEND, &"pre_main_open", _main_serial, ui.catalog, role)): return
		_main_page = page
		_main_view = _main_serial
		if page == null:
			if not _admit_dialog(dialog, _main_view): return
		else:
			page.view = _main_view
			if not entry and not _accept(MenuKeys.attach(_main_view)): return
			_splash_only = splash_active and not shown
			if not _splash_only and not _accept(page.admit()): return
	elif _splash_only and shown and page == _main_page:
		if not _accept(page.admit()): return
		_splash_only = false
	elif shown and (page != _main_page or not page.layout_ready):
		# A login dialog validates its parent on close. Withdraw it while the
		# old page is still current, even if both changed during one update.
		if not _release_profiles(): return
		_splash_only = false
		_main_serial += 1
		if not _accept(ClassDB.class_call_static(BACKEND, &"pre_main_select", _main_view, _main_serial, int(options))): return
		_main_page.cancel_input()
		_main_page.presented = false
		_main_page.view = -1
		_main_page = page
		_main_view = _main_serial
		_main_size = Vector2i.ZERO
		page.view = _main_view
		if not _accept(page.admit()): return
	if not _root.transparent:
		_root.transparent = true
		if not _root.transparent:
			_accept("The pregame UI window refused transparency")
			return
	if dialog != null and _dialog_view < 0:
		_main_serial += 1
		if not _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_open", _main_view, _main_serial, dialog.role)): return
		if not _admit_dialog(dialog, _main_serial): return
	if notice != null and _notice_view < 0:
		_main_serial += 1
		if not _accept(ClassDB.class_call_static(BACKEND, &"pre_browser_open", _dialog_view, _main_serial, notice.role)): return
		dialog.presented = false
		_notice = notice
		_notice_revision = notice.revision
		_notice_view = _main_serial
		notice.view = _notice_view
		if not _accept(notice.admit()): return
	var covered: bool = (entry and (dialog != null or _entry_covered(session, page))) or (page != null and is_instance_valid(session.login_profiles) and session.login_profiles.visible)
	if covered: page.cancel_input()
	if shown and not _sync_main_surface(page): return
	if dialog != null and not _sync_main_surface(dialog): return
	if notice != null and not _sync_main_surface(notice): return
	var keys_view := 0
	var video_view := 0
	if active != null:
		_main_child = active
		if not _accept(active.sync_pregame(_main_view)): return
		if active == ui.keys: keys_view = active.view
		else: video_view = active.view
	if not browsing and not _accept(MenuKeys.state(_main_view, _root)): return
	if not _sync_profiles(_main_view, false): return
	if not _sync_software_pointer(_main_view): return
	var viewport_transform := _root.get_final_transform()
	_main_presenting = true
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"pre_main_draw", _main_view, size.x, size.y,
		delta, _root.content_scale_factor, int(shown), keys_view, video_view, int(covered), maxi(0, _dialog_view), maxi(0, _notice_view),
		int(splash_active), splash.alpha if splash_active else 0.0, indicator.get("text", ""))
	_finish_main_call()
	if not _fault.is_empty(): return
	if reply == "textures_pending" and _menu_pixels_current() and (_main_page == null or _main_page.presented == shown) \
			and (active == null or active.presented) and (_login_view < 0 or _login.presented) \
			and (dialog == null or dialog.presented or notice != null and notice.presented or _login_view >= 0): return
	if reply in ["textures_pending", "window_pending", "art_pending"] or not _accept(reply):
		_profiles_presented(false)
		_keep_panel_image(reply in ["textures_pending", "art_pending"])
		if _panel_image_size == Vector2i.ZERO: _root.transparent_bg = false
		_main_size = Vector2i.ZERO
		if _main_page != null: _main_page.presented = false
		if dialog != null: dialog.presented = false
		if notice != null: notice.presented = false
		if active != null: active.presented = false
		return
	_main_size = size
	_main_transform = viewport_transform
	_panel_image_size = size
	_startup_splash = splash if splash_active else null
	if splash_active: splash.native_presented()
	_profiles_presented(true)
	_root.transparent_bg = true
	if _main_page != null: _main_page.presented = shown
	if dialog != null: dialog.presented = notice == null and _login_view < 0
	if notice != null: notice.presented = true
	if active != null: active.on_presented()
	if splash_active: startup_presented.emit(splash, _main_view, shown)

# Win32 can report focus loss during list placement as well as presentation.
# Cancel local capture immediately. Deliver the CX release once the managed
# call returns and only if the same menu still owns the press.
var _main_presenting := false
var _main_lost_view := -1

func _sync_main_surface(surface) -> bool:
	_main_presenting = true
	var reply: Variant = surface.sync()
	_finish_main_call()
	return _fault.is_empty() and _accept(reply)

func _finish_main_call() -> void:
	_main_presenting = false
	if _main_lost_view >= 0:
		var lost := _main_lost_view
		_main_lost_view = -1
		if lost == _main_view: pre_main_press_lost()

func pre_main_press_lost() -> void:
	if _loading_owner:
		_loading_hover = false
		_loading_pressed = false
		return
	if _main_view < 0 or not _fault.is_empty(): return
	if is_instance_valid(_main_page): _main_page.cancel_input()
	if is_instance_valid(_main_child): _main_child.cancel_input()
	if is_instance_valid(_dialog): _dialog.cancel_input()
	if is_instance_valid(_notice): _notice.cancel_input()
	if _main_presenting:
		_main_lost_view = _main_view
		return
	_accept(ClassDB.class_call_static(BACKEND, &"pre_main_press_lost", _main_view))

func pre_main_input(event: InputEvent) -> bool:
	if not window_accepts_input(): return false
	if _loading_owner:
		if event is InputEventMouse: return _loading_input(event)
		return false
	if _main_view < 0 or not _root.transparent_bg or not is_inside_tree(): return false
	if not _menu_pixels_current():
		pre_main_press_lost()
		return event is InputEventMouse or event is InputEventKey
	var profiles = get_tree().get("login_profiles")
	if is_instance_valid(profiles) and profiles.visible: return true
	if _dialog_view > 0:
		if not is_instance_valid(_dialog) or _dialog.revision != _dialog_revision or _dialog.view != _dialog_view: return false
		if _notice_view > 0:
			if not is_instance_valid(_notice) or _notice.revision != _notice_revision or _notice.view != _notice_view \
					or not _notice.is_visible_in_tree(): return false
			return _notice.input(event)
		return _dialog.is_visible_in_tree() and _dialog.input(event)
	if is_instance_valid(_startup_splash) and _startup_splash.is_native_active() and _startup_splash.covers_menu():
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_startup_splash.finish()
		# Escape follows the pregame owner's existing skip route.
		return event is InputEventMouse
	if not is_instance_valid(_main_page): return false
	var menu = get_tree().get("render_menu")
	if not is_instance_valid(menu) or not is_instance_valid(menu.pregame): return false
	var ui = menu.pregame
	var entry := _main_page.is_multiplayer
	if entry:
		if _entry_covered(get_tree(), _main_page):
			_main_page.cancel_input()
			return false
	else:
		if ui.closed or not ui.wanted or _main_page not in [ui.main, ui.options]: return false
		if ui.page in ["main", "options"] and not _main_page.is_visible_in_tree(): return false
	if not entry and event is InputEventKey:
		var used: Variant = MenuKeys.key(_main_view, _root, event)
		if used is bool: return used
		_accept(used)
		return true
	if not event is InputEventMouse: return false
	# The pregame page keeps its drag, but its press went through CX.
	# Pair the left release there before a stock action can replace the page.
	var releasing: bool = event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed
	if _main_page.has_pointer_capture() and not releasing:
		return _main_page.pointer(event, _main_page.pick(event.position))
	var button := 0
	var wheel := 0
	var down := false
	if event is InputEventMouseButton:
		down = event.pressed
		match event.button_index:
			MOUSE_BUTTON_LEFT: button = 1
			MOUSE_BUTTON_MIDDLE: button = 2
			MOUSE_BUTTON_RIGHT: button = 3
			MOUSE_BUTTON_XBUTTON1: button = 4
			MOUSE_BUTTON_XBUTTON2: button = 5
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if not down: return false
				wheel = 1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1
			_: return false
	var active = null if entry else _active_main_child(ui)
	var child: bool = is_instance_valid(_main_child) and _main_child == active and active.presented
	if child and _main_child.has_pointer_capture() and not releasing:
		return _main_child.pointer(event, button, down, wheel, _main_child.pick(event.position))
	if not entry and not _accept(MenuKeys.state(_main_view, _root, event)): return true
	var hit: int = _main_child.pick(event.position) if child else _main_page.pick(event.position)
	var pixel := Vector2i((_main_transform * event.position).floor())
	var flags: Variant = ClassDB.class_call_static(BACKEND, &"pre_main_pointer", _main_view, pixel.x, pixel.y,
		button, int(down), 2 if event is InputEventMouseButton and event.double_click else 1, wheel,
		int(hit >= 0), hit, _main_child.hint_text(hit) if child else _main_page.hint_text(hit))
	if not flags is int:
		_accept(flags)
		return true
	# A binding wait receives keys before the menu. Respect CX's keyboard
	# claim both for a current wait and for presses on still-exposed rows.
	if not entry and flags & 4 and ui.page == "keys":
		ui.keys.stop_capture()
		if child and down and button == 1 and hit >= _main_child.FIRST: return true
	if flags & 1: return true
	if child: return active.pointer(event, button, down, wheel, hit)
	return _main_page.pointer(event, hit)

func _publish_text_inputs() -> bool:
	var code: int = TextEncoding.legacy_codepage if TextEncoding.legacy_codepage != 0 else TextEncoding.LANGUAGE_CODES[0]
	var table := TextEncoding.codepage_table(code)
	if table.is_empty(): return _accept("Missing active HUD code page %d" % code)
	return _accept(ClassDB.class_call_static(BACKEND, &"hud_text_inputs", PackedInt32Array(table.single),
		PackedInt32Array(TextInputs.KEYS), KEY_MASK_CTRL, KEY_MASK_SHIFT, _hud_keys))

func _begin(world, settings) -> bool:
	if not _ensure_started() or not _publish_text_inputs(): return false
	_retired_observation = {}
	_follow_ready = false
	_follow_receipt = {}
	_drive_ticket = 0
	_generation = world.generation
	_replay_requested = false
	_area_acknowledged = false
	_owner_id = world.get_instance_id()
	_frames = 0
	if not _accept(world.terrain.begin_alloy_area(_generation, _profile)):
		return false
	if area_clock_version == 18:
		if not is_instance_valid(world.effects) or not is_instance_valid(world.effects.world_audio):
			return _accept("Missing area sound owner")
		if not _accept(ClassDB.class_call_static(BACKEND, &"storm_audio", _generation, world.effects.world_audio)):
			return false
		if not _accept(ClassDB.class_call_static(BACKEND, &"ui_audio", _generation, world.effects.world_audio)):
			return false
	return sync_shiny_water(settings.stock_shiny_water) and _bind_objects(world)

func _bind_objects(world) -> bool:
	_placeable_lights = world.placeable_lights
	if not is_instance_valid(_placeable_lights): return _accept("Missing placeable light owner")
	if not _accept(_placeable_lights.bind_alloy(_generation)): return false
	world.instance_ready.connect(_object_changed)
	world.instance_state_changed.connect(_object_changed)
	world.instance_removed.connect(_object_removed)
	world.alloy_program_texture.connect(_program_texture)
	# The terrain definition may arrive after the first object publications.
	for id in world.instances:
		if world.desired.has(id): _object_changed(id, world.desired[id].object, world.instances[id])
	return true

func prop_count() -> int:
	return _placed.size()

func owns_prop(id: int, owner: Node3D) -> bool:
	return is_instance_valid(owner) and _placed.get(id, 0) == owner.get_instance_id()

func actor_count() -> int:
	var count := 0
	for id in _actors:
		if _creatures.get(id) == 5: count += 1
	return count

func owns_actor(id: int, owner: Node3D) -> bool:
	return is_instance_valid(owner) and _actors.has(id) and _actors[id].owner == owner.get_instance_id()

# A replacement can already be staged while the old rig is live. Loose
# items have an admitted rig too, but no creature motion or combat owner.
func owns_nui_actor(world, id: int, kind: int) -> bool:
	if not is_instance_valid(world) or world.get_instance_id() != _owner_id or _creatures.get(id) != kind: return false
	var actor: Variant = world.instances.get(id)
	if not owns_actor(id, actor) or not _admitted(world, id, actor): return false
	if world.desired[id].object.objectType != kind or _actors[id].key != world.installed[id] \
			or _actors[id].rigs != actor.rigs: return false
	if kind == 6: return true
	if kind != 5 or actor.has_meta(GoreModel.BODY_PARTS_REVISION): return false
	var combat = world.combat
	return world.motion.objects.has(id) \
		and is_instance_valid(combat) and is_instance_valid(combat.rigs) and combat.rigs.targets.get(id) == actor.rigs \
		and not world.alloy_creature_models.get(id, []).is_empty()

# Explicit local inspection only. Read queues while the entire admitted
# actor is current. No handback, clip lookup, animation or presentation.
func inspect_actor_runs(world, id: int, kind: int) -> Dictionary:
	if _presenting or _main_presenting or not _fault.is_empty():
		return {"available":false, "reason":"renderer-busy-or-failed"}
	if not owns_nui_actor(world, id, kind):
		return {"available":false, "reason":"actor-not-current"}
	var rigs = _actors[id].rigs
	if not is_instance_valid(rigs) or not rigs.alloy_actor_bound(id) or not rigs.alloy_error.is_empty():
		return {"available":false, "reason":"actor-not-bound"}
	var models: Array = rigs.entities.get(id, {}).get("models", [])
	var plan: Array = world.alloy_creature_models.get(id, [])
	if models.is_empty() or plan.size() != models.size():
		return {"available":false, "reason":"piece-count-mismatch"}
	var pieces := []
	for index in models.size():
		if models[index].get("alloy_piece") != index:
			return {"available":false, "reason":"piece-binding-mismatch"}
		var rows: Variant = ClassDB.class_call_static(BACKEND, &"actor_runs", _generation, id, index)
		if not rows is Array:
			return {"available":false, "reason":str(rows), "index":index}
		# Keep CX's queue order. An overlay can precede the base animation.
		# The raw blend precedes CX's world crossfade weight adjustment.
		var runs := []
		for row: Array in rows:
			runs.append({"clip":row[0], "flags":row[1], "rate":row[2], "time":row[3],
					"blend":row[4], "blend_time":row[5]})
		pieces.append({"index":index, "resource":plan[index].model, "runs":runs})
	return {"available":true, "pieces":pieces}

func has_actor(id: int) -> bool:
	return _actors.has(id)

func _draw_changed(id: int, owner_id: int, world_id: int) -> void:
	if world_id != _owner_id or world_id == 0: return
	var world = instance_from_id(world_id)
	if not is_instance_valid(world): return
	var current: Variant = world.instances.get(id)
	if is_instance_valid(current) and current.get_instance_id() == owner_id:
		_prop_dirty[id] = true

func _object_changed(id: int, source: Dictionary, instance: Node3D = null) -> void:
	var kind := int(source.get("objectType", -1))
	if kind == 5 or kind == 6:
		if _creatures.get(id, kind) != kind and not _remove_actor(id): return
		_creatures[id] = kind
	elif _creatures.erase(id):
		_remove_actor(id)
	if kind == 9 or kind == 10:
		_prop_dirty[id] = true
		if is_instance_valid(instance):
			var listener := _draw_changed.bind(id, instance.get_instance_id(), _owner_id)
			if instance.has_method("watch_draw_admission"): instance.watch_draw_admission(listener)
			if not instance.tree_exiting.is_connected(listener): instance.tree_exiting.connect(listener)
	else:
		_prop_dirty.erase(id)
		_unplace(id)

func _object_removed(id: int) -> void:
	if _creatures.erase(id): _remove_actor(id)
	_prop_dirty.erase(id)
	_unplace(id)

# Obtain the original hook from CX's admitted main model. The gameplay
# height belongs to this instance only, like the placement and bindings.
func _plate_height(id: int, kind: int, instance: Node3D, model_scale := 1.0) -> bool:
	const Anchor = preload("res://systems/native_data/nameplate_anchor.gd")
	var key := &"native_nameplate_height" if kind == 5 else &"native_speech_height"
	if OS.get_environment("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") == "1" and instance.has_meta(key):
		return _accept("Height already published before CX model admission " + str(id))
	var point: Array[Vector3] = [Vector3.ZERO]
	var reply: String = ClassDB.class_call_static(BACKEND, &"nameplate_hook", _generation, id, kind, point)
	if reply == "model_pending": return _accept("No CX model for admitted plate owner " + str(id))
	if reply != "no_hook" and not _accept(reply): return false
	var found := reply.is_empty()
	var height := Anchor.height_for_head(found, point[0].z) * model_scale if kind == 5 else Anchor.height_for_placeable(found, point[0].z)
	instance.set_meta(key, height)
	return true

# A model can be replaced in place without another instance_ready. Resolve
# through the currently admitted roots, including dependents and alias edits.
func refresh_plate_models(world) -> void:
	if not is_instance_valid(world) or world.closed or world.retiring or world.get_instance_id() != _owner_id \
			or world.generation != _generation: return
	for id in _actors.keys():
		if _creatures.get(id) != 5: continue
		var actor: Node3D = world.instances.get(id)
		if not owns_actor(id, actor) or not _admitted(world, id, actor): continue
		var plan: Array = world.alloy_creature_models.get(id, [])
		if plan.is_empty(): continue
		if actor.has_meta(&"native_nameplate_height"): actor.remove_meta(&"native_nameplate_height")
		if not _plate_height(id, 5, actor, float(plan[0].get("scale", 1.0))): return
	for id in _placed.keys():
		var prop: Node3D = world.instances.get(id)
		if not owns_prop(id, prop) or not _admitted(world, id, prop) or int(world.desired[id].object.objectType) != 9: continue
		if prop.has_meta(&"native_speech_height"): prop.remove_meta(&"native_speech_height")
		if not _plate_height(id, 9, prop): return

func _unbind_prop(id: int) -> void:
	var instance := instance_from_id(_placed[id])
	if is_instance_valid(instance) and instance.has_meta(&"native_speech_height"):
		instance.remove_meta(&"native_speech_height")
	if is_instance_valid(instance) and instance is AnimatedModel and is_instance_valid(instance.rigs):
		instance.rigs.unbind_alloy_models(_generation, id)

# Control may be withdrawn after the loading milestones have latched.
# OBJECT_INVALID is a server state. The former actor can still be present.
func _controlled_focus(world, required: bool) -> Variant:
	if world.controlled_id == 0x7f000000:
		if area_clock_version == 18: withdraw_camera_follow(world)
		else: _suspend_follow()
		return null
	var focus: Variant = world.motion.objects.get(world.controlled_id, {}).get("render")
	if focus is Vector3 and focus.is_finite(): return focus
	_suspend_follow()
	if required: _accept("No controlled actor position for the Alloy scene")
	return null

func _suspend_follow() -> void:
	_follow_ready = false
	_drive_ticket = 0
	# Input stops with the subject. Consume CX's HUD and pointer release
	# now, even if a replacement model never becomes ready to draw.
	if _free_camera.get("armed", false): _free_window(FREE_CLOSE)

func _invalidate_follow(id: int) -> void:
	if not _follow_receipt.is_empty() and (id == _follow_receipt.controlled or id == _follow_receipt.attached):
		_suspend_follow()
		# Actor/placement removal retires its own managed follow.
		_follow_receipt = {}

# Control can end before object removal, or without removing a model at all.
# Relinquish flight and the camera using the identity that last solved it.
func withdraw_camera_follow(world) -> bool:
	if area_clock_version != 18 or _follow_receipt.is_empty(): return true
	if not is_instance_valid(world) or _owner_id != world.get_instance_id() \
			or world.generation != _generation or _follow_receipt.generation != _generation: return false
	var previous := _follow_receipt
	_suspend_follow()
	if not is_same(_follow_receipt, previous): return false
	var identity: Array = previous.identity
	if not _accept(ClassDB.class_call_static(BACKEND, &"release_world_follow", previous.generation,
			previous.controlled, identity[0][2] if identity[0][1] else -1, identity[1][2] if identity[1][1] else -1)): return false
	_follow_receipt = {}
	return _fault.is_empty()

func _trace_withdrawal(id: int, owner: int, life: int, site: String) -> void:
	_trace_lifetimes.erase(owner)
	if not Trace.active: return
	_trace_revision = placement_revision
	_trace_removed = id
	_trace_removed_life = life
	Trace.event("placement.invalidate", id, life, id, life, str(placement_revision), site, "invalidated")

func effect_owner_replaced(previous: int, id: int) -> bool:
	return _admitted_at.get(id, 0) > previous

func trace_effect_revision(previous: int, revision: int) -> void:
	# Multiple withdrawals may share a frame. Preserve the exact range and
	# only name a direct source if this effect crossed a single withdrawal.
	var unique := revision == previous + 1 and revision == _trace_revision
	Trace.event("effect.revision", -1, -1, _trace_removed if unique else -1, _trace_removed_life if unique else -1,
		"%d..%d" % [previous + 1, revision], "effect_model.gd:_publish_pose", "invalidated")

func _unplace(id: int) -> bool:
	if not _placed.has(id): return true
	var owner: int = _placed[id]
	var life: int = _trace_lifetimes.get(owner, -1) if Trace.active else -1
	_invalidate_follow(id)
	_unbind_prop(id)
	if not _accept(_placeable_lights.detach_alloy(_generation, id)): return false
	if not _accept(ClassDB.class_call_static(BACKEND, &"remove", _generation, id)): return false
	_highlight_inputs.erase(id)
	_placed.erase(id)
	_admitted_at.erase(id)
	_placement_declarations.erase(id)
	placement_revision += 1
	if Trace.active or not _trace_lifetimes.is_empty(): _trace_withdrawal(id, owner, life, "live_world.gd:_unplace")
	return true

func _admitted(world, id: int, instance: Variant) -> bool:
	return world.generation == _generation and world.alloy_placement_current(id, instance)

func _remove_actor(id: int, resume_gameplay := false) -> bool:
	if not _actors.has(id): return true
	var owner: int = _actors[id].owner
	var life: int = _trace_lifetimes.get(owner, -1) if Trace.active else -1
	var trace := Trace.begin("actor.remove", id, life, -1, -1, "instance:%d" % owner, "live_world.gd:_remove_actor") if Trace.active else 0
	_invalidate_follow(id)
	var actor := instance_from_id(_actors[id].owner)
	if is_instance_valid(actor) and actor.has_meta(&"native_nameplate_height"):
		actor.remove_meta(&"native_nameplate_height")
	var rigs = _actors[id].rigs
	var pending: String = ""
	if is_instance_valid(rigs):
		pending = rigs.alloy_error
		var released: String = rigs.unbind_alloy_models(_generation, id, resume_gameplay)
		if not released.is_empty(): pending = released if pending.is_empty() else pending + "\n" + released
	var result: String = ClassDB.class_call_static(BACKEND, &"remove_actor", _generation, id)
	_highlight_inputs.erase(id)
	_actors.erase(id)
	_admitted_at.erase(id)
	_trace_motion.erase(id)
	placement_revision += 1
	if Trace.active or not _trace_lifetimes.is_empty(): _trace_withdrawal(id, owner, life, "live_world.gd:_remove_actor")
	var world = instance_from_id(_owner_id)
	if is_instance_valid(world) and is_instance_valid(world.get("targeting_feedback")):
		world.targeting_feedback.forget_actor(id)
	if trace: Trace.end(trace, "released" if result.is_empty() and pending.is_empty() else "failed")
	if not pending.is_empty() and not result.is_empty():
		return _accept(pending.left(750) + "\nAlloy actor removal failed for " + str(id) + " — " + result)
	return _accept(result if pending.is_empty() else pending)

# Called only after this lifetime passes the session's disclosure gate.
# The appearance owner already selected the model, bitmap and master rows.
static func admit_actor(generation: int, id: int, instance: AnimatedModel, plan: Array, movement: Dictionary,
		appearance: int, animation: int, step_ms: int, motion_observer: Variant = null) -> String:
	if id != instance.object_id or instance.retired or plan.is_empty(): return "Missing native actor plan for " + str(id)
	if not plan[0] is Dictionary: return "Missing native root for " + str(id)
	var programmed := instance.has_meta(GoreModel.BODY_PARTS_REVISION)
	if programmed:
		if instance.has_meta(GoreModel.UNLOADED) or plan.size() != 1 or plan[0].get("model") != GoreModel.Rule.DUMMY_MODEL \
				or plan[0].has("plt_rows") or not plan[0].get("programmed_positions") is Dictionary:
			return "Invalid programmed Alloy model for " + str(id)
	elif not plan[0].has("plt_rows") or plan[0].has("programmed_positions"):
		return "Missing root palette rows for " + str(id)
	if not movement.get("render") is Vector3 or not movement.get("orientation") is Vector3:
		return "Missing initial Alloy pose for " + str(id)
	# A rejected create may name a different, live owner. Only a successful
	# create gives this admission the right to destroy the native actor.
	var error: String = ClassDB.class_call_static(BACKEND, &"actor", generation, id)
	if not error.is_empty(): return error
	error = _admit_alloy_pieces(generation, id, plan)
	if error.is_empty(): error = publish_actor_pose(generation, id, instance, movement)
	if error.is_empty() and programmed:
		# The outgoing CX model supplied these world positions before removal.
		# The new Gob owns local conversion and its own authored rotations.
		for part: String in plan[0].programmed_positions:
			var point: Vector3 = plan[0].programmed_positions[part]
			error = ClassDB.class_call_static(BACKEND, &"programmed_actor_part", generation, id,
				part, point.x, point.y, point.z)
			if not error.is_empty(): break
	if error.is_empty(): error = publish_actor_motion(generation, id, movement, appearance, animation, step_ms)
	# Record the submitted row before model binding can dispatch callbacks.
	if error.is_empty() and motion_observer != null:
		motion_observer._trace_motion_input(id, movement, appearance, animation, step_ms)
	return _seal_models(generation, id, instance, plan.size(), error)

static func _admit_item(generation: int, id: int, instance: AnimatedModel, plan: Array, pose: Dictionary) -> String:
	if id != instance.object_id or instance.retired or plan.is_empty(): return "Missing loose item plan for " + str(id)
	var error: String = ClassDB.class_call_static(BACKEND, &"item", generation, id)
	if not error.is_empty(): return error
	error = _admit_alloy_pieces(generation, id, plan)
	if error.is_empty(): error = _publish_item_pose(generation, id, instance, pose)
	return _seal_models(generation, id, instance, plan.size(), error)

static func _seal_models(generation: int, id: int, instance: AnimatedModel, count: int, error: String) -> String:
	if error.is_empty():
		var rigs = instance.rigs
		if not is_instance_valid(rigs):
			error = "Missing Alloy rig for " + str(id)
		else:
			error = rigs.bind_alloy_models(generation, id, count, Callable(), true)
			if error.is_empty(): error = ClassDB.class_call_static(BACKEND, &"seal_actor", generation, id)
			if not error.is_empty(): rigs.unbind_alloy_models(generation, id)
	if error.is_empty(): return ""
	var cleanup: String = ClassDB.class_call_static(BACKEND, &"remove_actor", generation, id)
	if not cleanup.is_empty():
		return error.left(750) + "\nAlloy actor rollback failed for " + str(id) + " — " + cleanup
	return error

static func _admit_alloy_pieces(generation: int, id: int, plan: Array) -> String:
	for piece in plan:
		if not piece is Dictionary or not piece.has_all(["model", "anchor", "follow", "bitmap", "is_plt", "parent_model"]):
			return "Incomplete Alloy piece for " + str(id)
		if not piece.parent_model is int or not piece.get("graft", false) is bool:
			return "Invalid Alloy piece ownership for " + str(id)
		if piece.has("scale") and not (piece.scale is float or piece.scale is int):
			return "Invalid Alloy piece scale for " + str(id)
		if not (piece.follow is bool or piece.follow is int) or not (piece.is_plt is bool or piece.is_plt is int):
			return "Invalid Alloy piece flags for " + str(id)
		var error: String = ClassDB.class_call_static(BACKEND, &"piece", generation, id,
			piece.model, piece.anchor, float(piece.get("scale", 1.0)), int(piece.follow),
			piece.bitmap, int(piece.is_plt), str(piece.get("reflectionMap", "")),
			piece.parent_model, int(piece.get("graft", false)))
		if not error.is_empty(): return error
		if piece.has("itemPalette"):
			error = ClassDB.class_call_static(BACKEND, &"item_palette", generation, id, piece.itemPalette)
			if not error.is_empty(): return error
		if not piece.has("plt_rows"): continue
		if not piece.plt_rows is Array or piece.plt_rows.size() != 10:
			return "Expected ten master palette rows for " + str(piece.model)
		var rows: Array = piece.plt_rows
		error = ClassDB.class_call_static(BACKEND, &"dye", generation, id,
			rows[0], rows[1], rows[2], rows[3], rows[4], rows[5], rows[6], rows[7], rows[8], rows[9])
		if not error.is_empty(): return error
	return ""

static func publish_actor_pose(generation: int, id: int, instance: AnimatedModel, movement: Dictionary) -> String:
	# The session owns the NWN coordinates. Never derive them from
	# the transform of the hidden gameplay rig.
	var point: Vector3 = movement.render
	var facing: Vector3 = movement.orientation
	return _publish_model_pose(generation, id, instance, point, -atan2(facing.x, facing.y))

static func _publish_item_pose(generation: int, id: int, instance: AnimatedModel, pose: Dictionary) -> String:
	if not pose.get("point") is Vector3 or not pose.get("yaw") is float:
		return "Missing loose item pose for " + str(id)
	return _publish_model_pose(generation, id, instance, pose.point, pose.yaw)

static func _publish_model_pose(generation: int, id: int, instance: AnimatedModel, point: Vector3, yaw: float) -> String:
	var trace := Trace.begin("pose.publish", id, -1, -1, -1, "", "live_world.gd:_publish_model_pose") if Trace.active else 0
	var opacity := instance.renderer_disclosure_opacity()
	var scale_value := instance.renderer_visual_scale()
	# The native scene already owns the previous pose and dirties only changes.
	var error: String = ClassDB.class_call_static(BACKEND, &"actor_pose", generation, id,
		point.x, point.y, point.z, yaw, scale_value, opacity)
	if error.is_empty(): instance.alloy_pose_pending = false
	if trace: Trace.end(trace, "submitted" if error.is_empty() else "failed")
	return error

const MOTION_FIELDS := ["walkRate", "runRate", "script", "newPath", "factor", "acceleration", "correction"]

static func publish_actor_motion(generation: int, id: int, movement: Dictionary, appearance: int, animation: int, step_ms: int) -> String:
	if not movement.has_all(MOTION_FIELDS) or not movement.get("path") is Array or not movement.get("position") is Vector3:
		return "Missing gameplay motion for Alloy actor " + str(id)
	var desired: Vector3 = movement.position
	# The visual animation word can already differ from the resting base.
	# CX reads the waypoint count and both factors and selects the gait itself.
	var trace := Trace.begin("motion.publish", id, -1, -1, -1, "", "live_world.gd:publish_actor_motion") if Trace.active else 0
	var error: String = ClassDB.class_call_static(BACKEND, &"actor_motion", generation, id, appearance,
		animation, movement.walkRate, movement.runRate, movement.path.size(),
		movement.script, movement.newPath, movement.factor, movement.acceleration, step_ms,
		desired.x, desired.y, movement.correction)
	if trace: Trace.end(trace, "submitted" if error.is_empty() else "failed")
	return error

func _trace_motion_input(id: int, movement: Dictionary, appearance: int, animation: int, step_ms: int) -> void:
	# Isolate the cost of this diagnostic from native motion submission.
	var trace := Trace.begin("motion.input", id, -1, -1, -1, "", "live_world.gd:_trace_motion_input")
	var previous: Variant = _trace_motion.get(id)
	var desired: Vector3 = movement.position
	const LABELS := ["appearance", "animation", "walk_rate", "run_rate", "waypoints", "driving",
			"server_path", "special_walk", "speed_factor", "desired_x", "desired_y", "correction_ms"]
	var inputs := [appearance, animation, movement.walkRate, movement.runRate, movement.path.size(),
			movement.script, movement.newPath, movement.factor, movement.acceleration,
			desired.x, desired.y, movement.correction]
	var fields := var_to_bytes(inputs)
	var change := "first"
	if previous != null:
		change = "changed" if previous[0] != fields else ("identical" if previous[1] == step_ms else "step-only")
		if previous[1] != step_ms:
			Trace.event("motion.field", id, -1, -1, -1, "step_ms", "live_world.gd:_trace_motion_input", "changed")
		if change == "changed":
			# The capture contains field names only. Keep signed zero changes
			# distinct even though ordinary scalar equality collapses them.
			var prior: Array = previous[2]
			for index in LABELS.size():
				var value: Variant = inputs[index]
				if is_same(prior[index], value) and (not value is float or value != 0.0
						or var_to_bytes(prior[index]) == var_to_bytes(value)): continue
				Trace.event("motion.field", id, -1, -1, -1, LABELS[index], "live_world.gd:_trace_motion_input", "changed")
	_trace_motion[id] = [fields, step_ms, inputs]
	Trace.end(trace, change)

const FreeBindings = preload("res://systems/native_key_bindings.gd")
const PhotoFields = preload("res://tools/alloy/photo_fields.gd")
enum { FREE_SYNC, FREE_DOWN, FREE_UP, FREE_PRESS, FREE_RELEASE, FREE_MOTION, FREE_LOST,
		FREE_WHEEL, FREE_CLOSE, FREE_POLL }

var _free_camera: Dictionary = {}
var _free_previous_mode := -1

func _release_free_pointer() -> void:
	if _free_previous_mode >= 0 and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = _free_previous_mode
	_free_previous_mode = -1

func free_active() -> bool:
	return _free_camera.get("active", false)

# Windows can dispatch focus loss during Interact admission as well as draw.
# Keep real release notifications in order until that call has unwound.
var _presenting := false
var _syncing_interaction := false
var _focus_releases: Array[Callable] = []

func hold_focus_release(release: Callable) -> bool:
	if not _presenting and not _syncing_interaction: return false
	if not _focus_releases.has(release): _focus_releases.append(release)
	return true

func _drain_focus_releases(owner: int, epoch: int) -> bool:
	if _presenting or _syncing_interaction or _focus_releases.is_empty(): return true
	var releases := _focus_releases
	_focus_releases = []
	for release in releases:
		if not owner or _owner_id != owner or _generation != epoch: return false
		if release.is_valid(): release.call()
	return _owner_id == owner and _generation == epoch

func _sync_interaction(interaction, world, suspended: bool) -> bool:
	# A hidden HUD can still admit the player's controls through suspend().
	# Commit the view and mouse owner before delivering a physical loss.
	var owner := _owner_id
	var epoch := _generation
	_syncing_interaction = true
	var result: String = interaction.suspend(epoch, world) if suspended else interaction.sync(epoch)
	_syncing_interaction = false
	var current := _drain_focus_releases(owner, epoch)
	return _accept(result) and current and _fault.is_empty()

func free_lost() -> void:
	if _owner_id and _free_camera.get("armed", false):
		var release := _free_focus_lost.bind(_follow_receipt, _free_camera.view, _free_camera.entries)
		if not hold_focus_release(release): release.call()
	_release_free_pointer()

func _free_focus_lost(follow: Dictionary, view: int, entries: int) -> void:
	if is_same(_follow_receipt, follow) and _free_camera.get("armed", false) \
			and _free_camera.view == view and _free_camera.entries == entries:
		_free_window(FREE_LOST)

func release_photo_view(epoch: int, view: int, player: int) -> void:
	if area_clock_version == 18 and epoch == _generation and view != 0 and _free_camera.get("armed", false) \
			and _free_camera.view == view and _free_camera.controlled == player:
		_free_window(FREE_CLOSE)

# Only CX knows whether the cover is taking input or owns a late button-up.
# Query it before collecting hit data so normal input reaches its usual owner once.
func loading_cover_input(event: InputEvent) -> bool:
	if not _started or not _fault.is_empty() or not is_instance_valid(_root): return false
	var button := 0
	var down := true
	if event is InputEventKey:
		if not event.pressed or event.echo: return false
	elif event is InputEventMouseButton:
		button = _cx_window_button(event.button_index)
		if not button: return false
		down = event.pressed
	else: return false
	if down and (not _owner_id or not _root.has_focus()): return false
	var owner: Variant = ClassDB.class_call_static(BACKEND, &"loading_cover_owner", _generation, button, int(down))
	if owner is not int or owner not in [0, 1]:
		_accept(owner)
		return true
	if not owner: return false
	var session := get_tree()
	var ui = session.get("gameplay_ui")
	var has_ui: bool = is_instance_valid(ui) and not ui.closed
	var taken: Variant
	if event is InputEventKey:
		var focus := _root.gui_get_focus_owner()
		var typing: bool = (has_ui and ui.chat.keyboard) or focus is LineEdit or focus is TextEdit \
				or (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false))
		var modal: bool = has_ui and (ui.playing_options_active or ui.modal_order.has_live_top())
		var targeting: bool = has_ui and is_instance_valid(ui.desktop) and not ui.desktop.target.is_empty()
		var mods := int(event.shift_pressed) | (int(event.ctrl_pressed) << 1) | (int(event.alt_pressed) << 2)
		var key := int(event.keycode if event.keycode else event.physical_keycode)
		taken = ClassDB.class_call_static(BACKEND, &"loading_cover_key", _generation,
				0x1b if key == KEY_ESCAPE else key, mods, int(modal), int(session.camera_cutscene), int(typing), int(targeting))
	else:
		var pixel := Vector2i((_root.get_final_transform() * event.position).floor())
		var stock: bool = down and not _loading_owner and has_ui and ui.presentation_enabled \
				and ui.chat._stock_gui_hit(event.position, false)
		taken = ClassDB.class_call_static(BACKEND, &"loading_cover_button", _generation,
				button, int(down), pixel.x, pixel.y, int(stock))
	if taken is int and taken in [0, 1]: return taken == 1
	_accept(taken)
	return true

static func _cx_window_button(index: int) -> int:
	match index:
		MOUSE_BUTTON_LEFT: return 1
		MOUSE_BUTTON_MIDDLE: return 2
		MOUSE_BUTTON_RIGHT: return 3
		MOUSE_BUTTON_XBUTTON1: return 4
		MOUSE_BUTTON_XBUTTON2: return 5
	return 0

func free_input(event: InputEvent) -> bool:
	if not _owner_id or not _free_camera.get("armed", false) or not _fault.is_empty(): return false
	if event is InputEventMouseButton and event.pressed and not _root.has_focus(): return free_active()
	if event is InputEventKey:
		return _free_window(FREE_DOWN if event.pressed else FREE_UP, event, FreeBindings.physical(event))
	if event is InputEventMouseMotion: return _free_window(FREE_MOTION, event)
	if event is InputEventMouseButton:
		var button: int = event.button_index
		if button == MOUSE_BUTTON_WHEEL_UP or button == MOUSE_BUTTON_WHEEL_DOWN:
			return event.pressed and _free_window(FREE_WHEEL, event, 0, 1 if button == MOUSE_BUTTON_WHEEL_UP else -1)
		button = _cx_window_button(button)
		if button < 1 or button > 3: return false
		return _free_window(FREE_PRESS if event.pressed else FREE_RELEASE, event, button)
	return false

func _free_window(kind: int, event: InputEvent = null, code := 0, wheel := 0) -> bool:
	var session := get_tree()
	var ui = session.get("gameplay_ui")
	var transform := _root.get_final_transform()
	var id: int = _follow_receipt.get("controlled", 0)
	var view := 0
	if kind in [FREE_POLL, FREE_CLOSE, FREE_LOST]:
		id = _free_camera.get("controlled", id)
		view = _free_camera.get("view", 0)
	elif is_instance_valid(ui) and ui.alloy_interact != null:
		view = ui.alloy_interact.view
	var fields := PackedInt32Array([kind])
	var position := Vector3.ZERO
	var maximum := 0.0
	if kind not in [FREE_POLL, FREE_CLOSE, FREE_LOST]:
		if not _follow_ready or _follow_receipt.generation != _generation: return false
		var live: Dictionary = session.alloy_free_camera_inputs(session.session_connection, _generation,
				id, _follow_receipt.lifetime)
		if live.is_empty():
			if _free_camera.get("armed", false): _free_window(FREE_CLOSE)
			return false
		if _root.size.x <= 0 or _root.size.y <= 0:
			free_lost()
			return false
		var pos: Vector2 = event.position if event is InputEventMouse else _root.get_mouse_position()
		var pixel := Vector2i((transform * pos).floor())
		var relative := Vector2.ZERO
		if event is InputEventMouseMotion:
			relative = event.screen_relative
			if relative == Vector2.ZERO: relative = transform.basis_xform(event.relative)
		var hit: bool = kind == FREE_PRESS and is_instance_valid(session.world_input) \
				and session.world_input._pointer_surface_blocked(pos)
		position = live.position
		maximum = live.serverMax
		fields.append_array(PackedInt32Array([code, int(event is InputEventKey and event.echo),
				pixel.x, pixel.y, roundi(relative.x), roundi(relative.y), _root.size.x, _root.size.y,
				int(_root.has_focus()), int(hit), wheel, live.combat, int(not live.hudOff)]))
		fields.append_array(live.keys)
		if area_clock_version == 18:
			PhotoFields.append(fields, event, live.walk, ui.key_bindings, _root.gui_get_focus_owner(),
					event is InputEventKey and (ui.playing_options_active or ui.modal_order.has_live_top()))
		else:
			fields.append_array(PackedInt32Array([KEY_ESCAPE, KEY_SPACE, KEY_C, KEY_Z, KEY_X, KEY_SHIFT]))
	var out: Variant = ClassDB.class_call_static(BACKEND, &"cx_free_window", _generation, id, fields, position, maximum)
	if not out is Array or out.size() != 22:
		_release_free_pointer()
		_accept(out if out is String else "Missing CX free camera result")
		return true
	if out[2] and not free_active():
		# Release the previous window input owners before accepting CX flight.
		if is_instance_valid(session.controller): session.controller.cancel_manual_input()
		if is_instance_valid(ui) and ui.alloy_interact != null: ui.alloy_interact.release_mouse()
	_free_camera = {"controlled":id, "view":view, "armed":bool(out[1]), "active":bool(out[2]), "leashed":bool(out[3]), "entries":out[4],
			"leashHits":out[5], "looking":bool(out[7]), "localEntry":bool(int(out[11]) & 1),
			"field":bool(int(out[11]) & 2), "position":out.slice(12,15),
			"yaw":out[15], "pitch":out[16], "roll":out[17], "fov":out[18], "leash":out[19],
			"speed":out[20], "limit":out[21]}
	if out[6] >= 0 and is_instance_valid(ui) and not ui.closed:
		ui.set_gui_suspended(out[6] == 0)
	if out[7]:
		if _free_previous_mode < 0:
			_free_previous_mode = Input.mouse_mode
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			_accept("CX free camera could not capture the pointer")
			return true
	else:
		_release_free_pointer()
	if out[8] and _root.has_focus() and kind != FREE_LOST:
		_root.warp_mouse(transform.affine_inverse() * Vector2(out[9], out[10]))
	if area_clock_version == 18 and event != null and not out[0] and (int(out[11]) & 6) \
			and is_instance_valid(ui) and not ui.closed and ui.gui_suspended:
		return ui.chat.photo_input(event, bool(int(out[11]) & 2), code, wheel, Vector2i(fields[3], fields[4]))
	return bool(out[0])

const DriveMotion = preload("res://systems/network_motion.gd")
var _drive_ticket := 0

func bind_drive(keyboard) -> void:
	keyboard.cx_drive_begin = _begin_drive
	keyboard.cx_drive_end = _end_drive
	keyboard.cx_hold_focus_release = hold_focus_release
	if area_clock_version == 18: keyboard.cx_drive_wire = _drive_wire

func drive_permitted(actor: Dictionary) -> int:
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"cx_drive_permitted",
			actor.object_type, actor.ai_flags, int(actor.drive_enabled))
	if reply is int and reply in [0, 1]: return reply
	_accept(reply if reply is String and not reply.is_empty() else "Invalid CX drive permission")
	return -1

func _drive_wire(orientation: Vector3) -> Array:
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"cx_drive_wire", orientation)
	if reply is Array and reply.size() == 3 and reply[0] is int and reply[0] >= 0 and reply[0] < 3600 \
			and reply[1] is float and reply[2] is float and is_finite(reply[1]) and is_finite(reply[2]):
		return reply
	_accept(reply if reply is String and not reply.is_empty() else "Invalid CX drive bearing")
	return []

func _begin_drive(current: Dictionary, keys: PackedInt32Array, walk: int, changed: bool) -> Dictionary:
	var session := get_tree()
	var world = session.get("world")
	if not _fault.is_empty() or not _follow_ready or not is_instance_valid(world) \
			or world.get_instance_id() != _owner_id or world.generation != _generation \
			or world.closed or world.retiring or world.controlled_id != current.id \
			or _follow_receipt.get("controlled") != current.id or _follow_receipt.get("lifetime") != current.state.lifetime \
			or not is_same(world.motion.objects.get(current.id), current.state): return {}
	var s: Dictionary = session.get("controller").follow_state.state
	var fields := keys.duplicate()
	fields.append_array(PackedInt32Array([walk, current.object_type, current.ai_flags, int(current.drive_enabled),
			int(changed), int(s.manualLatch), int(s.wasIdle)]))
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"cx_drive_begin", _generation, current.id, fields)
	if not reply is Array or reply.size() != 17:
		_accept(reply if reply is String else "Missing CX drive inputs")
		return {}
	s.manualLatch = reply[11]
	s.wasIdle = reply[12]
	_drive_ticket = reply[13]
	var direction := Vector3(reply[14], reply[15], reply[16])
	if reply[9] and DriveMotion.display_bearing_changed(current.state.orientation, direction):
		world.motion.note_display_pose_changed(current.id)
	return {"keys":PackedInt32Array(reply.slice(0,6)), "walk":reply[6], "changed":bool(reply[7]),
			"abort":bool(reply[8]), "active":bool(reply[9]), "tenths":reply[10], "direction":direction,
			"legacy_wire":area_clock_version == 16}

func _end_drive(current: Dictionary, sent: bool) -> Dictionary:
	var ticket := _drive_ticket
	_drive_ticket = 0
	if not ticket or not _follow_ready: return {}
	var world = get_tree().get("world")
	var interrupted: bool = not is_instance_valid(world) or world.get_instance_id() != _owner_id \
			or world.generation != _generation or world.retiring or world.closed or world.controlled_id != current.id \
			or not is_same(world.motion.objects.get(current.id), current.state)
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"cx_drive_end", _generation, current.id, ticket,
			-1 if interrupted else int(sent))
	if not reply is Array or reply.size() != 11:
		_accept(reply if reply is String else "Missing CX drive result")
		return {}
	if interrupted: return {}
	return {"live":bool(reply[0]), "why":reply[1], "held":bool(reply[2]), "turnAxis":reply[3],
			"tenths":reply[4], "sends":reply[5], "latches":reply[6], "aborts":reply[7], "mode":reply[8],
			"probeOk":bool(reply[9]), "noForward":bool(reply[10])}

var _follow_ready := false
var _follow_receipt: Dictionary = {}

func _advance_follow_input(generation: int, delta: float, controlled: int, geometry: int, focus: Vector3,
		attached: int, movement: Dictionary, fields: PackedInt32Array, controls: PackedFloat32Array,
		fov: float, identity: Array) -> Variant:
	if area_clock_version == 18:
		return ClassDB.class_call_static(BACKEND, &"advance_world_follow", generation, delta, controlled,
				geometry, focus, attached, movement.orientation, fields, controls, fov,
				identity[0][2] if identity[0][1] else -1, identity[1][2] if identity[1][1] else -1)
	return ClassDB.class_call_static(BACKEND, &"advance_world_follow", generation, delta, controlled,
			geometry, focus, attached, movement.orientation, fields, controls, fov)

func _advance_follow(session, world, delta: float, controlled: int, geometry: int, focus: Vector3, fov: float) -> bool:
	_follow_ready = false
	var controller = session.controller
	var controls: PackedFloat32Array = controller.alloy_follow_controls()
	if controls.size() != 26:
		return _accept("Missing live camera controls " + controller.alloy_follow_error)
	var follow = controller.follow_state
	var s: Dictionary = follow.state
	var id: int = world.controlled_id
	var attached: int = s.get("attachedId", id)
	var actor: Dictionary = world.desired.get(id, {}).get("object", {})
	var movement: Dictionary = world.motion.objects[id]
	var flags: Variant = actor.get("replicated", {}).get("field700")
	if not (flags is float or flags is int) or (flags != 0 and flags != 1):
		return _accept("Missing controlled creature combat state for CX follow")
	var fields := PackedInt32Array([int(s.mode), int(not follow.dialog_camera.is_empty()), int(session.camera_cutscene),
			int(s.findClearView), int(actor.objectType), int(movement.animation), int(flags), int(s.flags),
			int(s.manualLatch), int(s.wasIdle), int(controller._alloy_cut_pending), int(s.get("serverFlags", s.flags))])
	var identity := Lifetime.token(actor)
	var result: Variant = _advance_follow_input(_generation, delta, controlled, geometry, focus, attached,
			movement, fields, controls, fov, identity)
	if result is String: return _accept(result)
	if not result is Array or result.size() != 23: return _accept("Missing CX follow response")
	if result[0] == 0:
		_follow_receipt = {}
		return true
	controller.apply_alloy_follow(result)
	if s.findClearView and controller.alloy_follow_error.is_empty(): controller.finish_alloy_clear_view(_generation)
	if not controller.alloy_follow_error.is_empty(): return _accept(controller.alloy_follow_error)
	_follow_ready = true
	_follow_receipt = {"generation":_generation, "controlled":controlled, "lifetime":movement.lifetime, "identity":identity,
			"attached":attached, "mode":result[1],
			"gate":result[2], "solves":result[6], "eye":result.slice(7,10), "fov":result[14]}
	return true

func _sync_actor_wind(world, id: int, instance: Node3D) -> bool:
	var trace := Trace.begin("actor.wind", id, -1, -1, -1, "", "live_world.gd:_sync_actor_wind") if Trace.active else 0
	var enabled: bool = world.creature_wind_enabled(id, instance)
	if _actors[id].get("wind", false) == enabled:
		if trace: Trace.end(trace, "unchanged")
		return true
	if not _accept(ClassDB.class_call_static(BACKEND, &"actor_wind", _generation, id, int(enabled))):
		if trace: Trace.end(trace, "failed")
		return false
	_actors[id].wind = enabled
	if trace: Trace.end(trace, "enabled" if enabled else "disabled")
	return true

func _sync_actors(world, delta: float, focus := Vector3.ZERO, mode := SecondStory.DEFAULT, session = null, fov := 0.0) -> bool:
	if not is_instance_valid(world) or _owner_id != world.get_instance_id() or _generation != world.generation \
			or world.closed or world.retiring:
		return _accept("Alloy actor motion targets an inactive world")
	var pending: Array[int] = []
	var controlled := -1
	if not Trace.active and not _trace_motion.is_empty(): _trace_motion.clear()
	var step_ms: int = world.motion.last_delta_ms
	var combat = world.combat
	var targets: Dictionary = combat.rigs.targets if is_instance_valid(combat) and is_instance_valid(combat.rigs) else {}
	for id in _creatures:
		var instance: Variant = world.instances.get(id)
		var loose_item := _creatures[id] == 6
		# A rig detached by a replacement or death no longer owns any runs.
		# Retire its native queues before a new binding seeds its own clips.
		var placement := Trace.begin("actor.placement", id, -1, -1, -1, "", "live_world.gd:_sync_actors") if Trace.active else 0
		var current: bool = _admitted(world, id, instance) and is_instance_valid(instance.rigs) \
				and (loose_item or (world.motion.objects.has(id) and targets.get(id) == instance.rigs))
		if placement: Trace.end(placement, "current" if current else "withdrawn")
		if not current:
			# Only withdrawal of an otherwise live rig needs its CX queue back.
			var resume: bool = not loose_item and _actors.has(id) and is_instance_valid(instance) \
					and _actors[id].owner == instance.get_instance_id() and not instance.retired \
					and is_instance_valid(instance.rigs) and _actors[id].rigs == instance.rigs \
					and world.motion.objects.has(id) and targets.get(id) == instance.rigs
			if not _remove_actor(id, resume): return false
			continue
		var owner: int = instance.get_instance_id()
		var key: String = world.installed[id]
		var admitted: Variant = _actors.get(id)
		if admitted != null and (admitted.owner != owner or admitted.key != key or admitted.rigs != instance.rigs):
			if not _remove_actor(id): return false
			admitted = _actors.get(id)
		if not loose_item and id == world.controlled_id: controlled = id
		if admitted == null:
			pending.append(id)
			continue
		if not _accept(instance.rigs.alloy_error): return false
		var trace := 0
		if Trace.active:
			var life := Lifetime.native_life(world.desired[id].object)
			_trace_lifetimes[owner] = life
			trace = Trace.begin("actor.publish", id, life, -1, -1, "instance:%d" % owner, "live_world.gd:_sync_actors")
			if not instance.alloy_pose_pending:
				Trace.event("pose.publish", id, life, -1, -1, "", "live_world.gd:_sync_actors", "skipped")
		if loose_item:
			var placed: bool = not instance.alloy_pose_pending or _accept(_publish_item_pose(_generation, id, instance, world.desired[id].get("model_pose", {})))
			if trace: Trace.end(trace, "checked" if placed else "failed")
			if not placed: return false
			continue
		var movement: Dictionary = world.motion.objects[id]
		if instance.alloy_pose_pending and not _accept(publish_actor_pose(_generation, id, instance, movement)):
			if trace: Trace.end(trace, "failed")
			return false
		# Animation, drive and path facts can change without a transform update.
		var appearance := int(world.desired[id].object.appearance.appearance)
		var animation: int = combat.visual_animation(id, movement.animation)
		var sent := _accept(publish_actor_motion(_generation, id, movement, appearance, animation, step_ms))
		if trace and sent: _trace_motion_input(id, movement, appearance, animation, step_ms)
		if sent:
			var colours := Trace.begin("actor.colours", id, -1, -1, -1, "", "live_world.gd:_sync_actors") if trace else 0
			sent = _accept(instance.publish_equipment_colours(_generation))
			if colours: Trace.end(colours, "checked" if sent else "failed")
		if sent: sent = _sync_actor_wind(world, id, instance)
		if trace: Trace.end(trace, "submitted" if sent else "failed")
		if not sent: return false
	# Advance existing queues exactly once. New actors already carry the
	# current gameplay sample, even when the previous draw had to wait.
	# Scene-wide work may issue cues on any actor. Keep the original source.
	var advance := Trace.begin("actor.advance", -1, -1, -1, -1, "", "live_world.gd:_sync_actors") if Trace.active else 0
	var advanced: bool
	if session != null:
		advanced = _advance_follow(session, world, delta, controlled, SecondStory.geometry_flag(mode), focus, fov)
	else:
		advanced = _accept(ClassDB.class_call_static(BACKEND, &"advance_world_scene", _generation, delta, controlled,
				SecondStory.geometry_flag(mode), focus.x, focus.y, focus.z))
	if advance: Trace.end(advance, "advanced" if advanced else "failed")
	if not advanced: return false
	for id in pending:
		var instance: AnimatedModel = world.instances[id]
		var plan: Array = world.alloy_creature_models.get(id, [])
		var life := Lifetime.native_life(world.desired[id].object) if Trace.active else -1
		var trace := Trace.begin("actor.admit", id, life, -1, -1,
			"instance:%d" % instance.get_instance_id(), "live_world.gd:_sync_actors") if Trace.active else 0
		var accepted: bool
		if _creatures[id] == 6:
			accepted = _accept(_admit_item(_generation, id, instance, plan, world.desired[id].get("model_pose", {})))
		else:
			var movement: Dictionary = world.motion.objects[id]
			var appearance := int(world.desired[id].object.appearance.appearance)
			var animation: int = combat.visual_animation(id, movement.animation)
			accepted = _accept(admit_actor(_generation, id, instance, plan, movement, appearance, animation,
					step_ms, self if trace else null))
			if trace and not accepted: _trace_motion.erase(id)
		if trace: Trace.end(trace, "created" if accepted else "failed")
		if not accepted: return false
		_actors[id] = {"owner": instance.get_instance_id(), "key": world.installed[id], "rigs": instance.rigs,
				"pieces": plan}
		_admitted_at[id] = placement_revision
		if Trace.active: _trace_lifetimes[_actors[id].owner] = life
		if _creatures[id] == 5 and not _sync_actor_wind(world, id, instance): return false
		if _creatures[id] == 5 and not _plate_height(id, 5, instance, float(plan[0].get("scale", 1.0))): return false
		if _creatures[id] == 5 and not _accept(instance.publish_equipment_colours(_generation, true)): return false
		if _creatures[id] == 5 and not _resume_program_texture(world, id, instance): return false
	return true

func _resume_program_texture(world, id: int, model: Node3D) -> bool:
	# A gameplay instance can arrive before a CX model exists, and its
	# native model can be admitted again while the same effect is active.
	if not is_instance_valid(world.effects): return true
	var texture: String = world.effects.active_actor_texture(id)
	if texture.is_empty(): return true
	return _publish_program_texture(world, id, model, false, texture)

func _program_texture(id: int, model: Node3D, restore: bool, texture: String, start: Variant) -> void:
	if _owner_id == 0 or not _fault.is_empty(): return
	var world = instance_from_id(_owner_id)
	if not is_instance_valid(world) or world.closed or world.retiring or not _admitted(world, id, model): return
	if not owns_actor(id, model) and not owns_prop(id, model): return
	# Receipt lifetime is one synchronous effect start. A new native owner
	# can reuse the very same gameplay node. Any intervening write, including
	# restore or readmission, also requires a fresh CX submission.
	if start != null and start.has("selecting") and start.get("serial") == _texture_write_serial \
			and start.presenter == get_instance_id() and start.revision == placement_revision \
			and start.model == model and start.key == world.installed[id] and start.texture == texture:
		return
	if not _publish_program_texture(world, id, model, restore, texture): return
	if start != null and not start.has("selecting"):
		start.serial = _texture_write_serial
		start.presenter = get_instance_id()
		start.revision = placement_revision
		start.model = model
		start.key = world.installed[id]
		start.texture = texture

func _publish_program_texture(world, id: int, model: Node3D, restore: bool, texture: String) -> bool:
	_texture_write_serial += 1
	# The original character constructor identifies the primary body
	# and independent attached objects that receive the same program.
	# CX traverses linked grafts itself. Only restoration needs each
	# graft's initial appearance input again.
	var actor := owns_actor(id, model)
	var indices: Array = model.renderer_alpha_primary_models if actor else [0]
	if indices.is_empty(): return _accept("No primary Alloy model for program on " + str(id))
	if restore:
		var plan: Array = world.alloy_creature_models.get(id, [])
		if actor and plan.size() != model.model_names.size(): return _accept("Missing appearance for " + str(id))
		for index: int in indices:
			var piece: Dictionary = plan[index] if not plan.is_empty() else {}
			if not _accept(ClassDB.class_call_static(BACKEND, &"restore_actor_texture", _generation, id, index,
					piece.get("bitmap", ""), int(piece.get("is_plt", false)))): return false
	if not texture.is_empty():
		# Successful admission proves every graft belongs to the root.
		# Leave restoration above intact for individual bitmaps and palettes.
		var admitted: Array = _actors[id].pieces if actor else []
		var covers_grafts: bool = actor and indices[0] == 0 and admitted.size() == model.model_names.size()
		for index: int in indices:
			if covers_grafts and index > 0 and index < admitted.size() and admitted[index].get("graft", false): continue
			if not _accept(ClassDB.class_call_static(BACKEND, &"replace_actor_texture", _generation, id, index, texture)): return false
	return true

# Send the received key-zero declaration separately from the raw node. A
# duplicate state packet must not restart a placement's curve clocks.
func _bind_placement_visual(id: int, object: Dictionary) -> String:
	var channels: Variant = PlacementInputs.root_channels(object.get("replicated", {}).get("visualTransform"))
	if channels == null: return "Invalid placement visual transform for " + str(id)
	if channels.is_empty() and not _placement_declarations.has(id): return ""
	var source := {"legacy":{"identity":true} if channels.is_empty() else {"channels":channels}}
	var declared: Variant = PlacementInputs.declaration(source)
	if declared == null: return "Invalid placement visual declaration for " + str(id)
	if _placement_declarations.get(id) == declared[2]: return ""
	var world := instance_from_id(_owner_id)
	if not is_instance_valid(world): return "Missing placement world for " + str(id)
	var curves := PlacementInputs.curves(source, Callable(world, &"_actor_visual_timer"))
	if curves == null: return "Missing placement visual channels or clock for " + str(id)
	var error: String = ClassDB.class_call_static(BACKEND, &"placement_visual", _generation, id, int(object.objectType), declared[2], curves)
	if error.is_empty(): _placement_declarations[id] = declared[2]
	return error

func placeable_collapsed(id: int, instance: Node3D) -> bool:
	if not owns_prop(id, instance) or not _placement_declarations.has(id): return false
	var point: Array[Vector3] = [Vector3.ZERO]
	var status: String = ClassDB.class_call_static(BACKEND, &"placeable_point", _generation, id, 0.0, point)
	if status == "collapsed": return true
	return not _accept(status)

func _publish_prop(id: int, wanted: Dictionary, instance: Node3D) -> bool:
	# The ClientArea list already populated CX before this gameplay
	# instance arrived. Retain identity for interaction and lamp ownership.
	if wanted.object.has("staticState"):
		if int(wanted.object.objectType) != 9 or not wanted.object.staticState is Dictionary \
				or wanted.object.staticState.get("id") != id:
			return _accept("Invalid static scenery owner " + str(id))
		if owns_prop(id, instance) and instance.has_meta(&"native_speech_height"): return true
		_placed[id] = instance.get_instance_id()
		return _plate_height(id, 9, instance)
	if not wanted.get("model_pose") is Dictionary: return _accept("Missing model placement for " + str(id))
	var pose: Dictionary = wanted.model_pose
	if pose.is_empty(): return _unplace(id)
	# The native binding refuses malformed arguments before LiveArea.Pose
	# can release an unposed model. Check the complete pose before placing.
	if not (pose.get("scale") is float or pose.get("scale") is int):
		return _accept("Invalid model scale for " + str(id))
	var scale := float(pose.scale)
	if scale == 0.0: return _unplace(id)
	if not pose.get("point") is Vector3 or not pose.get("turn") is Quaternion:
		return _accept("Invalid model placement for " + str(id))
	var point: Vector3 = pose.point
	var turn: Quaternion = pose.turn
	if not point.is_finite() or not turn.is_finite() or not is_finite(scale):
		return _accept("Nonfinite model placement for " + str(id))
	var initial := not _placed.has(id)
	if initial:
		var resref := str(instance.get_meta(Objects.MODEL_RESREF_META, ""))
		if resref.is_empty(): return _accept("No appearance model for object " + str(id))
		if not _accept(ClassDB.class_call_static(BACKEND, &"place", _generation, id, resref, int(wanted.object.objectType))): return false
	var failure := _bind_placement_visual(id, wanted.object)
	if not failure.is_empty():
		if initial:
			var rollback: String = ClassDB.class_call_static(BACKEND, &"remove", _generation, id)
			if not rollback.is_empty(): failure += "\nPlacement rollback failed — " + rollback
		return _accept(failure)
	# LiveArea.Pose destroys a rejected first placement. Publish the owner
	# only when the native pose has committed.
	if not _accept(ClassDB.class_call_static(BACKEND, &"pose", _generation, id,
			point.x, point.y, point.z, turn.x, turn.y, turn.z, turn.w, scale)):
		if initial: _placement_declarations.erase(id)
		return false
	if initial:
		if instance is AnimatedModel:
			# The gameplay rig already selected the authoritative clip, flags
			# and start time. Bind it to this placement only after the pose.
			var error: String = instance.rigs.bind_alloy_models(_generation, id, 1, _accept)
			if not error.is_empty():
				instance.rigs.unbind_alloy_models(_generation, id)
				var rollback: String = ClassDB.class_call_static(BACKEND, &"remove", _generation, id)
				_placement_declarations.erase(id)
				if not rollback.is_empty(): error += "\nProp rollback failed — " + rollback
				return _accept(error)
		_placed[id] = instance.get_instance_id()
		if int(wanted.object.objectType) == 9 and not _plate_height(id, 9, instance):
			if owns_prop(id, instance): _unplace(id)
			return false
	return true

func _sync_props(world) -> bool:
	if _prop_dirty.is_empty(): return true
	var updates := _prop_dirty
	_prop_dirty = {}
	for id in updates:
		var instance: Variant = world.instances.get(id)
		if not _admitted(world, id, instance):
			if not _unplace(id): return false
			continue
		if _placed.has(id) and _placed[id] != instance.get_instance_id() and not _unplace(id): return false
		var initial := not _placed.has(id)
		var life := Lifetime.native_life(world.desired[id].object) if Trace.active else -1
		if not _publish_prop(id, world.desired[id], instance): return false
		if Trace.active and owns_prop(id, instance): _trace_lifetimes[instance.get_instance_id()] = life
		if initial and owns_prop(id, instance):
			_admitted_at[id] = placement_revision
			if not _resume_program_texture(world, id, instance): return false
	return true

func _sample_presented_focus(world, submitted_generation: int, submitted_id: int) -> bool:
	# Only a completed presentation has the corresponding CX light walk.
	if not is_instance_valid(world) or submitted_generation != _generation or world.generation != _generation: return false
	var lighting = world.focus_lighting
	if is_instance_valid(lighting) and lighting.requested and submitted_id == world.controlled_id:
		var actor: Node3D = world.instances.get(submitted_id)
		if is_instance_valid(actor) and lighting.controlled != null and lighting.controlled.get_ref() == actor:
			if not _accept(ClassDB.class_call_static(BACKEND, &"focus_lighting", _generation,
					submitted_id, _vision_effect, _focus_color)): return false
			if not lighting.accept_focus(actor, _focus_color[0], _vision_effect):
				return _accept("Invalid CX focus lighting sample")
	return true

func _sync_blind_lights(world) -> bool:
	_vision_effect = 0
	var active: Dictionary = world.effects.alloy_view_lights if is_instance_valid(world.effects) else {}
	if active.is_empty() and _view_lights.is_empty(): return true
	var selected := 0
	var live: Dictionary[int, Dictionary] = {}
	for effect: int in active:
		var runtime = active[effect]
		var attached := bool(runtime.state.attached114)
		if not attached and not _view_lights.has(effect): continue
		var id := int(runtime.state.target54)
		var owner: Node3D = world.instances.get(id)
		if not owns_actor(id, owner) and not owns_prop(id, owner): continue
		var program: Dictionary = runtime.definition.alloy_view_programs[runtime.current_program()]
		# A program row is immutable. CX owns its clip and attachment after
		# admission. Curve-backed lights still need the host's RequireValid.
		var prior: Variant = _view_lights.get(effect)
		var admission: int = _admitted_at[id]
		var changed: bool = prior == null or prior.id != id or prior.admission != admission \
				or prior.runtime != runtime.get_instance_id() or prior.attached != attached \
				or not is_same(prior.program, program)
		if changed or runtime.definition.has("effect_channels"):
			var view: Dictionary = runtime.definition.hosts[str(id)]
			var offset: Vector2 = runtime.type4_offset(view)
			if not _accept(ClassDB.class_call_static(BACKEND, &"view_light", _generation, id, effect, program.id,
					program.resource, program.string.param1.value, program.float.param2.value,
					runtime._slot_anchor(view, 0), runtime.type4_head(view), offset.x, offset.y, int(attached), runtime)):
				return false
		live[effect] = {"id":id, "admission":admission, "runtime":runtime.get_instance_id(),
				"program":program, "attached":attached} if changed else prior
		if attached and id == world.controlled_id:
			# The darkness gate (param5) and blackout (param6) are independent.
			if runtime.state.field110: _vision_effect = effect
			if int(program.integer.param6.value) != 0: selected = effect
	for effect: int in _view_lights:
		if not live.has(effect) and not _accept(ClassDB.class_call_static(BACKEND, &"remove_view_light", _generation, effect)):
			return false
	# A replacement parent retires its CX light even when the gameplay
	# effect ID survives. Re-select its new Gob after a successful rebind.
	var reselect := selected != _selected_view_light or (selected != 0 and not is_same(live[selected], _view_lights.get(selected)))
	if reselect and not _accept(ClassDB.class_call_static(BACKEND, &"blind_lights", _generation, selected)): return false
	_selected_view_light = selected
	_view_lights = live
	return true

func _release_hud_strips(ui, suspend := false, minimized_owner := -1) -> String:
	if not is_instance_valid(ui) or not ui.alloy_party or not is_instance_valid(ui.desktop): return ""
	var dialogs = ui.desktop.shortcut_dialogs
	var editors := [dialogs.edit if is_instance_valid(dialogs) else null,
			ui.inventory.stack_dialog if is_instance_valid(ui.inventory) else null,
			ui.desktop.dm_creator_text_prompt]
	for editor in editors:
		if not is_instance_valid(editor): continue
		var issue: String
		if minimized_owner >= 0: issue = editor.minimize(_generation, minimized_owner)
		elif suspend: issue = editor.suspend(_generation)
		else: issue = editor.release(_generation)
		if not issue.is_empty(): return issue
	for dm_panel in [ui.desktop.dm_creator, ui.desktop.dm_chooser]:
		if is_instance_valid(dm_panel) and dm_panel.alloy != null:
			var dm_error: String = dm_panel.alloy.release(_generation)
			if not dm_error.is_empty(): return dm_error
	if is_instance_valid(ui.barter) and is_instance_valid(ui.barter.view):
		var barter_error: String = ui.barter.view.release(_generation)
		if not barter_error.is_empty(): return barter_error
	if is_instance_valid(ui.inventory) and is_instance_valid(ui.inventory.store_skin):
		var store = ui.inventory.store_skin
		var store_error: String = store.suspend(_generation) if suspend else store.release(_generation)
		if not store_error.is_empty(): return store_error
	if is_instance_valid(ui.examine_skin):
		var examine_error: String = ui.examine_skin.release(_generation)
		if not examine_error.is_empty(): return examine_error
	var players = ui.desktop.players_frame
	if is_instance_valid(players) and players.alloy_header != null:
		var popup_error: String = players.popup.alloy.release(_generation)
		if not popup_error.is_empty(): return popup_error
		var error: String = players.alloy_header.release(_generation)
		if not error.is_empty(): return error
	var journal = ui.desktop.journal_frame
	if is_instance_valid(journal) and journal.alloy_header != null:
		var header = journal.alloy_header
		var release_error: String = header.minimize(_generation, minimized_owner) if minimized_owner >= 0 else header.release(_generation)
		if not release_error.is_empty(): return release_error
	var skin = ui.desktop.sheet_frame
	if is_instance_valid(skin) and skin.alloy_header != null:
		var reason: String = skin.alloy_header.release(_generation)
		if not reason.is_empty(): return reason
	for strip in [ui.desktop.buffs, ui.desktop.action_queue]:
		if is_instance_valid(strip):
			var error: String = strip.release(_generation)
			if not error.is_empty(): return error
	return ""

func _clear_party_panel(ui, world, retained_owner := -1) -> bool:
	var suspended: bool = is_instance_valid(ui) and ui.gui_suspended and not ui.closed \
			and ui.generation == _generation and ui.presentation_admitted
	if not _accept(_release_hud_strips(ui, suspended, retained_owner)): return false
	if is_instance_valid(ui) and is_instance_valid(ui.desktop) and is_instance_valid(ui.desktop.alloy_spells):
		if ui.alloy_interact != null and not _sync_interaction(ui.alloy_interact, world, true): return false
		if not _accept(ui.desktop.alloy_spells.suspend(_generation, world)): return false
	if is_instance_valid(ui) and is_instance_valid(ui.inventory) and ui.inventory.alloy_inventory != null:
		var cx = ui.inventory.alloy_inventory
		if retained_owner >= 0:
			if not _accept(cx.suspend(_generation, retained_owner, world.area_id)): return false
		elif suspended and _root.mode == Window.MODE_MINIMIZED:
			if not _accept(cx.suspend(_generation, world.controlled_id, world.area_id)): return false
		elif suspended:
			if not _accept(cx.sync(_generation)): return false
		elif not _accept(cx.retire()): return false
	if retained_owner >= 0:
		if not _accept(QuickbarPanel.suspend(ui, _generation, retained_owner)): return false
		if not _accept(MapPanel.suspend(ui, _generation, retained_owner)): return false
		# A minimized window has no hover, but the player scene is still
		# owned by the same server disclosure. Do not replace its camera.
		if _party_tip_input.is_empty(): return true
		_party_tip_input = {}
		return _place_tooltip({}, retained_owner)
	if not _accept(QuickbarPanel.release(ui, _generation)): return false
	if not _accept(MapPanel.release(ui, _generation)): return false
	_party_card_id = 0
	_party_tip_input = {}
	return _accept(ClassDB.class_call_static(BACKEND, &"party_panel", _generation, -1, 0, 0, 0, 0, "", "", 0.0))

func _current_desktop(ui, world, preparing_party := false):
	if not _root.visible or (_root.mode == Window.MODE_MINIMIZED and not preparing_party) \
			or _root.size.x <= 0 or _root.size.y <= 0 \
			or not is_instance_valid(ui) or ui.closed or not ui.presentation_enabled or not world.desired.has(world.controlled_id):
		return null
	var desktop = ui.desktop
	if not is_instance_valid(desktop) or desktop.closed or desktop.generation != _generation \
			or desktop.area_id != world.area_id or desktop.actor_id != world.controlled_id:
		return null
	return desktop

# The two notices belong to the game desktop. They may precede party art.
func _sync_desktop_notices(ui, world) -> bool:
	var desktop = _current_desktop(ui, world)
	if desktop == null or not ui.controls.is_visible_in_tree() \
			or (desktop.target_notice.is_empty() and desktop.preparing_notice.is_empty()):
		return _accept(ClassDB.class_call_static(BACKEND, &"desktop_notices", _generation, -1, 0, 0, "", "", ""))
	var size := _root.get_visible_rect().size
	return _accept(ClassDB.class_call_static(BACKEND, &"desktop_notices", _generation, desktop.actor_id,
			roundi(size.x), roundi(size.y), desktop.target_notice, desktop.preparing_notice,
			desktop.quickbar_frame.dialog_font))

# Use the current gameplay party view, including its disclosure and art gates.
# The original layout and resource keys are independent of the button geometry.
func _current_party(ui, world, preparing := false):
	var desktop = _current_desktop(ui, world, preparing)
	if desktop == null: return null
	var party = desktop.party
	if not is_instance_valid(party) or party.actor_id != world.controlled_id or party.view_id < 0 \
			or party.rows.is_empty():
		return null
	if (not preparing or _root.mode == Window.MODE_MINIMIZED) \
			and (party.art_pending or not is_instance_valid(desktop.party_frame) \
			or not desktop.party_frame.layout_ready or not party.is_visible_in_tree()):
		return null
	var player: Dictionary = party.rows[0]
	if not player.available or player.id != world.controlled_id: return null
	return party

func pick_party_control(owner: int, point: Vector2) -> String:
	if not is_inside_tree() or not _owner_id: return ""
	var session := get_tree()
	var world = session.get("world")
	if session.get("epoch") != _generation or not world_presented(world, _generation) \
			or owner != world.controlled_id or _current_party(session.gameplay_ui, world) == null:
		return ""
	var pixel := _hud_pixel(point)
	if pixel.x < 0: return ""
	var reply: String = ClassDB.class_call_static(BACKEND, &"pick_party", _generation, owner, pixel.x, pixel.y)
	if reply.begins_with("pick_party_error "):
		_accept(reply)
		return ""
	return reply

func _hud_pixel(point: Vector2) -> Vector2i:
	if not _world_pixels_current():
		return Vector2i(-1, -1)
	return _pointer_pixel(point, _presented_transform, _presented_size)

func _pick_map(point: Vector2) -> String:
	if not is_inside_tree() or not _owner_id: return ""
	var session := get_tree()
	var world = session.get("world")
	if session.get("epoch") != _generation or not world_presented(world, _generation) \
			or _current_party(session.gameplay_ui, world) == null: return ""
	var skin = session.gameplay_ui.desktop.map_frame
	if not skin.panel.visible or skin.alloy_view < 0 or skin.alloy_view != skin.panel.view_id: return ""
	var pixel := _hud_pixel(point)
	if pixel.x < 0: return ""
	var hit: String = ClassDB.class_call_static(BACKEND, &"pick_map", _generation, skin.alloy_view, pixel.x, pixel.y)
	if hit.begins_with("pick_map_error "):
		_accept(hit)
		return ""
	return hit

# The player card changes even on same-ID readmission. Never admit a new
# panel, run the visible input loop or authorize a hit while minimized.
func _retained_party_owner(party) -> int:
	if not _party_card_id: return -1
	var card = party.cards.get(0)
	if not is_instance_valid(card) or card.is_queued_for_deletion() or card.get_instance_id() != _party_card_id: return -1
	return party.actor_id

func _sync_party_panel(ui, world) -> bool:
	var party = _current_party(ui, world, true)
	if party == null: return _clear_party_panel(ui, world)
	if _root.mode == Window.MODE_MINIMIZED:
		return _clear_party_panel(ui, world, _retained_party_owner(party))
	var player: Dictionary = party.rows[0]
	if not player.self:
		return _accept("The party panel has no controlled player")
	var queue = ui.desktop.action_queue
	if queue.hud_owner >= 0 and queue.hud_owner != player.id:
		if not _accept(_release_hud_strips(ui)): return false
	var bar = ui.desktop.quickbar_frame
	if bar.alloy_view >= 0 and bar.alloy_owner != player.id:
		if not _accept(QuickbarPanel.release(ui, _generation)): return false
	if ui.desktop.map_frame.alloy_view >= 0 and not ui.desktop.area_map.wanted:
		if not _accept(MapPanel.release(ui, _generation)): return false
	var layout = ui.desktop.party_frame
	if not layout.layout_ready:
		if not layout.failure.is_empty(): return _accept(layout.failure)
		# A real CX backing supplies the remaining member list anchors. Keep
		# the panel out of the view list until the art and input gate opens.
		var anchors := {}
		for hook in ["portrait", "partymembers", "scrollmin", "nextlink"]:
			var p: Variant = ClassDB.class_call_static(BACKEND, &"party_anchor", _generation, player.id, hook)
			if not p is Vector3: return _accept(p)
			anchors[hook] = Vector2(p.x, -p.y) * 100.0
		layout.finish_layout(anchors)
		if not layout.layout_ready: return _accept(layout.failure)
		return true
	if party.art_pending or not party.is_visible_in_tree():
		return _clear_party_panel(ui, world)
	var portrait: String = ui.desktop.portrait_resource(str(player.portraitKey))
	if portrait.is_empty(): return _accept("Missing portrait for the controlled party member")
	var clip := ""
	var sample := 0.0
	var health: Variant = player.health
	if health is Dictionary and health.has("current") and health.has("maximum"):
		var pose := PartyHealth.sample(PartyHealth.percent(health), str(health.get("clip", "percentage")))
		if not _accept(pose.error): return false
		clip = pose.clip
		sample = pose.time
	var rect := Rect2i(PartyLayout.panel_rect(_root.get_visible_rect()))
	if not _accept(ClassDB.class_call_static(BACKEND, &"party_panel", _generation, player.id,
			rect.position.x, rect.position.y, rect.size.x, rect.size.y, portrait, clip, sample)): return false
	if not _sync_party_buttons(party, player) or not _sync_members(party, ui.desktop): return false
	_party_card_id = party.cards[0].get_instance_id()
	if not _accept(PartyScroll.sync(party, _generation)): return false
	DropTrace.mark(DropTrace.ACTIONS)
	if not _accept(queue.sync(_generation)): return false
	if not _accept(ui.desktop.buffs.sync(_generation)): return false
	DropTrace.mark(DropTrace.INVENTORY)
	if not _accept(ui.inventory.alloy_inventory.sync(_generation)): return false
	DropTrace.mark(DropTrace.QUICKBAR)
	if not _accept(QuickbarPanel.sync(ui, world, _generation)): return false
	DropTrace.mark(DropTrace.SPELLBOOK)
	if not _accept(ui.desktop.alloy_spells.sync(_generation, get_tree())): return false
	DropTrace.mark(DropTrace.INTERACTION)
	if not _sync_interaction(ui.alloy_interact, world, false): return false
	var shortcuts = ui.desktop.quickbar
	if not _accept(ClassDB.class_call_static(BACKEND, &"hud_compass", _generation, player.id,
			int(shortcuts.quickbar_id >= 0),
			roundi(_root.get_visible_rect().size.x),
			bar.dialog_font)): return false
	DropTrace.mark(DropTrace.MAP)
	ui.desktop.map_frame.alloy_pick = _pick_map
	if not _accept(MapPanel.sync(ui, world, _generation, _hud_pixel)): return false
	DropTrace.mark(DropTrace.PANELS)
	if not _accept(ui.desktop.sheet_frame.alloy_header.sync(_generation, _hud_pixel)): return false
	if not _accept(ui.desktop.journal_frame.alloy_header.sync(_generation, _hud_pixel)): return false
	if not _accept(ui.desktop.players_frame.alloy_header.sync(_generation, _hud_pixel)): return false
	if not _accept(ui.inventory.store_skin.sync_frame(_generation, _hud_pixel)): return false
	if not _accept(ui.barter.view.sync_frame(_generation, _hud_pixel)): return false
	if not _accept(ui.desktop.players_frame.popup.alloy.sync(_generation, _hud_pixel)): return false
	if not _accept(ui.examine_skin.sync_frame(_generation, _hud_pixel)): return false
	for dm_panel in [ui.desktop.dm_creator, ui.desktop.dm_chooser]:
		if is_instance_valid(dm_panel):
			if dm_panel.alloy == null: return _accept("Godot DM panel still active in Alloy")
			if not _accept(dm_panel.alloy.sync(_generation, _hud_pixel)): return false
	# Retire the previous CX document before publishing the next modal.
	var shortcut = ui.desktop.shortcut_dialogs.edit
	var stack = ui.inventory.stack_dialog
	var editors := [stack, shortcut] if stack.view >= 0 else [shortcut, stack]
	var prompt = ui.desktop.dm_creator_text_prompt
	if is_instance_valid(prompt):
		if prompt.view >= 0: editors.push_front(prompt)
		else: editors.append(prompt)
	for editor in editors:
		if not _accept(editor.sync_frame(_generation, _hud_pixel)): return false
	return _sync_party_tooltip(party)

func _sync_members(party, desktop) -> bool:
	var leader := -1
	var layout = party.native_skin
	var context: Dictionary = {}
	if party.rows.size() > 1 and layout.locator_context.is_valid():
		context = layout.locator_context.call()
	for row: Dictionary in party.rows:
		var indicators: Dictionary = row.get("indicators", {})
		var entry := int(row.entryId)
		if indicators.get("leader", false): leader = entry
		if row.self: continue
		var portrait: String = desktop.portrait_resource(str(row.portraitKey))
		var clip := ""
		var sample := 0.0
		var health: Variant = row.health
		if health is Dictionary and health.has("current") and health.has("maximum"):
			var pose := PartyHealth.sample(PartyHealth.percent(health), str(health.get("clip", "percentage")))
			if not _accept(pose.error): return false
			clip = pose.clip
			sample = pose.time
		var geometry: Variant = ClassDB.class_call_static(BACKEND, &"party_member", _generation, party.actor_id,
				entry, row.id, portrait, str(row.label), layout.dialog_font, clip, sample, str(indicators.get("state", "")), int(row.available))
		if not geometry is Array: return _accept(geometry)
		if geometry.size() != 5 or not party.apply_alloy_member_bounds(entry, Rect2(geometry[0], geometry[1], geometry[2], geometry[3])):
			return _accept("Missing CX party member control for entry %d" % entry)
		clip = ""
		sample = 0.0
		if not context.is_empty():
			var locator := Bearing.decide(int(indicators.get("area", 0x7f000000)) == int(context.area),
					context.position.call(int(row.id)), context.actor, float(context.yaw), 0.0, false)
			if locator.unknown: clip = "angleunknown"
			elif locator.angle != null:
				clip = "angle"
				sample = Bearing.state_time(locator.angle, geometry[4])
		if not _accept(ClassDB.class_call_static(BACKEND, &"party_locator", _generation, party.actor_id,
				entry, row.id, clip, sample)): return false
	return _accept(ClassDB.class_call_static(BACKEND, &"party_roster", _generation, party.actor_id,
			party.rows.size() - 1, leader, party.scroll.scroll_vertical))

func _sync_party_tooltip(party) -> bool:
	var tip: Dictionary = party.active_alloy_tooltip_input()
	if tip.has("error"): return _accept(tip.error)
	if not tip.is_empty():
		tip.viewport = _root.get_visible_rect().size
		tip.owner = party.actor_id
		tip.generation = _generation
	if tip == _party_tip_input: return true
	_party_tip_input = tip
	return _place_tooltip(tip, party.actor_id)

func _sync_options_tooltip(frame) -> bool:
	var tip: Dictionary = frame.tooltip()
	if not tip.is_empty():
		tip.viewport = _root.get_visible_rect().size
		tip.owner = frame.player_id
		tip.view = frame.view
	if tip == _options_tip: return true
	_options_tip = tip
	return _place_tooltip(tip, frame.player_id)

func _place_tooltip(tip: Dictionary, owner: int) -> bool:
	if tip.is_empty():
		return _accept(ClassDB.class_call_static(BACKEND, &"place_tooltip", _generation, owner, 0, "", 0, 0, 0, 0, 0, 0))
	var bubbles: Array = []
	var extent := Vector2i.ZERO
	for column in (1 if tip.secondary.is_empty() else 2):
		var label: PackedByteArray = tip.primary if column == 0 else tip.secondary
		var chosen := BubbleText.bubble_index(2, func(width: int) -> Array:
			var metrics: Variant = ClassDB.class_call_static(BACKEND, &"measure_tooltip",
					_generation, tip.owner, column, tip.model, label, PartyLayout.FONT, width)
			if metrics is Array: return metrics
			_accept(metrics)
			return [])
		if chosen < 0: return false
		var bubble: Array = BubbleText.Bubbles.BUBBLES[chosen]
		bubbles.append(bubble)
		extent.x += int(bubble[0])
		extent.y = maxi(extent.y, bubble[1])
	var point := Vector2i(Tooltip.position_at(tip.point, tip.viewport, Vector2(extent), tip.below))
	for column in bubbles.size():
		var bubble: Array = bubbles[column]
		if not _accept(ClassDB.class_call_static(BACKEND, &"place_tooltip", _generation, tip.owner, column, bubble[2],
				point.x, point.y, int(bubble[0]), int(bubble[1]), int(tip.viewport.x), int(tip.viewport.y))): return false
		point.x += int(bubble[0])
	return true

func _party_bounds(party, button: BaseButton, model: String) -> bool:
	if button.get("bounds_ready"): return true
	var bounds: Variant = ClassDB.class_call_static(BACKEND, &"party_bounds", _generation, party.actor_id, model)
	if not bounds is Rect2: return _accept(bounds)
	if not party.apply_alloy_bounds(model, bounds): return _accept("Invalid native control bounds for " + model)
	return true

func _sync_party_buttons(party, player: Dictionary) -> bool:
	# The party view indexes its controls in command order. Attach the
	# original models in panel order using the action IDs from that view.
	for key in PARTY_ACTION_ORDER:
		var button: BaseButton = null
		for action: Dictionary in party.actions:
			if action.id == key:
				button = party.action_buttons.get(action.index)
				break
		if not is_instance_valid(button): return _accept("Missing party action " + key)
		var clip := ""
		if button.is_visible_in_tree():
			match button.get_draw_mode():
				BaseButton.DRAW_NORMAL: clip = "up"
				BaseButton.DRAW_HOVER: clip = "hilite"
				BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED: clip = "down"
				BaseButton.DRAW_DISABLED: clip = "disabled"
				_: return _accept("Unknown party button state " + key)
		var source: Array = PartyLayout.ACTIONS[key]
		if not _accept(ClassDB.class_call_static(BACKEND, &"party_button", _generation, player.id,
				source[0], source[1], clip)): return false
		if not clip.is_empty() and not _party_bounds(party, button, source[0]): return false
	var card: Control = party.cards.get(player.entryId)
	if not is_instance_valid(card): return _accept("Missing player party card")
	var level: BaseButton = card.get_node_or_null("Box/Level")
	if not is_instance_valid(level): return _accept("Missing player level-up button")
	var portrait: BaseButton = card.get_node_or_null("Box/Portrait")
	if not is_instance_valid(portrait): return _accept("Missing player portrait")
	if not _party_bounds(party, portrait, "pb_portrait"): return false
	if not _accept(ClassDB.class_call_static(BACKEND, &"party_button", _generation, player.id,
			"ctl_btn_pb_lvlup", "portrait", "up" if level.is_visible_in_tree() else "")): return false
	return not level.is_visible_in_tree() or _party_bounds(party, level, "ctl_btn_pb_lvlup")

# Only use the activation and pointer data belonging to this desktop.
# The shader implementation lives in CX. No Godot material is submitted.
func _sync_target(session, world) -> bool:
	var value: Dictionary = Target.current
	if _frames > 0 and value.get("enabled", false) and is_instance_valid(session.gameplay_ui):
		var desktop = session.gameplay_ui.desktop
		var caster = world.instances.get(world.controlled_id)
		if is_instance_valid(desktop) and not desktop.closed and desktop.generation == _generation \
				and Target.has_activation(desktop.get_instance_id()) \
				and desktop.area_id == world.area_id and desktop.actor_id == world.controlled_id \
				and owns_actor(world.controlled_id, caster) and _admitted(world, world.controlled_id, caster) \
				and desktop.target_preview_scope_current(world.desired[world.controlled_id].object):
			var point: Vector3 = value.point
			var size: Vector2 = value["size"]
			var colour: Vector4 = value.color
			_target_visible = true
			return _accept(ClassDB.class_call_static(BACKEND, &"target", _generation, value.type,
					value.shape, value.flags, value.spellId, value.featId, size.x, size.y, value.range,
					point.x, point.y, point.z, colour.x, colour.y, colour.z, colour.w))
	if not _target_visible: return true
	_target_visible = false
	return _accept(ClassDB.class_call_static(BACKEND, &"target", _generation, 0, 0, 0, 0, 0,
			0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))

func owns_glow(id: int) -> bool:
	return _highlight_inputs.has(id) and _highlight_inputs[id][3] == 1

func matches_tab(members: Dictionary, roots: int) -> bool:
	var present := 0
	for id: int in _highlight_inputs:
		if not owns_glow(id): continue
		if not members.has(id): return false
		present += 1
	return present == roots

func _sync_lock_highlight(world, registry, selection, ui, active: bool) -> bool:
	var state: Array = []
	if active and registry.hilite_enabled and is_instance_valid(ui) and ui.world_registry == registry and ui.alloy_interact != null:
		state = ui.alloy_interact.tab_state()
	if not state.is_empty():
		if state.size() != (12 if area_clock_version == 18 else 9) \
				or not state[3] is int or state[3] < 0 or state[3] > 0xffffffff \
				or not state[4] is int or state[4] < 0 or not state[5] is int or state[5] < 0 \
				or not state[6] is float or not state[7] is float or not state[8] is float:
			return _accept("Invalid CX TabTarget highlight input")
		var id: int = state[3]
		var colour := Vector3(state[6], state[7], state[8])
		if not colour.is_finite(): return _accept("Invalid CX TabTarget highlight colour")
		var owner: Node3D = world.instances.get(id)
		if id != 0 and _admitted(world, id, owner) and registry.native_owners.get(id) == owner \
				and registry.target_reveal_admitted(id, owner):
			# CX completed its PostPresent before this frame's replication.
			# A later disclosure can already own the same numeric ID.
			var lifetime := Lifetime.token(world.desired[id].object)
			if lifetime[0][2] == state[4] and lifetime[1][2] == state[5] \
					and Lifetime.matches(ui.desktop.objects.get(id, {}), lifetime) \
					and owner.get_meta(&"native_selection_managed_scope", []) == [_owner_id, _generation, world.area_id, id, lifetime]:
				if not selection.set_lock_highlight(id, owner, colour):
					return _accept("CX TabTarget channel refused by object " + str(id))
				return true
	if not selection.clear_lock_highlight(): return _accept("CX TabTarget channel withdrawal failed")
	return true

func _sync_highlights(world, registry, camera: Camera3D, ui) -> bool:
	var selection = registry.native_highlight if is_instance_valid(registry) else null
	var active: bool = is_instance_valid(selection) and not selection.closed and selection.camera != null \
			and selection.camera.get_ref() == camera and selection.glow_enabled
	if is_instance_valid(selection) and not _sync_lock_highlight(world, registry, selection, ui, active): return false
	if _highlight_inputs.is_empty() and (not active or selection.scene_highlight_inputs().is_empty()): return true
	var wanted: Dictionary[int, Array] = {}
	if active:
		for id: int in selection.scene_highlight_inputs():
			var owner: Node3D = world.instances.get(id)
			if not _admitted(world, id, owner) or registry.native_owners.get(id) != owner \
					or not registry.target_reveal_admitted(id, owner):
				continue
			if not owns_prop(id, owner) and (not _actors.has(id) or _actors[id].owner != owner.get_instance_id()):
				continue
			var state = selection.scene_highlight_state(id, owner)
			if state == null: continue
			# Keep the raw channels, including changes underneath a held highlight.
			# Only CX knows whether this submission touched the scene list.
			var previous: Array = _highlight_inputs.get(id, [])
			if not previous.is_empty() and previous[0] == state.vectors \
					and previous[1] == state.vector_active and previous[2] == state.vector_glow:
				wanted[id] = previous
			else:
				wanted[id] = [state.vectors.duplicate(), state.vector_active.duplicate(), state.vector_glow.duplicate()]
	for id in _highlight_inputs:
		if wanted.has(id): continue
		var released: Variant = ClassDB.class_call_static(BACKEND, &"highlight", _generation, id, 0,
				PackedVector3Array(), PackedInt32Array(), PackedInt32Array())
		if not released is int or released != 0:
			return _accept("CX highlight withdrawal failed for %d, %s" % [id, released])
	for id in wanted:
		var inputs: Array = wanted[id]
		if is_same(_highlight_inputs.get(id), inputs): continue
		var member: Variant = ClassDB.class_call_static(BACKEND, &"highlight", _generation, id, 1,
				inputs[0], inputs[1], inputs[2])
		if not member is int or member not in [0, 1]:
			return _accept("Invalid CX highlight receipt for %d, %s" % [id, member])
		inputs.append(member)
	_highlight_inputs = wanted
	return true

func retire(owner: Node = null) -> void:
	if _owner_id == 0 or (owner != null and owner.get_instance_id() != _owner_id): return
	_redraw.cancel()
	if _loading_owner < 0: release_loading()
	loading_covers_world = false
	_release_level()
	_release_profiles(true)
	if is_inside_tree():
		if _free_camera.get("armed", false): _free_window(FREE_CLOSE)
		_free_camera = {}
		_release_free_pointer()
		var menu = get_tree().get("render_menu")
		if is_instance_valid(menu) and menu._cx_options():
			var frame = menu.native_frame
			if menu.playing_options_active and menu.native_scope.size() == 4 and menu.native_scope[1] == _generation:
				menu.dismiss()
			for child in [menu.video_owner, menu.key_owner]:
				if is_instance_valid(child) and child.generation == _generation:
					_accept(child.release())
			if is_instance_valid(frame) and frame.generation == _generation:
				_accept(frame.release())
		_options_tip = {}
		var registry = get_tree().get("registry")
		if is_instance_valid(registry) and is_instance_valid(registry.native_highlight) \
				and not registry.native_highlight.clear_lock_highlight():
			_accept("CX TabTarget channel withdrawal failed at area retirement")
		var ui = get_tree().get("gameplay_ui")
		if is_instance_valid(ui) and is_instance_valid(ui.inventory) and ui.inventory.alloy_inventory != null:
			if is_instance_valid(ui.desktop) and is_instance_valid(ui.desktop.alloy_spells):
				_accept(ui.desktop.alloy_spells.retire())
			if ui.alloy_interact != null: _accept(ui.alloy_interact.retire())
			_accept(ui.inventory.alloy_inventory.retire())
		if is_instance_valid(ui) and is_instance_valid(ui.chat): ui.chat.retire()
		_accept(_release_hud_strips(ui))
		_accept(QuickbarPanel.release(ui, _generation))
		_accept(MapPanel.release(ui, _generation))
	_panel_image_size = Vector2i.ZERO
	_root.transparent_bg = false
	var world = instance_from_id(_owner_id)
	_owner_id = 0
	if is_instance_valid(_transition_targets):
		_transition_targets.alloy_failed.disconnect(_accept)
		_transition_targets.unbind_alloy(_generation)
	_transition_targets = null
	if is_instance_valid(world) and is_instance_valid(world.effects):
		world.effects.unbind_effect_models(_generation)
	if is_instance_valid(world) and world.instance_ready.is_connected(_object_changed):
		world.instance_ready.disconnect(_object_changed)
		world.instance_state_changed.disconnect(_object_changed)
		world.instance_removed.disconnect(_object_removed)
		world.alloy_program_texture.disconnect(_program_texture)
	_creatures.clear()
	for id in _actors.keys():
		_remove_actor(id)
	_actors.clear()
	_prop_dirty.clear()
	# LiveArea.Dispose releases attached lamps before their parent props.
	if is_instance_valid(_placeable_lights): _placeable_lights.unbind_alloy(_generation)
	_placeable_lights = null
	for id in _placed: _unbind_prop(id)
	_placed.clear()
	_admitted_at.clear()
	_trace_motion.clear()
	_trace_lifetimes.clear()
	_trace_revision = -1
	_placement_declarations.clear()
	_highlight_inputs.clear()
	_area_wind_signature.clear()
	_view_lights.clear()
	_selected_view_light = 0
	_vision_effect = 0
	_follow_ready = false
	_follow_receipt = {}
	_drive_ticket = 0
	_generation = -1
	_options_ticket = {}
	_weather_placed_generation = -1
	published_world_ms = -1
	_target_visible = false
	checked_player = -1
	_frames = 0
	_party_card_id = 0
	_presented_size = Vector2i.ZERO
	if _accept(ClassDB.class_call_static(BACKEND, &"retire")) and (_profile or functional_check):
		# Capture the actual area release before an independent pregame
		# catalog starts acquiring resources for the next menu.
		_retired_observation = stats()
		_retired_observation.transparent_bg = _root.transparent_bg

func _exit_tree() -> void:
	_redraw.cancel()
	_shutdown_renderer()
	if cursor_window != null:
		_accept(cursor_window.close())
		cursor_window = null

func _shutdown_renderer() -> void:
	if not _started: return
	close_device(_device_connection)
	_close_main()
	retire()
	_root.transparent_bg = false
	_root.transparent = false
	_accept(ClassDB.class_call_static(BACKEND, &"shutdown"))
	_started = false

func _sync_weather_placement(acknowledged: int) -> bool:
	# The player's area-ready message leaves before lighting necessarily
	# finishes publishing. Weather's arrival window starts at that message.
	if acknowledged != _generation or _weather_placed_generation == _generation: return true
	if not _accept(ClassDB.class_call_static(BACKEND, &"weather_placed", _generation)): return false
	_weather_placed_generation = _generation
	return true

func _request_weather(row: int, percent: float) -> int:
	var feedback: Array[int] = [-1]
	if not _accept(ClassDB.class_call_static(BACKEND, &"area_weather", _generation, row, percent, feedback)):
		return -1
	return feedback[0]

# A positive ticket owns a pre-area catalog. Once terrain has acquired its
# own catalog, the panel lives with that area until reveal or retirement.
signal loading_opened(panel, owner: int, epoch: int)
signal loading_presented(panel, owner: int, epoch: int, world: bool, ready: bool)
signal loading_released(owner: int, epoch: int)
signal world_uncovered
var loading_covers_world := false
var _loading_owner := 0
var _loading_epoch := -1
var _loading_panel
var _loading_size := Vector2i.ZERO
var _loading_transform := Transform2D.IDENTITY
var _loading_compact := false
var _loading_hover := false
var _loading_pressed := false
var _world_requested := false

func _loading_pixels_current() -> bool:
	return _loading_size != Vector2i.ZERO and _root.transparent_bg and _root.size == _loading_size \
			and _root.get_final_transform() == _loading_transform

func _loading_lost() -> void:
	_loading_size = Vector2i.ZERO
	_loading_pressed = false
	_loading_hover = false
	if is_instance_valid(_loading_panel): _loading_panel.native_lost()

func release_loading(replacing := true) -> bool:
	if _loading_owner > 0: return _close_main(replacing)
	return _close_loading_panel()

func _close_loading_panel() -> bool:
	if not _loading_owner: return true
	var view := _loading_owner
	var epoch := _loading_epoch
	_loading_lost()
	_loading_panel = null
	_loading_owner = 0
	_loading_epoch = -1
	var ok := _accept(ClassDB.class_call_static(BACKEND, &"loading_close", view, epoch))
	if ok: loading_released.emit(view, epoch)
	return ok

func _sync_loading(panel) -> bool:
	if _loading_owner and (_loading_panel != panel or _loading_epoch != panel.epoch \
			or (_loading_owner > 0 and _owner_id) or (_loading_owner < 0 and _loading_owner != -(_generation + 1))):
		if not release_loading(): return false
	var owner := _loading_owner
	if not owner:
		if _owner_id:
			owner = -(_generation + 1)
		else:
			if not _close_main(true) or not _ensure_started() or not _publish_text_inputs(): return false
			_main_serial += 1
			if not _accept(ClassDB.class_call_static(BACKEND, &"pre_main_open", _main_serial, panel.ui.catalog, 35)): return false
			_main_view = _main_serial
			owner = _main_view
	if _loading_compact != panel.compact or not _loading_pixels_current() or not panel.modal_lease.admits():
		_loading_lost()
	_loading_compact = panel.compact
	if not _accept(ClassDB.class_call_static(BACKEND, &"loading_update", owner, panel.epoch,
		panel.art_resource, panel.native_title, panel.native_description, panel.native_tip, panel.native_percent,
		int(_loading_compact), int(_loading_hover), int(_loading_hover and _loading_pressed))): return false
	var opened := not _loading_owner
	_loading_owner = owner
	_loading_panel = panel
	_loading_epoch = panel.epoch
	if opened: loading_opened.emit(panel, owner, _loading_epoch)
	return true

func _loading_presented(size: Vector2i, transform: Transform2D, art_ready: bool) -> void:
	if not is_instance_valid(_loading_panel) or _loading_panel.epoch != _loading_epoch: return
	_loading_size = size
	_loading_transform = transform
	# Keep the last aligned cover blocking gameplay even after the panel
	# retires, until CX has replaced it with the first uncovered image.
	if _loading_owner < 0: loading_covers_world = not _loading_compact
	_loading_panel.native_presented(art_ready)
	loading_presented.emit(_loading_panel, _loading_owner, _loading_epoch, _presented_size == size, art_ready)

func _loading_frame(delta: float) -> void:
	# No world was requested on this tick. Keep the existing world visible
	# behind compact mode until its next actual presentation.
	if not _loading_owner or _loading_compact or not _fault.is_empty(): return
	var size := _root.size
	if not _root.visible or _root.mode == Window.MODE_MINIMIZED or size.x <= 0 or size.y <= 0:
		_keep_panel_image(false)
		_loading_lost()
		return
	if not _root.transparent:
		_root.transparent = true
		_root.transparent_bg = false
		if not _root.transparent:
			_accept("The game UI window refused transparency")
			return
	if not _sync_software_pointer(_loading_owner): return
	var viewport_transform := _root.get_final_transform()
	var reply: Variant = ClassDB.class_call_static(BACKEND, &"loading_draw", _loading_owner, _loading_epoch,
			size.x, size.y, delta, _root.content_scale_factor)
	if reply in ["textures_pending", "window_pending"] or (reply != "art_pending" and not _accept(reply)):
		_keep_panel_image(reply == "textures_pending")
		if reply == "textures_pending" and _loading_pixels_current(): return
		if _panel_image_size == Vector2i.ZERO: _root.transparent_bg = false
		_loading_lost()
		return
	_panel_image_size = size
	_presented_size = Vector2i.ZERO
	_root.transparent_bg = true
	_loading_presented(size, viewport_transform, reply != "art_pending")

func _loading_input(event: InputEventMouse) -> bool:
	var panel = _loading_panel
	if not is_instance_valid(panel) or panel.epoch != _loading_epoch or not panel.blocks_input() \
			or panel.compact != _loading_compact or not _loading_pixels_current() \
			or not panel.modal_lease.admits() or not _fault.is_empty():
		_loading_pressed = false
		_loading_hover = false
		return true
	var at := _pointer_pixel(event.position, _loading_transform, _loading_size)
	var hit: Variant = 0
	if at.x >= 0: hit = ClassDB.class_call_static(BACKEND, &"loading_pick", _loading_owner, _loading_epoch, at.x, at.y)
	if not hit is int or hit not in [0, 1]:
		_accept(hit)
		return true
	_loading_hover = hit == 1
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed: _loading_pressed = _loading_hover
		else:
			var cancel := _loading_pressed and _loading_hover
			_loading_pressed = false
			if cancel: panel.back_requested.emit()
	elif event is InputEventMouseMotion and not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_loading_pressed = false
	return true

func _process(delta: float) -> void:
	_redraw.restore()
	DropTrace.mark(DropTrace.PRESENTER)
	var session := get_tree()
	if session.get("closing") or not _fault.is_empty(): return
	if not _device_events(session): return
	if is_instance_valid(debug_selector) and not debug_selector.pump(self): return
	if not _root.disable_3d:
		_root.disable_3d = true
		_accept("The session re-enabled the Godot 3D viewport")
		return
	# A resize awaiting textures can make the UI opaque while the previous
	# CX surface is still visible. Hide it once even in that interval.
	if _owner_id and _root.mode == Window.MODE_MINIMIZED and _presented_size != Vector2i.ZERO:
		# A minimized window can remain active. Chat sync stops below, so
		# release CX input before hiding this generation's last presentation.
		var ui = session.get("gameplay_ui")
		if is_instance_valid(ui) and ui.generation == _generation and is_instance_valid(ui.chat):
			ui.chat.suspend_input()
		_hide_world()
	var world = session.get("world")
	var panel = session.get("loading_screen")
	var loading: bool = is_instance_valid(panel) and panel.blocks_input() and is_instance_valid(panel.ui)
	if not loading and not release_loading(): return
	var valid: bool = is_instance_valid(world) and not world.retiring and not world.closed and world.generation == session.get("epoch")
	if _device_connection >= 0 and is_instance_valid(session.gameplay_ui) and not session.gameplay_ui.closed \
			and is_instance_valid(session.gameplay_ui.nui):
		DropTrace.mark(DropTrace.NUI)
		var can_reply: bool = valid and session.acknowledged == world.generation and world.ready_for_control()
		if not _accept(session.gameplay_ui.nui.pump(_device_connection, can_reply, world.generation if valid else -1)): return
		DropTrace.mark(DropTrace.PRESENTER)
	if _owner_id and (not valid or _owner_id != world.get_instance_id() or _generation != world.generation):
		retire()
		if not _fault.is_empty(): return
	if not valid or not is_instance_valid(world.terrain) or world.terrain.definition.is_empty():
		if loading:
			if _sync_loading(panel): _loading_frame(delta)
		elif not is_instance_valid(world): _main_frame(session, delta)
		else: _close_main(true)
		return
	# Retire controls and resources before area admission. Only a new CX
	# presentation replaces the last aligned loading image.
	if not _close_main(true): return
	var settings = session.get("render_settings")
	if not is_instance_valid(settings):
		_accept("Missing session render settings")
		return
	if not _owner_id and not _begin(world, settings): return
	if loading and not _sync_loading(panel): return
	_world_requested = false
	_area_frame(session, world, settings, delta)
	if not _world_requested and _loading_owner: _loading_frame(delta)
	DropTrace.mark(DropTrace.BETWEEN_TICKS)

func _area_frame(session, world, settings, delta: float) -> void:
	if not _sync_weather_placement(session.acknowledged): return
	# The registry and the terrain definition can arrive in either order.
	if not is_instance_valid(_transition_targets):
		var targets = session.get("transition_targets")
		if not is_instance_valid(targets) or targets.get_parent() != world: return
		if not _accept(targets.bind_alloy(_generation)): return
		targets.alloy_failed.connect(_accept)
		_transition_targets = targets
	if not world.terrain.alloy_tiles_ready:
		if not _accept(world.terrain.publish_alloy_tiles(_generation)) or not world.terrain.alloy_tiles_ready: return
	var publication_start := Time.get_ticks_usec() if _profile else 0
	# A client-area event can detach the previous clock or advance its scope
	# before snapshot preparation starts. Publish nothing from a mixed pair.
	if session.snapshot_transition_waiting(): return
	if not _sync_desktop_notices(session.gameplay_ui, world): return
	DropTrace.mark(DropTrace.PARTY)
	var work_stage := Trace.begin("world.party", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	var stage_ok := _sync_party_panel(session.gameplay_ui, world)
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	DropTrace.mark(DropTrace.ENVIRONMENT)
	var atmosphere = session.environment
	if is_instance_valid(atmosphere) and not atmosphere.source.is_empty():
		if not _accept(atmosphere.advance_alloy_weather(world, _generation, delta, _request_weather)) or not _fault.is_empty(): return
	var visibility = session.native_visibility_runtime
	if visibility == null:
		_accept("Missing native tile visibility for Alloy")
		return
	# The accepted gameplay scope can trail terrain and the control handoff.
	if visibility.alloy_exploration_current(world):
		if not _accept(visibility.publish_alloy_exploration(world, _generation)): return
	elif (int(world.terrain.definition.network_area.fields["8"]) & 3) != 0:
		return
	if world.borders_started and not _accept(world.terrain.publish_alloy_borders(
			_generation, world.tile_borders_enabled, world.border_disabled)): return
	var clock = session.native_clock_runtime
	if clock == null or not clock.ready:
		# The process clock is configured once before connecting. Waiting for
		# gameplay reveal here would wait for this very frame.
		_accept("Missing active world clock for Alloy")
		return
	if not clock.module_present or not clock.area_present \
			or clock.current_scope != [session.session_connection, _generation, world.area_id]: return
	if clock.current_frame != Engine.get_process_frames():
		_accept("The active Alloy world clock did not advance to the current frame")
		return
	var environment = session.environment
	if not is_instance_valid(environment) or environment.source.is_empty(): return
	if area_clock_version == 18:
		work_stage = Trace.begin("world.lighting", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
		stage_ok = _accept(environment.sample_cx_lighting(world, _generation, delta))
		if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
		if not stage_ok: return
	if environment.sample.is_empty() or environment.range_state.is_empty(): return
	# A moving actor can deliver a cue on the first scene step. Let the
	# outstanding rule-table reads finish before binding its callbacks.
	if _frames == 0 and is_instance_valid(world.effects) and world.effects.footstep_tables_pending(): return
	work_stage = Trace.begin("world.environment", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _accept(environment.publish_alloy_environment(world, _generation))
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	work_stage = Trace.begin("world.props", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _sync_props(world)
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	var camera: Camera3D = session.get("camera")
	if not is_instance_valid(camera) or not camera.is_inside_tree() or camera != _root.get_camera_3d(): return
	# The scene step owns follow, including updates that cannot yet draw.
	if _frames == 0 and session.initial_controlled == null: return
	# A same-lifetime model swap may temporarily remove the displayed
	# subject. Keep the attachment and wait for the replacement's controls.
	var subject: int = session.controller.follow_state.state.get("attachedId", world.controlled_id)
	if subject != world.controlled_id and not _admitted(world, subject, world.instances.get(subject)):
		_suspend_follow()
		return
	var focus: Variant = _controlled_focus(world, session.gameplay_presentation_allowed()
			or (session.loading_screen.epoch == _generation and session.loading_screen.world_ready()))
	if focus == null: return
	# A server attachment can rebind the same player's camera. Collect CX's
	# final pointer and HUD requests before the managed follow drops that camera.
	if area_clock_version == 18 and _follow_ready and _follow_receipt.attached != subject:
		_suspend_follow()
		if not _fault.is_empty(): return
	if _follow_ready:
		_free_window(FREE_SYNC)
		if not _fault.is_empty(): return
	elif _free_camera.get("armed", false):
		_free_window(FREE_CLOSE)
		if not _fault.is_empty(): return
	var wind_source = world.area_wind
	if not is_instance_valid(wind_source) or wind_source.closed:
		_accept("The current area has no wind owner")
		return
	if not wind_source.failure.is_empty() or wind_source.area_signature.size() != 7:
		_accept("Area wind initialization failed • " + wind_source.failure)
		return
	var wind: Array = wind_source.parameters.wind
	if wind_source.area_signature != _area_wind_signature:
		if not _accept(ClassDB.class_call_static(BACKEND, &"area_wind", _generation, wind[0], wind[1], wind[2],
				wind_source.parameters.deviation, wind_source.parameters.pitch)): return
		_area_wind_signature = wind_source.area_signature.duplicate()
	DropTrace.mark(DropTrace.ACTORS)
	work_stage = Trace.begin("world.actors", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _sync_actors(world, delta, focus, settings.second_story_mode, session, settings.fov_degrees)
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	DropTrace.mark(DropTrace.EFFECTS)
	if is_instance_valid(world.effects):
		work_stage = Trace.begin("world.effects", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
		stage_ok = _accept(world.effects.sync_effect_models(_generation, self))
		if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
		if not stage_ok: return
	if is_instance_valid(world.targeting_feedback):
		work_stage = Trace.begin("world.targeting", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
		stage_ok = _accept(world.targeting_feedback.publish(_generation, self))
		if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
		if not stage_ok: return
	if _free_camera.get("armed", false):
		_free_window(FREE_POLL)
		if not _fault.is_empty(): return
	if not _follow_ready: return
	if not _accept(publish_keyhole_inputs(_generation, _free_camera.get("active", false),
			session.camera_cutscene, session.keyhole_policy)): return
	work_stage = Trace.begin("world.lamps", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _accept(_placeable_lights.publish_alloy(_generation, _placed))
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	work_stage = Trace.begin("world.view_lights", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _sync_blind_lights(world)
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	if not _area_acknowledged and session.acknowledged == _generation:
		# A successful publication can still be waiting for the area's lamp tables.
		if _placeable_lights.dirty and not _placeable_lights.area_records.is_empty(): return
		if not _accept(ClassDB.class_call_static(BACKEND, &"area_loaded", _generation)): return
		_area_acknowledged = true
	if not world.ready_for_control() or _root.mode == Window.MODE_MINIMIZED: return
	DropTrace.mark(DropTrace.HUD)
	work_stage = Trace.begin("world.highlights", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _sync_highlights(world, session.registry, camera, session.gameplay_ui)
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	# The phase (day, dusk, night, dawn) is not the millisecond counter used
	# by CX's wave and motion shaders. Read this frame's existing snapshot.
	var timing: Dictionary = clock.reveal_timing()
	if not timing.get("ready", false) or timing.get("source") != "native-primary-world-snapshot-v1" \
			or timing.get("frame") != clock.current_frame or not timing.get("now_ms") is int \
			or timing.now_ms < 0 or timing.now_ms >= timing.get("day_length", 0):
		_accept("Missing world timer milliseconds for Alloy")
		return
	work_stage = Trace.begin("world.chat", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _accept(session.gameplay_ui.chat.sync(_generation))
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	work_stage = Trace.begin("world.nameplates", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _accept(session.gameplay_ui.alloy_plates.sync_frame(world, _generation, session.camera_cutscene,
			session.gameplay_ui.playing_options_active, area_clock_version == 18))
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	work_stage = Trace.begin("world.target", -1, -1, -1, -1, "", "live_world.gd:_area_frame") if Trace.active else 0
	stage_ok = _sync_target(session, world)
	if work_stage: Trace.end(work_stage, "complete" if stage_ok else "stopped")
	if not stage_ok: return
	var draw_start := Time.get_ticks_usec() if _profile else 0
	_world_requested = true
	var submitted_id := int(world.controlled_id)
	var submitted_generation := _generation
	if _record_replay and not _replay_requested and not _loading_owner:
		_replay_requested = true
		var failure := DirectorCapture.control(_generation, "replay")
		if not failure.is_empty(): push_warning(failure)
	if not present_world(delta, submitted_id, timing.now_ms, wind, session.get("keyboard")):
		if _loading_owner and not _loading_pixels_current(): _loading_lost()
		return
	if not _sample_presented_focus(world, submitted_generation, submitted_id): return
	var presented_ui = session.gameplay_ui
	var capture_error := DirectorCapture.presented(world, submitted_generation, presented_ui)
	if not capture_error.is_empty(): push_warning(capture_error)
	if is_instance_valid(presented_ui) and is_instance_valid(presented_ui.inventory) and presented_ui.inventory.alloy_inventory != null:
		if not _accept(presented_ui.inventory.alloy_inventory.presented(submitted_generation, submitted_id, presented_ui.area_id)): return
	if _loading_owner:
		var ready: Variant = ClassDB.class_call_static(BACKEND, &"loading_art_ready", _loading_owner, _loading_epoch)
		if not ready is int:
			_accept(ready)
			return
		_loading_presented(_presented_size, _presented_transform, ready == 1)
		return
	if loading_covers_world:
		loading_covers_world = false
		world_uncovered.emit()
	# The original conversation admission reads the active HUD gate. The
	# current frame publishes that gate when CX accepts its world view.
	var chat = session.gameplay_ui.chat
	if not _accept(chat.dialog.sync(chat)): return
	if not _accept(QuickbarPanel.presented(session.gameplay_ui, _generation, _hud_pixel)): return
	var ui = session.gameplay_ui
	if is_instance_valid(ui) and ui.alloy_party and is_instance_valid(ui.desktop) and is_instance_valid(ui.desktop.action_queue):
		if not _accept(ui.desktop.action_queue.presented(_generation, _hud_pixel)): return
		if not _accept(ui.desktop.buffs.presented(_generation, _hud_pixel)): return
	if _profile:
		publication_us = draw_start - publication_start
		draw_us = Time.get_ticks_usec() - draw_start
	if _profile or functional_check:
		checked_player = -1
		checked_view = camera.global_transform
		checked_fov = camera.fov
		var player: Node3D = world.instances.get(world.controlled_id)
		if _actors.has(world.controlled_id) and is_instance_valid(player) and world.motion.objects.has(world.controlled_id):
			var facing: Vector3 = world.motion.objects[world.controlled_id].orientation
			checked_position = focus
			checked_direction = Vector2(facing.x, facing.y)
			checked_player = int(world.controlled_id)
	# Revalidate after the synchronous UI callbacks. Only a fresh, aligned CX
	# presentation can leave the application window in on-demand mode.
	if not functional_check and not session.closing and session.world == world \
			and is_instance_valid(ui) and not ui.closed and not ui.playing_options_active \
			and (not session.preview_captured or session.report.has("diagnostic_preview")) \
			and not session.screen_capture.pending and world_presented(world, submitted_generation) \
			and local_input_ready():
		_redraw.after_present(_root)

func _hide_world() -> void:
	_panel_image_size = Vector2i.ZERO
	_profiles_presented(false)
	_root.transparent_bg = false
	if _accept(ClassDB.class_call_static(BACKEND, &"hide_world", _generation)):
		_presented_size = Vector2i.ZERO

# The game menu remains active while a child page hides the parent.
# Only the original Options surface offers the CX settings gear.
func _options_parent(menu) -> bool:
	return is_instance_valid(menu) and menu.playing_options_active and menu.native_playing \
		and menu.native_scope.size() == 4 and menu.native_scope[1] == _generation \
		and menu._cx_options() and menu.native_frame.visible and not menu.native_frame.confirming \
		and menu.modal_lease.active and menu.modal_lease.admits()

func _options_press_lost(owner: int, epoch: int) -> void:
	if not owner or _owner_id != owner or epoch != _generation: return
	if hold_focus_release(_options_press_lost.bind(owner, epoch)): return
	_accept(ClassDB.class_call_static(BACKEND, &"cx_options_press_lost", epoch))

func options_focus_lost() -> void:
	if _options_ticket.is_empty() or not is_inside_tree(): return
	var menu = get_tree().get("render_menu")
	if is_instance_valid(menu) and is_instance_valid(menu.modal_order) and menu.modal_order.has_pointer_owner(self):
		menu.modal_order.release_pointer(self)
		_options_press_lost(_owner_id, _generation)

func options_pointer(event: InputEventMouse, button: int, down: bool, wheel: int) -> bool:
	if not _root.has_focus() or not world_presented(get_tree().get("world"), _generation): return false
	var menu = get_tree().get("render_menu")
	if not is_instance_valid(menu) or not menu._cx_options(): return false
	for child in [menu.key_owner, menu.video_owner]:
		if is_instance_valid(child) and child.visible:
			return child.pointer(event, button, down, wheel)
	if not menu.native_frame.presented: return false
	var frame = menu.native_frame
	var hit: int = frame.pick(event.position)
	# As on the pregame page, keep drags local and pair the same physical
	# left release in CX before the parent opens a child or leaves Options.
	var parent_release: bool = button == 1 and not down and frame.has_pointer_capture()
	if frame.confirming or (frame.has_pointer_capture() and not parent_release):
		return frame.pointer(event, hit, button, down)
	if _options_ticket.is_empty() or not _options_parent(menu) or not is_same(menu.modal_lease.ticket, _options_ticket):
		return false
	# Only the parent that received CX's press can deliver its release.
	var order = menu.modal_order
	if button == 1 and not down and not parent_release and not order.has_pointer_owner(self): return false
	var pixel := Vector2i((_root.get_final_transform() * event.position).floor())
	var flags: Variant = ClassDB.class_call_static(BACKEND, &"cx_options_pointer", _generation, pixel.x, pixel.y,
		button, int(down), 2 if event is InputEventMouseButton and event.double_click else 1, wheel,
		int(hit >= 0))
	if not flags is int:
		_accept(flags)
		return true
	if parent_release:
		if flags & 1: frame.cancel_input()
	elif button == 1:
		if not down:
			order.release_pointer(self)
		elif flags & 1:
			var lost := _options_press_lost.bind(_owner_id, _generation)
			if not order.acquire_pointer(self, lost, menu.modal_lease): lost.call()
	if flags & 2 and _options_parent(menu) and is_same(menu.modal_lease.ticket, _options_ticket):
		menu.native_action("resumegamebutton")
	if flags & 1: return true
	return frame.pointer(event, hit, button, down)

func present_world(delta: float, controlled_id: int, now_ms: int, wind: Array, keyboard = null) -> bool:
	var size := _root.size
	if not _root.visible or _root.mode == Window.MODE_MINIMIZED or size.x <= 0 or size.y <= 0:
		_hide_world()
		return false
	if not _root.transparent:
		_root.transparent = true
		_root.transparent_bg = false
		if not _root.transparent: return _accept("The game UI window refused transparency")
	var owner := _owner_id
	var epoch := _generation
	var menu = get_tree().get("render_menu")
	# A live ConfigWindow may allow gameplay outside its bounds. Use the
	# same session decision as the HUD and camera for CX's in-world gate.
	var options_active: bool = get_tree().playing_options_blocks_gameplay()
	var frame = menu.native_frame if is_instance_valid(menu) and menu._cx_options() else null
	var active
	# Retire the departing scene and its tooltip before admitting the next owner.
	if is_instance_valid(frame):
		for surface in [menu.key_owner, menu.video_owner, frame]:
			if not is_instance_valid(surface): continue
			if surface.visible:
				if active != null: return _accept("More than one active Options page")
				active = surface
			elif surface.view >= 0:
				if not _accept(surface.release()): return false
				_options_tip = {}
	if is_instance_valid(active):
		if not _accept(active.sync(epoch, controlled_id)): return false
		if not _sync_options_tooltip(active): return false
	if not _sync_level(epoch, controlled_id): return false
	if not _sync_profiles(epoch, true): return false
	if not _sync_software_pointer(-1 - epoch): return false
	var viewport_transform := _root.get_final_transform()
	_presenting = true
	var options_shown := options_active and _login_view < 0 and _options_parent(menu)
	var ticket: Dictionary = menu.modal_lease.ticket if options_shown else {}
	# stop(false) and focus loss can clear the held slots without another drive command.
	var has_drive: bool = is_instance_valid(keyboard) and not keyboard.is_queued_for_deletion()
	var result: Variant = ClassDB.class_call_static(BACKEND, &"draw", epoch, size.x, size.y,
			delta, controlled_id, now_ms, wind[0], wind[1], wind[2], _root.content_scale_factor, int(options_active), int(options_shown),
			keyboard.drive_keys() if has_drive else PackedInt32Array(), keyboard.drive_walk() if has_drive else 0)
	_presenting = false
	if not _focus_releases.is_empty():
		if functional_check: print("ALLOY focus release after draw • ", _focus_releases.size())
		if not _drain_focus_releases(owner, epoch): return false
	if result == "textures_pending":
		# CX has cleared LevelPresented until the next submission. A
		# retained picture cannot authorize a keyboard or pointer command.
		_level_presented(false)
		# The first draw can wait without having presented a camera yet.
		if _panel_image_size != Vector2i.ZERO: _keep_panel_image(true)
		elif size != _presented_size: _root.transparent_bg = false
		if not _root.transparent_bg: _profiles_presented(false)
		return false
	_panel_image_size = Vector2i.ZERO
	if result == "window_pending":
		_profiles_presented(false)
		_root.transparent_bg = false
		return false
	if not _accept(result):
		_profiles_presented(false)
		_root.transparent_bg = false
		return false
	_profiles_presented(not _loading_owner)
	if _level_view > 0:
		var top := _level_child_view if _level_child_view > 0 else _level_view
		var shown: Variant = ClassDB.class_call_static(BACKEND, &"level_presented", top)
		if not shown is int:
			_level_presented(false)
			return _accept(shown)
		_level_presented(shown == 1)
	_options_ticket = {} if _loading_owner else ticket
	if is_instance_valid(frame): frame.presented = not _loading_owner and frame.visible and frame.view >= 0 and frame.kind == int(frame.confirming)
	if not _loading_owner and is_instance_valid(active) and active != frame: active.on_presented()
	published_world_ms = now_ms
	_presented_size = size
	_presented_transform = viewport_transform
	if not _root.transparent_bg: _root.transparent_bg = true
	if _frames == 0: print("ALLOY first world present ", stats())
	_frames += 1
	return true
