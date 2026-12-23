// Gob::GetMinimumSphere 14008ee60. Bind only model data and generational
// Node IDs. Every fifth admitted pose still reads the live physical Parts.
namespace rig_bounds {
static_assert(sizeof(V3) == 12 && sizeof(Q4) == 16);

V3 native(const V3& p) { return {p[0], -p[2], p[1]}; }
bool sentinel(const Q4& q) { return q[1] == 0 && q[2] == 0 && q[3] == 0; }

struct Rotation {
 const V3 x, y, z;
 const bool identity;
 explicit Rotation(const Q4& q)
     : x(axis_x(q)), y(axis_y(q)), z(axis_z(q)), identity(q[0] == 1 || sentinel(q)) {}
 V3 operator()(const V3& v) const {
  if (identity || v == V3{}) return v;
  V3 out;
  for (size_t i = 0; i != 3; ++i)
   out[i] = (x[i]*v[0] + y[i]*v[1]) + z[i]*v[2];
  return out;
 }
};

template<class T> bool finite(const T& value) {
 return std::all_of(value.begin(), value.end(), [](float component) { return std::isfinite(component); });
}
template<class T> T unpack(const void* arg, GDExtensionVariantType type) {
 T out{};
 to[type](out.data(), const_cast<void*>(arg));
 return out;
}

struct Sphere {
 V3 center{};
 float radius = 0.0f;
};
// The pinned, single-precision Transform3D ABI stores Basis rows followed
// by the local origin. Compare exact float payloads, including signed zeros.
struct LocalPose {
 std::array<float,9> basis{};
 V3 origin{};
};
static_assert(sizeof(LocalPose)==48 && sizeof(Sphere)==16);
struct Part {
 uint64_t id{};
 uint32_t first{}, count{}, parent{};
 bool children_changed=false;
 Sphere mesh{{},-1.0f};
 // Subtree sphere already in its parent's space in the reverse pass.
 Sphere posed;
 Sphere local;
 LocalPose previous;
 Q4 rotation{};
};

// Part 14008ef40 starts at the incoming child, whereas TriMesh 14008f250
// starts at the accumulated sphere. Equal containment selects the end.
Sphere merge(const Sphere& start, const Sphere& end) {
 const auto d = subtract(end.center, start.center);
 const float squared = (d[0]*d[0] + d[1]*d[1]) + d[2]*d[2];
 const float distance = std::sqrt(squared);
 const float r0 = start.radius, r1 = end.radius;
 if (distance == 0 || distance + std::min(r0,r1) <= std::max(r0,r1))
  return r0 > r1 ? start : end;
 const float left = r0/distance, right = r1/distance;
 const float t = ((1.0f-left)+right)*0.5f;
 Sphere out;
 for (size_t axis = 0; axis != 3; ++axis)
  out.center[axis] = d[axis]*t + start.center[axis];
 out.radius = ((right+1.0f)-t)*distance;
 return out;
}

GDExtensionMethodBindPtr position_getter{}, transform_getter{}, scale_getter{}, is_ancestor{};
struct Owner {
 std::vector<Part> parts;
 std::vector<uint32_t> children;

 bool character = false, complete = false;
 bool configure(Var definitions, Var refs, bool is_character) {
  if (!parts.empty() || definitions.type()!=GDEXTENSION_VARIANT_TYPE_ARRAY ||
      refs.type()!=GDEXTENSION_VARIANT_TYPE_ARRAY) return false;
  const auto count = size(definitions);
  if (count < 1 || count > 1000000 || size(refs) != count) return false;
  std::vector<Part> records(static_cast<size_t>(count));
  std::vector<uint8_t> seen(records.size());
  std::vector<uint32_t> edges;
  edges.reserve(records.size()-1);
  for (int64_t k = 0; k < count; ++k) {
   auto& record = records[static_cast<size_t>(k)];
   auto weak = at(refs,k);
   if (weak.type()!=GDEXTENSION_VARIANT_TYPE_OBJECT) return false;
   auto target = method(weak,"get_ref",{});
   if (target.type()!=GDEXTENSION_VARIANT_TYPE_OBJECT) return false;
   record.id = model_pose_storage::object_id(target);
   model_pose_storage::node(record.id);
   auto definition = at(definitions,k);
   auto list = get(definition,"children");
   if (list.type()!=GDEXTENSION_VARIANT_TYPE_ARRAY) return false;
   const auto length = size(list);
   if (length < 0 || length >= count) return false;
   record.first = static_cast<uint32_t>(edges.size());
   record.count = static_cast<uint32_t>(length);
   for (int64_t j = 0; j < length; ++j) {
    const auto child = at(list,j).integer();
    if (child<=k || child>=count || seen[static_cast<size_t>(child)]) return false;
    seen[static_cast<size_t>(child)] = 1;
    records[static_cast<size_t>(child)].parent = static_cast<uint32_t>(k);
    edges.push_back(static_cast<uint32_t>(child));
   }
   auto mesh = get(definition,"mesh");
   if (mesh.type()!=GDEXTENSION_VARIANT_TYPE_DICTIONARY) return false;
   if (size(mesh)==0) continue;
   const auto center = get(mesh,"center");
   if (center.type()!=GDEXTENSION_VARIANT_TYPE_VECTOR3) return false;
   record.mesh.center = unpack<V3>(center.data,GDEXTENSION_VARIANT_TYPE_VECTOR3);
   record.mesh.radius = f(mesh,"radius");
   if (!finite(record.mesh.center) || !std::isfinite(record.mesh.radius) ||
       record.mesh.radius<0) return false;
  }
  if (edges.size()+1 != records.size()) return false;
  character = is_character;
  parts = std::move(records);
  children = std::move(edges);
  return true;
 }
 Sphere evaluate(GDExtensionObjectPtr actor) {
  constexpr Sphere invalid{{},-1.0f};
  if (parts.empty() || !actor || !cast_object(actor,node_tag)) return invalid;
  // A rejected visit may already have refreshed several children. Until
  // the entire tree succeeds, the next visit must rebuild all local shapes.
  const bool warm = complete;
  complete = false;
  // Reverse topological traversal replaces recursion, not child order.
  for (size_t k = parts.size(); k-- != 0;) {
   auto& part = parts[k];
   auto node = instance_from_id(part.id);
   if (!node) return invalid;
   const GDExtensionConstTypePtr args[]{&node};
   GDExtensionBool live = 0;
   ptrcall(is_ancestor,actor,args,&live);
   if (!live) return invalid;
   V3 scale{};
   ptrcall(scale_getter,node,nullptr,scale.data());
   if (scale!=V3{1,1,1}) {
    // Godot re-extracts scale from a rotated Basis. Match
    // Vector3.ONE.is_equal_approx for character poses only.
    if (!character) return invalid;
    for (float component: scale) if (!(std::abs(component-1.0f)<0.00001f)) return invalid;
   }
   // A local shape depends only on the immutable mesh and the ordered
   // child spheres. The Part's own pose still comes from the live Node3D.
   const bool rebuild = !warm || part.children_changed;
   const bool had_rotation = warm && part.local.center != V3{};
   part.children_changed = false;
   if (rebuild) {
    Sphere local;
    for (uint32_t j=0; j<part.count; ++j)
     local = merge(parts[children[part.first+j]].posed, local);
    if (part.mesh.radius >= 0) local = merge(local,part.mesh);
    part.local = local;
   }
   Sphere merged = part.local;
   V3 position;
   // Node3D::get_quaternion is get_transform().basis.get_rotation_quaternion().
   // Use the same engine conversion on a changed Basis. Reading the local
   // transform also captures procedural/manual edits outside body playback.
   if (k != 0 && merged.center != V3{}) {
    alignas(8) LocalPose pose;
    ptrcall(transform_getter,node,nullptr,&pose);
    const bool same_basis = had_rotation &&
        std::memcmp(pose.basis.data(),part.previous.basis.data(),sizeof(pose.basis))==0;
    if (same_basis && !rebuild &&
        std::memcmp(pose.origin.data(),part.previous.origin.data(),sizeof(V3))==0) continue;
    if (!same_basis) {
     alignas(8) Q4 q{};
     basis_quaternion(pose.basis.data(),nullptr,q.data(),0);
     if (!finite(q)) return invalid;
     part.rotation = {q[3],q[0],-q[2],q[1]};
    }
    part.previous = pose;
    position = pose.origin;
    merged.center = Rotation(part.rotation)(merged.center);
   } else {
    // Root orientation is applied by the world query, outside this cache.
    ptrcall(position_getter,node,nullptr,position.data());
    if (!rebuild && std::memcmp(position.data(),part.previous.origin.data(),sizeof(V3))==0) continue;
    part.previous.origin = position;
   }
   if (!finite(position)) return invalid;
   const auto translation = native(position);
   for (size_t axis=0; axis!=3; ++axis) merged.center[axis] += translation[axis];
   if (!finite(merged.center) || !std::isfinite(merged.radius)) return invalid;
   if (k && (!warm || std::memcmp(&part.posed,&merged,sizeof(Sphere))!=0))
    parts[part.parent].children_changed = true;
   part.posed = merged;
  }
  complete = true;
  return parts.front().posed;
 }
};

GDExtensionObjectPtr create(void*, GDExtensionBool notify) {
 Name base("RefCounted"), name("NwnRigBounds");
 auto object = construct_object(base.data);
 set_instance(object, name.data, new Owner());
 if (notify) {
  Var value;
  destroy(value.data);
  from[GDEXTENSION_VARIANT_TYPE_OBJECT](value.data, &object);
  method(value, "notification", {Var::integer(0)});
 }
 return object;
}

void release(void*, GDExtensionClassInstancePtr instance) { delete static_cast<Owner*>(instance); }

template<bool setup>
void call(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
          GDExtensionInt argc, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 constexpr int expected = setup ? 3 : 1;
 error->error = GDEXTENSION_CALL_OK;
 if (argc != expected) {
  error->error = argc < expected ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected = expected;
  new_nil(result);
  return;
 }
 auto& owner = *static_cast<Owner*>(instance);
 if constexpr (setup) {
  bool ok = false;
  try { ok = owner.configure(Var(args[0]),Var(args[1]),Var(args[2]).boolean()); }
  catch (const std::exception&) { ok = false; }
  new_copy(result,Var::boolean(ok).data);
 } else {
  GDExtensionObjectPtr actor = nullptr;
  if (get_type(args[0]) == GDEXTENSION_VARIANT_TYPE_OBJECT)
   to[GDEXTENSION_VARIANT_TYPE_OBJECT](&actor,const_cast<void*>(args[0]));
  const auto sphere = owner.evaluate(actor);
  std::array<float,4> value{sphere.center[0],sphere.center[1],sphere.center[2],sphere.radius};
  from[GDEXTENSION_VARIANT_TYPE_VECTOR4](result,value.data());
 }
}
bool registered = false;
template<class Property>
void register_owner(const Property& property) {
 Name node("Node"), node3d("Node3D"), ancestor("is_ancestor_of"), pos("get_position"),
     transform("get_transform"), scale("get_scale");
 is_ancestor = class_method(node.data,ancestor.data,3093956946);
 position_getter = class_method(node3d.data,pos.data,3360562783);
 transform_getter = class_method(node3d.data,transform.data,3229777777);
 scale_getter = class_method(node3d.data,scale.data,3360562783);
 if (!is_ancestor || !position_getter || !transform_getter || !basis_quaternion || !scale_getter) return;
 Name name("NwnRigBounds"), base("RefCounted"), empty("");
 GDExtensionClassCreationInfo6 info{};
 info.is_exposed = true;
 info.is_runtime = true;
 info.create_instance_func = create;
 info.free_instance_func = release;
 register_class(library, name.data, base.data, &info);
 auto bind = [&](const char* key, GDExtensionClassMethodCall cb, GDExtensionVariantType result,
                 std::initializer_list<GDExtensionPropertyInfo> args) {
  Name label(key);
  auto ret = property(result, empty);
  GDExtensionClassMethodArgumentMetadata metadata[5]{};
  GDExtensionPropertyInfo inputs[5]{};
  std::copy(args.begin(), args.end(), inputs);
  GDExtensionClassMethodInfo fn{};
  fn.name = label.data;
  fn.call_func = cb;
  fn.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL;
  fn.has_return_value = true;
  fn.return_value_info = &ret;
  fn.argument_count = static_cast<uint32_t>(args.size());
  fn.arguments_info = inputs;
  fn.arguments_metadata = metadata;
  register_method(library, name.data, &fn);
 };
 Name defs("definitions"), refs("refs"), actor("actor"), character("character");
 bind("configure",call<true>,GDEXTENSION_VARIANT_TYPE_BOOL,
      {property(GDEXTENSION_VARIANT_TYPE_ARRAY,defs),property(GDEXTENSION_VARIANT_TYPE_ARRAY,refs),
       property(GDEXTENSION_VARIANT_TYPE_BOOL,character)});
 bind("evaluate",call<false>,GDEXTENSION_VARIANT_TYPE_VECTOR4,{property(GDEXTENSION_VARIANT_TYPE_OBJECT,actor)});
 registered = true;
}
void unregister_owner() {
 if (!registered) return;
 Name name("NwnRigBounds");
 unregister_class(library,name.data);
 registered = false;
}
} // namespace rig_bounds
