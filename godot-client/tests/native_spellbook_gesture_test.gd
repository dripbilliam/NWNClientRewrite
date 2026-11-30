extends "res://tests/native_quickbar_frame_test.gd"

const Book=preload("res://systems/server_spellbook.gd")
const QuickbarOwner=preload("res://systems/server_quickbar.gd")
var board: Control

class FrameStub extends Node:
	var layout_ready:=true
	func view_icons_ready(_view: Dictionary) -> bool: return true
	func view_icon_error(_view: Dictionary) -> String: return ""
	func begin_render() -> void: pass
	func render() -> void: pass
	func select_entry() -> void: pass

func row(id: int,spell: int,slot: int=-1,ready: bool=true,level: int=1) -> Dictionary:
	return {"entryId":id,"key":str(id),"label":"Spell "+str(id),"spellId":spell,"classIndex":0,"level":level,"metamagic":0,
		"slot":slot,"ready":ready,"canDrag":spell>=0,"canCast":spell>=0 and ready,"pending":false,"family":false,"uses":null}

func view(id: int) -> Dictionary:
	return {"viewId":id,"classIndex":0,"level":1,"metamagic":0,"prepared":true,"classes":[{"index":0,"label":"Wizard"}],
		"metas":[{"value":0,"label":"Normal"}],"known":[row(10,1),row(11,2)],"family":[],"familyTitle":"",
		"memory":[row(20,3,0),row(21,-1,1,false),row(22,4,2,false),row(23,-1,3,false,2)]}

func arrange(book) -> void:
	for old in board.get_children():
		board.remove_child(old)
		old.queue_free()
	var positions:={10:Vector2(20,40),11:Vector2(20,115),20:Vector2(320,40),21:Vector2(320,115),
		22:Vector2(320,190),23:Vector2(320,265)}
	for id in positions:
		var button: Button=book.widgets[id]
		button.reparent(board,false)
		button.position=positions[id]
		button.size=Vector2(258,58)
	book.content.hide()

func count_kind(kind: String) -> int:
	return requests.filter(func(value): return value.kind==kind).size()

func has_spell(book,entry: int) -> bool:
	return book.carries_spell() and int(surface.gui_get_drag_data().get("entryId",-1))==entry

func run() -> void:
	var output:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
	if output.is_empty() or FileAccess.file_exists(output): quit(2); return
	surface=SubViewport.new()
	surface.size=Vector2i(1280,800)
	surface.gui_disable_input=false
	surface.handle_input_locally=true
	root.add_child(surface)
	surface.notify_mouse_entered()
	var book:=Book.new(); surface.add_child(book); book.setup(output+".layout.cfg")
	board=Control.new(); board.mouse_filter=Control.MOUSE_FILTER_IGNORE; surface.add_child(board)
	var frame:=FrameStub.new(); book.add_child(frame); book.native_skin=frame
	book.request.connect(func(message): requests.append(message.duplicate(true)))
	book.wanted=true
	var data:=view(31); var authority:=data.duplicate(true)
	book.present(data); arrange(book); await process_frame
	var known:=Vector2(55,65)
	var empty:=Vector2(360,140)
	var used:=Vector2(360,218)
	var world:=Vector2(1010,401)
	await click(known)
	check(book.selected_id==10 and not book.carries_spell(),"First click selects a known spell and keeps the cursor empty")
	await click(known)
	check(has_spell(book,10),"A second click picks up the selected spell after button release")
	await key(KEY_ESCAPE); await key(KEY_ESCAPE,false)
	check(not book.carries_spell() and book.visible and count_kind("book-prepare")==0 and count_kind("book-clear")==0,"Escape cancels the cursor and preserves the window and received spell state")
	await click(known); check(has_spell(book,10),"A repeat pickup starts a fresh cursor")
	book.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	check(not book.carries_spell() and count_kind("book-clear")==0,"Focus loss cancels an active pickup without issuing Clear")
	await click(known)
	await click(empty)
	check(not book.carries_spell() and count_kind("book-prepare")==1 and requests.back().destinationId==21,"Sticky drop onto a compatible empty memory cell dispatches exactly one prepare")
	await motion(known); await mouse(known,true)
	await motion(known+Vector2(4,0),Vector2(4,0),true)
	check(not book.carries_spell(),"A known leaf does not carry below five pixels of motion")
	await motion(known+Vector2(5,0),Vector2(1,0),true)
	check(has_spell(book,10),"A known leaf starts dragging at five pixels of motion")
	await motion(Vector2(361,290),Vector2(301,225),true); await mouse(Vector2(361,290),false)
	check(not book.carries_spell() and count_kind("book-prepare")==1,"An incompatible level drops no spell and sends no prepare")
	await click(known); await click(world)
	check(not book.carries_spell() and count_kind("book-clear")==0 and count_kind("book-activate")==0,"World drop of a known spell retires the carry without casting or clearing")
	await motion(used); await mouse(used,true)
	await motion(used+Vector2(4,0),Vector2(4,0),true)
	check(has_spell(book,22),"A used prepared cell retains its independent four-pixel pickup threshold")
	await motion(world,world-used,true); await mouse(world,false)
	check(not book.carries_spell() and count_kind("book-clear")==1 and requests.back().entryId==22,"Prepared spell released on the world proposes one clear of the received physical slot")
	await click(Vector2(360,65))
	check(not book.carries_spell() and count_kind("book-clear")==2 and requests.back().entryId==20,"A no-motion click on a filled memory cell clears that physical slot without leaving a carry")
	check(book.state==authority,"Gesture handling leaves all authoritative preparation records untouched")
	var shortcut_bar:=QuickbarOwner.new()
	surface.add_child(shortcut_bar)
	shortcut_bar.setup()
	shortcut_bar.request.connect(func(message): requests.append(message.duplicate(true)))
	shortcut_bar.receive({"kind":"quickbar-view","quickbarId":17,"rows":[{"label":"Empty","uses":null,"empty":true,"enabled":false}]})
	await process_frame
	var shortcut: Button=shortcut_bar.buttons[0]
	shortcut.reparent(board,false)
	shortcut.position=Vector2(880,510)
	shortcut.size=Vector2(50,58)
	shortcut_bar.hide()
	book.select_entry(10)
	await click(known); await click(Vector2(900,535))
	check(not book.carries_spell() and count_kind("quickbar-assign")==1 and requests.back()=={"kind":"quickbar-assign","viewId":31,"entryId":10,"index":0},"Sticky drop onto the real quickbar owner sends exactly its existing shortcut assignment")
	book.select_entry(10)
	await click(known)
	check(has_spell(book,10),"A live owner can begin a carry before a view replacement")
	book.present(view(32)); arrange(book); await process_frame
	check(not book.carries_spell(),"A replaced view retires the old carry")
	var result:={ "success":failures.is_empty(),"checks":checks,"failures":failures,
		"publicConnections":0,"headless":DisplayServer.get_name()=="headless",
		"scope":"Actual spellbook owner and Viewport mouse/key events with a fixture frame and authoritative slot records." }
	var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify(result,"  ")+"\n"); file.close()
	quit(0 if failures.is_empty() else 1)
