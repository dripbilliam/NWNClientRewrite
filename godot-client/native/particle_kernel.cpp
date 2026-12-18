// Native visual arithmetic only. Original coordinates are Z-up, quaternions WXYZ.
// No network, file IO, engine scene mutation or JS. RefCounted native owners
// retain private simulation/controller storage. Scene handles are optional and
// expire at the engine lifetime boundary.
// ABI sizes are checked against the pinned engine dump by the build script.
#include "gdextension_interface.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <exception>
#include <mutex>
#include <thread>
#include <optional>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "experimental/particle_pose_cache.hpp"
#include "stock_shadow_light_selection.hpp"
#include "grass_bsp.hpp"

namespace {
GDExtensionClassLibraryPtr library;
GDExtensionInterfaceVariantNewNil new_nil;
GDExtensionInterfaceVariantNewCopy new_copy;
GDExtensionInterfaceVariantDestroy destroy;
GDExtensionInterfaceVariantGetType get_type;
GDExtensionInterfaceVariantGetKeyed get_keyed;
GDExtensionInterfaceVariantGetIndexed get_indexed;
GDExtensionInterfaceVariantSetKeyed set_keyed;
GDExtensionInterfaceVariantSetIndexed set_indexed;
GDExtensionInterfaceVariantCall variant_call;
GDExtensionInterfaceVariantConstruct construct;
GDExtensionInterfaceGetVariantFromTypeConstructor from_type;
GDExtensionInterfaceGetVariantToTypeConstructor to_type;
GDExtensionInterfaceVariantGetPtrConstructor ptr_constructor;
GDExtensionInterfaceVariantGetPtrDestructor ptr_destructor;
GDExtensionInterfaceVariantGetPtrBuiltinMethod builtin_method;
GDExtensionInterfacePackedByteArrayOperatorIndex packed_index;
GDExtensionInterfacePackedByteArrayOperatorIndexConst packed_bytes_read;
GDExtensionInterfaceStringNameNewWithUtf8Chars name_new;
GDExtensionInterfaceStringNewWithUtf8Chars string_new;
GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
GDExtensionInterfaceGlobalGetSingleton global_singleton;
GDExtensionVariantFromTypeConstructorFunc from[ GDEXTENSION_VARIANT_TYPE_VARIANT_MAX ];
GDExtensionTypeFromVariantConstructorFunc to[ GDEXTENSION_VARIANT_TYPE_VARIANT_MAX ];
struct Name {
 alignas(8) uint8_t data[8];
 explicit Name(const char* value){name_new(data,value);}
 ~Name(){ptr_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(data);}
 Name(const Name&)=delete;
};
struct Var {
 alignas(8) uint8_t data[24];
 Var(){new_nil(data);}
 explicit Var(GDExtensionConstVariantPtr source){new_copy(data,source);}
 Var(const Var& v){new_copy(data,v.data);}
 Var(Var&& v) noexcept {new_copy(data,v.data);}
 ~Var(){destroy(data);}
 Var& operator=(const Var& v){if(this!=&v){destroy(data);new_copy(data,v.data);}return *this;}
 static Var number(double n){Var v;destroy(v.data);from[GDEXTENSION_VARIANT_TYPE_FLOAT](v.data,&n);return v;}
 static Var integer(int64_t n){Var v;destroy(v.data);from[GDEXTENSION_VARIANT_TYPE_INT](v.data,&n);return v;}
 static Var boolean(bool n){GDExtensionBool b=n?1:0;Var v;destroy(v.data);from[GDEXTENSION_VARIANT_TYPE_BOOL](v.data,&b);return v;}
 static Var text(const char* value){alignas(8) uint8_t raw[8];string_new(raw,value);Var v;destroy(v.data);from[GDEXTENSION_VARIANT_TYPE_STRING](v.data,raw);ptr_destructor(GDEXTENSION_VARIANT_TYPE_STRING)(raw);return v;}
 static Var dictionary(){Var v;destroy(v.data);GDExtensionCallError error{};construct(GDEXTENSION_VARIANT_TYPE_DICTIONARY,v.data,nullptr,0,&error);if(error.error!=GDEXTENSION_CALL_OK)throw std::runtime_error("Native dictionary construction failed");return v;}
 GDExtensionVariantType type() const{return get_type(data);}
 bool nil() const{return type()==GDEXTENSION_VARIANT_TYPE_NIL;}
 double number() const {
  const auto t=type();if(t==GDEXTENSION_VARIANT_TYPE_FLOAT){double n;to[t](&n,const_cast<uint8_t*>(data));return n;}
  if(t==GDEXTENSION_VARIANT_TYPE_INT){int64_t n;to[t](&n,const_cast<uint8_t*>(data));return static_cast<double>(n);}
  throw std::runtime_error("Native particle value must be numeric");
 }
 int64_t integer() const {if(type()!=GDEXTENSION_VARIANT_TYPE_INT)throw std::runtime_error("Native particle value must be integer");int64_t n;to[GDEXTENSION_VARIANT_TYPE_INT](&n,const_cast<uint8_t*>(data));return n;}
 bool boolean() const {if(type()==GDEXTENSION_VARIANT_TYPE_BOOL){GDExtensionBool n;to[GDEXTENSION_VARIANT_TYPE_BOOL](&n,const_cast<uint8_t*>(data));return n!=0;}return number()!=0;}
};
std::unordered_map<std::string,std::unique_ptr<Var>> keys;
const Var& key(const char* field){auto found=keys.find(field);if(found!=keys.end())return *found->second;Name name(field);auto value=std::make_unique<Var>();destroy(value->data);from[GDEXTENSION_VARIANT_TYPE_STRING_NAME](value->data,name.data);auto* result=value.get();keys.emplace(field,std::move(value));return *result;}
Var get(const Var& v,const char* field){if(v.type()!=GDEXTENSION_VARIANT_TYPE_DICTIONARY)throw std::runtime_error("Native particle dictionary required");Var out;destroy(out.data);GDExtensionBool valid=0;get_keyed(v.data,key(field).data,out.data,&valid);if(!valid)throw std::runtime_error(std::string("Missing native particle field: ")+field);return out;}
void set(Var& v,const char* field,const Var& value){GDExtensionBool valid=0;set_keyed(v.data,key(field).data,value.data,&valid);if(!valid)throw std::runtime_error("Native particle field mutation failed");}
Var at(const Var& v,int64_t i){if(v.type()!=GDEXTENSION_VARIANT_TYPE_ARRAY)throw std::runtime_error("Native particle array required");Var out;destroy(out.data);GDExtensionBool valid=0,oob=0;get_indexed(v.data,i,out.data,&valid,&oob);if(!valid||oob)throw std::runtime_error("Native particle array index invalid");return out;}
int64_t size(Var& v){Name name("size");Var out;destroy(out.data);GDExtensionCallError err{};variant_call(v.data,name.data,nullptr,0,out.data,&err);if(err.error!=GDEXTENSION_CALL_OK)throw std::runtime_error("Native particle array size failed");return out.integer();}
float f(const Var& v,const char* field){return static_cast<float>(get(v,field).number());}
int64_t i(const Var& v,const char* field){const auto n=get(v,field).number();if(!std::isfinite(n)||n<-2147483648.0||n>2147483647.0)throw std::runtime_error(std::string("Native particle integer field is outside its supported range: ")+field+"="+std::to_string(n));return static_cast<int64_t>(n);}
// Original FountainEmitter::Update compares the complete source-node dword to
// zero (140064d12). Binary MDLs expose unsigned words; ASCII may spell -1.
// Preserve that bit pattern only for this field, without widening signed sizes.
uint32_t word32(const Var& v,const char* field){const auto n=get(v,field).number();if(!std::isfinite(n)||std::trunc(n)!=n||n<-2147483648.0||n>4294967295.0)throw std::runtime_error(std::string("Native particle dword field is outside its supported range: ")+field+"="+std::to_string(n));return static_cast<uint32_t>(static_cast<int64_t>(n));}
using V3=std::array<float,3>;using Q4=std::array<float,4>;
template<size_t N>std::array<float,N> values(const Var& v){std::array<float,N> out{};for(size_t n=0;n<N;++n)out[n]=static_cast<float>(at(v,static_cast<int64_t>(n)).number());return out;}
float mix(float a,float b,float t){return t*b+(1.0f-t)*a;}
Q4 multiply(const Q4& l,const Q4& r){const auto a=l[0],b=l[1],c=l[2],d=l[3],w=r[0],x=r[1],y=r[2],z=r[3];return {((a*w-b*x)-c*y)-d*z,((b*w+a*x)+c*z)-d*y,((a*y-b*z)+c*w)+d*x,((b*y+a*z)-c*x)+d*w};}
V3 axis_x(const Q4& q){const auto w=q[0],x=q[1],y=q[2],z=q[3];return {1.0f-2.0f*(z*z+y*y),2.0f*(x*y+w*z),2.0f*(x*z-w*y)};}
V3 axis_y(const Q4& q){const auto w=q[0],x=q[1],y=q[2],z=q[3];return {2.0f*(x*y-w*z),1.0f-2.0f*(z*z+x*x),2.0f*(w*x+z*y)};}
V3 axis_z(const Q4& q){const auto w=q[0],x=q[1],y=q[2],z=q[3];return {2.0f*(w*y+x*z),2.0f*(y*z-w*x),1.0f-2.0f*(y*y+x*x)};}
V3 cross(const V3& a,const V3& b){return {a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]};}
int32_t cvtt(float n){return std::isfinite(n)&&n>=-2147483648.0f&&n<2147483648.0f?static_cast<int32_t>(n):INT32_MIN;}
float rsqrt(float n){int32_t bits;std::memcpy(&bits,&n,4);bits=0x5f3759df-(bits>>1);float estimate;std::memcpy(&estimate,&bits,4);return (1.5f-((n*0.5f)*estimate)*estimate)*estimate;}
int exponent(double v){uint64_t bits;std::memcpy(&bits,&v,8);return static_cast<int>((bits>>52)&2047);}
double polynomial(double v,bool cosine){const double c[]={0.041666666666666664,-0.0013888888888888887,0.000024801587301587298,-2.755731922398589e-7};const double s[]={-0.16666666666666666,0.008333333333333333,-0.0001984126984126984,0.0000027557319223985893};const auto* p=cosine?c:s;const double square=v*v,fourth=square*square,correction=(p[3]*square+p[2])*fourth+(p[1]*square+p[0]);return cosine?(-0.5*square+1)+correction*fourth:v+correction*(v*square);}
float trig(float input,bool cosine){const double value=input,absolute=std::abs(value);if(!std::isfinite(value)||absolute>=500000)throw std::runtime_error("Unmapped native CRT particle angle");if(!cosine&&absolute<0.0001220703125)return input;if(absolute<=0.7853981633974483){if(absolute<0.0078125&&!cosine)return static_cast<float>(value-(value*value*value)*(1.0/6.0));return static_cast<float>(polynomial(value,cosine));}const int quadrant=static_cast<int>(absolute*0.6366197723675814+0.5);const double first=absolute-1.5707963267341256*quadrant;double reduced=first-6.077100506506192e-11*quadrant;const auto exp=exponent(reduced);if(exponent(absolute)-exp>15){const double next=first-6.077100506303966e-11*quadrant;reduced=next-(2.0222662487959506e-21*quadrant-((first-next)-6.077100506303966e-11*quadrant));}const bool use_cos=cosine?(quadrant&1)==0:(quadrant&1)!=0;double result;if(exp<1010){if(exp<=990)result=use_cos?1:reduced;else result=use_cos?1-(reduced*reduced)*0.5:reduced-((1.0/6.0)*reduced)*(reduced*reduced);}else result=polynomial(reduced,use_cos);const bool negative=cosine?((quadrant+1)&2)!=0:((quadrant>>1)&1)!=static_cast<int>(value<0);return static_cast<float>(negative?-result:result);}
uint32_t color_word(const V3& color,float alpha){return (static_cast<uint32_t>(cvtt(alpha))&255)<<24|(static_cast<uint32_t>(cvtt(color[2]))&255)<<16|(static_cast<uint32_t>(cvtt(color[1]))&255)<<8|(static_cast<uint32_t>(cvtt(color[0]))&255);}
float color_scale(float n){return std::clamp(n,0.0f,1.0f)*255.99000549316406f;}
// One uniquely owned Godot byte array is written before publication. No
// queued command ever borrows a mutable native staging vector.
struct WritableBytes {
 alignas(8) uint8_t raw[16];uint8_t* data=nullptr;size_t length;
 explicit WritableBytes(size_t count):length(count){
  ptr_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,0)(raw,nullptr);
  try{Name resize("resize");GDExtensionInt size=static_cast<GDExtensionInt>(length),error=-1;const GDExtensionConstTypePtr args[]={&size};builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,resize.data,848867239)(raw,args,&error,1);if(error!=0)throw std::runtime_error("Native particle buffer allocation failed");if(length)data=packed_index(raw,0);}
  catch(...){ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw);throw;}
 }
 WritableBytes(const WritableBytes&)=delete;WritableBytes& operator=(const WritableBytes&)=delete;
 ~WritableBytes(){ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw);}
 Var publish(){Var out;destroy(out.data);from[GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY](out.data,raw);return out;}
};
Var byte_array(const std::vector<uint8_t>& bytes){WritableBytes out(bytes.size());if(!bytes.empty())std::memcpy(out.data,bytes.data(),bytes.size());return out.publish();}
#include "particle_field_keys.hpp"
#include "particle_simulation.hpp"
#include "cx_particle_record.hpp"
#include "cx_particle_random.hpp"
#include "particle_streams.hpp"
void vertex(std::vector<uint8_t>& bytes,int64_t index,uint32_t color,const V3& position,float u,float v,ParticleStreams* streams=nullptr){if(streams){streams->write(index,color,position,u,v);return;}const auto offset=static_cast<size_t>(index)*24;std::memcpy(bytes.data()+offset,&color,4);std::memcpy(bytes.data()+offset+4,position.data(),12);std::memcpy(bytes.data()+offset+16,&u,4);std::memcpy(bytes.data()+offset+20,&v,4);}
#include "particle_vertices.hpp"
void call_build(void*,GDExtensionClassInstancePtr,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 error->error=GDEXTENSION_CALL_OK;
 if(count!=3){error->error=count<3?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;error->expected=3;new_nil(result);return;}
 try{Var emitter(args[0]),input(args[1]),atlas(args[2]);auto out=build(emitter,input,atlas.boolean());new_copy(result,out.data);}catch(const std::exception& err){auto out=Var::dictionary();set(out,"error",Var::text(err.what()));new_copy(result,out.data);}
}
void free_instance(void*,GDExtensionClassInstancePtr){}
void call_streams(void*,GDExtensionClassInstancePtr,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 error->error=GDEXTENSION_CALL_OK;
 if(count!=4){error->error=count<4?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;error->expected=4;new_nil(result);return;}
 try{Var emitter(args[0]),input(args[1]),atlas(args[2]),retained(args[3]);thread_local ParticleStreams staging;auto out=build(emitter,input,atlas.boolean(),&staging,retained.integer());new_copy(result,out.data);}catch(const std::exception& err){auto out=Var::dictionary();set(out,"error",Var::text(err.what()));new_copy(result,out.data);}
}
bool direct_scene_trace(uint64_t terrain,uint64_t statics,const V3& start,V3& end,V3& normal,bool& hit);
GDExtensionInterfaceClassdbConstructObject3 construct_object;
GDExtensionInterfaceObjectSetInstance set_instance;
#include "scene_wind.hpp"
#include "particle_resident.hpp"
#include "particle_clock_binding.hpp"
#include "particle_upload.hpp"
#include "particle_counters.hpp"
#include "particle_frame_group.hpp"
#include "emitter_lighting.hpp"
#include "particle_geometry_worker.hpp"
#include "particle_presentation.hpp"
#include "cx_particle_draw_order.hpp"
#include "particle_stream_render.hpp"
#include "scene_geometry.hpp"
#include "scene_model.hpp"
#include "scene_index.hpp"
#include "fixed_terrain_support.hpp"
#include "animation_keys.hpp"
#include "raster_conversion.hpp"
#include "mesh_vertex_upload.hpp"
#include "model_control.hpp"
#include "visual_selection.hpp"
#include "model_plan.hpp"
#include "model_hierarchy.hpp"
#include "model_pose_storage.hpp"
#include "character_flex.hpp"
#include "rig_bounds.hpp"
#include "light_history.hpp"
#include "torch_dust.hpp"
#include "world_motion_batch.hpp"
#include "visual_clock_batch.hpp"
#include "scene_visibility_fade.hpp"
#include "actor_opacity_batch.hpp"

namespace grass_bsp_api {

GDExtensionPtrBuiltInMethod packed_size = nullptr;
enum Field : size_t {
 ROOT, ORIGIN, PLANES, RADIUS, VISIBLE, RESIDENT, AVAILABLE, REASON,
 WANT_PLAN, PLAN_RESIDENT, PLAN_VISIBLE, FIELD_COUNT
};
std::array<const Var*, FIELD_COUNT> fields{};

struct PackedInput {
 alignas(8) uint8_t raw[16];
 nwn_grass_bsp::Bytes view{nullptr, 0};

 explicit PackedInput(GDExtensionConstVariantPtr value) {
  if (get_type(value) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) {
   throw std::runtime_error("Grass BSP requires packed byte buffers");
  }
  to[GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY](raw, const_cast<void*>(value));
  GDExtensionInt length = 0;
  packed_size(raw, nullptr, &length, 0);
  if (length > 0) {
   view = {packed_bytes_read(raw, 0), static_cast<size_t>(length)};
  }
 }

 ~PackedInput() { ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw); }
 PackedInput(const PackedInput&) = delete;
 PackedInput& operator=(const PackedInput&) = delete;
};

Var query_field(GDExtensionConstVariantPtr query, Field field, bool required = true) {
 Var value;
 destroy(value.data);
 GDExtensionBool valid = false;
 get_keyed(query, fields[field]->data, value.data, &valid);
 if (!valid && required) {
  throw std::runtime_error("Missing grass BSP query field");
 }
 return value;
}

void output_field(Var& output, Field field, const Var& value) {
 GDExtensionBool valid = false;
 set_keyed(output.data, fields[field]->data, value.data, &valid);
 if (!valid) {
  throw std::runtime_error("Cannot publish grass BSP field");
 }
}

Var ordinals(const std::vector<int32_t>& values) {
 WritableBytes bytes(values.size() * nwn_grass_bsp::ordinal_bytes);
 for (size_t index = 0; index < values.size(); ++index) {
  nwn_grass_bsp::write_index(bytes.data + index * nwn_grass_bsp::ordinal_bytes, values[index]);
 }
 return bytes.publish();
}

Var visible_resident_plan(const std::vector<nwn_grass_bsp::VisibleResident>& rows) {
 constexpr size_t stride = nwn_grass_bsp::ordinal_bytes + sizeof(float);
 WritableBytes bytes(rows.size() * stride);
 for (size_t index = 0; index < rows.size(); ++index) {
  auto* row = bytes.data + index * stride;
  nwn_grass_bsp::write_index(row, rows[index].ordinal);
  nwn_grass_bsp::write_float(row + nwn_grass_bsp::ordinal_bytes, rows[index].distance_squared);
 }
 return bytes.publish();
}

void call(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
  GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 if (count != 4) {
  error->error = count < 4 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected = 4;
  new_nil(result);
  return;
 }

 try {
  const auto query = args[3];
  if (get_type(query) != GDEXTENSION_VARIANT_TYPE_DICTIONARY) {
   throw std::runtime_error("Grass BSP query must be a Dictionary");
  }
  const PackedInput tree(args[0]), parts(args[1]), bounds(args[2]);
  const Var packed_origin = query_field(query, ORIGIN), packed_planes = query_field(query, PLANES);
  const PackedInput origin(packed_origin.data), planes(packed_planes.data);
  const Var visible = query_field(query, VISIBLE), resident = query_field(query, RESIDENT);
  if (visible.type() != GDEXTENSION_VARIANT_TYPE_BOOL || resident.type() != GDEXTENSION_VARIANT_TYPE_BOOL) {
   throw std::runtime_error("Grass BSP query flags must be bools");
  }

  const Var want_plan = (visible.boolean() && resident.boolean()) ? query_field(query, WANT_PLAN, false) : Var{};
  const nwn_grass_bsp::Request request{
   tree.view, parts.view, bounds.view, origin.view, planes.view,
   query_field(query, ROOT).integer(), query_field(query, RADIUS).number(), visible.boolean(), resident.boolean(),
   want_plan.type() == GDEXTENSION_VARIANT_TYPE_BOOL && want_plan.boolean()
  };
  const auto collected = nwn_grass_bsp::collect(request);
  auto output = Var::dictionary();
  output_field(output, AVAILABLE, Var::boolean(true));
  output_field(output, VISIBLE, ordinals(collected.visible));
  output_field(output, RESIDENT, ordinals(collected.resident));
  if (collected.planned) {
   output_field(output, PLAN_RESIDENT, ordinals(collected.admitted_resident));
   output_field(output, PLAN_VISIBLE, visible_resident_plan(collected.visible_resident));
  }
  new_copy(result, output.data);
 } catch (const std::exception& failure) {
  auto output = Var::dictionary();
  output_field(output, AVAILABLE, Var::boolean(false));
  output_field(output, REASON, Var::text(failure.what()));
  new_copy(result, output.data);
 }
}

template<class Property>
void register_collector(const Name& owner, Property property) {
 Name size_name("size");
 packed_size = builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, size_name.data, 3173160232);
 if (!packed_size) return;

 // Intern once during scene initialization. Collection then reads stable
 // pointers without consulting the shared Variant key map on each call.
 fields = {&key("root"), &key("origin"), &key("planes"), &key("radius_squared"),
   &key("visible"), &key("resident"), &key("available"), &key("reason"),
   &key("plan"), &key("plan_resident"), &key("plan_visible")};
 Name method_name("collect_grass_bsp"), empty(""), tree("tree"), parts("parts"), bounds("bounds"), query("query");
 auto returned = property(GDEXTENSION_VARIANT_TYPE_DICTIONARY, empty);
 GDExtensionPropertyInfo arguments[] = {
  property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, tree),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, parts),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, bounds),
  property(GDEXTENSION_VARIANT_TYPE_DICTIONARY, query)
 };
 GDExtensionClassMethodArgumentMetadata metadata[4]{};
 GDExtensionClassMethodInfo method{};
 method.name = method_name.data;
 method.call_func = call;
 method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 method.has_return_value = true;
 method.return_value_info = &returned;
 method.argument_count = 4;
 method.arguments_info = arguments;
 method.arguments_metadata = metadata;
 register_method(library, owner.data, &method);
}

} // namespace grass_bsp_api

bool bind_pose_api(){ {Name node("Node3D"),global("get_global_transform"),ortho("orthonormalized"),quaternion("get_rotation_quaternion"),scale("get_scale"),basis("basis"),origin("origin"),x("x"),y("y"),z("z");
    Name bone("BoneAttachment3D"),skeleton("Skeleton3D"),skeleton_getter("get_skeleton"),
        bone_index("get_bone_idx"),bone_count("get_bone_count"),bone_scale("get_bone_pose_scale");
    node_scale=class_method(node.data,scale.data,3360562783);
    bone_tag=class_tag(bone.data);
    bone_get_skeleton=class_method(bone.data,skeleton_getter.data,1814733083);
    bone_get_index=class_method(bone.data,bone_index.data,3905245786);
    skeleton_get_count=class_method(skeleton.data,bone_count.data,3905245786);
    skeleton_get_scale=class_method(skeleton.data,bone_scale.data,711720468);
    if(!node_scale||!bone_tag||!bone_get_skeleton||!bone_get_index||!skeleton_get_count||!skeleton_get_scale)return false;
 node_transform=class_method(node.data,global.data,3229777777);node_tag=class_tag(node.data);basis_orthonormal=builtin_method(GDEXTENSION_VARIANT_TYPE_BASIS,ortho.data,594669093);basis_quaternion=builtin_method(GDEXTENSION_VARIANT_TYPE_BASIS,quaternion.data,4274879941);basis_scale=builtin_method(GDEXTENSION_VARIANT_TYPE_BASIS,scale.data,1776574132);transform_basis=member_getter(GDEXTENSION_VARIANT_TYPE_TRANSFORM3D,basis.data);transform_origin=member_getter(GDEXTENSION_VARIANT_TYPE_TRANSFORM3D,origin.data);basis_columns[0]=member_getter(GDEXTENSION_VARIANT_TYPE_BASIS,x.data);basis_columns[1]=member_getter(GDEXTENSION_VARIANT_TYPE_BASIS,y.data);basis_columns[2]=member_getter(GDEXTENSION_VARIANT_TYPE_BASIS,z.data);
 if(!node_transform||!node_tag||!basis_orthonormal||!basis_quaternion||!basis_scale||!transform_basis||!transform_origin||!basis_columns[0]||!basis_columns[1]||!basis_columns[2])return false;}return true;}
void initialize(void*,GDExtensionInitializationLevel level){
 if(level!=GDEXTENSION_INITIALIZATION_SCENE)return;
 if(!bind_pose_api()||!bind_scene_model_api()||!scene_index::bind())return;
 particle_scene_boundary::bind();particle_pose_handle::bind(particle_scene_boundary::direct_address);particle_clock_binding::bind(particle_scene_boundary::direct_address);resident::hot_parameters::bind();resident::resident_text::bind();resident::empty_clips::bind();
 resident::compact_particle::bind_preparation_reuse();
 Name name("NwnParticleKernel"),base("RefCounted"),method("vertices"),empty(""),arg0("emitter"),arg1("input"),arg2("atlas_prepared");
 alignas(8) uint8_t hint[8];string_new(hint,"");
 GDExtensionClassCreationInfo6 info{};info.is_abstract=true;info.is_exposed=true;info.is_runtime=true;info.free_instance_func=free_instance;register_class(library,name.data,base.data,&info);
 const auto property=[&](GDExtensionVariantType type,Name& n){GDExtensionPropertyInfo p{};p.type=type;p.name=n.data;p.class_name=empty.data;p.hint_string=hint;p.usage=6;return p;};
 auto ret=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,empty);
 GDExtensionPropertyInfo args[]={property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,arg0),property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,arg1),property(GDEXTENSION_VARIANT_TYPE_BOOL,arg2)};
 GDExtensionClassMethodArgumentMetadata metadata[3]{};GDExtensionClassMethodInfo m{};m.name=method.data;m.call_func=call_build;m.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL|GDEXTENSION_METHOD_FLAG_STATIC;m.has_return_value=true;m.return_value_info=&ret;m.argument_count=3;m.arguments_info=args;m.arguments_metadata=metadata;register_method(library,name.data,&m);
 register_simulation(name,property);
 register_resident(property);
 particle_upload::register_owner(property);
 particle_counters::register_owner(property);
 particle_frame_group::register_owner(property);
 particle_presentation::register_owner(property);
 particle_stream_render::register_owner(property);
 register_scene_wind(property);
 register_scene_geometry(property);
 register_scene_model(property);
 register_scene_index(property);
 fixed_terrain_support::register_owner(property);
 animation_keys::register_validation(name,property);
 grass_bsp_api::register_collector(name,property);
 raster_conversion::register_conversion(name,property);
 mesh_vertex_upload::register_method_info(name,property);
 model_control::register_methods(name,property);
 model_plan::register_method_info(name,property);
 model_pose_storage::register_owner(property);
 character_flex::register_owner(property);
 rig_bounds::register_owner(property);
 light_history::register_owner(property);
 torch_dust::register_owner(property);
 model_hierarchy::register_method_info(name,property);
 visual_selection::register_methods(name,property);
 world_motion_batch::register_methods(name,property);
 visual_clock_batch::register_method_info(name,property);
 scene_visibility_fade::register_method_info(name,property);
 actor_opacity_batch::register_method_info(name,property);
 Name stream_method("streams"),capacity_arg("retained_capacity");
 GDExtensionPropertyInfo stream_args[]={args[0],args[1],args[2],property(GDEXTENSION_VARIANT_TYPE_INT,capacity_arg)};
 GDExtensionClassMethodArgumentMetadata stream_metadata[4]{};m.name=stream_method.data;m.call_func=call_streams;m.argument_count=4;m.arguments_info=stream_args;m.arguments_metadata=stream_metadata;register_method(library,name.data,&m);
 ptr_destructor(GDEXTENSION_VARIANT_TYPE_STRING)(hint);
}
void deinitialize(void*,GDExtensionInitializationLevel level){if(level!=GDEXTENSION_INITIALIZATION_SCENE)return;actor_opacity_batch::unbind();particle_pose_handle::unbind();torch_dust::unregister_owner();light_history::unregister_owner();rig_bounds::unregister_owner();character_flex::unregister_owner();model_pose_storage::unregister_owner();keys.clear();particle_stream_render::unregister_owner();particle_presentation::unregister_owner();particle_frame_group::unregister_owner();particle_counters::unregister_owner();particle_upload::unregister_owner();Name wind("NwnWindManager");unregister_class(library,wind.data);fixed_terrain_support::unregister_owner();Name index("NwnSceneIndex");unregister_class(library,index.data);Name scene("NwnSceneModel");unregister_class(library,scene.data);Name geometry("NwnSceneGeometry");unregister_class(library,geometry.data);Name owner("NwnParticleOwner");unregister_class(library,owner.data);Name name("NwnParticleKernel");unregister_class(library,name.data);}
}
extern "C" __declspec(dllexport) GDExtensionBool nwn_particle_kernel_init(GDExtensionInterfaceGetProcAddress address,GDExtensionClassLibraryPtr lib,GDExtensionInitialization* init){
 library=lib;particle_scene_boundary::direct_address=address;
#define API(var,type,symbol) var=reinterpret_cast<type>(address(symbol));if(!var)return false
 API(new_nil,GDExtensionInterfaceVariantNewNil,"variant_new_nil");API(new_copy,GDExtensionInterfaceVariantNewCopy,"variant_new_copy");API(destroy,GDExtensionInterfaceVariantDestroy,"variant_destroy");API(get_type,GDExtensionInterfaceVariantGetType,"variant_get_type");API(get_keyed,GDExtensionInterfaceVariantGetKeyed,"variant_get_keyed");API(get_indexed,GDExtensionInterfaceVariantGetIndexed,"variant_get_indexed");API(set_keyed,GDExtensionInterfaceVariantSetKeyed,"variant_set_keyed");API(variant_call,GDExtensionInterfaceVariantCall,"variant_call");API(construct,GDExtensionInterfaceVariantConstruct,"variant_construct");API(from_type,GDExtensionInterfaceGetVariantFromTypeConstructor,"get_variant_from_type_constructor");API(to_type,GDExtensionInterfaceGetVariantToTypeConstructor,"get_variant_to_type_constructor");API(ptr_constructor,GDExtensionInterfaceVariantGetPtrConstructor,"variant_get_ptr_constructor");API(ptr_destructor,GDExtensionInterfaceVariantGetPtrDestructor,"variant_get_ptr_destructor");API(builtin_method,GDExtensionInterfaceVariantGetPtrBuiltinMethod,"variant_get_ptr_builtin_method");API(packed_index,GDExtensionInterfacePackedByteArrayOperatorIndex,"packed_byte_array_operator_index");API(packed_bytes_read,GDExtensionInterfacePackedByteArrayOperatorIndexConst,"packed_byte_array_operator_index_const");API(name_new,GDExtensionInterfaceStringNameNewWithUtf8Chars,"string_name_new_with_utf8_chars");API(string_new,GDExtensionInterfaceStringNewWithUtf8Chars,"string_new_with_utf8_chars");API(register_class,GDExtensionInterfaceClassdbRegisterExtensionClass6,"classdb_register_extension_class6");API(register_method,GDExtensionInterfaceClassdbRegisterExtensionClassMethod,"classdb_register_extension_class_method");API(unregister_class,GDExtensionInterfaceClassdbUnregisterExtensionClass,"classdb_unregister_extension_class");
 API(construct_object,GDExtensionInterfaceClassdbConstructObject3,"classdb_construct_object3");API(set_instance,GDExtensionInterfaceObjectSetInstance,"object_set_instance");API(string_utf8,GDExtensionInterfaceStringToUtf8Chars,"string_to_utf8_chars");
 API(global_singleton,GDExtensionInterfaceGlobalGetSingleton,"global_get_singleton");
 API(world_motion_batch::iter_init,GDExtensionInterfaceVariantIterInit,"variant_iter_init");
 API(world_motion_batch::iter_next,GDExtensionInterfaceVariantIterNext,"variant_iter_next");
 API(world_motion_batch::iter_get,GDExtensionInterfaceVariantIterGet,"variant_iter_get");
 API(particle_counters::packed_write,GDExtensionInterfacePackedInt64ArrayOperatorIndex,"packed_int64_array_operator_index");API(particle_counters::packed_read,GDExtensionInterfacePackedInt64ArrayOperatorIndexConst,"packed_int64_array_operator_index_const");
 API(instance_from_id,GDExtensionInterfaceObjectGetInstanceFromId,"object_get_instance_from_id");API(class_method,GDExtensionInterfaceClassdbGetMethodBind,"classdb_get_method_bind");API(ptrcall,GDExtensionInterfaceObjectMethodBindPtrcall,"object_method_bind_ptrcall");API(class_tag,GDExtensionInterfaceClassdbGetClassTag,"classdb_get_class_tag");API(cast_object,GDExtensionInterfaceObjectCastTo,"object_cast_to");API(member_getter,GDExtensionInterfaceVariantGetPtrGetter,"variant_get_ptr_getter");
 API(operator_evaluator,GDExtensionInterfaceVariantGetPtrOperatorEvaluator,"variant_get_ptr_operator_evaluator");
#undef API
 set_indexed=reinterpret_cast<GDExtensionInterfaceVariantSetIndexed>(address("variant_set_indexed"));if(!set_indexed)return false;
 for(int t=1;t<GDEXTENSION_VARIANT_TYPE_VARIANT_MAX;++t){from[t]=from_type(static_cast<GDExtensionVariantType>(t));to[t]=to_type(static_cast<GDExtensionVariantType>(t));}
 if(!animation_keys::bind(address))return false;
 actor_opacity_batch::bind(address);
 if(!raster_conversion::bind(address))return false;
 if(!visual_selection::bind(address))return false;

 init->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE;init->initialize=initialize;init->deinitialize=deinitialize;init->userdata=nullptr;return true;
}
