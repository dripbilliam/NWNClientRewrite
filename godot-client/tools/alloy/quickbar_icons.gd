extends RefCounted

const BACKEND := &"NwnAlloy"
const ItemIcon := preload("res://systems/native_data/item_icon.gd")
const Models := preload("res://systems/native_item_icon_scene_service.gd")
const RECEIPTS := &"alloy_quickbar_icon_receipts"
# The inventory icon constructor selects pal_armor02 for BOTH metal channels.
const ICON_BANKS := [0, 1, 3, 3, 4, 4, 5, 5, 6, 6]

static func release(desktop) -> void:
	if is_instance_valid(desktop) and is_instance_valid(desktop.quickbar):
		desktop.quickbar.remove_meta(RECEIPTS)

static func sync(desktop, generation: int, owner: int, view: int, index: int, row: Dictionary) -> String:
	var bar = desktop.quickbar
	var ui = desktop.owner_ui
	if view != bar.quickbar_id or owner != desktop.actor_id or index < 0 or index >= bar.rows.size():
		return "Stale quickbar icon source"
	if not bar.has_meta(RECEIPTS): bar.set_meta(RECEIPTS, {})
	var sent: Dictionary = bar.get_meta(RECEIPTS)
	var gender := int(desktop.actor().get("appearance", {}).get("gender", 0))
	# The desktop advances the view on either hand's item change. Spell counts
	# and availability may change while retaining the same shortcut view.
	var key := [generation, owner, view, row.enabled, row.empty, row.itemIcon, row.icon, gender]
	if sent.get(index) == key: return ""
	for secondary in [false, true]:
		var model := ""
		var names: Array[String] = []
		var rows := PackedInt32Array()
		if row.itemIcon:
			var item: Dictionary = desktop.quickbar_item(index, secondary)
			if not item.is_empty():
				var decoder := ItemIcon.new()
				var plan := decoder.plan(item, ui.text.tables, gender)
				if plan.is_empty(): return decoder.failure
				var selected := decoder.select(plan, ui.catalog)
				if selected.is_empty(): return decoder.failure
				var size := Models._small_presentation_for_plan(plan, item, ui.text.tables)
				model = Models.presentation_model(selected, size)
				if model.is_empty(): return "Missing small quickbar icon model"
				for layer in selected.layers:
					names.append(layer.name)
					if int(layer.type) != 6: continue
					if not layer.palette is Array or layer.palette.size() != ICON_BANKS.size():
						return "Incomplete quickbar item palette"
					for channel in ICON_BANKS.size():
						var value := int(layer.palette[channel])
						if value < 0 or value > 255: return "Invalid quickbar palette index"
						rows.append(256 * ICON_BANKS[channel] + value)
		elif not secondary and not row.empty and row.icon not in ["", "****"]:
			model = "gui_icon_0x0l"
			names.append(row.icon)
		var error: String = ClassDB.class_call_static(BACKEND, &"quickbar_icon",
				generation, owner, view, index, int(secondary), model, names, rows)
		if not error.is_empty(): return error
	sent[index] = key
	return ""
