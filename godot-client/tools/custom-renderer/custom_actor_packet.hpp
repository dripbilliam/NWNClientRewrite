// A reuse probe, never an admission source. The caller checks the current
// world, actor lifetime, exact ordered mesh list and material contents.
// Every native lookup is local to this scene-thread invocation.
namespace custom_actor_packet {
constexpr auto floats = GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY;
constexpr auto ids = GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY;
constexpr GDExtensionInt fields = 8;
GDExtensionTypeFromVariantConstructorFunc to_floats, to_int;
GDExtensionVariantFromTypeConstructorFunc from_floats;
GDExtensionInterfacePackedFloat32ArrayOperatorIndex float_write;
GDExtensionPtrBuiltInMethod float_count, float_resize, box_merge;
GDExtensionPtrOperatorEvaluator transform_box;
GDExtensionMethodBindPtr ancestor, get_box, surface_count;
void* actor_tag = nullptr;

struct Packed {
 alignas(8) uint8_t raw[16];
 GDExtensionVariantType type;
 explicit Packed(GDExtensionVariantType kind, GDExtensionConstVariantPtr input = nullptr) : type(kind) {
  if (!input) ptr_constructor(type, 0)(raw, nullptr);
  else (type == ids ? to_ids : to_floats)(raw, const_cast<void*>(input));
 }
 ~Packed() { ptr_destructor(type)(raw); }
 Packed(const Packed&) = delete;
 Packed& operator=(const Packed&) = delete;
 Var publish() {
  Var result;
  destroy(result.data);
  from_floats(result.data, raw);
  return result;
 }
};

struct Box { float position[3], size[3]; };
static_assert(sizeof(Box) == 24);
bool valid_box(const Box& box) {
 for (int i = 0; i < 3; ++i) {
  if (!std::isfinite(box.position[i]) || !std::isfinite(box.size[i]) || box.size[i] < 0 ||
      !std::isfinite(box.position[i] + box.size[i])) return false;
 }
 return true; // Planar meshes may have zero extent on one axis.
}

bool visible(GDExtensionObjectPtr object) {
 GDExtensionBool queued = 0, shown = 0;
 ptrcall(custom_terrain::queued_get, object, nullptr, &queued);
 ptrcall(custom_terrain::visible_get, object, nullptr, &shown);
 return !queued && shown;
}

// Only one-surface rigid meshes with a non-null material override use this
// path. The Variant returned by get_mesh keeps the resource alive while its
// surface count is queried. ObjectIDs are opaque, including the high bit.
bool rigid(GDExtensionObjectPtr node, GDExtensionObjectPtr actor, const int64_t* row, int64_t mask) {
 GDExtensionBool attached = 0;
 const GDExtensionConstTypePtr args[] = {&node};
 ptrcall(ancestor, actor, args, &attached);
 if (!attached || !visible(node)) return false;
 GDExtensionInt layers = 0, shadows = 0;
 double transparency = 0;
 ptrcall(custom_terrain::layer_get, node, nullptr, &layers);
 ptrcall(custom_terrain::shadow_get, node, nullptr, &shadows);
 ptrcall(custom_terrain::transparency_get, node, nullptr, &transparency);
 if (!(layers & mask) || layers != row[4] || shadows != row[5] || shadows < 0 || shadows >= 3 ||
     !std::isfinite(transparency) || transparency < 0 || transparency >= 1) return false;
 const float alpha = static_cast<float>(transparency);
 uint32_t bits = 0;
 std::memcpy(&bits, &alpha, sizeof(bits));
 if (static_cast<int64_t>(bits) != row[6]) return false;
 uint64_t skin = 0, material = 0;
 if (!custom_terrain::resource_id(custom_terrain::skin_get, node, skin) || skin ||
     !custom_terrain::resource_id(custom_terrain::material_get, node, material) || !material ||
     material != static_cast<uint64_t>(row[3])) return false;
 Var geometry;
 destroy(geometry.data);
 GDExtensionCallError error{};
 custom_terrain::call_method(custom_terrain::mesh_get, node, nullptr, 0, geometry.data, &error);
 if (error.error != GDEXTENSION_CALL_OK || geometry.type() != GDEXTENSION_VARIANT_TYPE_OBJECT ||
     !row[2] || custom_terrain::variant_id(geometry.data) != static_cast<uint64_t>(row[2])) return false;
 auto mesh = instance_from_id(static_cast<uint64_t>(row[2]));
 if (!mesh) return false;
 GDExtensionInt count = 0;
 ptrcall(surface_count, mesh, nullptr, &count);
 return count == 1;
}

// plan rows: actor ID, part ID, mesh ID, material override ID, layers,
// cast_shadow, transparency float32 bits (unsigned), pose offset in floats.
// The rows of each actor must be contiguous. The input pose array contains
// the complete current layout including tint lanes and any skinned records.
// Success appends six floats (position.xyz, size.xyz) per rigid owner.
bool gather(const GDExtensionConstVariantPtr* args, Packed& output) {
 if (std::this_thread::get_id() != custom_terrain::scene_thread ||
     get_type(args[0]) != ids || get_type(args[2]) != GDEXTENSION_VARIANT_TYPE_INT) return false;
 Packed plan(ids, args[0]);
 GDExtensionInt length = 0, poses = 0, mask = 0;
 custom_terrain::id_count(plan.raw, nullptr, &length, 0);
 float_count(output.raw, nullptr, &poses, 0);
 to_int(&mask, const_cast<void*>(args[2]));
 if (length <= 0 || length % fields || length > 1048576 * fields ||
     poses < 16 || poses % 4 || poses > 16777216 || !mask) return false;
 const auto* rows = packed_read(plan.raw, 0);
 if (!rows) return false;
 GDExtensionInt total = poses;
 for (GDExtensionInt i = 0; i < length; i += fields)
  if (!i || rows[i] != rows[i - fields]) total += 6;
 // Converting the array retained its backing store. Resize detaches it
 // before any writes; a miss never alters the caller's template.
 const GDExtensionConstTypePtr resize_args[] = {&total};
 GDExtensionInt resize_error = -1;
 float_resize(output.raw, resize_args, &resize_error, 1);
 if (resize_error) return false;
 auto* data = float_write(output.raw, 0);
 if (!data) return false;
 std::vector<uint8_t> written(static_cast<size_t>(poses / 4));
 GDExtensionObjectPtr actor = nullptr;
 GDExtensionInt tail = poses;
 Box combined{};
 for (GDExtensionInt i = 0; i < length; i += fields) {
  const auto* row = rows + i;
  const bool first = !i || row[0] != rows[i - fields];
  if (first) {
   actor = instance_from_id(static_cast<uint64_t>(row[0]));
   if (!actor || !cast_object(actor, actor_tag) || !visible(actor)) return false;
  }
  const auto offset = row[7];
  if (offset < 0 || offset > poses - 16 || offset % 4) return false;
  for (size_t lane = 0; lane < 4; ++lane) {
   auto& used = written[static_cast<size_t>(offset / 4) + lane];
   if (used) return false;
   used = 1;
  }
  auto node = instance_from_id(static_cast<uint64_t>(row[1]));
  if (!node || !cast_object(node, custom_terrain::mesh_tag) || !rigid(node, actor, row, mask)) return false;
  // Godot 4.7.2 single-precision Transform3D: three Basis rows, then
  // origin. The GPU expects one translation component in each row's w.
  float pose[12]{};
  ptrcall(node_transform, node, nullptr, pose);
  for (float value : pose) if (!std::isfinite(value)) return false;
  for (int axis = 0; axis < 3; ++axis) {
   float* dst = data + offset + 4 * axis;
   std::memcpy(dst, pose + 3 * axis, 3 * sizeof(float));
   dst[3] = pose[9 + axis];
  }
  Box local{}, world{};
  ptrcall(get_box, node, nullptr, &local);
  if (!valid_box(local)) return false;
  transform_box(pose, &local, &world);
  if (!valid_box(world)) return false;
  if (first) combined = world;
  else {
   const GDExtensionConstTypePtr merge_args[] = {&world};
   Box merged{};
   box_merge(&combined, merge_args, &merged, 1);
   if (!valid_box(merged)) return false;
   combined = merged;
  }
  if (i + fields == length || rows[i + fields] != row[0]) {
   std::memcpy(data + tail, &combined, sizeof(Box));
   tail += 6;
  }
 }
 return tail == total;
}

void read(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
          GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 if (count != 3) {
  error->error = count < 3 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected = 3;
  new_nil(result);
  return;
 }
 try {
  if (get_type(args[1]) == floats) {
   Packed output(floats, args[1]);
   if (gather(args, output)) {
    auto packet = output.publish();
    new_copy(result, packet.data);
    return;
   }
  }
 } catch (const std::exception&) {
  // Allocation failure is also a cache miss.
 }
 auto empty = Packed(floats).publish();
 new_copy(result, empty.data);
}

template<class Property>
void register_reader(const Name& owner, Property property, GDExtensionInterfaceGetProcAddress address) {
 if (custom_terrain::scene_thread != std::this_thread::get_id()) return;
 const auto to_type = reinterpret_cast<GDExtensionInterfaceGetVariantToTypeConstructor>(address("get_variant_to_type_constructor"));
 const auto from_type = reinterpret_cast<GDExtensionInterfaceGetVariantFromTypeConstructor>(address("get_variant_from_type_constructor"));
 const auto evaluator = reinterpret_cast<GDExtensionInterfaceVariantGetPtrOperatorEvaluator>(address("variant_get_ptr_operator_evaluator"));
 float_write = reinterpret_cast<GDExtensionInterfacePackedFloat32ArrayOperatorIndex>(address("packed_float32_array_operator_index"));
 if (!to_type || !from_type || !evaluator || !float_write) return;
 to_floats = to_type(floats);
 to_int = to_type(GDEXTENSION_VARIANT_TYPE_INT);
 from_floats = from_type(floats);
 float_count = builtin_method(floats, Name("size").data, 3173160232);
 float_resize = builtin_method(floats, Name("resize").data, 848867239);
 box_merge = builtin_method(GDEXTENSION_VARIANT_TYPE_AABB, Name("merge").data, 1271470306);
 transform_box = evaluator(GDEXTENSION_VARIANT_OP_MULTIPLY, GDEXTENSION_VARIANT_TYPE_TRANSFORM3D, GDEXTENSION_VARIANT_TYPE_AABB);
 actor_tag = class_tag(Name("Node3D").data);
 ancestor = class_method(Name("Node").data, Name("is_ancestor_of").data, 3093956946);
 get_box = class_method(Name("VisualInstance3D").data, Name("get_aabb").data, 1068685055);
 surface_count = class_method(Name("Mesh").data, Name("get_surface_count").data, 3905245786);
 if (!to_floats || !to_int || !from_floats || !float_count || !float_resize || !box_merge ||
     !transform_box || !actor_tag || !ancestor || !get_box || !surface_count) return;
 Name name("custom_actor_packet"), empty(""), plan_name("plan"), poses_name("poses"), mask_name("mask");
 auto returned = property(floats, empty);
 GDExtensionPropertyInfo inputs[] = {property(ids, plan_name), property(floats, poses_name),
                                     property(GDEXTENSION_VARIANT_TYPE_INT, mask_name)};
 GDExtensionClassMethodArgumentMetadata metadata[3]{};
 metadata[2] = GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;
 GDExtensionClassMethodInfo info{};
 info.name = name.data;
 info.call_func = read;
 info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 info.has_return_value = true;
 info.return_value_info = &returned;
 info.argument_count = 3;
 info.arguments_info = inputs;
 info.arguments_metadata = metadata;
 register_method(library, owner.data, &info);
}
} // namespace custom_actor_packet
