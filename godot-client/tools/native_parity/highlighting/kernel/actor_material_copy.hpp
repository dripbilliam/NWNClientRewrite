#pragma once

// Included by the private highlight extension after the Variant helpers.
// Enumerating a ShaderMaterial can populate and normalize its own uniforms.
// The caller supplies that exact reflected list, once, inside its copy guard.
namespace nwn_actor_material_copy {
constexpr int64_t storage_usage = 2;
constexpr size_t max_properties = 256;

GDExtensionMethodBindPtr read_property, write_property;
GDExtensionVariantGetInternalPtrFunc array_value, integer_value,
    name_value, string_value;
GDExtensionPtrOperatorEvaluator names_equal;
GDExtensionPtrBuiltInMethod name_starts_with;
GDExtensionPtrConstructor copy_name, name_from_string;
GDExtensionPtrDestructor destroy_name;
void* material_tag;

struct PropertyNames {
    alignas(8) uint8_t values[max_properties][8];
    size_t count = 0;
    ~PropertyNames() {
        for (size_t index = 0; index < count; ++index) destroy_name(values[index]);
    }

    void append(GDExtensionConstTypePtr value, GDExtensionPtrConstructor convert) {
        const GDExtensionConstTypePtr arguments[] = {value};
        convert(values[count++], arguments);
    }

    void skip_last() {
        destroy_name(values[--count]);
    }
};

bool equal_name(GDExtensionConstTypePtr first, GDExtensionConstTypePtr second) {
    GDExtensionBool equal = 0;
    names_equal(first, second, &equal);
    return equal != 0;
}

bool select_properties(GDExtensionConstVariantPtr reflected,
    PropertyNames& names) {
    const auto array = array_value(const_cast<void*>(reflected));
    GDExtensionInt count = 0;
    lengths[GDEXTENSION_VARIANT_TYPE_ARRAY](array, nullptr, &count, 0);
    if (count < 0 || count > static_cast<int64_t>(max_properties)) return false;

    const auto usage_key = Var::text("usage");
    const auto name_key = Var::text("name");
    auto prefix = Var::text("actor_");
    const GDExtensionConstTypePtr prefix_args[] = {string_value(prefix.raw)};
    const Name script("script"), path("resource_path"), name("resource_name");
    for (GDExtensionInt index = 0; index < count; ++index) {
        const auto row = array_read(array, index);
        if (!row || get_type(row) != GDEXTENSION_VARIANT_TYPE_DICTIONARY) return false;
        auto usage = read_key(row, usage_key);
        if (get_type(usage.raw) != GDEXTENSION_VARIANT_TYPE_INT) return false;
        if ((*static_cast<const int64_t*>(integer_value(usage.raw)) & storage_usage) == 0)
            continue;

        auto name_entry = read_key(row, name_key);
        const auto property = name_entry.raw;
        const auto kind = get_type(property);
        if (kind == GDEXTENSION_VARIANT_TYPE_STRING_NAME) {
            names.append(name_value(property), copy_name);
        } else if (kind == GDEXTENSION_VARIANT_TYPE_STRING) {
            names.append(string_value(property), name_from_string);
        } else {
            return false;
        }
        const auto selected = names.values[names.count - 1];
        GDExtensionBool actor = 0;
        name_starts_with(selected, prefix_args, &actor, 1);
        if (actor || equal_name(selected, script.raw) || equal_name(selected, path.raw) ||
            equal_name(selected, name.raw))
            names.skip_last();
    }
    return true;
}

bool copy_properties(const GDExtensionConstVariantPtr* args, GDExtensionInt argc) {
    if (std::this_thread::get_id() != scene_thread || argc != 3 ||
        get_type(args[0]) != GDEXTENSION_VARIANT_TYPE_OBJECT ||
        get_type(args[1]) != GDEXTENSION_VARIANT_TYPE_OBJECT ||
        get_type(args[2]) != GDEXTENSION_VARIANT_TYPE_ARRAY)
        return false;

    GDExtensionObjectPtr source = nullptr, target = nullptr;
    to[GDEXTENSION_VARIANT_TYPE_OBJECT](&source, const_cast<void*>(args[0]));
    to[GDEXTENSION_VARIANT_TYPE_OBJECT](&target, const_cast<void*>(args[1]));
    if (!source || !target || source == target ||
        !cast_object(source, material_tag) || !cast_object(target, material_tag))
        return false;

    PropertyNames names;
    if (!select_properties(args[2], names)) return false;

    // Preflight can reject the whole batch only before the first setter. Keep
    // getter/setter order interleaved because a setter can affect later values.
    Var value;
    for (size_t index = 0; index < names.count; ++index) {
        const GDExtensionConstTypePtr arguments[] = {names.values[index], value.raw};
        ptrcall(read_property, source, arguments, value.raw);
        ptrcall(write_property, target, arguments, nullptr);
    }
    return true;
}

void invoke(void*, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
    GDExtensionInt argc, GDExtensionVariantPtr result, GDExtensionCallError* error) {
    error->error = GDEXTENSION_CALL_OK;
    auto copied = static_cast<GDExtensionBool>(copy_properties(args, argc));
    from[GDEXTENSION_VARIANT_TYPE_BOOL](result, &copied);
}

template<class BuildProperty>
void register_method_if_available(const Name& owner, const BuildProperty& property,
    GDExtensionInterfaceGetProcAddress api) {
    const auto internal = reinterpret_cast<GDExtensionInterfaceGetVariantGetInternalPtrFunc>(
        api("variant_get_ptr_internal_getter"));
    const auto evaluator = reinterpret_cast<GDExtensionInterfaceVariantGetPtrOperatorEvaluator>(
        api("variant_get_ptr_operator_evaluator"));
    if (!internal || !evaluator) return;

    array_value = internal(GDEXTENSION_VARIANT_TYPE_ARRAY);
    integer_value = internal(GDEXTENSION_VARIANT_TYPE_INT);
    name_value = internal(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    string_value = internal(GDEXTENSION_VARIANT_TYPE_STRING);
    names_equal = evaluator(GDEXTENSION_VARIANT_OP_EQUAL,
        GDEXTENSION_VARIANT_TYPE_STRING_NAME, GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    copy_name = get_constructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME, 1);
    name_from_string = get_constructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME, 2);
    destroy_name = get_destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME);
    const Name starts_with("begins_with");
    name_starts_with = get_method(GDEXTENSION_VARIANT_TYPE_STRING_NAME, starts_with.raw, 2566493496);

    const Name object("Object"), get("get"), set("set");
    Name material("Material");
    read_property = class_method(object.raw, get.raw, 2760726917);
    write_property = class_method(object.raw, set.raw, 3776071444);
    material_tag = class_tag(material.raw);
    if (!array_value || !integer_value || !name_value || !string_value ||
        !names_equal || !copy_name || !name_from_string || !destroy_name || !name_starts_with ||
        !read_property || !write_property || !material_tag)
        return;

    Name method("copy_actor_material_storage"), source("source"), target("target"),
        reflected("reflected"), empty("");
    auto returns = property(GDEXTENSION_VARIANT_TYPE_BOOL, empty);
    GDExtensionPropertyInfo arguments[] = {
        property(GDEXTENSION_VARIANT_TYPE_OBJECT, source),
        property(GDEXTENSION_VARIANT_TYPE_OBJECT, target),
        property(GDEXTENSION_VARIANT_TYPE_ARRAY, reflected)
    };
    arguments[0].class_name = material.raw;
    arguments[1].class_name = material.raw;
    GDExtensionClassMethodArgumentMetadata metadata[3]{};
    GDExtensionClassMethodInfo method_info{};
    method_info.name = method.raw;
    method_info.call_func = invoke;
    method_info.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
    method_info.has_return_value = true;
    method_info.return_value_info = &returns;
    method_info.argument_count = 3;
    method_info.arguments_info = arguments;
    method_info.arguments_metadata = metadata;
    register_method(library, owner.raw, &method_info);
}
} // namespace nwn_actor_material_copy