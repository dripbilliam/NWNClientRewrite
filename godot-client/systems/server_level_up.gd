extends Node

# One admission per server request. The active CX page owns all controls.
signal request(message: Dictionary)
signal presentation_reset
var wanted := false
var source_active := false
var request_serial := 0

func reset() -> void:
	wanted = false
	source_active = false
	request_serial += 1
	presentation_reset.emit()

func open() -> void:
	if wanted: return
	wanted = true
	request_serial += 1
	request.emit({"kind":"level-open"})

func activate_source(value: bool) -> void:
	source_active = wanted and value
