extends SceneTree
const Feedback=preload("res://systems/native_data/combat_feedback.gd")
const Text=preload("res://systems/native_data/talk_text.gd")
const Rules=preload("res://systems/native_data/game_ui_rules.gd")
const Queue=preload("res://systems/server_action_queue.gd")
const Gameplay=preload("res://systems/native_gameplay_ui.gd")
const Chat=preload("res://systems/server_chat.gd")
const Settings=preload("res://systems/native_render_settings.gd")
const StockOptions=preload("res://systems/native_stock_options.gd")
const DamageTotalsColor=preload("res://systems/native_data/damage_totals_color.gd")
var checks:=0
var failures: Array=[]
func check(value: bool,label: String) -> void:
	checks+=1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("run")
func click(control: Control) -> void:
	var point:=control.get_global_rect().get_center()
	var motion:=InputEventMouseMotion.new()
	motion.position=point;motion.global_position=point
	root.push_input(motion,true);await process_frame
	for pressed in [true,false]:
		var event:=InputEventMouseButton.new()
		event.position=point;event.global_position=point;event.button_index=MOUSE_BUTTON_LEFT
		event.button_mask=MOUSE_BUTTON_MASK_LEFT if pressed else 0;event.pressed=pressed
		root.push_input(event,true);await process_frame
func key(code: int, unicode: int=0, ctrl: bool=false) -> void:
	for pressed in [true,false]:
		var event:=InputEventKey.new()
		event.keycode=code;event.physical_keycode=code;event.unicode=unicode if pressed else 0;event.ctrl_pressed=ctrl;event.pressed=pressed
		root.push_input(event,true);await process_frame
func type_color(editor: LineEdit, value: String) -> void:
	await click(editor)
	await key(KEY_A,0,true)
	for index in value.length():
		var character:=value.unicode_at(index)
		await key(character,character)
func click_ui_row(menu: StockOptions, control: Control) -> void:
	var page: ScrollContainer=menu.controls.categories.get_tab_control(2)
	page.ensure_control_visible(control)
	await process_frame
	await click(control)
func compare_color_oracle(path: String) -> void:
	var evidence: Variant=JSON.parse_string(FileAccess.get_file_as_string(path))
	if not evidence is Dictionary or evidence.get("binarySha256")!="3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a":
		check(false,"Opaque RGB observations have the exact shipped image hash")
		return
	check(evidence.rows.size()>=18,"Pinned opaque RGB observations cover defaults, invalid inputs, accepted scan edges and zeros")
	for row in evidence.rows:
		var prefix:=DamageTotalsColor.prefix(row.input)
		var bytes:=PackedByteArray()
		for i in prefix.length(): bytes.append(prefix.unicode_at(i))
		check(DamageTotalsColor.validate(row.input)==row.validated,"Stock opaque validation for "+row.input)
		check(bytes.hex_encode()==row.prefix,"Stock opaque prefix bytes for "+row.input)
func live_options_checks(owner: Gameplay,path: String,damage: Dictionary,attack: Dictionary) -> void:
	var settings:=Settings.new();root.add_child(settings);settings.setup(path,path+".layout")
	var menu:=StockOptions.new();root.add_child(menu);menu.setup(settings,path+".layout")
	var applied: Array=[]
	settings.combat_feedback_changed.connect(func(value):
		owner.apply_combat_feedback_preferences(value)
		applied.append(value.duplicate()))
	owner.apply_combat_feedback_preferences(settings.combat_feedback_values())
	menu.open();menu.controls.categories.current_tab=2;await process_frame
	check(settings.floating_feedback_enabled and not settings.damage_totals_only and not menu.controls.damage_totals_only.is_visible_in_tree(),"Stock defaults enable combat floats, split damage, and keep the advanced control collapsed")
	await click_ui_row(menu,menu.controls.advanced_ui)
	check(menu.controls.damage_totals_only.is_visible_in_tree(),"The advanced UI disclosure reveals the totals control")
	owner.present(damage)
	var split_chat: String=owner.chat.rows.back().text
	check(owner.floating_rows.size()==2,"Actual gameplay receive presenter creates both split labels")
	var prior: Array=owner.floating_rows.duplicate()
	await click_ui_row(menu,menu.controls.damage_totals_only)
	owner.present(damage)
	var total: RichTextLabel=owner.floating_rows.back().label
	check(settings.damage_totals_only and owner.floating_rows.size()==3 and total.get_parsed_text()=="9" and owner.feedback.floating[0].rich.spans[0].color=="#9999ff","The actual stock toggle previews one correctly tinted total for the next hit")
	check(owner.chat.rows.back().text==split_chat and owner.floating_rows[0].label==prior[0].label and owner.floating_rows[1].label==prior[1].label,"Totals preserve combat chat and leave existing split floats alone")
	await click_ui_row(menu,menu.controls.floating_feedback)
	owner.present(damage)
	owner.present(attack)
	check(owner.floating_rows.size()==3 and owner.chat.rows[-2].text==split_chat,"Floaty Text Off suppresses later damage and attack floats while preserving earlier labels and chat")
	var saved:=ConfigFile.new()
	check(saved.load(path)==ERR_FILE_NOT_FOUND,"Previewing either option leaves the committed preference absent")
	await click(menu.controls.cancel)
	check(settings.floating_feedback_enabled and not settings.damage_totals_only and applied.size()==4,"Cancel restores both live flags and calls each reverted setting once")
	owner.present(damage)
	check(owner.floating_rows.size()==5,"New combat events return to split floats on Cancel")
	menu.open();menu.controls.categories.current_tab=2;await process_frame
	await click_ui_row(menu,menu.controls.damage_totals_only)
	await click(menu.controls.save)
	check(not menu.visible and applied.size()==5 and saved.load(path)==OK and saved.get_value("feedback","total_damage",false),"Save commits the existing feedback key without republishing the live change")
	var fresh:=Settings.new();root.add_child(fresh);fresh.setup(path,path+".layout")
	check(fresh.damage_totals_only and fresh.floating_feedback_enabled,"A fresh owner loads the committed total-only value")
	menu.open();menu.controls.categories.current_tab=2;await process_frame
	await click_ui_row(menu,menu.controls.damage_totals_only_reset)
	check(not settings.damage_totals_only and not menu.controls.damage_totals_only.button_pressed,"Reset previews the shipped split-damage default")
	await click(menu.controls.cancel)
	menu.open();menu.controls.categories.current_tab=2;await process_frame
	var color_edit: LineEdit=menu.controls.damage_totals_color
	var ui_page: ScrollContainer=menu.controls.categories.get_tab_control(2)
	ui_page.ensure_control_visible(color_edit);await process_frame
	check(color_edit.text=="#9999ff" and settings.damage_totals_color=="#9999ff","The advanced stock color entry starts at the shipped opaque RGB default")
	await type_color(color_edit,"#1284C8")
	check(color_edit.text=="#1284C8" and settings.damage_totals_color=="#9999ff","Typing the new color waits for Enter")
	await key(KEY_ENTER)
	var previous_label: RichTextLabel=owner.floating_rows.back().label
	owner.present(damage)
	check(settings.damage_totals_color=="#1284C8" and owner.feedback.floating[0].rich.spans[0].color=="#1284c8" and owner.chat.rows.back().text==split_chat,"Enter previews the new tint only on subsequent totals")
	check(is_instance_valid(previous_label) and not saved.has_section_key("feedback","total_damage_color"),"Preview leaves active labels and committed file unchanged")
	await type_color(color_edit,"#12zzff")
	check(color_edit.has_theme_color_override("font_color") and settings.damage_totals_color=="#1284C8","Invalid draft turns red while the previous tint stays active")
	await key(KEY_ENTER);owner.present(damage)
	check(settings.damage_totals_color.is_empty() and owner.feedback.floating[0].rich.text=="<c9","Submitting invalid text follows the stock empty-value and truncated-prefix path")
	await type_color(color_edit,"#00bc56")
	await key(KEY_ENTER);owner.present(damage)
	check(settings.damage_totals_color=="#00bc56" and owner.feedback.floating[0].rich.text=="<c9","A valid color with a zero first channel retains its value and follows the native truncated tag")
	await click(menu.controls.cancel)
	check(settings.damage_totals_color=="#9999ff","Cancel restores the last committed tint")
	menu.open();menu.controls.categories.current_tab=2;await process_frame
	await type_color(color_edit,"#1284C8");await key(KEY_ENTER)
	var edits_before_save:=applied.size()
	await click(menu.controls.save)
	saved.load(path)
	check(saved.get_value("feedback","total_damage_color","")=="#1284C8" and applied.size()==edits_before_save,"Save persists exact accepted spelling without repeating the live update")
	fresh.free()
	fresh=Settings.new();root.add_child(fresh);fresh.setup(path,path+".layout")
	check(fresh.damage_totals_color=="#1284C8","Fresh settings load the saved tint")
	menu.open();menu.controls.categories.current_tab=2;await process_frame
	ui_page.ensure_control_visible(menu.controls.damage_totals_color_reset);await process_frame
	await click(menu.controls.damage_totals_color_reset)
	check(color_edit.text=="#9999ff" and settings.damage_totals_color=="#9999ff","Reset restores the stock color for the current transaction")
	await click(menu.controls.cancel)
	check(settings.damage_totals_color=="#1284C8","Cancel after Reset restores the last committed color")
	menu.free();fresh.free();settings.free()
func receive_feedback(owner: Gameplay, event: Dictionary) -> void:
	owner.receive(event,owner.generation)
	owner._profile_process(0)

func native_feedback_options_checks(owner: Gameplay, path: String, tlk_path: String) -> void:
	check(owner.text.base.open_file(tlk_path), "Shipped English TLK opens")
	if owner.text.base.count==0: return
	for ref in [1502,8349]:
		owner.text.overrides.erase(ref)
	owner.text.objects={
		0x8000002a:{"objectType":5,"replicated":{"name":{"text":"Caster"}}},
		0x8000002b:{"objectType":5,"replicated":{"name":{"text":"Counterspeller"}}}
	}
	owner.update_floating()
	owner.controlled_id=0x8000002b
	owner.bindings_installed=true
	owner.hud_ready=true
	owner.tables_ready=true
	owner.speech_text_revision=owner.text.revision
	var settings:=Settings.new()
	root.add_child(settings)
	settings.setup(path,path+".layout")
	settings.combat_feedback_changed.connect(owner.apply_combat_feedback_preferences)
	owner.apply_combat_feedback_preferences(settings.combat_feedback_values())
	var menu:=StockOptions.new()
	root.add_child(menu)
	menu.setup(settings,path+".layout")
	menu.open()
	menu.controls.categories.current_tab=2
	await process_frame
	var event:={"kind":"counterspell-feedback","casterId":0x8000002a,"counterspellerId":0x8000002b,
		"spellRef":887,"counterspellRef":889,"identified":1}
	var chat_before: int=owner.chat.rows.size()
	var floats_before: int=owner.floating_rows.size()
	owner.receive(event,owner.generation-1)
	owner._profile_process(0)
	check(owner.chat.rows.size()==chat_before and owner.floating_rows.size()==floats_before,
		"A stale area counterspell reaches neither combat chat nor the floating labels")
	receive_feedback(owner,event)
	var row: Dictionary=owner.chat.rows.back()
	check(row.text=="Caster casts Protection from Elements : *spell countered by* : Counterspeller casting Protection from Good",
		"The queued message resolves both shipped spell references using TLK 10483")
	check(row.rich.spans[0].color=="#cc77ff" and row.rich.spans.any(func(span):return span.text=="Counterspeller" and span.color=="#99ffff"),
		"Counterspell chat uses native purple and only the second actor receives the self color")
	check(owner.floating_rows.size()==floats_before+2 and owner.floating_rows[-2].id==0x8000002b and owner.floating_rows[-1].id==0x8000002a,
		"Floating labels reach the counterspeller first and the caster second")
	check(owner.floating_rows[-2].label.get_parsed_text()=="*Countered Spell*" and owner.floating_rows[-1].label.get_parsed_text()=="*Spell Countered*" and owner.feedback.floating[0].rich.spans[0].color=="#ffffff",
		"The labels use shipped text and white")
	var feats: Array=[]
	feats.resize(869)
	feats[867]={"FEAT":"8654"}
	feats[868]={"FEAT":"8656"}
	owner.text.tables["feat"]={"orderedRows":feats}
	owner.text.objects[0x8000002b].nativeLifetime=12
	var whirlwind:={"kind":"whirlwind-feedback","sourceId":0x8000002b,"sourceLifetime":12,"improved":false}
	var chat_count: int=owner.chat.rows.size()
	receive_feedback(owner,whirlwind)
	check(owner.chat.rows.size()==chat_count and owner.floating_rows.size()==floats_before+3 and owner.floating_rows[-1].label.get_parsed_text()=="Whirlwind Attack",
		"Whirlwind resolves the normal shipped feat caption without appending combat chat")
	var previous_label: RichTextLabel=owner.floating_rows[-1].label
	await click_ui_row(menu,menu.controls.floating_feedback)
	receive_feedback(owner,event)
	check(owner.chat.rows.back().text==row.text and owner.floating_rows.size()==floats_before+3 and is_instance_valid(previous_label),
		"Off previews without suppressing counterspell chat or clearing active labels")
	chat_count=owner.chat.rows.size()
	whirlwind.improved=true
	receive_feedback(owner,whirlwind)
	check(owner.floating_rows.size()==floats_before+3 and owner.chat.rows.size()==chat_count and is_instance_valid(previous_label),
		"Off suppresses the next Whirlwind caption and leaves its active predecessor alone")
	var cues: Array[String]=[]
	owner.gui_sound_requested.connect(func(cue): cues.append(cue))
	var skill:={"kind":"skill-feedback","sourceId":0x8000002a,"skillRef":278,"roll":19,
		"modifier":-3,"dc":25,"take20":0,"outcome":0}
	receive_feedback(owner,skill)
	check(owner.chat.rows.back().text=="Caster : Open Lock : *failure* : (19 - 3 = 16 vs. DC: 25)" and owner.chat.rows.back().rich.spans[-1].color=="#0166ff",
		"Skill check chat retains its signed calculation, shipped English template and blue tint")
	check(owner.feedback.floating.is_empty() and cues==["gui_picklockfail"],
		"Floaty Text Off preserves the Open Lock failure sound")
	await click(menu.controls.cancel)
	receive_feedback(owner,whirlwind)
	check(owner.floating_rows[-1].label.get_parsed_text()=="Improved Whirlwind Attack" and owner.feedback.floating[0].rich.spans[0].color=="#ffffff",
		"Cancel restores the improved feat caption with the stock white tint")
	whirlwind.sourceLifetime=11
	receive_feedback(owner,whirlwind)
	check(owner.feedback.floating.is_empty(),"A replaced actor lifetime cannot acquire a deferred Whirlwind caption")
	skill.take20=1
	skill.outcome=1
	receive_feedback(owner,skill)
	check(owner.chat.rows.back().text=="Take 20 : Caster : Open Lock : *success* : (19 - 3 = 16 vs. DC: 25)" and cues.back()=="gui_picklockopen",
		"Take 20 uses the stock prefix and preserves the success sound")
	check(owner.floating_rows[-1].id==0x8000002a and owner.floating_rows[-1].label.get_parsed_text()=="Open Lock: *success*" and owner.feedback.floating[0].rich.spans[0].color=="#ffffff",
		"Cancel restores the stock white skill label for the next check")
	skill.outcome=5
	receive_feedback(owner,skill)
	check(owner.chat.rows.back().text=="Caster : Open Lock : *Success will never be possible*" and cues.size()==2,
		"Outcome 5 omits the arithmetic, Take 20 prefix and sound")
	for rule in [[285,4,"gui_traparm"],[271,1,"gui_trapdisarm"],[1473,4,"gui_trapdisarm"]]:
		skill.skillRef=rule[0]
		skill.outcome=rule[1]
		var cue_count:=cues.size()
		receive_feedback(owner,skill)
		check(cues.size()==cue_count+1 and cues.back()==rule[2],"Stock trap cue dispatch for reference "+str(rule[0]))
	event.identified=0
	owner.text.objects.erase(0x8000002a)
	receive_feedback(owner,event)
	check(owner.chat.rows.back().text=="Someone casts unknown spell : *spell countered by* : Counterspeller casting unknown spell",
		"The original unidentified and missing-name fallbacks replace only the unavailable information")
	check(settings.floating_feedback_enabled and owner.floating_rows[-1].id==0x8000002b and owner.feedback.floating.size()==1,
		"Cancel restores feedback and a missing caster leaves the counterspeller's label")
	owner.text.objects[0x8000002a]={"objectType":9,"replicated":{"name":{"text":"Not a creature"}}}
	receive_feedback(owner,event)
	check(owner.feedback.floating.size()==1 and owner.feedback.floating[0].objectId==0x8000002b,
		"A noncreature does not receive its own floating label")
	menu.open()
	menu.controls.categories.current_tab=2
	await process_frame
	await click_ui_row(menu,menu.controls.floating_feedback)
	await click(menu.controls.save)
	var fresh:=Settings.new()
	root.add_child(fresh)
	fresh.setup(path,path+".layout")
	check(not fresh.floating_feedback_enabled, "A fresh preference owner loads the saved Off value")
	menu.open()
	menu.controls.categories.current_tab=2
	await process_frame
	await click_ui_row(menu,menu.controls.floating_feedback_reset)
	check(settings.floating_feedback_enabled, "Reset previews the enabled stock default")
	await click(menu.controls.cancel)
	check(not settings.floating_feedback_enabled, "Cancel restores the saved Off value after Reset")
	menu.free()
	fresh.free()
	settings.free()

func run() -> void:
	var output:=""
	var color_oracle:=""
	var combat_tlk:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="): output=arg.substr(9)
		if arg.begins_with("--color-oracle="): color_oracle=arg.trim_prefix("--color-oracle=")
		if arg.begins_with("--combat-tlk="): combat_tlk=arg.trim_prefix("--combat-tlk=")
	if output.is_empty() or FileAccess.file_exists(output): quit(2); return
	if not color_oracle.is_empty(): compare_color_oracle(color_oracle)
	var text:=Text.new(); var feedback:=Feedback.new(); feedback.text=text; feedback.controlled=42
	text.objects={42:{"objectType":5,"replicated":{"name":{"text":"Caster"}}},43:{"objectType":5,"replicated":{"name":{"text":"Target"}}}}
	text.custom_tokens={0:"persisted server token",99:"unrelated"}
	text.tables={"spells":{"orderedRows":[{"Name":"9000","AltMessage":"0","IconResRef":"spell_icon"},{"Name":"9001","AltMessage":"9002"}]},"baseitems":{"orderedRows":[{"Name":"9003"}]},"actions":{"orderedRows":[{"STRING_REF":"9010","ICONRESREF":"ir_test"}]},"damagetypes":{"orderedRows":[{"DamageTypeGroup":"0"},{"DamageTypeGroup":"1"},{"DamageTypeGroup":"0"}]},"damagetypegroups":{"orderedRows":[{"ColorR":"255","ColorG":"1","ColorB":"1","FeedbackStrref":"9011"},{"ColorR":"1","ColorG":"255","ColorB":"1","FeedbackStrref":"9012"}]}}
	text.overrides={9000:"Light",9001:"Alternate",9002:"<CUSTOM0> transforms",9003:"Potion",8127:"casts",1501:"uses",63264:"activates",1502:"an unknown spell",63265:"an unidentified <CUSTOM0>",10482:"<CUSTOM0> <CUSTOM1> <CUSTOM2>",53174:"<CUSTOM0> initiative <CUSTOM1> (<CUSTOM2> <CUSTOM3> <CUSTOM4> = <CUSTOM5>)",511:"hit",10470:"<CUSTOM0> attacks <CUSTOM1>: <CUSTOM2> (<CUSTOM3> <CUSTOM4> <CUSTOM5> = <CUSTOM6>)",10466:"<CUSTOM0> damages <CUSTOM1>: <CUSTOM2>",9010:"Authored action",9011:"<CUSTOM0> physical",9012:"<CUSTOM0> fire",8289:"Server report <CUSTOM0>",8349:"Unknown"}
	var spell:={"kind":"spell-feedback","sourceId":42,"spellId":0,"casting":1,"identified":1,"hasItem":0,"itemName":{}}
	var rows:=feedback.format(spell)
	check(rows.size()==1 and rows[0].text=="Caster casts Light","Casting uses original TLK template and server spell ID")
	check(rows[0].rich.spans.any(func(span):return span.color=="#99ffff"),"Self name retains the original feedback color")
	check(text.custom_tokens[0]=="persisted server token" and text.custom_tokens[99]=="unrelated","Per-message template tokens preserve server custom tokens")
	spell.identified=0; rows=feedback.format(spell); check(rows[0].text=="Caster casts an unknown spell","Unidentified spell feedback does not disclose its name")
	spell.hasItem=1; spell.baseItem=0; rows=feedback.format(spell); check(rows[0].text=="Caster activates an unidentified Potion","Unidentified consumed item uses the packet base type")
	spell.identified=1; spell.itemName={"text":"Named potion"}; rows=feedback.format(spell); check(rows[0].text=="Caster activates Named potion","Consumed item override is read from the server packet")
	spell.spellId=1; rows=feedback.format(spell); check(rows[0].text=="Caster transforms","Alternate spell template receives the source name")
	spell.spellId=999; check(feedback.format(spell).is_empty(),"Missing spell rows do not fabricate feedback")
	rows=feedback.format({"kind":"initiative-feedback","sourceId":42,"roll":12,"modifier":-2}); check(rows[0].text=="Caster initiative 10 (12 - 2 = 10)","Initiative displays the server roll and signed modifier")
	var attack: Dictionary=JSON.parse_string(JSON.stringify({"kind":"attack-feedback","sourceId":42,"targetId":43,"minor":5,"modifier":3,"roll":12,"result":1,"combatMode":0,"offhand":0,"sneakAttack":0,"deathAttack":0,"specialMinus534":0,"coupDeGrace":0,"threatened":0,"debug":null}))
	rows=feedback.format(attack); check(rows[0].text=="Caster attacks Target: hit (12 + 3 = 15)","Attack displays the received result and original TLK tokens")
	text.overrides[61953]="Confirmation <CUSTOM0>"; text.overrides[62337]="Concealment <CUSTOM0>%"; text.overrides[10470]+=" <CUSTOM7>"
	attack.threatened=1; attack.confirmation=14.0; attack.result=8; attack.concealmentChance=50.0
	var before:=attack.duplicate(true); rows=feedback.format(attack)
	check(rows[0].text=="Caster attacks Target: Concealment 50% (12 + 3 = 15) Confirmation 14 + 3 = 17" and attack==before,"JSON-float roll, concealment and confirmation tokens are whole numbers without changing combat data")
	var damage:={"kind":"damage-feedback","sourceId":42,"targetId":43,"damage":[3,4,2],"debug":null}
	rows=feedback.format(damage)
	check(rows[0].text=="Caster damages Target: 9 (5 physical 4 fire)","Damage groups and total follow original active tables")
	check(feedback.floating.size()==2 and feedback.floating[0].rich.text=="5" and feedback.floating[1].objectId==43,"Grouped damage floats on the server target")
	rows=feedback.format({"kind":"combat-feedback","type":94,"data":{"objects":{"0":42},"strings":{"0":{"text":"Assign a slot"}},"integers":{"0":0}}})
	check(rows.is_empty() and feedback.floating.size()==1 and feedback.floating[0].rich.text=="Assign a slot","Script prompts appear overhead without forced chat history")
	rows=feedback.format({"kind":"combat-feedback","type":94,"data":{"objects":{"0":42},"strings":{"0":{"text":"Visible history"}},"integers":{"0":1}}})
	check(rows[0].text=="Visible history","Script history flag adds the same prompt to chat")
	rows=feedback.format({"kind":"combat-feedback","type":1,"data":{"integers":{"0":17}}}); check(rows[0].text=="Server report 17","Original general feedback descriptor copies numeric tokens")
	var rules:=Rules.new(); rules.text=text; var queue:=rules.queued_actions([{"type":0,"group":7,"widgetSerial":12,"target":43}])
	check(queue.size()==1 and queue[0].label=="Authored action" and queue[0].icon=="ir_test" and queue[0].group==7,"Action description preserves wire IDs and uses original action art/name")
	check(rules.queued_actions([{"type":19,"spell":999,"group":1,"widgetSerial":13}]).is_empty(),"Special spell queue rows with missing metadata remain hidden")
	attack.result=3; text.overrides[5224]="critical";text.overrides[67510]="Critical Hit"
	feedback.format(attack)
	check(feedback.floating.size()==1,"A critical hit produces a float without the option gate")
	root.size=Vector2i(1024,800)
	var owner:=Gameplay.new();root.add_child(owner);owner.set_process(false);owner.set_process_unhandled_key_input(false)
	owner.text=text;owner.feedback=feedback;owner.controlled_id=42
	owner.controls=Control.new();owner.add_child(owner.controls)
	owner.chat=Chat.new();owner.controls.add_child(owner.chat);owner.chat.setup()
	await live_options_checks(owner,output+".preferences.cfg",damage,attack)
	if not combat_tlk.is_empty():
		await native_feedback_options_checks(owner,output+".combat.cfg",combat_tlk)
	owner.close();owner.free()
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"scope":"Authored native presentation contracts. Real server actions are verified separately.","publicConnections":0}
	text.close(); var file:=FileAccess.open(output,FileAccess.WRITE); file.store_string(JSON.stringify(result,"  ")+"\n"); file.close(); quit(0 if failures.is_empty() else 1)
