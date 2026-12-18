extends RefCounted
## One depth framebuffer per projection. The scene samples the complete texture.
var framebuffers: Array[RID] = []
var pipeline: RID
var binding: RID

func setup(rd: RenderingDevice, own: Callable, scene_shader: RID, depth_shader: RID,
		layout: int, resolution: int, layers: int, set_index := 2) -> bool:
	if resolution <= 0 or layers <= 0 or not framebuffers.is_empty():
		return false
	var format := RDTextureFormat.new()
	format.width = resolution
	format.height = resolution
	if layers > 1:
		format.texture_type = RenderingDevice.TEXTURE_TYPE_2D_ARRAY
		format.array_layers = layers
	format.format = RenderingDevice.DATA_FORMAT_D32_SFLOAT
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	var depth: RID = own.call(rd.texture_create(format, RDTextureView.new()))
	if not depth.is_valid():
		return false
	for layer in layers:
		var attachment := depth
		if layers > 1:
			attachment = own.call(rd.texture_create_shared_from_slice(RDTextureView.new(), depth, layer, 0))
			if not attachment.is_valid():
				return false
		var framebuffer: RID = own.call(rd.framebuffer_create([attachment]))
		if not framebuffer.is_valid():
			return false
		framebuffers.append(framebuffer)
	var z := RDPipelineDepthStencilState.new()
	z.enable_depth_test = true
	z.enable_depth_write = true
	z.depth_compare_operator = RenderingDevice.COMPARE_OP_LESS
	pipeline = own.call(rd.render_pipeline_create(depth_shader, rd.framebuffer_get_format(framebuffers[0]),
		layout, RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
		RDPipelineMultisampleState.new(), z, RDPipelineColorBlendState.new()))
	var state := RDSamplerState.new()
	state.enable_compare = true
	state.compare_op = RenderingDevice.COMPARE_OP_LESS_OR_EQUAL
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	var sampler: RID = own.call(rd.sampler_create(state))
	if not pipeline.is_valid() or not sampler.is_valid():
		return false
	var texture := RDUniform.new()
	texture.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	texture.binding = 0
	texture.add_id(sampler)
	texture.add_id(depth)
	binding = own.call(rd.uniform_set_create([texture], scene_shader, set_index))
	return binding.is_valid()
