extends RefCounted

const SHADER_RESOURCE := "inc_postpr_toon"
const SHADER_DIGEST := "e81b3dddcbfef212ab6613ae1099986754a5085d243b818d78995daf14f03846"

const PIXEL_CODE := """
// One edge evaluation per workgroup pixel, plus its 1-pixel sampling halo.
// A halo outside the image still evaluates its own clamped sample footprint.
shared float toon_edges[100];
const ivec2 toon_offsets[8]=ivec2[8](
 ivec2(-1,-1),ivec2(0,-1),ivec2(1,-1),ivec2(-1,0),
 ivec2(1,0),ivec2(-1,1),ivec2(0,1),ivec2(1,1));

float toon_depth_at(ivec2 point,vec4 terms){
 ivec2 last=textureSize(scene_depth,0)-ivec2(1);
 float z=texelFetch(scene_depth,clamp(point,ivec2(0),last),0).r;
 return -(terms.z*z+terms.w)/(terms.x*z+terms.y);
}

float toon_color_at(ivec2 point){
 ivec2 last=imageSize(frozen_color)-ivec2(1);
 vec3 color=imageLoad(frozen_color,clamp(point,ivec2(0),last)).rgb;
 return dot(color,vec3(0.2125,0.7154,0.0721));
}

float toon_gradient(float samples[8],float weight){
 float vertical=-samples[0]-weight*samples[1]-samples[2]+samples[5]+weight*samples[6]+samples[7];
 float horizontal=-samples[5]-weight*samples[3]-samples[0]+samples[7]+weight*samples[4]+samples[2];
 return length(vec2(vertical,horizontal));
}

float toon_edge(ivec2 point,vec4 terms,vec2 thresholds){
 float samples[8];
 for(int i=0;i<8;++i) samples[i]=toon_depth_at(point+toon_offsets[i],terms);
 float depth_gradient=toon_gradient(samples,2.0);
 float depth_min=0.01*thresholds.x;
 float depth_max=thresholds.x+0.25*toon_depth_at(point,terms);
 if(depth_gradient>depth_max) return 1.0;
 float edge=0.0;
 if(depth_gradient>depth_min) edge=(depth_gradient-depth_min)/(depth_max-depth_min);
 if(thresholds.y>0.0){
  for(int i=0;i<8;++i) samples[i]=toon_color_at(point+toon_offsets[i]);
  float color_gradient=toon_gradient(samples,1.41);
  if(color_gradient>thresholds.y) return 1.0;
  float color_min=0.01*thresholds.y;
  if(color_gradient>color_min){
   float amount=(color_gradient-color_min)/(thresholds.y-color_min);
   edge=amount+edge-amount*edge;
  }
 }
 return edge;
}

void toon_prepare(vec4 terms,vec3 options){
 if(options.z<=0.0||options.z>=1.0) return;
 ivec2 origin=ivec2(gl_WorkGroupID.xy)*8-ivec2(1);
 for(uint index=gl_LocalInvocationIndex;index<100u;index+=64u){
  ivec2 tile=ivec2(int(index%10u),int(index/10u));
  toon_edges[index]=toon_edge(origin+tile,terms,options.xy);
 }
 barrier();
}

vec4 nwn_toon(ivec2 pixel,vec4 color,vec4 terms,vec3 options){
 if(options.z==0.0) return color;
 int center=int(gl_LocalInvocationID.x)+int(gl_LocalInvocationID.y)*10+11;
 float edge=options.z<1.0?toon_edges[center]:toon_edge(pixel,terms,options.xy);
 if(edge<=0.001) return color;
 if(options.z<1.0){
  float corners=toon_edges[center+9]+toon_edges[center-9]+toon_edges[center-11]+toon_edges[center+11];
  float adjacent=toon_edges[center-1]+toon_edges[center+1]+toon_edges[center+10]+toon_edges[center-10];
  float neighbors=(0.717*corners+1.41*adjacent)/options.z;
  edge=(2.0*edge*options.z+neighbors)/10.0;
 }
 return mix(color,vec4(0.0,0.0,0.0,1.0),0.8*edge);
}
"""

static func profile_matches(catalog) -> bool:
	if catalog == null: return false
	var data: PackedByteArray = catalog.get_resource(SHADER_RESOURCE, 2069)
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(data)
	return hash.finish().hex_encode() == SHADER_DIGEST
