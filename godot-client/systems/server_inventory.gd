extends RefCounted

signal presentation_status(phase: StringName)

var wanted := false
var alloy_notify := false
var layout_storage := ""
var blocked_store_generation := -1
var examine_mode := false

func reset() -> void:
	wanted = false
	alloy_notify = false
	blocked_store_generation = -1
	examine_mode = false

func open() -> void:
	if wanted: return
	wanted = true
	alloy_notify = true
	presentation_status.emit(&"open")

func close_inventory() -> void:
	if not wanted: return
	wanted = false
	alloy_notify = true
	presentation_status.emit(&"close")

func present_received(opened: bool) -> void:
	# Server 13/1 sets visibility without requesting a response, even on refresh.
	var changed := wanted != opened
	wanted = opened
	alloy_notify = false
	if changed: presentation_status.emit(&"server-open" if opened else &"server-close")
