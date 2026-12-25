// The catalog owns the location until this synchronous copy. No engine
// pointer, borrowed string or file handle is sent to a CX worker.
int texture_file(const char* name, int type_id, TextureFile* out, char* path, int capacity) noexcept {
 if (!out || !path || capacity <= 0 || type_id < 0 || type_id > UINT16_MAX) return -1;
 return with_catalog(name, [&](Variant& resource) {
  Variant type(static_cast<int64_t>(type_id));
  GDExtensionConstVariantPtr args[] = {resource.data, type.data};
  Variant row(*catalog, "texture_location", args, 2);
  if (type_of(row.data) == GDEXTENSION_VARIANT_TYPE_NIL) return 0;
  if (type_of(row.data) == GDEXTENSION_VARIANT_TYPE_STRING) throw std::runtime_error(Text(row.data).bytes());
  if (type_of(row.data) != GDEXTENSION_VARIANT_TYPE_ARRAY || Variant(row, "size", nullptr, 0).integer() != 8)
   throw std::runtime_error("Expected CX texture location fields");
  Variant kind(row, 0), table(row, 1), file(row, 2), offset(row, 3);
  Variant stored(row, 4), plain(row, 5), compressed(row, 6), resource_type(row, 7);
  if (type_of(file.data) != GDEXTENSION_VARIANT_TYPE_STRING || type_of(compressed.data) != GDEXTENSION_VARIANT_TYPE_BOOL ||
      kind.integer() < 1 || kind.integer() > UINT8_MAX || table.integer() < 0 || table.integer() > UINT32_MAX ||
      offset.integer() < 0 || stored.integer() < -1 || stored.integer() > INT32_MAX ||
      plain.integer() < -1 || plain.integer() > INT32_MAX || resource_type.integer() != type_id)
   throw std::runtime_error("Invalid CX texture location");
  const auto text = Text(file.data).bytes();
  if (text.empty() || text.size() >= static_cast<size_t>(capacity) || text.find('\0') != std::string::npos)
   throw std::runtime_error("Invalid CX texture path");
  std::memcpy(path, text.c_str(), text.size() + 1);
  *out = {static_cast<int>(kind.integer()), static_cast<uint32_t>(table.integer()), offset.integer(),
          static_cast<int>(stored.integer()), static_cast<int>(plain.integer()), booleanize(compressed.data) ? 1 : 0,
          type_id};
  return static_cast<int>(text.size());
 });
}
