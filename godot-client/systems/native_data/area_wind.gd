extends RefCounted

const CUSTOM_FIELDS := ["e8", "ec", "f0", "f4", "f8", "fc"]

var parameters: Dictionary = {}
var area_signature: Array = []
var failure := ""
var closed := false

static func _f(value: float) -> float:
	return PackedFloat32Array([value])[0]

static func _field(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(_f(float(value)))

static func _radians(degrees: float) -> float:
	return _f(_f(float("%.6f" % degrees)) * _f(0.017453292))

func _reject(reason: String) -> bool:
	failure = reason
	area_signature.clear()
	parameters.clear()
	return false

func set_area(fields: Dictionary) -> bool:
	if closed:
		return _reject("Area wind owner is retired")
	var power: Variant = fields.get("e4")
	if not _field(power) or power < 0 or power > 3 or power != int(power):
		return _reject("Invalid area wind power")

	# The wire carries the six custom values only for power 3. Never
	# complete a partial update with values from the previous area.
	var signature := [power]
	for name: String in CUSTOM_FIELDS:
		var value: Variant = fields.get(name)
		if (power == 3 or fields.has(name)) and not _field(value):
			return _reject("Invalid area wind field " + name)
		signature.append(value)
	if signature == area_signature:
		return true

	var direction := [0.7071067690849304, 0.7071067690849304, 0.0]
	var magnitude := 0.0
	var yaw := 0.0
	var pitch := 0.0
	match int(power):
		1:
			magnitude = 1.0
			yaw = 100.0
			pitch = 3.0
		2:
			magnitude = 2.0
			yaw = 150.0
			pitch = 5.0
		3:
			direction = [_f(fields.e8), _f(fields.ec), _f(fields.f0)]
			magnitude = _f(fields.f4)
			yaw = _f(fields.f8)
			pitch = _f(fields.fc)

	# Original helper 7e6870 formats the float products and angles with
	# %f before the scene converts degrees to radians.
	var wind: Array = []
	for component: float in direction:
		var product := _f(_f(component) * magnitude)
		if not is_finite(product):
			return _reject("Invalid area wind vector")
		wind.append(_f(float("%.6f" % product)))
	parameters = {"wind": wind, "deviation": _radians(yaw), "pitch": _radians(pitch)}
	area_signature = signature
	failure = ""
	return true

func snapshot() -> Dictionary:
	return {"parameters": parameters.duplicate(true), "area_signature": area_signature.duplicate(),
		"closed": closed, "failure": failure}

func close() -> void:
	closed = true
	area_signature.clear()
	parameters.clear()
