extends RefCounted
# CNWCCreature owns the generated movement byte across input actions and areas.
# The native host validates the same physical owner before encoding a wire send.

const MAX_SAFE_INTEGER := 9007199254740991
var _connection := -1
var _generated: Dictionary = {}

static func _unsigned(value: Variant, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 and value <= maximum and value == floor(value)

static func witness(connection: Variant, source: Dictionary) -> Dictionary:
	if not _unsigned(connection,MAX_SAFE_INTEGER) or source.get("objectType") != 5 or source.get("replicationRemoved",false) or source.get("destroyed",false):
		return {}
	var proof: Variant = source.get("nativeClockOwner")
	if not proof is Dictionary or proof.get("version") != 1 or proof.get("source") != "native-client-clock-owner-v1":
		return {}
	var epoch: Variant = proof.get("epoch")
	var token: Variant = proof.get("physicalToken")
	if proof.get("connection") != connection or proof.get("physicalCurrent") != true \
			or not _unsigned(epoch,MAX_SAFE_INTEGER) or epoch < 1 or not token is String or token.is_empty():
		return {}
	return {"connection":int(connection),"epoch":int(epoch),"physicalToken":token}

func reserve(connection: Variant, source: Dictionary) -> int:
	var proof := witness(connection,source)
	if proof.is_empty() or int(proof.connection) < _connection:
		return -1
	if _connection != int(proof.connection):
		_generated.clear()
		_connection = int(proof.connection)
	var key := "%d:%s"%[proof.epoch,proof.physicalToken]
	var sequence := (int(_generated.get(key,0))+1)&255
	_generated[key] = sequence
	return sequence
