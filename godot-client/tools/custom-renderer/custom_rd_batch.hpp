// A single uninterrupted run on an existing RenderingDevice draw list.
// The caller owns every RID and binds the pipeline, poses and lighting.
// No render device, list, resource, buffer view or binding survives the call.
namespace custom_rd_batch {
constexpr GDExtensionInt words = 8;
constexpr GDExtensionInt view_bytes = 80;
constexpr auto byte_type = GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
constexpr auto command_type = GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY;
GDExtensionInterfaceGlobalGetSingleton singleton;
GDExtensionTypeFromVariantConstructorFunc to_bytes, to_number, to_object;
GDExtensionVariantFromTypeConstructorFunc from_number;
GDExtensionPtrBuiltInMethod byte_count, command_count;
GDExtensionMethodBindPtr on_thread, get_device, bind_set, bind_vertex, bind_index, push, draw;

struct Packed {
 alignas(8) uint8_t raw[16];
 GDExtensionVariantType type;
 GDExtensionInt size = 0;
 Packed(GDExtensionVariantType kind, GDExtensionConstVariantPtr arg) : type(kind) {
  (type == byte_type ? to_bytes : to_ids)(raw, const_cast<void*>(arg));
  (type == byte_type ? byte_count : command_count)(raw, nullptr, &size, 0);
 }
 ~Packed() { ptr_destructor(type)(raw); }
 Packed(const Packed&) = delete;
 Packed& operator=(const Packed&) = delete;
};

// Layout: vertex array, optional index array, skin set, albedo set,
// pose offset in vec4s, alpha mode, stride in vec4s, instance count.
// The owner verifies texture bindings once per texture before submission.
// Only that pass can guarantee the lifetime of the sets, arrays and list.
bool validate(const int64_t* rows, GDExtensionInt length) {
 constexpr int64_t limit = int64_t{1} << 32;
 for (GDExtensionInt i = 0; i < length; i += words) {
  const auto* row = rows + i;
  if (row[0] <= 0 || row[1] < 0 || row[2] <= 0 || row[3] <= 0 ||
      row[4] < 0 || row[4] >= limit || row[5] < 0 || row[5] > 2 ||
      row[6] < 4 || row[6] >= limit || (row[6] - 4) % 3 ||
      row[7] <= 0 || row[7] >= limit) return false;
  // The last vec4 lane must fit the shader's uint address space.
  if (row[7] > (limit - row[4]) / row[6]) return false;
 }
 return true;
}

GDExtensionInt submit(const GDExtensionConstVariantPtr* args) {
 if (get_type(args[0]) != GDEXTENSION_VARIANT_TYPE_OBJECT ||
     get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_INT ||
     get_type(args[2]) != byte_type || get_type(args[3]) != command_type) return -1;
 Name server_name("RenderingServer");
 auto server = singleton(server_name.data);
 if (!server) return -1;
 GDExtensionBool render_thread = 0;
 ptrcall(on_thread, server, nullptr, &render_thread);
 if (!render_thread) return -1;
 GDExtensionObjectPtr rd = nullptr, main_device = nullptr;
 to_object(&rd, const_cast<void*>(args[0]));
 ptrcall(get_device, server, nullptr, &main_device);
 if (!rd || rd != main_device) return -1;
 GDExtensionInt list = -1;
 to_number(&list, const_cast<void*>(args[1]));
 if (list < 0) return -1;
 Packed view(byte_type, args[2]), commands(command_type, args[3]);
 if (view.size != view_bytes || commands.size < 0 || commands.size % words) return -1;
 // Detach the caller's PackedByteArray exactly once. Each push consumes
 // the same private 80-byte packet with a new three-word batch suffix.
 auto* params = packed_write(view.raw, 0);
 if (!params) return -1;
 float matrix[16];
 std::memcpy(matrix, params, sizeof(matrix));
 for (float value : matrix) if (!std::isfinite(value)) return -1;
 if (!commands.size) return 0;
 const auto* rows = packed_read(commands.raw, 0);
 if (!rows || !validate(rows, commands.size)) return -1;

 // GDExtension ptrcall widens integer arguments to int64, including
 // RenderingDevice's uint32 set indices, push length and instance counts.
 constexpr GDExtensionInt skin_slot = 2, albedo_slot = 0, procedural = 0;
 uint64_t skin = 0, albedo = 0, vertex = 0, index = 0;
 const GDExtensionConstTypePtr push_args[] = {&list, view.raw, &view_bytes};
 for (GDExtensionInt i = 0; i < commands.size; i += words) {
  const auto* row = rows + i;
  if (skin != static_cast<uint64_t>(row[2])) {
   skin = static_cast<uint64_t>(row[2]);
   const GDExtensionConstTypePtr bind_args[] = {&list, &skin, &skin_slot};
   ptrcall(bind_set, rd, bind_args, nullptr);
  }
  if (albedo != static_cast<uint64_t>(row[3])) {
   albedo = static_cast<uint64_t>(row[3]);
   const GDExtensionConstTypePtr bind_args[] = {&list, &albedo, &albedo_slot};
   ptrcall(bind_set, rd, bind_args, nullptr);
  }
  const uint32_t batch[] = {static_cast<uint32_t>(row[4]), static_cast<uint32_t>(row[5]),
                            static_cast<uint32_t>(row[6])};
  std::memcpy(params + 64, batch, sizeof(batch));
  ptrcall(push, rd, push_args, nullptr);
  if (vertex != static_cast<uint64_t>(row[0])) {
   vertex = static_cast<uint64_t>(row[0]);
   const GDExtensionConstTypePtr bind_args[] = {&list, &vertex};
   ptrcall(bind_vertex, rd, bind_args, nullptr);
  }
  if (index != static_cast<uint64_t>(row[1])) {
   index = static_cast<uint64_t>(row[1]);
   if (index) {
    const GDExtensionConstTypePtr bind_args[] = {&list, &index};
    ptrcall(bind_index, rd, bind_args, nullptr);
   }
  }
  const GDExtensionBool indexed = index != 0;
  const GDExtensionConstTypePtr draw_args[] = {&list, &indexed, row + 7, &procedural};
  ptrcall(draw, rd, draw_args, nullptr);
 }
 return commands.size / words;
}

void call(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
          GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 GDExtensionInt submitted = -1;
 if (count == 4) submitted = submit(args);
 from_number(result, &submitted);
}

template<class Property>
void register_reader(const Name& owner, Property property, GDExtensionInterfaceGetProcAddress address) {
 const auto to_type = reinterpret_cast<GDExtensionInterfaceGetVariantToTypeConstructor>(address("get_variant_to_type_constructor"));
 const auto from_type = reinterpret_cast<GDExtensionInterfaceGetVariantFromTypeConstructor>(address("get_variant_from_type_constructor"));
 singleton = reinterpret_cast<GDExtensionInterfaceGlobalGetSingleton>(address("global_get_singleton"));
 if (!to_type || !from_type || !singleton) return;
 to_bytes = to_type(byte_type);
 to_number = to_type(GDEXTENSION_VARIANT_TYPE_INT);
 to_object = to_type(GDEXTENSION_VARIANT_TYPE_OBJECT);
 from_number = from_type(GDEXTENSION_VARIANT_TYPE_INT);
 byte_count = builtin_method(byte_type, Name("size").data, 3173160232);
 command_count = builtin_method(command_type, Name("size").data, 3173160232);
 Name rd("RenderingDevice"), rs("RenderingServer");
 on_thread = class_method(rs.data, Name("is_on_render_thread").data, 2240911060);
 get_device = class_method(rs.data, Name("get_rendering_device").data, 1405107940);
 bind_set = class_method(rd.data, Name("draw_list_bind_uniform_set").data, 749655778);
 bind_vertex = class_method(rd.data, Name("draw_list_bind_vertex_array").data, 4040184819);
 bind_index = class_method(rd.data, Name("draw_list_bind_index_array").data, 4040184819);
 push = class_method(rd.data, Name("draw_list_set_push_constant").data, 2772371345);
 draw = class_method(rd.data, Name("draw_list_draw").data, 4230067973);
 if (!to_bytes || !to_number || !to_object || !from_number || !byte_count || !command_count ||
     !on_thread || !get_device || !bind_set || !bind_vertex || !bind_index || !push || !draw) return;
 Name name("custom_submit_batch"), empty(""), device("rd"), list("list"), view("view"), commands("commands");
 auto returned = property(GDEXTENSION_VARIANT_TYPE_INT, empty);
 GDExtensionPropertyInfo inputs[] = {property(GDEXTENSION_VARIANT_TYPE_OBJECT, device),
     property(GDEXTENSION_VARIANT_TYPE_INT, list), property(byte_type, view), property(command_type, commands)};
 inputs[0].class_name = rd.data;
 GDExtensionClassMethodArgumentMetadata metadata[4]{};
 metadata[1] = GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;
 GDExtensionClassMethodInfo info{};
 info.name = name.data;
 info.call_func = call;
 info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
 info.has_return_value = true;
 info.return_value_info = &returned;
 info.return_value_metadata = GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64;
 info.argument_count = 4;
 info.arguments_info = inputs;
 info.arguments_metadata = metadata;
 register_method(library, owner.data, &info);
}
} // namespace custom_rd_batch
