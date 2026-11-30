extends RefCounted

# Scene::SpawnTile (1400d41a0) tests the resolved original MDL, before the
# named Gob constructor can demand its LOD companion. Both MDL decoders emit
# the physical Part tree in preorder and retain its authored name bytes.
static func named_gob_marker(original: Dictionary, spawn_flags: int) -> int:
	if spawn_flags != 0 or original.is_empty():
		return -1
	var marker := _marker(original)
	if marker.is_empty():
		return -1
	var nodes: Array = original.get("nodes", [])
	for index in nodes.size():
		if str(nodes[index].get("name", "")) == marker:
			return index
	return -1

# CollapsePartTree (1400c5b60) visits the active primary's expanded Part
# children in breadth-first order. Matching children stay unflattened and
# the last match is retained under the Gob's original root anchor. The Part
# array supplied here must describe the already expanded active primary.
static func partition_active_parts(active: Dictionary, named_gob: bool) -> Dictionary:
	var nodes: Array = active.get("nodes", [])
	if nodes.is_empty():
		return {}
	var children: Array[Array] = []
	for _index in nodes.size():
		children.append([])
	if int(nodes[0].get("parent", -2)) != -1:
		return {}
	for index in range(1, nodes.size()):
		var parent := int(nodes[index].get("parent", -2))
		if parent < 0 or parent >= index:
			return {}
		children[parent].append(index)

	var marker := _marker(active) if named_gob else ""
	var static_parts := PackedInt32Array([0])
	var withheld_roots := PackedInt32Array()
	var cursor := 0
	while cursor < static_parts.size():
		for child: int in children[static_parts[cursor]]:
			if not marker.is_empty() and _equal_ascii_folded(str(nodes[child].get("name", "")), marker):
				withheld_roots.append(child)
			else:
				static_parts.append(child)
		cursor += 1
	if not named_gob:
		return {"static_parts": static_parts, "gob_anchor": -1, "gob_root": -1, "withheld_roots": withheld_roots}
	if withheld_roots.is_empty():
		return {}
	return {"static_parts": static_parts.slice(1), "gob_anchor": 0, "gob_root": withheld_roots[-1], "withheld_roots": withheld_roots}

static func _marker(model: Dictionary) -> String:
	var authored_name := str(model.get("name", ""))
	return authored_name.left(62) + "a" if not authored_name.is_empty() else ""

static func _equal_ascii_folded(left: String, right: String) -> bool:
	if left.length() != right.length():
		return false
	for index in left.length():
		var first := left.unicode_at(index)
		var second := right.unicode_at(index)
		first += 32 if first >= 65 and first <= 90 else 0
		second += 32 if second >= 65 and second <= 90 else 0
		if first != second:
			return false
	return true
