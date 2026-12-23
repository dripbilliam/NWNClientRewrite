extends RefCounted
## One source for the installed and client caches. Only the current client
## rows may be selected. Workers never own or update a window.
const Inventory = preload("res://systems/native_storage/native_storage_inventory.gd")
const Maintenance = preload("res://systems/native_storage/nwsync_storage_maintenance.gd")
const GeneralWork = preload("res://systems/native_data/native_general_work.gd")
const SECTION := "nwsync-storage"
var stock_general_work: GeneralWork
var task_owner: Object = WorkerThreadPool
var sources: Dictionary
var text_owner
var layout_path := ""
var checked: Dictionary = {}
var pending_delete: Array = []
var operation := ""
var job: Maintenance.Job
var operation_message := ""
var task := -1
var task_result: Dictionary
var result: Dictionary
var changed := false
var modules := true
var servers := true
var sort := 0

func configure(source: Dictionary, text, layout: String) -> void:
	sources = source.duplicate(true)
	text_owner = text
	layout_path = layout
	load_settings()

func caption(id: int, fallback: String) -> String:
	var authored := str(text_owner.raw({"strRef":id})) if text_owner != null else ""
	return fallback if authored.is_empty() else authored

func load_settings() -> void:
	var saved := ConfigFile.new()
	if not layout_path.is_empty() and FileAccess.file_exists(layout_path): saved.load(layout_path)
	var show_modules: Variant = saved.get_value(SECTION,"show_modules",true)
	var show_servers: Variant = saved.get_value(SECTION,"show_servers",true)
	var sort_id: Variant = saved.get_value(SECTION,"sort",Inventory.DEFAULT_SORT)
	modules = show_modules if show_modules is bool else true
	servers = show_servers if show_servers is bool else true
	sort = 0
	for index in Inventory.SORT_CHOICES.size():
		if sort_id is int and sort_id == Inventory.SORT_CHOICES[index][0]:
			sort = index
			break

func save_settings() -> void:
	if not changed or layout_path.is_empty(): return
	var saved := ConfigFile.new()
	var loaded := saved.load(layout_path)
	if loaded not in [OK,ERR_FILE_NOT_FOUND]: return
	saved.set_value(SECTION,"show_modules",modules)
	saved.set_value(SECTION,"show_servers",servers)
	saved.set_value(SECTION,"sort",Inventory.SORT_CHOICES[sort][0])
	if saved.save(layout_path) == OK: changed = false

func query(show_modules: bool, show_servers: bool, index: int) -> void:
	if index < 0 or index >= Inventory.SORT_CHOICES.size() or not operation.is_empty(): return
	modules = show_modules
	servers = show_servers
	sort = index
	changed = true
	checked.clear()
	pending_delete.clear()

func visible_rows() -> Array:
	if result.is_empty(): return []
	return Inventory.visible_rows(result.rows, modules, servers, Inventory.SORT_CHOICES[sort][0])

func played_caption(row: Dictionary, now: int) -> String:
	if not row.played_known: return "—"
	return caption(112128, "Never") if row.played == 0 else elapsed(maxi(0, now - row.played))

func status(rows: Array) -> String:
	if operation == "delete": return "Removing selected manifests…"
	if operation == "housekeeping": return "Checking unreferenced client downloads…"
	if result.is_empty(): return "Reading local NWSync storage…" if operation_message.is_empty() else operation_message
	var message := "\n".join(result.notes)
	if rows.is_empty() and message.is_empty():
		message = "No downloads match the selected filters." if not result.rows.is_empty() else caption(112129,"Currently, you have no downloads to manage.")
	if not operation_message.is_empty():
		message = operation_message + ("\n" + message if not message.is_empty() else "")
	return message

func summary() -> String:
	if result.is_empty(): return ""
	return caption(112140,"Total space used (after compression and deduplication)") + "\n" + \
		"Installed cache  %s    Client cache  %s    Reclaimable  %s" % [bytes_caption(result.stock_bytes),bytes_caption(result.owned_bytes),bytes_caption(result.reclaimable_bytes)]

func set_checked(row: Dictionary, selected: bool) -> void:
	if row.store != "client" or not pending_delete.is_empty() or not operation.is_empty(): return
	if selected: checked[row.hash] = true
	else: checked.erase(row.hash)

func can_delete() -> bool:
	return operation.is_empty() and task < 0 and not checked.is_empty()

func can_clean() -> bool:
	return operation.is_empty() and task < 0 and int(result.get("reclaimable_bytes",0)) > 0

func close_caption() -> String:
	return caption(67,"Cancel") if operation == "housekeeping" else caption(71,"Close")

func request_delete() -> void:
	if not can_delete() or not pending_delete.is_empty(): return
	for row in visible_rows():
		if row.store == "client" and checked.has(row.hash): pending_delete.append(row.hash)
	if checked.size() != pending_delete.size(): pending_delete.clear()

func confirmation() -> String:
	if pending_delete.is_empty(): return ""
	return "%d selected client downloads\n\n%s\n\n%s" % [pending_delete.size(),
		caption(112132,"This cannot be undone. Are you sure?"),
		caption(112139,"Data is deduplicated and shared between content.")]

func confirm_delete() -> void:
	if pending_delete.is_empty() or not can_delete(): return
	var selection := pending_delete.duplicate()
	pending_delete.clear()
	start_maintenance("delete", selection)

func refresh() -> void:
	if task >= 0 or not pending_delete.is_empty(): return
	var selected := sources.duplicate(true)
	task_owner = WorkerThreadPool
	task = WorkerThreadPool.add_task(func(): task_result = Inventory.read(selected),false,"Read local NWSync storage metadata")
	if task < 0: operation_message = "Unable to read NWSync storage."

func progress() -> float:
	if operation != "housekeeping": return -1.0
	var steps := job.progress()
	return 100.0 * float(steps.x) / float(steps.y) if steps.y > 0 else 0.0

func poll() -> bool:
	if task < 0 or not task_owner.is_task_completed(task): return false
	task_owner.wait_for_task_completion(task)
	task = -1
	task_owner = WorkerThreadPool
	if not operation.is_empty():
		finish_maintenance()
	else:
		result = task_result
		task_result = {}
		# A scan can withdraw a manifest selected before the worker completed.
		var retained := {}
		for row in result.rows:
			if row.store == "client" and checked.has(row.hash): retained[row.hash] = true
		checked = retained
	return true

func start_maintenance(action: String, hashes: Array) -> void:
	if task >= 0 or not operation.is_empty() or not pending_delete.is_empty(): return
	operation = action
	job = Maintenance.Job.new()
	var request := sources.duplicate(true)
	var active := job
	var work := func(): task_result = Maintenance.run(request,action,hashes,active)
	if action == "housekeeping" and stock_general_work != null:
		task_owner = stock_general_work
		task = stock_general_work.add_task(work)
	else:
		task_owner = WorkerThreadPool
		task = WorkerThreadPool.add_task(work,false,"Maintain client NWSync cache")
	if task < 0:
		job = null
		task_owner = WorkerThreadPool
		operation = ""
		operation_message = "Unable to start NWSync housekeeping." if action == "housekeeping" else "Unable to start NWSync deletion."

func finish_maintenance() -> void:
	var response := task_result
	task_result = {}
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

func close() -> void:
	if job != null: job.abort()
	if task >= 0:
		task_owner.wait_for_task_completion(task)
		task = -1
		task_owner = WorkerThreadPool
	job = null
	task_result = {}
	operation = ""
