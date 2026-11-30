extends SceneTree

const Trap = preload("res://systems/native_render/trap_presentation.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Transition = preload("res://systems/native_render/transition_targets.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Assets = preload("res://systems/native_data/asset_service.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")
const Door = preload("res://systems/native_render/door_instance.gd")
const Template = preload("res://systems/native_render/model_template.gd")
const References = preload("res://systems/native_render/reference_assets.gd")
const Surface = preload("res://systems/native_data/transition_surface.gd")

class World extends Node3D:
	signal instance_ready(id: int, object: Dictionary, instance)
	signal instance_removed(id: int)
	var area_id := 6
	var generation := 8
	var closed := false
	var retiring := false
	var instances: Dictionary = {}

var checks := 0
var failures: Array[String] = []
var images: Array[String] = []
var facts: Dictionary = {}
var complete: Dictionary = {}
var service: Node
var viewport: SubViewport
var camera: Camera3D
var report := ""

func _initialize() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS,true)
	root.mode = Window.MODE_MINIMIZED
	call_deferred("run")

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition: failures.append(label)

func asset(name: String, type: int, mode: String) -> Dictionary:
	var id: int = service.request(name,type,mode,{"relevant_tracks":true})
	var until := Time.get_ticks_msec() + 6000
	while id >= 0 and not complete.has(id) and Time.get_ticks_msec() < until:
		await process_frame
	return complete.get(id,{"error":"Model or table did not finish: " + name})

func row(id: int, kind: int, hostile: bool, x: float, revision: int = 1) -> Dictionary:
	var vertices := [[x-.78,-.8,0],[x+.78,-.8,0],[x+.78,.8,0],[x-.78,.8,0]]
	return {"id":id,"objectType":kind,"areaId":6,"nativeLifetime":id+10,"replicated":{
		"trapPresentation":{"revealed":true,"hostile":hostile,"revision":revision},"vertices":vertices,"field40c":1.0}}

func stamp(world: Node3D, row_value: Dictionary, model: Node3D) -> void:
	var id := int(row_value.id)
	model.set_meta("native_selection_scope",[world.get_instance_id(),world.generation,world.area_id,id,Lifetime.token(row_value)])
	world.instances[id] = model

func capture(label: String) -> Image:
	for frame in range(3): await process_frame
	RenderingServer.force_draw(false,0.0)
	var image := viewport.get_texture().get_image()
	var file := report.trim_suffix(".json") + "-" + label + ".png"
	check(not image.is_empty() and image.save_png(file) == OK,"Rendered " + label)
	images.append(file)
	return image

func floor_color(image: Image, x: float) -> Color:
	var pixel := Vector2i(camera.unproject_position(Vector3(x,0,0)))
	return image.get_pixelv(pixel)

func object_color_pixels(before: Image, after: Image, x: float, channel: int) -> int:
	var anchor := Vector2i(camera.unproject_position(Vector3(x,0.6,0)))
	var changed := 0
	for col in range(anchor.x-47,anchor.x+47):
		for line in range(anchor.y-67,anchor.y+53):
			var prior := before.get_pixel(col,line)
			var next := after.get_pixel(col,line)
			var gain: float = next[channel] - prior[channel]
			if gain > 0.045 and gain > next[(channel+1)%3] - prior[(channel+1)%3] + 0.03 and gain > next[(channel+2)%3] - prior[(channel+2)%3] + 0.03:
				changed += 1
	return changed

func verify_authority(authority: Dictionary, label: String, world, physical: Node3D, x: float, baseline: Image) -> void:
	var received: Dictionary = authority.reveal.row
	world.area_id = int(received.areaId)
	world.generation = int(authority.reveal.scope.areaGeneration)
	var actual_owner := Trap.new()
	world.add_child(actual_owner)
	actual_owner.configure(world,{})
	if is_instance_valid(physical):
		stamp(world,received,physical)
	else:
		var bound: AABB = Surface.prepare(received).bounds
		var center := bound.get_center()
		actual_owner.position = Vector3(x,center.y,0) - center
	actual_owner.receive([received])
	var changed := await capture(label)
	var channel := 0 if received.replicated.trapPresentation.hostile else 1
	var match_count := object_color_pixels(baseline,changed,x,channel)
	facts[label] = {"flags":authority.reveal.flags,"matched_pixels":match_count,"id":received.id,"scope":authority.reveal.scope}
	check(not changed.is_empty() and match_count > 20,"Authentic original server " + label + " applies the selected color to pixels")
	actual_owner.retire()
	actual_owner.queue_free()

func run() -> void:
	var install := ""
	var authority_path := ""
	var hostile_floor_path := ""
	var friendly_floor_path := ""
	var chest_path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): report = arg.trim_prefix("--report=")
		if arg.begins_with("--install="): install = arg.trim_prefix("--install=")
		if arg.begins_with("--authority="): authority_path = arg.trim_prefix("--authority=")
		if arg.begins_with("--hostile-floor="): hostile_floor_path = arg.trim_prefix("--hostile-floor=")
		if arg.begins_with("--friendly-floor="): friendly_floor_path = arg.trim_prefix("--friendly-floor=")
		if arg.begins_with("--chest-authority="): chest_path = arg.trim_prefix("--chest-authority=")
	if report.is_empty() or FileAccess.file_exists(report): quit(2); return
	for frame in range(4):
		root.mode = Window.MODE_MINIMIZED
		await process_frame
	facts.rendering_method = RenderingServer.get_current_rendering_method()
	facts.device = RenderingServer.get_video_adapter_name()
	facts.driver = RenderingServer.get_current_rendering_driver_name()
	facts.minimized = root.mode == Window.MODE_MINIMIZED
	facts.unfocused = not root.has_focus()
	check(facts.rendering_method == "forward_plus" and facts.driver == "vulkan" and RenderingServer.get_rendering_device() != null,"Standard active Vulkan viewport")
	check(facts.minimized and facts.unfocused and root.get_flag(Window.FLAG_NO_FOCUS),"Off-screen fixture owns no desktop focus")
	var catalog := Catalog.new()
	check(catalog.mount_install(install),"Installed stock models mount read-only")
	if not failures.is_empty(): finish(); return
	service = Assets.new()
	root.add_child(service)
	service.maximum_workers = 1
	service.cache_directory = report.get_base_dir().path_join("asset-cache")
	service.configure(catalog)
	service.completed.connect(func(id,bundle): complete[id] = bundle)
	var table := await asset("genericdoors",2017,"2da")
	var authority: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(authority_path)) if not authority_path.is_empty() else {}
	var original_row: Dictionary = authority.get("reveal", {}).get("row", {})
	var door_name := ""
	var door_rows: Array = table.get("value",{}).get("orderedRows",[])
	var generic := int(original_row.get("replicated", {}).get("genericType", -1))
	if not authority_path.is_empty():
		check(authority.get("success",false) and int(original_row.get("objectType",0)) == 10 and generic >= 0 and generic < door_rows.size(),"Authority file contains an admitted original door row and model identity")
		if not failures.is_empty(): finish(); return
		door_rows = [door_rows[generic]]
	for entry in door_rows:
		var resref := str(entry.get("ModelName",entry.get("Model",""))).to_lower()
		if catalog.has_resource(resref,2002):
			door_name = resref
			break
	var placeable_name := "plc_chestb"
	var chest_authority: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(chest_path)) if not chest_path.is_empty() else {}
	if not chest_authority.is_empty():
		var placeable_table := await asset("placeables",2017,"2da")
		var placeable_rows: Array = placeable_table.get("value",{}).get("orderedRows",[])
		var appearance := int(chest_authority.reveal.row.replicated.appearance)
		check(appearance >= 0 and appearance < placeable_rows.size(),"Original chest appearance row is available")
		if not failures.is_empty(): finish(); return
		placeable_name = str(placeable_rows[appearance].get("ModelName", "")).to_lower()
	facts.models = [door_name,placeable_name]
	var door_bundle := await asset(door_name,2002,"actor-model")
	var placeable_bundle := await asset(placeable_name,2002,"actor-model")
	facts.asset_errors = [door_bundle.get("error", ""),placeable_bundle.get("error", "")]
	check(facts.asset_errors == ["",""],"Production asset workers prepare actual stock door and chest")
	if not failures.is_empty(): finish(); return
	viewport = SubViewport.new()
	viewport.size = Vector2i(640,352)
	viewport.world_3d = World3D.new()
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var world := World.new()
	viewport.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.15,0.15,0.15)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	world.add_child(env)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.size = 15.5
	camera.position = Vector3(0,9,8)
	world.add_child(camera)
	camera.look_at(Vector3.ZERO)
	camera.current = true
	var plane := MeshInstance3D.new()
	plane.mesh = PlaneMesh.new()
	plane.mesh.size = Vector2(19,12)
	plane.material_override = StandardMaterial3D.new()
	plane.material_override.albedo_color = Color(0.35,0.35,0.35)
	plane.material_override.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	world.add_child(plane)
	var pool := Pool.new()
	var references := References.new()
	world.add_child(references)
	references.configure(catalog,pool,report.get_base_dir().path_join("reference-cache"))
	world.set_meta("native_reference_hub",references)
	var door := Door.new()
	world.add_child(door)
	door.position = Vector3(2.85,0,0)
	check(door.install_door(door_bundle,pool,30,{"animation":22}),"Actual animated door uses the production actor endpoint")
	var template := Template.new()
	check(template.build(placeable_bundle,pool),"Actual stock placeable uses the ordinary placement template")
	if not failures.is_empty(): finish(); return
	door.rigs.set_process(false)
	var chest := template.create()
	world.add_child(chest)
	chest.position = Vector3(5.5,0,0)
	var reference_deadline := Time.get_ticks_msec() + 6000
	while not references.ready() and Time.get_ticks_msec() < reference_deadline: await process_frame
	check(references.ready() and references.stats.failed == 0,"Physical attachments use the actual world reference hub")
	var owner := Trap.new()
	world.add_child(owner)
	owner.configure(world,{})
	var friendly := row(10,7,false,-5.6)
	var hostile := row(11,7,true,-2.8)
	var door_row := row(30,10,true,2.85)
	var chest_row := row(40,9,false,5.5)
	stamp(world,door_row,door)
	stamp(world,chest_row,chest)
	var transition := Transition.Target.new()
	world.add_child(transition)
	transition.configure_highlight(PackedVector3Array([Vector3(-.78,.05,-.8),Vector3(.78,.05,-.8),Vector3(.78,.05,.8),Vector3(-.78,.05,.8)]),AABB(Vector3(-.78,.05,-.8),Vector3(1.56,0,1.6)),1.0)
	transition.set_hovered(true)
	var before := await capture("concealed")
	if before.is_empty(): finish(); return
	owner.receive([friendly,hostile,door_row,chest_row])
	var revealed := await capture("revealed")
	if revealed.is_empty(): finish(); return
	var green := floor_color(revealed,-5.6)
	var red := floor_color(revealed,-2.8)
	var blue := floor_color(revealed,0.0)
	facts.floor_samples = [str(green),str(red),str(blue)]
	check(green.g > green.r + 0.065 and green.g > green.b + 0.065,"Friendly trap changes floor pixels toward green")
	check(red.r > red.g + 0.065 and red.r > red.b + 0.065,"Hostile trap changes floor pixels toward red")
	check(blue.b > blue.r + 0.065 and blue.b > blue.g + 0.065 and blue == floor_color(before,0.0),"Transition retains exact blue pixels while red and green are present")
	facts.object_color_pixels = [object_color_pixels(before,revealed,2.85,0),object_color_pixels(before,revealed,5.5,1)]
	check(facts.object_color_pixels[0] > 20,"Hostile color reaches real door pixels")
	check(facts.object_color_pixels[1] > 20,"Friendly color reaches real placeable pixels")
	owner.set_color("hostile",Color.BLUE)
	owner.set_color("friendly",Color.MAGENTA)
	owner.receive([friendly,hostile,door_row,chest_row])
	check((await capture("edited-no-repaint")).get_data() == revealed.get_data(),"Preference edits preserve the exact existing floor and object pixels")
	owner.receive([], [10,11,30,40], true)
	check((await capture("cleared")).get_data() == before.get_data(),"Area removals restore exact pre-reveal pixels")
	owner.retire()
	if not original_row.is_empty():
		await verify_authority(authority,"original-server-door",world,door,2.85,before)
	if not chest_authority.is_empty():
		await verify_authority(chest_authority,"original-server-chest",world,chest,5.5,before)
	for source in [[hostile_floor_path,true,"original-server-hostile-floor"],[friendly_floor_path,false,"original-server-friendly-floor"]]:
		if str(source[0]).is_empty(): continue
		var floor_authority: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(source[0]))
		var same_kind: bool = int(floor_authority.get("reveal",{}).get("row",{}).get("objectType",0)) == 7
		var same_polarity: bool = same_kind and floor_authority.reveal.row.replicated.trapPresentation.hostile == source[1]
		check(floor_authority.get("success",false) and same_polarity,"Server floor receipt records the expected polarity")
		if same_polarity: await verify_authority(floor_authority,source[2],world,null,-5.6,before)
	viewport.free()
	pool.clear()
	finish()

func finish() -> void:
	if is_instance_valid(service): service.close(); service.free()
	var output := FileAccess.open(report,FileAccess.WRITE)
	output.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"facts":facts,"images":images,"engine":Engine.get_version_info()}))
	output.close()
	quit(0 if failures.is_empty() else 1)
