extends SceneTree

# Keep the original order of clip and retained-time reads. A clip provider
# can change the factor while resolving a length. The stride is already set.
const Gait := preload("res://systems/native_data/stock_gait_presentation.gd")
const EXPECTED := "a8717ffb9f0203d8e6d3b038460b963765af0d5ba08ce013cd1345fdfad74d8d"
var _calls := []
var _current := {}
var _mutate := false
var _checks := 0
var _digest := HashingContext.new()

func _clip(animation: int) -> float:
	_calls.append(["length", animation])
	if _mutate:
		_current.gait.factor = 0.8125000298023224
		_current.scale = 0.87500004
		_current.runDistance = 0.890625
	return 0.733333334 if animation == 2 else 1.1666666766

func _retained(animation: int) -> float:
	_calls.append(["retained", animation])
	return 0.29999999 if animation == 2 else 0.2468

func _row(code: int, rate: float, acceleration: float, script_mode: int) -> Dictionary:
	return {"active":true, "path":[Vector3.ONE], "animation":code, "walkDistance":0.91249999,
		"runDistance":1.234567896, "scale":0.799999985, "scale2":1.299999969,
		"gait":{"animation":code, "source_animation":code, "secondary_animation":2, "rate":rate,
			"script":script_mode, "acceleration":acceleration, "factor":0.666666675}}

func _check(row: Dictionary) -> void:
	_current = row
	_calls.clear()
	var result := Gait.request(row, _clip, _retained)
	_digest.update(var_to_bytes([result, _calls, row.gait.factor]))
	_checks += 1

func _initialize() -> void:
	_digest.start(HashingContext.HASH_SHA256)
	for code in [2,3,4,78,79,84,85,86,87]:
		for rate in [0.0,1500.12345,1999.99993,2000.000061,2323.7654]:
			for acceleration in [0.0,0.49999998,0.5,1.0,1.0000001]:
				for script_mode in [0,1]:
					for change in [false,true]:
						_mutate = change
						_check(_row(code, rate, acceleration, script_mode))
	for field in ["walkDistance","scale","scale2","runDistance"]:
		for value in [0.0,-1.0,NAN,INF,1e-37,1e35]:
			for code in [2,4,78]:
				var edge := _row(code, 2400.123, 0.75, 0)
				edge[field] = value
				edge.active = false
				edge.finished = true
				_check(edge)
	# The 4dc8f36f trace includes the returned values, arguments and callback order.
	var actual := _digest.finish().hex_encode()
	if actual != EXPECTED or _checks != 972:
		push_error("Changed gait input trace %s over %d requests" % [actual, _checks])
		quit(1)
		return
	print("Gait inputs and clip callbacks matched across 972 requests")
	quit(0)
