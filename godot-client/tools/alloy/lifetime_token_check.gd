extends SceneTree

# Pure lifetime data only. Use the same file on both source trees.
const Lifetime := preload("res://systems/native_data/entity_presentation_lifetime.gd")
var checks := 0
var failures := []
var trace := []

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _expect(label: String, source: Dictionary, expected: Array) -> void:
	var before := var_to_bytes(source)
	var token := Lifetime.token(source)
	var other := Lifetime.token(source)
	var encoded := var_to_bytes(token)
	trace.append(encoded)
	_check(encoded == var_to_bytes(expected), label + " token types and order")
	_check(Lifetime.matches(source, token) and Lifetime.matches(source, bytes_to_var(encoded)),
		label + " match and binary round trip")
	_check(not is_same(token, other) and not is_same(token[0], other[0])
		and not is_same(token[1], other[1]) and not is_same(token[0], token[1]), label + " distinct rows")
	token[0][1] = not token[0][1]
	token[1][2] = -1
	_check(not Lifetime.matches(source, token) and var_to_bytes(other) == encoded
		and var_to_bytes(source) == before, label + " detached mutation")

func _initialize() -> void:
	var neither := [["nativeLifetime", false, null], ["disclosureLifetime", false, null]]
	var known := [["nativeLifetime", true, 7], ["disclosureLifetime", true, 9]]
	var missing := [["nativeLifetime", true, 7], ["disclosureLifetime", false, null]]
	_expect("absent", {}, neither)
	_expect("legacy", {"nativeLifetime":7, "disclosureLifetime":9}, known)
	_expect("native only", {"nativeLifetime":7.0}, missing)
	_expect("disclosure only", {"clientKnownLifetime":9}, [["nativeLifetime",false,null], ["disclosureLifetime",true,9]])
	_expect("signed zero", {"nativeLifetime":-0.0, "clientKnownLifetime":0}, [["nativeLifetime",true,0], ["disclosureLifetime",true,0]])
	_expect("wide", {"nativeLifetime":4294967296, "clientKnownLifetime":float(9007199254740991)},
		[["nativeLifetime",true,4294967296], ["disclosureLifetime",true,9007199254740991]])
	# A JSON number and the integer immediately beyond its exact range
	# must not identify the same lifetime when an int token is available.
	const LIMIT := 9007199254740992
	var whole := {"nativeLifetime":float(LIMIT),"clientKnownLifetime":float(LIMIT)}
	var adjacent := Lifetime.token({"nativeLifetime":LIMIT,"clientKnownLifetime":LIMIT + 1})
	_check(Lifetime.matches(whole, Lifetime.token(whole)), "Exact wide carrier")
	_check(not Lifetime.matches(whole, adjacent), "Do not round an adjacent integer token")
	_check(Lifetime.matches({"nativeLifetime":LIMIT,"clientKnownLifetime":LIMIT + 1}, adjacent), "Keep full integer range")
	for invalid_number in [7.000000000000001, 6.999999999999999, 0.5, -7.0, NAN, INF, -INF]:
		_check(not Lifetime.matches({"nativeLifetime":invalid_number, "clientKnownLifetime":9.0}, known),
			"Reject nonmatching native carrier " + str(invalid_number))
		_check(not Lifetime.matches({"nativeLifetime":7.0, "clientKnownLifetime":invalid_number}, known),
			"Reject nonmatching known carrier " + str(invalid_number))
	var wire: Dictionary = JSON.parse_string('{"nativeLifetime":7,"disclosureLifetime":3,"clientKnownLifetime":9}')
	_expect("wire priority", wire, known)
	var saved := Lifetime.token(wire)
	wire.clientKnownLifetime = null
	_expect("explicit null", wire, missing)
	_check(not Lifetime.matches(wire, saved), "mutation retires token")
	wire.erase("clientKnownLifetime")
	_check(Lifetime.matches(wire, [["nativeLifetime",true,7], ["disclosureLifetime",true,3]]),
		"absent canonical key restores alias")
	for value in [null, -1, -0.25, 0.5, "9", true, false, NAN, INF, -INF, [], {}]:
		_expect("bad canonical " + str(value), {"nativeLifetime":7, "clientKnownLifetime":value, "disclosureLifetime":9}, missing)
		_expect("bad pair " + str(value), {"nativeLifetime":value, "disclosureLifetime":value}, neither)
	var source := {"nativeLifetime":7, "clientKnownLifetime":9.0}
	for invalid in [null, {}, [], [known[0]], [known[0], known[1], known[1]], [known[1], known[0]],
			[null, known[1]], [known[0], []], [["nativeLifetime",true], known[1]],
			[["nativeLifetime",true,7.0], known[1]], [known[0], ["disclosureLifetime",true,9.0]],
			[["nativeLifetime",1,7], known[1]], [known[0], ["disclosureLifetime",1,9]],
			[known[0], ["clientKnownLifetime",true,9]], [known[0], ["disclosureLifetime",true,10]]]:
		_check(not Lifetime.matches(source, invalid), "malformed expected " + str(invalid))
	_check(not Lifetime.matches({}, [["nativeLifetime",false,0], neither[1]]), "absent needs null")
	var hash_context := HashingContext.new()
	hash_context.start(HashingContext.HASH_SHA256)
	hash_context.update(var_to_bytes(trace))
	var digest := hash_context.finish().hex_encode()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--expected="):
			_check(arg.trim_prefix("--expected=") == digest, "baseline token byte transcript")
	print("LIFETIME_TOKEN_CHECK checks=", checks, " sha256=", digest, " failures=", failures)
	quit(0 if failures.is_empty() else 1)
