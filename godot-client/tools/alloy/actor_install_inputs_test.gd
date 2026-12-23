extends SceneTree

const Actor := preload("res://systems/native_render/actor_instance.gd")
const Model := preload("res://systems/native_data/actor_model.gd")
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

const CheckedPool = preload("res://systems/native_render/resource_pool.gd")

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
	root.add_child(actor)
	var pool := CheckedPool.new()
	var ok := actor.begin_install(pieces, pool, 41, {}, 0, {}, plan) if staged else actor.install(pieces, pool, 41, {}, 0, {}, plan)
	if _check(not ok and not actor.failure.is_empty() and actor.actor_alpha == null and actor.rigs == null
			and actor.meshes.is_empty() and pool.stats.meshes_created == 0
			and not pool.has_method("material") and not pool.has_method("texture") and not pool.has_method("geometry"), label + " refused before installation"):
		_rejected += 1
	actor.retire()
	pool.clear()

func _exercise(staged: bool, pieces: Array, plan: Array) -> void:
	var label := "staged Alloy " if staged else "atomic Alloy "
	var actor := Actor.new()
	actor.actor_alpha_enabled = true
	_check("stock_keyhole_geometry" not in actor and "stock_keyhole_owned_parts" not in actor, label + "legacy keyhole owner")
	root.add_child(actor)
	var pool := CheckedPool.new()
	_check("picking" not in pool and "pick_shapes" not in pool, "Godot picking cache was not retired")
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
				and not mesh.has_meta(&"native_pick_shape"), label + "pick shape ownership")
			_check(mesh.mesh == null and mesh.layers == 0 and mesh.material_override == null and not mesh.has_signal("shadow_input_changed")
				and mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, label + "no Godot draw or shadow")
		_check(actor.actor_alpha != null and actor.actor_alpha.models.size() == 2
			and "endpoints" not in actor.actor_alpha and not actor.actor_alpha.has_method("enroll"),
			label + "model state and material enrollment")
		_check(actor.set_renderer_alpha(0.5, [0, 1]) and actor.set_renderer_disclosure_opacity(0.25)
			and actor.renderer_disclosure_opacity() == 0.25, label + "opacity updates")
		for state in actor.actor_alpha.models.values():
			_check(state.alpha == 0.5 and state.disclosure_opacity == 0.25, label + "per-model opacity")
		_installed += 1
	_check(not pool.has_method("material") and not pool.has_method("texture") and not pool.has_method("geometry"), label + "material hooks disconnected")
	actor.retire()
	pool.clear()

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var body := _bundle(SOURCE)
	var blade := _bundle(SOURCE.replace("auditactor", "auditblade").replace("rhand", "edge").replace("alpha 1", "alpha 0"))
	if not _check(not body.is_empty() and not blade.is_empty(), "fixture sources"):
		quit(1)
		return
	var plan := [{"model":"auditactor", "anchor":"", "follow":true},
		{"model":"auditblade", "anchor":"rhand", "follow":false, "attachment":"pq", "equipmentSlot":16}]
	var native := plan.duplicate(true)
	for index in plan.size():
		var bundle: Dictionary = body if index == 0 else blade
		native[index].bundle = bundle
	var foreign: Dictionary = native[1].duplicate(true)
	foreign.bundle.erase("alloy_actor_materials")
	for staged in [false, true]:
		_reject(staged, [foreign], [], "unstamped actor without a plan")
		_reject(staged, native, [], "missing plan")
		_reject(staged, native, [plan[0]], "partial plan")
		_reject(staged, [native[0], foreign], plan, "foreign cached equipment")
		for field in ["textures", "emitter_textures", "enhanced_material_textures", "_raster_upload_sidecar", "_initial_creature_environment_images"]:
			var stale: Dictionary = native[1].duplicate()
			stale.bundle = blade.duplicate()
			stale.bundle[field] = {}
			_reject(staged, [native[0], stale], plan, field)
		for field in ["native_upload", "native_draw_buffers", "skin"]:
			var stale: Dictionary = native[1].duplicate(true)
			# A dormant dummy can later become an attachment. Reject legacy
			# payloads before creating even the first piece of this actor.
			var part: Dictionary = stale.bundle.value.nodes[0]
			if field == "skin": part.skin = {"native_upload": {}}
			else: part.mesh[field] = {}
			_reject(staged, [native[0], stale], plan, "nested " + field)
		_exercise(staged, native, plan)
	await process_frame
	_check(_installed == 2 and _rejected == 24, "all controls completed")
	if not _failed: print("Alloy actor install inputs verified — immediate and staged installers made zero Godot material or texture calls")
	quit(1 if _failed else 0)
