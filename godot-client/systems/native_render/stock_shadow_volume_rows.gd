extends RefCounted

const Raster := preload("stock_shadow_raster.gd")

var _retained: Dictionary[int, Array] = {}
var _retained_builder := 0
var _retained_source: Dictionary = {}
var _retained_handles: Array[RID] = []
var _dynamic_handles: Array[RID] = []

static func valid_buckets(rows: Dictionary, allowed: Array[int]) -> bool:
	for bucket in rows:
		if not bucket is int or bucket not in allowed or not rows[bucket] is Array:
			return false
		for row in rows[bucket]:
			if not row is Dictionary:
				return false
			var vertices: Variant = row.get("vertices")
			var indices: Variant = row.get("indices")
			var pose: Variant = row.get("model_to_world")
			var clip: Variant = row.get("world_z_clip")
			if not vertices is PackedByteArray or vertices.is_empty() or vertices.size() % 16 != 0 \
				or not indices is PackedByteArray or indices.size() < 6 or indices.size() % 2 != 0 \
				or not pose is Transform3D or not pose.is_finite() or not clip is float or not is_finite(clip):
				return false
	return true

static func matches_retained(packet: Dictionary, world: int, generation: int, builder: int, light: int) -> bool:
	return builder != 0 and builder == light and packet.get("world") == world \
		and packet.get("generation") == generation and packet.get("builder_id") == builder \
		and packet.get("first_mode_one_id") == light and packet.get("buckets") is Dictionary \
		and valid_buckets(packet.buckets, [9, 10])

func retained(rd: RenderingDevice, format: int, builder: int, rows: Dictionary) -> Dictionary:
	if _retained_builder == builder and same_rows(_retained_source, rows):
		return {"available": true, "buckets": _retained}
	var handles: Array[RID] = []
	var next := _upload(rd, format, rows, handles)
	if not next.available:
		_release(rd, handles)
		return next
	_release(rd, _retained_handles)
	_retained_handles = handles
	_retained_builder = builder
	_retained_source = rows
	_retained.assign(next.buckets)
	return {"available": true, "buckets": _retained}

func dynamic(rd: RenderingDevice, format: int, rows: Dictionary) -> Dictionary:
	return _upload(rd, format, rows, _dynamic_handles)

func clear_frame(rd: RenderingDevice) -> void:
	_release(rd, _dynamic_handles)

func release(rd: RenderingDevice) -> void:
	clear_frame(rd)
	_release(rd, _retained_handles)
	_retained_builder = 0
	_retained_source = {}
	_retained.clear()

static func same_rows(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for bucket in a:
		var lhs: Array = a[bucket]
		var rhs: Variant = b.get(bucket)
		if not rhs is Array or lhs.size() != rhs.size():
			return false
		for index in lhs.size():
			if not is_same(lhs[index], rhs[index]):
				return false
	return true

static func _upload(rd: RenderingDevice, format: int, rows: Dictionary, handles: Array[RID]) -> Dictionary:
	var result: Dictionary[int, Array] = {}
	for bucket: int in rows:
		var volumes: Array[Raster.VolumeDraw] = []
		for row: Dictionary in rows[bucket]:
			var buffer := rd.vertex_buffer_create(row.vertices.size(), row.vertices)
			if not _keep(buffer, handles):
				return {"available": false}
			var vertices := rd.vertex_array_create(row.vertices.size() >> 4, format, [buffer])
			if not _keep(vertices, handles):
				return {"available": false}
			var index_buffer := rd.index_buffer_create(row.indices.size() >> 1, RenderingDevice.INDEX_BUFFER_FORMAT_UINT16, row.indices)
			if not _keep(index_buffer, handles):
				return {"available": false}
			var indices := rd.index_array_create(index_buffer, 0, row.indices.size() >> 1)
			if not _keep(indices, handles):
				return {"available": false}
			var volume := Raster.VolumeDraw.new()
			volume.vertices = vertices
			volume.indices = indices
			volume.model_to_world = row.model_to_world
			volume.world_z_clip = row.world_z_clip
			volumes.append(volume)
		result[bucket] = volumes
	return {"available": true, "buckets": result}

static func _keep(rid: RID, handles: Array[RID]) -> bool:
	if not rid.is_valid():
		return false
	handles.append(rid)
	return true

static func _release(rd: RenderingDevice, handles: Array[RID]) -> void:
	if rd != null:
		for index in range(handles.size() - 1, -1, -1):
			rd.free_rid(handles[index])
	handles.clear()
