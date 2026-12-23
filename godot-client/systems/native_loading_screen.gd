extends Node
# Presentation only. Area-ready acknowledgements and server control gates never
# depend on the overlay or on the optional early-dismiss shortcut.
signal back_requested
signal area_loading_started(generation: int)
const Game=preload("res://systems/native_data/game_ui_rules.gd")
const MINIMUM_VISIBLE_MS:=3000
var compact: bool:
	get: return _show_world_while_loading and error.is_empty() and (not _require_world_present or milestones.get("presented",false) == true)
var native_title := ""
var native_description: String:
	get: return _description if art_error.is_empty() else _description + "\n" + art_error
var native_tip := ""
var native_percent := 0.0
var _description := ""
var _native_covered := false
var _art_counted := false
var _show_world_while_loading := false
var _require_world_present := false
var _dismiss_pending := false
var ui
var table: Dictionary={}
var table_job:=-1
var hint_rows: Array=[]
var hint_job:=-1
var hint_ref:=-1
var hint_chosen:=false
var hint_campaign:=0
var hint_for_chat: Callable
var log_loading_hint:=true
var epoch:=-1
var active:=false
var dismissed:=false
var error:=""
var screen_id:=-1
var chosen_row:=-1
var art_resource:=""
var art_error:=""
var table_error:=""
var started:=0
var visible_started:=-1
var milestones: Dictionary={}
var history: Array=[]
var stats:={"shown":0,"completed":0,"early_dismissals":0,"errors":0,"art_loaded":0}
var modal_lease=preload("res://systems/native_data/modal_lease.gd").new()

func _ready() -> void:
	# Only a pending custom TLK hint needs per-frame work here.
	set_process(false)

func set_show_world_while_loading(enabled: bool) -> void:
	_show_world_while_loading = enabled

func require_world_present(enabled: bool) -> void:
	_require_world_present = enabled

func configure(owner) -> void:
	ui=owner; table={}; table_error=""; table_job=ui.assets.request("loadscreens",2017,"2da"); ui.assets.completed.connect(prepared)
	if table_job<0: table_error="Original loadscreens table could not be prepared: "+str(ui.assets.failure)
	hint_rows=[]
	hint_job=ui.assets.request("loadhints",2017,"2da",{"immutable_source":true})
	ui.assets.prioritize([table_job,hint_job])
	modal_lease.configure(self,modal_lease.property(owner,"modal_order"))
	if active: art_error=table_error
	if blocks_input(): modal_lease.activate([epoch])

func prepared(id: int,result: Dictionary) -> void:
	if id==hint_job:
		hint_job=-1
		if str(result.error).is_empty():
			hint_rows=result.value.get("orderedRows",[])
			publish_loading_hint()
		return
	if id!=table_job: return
	table_job=-1
	if str(result.error).is_empty(): table=result.value
	else: table_error="Original loadscreens table could not be prepared: "+str(result.error)
	if active:
		art_error=table_error
		select_art()

func _process(_delta: float) -> void:
	if hint_ref>=0: publish_loading_hint()

func publish_loading_hint() -> void:
	# The provisional lobby update and the accepted snapshot come from the
	# same area receipt. Select once after the real generation is known.
	if not active or epoch<0 or not is_instance_valid(ui): return
	if not hint_chosen:
		if hint_rows.is_empty(): return
		hint_chosen=true
		# Stock retries at most ten times the physical row count, accepting
		# general hints and hints for the received official campaign byte.
		for attempt in hint_rows.size()*10:
			var row: Dictionary=hint_rows[(randi()&0x7fff)%hint_rows.size()]
			var hint_id:=str(Game.cell(row,"HINT",""))
			var campaign:=str(Game.cell(row,"CAMPAIGNONLY",""))
			if campaign.is_valid_int() and int(campaign) in [0,hint_campaign] and hint_id.is_valid_int():
				hint_ref=int(hint_id)
				break
	if hint_ref<0: return
	if (hint_ref&0x01000000)!=0 and not ui.tlk_jobs.is_empty():
		set_process(true)
		return
	var body: String=ui.text.raw({"strRef":hint_ref})
	hint_ref=-1
	var prefix: String=ui.text.raw({"strRef":7166}) if not body.is_empty() and log_loading_hint else ""
	set_process(false)
	native_tip=body
	if not body.is_empty() and log_loading_hint:
		ui.chat.append_message({"system":true,"chat_mask":0x80,"category":"loadscreen-hint","color":"#ffff01","cx_raw":body if prefix in [""," "] else prefix+": "+body})

func select_art() -> void:
	if not is_instance_valid(ui) or not active or table_job>=0: return
	var rows: Array=table.get("orderedRows",[]); var name:="ls_load"
	if chosen_row<0 and not rows.is_empty():
		# Native receiver treats 0 as random rows 2+, and 1 as custom text.
		# Randomness here is presentation-only, never canonical gameplay state.
		chosen_row=randi_range(2,rows.size()-1) if screen_id==0 and rows.size()>2 else screen_id
	if chosen_row>=2 and chosen_row<rows.size(): name=str(Game.cell(rows[chosen_row],"BMPResRef",""))
	elif screen_id>=2 and table_error.is_empty(): art_error="Original loading screen row unavailable: "+str(screen_id)
	if name in ["","****"]:
		if chosen_row>=2 and table_error.is_empty(): art_error="Original loading screen bitmap name is missing at row "+str(chosen_row)
		name="ls_load"
	# CX resolves the replacement bitmap in the session catalog.
	art_resource=name

func native_presented(art_ready: bool) -> void:
	if not blocks_input(): return
	_native_covered=art_ready and not compact
	if visible_started<0 and (_native_covered or compact): visible_started=Time.get_ticks_msec()
	if art_ready and not _art_counted and epoch>=0 and table_job<0 and not table.is_empty() and art_error.is_empty():
		_art_counted=true
		stats.art_loaded+=1

func native_lost() -> void:
	_native_covered=false

func visible_elapsed_ms() -> int:
	return Time.get_ticks_msec()-visible_started if visible_started>=0 else 0

func minimum_visible_time_met() -> bool:
	return visible_elapsed_ms()>=MINIMUM_VISIBLE_MS

func world_ready() -> bool:
	# CPU readiness still drives publication budgets and the cancel action.
	return milestones.get("terrain",false) and milestones.get("player",false) and milestones.get("camera",false)

func begin(generation: int,area: String,entry: Dictionary={},official_campaign: int=0) -> void:
	# The lobby announces entry before the actual area snapshot arrives.
	var continue_visible:=blocks_input() and epoch==-2 and generation>=0 and visible_started>=0
	modal_lease.retire()
	_dismiss_pending=false
	epoch=generation; active=true; dismissed=false; error=""; milestones={}; started=Time.get_ticks_msec(); stats.shown+=1
	art_error=table_error; chosen_row=-1
	native_lost()
	_art_counted=false
	art_resource="ls_load"
	native_title="Loading "+area
	native_percent=0.0
	clear_loading_hint()
	hint_campaign=official_campaign
	log_loading_hint=not hint_for_chat.is_valid() or hint_for_chat.call()
	screen_id=int(entry.get("loadingScreen",-1))
	_set_status("Preparing terrain…","")
	select_art()
	publish_loading_hint()
	modal_lease.activate([epoch])
	if not continue_visible: visible_started=-1
	if generation >= 0: area_loading_started.emit(generation)

func _set_status(phase: String, detail: String) -> void:
	_description=phase if detail.is_empty() else phase+"\n"+detail

func advance(generation: int,values: Dictionary) -> void:
	if generation!=epoch or not active:return
	var errors: Array=values.get("errors",[])
	var terrain:=bool(values.get("terrain",false)); var player:=bool(values.get("player",false)); var camera:=bool(values.get("camera",false))
	var presented: bool=not _require_world_present or values.get("presented",false) == true
	var can_reveal: bool=terrain and player and camera and presented and errors.is_empty() and (dismissed or _dismiss_pending or bool(values.get("entities",false)) or minimum_visible_time_met())
	if milestones!=values:
		milestones=values.duplicate(true)
		if not errors.is_empty():
			if error.is_empty():stats.errors+=1
			error="\n".join(errors)
			_set_status("Unable to finish loading this area",error)
		else:
			error=""
			var tiles:=int(values.get("tiles",0)); var total:=int(values.get("total_tiles",0))
			var fraction:=0.6*(float(tiles)/maxi(1,total))+0.25*int(player)+0.15*int(camera)
			native_percent=100.0*fraction
			var phase:="Preparing terrain…" if not terrain else "Loading your character…" if not player else "Positioning camera…" if not camera else "Loading area objects…"
			if terrain and player and camera and not presented: phase="Preparing the first view…"
			_set_status(phase,"Terrain %d / %d · Character %s · Camera %s"%[tiles,total,"ready" if player else "loading","ready" if camera else "waiting"])
	if not can_reveal:return
	if _dismiss_pending:
		_dismiss_pending=false
		dismissed=true
		stats.early_dismissals+=1
	stats.completed+=1
	if history.size()<32:
		var receipt:={"generation":epoch,"elapsed_ms":Time.get_ticks_msec()-started,"dismissed_early":dismissed,"milestones":milestones.duplicate(true)}
		if not dismissed:receipt.visible_ms=visible_elapsed_ms()
		history.append(receipt)
	modal_lease.retire();active=false; hint_ref=-1
	set_process(false)
	native_lost()

func dismiss_early() -> void:
	if active and not dismissed:
		# A request can arrive before the first advance, or between a window
		# change and the next frame. Recheck this generation on advance.
		if _require_world_present:
			_dismiss_pending=true
			return
		modal_lease.retire();dismissed=true; stats.early_dismissals+=1
		native_lost()

func blocks_input() -> bool: return active and not dismissed

func has_opaque_loading_cover(generation: int) -> bool:
	if epoch!=generation or not blocks_input() or not error.is_empty() or visible_started<0: return false
	return _native_covered and not compact

func clear_loading_hint() -> void:
	hint_ref=-1
	hint_chosen=false
	set_process(false)
	native_tip=""

func reset() -> void:
	visible_started=-1
	_dismiss_pending=false
	milestones={}
	modal_lease.retire()
	clear_loading_hint()
	hint_job=-1
	hint_rows=[]
	if is_instance_valid(ui) and is_instance_valid(ui.assets) and ui.assets.completed.is_connected(prepared):
		ui.assets.completed.disconnect(prepared)
	native_lost()
	native_title=""
	_description=""
	native_percent=0.0
	_art_counted=false
	epoch=-1; active=false; dismissed=false; error=""; art_error=""; table_error=""; art_resource=""; table_job=-1; ui=null; table={}

func snapshot() -> Dictionary:
	var result:=stats.duplicate(true); result.merge({"active":active,"generation":epoch,"dismissed":dismissed,"error":error,"art_error":art_error,"art_resource":art_resource,"milestones":milestones.duplicate(true),"history":history.duplicate(true),"shortcut":"Ctrl+Shift+L"}); return result

func _input(event: InputEvent) -> void:
	if active and modal_lease.admits() and event is InputEventKey and event.pressed and not event.echo and event.ctrl_pressed and event.shift_pressed and event.keycode==KEY_L:
		dismiss_early(); get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	modal_lease.close()
