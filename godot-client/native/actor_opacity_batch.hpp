namespace actor_opacity_batch {

GDExtensionMethodBindPtr set_parameter = nullptr;
GDExtensionInterfacePackedFloat32ArrayOperatorIndex write_opacity = nullptr;
GDExtensionPtrBuiltInMethod float_array_size = nullptr;
GDExtensionPtrBuiltInMethod float_array_resize = nullptr;
void* shader_material_tag = nullptr;
std::unique_ptr<Name> opacity_parameter;
std::thread::id scene_thread;
std::vector<GDExtensionObjectPtr> scratch_materials;

struct PackedOpacities {
 alignas(8) uint8_t raw[16];

 PackedOpacities() {
  ptr_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, 0)(raw, nullptr);
 }
 explicit PackedOpacities(GDExtensionConstVariantPtr value) {
  to[GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY](raw, const_cast<void*>(value));
 }
 ~PackedOpacities() {
  ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY)(raw);
 }
 PackedOpacities(const PackedOpacities&) = delete;
 PackedOpacities& operator=(const PackedOpacities&) = delete;

 int64_t size() {
  int64_t result = 0;
  float_array_size(raw, nullptr, &result, 0);
  return result;
 }

 bool resize(int64_t count) {
  int64_t error = -1;
  const GDExtensionConstTypePtr args[] = {&count};
  float_array_resize(raw, args, &error, 1);
  return error == 0;
 }

 void store(GDExtensionVariantPtr result) {
  from[GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY](result, raw);
 }
};

void bind(GDExtensionInterfaceGetProcAddress address) {
 write_opacity = reinterpret_cast<GDExtensionInterfacePackedFloat32ArrayOperatorIndex>(
  address("packed_float32_array_operator_index"));
}

bool publish(scene_visibility_fade::PackedWords& ids, PackedOpacities& source,
             double fade, int64_t multiplies, PackedOpacities& output) {
 const int64_t count = ids.size();
 if (count < 2 || count > static_cast<int64_t>(scene_visibility_fade::max_rows) ||
     source.size() != count || !std::isfinite(fade) || fade <= 0.0 || fade >= 1.0 ||
     multiplies < 0 || multiplies > 2) return false;
 const auto* objects = particle_counters::packed_read(ids.raw, 0);
 const auto* base = animation_keys::element(source.raw, 0);
 if (!objects || !base || !output.resize(count)) return false;
 auto* opacities = write_opacity(output.raw, 0);
 if (!opacities) return false;

 // The scene owner retains the materials through this call. Validate the whole
 // run before the first engine write, preserving a clean fallback on rejection.
 scratch_materials.resize(static_cast<size_t>(count));
 for (int64_t i = 0; i < count; ++i) {
  const auto id = objects[i];
  if (id == 0 || !std::isfinite(base[i])) {
   scratch_materials.clear();
   return false;
  }
  auto object = instance_from_id(static_cast<GDObjectInstanceID>(id));
  if (!object || !cast_object(object, shader_material_tag)) {
   scratch_materials.clear();
   return false;
  }
  scratch_materials[static_cast<size_t>(i)] = object;
  float opacity = base[i];
  for (int64_t n = 0; n < multiplies; ++n)
   opacity = static_cast<float>(static_cast<double>(opacity) * fade);
  opacities[i] = opacity;
 }
 // ShaderMaterial updates its native parameter cache and submits the value
 // without script or Resource.changed callbacks on the pinned engine.
 Var value;
 for (int64_t i = 0; i < count; ++i) {
  double opacity = opacities[i];
  destroy(value.data);
  from[GDEXTENSION_VARIANT_TYPE_FLOAT](value.data, &opacity);
  const GDExtensionConstTypePtr args[] = {opacity_parameter->data, value.data};
  ptrcall(set_parameter, scratch_materials[static_cast<size_t>(i)], args, nullptr);
 }
 scratch_materials.clear();
 return true;
}

void dispatch(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
              GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 if (!particle_upload::count_ok(count, 4, result, error)) return;
 if (std::this_thread::get_id() != scene_thread ||
     get_type(args[0]) != GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY ||
     get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY ||
     get_type(args[2]) != GDEXTENSION_VARIANT_TYPE_FLOAT ||
     get_type(args[3]) != GDEXTENSION_VARIANT_TYPE_INT) {
  PackedOpacities empty;
  empty.store(result);
  return;
 }
 PackedOpacities output;
 try {
  scene_visibility_fade::PackedWords ids(args[0]);
  PackedOpacities base(args[1]);
  if (publish(ids, base, Var(args[2]).number(), Var(args[3]).integer(), output)) {
   output.store(result);
   return;
  }
 } catch (const std::exception&) {
  scratch_materials.clear();
 }
 PackedOpacities empty;
 empty.store(result);
}

template<class Property>
void register_method_info(Name& owner, const Property& property) {
 if (!write_opacity || !animation_keys::element || !particle_counters::packed_size ||
     !particle_counters::packed_read) return;
 Name base_class("ShaderMaterial"), setter("set_shader_parameter"), size_name("size"), resize_name("resize");
 set_parameter = class_method(base_class.data, setter.data, 3776071444);
 shader_material_tag = class_tag(base_class.data);
 float_array_size = builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, size_name.data, 3173160232);
 float_array_resize = builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, resize_name.data, 848867239);
 if (!set_parameter || !shader_material_tag || !float_array_size || !float_array_resize) return;
 opacity_parameter = std::make_unique<Name>("native_alpha");
 scene_thread = std::this_thread::get_id();

 Name method_name("actor_opacity_publish_run"), empty(""), ids("material_ids"),
      alpha("part_opacities"), fade("fade"), multiplies("multiplications");
 auto returned = property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, empty);
 GDExtensionPropertyInfo info[] = {
  property(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY, ids),
  property(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY, alpha),
  property(GDEXTENSION_VARIANT_TYPE_FLOAT, fade),
  property(GDEXTENSION_VARIANT_TYPE_INT, multiplies),
 };
 GDExtensionClassMethodArgumentMetadata metadata[4]{};
 GDExtensionClassMethodInfo method{};
 method.name = method_name.data;
 method.call_func = dispatch;
 method.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 method.has_return_value = true;
 method.return_value_info = &returned;
 method.argument_count = 4;
 method.arguments_info = info;
 method.arguments_metadata = metadata;
 register_method(library, owner.data, &method);
}

void unbind() {
 opacity_parameter.reset();
 scratch_materials.clear();
}

} // namespace actor_opacity_batch
