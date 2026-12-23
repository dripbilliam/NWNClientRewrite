extends RefCounted
# The active CX pages share one scoped request. Only the server commits a level-up.
var desktop
var ui
var token:=-1
var submitting:=false
var source_runtime
var source_configured:=false
var pending_open: Array=[]
var requesting_ticket: Array=[]
const ReplyScope=preload("res://systems/native_data/level_up_reply_scope.gd")
var reply_scope:=ReplyScope.new()
const NativeRandom=preload("res://systems/native_data/native_client_random.gd")
func configure(owner,view) -> void:
	desktop=owner; ui=view
	NativeRandom.acquire()
	ui.presentation_reset.connect(retire_source)
func source_identity() -> Array:return [desktop.generation,desktop.area_id,desktop.actor_id]
func source_catalog() -> Object:
	if not is_instance_valid(desktop) or desktop.get("closed")==true:return null
	var owner: Variant=desktop.get("owner_ui")
	if owner is Dictionary:
		var catalog: Variant=owner.get("catalog")
		return catalog if typeof(catalog)==TYPE_OBJECT and is_instance_valid(catalog) else null
	if typeof(owner)==TYPE_OBJECT and is_instance_valid(owner) and owner.get("closed")!=true:
		var catalog: Variant=owner.get("catalog")
		if typeof(catalog)==TYPE_OBJECT and is_instance_valid(catalog):return catalog
	return null
func source_module() -> Dictionary:
	if source_catalog()==null:return {}
	var current_state: Variant=desktop.get("state")
	var module: Variant=current_state.get("module") if current_state is Dictionary else null
	return module if module is Dictionary else {}
func source_actor() -> Dictionary:
	if not is_instance_valid(desktop) or desktop.get("closed")==true or not desktop.has_method("actor"):return {}
	var current: Variant=desktop.actor()
	return current if current is Dictionary else {}
func observe_received() -> void:
	if reply_scope.is_open() and not reply_scope.current(reply_context(),int(ui.request_serial)):
		ui.reset();return
	if is_instance_valid(source_runtime):source_runtime.observe_received()
func reply_context() -> Dictionary:
	var actor:=source_actor()
	if actor.get("id")!=desktop.actor_id or actor.get("areaId")!=desktop.area_id or actor.get("objectType")!=5 or actor.get("replicationRemoved",false)!=false:return {}
	return ReplyScope.context({"generation":desktop.generation,"areaId":desktop.area_id,"actorId":desktop.actor_id,"nativeLifetime":actor.get("nativeLifetime"),"knownLifetime":actor.get("clientKnownLifetime")})
func send_level_request(message: Dictionary) -> bool:
	if not ui.wanted or not reply_scope.current(reply_context(),int(ui.request_serial)):return false
	var issued:=reply_scope.issue(str(message.get("operation","")),int(message.get("token",-1)))
	if not issued.ready:return false
	var outgoing:=message.duplicate(true);outgoing.levelRequest=issued.value
	if outgoing.operation=="begin":present_requesting(issued.value)
	desktop.command(outgoing);return true
func configure_source(base_text,base_catalog,cache_path: String) -> void:
	if source_configured or base_text==null or base_catalog==null or desktop.owner_ui.catalog==null:return
	source_runtime=preload("res://systems/native_level_up_runtime.gd").new();ui.add_child(source_runtime)
	source_runtime.configure(base_text,base_catalog,desktop.owner_ui.catalog,cache_path,desktop.owner_ui.modal_order,source_identity,source_catalog,source_module,source_actor,self)
	source_runtime.watch_tables(desktop.owner_ui.get("assets"))
	source_runtime.command_requested.connect(source_command);source_runtime.cancelled.connect(ui.reset)
	source_runtime.frontend.cancelled.connect(requesting_cancelled);source_runtime.frontend.unavailable.connect(requesting_unavailable)
	source_configured=true
func refuse_level(reason: String) -> void:
	if not ui.wanted: return
	if reply_scope.current(reply_context(),int(ui.request_serial)) and not submitting:
		send_level_request({"kind":"native-level-up","operation":"cancel","token":token})
	ui.reset()
	desktop.owner_ui.chat.append_message({"system":true,"category":"client-notice","text":"Level Up • "+reason})

func requesting_current(ticket: Array) -> bool:
	return ui.wanted and not requesting_ticket.is_empty() and ticket==requesting_ticket and is_instance_valid(source_runtime) and is_instance_valid(source_runtime.frontend) and source_runtime.frontend.owns(ticket) and reply_scope.current(reply_context(),int(ui.request_serial))
func present_requesting(metadata: Dictionary) -> void:
	if not source_configured or not is_instance_valid(source_runtime) or not is_instance_valid(source_runtime.frontend) or source_runtime.frontend.closed:return
	retire_requesting()
	var front=source_runtime.frontend
	# This is a LOCAL presentation identity, not a fabricated server token.
	var identity: Array=[metadata.owner,metadata.entry,metadata.request,"requesting-begin"]
	front.present_waiting(front.text,identity,"Requesting server level-up choices…")
	requesting_ticket=front.ticket.duplicate();ui.activate_source(true)
	if front.panes.has("class") and not str(front.panes["class"].failure).is_empty():requesting_unavailable("class",str(front.panes["class"].failure),requesting_ticket)
func retire_requesting() -> void:
	var previous:=requesting_ticket.duplicate();requesting_ticket=[]
	if not previous.is_empty() and is_instance_valid(source_runtime) and is_instance_valid(source_runtime.frontend) and source_runtime.frontend.owns(previous):source_runtime.frontend.dismiss()
func requesting_cancelled(ticket: Array) -> void:
	if requesting_current(ticket):input({"kind":"level-cancel"})
func requesting_unavailable(_stage: String,reason: String,ticket: Array) -> void:
	if not requesting_current(ticket):return
	refuse_level(reason)
func source_command(message: Dictionary,identity: Array) -> void:
	if identity!=source_identity() or not ui.wanted:return
	if send_level_request(message):submitting=message.operation=="submit"
func retire_source() -> void:
	retire_requesting()
	if is_instance_valid(source_runtime):source_runtime.retire()
	reply_scope.retire()
	token=-1;pending_open=[];submitting=false
func receive_result(message: Dictionary) -> void:
	if not reply_scope.consume(message.get("levelRequest"),reply_context(),int(ui.request_serial),str(message.get("operation",""))):return
	if not message.get("accepted",false):
		submitting=false;var status:=str(message.get("text","The action was not accepted."))
		if requesting_current(requesting_ticket):source_runtime.frontend.panes["class"].set_waiting(status)
		elif is_instance_valid(source_runtime) and source_runtime.owns():source_runtime.notice(status)
		else:refuse_level(status)
		return
	match str(message.get("operation","")):
		"begin":
			if ui.wanted and (pending_open.is_empty() or pending_open==source_identity()+[ui.request_serial]):begin(message.result)
		"submit":
			if message.result.get("accepted",false):ui.reset()
			elif is_instance_valid(source_runtime) and source_runtime.owns():source_runtime.rejected("The server rejected these choices. Cancel and reopen Level Up.")
			else:refuse_level("The server rejected these choices. Reopen Level Up and check chat.")
func close() -> void:
	retire_source()
	if is_instance_valid(source_runtime):source_runtime.close()
func begin(result: Dictionary) -> void:
	if not result.get("snapshot") is Dictionary or result.snapshot.get("actorId")!=desktop.actor_id:return
	retire_requesting()
	token=int(result.token); submitting=false
	if source_configured:
		var started: bool=source_runtime.begin(result,source_identity(),desktop.owner_ui.text.tables,desktop.owner_ui.text,desktop.state.get("module",{}))
		ui.activate_source(started)
		if started:return
	refuse_level("The active level-up controls are unavailable.")
func input(message: Dictionary) -> void:
	match message.get("kind",""):
		"level-open":
			if not source_configured:refuse_level("The active level-up resources are not ready.");return
			if reply_scope.is_open() and reply_scope.current(reply_context(),int(ui.request_serial)):
				return
			pending_open=source_identity()+[ui.request_serial]
			if not reply_scope.open(reply_context(),int(ui.request_serial)) or not send_level_request({"kind":"native-level-up","operation":"begin"}):
				refuse_level("Waiting for the current controlled character.")
		"level-cancel":
			send_level_request({"kind":"native-level-up","operation":"cancel","token":token})
			ui.reset()
