extends RefCounted

const StockVector := preload("res://systems/native_data/native_model_lod_sphere.gd")
const LightPolicy := preload("res://systems/native_render/native_light_policy.gd")

# LightPartTriMesh (0x1400da970) expects source positions, normals, transforms
# and an already ordered list of admitted lights in the original coordinates.
# This produces private CPU data. Publication and mode switches belong to Scene.
static func bake(vertices: PackedFloat32Array, normals: PackedFloat32Array, origin: Vector3,
		orientation: Quaternion, seed: Vector3, use_white_seed: bool, lights: Array[Dictionary], hint: int) -> Dictionary:
	if vertices.size() != normals.size() or vertices.size() % 3 != 0:
		return {"error": "Static relight requires matching position and normal triples"}
	var colors := PackedByteArray()
	var directions := PackedFloat32Array()
	var writes_directions := hint == 2 or hint == 3
	colors.resize(vertices.size() / 3 * 4)
	if writes_directions: directions.resize(vertices.size())
	var base := Vector3.ONE if use_white_seed else seed
	var inverse := Quaternion(orientation.x, orientation.y, orientation.z, -orientation.w)
	for index in vertices.size() / 3:
		var offset := index * 3
		var position := origin + StockVector.rotate(orientation, read_vector(vertices, offset))
		var normal := StockVector.rotate(orientation, read_vector(normals, offset))
		var sample := light_vertex(position, normal, inverse, base, lights)
		var rgb: Vector3 = sample.color
		var color_offset := index * 4
		colors[color_offset] = pack_channel(rgb.x)
		colors[color_offset + 1] = pack_channel(rgb.y)
		colors[color_offset + 2] = pack_channel(rgb.z)
		colors[color_offset + 3] = 255
		if writes_directions:
			var direction: Vector3 = sample.direction
			directions[offset] = direction.x
			directions[offset + 1] = direction.y
			directions[offset + 2] = direction.z
	return {"rgba": colors, "directions": directions}

static func light_vertex(position: Vector3, normal: Vector3, inverse: Quaternion, seed: Vector3, lights: Array[Dictionary]) -> Dictionary:
	var rgb := seed
	var accumulated_direction := Vector3.ZERO
	var total_weight := 0.0
	var minimum_weight := LightPolicy.f(0.001)
	for light: Dictionary in lights:
		var radius := LightPolicy.f(float(light.radius))
		if radius == 0.0: continue
		var displacement: Vector3 = light.position - position
		var distance := LightPolicy.f(sqrt(squared_length(displacement)))
		if distance == 0.0: distance = LightPolicy.f(0.000001)
		var attenuation := LightPolicy.f(1.0 - LightPolicy.f(distance / radius))
		var direction := normalize(displacement * LightPolicy.f(1.0 / distance))
		var alignment := dot(direction, normal)
		if not light.ambient_only and alignment < 0.0: continue
		var factor := LightPolicy.f(attenuation * (1.0 if light.ambient_only else alignment))
		var term: Vector3 = light.color * factor
		if attenuation > 0.0: rgb += term
		# Weighting remains eligible outside the positive RGB attenuation gate.
		var channels := LightPolicy.f(LightPolicy.f(term.y + term.x) + term.z)
		var weight := maxf(minimum_weight, LightPolicy.f(channels * maxf(0.0, alignment)))
		var incoming := StockVector.rotate(inverse, normalize(displacement))
		if total_weight == 0.0: accumulated_direction = incoming
		else: accumulated_direction = normalize(incoming * weight + accumulated_direction * total_weight)
		total_weight = LightPolicy.f(total_weight + weight)
	return {"color": rgb, "direction": accumulated_direction}

static func read_vector(values: PackedFloat32Array, offset: int) -> Vector3:
	return Vector3(values[offset], values[offset + 1], values[offset + 2])

static func dot(a: Vector3, b: Vector3) -> float:
	return LightPolicy.f(LightPolicy.f(LightPolicy.f(a.x * b.x) + LightPolicy.f(a.y * b.y)) + LightPolicy.f(a.z * b.z))

static func squared_length(value: Vector3) -> float:
	return dot(value, value)

static func normalize(value: Vector3) -> Vector3:
	var squared := squared_length(value)
	if squared >= LightPolicy.f(0.99999) and squared <= LightPolicy.f(1.00001): return value
	if squared == 0.0: return Vector3.RIGHT
	return value * LightPolicy.f(sqrt(LightPolicy.f(1.0 / squared)))

static func pack_channel(value: float) -> int:
	return int(LightPolicy.f(LightPolicy.f(clampf(value, 0.0, 1.0) * 255.0) + 0.5))
