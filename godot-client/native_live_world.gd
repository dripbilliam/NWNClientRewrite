extends SceneTree
# Live original campaign rendering. The loopback peer supplies decoded protocol
# state only; native catalogs select/read/prepare every presented game asset.
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const SessionCatalog=preload("res://systems/native_data/session_catalog.gd")
const World=preload("res://systems/native_render/live_world_pending_appearances.gd")
const Frames=preload("res://systems/bridge_frames.gd")
const AreaEnvironment=preload("res://systems/area_environment.gd")
const CameraController=preload("res://systems/camera_controller.gd")
const CreatureFields=preload("res://systems/native_data/combat_actor.gd")
const Lights=preload("res://systems/native_render/model_light_budget.gd")
const Registry=preload("res://systems/native_render/door_entity_registry.gd")
const Hud=preload("res://systems/native_hud.gd")
const InputOwner=preload("res://systems/world_input.gd")
const GameplayUi=preload("res://systems/native_gameplay_ui.gd")
const Keyboard=preload("res://systems/native_keyboard.gd")
const FrameProfile=preload("res://systems/native_render/frame_profile.gd")
const ProtocolProfileLabels=preload("res://systems/native_render/protocol_profile_labels.gd")
const CameraObservation=preload("res://systems/native_render/camera_observation.gd")
const WorldRetirement=preload("res://systems/native_render/world_retirement.gd")
const RenderPool=preload("res://systems/native_render/resource_pool.gd")
const Interaction=preload("res://systems/native_interaction_policy.gd")
var render_pool:=RenderPool.new()
var peer:=StreamPeerTCP.new()
var protocol_output=preload("res://systems/native_protocol_output.gd").new()
var creation_runtime=preload("res://systems/native_data/creation_runtime_trace.gd").new()
var frames:=Frames.new()
var args: Dictionary={}
var ticket: Dictionary={}
var catalog=Catalog.new()
var catalog_loader
var catalog_loading:=false
var _module_resource_assert_observer: Callable
var resource_recordings: Array=[]
var world
var environment
var sky_boxes_enabled := true
var gamma_controller
var native_output
var native_output_settings: Dictionary={}
var camera: Camera3D
var _custom_renderer: Node
var _alloy_renderer: Node
var controller
var registry
var transition_targets
var hud
var world_input
var gameplay_ui
var _look_selector_id := 0
var _look_controlled := -1
var _look_hovered := -1
var _look_speaker := -1
var _look_speaking: Array = []
var _look_speech_marks: Dictionary = {}
var _look_speech_epoch := 0
const StockMovementSequence = preload("res://systems/native_data/stock_movement_sequence.gd")
const MovementMotion = preload("res://systems/network_motion.gd")
const MovementPreview = preload("res://systems/native_data/drive_preview.gd")
const StockClickRegion = preload("res://systems/native_data/stock_click_region.gd")
const StockGroupSelection = preload("res://systems/native_data/stock_group_selection.gd")
var stock_group_selection := StockGroupSelection.new()
var stock_click_region := StockClickRegion.new()
var keyboard
var walkmesh_registered:=false
var interactive:=false
var module_name:="Prelude"
var server_label:="LOCAL"
var presentation_stats: Dictionary={}
var stats_at:=0
var preview_captured:=false
var frame_profile
var runtime_feature_report=preload("res://systems/native_render/native_feature_report.gd").new()
var world_retirement
var data_retirement
var prepared_write_session_lease:=false
var loading_screen
var model_pipeline_warmup
var glow_pipeline_warmup
var camera_memory: Dictionary={}
var active_camera_mode:=1
var last_non_driving_camera_mode:=1
var camera_edge_turning:=false
var camera_turn_speed:=CameraController.DEFAULT_TURN_SPEED
var camera_wheel_sensitivity:=CameraController.DEFAULT_WHEEL_SENSITIVITY
var camera_limits:=CameraController.Bounds.DEFAULTS.duplicate()
var dialog_zoom:=true
var invert_shift_walk:=false
var pending_camera_constraints: Array[Dictionary]=[]
var camera_cutscene:=false
var host: Node3D
var screen_capture=preload("res://systems/native_screen_capture.gd").new()
var label: Label
var authenticated:=false
var closing:=false
var finish_acknowledged:=false
var _native_entry_snapshot: Dictionary={}
const ENTRY_PLAYER_ARRIVAL_LIMIT := 16
var _entry_player_arrival: Dictionary = {}
var _entry_ready_write_fences: Array[Dictionary] = []

func entry_player_arrival(connection: Variant, generation: int, area_id: int) -> Dictionary:
	if connection == null or generation < 0 or area_id < 0:
		return {}
	if not _entry_player_arrival.is_empty() and _entry_player_arrival.connection == connection \
			and _entry_player_arrival.generation == generation and _entry_player_arrival.area_id == area_id:
		return _entry_player_arrival
	_entry_player_arrival = {"connection": connection, "generation": generation, "area_id": area_id, "clock": "godot-ticks-usec"}
	var receipts: Array = report.get("entry_player_arrivals", [])
	receipts.append(_entry_player_arrival)
	if receipts.size() > ENTRY_PLAYER_ARRIVAL_LIMIT:
		receipts.pop_front()
	report.entry_player_arrivals = receipts
	return _entry_player_arrival

func _entry_ready_enqueued(value: Dictionary) -> void:
	var receipt := entry_player_arrival(native_text_connection(), int(value.generation), int(value.areaId))
	if receipt.is_empty() or receipt.has("area_ready_enqueued_usec"):
		return
	receipt.area_ready_enqueued_usec = Time.get_ticks_usec()
	if _entry_ready_write_fences.size() < ENTRY_PLAYER_ARRIVAL_LIMIT:
		# A later adjacent observation cannot replace any frame before this
		# non-coalescible control frame. Its last queued byte is now fixed.
		_entry_ready_write_fences.append({"receipt": receipt,
			"last_byte": int(protocol_output.stats.bytes_sent) + protocol_output.queued_bytes})

func _entry_ready_write(bytes: PackedByteArray) -> Array:
	var result := peer.put_partial_data(bytes)
	_note_entry_ready_bytes(int(result[1]))
	return result

func _note_entry_ready_bytes(accepted: int) -> void:
	if accepted <= 0:
		return
	var sent := int(protocol_output.stats.bytes_sent) + accepted
	while not _entry_ready_write_fences.is_empty() and sent >= int(_entry_ready_write_fences[0].last_byte):
		var fence: Dictionary = _entry_ready_write_fences.pop_front()
		fence.receipt.area_ready_written_usec = Time.get_ticks_usec()

static func entry_player_has_model(object: Dictionary, id: int, area_id: int) -> bool:
	if id < 0 or object.get("id") != id or object.get("objectType") != 5 or object.get("areaId") != area_id or object.get("replicationRemoved", false):
		return false
	var appearance: Variant = object.get("appearance")
	var state: Variant = object.get("replicated")
	if not appearance is Dictionary or not state is Dictionary:
		return false
	var appearance_id: Variant = appearance.get("appearance")
	if not (appearance_id is int or appearance_id is float) or not is_finite(float(appearance_id)) or float(appearance_id) != floorf(float(appearance_id)):
		return false
	var position: Variant = state.get("position")
	if not position is Array or position.size() < 3:
		return false
	for axis in 3:
		if not (position[axis] is int or position[axis] is float) or not is_finite(float(position[axis])):
			return false
	return true

func native_entry_snapshot_allowed(_message: Dictionary) -> bool:return true
func complete_native_entry_loading(load_errors: Array) -> void:
	if not is_instance_valid(world):return
	var current: bool=not world.closed and not world.retiring and world.generation==epoch and is_instance_valid(loading_screen) and loading_screen.epoch==epoch
	var load_valid: bool=current and load_errors.is_empty()
	var keep_publication_hold: bool=load_valid and loading_screen.blocks_input()
	if world.has_meta("native_entry_publication_hold") and not keep_publication_hold:
		world.remove_meta("native_entry_publication_hold")
	if not load_valid:return
	var entry_loading: bool=world.get_meta("native_entry_loading",false)
	if not entry_loading and not world.has_meta("native_entry_playable_receipt"):return
	if not loading_screen.world_ready():return
	if entry_loading:
		# The player/camera milestones are ready. Continue filling the scene behind
		# the remaining minimum display interval with the existing entry allowance.
		if keep_publication_hold:world.set_meta("native_entry_publication_hold",true)
		world.set_meta("native_entry_loading",false)
	if loading_screen.blocks_input():return
	var owner: Array=world.get_meta("native_entry_playable_receipt",[])
	if owner.is_empty():return
	world.remove_meta("native_entry_playable_receipt")
	if owner[0]!=native_text_connection():return
	for entry in report.get("entry_commit_entries",[]):
		if int(entry.generation)!=epoch or int(entry.area_id)!=world.area_id or not is_same(entry.get("renderer"),owner[1]):continue
		if not entry.has("first_playable_ms"):
			entry.connection=owner[0]
			entry.first_playable_ms=(Time.get_ticks_usec()-int(entry.started_us))/1000.0
		return
func entry_entities_complete() -> bool:
	if not world.base_scenery_population_known or world.base_scenery_progress_dirty or not world.object_visuals_complete():return false
	# Counts match before a replacement necessarily installs its new key.
	for id in world.desired:
		if world.installed.get(id)!=world.desired[id].key:return false
	return true
func update_native_publication_loading(load_errors: Array) -> void:
	if not is_instance_valid(world) or not world.get_meta("native_publication_loading",false):return
	if world.closed or world.retiring or world.generation!=epoch or not load_errors.is_empty():
		world.set_meta("native_publication_loading",false);return
	if world.get_meta("native_entry_loading",false) or not world.base_scenery_population_known or world.base_scenery_progress_dirty:return
	# These counters are maintained at receive and publication boundaries.
	# Once the remaining scenery drains, ordinary arrivals use the normal budget.
	var progress: Dictionary=world.base_scenery_progress_counts
	var pending:=int(progress.expected)-int(progress.resolved)-int(progress.failed)-int(progress.unresolved_static)
	if pending<=0:
		world.set_meta("native_publication_loading",false);return
	if world.get_meta("native_publication_pending",0)!=pending:
		world.set_meta("native_publication_pending",pending)
	var budget:=render_pool.scenery_budget_for_pending(pending)
	if world.get_meta("native_publication_scenery_budget_us",0)!=budget:
		world.set_meta("native_publication_scenery_budget_us",budget)
func native_entry_snapshot_current(state: Dictionary) -> bool:
	return not closing and initialized and is_same(_native_entry_snapshot,state) and native_entry_snapshot_allowed(state.message)
func begin_native_entry_snapshot(message: Dictionary) -> bool:
	if not initialized or not _native_entry_snapshot.is_empty() or int(message.generation)==epoch or int(message.generation)<epoch or str(message.data.get("bridgeMode","full"))!="full":return false
	_native_entry_snapshot={"message":message,"phase":"capture","new_world":null,"previous_mode":Node.PROCESS_MODE_INHERIT,"renderer_done":false,"phase_us":{},"maximum_unit_us":0,"overruns":{}}
	creation_trace("snapshot:received");creation_trace("snapshot:transition-begin")
	return true
func cancel_native_entry_snapshot() -> void:
	var state: Dictionary=_native_entry_snapshot;_native_entry_snapshot={}
	if not state.is_empty() and is_instance_valid(state.get("new_world")):
		state.new_world.set_meta("native_publication_loading",false)
		if state.new_world.has_meta("native_entry_publication_hold"):state.new_world.remove_meta("native_entry_publication_hold")
		state.new_world.cancel_received_snapshot()
		# Lifecycle reset/replacement retires this unpublished owner. Never
		# activate a cancelled partial entry scene.
		state.new_world.process_mode=Node.PROCESS_MODE_DISABLED
func _native_entry_next(state: Dictionary,phase: String) -> void:
	if native_entry_snapshot_current(state):state.phase=phase
func advance_native_entry_snapshot(deadline_usec: int) -> Dictionary:
	var began:=Time.get_ticks_usec();var units:=0;var maximum:=0;var overruns: Dictionary={}
	while not _native_entry_snapshot.is_empty() and Time.get_ticks_usec()<deadline_usec:
		var state: Dictionary=_native_entry_snapshot
		if not native_entry_snapshot_current(state):cancel_native_entry_snapshot();return {"done":true,"cancelled":true}
		var phase: String=state.phase;var unit_began:=Time.get_ticks_usec()
		_native_entry_snapshot_unit(state,deadline_usec);units+=1
		var elapsed:=Time.get_ticks_usec()-unit_began
		maximum=maxi(maximum,elapsed);state.maximum_unit_us=maxi(int(state.maximum_unit_us),elapsed)
		state.phase_us[phase]=int(state.phase_us.get(phase,0))+elapsed
		if Time.get_ticks_usec()>deadline_usec:
			overruns[phase]=Time.get_ticks_usec()-deadline_usec
			state.overruns[phase]=maxi(int(state.overruns.get(phase,0)),Time.get_ticks_usec()-deadline_usec)
	return {"done":_native_entry_snapshot.is_empty(),"cancelled":false,"units":units,"elapsed_us":Time.get_ticks_usec()-began,"maximum_unit_us":maximum,"overruns":overruns}
func _native_entry_snapshot_unit(state: Dictionary,deadline_usec: int) -> void:
	var message: Dictionary=state.message;var data: Dictionary=message.data
	match str(state.phase):
		"capture":
			gameplay_ui.set_gameplay_visible(false)
			if not native_entry_snapshot_current(state):return
			if is_instance_valid(world):
				report.retired_areas=report.get("retired_areas",[]);report.retired_areas.append(world.snapshot());camera_memory=controller.remembered_pose()
			_native_entry_next(state,"retire")
		"retire":
			if is_instance_valid(keyboard):keyboard.stop(false);keyboard.queue_free()
			for owned in [world_input,hud,registry]:
				if is_instance_valid(owned):owned.process_mode=Node.PROCESS_MODE_DISABLED;owned.queue_free()
			if is_instance_valid(world):
				state.controlled_loops = world.effects.controlled_loops_for_travel()
				carry_area_audio_for_transition(world, int(message.generation))
				native_scene_retiring(world)
				world_retirement.retire(world)
			if is_instance_valid(environment):environment.queue_free()
			_native_entry_next(state,"open")
		"open":
			if is_instance_valid(controller): controller.clear_dialog_camera()
			epoch=int(message.generation);acknowledged=-1;initial_controlled=null;entry_camera=preload("res://systems/native_render/entry_camera.gd").new();walkmesh_registered=false;presentation_stats={};stats_at=0
			loading_screen.begin(epoch,str(data.area.get("resRef",module_name)),data.get("entry",{}),int(data.get("module",{}).get("officialCampaign",0)))
			if not native_entry_snapshot_current(state):return
			world=World.new();state.new_world=world;state.previous_mode=world.process_mode;world.process_mode=Node.PROCESS_MODE_DISABLED
			world.set_meta("native_entry_loading",true);world.set_meta("native_entry_commit_pending",true)
			state.playable_connection=native_text_connection()
			if render_pool.scenery_publication_budget_us>render_pool.publication_budget_us:world.set_meta("native_publication_loading",true)
			world.tile_borders_enabled=native_tile_borders_enabled();world.set_meta("native_enhanced_lighting",render_pool.native_lighting)
			world.render_cloaks_query=native_render_cloaks_enabled
			configure_stock_shader_quality_world(world)
			configure_stock_model_lod_world(world)
			if render_pool.native_surface_output:world.set_meta("native_surface_output",true)
			configure_area_audio_transition(world)
			world.entry_prefetch_enabled=args.get("entry-prefetch","")!="false";world.minutes_per_hour=int(data.get("module",{}).get("minutesPerHour",5));world.use_skeleton=args.get("skeleton","")=="true"
			host.add_child(world)
			world.open(catalog,data.area,epoch,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))),render_pool,data.get("entry",{}))
			bind_area_tile_lights()
			if is_instance_valid(world.particle_stream_group):
				world.particle_stream_group.prepare_lit_pipeline_during_loading(loading_screen, epoch)
			if not native_entry_snapshot_current(state):return
			native_material_policy_ready();_native_entry_next(state,"camera")
		"camera":
			if camera==null:
				camera=Camera3D.new();host.add_child(camera);camera.near=0.1;camera.far=150;camera.current=true;camera.position=Vector3(0,15,15)
				if not is_instance_valid(_alloy_renderer): gamma_controller.attach(camera)
				controller=CameraController.new();host.add_child(controller);controller.configure(camera,Vector3.ZERO)
				configure_camera_preferences()
			controller.keyboard_pan=false;_native_entry_next(state,"registry")
		"registry":
			registry=Registry.new()
			if is_instance_valid(_alloy_renderer): _alloy_renderer.bind_camera(camera, registry, world)
			host.add_child(registry);gameplay_ui.world_camera=camera;gameplay_ui.world_registry=registry
			configure_world_highlights()
			gameplay_ui.world_camera_yaw=func():return controller.follow_state.quaternion_yaw(controller.follow_state.state.quaternion) if controller.follow_state!=null else NAN
			transition_targets=preload("res://systems/native_render/transition_targets.gd").new();world.add_child(transition_targets);transition_targets.configure(registry,world.area_id)
			hud=Hud.new();host.add_child(hud)
			_configure_world_hud()
			hud.instructions.text="Middle drag: orbit · wheel: zoom\nW/S: forward/back · A/D: turn · Q/E: strafe\nShift: walk · left click: move, talk, use or pick up\nHold Tab: highlights · right click: examine\nFull gameplay menus and effects pending."
			hud.examine_requested.connect(func(id):send({"kind":"examine","generation":epoch,"areaId":world.area_id,"targetId":id}))
			_native_entry_next(state,"input")
		"input":
			world_input=InputOwner.new();host.add_child(world_input)
			_configure_world_input()
			world_input.left_click_exclusion=pointer_click_excluded_actor
			world_input.ground_miss=project_missed_ground_click
			var hover=preload("res://systems/native_render/world_hover_presentation.gd").new();world.add_child(hover);hover.configure(world,registry);world_input.hover_presentation=hover.select
			world_input.extra_pointer_block=func(point):return native_snapshot_transition_waiting() or alloy_entry_blocks_input() or gameplay_ui.blocks_pointer(point)
			world_input.context_action=gameplay_ui.desktop.open_radial;world_input.cursor_action=gameplay_ui.mouse_cursor.world_pointer
			world.instance_ready.connect(instance_ready)
			world.whirlwind_feedback.connect(receive_whirlwind_feedback)
			world.instance_state_changed.connect(func(id,source):instance_ready(id,source,world.instances[id]))
			world.instance_removed.connect(func(id):
				registry.clear_tab_reveal(id)
				if registry.forget_entity(id):hud.queue_refresh_entities())
			keyboard=Keyboard.new();host.add_child(keyboard);keyboard.context_query=keyboard_context;keyboard.transmit=send_drive_command if is_instance_valid(_alloy_renderer) else player_command;keyboard.predict=world.preview_drive;keyboard.end_prediction=world.end_drive
			if is_instance_valid(_alloy_renderer): _alloy_renderer.bind_drive(keyboard)
			else: keyboard.set_camera_controller(controller)
			if native_text_connection() != null: keyboard.reserve_stock_sequence = reserve_stock_move_sequence
			keyboard.ready_waypoint_ground = stock_ready_waypoint_ground
			keyboard.ready_waypoint_target = stock_ready_waypoint_target
			gameplay_ui.key_bindings.set_highlight_suppressed(camera_cutscene)
			keyboard.set_key_bindings(gameplay_ui.key_bindings);world_input.set_key_bindings(gameplay_ui.key_bindings);controller.set_key_bindings(gameplay_ui.key_bindings)
			keyboard.set_frame_input_admission(bool(ProjectSettings.get_setting("nwn/private/keyboard_frame_admission",true)))
			_install_native_point_shadow_budget()
			_native_entry_next(state,"environment")
		"environment":
			configure_area_environment()
			_native_entry_next(state,"header")
		"header":
			report.environment_accepted=publish_area_environment(data,int(message.generation))
			if not native_entry_snapshot_current(state):return
			if is_instance_valid(world.placeable_lights):world.placeable_lights.receive_area(data.area.get("placeableLights",[]))
			_native_entry_next(state,"renderer_begin")
		"renderer_begin":
			var metadata: Dictionary=snapshot_metadata if not snapshot_metadata.is_empty() and is_same(snapshot_metadata_objects,data.objects) else {}
			registry.set_hilite_controlled_id(int(data.controlledId))
			if not world.begin_received_snapshot(data.objects,int(data.controlledId),metadata):
				# Fresh-entry admission is deliberately narrow. Never silently
				# resume a rejected partial world through a different algorithm.
				fail("Native entry world rejected cooperative full boundary");return
			_native_entry_next(state,"renderer")
		"renderer":
			var result: Dictionary=world.advance_received_snapshot(deadline_usec)
			state.renderer_receipt=result
			if result.get("cancelled",false):cancel_native_entry_snapshot();return
			if result.get("done",false) and native_entry_snapshot_current(state):
				# The session report embeds this exact renderer receipt in the
				# serial-bearing entry row. Generations can repeat on reconnect.
				world.effects.accept_controlled_loops(state.get("controlled_loops", {}))
				world.set_meta("native_entry_playable_receipt",[state.playable_connection,result])
				state.renderer_done=true;_native_entry_next(state,"ui")
		"ui":
			gameplay_ui.set_world(epoch,world.area_id,int(data.controlledId),data.objects,data.get("inventory",{}),data)
			_native_entry_next(state,"wind_voice")
		"wind_voice":
			if is_instance_valid(world.point_wind):world.point_wind.set_area(data.area.get("fields",{}))
			if data.get("ui",{}).has("players"):world.effects.creature_voices.set_players(data.ui.players)
			_sync_creature_look(true)
			_native_entry_next(state,"targets")
		"targets":
			if transition_targets.receive(data.objects,data.get("removedObjectIds",[]),false):hud.queue_refresh_entities()
			_native_entry_next(state,"combat")
		"combat":
			flush_combat();_native_entry_next(state,"finish")
		"finish":
			received+=1;_native_entry_snapshot={}
			# Session keeps the coherent scene disabled through visibility/API/
			# ACK publication, then restores this original process mode.
var initialized:=false
var epoch:=-1
var acknowledged:=-1
var observed_at:=0
var steady_observed_scope: Array=[]
var steady_observed_at:=0
var initial_controlled: Variant=null
var entry_camera:=preload("res://systems/native_render/entry_camera.gd").new()
var maximum_distance:=0.0
var received:=0
var _alloy_functional_check: bool = OS.get_environment("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1" and OS.get_cmdline_user_args().has("--alloy-live-check")
var samples:=PackedFloat64Array()
var previous:=0
var report:={"success":false,"native_rendering":true,"full_migration":false,"performance_accepted":false,"scope":"Live original Prelude through protocol-only JS; native original resource selection/loading, terrain/objects/actors, animation and authoritative motion. Player UI/input/effects integration incomplete."}
var pending_combat: Array=[]
var pending_visual: Array=[]
var pending_voice: Array=[]
var pending_script_sounds: Array=[]
var pending_area_audio: Array[Dictionary]=[]
var pending_area_weather: Array[Dictionary]=[]
var pending_area_shadow_directions: Array[Dictionary]=[]
var pending_area_tile_lights: Array[Dictionary]=[]
var area_audio_pause_flags:=0
var area_audio_paused:=false
# Private native-only sidecar; decoded bridge fields never populate it.
var snapshot_metadata_objects: Array=[]
var snapshot_metadata: Dictionary={}
func native_clock_startup() -> void: pass
enum ObservationMode { SKIP, FULL, STEADY }

func steady_observation_mode(now: int, scope: Array, ready: bool) -> int:
	var settled_scope := ready and scope == steady_observed_scope
	if settled_scope and now - steady_observed_at < 2000:
		return ObservationMode.SKIP
	steady_observed_scope = scope
	steady_observed_at = now
	return ObservationMode.STEADY if settled_scope else ObservationMode.FULL

func steady_world_observation(ready: bool) -> Dictionary:
	# The host writes these live gauges to its performance log. Preserve the
	# feature-selection witness in case its first ready observation was coalesced.
	const Template = preload("res://systems/native_render/model_template.gd")
	const DrawCache = preload("res://systems/native_render/native_draw_cache_runtime.gd")
	var state := {
		"area_id": world.area_id, "generation": world.generation, "controlled_id": world.controlled_id,
		"ready": ready, "admission_ready": world.ready_for_admission(),
		"entities": world.instances.size(), "desired": world.desired.size(), "hidden": world.hidden.size(),
		"pending_batches": world.batches.size(), "object_visuals_complete": world.object_visuals_complete(),
		"terrain": {"rendered_tiles": world.terrain.completed_tiles},
		"native_particles": world.particle_metrics.snapshot(),
		"drive_collision_configuration": world.drive_collision_selection_snapshot(),
		"pool": {"template_construction": Template.construction_totals()}
	}
	if DrawCache.enabled():
		state.pool.native_draw_cache = DrawCache.snapshot()
	if is_instance_valid(world.particle_stream_group):
		var particles: Dictionary = world.particle_stream_group.snapshot()
		if bool(particles.get("geometry_worker", false)):
			particles.suppressed_unregistered = maxi(0, int(state.native_particles.emitters) - int(particles.get("members", 0)))
		state.native_particle_stream = particles
	state.focus_lighting = world.focus_lighting.snapshot() if is_instance_valid(world.focus_lighting) else {}
	var shadow_reference: WeakRef = world.get_meta(&"native_point_shadow_budget") if world.has_meta(&"native_point_shadow_budget") else null
	var shadow_owner: Node = shadow_reference.get_ref() if shadow_reference != null else null
	state.point_shadows = shadow_owner.snapshot() if is_instance_valid(shadow_owner) else {}
	state.placeable_lights = world.placeable_lights.snapshot() if is_instance_valid(world.placeable_lights) else {}
	return state
func observed_camera_snapshot() -> Dictionary:
	if not is_instance_valid(camera): return {}
	var value:=CameraObservation.pose(camera)
	if is_instance_valid(controller):
		value.target=[controller.target.x,controller.target.y,controller.target.z]
		value.follow=controller.remembered_pose()
		if controller.follow_state!=null: value.follow_height=float(controller.follow_state.state.height)
	if is_instance_valid(world) and world.motion.objects.has(world.controlled_id):
		var state: Dictionary=world.motion.objects[world.controlled_id]
		var controlled:={"actor_id":world.controlled_id,"generation":world.generation,"area_id":world.area_id,"lifetime":int(state.get("lifetime",-1)),"active":bool(state.get("active",false)),"script":int(state.get("script",0)),"driveHeld":bool(state.get("driveHeld",false))}
		for field in ["driveSequence","driveSentSequence","driveSentRequestId","releasedTerminalCorrections","releasedTerminalSequence"]:
			if state.has(field): controlled[field]=state[field]
		for field in ["position","render"]:
			var point: Variant=state.get(field)
			if point is Vector3: controlled[field]=[point.x,point.y,point.z]
		var received: Variant=world.desired.get(world.controlled_id,{}).get("object",{}).get("replicated",{}).get("position")
		if received is Array: controlled.received_position=received.duplicate()
		value.controlled=controlled
	return value
func runtime_features_snapshot() -> Dictionary:
	var value:=runtime_feature_report.snapshot()
	value.presentation=presentation_snapshot()
	return value
func presentation_snapshot() -> Dictionary:
	var presentation:={"detailed_profiling":is_instance_valid(frame_profile) and FrameProfile.enabled,"viewport":[root.size.x,root.size.y],"msaa_3d":root.msaa_3d,"maximum_fps":Engine.max_fps,"vsync":DisplayServer.window_get_vsync_mode(root.get_window_id()) if DisplayServer.get_name()!="headless" else null,"screen":root.current_screen if DisplayServer.get_name()!="headless" else null,"primary_screen":DisplayServer.get_primary_screen() if DisplayServer.get_name()!="headless" else null,"unfocusable":root.unfocusable,"focused":root.has_focus(),"mouse_mode":Input.mouse_mode}
	presentation.camera=observed_camera_snapshot()
	return presentation
func native_clock_prefix() -> void: pass
func native_clock_post_receive() -> void: pass
func dispatch_protocol_messages(messages: Array,_wire_sizes: PackedInt32Array) -> void:
	for message in messages:receive(message)
func native_material_policy_ready() -> void: pass
func native_point_shadow_limit() -> int:
	return int(args.get("native-shadow-lights", Lights.DEFAULT_MAXIMUM))

func _install_native_point_shadow_budget() -> void:
	if is_instance_valid(_alloy_renderer): return
	var budget := Lights.new()
	budget.camera = camera
	budget.set_limit(native_point_shadow_limit())
	budget.focus_query = world.shadow_focus
	world.add_child(budget)
	world.set_meta("native_point_shadow_budget", weakref(budget))

func native_scene_retiring(_owner: Node3D) -> void: pass
func carry_area_audio_for_transition(_owner: Node3D, _next_generation: int) -> void: pass
func configure_area_audio_transition(_opening: Node3D) -> void: pass
func configure_stock_shader_quality_world(_opening: Node3D) -> void: pass
func configure_stock_model_lod_world(_opening: Node3D) -> void: pass
func native_world_catalog_ready() -> void: pass
func native_gameplay_ui_ready() -> void: pass
func native_camera_obstruction_inputs() -> Dictionary: return {}
func native_camera_view_updated(_player_position: Vector3) -> void: pass
func native_snapshot_transition_waiting() -> bool:return false
func _initialize() -> void:
	# Launchers select the secondary screen before the native window is created.
	# Recheck the current topology for direct entry and display hot-plug changes.
	if DisplayServer.get_name()!="headless":
		var primary:=DisplayServer.get_primary_screen()
		# Preserve an engine-selected secondary monitor. Only replace a primary
		# startup position; otherwise --screen was silently overridden here.
		if root.current_screen==primary:
			for screen in DisplayServer.get_screen_count():
				if screen!=primary:
					root.current_screen=screen
					break
	call_deferred("run")

func _install_alloy_renderer() -> String:
	var script := load("res://tools/alloy/live_world.gd") as GDScript
	if script == null or not script.can_instantiate(): return "Could not load the Alloy world owner"
	var renderer = script.new()
	var error: String = renderer.configure(root)
	if not error.is_empty():
		renderer.free()
		return error
	_alloy_renderer = renderer
	renderer.connect("failed", fail, CONNECT_DEFERRED)
	root.add_child(renderer)
	report.alloy_renderer = true
	return ""

func _install_custom_renderer() -> bool:
	# The optional renderer belongs to the session, across area and camera changes.
	var script := load("res://tools/custom-renderer/admitted_world.gd") as GDScript
	if script == null or not script.can_instantiate(): return false
	_custom_renderer = script.new() as Node
	if _custom_renderer == null: return false
	_custom_renderer.connect("failed", fail, CONNECT_DEFERRED)
	root.disable_3d = true
	root.add_child(_custom_renderer)
	report.custom_renderer = true
	return true

func _diagnostic_status(text: String) -> void:
	if is_instance_valid(label): label.text = text

func run() -> void:
	auto_accept_quit=false; root.close_requested.connect(shutdown)
	for arg in OS.get_cmdline_user_args():
		var pair:=arg.trim_prefix("--").split("=",true,1)
		if pair.size()==2: args[pair[0]]=pair[1]
		elif arg == "--custom-renderer": args["custom-renderer"] = "true"
		elif arg == "--alloy-renderer": args["alloy-renderer"] = "true"
	creation_runtime.configure(args)
	if not args.has("ticket") or not args.has("report") or FileAccess.file_exists(args.report): quit(2); return
	# The engine creates its main window non-activating (project.godot).
	# Keep it non-activating until the user clicks the actual game window.
	# Automated checks never activate it, including synthetic GUI probes.
	if args.get("settings-check","")!="true" and args.get("actions-check","")!="true": root.window_input.connect(activate_window_from_click)
	ticket=JSON.parse_string(FileAccess.get_file_as_string(args.ticket))
	if ticket.get("host")!="127.0.0.1" or not ticket.get("port") is float or str(ticket.get("token","")).length()!=64: quit(2); return
	if not runtime_feature_report.configure(OS.get_cmdline_user_args(),ticket.get("featureSelection",{})):
		report.failure="Native startup feature validation failed";report.runtime_features=runtime_feature_report.snapshot()
	elif args.has("alloy-renderer"):
		if args.has("custom-renderer") or args["alloy-renderer"] != "true":
			report.failure = "Conflicting or invalid Alloy renderer selection"
		else:
			var reason := _install_alloy_renderer()
			if not reason.is_empty(): report.failure = reason
	elif args.get("custom-renderer", "") in ["1", "true"] and not _install_custom_renderer():
		report.failure = "Could not load the requested custom renderer (tools/custom-renderer/admitted_world.gd)"
	if report.has("failure"):
		var failure_file:=FileAccess.open(str(args.report),FileAccess.WRITE)
		if failure_file!=null:failure_file.store_string(JSON.stringify(report));failure_file.close()
		quit(2);return
	# Keep cache disposal off transient world/menu close paths. The application
	# releases this lease only after every asset owner has joined at shutdown.
	if GameplayUi.Assets.CacheWrites.configured_enabled(): GameplayUi.Assets.CacheWrites.acquire(); prepared_write_session_lease=true
	host=Node3D.new(); root.add_child(host)
	if not is_instance_valid(_alloy_renderer):
		var canvas := CanvasLayer.new()
		host.add_child(canvas)
		label = Label.new()
		canvas.add_child(label)
		label.position = Vector2(12,12)
		label.add_theme_color_override("font_shadow_color",Color.BLACK)
		label.add_theme_constant_override("shadow_offset_x",2)
		label.add_theme_constant_override("shadow_offset_y",2)
		label.text = "Opening native Prelude renderer…"
	# Retain the settings binding in both clients. The Alloy camera is used for
	# gameplay rays and view publication, with no Godot world compositor.
	gamma_controller=preload("res://systems/native_render/native_gamma.gd").new(); host.add_child(gamma_controller)
	if not is_instance_valid(_alloy_renderer):
		model_pipeline_warmup=preload("res://systems/native_render/native_model_pipeline_warmup.gd").new()
		glow_pipeline_warmup=preload("res://systems/native_render/highlighting/native_glow_pipeline_warmup.gd").new()
		render_pool.native_lighting=args.get("native-lighting","")=="enhanced"
		native_output_settings=preload("res://systems/native_render/native_scene_output.gd").options(args,OS.get_cmdline_user_args().has("--native-light-history"))
		if native_output_settings.has("error"):
			report.failure=native_output_settings.error; call_deferred("shutdown"); return
		render_pool.native_surface_output=bool(native_output_settings.enabled)
		render_pool.weather_surface_supported = render_pool.native_surface_output \
			and World.particle_presentation_mode() == "cx" \
			and preload("res://systems/native_render/native_weather_surface_state.gd").supports_renderer()
		if render_pool.native_surface_output:
			gamma_controller.effect.set_surface_output(true)
			native_output=preload("res://systems/native_render/native_scene_output.gd").new(); host.add_child(native_output)
		if render_pool.native_lighting: host.add_child(preload("res://systems/native_render/native_light_palette.gd").new())
	if args.has("native-gamma") and str(args["native-gamma"]).is_valid_float(): gamma_controller.set_gamma(float(args["native-gamma"]))
	world_retirement=WorldRetirement.new(); host.add_child(world_retirement)
	data_retirement=preload("res://systems/native_data/data_retirement.gd").new(); host.add_child(data_retirement)
	loading_screen=preload("res://systems/native_loading_screen.gd").new()
	loading_screen.alloy=is_instance_valid(_alloy_renderer)
	host.add_child(loading_screen)
	loading_screen.back_requested.connect(cancel_loading)
	if is_instance_valid(_alloy_renderer):
		loading_screen.require_world_present(true)
		_alloy_renderer.world_uncovered.connect(func():
			if is_instance_valid(controller): controller.set_gameplay_input_blocked(camera_input_blocked()))
		loading_screen.area_loading_started.connect(func(_generation: int):
			if is_instance_valid(controller): controller.set_gameplay_input_blocked(true))
	loading_screen.hint_for_chat=native_loadscreen_hints_in_chatlog
	if not _alloy_functional_check and args.get("profile","")=="true":
		frame_profile=FrameProfile.new(); host.add_child(frame_profile); frame_profile.configure(root,frame_hitch_context); frame_profile.control_file=str(args.get("profile-control","")); frame_profile.control.connect(profile_control)
		report.frame_profile_summary=frame_profile.summary_stats
	root.size=Vector2i(1280,800)
	if DisplayServer.get_name()!="headless":
		var screen:=root.current_screen; var usable:=DisplayServer.screen_get_usable_rect(screen)
		root.position=usable.position+(usable.size-root.size)/2
		report.startup_window={"screen":screen,"primary":DisplayServer.get_primary_screen(),"screens":DisplayServer.get_screen_count(),"non_activating":root.unfocusable}
	native_clock_startup()
	if peer.connect_to_host("127.0.0.1",int(ticket.port))!=OK: fail("Local protocol peer is unavailable"); return
	process_frame.connect(tick)
func activate_window_from_click(event: InputEvent) -> void:
	if not closing and event is InputEventMouseButton and event.pressed:
		root.window_input.disconnect(activate_window_from_click)
		root.unfocusable=false
		root.grab_focus() # Explicit user click, never automatic startup/teardown.
		report.user_activated_window=true
func send(value: Dictionary) -> void:
	if peer.get_status()==StreamPeerTCP.STATUS_CONNECTED: _send_profiled(value)
func _send_profiled(value: Dictionary) -> void:
	var kind: Variant = value.get("kind", "")
	var began:=FrameProfile.begin()
	var encoded:=(JSON.stringify(value)+"\n").to_utf8_buffer()
	if began > 0: FrameProfile.finish_protocol_encode(str(kind), began, encoded.size())
	began = FrameProfile.begin()
	var write_error: int=protocol_output.enqueue(encoded,"observed" if kind=="observed" else ""); FrameProfile.finish("protocol_enqueue",began)
	if write_error!=OK:
		report.protocol_write_error={"error":write_error,"bytes":encoded.size(),"ticks_ms":Time.get_ticks_msec(),"status":peer.get_status()}
		creation_runtime.event("protocol:enqueue-error",report.protocol_write_error)
	elif kind=="drive":
		_drive_enqueued=true
	elif kind=="area-ready":
		_entry_ready_enqueued(value)
	elif kind=="examine" and is_instance_valid(gameplay_ui):
		gameplay_ui.begin_examine_request(int(value.get("targetId",-1)))
func flush_protocol_output() -> void:
	if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: return
	var writer: Callable = Callable(peer, "put_partial_data") if _entry_ready_write_fences.is_empty() else _entry_ready_write
	var began:=FrameProfile.begin(); var result: int=protocol_output.flush(writer); FrameProfile.finish("protocol_write",began)
	if result!=OK:
		report.protocol_write_error={"error":result,"queue":protocol_output.snapshot(),"ticks_ms":Time.get_ticks_msec(),"status":peer.get_status()}
		creation_runtime.event("protocol:write-error",{"error":result,"queued_bytes":protocol_output.queued_bytes,"ticks_ms":Time.get_ticks_msec(),"status":peer.get_status()})
		if not closing: fail.call_deferred("Local protocol output failed")
var creation_trace_sequence:=0
func creation_runtime_values() -> Dictionary:
	var value: Dictionary={"frame":Engine.get_process_frames(),"ticks_ms":Time.get_ticks_msec(),"epoch":epoch,"status":peer.get_status(),"queued_bytes":protocol_output.queued_bytes,"received":received,"closing":closing,"initialized":initialized,"acknowledged":finish_acknowledged}
	if is_instance_valid(world):
		value.entities=world.instances.size();value.desired=world.desired.size();value.pending_batches=world.batches.size();value.hidden=world.hidden.size();value.failed=world.failed_objects.size()
		value.world_closed=world.closed;value.world_retiring=world.retiring;value.world_processing=world.is_processing()
	return value
func creation_runtime_phase(stage: String) -> void:
	if creation_runtime.enabled:creation_runtime.phase(stage,creation_runtime_values())
func creation_trace(stage: String) -> void:
	if args.get("creation-phase-trace","")!="true" or args.get("settings-check","")!="true" or creation_trace_sequence>=128:return
	var destination: String=str(args.get("report",""))+".phases.jsonl"
	if creation_trace_sequence==0 and FileAccess.file_exists(destination):report.creation_phase_failure="Existing owned diagnostic phase file retained";return
	var file:=FileAccess.open(destination,FileAccess.WRITE if creation_trace_sequence==0 else FileAccess.READ_WRITE)
	if file==null:report.creation_phase_failure="Cannot write owned diagnostic phase file";return
	creation_trace_sequence+=1
	var value: Dictionary={"kind":"creation-native-phase","phase":stage,"sequence":creation_trace_sequence,"ticks_ms":Time.get_ticks_msec(),"epoch":epoch}
	file.seek_end();file.store_line(JSON.stringify(value));file.flush();file.close()
	send(value)
func set_module_resource_assert_observer(observer: Callable) -> void:
	_module_resource_assert_observer=observer

func _apply_world_movement(message: Dictionary) -> Array:
	var accepted: Array = []
	if is_instance_valid(world) and int(message.get("generation",-1)) == epoch and int(message.get("areaId",-1)) == world.area_id:
		var mirrored: Array = world.observe_movement(message.records, accepted)
		if not mirrored.is_empty() and is_instance_valid(gameplay_ui):
			gameplay_ui.mirror_world_movement(epoch, world.area_id, mirrored)
	return accepted

func receive(message: Dictionary) -> void:
	if closing and message.get("kind")!="finish-ack": return
	match str(message.get("kind","")):
		"finish-ack":
			finish_acknowledged=true
			if creation_runtime.enabled:creation_runtime.event("finish:ack-received",creation_runtime_values())
		"setup":
			creation_trace("setup:received")
			print("NATIVE_SESSION_SETUP_RECEIVED ticks_ms=",Time.get_ticks_msec())
			if initialized or catalog_loading:
				if _module_resource_assert_observer.is_valid():
					_module_resource_assert_observer.call("duplicate-module-resources-load")
				fail("Duplicate native resource setup")
				return
			var install:=str(message.install)
			interactive=bool(message.get("interactive",false)); report.interactive=interactive
			module_name=str(message.get("moduleName","Prelude")); server_label=str(message.get("serverLabel","LOCAL")); root.title="Native Godot · "+module_name+" · "+server_label
			catalog_loading=true; _diagnostic_status("Indexing native game and server resources…")
			var sources: Dictionary=message.get("resourceSources",{"install":install,"archives":[{"path":str(message.get("moduleFile",install.path_join("data/nwm/Prelude.nwm"))),"priority":100000000}]})
			var language:=str(sources.get("language","en"))
			if args.has("prepared-cache"): sources=sources.duplicate(); sources.rawCacheDirectory=str(args["prepared-cache"]).path_join("original-bytes")
			catalog_loader=SessionCatalog.new(); host.add_child(catalog_loader)
			var mounted: Dictionary={}
			catalog_loader.completed.connect(func(_serial: int, prepared: RefCounted, error: String, stats: Dictionary): mounted.merge({"catalog":prepared,"error":error,"stats":stats}))
			catalog_loader.start(sources)
			var own_loader=catalog_loader
			while mounted.is_empty() and not closing and is_instance_valid(own_loader) and catalog_loader==own_loader: await process_frame
			if closing or not is_instance_valid(own_loader) or catalog_loader!=own_loader: return
			catalog_loading=false
			if not str(mounted.error).is_empty(): fail(mounted.error); return
			catalog=mounted.catalog; report.native_catalog=mounted.stats
			print("NATIVE_SESSION_CATALOG_READY mount_ms=",mounted.stats.get("mount_ms",-1)," ticks_ms=",Time.get_ticks_msec())
			if message.has("recordingDirectory"):
				var recorder:=preload("res://systems/native_data/resource_recording.gd").new()
				var locale=preload("res://systems/native_data/game_language.gd")
				var talk_files:={"base":locale.talk_path(install,language),"female":locale.talk_path(install,language,true)}
				if sources.get("customTlk") is Dictionary and sources.customTlk.get("path") is String:
					talk_files.custom=sources.customTlk.path; talk_files.custom_female=str(sources.customTlk.path).trim_suffix(".tlk")+"f.tlk"
				if not recorder.start(str(message.recordingDirectory),catalog.layers,talk_files): fail("Native resource recording could not start"); return
				catalog.recording=recorder; resource_recordings.append(recorder)
			native_world_catalog_ready()
			var ui_configure_began:=Time.get_ticks_msec()
			var observer_version: Variant=message.get("nuiObserverVersion",0)
			var nui_version:=int(observer_version) if (observer_version is int or observer_version is float) and observer_version in [0,1] else -1
			gameplay_ui=GameplayUi.new(); host.add_child(gameplay_ui)
			gameplay_ui.alloy_party=is_instance_valid(_alloy_renderer)
			if gameplay_ui.alloy_party: gameplay_ui.alloy_party_pick=Callable(_alloy_renderer,"pick_party_control")
			gameplay_ui.configure(catalog,install,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))),str(args.get("menu-layout","user://native-menu-layout.cfg")),sources.customTlk if sources.get("customTlk") is Dictionary else {},language,nui_version)
			if gameplay_ui.alloy_party: gameplay_ui.alloy_plates.mouseover_feedback_enabled=native_mouseover_feedback_enabled()
			gameplay_ui.world_camera=camera; gameplay_ui.world_registry=registry
			gameplay_ui.quick_chat_talk_color=gameplay_ui.ChatPreferences.talk_color(str(sources.get("profileDirectory","")))
			gameplay_ui.chat.chat_window_logging_enabled=native_log_chat_window
			gameplay_ui.speech_text_logging_enabled=native_log_speech_text
			gameplay_ui.desktop.self_cast_confirmation_query=native_self_cast_confirmation
			gameplay_ui.key_bindings.screen_capture_requested.connect(capture_screen.bind(str(sources.get("profileDirectory",""))))
			native_gameplay_ui_ready()
			gameplay_ui.apply_combat_feedback_preferences(native_combat_feedback_preferences())
			configure_gameplay_pointer(gameplay_ui.mouse_cursor)
			gameplay_ui.native_connection_query=native_text_connection
			if not gameplay_ui.alloy_party:
				gameplay_ui.overhead_anchor_query=native_text_anchor
				gameplay_ui.script_floating_anchor_query=native_script_floating_anchor
			gameplay_ui.desktop.party.group_selection = toggle_stock_group_member
			gameplay_ui.script_floating_object_delta_query=native_script_floating_object_delta
			print("NATIVE_GAMEPLAY_UI_CONFIGURED elapsed_ms=",Time.get_ticks_msec()-ui_configure_began," ticks_ms=",Time.get_ticks_msec())
			gameplay_ui.set_gameplay_visible(false)
			gameplay_ui.gui_sound_requested.connect(func(resource):
				if is_instance_valid(world) and is_instance_valid(world.effects) and is_instance_valid(world.effects.world_audio):
					# Original PlayGuiSound1f6110: nonpositional one-shot, priority9,
					# delay0 and default volume. Native catalog/decoder owns the WAV.
					world.effects.world_audio.one_shot(resource,null,0,9,0,0))
			gameplay_ui.request.connect(func(value):
				var kind:=str(value.get("kind",""))
				if kind.begins_with("native-creation-"):
					send(value)
				elif is_instance_valid(world) and world.ready_for_control():
					var command: Dictionary=value.duplicate(); command.generation=epoch; command.areaId=world.area_id
					if kind == "walk" and command.get("position",[]) is Array and command.position.size() == 3:
						command.run = MovementMotion.length32(MovementMotion.vector(command.position) - world.motion.objects.get(world.controlled_id,{}).get("render",MovementMotion.vector(command.position))) > 5.0
						# The ground radial's Move To is an ordinary pointer walk.
						dispatch_pointer_waypoint(command, {})
						return
					send(command)
					if kind=="native-emote" and native_log_emotes() and peer.get_status()==StreamPeerTCP.STATUS_CONNECTED:
						gameplay_ui.log_local_emote(int(command.animation),int(command.voice)))
			loading_screen.configure(gameplay_ui)
			creation_trace("setup:configured")
			initialized=true; send({"kind":"catalog-ready","layers":catalog.layers.size()})
		"ui-protocol":
			var began := FrameProfile.begin()
			receive_ui_protocol(message)
			if began > 0:
				# Synchronous receipt only. This span is part of the existing
				# ui-protocol total and excludes later gameplay UI callbacks.
				var kind := ProtocolProfileLabels.ui_message_kind(message.message)
				FrameProfile.finish("protocol_message_ui-protocol_" + kind + "_ms", began)
				FrameProfile.count("count_protocol_message_ui-protocol_" + kind, 1)
		"snapshot":
			creation_trace("snapshot:received")
			if not initialized or int(message.generation)<epoch: return
			var data: Dictionary=message.data
			var controlled_loops := {}
			if is_instance_valid(world): world.minutes_per_hour=int(data.get("module",{}).get("minutesPerHour",5))
			if int(message.generation)!=epoch:
				creation_trace("snapshot:transition-begin")
				FrameProfile.count("count_area_transitions",1)
				var transition_began:=FrameProfile.begin()
				gameplay_ui.set_gameplay_visible(false)
				FrameProfile.finish("transition_hide_gameplay_ms",transition_began)
				transition_began=FrameProfile.begin()
				if is_instance_valid(world):
					report.retired_areas=report.get("retired_areas",[]); report.retired_areas.append(world.snapshot())
					camera_memory=controller.remembered_pose()
				FrameProfile.finish("transition_old_snapshot",transition_began); transition_began=FrameProfile.begin()
				if is_instance_valid(keyboard): keyboard.stop(false); keyboard.queue_free()
				for owned in [world_input,hud,registry]:
					if is_instance_valid(owned): owned.process_mode=Node.PROCESS_MODE_DISABLED; owned.queue_free()
				if is_instance_valid(world):
					controlled_loops = world.effects.controlled_loops_for_travel()
					carry_area_audio_for_transition(world, int(message.generation))
					native_scene_retiring(world)
					world_retirement.retire(world)
				if is_instance_valid(environment): environment.queue_free()
				FrameProfile.finish("transition_retire_begin",transition_began); transition_began=FrameProfile.begin()
				if is_instance_valid(controller): controller.clear_dialog_camera()
				epoch=int(message.generation); acknowledged=-1; initial_controlled=null; entry_camera=preload("res://systems/native_render/entry_camera.gd").new(); walkmesh_registered=false; presentation_stats={}; stats_at=0
				loading_screen.begin(epoch,str(data.area.get("resRef",module_name)),data.get("entry",{}),int(data.get("module",{}).get("officialCampaign",0)))
				world=World.new();world.tile_borders_enabled=native_tile_borders_enabled(); world.set_meta("native_enhanced_lighting",render_pool.native_lighting)
				world.render_cloaks_query=native_render_cloaks_enabled
				configure_stock_shader_quality_world(world)
				configure_stock_model_lod_world(world)
				configure_area_audio_transition(world)
				world.set_meta("native_entry_loading",true)
				if render_pool.scenery_publication_budget_us>render_pool.publication_budget_us:world.set_meta("native_publication_loading",true)
				# Absence is the established ordinary-world contract. In particular,
				# emitter ancestor lookup must not acquire a new scope on rollback.
				if render_pool.native_surface_output: world.set_meta("native_surface_output",true)
				creation_trace("snapshot:world-open-before")
				world.entry_prefetch_enabled=args.get("entry-prefetch","")!="false"; world.minutes_per_hour=int(data.get("module",{}).get("minutesPerHour",5)); world.use_skeleton=args.get("skeleton","")=="true"; host.add_child(world); world.open(catalog,data.area,epoch,ProjectSettings.globalize_path(str(args.get("prepared-cache","user://native-prepared-v2"))),render_pool,data.get("entry",{}))
				bind_area_tile_lights()
				if is_instance_valid(world.particle_stream_group):
					world.particle_stream_group.prepare_lit_pipeline_during_loading(loading_screen, epoch)
				native_material_policy_ready()
				creation_trace("snapshot:world-open-after")
				FrameProfile.finish("transition_world_open",transition_began)
				transition_began=FrameProfile.begin()
				creation_trace("snapshot:camera-before")
				if camera==null:
					camera=Camera3D.new(); host.add_child(camera); camera.near=0.1; camera.far=150; camera.current=true; camera.position=Vector3(0,15,15)
					if not is_instance_valid(_alloy_renderer): gamma_controller.attach(camera)
					controller=CameraController.new(); host.add_child(controller); controller.configure(camera,Vector3.ZERO)
					configure_camera_preferences()
				controller.keyboard_pan=false
				creation_trace("snapshot:registry-hud-before")
				FrameProfile.finish("transition_camera_setup_ms",transition_began);transition_began=FrameProfile.begin()
				registry=Registry.new()
				if is_instance_valid(_alloy_renderer): _alloy_renderer.bind_camera(camera, registry, world)
				host.add_child(registry); gameplay_ui.world_camera=camera; gameplay_ui.world_registry=registry
				configure_world_highlights()
				gameplay_ui.world_camera_yaw=func(): return controller.follow_state.quaternion_yaw(controller.follow_state.state.quaternion) if controller.follow_state!=null else NAN
				transition_targets=preload("res://systems/native_render/transition_targets.gd").new(); world.add_child(transition_targets); transition_targets.configure(registry,world.area_id)
				hud=Hud.new(); host.add_child(hud)
				_configure_world_hud()
				hud.instructions.text="Middle drag: orbit · wheel: zoom\nW/S: forward/back · A/D: turn · Q/E: strafe\nShift: walk · left click: move, talk, use or pick up\nHold Tab: highlights · right click: examine\nFull gameplay menus and effects pending."
				hud.examine_requested.connect(func(id): send({"kind":"examine","generation":epoch,"areaId":world.area_id,"targetId":id}))
				creation_trace("snapshot:registry-hud-after-input-before")
				FrameProfile.finish("transition_registry_hud_ms",transition_began);transition_began=FrameProfile.begin()
				world_input=InputOwner.new(); host.add_child(world_input)
				_configure_world_input()
				world_input.left_click_exclusion=pointer_click_excluded_actor
				world_input.ground_miss=project_missed_ground_click
				var hover_presentation=preload("res://systems/native_render/world_hover_presentation.gd").new();world.add_child(hover_presentation);hover_presentation.configure(world,registry);world_input.hover_presentation=hover_presentation.select
				world_input.extra_pointer_block=func(point):return alloy_entry_blocks_input() or gameplay_ui.blocks_pointer(point)
				world_input.context_action=gameplay_ui.desktop.open_radial
				world_input.cursor_action=gameplay_ui.mouse_cursor.world_pointer
				world.instance_ready.connect(instance_ready)
				world.whirlwind_feedback.connect(receive_whirlwind_feedback)
				world.instance_state_changed.connect(func(id,source): instance_ready(id,source,world.instances[id]))
				world.instance_removed.connect(func(id):
					registry.clear_tab_reveal(id)
					if registry.forget_entity(id): hud.queue_refresh_entities())
				creation_trace("snapshot:input-after-keyboard-before")
				keyboard=Keyboard.new(); host.add_child(keyboard); keyboard.context_query=keyboard_context; keyboard.transmit=send_drive_command if is_instance_valid(_alloy_renderer) else player_command; keyboard.predict=world.preview_drive; keyboard.end_prediction=world.end_drive
				if is_instance_valid(_alloy_renderer): _alloy_renderer.bind_drive(keyboard)
				else: keyboard.set_camera_controller(controller)
				if native_text_connection() != null: keyboard.reserve_stock_sequence = reserve_stock_move_sequence
				keyboard.ready_waypoint_ground = stock_ready_waypoint_ground
				keyboard.ready_waypoint_target = stock_ready_waypoint_target
				gameplay_ui.key_bindings.set_highlight_suppressed(camera_cutscene)
				keyboard.set_key_bindings(gameplay_ui.key_bindings); world_input.set_key_bindings(gameplay_ui.key_bindings); controller.set_key_bindings(gameplay_ui.key_bindings)
				keyboard.set_frame_input_admission(bool(ProjectSettings.get_setting("nwn/private/keyboard_frame_admission",true)))
				_install_native_point_shadow_budget()
				creation_trace("snapshot:keyboard-after-environment-before")
				FrameProfile.finish("transition_input_keyboard_ms",transition_began);transition_began=FrameProfile.begin()
				configure_area_environment()
				FrameProfile.finish("transition_environment_bind_ms",transition_began)
			var header_began:=FrameProfile.begin()
			report.environment_accepted=publish_area_environment(data,int(message.generation))
			FrameProfile.finish("snapshot_environment_header_ms",header_began)
			creation_trace("snapshot:environment-after")
			var state_began:=FrameProfile.begin()
			var lights_began:=FrameProfile.begin()
			if is_instance_valid(world.placeable_lights): world.placeable_lights.receive_area(data.area.get("placeableLights",[]))
			FrameProfile.finish("snapshot_placeable_lights_ms",lights_began)
			registry.set_hilite_controlled_id(int(data.controlledId))
			if str(data.get("bridgeMode","full"))=="delta":
				var removed: Array=data.get("removedObjectIds",[])
				world.receive_delta(data.objects,removed,int(data.controlledId))
				var ui_began:=FrameProfile.begin(); gameplay_ui.update_world(epoch,world.area_id,int(data.controlledId),data.objects,removed,data.get("inventory",{}),data); FrameProfile.finish("snapshot_ui_apply",ui_began)
			else:
				var world_began:=FrameProfile.begin()
				creation_trace("snapshot:world-receive-before")
				if not snapshot_metadata.is_empty() and is_same(snapshot_metadata_objects,data.objects):world.stage_received_metadata(data.objects,snapshot_metadata)
				world.receive(data.objects,int(data.controlledId))
				if not controlled_loops.is_empty(): world.effects.accept_controlled_loops(controlled_loops)
				creation_trace("snapshot:world-receive-after")
				FrameProfile.finish("snapshot_world_apply",world_began)
				var ui_began:=FrameProfile.begin()
				creation_trace("snapshot:gameplay-set-world-before")
				gameplay_ui.set_world(epoch,world.area_id,int(data.controlledId),data.objects,data.get("inventory",{}),data)
				creation_trace("snapshot:gameplay-set-world-after")
				FrameProfile.finish("snapshot_ui_apply",ui_began)
			FrameProfile.finish("snapshot_world_and_ui_apply",state_began)
			var post_began:=FrameProfile.begin()
			if is_instance_valid(world.point_wind): world.point_wind.set_area(data.area.get("fields",{}))
			if data.get("ui",{}).has("players"): world.effects.creature_voices.set_players(data.ui.players)
			_sync_creature_look(true)
			FrameProfile.finish("snapshot_wind_voice_ms",post_began)
			creation_trace("snapshot:transition-targets-before")
			post_began=FrameProfile.begin()
			if transition_targets.receive(data.objects,data.get("removedObjectIds",[]),str(data.get("bridgeMode","full"))=="delta"): hud.queue_refresh_entities()
			FrameProfile.finish("snapshot_transition_targets_ms",post_began)
			creation_trace("snapshot:transition-targets-after-combat-before")
			post_began=FrameProfile.begin()
			flush_combat()
			FrameProfile.finish("snapshot_flush_combat_ms",post_began)
			creation_trace("snapshot:combat-after")
			received+=1
		"raw-visual-events":
			if int(message.get("generation",-1))<epoch: return
			if pending_visual.size()>=128: report.visual_transport_overflow=int(report.get("visual_transport_overflow",0))+1; return
			pending_visual.append(message); flush_visuals()
		"raw-combat-events":
			if int(message.get("generation",-1))<epoch: return
			if pending_combat.size()>=128: report.combat_transport_overflow=int(report.get("combat_transport_overflow",0))+1; return
			pending_combat.append({"message":message,"received":Time.get_ticks_msec()}); flush_combat()
		"raw-voice-events":
			if int(message.get("generation",-1))<epoch: return
			if pending_voice.size()>=128: report.voice_transport_overflow=int(report.get("voice_transport_overflow",0))+1; return
			message.hideQuickChatLog=native_hide_quick_chat_log()
			pending_voice.append(message); flush_voices()
		"raw-script-sounds":
			if int(message.get("generation",-1))<epoch: return
			if pending_script_sounds.size()>=128: report.script_sound_transport_overflow=int(report.get("script_sound_transport_overflow",0))+1; return
			pending_script_sounds.append(message); flush_script_sounds()
		"raw-area-audio":
			if int(message.get("generation",-1))<epoch or not message.get("command") is Dictionary: return
			# A 4/4 command has two independent recipients. A missing audio
			# player must never defer the area's weather or replay it later.
			if message.command.get("weather") is Dictionary:
				if pending_area_weather.size() < 128:
					pending_area_weather.append(message)
					flush_area_weather()
				else:
					report.area_weather_transport_overflow = int(report.get("area_weather_transport_overflow",0))+1
					push_error("Area weather queue is full")
			if pending_area_audio.size()>=128: report.area_audio_transport_overflow=int(report.get("area_audio_transport_overflow",0))+1; return
			pending_area_audio.append(message)
			flush_area_audio()
		"raw-area-audio-pause":
			receive_area_audio_pause(int(message.get("mask",0)),int(message.get("value",-1)))
		"raw-area-tile-lights":
			receive_area_tile_lights(message)
		"raw-area-shadow-direction":
			receive_area_shadow_direction(message)
		"raw-camera-mode":
			var value: Variant=message.get("mode")
			if preload("res://systems/native_data/overhead_speech_scope.gd").integer(value,0,2):
				receive_camera_constraint({"kind":"camera-mode","mode":int(value)}, int(message.get("generation", 0)))
		"raw-camera-cutscene":
			var enabled: Variant=message.get("enabled")
			if enabled is bool: set_camera_cutscene(enabled)
		"raw-camera-constraints":
			if message.get("command") is Dictionary: receive_camera_constraint(message.command, int(message.get("generation", 0)))
		"movement":
			_apply_world_movement(message)
		"drive-ack":
			if is_instance_valid(keyboard) and int(message.get("generation",-1))==epoch and is_instance_valid(world) and int(message.get("areaId",-1))==world.area_id: keyboard.result(message)
		"probe-walk": probe_walk(message)
		"probe-drive": probe_drive()
		"probe-inventory": probe_inventory(bool(message.get("reopen",false)))
		"probe-interact": probe_interact(int(message.targetId))
		"probe-door": probe_door(int(message.targetId))
		"finish":
			if creation_runtime.enabled:creation_runtime.event("finish:received",creation_runtime_values())
			shutdown()
		"failure": fail(str(message.get("reason","Local protocol session failed")))
func receive_ui_protocol(message: Dictionary) -> void:
	# SessionWorld has already admitted this outer connection. The base
	# entry has no accepted connection and retains its legacy UI route.
	if message.message.get("kind")=="dm-area-debug-info":
		if is_instance_valid(world) and is_instance_valid(world.terrain) and is_instance_valid(gameplay_ui) and int(message.generation)==world.generation and int(message.generation)==gameplay_ui.generation:
			gameplay_ui.show_dm_area_debug(message.message, world.terrain.definition)
		return
	if not message.get("dialogResynchronization",false): receive_camera_dialog(message.message,int(message.generation))
	if is_instance_valid(gameplay_ui):
		var payload: Dictionary = message.message
		if payload.get("kind") == "dialog-close" and message.get("wireDialogClose") == true:
			payload = payload.merged({"wireDialogClose": true})
		gameplay_ui.receive(payload,int(message.generation),message.get("connection") if native_text_connection()!=null else null)
		if payload.get("kind") in ["dialog-entry", "dialog-close"]:
			_sync_creature_look()

func _sync_creature_look(received_snapshot: bool = false) -> void:
	# Use the UI's admitted generation and current conversation, including
	# local closes. Standalone scene probes can have no live world or UI.
	if not is_instance_valid(world) or not is_instance_valid(gameplay_ui): return
	var selector: Variant = world.get(&"look_targets")
	if not is_instance_valid(selector) or not is_instance_valid(gameplay_ui.desktop): return
	if gameplay_ui.generation != world.generation or gameplay_ui.area_id != world.area_id: return
	var selector_id: int = selector.get_instance_id()
	var fresh := selector_id != _look_selector_id
	_look_selector_id = selector_id
	# The selector caches only object IDs and DM bits. Avoid retaining UI
	# records or scanning the roster on frames with no world snapshot.
	if fresh or received_snapshot:
		var header: Dictionary = gameplay_ui.desktop.state
		var rows: Variant = header.get("players")
		var known: bool = rows is Array and header.get("playerRosterKnown") == true
		selector.set_roster(rows if known else [], known)
	var controlled: int = world.controlled_id
	var hovered: int = world_input.presented_hover if is_instance_valid(world_input) else -1
	var dialog = gameplay_ui.conversation
	var speaker: int = dialog.speaker_id if is_instance_valid(dialog) and dialog.opened else -1
	if fresh or controlled != _look_controlled or hovered != _look_hovered or speaker != _look_speaker:
		_look_controlled = controlled
		_look_hovered = hovered
		_look_speaker = speaker
		selector.set_focus(controlled, hovered, speaker)
	_sync_look_speech(selector, fresh)

func _sync_look_speech(selector: RefCounted, fresh: bool) -> void:
	if gameplay_ui.get(&"alloy_party") == true:
		# CX owns speech expiry. The gameplay look selector resolves equal
		# distances in received area order, including after a withdrawal.
		var ids: Array = gameplay_ui.alloy_plates.active_speakers() if gameplay_ui.alloy_plates != null else []
		if ids.size() > 1:
			var ordered := []
			for id in world.desired:
				if ids.has(id): ordered.append(id)
				if ordered.size() == ids.size(): break
			ids = ordered
		selector.set_speaking(ids)
		return
	# 14077eb6f writes actor +e0 on publication. 140767119..123 clears
	# it against the caption clock, independently of screen projection.
	var overhead = gameplay_ui.get(&"overhead")
	if not is_instance_valid(overhead) or overhead.closed or overhead.state.speakers.is_empty():
		if not _look_speaking.is_empty():
			_look_speaking.clear()
			_look_speech_marks.clear()
			selector.set_speaking(_look_speaking)
		return
	var connection: Variant = native_text_connection()
	var count := 0
	var last := -1
	var changed := fresh
	_look_speech_epoch += 1
	var speakers: Dictionary = overhead.state.speakers
	for id in speakers:
		var entry: Dictionary = speakers[id]
		if not entry.sourceBound or entry.popup.timedFlag == 0 or not entry.popup.remaining > 0.0:
			continue
		var scope: Array = entry.scope
		if connection == null or scope[0] != connection or scope[1] != world.generation or scope[2] != world.area_id:
			continue
		if not world.desired.has(id): continue
		var source: Dictionary = world.desired[id].object
		var witness: Array = entry.witness
		if witness[0] != id or witness[1] != source.get("nativeLifetime") or witness[2] != source.get("clientKnownLifetime") \
				or source.get("areaId") != world.area_id or source.get("destroyed", false) or source.get("replicationRemoved", false):
			continue
		changed = changed or not _look_speech_marks.has(id)
		_look_speech_marks[id] = _look_speech_epoch
		count += 1
		last = id
	if not changed and count == _look_speaking.size(): return
	for id in _look_speaking:
		if _look_speech_marks[id] != _look_speech_epoch: _look_speech_marks.erase(id)
	_look_speaking.clear()
	if count == 1:
		_look_speaking.append(last)
	elif count > 1:
		# Use received area order for ties. Only walk the area when multiple
		# speakers become active or their membership changes.
		for id in world.desired:
			if _look_speech_marks.has(id):
				_look_speaking.append(id)
				if _look_speaking.size() == count: break
	selector.set_speaking(_look_speaking)

func configure_area_environment() -> void:
	environment=AreaEnvironment.new()
	host.add_child(environment)
	environment.configure({},world)
	environment.camera=camera
	environment.controller=controller
	environment.set_sky_boxes_enabled(sky_boxes_enabled)
	if is_instance_valid(native_output): native_output.bind(world,environment,gamma_controller,native_output_settings)

func set_sky_boxes_enabled(enabled: bool) -> void:
	sky_boxes_enabled=enabled
	if is_instance_valid(environment): environment.set_sky_boxes_enabled(enabled)

func publish_area_environment(data: Dictionary,generation_value: int) -> bool:
	# SessionWorld admits the outer connection before this snapshot boundary.
	# Keep authored atmosphere/time in its existing owner during a long stay,
	# not just on area entry. No per-frame header scan or new world store.
	if closing or not is_instance_valid(world) or world.closed or world.retiring or not is_instance_valid(environment):return false
	if generation_value!=epoch or world.generation!=epoch or not data.get("area") is Dictionary or not data.area.get("fields") is Dictionary:return false
	if not preload("res://systems/native_data/overhead_speech_scope.gd").integer(data.area.get("id"),0,4294967295) or int(data.area.id)!=world.area_id:return false
	if environment.lighting_world==null or environment.lighting_world.get_ref()!=world:return false
	var owner_scope: Array=[native_text_connection(),world.get_instance_id(),epoch,world.area_id,environment.get_instance_id()]
	if environment.has_meta("native_header_scope") and environment.get_meta("native_header_scope")!=owner_scope:return false
	if not data.get("time") is Dictionary or not data.get("module") is Dictionary:return false
	var time: Dictionary=data.time
	if not preload("res://systems/native_data/overhead_speech_scope.gd").integer(time.get("timeOfDay"),0,4) or not preload("res://systems/native_data/overhead_speech_scope.gd").integer(time.get("transition"),0,4294967295):return false
	var minutes: Variant=data.module.get("minutesPerHour")
	if not (minutes is int or minutes is float) or not is_finite(float(minutes)) or float(minutes)<=0:return false
	var fields: Dictionary={}
	for key in ["8","98","9c","a0","a4","a8","ac","b0","b4","b8","bc","c0","c4","c8","cc","d0","d4","d8","dc","e0","104","108"]:
		if not data.area.fields.has(key):continue
		var value: Variant=data.area.fields[key]
		if value is bool:fields[key]=1 if value else 0
		elif (value is int or value is float) and is_finite(float(value)):fields[key]=value
		else:return false
	var phase: Dictionary={"timeOfDay":int(time.timeOfDay),"transition":int(time.transition)}
	var same_phase: bool=not environment.source.is_empty() and environment.source.get("time")==phase
	var state: Dictionary={"fields":fields,"time":phase,"minutesPerHour":float(minutes),"elapsed":environment.source.elapsed if same_phase else float(time.transition)/1000.0}
	# source.elapsed is the last received origin, not the advancing GUI clock.
	# Unchanged/full/calendar-only snapshots must not restart interpolation.
	if environment.source!=state:
		if same_phase:state.elapsed=environment.elapsed
		if not environment.receive({"revision":maxi(0,environment.revision)+1,"state":state}):return false
		environment.set_meta("native_header_scope",owner_scope)
	# Weather packets can change while the rest of the area header holds still.
	if data.area.get("weather") is Dictionary:
		if world.get_meta(&"alloy_world_output", false):
			if not environment.receive_alloy_weather(world, epoch, data.area.weather): return false
		elif world.get_meta("native_cx_particles", false):
			environment.receive_cx_weather(data.area.weather)
	if data.area.get("ambient") is Dictionary:
		world.publish_area_audio(data.area.ambient,phase.timeOfDay,area_audio_paused,data.area.get("weather",{}),int(data.area.fields.get("e3",0)))
		if is_instance_valid(world.effects) and is_instance_valid(world.effects.world_audio):
			world.effects.world_audio.update_placed_sounds(data.area,time,area_audio_paused)
		flush_area_audio()
	flush_area_weather()
	flush_area_shadow_directions()
	return true
func bind_area_tile_lights() -> void:
	if not is_instance_valid(world.terrain): return
	if world.terrain.definition.is_empty():
		world.terrain.definition_ready.connect(flush_area_tile_lights, CONNECT_ONE_SHOT)
	else:
		flush_area_tile_lights()

# The server's 4/5 message has no area id. The session that accepted it
# scopes the raw tile rows before they cross the same connection as the grid.
func receive_area_tile_lights(message: Dictionary) -> void:
	var owner = native_text_connection()
	if owner == null or message.get("connection") != owner: return
	var scope = preload("res://systems/native_data/overhead_speech_scope.gd")
	if not scope.integer(message.get("generation"),1,4294967295) or int(message.generation) < epoch: return
	if not scope.integer(message.get("areaId"),0,4294967295): return
	if not message.get("tiles") is Array or message.tiles.is_empty(): return
	pending_area_tile_lights.append(message)
	flush_area_tile_lights()

func flush_area_tile_lights(_definition: Dictionary = {}) -> void:
	if pending_area_tile_lights.is_empty() or closing or not is_instance_valid(world): return
	if world.closed or world.retiring or world.generation != epoch or not is_instance_valid(world.terrain): return
	if world.terrain.definition.is_empty(): return
	var owner = native_text_connection()
	var waiting: Array[Dictionary] = []
	for command in pending_area_tile_lights:
		if command.connection != owner: continue
		if int(command.generation) > epoch:
			waiting.append(command)
		elif int(command.generation) == epoch and int(command.areaId) == world.area_id:
			var error: String = world.terrain.apply_tile_light_changes(command.tiles)
			if not error.is_empty():
				pending_area_tile_lights.clear()
				fail("Area tile lights — " + error)
				return
	pending_area_tile_lights = waiting

func receive_area_shadow_direction(message: Dictionary) -> void:
	var scope=preload("res://systems/native_data/overhead_speech_scope.gd")
	if not scope.integer(message.get("generation"),1,4294967295) or int(message.generation)<epoch: return
	if not scope.integer(message.get("areaId"),0x80000000,4294967295) or not scope.integer(message.get("role"),0,1): return
	var direction: Variant=message.get("direction")
	if not direction is Array or direction.size()!=3: return
	for component in direction:
		if not (component is int or component is float) or not is_finite(float(component)): return
	var seconds: Variant=message.get("durationSeconds")
	if not (seconds is int or seconds is float) or not is_finite(float(seconds)): return
	var vector:=Vector3(float(direction[0]),float(direction[1]),float(direction[2]))
	if not vector.is_finite(): return
	pending_area_shadow_directions.append({"connection":native_text_connection(),"generation":int(message.generation),"area":int(message.areaId),"role":int(message.role),"direction":vector,"seconds":float(seconds)})
	flush_area_shadow_directions()

func flush_area_shadow_directions() -> void:
	if pending_area_shadow_directions.is_empty(): return
	if closing or not is_instance_valid(world) or world.closed or world.retiring or world.generation!=epoch or not is_instance_valid(environment): return
	var scope: Array=[native_text_connection(),world.get_instance_id(),epoch,world.area_id,environment.get_instance_id()]
	if environment.get_meta("native_header_scope",[])!=scope: return
	var waiting: Array[Dictionary]=[]
	for command in pending_area_shadow_directions:
		if command.connection!=scope[0]: continue
		if command.generation>epoch:
			waiting.append(command)
		elif command.generation==epoch and command.area==world.area_id:
			environment.stock_shadow_stage_direction(world.get_instance_id(),epoch,command.role,command.direction,command.seconds)
	pending_area_shadow_directions=waiting

func flush_area_weather() -> void:
	if pending_area_weather.is_empty() or closing or not is_instance_valid(world) \
			or world.retiring or world.closed or world.generation != epoch or not is_instance_valid(environment): return
	var scope := [native_text_connection(),world.get_instance_id(),epoch,world.area_id,environment.get_instance_id()]
	if environment.get_meta("native_header_scope",[]) != scope: return
	var waiting: Array[Dictionary] = []
	for message in pending_area_weather:
		if message.get("connection",scope[0]) != scope[0]: continue
		var generation := int(message.generation)
		if generation > epoch:
			waiting.append(message)
		elif generation == epoch and int(message.get("areaId",-1)) == world.area_id \
				and world.get_meta(&"alloy_world_output",false):
			if not environment.receive_alloy_weather(world,generation,message.command.weather,true):
				push_error("Invalid area weather command")
	pending_area_weather = waiting

func flush_area_audio() -> void:
	if not is_instance_valid(world) or world.retiring or not is_instance_valid(world.area_audio): return
	var waiting: Array[Dictionary]=[]
	for message in pending_area_audio:
		var generation:=int(message.generation)
		if generation>epoch: waiting.append(message)
		elif generation==epoch and int(message.get("areaId",-1))==world.area_id:
			if message.command.get("placedSound") is Dictionary:
				if is_instance_valid(world.effects) and is_instance_valid(world.effects.world_audio):
					world.effects.world_audio.receive_placed_sound(message.command.placedSound)
			else:
				world.area_audio.receive(message.command)
	pending_area_audio=waiting
func receive_area_audio_pause(mask: int,value: int) -> void:
	# CNWClient::SetPauseState 0x1406e1fc0 applies the primary world
	# clock transition. Per-creature exclusion lists belong to AI.
	if mask<1 or mask>3 or value not in [0,1] or (area_audio_pause_flags & mask)==value: return
	if value==1:
		area_audio_pause_flags |= mask
		area_audio_paused=true
	else:
		area_audio_pause_flags &= ~mask
		if mask==1 or (mask==2 and ((area_audio_pause_flags & 2)!=0 or (area_audio_pause_flags & 1)==0)):
			area_audio_paused=false
	if is_instance_valid(world) and is_instance_valid(world.area_audio): world.area_audio.set_paused(area_audio_paused)
	if is_instance_valid(world) and is_instance_valid(world.effects) and is_instance_valid(world.effects.world_audio):
		world.effects.world_audio.set_placed_paused(area_audio_paused)
	if is_instance_valid(world) and is_instance_valid(world.targeting_feedback):
		world.targeting_feedback.set_pause_flags(area_audio_pause_flags)
func _anchor_entry_camera(position: Vector3) -> bool:
	if not entry_camera.anchor(camera, controller, position, camera_memory, active_camera_mode): return false
	# Consume this only on the first posed CX solve. Explicit attachments
	# queued for this area take precedence, including a request for no search.
	if is_instance_valid(_alloy_renderer): controller.follow_state.state.findClearView = true
	return true

func _camera_mode_height() -> void:
	if is_instance_valid(_alloy_renderer) and is_instance_valid(world) and controller.follow_state != null:
		var player: Dictionary = world.desired.get(world.controlled_id, {}).get("object", {})
		controller.follow_state.state.modeAppearanceHeight = _follow_height(player)

func set_camera_mode(value: int) -> void:
	var changed := value != active_camera_mode
	active_camera_mode=value
	if value in [0,1]: last_non_driving_camera_mode=value
	if is_instance_valid(controller):
		_camera_mode_height()
		controller.set_follow_mode(value)
	if changed and value in [0,1,2] and is_instance_valid(gameplay_ui) and gameplay_ui.controlled_id != -1:
		gameplay_ui.present({"kind":"combat-feedback","type":[258,255,256][value]})
func toggle_camera_mode() -> void:
	# Stock 0x1406f53c0 changes the live mode and leaves camera.mode saved.
	set_camera_mode(last_non_driving_camera_mode if active_camera_mode==2 else 2)
func set_camera_edge_turning(enabled: bool) -> void:
	camera_edge_turning=enabled
	if is_instance_valid(controller): controller.edge_turning=enabled
func set_camera_turn_speed(value: float) -> void:
	camera_turn_speed=value
	if is_instance_valid(controller): controller.turn_speed=camera_turn_speed
func set_camera_wheel_sensitivity(value: float) -> void:
	camera_wheel_sensitivity=value
	if is_instance_valid(controller): controller.wheel_sensitivity=camera_wheel_sensitivity
func set_camera_limit(field: String,value: float) -> void:
	camera_limits[field]=value
	if is_instance_valid(controller): controller.set_preferred_limit(field,value)
func set_dialog_zoom(enabled: bool) -> void:
	dialog_zoom=enabled
	if is_instance_valid(controller): controller.set_dialog_zoom(enabled)
func capture_screen(profile: String) -> void:
	if closing or screen_capture.pending or not is_instance_valid(gameplay_ui) or not gameplay_ui.presentation_admitted: return
	var module: Dictionary=gameplay_ui.desktop.state.get("module",{})
	var caption: String="NWN" if module.is_empty() else gameplay_ui.text.raw(module.get("name",{}))
	var destination:=ProjectSettings.globalize_path("user://") if profile.is_empty() else profile
	var screenshot_input: Node = world_input if is_instance_valid(world_input) and world_input.is_detached_camera_active() else null
	if screenshot_input != null: screenshot_input.set_detached_controls_capture_hidden(true)
	await screen_capture.capture(root,destination,caption)
	if is_instance_valid(screenshot_input): screenshot_input.set_detached_controls_capture_hidden(false)
# The loading owner can retire before the first uncovered CX presentation.
# Keep commands behind the same visible cover as the pointer and camera.
func loading_blocks_gameplay() -> bool:
	return is_instance_valid(loading_screen) and (loading_screen.blocks_input() or \
			(is_instance_valid(_alloy_renderer) and _alloy_renderer.loading_covers_world))

func alloy_entry_blocks_input() -> bool:
	return is_instance_valid(_alloy_renderer) and loading_blocks_gameplay()

func camera_input_blocked() -> bool:
	return alloy_entry_blocks_input()

func configure_camera_preferences() -> void:
	if alloy_entry_blocks_input(): controller.set_gameplay_input_blocked(true)
	if not controller.camera_mode_toggle_requested.is_connected(toggle_camera_mode):
		controller.camera_mode_toggle_requested.connect(toggle_camera_mode)
	controller.edge_turning=camera_edge_turning
	controller.turn_speed=camera_turn_speed
	controller.wheel_sensitivity=camera_wheel_sensitivity
	controller.set_dialog_zoom(dialog_zoom)
	for field in camera_limits: controller.set_preferred_limit(field,camera_limits[field])
func _follow_height(object: Dictionary) -> float:
	var appearance := int(object.get("appearance", {}).get("appearance", -1))
	if appearance >= 0 and is_instance_valid(world.effects):
		var height: Variant = CreatureFields.real(CreatureFields.row(world.effects.tables, "appearance", appearance), "HEIGHT")
		if height != null: return float(height)
	return 1.0

const CameraLifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")

# Hidden objects can keep their server record after their CX placement
# is gone. A model swap instead keeps the same target until it is ready.
func _camera_target_hidden(id: int, object: Dictionary) -> bool:
	if world.hidden.has(id) or world.failed_objects.has(id): return true
	var instance: Node3D = world.instances.get(id)
	if is_instance_valid(instance) and instance.has_method("presentation_draw_enabled") and not instance.presentation_draw_enabled():
		return true
	if object.get("objectType") == 9 and not object.has("staticState"):
		var pose: Variant = world.desired[id].get("model_pose")
		if pose is Dictionary and (pose.is_empty() or pose.get("scale") == 0): return true
	return false

func _follow_subject_id() -> int:
	var controlled: int = world.controlled_id
	if not is_instance_valid(_alloy_renderer) or controller.follow_state == null: return controlled
	var s: Dictionary = controller.follow_state.state
	if not s.has("attachedId"): return controlled
	var id: int = s.attachedId
	var object: Dictionary = world.desired.get(id, {}).get("object", {})
	if controlled == s.attachmentOwner and object.get("id") == id and object.get("areaId") == world.area_id \
			and not object.get("replicationRemoved", false) and not object.get("destroyed", false) \
			and CameraLifetime.matches(world.desired.get(controlled, {}).get("object", {}), s.attachmentOwnerLifetime) \
			and CameraLifetime.matches(object, s.attachmentLifetime) and not _camera_target_hidden(id, object):
		return id
	# A withdrawn server target cannot be revived by a later use of its ID.
	s.erase("attachedId")
	s.erase("attachmentOwner")
	s.erase("attachmentOwnerLifetime")
	s.erase("attachmentLifetime")
	s.findClearView = false
	s.erase("clearViewQueries")
	var point: Variant = world.motion.objects.get(controlled, {}).get("render")
	if point is Vector3 and point.is_finite():
		controller.follow_height = _follow_height(world.desired.get(controlled, {}).get("object", {}))
		controller.follow_state.attach([point.x, point.y, point.z], controller.follow_height)
	controller.notify_camera_cut()
	return controlled

func _follow_subject_ready() -> bool:
	if initial_controlled == null or not world.instances.has(world.controlled_id): return false
	var subject: Node3D = world.instances.get(_follow_subject_id())
	return is_instance_valid(subject) and controller.follow_valid(subject.position)

func _attach_camera(command: Dictionary) -> void:
	if not is_instance_valid(_alloy_renderer) or not is_instance_valid(world): return
	var id: Variant = command.get("objectId")
	if not (id is float or id is int) or not is_finite(float(id)) or id != floor(float(id)) \
			or id < 0 or id > 0xffffffff or not command.get("findClearView") is bool: return
	var object: Dictionary = world.desired.get(int(id), {}).get("object", {})
	# JSON carries numeric object types as floats. Compare the values
	# directly so a fractional or missing type cannot become a valid one.
	var kind: Variant = object.get("objectType")
	if object.get("id") != id or object.get("areaId") != world.area_id or (kind != 5 and kind != 9) \
			or object.get("replicationRemoved", false) or object.get("destroyed", false) \
			or _camera_target_hidden(int(id), object):
		push_warning("Camera attachment unavailable for " + str(id))
		return
	var point: Variant = world.motion.objects.get(int(id), {}).get("render")
	if object.objectType == 9:
		var raw := preload("res://systems/native_render/object_stream.gd").nwn_position(object)
		if raw.size() == 3: point = Vector3(raw[0],raw[1],raw[2])
	if not point is Vector3 or not point.is_finite():
		push_warning("Missing camera attachment position for " + str(id))
		return
	var follow = controller.follow_state
	controller.follow_height = _follow_height(object)
	follow.state.erase("clearViewQueries")
	follow.attach([point.x,point.y,point.z], controller.follow_height, object.objectType == 5, command.findClearView)
	if int(id) == world.controlled_id:
		follow.state.erase("attachedId")
		follow.state.erase("attachmentOwner")
		follow.state.erase("attachmentOwnerLifetime")
		follow.state.erase("attachmentLifetime")
	else:
		follow.state.attachedId = int(id)
		# Commands can precede model admission. Keep the server's identity
		# on both ends, and let the presenter wait for that same binding.
		follow.state.attachmentOwner = world.controlled_id
		follow.state.attachmentOwnerLifetime = CameraLifetime.token(world.desired.get(world.controlled_id, {}).get("object", {}))
		follow.state.attachmentLifetime = CameraLifetime.token(object)
	controller.notify_camera_cut()

func receive_camera_constraint(command: Dictionary, generation := 0) -> void:
	if command.get("kind") not in ["camera-mode","camera-limits","camera-lock","camera-flags","camera-height",
			"camera-location","camera-store","camera-restore","camera-attach"]: return
	# The session can have entered the next area before its first snapshot
	# reaches us. Generation zero denotes the connection before first entry.
	if generation < 0 or (generation > 0 and generation < epoch): return
	if (generation > 0 and generation > epoch) or not entry_camera.anchored \
			or not is_instance_valid(controller) or controller.follow_state == null:
		pending_camera_constraints.append({"generation":generation, "command":command})
		return
	if command.kind == "camera-attach":
		_attach_camera(command)
		return
	if command.kind == "camera-mode":
		set_camera_mode(command.mode)
		return
	var state: Dictionary = controller.follow_state.state
	var restoring: bool = command.kind == "camera-restore" and state.savedCamera != null
	if restoring: _camera_mode_height()
	if not controller.follow_state.apply_command(command): return
	if restoring:
		set_camera_mode(int(state.mode))
		controller.notify_camera_cut()
	elif command.kind == "camera-location" and state.scriptLocation.rate == 0 and int(command.mask) & 7:
		controller.notify_camera_cut()
func flush_camera_constraints() -> void:
	if pending_camera_constraints.is_empty() or not entry_camera.anchored or not is_instance_valid(controller) or controller.follow_state==null: return
	# A Store, mode change and Restore can all arrive before the area's
	# camera has an owner. Apply them once, in the server's order.
	var commands := pending_camera_constraints
	pending_camera_constraints = []
	for request in commands: receive_camera_constraint(request.command, request.generation)
func set_camera_cutscene(enabled: bool) -> void:
	if camera_cutscene==enabled:return
	# Original 51/1 -> 786450 -> 6df430 stores the +630 Tab enable gate.
	camera_cutscene=enabled
	if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.key_bindings):
		gameplay_ui.key_bindings.set_highlight_suppressed(enabled)
func clear_camera_constraints() -> void:
	pending_camera_constraints.clear()
	camera_memory.clear()
	# Stock clears the client cutscene setting on connection teardown. An area
	# replacement clears the conversation camera but keeps this connection state.
	set_camera_cutscene(false)
	if is_instance_valid(controller):
		controller.clear_dialog_camera()
		controller.follow_state=null
func depth_of_field_camera_phases() -> Vector2i:
	var dialog_phase:=0
	if is_instance_valid(controller) and controller.follow_state!=null:
		dialog_phase=int(controller.follow_state.dialog_camera.get("phase",0))
	return Vector2i(dialog_phase,int(camera_cutscene))
func receive_camera_dialog(message: Dictionary,generation: int) -> void:
	if generation!=epoch or not is_instance_valid(controller): return
	controller.receive_dialog(message)
func camera_dialog_inputs() -> Dictionary:
	var dialog: Dictionary=controller.follow_state.dialog_camera
	var result: Dictionary={"paused":bool(area_audio_pause_flags&2)}
	if dialog.phase!=1 or dialog.settled or (dialog.manual_yaw and dialog.manual_zoom): return result
	var speaker=world.instances.get(dialog.speaker)
	if not is_instance_valid(speaker): return result
	var location: Vector3=speaker.position
	result.speaker=[location.x,-location.z,location.y]
	var player: Dictionary=world.desired.get(world.controlled_id,{}).get("object",{})
	var appearance:=int(player.get("appearance",{}).get("appearance",-1))
	if is_instance_valid(world.effects):
		result.sizeCategory=CreatureFields.integer(world.effects.tables.get("appearance",{}),appearance,"SIZECATEGORY")
	return result
func flush_combat() -> void:
	flush_visuals()
	flush_voices()
	flush_script_sounds()
	if not is_instance_valid(world): return
	var waiting: Array=[]
	for entry in pending_combat:
		var message: Dictionary=entry.message; var generation:=int(message.generation)
		if generation>epoch: waiting.append(entry); continue
		if generation!=epoch or int(message.areaId)!=world.area_id: continue
		for row in message.events: row.ageMs=int(row.get("ageMs",0))+maxi(0,Time.get_ticks_msec()-int(entry.received))
		world.receive_combat(message)
	pending_combat=waiting

func receive_whirlwind_feedback(message: Dictionary, generation: int) -> void:
	if is_instance_valid(gameplay_ui):
		gameplay_ui.receive(message,generation)

func flush_visuals() -> void:
	if pending_visual.is_empty() or not is_instance_valid(world) or not is_instance_valid(world.effects): return
	var waiting: Array=[]
	for message in pending_visual:
		var generation:=int(message.generation)
		if generation>epoch: waiting.append(message)
		elif generation==epoch and int(message.areaId)==world.area_id: world.effects.receive_raw(message)
	pending_visual=waiting
func flush_voices() -> void:
	if pending_voice.is_empty() or not is_instance_valid(world) or not is_instance_valid(world.effects): return
	var waiting: Array=[]
	for message in pending_voice:
		var generation:=int(message.generation)
		if generation>epoch: waiting.append(message)
		elif generation==epoch and int(message.areaId)==world.area_id:
			var caption: Callable=gameplay_ui.receive_quick_chat_caption if is_instance_valid(gameplay_ui) else Callable()
			world.effects.creature_voices.receive_raw(message,caption)
	pending_voice=waiting
func flush_script_sounds() -> void:
	if pending_script_sounds.is_empty() or not is_instance_valid(world) or not is_instance_valid(world.effects): return
	var waiting: Array=[]
	for message in pending_script_sounds:
		var generation:=int(message.generation)
		if generation>epoch: waiting.append(message)
		elif generation==epoch and int(message.areaId)==world.area_id: world.effects.script_sounds.receive_raw(message)
	pending_script_sounds=waiting
func tick() -> void:
	if is_instance_valid(frame_profile): frame_profile.start_frame()
	var began:=FrameProfile.begin(); _profile_tick(); FrameProfile.finish("callback_root",began)
func frame_hitch_context() -> Dictionary:
	return {
		"area_id": world.area_id if is_instance_valid(world) else "",
		"generation": epoch,
		"pending_batches": world.batches.size() if is_instance_valid(world) else 0,
		"loading": is_instance_valid(loading_screen) and loading_screen.active,
		"focused": root.has_focus(),
	}
func _protocol_disconnected(poll_error: int, reason: String) -> void:
	# Snapshot the live queue before finish attempts to enqueue its own message.
	report.protocol_disconnect={"poll_error":poll_error,"status":peer.get_status(),"ticks_ms":Time.get_ticks_msec(),
		"incomplete_frame_bytes":frames.pending.size(),"output":protocol_output.snapshot()}
	creation_runtime.event("protocol:disconnect",report.protocol_disconnect)
	fail(reason)

func _receive_protocol_input(available: int, poll_error: int = OK) -> bool:
	# Availability is only a snapshot. A failed get_data can still return a
	# request-sized buffer. Decode only the bytes a nonblocking read confirms.
	var requested := mini(available, 1048576)
	var began := FrameProfile.begin()
	var chunk := peer.get_partial_data(requested)
	if chunk[0] != OK:
		FrameProfile.finish("protocol_read_decode", began)
		if not report.has("protocol_read_error"):
			report.protocol_read_error = {"error":int(chunk[0]), "expected":requested, "bytes":0,
				"ticks_ms":Time.get_ticks_msec(), "status":peer.get_status(), "closing":closing}
			creation_runtime.event("protocol:read-error", report.protocol_read_error)
		if not closing: _protocol_disconnected(poll_error, "Local protocol read failed")
		return false
	var messages := frames.feed(chunk[1])
	FrameProfile.finish("protocol_read_decode", began)
	if not frames.failure.is_empty():
		if not closing: fail(frames.failure)
		return false
	if closing:
		# The finish acknowledgement must bypass the session's snapshot backlog.
		for message in messages: receive(message)
	else:
		began = FrameProfile.begin()
		dispatch_protocol_messages(messages, frames.last_frame_sizes)
		FrameProfile.finish("protocol_apply", began)
	return true

func _poll_protocol_finish() -> bool:
	if peer.poll() != OK or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return false
	flush_protocol_output()
	if protocol_output.failure != OK or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: return false
	var available := peer.get_available_bytes()
	return available <= 0 or _receive_protocol_input(available)

func _profile_tick() -> void:
	if closing: return
	var phase_began := FrameProfile.begin()
	native_clock_prefix()
	FrameProfile.finish("root_clock_prefix_ms", phase_began)
	if closing:return
	if creation_runtime.enabled:creation_runtime.begin_frame(creation_runtime_values())
	phase_began = FrameProfile.begin()
	var poll_error:=peer.poll()
	creation_runtime_phase("frame:poll-after")
	if peer.get_status()==StreamPeerTCP.STATUS_CONNECTED:
		if not authenticated: authenticated=true; send({"kind":"hello","token":ticket.token,"runtimeFeatures":runtime_features_snapshot()}); ticket.clear()
		var count:=peer.get_available_bytes()
		if count > 0 and not _receive_protocol_input(count, poll_error): return
	elif authenticated:
		_protocol_disconnected(poll_error, "Local protocol session disconnected")
		return
	# Complete one admitted OS-key burst after protocol changes and before output.
	if is_instance_valid(keyboard) and keyboard.frame_input_admission and keyboard.can_process():keyboard.flush_input_frame()
	flush_protocol_output()
	creation_runtime_phase("frame:protocol-after")
	FrameProfile.finish("root_protocol",phase_began)
	phase_began = FrameProfile.begin()
	native_clock_post_receive()
	FrameProfile.finish("root_post_receive_ms", phase_began)
	if closing or not is_instance_valid(world) or native_snapshot_transition_waiting(): return
	_sync_creature_look()
	phase_began = FrameProfile.begin()
	var now:=Time.get_ticks_usec()
	if not _alloy_functional_check:
		if previous>0:
			samples.append((now-previous)/1000.0)
			if interactive and samples.size()>4096: samples=samples.slice(2048)
		previous=now
	if presentation_stats.is_empty() or now-stats_at>100000:
		creation_runtime_phase("frame:stats-before")
		var stats_began := FrameProfile.begin()
		presentation_stats=preload("res://systems/native_render/presentation_counters.gd").capture(world); stats_at=now
		FrameProfile.finish("root_stats", stats_began)
		if is_instance_valid(label) and not _alloy_functional_check:
			label.text="%.1f FPS , Native Godot , %s , %s\n%d/%d entities , %d/%d tiles , %d pending batches\n%d meshes , %d textures" % [Engine.get_frames_per_second(),module_name,server_label,presentation_stats.entities,presentation_stats.desired,presentation_stats.terrain.get("rendered_tiles",0),presentation_stats.terrain.get("tiles",0),presentation_stats.pending_batches,presentation_stats.pool.meshes_created,presentation_stats.pool.textures_created]
			if not presentation_stats.failed_objects.is_empty(): label.text+="\n%d object visuals failed · details retained in diagnostics"%presentation_stats.failed_objects.size()
	var state: Dictionary=presentation_stats
	creation_runtime_phase("frame:stats-after")
	if not walkmesh_registered and is_instance_valid(world.surface) and world.surface.ready(): registry.register_walkmesh(world.surface); walkmesh_registered=true
	FrameProfile.finish("root_bookkeeping_ms", phase_began)
	phase_began=FrameProfile.begin()
	var camera_stage_began := FrameProfile.begin()
	if initial_controlled==null and not entry_camera.anchored:
		var pending_pose: Dictionary=world.object_pose(world.desired[world.controlled_id].object) if world.desired.has(world.controlled_id) else {}
		if not pending_pose.is_empty() or world.has_priority_origin:
			var position: Vector3=pending_pose.position if not pending_pose.is_empty() else world.priority_origin
			if _anchor_entry_camera(position):
				flush_camera_constraints()
				world.stats.camera_anchor_ms=(Time.get_ticks_usec()-world.opened_at)/1000.0
	if world.instances.has(world.controlled_id):
		var position: Vector3=world.instances[world.controlled_id].position
		if initial_controlled==null:
			initial_controlled=position; _anchor_entry_camera(position)
			flush_camera_constraints()
			world.stats.controlled_camera_bound_ms=(Time.get_ticks_usec()-world.opened_at)/1000.0
		FrameProfile.finish("camera_entry_anchor_ms", camera_stage_began)
		camera_stage_began = FrameProfile.begin()
		var movement: Dictionary=world.motion.objects.get(world.controlled_id,{})
		if not movement.is_empty():
			var dialog_inputs:=camera_dialog_inputs() if controller.follow_state!=null and not controller.follow_state.dialog_camera.is_empty() else {}
			var attached := _follow_subject_id()
			var subject: Node3D = world.instances.get(attached)
			if is_instance_valid(subject):
				var native := is_instance_valid(_alloy_renderer)
				var height := _follow_height(world.desired.get(attached, {}).get("object", {})) if native else 1.0
				controller.follow_frame(subject.position,rad_to_deg(atan2(movement.orientation.y,movement.orientation.x)),int(movement.animation),root.get_process_delta_time(),height,dialog_inputs,native_camera_obstruction_inputs(),
					subject if native else null)
		FrameProfile.finish("camera_follow_ms", camera_stage_began)
		camera_stage_began = FrameProfile.begin()
		native_camera_view_updated(position)
		FrameProfile.finish("camera_view_publication_ms", camera_stage_began)
		maximum_distance=maxf(maximum_distance,position.distance_to(initial_controlled))
	FrameProfile.finish("root_camera",phase_began)
	creation_runtime_phase("frame:camera-after")
	phase_began = FrameProfile.begin()
	var load_errors: Array=[]
	for failure in state.errors: load_errors.append(str(failure))
	for failure in world.terrain.diagnostics.get("errors",[]): load_errors.append(str(failure))
	var anchored := _follow_subject_ready()
	var terrain_ready: bool=world.ready_for_admission()
	if terrain_ready and acknowledged != epoch:
		var arrival := entry_player_arrival(native_text_connection(), epoch, world.area_id)
		if not arrival.is_empty() and not arrival.has("terrain_eligible_usec"):
			arrival.terrain_eligible_usec = Time.get_ticks_usec()
	var player_ready: bool=world.ready_for_control()
	var entities_ready: bool=loading_screen.blocks_input() and load_errors.is_empty() and terrain_ready and player_ready and anchored and not loading_screen.minimum_visible_time_met() and entry_entities_complete()
	var milestones := {"terrain":terrain_ready,"player":player_ready,"camera":anchored,"entities":entities_ready,"tiles":world.terrain.completed_tiles,"total_tiles":world.terrain.definition.get("tiles",[]).size(),"errors":load_errors}
	# Admission, camera follow and asset publication must continue before
	# Alloy draws. Only reveal and player input wait for the actual image.
	if loading_screen.active and is_instance_valid(_alloy_renderer):
		milestones.presented = _alloy_renderer.world_presented(world, epoch)
	loading_screen.advance(epoch, milestones)
	if milestones.has("presented") and not loading_screen.active and is_instance_valid(controller):
		controller.set_gameplay_input_blocked(camera_input_blocked())
	if model_pipeline_warmup != null and loading_screen.blocks_input():model_pipeline_warmup.prepare(root,world,loading_screen)
	complete_native_entry_loading(load_errors)
	if render_pool.scenery_publication_budget_us>render_pool.publication_budget_us:update_native_publication_loading(load_errors)
	gameplay_ui.set_gameplay_visible(gameplay_presentation_allowed())
	creation_runtime_phase("frame:loading-after")
	if not load_errors.is_empty(): report.area_loading_error=load_errors
	if state.admission_ready and acknowledged!=epoch: acknowledged=epoch; send({"kind":"area-ready","generation":epoch,"areaId":world.area_id})
	FrameProfile.finish("root_gameplay_presentation_ms", phase_began)
	var observation_now:=Time.get_ticks_msec()
	if observation_now-observed_at>500:
		observed_at=observation_now
		var observation_mode := ObservationMode.FULL
		var ready: bool = state.ready
		if args.get("steady-observation-ms", "") == "2000":
			ready = world.ready_for_control()
			observation_mode = steady_observation_mode(observation_now, [world.get_instance_id(), epoch, world.area_id, ready, FrameProfile.enabled], ready)
		if observation_mode != ObservationMode.SKIP:
			var observation := {"kind": "observed", "generation": epoch, "areaId": world.area_id}
			phase_began = FrameProfile.begin()
			if observation_mode == ObservationMode.STEADY:
				observation.state_schema = "steady-profile-v1"
				observation.state = steady_world_observation(ready)
			else:
				observation.state = world.snapshot(false)
			FrameProfile.finish("root_observation_world_ms", phase_began)
			phase_began = FrameProfile.begin()
			observation.ui_startup = gameplay_ui.startup_snapshot() if is_instance_valid(gameplay_ui) else {}
			observation.protocol_output = protocol_output.snapshot()
			observation.record_selection = gameplay_ui.desktop.sheet.selection_timings.duplicate() if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.desktop) else {}
			observation.controlledDistance = maximum_distance
			if not _alloy_functional_check:
				observation.fps = Engine.get_frames_per_second()
			FrameProfile.finish("root_observation_metadata_ms", phase_began)
			phase_began = FrameProfile.begin()
			observation.frame_profile = frame_profile.snapshot() if is_instance_valid(frame_profile) else {}
			FrameProfile.finish("root_observation_summary_ms", phase_began)
			phase_began = FrameProfile.begin()
			send(observation)
			FrameProfile.finish("root_observation_send_ms", phase_began)
			if interactive and str(args.get("capture-preview","false"))=="true" and DisplayServer.get_name()!="headless" and state.ready and state.pending_batches==0 and not preview_captured:
				preview_captured=true; capture_preview.call_deferred()
		elif is_instance_valid(frame_profile) and FrameProfile.enabled:
			# Keep the rolling summary up to date between full observations.
			phase_began = FrameProfile.begin()
			frame_profile.refresh_summary()
			FrameProfile.finish("root_observation_summary_ms", phase_began)
	creation_runtime_phase("frame:end")
func gameplay_presentation_allowed() -> bool:
	# Readiness gates the first reveal. Later appearance/reference preparation
	# must not hide an admitted HUD or steal text focus. New epochs explicitly
	# hide the canvases before opening their world, so this latch cannot cross
	# an area boundary. Server phase/connection gates remain in the session owner.
	return not closing and is_instance_valid(world) and (gameplay_ui.presentation_admitted or world.ready_for_control()) and not loading_screen.blocks_input()
func capture_preview() -> void:
	await RenderingServer.frame_post_draw
	if closing: return
	# GPU readback and PNG encoding are diagnostic work, not asset loading.
	# Keep their wall cost explicit and allow benchmark drivers to omit them.
	var began:=Time.get_ticks_usec(); var image:=root.get_texture().get_image()
	var readback_ms:=(Time.get_ticks_usec()-began)/1000.0
	began=Time.get_ticks_usec(); var error:=image.save_png(str(args.report).trim_suffix(".json")+".ready.png")
	report.diagnostic_preview={"readback_ms":readback_ms,"png_ms":(Time.get_ticks_usec()-began)/1000.0,"error":error,"frame":Engine.get_process_frames()}
func profile_control(command: Dictionary) -> void:
	# Diagnostic ablations only. These modes intentionally alter the workload;
	# their FPS is never accepted as a graphics-preserving optimization.
	if not is_instance_valid(world): return
	var mode:=str(command.get("mode","baseline"))
	if mode=="close": shutdown(); return
	root.disable_3d=is_instance_valid(_custom_renderer) or is_instance_valid(_alloy_renderer) or mode=="no-3d"
	root.scaling_3d_scale=0.5 if mode=="half-resolution" else 1.0
	root.debug_draw=Viewport.DEBUG_DRAW_UNSHADED if mode=="unshaded" else Viewport.DEBUG_DRAW_DISABLED
	for actor in world.instances.values():
		if actor.has_method("set_animation") and is_instance_valid(actor.rigs):
			actor.rigs.set_process(mode!="no-animation")
			for mesh in actor.meshes:
				var body=mesh.get_meta("collision_body") if mesh.has_meta("collision_body") else null
				if not is_instance_valid(body): continue
				if mode=="no-actor-picking" and body.get_parent()==mesh:
					body.set_meta("profile_local",body.transform); body.reparent(world,true); body.collision_layer=0
				elif mode!="no-actor-picking" and body.get_parent()!=mesh:
					body.reparent(mesh,false); body.transform=body.get_meta("profile_local",Transform3D.IDENTITY); body.collision_layer=Registry.TARGET_LAYER
	for child in world.get_children():
		if child.get_script()==Lights: child.set_limit(0 if mode=="no-point-shadows" else native_point_shadow_limit())
	if mode=="capture": capture_preview.call_deferred()
func fail(reason: String) -> void:
	report.failure=reason; shutdown()
func cancel_loading() -> void:
	shutdown()
func keyboard_context() -> Dictionary:
	if loading_blocks_gameplay(): return {}
	if closing or not is_instance_valid(world) or not world.ready_for_control() or not world.motion.objects.has(world.controlled_id): return {}
	var state: Dictionary=world.motion.objects[world.controlled_id]
	var object: Dictionary=world.desired.get(world.controlled_id,{}).get("object",{})
	var replicated: Dictionary=object.get("replicated",{})
	var position: Array=replicated.get("position",[])
	if position.size()<3: return {}
	var player_flags:=int(object.get("playerState",{}).get("playerFlags",0))
	# Stock held drive tests the replicated creature drive bit and player
	# control flag before interpreting a direction.
	var ai_flags:=int(replicated.get("field8D4",0))
	var drive_enabled:=bool(player_flags&0x800)
	var drive_allowed:=bool(ai_flags&2) and drive_enabled
	return {"identity":"%s/%s/%s"%[epoch,world.controlled_id,state.lifetime],"id":world.controlled_id,"state":state,"position":Vector3(position[0],position[1],position[2]),"object_type":int(object.get("objectType",0)),"ai_flags":ai_flags,"drive_enabled":drive_enabled,"drive_allowed":drive_allowed,"force_walk":bool(player_flags&0x80),"ready_waypoint_mode":int(replicated.get("field8D6",0)),"ready_waypoint_target_id":int(replicated.get("field8D8",0x7f000000))}
var stock_movement_sequence := StockMovementSequence.new()

func stock_ready_waypoint_ground(actor_id: int, point: Vector3, previous_z: float) -> Variant:
	if not is_instance_valid(world) or actor_id != world.controlled_id or not world.ready_for_control(): return null
	if not world.motion.support_query.is_valid(): return null
	var support: Variant = world.motion.support_query.call(point,previous_z)
	if support is Dictionary and support.get("available",false) and support.get("position") is Vector3 and support.position.is_finite():
		return support.position
	return null

func stock_ready_waypoint_target(actor_id: int, target_id: int) -> Variant:
	if not is_instance_valid(world) or actor_id != world.controlled_id or not world.ready_for_control(): return null
	var target: Dictionary = world.desired.get(target_id,{}).get("object",{})
	if int(target.get("objectType",0)) != 5 or int(target.get("areaId",-1)) != world.area_id \
		or target.get("replicationRemoved",false) or not world.motion.objects.has(target_id):
		return null
	var point: Vector3 = world.motion.objects[target_id].render
	return point if point.is_finite() else null

func reserve_stock_move_sequence(actor_id: int) -> int:
	if not is_instance_valid(world) or actor_id != world.controlled_id or not world.ready_for_control(): return -1
	var source: Dictionary = world.desired.get(actor_id,{}).get("object",{})
	return stock_movement_sequence.reserve(native_text_connection(),source)

func stamp_stock_movement(value: Dictionary) -> bool:
	var kind: String = value.get("kind","")
	var drive: bool = kind == "drive" and value.get("operation") in ["drive","ready-waypoint"]
	var waypoint: bool = kind in ["walk","walk-group"] or kind == "interact" and (value.get("action") == "trigger.transition" \
			or value.get("action") == "door.transition" and value.has("position"))
	var connection: Variant = native_text_connection()
	if connection == null or not (drive or waypoint): return true
	var controlled: int = world.controlled_id
	if drive and int(value.get("actorId",-1)) != controlled: return false
	var source: Dictionary = world.desired.get(controlled,{}).get("object",{})
	var witness := StockMovementSequence.witness(connection,source)
	if witness.is_empty(): return false
	var sequence := int(value.get("sequence",-1))
	if sequence < 0 and waypoint: sequence = stock_movement_sequence.reserve(connection,source)
	if sequence < 0 or sequence > 255: return false
	value.sequence = sequence
	value.sequenceOwner = witness
	return true

# Only a successful enqueue can advance CX's sent-heading latch.
# Remote acceptance and replication are independent of this synchronous result.
var _drive_enqueued := false

func send_drive_command(value: Dictionary) -> bool:
	_drive_enqueued=false
	player_command(value)
	return _drive_enqueued

func player_command(value: Dictionary) -> void:
	if loading_blocks_gameplay(): return
	if not is_instance_valid(world) or not world.ready_for_control() or not stamp_stock_movement(value): return
	value.generation=epoch; value.areaId=world.area_id; send(value)

func object_name(source: Dictionary) -> String:
	var name_data: Variant=source.get("item",{}).get("name",source.get("replicated",{}).get("name",source.get("appearance",{}).get("name",source.get("staticState",{}).get("name",{}))))
	if name_data is Dictionary:
		if not str(name_data.get("text","")).is_empty(): return str(name_data.text)
		var value:=(str(name_data.get("firstName",{}).get("text",""))+" "+str(name_data.get("lastName",{}).get("text",""))).strip_edges()
		if not value.is_empty(): return value
	return {5:"Creature",6:"Item",9:"Object",10:"Door"}.get(int(source.objectType),"Object")
func instance_ready(id: int,source: Dictionary,instance) -> void:
	var began:=FrameProfile.begin(); _profile_instance_ready(id,source,instance); FrameProfile.finish("selection_registration_ms",began)
func _profile_instance_ready(id: int,source: Dictionary,instance) -> void:
	var phase_began:=FrameProfile.begin()
	# All visual sources, including non-interactable scenery, get only a small
	# provenance stamp. Selection registry eligibility remains unchanged.
	var text_context:=preload("res://systems/native_data/overhead_speech_scope.gd").context(native_text_connection(),epoch,world.area_id)
	var alloy_model:=is_instance_valid(_alloy_renderer) and int(source.get("objectType",-1)) in [5,9]
	preload("res://systems/native_data/overhead_speech_anchor.gd").stamp(instance,source,text_context,alloy_model)
	# Wake only an already-admitted popup candidate at actual visual publication.
	# This follows the identity stamp and also covers non-interactable speakers;
	# no world scan or new raw entity update is needed when a model finishes.
	if not is_instance_valid(_alloy_renderer) and text_context.get("ready",false) and is_instance_valid(gameplay_ui) and gameplay_ui.has_method("popup_visual_ready"):
		gameplay_ui.popup_visual_ready(id,source,[text_context.connection,text_context.generation,text_context.areaId])
	FrameProfile.finish("instance_ready_selection_speech_ms",phase_began)
	phase_began=FrameProfile.begin()
	var row:={"eligible":false}
	if not instance.has_meta("native_selection_scope"):
		var lifetime:=preload("res://systems/native_data/entity_presentation_lifetime.gd").token(source)
		var selection_scope: Array=[world.get_instance_id(),world.generation,world.area_id,id,lifetime]
		instance.set_meta("native_selection_scope",selection_scope)
		# The live renderer retires these physical owners through the registry
		# and their model alpha states before any Parts are disposed.
		const ActorVisual=preload("res://systems/native_render/actor_instance.gd")
		const Template=preload("res://systems/native_render/model_template.gd")
		var owned: bool=world.instances.get(id)==instance and instance.get_parent()==world
		var valid_scene: bool=instance.is_inside_tree() and not instance.is_queued_for_deletion() and not world.closed and not world.retiring
		var valid_scope: bool=int(source.get("areaId",-1))==world.area_id and lifetime[0][1] and lifetime[1][1]
		if (instance is ActorVisual or instance is Template.Placement) and owned and valid_scene and valid_scope and not instance.retired:
			instance.set_meta("native_selection_managed_scope",selection_scope.duplicate(true))
	var pointer_eligible:=Interaction.eligible(source,world.area_id)
	var tab_admitted:=_native_tab_admission(source) if pointer_eligible or (int(source.objectType)==9 and not source.get("staticState") is Dictionary) else true
	if pointer_eligible or _native_tab_only_placeable(id,source,instance,tab_admitted):
		var role:=Registry.HighlightPalette.role(source,-1)
		row={"id":id,"name":object_name(source),"type":int(source.objectType),"eligible":pointer_eligible,
			"tab_only":not pointer_eligible,"tab_admitted":tab_admitted,"hilite_role":role,"hilite_pointer_role":Registry.HighlightPalette.pointer_role(source,role),
			"hilite_override":Registry.HighlightPalette.received_override(source),
			"color":"#66ff99" if int(source.objectType)==5 else "#55ddff"}
	FrameProfile.finish("instance_ready_selection_identity_ms",phase_began)
	phase_began=FrameProfile.begin()
	if registry.register_native(id,row,instance): hud.queue_refresh_entities()
	FrameProfile.finish("instance_ready_selection_registry_ms",phase_began)
func native_tab_reveal_changed(owner: Node3D,id: int,instance: Node3D,phase: int) -> void:
	if owner==world and is_instance_valid(registry):registry.set_tab_reveal_phase(id,instance,phase)
func native_tab_reveal_scope_retired(owner: Node3D) -> void:
	if owner==world and is_instance_valid(registry):registry.clear_tab_reveal_scope()

func _native_tab_only_placeable(id: int,source: Dictionary,instance: Node3D,admitted: bool) -> bool:
	if int(source.get("objectType",0))!=9 or int(source.get("areaId",-1))!=world.area_id:
		return false
	if source.get("staticState") is Dictionary or source.get("replicationRemoved",false) or source.get("destroyed",false):
		return false
	# 5/8 or a common U can enable a placeable initially rejected by A.
	# It gets a Tab owner without changing existing pointer eligibility.
	var received: Dictionary=source.get("replicated",{})
	return admitted and received.has("nativeHighlightAdmission") or registry.tab_latched(id,instance)

func _native_tab_admission(source: Dictionary) -> bool:
	if int(source.objectType) not in [5,6,9,10]:return true
	var received: Dictionary=source.get("replicated",{})
	if received.has("nativeHighlightAdmission"):
		return bool(received.nativeHighlightAdmission)
	# Older captures store the original BOOL under its wire field name.
	var common: Dictionary=received.get("light",{})
	if common.has("field264"):
		return bool(common.field264)
	return bool(received.get("field264",true)) if int(source.objectType)==9 else true

func native_text_connection() -> Variant:
	# Offline/base entry has no admitted connection. The session entry supplies
	# its accepted owner; a received text event can never choose this value.
	return null
func native_tile_borders_enabled() -> bool:return true
func native_render_cloaks_enabled() -> bool:return true
func _configure_world_hud() -> void:
	hud.alloy_nameplates = gameplay_ui.alloy_party
	hud.configure(registry,camera)
	hud.enable_live_mode()
	if not gameplay_ui.alloy_party:
		hud.metrics.hide()
		hud.bind_gameplay(gameplay_ui)
		hud.mouseover_feedback_enabled = native_mouseover_feedback_enabled()

func _configure_world_input() -> void:
	if gameplay_ui.alloy_party: world.instance_removed.connect(world_input.retire_plate_hover)
	world_input.configure(registry,camera,hud,gameplay_ui.alloy_plates.feedback_targets if gameplay_ui.alloy_party else Callable())
	world_input.camera_controller=controller
	world_input.action=world_action.bind(true) if gameplay_ui.alloy_party else world_action

func native_mouseover_feedback_enabled() -> bool:return true
func native_hilite_enabled() -> bool:return true
func native_hilite_glow_enabled() -> bool:return true
func native_hilite_colors() -> Dictionary:return Registry.HighlightPalette.DEFAULTS
func native_hilite_channel_palette() -> Dictionary:return {}
func configure_world_highlights() -> void:
	registry.configure_live_highlights(world.references.assets,catalog,world.pool,
		native_hilite_enabled(),native_hilite_glow_enabled(),native_hilite_colors(),native_hilite_channel_palette())
	if is_instance_valid(world.effects):world.effects.configure_effect_highlight_writer(registry.set_effect_highlight)
	if glow_pipeline_warmup != null: glow_pipeline_warmup.request(root,world,registry.native_highlight,loading_screen,environment)
func native_can_click_self() -> bool:return true
func native_loadscreen_hints_in_chatlog() -> bool:return true
func native_hide_quick_chat_log() -> bool:return false
func native_log_chat_window() -> bool:return false
func native_log_speech_text() -> bool:return false
func native_log_emotes() -> bool:return false
func native_self_cast_confirmation(_field: String) -> bool:return false
func pointer_click_excluded_actor(ctrl_pressed: bool) -> int:
	# Stock PerformLButtonDownAction (0x1406f02c0) admits the controlled
	# actor when either the preference or the Ctrl modal is set.
	return world.controlled_id if is_instance_valid(world) and not ctrl_pressed and not native_can_click_self() else -1
func configure_gameplay_pointer(_pointer) -> void:
	pass
func native_combat_feedback_preferences() -> Dictionary:
	return {"floatingFeedback": true, "damageTotalsOnly": false}
func native_text_anchor(id: int,witness: Array,scope: Array) -> Dictionary:
	if closing or not is_instance_valid(world) or world.closed or world.retiring or not is_instance_valid(gameplay_ui):return {"ready":false,"retired":true}
	var connection: Variant=native_text_connection()
	if not connection is int or connection<0 or connection>9007199254740991 or epoch<0 or epoch>9007199254740991 or world.area_id<0 or world.area_id>4294967295 or scope!=[connection,epoch,world.area_id]:
		return {"ready":false,"retired":true}
	var source: Dictionary=world.desired.get(id,{}).get("object",{})
	return preload("res://systems/native_data/overhead_speech_anchor.gd").project_in_scope(world.instances.get(id),source,witness,scope,camera)
func native_script_floating_anchor(id: int,witness: Array,scope: Array,height: float) -> Dictionary:
	if closing or not is_instance_valid(world) or world.closed or world.retiring:return {"ready":false,"retired":true}
	var source: Dictionary=world.desired.get(id,{}).get("object",{})
	var pose: Dictionary=world.motion.pose(id) if world.motion.objects.has(id) else world.object_pose(source) if not source.is_empty() else {}
	var point: Variant=world.to_global(pose.position) if pose.get("position") is Vector3 else null
	return preload("res://systems/native_data/script_floating_anchor.gd").project(source,witness,scope,preload("res://systems/native_data/overhead_speech_scope.gd").context(native_text_connection(),epoch,world.area_id),point,height,camera)
func native_script_floating_object_delta(id: int,witness: Array,scope: Array) -> Variant:
	if closing or not is_instance_valid(world) or world.closed or world.retiring:return null
	var source: Dictionary=world.desired.get(id,{}).get("object",{})
	var current:=preload("res://systems/native_data/overhead_speech_scope.gd").context(native_text_connection(),epoch,world.area_id)
	if not preload("res://systems/native_data/script_floating_anchor.gd").current(source,witness,scope,current):return null
	# This is the established nominal native movement clock. Special original
	# timer-selection/time-stop state is not inferred from GUI frame seconds.
	return world.motion.last_delta_ms if world.motion.last_delta_frame==Engine.get_process_frames() else null
var last_ground_click_xy := Vector2.ZERO
var last_ground_click_ms := -1

func ground_click_ticks_ms() -> int:
	return Time.get_ticks_msec()

func duplicate_ground_click(point: Vector2, now_ms: int) -> bool:
	if last_ground_click_ms < 0: return false
	var elapsed := (now_ms - last_ground_click_ms) & 0xffffffff
	if elapsed >= 0x80000000: elapsed -= 0x100000000
	if elapsed > 1000: return false
	# Stock click gate rounds each subtract, multiply and sum to binary32.
	const Motion = preload("res://systems/network_motion.gd")
	var x := Motion.f(last_ground_click_xy.x - point.x)
	var y := Motion.f(last_ground_click_xy.y - point.y)
	return Motion.f(Motion.f(x * x) + Motion.f(y * y)) < Motion.f(0.01)

func sync_stock_group_selection() -> bool:
	return is_instance_valid(world) and stock_group_selection.sync_scope(native_text_connection(),epoch,world.area_id)

func toggle_stock_group_member(id: int) -> bool:
	return sync_stock_group_selection() and stock_group_selection.toggle(id)

static func missed_ground_hit(origin: Vector3, direction: Vector3, height: float) -> Dictionary:
	# PerformLButtonDownAction 0x1406f0509–0x1406f058f. On a scene miss,
	# project onto the controlled actor's native Z plane (Godot Y).
	if not origin.is_finite() or not direction.is_finite() or not is_finite(height) or direction.y >= 0.0: return {}
	var distance := MovementMotion.f(MovementMotion.f(height-origin.y)/direction.y)
	if not is_finite(distance) or distance <= 0.0: return {}
	var point := origin + direction * distance
	if not point.is_finite() or point.length() < 0.0001: return {}
	return {"id":-1,"position":point,"projected_miss":true}

func project_missed_ground_click(screen: Vector2, segment := PackedVector3Array()) -> Dictionary:
	if not is_instance_valid(camera) or not is_instance_valid(world) or not world.ready_for_control(): return {}
	if is_instance_valid(gameplay_ui) and is_instance_valid(gameplay_ui.desktop) and not gameplay_ui.desktop.target.is_empty(): return {}
	var state: Dictionary = world.motion.objects.get(world.controlled_id,{})
	if not state.get("render") is Vector3: return {}
	if not walkmesh_registered or not is_instance_valid(world.surface): return {}
	if not camera.is_inside_tree() or not camera.get_viewport().get_visible_rect().has_point(screen): return {}
	var hit: Dictionary
	if is_instance_valid(registry) and registry.alloy_pointer_bound:
		if segment.size() != 2: return {}
		hit = missed_ground_hit(segment[0], segment[1] - segment[0], state.render.z)
	elif is_instance_valid(_alloy_renderer) or world.get_meta(&"alloy_world_output", false):
		return {}
	else:
		var pixel := Vector2(Vector2i(screen))
		hit = missed_ground_hit(camera.project_ray_origin(pixel),camera.project_ray_normal(pixel),state.render.z)
	if hit.is_empty(): return {}
	# Never turn a miss beyond the area into a fabricated destination.
	var area: Dictionary = world.surface.definition
	var point: Vector3 = hit.position
	if point.x < 0.0 or point.x > 10.0*int(area.get("width",0)) or point.z > 0.0 or -point.z > 10.0*int(area.get("height",0)): return {}
	return hit

func dispatch_pointer_waypoint(command: Dictionary, hit: Dictionary) -> bool:
	# Only pointer walks pass through MouseLook. CX Interact owns the
	# explicit walk-past path for exits and calls dispatch_ground_waypoint.
	if is_instance_valid(_alloy_renderer) and (not is_instance_valid(gameplay_ui) \
			or gameplay_ui.alloy_interact == null or not gameplay_ui.alloy_interact.pointer_walk_allowed()):
		return false
	# 0x1406f058f clears R15D on a miss. It is the gui_walkto argument for
	# both the group and ordinary paths (0x1406f0ccd, 0x1406f0cee).
	var show_marker := not bool(hit.get("projected_miss",false))
	if hit.get("shift_pressed",false) and sync_stock_group_selection() and stock_group_selection.has_members():
		command.kind = "walk-group"
		command.selectionIds = stock_group_selection.raw_ids()
		command.run = bool(hit.get("double_click",false))
		command.fractional = 0
		if not stamp_stock_movement(command): return false
		report.pointer_commands = int(report.get("pointer_commands",0)) + 1
		send(command)
		if show_marker and is_instance_valid(world.targeting_feedback): world.targeting_feedback.begin_walk(command.position)
		return true
	return dispatch_ground_waypoint(command,show_marker)

func dispatch_ground_waypoint(command: Dictionary, show_marker: bool = true) -> bool:
	var point: Vector3 = MovementMotion.vector(command.position)
	# Stock 0x1406f36c6 displays real ground hits before duplicate and
	# clearance checks. A marker alone does not confirm a sent waypoint.
	if show_marker and is_instance_valid(world.targeting_feedback): world.targeting_feedback.begin_walk(command.position)
	if duplicate_ground_click(Vector2(point.x,point.y),ground_click_ticks_ms()): return false

	var actor_id: int = world.controlled_id
	var state: Dictionary = world.motion.objects.get(actor_id,{}) if world is World else {}
	var collision = world.drive_collision if world is World else null
	var local_collision: bool = is_instance_valid(collision) and collision.has_method("stock_click_clearance") and not state.is_empty()
	if local_collision and collision.stock_click_clearance(actor_id,state.render,point) == 0:
		var region := stock_click_region.check(world.surface,state.render,point)
		if region.available and not region.reachable:
			if is_instance_valid(gameplay_ui): gameplay_ui.gui_sound_requested.emit("gui_nowalk")
			return false

	if not stamp_stock_movement(command): return false
	if is_instance_valid(keyboard): keyboard.stop()
	if local_collision:
		var source: Dictionary = world.desired.get(actor_id,{}).get("object",{})
		var received_state: Dictionary = source.get("replicated",{})
		if int(source.get("playerState",{}).get("playerFlags",0)) & 0x80: command.run = false
		var attempt: bool = (int(received_state.get("field8D4",0)) & 2) != 0
		var target_id := int(received_state.get("field8D8",-1))
		var target: Dictionary = world.desired.get(target_id,{}).get("object",{})
		if int(received_state.get("field8D6",0)) == 2 and int(target.get("objectType",0)) == 5 and not target.get("replicationRemoved",false):
			attempt = attempt and MovementMotion.length32(point - state.render) >= MovementMotion.f(1.5)
		if attempt and not MovementPreview.blocked(int(state.animation)):
			var clear := func(start: Vector3, end: Vector3) -> bool: return collision.stock_click_clearance(actor_id,start,end) == 1
			var path := MovementPreview.path(state.position,point,state.render,clear,0)
			if not path.is_empty():
				world.motion.preview(actor_id,{"animation":4 if command.run else 2},path.target,0)
				command.clientPath = true

	report.pointer_commands = int(report.get("pointer_commands",0)) + 1
	send(command)
	last_ground_click_xy = Vector2(point.x,point.y)
	last_ground_click_ms = ground_click_ticks_ms()
	if not state.is_empty() and command.has("sequence"): state.driveSequence = command.sequence
	return true

func world_action(hit: Dictionary, from_pointer := false) -> bool:
	if loading_blocks_gameplay(): return false
	var desktop=gameplay_ui.desktop if is_instance_valid(gameplay_ui) else null
	if is_instance_valid(desktop) and desktop.world_click(hit): return false
	if not is_instance_valid(world) or not world.ready_for_control(): return false
	var id:=int(hit.get("id",-1)); var kind:=int(hit.get("entity",{}).get("type",0)); var base:={"generation":epoch,"areaId":world.area_id}
	if hit.has("nearby_request_id"):
		if id < 0 or kind not in [5, 6, 7, 9, 10] or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return false
		base.nearbyRequestId = hit.nearby_request_id
		base.actorId = world.controlled_id
	var selected_object: Dictionary=world.desired.get(id,{}).get("object",{})
	if selected_object.is_empty() and is_instance_valid(transition_targets): selected_object=transition_targets.objects.get(id,{})
	if id>=0 and not Interaction.eligible(selected_object,world.area_id): return false
	if kind == 5 and hit.get("ctrl_pressed",false) and toggle_stock_group_member(id): return false
	if id==world.controlled_id: return false
	if id>=0 and kind in [5,9,10]:
		# Only physical default clicks enter the CX click-to-lock hook.
		# Interact uses the original default action after its own selection.
		if from_pointer and gameplay_ui.alloy_interact.tab_click(id): return false
		var action:="object.use"
		var creature: Dictionary = selected_object.get("replicated", {})
		# Use the server's corpse target, just as its existing Loot action does.
		if kind==5 and not (int(creature.get("field8D4",-1)) == 0 and bool(creature.get("stats",{}).get("field4E8",false))):
			var attack:=Interaction.creature_hostile(selected_object)
			if attack and is_instance_valid(desktop):
				for entry in desktop.state.get("players",[]):
					if Interaction.roster_current_object_id(entry)==id:
						attack=false
						break
			action="combat.attack" if attack else "conversation.start"
		if kind==10:
			var state: Dictionary=world.desired.get(id,{}).get("object",{}).get("replicated",{})
			# Original SetOpenState140423230 / client creation796dd0.
			var opened:=int(state.get("doorOpenState",{22:0,50:1,51:2,72:3}.get(int(state.get("animation",-1)),-1)))
			if opened<0: return false
			action="door.transition" if opened>0 and bool(state.get("hasTransition",false)) else ("door.open" if opened==0 else "door.close")
		base.merge({"kind":"interact","targetId":id,"action":action})
	elif id>=0 and kind==6: base.merge({"kind":"pickup","targetId":id})
	elif id>=0 and kind==7:
		var destination: Variant=hit.get("entity",{}).get("destination")
		if not destination is Array or destination.size()!=3: return false
		base.merge({"kind":"interact","action":"trigger.transition","targetId":id,"position":destination,"run":click_runs(hit)})
	elif hit.has("position"):
		var position: Vector3=hit.position
		var destination := [position.x,-position.z,position.y]
		base.merge({"kind":"walk","position":destination,"run":click_runs(hit)})
		return dispatch_pointer_waypoint(base,hit)
	else: return false
	if base.get("action","") == "trigger.transition":
		return dispatch_pointer_waypoint(base,hit)
	if is_instance_valid(keyboard): keyboard.stop()
	if base.get("action") == "door.open" and is_instance_valid(gameplay_ui):
		gameplay_ui.door_checks.observe_door_open(id)
	report.pointer_commands=int(report.get("pointer_commands",0))+1; send(base)
	return true
func click_runs(hit: Dictionary) -> bool:
	return bool(hit.get("double_click",false)) or invert_shift_walk==bool(hit.get("shift_pressed",false))
func probe_walk(message: Dictionary) -> void:
	var generation := int(message.get("generation", -1))
	var probe_world = world
	if generation != epoch or not is_instance_valid(probe_world) or not probe_world.ready_for_control():
		fail("Native pointer probe scope is stale")
		return
	# World readiness can precede input readiness while the loading veil holds.
	var waited_for_loading: bool = loading_screen.blocks_input()
	while not closing and epoch == generation and world == probe_world and loading_screen.blocks_input():
		await process_frame
	if closing or epoch != generation or world != probe_world:
		return
	var p: Array=message.position; var point:=Vector3(p[0],p[2],-p[1]); var previous_camera:=camera.global_transform
	camera.position=point+Vector3(0,12,0.01); camera.look_at(point)
	await physics_frame; await physics_frame
	if closing or epoch != generation or world != probe_world:
		return
	var hit: Dictionary=registry.pick(camera,preload("res://systems/native_data/gui_projection.gd").world_point(camera,point))
	# The dense fixture's wandering NPCs can cross the requested test point.
	# Wait before dispatch, preserving the requested ray, distance and hit checks.
	if message.get("wait_for_creature", false):
		var until := Time.get_ticks_msec() + 10000
		while int(registry.entities.get(hit.get("id",-1),{}).get("type",-1)) == 5 and Time.get_ticks_msec() < until:
			await physics_frame
			if closing or epoch != generation or world != probe_world: return
			hit = registry.pick(camera,preload("res://systems/native_data/gui_projection.gd").world_point(camera,point))
	report.pointer_probe={"terrain_hit":int(hit.get("id",-2))==-1,"hit_id":int(hit.get("id",-2)),"error":hit.position.distance_to(point) if hit.has("position") else INF,"runtime_geometry_reads":registry.stats.runtime_geometry_reads,"colliders":registry.stats.colliders,"source":"Native CPU-decoded original mesh shapes through physics ray and normal world-action callback"}
	if hit.is_empty() or int(hit.get("id",-2))!=-1 or float(report.pointer_probe.error)>0.25: camera.global_transform=previous_camera; fail("Native pointer probe did not hit the requested ground"); return
	var dispatched := world_action(hit)
	camera.global_transform = previous_camera
	report.pointer_probe.waited_for_loading = waited_for_loading
	if not dispatched: fail("Native pointer probe movement was rejected")
func probe_drive() -> void:
	if not is_instance_valid(keyboard) or not world.ready_for_control(): fail("Native keyboard probe has no admitted actor"); return
	gameplay_ui.inventory.ui.open()
	keyboard.require_focus=false
	keyboard.key(KEY_W,true)
	await create_timer(0.8).timeout
	if closing: return
	keyboard.key(KEY_A,true)
	await create_timer(0.4).timeout
	if closing: return
	keyboard.key(KEY_A,false); keyboard.key(KEY_W,false); keyboard.require_focus=true
	report.strafe_probes=[]
	for code in [KEY_Q,KEY_E]:
		keyboard.require_focus=false
		await create_timer(0.4).timeout
		if closing or not world.ready_for_control(): return
		var state: Dictionary=world.motion.objects[world.controlled_id]; var facing: Vector3=state.orientation; var origin: Vector3=state.render
		var min_dot:=1.0; var steps:=0; var still:=0; var prior: Vector3=state.render; var until:=Time.get_ticks_msec()+600
		keyboard.key(code,true)
		while Time.get_ticks_msec()<until and not closing:
			await process_frame
			min_dot=minf(min_dot,facing.dot(state.orientation)); steps+=1
			if state.render.distance_to(prior)<0.00001: still+=1
			prior=state.render
		keyboard.key(code,false); keyboard.require_focus=true
		report.strafe_probes.append({"key":"Q" if code==KEY_Q else "E","distance":state.render.distance_to(origin),"minimum_facing_dot":min_dot,"frames":steps,"stationary_frames":still,"walkRate":state.walkRate,"runRate":state.runRate,"collision":world.drive_collision.snapshot()})
		if min_dot<0.99 or state.render.distance_to(origin)<0.2: fail("Local original-server strafe did not retain forward facing and sideways movement"); return
	report.keyboard_probe={"released":keyboard.held.is_empty(),"drive_requests":keyboard.stats.drive,"stop_requests":keyboard.stats.stop,"stats":keyboard.stats.duplicate(true),"collision":world.drive_collision.snapshot(),"inventory_open":gameplay_ui.inventory.ui.visible,"scope":"Native input owner exercised without OS focus with inventory open; accepted movement must be checked in original server replication"}
	gameplay_ui.inventory.ui.close_inventory()
	send({"kind":"drive-probe-done","generation":epoch})
func probe_inventory(reopen: bool) -> void:
	var owner=gameplay_ui.inventory; owner.ui.open()
	var deadline:=Time.get_ticks_msec()+20000
	while not closing and (owner.views.is_empty() or not owner.icons.pending.is_empty()) and Time.get_ticks_msec()<deadline: await process_frame
	if closing: return
	if owner.views.is_empty() or not owner.icons.stats.errors.is_empty() or not owner.icons.pending.is_empty(): fail("Native inventory/items/icons did not finish: "+str(owner.icons.snapshot())); return
	var id:=-1; var slot:=-1
	for row in owner.ui.items.values():
		if row.channel=="I" and int(row.slotMask)!=0: id=int(row.itemId); slot=int(row.slot); break
	if id<0: fail("Original wizard has no server-replicated equipped item for the local inventory test"); return
	var pixels:=0
	for texture in owner.icons.textures.values():
		var image: Image=texture.get_image()
		for y in image.get_height():
			for x in image.get_width():
				if image.get_pixel(x,y).a>0.01: pixels+=1
	if pixels==0: fail("Original GUI item icons rendered no visible pixels"); return
	if not reopen:
		var equipped_key:=str(world.installed.get(world.controlled_id,""))
		owner.ui.operation(id,"unequip")
		deadline=Time.get_ticks_msec()+12000
		while not closing and (str(owner.objects.get(id,{}).get("inventoryLocation",{}).get("channel",""))!="R" or str(owner.ui.items.get(id,{}).get("channel",""))!="R" or str(world.installed.get(world.controlled_id,""))==equipped_key) and Time.get_ticks_msec()<deadline: await process_frame
		if closing: return
		if str(owner.objects.get(id,{}).get("inventoryLocation",{}).get("channel",""))!="R" or str(world.installed.get(world.controlled_id,""))==equipped_key: fail("Original server unequip did not reach inventory and rendered appearance"); return
		owner.ui.drop_slot({"entryId":id},slot)
		deadline=Time.get_ticks_msec()+15000
		while not closing and (str(owner.objects.get(id,{}).get("inventoryLocation",{}).get("channel",""))!="I" or not world.batches.is_empty() or str(world.installed.get(world.controlled_id,""))!=equipped_key) and Time.get_ticks_msec()<deadline: await process_frame
		if closing: return
		if str(owner.objects.get(id,{}).get("inventoryLocation",{}).get("channel",""))!="I" or str(world.installed.get(world.controlled_id,""))!=equipped_key: fail("Original server re-equip did not restore inventory and rendered appearance"); return
	await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
	if closing: return
	root.get_texture().get_image().save_png(str(args.report).trim_suffix(".json")+(".inventory-reopen.png" if reopen else ".inventory.png"))
	var result:={"item":id,"slot":slot,"visible_pixels":pixels,"items":owner.views.size(),"icons":owner.icons.snapshot(),"creature_slots_hidden":not owner.ui.creature_slots,"rendered_equipment_roundtrip":not reopen,"reopen":reopen,"scope":"Native original GUI icon pixels and inventory controls; item moves accepted only from original server replication. Initial probe also checks rendered appearance changes/restoration."}
	report["inventory_reopen_probe" if reopen else "inventory_probe"]=result
	if not reopen: owner.ui.close_inventory()
	send({"kind":"inventory-probe-done","itemId":id,"slot":slot,"reopen":reopen,"generation":epoch})
func probe_interact(id: int) -> void:
	if not registry.entities.has(id): fail("Local interaction probe target is not rendered"); return
	var before:=int(gameplay_ui.stats.examines)
	hud.examine_requested.emit(id)
	var deadline:=Time.get_ticks_msec()+5000
	while not closing and int(gameplay_ui.stats.examines)==before and Time.get_ticks_msec()<deadline: await process_frame
	if closing: return
	if int(gameplay_ui.stats.examines)==before: fail("Server examine result did not reach native UI"); return
	gameplay_ui.examine.hide()
	world_action({"id":id,"entity":registry.entities[id]})
	deadline=Time.get_ticks_msec()+20000
	while not closing and gameplay_ui.conversation.entry_id<0 and Time.get_ticks_msec()<deadline: await process_frame
	if closing: return
	if gameplay_ui.conversation.entry_id<0: fail("Server conversation did not reach native reply controls"); return
	var choices:=0
	while gameplay_ui.conversation.opened and gameplay_ui.conversation.entry_id>=0 and choices<16:
		if gameplay_ui.conversation.reply_ids.is_empty(): break
		# Local Prelude fixture policy only: choose an offered tutorial skip or
		# goodbye. No DLG scripts execute here; the original server owns them.
		var selected:=0
		var preferred:=["not interested in a tutorial","not need tutorial","goodbye","time for me to go","not really interested in chatting"]
		var found:=false
		for phrase in preferred:
			for index in gameplay_ui.conversation.replies.get_child_count():
				var button: Button=gameplay_ui.conversation.replies.get_child(index)
				if str(button.get_child(0).get_parsed_text()).to_lower().contains(phrase): selected=index; found=true; break
			if found: break
		gameplay_ui.conversation.choose(gameplay_ui.conversation.reply_ids[selected]); choices+=1
		deadline=Time.get_ticks_msec()+8000
		while not closing and gameplay_ui.conversation.opened and (gameplay_ui.conversation.pending or gameplay_ui.conversation.entry_id<0) and Time.get_ticks_msec()<deadline: await process_frame
		if closing: return
		if Time.get_ticks_msec()>=deadline: break
	if gameplay_ui.conversation.opened: gameplay_ui.conversation.choose(4294967295,true)
	deadline=Time.get_ticks_msec()+5000
	while not closing and gameplay_ui.conversation.opened and Time.get_ticks_msec()<deadline: await process_frame
	if closing: return
	report.interaction_probe={"target":id,"examine_received":int(gameplay_ui.stats.examines)>before,"server_dialog_closed":not gameplay_ui.conversation.opened,"choices":choices,"scope":"Rendered target through normal native action callback; real server examine and conversation, bounded native first-reply choices and server close"}
	if gameplay_ui.conversation.opened: fail("Server conversation close did not reach native UI"); return
	send({"kind":"interact-probe-done","generation":epoch})
func probe_door(id: int) -> void:
	var old_epoch:=epoch
	if not registry.entities.has(id): fail("Original campaign door is not rendered"); return
	world_action({"id":id,"entity":registry.entities[id]})
	var deadline:=Time.get_ticks_msec()+25000
	while not closing and epoch==old_epoch and int(world.desired.get(id,{}).get("object",{}).get("replicated",{}).get("doorOpenState",0))==0 and Time.get_ticks_msec()<deadline: await process_frame
	if closing: return
	if epoch!=old_epoch: fail("Door changed area before the native open/transition probe"); return
	var state: Dictionary=world.desired.get(id,{}).get("object",{}).get("replicated",{})
	if int(state.get("doorOpenState",0))==0 or not bool(state.get("hasTransition",false)): fail("Original server did not open a transition door"); return
	world_action({"id":id,"entity":registry.entities[id]})
	deadline=Time.get_ticks_msec()+35000
	while not closing and (epoch==old_epoch or not world.ready_for_control() or not world.batches.is_empty()) and Time.get_ticks_msec()<deadline: await process_frame
	if closing: return
	report.door_probe={"target":id,"opened_by_server":true,"previous_generation":old_epoch,"generation":epoch,"new_area_ready":epoch!=old_epoch and world.ready_for_control()}
	if not report.door_probe.new_area_ready: fail("Original server door transition did not reach a rendered area"); return
	send({"kind":"door-probe-done","generation":epoch})
func shutdown_stage(stage: String) -> void:
	# Retain the last completed boundary even when a later join/render fence
	# stalls. This is shutdown-only I/O, never per-frame presentation work.
	if not report.has("shutdown_stages"): report.shutdown_stages=[]
	report.shutdown_stages.append({"stage":stage,"ticks_ms":Time.get_ticks_msec()})
	var file:=FileAccess.open(str(args.report).trim_suffix(".json")+".shutdown.json",FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify({"stages":report.shutdown_stages},"\t")); file.close()
func application_exit_policy() -> bool: return false
func retain_world_diagnostics(reason: String,connection: int=0) -> void:
	if not is_instance_valid(world): return
	var value:={"reason":reason,"connection":connection,"generation":world.generation,"area_id":world.area_id,"ticks_ms":Time.get_ticks_msec(),"world":world.snapshot(),"interactive":interactive,"controlled_distance":maximum_distance,"environment_accepted":report.get("environment_accepted",false)}
	if is_instance_valid(environment): value.environment=environment.snapshot(); value.environment_source=environment.source
	if is_instance_valid(gamma_controller): value.gamma=gamma_controller.snapshot()
	if is_instance_valid(native_output): value.native_scene_output=native_output.snapshot()
	if world.desired.has(world.controlled_id): value.controlled=world.desired[world.controlled_id].object
	if is_instance_valid(camera) and is_instance_valid(controller): value.camera={"position":[camera.position.x,camera.position.y,camera.position.z],"target":[controller.target.x,controller.target.y,controller.target.z],"quaternion":[camera.quaternion.x,camera.quaternion.y,camera.quaternion.z,camera.quaternion.w]}
	# One detailed last-world packet, with a bounded compact history. Do not retain
	# live scene owners or mutable dictionaries that retirement will clear/change.
	report.last_world=value.duplicate(true)
	if not report.has("world_end_history"): report.world_end_history=[]
	report.world_end_history.append({"reason":reason,"connection":connection,"generation":world.generation,"area_id":world.area_id,"ready":value.world.get("ready",false),"complete":value.world.get("object_visuals_complete",false)})
	while report.world_end_history.size()>16: report.world_end_history.pop_front()
func accepted_bundle_shutdown_snapshot() -> Dictionary:
	# This function runs once after the timed window closes, before world owners
	# are retired. No new per-frame scan, cache, clock or authored callback.
	var core: Dictionary=runtime_feature_report.render_core_observation()
	var out: Dictionary={"version":1,"enabled":not core.flags.is_empty(),"flags":core.flags,"scope":"One cold final normal-bundle receipt; zero use can be legitimate outside the matched heavy-world acceptance cohort"}
	if not out.enabled:return out
	out.engine_features=core.feature_totals
	out.diagnostics={"profiling":FrameProfile.enabled,"pacing":{}}
	if not _alloy_functional_check and ClassDB.class_exists("NwnFramePacing") and ClassDB.class_has_method("NwnFramePacing","snapshot"):
		out.diagnostics.pacing=ClassDB.class_call_static("NwnFramePacing","snapshot",1)
	out.skin_owners=[]
	if not is_instance_valid(world):return out
	if is_instance_valid(world.focus_lighting) and world.focus_lighting._input_registry.native!=null:
		out.light_inputs=world.focus_lighting._input_registry.native.call("dispatch",9,{})
	if is_instance_valid(world.particle_stream_group) and world.particle_stream_group.native!=null:
		var native_owner: RefCounted=world.particle_stream_group.native
		out.particle_boundary=native_owner.call("dispatch",13,{})
		out.particle_setup=native_owner.call("dispatch",16,{})
		out.hot_parameters=native_owner.call("dispatch",18,{})
		out.resident_text=native_owner.call("dispatch",21,{})
		out.empty_clips=native_owner.call("dispatch",22,{})
	for owner: Node in world.find_children("*","Node",true,false):
		if owner.get_script()==preload("res://systems/model_rigs.gd"):
			out.skin_owners.append(owner.call("native_skin_publication_snapshot"))
	return out

func shutdown() -> void:
	if closing: return
	closing=true
	if glow_pipeline_warmup != null: glow_pipeline_warmup.cancel()
	if model_pipeline_warmup != null: model_pipeline_warmup.close()
	if creation_runtime.enabled:creation_runtime.event("finish:shutdown-start",creation_runtime_values())
	shutdown_stage("snapshot")
	report.runtime_features=runtime_features_snapshot()
	if report.has("performance_window"):
		report.performance_window.elapsed_ms=Time.get_ticks_msec()-int(report.performance_window.started_at_ms)
		report.performance_window.view_end=runtime_features_snapshot().presentation
	report.presentation_state={"headless":DisplayServer.get_name()=="headless","engine":Engine.get_version_info(),"method":RenderingServer.get_current_rendering_method(),"driver":RenderingServer.get_current_rendering_driver_name(),"viewport":[root.size.x,root.size.y],"msaa_3d":root.msaa_3d,"vsync":DisplayServer.window_get_vsync_mode(root.get_window_id()) if DisplayServer.get_name()!="headless" else -1,"focused":root.has_focus(),"detailed_profiling":is_instance_valid(frame_profile) and FrameProfile.enabled,"nodes":Performance.get_monitor(Performance.OBJECT_NODE_COUNT),"draws":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),"static_memory_bytes":Performance.get_monitor(Performance.MEMORY_STATIC),"texture_memory_bytes":Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED),"configured_threaded_cull_threshold":ProjectSettings.get_setting("rendering/limits/spatial_indexer/threaded_cull_minimum_instances",-1),"scope":"One cached-counter/configuration observation before shutdown captures; no forced GPU timing queries. Not a clean benchmark by itself."}
	if is_instance_valid(frame_profile):
		report.frame_hitches=frame_profile.hitch_snapshot(true)
		var glow_preparation: Dictionary=glow_pipeline_warmup.snapshot() if glow_pipeline_warmup != null else {}
		if not glow_preparation.is_empty():report.glow_pipeline_warmup=glow_preparation
		var model_preparation: Dictionary=model_pipeline_warmup.snapshot() if model_pipeline_warmup != null else {}
		if not model_preparation.is_empty():report.model_pipeline_warmup=model_preparation
	report.diagnostic_preview_policy={"enabled":interactive and str(args.get("capture-preview","false"))=="true" and DisplayServer.get_name()!="headless","captured":preview_captured,"scope":"Automatic ready screenshot is opt-in; explicit diagnostic and shutdown captures are separate"}
	report.animation_validation={"compiled_available":preload("res://systems/native_data/packed_animation_keys.gd").native_available,"forced_gd":OS.get_cmdline_user_args().has("--animation-keys=gd"),"scope":"Read-only binary key finite/time/range validation; ASCII precision and playback channels unchanged"}
	if is_instance_valid(loading_screen): report.loading_screen=loading_screen.snapshot()
	if is_instance_valid(keyboard): report.keyboard=keyboard.stats.duplicate(); keyboard.stop(false)
	# World input holds the current HUD feedback and camera bindings.
	# End their delivery before closing the owners, as on disconnect.
	if is_instance_valid(_alloy_renderer) and is_instance_valid(world_input):
		world_input.process_mode=Node.PROCESS_MODE_DISABLED
	if is_instance_valid(world): report.world=world.snapshot()
	report.accepted_render_bundle=accepted_bundle_shutdown_snapshot()
	if is_instance_valid(environment): report.environment=environment.snapshot(); report.environment_source=environment.source.duplicate(true)
	if is_instance_valid(gamma_controller): report.gamma=gamma_controller.snapshot()
	if is_instance_valid(native_output): report.native_scene_output=native_output.snapshot()
	if is_instance_valid(registry): report.picking=registry.stats.duplicate(true)
	if is_instance_valid(world) and world.instances.has(world.controlled_id):
		var player: Vector3=world.instances[world.controlled_id].global_position
		var screen := preload("res://systems/native_data/gui_projection.gd").world_point(camera,player)
		report.camera={"player":[player.x,player.y,player.z],"target":[controller.target.x,controller.target.y,controller.target.z],"valid":_follow_subject_ready(),"screen":[screen.x,screen.y] if screen.is_finite() else []}
		report.protocol_objects=[]
		for id in world.desired:
			var source: Dictionary=world.desired[id].object
			report.protocol_objects.append({"id":id,"name":object_name(source),"type":int(source.objectType),"replicated":source.get("replicated",{})})
	if is_instance_valid(gameplay_ui): report.gameplay_ui=gameplay_ui.snapshot(); gameplay_ui.close()
	report.received_snapshots=received; report.controlled_distance=maximum_distance
	report.playable=not report.has("failure") and report.get("world",{}).get("ready",false)
	report.object_visuals_complete=report.get("world",{}).get("object_visuals_complete",false)
	report.interactive=interactive
	report.exit_acceptance=preload("res://systems/native_render/exit_acceptance.gd").classify(report,args,application_exit_policy())
	report.gameplay_success=report.exit_acceptance.gameplay_success
	report.success=report.exit_acceptance.success
	shutdown_stage("screenshot")
	# A forced draw during shutdown re-enters the custom world's teardown.
	# Custom captures are taken after a completed frame, while the world is live.
	if not is_instance_valid(_custom_renderer) and not is_instance_valid(_alloy_renderer) and camera!=null and DisplayServer.get_name()!="headless":
		RenderingServer.force_draw(false)
		root.get_texture().get_image().save_png(str(args.report).trim_suffix(".json")+".png")
	shutdown_stage("world_close")
	if is_instance_valid(_alloy_renderer): _alloy_renderer.free()
	if is_instance_valid(_custom_renderer): _custom_renderer.free()
	if is_instance_valid(world):
		native_scene_retiring(world)
		world.close()
	shutdown_stage("retired_worlds")
	if is_instance_valid(world_retirement): world_retirement.close(); report.world_retirement=world_retirement.snapshot()
	shutdown_stage("retired_data")
	if is_instance_valid(data_retirement): data_retirement.close(); report.data_retirement=data_retirement.snapshot()
	report.resource_recordings=[]
	for recorder in resource_recordings: report.resource_recordings.append(recorder.close())
	resource_recordings.clear()
	shutdown_stage("render_cache")
	report.render_cache_before_release=render_pool.snapshot(); render_pool.clear(); report.render_cache_after_release=render_pool.snapshot()
	shutdown_stage("host_release")
	await process_frame
	shutdown_stage("host_drain")
	await process_frame
	shutdown_stage("host_free")
	if is_instance_valid(host): host.free()
	shutdown_stage("host_freed")
	shutdown_stage("prepared_cache_writes")
	if prepared_write_session_lease: prepared_write_session_lease=false; GameplayUi.Assets.CacheWrites.release()
	shutdown_stage("render_drain")
	await process_frame; await process_frame
	# With the last camera/canvas freed, an inactive viewport may produce no
	# future frame_post_draw. Flush queued render releases without awaiting a
	# draw signal that now has no producer, and without presenting/activating.
	if DisplayServer.get_name()!="headless": RenderingServer.force_draw(false)
	report.shutdown_render_fence="force_draw_no_swap"
	shutdown_stage("protocol_finish")
	report.workers_remaining=0
	report.prepared_write_queue=GameplayUi.Assets.CacheWrites.snapshot()
	if not samples.is_empty():
		var sorted:=samples.duplicate(); sorted.sort(); var sum:=0.0; var hitches:=0
		for value in samples:
			sum+=value
			if value>50: hitches+=1
		var median_ms: float=(float(sorted[int((sorted.size()-1)/2.0)])+float(sorted[int(sorted.size()/2.0)]))*0.5
		report.frame_intervals={"count":samples.size(),"average_ms":sum/samples.size(),"median_ms":median_ms,"p95_ms":sorted[mini(sorted.size()-1,int(ceil(sorted.size()*0.95))-1)],"p99_ms":sorted[mini(sorted.size()-1,int(ceil(sorted.size()*0.99))-1)],"worst_ms":sorted[-1],"over_50ms":hitches,"scope":"Retained active-world tick samples (up to4096), may include loading unless performance_window.steady is true; functional run, not clean performance acceptance"}
	if creation_runtime.enabled:creation_runtime.event("finish:finished-enqueue-before",creation_runtime_values())
	send({"kind":"finished","success":report.success})
	if creation_runtime.enabled:creation_runtime.event("finish:finished-enqueue-after",creation_runtime_values())
	var finish_deadline:=Time.get_ticks_msec()+2000
	while not finish_acknowledged and peer.get_status()==StreamPeerTCP.STATUS_CONNECTED and Time.get_ticks_msec()<finish_deadline:
		if not _poll_protocol_finish(): break
		if not finish_acknowledged: await process_frame
	report.protocol_finish_ack=finish_acknowledged
	report.protocol_output=protocol_output.snapshot()
	report.clean_exit=report.success and finish_acknowledged and report.workers_remaining==0
	if creation_runtime.enabled:creation_runtime.event("finish:report-before",creation_runtime_values())
	if creation_runtime.enabled or not creation_runtime.failure.is_empty():report.creation_runtime_trace=creation_runtime.snapshot()
	shutdown_stage("report")
	var file:=FileAccess.open(args.report,FileAccess.WRITE); file.store_string(JSON.stringify(report,"\t")); file.close(); peer.disconnect_from_host(); quit(0 if report.clean_exit else 1)
