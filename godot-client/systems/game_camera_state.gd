extends RefCounted

# NWN coordinates and w,x,y,z quaternion order until presentation conversion.
# Keep original single-precision operation boundaries without per-frame JS IO.
const WALKING = [2,3,4,78,79,84,85,86,87]
const RAD := 0.017453292
const DEG := 57.295776
const DEFAULT_LIMITS := preload("res://systems/native_data/camera_limits.gd").DEFAULTS
const CameraLog = preload("res://systems/camera_log.gd")
const CameraObstruction = preload("res://systems/native_render/native_camera_obstruction.gd")
var obstruction := CameraObstruction.new()
var state: Dictionary = {}
var preferred_limits := DEFAULT_LIMITS.duplicate()
var limits_dirty := false
var dialog_zoom_enabled := true
var dialog_camera: Dictionary = {}
var _profile: Dictionary = {}
var _profile_adjusts_focus := false
var _profile_limits_distance := false
var _profile_geometry: Variant = null
var _profile_subject := Vector3.INF
var _profile_script_position := false
var _profile_recenter_delay := 0.0

func configure_profile(profile: Dictionary) -> void:
	_profile = profile
	_profile_adjusts_focus = (float(_profile.get("smoothing_seconds", 0.0)) > 0.0
		or float(_profile.get("shoulder_offset", 0.0)) != 0.0
		or float(_profile.get("height_offset", 0.0)) != 0.0)
	var limit_distance := profile.has("minDist") or profile.has("maxDist")
	limits_dirty = limits_dirty or _profile_limits_distance != limit_distance
	_profile_limits_distance = limit_distance
	_profile_geometry = null
	_profile_subject = Vector3.INF
	_profile_recenter_delay = 0.0

func clear_profile_input() -> void:
	for key in ["turn", "tilt", "speed", "turnDelta", "tiltDelta", "zoomImpulse"]:
		state[key] = 0.0
	state.predictionInputs = null
	state.manual = 0
	state.manualLatch = 0
	state.turning = 0

func set_profile_pitch(value: float) -> void:
	if state.locks.pitch or state.flags & 32 or _profile_script_position or not dialog_camera.is_empty(): return
	state.pitch = f(clampf(value, state.minPitch, state.maxPitch))

func has_adjusted_profile_focus() -> bool:
	return _profile_geometry != null

func profile_following(position: Vector3) -> bool:
	return _profile_subject.distance_to(position) < 0.05

func _profile_allowed() -> bool:
	return not _profile.is_empty() and not _profile_script_position and state.heightOverride == null and dialog_camera.is_empty()

func profile_steering_allowed() -> bool:
	return _profile.get("camera_relative_steering", false) and _profile_allowed()

func detached_view_allowed() -> bool:
	if state.get("position") == null or _profile_script_position or not dialog_camera.is_empty(): return false
	if state.flags != 0 or state.heightOverride != null or state.savedCamera != null or state.findClearView: return false
	for key in state.locks:
		if state.locks[key]: return false
	for key in state.rawLimits:
		if state.rawLimits[key] >= 0.0: return false
	return true

func _apply_profile_recenter(actor: Dictionary, seconds: float) -> bool:
	if not _profile.get("recenter", false) or not _profile_allowed() or actor.get("paused", false): return false
	if state.manual:
		_profile_recenter_delay = 0.8
		return true
	_profile_recenter_delay = maxf(0.0, _profile_recenter_delay - seconds)
	if _profile_recenter_delay > 0.0 or state.locks.yaw or state.flags & 16 or not actor.get("animation", 0) in WALKING:
		return true
	var delta := angle(f(actor.facing - state.yaw))
	if seconds > 0.0 and absf(delta) > 0.1:
		state.turn = f(clampf(delta * 5.0, -180.0, 180.0))
		if absf(state.turn * seconds) > absf(delta): state.turn = f(delta / seconds)
	return true

static func f(value: float) -> float: return Vector3(value,0,0).x
static func add(a: float,b: float) -> float: return f(a+b)
static func mul(a: float,b: float) -> float: return f(a*b)
static func sine(v: float) -> float: return f(sin(f(v)))
static func cosine(v: float) -> float: return f(cos(f(v)))
static func angle(value: float) -> float:
	# Reduce full turns before the signed half-turn test. At large
	# magnitudes, subtracting one turn in float32 can leave the same value.
	if absf(value) > 360.0: value = fmod(value, 360.0)
	while value < -180: value = add(value,360)
	while value > 180: value = add(value,-360)
	return value

static func product(a: Array,b: Array) -> Array:
	var w: float = a[0]; var x: float = a[1]; var y: float = a[2]; var z: float = a[3]
	var v: float = b[0]; var i: float = b[1]; var j: float = b[2]; var k: float = b[3]
	return [f(mul(w,v)-mul(x,i)-mul(y,j)-mul(z,k)),f(mul(w,i)+mul(x,v)+mul(y,k)-mul(z,j)),f(mul(w,j)-mul(x,k)+mul(y,v)+mul(z,i)),f(mul(w,k)+mul(x,j)-mul(y,i)+mul(z,v))]

static func quaternion(yaw: float,pitch: float) -> Array:
	var a := mul(mul(yaw,f(RAD)),0.5); var b := mul(mul(pitch,f(RAD)),0.5)
	return product([cosine(a),0,0,sine(a)],[cosine(b),sine(b),0,0])

static func interpolate(a: Array,b: Array,t: float) -> Array:
	var dot := add(add(add(mul(a[0],b[0]),mul(a[1],b[1])),mul(a[2],b[2])),mul(a[3],b[3]))
	if dot < 0:
		a = a.map(func(v): return -float(v)); dot = -dot
	var q: Array
	if absf(dot) >= 1: q = a.duplicate()
	else:
		var theta := f(acos(dot))
		if theta == 0: q = a.duplicate()
		else:
			var sin_theta := sine(theta)
			var bt := f(sine(mul(theta,t))/sin_theta)
			var at := f(sine(f(theta-mul(theta,t)))/sin_theta)
			q = []
			for index in 4: q.append(add(mul(a[index],at),mul(b[index],bt)))
	var square := add(add(add(mul(q[1],q[1]),mul(q[0],q[0])),mul(q[2],q[2])),mul(q[3],q[3]))
	if square == 1: return q
	if not square > 0: return [1.0,0.0,0.0,0.0]
	var scale := f(sqrt(f(1.0/square)))
	return q.map(func(v): return mul(v,scale))

static func quaternion_yaw(q: Array) -> float:
	var w: float = q[0]; var x: float = q[1]; var y: float = q[2]; var z: float = q[3]
	var a := mul(2,f(mul(x,y)-mul(w,z))); var b := f(1-mul(2,add(mul(z,z),mul(x,x))))
	return 0.0 if a == 0 and b == 0 else mul(f(atan2(-a,b)),f(DEG))

static func rate(s: Dictionary,axis: String,value: float,impulse: bool = false) -> bool:
	var block: int = {"yaw":16,"pitch":32,"zoom":64}.get(axis,0)
	if block == 0 or int(s.get("flags",0)) & block: return false
	var key := "speed" if axis == "zoom" else (("turnDelta" if impulse else "turn") if axis == "yaw" else ("tiltDelta" if impulse else "tilt"))
	s[key] = f(float(s.get(key,0))+f(value))
	if s.get("predictionInputs") == null: s.predictionInputs = {"tilt":0.0,"turn":0.0,"tiltDelta":0.0,"turnDelta":0.0,"speed":0.0}
	# Both native impulse setters write module150; yaw's prediction field is
	# intentionally tiltDelta, unlike the live Follow field turnDelta.
	var predicted := "speed" if axis == "zoom" else ("tiltDelta" if impulse else ("turn" if axis == "yaw" else "tilt"))
	s.predictionInputs[predicted] = s[key]
	if value != 0:
		s.manual = 1
		if axis == "yaw": s.yawEvent = 1
		if axis == "zoom": s.zoomEvent = 1
	return true

static func pointer(dx: float,dy: float,width: float) -> Dictionary:
	return {"yaw":f(f(f(dx*-75)*0.2)/f(f(width/1920)/0.01)),"pitch":f(f(f(-dy*75)*0.15)/f(f(width/1080)/0.01))}

static func steering(s: Dictionary,actor: Dictionary,seconds: float) -> void:
	if int(s.mode) == 1: return
	if int(actor.get("animation",0)) in WALKING:
		if s.get("wasIdle",0): s.manualLatch = 0; s.wasIdle = 0
	else: s.wasIdle = 1
	if s.get("manual",0): s.manualLatch = 1; s.turning = 0; return
	if s.get("manualLatch",0): return
	var yaw := quaternion_yaw(s.quaternion) if int(s.mode) == 0 else float(s.yaw)
	var facing: float = actor.facing
	var difference := angle(f(facing-yaw))
	if not actor.get("strafing",0):
		if difference > 90 and int(actor.get("strafe",0)) == 2: difference = -90
		elif difference < -90 and int(actor.get("strafe",0)) == 1: difference = 90
	if absf(difference) <= 1: s.turning = 0; return
	if int(s.mode) == 0:
		if absf(difference) > 30 or s.get("turning",0): rate(s,"yaw",clampf(difference,-90,90)); s.turning = 1
	else:
		var turn := clampf(mul(difference,5),-180,180)
		var remaining := angle(f(facing-add(mul(turn,f(seconds)),yaw)))
		if (turn > 0.0001 and remaining < 0.0001) or (turn < 0.0001 and remaining > 0.0001): turn = f(f(facing-yaw)/f(seconds))
		rate(s,"yaw",turn); s.turning = 1

static func follow(s: Dictionary,seconds: float,target: Array,profile: Variant = null) -> void:
	var dt := f(seconds)
	s.yaw = add(add(mul(dt,s.get("turn",0)),s.yaw),s.get("turnDelta",0)); s.turn = 0.0; s.turnDelta = 0.0
	if s.get("clampYaw",0): s.yaw = clampf(s.yaw,s.minYaw,s.maxYaw)
	s.pitch = add(add(mul(dt,s.get("tilt",0)),s.pitch),s.get("tiltDelta",0)); s.tilt = 0.0; s.tiltDelta = 0.0
	if s.get("clampPitch",0): s.pitch = maxf(minf(s.pitch,s.maxPitch),s.minPitch)
	s.distance = mul(f(pow(2,mul(mul(dt,s.get("speed",0)),-0.5))),s.distance); s.speed = 0.0
	if s.get("clampDist",0): s.distance = maxf(minf(s.distance,s.maxDist),s.minDist)
	var spring: float = s.spring
	var offset: Array = s.get("offset",[0,0,s.get("height",1)])
	if profile != null:
		var seconds_to_half := float(profile.get("smoothing_seconds", 0.0))
		if seconds_to_half > 0.0: spring = f(1.0 / seconds_to_half)
		var shoulder := float(profile.get("shoulder_offset", 0.0))
		var angle_radians := mul(s.yaw, RAD)
		offset = [add(offset[0], mul(shoulder, cosine(angle_radians))), add(offset[1], mul(shoulder, sine(angle_radians))),
			add(offset[2], float(profile.get("height_offset", 0.0)))]
	var alpha := f(1-f(pow(0.5,mul(dt,spring)))); var old := f(1-alpha)
	for index in 3: s.focus[index] = add(mul(add(target[index],offset[index]),alpha),mul(old,s.focus[index]))
	s.quaternion = interpolate(s.quaternion,quaternion(s.yaw,s.pitch),alpha)
	var q: Array = s.quaternion
	var axis := [mul(2,add(mul(q[0],q[2]),mul(q[1],q[3]))),mul(2,f(mul(q[2],q[3])-mul(q[0],q[1]))),f(1-mul(2,add(mul(q[2],q[2]),mul(q[1],q[1]))))]
	s.position = []
	for index in 3: s.position.append(add(mul(axis[index],s.distance),s.focus[index]))

func reset(mode: int = 1,height: float = 1,position: Variant = null,yaw: float = 0) -> void:
	obstruction.reset()
	_profile_script_position = false
	state = {"mode":mode,"appearanceHeight":height,"yaw":f(yaw),"pitch":50.0,"distance":20.0,"spring":750.0,"clampPitch":1,"minPitch":1.0,"maxPitch":89.0,"clampDist":1,"minDist":1.0,"maxDist":25.0,"clampYaw":0,"minYaw":0.0,"maxYaw":360.0,"turn":0.0,"tilt":0.0,"speed":0.0,"turnDelta":0.0,"tiltDelta":0.0,"zoomImpulse":0.0,"manual":0,"manualLatch":0,"turning":0,"wasIdle":1,"flags":0,"predictionInputs":null,"yawEvent":0,"zoomEvent":0}
	state.merge({"heightOverride":null,"modeAppearanceHeight":null,"rawLimits":{"minPitch":-1.0,"maxPitch":-1.0,"minDist":-1.0,"maxDist":-1.0},"effectiveLimits":DEFAULT_LIMITS.duplicate(),"locks":{"pitch":false,"distance":false,"yaw":false},"savedCamera":null,"scriptLocation":null,"rememberedPose":null,"findClearView":false})
	set_height(height)
	state.quaternion = quaternion(state.yaw,state.pitch)
	state.focus = null if position == null else [add(position[0],state.offset[0]),add(position[1],state.offset[1]),add(position[2],state.offset[2])]
	state.position = null
	limits_dirty = preferred_limits != DEFAULT_LIMITS
	dialog_camera.clear()

func set_height(height: float,preserve_override: bool = false) -> void:
	state.appearanceHeight = height
	state.defaultHeight = maxf(1,f(height-(0.5 if int(state.mode) == 1 else 0.0)))
	if not preserve_override: state.heightOverride = null
	state.height = state.defaultHeight if state.heightOverride == null else state.heightOverride
	state.offset = [0.0,0.0,state.height]

func set_mode(mode: int) -> bool:
	if mode not in [0,1,2]: return false
	if mode != int(state.mode):
		state.mode = mode; state.pitch = 50.0; state.distance = 20.0; set_height(state.appearanceHeight if state.modeAppearanceHeight == null else state.modeAppearanceHeight); state.manualLatch = 0; state.turning = 0
		for key in DEFAULT_LIMITS: state.effectiveLimits[key] = bound(key)
		for pair in [["pitch","minPitch","maxPitch"],["distance","minDist","maxDist"]]:
			if not state.locks[pair[0]]:
				state[pair[1]] = bound(pair[1]); state[pair[2]] = bound(pair[2])
	return true

func bound(key: String) -> float:
	var raw: Dictionary = state.rawLimits
	if raw[key] >= 0: return raw[key]
	var preferred := float(preferred_limits[key])
	if _profile_limits_distance:
		# A single server endpoint still limits the range offered by a profile.
		if key == "minDist" and raw.maxDist >= 0: return minf(preferred, raw.maxDist)
		if key == "maxDist" and raw.minDist >= 0: return maxf(preferred, raw.minDist)
	return preferred

func apply_full_limit(key: String) -> void:
	# Stock Actions 56–59 set the active axis directly from the cached
	# resolved endpoint. Follow still applies its normal script constraints.
	var axis := "pitch" if key.ends_with("Pitch") else "distance"
	state[axis]=state.effectiveLimits[key]
	state.manual=1

func set_preferred_limit(key: String,value: float) -> void:
	var runtime_value:=f(value)
	if preferred_limits[key]==runtime_value: return
	preferred_limits[key]=runtime_value
	limits_dirty=true

func refresh_limits(reset_pose: bool = true) -> void:
	if not limits_dirty: return
	limits_dirty=false
	var changed:=false
	for key: String in DEFAULT_LIMITS:
		var value:=bound(key)
		if state.effectiveLimits[key]!=value: changed=true
		state.effectiveLimits[key]=value
		var axis: String="pitch" if key.ends_with("Pitch") else "distance"
		if not state.locks[axis]: state[key]=value
	# 0x1407d0964 compares resolved bounds before rebuilding Follow. A
	# preference hidden by a server override leaves the active pose alone.
	if changed and reset_pose:
		state.pitch=50.0
		state.distance=20.0

func inherit_constraints(prior: Dictionary) -> void:
	if prior.is_empty(): return
	state.rawLimits=prior.rawLimits.duplicate()
	state.locks=prior.locks.duplicate()
	state.flags=prior.get("serverFlags", prior.flags)
	state.serverFlags=state.flags
	# Store/Restore belongs to the connection, independent of which
	# area's actor currently owns Follow.
	state.savedCamera = prior.get("savedCamera")
	# Native attachment allocates a fresh Follow. Its locked pitch and
	# distance bands start at the attachment defaults.
	if state.locks.pitch:
		state.minPitch=0.0
		state.maxPitch=360.0
	if state.locks.distance:
		state.minDist=0.0
		state.maxDist=10.0
	limits_dirty=true

static func finite_number(v: Variant) -> bool: return (v is int or v is float) and is_finite(float(v))
static func snap_command(v: float) -> float: return f(float("%.6f" % v))
func apply_command(command: Dictionary) -> bool:
	match command.get("kind",""):
		"camera-mode": return set_mode(int(command.get("mode",-1)))
		"camera-flags":
			var v: Variant = command.get("flags")
			if not finite_number(v) or float(v) != float(int(v)) or v < -2147483648 or v > 2147483647: return false
			state.serverFlags = int(v)
			state.flags = state.serverFlags
			return true
		"camera-store":
			state.savedCamera = {"mode":state.mode,"distance":state.distance,"yaw":state.yaw,"pitch":state.pitch}; return true
		"camera-restore":
			_profile_script_position = false
			if state.scriptLocation != null: state.scriptLocation.rate = 0
			var saved: Variant = state.savedCamera; state.savedCamera = null
			if saved != null:
				set_mode(int(saved.mode)); state.yaw = snap_command(saved.yaw); state.distance = snap_command(20 if saved.distance == 0 else saved.distance); state.pitch = snap_command(50 if saved.pitch == 0 else saved.pitch)
			return true
		"camera-height":
			if not finite_number(command.get("height")): return false
			state.heightOverride = null if command.height == 0 else f(command.height)
			state.height = state.defaultHeight if state.heightOverride == null else state.heightOverride; state.offset = [0.0,0.0,state.height]; return true
		"camera-limits":
			if not command.get("limits") is Dictionary: return false
			for key in DEFAULT_LIMITS:
				if not finite_number(command.limits.get(key)): return false
			for key in DEFAULT_LIMITS:
				var limit:=f(command.limits[key])
				if state.rawLimits[key]!=limit:
					state.rawLimits[key]=limit
					limits_dirty=true
			return true
		"camera-lock":
			var axis: String = command.get("axis",""); var locked: Variant = command.get("locked")
			if not state.locks.has(axis) or not locked is bool: return false
			state.locks[axis] = locked
			if axis == "yaw": state.minYaw = state.yaw if locked else 0.0; state.maxYaw = state.yaw if locked else 360.0; state.clampYaw = int(locked)
			else:
				var lo := "minPitch" if axis == "pitch" else "minDist"; var hi := "maxPitch" if axis == "pitch" else "maxDist"
				state[lo] = state[axis] if locked else bound(lo); state[hi] = state[axis] if locked else bound(hi)
				if not locked: state.effectiveLimits[lo] = state[lo]; state.effectiveLimits[hi] = state[hi]
			return true
		"camera-location":
			var mask: Variant = command.get("mask")
			if not finite_number(mask) or float(mask) != float(int(mask)) or mask < 0 or mask > 255: return false
			var fields := ["yawRadians","distance","pitch","transition"]
			for i in 4:
				if ((int(mask) & (1 << i)) != 0 or command.has(fields[i])) and not finite_number(command.get(fields[i])): return false
			var limits: Dictionary = state.effectiveLimits
			var distance := clampf(f(command.distance) if int(mask) & 2 else float(state.distance),limits.minDist,limits.maxDist)
			var pitch := clampf(f(command.pitch) if int(mask) & 4 else float(state.pitch),limits.minPitch,limits.maxPitch)
			var yaw := mul(f(f(command.yawRadians if int(mask) & 1 else state.yaw)-f(1.5707964)),f(DEG))
			if not is_finite(yaw): return false
			var speed: int = int(command.transition) if int(mask) & 8 else 0
			state.scriptLocation = {"distance":distance,"yaw":yaw,"pitch":pitch,"rate":speed if speed >= 0 and speed <= 180 else 0}
			_profile_script_position = true
			if state.scriptLocation.rate == 0:
				if int(mask) & 1: state.yaw = snap_command(yaw)
				if int(mask) & 2: state.distance = snap_command(distance)
				if int(mask) & 4: state.pitch = snap_command(pitch)
			return true
	return false

static func divide(a: float,b: float) -> float:
	if b == 0: return NAN if a == 0 else (INF if a > 0 else -INF)
	return f(a/b)

static func location(s: Dictionary,seconds: float,paused: bool = false) -> bool:
	var t: Variant = s.get("scriptLocation"); var epsilon := f(0.0001); var dt := f(seconds)
	if t == null or t.rate < epsilon: return true
	if paused: return false
	var delta := angle(f(t.yaw-s.yaw)); var pitch_delta := f(t.pitch-s.pitch)
	var ratio := CameraLog.evaluate(divide(t.distance,s.distance))
	var yaw_rate: float = t.rate; var pitch_rate: float
	var zoom_rate := divide(t.rate,absf(divide(90,CameraLog.evaluate(4))))
	var yaw_metric := absf(divide(delta,t.rate)); var zoom_metric := absf(mul(divide(-2,zoom_rate),ratio)); var pitch_metric := absf(divide(pitch_delta,divide(t.rate,f(3.6734693))))
	if not (yaw_metric > epsilon or zoom_metric > epsilon or pitch_metric > epsilon): return true
	if yaw_metric < zoom_metric or yaw_metric < pitch_metric:
		if zoom_metric < yaw_metric or zoom_metric < pitch_metric:
			yaw_rate = absf(divide(delta,pitch_metric)); pitch_rate = divide(t.rate,f(3.6734693)); zoom_rate = absf(divide(add(ratio,ratio),pitch_metric))
		else: yaw_rate = absf(divide(delta,zoom_metric)); pitch_rate = absf(divide(pitch_delta,zoom_metric))
	else: zoom_rate = absf(divide(add(ratio,ratio),yaw_metric)); pitch_rate = absf(divide(pitch_delta,yaw_metric))
	var current := angle(s.yaw); var target := angle(t.yaw); var difference := angle(f(target-current))
	var turn := -yaw_rate if difference < 0 else (yaw_rate if difference > 0 else 0.0); var next := add(mul(turn,dt),current)
	var yaw_done := true; var zoom_done := true; var pitch_done := true
	if (target < current and next < target) or (current < target and target < next): s.yaw = target
	elif current != target: rate(s,"yaw",turn); yaw_done = false
	if int(s.mode) != 2:
		var speed := zoom_rate if t.distance < s.distance else (-zoom_rate if t.distance > s.distance else 0.0)
		var predicted := mul(s.distance,f(pow(2,mul(mul(speed,dt),-0.5))))
		if (s.distance > t.distance and predicted < t.distance) or (s.distance < t.distance and predicted > t.distance): s.distance = t.distance
		elif s.distance != t.distance: rate(s,"zoom",speed); zoom_done = false
		var tilt := -pitch_rate if s.pitch > t.pitch else (pitch_rate if s.pitch < t.pitch else 0.0); var predicted_pitch := add(mul(tilt,dt),s.pitch)
		if (t.pitch < s.pitch and predicted_pitch < t.pitch) or (s.pitch < t.pitch and t.pitch < predicted_pitch): s.pitch = t.pitch
		elif s.pitch != t.pitch: rate(s,"pitch",tilt); pitch_done = false
	return yaw_done and zoom_done and pitch_done

func attach(position: Array,height: float = 1,creature: bool = true,find_clear: bool = false,clamps_enabled: bool = true) -> void:
	var pose: Variant = state.rememberedPose
	set_height(height if creature else 1.0)
	if not creature: state.defaultHeight = 1.0; state.height = 1.0; state.offset = [0.0,0.0,1.0]
	state.merge({"focus":position.map(func(v): return f(v)),"distance":8.0,"yaw":0.0,"pitch":state.effectiveLimits.maxPitch,"spring":750.0,"turn":0.0,"tilt":0.0,"speed":0.0,"turnDelta":0.0,"tiltDelta":0.0,"zoomImpulse":0.0,"clampYaw":0,"minYaw":0.0,"maxYaw":360.0,"clampPitch":int(clamps_enabled),"minPitch":0.0 if state.locks.pitch else state.effectiveLimits.minPitch,"maxPitch":360.0 if state.locks.pitch else state.effectiveLimits.maxPitch,"clampDist":int(clamps_enabled),"minDist":0.0 if state.locks.distance else state.effectiveLimits.minDist,"maxDist":10.0 if state.locks.distance else state.effectiveLimits.maxDist,"findClearView":find_clear},true)
	if pose != null and pose.distance != 0: state.merge(pose,true)

func apply_input_rate(axis: String,value: float,impulse: bool=false) -> void:
	if rate(state,axis,value,impulse) and value!=0.0 and not dialog_camera.is_empty():
		if axis=="yaw": dialog_camera.manual_yaw=true
		if axis=="zoom": dialog_camera.manual_zoom=true

func input(values: Dictionary) -> void:
	if values.has("yaw"): apply_input_rate("yaw",values.yaw,true)
	if values.has("pitch"): rate(state,"pitch",values.pitch,true)
	if values.has("zoom"): state.zoomImpulse = add(state.get("zoomImpulse",0),values.zoom)

# The native dialog mode is entered by a qualifying replies message. Further
# replies during the same phase leave the saved view and target intact.
func request_dialog_camera(speaker: int,opening: bool) -> void:
	if not dialog_zoom_enabled:
		dialog_camera.clear()
		return
	var phase:=int(dialog_camera.get("phase",0))
	if phase==(1 if opening else 2): return
	if not opening:
		if phase!=1 or (dialog_camera.manual_yaw and dialog_camera.manual_zoom):
			dialog_camera.clear()
		else:
			dialog_camera.phase=2
			dialog_camera.speaker=-1
		return
	var distance: float=dialog_camera.get("distance",0.0)
	var yaw: float=dialog_camera.get("yaw",0.0)
	if distance==0.0:
		distance=state.distance
		yaw=state.yaw
		dialog_camera={"phase":1,"speaker":speaker,"distance":distance,"yaw":yaw,"manual_yaw":false,"manual_zoom":false,"settled":false}
	else:
		dialog_camera.phase=1
		dialog_camera.speaker=speaker

func steer_dialog_yaw(target: float,speed: float,seconds: float) -> bool:
	var from:=angle(state.yaw)
	var to:=angle(target)
	var delta:=angle(f(to-from))
	var turn: float=signf(delta)*speed
	var next:=add(mul(turn,seconds),from)
	if (to<from and next<to) or (from<to and to<next):
		state.yaw=to
		return true
	if from==to: return true
	state.turn=turn
	return false

func steer_dialog_distance(target: float,speed: float,seconds: float) -> bool:
	if int(state.mode)==2: return true
	var from: float=state.distance
	if from==target: return true
	var rate_value: float=signf(from-target)*speed
	var next:=mul(from,f(pow(2,mul(mul(rate_value,seconds),-0.5))))
	if (target<from and next<target) or (from<target and target<next):
		state.distance=target
		return true
	state.speed=rate_value
	return false

func advance_dialog_camera(actor: Dictionary,seconds: float) -> bool:
	var dialog:=dialog_camera
	var complete:=true
	var both_manual: bool=dialog.manual_yaw and dialog.manual_zoom
	if not both_manual and not actor.get("paused",false):
		if dialog.phase==2:
			complete=step_dialog_camera(dialog.yaw,dialog.distance,seconds)
		elif not dialog.settled and actor.get("speaker") is Array:
			var speaker: Array=actor.speaker
			var player: Array=actor.position
			var dx:=f(speaker[0]-player[0])
			var dy:=f(speaker[1]-player[1])
			var heading:=0.0 if dx==0 and dy==0 else mul(f(atan2(-dx,dy)),f(DEG))
			var category: int=actor.get("sizeCategory",3)
			var distance:=9.0 if category==4 else (13.0 if category==5 else 6.5)
			complete=step_dialog_camera(add(heading,30.0),distance,seconds)
	if complete:
		dialog.settled=true
		if dialog.phase==2:
			dialog_camera.clear()
			return true
	return dialog.manual_yaw or dialog.manual_zoom

func step_dialog_camera(yaw: float,distance: float,seconds: float) -> bool:
	# 0x1407d1690 chooses the longer of the two transitions and derives the
	# faster axis's rate from that duration before applying Follow's bounds.
	var delta:=angle(f(yaw-state.yaw))
	var yaw_duration:=0.0 if dialog_camera.manual_yaw else absf(divide(delta,70.0))
	var zoom_log:=0.0 if dialog_camera.manual_zoom else CameraLog.evaluate(divide(distance,state.distance))
	var zoom_duration:=absf(mul(zoom_log,f(-0.8)))
	if yaw_duration<=f(0.0001) and zoom_duration<=f(0.0001): return true
	var yaw_done:=true
	var zoom_done:=true
	if yaw_duration>zoom_duration:
		yaw_done=steer_dialog_yaw(yaw,70.0,seconds)
		if not dialog_camera.manual_zoom:
			zoom_done=steer_dialog_distance(distance,absf(divide(add(zoom_log,zoom_log),yaw_duration)),seconds)
	else:
		if not dialog_camera.manual_yaw:
			yaw_done=steer_dialog_yaw(yaw,absf(divide(delta,zoom_duration)),seconds)
		zoom_done=steer_dialog_distance(distance,2.5,seconds)
	return yaw_done and zoom_done

func obstruction_prediction(focus: Array, speed: float, seconds: float, position: Array) -> Dictionary:
	var limits: Dictionary = state.effectiveLimits
	var prediction := {"focus":focus.duplicate(),"quaternion":state.quaternion,"yaw":state.yaw,"pitch":state.pitch,"distance":state.distance,"spring":750.0,"offset":[0.0,0.0,1.0],"clampYaw":0,"clampPitch":1,"minPitch":limits.minPitch,"maxPitch":limits.maxPitch,"clampDist":1,"minDist":limits.minDist,"maxDist":limits.maxDist}
	if state.predictionInputs is Dictionary: prediction.merge(state.predictionInputs,true)
	prediction.speed = speed
	if _profile_geometry != null: prediction.offset = state.offset
	follow(prediction,seconds,position,_profile_geometry)
	return prediction

# The game supplies dialog and scripted location rates to either Follow owner.
# CX already owns orientation, recentering, lag and offsets in its native walk.
func prepare_controls(actor: Dictionary,seconds: float,alloy: bool) -> bool:
	if not actor.get("position") is Array or not is_finite(seconds) or seconds < 0: return false
	if state.get("focus") == null: state.focus = [add(actor.position[0],state.offset[0]),add(actor.position[1],state.offset[1]),add(actor.position[2],state.offset[2])]
	var zoom: float = state.get("zoomImpulse",0)
	if not alloy: state.zoomImpulse = 0.0
	# A one-shot search owns this tick. Keep any script sent with the
	# attachment intact until CX has returned the new target's view.
	var searching: bool = alloy and state.findClearView
	var ordinary:=true
	if not dialog_camera.is_empty():
		if absf(zoom)>f(0.0001): apply_input_rate("zoom",zoom)
		zoom=0.0
		ordinary=advance_dialog_camera(actor,seconds)
	if ordinary:
		refresh_limits()
		rate(state,"yaw",0); rate(state,"pitch",0)
		# Camera-relative travel derives facing from this view. Following that
		# facing immediately would feed the view's own rotation back into input.
		if not alloy and not actor.get("camera_relative_drive", false):
			if _profile.is_empty() or not _apply_profile_recenter(actor,seconds): steering(state,actor,seconds)
		if not searching and location(state, seconds, bool(actor.get("paused", false))) and state.scriptLocation != null:
			state.scriptLocation.rate = 0
	_profile_geometry = null
	if not alloy and _profile_adjusts_focus and _profile_allowed():
		_profile_geometry = _profile
		_profile_subject = Vector3(actor.position[0],actor.position[2],-actor.position[1])
	if not searching:
		state.rememberedPose = {"distance":state.distance,"yaw":state.yaw,"pitch":state.pitch}
	if actor.has("obstruction"):
		var query_context: Dictionary = actor.obstruction
		var sample := _accepted_view if alloy else obstruction_prediction.bind(seconds,query_context.position)
		zoom = obstruction.step(state,query_context,seconds,zoom,query_context.query,sample)
	if absf(zoom) > f(0.0001): rate(state,"zoom",zoom)
	return true

# Pull-in uses the last accepted native pose. Never simulate another Follow
# tick to generate a candidate in a scene where CX owns the camera.
func _accepted_view(_focus: Array, _speed: float) -> Dictionary:
	return {"focus":state.focus, "position":state.position}

func accept_alloy_follow(value: Array) -> void:
	if not state.has("serverFlags"): state.serverFlags = state.flags
	state.flags = int(value[3])
	state.manualLatch = int(value[4])
	state.wasIdle = int(value[5])
	state.position = value.slice(7,10)
	state.quaternion = value.slice(10,14)
	state.focus = value.slice(15,18)
	state.yaw = value[18]
	state.pitch = value[19]
	state.distance = value[20]
	if state.predictionInputs is Dictionary:
		state.predictionInputs.turnDelta = value[21]
		state.predictionInputs.tiltDelta = value[22]
	state.turn = 0.0
	state.tilt = 0.0
	state.speed = 0.0
	state.turnDelta = 0.0
	state.tiltDelta = 0.0
	state.zoomImpulse = 0.0
	state.manual = 0

func update(actor: Dictionary,seconds: float) -> bool:
	if not prepare_controls(actor,seconds,false): return false
	follow(state,seconds,actor.position,_profile_geometry); state.manual = 0
	return true
