extends Node
# CG_MAIN child coordinator, with no BIC writer or network side effects.
# Draft owners validate and commit choices. The tail receives appearance and information tickets.
signal child_requested(tag: String,ticket: Array)
signal command_requested(operation: String,scope: Array)
signal finished(cancelled: bool,scope: Array)
signal status_dismissed(status: String,scope: Array)
const Flow=preload("res://systems/native_data/creation_main_state.gd")
var flow:=Flow.new()
var main
var alloy_creator
var portrait
var gender
var gender_scope: Array=[]
var current_gender:=0
var gender_commit:=Callable()
var gender_applying:=false
var race
var race_scope: Array=[]
var race_values: Array=[]
var current_race:=-1
var current_subrace:=""
var race_recommended:=true
var race_text
var race_text_revision:=-1
var race_commit:=Callable()
var race_applying:=false
var class_chooser
var class_scope: Array=[]
var class_values: Dictionary={}
var class_choices_provider := Callable()
var class_recommended:=true
var class_text
var class_text_revision:=-1
var class_commit:=Callable()
var class_applying:=false
var alignment
var alignment_scope: Array=[]
var alignment_context: Dictionary={}
var alignment_recommended:=true
var alignment_text
var alignment_text_revision:=-1
var alignment_commit:=Callable()
var alignment_applying:=false
var attributes
var attributes_scope: Array=[]
var attributes_context: Dictionary={}
var attributes_recommended:=true
var attributes_text
var attributes_text_revision:=-1
var attributes_edit:=Callable()
var attributes_commit:=Callable()
var attributes_applying:=false
var packages
var packages_scope: Array=[]
var packages_context: Dictionary={}
var packages_recommended:=true
var packages_text
var packages_text_revision:=-1
var packages_enter:=Callable()
var packages_commit:=Callable()
var packages_applying:=false
var skills
var skills_scope: Array=[]
var skills_context: Dictionary={}
var skills_recommended:=true
var skills_text
var skills_text_revision:=-1
var skills_edit:=Callable()
var skills_commit:=Callable()
var skills_applying:=false
var feats
var feats_scope: Array=[]
var feats_context: Dictionary={}
var feats_recommended:=true
var feats_text
var feats_text_revision:=-1
var feats_edit:=Callable()
var feats_commit:=Callable()
var feats_applying:=false
var school
var school_scope: Array=[]
var school_context: Dictionary={}
var school_recommended:=true
var school_text
var school_text_revision:=-1
var school_commit:=Callable()
var school_applying:=false
var domains
var domains_scope: Array=[]
var domains_context: Dictionary={}
var domains_signature: Array=[]
var domains_recommended:=true
var domains_text
var domains_text_revision:=-1
var domains_commit:=Callable()
var domains_applying:=false
var spells
var spells_scope: Array=[]
var spells_context: Dictionary={}
var spells_recommended:=true
var spells_text
var spells_text_revision:=-1
var spells_enter:=Callable()
var spells_edit:=Callable()
var spells_commit:=Callable()
var spells_applying:=false
var associate
var associate_scope: Array=[]
var associate_context: Dictionary={}
var associate_text
var associate_action:=Callable()
var associate_commit:=Callable()
var associate_applying:=false
var post_scope: Array=[]
var post_continue:=Callable()
var post_applying:=false
var post_code:=0x8010
var post_pending_emitted:=false
var scope: Array=[]
var context: Dictionary={}
var classes: Array=[]
var portrait_values: Array=[]
var portrait_scope: Array=[]
var current_portrait:=""
var portrait_catalog
var portrait_commit:=Callable()
var child:=""
var ticket: Array=[]
var serial:=0
var generation:=0
var wanted:=false
var closed:=false
var summary_scope: Array=[]
var summary_provider:=Callable()
var summary_model: Dictionary={}
var phase:="editing"
var phase_status:=""
var phase_revision:=0
func set_phase(value: String,message: String) -> void:
	if closed or phase==value and phase_status==message:return
	phase=value;phase_status=message;phase_revision+=1
	if is_instance_valid(main):main.retire_input()
	refresh()
func phase_available(tag: String) -> bool:
	if phase=="waiting":return false
	return phase!="preparing" or tag=="cancelbutton"
func dismiss_status(value_scope: Array) -> void:
	if closed or not wanted or not child.is_empty() or phase!="editing" or value_scope!=scope+[generation,phase_revision]:return
	var message:=phase_status;var identity:=scope.duplicate()
	phase_status="";phase_revision+=1
	status_dismissed.emit(message,identity)
func stage_draft(value_scope: Array,rule_context: Dictionary,active_classes: Array) -> void:
	if closed: return
	dismiss(); scope=value_scope.duplicate(); context=rule_context.duplicate(); classes=active_classes; flow.initialize(); refresh()
func bind_summary(value_scope: Array,provider: Callable) -> bool:
	if closed or not scope.is_empty() and value_scope!=scope: return false
	clear_summary(); summary_scope=value_scope.duplicate(); summary_provider=provider; refresh(); return true
func clear_summary() -> void:
	summary_scope=[]; summary_provider=Callable(); summary_model={}
func pull_summary() -> void:
	if closed or summary_scope!=scope or not summary_provider.is_valid(): return
	var identity:=scope.duplicate(); var epoch:=generation; var provider:=summary_provider
	var value: Variant=provider.call(identity,flow.summary_mask,main.text_owner.raw({"strRef":61826}))
	if closed or epoch!=generation or scope!=identity or summary_scope!=identity or provider!=summary_provider: return
	summary_model=value if value is Dictionary and value.get("scope",[])==identity else {}
func configure(text,base_catalog) -> void:
	if not is_instance_valid(alloy_creator) or alloy_creator.source_frontend != self:
		push_error("Character creation requires its active Alloy owner.")
		return
	main=load("res://tools/alloy/cx_creation_main.gd").new()
	add_child(main)
	main.setup(alloy_creator,self,text,base_catalog)
	main.action_requested.connect(main_action)
	gender=load("res://tools/alloy/cx_creation_gender.gd").new()
	add_child(gender)
	gender.setup(alloy_creator,self,text,base_catalog)
	gender.finished.connect(gender_result)
	race=load("res://tools/alloy/cx_creation_race.gd").new()
	add_child(race)
	race.setup(alloy_creator,self,text,base_catalog)
	var editor=load("res://tools/alloy/cx_creation_subrace.gd").new()
	add_child(editor)
	editor.setup(alloy_creator,self,text,base_catalog)
	race.subrace=editor
	race.finished.connect(race_result)
	class_chooser=load("res://tools/alloy/cx_creation_class.gd").new()
	add_child(class_chooser)
	class_chooser.setup(alloy_creator,self,text,base_catalog)
	class_chooser.finished.connect(class_result)
	alignment=load("res://tools/alloy/cx_creation_alignment.gd").new()
	add_child(alignment)
	alignment.setup(alloy_creator,self,text,base_catalog)
	alignment.finished.connect(alignment_result)
	attributes=load("res://tools/alloy/cx_creation_attributes.gd").new()
	add_child(attributes)
	attributes.setup(alloy_creator,self,text,base_catalog)
	attributes.action_requested.connect(attributes_action)
	attributes.finished.connect(attributes_result)
	packages=load("res://tools/alloy/cx_creation_packages.gd").new()
	add_child(packages)
	packages.setup(alloy_creator,self,text,base_catalog)
	packages.finished.connect(packages_result)
	skills=load("res://tools/alloy/cx_creation_skills.gd").new()
	add_child(skills)
	skills.setup(alloy_creator,self,text,base_catalog)
	skills.action_requested.connect(skills_action)
	skills.finished.connect(skills_result)
	feats=load("res://tools/alloy/cx_creation_feats.gd").new()
	add_child(feats)
	feats.setup(alloy_creator,self,text,base_catalog)
	feats.action_requested.connect(feats_action)
	feats.finished.connect(feats_result)
	school=load("res://tools/alloy/cx_creation_school.gd").new()
	add_child(school)
	school.setup(alloy_creator,self,text,base_catalog)
	school.finished.connect(school_result)
	domains=load("res://tools/alloy/cx_creation_domains.gd").new()
	add_child(domains)
	domains.setup(alloy_creator,self,text,base_catalog)
	domains.finished.connect(domains_result)
	spells=load("res://tools/alloy/cx_creation_spells.gd").new()
	add_child(spells)
	spells.setup(alloy_creator,self,text,base_catalog)
	spells.action_requested.connect(spells_action)
	spells.finished.connect(spells_result)
	associate=load("res://tools/alloy/cx_creation_associate.gd").new()
	add_child(associate)
	associate.setup(alloy_creator,self,text,base_catalog)
	associate.action_requested.connect(associate_action_requested)
	associate.finished.connect(associate_result)
	portrait=load("res://tools/alloy/cx_creation_portrait.gd").new()
	add_child(portrait)
	portrait.setup(alloy_creator,self,text,base_catalog)
	portrait.finished.connect(portrait_result)
func open_gender() -> void:
	gender.open_choice()

func bind_gender(value_scope: Array,current: int,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var changed: bool=gender_scope!=value_scope or current_gender!=current or gender_commit!=commit
	gender_scope=value_scope.duplicate();current_gender=current;gender_commit=commit
	if changed and not gender_applying and child=="genderbutton" and scope==gender_scope:
		serial+=1;ticket=scope+[serial,child];gender.set_context(current_gender,ticket);open_gender()
	return true
func open_race(bind: bool) -> void:
	if bind: race.set_context(race_values,current_race,current_subrace,race_recommended,race_text,ticket)
	race.open_choice()

func bind_races(value_scope: Array,values: Array,current: int,subrace_value: String,recommended: bool,active_text,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=race_scope!=value_scope or race_values!=values or current_race!=current or current_subrace!=subrace_value or race_recommended!=recommended or race_commit!=commit or race_text!=active_text or race_text_revision!=text_revision
	race_scope=value_scope.duplicate();race_values=values.duplicate(true);current_race=current;current_subrace=subrace_value;race_recommended=recommended;race_text=active_text;race_text_revision=text_revision;race_commit=commit
	if changed and not race_applying and child=="racebutton" and scope==race_scope:
		serial+=1;ticket=scope+[serial,child];open_race(true)
	return true
func open_portrait(bind: bool) -> void:
	if bind: portrait.set_context(portrait_values,current_portrait,ticket,portrait_catalog)
	portrait.open_choice()

func bind_portraits(value_scope: Array,values: Array,current: String,catalog,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope: return false
	portrait_scope=value_scope.duplicate(); portrait_values=values.duplicate(); current_portrait=current; portrait_catalog=catalog; portrait_commit=commit
	if child=="portraitbutton" and scope==portrait_scope:
		# Keep the same logical child open, but invalidate all held clicks and
		# previous result tickets when its active catalog/choices are replaced.
		serial+=1; ticket=scope+[serial,child]; open_portrait(true)
	return true
func open_class(bind: bool) -> void:
	if bind: class_chooser.set_context(class_values,class_recommended,class_text,ticket)
	class_chooser.open_choice()

func bind_classes(value_scope: Array,values: Dictionary,recommended: bool,active_text,commit: Callable,choices: Callable=Callable()) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var active := not class_applying and child=="classbutton" and scope==value_scope
	var entries: Dictionary=choices.call() if active and choices.is_valid() else values
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=class_scope!=value_scope or class_values!=entries or class_recommended!=recommended or class_commit!=commit or class_text!=active_text or class_text_revision!=text_revision
	class_scope=value_scope.duplicate();class_choices_provider=choices;class_values=entries.duplicate(true)
	class_recommended=recommended;class_text=active_text;class_text_revision=text_revision;class_commit=commit
	if changed and active:
		serial+=1;ticket=scope+[serial,child];open_class(true)
	return true
func begin(value_scope: Array,rule_context: Dictionary,active_classes: Array) -> void:
	if closed: return
	if value_scope!=scope: clear_summary()
	generation+=1; retire_child(); scope=value_scope.duplicate(); context=rule_context.duplicate(); classes=active_classes; phase="editing";phase_status="";phase_revision+=1;flow.initialize(); wanted=true
	refresh()
	if int(context.get("customizeMode",0))!=0: open_child("portraitbutton")
func bind_alignment(value_scope: Array,values: Dictionary,recommended: bool,active_text,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=alignment_scope!=value_scope or alignment_context!=values or alignment_recommended!=recommended or alignment_commit!=commit or alignment_text!=active_text or alignment_text_revision!=text_revision
	alignment_scope=value_scope.duplicate();alignment_context=values.duplicate(true);alignment_recommended=recommended;alignment_text=active_text;alignment_text_revision=text_revision;alignment_commit=commit
	if changed and not alignment_applying and child=="alignbutton" and scope==alignment_scope:
		serial+=1;ticket=scope+[serial,child];open_alignment()
	return true
func open_alignment(bind:=true) -> void:
	if bind:
		alignment.set_context(alignment_context.data,int(alignment_context.classId),int(alignment_context.goodEvil),int(alignment_context.lawChaos),alignment_recommended,alignment_text,ticket)
	alignment.open_choice()
func main_action(tag: String,value_scope: Array) -> void:
	if closed or not wanted or not child.is_empty() or value_scope!=scope or not phase_available(tag): return
	if tag=="cancelbutton": finish(true); return
	if tag=="resetbutton":
		serial+=1; flow.reset(); dispatch(); refresh(); return
	if tag=="playbutton": command_requested.emit("finish",scope.duplicate()); return
	open_child(tag)
func bind_attributes(value_scope: Array,values: Dictionary,recommended: bool,active_text,edit: Callable,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=attributes_scope!=value_scope or attributes_context!=values or attributes_recommended!=recommended or attributes_text!=active_text or attributes_text_revision!=text_revision or attributes_edit!=edit or attributes_commit!=commit
	attributes_scope=value_scope.duplicate();attributes_context=values.duplicate(true);attributes_recommended=recommended;attributes_text=active_text;attributes_text_revision=text_revision;attributes_edit=edit;attributes_commit=commit
	if changed and not attributes_applying and child=="abilitiesbutton" and scope==attributes_scope:
		serial+=1;ticket=scope+[serial,child];open_attributes()
	return true
func open_attributes(bind:=true) -> void:
	if bind: attributes.set_context(attributes_context,attributes_recommended,attributes_text,ticket)
	attributes.open_choice()
func bind_packages(value_scope: Array,values: Dictionary,recommended: bool,active_text,enter: Callable,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=packages_scope!=value_scope or packages_context!=values or packages_recommended!=recommended or packages_text!=active_text or packages_text_revision!=text_revision or packages_enter!=enter or packages_commit!=commit
	packages_scope=value_scope.duplicate();packages_context=values.duplicate(true);packages_recommended=recommended;packages_text=active_text;packages_text_revision=text_revision;packages_enter=enter;packages_commit=commit
	if changed and not packages_applying and child=="packagesbutton" and scope==packages_scope:
		serial+=1;ticket=scope+[serial,child];open_packages()
	return true
func open_packages() -> void:
	packages.set_context(packages_context,packages_recommended,packages_text,ticket)
	packages.open_choice()
func bind_skills(value_scope: Array,values: Dictionary,recommended: bool,active_text,edit: Callable,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=skills_scope!=value_scope or skills_context!=values or skills_recommended!=recommended or skills_text!=active_text or skills_text_revision!=text_revision or skills_edit!=edit or skills_commit!=commit
	skills_scope=value_scope.duplicate();skills_context=values.duplicate(true);skills_recommended=recommended;skills_text=active_text;skills_text_revision=text_revision;skills_edit=edit;skills_commit=commit
	if changed and not skills_applying and child=="package-configuration" and scope==skills_scope:
		serial+=1;ticket=scope+[serial,child];open_skills()
	return true
func open_skills(bind:=true) -> void:
	if bind: skills.set_context(skills_context,skills_recommended,skills_text,ticket)
	skills.open_choice()
func bind_feats(value_scope: Array,values: Dictionary,recommended: bool,active_text,edit: Callable,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=feats_scope!=value_scope or feats_context!=values or feats_recommended!=recommended or feats_text!=active_text or feats_text_revision!=text_revision or feats_edit!=edit or feats_commit!=commit
	feats_scope=value_scope.duplicate();feats_context=values.duplicate(true);feats_recommended=recommended;feats_text=active_text;feats_text_revision=text_revision;feats_edit=edit;feats_commit=commit
	if changed and not feats_applying and child=="package-feats" and scope==feats_scope:
		serial+=1;ticket=scope+[serial,child];open_feats()
	return true
func open_feats(bind:=true) -> void:
	if bind: feats.set_context(feats_context,feats_recommended,feats_text,ticket)
	feats.open_choice()
func bind_school(value_scope: Array,values: Dictionary,recommended: bool,active_text,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var preserve: bool=school_scope==value_scope and school_context==values
	var changed: bool=not preserve or school_recommended!=recommended or school_text!=active_text or school_text_revision!=text_revision or school_commit!=commit
	school_scope=value_scope.duplicate();school_context=values.duplicate(true);school_recommended=recommended;school_text=active_text;school_text_revision=text_revision;school_commit=commit
	if changed and not school_applying and child=="package-school" and scope==school_scope:
		serial+=1;ticket=scope+[serial,child];open_school(preserve)
	return true
func open_school(preserve:=false,bind:=true) -> void:
	if bind: school.set_context(school_context,school_recommended,school_text,ticket,preserve)
	school.open_choice()
func bind_domains(value_scope: Array,values: Dictionary,recommended: bool,active_text,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var signature: Array=[values.get("ready",false),values.get("recommended",[])]
	for entry in values.get("entries",[]):signature.append([entry.id,entry.title,entry.description,entry.icon,entry.grantedFeat])
	var preserve: bool=domains_scope==value_scope and domains_signature==signature
	var changed: bool=not preserve or domains_context!=values or domains_recommended!=recommended or domains_text!=active_text or domains_text_revision!=text_revision or domains_commit!=commit
	domains_scope=value_scope.duplicate();domains_signature=signature;domains_context=values.duplicate(true);domains_recommended=recommended;domains_text=active_text;domains_text_revision=text_revision;domains_commit=commit
	if changed and not domains_applying and child=="package-domains" and scope==domains_scope:
		serial+=1;ticket=scope+[serial,child];open_domains(preserve)
	return true
func open_domains(preserve:=false,bind:=true) -> void:
	if bind: domains.set_context(domains_context,domains_recommended,domains_text,ticket,preserve)
	domains.open_choice()
func bind_spells(value_scope: Array,values: Dictionary,recommended: bool,active_text,enter: Callable,edit: Callable,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var text_revision: int=int(active_text.revision) if active_text!=null else -1
	var changed: bool=spells_scope!=value_scope or spells_context!=values or spells_recommended!=recommended or spells_text!=active_text or spells_text_revision!=text_revision or spells_enter!=enter or spells_edit!=edit or spells_commit!=commit
	spells_scope=value_scope.duplicate();spells_context=values.duplicate(true);spells_recommended=recommended;spells_text=active_text;spells_text_revision=text_revision;spells_enter=enter;spells_edit=edit;spells_commit=commit
	if changed and not spells_applying and child=="package-spells" and scope==spells_scope:
		serial+=1;ticket=scope+[serial,child];show_spells()
	return true
func show_spells(bind:=true) -> void:
	if bind: spells.set_context(spells_context,spells_recommended,spells_text,ticket)
	spells.open_choice()
func open_spells() -> void:
	var identity:=ticket.duplicate();spells_context={"ready":false};show_spells()
	spells_applying=true;var result: Variant=await spells_enter.call(scope.duplicate(),identity)
	if not owns(identity):return
	spells_applying=false
	if result is Dictionary:spells_context=result.duplicate(true)
	show_spells()
func bind_post(value_scope: Array,callback: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	post_scope=value_scope.duplicate();post_continue=callback
	if child=="package-post-skills" and scope==post_scope and not post_applying:route_post(ticket.duplicate())
	return true
func route_post(value_ticket: Array) -> void:
	# Dispatch can refresh the owning draft, whose binding publishes back into
	# this frontend. Keep the continuation held through dispatch/child transfer,
	# not just through the source getter, so that publication cannot re-enter it.
	if post_applying:return
	post_applying=true
	route_post_step(value_ticket)
	post_applying=false
func route_post_step(value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-post-skills" or not post_continue.is_valid():return
	var result: Variant=post_continue.call(scope.duplicate(),post_code)
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("ready",false):
		if not post_pending_emitted:post_pending_emitted=true;child_requested.emit("package-post-skills",value_ticket.duplicate())
		return
	# Original9c69a0 deactivates the current child (delivering its callback)
	# before transferring the same callback pair to the next modal. Thus800e
	# marks Package complete behind School; Cancel3 later reverses that state.
	if result.get("code")!=null:
		context.paladinRuleDefault=Flow.paladin_rule_default(classes);flow.result(int(result.code),context);dispatch()
		if not owns(value_ticket):return
	var next: String=str(result.get("next",""));retire_child()
	if not next.is_empty():open_child(next)
	refresh()
func bind_associate(value_scope: Array,value: Dictionary,active_text,action: Callable,commit: Callable) -> bool:
	if closed or (wanted or not summary_scope.is_empty()) and value_scope!=scope:return false
	var changed: bool=associate_scope!=value_scope or associate_context!=value or associate_text!=active_text
	if child=="package-associate" and associate_scope==value_scope and associate_context.get("choices")==value.get("choices") and associate_context.get("storedType")==value.get("storedType") and associate.state.current_name==value.get("name") and associate_text==active_text:changed=false
	associate_scope=value_scope.duplicate();associate_context=value.duplicate(true);associate_text=active_text;associate_action=action;associate_commit=commit
	if changed and not associate_applying and child=="package-associate" and scope==associate_scope:
		serial+=1
		ticket=scope+[serial,child]
		open_associate()
	return true
func open_associate(bind:=true) -> void:
	if bind: associate.set_context(associate_context,associate_text,ticket)
	associate.open_choice()
func associate_action_requested(operation: String,value: Dictionary,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-associate" or not associate_action.is_valid():return
	associate_applying=true;associate_action.call(operation,value,scope.duplicate(),value_ticket.duplicate());associate_applying=false
func associate_result(accepted: bool,value: Dictionary,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-associate" or not associate_commit.is_valid():return
	associate_applying=true;var result: Variant=associate_commit.call(accepted,value,scope.duplicate());associate_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false):open_associate(false);return
	if not accepted:accept_child(value_ticket,3)
	else:retire_child();open_child(str(result.next),int(result.code))
func alloy_dialog():
	if closed or not is_instance_valid(alloy_creator):return null
	match child:
		"":return main
		"genderbutton":return gender
		"racebutton":return race.subrace if race.subrace.wanted else race
		"portraitbutton":return portrait
		"classbutton":return class_chooser
		"alignbutton":return alignment
		"abilitiesbutton":return attributes
		"packagesbutton":return packages
		"package-configuration":return skills
		"package-feats":return feats
		"package-domains":return domains
		"package-school":return school
		"package-spells":return spells
		"package-associate":return associate
		"customizebutton","appearance":
			var tail=alloy_creator.tail
			if is_instance_valid(tail):
				if tail.stage in ["preparing","appearance"]:return tail.appearance
				if tail.stage=="information":return tail.information
	return null

func open_child(tag: String,code: int=0x8010) -> void:
	if closed or not wanted: return
	# Configure changes the package and resets ranks while its own panel
	# still owns the draft. Publish Skills from that result before admission.
	if tag=="package-configuration": alloy_creator.bind_source_skills()
	if tag=="package-school": alloy_creator.bind_source_school()
	if tag=="package-associate": alloy_creator.bind_source_associate()
	if tag=="package-domains": alloy_creator.bind_source_domains()
	serial+=1; child=tag; ticket=scope+[serial,tag]; main.dismiss()
	if tag=="portraitbutton" and scope==portrait_scope and portrait_catalog!=null:
		open_portrait(true)
	elif tag=="genderbutton" and scope==gender_scope and gender_commit.is_valid():
		gender.set_context(current_gender,ticket);open_gender()
	elif tag=="racebutton" and scope==race_scope and race_commit.is_valid():
		open_race(true)
	elif tag=="classbutton" and scope==class_scope and class_commit.is_valid():
		if class_choices_provider.is_valid():class_values=class_choices_provider.call()
		open_class(true)
	elif tag=="alignbutton" and scope==alignment_scope and alignment_commit.is_valid():open_alignment()
	elif tag=="abilitiesbutton" and scope==attributes_scope and attributes_commit.is_valid() and attributes_edit.is_valid():open_attributes()
	elif tag=="packagesbutton" and scope==packages_scope and packages_enter.is_valid() and packages_commit.is_valid():
		var identity:=ticket.duplicate();packages_applying=true;var entered: Variant=packages_enter.call(scope.duplicate());packages_applying=false
		if not owns(identity):return
		if not bool(entered):accept_child(identity,3);return
		open_packages()
	elif tag=="package-configuration" and scope==skills_scope and skills_edit.is_valid() and skills_commit.is_valid():open_skills()
	elif tag=="package-feats" and scope==feats_scope and feats_edit.is_valid() and feats_commit.is_valid():open_feats()
	elif tag=="package-school" and scope==school_scope and school_commit.is_valid():open_school()
	elif tag=="package-domains" and scope==domains_scope and domains_commit.is_valid():open_domains()
	elif tag=="package-spells" and scope==spells_scope and spells_enter.is_valid() and spells_edit.is_valid() and spells_commit.is_valid():open_spells()
	elif tag=="package-associate" and scope==associate_scope and associate_action.is_valid() and associate_commit.is_valid():open_associate()
	elif tag=="package-post-skills" and scope==post_scope and post_continue.is_valid():post_code=code;post_pending_emitted=false;route_post(ticket.duplicate())
	else: child_requested.emit(tag,ticket.duplicate())
func owns(value_ticket: Array) -> bool: return not closed and wanted and not child.is_empty() and ticket==value_ticket
func accept_child(value_ticket: Array,code: int) -> bool:
	if not owns(value_ticket): return false
	retire_child()
	context.paladinRuleDefault=Flow.paladin_rule_default(classes)
	flow.result(code,context); dispatch(); refresh(); return true
func portrait_result(accepted: bool,base: String,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="portraitbutton": return
	if accepted:
		if not portrait_values.has(base) or not portrait_commit.is_valid() or not bool(portrait_commit.call(base,scope.duplicate())):
			if owns(value_ticket): open_portrait(false)
			return
		# A commit callback can retire/rebind this frontend. Its return alone
		# must never validate a result belonging to the replacement draft.
		if not owns(value_ticket): return
		current_portrait=base
	accept_child(value_ticket,0x8009 if accepted else 2)
func gender_result(accepted: bool,selected: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="genderbutton":return
	if not accepted:accept_child(value_ticket,2);return
	if not gender_commit.is_valid():open_gender();return
	# A real commit refreshes this same draft. Its changed gender must not
	# reticket its own in-flight OK; independent replacements still retire it.
	gender_applying=true;var result: Variant=gender_commit.call(selected,scope.duplicate());gender_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false) or int(result.get("code",0)) not in [0x800d,0x8017]:open_gender();return
	current_gender=int(result.gender);accept_child(value_ticket,int(result.code))
func race_result(accepted: bool,selected: int,subrace_value: Variant,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="racebutton":return
	if not accepted:accept_child(value_ticket,2);return
	if not race_commit.is_valid():open_race(false);return
	race_applying=true;var result: Variant=race_commit.call(selected,subrace_value,scope.duplicate());race_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false) or int(result.get("code",0))!=0x800a:
		race.current_subrace=current_subrace;open_race(false);return
	current_race=int(result.race);current_subrace=str(result.subrace);accept_child(value_ticket,0x800a)
func dispatch() -> void:
	var value_scope:=scope.duplicate(); var source_generation:=generation
	for operation in flow.calls.duplicate():
		if closed or not wanted or scope!=value_scope or generation!=source_generation: return
		match str(operation):
			"portrait": open_child("portraitbutton")
			"appearance": open_child("appearance")
			"deactivate:2": finish(true)
			"delete": pass # Reusable native resources survive; scoped UI ownership does not.
			_: command_requested.emit(str(operation),value_scope.duplicate())
func class_result(accepted: bool,selected: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="classbutton":return
	if not accepted:accept_child(value_ticket,2);return
	if not class_commit.is_valid():open_class(false);return
	class_applying=true;var result: Variant=class_commit.call(selected,scope.duplicate());class_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false) or int(result.get("code",0))!=0x8004:open_class(false);return
	context.classBase=int(result.classId);accept_child(value_ticket,0x8004)
func alignment_result(accepted: bool,selected: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="alignbutton":return
	if not accepted:accept_child(value_ticket,2);return
	if not alignment_commit.is_valid():open_alignment(false);return
	alignment_applying=true;var result: Variant=alignment_commit.call(selected,scope.duplicate());alignment_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false) or int(result.get("code",0))!=0x8001:open_alignment(false);return
	accept_child(value_ticket,0x8001)
func refresh() -> void:
	if closed or not is_instance_valid(main): return
	# Loading and editing share the same CX draft. begin() publishes the
	# initial editing state after the bindings have all been supplied.
	if not wanted: return
	var enabled:=flow.enabled.duplicate(); enabled.cancel=true; enabled.reset=true
	if phase in ["preparing","waiting"]:
		for key in enabled:enabled[key]=false
		enabled.cancel=phase=="preparing"
	main.set_context(scope,enabled,flow.completed,flow.encouraged)
	pull_summary()
	main.visible=child.is_empty() and main.layout_ready
func attributes_action(operation: String,index: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="abilitiesbutton" or not attributes_edit.is_valid():return
	attributes_applying=true;var result: Variant=attributes_edit.call(operation,index,scope.duplicate());attributes_applying=false
	if not owns(value_ticket):return
	if result is Dictionary and result.get("ready",false):attributes.update_model(result)
func attributes_result(accepted: bool,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="abilitiesbutton":return
	if not accepted:accept_child(value_ticket,2);return
	if not attributes_commit.is_valid():open_attributes(false);return
	attributes_applying=true;var result: Variant=attributes_commit.call(scope.duplicate());attributes_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false) or int(result.get("code",0))!=0x8003:open_attributes(false);return
	accept_child(value_ticket,0x8003)
func packages_result(operation: String,selected: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="packagesbutton":return
	if operation=="cancel":
		if packages_commit.is_valid():await packages_commit.call("cancel",selected,scope.duplicate(),value_ticket.duplicate())
		if owns(value_ticket):accept_child(value_ticket,3)
		return
	if not packages_commit.is_valid():packages.set_busy(false);return
	packages_applying=true;var result: Variant=await packages_commit.call(operation,selected,scope.duplicate(),value_ticket.duplicate())
	if not owns(value_ticket):return
	packages_applying=false
	if not result is Dictionary or not result.get("accepted",false):
		serial+=1;ticket=scope+[serial,child];open_packages()
		if result is Dictionary:packages.set_operation_status(str(result.get("error",result.get("reason",""))))
		return
	if operation=="configure" and result.get("configure",false):
		# Original8e1ec0 transfers CG_MAIN's callback to the configuration modal
		# without marking Package complete. Skills owns this transferred child;
		# its remaining Feats/class-dependent continuations are still staged.
		retire_child();open_child("package-configuration")
	elif operation=="automatic" and int(result.get("code",0))==0x8008:accept_child(value_ticket,0x8008)
	else:packages.set_busy(false)
func skills_action(operation: String,id: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-configuration" or not skills_edit.is_valid():return
	var text_revision:=skills_text_revision
	if operation=="recommend":skills.set_busy(true)
	skills_applying=true;var result: Variant=await skills_edit.call(operation,id,scope.duplicate(),value_ticket.duplicate());skills_applying=false
	if not owns(value_ticket):return
	if text_revision!=skills_text_revision:
		serial+=1;ticket=scope+[serial,child];open_skills();return
	skills.set_busy(false)
	if result is Dictionary and result.get("ready",false):skills.update_model(result)
func skills_result(accepted: bool,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-configuration" or not skills_commit.is_valid():return
	skills_applying=true;var result: Variant=skills_commit.call(accepted,scope.duplicate());skills_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false):open_skills(false);return
	if not accepted:accept_child(value_ticket,3)
	else:
		# Skills transfers the Package callback to Feats or the post-Skills step.
		retire_child();open_child(str(result.next),int(result.get("code",0x8010)))
func feats_action(operation: String,id: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-feats" or not feats_edit.is_valid():return
	var text_revision:=feats_text_revision
	if operation=="recommend":feats.set_busy(true)
	feats_applying=true;var result: Variant=await feats_edit.call(operation,id,scope.duplicate(),value_ticket.duplicate());feats_applying=false
	if not owns(value_ticket):return
	if text_revision!=feats_text_revision:
		serial+=1;ticket=scope+[serial,child];open_feats();return
	feats.set_busy(false)
	if result is Dictionary:feats.update_model(result)
func feats_result(accepted: bool,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-feats" or not feats_commit.is_valid():return
	feats_applying=true;var result: Variant=feats_commit.call(accepted,scope.duplicate());feats_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false):open_feats(false);return
	if not accepted:accept_child(value_ticket,3)
	else:
		retire_child();open_child(str(result.next),int(result.code))
func school_result(accepted: bool,selected: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-school" or not school_commit.is_valid():return
	school_applying=true;var result: Variant=school_commit.call(accepted,selected,scope.duplicate());school_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false):open_school(false,false);return
	if not accepted:accept_child(value_ticket,3)
	else:retire_child();open_child(str(result.next),int(result.code))
func domains_result(accepted: bool,selected: Array,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-domains" or not domains_commit.is_valid():return
	domains_applying=true;var result: Variant=domains_commit.call(accepted,selected,scope.duplicate());domains_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false):open_domains(false,false);return
	if not accepted:accept_child(value_ticket,3)
	else:retire_child();open_child(str(result.next),int(result.code))
func spells_action(operation: String,id: int,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-spells" or not spells_edit.is_valid():return
	var text_revision:=spells_text_revision
	if operation=="recommend":spells.set_busy(true)
	spells_applying=true;var result: Variant=await spells_edit.call(operation,id,scope.duplicate(),value_ticket.duplicate())
	if not owns(value_ticket):return
	spells_applying=false
	if result is Dictionary:spells_context=result.duplicate(true)
	if text_revision!=spells_text_revision:
		serial+=1;ticket=scope+[serial,child];show_spells();return
	spells.set_busy(false)
	if result is Dictionary:spells.update_model(result)
func spells_result(accepted: bool,value_ticket: Array) -> void:
	if not owns(value_ticket) or child!="package-spells" or not spells_commit.is_valid():return
	spells_applying=true;var result: Variant=spells_commit.call(accepted,scope.duplicate());spells_applying=false
	if not owns(value_ticket):return
	if not result is Dictionary or not result.get("accepted",false):show_spells(false);return
	if not accepted:accept_child(value_ticket,3)
	else:retire_child();open_child(str(result.next),int(result.code))
func retire_child() -> void:
	serial+=1; child=""; ticket=[]
	packages_applying=false
	spells_applying=false
	if is_instance_valid(portrait): portrait.dismiss()
	if is_instance_valid(gender):gender.dismiss()
	if is_instance_valid(race):race.dismiss()
	if is_instance_valid(class_chooser):class_chooser.dismiss()
	if is_instance_valid(alignment):alignment.dismiss()
	if is_instance_valid(attributes):attributes.dismiss()
	if is_instance_valid(packages):packages.dismiss()
	if is_instance_valid(skills):skills.dismiss()
	if is_instance_valid(feats):feats.dismiss()
	if is_instance_valid(school):school.dismiss()
	if is_instance_valid(domains):domains.dismiss()
	if is_instance_valid(spells):spells.dismiss()
	if is_instance_valid(associate):associate.dismiss()
	if is_instance_valid(main): main.retire_input()
func finish(cancelled: bool) -> void:
	var old_scope:=scope.duplicate(); dismiss(); finished.emit(cancelled,old_scope)
func dismiss() -> void:
	generation+=1; wanted=false; retire_child()
	phase_status="";phase_revision+=1
	clear_summary()
	if is_instance_valid(main): main.dismiss()
func close() -> void:
	if closed: return
	dismiss(); closed=true
	if is_instance_valid(main): main.close()
	if is_instance_valid(portrait): portrait.close()
	if is_instance_valid(gender):gender.close()
	if is_instance_valid(race):race.close()
	if is_instance_valid(class_chooser):class_chooser.close()
	if is_instance_valid(alignment):alignment.close()
	if is_instance_valid(attributes):attributes.close()
	if is_instance_valid(packages):packages.close()
	if is_instance_valid(skills):skills.close()
	if is_instance_valid(feats):feats.close()
	if is_instance_valid(school):school.close()
	if is_instance_valid(domains):domains.close()
	if is_instance_valid(spells):spells.close()
	if is_instance_valid(associate):associate.close()
	associate_action=Callable();associate_commit=Callable();associate_scope=[];associate_context={};associate_text=null
	spells_enter=Callable();spells_edit=Callable();spells_commit=Callable();spells_scope=[];spells_context={};spells_text=null
	domains_commit=Callable();domains_scope=[];domains_context={};domains_signature=[];domains_text=null
	school_commit=Callable();school_scope=[];school_context={};school_text=null;post_continue=Callable();post_scope=[]
	feats_edit=Callable();feats_commit=Callable();feats_scope=[];feats_context={};feats_text=null
	skills_edit=Callable();skills_commit=Callable();skills_scope=[];skills_context={};skills_text=null
	packages_enter=Callable();packages_commit=Callable();packages_scope=[];packages_context={};packages_text=null
	attributes_edit=Callable();attributes_commit=Callable();attributes_scope=[];attributes_context={};attributes_text=null
	alignment_commit=Callable();alignment_scope=[];alignment_context={};alignment_text=null
	class_commit=Callable();class_scope=[];class_values={};class_text=null
	race_commit=Callable();race_scope=[];race_values=[];race_text=null
	gender_commit=Callable();gender_scope=[]
	portrait_commit=Callable(); portrait_catalog=null; classes=[]
func _exit_tree() -> void: close()
