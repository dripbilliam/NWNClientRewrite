extends "res://systems/native_scrollbar.gd"
## Window input for an original CX text document. The hidden range serves
## the existing repeat and drag handlers. Only the TextDoc lays out text.
const Layout = preload("res://systems/native_data/scrollbar_layout.gd")
const ThumbRange = preload("res://systems/native_data/gui_scroll_range.gd")
const PartyScroll = preload("res://tools/alloy/party_scroll.gd")

var updating_range := false

func bind_document(picker: Callable, upper: BaseButton, lower: BaseButton, scrolled: Callable) -> void:
	alloy_pick = picker
	range_control = VScrollBar.new()
	range_control.hide()
	add_child(range_control)
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(false)
	add_child(upper)
	add_child(lower)
	bind_arrow(upper, "up")
	bind_arrow(lower, "down")
	watch_range()
	range_control.value_changed.connect(scrolled)
	register_capture()
	hide()

func set_document_range(metrics: Array, viewport: float) -> void:
	updating_range = true
	line_step = metrics[2]
	range_control.max_value = metrics[0]
	# VisibleLines includes partial lines. Use the full CX viewport in design pixels.
	range_control.page = viewport
	range_control.value = metrics[1]
	refresh()
	updating_range = false

func pose_document(span: float, publish: Callable, bounds: Callable, controls: Array) -> String:
	var limit := maximum()
	var sample := ThumbRange.thumb(ceili(limit) + 1, visible_units(), span)
	var travel := Layout.thumb_travel(span, sample.pixels)
	var offset := Layout.thumb_position(travel, range_control.value, limit)
	var issue: String = publish.call(sample.time, offset, PartyScroll._clip(up), PartyScroll._clip(down))
	if not issue.is_empty(): return issue
	var rects: Array[Rect2] = []
	for tag in controls:
		var rect: Variant = bounds.call(tag)
		if not rect is Rect2: return "Missing CX text scrollbar control %s • %s" % [tag, rect]
		rects.append(rect)
	if not apply_alloy_bounds(rects[0], rects[1], rects[2], rects[3], rects[4], travel):
		return "Invalid CX text scrollbar bounds"
	return ""
