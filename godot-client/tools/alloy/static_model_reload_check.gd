extends "res://tools/alloy/static_scenery_check.gd"

# Reuse the original Chapter 1 area and ClientArea deliveries. The session
# catalog changes the bytes of one logical key. All GIT owners must remain.
func _publish_statics(stream: AreaStream, generation: int, rows: Array, original: bool) -> bool:
	if not super._publish_statics(stream, generation, rows, original): return false
	var catalog: Catalog = stream.assets.catalog
	if not _check("_development_tile_reload" not in stream and not stream.has_method("refresh_development_tile_model")
			and not stream.has_method("_development_tile_plan") and not stream.has_method("_development_tile_bundle")
			and not stream.has_method("_commit_development_tiles") and not stream.has_method("_development_tile_result"),
			"Godot tile replacement path in an Alloy world"): return false
	var count := _placements.filter(func(p): return MODELS[p.Appearance] == "plc_g01").size()
	if not _check(count == 4, "expected four full wagons"): return false
	count += EXTERIOR.size()
	for invalid in [[],[""],[7],["missing_prop_404"]]:
		var failure: String = ClassDB.class_call_static(BACKEND, &"reload_models", generation, invalid, [], [])
		if not _check(not failure.is_empty() and failure != "area_pending","invalid reload admitted"): return false
	var stale: String = ClassDB.class_call_static(BACKEND, &"reload_models", generation-1, ["plc_g01"], [], [])
	if not _check(not stale.is_empty() and stale != "area_pending" and _stats().modelReload.calls == 0, "stale edit"): return false
	# Server aliases also reach CX without a selected development folder.
	var updates_owner := preload("res://systems/native_data/development_asset_reload.gd").new()
	updates_owner.alloy_output = true
	stream.get_parent().add_child(updates_owner)
	var n := 0
	for action in ["S","C"]:
		n += 1
		var override := "plc_f02" if original else "tde01_s17_01"
		if not _check(catalog.apply_resource_alias(action,2002,"plc_g01",override),"catalog alias"): return false
		updates_owner.reload_alloy_alias(catalog,stream.get_parent(),"plc_g01",2002)
		updates_owner._process(0)
		if not _check(updates_owner._alloy_alias_keys.is_empty() and updates_owner.queued_refresh.is_empty()
				and updates_owner.presentation.is_empty(), "server alias not consumed by CX"): return false
		var updates: Dictionary = _stats().modelReload
		if not original and action == "S":
			# Two installed fx_ref occurrences per owner. Only the child
			# is edited here. CX discovers interior and exterior static trees.
			if not _check(updates.children == count * 2, "missing reference owners " + str(updates)): return false
			var error: String = ClassDB.class_call_static(BACKEND, &"reload_models", generation, ["fx_ref"], [], [])
			if not _check(error.is_empty(), "referenced model reload " + error): return false
			n += 1
			updates = _stats().modelReload
			if not _check(updates.children == count * 2, "changed reference count " + str(updates)): return false
		elif not _check(updates.children == 0, "retained references " + str(updates)): return false
		if not _check(updates.calls == n and updates.statics == n * count and updates.swapped == n * count
				and updates.walkmeshes == 0 and updates.tiles == 0, "static reload " + str(updates)): return false
		if not _count(generation, STATIC_COUNT + EXTERIOR.size(), 0) or not _inspect_statics(generation): return false
	# In-place replacement of the underlying cell models and companion
	# walkmeshes must preserve all client-owned static placements.
	var keys := []
	var cells := 0
	for name: String in stream.definition.models:
		keys.append(name)
		cells += stream.definition.models[name].size()
		if catalog.has_resource(name, 2016): keys.append(name + ".wok")
	var changed: String = ClassDB.class_call_static(BACKEND, &"reload_models", generation, keys, [], [])
	if not _check(changed.is_empty(), "live cell models " + changed): return false
	var swaps: Dictionary = _stats().modelReload
	if not _check(swaps.tiles == cells and swaps.statics == n * count and swaps.calls == n + 1,
			"unexpected terrain owners " + str(swaps)): return false
	if not _count(generation, STATIC_COUNT + EXTERIOR.size(), 0) or not _inspect_statics(generation): return false
	print("CX static model reload verified ",generation," ",swaps)
	return true
