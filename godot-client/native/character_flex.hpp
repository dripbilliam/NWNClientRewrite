// Character-owned flexible geometry. PartDanglyMesh::Animate @ 14004ef50.
// A solver is owned by one mesh group. It never retains a scene or mesh pointer.
namespace character_flex {
constexpr size_t max_points = 3072;
constexpr size_t max_draw = 6144;
static_assert(sizeof(V3) == 12 && sizeof(Q4) == 16);

V3 native(const V3& p) { return {p[0], -p[2], p[1]}; }
V3 external(const V3& p) { return {p[0], p[2], -p[1]}; }
Q4 inverse(const Q4& q) { return {-q[0], q[1], q[2], q[3]}; }
bool sentinel(const Q4& q) { return q[1] == 0 && q[2] == 0 && q[3] == 0; }
V3 difference(const V3& a, const V3& b) { return {a[0]-b[0], a[1]-b[1], a[2]-b[2]}; }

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

struct Point {
 V3 rest;
 float weight, margin, cap;
};

struct Owner {
 std::vector<Point> points;
 std::vector<V3> current, velocity;
 V3 previous{};
 Q4 rotation{1, 0, 0, 0};
 float displacement = 0, tightness = 0, period = 0;

 bool configure(Var positions, Var weights, float limit, float spring, float damping) {
  if (!points.empty() || positions.type() != GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY ||
      weights.type() != GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY ||
      !std::isfinite(limit) || !std::isfinite(spring) || !std::isfinite(damping) ||
      limit < 0 || spring < 0 || damping < 0) return false;
  const auto count = size(positions);
  if (count < 1 || count > static_cast<int64_t>(max_points) || size(weights) != count) return false;
  const auto vertex_data = method(positions, "to_byte_array", {});
  const auto weight_data = method(weights, "to_byte_array", {});
  const raster_conversion::Bytes vertices(vertex_data.data), constraints(weight_data.data);
  const auto n = static_cast<size_t>(count);
  if (vertices.size() != sizeof(V3)*n || constraints.size() != sizeof(float)*n) return false;
  std::vector<Point> authored(n);
  std::vector<V3> initial(n), speeds(n, V3{});
  for (size_t i = 0; i != n; ++i) {
   V3 p;
   float weight;
   std::memcpy(p.data(), vertices.data() + sizeof(V3)*i, sizeof(V3));
   std::memcpy(&weight, constraints.data() + sizeof(float)*i, sizeof(float));
   if (!finite(p) || !(weight >= 0 && weight <= 255)) return false;
   const float margin = 1.0f - weight / 255.0f;
   initial[i] = native(p);
   authored[i] = {initial[i], weight, margin, margin*limit};
  }
  points.swap(authored);
  current.swap(initial);
  velocity.swap(speeds);
  displacement = limit;
  tightness = spring;
  period = damping;
  return true;
 }

 // The original uses the prior world rotation's XYZ as its initial-state
 // sentinel. A teleport restores positions only, not accumulated velocity.
 void advance(const V3& p, const Q4& q, const V3& wind, float delta) {
  const float dt = std::clamp(delta, 0.0125f, 0.035f);
  const auto d = difference(p, previous);
  if (std::sqrt((d[0]*d[0] + d[1]*d[1]) + d[2]*d[2]) > 1.0f) {
   for (size_t i = 0; i < points.size(); ++i) current[i] = points[i].rest;
  } else {
   if (sentinel(rotation)) {
    previous = p;
    rotation = q;
   }
   const auto inv = inverse(q);
   const Rotation move(multiply(inv, rotation));
   const auto shift = Rotation(inverse(rotation))(difference(previous, p));
   auto gust = Rotation(inv)(wind);
   for (float& value : gust) value = (value * 20.0f) * displacement;
   const float gain = (tightness * 0.5f) * dt;
   for (size_t i = 0; i < points.size(); ++i) {
    const auto& point = points[i];
    if (point.weight <= 0) continue;
    auto& pos = current[i];
    auto& speed = velocity[i];
    pos = move({pos[0] + shift[0], pos[1] + shift[1], pos[2] + shift[2]});
    speed = move(speed);
    bool runaway = false;
    for (size_t axis = 0; axis < 3; ++axis) {
     const float base = point.rest[axis];
     const float pull = ((base - pos[axis]) * point.weight) * gain;
     const float drag = ((speed[axis] * 1.5f) * period) * dt;
     speed[axis] += pull - drag;
     const float next = (pos[axis] + speed[axis] * dt) + gust[axis] * point.margin;
     const float offset = next - base;
     if (std::abs(offset) > 1.0e10f) runaway = true;
     if (offset > point.cap) pos[axis] = base + point.cap;
     else if (offset < -point.cap) pos[axis] = base - point.cap;
     else pos[axis] = std::isnan(offset) ? base : next;
    }
    if (runaway) pos = point.rest;
   }
  }
  previous = p;
  rotation = q;
 }

 Var output(const std::vector<V3>& source) const {
  WritableBytes bytes(source.size() * sizeof(V3));
  for (size_t i = 0; i < source.size(); ++i) {
   const auto value = external(source[i]);
   std::memcpy(bytes.data + i*sizeof(V3), value.data(), sizeof(V3));
  }
  return bytes.publish();
 }

 // Expanded draw surfaces may repeat a constrained vertex across UV seams.
 Var project(const Var& raw, const V3* position = nullptr, const Q4* orientation = nullptr,
             int64_t token = 0, float delta = 0.0f) {
  if (raw.type() != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) return byte_array({});
  const raster_conversion::Bytes indices(raw.data);
  const auto n = indices.size() / sizeof(uint32_t);
  if (n == 0 || n > max_draw || indices.size() != sizeof(uint32_t)*n) return byte_array({});
  for (size_t i = 0; i != n; ++i) {
   uint32_t index;
   std::memcpy(&index, indices.data() + sizeof(index)*i, sizeof(index));
   if (index >= current.size()) return byte_array({});
  }
  WritableBytes drawn(n * sizeof(V3));
  if (position && orientation) {
   // Resolve the scene on each call. Never retain a pointer past retirement.
   V3 wind{};
   if (token != 0) {
    auto& scene = scene_wind::owner(static_cast<uint64_t>(token));
    if (scene.retired) return byte_array({});
    wind = scene.sample(*position, std::clamp(delta, 0.0125f, 0.035f));
    if (!finite(wind)) wind = {};
   }
   advance(*position, *orientation, wind, delta);
  }
  for (size_t i = 0; i != n; ++i) {
   uint32_t index;
   std::memcpy(&index, indices.data() + sizeof(index)*i, sizeof(index));
   const auto value = external(current[index]);
   std::memcpy(drawn.data + i*sizeof(V3), value.data(), sizeof(V3));
  }
  return drawn.publish();
 }
};

GDExtensionObjectPtr create(void*, GDExtensionBool notify) {
 Name base("RefCounted"), name("NwnCharacterFlex");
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

enum class Op { configure, advance, velocity, positions, project, advance_surface };
template<Op op, int count>
void call(void*, GDExtensionClassInstancePtr instance, const GDExtensionConstVariantPtr* args,
          GDExtensionInt argc, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 if (argc != count) {
  error->error = argc < count ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected = count;
  new_nil(result);
  return;
 }
 auto& owner = *static_cast<Owner*>(instance);
 try {
  if constexpr (op == Op::configure) {
   const auto ok = owner.configure(Var(args[0]), Var(args[1]), static_cast<float>(Var(args[2]).number()),
                                   static_cast<float>(Var(args[3]).number()), static_cast<float>(Var(args[4]).number()));
   new_copy(result, Var::boolean(ok).data);
   return;
  } else if constexpr (op == Op::advance) {
   if (!owner.points.empty() && get_type(args[0]) == GDEXTENSION_VARIANT_TYPE_VECTOR3 &&
       get_type(args[1]) == GDEXTENSION_VARIANT_TYPE_QUATERNION && get_type(args[2]) == GDEXTENSION_VARIANT_TYPE_VECTOR3) {
    const auto pos = native(unpack<V3>(args[0], GDEXTENSION_VARIANT_TYPE_VECTOR3));
    const auto q = unpack<Q4>(args[1], GDEXTENSION_VARIANT_TYPE_QUATERNION);
    const auto wind = native(unpack<V3>(args[2], GDEXTENSION_VARIANT_TYPE_VECTOR3));
    const auto dt = static_cast<float>(Var(args[3]).number());
    if (finite(pos) && finite(q) && finite(wind) && std::isfinite(dt)) {
     owner.advance(pos, {q[3], q[0], -q[2], q[1]}, wind, dt);
     new_copy(result, owner.output(owner.current).data);
     return;
    }
   }
  } else if constexpr (op == Op::velocity) {
   new_copy(result, owner.output(owner.velocity).data);
   return;
  } else if constexpr (op == Op::positions) {
   new_copy(result, owner.output(owner.current).data);
   return;
  } else if constexpr (op == Op::project) {
   Var mapping(args[0]);
   if (mapping.type() != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY ||
       size(mapping) > static_cast<int64_t>(max_draw)) throw std::invalid_argument("Invalid draw mapping");
   new_copy(result, owner.project(method(mapping, "to_byte_array", {})).data);
   return;
  } else {
   if (!owner.points.empty() && get_type(args[0]) == GDEXTENSION_VARIANT_TYPE_VECTOR3 &&
       get_type(args[1]) == GDEXTENSION_VARIANT_TYPE_QUATERNION) {
    const auto pos = native(unpack<V3>(args[0], GDEXTENSION_VARIANT_TYPE_VECTOR3));
    const auto q = unpack<Q4>(args[1], GDEXTENSION_VARIANT_TYPE_QUATERNION);
    const Q4 rotation{q[3], q[0], -q[2], q[1]};
    const auto token = Var(args[2]).integer();
    const auto dt = static_cast<float>(Var(args[3]).number());
    if (finite(pos) && finite(rotation) && std::isfinite(dt)) {
     new_copy(result, owner.project(Var(args[4]), &pos, &rotation, token, dt).data);
     return;
    }
   }
  }
 } catch (const std::exception&) {
  // Invalid values never cross the extension boundary as native exceptions.
 }
 if constexpr (op == Op::configure) new_copy(result, Var::boolean(false).data);
 else new_copy(result, byte_array({}).data);
}

template<class Property>
void register_owner(const Property& property) {
 Name name("NwnCharacterFlex"), base("RefCounted"), empty("");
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
 Name rest("rest"), constraints("constraints"), displacement("displacement"), tightness("tightness"),
      period("period"), position("position"), rotation("rotation"), wind("wind"), delta("delta"), mapping("mapping");
 bind("configure", call<Op::configure, 5>, GDEXTENSION_VARIANT_TYPE_BOOL,
      {property(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY, rest),
       property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, constraints),
       property(GDEXTENSION_VARIANT_TYPE_FLOAT, displacement), property(GDEXTENSION_VARIANT_TYPE_FLOAT, tightness),
       property(GDEXTENSION_VARIANT_TYPE_FLOAT, period)});
 bind("advance", call<Op::advance, 4>, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
      {property(GDEXTENSION_VARIANT_TYPE_VECTOR3, position), property(GDEXTENSION_VARIANT_TYPE_QUATERNION, rotation),
       property(GDEXTENSION_VARIANT_TYPE_VECTOR3, wind), property(GDEXTENSION_VARIANT_TYPE_FLOAT, delta)});
 bind("velocity", call<Op::velocity, 0>, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {});
 bind("positions", call<Op::positions, 0>, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, {});
 Name token("scene_token");
 bind("advance_surface", call<Op::advance_surface, 5>, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
      {property(GDEXTENSION_VARIANT_TYPE_VECTOR3, position), property(GDEXTENSION_VARIANT_TYPE_QUATERNION, rotation),
       property(GDEXTENSION_VARIANT_TYPE_INT, token), property(GDEXTENSION_VARIANT_TYPE_FLOAT, delta),
       property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, mapping)});
 bind("project", call<Op::project, 1>, GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY,
      {property(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY, mapping)});
}

void unregister_owner() {
 Name name("NwnCharacterFlex");
 unregister_class(library, name.data);
}
} // namespace character_flex
