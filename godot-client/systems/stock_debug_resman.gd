extends ScrollContainer
## ResMan Selector child backed by the active session's mounted-resource owner.

const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Extensions := preload("res://systems/native_data/resource_extensions.gd")
const LookupLog := preload("res://systems/native_data/resource_lookup_log.gd")

const EMPTY := "—"
const CACHE_ROWS := [
	"Used", "Allocatable", "Physical Memory", "Freelist Size", "Total Demands",
	"Cache Hits", "Cache Hit Ratio", "Resource Lookup Failures", "Last Failed Lookup",
]

var _catalog_source: Callable
var _timer: Timer
var _cache_body: VBoxContainer
var _source_body: VBoxContainer
var _labels: Dictionary
var _sources: Array[Dictionary]

func configure(catalog_source: Callable) -> void:
	_catalog_source = catalog_source
	custom_minimum_size = Vector2(315.0, 300.0)
	horizontal_scroll_mode = SCROLL_MODE_DISABLED
	var contents := VBoxContainer.new()
	contents.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(contents)
	_cache_body = _section(contents, "Cache", "ResMan Cache")
	var scope := Label.new()
	scope.text = "Source-byte cache usage and demand counters"
	_cache_body.add_child(scope)
	var grid := GridContainer.new()
	grid.columns = 2
	_cache_body.add_child(grid)
	for caption: String in CACHE_ROWS:
		_labels[caption] = _metric(grid, caption, EMPTY)
	var freelist: Label = _labels["Freelist Size"]
	freelist.tooltip_text = "Stock reports released CRes objects here."
	_source_body = VBoxContainer.new()
	_source_body.name = "MountedSources"
	contents.add_child(_source_body)

	_timer = Timer.new()
	_timer.wait_time = 1.0
	_timer.timeout.connect(_refresh)
	add_child(_timer)
	visibility_changed.connect(_update_timer)
	_update_timer()

func _ready() -> void:
	_update_timer()

func _section(parent: VBoxContainer, section_name: String, caption: String) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.name = section_name
	parent.add_child(section)
	var toggle := Button.new()
	toggle.name = "Summary"
	toggle.text = caption
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.toggle_mode = true
	section.add_child(toggle)
	var body := VBoxContainer.new()
	body.hide()
	section.add_child(body)
	toggle.toggled.connect(func(expanded: bool): body.visible = expanded)
	return body

func _metric(parent: Container, caption: String, value: String) -> Label:
	var display_name := Label.new()
	display_name.text = caption
	display_name.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(display_name)
	var label := Label.new()
	label.name = caption.replace(" ", "")
	label.text = value
	parent.add_child(label)
	return label

func _update_timer() -> void:
	if _timer == null or not _timer.is_inside_tree():
		return
	if is_visible_in_tree():
		_refresh()
		_timer.start()
	else:
		_timer.stop()

func _refresh() -> void:
	if not is_visible_in_tree():
		return
	var catalog := _catalog_source.call() as Catalog if _catalog_source.is_valid() else null
	_set_metric("Physical Memory", _bytes(int(OS.get_memory_info().get("physical", -1))))
	_update_lookup()
	if catalog == null:
		_update_cache({})
		_update_sources([])
		return
	var state := catalog.source_store.snapshot()
	if not state.metadata_busy:
		_update_cache(state)
	_update_sources(catalog.debug_mounted_sources())

func _update_lookup() -> void:
	var state := LookupLog.debug_snapshot()
	if state.is_empty():
		return
	_set_metric("Resource Lookup Failures", str(state.count))
	var extension: Variant = Extensions.TYPES.find_key(state.type)
	var last := EMPTY if state.name.is_empty() else "%s.%s" % [state.name, "" if extension == null else extension]
	_set_metric("Last Failed Lookup", last)

func _update_cache(state: Dictionary) -> void:
	var hits := int(state.get("hits", 0))
	var demands := hits + int(state.get("misses", 0)) + int(state.get("coalesced", 0))
	_set_metric("Used", _bytes(int(state.get("estimated_bytes", -1))))
	_set_metric("Allocatable", _bytes(int(state.get("maximum_bytes", -1))))
	_set_metric("Total Demands", EMPTY if state.is_empty() else str(demands))
	_set_metric("Cache Hits", EMPTY if state.is_empty() else str(hits))
	_set_metric("Cache Hit Ratio", EMPTY if demands == 0 else "%.1f%%" % (100.0 * hits / demands))

func _update_sources(sources: Array[Dictionary]) -> void:
	if sources == _sources:
		return
	_sources = sources
	for section in _source_body.get_children():
		_source_body.remove_child(section)
		section.queue_free()
	for index in sources.size():
		var source := sources[index]
		var body := _section(
			_source_body, "Source%d" % index, "%6d %s" % [source.priority, source.name],
		)
		var line := HBoxContainer.new()
		body.add_child(line)
		_metric(line, "Entries", str(source.entries))

func _set_metric(caption: String, value: String) -> void:
	var label: Label = _labels[caption]
	if label.text != value:
		label.text = value

func _bytes(value: int) -> String:
	return EMPTY if value < 0 else String.humanize_size(value)
