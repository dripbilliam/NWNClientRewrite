extends RefCounted

const VERSION := 1
const MAX_PARTS := 1024
const PACKET := &"nwn_stock_water_copy_v1"
const KEYHOLE_PROGRAM := &"stock_water_keyhole_program"
const DEVICE_SUPPORTS_MSAA := &"nwn_stock_water_msaa_supported"

static var _device_samples: Dictionary = {}

static func capture_part(geometry: MeshInstance3D, shiny: Material, ordinary: Material, ordinal: int) -> Dictionary:
	if (not is_instance_valid(geometry) or not geometry.is_inside_tree() or geometry.is_queued_for_deletion()
		or not is_instance_valid(shiny) or not is_instance_valid(ordinary)
		or shiny == ordinary or geometry.material_override != shiny or ordinal < 0 or ordinal > 2147483647):
		return {}
	var instance := geometry.get_instance()
	var material := shiny.get_rid()
	var fallback := ordinary.get_rid()
	if not instance.is_valid() or not material.is_valid() or not fallback.is_valid():
		return {}
	var row := {"object":geometry.get_instance_id(),"instance":instance,
		"material":material,"ordinary":fallback,"ordinal":ordinal}
	var authored: Dictionary = ordinary.get_meta("stock_bumpy_shiny_binding", {})
	var identity: Variant = authored.get("identity")
	if identity is String and identity.length() == 64 and identity == shiny.get_meta("stock_water_identity", "") \
			and geometry.mesh != null and geometry.mesh.get_rid().is_valid():
		row["mesh"] = geometry.mesh.get_rid()
		row["source_identity"] = identity
		if shiny is ShaderMaterial and shiny.shader != null and shiny.shader.has_meta(KEYHOLE_PROGRAM):
			row["keyhole_program"] = shiny.shader.get_meta(KEYHOLE_PROGRAM)
	row.make_read_only()
	return row

static func stamp(scope: Dictionary, frame: int, samples: int, effect: RID, parts: Array) -> Dictionary:
	if (not scope.is_read_only() or not scope.get("world") is int or scope.world <= 0
		or not scope.get("generation") is int or scope.generation < 0 or frame < 0 or samples not in [2, 4, 8]
		or not effect.is_valid() or not parts.is_read_only() or parts.is_empty() or parts.size() > MAX_PARTS):
		return {}
	for key: String in ["viewport", "target", "scenario", "camera"]:
		var physical: Variant = scope.get(key)
		if not physical is RID or not physical.is_valid():
			return {}
	var offer := {"version":VERSION,"frame":frame,"samples":samples,"world":scope.world,"generation":scope.generation,
		"viewport":scope.viewport,"target":scope.target,"scenario":scope.scenario,"camera":scope.camera,
		"effect":effect,"parts":parts}
	offer.make_read_only()
	return offer

static func _current_viewport(owner: Node3D, generation: int, eye: Camera3D) -> Viewport:
	if (not is_instance_valid(owner) or not owner.is_inside_tree() or owner.is_queued_for_deletion()
		or owner.get("generation") != generation or owner.get("closed") == true or owner.get("retiring") == true
		or not is_instance_valid(eye) or not eye.is_inside_tree() or eye.is_queued_for_deletion()
		or eye.projection != Camera3D.PROJECTION_PERSPECTIVE):
		return null
	var viewport := eye.get_viewport()
	if (viewport == null or viewport != owner.get_viewport() or viewport.get_camera_3d() != eye
		or viewport.use_xr or viewport.use_taa or viewport.vrs_mode != Viewport.VRS_DISABLED
		or viewport.scaling_3d_scale != 1.0 or viewport.screen_space_aa != Viewport.SCREEN_SPACE_AA_DISABLED):
		return null
	return viewport

static func matches_view(scope: Dictionary, owner: Node3D, eye: Camera3D) -> bool:
	var viewport := _current_viewport(owner, scope.generation, eye)
	if viewport == null:
		return false
	# The render target RID belongs to the viewport for its entire lifetime.
	# The render thread still compares this target against the physical view.
	return (scope.world == owner.get_instance_id() and scope.viewport == viewport.get_viewport_rid()
		and scope.camera == eye.get_camera_rid() and scope.scenario == eye.get_world_3d().scenario)

static func from_view(owner: Node3D, generation: int, eye: Camera3D) -> Dictionary:
	var viewport := _current_viewport(owner, generation, eye)
	if viewport == null:
		return {}
	var rid := viewport.get_viewport_rid()
	var target := RenderingServer.viewport_get_render_target(rid)
	var scenario := eye.get_world_3d().scenario
	if not target.is_valid() or not scenario.is_valid():
		return {}
	var scope := {"world":owner.get_instance_id(),"generation":generation,"viewport":rid,"target":target,
		"scenario":scenario,"camera":eye.get_camera_rid()}
	scope.make_read_only()
	return scope

static func supports_viewport(viewport: Viewport, stock_capability: bool) -> int:
	if not stock_capability or not is_instance_valid(viewport):
		return 0
	var samples: int
	match viewport.msaa_3d:
		Viewport.MSAA_2X: samples = 2
		Viewport.MSAA_4X: samples = 4
		Viewport.MSAA_8X: samples = 8
		_: return 0
	# Adapter support is stable for the lifetime of the Vulkan device.
	if not _device_samples.has(samples):
		var can_query := RenderingServer.has_method(DEVICE_SUPPORTS_MSAA)
		_device_samples[samples] = (RenderingServer.call(DEVICE_SUPPORTS_MSAA, samples) == true
			if can_query else samples != 8)
	return samples if _device_samples[samples] else 0
