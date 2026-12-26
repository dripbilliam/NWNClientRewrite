extends RefCounted

# Original module-update1407d0197..1407d029b single-precision boundaries.
# The caller supplies the native camera behavior distance, not world depth.
static func f(v: float) -> float: return Vector3(v,0,0).x
static func fog_range(near_clip: float, clip: float, distance: float, amount: float, skybox: bool, show_sky: bool) -> Dictionary:
	var near := f(near_clip)
	var end := f(clip)
	if near >= end: end = f(near+f(.01))
	var begin := f(f(f(distance)-f(amount))+10.0)
	if begin >= end: begin = f(end-f(1.01))
	return {"start":begin,"end":end,"near":near,"far":f(maxf(end,45.0)+(90.0 if skybox and show_sky else 0.0))}
