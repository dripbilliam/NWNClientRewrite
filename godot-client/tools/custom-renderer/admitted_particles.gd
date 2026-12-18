extends RefCounted
## Submit the live world's native stream directly to the custom framebuffer.
## The group owns simulation, textures, emission order and packet lifetime.
## Only the render thread creates or reads the independent soft-depth copy.
const Effect = preload("res://systems/native_render/particle_stream_effect.gd")

var _soft_depth: RID

# Camera3D returns a Y-up projection with NDC depth [-1, 1]. The native
# renderer expects a Vulkan viewport with near=1 and far=0. Use the exact
# same matrices for opaque geometry, transparent geometry and particles.
static func projection(camera: Camera3D) -> Projection:
	var correction := Projection(Vector4(1, 0, 0, 0), Vector4(0, -1, 0, 0),
		Vector4(0, 0, -0.5, 0), Vector4(0, 0, 0.5, 1))
	return correction * camera.get_camera_projection()

static func collect(world, admitted: Dictionary, camera: Camera3D, clip: Projection, view: Projection, frame: Dictionary) -> String:
	var group = world.get("particle_stream_group")
	if group == null:
		return ""
	if not is_instance_valid(group) or group.scope_root != world or not group.custom_target:
		return "Particle stream does not belong to the current custom world"
	# The custom pre-draw callback can run before the world's registered
	# visibility callback. Flush any late hide or revoke before our draw.
	group.apply_custom_admission(admitted)
	group.refresh_visibility()
	if group.closed or not group.failure.is_empty() or not is_instance_valid(group.renderer):
		return "Custom particle stream unavailable • " + str(group.failure)
	if group.camera != camera:
		return "" # No published packet for this camera yet.
	frame.particles = group.renderer
	frame.soft_depth = group.effect.soft_depth_enabled
	frame.particle_matrices = Effect.pack_view_matrices(clip, view).to_byte_array()
	return ""

func draw(rd: RenderingDevice, framebuffer: RID, depth: RID, frame: Dictionary, own: Callable) -> String:
	if not frame.has("particles"):
		return ""
	var stream: RefCounted = frame.particles
	var sampled := RID()
	if frame.soft_depth and stream.call("has_soft_draw"):
		# The real depth image stays attached for reverse-Z testing. Never
		# sample it simultaneously from the soft-particle fragment shader.
		var size: Vector2i = frame.size
		if not _soft_depth.is_valid():
			var format := RDTextureFormat.new()
			format.width = size.x
			format.height = size.y
			format.format = RenderingDevice.DATA_FORMAT_D32_SFLOAT
			# The device classifies copies by depth usage as well as by format.
			format.usage_bits = RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT \
				| RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
			_soft_depth = own.call(rd.texture_create(format, RDTextureView.new()))
			if not _soft_depth.is_valid():
				return "Cannot allocate soft particle depth"
		if rd.texture_copy(depth, _soft_depth, Vector3.ZERO, Vector3.ZERO, Vector3(size.x, size.y, 1), 0, 0, 0, 0) != OK:
			return "Cannot copy world depth for soft particles"
		sampled = _soft_depth
	stream.call("draw", rd, framebuffer, frame.particle_matrices, RenderingDevice.TEXTURE_SAMPLES_1,
		sampled, RID(), Vector4.ZERO, {})
	if stream.has_method("has_error") and not stream.call("has_error"):
		return ""
	var state: Dictionary = stream.call("dispatch", 2, {})
	if int(state.get("error", 1)) != 0:
		return "Native particle draw failed • " + str(state.get("failure", state.get("error")))
	return ""
