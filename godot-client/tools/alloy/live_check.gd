extends Node
## Local integration check using the normal browser, character chooser and
## disconnect controls. The only terrain input comes from the live area.
const Target = preload("res://systems/native_data/spell_target_input.gd")
const Rules = preload("res://systems/native_data/game_ui_rules.gd")
const Descriptor = preload("res://systems/native_data/spell_targeting_descriptor.gd")
const CameraLifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Presenter = preload("res://tools/alloy/live_world.gd")
const DropTrace = preload("res://tools/alloy/frame_drop.gd")
const Phases = preload("res://tools/alloy/live_phases.gd")
const MapCheck = preload("res://tools/alloy/live_map_check.gd")
const PartyMemberCheck = preload("res://tools/alloy/party_member_check.gd")
const PartyTipCheck = preload("res://tools/alloy/party_tooltip_check.gd")
const PartyLayout = preload("res://systems/native_data/party_bar_layout.gd")
const DenseTarget = preload("res://tools/dense_target.gd")
const Config = preload("res://tools/alloy/config_check.gd")
const ENDPOINTS := ["127.0.0.1:5123", "127.0.0.1:5135"]
const CHARACTER := "installed:wizard.bic"
const FIGHTER := "installed:fighter.bic"
var _check_school := false
const CLERIC := "installed:cleric.bic"
var _character := CHARACTER
var _check_item_spells := false
var session
var result := {"success": false, "visits": [], "choosers": []}
var step := ""
var deadline := 0
var prior_view := -1
var previous_connection := -1
var _connect_sample := {}
var _chooser_sample := {}
var _chooser_prompt := {}
var _record_probe
var _pages_probe
var _creation_probe
var _loading_probe
var _startup_probe
var profile_submitted := false
var _first_axis := Vector3.ZERO
var _peak := 0.0
var _start_frames := 0
var _start_world_ms := -1
var _ready_at := 0
var _walker := ""
var _world_id := 0
var _start_server := Vector3.ZERO
var _start_client := Vector3.ZERO
var _presents_before_walk := 0
var _lit_frames_before_walk := 0
var _departures_before_walk := 0
var _lit_frames_before_camera := 0
var _sun_frames_before_walk := 0
var _sun_frames_before_camera := 0
var _start_alloy := Vector3.ZERO
var _walk_poses := {}
var _walk_clips := {}
var _last_change := 0
var _prior_position := Vector3.ZERO
var _shadow_min := 0
var _shadow_samples := 0
var _last_camera_present := 0
var _grass_refresh_start := -1
var _leg_hits := {}
var _preview_point := Vector3.INF
var _target := -1
var _target_owner: Node3D
var _examines := 0
var _glow_frames := 0
var _pointer_block: Callable
var _checking_glow := false
var _glow_input: WeakRef
var _glow_block := func(_point): return true
var _traveling := false
var _phases: Phases
var _walk_started := false

# The private functional run asks only whether the Godot root canvas submitted
# anything. No clock samples, rendering changes or readback of the window.
func _inspect_canvas() -> void:
	if session.closing or not is_processing(): return
	var root: Window = session.root
	if not root.visible or root.mode == Window.MODE_MINIMIZED: return
	var stages: Dictionary = result.rootCanvas
	if step == "local tools":
		if not root.transparent_bg or not is_instance_valid(session.client_tools) or not session.client_tools.is_visible_in_tree(): return
		if not session.client_tools.bounds("@cancel").has_area(): return
	elif step in ["menu mouse overlay", "DM name editor", "walk", "orbit", "party tooltip"]:
		if not root.transparent_bg: return
		if not stages.has(step):
			var frame: Dictionary = session._alloy_renderer.stats()
			if not frame.get("surfaceAligned", false) or not frame.get("surfaceVisible", false): return
			if step == "menu mouse overlay":
				if frame.get("preMain") == null or frame.preMain.issued <= 0: return
			elif not is_instance_valid(session.world) or not frame.get("inModule",false): return
	else:
		return
	if stages.get(step,false): return
	stages[step] = RenderingServer.viewport_get_render_info(root.get_viewport_rid(),
			RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS,
			RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME) != 0
	if step == "menu mouse overlay" and stages[step]:
		var ui = session.render_menu.pregame
		result.activeControls = [ui.page, ui.main.presented, "status" in ui, "icon_loading_bar" in ui]
		for node in root.find_children("*","CanvasItem",true,false):
			if node.is_visible_in_tree() and node.get_viewport() == root: result.activeControls.append(node.get_class())

func _ready() -> void:
	session = get_tree()
	session.report.alloy_live_check = result
	if not OS.get_cmdline_user_args().has("--alloy-live-check") or DisplayServer.get_name() == "headless":
		_fail("Expected explicit Alloy live check")
		return
	if not OS.get_environment("NWNANALOG_ALLOY_RASTER_CHECK").is_empty():
		# Select the diagnostic before the standalone runtime starts.
		OS.set_environment("NWNANALOG_ALLOY_TRACE_TEXTURE", "wspsc_031_s")
	if "label" in session or "native_output" in session or "material_prewarm" in session \
			or "model_pipeline_warmup" in session or "glow_pipeline_warmup" in session \
			or "native_lighting" in session.render_pool or "native_surface_output" in session.render_pool \
			or session.render_pool.has_method("texture") or session.render_pool.has_method("material"):
		_fail("Unexpected Godot world preparation during Alloy startup")
		return
	result.functional_only = session._alloy_renderer.functional_check
	if OS.get_environment("NWNANALOG_ALLOY_LOADING_CHECK") == "1":
		if not result.functional_only or not OS.get_environment("NWNANALOG_ALLOY_CONNECT_CHECK") == "1":
			_fail("Loading panel check requires an isolated functional connection")
			return
		_loading_probe = preload("res://tools/alloy/loading_check.gd").new()
		_loading_probe.bind(session)
		result.loadingPanels = _loading_probe.samples
	if OS.get_environment("NWNANALOG_ALLOY_CONNECT_CHECK") == "1":
		if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_COMBAT_TEXT_CHECK") == "1" \
				or get_script().resource_path != "res://tools/alloy/live_check.gd":
			_fail("Connection status requires an isolated DensePerf functional visit")
			return
		var startup_mode := OS.get_environment("NWNANALOG_ALLOY_SPLASH_CHECK")
		if startup_mode in ["click","full"]:
			_startup_probe = preload("res://tools/alloy/startup_splash_check.gd").new()
			_startup_probe.bind(session, startup_mode)
			result.startupSplash = _startup_probe.data
		result.connectStatus = []
		result.connectPending = []
	if OS.get_environment("NWNANALOG_ALLOY_SPELL_ACTION_CHECK") == "1" and (not result.functional_only \
			or OS.get_environment("NWNANALOG_ALLOY_SPELLBOOK_CHECK") != "1"):
		_fail("Spell actions require the isolated untimed spellbook check")
		return
	if OS.get_environment("NWNANALOG_ALLOY_QUEUED_LIGHT_CHECK") == "1" and (not result.functional_only \
			or OS.get_environment("NWNANALOG_ALLOY_ACTION_QUEUE_CHECK") != "1" \
			or OS.get_environment("NWNANALOG_ALLOY_SPELL_ACTION_CHECK") == "1"):
		_fail("Queued Lights need an isolated action queue run with both Wizard slots unspent")
		return
	if OS.get_environment("NWNANALOG_ALLOY_EFFECT_LIFETIME_CHECK") == "1" and OS.get_environment("NWNANALOG_ALLOY_EFFECT_CHECK") != "1":
		_fail("Effect lifetime verification requires the isolated Haste check")
		return
	if OS.get_environment("NWNANALOG_ALLOY_EFFECT_CHECK") == "1" and not result.functional_only:
		_fail("Effect checks require an isolated functional visit")
		return
	_check_school = OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") == "1" \
			and "-attributes-skills-school-" in str(session.args.report).get_file()
	_check_item_spells = OS.get_environment("NWNANALOG_ALLOY_ITEM_CHECK") == "1"
	if _check_item_spells and not result.functional_only:
		_fail("Item shortcuts require an untimed functional check")
		return
	result.screen = session.root.current_screen
	# The private chat run must verify the actual game HWND before any menu
	# activation. The launcher cannot vouch for every child in the process tree.
	if str(session.args.report).get_file().begins_with("alloy-join-functional-gui39notice-desk39") \
			or OS.has_environment("NWNANALOG_ALLOY_CHAT_DESKTOP"):
		if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_CHAT_CHECK") != "1" \
				or result.screen < 0 or result.screen == DisplayServer.get_primary_screen():
			_fail("Expected a private untimed chat check on a secondary display")
			return
		var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, session.root.get_window_id())
		var guard := ProjectSettings.globalize_path("res://tools/alloy/check-chat-desktop.py")
		var proof := []
		if OS.execute("py.exe", ["-3.12", guard, "--window", str(hwnd), str(OS.get_process_id())], proof, true) != 0 \
				or "".join(proof).strip_edges() != "Verified non-input chat desktop":
			_fail("Chat trial did not establish a separate non-input desktop")
			return
		result.isolatedChatDesktop = true
	if result.functional_only and OS.get_environment("NWNANALOG_ALLOY_DM_CHECK") == "1" \
			and OS.get_environment("NWNANALOG_MOUSE_TRIAL") == "1":
		result.rootCanvas = {}
		RenderingServer.frame_post_draw.connect(_inspect_canvas)
	if result.functional_only and OS.get_environment("NWNANALOG_ALLOY_DM_CHECK") == "1":
		result.transfer = {}
		if OS.get_environment("NWNANALOG_TRANSFER_TRIAL") == "1" and OS.get_environment("NWNANALOG_TRANSFER_RECOVERY") == "1":
			result.transferRecovery = []
		RenderingServer.frame_post_draw.connect(_observe_transfer)
	_advance("main menu")

# The normal DensePerf catalog can settle before CX's display threshold.
# Request installed, small portraits without injecting counters or changing CX timing.
func _stream_portraits(current: Dictionary, enabled: bool) -> bool:
	var names := preload("res://tools/alloy/stream_portraits.gd").installed(session.world.catalog)
	if names.size() < 128:
		_fail("No installed portrait list for the CX streaming trial")
		return false
	OS.set_environment("NWNANALOG_STREAM_PORTRAITS", ",".join(names))
	var deadline := Time.get_ticks_msec() + 20000
	var proof := {}
	while Time.get_ticks_msec() < deadline and is_processing() and not session.closing:
		await get_tree().process_frame
		if session.closing or not is_processing(): break
		proof = session._alloy_renderer.stats().streamingBar
		if proof.requested == names.size() and proof.resident == names.size() and proof.held == 0 and (not enabled or proof.cleared):
			break
	OS.unset_environment("NWNANALOG_STREAM_PORTRAITS")
	if session.closing or not is_processing(): return false
	current.streamingResult = proof
	if proof.is_empty() or proof.enabled != enabled or not proof.admitted or proof.textures < 1 \
			or proof.requested != names.size() or proof.resident != names.size() or proof.held != 0 \
			or (proof.busyVertices > 0) != enabled or (proof.completeVertices > 0) != enabled or proof.cleared != enabled:
		_fail("Incomplete CX streaming trial " + str(proof))
		return false
	return true

func _pointer_trial(current: Dictionary, pregame := false) -> bool:
	var window: Window = session.root
	var viewport := window.get_visible_rect().size
	var owner: int = session._alloy_renderer._main_view if pregame else -1 - int(current.epoch)
	const CursorPolicy = preload("res://systems/native_data/mouse_cursor.gd")
	var pointer = session.pregame_pointer if pregame else session.gameplay_ui.mouse_cursor
	if not is_instance_valid(pointer) or not pointer.publishing or not pointer.is_processing():
		_fail("Missing active CX pointer owner")
		return false
	var hardware: bool = pointer.hardware_enabled
	var rejected: Variant = ClassDB.class_call_static(&"NwnAlloy",&"cursor_pixels",PackedByteArray([1,2,3]))
	if not (rejected is String and rejected.contains("cursor TGA")):
		_fail("Invalid CX pointer input accepted " + str(rejected))
		return false
	# This trial owns its own window. Keep the physical pointer still and
	# supply the same logical coordinates used by keyboard targeting.
	pointer.set_process(false)
	pointer.set_hardware_enabled(false)
	var software_ok := await _mouse_shapes(current, pointer, viewport, owner)
	if session.closing or not is_processing(): return false
	pointer.set_hardware_enabled(true)
	pointer.set_process(true)
	if not software_ok: return false
	var decoded_before: int = pointer.cx_decoded
	pointer.ensure(1)
	var end := Time.get_ticks_msec() + 5000
	while not pointer.images.has(1) and Time.get_ticks_msec() < end:
		await get_tree().process_frame
		if session.closing or not is_processing(): return false
	if not pointer.images.has(1) or pointer.cx_decoded == decoded_before:
		_fail("CX hardware cursor decode failed " + str(pointer.failures))
		return false
	pointer.publish(CursorPolicy.selection(), false, 1.0)
	if not pointer.installed or pointer.publications < 1 or pointer.cx_visible \
			or not pointer.cursor_images.has("1:32") or "textures" in pointer or "software_pointer" in pointer:
		_fail("Unexpected hardware pointer owner")
		return false
	var image: Image = pointer.images[1]
	current.hardwareMouse = {"resource":CursorPolicy.resource(1), "decoded":pointer.cx_decoded-decoded_before,
		"width":image.get_width(),"height":image.get_height(),"badRejected":true}
	pointer.set_hardware_enabled(hardware)
	return true

func _mouse_shapes(current: Dictionary, pointer, viewport: Vector2, owner: int) -> bool:
	const CursorPolicy = preload("res://systems/native_data/mouse_cursor.gd")
	current.mouseViews = []
	var denied: Variant = ClassDB.class_call_static(&"NwnAlloy", &"software_pointer", owner+1 if owner > 0 else owner-1,
			CursorPolicy.resource(1), 0, 1, 1, int(viewport.x), int(viewport.y))
	if not (denied is String and denied.contains("Stale")):
		_fail("Expected a stale CX mouse owner rejection " + str(denied))
		return false
	for id in [1, 92, 2, 0]:
		var icon: String = CursorPolicy.resource(id)
		var point := Vector2i(viewport * 0.5) + Vector2i(id, 3)
		var before: int = session._alloy_renderer.stats().presents
		if id == 0 and owner > 0:
			var old_errors: int = pointer.failures.size()
			for attempt in 2: pointer.publish(CursorPolicy.selection(293), false, 1.0)
			if pointer.installed or pointer.failures.size() != old_errors + 1:
				_fail("Unavailable pointer was retained or repeatedly published")
				return false
			current.missingWithdrawn = true
		elif id == 0:
			pointer.release()
		else:
			pointer.publish(CursorPolicy.selection(91 if id == 92 else 1, id == 92), id != 1, 1.0)
			pointer.anchor_software_pointer(point)
		if "software_pointer" in pointer or "textures" in pointer or not pointer.images.is_empty() \
				or not pointer.cursor_images.is_empty() or pointer.cx_visible != (id != 0):
			_fail("Godot pointer art or missing CX input during software cursor trial")
			return false
		var deadline := Time.get_ticks_msec() + 5000
		while is_processing() and not session.closing and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
			if session.closing or not is_processing(): return false
			var result: Dictionary = session._alloy_renderer.stats()
			if result.presents <= before: continue
			if owner > 0 and (result.preMain.view != owner or result.preMain.issued < 2):
				_fail("The pointer displaced the main menu's receipt")
				return false
			var item = result.get("pointer")
			if id == 0 and item == null:
				current.mouseViews.append({"released":true})
				break
			if item == null or item.owner != owner or item.sceneName != "sceneGUI_MouseOverlay" \
					or str(item.model).to_lower() != "gui_mouse" or item.icon != icon or item.recipe < 0 or item.issued < 1 \
					or item.clip != ("center" if id == 92 else "default") or item.x != point.x or item.y != point.y:
				_fail("Wrong CX pointer view " + str(item))
				return false
			current.mouseViews.append(item)
			if id == 2 and owner > 0:
				var menu = session.render_menu.pregame
				current.mousePages = [owner]
				for page in ["options", "main"]:
					var tag := "optionsbutton" if page == "options" else "closebutton"
					if not session.probe_pre_main_click(menu, tag) or not await session.await_pregame_page(
							menu, menu.options if page == "options" else menu.main, page):
						_fail("Cannot change pregame page with a CX cursor")
						return false
					var state: Dictionary = session._alloy_renderer.stats()
					if state.preMain.view <= owner or state.preMain.issued < 2 or state.pointer == null \
							or state.pointer.owner != state.preMain.view or state.pointer.scene != item.scene \
							or state.pointer.image != item.image or state.pointer.issued != 1:
						_fail("CX cursor or menu lost during page change")
						return false
					var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"software_pointer", owner,
							"", 0, 0, 0, 0, 0)
					if not (stale is String and stale.contains("Stale")):
						_fail("Retired page dismissed the CX pointer")
						return false
					owner = int(state.preMain.view)
					current.mousePages.append(owner)
			break
	if current.mouseViews.size() != 4:
		_fail("Missing CX MouseOverlay receipts")
		return false
	return true

func _debug_selector_trial() -> bool:
	var panel = session.stock_debug_selector
	if not is_instance_valid(panel) or panel.get_script() != preload("res://tools/alloy/cx_debug_selector.gd") \
			or panel.get_child_count() != 0 or panel != session._alloy_renderer.debug_selector:
		_fail("The live selector is not the local CX owner")
		return false
	# Private client only. Do not toggle the saved shortcut preference.
	var initial: bool = panel.wanted
	panel.set_preference(true)
	var seen := false
	for attempt in 120:
		await RenderingServer.frame_post_draw
		if session.closing or not is_processing(): return false
		var frame: Dictionary = session._alloy_renderer.stats()
		var status: Variant = frame.get("debugSelector")
		if status == null or not status.active: continue
		if not status.menuBound or status.serverBound or status.queued != 0 or frame.localWindow != null \
				or not frame.surfaceAligned or not frame.surfaceVisible or frame.preMain.issued < 1:
			_fail("Local debug selector lost CX ownership")
			return false
		if status.frames > 0 and status.commands > 0:
			seen = true
			result.debugSelector = status
			break
	panel.set_preference(false)
	await RenderingServer.frame_post_draw
	if session.closing or not is_processing(): return false
	if not seen or session._alloy_renderer.stats().get("debugSelector") != null:
		_fail("Missing native debug submission or retirement")
		return false
	panel.set_preference(initial)
	return true

func _tools_trial(ui) -> bool:
	if not await _debug_selector_trial(): return false
	var before: Dictionary = session._alloy_renderer.stats()
	var current: Dictionary = before.preMain
	var button: Dictionary = current.controls[6]
	if "client_tools_button" in ui or button.tag.to_lower() != "reponewsbutton" or button.caption != "Client Tools" or not button.enabled \
			or button.visibleCaption != button.caption or button.vertices <= 0 or button.recipe < 0 or current.issued < 1:
		_fail("Client Tools did not reach the installed CX main menu")
		return false
	var viewport: Rect2 = session.root.get_visible_rect()
	for control in current.controls:
		if not control.enabled: continue
		var box: Rect2 = ui.main.bounds(control.tag.to_lower())
		if not box.has_area() or not viewport.encloses(box) or ui.main.pick(box.get_center()) != control.slot:
			_fail("Unreachable main menu button %s at %s in %s" % [control.tag,box,viewport])
			return false
	if not session.probe_pre_main_click(ui, "reponewsbutton") or ui.page != "client-tools" \
			or not is_instance_valid(ui.client_tools) or not ui.client_tools.is_visible_in_tree():
		_fail("Client Tools did not open from its CX control")
		return false
	var tools = ui.client_tools
	if tools is CanvasItem or not tools.find_children("*","CanvasItem",true,false).is_empty():
		_fail("Client Tools still has Godot controls")
		return false
	for attempt in 120:
		await RenderingServer.frame_post_draw
		if session.closing or not is_processing(): return false
		if tools.visible and tools.bounds("@cancel").has_area(): break
	var state: Dictionary = session._alloy_renderer.stats()
	var local: Variant = state.localWindow
	if ui.main.is_visible_in_tree() or ui.main.has_pointer_capture() or ui.main.button_admitted("reponewsbutton") \
			or ui.main.pick(Vector2.ZERO) >= 0 or not session.root.transparent_bg or not state.surfaceAligned \
			or state.surfaceHides != before.surfaceHides or not local is Dictionary or local.view != tools.view \
			or not local.tools or not local.bound or local.commands <= 0 or not tools.bounds("@cancel").has_area() \
			or not tools.bounds("@tab/0").has_area() or not tools.bounds("@tab/1").has_area() or not tools.bounds("@tab/2").has_area():
		_fail("Client Tools lacks CX commands, coverage, controls or sole input")
		return false
	preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_ESCAPE)
	if not await session.await_pregame_page(ui,ui.main,"main") or ui.client_tools.visible \
			or not ui.main.button_admitted("reponewsbutton") or ui.main.view <= current.view:
		_fail("No fresh CX page after leaving Client Tools")
		return false
	var after: Dictionary = session._alloy_renderer.stats()
	if after.localWindow != null or not after.surfaceAligned or after.surfaceHides != before.surfaceHides:
		_fail("Client Tools did not release cleanly back to the main menu")
		return false
	result.clientTools = {"view":current.view,"returnView":ui.main.view,"control":button.button,"recipe":button.recipe,"commands":local.commands,
		"caption":button.visibleCaption,"viewport":[viewport.size.x,viewport.size.y],"scale":session.root.content_scale_factor}
	return true

func _advance(next: String, seconds := 75) -> void:
	step = next
	result.step = step
	deadline = Time.get_ticks_msec() + seconds * 1000
	_record()
	print("ALLOY live • ", step)

func _record() -> void:
	var path := str(session.args.report).trim_suffix(".json") + ".alloy.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(result))
		file.close()

func _restore_input() -> void:
	if not _checking_glow: return
	_checking_glow = false
	if step == "outline" and is_instance_valid(session.registry):
		ClassDB.class_call_static(&"NwnAlloy", &"check_highlight_style", session.epoch, 0)
	var input: Variant = _glow_input.get_ref()
	_glow_input = null
	if is_instance_valid(input):
		if is_instance_valid(input.key_bindings): input.key_bindings.clear_highlight()
		if input.extra_pointer_block == _glow_block: input.extra_pointer_block = _pointer_block
	_pointer_block = Callable()

func _fail(reason: String) -> void:
	_restore_input()
	set_process(false)
	result.failure = reason
	_record()
	session.fail("Alloy live check • " + step + " • " + reason)

func _same_visit(world, visit: Dictionary) -> bool:
	return is_processing() and session.root.disable_3d and is_instance_valid(session._alloy_renderer) \
		and is_instance_valid(world) and world == session.world and not world.closed and not world.retiring \
		and session.session_connection == visit.connection and session.epoch == visit.epoch \
		and world.generation == visit.epoch and world.area_id == visit.area_id \
		and world.controlled_id == int(visit.controlled.id)

# Optional private trial. Keep the walkers and ordinary gameplay running
# without polling renderer.stats each frame. The host log owns the timings.
func _crowd_wait_for_draw(visit: Dictionary, tick: int, draws: int) -> void:
	# A deferred completion from the preceding draw may already be queued.
	while Engine.get_frames_drawn() == draws:
		await RenderingServer.frame_post_draw
	visit.crowdDrawWait = Engine.get_process_frames() - tick

func _crowd_window(world, visit: Dictionary) -> bool:
	var window: Window = session.root
	var screen := window.current_screen
	var control := OS.get_environment("NWNANALOG_ALLOY_CROWD_CONTROL")
	if control not in ["", "full", "internal", "window"]:
		_fail("Unknown Alloy crowd control")
		return false
	if result.functional_only or result.endpoint != "127.0.0.1:5135" or screen < 0 or screen != result.screen \
			or screen == DisplayServer.get_primary_screen() or window.mode != Window.MODE_WINDOWED \
			or session.native_point_shadow_limit() != 4 or not _same_visit(world, visit):
		_fail("Expected private timed crowd check on a secondary window with four shadow maps")
		return false
	var original_size := window.size
	var original_position := window.position
	var renderer = session._alloy_renderer
	var last := int(renderer.frame_count)
	var issue := ""
	var samples := []
	_advance("crowd window", 60)
	var mode := Window.MODE_WINDOWED if control == "window" else Window.MODE_MAXIMIZED
	if control == "window":
		var usable := DisplayServer.screen_get_usable_rect(screen)
		var size := Vector2i(1720, 685)
		var target := Rect2i(usable.get_center() - size / 2, size)
		if not usable.encloses(target) or not usable.encloses(Rect2i(target.position, original_size)):
			_fail("Half-size crowd window would leave the secondary display")
			return false
		window.position = target.position
		window.size = size
	else:
		window.mode = mode
	# Three seconds for the swapchain change, then 36 seconds for at least
	# two whole ten-second coverage windows free of resizing and loading.
	for i in 13:
		await get_tree().create_timer(3.0).timeout
		if session.closing or not is_processing(): break
		if not _same_visit(world, visit) or session._alloy_renderer != renderer or not renderer.world_presented(world, visit.epoch) \
				or window.current_screen != screen or screen == DisplayServer.get_primary_screen() or window.mode != mode \
				or renderer.frame_count <= last or (i > 0 and window.size != Vector2i(samples[0].width, samples[0].height)):
			issue = "Crowd sample lost its world, presentations or secondary window"
			break
		last = int(renderer.frame_count)
		# Keep full renderer inspection outside the measured intervals.
		if i != 0 and i != 12: continue
		var state: Dictionary = renderer.stats()
		if state.is_empty() or state.generation != visit.generation or state.frames != state.presents \
				or not state.surfaceAligned or not state.surfaceVisible or state.faults or state.skipped \
				or not _point_shadows_at_budget(state, 4) or not Presenter.window_sizes_match(state, window.size) \
				or (control != "internal" and Vector2i(state.renderWidth, state.renderHeight) != window.size):
			issue = "Crowd sample lost the native viewport or shadow budget"
			break
		if not state.get("timing") is Dictionary or state.timing.get("gpu_frames", -1) != state.frames:
			issue = "Crowd sample lost native frame timing"
			break
		if i == 0 and RenderingServer.frame_pre_draw.connect(DropTrace.before_draw) != OK:
			issue = "Could not observe the crowd window draw boundary"
			break
		samples.append({"frame":state.frames, "actors":state.actors, "poseOwners":state.poseOwners,
				"control":control, "renderWidth":state.renderWidth, "renderHeight":state.renderHeight,
				"appDraws":Engine.get_frames_drawn(),
				"timing":state.timing, "gpuPassMs":state.gpuPassMs,
				"atBudget":state.shadows.framesAtBudget, "sun":state.shadows.sunFrames,
				"effects":state.effectModels, "width":state.width, "height":state.height, "shadows":state.shadows.currentBound})
	if RenderingServer.frame_pre_draw.is_connected(DropTrace.before_draw):
		RenderingServer.frame_pre_draw.disconnect(DropTrace.before_draw)
	if session.closing or not is_processing(): return false
	visit.crowdWindow = samples
	if issue.is_empty():
		# Exercise the draw await used by screenshots after the timed walk.
		# Do not read the viewport or save any images.
		await get_tree().process_frame
		if session.closing or not is_processing(): return false
		var tick := Engine.get_process_frames()
		var draws := Engine.get_frames_drawn()
		_crowd_wait_for_draw(visit, tick, draws)
		await get_tree().process_frame
		if session.closing or not is_processing(): return false
		visit.crowdWaitDraws = Engine.get_frames_drawn() - draws
		if visit.crowdWaitDraws != 1:
			issue = "Application draw waiter missed its frame"
		# Completion can arrive later on the separate rendering thread.
		# Keep the existing crowd window timeout while waiting for it.
		while issue.is_empty() and not visit.has("crowdDrawWait"):
			await get_tree().process_frame
			if session.closing or not is_processing(): return false
	if window.current_screen != screen or screen == DisplayServer.get_primary_screen():
		_fail("Secondary display changed during the crowd sample")
		return false
	window.mode = Window.MODE_WINDOWED
	window.size = original_size
	window.position = original_position
	await get_tree().create_timer(1.0).timeout
	if session.closing or not is_processing(): return false
	if not issue.is_empty():
		_fail(issue)
		return false
	var elapsed := int(samples[1].frame - samples[0].frame)
	if elapsed <= 0 or samples[1].atBudget - samples[0].atBudget != elapsed or samples[1].sun - samples[0].sun != elapsed:
		_fail("Crowd sample did not maintain shadows for every frame")
		return false
	if not _same_visit(world, visit) or window.current_screen != screen or screen == DisplayServer.get_primary_screen() \
			or window.mode != Window.MODE_WINDOWED or window.size != original_size or window.position != original_position:
		_fail("Could not restore the secondary crowd window")
		return false
	return true

func _check_highlight_style(outline: bool) -> bool:
	var issue: String = ClassDB.class_call_static(&"NwnAlloy", &"check_highlight_style", session.epoch, int(outline))
	if issue.is_empty(): return true
	_fail(issue)
	return false

func glow_owner_error(state: Dictionary, scene: int) -> String:
	var selection = session.registry.native_highlight
	if not is_instance_valid(selection) or not selection.glow_enabled or "style" in selection:
		return "Expected CX-owned selection style"
	if not session.registry.alloy_pointer_bound or selection.camera == null or selection.camera.get_ref() != session.camera:
		return "Selection is not bound to the active world camera"
	if selection.is_processing() or selection.get_child_count() != 0 or selection.has_method("configure_assets") \
			or "alloy_projection" in selection or "bounds" in selection or "outline_hulls" in selection or "texture_source" in selection:
		return "Godot highlight bounds, texture preparation or processing still active"
	if scene <= 0 or state.worldScene != scene or state.glow.scene != scene or state.generation != session.epoch:
		return "CX glow does not belong to the current world scene"
	return ""

# The viewport holds just the HUD. For opt-in visual checks sample the
# composed client rectangle only while the current visit owns the view.
func _capture_client(visit: Dictionary, stage: String) -> void:
	if not result.functional_only or OS.get_environment("NWNANALOG_ALLOY_CAPTURE_CHECK") != "1": return
	var window: Window = session.root
	var renderer = session._alloy_renderer
	var world = session.world
	var bounds := Rect2i(window.position, window.size)
	var state: Dictionary = renderer.stats()
	if not window.has_focus() or not _same_visit(world, visit) or not renderer.world_presented(world, visit.epoch) \
			or not state.surfaceVisible or not state.surfaceAligned or state.generation != visit.epoch \
			or bounds.size != Vector2i(state.width, state.height):
		push_warning("Client capture skipped without a focused, aligned view at " + stage)
		return
	var image := DisplayServer.screen_get_image_rect(bounds)
	var path := str(session.args.report).trim_suffix(".json") + "." + stage + ".png"
	if image == null or image.get_size() != bounds.size or not window.has_focus() \
			or bounds != Rect2i(window.position, window.size) or image.save_png(path) != OK:
		push_warning("Client capture unavailable at " + stage)
		return
	visit.get_or_add("captures", {})[stage] = {"image":path.get_file(), "present":state.presents,
		"width":bounds.size.x, "height":bounds.size.y}

static func _check_plate_hook(world, facts: Dictionary, report: Dictionary) -> String:
	const Anchor = preload("res://systems/native_data/nameplate_anchor.gd")
	var id: int = facts.id
	var kind: int = facts.type
	if kind not in [5, 9]: return ""
	var instance: Node3D = world.instances.get(id)
	if not is_instance_valid(instance): return "Missing admitted nameplate model"
	var point: Array[Vector3] = [Vector3.INF]
	var reply: String = ClassDB.class_call_static(&"NwnAlloy", &"nameplate_hook", world.generation, id, kind, point)
	if reply != "" and reply != "no_hook": return "CX hook query for %s failed %s" % [id, reply]
	var found := reply.is_empty()
	if found != point[0].is_finite(): return "Inconsistent CX model hook result"
	var key := &"native_nameplate_height" if kind == 5 else &"native_speech_height"
	if not instance.has_meta(key) or not facts.has("height") or facts.height != instance.get_meta(key): return "Missing CX height for " + str(id)
	var height: float = instance.get_meta(key)
	var expected: float
	if kind == 5:
		var plan: Array = world.alloy_creature_models.get(id, [])
		if plan.is_empty(): return "No current root on CX actor " + str(id)
		expected = Anchor.height_for_head(found, point[0].z) * float(plan[0].get("scale", 1.0))
	else:
		expected = Anchor.height_for_placeable(found, point[0].z)
	if not is_finite(height) or not is_equal_approx(height, expected): return "Stale CX height for " + str(id)
	var category := str(kind) + ("_hook" if found else "_absent")
	report.hooks[category] = int(report.hooks.get(category, 0)) + 1
	return ""

static func _plate_sources(session_ui, world, registry, visit: Dictionary, frame: Dictionary) -> String:
	# Inspect the same disclosure and placement lookup used by the CX input.
	# No GUI, forced hover or fake objects. This alone cannot prove a CX draw.
	const Source = preload("res://tools/alloy/cx_plate_objects.gd")
	var id: int = world.controlled_id
	var actor := Source.object_facts(session_ui, world, id)
	var report := {"controlled":id, "fields":actor.keys(), "targetTypes":{}, "hooks":{}, "named":0, "visible":0}
	visit.plateInputs = report
	var received: Dictionary = session_ui.text.objects.get(id, {})
	if actor.is_empty() or not actor.visible or actor.type != 5 or actor.area != visit.area_id or actor.connection != visit.connection \
			or actor.nativeLifetime != received.get("nativeLifetime") or actor.knownLifetime != received.get("clientKnownLifetime") \
			or actor.position != world.motion.objects[id].render or not Source.has_name_input(actor):
		return "Missing controlled nameplate data " + str(report)
	var bands: Array = session_ui.text.tables.get("damagelevels", {}).get("orderedRows", [])
	report.damageRows = bands.size()
	report.localized = 0
	if ClassDB.class_has_method(&"NwnAlloy", &"cx_plate_bands"):
		var captions: Variant = frame.get("nameplateBands")
		if not captions is Array or captions.size() != mini(256, bands.size()):
			return "Missing CX damage table or wrong physical row count " + str(report)
		for caption in captions:
			if caption is String and not caption.is_empty(): report.localized += 1
		if report.localized == 0: return "CX has no damage captions " + str(report)
	else:
		for index in bands.size():
			var word: Variant = Source.damage_word(session_ui.text, index)
			if word is String and not word.is_empty(): report.localized += 1
		if report.localized == 0 or Source.damage_word(session_ui.text, bands.size()) != null:
			return "Missing damage table or invalid row accepted " + str(report)
	if session_ui.desktop.rules.portrait(received, 3).is_empty():
		return "Neither custom nor table portrait disclosed " + str(report)
	var error := _check_plate_hook(world, actor, report)
	if not error.is_empty(): return error
	var wrong_type: Array[Vector3] = [Vector3.INF]
	var wrong_reply: String = ClassDB.class_call_static(&"NwnAlloy", &"nameplate_hook", world.generation, id, 9, wrong_type)
	if wrong_reply != "model_pending" or wrong_type[0] != Vector3.INF: return "Creature lent its model to a placeable"
	report.wrongTypeRefused = true
	for target in registry.tab_eligible_ids():
		var facts := Source.object_facts(session_ui, world, target)
		if facts.is_empty() or not facts.visible:
			if world.alloy_placement_current(target, world.instances.get(target)):
				return "Current placement has no matching speech witness for " + str(target)
			continue
		var source: Dictionary = session_ui.text.objects.get(target, {})
		if facts.id != target or facts.connection != visit.connection or facts.area != visit.area_id or facts.type != source.get("objectType") \
				or facts.nativeLifetime != source.get("nativeLifetime") or facts.knownLifetime != source.get("clientKnownLifetime"):
			return "Nameplate target does not match the current disclosure"
		var kind := str(facts.type)
		report.targetTypes[kind] = int(report.targetTypes.get(kind, 0)) + 1
		report.visible += 1
		if Source.has_name_input(facts): report.named += 1
		if target != id:
			error = _check_plate_hook(world, facts, report)
			if not error.is_empty(): return error
	if report.hooks.get("5_hook", 0) == 0: return "No real HeadConjure hook reached CX " + str(report)
	if report.hooks.get("9_hook", 0) == 0: return "No real head_hit hook reached CX " + str(report)
	if not Source.object_facts(session_ui, world, -1).is_empty(): return "Undisclosed nameplate ID admitted"
	return ""

func _check_map(visit: Dictionary) -> bool:
	var renderer = session._alloy_renderer
	var world = session.world
	_advance("map", 15)
	var before: int = renderer.stats().presents
	var issue: String = await MapCheck.run(self, world, visit)
	if session.closing or not is_processing(): return false
	if not issue.is_empty():
		_fail(issue)
		return false
	if not _same_visit(world, visit) or renderer != session._alloy_renderer:
		_fail("Alloy ownership changed while displaying the area map")
		return false
	PartyTipCheck.dismiss(self)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if session.closing or not is_processing(): return false
	var after: Dictionary = renderer.stats()
	visit.map.presents = int(after.presents) - before
	if after.generation != visit.generation or visit.map.presents < 2 or after.faults != 0:
		_fail("Alloy stopped presenting behind the area map")
		return false
	# Observe the disclosed roster and the current CX window.
	# A working map button alone does not prove a native GUI draw.
	var ui = session.gameplay_ui
	var desktop = ui.desktop
	var party = desktop.party
	if not ui.presentation_enabled or desktop.generation != visit.epoch or desktop.area_id != visit.area_id \
			or desktop.actor_id != world.controlled_id or party.actor_id != world.controlled_id \
			or party.view_id < 0 or party.rows.is_empty() or party.art_pending:
		_fail("Player panel belongs to a stale or incomplete HUD")
		return false
	var player: Dictionary = party.rows[0]
	var window: Window = session.root
	if not player.self or not player.available or player.id != world.controlled_id \
			or Vector2i(after.screenW, after.screenH) != window.size or not is_equal_approx(after.guiScale, window.content_scale_factor):
		_fail("Player panel owner or CX window inputs disagree")
		return false
	var panel := PartyLayout.panel_rect(window.get_visible_rect())
	# Compare the current owner to the input without feeding its controls to CX.
	var actual: Rect2 = party.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, party.size)
	if not desktop.party_frame.layout_ready or not party.is_visible_in_tree() or not actual.is_equal_approx(panel) \
			or str(player.portraitKey).is_empty() or not player.health is Dictionary:
		_fail("Incomplete DensePerf player panel or unexpected layout %s, expected %s" % [actual, panel])
		return false
	if OS.get_environment("NWNANALOG_ALLOY_INSPECTOR_CHECK") == "1" and is_same(visit, result.visits[0]):
		if not result.functional_only or result.endpoint != "127.0.0.1:5135":
			_fail("Entity Inspector check requires isolated DensePerf")
			return false
		_advance("Entity Inspector", 45)
		issue = await preload("res://tools/alloy/inspector_live_check.gd").run(self, world, visit)
		if session.closing or not is_processing(): return false
		if not issue.is_empty():
			_fail(issue)
			return false
	if OS.get_environment("NWNANALOG_ALLOY_OPTIONS_GEAR_CHECK") == "1":
		_advance("Options gear", 30)
		visit.optionsGear = await preload("res://tools/alloy/options_gear_check.gd").run(self, world, visit)
		if session.closing or not is_processing(): return false
		if not visit.optionsGear.get("success", false):
			_fail(visit.optionsGear.get("failure", "Missing Options evidence"))
			return false
	if OS.get_environment("NWNANALOG_ALLOY_PLATE_INPUT_CHECK") == "1":
		if not result.functional_only or result.endpoint != "127.0.0.1:5135":
			_fail("Nameplate checks require the isolated untimed server")
			return false
		if ui.alloy_plates == null or "overhead" in ui or "overhead_popup_registry" in ui or "overhead_popup_source" in ui \
				or "nameplate_source" in session.hud or "nameplate_root" in session.hud or "nameplate_rules" in session.hud \
				or session.hud.has_method("labels_with_tab_sweep") or "floating_rows" in ui \
				or session.world_input._alloy_feedback != ui.alloy_plates.feedback_targets:
			_fail("CX needs exclusive ownership of nameplates and speech")
			return false
		issue = _plate_sources(ui, world, session.registry, visit, renderer.stats())
		visit.plateInputs.godotOwner = false
		if issue.is_empty():
			_advance("nameplate targets", 15)
			issue = await preload("res://tools/alloy/plate_target_check.gd").new().run(self, world, visit)
			if session.closing or not is_processing(): return false
		if not issue.is_empty():
			_fail(issue)
			return false
		if OS.get_environment("NWNANALOG_ALLOY_PLATE_CLOSE_CHECK") == "1":
			_fail("Intentional active session closure after CX nameplate verification")
			return false
	_advance("quickbar", 30)
	issue = await preload("res://tools/alloy/quickbar_check.gd").run(self, world, visit)
	if session.closing or not is_processing(): return false
	if not issue.is_empty():
		_fail(issue)
		return false
	if OS.get_environment("NWNANALOG_ALLOY_CHAT_CHECK") == "1":
		if not result.functional_only or result.endpoint != "127.0.0.1:5135":
			_fail("Chat interaction checks require the isolated untimed server")
			return false
		_advance("CX chat", 20)
		issue = await preload("res://tools/alloy/chat_check.gd").run(self, world, visit)
		if session.closing or not is_processing(): return false
		if not issue.is_empty():
			_fail(issue)
			return false
	if OS.get_environment("NWNANALOG_ALLOY_SPELLBOOK_CHECK") == "1":
		_advance("CX spellbook", 30)
		issue = await preload("res://tools/alloy/spellbook_check.gd").check(self, world, visit)
		if session.closing or not is_processing(): return false
		if not issue.is_empty():
			_fail(issue)
			return false
	# DbGui.LastIssued is per view. Inspect the actual player-only sample
	# taken while the bar was hidden, before the restored bar draws last.
	var native: Variant = visit.partyOnly
	visit.erase("partyOnly")
	if not native is Dictionary or native.owner != player.id or native.presents < 2 or not native.capture \
			or native.issued == null or native.issued < 4 or native.scene == 0 or native.camera == 0 or not native.visibleHealth \
			or native.portrait != desktop.portrait_resource(str(player.portraitKey)) \
			or native.health != player.health.get("clip", "percentage") \
			or Rect2i(native.x, native.y, native.width, native.height) != Rect2i(panel) \
			or not " submits, " in native.vk or "REFUSED" in native.vk or "skipped" in native.vk \
			or "no vertex layout" in native.vk or "stand-in texture" in native.vk:
		_fail("Missing native party draw or mismatched party inputs " + str(native))
		return false
	var card: Control = party.cards.get(0)
	var painter_absent := PartyTipCheck._native_card(desktop, card)
	if not ui.alloy_party or not painter_absent or party._alloy_card(0) != card:
		_fail("Godot still owns part of the Alloy player panel")
		return false
	for bad in [[visit.generation - 1, player.id, "pb_portrait"], [visit.generation, -1, "pb_portrait"],
			[visit.generation, player.id, "pb_absent"]]:
		var rejection: Variant = ClassDB.class_call_static(&"NwnAlloy", &"party_bounds", bad[0], bad[1], bad[2])
		if not rejection is String or rejection.is_empty():
			_fail("Accepted invalid party geometry " + str(bad))
			return false
	var button := card.get_node_or_null("Box/Portrait") as BaseButton
	if not button or button.disabled or not button.get("bounds_ready") or not button.get_global_rect().has_area() \
			or not button.get_meta("native_tooltip_managed", false) or button.call("native_tooltip_content").is_empty():
		_fail("Player portrait input no longer available")
		return false
	var hits: Array[String] = []
	for action in party.actions:
		var control: BaseButton = party.action_buttons.get(action.index)
		var model: String = PartyLayout.ACTIONS[action.id][0]
		if not control or not control.is_visible_in_tree() or not control.get("bounds_ready") or control.get("model_name") != model \
				or not card.is_ancestor_of(control) or "frame_skin" in ui.inventory \
				or not control.get_meta("native_tooltip_managed", false) \
				or not native.buttons.get(model, "") in ["up", "hilite", "down", "disabled"] \
				or not control.call(&"_has_point", control.size * 0.5) \
				or control.call(&"_has_point", control.get_global_transform_with_canvas().affine_inverse() * Vector2.ZERO):
			_fail("Missing CX hit, playback or exclusive draw ownership for " + model + " " + str(native))
			return false
		hits.append(model)
	var with_level: bool = player.canLevelUp and OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") == "1"
	var active: BaseButton = card.get_node("Box/Level") if with_level else button
	if hits.size() != 8 or native.issued < 4 + 2 * hits.size() \
			or not active.call(&"_has_point", active.size * 0.5) \
			or native.buttons.has("ctl_btn_pb_lvlup") != card.get_node("Box/Level").is_visible_in_tree():
		_fail("Missing native player controls " + str(native))
		return false
	var disclosed: Dictionary = ui.text.objects.get(world.controlled_id, {})
	if party.rows.is_empty() or not preload("res://systems/native_data/overhead_speech_anchor.gd").matches_witness(disclosed, player.get("identity", [])) \
			or party.rows[0].identity != player.identity:
		_fail("Player party controls survived a change of character or disclosure")
		return false
	visit.partyInput = {"owner":player.id, "identity":player.identity, "view":party.view_id, "x":panel.position.x, "y":panel.position.y,
		"hits":hits, "painterAbsent":painter_absent,
		"width":panel.size.x, "height":panel.size.y, "scale":after.guiScale,
		"portrait":true, "health":true, "native":native, "godotPlayerArt":false, "portraitInput":not with_level, "levelInput":with_level}
	visit.hudCheck = "party tooltip"
	_advance("party tooltip", 65)
	issue = await PartyTipCheck.run(self, visit)
	if issue.is_empty() and not session.closing and is_processing():
		visit.hudCheck = "inventory"
		issue = await preload("res://tools/alloy/hud_tooltip_check.gd").run_inventory(self, world, visit)
	if issue.is_empty() and visit.has("dmPrompt") and not session.closing and is_processing():
		visit.hudCheck = "DM command notice"
		issue = await preload("res://tools/alloy/dm_popup_check.gd").new().command_notice(self, world, visit)
	if session.closing or not is_processing(): return false
	if not issue.is_empty():
		_fail(issue)
		return false
	visit.erase("hudCheck")
	return true

# DensePerf has one light per slot. A fading light still binds its old map
# while the new selection fills the entire requested budget.
static func _point_shadows_at_budget(state: Dictionary, requested: int) -> bool:
	var point: Dictionary = state.shadows
	return not point.warming and int(point.requested) == requested and int(point.currentBound) == requested \
		and int(point.departing) >= 0 and int(point.departing) <= int(point.fadeReserve) \
		and int(point.boundMaps) == requested + int(point.departing) and int(state.shadowLights) == int(point.boundMaps)

func _mouse_target_denial(generation: int, view: int, serial: int, kind: int) -> Variant:
	if session._alloy_renderer.area_clock_version == 18:
		return ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_activate",
				generation, view, serial, 0x7f000000, 0, -1, PackedInt32Array([kind, 17]))
	return ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_activate",
			generation, view, serial, 0x7f000000, PackedInt32Array([kind]))

func _mouse_target_owners(current: Dictionary) -> String:
	var cx = session.gameplay_ui.alloy_interact
	var first: Dictionary = result.visits[0].interact
	var travel: Dictionary = result.visits[0].travel.interact
	var live: Dictionary = current.interact
	if cx == null or int(live.view) != cx.view or int(live.generation) != cx.generation:
		return "No live CX mouse target owner"
	for snapshot in [first, travel, live]:
		if not snapshot.aimReady or not snapshot.targetFireReady:
			return "CX target service was absent on a world admission"
	for snapshot in [first, travel]:
		if int(snapshot.view) == cx.view: return "Retired target owner reused across worlds"
		var denied: Variant = _mouse_target_denial(int(snapshot.generation), int(snapshot.view), 1, 5)
		if not denied is String or denied.is_empty(): return "Retired mouse target owner accepted an action"
	for bad in [[cx.generation, int(live.targetSerial), 5], [cx.generation, int(live.targetSerial) + 1, -1],
			[cx.generation - 1, int(live.targetSerial) + 1, 5]]:
		var denied: Variant = _mouse_target_denial(bad[0], cx.view, bad[1], bad[2])
		if not denied is String or denied.is_empty(): return "Invalid mouse target admission accepted"
	current.mouseTargetRefusals = 5
	return ""

func _interact_admission(current: Dictionary) -> String:
	if result.endpoint != "127.0.0.1:5135": return "Interact trial requires isolated DensePerf"
	var ui = session.gameplay_ui
	var input = session.world_input
	var cx = ui.alloy_interact
	var before: Variant = current.get("interact")
	if cx == null or not before is Dictionary or before.generation != current.generation \
			or before.player != session.world.controlled_id or not before.enabled \
			or before.cycle == (OS.get_environment("NWNANALOG_ALLOY_INTERACT_DUPLICATE") == "1") \
			or before.keys[1] != "F7" or before.keys[6] != "F9" or "nearby_options" in session.render_settings \
			or "_nearby" in input or "_nearby_context_query" in input or "nearby_shortcut_claims" in ui.key_bindings:
		return "Missing exclusive CX Interact admission " + str(before)
	if not result.visits.is_empty() and not is_same(result.visits[0], current):
		var old: Dictionary = result.visits[0].interact
		if int(old.view) == cx.view: return "CX retained the old player input source"
		if OS.get_environment("NWNANALOG_ALLOY_MOUSE_INPUT_CHECK") == "1":
			var refusal: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_walk", int(old.generation), int(old.view))
			if not refusal is String or refusal.is_empty(): return "CX accepted a retired mouse owner"
			refusal = ClassDB.class_call_static(&"NwnAlloy", &"cx_mouse_window", int(current.generation), cx.view, PackedInt32Array([5]))
			if not refusal is String or refusal.is_empty(): return "CX accepted a truncated mouse input"
			if not cx.pointer_walk_allowed(): return "CX incorrectly blocked a normal ground walk"
			if cx.hide_pick(session.world.controlled_id): return "CX suppressed the player outside action mode"
			var rows: Array = cx._source.mouse_area()
			var player := false
			for row in rows:
				if row.size() == 5 and row[0] == session.world.controlled_id and row[1] == 5:
					player = row[4] == session.world.motion.objects[session.world.controlled_id].render
			if not player: return "The CX aim area lost the current physical player"
		var denied: Variant = ClassDB.class_call_static(&"NwnAlloy", &"cx_interact_key",
				int(old.generation), int(old.view), KEY_F7, 1, 0, 1, 1, 0, 0)
		if not denied is String or denied.is_empty(): return "Retired CX interaction owner accepted input"
		if int(old.generation) != cx.generation:
			denied = ClassDB.class_call_static(&"NwnAlloy", &"cx_interact_key", int(old.generation), cx.view, KEY_F7, 1, 0, 1, 1, 0, 0)
			if not denied is String or denied.is_empty(): return "Stale CX interaction generation accepted input"
	# At spawn the transition is well outside the two metre rule. The real key
	# must reach CX exactly once, and neither the old resolver nor a walk.
	var points := int(session.report.get("pointer_commands", 0))
	preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_F7)
	var after: Dictionary = session._alloy_renderer.stats().interact
	if after.picks != before.picks + 1 or after.things < 2 or after.walks != before.walks or after.actions != before.actions \
			or after.feedback != before.feedback + 1 or after.lastFeedback != "No way out within reach." \
			or not after.bound or int(session.report.get("pointer_commands", 0)) != points:
		return "CX Interact refused a live key or missed its feedback " + str(after) + " " + cx._failure + " " + str({
			"focus":session.root.has_focus(), "active":cx._active, "current":cx._current(), "chat":ui.chat.active(),
			"chatFocus":ui.chat._focused, "typing":ui.chat.keyboard, "free":session.enhancement_world_input_allowed(),
			"blocked":ui.key_bindings.blocked(), "input":input.can_process(),
			"modal":ui.modal_order.has_live_top(), "hud":ui.presentation_admitted, "spells":ui.desktop.alloy_spells.keyboard,
			"owner":str(session.root.gui_get_focus_owner())})
	if before.keys[4] == "W":
		preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_W)
		var priority: Dictionary = session._alloy_renderer.stats().interact
		if priority.picks != after.picks + 1 or priority.feedback != after.feedback + 1 \
				or priority.lastFeedback != "No door to open." or priority.actions != after.actions \
				or session.keyboard.physical_held.has(KEY_W):
			return "Movement binding took the assigned CX key " + str(priority)
		current.interactPriority = priority
	current.interactAdmission = after
	return ""

# Only the isolated HUD display trial watches the real map request. A later
# stock view owns DbGui.LastIssued, even when the party is still present.
func _window_map_request(message: Dictionary, trace: Dictionary) -> void:
	if message.get("kind") not in ["map-open", "map-close"] or trace.requests.size() >= 8: return
	var callers := []
	for frame in get_stack().slice(1, 9):
		callers.append("%s:%d %s" % [str(frame.source).get_file(), frame.line, frame.function])
	trace.requests.append({"stage":step, "kind":message.kind, "callers":callers})

# Opt-in, before all measurements. Use the live client window without
# changing saved settings or the desktop's physical display mode.
func _check_window_changes(visit: Dictionary) -> bool:
	if not result.has("hudFocus") or OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") != "1":
		return await _run_window_changes(visit)
	var panel = session.gameplay_ui.desktop.area_map
	if not is_instance_valid(panel):
		_fail("Private HUD has no area map before display changes")
		return false
	visit.windowMap = {"visibleAtStart":panel.visible, "wantedAtStart":panel.wanted, "requests":[]}
	var observer := _window_map_request.bind(visit.windowMap)
	panel.request.connect(observer)
	# The window can lose and regain focus between two process-frame polls.
	var window: Window = session.root
	var on_exit := func() -> void:
		if step in ["window minimize", "window restore"] and not visit.windowFocus.lost:
			visit.windowFocus.lost = true
			visit.windowFocus.releaseStage = step.trim_prefix("window ")
			visit.windowFocus.releaseSignal = true
	window.focus_exited.connect(on_exit)
	var passed := await _run_window_changes(visit)
	if is_instance_valid(window) and window.focus_exited.is_connected(on_exit):
		window.focus_exited.disconnect(on_exit)
	if is_instance_valid(panel) and panel.request.is_connected(observer): panel.request.disconnect(observer)
	if not passed: return false
	# This trial deliberately opens the map later, after Examine. Even a brief
	# open and close during display changes must not count as a clean restore.
	if visit.windowMap.visibleAtStart or visit.windowMap.wantedAtStart or not visit.windowMap.requests.is_empty():
		_fail("Unexpected map during display changes " + str(visit.windowMap))
		return false
	return true

# The stock strip has its own scene and camera. The custom service instead
# keeps the grouped view and its slots, even if focus loss ends a grab.
func _window_quickbar(state: Dictionary, hidden: bool) -> Dictionary:
	var desk = session.gameplay_ui.desktop
	var skin = desk.quickbar_frame
	var bar = desk.quickbar
	if not preload("res://tools/alloy/quickbar_check.gd").input_only(bar, skin): return {}
	if skin.alloy_view != bar.quickbar_id or skin.alloy_owner != desk.actor_id or skin.alloy_generation != desk.generation: return {}
	if hidden:
		if bar.visible or bar.shortcut_input_admitted or skin.alloy_pick.is_valid(): return {}
	elif not bar.is_visible_in_tree() or not bar.shortcut_input_admitted or not skin.admission_ready(): return {}
	var stock: Variant = state.get("quickbar")
	var custom: Variant = state.get("cxBar")
	if stock is Dictionary and custom == null and skin.cx_bar == null and stock.owner == desk.actor_id \
			and stock.view == bar.quickbar_id and stock.scene and stock.camera:
		return {"slotView":stock.view, "scene":stock.scene, "camera":stock.camera}
	if custom is Dictionary and stock == null and skin.cx_bar != null and custom.owner == desk.actor_id \
			and custom.view == bar.quickbar_id:
		if hidden and (custom.moving or custom.dragging or custom.binding or custom.pointer.Focused): return {}
		return {"slotView":custom.view, "group":skin.cx_bar.get_instance_id()}
	return {}

func _run_window_changes(visit: Dictionary) -> bool:
	var window: Window = session.root
	var world = session.world
	var renderer = session._alloy_renderer
	var original := window.current_screen
	# The private HUD trial sends keys without the click that normally restores
	# focus. Only renew focus that this trial already held before minimizing.
	var focus_after_restore := result.has("hudFocus")
	if focus_after_restore:
		if not window.has_focus() or not session.gameplay_ui.chat._focused:
			_fail("Private HUD needs its initial keyboard focus before display changes")
			return false
		visit.windowFocus = {"lost": false, "inputReleased": false, "requested": false, "restored": false}
	var pos := window.position
	var size := window.size
	var other := original
	for screen in DisplayServer.get_screen_count():
		if screen == original or screen == DisplayServer.get_primary_screen(): continue
		var usable := DisplayServer.screen_get_usable_rect(screen)
		if usable.size.x >= size.x + 32 and usable.size.y >= size.y + 80:
			other = screen
			break
	if window.mode != Window.MODE_WINDOWED:
		_fail("Start the window transition check in windowed mode")
		return false
	visit.windowStart = {"screen":original, "x":pos.x, "y":pos.y, "width":size.x, "height":size.y}
	visit.windowChanges = []
	var issue := ""
	for stage: String in ["move", "maximize", "fullscreen", "minimize", "restore"]:
		_advance("window " + stage, 20)
		var screen := original if stage == "restore" else other
		var mode := Window.MODE_WINDOWED
		match stage:
			"move":
				var room := DisplayServer.screen_get_usable_rect(other)
				window.position = room.get_center() - size / 2
				if other == original and window.position == pos:
					window.position.x += 16
			"maximize":
				mode = Window.MODE_MAXIMIZED
				window.mode = mode
			"fullscreen":
				mode = Window.MODE_FULLSCREEN
				window.mode = mode
			"minimize":
				mode = Window.MODE_MINIMIZED
				window.mode = mode
			"restore":
				window.mode = mode
				window.size = size
				window.position = pos
		var before: Dictionary = renderer.stats()
		var start: int = before.presents
		var stable := 0
		var last := start
		for i in 240:
			await get_tree().process_frame
			if session.closing or not is_processing(): return false
			if not _same_visit(world, visit) or renderer != session._alloy_renderer:
				issue = "Area or renderer changed during " + stage
				break
			var state: Dictionary = renderer.stats()
			if state.faults or state.skipped or state.generation != visit.generation or state.frames != state.presents:
				issue = "Lost an Alloy frame during " + stage
				break
			# Windows may retain activation on minimize. Record the OS edge
			# separately from the input state actually delivered to CX.
			if focus_after_restore and stage in ["minimize", "restore"] and not visit.windowFocus.lost and not window.has_focus():
				visit.windowFocus.lost = true
				visit.windowFocus.releaseStage = stage
			if stage == "minimize":
				if window.mode != mode or state.surfaceVisible or window.transparent_bg:
					stable = 0
					continue
				if state.presents != start:
					issue = "Presented with a minimized client"
					break
				stable += 1
				if stable >= 6:
					if focus_after_restore:
						var hidden_chat = session.gameplay_ui.chat
						visit.windowFocus.hiddenWindow = window.has_focus()
						visit.windowFocus.hiddenChat = hidden_chat._focused
						visit.windowFocus.inputReleased = not hidden_chat._focused and not hidden_chat.keyboard
						if not visit.windowFocus.inputReleased:
							if i == 239:
								issue = "CX chat retained focus while minimized " + str(visit.windowFocus)
							continue
					var retained: Variant = state.get("partyPanel")
					var before_hide: Dictionary = visit.windowChanges.back()
					if not retained is Dictionary or retained.owner != world.controlled_id \
							or retained.scene != before_hide.partyScene or retained.camera != before_hide.partyCamera \
							or retained.tooltip != null:
						issue = "Minimize lost the current party scene or retained its tooltip"
						break
					var hidden_bar := _window_quickbar(state, true)
					if hidden_bar.is_empty() or hidden_bar != before_hide.quickbarOwner:
						issue = "Minimize lost the current quickbar or kept its input active"
						break
					var hidden_map := MapCheck._button(session.gameplay_ui.desktop.party)
					if not hidden_map or hidden_map.call(&"_has_point", hidden_map.size * 0.5):
						issue = "Minimized Map control was removed or still accepted a hit"
						break
					visit.windowChanges.append({"stage":stage, "presents":0, "stable":stable, "visible":false,
						"partyScene":retained.scene, "partyCamera":retained.camera, "mapHit":false, "quickbarOwner":hidden_bar})
					break
				continue
			if not state.surfaceAligned or not state.surfaceVisible or not window.transparent_bg \
					or window.current_screen != screen or window.mode != mode \
					or not Presenter.window_sizes_match(state, window.size) \
					or not _point_shadows_at_budget(state, session.native_point_shadow_limit()) \
					or (stage == "fullscreen" and window.size != DisplayServer.screen_get_size(screen)) \
					or (stage == "move" and window.position == pos) or (stage == "maximize" and window.size == size) \
					or (stage == "restore" and (window.size != size or window.position != pos)):
				stable = 0
				continue
			if stage == "restore" and focus_after_restore:
				var chat = session.gameplay_ui.chat
				if state.presents <= start or not visit.windowFocus.inputReleased: continue
				visit.windowFocus.window = window.has_focus()
				visit.windowFocus.chat = chat.active() and chat._focused
				if not visit.windowFocus.window and not visit.windowFocus.requested:
					visit.windowFocus.requested = true
					window.grab_focus()
				visit.windowFocus.restored = visit.windowFocus.window and visit.windowFocus.chat
				if not visit.windowFocus.restored:
					stable = 0
					continue
			if state.presents == last: continue
			last = int(state.presents)
			stable += 1
			if stable >= 24:
				var hud: Variant = state.get("partyPanel")
				var bar: Variant = state.get("quickbar")
				var custom: Variant = state.get("cxBar")
				var cx_ok: bool = custom is Dictionary and custom.visible and custom.active and custom.owner == world.controlled_id \
						and custom.cmds > 0 and custom.types.get("Skin",0) > 0 and custom.types.get("Icon",0) > 0
				var stock_ok: bool = bar is Dictionary and bar.owner == world.controlled_id and bar.presents >= stable
				var compass: Variant = state.get("compass")
				var issued_ok := false
				var party_start: int = before.partyPanel.presents if before.get("partyPanel") is Dictionary else 0
				if hud is Dictionary and hud.presents >= party_start + stable and hud.scene and hud.camera \
						and hud.portrait == visit.partyPanel.portrait:
					if visit.get("compass") is Dictionary:
						var right := roundi(window.get_visible_rect().size.x)
						var requests: int = before.compass.requests if before.get("compass") is Dictionary else 0
						issued_ok = preload("res://tools/alloy/quickbar_check.gd").compass_submitted(state, world.controlled_id, right) \
								and compass.requests >= requests + stable
					elif compass == null:
						issued_ok = (stock_ok and bar.issued != null and bar.issued >= 12 and hud.issued == null) \
								or (cx_ok and hud.issued != null and hud.issued >= 4)
				if stock_ok == cx_ok or not issued_ok or not hud.capture or hud.owner != world.controlled_id \
						or Rect2i(hud.x, hud.y, hud.width, hud.height) != Rect2i(PartyLayout.panel_rect(window.get_visible_rect())):
					var reported := []
					for key in ["actionQueue", "effectBar", "characterSheet", "journal", "players",
							"compass", "mapPanel", "mapNote", "store", "barter", "invitation", "examine",
							"dmCreator", "dmChooser", "editPopup", "conversation", "levelPanel", "levelNotice"]:
						if state.get(key) != null: reported.append(key)
					var map = session.gameplay_ui.desktop.area_map
					visit.windowHudFailure = {"stage": stage, "otherPanels": reported,
						"mapVisible": is_instance_valid(map) and map.visible,
						"mapWanted": is_instance_valid(map) and map.wanted,
						"stockBar": stock_ok, "customBar": cx_ok, "focus": window.has_focus(),
						"compass": compass, "partyStart": party_start,
						"panel": hud, "expectedRect": str(PartyLayout.panel_rect(window.get_visible_rect()))}
					issue = "Could not verify the native HUD during " + stage + " " + str(visit.windowHudFailure)
					break
				if stage == "restore" and (hud.scene != visit.windowChanges.back().partyScene \
						or hud.camera != visit.windowChanges.back().partyCamera):
					issue = "Restore replaced the retained party scene or camera"
					break
				var live_bar := _window_quickbar(state, false)
				if live_bar.is_empty() or (stage == "restore" and live_bar != visit.windowChanges.back().quickbarOwner):
					issue = "Display change lost the quickbar owner or its presented controls"
					break
				var map_button := MapCheck._button(session.gameplay_ui.desktop.party)
				if not map_button or not map_button.call(&"_has_point", map_button.size * 0.5):
					issue = "Missing CX Map hit during " + stage
					break
				_capture_client(visit, stage)
				visit.windowChanges.append({"stage":stage, "screen":window.current_screen, "width":state.width, "height":state.height,
					"partyScene":hud.scene, "partyCamera":hud.camera, "mapHit":map_button.get("model_name"),
					"partyPresents":hud.presents - party_start, "partyDraws":hud.issued,
					"compassDraws":compass.issued if compass is Dictionary else null,
					"quickbarOwner":live_bar, "quickbarScene":bar.scene if stock_ok else null,
					"quickbarDraws":bar.issued if stock_ok else null, "cxCommands":custom.cmds if cx_ok else null,
					"x":window.position.x, "y":window.position.y, "aligned":state.surfaceAligned, "visible":state.surfaceVisible,
					"presents":last-start, "stable":stable, "shadows":state.shadows.currentBound, "faults":state.faults,
					"requested":state.shadows.requested, "departing":state.shadows.departing, "boundMaps":state.shadows.boundMaps,
					"framesAtBudget":state.shadows.framesAtBudget, "framesWithDepartures":state.shadows.framesWithDepartures})
				break
		if not issue.is_empty(): break
		if stable < (6 if stage == "minimize" else 24):
			issue = "No stable Alloy presentation after %s at %s on display %d" % [stage, window.size, window.current_screen]
			if stage == "restore" and focus_after_restore and not visit.windowFocus.restored:
				issue = "Private HUD focus did not return after restore " + str(visit.windowFocus)
			break
	if not issue.is_empty():
		window.mode = Window.MODE_WINDOWED
		window.size = size
		window.position = pos
		_fail(issue)
		return false
	return true

# Exercise the real options panel on the isolated server. Cancel restores the
# previous preference without writing to the user's settings file.
func _check_water_changes(visit: Dictionary) -> bool:
	var renderer = session._alloy_renderer
	var world = session.world
	var original: bool = session.render_settings.stock_shiny_water
	var panel = session.stock_options
	_advance("shiny water settings", 15)
	session.open_render_settings()
	var issue := await Config.find(session, panel, "stock_shiny_water")
	visit.waterChanges = []
	var settings_view: int = panel.view
	if issue.is_empty() and (session.render_settings.stock_shiny_water != original \
			or "water_wave_quality" in session.render_settings or "water_reflection_quality" in session.render_settings \
			or session.render_settings.stock_edit_originals.is_empty()):
		issue = "Expected native Shiny Water and no editable Godot water quality controls"
	for enabled: bool in [not original, original]:
		if not issue.is_empty(): break
		if session.closing or not _same_visit(world, visit) or renderer != session._alloy_renderer \
				or panel.view != settings_view or panel != session.stock_options:
			issue = "Area or native Game Options changed before the water setting click"
			break
		issue = await Config.click(session, panel, "@cancel" if enabled == original else "stock_shiny_water")
		if not issue.is_empty(): break
		var start: int = renderer.stats().presents
		for i in 90:
			await get_tree().process_frame
			if session.closing or not _same_visit(world, visit) or renderer != session._alloy_renderer:
				issue = "Area changed during water settings check"
				break
			var state: Dictionary = renderer.stats()
			if state.presents < start + 3: continue
			var noise: Dictionary = state.waterNoise
			if (session._alloy_renderer.area_clock_version == 18 and not noise.shinyBound) \
					or noise.shiny != enabled or session.render_settings.stock_shiny_water != enabled \
					or noise.id != visit.waterNoise.id or not noise.resident or noise.failed \
					or "_stock_water_factory" in session or "_stock_water_installed_profile" in session:
				issue = "Live water setting or ownership changed unexpectedly " + str(noise)
			else:
				visit.waterChanges.append(noise)
			break
	if not issue.is_empty() and is_instance_valid(panel) and panel.visible and panel.view == settings_view:
		panel.request_cancel()
	if session.closing or not is_processing(): return false
	if issue.is_empty() and (visit.waterChanges.size() != 2 or panel.visible or panel.view != 0 \
			or not session.render_settings.stock_edit_originals.is_empty()):
		issue = "Shiny Water toggle and Cancel did not both reach the live area"
	if not issue.is_empty():
		_fail(issue)
		return false
	return true

# Exercise only the session's in-memory options, after all timed phases.
# Keep saved preferences and the timed workload unchanged.
func _check_grass_changes(visit: Dictionary) -> bool:
	var renderer = session._alloy_renderer
	var world = session.world
	var before: Dictionary = renderer.stats().grass
	var mode: int = before.mode
	var scale: float = before.scale
	_advance("grass settings", 15)
	visit.grassChanges = []
	var issue := ""
	for pair: Array in [[1, 1.0], [2, 0.5], [0, 0.5], [mode, scale]]:
		issue = ClassDB.class_call_static(&"NwnAlloy", &"grass_options", world.generation,
			pair[0], 900.0, 225.0, pair[1], before.wind, int(before.parting))
		if not issue.is_empty(): break
		var start: int = renderer.stats().presents
		var passed := false
		for i in 90:
			await get_tree().process_frame
			if session.closing or not _same_visit(world, visit) or renderer != session._alloy_renderer:
				issue = "Area changed during grass settings check"
				break
			var state: Dictionary = renderer.stats()
			if state.presents < start + 5: continue
			var g: Dictionary = state.grass
			if g.mode != pair[0] or not is_equal_approx(g.scale, pair[1]): continue
			if g.mode == 0:
				if g.active or g.patches or g.ground or g.casters or g.cascadeMask or g.sampledMask: continue
			else:
				if not g.active or g.patches <= 0 or not g.casters or not g.castLive or (int(g.cascadeMask) & int(g.sampledMask)) == 0: continue
				if g.mode == 1 and (g.procedural or g.cards <= 0 or g.near + g.far != 0): continue
				if g.mode == 2 and (not g.procedural or g.near <= 0 or g.kinds != 15 or not g.ground): continue
			visit.grassChanges.append(g)
			passed = true
			break
		if not passed:
			if issue.is_empty(): issue = "No valid grass frame after mode %s at density %s" % pair
			break
	if not issue.is_empty() and not session.closing and _same_visit(world, visit):
		var restore: String = ClassDB.class_call_static(&"NwnAlloy", &"grass_options", world.generation,
			mode, 900.0, 225.0, scale, before.wind, int(before.parting))
		if not restore.is_empty(): issue += " / restore " + restore
	if session.closing or not is_processing(): return false
	if not issue.is_empty():
		_fail(issue)
		return false
	return true

# The picking camera and DbCamera are independent consumers of the backend.
# Cross-check the entire orientation, including roll, at the same present.
static func _camera_matches(frame: Dictionary, view: Transform3D, fov: float) -> bool:
	var eye := Vector3(frame.eyeX, frame.eyeZ, -frame.eyeY)
	var q := Quaternion(frame.rotX, frame.rotY, frame.rotZ, frame.rotW)
	if not q.is_finite() or not q.is_normalized(): return false
	var axes := Basis(Quaternion(Vector3.RIGHT, -PI / 2) * q)
	return eye.distance_to(view.origin) < 0.001 and is_equal_approx(fov, float(frame.verticalFov)) \
		and axes.x.distance_to(view.basis.x) < 0.0001 and axes.y.distance_to(view.basis.y) < 0.0001 \
		and axes.z.distance_to(view.basis.z) < 0.0001

func _native_lighting_only(focus, clock: Node) -> bool:
	if not is_instance_valid(focus) or not is_instance_valid(clock): return false
	return (not focus.has_method("enable_history") and not focus.has_method("disable_history")
			and not focus.has_method("history_frame") and not focus.has_method("set_blind_lights")
			and not focus.has_method("only_light_owner") and not focus.has_method("set_stock_full_light_sink")
			and not focus.has_method("set_stock_legacy_water_sink") and "blind_light_owner" not in focus
			and "history" not in focus and "history_result" not in focus and "history_environment" not in focus
			and not clock.is_class("WorldEnvironment") and "sky" not in clock and "sunlight" not in clock
			and not clock.has_method("apply_native_area_light") and not clock.has_method("stock_full_light_area_inputs")
			and not clock.has_method("stock_legacy_water_area_inputs")
			and not focus.has_method("input_registry_snapshot") and "_input_registry" not in focus)

func _fog_matches(frame: Dictionary) -> bool:
	var env = session.environment
	if not is_instance_valid(env) or env.range_state.is_empty() or env.sample.is_empty(): return false
	var limits: Dictionary = env.range_state
	var rgb: Array = env.sample.fog
	var colour := Vector3.ZERO if frame.blind else Vector3(rgb[0], rgb[1], rgb[2])
	return frame.fog and frame.followsPlayer and frame.fogAmount == env.sample.amount \
			and is_equal_approx(frame.fogStart, limits.start) and is_equal_approx(frame.fogEnd, limits.end) \
			and Vector3(frame.fogR, frame.fogG, frame.fogB).is_equal_approx(colour) \
			and is_equal_approx(frame.near, limits.near) and frame.far >= limits.far - 0.0001

# Probe through the same HUD and collision tests as a pointer click. Sample
# once near the ground and once on the upper body after the same NPC moves.
# This runs outside the four timing windows and sends no player commands.
func _pick_actor(world, renderer) -> Dictionary:
	var registry = session.registry
	var camera: Camera3D = session.camera
	var viewport: Rect2 = session.root.get_visible_rect()
	for id: int in registry.eligible_ids():
		if id == world.controlled_id or not renderer.has_actor(id) \
				or not world.motion.objects.get(id, {}).get("active", false):
			continue
		var actor: Node3D = world.instances.get(id)
		if not is_instance_valid(actor) or registry.native_owners.get(id) != actor \
				or not registry.target_reveal_admitted(id, actor):
			continue
		var origin := actor.global_position
		var owner := actor.get_instance_id()
		var prior: Dictionary = _leg_hits.get(id, {})
		var upper: bool = prior.get("owner", 0) == owner
		if upper and origin.distance_to(prior.origin) < 0.1: continue
		var center := origin + Vector3.UP * (1.12 if upper else 0.29)
		for dx in [0.0, -0.13, 0.13, -0.24, 0.24]:
			var pixel := preload("res://systems/native_data/gui_projection.gd").world_point(camera,center + camera.global_basis.x * float(dx),true)
			if not pixel.is_finite(): continue
			if not viewport.has_point(pixel) or session.world_input._pointer_surface_blocked(pixel): continue
			var hit: Dictionary = registry.pick(camera, pixel)
			if hit.get("id", -1) != id: continue
			var height: float = hit.position.y - origin.y
			if upper:
				if height >= 0.8 and height <= 1.65:
					return {"id": id, "pixel": pixel, "leg": prior.height, "torso": height,
						"distance": origin.distance_to(prior.origin), "same_owner": true}
			elif height >= 0.0 and height <= 0.55:
				_leg_hits[id] = {"owner": owner, "origin": origin, "height": height}
				break
	return {}

# Use a ground-targeted spell already on the installed wizard's quickbar.
# Reject every self-cast mask before entering targeting. No click or cast.
func _start_preview(desktop) -> bool:
	if not desktop.target.is_empty(): return false
	for binding: Dictionary in desktop.quick_bindings:
		if int(binding.get("type", 0)) not in [2, 44]: continue
		var spell: Dictionary = desktop.cast_target_spell(binding)
		var mask := Rules.number(Rules.cell(spell, "TargetType"), 0) & 65535
		if (mask & 4) == 0 or mask in [1, 5, 9]: continue
		var spell_id: int = desktop.cast_target_spell_id(binding)
		var descriptor := Descriptor.for_spell(spell_id, spell, desktop.rules.text.tables.get("ranges", {}))
		if int(descriptor.get("shape", 0)) <= 0: continue
		desktop.begin_target(binding)
		return Target.has_activation(desktop.get_instance_id()) and desktop.target_preview_scope_current() \
			and desktop.target_cursor(-1, true).get("valid", false)
	return false

func _aim_preview(desktop) -> bool:
	var camera: Camera3D = session.camera
	var rect: Rect2 = session.root.get_visible_rect()
	for dy in [0.4, 0.35, 0.3]:
		for dx in [0.46, 0.54, 0.42, 0.58, 0.38, 0.62]:
			var point := rect.size * Vector2(dx, dy)
			if session.world_input._pointer_surface_blocked(point): continue
			var hit: Dictionary = session.registry.pick(camera, point)
			if hit.is_empty() or int(hit.get("id", -1)) != -1: continue
			var scene: Vector3 = hit.position
			var ground := Vector3(scene.x, -scene.z, scene.y)
			if not ground.is_finite() or (_preview_point.is_finite() and ground.distance_to(_preview_point) < 0.25): continue
			_preview_point = ground
			Target.set_hover(2, _preview_point, desktop.get_instance_id())
			return true
	return false

func _preview_owner(draw: Dictionary) -> bool:
	return draw.generation == session.epoch and draw.worldScene == result.visits[0].worldScene \
		and draw.worldCamera == result.visits[0].worldCamera and draw.worldCamera > 0 and draw.worldScene > 0 \
		and draw.targetPreview.camera == draw.worldCamera and draw.targetPreview.scene == draw.worldScene

# The installed wizard's ring supplies VFX_DUR_LIGHT_WHITE_15 (175), whose
# duration program 302 adds a local light alongside the 48 braziers.
static func _dense_lights(current: Dictionary) -> bool:
	var owners: Variant = current.get("localOwners")
	return current.placeableLights == 48 and current.localLights == 49 and owners is Dictionary \
		and owners.placed == 48 and owners.invalid == 0 and owners.player.size() == 1 \
		and owners.player[0].program == 302 and owners.player[0].model == "fx_light_clr"

func _entry_state(world, renderer, current: Dictionary) -> void:
	var state := {"generation": session.epoch, "player": world.controlled_id,
		"admitted": renderer.has_actor(int(world.controlled_id)), "published": renderer.actor_count(),
		"actors": current.actors, "playing": current.playingActors, "parts": current.actorParts,
		"controlled": current.controlled.id if current.controlled is Dictionary else null,
		"props": current.props, "placed": current.placeableLights, "local": current.localLights,
		"owners": current.localOwners,
		"visible": current.surfaceVisible, "aligned": current.surfaceAligned}
	if result.get("entry_wait", {}) != state:
		result.entry_wait = state
		_record()

# Observe real lobby facts and the matching CX flush, without holding a
# connection for an extra frame or inferring completion from a cache hit.
func _observe_transfer() -> void:
	if session.closing or not is_processing() or step != "character chooser": return
	var lobby = session.character_lobby
	var phase: String = lobby.state.get("phase","")
	var unavailable := phase == "resources-unavailable"
	if phase != "resources" and not unavailable: return
	var status = lobby.connect_status
	if lobby.get_class() != "Node" or not lobby.find_children("*", "Control", true, false).is_empty():
		_fail("Godot still owns resource transfer")
		return
	if not status.is_visible_in_tree(): return
	if status.scope != [lobby.connection, phase, -1] or lobby.connection != session.session_connection:
		_fail("Stale CX transfer owner")
		return
	var frame: Dictionary = session._alloy_renderer.stats()
	var panel = frame.preBrowser
	if panel == null or panel.role != 12 or panel.view != status.view or panel.pending != status.pending \
			or not frame.surfaceAligned or not frame.surfaceVisible or frame.faults or frame.inModule or frame.mainGate:
		_fail("No CX transfer dialog for admitted connection")
		return
	if panel.issued <= 0 or panel.controls.size() != 2 or not panel.controls.all(func(c): return c.drawn and c.visible): return
	var data: Variant = null if unavailable else lobby.state.get("resourceProgress")
	var counted: bool = data is Dictionary and data.phase == "server-content" and data.total > 0
	var progress = panel.progress
	# The lobby can publish another receipt after the native submission but
	# before post_draw. Compare only the counts consumed by status.sync().
	if status._update_message:
		result.transferAwaitingSync = {"next":data.completed if counted else null, "issued":progress}
		return
	if counted:
		if progress == null or not progress.active or progress.commands <= 0 or progress.layers <= 0 or progress.queued \
				or progress.completed != data.completed or progress.total != data.total:
			_fail("Invalid CX transfer submission " + str(progress))
			return
	elif progress != null:
		_fail("Numeric resource progress without a total")
		return
	var hit: int = status.pick(status.bounds("cancelbutton").get_center())
	if hit != (-1 if status.pending else 1):
		_fail("CX Cancel does not match the lobby")
		return
	var kind: String = "failed" if unavailable else "checking" if data == null else "manifest" if data.phase == "server-manifest" else "download" if data.downloadedBytes > 0 else "cache"
	var receipts: Dictionary = result.transfer
	var key := str(lobby.connection) + "-" + kind
	if receipts.has(key) and receipts[key].pick == hit and (not counted or receipts[key].completed == data.completed): return
	receipts[key] = {"view":status.view,"connection":lobby.connection,"kind":kind,"pick":hit,
		"completed":data.completed if counted else 0,"total":data.total if counted else 0,
		"bytes":data.downloadedBytes if counted else 0,"progress":progress,"retired":false}

	if not result.has("transferRecovery") or hit != 1: return
	var prior: int = result.transferRecovery.size()
	if prior == 0 and kind == "manifest" or prior == 1 and unavailable:
		if unavailable and (status._message.is_empty() or status._message != lobby.state.get("error")):
			_fail("The failed resource attempt lost its error")
			return
		var view: int = status.view
		var connection: int = lobby.connection
		if not cancel_connect(session, unavailable):
			_fail("CX failed to cancel the " + kind + " transfer")
			return
		result.transferRecovery.append({"connection":connection,"view":view,"kind":kind,
				"method":"escape" if unavailable else "button","outsideIgnored":true})
		_advance("cancelled transfer")

func _retire_transfer(lobby, cancelled := false) -> bool:
	for entry in result.transfer.values():
		if entry.retired: continue
		if entry.connection + int(cancelled) != lobby.connection or lobby.connect_status.visible or lobby.connect_status.view > 0: return false
		var old: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_resource_progress", entry.view, 0, 1)
		if not old is String or not "Stale" in old: return false
		entry.retired = true
	return true

# Observe the ordinary join after CX presents. Never hold the network or
# chooser for an extra frame. Two explicit cancellations precede both joins.
func _observe_connect_status() -> void:
	if session.closing or not is_processing() or step != "character chooser": return
	var lobby = session.character_lobby
	var status = lobby.connect_status
	if not status.visible: return
	if status is Control or lobby.get_class() != "Node" or not lobby.find_children("*", "Control", true, false).is_empty():
		_fail("Godot wait controls active during SERVER_CONNECT")
		return
	# The provisional handoff before the lobby publishes the new connection
	# is not evidence for this admission. Resource downloads are separate.
	# A second SERVER_CONNECT can cover the wait for the chooser catalog.
	# Record even a short, unpresented admission for teardown, never cancel it.
	if lobby.selecting_character() and lobby.native_catalog == null:
		if status.view <= 0 or status.admitted_revision != status.revision: return
		var wait_state: Dictionary = session._alloy_renderer.stats()
		var wait_panel: Variant = wait_state.get("preBrowser")
		if _connect_sample.get("connection") != lobby.connection or lobby.connection != session.session_connection \
				or not status.is_current() or not wait_panel is Dictionary or wait_panel.role != 12 \
				or wait_panel.view != status.view or wait_panel.view <= _connect_sample.view \
				or wait_state.preBrowserRetired != _connect_sample.view:
			_fail("Chooser catalog wait did not replace the admitted connection status")
			return
		_connect_sample.waitingView = status.view
		return
	if lobby.state.get("phase") != "connecting" or not status.is_visible_in_tree(): return
	if status.scope[0] != lobby.connection or status.scope[1] != "connecting" \
			or lobby.connection != session.session_connection or lobby.connection == previous_connection:
		_fail("Stale connection status scope")
		return
	if _connect_sample.get("view") == status.view and _connect_sample.get("pending") == status.pending: return
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if state.mainGate or state.inModule or state.faults != 0 or not state.surfaceVisible or not state.surfaceAligned \
			or state.preMain != null or state.preNotice != null or not panel is Dictionary \
			or panel.view != status.view or panel.role != 12 or panel.model.to_lower() != "pnl_connectstat" \
			or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or panel.presents <= 0 \
			or panel.pending != status.pending or panel.controls.size() != 2:
		_fail("CX connection status was not the active browser panel")
		return
	if panel.issued <= 0: return
	var controls := []
	for i in 2:
		var row: Dictionary = panel.controls[i]
		if row.slot != [1, 3][i] or row.model.to_lower() != ["ctl_btn_pre_176", "editsvrstat"][i] \
				or row.button <= 0 or row.text <= 0 or row.parent != panel.panel:
			_fail("Unexpected CX connection status control")
			return
		if not row.visible or not row.drawn: return
		controls.append({"slot":row.slot, "button":row.button, "text":row.text, "model":row.model.to_lower(),
			"parent":row.parent, "visible":row.visible, "drawn":row.drawn})
	var box: Rect2 = status.bounds("cancelbutton")
	if not box.is_finite() or not box.has_area():
		_fail("No CX connection Cancel bounds")
		return
	var hit: int = status.pick(box.get_center())
	if hit != (-1 if panel.pending else 1):
		_fail("CX connection Cancel pick disagreed with the current admission")
		return
	_connect_sample = {"connection":lobby.connection, "view":panel.view, "role":panel.role,
		"model":panel.model.to_lower(), "scene":panel.scene, "camera":panel.camera, "panel":panel.panel,
		"presents":panel.presents, "issued":panel.issued, "controls":controls, "pending":panel.pending,
		"pick":hit, "legacyIdle":true}
	if not panel.pending and result.connectStatus.size() < 2:
		var escape: bool = result.connectStatus.size() == 1
		_connect_sample.cancel = "escape" if escape else "button"
		if not cancel_connect(session, escape):
			_fail("CX failed connection cancellation by " + _connect_sample.cancel)
			return
		_connect_sample.outsideIgnored = true
		_advance("cancelled join")

static func cancel_connect(session, escape: bool) -> bool:
	const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
	const Keyboard = preload("res://tools/alloy/chat_check.gd")
	var lobby = session.character_lobby
	var status = lobby.connect_status
	if not is_instance_valid(status) or not status.is_visible_in_tree() or status.pending \
			or not lobby.state.get("canCancelJoin", false) or session.session_connection != lobby.connection: return false
	var connection: int = lobby.connection
	var point: Vector2 = status.bounds("cancelbutton").get_center()
	var outside: Vector2 = status.bounds("messagebox").get_center()
	if status.pick(point) != 1 or status.pick(outside) == 1: return false
	Pointer._button(session.root, point, true)
	if status._held != 1 or status._pressed != 1: return false
	Pointer._button(session.root, outside, false)
	if status._held >= 0 or status._pressed >= 0 or not status.is_visible_in_tree() or session.cancelled_connection == connection: return false
	if escape:
		Keyboard._key(session.root, KEY_ESCAPE)
	elif not session.probe_browser_click(status, "cancelbutton", 1):
		return false
	return session.cancelled_connection == connection and not status.visible and not status.presented

func _finish_connect_status(lobby, renderer) -> bool:
	RenderingServer.frame_post_draw.disconnect(_observe_connect_status)
	var status = lobby.connect_status
	if _connect_sample.is_empty() or (not _connect_sample.has("cancel") and _connect_sample.connection != lobby.connection) \
			or status.visible or status.view > 0 \
			or status.presented or not status.scope.is_empty(): return false
	var view := int(_connect_sample.view)
	var state: Dictionary = renderer.stats()
	if state.preBrowserRetired != _connect_sample.get("waitingView", view): return false
	if _connect_sample.has("waitingView"):
		var wait_hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", _connect_sample.waitingView, 0, 0)
		if not wait_hit is String or not "Stale" in wait_hit: return false
	if _connect_sample.has("cancel"):
		if lobby.connection != _connect_sample.connection + 1 or state.preBrowser == null or state.preBrowser.view <= view: return false
		_connect_sample.returned = lobby.connection
	else:
		if not state.preBrowser is Dictionary or state.preBrowser.role != 13 or state.preBrowser.view <= state.preBrowserRetired \
				or state.preBrowser.view != lobby.native_chooser.view: return false
		_connect_sample.chooserView = state.preBrowser.view
	if not result.connectStatus.is_empty() and view <= result.connectStatus.back().view: return false
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	if not hit is String or not "Stale" in hit: return false
	_connect_sample.retired = true
	_connect_sample.stale = true
	result.connectStatus.append(_connect_sample)
	_connect_sample = {}
	return true

# Wait for the record projection for this exact BIC. A server acknowledgement
# alone can arrive while the previous preview's table work is still running.
func _check_chooser_record(chooser, proof: Dictionary, native: Dictionary, preview) -> String:
	var work = chooser.projection_work
	var record: Dictionary = chooser.record_projection
	var owner: Array = [proof.connection, chooser.data_epoch, _character, chooser.interaction_epoch, preview.accepted]
	if work.wanted.is_empty() or work.wanted[0] != owner or work.task >= 0 or not work.pending.is_empty(): return ""
	if not record.get("ready", false) or not record.get("dependencies", []).is_empty():
		if not record.get("errors", []).is_empty(): return "Selected character record projection failed"
		return ""
	if record.abilities.size() != 6 or not record.native_only or record.details.is_empty():
		return "Incomplete installed character record source"
	var sheet: Variant = native.get("record")
	if not sheet is Dictionary or sheet.page != 0 or sheet.model.to_lower() != "pnl_chrsht2" \
			or sheet.bodyModel.to_lower() != "pnl_chrsht_char2" or sheet.panel <= 0 or sheet.body <= 0 \
			or sheet.scene <= 0 or sheet.camera <= 0 or sheet.parent <= 0 or sheet.footer <= 0 \
			or sheet.tabs.size() != 4 or sheet.icons.size() != 6:
		return "Invalid fixed character record hierarchy"
	for index in 4:
		var tab: Dictionary = sheet.tabs[index]
		if tab.slot != 16 + index or tab.button <= 0 or tab.parent <= 0 or tab.model.to_lower() != "ctl_chr_btn_tab" + str(5 + index):
			return "Missing installed record tab"
	var fields := {}
	for label in sheet.fields:
		if label.text <= 0 or fields.has(label.hook): return "Invalid or repeated character record field"
		fields[label.hook] = label.vertices
	var details: Dictionary = sheet.details
	proof.recordState = [fields.size(), sheet.titleVertices, sheet.portrait.size(), details.vertices, details.lines,
			details.total, details.top, details.viewport, details.clipped]
	if sheet.titleVertices <= 0 or sheet.portrait.is_empty() or details.vertices <= 0 or not details.clipped: return ""
	for icon in sheet.icons:
		if icon.id <= 0 or icon.model.to_lower() != "gui_icon_1x1m" or icon.recipe < 0: return "Unbound character ability icon"
	for plane in sheet.portrait:
		if plane.recipe < 0: return "Unbound record portrait"
	for prefix in ["str", "dex", "con", "int", "wis", "cha"]:
		if fields.get(prefix + "stat", 0) <= 0 or fields.get(prefix + "mod", 0) <= 0: return ""
	for field in ["racealignclass", "lhp", "lac", "hitpoints", "armorclass", "experience"]:
		if fields.get(field, 0) <= 0: return ""
	if details.text <= 0 or details.scene <= 0 or details.camera <= 0 or details.list <= 0 or details.viewport <= 0:
		return "Missing CX record text owner"
	if details.total > details.viewport and details.top <= 0:
		var box: Rect2 = chooser.slot_bounds(29)
		if not box.has_area(): return "Missing CX character detail scroll target"
		var attempts := int(proof.get("detailWheel", 0))
		if attempts >= 3: return "Record wheel did not reach the bound detail document"
		proof.detailWheel = attempts + 1
		for down in [true, false]:
			preload("res://tools/alloy/hud_tooltip_check.gd")._button(session.root, box.get_center(), down, MOUSE_BUTTON_WHEEL_DOWN)
		return ""
	proof.record = {"panel":sheet.panel, "body":sheet.body, "scene":sheet.scene, "title":sheet.title,
		"icons":sheet.icons.size(), "tabs":sheet.tabs.size(), "fields":fields.size(), "portrait":sheet.portrait.size(),
		"vertices":details.vertices, "lines":details.lines, "top":details.top, "total":details.total,
		"viewport":details.viewport, "clipped":details.clipped, "accepted":true}
	proof.erase("recordState")
	return ""

# Never exercise a loose file, including one overriding an installed name.
# This opt-in check opens only the first prompt and only ever dismisses it.
func _open_chooser_prompt(lobby, chooser, panel: Dictionary, choice: Dictionary) -> String:
	var source: Dictionary = choice.nativeFile
	if _character != CHARACTER or choice.key != CHARACTER or choice.get("source") != "installed" \
			or source.get("storageSource") != "installed" or source.get("format") != "native-local-bic-v1" \
			or lobby.state.get("selected") != CHARACTER or lobby.selected_local_row().get("nativeFile") != source:
		return "Confirmation check requires the selected, unmodified installed Wizard"
	var prompt = lobby.confirmation
	if not is_instance_valid(prompt) or prompt is Control or prompt.visible or not lobby.delete_lease.is_empty() \
			or lobby.post_delete_index != -1 or lobby.state.get("localRefreshAck") != null \
			or (int(panel.enabled) & (1 << 2)) == 0 or not lobby.delete_reason().is_empty():
		return "Installed character confirmation unavailable"
	var box: Rect2 = chooser.bounds("deletecharbutton")
	if not box.has_area() or chooser.pick(box.get_center()) != 2: return "Missing CX Delete hit"
	var pixel: Vector2i = session._alloy_renderer._pointer_pixel(box.get_center(), session.root.get_final_transform(), session.root.size)
	_chooser_prompt = {"pixel":pixel, "serial":lobby.delete_serial + 1, "source":source.duplicate(),
		"accepted":lobby.native_preview.accepted.duplicate(), "preview":lobby.native_preview.value,
		"dismiss":"escape" if result.choosers.size() == 1 else "cancel"}
	if not session.probe_browser_click(chooser, "deletecharbutton", 2) or not prompt.is_current():
		return "Delete did not open a current confirmation"
	return ""

func _check_chooser_prompt(lobby, chooser, renderer) -> String:
	var prompt = lobby.confirmation
	var saved := _chooser_prompt
	var proof := _chooser_sample
	var lease: Dictionary = lobby.delete_lease
	if not is_instance_valid(prompt) or not is_instance_valid(chooser) or not chooser.is_current() \
			or chooser.view != proof.view or lobby.state.get("selected") != CHARACTER \
			or lobby.selected_local_row().get("nativeFile") != saved.source or lobby.delete_serial != saved.serial \
			or lease.get("refreshing", false) or lobby.post_delete_index != -1 or lobby.state.get("localRefreshAck") != null \
			or not lobby.native_selection.is_empty() or lobby.native_serial != proof.requestId \
			or lobby.native_preview.accepted != saved.accepted or not is_same(lobby.native_preview.value, saved.preview):
		return "Confirmation changed the selection, preview or local file lease"
	if saved.has("view"):
		if not lease.is_empty() or prompt.visible or prompt.presented: return "Confirmation retained a delete request after dismissal"
		if not chooser.is_visible_in_tree(): return ""
		var restored: Dictionary = renderer.stats()
		if prompt.view > 0 or restored.preNotice != null or restored.preNoticeRetired != saved.view \
				or restored.preBrowser == null or restored.preBrowser.view != proof.view \
				or restored.preBrowser.chooser.selected != proof.index or not lobby.can_select():
			return "Character selection was not restored after dismissing confirmation"
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", saved.view, 0, 0)
		if not stale is String or not "Stale" in stale: return "Retired confirmation still admitted picks"
		proof.confirm = {"view":saved.view, "role":saved.role, "issued":saved.issued, "presents":saved.presents,
			"dismiss":saved.dismiss, "stale":true, "covered":true, "unchanged":true}
		_chooser_prompt = {}
		return ""
	if not prompt.is_current() or prompt.scope != [lobby.connection, saved.serial, CHARACTER, saved.source.sha256] \
			or lease.get("key") != CHARACTER or lease.index != proof.index or lease.row.nativeFile != saved.source:
		return "Confirmation lost the admitted installed entry"
	if not prompt.is_visible_in_tree(): return ""
	var state: Dictionary = renderer.stats()
	var modal: Variant = state.get("preNotice")
	if not modal is Dictionary or modal.role != 14 or modal.view != prompt.view or modal.view <= proof.view \
			or modal.model.to_lower() != "pnl_util_ok" or modal.pending or modal.controls.size() != 3 \
			or modal.scene <= 0 or modal.camera <= 0 or modal.panel <= 0 or modal.presents <= 0 \
			or chooser.presented or state.preBrowser == null or state.preBrowser.view != proof.view or state.preBrowser.issued != 0:
		return "CX confirmation did not own the covered character chooser"
	if modal.issued <= 0: return ""
	for i in 3:
		var control: Dictionary = modal.controls[i]
		if control.slot != i or control.parent != modal.panel or control.text <= 0 \
				or (i < 2 and (control.button <= 0 or control.model.is_empty())):
			return "Incomplete CX confirmation controls"
		if not control.drawn or not control.visible: return ""
	var blocked: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", proof.view, saved.pixel.x, saved.pixel.y)
	var cancel: Rect2 = prompt.bounds("cancelbutton")
	if not blocked is int or blocked != -1 or not cancel.has_area() or prompt.pick(cancel.get_center()) != 1:
		return "Confirmation did not exclusively own the Cancel hit"
	saved.merge({"view":prompt.view, "role":modal.role, "presents":modal.presents, "issued":modal.issued})
	if saved.dismiss == "escape":
		preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_ESCAPE)
	elif not session.probe_browser_click(prompt, "cancelbutton", 1):
		return "CX confirmation Cancel did not own the click"
	if prompt.visible or not lobby.delete_lease.is_empty(): return "Confirmation did not dismiss safely"
	return ""

# All fixtures enter through the same browser and installed character rows.
# A select acknowledgement precedes asynchronous delivery of the BIC bytes.
func _active_chooser_view(proof: Dictionary) -> int:
	return int(proof.get("creation", {}).get("returnedView", proof.view))

func _check_chooser(lobby, renderer) -> String:
	const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
	var chooser = lobby.native_chooser
	if not _chooser_sample.is_empty() and (_chooser_sample.connection != lobby.connection \
			or session.session_connection != lobby.connection):
		return "Character chooser lost its connection"
	if not _chooser_prompt.is_empty(): return _check_chooser_prompt(lobby, chooser, renderer)
	if _creation_probe != null:
		var creation_error: String = _creation_probe.poll(session, lobby, chooser, _chooser_sample)
		if _chooser_sample.creation.get("restored", false): _creation_probe = null
		return creation_error
	if _chooser_sample.get("play", false):
		if lobby.state.get("phase") == "character-rejected": return "Server rejected the installed character"
		if is_instance_valid(chooser) and (chooser.visible or chooser.presented or chooser.view > 0): return ""
		var retired: Dictionary = renderer.stats()
		var view := _active_chooser_view(_chooser_sample)
		if retired.preBrowser != null or retired.preBrowserRetired != view: return "CX retained character chooser ownership after Play"
		var stale: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
		if not stale is String or not "Stale" in stale: return "Retired character chooser accepted a pick"
		if _loading_probe != null:
			if not retired.surfaceAligned or not session.root.transparent_bg \
					or retired.surfaceHides != _chooser_sample.hidesAtPlay:
				return "CX window disappeared between character selection and loading"
			_chooser_sample.continuous = true
			_chooser_sample.retiredPhase = lobby.state.get("phase", "")
		_chooser_sample.retired = true
		_chooser_sample.stale = true
		_chooser_sample = {}
		previous_connection = lobby.connection
		_advance("enter world", 100)
		return ""
	if lobby.connection != session.session_connection or not lobby.can_select() \
			or not is_instance_valid(chooser) or not chooser.is_visible_in_tree(): return ""
	if chooser is Control or lobby.get_class() != "Node" or not lobby.find_children("*", "Control", true, false).is_empty():
		return "Legacy Godot character chooser still active"
	if lobby.connection == previous_connection: return "Reused the previous connection"
	if _chooser_sample.is_empty():
		if result.has("transfer") and not _retire_transfer(lobby): return "CX transfer input survived the chooser"
		if result.has("connectStatus") and not _finish_connect_status(lobby, renderer):
			var status = lobby.connect_status
			var native: Dictionary = renderer.stats()
			result.connectFailure = {"connection":lobby.connection, "observed":_connect_sample.get("connection", -1),
					"view":_connect_sample.get("view", -1), "wait":_connect_sample.get("waitingView", -1),
					"retired":native.preBrowserRetired, "chooser":chooser.view, "current":status.view,
					"visible":status.visible, "presented":status.presented, "released":status.scope.is_empty()}
			return "Missing CX connection status presentation or retirement before character selection"
		if not result.choosers.is_empty() and _active_chooser_view(result.choosers.back()) >= chooser.view:
			return "CX character chooser reused a retired view"
		_chooser_sample = {"connection":lobby.connection, "view":chooser.view, "filterClick":false,
			"wheel":0, "picks":[], "legacyIdle":true}
		result.choosers.append(_chooser_sample)
	if _active_chooser_view(_chooser_sample) != chooser.view: return "CX character chooser changed owner before Play"
	if not chooser.automatic_selection.is_empty() or not lobby.native_selection.is_empty(): return ""
	var choices: Array = lobby.state.get("choices", []).filter(func(row): return row.get("key") == _character)
	if choices.size() != 1: return "Expected exactly one installed character " + _character
	var proof := _chooser_sample
	if not chooser.row_keys.has(_character):
		if proof.filterClick or chooser.show_pregenerated or chooser.pregen_disabled: return ""
		if not session.probe_browser_click(chooser, "savegamebox", 5) or not chooser.show_pregenerated:
			return "CX pregenerated character checkbox did not reveal the installed roster"
		proof.filterClick = true
		proof.picks.append(5)
		return ""
	var state: Dictionary = renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 13 or panel.view != chooser.view or state.mainGate \
			or state.inModule or not state.surfaceVisible or not state.surfaceAligned or state.faults != 0 \
			or panel.model.to_lower() != "pnl_pre_playmod" or panel.scene <= 0 or panel.camera <= 0 \
			or panel.panel <= 0 or panel.presents <= 0 or not panel.chooser is Dictionary:
		var active: Dictionary = panel if panel is Dictionary else {}
		return "Missing active PRE_PLAYMOD native owner " + str([active.get("role"), active.get("view"), chooser.view,
			state.mainGate, state.inModule, state.surfaceVisible, state.surfaceAligned, state.faults, active.get("model"),
			active.get("scene"), active.get("camera"), active.get("panel"), active.get("presents"), active.get("chooser") is Dictionary])
	var roster: Dictionary = panel.chooser
	if panel.pending or panel.issued <= 0 or roster.count != chooser.row_keys.size(): return ""
	if roster.model.to_lower() != "ctl_pre_plmodlst" or roster.list <= 0 \
			or roster.count != roster.rows.size() or roster.scene <= 0 or roster.camera <= 0:
		return "CX character list was not attached to the chooser"
	if result.has("connectStatus") and proof.get("recordTabs", {}).get("restored", false) \
			and not proof.get("lobbyPages", {}).get("restored", false):
		if _pages_probe == null: _pages_probe = preload("res://tools/alloy/chooser_pages_check.gd").new()
		var pages_error: String = _pages_probe.poll(session, lobby, chooser, proof, panel)
		if proof.get("lobbyPages", {}).get("restored", false): _pages_probe = null
		return pages_error
	if roster.page != 0: return "CX chooser did not return to Character before Play"
	var index: int = chooser.row_keys.find(_character)
	var slot := 1000 + index
	proof.last = [roster.top, roster.count, roster.selected, index, panel.enabled, roster.rows[index].clip,
			roster.rows[index].nameVertices, roster.rows[index].captionVertices, roster.rows[index].portrait, roster.rows[index].recipe]
	if not proof.has("requestId"):
		var viewport: Rect2 = chooser.slot_bounds(28)
		var box: Rect2 = chooser.slot_bounds(slot)
		if not viewport.has_area(): return "No CX roster viewport"
		if not box.has_area() or box.size.y < minf(10.0, roster.step):
			if proof.wheel > roster.count: return "CX character list did not scroll to the installed row"
			var wheel := MOUSE_BUTTON_WHEEL_UP if index * roster.step < roster.top else MOUSE_BUTTON_WHEEL_DOWN
			for down in [true, false]: Pointer._button(session.root, viewport.get_center(), down, wheel)
			proof.wheel += 1
			return ""
		var point := box.get_center()
		if not viewport.has_point(point) or chooser.pick(point) != slot: return "CX missed the installed character row"
		var before: int = lobby.native_serial
		for down in [true, false]: Pointer._button(session.root, point, down)
		var request: Dictionary = lobby.native_selection
		if request.get("key") != _character or request.connection != lobby.connection \
				or request.requestId != before + 1 or request.activate: return "CX row click failed to request the selected character"
		proof.requestId = request.requestId
		proof.index = index
		proof.slot = slot
		proof.picks.append(slot)
		return ""
	var ack: Variant = lobby.state.get("selectionAck")
	if not ack is Dictionary or ack.connection != lobby.connection or ack.key != _character \
			or ack.requestId != proof.requestId or lobby.state.get("selected") != _character or proof.index != index:
		return "Character selection acknowledgement did not match the clicked row"
	var ticket: Variant = lobby.state.get("preview")
	if ticket == null: return ""
	var source: Dictionary = choices[0].nativeFile
	var preview = lobby.native_preview
	if ticket.format != "native-bic-file-v1" or ticket.sha256 != source.sha256 or ticket.bytes != source.bytes \
			or not preview.error.is_empty(): return "Installed character preview did not match its source"
	if preview.accepted.is_empty(): return ""
	if preview.accepted != [lobby.connection, _character, ticket.sha256, preview.language, ticket.path, int(ticket.bytes)] \
			or preview.value.is_empty(): return "Character preview belongs to a different selection"
	var row: Dictionary = roster.rows[index]
	if roster.selected != index or (int(panel.enabled) & (1 << 3)) == 0 or row.clip != "checkedup": return ""
	if row.index != index or row.button <= 0 or row.parent <= 0 or row.model.to_lower() != "ctl_pre_btn_char" \
			or row.nameText <= 0 or row.captionText <= 0: return "Invalid native character row"
	if row.nameVertices <= 0 or row.captionVertices <= 0 or not row.portrait or row.recipe < 0: return ""
	proof.merge({"role":panel.role, "model":panel.model.to_lower(), "scene":panel.scene,
		"camera":panel.camera, "panel":panel.panel, "presents":panel.presents, "issued":panel.issued,
		"count":roster.count, "pregenerated":chooser.show_pregenerated, "ack":true, "preview":true,
		"row":{"index":row.index, "button":row.button, "parent":row.parent, "model":row.model.to_lower(),
			"clip":row.clip, "nameText":row.nameText, "nameVertices":row.nameVertices,
			"captionText":row.captionText, "captionVertices":row.captionVertices,
			"portrait":row.portrait, "recipe":row.recipe}})
	if result.has("connectStatus") and not proof.has("record"):
		var record_error := _check_chooser_record(chooser, proof, roster, preview)
		if not record_error.is_empty() or not proof.has("record"): return record_error
	if result.has("connectStatus") and not proof.has("confirm"):
		return _open_chooser_prompt(lobby, chooser, panel, choices[0])
	if result.has("connectStatus") and not proof.get("recordTabs", {}).get("restored", false):
		if not roster.get("record") is Dictionary: return "Character record disappeared before Play"
		if _record_probe == null: _record_probe = preload("res://tools/alloy/chooser_record_check.gd").new()
		var issue: String = _record_probe.poll(session.root, lobby, chooser, proof, roster.record)
		if not issue.is_empty() or not proof.get("recordTabs", {}).get("restored", false): return issue
		_record_probe = null
		return ""
	if result.has("connectStatus") and not proof.has("creation"):
		if _character != CHARACTER or not proof.lobbyPages.restored or source.get("storageSource") != "installed":
			return "New Character check requires the original installed Wizard"
		_creation_probe = preload("res://tools/alloy/chooser_creation_check.gd").new()
		return _creation_probe.begin(session, lobby, chooser, proof)
	if not session.probe_browser_click(chooser, "playbutton", 3):
		var at: Rect2 = chooser.bounds("playbutton")
		proof.playHit = [str(at),chooser.pick(at.get_center()),str(chooser.slot_bounds(29)),str(chooser.slot_bounds(16)),str(chooser.slot_bounds(65)),chooser.presented,chooser.view]
		return "CX Play button did not own the click"
	proof.erase("last")
	proof.picks.append(3)
	if _loading_probe != null: proof.hidesAtPlay = state.surfaceHides
	proof.play = true
	return ""

func _process(_delta: float) -> void:
	if session.closing: return
	if "label" in session or "session_telemetry" in session:
		_fail("Godot status label or telemetry attached during Alloy presentation")
		return
	if _startup_probe != null and not _startup_probe.failure.is_empty():
		_fail(_startup_probe.failure)
		return
	if _loading_probe != null and not _loading_probe.failure.is_empty():
		_fail(_loading_probe.failure)
		return
	if Time.get_ticks_msec() >= deadline:
		if step == "examine" and result.visits[0].has("actionMenus"):
			var pending_ui = session.gameplay_ui
			result.visits[0].examineTimeout = {"menu":pending_ui.desktop.radial_request_id(),
					"requested":pending_ui.examine_requested_target, "reply":pending_ui.examine_message.get("targetId", -1),
					"queued":pending_ui.queue.size(), "presentations":pending_ui.stats.examines - _examines,
					"visible":pending_ui.examine.is_visible_in_tree()}
		_fail("Timed out")
		return
	var renderer = session._alloy_renderer
	if not session.root.disable_3d or not is_instance_valid(renderer) or "_custom_renderer" in session:
		_fail("Renderer ownership changed")
		return
	var menu = session.render_menu
	var browser = session.server_browser
	var lobby = session.character_lobby
	match step:
		"main menu":
			if is_instance_valid(menu) and is_instance_valid(menu.pregame):
				if "status" in menu.pregame or "icon_loading_bar" in menu.pregame or "painter" in menu.pregame:
					_fail("Godot startup controls exist in the Alloy menu")
					return
				if renderer._startup_active and session.root.transparent_bg and not result.has("startupStatus"):
					var receipt = renderer.stats().get("startupStatus")
					if receipt != null and receipt.commands > 0:
						if not receipt.active or receipt.queued != 0 or receipt.completed < 0 or receipt.completed > receipt.total:
							_fail("Invalid CX startup status presentation")
							return
						result.startupStatus = receipt
			if not session.report.get("startup_menu", {}).get("ready", false) or not is_instance_valid(menu) or not is_instance_valid(menu.pregame):
				return
			if not is_instance_valid(menu.pregame.main) or not menu.pregame.main.is_visible_in_tree():
				return
			if not menu.pregame.main.presented: return
			if renderer._startup_active or renderer.stats().get("startupStatus") != null:
				_fail("Startup status survived menu presentation")
				return
			# A viewport press cannot activate a non-activating OS window.
			# Wait for the same input gate the player must pass before a click.
			if not renderer.local_input_ready():
				if not session.request_menu_probe_focus(): _fail("Cannot focus the local CX menu")
				return
			if _startup_probe != null and not _startup_probe.menu_ready(menu.pregame): return
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_DM_CHECK") == "1" \
					and OS.get_environment("NWNANALOG_MOUSE_TRIAL") == "1" and not result.has("menuPointer"):
				result.menuPointer = {}
				_advance("menu mouse overlay", 30)
				if not await _pointer_trial(result.menuPointer, true): return
				_advance("local tools", 30)
				if not await _tools_trial(menu.pregame): return
			if renderer.functional_check and result.visits.is_empty():
				var snapshot: Dictionary = renderer.stats()
				var frame = menu.pregame.main
				var panel: Dictionary = snapshot.preMain
				if not result.has("startupPicks"): result.startupPicks = []
				var samples: Array = result.startupPicks
				if not samples.is_empty() and samples.back().view != panel.view:
					_fail("Startup panel retired during the Multiplayer pick check")
					return
				if samples.is_empty() or samples.back().presents != panel.presents:
					var point: Vector2 = frame.bounds("multibutton").get_center()
					var logical: Transform2D = session.root.get_final_transform()
					var pixel: Vector2i = renderer._pointer_pixel(point, logical, session.root.size)
					samples.append({"presents":panel.presents,"view":panel.view,"x":panel.x,"y":panel.y,
						"pixel":str(pixel),"point":str(point),"nativeScale":snapshot.get("guiScale"),
						"scale":session.root.content_scale_factor,"window":str(session.root.size),
						"transform":str(logical),"hit":frame.pick(point)})
				if samples.size() < 3: return
				if samples.any(func(s): return s.hit != frame.tags.find("multibutton")):
					_fail("Native Multiplayer pick missed its button at startup")
					return
			prior_view = browser.view_id
			profile_submitted = false
			_advance("multiplayer")
			if not session.probe_pre_main_click(menu.pregame, "multibutton"):
				var menu_state: Variant = renderer.stats().preMain
				if menu_state is Dictionary:
					result.menu_presents = menu_state.presents
					result.menu_issued = menu_state.issued
				_fail("The presented CX pre_main Multiplayer button did not own the click")
				return
		"multiplayer":
			if browser.view_id <= prior_view or browser.state.get("busy", true):
				return
			if browser.profile_first:
				var dialog = browser.profile_dialog
				if not profile_submitted and is_instance_valid(dialog) and dialog.layout_ready and dialog.is_visible_in_tree() and not dialog.pending:
					profile_submitted = true
					if not session.probe_profile_name("AlloyLiveCheck") or not session.probe_browser_click(dialog, "okbutton", 0) or not dialog.pending:
						_fail("The CX player name editor or submit button did not own the local profile request")
				return
			if not is_instance_valid(browser.entry_menu) or not browser.entry_menu.layout_ready or not browser.entry_menu.is_visible_in_tree():
				return
			if not browser.state.get("localOnly", false) or browser.state.get("canDiscover", true):
				_fail("Expected an isolated local browser")
				return
			if not browser.entry_menu.button_admitted("dirconnectbutton"): return
			_advance("direct connect")
			if not session.probe_pre_main_click(browser, "dirconnectbutton"):
				_fail("The CX Multiplayer panel did not own Direct Connect")
				return
		"direct connect":
			if not is_instance_valid(browser.direct_dialog) or not browser.direct_dialog.is_visible_in_tree() or browser.state.get("busy", true):
				return
			# The ordinary browser already received the launcher-selected endpoint.
			var address: String = browser.direct_dialog.address()
			if result.get("isolatedChatDesktop", false) and address != "127.0.0.1:5135":
				_fail("Chat trial requires the private DensePerf endpoint")
				return
			if address not in ENDPOINTS or address != result.get("endpoint", address):
				_fail("Expected the selected local DensePerf address")
				return
			if OS.get_environment("NWNANALOG_ALLOY_SPELL_ACTION_CHECK") == "1" and address != "127.0.0.1:5135":
				_fail("Spell actions require the isolated server")
				return
			if result.has("connectStatus"):
				if address != "127.0.0.1:5135" or not is_instance_valid(lobby.connect_status):
					_fail("Connection status requires the isolated server and native owner")
					return
				RenderingServer.frame_post_draw.connect(_observe_connect_status)
			result.endpoint = address
			_advance("character chooser", 75)
			if not session.probe_direct_click("okbutton"):
				_fail("The CX Direct Connect dialog did not own the join click")
				return
			if result.has("connectStatus"):
				# The previous connection may still be fenced after Cancel.
				# Escape must not close the browser or cancel the outgoing request.
				var status = lobby.connect_status
				var source: int = browser.view_id
				preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_ESCAPE)
				if not status.is_current() or not status.pending or not browser.join_handoff_pending \
						or status.scope[2] != source or not lobby.find_children("*", "Control", true, false).is_empty():
					_fail("New join lost its provisional CX dialog before the lobby receipt")
					return
				result.connectPending.append(lobby.connection)
		"cancelled join", "cancelled transfer":
			if lobby.state.get("phase") != "menu" or lobby.state.get("busy", true) or not browser.wanted \
					or browser.state.get("busy", true) or not is_instance_valid(browser.native_browser) \
					or not browser.native_browser.is_visible_in_tree(): return
			if lobby.connection != session.session_connection or lobby.state.get("connected", true) or is_instance_valid(session.world) \
					or not browser.state.get("localOnly", false) or browser.state.get("canDiscover", true) \
					or not (_retire_transfer(lobby,true) if step == "cancelled transfer" else _finish_connect_status(lobby, renderer)):
				_fail("Cancel did not retire the CX connection and restore the local server list")
				return
			_advance("direct connect")
			if not load("res://tools/alloy/pre_main_check.gd")._list_click(session, 10):
				_fail("Direct Connect unavailable after Cancel")
		"character chooser":
			if not lobby.state.get("connected", false) and not lobby.state.get("busy", false) and not str(lobby.state.get("error", "")).is_empty():
				_fail("The local server connection was rejected")
				return
			var issue := _check_chooser(lobby, renderer)
			if not issue.is_empty(): _fail(issue)

		"enter world", "travel":
			if _traveling and session.session_connection != previous_connection:
				_fail("Lost the connection during area travel")
				return
			var world = session.world
			if not is_instance_valid(world) or world.retiring or world.closed or world.generation != session.epoch: return
			if _traveling and (session.epoch <= result.visits[0].generation or world.area_id == result.visits[0].area_id): return
			# Some catalogs finish before this notice is needed. Check it only
			# when the live desktop actually requests it during entry.
			if result.functional_only and OS.get_environment("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") == "1" \
					and is_instance_valid(session.gameplay_ui) and is_instance_valid(session.gameplay_ui.desktop) \
					and renderer._generation == session.epoch and renderer.frame_count > 0:
				var desktop = session.gameplay_ui.desktop
				var panel: Variant = renderer.stats().get("desktopNotices")
				if panel is Dictionary and panel.preparing is Dictionary and panel.presents > 0:
					var label: Dictionary = panel.preparing
					if "startup_notice" in desktop or panel.owner != world.controlled_id \
							or label.value != desktop.PREPARING_NOTICE or label.bytes <= 0 or label.text <= 0 \
							or label.atlas == 0 or label.vertices <= 0:
						_fail("Invalid native preparation notice")
						return
					result.preparingNotice = label
			var loading = session.loading_screen
			if not is_instance_valid(loading) or loading.blocks_input(): return
			# The release milestone freezes when the loading screen closes. Streaming
			# the remaining objects can outlive it, including across a window change.
			if loading.epoch != session.epoch or not loading.milestones.get("presented", false):
				_fail("Loading released without the current Alloy image")
				return
			if renderer._owner_id != world.get_instance_id() or renderer._generation != session.epoch \
					or renderer.frame_count == 0 or not renderer._fault.is_empty():
				_fail("Alloy lost the presented world after loading")
				return
			if not world.ready_for_control() or not world.terrain.done or not world.object_visuals_complete(): return
			if not renderer.world_presented(world, session.epoch):
				var window: Window = session.root
				var pending := {"generation": session.epoch, "visible": window.visible, "mode": window.mode,
					"transparent": window.transparent, "background": window.transparent_bg,
					"size": str(window.size), "presented": str(renderer._presented_size)}
				if result.get("pending_window", {}) != pending:
					result.pending_window = pending
					_record()
				return
			# The private HUD and mouse checks send keyboard events without the
			# user's normal activating click. Request focus once, and let
			# the window and live chat publish it before any test inputs.
			if result.functional_only and result.endpoint == "127.0.0.1:5135" \
					and (OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") == "1" \
					or OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") == "1" \
					or OS.get_environment("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") == "1" \
					or OS.get_environment("NWNANALOG_ALLOY_FREE_CAMERA_CHECK") == "1" \
					or OS.get_environment("NWNANALOG_ALLOY_CAMERA_DRIVE_CHECK") == "1" \
					or OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") == "1" \
					or result.get("isolatedChatDesktop", false)):
				if not result.has("hudFocus"):
					# The isolated chat run must keep the menu's private window focus.
					var request: bool = not session.root.has_focus() and not result.get("isolatedChatDesktop", false)
					result.hudFocus = {"requested":request, "admitted":[]}
					if request:
						session.root.unfocusable = false
						session.root.grab_focus()
				var chat = session.gameplay_ui.chat
				if not session.root.has_focus() or not chat.active() or not chat._focused: return
				if not result.hudFocus.admitted.has(session.epoch):
					result.hudFocus.admitted.append(session.epoch)
					_record()
			if not _native_lighting_only(world.focus_lighting, session.environment):
				_fail("Godot lighting still active or native input registry failed")
				return
			if not world.get_meta("alloy_world_output", false) or "particle_stream_group" in world or "particle_metrics" in world \
					or world.has_meta("native_particle_collision") or world.has_meta("native_particle_stream_group") \
					or "model_environment" in world or "gamma_controller" in session \
					or world.has_meta("native_point_shadow_budget") or "stock_grass_source_requested" in world \
					or "stock_grass_world" in world or world.has_method("grass_parting_roots") \
					or "material_reflection_probe" in world or "material_screen_reflections" in world or "_material_screen_camera" in world \
					or world.has_method("set_material_reflection_probe") or world.has_method("set_material_screen_reflections") \
					or world.has_method("_sync_material_screen_probe") or world.has_method("_material_reflection_focus"):
				_fail("Duplicate world renderer resources in the Alloy session")
				return
			for id in world.motion.objects:
				var instance: Variant = world.instances.get(id)
				if not is_instance_valid(instance): continue
				var rig: Variant = instance.get("rigs")
				if is_instance_valid(rig) and ("_foot_placement" in rig or rig.has_method("set_foot_placement")):
					_fail("Duplicate leg solver installed on the gameplay rig")
					return
			var current: Dictionary = renderer.stats()
			if int(current.get("frames", 0)) < 8: return
			_entry_state(world, renderer, current)
			if not renderer.has_actor(int(world.controlled_id)) or int(current.actors) != renderer.actor_count(): return
			if not current.controlled is Dictionary or int(current.controlled.id) != int(world.controlled_id): return
			if OS.get_environment("NWNANALOG_ALLOY_COMBAT_TEXT_CHECK") == "1":
				# The independent GodotFeedback1 module has no DensePerf grid or exit.
				if not result.functional_only or result.endpoint != "127.0.0.1:5135" or not result.visits.is_empty():
					_fail("Expected one isolated combat text visit")
					return
				if current.generation != session.epoch or current.tiles != world.terrain.definition.tiles.size() \
						or current.tiles == 0 or current.faults or not current.surfaceVisible or not current.surfaceAligned \
						or not session.root.transparent_bg or not current.nameplatesActive or not current.combatTextActive:
					_fail("Missing live combat text dependencies")
					return
				if not session.gameplay_ui.tables_ready or not session.gameplay_ui.presentation_enabled: return
				if not session.gameplay_ui.chat.active() or not current.chat is Dictionary or current.chat.roster == 0 \
						or session.gameplay_ui.desktop.party.rows.is_empty(): return
				result.kind = "combat-text"
				var feedback_visit := {"connection":session.session_connection, "area_id":world.area_id,
					"epoch":session.epoch, "generation":world.generation, "controlled":{"id":world.controlled_id}}
				result.visits.append(feedback_visit)
				_advance("CX combat text", 35)
				var issue: String = await preload("res://tools/alloy/combat_text_check.gd").run(self, world, feedback_visit)
				if session.closing or not is_processing(): return
				if not issue.is_empty():
					_fail(issue)
					return
				_advance("disconnect")
				return
			if int(current.playingActors) == 0 or int(current.actorParts) == 0: return
			if int(current.generation) != session.epoch or int(current.tiles) != world.terrain.definition.tiles.size() or int(current.tiles) != 100:
				_fail("Alloy did not consume the complete live DensePerf grid")
				return
			if not current.poseArmed or int(current.poseOwners) != int(current.pieces):
				_fail("Incomplete CX pose ownership for the current actors")
				return
			if not current.surfaceVisible or not current.surfaceAligned or not session.root.transparent \
					or not session.root.transparent_bg or not is_instance_valid(session.gameplay_ui):
				_fail("The normal UI is not active over the Alloy view")
				return
			if not Presenter.window_sizes_match(current, session.root.size):
				_fail("Unexpected CX render, screen or swapchain extent")
				return
			# DensePerf authors 80 placements with 48 enabled light objects.
			if int(current.props) != 80 or int(current.placeableLights) != 48: return
			if _character == FIGHTER and _check_school:
				# Keep both Wizard visits intact. Only a new Wizard class gets
				# the school picker, so use the Fighter for this third visit.
				if current.retired != 3 or current.faults or session.session_connection != previous_connection:
					_fail("Unexpected owner for the School trial")
					return
				var game = session.gameplay_ui
				if not game.tables_ready or not game.presentation_enabled or not is_instance_valid(game.desktop): return
				var party = game.desktop.party
				if party.rows.is_empty() or party.art_pending or not party.is_visible_in_tree() \
						or not party.rows[0].canLevelUp or not party.cards.has(party.rows[0].entryId) \
						or not current.partyPanel is Dictionary or current.partyPanel.owner != world.controlled_id \
						or not current.partyPanel.buttons.has("ctl_btn_pb_lvlup") or current.partyPanel.presents < 2: return
				current.connection = session.session_connection
				current.epoch = int(current.generation)
				current.area_id = world.area_id
				result.school_visit = current
				_advance("level school", 45)
				var issue: String = await preload("res://tools/alloy/level_class_check.gd").run(self, world, current)
				if session.closing or not is_processing(): return
				if not issue.is_empty():
					_fail(issue)
					return
				_advance("disconnect")
				return
			if _character == CLERIC:
				# The extra visit uses the cleric's original item bindings. Keep the
				# wizard's lighting, movement, travel and rejoin assertions intact.
				if current.retired != 3 or current.faults or session.session_connection != previous_connection:
					_fail("Unexpected world owner on cleric entry")
					return
				# World admission can precede the Cleric's party card and bar.
				# Read the saved CX flags only from this player's admitted shortcuts.
				var game = session.gameplay_ui
				if not game.tables_ready or not game.presentation_enabled or not is_instance_valid(game.desktop): return
				var desk = game.desktop
				if desk.generation != session.epoch or desk.actor_id != world.controlled_id or desk.area_id != world.area_id \
						or not current.partyPanel is Dictionary or current.partyPanel.owner != world.controlled_id \
						or current.partyPanel.presents < 2 or not is_instance_valid(desk.quickbar) \
						or desk.quickbar.quickbar_id < 0 or desk.quickbar._cx_flags < 0 or not desk.quickbar.shortcut_input_admitted: return
				current.connection = session.session_connection
				current.epoch = int(current.generation)
				current.area_id = world.area_id
				result.item_visit = current
				_advance("cleric shortcuts", 35)
				var item_error: String = await preload("res://tools/alloy/quickbar_check.gd").cleric(self, world, current)
				if session.closing or not is_processing(): return
				if not item_error.is_empty():
					_fail(item_error)
					return
				if OS.get_environment("NWNANALOG_ALLOY_SPELLBOOK_CHECK") == "1":
					_advance("Cleric spellbook", 30)
					item_error = await preload("res://tools/alloy/spellbook_check.gd").check(self, world, current)
					if session.closing or not is_processing(): return
					if not item_error.is_empty():
						_fail(item_error)
						return
				_advance("disconnect")
				return
			if not _dense_lights(current): return
			_shadow_min = session.native_point_shadow_limit()
			_lit_frames_before_camera = int(current.shadows.framesAtBudget)
			_sun_frames_before_camera = int(current.shadows.sunFrames)
			_shadow_samples = 0
			_last_camera_present = int(current.presents)
			_grass_refresh_start = -1
			_start_frames = int(current.frames)
			_start_world_ms = int(current.lighting.timeOfDay)
			_first_axis = session.camera.global_basis.z
			_peak = 0
			_ready_at = Time.get_ticks_msec()
			_advance("camera")
		"camera":
			if not is_instance_valid(session.world) or not is_instance_valid(session.camera):
				_fail("Lost the active area")
				return
			var current: Dictionary = renderer.stats()
			var samples := int(current.frames) - _start_frames
			var requested: int = session.native_point_shadow_limit()
			var present := int(current.presents)
			if present == _last_camera_present: return
			if present != _last_camera_present + 1:
				result.camera_gap = {"previous": _last_camera_present, "next": present, "generation": current.generation}
				_fail("Missed a presented frame during the Alloy camera check")
				return
			_last_camera_present = present
			var follow: Dictionary = current.get("cameraFollow", {})
			var player_id: int = session.world.controlled_id
			var disclosed: Dictionary = session.gameplay_ui.text.objects.get(player_id, {})
			if follow.get("generation") != session.epoch or follow.get("controlled") != player_id \
					or disclosed.is_empty() or not CameraLifetime.matches(disclosed, follow.get("identity")) \
					or follow.get("lifetime") != session.world.motion.objects.get(player_id, {}).get("lifetime") \
					or follow.get("attached") != session._follow_subject_id() or follow.get("solves", 0) <= 0 \
					or follow.get("mode") != session.controller.follow_state.state.mode \
					or (current.get("interact") is Dictionary and current.interact.cameraMode != follow.mode) \
					or not session.controller.alloy_follow_error.is_empty():
				_fail("Missing live CX camera service or invalid follow owner " + str(follow))
				return
			if samples > 0:
				if not _camera_matches(current.lighting, renderer.checked_view, renderer.checked_fov):
					result.failed_camera = {"native":current.lighting, "view":str(renderer.checked_view), "fov":renderer.checked_fov}
					_fail("The Alloy camera differs from the active picking camera")
					return
				if not _point_shadows_at_budget(current, requested):
					result.failed_shadows = current.shadows
					_fail("Inconsistent Alloy point shadows during camera motion")
					return
				_shadow_min = mini(_shadow_min, int(current.shadows.currentBound))
				_shadow_samples += 1
			_peak = maxf(_peak, _first_axis.angle_to(session.camera.global_basis.z))
			if samples < 90:
				session.controller.orbit(Vector2(3.0 if samples < 45 else -3.0, 0.0))
			if samples < 120 or Time.get_ticks_msec() - _ready_at < 1500: return
			# A device period can span more than one area. Exercise that boundary
			# on a new connection without changing the renderer's own schedule.
			if renderer.functional_check and result.visits.size() == 1 and not _traveling \
					and OS.get_environment("NWNANALOG_ALLOY_SHADOW_PERIOD_CHECK") == "1" \
					and int(current.shadows.periodResets) == 0: return
			if _peak < 0.025 or int(current.faults) != 0 or int(current.skipped) != 0 or int(current.draws) <= 0 or int(current.presents) != int(current.frames):
				_fail("Camera motion or Vulkan presentation check failed")
				return
			if not _fog_matches(current.lighting):
				_fail("Alloy fog, player origin or clip planes differ from the active area")
				return
			if not _dense_lights(current):
				_fail("CX lost a DensePerf lamp or the wizard's equipped light")
				return
			current.exitId = DenseTarget.exit_id(session.transition_targets, current)
			if current.exitId < 0:
				_fail("DensePerf exit missing from the current CX scene")
				return
			current.entryPresented = session.loading_screen.epoch == session.epoch and session.loading_screen.milestones.get("presented", false)
			current.fogVerified = true
			current.cameraChecks = _shadow_samples
			var flags := int(session.environment.source.fields["8"])
			var wind: Array = session.world.area_wind.parameters.wind
			if not current.wind.owned or current.wind.scene != current.worldScene \
					or not Vector3(current.wind.x, current.wind.y, current.wind.z).is_equal_approx(Vector3(wind[0], wind[1], wind[2])) \
					or "point_wind" in session.world or "flexible_mesh_wind" in session.world \
					or ClassDB.class_exists("NwnWindManager") or ClassDB.class_exists("NwnCharacterFlex"):
				_fail("Wind ownership disagrees with the live area")
				return
			var lighting: Dictionary = current.lighting
			if _start_world_ms < 0 or lighting.timeOfDay == _start_world_ms \
					or lighting.timeOfDay != renderer.published_world_ms \
					or (int(lighting.areaFlags) & 0xffffffff) != (flags & 0xffffffff) \
					or not Vector3(lighting.windX, lighting.windY, lighting.windZ).is_equal_approx(Vector3(wind[0], wind[1], wind[2])):
				_fail("Shader clock, area flags or wind are stale")
				return
			# Both DensePerf areas use the installed TTR01 SET. Each area
			# edge must adopt it even on the same connection and on rejoin.
			var env_map: String = session.world.terrain.definition.tileset.env_map
			var expected_map := "on, %s, %d area adopts" % [env_map, int(current.retired) + 1]
			if env_map.to_lower() != "ttr01__ref01" or expected_map.nocasecmp_to(current.environmentMap) != 0:
				_fail("DensePerf SET %s disagrees with CX %s" % [env_map, current.environmentMap])
				return
			if OS.get_environment("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1":
				var weather: Variant = current.get("weather")
				if not weather is Dictionary or not weather.placed or weather.awaitingPlacement or weather.sets < 1 \
						or str(weather.tileset).nocasecmp_to(session.world.terrain.definition.tileset_name) != 0:
					_fail("Missing CX weather receipt for the current area " + str(weather))
					return
			current.startWorldMs = _start_world_ms
			current.environmentVerified = true
			var shadows: Dictionary = current.shadows
			# CX may bind the cold device and publish its first bounds before
			# shadows are available. No waits are allowed during the camera pass.
			var waits := int(shadows.boundsWaits)
			current.cameraSunFrames = int(shadows.sunFrames) - _sun_frames_before_camera
			if not current.lighting.sunShadows or int(shadows.cascades) != 4 or int(shadows.sunViews) <= 0 \
					or shadows.warming or waits < 0 or waits > (2 if int(current.retired) == 0 else 0) \
					or _sun_frames_before_camera + waits != _start_frames \
					or int(shadows.sunFrames) + waits != int(current.frames) \
					or current.cameraSunFrames != samples:
				result.sun_failure = {"enabled": current.lighting.sunShadows, "cascades": shadows.cascades,
					"views": shadows.sunViews, "fresh": shadows.sunFrames, "frames": current.frames,
					"start_fresh": _sun_frames_before_camera, "start_frames": _start_frames, "bounds_waits": waits}
				_fail("DensePerf needs all four sun cascades on every frame after initial bounds publication")
				return
			current.cameraFramesAtBudget = int(shadows.framesAtBudget) - _lit_frames_before_camera
			if int(current.cameraFramesAtBudget) != (samples if requested > 0 else 0) or _shadow_min != requested or _shadow_samples != samples \
					or (requested > 0 and (int(shadows.areaViews) <= 0 or int(shadows.areaDispatches) <= 0 \
					or int(shadows.areaDrawCalls) <= 0 or int(shadows.staged) <= 0 or not shadows.gatherActive)):
				result.point_failure = {"generation": current.generation, "requested": requested, "min": _shadow_min,
					"samples": _shadow_samples, "frames": samples, "at_budget": current.cameraFramesAtBudget,
					"start_budget": _lit_frames_before_camera, "shadows": shadows}
				_fail("Alloy failed to record and maintain the requested point shadows")
				return
			current.shadowMin = _shadow_min
			current.shadowSamples = _shadow_samples
			current.published = renderer.prop_count()
			if int(current.props) <= 0 or int(current.propParts) <= 0 or int(current.props) != current.published:
				_fail("The live object set has no resident parts or disagrees with the session")
				return
			current.player = renderer.has_actor(int(session.world.controlled_id))
			current.publishedActors = renderer.actor_count()
			if not current.player or int(current.actors) != current.publishedActors or int(current.actors) < 2 \
					or int(current.actorParts) < int(current.actors) or int(current.plt) <= 0:
				_fail("Missing live player, crowd or dyed actor geometry")
				return
			var wearer = session.world.instances.get(session.world.controlled_id)
			var pieces: Array = session.world.alloy_creature_models.get(session.world.controlled_id, [])
			var body: Dictionary = current.controlled
			if pieces.is_empty() or int(body.pieces) != pieces.size() \
					or not is_equal_approx(body.scale, float(pieces[0].get("scale", 1.0)) * wearer.renderer_visual_scale()) \
					or not is_equal_approx(body.opacity, wearer.renderer_disclosure_opacity()) \
					or body.hitAlpha != body.opacity:
				_fail("Alloy player parts, scale or opacity differ from the admitted actor")
				return
			var actual_rows: Variant = current.get("controlledPaletteRows")
			if not actual_rows is Array or actual_rows.size() != pieces.size() or not pieces[0].has("plt_rows"):
				_fail("Missing CX master palette rows")
				return
			for at in pieces.size():
				var piece: Dictionary = pieces[at]
				# CX grafts inherit the root scheme unless this piece owns one.
				var expected: Array = piece.get("plt_rows", pieces[0].plt_rows)
				if expected.size() != 10 or not actual_rows[at] is Array or piece.has("paletteColors") or piece.has("metalPalette") \
						or PackedInt32Array(actual_rows[at]) != PackedInt32Array(expected):
					_fail("Wrong master palette rows for " + str(piece.model))
					return
			var pick_meshes := 0
			for actor_id in session.world.instances:
				var instance = session.world.instances[actor_id]
				if not is_instance_valid(instance) or not renderer.owns_actor(actor_id, instance): continue
				for mesh in instance.meshes:
					if not is_instance_valid(mesh) or mesh.material_override != null or mesh.layers != 0 \
							or mesh.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF or not mesh.has_meta("native_pick_geometry"):
						_fail("Actor requires picking geometry with Godot materials and shadows unplugged")
						return
					pick_meshes += 1
			if pick_meshes == 0:
				_fail("No native actor hit geometry was verified")
				return
			current.actorPickMeshes = pick_meshes
			var grass: Dictionary = current.grass
			# CX reuses a dynamic layer on up to three unchanged frames.
			# Require a valid sampled layer throughout AND a new draw within
			# the four-frame cadence before accepting the camera receipt.
			if _grass_refresh_start < 0: _grass_refresh_start = int(current.frames)
			current.grassRefreshWait = int(current.frames) - _grass_refresh_start
			if grass.cascadeMask == 0 and grass.castLive and grass.sampledMask > 0 and current.grassRefreshWait < 3:
				return
			# Both DensePerf areas have a playable walkmesh per tile and a visual border.
			if not grass.active or grass.aabbEnrolled != current.tiles or grass.enrolled <= grass.aabbEnrolled \
					or grass.patches <= 0 or grass.ready != grass.materials \
					or grass.mode != 2 or not is_equal_approx(grass.scale, 1.0) \
					or not is_equal_approx(grass.wind, 1.0) or not grass.parting \
					or grass.materials != session.world.terrain.definition.grass_materials.size() \
					or grass.capped or grass.overflow != 0 or grass.refused != 0 or not grass.casters \
					or not grass.castLive or grass.cascadeMask <= 0 or (int(grass.cascadeMask) & int(grass.sampledMask)) == 0 \
					or current.grassRefreshWait > 3 \
					or (grass.mode == 2 and (not grass.procedural or grass.classified != grass.materials \
						or grass.kinds != 15 or grass.near <= 0 or not grass.ground)) \
					or (grass.mode == 1 and (grass.procedural or grass.cards <= 0 or grass.near + grass.far != 0)):
				result.failed_grass = {"area": session.world.area_id, "generation": session.epoch,
					"actual": grass, "expected": {"materials":session.world.terrain.definition.grass_materials.size(),
						"mode":2, "density":1.0, "wind":1.0, "parting":true}}
				_fail("Missing, incomplete or mismatched DensePerf grass")
				return
			var streaming: Variant = current.get("streaming")
			if not streaming is Dictionary or streaming.get("uploads", 0) < current.get("textures", 0) \
					or streaming.get("residentBytes", 0) <= 0 or current.textures <= current.plt \
					or streaming.get("uploads", 0) <= 0 or streaming.get("loadingTicks", -1) < 0 \
					or streaming.get("failed", -1) != 0 or streaming.get("inFlight", -1) != 0 or streaming.get("receipts", -1) != 0:
				_fail("CX texture queue did not finish cleanly • " + str(streaming))
				return
			var streaming_setting := OS.get_environment("NWNANALOG_STREAM_TRIAL")
			if renderer.functional_check and streaming_setting in ["on", "off"]:
				var bar: Variant = current.get("streamingBar")
				if not bar is Dictionary or not bar.admitted or bar.enabled != (streaming_setting == "on") \
						or bar.held != 0 or bar.requested != 0 or bar.resident != 0:
					_fail("The live CX streaming bar did not start with the current policy and fresh area")
					return
			var catalog: Variant = current.get("catalog")
			if not catalog is Dictionary or catalog.get("models",0) <= 0 or catalog.get("bytes",0) <= 0 \
					or catalog.get("pltLocations",0) <= 0 or catalog.get("rasterLocations",0) <= 0 \
					or catalog.get("materialRequests",0) <= 0:
				result.failed_catalog = catalog
				_fail("Missing native session catalog reads or texture locations")
				return
			var expected_parses := int(catalog.models) + int(catalog.get("walkmeshes", 0))
			if int(catalog.get("residentModels", 0)) <= 0 or int(catalog.get("workerParses", -1)) != expected_parses:
				_fail("CX model workers and catalog deliveries disagree • " + str(catalog))
				return
			var inputs: Dictionary = session.world.get_meta(&"alloy_emitter_stats", {}).duplicate()
			if inputs.get("models",0) <= 0 or inputs.get("emitter_models",0) <= 0 or inputs.get("textures",-1) != 0 \
					or current.particles.gpuParticles <= 0 or current.particles.missingTextures != 0:
				_fail("Emitter textures must come exclusively from CX • " + str(inputs))
				return
			current.emitterInputs = inputs
			current.actorVerified = true
			current.camera_degrees = rad_to_deg(_peak)
			current.connection = session.session_connection
			current.epoch = int(current.generation)
			current.area_id = session.world.area_id
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_DEVICE_CHECK") == "1":
				var receipt: Variant = current.get("device")
				if not receipt is Dictionary or receipt.connection != current.connection or receipt.properties < 2:
					_fail("CX did not announce this connection")
					return
				if not result.visits.is_empty() and (receipt.session == result.visits[0].device.session) != _traveling:
					_fail("CX changed login during travel or retained one on rejoin")
					return
				if OS.get_environment("NWNANALOG_ALLOY_POLICY_CHECK") != "":
					var retain := OS.get_environment("NWNANALOG_ALLOY_POLICY_CHECK") == "retain"
					var held: bool = result.visits.is_empty() or (_traveling and retain)
					# The retain fixture sends only on the first login. A release
					# after rejoin would conceal a stale hold from that login.
					var expected: int = 1 if held else (0 if retain else (2 if _traveling else 1))
					if receipt.received != expected or receipt.enforced != held \
							or receipt.enabled == held or receipt.held != int(held):
						_fail("Unexpected CX server camera policy " + str(receipt))
						return
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") == "1" and not result.visits.is_empty():
				var issue := _interact_admission(current)
				if not issue.is_empty():
					_fail(issue)
					return
			var noise: Dictionary = current.waterNoise
			if not noise.asked or noise.id <= 0 or noise.failed or not noise.resident or noise.image <= 0 \
					or (session._alloy_renderer.area_clock_version == 18 and not noise.shinyBound) \
					or noise.name != "solid_noise" or noise.shiny != session.render_settings.stock_shiny_water \
					or "_stock_water_factory" in session or "_stock_water_installed_profile" in session:
				_fail("Expected only CX to hold the installed water texture " + str(noise))
				return
			if not result.visits.is_empty() and (noise.id == result.visits[0].waterNoise.id \
					or noise.id == result.visits[0].get("travel", {}).get("waterNoise", {}).get("id", 0)):
				_fail("CX retained a water texture ID from a previous catalog")
				return
			var glow_error := glow_owner_error(current, int(current.worldScene))
			if not glow_error.is_empty():
				_fail(glow_error)
				return
			if not result.visits.is_empty() and (current.worldScene == result.visits[0].worldScene \
					or current.worldScene == result.visits[0].get("travel", {}).get("worldScene", 0)):
				_fail("CX retained a retired highlight scene on area entry")
				return
			if _traveling:
				if current.connection != previous_connection or int(current.retired) != 1 \
						or current.area_id == result.visits[0].area_id or int(current.generation) <= result.visits[0].generation:
					_fail("Alloy did not retire the previous area on the original connection")
					return
				if result.visits[0].has("tabDeparture"):
					var incoming: Dictionary = current.interact
					if not incoming.tabReady or not incoming.tabActive or incoming.tabLock or incoming.tab.hilite \
							or incoming.tab.pending or not incoming.tab.frame.registered or incoming.tab.frame.id or incoming.tab.frame.vertices:
						_fail("CX retained an outgoing target in the new area")
						return
				if result.visits[0].has("flightDeparture"):
					var issue: String = preload("res://tools/alloy/free_camera_check.gd").arrive(self, session.world, current, result.visits[0])
					if not issue.is_empty():
						_fail(issue)
						return
				result.visits[0].travel = current
				if not await _check_map(current): return
				if result.has("menuPointer"):
					_advance("CX mouse overlay", 30)
					if not await _pointer_trial(current): return
				_capture_client(current, "travel")
				if result.visits[0].has("flightDeparture"):
					_advance("CX flight before disconnect", 15)
					var issue: String = await preload("res://tools/alloy/free_camera_check.gd").depart(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				_traveling = false
				_advance("disconnect")
				return
			var raster_folder := OS.get_environment("NWNANALOG_ALLOY_RASTER_CHECK")
			if not raster_folder.is_empty():
				_advance("indexed weapon texture", 30)
				var issue: String = await preload("res://tools/alloy/raster_live_check.gd").run(self, current, raster_folder)
				if session.closing or not is_processing(): return
				if not issue.is_empty():
					_fail(issue)
					return
			result.visits.append(current)
			if result.visits.size() == 1:
				if OS.get_environment("NWNANALOG_ALLOY_DISPLAY_CHECK") == "1":
					if not await _check_window_changes(current): return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") == "1":
					var issue := _interact_admission(current)
					if not issue.is_empty():
						_fail(issue)
						return
				var dm_check: bool = renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_DM_CHECK") == "1"
				if dm_check or result.get("isolatedChatDesktop", false):
					var bar_trial := OS.get_environment("NWNANALOG_STREAM_TRIAL")
					if bar_trial in ["on", "off"]:
						_advance("streaming portraits", 45)
						if not await _stream_portraits(current, bar_trial == "on"): return
				if dm_check:
					if OS.get_environment("NWNANALOG_MOUSE_TRIAL") == "1":
						_advance("CX mouse overlay", 30)
						if not await _pointer_trial(current): return
					_advance("DM name editor", 90)
					var issue: String = await preload("res://tools/alloy/dm_popup_check.gd").new().run(self, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				_phases = Phases.new(session)
				_advance("wait for moving NPCs", 30)
				if not await _phases.wait_for_crowd():
					if not session.closing and is_processing(): _fail(_phases.failure)
					return
				if session.closing or not is_processing(): return
				if OS.get_environment("NWNANALOG_ALLOY_CROWD_SAMPLE") == "1":
					if not await _crowd_window(session.world, result.visits[0]): return
				_advance("idle", 30)
				var idle := await _phases.idle()
				if session.closing or not is_processing(): return
				if idle.is_empty():
					_fail(_phases.failure)
					return
				result.visits[0].idle = idle
				_advance("walk setup", 30)
			else:
				if not await _check_map(current): return
				if result.has("menuPointer"):
					_advance("CX mouse overlay", 30)
					if not await _pointer_trial(current): return
				if OS.get_environment("NWNANALOG_ALLOY_SPELL_ACTION_CHECK") == "1" \
						and not current.get("spellbook", {}).get("actions", {}).has("restoredSlot"):
					_fail("No server-confirmed Wizard cast and preparation round trip")
					return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_ACTION_QUEUE_CHECK") == "1":
					_advance("action queue", 45)
					var issue: String = await preload("res://tools/alloy/action_queue_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if OS.get_environment("NWNANALOG_ALLOY_EFFECT_CHECK") == "1":
					_advance("Haste effect bar", 45)
					var issue: String = await preload("res://tools/alloy/effect_bar_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_VOICE_MENU_CHECK") == "1":
					_advance("CX voice menu", 35)
					var issue: String = await preload("res://tools/alloy/voice_menu_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_PLATE_QUICK_CHAT_CHECK") == "1":
					_advance("CX Quick Chat speech", 30)
					var issue: String = await preload("res://tools/alloy/plate_quick_chat_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") == "1":
					_advance("CX tab target", 45)
					var issue: String = await preload("res://tools/alloy/tab_target_check.gd").run(self, session.world, current)
					if issue.is_empty() and not session.closing and is_processing():
						issue = await preload("res://tools/alloy/tab_cast_check.gd").run(self, session.world, current)
					if issue.is_empty() and not session.closing and is_processing():
						issue = await preload("res://tools/alloy/tab_click_check.gd").run(self, session.world, current)
					if issue.is_empty() and not session.closing and is_processing():
						issue = await preload("res://tools/alloy/tab_target_check.gd").camera(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_MOUSE_TARGET_CHECK") == "1":
					_advance("CX mouse target", 45)
					var issue := _mouse_target_owners(current)
					if issue.is_empty():
						issue = await preload("res://tools/alloy/mouse_target_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_MEMBER_CHECK") == "1":
					_advance("party summon", 65)
					var issue: String = await PartyMemberCheck.run(self, session, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") == "1":
					_advance("CX Interact", 75)
					var issue: String = await preload("res://tools/alloy/interact_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if issue.is_empty() and OS.get_environment("NWNANALOG_ALLOY_INTERACT_PICKUP_CHECK") == "1":
						_advance("CX Interact pickup", 90)
						issue = await preload("res://tools/alloy/interact_pickup_check.gd").run(self, session.world, current)
						if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_FREE_CAMERA_CHECK") == "1":
					_advance("CX free camera", 65 if OS.get_environment("NWNANALOG_ALLOY_FLIGHT_STATE_CHECK") == "1" else 35)
					var issue: String = await preload("res://tools/alloy/free_camera_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_DRIVE_INPUT_CHECK") == "1":
					_advance("camera drive inputs", 15)
					var issue: String = await preload("res://tools/alloy/drive_input_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_CAMERA_DRIVE_CHECK") == "1":
					_advance("CX camera drive", 30)
					var issue: String = await preload("res://tools/alloy/camera_drive_check.gd").run(self, session.world, current)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				_capture_client(current, "rejoined")
				if not await _check_grass_changes(current): return
				if renderer.functional_check and result.endpoint == "127.0.0.1:5135":
					if not await _check_water_changes(current): return
				if OS.get_environment("NWNANALOG_ALLOY_LEVEL_SUBMIT") == "1":
					if _character != CHARACTER or not renderer.functional_check or result.visits.size() != 2 \
							or current.connection == result.visits[0].connection or current.retired != 2 \
							or not result.visits[0].get("levelClass", {}).get("success", false):
						_fail("Expected a fresh Wizard after the cancelled trial")
						return
					_advance("level review rejoin", 60)
					var issue: String = await preload("res://tools/alloy/level_class_check.gd").run(self, session.world, current, true)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				_advance("disconnect")
		"walk setup":
			var initial: Dictionary = session.keyboard_context()
			if initial.is_empty() or not session.world.instances.has(initial.id): return
			_walker = initial.identity
			_world_id = session.world.get_instance_id()
			_start_server = initial.position
			_start_client = session.world.instances[initial.id].position
			var before: Dictionary = renderer.stats()
			if not before.controlled is Dictionary or int(before.controlled.id) != int(initial.id):
				_fail("No controlled actor in the Alloy scene")
				return
			_start_alloy = Vector3(before.controlled.x, before.controlled.y, before.controlled.z)
			_presents_before_walk = int(before.presents)
			_lit_frames_before_walk = int(before.shadows.framesAtBudget)
			_departures_before_walk = int(before.shadows.framesWithDepartures)
			_sun_frames_before_walk = int(before.shadows.sunFrames)
			var commands := int(session.report.get("pointer_commands", 0))
			_advance("ground click", 20)
			await session.probe_walk({"generation": session.epoch, "wait_for_creature": true,
				"position": [_start_server.x + 1.5, _start_server.y, _start_server.z]})
			if session.closing or not is_processing(): return
			if not session.report.get("pointer_probe", {}).get("terrain_hit", false) \
					or int(session.report.get("pointer_commands", 0)) != commands + 1:
				_fail("The normal ground click was not dispatched")
				return
			_prior_position = Vector3.ZERO
			_last_change = Time.get_ticks_msec()
			_advance("walk", 20)
		"walk":
			var ctx: Dictionary = session.keyboard_context()
			if ctx.get("identity") != _walker or session.world.get_instance_id() != _world_id \
					or session.session_connection != previous_connection or not session.world.instances.has(ctx.id):
				_fail("Lost controlled actor or connection during the walk")
				return
			var server: Vector3 = ctx.position - _start_server
			var client: Vector3 = session.world.instances[ctx.id].position - _start_client
			var distance := Vector2(server.x, server.y).length()
			var predicted := Vector2(client.x, client.z).length()
			var moving := Vector2(client.x - _prior_position.x, client.z - _prior_position.z).length_squared() > 0.00000001
			if not _walk_started:
				_phases.begin()
				_walk_started = true
			else:
				if _phases.waiting_for_present(): return
				_phases.sample(moving)
				if not _phases.failure.is_empty():
					_fail(_phases.failure)
					return
			if moving:
				_prior_position = client
				_last_change = Time.get_ticks_msec()
			if distance >= 2.0 or predicted >= 2.0:
				_fail("Unexpected displacement after a short ground click")
				return
			var avatar: Dictionary = renderer.player_sample() if _phases.last_avatar.is_empty() else _phases.last_avatar
			if int(avatar.get("id", -1)) != int(ctx.id):
				_fail("Alloy lost the player during the walk")
				return
			var location := Vector3(avatar.x, avatar.y, avatar.z)
			var alloy_distance := Vector2(location.x - _start_alloy.x, location.y - _start_alloy.y).length()
			if predicted > 0.01 and Time.get_ticks_msec() - _last_change < 100:
				_walk_poses[int(avatar.pose)] = true
				if avatar.clip is String and not avatar.clip.is_empty(): _walk_clips[avatar.clip] = true
			if Time.get_ticks_msec() - _last_change < 300 or _phases.elapsed_usec() < 2000000: return
			var current: Dictionary = renderer.stats()
			var presented := int(current.presents) - _presents_before_walk
			if distance <= 0.2 or predicted <= 0.2 or presented < 2: return
			if Vector2(server.x - client.x, server.y + client.z).length() > 0.05: return
			if absf(alloy_distance - distance) > 0.05 or Vector2(location.x - ctx.position.x, location.y - ctx.position.y).length() > 0.05: return
			if _walk_poses.size() < 2 or _walk_clips.is_empty():
				_fail("The Alloy player moved without a changing joint pose")
				return
			if int(current.faults) != 0 or int(current.skipped) != 0 or int(current.frames) != int(current.presents):
				_fail("Alloy stopped presenting during the walk")
				return
			var sun_frames := int(current.shadows.sunFrames) - _sun_frames_before_walk
			if sun_frames != presented:
				_fail("Sun shadow coverage dropped during the walk")
				return
			var lit_frames := int(current.shadows.framesAtBudget) - _lit_frames_before_walk
			var requested: int = session.native_point_shadow_limit()
			if not _point_shadows_at_budget(current, requested) or lit_frames != (presented if requested > 0 else 0):
				result.failed_shadows = current.shadows
				_fail("Point shadows dropped during the walk (%d/%d presents at budget)" % [lit_frames, presented])
				return
			# The full walk starts at the click. The phase below starts on a later callback.
			result.visits[0].walk = {"ground_hit": true, "server_distance": distance, "lit_frames": lit_frames, "walk_sun_frames": sun_frames,
				"client_distance": predicted, "presents": presented, "alloy_distance": alloy_distance,
				"requested": requested, "currentBound": current.shadows.currentBound, "departing": current.shadows.departing,
				"boundMaps": current.shadows.boundMaps, "framesWithDepartures": int(current.shadows.framesWithDepartures) - _departures_before_walk,
				"joint_poses": _walk_poses.size(), "clips": _walk_clips.keys()}
			var measured := _phases.finish()
			if measured.is_empty():
				_fail(_phases.failure)
				return
			result.visits[0].walk.merge(measured)
			_advance("orbit", 30)
			var orbit := await _phases.orbit()
			if session.closing or not is_processing(): return
			if orbit.is_empty():
				_fail(_phases.failure)
				return
			result.visits[0].orbit = orbit
			_advance("busy", 30)
			var busy := await _phases.busy()
			if session.closing or not is_processing(): return
			if busy.is_empty():
				_fail(_phases.failure)
				return
			result.visits[0].busy = busy
			_phases = null
			if OS.get_environment("NWNANALOG_ALLOY_LEVEL_CHECK") == "1":
				_advance("level class", 35)
				var level_issue: String = await preload("res://tools/alloy/level_class_check.gd").run(self, session.world, result.visits[0])
				if session.closing or not is_processing(): return
				if not level_issue.is_empty():
					_fail(level_issue)
					return
			_capture_client(result.visits[0], "alloy")
			_advance("moving target", 20)
		"moving target", "spell preview", "clear preview", "pick", "hover", "outline", "restore glow", "clear hover", "tab", "clear tab", "examine", "examine visible":
			var world = session.world
			if session.session_connection != previous_connection or not is_instance_valid(world) \
					or world.get_instance_id() != _world_id or world.retiring or world.closed:
				_fail("Changed world while examining a target")
				return
			if step == "moving target":
				var hud_trial: bool = result.functional_only and result.endpoint == "127.0.0.1:5135" \
						and OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") == "1"
				if hud_trial:
					# The restore can be followed by a delayed activation change.
					# Give the private window one request before the first live key.
					if not session.root.has_focus() and not result.hudFocus.has("examineRequested"):
						result.hudFocus.examineRequested = true
						session.root.grab_focus()
					if not session.gameplay_ui.desktop.panel_input_ready() or not session.gameplay_ui.chat._focused: return
				var picked := _pick_actor(world, renderer)
				if picked.is_empty(): return
				_leg_hits.clear()
				var actor_point: Vector2 = picked.pixel
				picked.erase("pixel")
				result.visits[0].actor_pick = picked
				if hud_trial:
					_advance("creature examine", 18)
					var issue: String = await preload("res://tools/alloy/examine_check.gd").creature(
							self, world, result.visits[0], picked.id, actor_point, preload("res://tools/alloy/hud_tooltip_check.gd")._button)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				_advance("spell preview", 10)
				return
			var ui = session.gameplay_ui
			if step == "spell preview" or step == "clear preview":
				var desktop = ui.desktop
				if step == "spell preview":
					if _preview_point == Vector3.INF:
						if not _start_preview(desktop) or not _aim_preview(desktop):
							_fail("No ground spell preview from the installed wizard")
							return
						_ready_at = Time.get_ticks_msec()
						return
					Target.set_hover(2, _preview_point, desktop.get_instance_id())
					var draw: Dictionary = renderer.stats()
					var preview: Dictionary = draw.targetPreview
					var expected: Dictionary = Target.current
					if not preview.active or not preview.uploaded or not expected.get("enabled", false): return
					if result.visits[0].has("spell_preview") and draw.presents <= result.visits[0].spell_preview.presents: return
					if not _preview_owner(draw) or expected.has("player") or not desktop.target_preview_scope_current() \
							or not Target.has_activation(desktop.get_instance_id()) or expected.type != 2 \
							or preview.type != expected.type or preview.shape != expected.shape or preview.spell != expected.spellId \
							or preview.feat != expected.featId or preview.flags != (int(expected.flags) & 31) \
							or preview.origin != ((int(expected.flags) >> 4) & 1) \
							or not is_equal_approx(preview.range, expected.range) \
							or not Vector2(preview.sizeX, preview.sizeY).is_equal_approx(expected["size"]) \
							or not Vector3(preview.x, preview.y, preview.z).is_equal_approx(_preview_point) \
							or not Vector4(preview.r, preview.g, preview.b, preview.a).is_equal_approx(expected.color):
						_fail("Alloy target constants differ from the current spell and ground pick")
						return
					if Time.get_ticks_msec() - _ready_at < 1600: return
					preview.presents = draw.presents
					if not result.visits[0].has("spell_preview"):
						result.visits[0].spell_preview = preview
						if not _aim_preview(desktop):
							_fail("No second ground pick for the active wizard spell")
						return
					result.visits[0].spell_preview.replacement = preview
					desktop.cancel_target()
					_advance("clear preview", 5)
					return
				var off: Dictionary = renderer.stats()
				var cleared: Dictionary = off.targetPreview
				if off.presents <= result.visits[0].spell_preview.replacement.presents or not cleared.uploaded or cleared.active: return
				if not _preview_owner(off) or not desktop.target.is_empty() or Target.has_activation(desktop.get_instance_id()):
					_fail("Target cancellation lost the current CX camera or retained the wizard spell")
					return
				for field in ["type", "shape", "spell", "feat", "flags", "origin", "range", "sizeX", "sizeY", "x", "y", "z", "r", "g", "b", "a"]:
					if cleared[field] != 0:
						_fail("Cancelled CX target retained " + field)
						return
				cleared.presents = off.presents
				result.visits[0].spell_preview.disabled = cleared
				result.visits[0].spell_preview.cleared = true
				_advance("pick", 15)
				return
			if step == "pick":
				_target = DenseTarget.pick(session, world)
				if _target < 0: return
				_target_owner = world.instances.get(_target)
			if not is_instance_valid(_target_owner) or world.instances.get(_target) != _target_owner \
					or not renderer.owns_prop(_target, _target_owner):
				_fail("The picked placeable is missing or changed owners in Alloy")
				return
			if step == "pick":
				var input = session.world_input
				if not is_instance_valid(input) or not is_instance_valid(input.key_bindings) or input.tab:
					_fail("Expected world input with Tab released")
					return
				if not _check_highlight_style(false): return
				_pointer_block = input.extra_pointer_block
				_checking_glow = true
				_glow_input = weakref(input)
				input.extra_pointer_block = _glow_block
				result.visits[0].highlights = {"picked": _target}
				_glow_frames = 0
				_ready_at = Time.get_ticks_msec()
				_advance("hover", 10)
				return
			if _checking_glow:
				if not is_instance_valid(session.world_input) or _glow_input.get_ref() != session.world_input \
						or session.world_input.extra_pointer_block != _glow_block:
					_fail("Lost exclusive pointer ownership during the highlight check")
					return
				var registry = session.registry
				var selection = registry.native_highlight
				var state: Dictionary = renderer.stats()
				var glow_error := glow_owner_error(state, int(result.visits[0].worldScene))
				if not glow_error.is_empty():
					_fail(glow_error)
					return
				if registry.native_owners.get(_target) != _target_owner or not registry.target_reveal_admitted(_target, _target_owner):
					_fail("Highlight target is no longer the disclosed placeable")
					return
				var keys = session.world_input.key_bindings
				var glow: Dictionary = state.glow
				var evidence: Dictionary = result.visits[0].highlights
				evidence.scene = state.worldScene
				evidence.detached = true
				if step == "outline" or step == "restore glow":
					registry.mark([_target], _target, false)
					if not renderer.owns_glow(_target) or selection.hovered != _target or glow.roots != 1 or glow.claims != 1:
						return
					if step == "outline":
						if not glow.outline or glow.quads != 0: return
						evidence.outline = glow
						if not _check_highlight_style(false): return
						_advance("restore glow", 10)
					else:
						if glow.outline or glow.quads <= 0: return
						evidence.restored = glow
						_advance("clear hover", 10)
					return
				if step == "hover" or step == "tab":
					var tab := step == "tab"
					if not tab: registry.mark([_target], _target, false)
					var valid: bool = glow.resident and glow.texture == "fxpa_dot02" and glow.quads > 0
					if tab:
						valid = valid and glow.roots >= 2 and renderer.matches_tab(selection.tab_members, int(glow.roots)) \
								and keys.highlight_policy.refresh > 0 and selection.hovered == -1
						if not valid:
							evidence.tabPending = {"roots":glow.roots, "quads":glow.quads, "members":selection.tab_members.size(),
									"hovered":selection.hovered, "refresh":keys.highlight_policy.refresh, "held":session.world_input.tab,
									"focused":session.root.has_focus(), "blocked":keys.blocked(),
									"matched":renderer.matches_tab(selection.tab_members, int(glow.roots))}
						else: evidence.erase("tabPending")
					else:
						valid = valid and glow.roots == 1 and renderer.owns_glow(_target) and selection.hovered == _target \
								and is_finite(glow.axis) and glow.axis > 0
						# Compare the same stationary placeable across distinct presented frames.
						# A new root or mesh count cannot count as a pulse.
						if not valid or _glow_frames == 0 or evidence.axisFirst.quads != glow.quads:
							evidence.erase("axisChanged")
							if valid:
								evidence.axisFirst = {"axis":glow.axis,"quads":glow.quads,"present":state.presents}
						elif state.presents > evidence.axisFirst.present and not is_equal_approx(glow.axis, evidence.axisFirst.axis):
							evidence.axisChanged = {"axis":glow.axis,"quads":glow.quads,"present":state.presents}
					_glow_frames = _glow_frames + 1 if valid else 0
					if _glow_frames < 6 or Time.get_ticks_msec() - _ready_at < 1250: return
					if not tab and not evidence.has("axisChanged"):
						_fail("No change in the native glow axis at a fixed hover")
						return
					evidence[step] = glow
					_glow_frames = 0
					if not tab and result.functional_only:
						if not _check_highlight_style(true): return
						_advance("outline", 10)
						return
					if tab:
						keys.apply_highlight(keys.highlight_policy.key(false, Time.get_ticks_msec(), keys.TooltipPreferences.doubletap_ms))
					_advance("clear " + step, 10)
					return
				if step == "clear hover": registry.mark([], -1, false)
				var clear: bool = glow.claims == 0 and glow.roots == 0 and glow.quads == 0 and selection.hovered == -1 and selection.tab_members.is_empty()
				_glow_frames = _glow_frames + 1 if clear else 0
				if _glow_frames < 3: return
				if step == "clear hover":
					_glow_frames = 0
					_ready_at = Time.get_ticks_msec()
					_advance("tab", 10)
					keys.apply_highlight(keys.highlight_policy.key(true, Time.get_ticks_msec(), keys.TooltipPreferences.doubletap_ms))
					return
				evidence.cleared = true
				_restore_input()
				_examines = int(ui.stats.examines)
				if result.functional_only and result.endpoint == "127.0.0.1:5135" \
						and OS.get_environment("NWNANALOG_ALLOY_HUD_CHECK") == "1":
					_advance("action menus", 55)
					var issue: String = await preload("res://tools/alloy/hud_tooltip_check.gd").action_menus(self, world, result.visits[0], _target)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
				else:
					session.hud.inspect_entity(_target)
				_advance("examine", 15)
				return
			if int(ui.stats.examines) <= _examines or not ui.examine.is_visible_in_tree(): return
			var examined := int(ui.examine.state.get("targetId", -1))
			if examined != _target:
				_fail("The examine response was for a different object")
				return
			if step == "examine":
				if result.visits[0].has("actionMenus") and (ui.desktop.radial_active() or renderer.stats().inventory.menu != null):
					_fail("CX retained the menu after Examine")
					return
				result.visits[0].interaction = {"picked": _target, "examined": examined, "resident": true}
				_ready_at = Time.get_ticks_msec()
				_advance("examine visible", 10)
				return
			if Time.get_ticks_msec() - _ready_at < 1500: return
			_advance("examine close", 15)
			result.visits[0].examineView = {}
			var examine_issue: String = await preload("res://tools/alloy/examine_check.gd").close(
					self, world, result.visits[0], "placeable", _target, result.visits[0].examineView,
					preload("res://tools/alloy/hud_tooltip_check.gd")._button)
			if session.closing or not is_processing(): return
			if not examine_issue.is_empty():
				_fail(examine_issue)
				return
			_target_owner = null
			if not await _check_map(result.visits[0]): return
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_TAB_FRAME_CHECK") == "1" \
					and OS.get_environment("NWNANALOG_ALLOY_TAB_TARGET_CHECK") == "1":
				_advance("CX departure target", 15)
				var issue: String = await preload("res://tools/alloy/tab_frame_check.gd").leaving(self, world, result.visits[0])
				if session.closing or not is_processing(): return
				if not issue.is_empty():
					_fail(issue)
					return
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_FLIGHT_STATE_CHECK") == "1":
				_advance("CX free camera departure", 15)
				var issue: String = await preload("res://tools/alloy/free_camera_check.gd").depart(self, world, result.visits[0])
				if session.closing or not is_processing(): return
				if not issue.is_empty():
					_fail(issue)
					return
			_advance("trigger", 15)
		"trigger":
			if result.visits[0].has("flightDeparture") and not renderer.free_active():
				_fail("CX free camera ended before the outgoing exit")
				return
			if not is_instance_valid(session.transition_targets): return
			for id in session.transition_targets.objects:
				var entity: Dictionary = session.registry.entities.get(id, {})
				if int(entity.get("type", -1)) != 7: continue
				# Probe through CX's current walk point even for an off-camera exit.
				# The server receipt must match the point used by the real click.
				var destination: Array = session.transition_walk_point(id, entity)
				if not session.registry.alloy_pointer_bound or destination.size() != 3:
					_fail("Missing Alloy transition picker or approach point")
					return
				var point := Vector3(destination[0], destination[1], destination[2])
				var segment := PackedVector3Array([point + Vector3(0, 0, 1), point + Vector3(0, 0, 0.025)])
				var hit: Dictionary = session.registry.pick_from_segment(segment, -1)
				if session.registry.alloy_ground_pending: return
				if hit.get("id", -1) != id or not is_same(hit.get("entity"), entity):
					_fail("CX did not hit the live exit %s at %s (got %s)" % [id, point, hit.get("id", -1)])
					return
				if renderer.functional_check:
					var samples := DenseTarget.exit_hover(session.transition_targets, hit,
							session.world_input.hover_presentation, renderer.stats)
					if samples.is_empty():
						_fail("CX exit hover did not follow the current disclosure")
						return
					result.visits[0].exitHover = samples
				if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_INTERACT_CHECK") == "1":
					_advance("CX transition", 45)
					var issue: String = await preload("res://tools/alloy/interact_check.gd").transition(self, session.world, result.visits[0], id)
					if session.closing or not is_processing(): return
					if not issue.is_empty():
						_fail(issue)
						return
					result.visits[0].pointerDestination = result.visits[0].interactTransition.pointerPoint
					destination = result.visits[0].interactTransition.lastWalkPoint
				else:
					var before := int(session.report.get("pointer_commands", 0))
					hit.double_click = true
					if not session.world_action(hit) or int(session.report.get("pointer_commands", 0)) != before + 1:
						_fail("Area trigger click was rejected")
						return
				result.visits[0].trigger = hit.id
				result.visits[0].trigger_pick = {"id": hit.id, "destination": destination.duplicate()}
				_traveling = true
				if OS.get_environment("NWNANALOG_ALLOY_CHAT_CHECK") == "1":
					var proof: Dictionary = result.visits[0].chatInput
					proof.travelFocus = int(session._alloy_renderer.stats().chat.focusEvents) + 1
					preload("res://tools/alloy/chat_check.gd")._key(session.root, KEY_ENTER)
					proof.travelTyping = session.gameplay_ui.chat.keyboard
					if not proof.travelTyping:
						_fail("No active chat editor before travel")
						return
				_advance("travel", 90)
				return
		"disconnect":
			if not menu.modal_lease.admits() or lobby.state.get("phase") != "playing": return
			if result.visits.size() == 1 and result.visits[0].get("travel", {}).has("flightDeparture") and not renderer.free_active():
				_fail("Free camera stopped before disconnect")
				return
			_advance("return to menu")
			menu.choose("disconnect", false)
		"return to menu":
			if lobby.state.get("phase") != "menu" or lobby.state.get("busy", false): return
			if is_instance_valid(session.world) or not is_instance_valid(menu.pregame) or not is_instance_valid(menu.pregame.main) or not menu.pregame.main.is_visible_in_tree(): return
			if result.visits.size() == 1 and result.visits[0].get("travel", {}).has("flightDeparture"):
				var prior: Dictionary = result.visits[0].travel
				var flight: Dictionary = prior.flightDeparture
				if not renderer._free_camera.is_empty() or renderer._free_previous_mode >= 0 or renderer._follow_ready \
						or not session.alloy_free_camera_inputs(prior.connection, prior.epoch, flight.player, flight.lifetime).is_empty():
					_fail("CX retained a free camera owner on disconnect")
					return
				flight.success = true
			# The returned menu already owns its own catalog and surface. Verify the
			# exact retirement boundary before these new resources were admitted.
			var current: Dictionary = renderer.retired_stats()
			if current.is_empty() or current.get("transparent_bg", true) or not session.root.transparent_bg:
				_fail("No confirmed handoff from the retired world to CX pre_main")
				return
			if current.transitionCount != 0:
				_fail("CX retained an area trigger on disconnect")
				return
			if current.environmentMap != "NONE (unarmed)":
				_fail("CX retained the area environment map on disconnect")
				return
			if current.get("streamingBar") != null:
				_fail("The previous area kept its CX streaming observation")
				return
			var retired_stream: Dictionary = current.streaming
			if current.textures != 0 or current.textureReferences != 0 or retired_stream.inFlight != 0 \
					or retired_stream.receipts != 0 or retired_stream.residentBytes != 0 or retired_stream.idleBytes != 0:
				_fail("CX texture owners, jobs or bytes survived disconnect " + str(retired_stream))
				return
			if current.get("partyPanel") != null or current.get("quickbar") != null \
					or current.get("optionsPanel") != null or current.get("desktopNotices") != null:
				_fail("CX still has a HUD panel after area retirement")
				return
			if current.get("spells") != null:
				_fail("The retired CX spellbook is still bound")
				return
			if current.get("weather") != null:
				_fail("The retired CX weather source is still bound")
				return
			if current.get("interact") != null or current.interactSession:
				_fail("The retired CX interaction source is still bound")
				return
			var noise: Dictionary = current.waterNoise
			if (session._alloy_renderer.area_clock_version == 18 and noise.shinyBound) \
					or noise.shiny or noise.asked or noise.id != 0 or noise.image != 0 or noise.resident or noise.failed:
				_fail("CX retained the retired water texture " + str(noise))
				return
			if current.get("catalog") != null:
				_fail("The retired session catalog is still bound")
				return
			if int(current.actors) != 0 or int(current.pieces) != 0 or int(current.actorParts) != 0 \
					or int(current.plt) != 0 or renderer.actor_count() != 0:
				_fail("Alloy retained creatures or PLT textures across the disconnect")
				return
			# CX's castLive records the device's first successful cast. Only
			# scene data, atlas reads and per-area cascade receipts must retire.
			var grass: Dictionary = current.grass
			if grass.active or grass.materials or grass.held or grass.pending or grass.ready or grass.classified \
					or grass.enrolled or grass.aabbEnrolled or grass.drawn or grass.patches or grass.faces or grass.resident or grass.cards \
					or grass.near or grass.far or grass.ground or grass.casters or grass.cascadeMask \
					or grass.sampledMask or grass.reuseFrames:
				result.retired_grass = current.grass
				_fail("Grass data outlived the Alloy area")
				return
			if current.lights != 0 or current.localLights != 0 or current.placeableLights != 0 or current.shadowLights != 0 \
					or current.shadows.boundMaps != 0 or current.shadows.currentBound != 0 or current.shadows.departing != 0 \
					or current.shadows.framesAtBudget != 0 or current.shadows.framesWithDepartures != 0 \
					or current.shadows.warming or current.shadows.boundsWaits != 0 \
					or current.shadows.gatherActive or current.shadows.staged or current.shadows.casters \
					or current.shadows.movingPages or current.shadows.queuedViews or current.shadows.bakedViews \
					or current.shadows.cascades != 0 or current.shadows.sunFrames != 0 or current.shadows.sunViews != 0:
				_fail("Alloy retained lights from the previous visit")
				return
			if current.get("combatTextActive", true) or current.get("combatText") != null:
				_fail("Combat text service outlived its CX area")
				return
			if current.get("nameplatesActive", true) or current.get("nameplates") != null:
				_fail("Nameplate service outlived its CX area")
				return
			if int(current.props) != 0 or int(current.propParts) != 0 or renderer.prop_count() != 0:
				_fail("Alloy retained objects from the previous visit")
				return
			var combat_trial: bool = result.get("kind") == "combat-text"
			var expected_retired: int = 1 if combat_trial else result.visits.size() + 1 + int(result.has("item_visit")) + int(result.has("school_visit"))
			if current.surfaceVisible or int(current.poseOwners) != 0 or int(current.generation) != -1 or int(current.retired) != expected_retired:
				_fail("Previous area was not retired")
				return
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_CHAT_CHECK") == "1":
				# A later chat begin can close an old view. Observe both owners before rejoin.
				var menu_state: Dictionary = renderer.stats()
				if current.get("chat", false) != null or menu_state.get("chat", false) != null:
					_fail("Missing CX chat release at area retirement or menu return")
					return
				if not result.has("item_visit") and not result.has("school_visit"):
					var last_visit: Dictionary = result.visits.back()
					var departed: Dictionary = last_visit.get("travel", last_visit)
					if not departed.has("chatInput") or departed.retired + 1 != current.retired:
						_fail("CX chat release did not match the departing visit")
						return
					departed.chatInput.releasedAt = int(current.retired)
			if renderer.functional_check and OS.get_environment("NWNANALOG_ALLOY_DEVICE_CHECK") == "1":
				var device: Dictionary = current.device
				if device.connection != -1 or device.properties or device.received or device.held or device.enforced:
					_fail("Retired server retained CX state")
					return
				if result.visits.size() < 2 and OS.get_environment("NWNANALOG_ALLOY_POLICY_CHECK") != "":
					var path := OS.get_environment("NWNANALOG_ALLOY_RELAY_READY")
					if not path.is_empty():
						# The supervisor removes the old receipt before opening
						# the second relay. A new file can still be empty here.
						var receipt_file := FileAccess.open(path, FileAccess.READ)
						if receipt_file == null: return
						var line := receipt_file.get_as_text()
						receipt_file.close()
						if not line.ends_with("\n"): return
						var parsed := JSON.new()
						if parsed.parse(line) != OK or not parsed.data is Dictionary or parsed.data.get("endpoint") != "127.0.0.1:5135":
							_fail("Invalid private policy relay receipt")
							return
						if parsed.data.get("admission") != 2: return
			if not combat_trial and result.visits.size() < 2:
				_advance("main menu")
				return
			if _check_school and _character != FIGHTER:
				_character = FIGHTER
				_advance("main menu")
				return
			if _check_item_spells and _character != CLERIC:
				_character = CLERIC
				_advance("main menu")
				return
			if result.has("rootCanvas"):
				RenderingServer.frame_post_draw.disconnect(_inspect_canvas)
				var stages: Dictionary = result.rootCanvas
				if stages.get("local tools",true) or stages.get("menu mouse overlay",true) \
						or stages.get("walk",true) or stages.get("DM name editor",true) or stages.get("orbit",true):
					_fail("Unexpected or unobserved Godot canvas ownership " + str(stages))
					return
			if result.has("transfer"):
				RenderingServer.frame_post_draw.disconnect(_observe_transfer)
				if result.has("transferRecovery") and result.transferRecovery.size() != 2:
					_fail("Missing manifest cancel or failed download cancellation")
					return
				if OS.get_environment("NWNANALOG_TRANSFER_TRIAL") == "1" and not result.transfer.values().any(
						func(item): return item.kind == "download" and item.retired and item.total == 13 and item.bytes > 0 and item.pick == 1):
					_fail("No admitted CX transfer with live server counts")
					return
			result.final = current
			result.success = true
			_advance("disconnected")
			set_process(false)
			session.shutdown()
