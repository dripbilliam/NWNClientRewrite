extends RefCounted
const INVALID:=0x7f000000
const NO_PLAYER:=0xfffffffe
const Rules=preload("res://systems/native_data/game_ui_rules.gd")
static func player(players: Array,id: int) -> Dictionary:
	for pair in players:
		if pair is Array and pair.size()==2 and int(pair[0])==id: return pair[1]
	return {}
static func current_player(players: Array,reply: Dictionary) -> Dictionary:
	var account: Variant=reply.get("player_account")
	var id:=int(reply.get("player_id",NO_PLAYER))
	if id==NO_PLAYER or not account is String or account.is_empty(): return {}
	var candidate:=player(players,id)
	return candidate if candidate.get("name")==account else {}
static func account_id(players: Array,account: String) -> int:
	# Original6d8a20 compares account+10 length and bytes, case-sensitively.
	for pair in players:
		if pair is Array and pair.size()==2 and str(pair[1].get("name",""))==account: return int(pair[0])
	return -1
static func character_name(player: Dictionary,text=null,decode_wire: bool=false) -> String:
	var character: Dictionary=player.get("character",{})
	var first: String=text.raw(character.get("firstName",{})) if text!=null else str(character.get("firstName",{}).get("text",""))
	var last: String=text.raw(character.get("lastName",{})) if text!=null else str(character.get("lastName",{}).get("text",""))
	if decode_wire:
		var codec=preload("res://systems/native_data/native_text_encoding.gd")
		if character.get("firstName",{}).has("text"): first=codec.display_transport_text(first)
		if character.get("lastName",{}).has("text"): last=codec.display_transport_text(last)
	# Player-list7a8c60 appends one space only when the last name is nonempty.
	return first+(" "+last if not last.is_empty() else "")
static func character_id(players: Array,name: String,text=null) -> int:
	for pair in players:
		if pair is Array and pair.size()==2 and character_name(pair[1],text)==name: return int(pair[0])
	return -1
# The first roster object (+34) may have been superseded by 5/2 or 14/14.
# The selected party character (+38) stays with the player.
static func creature(player: Dictionary) -> int:
	return int(player.get("controlledId",player.get("objectId",INVALID)))
static func for_speaker(players: Array,id: int) -> int:
	for pair in players:
		if pair is Array and pair.size()==2 and creature(pair[1])==id: return int(pair[0])
	return NO_PLAYER
static func received_peer(peer: Variant) -> Dictionary:
	if peer is Dictionary and preload("res://systems/native_data/overhead_speech_scope.gd").integer(peer.get("id"),0,NO_PLAYER-1) \
			and peer.get("account") is String and not peer.account.is_empty():
		return {"player_id":int(peer.id),"player_account":peer.account}
	return {"player_id":NO_PLAYER}

static func roster_identity(id: int,players: Array) -> Dictionary:
	var owner:=for_speaker(players,id)
	var account: Variant=player(players,owner).get("name")
	if owner!=NO_PLAYER and account is String and not account.is_empty():
		return {"player_id":owner,"player_account":account}
	return {"player_id":NO_PLAYER}

static func presentation(id: int,objects: Dictionary,players: Array,text,identity: Dictionary={}) -> Dictionary:
	var rules:=Rules.new(); rules.text=text
	var reply:=roster_identity(id,players) if identity.is_empty() else identity.duplicate()
	# A replacement with the same numeric ID must not lend this line its portrait.
	var live:=current_player(players,reply)
	var source:=rules.presentation_object(objects,id,[] if live.is_empty() else [live])
	reply.portrait=rules.portrait(source,1)
	if not objects.has(id) and reply.player_id==NO_PLAYER: reply.portrait="po_hu_m_99_t"
	return reply
