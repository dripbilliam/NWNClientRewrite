extends RefCounted

const SHADER_RESOURCE := "inc_postpr_shrp"
const SHADER_DIGEST := "ee5c4fa05e4e3b1e8c72e6740fa50905534089d3ad102d7468a7a54941f0b01b"

const COPY_SOURCE := """#version 450
layout(local_size_x=8,local_size_y=8,local_size_z=1) in;
layout(rgba16f,set=0,binding=0) readonly uniform image2D scene_color;
layout(rgba16f,set=0,binding=1) writeonly uniform image2D frozen_color;
void main(){
 ivec2 coord=ivec2(gl_GlobalInvocationID.xy);
 if(all(lessThan(coord,imageSize(frozen_color))))
  imageStore(frozen_color,coord,imageLoad(scene_color,coord));
}
"""

const PIXEL_CODE := """
layout(rgba16f,set=0,binding=2) readonly uniform image2D frozen_color;
layout(set=0,binding=3) uniform sampler2D scene_depth;
vec3 nwn_sharpen(ivec2 pixel,vec4 center,vec4 depth_terms,vec2 fog){
 ivec2 offsets[4]=ivec2[4](ivec2(-1,0),ivec2(0,1),ivec2(-1,-1),ivec2(-1,1));
 ivec2 last=imageSize(frozen_color)-ivec2(1);
 float strongest=0.0;
 vec2 orthogonal=vec2(0.0);
 vec3 edge_color=vec3(0.0);
 for(int i=0;i<4;++i){
  vec4 a=imageLoad(frozen_color,clamp(pixel+offsets[i],ivec2(0),last));
  vec4 b=imageLoad(frozen_color,clamp(pixel-offsets[i],ivec2(0),last));
  float da=nwn_luma(a.rgb-center.rgb);
  float db=nwn_luma(b.rgb-center.rgb);
  if(i<2){
   bool choose_b=abs(da)<abs(db);
   orthogonal[i]=choose_b?db:da;
   edge_color+=choose_b?b.rgb:a.rgb;
  }
  if(a.a!=center.a)da=0.0;
  if(b.a!=center.a)db=0.0;
  float edge=max(da,db)-abs(min(da,db));
  strongest=max(strongest,edge*(i<2?1.0:0.707));
 }
 float strength=0.0;
 if(sign(orthogonal.x)==sign(orthogonal.y)){
  strength=clamp(10.0*abs(orthogonal.x+orthogonal.y)-3.0,0.0,0.333333);
  center.rgb=mix(center.rgb,0.5*edge_color,strength);
 }
 float edge_adjust=0.0;
 float edge=strongest-0.004;
 if(edge>0.0&&edge<0.15){
  float falloff=max(1.0-edge*(2.0/0.15),0.0);
  edge_adjust=-(1.0-2.0*strength)*(1.0-falloff*falloff);
 }
 float z=texelFetch(scene_depth,pixel,0).r;
 float depth=-(depth_terms.x*z+depth_terms.y)/(depth_terms.z*z+depth_terms.w);
 float fog_weight=clamp(1.0-(depth-fog.x)/(fog.y-fog.x),0.0,1.0);
 float adjustment=(edge_adjust+0.3*fog_weight)/max(nwn_luma(center.rgb),0.2);
 return center.rgb*(1.0+(1.0/(1.0+depth*0.075))*0.065*adjustment);
}
"""

static func profile_matches(catalog) -> bool:
	if catalog == null:
		return false
	var data: PackedByteArray = catalog.get_resource(SHADER_RESOURCE, 2069)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(data)
	return hash.finish().hex_encode() == SHADER_DIGEST
