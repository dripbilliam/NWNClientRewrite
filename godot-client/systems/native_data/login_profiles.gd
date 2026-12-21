extends RefCounted
## Profile-service state is separate from the browser's refreshed view. Only
## the active editor owns unsaved text. A null name keeps its current value.
signal request(message: Dictionary)
signal used
signal changed(change: int, player: Variant)

enum Change { RESET, OPEN, VIEW, ROW, DRAFT, NOTICE, PENDING }

var connection := 0
var request_id := 0
var view_id := -1
var wanted := false
var busy := false
var state: Dictionary = {}
var rows: Array = []
var selected := -1
var status := ""

func reset() -> void:
	wanted = false
	request_id += 1
	view_id = -1
	busy = false
	state = {}
	rows = []
	selected = -1
	status = ""
	changed.emit(Change.RESET, "")

func open(default_name: String, owner_connection: int) -> void:
	reset()
	connection = owner_connection
	wanted = true
	status = "Reading saved login profiles…"
	_send("open", {}, Change.OPEN, default_name.left(32))

func close_panel() -> void:
	if wanted: _send("close")
	reset()

func _send(operation: String, fields := {}, change := Change.PENDING, player: Variant = null) -> void:
	request_id += 1
	busy = true
	var message := {"kind":"login-profile-input", "connection":connection, "operation":operation,
			"requestId":request_id, "viewId":view_id}
	message.merge(fields)
	changed.emit(change, player)
	# A native editor failure can retire the view during this notification.
	if wanted and request_id == message.requestId: request.emit(message)

func receive(message: Dictionary) -> void:
	if not wanted or int(message.get("connection", -1)) != connection \
			or int(message.get("requestId", -1)) != request_id: return
	if message.kind == "login-profiles-notice":
		if not busy: return
		busy = false
		status = str(message.text)
		changed.emit(Change.NOTICE, null)
		return
	# A replacement view may change permissions on an already open form.
	# It must advance the service serial for this exact request.
	if message.kind != "login-profiles-view" or int(message.get("viewId", -1)) <= view_id: return
	busy = false
	state = message.duplicate(true)
	view_id = int(state.viewId)
	rows = state.profiles
	selected = 0
	for index in rows.size():
		if rows[index].id == state.get("activeProfileId"):
			selected = index + 1
			break
	if state.locked: status = "Disconnect before switching or changing login profiles."
	elif not state.protectedStorageAvailable: status = "Windows-protected key storage is unavailable."
	elif state.operation == "save": status = "Profile saved. It will be used for the next connection."
	else: status = "Choose a saved profile or create a new one."
	changed.emit(Change.VIEW, _player())
	if state.operation == "select":
		used.emit()
		close_panel()

func caption(index: int) -> String:
	if index == 0:
		return "Existing saved key / manual player name" if state.hasLegacyCdKey else "Manual login"
	var row: Dictionary = rows[index - 1]
	return str(row.label) + " · " + str(row.playerName)

func label() -> String:
	return str(rows[selected - 1].label) if selected > 0 else ""

func _player() -> Variant:
	return str(rows[selected - 1].playerName) if selected > 0 else null

func key_hint() -> String:
	if selected > 0: return "Saved key retained unless you enter a replacement"
	if state.get("hasLegacyCdKey", false) and rows.is_empty(): return "Leave blank to use the existing saved key"
	return "Enter a key for a new profile"

func editable() -> bool:
	return wanted and not busy and view_id >= 0 and not state.get("locked", true)

func can_save() -> bool:
	return editable() and state.get("protectedStorageAvailable", false)

func can_use() -> bool:
	if not editable() or selected < 0: return false
	return rows[selected - 1].get("hasSavedCdKey", false) if selected > 0 else state.get("hasLegacyCdKey", false)

func can_delete() -> bool:
	return editable() and selected > 0

func select_row(index: int) -> void:
	if not editable() or index < 0 or index > rows.size(): return
	selected = index
	changed.emit(Change.ROW, _player())

func new_draft() -> void:
	if not editable(): return
	selected = -1
	changed.emit(Change.DRAFT, "")

func save(profile_name: String, player: String, entered: String) -> void:
	if not can_save(): return
	var values := {"label":profile_name, "playerName":player}
	if selected > 0: values.id = rows[selected - 1].id
	if not entered.is_empty(): values.cdKey = entered
	status = "Saving profile…"
	_send("save", {"values":values})
	if values.has("cdKey"): values.cdKey = ""

func use_selected() -> void:
	if not can_use(): return
	status = "Selecting profile…"
	_send("select", {"profileId":rows[selected - 1].id if selected > 0 else null})

func remove_selected() -> void:
	if not can_delete(): return
	status = "Deleting profile…"
	_send("delete", {"profileId":rows[selected - 1].id})
