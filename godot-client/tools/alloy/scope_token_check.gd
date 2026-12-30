extends SceneTree

# Exercise both public receipts on either source tree. Their input is the
# two ordered lifetime carriers, including absent disclosure and JSON numbers.
const Reveal := preload("res://systems/native_render/native_scene_visibility.gd")
const Fields := preload("res://systems/native_render/native_creature_visibility_fields.gd")
const MAX_ID := 4294967295

var checks := 0
var failures := []

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _scope(token: Variant, freeze: bool) -> Dictionary:
	return Reveal.scope_value({"connection_epoch":"session", "area_generation":2.0,
		"area_id":3, "controlled_id":4.0, "controlled_lifetime":token}, freeze)

func _case(token: Variant, allowed: bool, label: String) -> void:
	_check(Fields.valid_token(token) == allowed, label + " local")
	var ordinary := _scope(token, false)
	var sealed_scope := _scope(token, true)
	var wire := Reveal.wire_scope({"kind":"raw-tile-visibility", "connection":1.0,
		"generation":2, "areaId":3.0, "actorId":4, "lifetime":token})
	_check(ordinary.is_empty() != allowed, label + " ordinary")
	_check(sealed_scope.is_empty() != allowed, label + " sealed")
	_check(wire.is_empty() != allowed, label + " wire")
	if not allowed or ordinary.is_empty() or sealed_scope.is_empty() or wire.is_empty(): return
	var rows: Array = ordinary.controlled_lifetime
	var frozen: Array = sealed_scope.controlled_lifetime
	_check(ordinary == sealed_scope and wire.controlled_lifetime == rows, label + " equivalent")
	_check(not ordinary.is_read_only() and not rows.is_read_only() and not rows[0].is_read_only()
		and not rows[1].is_read_only(), label + " writable output")
	_check(sealed_scope.is_read_only() and frozen.is_read_only() and frozen[0].is_read_only()
		and frozen[1].is_read_only(), label + " recursive freeze")
	_check(not is_same(rows, token) and not is_same(frozen, token) and not is_same(rows, frozen),
		label + " detached arrays")
	for i: int in 2:
		_check(not is_same(rows[i], token[i]) and not is_same(frozen[i], token[i])
			and not is_same(rows[i], frozen[i]), label + " detached row")
		_check(rows[i][0] is String and rows[i][0] == token[i][0] and is_same(rows[i][1], token[i][1])
			and (rows[i][2] is int and rows[i][2] == token[i][2] if token[i][1] else rows[i][2] == null),
			label + " normalized row")

func _initialize() -> void:
	var first := ["nativeLifetime", true, 7.0]
	var second := ["disclosureLifetime", true, 9.0]
	var absent := ["disclosureLifetime", false, null]
	_case([first, second], true, "decoded pair")
	_case([first, absent], true, "no disclosure")
	for value in [0, -0.0, 1.0, MAX_ID, 4294967295.0]:
		_case([["nativeLifetime", true, value], ["disclosureLifetime", true, value]], true, "limit " + str(value))
	for token in [null, {}, [], PackedInt32Array([1,2]), [first], [first, second, second], [second, first],
			[null, second], [first, {}], [[], second], [first, ["disclosureLifetime", true]],
			[["nativeLifetime", true, 7, 0], second], [["nativeLifetime", false, null], second],
			[["nativeLifetime", false, 7], second], [first, ["disclosureLifetime", false, 0]],
			[["nativeLifetime ", true, 7], second], [first, ["clientKnownLifetime", true, 9]]]:
		_case(token, false, "shape " + str(token))
	for flag in [0, 1, 0.0, 1.0, null, "true"]:
		_case([["nativeLifetime", flag, 7], second], false, "native flag " + str(flag))
		_case([first, ["disclosureLifetime", flag, 9]], false, "disclosure flag " + str(flag))
	for value in [null, true, false, "7", -1, -0.125, 0.5, MAX_ID + 1, 4294967296.0, NAN, INF, -INF]:
		_case([["nativeLifetime", true, value], second], false, "native value " + str(value))
		_case([first, ["disclosureLifetime", true, value]], false, "disclosure value " + str(value))
	var source := [first, second]
	var frozen := _scope(source, true)
	_check(not source.is_read_only() and not first.is_read_only() and not second.is_read_only(),
		"caller retains writable inputs")
	if not first.is_read_only() and not frozen.is_empty():
		first[2] = -1
		_case(source, false, "edited input")
		_check(frozen.controlled_lifetime[0][2] == 7, "admitted snapshot survives edit")
		_case(frozen.controlled_lifetime, true, "frozen token can be read")
	print("SCOPE_TOKEN_CHECK checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)
