extends Node
# The native surface profile waits for the real area and admitted light state
# before binding the verified final tonal chain.
const Post=preload("res://systems/native_render/native_postprocess.gd")
const Bloom=preload("res://systems/native_render/native_bloom.gd")
const CameraEffects=preload("res://systems/native_render/camera_effects.gd")
const StockWaterView=preload("res://systems/native_render/native_stock_water_view.gd")
const StockAmbientOcclusion = preload("res://systems/native_render/native_stock_ambient_occlusion.gd")
const SurfaceState = preload("res://systems/native_render/native_surface_state.gd")
const SET_LDR_TARGET := &"viewport_set_use_ldr_3d"
enum BloomProfile { UNRESOLVED, VERIFIED, UNSUPPORTED }
var selected: Dictionary={}
var world_ref: WeakRef
var area_ref: WeakRef
var gamma_ref: WeakRef
var configured:=false
var failed:=false
var error:=""
var waiting_frames:=0
var bloom_profile := BloomProfile.UNRESOLVED
var bloom_requested := true
var tone_mapping_active := false
var _linear_hdr := false
var _reduced_flashes := false
var bloom_effect: Bloom
var bloom_camera: Camera3D
var bloom_viewport: Viewport
var _bloom_target := RID()
var bloom_ldr_requested := false
var _stock_water: StockWaterView
var _stock_ao_profile := ""
var _stock_ao_requested := true
var _stock_ao_world_id := 0
var _stock_ao_generation := -1
var _stock_ao_order_camera: Camera3D
var _stock_ao_raw_target := RID()
var _stock_ao_raw_abi := 0
var _stock_ao_managed_samples := 0
var _stock_ao_managed_viewport := RID()
var _stock_ao_frame_reader := Callable()
var _stock_ao_receiver_abi := 0
var _stock_ao_device_id := 0
var _stock_ao_device_ready := false
var _stock_ao_effect: StockAmbientOcclusion
func _init() -> void: process_priority=115; set_process(false)
static func options(args: Dictionary,history: bool) -> Dictionary:
	var value:=str(args.get("native-surface-output","false"))
	if value not in ["true","false"]: return {"error":"Invalid native surface-output research switch"}
	if value=="false": return {"enabled":false,"postprocess":{}}
	if args.get("native-lighting","")!="enhanced" or not history: return {"error":"Native surface output requires enhanced lighting and native light history"}
	var mask:=str(args.get("native-postprocess-mask","16"))
	if not mask.is_valid_int() or int(mask)<0 or (int(mask)&~Post.SUPPORTED_MASK)!=0: return {"error":"Unsupported native postprocess stage mask"}
	var result:={"mask":int(mask)}
	for field in {"midpoint":.4,"intensity":0.0,"vibrance":0.0}:
		var raw:=str(args.get("native-postprocess-"+field,{"midpoint":.4,"intensity":0.0,"vibrance":0.0}[field]))
		if not raw.is_valid_float() or not is_finite(float(raw)) or not is_finite(Vector3(float(raw),0,0).x): return {"error":"Invalid native postprocess parameter: "+field}
		result[field]=float(raw)
	return {"enabled":true,"postprocess":result}
func bind(world: Node3D,area: Node,gamma: Node,settings: Dictionary) -> void:
	clear_stock_water()
	clear_stock_hdr_bloom()
	clear_stock_ambient_occlusion()
	if gamma_ref!=null:
		var previous=gamma_ref.get_ref()
		if is_instance_valid(previous): previous.clear_postprocess()
	world_ref=weakref(world); area_ref=weakref(area); gamma_ref=weakref(gamma); selected=settings.duplicate(true)
	configured=false; failed=false; error=""; waiting_frames=0; set_process(bool(settings.get("enabled",false)))
	apply_stock_hdr_bloom()

func bind_stock_water(pool, material_factory: Callable, copy_verified: bool = false, allow_ordinary: bool = false) -> bool:
	if _stock_water != null or not selected.get("enabled", false) or not material_factory.is_valid():
		return false
	var world: Node3D = world_ref.get_ref() if world_ref != null else null
	var gamma = gamma_ref.get_ref() if gamma_ref != null else null
	if not is_instance_valid(world) or not is_instance_valid(gamma) or world.has_meta(StockWaterView.PART_OWNER):
		return false
	var generation: int = world.get("generation")
	var world_id := world.get_instance_id()
	var lights = pool.stock_water_light_scene(world_id, generation)
	var owner := StockWaterView.new()
	if not owner.attach_scope(gamma.camera, world_id, generation, world, copy_verified, allow_ordinary) or not owner.bind_publication(lights, material_factory):
		owner.retire()
		return false
	world.set_meta(StockWaterView.PART_OWNER, owner)
	_stock_water = owner
	var terrain: Node = world.get("terrain")
	if is_instance_valid(terrain):
		terrain.publish_pending_stock_water_parts(owner)
	return true

func stock_water_needs_frame_inputs(requested: bool) -> bool:
	if _stock_water == null:
		return false
	var gamma = gamma_ref.get_ref() if gamma_ref != null else null
	var active_camera: Camera3D = gamma.camera if is_instance_valid(gamma) else null
	return _stock_water.needs_frame_inputs(requested, active_camera)

func publish_stock_water_frame(world_id: int, generation: int, clock: Dictionary, wind: PackedByteArray, requested: bool) -> bool:
	if _stock_water == null:
		return false
	var gamma = gamma_ref.get_ref() if gamma_ref != null else null
	var active_camera: Camera3D = gamma.camera if is_instance_valid(gamma) else null
	return _stock_water.receive_frame(world_id, generation, clock, wind, requested, active_camera)

func set_stock_water_preview(enabled: bool) -> void:
	if _stock_water != null:
		_stock_water.set_preview_requested(enabled)

func update_stock_water_materials(apply: Callable) -> void:
	if _stock_water != null:
		_stock_water.update_material_quality(apply)

func stock_water_effect(world_id: int, generation: int, eye: Camera3D) -> CompositorEffect:
	return _stock_water.current_effect(world_id,generation,eye) if _stock_water != null else null

func stock_water_copy_offer(world_id: int, generation: int, eye: Camera3D, frame: int) -> Dictionary:
	return _stock_water.current_copy_offer(world_id,generation,eye,frame) if _stock_water != null else {}

func clear_stock_water() -> void:
	if _stock_water == null:
		return
	var world: Node3D = world_ref.get_ref() if world_ref != null else null
	if is_instance_valid(world) and world.get_meta(StockWaterView.PART_OWNER, false) == _stock_water:
		world.remove_meta(StockWaterView.PART_OWNER)
	_stock_water.retire()
	_stock_water = null

func _exit_tree() -> void:
	clear_stock_water()
	clear_stock_ambient_occlusion()

func configure_stock_ambient_occlusion_profile(source) -> void:
	var profile := StockAmbientOcclusion.prepare_profile(source)
	if profile != _stock_ao_profile:
		clear_stock_ambient_occlusion()
		_stock_ao_profile = profile

func stock_ambient_occlusion_profile_verified() -> bool:
	return not _stock_ao_profile.is_empty()

func configure_stock_ambient_occlusion_raw_receiver(abi: int) -> void:
	if abi == _stock_ao_receiver_abi:
		return
	_stock_ao_receiver_abi = abi
	_stock_ao_device_id = 0
	_stock_ao_device_ready = false
	if _stock_ao_raw_target.is_valid():
		clear_stock_ambient_occlusion()

func stock_ambient_occlusion_raw_receiver() -> int:
	if _stock_ao_receiver_abi != StockAmbientOcclusion.RAW_4X_ABI:
		return 0
	var device := RenderingServer.get_rendering_device()
	if not is_instance_valid(device):
		return 0
	var id := device.get_instance_id()
	if id != _stock_ao_device_id:
		_stock_ao_device_id = id
		_stock_ao_device_ready = StockAmbientOcclusion.stock_4x_device_supported(device)
	return _stock_ao_receiver_abi if _stock_ao_device_ready else 0

func stock_ambient_occlusion_raw_effect(world_id: int, generation: int, camera: Camera3D) -> StockAmbientOcclusion:
	if (not _stock_ao_raw_target.is_valid() or not stock_ambient_occlusion_scope_certified(world_id,generation,camera)
		or not is_instance_valid(_stock_ao_effect) or not _stock_ao_effect.enabled
		or camera.get_viewport().get_camera_3d() != camera):
		return null
	return _stock_ao_effect

func stock_ambient_occlusion_editable(viewport: Viewport, surface_enabled: bool, raw_abi: int = 0) -> bool:
	if StockAmbientOcclusion.managed_backend():
		return surface_enabled and not _stock_ao_profile.is_empty() and StockAmbientOcclusion.managed_view_samples(viewport) > 0
	return surface_enabled and not _stock_ao_profile.is_empty() and (StockAmbientOcclusion.supported(viewport) \
		or StockAmbientOcclusion.verified_4x_render_target(viewport,raw_abi).is_valid())

func stock_ambient_occlusion_scope_certified(world_id: int, generation: int, camera: Camera3D) -> bool:
	if not is_instance_valid(camera) or _stock_ao_order_camera != camera \
		or _stock_ao_world_id != world_id or _stock_ao_generation != generation:
		return false
	var viewport := camera.get_viewport()
	if _stock_ao_managed_samples > 0:
		return is_instance_valid(viewport) and viewport.get_viewport_rid() == _stock_ao_managed_viewport \
			and _stock_ao_managed_samples == StockAmbientOcclusion.managed_view_samples(viewport)
	return not _stock_ao_raw_target.is_valid() or _stock_ao_raw_target == StockAmbientOcclusion.verified_4x_render_target(viewport,_stock_ao_raw_abi)

func set_stock_ambient_occlusion_requested(value: bool) -> void:
	_stock_ao_requested = value
	if _stock_ao_effect != null:
		_stock_ao_effect.set_requested(value)

func publish_stock_ambient_occlusion_frame(world_id: int, generation: int, camera: Camera3D, quality: int,
		ordered: bool, raw_abi: int = 0, frame_reader: Callable = Callable()) -> bool:
	var world = world_ref.get_ref() if world_ref != null else null
	var gamma = gamma_ref.get_ref() if gamma_ref != null else null
	# A stale publisher cannot retire a successor's render targets.
	if not is_instance_valid(world) or world.get_instance_id() != world_id or world.generation != generation:
		return false
	if is_instance_valid(gamma) and gamma.camera != camera:
		return false
	var viewport := camera.get_viewport() if is_instance_valid(camera) else null
	var managed_samples := StockAmbientOcclusion.managed_view_samples(viewport)
	# A viewport keeps its render target RID across resizes and AA changes. Bind reads it
	# once. The renderer still matches the physical target against each submitted packet.
	var managed_viewport := viewport.get_viewport_rid() if managed_samples > 0 else RID()
	var raw_target := StockAmbientOcclusion.verified_4x_render_target(viewport,raw_abi) if managed_samples == 0 else RID()
	if not ordered or quality < 0 or quality > 2 or world.closed or world.retiring or not is_instance_valid(gamma) or not is_instance_valid(camera) \
		or camera.projection != Camera3D.PROJECTION_PERSPECTIVE \
		or (raw_target.is_valid() and not frame_reader.is_valid()) \
		or not stock_ambient_occlusion_editable(viewport, selected.get("enabled", false), raw_abi) \
		or not SurfaceState.authoritative(world):
		clear_stock_ambient_occlusion()
		return false
	if (_stock_ao_order_camera != camera or _stock_ao_raw_target != raw_target or _stock_ao_frame_reader != frame_reader
		or _stock_ao_managed_samples != managed_samples or _stock_ao_managed_viewport != managed_viewport):
		clear_stock_ambient_occlusion()
	_stock_ao_world_id = world_id
	_stock_ao_generation = generation
	_stock_ao_order_camera = camera
	_stock_ao_raw_target = raw_target
	_stock_ao_raw_abi = raw_abi
	_stock_ao_managed_samples = managed_samples
	_stock_ao_managed_viewport = managed_viewport
	_stock_ao_frame_reader = frame_reader
	if not _stock_ao_requested and (managed_samples > 0 or _stock_ao_effect == null):
		return true
	if _stock_ao_effect == null:
		var effect := StockAmbientOcclusion.new()
		var bound: bool
		if managed_samples > 0:
			bound = effect.bind_managed_view(world, generation, camera, _stock_ao_profile)
		elif raw_target.is_valid():
			bound = effect.bind_verified_stock_4x(viewport, camera, world_id, generation, _stock_ao_profile,raw_abi,frame_reader)
		else:
			bound = effect.bind(world_id, generation, _stock_ao_profile, frame_reader)
		if not bound:
			clear_stock_ambient_occlusion()
			return false
		_stock_ao_effect = effect
		CameraEffects.install(camera, effect)
		_stock_ao_effect.set_requested(_stock_ao_requested)
	var fog: Array = SurfaceState.packet(world)
	var inputs := Vector3(1 if fog[7] != 0 else 0, fog[4], fog[6])
	return _stock_ao_effect.publish(world_id, generation, quality, inputs)

func clear_stock_ambient_occlusion() -> void:
	if _stock_ao_effect != null:
		CameraEffects.remove(_stock_ao_order_camera, _stock_ao_effect)
		_stock_ao_effect.close()
		_stock_ao_effect = null
	_stock_ao_order_camera = null
	_stock_ao_raw_target = RID()
	_stock_ao_raw_abi = 0
	_stock_ao_managed_samples = 0
	_stock_ao_managed_viewport = RID()
	_stock_ao_frame_reader = Callable()
	_stock_ao_world_id = 0
	_stock_ao_generation = -1

func stock_ambient_occlusion_snapshot() -> Dictionary:
	return {"requested": _stock_ao_requested, "profile_verified": not _stock_ao_profile.is_empty(),
		"effect": _stock_ao_effect.snapshot() if _stock_ao_effect != null else {}}

static func stock_hdr_bloom_viewport_supported(viewport: Viewport, surface_enabled: bool) -> bool:
	if not surface_enabled or not is_instance_valid(viewport) or \
		RenderingServer.get_current_rendering_method() != "forward_plus" or RenderingServer.get_current_rendering_driver_name() != "vulkan":
		return false
	var rd := RenderingServer.get_rendering_device()
	if rd == null or viewport.use_xr:
		return false
	if not RenderingServer.has_method(SET_LDR_TARGET):
		# The fixed HDR target keeps its format across spatial render scaling.
		# The bloom pass verifies the actual target and uses its live extent.
		return rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT,
			RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT)
	if viewport.use_hdr_2d or viewport.use_taa or viewport.screen_space_aa != Viewport.SCREEN_SPACE_AA_DISABLED or \
		absf(viewport.scaling_3d_scale - 1.0) > 0.0001 or viewport.scaling_3d_mode in [Viewport.SCALING_3D_MODE_FSR2, Viewport.SCALING_3D_MODE_METALFX_TEMPORAL]:
		return false
	var usage := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT \
		| RenderingDevice.TEXTURE_USAGE_INPUT_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	if viewport.msaa_3d != Viewport.MSAA_DISABLED: usage |= RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	return rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM, usage) and \
		rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R8G8B8A8_SRGB, RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT)

func stock_hdr_bloom_editable(viewport: Viewport, surface_enabled: bool) -> bool:
	return bloom_profile != BloomProfile.UNSUPPORTED and stock_hdr_bloom_viewport_supported(viewport, surface_enabled)

func configure_stock_hdr_bloom_profile(source) -> void:
	bloom_profile = BloomProfile.VERIFIED if (not RenderingServer.has_method(SET_LDR_TARGET) or Bloom.profile_matches(source)) else BloomProfile.UNSUPPORTED
	apply_stock_hdr_bloom()

func set_reduced_flashes(value: bool) -> void:
	_reduced_flashes = value
	if is_instance_valid(bloom_effect):
		bloom_effect.set_reduced_flashes(value)

func set_stock_hdr_bloom_requested(value: bool) -> void:
	bloom_requested = value
	apply_stock_hdr_bloom()

func set_tone_mapping_active(value: bool, linear_hdr: bool = false) -> void:
	if value == tone_mapping_active and linear_hdr == _linear_hdr: return
	if linear_hdr != _linear_hdr:
		# The bloom input and its compiled resolve must agree for the entire frame.
		clear_stock_hdr_bloom()
		_linear_hdr = linear_hdr
	tone_mapping_active = value
	apply_stock_hdr_bloom()

func stock_hdr_bloom_effect(world_id: int, generation: int, camera: Camera3D) -> Bloom:
	if (not bloom_requested or bloom_profile != BloomProfile.VERIFIED or not is_instance_valid(bloom_effect)
		or not bloom_effect.enabled or bloom_camera != camera or not is_instance_valid(camera)
		or not camera.is_inside_tree() or not is_instance_valid(bloom_viewport) or not _bloom_target.is_valid()):
		return null
	var world = world_ref.get_ref() if world_ref != null else null
	var gamma = gamma_ref.get_ref() if gamma_ref != null else null
	if (not is_instance_valid(world) or not world.is_inside_tree() or world.closed or world.retiring
		or world.get_instance_id() != world_id or world.generation != generation
		or not is_instance_valid(gamma) or gamma.camera != camera
		or world.get_viewport() != bloom_viewport or camera.get_viewport() != bloom_viewport
		or bloom_viewport.get_camera_3d() != camera
		or RenderingServer.viewport_get_render_target(bloom_viewport.get_viewport_rid()) != _bloom_target):
		return null
	return bloom_effect

func apply_stock_hdr_bloom() -> void:
	var world = world_ref.get_ref() if world_ref != null else null
	var gamma = gamma_ref.get_ref() if gamma_ref != null else null
	var camera: Camera3D = gamma.camera if is_instance_valid(gamma) else null
	var viewport := camera.get_viewport() if is_instance_valid(camera) else null
	var supported := stock_hdr_bloom_viewport_supported(viewport, selected.get("enabled", false))
	if supported and bloom_profile == BloomProfile.UNRESOLVED and not RenderingServer.has_method(SET_LDR_TARGET):
		bloom_profile = BloomProfile.VERIFIED
	if bloom_profile != BloomProfile.VERIFIED or not is_instance_valid(world) or world.closed or world.retiring or not supported:
		clear_stock_hdr_bloom()
		return
	if bloom_camera != camera:
		clear_stock_hdr_bloom()
		bloom_camera = camera
		bloom_viewport = viewport
		_bloom_target = RenderingServer.viewport_get_render_target(viewport.get_viewport_rid())
		bloom_effect = Bloom.new(_linear_hdr)
		bloom_effect.set_reduced_flashes(_reduced_flashes)
		CameraEffects.install(camera, bloom_effect)
	var use_ldr := RenderingServer.has_method(SET_LDR_TARGET) and not bloom_requested and not tone_mapping_active and not _linear_hdr
	if bloom_ldr_requested != use_ldr:
		bloom_ldr_requested = use_ldr
		RenderingServer.call(SET_LDR_TARGET, viewport.get_viewport_rid(), bloom_ldr_requested)
	bloom_effect.set_requested(bloom_requested)

func clear_stock_hdr_bloom(reset_profile: bool = false) -> void:
	if bloom_effect != null:
		CameraEffects.remove(bloom_camera, bloom_effect)
		bloom_effect.close()
		bloom_effect = null
	if bloom_ldr_requested and is_instance_valid(bloom_viewport):
		RenderingServer.call(SET_LDR_TARGET, bloom_viewport.get_viewport_rid(), false)
	bloom_camera = null
	bloom_viewport = null
	_bloom_target = RID()
	bloom_ldr_requested = false
	if reset_profile: bloom_profile = BloomProfile.UNRESOLVED

func stock_hdr_bloom_snapshot() -> Dictionary:
	return {"requested": bloom_requested, "profile": bloom_profile, "ldr_requested": bloom_ldr_requested,
		"effect": bloom_effect.snapshot() if bloom_effect != null else {}}

func update_postprocess(options: Dictionary) -> void:
	if not selected.get("enabled",false) or selected.postprocess == options:
		return
	selected.postprocess = options.duplicate()
	if configured:
		var gamma = gamma_ref.get_ref()
		if not is_instance_valid(gamma): return
		if not gamma.update_postprocess(options):
			configured = false
			set_process(true)

func _process(_delta: float) -> void:
	var world=world_ref.get_ref() if world_ref!=null else null; var area=area_ref.get_ref() if area_ref!=null else null; var gamma=gamma_ref.get_ref() if gamma_ref!=null else null
	if not is_instance_valid(world) or world.closed or world.retiring or not is_instance_valid(area) or not is_instance_valid(gamma): set_process(false); return
	var input: Dictionary=Post.capture(world,area,gamma.camera,(int(selected.postprocess.mask)&4)!=0)
	if input.has("error"): waiting_frames+=1; error=str(input.error); return
	# No repeated profile I/O while waiting for the first real admitted frame.
	configured=gamma.configure_postprocess(world,area,selected.postprocess)
	failed=not configured; error=gamma.post_error; set_process(false)
static func coverage(world: Node3D) -> Dictionary:
	var result:={"geometry":0,"materials":0,"native":0,"unsupported":[],"private_viewports":0,"scope":"Visible 3D materials in this world; UI/private viewports are separate. A supported contract is not proof of full original shader parity."}
	var queue: Array=[world]; var seen: Dictionary={}
	while not queue.is_empty():
		var node: Node=queue.pop_back()
		if node is SubViewport: result.private_viewports+=1; continue
		queue.append_array(node.get_children())
		if not node is GeometryInstance3D or not node.is_visible_in_tree(): continue
		result.geometry+=1
		var materials: Array=[]
		if node.material_override!=null: materials.append(node.material_override)
		else:
			var mesh: Mesh=node.mesh if node is MeshInstance3D else node.multimesh.mesh if node is MultiMeshInstance3D and node.multimesh!=null else null
			if mesh!=null:
				for index in mesh.get_surface_count(): materials.append(node.get_active_material(index) if node is MeshInstance3D else mesh.surface_get_material(index))
		if node.material_overlay!=null: materials.append(node.material_overlay)
		for material in materials:
			if material==null:
				result.materials+=1; result.unsupported.append({"node":str(world.get_path_to(node)),"class":"EngineDefaultMaterial","resource":""}); continue
			var steps:=0
			while material!=null and steps<32:
				steps+=1
				if not seen.has(material.get_instance_id()):
					seen[material.get_instance_id()]=true; result.materials+=1
					if material.get_meta("native_surface_output",false) or material.get_meta("native_invisible_pick",false): result.native+=1
					else: result.unsupported.append({"node":str(world.get_path_to(node)),"class":material.get_class(),"resource":material.resource_path})
				material=material.next_pass
			if material!=null: result.unsupported.append({"node":str(world.get_path_to(node)),"class":"UnboundedMaterialPassChain","resource":""})
	var particles=world.get("particle_stream_group")
	result.shared_particles={"present":is_instance_valid(particles),"native_surface_output":particles.native_surface_output if is_instance_valid(particles) else false,"failure":particles.failure if is_instance_valid(particles) else ""}
	return result
func snapshot() -> Dictionary:
	var world=world_ref.get_ref() if world_ref!=null else null
	return {"requested":selected.duplicate(true),"configured":configured,"failed":failed,"error":error,"waiting_frames":waiting_frames,"coverage":coverage(world) if is_instance_valid(world) else {},"hdr_bloom":stock_hdr_bloom_snapshot(),"ambient_occlusion":stock_ambient_occlusion_snapshot(),
		"shiny_water":_stock_water.snapshot() if _stock_water != null else {},"full_parity":false}
