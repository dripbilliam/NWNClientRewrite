extends SceneTree

const Target = preload("res://systems/native_render/native_target_preview_shader.gd")
const Descriptor = preload("res://systems/native_data/spell_targeting_descriptor.gd")
const Palette = preload("res://systems/native_data/spell_targeting_palette.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Table = preload("res://systems/native_data/two_da.gd")
const Desktop = preload("res://systems/native_game_desktop.gd")
const Cursor = preload("res://systems/native_mouse_cursor.gd")
const Text = preload("res://systems/native_data/talk_text.gd")
const GameplayUi = preload("res://systems/native_gameplay_ui.gd")
const Registry = preload("res://systems/entity_registry.gd")
const COLORS := {
	"dangerous": "#ff321964",
	"harmful": "#2244ffff",
	"helpful": "#20ff327f",
	"other": "#ffd080ff",
}

var checks := 0
var failures: Array[String] = []
var results: Dictionary = {}
var viewport: SubViewport
var camera: Camera3D

class UiFixture extends Node:
	var desktop
	var key_bindings
	var text

class BridgeReceiver extends RefCounted:
	var header: Dictionary
	var updates := 0
	func set_world(_generation: int, _area: int, _actor: int, _rows: Variant, data: Dictionary) -> void:
		header = data
		updates += 1
	func update_world(_generation: int, _area: int, _actor: int, _rows: Array, _removed: Array, _data: Dictionary) -> void: pass
	func reset() -> void: pass
	func sync() -> void: pass
	func close() -> void: pass
	func close_modal_owner() -> void: pass

func _initialize() -> void:
	if DisplayServer.get_name() != "headless":
		root.set_flag(Window.FLAG_NO_FOCUS, true)
		root.mode = Window.MODE_MINIMIZED
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition: failures.append(message)

func appearance(flags: int, shape: int = 1, spell_range: float = 0.0) -> Dictionary:
	return {"shape": shape, "flags": flags, "sizeX": 2.0, "sizeY": 3.0, "range": spell_range}

func current() -> Dictionary:
	return Target.snapshot().state

func match_paint(before: Color, after: Color, expected: Vector4) -> bool:
	var ordinary := before.srgb_to_linear()
	var highlighted := after.srgb_to_linear()
	for channel in range(3):
		var predicted: float = lerpf(ordinary[channel], 1.0, expected[channel] * expected.w * 0.1)
		if absf(highlighted[channel] - predicted) > 0.018: return false
	return true

func sample(point: Vector3) -> Color:
	for _frame in range(3): await process_frame
	RenderingServer.force_draw(false, 0.0)
	var image := viewport.get_texture().get_image()
	return image.get_pixelv(Vector2i(camera.unproject_position(point)))

func check_inputs(catalog) -> void:
	var spells: Dictionary = Table.new().parse(catalog.get_resource("spells", 2017).get_string_from_utf8())
	var ranges: Dictionary = Table.new().parse(catalog.get_resource("ranges", 2017).get_string_from_utf8())
	check(not spells.is_empty() and not ranges.is_empty(), "Installed spell and range tables")
	if spells.is_empty() or ranges.is_empty(): return
	for row in [[0, 3, 5.0, "dangerous"], [11, 1, 6.67, "harmful"], [6, 4, 10.0, "helpful"]]:
		var value := Descriptor.for_spell(row[0], spells.orderedRows[row[0]], ranges)
		check(value.shape == 1 and absf(value.sizeX - row[2]) < 0.0001 and value.range == 40.0 and value.flags == row[1],
			"Real 2DA spell %s descriptor" % row[0])
		check(Palette.disposition(value.flags) == row[3], "Real spell %s palette" % row[0])
	check(Descriptor.range_for({"Range":"P"}, ranges) == 2.25 and Descriptor.range_for({"Range":"T"}, ranges) == 2.25,
		"Personal and touch target preview both use stock touch table slot")
	var override := Descriptor.for_spell(11, spells.orderedRows[11], ranges, {"flags":0, "shape":2, "sizeX":4.0}, 25)
	check(override.flags == 0 and override.shape == 2 and override.sizeX == 4.0 and override.range == 40.0 and override.featId == 25,
		"57/1 overrides geometry and disposition while retaining separately selected range")
	check(Palette.resolve({}, 7) == Vector4(1,0,0,1) and Palette.resolve({}, 5) == Vector4(0,0,1,1),
		"Damage branch has precedence over helpful flag")
	check(Palette.resolve({}, 6) == Vector4(0,1,0,1) and Palette.resolve({}, 2) == Vector4.ONE,
		"Allies-only damage flag does not qualify for the enemy damage branch")
	check(Palette.parse("#80a0Ff40").is_equal_approx(Vector4(128,160,255,64)/255.0), "RGBA preserves the stock alpha coefficient")
	check(Palette.parse("#20ff32").is_equal_approx(Vector4(32,255,50,255)/255.0), "RGB uses opaque library fallback")
	check(Palette.parse("bad") == Vector4(0,0,0,1), "Invalid inputs produce opaque black like stock reader")
	check(Palette.validate("#20ff32")=="#20ff32" and Palette.validate("#80a0Ff40")=="#80a0Ff40", "Editor accepts RGB and RGBA without changing input spelling")
	check(Palette.validate("#ffffffq0").is_empty() and Palette.validate("#fff").is_empty() and Palette.validate("ffffff").is_empty(), "Editor rejects malformed, shorthand, and unprefixed forms")
	Target.configure(true, COLORS)
	Target.begin(appearance(35, 2, 8.0))
	Target.set_hover(5, Vector3(12,0,0), Vector3.ZERO)
	check(current().shape == 0 and current().range == 8.0 and current().type == 5, "Ground-only flag suppresses shape and retains range over a creature")
	var paint: Vector4 = current().color
	var unchanged: int = Target.publications
	Target.set_hover(5, Vector3(12,0,0), Vector3.ZERO)
	check(unchanged == Target.publications, "Unchanged pick does not update the shader")
	Target.configure(false, {"dangerous":"#ff00ff80"})
	check(current().shape == 0 and current().range == 0.0 and current().type == 5 and not current().enabled,
		"Preference gate zeroes only shape and range")
	Target.configure(true, {"dangerous":"#ff00ff80"})
	Target.set_hover(2, Vector3(12,0,0), Vector3.ZERO)
	check(current().shape == 2 and current().range == 8.0 and current().color == paint,
		"Existing activation retains the palette while toggling shape and changing pointer")
	Target.clear_hover()
	check(not current().enabled and Target.active_preview.shape == 2, "Pointer loss clears graphics but retains spell selection")
	Target.set_hover(2, Vector3.ZERO, Vector3.ZERO)
	check(current().enabled and current().color == paint, "Returning to the world resumes the same activation and palette")
	Target.begin(appearance(3))
	Target.set_hover(2, Vector3.ZERO, Vector3.ZERO)
	check(current().color.is_equal_approx(Vector4(255,0,255,128)/255.0), "New activation reads edited RGBA")
	Target.set_hover(2, Vector3(INF,0,0), Vector3.ZERO)
	check(not current().enabled, "Non-finite target does not leave stale ground color")
	Target.reset()
	Target.set_hover(2, Vector3.ZERO, Vector3.ZERO)
	check(not current().enabled and Target.active_preview.is_empty(), "Cancel, cast or area teardown need a new activation")
	check_input_routes(spells, ranges)

func check_input_routes(spells: Dictionary, ranges: Dictionary) -> void:
	var ui := UiFixture.new()
	root.add_child(ui)
	var desktop := Desktop.new()
	desktop.set_process(false)
	ui.add_child(desktop)
	var cursor := Cursor.new()
	cursor.set_process(false)
	ui.add_child(cursor)
	ui.desktop = desktop
	ui.text = Text.new()
	ui.text.tables = {"spells":spells,"ranges":ranges}
	desktop.owner_ui = ui
	desktop.rules.text = ui.text
	desktop.spell_rules.rules = desktop.rules
	desktop.spell_rules.abilities = desktop.ability_rules
	desktop.target_prompt = Label.new()
	ui.add_child(desktop.target_prompt)
	desktop.actor_id = 5
	desktop.area_id = 8
	desktop.generation = 4
	desktop.objects = {
		5:{"objectType":5,"replicated":{"position":[1.0,2.0,3.0]},"playerState":{"playerFlags":1024}},
		9:{"objectType":7},
	}
	cursor.ui = ui
	cursor.focused = true
	for id in [1,3,29,31,95,97]: cursor.missing[id] = true
	var commands: Array[Dictionary] = []
	desktop.request.connect(func(message): commands.append(message))
	var ground := {"id":-1,"position":Vector3(10,2,-1)}
	Target.configure(true, COLORS)
	desktop.activate({"type":2,"intParam":0,"classIndex":0})
	check(Target.has_activation(desktop.get_instance_id()) and commands.is_empty(), "Real quickbar spell activation begins the renderer without sending")
	cursor.world_pointer(ground,false)
	var enabled_cursor := cursor.desired.duplicate()
	check(current().enabled and current().point==Vector3(10,1,2) and current().player==Vector3(1,2,3),
		"Existing pointer route publishes native XYZ and caster origin")
	cursor.target_presentation_origin = func(): return Vector3(5,7,-6)
	cursor.world_pointer(ground,false)
	check(current().player==Vector3(5,6,7), "Rendered caster origin is picked up without another ray")
	cursor.world_pointer({"id":9,"position":ground.position},false)
	check(not current().enabled and not cursor.desired.valid and commands.is_empty(), "Existing invalid target cursor suppresses preview without sending")
	cursor.world_pointer(ground,true)
	check(not current().enabled and Target.has_activation(desktop.get_instance_id()), "GUI temporarily clears hover without canceling activation")
	cursor.world_pointer(ground,false)
	check(current().enabled and cursor.desired==enabled_cursor, "Returning to the world resumes preview and original cursor")
	Target.configure(false, COLORS)
	cursor.world_pointer(ground,false)
	check(not current().enabled and cursor.desired==enabled_cursor and desktop.target_prompt.visible and commands.is_empty(),
		"Disabled preview leaves cursor, prompt and wire cadence alone")
	cursor.world_pointer({"id":9,"position":ground.position},false)
	check(desktop.world_click({"id":9,"position":ground.position}) and commands.is_empty() and not desktop.target.is_empty(),
		"Rejected world click still leaves targeting active")
	desktop.world_click(ground)
	check(commands.size()==1 and commands[0].kind=="native-cast" and commands[0].position==[10.0,1.0,2.0]
		and commands[0].generation==4 and not Target.has_activation(desktop.get_instance_id()),
		"Cast still sends exactly one native message and retires visualization")
	Target.configure(true, COLORS)
	desktop.state.spellTargetingOverrides = {"0":{"shape":2,"flags":4,"sizeX":3.3}}
	desktop.activate({"type":2,"intParam":0,"classIndex":0})
	cursor.world_pointer(ground,false)
	check(current().shape==2 and current().color==Palette.resolve(COLORS,4) and commands.size()==1,
		"Admitted 57/1 override supplies the real pointer descriptor")
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	desktop._unhandled_key_input(escape)
	check(not current().enabled and desktop.target.is_empty() and commands.size()==1, "Escape expires targeting without sending")
	desktop.state.scriptTargeting = {"version":12,"objectMask":512,"cursor":95,"badCursor":97,"areaId":8,"actorId":5}
	desktop.state.scriptTargetingData = appearance(0,4,35.0)
	desktop.sync_script_target()
	cursor.world_pointer(ground,false)
	check(current().shape==4 and current().color==Palette.resolve(COLORS,0) and cursor.desired.id==95,
		"Server 18/23 mode activates retained 57/2 preview with its own cursor")
	desktop.state.scriptTargeting.version = 13
	cursor.world_pointer(ground,false)
	check(not current().enabled and cursor.desired.id==95, "Superseded script scope suppresses graphics without rewriting cursor admission")
	desktop.sync_script_target()
	cursor.world_pointer(ground,false)
	desktop.world_click(ground)
	check(commands.size()==2 and commands[1].kind=="native-script-target" and commands[1].version==13 and not current().enabled,
		"Verified script mode emits its unchanged versioned native request")
	desktop.activate({"type":2,"intParam":0,"classIndex":0})
	cursor.world_pointer(ground,false)
	var right_click := InputEventMouseButton.new()
	right_click.button_index = MOUSE_BUTTON_RIGHT
	right_click.pressed = true
	cursor._input(right_click)
	check(not current().enabled and desktop.target.is_empty() and commands.size()==2, "Right-click cancels through the normal cursor owner")
	desktop.activate({"type":2,"intParam":0,"classIndex":0})
	cursor.world_pointer(ground,false)
	cursor.set_publishing(false)
	check(not current().enabled and Target.has_activation(desktop.get_instance_id()), "Focus/visibility release clears only this owner's hover")
	desktop.close()
	check(not Target.has_activation(desktop.get_instance_id()), "Desktop retirement clears its activation")
	cursor.close()
	ui.text.close()
	ui.free()

func check_bridge_projection() -> void:
	var ui := GameplayUi.new()
	ui.set_process(false)
	root.add_child(ui)
	ui.desktop = BridgeReceiver.new()
	ui.inventory = BridgeReceiver.new()
	ui.conversation = BridgeReceiver.new()
	ui.barter = BridgeReceiver.new()
	ui.examine = BridgeReceiver.new()
	ui.examine_skin = BridgeReceiver.new()
	var first := {"0":appearance(3,2),"11":appearance(1)}
	ui.set_world(4,8,5,[],{},{"ui":{"spellTargetingOverrides":first}})
	check(ui.desktop.header.spellTargetingOverrides==first and ui.desktop.updates==1,
		"Normal full gameplay header projects the entire 57/1 map")
	var next := {"0":appearance(4,3),"11":appearance(1)}
	ui.update_world(4,8,5,[],[],{},{"ui":{"spellTargetingOverrides":next}})
	check(ui.desktop.header.spellTargetingOverrides==next and ui.desktop.updates==2,
		"Metadata-only delta replaces the updated spell while preserving other spells")
	ui.update_world(3,8,5,[],[],{},{"ui":{"spellTargetingOverrides":first}})
	check(ui.desktop.header.spellTargetingOverrides==next and ui.desktop.updates==2, "Retired generation cannot restage old target overrides")
	ui.set_world(5,8,5,[],{},{"ui":{"spellTargetingOverrides":{}}})
	check(ui.desktop.header.spellTargetingOverrides.is_empty(), "Full replacement clears the previous connection's target overrides")
	ui.set_world(6,8,5,[],{},{"ui":{}})
	check(ui.desktop.header.spellTargetingOverrides.is_empty(), "Old recording without the override field also clears it")
	var registry := Registry.new()
	ui.add_child(registry)
	ui.world_registry=registry
	var drawn_actor := Node3D.new()
	registry.add_child(drawn_actor)
	drawn_actor.position=Vector3(4,6,-8)
	registry.native_owners[5]=drawn_actor
	check(ui.spell_target_origin()==Vector3(4,6,-8), "Existing area registry supplies the controlled drawing position")
	registry.native_owners.erase(5)
	check(ui.spell_target_origin()==null, "Retired drawing cannot supply an obsolete caster origin")
	ui.free()

func check_pixels() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(240,240)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 8.0
	viewport.add_child(camera)
	camera.position = Vector3(0,7,0)
	camera.rotation.x = -PI/2
	camera.make_current()
	var program := Shader.new()
	program.code = "shader_type spatial; render_mode unshaded;\n" + Target.code() + """
varying vec3 probe_world;
void vertex(){probe_world=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){ALBEDO=mix(vec3(0.2),vec3(1.0),nwn_target_overlay(probe_world));}
"""
	var material := ShaderMaterial.new()
	material.shader = program
	var floor := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(7.9,7.9)
	floor.mesh = mesh
	floor.material_override = material
	viewport.add_child(floor)
	var at := Vector3.ZERO
	var baseline := await sample(at)
	check(baseline.r > 0.2 and baseline.r < 0.8 and is_equal_approx(baseline.r,baseline.g), "Base material pixel")
	Target.configure(true, COLORS)
	for flags in [3, 1, 4, 0]:
		var role := Palette.disposition(flags)
		Target.begin(appearance(flags))
		Target.set_hover(2, Vector3.ZERO, Vector3.ZERO)
		Target.tick(1223)
		var inside := await sample(at)
		results[role] = str(inside)
		check(match_paint(baseline, inside, Palette.resolve(COLORS, flags)), "Original shape, alpha and RGB blend to pixel for " + role)
		var outside := await sample(Vector3(3,0,0))
		check(absf(outside.r-baseline.r)<0.008 and absf(outside.g-baseline.g)<0.008 and absf(outside.b-baseline.b)<0.008,
			"World pixels outside the shape stay unchanged for " + role)
	Target.configure(false, COLORS)
	var disabled := await sample(at)
	check(disabled.is_equal_approx(baseline), "Enable gate restores original world pixel")
	Target.configure(true, COLORS)
	Target.clear_hover()
	var hidden := await sample(at)
	check(hidden.is_equal_approx(baseline), "Invalid pointer or GUI suppression restores world pixel")
	Target.configure(true, {"dangerous": "#ff7b4100"})
	Target.begin(appearance(3))
	Target.set_hover(2, Vector3.ZERO, Vector3.ZERO)
	var transparent := await sample(at)
	check(transparent.is_equal_approx(baseline), "Zero-alpha RGBA does not change any world color channel")
	Target.reset()
	viewport.free()

func run() -> void:
	var install := ""
	var report := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--install="): install = arg.trim_prefix("--install=")
		if arg.begins_with("--report="): report = arg.trim_prefix("--report=")
	if not install.is_absolute_path() or not report.is_absolute_path() or FileAccess.file_exists(report): quit(2); return
	var catalog := Catalog.new()
	check(catalog.mount_install(install), "Mount installed client resources read-only")
	check(Target.load_profile(catalog), "Translate installed inc_target and includes")
	check(Target.source_profile.resources == ["inc_target","inc_uniforms"], "Original shader resolved through mounted catalog")
	if Target.loaded():
		check_inputs(catalog)
		check_bridge_projection()
		if DisplayServer.get_name() != "headless": await check_pixels()
	var writer := FileAccess.open(report,FileAccess.WRITE)
	if writer == null: quit(2); return
	writer.store_string(JSON.stringify({"success": failures.is_empty(), "checks":checks,"failures":failures,
		"source":Target.source_profile,"gpu":DisplayServer.get_name() != "headless","pixels":results}, "\t"))
	writer.close()
	print("Spell targeting checks ", checks, ", failures ", failures)
	quit(0 if failures.is_empty() else 1)
