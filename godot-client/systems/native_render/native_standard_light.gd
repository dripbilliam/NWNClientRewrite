extends RefCounted
const MaterialDetail := preload("res://systems/native_render/native_material_detail.gd")
# Native retail ovr.bif fslit / material / lighting / config, ordinary unmapped
# fragment-lit material at quality 1/2. Base archive and quality-0 vertex paths
# are different policies; do not substitute those equations for this revision.
static func reflection_code(named_anisotropy: bool=false) -> String:
	var filter := "filter_linear_mipmap_anisotropic" if named_anisotropy else "filter_linear_mipmap"
	return """
#ifdef NWN_CUBE_REFLECTION
uniform samplerCube native_reflection_map : %s;
#elif defined(NWN_NAMED_REFLECTION)
uniform sampler2D native_reflection_map : %s,repeat_disable;
#endif
global uniform samplerCube nwn_native_environment_cube;
global uniform bool nwn_native_environment_is_cube;
global uniform bool nwn_native_environment_anisotropic;
global uniform sampler2D nwn_native_environment_filtered : filter_linear_mipmap_anisotropic;
global uniform samplerCube nwn_native_environment_cube_filtered : filter_linear_mipmap_anisotropic;
vec2 nwn_standard_environment_uv(vec3 normal,vec3 position_view){
 vec2 reflect_uv=normal.xy/(1.0+abs(normal.z));
 reflect_uv+=0.5*(position_view.xy/(-position_view.z+0.2));
 return 0.5*reflect_uv+vec2(0.5,0.25);
}
vec3 nwn_cube_direction(vec3 world_reflection){
 return vec3(world_reflection.x,-world_reflection.z,world_reflection.y);
}
vec3 nwn_sample_scene_environment(vec3 view,vec3 normal,mat3 view_to_world,vec2 uv,float lod){
 if(nwn_native_environment_is_cube){
  vec3 direction=nwn_cube_direction(view_to_world*reflect(-view,normal));
  if(nwn_native_environment_anisotropic){return texture(nwn_native_environment_cube_filtered,direction).rgb;}
  return texture(nwn_native_environment_cube,direction).rgb;
 }
 if(nwn_native_environment_anisotropic){return texture(nwn_native_environment_filtered,uv,lod).rgb;}
 return texture(nwn_native_environment,uv,lod).rgb;
}
""" % [filter,filter]
static func code(quality: int,named_anisotropy: bool=false,stock_normal: bool=false,packed_terms: bool=false) -> String:
	# These values all travel from fragment to light at the same precision.
	# A mapped native-surface program also needs its authored tangent frame.
	var terms:="""
varying float nwn_specularity;
varying float nwn_environment_specularity;
varying float nwn_roughness;
varying float nwn_effective_alpha;
"""
	if packed_terms:
		terms="""
varying vec4 nwn_standard_surface_terms;
#define nwn_specularity nwn_standard_surface_terms.x
#define nwn_environment_specularity nwn_standard_surface_terms.y
#define nwn_roughness nwn_standard_surface_terms.z
#define nwn_effective_alpha nwn_standard_surface_terms.w
"""
	return "#define NWN_STANDARD_QUALITY "+str(clampi(quality,0 if stock_normal else 1,2))+"\n"+reflection_code(named_anisotropy)+"\nvarying vec3 nwn_specular_color;"+terms+"""
varying vec2 nwn_environment_uv;
varying vec3 nwn_environment_rgb;
float nwn_fresnel(float cosine){
 float value=1.0-cosine;
 #if NWN_STANDARD_QUALITY>1
 float square=value*value; value*=square*square;
 #else
 value*=value; value*=value;
 #endif
 return value;
}
float nwn_standard_cosine(float ndotl){
 #if NWN_STANDARD_QUALITY>1
 return ndotl> -0.25?smoothstep(0.0,2.0,mix(ndotl,1.0,0.25/1.25))*2.0:0.0;
 #else
 return max(ndotl,0.0);
 #endif
}
float nwn_standard_translucence(float ndotl){
 #if NWN_STANDARD_QUALITY>1
 return ndotl<0.0?-ndotl*(1.0-nwn_effective_alpha):0.0;
 #else
 return 0.0;
 #endif
}
float nwn_standard_specular(vec3 normal,vec3 light,vec3 view,float ndotl){
 float ndotv=max(dot(normal,view),0.0);
 float vdoth=sqrt(dot(view,light)*0.5+0.5);
 float ndoth=clamp((max(ndotl,0.0)+ndotv)*0.5/vdoth,0.0,1.0);
 float roughness_sq=nwn_roughness*nwn_roughness;
 float denominator=ndoth*ndoth*-(1.0-roughness_sq)+1.0;
 float distribution=1.0/(denominator*denominator);
 float base=roughness_sq*0.25;
 #if NWN_STANDARD_QUALITY>1
 base*=1.0/mix(ndotv,1.0,nwn_roughness);
 distribution*=mix(nwn_specularity,1.0,nwn_fresnel(vdoth));
 distribution*=1.0/mix(ndotl,1.0,nwn_roughness);
 #elif NWN_STANDARD_QUALITY==0
 distribution*=nwn_specularity;
 #else
 distribution*=nwn_environment_specularity;
 #endif
 float result=distribution*base;
 if(nwn_effective_alpha<1.0&&nwn_effective_alpha>0.001)result/=max(nwn_effective_alpha,0.1);
 return result;
}
float nwn_standard_environment_scale(){
 float value=nwn_environment_specularity;
 if(nwn_effective_alpha<1.0&&nwn_effective_alpha>0.001)value/=max(nwn_effective_alpha,0.1);
 return value;
}
"""
# The HDR variant shares the native material decode, reflection maps, palette
# and alpha tests. The framebuffer stays linear until the final tone pass.
const HDR_DECLARATIONS := """
varying vec3 nwn_hdr_f0;
varying vec4 nwn_hdr_terms;
"""

static func hdr_fragment(detail: bool) -> String:
	return """
 float metalness=0.0;
#ifdef NWN_REFLECTION_ALPHA
 metalness=nwn_metallicness;
#endif
 nwn_hdr_f0=mix(vec3(0.04),nwn_albedo,metalness);
""" + ("""
 if(nwn_detail_is_physical){
  metalness=nwn_detail_metal;
  nwn_hdr_f0=nwn_detail_f0;
 }else if(nwn_detail_metal>=0.0 || nwn_detail_spec_color.w>0.0){
  if(nwn_detail_metal>=0.0)metalness=nwn_detail_metal;
  nwn_hdr_f0=nwn_specular_color*nwn_specularity;
 }
""" if detail else "") + """
 nwn_hdr_f0=clamp(nwn_hdr_f0,vec3(0.0),vec3(1.0));
 float nwn_diffuse_share=1.0-metalness;
 vec3 ambient_fresnel=mix(nwn_hdr_f0,max(vec3(1.0-sqrt(nwn_roughness)),nwn_hdr_f0),nwn_fresnel(clamp(nwn_ndotv,0.0,1.0)));
 vec3 reflected=ambient_fresnel*nwn_environment_rgb;
#if defined(NWN_HDR_LEGACY) && !defined(NWN_REFLECTION_ALPHA)
 // Legacy textures encode dark crevices in the diffuse map. The native
 // specular mask keeps those texels dark even at grazing angles.
 reflected*=nwn_specular_color;
#endif
 vec3 indirect=ALBEDO*nwn_diffuse_share*(vec3(1.0)-ambient_fresnel)+reflected;
 EMISSION=indirect*%s%s;
 if(native_emission_enabled) EMISSION+=ALBEDO*native_emission;
 %s
 nwn_hdr_terms=vec4(nwn_roughness*nwn_roughness,max(nwn_ndotv,0.0001),nwn_diffuse_share,nwn_roughness);
"""

# Trowbridge-Reitz distribution, height-correlated Smith visibility (fast
# approximation) and Schlick Fresnel. LIGHT_COLOR includes Godot's PI.
# Fold the native attenuation, fog and overlay into one incident irradiance.
const HDR_LIGHT := """
 vec2 lighting=nwn_local_light(ATTENUATION,SPECULAR_AMOUNT,LIGHT_IS_DIRECTIONAL);
 float ndotl=dot(NORMAL,LIGHT);
 float nl=max(ndotl,0.0);
#ifdef NWN_HDR_LEGACY
 // Match the native diffuse falloff on backlit legacy surfaces. The
 // specular lobe still ends at the geometric terminator.
 float diffuse_nl=nwn_standard_cosine(ndotl)+nwn_standard_translucence(ndotl);
#else
 float diffuse_nl=nl;
#endif
 if(lighting.x>0.0 && (diffuse_nl>0.0 || lighting.y>0.5)){
  vec3 incident=LIGHT_COLOR*(lighting.x*(1.0-nwn_fragment_fog)/PI);
  %s
  if(lighting.y>0.5){
   DIFFUSE_LIGHT+=incident*native_ambient*(vec3(1.0)-nwn_hdr_f0)*nwn_hdr_terms.z%s;
  }else{
   %s
#ifdef NWN_HDR_LEGACY
   // The native GGX lobe includes the texture's specular mask, quality
   // setting and alpha compensation. Keep the indirect reflection term
   // for legacy surfaces that have no authored metallic/roughness data.
   vec3 diffuse=diffuse_nl*native_diffuse;
   DIFFUSE_LIGHT+=incident*diffuse*(1.0-nwn_environment_specularity);
   float spec=nl>0.0?nwn_standard_cosine(ndotl)*nwn_standard_specular(NORMAL,LIGHT,VIEW,nl):0.0;
   SPECULAR_LIGHT+=incident*nwn_specular_color*(diffuse*nwn_environment_rgb*nwn_standard_environment_scale()+spec);
#else
   float nv=nwn_hdr_terms.y;
   float a2=nwn_hdr_terms.x;
   float alpha=nwn_hdr_terms.w;
   float vh2=max(0.5+0.5*dot(VIEW,LIGHT),0.0000001);
   float nh2=min(0.25*(nl+nv)*(nl+nv)/vh2,1.0);
   float d=1.0-nh2+nh2*a2;
   float visibility=0.5/mix(2.0*nl*nv,nl+nv,alpha);
   vec3 fresnel=mix(nwn_hdr_f0,vec3(1.0),nwn_fresnel(min(sqrt(vh2),1.0)));
   DIFFUSE_LIGHT+=incident*diffuse_nl*native_diffuse*nwn_hdr_terms.z*(vec3(1.0)-fresnel);
   SPECULAR_LIGHT+=incident*fresnel*(nl*a2*visibility/(d*d));
#endif
  }
 }
"""

static func vertex_code(stock_reflection: bool=false) -> String:
	if stock_reflection:
		return "nwn_environment_uv=nwn_standard_environment_uv(mat3(MODELVIEW_MATRIX)*NORMAL,(MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz);"
	return "nwn_environment_uv=nwn_standard_environment_uv(normalize(MODELVIEW_NORMAL_MATRIX*NORMAL),(MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz);"
static func fragment_code(weather_surface: bool = false, material_detail: bool = false, local_probe := false) -> String:
	# Godot requires fragment->light varying writes in fragment() itself.
	return """
 nwn_specularity=0.04;
 nwn_roughness=0.55;
#ifdef NWN_REFLECTION_ALPHA
 float reflection=1.0-texel.a;
 nwn_specularity=mix(0.04,0.98,min(reflection*8.0,1.0));
 #if NWN_STANDARD_QUALITY>1 || defined(NWN_STOCK_MAPPED_REFLECTION)
 nwn_roughness=mix(0.55,0.125,min(reflection*2.5,1.0));
 #else
 nwn_roughness=mix(0.55,0.175,min(reflection*2.5,1.0));
 #endif
#endif
""" + (MaterialDetail.SURFACE if material_detail else "") + ("""
 if(nwn_weather_puddle>0.0)nwn_roughness=mix(nwn_roughness,0.22,nwn_weather_puddle);
 if(nwn_weather_amount.y>0.0)nwn_roughness=mix(nwn_roughness,0.88,nwn_weather_amount.y);
""" if weather_surface else "") + """
 float nwn_ndotv=dot(NORMAL,VIEW);
 if(nwn_ndotv<0.0){NORMAL=normalize(NORMAL-nwn_ndotv*VIEW);nwn_ndotv=0.0;}
 nwn_environment_specularity=nwn_specularity;
#if NWN_STANDARD_QUALITY>0
 nwn_environment_specularity=mix(mix(nwn_environment_specularity,1.0,nwn_fresnel(nwn_ndotv)),nwn_environment_specularity,sqrt(nwn_roughness));
#endif
 vec3 nwn_albedo=ALBEDO*native_diffuse;
 nwn_specular_color=vec3(min(1.0,max(nwn_albedo.r,max(nwn_albedo.g,nwn_albedo.b))/pow(0.5,2.2)));
#ifdef NWN_REFLECTION_ALPHA
#ifdef NWN_STOCK_REFLECTION_METAL
 float specularity_squared=nwn_specularity*nwn_specularity;
 float nwn_metallicness=clamp(specularity_squared/(0.04+0.96*specularity_squared),0.0,1.0);
#else
 float nwn_metallicness=clamp(10.0*(nwn_specularity-0.04),0.0,1.0);
#endif
 nwn_specular_color=mix(nwn_specular_color,nwn_albedo,nwn_metallicness);
 nwn_effective_alpha=native_alpha;
#else
 nwn_effective_alpha=texel.a*native_alpha;
#endif
""" + (MaterialDetail.SPECULAR if material_detail else "") + """
 #if NWN_STANDARD_QUALITY>1 || defined(NWN_STOCK_NORMAL_DRAW)
 vec2 nwn_sample_uv=nwn_standard_environment_uv(NORMAL,VERTEX);
 #else
 vec2 nwn_sample_uv=nwn_environment_uv;
 #endif
""" + (MaterialDetail.ENVIRONMENT if material_detail else "") + """
#ifdef NWN_CUBE_REFLECTION
 vec3 world_reflection=mat3(INV_VIEW_MATRIX)*reflect(-VIEW,NORMAL);
 vec3 nwn_sample_environment=texture(native_reflection_map,nwn_cube_direction(world_reflection)).rgb;
#elif defined(NWN_NAMED_REFLECTION)
 vec3 nwn_sample_environment=texture(native_reflection_map,nwn_sample_uv,clamp(nwn_roughness*30.0-1.0,0.0,10.0)).rgb;
#else
 vec3 nwn_sample_environment=nwn_sample_scene_environment(VIEW,NORMAL,mat3(INV_VIEW_MATRIX),nwn_sample_uv,clamp(nwn_roughness*30.0-1.0,0.0,10.0));
#endif
 nwn_environment_rgb=sign(nwn_sample_environment)*pow(abs(nwn_sample_environment),vec3(2.2));
""" + ("}\n" if material_detail else "") + (MaterialDetail.LOCAL_ENVIRONMENT if local_probe else "")
