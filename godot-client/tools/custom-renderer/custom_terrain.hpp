// Read a batch of published rigid terrain parts on the scene thread. The
// returned bytes are only compared for equality within one renderer lifetime.
// No pointers are retained. An empty result requires full scene admission.
namespace custom_terrain {
GDExtensionInterfaceRefGetObject get_reference = nullptr;
GDExtensionInterfaceRefSetObject set_reference = nullptr;
GDExtensionInterfaceObjectGetInstanceId instance_id = nullptr;
GDExtensionMethodBindPtr mesh_get, skin_get, material_get, layer_get, shadow_get;
GDExtensionMethodBindPtr transparency_get, visible_get, queued_get;
GDExtensionPtrBuiltInMethod id_count, byte_count;
GDExtensionTypeFromVariantConstructorFunc to_bytes;
GDExtensionVariantFromTypeConstructorFunc from_bool;
GDExtensionInterfacePackedByteArrayOperatorIndexConst read_bytes;
void* mesh_tag = nullptr;
std::thread::id scene_thread;

// The pinned engine's PtrToArg<Ref<T>> writes an owning Ref into an
// initialized pointer-sized slot. Keep it alive through any dependent
// mesh calls and release it via the extension API, including on misses.
class ResourceRef {
 GDExtensionObjectPtr slot = nullptr;
public:
 ResourceRef(GDExtensionMethodBindPtr getter, GDExtensionObjectPtr node) {
  ptrcall(getter, node, nullptr, &slot);
 }
 ResourceRef(const ResourceRef&) = delete;
 ResourceRef& operator=(const ResourceRef&) = delete;
 ~ResourceRef() { if (slot) set_reference(&slot, nullptr); }
 GDExtensionObjectPtr object() const { return get_reference(&slot); }
 uint64_t id() const {
  auto value = object();
  return value ? instance_id(value) : 0;
 }
};

struct Row {
 float pose[12];
 uint64_t geometry, material;
 GDExtensionInt layers, shadows;
 double transparency;
};
static_assert(sizeof(Row) == 88, "Snapshot must contain no padding");

struct Input {
 alignas(8) uint8_t raw[16];
 GDExtensionVariantType type;
 GDExtensionInt count = 0;
 explicit Input(GDExtensionConstVariantPtr arg) : type(get_type(arg)) {
  const bool bytes = type == GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
  (bytes ? to_bytes : to_ids)(raw, const_cast<void*>(arg));
  (bytes ? byte_count : id_count)(raw, nullptr, &count, 0);
 }
 ~Input() { ptr_destructor(type)(raw); }
 Input(const Input&) = delete;
 Input& operator=(const Input&) = delete;
};

// Both paths validate the same rows. Only admission allocates a new snapshot.
// The hot path compares each row directly to the retained packed array.
template<class Visit>
bool visit_parts(const Input& input, Visit visit) {
 const auto* ids = packed_read(input.raw, 0);
 if (!ids) return false;
 const auto count = input.count;
 for (GDExtensionInt i = 0; i < count; ++i) {
  auto object = instance_from_id(static_cast<uint64_t>(ids[i]));
  if (!object || !cast_object(object, mesh_tag)) return false;
  GDExtensionBool visible = 0, queued = 0;
  ptrcall(queued_get, object, nullptr, &queued);
  ptrcall(visible_get, object, nullptr, &visible);
  if (queued || !visible) return false;
  Row row{};
  row.geometry = ResourceRef(mesh_get, object).id();
  row.material = ResourceRef(material_get, object).id();
  if (!row.geometry || !row.material || ResourceRef(skin_get, object).object())
   return false;
  ptrcall(node_transform, object, nullptr, row.pose);
  ptrcall(layer_get, object, nullptr, &row.layers);
  ptrcall(shadow_get, object, nullptr, &row.shadows);
  ptrcall(transparency_get, object, nullptr, &row.transparency);
  if (!visit(static_cast<size_t>(i) * sizeof(Row), row)) return false;
 }
 return true;
}

Var snapshot(GDExtensionConstVariantPtr arg) {
 if (std::this_thread::get_id() != scene_thread || get_type(arg) != GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY)
  return WritableBytes(0).publish();
 Input input(arg);
 if (input.count <= 0 || input.count > 1048576) return WritableBytes(0).publish();
 WritableBytes output(static_cast<size_t>(input.count) * sizeof(Row));
 if (!visit_parts(input, [&](size_t offset, const Row& row) {
  std::memcpy(output.data + offset, &row, sizeof(row));
  return true;
 })) return WritableBytes(0).publish();
 return output.publish();
}

bool matches(const GDExtensionConstVariantPtr* args) {
 if (std::this_thread::get_id() != scene_thread ||
     get_type(args[0]) != GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY ||
     get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) return false;
 Input input(args[0]), previous(args[1]);
 if (input.count <= 0 || input.count > 1048576 ||
     previous.count != input.count * static_cast<GDExtensionInt>(sizeof(Row))) return false;
 const auto* bytes = read_bytes(previous.raw, 0);
 return bytes && visit_parts(input, [&](size_t offset, const Row& row) {
  return std::memcmp(bytes + offset, &row, sizeof(row)) == 0;
 });
}

void compare(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
             GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 GDExtensionBool equal = count == 2 && matches(args);
 from_bool(result, &equal);
}

void read(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
          GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 if (count != 1) {
  error->error = count < 1 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;
  error->expected = 1;
  new_nil(result);
  return;
 }
 try {
  auto output = snapshot(args[0]);
  new_copy(result, output.data);
 } catch (const std::exception&) {
  new_nil(result);
 }
}

template<class Property>
void register_reader(const Name& owner, Property property, GDExtensionInterfaceGetProcAddress address) {
 get_reference = reinterpret_cast<GDExtensionInterfaceRefGetObject>(address("ref_get_object"));
 set_reference = reinterpret_cast<GDExtensionInterfaceRefSetObject>(address("ref_set_object"));
 instance_id = reinterpret_cast<GDExtensionInterfaceObjectGetInstanceId>(address("object_get_instance_id"));
 const auto to_type = reinterpret_cast<GDExtensionInterfaceGetVariantToTypeConstructor>(address("get_variant_to_type_constructor"));
 const auto from_type = reinterpret_cast<GDExtensionInterfaceGetVariantFromTypeConstructor>(address("get_variant_from_type_constructor"));
 if (!to_type || !from_type) return;
 to_bytes = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
 from_bool = from_type(GDEXTENSION_VARIANT_TYPE_BOOL);
 read_bytes = reinterpret_cast<GDExtensionInterfacePackedByteArrayOperatorIndexConst>(address("packed_byte_array_operator_index_const"));
 byte_count = builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, Name("size").data, 3173160232);
 if (!to_bytes || !from_bool || !read_bytes || !byte_count) return;
 Name mesh("MeshInstance3D"), geometry("GeometryInstance3D"), visual("VisualInstance3D"), node("Node3D"), object("Object");
 Name size_name("size"), name("custom_terrain_snapshot"), empty(""), ids("ids");
 mesh_tag = class_tag(mesh.data);
 id_count = builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, size_name.data, 3173160232);
 mesh_get = class_method(mesh.data, Name("get_mesh").data, 1808005922);
 skin_get = class_method(mesh.data, Name("get_skin").data, 2074563878);
 material_get = class_method(geometry.data, Name("get_material_override").data, 5934680);
 layer_get = class_method(visual.data, Name("get_layer_mask").data, 3905245786);
 shadow_get = class_method(geometry.data, Name("get_cast_shadows_setting").data, 3383019359);
 transparency_get = class_method(geometry.data, Name("get_transparency").data, 1740695150);
 visible_get = class_method(node.data, Name("is_visible_in_tree").data, 36873697);
 queued_get = class_method(object.data, Name("is_queued_for_deletion").data, 36873697);
 if (!get_reference || !set_reference || !instance_id || !mesh_tag || !id_count || !mesh_get || !skin_get || !material_get ||
     !layer_get || !shadow_get || !transparency_get || !visible_get || !queued_get) return;
 scene_thread = std::this_thread::get_id();
 auto returned = property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, empty);
 auto input = property(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, ids);
 GDExtensionClassMethodArgumentMetadata metadata[2]{};
 GDExtensionClassMethodInfo info{};
 info.name = name.data;
 info.call_func = read;
 info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 info.has_return_value = true;
 info.return_value_info = &returned;
 info.argument_count = 1;
 info.arguments_info = &input;
 info.arguments_metadata = metadata;
 register_method(library, owner.data, &info);

 Name match("custom_terrain_matches"), previous("previous");
 auto boolean = property(GDEXTENSION_VARIANT_TYPE_BOOL, empty);
 GDExtensionPropertyInfo inputs[] = {input, property(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, previous)};
 info.name = match.data;
 info.call_func = compare;
 info.return_value_info = &boolean;
 info.argument_count = 2;
 info.arguments_info = inputs;
 register_method(library, owner.data, &info);
}
} // namespace custom_terrain
