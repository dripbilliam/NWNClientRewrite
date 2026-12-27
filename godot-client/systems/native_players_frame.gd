extends Node
# Player records, group commands and pending server replies for the CX window.
var desktop
var panel
var alloy_header
var help_text:=""
var layout_ready:=false
var closed:=false
var failure:=""
var selected:=-1
var serial:=0
var pending: Dictionary={}
var captured: Dictionary={}
var popup
func configure(owner) -> void:
	desktop=owner
	panel=owner.players
	panel.native_skin=self
	popup=preload("res://systems/native_party_invitation.gd").new(); add_child(popup); popup.configure(self)
	set_process(false)
	alloy_header=preload("res://tools/alloy/cx_players.gd").new(self)

func scope() -> Array: return [desktop.generation,desktop.area_id,desktop.actor_id]
func flags() -> Dictionary: return desktop.actor().get("replicated",{}).get("party",{})
func reaction(object: Dictionary) -> int:
	# Native GetCreature returns no current-area creature for a retired proxy.
	if int(object.get("objectType",-1))!=5 or bool(object.get("replicationRemoved",false)) or int(object.get("areaId",-1))!=desktop.area_id: return 255
	return int(object.get("replicated",{}).get("reaction",255))
func invitation() -> int: return int(flags().get("field7D8",-1)) if bool(flags().get("field7DC",false)) else -1
func fail(message: String) -> void:
	failure=message
	desktop.show_notice(message)
func admission_ready() -> bool:
	return not closed and layout_ready and panel.is_visible_in_tree() and alloy_header.current_record(panel.view_id)

func rows() -> Array:
	var result: Array=[]; var attitudes: Dictionary={}
	for pair in desktop.state.get("playerAttitudes",[]): attitudes[int(pair[0])]=pair[1]
	for pair in desktop.state.get("players",[]):
		var player: Dictionary=pair[1]; var target:=int(player.get("objectId",-1)); var character: Dictionary=player.get("character",{}); var pc:=int(character.get("id",-1))
		if target==desktop.actor_id or pc==desktop.actor_id or bool(player.get("isDM",player.get("dm",false))): continue
		var attitude: Dictionary=attitudes.get(int(pair[0]),{}); var object: Dictionary=desktop.objects.get(pc,{})
		result.append({"entryId":result.size(),"playerId":int(pair[0]),"objectId":target,"characterId":pc,"label":preload("res://systems/native_data/chat_reply.gd").character_name(player,desktop.owner_ui.text),"account":str(player.get("name","")),"dm":false,"self":false,"member":desktop.state.get("party",[]).any(func(row):return int(row.id)==pc),"ownLikes":int(attitude.get("ownLikes",1)),"incomingLikes":int(attitude.get("incomingLikes",1)),"reaction":reaction(object)})
	return result
func _select_available() -> void:
	selected=mini(selected,panel.rows.size()-1) if not panel.rows.is_empty() else -1
	if selected<0 and not panel.rows.is_empty(): selected=panel.rows.size()-1
func accept_players(view_id: int,entries: Array) -> void:
	if closed or alloy_header==null or not panel.wanted or view_id<=panel.view_id: return
	var previous:=selected_row()
	panel.view_id=view_id
	panel.rows=entries
	selected=-1
	if not previous.is_empty():
		for index in entries.size():
			var row: Dictionary=entries[index]
			if row.playerId==previous.playerId and row.objectId==previous.objectId and row.characterId==previous.characterId and row.account==previous.account:
				selected=index
				break
	_select_available()
func reaction_ref(reaction_code: int) -> int:
	return int({0:0x1918,1:0x1919,2:0x1917}.get(reaction_code,0x1076b))
func attitude_ref(member: bool) -> int:
	return 0xf93b if member else 7999
func pvp_caption() -> String:
	var pvp:=int(desktop.state.get("area",{}).get("pvp",-1))
	var refs: Dictionary={0:0x1f53,1:0x1f52,2:0x1f54}
	if not refs.has(pvp): return ""
	return desktop.owner_ui.text.raw({"strRef":0x1f51})+": "+desktop.owner_ui.text.raw({"strRef":refs[pvp]})
func selected_row() -> Dictionary: return panel.rows[selected] if selected>=0 and selected<panel.rows.size() else {}
func select_player(id: int,notify: bool) -> bool:
	if not panel.wanted or not admission_ready(): return false
	for index in panel.rows.size():
		if int(panel.rows[index].playerId)!=id: continue
		if not rows().has(panel.rows[index]): return false
		selected=index
		if notify: send("native-players",{"operation":"select","playerId":id,"targetId":int(panel.rows[index].characterId)})
		return true
	return false
func action_context() -> Dictionary:
	var row:=selected_row(); return {"scope":scope(),"view":panel.view_id,"id":int(row.get("playerId",-1)),"target":int(row.get("objectId",-1)),"character":int(row.get("characterId",-1)),"inviter":invitation(),"lifetime":panel.players_lifetime,"leader":bool(flags().get("leader",false)),"member":bool(row.get("member",false))}
func action_states() -> Dictionary:
	var row:=selected_row(); var invited:=invitation()>=0; var member:=bool(row.get("member",false)); var leader:=bool(flags().get("leader",false))
	var available:=pending.is_empty()
	var states: Dictionary={}
	if invited:
		states.invitebutton={"icon":"ir_accept","tooltip":0x1051d,"enabled":available}
		states.leavebutton={"icon":"ir_reject","tooltip":0x1051c,"enabled":available}
		states.transferbutton={"icon":"ir_ignore","tooltip":0x1051b,"enabled":available}
	else:
		states.invitebutton={"icon":"ir_kick" if member else "ir_invite","tooltip":0x42c if member else 0x42b,"enabled":available and not row.is_empty() and (not member or leader)}
		states.leavebutton={"icon":"ir_leave","tooltip":0x42f,"enabled":available and member}
		states.transferbutton={"icon":"ir_transleader","tooltip":0x18ef,"enabled":available and member and leader}
	states.tellbutton={"icon":"ir_chat","tooltip":0x104db,"enabled":available and not row.is_empty()}
	return states
func invoke(tag: String) -> void:
	if not panel.wanted or not admission_ready(): return
	var now:=action_context(); var began: Dictionary=captured.get(tag,{}); captured.erase(tag)
	if began!=now or not action_states().get(tag,{}).get("enabled",false): return
	var row:=selected_row(); var invited:=invitation()>=0
	if not row.is_empty() and not rows().has(row): return
	if tag=="tellbutton":
		send("native-players",{"operation":"tell","playerId":int(row.playerId),"targetId":int(row.objectId)}); desktop.owner_ui.chat.prime_player(row.account); return
	var operation: String={"invitebutton":"accept","leavebutton":"reject","transferbutton":"ignore"}.get(tag,"") if invited else {"invitebutton":"kick" if row.get("member",false) else "invite","leavebutton":"leave","transferbutton":"transfer"}.get(tag,"")
	if operation.is_empty(): return
	var message: Dictionary={"operation":operation}
	if invited: message.targetId=invitation()
	else: message.playerId=int(row.playerId); message.targetId=int(row.characterId)
	send("native-party",message)
func attitude_click(id: int) -> void:
	if not pending.is_empty(): return
	if not select_player(id,true): return
	var row:=selected_row()
	if row.get("member",false): return
	send("native-player-attitude",{"playerId":id,"targetId":int(row.characterId),"likes":int(row.ownLikes)==0})
func send(kind: String,value: Dictionary,from_popup: bool=false) -> void:
	serial+=1; var message:=value.duplicate(); message.kind=kind; message.requestId=serial; pending[serial]={"scope":scope(),"view":panel.view_id,"operation":value.get("operation",""),"popup":from_popup}; desktop.command(message)
func set_help(value: String) -> void:
	help_text=value
func receive(message: Dictionary) -> void:
	var id:=int(message.get("requestId",-1))
	if not pending.has(id): return
	var current: Dictionary=pending[id]
	if current.scope!=scope() or current.scope!=[int(message.get("generation",-1)),int(message.get("areaId",-1)),int(message.get("actorId",-1))]: return
	pending.erase(id)
	if current.popup and (id!=popup.pending_id or not popup.current_notice()): return
	if not message.get("accepted",false) and (current.popup or current.view==panel.view_id):
		set_help(str(message.get("text","Player action could not be sent.")))
	popup.receive(message)
func release_players() -> void:
	captured.clear()
	for id in pending.keys():
		if not pending[id].popup: pending.erase(id)
	alloy_header.cancel_input()
	layout_ready=false
	selected=-1
	help_text=""
func reset_view() -> void:
	release_players()
	pending.clear(); selected=-1
	if is_instance_valid(popup): popup.reset_view()
func snapshot() -> Dictionary:
	var ready:=admission_ready()
	return {"ready":layout_ready,"admitted":panel.visible,"art_ready":ready,"rows":panel.rows.size() if ready else 0,
		"failure":failure,"selected":selected,"pending_actions":pending.size(),"native_only":true,
		"full_players_parity":false,"popup":popup.snapshot()}
func close() -> void:
	if closed: return
	closed=true
	reset_view()
	popup.close()
func _exit_tree() -> void: close()
