extends RefCounted

const Collection := preload("res://systems/native_render/stock_second_story_draw_collection.gd")
const DynamicParts := preload("res://systems/native_render/stock_second_story_dynamic_parts.gd")
const CameraBoundary := preload("res://systems/native_render/visibility/camera_boundary.gd")

enum Operation { PRESENT, ORDINARY, RETIRE }

var submitted_order_frame := -1
var submitted_opaque_population := Vector2i.ZERO
# Match the existing private Forward+ draw order across dependent phases.
enum DrawPass { DEFAULT, GRASS, CAP, FADE, WATER, ADDITIVE }

var _collection: WeakRef
var _dynamic: DynamicParts
var _boundary: CameraBoundary
var _camera: WeakRef
var _viewport: WeakRef
var _sink := Callable()
var _scope: Dictionary
var _generation := -1
var _lease := 0
var _last_frame := -1

func bind(collection: Collection, boundary: CameraBoundary, camera: Camera3D, generation: int, sink: Callable, dynamic: DynamicParts = null) -> bool:
	if _sink.is_valid() or not is_instance_valid(collection) or boundary == null or not is_instance_valid(camera) or not camera.is_inside_tree() or generation < 0 or not sink.is_valid():
		return false
	var terrain_generation := collection.source_generation()
	var viewport := camera.get_viewport()
	var world := camera.get_world_3d()
	if terrain_generation < 0 or not is_instance_valid(viewport) or world == null:
		return false
	var target := RenderingServer.viewport_get_render_target(viewport.get_viewport_rid())
	var camera_rid := camera.get_camera_rid()
	if not target.is_valid() or not camera_rid.is_valid() or not world.scenario.is_valid():
		return false
	_collection = weakref(collection)
	_dynamic = dynamic
	_boundary = boundary
	_camera = weakref(camera)
	_viewport = weakref(viewport)
	_sink = sink
	_generation = generation
	_lease += 1
	_last_frame = -1
	_scope = {"target":target,"scenario":world.scenario,"camera":camera.get_instance_id(),"camera_rid":camera_rid,
		"viewport":viewport.get_instance_id(),"viewport_rid":viewport.get_viewport_rid(),
		"owner":get_instance_id(),"lease":_lease,"generation":generation,
		"terrain_generation":terrain_generation}
	_scope.make_read_only()
	return true

func _view_current() -> bool:
	var camera := _camera.get_ref() as Camera3D
	var viewport := _viewport.get_ref() as Viewport
	if not is_instance_valid(camera) or not is_instance_valid(viewport) or not camera.is_inside_tree() or camera.is_queued_for_deletion() or viewport.is_queued_for_deletion():
		return false
	if camera.get_viewport() != viewport or viewport.get_camera_3d() != camera or camera.get_world_3d() == null:
		return false
	return camera.get_camera_rid() == _scope.camera_rid and camera.get_world_3d().scenario == _scope.scenario and RenderingServer.viewport_get_render_target(viewport.get_viewport_rid()) == _scope.target

static func _append(source: Variant, draw_pass: DrawPass, claims: Dictionary, output: Array[Dictionary]) -> bool:
	if not source is Array:
		return false
	var lower_alpha := draw_pass == DrawPass.FADE
	for occurrence in source:
		if not occurrence is Dictionary or not is_instance_valid(occurrence.get("part")) or not occurrence.part is MeshInstance3D:
			return false
		var part: MeshInstance3D = occurrence.part
		var id := part.get_instance_id()
		var instance: Variant = occurrence.get("instance")
		var tile: Variant = occurrence.get("tile")
		var alpha: Variant = occurrence.get("tile_alpha")
		if not part.is_inside_tree() or part.is_queued_for_deletion() or not instance is RID or instance != part.get_instance() or claims.get(id) != instance:
			return false
		if not tile is int or tile < 0 or not alpha is float or not is_finite(alpha):
			return false
		if lower_alpha and (alpha <= 0.0 or alpha > 1.0) or not lower_alpha and alpha != 1.0:
			return false
		var row := {"instance":instance,"part_id":id,"tile":tile,"pass":draw_pass,"ordinal":output.size(),"alpha":alpha}
		row.make_read_only()
		output.append(row)
	return true

static func _grouped(source: Variant, draw_pass: DrawPass, claims: Dictionary, output: Array[Dictionary]) -> bool:
	if not source is Dictionary:
		return false
	for group in source.values():
		if not _append(group, draw_pass, claims, output):
			return false
	return true

func submit(receipt: Dictionary, draw: Dictionary) -> bool:
	if not _sink.is_valid() or not receipt.get("frame") is int or receipt.frame <= _last_frame:
		return false
	if receipt.get("scope", {}).get("generation", -1) != _generation or receipt.get("camera_id") != _scope.camera or receipt.get("viewport_id") != _scope.viewport or not _view_current() or not _boundary.current(receipt):
		return false
	if draw.get("available", false) and draw.get("generation") != _scope.terrain_generation:
		return false
	var collection := _collection.get_ref() as Collection
	var claim: Dictionary = collection.claimed_sources() if is_instance_valid(collection) else {}
	var packet := {"version":1 if _dynamic == null else 2,"operation":Operation.ORDINARY,"scope":_scope,"frame":receipt.frame}
	var dynamic := {"available": true}
	if _dynamic != null:
		var eye: Array = receipt.camera.position
		dynamic = _dynamic.collect(receipt.scope, Vector3(eye[0], eye[2], -eye[1]))
	if draw.get("available", false) and claim.get("available", false) and claim.generation == _scope.terrain_generation and claim.scenario == _scope.scenario and dynamic.available:
		var regular: Array[Dictionary] = []
		var caps: Array[Dictionary] = []
		var fade: Array[Dictionary] = []
		if _grouped(draw.get("ordinary"), DrawPass.DEFAULT, claim.parts, regular) and _append(draw.get("caps"), DrawPass.CAP, claim.parts, caps) and _grouped(draw.get("fade"), DrawPass.FADE, claim.parts, fade):
			regular.make_read_only()
			caps.make_read_only()
			fade.make_read_only()
			packet.merge({"operation":Operation.PRESENT,"claim_revision":claim.revision,"claims":claim.parts,
				"ordinary":regular,"caps":caps,"fade":fade}, true)
			var shadow_offer: Variant = draw.get("stock_shadow_offer")
			if shadow_offer is Dictionary and shadow_offer.is_read_only() and shadow_offer.get("version") == 1 \
				and shadow_offer.get("frame") == receipt.frame and shadow_offer.get("target") == _scope.target:
				packet.stock_shadow_offer = shadow_offer
			if _dynamic != null:
				packet.dynamic_opaque = dynamic.opaque
				packet.dynamic_alpha = dynamic.alpha
	packet.make_read_only()
	if _sink.call(packet) != true:
		return false
	_last_frame = receipt.frame
	submitted_order_frame = receipt.frame if packet.operation == Operation.PRESENT else -1
	submitted_opaque_population = dynamic.get("opaque_population", Vector2i.ZERO) if submitted_order_frame >= 0 else Vector2i.ZERO
	return true

func close() -> void:
	var sink := _sink
	_sink = Callable()
	if sink.is_valid():
		var packet := {"version":1 if _dynamic == null else 2,"operation":Operation.RETIRE,"scope":_scope,"frame":_last_frame}
		packet.make_read_only()
		sink.call(packet)
	_collection = null
	_dynamic = null
	_boundary = null
	_camera = null
	_viewport = null
	_scope = {}
	submitted_opaque_population = Vector2i.ZERO
