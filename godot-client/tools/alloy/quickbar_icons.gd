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
		var error := _palette(layer.palette, rows)
		if not error.is_empty(): return error
	return ""

static func _palette(palette: Variant, rows: PackedInt32Array) -> String:
	if not palette is Array or palette.size() != ICON_BANKS.size():
		return "Incomplete quickbar item palette"
	for channel in ICON_BANKS.size():
		var value := int(palette[channel])
		if value < 0 or value > 255: return "Invalid quickbar palette index"
		rows.append(256 * ICON_BANKS[channel] + value)
	return ""

static func spell_revision(text) -> int:
	return maxi(text.table_revision("iprp_spells"), text.table_revision("spells"))

static func item_revision(text) -> int:
	var revision: int = text.table_revision("baseitems")
	for name in ["capart", "parts_robe", "cloakmodel", "iprp_spells"]:
		revision = maxi(revision, text.table_revision(name))
	return revision

static func spell_tables(desktop, generation: int, owner: int, view: int) -> String:
	var bar = desktop.quickbar
	if generation != desktop.generation or view != bar.quickbar_id or owner != desktop.actor_id:
		return "Stale CX quickbar spell source"
	if not bar.has_meta(RECEIPTS): bar.set_meta(RECEIPTS, {})
	var sent: Dictionary = bar.get_meta(RECEIPTS)
	var key := [generation, owner, view, spell_revision(desktop.owner_ui.text)]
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
	var key := [generation, owner, view, gender, item_revision(ui.text), item]
	var receipt := "item:%d" % item_id
	if sent.get(receipt) == key: return ""
	var error := publish_item(ui, generation, owner, view, item_id, item, gender, false)
	# Keep the last published value even when a property changes in place.
	if error.is_empty(): sent[receipt] = key.duplicate(true)
	return error

# The updated client accepts the original armor candidates. Leave missing
# resources in order and send the unmodified scheme table for CX to index.
static func _item_layers(decoder, plan: Dictionary, catalog, names: Array[String], rows: PackedInt32Array) -> String:
	if plan.kind == "armor" and ClassDB.class_exists(BACKEND) and ClassDB.class_has_integer_constant(BACKEND, &"CX_ARMOR_CANDIDATES"):
		for layer in plan.layers:
			if layer == null: continue
			names.append(layer.primary)
		for i in names.size():
			var error := _palette(plan.palettes[i], rows)
			if not error.is_empty(): return error
		return ""
	var selected: Dictionary = decoder.select_layers(plan, catalog)
	return decoder.failure if selected.is_empty() else _layers(selected, names, rows)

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
	var names: Array[String] = []
	var rows := PackedInt32Array()
	# For an appearance the CX image service owns DefaultIcon. Missing
	# primary art means no constructed icon. Armor supplies all candidates.
	if plan.kind != "armor" and ClassDB.class_exists(BACKEND) and ClassDB.class_has_integer_constant(BACKEND, &"CX_ARMOR_CANDIDATES"):
		for layer in plan.layers:
			if not ui.catalog.has_resource(layer.primary, int(layer.type)): return []
			names.append(layer.primary)
			if int(layer.type) == 6 and not _palette(layer.palette, rows).is_empty(): return null
	elif not _item_layers(decoder, plan, ui.catalog, names, rows).is_empty(): return null
	return [kind, ItemIcon.number(base.get("InvSlotWidth")), ItemIcon.number(base.get("InvSlotHeight")), names, rows]

# Read the received item's icon without entering any CX publication callback.
# Inventory, NUI and the custom quickbar share the same item record.
static func item_icon(ui, item: Dictionary, gender: int) -> Variant:
	var decoder := ItemIcon.new()
	var plan := decoder.plan(item, ui.text.tables, gender)
	if plan.is_empty(): return decoder.failure
	var names: Array[String] = []
	var rows := PackedInt32Array()
	var error := _item_layers(decoder, plan, ui.catalog, names, rows)
	if not error.is_empty(): return error
	# The original BASEITEMS.ModelType values are CX.Services.Radial.IconKind.
	var base := ItemIcon.row(ui.text.tables, "baseitems", int(item.baseItem))
	var kind := ItemIcon.number(base.get("ModelType"), -1)
	var size := ItemIcon.small_presentation_for_plan(plan, item, ui.text.tables)
	if size.is_empty(): return "Unsupported CX item icon"
	# CX asks for the base-item cell dimensions, even for armor models.
	var width := ItemIcon.number(base.get("InvSlotWidth")) & 255
	var height := ItemIcon.number(base.get("InvSlotHeight")) & 255
	return {"kind":kind, "width":width, "height":height, "rotate":int(size == "small_r"), "names":names, "rows":rows}

# Both CX windows attach the same catalog-backed item to RadialIcons.
static func publish_item(ui, generation: int, owner: int, view: int, item_id: int,
		item: Dictionary, gender: int, inventory: bool) -> String:
	var icon: Variant = item_icon(ui, item, gender)
	if icon is String: return icon
	if inventory:
		return ClassDB.class_call_static(BACKEND, &"cx_inv_icon", generation, owner, view, item_id,
				icon.kind, icon.width, icon.height, icon.rotate, icon.names, icon.rows)
	var props := property_columns(item)
	return ClassDB.class_call_static(BACKEND, &"cx_bar_item", generation, owner, view, item_id,
			icon.kind, icon.width, icon.height, icon.rotate, icon.names, icon.rows,
			int(item.baseItem), props.types, props.subtypes)

static func property_columns(item: Dictionary) -> Dictionary:
	var types := PackedInt32Array()
	var subtypes := PackedInt32Array()
	# The assignment addresses the full received property array, including nonspells.
	for property in item.get("properties", []):
		types.append(int(property.type))
		subtypes.append(int(property.subtype))
	return {"types":types, "subtypes":subtypes}

static func stock_item_icon(ui, item: Dictionary, gender: int) -> Variant:
	var decoder := ItemIcon.new()
	var plan := decoder.plan(item, ui.text.tables, gender)
	if plan.is_empty(): return decoder.failure
	var selected := decoder.select(plan, ui.catalog)
	if selected.is_empty(): return decoder.failure
	var size := ItemIcon.small_presentation_for_plan(plan, item, ui.text.tables)
	var model := ItemIcon.presentation_model(selected, size)
	if model.is_empty(): return "Missing small quickbar icon model"
	var names: Array[String] = []
	var rows := PackedInt32Array()
	var error := _layers(selected, names, rows)
	if not error.is_empty(): return error
	return {"model":model, "names":names, "rows":rows}

static func sync(desktop, generation: int, owner: int, view: int, index: int, row: Dictionary) -> String:
	var bar = desktop.quickbar
	var ui = desktop.owner_ui
	if generation != desktop.generation or view != bar.quickbar_id or owner != desktop.actor_id or index < 0 or index >= bar.rows.size():
		return "Stale quickbar icon source"
	if not bar.has_meta(RECEIPTS): bar.set_meta(RECEIPTS, {})
	var sent: Dictionary = bar.get_meta(RECEIPTS)
	var gender := int(desktop.actor().get("appearance", {}).get("gender", 0))
	# The same slot can receive another child or a changed property without
	# changing its label. The panel discards these receipts at each page change.
	var key := [generation, owner, view, row.enabled, row.empty, row.itemIcon, row.icon, gender]
	var primary: Dictionary = {}
	var offhand: Dictionary = {}
	var binding: Dictionary = {}
	if row.itemIcon:
		if index >= desktop.quick_bindings.size(): return "Missing quickbar item binding"
		binding = desktop.quick_bindings[index]
		primary = desktop.quickbar_item(index)
		offhand = desktop.quickbar_item(index, true)
		# The stock slot also gates the shared spell table publication below.
		key.append_array([maxi(item_revision(ui.text), ui.text.table_revision("spells")), binding, primary, offhand])
	if sent.get(index) == key: return ""
	var error := ""
	if not primary.is_empty():
		error = spell_tables(desktop, generation, owner, view)
		if not error.is_empty(): return error
		var icon: Variant = stock_item_icon(ui, primary, gender)
		if icon is String: return icon
		var second: Variant = stock_item_icon(ui, offhand, gender) if not offhand.is_empty() else null
		if second is String: return second
		var props := property_columns(primary)
		var param := int(binding.get("intParam", 0))
		if param > 0x7fffffff: param -= 0x100000000
		var other := int(binding.get("secondaryItemId", desktop.INVALID))
		error = ClassDB.class_call_static(BACKEND, &"quickbar_item", generation, owner, view, index,
				int(binding.itemId), icon.model, icon.names, icon.rows, other & 0xffffffff, param,
				int(primary.baseItem), props.types, props.subtypes)
		# A single item may occupy both attachments. Only a real other hand
		# has a second publication, never an empty update over the item.
		if error.is_empty() and second != null:
			error = ClassDB.class_call_static(BACKEND, &"quickbar_icon", generation, owner, view,
					index, 1, second.model, second.names, second.rows)
	else:
		var names: Array[String] = []
		if not row.itemIcon and not row.empty and row.icon not in ["", "****"]: names.append(row.icon)
		error = ClassDB.class_call_static(BACKEND, &"quickbar_icon", generation, owner, view,
				index, 0, "" if names.is_empty() else "gui_icon_0x0l", names, PackedInt32Array())
		if error.is_empty():
			error = ClassDB.class_call_static(BACKEND, &"quickbar_icon", generation, owner, view,
					index, 1, "", [], PackedInt32Array())
	if error.is_empty(): sent[index] = key.duplicate(true)
	return error
