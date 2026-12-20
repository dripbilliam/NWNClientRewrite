extends RefCounted
## The original party scroll range is gameplay state. CX poses the rail
## before the range owner supplies the thumb sample and position.
const BACKEND := &"NwnAlloy"
const Layout = preload("res://systems/native_data/scrollbar_layout.gd")
const Thumb = preload("res://systems/native_data/gui_scroll_range.gd")

static func _clip(button: BaseButton) -> String:
	# Both installed arrow models have only up and down poses.
	match button.get_draw_mode():
		BaseButton.DRAW_DISABLED, BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED: return "down"
		_: return "up"

static func sync(party, generation: int) -> String:
	if not party.alloy_party or not is_instance_valid(party.native_skin) or not party.native_skin.layout_ready \
			or party.native_skin.closed or party.rows.is_empty() or party.actor_id != party.rows[0].id:
		return "Missing active Alloy party for scrolling"
	var owner: int = party.actor_id
	var layout = party.native_skin
	var bar = layout.member_bar
	if party.rows.size() == 1:
		if is_instance_valid(bar): return "Stale party scrollbar input after last member left"
		return ClassDB.class_call_static(BACKEND, &"party_scroll", generation, owner, 0.0, 0.0, "", "")
	if not is_instance_valid(bar) or bar.closed or not bar.alloy_input or bar.alloy_owner != owner:
		return "Missing party scrollbar input owner"
	var size_time := Layout.size_time(Layout.size_pixels(layout.rail_length))
	var span: Variant = ClassDB.class_call_static(BACKEND, &"party_scroll_span", generation, owner, size_time)
	if span is String and not span.is_empty(): return span
	if not span is float or not is_finite(span) or span <= 0.0: return "Invalid CX party scrollbar span"
	var maximum: float = bar.maximum()
	var thumb := Thumb.thumb(ceili(maximum) + 1, bar.visible_units(), span)
	var travel := Layout.thumb_travel(span, thumb.pixels)
	var offset := Layout.thumb_position(travel, bar.range_control.value, maximum)
	var issue: String = ClassDB.class_call_static(BACKEND, &"party_scroll", generation, owner,
			thumb.time, offset, _clip(bar.up), _clip(bar.down))
	if not issue.is_empty(): return issue
	var bounds: Array[Rect2] = []
	for model in ["scrollbar_simple", "thumb", "pb_scrl_up", "pb_scrl_down", "track"]:
		var rect: Variant = ClassDB.class_call_static(BACKEND, &"party_bounds", generation, owner, model)
		if rect is String and not rect.is_empty(): return rect
		if not rect is Rect2: return "Missing CX party bounds for " + model
		bounds.append(rect)
	if not bar.apply_alloy_bounds(bounds[0], bounds[1], bounds[2], bounds[3], bounds[4], travel):
		return "Invalid CX party scrollbar input bounds"
	return ""
