extends RefCounted
# Index selected local directories without reading their resource payloads.
# Reads use the inventoried filename, never a path supplied by a resource name.
const Extensions=preload("res://systems/native_data/resource_extensions.gd")
const TYPES=Extensions.TYPES
const LIMIT:=256*1024*1024
const Residency=preload("res://systems/native_data/resource_residency.gd")
var failure:=""
var index_identity:=""
func scan(directory: String, types: Array=[], profile_safe: bool=false) -> Dictionary:
	failure=""
	if not directory.is_absolute_path(): failure="Loose resources require an absolute selected directory"; return {}
	var root:=directory.simplify_path(); var folder:=DirAccess.open(root)
	if folder==null:
		if DirAccess.dir_exists_absolute(root): failure="Loose resource directory cannot be read"; return {}
		return {"entries":{},"directory":root}
	var names:=folder.get_files()
	if names.size()>(65536 if profile_safe else 1000000): failure="Loose resource directory exceeds bound"; return {}
	if profile_safe:
		if not profile_path_safe(root): failure="Mod profile directory has changed"; return {}
		var ordinary_names := PackedStringArray()
		for filename in names:
			if not folder.is_link(filename): ordinary_names.append(filename)
		names=ordinary_names
	var scope: Array=[root,types,Extensions.REVISION]
	if profile_safe: scope.append(true)
	var cached:=Residency.index("loose-directory",scope,[var_to_bytes(names)],func():
		return {"value":scan_names(root,names,types,profile_safe),"error":""})
	index_identity=str(cached.identity)
	return cached.value
static func profile_path_safe(path: String) -> bool:
	var directory := DirAccess.open(path.get_base_dir())
	return directory!=null and not directory.is_link(path.get_file())

func scan_names(root: String,names: PackedStringArray,types: Array,profile_safe: bool=false) -> Dictionary:
	var entries: Dictionary={}
	for filename in names:
		var extension:=filename.get_extension().to_lower(); var type:=int(TYPES.get(extension,-1))
		if type<0 or not types.is_empty() and not types.has(type): continue
		var name:=filename.get_basename().to_lower()
		if name.is_empty(): continue
		var path:=root.path_join(filename)
		# Like the original GetDirectoryList/AddDirectoryContents path, index
		# names/types in one directory pass. Stat actual payloads on demand;
		# unused override files must not each cost another filesystem query.
		var entry := {"path":path,"type":type}
		if profile_safe: entry.profile_safe=true
		entries[name+":"+str(type)]=entry
	return {"entries":entries,"directory":root}
var opened_modified: int
func checked_file(entry: Dictionary) -> FileAccess:
	failure=""
	var path:=str(entry.path)
	if entry.get("profile_safe",false) and (not profile_path_safe(path) or not profile_path_safe(path.get_base_dir())):
		failure="Mod profile resource has changed"; return null
	var modified:=FileAccess.get_modified_time(path)
	if entry.has("modified") and modified!=int(entry.modified): failure="Selected loose resource was removed or changed"; return null
	var file:=FileAccess.open(path,FileAccess.READ)
	if file==null or file.get_length()>LIMIT: failure="Selected loose resource is unavailable or exceeds bound"; return null
	opened_modified = modified
	return file
func payload(entry: Dictionary) -> PackedByteArray:
	var file := checked_file(entry)
	if file == null: return PackedByteArray()
	var path := str(entry.path)
	var modified := opened_modified
	var size:=file.get_length(); var bytes:=file.get_buffer(size)
	if bytes.size()!=size or FileAccess.get_modified_time(path)!=modified: failure="Selected loose resource changed during read"; return PackedByteArray()
	return bytes
