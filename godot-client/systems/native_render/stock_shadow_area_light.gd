extends RefCounted
## Physical PartLight records for a scene's stock sunlight Gob.

const Model = preload("res://systems/native_data/binary_model.gd")
const SUN_MODEL := "gidy_sun"
const SUN_DISTANCE := 9233.0927734375

enum ProjectionEdit { RETAIN, CLEAR, SELECT }

class LightPart extends RefCounted:
	var id: int
	var local_position: Vector3
	var position: Vector3
	var color: Vector3
	var radius: float
	var shadow_radius: float
	var vertical_displacement: float
	var kind: int
	var source_priority: int
	var ambient_only: bool
	var affect_dynamic: bool
	var shadow_enabled: bool

class FrameInput extends RefCounted:
	var world_id: int
	var generation: int
	var sun_id: int
	var lights: Array[LightPart] = []
	var projection_edit := ProjectionEdit.RETAIN
	var projection_id := 0

	func retained_flag_edits(other: FrameInput) -> Variant:
		if other == null or world_id != other.world_id or generation != other.generation \
				or sun_id != other.sun_id or lights.size() != other.lights.size():
			return null
		var edits: Array[Dictionary] = []
		for index in lights.size():
			var light := lights[index]
			var build_light := other.lights[index]
			if light.id != build_light.id:
				return null
			if light.shadow_enabled != build_light.shadow_enabled:
				edits.append({"id": light.id, "shadow_enabled": build_light.shadow_enabled})
		return edits

var _parts: Array[LightPart] = []
var _projection_order: Array[LightPart] = []

func load_parts(catalog: RefCounted) -> bool:
	if not _parts.is_empty() or catalog == null or not catalog.has_method("get_resource"):
		return false
	var parser := Model.new()
	var decoded: Dictionary = parser.parse(catalog.get_resource(SUN_MODEL, 2002))
	if decoded.is_empty(): return false
	var nodes: Array = decoded.nodes
	var transforms: Array[Transform3D] = []
	var children: Array[PackedInt32Array] = []
	var parts_at: Dictionary = {}
	var parts: Array[LightPart] = []
	for index in nodes.size():
		var node: Dictionary = nodes[index]
		# A referenced Part model requires the full model owner.
		if node.has("reference"): return false
		var orientation: Array = node.orientation
		var rotation := Quaternion(orientation[0], orientation[1], orientation[2], orientation[3])
		if not rotation.is_finite() or rotation.length_squared() == 0.0: return false
		var local := Transform3D(Basis(rotation.normalized()).scaled(Vector3.ONE * float(node.scale)), _vector(node.position))
		var parent: int = node.parent
		transforms.append(transforms[parent] * local if parent >= 0 else local)
		children.append(PackedInt32Array())
		if parent >= 0:
			var siblings := children[parent]
			siblings.append(index)
			children[parent] = siblings
		var properties: Dictionary = node.light
		if properties.is_empty(): continue
		var part := LightPart.new()
		part.id = part.get_instance_id()
		part.local_position = transforms[index].origin
		part.color = _vector(properties.color)
		part.radius = float(properties.radius)
		part.shadow_radius = float(properties.get("shadowradius", -1.0))
		part.vertical_displacement = float(properties.get("verticaldisplacement", 0.0))
		part.kind = int(properties.isdynamic)
		var priority := int(properties.lightpriority)
		part.source_priority = priority - 0x100000000 if priority >= 0x80000000 else priority
		part.ambient_only = bool(properties.ambientonly)
		part.affect_dynamic = bool(properties.affectdynamic)
		part.shadow_enabled = bool(properties.shadow)
		parts.append(part)
		parts_at[index] = part
	if parts.is_empty(): return false
	_parts = parts
	# Gob::CollectLights scans the Part tree in breadth-first order for the
	# projection identity. Physical registration retains the model's Part order.
	var queue := PackedInt32Array([0])
	var index := 0
	while index < queue.size():
		var node := queue[index]
		if parts_at.has(node): _projection_order.append(parts_at[node])
		queue.append_array(children[node])
		index += 1
	return true

static func _vector(components: Array) -> Vector3:
	return Vector3(components[0], components[1], components[2])

func publish(world_id: int, generation: int, direction: Vector3, ambient: Vector3, diffuse: Vector3,
		night: bool, moon_shadows: bool, sun_shadows: bool, effect_id: int, effect_light_id: int) -> FrameInput:
	var input := FrameInput.new()
	input.world_id = world_id
	input.generation = generation
	input.sun_id = get_instance_id()
	var sun_enabled := moon_shadows and effect_id == 0 if night else sun_shadows
	var position := direction * SUN_DISTANCE
	for part in _parts:
		var light := LightPart.new()
		light.id = part.id
		light.position = position + part.local_position
		light.color = ambient if part.ambient_only else diffuse
		light.radius = part.radius
		light.shadow_radius = part.shadow_radius
		light.vertical_displacement = part.vertical_displacement
		light.kind = part.kind
		light.source_priority = part.source_priority
		light.ambient_only = part.ambient_only
		light.affect_dynamic = part.affect_dynamic
		light.shadow_enabled = sun_enabled if part.kind != 0 or part.affect_dynamic else part.shadow_enabled
		input.lights.append(light)
	if sun_enabled:
		# A nonnull Gob without an eligible Part clears the old selector.
		input.projection_edit = ProjectionEdit.CLEAR
		for part in _projection_order:
			if not part.ambient_only and (part.kind != 0 or part.affect_dynamic or part.shadow_enabled):
				input.projection_edit = ProjectionEdit.SELECT
				input.projection_id = part.id
				break
	elif effect_id != 0:
		input.projection_edit = ProjectionEdit.SELECT if effect_light_id != 0 else ProjectionEdit.CLEAR
		input.projection_id = effect_light_id
	# A null source in AurSetDynamicProjectionLight leaves the selector alone.
	return input
