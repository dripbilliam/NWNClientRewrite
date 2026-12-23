extends Node
## Owns the current connection's character disclosures, selections and preview jobs.
## The installed CX chooser and connection dialog own all presentation.

signal request(message: Dictionary)
signal creation_requested
signal resource_progress(value: Dictionary)
var connection := 0
var state: Dictionary = {"phase":"menu", "canJoin":false}
var keys: Array[String] = []
var last_auto_join := -1
var last_auto_choose := -1
var last_auto_play := -1
var preferred_auto_key := "installed:wizard.bic"
var native_chooser
var native_catalog
var connect_status
var native_selection: Dictionary={}
var native_serial:=0
var native_preview
var preferences=preload("res://systems/native_data/character_lobby_preferences.gd").new()
var dialog_font_options
var local_catalog
var appearance_cache=preload("res://systems/native_data/character_appearance_cache.gd").new()
var appearance_identity: Array=[]
var appearance_connection:=-1
var confirmation
var delete_lease: Dictionary={}
var delete_serial:=0
var post_delete_index:=-1
var local_notice:=""

func _ready() -> void:
	local_catalog=preload("res://systems/native_local_character_catalog.gd").new()
	add_child(local_catalog)
	local_catalog.completed.connect(_refresh_chooser)
	local_catalog.completed.connect(settle_local_delete)
	native_preview=preload("res://systems/native_character_preview.gd").new()
	add_child(native_preview)
	native_preview.completed.connect(_refresh_chooser)

func _send(value: Dictionary) -> void:
	value["connection"] = connection
	request.emit(value)

func _choose(index: int) -> void:
	if index >= 0 and index < keys.size() and can_select():
		_send({"kind": "lobby-choose", "key": keys[index]})

func _play() -> void:
	if not native_selection.is_empty(): return
	var selected: Variant = state.get("selected")
	var visible_keys: Array = native_chooser.row_keys if is_instance_valid(native_chooser) and native_catalog != null else keys
	if selected != null and can_select() and visible_keys.has(selected):
		_send({"kind": "lobby-play", "key": str(selected)})

func lobby_visible() -> bool:
	return (is_instance_valid(connect_status) and connect_status.visible) or (is_instance_valid(native_chooser) and native_chooser.visible)

func resume_lobby() -> void:
	_apply_state({}, str(state.get("phase", "")))

func selecting_character() -> bool:
	return state.get("phase") in ["character-selection", "character-rejected"] and not state.get("creating", false)

func _chooser_active() -> bool:
	return selecting_character() and is_instance_valid(native_chooser) and native_chooser.visible and native_chooser.is_current()

func _refresh_chooser() -> void:
	if not is_instance_valid(native_chooser): return
	native_chooser.refresh()

func request_create() -> void:
	if not state.get("canCreate", false) or not _chooser_active(): return
	native_selection.clear()
	native_chooser.leave_for_creation()
	creation_requested.emit()

func _apply_state(value: Dictionary, phase: String) -> void:
	var selecting := selecting_character()
	# A lobby update can precede the server's creating acknowledgement.
	var gameplay=get_tree().get("gameplay_ui")
	if selecting and is_instance_valid(gameplay) and gameplay.creator.phase!="closed": selecting=false
	# Acknowledgements and automation must match the current disclosed keys.
	keys.clear()
	if selecting:
		for row in state.get("choices", []): keys.append(str(row.key))
	else:
		native_selection.clear()
		if is_instance_valid(native_chooser) and native_chooser.visible: native_chooser.dismiss()
	if is_instance_valid(confirmation) and confirmation.visible and (not selecting or not confirmation.is_current()):
		confirmation.dismiss()
		delete_lease.clear()
	native_preview.observe(connection, state.get("selected"), state.get("preview"), selecting and native_catalog != null)
	if phase == "resources":
		show_sync_wait()
		var progress: Variant = state.get("resourceProgress")
		if progress is Dictionary:
			resource_progress.emit({"connection":connection, "phase":progress.get("phase"),
				"completed":int(progress.get("completed", 0)), "total":int(progress.get("total", 0)),
				"downloadedBytes":int(progress.get("downloadedBytes", 0)),
				"canCancel":state.get("canCancelJoin", false), "canPlay":state.get("canSelect", false)})
		return
	if phase in ["connecting", "resources-unavailable"] or (selecting and native_catalog == null):
		if is_instance_valid(connect_status):
			connect_status.show_status()
		elif selecting and value.get("auto", false):
			# Headless connection checks have no dialog or presented rows.
			_auto()
		return
	if is_instance_valid(connect_status) and connect_status.visible: connect_status.dismiss()
	if selecting and is_instance_valid(native_chooser):
		if not native_chooser.visible: native_chooser.show_chooser()
		else: native_chooser.refresh()
		finish_native_selection()
		settle_local_delete()
	if value.get("auto", false): _auto()

func bind_chooser(text, catalog, cache_path: String) -> void:
	if native_catalog == catalog or not selecting_character(): return
	native_catalog = catalog
	native_preview.language = int(text.base.language)
	if is_instance_valid(confirmation):
		confirmation.close()
		confirmation.queue_free()
		delete_lease.clear()
	confirmation = load("res://tools/alloy/cx_character_confirmation.gd").new()
	add_child(confirmation)
	confirmation.setup(get_tree(), get_tree()._alloy_renderer)
	confirmation.answered.connect(confirm_delete)
	native_chooser.bind_data(text, catalog, cache_path)
	_apply_state({}, str(state.phase))

func apply_state(value: Dictionary) -> void:
	var connection_changed:=connection!=int(value.connection)
	if connection_changed:
		native_selection.clear(); delete_lease={}; post_delete_index=-1
		if is_instance_valid(confirmation): confirmation.dismiss()
	connection = int(value.connection)
	state = value.state
	if value.get("localCharacterRoots") is Array: local_catalog.configure(value.localCharacterRoots)
	local_catalog.observe(connection,state.get("choices",[]))
	var phase := str(state.get("phase", "menu"))
	# These transitions retire the chooser. It can stay allocated to reuse its artwork.
	if preferences.chooser_preview!=null and (connection_changed or phase in ["playing","menu","closed"]):
		if not preferences.save_chooser_preview(): push_warning(preferences.failure)
	if phase=="playing":
		var scope:=appearance_cache.identity(state)
		if not scope.is_empty(): appearance_identity=scope; appearance_connection=connection
	_apply_state(value, phase)

func resource_status_text() -> String:
	var progress: Variant = state.get("resourceProgress")
	if progress is Dictionary:
		if progress.get("phase") == "server-manifest": return "Reading server content manifest…"
		var total := int(progress.get("total", 0))
		if total > 0:
			var bytes := int(progress.get("downloadedBytes", 0))
			var activity := "Downloading server content" if bytes > 0 else "Checking cached server content"
			var message := "%s\n%d / %d resources" % [activity, int(progress.get("completed", 0)), total]
			if bytes > 0: message += " · %.1f MiB received" % (bytes / 1048576.0)
			return message
	return "Checking required server content…"

func show_sync_wait() -> void:
	# Only the first authoritative lobby receipt can enable Cancel.
	if is_instance_valid(native_chooser) and native_chooser.visible: native_chooser.dismiss()
	if is_instance_valid(connect_status): connect_status.show_status()

func sync_native() -> void:
	if selecting_character() and native_catalog != null: _refresh_chooser()

func selected_local_row() -> Dictionary:
	for row in state.get("choices",[]):
		if row.key==state.get("selected"):
			var value: Dictionary=row.duplicate(true); value.isDM=local_catalog.values.get(row.key,{}).get("isDM",false); return value
	return {}

func delete_reason() -> String:
	if not can_select() or not native_selection.is_empty(): return "Select an available local character first."
	var visible_keys: Array = native_chooser.row_keys if is_instance_valid(native_chooser) else []
	if not visible_keys.has(state.get("selected")): return "Select a visible local character first."
	var reason:=preload("res://systems/native_data/local_character_mutation.gd").reason(selected_local_row(),local_catalog.roots)
	if not reason.is_empty(): return reason
	if is_instance_valid(confirmation) and not confirmation.failure.is_empty(): return "The original confirmation dialog is unavailable: "+confirmation.failure
	return "" if is_instance_valid(confirmation) and native_catalog != null else "Preparing character selection."

func begin_delete() -> void:
	if not delete_reason().is_empty(): return
	delete_serial+=1
	local_notice=""
	var row:=selected_local_row().duplicate(true)
	var visible_keys: Array=native_chooser.row_keys
	delete_lease={"connection":connection,"key":str(row.key),"row":row,"requestId":delete_serial,"index":visible_keys.find(row.key)}
	if not confirmation.ask(0x2910,0x42,0x43,[connection,delete_serial,str(row.key),str(row.nativeFile.sha256)]): delete_lease={}
	sync_native()

func confirm_delete(result: int,capture: Array) -> void:
	if delete_lease.is_empty(): return
	var lease: Dictionary=delete_lease
	if capture!=[lease.connection,lease.requestId,lease.key,str(lease.row.nativeFile.sha256)] or connection!=int(lease.connection) or state.get("selected")!=lease.key or not state.get("canSelect",false) or not _chooser_active(): delete_lease={}; sync_native(); return
	if not preload("res://systems/native_data/local_character_mutation.gd").accepted(result): delete_lease={}; sync_native(); return
	var removed:=preload("res://systems/native_data/local_character_mutation.gd").remove(lease.row,local_catalog.roots)
	if not removed.success: local_notice=str(removed.error); delete_lease={}; sync_native(); return
	if removed.get("dismissInstalled",false): local_notice="Installed character hidden from this list; original game files were not deleted."
	post_delete_index=int(lease.index); delete_lease.refreshing=true
	_send({"kind":"lobby-local-refresh","key":lease.key,"sha256":str(lease.row.nativeFile.sha256),"requestId":int(lease.requestId),"dismissInstalled":bool(removed.get("dismissInstalled",false))})

func settle_local_delete() -> void:
	if not delete_lease.is_empty():
		var ack: Variant=state.get("localRefreshAck")
		if not ack is Dictionary or ack.get("connection")!=connection or ack.get("requestId")!=delete_lease.requestId or ack.get("key")!=delete_lease.key: return
		if ack.get("accepted",true)==false: local_notice=str(state.get("error","The local character list could not be refreshed.")); post_delete_index=-1
		delete_lease={}
		if post_delete_index<0:
			_refresh_chooser()
			return
	if post_delete_index<0 or not can_select() or not local_catalog.ready(): return
	if not is_instance_valid(native_chooser): return
	var visible_keys: Array=native_chooser.row_keys
	var index:=preload("res://systems/native_data/local_character_mutation.gd").next_selection(post_delete_index,visible_keys.size()); post_delete_index=-1
	native_chooser.automatic_selection={}
	if index>=0:
		var notice:=local_notice; choose_native(str(visible_keys[index])); local_notice=notice

func choose_native(key: String,activate: bool=false) -> void:
	if not can_select() or not keys.has(key) or not _chooser_active(): return
	if not native_chooser.row_keys.has(key): return
	local_notice=""
	if not native_selection.is_empty() and native_selection.key==key:
		if activate: native_selection.activate=true
		return
	if activate and state.get("selected")==key and native_selection.is_empty(): _play(); return
	native_serial+=1; native_selection={"connection":connection,"key":key,"requestId":native_serial,"activate":activate}
	_send({"kind":"lobby-choose","key":key,"requestId":native_serial})
	_refresh_chooser()

func finish_native_selection() -> void:
	if native_selection.is_empty(): return
	if native_selection.connection!=connection or not _chooser_active() or not state.get("canSelect",false) or not keys.has(native_selection.key): native_selection.clear(); return
	var ack: Variant=state.get("selectionAck")
	if not ack is Dictionary or ack.get("requestId")!=native_selection.requestId: return
	var activate: bool=native_selection.activate and ack.get("key")==native_selection.key and state.get("selected")==native_selection.key
	native_selection.clear()
	_refresh_chooser()
	if activate: _play()

func close_native() -> void:
	if is_instance_valid(connect_status): connect_status.dismiss()
	delete_lease={}; post_delete_index=-1; local_notice=""
	if is_instance_valid(confirmation): confirmation.close(); confirmation.queue_free()
	confirmation=null
	native_selection.clear()
	if is_instance_valid(native_preview): native_preview.observe(connection,null,null,false)
	if is_instance_valid(native_chooser):
		native_chooser.dismiss()
		if native_catalog != null: native_chooser.bind_data(null, null, "")
	native_catalog = null
	keys.clear()

func save_last_seen(actor: Dictionary) -> bool:
	if appearance_connection!=connection or appearance_identity.is_empty(): return false
	var saved: bool=appearance_cache.save_seen(appearance_identity,actor); appearance_identity=[]; appearance_connection=-1; return saved

func _exit_tree() -> void:
	close_native()
	if is_instance_valid(local_catalog): local_catalog.close()
	if is_instance_valid(native_preview): native_preview.close()

func _auto() -> void:
	# Bounded integration tests use the same native UI requests as a player.
	if state.get("canJoin", false) and last_auto_join == -1:
		last_auto_join = connection
		_send({"kind": "lobby-join"})
	elif state.get("canSelect", false) and last_auto_choose != connection:
		var index := keys.find(preferred_auto_key)
		if index >= 0:
			last_auto_choose = connection
			_choose(index)
	elif state.get("canSelect", false) and state.get("selected") == preferred_auto_key and state.get("preview") != null and last_auto_play != connection:
		last_auto_play = connection
		_play()

func configure_preview(directory: String) -> void: native_preview.configure(directory)

func needs_local_metadata() -> bool: return state.get("choices",[]).any(func(row):return row.get("source")!="server" and row.get("nativeFile") is Dictionary)

func failure_text(text_owner=null) -> String:
	var rejection: Variant=state.get("characterRejection")
	if text_owner!=null and rejection is Dictionary and (rejection.get("strRef") is float or rejection.get("strRef") is int):
		var resolved: String=text_owner.raw(rejection)
		if not resolved.is_empty(): return resolved
	return str(state.get("error",""))

func can_select() -> bool:
	if not delete_lease.is_empty(): return false
	if not state.get("canSelect",false) or not local_catalog.ready(): return false
	if needs_local_metadata():
		if native_catalog == null: return false
		var source_text = native_chooser.text_owner if is_instance_valid(native_chooser) else null
		if source_text==null or not source_text.tables.has("pregen"): return false
	return true

func catalog_choices(text) -> Array:
	var result: Array=[]
	for row in state.get("choices",[]):
		var item: Dictionary=row.duplicate(true)
		if row.get("source")!="server" and row.get("nativeFile") is Dictionary:
			if not local_catalog.ready() or not local_catalog.values.has(row.key): continue
			item.merge(local_catalog.values[row.key],true)
			item.pregenerated=preload("res://systems/native_data/local_character_metadata.gd").pregenerated(str(row.get("catalogStem","")),text.tables.get("pregen",{}))
			for field in ["firstName","lastName"]: item[field]=preload("res://systems/native_data/character_preview.gd").localized(item[field],int(text.base.language),0)
			item.label=text.name(item,-1)
			var ordinal: int=preload("res://systems/native_data/local_character_metadata.gd").ordinal(str(row.get("catalogStem",""))) if row.source!="vault" else 0
			if ordinal>0: item.label+=" ("+str(ordinal)+")"
		elif row.has("firstName") or row.has("lastName"):
			for field in ["firstName","lastName"]:
				if item.get(field) is Dictionary and item[field].has("entries"): item[field]=preload("res://systems/native_data/character_preview.gd").localized(item[field],int(text.base.language),0)
			item.label=text.name(item,-1)
		result.append(item)
	return result

func record_preview() -> Variant:
	var source: Variant=state.get("preview")
	return native_preview.value if source is Dictionary and source.get("format","")=="native-bic-file-v1" else source

func blocks_pointer(_point: Vector2) -> bool:
	return lobby_visible()
