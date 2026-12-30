extends RefCounted

const Archive = preload("res://systems/native_data/archive_index.gd")
const Loose = preload("res://systems/native_data/loose_index.gd")

# TexLoadRead.TexLocation uses RESID storage kinds. The independent
# CExoKeyTable.Kind input still goes to CX's format race via resource_kind.
const BIF := 1
const ERF := 2
const LOOSE := 3
const NWSYNC := 5

# Return the winning typed location without fetching or decoding its payload.
# Absence is null. An unreadable winner must reach the owning session as an error.
static func find(catalog: RefCounted, name: String, type: int) -> Variant:
	var physical: String = catalog.resolve_resource_alias(name, type)
	var found: Dictionary = catalog._binding(physical, type)
	if found.is_empty(): return null
	var layer: Dictionary = found.layer
	var entry: Dictionary = found.entry
	if not layer.has("serial"): return "Resource has no file location"
	var table: int = layer.serial
	match layer.kind:
		"loose":
			var loose := Loose.new()
			var file := loose.checked_file(entry)
			if file == null: return loose.failure
			file.close()
			return [LOOSE, table, ProjectSettings.globalize_path(entry.path), 0, -1, -1, false, type]
		"nwsync":
			return [NWSYNC, table, physical, 0, -1, -1, false, type,
				layer.source_name, layer.store.native_directory]
		"key", "erf":
			var reader := Archive.new()
			var source: Dictionary = catalog.archive_entry(layer, entry, type, reader)
			if source.is_empty(): return catalog.failure
			var file := reader.checked_file(source.archive)
			if file == null: return reader.failure
			file.close()
			var kind := BIF if layer.kind == "key" else ERF
			var size: int = source.entry.size
			return [kind, table, ProjectSettings.globalize_path(source.archive.path),
				source.entry.offset, size, size, false, type]
	return "Resource has no supported file location"
