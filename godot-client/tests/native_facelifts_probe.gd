extends "res://native_session_world.gd"

const Definition := preload("res://systems/native_data/area_definition.gd")
const Desktop := preload("res://systems/native_game_desktop.gd")
const Assets := preload("res://systems/native_data/asset_service.gd")

class MapSink extends RefCounted:
	func receive(_message: Dictionary) -> void: pass

class MissingAlias extends RefCounted:
	var failure := ""
	var requests: Array[String] = []
	func get_resource(name: String, type: int) -> PackedByteArray:
		requests.append(name)
		failure = "Resource not found: %s:%d" % [name, type]
		return PackedByteArray()

var checks := 0
var failures: Array[String] = []
var witnesses: Array[Dictionary] = []
var fixture_preference_path := ""

func _initialize() -> void: check_facelifts.call_deferred()

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition: failures.append(label)

func click(control: Control) -> void:
	var parent := control.get_parent()
	while parent != null and not parent is ScrollContainer:
		parent = parent.get_parent()
	if parent is ScrollContainer:
		parent.ensure_control_visible(control)
	await process_frame
	var point := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)
		await process_frame

func choose_none() -> void:
	stock_options.controls.categories.current_tab = 1
	var editor: OptionButton = stock_options.controls.facelifts_mode
	await click(editor)
	var popup := editor.get_popup()
	check(popup.visible, "Actual primary input opens the Facelifts selector")
	if not popup.visible: return
	for attempt in popup.item_count + 1:
		if popup.get_focused_item() == 0: break
		await key_press(KEY_DOWN)
	await key_press(KEY_ENTER)
	check(not popup.visible and editor.get_selected_id() == 0, "Actual list navigation selects None and closes the popup")

func key_press(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event, true)
		await process_frame

func fixture(serial: int, generation: int, id: int, tileset: String, info: Dictionary, mode: String = "full") -> Dictionary:
	return {"serial": serial, "generation": generation, "data": {"bridgeMode": mode, "module": info,
		"area": {"id": id, "resRef": "facelift_fixture", "tileset": tileset, "width": 1, "height": 1,
			"tiles": [{"fields": {"14": 0, "18": 0, "24": 0}}]}, "objects": []}}

func check_facelifts() -> void:
	var values := OS.get_cmdline_user_args()
	if values.size() != 2 or DisplayServer.get_name() != "headless":
		quit(2)
		return
	root.size = Vector2i(1280, 800)
	root.notify_mouse_entered()
	var private_output := values[1]
	fixture_preference_path = private_output + ".%d.options.cfg" % OS.get_process_id()
	catalog = Catalog.new()
	check(catalog.mount_install(values[0]), "Use the owned shipped KEY/BIF databases")
	if failures.is_empty():
		await verify_catalog(private_output.get_base_dir())
	render_pool.clear()
	var result := {"checks": checks, "failures": failures, "areas": witnesses, "graphical": false, "server_connections": 0}
	var file := FileAccess.open(private_output, FileAccess.WRITE)
	if file != null: file.store_string(JSON.stringify(result,"\t"))
	print(JSON.stringify(result))
	quit(0 if failures.is_empty() else 1)

func verify_catalog(cache_directory: String) -> void:
	var archive_bytes := {}
	for name in ["tts01", "tts02", "ttf01", "ttf02"]:
		archive_bytes[name] = catalog.get_resource(name, 2013)
		check(not archive_bytes[name].is_empty() and catalog.has_installed_archive_binding(name,2013), "Installed original SET " + name)
	if not failures.is_empty(): return
	var source_generation: int = catalog.source_store.generation()
	var preparation_generation: int = catalog.preparation_cache().generation()
	var old_bindings: int = catalog.layers.size()
	var official := {"resourceName": "Custom", "officialCampaign": 3}
	var dlc := {"resourceName": "Neverwinter Nights - Darkness over Daggerford", "officialCampaign": 0}
	check(Facelifts.select("ttf01", official, Facelifts.DEFAULT) == "ttf02", "A nonzero BYTE selects the facelift on the original forest name")
	check(Facelifts.select("TTS01", {"officialCampaign": 255.0}, Facelifts.DEFAULT) == "tts02", "CResRef comparison normalizes case and nonzero UINT8 remains admitted")
	check(Facelifts.select("tts01", dlc, Facelifts.DEFAULT) == "tts02", "Exact DLC source names admit the 21-byte prefix without the campaign byte")
	check(Facelifts.select("tts01", {"resourceName": "Neverwinter Nights - "}, Facelifts.DEFAULT) == "tts02", "Stock prefix may end immediately after space")
	for rejected in [{}, {"name":{"text":dlc.resourceName}}, {"resourceName":"neverwinter nights - Module"}, {"resourceName":"Neverwinter Nights -X"}, {"resourceName":"XNeverwinter Nights - Module"}, {"officialCampaign":256}, {"officialCampaign":0.5}]:
		check(Facelifts.select("tts01",rejected,Facelifts.DEFAULT) == "tts01", "Unavailable campaign and inexact resource-name scopes preserve the source")
	check(Facelifts.select("ttf01",official,Facelifts.NONE) == "ttf01" and Facelifts.select("ttf01",official,"All") == "ttf01", "Only the exact supported active enum selects an alias")
	check(Facelifts.select("ttf02",official,Facelifts.DEFAULT) == "ttf02" and Facelifts.select("tin01",official,Facelifts.DEFAULT) == "tin01", "Already facelifted and unrelated SET names keep ordinary resolution")
	await verify_options()

	var terrain := AreaStream.new()
	var map_ui := GameplayUi.new()
	var map := Desktop.new()
	var map_assets := Assets.new()
	root.add_child(terrain)
	root.add_child(map_assets)
	map_assets.configure(catalog)
	map.area_map = MapSink.new()
	map.map_frame = {"level": 0}
	map.art = {"assets": map_assets}
	var map_bytes := {}
	map_assets.completed.connect(func(id: int, result: Dictionary): map_bytes[id] = result)
	var first := fixture(1,10,44,"ttf01",official)
	var presentation := facelift_snapshot_data(first)
	check(first.data.area.tileset == "ttf01" and presentation.area.tileset == "ttf02" and is_same(first.data.objects,presentation.objects), "Projection copies only the presented header and area, retaining raw objects and original name")
	await verify_area(first,presentation,terrain,map_ui,map,map_bytes,archive_bytes,cache_directory)
	epoch=10
	accept_raw_snapshot_base(first,presentation)
	check(accepted_raw_area.tileset == "ttf01", "Accepted delta source keeps the wire name rather than publishing it as authority")
	stock_options.open()
	await choose_none()
	check(render_settings.facelifts_mode == Facelifts.NONE,"The actual option editor updates the preference sampled at area admission")
	var next_patch := fixture(2,10,44,"ttf01",{},"delta")
	check(facelift_snapshot_data(next_patch).area.tileset == "ttf02" and terrain.definition.tileset_name == "ttf02", "An edit preserves the already loaded generation and its map/collision source")
	await click(stock_options.controls.cancel)
	check(render_settings.facelifts_mode == Facelifts.DEFAULT and not stock_options.visible and not FileAccess.file_exists(fixture_preference_path),"Cancel restores the current option without persisting the edited value")
	stock_options.open()
	await choose_none()
	await click(stock_options.controls.save)
	var saved := ConfigFile.new()
	check(saved.load(fixture_preference_path) == OK and saved.get_value(Facelifts.SECTION,"mode") == Facelifts.NONE and not stock_options.visible,"Save writes the exact native None enum")
	var fresh := RenderSettings.new()
	root.add_child(fresh)
	fresh.setup(fixture_preference_path,"")
	check(fresh.facelifts_mode == Facelifts.NONE,"Fresh preferences reload the committed enum after relaunch")
	fresh.free()
	var rejected := fixture(3,9,44,"ttf01",official)
	var foreign := fixture(4,10,45,"ttf01",official,"delta")
	check(is_same(facelift_snapshot_data(rejected),rejected.data) and is_same(facelift_snapshot_data(foreign),foreign.data), "Stale generation and competing area identity do not acquire the selection")
	var second := fixture(5,11,45,"ttf01",official)
	var second_view := facelift_snapshot_data(second)
	check(is_same(second_view,second.data), "The next area boundary samples disabled without allocating a presentation copy")
	await verify_area(second,second_view,terrain,map_ui,map,map_bytes,archive_bytes,cache_directory)
	epoch=11
	accept_raw_snapshot_base(second,second_view)
	stock_options.open()
	stock_options.controls.categories.current_tab = 1
	await click(stock_options.controls.facelifts_mode_reset)
	await click(stock_options.controls.save)
	check(render_settings.facelifts_mode == Facelifts.DEFAULT and saved.load(fixture_preference_path) == OK and saved.get_value(Facelifts.SECTION,"mode") == Facelifts.DEFAULT,"The real Reset control restores and saves exact CampaignsAndDLC")
	check(accepted_facelift.is_empty() and facelift_snapshot_data(fixture(6,11,45,"ttf01",official)).area.tileset == "ttf01", "Re-enable does not substitute an already loaded unmodified gen")
	var third := fixture(7,12,46,"tts01",dlc)
	var third_view := facelift_snapshot_data(third)
	await verify_area(third,third_view,terrain,map_ui,map,map_bytes,archive_bytes,cache_directory)
	var missing := MissingAlias.new()
	var parser := Definition.new()
	check(parser.load_network(missing,third_view.area).is_empty() and missing.requests == ["tts02"] and parser.failure == "Resource not found: tts02:2013", "Missing selected resource fails through ordinary demand without silently requesting the old SET")
	check(catalog.layers.size() == old_bindings and catalog.source_store.generation() == source_generation and catalog.preparation_cache().generation() == preparation_generation and catalog.get_resource("tts01", 2013) == archive_bytes.tts01, "Catalog source and shared prepared caches remain valid across preference transitions")
	verify_priority(cache_directory, third_view.area, archive_bytes.tts02)

	terrain.close()
	map_assets.close()
	map.free()
	map_ui.free()
	terrain.free()
	map_assets.free()
	epoch=12
	accept_raw_snapshot_base(third,third_view)
	label = Label.new()
	root.add_child(label)
	receive({"kind":"session-reset","connection":1})
	check(session_connection == 1 and accepted_facelift.is_empty() and accepted_raw_area.is_empty() and epoch == -1 and render_settings.facelifts_mode == Facelifts.DEFAULT, "Actual connection reset releases the admitted selection without resetting the saved option")
	stock_options.free()
	render_settings.free()
	label.free()

func verify_options() -> void:
	render_settings = RenderSettings.new()
	root.add_child(render_settings)
	render_settings.setup(fixture_preference_path, "")
	stock_options = StockOptions.new()
	var host := Control.new()
	root.add_child(host)
	host.add_child(stock_options)
	stock_options.setup(render_settings, "")
	stock_options.open()
	stock_options.controls.categories.current_tab = 1
	var editor: OptionButton = stock_options.controls.facelifts_mode
	check(editor.is_visible_in_tree() and not editor.disabled and editor.item_count == 2 and editor.get_selected_id() == Facelifts.DEFAULT_INDEX, "The real Graphics option is enabled by default, outside Advanced")
	check(editor.get_item_text(0) == Facelifts.NONE and editor.get_item_text(1) == Facelifts.DEFAULT and stock_options.controls.facelifts_group.text == "Facelifts", "Stock enum labels and the localized group are exposed by the normal editor")
	await click(stock_options.controls.cancel)

func verify_area(raw: Dictionary, view: Dictionary, terrain: AreaStream, ui: Node, map: Node, map_bytes: Dictionary, installed: Dictionary, path: String) -> void:
	var selected: String = view.area.tileset
	terrain.open_network_area(catalog,view.area,render_pool,path)
	map.state = ui.desktop_world_header(view)
	map.area_id = int(view.area.id)
	map.refresh_map(true)
	var map_job: int = map.map_set_job
	var deadline := Time.get_ticks_msec() + 8000
	while (terrain.definition.is_empty() or not map_bytes.has(map_job)) and terrain.failure.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	var definition: Dictionary = terrain.definition
	check(definition.get("tileset_name") == selected and definition.get("network_area",{}).get("tileset") == selected and not definition.get("models",{}).is_empty(), "Actual terrain preparation uses selected installed SET " + selected)
	check(map_bytes.get(map_job,{}).get("bytes") == installed[selected], "Actual map asset request receives the same installed SET " + selected)
	witnesses.append({"generation":raw.generation, "wire":raw.data.area.tileset, "effective":selected,
		"models":definition.get("models",{}).keys(), "set_sha256":definition.get("set_sha256", "")})

func verify_priority(path: String, area: Dictionary, original: PackedByteArray) -> void:
	var directory := path.path_join("facelift-set-precedence")
	DirAccess.make_dir_recursive_absolute(directory)
	var bytes := original.duplicate()
	bytes.append_array("\n; fixture priority witness\n".to_ascii_buffer())
	var file := FileAccess.open(directory.path_join("tts02.set"), FileAccess.WRITE)
	if file == null:
		check(false, "Create the private replacement precedence witness")
		return
	file.store_buffer(bytes)
	file.close()
	var overlay := Catalog.new()
	var mounted: bool = overlay.mount_install(OS.get_cmdline_user_args()[0]) and overlay.mount_directory(directory,50000000,[2013])
	check(mounted and overlay.get_resource("tts02",2013) == bytes and catalog.get_resource("tts02",2013) == original,"Selected name honors the resolver's higher-priority source in its owned fork")
	var parser := Definition.new()
	var definition := parser.load_network(overlay,area)
	check(not definition.is_empty() and definition.tileset_name == "tts02", "Ordinary resolver overlay still feeds terrain parsing through the selected name")
