extends RefCounted

# CNWCArea phase and UpdateSky own the sequence of requests. Only the
# selected scene implementation receives SetSkyAlpha(value, physical slot).
const F = preload("res://systems/area_environment_state.gd")
var completed := 1
var requested := 1
var last_period := -1
var last_cycle := false
var last_night := false

func update_sky(source: Dictionary, elapsed: float, begin: Callable, submit: Callable) -> void:
	var fields: Dictionary = source.fields
	var cycle := bool(fields.d8)
	var period := int(source.time.timeOfDay)
	var night := bool(fields.dc) if not cycle else period in [2, 3]
	var mode := "dawn" if cycle and period == 3 else "dusk" if cycle and period == 4 else "fixed"
	if last_period != period or last_cycle != cycle or last_night != bool(fields.dc):
		last_period = period
		last_cycle = cycle
		last_night = bool(fields.dc)
		completed = 3 if night else 1
		requested = completed
		begin.call(completed)
		if mode == "fixed": return
	advance_requests(mode, elapsed, float(source.minutesPerHour) * 60.0, night, submit)


func advance_requests(mode: String, elapsed: float, duration: float, night: bool, submit: Callable) -> void:
	if mode not in ["dawn", "dusk"]:
		submit.call(1.0, 3 if night else 1)
		return
	var t := minf(1.0, F.f(F.f(elapsed) / F.f(duration))) if duration > 0 else 1.0
	if t >= 1.0:
		requested = 1 if mode == "dawn" else 3
		completed = requested
		submit.call(1.0, requested)
		return
	var value := 1.0
	if t < F.f(.4):
		requested = 0 if mode == "dawn" else 2
		value = F.f(t * 2.5)
	elif t > F.f(.6):
		requested = 1 if mode == "dawn" else 3
		value = F.f(F.f(t - F.f(.6)) * 2.5)
	if completed != requested:
		value = clampf(value, 0.0, 1.0)
		if value >= F.f(.99): completed = requested; value = 1.0
		submit.call(value, requested)
