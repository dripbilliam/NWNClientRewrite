extends SceneTree

const Pregame = preload("res://systems/native_pregame_menu.gd")
const MainMenu = preload("res://systems/native_main_menu.gd")
const Inventory = preload("res://systems/native_storage/native_storage_inventory.gd")
const Storage = preload("res://systems/native_storage_manager.gd")
const Maintenance = preload("res://systems/native_storage/nwsync_storage_maintenance.gd")
const Sync = preload("res://systems/native_data/nwsync_store.gd")

class AbortAfterFirst:
	extends Maintenance.Job
	func update(done: int, count: int) -> void:
		super(done,count)
		if done == 1: abort()

var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func verify(condition: bool, description: String) -> void:
	checks += 1
	if not condition: failures.append(description)

func names(rows: Array) -> Array:
	return rows.map(func(row): return row.name)

func table_names(storage: Storage) -> Array[String]:
	var result: Array[String] = []
	var parent := storage.table.get_root()
	if parent == null: return result
	var row := parent.get_first_child()
	while row != null:
		result.append(row.get_text(0))
		row = row.get_next()
	return result

func supply_headless_art(page: Control, painter: Node, texture: Texture2D) -> void:
	for rectangle in page.find_children("*","TextureRect",true,false):
		if rectangle.has_meta("native_gui_art_key"): rectangle.texture = texture
	for button in page.buttons.values() + page.confirm_buttons.values():
		var entry: Dictionary = painter.button_geometry.get(button.get_instance_id(),{})
		for variant in entry.get("styles",{}).values():
			variant[0].texture = texture

func click(control: Control) -> void:
	var point := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion,true)
	await process_frame
	for pressed in [true,false]:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		button.pressed = pressed
		button.position = point
		button.global_position = point
		root.push_input(button,true)
		await process_frame

func push_key(viewport: Viewport, code: Key) -> void:
	for pressed in [true,false]:
		var input := InputEventKey.new()
		input.keycode = code
		input.physical_keycode = code
		input.pressed = pressed
		viewport.push_input(input,true)
		await process_frame

func graphics_ready() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS,true)
	root.gui_embed_subwindows = true
	root.position = Vector2i(-32000,-32000)
	await process_frame
	verify(DisplayServer.get_name() != "headless","hardware renderer enabled")
	var bounds := Rect2i(root.position,root.size)
	var offscreen := root.get_flag(Window.FLAG_NO_FOCUS)
	for display in DisplayServer.get_screen_count():
		offscreen = offscreen and not bounds.intersects(Rect2i(DisplayServer.screen_get_position(display),DisplayServer.screen_get_size(display)))
	verify(offscreen,"window is off every monitor and is not focusable")

func capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	verify(image != null and not image.is_empty() and image.save_png(path) == OK,"rendered storage framebuffer saved")

func find_row(storage: Storage, title: String) -> TreeItem:
	var row := storage.table.get_root().get_first_child()
	while row != null:
		if row.get_text(0) == title: return row
		row = row.get_next()
	return null

func wait_for_storage(storage: Storage) -> void:
	var deadline := Time.get_ticks_msec() + 15000
	while storage.task >= 0 and Time.get_ticks_msec() < deadline:
		await process_frame

func verify_maintenance(storage: Storage, sources: Dictionary, fixture: Dictionary) -> void:
	await wait_for_storage(storage)
	var cache: String = sources.cacheDirectory
	var selected: String = fixture.catalogues.Local
	var manifest_path := cache.path_join("manifests").path_join(selected)
	verify(int(storage.result.reclaimable_bytes) == int(fixture.orphanBytes),"reclaimable bytes exclude installed metadata references")
	verify(not storage.housekeeping_button.disabled,"housekeeping is available for private orphans")
	var active := Sync.new()
	verify(active.configure(cache) and not active.manifest(selected).has("error"),"a mounted NWSync catalog has a read lease")
	var deletion := Maintenance.run(sources,"delete",[selected],Maintenance.Job.new())
	var cleanup := Maintenance.run(sources,"housekeeping",[],Maintenance.Job.new())
	verify(deletion.get("busy",false) and cleanup.get("busy",false) and FileAccess.file_exists(manifest_path),"a live catalog prevents both cache mutations")
	active.close()
	var unsafe := sources.duplicate(true)
	unsafe.cacheDirectory = sources.nativeDirectory
	verify(Maintenance.run(unsafe,"delete",[selected],Maintenance.Job.new()).has("error"),"installed cache refuses mutations")
	verify(Maintenance.run(sources,"delete",[selected,"../invalid"],Maintenance.Job.new()).has("error") and FileAccess.file_exists(manifest_path),"every manifest identity is validated before removal")
	var stock := find_row(storage,"Gamma")
	var owned := find_row(storage,"Local")
	verify(stock != null and not stock.is_editable(0) and owned != null and owned.is_editable(0),"only private manifests can be checked")
	if owned == null: return
	owned.select(0)
	verify(storage.table.edit_selected() and not storage.delete_button.disabled,"checking a private row enables Delete")
	storage.delete_button.pressed.emit()
	verify(storage.confirmation.visible and FileAccess.file_exists(manifest_path),"delete confirmation opens without changing the cache")
	storage.confirmation.hide()
	storage.confirmation.canceled.emit()
	verify(storage.pending_delete.is_empty() and FileAccess.file_exists(manifest_path),"cancel leaves the checked manifest in place")
	storage.delete_button.pressed.emit()
	storage.confirmation.hide()
	storage.confirmation.confirmed.emit()
	await wait_for_storage(storage)
	verify(storage.task < 0 and not FileAccess.file_exists(manifest_path) and find_row(storage,"Local") == null,"confirmed deletion removes only the checked manifest and refreshes the table")
	verify(FileAccess.file_exists(cache.path_join("objects").path_join(fixture.shared)) and FileAccess.file_exists(cache.path_join("objects").path_join(fixture.local)),"manifest deletion leaves compressed blobs for housekeeping")
	verify(int(storage.result.reclaimable_bytes) == int(fixture.orphanBytes) + 22,"deletion refresh adds the formerly unique blob to reclaimable bytes")
	var aborted := Maintenance.run(sources,"housekeeping",[],AbortAfterFirst.new())
	verify(aborted.get("aborted",false) and int(aborted.get("removed",0)) == 1 and int(aborted.get("reclaimed",0)) > 0,"housekeeping stops between file removals after abort")
	var remainder := Inventory.read(sources)
	verify(int(remainder.reclaimable_bytes) == int(storage.result.reclaimable_bytes) - int(aborted.get("reclaimed",0)),"aborted cleanup reports exact bytes and current total")
	var corrupted := cache.path_join("manifests").path_join("e".repeat(40))
	var bad_manifest := FileAccess.open(corrupted,FileAccess.WRITE)
	bad_manifest.store_string("unreadable")
	bad_manifest.close()
	var rejected := Maintenance.run(sources,"housekeeping",[],Maintenance.Job.new())
	verify(rejected.has("error"),"an unreadable manifest prevents housekeeping")
	DirAccess.remove_absolute(corrupted)
	storage.housekeeping_button.pressed.emit()
	await wait_for_storage(storage)
	verify(storage.task < 0 and int(storage.result.reclaimable_bytes) == 0 and storage.operation_message.begins_with("Finished."),"housekeeping refreshes the final size and reports completion")
	verify(int(storage.result.owned_bytes) == 70 and FileAccess.file_exists(cache.path_join("objects").path_join(fixture.protected)),"shared, remaining and installed-referenced blobs still occupy 70 bytes")

func run() -> void:
	var args: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		if arg.contains("="): args[arg.get_slice("=", 0)] = arg.substr(arg.find("=") + 1)
	var graphical := OS.get_cmdline_user_args().has("--graphical")
	var maintenance := OS.get_cmdline_user_args().has("--maintenance")
	var fixture := str(args.get("--fixture", ""))
	var install := str(args.get("--install", ""))
	var helper := str(args.get("--helper", ""))
	if not fixture.is_absolute_path() or not install.is_absolute_path() or not helper.is_absolute_path():
		quit(2)
		return
	var sources := {"install":install,"profileDirectory":fixture,"nativeDirectory":fixture.path_join("installed"),
		"cacheDirectory":fixture.path_join("cache"),"helper":helper,"disabledMods":[]}
	var data := Inventory.read(sources)
	var rows: Array = data.rows
	verify(data.notes.is_empty(),"both stores read successfully")
	verify(data.stock_bytes == 45 and data.owned_bytes == (143 if maintenance else 67),"compressed disk totals")
	var by_name: Dictionary = {}
	for row in rows: by_name[row.name] = row
	verify(rows.size() == 5,"count of real classified and private records")
	verify(by_name.get("Alpha",{}).get("unique_bytes") == 10 and by_name.get("beta",{}).get("unique_bytes") == 0,"installed unique data excludes shared aliases")
	verify(by_name.get("Local",{}).get("unique_bytes") == 22 and by_name.get("delta",{}).get("unique_bytes") == 24,"client unique data excludes shared blobs")
	verify(by_name.get("Alpha",{}).get("origin") == "fixture.invalid/modules","origin is safely displayed")
	verify(by_name.get("Local",{}).get("origin") == "fixture.invalid/content","recorded local origin")
	verify(by_name.get("Gamma",{}).get("played") == 0,"installed never-played value")
	verify(by_name.get("Alpha",{}).get("played") == 210,"client play history overlays a read-only installed cache record")
	verify(names(Inventory.visible_rows(rows, true, true, 1)) == ["Gamma","delta","beta","Alpha","Local"],"stale follows native default")
	verify(names(Inventory.visible_rows(rows, true, true, 0)) == ["Local","Alpha","beta","Gamma","delta"],"recent follows last played")
	verify(names(Inventory.visible_rows(rows, true, true, 2)) == ["Alpha","Gamma","Local","beta","delta"],"A-Z is case-sensitive")
	verify(names(Inventory.visible_rows(rows, true, true, 3)) == ["delta","beta","Local","Gamma","Alpha"],"Z-A is case-sensitive")
	verify(names(Inventory.visible_rows(rows, true, false, 2)) == ["Alpha"],"modules checkbox")
	verify(names(Inventory.visible_rows(rows, false, true, 2)) == ["Gamma","Local","beta","delta"],"servers checkbox")
	verify(Inventory.visible_rows(rows, false, false, 2).is_empty(),"both independent checkboxes can be unchecked")
	verify(Inventory.read({}).rows.is_empty(),"no cache is a valid empty result")
	var menu: Pregame
	if graphical:
		await graphics_ready()
		var shell := MainMenu.new()
		root.add_child(shell)
		shell.layout_path = fixture.path_join("layout.cfg")
		shell.configure_pregame(sources, fixture.path_join("prepared"), "", false)
		shell.open(false)
		menu = shell.pregame
	else:
		menu = Pregame.new()
		root.add_child(menu)
		menu.configure(sources, fixture.path_join("prepared"), fixture.path_join("layout.cfg"), null, false)
		menu.open()
	var pixels := Image.create(4,4,false,Image.FORMAT_RGBA8)
	pixels.fill(Color.WHITE)
	var art := ImageTexture.create_from_image(pixels)
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline and menu.failure.is_empty():
		await process_frame
		if graphical:
			if is_instance_valid(menu.main) and menu.main.visible: break
			continue
		if is_instance_valid(menu.options) and menu.options.layout_ready and menu.main.layout_ready:
			# Headless cannot rasterize the installed GUI MDLs. Supply pixels
			# to the existing button cohorts and exercise their actual signals.
			supply_headless_art(menu.main,menu.painter,art)
			supply_headless_art(menu.options,menu.painter,art)
			if menu.main.art_ready() and menu.options.art_ready(): break
	var pregame_ready: bool = is_instance_valid(menu.options) and menu.options.art_ready() and menu.main.art_ready()
	verify(pregame_ready,"installed pregame main and Options layout resolved")
	if pregame_ready:
		if graphical:
			verify(menu.menu_startup_status().ready and menu.main.visible,"real artwork and menu audio complete pregame admission")
			await click(menu.main.buttons.optionsbutton)
		else:
			# Keyboard artwork is outside the headless fixture's scope.
			menu.startup_status_cache = {"ready":true,"total":4,"completed":4,"failures":[]}
			menu.refresh()
			menu.main.buttons.optionsbutton.pressed.emit()
	verify(menu.page == "options" and is_instance_valid(menu.options) and menu.options.visible,"pregame routes to Options")
	if menu.page == "options" and is_instance_valid(menu.options):
		verify(not menu.options.buttons.nwsyncbutton.disabled,"NWSync option is available")
		if graphical: await click(menu.options.buttons.nwsyncbutton)
		else: menu.options.buttons.nwsyncbutton.pressed.emit()
		verify(menu.page == "storage" and is_instance_valid(menu.storage) and menu.storage.visible,"NWSync option opens real storage page")
	if is_instance_valid(menu.storage):
		var storage := menu.storage
		deadline = Time.get_ticks_msec() + 15000
		while storage.task >= 0 and Time.get_ticks_msec() < deadline:
			await process_frame
		verify(storage.task < 0 and table_names(storage) == ["Gamma","delta","beta","Alpha","Local"],"installed pregame route publishes real cache data")
		verify(storage.elapsed(86400 + 2 * 3600 + 30) == "1d 2h" and storage.elapsed(60) == "1m 0s" and storage.elapsed(0) == "0s","stock duration format")
		verify(storage.bytes_caption(1024) == "1 KB" and storage.bytes_caption(1536) == "1.5 KB" and storage.bytes_caption(0) == "0 B","stock byte format")
		if graphical:
			await click(storage.sort)
			var popup := storage.sort.get_popup()
			verify(popup.visible,"pointer opens the sort combo")
			if popup.visible:
				# The main viewport forwards input to the embedded Window.
				# Pushing it into PopupMenu's viewport bypasses its window handler.
				var target := storage.sort.get_item_index(3)
				for _index in popup.item_count:
					if popup.get_focused_item() == target: break
					await push_key(root,KEY_DOWN)
				verify(popup.get_focused_item() == target,"keyboard focuses the Z-A row")
				await push_key(root,KEY_ENTER)
		else:
			storage.sort.select(storage.sort.get_item_index(3))
			storage.sort.item_selected.emit(storage.sort.selected)
		verify(table_names(storage) == ["delta","beta","Local","Gamma","Alpha"],"sort dropdown republishes current rows")
		if graphical: await click(storage.modules)
		else: storage.modules.button_pressed = false
		verify(table_names(storage) == ["delta","beta","Local","Gamma"],"module filter hides only module downloads")
		if maintenance:
			var maintenance_fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(fixture.path_join("maintenance.json")))
			await verify_maintenance(storage,sources,maintenance_fixture)
		if graphical:
			await capture(fixture.path_join("storage.png"))
			await push_key(root,KEY_ESCAPE)
		else:
			menu.escape()
		verify(menu.page == "options" and menu.options.visible and not storage.visible,"Escape returns to Options")
		var reloaded := Storage.new()
		root.add_child(reloaded)
		reloaded.configure(sources,null,fixture.path_join("layout.cfg"))
		verify(reloaded.sort.get_selected_id() == 3 and not reloaded.modules.button_pressed and reloaded.servers.button_pressed,"filters and sort persist on close")
		reloaded.free()
	var menu_state := {"startup":menu.menu_startup_status(),"failure":menu.failure,"page":menu.page}
	menu.close()
	var output := FileAccess.open(fixture.path_join("godot-result.json"),FileAccess.WRITE)
	output.store_string(JSON.stringify({"checks":checks,"failures":failures,"menu":menu_state,"graphical":graphical}))
	output.close()
	quit(0 if failures.is_empty() else 1)
