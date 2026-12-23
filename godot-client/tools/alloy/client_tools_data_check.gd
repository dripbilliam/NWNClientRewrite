extends SceneTree

# The detached Client Tools owner has no renderer, file picker or transport.
# Only disposable preferences under the repo cache are ever queued here.
const Tools = preload("res://tools/alloy/cx_client_tools.gd")
const CHARACTER := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

var _folder := ""
var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(ok: bool, reason: String) -> bool:
	if not ok:
		_failed = true
		printerr("Client Tools data: " + reason)
	return ok

func _data(panel) -> Dictionary:
	var payload: Variant = JSON.parse_string(panel._data())
	if not _expect(payload is Dictionary and payload.get("tools") is Dictionary, "missing tools fields"): return {}
	return payload.tools

func _record(path: String) -> Dictionary:
	if not _expect(FileAccess.file_exists(path), "missing " + path.get_file()): return {}
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not _expect(doc is Dictionary, "invalid " + path.get_file()): return {}
	return doc

func _seed(panel) -> bool:
	var render := ConfigFile.new()
	render.set_value("rendering", "gamma", 1.25)
	render.set_value("isolated", "omitted", "fixture-only")
	var layout := ConfigFile.new()
	layout.set_value("positions", "inventory", Vector2(10, 20))
	layout.set_value("Keymapping", "Action70", "65")
	var render_path := _folder.path_join("render.cfg")
	var layout_path := _folder.path_join("layout.cfg")
	if not _expect(render.save(render_path) == OK and layout.save(layout_path) == OK, "fixture configuration"): return false
	panel.setup(render_path, layout_path)
	var hud = panel.transfer_store.hud
	var profile := {"windows":{"inventory":{"position":Vector2(0.25, 0.5), "visible":true}}, "character_height":350.0}
	return _expect(hud.remember_character(CHARACTER, "Trial") and hud.save_profiles(CHARACTER, {"Compact":profile}), "fixture HUD layout")

func _portable(panel) -> bool:
	panel.refresh_targets()
	panel._reset_preview()
	var data := _data(panel)
	if not _expect(data.targets.size() == 2 and data.target == 0 and data.canImport and data.canExport
		and not data.canApply and not data.canCancel and not data.canRollback, "initial transfer state"): return false
	var path := _folder.path_join("bundle.json")
	var pending := _folder.path_join("layout.portable-preferences.pending.json")
	var backup := _folder.path_join("layout.portable-preferences.backup.json")
	panel._export_file(path)
	var plain := _record(path)
	if not _expect(plain.get("settings") == {"rendering/gamma":1.25} and plain.get("hud_layouts") == {}
		and plain.get("layout", {}).get("Keymapping/Action70") == "65"
		and plain.get("layout", {}).get("positions/inventory") == [10.0, 20.0], "settings-only export scope"): return false
	panel._change_target(1)
	panel._export_file(path)
	var bundle := _record(path)
	if not _expect(_data(panel).target == 1 and bundle.get("hud_layouts", {}).has("Compact")
		and not JSON.stringify(bundle).contains(CHARACTER), "named HUD export or identity disclosure"): return false
	panel._review_file(path)
	panel._schedule()
	_expect(not _data(panel).canApply and not FileAccess.file_exists(pending), "unchanged bundle queued")
	var store = panel.transfer_store
	bundle.settings["rendering/gamma"] = 99.0
	if not _expect(store.store_text(path, JSON.stringify(bundle)) == OK, "invalid bundle fixture"): return false
	panel._review_file(path)
	panel._schedule()
	data = _data(panel)
	_expect(not data.canApply and data.preview.is_empty() and not data.status.is_empty()
		and not FileAccess.file_exists(pending), "out-of-range preference accepted")
	bundle.settings["rendering/gamma"] = 2.0
	bundle.layout["Keymapping/Action70"] = "66"
	bundle.hud_layouts.Compact.character_height = 375.0
	if not _expect(store.store_text(path, JSON.stringify(bundle)) == OK, "changed bundle fixture"): return false
	panel._review_file(path)
	panel._change_target(0)
	data = _data(panel)
	_expect(data.canApply and data.preview.contains("rendering/gamma") and data.preview.contains("Keymapping/Action70")
		and not data.preview.contains("Compact"), "settings-only review leaked named layout")
	panel._change_target(1)
	data = _data(panel)
	_expect(data.canApply and data.preview.contains("Compact"), "target change failed to recompute HUD preview")
	panel._schedule()
	var queued := _record(pending)
	data = _data(panel)
	var requested: Dictionary = queued.get("values", {})
	_expect(data.canCancel and not data.canApply and queued.get("character") == CHARACTER
		and queued.get("replace_layouts") == false and requested.get("settings") == {"rendering/gamma":2.0}
		and requested.get("layout", {}).get("Keymapping/Action70") == "66"
		and requested.get("hud_layouts", {}).get("Compact", {}).get("character_height") == 375.0, "import queue contents")
	panel._review_file(path)
	panel._schedule()
	_expect(not _data(panel).canApply and _record(pending) == queued, "pending import overwritten")
	panel._cancel_queue()
	_expect(not FileAccess.file_exists(pending) and not _data(panel).canCancel, "import cancellation")
	panel._review_rollback()
	_expect(not _data(panel).canApply and not _data(panel).canRollback, "missing backup accepted")
	var prior := {"version":1, "id":"b".repeat(64), "character":"", "replace_layouts":true,
		"values":{"settings":{"rendering/gamma":0.75}, "layout":{}, "hud_layouts":{}}}
	if not _expect(store.store_text(backup, JSON.stringify(prior)) == OK, "rollback fixture"): return false
	panel._review_rollback()
	data = _data(panel)
	_expect(data.canRollback and data.canApply and data.preview.contains("rendering/gamma"), "rollback review")
	panel._schedule()
	queued = _record(pending)
	_expect(queued.get("replace_layouts") == true and queued.get("character") == ""
		and queued.get("values") == prior["values"] and _data(panel).canCancel, "rollback queue contents")
	panel._cancel_queue()
	panel._reset_preview()
	data = _data(panel)
	return _expect(not FileAccess.file_exists(pending) and data.canRollback and not data.canApply
		and not data.canCancel and data.preview.is_empty(), "rollback cancellation or stale preview")

func _profiles() -> Dictionary:
	return {"active":"profile-one", "profiles":[{"id":"profile-one", "name":"Trial", "order":["base"]}],
		"available":[{"id":"base", "name":"Core", "kind":"hak", "requires":[], "enabledByDefault":true},
			{"id":"extra", "name":"Expansion", "kind":"hak", "requires":["base"], "enabledByDefault":false}],
		"issues":[{"sourceId":"extra", "message":"Trial issue"}], "conflictCount":1, "conflictsTruncated":false,
		"conflicts":[{"resRef":"trial_icon", "type":3, "winner":{"name":"Core"},
			"candidates":[{"name":"Core"}, {"name":"Expansion"}]}]}

func _profiles_reply(request_id: int) -> Dictionary:
	return {"kind":"mod-profiles-result", "requestId":request_id, "result":_profiles()}

func _mods(panel) -> bool:
	var editor = panel.mods
	var requests: Array[Dictionary] = []
	editor.request.connect(func(message: Dictionary): requests.append(message.duplicate(true)))
	editor.request_profiles()
	editor.request_profiles()
	if not _expect(requests.size() == 1 and requests[0].kind == "mod-profiles-list" and requests[0].value == {}
		and _data(panel).mods.busy, "duplicate or missing profile request"): return false
	var first: int = requests[0].requestId
	editor.receive(_profiles_reply(first + 1))
	_expect(editor.data().busy, "unrelated reply completed profile load")
	editor.receive(_profiles_reply(first))
	var state: Dictionary = _data(panel).mods
	_expect(not state.busy and state.profiles == ["Original", "Trial"] and state.profile == 1
		and state.available == ["Expansion"] and state.ordered == ["Core"]
		and state.details.contains("Trial issue") and state.details.contains("trial_icon"), "source labels or conflict report")
	var previous: int = editor.data().revision
	editor.action("@available", {"index":0, "revision":previous})
	_expect(editor.data().left == 0 and editor.data().status.contains("Core"), "dependency description")
	editor.action("@enable", previous)
	_expect(editor.data().ordered == ["Core"], "stale enable accepted")
	editor.action("@enable", editor.data().revision)
	editor.receive(_profiles_reply(first))
	_expect(editor.data().ordered == ["Core", "Expansion"] and editor.data().left == -1, "enable or duplicate response")
	editor.action("@ordered", {"index":1, "revision":editor.data().revision})
	editor.action("@raise", editor.data().revision)
	_expect(editor.data().ordered == ["Expansion", "Core"] and editor.data().right == 0, "load order edit")
	editor.action("@modSave", editor.data().revision)
	editor.action("@original", editor.data().revision)
	if not _expect(requests.size() == 2 and requests[1].kind == "mod-profiles-save" and editor.data().busy
		and requests[1].value.active == "profile-one" and requests[1].value.profiles[0].order == ["extra", "base"],
		"saved order or duplicate pending request"): return false
	editor.close()
	var closed: Dictionary = editor.data()
	editor.receive(_profiles_reply(requests[1].requestId))
	_expect(editor.data() == closed, "save reply admitted after close")
	editor.request_profiles()
	if not _expect(requests.size() == 3 and requests[2].requestId != requests[1].requestId, "reopened request identity"): return false
	editor.receive(_profiles_reply(requests[1].requestId))
	_expect(editor.data().busy, "stale response after reopen")
	editor.receive(_profiles_reply(requests[2].requestId))
	editor.action("@name", "  Copy  ")
	editor.action("@new", editor.data().revision)
	editor.action("@ordered", {"index":0, "revision":editor.data().revision})
	editor.action("@disable", editor.data().revision)
	editor.action("@name", "Renamed")
	editor.action("@rename", editor.data().revision)
	_expect(editor.data().profiles == ["Original", "Trial", "Renamed"] and editor.data().ordered.is_empty(),
		"isolated profile creation and editing")
	editor.action("@profile", {"index":0, "revision":editor.data().revision})
	editor.action("@ordered", {"index":0, "revision":editor.data().revision})
	editor.action("@disable", editor.data().revision)
	_expect(editor.data().ordered == ["Core"], "original resource order was editable")
	editor.action("@original", editor.data().revision)
	if not _expect(requests.size() == 4 and requests[3].kind == "mod-profiles-save" and requests[3].value.active == ""
		and requests[3].value.profiles[0].order == ["base"] and requests[3].value.profiles[1].order == [],
		"original profile request"): return false
	editor.receive({"kind":"mod-profiles-result", "requestId":requests[3].requestId, "error":"Trial rejection"})
	_expect(not editor.data().busy and editor.data().status.contains("Trial rejection"), "save rejection not surfaced")
	editor.close()
	return true

func _run() -> void:
	var base := ProjectSettings.globalize_path("res://../.cache/alloy-host").simplify_path()
	_folder = base.path_join("client-tools-check-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DisplayServer.get_name() != "headless" or DirAccess.make_dir_recursive_absolute(base) != OK \
			or DirAccess.make_dir_absolute(_folder) != OK:
		printerr("Client Tools check requires headless mode and a fresh repository cache folder")
		quit(1)
		return
	var panel := Tools.new()
	var inputs := ["render.cfg", "layout.cfg", "layout.hud-profiles.cfg"]
	if _expect(_seed(panel), "fixture setup"):
		var original := {}
		for name: String in inputs:
			original[name] = FileAccess.get_file_as_bytes(_folder.path_join(name))
		_expect(_portable(panel), "portable checks incomplete")
		_expect(_mods(panel), "mod profile checks incomplete")
		for name: String in inputs:
			_expect(FileAccess.get_file_as_bytes(_folder.path_join(name)) == original[name], "live fixture changed " + name)
	panel.free()
	for name: String in inputs + ["bundle.json", "layout.portable-preferences.pending.json", "layout.portable-preferences.backup.json"]:
		var path := _folder.path_join(name)
		if FileAccess.file_exists(path): _expect(DirAccess.remove_absolute(path) == OK, "test file cleanup")
	_expect(DirAccess.remove_absolute(_folder) == OK, "private folder cleanup")
	if not _failed: print("Alloy client tools data verified")
	quit(1 if _failed else 0)
