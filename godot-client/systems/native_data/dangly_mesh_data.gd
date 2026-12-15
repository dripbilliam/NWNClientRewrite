extends RefCounted
# Optional node.mesh.dangly payload. All position/constraint arrays are
# immutable inputs shared by the surfaces of one physical mesh. owner_part
# indexes model.nodes, even for synthetic material surfaces. Source positions
# are in Godot local axes. Constraint values retain the original 0–255 units.
# source_indices maps each rendered vertex to its row in those shared arrays.
const REVISION := "authored-dangly-mesh-1"


static func create(owner_part: int, positions: PackedVector3Array, constraints: PackedFloat32Array,
		displacement: float, tightness: float, period: float) -> Dictionary:
	if positions.is_empty() or positions.size() != constraints.size():
		return {}
	for scalar in [displacement, tightness, period]:
		if not is_finite(scalar) or scalar < 0.0:
			return {}
	for index in positions.size():
		var constraint := constraints[index]
		if not positions[index].is_finite() or not is_finite(constraint) or constraint < 0.0 or constraint > 255.0:
			return {}
	return {
		"owner_part": owner_part,
		"authored_positions": positions,
		"constraints": constraints,
		"source_indices": PackedInt32Array(),
		"displacement": displacement,
		"tightness": tightness,
		"period": period,
	}
