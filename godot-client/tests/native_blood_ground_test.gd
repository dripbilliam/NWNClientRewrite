extends "res://tests/native_projectile_lifetime_test.gd"

const SceneGeometry = preload("res://systems/native_render/scene_geometry.gd")
const SceneHit = preload("res://systems/native_render/projectile_scene.gd")
const Actor = preload("res://systems/native_render/actor_instance.gd")

class Floor extends Node3D:
	var meshes: Array[MeshInstance3D] = []

class Terrain extends Node3D:
	var instances: Dictionary = {}
	var batcher

class CombatWorld extends World:
	var terrain := Terrain.new()
	var surface
	var contacts := 0

	func collide(start: Array, end: Array, position: Array, hit: Dictionary) -> bool:
		var result := SceneHit.trace(self,start,end,true)
		if not result.hit: return false
		contacts += 1
		position.assign(result.position)
		hit.normal = result.normal
		return true

func install_floor(world: CombatWorld) -> void:
	world.add_child(world.terrain)
	var floor := Floor.new()
	world.terrain.add_child(floor)
	var surface := MeshInstance3D.new()
	surface.mesh = ArrayMesh.new()
	floor.add_child(surface)
	floor.meshes.append(surface)
	world.terrain.instances[0] = floor
	var face := SceneGeometry.new()
	face.configure({"vertices":PackedFloat32Array([-20,-20,0,20,-20,0,20,20,0,-20,20,0]),
		"indices":PackedInt32Array([0,1,2,0,2,3]),"native_planes":PackedFloat32Array([0,0,1,0,0,0,1,0]),
		"native_surface_types":PackedInt32Array([0,0])})
	surface.mesh.set_meta("native_scene_geometry",face)

func finished_splats(model: Node3D) -> Array:
	var values: Array = []
	for emitter in model.find_children("*","Node3D",true,false):
		if not emitter.has_method("detonate") or int(emitter.original_properties.get("splat",0)) == 0: continue
		for particle in emitter.state.active188.records:
			if int(particle.stopped70) != 0:
				values.append({"position":particle.position10,"normal":particle.direction4c,"vertices":emitter.snapshot().vertices})
	return values

func run() -> void:
	var report := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): report = arg.substr(9)
	if not report.is_absolute_path() or FileAccess.file_exists(report): quit(2); return
	var catalog := Catalog.new()
	var installed := ProjectSettings.globalize_path("res://../../FullDecomp/NwnRootInstall")
	check(catalog.mount_install(installed),"shipped fixture data mounts read-only")
	var world := CombatWorld.new()
	root.add_child(world)
	world.catalog = catalog
	world.set_meta("native_particle_random",Random.new())
	world.set_meta("native_particle_collision",world.collide)
	install_floor(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.position = Vector3(0,5,8)
	camera.look_at(Vector3(0,0.5,0))
	camera.make_current()
	check(SceneHit.trace(world,[0.0,0.0,1.0],[0.0,0.0,-1.0],true).hit,"fixture floor uses the original static-face query")
	var effects := Effects.new()
	world.add_child(effects)
	effects.configure(world)
	var blood = effects.blood
	var dependencies := {"c_ydrowiz":true,"vwp_l_low_red":true,"vwp_m_blood_red":true,"vwp_l_blood_red":true}
	var ready := await wait_for(func():
		return blood.prepare_hp_defaults() and effects.tables.has("appearance") and effects.tables.has("visualeffects") \
			and effects.projectiles.ranged_tables.has("baseitems") and effects.ensure_models(dependencies))
	check(ready,"original actor, blood models and selection tables prepare")
	var actor := Actor.new()
	world.add_child(actor)
	if ready:
		check(actor.install([{"bundle":effects.bundles.c_ydrowiz,"anchor":"","follow":true}],world.pool,world.controlled_id,{}),
			"original actor exposes a physical impact anchor")
		world.instances[world.controlled_id] = actor
		world.desired[world.controlled_id] = {"key":"fixture","object":{"id":world.controlled_id,"objectType":5,"nativeLifetime":1,
			"appearance":{"appearance":1},"replicated":{"position":[0,0,0],"orientation":[1,0,0],"animation":0,"hitPoints":{"maximum":100}}}}
		world.installed[world.controlled_id] = "fixture"
	var rows: Array = []
	if ready:
		var record := {"result":3,"damage":20,"attackType":0,"killingBlow":0,"weaponAttackType":1}
		for mode: int in [0,1,2]:
			world.set_meta("native_gore",mode)
			var started: int = blood.stats.started
			var before := world.contacts
			blood.receive(world.controlled_id,record,[1,0,0],"impact")
			check(await wait_for(func():return blood.stats.started > started),"controlled critical hit starts original asset at mode " + str(mode))
			if not blood.owners.has(world.controlled_id): continue
			var entry: Variant = blood.owners[world.controlled_id].slots[0]
			if entry == null or not is_instance_valid(entry.model): continue
			var model: Node3D = entry.model
			var resource: String = ["vwp_l_low_red","vwp_m_blood_red","vwp_l_blood_red"][mode]
			check(entry.resource == resource,"critical hit uses original stock row at mode " + str(mode))
			var splats: Array = []
			if mode == 0:
				var emitters := model.find_children("*","Node3D",true,false).filter(func(node):return node.has_method("detonate"))
				check(not emitters.is_empty() and emitters.all(func(emitter):return int(emitter.original_properties.get("splat",0)) == 0),
					"low art has no ground blood emitter")
			else:
				check(await wait_for(func():return not finished_splats(model).is_empty()),"blood reaches the actual scene floor at mode " + str(mode))
				splats = finished_splats(model)
				check(not splats.is_empty() and world.contacts > before and splats.all(func(particle):
					return absf(float(particle.position[2])-0.02)<0.00001 and particle.normal == [0.0,0.0,1.0] and particle.vertices > 0),
					"stopped blood draws against the original hit plane at mode " + str(mode))
			rows.append({"mode":mode,"resource":entry.resource,"contacts":world.contacts-before,"splats":splats})
			blood.forget(world.controlled_id)
			await settle_retirement()
	check(rows.size()==3,"all three modes complete")
	check(blood.stats.failed==0,"no blood effect failed in the three modes")
	effects.close()
	world.instances.clear()
	world.desired.clear()
	if ready: actor.retire()
	await settle_retirement()
	world.pool.clear()
	world.free()
	await process_frame
	var output := FileAccess.open(report,FileAccess.WRITE)
	output.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"modes":rows},"\t"))
	output.close()
	print("NATIVE_BLOOD_GROUND ",checks," checks, ",failures.size()," failures")
	quit(0 if failures.is_empty() else 1)
