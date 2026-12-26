extends RefCounted

const BACKEND := &"NwnAlloy"
const ItemIcon := preload("res://systems/native_data/item_icon.gd")
const ItemRadial := preload("res://systems/native_data/item_radial.gd")
const Rules := preload("res://systems/native_data/game_ui_rules.gd")
const RECEIPTS := &"alloy_quickbar_icon_receipts"
# The inventory icon constructor selects pal_armor02 for BOTH metal channels.
const ICON_BANKS := [0, 1, 3, 3, 4, 4, 5, 5, 6, 6]

static func release(desktop) -> void:
	if is_instance_valid(desktop) and is_instance_valid(desktop.quickbar):
		desktop.quickbar.remove_meta(RECEIPTS)

static func _layers(selected: Dictionary, names: Array[String], rows: PackedInt32Array) -> String:
	for layer in selected.layers:
		names.append(layer.name)
		if int(layer.type) != 6: continue
		if not layer.palette is Array or layer.palette.size() != ICON_BANKS.size():
			return "Incomplete quickbar item palette"
		for channel in ICON_BANKS.size():
			var value := int(layer.palette[channel])
			if value < 0 or value > 255: return "Invalid quickbar palette index"
			rows.append(256 * ICON_BANKS[channel] + value)
	return ""

static func custom_spell_tables(desktop, generation: int, owner: int, view: int) -> String:
	var bar = desktop.quickbar
	if generation != desktop.generation or view != bar.quickbar_id or owner != desktop.actor_id:
		return "Stale CX quickbar spell source"
	if not bar.has_meta(RECEIPTS): bar.set_meta(RECEIPTS, {})
	var sent: Dictionary = bar.get_meta(RECEIPTS)
	var key := [generation, owner, view]
	if sent.get("spells") == key: return ""
	var rows := spell_columns(desktop.owner_ui.text.tables)
	if rows.is_empty(): return "Missing CX quickbar spell tables"
	var error: String = ClassDB.class_call_static(BACKEND, &"cx_bar_spell_tables",
			generation, owner, view, rows.indices, rows.icons, rows.offsets, rows.children)
	if error.is_empty(): sent["spells"] = key
	return error

static func spell_columns(tables: Dictionary) -> Dictionary:
	var properties: Array = tables.get("iprp_spells", {}).get("orderedRows", [])
	var spells: Array = tables.get("spells", {}).get("orderedRows", [])
	if properties.is_empty() or spells.is_empty(): return {}
	var indices := PackedInt32Array()
	for property in properties:
		indices.append(Rules.number(Rules.cell(property, "SpellIndex"), -1))
	var icons: Array[String] = []
	var offsets := PackedInt32Array([0])
	var children := PackedInt32Array()
	# Physical table rows, including unused records, are the native spell IDs.
	for spell in spells:
		var icon: String = Rules.cell(spell, "IconResRef", "")
		icons.append("" if icon == "****" else icon)
		for child in ItemRadial.spell_child_slots(spell): children.append(child)
		offsets.append(children.size())
	return {"indices":indices, "icons":icons, "offsets":offsets, "children":children}

static func custom_item(desktop, generation: int, owner: int, view: int, item_id: int) -> String:
	var bar = desktop.quickbar
	var ui = desktop.owner_ui
	if generation != desktop.generation or view != bar.quickbar_id or owner != desktop.actor_id:
		return "Stale CX quickbar item owner"
	var item: Dictionary = desktop.objects.get(item_id, {}).get("item", {})
	if item.is_empty(): return "Missing CX quickbar item %d" % item_id
	if not bar.has_meta(RECEIPTS): bar.set_meta(RECEIPTS, {})
	var sent: Dictionary = bar.get_meta(RECEIPTS)
	var gender := int(desktop.actor().get("appearance", {}).get("gender", 0))
	var key := [generation, owner, view, gender, item]
	var receipt := "item:%d" % item_id
	if sent.get(receipt) == key: return ""
	var error := publish_item(ui, generation, owner, view, item_id, item, gender, false)
	# Keep the last published value even when a property changes in place.
	if error.is_empty(): sent[receipt] = key.duplicate(true)
	return error

# CX asks for the icon of an appearance while composing a NUI image. This
# borrows the session's existing tables and catalog without publishing an item.
static func look_icon(ui, item: Dictionary, gender_byte: int) -> Variant:
	var tables: Dictionary = ui.text.tables
	var base := ItemIcon.row(tables, "baseitems", item.baseItem)
	if base.is_empty(): return null
	var kind := ItemIcon.number(base.get("ModelType"), -1)
	if kind == 3:
		for table in ["capart", "parts_robe"]:
			if not tables.get(table, {}).get("orderedRows") is Array: return null
	if item.baseItem == 80 and not tables.get("cloakmodel", {}).get("orderedRows") is Array: return null
	var decoder := ItemIcon.new()
	var plan := decoder.plan_appearance(item, tables, gender_byte)
	if plan.is_empty(): return []
	var selected := decoder.select_layers(plan, ui.catalog)
	if selected.is_empty(): return []
	var names: Array[String] = []
	var rows := PackedInt32Array()
	if not _layers(selected, names, rows).is_empty(): return null
	return [kind, ItemIcon.number(base.get("InvSlotWidth")), ItemIcon.number(base.get("InvSlotHeight")), names, rows]

# Read the received item's icon without entering any CX publication callback.
# The inventory and NUI use base item cells, the quickbar uses the plan size.
static func item_icon(ui, item: Dictionary, gender: int, base_cells: bool) -> Variant:
	var decoder := ItemIcon.new()
	var plan := decoder.plan(item, ui.text.tables, gender)
	if plan.is_empty(): return decoder.failure
	var selected := decoder.select_layers(plan, ui.catalog)
	if selected.is_empty(): return decoder.failure
	var names: Array[String] = []
	var rows := PackedInt32Array()
	var error := _layers(selected, names, rows)
	if not error.is_empty(): return error
	# The original BASEITEMS.ModelType values are CX.Services.Radial.IconKind.
	var base := ItemIcon.row(ui.text.tables, "baseitems", int(item.baseItem))
	var kind := ItemIcon.number(base.get("ModelType"), -1)
	var size := ItemIcon.small_presentation_for_plan(plan, item, ui.text.tables)
	if size.is_empty(): return "Unsupported CX item icon"
	var width := (ItemIcon.number(base.get("InvSlotWidth")) & 255) if base_cells else int(plan.width)
	var height := (ItemIcon.number(base.get("InvSlotHeight")) & 255) if base_cells else int(plan.height)
	return {"kind":kind, "width":width, "height":height, "rotate":int(size == "small_r"), "names":names, "rows":rows}

# Both CX windows attach the same catalog-backed item to RadialIcons.
static func publish_item(ui, generation: int, owner: int, view: int, item_id: int,
		item: Dictionary, gender: int, inventory: bool) -> String:
	var icon: Variant = item_icon(ui, item, gender, inventory)
	if icon is String: return icon
	if inventory:
		return ClassDB.class_call_static(BACKEND, &"cx_inv_icon", generation, owner, view, item_id,
				icon.kind, icon.width, icon.height, icon.rotate, icon.names, icon.rows)
	var types := PackedInt32Array()
	var subtypes := PackedInt32Array()
	# The assignment addresses the full received property array, including nonspells.
	for property in item.get("properties", []):
		types.append(int(property.type))
		subtypes.append(int(property.subtype))
	return ClassDB.class_call_static(BACKEND, &"cx_bar_item", generation, owner, view, item_id,
			icon.kind, icon.width, icon.height, icon.rotate, icon.names, icon.rows,
			int(item.baseItem), types, subtypes)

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
				var size := ItemIcon.small_presentation_for_plan(plan, item, ui.text.tables)
				model = ItemIcon.presentation_model(selected, size)
				if model.is_empty(): return "Missing small quickbar icon model"
				var layer_error := _layers(selected, names, rows)
				if not layer_error.is_empty(): return layer_error
		elif not secondary and not row.empty and row.icon not in ["", "****"]:
			model = "gui_icon_0x0l"
			names.append(row.icon)
		var error: String = ClassDB.class_call_static(BACKEND, &"quickbar_icon",
				generation, owner, view, index, int(secondary), model, names, rows)
		if not error.is_empty(): return error
	sent[index] = key
	return ""
