extends CanvasLayer
const Numbers=preload("res://systems/native_data/browser_numbers.gd")
const CxPreMain=preload("res://tools/alloy/cx_pre_main.gd")
const CxBrowser=preload("res://tools/alloy/cx_browser_dialog.gd")
const CxDetails=preload("res://tools/alloy/cx_server_details.gd")
const CxList=preload("res://tools/alloy/cx_server_list.gd")
var fallback_list_builds:=0
var _alloy: bool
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
var panel: PanelContainer
var host_edit: LineEdit
var port_edit: SpinBox
var name_edit: LineEdit
var password_edit: LineEdit
var key_edit: LineEdit
var filter_edit: LineEdit
var sort_edit: OptionButton
var tab_buttons: Dictionary = {}
var filters: Dictionary = {}
var tree: Tree
var info: Label
var status: Label
var policy_label: Label
var paging: Label
var refresh_button: Button
var inspect_button: Button
var favorite_button: Button
var connect_button: Button
var previous_button: Button
var next_button: Button
var apply_button: Button
var entries: Dictionary = {}
var selected := -1
var wanted := false
var join_handoff_pending:=false
var loaded_draft := false
var direct_row: HBoxContainer
var list_box: VBoxContainer
var direct_dialog
var direct_button: Button
var profile_dialog
var profile_button: Button
var profile_capture: Array=[]
var profile_first:=false
var entry_menu
var modal_shield: Control
var entry_context:=false
var entry_stage:="browser"
var direct_return:="browser"
var profile_return:="browser"
var pending_direct:=false
var return_to_main:=false
var filter_dialog
var filter_button: Button
var filter_pending:=false
var native_browser
var details_pending:=false
var details_wanted:=false
var details_dialog
var password_dialog
var password_entry:=-1
var _password_endpoint: Array=[]
var details_shield: Control
var selection_pending: Dictionary={}
var last_list_tab:="Internet"
var login_profile_signature:=""
var cohort_notice: Label
var cohort_timer: Timer
var pending_dialog:=""
var deferred_profile_notice:=""
var deferred_profile_capture: Array=[]
var opening_failed := false
const OPEN_FAILURE := "Unable to load the multiplayer browser. Check your saved server list and settings."

func _init(alloy := false) -> void:
	_alloy=alloy

func _ready() -> void:
	layer = 25
	if _alloy: return
	var root := Control.new(); root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); root.mouse_filter = Control.MOUSE_FILTER_IGNORE; add_child(root)
	panel = PanelContainer.new(); root.add_child(panel)
	var style := StyleBoxFlat.new(); style.bg_color = Color("0b1110fa"); style.border_color = Color("b9a16b"); style.set_border_width_all(1); style.set_content_margin_all(16); panel.add_theme_stylebox_override("panel", style)
	var scroll := ScrollContainer.new(); scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; panel.add_child(scroll)
	var box := VBoxContainer.new(); box.size_flags_horizontal = Control.SIZE_EXPAND_FILL; box.add_theme_constant_override("separation", 8); scroll.add_child(box)
	var heading := Label.new(); heading.text = "Multiplayer · Servers"; heading.add_theme_font_size_override("font_size", 24); box.add_child(heading)
	policy_label = Label.new(); policy_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; box.add_child(policy_label)
	var tabs := HBoxContainer.new(); box.add_child(tabs)
	for tab in ["Direct", "Internet", "History", "Favorites"]:
		var button := _button(tab, _tab.bind(tab)); button.toggle_mode = true; tabs.add_child(button); tab_buttons[tab] = button
	direct_row = HBoxContainer.new(); box.add_child(direct_row)
	_label(direct_row, "Address"); host_edit = _edit(direct_row, 255, "127.0.0.1"); host_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(direct_row, "UDP port"); port_edit = SpinBox.new(); port_edit.min_value = 1; port_edit.max_value = 65535; port_edit.value = 5121; port_edit.allow_greater = false; direct_row.add_child(port_edit)
	list_box = VBoxContainer.new(); box.add_child(list_box)
	var search := HBoxContainer.new(); list_box.add_child(search); _label(search, "Filter"); filter_edit = _edit(search, 128, "Server, module or address"); filter_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sort_edit = OptionButton.new(); search.add_child(sort_edit)
	for item in ["Name", "Module", "Players", "Latency"]: sort_edit.add_item(item)
	apply_button = _button("Apply", _filter); search.add_child(apply_button); filter_edit.text_submitted.connect(func(_value): _filter())
	var filter_row := HBoxContainer.new(); list_box.add_child(filter_row)
	for definition in [["local", "Local vault"], ["server", "Server vault"], ["password", "Password protected"]]:
		var toggle := CheckBox.new(); toggle.text = definition[1]; toggle.button_pressed = true; toggle.focus_mode = Control.FOCUS_NONE; filter_row.add_child(toggle); filters[definition[0]] = toggle
	tree = Tree.new(); tree.hide_root = true; tree.columns = 7; tree.column_titles_visible = true; tree.custom_minimum_size.y = 190; tree.size_flags_vertical = Control.SIZE_EXPAND_FILL; list_box.add_child(tree)
	var titles := ["Server / address", "Module", "Players", "Levels", "Vault", "PW", "Ping"]
	for index in titles.size():
		tree.set_column_title(index, titles[index]); tree.set_column_expand(index, index < 2); tree.set_column_custom_minimum_width(index, 52 if index > 1 else 170)
	tree.item_selected.connect(_select); tree.item_activated.connect(_inspect)
	var pages := HBoxContainer.new(); list_box.add_child(pages); previous_button = _button("Previous", _page.bind(-1)); pages.add_child(previous_button); paging = Label.new(); paging.size_flags_horizontal = Control.SIZE_EXPAND_FILL; pages.add_child(paging); next_button = _button("Next", _page.bind(1)); pages.add_child(next_button)
	info = Label.new(); info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; info.custom_minimum_size.y = 70; box.add_child(info)
	var player := HBoxContainer.new(); box.add_child(player); _label(player, "Player name"); name_edit = _edit(player, 64, "Player name"); name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not _alloy:
		_label(player, "Server password"); password_edit = _edit(player, 255, "Optional"); password_edit.secret = true; password_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var key_row := HBoxContainer.new(); box.add_child(key_row); _label(key_row, "CD key"); key_edit = _edit(key_row, 41, "Leave blank to use the key saved in Options"); key_edit.secret = true; key_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status = Label.new(); status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; box.add_child(status)
	var buttons := HBoxContainer.new(); box.add_child(buttons); refresh_button = _button("Refresh", func(): _send("refresh")); buttons.add_child(refresh_button); inspect_button = _button("Server info", _inspect); buttons.add_child(inspect_button); favorite_button = _button("Toggle favorite", _favorite); buttons.add_child(favorite_button); connect_button = _button("Connect", _join); buttons.add_child(connect_button); buttons.add_child(_button("Back", back))
	direct_button=_button("Direct Connect",open_direct); buttons.add_child(direct_button); direct_button.hide()
	profile_button=_button("Player Name",open_profile); buttons.add_child(profile_button); profile_button.hide()
	filter_button=_button("Filters…",open_filters); buttons.add_child(filter_button); filter_button.hide()
	panel.hide(); get_viewport().size_changed.connect(place)

func configure_native(painter,text,catalog,cache_path: String,button_sound: Callable=Callable(),renderer=null) -> void:
	if is_instance_valid(direct_dialog): return
	var parent: Node=self if _alloy else panel.get_parent()
	if is_instance_valid(renderer):
		self.catalog=catalog
		self.text=text
		direct_dialog=CxBrowser.new()
		parent.add_child(direct_dialog)
		direct_dialog.configure(self,renderer)
		if button_sound.is_valid(): direct_dialog.button_sound_requested.connect(button_sound)
	else:
		direct_dialog=load("res://systems/native_direct_connect.gd").new(); panel.get_parent().add_child(direct_dialog)
		direct_dialog.configure(painter,text,catalog,cache_path)
		direct_dialog.prepared.connect(func():
			if wanted and state.get("kind","")=="browser-view": receive(state))
	direct_dialog.confirmed.connect(confirm_direct); direct_dialog.canceled.connect(return_direct)
	if not _alloy: direct_button.show(); direct_button.disabled=true
	if is_instance_valid(renderer):
		profile_dialog=CxBrowser.new()
		parent.add_child(profile_dialog)
		profile_dialog.configure(self,renderer,CxBrowser.PROFILE)
		if button_sound.is_valid(): profile_dialog.button_sound_requested.connect(button_sound)
	else:
		profile_dialog=load("res://systems/native_player_profile.gd").new()
		panel.get_parent().add_child(profile_dialog)
		profile_dialog.configure(painter,text,catalog,cache_path)
		profile_dialog.prepared.connect(func():
			if wanted and state.get("kind","")=="browser-view": receive(state))
	profile_dialog.profile_confirmed.connect(confirm_profile)
	profile_dialog.login_profiles_requested.connect(func():login_profiles_requested.emit())
	profile_dialog.canceled.connect(func():
		if profile_first: close()
		elif wanted and direct_dialog is CxBrowser and profile_return=="direct": return_direct()
		elif wanted: entry_stage=profile_return; refresh_entry())
	profile_dialog.external_notice_closed.connect(func():
		if opening_failed: close()
		else: refresh_entry())
	if not _alloy: profile_button.show(); profile_button.disabled=true
	if is_instance_valid(renderer):
		entry_menu=CxPreMain.new()
		parent.add_child(entry_menu)
		entry_menu.configure_multiplayer(self,renderer)
	else:
		entry_menu=load("res://systems/native_entry_menu_frame.gd").new()
		panel.get_parent().add_child(entry_menu)
		entry_menu.configure(painter,text,catalog,cache_path,"pre_multiplayer")
		entry_menu.prepared.connect(refresh_entry)
		entry_menu.artwork_ready.connect(refresh_entry)
	entry_menu.action_requested.connect(entry_action)
	if button_sound.is_valid(): entry_menu.button_sound_requested.connect(button_sound)
	if not entry_menu is CxPreMain: entry_menu.start()
	if is_instance_valid(renderer):
		filter_dialog=CxBrowser.new()
		parent.add_child(filter_dialog)
		filter_dialog.configure(self,renderer,CxBrowser.FILTERS)
		if button_sound.is_valid(): filter_dialog.button_sound_requested.connect(button_sound)
	else:
		filter_dialog=load("res://systems/native_server_filters.gd").new()
		panel.get_parent().add_child(filter_dialog)
		filter_dialog.configure(painter,text,catalog,cache_path)
		filter_dialog.prepared.connect(func():
			if wanted and state.get("kind","")=="browser-view": receive(state))
	filter_dialog.filters_confirmed.connect(confirm_filters)
	filter_dialog.canceled.connect(refresh_entry)
	modal_shield=Control.new(); parent.add_child(modal_shield); modal_shield.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); modal_shield.mouse_filter=Control.MOUSE_FILTER_STOP; modal_shield.hide()
	if entry_menu is CxPreMain: modal_shield.visibility_changed.connect(entry_menu.cancel_input)
	if is_instance_valid(renderer):
		native_browser=CxList.new()
		parent.add_child(native_browser)
		native_browser.configure_list(self,renderer)
		if button_sound.is_valid(): native_browser.button_sound_requested.connect(button_sound)
	else:
		filter_button.show(); filter_button.disabled=true
		native_browser=load("res://systems/native_server_browser.gd").new(); parent.add_child(native_browser); native_browser.configure(painter,text,catalog,cache_path); native_browser.prepared.connect(refresh_entry)
		parent.move_child(native_browser,1); parent.move_child(entry_menu,2); parent.move_child(modal_shield,3); parent.move_child(direct_dialog,4); parent.move_child(filter_dialog,5); parent.move_child(profile_dialog,6)
	native_browser.action_requested.connect(native_browser_action)
	if is_instance_valid(renderer):
		details_dialog=CxDetails.new()
		parent.add_child(details_dialog)
		details_dialog.configure(self,renderer,CxDetails.SERVER_DETAILS)
		if button_sound.is_valid(): details_dialog.button_sound_requested.connect(button_sound)
	else:
		details_dialog=load("res://systems/native_server_details.gd").new()
		parent.add_child(details_dialog)
		details_dialog.configure(painter,text,catalog,cache_path)
		details_dialog.prepared.connect(refresh_entry)
	details_dialog.action_requested.connect(details_action)
	if is_instance_valid(renderer):
		password_dialog=CxBrowser.new()
		parent.add_child(password_dialog)
		password_dialog.configure(self,renderer,CxBrowser.PLAYER_PASSWORD)
		if button_sound.is_valid(): password_dialog.button_sound_requested.connect(button_sound)
	else:
		password_dialog=load("res://systems/native_server_password.gd").new()
		parent.add_child(password_dialog)
		password_dialog.configure(painter,text,catalog,cache_path)
	password_dialog.password_confirmed.connect(confirm_password)
	password_dialog.canceled.connect(func(): _forget_password(); refresh_entry())
	if _alloy:
		if opening_failed: profile_notice(OPEN_FAILURE)
		refresh_entry()
		if wanted and profile_first and view_id>=0: open_profile()
		return
	parent.move_child(details_dialog,4)
	if not details_dialog is CxDetails:
		details_shield=Control.new(); parent.add_child(details_shield); details_shield.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT); details_shield.mouse_filter=Control.MOUSE_FILTER_STOP; details_shield.hide()
		parent.move_child(details_shield,5)
	var first_modal:=6 if is_instance_valid(details_shield) else 5
	parent.move_child(direct_dialog,first_modal); parent.move_child(filter_dialog,first_modal+1); parent.move_child(password_dialog,first_modal+2); parent.move_child(profile_dialog,first_modal+3)
	cohort_notice=Label.new(); parent.add_child(cohort_notice); cohort_notice.mouse_filter=Control.MOUSE_FILTER_IGNORE; cohort_notice.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER; cohort_notice.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART; cohort_notice.hide()
	cohort_timer=Timer.new(); add_child(cohort_timer); cohort_timer.wait_time=0.05; cohort_timer.timeout.connect(poll_cohorts); cohort_timer.start()

func poll_cohorts() -> void:
	if not deferred_profile_notice.is_empty() and is_instance_valid(profile_dialog) and profile_dialog.art_ready():
		if wanted and deferred_profile_capture==[connection,view_id]: profile_dialog.open_external_notice(deferred_profile_notice,deferred_profile_capture)
		deferred_profile_notice=""; deferred_profile_capture.clear(); pending_dialog=""
	if wanted and profile_first and deferred_profile_notice.is_empty() and view_id>=0 and is_instance_valid(profile_dialog) and profile_dialog.art_ready() and not profile_dialog.visible and not state.get("busy",false): open_profile()
	refresh_entry()
	for owner in [entry_menu,native_browser,direct_dialog,profile_dialog,filter_dialog,details_dialog,password_dialog]:
		if not is_instance_valid(owner) or owner is CxPreMain or owner is CxBrowser: continue
		var cohort: Dictionary=owner.cohort_snapshot()
		if not cohort.ready and cohort.failures.is_empty(): return
	cohort_timer.stop()

func active_cohort() -> Dictionary:
	if password_dialog is CxBrowser and password_dialog.visible: return {}
	if filter_dialog is CxBrowser and filter_dialog.visible: return {}
	if details_dialog is CxDetails and details_dialog.visible: return {}
	var owner=null
	match pending_dialog:
		"profile": owner=profile_dialog
	if owner==null:
		owner=profile_dialog if profile_first else entry_menu if entry_stage=="entry" else native_browser
	if owner is CxPreMain or owner is CxBrowser: return {}
	return owner.cohort_snapshot() if is_instance_valid(owner) else {"scope":"multiplayer","ready":false,"failures":[],"pending":["GUI layout"]}

func profile_notice(message: String) -> void:
	if not is_instance_valid(profile_dialog): return
	if profile_dialog.art_ready():
		profile_dialog.open_external_notice(message,[connection,view_id])
		if profile_dialog is CxBrowser: refresh_entry()
		return
	deferred_profile_notice=message; deferred_profile_capture=[connection,view_id]; pending_dialog="profile"; refresh_entry()

func open_details() -> void:
	if not wanted or state.get("busy",false) or selected<0 or not is_instance_valid(details_dialog): return
	if not details_dialog.art_ready(): return
	if details_dialog is CxDetails:
		var row: Dictionary=entries.get(selected,{})
		if not entry_context or entry_stage!="browser" or join_handoff_pending or modal_shield.visible \
				or view_id<0 or not row.get("selected",false) or not row.get("allowed",false): return
	details_wanted=true; details_pending=true
	if not details_dialog is CxDetails and details_dialog.layout_ready: details_dialog.present(state)
	_inspect(); refresh_entry()

func _close_details() -> void:
	details_wanted=false; details_dialog.dismiss()
	if details_pending and state.get("busy",false): _send("cancel-inspect")
	details_pending=false; refresh_entry()

func details_action(operation: String,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id]: return
	if password_dialog is CxBrowser and password_dialog.visible: return
	if details_dialog is CxDetails and not details_dialog.allows(operation,capture): return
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
	if not wanted or not visible or not entry_context or entry_stage!="browser" or profile_first or join_handoff_pending: return false
	if view_id<0 or capture!=[connection,view_id] or selected<0 or selected!=password_entry: return false
	if state.get("kind")!="browser-view" or int(state.get("connection",-1))!=connection or int(state.get("viewId",-1))!=view_id: return false
	if state.get("tab") not in ["Internet","History","Favorites"] or state.get("busy",false) or not state.get("canJoin",false): return false
	if not pending_dialog.is_empty() or profile_dialog.visible or direct_dialog.visible or filter_dialog.visible: return false
	var row: Dictionary=entries.get(selected,{})
	return row.get("selected",false) and row.get("allowed",false) and row.get("passwordRequired",false) \
			and int(row.get("entryId",-1))==password_entry and not str(row.get("host","")).is_empty() \
			and int(row.get("port",0))>0 and _password_endpoint==[row.host,int(row.port)]

func confirm_password(password: String,capture: Array) -> void:
	if password_dialog is CxBrowser:
		if not password_dialog.is_visible_in_tree() or capture!=password_dialog.scope or password.length()>255: return
		submit_selected_join(password)
		return
	if not wanted or capture!=[connection,view_id] or selected!=password_entry or state.get("busy",false): return
	password_entry=-1; submit_selected_join(password)

func native_browser_action(operation: String,fields: Dictionary,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id]: return
	if _alloy and (not native_browser is CxList or not native_browser.input_allowed()): return
	if direct_dialog is CxBrowser and (direct_dialog.visible or profile_dialog.visible or password_dialog.visible or filter_dialog.visible or details_wanted): return
	if operation=="back": back(); return
	# A list's retained keyboard focus cannot navigate underneath a modal.
	for dialog in [details_dialog,password_dialog,profile_dialog,direct_dialog,filter_dialog]:
		if is_instance_valid(dialog) and dialog.visible: return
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
	return not _alloy and panel.visible or is_instance_valid(native_browser) and native_browser.visible

func player_name() -> String:
	return _player_name if _alloy else name_edit.text

func _set_player_name(value: String) -> void:
	if _alloy: _player_name=value
	else: name_edit.text=value

func set_direct_endpoint(host: String,port: int) -> void:
	if _alloy: _endpoint_draft={"host":host,"port":port}
	else: host_edit.text=host; port_edit.value=port

func status_text() -> String:
	return _status if _alloy else status.text

func _set_status(value: String) -> void:
	if _alloy: _status=value
	else: status.text=value

func filters_current(capture: Array) -> bool:
	return visible and wanted and view_id>=0 and capture==[connection,view_id] and entry_stage=="browser" \
			and state.get("kind")=="browser-view" and int(state.get("connection",-1))==connection \
			and int(state.get("viewId",-1))==view_id and state.get("tab")=="Internet" \
			and not state.get("busy",false) and not filter_pending and not join_handoff_pending \
			and not details_wanted and not profile_first and pending_dialog.is_empty() \
			and not direct_dialog.visible and not profile_dialog.visible and not password_dialog.visible

func open_filters() -> void:
	if not wanted or view_id<0 or state.get("busy",false) or state.get("tab","")!="Internet" or not is_instance_valid(filter_dialog): return
	if not filter_dialog.art_ready(): return
	if filter_dialog.visible or is_instance_valid(direct_dialog) and direct_dialog.visible or is_instance_valid(profile_dialog) and profile_dialog.visible: return
	if filter_dialog.open_filters(state.get("advancedFilters",{}),[connection,view_id]): refresh_entry()

func confirm_filters(values: Dictionary,capture: Array) -> void:
	if not wanted or capture!=[connection,view_id] or state.get("busy",false): return
	if filter_dialog is CxBrowser:
		if not filter_dialog.is_visible_in_tree() or filter_dialog.scope!=capture: return
		filter_dialog.dismiss()
	filter_pending=true; _send("advanced-filter",{"values":values}); refresh_entry()

func open_profile(destination: String="") -> void:
	if not wanted or view_id<0 or state.get("busy",false) or not is_instance_valid(profile_dialog): return
	if not profile_dialog.art_ready(): return
	if profile_dialog is CxBrowser and (profile_dialog.visible or join_handoff_pending or not pending_dialog.is_empty()): return
	profile_return=entry_stage if destination.is_empty() else destination
	if is_instance_valid(direct_dialog): direct_dialog.dismiss()
	if profile_dialog.open_profile(player_name(),[connection,view_id]):
		if not _alloy: panel.hide()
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
	if direct_dialog is CxBrowser and (join_handoff_pending or direct_dialog.visible or modal_shield.visible or not pending_dialog.is_empty()): return
	if is_instance_valid(profile_dialog) and profile_dialog.visible: return
	if player_name().is_empty() and is_instance_valid(profile_dialog):
		if direct_dialog is CxBrowser: direct_return=entry_stage
		open_profile("direct")
		return
	if not direct_dialog.art_ready(): return
	var endpoint:=_endpoint()
	var address:=str(endpoint.host)+(":"+str(int(endpoint.port)) if int(endpoint.port)!=5121 else "")
	direct_return=entry_stage
	if direct_dialog.open(address,"" if _alloy else password_edit.text,[connection,view_id]):
		if not _alloy: password_edit.clear()
		entry_stage="direct"; refresh_entry()

func return_direct() -> void:
	if wanted: entry_stage=direct_return; refresh_entry()

func entry_requested() -> bool:
	if profile_dialog is CxBrowser and profile_dialog.visible: return false
	return wanted and not join_handoff_pending and entry_context and not profile_first \
		and (entry_stage=="entry" or entry_stage=="direct" and direct_return=="entry")

func entry_current(owner_connection: int,owner_view: int) -> bool:
	return entry_requested() and visible and owner_view>=0 and owner_view==view_id and owner_connection==connection \
		and state.get("kind","")=="browser-view" and int(state.get("connection",-1))==connection \
		and int(state.get("viewId",-1))==view_id

func entry_input_allowed() -> bool:
	return entry_stage=="entry" and not state.get("busy",false) and pending_dialog.is_empty() \
		and is_instance_valid(modal_shield) and not modal_shield.visible and not profile_dialog.visible

func entry_hint(tag: String) -> String:
	match tag:
		"lanjoinbutton": return "LAN discovery is not implemented yet."
		"newbutton","loadbutton": return "Hosting a new or saved game is not implemented yet."
	return ""

func entry_action(tag: String) -> void:
	if not wanted or not entry_context or entry_stage!="entry" or state.get("busy",false): return
	if entry_menu is CxPreMain and not entry_menu.button_admitted(tag): return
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
		var ready: bool=not state.get("busy",false) and (entry_menu is CxPreMain or entry_menu.layout_ready and entry_menu.failure.is_empty())
		var available:={"newbutton":false,"loadbutton":false,"intjoinbutton":ready,"lanjoinbutton":false,"dirconnectbutton":ready and state.get("canJoin",false) and is_instance_valid(direct_dialog) and direct_dialog.art_ready(),"cancelbutton":ready}
		if entry_menu is CxPreMain:
			entry_menu.set_context(view_id,available,entry_current(connection,view_id))
			if not entry_input_allowed(): entry_menu.cancel_input()
		else:
			entry_menu.set_context([connection,view_id],available)
			for tag in ["newbutton","loadbutton","lanjoinbutton"]:
				if entry_menu.buttons.has(tag): entry_menu.buttons[tag].tooltip_text=entry_hint(tag)
			entry_menu.position=((get_viewport().get_visible_rect().size-entry_menu.size)*0.5).max(Vector2.ZERO)
			entry_menu.visible=entry_requested() and entry_menu.art_ready()
	var upper_modal: bool=is_instance_valid(profile_dialog) and profile_dialog.visible or is_instance_valid(direct_dialog) and direct_dialog.visible or is_instance_valid(filter_dialog) and filter_dialog.visible or is_instance_valid(password_dialog) and password_dialog.visible
	if is_instance_valid(details_dialog):
		if details_wanted and wanted and not join_handoff_pending and (not details_dialog is CxDetails or not upper_modal) and details_dialog.art_ready():
			if not details_dialog.present(state) and details_dialog is CxDetails:
				details_wanted=false
				details_dialog.dismiss()
		elif details_dialog.visible: details_dialog.dismiss()
	var modal: bool=upper_modal or is_instance_valid(details_dialog) and details_dialog.visible
	if modal: selection_pending.clear()
	if is_instance_valid(details_shield): details_shield.visible=upper_modal and is_instance_valid(details_dialog) and details_dialog.visible
	if is_instance_valid(modal_shield): modal_shield.visible=modal
	var source_visible: bool=entry_context and wanted and not join_handoff_pending and not profile_first and is_instance_valid(native_browser) and native_browser.art_ready() and str(state.get("tab","")) in ["Internet","History","Favorites"] and (entry_stage=="browser" or entry_stage=="direct" and direct_return=="browser")
	if _alloy:
		if not is_instance_valid(native_browser): return
		if source_visible and not modal and not details_wanted and entry_stage=="browser" and view_id>=0 \
				and int(state.get("viewId",-1))==view_id and int(state.get("connection",-1))==connection:
			native_browser.set_view(state)
		elif native_browser.visible: native_browser.dismiss()
		return
	if is_instance_valid(native_browser):
		if source_visible: native_browser.set_view(state)
		native_browser.visible=source_visible
		if source_visible and native_browser.pages.has(native_browser.active_tab):
			var page: Dictionary=native_browser.pages[native_browser.active_tab]
			var chosen: Dictionary={}
			for row in state.get("rows",[]):
				if row.get("selected",false): chosen=row; break
			if page.buttons.has("dirconnectbutton"): page.buttons.dirconnectbutton.disabled=state.get("busy",false) or not state.get("canJoin",false) or not is_instance_valid(direct_dialog) or not direct_dialog.art_ready()
			if page.buttons.has("filtersbutton"): page.buttons.filtersbutton.disabled=state.get("busy",false) or not is_instance_valid(filter_dialog) or not filter_dialog.art_ready()
			if page.buttons.has("srvdetailsbutton"): page.buttons.srvdetailsbutton.disabled=state.get("busy",false) or chosen.is_empty() or not chosen.get("allowed",false) or not is_instance_valid(details_dialog) or not details_dialog.art_ready()
			if page.buttons.has("connectbutton"): page.buttons.connectbutton.disabled=state.get("busy",false) or chosen.is_empty() or not chosen.get("allowed",false) or not state.get("canJoin",false) or chosen.get("passwordRequired",false) and (not is_instance_valid(password_dialog) or not password_dialog.art_ready())
			if is_instance_valid(native_browser.login_profiles_button): native_browser.login_profiles_button.disabled=state.get("busy",false) or not is_instance_valid(profile_dialog) or not profile_dialog.art_ready()
		if modal or not source_visible: native_browser.release_focus()
	# The source-defined frontend never exposes the prototype while a native
	# page or an authoritative opening view is preparing.
	panel.visible=wanted and not join_handoff_pending and not modal and not source_visible and not entry_context
	if is_instance_valid(cohort_notice):
		var cohort: Dictionary=active_cohort() if wanted and entry_context and not join_handoff_pending else {"ready":true,"failures":[]}
		cohort_notice.visible=wanted and entry_context and not modal and not join_handoff_pending and not cohort.is_empty() and not cohort.ready
		if cohort_notice.visible:
			cohort_notice.text="Menu resources unavailable ("+str(cohort.scope)+"): "+str(cohort.failures[0]) if not cohort.failures.is_empty() else "Preparing "+str(cohort.scope)+" resources…"
			cohort_notice.position=Vector2(24,24); cohort_notice.size=Vector2(maxf(300,get_viewport().get_visible_rect().size.x-48),90)

func back() -> void:
	pending_dialog=""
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
	var values:=endpoint.duplicate(); values.merge({"name":player_name(),"password":password,"cdKey":"" if _alloy else key_edit.text},true)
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
	if is_instance_valid(cohort_timer): cohort_timer.stop()
	if is_instance_valid(cohort_notice): cohort_notice.hide()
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

func _button(text: String, callback: Callable) -> Button:
	var button := Button.new(); button.text = text; button.focus_mode = Control.FOCUS_NONE; button.pressed.connect(callback); return button

func _label(parent: Node, text: String) -> void:
	var label := Label.new(); label.text = text; parent.add_child(label)

func _edit(parent: Node, limit: int, hint: String) -> LineEdit:
	var edit := LineEdit.new(); edit.max_length = limit; edit.placeholder_text = hint; edit.custom_minimum_size.x = 135; parent.add_child(edit); return edit

func place() -> void:
	if _alloy:
		refresh_entry()
		return
	var available := get_viewport().get_visible_rect().size
	panel.size = Vector2(minf(1050, maxf(300, available.x - 32)), minf(760, maxf(240, available.y - 70)))
	panel.position = ((available - panel.size) * 0.5).max(Vector2.ZERO)
	refresh_entry()

func open_list() -> void:
	open(false,true,last_list_tab)

func open(ask_profile: bool=false,original_entry: bool=false,list_tab: String="") -> void:
	# A lobby reopen must also enter through the installed menu in Alloy.
	original_entry=original_entry or _alloy
	var list_page: bool=original_entry and list_tab in ["Internet","History","Favorites"]
	wanted = true; join_handoff_pending=false; entry_context=original_entry; entry_stage="entry" if original_entry and not list_page else "browser"; profile_return=entry_stage; pending_direct=false; return_to_main=false; profile_first=ask_profile; view_id = -1; loaded_draft = false; clear_secrets()
	if not _alloy: panel.visible=not original_entry
	_set_status("Reading saved servers…"); _enable(false); place(); _send("open",{"listTab":list_tab} if list_page else {})

func clear_secrets() -> void:
	opening_failed=false
	pending_dialog=""
	deferred_profile_notice=""; deferred_profile_capture.clear()
	if not _alloy: password_edit.clear(); key_edit.clear()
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
	if is_instance_valid(details_shield): details_shield.hide()
	profile_capture.clear()
	pending_direct=false
	if is_instance_valid(modal_shield): modal_shield.hide()
	if _alloy: return
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null and (focused == password_edit or focused == key_edit): focused.release_focus()

func reset(value: int) -> void:
	connection = value; wanted = false; join_handoff_pending=false; loaded_draft = false; view_id = -1; state = {}; entries.clear(); selected = -1; clear_secrets()
	if not _alloy: panel.hide()
	refresh_entry()

func close() -> void:
	return_to_main=entry_context or profile_first; wanted = false; join_handoff_pending=false; clear_secrets()
	if not _alloy: panel.hide()
	_send("close",{"leaveMultiplayer":entry_context}); closed.emit()

func _send(operation: String, fields: Dictionary = {}) -> void:
	if operation not in ["select","selection-step"]: selection_pending.clear()
	var message := {"kind":"browser-input", "connection":connection, "viewId":view_id, "operation":operation}; message.merge(fields, true)
	if operation not in ["open", "close"]: state["busy"] = true; _enable(false)
	request.emit(message)

func _tab(tab: String) -> void:
	if view_id >= 0 and not state.get("busy", false): _send("tab", {"tab":tab,"sourcePage":entry_context})

func _filter() -> void:
	if view_id < 0 or state.get("busy", false): return
	var values := {}; for key in filters: values[key] = filters[key].button_pressed
	_send("filter", {"filter":filter_edit.text, "sort":sort_edit.get_item_text(sort_edit.selected), "filters":values})

func _page(offset: int) -> void:
	_send("page", {"page":int(state.get("page", 0)) + offset})

func _select() -> void:
	var item := tree.get_selected()
	if item and not state.get("busy", false): _send("select", {"entryId":int(item.get_metadata(0))})

func _endpoint() -> Dictionary:
	if _alloy: return _endpoint_draft.duplicate()
	return {"host":host_edit.text, "port":int(port_edit.value)}

func _selection() -> Dictionary:
	var direct: bool = state.get("tab", "Direct") == "Direct"
	return {"direct":direct, "entryId":selected, "values":_endpoint() if direct else {}}

func _inspect() -> void:
	if _alloy:
		if not _available_row(): return
	elif inspect_button.disabled: return
	_send("inspect", _selection())

func _available_row() -> bool:
	var row: Dictionary=entries.get(selected,{})
	return wanted and entry_context and entry_stage=="browser" and not join_handoff_pending \
			and int(state.get("connection",-1))==connection and int(state.get("viewId",-1))==view_id \
			and not state.get("busy",false) and selected>=0 and row.get("selected",false) and row.get("allowed",false)

func _favorite() -> void:
	if not favorite_button.disabled: _send("favorite", _selection())

func _join() -> void:
	if _alloy:
		if not _available_row() or not state.get("canJoin",false): return
	elif connect_button.disabled: return
	if password_dialog is CxBrowser and password_dialog.visible: return
	if state.get("tab","Direct")=="Direct" and is_instance_valid(direct_dialog): open_direct(); return
	if entry_context and entries.get(selected,{}).get("passwordRequired",false):
		if is_instance_valid(password_dialog) and password_dialog.art_ready():
			password_entry=selected
			if password_dialog is CxBrowser:
				var row: Dictionary=entries[selected]
				_password_endpoint=[row.get("host",""),int(row.get("port",0))]
			if not password_dialog.open_password([connection,view_id]): _forget_password()
			refresh_entry()
		return
	submit_selected_join("" if _alloy else password_edit.text)

func submit_selected_join(password: String) -> void:
	var fields := _selection(); fields.values.merge({"name":player_name(), "password":password, "cdKey":"" if _alloy else key_edit.text}, true)
	begin_join_handoff(); _send("join", fields); clear_secrets(); _enable(false); _set_status("Connecting…")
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
		elif is_instance_valid(dialog): dialog.hide()
	refresh_entry()

func _enable(enabled: bool) -> void:
	if _alloy: return
	for button in tab_buttons.values(): button.disabled = not enabled
	for button in [refresh_button, inspect_button, favorite_button, connect_button, previous_button, next_button, apply_button]: button.disabled = not enabled
	if not _alloy: password_edit.editable = enabled
	for edit in [host_edit, name_edit, key_edit, filter_edit]: edit.editable = enabled
	port_edit.editable = enabled; sort_edit.disabled = not enabled; tree.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	for toggle in filters.values(): toggle.disabled = not enabled
	if is_instance_valid(direct_dialog): direct_button.disabled=not enabled or not state.get("canJoin",false) or not direct_dialog.art_ready()
	if is_instance_valid(profile_dialog): profile_button.disabled=not enabled or not profile_dialog.art_ready(); name_edit.editable=false
	if is_instance_valid(filter_dialog):
		filter_button.visible=state.get("tab","")=="Internet"; filter_button.disabled=not enabled or not filter_dialog.art_ready()
		if not filter_dialog is CxBrowser:
			var cohort: Dictionary=filter_dialog.cohort_snapshot()
			filter_button.tooltip_text=str(cohort.failures[0]) if not cohort.failures.is_empty() else "Preparing original filter resources…" if not cohort.ready else ""

func receive(message: Dictionary) -> void:
	if int(message.get("connection", -1)) != connection: return
	if message.kind=="browser-profile-result": profile_result(message); return
	if message.kind == "browser-closed": wanted = false; join_handoff_pending=false; clear_secrets(); refresh_entry(); return
	if message.kind == "browser-notice":
		var failed_open := _alloy and wanted and view_id<0 and not join_handoff_pending
		join_handoff_pending=false
		clear_secrets()
		opening_failed=failed_open
		_set_status(OPEN_FAILURE if failed_open else str(message.text))
		if failed_open: profile_notice(OPEN_FAILURE)
		refresh_entry()
		return
	if message.kind != "browser-view" or not wanted and not message.get("reopen", false): return
	if _alloy and int(message.viewId)<view_id: return
	if opening_failed: clear_secrets()
	if not message.get("busy",false): join_handoff_pending=false
	wanted = true; state = message.duplicate(true); view_id = int(message.viewId)
	if not _alloy: panel.show()
	if entry_context and str(message.get("tab","")) in ["Internet","History","Favorites"]: last_list_tab=str(message.tab)
	if is_instance_valid(password_dialog) and password_dialog.visible and password_dialog.scope!=[connection,view_id]: _dismiss_password()
	if details_wanted and message.has("detailsPosition") and int(message.detailsPosition.get("index",-1))<0: details_wanted=false
	if is_instance_valid(filter_dialog) and filter_dialog.visible and filter_dialog.scope!=[connection,view_id]: filter_dialog.dismiss()
	if entry_context and message.get("hasSessionProfile",false): profile_first=false
	if is_instance_valid(direct_dialog) and direct_dialog.visible and (direct_dialog.scope!=[connection,view_id] or
			direct_dialog is CxBrowser and (message.get("busy",false) or not message.get("canJoin",false))):
		direct_dialog.dismiss(); entry_stage=direct_return
	if is_instance_valid(profile_dialog) and profile_dialog.visible and profile_dialog.scope!=[connection,view_id]:
		if profile_dialog is CxBrowser: profile_dialog.refresh_scope([connection,view_id])
		elif profile_capture.is_empty():
			profile_dialog.revision+=1; profile_dialog.scope=[connection,view_id]
	if not loaded_draft:
		var draft: Dictionary = message.get("direct", {})
		set_direct_endpoint(str(draft.get("host", "127.0.0.1")),int(draft.get("port", 5121)))
		_set_player_name(str(draft.get("name", ""))); loaded_draft = true
	var profile_signature:=JSON.stringify(message.get("activeLoginProfile"))
	if profile_signature!=login_profile_signature:
		if password_dialog is CxBrowser: _dismiss_password()
		if direct_dialog is CxBrowser and direct_dialog.visible:
			direct_dialog.dismiss(); entry_stage=direct_return
		if not _alloy: password_edit.clear(); key_edit.clear()
		login_profile_signature=profile_signature; selection_pending.clear()
		_set_player_name(str(message.get("direct",{}).get("name",player_name())))
		if is_instance_valid(profile_dialog) and profile_dialog.visible and not profile_dialog.pending:
			if profile_dialog is CxBrowser: profile_dialog.replace_name(player_name())
			else: profile_dialog.edits.pnameeditbox.text=name_edit.text
	entries.clear(); selected = -1
	for row in message.get("rows", []):
		var id := int(row.entryId); entries[id] = row
		if row.get("selected",false): selected=id
	var enabled: bool = not message.get("busy", false)
	_set_status(str(message.get("status", "")))
	if not _alloy: _prototype_view(message,enabled)
	if details_pending and enabled: details_pending=false
	if filter_pending and enabled:
		filter_pending=false
		if not status_text().is_empty(): profile_notice(status_text())
	if entry_context and entry_stage=="direct" and enabled and not status_text().is_empty() and not direct_dialog.visible:
		entry_stage="entry"
		if is_instance_valid(profile_dialog): profile_notice(status_text())
		else: entry_stage="browser"
	place()
	if profile_first and is_instance_valid(profile_dialog) and profile_dialog.layout_ready and not profile_dialog.visible and not state.get("busy",false): open_profile()
	if pending_direct and not state.get("busy",false):
		pending_direct=false
		entry_stage=profile_return if profile_return!="direct" else ("entry" if entry_context else "browser")
		if direct_dialog is CxBrowser: entry_stage=direct_return
		open_direct()
	refresh_entry()
	finish_selection(message)

func _prototype_view(message: Dictionary,enabled: bool) -> void:
	var direct := str(message.tab) == "Direct"; direct_row.visible = direct and not is_instance_valid(direct_dialog); list_box.visible = not direct
	for tab in tab_buttons: tab_buttons[tab].set_pressed_no_signal(tab == message.tab)
	filter_edit.text = str(message.get("filter", "")); sort_edit.select(["Name", "Module", "Players", "Latency"].find(str(message.get("sort", "Players"))))
	for key in filters: filters[key].set_pressed_no_signal(bool(message.get("filters", {}).get(key, true)))
	policy_label.text = "Local testing: only 127.0.0.1:5121 is enabled. Internet discovery is off." if message.get("localOnly", true) and not message.get("canDiscover", false) else "Only servers enabled for this session can be queried or joined."
	key_edit.placeholder_text = "Saved protected key will be used; enter only to replace for this login" if message.get("hasSavedCdKey", false) else "No saved key — enter a key or save one in Options"
	var fallback: bool=not (entry_context and is_instance_valid(native_browser) and native_browser.layout_ready and str(message.tab) in ["Internet","History","Favorites"])
	tree.set_block_signals(true)
	var tree_root: TreeItem
	if fallback: tree.clear(); tree_root=tree.create_item(); fallback_list_builds+=1
	for row in message.get("rows", []):
		if not fallback: continue
		var id := int(row.entryId)
		var item := tree.create_item(tree_root); item.set_metadata(0,id)
		item.set_text(0, ("★ " if row.get("favorite", false) else "") + str(row.get("serverName", "")) + " · " + Numbers.endpoint(row)); item.set_text(1, str(row.get("moduleName", ""))); item.set_text(2, "%s / %s" % [Numbers.integer(row.get("playerCount")), Numbers.integer(row.get("maximumPlayers"))]); item.set_text(3, "%s–%s" % [Numbers.integer(row.get("minimumLevel")), Numbers.integer(row.get("maximumLevel"))]); item.set_text(4, "Local" if row.get("allowLocalVaultCharacters") == true else "Server" if row.get("allowLocalVaultCharacters") == false else "?"); item.set_text(5, "Yes" if row.get("passwordRequired", false) else ""); item.set_text(6, Numbers.integer(row.get("latency")))
		item.set_tooltip_text(0, "Enabled" if row.get("allowed", false) else "Not enabled for this session")
		if row.get("selected", false): selected = id; item.select(0)
	tree.set_block_signals(false)
	if not entry_context or not details_dialog is CxDetails:
		var detail = message.get("details"); info.text = "Enter an address or select a server, then request Server info."
		if detail is Dictionary:
			info.text = "%s · %s\n%s\n%s" % [detail.get("serverName", "Server"), Numbers.endpoint(detail), detail.get("moduleName", ""), str(detail.get("description", "")).left(4096)]
	paging.text = "Page %s / %s · %s servers" % [int(message.get("page", 0)) + 1, Numbers.integer(message.get("pages",1)), Numbers.integer(message.get("total",0))]
	_enable(enabled)
	refresh_button.visible = message.tab == "Internet"; refresh_button.disabled = not enabled or not message.get("canDiscover", false)
	previous_button.disabled = not enabled or int(message.get("page", 0)) == 0; next_button.disabled = not enabled or int(message.get("page", 0)) + 1 >= int(message.get("pages", 1))
	inspect_button.disabled = not enabled or not direct and (selected < 0 or not entries.get(selected, {}).get("allowed", false)); connect_button.disabled = not enabled or not message.get("canJoin", false) or not direct and (selected < 0 or not entries.get(selected, {}).get("allowed", false)); favorite_button.disabled = not enabled or not direct and selected < 0

func blocks_pointer(point: Vector2) -> bool:
	if not _alloy and panel.visible and panel.get_global_rect().has_point(point) or is_instance_valid(modal_shield) and modal_shield.visible: return true
	if is_instance_valid(entry_menu) and entry_menu.visible:
		if entry_menu is CxPreMain: return entry_menu.pick(point)>=0
		if entry_menu.get_global_rect().has_point(point): return true
	if native_browser is CxList: return native_browser.pick(point)>=0
	return is_instance_valid(native_browser) and native_browser.visible and native_browser.get_global_rect().grow_individual(0,0,0,90).has_point(point)

func _exit_tree() -> void: close_native()
