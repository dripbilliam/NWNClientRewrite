// Private highlight GDExtension. World bounds fitting borrows the scene
// thread's camera for this call only. No scene mutation or retained inputs.
#include "gdextension_interface.h"
#include "geometry_math.hpp"
#include <algorithm>
#include <chrono>
#include <string>
#include <memory>
#include <thread>
#include <unordered_map>
namespace {
GDExtensionClassLibraryPtr library;
GDExtensionInterfaceGetProcAddress scene_api;
GDExtensionInterfaceVariantNewNil new_nil;
GDExtensionInterfaceVariantNewCopy new_copy;
GDExtensionInterfaceVariantDestroy destroy;
GDExtensionInterfaceVariantGetType get_type;
GDExtensionInterfaceVariantSetKeyed set_keyed;
GDExtensionInterfaceVariantConstruct construct;
GDExtensionInterfaceGetVariantFromTypeConstructor get_from;
GDExtensionInterfaceGetVariantToTypeConstructor get_to;
GDExtensionInterfaceVariantGetPtrConstructor get_constructor;
GDExtensionInterfaceVariantGetPtrDestructor get_destructor;
GDExtensionInterfaceVariantGetPtrBuiltinMethod get_method;
GDExtensionInterfaceStringNameNewWithUtf8Chars name_new;
GDExtensionInterfaceStringNewWithUtf8Chars string_new;
GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
GDExtensionInterfacePackedByteArrayOperatorIndex bytes_mutable;
GDExtensionInterfacePackedByteArrayOperatorIndexConst bytes_read;
GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst floats_read;
GDExtensionInterfacePackedColorArrayOperatorIndexConst colors_read;
GDExtensionInterfaceArrayOperatorIndexConst array_read;
GDExtensionInterfacePackedVector3ArrayOperatorIndexConst vectors_read;
GDExtensionInterfaceClassdbGetMethodBind class_method;
GDExtensionInterfaceClassdbGetClassTag class_tag;
GDExtensionInterfaceObjectCastTo cast_object;
GDExtensionInterfaceObjectMethodBindPtrcall ptrcall;
GDExtensionMethodBindPtr unproject_position;
void* camera_tag;
std::thread::id scene_thread;
GDExtensionInterfaceObjectGetInstanceFromId instance_from_id;
GDExtensionInterfaceObjectGetInstanceId object_id;
GDExtensionInterfacePackedInt64ArrayOperatorIndexConst integers_read;
GDExtensionInterfaceVariantGetKeyed get_keyed;
GDExtensionInterfaceVariantEvaluate evaluate;
GDExtensionInterfaceVariantGetPtrUtilityFunction get_utility;
GDExtensionPtrUtilityFunction same_variant;
GDExtensionMethodBindPtr get_parent, is_ancestor_of, get_meta, is_queued, is_inside_tree, get_transform;
GDExtensionPtrBuiltInMethod array_append;
void* node_tag;
void* node3d_tag;
GDExtensionVariantFromTypeConstructorFunc from[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX]{};
GDExtensionTypeFromVariantConstructorFunc to[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX]{};
GDExtensionPtrBuiltInMethod lengths[GDEXTENSION_VARIANT_TYPE_VARIANT_MAX]{};
GDExtensionPtrBuiltInMethod byte_resize;
struct Name {alignas(8) uint8_t raw[8];explicit Name(const char* text){name_new(raw,text);}~Name(){get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(raw);}Name(const Name&)=delete;};
struct Var {
 alignas(8)uint8_t raw[24];Var(){new_nil(raw);}explicit Var(GDExtensionConstVariantPtr v){new_copy(raw,v);}Var(const Var& v){new_copy(raw,v.raw);}~Var(){destroy(raw);}
 static Var type(GDExtensionVariantType kind,const void* value){Var out;destroy(out.raw);from[kind](out.raw,const_cast<void*>(value));return out;}
 static Var integer(int64_t value){return type(GDEXTENSION_VARIANT_TYPE_INT,&value);}
 static Var boolean(bool value){GDExtensionBool v=value;return type(GDEXTENSION_VARIANT_TYPE_BOOL,&v);}
 static Var text(const char* value){alignas(8)uint8_t data[8];string_new(data,value);Var out=type(GDEXTENSION_VARIANT_TYPE_STRING,data);get_destructor(GDEXTENSION_VARIANT_TYPE_STRING)(data);return out;}
 static Var dictionary(){Var out;destroy(out.raw);GDExtensionCallError error{};construct(GDEXTENSION_VARIANT_TYPE_DICTIONARY,out.raw,nullptr,0,&error);if(error.error!=GDEXTENSION_CALL_OK)throw std::runtime_error("Highlight result dictionary allocation failed");return out;}
};
void put(Var& dictionary,const char* key,const Var& value){Var k=Var::text(key);GDExtensionBool valid=0;set_keyed(dictionary.raw,k.raw,value.raw,&valid);if(!valid)throw std::runtime_error("Highlight result publication failed");}
struct Raw {
 alignas(8)uint8_t raw[64]{};GDExtensionVariantType kind;
 Raw(GDExtensionConstVariantPtr value,GDExtensionVariantType expected):kind(expected){if(get_type(value)!=expected)throw std::runtime_error("Unexpected highlight input type");to[kind](raw,const_cast<void*>(value));}
 ~Raw(){get_destructor(kind)(raw);}Raw(const Raw&)=delete;
 int64_t size()const{GDExtensionInt count=0;lengths[kind](const_cast<uint8_t*>(raw),nullptr,&count,0);return count;}
};
Var packed(const std::vector<uint8_t>& input){
 alignas(8)uint8_t raw[16];get_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,0)(raw,nullptr);
 try{const GDExtensionInt size=static_cast<GDExtensionInt>(input.size());const GDExtensionConstTypePtr args[]={&size};GDExtensionInt resized=0;byte_resize(raw,args,&resized,1);if(resized!=0)throw std::runtime_error("Highlight output allocation failed");if(!input.empty())std::memcpy(bytes_mutable(raw,0),input.data(),input.size());Var out=Var::type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,raw);get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw);return out;}catch(...){get_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw);throw;}
}
float scalar(GDExtensionConstVariantPtr input){const auto kind=get_type(input);if(kind!=GDEXTENSION_VARIANT_TYPE_FLOAT&&kind!=GDEXTENSION_VARIANT_TYPE_INT)throw std::runtime_error("Highlight scalar requires a number");double value=0;if(kind==GDEXTENSION_VARIANT_TYPE_FLOAT)to[kind](&value,const_cast<void*>(input));else{int64_t number=0;to[kind](&number,const_cast<void*>(input));value=static_cast<double>(number);}return static_cast<float>(value);}
Var batch(const GDExtensionConstVariantPtr* args){
 Raw shapes(args[0],GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY),poses(args[1],GDEXTENSION_VARIANT_TYPE_ARRAY),colors(args[2],GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY),alphas(args[3],GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY),enabled(args[4],GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
 const int64_t count=poses.size();if(count<0||count>65536||shapes.size()!=count*6||colors.size()!=count||alphas.size()!=count||enabled.size()!=count)throw std::runtime_error("Highlight batch shape/count mismatch");
 if(get_type(args[5])!=GDEXTENSION_VARIANT_TYPE_VECTOR3)throw std::runtime_error("Highlight camera requires Vector3");nwn_highlight::V3 camera;to[GDEXTENSION_VARIANT_TYPE_VECTOR3](&camera,const_cast<void*>(args[5]));
 std::vector<nwn_highlight::Part> parts(static_cast<size_t>(count));
 for(int64_t index=0;index<count;index++){
  auto& part=parts[static_cast<size_t>(index)];const auto* shape=floats_read(shapes.raw,index*6);std::copy_n(shape,6,part.shape.begin());
  const GDExtensionConstVariantPtr pose=array_read(poses.raw,index);if(get_type(pose)!=GDEXTENSION_VARIANT_TYPE_TRANSFORM3D)throw std::runtime_error("Highlight pose requires Transform3D");to[GDEXTENSION_VARIANT_TYPE_TRANSFORM3D](part.pose.data(),const_cast<void*>(pose));
  std::memcpy(part.color.data(),colors_read(colors.raw,index),16);part.alpha=*floats_read(alphas.raw,index);part.enabled=*bytes_read(enabled.raw,index)!=0;
 }
 const auto frame=nwn_highlight::generate(parts,camera,scalar(args[6]),scalar(args[7]));auto out=Var::dictionary();put(out,"version",Var::integer(1));put(out,"positions",packed(frame.positions));put(out,"attributes",packed(frame.attributes));put(out,"available_parts",Var::integer(frame.available));put(out,"unavailable_parts",Var::integer(frame.unavailable));put(out,"vertices",Var::integer(count*18));put(out,"has_bounds",Var::boolean(frame.bounds));
 std::array<float,6> bounds{{frame.minimum.x,frame.minimum.y,frame.minimum.z,frame.maximum.x-frame.minimum.x,frame.maximum.y-frame.minimum.y,frame.maximum.z-frame.minimum.z}};put(out,"bounds",Var::type(GDEXTENSION_VARIANT_TYPE_AABB,bounds.data()));return out;
}
void call_batch(void*,GDExtensionClassInstancePtr,const GDExtensionConstVariantPtr* args,GDExtensionInt count,GDExtensionVariantPtr result,GDExtensionCallError* error){
 error->error=GDEXTENSION_CALL_OK;try{if(count!=8)throw std::runtime_error("Highlight batch requires eight arguments");auto out=batch(args);new_copy(result,out.raw);}catch(const std::exception& failure){auto out=Var::dictionary();put(out,"error",Var::text(failure.what()));new_copy(result,out.raw);}
}
// Fixed POD result per model. Screen limits and near/far depth are
// unrounded. The existing caller still owns the final four halo corners.
enum class FitStatus : uint32_t { unavailable, ready, near_plane };
struct ScreenBounds {
 FitStatus status = FitStatus::unavailable;
 std::array<float, 4> pixels{};
 std::array<float, 2> depth{};
 nwn_highlight::V3 world_position;
 nwn_highlight::V3 world_size;
};
static_assert(sizeof(ScreenBounds) == 52);
static_assert(sizeof(nwn_highlight::V3) == 12);

void expand_axis(float point, float& position, float& size) {
 const float end = std::max(position + size, point);
 position = std::min(position, point);
 size = end - position;
}

ScreenBounds fit_screen_bounds(const Raw& points, GDExtensionObjectPtr camera,
  const std::array<float, 12>& inverse, double near_plane) {
 ScreenBounds bounds;
 const auto count = points.size();
 if (count == 0) return bounds;
 constexpr float infinity = std::numeric_limits<float>::infinity();
 bounds.pixels = {infinity, infinity, -infinity, -infinity};
 bounds.depth = {infinity, -infinity};
 std::memcpy(&bounds.world_position, vectors_read(points.raw, 0), sizeof(nwn_highlight::V3));
 for (int64_t index = 0; index < count; ++index) {
  const auto position = vectors_read(points.raw, index);
  nwn_highlight::V3 point;
  std::memcpy(&point, position, sizeof(point));
  if (!nwn_highlight::finite(point)) return {};
  const float depth = -nwn_highlight::transform(inverse, point).z;
  if (depth <= near_plane) {
   ScreenBounds rejected;
   rejected.status = FitStatus::near_plane;
   return rejected;
  }
  std::array<float, 2> pixel;
  const GDExtensionConstTypePtr project_args[] = {position};
  ptrcall(unproject_position, camera, project_args, pixel.data());
  if (!std::isfinite(pixel[0]) || !std::isfinite(pixel[1])) return {};
  bounds.pixels[0] = std::min(bounds.pixels[0], pixel[0]);
  bounds.pixels[1] = std::min(bounds.pixels[1], pixel[1]);
  bounds.pixels[2] = std::max(bounds.pixels[2], pixel[0]);
  bounds.pixels[3] = std::max(bounds.pixels[3], pixel[1]);
  bounds.depth[0] = std::min(bounds.depth[0], depth);
  bounds.depth[1] = std::max(bounds.depth[1], depth);
  expand_axis(point.x, bounds.world_position.x, bounds.world_size.x);
  expand_axis(point.y, bounds.world_position.y, bounds.world_size.y);
  expand_axis(point.z, bounds.world_position.z, bounds.world_size.z);
 }
 bounds.status = FitStatus::ready;
 return bounds;
}

Var fit_batch(const GDExtensionConstVariantPtr* args) {
 if (std::this_thread::get_id() != scene_thread)
  throw std::runtime_error("Highlight projection requires the scene thread");
 Raw sets(args[0], GDEXTENSION_VARIANT_TYPE_ARRAY);
 if (get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_OBJECT
   || get_type(args[2]) != GDEXTENSION_VARIANT_TYPE_TRANSFORM3D
   || get_type(args[3]) != GDEXTENSION_VARIANT_TYPE_FLOAT)
  throw std::runtime_error("Invalid highlight projection inputs");
 GDExtensionObjectPtr object = nullptr;
 to[GDEXTENSION_VARIANT_TYPE_OBJECT](&object, const_cast<void*>(args[1]));
 const auto camera = object ? cast_object(object, camera_tag) : nullptr;
 if (!camera) throw std::runtime_error("Highlight projection requires a live Camera3D");
 std::array<float, 12> inverse{};
 to[GDEXTENSION_VARIANT_TYPE_TRANSFORM3D](inverse.data(), const_cast<void*>(args[2]));
 double near_plane = 0;
 to[GDEXTENSION_VARIANT_TYPE_FLOAT](&near_plane, const_cast<void*>(args[3]));
 if (!std::isfinite(near_plane) || !std::all_of(inverse.begin(), inverse.end(), [](float value) { return std::isfinite(value); }))
  throw std::runtime_error("Nonfinite highlight projection inputs");
 const int64_t count = sets.size();
 std::vector<uint8_t> results;
 if (count < 0 || static_cast<uint64_t>(count) > results.max_size() / sizeof(ScreenBounds))
  throw std::runtime_error("Highlight projection batch size overflow");
 results.resize(static_cast<size_t>(count) * sizeof(ScreenBounds));
 for (int64_t index = 0; index < count; ++index) {
  const Raw points(array_read(sets.raw, index), GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY);
  const auto bounds = fit_screen_bounds(points, camera, inverse, near_plane);
  std::memcpy(results.data() + static_cast<size_t>(index) * sizeof(bounds), &bounds, sizeof(bounds));
 }
 auto out = Var::dictionary();
 put(out, "version", Var::integer(1));
 put(out, "bounds", packed(results));
 return out;
}

void call_fit_batch(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
  GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 try {
  if (count != 4) throw std::runtime_error("Highlight projection requires four arguments");
  auto out = fit_batch(args);
  new_copy(result, out.raw);
 } catch (const std::exception& failure) {
  auto out = Var::dictionary();
  put(out, "error", Var::text(failure.what()));
  new_copy(result, out.raw);
 }
}

using Transform = std::array<float, 12>;

GDExtensionConstVariantPtr field(const Raw& row, int64_t index, GDExtensionVariantType type) {
 if (index >= row.size()) throw std::runtime_error("Incomplete highlight snapshot");
 const auto value = array_read(row.raw, index);
 if (get_type(value) != type) throw std::runtime_error("Invalid highlight snapshot field");
 return value;
}

bool input_bool(GDExtensionConstVariantPtr value, bool expected) {
 if (get_type(value) != GDEXTENSION_VARIANT_TYPE_BOOL) return false;
 GDExtensionBool result = 0;
 to[GDEXTENSION_VARIANT_TYPE_BOOL](&result, const_cast<void*>(value));
 return bool(result) == expected;
}

bool same_value(GDExtensionConstVariantPtr left, GDExtensionConstVariantPtr right) {
 const GDExtensionConstTypePtr args[] = {left, right};
 GDExtensionBool same = 0;
 same_variant(&same, args, 2);
 return same != 0;
}

Var read_meta(GDExtensionObjectPtr object, const Name& name, const Var& absent) {
 const GDExtensionConstTypePtr args[] = {name.raw, absent.raw};
 Var result;
 ptrcall(get_meta, object, args, result.raw);
 return result;
}

Var read_key(GDExtensionConstVariantPtr dictionary, const Var& key) {
 Var result;
 destroy(result.raw);
 GDExtensionBool valid = 0;
 get_keyed(dictionary, key.raw, result.raw, &valid);
 return result;
}

bool equal_bounds(GDExtensionConstVariantPtr left, GDExtensionConstVariantPtr right) {
 if (get_type(left) != GDEXTENSION_VARIANT_TYPE_DICTIONARY) return false;
 Var equal;
 destroy(equal.raw);
 GDExtensionBool valid = 0;
 evaluate(GDEXTENSION_VARIANT_OP_EQUAL, left, right, equal.raw, &valid);
 return valid && input_bool(equal.raw, true);
}

struct PoseChange { int64_t part; Transform transform; };

struct PoseKeys {
 Name subtree{"native_highlight_subtree_enabled"};
 Name source{"native_mesh_source"};
 Var absent=Var::dictionary();
 Var available=Var::text("native_bounds_available");
 Var valid=Var::text("native_bounds_valid");
 Var bounds=Var::text("native_bounds");
};

bool row_pose(const Raw& row, const std::vector<GDExtensionObjectPtr>& nodes, const PoseKeys& keys,
  Transform& current, Transform& previous) {
 int64_t node_index = -1;
 to[GDEXTENSION_VARIANT_TYPE_INT](&node_index, const_cast<void*>(field(row, 0, GDEXTENSION_VARIANT_TYPE_INT)));
 const auto expected_source = field(row, 1, GDEXTENSION_VARIANT_TYPE_DICTIONARY);
 const auto expected_bounds = field(row, 2, GDEXTENSION_VARIANT_TYPE_DICTIONARY);
 to[GDEXTENSION_VARIANT_TYPE_TRANSFORM3D](previous.data(),
  const_cast<void*>(field(row, 3, GDEXTENSION_VARIANT_TYPE_TRANSFORM3D)));
 if (node_index < 0 || static_cast<uint64_t>(node_index) >= nodes.size())
  throw std::runtime_error("Highlight part outside retained topology");
 const auto node = cast_object(nodes[static_cast<size_t>(node_index)], node3d_tag);
 if (!node) return false;
 GDExtensionBool queued = 0, inside = 0;
 ptrcall(is_queued, node, nullptr, &queued);
 ptrcall(is_inside_tree, node, nullptr, &inside);
 if (queued || !inside) return false;
 const Var source = read_meta(node, keys.source, keys.absent);
 if (!same_value(source.raw, expected_source) ||
   !input_bool(read_key(source.raw, keys.available).raw, true) ||
   !input_bool(read_key(source.raw, keys.valid).raw, true) ||
   !equal_bounds(read_key(source.raw, keys.bounds).raw, expected_bounds))
  return false;
 ptrcall(get_transform, node, nullptr, current.data());
 return std::all_of(current.begin(), current.end(), [](float value) { return std::isfinite(value); });
}

bool check_model_pose(const Raw& model, const PoseKeys& keys,
  std::vector<GDExtensionObjectPtr>& nodes, std::vector<PoseChange>& changes) {
 const Raw topology(field(model, 0, GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY), GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY);
 const Raw parts(field(model, 1, GDEXTENSION_VARIANT_TYPE_ARRAY), GDEXTENSION_VARIANT_TYPE_ARRAY);
 const int64_t node_words = topology.size();
 if (node_words % 3 != 0) throw std::runtime_error("Invalid highlight topology stride");
 nodes.clear();
 nodes.reserve(static_cast<size_t>(node_words / 3));
 for (int64_t at = 0; at < node_words; at += 3) {
  const auto object = instance_from_id(static_cast<uint64_t>(*integers_read(topology.raw, at)));
  const auto node = object ? cast_object(object, node_tag) : nullptr;
  if (!node) return false;
  GDExtensionObjectPtr parent = nullptr;
  ptrcall(get_parent, node, nullptr, &parent);
  const uint64_t expected_parent = static_cast<uint64_t>(*integers_read(topology.raw, at + 1));
  if ((parent ? object_id(parent) : 0) != expected_parent) return false;
  const auto flag = *integers_read(topology.raw, at + 2);
  const auto actual = read_meta(node, keys.subtree, keys.absent);
  if (flag == 0 ? !same_value(actual.raw, keys.absent.raw) :
   ((flag != 1 && flag != 2) || !input_bool(actual.raw, flag == 2)))
   return false;
  nodes.push_back(node);
 }
 changes.clear();
 const int64_t count = parts.size();
 for (int64_t at = 0; at < count; ++at) {
  const Raw row(field(parts, at, GDEXTENSION_VARIANT_TYPE_ARRAY), GDEXTENSION_VARIANT_TYPE_ARRAY);
  Transform current{}, previous{};
  if (!row_pose(row, nodes, keys, current, previous)) return false;
  if (current != previous) changes.push_back({at, current});
 }
 return true;
}

class ResultArray {
 alignas(8) uint8_t raw_[8];
public:
 ResultArray() { get_constructor(GDEXTENSION_VARIANT_TYPE_ARRAY, 0)(raw_, nullptr); }
 ~ResultArray() { get_destructor(GDEXTENSION_VARIANT_TYPE_ARRAY)(raw_); }
 ResultArray(const ResultArray&) = delete;
 void append(const Var& value) {
  const GDExtensionConstTypePtr args[] = {value.raw};
  array_append(raw_, args, nullptr, 1);
 }
 Var value() const { return Var::type(GDEXTENSION_VARIANT_TYPE_ARRAY, raw_); }
};

Var pose_batch(const GDExtensionConstVariantPtr* args) {
 if (std::this_thread::get_id() != scene_thread)
  throw std::runtime_error("Highlight pose inspection requires the scene thread");
 const Raw models(args[0], GDEXTENSION_VARIANT_TYPE_ARRAY);
 const int64_t count = models.size();
 std::vector<uint8_t> states(static_cast<size_t>(count), 0);
 std::vector<GDExtensionObjectPtr> nodes;
 std::vector<PoseChange> changes;
 const PoseKeys keys;
 ResultArray affected;
 for (int64_t index = 0; index < count; ++index) {
  const Raw model(field(models, index, GDEXTENSION_VARIANT_TYPE_ARRAY), GDEXTENSION_VARIANT_TYPE_ARRAY);
  if (!check_model_pose(model, keys, nodes, changes)) continue;
  states[static_cast<size_t>(index)] = changes.empty() ? 1 : 2;
  for (const auto& change : changes) {
   ResultArray value;
   value.append(Var::integer(index));
   value.append(Var::integer(change.part));
   value.append(Var::type(GDEXTENSION_VARIANT_TYPE_TRANSFORM3D, change.transform.data()));
   affected.append(value.value());
  }
 }
 auto out = Var::dictionary();
 put(out, "version", Var::integer(1));
 put(out, "states", packed(states));
 put(out, "changed", affected.value());
 return out;
}

void call_pose_batch(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
  GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 try {
  if (count != 1) throw std::runtime_error("Highlight pose inspection requires one batch");
  const auto out = pose_batch(args);
  new_copy(result, out.raw);
 } catch (const std::exception& failure) {
  auto out = Var::dictionary();
  put(out, "error", Var::text(failure.what()));
  new_copy(result, out.raw);
 }
}

bool bind_pose_batch() {
 const Name node("Node"), node3d("Node3D"), object("Object"), parent("get_parent"), meta("get_meta");
 const Name queued("is_queued_for_deletion"), inside("is_inside_tree"), transform("get_global_transform");
 const Name compare("is_same"), append("append"), ancestor("is_ancestor_of");
 get_parent = class_method(node.raw, parent.raw, 3160264692);
 is_ancestor_of = class_method(node.raw, ancestor.raw, 3093956946);
 get_meta = class_method(object.raw, meta.raw, 3990617847);
 is_queued = class_method(object.raw, queued.raw, 36873697);
 is_inside_tree = class_method(node.raw, inside.raw, 36873697);
 get_transform = class_method(node3d.raw, transform.raw, 3229777777);
 node_tag = class_tag(node.raw);
 node3d_tag = class_tag(node3d.raw);
 same_variant = get_utility(compare.raw, 1409423524);
 array_append = get_method(GDEXTENSION_VARIANT_TYPE_ARRAY, append.raw, 3316032543);
 return get_parent && get_meta && is_queued && is_inside_tree && get_transform &&
  node_tag && node3d_tag && same_variant && array_append;
}

#include "scene_stream.hpp"
#include "popup_layout.hpp"
#include "actor_material_copy.hpp"

void free_instance(void*,GDExtensionClassInstancePtr){}
void initialize(void*,GDExtensionInitializationLevel level){
 if(level!=GDEXTENSION_INITIALIZATION_SCENE)return;Name name("NwnHighlightGeometry"),base("RefCounted"),method("build"),empty("");alignas(8)uint8_t hint[8];string_new(hint,"");GDExtensionClassCreationInfo6 info{};info.is_abstract=true;info.is_exposed=true;info.is_runtime=true;info.free_instance_func=free_instance;register_class(library,name.raw,base.raw,&info);
 const auto property=[&](GDExtensionVariantType kind,Name& n){GDExtensionPropertyInfo p{};p.type=kind;p.name=n.raw;p.class_name=empty.raw;p.hint_string=hint;p.usage=6;return p;};
 Name shapes("shapes"),poses("poses"),colors("colors"),alphas("alphas"),enabled("enabled"),camera("camera"),pulse("pulse"),intensity("intensity");auto ret=property(GDEXTENSION_VARIANT_TYPE_DICTIONARY,empty);
 GDExtensionPropertyInfo args[]={property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,shapes),property(GDEXTENSION_VARIANT_TYPE_ARRAY,poses),property(GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY,colors),property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,alphas),property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,enabled),property(GDEXTENSION_VARIANT_TYPE_VECTOR3,camera),property(GDEXTENSION_VARIANT_TYPE_FLOAT,pulse),property(GDEXTENSION_VARIANT_TYPE_FLOAT,intensity)};GDExtensionClassMethodArgumentMetadata metadata[8]{};GDExtensionClassMethodInfo m{};m.name=method.raw;m.call_func=call_batch;m.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL|GDEXTENSION_METHOD_FLAG_STATIC;m.has_return_value=true;m.return_value_info=&ret;m.argument_count=8;m.arguments_info=args;m.arguments_metadata=metadata;register_method(library,name.raw,&m);
 register_popup_layout(name, property);
 scene_thread = std::this_thread::get_id();
 nwn_actor_material_copy::register_method_if_available(name, property, scene_api);
 Name camera_class("Camera3D"), unproject_name("unproject_position");
 camera_tag = class_tag(camera_class.raw);
 unproject_position = class_method(camera_class.raw, unproject_name.raw, 3758901831);
 if (camera_tag && unproject_position) {
  Name fit_method("fit_screen_bounds"), points("points"), view("view"), inverse("inverse"), near_plane("near_plane");
  auto view_property = property(GDEXTENSION_VARIANT_TYPE_OBJECT, view);
  view_property.class_name = camera_class.raw;
  GDExtensionPropertyInfo fit_args[] = {
   property(GDEXTENSION_VARIANT_TYPE_ARRAY, points), view_property,
   property(GDEXTENSION_VARIANT_TYPE_TRANSFORM3D, inverse), property(GDEXTENSION_VARIANT_TYPE_FLOAT, near_plane)
  };
  GDExtensionClassMethodArgumentMetadata fit_metadata[4]{};
  m.name = fit_method.raw;
  m.call_func = call_fit_batch;
  m.argument_count = 4;
  m.arguments_info = fit_args;
  m.arguments_metadata = fit_metadata;
  register_method(library, name.raw, &m);
 }
 if (bind_pose_batch()) {
  register_stream(property);
  Name poses_method("check_model_poses"), models("models");
  auto argument = property(GDEXTENSION_VARIANT_TYPE_ARRAY, models);
  GDExtensionClassMethodArgumentMetadata argument_metadata{};
  m.name = poses_method.raw;
  m.call_func = call_pose_batch;
  m.argument_count = 1;
  m.arguments_info = &argument;
  m.arguments_metadata = &argument_metadata;
  register_method(library, name.raw, &m);
 }
 get_destructor(GDEXTENSION_VARIANT_TYPE_STRING)(hint);
}
void deinitialize(void*,GDExtensionInitializationLevel level){if(level==GDEXTENSION_INITIALIZATION_SCENE){unregister_stream();Name name("NwnHighlightGeometry");unregister_class(library,name.raw);}}
}
extern "C" __declspec(dllexport) GDExtensionBool nwn_highlight_geometry_init(GDExtensionInterfaceGetProcAddress api,GDExtensionClassLibraryPtr lib,GDExtensionInitialization* init){
 library=lib;
 scene_api=api;
#define LOAD(var,type,name) var=reinterpret_cast<type>(api(name));if(!var)return false
 LOAD(new_nil,GDExtensionInterfaceVariantNewNil,"variant_new_nil");LOAD(new_copy,GDExtensionInterfaceVariantNewCopy,"variant_new_copy");LOAD(destroy,GDExtensionInterfaceVariantDestroy,"variant_destroy");LOAD(get_type,GDExtensionInterfaceVariantGetType,"variant_get_type");LOAD(set_keyed,GDExtensionInterfaceVariantSetKeyed,"variant_set_keyed");LOAD(construct,GDExtensionInterfaceVariantConstruct,"variant_construct");LOAD(get_from,GDExtensionInterfaceGetVariantFromTypeConstructor,"get_variant_from_type_constructor");LOAD(get_to,GDExtensionInterfaceGetVariantToTypeConstructor,"get_variant_to_type_constructor");LOAD(get_constructor,GDExtensionInterfaceVariantGetPtrConstructor,"variant_get_ptr_constructor");LOAD(get_destructor,GDExtensionInterfaceVariantGetPtrDestructor,"variant_get_ptr_destructor");LOAD(get_method,GDExtensionInterfaceVariantGetPtrBuiltinMethod,"variant_get_ptr_builtin_method");LOAD(name_new,GDExtensionInterfaceStringNameNewWithUtf8Chars,"string_name_new_with_utf8_chars");LOAD(string_new,GDExtensionInterfaceStringNewWithUtf8Chars,"string_new_with_utf8_chars");LOAD(register_class,GDExtensionInterfaceClassdbRegisterExtensionClass6,"classdb_register_extension_class6");LOAD(register_method,GDExtensionInterfaceClassdbRegisterExtensionClassMethod,"classdb_register_extension_class_method");LOAD(unregister_class,GDExtensionInterfaceClassdbUnregisterExtensionClass,"classdb_unregister_extension_class");LOAD(bytes_mutable,GDExtensionInterfacePackedByteArrayOperatorIndex,"packed_byte_array_operator_index");LOAD(bytes_read,GDExtensionInterfacePackedByteArrayOperatorIndexConst,"packed_byte_array_operator_index_const");LOAD(floats_read,GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst,"packed_float32_array_operator_index_const");LOAD(colors_read,GDExtensionInterfacePackedColorArrayOperatorIndexConst,"packed_color_array_operator_index_const");LOAD(array_read,GDExtensionInterfaceArrayOperatorIndexConst,"array_operator_index_const");
 LOAD(vectors_read,GDExtensionInterfacePackedVector3ArrayOperatorIndexConst,"packed_vector3_array_operator_index_const");
 LOAD(class_method,GDExtensionInterfaceClassdbGetMethodBind,"classdb_get_method_bind");
 LOAD(class_tag,GDExtensionInterfaceClassdbGetClassTag,"classdb_get_class_tag");
 LOAD(cast_object,GDExtensionInterfaceObjectCastTo,"object_cast_to");
 LOAD(ptrcall,GDExtensionInterfaceObjectMethodBindPtrcall,"object_method_bind_ptrcall");
 LOAD(instance_from_id,GDExtensionInterfaceObjectGetInstanceFromId,"object_get_instance_from_id");
 LOAD(object_id,GDExtensionInterfaceObjectGetInstanceId,"object_get_instance_id");
 LOAD(integers_read,GDExtensionInterfacePackedInt64ArrayOperatorIndexConst,"packed_int64_array_operator_index_const");
 LOAD(get_keyed,GDExtensionInterfaceVariantGetKeyed,"variant_get_keyed");
 LOAD(evaluate,GDExtensionInterfaceVariantEvaluate,"variant_evaluate");
 LOAD(get_utility,GDExtensionInterfaceVariantGetPtrUtilityFunction,"variant_get_ptr_utility_function");
 LOAD(construct_object,GDExtensionInterfaceClassdbConstructObject3,"classdb_construct_object3");
 LOAD(set_instance,GDExtensionInterfaceObjectSetInstance,"object_set_instance");
 LOAD(global_singleton,GDExtensionInterfaceGlobalGetSingleton,"global_get_singleton");
#undef LOAD
 for(const auto kind:{GDEXTENSION_VARIANT_TYPE_BOOL,GDEXTENSION_VARIANT_TYPE_INT,GDEXTENSION_VARIANT_TYPE_FLOAT,GDEXTENSION_VARIANT_TYPE_STRING,GDEXTENSION_VARIANT_TYPE_VECTOR3,GDEXTENSION_VARIANT_TYPE_AABB,GDEXTENSION_VARIANT_TYPE_TRANSFORM3D,GDEXTENSION_VARIANT_TYPE_DICTIONARY,GDEXTENSION_VARIANT_TYPE_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY,GDEXTENSION_VARIANT_TYPE_OBJECT,GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY,GDEXTENSION_VARIANT_TYPE_RID}){from[kind]=get_from(kind);to[kind]=get_to(kind);if(!from[kind]||!to[kind])return false;}
 Name size("size"),resize("resize");for(const auto kind:{GDEXTENSION_VARIANT_TYPE_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_COLOR_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY,GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY}){lengths[kind]=get_method(kind,size.raw,3173160232);if(!lengths[kind])return false;}byte_resize=get_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,resize.raw,848867239);if(!byte_resize)return false;
 init->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE;init->initialize=initialize;init->deinitialize=deinitialize;init->userdata=nullptr;return true;
}
