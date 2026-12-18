extends RefCounted
## Rigid props keep fixed pose addresses until their verified layout changes.
## Retain the source order too, since the original draw order was sorted by
## blend mode and texture and may change when an individual instance fades.
var poses := PackedFloat32Array()
var batches: Array[Dictionary] = []
var parts: Array[MeshInstance3D] = []
var _order := PackedInt32Array()
var _rows: Array[Dictionary] = []
var _nodes: Array[MeshInstance3D] = []

func capture(source: Array[MeshInstance3D], members: Array[MeshInstance3D], draws: Array[Dictionary],
		data: PackedFloat32Array, geometry: Dictionary) -> void:
	if data.is_empty() or data.size() != members.size() * 16:
		return
	# A mesh can have multiple surfaces. Identify each occurrence by its
	# mesh instance and the geometry ID of the individual surface.
	var slots := {}
	for draw in draws:
		for i in draw.count:
			var node := members[_rows.size()]
			if not slots.has(node):
				slots[node] = {}
			slots[node][draw.id] = _rows.size()
			_rows.append(draw)
	for node in source:
		for id in geometry[node.mesh]:
			_order.append(slots[node][id])
	_nodes = members
	batches = draws
	parts = members
	poses = data

func regroup(modes: PackedInt32Array) -> void:
	# Match the cold path's insertion order for geometry and texture. Merge
	# contiguous runs only. Never mutate rows owned by a submitted frame.
	var groups := [{}, {}, {}]
	for slot in _order:
		var base := _rows[slot]
		var mode := modes[slot]
		var bucket: Dictionary = groups[mode]
		if not bucket.has(base.id):
			bucket[base.id] = {}
		var textures: Dictionary = bucket[base.id]
		if not textures.has(base.texture):
			textures[base.texture] = []
		var runs: Array = textures[base.texture]
		if not runs.is_empty():
			var last: Dictionary = runs.back()
			if last.sampling == base.sampling and last.offset + last.count * 4 == slot * 4:
				last.count += 1
				continue
		var row := base.duplicate()
		row.offset = slot * 4
		row.mode = mode
		row.count = 1
		runs.append(row)
	batches = []
	parts = []
	for mode in [0, 2, 1]:
		var bucket: Dictionary = groups[mode]
		for id in bucket:
			for texture in bucket[id]:
				for run: Dictionary in bucket[id][texture]:
					batches.append(run)
					var first: int = run.offset / 4
					for i in run.count:
						parts.append(_nodes[first + i])
