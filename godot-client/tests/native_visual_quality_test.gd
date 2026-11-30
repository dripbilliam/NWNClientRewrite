extends SceneTree

const World = preload("res://systems/native_render/live_world.gd")
const Effects = preload("res://systems/native_render/effect_world.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const References = preload("res://systems/native_render/reference_assets.gd")

const FIREBALL := 22
const HIGH := "vff_explfire"
const LOW := "vff_explfire_l"
var checks := 0
var failures: Array[String] = []

func _initialize() -> void: call_deferred("run")

func check(result: bool, label: String) -> void:
	checks += 1
	if not result: failures.append(label)

func has_installed_model(owner: Effects, effect_id: int, name: String) -> bool:
	for entry in owner.models.values():
		if int(entry.effect) == effect_id and entry.model.installed and entry.model.bundle_data.get("resource_name", "") == name:
			return true
	return false

func draw_effect(owner: Effects, effect_id: int) -> int:
	for entry in owner.models.values():
		entry.model.visible = int(entry.effect) == effect_id
	var maximum := 0
	for frame_index in 8:
		await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		var background := image.get_pixel(0,0)
		var painted := 0
		for y in range(1,image.get_height()-1,2):
			for x in range(1,image.get_width()-1,2):
				if absf(image.get_pixel(x,y).get_luminance()-background.get_luminance()) > 0.02:
					painted += 1
		maximum = maxi(maximum,painted)
	return maximum

func run() -> void:
	var args: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		var parts := arg.trim_prefix("--").split("=",true,1)
		if parts.size() == 2: args[parts[0]] = parts[1]
	if not args.has("report") or FileAccess.file_exists(args.report): quit(2); return
	var catalog := Catalog.new()
	var mounted: bool = catalog.mount_install(args.get("install",""))
	check(mounted,"Installed resources mount read-only")
	if not mounted: finish(args.report); return

	var world := World.new()
	world.catalog = catalog
	root.add_child(world)
	world.set_process(false)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 20.0
	camera.position = Vector3(0,6,12)
	camera.look_at(Vector3.ZERO)
	camera.make_current()
	world.references = References.new()
	world.add_child(world.references)
	world.references.configure(catalog,world.pool,"")
	world.set_meta("native_reference_hub",world.references)
	var owner := Effects.new()
	world.effects = owner
	world.add_child(owner)
	owner.configure(world)
	owner.set_process(false)
	var actor := Node3D.new()
	world.add_child(actor)
	var object := {"id":41,"objectType":5,"nativeLifetime":1,"appearance":{"appearance":6}}
	world.desired[41] = {"object":object,"key":"ready"}
	world.installed[41] = "ready"
	world.instances[41] = actor
	var deadline := Time.get_ticks_msec() + 7000
	while not owner.tables_ready() and Time.get_ticks_msec() < deadline: await process_frame
	check(owner.tables_ready(),"Gameplay effect owner loaded the original 2DA tables")
	if owner.tables_ready():
		var attached := {"visualId":FIREBALL,"sourceId":0x7f000000,"delivery":{"instant":0}}
		var area := {"visualId":FIREBALL,"position":[0,0,0]}
		var high_area := owner.create_area_visual(area)
		owner.reserve(41,1,attached,false)
		var high_actor := owner.next_effect
		owner.advance(0.0)
		var high_definition: Dictionary = owner.records.get(high_actor,{}).get("definition",{})
		check(high_definition.get("resources",{}).has(HIGH),"Stock On selects the original attached Fireball model")
		check(owner.records.get(high_area,{}).get("definition",{}).get("resources",{}).has(HIGH),"Stock On selects the original area Fireball model")
		owner.high_quality_visuals = false
		var low_area := owner.create_area_visual(area)
		owner.reserve(41,1,attached,false)
		var low_actor := owner.next_effect
		owner.advance(0.0)
		check(owner.records.get(high_actor,{}).get("definition",{}) == high_definition,
			"Changing quality preserves an existing effect's selected definition")
		check(owner.records.get(low_actor,{}).get("definition",{}).get("resources",{}).has(LOW),"Stock Off selects the installed attached Fireball alternate")
		check(owner.records.get(low_area,{}).get("definition",{}).get("resources",{}).has(LOW),"Stock Off selects the installed area Fireball alternate")
		deadline = Time.get_ticks_msec() + 7000
		var published: Array[bool] = [false,false,false,false]
		while published.has(false) and Time.get_ticks_msec() < deadline:
			owner.advance(0.0)
			published[0] = published[0] or has_installed_model(owner,high_area,HIGH)
			published[1] = published[1] or has_installed_model(owner,high_actor,HIGH)
			published[2] = published[2] or has_installed_model(owner,low_area,LOW)
			published[3] = published[3] or has_installed_model(owner,low_actor,LOW)
			await process_frame
		check(published == [true,true,true,true],"All four installed effect models publish through the gameplay owner: " + str(published))
		check(owner.bundles.has(HIGH) and owner.bundles.has(LOW),"Both authored variants resolve through the scene catalog")
		if DisplayServer.get_name() != "headless" and published == [true,true,true,true]:
			var high_pixels := await draw_effect(owner,high_area)
			var low_pixels := await draw_effect(owner,low_area)
			check(high_pixels > 0 and low_pixels > 0,"Both area variants draw in the same fixed camera: " + str([high_pixels,low_pixels]))
	owner.close()
	world.instances.clear()
	world.close()
	world.free()
	await process_frame
	finish(args.report)

func finish(report: String) -> void:
	var file := FileAccess.open(report,FileAccess.WRITE)
	file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures}))
	file.close()
	quit(0 if failures.is_empty() else 1)
