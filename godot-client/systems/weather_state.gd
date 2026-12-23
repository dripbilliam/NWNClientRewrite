extends RefCounted

# Original area requests and fade clock. CX owns the visible weather and
# returns the current row for the next request.
const F = preload("res://systems/area_environment_state.gd")
var current := 0
var target := 0
var remaining := 0

func request(type: int, enabled: bool) -> void:
	target = type if enabled else 0
	remaining = 6000

# Area update 1407e8f21 supplies the raw percentage before the selected
# receiver clamps it, changes the current emitter row or allocates models.
func advance_requests(milliseconds: int, fade_times: Dictionary, submit: Callable) -> void:
	if remaining == 0: return
	var feedback: Variant
	if milliseconds < remaining:
		var duration := int(fade_times.get(str(current),6000))
		var type := target if target != 0 else current
		# Original SUB EAX is zero-extended before CVTSI2SS RAX. Preserve
		# unsigned wrapping, including unusual custom FadeTime values.
		var numerator := (duration-remaining)&0xffffffff if target != 0 else remaining
		var ratio := F.f(F.f(float(numerator))/F.f(float(duration))) if duration != 0 else NAN if numerator == 0 else INF
		feedback = submit.call(type,F.f(ratio*100.0))
		remaining -= milliseconds
	else:
		remaining = 0
		feedback = submit.call(target,100.0 if target != 0 else 0.0)
	# The next FadeTime and stop request use the row left by the receiver.
	# CX can silence the stock emitter while retaining a different active row.
	if feedback is int and feedback >= 0: current = feedback

func snapshot() -> Dictionary:
	return {"current":current,"target":target,"remainingMs":remaining}
