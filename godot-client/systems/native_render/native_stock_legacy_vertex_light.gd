extends RefCounted

const SharedSlots := preload("res://systems/native_render/native_stock_water_legacy_light.gd")
const StockVertex := preload("res://systems/native_render/native_stock_vertex_light.gd")
const PHASE := &"stock-nonenhanced-dynamic-before-world"
const ACTOR_PHASE := &"stock-nonenhanced-full-before-dynamic-geometry"
const HEADER := 2
const MAX_LIGHTS := 128
const SOURCE := """
uniform sampler2D stock_legacy_early_light : filter_nearest, repeat_disable;
void stock_early_point(vec4 shape, vec4 light, vec3 position, vec3 normal,
  inout vec3 ambient, inout vec3 diffuse) {
 vec3 offset=shape.xyz-position;
 float distance_squared=dot(offset,offset);
 float attenuation=1.0/(1.0+shape.w*distance_squared);
 if(light.w>0.0){
  ambient+=light.rgb*attenuation;
 }else if(distance_squared>0.0){
  float cosine=dot(normal,offset*inversesqrt(distance_squared));
  if(cosine>0.0){
   attenuation*=cosine;
   diffuse+=light.rgb*attenuation;
  }
 }
}
"""
const AREA_BEGIN := "vec3 normal_world=mat3(MODEL_MATRIX)*NORMAL;"
const AREA_END := "stock_vertex_light=clamp(total,vec3(0.0),vec3(1.0));"
const ORDERED_AREA := """ vec3 view_position=(MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz;
 vec3 normal_view=mat3(MODELVIEW_MATRIX)*NORMAL;
 vec4 ambient_count=texelFetch(stock_legacy_early_light,ivec2(0,0),0);
 vec3 ambient=ambient_count.xyz;
 vec3 area_diffuse=texelFetch(stock_legacy_early_light,ivec2(1,0),0).xyz;
 vec3 area_direction=texelFetch(stock_legacy_early_light,ivec2(0,1),0).xyz;
 vec3 scene_floor=texelFetch(stock_legacy_early_light,ivec2(1,1),0).xyz;
 vec3 diffuse=area_diffuse*max(dot(normal_view,area_direction),0.0);
 for(int i=0;i<int(ambient_count.w);i++){
  int row=i+2;
  vec4 shape=texelFetch(stock_legacy_early_light,ivec2(0,row),0);
  vec4 light=texelFetch(stock_legacy_early_light,ivec2(1,row),0);
  stock_early_point(shape,light,view_position,normal_view,ambient,diffuse);
 }
 vec3 total=stock_material_emission+(ambient*stock_material_ambient+(diffuse+COLOR.rgb)*stock_material_diffuse);
 total=max(total,min(scene_floor*stock_material_diffuse,vec3(1.0)));"""

var texture: ImageTexture
var ready := false
var revision := 0
var _world_id := 0
var _generation := -1
var _camera_id := 0
var phase := PHASE
var _catalog: WeakRef
var _step := -1
var _previous := {}
var _image: Image

func _init() -> void:
	_image = Image.create_empty(2, HEADER + MAX_LIGHTS, false, Image.FORMAT_RGBAF)
	texture = ImageTexture.create_from_image(_image)

static func source_matches(catalog) -> bool:
	return StockVertex.source_supported(catalog)

func bind(world_id: int, generation: int, camera_id: int, catalog, source_phase: StringName = PHASE) -> bool:
	if _world_id != 0 or world_id == 0 or generation < 0 or camera_id == 0 or source_phase not in [PHASE,ACTOR_PHASE] or not source_matches(catalog):
		return false
	_world_id = world_id
	_generation = generation
	_camera_id = camera_id
	_catalog = weakref(catalog)
	phase = source_phase
	return true

func render_ready(world: Node3D) -> bool:
	if not ready or not is_instance_valid(world) or world.closed or world.retiring \
		or world.get_instance_id() != _world_id or world.generation != _generation or world.catalog != _catalog.get_ref():
		return false
	var camera := world.get_viewport().get_camera_3d()
	return is_instance_valid(camera) and camera.get_instance_id() == _camera_id

static func ordered_points(receipt: Dictionary, lamps: Dictionary, view: Transform3D) -> Dictionary:
	if not receipt.get("calls") is Array or not receipt.get("step") is int or receipt.step <= 0:
		return {}
	return SharedSlots.ordered_rows(receipt.calls,lamps,view)

func receive(frame: Dictionary, world_id: int, generation: int, camera_id: int) -> bool:
	if world_id != _world_id or generation != _generation or camera_id != _camera_id:
		return false
	if frame.is_empty():
		ready = false
		return true
	if frame.get("world_id") != _world_id or frame.get("generation") != _generation or frame.get("camera_id") != _camera_id \
		or frame.get("phase") != phase or frame.get("gamma") != false or not frame.get("step") is int \
		or frame.step <= _step:
		return false
	var values := _inputs(frame)
	if values.is_empty():
		ready = false
		return false
	_step = frame.step
	if values != _previous:
		_write(values)
		_previous = values
	ready = true
	return true

static func _inputs(frame: Dictionary) -> Dictionary:
	for name in ["ambient","diffuse","direction_view","scene_color"]:
		if not frame.get(name) is Vector3 or not frame[name].is_finite():
			return {}
	if not frame.get("positions") is PackedVector4Array or not frame.get("colors") is PackedVector4Array:
		return {}
	var positions: PackedVector4Array = frame.positions
	var colors: PackedVector4Array = frame.colors
	if positions.size() != colors.size() or positions.size() > MAX_LIGHTS:
		return {}
	for index in positions.size():
		if not positions[index].is_finite() or positions[index].w <= 0.0 or not colors[index].is_finite() or colors[index].w not in [0.0,1.0]:
			return {}
	return {"ambient": frame.ambient,"diffuse":frame.diffuse,"direction_view":frame.direction_view,"scene_color":frame.scene_color,
		"positions":positions,"colors":colors}

func _write(values: Dictionary) -> void:
	var ambient: Vector3 = values.ambient
	var diffuse: Vector3 = values.diffuse
	var direction: Vector3 = values.direction_view
	var floor: Vector3 = values.scene_color
	var positions: PackedVector4Array = values.positions
	var colors: PackedVector4Array = values.colors
	_image.set_pixel(0,0,Color(ambient.x,ambient.y,ambient.z,positions.size()))
	_image.set_pixel(1,0,Color(diffuse.x,diffuse.y,diffuse.z,0.0))
	_image.set_pixel(0,1,Color(direction.x,direction.y,direction.z,0.0))
	_image.set_pixel(1,1,Color(floor.x,floor.y,floor.z,0.0))
	for index in positions.size():
		var position := positions[index]
		var color := colors[index]
		_image.set_pixel(0,index+HEADER,Color(position.x,position.y,position.z,position.w))
		_image.set_pixel(1,index+HEADER,Color(color.x,color.y,color.z,color.w))
	texture.update(Image.create_from_data(2,_image.get_height(),false,Image.FORMAT_RGBAF,_image.get_data()))
	revision += 1

static func surface_shader(code: String) -> String:
	if code.count(AREA_BEGIN) != 1 or code.count(AREA_END) != 1 or code.count("void vertex(){") != 1:
		return ""
	var begin := code.find(AREA_BEGIN)
	var end := code.find(AREA_END)
	if end <= begin:
		return ""
	return (code.substr(0,begin) + ORDERED_AREA + "\n " + code.substr(end)).replace("void vertex(){",SOURCE+"void vertex(){")
