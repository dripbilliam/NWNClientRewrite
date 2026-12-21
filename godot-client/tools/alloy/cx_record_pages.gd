extends Node
## Shared PRE_PLAYMOD and character creation record membership, active row and description.
const BACKEND := &"NwnAlloy"
const Values = preload("res://systems/native_data/character_record_values.gd")
const Summary = preload("res://systems/native_data/character_summary_layout.gd")
const DETAIL_FONT := "ttf fnt_default 14"

# An original summary row changes the radio selection while retaining the
# last real spell's description and scroll. Keep those two indices separate.
class Page:
	var selected := -1
	var help_index := -1
	var detail_top := 0
	var list_top := 0

var entries: Array = []
var selected: int:
	get: return _pages[_page].selected if _page > 0 else -1
var help_index: int:
	get: return _pages[_page].help_index if _page > 0 else -1
var revision := 0
var _pages: Array[Page] = [Page.new(), Page.new(), Page.new(), Page.new()]
var _select_dirty := false
var _help_dirty := false

var _chooser
var _view := -1
var _page := -1
var _summary_source: Array = []

func setup(chooser) -> void:
	_chooser = chooser

func clear_selection() -> void:
	revision += 1
	for index in _pages.size(): _pages[index] = Page.new()
	entries = []
	_select_dirty = false
	_help_dirty = false

func retire() -> void:
	_summary_source.clear()
	clear_selection()
	_view = -1
	_page = -1

func admits(index: int) -> bool:
	return _page > 0 and _view == _chooser.view and _page == _chooser.record_index \
			and index >= 0 and index < entries.size()

func select(index: int) -> void:
	if not _chooser._interactive() or not admits(index): return
	_pages[_page].selected = index
	_select_dirty = true
	if not entries[index].get("summary", false):
		_pages[_page].help_index = index
		_help_dirty = true
		_chooser._lists[1].top = 0

func send_field(hook: String, value: String) -> String:
	return ClassDB.class_call_static(BACKEND, &"pre_record_field", _view, hook, value)

func _description(index: int) -> String:
	if index < 0 or index >= entries.size(): return "Stale character record selection"
	var entry: Dictionary = entries[index]
	if not entry.description is PackedByteArray or entry.description.has(0):
		return "Invalid pregame character description in the active code page"
	return ClassDB.class_call_static(BACKEND, &"pre_record_description", _view, _page, index,
			int(entry.id), entry.description)

func submit_selection() -> String:
	if _page <= 0 or not _select_dirty: return ""
	# Restore original help first when returning to a selected summary.
	if _help_dirty and help_index != selected:
		var error := _description(help_index)
		if not error.is_empty(): return error
	_help_dirty = false
	_select_dirty = false
	return _description(selected)

func publish_entries(rows: Array) -> String:
	entries = rows
	var error: String = ClassDB.class_call_static(BACKEND, &"pre_list_begin", _view, 2, entries.size(), -1)
	if not error.is_empty(): return error
	for index in entries.size():
		var entry: Dictionary = entries[index]
		var icon := str(entry.icon)
		var score := Values.integer_text(entry.value) if _page == 1 else ""
		error = ClassDB.class_call_static(BACKEND, &"pre_record_row", _view, _page, index,
				int(entry.id), str(entry.name), "" if icon == "****" else icon, score, int(entry.get("lostAbilities", false)))
		if not error.is_empty(): return error
	_select_dirty = selected >= 0
	_help_dirty = help_index >= 0
	error = submit_selection()
	if not error.is_empty(): return error
	return _chooser.prepare_scroll(2)

func change_page(view: int, page: int) -> void:
	# Replacing this record retires its own native controls and their picks.
	_chooser.presented = false
	revision += 1
	if _page >= 0:
		_pages[_page].detail_top = _chooser._lists[1].top
		_pages[_page].list_top = _chooser._lists[2].top
	_view = view
	_page = page
	entries = []
	if page < 0: return
	_chooser._lists[1].top = _pages[page].detail_top
	_chooser._lists[2].top = _pages[page].list_top

func _statistics(labels: Dictionary) -> String:
	for ability in Summary.ABILITIES:
		var issue := send_field("l" + str(ability[1]), _chooser.text_owner.raw({"strRef":int(ability[2])}))
		if not issue.is_empty(): return issue
	for key in labels:
		if key == "title": continue
		var hook: String = "racealignclass" if key == "classes" else key
		var issue := send_field(hook, str(labels[key].text))
		if not issue.is_empty(): return issue
	# Creation summaries have no imported character history.
	return ClassDB.class_call_static(BACKEND, &"pre_record_details", _view, DETAIL_FONT, PackedByteArray())

func creation_summary(model: Dictionary) -> String:
	var view: int = _chooser.view
	var record_index: int = _chooser.record_index
	var source := [view, _chooser.text_owner.revision, model]
	if _summary_source == source and _page == record_index: return submit_selection()
	if _summary_source != source:
		clear_selection()
		_chooser._lists[1].top = 0
		_chooser._lists[2].top = 0
	_summary_source = source
	change_page(view, record_index)
	var labels: Dictionary = model.get("labels", {})
	var title := str(labels.get("title", {}).get("text", ""))
	var portrait := str(model.get("portrait", "")) if record_index == 0 else ""
	var issue: String = ClassDB.class_call_static(BACKEND, &"pre_record_begin", view, record_index, 15, title, portrait)
	if not issue.is_empty(): return issue
	if record_index == 0:
		issue = _statistics(labels)
	else:
		var data: Dictionary = model.get("lists", {}).get(str(record_index), {})
		issue = publish_entries(data.entries if data.get("ready", false) else [])
	if not issue.is_empty(): return issue
	return _chooser.prepare_scroll(1)
