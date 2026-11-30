extends RefCounted

const EffectModel = preload("res://systems/native_render/effect_model.gd")
const MotionMath = preload("res://systems/native_render/particle_math.gd")
const NativeCells = preload("res://systems/native_data/area_border.gd")
const NativeDecimal = preload("res://systems/native_data/ruleset_cache.gd")
const RESOURCES := [&"fx_shadow_s", &"fx_shadow_m", &"fx_shadow_l"]

static func resource_name(object_type: int, size: Variant) -> StringName:
	match object_type:
		5:
			# CNWCCreature 0x1407fd3d0 defaults an unavailable SIZECATEGORY to 3.
			if not size is int:
				return RESOURCES[1]
			return RESOURCES[0] if size in [1, 2] else RESOURCES[2] if size in [4, 5] else RESOURCES[1]
		9:
			# CNWCPlaceable 0x1408708c0 exits if the ShadowSize lookup fails.
			if not size is int:
				return &""
			return RESOURCES[0] if size == 0 else RESOURCES[2] if size == 2 else RESOURCES[1]
	return &""

static func placeable_shadow_resource(table: Dictionary, appearance: int) -> Dictionary:
	var rows: Variant = table.get("orderedRows")
	var columns: Variant = table.get("columns")
	if not rows is Array or not columns is Array:
		return {"available": false, "resource": &"", "reason": "placeable-rules-unavailable"}
	# CNWCPlaceable passes the WORD appearance to C2DA::GetINTEntry and
	# checks the BOOL. An absent row/column discards the converted default.
	var index := appearance & 65535
	if index >= rows.size() or not columns.any(func(name: Variant) -> bool: return NativeCells.lower(str(name)) == "shadowsize"):
		return {"available": true, "resource": &""}
	if not rows[index] is Dictionary:
		return {"available": false, "resource": &"", "reason": "placeable-rules-unavailable"}
	var cell := NativeCells.native_cell(table, index, "ShadowSize")
	if cell.is_empty():
		return {"available": true, "resource": &""}
	if cell.length() > 2 and cell.left(2).to_lower() == "0x":
		var digits := ""
		for character in cell.substr(2).to_lower():
			if not character in "0123456789abcdef":
				break
			digits += character
		# Stock ignores sscanf's success flag, leaving its uninitialized output
		# unresolved on malformed hex. Keep such rows outside this owner.
		if digits.is_empty() or digits.length() > 8:
			return {"available": false, "resource": &"", "reason": "placeable-shadow-size-hex-unresolved"}
		return {"available": true, "resource": resource_name(9, NativeCells.i32(digits.hex_to_int()))}
	return {"available": true, "resource": resource_name(9, NativeDecimal.atoi(cell))}

static func support_orientation(normal: Vector3) -> Quaternion:
	# RotationArc of native +Z to the stored support normal, 0x14022e1c0.
	# The one-argument normalization uses the stock float thresholds.
	var xy := MotionMath.f(MotionMath.f(normal.x * normal.x) + MotionMath.f(normal.y * normal.y))
	var length_squared := MotionMath.f(xy + MotionMath.f(normal.z * normal.z))
	if length_squared == 0.0:
		normal = Vector3.RIGHT
	elif length_squared < 0.9999899864196777 or length_squared > 1.0000100135803223:
		var inverse := MotionMath.f(sqrt(MotionMath.f(1.0 / length_squared)))
		normal *= inverse
	if normal.z <= -1.0:
		return Quaternion(1.0, 0.0, 0.0, 0.0)
	var scale := MotionMath.f(sqrt(MotionMath.f(2.0 * MotionMath.f(1.0 + normal.z))))
	# Coordinate adaptation from NWN to Godot maps (x, y, z) to (x, z, -y).
	return Quaternion(MotionMath.f(-normal.y / scale), 0.0, MotionMath.f(-normal.x / scale), MotionMath.f(scale * 0.5))

static func create(parent: Node3D, bundle: Dictionary, pool) -> EffectModel:
	if not is_instance_valid(parent) or not parent.is_inside_tree() or not is_instance_valid(pool):
		return null
	if str(bundle.get("error", "missing")) != "" or StringName(bundle.get("resource_name", "")) not in RESOURCES:
		return null
	var blob := EffectModel.new()
	blob.name = "shadowblob"
	blob.hide()
	blob.set_meta("native_nonblocking_effect", true)
	parent.add_child(blob)
	if not blob.load_model(bundle, pool):
		blob.retire()
		return null
	# The original Gob's TurnOffShadows applies even to a resource override.
	for mesh: MeshInstance3D in blob.meshes:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return blob

static func attach(blob: EffectModel, root_part: Node3D, orientation: Quaternion) -> bool:
	if not is_instance_valid(blob) or not is_instance_valid(root_part) or not root_part.is_inside_tree() or not orientation.is_finite() or orientation.length_squared() == 0.0:
		return false
	if not blob.attach_to(root_part, 3):
		return false
	# Mode 3 follows the current Part position and preserves this orientation.
	blob.global_basis = Basis(orientation.normalized())
	blob.show()
	return true

static func detach(blob: EffectModel) -> void:
	if not is_instance_valid(blob):
		return
	blob.detach()
	blob.hide()
