extends RefCounted
# Opaque outdoor receivers opt in at material creation. Amounts and the
# nearest roof depth come from the current area's weather owner.
const SHADER_CODE := """
global uniform vec3 native_weather_surface_amounts;
global uniform float native_weather_rain_intensity;
global uniform bool native_weather_surface_low_cost;
global uniform bool native_weather_surface_cover_valid;
global uniform mat4 native_weather_surface_cover_matrix;
global uniform vec3 native_weather_surface_sky;
global uniform sampler2D native_weather_surface_cover_depth : filter_nearest,repeat_disable;
global uniform vec4 native_snow_track_bounds;
global uniform float native_snow_track_clock;
global uniform sampler2D native_snow_track_texture : filter_linear,repeat_disable;

float native_weather_snow_impression(vec3 position, float footprint){
 vec2 uv=(position.xz-native_snow_track_bounds.xy)*native_snow_track_bounds.w;
 if(any(lessThan(uv,vec2(0.0)))||any(greaterThanEqual(uv,vec2(1.0))))return 0.0;
 vec4 mark=textureLod(native_snow_track_texture,uv,0.0);
 if(mark.r<=0.0039)return 0.0;
 float relative_height=position.y-native_snow_track_bounds.z;
 float contact_height=1.0-smoothstep(0.10,0.32,abs(relative_height-mark.g/mark.r));
 float age=max(native_snow_track_clock-mark.b/mark.r,0.0);
 float freshness=1.0-smoothstep(19.0,55.0,age);
 // Centre the filtered edge on the measured outline, with a short
 // transition to smooth the texel boundary.
 float coverage=smoothstep(0.32,0.72,mark.r);
 return coverage*contact_height*freshness*(1.0-smoothstep(0.08,0.23,footprint));
}

vec2 native_weather_open_at(ivec2 pixel, ivec2 last_pixel, float depth){
 vec2 roof_and_basin=texelFetch(native_weather_surface_cover_depth,clamp(pixel,ivec2(0),last_pixel),0).rg;
 // Reverse-Z. Preserve clearance over the receiving surface and soften the
 // depth threshold around shallow blockers.
 float exposure=1.0-smoothstep(0.0008,0.0032,roof_and_basin.x-depth);
 return vec2(exposure,roof_and_basin.y*exposure);
}

vec3 native_weather_exposure(vec3 clip, bool water, bool snow){
 float edge=1.0-max(abs(clip.x),abs(clip.y));
 if(edge<=0.0||clip.z<0.0||clip.z>1.0)return vec3(0.0);
 ivec2 size=textureSize(native_weather_surface_cover_depth,0);
 vec2 texel=(clip.xy*0.5+0.5)*vec2(size)-0.5;
 ivec2 pixel=ivec2(floor(texel));
 ivec2 last_pixel=size-ivec2(1);
 vec2 weight=fract(texel);
 vec2 bilinear_exposure=vec2(0.0);
 if(water||(snow&&native_weather_surface_low_cost)){
  // Blend visibility and basin samples after the depth comparison.
  vec2 top=mix(native_weather_open_at(pixel,last_pixel,clip.z),
    native_weather_open_at(pixel+ivec2(1,0),last_pixel,clip.z),weight.x);
  vec2 bottom=mix(native_weather_open_at(pixel+ivec2(0,1),last_pixel,clip.z),
    native_weather_open_at(pixel+ivec2(1,1),last_pixel,clip.z),weight.x);
  bilinear_exposure=mix(top,bottom,weight.y);
 }
 float snow_exposure=0.0;
 if(snow&&native_weather_surface_low_cost){
  snow_exposure=bilinear_exposure.x;
 }else if(snow){
  // A four-texel-wide tent removes the coarse canopy silhouette.
  // The outer taps fade to zero as the kernel crosses a texel boundary.
  for(int y=-1;y<=2;++y){
   float wy=1.0-0.5*abs(float(y)-weight.y);
   for(int x=-1;x<=2;++x){
    float wx=1.0-0.5*abs(float(x)-weight.x);
    snow_exposure+=native_weather_open_at(pixel+ivec2(x,y),last_pixel,clip.z).x*wx*wy;
   }
  }
  snow_exposure*=0.25;
 }
 return vec3(water?bilinear_exposure:vec2(0.0),snow_exposure)*smoothstep(0.0,0.05,edge);
}

vec3 native_weather_surface_sample(vec3 position, vec3 normal){
 float up=clamp(normal.y*inversesqrt(max(dot(normal,normal),0.000001)),0.0,1.0);
 vec2 amount=native_weather_surface_amounts.xy*vec2(smoothstep(0.08,0.55,up),smoothstep(0.30,0.85,up));
 float pool_amount=up>0.93?native_weather_surface_amounts.z:0.0;
 bool water=amount.x>0.0||pool_amount>0.18;
 if(!water&&amount.y<=0.0)return vec3(0.0);
 vec4 projected=native_weather_surface_cover_matrix*vec4(position,1.0);
 if(projected.w<=0.0)return vec3(0.0);
 vec3 exposure_and_basin=native_weather_exposure(projected.xyz/projected.w,water,amount.y>0.0);
 vec2 exposed=clamp(amount*exposure_and_basin.xz,vec2(0.0),vec2(1.0));
 float puddle=0.0;
 float exposed_pool=pool_amount*exposure_and_basin.x;
 if(exposure_and_basin.y>0.0&&exposed_pool>0.18){
  // As the water drains, the shoreline recedes into the deepest points.
  float fill=smoothstep(0.18,0.76,exposed_pool);
  float shore=mix(0.115,0.008,fill);
  puddle=fill*smoothstep(shore,shore+0.024,exposure_and_basin.y)
   *smoothstep(0.93,0.995,up)*smoothstep(0.76,0.98,exposure_and_basin.x)
   *(1.0-smoothstep(0.14,0.65,exposed.y));
 }
 return vec3(exposed,puddle);
}

float native_weather_hash(vec2 cell){
 vec2 seed=fract(cell*vec2(0.3183099,0.3678794));
 float scrambled=dot(seed,seed.yx+vec2(19.23,47.53));
 return fract(scrambled*(seed.x+seed.y+0.17));
}

float native_weather_puddle_ripple(vec2 world, float footprint, float intensity, float time){
 // Keep each drop and its antialiasing kernel inside its own cell, so
 // there is no neighbour search or discontinuity at the cell boundary.
 vec2 lattice=world*2.0;
 float pixel_span=footprint*2.0;
 float filter_weight=1.0-smoothstep(0.075,0.23,pixel_span);
 if(filter_weight<=0.0)return 0.0;
 vec2 cell=floor(lattice);
 float clock=time*1.65+native_weather_hash(cell+vec2(17.0,9.0));
 float age=fract(clock);
 vec2 impact_seed=cell+floor(clock)*vec2(0.731,0.417);
 float impact=smoothstep(0.0,0.12,intensity-native_weather_hash(impact_seed+vec2(5.0,43.0)));
 if(impact<=0.0)return 0.0;
 vec2 center=vec2(native_weather_hash(impact_seed+vec2(25.0,11.0)),
  native_weather_hash(impact_seed+vec2(3.0,61.0)));
 center=vec2(0.36)+0.28*center;
 float separation=length(fract(lattice)-center)-mix(0.024,0.265,age);
 float width=clamp(0.52*pixel_span,0.025,0.064);
 float crest=1.0-smoothstep(0.0,width,abs(separation));
 float trough=1.0-smoothstep(0.0,width,abs(separation+1.35*width));
 float fade=smoothstep(0.025,0.17,age)*(1.0-smoothstep(0.43,0.99,age));
 return impact*filter_weight*fade*(crest-0.38*trough);
}

float native_weather_snow_noise(vec2 point, float footprint){
 if(footprint>=1.25)return 0.5;
 vec2 cell=floor(point);
 vec2 weight=fract(point);
 weight=weight*weight*(3.0-2.0*weight);
 float top=mix(native_weather_hash(cell),native_weather_hash(cell+vec2(1.0,0.0)),weight.x);
 float bottom=mix(native_weather_hash(cell+vec2(0.0,1.0)),native_weather_hash(cell+vec2(1.0,1.0)),weight.x);
 return mix(mix(top,bottom,weight.y),0.5,smoothstep(0.55,1.25,footprint));
}

vec3 native_weather_surface_linear(vec3 base, vec2 amount, vec2 world, float footprint, vec2 standing_water, float impression){
 vec3 wet=base*(1.0-0.24*amount.x);
 if(standing_water.x>0.0){
  vec3 pool=wet*vec3(0.64,0.73,0.80);
  wet=mix(wet,pool+native_weather_surface_sky*standing_water.y,standing_water.x);
 }
 if(amount.y<=0.0)return wet;
 // World-space drifts break up accumulation. Smaller clumps and powder fade
 // to their average as they become too small to sample without shimmering.
 vec2 wind=vec2(dot(world,vec2(0.8,0.6)),dot(world,vec2(-0.6,0.8)));
 float drift=native_weather_snow_noise(wind*vec2(0.62,1.15),footprint*1.15);
 float clumps=native_weather_snow_noise(world*3.6+vec2(27.0,13.0),footprint*3.6);
 float powder=native_weather_snow_noise(wind*16.0+vec2(41.0,17.0),footprint*16.0);
 float thickness=amount.y+(drift-0.5)*0.46+(clumps-0.5)*0.20;
 float buildup=amount.y*mix(0.28,1.0,smoothstep(0.08,0.93,thickness));
 float lightness=dot(clamp(base,vec3(0.0),vec3(1.0)),vec3(0.2126,0.7152,0.0722));
 // Preserve the ground's luminance detail inside thick snow and leave more
 // of the original surface visible between clumps as the layer recedes.
 float substrate=0.43+0.57*sqrt(lightness);
 vec3 snow=mix(vec3(0.73,0.79,0.85),vec3(0.94,0.95,0.97),drift);
 snow*=(0.80+0.26*clumps+0.10*powder)*substrate;
 // Compress the snow that has already accumulated over this surface.
 // Shallow and deep patches keep the same outline and fade with their snow.
 float snow_alpha=buildup*(0.50+0.15*clumps)*(1.0-0.68*impression);
 return mix(wet,snow*(1.0-0.09*impression),snow_alpha);
}
vec3 native_weather_surface_display(vec3 base, vec2 amount, vec2 world, float footprint, vec2 standing_water, float impression){
 if(all(lessThanEqual(amount,vec2(0.0)))&&standing_water.x<=0.0)return base;
 vec3 linear=sign(base)*pow(abs(base),vec3(2.2));
 vec3 adjusted= native_weather_surface_linear(linear,amount,world,footprint,standing_water,impression);
 return sign(adjusted)*pow(abs(adjusted),vec3(0.45454545));
}
"""

const CUTOUT_ALPHA_PARAMETER := &"native_weather_cutout_alpha"
const CUTOUT_ALPHA_CODE := "uniform sampler2D native_weather_cutout_alpha : filter_linear_mipmap;\n"

static func fragment(color: String, display_encoded: bool = false, cutout: bool = false) -> String:
	var color_function := "native_weather_surface_display" if display_encoded else "native_weather_surface_linear"
	var cutout_snow := """
  // The coarsest mip measures diffuse alpha coverage across the cutout,
  // including holes off this fragment. Solid textures still receive snow.
  if(nwn_weather_amount.y>0.0&&native_has_texture){
   float coverage=textureLod(native_weather_cutout_alpha,vec2(0.5),16.0).a;
   nwn_weather_amount.y*=mix(0.28,1.0,smoothstep(0.50,0.94,coverage));
  }
""" if cutout else ""
	return """
 vec2 nwn_weather_amount=vec2(0.0);
 float nwn_weather_puddle=0.0;
 if(CAMERA_VISIBLE_LAYERS!=524288u&&native_weather_surface_cover_valid&&any(greaterThan(native_weather_surface_amounts,vec3(0.0)))){
  vec3 nwn_weather_position=(INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz;
  vec3 nwn_weather_normal=mat3(INV_VIEW_MATRIX)*NORMAL;
  bool nwn_live_puddle_rain=!native_weather_surface_low_cost&&native_weather_rain_intensity>0.0
   &&native_weather_surface_amounts.z>0.18;
  float nwn_weather_footprint=0.0;
  if(native_weather_surface_amounts.y>0.0||nwn_live_puddle_rain){
   vec2 world_derivative_x=dFdx(nwn_weather_position.xz);
   vec2 world_derivative_y=dFdy(nwn_weather_position.xz);
   nwn_weather_footprint=sqrt(max(dot(world_derivative_x,world_derivative_x),dot(world_derivative_y,world_derivative_y)));
  }
  vec3 nwn_weather_surface=native_weather_surface_sample(nwn_weather_position,nwn_weather_normal);
  nwn_weather_amount=nwn_weather_surface.xy;
%s
  nwn_weather_puddle=nwn_weather_surface.z;
  float nwn_puddle_reflectance=0.0;
  if(nwn_weather_puddle>0.0){
   float grazing=1.0-clamp((mat3(INV_VIEW_MATRIX)*VIEW).y,0.0,1.0);
   float grazing_squared=grazing*grazing;
   nwn_puddle_reflectance=0.038+0.60*grazing_squared*grazing_squared*grazing;
   if(nwn_live_puddle_rain){
    float ripple=native_weather_puddle_ripple(nwn_weather_position.xz,nwn_weather_footprint,native_weather_rain_intensity,TIME);
    nwn_puddle_reflectance=clamp(nwn_puddle_reflectance+(0.24+0.10*grazing)*ripple,0.008,0.78);
   }
  }
  float impression=0.0;
  if(nwn_weather_amount.y>0.0&&native_snow_track_bounds.w>0.0&&nwn_weather_footprint<0.23){
   impression=native_weather_snow_impression(nwn_weather_position,nwn_weather_footprint);
  }
  %s=%s(%s,nwn_weather_amount,nwn_weather_position.xz,nwn_weather_footprint,vec2(nwn_weather_puddle,nwn_puddle_reflectance),impression);
 }
""" % [cutout_snow,color,color_function,color]
