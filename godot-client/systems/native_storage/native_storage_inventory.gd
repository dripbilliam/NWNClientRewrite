extends RefCounted

const Reader = preload("res://systems/native_data/nwsync_reader.gd")
const Sync = preload("res://systems/native_data/nwsync_store.gd")
const STOCK_ROW_BYTES := 1604
const LIMIT := 1024
const SORT_CHOICES := [[1,112135,"Stale"],[0,112136,"Recent"],[2,112137,"A-Z"],[3,112138,"Z-A"]]
const DEFAULT_SORT := 1

static func read(sources: Dictionary) -> Dictionary:
	var native := str(sources.get("nativeDirectory", ""))
	var helper := str(sources.get("helper", ""))
	var cache := str(sources.get("cacheDirectory", ""))
	var stock := read_stock(native, helper)
	if cache.is_absolute_path():
		for row in stock.rows: row.played = maxi(row.played,timestamp(read_record(cache,row.hash).get("played")))
	var owned := read_owned(cache, stock.rows, true)
	var notes: PackedStringArray = []
	if not str(stock.get("error", "")).is_empty(): notes.append(stock.error)
	if not str(owned.get("error", "")).is_empty(): notes.append(owned.error)
	var reclaimable := int(owned.reclaimable_bytes)
	var candidates: Dictionary = owned.get("orphans",{})
	if not candidates.is_empty():
		var protected := protect_installed_references(sources,candidates)
		reclaimable = sum_sizes(candidates) if protected.is_empty() else -1
		if protected.has("error"): notes.append(protected.error)
	return {"rows":stock.rows + owned.rows,"stock_bytes":stock.bytes,"owned_bytes":owned.bytes,
		"reclaimable_bytes":reclaimable,"notes":notes}

static func read_stock(directory: String, helper: String) -> Dictionary:
	if not directory.is_absolute_path() or not FileAccess.file_exists(directory.path_join("nwsyncmeta.sqlite3")):
		return {"rows":[],"bytes":0}
	var reader := Reader.new()
	if not reader.open(helper, directory):
		return {"rows":[],"bytes":-1,"error":"The installed NWSync content reader is unavailable."}
	var response := reader.request(7, PackedByteArray())
	reader.close()
	if not response.has("bytes"):
		return {"rows":[],"bytes":-1,"error":"Installed NWSync storage could not be read."}
	return decode_stock(response.bytes)

static func decode_stock(bytes: PackedByteArray) -> Dictionary:
	var invalid := {"rows":[],"bytes":-1,"error":"Installed NWSync storage returned invalid metadata."}
	if bytes.size() < 12: return invalid
	var count := int(bytes.decode_u32(0))
	var size := int(bytes.decode_u64(4))
	if count > LIMIT or size < 0 or bytes.size() != 12 + count * STOCK_ROW_BYTES: return invalid
	var rows: Array = []
	var seen: Dictionary = {}
	for index in count:
		var offset := 12 + index * STOCK_ROW_BYTES
		var hash := bytes.slice(offset, offset + 40).get_string_from_ascii()
		var kind := int(bytes.decode_u32(offset + 40))
		var unique := int(bytes.decode_u64(offset + 60))
		if not Sync.valid_hash(hash) or seen.has(hash) or kind not in [0,1] or unique < 0 or unique > size: return invalid
		seen[hash] = true
		var label := display_text(read_text(bytes.slice(offset + 68, offset + 580)))
		rows.append({"hash":hash,"name":label if not label.is_empty() else hash.left(8),
			"origin":display_origin(read_text(bytes.slice(offset + 580, offset + STOCK_ROW_BYTES))),
			"module":kind==1,"created":timestamp(bytes.decode_u64(offset+44)),"played":timestamp(bytes.decode_u64(offset+52)),"played_known":true,
			"store":"stock","unique_bytes":unique})
	return {"rows":rows,"bytes":size}

static func read_owned(directory: String, stock_rows: Array, collect_orphans: bool=false, cancel: Callable=Callable()) -> Dictionary:
	if not directory.is_absolute_path(): return {"rows":[],"bytes":0,"reclaimable_bytes":0}
	var manifest_dir := directory.path_join("manifests")
	var manifests := DirAccess.open(manifest_dir)
	var stock_by_hash: Dictionary = {}
	for row in stock_rows: stock_by_hash[row.hash] = row
	var rows: Array = []
	var owners: Dictionary = {}
	var unreadable := false
	for hash in manifests.get_files() if manifests != null else PackedStringArray():
		if cancel.is_valid() and cancel.call(): return {"aborted":true}
		if not Sync.valid_hash(hash): continue
		if rows.size() >= LIMIT:
			return {"rows":[],"bytes":-1,"reclaimable_bytes":-1,"error":"Client NWSync storage exceeds the supported manifest count."}
		if manifests.is_link(hash):
			unreadable = true
			continue
		var manifest_path := manifest_dir.path_join(hash)
		var file := FileAccess.open(manifest_path, FileAccess.READ)
		if file == null or file.get_length() > Sync.MANIFEST_LIMIT:
			unreadable = true
			continue
		var decoded := Sync.decode_manifest(file.get_buffer(file.get_length()), hash)
		if decoded.has("error"):
			unreadable = true
			continue
		for entry in decoded.entries.values():
			if not owners.has(entry.hash): owners[entry.hash] = rows.size()
			elif owners[entry.hash] != rows.size(): owners[entry.hash] = -1
		var info := read_record(directory, hash)
		var inherited: Dictionary = stock_by_hash.get(hash, {})
		var name := display_text(str(info.get("name","")))
		if name.is_empty(): name = str(inherited.get("name",hash))
		var origin := display_origin(str(info.get("origin","")))
		if origin.is_empty(): origin = str(inherited.get("origin",""))
		var played: Variant = info.get("played")
		rows.append({"hash":hash,"name":name if not name.is_empty() else hash,"origin":origin,
			"module":bool(inherited.get("module", false)),"store":"client","created":0,
			"played":timestamp(played),"played_known":valid_timestamp(played),"unique_bytes":0})
	var total := 0
	var reclaimable := 0
	var orphans: Dictionary = {}
	var object_dir := directory.path_join("objects")
	var objects := DirAccess.open(object_dir)
	for hash in objects.get_files() if objects != null else PackedStringArray():
		if cancel.is_valid() and cancel.call(): return {"aborted":true}
		if not Sync.valid_hash(hash): continue
		if objects.is_link(hash):
			unreadable = true
			continue
		var file := FileAccess.open(object_dir.path_join(hash), FileAccess.READ)
		if file == null:
			unreadable = true
			continue
		var length := file.get_length()
		total += length
		var index := int(owners.get(hash, -1))
		if index >= 0: rows[index].unique_bytes += length
		if not owners.has(hash):
			reclaimable += length
			if collect_orphans: orphans[hash] = length
	# A skipped manifest may also reference blobs attributed to another row.
	if unreadable:
		for row in rows: row.unique_bytes = -1
		return {"rows":rows,"bytes":-1,"reclaimable_bytes":-1,"error":"Some client NWSync storage entries could not be read."}
	return {"rows":rows,"bytes":total,"reclaimable_bytes":reclaimable,"orphans":orphans}

static func protect_installed_references(sources: Dictionary, candidates: Dictionary, cancel: Callable=Callable()) -> Dictionary:
	var native := str(sources.get("nativeDirectory",""))
	if candidates.is_empty() or not native.is_absolute_path() or not FileAccess.file_exists(native.path_join("nwsyncmeta.sqlite3")):
		return {}
	var reader := Reader.new()
	if not reader.open(str(sources.get("helper","")), native):
		return {"error":"Installed NWSync references could not be verified."}
	var result := restrict_candidates(reader,candidates,cancel)
	reader.close()
	return result

static func restrict_candidates(reader: Reader, candidates: Dictionary, cancel: Callable) -> Dictionary:
	var invalid := {"error":"Installed NWSync references could not be verified."}
	var response := reader.request(5,PackedByteArray())
	var index: PackedByteArray = response.get("bytes",PackedByteArray())
	if index.size() < 4: return invalid
	var count := int(index.decode_u32(0))
	if count > LIMIT or index.size() != 4 + count * 552: return invalid
	for row in count:
		if cancel.is_valid() and cancel.call(): return {"aborted":true}
		var offset := 4 + row * 552
		var identifier := index.slice(offset,offset+40).get_string_from_ascii()
		if not Sync.valid_hash(identifier): return invalid
		response = reader.request(1,identifier.to_ascii_buffer())
		var bytes: PackedByteArray = response.get("bytes",PackedByteArray())
		if bytes.size() == 4 and bytes.decode_u32(0) == 0: continue
		var catalog := Sync.decode_installed_manifest(bytes)
		if catalog.has("error"): return invalid
		for entry in catalog.entries.values(): candidates.erase(entry.hash)
		if candidates.is_empty(): break
	return {}

static func sum_sizes(sizes: Dictionary) -> int:
	var total := 0
	for value in sizes.values(): total += int(value)
	return total

static func read_record(directory: String, hash: String) -> Dictionary:
	var file := FileAccess.open(directory.path_join("storage").path_join(hash+".json"), FileAccess.READ)
	if file == null or file.get_length() > 8192: return {}
	var record: Variant = JSON.parse_string(file.get_as_text())
	return record if record is Dictionary and record.get("version") == 1 else {}

static func timestamp(value: Variant) -> int:
	return int(value) if valid_timestamp(value) else 0

static func valid_timestamp(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value) and value >= 0 and value <= 0xffffffff

static func read_text(bytes: PackedByteArray) -> String:
	var end := bytes.find(0)
	return bytes.slice(0, end if end >= 0 else bytes.size()).get_string_from_utf8()

static func display_text(value: String) -> String:
	return value.replace("\n"," ").replace("\r"," ").replace("\t"," ").strip_edges()

static func display_origin(value: String) -> String:
	# Strip credentials, the scheme and URL suffixes before showing cache metadata.
	var text := display_text(value).get_slice("?",0).get_slice("#",0)
	if text.contains("://"): text = text.split("://", true, 1)[1]
	var path_start := text.find("/")
	var authority := text.substr(0, path_start) if path_start >= 0 else text
	return authority.get_slice("@", authority.get_slice_count("@")-1) + (text.substr(path_start) if path_start >= 0 else "")

static func visible_rows(rows: Array, modules: bool, servers: bool, sort: int) -> Array:
	var result := rows.filter(func(row): return modules if row.module else servers)
	result.sort_custom(func(a,b):
		if sort in [0,1] and a.played != b.played: return a.played > b.played if sort == 0 else a.played < b.played
		if sort in [2,3] and a.name != b.name: return a.name < b.name if sort == 2 else a.name > b.name
		# The native comparator treats equal primary keys as equal. Retain the
		# native pre-sort query order and resolve exact ties by stable identity.
		if a.played != b.played: return a.played < b.played
		if a.created != b.created: return a.created > b.created
		if a.hash != b.hash: return a.hash < b.hash
		return a.store < b.store)
	return result
