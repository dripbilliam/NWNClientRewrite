// Borrow one catalog-owned Array during CX's request. The receiver copies
// each UTF-8 name before the next Variant is visited.
int resource_names(int type_id, void* context, NameSink receive) noexcept {
 if (!context || !receive || type_id < 0 || type_id > UINT16_MAX) return -1;
 return with_catalog_access("resource_names", [&]() {
  Variant type(static_cast<int64_t>(type_id));
  GDExtensionConstVariantPtr args[] = {type.data};
  Variant names(*catalog, "resource_names", args, 1);
  if (type_of(names.data) != GDEXTENSION_VARIANT_TYPE_ARRAY)
   throw std::runtime_error("Expected a resource name array");
  const auto count = Variant(names, "size", nullptr, 0).integer();
  if (count < 0 || count > INT32_MAX) return -1;
  for (int i = 0; i < count; ++i) {
   Variant name(names, i);
   if (type_of(name.data) != GDEXTENSION_VARIANT_TYPE_STRING) return -1;
   const auto bytes = Text(name.data).bytes();
   if (bytes.empty() || bytes.size() > INT32_MAX || bytes.find('\0') != std::string::npos ||
       !receive(context, bytes.data(), static_cast<int>(bytes.size()))) return -1;
  }
  return static_cast<int>(count);
 });
}
