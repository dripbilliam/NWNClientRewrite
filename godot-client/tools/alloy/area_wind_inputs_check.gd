extends SceneTree

const AreaWind := preload("res://systems/native_data/area_wind.gd")
const CUSTOM := {"e4": 3.0, "e8": 0.1234567, "ec": -0.3333333, "f0": 1, "f4": 1.25, "f8": 90, "fc": -45}
var _failed := false

func _check(ok: bool, label: String) -> void:
	if ok: return
	_failed = true
	push_error(label)

func _accepted(owner: AreaWind, fields: Dictionary, expected: Array) -> void:
	var label := "Area wind power " + str(fields.e4)
	if not owner.set_area(fields):
		_check(false, label + " failed: " + owner.failure)
		return
	var actual := owner.parameters
	_check(owner.failure.is_empty() and owner.area_signature.size() == 7 and owner.area_signature[0] == fields.e4, label + " admission")
	_check(actual.wind + [actual.deviation, actual.pitch] == Array(PackedFloat32Array(expected)), label + " float inputs")

func _rejected(owner: AreaWind, fields: Dictionary, label: String) -> void:
	_check(owner.set_area(CUSTOM), label + " initial custom input")
	_check(not owner.set_area(fields) and not owner.failure.is_empty(), label + " accepted")
	_check(owner.parameters.is_empty() and owner.area_signature.is_empty(), label + " retained stale wind")
	_check(not owner.set_area(fields), label + " repeated invalid input accepted")
	_check(owner.set_area(CUSTOM) and owner.failure.is_empty() and not owner.parameters.is_empty(), label + " recovery")

func _initialize() -> void:
	var owner := AreaWind.new()
	_check(owner.parameters.is_empty() and owner.area_signature.is_empty(), "Wind before the first disclosure")
	_accepted(owner, {"e4": 0}, [0, 0, 0, 0, 0])
	_accepted(owner, {"e4": 1}, [0.707107, 0.707107, 0, 1.74532926, 0.052359879])
	_accepted(owner, {"e4": 2.0}, [1.414214, 1.414214, 0, 2.61799383, 0.08726646])
	var expected := [0.154321, -0.416667, 1.25, 1.57079637, -0.785398185]
	_accepted(owner, CUSTOM, expected)
	var saved := owner.snapshot()
	_accepted(owner, CUSTOM.duplicate(), expected)
	_check(owner.snapshot() == saved, "Identical area wind changed")
	var next := CUSTOM.duplicate()
	next.f4 = 0.0
	next.f8 = 0.00000041
	_accepted(owner, next, [0, 0, 0, 0, -0.785398185])
	_accepted(owner, {"e4": 0}, [0, 0, 0, 0, 0])
	_check(owner.area_signature == [0, null, null, null, null, null, null], "Custom wind leaked into calm area")
	_accepted(owner, CUSTOM, expected)
	_check(owner.snapshot() == saved, "Custom wind changed on return")
	saved.parameters.wind[0] = 5.0
	saved.area_signature[0] = 0
	_check(owner.parameters.wind[0] != 5.0 and owner.area_signature[0] == 3, "Diagnostic snapshot modified wind")

	_rejected(owner, {}, "Missing power")
	for bad in [null, true, "1", -1, 1.5, 4, NAN, INF]:
		_rejected(owner, {"e4": bad}, "Invalid power " + str(bad))
	for field: String in ["e8", "ec", "f0", "f4", "f8", "fc"]:
		var incomplete := CUSTOM.duplicate()
		incomplete.erase(field)
		_rejected(owner, incomplete, "Missing " + field)
		for bad in [null, false, "1.0", NAN, INF, -INF, 1.0e40]:
			incomplete[field] = bad
			_rejected(owner, incomplete, "Invalid " + field + " " + str(bad))
	_rejected(owner, {"e4": 1, "ec": INF}, "Malformed supplied field")
	var overflow := CUSTOM.duplicate()
	overflow.e8 = 1.0e30
	overflow.f4 = 1.0e30
	_rejected(owner, overflow, "Overflowing wind product")
	owner.close()
	owner.close()
	_check(owner.closed and not owner.set_area(CUSTOM) and owner.parameters.is_empty() and owner.area_signature.is_empty(), "Retired wind owner accepted input")
	if not _failed: print("Area wind inputs verified")
	quit(1 if _failed else 0)
