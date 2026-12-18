extends ShaderMaterial
const GPU_UNIFORMS: String = """
uniform sampler2D highlight_pose_rows : filter_nearest,repeat_disable;
uniform vec3 highlight_eye;
uniform float highlight_pulse;
uniform float highlight_intensity;
"""
# Both the native material and the custom depth-tested pass consume
# exactly the same authored-box projection and packed vertex colors.
const GPU_GEOMETRY: String = """
vec3 nwn_hilite_normalize(vec3 v) {
 float square=(v.x*v.x+v.y*v.y)+v.z*v.z;
 if(square==0.0){return vec3(1.0,0.0,0.0);}
 if(square>=0.99999&&square<=1.00001){return v;}
 return v/sqrt(square);
}
vec3 nwn_hilite_world(vec3 model,vec3 x,vec3 y,vec3 z,vec3 origin) {
 vec3 p=vec3(model.x,model.z,-model.y);
 return vec3(((x.x*p.x+x.y*p.y)+x.z*p.z)+origin.x,((y.x*p.x+y.y*p.y)+y.z*p.z)+origin.y,((z.x*p.x+z.y*p.y)+z.z*p.z)+origin.z);
}
void vertex(){
 int part=VERTEX_ID/18;
 int plane=(VERTEX_ID/6)%3;
 int corner=VERTEX_ID%6;
 ivec2 at=ivec2((part%128)*6,part/128);
 vec4 high=texelFetch(highlight_pose_rows,at+ivec2(4,0),0);
 if(high.w==0.0){
  VERTEX=vec3(0.0);
  COLOR=vec4(0.0);
  UV=vec2(0.0);
 }else{
  vec4 rowx=texelFetch(highlight_pose_rows,at,0);
  vec4 rowy=texelFetch(highlight_pose_rows,at+ivec2(1,0),0);
  vec4 rowz=texelFetch(highlight_pose_rows,at+ivec2(2,0),0);
  vec4 pose=texelFetch(highlight_pose_rows,at+ivec2(3,0),0);
  vec4 tint=texelFetch(highlight_pose_rows,at+ivec2(5,0),0);
  vec3 low=vec3(rowx.w,rowy.w,rowz.w);
  vec3 center=(low+high.xyz)*0.5;
  vec3 lo=(low-center)*highlight_pulse+center;
  vec3 hi=(high.xyz-center)*highlight_pulse+center;
  vec3 eye=highlight_eye-pose.xyz;
  vec3 direction=nwn_hilite_normalize(vec3(eye.x,-eye.z,eye.y));
  vec3 middle=center-direction*(0.001/pose.w);
  vec3 p0,p1,p2,p3;
  if(plane==0){
   p0=vec3(middle.x,lo.y,lo.z);p1=vec3(middle.x,hi.y,lo.z);p2=vec3(middle.x,hi.y,hi.z);p3=vec3(middle.x,lo.y,hi.z);
  }else if(plane==1){
   p0=vec3(lo.x,middle.y,lo.z);p1=vec3(hi.x,middle.y,lo.z);p2=vec3(hi.x,middle.y,hi.z);p3=vec3(lo.x,middle.y,hi.z);
  }else{
   p0=vec3(lo.x,lo.y,middle.z);p1=vec3(hi.x,lo.y,middle.z);p2=vec3(hi.x,hi.y,middle.z);p3=vec3(lo.x,hi.y,middle.z);
  }
  vec3 w0=nwn_hilite_world(p0,rowx.xyz,rowy.xyz,rowz.xyz,pose.xyz);
  vec3 w1=nwn_hilite_world(p1,rowx.xyz,rowy.xyz,rowz.xyz,pose.xyz);
  vec3 w2=nwn_hilite_world(p2,rowx.xyz,rowy.xyz,rowz.xyz,pose.xyz);
  vec3 normal=nwn_hilite_normalize(cross(w1-w0,w2-w0));
  vec3 toward=vec3(direction.x,direction.z,-direction.y);
  float facing=abs((normal.y*toward.y+normal.x*toward.x)+normal.z*toward.z);
  vec3 rgb=tint.xyz;
  if(tint.w<0.4){rgb*=tint.w/0.4;}
  uint red=uint(int(rgb.x*255.0));
  uint green=uint(int(rgb.y*255.0));
  uint blue=uint(int(rgb.z*255.0));
  uint alpha=uint(int(((facing*facing)*highlight_intensity)*255.0));
  uint packed_color=(alpha<<24u)|(blue<<16u)|(green<<8u)|red;
  COLOR=vec4(float(packed_color&255u),float((packed_color>>8u)&255u),float((packed_color>>16u)&255u),float((packed_color>>24u)&255u))/255.0;
  UV=vec2((corner==1||corner==4||corner==5)?1.0:0.0,(corner==2||corner==3||corner==5)?1.0:0.0);
  VERTEX=corner==0?w0:((corner==1||corner==4)?w1:(corner==5?w2:nwn_hilite_world(p3,rowx.xyz,rowy.xyz,rowz.xyz,pose.xyz)));
 }
}
"""
const GPU_VERTICES: String = GPU_UNIFORMS + GPU_GEOMETRY
# Original stock vsvtc/fstc: ApplyColorSpace(vertex/texel), full RGBA
# modulation, RevertColorSpace(rgb). No synthesized mask or alpha scissor.
static var programs: Dictionary={}
var texture: Texture2D
var native_surface_output:=true
var sampler: Dictionary={}
var failure:=""
func configure(value: Texture2D,policy: Dictionary,surface_output: bool=true,implicit_uv: bool=false,procedural: bool=false) -> bool:
	if value==null or not policy.get("filter") is bool or not policy.get("mipmap") is bool or not policy.get("clamp") is int:failure="Native highlight texture/sampler unavailable";return false
	var clamp_mask:=int(policy.clamp)&3
	if clamp_mask in [1,2]:failure="Native per-axis highlight clamp requires a per-axis sampler";return false
	# GL's mixed min/mag cases cannot be represented by one Godot hint:
	# filter1/mip0 = nearest min + linear mag; filter0/mip1 = nearest mipnearest.
	if policy.filter!=policy.mipmap:failure="Native mixed highlight min/mag filter is not yet mapped";return false
	var filtering: String="filter_linear_mipmap" if policy.filter else "filter_nearest"
	if policy.get("anisotropic",false) and policy.filter and policy.mipmap:filtering="filter_linear_mipmap_anisotropic"
	var repeat_hint: String="repeat_enable" if clamp_mask==0 else "repeat_disable"
	var key:=filtering+repeat_hint+str(surface_output)+str(implicit_uv)+str(procedural)
	if not programs.has(key):
		var program:=Shader.new()
		# Stock uses two triangles with the same ordered UVs on every plane.
		var vertex_code: String=""
		if procedural:
			vertex_code=GPU_VERTICES
		elif implicit_uv:
			vertex_code="void vertex(){int i=VERTEX_ID%6;UV=vec2((i==1||i==4||i==5)?1.0:0.0,(i==2||i==3||i==5)?1.0:0.0);}\n"
		program.code="shader_type spatial;\nrender_mode unshaded,blend_add,cull_disabled,depth_draw_never,fog_disabled;\nuniform sampler2D native_highlight_texture : "+filtering+","+repeat_hint+";\n"+vertex_code+"""
vec3 apply_native(vec3 value){return sign(value)*pow(abs(value),vec3(2.2));}
vec3 revert_native(vec3 value){return sign(value)*pow(abs(value),vec3(0.45454545));}
vec3 display_to_linear(vec3 value){
 vec3 low=value/12.92;
 vec3 high=sign(value)*pow((abs(value)+vec3(0.055))/1.055,vec3(2.4));
 return mix(high,low,lessThanEqual(abs(value),vec3(0.04045)));
}
void fragment(){
 vec4 texel=texture(native_highlight_texture,UV);
 vec3 native_display=revert_native(apply_native(COLOR.rgb)*apply_native(texel.rgb));
 ALBEDO=%s;
 ALPHA=COLOR.a*texel.a;
}
""" % ("native_display" if surface_output else "display_to_linear(native_display)")
		programs[key]=program
	shader=programs[key];render_priority=Material.RENDER_PRIORITY_MAX
	texture=value;sampler=policy.duplicate(true);native_surface_output=surface_output
	set_shader_parameter("native_highlight_texture",value);set_meta("native_surface_output",surface_output);failure="";return true
func clear_texture() -> void:
	texture=null;set_shader_parameter("native_highlight_texture",null)
func snapshot() -> Dictionary:
	return {"texture_available":texture!=null,"sampler":sampler.duplicate(true),"native_surface_output":native_surface_output,"failure":failure,"rgb":"original2.2 apply,RGBA product,.45454545 revert","alpha":"vertex alpha times sampled alpha; no discard"}
