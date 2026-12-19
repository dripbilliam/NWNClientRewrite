extends SceneTree

const Actor := preload("res://systems/native_render/actor_instance.gd")
const Model := preload("res://systems/native_data/actor_model.gd")
const Raster := preload("res://systems/native_data/texture_data.gd")
const Cache := preload("res://systems/native_data/prepared_cache.gd")
const SOURCE := """newmodel auditactor
setsupermodel auditactor NULL
classification CHARACTER
beginmodelgeom auditactor
node dummy auditactor
  parent NULL
endnode
node trimesh rhand
  parent auditactor
  position 1 2 3
  bitmap auditpaint
  render 1
  shadow 1
  alpha 1
  verts 3
    0 0 0
    1 0 0
    0 1 0
  tverts 3
    0 0 0
    1 0 0
    0 1 0
  faces 1
    0 1 2 1 0 1 2 0
endnode
endmodelgeom auditactor
donemodel auditactor
"""

# Geometry and picking always use the production pool. The ordinary control
# exercises both hooks so a disconnected or ineffective probe cannot pass.
class CheckedPool extends "res://systems/native_render/resource_pool.gd":
	var blocked := true
	var material_calls := 0
	var texture_calls := 0

	func material(part: Dictionary, raster: Dictionary = {}, stock_keyhole_terrain: bool = false,
			stock_normal: Dictionary = {}, weather_candidate: bool = false, enhanced_textures: Dictionary = {}) -> Material:
		material_calls += 1
		if blocked:
			failure = "Actor installer requested a Godot material in Alloy mode"
			return null
		return super.material(part, raster, stock_keyhole_terrain, stock_normal, weather_candidate, enhanced_textures)

	func texture(record: Dictionary) -> Texture2D:
		texture_calls += 1
		if blocked:
			failure = "Actor installer requested a Godot texture in Alloy mode"
			return null
		return super.texture(record)

var _failed := false
var _installed := 0
var _rejected := 0

func _check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Alloy actor install failed — " + label)
		_failed = true
	return ok

func _bundle(source: String) -> Dictionary:
	var parser := Model.new()
	var model := parser.parse(source.to_ascii_buffer())
	if not _check(not model.is_empty(), "parse MDL " + parser.failure): return {}
	model.rig_asset = parser.rig_asset(model)
	return {"value":model, "sha256":source.sha256_text(), "resource_name":model.name, "alloy_actor_materials":true}

func _reject(staged: bool, pieces: Array, plan: Array, label: String) -> void:
	var actor := Actor.new()
	actor.actor_alpha_enabled = true
	actor.alloy_object_references = not plan.is_empty()
	root.add_child(actor)
	var pool := CheckedPool.new()
	var ok := actor.begin_install(pieces, pool, 41, {}, 0, {}, plan) if staged else actor.install(pieces, pool, 41, {}, 0, {}, plan)
	if _check(not ok and not actor.failure.is_empty() and actor.actor_alpha == null and actor.rigs == null
			and actor.meshes.is_empty() and pool.stats.meshes_created == 0 and pool.material_calls == 0
			and pool.texture_calls == 0, label + " refused before installation"):
		_rejected += 1
	actor.retire()
	pool.clear()

func _exercise(staged: bool, native: bool, pieces: Array, plan: Array) -> void:
	var label := ("staged " if staged else "atomic ") + ("Alloy " if native else "Godot ")
	var actor := Actor.new()
	actor.actor_alpha_enabled = true
	actor.stock_keyhole_geometry = native
	actor.alloy_object_references = native
	root.add_child(actor)
	var pool := CheckedPool.new()
	pool.picking = true
	pool.blocked = native
	var ok := actor.begin_install(pieces, pool, 42, {}, 0, {}, plan) if staged else actor.install(pieces, pool, 42, {}, 0, {}, plan)
	if staged and ok:
		for step in 128:
			var progress := actor.install_step(1, 0)
			if progress.status == "pending": continue
			ok = progress.status == "ready"
			break
	if _check(ok and actor.installation_complete and actor.meshes.size() == 2, label + actor.failure + pool.failure):
		_check(not staged or actor.installation_steps > 1, label + "cooperative steps")
		var hand := actor.physical_part("rhand")
		var blade := actor.equipment_part(16, "edge")
		_check(hand != null and hand.position.is_equal_approx(Vector3(1, 3, -2)) and blade != null, label + "rig and equipment")
		_check(actor.meshes[0].visible and not actor.meshes[1].visible, label + "authored alpha")
		for mesh: MeshInstance3D in actor.meshes:
			var hit: Variant = mesh.get_meta(&"native_pick_geometry", null)
			_check(hit != null and hit.vertices.size() == 3 and hit.indices.size() == 3
				and mesh.has_meta(&"native_pick_shape") != native, label + "pick shape ownership")
			if native:
				_check(mesh.mesh == null and mesh.layers == 0 and mesh.material_override == null and not mesh.has_signal("shadow_input_changed")
					and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, label + "no Godot draw or shadow")
			else:
				_check(mesh.mesh != null and mesh.layers != 0 and mesh.material_override != null and mesh.has_signal("shadow_input_changed")
					and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, label + "Godot material and shadow")
		_check(actor.actor_alpha.models.size() == 2 and actor.actor_alpha.endpoints.size() == (0 if native else 2),
			label + "model state and material enrollment")
		_check(actor.set_renderer_alpha(0.5, [0, 1]) and actor.set_renderer_disclosure_opacity(0.25)
			and actor.renderer_disclosure_opacity() == 0.25, label + "opacity updates")
		for state in actor.actor_alpha.models.values():
			_check(state.alpha == 0.5 and state.disclosure_opacity == 0.25, label + "per-model opacity")
		_installed += 1
	if native:
		_check(pool.material_calls == 0 and pool.texture_calls == 0, label + "material hooks disconnected")
	else:
		_check(pool.material_calls == 2 and pool.texture_calls > 0, label + "ordinary pool control")
	actor.retire()
	pool.clear()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var body := _bundle(SOURCE)
	var blade := _bundle(SOURCE.replace("auditactor", "auditblade").replace("rhand", "edge").replace("alpha 1", "alpha 0"))
	var tga := PackedByteArray([0,0,2, 0,0,0,0,0, 0,0,0,0, 1,0,1,0, 24,0, 30,70,140])
	var color := Raster.new().parse(tga, 3)
	if not _check(not color.is_empty() and not body.is_empty() and not blade.is_empty(), "fixture sources"):
		quit(1)
		return
	var plan := [{"model":"auditactor", "anchor":"", "follow":true},
		{"model":"auditblade", "anchor":"rhand", "follow":false, "attachment":"pq", "equipmentSlot":16}]
	var native := plan.duplicate(true)
	var ordinary := plan.duplicate(true)
	for index in plan.size():
		var bundle: Dictionary = body if index == 0 else blade
		native[index].bundle = bundle
		var control := bundle.duplicate()
		control.erase("alloy_actor_materials")
		control.textures = {"auditpaint":{"value":color, "sha256":Cache.digest(tga)}}
		ordinary[index].bundle = control
	for staged in [false, true]:
		_reject(staged, native, [], "missing plan")
		_reject(staged, native, [plan[0]], "partial plan")
		_reject(staged, [native[0], ordinary[1]], plan, "foreign cached equipment")
		for field in ["textures", "emitter_textures", "enhanced_material_textures", "_raster_upload_sidecar", "_initial_creature_environment_images"]:
			var stale: Dictionary = native[1].duplicate()
			stale.bundle = blade.duplicate()
			stale.bundle[field] = {}
			_reject(staged, [native[0], stale], plan, field)
		_exercise(staged, true, native, plan)
		_exercise(staged, false, ordinary, [])
	await process_frame
	_check(_installed == 4 and _rejected == 16, "all controls completed")
	if not _failed: print("Alloy actor install inputs verified — immediate and staged installers made zero Godot material or texture calls")
	quit(1 if _failed else 0)
