extends RefCounted

const Schema = preload("res://systems/native_data/portable_preferences_schema.gd")
const Hud = preload("res://systems/native_data/hud_layout_profile.gd")
const FORMAT := "nwnanalog-portable-preferences"
const VERSION := 1
const MAX_BYTES := 512 * 1024
const CONFIG_GROUPS := ["settings", "layout"]
const VALUE_GROUPS := ["settings", "layout", "hud_layouts"]
# Validate older bundles and backups without restoring or exporting retired options.
const RETIRED_SETTINGS := {
	"graphics.particles/edge-quality": ["int", 0, 4],
	"graphics.volumetric-lighting/quality": ["int", 0, 4],
	"graphics.volumetric-lighting/alloy-lamp-glow": ["num", 0, 4],
	"graphics.volumetric-lighting/lamp-glow": ["num", 0, 4],
}

var paths: Dictionary = {}
var prefix := ""
var hud := Hud.new()

func configure(render_path: String, layout_path: String) -> void:
	paths = {"settings":render_path, "layout":layout_path}
	prefix = "" if layout_path.is_empty() else layout_path.get_basename() + ".portable-preferences"
	hud.configure(layout_path)

static func activate_pending(render_path: String, layout_path: String) -> Dictionary:
	var owner = load("res://systems/native_data/portable_preferences.gd").new()
	owner.configure(render_path, layout_path)
	return owner.apply_pending()

func available() -> bool:
	return not prefix.is_empty() and not str(paths.get("settings", "")).is_empty() \
		and not str(paths.get("layout", "")).is_empty() \
		and ProjectSettings.globalize_path(paths.settings) != ProjectSettings.globalize_path(paths.layout)

func pending() -> bool:
	return available() and FileAccess.file_exists(prefix + ".pending.json")

func has_backup() -> bool:
	if not available(): return false
	var backup := _read_record(prefix + ".backup.json")
	return _record_valid(backup, true)

func last_result() -> Dictionary:
	return _read_record(prefix + ".status.json") if available() else {}

func _parse(source: String) -> Dictionary:
	if source.is_empty() or source.to_utf8_buffer().size() > MAX_BYTES: return {}
	var decoder := JSON.new()
	if decoder.parse(source) != OK or not decoder.data is Dictionary: return {}
	return decoder.data

func _read_record(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES: return {}
	return _parse(file.get_as_text())

func _temp_path(path: String) -> String:
	return "%s.%d.%d.tmp" % [ProjectSettings.globalize_path(path), OS.get_process_id(), Time.get_ticks_usec()]

func store_text(path: String, content: String) -> Error:
	if path.is_empty() or content.to_utf8_buffer().size() > MAX_BYTES: return ERR_INVALID_DATA
	var temporary := _temp_path(path)
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	file.store_string(content)
	var error := file.get_error()
	file.close()
	if error == OK: error = DirAccess.rename_absolute(temporary, ProjectSettings.globalize_path(path))
	if error != OK and FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	return error

func _store_record(path: String, record: Dictionary) -> bool:
	return store_text(path, JSON.stringify(record, "  ", true, true)) == OK

func _load_config(group: String) -> ConfigFile:
	var config := ConfigFile.new()
	var path: String = paths[group]
	var error := config.load(path)
	return config if error in [OK, ERR_FILE_NOT_FOUND] else null

func _read_value(config: ConfigFile, field: String) -> Variant:
	var separator := field.find("/")
	return config.get_value(field.left(separator), field.substr(separator + 1), null)

func _has_value(config: ConfigFile, field: String) -> bool:
	var separator := field.find("/")
	return config.has_section_key(field.left(separator), field.substr(separator + 1))

func export_bundle(character: String = "") -> Dictionary:
	if not available(): return {"ok":false, "message":"The portable preference stores are unavailable."}
	var bundle := {"format":FORMAT, "version":VERSION, "settings":{}, "layout":{}, "hud_layouts":{}}
	var rules := Schema.rules()
	for group in CONFIG_GROUPS:
		var config := _load_config(group)
		if config == null: return {"ok":false, "message":"The current preference store could not be read."}
		for field in rules[group]:
			if not _has_value(config, field): continue
			var encoded: Variant = Schema.canonical(rules[group][field], _read_value(config, field), false)
			if encoded != null: bundle[group][field] = encoded
	if Hud.valid_identity(character):
		var named: Variant = Schema.encode_hud_profiles(hud.load_profiles(character), false)
		if named != null: bundle.hud_layouts = named
	return {"ok":true, "text":JSON.stringify(bundle, "  ", true, true), "bundle":bundle}

func validate_bundle(bundle: Dictionary) -> Dictionary:
	if not bundle.get("format") is String or bundle.format != FORMAT:
		return {"ok":false, "message":"This is not an NWNAnalog preference bundle."}
	if not Schema.number(bundle.get("version"), VERSION, VERSION, true):
		return {"ok":false, "message":"This preference bundle uses an unsupported version."}
	if bundle.keys().any(func(key): return key not in ["format","version"] + VALUE_GROUPS):
		return {"ok":false, "message":"The bundle contains unsupported sections."}
	var values := _normalized_groups(bundle, false)
	if values.is_empty(): return {"ok":false, "message":"One or more preference values are invalid or unsupported."}
	return {"ok":true, "values":values}

func _normalized_groups(source: Dictionary, allow_removal: bool) -> Dictionary:
	var result := {}
	var rules := Schema.rules()
	for group in CONFIG_GROUPS:
		var entries: Variant = source.get(group)
		if not entries is Dictionary: return {}
		var retired: Dictionary = RETIRED_SETTINGS if group == "settings" else {}
		if entries.size() > rules[group].size() + retired.size(): return {}
		result[group] = {}
		for field in entries:
			if retired.has(field):
				if not (allow_removal and entries[field] == null) and Schema.canonical(retired[field], entries[field], true) == null: return {}
				continue
			if not rules[group].has(field): return {}
			if entries[field] == null and allow_removal:
				result[group][field] = null
				continue
			var value: Variant = Schema.canonical(rules[group][field], entries[field], true)
			if value == null: return {}
			result[group][field] = value
	var layouts: Variant = Schema.encode_hud_profiles(source.get("hud_layouts"), true)
	if layouts == null: return {}
	result.hud_layouts = layouts
	return result

static func _display_value(value: Variant) -> String:
	return "Default" if value == null else JSON.stringify(value, "", true)

static func preview(value: Dictionary) -> Dictionary:
	var text := ""
	var status := ""
	if not value.get("ok", false):
		status = str(value.message)
	else:
		var sections := {"settings":"Settings", "layout":"Keybindings and window/chat layout", "hud_layouts":"Named HUD layouts"}
		var prior_group := ""
		var lines: Array[String] = []
		for change in value.changes:
			if change.group != prior_group:
				if not lines.is_empty(): lines.append("")
				lines.append(sections[change.group])
				prior_group = change.group
			if change.group == "hud_layouts":
				var action := "Remove" if change.after == null else ("Add" if change.before == null else "Replace")
				lines.append("%s %s" % [action, change.field])
			else:
				lines.append("%s   %s → %s" % [change.field, _display_value(change.before), _display_value(change.after)])
		text = "\n".join(lines)
		status = "These values already match." if lines.is_empty() else "%d changes. Restart the client after scheduling to apply them." % value.changes.size()
	return {"text":text, "status":status}

func inspect_file(path: String, character: String = "", include_hud_layouts: bool = true) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES:
		return {"ok":false, "message":"The preference file could not be read or exceeds the size limit."}
	return inspect(file.get_as_text(), character, include_hud_layouts)

func inspect_rollback() -> Dictionary:
	if not available(): return {"ok":false, "message":"The portable preference stores are unavailable."}
	var backup := _read_record(prefix + ".backup.json")
	if not _record_valid(backup, true): return {"ok":false, "message":"No valid rollback file is available."}
	var values := _normalized_groups(backup.values, true)
	var before := _capture(values, backup.character)
	if before.is_empty(): return {"ok":false, "message":"Current preferences could not be read safely."}
	return {"ok":true, "changes":_differences(before, values)}

func inspect(source: String, character: String = "", include_hud_layouts: bool = true) -> Dictionary:
	if not available(): return {"ok":false, "message":"The portable preference stores are unavailable."}
	var bundle := _parse(source)
	if bundle.is_empty(): return {"ok":false, "message":"The preference file is empty, malformed, or too large."}
	var validated := validate_bundle(bundle)
	if not validated.ok: return validated
	var values: Dictionary = validated.values
	if not include_hud_layouts: values.hud_layouts.clear()
	var has_layouts: bool = not values.hud_layouts.is_empty()
	if has_layouts and not Hud.valid_identity(character):
		return {"ok":false, "message":"Join a character before importing this bundle’s named HUD layouts."}
	var selected := character if has_layouts else ""
	var before := _capture(values, selected)
	if before.is_empty(): return {"ok":false, "message":"A current value could not be read safely for backup."}
	var after := _merge_requested(values, before, false)
	if after.is_empty(): return {"ok":false, "message":"These layouts exceed the number this character can keep."}
	return {"ok":true, "character":selected, "values":values, "changes":_differences(before, after)}

func _capture(target: Dictionary, identity: String) -> Dictionary:
	var rules := Schema.rules()
	var result := {"settings":{}, "layout":{}, "hud_layouts":{}}
	for group in CONFIG_GROUPS:
		if target[group].is_empty(): continue
		var config := _load_config(group)
		if config == null: return {}
		for field in target[group]:
			if not _has_value(config, field):
				result[group][field] = null
				continue
			var encoded: Variant = Schema.canonical(rules[group][field], _read_value(config, field), false)
			if encoded == null: return {}
			result[group][field] = encoded
	if not identity.is_empty() and FileAccess.file_exists(hud.path):
		var config := ConfigFile.new()
		if config.load(hud.path) != OK or config.get_value("format","version",0) != Hud.VERSION: return {}
		var saved: Variant = Schema.encode_hud_profiles(config.get_value(Hud.SECTION,identity,{}), false)
		if saved == null: return {}
		result.hud_layouts = saved
	return result

func _merge_requested(requested: Dictionary, before: Dictionary, replace_layouts: bool) -> Dictionary:
	var target := requested.duplicate(true)
	if not replace_layouts:
		target.hud_layouts = before.hud_layouts.duplicate(true)
		var names := {}
		for name in before.hud_layouts: names[name.to_lower()] = name
		for name in requested.hud_layouts:
			target.hud_layouts[names.get(name.to_lower(),name)] = requested.hud_layouts[name]
	if target.hud_layouts.size() > Hud.LIMIT: return {}
	return target

func _differences(before: Dictionary, after: Dictionary) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	for group in CONFIG_GROUPS:
		var keys: Array = after[group].keys()
		keys.sort()
		for field in keys:
			var old: Variant = before[group][field]
			var value: Variant = after[group][field]
			if old != value: changes.append({"group":group,"field":field,"before":old,"after":value})
	var named: Dictionary = before.hud_layouts.duplicate()
	named.merge(after.hud_layouts, true)
	var names := named.keys()
	names.sort()
	for name in names:
		var old: Variant = before.hud_layouts.get(name)
		var next: Variant = after.hud_layouts.get(name)
		if old != next: changes.append({"group":"hud_layouts","field":name,"before":"Saved" if old != null else null,"after":"Saved" if next != null else null})
	return changes

func _record_valid(record: Dictionary, backup: bool) -> bool:
	if not Schema.number(record.get("version"), VERSION, VERSION, true) or not record.get("id") is String or not record.id.is_valid_hex_number(false) or record.id.length() != 64: return false
	if not record.get("character") is String or (not record.character.is_empty() and not Hud.valid_identity(record.character)): return false
	if not (record.get("replace_layouts") is bool) or not record.get("values") is Dictionary: return false
	var values := _normalized_groups(record.values, backup or record.replace_layouts)
	return not values.is_empty() and (values.hud_layouts.is_empty() or not record.character.is_empty())

func stage_import(plan: Dictionary) -> bool:
	if not plan.get("ok",false) or plan.get("changes",[]).is_empty(): return false
	return _stage(plan.values, plan.character, false)

func stage_rollback() -> bool:
	if not available(): return false
	var backup := _read_record(prefix + ".backup.json")
	if not _record_valid(backup, true): return false
	return _stage(_normalized_groups(backup.values, true), backup.character, true)

func _stage(values: Dictionary, identity: String, replace: bool) -> bool:
	if not available(): return false
	var id := ("%d/%d/%d" % [OS.get_process_id(), Time.get_ticks_usec(), get_instance_id()]).sha256_text()
	var record := {"version":VERSION,"id":id,"values":values,"character":identity,"replace_layouts":replace}
	return _record_valid(record, replace) and _store_record(prefix + ".pending.json", record)

func cancel_pending() -> bool:
	return pending() and DirAccess.remove_absolute(ProjectSettings.globalize_path(prefix + ".pending.json")) == OK

func _write_group(group: String, fields: Dictionary) -> bool:
	if fields.is_empty(): return true
	var config := _load_config(group)
	if config == null: return false
	var rules: Dictionary = Schema.rules()[group]
	for field in fields:
		var separator: int = field.find("/")
		var section: String = field.left(separator)
		var key: String = field.substr(separator + 1)
		if fields[field] == null:
			if config.has_section_key(section,key): config.erase_section_key(section,key)
		else:
			config.set_value(section,key,Schema.config_value(rules[field],fields[field]))
	var path: String = ProjectSettings.globalize_path(paths[group])
	var temporary := _temp_path(path)
	var error := config.save(temporary)
	if error == OK: error = DirAccess.rename_absolute(temporary, path)
	if error != OK and FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	return error == OK

func _write_changes(value: Dictionary, identity: String) -> bool:
	for group in CONFIG_GROUPS:
		if not _write_group(group, value[group]): return false
	return identity.is_empty() or hud.save_profiles(identity, Schema.config_hud_profiles(value.hud_layouts))

func apply_pending() -> Dictionary:
	if not pending(): return {}
	var record := _read_record(prefix + ".pending.json")
	if not _record_valid(record, false):
		return _finish_pending(false, "The queued preference file was invalid.", true)
	var requested := _normalized_groups(record.values, record.replace_layouts)
	var journal_path := prefix + ".journal.json"
	var backup := _read_record(journal_path)
	var current := _capture(requested, record.character)
	if current.is_empty(): return _finish_pending(false, "Existing preferences could not be backed up safely.", true)
	var after := _merge_requested(requested, current, record.replace_layouts)
	if after.is_empty(): return _finish_pending(false, "Too many named layouts for this character.", true)
	if not _record_valid(backup, true) or backup.id != record.id:
		backup = {"version":VERSION,"id":record.id,"values":current,"character":record.character,"replace_layouts":true}
		if not _store_record(journal_path, backup):
			return _finish_pending(false, "The recovery file could not be saved.", true)
	else:
		backup.values = _normalized_groups(backup.values, true)
	if not _write_changes(after, record.character) or not _store_record(prefix + ".backup.json", backup):
		var restored := _write_changes(backup.values, record.character)
		var message := "Import failed. Previous preferences were restored." if restored else "Import failed. The pending change and recovery file were kept for retry."
		return _finish_pending(false, message, restored)
	var message := "The previous preferences were restored." if record.replace_layouts else "Portable preferences were applied."
	return _finish_pending(true, message, true)

func _finish_pending(ok: bool, message: String, remove_pending: bool) -> Dictionary:
	var result := {"ok":ok,"message":message}
	_store_record(prefix + ".status.json", result)
	if remove_pending and cancel_pending():
		var journal := ProjectSettings.globalize_path(prefix + ".journal.json")
		if FileAccess.file_exists(journal): DirAccess.remove_absolute(journal)
	return result
