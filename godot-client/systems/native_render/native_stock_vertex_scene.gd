extends RefCounted
# One retained sampler per opted-in render pool. Its accepted producer lease is
# tied to the world generation; travel never recreates materials or textures.
const VertexLight := preload("res://systems/native_render/native_stock_vertex_light.gd")
const HEADER_ROWS := VertexLight.SCENE_HEADER_ROWS

var texture: ImageTexture
var world_id:=0
var generation:=-1
var ready:=false
var revision:=0
var _image: Image

func _init() -> void:
	_image=Image.create_empty(2,VertexLight.MAX_LIGHTS+HEADER_ROWS,false,Image.FORMAT_RGBAF)
	texture=ImageTexture.create_from_image(_image)

func bind(id: int,epoch: int) -> void:
	world_id=id
	generation=epoch
	ready=false

func receive(frame: Dictionary,id: int,epoch: int) -> bool:
	if id!=world_id or epoch!=generation: return false
	if frame.is_empty():
		ready=false
		return true
	if frame.get("world_id")!=id or frame.get("generation")!=epoch or frame.get("phase")!=0: return false
	if frame.get("gamma")!=true or not VertexLight.valid_scene(frame,true): return false
	var ambient: Vector3=frame.ambient
	var diffuse: Vector3=frame.diffuse
	var direction: Vector3=frame.direction_view
	var floor: Vector3=frame.scene_color
	var falloff: Vector2=frame.falloff
	var positions: PackedVector4Array=frame.positions
	var colors: PackedVector4Array=frame.colors
	_image.set_pixel(0,0,Color(ambient.x,ambient.y,ambient.z,positions.size()))
	_image.set_pixel(1,0,Color(diffuse.x,diffuse.y,diffuse.z,0))
	_image.set_pixel(0,1,Color(direction.x,direction.y,direction.z,0))
	_image.set_pixel(1,1,Color(floor.x,floor.y,floor.z,0))
	_image.set_pixel(0,2,Color(falloff.x,falloff.y,0,0))
	var fog: Vector3=Vector3.ZERO if frame.fog_disabled else frame.fog_color
	var fog_params:=Vector4.ZERO if frame.fog_disabled else VertexLight.fog_parameters(frame.fog_range)
	_image.set_pixel(1,2,Color(fog.x,fog.y,fog.z,1))
	_image.set_pixel(0,3,Color(fog_params.x,fog_params.y,fog_params.z,fog_params.w))
	for n in positions.size():
		_image.set_pixel(0,n+HEADER_ROWS,Color(positions[n].x,positions[n].y,positions[n].z,positions[n].w))
		_image.set_pixel(1,n+HEADER_ROWS,Color(colors[n].x,colors[n].y,colors[n].z,colors[n].w))
	# The renderer consumes this image asynchronously. COW protects next tick's
	# writes without transferring old unused slots into the current draw count.
	texture.update(Image.create_from_data(2,_image.get_height(),false,Image.FORMAT_RGBAF,_image.get_data()))
	ready=true
	revision+=1
	return true
