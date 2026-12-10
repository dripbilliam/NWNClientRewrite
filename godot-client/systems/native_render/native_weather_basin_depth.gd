extends RefCounted
## Export the existing precipitation depth unchanged in R and local retention capacity in G.

const RIM_RADIUS_METRES := 0.85
const COPY_DEPTH := """#version 450
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0) uniform sampler2D scene_depth;
layout(rg32f,set=0,binding=1) uniform writeonly image2D depth_copy;

layout(push_constant,std430) uniform BasinFit {
 vec4 world_height;
 ivec4 strides;
} fit;

const ivec2 CARDINAL[4]=ivec2[4](ivec2(1,0),ivec2(-1,0),ivec2(0,1),ivec2(0,-1));
const ivec2 DIAGONAL[4]=ivec2[4](ivec2(1,1),ivec2(-1,1),ivec2(1,-1),ivec2(-1,-1));

bool valid_depth(float depth){
 return depth>0.0&&depth<=1.0;
}

float rim_relief(ivec2 pixel,ivec2 offset,float centre_depth){
 float rim_depth=texelFetch(scene_depth,pixel+offset,0).r;
 if(!valid_depth(rim_depth))return 0.0;
 // Orthographic inverse view-projection, expressed as a difference to
 // avoid subtracting two large absolute world heights.
 return dot(vec3(vec2(offset),rim_depth-centre_depth),fit.world_height.xyz);
}

float basin_capacity(ivec2 pixel,ivec2 size,float centre_depth){
 if(fit.strides.x==0||!valid_depth(centre_depth))return 0.0;
 ivec2 radius=max(fit.strides.xy,fit.strides.zw);
 if(any(lessThan(pixel,radius))||any(greaterThanEqual(pixel+radius,size)))return 0.0;
 float capacity=0.12;
 for(int i=0;i<4;++i){
  float relief=rim_relief(pixel,CARDINAL[i]*fit.strides.xy,centre_depth);
  if(!(relief>0.005&&relief<=0.45))return 0.0;
  capacity=min(capacity,relief);
 }
 for(int i=0;i<4;++i){
  float relief=rim_relief(pixel,DIAGONAL[i]*fit.strides.zw,centre_depth);
  if(!(relief>0.005&&relief<=0.45))return 0.0;
  capacity=min(capacity,relief);
 }
 return capacity;
}

void main(){
 ivec2 pixel=ivec2(gl_GlobalInvocationID.xy);
 ivec2 size=imageSize(depth_copy);
 if(any(greaterThanEqual(pixel,size)))return;
 float depth=texelFetch(scene_depth,pixel,0).r;
 imageStore(depth_copy,pixel,vec4(depth,basin_capacity(pixel,size,depth),0.0,1.0));
}
"""

static func parameters(matrix: Projection, size: Vector2i) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(32)
	# The weather camera is orthographic. Leave raw depth intact if another
	# camera ever requests export without an affine, invertible projection.
	if size.x <= 0 or size.y <= 0 or not is_zero_approx(matrix.x.w) \
		or not is_zero_approx(matrix.y.w) or not is_zero_approx(matrix.z.w) \
		or absf(matrix.determinant()) <= 0.000000001:
		return bytes
	var inverse := matrix.inverse()
	if not inverse.x.is_finite() or not inverse.y.is_finite() or not inverse.z.is_finite() \
		or not inverse.w.is_finite() or is_zero_approx(inverse.w.w):
		return bytes
	var step := Vector2(2.0 / size.x, 2.0 / size.y) / inverse.w.w
	var horizontal := Vector2(Vector2(inverse.x.x, inverse.x.z).length(), \
		Vector2(inverse.y.x, inverse.y.z).length()) * step.abs()
	if horizontal.x <= 0.000001 or horizontal.y <= 0.000001:
		return bytes
	bytes.encode_float(0, inverse.x.y * step.x)
	bytes.encode_float(4, inverse.y.y * step.y)
	bytes.encode_float(8, inverse.z.y / inverse.w.w)
	var cardinal := Vector2.ONE * RIM_RADIUS_METRES / horizontal
	var diagonal := cardinal / sqrt(2.0)
	bytes.encode_s32(16, maxi(1, roundi(cardinal.x)))
	bytes.encode_s32(20, maxi(1, roundi(cardinal.y)))
	bytes.encode_s32(24, maxi(1, roundi(diagonal.x)))
	bytes.encode_s32(28, maxi(1, roundi(diagonal.y)))
	return bytes
