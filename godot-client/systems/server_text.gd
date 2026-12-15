extends RefCounted

const NativeRichText = preload("res://systems/native_data/rich_text.gd")

# The host resolves NWN byte controls into literal spans. No HTML/BBCode from
# a server is interpreted. RichTextLabel's explicit push/add/pop API is used.
static func style(label: RichTextLabel) -> void:
	label.bbcode_enabled = false
	label.add_theme_color_override("default_color", Color(0.9, 0.88, 0.78))
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 3)
	label.add_theme_color_override("font_shadow_color", Color.BLACK)
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE

static func append(label: RichTextLabel, rich: Dictionary, fallback: Color = Color(0.9, 0.88, 0.78), count_characters: bool = false) -> int:
	var characters := 0
	if label.has_meta("native_text_color"): fallback=label.get_meta("native_text_color")
	var spans: Array = rich.get("spans", [{"text": rich.get("text", "")}])
	for part in spans:
		if not part is Dictionary:
			continue
		var color := str(part.get("color", ""))
		var valid := color.length() == 7 and color.begins_with("#") and color.substr(1).is_valid_hex_number(false)
		label.push_color(Color.html(color) if valid else fallback)
		var literal := str(part.get("text", ""))
		label.add_text(literal)
		label.pop()
		if count_characters:
			# Matches RichTextLabel.add_text(): CRLF becomes one line break per literal span.
			characters += literal.length() - literal.count("\r\n")
	return characters

static func set_text(label: RichTextLabel, rich: Dictionary) -> void:
	label.clear()
	append(label, rich)

# Inventory captions keep their Label's layout, drag target and plain text.
# Only names with native colors get a literal-span drawing layer.
static func set_caption(label: Label, source: String) -> String:
	if label.has_meta(&"native_caption_source") and label.get_meta(&"native_caption_source") == source:
		return label.text
	var rich := NativeRichText.parse(source)
	label.set_meta(&"native_caption_source", source)
	label.text = rich.text
	var colored: bool = rich.spans.any(func(span): return span.color != null)
	var view := label.get_node_or_null("NativeCaptionColors") as RichTextLabel
	if not colored:
		if view != null and view.visible:
			view.hide()
			label.self_modulate = view.get_meta(&"label_modulate")
		return label.text
	if view == null:
		view = RichTextLabel.new()
		view.name = "NativeCaptionColors"
		view.mouse_filter = Control.MOUSE_FILTER_IGNORE
		view.autowrap_mode = TextServer.AUTOWRAP_OFF
		view.scroll_active = false
		view.clip_contents = true
		view.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		label.add_child(view)
		view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.resized.connect(_layout_caption.bind(label, view))
		label.theme_changed.connect(_layout_caption.bind(label, view))
	if not view.visible or not view.has_meta(&"label_modulate"):
		view.set_meta(&"label_modulate", label.self_modulate)
	var transparent := label.self_modulate
	transparent.a = 0.0
	label.self_modulate = transparent
	view.set_meta(&"caption_spans", rich.spans)
	view.show()
	_layout_caption(label, view)
	return label.text

static func caption_source(label: Label) -> String:
	return label.get_meta(&"native_caption_source", label.text)

static func _layout_caption(label: Label, view: RichTextLabel) -> void:
	if not view.visible or not view.has_meta(&"caption_spans"):
		return
	var settings := label.label_settings
	var font: Font = settings.font if settings != null and settings.font != null else label.get_theme_font("font")
	var font_size := settings.font_size if settings != null else label.get_theme_font_size("font_size")
	var fallback := settings.font_color if settings != null else label.get_theme_color("font_color")
	view.add_theme_font_override("normal_font", font)
	view.add_theme_font_size_override("normal_font_size", font_size)
	view.add_theme_color_override("font_outline_color", settings.outline_color if settings != null else label.get_theme_color("font_outline_color"))
	view.add_theme_constant_override("outline_size", settings.outline_size if settings != null else label.get_theme_constant("outline_size"))
	view.horizontal_alignment = label.horizontal_alignment
	view.vertical_alignment = label.vertical_alignment
	view.text_direction = label.text_direction
	view.language = label.language
	var spans: Array = view.get_meta(&"caption_spans")
	if label.size.x > 0.0 and label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
		var line := TextLine.new()
		match label.text_direction:
			Control.TEXT_DIRECTION_LTR: line.direction = TextServer.DIRECTION_LTR
			Control.TEXT_DIRECTION_RTL: line.direction = TextServer.DIRECTION_RTL
			Control.TEXT_DIRECTION_INHERITED:
				line.direction = TextServer.DIRECTION_RTL if label.is_layout_rtl() else TextServer.DIRECTION_LTR
		line.add_string(label.text, font, font_size, label.language)
		line.width = label.size.x
		line.text_overrun_behavior = label.text_overrun_behavior
		line.get_line_width()
		var server := TextServerManager.get_primary_interface()
		var trim := server.shaped_text_get_trim_pos(line.get_rid())
		if trim >= 0:
			spans = _trim_caption(spans, trim, server.shaped_text_get_ellipsis_pos(line.get_rid()) >= 0)
	view.clear()
	append(view, {"spans": spans}, fallback)

static func _trim_caption(spans: Array, remaining: int, ellipsis: bool) -> Array:
	var output: Array = []
	var color: Variant = null
	for span in spans:
		if remaining <= 0:
			break
		var length := mini(remaining, span.text.length())
		color = span.color
		output.append({"text": span.text.left(length), "color": color})
		remaining -= length
	if ellipsis:
		output.append({"text": "…", "color": color})
	return output

static func label(rich: Dictionary, width: float = 500.0) -> RichTextLabel:
	var result := RichTextLabel.new()
	style(result)
	result.fit_content = true
	result.scroll_active = false
	result.custom_minimum_size.x = width
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	set_text(result, rich)
	return result

static func reply_button(rich: Dictionary, index: int) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var text := label({"spans": [{"text": "%s. " % index}] + rich.get("spans", [{"text": rich.get("text", "")}])})
	text.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	text.offset_left = 12
	text.offset_top = 8
	text.offset_right = -12
	text.offset_bottom = -8
	button.add_child(text)
	text.resized.connect(func(): button.custom_minimum_size.y = maxf(40, text.get_content_height() + 16))
	button.custom_minimum_size = Vector2(530, 40)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color(0.13, 0.14, 0.12, 0.98) if state == "hover" else Color(0.025, 0.03, 0.025, 0.98)
		box.border_color = Color(0.55, 0.48, 0.28)
		box.set_border_width_all(1)
		button.add_theme_stylebox_override(state, box)
	return button
