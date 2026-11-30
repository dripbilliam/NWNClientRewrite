extends RefCounted

const LEASE_DIRECTORY := "storage-leases"
var marker := ""

static func owner_confirmed_stopped(pid: int) -> bool:
	if pid == OS.get_process_id(): return false
	if OS.get_name() != "Windows": return not OS.is_process_running(pid)
	# On Windows Godot only tracks processes it created. Cache owners may be
	# the client host or another client, so an unverified owner remains live.
	if not ClassDB.class_exists(&"NwnResourceIndex") or not ClassDB.class_has_method(&"NwnResourceIndex",&"process_liveness"):
		return false
	return ClassDB.class_call_static(&"NwnResourceIndex",&"process_liveness",pid) == 0

static func acquire(cache: String, writing: bool) -> Dictionary:
	if not cache.is_absolute_path(): return {"error":"Client cache path is unavailable."}
	var directory := cache.path_join(LEASE_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(directory) != OK and not DirAccess.dir_exists_absolute(directory):
		return {"error":"Client cache lease directory is unavailable."}
	var access := DirAccess.open(directory)
	if access == null: return {"error":"Client cache lease directory could not be read."}
	var identity := ("%s-%d-" % ["write" if writing else "read",OS.get_process_id()]) + Crypto.new().generate_random_bytes(16).hex_encode()
	if access.make_dir(identity) != OK: return {"error":"Client cache lease could not be created."}
	for other in access.get_directories():
		if other == identity or (not writing and not other.begins_with("write-")): continue
		var pieces := other.split("-")
		if pieces.size() != 3 or pieces[0] not in ["read","write"] or not pieces[1].is_valid_int():
			continue
		var pid := int(pieces[1])
		if pid < 1 or pid > 0x7fffffff or pieces[2].length() != 32 or not pieces[2].is_valid_hex_number(false):
			continue
		if not owner_confirmed_stopped(pid):
			access.remove(identity)
			return {"error":"The client NWSync cache is in use.","busy":true}
		if OS.get_name() == "Windows" and not access.is_link(other):
			access.remove(other)
	var own := new()
	own.marker = directory.path_join(identity)
	return {"lease":own}

func release() -> void:
	if marker.is_empty(): return
	DirAccess.remove_absolute(marker)
	marker = ""

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and not marker.is_empty():
		DirAccess.remove_absolute(marker)
