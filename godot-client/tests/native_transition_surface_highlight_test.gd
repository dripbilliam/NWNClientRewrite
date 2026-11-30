extends SceneTree

const Targets=preload("res://systems/native_render/transition_targets.gd")
const Hover=preload("res://systems/native_render/world_hover_presentation.gd")
const LiveWorld=preload("res://systems/native_render/live_world.gd")
const EntityRegistry=preload("res://systems/entity_registry.gd")

class Registry extends Node:
	var native_owners: Dictionary={}
	var entities: Dictionary={}

	func register_native(id: int,data: Dictionary,owner: Node3D) -> void:
		native_owners[id]=owner
		entities[id]=data

	func forget_entity(id: int) -> void:
		native_owners.erase(id)
		entities.erase(id)

class World extends Node3D:
	var closed:=false
	var retiring:=false
	var desired: Dictionary={}
	var installed: Dictionary={}
	var instances: Dictionary={}
	var controlled_id:=30
	var area_id:=100

class Door extends Node3D:
	var retired:=false
	var object_id:=99
	var received_state:=1
	var begins:=0
	var ends:=0

	func begin_transition_hover() -> bool:
		begins+=1
		return true

	func end_transition_hover() -> bool:
		ends+=1
		return true

var checks:=0
var failures: PackedStringArray
var graphics: Dictionary={}

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool,message: String) -> void:
	checks+=1
	if not condition:
		failures.append(message)
		printerr("FAIL ",message)

func portal(id: int,height: Variant) -> Dictionary:
	return {"id":id,"areaId":100,"objectType":7,"replicated":{
		"hasTransition":true,"isTrap":false,"name":{"text":"Fixture passage"},
		"vertices":[[5,1,2],[9,1,2],[9,3,3],[7,3,3],[7,5,4],[5,5,4]],"field40c":height}}

func run() -> void:
	if "--pixels" in OS.get_cmdline_user_args():
		await run_pixels()
		return
	var world:=World.new()
	root.add_child(world)
	var registry:=Registry.new()
	world.add_child(registry)
	var surfaces:=Targets.new()
	world.add_child(surfaces)
	surfaces.configure(registry,world.area_id)
	var hover:=Hover.new()
	world.add_child(hover)
	hover.configure(world,registry)

	var input:=portal(12,0.5)
	var authority:=input.duplicate(true)
	check(surfaces.receive([input]) and registry.native_owners.has(12),"An authored doorless transition registers as a selectable trigger")
	var target: Targets.Target=surfaces.instances[12]
	check(target.highlight==null and target.meshes.size()==1 and target.meshes[0].has_meta("native_pick_shape"),"A stationary transition publishes its original pick shape and no visible highlight")
	var destination: Array=registry.entities[12].destination.duplicate()

	hover.select({"id":12},false)
	var visible_surface:=target.highlight
	check(is_instance_valid(visible_surface) and visible_surface.visible,"The resolved world pointer hit shows the trigger volume")
	if not is_instance_valid(visible_surface):
		finish()
		return
	var material: ShaderMaterial=visible_surface.material_override
	check(visible_surface.position.is_equal_approx(Vector3(7,3.05,-3)) and visible_surface.mesh.size.is_equal_approx(Vector3(4,3,4)),"The projection volume follows the authored slope, basis and received height")
	check(int(material.get_shader_parameter("vertex_count"))==6 and is_equal_approx(float(material.get_shader_parameter("half_height")),0.5),"The shader receives the full concave polygon and stock half-height")
	hover.select({"id":12},false)
	check(target.highlight==visible_surface and target.meshes.size()==1 and registry.entities[12].destination==destination and input==authority,"Repeated hover reuses the visual and preserves pickup and travel records")
	registry.entities[12].eligible=false
	hover.select({"id":12},false)
	check(not visible_surface.visible,"An old hit cannot keep a now-ineligible trigger highlighted")
	registry.entities[12].eligible=true
	hover.select({"id":12},false)
	hover.select({"id":12},true)
	check(not visible_surface.visible,"Blocked input clears the current surface")
	hover.select({"id":12},false)
	hover.select({},false)
	check(not visible_surface.visible,"Leaving the trigger clears the current surface")

	var door:=Door.new()
	world.add_child(door)
	world.desired[30]={"object":{"objectType":5,"areaId":100}}
	world.desired[99]={"object":{"objectType":10,"replicated":{"hasTransition":true}},"key":"received-door"}
	world.installed[99]="received-door"
	world.instances[99]=door
	registry.native_owners[99]=door
	hover.select({"id":12},false)
	var door_hit:=hover.select({"id":99},false)
	check(not visible_surface.visible and door.begins==1 and door_hit.get("suppress_hover",false),"The existing door branch still starts its usual presentation")
	hover.select({"id":12},false)
	check(visible_surface.visible and door.ends==1,"Moving onto the floor transition retires the old door presentation")

	var replacement:=portal(12,-0.75)
	surfaces.receive([replacement],[],true)
	check(not visible_surface.visible and target.is_queued_for_deletion(),"A same-ID replacement retires the previous physical highlight immediately")
	hover.select({"id":12},false)
	var new_target: Targets.Target=surfaces.instances[12]
	check(new_target.highlight!=null and new_target.highlight.visible and new_target.highlight!=visible_surface and is_equal_approx(new_target.highlight_half_height,0.75),"The replacement uses its own received volume")
	surfaces.receive([],[12],true)
	hover.select({"id":12},false)
	check(not new_target.highlight.visible and not registry.native_owners.has(12),"Removal hides the expired owner and prevents a stale pointer hit from reactivating it")

	var missing:=portal(13,null)
	surfaces.receive([missing],[],true)
	hover.select({"id":13},false)
	check(registry.native_owners.has(13) and surfaces.instances[13].highlight==null,"Without an authored height the trigger remains selectable and no highlight volume is invented")
	var disabled:=portal(15,0.5)
	disabled.replicated.interactionFlags=[false]
	surfaces.receive([disabled],[],true)
	hover.select({"id":15},false)
	check(registry.native_owners.has(15) and surfaces.instances[15].highlight==null,"A later received transition flag suppresses presentation without modifying the picker")
	var normal:=portal(14,0.5)
	normal.replicated.interactionFlags=[true]
	surfaces.receive([normal],[],true)
	hover.select({"id":14},false)
	var final_target: Targets.Target=surfaces.instances[14]
	world.retiring=true
	hover.select({"id":14},false)
	check(final_target.highlight!=null and not final_target.highlight.visible,"An area retirement clears a previously hovered transition")
	world.retiring=false
	hover.select({"id":14},false)
	surfaces.close()
	check(not final_target.highlight.visible and not registry.native_owners.has(14),"Closing the area immediately retires its presentation and picker")
	await ordinary_player_projection()
	finish()

func ordinary_player_projection() -> void:
	var world := LiveWorld.new()
	world.set_process(false)
	world.area_id = 100
	world.generation = 42
	root.add_child(world)
	var registry := EntityRegistry.new()
	world.add_child(registry)
	var targets := Targets.new()
	world.add_child(targets)
	targets.configure(registry,world.area_id)
	var hover := Hover.new()
	world.add_child(hover)
	hover.configure(world,registry)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 8.0
	camera.position = Vector3(7,10,-3)
	camera.look_at(Vector3(7,0,-3),Vector3.FORWARD)
	camera.make_current()
	var screen := camera.unproject_position(Vector3(6,0,-2))
	var preference := Color(0.7,0.2,0.5)
	registry.set_hilite_color("trigger",preference)
	var row := portal(21,0.5)
	row.replicated.hasTransition = 0
	row.replicated.isTrap = 0
	check(not targets.receive([row]) and not registry.native_owners.has(21) and not targets.instances.has(21),
		"A received ordinary trigger does not enroll in the player world or selection registry")
	await physics_frame
	var ordinary_hit := registry.pick(camera,screen)
	registry.mark([21],21,true)
	hover.select({"id":21},false)
	check(ordinary_hit.is_empty() and registry.marked.is_empty() and hover.surface_hover == null,
		"A player ray, Tab and a stale hit id cannot reveal the ordinary trigger")
	var transition := row.duplicate(true)
	transition.replicated.interactionFlags = [1]
	transition.replicated.hasTransition = 1
	check(targets.receive([transition],[],true) and registry.native_owners.has(21),
		"The decoded transition flag permits the same id through normal world admission")
	await physics_frame
	var hit := registry.pick(camera,screen)
	check(hit.get("id",-1) == 21,"The actual player picker resolves the admitted transition polygon")
	hover.select(hit,false)
	var target: Targets.Target = targets.instances[21]
	var material: ShaderMaterial = target.highlight.material_override if target.highlight != null else null
	check(material != null and material.get_shader_parameter("volume_color") == null and material.shader.code.contains("volume_color = vec4(0.0, 0.0, 1.0, 0.25)"),
		"The transition material uses its fixed stock blue even with a different ordinary Trigger palette value")
	registry.set_hilite_color("trigger",Color.GREEN)
	check(is_instance_valid(target.highlight) and target.highlight.material_override == material and registry.hilite_palette.trigger == Color.GREEN,
		"Changing the ordinary Trigger palette leaves the active transition material intact")
	var ordinary := transition.duplicate(true)
	ordinary.replicated.interactionFlags = [0]
	ordinary.replicated.hasTransition = 0
	check(targets.receive([ordinary],[],true) and not registry.native_owners.has(21) and target.is_queued_for_deletion() and is_instance_valid(target.highlight) and not target.highlight.visible,
		"The received transition-to-ordinary replacement retires the old blue surface")
	hover.select(hit,false)
	await physics_frame
	check(registry.pick(camera,screen).is_empty() and hover.surface_hover == null and not targets.instances.has(21),
		"The removed transition cannot be rediscovered or reactivated through its prior player hit")
	world.free()

func add_grey_mesh(parent: Node3D,mesh: PrimitiveMesh,position: Vector3) -> void:
	var surface:=MeshInstance3D.new()
	var grey:=StandardMaterial3D.new()
	grey.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	grey.albedo_color=Color(0.45,0.45,0.45)
	surface.mesh=mesh
	surface.material_override=grey
	surface.position=position
	parent.add_child(surface)

func rendered_image(viewport: SubViewport) -> Image:
	for frame in 4:
		await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()

func same_pixel(a: Color,b: Color) -> bool:
	return absf(a.r-b.r)<0.015 and absf(a.g-b.g)<0.015 and absf(a.b-b.b)<0.015

func channels(color: Color) -> Array:
	return [color.r,color.g,color.b]

func report_path() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):
			return arg.trim_prefix("--report=")
	return ""

func run_pixels() -> void:
	graphics={"method":RenderingServer.get_current_rendering_method(),
		"driver":RenderingServer.get_current_rendering_driver_name(),
		"secondary":root.current_screen!=DisplayServer.get_primary_screen(),
		"noFocus":root.get_flag(Window.FLAG_NO_FOCUS) and not root.has_focus(),
		"serverConnections":0}
	check(graphics.driver=="vulkan" and graphics.method=="forward_plus","The fixture uses the production Vulkan renderer")
	check(graphics.secondary and graphics.noFocus,"The owned test window stays on a no-focus secondary display")
	if not failures.is_empty():
		finish()
		return

	var viewport:=SubViewport.new()
	viewport.size=Vector2i(360,360)
	viewport.own_world_3d=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var world:=World.new()
	viewport.add_child(world)
	var registry:=Registry.new()
	world.add_child(registry)
	var surfaces:=Targets.new()
	world.add_child(surfaces)
	surfaces.configure(registry,world.area_id)
	var hover:=Hover.new()
	world.add_child(hover)
	hover.configure(world,registry)
	var camera:=Camera3D.new()
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=8.0
	world.add_child(camera)
	camera.position=Vector3(7,8,-3)
	camera.look_at(Vector3(7,0,-3),Vector3.FORWARD)
	camera.make_current()
	var floor_mesh:=PlaneMesh.new()
	floor_mesh.size=Vector2(9,9)
	add_grey_mesh(world,floor_mesh,Vector3(7,0,-3))
	var obstruction:=BoxMesh.new()
	obstruction.size=Vector3(0.8,0.3,0.8)
	add_grey_mesh(world,obstruction,Vector3(6,1.2,-2))
	var input:=portal(12,0.5)
	for point in input.replicated.vertices:
		point[2]=0.0
	surfaces.receive([input])

	var pixels:={
		"inside":Vector2i(camera.unproject_position(Vector3(6,0,-4))),
		"notch":Vector2i(camera.unproject_position(Vector3(8,0,-4))),
		"outside":Vector2i(camera.unproject_position(Vector3(9.7,0,-2))),
		"above":Vector2i(camera.unproject_position(Vector3(6,1.35,-2))),
	}
	var before:=await rendered_image(viewport)
	hover.select({"id":12},false)
	var active:=await rendered_image(viewport)
	hover.select({},false)
	var after:=await rendered_image(viewport)
	check(not before.is_empty() and not active.is_empty() and not after.is_empty(),"The three GPU frames were read back")
	if not failures.is_empty():
		finish()
		return
	var samples: Dictionary={}
	for name in pixels:
		var point: Vector2i=pixels[name]
		var baseline:=before.get_pixelv(point)
		var selected:=active.get_pixelv(point)
		var cleared:=after.get_pixelv(point)
		samples[name]={"before":channels(baseline),"active":channels(selected),"after":channels(cleared)}
		check(baseline.r>0.2 and absf(baseline.r-baseline.b)<0.015,"The control has a neutral visible surface for "+name)
		if name=="inside":
			check(selected.b>baseline.b+0.05 and selected.r<baseline.r-0.02,"The authored interior renders a translucent blue tint")
		else:
			check(same_pixel(baseline,selected),"The highlight leaves "+name+" unchanged")
		check(same_pixel(baseline,cleared),"Leaving the trigger restores "+name)
	graphics.samples=samples
	var output:=report_path()
	if not output.is_empty():
		var directory:=output.get_base_dir()
		before.save_png(directory.path_join("before.png"))
		active.save_png(directory.path_join("active.png"))
		after.save_png(directory.path_join("after.png"))
	finish()

func finish() -> void:
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"graphics":graphics}
	var output:=report_path()
	if not output.is_empty():
		var file:=FileAccess.open(output,FileAccess.WRITE)
		file.store_string(JSON.stringify(result,"  "))
		file.close()
	print(JSON.stringify(result))
	quit(0 if failures.is_empty() else 1)
