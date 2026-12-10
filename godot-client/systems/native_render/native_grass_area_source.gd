extends RefCounted

const Source := preload("res://systems/native_render/native_grass_source.gd")
const Geometry := preload("res://systems/native_render/native_grass_geometry.gd")

var _generation: int
var _retain_reload_sources: bool
var _open := true
var _materials: Dictionary
var _models: Dictionary
var _tiles: Array
var _extent: Vector2i
var _faces: Dictionary
var _uncolored_models: Dictionary
var _bins: Dictionary
var _complete := false
var _legacy_uncolored := true

func _init(generation: int, definition: Dictionary, retain_reload_sources: bool = false) -> void:
	_generation = generation
	_retain_reload_sources = retain_reload_sources
	_materials = definition.grass_materials
	_models = definition.models
	_tiles = definition.tiles
	_extent = Vector2i(_bin_extent(definition.width), _bin_extent(definition.height))

static func _bin_extent(tile_count: int) -> int:
	# Scene::InitBins at 0x1400caeb0 rounds each world extent up in float32.
	return ceili(Geometry.f32(Geometry.f32(tile_count * 10.0) / Source.BIN_SIZE))

func accept_model(model_name: String, authored: Dictionary, generation: int) -> void:
	if not _open or _complete or generation != _generation or _materials.is_empty():
		return
	if not _models.has(model_name) or _faces.has(model_name):
		return
	var admission := {"uncolored": _retain_reload_sources or _legacy_uncolored}
	_faces[model_name] = Source.capture(authored, _materials, admission)
	if _retain_reload_sources: _uncolored_models[model_name] = admission.uncolored
	_legacy_uncolored = _legacy_uncolored and admission.uncolored

func seal(generation: int, success: bool) -> void:
	if not _open or _complete or generation != _generation:
		return
	if not success or (not _materials.is_empty() and _faces.size() != _models.size()):
		close()
		return
	# Model workers finish in priority order. Stock inserts authored faces in
	# placement order, which determines per-material triangle order in a bin.
	_bins = _build_bins(_faces)
	if not _retain_reload_sources:
		_faces.clear()
		_models = {}
		_tiles = []
	_complete = true

func _build_bins(faces: Dictionary) -> Dictionary:
	var bins: Dictionary = {}
	if not _materials.is_empty():
		for tile: Dictionary in _tiles:
			Source.add_tile(bins, faces[tile.model], tile, _extent)
	return bins

func can_prepare_replacement(generation: int) -> bool:
	return _open and _complete and generation == _generation and (_retain_reload_sources or _materials.is_empty())

func prepare_replacement(model_name: String, authored: Dictionary, generation: int) -> Dictionary:
	if not can_prepare_replacement(generation): return {}
	if _materials.is_empty(): return {"unchanged": true}
	if not _models.has(model_name): return {}
	var admission := {"uncolored": true}
	var replacement := Source.capture(authored, _materials, admission)
	if _faces[model_name] == replacement and _uncolored_models[model_name] == admission.uncolored:
		return {"unchanged": true}
	var faces := _faces.duplicate()
	var uncolored := _uncolored_models.duplicate()
	faces[model_name] = replacement
	uncolored[model_name] = admission.uncolored
	var legacy_uncolored := true
	for is_uncolored: bool in uncolored.values(): legacy_uncolored = legacy_uncolored and is_uncolored
	var bins := _build_bins(faces)
	return {"faces": faces, "uncolored": uncolored, "legacy_uncolored": legacy_uncolored,
		"draw": {"generation": _generation, "extent": _extent, "materials": _materials, "bins": bins,
			"stock_legacy_grass_uncolored": legacy_uncolored and not bins.is_empty()}}

func commit_replacement(prepared: Dictionary) -> void:
	if prepared.get("unchanged", false): return
	_faces = prepared.faces
	_uncolored_models = prepared.uncolored
	_legacy_uncolored = prepared.legacy_uncolored
	_bins = prepared.draw.bins

func read(generation: int) -> Dictionary:
	if not _open or not _complete or generation != _generation:
		return {}
	return {"generation": _generation, "extent": _extent, "materials": _materials, "bins": _bins,
		"stock_legacy_grass_uncolored": _legacy_uncolored and not _bins.is_empty()}

func close() -> void:
	_open = false
	_faces.clear()
	_uncolored_models.clear()
	_models = {}
	_tiles = []
	_materials = {}
	_bins.clear()
