extends Control

signal finished

const Inventory = preload("res://systems/native_storage/native_storage_inventory.gd")
const Maintenance = preload("res://systems/native_storage/nwsync_storage_maintenance.gd")
const GeneralWork = preload("res://systems/native_data/native_general_work.gd")
const SECTION := "nwsync-storage"
var stock_general_work: GeneralWork
var task_owner: Object = WorkerThreadPool
var sources: Dictionary
var text_owner
var layout_path := ""
var panel: PanelContainer
var heading: Label
var modules: CheckBox
var servers: CheckBox
var sort: OptionButton
var table: Tree
var status: Label
var summary: Label
var close_button: Button
var delete_button: Button
var housekeeping_button: Button
var progress: ProgressBar
var confirmation: ConfirmationDialog
var checked: Dictionary = {}
var pending_delete: Array = []
var operation := ""
var job: Maintenance.Job
var operation_message := ""
var task := -1
var task_result: Dictionary
var result: Dictionary
var changed := false

func configure(source: Dictionary, text, layout: String) -> void:
	sources = source.duplicate(true)
	text_owner = text
	layout_path = layout
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	panel = PanelContainer.new()
	add_child(panel)
	var stack := VBoxContainer.new()
	panel.add_child(stack)
	heading = Label.new()
	heading.text = caption(112122, "NWSync Storage Manager")
	stack.add_child(heading)
	var toolbar := HBoxContainer.new()
	stack.add_child(toolbar)
	modules = CheckBox.new()
	modules.text = caption(112133, "Modules")
	toolbar.add_child(modules)
	servers = CheckBox.new()
	servers.text = caption(112134, "Servers")
	toolbar.add_child(servers)
	sort = OptionButton.new()
	for choice in Inventory.SORT_CHOICES:
		sort.add_item(caption(choice[1], choice[2]), choice[0])
	toolbar.add_child(sort)
	table = Tree.new()
	table.columns = 4
	table.column_titles_visible = true
	table.hide_root = true
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.set_column_title(0, caption(112124,"Name/Manifest"))
	table.set_column_title(1, caption(112125,"Origin"))
	table.set_column_title(2, caption(112126,"Last Played"))
	table.set_column_title(3, caption(112127,"Unique Data"))
	table.set_column_expand_ratio(0, 2)
	table.set_column_expand_ratio(1, 2)
	stack.add_child(table)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(status)
	summary = Label.new()
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(summary)
	progress = ProgressBar.new()
	progress.hide()
	stack.add_child(progress)
	var controls := HBoxContainer.new()
	stack.add_child(controls)
	delete_button = Button.new()
	delete_button.text = caption(112130,"Delete selected")
	delete_button.disabled = true
	controls.add_child(delete_button)
	housekeeping_button = Button.new()
	housekeeping_button.text = caption(112141,"Housekeeping")
	housekeeping_button.disabled = true
	controls.add_child(housekeeping_button)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_child(spacer)
	close_button = Button.new()
	close_button.text = caption(71,"Close")
	controls.add_child(close_button)
	confirmation = ConfirmationDialog.new()
	confirmation.title = caption(112131,"Delete all selected manifests")
	confirmation.get_ok_button().text = caption(66,"OK")
	confirmation.get_cancel_button().text = caption(67,"Cancel")
	add_child(confirmation)
	confirmation.confirmed.connect(confirm_delete)
	confirmation.canceled.connect(func(): pending_delete.clear())
	delete_button.pressed.connect(request_delete)
	housekeeping_button.pressed.connect(func(): start_maintenance("housekeeping",[]))
	table.item_edited.connect(update_selection)
	close_button.pressed.connect(finish)
	modules.toggled.connect(func(_enabled): change_query())
	servers.toggled.connect(func(_enabled): change_query())
	sort.item_selected.connect(func(_index): change_query())
	load_settings()
	get_viewport().size_changed.connect(place)
	set_process(false)
	hide()

func caption(id: int, fallback: String) -> String:
	var authored := str(text_owner.raw({"strRef":id})) if text_owner != null else ""
	return fallback if authored.is_empty() else authored

func load_settings() -> void:
	var saved := ConfigFile.new()
	if not layout_path.is_empty() and FileAccess.file_exists(layout_path): saved.load(layout_path)
	var show_modules: Variant = saved.get_value(SECTION,"show_modules",true)
	var show_servers: Variant = saved.get_value(SECTION,"show_servers",true)
	var sort_id: Variant = saved.get_value(SECTION,"sort",Inventory.DEFAULT_SORT)
	modules.set_pressed_no_signal(show_modules if show_modules is bool else true)
	servers.set_pressed_no_signal(show_servers if show_servers is bool else true)
	sort.select(sort.get_item_index(sort_id) if sort_id is int and sort_id in [0,1,2,3] else 0)

func save_settings() -> void:
	if not changed or layout_path.is_empty(): return
	var saved := ConfigFile.new()
	var loaded := saved.load(layout_path)
	if loaded not in [OK,ERR_FILE_NOT_FOUND]: return
	saved.set_value(SECTION,"show_modules",modules.button_pressed)
	saved.set_value(SECTION,"show_servers",servers.button_pressed)
	saved.set_value(SECTION,"sort",sort.get_selected_id())
	if saved.save(layout_path) == OK: changed = false

func place() -> void:
	panel.size = Vector2(760,430).min((size - Vector2(12,12)).max(Vector2.ZERO))
	panel.position = (size - panel.size) * 0.5

func show_storage() -> void:
	place()
	show()
	refresh()
	sort.grab_focus()

func change_query() -> void:
	changed = true
	checked.clear()
	refresh_table()
	refresh()

func refresh() -> void:
	if task >= 0: return
	var selected := sources.duplicate(true)
	# Only the completed worker's result is read by the UI thread.
	task_owner = WorkerThreadPool
	task = WorkerThreadPool.add_task(func(): task_result = Inventory.read(selected),false,"Read local NWSync storage metadata")
	if result.is_empty(): status.text = "Reading local NWSync storage…"
	update_controls()
	set_process(true)

func _process(_delta: float) -> void:
	if task < 0: return
	if not task_owner.is_task_completed(task):
		if operation == "housekeeping":
			var steps := job.progress()
			progress.value = 100.0 * float(steps.x) / float(steps.y) if steps.y > 0 else 0.0
		return
	task_owner.wait_for_task_completion(task)
	task = -1
	task_owner = WorkerThreadPool
	if not operation.is_empty():
		finish_maintenance()
		return
	result = task_result
	task_result = {}
	if visible: refresh_table()
	set_process(false)

func refresh_table() -> void:
	if result.is_empty(): return
	table.clear()
	var parent := table.create_item()
	var rows := Inventory.visible_rows(result.rows,modules.button_pressed,servers.button_pressed,sort.get_selected_id())
	var now := int(Time.get_unix_time_from_system())
	for row in rows:
		var item := table.create_item(parent)
		var store := "Installed cache" if row.store == "stock" else "Client cache"
		if row.store == "client":
			item.set_cell_mode(0,TreeItem.CELL_MODE_CHECK)
			item.set_editable(0,true)
			item.set_checked(0,checked.has(row.hash))
		item.set_text(0,row.name)
		item.set_tooltip_text(0,store + "\n" + row.hash)
		item.set_text(1,row.origin if not row.origin.is_empty() else "—")
		item.set_tooltip_text(1,store)
		if row.played_known:
			item.set_text(2,caption(112128,"Never") if row.played == 0 else elapsed(maxi(0,now - row.played)))
		else:
			item.set_text(2,"—")
			item.set_tooltip_text(2,"Last played is unavailable for this download.")
		item.set_text(3,bytes_caption(row.unique_bytes))
		item.set_metadata(0,{"hash":row.hash,"store":row.store})
	table.visible = not rows.is_empty()
	status.text = "\n".join(result.notes)
	if rows.is_empty() and status.text.is_empty():
		status.text = "No downloads match the selected filters." if not result.rows.is_empty() else caption(112129,"Currently, you have no downloads to manage.")
	if not operation_message.is_empty():
		status.text = operation_message + ("\n" + status.text if not status.text.is_empty() else "")
	status.visible = not status.text.is_empty()
	summary.text = caption(112140,"Total space used (after compression and deduplication)") + "\n" + \
		"Installed cache  %s    Client cache  %s    Reclaimable  %s" % [bytes_caption(result.stock_bytes),bytes_caption(result.owned_bytes),bytes_caption(result.reclaimable_bytes)]
	update_controls()

func update_selection() -> void:
	var row := table.get_edited()
	if row == null or table.get_edited_column() != 0: return
	var identity: Dictionary = row.get_metadata(0)
	if identity.store != "client": return
	if row.is_checked(0): checked[identity.hash] = true
	else: checked.erase(identity.hash)
	update_controls()

func update_controls() -> void:
	var working := not operation.is_empty()
	delete_button.disabled = working or task >= 0 or checked.is_empty()
	housekeeping_button.disabled = working or task >= 0 or int(result.get("reclaimable_bytes",0)) <= 0
	close_button.disabled = operation == "delete"
	close_button.text = caption(67,"Cancel") if operation == "housekeeping" else caption(71,"Close")
	modules.disabled = working
	servers.disabled = working
	sort.disabled = working

func request_delete() -> void:
	if delete_button.disabled: return
	pending_delete = checked.keys()
	confirmation.dialog_text = "%d selected client downloads\n\n%s\n\n%s" % [pending_delete.size(),
		caption(112132,"This cannot be undone. Are you sure?"),
		caption(112139,"Data is deduplicated and shared between content.")]
	confirmation.popup_centered(Vector2i(420,0))

func confirm_delete() -> void:
	if pending_delete.is_empty(): return
	var selection := pending_delete.duplicate()
	pending_delete.clear()
	start_maintenance("delete",selection)

func start_maintenance(action: String, hashes: Array) -> void:
	if task >= 0 or not operation.is_empty(): return
	operation = action
	job = Maintenance.Job.new()
	var request := sources.duplicate(true)
	var active := job
	var work := func(): task_result = Maintenance.run(request,action,hashes,active)
	if action == "housekeeping" and stock_general_work != null:
		task = stock_general_work.add_task(work)
		if task < 0:
			job = null
			operation = ""
			operation_message = "Unable to start NWSync housekeeping."
			update_controls()
			return
		task_owner = stock_general_work
	else:
		task_owner = WorkerThreadPool
		task = WorkerThreadPool.add_task(work,false,"Maintain client NWSync cache")
	status.text = "Removing selected manifests…" if action == "delete" else "Checking unreferenced client downloads…"
	status.visible = true
	progress.value = 0.0
	progress.visible = action == "housekeeping"
	update_controls()
	set_process(true)

func finish_maintenance() -> void:
	var response := task_result
	task_result = {}
	progress.hide()
	if response.has("error"):
		operation_message = response.error
	elif operation == "delete":
		operation_message = "Removed %d manifests. Housekeeping can reclaim their unused data." % int(response.deleted)
	else:
		operation_message = "%s %s reclaimed." % ["Stopped." if response.aborted else "Finished.",bytes_caption(response.reclaimed)]
	if int(response.get("failed",0)) > 0:
		operation_message += " %d entries could not be removed." % int(response.failed)
	operation = ""
	job = null
	checked.clear()
	refresh()

func bytes_caption(bytes: int) -> String:
	if bytes < 0: return "—"
	var value := float(bytes)
	var index := 0
	var labels := ["B","KB","MB","GB","TB","PB","EB"]
	while value >= 1024.0 and index < labels.size() - 1:
		value /= 1024.0
		index += 1
	return ("%d %s" if value == floor(value) else "%.1f %s") % [value,labels[index]]

func elapsed(seconds: int) -> String:
	# Stock storage calls CExoString::FormatDuration with two components,
	# a space separator, abbreviated units and seconds as the minimum unit.
	var units: PackedStringArray = []
	for unit in [[86400,"d"], [3600,"h"], [60,"m"], [1,"s"]]:
		var count := floori(float(seconds) / int(unit[0]))
		seconds %= int(unit[0])
		if count > 0 or unit[0] == 1: units.append("%d%s" % [count,unit[1]])
		if units.size() == 2: break
	return " ".join(units)

func dismiss() -> void:
	if is_instance_valid(confirmation):
		confirmation.hide()
		pending_delete.clear()
	save_settings()
	hide()

func finish() -> void:
	if is_instance_valid(confirmation) and confirmation.visible:
		confirmation.hide()
		pending_delete.clear()
		return
	if not operation.is_empty():
		if operation == "housekeeping": job.abort()
		return
	dismiss()
	finished.emit()

func close() -> void:
	dismiss()
	if job != null: job.abort()
	if task >= 0:
		task_owner.wait_for_task_completion(task)
		task = -1
		task_owner = WorkerThreadPool
	set_process(false)

func _exit_tree() -> void: close()
