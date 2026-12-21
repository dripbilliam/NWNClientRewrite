extends RefCounted
## Isolated PRE_PLAYMOD trial only. Keep the accepted BIC and worker identity
## private. Receipts contain native owner IDs and counts, never character text.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const FIRST_ROW := 1000000
const TABLES := ["", "skills", "feat", "spells"]

var _scope := []
var _preview := {}
var _revision := -1
var _page := 0
var _entry := -1
var _button := 0
var _summary := -1
var _body := 0
var _top := 0.0

func _click(window: Window, chooser, slot: int) -> String:
	var box: Rect2 = chooser.slot_bounds(slot)
	if not box.has_area() or chooser.pick(box.get_center()) != slot:
		return "CX missed character record slot " + str(slot)
	for down in [true, false]: Pointer._button(window, box.get_center(), down)
	return ""

func _tab(window: Window, chooser, sheet: Dictionary, tabs: Dictionary) -> String:
	var next := (_page + 1) % 4
	var slot := 16 + next
	var error := _click(window, chooser, slot)
	if not error.is_empty(): return error
	if chooser.record_index != next: return "Character record tab did not change"
	tabs.tabs.append(slot)
	_body = int(sheet.body)
	_page = next
	_entry = -1
	return ""

func _admitted(entries: Array, native: Array, result: Dictionary, preview: Dictionary) -> bool:
	if _page == 1 and entries.size() != result.skills.entries.size(): return false
	if _page == 3 and entries.size() != result.spells.entries.size(): return false
	var books: Array = preview.get("spellSource", {}).get("books", [])
	for index in entries.size():
		var entry: Dictionary = entries[index]
		var row: Dictionary = native[index]
		var id := int(entry.id)
		if row.index != index or row.definition != id or row.button <= 0 or row.nameText <= 0 \
				or row.model.to_lower() != ("ctl_chr_btn_skil" if _page == 1 else "ctl_chr_btn_feat"):
			return false
		match _page:
			1:
				if row.valueText <= 0 or not result.skills.entries.any(func(item): return item.id == id and item.value == entry.value):
					return false
			2:
				if not preview.get("feats", []).has(id) and not preview.get("bonusFeats", []).has(id): return false
			3:
				if not result.spells.entries.any(func(item): return item.id == id and item.classIndex == entry.classIndex and item.level == entry.level):
					return false
				if entry.summary:
					if id != -1: return false
					_summary = index
				elif entry.classIndex < 0 or entry.classIndex >= books.size() or not books[entry.classIndex].known.has(id):
					return false
	return true

func _choose(window: Window, chooser, sheet: Dictionary, index: int) -> String:
	var viewport: Rect2 = chooser.slot_bounds(30)
	if not viewport.has_area(): return "Missing CX character record list viewport"
	var box: Rect2 = chooser.slot_bounds(FIRST_ROW + index)
	if not box.has_area() or box.size.y < minf(8.0, sheet.roster.step):
		var wheel := MOUSE_BUTTON_WHEEL_UP if index * sheet.roster.step < sheet.roster.top else MOUSE_BUTTON_WHEEL_DOWN
		for down in [true, false]: Pointer._button(window, viewport.get_center(), down, wheel)
		return ""
	var row: Dictionary = sheet.rows[index]
	if not viewport.has_point(box.get_center()): return "Character record row escaped the CX list viewport"
	if row.nameVertices <= 0 or (_page == 1 and row.valueVertices <= 0) or (row.image > 0 and row.recipe < 0): return ""
	var error := _click(window, chooser, FIRST_ROW + index)
	if not error.is_empty(): return error
	_entry = index
	_button = int(row.button)
	return ""

func poll(window: Window, lobby, chooser, proof: Dictionary, sheet: Dictionary) -> String:
	var work = chooser.projection_work
	var preview = lobby.native_preview
	var scope: Array = [lobby.connection, chooser.data_epoch, lobby.state.get("selected"),
			chooser.interaction_epoch, preview.accepted]
	if lobby.native_serial != proof.requestId or not lobby.delete_lease.is_empty() or chooser.page_index != 0 \
			or chooser.record_index != _page or not chooser.is_current() or chooser.record is Control:
		return "Character record navigation changed the active selection"
	if not _scope.is_empty() and (scope != _scope or chooser.text_owner.revision != _revision \
			or not is_same(preview.value, _preview)):
		return "Character record changed its accepted BIC or rule owner"
	if work.wanted.size() != 3 or work.wanted[0] != scope or work.wanted[1] != chooser.text_owner.revision \
			or work.task >= 0 or not work.pending.is_empty(): return ""
	if sheet.page != _page or sheet.body <= 0 or sheet.body == _body or sheet.tabs.size() != 4 \
			or sheet.tabs[_page].clip != "checkedup": return "Character record tab retained the wrong native body"
	if _scope.is_empty():
		for key in ["skills", "spells"]:
			var source: Dictionary = work.result.get(key, {})
			if not source.get("errors", []).is_empty(): return "Installed character list projection failed"
			if not source.get("ready", false) or not source.get("native_only", false): return ""
		_scope = scope.duplicate(true)
		_revision = chooser.text_owner.revision
		_preview = preview.value
		proof.recordTabs = {"tabs":[], "pages":[]}
		return _tab(window, chooser, sheet, proof.recordTabs)
	var tabs: Dictionary = proof.recordTabs
	if _page == 0:
		if sheet.roster != null or not sheet.rows.is_empty() or sheet.bodyModel.to_lower() != "pnl_chrsht_char2" \
				or sheet.icons.size() != 6 or sheet.body == proof.record.body or tabs.pages.size() != 3:
			return "CX retained a list on return to Statistics"
		if not sheet.details.clipped or sheet.details.vertices <= 0 or sheet.titleVertices <= 0: return ""
		tabs.restored = true
		tabs.unchanged = true
		return ""
	var record = chooser.record
	var entries: Array = record.entries
	if sheet.bodyModel.to_lower() != "pnl_chrsht_skil2" or not sheet.roster is Dictionary \
			or not sheet.fields.is_empty() or not sheet.icons.is_empty() or sheet.roster.list <= 0 \
			or sheet.roster.scene <= 0 or sheet.roster.camera <= 0 or sheet.roster.count != entries.size() \
			or sheet.rows.size() != entries.size() or entries.is_empty():
		return "Incomplete CX character record list"
	if not sheet.roster.clipped: return ""
	var details: Dictionary = sheet.details
	if _entry < 0:
		if not _admitted(entries, sheet.rows, work.result, lobby.record_preview()):
			return "Character record rows differ from the accepted BIC"
		for i in entries.size():
			if entries[i].id >= 0 and not entries[i].description.is_empty():
				return _choose(window, chooser, sheet, i)
		return "No disclosed record entry with a description"
	# A summary can be off the first viewport. Scroll to it without recording
	# the already verified spell a second time.
	if _page == 3 and _summary >= 0 and tabs.pages.size() == 3 and _entry != _summary:
		return _choose(window, chooser, sheet, _summary)
	if _entry >= entries.size(): return "Clicked record entry was withdrawn"
	var selected: Dictionary = sheet.rows[_entry]
	if record.selected != _entry or sheet.roster.selected != _entry or selected.button != _button \
			or selected.clip != "checkedup": return "CX failed to select the clicked character record row"
	if details.text <= 0 or details.list <= 0 or details.scene <= 0 or details.camera <= 0:
		return "Missing character record description owner"
	if not details.clipped or details.vertices <= 0: return ""
	if _entry == _summary:
		var prior: Dictionary = tabs.pages.back()
		if record.help_index != prior.index or details.text != prior.text or details.top != _top \
				or details.inputBytes != prior.bytes: return "Spell summary changed the selected spell help"
		tabs.summaryRetained = true
	else:
		var entry: Dictionary = entries[_entry]
		var bytes: Variant = chooser.rules.record_description(TABLES[_page], int(entry.id), true)
		if not bytes is PackedByteArray or bytes.is_empty() or entry.description != bytes \
				or details.inputBytes != bytes.size() or record.help_index != _entry or selected.definition != entry.id:
			return "Character record description differs from the selected rules entry"
		tabs.pages.append({"page":_page, "index":_entry, "slot":FIRST_ROW + _entry, "definition":entry.id,
			"count":entries.size(), "body":sheet.body, "list":sheet.roster.list, "button":_button,
			"text":details.text, "bytes":bytes.size(), "vertices":details.vertices})
		if _page == 3 and _summary >= 0:
			_top = details.top
			return _choose(window, chooser, sheet, _summary)
	return _tab(window, chooser, sheet, tabs)
