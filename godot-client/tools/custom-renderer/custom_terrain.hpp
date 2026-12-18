// Read a batch of published rigid terrain parts on the scene thread. The
// returned bytes are only compared for equality within one renderer lifetime.
// No pointers are retained. An empty result requires full scene admission.
namespace custom_terrain {
GDExtensionInterfaceRefGetObject get_reference = nullptr;
GDExtensionInterfaceRefSetObject set_reference = nullptr;
GDExtensionInterfaceObjectGetInstanceId instance_id = nullptr;
GDExtensionMethodBindPtr mesh_get, skin_get, material_get, layer_get, shadow_get;
GDExtensionMethodBindPtr transparency_get, visible_get, queued_get;
GDExtensionPtrBuiltInMethod id_count;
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

Var snapshot(GDExtensionConstVariantPtr input) {
 if (std::this_thread::get_id() != scene_thread || get_type(input) != GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY)
  return WritableBytes(0).publish();
 alignas(8) uint8_t raw[16];
 to_ids(raw, const_cast<void*>(input));
 struct Release { void* data; ~Release() { ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY)(data); } } release{raw};
 GDExtensionInt count = 0;
 id_count(raw, nullptr, &count, 0);
 if (count <= 0 || count > 1048576) return WritableBytes(0).publish();
 const auto* ids = packed_read(raw, 0);
 if (!ids) return WritableBytes(0).publish();
 struct Row {
  float pose[12];
  uint64_t geometry, material;
  GDExtensionInt layers, shadows;
  double transparency;
 };
 static_assert(sizeof(Row) == 88, "Snapshot must contain no padding");
 WritableBytes output(static_cast<size_t>(count) * sizeof(Row));
 for (GDExtensionInt i = 0; i < count; ++i) {
  auto object = instance_from_id(static_cast<uint64_t>(ids[i]));
  if (!object || !cast_object(object, mesh_tag)) return WritableBytes(0).publish();
  GDExtensionBool visible = 0, queued = 0;
  ptrcall(queued_get, object, nullptr, &queued);
  ptrcall(visible_get, object, nullptr, &visible);
  if (queued || !visible) return WritableBytes(0).publish();
  Row row{};
  row.geometry = ResourceRef(mesh_get, object).id();
  row.material = ResourceRef(material_get, object).id();
  if (!row.geometry || !row.material || ResourceRef(skin_get, object).object())
   return WritableBytes(0).publish();
  ptrcall(node_transform, object, nullptr, row.pose);
  ptrcall(layer_get, object, nullptr, &row.layers);
  ptrcall(shadow_get, object, nullptr, &row.shadows);
  ptrcall(transparency_get, object, nullptr, &row.transparency);
  std::memcpy(output.data + static_cast<size_t>(i) * sizeof(Row), &row, sizeof(Row));
 }
 return output.publish();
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
 GDExtensionClassMethodArgumentMetadata metadata{};
 GDExtensionClassMethodInfo info{};
 info.name = name.data;
 info.call_func = read;
 info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 info.has_return_value = true;
 info.return_value_info = &returned;
 info.argument_count = 1;
 info.arguments_info = &input;
 info.arguments_metadata = &metadata;
 register_method(library, owner.data, &info);
}
} // namespace custom_terrain
