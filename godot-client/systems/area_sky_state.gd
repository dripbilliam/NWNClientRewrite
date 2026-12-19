extends "res://systems/area_sky_requests.gd"

var current := 1
var target := 1
var alpha := 0.0

func reset(index: int) -> void:
	current = index; target = index; completed = index; requested = index; alpha = 0.0

func set_alpha(value: float, index: int) -> void:
	if index == current: return
	alpha = maxf(0.0, F.f(value))
	if alpha >= 1.0:
		current = index; alpha = 0.0
		return
	target = index

func advance(mode: String, elapsed: float, duration: float, night: bool) -> void:
	advance_requests(mode, elapsed, duration, night, set_alpha)
