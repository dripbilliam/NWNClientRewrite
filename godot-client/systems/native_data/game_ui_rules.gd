extends RefCounted
# UTIL_EDITPOPUP limits typed input without truncating an existing seed.
static func popup_key_blocked(key: int, length: int, maximum: int) -> bool:
	return maximum>0 and length>=maximum and key not in [KEY_LEFT,KEY_RIGHT,KEY_DELETE,KEY_BACKSPACE,KEY_ENTER,KEY_KP_ENTER,KEY_ESCAPE]

func effect_icons(state: Dictionary) -> Array:
	var entries: Dictionary=state.get("effectIcons",{}); var serials: Dictionary=state.get("effectIconSerials",{}); var result: Array=[]
	for key in entries:
		var id:=number(key,-1)
		if id<0 or id>65535: continue
		var resource:=icon("effecticons",id)
		# Original895340 does not create a button for an empty icon string.
		if resource.is_empty() or resource=="****": continue
		var label: String=text.raw({"strRef":number(cell(row("effecticons",id),"StrRef"),4294967295)})
		result.append({"id":id,"state":flag(entries[key]),"resource":resource.to_lower(),"label":label,"serial":int(serials.get(str(id),serials.get(id,-1)))})
	# Each received addition is inserted at the original linked-list head.
	# Old sealed captures without serial metadata retain a deterministic order.
	result.sort_custom(func(a,b):return int(a.serial)>int(b.serial) if int(a.serial)!=int(b.serial) else int(a.id)>int(b.id))
	return result
static func action_icon(data: Dictionary) -> String:
	var name:=str(cell(data,"ICONRESREF","")).to_lower()
	return "" if name=="****" else name
func queued_actions(entries: Array) -> Array:
	var result: Array=[]
	for source in entries:
		var id:=int(source.type); var special:=flag(source.get("special",false)); var data:=row("actions",id)
		var resource:=action_icon(data); var spell:=int(source.get("spell",-1))
		if not special and id in [4,19]:
			var spell_data:=row("spells",spell)
			if id==19 and spell_data.is_empty(): continue
			var feat:=number(cell(spell_data,"FeatID"),0)&65535
			resource=icon("feat",feat) if id==4 and feat!=0 else icon("spells",spell)
		elif resource.is_empty() and not special: resource="ir_use"
		var entry: Dictionary=source.duplicate(true); entry.icon=resource.to_lower(); entry.label=text.raw({"strRef":number(cell(data,"STRING_REF"),-1)})
		if str(entry.label).is_empty(): entry.label=str(cell(data,"LABEL","Action"))
		result.append(entry)
	return result
# Presentation projections from received server fields and original native 2DAs.
# Never predicts a combat outcome, grants a feat or changes a spell's uses.
var text
var party_indicators=preload("res://systems/native_data/party_indicators.gd").new()
var record_errors: Array=[]
const INVALID:=2130706432
const ABILITIES=["Strength","Dexterity","Constitution","Intelligence","Wisdom","Charisma"]
const RecordValues=preload("res://systems/native_data/character_record_values.gd")
const SkillAdmission=preload("res://systems/native_data/skill_admission.gd")
const Numbers=preload("res://systems/native_data/game_numbers.gd")
const RecordEntries=preload("res://systems/native_data/character_record_entries.gd")
const PartyHealth=preload("res://systems/native_data/party_health.gd")
const ClassMetadata=preload("res://systems/native_data/creation_class_metadata.gd")
const SpellbookKnownOrder=preload("res://systems/native_data/spellbook_known_order.gd")
const HUD_ACTIONS=[["map","Map","pb_but_map","m"],["inventory","Inventory","pb_but_inv","i"],["journal","Journal","pb_but_jour","j"],["character","Character Sheet","pb_but_char","c"],["rest","Rest","pb_but_rest","r"],["spells","Spellbook","pb_but_spell","b"],["options","Options","pb_but_opts","o"],["pvp","Player versus Player","pb_but_pvp",null]]
static func number(value: Variant,fallback: int=-1) -> int:
	if value is int or value is float: return int(value)
	var source:=str(value)
	if source.is_valid_int(): return int(source)
	if source.begins_with("0x") and source.is_valid_hex_number(true): return source.hex_to_int()
	return fallback
static func flag(value: Variant) -> bool:
	return value if value is bool else number(value,0)!=0
static func cell(row: Dictionary,column: String,fallback: Variant=null) -> Variant:
	if row.has(column): return row[column]
	var lower:=column.to_lower()
	for key in row:
		if str(key).to_lower()==lower: return row[key]
	return fallback
func row(table: String,id: int) -> Dictionary:
	var rows: Array=text.tables.get(table,{}).get("orderedRows",[])
	return rows[id] if id>=0 and id<rows.size() else {}
func skill_admission(actor: Dictionary,id: Variant) -> Dictionary:
	var count:Dictionary=SkillAdmission.active_count(text.tables.get("skills") if text!=null else null)
	if not count.available:return SkillAdmission.unknown("active_skills_unavailable")
	if actor.get("objectType")!=5 or actor.get("replicationRemoved",false):return SkillAdmission.unknown("creature_unavailable")
	# Only31/22's received current-actor clear is bound; DM update remains separate.
	var view:Variant=actor.get("clientSkillAdmission")
	var result:Dictionary=SkillAdmission.query(view,id,count.count,SkillAdmission.override_value(view))
	result.rules={"source":count.source,"count":count.count,"physicalRows":count.physicalRows,"revision":int(text.revision)}
	return result
func title(table: String,id: int,column: String="Name") -> String:
	var data:=row(table,id); var value: Variant=cell(data,column)
	if value==null and table=="spells" and text is Object and text.has_method("stock_spell_cell"):
		var scoped: Variant=text.stock_spell_cell(id,column)
		if scoped is Dictionary and scoped.get("found",false):value=scoped.text
	var result: String=text.raw({"strRef":number(value,4294967295)}) if value!=null else ""
	return result if not result.is_empty() else str(cell(data,"Label",table+" "+str(id)))
func _description_source(table: String,id: int) -> Dictionary:
	return {"strRef":number(cell(row(table,id),"SpellDesc" if table=="spells" else "Description"),4294967295)}
func description(table: String,id: int) -> Dictionary:
	return text.rich(_description_source(table,id),-1)
func record_description(table: String,id: int,engine_text: bool) -> Variant:
	if not engine_text: return description(table,id)
	var value: String=text.resolve(_description_source(table,id),-1)
	var encoded:=preload("res://systems/native_data/native_text_encoding.gd").encode(value,0,true,true)
	if not encoded.ready:
		push_error(encoded.reason)
		return null
	return encoded.bytes
func icon(table: String,id: int) -> String: return str(cell(row(table,id),"IconResRef" if table=="spells" else "Icon",""))
func portrait(object: Dictionary,size: int=4) -> String:
	var state: Dictionary=object.get("replicated",{})
	var resource:=str(state.get("portraitRef",""))
	if resource.is_empty() or resource=="****":
		var id:=number(state.get("portrait"),-1)
		var base:=str(cell(row("portraits",id),"BaseResRef",""))
		resource="po_"+base if base!="****" and not base.is_empty() else ""
	if resource.is_empty() or resource=="****": return ""
	return resource+["","t","s","m","l","h"][clampi(size,0,5)]
func presentation_object(objects: Dictionary,id: int,players: Array=[]) -> Dictionary:
	var object: Dictionary=objects.get(id,{}).duplicate(); var state: Dictionary=object.get("replicated",{}).duplicate()
	for entry in players:
		var player: Dictionary=entry[1] if entry is Array else entry; var character: Dictionary=player.get("character",{})
		if int(player.get("objectId",-1))!=id and int(character.get("id",-1))!=id: continue
		for field in ["portrait","portraitRef"]:
			if not state.has(field) and character.has(field): state[field]=character[field]
		if not state.has("name"): state.name={"firstName":character.get("firstName",{}),"lastName":character.get("lastName",{})}
	object.replicated=state
	return object
func party(objects: Dictionary,controlled: int,members: Array,players: Array=[]) -> Array:
	var ids: Array=[controlled]; var result: Array=[]
	for member in members:
		var id:=number(member.get("id") if member is Dictionary else member)
		if id>=0 and not ids.has(id): ids.append(id)
	party_indicators.observe(controlled,ids,objects)
	for id in ids:
		var object:=presentation_object(objects,int(id),players); var state: Dictionary=object.replicated
		var hp: Dictionary=state.get("hitPoints",{})
		var health: Variant=null
		if hp.has("current") and hp.has("maximum"): health={"current":int(hp.current)+int(hp.get("fieldE8",0)),"maximum":int(hp.maximum),"clip":PartyHealth.from_party(state.get("party",{}))}
		if health is Dictionary and id==controlled and object.get("playerState",{}).has("effectIcons"): health.clip=PartyHealth.from_player_icons(object.playerState.effectIcons)
		result.append({"entryId":result.size(),"id":id,"self":id==controlled,"available":int(object.get("objectType",0))==5 and not object.get("replicationRemoved",false),"label":text.name(state.get("name"),int(id)),"portraitKey":portrait(object,3 if id==controlled else 2),"health":health,"canLevelUp":object.get("playerState",{}).get("combat",{}).get("canLevelUp",false),"indicators":party_indicators.for_member(id)})
	return result
func feats(actor: Dictionary) -> Array:
	return collect_feats(actor)
static func feat_sources(actor: Dictionary) -> Array:
	var player: Dictionary=actor.get("playerState",{}); var stats: Dictionary=actor.get("inventoryStats",{})
	return [player.get("feats",[]),player.get("bonusFeats",[]),stats.get("feats",[]),stats.get("fields118",[]),stats.get("fields128",[])]
static func collect_feats(actor: Dictionary) -> Array:
	var result: Array=[]
	for source in feat_sources(actor):
		for entry in source:
			var id:=number(entry.get("id") if entry is Dictionary else entry)
			if id>=0 and not result.has(id): result.append(id)
	return result
func feat_uses(actor: Dictionary,id: int) -> Variant:
	var uses: Dictionary=actor.get("playerState",{}).get("featUses",{})
	if not feats(actor).has(id): return 0
	return uses.get(str(id),uses.get(id,100 if number(cell(row("feat",id),"UsesPerDay"),0)==0 else 0))
func record(actor: Dictionary,identity: String,hands: Dictionary={},engine_text:=false) -> Dictionary:
	var replicated: Dictionary=actor.get("replicated",{}); var stats: Dictionary=replicated.get("stats",{}); var inv: Dictionary=actor.get("inventoryStats",{}); var player: Dictionary=actor.get("playerState",{}); var combat: Dictionary=inv.get("combatInformation",{})
	var base_values: Array=inv.get("fields76",[])
	var abilities:=RecordValues.abilities(inv.get("fields70",player.get("abilities",{}).get("current",[])),inv.get("fields7d",[]),int(base_values[6]) if base_values.size()>6 else 0,text.tables)
	for ability in abilities: ability.label=text.raw({"strRef":ability.labelRef})
	var classes: Array=[]; var level:=0
	for cls in stats.get("classes",[]): classes.append(title("classes",int(cls.id))+" ("+Numbers.text(cls.level)+")"); level+=int(cls.level)
	var alignment:=""; var law:=number(stats.get("fieldDE6")); var good:=number(stats.get("fieldDE4"))
	if law>=0 and good>=0: alignment=text.raw({"strRef":112+(2 if law<31 else 0 if law>69 else 1)*3+(2 if good<31 else 0 if good>69 else 1)})
	var race:=str(stats.get("fieldD28",""))
	if race.is_empty() and stats.has("racialType"): race=title("racialtypes",number(stats.racialType))
	var hp: Dictionary=replicated.get("hitPoints",{}); var details:=record_combat(actor,inv,combat,hands,engine_text)
	var bab: Variant=null
	if inv.has("field9b"):
		bab=RecordValues.signed8(int(inv.field9b))
		if bab==-1: bab=text.raw({"strRef":0x146ee})
	for pair in [[317,inv.get("field98")],[318,inv.get("field9a")],[319,inv.get("field99")],[40424,bab],[58349,combat.get("field5")],[58350,Numbers.text(combat.field6)+"%" if combat.has("field6") else null],[58351,("0" if int(combat.field7)==0 else "-"+Numbers.text(combat.field7)) if combat.has("field7") else null],[58348,alignment]]:
		details.append({"label":text.raw({"strRef":pair[0]}),"value":pair[1]})
	return {"identity":identity,"name":text.name(null,int(actor.id)),"labels":{"experience":text.raw({"strRef":314}),"nextLevel":text.raw({"strRef":315})},"race":race,"alignment":alignment,"classes":classes,"abilities":abilities,"armorClass":player.get("combat",{}).get("armorClass"),"currentHP":int(hp.current)+int(hp.get("fieldE8",0)) if hp.has("current") else null,"maximumHP":hp.get("maximum"),"experience":inv.get("field94"),"nextExperience":cell(row("exptable",level),"XP"),"details":details}

# CCharPageChar1409b6380 reads the creature's equipment slots and the
# received combat buffer. An empty hand and an undisclosed item are distinct.
func record_combat(actor: Dictionary,inv: Dictionary,combat: Dictionary,hands: Dictionary,engine_text:=false) -> Array:
	if not combat.has("field0"): return []
	var main: Variant=hands.get(16)
	var off: Variant=hands.get(32)
	var off_active:=flag(combat.get("field18",false))
	if off_active and off is Dictionary and off.is_empty() and main is Dictionary and number(cell(row("baseitems",number(main.get("baseItem"))),"WeaponWield"))==8:
		off=main
	var rows: Array=[]
	var main_armed: Variant=null if main==null else not main.is_empty()
	for is_off in [false,true]:
		var weapon: Variant=off if is_off else main
		var name: Variant=null
		if is_off and not off_active:
			name=text.raw({"strRef":58329})
		elif weapon is Dictionary:
			name=text.raw({"strRef":58329 if is_off else 58291}) if weapon.is_empty() else text.raw(weapon.get("name"))
		rows.append({"label":text.raw({"strRef":58328 if is_off else 58290}),"value":name})
		if is_off and not off_active: break
		var count:=number(combat.get("field0"),0)
		if is_off: count=2 if feats(actor).has(20) else 1
		rows.append({"label":text.raw({"strRef":58292}),"value":record_attacks(inv,combat,count,is_off,main_armed)})
		rows.append({"label":text.raw({"strRef":58313}),"value":record_damage(combat,weapon,is_off)})
		for node in combat.get("group1",[]):
			if not record_combat_node(node,is_off,main_armed): continue
			var detail:=record_extra_damage(node,engine_text)
			if not detail.is_empty(): rows.append(detail)
	return rows

func record_combat_node(node: Dictionary,offhand: bool,main_armed: Variant) -> bool:
	var mode:=number(node.get("field2"))
	return mode in [1,2,6,7] and mode!=(1 if offhand else 2) and (mode!=7 or main_armed==false)

func record_attacks(inv: Dictionary,combat: Dictionary,count: int,offhand: bool,main_armed: Variant) -> Variant:
	if not inv.has("field9b"): return null
	var bab:=RecordValues.signed8(number(inv.get("field9b")))
	if bab==-1: return text.raw({"strRef":0x146ee})
	var modifier: String="field3" if offhand else "field1"
	if not combat.has(modifier): return null
	var first:=bab+RecordValues.signed8(int(combat[modifier]))
	for node in combat.get("group0",[]):
		if number(node.get("field5"),28)!=28 or flag(node.get("field3",0)) or flag(node.get("field4",0)): continue
		if number(node.get("field2"))==7 and main_armed==null: return null
		if record_combat_node(node,offhand,main_armed):
			first+=RecordValues.signed8(number(node.get("field0"),0))
	var monk:=flag(inv.get("fielda0",false))
	var step:=RecordValues.cfg(text.tables,"MULTIPLE_ATTACKS_BAB_PENALTY_MULTIPLIER_MONK" if monk else "MULTIPLE_ATTACKS_BAB_PENALTY_MULTIPLIER",3 if monk else 5)
	var attacks:=PackedStringArray()
	for index in count: attacks.append(record_signed(first-index*step))
	return "/".join(attacks)

func record_damage(combat: Dictionary,weapon: Variant,offhand: bool) -> Variant:
	if weapon==null: return null
	var base:=row("baseitems",number(weapon.get("baseItem")))
	var unarmed: bool=weapon.is_empty()
	var dice:=number(combat.get("field8") if unarmed else cell(base,"NumDice"))
	var sides:=number(combat.get("field9") if unarmed else cell(base,"DieToRoll"))
	var threat:=number(combat.get("field1c" if offhand else "field13"))
	var critical:=number(combat.get("field1d" if offhand else "field14"))
	var modifier: String="field4" if offhand else "field2"
	if dice<0 or sides<0 or threat<0 or critical<0 or not combat.has(modifier): return null
	var bonus:=RecordValues.signed8(int(combat[modifier]))
	var damage: String="%d-%d" % [dice,dice*sides]
	if bonus!=0: damage+=" %s %d" % ["-" if bonus<0 else "+",absi(bonus)]
	var range_text: String="20" if threat<=1 else "%d-20" % (21-threat)
	return "%s (%s %s / x%d)" % [damage,text.raw({"strRef":58312}).strip_edges(),range_text,critical]

func record_extra_damage(node: Dictionary,engine_text:=false) -> Dictionary:
	var amount:=RecordValues.signed8(number(node.get("field0"),0))
	var damage_kind:=row("damagetypes",number(node.get("field1")))
	var amount_text: String=record_signed(amount) if amount<6 else text.raw({"strRef":number(cell(row("iprp_damagecost",amount),"GameString"))})
	var damage_text: String=text.raw({"strRef":number(cell(damage_kind,"CharsheetStrref"))})
	if amount_text.is_empty() or damage_text.is_empty(): return {}
	if not amount_text.begins_with("-") and not amount_text.contains("+") and amount!=0: amount_text="+"+amount_text
	var group:=row("damagetypegroups",number(cell(damage_kind,"DamageTypeGroup")))
	var rgb:=Vector3i(number(cell(group,"ColorR")),number(cell(group,"ColorG")),number(cell(group,"ColorB")))
	var qualifiers:=PackedStringArray()
	var moral:=number(node.get("field3"),0)
	var ethical:=number(node.get("field4"),0)
	var race:=number(node.get("field5"),28)
	if moral!=0: qualifiers.append(text.raw({"strRef":268 if moral==2 else 267 if moral==3 else 116 if ethical==1 else 264}))
	if ethical!=0: qualifiers.append(text.raw({"strRef":265 if ethical==4 else 266 if ethical==5 else 264}))
	if race!=28: qualifiers.append(text.raw({"strRef":number(cell(row("racialtypes",race),"NamePlural"))}))
	var suffix: String=" "+text.raw({"strRef":7603})+" "+" ".join(qualifiers) if not qualifiers.is_empty() else ""
	var colored:=rgb.x>=0 and rgb.y>=0 and rgb.z>=0
	if colored: rgb=rgb.clampi(1,255)
	if engine_text:
		if colored: damage_text="<c"+String.chr(rgb.x)+String.chr(rgb.y)+String.chr(rgb.z)+">"+damage_text+"</c>"
		return {"value":amount_text+" "+damage_text+suffix}
	var span: Dictionary={"text":damage_text}
	if colored: span.color="#"+Color8(rgb.x,rgb.y,rgb.z).to_html(false)
	return {"parts":[{"text":amount_text+" "},span,{"text":suffix}]}

static func record_detail_label(label: String) -> String:
	return label.strip_edges().trim_suffix(":")+": " if not label.is_empty() else ""

# Supply the active game code page and raw, nonzero RGB bytes directly to
# the engine text object. CX processes the commands during layout and draw.
static func record_detail_bytes(rows: Array) -> PackedByteArray:
	var lines:=PackedStringArray()
	var gray:="<c"+String.chr(170).repeat(3)+">"
	for row in rows:
		var label:=record_detail_label(str(row.get("label","")))
		var prefix:="" if label.is_empty() else gray+label+"</c>"
		lines.append(prefix+Numbers.text(row.get("value")))
	var result:=preload("res://systems/native_data/native_text_encoding.gd").encode("\n".join(lines),0,true,true)
	return result.get("bytes",PackedByteArray())

static func record_signed(value: int) -> String:
	return "+%d" % value if value>0 else str(value)
func record_entries(actor: Dictionary,page: int,engine_text:=false) -> Array:
	var result: Array=[]
	if page==1:
		for skill in actor.get("inventoryStats",{}).get("skills",[]):
			if skill.get("flag",false): result.append({"id":int(skill.index),"value":skill.value,"binding":{"type":3,"intParam":int(skill.index)}})
	else:
		var inv: Dictionary=actor.get("inventoryStats",{}); var player: Dictionary=actor.get("playerState",{})
		var fallback: Array=player.get("feats",inv.get("feats",[]).map(func(entry):return int(entry.id)))
		var primary: Array=inv.get("fields118",fallback); var bonus: Array=inv.get("fields128",player.get("bonusFeats",[]))
		return record_feat_entries(primary,bonus,engine_text)
	return decorate_record_entries(result,"skills",1,engine_text)
func record_feat_definition(id: int) -> Dictionary:
	var data:=row("feat",id); var name: Variant=cell(data,"FEAT")
	return {} if data.is_empty() or name==null or str(name) in ["","****"] else data
func record_feat_entries(primary: Array,bonus: Array=[],engine_text:=false) -> Array:
	var admitted:=RecordEntries.feat_admission(primary,bonus,func(id):
		var data:=record_feat_definition(int(id))
		return null if data.is_empty() else number(cell(data,"SUCCESSOR"),-1))
	record_errors=admitted.errors
	var result: Array=[]
	for id in admitted.ids: result.append({"id":id,"binding":{"type":4,"intParam":id}})
	return decorate_record_entries(result,"feat",2,engine_text)
func decorate_record_entries(result: Array,table: String,page: int,engine_text:=false) -> Array:
	for index in result.size():
		var entry: Dictionary=result[index]; entry.entryId=index; entry.name=title(table,int(entry.id),"Name" if page==1 else "FEAT")
		entry.description=record_description(table,int(entry.id),engine_text)
		entry.icon=icon(table,int(entry.id)); entry.canDrag=page==2 or int(entry.get("value",0))>0
	result=RecordEntries.ordered(result)
	for index in result.size(): result[index].entryId=index
	return result
func spell_children(id: int,ancestors: Array=[]) -> Array:
	return spell_child_slots(id,ancestors).keys()
func spell_child_slots(id: int,ancestors: Array=[]) -> Dictionary:
	var result: Dictionary={}; var data:=row("spells",id)
	for index in range(1,9):
		var child:=number(cell(data,"SubRadSpell"+str(index)))
		if child>=0 and child!=id and not ancestors.has(child) and not result.has(child) and not row("spells",child).is_empty(): result[child]=index-1
	return result
func spell_level(id: int,class_id: int) -> int:
	if text is Object and text.has_method("stock_spell_level"):
		var scoped: Variant=text.stock_spell_level(id,class_id)
		if scoped!=null:return int(scoped)
	return number(cell(row("spells",id),str(cell(row("classes",class_id),"SpellTableColumn",""))),255)&255
func rule_value(label: String,fallback: int=0) -> int:
	return RecordValues.cfg(text.tables,label,fallback)
func meta_cost(mask: int) -> int:
	var options:={1:["EMPOWER",2],2:["EXTEND",1],4:["MAXIMIZE",3],8:["QUICKEN",4],16:["SILENT",1],32:["STILL",1]}
	return rule_value("SPELL_METAMAGIC_"+str(options[mask][0])+"_COST",int(options[mask][1]))&255 if options.has(mask) else 0
func spell_uses(actor: Dictionary,id: int,class_index: int,meta: int=0,domain: int=0) -> int:
	var classes: Array=actor.get("replicated",{}).get("stats",{}).get("classes",[])
	if class_index<0 or class_index>=classes.size(): return 0
	var book: Dictionary=actor.get("playerState",{}).get("spellbooks",{}).get(str(class_index),{}); var level:=spell_level(id,int(classes[class_index].id))
	var master:=number(cell(row("spells",id),"Master"))
	if master>=0: id=master; level=spell_level(id,int(classes[class_index].id))
	if domain>0:
		if number(cell(row("classes",int(classes[class_index].id)),"PickDomains"),0)==0: return 0
		if not classes[class_index].get("domains",[]).any(func(d):return number(cell(row("domains",int(d)),"Level_"+str(domain)))==id): return 0
		level=domain
	level=(level+meta_cost(meta))&255
	if level>=10: return 0
	if number(cell(row("classes",int(classes[class_index].id)),"MemorizesSpells"),0)==0: return number(book.get("usesLeft",{}).get(str(level)),0)&255
	var count:=0
	var slots: Array=book.get("memorized",{}).get(str(level),[])
	for slot in slots.slice(0,slots.size()&255):
		if slot is Dictionary and int(slot.spell)==id and (meta==0 or int(slot.get("metamagic",0))&meta!=0) and flag(slot.get("ready",false)): count=(count+1)&255
	return count
func spell_row(actor: Dictionary,id: int,class_index: int,level: int,meta: int,slot: int=-1,ready: bool=true,domain: bool=false) -> Dictionary:
	var family:=not spell_children(id).is_empty(); var uses:=spell_uses(actor,id,class_index,meta,level-meta_cost(meta) if domain else 0) if id>=0 else 0
	return {"entryId":0,"key":"%d:%d:%d:%d:%d"%[id,class_index,level,meta,slot],"spellId":id,"classIndex":class_index,"level":level,"metamagic":meta,"slot":slot,"label":title("spells",id) if id>=0 else "Empty spell slot","icon":icon("spells",id),"family":family,"canCast":id>=0 and uses>0,"canDrag":id>=0 and not family,"pending":false,"uses":uses,"ready":ready,"domain":domain,"binding":{"type":2,"intParam":id,"classIndex":class_index,"metamagic":meta,"domainLevel":level-meta_cost(meta) if domain else 0}}
func known_spell_candidates(character_class: Dictionary, class_index: int, base_level: int, meta: int, received: Array) -> Array[Vector2i]:
	# Stock GetNextTreebuttonSpellID (0x14088ddb0) reads the current class.
	# In unrestricted books it walks the table before the two domain slots.
	var result: Array[Vector2i] = []
	if base_level < 0 or base_level >= 10 or class_index >= 8:
		return result
	var class_id := int(character_class.id)
	var class_row := row("classes", class_id)
	var defaults := ClassMetadata.legacy(class_id)
	var restricted := number(cell(class_row, "SpellbookRestricted"), defaults.SpellbookRestricted) != 0
	var minimum := number(cell(class_row, "MinCastingLevel"), defaults.MinCastingLevel)
	if not restricted and (int(character_class.get("level", 0)) & 255) < minimum:
		return result
	var ids = received if restricted else range(text.tables.get("spells", {}).get("orderedRows", []).size())
	for id: int in ids:
		if spell_level(id, class_id) == base_level and spell_allows_metamagic(id, meta):
			result.append(Vector2i(id, 0))
	if not restricted and number(cell(class_row, "PickDomains"), defaults.PickDomains) != 0:
		var first_domain_spell := -1
		var domains: Array = character_class.get("domains", [])
		for domain in domains.slice(0, 2):
			var id := number(cell(row("domains", int(domain)), "Level_" + str(base_level)))
			if id >= 0 and id != first_domain_spell and spell_allows_metamagic(id, meta):
				result.append(Vector2i(id, 1))
			first_domain_spell = id
	return result

func spell_allows_metamagic(id: int, meta: int) -> bool:
	return meta == 0 or (number(cell(row("spells", id), "MetaMagic"), 0) & meta) != 0

func spell_sort_name(id: int) -> PackedByteArray:
	# CNWSpell::GetSpellNameText (0x1402af780) fetches the raw male TLK
	# text for Name. The presentation Label fallback never enters the sort.
	var ref := number(cell(row("spells", id), "Name"), 4294967295)
	var source: Dictionary = text.fetch_native_reference(ref)
	if source.get("bytes") is PackedByteArray:
		return source.bytes
	var value := str(source.get("text", ""))
	return value.to_utf8_buffer()

func spellbook_caster_indices(classes: Array) -> Array[int]:
	var result: Array[int]=[]
	for index in classes.size():
		if number(cell(row("classes",int(classes[index].id)),"SpellCaster"),0)!=0: result.append(index)
	return result

func entry_spellbook_icons(actor: Dictionary,class_index: int,level: int,limit: int) -> Variant:
	# Resolve only original art names. Do not build, sort or publish a book.
	if text==null or text.tables.get("classes",{}).is_empty() or text.tables.get("spells",{}).is_empty(): return null
	var classes: Array=actor.get("replicated",{}).get("stats",{}).get("classes",[])
	if classes.is_empty(): return null
	var indices:=spellbook_caster_indices(classes)
	var names: Array[String]=[]
	if indices.is_empty(): return names
	if not indices.has(class_index): class_index=indices[0]
	var book: Dictionary=actor.get("playerState",{}).get("spellbooks",{}).get(str(class_index),{})
	var class_id:=int(classes[class_index].id)
	var source:=row("classes",class_id)
	var known: Array=book.get("known",[])
	var memory: Dictionary=book.get("memorized",{}) if number(cell(source,"MemorizesSpells"),0)!=0 else {}
	var restricted:=number(cell(source,"SpellbookRestricted"),ClassMetadata.legacy(class_id).SpellbookRestricted)!=0
	# A positional book can first arrive with only empty slots or use counts.
	# Keep it eligible for the next update carrying actual restricted spell IDs.
	if book.is_empty(): return null
	if restricted and known.is_empty():
		var has_prepared_spell:=false
		for slots: Array in memory.values():
			if slots.any(func(slot):return slot is Dictionary):
				has_prepared_spell=true
				break
		if not has_prepared_spell: return null
	var seen: Dictionary={}
	for index in indices:
		append_entry_spellbook_icon(names,seen,icon("classes",int(classes[index].id)),limit)
	for candidate in known_spell_candidates(classes[class_index],class_index,level,0,known):
		append_entry_spellbook_icon(names,seen,icon("spells",candidate.x),limit)
		if names.size()>=limit: return names
	for slot_level in 10:
		for slot in memory.get(str(slot_level),[]):
			if slot is Dictionary:
				append_entry_spellbook_icon(names,seen,icon("spells",int(slot.spell)),limit)
				if names.size()>=limit: return names
	return names

func append_entry_spellbook_icon(names: Array[String],seen: Dictionary,resource: String,limit: int) -> void:
	var name:=resource.to_lower()
	if names.size()>=limit or name.replace("*","").is_empty() or seen.has(name): return
	seen[name]=true
	names.append(name)

func spellbook(actor: Dictionary,class_index: int,level: int,meta: int,family_path: Array=[],family_domain: bool=false,sort_spells: bool=true) -> Dictionary:
	var classes: Array=actor.get("replicated",{}).get("stats",{}).get("classes",[]); var choices: Array=[]
	for index in spellbook_caster_indices(classes):
		var class_id:=int(classes[index].id)
		choices.append({"index":index,"classId":class_id,"label":title("classes",class_id),"icon":icon("classes",class_id)})
	if not choices.any(func(entry):return int(entry.index)==class_index): class_index=int(choices[0].index) if not choices.is_empty() else -1
	var metas: Array=[{"label":"Normal","value":0}]; var owned:=feats(actor)
	for option in [[1,11,"Empower"],[2,12,"Extend"],[4,25,"Maximize"],[8,29,"Quicken"],[16,33,"Silent"],[32,37,"Still"]]:
		if owned.has(option[1]): metas.append({"label":option[2],"value":option[0]})
	if not metas.any(func(option):return int(option.value)==meta): meta=0
	var base_level:=level-meta_cost(meta)
	var book: Dictionary=actor.get("playerState",{}).get("spellbooks",{}).get(str(class_index),{}); var known: Array=[]; var memory: Array=[]; var family: Array=[]; var prepared:=false
	if class_index>=0 and class_index<classes.size():
		var class_id:=int(classes[class_index].id); var rules:=row("classes",class_id); prepared=number(cell(rules,"MemorizesSpells"),0)!=0
		var sort_names := {}
		for candidate in known_spell_candidates(classes[class_index], class_index, base_level, meta, book.get("known", [])):
			var entry := spell_row(actor, candidate.x, class_index, level, meta, -1, true, candidate.y != 0)
			if entry.domain:
				entry.key += ":domain"
			known.append(entry)
			if sort_spells and not sort_names.has(candidate.x):
				sort_names[candidate.x] = spell_sort_name(candidate.x)
		if sort_spells:
			SpellbookKnownOrder.sort(known, sort_names)
		var slots: Array=book.get("memorized",{}).get(str(level),[])
		for index in slots.size():
			var slot: Variant=slots[index]; memory.append(spell_row(actor,int(slot.spell) if slot is Dictionary else -1,class_index,level,int(slot.get("metamagic",0)) if slot is Dictionary else 0,index,flag(slot.get("ready",false)) if slot is Dictionary else false,flag(slot.get("domain",false)) if slot is Dictionary else false))
		if not family_path.is_empty():
			for id in spell_children(int(family_path[-1]),family_path.slice(0,-1)):
				var child:=spell_row(actor,int(id),class_index,level,meta,-1,true,family_domain); child.preparationId=int(family_path[0]); family.append(child)
	var entry_id:=0
	for list in [known,memory,family]:
		for entry in list: entry.entryId=entry_id; entry_id+=1
	return {"classes":choices,"classIndex":class_index,"level":level,"metamagic":meta,"metas":metas,"prepared":prepared,"known":known,"memory":memory,"family":family,"familyTitle":title("spells",int(family_path[-1])) if not family_path.is_empty() else ""}
func spellbook_tree(actor: Dictionary,class_index: int,level: int,meta: int,family_path: Array=[],family_domain: bool=false,sort_spells: bool=true) -> Dictionary:
	# Each expanded group shares one private view but owns distinct entry handles.
	# Reuse the same active rules projection for every metamagic branch.
	var result:=spellbook(actor,class_index,level,meta,family_path,family_domain,sort_spells); class_index=int(result.classIndex)
	var groups: Array=[]; var known: Array=[]; var memory_groups: Array=[]; var memory: Array=[]
	for option in result.metas:
		var value:=int(option.value); var branch: Dictionary=result if value==int(result.metamagic) else spellbook(actor,class_index,level,value,[],false,sort_spells)
		var entries: Array=branch.known
		for entry in entries: entry.key="known:"+str(value)+":"+str(entry.key)
		groups.append({"metamagic":value,"label":option.label,"entries":entries}); known.append_array(entries)
	if result.prepared and class_index>=0:
		var book: Dictionary=actor.get("playerState",{}).get("spellbooks",{}).get(str(class_index),{})
		for spell_level_index in 10:
			var entries: Array=[]; var slots: Array=book.get("memorized",{}).get(str(spell_level_index),[])
			for index in slots.size():
				var slot: Variant=slots[index]; var entry:=spell_row(actor,int(slot.spell) if slot is Dictionary else -1,class_index,spell_level_index,int(slot.get("metamagic",0)) if slot is Dictionary else 0,index,flag(slot.get("ready",false)) if slot is Dictionary else false,flag(slot.get("domain",false)) if slot is Dictionary else false)
				entry.key="memory:"+str(entry.key); entries.append(entry)
			memory_groups.append({"level":spell_level_index,"entries":entries}); memory.append_array(entries)
	var id:=0
	for entries in [known,memory,result.family]:
		for entry in entries: entry.entryId=id; id+=1
	result.known=known; result.memory=memory; result.groups=groups; result.memoryGroups=memory_groups
	return result
