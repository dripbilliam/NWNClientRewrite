extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Metadata only: Godot still selects/culls lights and renders their shadows.
# The native model shaders reserve their unused light-specular scalar as a
# palette index. 32..2047 remain exact in Godot's half-precision light input;
# 0..2 are ordinary Godot lights and must never alias a native entry.
# Ordinary materials/lights and GUI previews never receive encoded indices.
const CAPACITY:=2016
static var image: Image
static var texture: ImageTexture
static var environment_texture: Texture2D
static var environment_anisotropic := false
static var empty_environment: Texture2D
static var environment_cube: Cubemap
static var empty_environment_cube: Cubemap
static var free_slots: Array[int]=[]
static var active: Dictionary={}
static var dirty:=false
static var revision:=0
static var flushes:=0
static var overflows:=0
static func ensure() -> void:
	if image!=null: return
	image=Image.create(2,CAPACITY,false,Image.FORMAT_RGBAF); image.fill(Color(0,0,0,0))
	texture=ImageTexture.create_from_image(upload_snapshot())
	RenderingServer.global_shader_parameter_add("nwn_native_lights",RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,texture)
	RenderingServer.global_shader_parameter_add("nwn_native_ambient",RenderingServer.GLOBAL_VAR_TYPE_VEC3,Vector3.ZERO)
	var empty:=Image.create(1,1,false,Image.FORMAT_RGBA8); empty.fill(Color.BLACK); empty_environment=ImageTexture.create_from_image(empty); environment_texture=empty_environment
	RenderingServer.global_shader_parameter_add("nwn_native_environment",RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,environment_texture)
	RenderingServer.global_shader_parameter_add("nwn_native_environment_ready",RenderingServer.GLOBAL_VAR_TYPE_BOOL,false)
	var faces: Array[Image]=[empty,empty,empty,empty,empty,empty]
	empty_environment_cube=Cubemap.new()
	empty_environment_cube.create_from_images(faces)
	environment_cube=empty_environment_cube
	RenderingServer.global_shader_parameter_add("nwn_native_environment_cube",RenderingServer.GLOBAL_VAR_TYPE_SAMPLERCUBE,environment_cube)
	RenderingServer.global_shader_parameter_add("nwn_native_environment_is_cube",RenderingServer.GLOBAL_VAR_TYPE_BOOL,false)
	RenderingServer.global_shader_parameter_add("nwn_native_environment_anisotropic",RenderingServer.GLOBAL_VAR_TYPE_BOOL,false)
	RenderingServer.global_shader_parameter_add("nwn_native_environment_filtered",RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D,environment_texture)
	RenderingServer.global_shader_parameter_add("nwn_native_environment_cube_filtered",RenderingServer.GLOBAL_VAR_TYPE_SAMPLERCUBE,environment_cube)
	for index in range(CAPACITY-1,-1,-1): free_slots.append(index)
static func acquire(owner: Node) -> int:
	ensure()
	if free_slots.is_empty():
		overflows+=1
		if overflows==1: push_warning("Native enhanced light palette capacity exceeded; retaining Godot fallback light")
		return -1
	var slot: int=free_slots.pop_back(); active[slot]=weakref(owner); return slot
static func update(slot: int,position: Vector3,state: Dictionary) -> void:
	if not active.has(slot): return
	image.set_pixel(0,slot,Color(position.x,position.y,position.z,maxf(state.range,0.0001)))
	image.set_pixel(1,slot,Color(state.inverse,state.factor,1.0 if state.ambient else 0.0,1.0))
	dirty=true; revision+=1
static func release(slot: int) -> void:
	if not active.has(slot): return
	active.erase(slot); free_slots.append(slot); image.set_pixel(1,slot,Color(0,0,0,0)); dirty=true; revision+=1
static func ambient(value: Vector3) -> void:
	ensure(); RenderingServer.global_shader_parameter_set("nwn_native_ambient",value)
static func environment(value: Texture, anisotropic: bool=false) -> void:
	ensure()
	environment_texture=value if value is Texture2D else empty_environment
	environment_cube=value if value is Cubemap else empty_environment_cube
	environment_anisotropic=anisotropic and value!=null
	RenderingServer.global_shader_parameter_set("nwn_native_environment",environment_texture)
	RenderingServer.global_shader_parameter_set("nwn_native_environment_cube",environment_cube)
	RenderingServer.global_shader_parameter_set("nwn_native_environment_filtered",environment_texture if anisotropic else empty_environment)
	RenderingServer.global_shader_parameter_set("nwn_native_environment_cube_filtered",environment_cube if anisotropic else empty_environment_cube)
	RenderingServer.global_shader_parameter_set("nwn_native_environment_anisotropic",environment_anisotropic)
	RenderingServer.global_shader_parameter_set("nwn_native_environment_is_cube",value is Cubemap)
	RenderingServer.global_shader_parameter_set("nwn_native_environment_ready",value!=null)
static func upload_snapshot() -> Image:
	# A distinct Image object owns immutable COW bytes while RenderingServer
	# consumes the queued upload. Later canonical set_pixel calls detach.
	return Image.create_from_data(image.get_width(),image.get_height(),image.has_mipmaps(),image.get_format(),image.get_data())
static func flush() -> void:
	if not dirty: return
	var uploaded_revision:=revision
	texture.update(upload_snapshot())
	# ImageTexture.update emits changed synchronously. Preserve a new owner
	# publication made by that callback for the following flush.
	dirty=revision!=uploaded_revision; flushes+=1
func _init() -> void: process_priority=1000
func _process(_delta: float) -> void:
	var began:=Timing.begin(); flush(); Timing.count("count_native_lamps",active.size()); Timing.finish("callback_native_lighting",began)
static func shader_code() -> String:
	return """
global uniform sampler2D nwn_native_lights;
global uniform vec3 nwn_native_ambient;
global uniform sampler2D nwn_native_environment;
varying vec3 nwn_world_vertex;
vec2 nwn_local_light(float attenuation,float index_value,bool directional){
 if(directional)return vec2(attenuation,0.0);
 int index=int(round(index_value))-32;
 if(index<0||index>=2016)return vec2(attenuation,0.0);
 vec4 shape=texelFetch(nwn_native_lights,ivec2(0,index),0);
 vec4 policy=texelFetch(nwn_native_lights,ivec2(1,index),0);
 if(policy.a<0.5)return vec2(attenuation,0.0);
 vec3 delta=nwn_world_vertex-shape.xyz;
 float q=dot(delta,delta)/(shape.w*shape.w);
 if(q>=1.0)return vec2(0.0,policy.z);
 // Godot's range envelope, with distance decay=0. Divide out only this
 // envelope, retaining its shadow factor. Never infer distance from shadows.
 float envelope=max(1.0-q*q,0.0); envelope*=envelope;
 float shadow_factor=clamp(attenuation/max(envelope,0.00000001),0.0,1.0);
 return vec2(shadow_factor*(1.0-q)/(policy.x+policy.y*q),policy.z);
}
"""
