extends Node
# The live level transaction owns these CX pages independently of character creation.
signal action_requested(stage: String,operation: String,id: int,ticket: Array)
signal accepted(stage: String,id: int,ticket: Array)
signal cancelled(ticket: Array)
signal submit_requested(ticket: Array)
signal unavailable(stage: String,reason: String,ticket: Array)
signal child_accepted(stage: String,value: Variant,ticket: Array)
signal child_action_requested(stage: String,operation: String,value: Dictionary,ticket: Array)
const TitleContext = preload("res://systems/native_data/level_up_title_context.gd")
const TITLE_STAGES = ["domains","associate","feats","school","skills","spells"]
const ALLOY_PAGES = {
	"class": preload("res://tools/alloy/cx_level_class.gd"),
	"attributes": preload("res://tools/alloy/cx_creation_attributes.gd"),
	"skills": preload("res://tools/alloy/cx_creation_skills.gd"),
	"feats": preload("res://tools/alloy/cx_creation_feats.gd"),
	"spells": preload("res://tools/alloy/cx_creation_spells.gd"),
	"domains": preload("res://tools/alloy/cx_creation_domains.gd"),
	"school": preload("res://tools/alloy/cx_creation_school.gd"),
	"associate": preload("res://tools/alloy/cx_creation_associate.gd"),
	"summary": preload("res://tools/alloy/cx_level_summary.gd")
}
var alloy_owner
var text
var catalog
var modal_order
var panes: Dictionary={}
var scope: Array=[]
var ticket: Array=[]
var stage:=""
var serial:=0
var wanted:=false
var closed:=false
var source_title_reader: Callable
func configure(owner, base_text, base_catalog, order) -> void:
	if closed or alloy_owner != null: return
	alloy_owner = owner
	text = base_text
	catalog = base_catalog
	modal_order = order
func configure_title_reader(reader: Callable) -> void:
	source_title_reader=reader
# CX has a single-line title hook on this panel. Use the same
# transaction and class-name resolver as the stock level-up flow.
func level_caption(value: Array,caption: String) -> String:
	if not owns(value) or not TITLE_STAGES.has(stage) or not source_title_reader.is_valid(): return caption
	var payload: Dictionary = source_title_reader.call(value)
	if not payload.get("ready",false): return caption
	var result := TitleContext.compose(payload.parts,payload.classes,caption,payload.tables,payload.text)
	return result.text if result.ready else caption

# 8e36d0 and 9c69a0 activate an ordinary panel. Its own child
# window can still require a modal lease.
func level_panel_only(key: String,pane) -> bool:
	return key in ["attributes","spells","domains","school","associate"] and panes.get(key) == pane

func bind_modal(key: String,pane) -> void:
	if level_panel_only(key,pane):
		if key in ["spells","associate"]:
			pane.popup.set_modal_owner(modal_order,"other")
		return
	#837dc0:Class ModalActivate;838950:Summary ModalActivate.
	#8e36d0:Attributes uses CGuiPanel::Activate, not the modal array.
	#9c3040 and SkillsOK9c8d10's Feats handoff activate these modally too.
	if key not in ["class","skills","feats","summary"]:return
	pane.set_modal_owner(modal_order,"other")
func alloy_dialog():
	if closed or alloy_owner == null or not wanted or not ALLOY_PAGES.has(stage): return null
	var pane = panes.get(stage)
	return pane if is_instance_valid(pane) and pane.is_current() else null

func alloy_notice():
	var pane = alloy_dialog()
	return pane.level_notice() if pane != null and stage in ["feats","spells","associate"] else null

func ensure_pane(key: String):
	if panes.has(key):return panes[key]
	if closed or alloy_owner == null: return null
	if not ALLOY_PAGES.has(key):
		unavailable.emit(key, "Unknown Alloy Level Up page: " + key, ticket.duplicate())
		return null
	var pane = ALLOY_PAGES[key].new()
	match key:
		"class": pane.finished.connect(class_result)
		"attributes":
			pane.finished.connect(attributes_result)
			pane.action_requested.connect(attributes_action)
		"skills","feats","spells":
			pane.finished.connect(middle_result.bind(key))
			pane.action_requested.connect(middle_action.bind(key))
		"summary":
			pane.submit_requested.connect(summary_submit)
			pane.cancelled.connect(summary_cancel)
		"associate":
			pane.finished.connect(child_result.bind(key))
			pane.action_requested.connect(associate_action)
		"domains","school":
			pane.finished.connect(child_result.bind(key))
			pane.recommendation_requested.connect(post_recommendation.bind(key))
	add_child(pane)
	panes[key] = pane
	pane.setup(alloy_owner,self,text,catalog)
	pane.configure_level(key)
	bind_modal(key,pane)
	return pane
func start_stage(key: String,identity: Array):
	if closed or alloy_owner==null:return null
	dismiss_children();scope=identity.duplicate();serial+=1;ticket=scope+[serial,key];stage=key;wanted=true
	return ensure_pane(key)
func present_class(model: Dictionary,recommended: bool,active_text,identity: Array) -> void:
	var pane=start_stage("class",identity)
	if pane==null:return
	pane.set_context(model,recommended,active_text,ticket)
	pane.open_choice()
func present_waiting(active_text,identity: Array,message: String) -> void:
	present_class({"ready":false,"entries":[],"recommended":{}},false,active_text,identity)
	if panes.has("class"):panes["class"].set_waiting(message)
func class_selection(id: int) -> void:
	if closed or not wanted or stage!="class" or not panes.has("class"):return
	var pane=panes["class"]
	for index in pane.state.entries.size():
		if int(pane.state.entries[index].id)==id:pane.state.select_index(index);pane.refresh();return
func class_selection_id() -> int:
	return int(panes["class"].state.selected_class()) if not closed and wanted and stage=="class" and panes.has("class") and panes["class"].wanted else -1
func prepare_class(message: String,identity: Array) -> void:
	if closed or not wanted or stage!="class" or scope!=identity or not panes.has("class"):return
	var pane=panes["class"];pane.set_waiting(message)
	if not pane.wanted: pane.open_choice()
func class_problem(message: String,identity: Array) -> void:
	if closed or not wanted or stage!="class" or scope!=identity or not panes.has("class"):return
	panes["class"].set_problem(message)
func present_attributes(model: Dictionary,recommended: bool,active_text,identity: Array) -> void:
	var pane=start_stage("attributes",identity)
	if pane==null:return
	pane.set_context(model,recommended,active_text,ticket)
	pane.open_choice()
func update_attributes(model: Dictionary,identity: Array) -> void:
	if closed or not wanted or stage!="attributes" or scope!=identity:return
	panes.attributes.update_model(model)
func recommendation_busy(key: String,value: bool,message: String="") -> void:
	if closed or not wanted or stage!=key or key not in ["attributes","skills","feats","spells","domains","school"] or not panes.has(key):return
	panes[key].set_busy(value,message)
func present_middle(key: String,model: Dictionary,recommended: bool,active_text,identity: Array) -> void:
	if key not in ["skills","feats","spells"]:return
	var pane=start_stage(key,identity)
	if pane==null:return
	pane.set_context(model,recommended,active_text,ticket)
	pane.open_choice()
func update_middle(key: String,model: Dictionary,identity: Array) -> void:
	if closed or not wanted or stage!=key or scope!=identity or key not in ["skills","feats","spells"]:return
	panes[key].update_model(model)
func middle_action(operation: String,index: int,value: Array,key: String) -> void:
	if owns(value) and stage==key:action_requested.emit(stage,operation,index,value.duplicate())
func middle_result(allow: bool,value: Array,key: String) -> void:
	if not owns(value) or stage!=key:return
	if allow:accepted.emit(stage,-1,value.duplicate())
	else:cancelled.emit(value.duplicate())
func present_child(key: String,model: Dictionary,recommended: bool,active_text,identity: Array) -> void:
	if key not in ["domains","school","associate"]:return
	var pane=start_stage(key,identity)
	if pane==null:return
	#9c69a0 activates these post-feat children through CGuiPanel::Activate;
	# they do not receive a fabricated modal-array registration here.
	if key == "associate": pane.set_context(model,active_text,ticket)
	else: pane.set_context(model,recommended,active_text,ticket)
	pane.open_choice()
func child_result(allow: bool,result: Variant,value: Array,key: String) -> void:
	if not owns(value) or stage!=key:return
	if allow:child_accepted.emit(key,result,value.duplicate())
	else:cancelled.emit(value.duplicate())
func associate_action(operation: String,value: Dictionary,identity: Array) -> void:
	if owns(identity) and stage=="associate":child_action_requested.emit(stage,operation,value,identity.duplicate())
func post_recommendation(value: Array,key: String) -> void:
	if owns(value) and stage==key:action_requested.emit(key,"recommend",-1,value.duplicate())
func begin_post_recommendation(key: String,value: Array) -> bool:
	if not owns(value) or stage!=key or key not in ["domains","school"] or not panes.has(key):return false
	var pane=panes[key]
	return pane.scope==value and pane.begin_recommendation()
func apply_post_recommendation(key: String,result: Dictionary,value: Array) -> Dictionary:
	if not owns(value) or stage!=key or key not in ["domains","school"] or not panes.has(key):return {"ready":false,"reason":"The recommendation pane retired."}
	var pane=panes[key]
	if pane.scope!=value:return {"ready":false,"reason":"The recommendation pane changed."}
	return pane.apply_recommendation(result)
func present_summary(content: String,ready: bool,identity: Array) -> void:
	var pane=start_stage("summary",identity)
	if pane==null:return
	pane.set_context(content,ticket,ready)
	pane.open_choice()
func owns(value: Array) -> bool:return not closed and wanted and not ticket.is_empty() and ticket==value
func class_result(allow: bool,id: int,value: Array) -> void:
	if not owns(value) or stage!="class":return
	if allow:accepted.emit(stage,id,value.duplicate())
	else:cancelled.emit(value.duplicate())
func attributes_action(operation: String,index: int,value: Array) -> void:
	if owns(value) and stage=="attributes":action_requested.emit(stage,operation,index,value.duplicate())
func attributes_result(allow: bool,value: Array) -> void:
	if not owns(value) or stage!="attributes":return
	if allow:accepted.emit(stage,-1,value.duplicate())
	else:cancelled.emit(value.duplicate())
func summary_submit(value: Array) -> void:
	if owns(value) and stage=="summary":submit_requested.emit(value.duplicate())
func summary_cancel(value: Array) -> void:
	if owns(value) and stage=="summary":cancelled.emit(value.duplicate())
func dismiss_children() -> void:
	for pane in panes.values():pane.dismiss()
func dismiss() -> void:
	dismiss_children();wanted=false;ticket=[];scope=[];stage="";serial+=1
func close() -> void:
	if closed:return
	dismiss();closed=true
	for pane in panes.values():pane.close()
	alloy_owner=null
	panes.clear();source_title_reader=Callable();text=null;catalog=null;modal_order=null
func _exit_tree() -> void:close()
