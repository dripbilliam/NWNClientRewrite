extends RefCounted

const TileAdmission = preload("res://systems/native_render/native_tile_model_lod_admission.gd")
const RetainedSource = preload("res://systems/native_render/stock_retained_shadow_source.gd")
const AreaLight = preload("res://systems/native_render/stock_shadow_area_light.gd")
const STATIC_REFERENCE_ANCHOR := &"native_env_shadow_static_anchor"

# The stock shadowstaticgeom switch gates BSP mesh projections and the
# retained BSP shadow draw. Only the owner that admitted the physical Parts
# to the static scene supplies their indices. A stationary Gob is still a Gob.
var _enabled := true
var _retired := false
var _casters: Dictionary = {}
var _references: Dictionary = {}
var _retained_source: RetainedSource

func enable_retained_source() -> bool:
	if _retired or _retained_source != null or not RetainedSource.supported():
		return false
	_retained_source = RetainedSource.new()
	return true

func has_retained_source() -> bool:
	return _retained_source != null

func retained_packet(lights: AreaLight.FrameInput, builder_id: int, first_id: int, visible_tiles: PackedInt32Array,
		near: Plane, far: Plane, flip: bool) -> Dictionary:
	return _retained_source.packet(lights, builder_id, first_id, visible_tiles, near, far, flip) if _enabled and _retained_source != null else {}

func track_stamped_model(placement: Node3D, model: Dictionary, selected_tile_gob := false,
		tile_index := -1, source_sha := "") -> int:
	var named_gob := selected_tile_gob or TileAdmission.named_gob_marker(model, 0) >= 0
	var partition := TileAdmission.partition_active_parts(model, named_gob)
	if partition.is_empty():
		return 0
	if _retained_source != null and tile_index >= 0:
		_retained_source.admit_tile(tile_index, placement, model, source_sha, partition.static_parts)
	return _track_placement(placement, model, partition.static_parts, partition.gob_anchor)

func track_border_model(placement: Node3D, model: Dictionary) -> int:
	# LoadBorder and the four edge replacement bands pass SpawnTile flag 1.
	# That branch flattens the whole tree, even with an authored Gob marker.
	var partition := TileAdmission.partition_active_parts(model, false)
	if partition.is_empty():
		return 0
	return _track_placement(placement, model, partition.static_parts, -1)

func _track_placement(placement: Node3D, model: Dictionary, admitted: PackedInt32Array, gob_anchor: int) -> int:
	if _retired or not is_instance_valid(placement):
		return 0
	if placement.get("reference_graph") != null:
		var parts: Array = placement.get("parts")
		if parts.size() == model.nodes.size():
			for index in admitted:
				if model.nodes[index].has("reference") and is_instance_valid(parts[index]):
					parts[index].set_meta(STATIC_REFERENCE_ANCHOR, get_instance_id())
			# An original reference under the root also expands before CollapsePartTree.
			if gob_anchor >= 0 and model.nodes[gob_anchor].has("reference") and is_instance_valid(parts[gob_anchor]):
				parts[gob_anchor].set_meta(STATIC_REFERENCE_ANCHOR, get_instance_id())
	return track_bsp_parts(placement, admitted)

func track_published_reference(reference: Node3D, model: Node3D, original: Dictionary) -> void:
	if _retired or not is_instance_valid(reference) or not reference.is_inside_tree() or reference.model68 != model:
		return
	var id := reference.get_instance_id()
	var parent := reference.get_parent()
	if _references.has(id) or not is_instance_valid(parent) or _anchor_owner(parent) != get_instance_id():
		return
	var partition := TileAdmission.partition_active_parts(original, false)
	if partition.is_empty():
		return
	for index in partition.static_parts:
		if not original.nodes[index].has("reference"):
			continue
		var part: Node3D = model.rigs.node_at(model.object_id, int(model.impact_parts[index].index))
		if is_instance_valid(part):
			part.set_meta(STATIC_REFERENCE_ANCHOR, get_instance_id())
	var changed := _reference_moved.bind(id)
	var exiting := _forget_reference.bind(id)
	_references[id] = {"reference": weakref(reference), "parts": partition.static_parts, "changed": changed, "exiting": exiting}
	reference.shadow_attachment_changed.connect(changed)
	reference.tree_exiting.connect(exiting, CONNECT_ONE_SHOT)
	_refresh_reference(_references[id])

static func _anchor_owner(part: Node) -> int:
	return int(part.get_meta(STATIC_REFERENCE_ANCHOR)) if part.has_meta(STATIC_REFERENCE_ANCHOR) else 0

func _reference_moved(id: int) -> void:
	if _retired or not _references.has(id):
		return
	var changed: Node3D = _references[id].reference.get_ref()
	if not is_instance_valid(changed):
		return
	for row: Dictionary in _references.values():
		var reference: Node3D = row.reference.get_ref()
		if is_instance_valid(reference) and (reference == changed or changed.is_ancestor_of(reference)):
			_refresh_reference(row)

func _refresh_reference(row: Dictionary) -> void:
	var reference: Node3D = row.reference.get_ref()
	if not is_instance_valid(reference) or not is_instance_valid(reference.model68):
		return
	var ancestor: Node = reference
	while ancestor != null and not ancestor.has_meta("native_reference_hub"):
		if ancestor.is_in_group("native_original_model_references") and (ancestor.retired or ancestor.external_anchor != null):
			_restore_model(reference.model68)
			return
		ancestor = ancestor.get_parent()
	if ancestor != null:
		track_bsp_parts(reference.model68, row.parts)

func _restore_model(model: Node3D) -> void:
	for mesh: MeshInstance3D in model.meshes:
		if not is_instance_valid(mesh):
			continue
		var id := mesh.get_instance_id()
		var row: Variant = _casters.get(id)
		if row == null:
			continue
		if mesh.tree_exiting.is_connected(row.exiting):
			mesh.tree_exiting.disconnect(row.exiting)
		_casters.erase(id)
		mesh.cast_shadow = row.authored

func track_bsp_parts(placement: Node3D, admitted_parts: PackedInt32Array) -> int:
	if _retired or not is_instance_valid(placement) or not placement.is_inside_tree():
		return 0
	var meshes: Variant = placement.get("meshes")
	if not meshes is Array:
		return 0
	var parts: Dictionary = {}
	for index in admitted_parts:
		parts[index] = true
	var added := 0
	for mesh in meshes:
		if not mesh is MeshInstance3D or not is_instance_valid(mesh) or not placement.is_ancestor_of(mesh):
			continue
		var source: Variant = mesh.get_meta("native_mesh_source", null)
		if not source is Dictionary or not source.get("part_index") is int or not parts.has(source.part_index):
			continue
		var id: int = mesh.get_instance_id()
		if _casters.has(id) or not mesh.is_inside_tree() or mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		var exiting := _forget.bind(id)
		mesh.tree_exiting.connect(exiting, CONNECT_ONE_SHOT)
		_casters[id] = {"mesh": weakref(mesh), "authored": mesh.cast_shadow, "exiting": exiting}
		if not _enabled:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		added += 1
	return added

func set_enabled(enabled: bool) -> void:
	if _retired or _enabled == enabled:
		return
	_enabled = enabled
	for id in _casters:
		var row: Dictionary = _casters[id]
		var mesh: MeshInstance3D = row.mesh.get_ref()
		if is_instance_valid(mesh):
			mesh.cast_shadow = row.authored if enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func caster_count() -> int:
	return _casters.size()

func _forget(id: int) -> void:
	_casters.erase(id)

func _forget_reference(id: int) -> void:
	_references.erase(id)

func retire() -> void:
	if _retired:
		return
	_retired = true
	if _retained_source != null:
		_retained_source.retire()
	for row: Dictionary in _references.values():
		var reference: Node3D = row.reference.get_ref()
		if is_instance_valid(reference):
			if reference.shadow_attachment_changed.is_connected(row.changed):
				reference.shadow_attachment_changed.disconnect(row.changed)
			if reference.tree_exiting.is_connected(row.exiting):
				reference.tree_exiting.disconnect(row.exiting)
	_references.clear()
	for row in _casters.values():
		var mesh: MeshInstance3D = row.mesh.get_ref()
		if is_instance_valid(mesh) and mesh.tree_exiting.is_connected(row.exiting):
			mesh.tree_exiting.disconnect(row.exiting)
	_casters.clear()
