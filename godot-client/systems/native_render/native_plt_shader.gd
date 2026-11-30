extends RefCounted

const Palette := preload("res://systems/native_data/palette_texture.gd")
const TextureOwner := preload("res://systems/native_render/native_plt_texture.gd")
const INDEX_FORMAT := RenderingDevice.DATA_FORMAT_R8G8_UNORM
const RGBA_FORMAT := RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
const OUTPUT_USAGE := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
const MASTER_USAGE := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
const BANK_SIZE := Palette.SHADER_BANK_HEIGHT * Palette.ROW_BYTES

const VERTEX := """
#version 450
layout(location = 0) out vec2 coordinates;
const vec2 corners[4] = vec2[4](vec2(0.0, 0.0), vec2(1.0, 0.0), vec2(0.0, 1.0), vec2(1.0, 1.0));
void main() {
	coordinates = corners[gl_VertexIndex];
	gl_Position = vec4(coordinates * 2.0 - 1.0, 0.0, 1.0);
}
"""
const CONVERT := """
#version 450
layout(location = 0) in vec2 coordinates;
layout(location = 0) out vec4 color;
layout(set = 0, binding = 0) uniform sampler2D indices;
layout(set = 0, binding = 1) uniform sampler2D palette;
layout(push_constant, std430) uniform PaletteSelection { float rows[16]; } scheme;
void main() {
	vec2 index = texture(indices, coordinates).rg;
	float row = scheme.rows[int(index.g * 255.0 + 0.5)];
	color = texture(palette, vec2(index.r, row));
}
"""
const DOWNSAMPLE := """
#version 450
layout(location = 0) in vec2 coordinates;
layout(location = 0) out vec4 color;
layout(set = 0, binding = 0) uniform sampler2D previous_level;
void main() {
	color = textureLod(previous_level, coordinates, 0.0);
}
"""

var _convert := RID()
var _downsample := RID()
var _indexed_sampler := RID()
var _palette_sampler := RID()
var _mip_sampler := RID()
var _master := RID()
var _bank_ids: Dictionary = {}
var _bank_pixels: Dictionary = {}
var _pipelines: Dictionary = {}
var _failure := ""

static func supports_device() -> bool:
	var rd := RenderingServer.get_rendering_device()
	return (rd != null
		and rd.texture_is_format_supported_for_usage(INDEX_FORMAT,RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT)
		and rd.texture_is_format_supported_for_usage(RGBA_FORMAT,MASTER_USAGE | OUTPUT_USAGE)
		and rd.sampler_is_format_supported_for_filter(RGBA_FORMAT,RenderingDevice.SAMPLER_FILTER_LINEAR))

func publish(record: Dictionary) -> Dictionary:
	if RenderingServer.is_on_render_thread():
		var result: Dictionary = {}
		_publish(record,result)
		return result
	var result: Dictionary = {}
	RenderingServer.call_on_render_thread(_publish.bind(record,result))
	# A material binds this result immediately. Flush the render command queue
	# when it is on a separate thread. The conversion itself stays on the GPU.
	RenderingServer.force_sync()
	return result

func retire() -> void:
	TextureOwner.retire_device_handles(_pipelines.values()+[_convert,_downsample,_indexed_sampler,_palette_sampler,_mip_sampler,_master])
	_pipelines.clear()
	_bank_ids.clear()
	_bank_pixels.clear()
	_convert = RID()
	_downsample = RID()
	_indexed_sampler = RID()
	_palette_sampler = RID()
	_mip_sampler = RID()
	_master = RID()
	_failure = ""

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		TextureOwner.retire_device_handles(_pipelines.values()+[_convert,_downsample,_indexed_sampler,_palette_sampler,_mip_sampler,_master])

func _shader(rd: RenderingDevice,fragment: String,label: String) -> RID:
	var source := RDShaderSource.new()
	source.source_vertex = VERTEX
	source.source_fragment = fragment
	var binary := rd.shader_compile_spirv_from_source(source)
	_failure = binary.compile_error_vertex + binary.compile_error_fragment
	return rd.shader_create_from_spirv(binary,label) if _failure.is_empty() else RID()

func _sampler(rd: RenderingDevice,mag: int, minification: int, repeat_y: int) -> RID:
	var sampler := RDSamplerState.new()
	sampler.mag_filter = mag
	sampler.min_filter = minification
	sampler.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler.repeat_v = repeat_y
	return rd.sampler_create(sampler)

func _initialize(rd: RenderingDevice) -> bool:
	if not _failure.is_empty():
		return false
	if _convert.is_valid():
		return true
	_convert = _shader(rd,CONVERT,"NWN indexed palette generation")
	if not _convert.is_valid():
		if _failure.is_empty():
			_failure = "Unable to create the palette conversion shader."
		return false
	_downsample = _shader(rd,DOWNSAMPLE,"NWN palette texture mip generation")
	if not _downsample.is_valid():
		if _failure.is_empty():
			_failure = "Unable to create the palette mip shader."
		return false
	_indexed_sampler = _sampler(rd,RenderingDevice.SAMPLER_FILTER_NEAREST,RenderingDevice.SAMPLER_FILTER_NEAREST,RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE)
	_palette_sampler = _sampler(rd,RenderingDevice.SAMPLER_FILTER_LINEAR,RenderingDevice.SAMPLER_FILTER_NEAREST,RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT)
	_mip_sampler = _sampler(rd,RenderingDevice.SAMPLER_FILTER_LINEAR,RenderingDevice.SAMPLER_FILTER_LINEAR,RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE)
	if not _indexed_sampler.is_valid() or not _palette_sampler.is_valid() or not _mip_sampler.is_valid():
		_failure = "Unable to create palette texture samplers."
	return _failure.is_empty()

func _make_texture(rd: RenderingDevice, size: Vector2i,format: int,usage: int,levels: int,bytes: PackedByteArray=PackedByteArray()) -> RID:
	var descriptor := RDTextureFormat.new()
	descriptor.format = format
	descriptor.width = size.x
	descriptor.height = size.y
	descriptor.mipmaps = levels
	descriptor.usage_bits = usage
	if usage == OUTPUT_USAGE:
		descriptor.add_shareable_format(RGBA_FORMAT)
		descriptor.add_shareable_format(RenderingDevice.DATA_FORMAT_R8G8B8A8_SRGB)
	return rd.texture_create(descriptor,RDTextureView.new(),[] if bytes.is_empty() else [bytes])

func _prepare_master(rd: RenderingDevice,banks: Dictionary) -> bool:
	var next_ids := _bank_ids.duplicate()
	var next_pixels := _bank_pixels.duplicate()
	for index: int in banks:
		var bank: Dictionary = banks[index]
		if _bank_ids.get(index) == bank.sha256:
			continue
		var rows: PackedByteArray = bank.pixels.duplicate()
		rows.resize(BANK_SIZE)
		next_ids[index] = bank.sha256
		next_pixels[index] = rows
	if _master.is_valid() and next_ids == _bank_ids:
		return true
	var strip := PackedByteArray()
	var absent := PackedByteArray()
	absent.resize(BANK_SIZE)
	for index in Palette.BANKS.size():
		strip.append_array(next_pixels.get(index,absent))
	if _master.is_valid():
		if rd.texture_update(_master,0,strip) != OK:
			return false
	else:
		_master = _make_texture(rd,Vector2i(256,Palette.SHADER_PALETTE_HEIGHT),RGBA_FORMAT,MASTER_USAGE,1,strip)
		if not _master.is_valid():
			return false
	_bank_ids = next_ids
	_bank_pixels = next_pixels
	return true

func _sample(binding: int,sampler: RID,texture: RID) -> RDUniform:
	var result := RDUniform.new()
	result.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	result.binding = binding
	result.add_id(sampler)
	result.add_id(texture)
	return result

func _draw(rd: RenderingDevice,target: RID,shader: RID,uniforms: Array[RDUniform],push: PackedByteArray) -> bool:
	var framebuffer := rd.framebuffer_create([target])
	if not framebuffer.is_valid():
		return false
	var format := rd.framebuffer_get_format(framebuffer)
	var key := [shader,format]
	if not _pipelines.has(key):
		var blend := RDPipelineColorBlendState.new()
		blend.attachments = [RDPipelineColorBlendStateAttachment.new()]
		var pipeline := rd.render_pipeline_create(shader,format,-1,RenderingDevice.RENDER_PRIMITIVE_TRIANGLE_STRIPS,
			RDPipelineRasterizationState.new(),RDPipelineMultisampleState.new(),RDPipelineDepthStencilState.new(),blend)
		if pipeline.is_valid():
			_pipelines[key] = pipeline
	var bindings := rd.uniform_set_create(uniforms,shader,0) if _pipelines.has(key) else RID()
	if not bindings.is_valid():
		rd.free_rid(framebuffer)
		return false
	var list := rd.draw_list_begin(framebuffer,RenderingDevice.DRAW_IGNORE_COLOR_ALL)
	rd.draw_list_bind_render_pipeline(list,_pipelines[key])
	rd.draw_list_bind_uniform_set(list,bindings,0)
	if not push.is_empty():
		rd.draw_list_set_push_constant(list,push,push.size())
	rd.draw_list_draw(list,false,1,4)
	rd.draw_list_end()
	rd.free_rid(bindings)
	rd.free_rid(framebuffer)
	return true

static func valid_record(record: Dictionary) -> bool:
	var recipe: Variant = record.get("stock_plt_shader")
	var image: Variant = record.get("value")
	if not recipe is Dictionary or recipe.get("revision") != Palette.SHADER_REVISION or not image is Dictionary or image.get("format") != "rgba8":
		return false
	if not image.get("width") is int or not image.get("height") is int or not image.get("generate_mips") is bool:
		return false
	if image.width<1 or image.height<1 or image.width>32767 or image.height>32767 or image.width*image.height>16777216:
		return false
	if not recipe.get("indices") is PackedByteArray or recipe.indices.size()!=image.width*image.height*2:
		return false
	if not recipe.get("rows") is PackedInt32Array or recipe.rows.size()!=Palette.SHADER_SELECTORS or not recipe.get("banks") is Dictionary or recipe.banks.is_empty():
		return false
	for row: int in recipe.rows:
		if row<0 or row>=Palette.SHADER_PALETTE_HEIGHT:
			return false
	for index in recipe.banks:
		if not index is int or index<0 or index>=Palette.BANKS.size() or not recipe.banks[index] is Dictionary:
			return false
		var bank: Dictionary = recipe.banks[index]
		if not bank.get("sha256") is String or bank.sha256.length()!=64 or not bank.get("pixels") is PackedByteArray or bank.pixels.is_empty() or bank.pixels.size()>BANK_SIZE or bank.pixels.size()%Palette.ROW_BYTES!=0:
			return false
	return true

func _publish(record: Dictionary,result: Dictionary) -> void:
	if not valid_record(record) or not supports_device():
		result.error = "Indexed palette publication is unavailable."
		return
	var rd := RenderingServer.get_rendering_device()
	var recipe: Dictionary = record.stock_plt_shader
	if not _initialize(rd) or not _prepare_master(rd,recipe.banks):
		result.error = _failure if not _failure.is_empty() else "Unable to prepare the master palette texture."
		return
	var data: Dictionary = record.value
	var size := Vector2i(data.width,data.height)
	var levels := 1
	if data.generate_mips:
		var longest := maxi(size.x,size.y)
		while longest>1:
			longest >>= 1
			levels += 1
	var indexed := _make_texture(rd,size,INDEX_FORMAT,RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT,1,recipe.indices)
	var output := _make_texture(rd,size,RGBA_FORMAT,OUTPUT_USAGE,levels)
	var success := indexed.is_valid() and output.is_valid() and _draw_levels(rd,output,indexed,recipe.rows,levels)
	if indexed.is_valid():
		rd.free_rid(indexed)
	if not success:
		if output.is_valid():
			rd.free_rid(output)
		result.error = "Unable to draw the indexed palette texture."
		return
	var retained := RenderingServer.texture_rd_create(output)
	if not retained.is_valid() or not RenderingServer.texture_get_rd_texture(retained,false).is_valid() or not RenderingServer.texture_get_rd_texture(retained,true).is_valid():
		if retained.is_valid():
			RenderingServer.free_rid(retained)
		rd.free_rid(output)
		result.error = "Unable to retain the generated palette texture."
		return
	result.texture = TextureOwner.take(retained,output,size)

func _draw_levels(rd: RenderingDevice,output: RID,indexed: RID,rows: PackedInt32Array,levels: int) -> bool:
	var previous := rd.texture_create_shared_from_slice(RDTextureView.new(),output,0,0)
	if not previous.is_valid():
		return false
	var coordinates := PackedFloat32Array()
	coordinates.resize(16)
	for layer in rows.size():
		coordinates[layer] = (float(rows[layer])+0.5)/float(Palette.SHADER_PALETTE_HEIGHT)
	var success := _draw(rd,previous,_convert,[_sample(0,_indexed_sampler,indexed),_sample(1,_palette_sampler,_master)],coordinates.to_byte_array())
	for level in range(1,levels):
		if not success:
			break
		var target := rd.texture_create_shared_from_slice(RDTextureView.new(),output,0,level)
		success = target.is_valid() and _draw(rd,target,_downsample,[_sample(0,_mip_sampler,previous)],PackedByteArray())
		rd.free_rid(previous)
		previous = target
	if previous.is_valid():
		rd.free_rid(previous)
	return success
