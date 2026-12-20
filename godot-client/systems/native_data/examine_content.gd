extends RefCounted
# Original Examine ordering and TLK/2DA presentation.
# Never computes identification, cost, charges, properties or use permission.
const Rich=preload("res://systems/native_data/rich_text.gd")
const Item=preload("res://systems/native_data/item_icon.gd")
const Numbers=preload("res://systems/native_data/game_numbers.gd")
# Exact float32 constants used by stock 0x1407f0e50.
const FRACTIONAL_RATING_THRESHOLDS=[0.15000000596046448,0.20000000298023224,0.30000001192092896,0.44999998807907104]

static func challenge_rating(message: Dictionary,text,actor_id: int,engine_text:=false) -> Dictionary:
	var rating: Variant=message.get("challengeRating")
	if not (rating is int or rating is float) or not is_finite(float(rating)) or rating==-1.0: return {}
	var classes: Variant=text.objects.get(actor_id,{}).get("replicated",{}).get("stats",{}).get("classes")
	if not classes is Array: return {}
	var level:=0
	for row: Dictionary in classes.slice(0,8): level+=int(row.get("level",0))&255
	# Stock 0x1407f0e50 compares float32 thresholds and uses the local
	# creature's summed class-level byte. The raw disclosure stays intact.
	var score:=1
	if rating>=1.0:
		score=int(rating)+5
	else:
		for threshold in FRACTIONAL_RATING_THRESHOLDS:
			if rating<threshold: break
			score+=1
	var excess:=score-(level&255)
	var category:=0 if excess<0 else mini(6,1+(excess>>1))
	var ref:={"strRef":0x1910+category}
	return {"name":text.raw({"strRef":0x1428}),"rich":text.resolve(ref,int(message.targetId)) if engine_text else text.rich(ref,int(message.targetId))}

static func string_ref(value: Variant) -> int: return Item.number(value,4294967295)
static func cell(row: Dictionary,column: String) -> Variant:
	for key in row:
		if str(key).to_lower()==column.to_lower(): return row[key]
	return null
static func localized(text,ref: int,target: int) -> String:
	return text.resolve({"strRef":ref},target) if ref>=0 and ref!=4294967295 else ""
static func item(message: Dictionary,text,target: int,engine_text:=false) -> Dictionary:
	var object_item: Dictionary=text.objects.get(target,{}).get("item",{})
	var base:=int(object_item.get("baseItem",-1)); var definition:=Item.row(text.tables,"baseitems",base)
	var description: String=text.resolve(message.get("description",{}),target)
	var description_ref:=string_ref(cell(definition,"Description")); var stat_ref:=string_ref(cell(definition,"BaseItemStatRef"))
	if base==16:
		# Active item properties disclose the original cached armor category as
		# field35c. Appearance parts may differ; the server's category wins.
		var armor_row:=Item.row(text.tables,"armor",Item.number(object_item.get("field35c"),-1))
		description_ref=string_ref(cell(armor_row,"DESCRIPTIONS")); stat_ref=string_ref(cell(armor_row,"BASEITEMSTATREF"))
	if description.is_empty(): description=localized(text,description_ref,target)
	var lines: Array[String]=[description,"",localized(text,stat_ref,target)]
	var name_ref:=string_ref(cell(definition,"Name"))
	if name_ref!=4294967295 and name_ref not in [0x5f3,0x5f8,0x619,0x61d,0xc0,0x8f6]:
		lines.append(localized(text,0xd036,target)+" "+localized(text,name_ref,target))
	var identified:=bool(message.get("identified",false))
	if identified and int(message.get("charges",0))>0: lines.append(localized(text,0x15bd,target)+" "+str(int(message.charges)))
	if message.has("weight"):
		lines.append(localized(text,0x15bf,target)+" "+Numbers.tenths(message.weight))
	if message.has("value") and int(message.value)!=4294967295: lines.append("%s %s %d"%[localized(text,0xbe8,target),localized(text,0x1907,target),int(message.value)])
	lines.append("")
	if identified and int(message.get("minimumLevel",0))>0:
		lines.append(localized(text,0x1a97,target)+" "+str(int(message.minimumLevel))); lines.append("")
	var body:="\n".join(lines)
	var heading:=localized(text,0x1a96,target)
	return {"rich":body if engine_text else Rich.parse(body),"property_heading":heading if engine_text else Rich.parse(heading)}
