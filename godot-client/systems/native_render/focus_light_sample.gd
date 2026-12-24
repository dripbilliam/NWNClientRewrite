extends RefCounted
# CX SceneFeed.LightingAt supplies the color. Gameplay keeps only the vision threshold.
const F=preload("res://systems/native_render/native_light_policy.gd")
var active:=false
func select(value: Vector3,present: bool=true) -> bool:
	# Missing scene returns false without replacing the remembered threshold state.
	if not present: return false
	var magnitude: float=value.length()
	if magnitude<=float(F.f(.35))*1.732: active=true
	elif magnitude>=float(F.f(.5))*1.732: active=false
	return active
