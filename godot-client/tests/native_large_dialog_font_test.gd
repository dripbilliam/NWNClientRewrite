extends "res://tests/native_modal_late_chat_test.gd"

const DialogFont = preload("res://systems/native_data/large_dialog_font.gd")
const InventorySlot = preload("res://systems/inventory_slot.gd")
const CharacterLobby = preload("res://systems/character_lobby.gd")
const Gff = preload("res://systems/native_data/gff_document.gd")

func wait_until(predicate: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await process_frame
	return predicate.call()

func applies(control: Control, name: String, size: int, font_key: String = "font") -> bool:
	return str(control.get_meta("native_font_applied", "")) == name and control.get_theme_font_size(font_key + "_size" if font_key != "font" else "font_size") == size

func find_authored_font(node: Dictionary, tag: String) -> String:
	if str(node.get("Obj_Tag", "")).to_lower() == tag:
		return str(node.get("Obj_Caption", {}).get("AurString_Font", ""))
	for child in node.get("Obj_ChildList", []):
		var selected := find_authored_font(child, tag)
		if not selected.is_empty(): return selected
	return ""

func pregame_sources(catalog) -> void:
	for asset in ["srv_srvdetails", "directconnect"]:
		var parser := Gff.new()
		var document := parser.parse(catalog.get_resource(asset,2047))
		var password_font := find_authored_font(document.get("root", {}),"passwordlabel")
		check(parser.failure.is_empty() and not password_font.is_empty() and DialogFont.stock_font_name(password_font,true)==DialogFont.stock_font_name(password_font,false), "Imported %s PasswordLabel keeps its authored, preference-independent font" % asset)

func lobby_font_checks(ui, surface: SubViewport, catalog, cache_path: String) -> void:
	var chooser := CharacterLobby.new()
	surface.add_child(chooser)
	chooser.dialog_font_options = ui.popup_options
	chooser.configure_native(ui.inventory.frame_skin,ui.text,catalog,cache_path,true)
	if check(await wait_until(func(): return chooser.native_chooser.layout_ready),"Actual installed multiplayer lobby pages prepare without a server"):
		var pages = chooser.native_chooser.extra_pages
		var state := {"phase":"character-selection","serverInfo":{"moduleName":"Owned fixture"}}
		pages.present(1,state,17)
		check(await wait_until(func(): return applies(pages.info_text,DialogFont.font_name(true),16,"normal_font")),"The stock lobby Server Info body picks the high-resolution resource")
		ui.popup_options.change(DialogFont.KEY,false)
		pages.present(2,state,17)
		pages.present(1,state,17)
		check(applies(pages.info_text,DialogFont.font_name(true),16,"normal_font"),"A tab change retains the current lobby panel's constructed font")
		pages.present(1,state,18)
		check(await wait_until(func(): return applies(pages.info_text,DialogFont.font_name(false),14,"normal_font")),"A later lobby session constructs its Server Info with the new choice")
		ui.popup_options.change(DialogFont.KEY,true)
	chooser.close_native()
	chooser.queue_free()

func radial_font_checks(ui) -> void:
	var radial = ui.desktop.radial
	var entries := [{"slot":0,"label":"A prepared spell","uses":3}]
	wheel_open(radial)
	var menu := {"kind":"action-menu","requestId":radial.request_id,"menuId":3,"depth":0,"entries":entries,"title":"Owned test"}
	radial.receive(menu)
	var count: Label = radial.counts[0]
	check(await wait_until(func(): return count.text=="3" and applies(count,DialogFont.font_name(true),16)),"An actual radial spell count presents the installed high-resolution font")
	ui.popup_options.change(DialogFont.KEY,false)
	check(applies(count,DialogFont.font_name(true),16),"An existing spell count retains its constructed font")
	menu.menuId = 4
	radial.receive(menu)
	check(await wait_until(func(): return count.text=="3" and applies(count,DialogFont.font_name(false),14)),"A newly constructed radial spell label uses the current choice")
	ui.popup_options.change(DialogFont.KEY,true)
	radial.reset()

func damage_font_checks(ui) -> void:
	var high := DialogFont.font_name(true)
	var normal := DialogFont.font_name(false)
	check(DialogFont.stock_font_name("FnT_fLoAtY_sMaL",true)==high and DialogFont.stock_font_name(DialogFont.FLOATY_ALIAS,false)==normal, "Only the case-insensitive stock floating-text alias follows the preference")
	check(DialogFont.stock_font_name("ttf fnt_default 17",true)=="ttf fnt_default 17" and DialogFont.stock_font_name("fnt_galahad14",true)=="ttf fnt_maintext 17" and DialogFont.stock_font_name("fnt_console",true)==normal, "Explicit, legacy main-text, and console resources follow their own native resolution")
	ui.text.objects[42]={"id":42}
	ui.text.tables["damagetypes"]={"orderedRows":[{"DamageTypeGroup":0}]}
	ui.text.tables["damagetypegroups"]={"orderedRows":[{"ColorR":255,"ColorG":100,"ColorB":1,"FeedbackStrref":512}]}
	var message := {"kind":"damage-feedback","sourceId":42,"targetId":42,"damage":[37]}
	ui.feedback.damage_totals_only = false
	ui.present(message)
	if not check(ui.feedback.floating.size()==1 and ui.feedback.floating[0].get("font")==DialogFont.FLOATY_ALIAS and ui.floating_rows.size()==1, "CC3 grouped damage creates a live font-tagged floaty"):
		return
	var group_label: RichTextLabel = ui.floating_rows[0].label
	check(await wait_until(func(): return applies(group_label,high,16,"normal_font")), "The new grouped floaty resolves to the installed high-resolution font")
	ui.popup_options.change(DialogFont.KEY,false)
	ui.feedback.damage_totals_only = true
	ui.present(message)
	if not check(ui.feedback.floating.size()==1 and ui.feedback.floating[0].get("font")==DialogFont.FLOATY_ALIAS and ui.floating_rows.size()==2, "CC3 summed damage creates a second live font-tagged floaty"):
		return
	var total_label: RichTextLabel = ui.floating_rows[1].label
	check(await wait_until(func(): return applies(total_label,normal,14,"normal_font")), "The summed floaty uses the current ordinary font")
	check(applies(group_label,high,16,"normal_font"), "Already-created floating text retains its constructor-selected font")

func other_consumer_checks(ui) -> void:
	var quickbar = ui.desktop.quickbar_frame
	var party = ui.desktop.party_frame
	var conversation = ui.conversation_skin
	for assets in [quickbar.assets, party.assets, conversation.assets]:
		assets.process_mode = Node.PROCESS_MODE_ALWAYS
	quickbar._process(0)
	if not check(await wait_until(func(): return not quickbar.definition.is_empty() and party.layout_ready and conversation.layout_ready), "Installed party, quickbar, and conversation layouts prepare"):
		return
	# Headless deliberately skips GPU art admission. Use the same layout builder on the installed definition.
	if not quickbar.layout_ready: quickbar.activate()
	quickbar.panel.receive({"kind":"quickbar-view", "quickbarId":9, "rows":[{"label":"Test", "uses":3, "empty":false, "enabled":true}]})
	party.panel.receive({"kind":"party-view", "viewId":12, "actorId":1,"actions":[],"rows":[{"entryId":0, "id":42, "self":false, "available":true, "label":"Party Member", "portraitKey":"", "health":null, "canLevelUp":false}]})
	if not check(quickbar.keys.has(0) and party.panel.cards.has(0),"Received owned hotbar and roster rows build their native controls"):
		return
	var key: Label = quickbar.keys[0]
	var quickbar_count: Label = quickbar.panel.buttons[0].counter
	var party_name: Label = party.panel.cards[0].get_node("Box/Name")
	var stack := InventorySlot.new()
	ui.inventory.ui.add_child(stack)
	stack.setup(ui.inventory.ui,{"stack":8,"name":"Owned stack"})
	var high := DialogFont.font_name(true)
	var normal := DialogFont.font_name(false)
	check(await wait_until(func(): return applies(key,high,16) and applies(quickbar_count,high,16) and applies(party_name,high,16) and applies(stack.count,high,16)), "Real gameplay controls select the installed high-resolution resource")
	check(key.get_theme_font("font").get_height(16)==16 and party_name.get_theme_font("font").get_height(16)==16, "The quickbar and party nametags use actual original pixel height")
	var icon_position: Vector2 = quickbar.panel.buttons[0].image.position
	ui.popup_options.change(DialogFont.KEY,false)
	check(await wait_until(func(): return applies(key,normal,14) and applies(quickbar_count,normal,14) and applies(party_name,normal,14)), "Only the stock hot consumers rebind on a live preference change")
	check(quickbar.keys[0]==key and quickbar.panel.buttons[0].image.position==icon_position and party.panel.cards[0].get_node("Box/Name")==party_name, "The hot refresh preserves action, icon, and roster control identity")
	stack.refresh_row({"stack":4,"name":"Owned stack"},ui.inventory.ui.view_id)
	check(applies(stack.count,high,16), "Changing a positive stack count retains its existing font")
	stack.refresh_row({"stack":1,"name":"Owned stack"},ui.inventory.ui.view_id)
	stack.refresh_row({"stack":7,"name":"Owned stack"},ui.inventory.ui.view_id)
	check(await wait_until(func(): return applies(stack.count,normal,14)), "A stack count recreated after blank selects the current preference")
	ui.conversation.present({"kind":"dialog-entry","text":"Test summary"})
	ui.conversation.present({"kind":"dialog-replies","entryId":1,"replies":[{"id":0,"text":"Continue"}]})
	var reply: Button = ui.conversation.replies.get_child(0)
	check(await wait_until(func():return applies(ui.conversation.body,normal,14,"normal_font") and applies(reply.get_child(0),normal,14,"normal_font")), "First conversation construction selects the current dialog resource")
	ui.popup_options.change(DialogFont.KEY,true)
	ui.conversation.present({"kind":"dialog-close"})
	ui.conversation.present({"kind":"dialog-entry","text":"Another conversation"})
	check(conversation.dialog_font_pinned and applies(ui.conversation.body,normal,14,"normal_font"), "The retained conversation keeps its constructor selection across an ordinary close and reopen")
	stack.queue_free()

func run() -> void:
	var args: Dictionary = {}
	for argument in OS.get_cmdline_user_args():
		var pair := argument.trim_prefix("--").split("=", true, 1)
		if pair.size() == 2: args[pair[0]] = pair[1]
	if not args.has_all(["report", "install"]) or FileAccess.file_exists(args.report):
		quit(2)
		return
	var catalog := Catalog.new()
	if not check(catalog.mount_install(args.install), "Read-only installed fonts and Quick Chat source mount"):
		quit(1)
		return
	pregame_sources(catalog)
	var surface := SubViewport.new()
	surface.size = Vector2i(1100, 800)
	surface.disable_3d = true
	surface.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(surface)
	var ui = make_ui(surface, catalog, args.install, args.report)
	var chat = ui.chat_skin
	var quick = ui.desktop.quick_chat
	for worker in [ui.assets, ui.popup_fonts.assets, chat.frame.fonts.assets, chat]:
		worker.process_mode = Node.PROCESS_MODE_ALWAYS
	var prepared := await wait_until(func(): return chat.layout_ready and not quick.categories.is_empty())
	if check(prepared, "Production Chat and installed Quick Chat data prepare"):
		quick.present(quick.categories)
		check(quick.list.get_child_count() == 5, "Installed Quick Chat root page has five entries")
		var entry: LineEdit = ui.chat.entry
		var message: RichTextLabel = chat.panes[0].label
		var shortcut: Button = quick.list.get_child(0)
		var high := DialogFont.font_name(true)
		var normal := DialogFont.font_name(false)
		check(await wait_until(func(): return applies(entry, high, 16) and applies(message, high, 16, "normal_font") and applies(shortcut, high, 16)), "Default preference applies installed high-resolution fonts across all three consumers")
		var font_high: Font = shortcut.get_theme_font("font")
		var message_font: Font = message.get_theme_font("normal_font")
		check(font_high.get_height(16) == 16 and message_font.get_height(16) == 16 and entry.get_theme_font("font").get_height(16) == 16,"Chat, prompt, and Quick Chat use the installed 16 px line height")
		var geometry := [entry.scale, chat.entry_clip.size, chat.mode_button.size, ui.controls.scale]
		var page_revision: int = quick.page_revision
		ui.chat.append_message({"name":{"text":"Witness"}, "text":"Persistent chat content"})
		entry.text = "Unsent text"
		ui.popup_options.change(DialogFont.KEY, false)
		check(await wait_until(func(): return applies(entry, normal, 14) and applies(message, normal, 14, "normal_font") and applies(shortcut, normal, 14)), "Turning Off updates already-built live and Quick Chat controls")
		check(chat.mode_options.all(func(control): return applies(control, normal, 14)), "The openable mode dropdown updates all stored caption controls")
		check(entry.text == "Unsent text" and message.get_parsed_text().contains("Persistent chat content") and quick.list.get_child(0) == shortcut and quick.page_revision == page_revision, "Hot font change preserves draft, history, and Quick Chat page lifetime")
		check(geometry == [entry.scale, chat.entry_clip.size, chat.mode_button.size, ui.controls.scale], "Font selection preserves authored controls and UI scale")
		check(message.get_theme_font("normal_font") != message_font, "Chat switched actual installed font resources")
		ui.popup_options.change("font_size", 22)
		check(await wait_until(func(): return applies(message, DialogFont.font_name(false,22), 22, "normal_font")), "Chat slider applies the requested absolute size")
		ui.popup_options.change(DialogFont.KEY, true)
		check(await wait_until(func(): return applies(message, DialogFont.font_name(true,22), 22, "normal_font")), "High-resolution selection preserves the independent 22 px message choice")
		check(applies(entry, high, 16) and applies(shortcut, high, 16), "Prompt and Quick Chat retain separate stock height")
		await other_consumer_checks(ui)
		await lobby_font_checks(ui,surface,catalog,args.report+".lobby-cache")
		await radial_font_checks(ui)
		await damage_font_checks(ui)
	ui.close()
	ui.free()
	surface.queue_free()
	await process_frame
	var file := FileAccess.open(args.report, FileAccess.WRITE)
	file.store_string(JSON.stringify({"success": failures.is_empty(), "checks": checks, "failures": failures}, "  "))
	file.close()
	quit(0 if failures.is_empty() else 1)
