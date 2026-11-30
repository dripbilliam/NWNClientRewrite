extends RefCounted

const CacheLease = preload("res://systems/native_storage/nwsync_cache_lease.gd")
const Inventory = preload("res://systems/native_storage/native_storage_inventory.gd")
const Sync = preload("res://systems/native_data/nwsync_store.gd")

class Job:
	extends RefCounted
	var mutex := Mutex.new()
	var cancelled := false
	var processed := 0
	var total := 0

	func abort() -> void:
		mutex.lock()
		cancelled = true
		mutex.unlock()

	func is_aborted() -> bool:
		mutex.lock()
		var value := cancelled
		mutex.unlock()
		return value

	func progress() -> Vector2i:
		mutex.lock()
		var value := Vector2i(processed,total)
		mutex.unlock()
		return value

	func update(done: int, count: int) -> void:
		mutex.lock()
		processed = done
		total = count
		mutex.unlock()

static func cache_root(sources: Dictionary) -> String:
	var cache := str(sources.get("cacheDirectory","")).replace("\\","/").simplify_path().trim_suffix("/")
	var installed := str(sources.get("nativeDirectory","")).replace("\\","/").simplify_path().trim_suffix("/")
	if not cache.is_absolute_path() or cache.nocasecmp_to(installed) == 0: return ""
	var root := DirAccess.open(cache)
	var parent := DirAccess.open(cache.get_base_dir())
	if root == null or parent == null or parent.is_link(cache.get_file()) or root.file_exists("nwsyncmeta.sqlite3"): return ""
	var subdirectories := root.get_directories()
	for name in ["manifests","objects","storage","storage-leases"]:
		if root.is_link(name) or root.file_exists(name): return ""
		if name in subdirectories and DirAccess.open(cache.path_join(name)) == null: return ""
	return cache

static func run(sources: Dictionary, action: String, hashes: Array, job: Job) -> Dictionary:
	if action not in ["delete","housekeeping"]: return {"error":"Unknown NWSync maintenance action."}
	var cache := cache_root(sources)
	if cache.is_empty(): return {"error":"The client NWSync cache is unavailable for maintenance."}
	var access := CacheLease.acquire(cache,true)
	if not access.has("lease"): return access
	var result := delete_manifests(cache,hashes) if action == "delete" else reclaim(cache,sources,job)
	access.lease.release()
	return result

static func delete_manifests(cache: String, hashes: Array) -> Dictionary:
	var manifests := DirAccess.open(cache.path_join("manifests"))
	if manifests == null or hashes.is_empty(): return {"error":"No selected client manifests are available to delete."}
	for hash in hashes:
		if not hash is String or not Sync.valid_hash(hash) or manifests.is_link(hash) or not manifests.file_exists(hash):
			return {"error":"A selected manifest changed. Refresh and select the client downloads again."}
	var records := DirAccess.open(cache.path_join("storage"))
	var deleted := 0
	var failures := 0
	for hash in hashes:
		if manifests.remove(hash) != OK:
			failures += 1
			continue
		deleted += 1
		if records != null:
			var record: String = hash + ".json"
			if records.file_exists(record) and not records.is_link(record): records.remove(record)
	return {"deleted":deleted,"failed":failures}

static func reclaim(cache: String, sources: Dictionary, job: Job) -> Dictionary:
	var inventory := Inventory.read_owned(cache,[],true,job.is_aborted)
	if inventory.get("aborted",false): return {"aborted":true,"reclaimed":0,"removed":0,"failed":0}
	if inventory.has("error"): return {"error":inventory.error}
	var orphans: Dictionary = inventory.orphans
	var protection := Inventory.protect_installed_references(sources,orphans,job.is_aborted)
	if protection.get("aborted",false): return {"aborted":true,"reclaimed":0,"removed":0,"failed":0}
	if protection.has("error"): return protection
	var objects := DirAccess.open(cache.path_join("objects"))
	var total := orphans.size()
	var removed := 0
	var reclaimed := 0
	var failures := 0
	job.update(0,total)
	for hash in orphans:
		if job.is_aborted(): return {"aborted":true,"reclaimed":reclaimed,"removed":removed,"failed":failures}
		if objects != null and not objects.is_link(hash) and objects.remove(hash) == OK:
			reclaimed += int(orphans[hash])
			removed += 1
		else: failures += 1
		job.update(removed + failures,total)
	return {"aborted":false,"reclaimed":reclaimed,"removed":removed,"failed":failures}
