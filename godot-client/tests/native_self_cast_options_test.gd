extends "res://tests/native_menu_builder_test.gd"

const Session=preload("res://native_session_world.gd")
const InventoryPanel=preload("res://systems/server_inventory.gd")
const INV=preload("res://systems/native_inventory.gd")

var actor:Dictionary
var desktop
var requests:Array=[]
var primary:InventoryPanel
var alternate:InventoryPanel
var text_owner

func use(binding:Dictionary) -> Dictionary:
	desktop.cancel_target()
	requests.clear()
	desktop.activate(binding)
	return requests.back() if not requests.is_empty() else {}

func run() -> void:
	var report:=""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="):report=argument.substr(9)
	if report.is_empty() or FileAccess.file_exists(report):quit(2);return
	root.size=Vector2i(1280,800)
	var prefs:=Options.new(); root.add_child(prefs); prefs.setup(report+".cfg","")
	var stock:=StockOptions.new(); root.add_child(stock); stock.setup(prefs,"")
	var session:=Session.new(); session.render_settings=prefs
	var ui:=Gameplay.new(); root.add_child(ui); ui.set_process(false)
	desktop=Gameplay.Desktop.new(); ui.add_child(desktop); desktop.set_process(false); ui.desktop=desktop; desktop.owner_ui=ui
	desktop.rules.text=ui.text; text_owner=ui.text
	desktop.feat_rules.rules=desktop.rules; desktop.ability_rules.rules=desktop.rules
	desktop.spell_rules.rules=desktop.rules; desktop.spell_rules.abilities=desktop.ability_rules
	desktop.self_cast_confirmation_query=session.native_self_cast_confirmation
	desktop.target_prompt=Label.new(); desktop.add_child(desktop.target_prompt)
	# Use the actual primary/alternate inventory activation facts without
	# preparing assets for the rest of the character desktop.
	var windows=preload("res://systems/native_inventory_windows.gd").new()
	var main:=INV.new(); var second:=INV.new()
	primary=InventoryPanel.new(); alternate=InventoryPanel.new()
	main.ui=primary; second.ui=alternate; ui.inventory=main; windows.alternate=second; ui.inventory_windows=windows
	actor={"id":99,"objectType":5,"replicated":{"position":[2.0,3.0,4.0],"stats":{"classes":[]}},"playerState":{"feats":[0,28]}}
	desktop.objects={99:actor,101:{"id":101,"objectType":5},55:{"id":55,"objectType":6,"item":{"baseItem":0,"properties":[{"type":15,"subtype":0}]}}}
	desktop.actor_id=99; desktop.area_id=7; desktop.generation=3; desktop.radial_target=99
	desktop.request.connect(func(message):requests.append(message))
	var feats:Array=[]; feats.resize(29); feats.fill({})
	feats[0]={"FEAT":10,"ICON":"fixture","TargetSelf":1,"SpellId":0}
	feats[28]={"FEAT":20,"ICON":"fixture","TargetSelf":1,"SpellId":-1}
	text_owner.tables={
		"spells":{"orderedRows":[{"Name":1,"TargetType":1},{"Name":2,"TargetType":2}]},
		"baseitems":{"orderedRows":[{"QBBehaviour":0}]}, "feat":{"orderedRows":feats},
		"iprp_spells":{"orderedRows":[{"SpellIndex":0}]}
	}
	var spell:={"type":2,"intParam":0,"classIndex":0,"metamagic":4,"domainLevel":3}
	var innate:={"type":44,"intParam":0,"domainLevel":5}
	var feat:={"type":4,"intParam":0}
	var item:={"type":1,"intParam":255<<16,"itemId":55}
	var search:LineEdit=stock.controls.search
	var fields: Array=["confirm_self_cast_spells","confirm_self_cast_feats","confirm_self_cast_items"]
	var bindings: Array=[spell,feat,item]
	var kinds: Array=["native-cast","native-feat","native-item-ability"]
	var titles: Array=["Spells","Feats","Items"]
	for i in fields.size():
		var sent:=use(bindings[i])
		check(sent.get("kind")==kinds[i] and sent.get("targetId")==99,"Default Off automatically submits the eligible "+titles[i])
	check(use(spell).get("position")==[2.0,3.0,4.0],"Automatic spell target uses the controlled position")
	check(use(item).get("position")==[0.0,0.0,0.0],"Automatic item target uses the stock targeting origin")
	stock.open()
	await process_frame
	await process_frame
	for i in fields.size():
		var field:String=fields[i]
		await submit_option_search(search,"Confirm Self Cast "+titles[i])
		var toggle:CheckBox=stock.controls[field]
		check(toggle.is_visible_in_tree() and not toggle.button_pressed and toggle.get_parent().get_child(0).text=="Confirm Self Cast "+titles[i],"Native checkbox and default are exposed for "+titles[i])
		await click(toggle.get_global_rect().get_center())
		if i+1<fields.size():
			check(use(bindings[i+1]).get("kind")==kinds[i+1],titles[i]+" confirmation does not affect the next family")
		check(use(bindings[i]).is_empty() and not desktop.target.is_empty(),"Live preview enters targeting without sending "+titles[i])
		check(desktop.world_click({"id":99,"position":Vector3(7,8,-9)}) and requests.size()==1 and requests[0].kind==kinds[i] and requests[0].targetId==99 and desktop.target.is_empty(),"One explicit target supplies the only request for "+titles[i])
	check(use(innate).is_empty() and desktop.target.get("type")==44,"Innate shortcuts use the spell confirmation gate")
	desktop.cancel_target()
	check(desktop.target.is_empty() and requests.is_empty(),"Cancelling targeting never submits the awaiting innate spell")
	check(use({"type":4,"intParam":28}).get("kind")=="native-mode","Authored mode feats retain their direct action")
	requests.clear(); desktop.use_radial_feat(feat)
	check(requests.size()==1 and requests[0].kind=="native-feat","An explicit radial feat target remains directly selected")
	requests.clear(); desktop.item_menu_ability(item.merged({"spellId":0,"itemTarget":99}))
	check(requests.size()==1 and requests[0].kind=="native-item-ability","An explicit item target does not start a second targeter")
	check(not FileAccess.file_exists(prefs.preference_path),"Live previews leave preferences uncommitted")
	await click(stock.controls.cancel.get_global_rect().get_center())
	for i in fields.size():check(use(bindings[i]).get("kind")==kinds[i],"Cancel restores "+titles[i])

	text_owner.tables.spells.orderedRows[0].TargetType=9
	for mode in [0,1,2]:
		primary.wanted=mode==1; alternate.wanted=mode==2
		check(use(spell).has("kind")== (mode==0),"Mask 9 spell uses each inventory's active fact")
		check(use(item).has("kind")== (mode==0),"Mask 9 item uses each inventory's active fact")
	primary.wanted=true
	text_owner.tables.baseitems.orderedRows[0].QBBehaviour=2
	check(use(item).get("targetId")==99,"QBBehaviour 2 bypasses the inventory gate")
	text_owner.tables.baseitems.orderedRows[0].QBBehaviour=0
	primary.wanted=false; alternate.wanted=false
	text_owner.tables.spells.orderedRows[0].TargetType=5
	check(use(spell).get("targetId")==99 and use(item).is_empty(),"Mask 5 auto-selects only through the spell targeter")
	text_owner.tables.spells.orderedRows[0].SubRadSpell1=1
	check(use(spell).is_empty() and desktop.target_cursor(101).valid and not desktop.target_cursor(99).valid,"The first child selects the spell cursor while the original binding stays selected")
	text_owner.tables.spells.orderedRows[1].TargetType=1
	requests.clear();desktop.begin_target(spell)
	check(requests.size()==1 and requests[0].spellId==0,"Target setup uses child metadata without changing the ID it received")
	var variant:=item.merged({"intParam":0},true)
	check(use(variant).get("variant")==0,"Item uses the packed child slot and preserves it in the request")
	text_owner.tables.spells.orderedRows[0].erase("SubRadSpell1")
	text_owner.tables.spells.orderedRows[0].TargetType=1
	stock.open()
	for field in fields:
		await submit_option_search(search,field.replace("_","-"))
		await click(stock.controls[field].get_global_rect().get_center())
	await click(stock.controls.save.get_global_rect().get_center())
	var reloaded:=Options.new();root.add_child(reloaded);reloaded.setup(prefs.preference_path,"")
	session.render_settings=reloaded
	for i in fields.size():check(reloaded.requires_self_cast_confirmation(fields[i]) and use(bindings[i]).is_empty(),"Saved "+titles[i]+" survives constructing a new settings owner")
	session.render_settings=prefs
	stock.open()
	for field in fields:
		await submit_option_search(search,field.replace("_","-"))
		await click(stock.controls[field+"_reset"].get_global_rect().get_center())
	await click(stock.controls.save.get_global_rect().get_center())
	var saved:=ConfigFile.new();check(saved.load(prefs.preference_path)==OK,"The options transaction writes a readable profile")
	for i in fields.size():check(not saved.get_value("ui",fields[i].replace("_","-"),true) and use(bindings[i]).get("kind")==kinds[i],"Reset restores and saves the stock Off default for "+titles[i])
	desktop.cancel_target()
	reloaded.free(); session.free()
	ui.inventory_windows=null; windows.alternate=null; windows.free()
	ui.inventory=null; main.ui=null; second.ui=null; main.free(); second.free()
	primary.free(); alternate.free(); ui.close();ui.free();stock.free();prefs.free()
	var output:=FileAccess.open(report,FileAccess.WRITE)
	output.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"scope":"Actual Game Options pointer input, session-to-desktop binding, stock targeting metadata and emitted local requests. No connection or server gameplay authority."}))
	output.close();quit(0 if failures.is_empty() else 1)
