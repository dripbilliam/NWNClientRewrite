// Godot 4.7.2, Windows x64, single precision. This extension is loaded only
// by the custom renderer. It never replaces the client's pinned native DLL.
#include "gdextension_interface.h"
#include <cmath>
#include <cstdint>
#include <cstring>
#include <stdexcept>
#include <thread>
#include <vector>

namespace {
GDExtensionClassLibraryPtr library;
GDExtensionInterfaceGetProcAddress get_proc;
GDExtensionInterfaceVariantNewNil new_nil;
GDExtensionInterfaceVariantNewCopy new_copy;
GDExtensionInterfaceVariantDestroy destroy;
GDExtensionInterfaceVariantGetType get_type;
GDExtensionInterfaceVariantGetPtrDestructor ptr_destructor;
GDExtensionInterfaceVariantGetPtrConstructor ptr_constructor;
GDExtensionInterfaceVariantGetPtrBuiltinMethod builtin_method;
GDExtensionInterfaceStringNameNewWithUtf8Chars name_new;
GDExtensionInterfaceStringNewWithUtf8Chars string_new;
GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
GDExtensionInterfaceObjectGetInstanceFromId instance_from_id;
GDExtensionInterfaceClassdbGetMethodBind class_method;
GDExtensionInterfaceObjectMethodBindPtrcall ptrcall;
GDExtensionInterfaceClassdbGetClassTag class_tag;
GDExtensionInterfaceObjectCastTo cast_object;
GDExtensionInterfacePackedInt64ArrayOperatorIndexConst packed_read;
GDExtensionInterfacePackedByteArrayOperatorIndex packed_write;
GDExtensionVariantFromTypeConstructorFunc from_bytes;
GDExtensionTypeFromVariantConstructorFunc to_ids;
GDExtensionMethodBindPtr node_transform;
GDExtensionPtrBuiltInMethod resize_bytes;
bool registered = false;

struct Name {
 alignas(8) uint8_t data[8];
 explicit Name(const char* text) { name_new(data, text); }
 ~Name() { ptr_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(data); }
 Name(const Name&) = delete;
};

struct Var {
 alignas(8) uint8_t data[24];
 Var() { new_nil(data); }
 Var(const Var& other) { new_copy(data, other.data); }
 ~Var() { destroy(data); }
 GDExtensionVariantType type() const { return get_type(data); }
 bool nil() const { return type() == GDEXTENSION_VARIANT_TYPE_NIL; }
};

struct WritableBytes {
 alignas(8) uint8_t raw[16];
 uint8_t* data = nullptr;
 explicit WritableBytes(size_t length) {
  ptr_constructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, 0)(raw, nullptr);
  if (!length) return;
  GDExtensionInt amount = static_cast<GDExtensionInt>(length), error = -1;
  const GDExtensionConstTypePtr args[] = {&amount};
  resize_bytes(raw, args, &error, 1);
  if (error == 0) data = packed_write(raw, 0);
  if (!data) {
   ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw);
   throw std::runtime_error("Terrain snapshot allocation failed");
  }
 }
 WritableBytes(const WritableBytes&) = delete;
 ~WritableBytes() { ptr_destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(raw); }
 Var publish() {
  Var value;
  destroy(value.data);
  from_bytes(value.data, raw);
  return value;
 }
};

#include "custom_terrain.hpp"
#include "custom_actor_packet.hpp"
#include "custom_rd_batch.hpp"

void free_instance(void*, GDExtensionClassInstancePtr) {}
void initialize(void*, GDExtensionInitializationLevel level) {
 if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
 Name owner("NwnCustomTerrain"), base("RefCounted"), empty("");
 node_transform = class_method(Name("Node3D").data, Name("get_global_transform").data, 3229777777);
 resize_bytes = builtin_method(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY, Name("resize").data, 848867239);
 if (!node_transform || !resize_bytes) return;
 GDExtensionClassCreationInfo6 info{};
 info.is_abstract = true;
 info.is_exposed = true;
 info.is_runtime = true;
 info.free_instance_func = free_instance;
 register_class(library, owner.data, base.data, &info);
 registered = true;
 alignas(8) uint8_t hint[8];
 string_new(hint, "");
 const auto property = [&](GDExtensionVariantType type, Name& name) {
  GDExtensionPropertyInfo out{};
  out.type = type;
  out.name = name.data;
  out.class_name = empty.data;
  out.hint_string = hint;
  out.usage = 6;
  return out;
 };
 custom_terrain::register_reader(owner, property, get_proc);
 custom_actor_packet::register_reader(owner, property, get_proc);
 custom_rd_batch::register_reader(owner, property, get_proc);
 ptr_destructor(GDEXTENSION_VARIANT_TYPE_STRING)(hint);
}

void deinitialize(void*, GDExtensionInitializationLevel level) {
 if (level == GDEXTENSION_INITIALIZATION_SCENE && registered) {
  unregister_class(library, Name("NwnCustomTerrain").data);
  registered = false;
 }
}
}

extern "C" __declspec(dllexport) GDExtensionBool nwn_terrain_reader_init(
 GDExtensionInterfaceGetProcAddress address, GDExtensionClassLibraryPtr lib, GDExtensionInitialization* init) {
 library = lib;
 get_proc = address;
#define LOAD(field, symbol) field = reinterpret_cast<decltype(field)>(address(symbol)); if (!field) return false
 LOAD(new_nil, "variant_new_nil");
 LOAD(new_copy, "variant_new_copy");
 LOAD(destroy, "variant_destroy");
 LOAD(get_type, "variant_get_type");
 LOAD(ptr_constructor, "variant_get_ptr_constructor");
 LOAD(ptr_destructor, "variant_get_ptr_destructor");
 LOAD(builtin_method, "variant_get_ptr_builtin_method");
 LOAD(name_new, "string_name_new_with_utf8_chars");
 LOAD(string_new, "string_new_with_utf8_chars");
 LOAD(register_class, "classdb_register_extension_class6");
 LOAD(register_method, "classdb_register_extension_class_method");
 LOAD(unregister_class, "classdb_unregister_extension_class");
 LOAD(instance_from_id, "object_get_instance_from_id");
 LOAD(class_method, "classdb_get_method_bind");
 LOAD(ptrcall, "object_method_bind_ptrcall");
 LOAD(class_tag, "classdb_get_class_tag");
 LOAD(cast_object, "object_cast_to");
 LOAD(packed_read, "packed_int64_array_operator_index_const");
 LOAD(packed_write, "packed_byte_array_operator_index");
 GDExtensionInterfaceGetVariantFromTypeConstructor from_type;
 GDExtensionInterfaceGetVariantToTypeConstructor to_type;
 LOAD(from_type, "get_variant_from_type_constructor");
 LOAD(to_type, "get_variant_to_type_constructor");
#undef LOAD
 from_bytes = from_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
 to_ids = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_INT64_ARRAY);
 if (!from_bytes || !to_ids) return false;
 init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
 init->userdata = nullptr;
 init->initialize = initialize;
 init->deinitialize = deinitialize;
 return true;
}
