extends Node

const CxPreMain=preload("res://tools/alloy/cx_pre_main.gd")
const CxBrowser=preload("res://tools/alloy/cx_browser_dialog.gd")
const CxDetails=preload("res://tools/alloy/cx_server_details.gd")
const CxList=preload("res://tools/alloy/cx_server_list.gd")
var _player_name:=""
var _endpoint_draft: Dictionary={}
var _status:=""

signal request(message: Dictionary)
signal closed
signal login_profiles_requested
var connection := 0:
	set(value):
		if value!=connection and native_browser is CxList:
			native_browser.dismiss()
			selection_pending.clear()
		if value!=connection and entry_menu is CxPreMain: entry_menu.dismiss()
		if value!=connection and password_dialog is CxBrowser: _dismiss_password()
		if value!=connection and filter_dialog is CxBrowser:
			filter_dialog.dismiss()
			filter_pending=false
		if value!=connection and details_dialog is CxDetails:
			details_wanted=false
			details_pending=false
			details_dialog.dismiss()
		if value!=connection and direct_dialog is CxBrowser and direct_dialog.visible:
			direct_dialog.dismiss()
			entry_stage=direct_return
		if value!=connection and profile_dialog is CxBrowser:
			profile_dialog.dismiss()
			profile_capture.clear()
			pending_direct=false
		connection=value
var view_id := -1
var catalog
var text
var state: Dictionary = {}
var entries: Dictionary = {}
var selected := -1
var wanted := false
var join_handoff_pending:=false
var loaded_draft := false
var direct_dialog
var profile_dialog
var profile_capture: Array=[]
var profile_first:=false
var entry_menu
var modal_active:=false:
	set(value):
		if value==modal_active: return
		modal_active=value
		if is_instance_valid(entry_menu): entry_menu.cancel_input()
var entry_context:=false
var entry_stage:="browser"
var direct_return:="browser"
var profile_return:="browser"
var pending_direct:=false
var return_to_main:=false
var filter_dialog
var filter_pending:=false
var native_browser
var details_pending:=false
var details_wanted:=false
var details_dialog
var password_dialog
var password_entry:=-1
var _password_endpoint: Array=[]
var selection_pending: Dictionary={}
var last_list_tab:="Internet"
var login_profile_signature:=""
var opening_failed := false
const OPEN_FAILURE := "Unable to load the multiplayer browser. Check your saved server list and settings."

func configure_native(source_text,source_catalog,_cache_path: String,button_sound: Callable,renderer) -> void:
	if is_instance_valid(direct_dialog): return
	catalog=source_catalog
	text=source_text
	direct_dialog=CxBrowser.new()
	add_child(direct_dialog)
	direct_dialog.configure(self,renderer)
	if button_sound.is_valid(): direct_dialog.button_sound_requested.connect(button_sound)
	direct_dialog.confirmed.connect(confirm_direct); direct_dialog.canceled.connect(return_direct)
	profile_dialog=CxBrowser.new()
	add_child(profile_dialog)
	profile_dialog.configure(self,renderer,CxBrowser.PROFILE)
	if button_sound.is_valid(): profile_dialog.button_sound_requested.connect(button_sound)
	profile_dialog.profile_confirmed.connect(confirm_profile)
	profile_dialog.login_profiles_requested.connect(func():login_profiles_requested.emit())
	profile_dialog.canceled.connect(func():
		if profile_first: close()
		elif wanted and profile_return=="direct": return_direct()
		elif wanted: entry_stage=profile_return; refresh_entry())
	profile_dialog.external_notice_closed.connect(func():
		if opening_failed: close()
		else: refresh_entry())
	entry_menu=CxPreMain.new()
	add_child(entry_menu)
	entry_menu.configure_multiplayer(self,renderer)
	entry_menu.action_requested.connect(entry_action)
	if button_sound.is_valid(): entry_menu.button_sound_requested.connect(button_sound)
	filter_dialog=CxBrowser.new()
	add_child(filter_dialog)
	filter_dialog.configure(self,renderer,CxBrowser.FILTERS)
	if button_sound.is_valid(): filter_dialog.button_sound_requested.connect(button_sound)
	filter_dialog.filters_confirmed.connect(confirm_filters)
	filter_dialog.canceled.connect(refresh_entry)
	native_browser=CxList.new()
	add_child(native_browser)
	native_browser.configure_list(self,renderer)
	if button_sound.is_valid(): native_browser.button_sound_requested.connect(button_sound)
	native_browser.action_requested.connect(native_browser_action)
	details_dialog=CxDetails.new()
	add_child(details_dialog)
	details_dialog.configure(self,renderer,CxDetails.SERVER_DETAILS)
	if button_sound.is_valid(): details_dialog.button_sound_requested.connect(button_sound)
	details_dialog.action_requested.connect(details_action)
	password_dialog=CxBrowser.new()
	add_child(password_dialog)
	password_dialog.configure(self,renderer,CxBrowser.PLAYER_PASSWORD)
	if button_sound.is_valid(): password_dialog.button_sound_requested.connect(button_sound)
	password_dialog.password_confirmed.connect(confirm_password)
	password_dialog.canceled.connect(func(): _forget_password(); refresh_entry())
	if opening_failed: profile_notice(OPEN_FAILURE)
	refresh_entry()
	if wanted and profile_first and view_id>=0: open_profile()

func profile_notice(message: String) -> void:
	if not is_instance_valid(profile_dialog) or not profile_dialog.art_ready(): return
	profile_dialog.open_external_notice(message,[connection,view_id])
	refresh_entry()

func open_details() -> void:
	if not wanted or state.get("busy",false) or selected<0 or not is_instance_valid(details_dialog): return
	if not details_dialog.art_ready(): return
	var row: Dictionary=entries.get(selected,{})
	if not entry_context or entry_stage!="browser" or join_handoff_pending or modal_active \
			or view_id<0 or not row.get("selected",false) or not row.get("allowed",false): return
	details_wanted=true; details_pending=true
	_inspect(); refresh_entry()

func _close_details() -> void:
	details_wanted=false; details_dialog.dismiss()
	if details_pending and state.get("busy",false): _send("cancel-inspect")
	details_pending=false; refresh_entry()

func details_action(operation: String,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id]: return
	if password_dialog is CxBrowser and password_dialog.visible: return
	if not is_instance_valid(details_dialog) or not details_dialog.allows(operation,capture): return
	if operation=="close":
		_close_details(); return
	if state.get("busy",false): return
	if operation=="join": _join()
	elif operation in ["next","previous"]: details_pending=true; _send("details-step",{"direction":1 if operation=="next" else -1})
	refresh_entry()

func _forget_password() -> void:
	password_entry=-1
	_password_endpoint.clear()

func _dismiss_password() -> void:
	_forget_password()
	if is_instance_valid(password_dialog): password_dialog.dismiss()

# Row IDs are local to one browser view. Never carry a masked document
# across a new selection, another endpoint or withdrawn join permission.
func password_current(capture: Array) -> bool:
	if not wanted or not is_inside_tree() or not entry_context or entry_stage!="browser" or profile_first or join_handoff_pending: return false
	if view_id<0 or capture!=[connection,view_id] or selected<0 or selected!=password_entry: return false
	if state.get("kind")!="browser-view" or int(state.get("connection",-1))!=connection or int(state.get("viewId",-1))!=view_id: return false
	if state.get("tab") not in ["Internet","History","Favorites"] or state.get("busy",false) or not state.get("canJoin",false): return false
	if profile_dialog.visible or direct_dialog.visible or filter_dialog.visible: return false
	var row: Dictionary=entries.get(selected,{})
	return row.get("selected",false) and row.get("allowed",false) and row.get("passwordRequired",false) \
			and int(row.get("entryId",-1))==password_entry and not str(row.get("host","")).is_empty() \
			and int(row.get("port",0))>0 and _password_endpoint==[row.host,int(row.port)]

func confirm_password(password: String,capture: Array) -> void:
	if not is_instance_valid(password_dialog): return
	if not password_dialog.is_visible_in_tree() or capture!=password_dialog.scope or password.length()>255: return
	submit_selected_join(password)

func native_browser_action(operation: String,fields: Dictionary,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id]: return
	if not is_instance_valid(native_browser) or not native_browser.input_allowed(): return
	if details_wanted or modal_active: return
	# A list's retained keyboard focus cannot navigate underneath a modal.
	for dialog in [details_dialog,password_dialog,profile_dialog,direct_dialog,filter_dialog]:
		if is_instance_valid(dialog) and dialog.visible: return
	if operation=="back": back(); return
	if operation=="select":
		if not entries.has(int(fields.get("entryId",-1))): return
		var activate: bool=fields.get("activate",false)
		if state.get("busy",false):
			if activate and selection_pending.get("capture",[])==capture and selection_pending.get("entryId",-1)==int(fields.entryId): selection_pending.activate=true
		elif activate and selected==int(fields.entryId): _join()
		else: start_selection("select",{"entryId":int(fields.entryId)},activate)
		refresh_entry(); return
	if operation=="activate-current":
		if state.get("busy",false):
			if selection_pending.get("capture",[])==capture: selection_pending.activate=true
		else: _join()
		refresh_entry(); return
	if state.get("busy",false): return
	match operation:
		"profiles": login_profiles_requested.emit()
		"tab": _tab(str(fields.tab))
		"direct": open_direct()
		"filters": open_filters()
		"selection-step": start_selection(operation,fields,false)
		"page","sort-column","refresh","game-type": _send(operation,fields)
		"visibility": _send("filter",{"filter":state.get("filter",""),"sort":state.get("sort","Players"),"filters":fields.filters})
		"favorite":
			if selected>=0: _send("favorite",{"direct":false,"entryId":selected,"on":fields.on})
		"inspect":
			if selected>=0: open_details()
		"join": _join()
	refresh_entry()

func start_selection(operation: String,fields: Dictionary,activate: bool) -> void:
	selection_pending={"capture":[connection,view_id],"tab":state.get("tab",""),"entryId":int(fields.get("entryId",-1)),"activate":activate,"endpoint":{}}
	if operation=="select":
		var row: Dictionary=entries[int(fields.entryId)]; selection_pending.endpoint={"host":row.host,"port":row.port}
	_send(operation,fields)

func finish_selection(message: Dictionary) -> void:
	if selection_pending.is_empty() or message.get("busy",false) or view_id<=int(selection_pending.capture[1]): return
	var pending:=selection_pending.duplicate(true); selection_pending.clear()
	if not pending.activate or not wanted or not entry_context or entry_stage!="browser" or pending.capture[0]!=connection or pending.tab!=state.get("tab","") or selected<0: return
	var ack: Dictionary=message.get("selectionAck",{}) if message.get("selectionAck") is Dictionary else {}
	var row: Dictionary=entries.get(selected,{})
	if int(ack.get("requestViewId",-1))!=int(pending.capture[1]) or str(ack.get("host",""))!=str(row.get("host","")) or int(ack.get("port",-1))!=int(row.get("port",0)): return
	if not pending.endpoint.is_empty() and (pending.endpoint.host!=row.get("host") or int(pending.endpoint.port)!=int(row.get("port",0))): return
	for dialog in [details_dialog,password_dialog,profile_dialog,direct_dialog,filter_dialog]:
		if is_instance_valid(dialog) and dialog.visible: return
	_join(); refresh_entry()

func browser_visible() -> bool:
	return is_instance_valid(native_browser) and native_browser.visible

func player_name() -> String:
	return _player_name

func _set_player_name(value: String) -> void:
	_player_name=value

func set_direct_endpoint(host: String,port: int) -> void:
	_endpoint_draft={"host":host,"port":port}

func status_text() -> String:
	return _status

func _set_status(value: String) -> void:
	_status=value

func filters_current(capture: Array) -> bool:
	return is_inside_tree() and wanted and view_id>=0 and capture==[connection,view_id] and entry_stage=="browser" \
			and state.get("kind")=="browser-view" and int(state.get("connection",-1))==connection \
			and int(state.get("viewId",-1))==view_id and state.get("tab")=="Internet" \
			and not state.get("busy",false) and not filter_pending and not join_handoff_pending \
			and not details_wanted and not profile_first \
			and not direct_dialog.visible and not profile_dialog.visible and not password_dialog.visible

func open_filters() -> void:
	if not wanted or view_id<0 or state.get("busy",false) or state.get("tab","")!="Internet" or not is_instance_valid(filter_dialog): return
	if not filter_dialog.art_ready(): return
	if filter_dialog.visible or is_instance_valid(direct_dialog) and direct_dialog.visible or is_instance_valid(profile_dialog) and profile_dialog.visible: return
	if filter_dialog.open_filters(state.get("advancedFilters",{}),[connection,view_id]): refresh_entry()

func confirm_filters(values: Dictionary,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id] or state.get("busy",false): return
	if not is_instance_valid(filter_dialog): return
	if not filter_dialog.is_visible_in_tree() or filter_dialog.scope!=capture: return
	filter_dialog.dismiss()
	filter_pending=true; _send("advanced-filter",{"values":values}); refresh_entry()

func open_profile(destination: String="") -> void:
	if not wanted or view_id<0 or state.get("busy",false) or not is_instance_valid(profile_dialog): return
	if not profile_dialog.art_ready(): return
	if profile_dialog.visible or join_handoff_pending: return
	profile_return=entry_stage if destination.is_empty() else destination
	if is_instance_valid(direct_dialog): direct_dialog.dismiss()
	if profile_dialog.open_profile(player_name(),[connection,view_id]):
		refresh_entry()

func confirm_profile(player_name: String,save_default: bool,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id] or state.get("busy",false): return
	profile_capture=capture.duplicate(); _send("profile",{"values":{"name":player_name,"saveDefault":save_default}})

func profile_result(message: Dictionary) -> void:
	if not wanted or profile_capture!=[connection,int(message.get("requestViewId",-1))] or not is_instance_valid(profile_dialog) or not profile_dialog.pending: return
	profile_capture.clear(); profile_dialog.set_pending(false)
	if message.get("accepted",false):
		_set_player_name(str(message.name)); profile_dialog.dismiss(); profile_first=false
		if profile_return=="direct": pending_direct=true
		else: entry_stage=profile_return
		refresh_entry()
	else: profile_dialog.show_notice(0,str(message.get("text","Profile could not be saved")))

func open_direct() -> void:
	if not wanted or view_id<0 or state.get("busy",false) or not state.get("canJoin",false) or not is_instance_valid(direct_dialog): return
	if join_handoff_pending or direct_dialog.visible or modal_active: return
	if is_instance_valid(profile_dialog) and profile_dialog.visible: return
	if player_name().is_empty() and is_instance_valid(profile_dialog):
		direct_return=entry_stage
		open_profile("direct")
		return
	if not direct_dialog.art_ready(): return
	var endpoint:=_endpoint()
	var address:=str(endpoint.host)+(":"+str(int(endpoint.port)) if int(endpoint.port)!=5121 else "")
	direct_return=entry_stage
	if direct_dialog.open(address,"",[connection,view_id]):
		entry_stage="direct"; refresh_entry()

func return_direct() -> void:
	if wanted: entry_stage=direct_return; refresh_entry()

func entry_requested() -> bool:
	if profile_dialog is CxBrowser and profile_dialog.visible: return false
	return wanted and not join_handoff_pending and entry_context and not profile_first \
		and (entry_stage=="entry" or entry_stage=="direct" and direct_return=="entry")

func entry_current(owner_connection: int,owner_view: int) -> bool:
	return entry_requested() and is_inside_tree() and owner_view>=0 and owner_view==view_id and owner_connection==connection \
		and state.get("kind","")=="browser-view" and int(state.get("connection",-1))==connection \
		and int(state.get("viewId",-1))==view_id

func entry_input_allowed() -> bool:
	return entry_stage=="entry" and not state.get("busy",false) and not modal_active and not profile_dialog.visible

func entry_hint(tag: String) -> String:
	match tag:
		"lanjoinbutton": return "LAN discovery is not implemented yet."
		"newbutton","loadbutton": return "Hosting a new or saved game is not implemented yet."
	return ""

func entry_action(tag: String) -> void:
	if not wanted or not entry_context or entry_stage!="entry" or state.get("busy",false): return
	if not is_instance_valid(entry_menu) or not entry_menu.button_admitted(tag): return
	match tag:
		"dirconnectbutton": open_direct()
		"intjoinbutton": entry_stage="browser"; entry_menu.dismiss(); _tab("Internet"); refresh_entry()
		"cancelbutton": close()

func refresh_entry() -> void:
	if filter_dialog is CxBrowser and filter_dialog.visible and not filters_current(filter_dialog.scope):
		filter_dialog.dismiss()
	if password_dialog is CxBrowser and password_dialog.visible and not password_current(password_dialog.scope):
		_dismiss_password()
	if is_instance_valid(entry_menu):
		var ready: bool=not state.get("busy",false)
		var available:={"newbutton":false,"loadbutton":false,"intjoinbutton":ready,"lanjoinbutton":false,"dirconnectbutton":ready and state.get("canJoin",false) and is_instance_valid(direct_dialog) and direct_dialog.art_ready(),"cancelbutton":ready}
		entry_menu.set_context(view_id,available,entry_current(connection,view_id))
		if not entry_input_allowed(): entry_menu.cancel_input()
	var upper_modal: bool=is_instance_valid(profile_dialog) and profile_dialog.visible or is_instance_valid(direct_dialog) and direct_dialog.visible or is_instance_valid(filter_dialog) and filter_dialog.visible or is_instance_valid(password_dialog) and password_dialog.visible
	if is_instance_valid(details_dialog):
		if details_wanted and wanted and not join_handoff_pending and not upper_modal and details_dialog.art_ready():
			if not details_dialog.present(state):
				details_wanted=false
				details_dialog.dismiss()
		elif details_dialog.visible: details_dialog.dismiss()
	modal_active=upper_modal or is_instance_valid(details_dialog) and details_dialog.visible
	if modal_active: selection_pending.clear()
	if not is_instance_valid(native_browser): return
	if entry_context and wanted and not join_handoff_pending and not profile_first and native_browser.art_ready() \
			and state.get("tab") in ["Internet","History","Favorites"] and not modal_active and not details_wanted \
			and entry_stage=="browser" and view_id>=0 \
			and int(state.get("viewId",-1))==view_id and int(state.get("connection",-1))==connection:
		native_browser.set_view(state)
	elif native_browser.visible: native_browser.dismiss()

func back() -> void:
	if entry_context and entry_stage=="browser":
		entry_stage="entry"; clear_secrets()
		if view_id>=0: _send("return-menu")
		refresh_entry()
	else: close()

func confirm_direct(address: String,password: String,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id] or state.get("busy",false) or not state.get("canJoin",false): return
	var endpoint: Dictionary=preload("res://systems/native_data/connection_dialog_layout.gd").endpoint(address)
	var error:=""
	if int(endpoint.port)<1 or int(endpoint.port)>65535: error="Enter a server UDP port from 1 to 65535."
	elif str(endpoint.host).length()>255: error="The server address is too long."
	elif password.length()>255: error="The server password is too long."
	elif player_name().is_empty() or player_name().length()>64: error="Choose a valid player name before connecting."
	if not error.is_empty():
		_set_status(error); entry_stage=direct_return
		profile_notice(error)
		refresh_entry(); return
	set_direct_endpoint(str(endpoint.host),int(endpoint.port))
	var values:=endpoint.duplicate(); values.merge({"name":player_name(),"password":password,"cdKey":""},true)
	begin_join_handoff(); _send("join",{"direct":true,"entryId":-1,"values":values}); clear_secrets(); _set_status("Connecting…")

func escape() -> bool:
	if not wanted: return false
	if is_instance_valid(profile_dialog) and profile_dialog.visible: profile_dialog.escape_profile()
	elif is_instance_valid(password_dialog) and password_dialog.visible: _dismiss_password(); refresh_entry()
	elif is_instance_valid(details_dialog) and details_dialog.visible: _close_details()
	elif is_instance_valid(filter_dialog) and filter_dialog.visible: filter_dialog.dismiss(); refresh_entry()
	elif is_instance_valid(direct_dialog) and direct_dialog.visible: direct_dialog.dismiss(); return_direct()
	else: back()
	return true

func close_native() -> void:
	if is_instance_valid(direct_dialog): direct_dialog.close()
	if is_instance_valid(profile_dialog): profile_dialog.close()
	if is_instance_valid(entry_menu): entry_menu.close()
	text=null
	catalog=null
	if is_instance_valid(filter_dialog): filter_dialog.close()
	if is_instance_valid(native_browser): native_browser.close()
	if is_instance_valid(details_dialog): details_dialog.close()
	_forget_password()
	if is_instance_valid(password_dialog): password_dialog.close()

func open_list() -> void:
	open(false,last_list_tab)

func open(ask_profile: bool=false,list_tab: String="") -> void:
	var list_page:=list_tab in ["Internet","History","Favorites"]
	wanted=true
	join_handoff_pending=false
	entry_context=true
	entry_stage="browser" if list_page else "entry"
	profile_return=entry_stage
	return_to_main=false
	profile_first=ask_profile
	view_id=-1
	loaded_draft=false
	clear_secrets()
	_set_status("Reading saved servers…")
	refresh_entry()
	_send("open",{"listTab":list_tab} if list_page else {})

func clear_secrets() -> void:
	opening_failed=false
	selection_pending.clear()
	if is_instance_valid(direct_dialog): direct_dialog.dismiss()
	if is_instance_valid(profile_dialog): profile_dialog.dismiss()
	if is_instance_valid(entry_menu): entry_menu.dismiss()
	if is_instance_valid(filter_dialog): filter_dialog.dismiss()
	filter_pending=false
	if is_instance_valid(native_browser): native_browser.dismiss()
	details_pending=false
	details_wanted=false
	if is_instance_valid(details_dialog): details_dialog.dismiss()
	_dismiss_password()
	profile_capture.clear()
	pending_direct=false
	modal_active=false

func reset(value: int) -> void:
	connection = value; wanted = false; join_handoff_pending=false; loaded_draft = false; view_id = -1; state = {}; entries.clear(); selected = -1; clear_secrets()
	refresh_entry()

func close() -> void:
	return_to_main=entry_context or profile_first; wanted = false; join_handoff_pending=false; clear_secrets()
	_send("close",{"leaveMultiplayer":entry_context}); closed.emit()

func _send(operation: String, fields: Dictionary = {}) -> void:
	if operation not in ["select","selection-step"]: selection_pending.clear()
	var message := {"kind":"browser-input", "connection":connection, "viewId":view_id, "operation":operation}; message.merge(fields, true)
	if operation not in ["open", "close"]: state["busy"] = true
	request.emit(message)

func _tab(tab: String) -> void:
	if view_id >= 0 and not state.get("busy", false): _send("tab", {"tab":tab,"sourcePage":entry_context})

func _endpoint() -> Dictionary:
	return _endpoint_draft.duplicate()

func _selection() -> Dictionary:
	var direct: bool = state.get("tab", "Direct") == "Direct"
	return {"direct":direct, "entryId":selected, "values":_endpoint() if direct else {}}

func _inspect() -> void:
	if not _available_row(): return
	_send("inspect", _selection())

func _available_row() -> bool:
	var row: Dictionary=entries.get(selected,{})
	return wanted and entry_context and entry_stage=="browser" and not join_handoff_pending \
			and int(state.get("connection",-1))==connection and int(state.get("viewId",-1))==view_id \
			and not state.get("busy",false) and selected>=0 and row.get("selected",false) and row.get("allowed",false)

func _join() -> void:
	if not _available_row() or not state.get("canJoin",false): return
	if password_dialog is CxBrowser and password_dialog.visible: return
	if state.get("tab","Direct")=="Direct" and is_instance_valid(direct_dialog): open_direct(); return
	if entry_context and entries.get(selected,{}).get("passwordRequired",false):
		if is_instance_valid(password_dialog) and password_dialog.art_ready():
			password_entry=selected
			var row: Dictionary=entries[selected]
			_password_endpoint=[row.get("host",""),int(row.get("port",0))]
			if not password_dialog.open_password([connection,view_id]): _forget_password()
			refresh_entry()
		return
	submit_selected_join("")

func submit_selected_join(password: String) -> void:
	var fields := _selection(); fields.values.merge({"name":player_name(), "password":password, "cdKey":""}, true)
	begin_join_handoff(); _send("join", fields); clear_secrets(); _set_status("Connecting…")

func begin_join_handoff() -> void:
	join_handoff_pending=true
	if password_dialog is CxBrowser: _forget_password()
	if profile_dialog is CxBrowser:
		profile_dialog.dismiss()
		profile_capture.clear()
		pending_direct=false
	if filter_dialog is CxBrowser: filter_dialog.dismiss()
	for dialog in [password_dialog,details_dialog,direct_dialog]:
		if dialog is CxBrowser: dialog.dismiss()
	refresh_entry()

func receive(message: Dictionary) -> void:
	if int(message.get("connection", -1)) != connection: return
	if message.kind=="browser-profile-result": profile_result(message); return
	if message.kind == "browser-closed": wanted = false; join_handoff_pending=false; clear_secrets(); refresh_entry(); return
	if message.kind == "browser-notice":
		var failed_open := wanted and view_id<0 and not join_handoff_pending
		join_handoff_pending=false
		clear_secrets()
		opening_failed=failed_open
		_set_status(OPEN_FAILURE if failed_open else str(message.text))
		if failed_open: profile_notice(OPEN_FAILURE)
		refresh_entry()
		return
	if message.kind != "browser-view" or not wanted and not message.get("reopen", false): return
	if int(message.viewId)<view_id: return
	if opening_failed: clear_secrets()
	if not message.get("busy",false): join_handoff_pending=false
	wanted = true; state = message.duplicate(true); view_id = int(message.viewId)
	if entry_context and str(message.get("tab","")) in ["Internet","History","Favorites"]: last_list_tab=str(message.tab)
	if is_instance_valid(password_dialog) and password_dialog.visible and password_dialog.scope!=[connection,view_id]: _dismiss_password()
	if details_wanted and message.has("detailsPosition") and int(message.detailsPosition.get("index",-1))<0: details_wanted=false
	if is_instance_valid(filter_dialog) and filter_dialog.visible and filter_dialog.scope!=[connection,view_id]: filter_dialog.dismiss()
	if entry_context and message.get("hasSessionProfile",false): profile_first=false
	if is_instance_valid(direct_dialog) and direct_dialog.visible and (direct_dialog.scope!=[connection,view_id]
			or message.get("busy",false) or not message.get("canJoin",false)):
		direct_dialog.dismiss(); entry_stage=direct_return
	if is_instance_valid(profile_dialog) and profile_dialog.visible and profile_dialog.scope!=[connection,view_id]:
		profile_dialog.refresh_scope([connection,view_id])
	if not loaded_draft:
		var draft: Dictionary = message.get("direct", {})
		set_direct_endpoint(str(draft.get("host", "127.0.0.1")),int(draft.get("port", 5121)))
		_set_player_name(str(draft.get("name", ""))); loaded_draft = true
	var profile_signature:=JSON.stringify(message.get("activeLoginProfile"))
	if profile_signature!=login_profile_signature:
		if password_dialog is CxBrowser: _dismiss_password()
		if direct_dialog is CxBrowser and direct_dialog.visible:
			direct_dialog.dismiss(); entry_stage=direct_return
		login_profile_signature=profile_signature; selection_pending.clear()
		_set_player_name(str(message.get("direct",{}).get("name",player_name())))
		if is_instance_valid(profile_dialog) and profile_dialog.visible and not profile_dialog.pending:
			profile_dialog.replace_name(player_name())
	entries.clear(); selected = -1
	for row in message.get("rows", []):
		var id := int(row.entryId); entries[id] = row
		if row.get("selected",false): selected=id
	var enabled: bool = not message.get("busy", false)
	_set_status(str(message.get("status", "")))
	if details_pending and enabled: details_pending=false
	if filter_pending and enabled:
		filter_pending=false
		if not status_text().is_empty(): profile_notice(status_text())
	if entry_context and entry_stage=="direct" and enabled and not status_text().is_empty() and not direct_dialog.visible:
		entry_stage="entry"
		if is_instance_valid(profile_dialog): profile_notice(status_text())
		else: entry_stage="browser"
	refresh_entry()
	if profile_first and is_instance_valid(profile_dialog) and profile_dialog.layout_ready and not profile_dialog.visible and not state.get("busy",false): open_profile()
	if pending_direct and not state.get("busy",false):
		pending_direct=false
		entry_stage=direct_return
		open_direct()
	refresh_entry()
	finish_selection(message)

func blocks_pointer(point: Vector2) -> bool:
	if modal_active: return true
	if is_instance_valid(entry_menu) and entry_menu.visible: return entry_menu.pick(point)>=0
	return is_instance_valid(native_browser) and native_browser.pick(point)>=0

func _exit_tree() -> void: close_native()
