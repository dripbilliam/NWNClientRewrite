extends RefCounted

const SHADER_RESOURCE := "inc_postpr_dof"
const SHADER_DIGEST := "46d7e05648f4dccaf11406f3360a47de7a9a5dfde600aaa2181f93f8ef22c132"
const NOISE_RESOURCE := "inc_random"
const NOISE_DIGEST := "5494e0410d2491e4d28c77a23871e22474261cdf268ee83045933f83632944e6"
const Cache := preload("res://systems/native_data/prepared_cache.gd")

# Dedicated input contract for the final pass. The centered stock pixel is
# bottom-origin. Source color and reverse-Z depth remain top-origin on Vulkan.
# optics = amount, dead zone, vignette, protect player
# camera = follow distance, pitch in degrees, dialog, cutscene
const PIXEL_CODE := """
layout(set=0,binding=4) uniform sampler2D dof_frozen_color;
const vec2 dof_inner[3]=vec2[3](vec2(.5,0.0),vec2(.25,.433),vec2(-.25,.433));
const vec2 dof_outer[3]=vec2[3](dof_inner[0]+dof_inner[1],dof_inner[1]+dof_inner[2],dof_inner[2]-dof_inner[0]);

vec2 dof_source_uv(vec2 stock_uv){return vec2(stock_uv.x,1.0-stock_uv.y);}
float dof_depth_at(vec2 uv,vec4 projection){
 float z=textureLod(scene_depth,dof_source_uv(uv),0.0).r;
 return -(projection.x*z+projection.y)/(projection.z*z+projection.w);
}
float dof_confusion(float depth,vec2 range,float rate){
 return min(1.0,abs((depth-clamp(depth,range.x,range.y))*rate));
}

vec3 nwn_depth_of_field(ivec2 pixel,ivec2 size,vec3 accumulated,vec4 projection,vec4 optics,vec4 camera,vec2 pointer,int focus_mode){
 vec2 step_uv=1.0/vec2(size);
 vec2 uv=dof_source_uv((vec2(pixel)+0.5)*step_uv);
 float pitch=abs(cos(radians(camera.y)));
 float owner_distance=camera.x+2.5*sqrt(1.0-pitch*pitch)-pitch;
 float focus;
 if(camera.z!=0.0||(focus_mode==0&&camera.w==0.0)){
  focus=owner_distance;
 }else if(focus_mode==1||camera.w!=0.0){
  focus=min(45.0,owner_distance/clamp((pitch*1.15-0.15)*1.414,0.01,1.0));
 }else if(focus_mode==3){
  focus=dof_depth_at(pointer*step_uv,projection)+1.0;
 }else{
  float scale=(0.5+0.5*pitch)/owner_distance;
  float height=0.53+0.9*scale;
  float left=dof_depth_at(vec2(0.49-0.05*scale,height),projection);
  float center=dof_depth_at(vec2(0.5,height),projection);
  float right=dof_depth_at(vec2(0.51+0.05*scale,height),projection);
  focus=max(max(min(center,right),left)-1.0,owner_distance);
 }
 vec2 centered=uv*2.0-1.0;
 float edge=0.5*dot(centered,centered);
 vec2 range=focus+vec2(-0.5,0.5)*optics.y*(1.0-edge);
 float falloff=optics.x*(1.0+optics.z*edge);
 if(optics.w==1.0 || camera.w!=0.0){
  range=vec2(min(range.x,owner_distance),max(range.y,owner_distance));
  falloff/=mix(range.y,range.x,0.5);
 }else{
  falloff/=range.y;
 }
 range=clamp(range,vec2(5.0),vec2(45.0));
 float depth=clamp(dof_depth_at(uv,projection),5.0,45.0);
 float confusion=dof_confusion(depth,range,falloff);
 float noise=fract(sin(dot(uv,vec2(12.9898,78.233)))*43758.5453);
 float x=cos(noise*0.333333*3.14159265359);
 float y=sqrt(1.0-x*x);
 float radius=5.0*float(size.y)/1080.0;
 for(int tap=0;tap<12;++tap){
  vec2 shape=tap<6?dof_inner[tap%3]:dof_outer[tap%3];
  vec2 offset=vec2(dot(shape,vec2(x,-y)),dot(shape,vec2(y,x)))*radius*step_uv;
  if((tap%6)>=3)offset=-offset;
  float neighbor=clamp(dof_depth_at(uv+offset,projection),5.0,45.0);
  float weight=neighbor<depth?dof_confusion(neighbor,range,falloff):confusion;
  accumulated+=textureLod(dof_frozen_color,dof_source_uv(uv+offset*weight),0.0).rgb;
 }
 return accumulated*0.07692308;
}
"""

static func profile_matches(catalog) -> bool:
	if catalog == null:
		return false
	return Cache.digest(catalog.get_resource(SHADER_RESOURCE, 2069)) == SHADER_DIGEST \
		and Cache.digest(catalog.get_resource(NOISE_RESOURCE, 2069)) == NOISE_DIGEST

static func inverse_depth_terms(projection: Projection) -> PackedFloat32Array:
	var inverse := projection.inverse()
	return PackedFloat32Array([inverse.z.z, inverse.w.z, inverse.z.w, inverse.w.w])

# The applied view can lag nominal yaw, pitch and zoom during a stock Follow
# transition. The folded pitch measures the actual optical axis from vertical.
static func frame_packet(camera: Camera3D, focus: Vector3, phases: Vector2i, optics: Dictionary) -> PackedFloat32Array:
	var applied := camera.get_camera_transform()
	var distance := applied.origin.distance_to(focus)
	var pitch := rad_to_deg(acos(clampf(absf(applied.basis.z.normalized().y), 0.0, 1.0)))
	var pointer := Vector2.ZERO
	if optics.mode == 3 and phases == Vector2i.ZERO:
		var viewport := camera.get_viewport()
		var bounds := viewport.get_visible_rect()
		if bounds.size.x <= 0.0 or bounds.size.y <= 0.0: return PackedFloat32Array()
		pointer = (viewport.get_mouse_position() - bounds.position) / bounds.size
	return PackedFloat32Array([optics.amount, optics.deadzone, optics.vignette, float(optics.protect_player),
		distance, pitch, float(phases.x), float(phases.y), pointer.x, pointer.y, float(optics.mode), 0.0])
