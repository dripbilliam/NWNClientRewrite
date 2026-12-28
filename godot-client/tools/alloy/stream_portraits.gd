extends RefCounted

# Both functional checks use the same installed texture requests.
static func installed(catalog) -> PackedStringArray:
	var names := PackedStringArray()
	for name in catalog.resource_names(3):
		var key := str(name).to_lower()
		if not key.begins_with("po_") or not key.ends_with("s") or key.contains(","): continue
		if not catalog.has_installed_archive_binding(key, catalog.raster_type(key)): continue
		names.append(key)
		if names.size() == 1024: break
	return names
