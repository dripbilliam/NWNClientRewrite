extends PanelContainer
## Main-menu only. One explicit GET at a time, with no local data fallback.
signal back_requested
const Endpoints = preload("res://systems/native_data/crafting_endpoints.gd")
const Style = preload("res://systems/native_client_menu_style.gd")
const SUCCESS := Color("a6db9d")
const FAILURE := Color("ffac90")

var back_button := Button.new()
var selector := OptionButton.new()
var host := OptionButton.new()
var send := Button.new()
var address := Label.new()
var status := Label.new()
var summary := Label.new()
var preview := TextEdit.new()
var request: HTTPRequest
var started_ms: int

func _ready() -> void:
	var column := VBoxContainer.new()
	add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "Crafting Test"
	title.add_theme_color_override("font_color", Style.PICKER_GOLD)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	back_button.text = "Back"
	back_button.custom_minimum_size.x = 88
	back_button.pressed.connect(back_requested.emit)
	header.add_child(back_button)
	column.add_child(HSeparator.new())

	var controls := HBoxContainer.new()
	column.add_child(controls)
	for route in Endpoints.ROUTES:
		selector.add_item(route[0])
	selector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selector.item_selected.connect(select_endpoint)
	controls.add_child(selector)
	for hostname in Endpoints.HOSTS:
		host.add_item(hostname)
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.item_selected.connect(func(_index): select_endpoint(selector.selected))
	controls.add_child(host)
	send.text = "Send request"
	send.custom_minimum_size.x = 142
	send.pressed.connect(send_or_cancel)
	controls.add_child(send)
	for label in [address, status, summary]:
		# Measure wrapped text at panel width before the first container sort.
		label.size.x = 600
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		column.add_child(label)
	address.add_theme_color_override("font_color", Style.PICKER_GOLD)
	address.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	address.add_theme_font_override("font", ThemeDB.fallback_font)
	address.add_theme_font_size_override("font_size", 13)
	preview.editable = false
	preview.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.add_theme_color_override("font_readonly_color", Style.WHITE)
	preview.add_theme_font_override("font", ThemeDB.fallback_font)
	preview.add_theme_font_size_override("font_size", 14)
	column.add_child(preview)
	select_endpoint(Endpoints.SKILLS)
	visibility_changed.connect(func():
		if not is_visible_in_tree() and request != null: cancel())

func select_endpoint(index: int) -> void:
	host.visible = index != Endpoints.PAGE
	address.text = "GET  " + Endpoints.url(index, host.selected)
	status.text = "Ready"
	summary.text = "Expected: " + Endpoints.ROUTES[index][2]
	summary.add_theme_color_override("font_color", Style.WHITE)
	preview.text = ""
	preview.placeholder_text = "Response preview"

func send_or_cancel() -> void:
	if request != null:
		cancel()
		return
	if not is_visible_in_tree(): return
	request = HTTPRequest.new()
	request.timeout = 15.0
	request.body_size_limit = 4 * 1024 * 1024
	request.max_redirects = 0
	add_child(request)
	request.request_completed.connect(completed.bind(request))
	selector.disabled = true
	host.disabled = true
	send.text = "Cancel"
	select_endpoint(selector.selected)
	status.text = "Waiting for response..."
	started_ms = Time.get_ticks_msec()
	var accept := "text/html" if selector.selected == Endpoints.PAGE else "application/json"
	var error := request.request(Endpoints.url(selector.selected, host.selected), ["Accept: " + accept])
	if error != OK:
		finish("Request could not start", Endpoints.failure(error_string(error), ""))

func cancel() -> void:
	request.cancel_request()
	release_request()
	select_endpoint(selector.selected)
	status.text = "Cancelled"

func release_request() -> void:
	request.queue_free()
	request = null
	selector.disabled = false
	host.disabled = false
	send.text = "Send request"

func completed(result: int, code: int, headers: PackedStringArray, body: PackedByteArray, source: HTTPRequest) -> void:
	if source != request: return
	var elapsed := Time.get_ticks_msec() - started_ms
	if result != HTTPRequest.RESULT_SUCCESS:
		var reason := "Network error %d" % result
		match result:
			HTTPRequest.RESULT_CANT_RESOLVE: reason = "Could not resolve the website address."
			HTTPRequest.RESULT_CANT_CONNECT: reason = "Could not connect to the website."
			HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR: reason = "HTTPS certificate or connection error."
			HTTPRequest.RESULT_TIMEOUT: reason = "The request timed out after 15 seconds."
			HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED: reason = "Response exceeded the 4 MiB limit."
			HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED: reason = "The site redirected the request."
		finish("Request failed   /   %d ms" % elapsed, Endpoints.failure(reason, ""))
		return
	var mime := "Unknown type"
	for header in headers:
		if header.to_lower().begins_with("content-type:"):
			mime = header.split(":", true, 1)[1].get_slice(";", 0).strip_edges().left(48)
	var stats := "HTTP %d   /   %s   /   %d bytes   /   %d ms" % [code, mime, body.size(), elapsed]
	finish(stats, Endpoints.inspect(selector.selected, code, body.get_string_from_utf8()))

func finish(stats: String, report: Dictionary) -> void:
	release_request()
	status.text = stats
	summary.text = report.message
	summary.add_theme_color_override("font_color", SUCCESS if report.ok else FAILURE)
	preview.text = report.preview
	preview.scroll_vertical = 0
