extends SceneTree

const LiveWorld=preload("res://systems/native_render/live_world.gd")
const Emitter=preload("res://systems/native_render/particle_emitter.gd")
const ParticleBounds=preload("res://systems/native_render/particle_bounds.gd")
const ParticleEffect=preload("res://systems/native_render/particle_stream_effect.gd")
const Stack=preload("res://systems/native_render/camera_effects.gd")
const ModelPointLight=preload("res://systems/native_render/model_point_light.gd")
const Surface=preload("res://systems/native_render/native_surface_state.gd")
const Area=preload("res://systems/area_environment.gd")
const NativeSky=preload("res://systems/native_render/sky_world.gd")
const NativeMaterial=preload("res://systems/native_render/native_model_material.gd")
const ParticleVisibility=preload("res://systems/native_render/particle_visibility.gd")
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const ReferenceAssets=preload("res://systems/native_render/reference_assets.gd")
const Terrain=preload("res://systems/native_render/area_stream.gd")
const ActorShadowMesh=preload("res://systems/native_render/actor_shadow_mesh.gd")

var failures: Array[String]=[]

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool,message: String) -> void:
	if not condition: failures.append(message)

func settle(count: int) -> void:
	for frame in count: await process_frame
	await RenderingServer.frame_post_draw
	RenderingServer.force_sync()

class Driver extends Node:
	var presentation: RefCounted
	var renderer: RefCounted
	var camera: Camera3D
	var failure:=""
	var last: Dictionary={}
	var cx_lighting:=PackedByteArray()
	var fog: Array=[0,0,0,0,0,1,1,0]
	var cx_fog: Array=[]

	func _process(_delta: float) -> void:
		var frame: Dictionary={
			"delta":1.0/60,"view":ParticleBounds.native_view(camera,false),
			"fog":fog,"native_surface_output":true,"cx_lighting":cx_lighting
		}
		if not cx_fog.is_empty(): frame.cx_fog=cx_fog
		var result: Dictionary=presentation.call("dispatch",1,frame)
		if not result.has("error"):
			last=result
			result=renderer.call("dispatch",1,{})
		if result.has("error"): failure=str(result.error); set_process(false)

func particle(world: Node3D,texture: Texture2D,additive: bool,punch_through: bool=false,tint: Array=[1.0,0.3,0.1],absent_atlas: String="") -> Node3D:
	var part:=Node3D.new()
	world.add_child(part)
	var emitter:=Emitter.new()
	emitter.source_path=NodePath("..")
	emitter.source_model_flags=0
	emitter.original_properties={
		"update":"Single","render":"Normal","blend":"Lighten" if additive else "Normal",
		"flags":0,"birthrate":1.0,"lifeexp":1.0,"loop":1,"velocity":0.0,"randvel":0.0,
		"sizestart":2.0,"sizeend":2.0,"alphastart":0.6,"alphaend":0.6,
		"colorstart":tint,"colorend":tint,"xgrid":1,"ygrid":1
	}
	if punch_through: emitter.original_properties.blend="Punch-Through"
	if not absent_atlas.is_empty():
		emitter.original_properties.texture=absent_atlas
		emitter.original_texture_absent=true
	emitter.original_texture=texture
	part.add_child(emitter)
	emitter.set_process(false)
	emitter.surface.retire()
	return emitter

func check_world_route(texture: Texture2D) -> void:
	var prior:=OS.get_environment("NWN_PARTICLE_PRESENTATION")
	OS.set_environment("NWN_PARTICLE_PRESENTATION","cx")
	var visibility:=ParticleVisibility.new()
	visibility.set_enabled(true)
	root.add_child(visibility)
	var world:=LiveWorld.new()
	world.set_meta("native_surface_output",true)
	root.add_child(world)
	world.set_process(false)
	OS.set_environment("NWN_PARTICLE_PRESENTATION",prior)
	var camera:=Camera3D.new()
	world.add_child(camera)
	camera.position=Vector3(0,0,10)
	camera.current=true
	var emitter:=particle(world,texture,false,true)
	emitter.get_parent().position.x=0.0
	var lamp:=ModelPointLight.new()
	lamp.configure({"color":[1.0,0.5,0.25],"radius":8.0})
	world.add_child(lamp)
	var area:=Area.new()
	world.add_child(area)
	area.set_process(false)
	area.configure({},world)
	area.camera=camera
	var fields:={"98":0,"9c":0,"a0":0,"a4":20,"a8":false,"b8":0xffffff,"bc":0xffffff,"c0":0x994422,"c4":20,
		"c8":false,"cc":0,"d0":-1,"d4":0,"d8":false,"dc":false,"e0":0,"104":100,"108":45}
	check(area.receive({"revision":1,"state":{"fields":fields,"time":{"timeOfDay":1},"minutesPerHour":1,"elapsed":0}}),"CX receives authored area fog")
	var cx_state:=Surface.cx_packet(world)
	check(cx_state.size()==20 and cx_state[3]==0.0 and cx_state[7]==0.0 and cx_state[11]==1.0,"An indoor area publishes CX fog without an invented sky or player origin")
	var actor:=Node3D.new()
	world.add_child(actor)
	actor.position=Vector3(1.0,2.0,3.0)
	world.controlled_id=1
	world.instances[world.controlled_id]=actor
	area.advance(0)
	cx_state=Surface.cx_packet(world)
	check(cx_state.slice(0,4)==[1.0,2.0,3.0,1.0] and camera.far>area.range_state.far,"The active area uses the controlled character and extends the radial clip plane")
	world.instances.erase(world.controlled_id)
	world.focus_lighting.set_area([0.25,0.25,0.25],[0.0,0.0,0.0])
	await settle(8)
	var group=world.particle_stream_group
	check(group!=null and group.cx_records and group.fast_members==1,"LiveWorld selects the CX backend and registers an authored punch-through emitter")
	if group!=null:
		var data: Dictionary=group.snapshot()
		check(data.native.cx_records and data.native.fallbacks==0 and data.renderer.last_draws>0 and data.renderer.error==0,"LiveWorld publishes CX-only records through its normal compositor")
		check(data.renderer.last_point_lights==1,"The normal world route sends admitted lights to the CX draw")
		check(is_instance_valid(emitter.native_stream_group) and not emitter.is_processing() and emitter.failure.is_empty(),"Authored emitter uses only the shared owner")
		await check_scene_notifications(group,emitter)
		emitter.retire()
		emitter.get_parent().free()
		await settle(5)
		var absent:=particle(world,null,false,false,[1.0,1.0,1.0],"fxpa_cloud02")
		await settle(5)
		data=group.snapshot()
		check(absent.failure.is_empty() and absent.active_count()>0 and data.fast_members==1 and data.native.fallbacks==0 and data.renderer.last_draws==0,
			"An absent catalog atlas keeps simulation on CX without submitting an untextured draw")
		absent.retire()
		absent.get_parent().free()
		await settle(4)
		await check_cx_sun_shadow(world,area,group,camera,texture)
		if ClassDB.class_exists("NwnParticleShadowAtlas"):
			lamp.hide()
			await check_cx_omni_shadow(world,group,camera,texture)
			lamp.show()
		await check_cx_precipitation(area,group,visibility)
		await check_cx_rain_haze(world,area,group,camera,texture)
		await check_cx_weather_cover(world,area,group,camera)
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--weather-install="): await check_cx_weather_models(world,area,group,camera,actor,arg.trim_prefix("--weather-install="))
	world.close()
	world.free()
	visibility.free()
	await settle(4)
	check(Surface.snapshot().owner==0,"CX world fog retires with its area")

func check_cx_omni_shadow(world: Node3D,group: Node,camera: Camera3D,texture: Texture2D) -> void:
	var original_size:=root.positional_shadow_atlas_size
	root.positional_shadow_atlas_size=1024
	world.focus_lighting.set_area([0.02,0.02,0.02],[0.0,0.0,0.0])
	Surface.publish(world,Vector3.ZERO,true,100.0,110.0)
	var torch:=ModelPointLight.new()
	torch.configure({"color":[1.0,0.6,0.3],"radius":10.0,"shadow":1})
	world.add_child(torch)
	torch.position=Vector3(0.0,5.0,5.0)
	torch.shadow_bias=0.02
	torch.shadow_enabled=true
	var slab:=MeshInstance3D.new()
	var geometry:=BoxMesh.new()
	geometry.size=Vector3(2.9,1.65,1.0)
	slab.mesh=geometry
	var dark:=StandardMaterial3D.new()
	dark.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	dark.albedo_color=Color.BLACK
	slab.material_override=dark
	slab.position=Vector3(-1.45,2.5,2.5)
	world.add_child(slab)
	var left:=particle(world,texture,false,false,[1.0,1.0,1.0])
	left.get_parent().position.x=-2.9
	var right:=particle(world,texture,false,false,[1.0,1.0,1.0])
	right.get_parent().position.x=2.9
	var left_pixel:=Vector2i(camera.unproject_position(left.get_parent().position).round())
	var right_pixel:=Vector2i(camera.unproject_position(right.get_parent().position).round())
	await settle(10)
	var frame:=root.get_texture().get_image()
	var shaded:=frame.get_pixelv(left_pixel).r
	var lit:=frame.get_pixelv(right_pixel).r
	check(group.renderer.has_omni_shadow_draw() and lit>shaded+0.09,
		"A caster blocks point-lamp light from one smoke quad in the real viewport atlas "+str([lit,shaded]))
	slab.hide()
	await settle(10)
	frame=root.get_texture().get_image()
	check(frame.get_pixelv(left_pixel).r>shaded+0.09 and absf(frame.get_pixelv(right_pixel).r-lit)<0.03,
		"Removing the caster refreshes the same lamp slot and reveals the affected quad")
	for emitter in [left,right]:
		emitter.retire()
		emitter.get_parent().queue_free()
	torch.queue_free()
	slab.queue_free()
	root.positional_shadow_atlas_size=original_size
	await settle(5)

func check_scene_notifications(group: Node,emitter: Node3D) -> void:
	var parent:=emitter.get_parent() as Node3D
	var id:=emitter.get_instance_id()
	var before: Dictionary=group.info(id)
	parent.hide()
	await settle(4)
	check(group.info(id).elapsed==before.elapsed and group.snapshot().renderer.last_draws==0,
		"Inherited visibility freezes CX simulation and removes its draw")
	parent.show()
	await settle(4)
	check(group.info(id).elapsed>before.elapsed and group.snapshot().renderer.last_draws>0,
		"Showing the parent resumes the same CX emitter")
	before=group.info(id)
	parent.process_mode=Node.PROCESS_MODE_DISABLED
	await settle(4)
	check(group.info(id).elapsed==before.elapsed,"Inherited disabled mode freezes the CX clock")
	parent.process_mode=Node.PROCESS_MODE_INHERIT
	await settle(4)
	check(group.info(id).elapsed>before.elapsed,"Enabling the parent resumes the CX clock")
	before=group.info(id)
	var prior_mode:=group.process_mode
	group.process_mode=Node.PROCESS_MODE_ALWAYS
	paused=true
	await settle(4)
	check(group.info(id).elapsed==before.elapsed,"SceneTree pause invalidates emitter eligibility when the group stays active")
	emitter.process_mode=Node.PROCESS_MODE_WHEN_PAUSED
	await settle(4)
	check(group.info(id).elapsed>before.elapsed,"An emitter explicitly allowed to process during pause resumes")
	emitter.process_mode=Node.PROCESS_MODE_INHERIT
	paused=false
	group.process_mode=prior_mode
	await settle(4)
	if has_method("set_suspend"):
		before=group.info(id)
		call("set_suspend",true)
		emitter.process_mode=Node.PROCESS_MODE_WHEN_PAUSED
		call("set_suspend",false)
		await settle(4)
		check(group.info(id).elapsed==before.elapsed,"Resuming the SceneTree applies mode changes made during suspension")
		emitter.process_mode=Node.PROCESS_MODE_INHERIT
		await settle(4)

func check_cx_sun_shadow(world: Node3D,area: Node,group: Node,camera: Camera3D,texture: Texture2D) -> void:
	var prior_mask:=camera.cull_mask
	camera.cull_mask=1
	var terrain:=Terrain.new()
	world.add_child(terrain)
	world.terrain=terrain
	var caster:=MeshInstance3D.new()
	var mesh:=BoxMesh.new()
	mesh.size=Vector3(4.8,8.0,0.3)
	caster.mesh=mesh
	caster.layers=2
	caster.position=Vector3(-2.8,0,4)
	terrain.add_child(caster)
	var sun: DirectionalLight3D=area.sunlight
	sun.global_basis=Basis.IDENTITY
	sun.light_energy=1.0
	sun.shadow_enabled=true
	sun.shadow_opacity=1.0
	world.focus_lighting.set_area([0.06,0.06,0.06],[0.9,0.9,0.9])
	Surface.publish(world,Vector3.ZERO,true,100.0,110.0)
	var flare:=particle(world,texture,true,false,[1.0,1.0,1.0])
	flare.get_parent().position=Vector3(-2.8,2.1,0)
	var cutout:=particle(world,texture,false,true,[1.0,1.0,1.0])
	cutout.get_parent().position=Vector3(-2.8,-2.1,0)
	await settle(6)
	check(group.sun_depth==null,"Additive and punch-through draws do not request sun captures")
	var unlit_image:=root.get_texture().get_image()
	var left:=particle(world,texture,false,false,[1.0,1.0,1.0])
	left.get_parent().position.x=-2.8
	var right:=particle(world,texture,false,false,[1.0,1.0,1.0])
	right.get_parent().position.x=2.8
	await settle(8)
	var shaded:=root.get_texture().get_image()
	var left_pixel:=Vector2i(camera.unproject_position(left.get_parent().position).round())
	var right_pixel:=Vector2i(camera.unproject_position(right.get_parent().position).round())
	var flare_pixel:=Vector2i(camera.unproject_position(flare.get_parent().position).round())
	var cutout_pixel:=Vector2i(camera.unproject_position(cutout.get_parent().position).round())
	var colors: Array[float]=[shaded.get_pixelv(left_pixel).r,shaded.get_pixelv(right_pixel).r]
	check(colors[1]>colors[0]+0.12,"Static sun caster darkens only the sheltered blended particle "+str(colors))
	check(shaded.get_pixelv(flare_pixel)==unlit_image.get_pixelv(flare_pixel) and shaded.get_pixelv(cutout_pixel)==unlit_image.get_pixelv(cutout_pixel),
		"Active shadow maps leave additive and punch-through pixels unchanged")
	if group.sun_depth!=null:
		var captures: Array=group.sun_depth.captures
		check(captures.size()==2,"The particle sun publishes two cascades")
		if captures.size()==2:
			var bakes: Array=[captures[0].snapshot().get("bakes",0),captures[1].snapshot().get("bakes",0)]
			await settle(6)
			check(bakes[0]>0 and bakes[1]>0 and bakes==[captures[0].snapshot().get("bakes",0),captures[1].snapshot().get("bakes",0)],
				"Stable sun and casters reuse both depth textures")
	world.has_priority_origin=true
	world.priority_origin=Vector3(40,0,0)
	await settle(6)
	var far_fit:=root.get_texture().get_image()
	check(absf(far_fit.get_pixelv(left_pixel).r-colors[0])<0.03,"Far cascade preserves the occluded particle beyond the inner cascade")
	caster.hide()
	await settle(6)
	var cleared:=root.get_texture().get_image()
	check(cleared.get_pixelv(left_pixel).r>colors[0]+0.12,"Removing the caster releases the shadow")
	caster.show()
	await settle(6)
	check(absf(root.get_texture().get_image().get_pixelv(left_pixel).r-colors[0])<0.03,"Showing the caster restores the shadow")
	sun.shadow_enabled=false
	await settle(5)
	check(root.get_texture().get_image().get_pixelv(left_pixel)==cleared.get_pixelv(left_pixel),"Disabling authored sun shadows restores direct light")
	sun.shadow_enabled=true
	await check_cx_moving_sun(world,group,caster,right_pixel,colors[1])
	for emitter in [flare,cutout,left,right]:
		emitter.retire()
		emitter.get_parent().queue_free()
	world.terrain=null
	terrain.queue_free()
	world.has_priority_origin=false
	camera.cull_mask=prior_mask
	area.advance(0.0)
	await settle(5)

func check_cx_moving_sun(world: Node3D,group: Node,caster: MeshInstance3D,target: Vector2i,lit: float) -> void:
	var object_id:=4278255673
	var mover:=Node3D.new()
	world.add_child(mover)
	mover.position=Vector3(2.8,0,4)
	var skeleton:=Skeleton3D.new()
	skeleton.name="CasterSkeleton"
	mover.add_child(skeleton)
	skeleton.add_bone("caster")
	var skin:=Skin.new()
	skin.add_bind(0,Transform3D.IDENTITY)
	var surface:=caster.mesh.surface_get_arrays(0)
	var count: int=surface[Mesh.ARRAY_VERTEX].size()
	var bone_indices:=PackedInt32Array()
	var bone_weights:=PackedFloat32Array()
	bone_indices.resize(count*4)
	bone_weights.resize(count*4)
	for vertex in count: bone_weights[vertex*4]=1.0
	surface[Mesh.ARRAY_BONES]=bone_indices
	surface[Mesh.ARRAY_WEIGHTS]=bone_weights
	var geometry:=ArrayMesh.new()
	geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,surface)
	var mesh:=MeshInstance3D.new()
	mesh.mesh=geometry
	mesh.skin=skin
	mesh.skeleton=NodePath("../CasterSkeleton")
	mesh.layers=2
	mover.add_child(mesh)
	var source:={"id":object_id,"objectType":5,"areaId":world.area_id}
	world.instances[object_id]=mover
	world.instance_ready.emit(object_id,source,mover)
	await settle(8)
	var shaded:=root.get_texture().get_image().get_pixelv(target).r
	check(shaded<lit-0.12,"A moving skinned caster darkens smoke beside a static caster "+str([shaded,lit]))
	if group.sun_depth.moving_captures.size()!=2:
		check(false,"Both moving cascade layers are registered")
	else:
		var static_fit: CompositorEffect=group.sun_depth.captures[1]
		var moving_fit: CompositorEffect=group.sun_depth.moving_captures[1]
		var static_bakes: int=static_fit.snapshot().bakes
		var moving_bakes: int=moving_fit.snapshot().bakes
		await settle(5)
		check(moving_fit.snapshot().bakes==moving_bakes,"A still actor reuses the moving map")
		mover.position.x=12.0
		await settle(6)
		check(absf(root.get_texture().get_image().get_pixelv(target).r-lit)<0.03,
			"Changing the object's world transform moves its particle shadow")
		skeleton.set_bone_pose_position(0,Vector3(-9.2,0,0))
		await settle(8)
		check(absf(root.get_texture().get_image().get_pixelv(target).r-shaded)<0.03,
			"Animating a bone updates the shadow without moving the object's root")
		check(static_fit.snapshot().bakes==static_bakes and moving_fit.snapshot().bakes>moving_bakes,
			"Transform and pose changes bake only the moving layer")
		var terrain: Node=world.terrain
		world.terrain=null
		await settle(5)
		check(absf(root.get_texture().get_image().get_pixelv(target).r-shaded)<0.03,
			"The moving layer shades particles even when the scene has no static casters")
		world.terrain=terrain
		world.instance_removed.emit(object_id)
		world.instances.erase(object_id)
		mover.queue_free()
		await settle(6)
		check(group.sun_depth.moving_fits().is_empty() and absf(root.get_texture().get_image().get_pixelv(target).r-lit)<0.03,
			"Removing the last mover stops sampling its depth immediately")
		await check_observed_rigid_caster(world,group,caster,target,lit,object_id)
		return
	world.instance_removed.emit(object_id)
	world.instances.erase(object_id)
	mover.queue_free()

func check_observed_rigid_caster(world: Node3D,group: Node,caster: MeshInstance3D,
		target: Vector2i,lit: float,object_id: int) -> void:
	var mover:=Node3D.new()
	world.add_child(mover)
	mover.position=Vector3(2.8,0,4)
	var mesh:=ActorShadowMesh.new()
	mesh.mesh=caster.mesh
	mesh.layers=2
	mover.add_child(mesh)
	world.instances[object_id]=mover
	world.instance_ready.emit(object_id,{"id":object_id,"objectType":5,"areaId":world.area_id},mover)
	await settle(8)
	var mesh_id:=mesh.get_instance_id()
	var depth: Node=group.sun_depth
	check(depth.moving_meshes.has(mesh_id) and not depth.moving_polled.has(mesh_id),
		"Rigid actor renders through the notification path")
	check(root.get_texture().get_image().get_pixelv(target).r<lit-0.12,
		"Observed rigid caster shades the smoke")
	mover.position.x=12.0
	await RenderingServer.frame_post_draw
	check(depth.moving_meshes.get(mesh_id).transform==mesh.global_transform,
		"Parent transform reaches the proxy before the first frame completes")
	await settle(5)
	check(absf(root.get_texture().get_image().get_pixelv(target).r-lit)<0.03,
		"Observed rigid caster movement clears its old shadow")
	world.instance_removed.emit(object_id)
	world.instances.erase(object_id)
	mover.queue_free()
	await settle(6)
	check(depth.moving_fits().is_empty(),"Observed rigid caster retirement releases the moving layer")

func pixel_changes(before: Image,after: Image,begin: int=0,end: int=-1) -> int:
	var from:=before.get_data()
	var to:=after.get_data()
	var stride:=from.size()/(before.get_width()*before.get_height())
	var changed:=0
	for y in before.get_height():
		for x in range(begin,before.get_width() if end<0 else end):
			var i: int=(y*before.get_width()+x)*stride
			if absi(from[i]-to[i])>=3 or absi(from[i+1]-to[i+1])>=3 or absi(from[i+2]-to[i+2])>=3: changed+=1
	return changed

func read_weather_records(effect: CompositorEffect) -> PackedByteArray:
	var lock:=Mutex.new()
	var answer: Array[PackedByteArray]=[]
	RenderingServer.call_on_render_thread(func():
		var gpu=effect.precipitation
		var bytes:=PackedByteArray()
		if gpu!=null and gpu.indirect.is_valid():
			var command: PackedByteArray=effect.rd.buffer_get_data(gpu.indirect,0,16)
			var count:=command.decode_u32(4)
			if count>0: bytes=effect.rd.buffer_get_data(gpu.records,0,count*16)
		lock.lock()
		answer.append(bytes)
		lock.unlock())
	await settle(2)
	lock.lock()
	var output:=answer[0] if not answer.is_empty() else PackedByteArray()
	lock.unlock()
	return output

func check_cx_rain_haze(world: Node3D,area: Node,group: Node,camera: Camera3D,texture: Texture2D) -> void:
	var original_projection:=camera.projection
	var original_size:=camera.size
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=6.0
	var panels: Array[MeshInstance3D]=[]
	var material:=StandardMaterial3D.new()
	material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color=Color.BLACK
	for point in [Vector3(-2,0,5),Vector3(2,0,-30)]:
		var quad:=QuadMesh.new()
		quad.size=Vector2(3.8,5.8)
		var panel:=MeshInstance3D.new()
		panel.mesh=quad
		panel.material_override=material
		panel.position=point
		world.add_child(panel)
		panels.append(panel)
	var near_pixel:=Vector2i(camera.unproject_position(panels[0].position).round())
	var far_pixel:=Vector2i(camera.unproject_position(panels[1].position).round())
	Surface.publish(world,Vector3.ZERO,true,100.0,110.0)
	await settle(5)
	var clear:=root.get_texture().get_image()
	area.receive_cx_weather({"type":1,"enabled":true})
	area.advance_weather(6.0)
	await settle(8)
	var rain:=root.get_texture().get_image()
	var status: Dictionary=group.effect.snapshot()
	var near_color:=rain.get_pixelv(near_pixel).srgb_to_linear()
	var far_color:=rain.get_pixelv(far_pixel).srgb_to_linear()
	check(status.rain_haze_builds>0 and status.failure.is_empty() and near_color.b<0.01 and far_color.b>0.045,
		"Rain leaves near geometry clear and scatters visibly onto distant geometry "+str([near_color,far_color]))
	area.advance_weather(0.1)
	await settle(5)
	check(group.effect.snapshot().rain_haze_builds==status.rain_haze_builds,"Moving droplets reuse an unchanged rain volume")
	rain=root.get_texture().get_image()
	var emitters: Array[Node3D]=[]
	for panel in panels:
		var emitter:=particle(world,texture,true,false,[1.0,0.0,0.0])
		emitter.get_parent().position=panel.position+Vector3(0,0,2)
		emitters.append(emitter)
	await settle(8)
	var wet_particles:=root.get_texture().get_image()
	area.receive_cx_weather({"type":1,"enabled":false})
	area.advance_weather(6.0)
	await settle(8)
	var dry_particles:=root.get_texture().get_image()
	var dry_near:=dry_particles.get_pixelv(near_pixel).srgb_to_linear().r-clear.get_pixelv(near_pixel).srgb_to_linear().r
	var wet_near:=wet_particles.get_pixelv(near_pixel).srgb_to_linear().r-rain.get_pixelv(near_pixel).srgb_to_linear().r
	var dry_far:=dry_particles.get_pixelv(far_pixel).srgb_to_linear().r-clear.get_pixelv(far_pixel).srgb_to_linear().r
	var wet_far:=wet_particles.get_pixelv(far_pixel).srgb_to_linear().r-rain.get_pixelv(far_pixel).srgb_to_linear().r
	check(dry_near>0.4 and dry_far>0.4 and absf(wet_near-dry_near)<0.03 and wet_far<dry_far*0.96 and wet_far>dry_far*0.83,
		"CX additive particles transmit through the same volume to their own depth "+str([dry_near,wet_near,dry_far,wet_far]))
	for emitter in emitters:
		emitter.retire()
		emitter.get_parent().free()
	await settle(5)
	check(pixel_changes(clear,root.get_texture().get_image())==0,"Stopping rain removes the far veil")
	# Both panels are now equally far away. Only the left ray is roofed.
	panels[0].position.z=panels[1].position.z
	var terrain:=Terrain.new()
	world.add_child(terrain)
	world.terrain=terrain
	var roof:=MeshInstance3D.new()
	var slab:=BoxMesh.new()
	slab.size=Vector3(60.0,0.2,110.0)
	roof.mesh=slab
	roof.position=Vector3(-30,30,0)
	terrain.add_child(roof)
	area.receive_cx_weather({"type":1,"enabled":true})
	area.advance_weather(6.0)
	await settle(9)
	var sheltered:=root.get_texture().get_image()
	var under:=sheltered.get_pixelv(near_pixel).srgb_to_linear().b
	var outside:=sheltered.get_pixelv(far_pixel).srgb_to_linear().b
	check(outside>0.045 and under<outside*0.4,
		"The far veil is weaker under the same cover that screens falling rain "+str([under,outside]))
	world.terrain=null
	terrain.queue_free()
	area.receive_cx_weather({"type":1,"enabled":false})
	area.advance_weather(6.0)
	for panel in panels: panel.free()
	camera.projection=original_projection
	camera.size=original_size
	area.advance(0.0)
	await settle(4)

func check_cx_precipitation(area: Node,group: Node,visibility: Node) -> void:
	var clear:=root.get_texture().get_image()
	check(area.receive_cx_weather({"type":1,"enabled":1}),"The numeric server rain bit is accepted")
	area.advance_weather(3.0)
	area.advance_weather(0.0)
	check(area.weather.current==1 and area.weather.intensity==50.0,"Rain takes the original area fade")
	area.receive_cx_weather({"type":1.0,"enabled":true})
	area.advance_weather(3.0)
	check(area.weather.remaining==0 and area.weather.intensity==100.0,"Repeated headers do not restart the fade")
	await settle(8)
	var rain:=root.get_texture().get_image()
	var rendering: Dictionary=group.effect.snapshot()
	check(rendering.precipitation_active and rendering.precipitation_draws>0 and rendering.failure.is_empty(),
		"Rain goes through CX compute cull and indirect draw "+str(rendering.failure))
	check(pixel_changes(clear,rain)>40,"GPU rain changes the actual viewport")
	visibility.set_enabled(false)
	area.advance_weather(0.0)
	await settle(4)
	check(not group.effect.snapshot().precipitation_active and pixel_changes(clear,root.get_texture().get_image())==0,
		"The client particle toggle hides weather without resetting the server fade")
	visibility.set_enabled(true)
	var original_msaa:=root.msaa_3d
	root.msaa_3d=Viewport.MSAA_DISABLED
	check(area.receive_cx_weather({"type":2,"enabled":true}),"The server switches the CX field to snow")
	area.advance_weather(6.0)
	await settle(8)
	var snow:=root.get_texture().get_image()
	check(area.weather.current==2 and pixel_changes(clear,snow)>40 and pixel_changes(rain,snow)>40,
		"Snow replaces the rain with its distinct GPU field")
	root.msaa_3d=original_msaa
	area.receive_cx_weather({"type":2,"enabled":false})
	area.advance_weather(3.0)
	check(area.weather.current==2 and area.weather.intensity==100.0,"The first stop tick keeps the old field density")
	area.advance_weather(3.0)
	await settle(6)
	rendering=group.effect.snapshot()
	check(not rendering.precipitation_active and pixel_changes(clear,root.get_texture().get_image())==0,
		"Clear removes the GPU field and restores the scene")

func check_cx_weather_cover(world: Node3D,area: Node,group: Node,camera: Camera3D) -> void:
	camera.cull_mask=1
	var terrain:=Terrain.new()
	world.add_child(terrain)
	world.terrain=terrain
	var roof:=MeshInstance3D.new()
	var slab:=BoxMesh.new()
	slab.size=Vector3(60.0,0.2,110.0)
	roof.mesh=slab
	roof.layers=2
	roof.position=Vector3(-30.0,30.0,0.0)
	terrain.add_child(roof)
	await settle(4)
	var clear:=root.get_texture().get_image()
	area.receive_cx_weather({"type":1,"enabled":true})
	area.advance_weather(6.0)
	await settle(10)
	var half:=clear.get_width()/2
	var left_roof:=root.get_texture().get_image()
	var left:=pixel_changes(clear,left_roof,0,half-12)
	var right:=pixel_changes(clear,left_roof,half+12)
	var status: Dictionary=group.effect.snapshot()
	var bakes: int=status.weather_cover_bakes
	check(bakes>0 and status.failure.is_empty() and right>40 and left<right/4,
		"The GPU cover map shelters the left roof while rain continues on its exposed side "+str([left,right,status]))
	for frame in 8:
		area.advance_weather(0.0)
		await process_frame
	await RenderingServer.frame_post_draw
	check(group.effect.snapshot().weather_cover_bakes==bakes,"Unchanged casters and camera reuse the same depth attachment")
	var initial:=camera.position
	camera.position.x+=2.0
	area.advance_weather(0.0)
	await settle(4)
	check(group.effect.snapshot().weather_cover_bakes==bakes,"The cover map holds while the camera stays within its fit")
	camera.position=initial
	roof.position.x=30.0
	terrain.progress.emit({})
	for frame in 33:
		area.advance_weather(0.0)
		await process_frame
	await settle(5)
	var right_roof:=root.get_texture().get_image()
	var exposed_left:=pixel_changes(clear,right_roof,0,half-12)
	var covered_right:=pixel_changes(clear,right_roof,half+12)
	check(group.effect.snapshot().weather_cover_bakes==bakes+1 and exposed_left>40 and covered_right<exposed_left/4,
		"A new static scene publication rebakes once and updates the sheltered side "+str([exposed_left,covered_right]))
	roof.hide()
	area.advance_weather(0.0)
	await settle(5)
	var exposed:=root.get_texture().get_image()
	check(pixel_changes(clear,exposed,0,half-12)>40 and pixel_changes(clear,exposed,half+12)>40,
		"Removing cover admits rain on both sides immediately")
	roof.show()
	area.receive_cx_weather({"type":2,"enabled":true})
	area.advance_weather(6.0)
	await settle(8)
	var snow:=root.get_texture().get_image()
	var snow_open:=pixel_changes(clear,snow,0,half-12)
	var snow_sheltered:=pixel_changes(clear,snow,half+12)
	check(snow_open>15 and snow_sheltered<snow_open/3,
		"Snow uses its angled shelter map and falls only on exposed ground "+str([snow_open,snow_sheltered]))
	area.receive_cx_weather({"type":1,"enabled":true})
	area.advance_weather(6.0)
	area.receive_cx_weather({"type":1,"enabled":false})
	area.advance_weather(6.0)
	await settle(8)
	var drips:=await read_weather_records(group.effect)
	var at_edge:=not drips.is_empty()
	for offset in range(0,drips.size(),16):
		var x:=drips.decode_float(offset)
		var key:=drips.decode_float(offset+12)
		at_edge=at_edge and x>=-0.26 and x<=1.26 and key<0.0
	check(area.weather.instances==0 and group.effect.snapshot().precipitation_active and at_edge,
		"With rain stopped, actual GPU records contain only drips within a meter of the wet roof edge "+str(drips.size()/16))
	var wet: float=area.cx_roof_wetness
	for tick in 12: area.advance_weather(0.25)
	check(area.cx_roof_wetness<wet and area.cx_roof_wetness>0.0,"The roof continues dripping while its wetness decays")
	for tick in 720: area.advance_weather(0.25)
	await settle(6)
	check(area.cx_roof_wetness==0.0 and not group.effect.snapshot().precipitation_active
		and pixel_changes(clear,root.get_texture().get_image())==0,"Dry-out releases the drip draw and restores the scene")
	area.receive_cx_weather({"type":2,"enabled":true})
	area.advance_weather(6.0)
	area.source.fields["8"]=1
	area.advance_weather(0.0)
	await settle(5)
	check(not group.effect.snapshot().precipitation_active and pixel_changes(clear,root.get_texture().get_image())==0,
		"An interior area suppresses CX's procedural precipitation")
	area.source.fields.erase("8")
	area.receive_cx_weather({"type":2,"enabled":false})
	area.advance_weather(6.0)
	world.terrain=null
	terrain.queue_free()
	await settle(5)

func check_cx_weather_models(world: Node3D,area: Node,group: Node,camera: Camera3D,actor: Node3D,install: String) -> void:
	var catalog:=Catalog.new()
	check(catalog.mount_install(install),"Custom weather loads original resources from the install")
	var directory:=ProjectSettings.globalize_path("res://.cache/cx-weather-model-probe-"+str(OS.get_process_id()))
	DirAccess.make_dir_recursive_absolute(directory)
	var table:=FileAccess.open(directory.path_join("weathertypes.2da"),FileAccess.WRITE)
	if table==null:
		check(false,"Weather table fixture can be written")
		return
	table.store_string("2DA V2.0\n\nLabel Model Animation ModelLightning FadeTime\n"+
		"0 Clear **** **** **** 6000\n1 Rain fx_rain rain **** 6000\n2 Snow fx_snow snow **** 6000\n"+
		"3 ReplacedMappedRow fx_snow snow **** 6000\n4 Inactive **** **** **** 6000\n5 Inactive **** **** **** 6000\n"+
		"6 Inactive **** **** **** 6000\n7 Custom fx_rain rain **** 6000\n")
	table.close()
	check(catalog.mount_directory(directory,40000000,[2017]),"The scene catalog admits an overridden WeatherTypes table")
	world.catalog=catalog
	world.references=ReferenceAssets.new()
	world.add_child(world.references)
	world.references.configure(catalog,world.pool,directory)
	world.set_meta("native_reference_hub",world.references)
	world.instances[world.controlled_id]=actor
	camera.position=Vector3(0.0,8.0,8.0)
	camera.look_at(actor.global_position)
	await settle(5)
	var clear:=root.get_texture().get_image()
	var first: WeakRef
	for row in [7,3]:
		check(area.receive_cx_weather({"type":row,"enabled":true}),"Authored row reaches live weather state")
		area.advance_weather(3.0)
		area.advance_weather(0.0)
		var began:=Time.get_ticks_msec()
		while is_instance_valid(area.cx_weather_models) and area.cx_weather_models.snapshot().instances.size()<6 and Time.get_ticks_msec()-began<10000:
			await process_frame
		await settle(8)
		var data: Dictionary=area.snapshot().cx_precipitation
		var models: Dictionary=data.get("models",{})
		check(models.get("instances",[]).size()==6 and models.get("row",0)==row and models.get("errors",[]).is_empty(),
			"Original WeatherTypes model installs at six independent anchors "+str(models))
		check(not group.effect.snapshot().precipitation_active and group.fast_members>=6 and group.snapshot().native.fallbacks==0,
			"Custom weather emits through CX records and bypasses procedural rain or snow "+str(group.snapshot()))
		var changed:=0
		for tick in 25:
			group.step(0.1)
			await settle(1)
			changed=maxi(changed,pixel_changes(clear,root.get_texture().get_image()))
			if changed>5: break
		var output: Dictionary=group.snapshot().renderer
		check(output.last_vertices>0 and changed>5,
			"The original weather model's particles reach the viewport through the CX draw "+str([row,changed,output.last_vertices]))
		if models.get("instances",[]).size()==6:
			var first_clock: Dictionary=models.instances[0].clock
			check(first_clock.clip==models.clip and first_clock.time>0.0,"The authored weather clip has advanced to the intensity sample")
			for instance in models.instances:
				check(instance.clock.time==first_clock.time and instance.clock.clip==models.clip,"All six instances share the authored pose sample")
			await settle(4)
			check(area.cx_weather_models.snapshot().instances[0].clock.time==first_clock.time,"Unchanged intensity keeps the original weather controller frozen")
		if first!=null: check(first.get_ref()==null,"Changing to a different weather row retires the original references")
		if is_instance_valid(area.cx_weather_models): first=weakref(area.cx_weather_models)
	area.receive_cx_weather({"type":1,"enabled":true})
	area.advance_weather(6.0)
	await settle(6)
	check(not is_instance_valid(area.cx_weather_models) and group.fast_members==0 and group.effect.snapshot().precipitation_active,
		"Changing to stock rain retires the authored models and restores the CX field")
	check(first!=null and first.get_ref()==null,"No retired custom weather owner survives")
	area.receive_cx_weather({"type":7,"enabled":true})
	area.advance_weather(6.0)
	var canceled: WeakRef=weakref(area.cx_weather_models)
	area.receive_cx_weather({"type":1,"enabled":false})
	area.advance_weather(6.0)
	await settle(4)
	check(canceled.get_ref()==null and world.references.requests.is_empty() and group.fast_members==0,
		"Clearing weather cancels model publication even before any reference is delivered")
	world.instances.erase(world.controlled_id)
	await check_cx_chunk_catalog(world,group,catalog)

func chunk_probe(world: Node3D,resource: String,position: Vector3) -> Node3D:
	var part:=Node3D.new()
	part.position=position
	world.add_child(part)
	var emitter:=Emitter.new()
	emitter.source_path=NodePath("..")
	emitter.source_model_flags=0
	emitter.original_properties={"update":"Fountain","render":"Normal","blend":"Normal",
		"flags":0,"chunkname":resource,"texture":"NULL","birthrate":20.0,"lifeexp":0.25,
		"velocity":0.4,"sizestart":0.7,"sizeend":0.7,"alphastart":1.0,"alphaend":1.0}
	part.add_child(emitter)
	return emitter

func check_cx_chunk_catalog(world: Node3D,group: Node,catalog: RefCounted) -> void:
	check(catalog.has_resource("plc_chunk_s01",2002) and not catalog.has_resource("cx_nomodel",2002),
		"Chunk test has an original model and an absent resource in the same catalog")
	var original:=chunk_probe(world,"plc_chunk_s01",Vector3(0.0,1.0,2.0))
	var missing:=chunk_probe(world,"cx_nomodel",Vector3(1.0,1.0,2.0))
	var deadline:=Time.get_ticks_msec()+10000
	while is_instance_valid(original.chunk_models) and not original.chunk_models.ready() and original.failure.is_empty() and Time.get_ticks_msec()<deadline:
		await process_frame
	group.set_process(false)
	for index in 18: group.step(0.05)
	await settle(5)
	var data: Dictionary=group.snapshot()
	check(data.fast_members==2 and data.native.cx_records and data.native.fallbacks==0 and data.renderer.last_draws==0,
		"Both Chunky emitters simulate on CX and omit billboard records")
	var real_chunks: Dictionary=original.chunk_models.snapshot()
	var absent_chunks: Dictionary=missing.chunk_models.snapshot()
	check(original.failure.is_empty() and real_chunks.created>0 and real_chunks.detached>0 and real_chunks.impact_requests>real_chunks.created,
		"Original attached model instances play impact, detach and recycle "+str(real_chunks))
	check(missing.failure.is_empty() and absent_chunks.missing_source and absent_chunks.created==0 and missing.active_count()>0
		and world.references.stats.missing_chunk_sources.get("cx_nomodel",0)==1,
		"Catalog absence retains live native particles and reports the exact missing model")
	var retained: Array[WeakRef]=[]
	for model in original.chunk_models.models: retained.append(weakref(model))
	for emitter in [original,missing]:
		emitter.retire()
		emitter.get_parent().queue_free()
	group.set_process(true)
	await settle(5)
	check(retained.all(func(reference): return reference.get_ref()==null) and group.fast_members==0,
		"Retiring the emitters releases their pooled original chunk models")

func center_pixel() -> Color:
	var image:=root.get_texture().get_image()
	return image.get_pixel(image.get_width()/2,image.get_height()/2)

func register_order_probe(driver: Driver,world: Node3D,texture: Texture2D,height: float,additive: bool,tint: Array,punch_through: bool=false) -> Node3D:
	var emitter:=particle(world,texture,additive,false,tint)
	emitter.get_parent().position=Vector3(0,0,height)
	var result: Dictionary=driver.presentation.call("dispatch",0,{
		"id":emitter.get_instance_id(),"owner":emitter.native_owner,"providers":emitter.providers,
		"source_flags":0,"culling":false,"texture":texture,"additive":additive,"punch_through":punch_through,"two_sided":true
	})
	check(not result.has("error"),"Draw-order emitter registers")
	return emitter

func erase_order_probe(driver: Driver,emitters: Array) -> void:
	for emitter in emitters:
		driver.presentation.call("dispatch",3,{"id":emitter.get_instance_id()})
		emitter.retire()
		emitter.get_parent().free()

func check_cx_view_culling(driver: Driver,world: Node3D,texture: Texture2D) -> void:
	var camera := driver.camera
	var original_transform := camera.global_transform
	var original_projection := camera.projection
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	var emitter := register_order_probe(driver,world,texture,0.0,false,[1.0,0.0,0.0])
	var target := Vector3(25.0,0.0,0.0)
	emitter.get_parent().position = target
	await settle(8)
	driver.set_process(false)
	await settle(2)
	var retained: Dictionary = driver.presentation.call("dispatch",10,{"id":emitter.get_instance_id()})
	var outside: Dictionary = driver.renderer.call("dispatch",2,{})
	check(retained.vertices==6 and not retained.culled and outside.last_draws==0
		and outside.get("last_view_culled_ranges",0)==1 and outside.get("last_view_culled_vertices",0)==6,
		"CX drops a wholly clipped range from the draw while retaining the emitter packet")
	camera.look_at(target)
	await settle(4)
	var inside: Dictionary = driver.renderer.call("dispatch",2,{})
	var after: Dictionary = driver.presentation.call("dispatch",10,{"id":emitter.get_instance_id()})
	check(camera.global_position==original_transform.origin and inside.last_draws==1
		and inside.get("last_view_culled_ranges",-1)==0 and inside.last_submitted_vertices==4
		and after.frames==retained.frames and after.cx_rng_draws==retained.cx_rng_draws,
		"Rotating at the same eye admits the retained range without a new simulation step")
	camera.global_transform = original_transform
	camera.projection = original_projection
	erase_order_probe(driver,[emitter])
	driver.set_process(true)
	await settle(4)

func check_cx_fog(driver: Driver,world: Node3D,wall: Node3D,texture: Texture2D) -> void:
	wall.show()
	wall.position.z=-2.0
	var red:=register_order_probe(driver,world,texture,0.0,false,[1.0,0.0,0.0])
	await settle(5)
	var clear:=center_pixel()
	driver.fog=[0.0,0.0,1.0,0.0,4.0,6.0,0.5,3.0]
	await settle(5)
	var flat:=center_pixel()
	check(flat.r>0.16 and absf(flat.r-flat.b)<0.03,"The authored ramp mixes by view depth in the display carrier "+str(flat))
	driver.cx_fog=[0.0,0.0,0.0,1.0, 0.0,0.0,0.0,0.0, 0.0,0.0,0.0,1.0, 0.0,0.0,0.0,0.0, 0.0,0.0,0.0,0.0]
	await settle(5)
	var radial:=center_pixel()
	check(radial.is_equal_approx(clear),"Player-relative fog leaves a near-by particle clear despite camera depth")
	driver.cx_fog[3]=0.0
	driver.cx_fog[8]=0.5
	driver.cx_fog[9]=-2.0
	await settle(5)
	var thin:=center_pixel()
	check(thin.r>flat.r+0.10 and absf(thin.srgb_to_linear().b-flat.srgb_to_linear().b*exp(-1.0))<0.01,
		"The same authored ramp thins above its floor "+str(thin))
	driver.cx_fog[8]=0.0
	driver.cx_fog[9]=0.0
	driver.cx_fog[5]=1.0
	driver.cx_fog[7]=0.75
	await settle(5)
	var sky:=center_pixel()
	check(sky.g>flat.g+0.10 and sky.b<flat.b and absf(sky.r-flat.r)<0.03,"Sky mixing changes the fog target without changing the ramp "+str(sky))
	driver.cx_fog[14]=-1.0
	driver.cx_fog[15]=8.0
	driver.cx_fog[16]=0.35
	await settle(5)
	var sun:=center_pixel()
	check(sun.r>sky.r+0.10 and absf(sun.g-sky.g)<0.03,"Sun scatter adds light along the viewing ray "+str(sun))
	erase_order_probe(driver,[red])
	Surface.bind(world)
	Surface.publish(world,Vector3(0,0,1),true,4.0,6.0)
	Surface.publish_cx(world,Vector4.ZERO,Vector4(0,1,0,0.75),Vector4(0,0,0,1),Vector4(0,0,-1,8),Vector4(0.35,0,0,0))
	var material:=NativeMaterial.new()
	material.configure_values(Color.WHITE,texture,BaseMaterial3D.TEXTURE_FILTER_NEAREST,BaseMaterial3D.TRANSPARENCY_DISABLED,
		[0.0,0.0,0.0],[1.0,0.0,0.0],false,2,true)
	material.native_world_fog=true
	var geometry:=MeshInstance3D.new()
	geometry.mesh=QuadMesh.new()
	geometry.material_override=material
	world.add_child(geometry)
	await settle(6)
	var world_color:=center_pixel().srgb_to_linear()
	var particle_color:=sun.srgb_to_linear()
	check(Vector3(world_color.r,world_color.g,world_color.b).distance_to(Vector3(particle_color.r,particle_color.g,particle_color.b)/0.6)<0.035,
		"Native geometry and CX particles agree on the fog ramp and target "+str([world_color,particle_color]))
	geometry.free()
	Surface.retire(world)
	var additive:=register_order_probe(driver,world,texture,0.0,true,[1.0,0.0,0.0])
	await settle(5)
	var additive_fog:=center_pixel()
	driver.fog=[0,0,0,0,0,1,1,0]
	await settle(5)
	var additive_clear:=center_pixel()
	check(absf(additive_fog.srgb_to_linear().r-additive_clear.srgb_to_linear().r*0.5)<0.01 and additive_fog.g<0.01 and additive_fog.b<0.01,
		"Fog fades additive RGB contribution through alpha "+str([additive_fog,additive_clear]))
	erase_order_probe(driver,[additive])
	driver.cx_fog=[]
	var mean:=NativeSky._fog_texture_mean({"format":"rgba8","mips":[{"width":2,"height":2,"data":PackedByteArray([0,0,0,255,255,0,0,255,0,0,0,255,255,0,0,255])}]})
	check(absf(mean.x-pow(0.5,2.2))<0.02 and mean.w==1.0,"Sky fog color comes from the original texture's display-space average")

func check_cx_lighting(driver: Driver,world: Node3D,wall: Node3D,texture: Texture2D) -> void:
	wall.show()
	wall.position.z=-2.0
	var camera:=driver.camera
	var sun:=PackedFloat32Array([0.05,0.05,0.05,1.0, 0.6,0.6,0.6,0.0, -0.8,0.0,0.6,0.0])
	var lamp:=PackedFloat32Array([0.01,0.01,0.01,1.0, 0.0,0.0,0.0,0.0, 0.0,0.0,1.0,1.0])
	lamp.append_array(PackedFloat32Array([-1.1,0.0,0.65,2.0, 1.0,0.17,0.025,0.0, 0.6,1.0,0.0,0.0]))
	var left:=Vector2i(camera.unproject_position(Vector3(-0.65,0,0)).round())
	var right:=Vector2i(camera.unproject_position(Vector3(0.65,0,0)).round())
	var blend:=register_order_probe(driver,world,texture,0.0,false,[1.0,1.0,1.0])
	driver.cx_lighting=sun.to_byte_array()
	await settle(6)
	var image:=root.get_texture().get_image()
	var sun_left:=image.get_pixelv(left)
	var sun_right:=image.get_pixelv(right)
	check(sun_left.r>sun_right.r+0.09,"Directional lighting uses the hemisphere at each corner "+str([sun_left,sun_right]))
	driver.cx_lighting=lamp.to_byte_array()
	await settle(5)
	image=root.get_texture().get_image()
	var lamp_left:=image.get_pixelv(left)
	var lamp_right:=image.get_pixelv(right)
	check(lamp_left.r>lamp_right.r+0.08 and lamp_left.r>lamp_left.b+0.08,"Point lighting varies across one particle and carries the lamp's color "+str([lamp_left,lamp_right]))
	var state: Dictionary=driver.renderer.call("dispatch",2,{})
	await settle(5)
	var next: Dictionary=driver.renderer.call("dispatch",2,{})
	check(next.last_point_lights==1 and next.light_upload_bytes==state.light_upload_bytes,"Unchanged lights remain on the GPU")
	check(state.light_cluster_cells==32*18*24 and state.light_cluster_builds>0 and next.light_cluster_builds==state.light_cluster_builds,
		"Vulkan uses the perspective froxel grid and reuses it while the view and lights hold "+str([state,next]))
	var dense:=lamp.slice(0,12)
	dense[11]=66.0
	for i in 65:
		dense.append_array(PackedFloat32Array([40.0+float(i),25.0,-10.0,2.0, 0.5,1.0,0.5,0.0, 0.6,1.0,0.0,0.0]))
	dense.append_array(lamp.slice(12))
	driver.cx_lighting=dense.to_byte_array()
	await settle(5)
	image=root.get_texture().get_image()
	check(image.get_pixelv(left).is_equal_approx(lamp_left) and image.get_pixelv(right).is_equal_approx(lamp_right),
		"A nearby lamp in mask word three produces the same lighting among distant lamps")
	state=driver.renderer.call("dispatch",2,{})
	check(state.last_point_lights==66 and state.light_cluster_builds==next.light_cluster_builds+1,"A new light list rebuilds the grid once")
	var lamp_record:=12+65*12
	dense[lamp_record+4]=0.025
	dense[lamp_record+6]=1.0
	driver.cx_lighting=dense.to_byte_array()
	await settle(5)
	image=root.get_texture().get_image()
	var blue_left:=image.get_pixelv(left)
	next=driver.renderer.call("dispatch",2,{})
	check(blue_left.b>blue_left.r+0.08 and next.light_upload_bytes>state.light_upload_bytes and next.light_cluster_builds==state.light_cluster_builds,
		"Color animation updates light data without rebuilding cells "+str(blue_left))
	dense[lamp_record]=1.1
	driver.cx_lighting=dense.to_byte_array()
	await settle(5)
	image=root.get_texture().get_image()
	var blue_right:=image.get_pixelv(right)
	state=driver.renderer.call("dispatch",2,{})
	check(blue_right.b>image.get_pixelv(left).b+0.08 and state.light_cluster_builds==next.light_cluster_builds+1,
		"Moving a lamp rebuilds its membership and lights the opposite side")
	var original_transform:=camera.global_transform
	var original_projection:=camera.projection
	var original_size:=camera.size
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=4.0
	camera.position.x+=0.25
	await settle(5)
	image=root.get_texture().get_image()
	var ortho_left:=Vector2i(camera.unproject_position(Vector3(-0.65,0,0)).round())
	var ortho_right:=Vector2i(camera.unproject_position(Vector3(0.65,0,0)).round())
	next=driver.renderer.call("dispatch",2,{})
	check(next.light_cluster_cells==32*18*24 and next.light_cluster_builds==state.light_cluster_builds+1
		and image.get_pixelv(ortho_right).b>image.get_pixelv(ortho_left).b+0.08,
		"An orthographic camera redraws the correct light cells when the view changes")
	camera.position.x=-2.45
	await settle(5)
	image=root.get_texture().get_image()
	var edge:=Vector2i(camera.unproject_position(Vector3(0.1,0,0)).round())
	var edge_color:=image.get_pixelv(edge)
	check(camera.unproject_position(Vector3(1,0,0)).x>=image.get_width() and edge_color.b>edge_color.r+0.08,
		"A lamp still lights the visible part of a quad whose bright corner is outside the viewport "+str(edge_color))
	next=driver.renderer.call("dispatch",2,{})
	camera.global_transform=original_transform
	camera.projection=original_projection
	camera.size=original_size
	erase_order_probe(driver,[blend])
	var last_grid_builds: int=next.light_cluster_builds
	for punch in [false,true]:
		driver.cx_lighting=PackedByteArray()
		var emitter:=register_order_probe(driver,world,texture,0.0,not punch,[1.0,1.0,1.0],punch)
		await settle(5)
		var unlit:=center_pixel()
		driver.cx_lighting=lamp.to_byte_array()
		await settle(5)
		var lit:=center_pixel()
		check(unlit.r>0.3 and lit.is_equal_approx(unlit),"Additive and punch-through retain their own color "+str([punch,unlit,lit]))
		erase_order_probe(driver,[emitter])
	next=driver.renderer.call("dispatch",2,{})
	check(next.light_cluster_builds==last_grid_builds,"Unlit draw classes never dispatch the froxel builder")
	driver.cx_lighting=PackedByteArray()

func check_cx_order(driver: Driver,world: Node3D,wall: Node3D,texture: Texture2D) -> void:
	var camera:=driver.camera
	var original:=camera.global_transform
	wall.hide()
	var near:=register_order_probe(driver,world,texture,1.0,false,[1.0,0.0,0.0])
	var far:=register_order_probe(driver,world,texture,0.0,false,[0.0,0.0,1.0])
	await settle(6)
	var first: Dictionary=driver.renderer.call("dispatch",2,{})
	var color:=center_pixel()
	check(first.last_draws==1 and first.last_sorted_groups==1 and color.r>color.b+0.1,
		"One blended draw sorts across the two emitter records "+str(color))
	driver.set_process(false)
	near.get_parent().hide()
	driver.presentation.call("dispatch",11,{})
	driver.renderer.call("dispatch",1,{})
	await settle(4)
	var hidden: Dictionary=driver.renderer.call("dispatch",2,{})
	var visible_color:=center_pixel()
	check(hidden.uploads==first.uploads and hidden.index_upload_bytes>first.index_upload_bytes and visible_color.b>visible_color.r+0.2,
		"Paused visibility retains source identity and updates only the draw order")
	near.get_parent().show()
	driver.presentation.call("dispatch",11,{})
	driver.renderer.call("dispatch",1,{})
	camera.position=Vector3(0,0,-5)
	camera.look_at(Vector3.ZERO,Vector3.UP)
	await settle(4)
	var opposite:=center_pixel()
	check(opposite.b>opposite.r+0.1,"Frozen records sort against the current view eye "+str(opposite))
	erase_order_probe(driver,[near,far])
	camera.global_transform=original
	driver.set_process(true)
	await settle(4)

	var alternate_image:=Image.create(1,1,false,Image.FORMAT_RGBA8)
	alternate_image.fill(Color(0.4,0.4,0.4))
	var alternate:=ImageTexture.create_from_image(alternate_image)
	var emitters: Array=[]
	for index in 3:
		emitters.append(register_order_probe(driver,world,alternate if index==1 else texture,float(index),true,[0.1,0.1,0.1]))
	await settle(5)
	var combined: Dictionary=driver.renderer.call("dispatch",2,{})
	check(combined.last_draws==2 and combined.last_vertices==18 and combined.last_sorted_groups==0,
		"Nonadjacent additive emitters gather by texture without sorting")
	check(combined.get("last_submitted_vertices",-1)==12,
		"Three CX quads submit four vertices each across both draws")
	erase_order_probe(driver,emitters)
	await settle(4)

func run() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS,true)
	root.size=Vector2i(320,240)
	var cx_records:=OS.get_cmdline_user_args().has("--cx-records")
	var world:=LiveWorld.new()
	root.add_child(world)
	world.set_process(false)
	var camera:=Camera3D.new()
	world.add_child(camera)
	camera.position.z=5.0
	camera.current=true
	var wall:=MeshInstance3D.new()
	var quad:=QuadMesh.new()
	quad.size=Vector2(24,24)
	wall.mesh=quad
	var material:=StandardMaterial3D.new()
	material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color=Color.BLACK
	wall.material_override=material
	world.add_child(wall)
	var presentation: RefCounted=ClassDB.instantiate("NwnParticlePresentation")
	var renderer: RefCounted=ClassDB.instantiate("NwnParticleStreamRender")
	check(not renderer.call("dispatch",0,{"presentation":presentation,"native_surface_output":true,"cx_records":cx_records}).has("error"),"Native particle renderer opens")
	if cx_records:
		var fallback: Dictionary=presentation.call("dispatch",0,{"id":-1,"fallback":func(_delta):pass})
		check(fallback.has("error"),"CX mode rejects individual emitters")
	var effect:=ParticleEffect.new()
	effect.configure(renderer)
	Stack.install(camera,effect)
	var driver:=Driver.new()
	driver.presentation=presentation
	driver.renderer=renderer
	driver.camera=camera
	world.add_child(driver)
	var image:=Image.create(1,1,false,Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture:=ImageTexture.create_from_image(image)
	for additive in [false,true]:
		var emitter:=particle(world,texture,additive)
		emitter.get_parent().position.x=0
		check(not presentation.call("dispatch",0,{"id":emitter.get_instance_id(),"owner":emitter.native_owner,"providers":emitter.providers,"source_flags":0,"culling":true,"texture":texture,"additive":additive,"two_sided":true}).has("error"),"Emitter registers")
		for mode in [Viewport.MSAA_DISABLED,Viewport.MSAA_4X]:
			root.msaa_3d=mode
			for projection in [Camera3D.PROJECTION_ORTHOGONAL,Camera3D.PROJECTION_PERSPECTIVE]:
				camera.projection=projection
				wall.position.z=-0.05
				effect.soft_depth_enabled=false
				await settle(5)
				var hard:=center_pixel()
				effect.soft_depth_enabled=true
				await settle(5)
				var soft:=center_pixel()
				var context:=str([additive,mode,projection])
				check(hard.r>0.3,"Control particle draws "+context)
				if additive and not cx_records: check(absf(hard.r-soft.r)<0.01,"Additive blend is preserved "+context)
				else: check(soft.r<hard.r*0.7 and soft.r>0.01,"A nearby surface softens the alpha edge "+str([context,hard,soft]))
				wall.position.z=-0.6
				await settle(4)
				check(absf(hard.r-center_pixel().r)<0.01,"Full opacity returns away from the wall "+context)
				wall.position.z=0.2
				await settle(4)
				check(center_pixel().r<0.01,"Opaque geometry still occludes the particle "+context)
		var before: Dictionary=presentation.call("dispatch",10,{"id":emitter.get_instance_id()})
		var packet: Dictionary=presentation.call("dispatch",2,{})
		check(packet.cx_records==cx_records and packet.buffer.size()==(112 if cx_records else 144),"One record carries the particle")
		camera.position.x=200
		await settle(4)
		var away: Dictionary=presentation.call("dispatch",10,{"id":emitter.get_instance_id()})
		check(driver.last.get("early_culled")==1 and away.culled and away.frames==before.frames and away.active==before.active,"Early rejection preserves the frozen emitter state")
		check(before.vertices==6 and away.vertices==0,"Culled emitters report zero published vertices while retaining their live state")
		camera.position.x=0
		wall.position.z=-0.6
		await settle(4)
		var returned: Dictionary=presentation.call("dispatch",10,{"id":emitter.get_instance_id()})
		check(not returned.culled and returned.frames>away.frames and center_pixel().r>0.3,"An emitter updates and draws again after reentering view")
		presentation.call("dispatch",3,{"id":emitter.get_instance_id()})
		emitter.retire()
		emitter.get_parent().free()
		await settle(4)
	if cx_records:
		wall.position.z=-2.0
		var low_image:=Image.create(1,1,false,Image.FORMAT_RGBA8)
		low_image.fill(Color(1,1,1,0.1))
		var low_texture:=ImageTexture.create_from_image(low_image)
		var emitters: Array[Node3D]=[]
		for alpha in [false,true]:
			for index in 2:
				var sprite_texture:=texture if index==0 or not alpha else low_texture
				var emitter:=particle(world,sprite_texture,false)
				emitter.get_parent().position=Vector3(-1.5 if index==0 else 1.5,0,0.3 if alpha else 0.0)
				check(not presentation.call("dispatch",0,{"id":emitter.get_instance_id(),"owner":emitter.native_owner,"providers":emitter.providers,"source_flags":0,"texture":sprite_texture,"additive":not alpha,"punch_through":alpha,"two_sided":true}).has("error"),"Separate quad draw registers")
				emitters.append(emitter)
		await settle(10)
		var output:=root.get_texture().get_image()
		var left:=camera.unproject_position(Vector3(-1.5,0,0))
		var right:=camera.unproject_position(Vector3(1.5,0,0))
		var cut:=output.get_pixel(roundi(left.x),roundi(left.y))
		var open:=output.get_pixel(roundi(right.x),roundi(right.y))
		check(cut.r>0.3 and absf(cut.r-open.r)<0.03,"Punch writes depth and discarded fragments leave the back layer "+str([cut,open]))
		for emitter in emitters:
			presentation.call("dispatch",3,{"id":emitter.get_instance_id()})
			emitter.retire()
			emitter.get_parent().free()
		await settle(4)
		await check_cx_view_culling(driver,world,texture)
		await check_cx_order(driver,world,wall,texture)
		await check_cx_lighting(driver,world,wall,texture)
		await check_cx_fog(driver,world,wall,texture)
	var state: Dictionary=renderer.call("dispatch",2,{})
	check(driver.failure.is_empty() and state.error==0 and effect.snapshot().failure.is_empty(),"No GPU errors "+str([driver.failure,state.failure,effect.snapshot().failure]))
	driver.set_process(false)
	Stack.remove(camera,effect)
	effect.close()
	presentation.call("dispatch",5,{})
	world.close()
	world.free()
	await settle(4)
	if cx_records: await check_world_route(texture)
	for failure in failures: push_error(failure)
	if failures.is_empty(): print("Native particle soft depth PASS")
	quit(0 if failures.is_empty() else 1)
