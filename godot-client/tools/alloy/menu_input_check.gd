extends SceneTree

# Numeric IDs on the raw server channel can arrive as JSON numbers. The
# gameplay owner must use the actual admission, even before the bag arrives.
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void:
	var menu = preload("res://systems/native_item_context.gd").new()
	check("wheel" not in menu and "entries" not in menu and "history" not in menu, "Retired item wheel state")
	check(not menu.has_method("preview") and not menu.has_method("can_shortcut") \
		and not menu.has_method("binding") and not menu.has_method("input"), "Retired item wheel actions")
	var binding: Dictionary = JSON.parse_string('{"type":1,"itemId":2147483913,"secondaryItemId":2147483914}')
	var original: Dictionary = JSON.parse_string('{"objectType":6,"areaId":2130706432,"clientKnownLifetime":118,"item":{"baseItem":1}}')
	var primary := int(binding.itemId)
	var secondary := int(binding.secondaryItemId)
	var actor := 4294967295
	var objects := {primary:original, secondary:original.duplicate(true), primary+2:original.duplicate(true)}
	menu.inventory = {"objects":objects, "pending":{}, "controlled_id":actor}
	menu.quickbar_owned = true
	menu.quickbar_binding = binding
	var borrowed: Array = menu._membership(primary)
	check(not borrowed.is_empty(), "Quickbar-only item")
	check(not menu._membership(secondary).is_empty(), "Second-hand item")
	check(menu._membership(primary+2).is_empty(), "Unrelated item admitted")
	original.equipmentOwnerId = actor
	check(not menu._membership(primary).is_empty() and borrowed != menu._membership(primary), "New equipment admission")
	original.equipmentOwnerId = null
	original.inventoryLocationStatus = "current"
	check(menu._membership(primary).is_empty(), "Withdrawn item admitted")
	original.areaId = 2147483649
	check(menu._membership(primary).is_empty(), "Ground item admitted")
	original.areaId = 2130706432
	original.inventoryLocation = {"channel":"R","ownerId":actor,"x":1,"y":0}
	check(menu._membership(primary).is_empty(), "No membership serial")
	original.inventoryAdmission = 5
	var before: Array = menu._membership(primary)
	check(not before.is_empty() and before != borrowed, "Bag admission did not replace shortcut disclosure")
	original.inventoryLocation.addSerial = 3
	check(before == menu._membership(primary), "Same admission retired on a repeat disclosure")
	original.inventoryAdmission = 6
	check(before != menu._membership(primary), "Reused ID accepted old admission")
	original.inventoryLocation.ownerId = 2147483652
	check(menu._membership(primary).is_empty(), "Other owner's item admitted")
	original.inventoryLocation.ownerId = actor
	original.inventoryLocationStatus = "last-disclosed"
	check(menu._membership(primary).is_empty(), "Closed repository admitted")
	original.inventoryLocationStatus = "current"
	original.replicationRemoved = true
	check(menu._membership(primary).is_empty(), "Removed item admitted")
	menu.free()
	var rules = preload("res://systems/native_data/game_ui_rules.gd").new()
	rules.text = {"tables":{"spells":{"orderedRows":[
		{"SubRadSpell2":2, "SubRadSpell4":0, "SubRadSpell5":1, "SubRadSpell8":2},
		{"Label":"A"}, {"Label":"B"}]}}}
	check(rules.spell_child_slots(0) == {2:1, 1:4}, "Sub-spell slot numbers or self-cycle")
	check(rules.spell_children(0) == [2, 1], "Spell list order")
	check(rules.spell_child_slots(0, [2]) == {1:4}, "Ancestor slot retained")
	_spell_panel()
	print("CX menu input checks ", checks, ", failures ", failures)
	quit(0 if failures.is_empty() else 1)

# Panel requests can arrive before the first player snapshot and CX window.
func _spell_panel() -> void:
	var ui = preload("res://systems/native_gameplay_ui.gd").new()
	var desktop = preload("res://systems/native_game_desktop.gd").new()
	var spells = preload("res://tools/alloy/cx_spellbook.gd").new()
	var access = preload("res://systems/native_gui_panel_access.gd").new()
	ui.desktop = desktop
	desktop.owner_ui = ui
	desktop.alloy_spells = spells
	spells.setup(desktop)
	access.configure(ui)
	check(preload("res://tools/alloy/spellbook_check.gd")._exclusive(desktop), "Legacy spellbook still present")
	check(access.bound(7) == spells and not spells.wanted, "Wrong spellbook owner")
	access.force_open(7)
	access.force_open(7)
	check(spells.wanted and not spells.installed, "Repeated popup canceled the pending spellbook")
	access.disable_close(7, 0)
	check(not spells.wanted, "Blocked panel kept pending spellbook")
	ui.tables_ready = true
	var profiles = preload("res://systems/native_hud_layout_profiles.gd").new()
	profiles.owner_ui = ui
	profiles._apply_visibility({"spellbook":{"visible":true}})
	profiles._apply_visibility({"spellbook":{"visible":true}})
	check(spells.wanted, "Reapplying a profile canceled the pending spellbook")
	profiles._apply_visibility({"spellbook":{"visible":false}})
	check(not spells.wanted, "A hidden profile retained a pending spellbook")
	profiles.free()
	access.force_open(7)
	spells.close()
	check(not spells.wanted, "Spellbook request survived teardown")
	check(desktop.quickbar_drag_binding({"kind":"spell", "viewId":1, "entryId":1}).is_empty(), "Old spellbook drag")
	access.free()
	spells.free()
	desktop.free()
	ui.free()
