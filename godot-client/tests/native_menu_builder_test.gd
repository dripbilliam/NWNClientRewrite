extends SceneTree
const Builder=preload("res://systems/native_menu_builder.gd")
const Options=preload("res://systems/native_render_settings.gd")
const StockOptions=preload("res://systems/native_stock_options.gd")
const Painter=preload("res://systems/native_gui_painter.gd")
const Inventory=preload("res://systems/native_inventory_frame.gd")
const SoundOptions=preload("res://systems/native_data/sound_options.gd")
const CameraController=preload("res://systems/camera_controller.gd")
const Gameplay=preload("res://systems/native_gameplay_ui.gd")
const ServerChat=preload("res://systems/server_chat.gd")
const Rich=preload("res://systems/native_data/rich_text.gd")
const ResourceCatalog=preload("res://systems/native_data/resource_catalog.gd")
class EdgeProbe extends CameraController:
	var pointer := Vector2i(500,200)
	func current_edge_rate() -> float:
		return screen_edge_rate(pointer,Vector2i(1000,500)) if edge_turning and not dragging else 0.0
class DisplayModeProbe extends Options.WindowSettings:
	func window_mode_available(mode: int) -> bool:
		return mode in [EXCLUSIVE, BORDERLESS, WINDOWED]
	func set_preferred_window_mode(mode: int) -> bool:
		if mode_change_pending(): return false
		display_error = ""
		display_request = {"mode":mode}
		changed.emit()
		return true
	func settle(accepted: bool) -> void:
		if accepted:
			preferred_window_mode = display_request.mode
		else:
			display_error = "Fixture refused the selected mode"
		display_request.clear()
		changed.emit()
var checks:=0
var failures: Array=[]
func _initialize() -> void: call_deferred("run")
func check(value: bool,message: String) -> void:
	checks+=1
	if not value: failures.append(message); print("FAIL ",message)
func click(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion,true)
	for pressed in [true,false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event,true)
		await process_frame
func drag(from: Vector2,to: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.position = from
	press.global_position = from
	press.button_index = MOUSE_BUTTON_LEFT
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.pressed = true
	root.push_input(press,true)
	await process_frame
	var move := InputEventMouseMotion.new()
	move.position = to
	move.global_position = to
	move.relative = to - from
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(move,true)
	await process_frame
	var release := InputEventMouseButton.new()
	release.position = to
	release.global_position = to
	release.button_index = MOUSE_BUTTON_LEFT
	root.push_input(release,true)
	await process_frame
func submit_option_search(search: LineEdit, query: String) -> void:
	await click(search.get_global_rect().get_center())
	search.text=query
	for pressed in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=KEY_ENTER
		event.pressed=pressed
		root.push_input(event,true)
		await process_frame
func choose_option(editor: OptionButton,index: int) -> void:
	await click(editor.get_global_rect().get_center())
	var popup:=editor.get_popup()
	if not popup.visible: return
	for attempt in popup.item_count+1:
		if popup.get_focused_item()==index: break
		for pressed in [true,false]:
			var down:=InputEventKey.new()
			down.keycode=KEY_DOWN; down.physical_keycode=KEY_DOWN; down.pressed=pressed
			root.push_input(down,true)
			await process_frame
	for pressed in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=KEY_ENTER; event.physical_keycode=KEY_ENTER; event.pressed=pressed
		root.push_input(event,true)
		await process_frame
func run() -> void:
	var output:=""
	var install:=""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="): output=argument.substr(9)
		if argument.begins_with("--install="): install=argument.substr(10)
	if output.is_empty() or FileAccess.file_exists(output): quit(2); return
	root.size=Vector2i(1280,800)
	var host:=Control.new(); root.add_child(host)
	var invalid:=Builder.build(host,[{"kind":"button","id":"same"},{"kind":"label","id":"same"}])
	check(not str(invalid.error).is_empty() and host.get_child_count()==0,"A duplicate definition cannot partially publish controls into a live menu")
	invalid=Builder.build(host,[{"kind":"column","children":[{"kind":"unknown"}]}])
	check(not str(invalid.error).is_empty() and host.get_child_count()==0,"Invalid nested definitions leave the existing window untouched")
	invalid=Builder.build(host,[{"kind":"button","properties":{"script":"invalid"}}])
	check(not str(invalid.error).is_empty() and host.get_child_count()==0,"Menu definitions cannot install behavior instead of describing controls")
	var a:=Options.new(); host.add_child(a); a.setup(output+".a.cfg","")
	var b:=Options.new(); host.add_child(b); b.setup(output+".b.cfg","")
	var expected:=["Graphics","Performance","Interface","Enhancements"]
	for options in [a,b]:
		var titles: Array=[]
		for section in options.sections.get_children():
			var heading:=section.get_child(0) as Label
			if section is VBoxContainer and heading != null and str(section.name)==heading.text:
				titles.append(heading.text)
		check(titles==expected,"Client Options contains four matching section headings in order")
	check(a.particles_toggle!=b.particles_toggle,"Constructed menus never share mutable widget instances")
	check(not a.particles_enabled and not b.particles_enabled and not a.creature_slots,"Definition construction preserves default-off gameplay preferences")
	var actions: Array=[]
	a.particles_changed.connect(func(value):actions.append(["particles",value]))
	a.particles_toggle.button_pressed=true
	check(actions==[["particles",true]] and a.particles_enabled and not b.particles_enabled,"The definition's checkbox updates only its owning controller")
	var saved:=ConfigFile.new(); saved.load(output+".a.cfg")
	check(saved.get_value("rendering","particles_enabled",false),"Controller-owned preference persistence remains functional after construction moves")
	var radial_signals: Array=[]; a.radial_preferences_changed.connect(func(value):radial_signals.append(value))
	a.radial_toggles.group_abilities.button_pressed=true; a.radial_toggles.group_spells.button_pressed=true; a.radial_choices.submenu_mode.select(2); a.radial_choices.submenu_mode.item_selected.emit(2); a.radial_toggles.screen_center.button_pressed=true
	check(a.radial_preferences.group_abilities and a.radial_preferences.group_spells and a.radial_preferences.submenu_previews and a.radial_preferences.submenu_mode==2 and a.radial_preferences.screen_center and radial_signals.size()==4 and b.radial_preferences.submenu_mode==1 and not b.radial_preferences.group_spells and not b.radial_preferences.group_abilities,"Each radial option has its own bound setting and both grouping options default off")
	check(a.radial_preferences.left_mirror and b.radial_preferences.left_mirror,"Left-button mirroring uses the original enabled default")
	a.radial_toggles.left_mirror.button_pressed=false
	check(not a.radial_preferences.left_mirror and b.radial_preferences.left_mirror and not radial_signals.back().left_mirror,"Left-button mirroring changes only its owning options instance")
	for key in ["hide_icons","text_in_center","center_align_text"]: a.radial_toggles[key].button_pressed=true
	a.radial_choices.text_mode.select(2); a.radial_choices.text_mode.item_selected.emit(2)
	var restored:=Options.new(); host.add_child(restored); restored.setup(output+".a.cfg","")
	check(restored.radial_preferences==a.radial_preferences and restored.radial_toggles.group_abilities.button_pressed and restored.radial_choices.submenu_mode.selected==2 and restored.radial_choices.text_mode.selected==2,"Radial choices survive reconstructing options")
	check(not restored.radial_toggles.left_mirror.button_pressed,"Left-button mirroring persists independently of menu grouping and presentation")
	restored.free()
	var legacy:=ConfigFile.new(); legacy.set_value("interface","radial_submenu_previews",false); legacy.save(output+".legacy.cfg")
	var migrated:=Options.new(); host.add_child(migrated); migrated.setup(output+".legacy.cfg","")
	check(migrated.radial_choices.submenu_mode.selected==0 and not migrated.radial_preferences.submenu_previews,"The former preview checkbox migrates to Off without changing the saved choice")
	migrated.free()
	var character_preferences:=StockOptions.Layout.CharacterPreferences.new()
	var previous_chooser_file:=output+".lobby.cfg"
	legacy.set_value(character_preferences.SECTION,character_preferences.KEY,false)
	check(legacy.save(previous_chooser_file)==OK,"A previous chooser profile can supply an explicit false")
	var previous_hash:=FileAccess.get_sha256(previous_chooser_file)
	character_preferences.open_file(a.preference_path,previous_chooser_file)
	a.character_preferences=character_preferences
	var stock:=StockOptions.new(); host.add_child(stock); stock.setup(a,"")
	stock.open()
	await process_frame
	var categories: TabContainer=stock.controls.categories
	var sidebar: Control=stock.controls.category_sidebar
	var pane: Control=stock.controls.options_pane
	var category_buttons: Array[Button]=[]
	var category_titles: Array[String]=[]
	for index in categories.get_tab_count():
		var button: Button=stock.controls["category_%d"%index]
		category_buttons.append(button)
		category_titles.append(button.text)
	check(category_titles==["Game","Graphics","UI","Sound","Input","Multiplayer","Client Options"],"The sidebar keeps the stock category order and adds Client Options last")
	check(not categories.tabs_visible and pane.is_ancestor_of(categories) and category_buttons.all(func(button):return sidebar.is_ancestor_of(button)) and sidebar.get_global_rect().end.x<=pane.get_global_rect().position.x,"The category sidebar sits to the left of a single options pane")
	check(categories.current_tab==0 and category_buttons[0].button_pressed and not stock.controls.no_category.visible,"The sidebar starts with Game selected")
	check(not stock.controls.has("graphics.experimental.gl-finish-before-fbo")
		and not stock.controls.has("graphics.experimental.orphan-buffers-before-write"),
		"The Vulkan Game Options menu leaves OpenGL-specific controls unavailable")
	var focus_loss: CheckBox=stock.controls.focus_loss
	check(focus_loss.is_visible_in_tree() and focus_loss.disabled and focus_loss.focus_mode==Control.FOCUS_NONE,"Single-player focus-loss pause cannot accept mouse or keyboard input")
	var before_click := FileAccess.get_file_as_string(output+".a.cfg")
	await click(focus_loss.get_global_rect().get_center())
	check(not focus_loss.button_pressed and FileAccess.get_file_as_string(output+".a.cfg")==before_click,"Clicking the single-player placeholder leaves saved settings unchanged")
	var pregen: CheckBox=stock.controls.show_pregenerated
	check(pregen.is_visible_in_tree() and not pregen.disabled and not pregen.button_pressed and not character_preferences.chooser_value(),"Game General reads the existing character chooser preference")
	await click(pregen.get_global_rect().get_center())
	check(pregen.button_pressed and stock.controls.show_pregenerated_status.text=="*" and not character_preferences.chooser_value() and FileAccess.get_file_as_string(a.preference_path)==before_click,"Clicking previews in Options while the committed chooser value and file stay unchanged")
	await click(stock.controls.cancel.get_global_rect().get_center())
	stock.open(); await process_frame
	check(not pregen.button_pressed and not character_preferences.chooser_value(),"Cancel discards the pending pregenerated setting")
	await click(stock.controls.show_pregenerated_reset.get_global_rect().get_center())
	check(pregen.button_pressed and not character_preferences.chooser_value(),"Reset stages the shipped true default")
	await click(stock.controls.save.get_global_rect().get_center())
	var reloaded_chooser:=StockOptions.Layout.CharacterPreferences.new()
	reloaded_chooser.open_file(a.preference_path,previous_chooser_file)
	check(not stock.visible and character_preferences.chooser_value() and reloaded_chooser.chooser_value() and FileAccess.get_sha256(previous_chooser_file)==previous_hash,"Save publishes to both chooser owners and persists across reconstruction while preserving the previous file")
	stock.open(); await process_frame
	before_click=FileAccess.get_file_as_string(a.preference_path)
	check(not stock.controls.advanced_input_controls.visible,"Advanced settings start collapsed")
	await click(category_buttons[4].get_global_rect().get_center())
	check(categories.current_tab==4 and category_buttons[4].button_pressed and not category_buttons[0].button_pressed,"Clicking Input changes the active sidebar button")
	stock.controls.advanced_input.button_pressed=true
	check(stock.controls.advanced_input_controls.is_visible_in_tree(),"Advanced settings can be expanded in their category")
	stock.controls.tooltip_doubletap.value=330
	check(a.tooltip_doubletap_ms==330 and a.tooltip_doubletap_control.value==330,"The stock input row previews through the existing preference and its client control")
	check(FileAccess.get_file_as_string(output+".a.cfg")==before_click,"An in-window preview leaves committed preferences unchanged")
	await click(category_buttons[6].get_global_rect().get_center())
	check(categories.current_tab==6 and category_buttons[6].button_pressed and not category_buttons[4].button_pressed,"The Client Options sidebar button becomes the only active category")
	var client_scroll:=stock.controls.client_options.get_parent() as ScrollContainer
	check(client_scroll!=null and pane.is_ancestor_of(client_scroll) and client_scroll.is_ancestor_of(a.sections) and a.sections.is_visible_in_tree() and not a.visible,"All client sections use the same options pane and scroll owner")
	var nested_scrollers:=a.sections.find_children("*","ScrollContainer",true,false)
	check(not nested_scrollers.any(func(scroller):return scroller.get_window()==root) and not a.performance.scroll_active,"Client Options has no nested scrolling within its page")
	a.update_performance({})
	check(a.performance.text.contains("Detailed profiling is off."),"The existing profiler presents its summary inside Performance")
	var drawer: CheckBox
	for toggle in a.sections.get_node("Enhancements").find_children("*","CheckBox",true,false):
		if toggle.text=="Use drawer-style context menus":
			drawer=toggle
			break
	check(drawer!=null and not a.drawer_context_menu,"Enhancements exposes the drawer control with its default value")
	if drawer!=null:
		var scroll_rect:=client_scroll.get_global_rect()
		check(not scroll_rect.has_point(drawer.get_global_rect().get_center()),"Enhancements initially starts below the page viewport")
		for attempt in 80:
			if scroll_rect.has_point(drawer.get_global_rect().get_center()): break
			for pressed in [true,false]:
				var wheel:=InputEventMouseButton.new()
				wheel.position=scroll_rect.position+Vector2(3,scroll_rect.size.y*0.5)
				wheel.global_position=wheel.position
				wheel.button_index=MOUSE_BUTTON_WHEEL_DOWN
				wheel.factor=2.0
				wheel.pressed=pressed
				root.push_input(wheel,true)
			await process_frame
		check(client_scroll.scroll_vertical>0 and scroll_rect.has_point(drawer.get_global_rect().get_center()),"Mouse wheel reaches Enhancements through the shared page")
		await click(drawer.get_global_rect().get_center())
		check(drawer.button_pressed and a.drawer_context_menu,"The scrolled Enhancements checkbox changes the live client setting")
		await click(drawer.get_global_rect().get_center())
	a.gore_select.item_selected.emit(2)
	a.gamma_control.value=3.5
	categories.current_tab=0
	check(stock.controls.gore.selected==2,"The stock row reflects a change made inside Client Options")
	stock.controls.gore.item_selected.emit(0)
	saved.load(output+".a.cfg")
	var violence: OptionButton=stock.controls.gore
	check(Array([0,1,2]).map(func(id):return violence.get_item_text(id))==["Low","Full","Special"],"Violence Level labels map to the original values from the shipped TLK")
	check(Array([0,1,2]).all(func(id):return a.gore_select.get_item_text(id)==violence.get_item_text(id)),"Both menus preserve the same stock violence value-to-label mapping")
	check(a.gore==0 and a.gore_select.selected==0 and not saved.has_section_key("rendering","gore"),"Both views share the same runtime preview and pending edit")
	check(stock.controls.gore_status.text=="*•" and stock.controls.gamma_status.text=="*•","Pending and non-default values have distinct markers")
	var gamma_slider: HSlider=stock.controls.gamma_slider
	check(gamma_slider.min_value==0.0 and gamma_slider.max_value==10.0 and is_equal_approx(gamma_slider.step,0.1),"The stock slider uses the shipped Gamma bounds and step")
	check(a.gamma_control.max_value==10.0 and stock.controls.gamma.max_value==10.0 and is_equal_approx(gamma_slider.value,3.5),"Both number editors share the slider range and active value")
	gamma_slider.value=12.75
	check(a.gamma_value==10.0 and stock.controls.gamma.value==10.0 and a.gamma_control.value==10.0,"The slider clamps the shared preview to the stock maximum")
	stock.controls.gamma.value=3.54
	check(a.gamma_value==3.5 and is_equal_approx(gamma_slider.value,3.5),"The stock number editor and slider snap to the same one-tenth steps")
	var search: LineEdit=stock.controls.search
	var before_search:=FileAccess.get_file_as_string(output+".a.cfg")
	var tab_before := categories.current_tab
	await click(stock.controls.licences.get_global_rect().get_center())
	var licences = stock.licences
	if is_instance_valid(licences) and licences.visible:
		check(stock.visible and licences.heading.text=="Open-Source Licences" and licences.close_button.text=="Close","Actual Licences button opens the stock notice panel over Game Options")
		check(licences.components.get_selected_items().is_empty() and licences.notice.text=="Nothing selected.","The separate read-only panel starts with no selected notice")
		var list: ItemList = licences.components
		await click(list.global_position+list.get_item_rect(0).get_center())
		check(licences.notice.text==Engine.get_license_text() and not licences.notice.editable,"Actual component selection displays the loaded engine licence verbatim")
		var shown: Dictionary = {}
		for index in list.item_count:
			var name := list.get_item_text(index)
			if name.begins_with("Node.js ") or name in ["CX","libhydrogen","zstd (content reader)","Electron","Chromium and bundled dependencies"]:
				shown[name] = list.get_item_metadata(index)
		check(shown.has("CX") and shown.has("libhydrogen") and shown.has("zstd (content reader)"),"The shared panel discovers the notice text for the native components")
		if OS.has_environment("NWN_CLIENT_NOTICE_NODE_VERSION"):
			var node := "Node.js " + OS.get_environment("NWN_CLIENT_NOTICE_NODE_VERSION")
			check(shown.has(node) and shown[node].has("path"),"The exact Node host version has an offline notice")
		if not OS.get_environment("NWN_CLIENT_NOTICE_ELECTRON_DIRECTORY").is_empty():
			check(shown.has("Electron") and shown.has("Chromium and bundled dependencies"),"Electron launch exposes both installed development notices")
		else:
			check(not shown.has("Electron") and not shown.has("Chromium and bundled dependencies"),"Node-only launch does not list Electron or Chromium")
		await click(category_buttons[3].get_global_rect().get_center())
		check(categories.current_tab==tab_before and not category_buttons[3].button_pressed,"Clicks behind the notice panel cannot change the active sidebar category")
		await click(licences.close_button.get_global_rect().get_center())
		check(not licences.visible and stock.visible and categories.current_tab==tab_before,"Close returns to the same Options category")
		await click(stock.controls.licences.get_global_rect().get_center())
		check(licences.visible and licences.notice.text=="Nothing selected.","Reopening resets only the licence selection")
		for pressed in [true,false]:
			var escape := InputEventKey.new()
			escape.keycode=KEY_ESCAPE; escape.pressed=pressed
			root.push_input(escape,true)
			await process_frame
		check(not licences.visible and stock.visible,"Escape closes the licence panel without closing Options")
		check(not a.stock_edit_originals.is_empty() and a.gore==0 and a.gamma_value==3.5 and FileAccess.get_file_as_string(output+".a.cfg")==before_search,"Licence open and close preserve both pending and committed preferences")
	else:
		check(false,"Actual Licences button opens a separate dialog")
	search.text="GAMMA"
	await process_frame
	check(categories.current_tab==0 and not categories.is_tab_hidden(0),"Editing the search field does not apply a filter")
	await submit_option_search(search,"GAMMA")
	check(categories.current_tab==1 and category_buttons[1].button_pressed and not category_buttons[0].visible and not category_buttons[6].visible,"Enter selects Graphics and hides sidebar categories without Gamma matches")
	await submit_option_search(search,"tool tip")
	check(categories.current_tab==2 and categories.is_tab_hidden(4),"Search includes the stock translated caption")
	await submit_option_search(search,"tooltip")
	check(categories.current_tab==2 and category_buttons[2].button_pressed and category_buttons[4].visible,"Search keeps the current category when multiple categories match")
	await click(category_buttons[4].get_global_rect().get_center())
	check(stock.controls.tooltip_doubletap.is_visible_in_tree() and not stock.controls.advanced_input.visible,"Search reveals a matching advanced row")
	await submit_option_search(search,"gore")
	check(categories.current_tab==0 and stock.controls.gore.is_visible_in_tree() and not focus_loss.is_visible_in_tree(),"Search filters individual rows within a matching category")
	await submit_option_search(search," tool tip ")
	check(categories.current_tab==-1 and stock.controls.no_matches.is_visible_in_tree() and category_buttons.all(func(button):return not button.visible and not button.button_pressed),"No search match hides all category buttons and displays the no-results message")
	await submit_option_search(search,"")
	check(not stock.controls.no_matches.visible and stock.controls.no_category.is_visible_in_tree() and category_buttons.all(func(button):return button.visible and not button.button_pressed),"Clearing search restores every sidebar category and prompts for a selection")
	await click(category_buttons[4].get_global_rect().get_center())
	check(not stock.controls.no_category.visible and category_buttons[4].button_pressed,"Choosing Input clears the category prompt inside the options pane")
	check(stock.controls.advanced_input.visible and stock.controls.advanced_input.button_pressed and stock.controls.tooltip_doubletap.is_visible_in_tree(),"Clearing search restores the previous advanced disclosure")
	check(FileAccess.get_file_as_string(output+".a.cfg")==before_search,"Navigation and searching leave saved values intact")
	check(a.gore==0 and a.gamma_value==3.5 and a.tooltip_doubletap_ms==330 and stock.controls.gore_status.text=="*•","Searching preserves pending values and their pending markers")
	a.particles_toggle.button_pressed=false
	var save: Button=stock.controls.save
	await click(save.get_global_rect().get_center())
	saved.load(output+".a.cfg")
	check(not stock.visible and not a.sections.is_visible_in_tree() and a.stock_edit_originals.is_empty(),"Save commits and closes the options window")
	check(saved.get_value("rendering","gore",-1)==0 and saved.get_value("rendering","gamma",-1)==3.5 and saved.get_value("interface","tooltip_doubletap_ms",-1)==330,"Save persists every changed stock value")
	check(not saved.get_value("rendering","particles_enabled",true),"Saving stock changes preserves other preferences written while the menu was open")
	var committed := FileAccess.get_file_as_string(output+".a.cfg")
	stock.open()
	categories.current_tab=0
	await process_frame
	check(stock.controls.gore_status.text=="•","Reopening shows the committed non-default marker without a pending change")
	var reset_gore: Button=stock.controls.gore_reset
	await click(reset_gore.get_global_rect().get_center())
	check(a.gore==1 and stock.controls.gore_status.text=="*" and FileAccess.get_file_as_string(output+".a.cfg")==committed,"Reset previews the shipped default and leaves it pending")
	var cancel: Button=stock.controls.cancel
	await click(cancel.get_global_rect().get_center())
	check(not stock.visible and a.gore==0 and FileAccess.get_file_as_string(output+".a.cfg")==committed,"Cancel restores the live value without writing preferences")
	stock.open()
	await submit_option_search(search,"sound effects")
	check(categories.current_tab==3 and stock.controls.sound_effects_volume.is_visible_in_tree(),"The Sound category and translated caption find the stock effects row")
	var effects: SpinBox = stock.controls.sound_effects_volume
	var slider: HSlider = stock.controls.sound_effects_volume_slider
	var bus := AudioServer.get_bus_index(SoundOptions.EFFECTS_BUS)
	check(bus > 0 and effects.value==0.5 and slider.min_value==0.0 and slider.max_value==1.0 and slider.step==0.0 and is_equal_approx(effects.custom_arrow_step,0.01),"Sound Effects Volume starts at the shipped 0.5 with raw numeric input and 0.01 arrow steps")
	await click(slider.get_global_rect().position + Vector2(1.0,slider.size.y/2.0))
	check(effects.value==0.5,"Like stock, clicking the track outside the sound thumb leaves its gain alone")
	var center:=slider.get_global_rect().get_center()
	var cap_width:=0.0 if slider.get_theme_constant("center_grabber") else float(slider.get_theme_icon("grabber").get_width())
	await drag(center,center+Vector2((slider.size.x-cap_width)*0.037,0.0))
	check(is_equal_approx(effects.value,0.53),"Dragging the sound thumb adds whole 0.01 steps from the initial level")
	center.x += (slider.size.x-cap_width)*0.03
	await drag(center,slider.global_position+Vector2(-24.0,slider.size.y/2.0))
	check(effects.value==0.0 and AudioServer.is_bus_mute(bus),"Dragging the actual Sound slider to zero mutes effects immediately")
	await click(cancel.get_global_rect().get_center())
	check(a.sound_effects_volume==0.5 and not AudioServer.is_bus_mute(bus) and FileAccess.get_file_as_string(output+".a.cfg")==committed,"Cancel restores the live mix and leaves the committed preferences intact")
	stock.open()
	categories.current_tab=3
	await process_frame
	await submit_option_search(effects.get_line_edit(),"0.2345")
	check(is_equal_approx(a.sound_effects_volume,0.2345) and is_equal_approx(AudioServer.get_bus_volume_linear(bus),0.2345),"Numeric Enter preserves precision and previews the current effects bus")
	await click(stock.controls.sound_effects_volume_reset.get_global_rect().get_center())
	check(effects.value==0.5 and is_equal_approx(AudioServer.get_bus_volume_linear(bus),0.5),"Reset restores the native default gain immediately")
	await submit_option_search(effects.get_line_edit(),"2")
	check(effects.value==1.0 and is_equal_approx(AudioServer.get_bus_volume_linear(bus),1.0),"The numeric entry clamps values above the stock maximum")
	await submit_option_search(effects.get_line_edit(),"0.75")
	await click(save.get_global_rect().get_center())
	saved.load(output+".a.cfg")
	check(not stock.visible and saved.get_value("sound","effects_volume")==0.75 and saved.get_value("rendering","gore")==0,"Save persists the active effects level alongside earlier choices")
	var audio_reload:=Options.new()
	host.add_child(audio_reload)
	audio_reload.setup(output+".a.cfg","")
	check(audio_reload.sound_effects_volume==0.75 and is_equal_approx(AudioServer.get_bus_volume_linear(bus),0.75),"A new settings owner restores the persisted gain")
	audio_reload.free()
	stock.open()
	await submit_option_search(search,"voices volume")
	var voices: SpinBox = stock.controls.sound_voices_volume
	var voice_bus := AudioServer.get_bus_index(SoundOptions.VOICES_BUS)
	check(categories.current_tab==3 and voices.is_visible_in_tree() and voices.value==0.5,"Stock Sound search finds Voices Volume at its half-gain default")
	await submit_option_search(voices.get_line_edit(),"-1")
	check(voices.value==0.0 and AudioServer.is_bus_mute(voice_bus) and is_equal_approx(AudioServer.get_bus_volume_linear(bus),0.75),"Numeric preview clamps voices to zero without changing effects")
	await click(cancel.get_global_rect().get_center())
	check(a.sound_voices_volume==0.5 and not AudioServer.is_bus_mute(voice_bus),"Cancel restores the live voice gain")
	stock.open()
	categories.current_tab=3
	await process_frame
	await submit_option_search(voices.get_line_edit(),"0.12345")
	check(is_equal_approx(a.sound_voices_volume,0.12345) and is_equal_approx(AudioServer.get_bus_volume_linear(voice_bus),0.12345),"Voices accepts the stock unsnapped real input")
	await click(stock.controls.sound_voices_volume_reset.get_global_rect().get_center())
	check(voices.value==0.5,"Voice Reset previews the shipped half-gain default")
	await submit_option_search(voices.get_line_edit(),"0.25")
	await click(save.get_global_rect().get_center())
	audio_reload=Options.new()
	host.add_child(audio_reload)
	audio_reload.setup(output+".a.cfg","")
	check(not stock.visible and audio_reload.sound_voices_volume==0.25 and audio_reload.sound_effects_volume==0.75 and is_equal_approx(AudioServer.get_bus_volume_linear(voice_bus),0.25),"Save and reload restore both independent sound gains")
	audio_reload.free()
	stock.open()
	await submit_option_search(search,"2d/3d bias")
	var bias: SpinBox = stock.controls.sound_3d_bias
	check(categories.current_tab==3 and bias.is_visible_in_tree() and bias.value==1.0 and bias.min_value==0.1 and bias.max_value==1.9,"Sound search finds the exact 2D/3D Bias caption, bounds and neutral default")
	var refreshes := [0]
	var observe_refresh := func():refreshes[0] += 1
	SoundOptions.clips.gains_refreshed.connect(observe_refresh)
	await submit_option_search(bias.get_line_edit(),"4")
	check(bias.value==1.9 and is_equal_approx(SoundOptions.clips.gain(false),0.1),"Typing past the upper bound clamps the flat-source gain as stock")
	await click(cancel.get_global_rect().get_center())
	check(a.sound_3d_bias==1.0 and SoundOptions.clips.gain(false)==1.0 and refreshes[0]==0,"Cancel restores neutral bias without forcing gain writes to active clips")
	stock.open()
	categories.current_tab=3
	await process_frame
	await submit_option_search(bias.get_line_edit(),"0")
	check(bias.value==0.1 and is_equal_approx(SoundOptions.clips.gain(true),0.1),"Typing below the lower bound clamps the spatial-source gain as stock")
	await click(stock.controls.sound_3d_bias_reset.get_global_rect().get_center())
	check(bias.value==1.0 and SoundOptions.clips.bias==1.0,"Reset restores the neutral bias for subsequent gain application")
	await submit_option_search(bias.get_line_edit(),"1.23456")
	await click(save.get_global_rect().get_center())
	check(is_equal_approx(a.sound_3d_bias,1.23456) and refreshes[0]==0,"Save preserves numeric precision and the bias-only edit leaves existing clip gain alone")
	SoundOptions.clips.gains_refreshed.disconnect(observe_refresh)
	audio_reload=Options.new()
	host.add_child(audio_reload)
	audio_reload.setup(output+".a.cfg","")
	check(is_equal_approx(audio_reload.sound_3d_bias,1.23456) and is_equal_approx(SoundOptions.clips.gain(false),0.76544) and audio_reload.sound_voices_volume==0.25 and audio_reload.sound_effects_volume==0.75,"Reload restores the independent bias and both category levels")
	audio_reload.free()
	stock.open()
	await submit_option_search(search,"music volume")
	var music: SpinBox=stock.controls.sound_music_volume
	var music_bus:=AudioServer.get_bus_index(SoundOptions.MUSIC_BUS)
	check(categories.current_tab==3 and music.is_visible_in_tree() and music.value==0.5 and music.min_value==0.0 and music.max_value==1.0,"Sound search finds Music Volume with the shipped bounds and default")
	await submit_option_search(music.get_line_edit(),"0")
	check(AudioServer.is_bus_mute(music_bus) and is_equal_approx(AudioServer.get_bus_volume_linear(voice_bus),0.25) and is_equal_approx(AudioServer.get_bus_volume_linear(bus),0.75),"Music preview mutes only the music bus")
	await click(cancel.get_global_rect().get_center())
	check(a.sound_music_volume==0.5 and not AudioServer.is_bus_mute(music_bus),"Cancel restores music gain immediately")
	stock.open()
	await submit_option_search(search,"music volume")
	await submit_option_search(music.get_line_edit(),"8")
	check(music.value==1.0,"Music gain is capped to the stock maximum")
	await click(stock.controls.sound_music_volume_reset.get_global_rect().get_center())
	check(music.value==0.5,"Music Volume reset restores the shipped default")
	await submit_option_search(music.get_line_edit(),"0.38125")
	await click(save.get_global_rect().get_center())
	audio_reload=Options.new()
	host.add_child(audio_reload)
	audio_reload.setup(output+".a.cfg","")
	check(is_equal_approx(audio_reload.sound_music_volume,0.38125) and is_equal_approx(AudioServer.get_bus_volume_linear(music_bus),0.38125),"Music Volume saves and reloads its unsnapped value")
	audio_reload.free()
	stock.open()
	await submit_option_search(search,"streaming audio volume")
	var streams: SpinBox=stock.controls.sound_streams_volume
	var streams_bus:=AudioServer.get_bus_index(SoundOptions.STREAMS_BUS)
	check(categories.current_tab==3 and streams.is_visible_in_tree() and streams.value==0.5 and streams.min_value==0.0 and streams.max_value==1.0,"Sound search finds Streaming Audio Volume with native bounds and default")
	await submit_option_search(streams.get_line_edit(),"-2")
	check(streams.value==0.0 and AudioServer.is_bus_mute(streams_bus) and is_equal_approx(AudioServer.get_bus_volume_linear(music_bus),0.38125),"The preview clamps to zero and only mutes the server streams category")
	await click(cancel.get_global_rect().get_center())
	check(a.sound_streams_volume==0.5 and not AudioServer.is_bus_mute(streams_bus),"Cancel restores the server streams mix")
	stock.open()
	await submit_option_search(search,"streaming audio volume")
	await submit_option_search(streams.get_line_edit(),"1.1")
	check(streams.value==1.0 and AudioServer.get_bus_volume_linear(streams_bus)==1.0,"Numeric input clamps to the native upper bound")
	await click(stock.controls.sound_streams_volume_reset.get_global_rect().get_center())
	check(streams.value==0.5 and is_equal_approx(AudioServer.get_bus_volume_linear(streams_bus),0.5),"Reset previews the original half-gain value")
	await submit_option_search(streams.get_line_edit(),"0.3725")
	await click(save.get_global_rect().get_center())
	audio_reload=Options.new()
	host.add_child(audio_reload)
	audio_reload.setup(output+".a.cfg","")
	check(is_equal_approx(audio_reload.sound_streams_volume,0.3725) and is_equal_approx(AudioServer.get_bus_volume_linear(streams_bus),0.3725),"Save and fresh-owner reload preserve real-number gain")
	audio_reload.free()
	var camera := Camera3D.new()
	host.add_child(camera)
	var follow := EdgeProbe.new()
	host.add_child(follow)
	var entry := preload("res://systems/native_render/entry_camera.gd").new()
	entry.anchor(camera,follow,Vector3.ZERO,{},a.camera_mode)
	a.camera_mode_changed.connect(follow.set_follow_mode)
	stock.open()
	await submit_option_search(search,"camera mode")
	var camera_choice: OptionButton = stock.controls.camera_mode
	check(categories.get_tab_title(categories.current_tab)=="Input" and camera_choice.is_visible_in_tree() and a.camera_mode==1 and camera_choice.selected==0,"Input search selects Camera Mode with Top Down as default")
	check(camera_choice.get_item_text(0)=="Top Down" and camera_choice.get_item_text(1)=="Chase Cam" and camera_choice.get_item_text(2)=="Driving Camera Mode" and camera_choice.get_item_id(1)==0,"Camera labels and enum order match the installed TLK and registry")
	await click(camera_choice.get_global_rect().get_center())
	var popup := camera_choice.get_popup()
	check(popup.visible,"Click opens the camera mode choices")
	if popup.visible:
		# Give this headless fixture a way to activate the native popup item
		# through a key event without relying on platform window focus.
		var event := InputEventKey.new()
		event.keycode=KEY_F8; event.pressed=true
		var shortcut := Shortcut.new()
		shortcut.events=[event]
		popup.set_item_shortcut(1,shortcut)
		popup.activate_item_by_event(event)
		popup.hide()
		await process_frame
	check(a.camera_mode==0 and follow.follow_state.state.mode==0,"Choosing the second row applies Chase Cam immediately using its native ID")
	await click(cancel.get_global_rect().get_center())
	check(a.camera_mode==1 and follow.follow_state.state.mode==1,"Cancel restores Top Down on the same follow controller")
	stock.open()
	await submit_option_search(search,"camera mode")
	camera_choice.item_selected.emit(2)
	await click(stock.controls.camera_mode_reset.get_global_rect().get_center())
	check(a.camera_mode==1 and follow.follow_state.state.mode==1 and camera_choice.selected==0,"Reset previews Top Down and restores the first choice")
	camera_choice.item_selected.emit(2)
	await click(save.get_global_rect().get_center())
	var camera_reload:=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(camera_reload.camera_mode==2 and follow.follow_state.state.mode==2,"Save and reopen preserve the Driving Camera Mode ID")
	camera_reload.set_camera_mode(3)
	check(camera_reload.camera_mode==2,"Invalid camera IDs leave the live and committed choice alone")
	camera_reload.free()
	a.camera_edge_turning_changed.connect(func(enabled: bool):follow.edge_turning=enabled)
	follow.edge_turning=a.camera_edge_turning
	follow.set_follow_mode(1)
	stock.open()
	await submit_option_search(search,"screen edge camera turning")
	var edge: CheckBox=stock.controls.camera_edge_turning
	check(categories.get_tab_title(categories.current_tab)=="Input" and edge.is_visible_in_tree() and edge.button_pressed and CameraController.screen_edge_rate(Vector2i(0,200),Vector2i(1000,500))==75.0 and CameraController.screen_edge_rate(Vector2i(999,200),Vector2i(1000,500))==-75.0,"Screen-edge search finds the stock enabled default with exact left and right rates")
	var initial_yaw: float=follow.follow_state.state.yaw
	follow.pointer=Vector2i(1,1)
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(follow.follow_state.state.yaw==initial_yaw and CameraController.screen_edge_rate(Vector2i(0,-1),Vector2i(1000,500))==0.0,"An interior or outside pixel does not turn the camera")
	follow.pointer=Vector2i(0,200)
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(is_equal_approx(follow.follow_state.state.yaw,initial_yaw+7.5),"The leftmost pixel adds 75 degrees per second through the live controller")
	await click(edge.get_global_rect().get_center())
	var turned_yaw: float=follow.follow_state.state.yaw
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(not a.camera_edge_turning and follow.follow_state.state.yaw==turned_yaw,"Unchecking stops the live edge rate immediately")
	await click(cancel.get_global_rect().get_center())
	follow.pointer=Vector2i(999,200)
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(a.camera_edge_turning and is_equal_approx(follow.follow_state.state.yaw,initial_yaw),"Cancel resumes the corresponding negative right-edge rate")
	stock.open()
	await submit_option_search(search,"screen edge camera turning")
	await click(edge.get_global_rect().get_center())
	await click(stock.controls.camera_edge_turning_reset.get_global_rect().get_center())
	check(a.camera_edge_turning and edge.button_pressed,"Reset restores the shipped enabled choice")
	await click(edge.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(not camera_reload.camera_edge_turning and camera_reload.camera_mode==2,"Save and reopen keep both independent Camera choices")
	camera_reload.free()
	a.camera_turn_speed_changed.connect(func(value: float):follow.turn_speed=value)
	stock.open()
	await submit_option_search(search,"camera turn speed")
	var speed: SpinBox=stock.controls.camera_turn_speed
	check(categories.get_tab_title(categories.current_tab)=="Input" and speed.is_visible_in_tree() and speed.value==1.0 and speed.min_value==1.0 and speed.max_value==10.0,"Camera Turn Speed has the stock label, default and bounds")
	await submit_option_search(speed.get_line_edit(),"2")
	speed.get_line_edit().release_focus()
	follow.camera_keys[KEY_HOME]=true
	var yaw_before: float=follow.follow_state.state.yaw
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(is_equal_approx(follow.follow_state.state.yaw,yaw_before+15.0),"Preview doubles the existing keyboard yaw rate")
	follow.edge_turning=true
	follow.pointer=Vector2i(0,200)
	yaw_before=follow.follow_state.state.yaw
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(is_equal_approx(follow.follow_state.state.yaw,yaw_before+30.0),"The multiplier applies to the combined keyboard and edge yaw")
	follow.camera_keys.clear()
	follow.edge_turning=false
	await click(cancel.get_global_rect().get_center())
	check(a.camera_turn_speed==1.0 and follow.turn_speed==1.0,"Cancel rolls back the live camera rate")
	stock.open()
	await submit_option_search(search,"camera turn speed")
	await submit_option_search(speed.get_line_edit(),"0")
	check(speed.value==1.0,"Typed turn speed clamps to the original lower bound")
	await submit_option_search(speed.get_line_edit(),"13.25")
	check(speed.value==10.0,"Typed turn speed clamps to the original upper bound")
	await click(stock.controls.camera_turn_speed_reset.get_global_rect().get_center())
	check(speed.value==1.0 and follow.turn_speed==1.0,"Reset previews the stock multiplier")
	await submit_option_search(speed.get_line_edit(),"4.18725")
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(is_equal_approx(camera_reload.camera_turn_speed,4.18725) and is_equal_approx(follow.turn_speed,4.18725),"Camera Turn Speed saves and reloads the typed value")
	camera_reload.free()
	a.camera_wheel_sensitivity_changed.connect(func(value: float):follow.wheel_sensitivity=value)
	stock.open()
	await submit_option_search(search,"mouse wheel sensitivity")
	var wheel: SpinBox=stock.controls.camera_wheel_sensitivity
	check(categories.get_tab_title(categories.current_tab)=="Input" and wheel.is_visible_in_tree() and wheel.value==3.0 and wheel.min_value==1.0 and wheel.max_value==10.0,"Mouse Wheel Sensitivity shows the stock label, default and bounds")
	var scroll := InputEventMouseButton.new()
	scroll.button_index=MOUSE_BUTTON_WHEEL_UP
	scroll.pressed=true
	scroll.position=Vector2(12,700)
	scroll.global_position=scroll.position
	scroll.factor=1.0
	root.push_input(scroll,true)
	await process_frame
	check(follow.follow_state.state.zoomImpulse==22.5,"One wheel notch reaches the camera at the stock default rate")
	follow.follow_state.state.zoomImpulse=0.0
	await submit_option_search(wheel.get_line_edit(),"2")
	scroll.button_index=MOUSE_BUTTON_WHEEL_DOWN
	scroll.factor=2.0
	root.push_input(scroll,true)
	await process_frame
	check(follow.follow_state.state.zoomImpulse==-30.0,"Two wheel notches use the live multiplier and correct direction")
	follow.follow_state.state.zoomImpulse=0.0
	wheel.get_line_edit().release_focus()
	follow.camera_keys[KEY_PAGEUP]=true
	var old_distance: float=follow.follow_state.state.distance
	follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
	check(is_equal_approx(follow.follow_state.state.distance,old_distance*pow(2.0,-0.375)),"Wheel sensitivity does not change the fixed keyboard zoom rate")
	follow.camera_keys.clear()
	await click(cancel.get_global_rect().get_center())
	check(a.camera_wheel_sensitivity==3.0 and follow.wheel_sensitivity==3.0,"Cancel restores the active wheel multiplier")
	stock.open()
	await submit_option_search(search,"mouse wheel sensitivity")
	await submit_option_search(wheel.get_line_edit(),"0")
	check(wheel.value==1.0,"Typed wheel sensitivity clamps to the lower bound")
	await submit_option_search(wheel.get_line_edit(),"15")
	check(wheel.value==10.0,"Typed wheel sensitivity clamps to the upper bound")
	await click(stock.controls.camera_wheel_sensitivity_reset.get_global_rect().get_center())
	check(wheel.value==3.0 and follow.wheel_sensitivity==3.0,"Reset previews the stock wheel multiplier")
	await submit_option_search(wheel.get_line_edit(),"5.375")
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(camera_reload.camera_wheel_sensitivity==5.375 and camera_reload.camera_turn_speed==4.18725,"Save and reopen preserve separate wheel and turn values")
	camera_reload.free()
	var camera_limits=preload("res://systems/native_data/camera_limits.gd")
	a.camera_limit_changed.connect(follow.set_preferred_limit)
	stock.open()
	categories.current_tab=4
	check(stock.controls.advanced_camera.is_visible_in_tree() and not stock.controls.minPitch.is_visible_in_tree(),"The Input camera limits start in the Advanced group")
	await process_frame
	categories.get_tab_control(4).ensure_control_visible(stock.controls.advanced_camera)
	await process_frame
	var advanced_rect: Rect2=stock.controls.advanced_camera.get_global_rect()
	await click(Vector2(advanced_rect.position.x+12.0,advanced_rect.get_center().y))
	check(stock.controls.minPitch.is_visible_in_tree(),"Expanding Camera Advanced shows the camera limits")
	advanced_rect=stock.controls.advanced_camera.get_global_rect()
	await click(Vector2(advanced_rect.position.x+12.0,advanced_rect.get_center().y))
	var initial_camera_preferences:=FileAccess.get_file_as_string(output+".a.cfg")
	var test_limits: Dictionary={"minPitch":53.125,"maxPitch":46.25,"minDist":23.5,"maxDist":17.875}
	for field: String in test_limits:
		var spec: Dictionary=camera_limits.DEFINITIONS[field]
		var limit: SpinBox=stock.controls[field]
		var axis: String="pitch" if field.ends_with("Pitch") else "distance"
		await submit_option_search(search,spec.label.to_lower())
		check(limit.is_visible_in_tree() and not stock.controls.advanced_camera.is_visible_in_tree() and limit.value==camera_limits.DEFAULTS[field] and limit.min_value==spec.minimum and limit.max_value==spec.maximum,spec.label+" is directly searchable with stock default and bounds")
		await submit_option_search(limit.get_line_edit(),"-999")
		check(limit.value==spec.minimum and a.camera_limits[field]==spec.minimum,spec.label+" clamps a below-range edit")
		await submit_option_search(limit.get_line_edit(),"999")
		check(limit.value==spec.maximum and a.camera_limits[field]==spec.maximum,spec.label+" clamps an above-range edit")
		await submit_option_search(limit.get_line_edit(),str(test_limits[field]))
		follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
		check(a.camera_limits[field]==test_limits[field] and follow.follow_state.state[axis]==test_limits[field],spec.label+" previews fractional input in the live camera clamp")
		await click(stock.controls[field+"_reset"].get_global_rect().get_center())
		follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
		check(limit.value==camera_limits.DEFAULTS[field] and follow.follow_state.state[axis]==(50.0 if axis=="pitch" else 20.0),spec.label+" reset restores the live default")
		await submit_option_search(limit.get_line_edit(),str(test_limits[field]))
		check(FileAccess.get_file_as_string(output+".a.cfg")==initial_camera_preferences,spec.label+" preview leaves disk unchanged")
		await click(cancel.get_global_rect().get_center())
		follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
		check(a.camera_limits[field]==camera_limits.DEFAULTS[field] and follow.follow_state.state[axis]==(50.0 if axis=="pitch" else 20.0),spec.label+" Cancel restores active limits")
		stock.open()
	for field: String in test_limits:
		var limit: SpinBox=stock.controls[field]
		await submit_option_search(search,camera_limits.DEFINITIONS[field].label.to_lower())
		await submit_option_search(limit.get_line_edit(),str(test_limits[field]))
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(camera_reload.camera_limits==test_limits,"Save and reopen preserve all four independently entered camera limits")
	camera_reload.free()
	for mode in [0,1,2]:
		follow.set_follow_mode(mode)
		follow.follow_frame(Vector3.ZERO,0.0,0,0.1)
		check(follow.follow_state.state.pitch==test_limits.minPitch and follow.follow_state.state.distance==test_limits.minDist,"Follow applies the lower bound last with inverted pairs in camera mode %d"%mode)
	var Cursor=preload("res://systems/native_mouse_cursor.gd")
	var pointer=Cursor.new()
	host.add_child(pointer)
	pointer.set_process(false)
	a.hardware_mouse_pointer_changed.connect(pointer.set_hardware_enabled)
	stock.open()
	await submit_option_search(search,"use hardware mouse pointer")
	var hardware: CheckBox=stock.controls.hardware_mouse_pointer
	check(categories.get_tab_title(categories.current_tab)=="Input" and hardware.is_visible_in_tree() and hardware.button_pressed and pointer.hardware_enabled,"The stock Mouse checkbox defaults to hardware and is searchable")
	await click(hardware.get_global_rect().get_center())
	check(not hardware.button_pressed and not a.hardware_mouse_pointer and not pointer.hardware_enabled,"Clicking the checkbox previews software cursor mode through the cursor owner")
	await click(stock.controls.hardware_mouse_pointer_reset.get_global_rect().get_center())
	check(hardware.button_pressed and pointer.hardware_enabled,"Reset restores the hardware cursor")
	await click(hardware.get_global_rect().get_center())
	await click(cancel.get_global_rect().get_center())
	check(a.hardware_mouse_pointer and pointer.hardware_enabled,"Cancel restores the committed cursor backend")
	stock.open()
	await submit_option_search(search,"use hardware mouse pointer")
	await click(hardware.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(not camera_reload.hardware_mouse_pointer and not pointer.hardware_enabled,"Save and reopen preserve software cursor preference")
	camera_reload.free()
	pointer.free()
	a.dialog_zoom_changed.connect(follow.set_dialog_zoom)
	stock.open()
	await submit_option_search(search,"enable dialog zoom")
	var dialog_zoom: CheckBox=stock.controls.dialog_zoom
	check(categories.get_tab_title(categories.current_tab)=="Input" and dialog_zoom.is_visible_in_tree() and dialog_zoom.button_pressed,"Enable Dialog Zoom is on by default and searchable under Input")
	await click(dialog_zoom.get_global_rect().get_center())
	follow.receive_dialog({"kind":"dialog-entry","speakerId":91})
	follow.receive_dialog({"kind":"dialog-replies","firstCount":1,"flag1":false})
	check(not a.dialog_zoom and follow.follow_state.dialog_camera.is_empty(),"Unchecking the setting skips the next conversation zoom")
	await click(stock.controls.dialog_zoom_reset.get_global_rect().get_center())
	follow.receive_dialog({"kind":"dialog-replies","firstCount":1,"flag1":true})
	check(dialog_zoom.button_pressed and follow.follow_state.dialog_camera.is_empty(),"Reset enables zoom and a server-suppressed reply leaves it inactive")
	follow.receive_dialog({"kind":"dialog-replies","firstCount":1,"flag1":false})
	check(follow.follow_state.dialog_camera.get("speaker")==91,"A qualifying reply starts the active camera on the entry speaker")
	await click(dialog_zoom.get_global_rect().get_center())
	check(not a.dialog_zoom and follow.follow_state.dialog_camera.get("phase")==1,"The live preference change leaves the current transition until the next dialog message")
	await click(cancel.get_global_rect().get_center())
	check(a.dialog_zoom and follow.dialog_zoom_enabled,"Cancel restores the active dialog zoom preference")
	follow.receive_dialog({"kind":"dialog-close"})
	check(follow.follow_state.dialog_camera.get("phase")==2,"Closing the enabled conversation returns to the pre-dialog view")
	follow.clear_dialog_camera()
	stock.open()
	await submit_option_search(search,"enable dialog zoom")
	await click(dialog_zoom.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(not camera_reload.dialog_zoom and not follow.dialog_zoom_enabled,"Save and reopen preserve disabled Dialog Zoom")
	camera_reload.free()
	stock.open()
	await submit_option_search(search,"shift walk mode inverted")
	var invert_shift: CheckBox=stock.controls.invert_shift_walk
	check(invert_shift.get_parent().get_child(0).text == "Shift Walk Mode Inverted", "The Shift inversion row uses the shipped Keyboard caption")
	check(categories.get_tab_title(categories.current_tab)=="Input" and invert_shift.is_visible_in_tree() and not invert_shift.button_pressed,"Shift Walk Mode Inverted is off by default under Input")
	await click(invert_shift.get_global_rect().get_center())
	check(a.invert_shift_walk,"Clicking the checkbox applies the inversion immediately")
	await click(stock.controls.invert_shift_walk_reset.get_global_rect().get_center())
	check(not a.invert_shift_walk and not invert_shift.button_pressed,"Reset restores the stock click gait preference")
	await click(invert_shift.get_global_rect().get_center())
	await click(cancel.get_global_rect().get_center())
	check(not a.invert_shift_walk,"Cancel restores the committed click gait preference")
	stock.open()
	await submit_option_search(search,"shift walk mode inverted")
	await click(invert_shift.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	camera_reload=Options.new(); host.add_child(camera_reload); camera_reload.setup(output+".a.cfg","")
	check(camera_reload.invert_shift_walk,"Save and reopen preserve inverted click gait")
	camera_reload.free()
	var identity_messages: Array[Dictionary] = []
	stock.identity_request = func(message: Dictionary): identity_messages.append(message)
	stock.open()
	await submit_option_search(search,"player name")
	var player_name: LineEdit = stock.controls.player_name
	check(player_name.get_parent().get_child(0).text == "Player Name", "Player Name uses the shipped English caption from TLK 80")
	check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and player_name.is_visible_in_tree() and not player_name.editable and identity_messages.back().operation=="load","The Multiplayer Player Name waits for the existing default owner")
	stock.receive_player_name({"requestId":identity_messages.back().requestId,"accepted":true,"name":"Saved PC"})
	check(player_name.text=="Saved PC" and player_name.editable and player_name.max_length==32,"The stock row presents the committed default and original 32-character field")
	await submit_option_search(player_name," .Éowyn! ")
	check(player_name.text=="Éowyn " and identity_messages.size()==1,"Enter filters the draft with the native name rules while retaining its trailing space")
	await click(cancel.get_global_rect().get_center())
	check(identity_messages.size()==1 and not stock.visible,"Cancel leaves the saved default untouched")
	stock.open()
	await submit_option_search(search,"player name")
	stock.receive_player_name({"requestId":identity_messages.back().requestId,"accepted":true,"name":"Saved PC"})
	await click(stock.controls.player_name_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var current_identity_request: int = identity_messages.back().requestId
	check(stock.visible and stock.identity_saving and save.disabled and identity_messages.back().name=="","Reset submits an empty name only after Save and waits for persistence")
	stock.receive_player_name({"requestId":current_identity_request-1,"accepted":true,"name":"Stale"})
	check(stock.identity_saving and stock.visible,"Stale replies do not finish a later settings edit")
	stock.receive_player_name({"requestId":current_identity_request,"accepted":false,"text":"Test storage refusal"})
	check(stock.visible and not save.disabled and stock.controls.save_error.visible and player_name.text.is_empty(),"A storage refusal keeps the draft and allows retry")
	await click(save.get_global_rect().get_center())
	stock.receive_player_name({"requestId":identity_messages.back().requestId,"accepted":true,"name":""})
	check(not stock.visible and stock.saved_player_name.is_empty(),"The accepted response closes the stock edit and clears the default")
	stock.identity_request=Callable()
	stock.open()
	await submit_option_search(search,"display loadscreen hints")
	var loadscreen_hints: CheckBox=stock.controls.display_loadscreen_hints_in_chatlog
	check(categories.get_tab_title(categories.current_tab)=="UI" and loadscreen_hints.is_visible_in_tree() and loadscreen_hints.button_pressed,"The stock UI hint logging preference is visible and defaults on")
	check(loadscreen_hints.get_parent().get_child(0).text=="Display Loadscreen Hints In Chatlog","The loading hint option uses the stock generated caption")
	var before_hints := FileAccess.get_file_as_string(output+".a.cfg")
	await click(loadscreen_hints.get_global_rect().get_center())
	check(not a.display_loadscreen_hints_in_chatlog and FileAccess.get_file_as_string(output+".a.cfg")==before_hints,"Toggling hint logging changes live settings without writing the draft")
	await click(cancel.get_global_rect().get_center())
	check(a.display_loadscreen_hints_in_chatlog,"Cancel restores the previous hint logging state")
	stock.open()
	await submit_option_search(search,"ui.display-loadscreen-hints-in-chatlog")
	await click(loadscreen_hints.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var hints_reload:=Options.new(); host.add_child(hints_reload); hints_reload.setup(output+".a.cfg","")
	check(not hints_reload.display_loadscreen_hints_in_chatlog,"Save preserves disabled hint logging after reloading preferences")
	hints_reload.free()
	stock.open()
	await submit_option_search(search,"display loadscreen hints")
	await click(stock.controls.display_loadscreen_hints_in_chatlog_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	check(a.display_loadscreen_hints_in_chatlog and saved.load(a.preference_path)==OK and saved.get_value("ui","display-loadscreen-hints-in-chatlog",false),"Saving Reset restores the stock on value")
	stock.open()
	await submit_option_search(search,"hide quick chat text")
	var hide_quick_chat: CheckBox=stock.controls.hide_quick_chat_log
	check(categories.get_tab_title(categories.current_tab)=="UI" and hide_quick_chat.is_visible_in_tree() and not hide_quick_chat.button_pressed,"The stock Quick Chat log preference is visible and defaults off")
	check(hide_quick_chat.get_parent().get_child(0).text=="Hide Quick Chat Text In Chat Window","Quick Chat uses the stock generated caption")
	var before_quick_chat:=FileAccess.get_file_as_string(a.preference_path)
	await click(hide_quick_chat.get_global_rect().get_center())
	check(a.hide_quick_chat_log and FileAccess.get_file_as_string(a.preference_path)==before_quick_chat,"Toggling Quick Chat log visibility previews without writing the draft")
	await click(cancel.get_global_rect().get_center())
	check(not a.hide_quick_chat_log,"Cancel rolls back Quick Chat log visibility")
	stock.open()
	await submit_option_search(search,"ui.hide-quick-chat-text-in-chat-window")
	await click(hide_quick_chat.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var quick_chat_reload:=Options.new(); host.add_child(quick_chat_reload); quick_chat_reload.setup(a.preference_path,"")
	check(quick_chat_reload.hide_quick_chat_log,"Save preserves Quick Chat log visibility after reload")
	quick_chat_reload.free()
	stock.open()
	await submit_option_search(search,"hide quick chat text")
	await click(stock.controls.hide_quick_chat_log_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	check(not a.hide_quick_chat_log and saved.load(a.preference_path)==OK and not saved.get_value("ui","hide-quick-chat-text-in-chat-window",true),"Saving Reset restores the default off value")
	await check_radial_grouping(stock,a,search,save,cancel)
	await check_postprocess_preferences(stock,a,search,save,cancel)
	await check_maximum_dynamic_lights(stock,a,search,save,cancel)
	await check_enhanced_light_curve(stock,a,search,save,cancel)
	await check_visual_quality(stock,a,search,save,cancel)
	await check_creature_environment_mapping(stock,a,search,save,cancel)
	await check_creature_wind(stock,a,search,save,cancel)
	await check_anisotropy(stock,a,search,save,cancel)
	await check_targeting_feedback(stock,a,search,save,cancel)
	await check_large_dialog_font(stock,a,search,save,cancel)
	await check_keyhole_preferences(stock,a,search,save,cancel)
	await check_stock_window_mode(stock,a,search,save,cancel)
	await check_trap_palette(stock,a,search,save,cancel)
	await check_spell_targeting_preferences(stock,a,search,save,cancel)
	await check_movie_options(stock,a,search,save,cancel)
	stock.open()
	var before_host_clicks := FileAccess.get_file_as_string(output+".a.cfg")
	for id: String in stock.controls:
		if not id.begins_with("host_") and id != "focus_loss":
			continue
		var placeholder: Control = stock.controls[id]
		var inputs: Array[StringName] = []
		if placeholder is BaseButton:
			check(placeholder.disabled, "Authority-only button is disabled: " + id)
			inputs.assign([&"pressed", &"toggled"])
			if placeholder is OptionButton:
				inputs.append(&"item_selected")
		elif placeholder is SpinBox:
			check(not placeholder.editable, "Authority-only numeric setting is read-only: " + id)
			inputs.append(&"value_changed")
		elif placeholder is LineEdit:
			check(not placeholder.editable, "Authority-only text setting is read-only: " + id)
			inputs.assign([&"text_changed", &"text_submitted"])
		else:
			check(false, "Unverified authority-only control type: " + id)
		check(placeholder.focus_mode == Control.FOCUS_NONE, "Authority-only control cannot take focus: " + id)
		for input: StringName in inputs:
			for connection: Dictionary in placeholder.get_signal_connection_list(input):
				var receiver: Object = connection.callable.get_object()
				check(receiver == placeholder or (receiver is Node and placeholder.is_ancestor_of(receiver)),
					"Authority-only control has no external action for %s: %s" % [input, id])
	await submit_option_search(search,"ruleset.difficulty")
	var difficulty: OptionButton = stock.controls.host_difficulty
	check(categories.get_tab_title(categories.current_tab)=="Game" and difficulty.is_visible_in_tree() and difficulty.disabled and difficulty.tooltip_text.contains("hosting"),"Difficulty is searchable in Game and explains the host requirement")
	var difficulty_items: Array = []
	for index in difficulty.item_count:
		difficulty_items.append([difficulty.get_item_text(index),difficulty.get_item_id(index)])
	check(difficulty_items==[["Easy",1],["Normal",2],["D&D Hardcore Rules",3],["Very Difficult",4]] and difficulty.get_selected_id()==1,"Difficulty shows the registered enum and default")
	await click(difficulty.get_global_rect().get_center())
	check(not difficulty.get_popup().visible and difficulty.get_selected_id()==1,"A joining client cannot open or change the host's rule selector")
	for row in [["Show Challenge Ratings","host_challenge_ratings",true],
			["Show Active Effects","host_active_effects",true],
			["Natural Ones Fail Saving Throws","host_natural_one_failure",true],
			["Always Roll Max Hitpoints on Level Up","host_max_levelup_hp",false],
			["Hide Hitpoints Gained on Level Up","host_hide_levelup_hp",false],
			["Combat Sticky Modes","host_sticky_combat_modes",false]]:
		await submit_option_search(search,row[0])
		var rule: CheckBox = stock.controls[row[1]]
		check(categories.get_tab_title(categories.current_tab)=="Game" and rule.is_visible_in_tree() and rule.disabled and rule.button_pressed==row[2] and rule.tooltip_text.contains("hosting"),"The stock host default is searchable and unavailable to guests: "+row[0])
		await click(rule.get_global_rect().get_center())
		check(rule.button_pressed==row[2],"Guest input cannot change the server's rule: "+row[0])
	await submit_option_search(search,"server name")
	var host_name: LineEdit = stock.controls.host_server_name
	check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and host_name.is_visible_in_tree() and not host_name.editable and host_name.text=="Server","Server Name is searchable with its stock default and requires a host")
	await click(host_name.get_global_rect().get_center())
	await submit_option_search(search,"post game to internet")
	var host_public: CheckBox = stock.controls.host_public_listing
	await click(host_public.get_global_rect().get_center())
	check(host_public.is_visible_in_tree() and host_public.disabled and host_public.button_pressed,"Public listing displays the stock default and cannot be toggled by a joining client")
	await submit_option_search(search,"Server Port")
	var host_port: SpinBox = stock.controls.host_server_port
	check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and host_port.is_visible_in_tree() and not host_port.editable and host_port.value==5121 and host_port.min_value==1 and host_port.max_value==65535 and host_port.step==1 and host_port.tooltip_text.contains("hosting"),"Server Port displays the stock default and bounds with its host requirement")
	var port_rect:=host_port.get_global_rect()
	await click(Vector2(port_rect.end.x-3.0,port_rect.position.y+4.0))
	await click(port_rect.get_center())
	for pressed in [true,false]:
		var up:=InputEventKey.new()
		up.keycode=KEY_UP; up.physical_keycode=KEY_UP; up.pressed=pressed
		root.push_input(up,true)
		await process_frame
	check(host_port.value==5121 and not host_port.get_line_edit().editable,"Guest pointer and keyboard input cannot change the host port")
	for row in [["Player Pausing","host_player_pausing",false],
			["Restore Spell Uses On Login","host_restore_spell_uses",false],
			["Only One Party","host_one_party",true],
			["Item Level Restrictions","host_item_level_restrictions",false],
			["Enforce Legal Characters","host_enforce_legal_characters",true]]:
		await submit_option_search(search,row[0])
		var host_rule: CheckBox=stock.controls[row[1]]
		check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and host_rule.is_visible_in_tree() and host_rule.disabled and host_rule.button_pressed==row[2] and host_rule.tooltip_text.contains("hosting"),"Stock host option displays its default and the host requirement: "+row[0])
		await click(host_rule.get_global_rect().get_center())
		check(host_rule.button_pressed==row[2],"Guest input cannot toggle "+row[0])
	await submit_option_search(search,"PVP Setting")
	var host_pvp: OptionButton=stock.controls.host_pvp_mode
	var pvp_items: Array=[]
	for index in host_pvp.item_count:
		pvp_items.append([host_pvp.get_item_text(index),host_pvp.get_item_id(index)])
	check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and host_pvp.is_visible_in_tree() and host_pvp.disabled and host_pvp.tooltip_text.contains("hosting"),"The PvP selector is searchable and requires hosting")
	check(pvp_items==[["None",0],["Party",1],["Full",2]] and host_pvp.get_selected_id()==1,"PvP shows exact stock modes in order and defaults to Party")
	await click(host_pvp.get_global_rect().get_center())
	check(not host_pvp.get_popup().visible and host_pvp.get_selected_id()==1,"Guest input cannot change the host PvP mode")
	for row in [["Min Character Level","host_min_character_level",1],["Max Character Level","host_max_character_level",40]]:
		await submit_option_search(search,row[0])
		var level: SpinBox=stock.controls[row[1]]
		check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and level.is_visible_in_tree() and not level.editable and level.value==row[2] and level.min_value==1 and level.max_value==40 and level.step==1 and level.tooltip_text.contains("hosting"),"Stock character level field displays its default and range: "+row[0])
		var target_rect:=level.get_global_rect()
		var vertical_arrow: float=target_rect.position.y+4.0 if row[2]==1 else target_rect.end.y-4.0
		await click(Vector2(target_rect.end.x-3.0,vertical_arrow))
		check(level.value==row[2],"Guest pointer input cannot edit the host rule: "+row[0])
	var multiplayer_tab:=categories.current_tab
	await submit_option_search(search,"")
	categories.current_tab=multiplayer_tab
	await process_frame
	var advanced_host: CheckBox=stock.controls.advanced_multiplayer
	var advanced_host_list: Control=stock.controls.advanced_multiplayer_controls
	check(advanced_host.is_visible_in_tree() and not advanced_host_list.is_visible_in_tree(),"Server Advanced starts collapsed for the Multiplayer page")
	categories.get_current_tab_control().ensure_control_visible(advanced_host)
	await process_frame
	await click(advanced_host.get_global_rect().get_center())
	check(advanced_host.button_pressed and advanced_host_list.is_visible_in_tree() and stock.controls.host_disallow_shouting.is_visible_in_tree(),"Advanced pointer click reveals the stock host rows")
	await click(advanced_host.get_global_rect().get_center())
	check(not advanced_host.button_pressed and not advanced_host_list.is_visible_in_tree(),"Closing Advanced collapses the host rows again")
	for row in [["Disallow Shouting","host_disallow_shouting",false],
			["Show Dm Join Messages","host_show_dm_join_messages",true],
			["Show Player Join Messages","host_show_player_join_messages",true],
			["Player Party Control","host_player_party_control",false]]:
		await submit_option_search(search,row[0])
		var host_rule: CheckBox=stock.controls[row[1]]
		check(categories.get_tab_title(categories.current_tab)=="Multiplayer" and host_rule.is_visible_in_tree() and host_rule.disabled and host_rule.button_pressed==row[2] and not advanced_host.button_pressed and host_rule.tooltip_text.contains("hosting"),"Search finds the disabled advanced host option without opening Advanced: "+row[0])
		await click(host_rule.get_global_rect().get_center())
		check(host_rule.button_pressed==row[2],"Guest input cannot toggle the advanced host rule: "+row[0])
	await submit_option_search(search,"max players")
	var host_capacity: SpinBox = stock.controls.host_max_players
	await click(host_capacity.get_global_rect().get_center())
	check(host_capacity.is_visible_in_tree() and not host_capacity.editable and host_capacity.value==6 and host_capacity.min_value==1 and host_capacity.max_value==255,"Max Players displays the original range and cannot accept client edits")
	for row in [["Player Password", "host_player_password"], ["DM Password", "host_dm_password"]]:
		await submit_option_search(search, row[0])
		var password: LineEdit = stock.controls[row[1]]
		check(password.is_visible_in_tree() and password.text.is_empty() and not password.editable and
			password.focus_mode == Control.FOCUS_NONE and password.tooltip_text.contains("hosting"),
			"Stock host password is visible, empty and read-only: " + row[0])
		await click(password.get_global_rect().get_center())
		var key := InputEventKey.new()
		key.keycode = KEY_A
		key.unicode = 97
		key.pressed = true
		root.push_input(key, true)
		await process_frame
		key.pressed = false
		root.push_input(key, true)
		await process_frame
		check(password.text.is_empty() and not password.has_focus(), "Guest input leaves host password empty: " + row[0])
	await submit_option_search(search, "Autosave Interval")
	var interval: SpinBox = stock.controls.host_autosave_interval
	check(interval.is_visible_in_tree() and not interval.editable and interval.value == 5 and interval.min_value == 1 and
		interval.max_value == 30 and interval.tooltip_text.contains("hosting"), "Autosave Interval exposes the stock default and bounds")
	var interval_rect := interval.get_global_rect()
	await click(Vector2(interval_rect.end.x - 3, interval_rect.position.y + 4))
	check(interval.value == 5, "Guest input leaves the host autosave interval unchanged")
	await submit_option_search(search, "Vault Characters")
	var vault_mode: OptionButton = stock.controls.host_vault_mode
	check(vault_mode.is_visible_in_tree() and vault_mode.disabled and vault_mode.focus_mode == Control.FOCUS_NONE and
		vault_mode.get_selected_id() == 1 and vault_mode.get_item_id(1) == 0 and
		vault_mode.get_item_text(0) == "Server" and vault_mode.get_item_text(1) == "Local",
		"Vault Characters displays the stock Server default and Local alternative without host access")
	await click(vault_mode.get_global_rect().get_center())
	check(not vault_mode.get_popup().visible and vault_mode.get_selected_id() == 1, "Guest input cannot open the vault selector")
	for row in [["Autosave Enabled", "host_autosave_enabled"],
			["Vault Suppress Base", "host_vault_suppress_base"], ["Vault Sticky Player Names", "host_vault_sticky_player_names"],
			["Vault By Player Name", "host_vault_by_player_name"], ["Vault Backup Server Characters", "host_vault_backup_server_characters"]]:
		await submit_option_search(search, row[0])
		var host_rule: CheckBox = stock.controls[row[1]]
		check(host_rule.is_visible_in_tree() and host_rule.disabled and host_rule.focus_mode == Control.FOCUS_NONE and
			not host_rule.button_pressed and host_rule.tooltip_text.contains("hosting"), "Host-only stock default Off and its reason: " + row[0])
		await click(host_rule.get_global_rect().get_center())
		check(not host_rule.button_pressed, "Guest input leaves the host preference untouched: " + row[0])
	for row in [["Tweaks 2da User Cache Size", "host_2da_user_cache_size", 10, 1, 1000],
			["Tweaks Power Saving Clients Required To Disable", "host_power_saving_clients_required", 1, 0, 255],
			["Tweaks Message Limit", "host_message_limit", 400, 400, 65535],
			["Tweaks Message Limit Loading", "host_message_limit_loading", 2000, 400, 65535],
			["Tweaks Game Obj Update Interval", "host_object_update_interval", 200000, 0, 500000],
			["Tweaks Game Obj Update Interval Loading", "host_object_update_interval_loading", 20000, 0, 500000],
			["Combat Max Attack Bonus", "host_combat_max_attack_bonus", 20, 0, 255],
			["Combat Max Damage Bonus", "host_combat_max_damage_bonus", 100, 0, 255],
			["Combat Max Saving Throw Bonus", "host_combat_max_saving_throw_bonus", 20, 0, 255],
			["Combat Max Ability Bonus", "host_combat_max_ability_bonus", 12, 0, 255],
			["Combat Max Ability Penalty", "host_combat_max_ability_penalty", 30, 0, 255],
			["Combat Max Skill Bonus", "host_combat_max_skill_bonus", 50, 0, 255],
			["Nwscript Debugger Port", "host_debugger_port", 5122, 1, 65535]]:
		await submit_option_search(search, row[0])
		var number: SpinBox = stock.controls[row[1]]
		check(number.is_visible_in_tree() and not number.editable and number.focus_mode == Control.FOCUS_NONE and
			number.value == row[2] and number.min_value == row[3] and number.max_value == row[4] and
			number.step == 1 and number.tooltip_text.contains("hosting"), "Stock host integer and bounds: " + row[0])
		var bounds := number.get_global_rect()
		await click(Vector2(bounds.end.x - 3, bounds.position.y + 4))
		check(number.value == row[2], "Guest input leaves host integer untouched: " + row[0])
	for row in [["Net Accept Relayed Connections", "host_accept_relayed_connections", true],
			["Encounters Always Reset", "host_encounters_always_reset", false],
			["Validate Spells", "host_validate_spells", true],
			["Log Creature Deaths Enabled", "host_log_creature_deaths", false],
			["Log Debug Mode Sends To Players Enabled", "host_log_debug_sends_to_players", true],
			["Debug Scriptvm", "host_debug_scriptvm", false],
			["Nwscript Debugger Enabled", "host_debugger_enabled", false],
			["Campaigndb Storage Compression Enabled", "host_campaigndb_compression", true]]:
		await submit_option_search(search, row[0])
		var host_check: CheckBox = stock.controls[row[1]]
		check(host_check.is_visible_in_tree() and host_check.disabled and host_check.focus_mode == Control.FOCUS_NONE and
			host_check.button_pressed == row[2] and host_check.tooltip_text.contains("hosting"), "Stock host toggle and default: " + row[0])
		await click(host_check.get_global_rect().get_center())
		check(host_check.button_pressed == row[2], "Guest input leaves host toggle untouched: " + row[0])
	await submit_option_search(search, "Nwscript Debugger Address")
	var debugger_address: LineEdit = stock.controls.host_debugger_address
	check(debugger_address.is_visible_in_tree() and not debugger_address.editable and debugger_address.focus_mode == Control.FOCUS_NONE and
		debugger_address.text == "127.0.0.1" and debugger_address.tooltip_text.contains("hosting"), "Stock debugger address is visible and read-only")
	await click(debugger_address.get_global_rect().get_center())
	check(debugger_address.text == "127.0.0.1" and not debugger_address.has_focus(), "Guests cannot focus or edit the host debugger address")
	await click(save.get_global_rect().get_center())
	check(not stock.visible and FileAccess.get_file_as_string(output+".a.cfg")==before_host_clicks,"Input on the disabled host-only rows writes no client preference")
	committed = FileAccess.get_file_as_string(output+".a.cfg")
	stock.open()
	stock.controls.tooltip_delay.value=245000
	stock.close_button.pressed.emit()
	check(not stock.visible and a.tooltip_delay_usec==100000 and FileAccess.get_file_as_string(output+".a.cfg")==committed,"Closing the window restores a pending tooltip change")
	stock.open()
	stock.controls.gamma.value=4.5
	stock.hide()
	check(a.gamma_value==3.5 and a.stock_edit_originals.is_empty(),"The hide path used for Escape and session changes rolls back the live preview")
	stock.open()
	stock.controls.gamma.value=4.5
	a.preference_path=output+".missing/settings.cfg"
	stock.save_and_close()
	check(stock.visible and stock.controls.save_error.visible and a.gamma_value==4.5 and not a.stock_edit_originals.is_empty(),"A write failure keeps the edit open so it can be retried or canceled")
	a.preference_path=output+".a.cfg"
	stock.save_and_close()
	saved.load(output+".a.cfg")
	check(not stock.visible and saved.get_value("rendering","gamma",-1)==4.5,"Retrying a failed Save commits the pending value once")
	var reopened:=Options.new(); host.add_child(reopened); reopened.setup(output+".a.cfg","")
	check(reopened.gore==0 and reopened.gamma_value==4.5 and reopened.tooltip_doubletap_ms==330,"A fresh settings owner reloads the committed stock values")
	reopened.free()
	stock.open(); await process_frame
	var codepage: OptionButton=stock.controls.legacy_codepage
	check(not codepage.is_visible_in_tree() and codepage.get_selected_id()==0,"Codepage starts blank in the collapsed advanced group")
	await submit_option_search(search,"game.language.codepage")
	check(codepage.is_visible_in_tree() and categories.current_tab==0 and Array([0,1,2,3]).map(func(index):return codepage.get_item_text(index))==["","cp1250","cp1251","cp1252"],"Codepage search and the four stock choices are available")
	await choose_option(codepage,2)
	check(a.legacy_codepage==1251 and Options.TextEncoding.legacy_codepage==0 and stock.controls.legacy_codepage_status.text=="*•","Selecting CP1251 changes the pending option and leaves the startup decoder alone")
	await click(cancel.get_global_rect().get_center())
	check(a.legacy_codepage==0 and saved.load(a.preference_path)==OK and not saved.has_section_key("game.language","codepage"),"Cancel discards the restart-only edit")
	stock.open(); await submit_option_search(search,"Codepage Override")
	await choose_option(codepage,2); await click(save.get_global_rect().get_center())
	reopened=Options.new(); host.add_child(reopened); reopened.setup(a.preference_path,"")
	check(not stock.visible and reopened.legacy_codepage==1251 and saved.load(a.preference_path)==OK and saved.get_value("game.language","codepage")=="cp1251" and Options.TextEncoding.legacy_codepage==0,"Save persists the selected name for the next startup without reconfiguring the active decoder")
	reopened.free()
	stock.open(); await submit_option_search(search,"Codepage Override")
	await click(stock.controls.legacy_codepage_reset.get_global_rect().get_center())
	check(a.legacy_codepage==0 and codepage.get_selected_id()==0,"Reset stages the empty stock value")
	await click(save.get_global_rect().get_center())
	check(saved.load(a.preference_path)==OK and saved.get_value("game.language","codepage","missing")=="","Saving Reset writes the blank stock value")
	stock.open(); await submit_option_search(search,"game.language.override")
	var language: OptionButton=stock.controls.language_override
	check(language.is_visible_in_tree() and language.get_selected_id()==0 and language.item_count==7 and language.get_item_text(0)=="Auto Detect","Game Language offers Auto Detect and all six supported native labels")
	await choose_option(language,6)
	check(a.language_override==6 and stock.controls.language_override_status.text=="*•","Language dropdown stages Polish")
	await click(cancel.get_global_rect().get_center())
	check(a.language_override==0 and saved.load(a.preference_path)==OK and not saved.has_section_key("game.language","override"),"Cancel discards the locale edit")
	stock.open(); await submit_option_search(search,"game.language.override")
	await choose_option(language,6); await click(save.get_global_rect().get_center())
	reopened=Options.new(); host.add_child(reopened); reopened.setup(a.preference_path,"")
	check(reopened.language_override==6 and saved.load(a.preference_path)==OK and saved.get_value("game.language","override")=="pl","Save persists the stock locale token across settings reconstruction")
	reopened.free()
	stock.open(); await submit_option_search(search,"game.language.override")
	await click(stock.controls.language_override_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	check(saved.load(a.preference_path)==OK and saved.get_value("game.language","override","missing")=="","Language Reset persists Auto Detect through the shared transaction")
	await check_unconstrained_scale(stock,a,search,save,cancel)
	await check_sky_boxes(stock,a,search,save,cancel)
	await check_tile_borders(stock,a,search,save,cancel)
	await check_chat_window_logging(stock,a,search,save,cancel)
	await check_speech_text_logging(stock,a,search,save,cancel,install)
	await check_emote_logging(stock,a,search,save,cancel,install)
	await check_resource_lookup_logging(stock,a,search,save,cancel)
	await check_hilite_preference(stock,a,search,save,cancel)
	await check_hilite_glow_preference(stock,a,search,save,cancel)
	await check_hilite_palette(stock,a,search,save,cancel)
	await check_hilite_channel_colors(stock,a,search,save,cancel)
	await check_class_sorting(stock,a,search,save,cancel)
	await check_spell_sorting(stock,a,search,save,cancel)
	stock.open()
	stock.controls.gamma.value=5.5
	stock.free()
	check(a.gamma_value==4.5 and a.stock_edit_originals.is_empty(),"Retiring an open menu restores any unsaved live preview")
	var painter_script: GDScript=Painter; var inventory_script: GDScript=Inventory
	check(painter_script.get_base_script()==null and inventory_script.get_base_script()==painter_script,"The common painter no longer depends on inventory implementation")
	# Load every migrated adapter: failures here catch source-only compile paths
	# that an isolated options test would not instantiate.
	for name in ["native_character_lobby","native_character_sheet_frame","native_confirmation","native_direct_connect","native_entry_menu_frame","native_examine_frame","native_gold_transfer","native_journal_frame","native_key_settings","native_lobby_pages","native_lobby_record_feats","native_players_frame","native_player_profile","native_server_browser","native_server_details","native_server_filters","native_server_password","native_spellbook_frame","native_video_options","native_barter_view","native_map_note_editor"]:
		var script=load("res://systems/"+name+".gd")
		check(script is GDScript and script.can_instantiate(),"Migrated source adapter compiles: "+name)
	a.free(); b.free(); host.free(); await process_frame
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"publicConnections":0,"scope":"Shared definition construction, instance separation, real settings ownership/persistence/signals and migrated adapter compilation. Graphical input is covered separately."}
	var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify(result,"  ")+"\n"); file.close(); quit(0 if failures.is_empty() else 1)

func radial_has_group(desktop: Node,menu: String,branch: String) -> bool:
	return desktop.ability_entries({"kind":menu}).any(func(row):return row.get("menu",{}).get("kind")==branch)

func check_enhanced_light_curve(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var published: Array[Vector3] = []
	var observe := func(curve: Vector3): published.append(curve)
	preferences.enhanced_light_curve_changed.connect(observe)
	stock.open()
	await submit_option_search(search,"lighting cutoff range multiplier")
	check(stock.controls.light_cutoff_range.is_visible_in_tree() and not stock.controls.light_cutoff_range.editable,
		"The stock lighting adjustment shows a disabled value on an unavailable renderer")
	await click(cancel.get_global_rect().get_center())
	preferences.enhanced_light_curve_available = true
	var saved_hash := FileAccess.get_sha256(preferences.preference_path)
	var entries := [["light_cutoff_range","lighting cutoff range multiplier",1.0,10.0,"11.25",10.0,2.875],
		["light_intensity_at_range","lighting intensity at range",0.01,1.0,"0",0.01,0.425],
		["light_max_intensity","lighting max intensity",1.0,5.0,"5.1",5.0,1.875]]
	for save_trial in [false,true]:
		stock.open()
		for entry in entries:
			var field: String = entry[0]
			await submit_option_search(search,entry[1])
			var spin: SpinBox = stock.controls[field]
			var slider = stock.controls[field + "_slider"]
			check(spin.is_visible_in_tree() and spin.editable and spin.min_value == entry[2] and spin.max_value == entry[3]
				and slider.drag_step == 0.01,"The shipped slider range and step are reachable for " + field)
			var line := spin.get_line_edit()
			await click(line.get_global_rect().get_center())
			line.text = str(entry[6]) if save_trial else entry[4]
			for pressed in [true,false]:
				var key := InputEventKey.new()
				key.keycode = KEY_ENTER
				key.pressed = pressed
				root.push_input(key,true)
				await process_frame
			var expected: float = entry[6] if save_trial else entry[5]
			check(is_equal_approx(spin.value,expected),"Stock lighting text input stages and bounds " + field)
			if save_trial: continue
			await click(stock.controls[field + "_reset"].get_global_rect().get_center())
			check(is_equal_approx(spin.value,Options.LightPolicy.clean_curve_value(field,null)),"Lighting Reset restores the registered value")
			spin.value = expected
		if save_trial: await click(save.get_global_rect().get_center())
		else:
			check(not published.is_empty() and published.back().is_equal_approx(Vector3(10.0,0.01,5.0))
				and FileAccess.get_sha256(preferences.preference_path) == saved_hash,
				"One current light curve reaches the runtime while all three edits remain unsaved")
			await click(cancel.get_global_rect().get_center())
			check(published.back().is_equal_approx(Options.LightPolicy.DEFAULT_CURVE),"Cancel publishes the prior curve together")
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path,"")
	check(reloaded.enhanced_light_curve_values == {"light_cutoff_range":2.875,"light_intensity_at_range":0.425,"light_max_intensity":1.875},
		"Save reloads each lighting setting with its original typed precision")
	reloaded.free()
	preferences.enhanced_light_curve_changed.disconnect(observe)

func check_maximum_dynamic_lights(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var updates: Array[int] = []
	var observe := func(value: int): updates.append(value)
	preferences.maximum_dynamic_lights_changed.connect(observe)
	stock.open()
	await submit_option_search(search, "lighting max lights")
	var limit: OptionButton = stock.controls.maximum_dynamic_lights
	check(limit.is_visible_in_tree() and limit.disabled and stock.controls.maximum_dynamic_lights_reset.disabled,
		"Launch-owned dynamic light maximum is visible and closed to input")
	await click(limit.get_global_rect().get_center())
	check(updates.is_empty() and not limit.get_popup().visible,"An unavailable owner receives no dynamic light change")
	await click(cancel.get_global_rect().get_center())
	preferences.maximum_dynamic_lights_available = true
	stock.open()
	await submit_option_search(search, "max lights")
	var values: Array[int] = []
	for index in limit.item_count: values.append(limit.get_item_id(index))
	check(values == [3,8,16,32,64,128] and limit.get_selected_id() == 32,"Light limit exposes the six stock choices with default 32")
	var saved_hash := FileAccess.get_sha256(preferences.preference_path)
	await choose_option(limit,0)
	check(updates == [3] and limit.get_selected_id() == 3,"Selecting three previews the light limit immediately")
	await click(stock.controls.maximum_dynamic_lights_reset.get_global_rect().get_center())
	check(updates == [3,32] and limit.get_selected_id() == 32,"Reset previews the stock maximum")
	await choose_option(limit,1)
	check(FileAccess.get_sha256(preferences.preference_path) == saved_hash,"Choosing a light limit does not write the pending preference")
	await click(cancel.get_global_rect().get_center())
	check(updates == [3,32,8,32],"Cancel returns the active renderer to the previous light limit")
	stock.open()
	await submit_option_search(search,"max lights")
	await choose_option(limit,2)
	await click(save.get_global_rect().get_center())
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path,"")
	check(updates.back() == 16 and reloaded.maximum_dynamic_lights == 16,"Save survives a new preferences owner")
	reloaded.free()
	preferences.set_maximum_dynamic_lights(7)
	check(preferences.maximum_dynamic_lights == 16,"A value outside the discrete stock choices is rejected")
	preferences.maximum_dynamic_lights_changed.disconnect(observe)

func check_targeting_feedback(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var modes: Array[int] = []
	var record := func(mode: int): modes.append(mode)
	preferences.targeting_feedback_changed.connect(record)
	stock.open()
	await submit_option_search(search,"targeting feedback")
	var choice: OptionButton = stock.controls.targeting_feedback
	check(choice.is_visible_in_tree() and choice.get_selected_id() == 2 and choice.get_item_text(0) == "Never"
		and choice.get_item_text(1) == "Only When Paused" and choice.get_item_text(2) == "Always",
		"Targeting Feedback uses the original choices and Always default")
	await choose_option(choice,1)
	check(preferences.targeting_feedback_mode == 1 and modes == [1],"Only When Paused previews through a single mode update")
	await click(stock.controls.targeting_feedback_reset.get_global_rect().get_center())
	check(choice.get_selected_id() == 2 and modes == [1,2],"Reset previews the original Always default")
	await choose_option(choice,0)
	await click(cancel.get_global_rect().get_center())
	check(preferences.targeting_feedback_mode == 2 and modes == [1,2,0,2],"Cancel restores the live targeting mode")
	stock.open()
	await submit_option_search(search,"targeting feedback")
	await choose_option(choice,1)
	await click(save.get_global_rect().get_center())
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(not stock.visible and reloaded.targeting_feedback_mode == 1 and modes == [1,2,0,2,1],
		"Save persists targeting feedback without emitting a second update")
	reloaded.free()
	preferences.targeting_feedback_changed.disconnect(record)

func check_creature_environment_mapping(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var pool := preload("res://systems/native_render/resource_pool.gd").new()
	var apply := pool.set_creature_environment_mapping
	preferences.creature_environment_mapping_changed.connect(apply)
	stock.open()
	await submit_option_search(search,"graphics.effects.creature-environment-mapping")
	var toggle: CheckBox = stock.controls.creature_environment_mapping
	check(toggle.is_visible_in_tree() and toggle.button_pressed and pool.creature_environment_mapping_enabled,
		"The stock creature environment setting opens checked under Graphics")
	var before := FileAccess.get_sha256(preferences.preference_path)
	await click(toggle.get_global_rect().get_center())
	check(not pool.creature_environment_mapping_enabled and FileAccess.get_sha256(preferences.preference_path) == before,
		"The physical toggle previews low-end texture mode without writing preferences")
	await click(stock.controls.creature_environment_mapping_reset.get_global_rect().get_center())
	check(pool.creature_environment_mapping_enabled,"Reset restores the stock environment mode")
	await click(toggle.get_global_rect().get_center())
	await click(cancel.get_global_rect().get_center())
	check(pool.creature_environment_mapping_enabled,"Cancel restores the original model texture mode")
	stock.open()
	await submit_option_search(search,"graphics.effects.creature-environment-mapping")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(not fresh.creature_environment_mapping,"Save persists creature environment mapping for a new owner")
	fresh.free()
	preferences.creature_environment_mapping_changed.disconnect(apply)

func check_creature_wind(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var policy := Options.CreatureWind
	var updates: Array[int] = []
	var listen := func(mode: int): updates.append(mode)
	preferences.creature_wind_changed.connect(listen)
	stock.open()
	await submit_option_search(search,"graphics.creature-wind.mode")
	var editor: OptionButton = stock.controls.creature_wind
	check(editor.is_visible_in_tree() and editor.disabled and editor.get_selected_id() == policy.PLAYER,
		"Creature wind shows the stock Player default and explains a missing scene owner")
	preferences.creature_wind_available = true
	stock.refresh_values()
	check(not editor.disabled and range(editor.item_count).map(func(index): return editor.get_item_id(index)) == [2,1,0],
		"The Graphics control preserves the original enum order")
	check(editor.is_item_disabled(0) and editor.get_item_tooltip(0).contains("world clock") and
		not editor.is_item_disabled(1) and not editor.is_item_disabled(2),
		"The missing visibility owner gates only the all-creatures mode and explains why")
	var original := FileAccess.get_file_as_string(preferences.preference_path)
	preferences.visible_creature_wind_available = true
	stock.refresh_values()
	await choose_option(editor,0)
	check(updates == [policy.VISIBLE_CREATURES] and FileAccess.get_file_as_string(preferences.preference_path) == original,
		"Selecting all visible creatures applies immediately to the scene before the file changes")
	preferences.set_creature_wind_mode(3)
	check(updates.size() == 1, "The scene preference rejects values outside the stock enum")
	await click(cancel.get_global_rect().get_center())
	check(updates == [policy.VISIBLE_CREATURES,policy.PLAYER], "Cancel restores the Player wind mode live")
	stock.open()
	await submit_option_search(search,"creature wind mode")
	await choose_option(editor,2)
	await click(save.get_global_rect().get_center())
	var saved := Options.new()
	root.add_child(saved)
	saved.setup(preferences.preference_path,"")
	check(saved.creature_wind_mode == policy.OFF and updates.back() == policy.OFF, "Off takes effect and survives a new settings owner")
	saved.free()
	stock.open()
	await submit_option_search(search,"graphics.creature-wind.mode")
	await click(stock.controls.creature_wind_reset.get_global_rect().get_center())
	check(editor.get_selected_id() == policy.PLAYER and updates.back() == policy.PLAYER, "Reset restores the installed default")
	await click(save.get_global_rect().get_center())
	preferences.creature_wind_changed.disconnect(listen)
	preferences.visible_creature_wind_available = false
	stock.open()
	await submit_option_search(search,"graphics.creature-wind.mode")
	var saved_default := FileAccess.get_file_as_string(preferences.preference_path)
	await click(editor.get_global_rect().get_center())
	var popup := editor.get_popup()
	var skipped_unavailable := popup.visible
	for attempt in popup.item_count + 1:
		for pressed in [true, false]:
			var up := InputEventKey.new()
			up.keycode = KEY_UP
			up.physical_keycode = KEY_UP
			up.pressed = pressed
			root.push_input(up, true)
			await process_frame
		skipped_unavailable = skipped_unavailable and popup.get_focused_item() != 0
	popup.hide()
	await process_frame
	check(skipped_unavailable and editor.get_selected_id() == policy.PLAYER and
		FileAccess.get_file_as_string(preferences.preference_path) == saved_default,
		"Keyboard traversal skips the unavailable mode without changing the active or saved value")
	await click(cancel.get_global_rect().get_center())

func check_spell_targeting_preferences(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var palette := preload("res://systems/native_data/spell_targeting_palette.gd")
	stock.open()
	await submit_option_search(search,"graphics.spell-targeting-effect.enabled")
	var toggle: CheckBox = stock.controls.spell_targeting_effect_enabled
	check(toggle.disabled and toggle.button_pressed,"Targeting is enabled by default and gated without a material consumer")
	preferences.spell_targeting_available = true
	stock.refresh_values()
	await click(toggle.get_global_rect().get_center())
	check(not preferences.spell_targeting_effect_enabled,"A real click previews the stock targeting effect gate")
	for role: String in palette.DEFAULTS:
		await submit_option_search(search,"graphics.spell-targeting-effect.color." + role)
		var editor: LineEdit = stock.controls["spell_target_color_" + role]
		check(editor.is_visible_in_tree() and editor.text == palette.DEFAULTS[role],"Stock RGBA default is visible for " + role)
	var helpful: LineEdit = stock.controls.spell_target_color_helpful
	await submit_option_search(search,"graphics.spell-targeting-effect.color.helpful")
	helpful.text_changed.emit("#12458")
	check(helpful.has_theme_color_override("font_color"),"An incomplete spell color is marked invalid")
	helpful.text_submitted.emit("#13456800")
	check(preferences.spell_target_colors.helpful == "#13456800" and preferences.trap_colors.friendly == "#00ff00",
		"Alpha zero is admitted and the trap palette remains independent")
	await click(cancel.get_global_rect().get_center())
	check(preferences.spell_targeting_effect_enabled and preferences.spell_target_colors == palette.DEFAULTS,
		"Cancel restores the stock effect and color values")
	stock.open()
	await submit_option_search(search,"graphics.spell-targeting-effect.color.helpful")
	helpful.text_submitted.emit("#13456800")
	await click(stock.controls.spell_target_color_helpful_reset.get_global_rect().get_center())
	check(preferences.spell_target_colors.helpful == palette.DEFAULTS.helpful,"Reset restores the original RGBA code")
	helpful.text_submitted.emit("#13456800")
	await click(save.get_global_rect().get_center())
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(fresh.spell_target_colors.helpful == "#13456800","Save retains the alpha byte across reload")
	fresh.free()
	preferences.spell_targeting_available = false

func check_large_dialog_font(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var policy := preload("res://systems/native_data/large_dialog_font.gd")
	var chat_options = preload("res://systems/native_chat_options.gd").acquire(root, preferences.preference_path + ".chat-font")
	chat_options.bind_stock_preferences(preferences)
	var chat_toggle: CheckBox = chat_options.fields[policy.KEY]
	var setting: CheckBox = stock.controls.large_dialog_font
	var saved := ConfigFile.new()
	var original := FileAccess.get_file_as_string(preferences.preference_path)
	stock.open()
	await submit_option_search(search,"use high resolution font")
	var categories: TabContainer = stock.controls.categories
	check(categories.get_tab_title(categories.current_tab) == "UI" and setting.is_visible_in_tree()
		and setting.button_pressed and chat_toggle.button_pressed, "The stock font checkbox is searchable in UI and defaults on")
	check(setting.get_parent().get_child(0).text == "Use high resolution font", "The checkbox uses the installed caption")
	await click(setting.get_global_rect().get_center())
	check(not preferences.large_dialog_font and not chat_toggle.button_pressed and
		FileAccess.get_file_as_string(preferences.preference_path) == original, "The chat alias previews the stock change without saving")
	await click(cancel.get_global_rect().get_center())
	check(preferences.large_dialog_font and chat_toggle.button_pressed, "Cancel restores the shared font value")
	stock.open()
	await submit_option_search(search,policy.KEY)
	await click(setting.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	check(saved.load(preferences.preference_path) == OK and saved.get_value("ui","large-font",true) == false,
		"Save persists the boolean in the stock preference section")
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(not fresh.large_dialog_font,"The saved font choice survives a new preference owner")
	fresh.free()
	stock.open()
	await submit_option_search(search,policy.KEY)
	await click(stock.controls.large_dialog_font_reset.get_global_rect().get_center())
	check(setting.button_pressed and chat_toggle.button_pressed,"Reset restores the shipped On default through both controls")
	await click(save.get_global_rect().get_center())
	check(saved.load(preferences.preference_path) == OK and saved.get_value("ui","large-font",false),
		"Saving Reset restores the persisted stock default")
	var layout := ConfigFile.new()
	layout.set_value("chat-hud",policy.KEY,false)
	var legacy_path := preferences.preference_path + ".legacy-font.cfg"
	check(layout.save(legacy_path) == OK, "The legacy chat preference fixture is saved")
	var legacy := Options.new()
	root.add_child(legacy)
	legacy.setup(preferences.preference_path + ".old-font.cfg",legacy_path)
	check(not legacy.large_dialog_font,"Existing layouts keep their old font selection before a stock value is saved")
	legacy.free()
	chat_options.get_parent().queue_free()

func check_keyhole_preferences(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var policy := Options.KeyholePolicy.new()
	var publish := func(): policy.configure(preferences.keyhole_preferences)
	preferences.keyhole_preferences_changed.connect(publish)
	stock.open()
	await submit_option_search(search,"graphics.keyholing.enabled")
	var master: CheckBox = stock.controls.keyhole_enabled
	check(master.is_visible_in_tree() and master.disabled and master.button_pressed,
		"The default enabled preference is visible but gated without a terrain renderer")
	preferences.keyhole_available = true
	stock.refresh_values()
	var original := FileAccess.get_file_as_string(preferences.preference_path)
	await click(master.get_global_rect().get_center())
	check(not policy.active() and FileAccess.get_file_as_string(preferences.preference_path) == original,
		"The master controls the live policy without changing disk before Save")
	await submit_option_search(search,"graphics.keyholing.with-tooltip")
	var tooltip: CheckBox = stock.controls.keyhole_with_tooltip
	check(tooltip.is_visible_in_tree() and not tooltip.button_pressed, "With Tooltip defaults off in Advanced Accessibility")
	await click(tooltip.get_global_rect().get_center())
	await click(cancel.get_global_rect().get_center())
	check(policy.active() and not policy.values["with-tooltip"], "Cancel restores both Boolean preferences")
	var obstruction := preload("res://systems/native_render/native_camera_obstruction.gd")
	stock.open()
	await submit_option_search(search,"graphics.keyholing.disables-camera-collisions")
	var disables_collision: CheckBox = stock.controls.keyhole_disables_camera_collisions
	check(disables_collision.is_visible_in_tree() and disables_collision.button_pressed
		and not obstruction.enabled_with_keyhole(true, policy.values["disables-camera-collisions"], 0),
		"Active Keyholing suppresses obstruction with the shipped On default")
	await click(disables_collision.get_global_rect().get_center())
	check(obstruction.enabled_with_keyhole(true, policy.values["disables-camera-collisions"], 0),
		"Changing the advanced option live allows obstruction while Keyholing is active")
	await click(stock.controls.keyhole_disables_camera_collisions_reset.get_global_rect().get_center())
	check(disables_collision.button_pressed and obstruction.enabled_with_keyhole(true, policy.values["disables-camera-collisions"], 1),
		"Reset restores the On default while the authoritative camera flag can still force obstruction")
	await click(disables_collision.get_global_rect().get_center())
	await click(cancel.get_global_rect().get_center())
	check(policy.values["disables-camera-collisions"] and FileAccess.get_file_as_string(preferences.preference_path) == original,
		"Cancel restores the obstruction gate without persisting a preview")
	stock.open()
	await submit_option_search(search,"graphics.keyholing.with-tooltip")
	await click(tooltip.get_global_rect().get_center())
	check(not policy.active(), "A live switch to With Tooltip clears the draw request")
	policy.tooltip_edge(true)
	check(policy.active(), "The instant tooltip press admits keyholing")
	policy.tooltip_edge(false)
	check(not policy.active(), "The instant tooltip release retires keyholing")
	var fields := ["keyhole_min_diameter", "keyhole_max_diameter", "keyhole_min_z_offset"]
	var minima := [0.1, 0.1, 0.0]
	var maxima := [1.0, 1.0, 10.0]
	for index in fields.size():
		var field: String = fields[index]
		var key: String = Options.KEYHOLE_KEYS[field]
		await submit_option_search(search,"graphics.keyholing." + key)
		var editor: SpinBox = stock.controls[field]
		check(editor.is_visible_in_tree() and is_equal_approx(editor.min_value, minima[index])
			and is_equal_approx(editor.max_value, maxima[index]), "The installed bounds apply to " + key)
		editor.value = maxima[index]
		check(is_equal_approx(policy.values[key], maxima[index]), "The editor publishes the bounded value for " + key)
		await click(stock.controls[field + "_reset"].get_global_rect().get_center())
		check(is_equal_approx(policy.values[key], Options.KeyholePolicy.DEFAULTS[key]), "Reset restores the installed default for " + key)
		editor.value = minima[index]
	await submit_option_search(search,"graphics.keyholing.disables-camera-collisions")
	await click(disables_collision.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var saved := Options.new()
	root.add_child(saved)
	saved.setup(preferences.preference_path,"")
	check(saved.keyhole_preferences["with-tooltip"] and is_equal_approx(saved.keyhole_preferences["min-diameter"],0.1)
		and is_equal_approx(saved.keyhole_preferences["max-diameter"],0.1) and is_zero_approx(saved.keyhole_preferences["min-z-offset"])
		and not saved.keyhole_preferences["disables-camera-collisions"],
		"Saving retains the independent bounds and the tooltip and camera collision gates")
	saved.free()
	preferences.keyhole_preferences_changed.disconnect(publish)

func check_stock_window_mode(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var previous = preferences.window_settings
	var owner := DisplayModeProbe.new()
	root.add_child(owner)
	preferences.window_settings = owner
	stock.open()
	await submit_option_search(search,"graphics.window.mode")
	var choice: OptionButton = stock.controls.window_mode
	check(choice.is_visible_in_tree() and not choice.disabled and choice.get_selected_id() == owner.WINDOWED
		and choice.get_item_text(0) == "Exclusive" and choice.get_item_text(1) == "Borderless"
		and choice.get_item_text(2) == "Windowed", "Graphics offers the three Window Mode choices in stock order")
	var original := FileAccess.get_file_as_string(preferences.preference_path)
	await choose_option(choice, owner.BORDERLESS)
	check(owner.mode_change_pending() and save.disabled and not cancel.disabled, "Save is gated during a display change while Cancel stays available")
	await click(cancel.get_global_rect().get_center())
	check(stock.visible and stock.cancel_waiting, "Cancel defers while the display owner is busy")
	owner.settle(true)
	await process_frame
	check(stock.visible and owner.mode_change_pending() and owner.display_request.mode == owner.WINDOWED,
		"Cancel orders a restore after the preview settles")
	owner.settle(false)
	await process_frame
	check(stock.visible and stock.controls.save_error.visible and not stock.cancel_waiting and owner.preferred_window_mode == owner.BORDERLESS,
		"A failed display restore keeps the editor and actual preview mode available for retry")
	await click(cancel.get_global_rect().get_center())
	owner.settle(true)
	await process_frame
	check(not stock.visible and owner.preferred_window_mode == owner.WINDOWED and
		FileAccess.get_file_as_string(preferences.preference_path) == original, "A successful Cancel restores Windowed without saving a draft")
	stock.open()
	await submit_option_search(search,"window mode")
	await choose_option(choice, owner.EXCLUSIVE)
	owner.settle(true)
	await process_frame
	check(choice.get_selected_id() == owner.EXCLUSIVE and not save.disabled, "A successful preview can be saved")
	await click(save.get_global_rect().get_center())
	var config := ConfigFile.new()
	check(config.load(preferences.preference_path) == OK and config.get_value("graphics.window","mode","") == "exclusive",
		"Save persists the accepted stock window mode token")
	preferences.window_settings = previous
	owner.free()

func check_movie_options(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	stock.open()
	await submit_option_search(search,"graphics.movies")
	var movies: CheckBox = stock.controls.movies_enabled
	var intro: CheckBox = stock.controls.intro_movie_enabled
	check(movies.is_visible_in_tree() and intro.is_visible_in_tree() and movies.disabled and intro.disabled,
		"Both movie options are searchable but gated without the movie owner")
	preferences.movie_playback_available = true
	stock.refresh_values()
	check(movies.button_pressed and intro.button_pressed and not intro.disabled,
		"Both stock movie defaults are enabled when playback is available")
	var before := FileAccess.get_sha256(preferences.preference_path)
	await click(movies.get_global_rect().get_center())
	await click(intro.get_global_rect().get_center())
	check(not preferences.movies_enabled and not preferences.intro_movie_enabled and FileAccess.get_sha256(preferences.preference_path) == before,
		"Each movie preference changes only the working settings until Save")
	await click(cancel.get_global_rect().get_center())
	check(preferences.movies_enabled and preferences.intro_movie_enabled,"Cancel restores both movie options")
	stock.open()
	await submit_option_search(search,"graphics.movies")
	await click(movies.get_global_rect().get_center())
	await click(stock.controls.movies_enabled_reset.get_global_rect().get_center())
	await click(intro.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(fresh.movies_enabled and not fresh.intro_movie_enabled,
		"Reset and Save preserve independent startup preferences on reload")
	var installed_profile := preferences.preference_path + ".movie-profile"
	DirAccess.make_dir_recursive_absolute(installed_profile)
	var native_settings := FileAccess.open(installed_profile.path_join("settings.tml"),FileAccess.WRITE)
	native_settings.store_string("[graphics.movies]\nenabled = false\n[graphics.movies.intro]\nenabled = true\n")
	native_settings.close()
	fresh.setup(preferences.preference_path, "", false, "", "", installed_profile)
	check(not fresh.movies_enabled and not fresh.intro_movie_enabled,
		"The native profile supplies an unset movie preference and the saved client value takes precedence")
	fresh.free()
	preferences.movie_playback_available = false

func check_trap_palette(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var palette := preload("res://systems/native_data/trap_palette.gd")
	var changes: Array = []
	var record := func(role: String, color: Color): changes.append([role, color.to_html(false)])
	preferences.trap_color_changed.connect(record)
	var before := FileAccess.get_sha256(preferences.preference_path)
	stock.open()
	var friendly: LineEdit = stock.controls.trap_color_friendly
	check(stock.controls.advanced_accessibility_controls.is_ancestor_of(friendly),"Friendly trap color belongs to Advanced Accessibility")
	await submit_option_search(search,"graphics.trap.color.friendly")
	check(friendly.is_visible_in_tree() and friendly.text == palette.DEFAULTS.friendly,
		"Search reveals the friendly setting with the original default")
	await click(friendly.get_global_rect().get_center())
	friendly.text = "#315FA9"
	for pressed in [true,false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = pressed
		root.push_input(event,true)
		await process_frame
	check(changes == [["friendly", "315fa9"]] and preferences.hilite_colors == preferences.HighlightPalette.DEFAULTS,
		"The friendly edit emits one trap color and leaves selection colors unchanged")
	await click(stock.controls.trap_color_friendly_reset.get_global_rect().get_center())
	check(changes.back() == ["friendly", "00ff00"],"Reset restores the stock friendly color")
	await submit_option_search(search,"graphics.trap.color.hostile")
	var hostile: LineEdit = stock.controls.trap_color_hostile
	check(hostile.is_visible_in_tree() and hostile.text == palette.DEFAULTS.hostile,"Hostile has its own stock default")
	hostile.text_submitted.emit("#ffffff80")
	check(preferences.trap_colors.hostile == palette.DEFAULTS.hostile,"An alpha-bearing trap color is rejected")
	hostile.text_submitted.emit("#A95F31")
	await click(cancel.get_global_rect().get_center())
	check(changes.slice(2) == [["hostile", "a95f31"], ["hostile", "ff0000"]] and FileAccess.get_sha256(preferences.preference_path) == before,
		"Cancel restores hostile color and preserves the saved settings")
	stock.open()
	await submit_option_search(search,"graphics.trap.color.hostile")
	hostile.text_submitted.emit("#A95F31")
	await click(save.get_global_rect().get_center())
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(fresh.trap_colors == {"friendly":"#00ff00", "hostile":"#A95F31"},"Save persists the trap colors independently")
	fresh.free()
	preferences.trap_color_changed.disconnect(record)

func check_anisotropy(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var changes: Array[int] = []
	var record := func(level: int): changes.append(level)
	preferences.anisotropy_changed.connect(record)
	stock.open()
	await submit_option_search(search,"anisotropic filtering")
	var choice: OptionButton = stock.controls.anisotropy
	var levels: Array[int] = []
	for index in choice.item_count: levels.append(choice.get_item_id(index))
	check(choice.is_visible_in_tree() and choice.disabled and levels == [1,2,4,8,16] and choice.get_selected_id() == 1,
		"Anisotropic filtering exposes the five stock levels and requires a compatible renderer")
	await click(choice.get_global_rect().get_center())
	check(changes.is_empty(),"An unsupported renderer leaves anisotropy unchanged")
	await click(cancel.get_global_rect().get_center())
	preferences.anisotropy_available = true
	var before := FileAccess.get_file_as_string(preferences.preference_path)
	stock.open()
	await submit_option_search(search,"anisotropic filtering")
	await choose_option(choice,4)
	check(preferences.anisotropy == 16 and changes == [16],"The dropdown publishes the requested sampler level immediately")
	preferences.set_anisotropy(3)
	check(preferences.anisotropy == 16 and changes == [16],"An undefined anisotropy value cannot be applied")
	await click(stock.controls.anisotropy_reset.get_global_rect().get_center())
	check(choice.get_selected_id() == 1 and changes == [16,1],"Reset previews the stock 1× sampler level")
	await choose_option(choice,3)
	check(FileAccess.get_file_as_string(preferences.preference_path) == before,"Anisotropy preview does not write the saved value")
	await click(cancel.get_global_rect().get_center())
	check(preferences.anisotropy == 1 and changes == [16,1,8,1],"Cancel restores the live sampler level")
	stock.open()
	await submit_option_search(search,"anisotropic filtering")
	await choose_option(choice,2)
	await click(save.get_global_rect().get_center())
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(not stock.visible and reloaded.anisotropy == 4,"The saved sampler level reloads with a fresh settings owner")
	reloaded.free()
	preferences.anisotropy_changed.disconnect(record)

func check_visual_quality(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var before := FileAccess.get_file_as_string(preferences.preference_path)
	var previewed: Array[bool] = []
	var record := func(value: bool): previewed.append(value)
	preferences.high_quality_visuals_changed.connect(record)
	stock.open()
	var choice: CheckBox = stock.controls.high_quality_visuals
	await submit_option_search(search, "")
	var categories: TabContainer = stock.controls.categories
	categories.current_tab = 1
	stock.controls.advanced_lighting.set_pressed_no_signal(false)
	stock.update_advanced_visibility()
	await process_frame
	check(choice.is_visible_in_tree() and not stock.controls.advanced_lighting_controls.visible, "Stock visual quality is a primary Lighting control")
	await submit_option_search(search, "visual effects high enabled")
	check(choice.is_visible_in_tree() and not choice.disabled and choice.button_pressed, "Visual Effects High Enabled is searchable and defaults On")
	await click(choice.get_global_rect().get_center())
	check(not choice.button_pressed and not preferences.high_quality_visuals and previewed == [false], "Visual quality previews Off immediately")
	await click(stock.controls.high_quality_visuals_reset.get_global_rect().get_center())
	check(choice.button_pressed and previewed == [false,true], "Visual quality Reset previews stock On")
	await click(choice.get_global_rect().get_center())
	check(FileAccess.get_file_as_string(preferences.preference_path) == before, "Visual quality preview leaves saved preferences intact")
	await click(cancel.get_global_rect().get_center())
	check(preferences.high_quality_visuals and previewed == [false,true,false,true], "Visual quality Cancel restores the original live value")
	stock.open()
	await submit_option_search(search, "visual effects high enabled")
	await click(choice.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(not stock.visible and not reloaded.high_quality_visuals, "Saving visual quality persists Off for the next startup")
	reloaded.free()
	preferences.high_quality_visuals_changed.disconnect(record)

func check_postprocess_preferences(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var base := {"mask":29,"intensity":0.15,"midpoint":0.4,"vibrance":0.7,"force_pass":true}
	var fields := PackedStringArray(["mask", "intensity", "midpoint", "vibrance", "force_pass", "hdr_bloom"])
	var published: Array[Dictionary] = []
	var observe := func(): published.append(Options.PostprocessPreferences.apply(base, preferences.postprocess_preferences, fields))
	preferences.postprocess_preferences_changed.connect(observe)
	stock.open()
	await submit_option_search(search, "hdr bloom")
	var hdr_bloom: CheckBox = stock.controls.hdr_bloom_enabled
	check(hdr_bloom.is_visible_in_tree() and hdr_bloom.disabled and hdr_bloom.button_pressed,
		"Unsupported HDR Bloom shows its saved On default without enabling input")
	await submit_option_search(search, "enable high contrast")
	var contrast: CheckBox = stock.controls.contrast_enabled
	check(contrast.is_visible_in_tree() and contrast.disabled, "Unavailable postprocess renderer disables its option")
	await click(contrast.get_global_rect().get_center())
	check(contrast.button_pressed and published.is_empty(), "Unavailable renderer blocks preview and preference changes")
	await click(cancel.get_global_rect().get_center())
	preferences.postprocess_preference_fields = fields
	var before := FileAccess.get_file_as_string(preferences.preference_path)
	stock.open()
	await submit_option_search(search, "enable high contrast")
	await click(contrast.get_global_rect().get_center())
	check(not contrast.button_pressed and published.back().mask == 25, "Contrast switches only its renderer bit")
	var definitions := [["high contrast intensity", "contrast_intensity", 1.0, "0.375", 0.375],
		["high contrast midpoint", "contrast_midpoint", 1.0, "1.25", 1.0],
		["vibrance amount", "vibrance_amount", 2.0, "1.65", 1.65],
		["toon depth edge threshold", "toon_depth", 1.0, "0.065", 0.065],
		["toon color edge threshold", "toon_color", 2.0, "2.25", 2.0],
		["toon edge hardness", "toon_hardness", 1.0, "0.47", 0.47]]
	for row in definitions:
		await submit_option_search(search, row[0])
		var editor: SpinBox = stock.controls[row[1]]
		var slider = stock.controls[row[1] + "_slider"]
		check(editor.is_visible_in_tree() and editor.editable and slider.drag_step == 0.01 and editor.min_value == 0.0 and editor.max_value == row[2], "Stock numeric options expose their individual bounds and drag step")
		var line := editor.get_line_edit()
		await click(line.get_global_rect().get_center())
		line.text = row[3]
		for pressed in [true, false]:
			var key := InputEventKey.new()
			key.keycode = KEY_ENTER
			key.pressed = pressed
			root.push_input(key, true)
			await process_frame
		check(is_equal_approx(preferences.postprocess_preferences[row[1]], row[4]), "Typed values keep precision and clamp to the stock range")
	var values: Dictionary = published.back()
	check(values.mask == 25 and values.intensity == 0.375 and values.midpoint == 1.0 and is_equal_approx(values.vibrance, 1.65), "Pending numeric options stage while Contrast is off")
	check(not values.has("toon_depth") and not values.has("toon_color") and not values.has("toon_hardness"), "Toon scalar edits remain staged while the stage is off")
	await submit_option_search(search, "toon rendering")
	var toon: CheckBox = stock.controls.toon_enabled
	check(toon.is_visible_in_tree() and not toon.button_pressed, "Toon Rendering is searchable with stock Off default")
	await click(toon.get_global_rect().get_center())
	values = published.back()
	check(values.mask == 57 and values.toon_depth == 0.065 and values.toon_color == 2.0 and values.toon_hardness == 0.47, "Enabling Toon applies the staged edge settings")
	await click(stock.controls.toon_enabled_reset.get_global_rect().get_center())
	check(published.back().mask == 25 and not toon.button_pressed, "Toon Reset previews the stock Off default")
	await submit_option_search(search, "run shader even with no effects")
	var force_pass: CheckBox = stock.controls.force_pass
	check(force_pass.is_visible_in_tree() and not force_pass.disabled and force_pass.button_pressed, "The stock force-pass checkbox is searchable and defaults to On")
	await click(force_pass.get_global_rect().get_center())
	check(not force_pass.button_pressed and not published.back().force_pass and published.back().mask == 25, "Force-pass preview changes the admission preference independently of the effect mask")
	await click(stock.controls.force_pass_reset.get_global_rect().get_center())
	check(published.back().force_pass and force_pass.button_pressed, "Force-pass Reset previews the stock On default")
	await click(force_pass.get_global_rect().get_center())
	check(FileAccess.get_file_as_string(preferences.preference_path) == before, "Preview leaves saved preferences unchanged")
	await click(cancel.get_global_rect().get_center())
	check(published.back() == base, "Cancel restores all active postprocess settings")
	stock.open()
	await submit_option_search(search, "enable vibrance")
	var vibrance: CheckBox = stock.controls.vibrance_enabled
	await click(vibrance.get_global_rect().get_center())
	check(published.back().mask == 21, "Vibrance switches only its renderer bit")
	await submit_option_search(search, "enable sharpen")
	var sharpen: CheckBox = stock.controls.sharpen_enabled
	check(sharpen.is_visible_in_tree() and sharpen.button_pressed and not sharpen.disabled, "Sharpen is searchable and enabled by default")
	await click(sharpen.get_global_rect().get_center())
	check(published.back().mask == 20 and not sharpen.button_pressed, "Sharpen switches only its stage")
	await click(stock.controls.sharpen_enabled_reset.get_global_rect().get_center())
	check(published.back().mask == 21, "Reset previews stock Sharpen On")
	await click(sharpen.get_global_rect().get_center())
	await submit_option_search(search, "high contrast intensity")
	var intensity: SpinBox = stock.controls.contrast_intensity
	intensity.value = 0.65
	await click(stock.controls.contrast_intensity_reset.get_global_rect().get_center())
	check(published.back().intensity == base.intensity, "Reset previews the stock default")
	intensity.value = 0.65
	await submit_option_search(search, "enable high contrast")
	await click(contrast.get_global_rect().get_center())
	await submit_option_search(search, "high contrast midpoint")
	stock.controls.contrast_midpoint.value = 0.71
	await submit_option_search(search, "vibrance amount")
	stock.controls.vibrance_amount.value = 0.23
	for row in definitions.slice(3):
		await submit_option_search(search,row[0])
		var field: String = row[1]
		var editor: SpinBox = stock.controls[field]
		editor.value = row[4]
		await click(stock.controls[field + "_reset"].get_global_rect().get_center())
		check(preferences.postprocess_preferences[field] == Options.PostprocessPreferences.ROWS[field].initial,
			"Numeric Toon Reset previews the stock value for " + field)
		editor.value = row[4]
	await submit_option_search(search,"toon rendering")
	await click(toon.get_global_rect().get_center())
	await submit_option_search(search, "run shader even with no effects")
	await click(force_pass.get_global_rect().get_center())
	await submit_option_search(search, "hdr bloom")
	check(not hdr_bloom.disabled and hdr_bloom.button_pressed, "The admitted HDR Bloom control opens On")
	await click(hdr_bloom.get_global_rect().get_center())
	check(not hdr_bloom.button_pressed and published.back().mask == 48,
		"HDR Bloom preference leaves the separate postprocess mask intact")
	await click(save.get_global_rect().get_center())
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(not stock.visible and reloaded.postprocess_preferences == {
		"hdr_bloom_enabled":false,"ssao_enabled":true,
		"contrast_enabled":false,"contrast_intensity":0.65,"contrast_midpoint":0.71,"vibrance_enabled":false,
		"vibrance_amount":0.23,"sharpen_enabled":false,"toon_enabled":true,"toon_depth":0.065,"toon_color":2.0,"toon_hardness":0.47,"force_pass":false,
		"dof_enabled":false,"dof_amount":1.0,"dof_deadzone":3.0,"dof_vignette":1.0,"dof_never_blur_pc":true,"dof_focus_type":"Camera Pitch"
	}, "A fresh preferences owner reloads each saved postprocess value")
	var locked := Options.PostprocessPreferences.apply(base, reloaded.postprocess_preferences, PackedStringArray(["mask", "midpoint"]))
	check(locked.mask == 48 and locked.toon_hardness == 0.47 and locked.midpoint == 0.71 and locked.intensity == 0.15 and locked.vibrance == 0.7, "Explicit launch fields keep their prior values")
	reloaded.free()
	preferences.postprocess_preferences_changed.disconnect(observe)
	await check_depth_of_field_preferences(stock, preferences, search, save, cancel)

func check_depth_of_field_preferences(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	const KEY = "graphics.fbo.dof"
	var layout := Options.PostprocessPreferences
	var base := {"mask":29}
	var preview := func(): return layout.apply(base, preferences.postprocess_preferences, preferences.postprocess_preference_fields)
	stock.open()
	await submit_option_search(search, "enable depth of field")
	var enabled: CheckBox = stock.controls.dof_enabled
	check(enabled.is_visible_in_tree() and enabled.disabled and not enabled.button_pressed, "Unsupported DoF stays visible, disabled and Off by default")
	await click(enabled.get_global_rect().get_center())
	check(not preview.call().has("dof"), "Unsupported DoF cannot publish")
	await click(cancel.get_global_rect().get_center())
	preferences.postprocess_preference_fields = PackedStringArray(["mask", "dof"])
	stock.open()
	await submit_option_search(search, "enable depth of field")
	await click(enabled.get_global_rect().get_center())
	check(preview.call().dof == {"amount":1.0,"deadzone":3.0,"vignette":1.0,"protect_player":true,"mode":1},
		"Verified DoF publishes all stock defaults")
	for spec in [["Dof Amount","dof_amount",5.0,1.0],["Dof Deadzone","dof_deadzone",10.0,3.0],["Dof Vignette","dof_vignette",10.0,1.0]]:
		await submit_option_search(search, spec[0])
		var field: String = spec[1]
		var numeric: SpinBox = stock.controls[field]
		check(numeric.is_visible_in_tree() and numeric.editable and numeric.min_value == 0.0 and numeric.max_value == spec[2],
			"Installed numeric bounds for " + field)
		numeric.value = spec[2] + 2.0
		check(preview.call().dof[field.trim_prefix("dof_")] == spec[2], "DoF upper limit previews for " + field)
		await click(stock.controls[field + "_reset"].get_global_rect().get_center())
		check(numeric.value == spec[3], "DoF numeric reset for " + field)
		numeric.value = spec[2]
	await submit_option_search(search, "Dof Focus Type")
	var focus: OptionButton = stock.controls.dof_focus_type
	check(focus.item_count == 4 and focus.get_selected_id() == 1 and layout.DOF_FOCUS_TYPES == [
		focus.get_item_text(0),focus.get_item_text(1),focus.get_item_text(2),focus.get_item_text(3)], "Four stock focus choices and Camera Pitch default")
	for mode in [0, 2, 3]:
		await choose_option(focus, mode)
		check(preview.call().dof.mode == mode, "DoF focus selection previews the stock mode " + str(mode))
	await click(stock.controls.dof_focus_type_reset.get_global_rect().get_center())
	check(preview.call().dof.mode == 1 and focus.get_selected_id() == 1, "DoF Focus Type Reset selects Camera Pitch")
	await choose_option(focus, 3)
	await submit_option_search(search, "Dof Never Blur Pc")
	var protect: CheckBox = stock.controls.dof_never_blur_pc
	await click(protect.get_global_rect().get_center())
	check(not preview.call().dof.protect_player, "PC protection previews immediately")
	await click(stock.controls.dof_never_blur_pc_reset.get_global_rect().get_center())
	check(preview.call().dof.protect_player, "PC protection Reset selects On")
	await click(protect.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var config := ConfigFile.new()
	check(config.load(preferences.preference_path) == OK and config.get_value(KEY,"focus-type","") == "Mouse"
		and config.get_value(KEY,"enabled",false) and config.get_value(KEY,"amount",0.0) == 5.0
		and config.get_value(KEY,"deadzone",0.0) == 10.0 and config.get_value(KEY,"vignette",0.0) == 10.0
		and not config.get_value(KEY,"never-blur-pc",true), "DoF Save persists the native string and all five other values")
	stock.open()
	await submit_option_search(search, "enable depth of field")
	await click(stock.controls.dof_enabled_reset.get_global_rect().get_center())
	check(not preview.call().has("dof"), "DoF Reset withdraws the effect from the pending frame settings")
	await click(cancel.get_global_rect().get_center())
	check(preview.call().dof.mode == 3, "Cancel restores all six saved DoF settings")
	var reloaded := Options.new()
	stock.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(layout.apply(base, reloaded.postprocess_preferences, PackedStringArray(["mask", "dof"])) == preview.call(),
		"DoF values are effective after reload")
	reloaded.free()

func check_radial_grouping(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var ui:=Gameplay.new()
	root.add_child(ui); ui.set_process(false)
	var desktop:=Gameplay.Desktop.new()
	ui.add_child(desktop); ui.desktop=desktop; desktop.owner_ui=ui
	desktop.rules.text=ui.text; desktop.feat_rules.rules=desktop.rules
	desktop.ability_rules.rules=desktop.rules; desktop.ability_rules.feats=desktop.feat_rules
	desktop.spell_rules.rules=desktop.rules; desktop.spell_rules.abilities=desktop.ability_rules
	ui.text.tables={"classes":{"orderedRows":[
		{"Name":1,"Icon":"first","SpellCaster":1,"FeatsTable":"fixturefeats"},
		{"Name":2,"Icon":"second","SpellCaster":1,"FeatsTable":"fixturefeats"},
		{"Name":3,"SpellCaster":0},{"Name":4,"SpellCaster":0}]},
		"feat":{"orderedRows":[{},{"FEAT":123,"ICON":"fixture_feat","TargetSelf":1}]},
		"fixturefeats":{"orderedRows":[{"FeatIndex":1,"OnMenu":1}]},
		"spells":{"orderedRows":[{"Name":1,"TargetType":1}]}}
	desktop.actor_id=42; desktop.radial_target=42
	var actor:={"id":42,"objectType":5,"replicated":{"stats":{"classes":[{"id":0,"level":4}]}},
		"playerState":{"feats":[1]}}
	desktop.objects[42]=actor
	ui.radial_preferences=preferences.radial_preferences.duplicate()
	ui.desktop.ability_rules.always_subradial=preferences.radial_preferences.group_abilities
	ui.desktop.spell_rules.always_subradial=preferences.radial_preferences.group_spells
	preferences.radial_preferences_changed.connect(ui.set_radial_preferences)
	desktop.radial_stack=[{"kind":"abilities"}]
	stock.open()
	await submit_option_search(search,"radial menu")
	var spells: CheckBox=stock.controls.group_spells
	var abilities: CheckBox=stock.controls.group_abilities
	check(spells.is_visible_in_tree() and abilities.is_visible_in_tree() and stock.controls.radial_menu_group.text=="Radial Menu","Both native controls are searchable under UI Radial Menu")
	check(spells.get_parent().get_child(0).text=="Spellcasting Always Show As Subradial" and abilities.get_parent().get_child(0).text=="Class Abilities Always Show As Subradial","Stock-generated labels include the distinct class and spellcasting prefixes")
	check(spells.button_pressed and abilities.button_pressed and radial_has_group(desktop,"spell-root","spell-classes") and radial_has_group(desktop,"abilities","ability-classes"),"Existing Client Options values populate the shared controls and group one available branch")
	var original:=FileAccess.get_sha256(preferences.preference_path)
	await click(spells.get_global_rect().get_center())
	check(not preferences.radial_toggles.group_spells.button_pressed and preferences.radial_toggles.group_abilities.button_pressed and not radial_has_group(desktop,"spell-root","spell-classes") and radial_has_group(desktop,"abilities","ability-classes"),"Preview affects only the corresponding newly built radial and updates the Client Options mirror")
	var ability_reset: Button=stock.controls.group_abilities_reset
	var page: ScrollContainer=stock.controls.categories.get_current_tab_control()
	page.ensure_control_visible(ability_reset)
	await process_frame
	await click(ability_reset.get_global_rect().get_center())
	check(not abilities.button_pressed and not radial_has_group(desktop,"abilities","ability-classes") and FileAccess.get_sha256(preferences.preference_path)==original,"Reset previews stock Off and leaves the profile untouched")
	actor.replicated.stats.classes.append({"id":1,"level":4})
	var spell_rows:=desktop.ability_entries({"kind":"spell-root"})
	var ability_rows:=desktop.ability_entries({"kind":"abilities"})
	check(spell_rows.filter(func(row):return row.get("menu",{}).get("kind")=="spell-levels").size()==2 and ability_rows.filter(func(row):return int(row.get("binding",{}).get("type",0))==4).size()==2 and not radial_has_group(desktop,"abilities","ability-classes"),"Two available spell and class ability entries remain direct with both choices disabled")
	actor.replicated.stats.classes.append_array([{"id":2,"level":4},{"id":3,"level":4}])
	check(radial_has_group(desktop,"spell-root","spell-classes") and radial_has_group(desktop,"abilities","ability-classes"),"Four total classes force both groups with the switches off, including two non-casters")
	actor.replicated.stats.classes.resize(2)
	await click(cancel.get_global_rect().get_center())
	check(preferences.radial_preferences.group_spells and preferences.radial_preferences.group_abilities and desktop.radial_stack.size()==1,"Cancel restores both originals without resetting an already constructed radial")
	check(desktop.ability_entries({"kind":"spell-classes"}).size()==2 and desktop.ability_entries({"kind":"ability-classes"}).size()==2,"Both grouped radials retain all available class branches")
	stock.open()
	await submit_option_search(search,"class abilities always show as subradial")
	await click(abilities.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var reloaded:=Options.new(); root.add_child(reloaded); reloaded.setup(preferences.preference_path,"")
	check(reloaded.radial_preferences.group_spells and not reloaded.radial_preferences.group_abilities and reloaded.radial_preferences.submenu_mode==2,"Save and restart preserve both independent choices and unrelated radial settings")
	check(radial_has_group(desktop,"spell-root","spell-classes") and not radial_has_group(desktop,"abilities","ability-classes"),"The saved setting changes the correct multiclass branch")
	actor.playerState.playerFlags=1024; actor.playerState.fields9E8=[0,-1,-1]
	var override_rows:=desktop.ability_entries({"kind":"spell-root"})
	check(override_rows.size()==1 and int(override_rows[0].binding.intParam)==0,"Received spell override stays a direct entry with grouping on")
	actor.playerState.playerFlags=0
	reloaded.free()
	stock.open()
	await submit_option_search(search,"spellcasting always show as subradial")
	await click(stock.controls.group_spells_reset.get_global_rect().get_center())
	check(not spells.button_pressed and not radial_has_group(desktop,"spell-root","spell-classes"),"Reset previews the stock spellcasting default on the next radial")
	await click(save.get_global_rect().get_center())
	reloaded=Options.new(); root.add_child(reloaded); reloaded.setup(preferences.preference_path,"")
	check(not reloaded.radial_preferences.group_spells and not reloaded.radial_preferences.group_abilities,"Saving the spellcasting change reloads Off without altering class abilities")
	reloaded.free()
	preferences.radial_preferences_changed.disconnect(ui.set_radial_preferences)
	ui.close(); ui.free()

func check_class_sorting(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	stock.open()
	await submit_option_search(search,"ui.chargen.sort-classes")
	var toggle: CheckBox=stock.controls.sort_creation_classes
	check(toggle.is_visible_in_tree() and toggle.button_pressed and not toggle.disabled,"Stock class sorting defaults to on and is searchable by its exact key")
	await click(toggle.get_global_rect().get_center())
	check(not preferences.sort_creation_classes,"Physical option click stages unsorted class order")
	await click(cancel.get_global_rect().get_center())
	check(preferences.sort_creation_classes,"Cancel restores the original class order preference")
	stock.open()
	await submit_option_search(search,"Sort Character Creation Classes")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var reloaded:=Options.new()
	preferences.get_parent().add_child(reloaded)
	reloaded.setup(preferences.preference_path,"")
	check(not reloaded.sort_creation_classes,"Saving class sorting off survives settings reconstruction")
	reloaded.free()
	stock.open()
	await submit_option_search(search,"Sorting")
	var reset: Button=stock.controls.sort_creation_classes_reset
	await click(reset.get_global_rect().get_center())
	check(preferences.sort_creation_classes and toggle.button_pressed,"Per-row Reset restores native sorting default")
	await click(save.get_global_rect().get_center())
	var config:=ConfigFile.new()
	check(config.load(preferences.preference_path)==OK and config.get_value("ui.chargen","sort-classes",false)==true,"Saving reset persists the class sort default")

func check_spell_sorting(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	stock.open()
	await submit_option_search(search,"ui.spellbook.sort-spells")
	var toggle: CheckBox=stock.controls.sort_spellbook_spells
	check(toggle.is_visible_in_tree() and toggle.button_pressed and not toggle.disabled,"Stock spellbook sorting defaults to on and is searchable")
	await click(toggle.get_global_rect().get_center())
	check(not preferences.sort_spellbook_spells and preferences.sort_creation_classes,"Spell sorting stages independently of class sorting")
	await click(cancel.get_global_rect().get_center())
	check(preferences.sort_spellbook_spells,"Cancel restores spell sorting")
	stock.open()
	await submit_option_search(search,"Sort Spellbook Spells")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var loaded:=Options.new()
	preferences.get_parent().add_child(loaded)
	loaded.setup(preferences.preference_path,"")
	check(not loaded.sort_spellbook_spells and loaded.sort_creation_classes,"Saving spell sorting survives reloading the options owner")
	loaded.free()
	stock.open()
	await submit_option_search(search,"Sort Spellbook Spells")
	var reset: Button=stock.controls.sort_spellbook_spells_reset
	await click(reset.get_global_rect().get_center())
	check(preferences.sort_spellbook_spells and toggle.button_pressed,"Reset restores the stock spell-sort default")
	await click(save.get_global_rect().get_center())
	var config:=ConfigFile.new()
	check(config.load(preferences.preference_path)==OK and config.get_value("ui.spellbook","sort-spells",false)==true,"Reset persists through the shared Save transaction")

func check_unconstrained_scale(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var window := Options.WindowSettings.new()
	root.add_child(window)
	window.configure(root, preferences.preference_path)
	preferences.window_settings = window
	stock.open()
	stock.controls.categories.current_tab = 2
	await process_frame
	var toggle: CheckBox = stock.controls.ui_scale_unconstrained
	check(not toggle.is_visible_in_tree() and not window.unconstrained, "Unconstrain starts off in the collapsed advanced UI group")
	await submit_option_search(search, "ui.unconstrain-scale")
	check(toggle.is_visible_in_tree() and not toggle.disabled and stock.controls.categories.current_tab == 2, "The advanced setting is searchable and uses the live window owner")
	var old_size := root.size
	var old_limit := window.maximum_scale
	var old_scale := window.applied_scale
	var before := FileAccess.get_sha256(preferences.preference_path)
	await click(toggle.get_global_rect().get_center())
	check(window.unconstrained and window.maximum_scale == old_limit and window.applied_scale == old_scale and FileAccess.get_sha256(preferences.preference_path) == before, "The draft affects the next scale calculation without resizing or writing the profile")
	root.size = old_size + Vector2i(30, 40)
	await process_frame
	await process_frame
	check(window.maximum_scale == 4.0 and window.applied_scale == 1.0, "Resizing uses the staged 4.0 limit and preserves the fixed 1.0 scale")
	await click(cancel.get_global_rect().get_center())
	check(not window.unconstrained and FileAccess.get_sha256(preferences.preference_path) == before, "Cancel restores the constrained policy and preserves the saved profile")
	root.size = old_size
	await process_frame
	await process_frame
	check(window.maximum_scale == old_limit, "The next resize uses the restored window-size limit")
	stock.open()
	await process_frame
	await submit_option_search(search, "Unconstrain UI Scale")
	await click(toggle.get_global_rect().get_center())
	check(window.unconstrained and toggle.button_pressed, "Reopening the advanced row accepts another click")
	await click(save.get_global_rect().get_center())
	var saved := ConfigFile.new()
	check(not stock.visible and saved.load(preferences.preference_path) == OK and saved.get_value("interface", "ui_scale_unconstrained", false), "Save writes the existing UI scale key through the shared transaction")
	window.close()
	window.free()
	var restarted := Options.WindowSettings.new()
	root.add_child(restarted)
	restarted.configure(root, preferences.preference_path)
	preferences.window_settings = restarted
	check(restarted.unconstrained and restarted.maximum_scale == 4.0 and restarted.applied_scale == 1.0, "Window settings reload the saved range on reconstruction")
	stock.open()
	await process_frame
	await submit_option_search(search, "Unconstrain UI Scale")
	await click(stock.controls.ui_scale_unconstrained_reset.get_global_rect().get_center())
	check(not toggle.button_pressed and not restarted.unconstrained, "Reset stages the shipped off default")
	await click(save.get_global_rect().get_center())
	check(saved.load(preferences.preference_path) == OK and saved.get_value("interface", "ui_scale_unconstrained", true) == false, "Saving Reset persists the off default")
	await check_vsync(stock, restarted, search, save, cancel)
	restarted.close()
	restarted.free()

func check_vsync(stock: StockOptions, window: Options.WindowSettings, search: LineEdit, save: Button, cancel: Button) -> void:
	stock.open()
	await process_frame
	await submit_option_search(search, "VSync Mode")
	var editor: OptionButton = stock.controls.vsync_mode
	check(editor.is_visible_in_tree() and not editor.disabled and stock.controls.categories.current_tab == 1, "Search reveals VSync Mode in Graphics")
	check(editor.get_selected_id() == DisplayServer.VSYNC_ADAPTIVE and editor.item_count == 3 and editor.get_item_text(0) == "Off" and editor.get_item_text(1) == "On" and editor.get_item_text(2) == "Adaptive", "VSync has the three shipped choices and starts at Adaptive")
	var before := FileAccess.get_sha256(window.preference_path)
	await choose_option(editor, 0)
	check(window.vsync_mode == DisplayServer.VSYNC_DISABLED and FileAccess.get_sha256(window.preference_path) == before, "Choosing Off edits the window owner without writing preferences")
	await click(cancel.get_global_rect().get_center())
	check(window.vsync_mode == DisplayServer.VSYNC_ADAPTIVE and FileAccess.get_sha256(window.preference_path) == before, "Cancel rolls the window mode request back to Adaptive")
	stock.open()
	await process_frame
	await submit_option_search(search, "graphics.video.vsync.mode")
	await choose_option(editor, 1)
	await click(save.get_global_rect().get_center())
	var saved := ConfigFile.new()
	check(saved.load(window.preference_path) == OK and saved.get_value("graphics.video", "vsync_mode") == "on", "Save writes the original On token")
	stock.open()
	await process_frame
	await submit_option_search(search, "VSync Mode")
	await click(stock.controls.vsync_mode_reset.get_global_rect().get_center())
	check(editor.get_selected_id() == DisplayServer.VSYNC_ADAPTIVE and window.vsync_mode == DisplayServer.VSYNC_ADAPTIVE, "Reset stages the native Adaptive default")
	await click(save.get_global_rect().get_center())
	check(saved.load(window.preference_path) == OK and saved.get_value("graphics.video", "vsync_mode") == "adaptive", "Saving Reset persists Adaptive")

func check_sky_boxes(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var events: Array[bool] = []
	preferences.sky_boxes_changed.connect(func(enabled: bool): events.append(enabled))
	stock.open()
	await process_frame
	await submit_option_search(search, "Enable Sky Boxes")
	var toggle: CheckBox = stock.controls.sky_boxes
	check(toggle.is_visible_in_tree() and toggle.button_pressed and stock.controls.categories.current_tab == 1, "The stock Sky Boxes option starts enabled and is searchable in Graphics")
	var before := FileAccess.get_sha256(preferences.preference_path)
	await click(toggle.get_global_rect().get_center())
	check(not preferences.sky_boxes_enabled and events == [false] and FileAccess.get_sha256(preferences.preference_path) == before, "The toggle previews immediately without changing the profile")
	await click(cancel.get_global_rect().get_center())
	check(preferences.sky_boxes_enabled and events == [false, true], "Cancel restores the active sky setting")
	stock.open()
	await process_frame
	await submit_option_search(search, "graphics.skyboxes.enabled")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path, "")
	check(not fresh.sky_boxes_enabled and events == [false, true, false], "Save survives creation of a fresh settings owner")
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search, "Enable Sky Boxes")
	await click(stock.controls.sky_boxes_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var saved := ConfigFile.new()
	check(events == [false, true, false, true] and saved.load(preferences.preference_path) == OK and saved.get_value("rendering", "sky_boxes_enabled"), "Reset and Save restore the shipped on default")

func check_tile_borders(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	stock.open()
	await process_frame
	await submit_option_search(search, "Enable Tile Border")
	var toggle: CheckBox = stock.controls.tile_borders
	check(toggle.is_visible_in_tree() and toggle.button_pressed and stock.controls.categories.current_tab==1, "Tile Border starts on in the stock Graphics category")
	var before := FileAccess.get_sha256(preferences.preference_path)
	await click(toggle.get_global_rect().get_center())
	check(not preferences.tile_borders_enabled and not preferences.tile_borders_toggle.button_pressed and FileAccess.get_sha256(preferences.preference_path)==before, "The pending change mirrors the existing Client Options control without writing the file")
	await click(cancel.get_global_rect().get_center())
	check(preferences.tile_borders_enabled and preferences.tile_borders_toggle.button_pressed, "Cancel restores the shared option for the next area")
	stock.open()
	await process_frame
	await submit_option_search(search, "graphics.tile-borders.enabled")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh := Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path, "")
	check(not fresh.tile_borders_enabled and not fresh.tile_borders_toggle.button_pressed, "Save preserves Off across settings reconstruction")
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search, "Enable Tile Border")
	await click(stock.controls.tile_borders_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var saved := ConfigFile.new()
	check(preferences.tile_borders_enabled and saved.load(preferences.preference_path)==OK and saved.get_value("rendering","tile_borders_enabled"), "Reset and Save restore the original On value")

func check_resource_lookup_logging(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var catalog:=ResourceCatalog.new()
	var fixture:=preferences.preference_path+".lookup-resources"
	check(DirAccess.make_dir_recursive_absolute(fixture)==OK,"Resource lookup logging creates an isolated loose-resource fixture")
	var file:=FileAccess.open(fixture.path_join("opt250_hit.2da"),FileAccess.WRITE)
	if file==null: return
	file.store_string("2DA V2.0\n")
	file.close()
	check(catalog.mount_directory(fixture),"The lookup fixture uses the production loose catalog")
	catalog.build_resource_index()
	var fork=catalog.fork()
	var section:="game.log.resman.lookup-failures"
	var toggle: CheckBox=stock.controls.log_resource_lookup_failures
	var before:=FileAccess.get_sha256(preferences.preference_path)
	print("STOCK-250-BEGIN")
	catalog.get_resource("opt250_first",2002)
	stock.open()
	await process_frame
	await submit_option_search(search,section+".enabled")
	check(toggle.is_visible_in_tree() and not toggle.button_pressed and stock.controls.categories.current_tab==0,
		"The resource logging switch is searchable under Game and defaults off")
	await click(toggle.get_global_rect().get_center())
	check(preferences.log_resource_lookup_failures and FileAccess.get_sha256(preferences.preference_path)==before,
		"The stock checkbox previews resource logging without changing the file")
	fork.get_resource("OPT250_FIRST",2047)
	for type in [2022,2072,2078]: catalog.get_resource("opt250_second",type)
	check(not catalog.has_resource("opt250_second",2047),"Presence checks keep their ordinary false result")
	var task:=WorkerThreadPool.add_task(func(): fork.get_resource("opt250_second",2047))
	WorkerThreadPool.wait_for_task_completion(task)
	check(not fork.failure.is_empty(),"A worker demand still reports its original failure")
	check(catalog.get_resource("opt250_hit",2017).get_string_from_ascii()=="2DA V2.0\n","Tracing leaves a cacheable successful resource alone")
	var unavailable:=ResourceCatalog.new()
	unavailable.layers=[{"kind":"loose","entries":{"opt250_bound:2017":{"path":fixture.path_join("opt250_unavailable.2da")}}}]
	check(unavailable.get_resource("opt250_bound",2017).is_empty() and unavailable.failure.begins_with("Selected loose resource"),
		"A binding failure keeps its read error and stays outside the lookup stream")
	catalog.get_resource("C:\\private\\fixture.2da",2017)
	catalog.get_resource("OPT250_SECOND",2017)
	catalog.get_resource("opt250_first",2017)
	catalog.get_resource("opt250_unknown",65534)
	await click(cancel.get_global_rect().get_center())
	check(not preferences.log_resource_lookup_failures and FileAccess.get_sha256(preferences.preference_path)==before,
		"Cancel restores the Off transaction value")
	catalog.get_resource("opt250_loop_off",2002)
	stock.open()
	await process_frame
	await submit_option_search(search,"Resman Lookup Failures Enabled")
	await click(toggle.get_global_rect().get_center())
	catalog.get_resource("OPT250_LOOP_OFF",2047)
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(fresh.log_resource_lookup_failures,"Fresh settings restore the saved On value")
	fresh.free()
	fork.get_resource("opt250_last",2002)
	catalog.get_resource("",2002)
	stock.open()
	await process_frame
	await submit_option_search(search,section+".enabled")
	await click(stock.controls.log_resource_lookup_failures_reset.get_global_rect().get_center())
	catalog.get_resource("opt250_reset",2002)
	await click(save.get_global_rect().get_center())
	var saved:=ConfigFile.new()
	check(not preferences.log_resource_lookup_failures and saved.load(preferences.preference_path)==OK and not saved.get_value(section,"enabled",true),
		"Reset previews Off and Save persists the stock default")
	print("STOCK-250-END")

func check_chat_window_logging(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var chat := ServerChat.new()
	root.add_child(chat)
	chat.setup()
	chat.hide()
	chat.chat_window_logging_enabled=func(): return preferences.log_chat_window
	chat.append_message({"text": "logging_default_off"})
	stock.open()
	await process_frame
	await submit_option_search(search, "Game Log Chat All")
	var toggle: CheckBox=stock.controls.log_chat_window
	check(toggle.is_visible_in_tree() and not toggle.button_pressed and stock.controls.categories.current_tab==0,
		"The Logging checkbox is searchable under Game and defaults off")
	var before:=FileAccess.get_sha256(preferences.preference_path)
	await click(toggle.get_global_rect().get_center())
	check(preferences.log_chat_window and FileAccess.get_sha256(preferences.preference_path)==before,
		"Changing the checkbox previews logging live without writing the profile")
	chat.append_message({"channel":1,"name":Rich.parse("Fixture"),"rich":Rich.parse("<c"+String.chr(0x7f)+String.chr(0x7f)+String.chr(0x7f)+">logging_preview_talk</c>")})
	chat.append_message({"system":true,"text":"logging_preview_system"})
	await click(cancel.get_global_rect().get_center())
	check(not preferences.log_chat_window and FileAccess.get_sha256(preferences.preference_path)==before,
		"Cancel stops logging new lines without changing the saved setting")
	chat.append_message({"text":"logging_cancel_off"})
	check(chat.rows.size()==4 and chat.rows[1].rich.text=="logging_preview_talk",
		"Logging keeps the stored chat text and history intact")
	stock.open()
	await process_frame
	await submit_option_search(search, "game.log.chat.all.enabled")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path, "")
	check(fresh.log_chat_window, "Saving persists the logging choice on settings reload")
	chat.chat_window_logging_enabled=func(): return fresh.log_chat_window
	chat.append_message({"text":"logging_reloaded_on"})
	chat.chat_window_logging_enabled=func(): return preferences.log_chat_window
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search, "Game Log Chat All")
	await click(stock.controls.log_chat_window_reset.get_global_rect().get_center())
	chat.append_message({"text":"logging_reset_off"})
	await click(save.get_global_rect().get_center())
	var saved:=ConfigFile.new()
	check(not preferences.log_chat_window and saved.load(preferences.preference_path)==OK and not saved.get_value("game.log.chat.all","enabled",true),
		"Reset takes effect immediately and Save persists the original off default")
	chat.free()

func check_speech_text_logging(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button, install: String) -> void:
	var ui:=Gameplay.new()
	root.add_child(ui)
	ui.set_process(false)
	ui.chat=ServerChat.new()
	ui.add_child(ui.chat)
	ui.chat.setup()
	ui.chat.hide()
	ui.generation=7
	ui.area_id=91
	ui.native_connection_query=func():return 3
	ui.text.objects[42]={"id":42,"objectType":5,"areaId":91,"nativeLifetime":2,"clientKnownLifetime":3,
		"appearance":{"name":{"text":"Fixture Speaker"}}}
	if not install.is_empty():
		check(ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")) and ui.text.publish_native_family(false,true),
			"Load the installed TLK labels for the diagnostic fixture")
	ui.speech_text_logging_enabled=func():return preferences.log_speech_text
	var witness:={"version":1,"serial":1,"connection":3,"generation":7,"areaId":91,
		"source":{"id":42,"objectType":5,"areaId":91,"nativeLifetime":2,"knownLifetime":3},
		"speakerPeer":{"id":12,"account":"Fixture Account"}}
	var speech:={"kind":"server-speech","channel":1,"objectId":42,"text":{"text":"speech_default_off"},"nativeTextEvent":witness}
	ui.present(speech)
	stock.open()
	await process_frame
	await submit_option_search(search,"Game Log Chat Text")
	var toggle: CheckBox=stock.controls.log_speech_text
	var before:=FileAccess.get_sha256(preferences.preference_path)
	check(toggle.is_visible_in_tree() and not toggle.button_pressed and stock.controls.categories.current_tab==0,
		"The speech diagnostic toggle is searchable under Game and starts off")
	await click(toggle.get_global_rect().get_center())
	check(preferences.log_speech_text and not preferences.log_chat_window and not preferences.log_emotes and FileAccess.get_sha256(preferences.preference_path)==before,
		"Preview enables only the selected speech sink and leaves the settings file unchanged")
	speech.text.text="speech_fixture_talk"
	ui.present(speech)
	var remote:=speech.duplicate(true)
	remote.channel=14
	remote.speakerName={"text":"Fixture Name On Wire"}
	remote.text.text="speech_fixture_dm"
	if not install.is_empty():ui.present(remote)
	var system:={"kind":"server-speech","channel":5,"text":{"text":"speech_fixture_system"}}
	if not install.is_empty():ui.present(system)
	ui.chat.append_message({"system":true,"text":"speech_fixture_other_window_row"})
	await click(cancel.get_global_rect().get_center())
	speech.text.text="speech_cancel_off"
	ui.present(speech)
	check(not preferences.log_speech_text and FileAccess.get_sha256(preferences.preference_path)==before,
		"Cancel restores the live speech diagnostic gate without saving")
	stock.open()
	await process_frame
	await submit_option_search(search,"game.log.chat.text.enabled")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(fresh.log_speech_text and not fresh.log_chat_window and not fresh.log_emotes,"Only the speech diagnostic preference survives reload as enabled")
	ui.speech_text_logging_enabled=func():return fresh.log_speech_text
	speech.text.text="speech_fixture_reload"
	ui.present(speech)
	ui.speech_text_logging_enabled=func():return preferences.log_speech_text
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search,"Game Log Chat Text")
	await click(stock.controls.log_speech_text_reset.get_global_rect().get_center())
	speech.text.text="speech_reset_off"
	ui.present(speech)
	await click(save.get_global_rect().get_center())
	var saved:=ConfigFile.new()
	check(saved.load(preferences.preference_path)==OK and not saved.get_value("game.log.chat.text","enabled",true),"Reset then Save persists the stock disabled state")
	check(ui.chat.rows.size()==(8 if not install.is_empty() else 6) and ui.chat.rows.all(func(row):return not row.has("speechDiagnostic")),
		"The diagnostic keeps all chat rows present without adding the account log to chat history")
	ui.close()
	ui.free()

func check_emote_logging(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button, install: String) -> void:
	var ui:=Gameplay.new()
	var desktop:=Gameplay.Desktop.new()
	desktop.owner_ui=ui
	desktop.actor_id=99
	desktop.objects={99:{"replicated":{"position":[1,2,3]}}}
	var refs:=[1010,1010,1010,703,66856,66857,1069,699,66859,66860,66861,4723,984,985,66863,66864,
		110524,110525,110526,110527,110528,110529,110530]
	var policy:=desktop.shortcut_rules
	for id in refs.size():
		var row: Dictionary=policy.emote(id)
		check(Gameplay.Desktop.QuickbarRadial.emote_log_reference(row.animation,row.voice)==refs[id],
			"Native log reference matches animation and voice at stock emote slot %d" % id)
	var sent: Array[Dictionary]=[]
	var setting: Array[Options]=[preferences]
	desktop.request.connect(func(value: Dictionary):
		sent.append(value)
		if setting[0].log_emotes and value.kind=="native-emote":
			ui.log_local_emote(value.animation,value.voice))
	var installed:=not install.is_empty()
	if installed:
		check(ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")),"Open the installed talk table for actual emitted emote labels")
	var emote:={"type":8,"intParam":20}
	desktop.activate(emote)
	stock.open()
	await process_frame
	await submit_option_search(search,"Game Log Chat Emotes")
	var toggle: CheckBox=stock.controls.log_emotes
	var before:=FileAccess.get_sha256(preferences.preference_path)
	check(toggle.is_visible_in_tree() and not toggle.button_pressed and stock.controls.categories.current_tab==0,
		"The Game Logging checkbox is searchable and defaults off")
	await click(toggle.get_global_rect().get_center())
	check(preferences.log_emotes and FileAccess.get_sha256(preferences.preference_path)==before and not preferences.log_chat_window,
		"Emote logging previews independently of the chat window and leaves the saved file alone")
	for id in [5,6,11]: desktop.activate({"type":8,"intParam":id})
	desktop.activate({"type":42,"intParam":22})
	desktop.activate({"type":8,"intParam":23})
	check(sent.size()==5 and sent.map(func(row: Dictionary):return row.get("animation",-1))==[47,29,29,58,-1],
		"Logging preserves animation and Quick Chat dispatch and rejects invalid emote slots")
	await click(cancel.get_global_rect().get_center())
	desktop.activate(emote)
	check(not preferences.log_emotes and FileAccess.get_sha256(preferences.preference_path)==before,
		"Cancel restores the live log gate without saving the preview")
	stock.open()
	await process_frame
	await submit_option_search(search,"game.log.chat.emotes.enabled")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	setting[0]=fresh
	check(fresh.log_emotes and not fresh.log_chat_window,"Emote logging survives a settings restart independently")
	desktop.activate(emote)
	setting[0]=preferences
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search,"Game Log Chat Emotes")
	await click(stock.controls.log_emotes_reset.get_global_rect().get_center())
	desktop.activate(emote)
	await click(save.get_global_rect().get_center())
	var saved:=ConfigFile.new()
	check(not preferences.log_emotes and saved.load(preferences.preference_path)==OK and not saved.get_value("game.log.chat.emotes","enabled",true),
		"Reset disables new log output and Save persists the default")
	desktop.free()
	ui.free()

func check_hilite_preference(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var registry:=preload("res://systems/entity_registry.gd").new()
	root.add_child(registry)
	registry.set_hilite_enabled(preferences.hilite_enabled)
	preferences.hilite_enabled_changed.connect(registry.set_hilite_enabled)
	stock.open()
	await process_frame
	await submit_option_search(search,"Graphics Hilite")
	var toggle: CheckBox=stock.controls.hilite_enabled
	var before:=FileAccess.get_sha256(preferences.preference_path)
	check(toggle.is_visible_in_tree() and toggle.button_pressed and stock.controls.categories.current_tab==2,
		"Graphics Hilite is searchable in UI Accessibility with the original On default")
	await click(toggle.get_global_rect().get_center())
	check(not preferences.hilite_enabled and not registry.hilite_enabled and FileAccess.get_sha256(preferences.preference_path)==before,
		"The pending checkbox updates the live registry while preserving the saved file")
	await click(cancel.get_global_rect().get_center())
	check(registry.hilite_enabled and FileAccess.get_sha256(preferences.preference_path)==before,"Cancel restores the live highlight gate")
	stock.open()
	await process_frame
	await submit_option_search(search,"graphics.hilite.enabled")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(not fresh.hilite_enabled,"Saving disabled Hilite survives settings reload")
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search,"Graphics Hilite")
	await click(stock.controls.hilite_enabled_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var saved:=ConfigFile.new()
	check(registry.hilite_enabled and saved.load(preferences.preference_path)==OK and saved.get_value("graphics.hilite","enabled",false),
		"Reset restores native On immediately and saving persists it")
	registry.free()

func check_hilite_glow_preference(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var registry:=preload("res://systems/entity_registry.gd").new()
	root.add_child(registry)
	registry.configure_live_highlights(null,null,null,preferences.hilite_enabled,preferences.hilite_glow)
	preferences.hilite_glow_changed.connect(registry.set_hilite_glow)
	stock.open()
	await process_frame
	await submit_option_search(search,"Graphics Hilite Glow")
	var toggle: CheckBox=stock.controls.hilite_glow
	var before:=FileAccess.get_sha256(preferences.preference_path)
	check(toggle.is_visible_in_tree() and toggle.button_pressed and stock.controls.categories.current_tab==2,
		"Graphics Hilite Glow appears under UI Accessibility with the original On default")
	await click(toggle.get_global_rect().get_center())
	check(not registry.native_highlight.glow_enabled and registry.hilite_enabled and FileAccess.get_sha256(preferences.preference_path)==before,
		"A real pending Glow edit applies immediately while leaving the separate Hilite gate and saved file untouched")
	await click(cancel.get_global_rect().get_center())
	check(registry.native_highlight.glow_enabled and FileAccess.get_sha256(preferences.preference_path)==before,
		"Cancel restores the live Glow gate")
	stock.open()
	await process_frame
	await submit_option_search(search,"graphics.hilite.glow")
	await click(toggle.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	check(not fresh.hilite_glow and fresh.hilite_enabled,"Saving Glow Off survives reload independently of Hilite")
	fresh.free()
	stock.open()
	await process_frame
	await submit_option_search(search,"Graphics Hilite Glow")
	await click(stock.controls.hilite_glow_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	var saved:=ConfigFile.new()
	check(registry.native_highlight.glow_enabled and saved.load(preferences.preference_path)==OK and saved.get_value("graphics.hilite","glow",false),
		"Reset restores the original On value and Save persists it")
	registry.free()

func check_hilite_palette(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var palette=load("res://systems/native_data/highlight_palette.gd")
	var registry:=preload("res://systems/entity_registry.gd").new()
	root.add_child(registry)
	registry.configure_live_highlights(null,null,null,true,true,preferences.hilite_colors)
	preferences.hilite_color_changed.connect(registry.set_hilite_color)
	var before:=FileAccess.get_sha256(preferences.preference_path)
	var preview:="#315FA9"
	stock.open()
	await process_frame
	for role: String in palette.DEFAULTS:
		var field: String=palette.PREFIX + role
		await submit_option_search(search,"graphics.hilite.color." + role)
		var editor: LineEdit=stock.controls[field]
		check(editor.is_visible_in_tree() and editor.text==palette.DEFAULTS[role] and stock.controls.categories.current_tab==2,
			"Stock palette editor is searchable with the original default for "+role)
		await click(editor.get_global_rect().get_center())
		editor.text=preview
		for pressed in [true,false]:
			var key:=InputEventKey.new()
			key.keycode=KEY_ENTER;key.pressed=pressed
			root.push_input(key,true)
			await process_frame
		check(preferences.hilite_colors[role]==preview and registry.hilite_palette[role]==palette.color(preview),
			"Real Enter commits preview to the correct world palette entry "+role)
		await click(stock.controls[field+"_reset"].get_global_rect().get_center())
		check(preferences.hilite_colors[role]==palette.DEFAULTS[role],"Reset stages the original default for "+role)
	check(FileAccess.get_sha256(preferences.preference_path)==before,"Palette preview and Reset leave saved settings untouched")
	await submit_option_search(search,"graphics.hilite.color.trigger")
	var trigger: LineEdit=stock.controls.hilite_color_trigger
	await click(trigger.get_global_rect().get_center())
	trigger.text="#112244"
	for pressed in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=KEY_ENTER;event.pressed=pressed
		root.push_input(event,true)
		await process_frame
	await click(cancel.get_global_rect().get_center())
	check(registry.hilite_palette.trigger==palette.color(palette.DEFAULTS.trigger) and FileAccess.get_sha256(preferences.preference_path)==before,
		"Cancel restores the applied palette and retains the saved file")
	stock.open()
	await process_frame
	await submit_option_search(search,"graphics.hilite.color.placeable")
	var placeable: LineEdit=stock.controls.hilite_color_placeable
	await click(placeable.get_global_rect().get_center())
	placeable.text="#ffffff80"
	placeable.text_changed.emit(placeable.text)
	check(placeable.has_theme_color_override("font_color"),"The stock opaque editor marks an eight-digit draft invalid")
	for pressed in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=KEY_ENTER;event.pressed=pressed
		root.push_input(event,true)
		await process_frame
	check(preferences.hilite_colors.placeable==palette.DEFAULTS.placeable,"Invalid draft cannot change the effect")
	for role: String in palette.DEFAULTS:
		await submit_option_search(search,"graphics.hilite.color." + role)
		var editor: LineEdit=stock.controls[palette.PREFIX + role]
		await click(editor.get_global_rect().get_center())
		editor.text=preview
		for pressed in [true,false]:
			var event:=InputEventKey.new()
			event.keycode=KEY_ENTER;event.pressed=pressed
			root.push_input(event,true)
			await process_frame
	await click(save.get_global_rect().get_center())
	var fresh:=Options.new()
	root.add_child(fresh)
	fresh.setup(preferences.preference_path,"")
	for role: String in palette.DEFAULTS:
		check(fresh.hilite_colors[role]==preview,
			"Save and profile reload preserve spelling for "+role)
	check(fresh.hilite_enabled and fresh.hilite_glow,"Saving the palette preserves the independent selection gates")
	fresh.free()
	registry.free()

func check_hilite_channel_colors(stock: StockOptions, preferences: Options, search: LineEdit, save: Button, cancel: Button) -> void:
	var hover: LineEdit = stock.controls.hilite_channel_color_hover
	var tab: LineEdit = stock.controls.hilite_channel_color_tab
	var role_colors := preferences.hilite_colors.duplicate()
	var before := FileAccess.get_sha256(preferences.preference_path)
	var applied := {}
	var preview := func(colors: Dictionary):
		applied.clear()
		applied.merge(colors)
	preferences.hilite_channel_colors_changed.connect(preview)
	stock.open()

	await submit_option_search(search, "mouse-over highlight color")
	var categories: TabContainer = stock.controls.categories
	check(hover.is_visible_in_tree() and hover.text.is_empty() and hover.placeholder_text == "Default colors"
		and categories.get_tab_title(categories.current_tab) == "UI",
		"Mouse-over highlight color is searchable under UI and defaults to role colors")
	await click(hover.get_global_rect().get_center())
	hover.text = "#214365"
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = pressed
		root.push_input(event, true)
		await process_frame
	check(applied == {"hover": Color("#214365")} and preferences.hilite_colors == role_colors
		and FileAccess.get_sha256(preferences.preference_path) == before,
		"Enter previews only the mouse-over override without editing role colors or writing settings")

	await submit_option_search(search, "client.highlight.tab-color")
	check(tab.is_visible_in_tree() and tab.text.is_empty() and tab.placeholder_text == "Default colors", "Tab highlight color has its own searchable control and default")
	await click(tab.get_global_rect().get_center())
	tab.text = "#11335577"
	tab.text_changed.emit(tab.text)
	check(tab.has_theme_color_override("font_color"), "Tab highlight color marks a draft with alpha invalid")
	await click(save.get_global_rect().get_center())
	check(stock.visible and stock.controls.save_error.visible and applied == {"hover": Color("#214365")}
		and FileAccess.get_sha256(preferences.preference_path) == before,
		"An invalid Tab draft blocks Save without changing the live palette or stored preferences")
	await click(tab.get_global_rect().get_center())
	tab.text = "#402060"
	await click(save.get_global_rect().get_center())
	var both := {"hover": Color("#214365"), "tab": Color("#402060")}
	var saved := ConfigFile.new()
	check(not stock.visible and applied == both and saved.load(preferences.preference_path) == OK
		and saved.get_value("client.highlight", "hover-color", "") == "#214365"
		and saved.get_value("client.highlight", "tab-color", "") == "#402060",
		"Save applies a valid Tab draft without Enter and persists both colors independently")
	var reloaded := Options.new()
	root.add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(reloaded.hilite_channel_palette() == both and reloaded.hilite_colors == role_colors,
		"Reload restores both overrides without changing role colors")
	reloaded.free()

	var committed := FileAccess.get_sha256(preferences.preference_path)
	stock.open()
	await submit_option_search(search, "client.highlight.hover-color")
	await click(stock.controls.hilite_channel_color_hover_reset.get_global_rect().get_center())
	check(hover.text.is_empty() and applied == {"tab": Color("#402060")},
		"Mouse-over Reset immediately restores role colors for just the hovered channel")
	await click(cancel.get_global_rect().get_center())
	check(not stock.visible and applied == both and FileAccess.get_sha256(preferences.preference_path) == committed,
		"Cancel restores the saved mouse-over override without changing the file")

	stock.open()
	await submit_option_search(search, "client.highlight.tab-color")
	await click(stock.controls.hilite_channel_color_tab_reset.get_global_rect().get_center())
	await click(save.get_global_rect().get_center())
	reloaded = Options.new()
	root.add_child(reloaded)
	reloaded.setup(preferences.preference_path, "")
	check(not stock.visible and applied == {"hover": Color("#214365")}
		and reloaded.hilite_channel_palette() == applied and reloaded.hilite_colors == role_colors,
		"Saving Tab Reset leaves mouse-over customized and Tab using role colors across reload")
	reloaded.free()
	preferences.hilite_channel_colors_changed.disconnect(preview)
