extends Node
# Source model geometry over the existing received party/action owner.
const Assets=preload("res://systems/native_data/asset_service.gd")
const Plan=preload("res://systems/native_data/party_bar_layout.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const Status=preload("res://systems/native_status_bar.gd")
const Bar=preload("res://systems/native_scrollbar.gd")
const Locator=preload("res://systems/native_party_locator.gd")
const Bearing=preload("res://systems/native_data/party_locator.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
const GuiIcons=preload("res://systems/native_item_icons.gd")
# Keep the normal scroll capture and repeat policy. A native rail or
# thumb hit is the only way this input-only control receives a press.
class AlloyRail extends Bar:
	func _has_point(local: Vector2) -> bool:
		return alloy_hit(local) in ["scrollbar_simple","scrollbar_simple:thumb"]

var panel
var frame
var text_owner
var assets
var models: Dictionary={}
var jobs: Dictionary={}
var definition: Dictionary={}
var requested:=false
var layout_ready:=false
var closed:=false
var failure:=""
var stage: Control
var member_bar
var last_bar_height:=-1.0
var rail_length:=0.0
var leader: TextureRect
var locator_context: Callable
var static_art_keys: Array[String]=[]
var layout_models: Array=[]
var dialog_fonts
var dialog_options
var dialog_font := Plan.FONT
var pending_dialog_font := Plan.FONT
func configure(target,catalog,cache_path: String,text,painter,font_options=null,font_owner=null) -> void:
	panel=target; panel.native_skin=self; frame=painter; text_owner=text
	if panel.alloy_party:
		set_process(false)
	else:
		assets=Assets.new(); add_child(assets); assets.configure(catalog); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(prepared)
		dialog_fonts=font_owner if is_instance_valid(font_owner) else frame.fonts
		dialog_fonts.loaded.connect(font_loaded)
	dialog_options=font_options
	if is_instance_valid(dialog_options):
		dialog_options.settings_changed.connect(apply_dialog_preferences)
		apply_dialog_preferences(dialog_options.values)
	if not panel.alloy_party: request_models()
func apply_dialog_preferences(values: Dictionary) -> void:
	var requested_font := DialogFont.font_name(bool(values.get(DialogFont.KEY,DialogFont.DEFAULT)))
	if requested_font == pending_dialog_font: return
	pending_dialog_font=requested_font
	if panel.alloy_party:
		dialog_font=requested_font
		return
	dialog_fonts.request(pending_dialog_font)
	if dialog_fonts.fonts.has(pending_dialog_font): font_loaded(pending_dialog_font)
func request_models() -> void:
	if requested or closed or panel.alloy_party:return
	requested=true
	layout_models=Plan.resources(panel.alloy_party)
	for name in layout_models:
		var id: int=assets.request(name,2002,"actor-model" if name in ["scrollbar_simple","pb_mbr_pos"] else "mdl-original")
		if id<0:failure=str(assets.failure);return
		jobs[id]=name
	for name in ["pnl_party_bar","pb_pnl_member","pb_nametag","ctl_party_leader"]:
		static_art_keys.append(frame.art.request_model(name,""))
	for name in ["ctl_btn_pb_lvlup"]+Plan.ACTIONS.values().map(func(row):return str(row[0])):
		for clip in ["up","hilite","down"]:static_art_keys.append(frame.art.request_model(str(name),clip))
func _process(_delta: float) -> void:
	if layout_ready:
		if not closed and panel.visible:
			var began:=Timing.begin(); update_locators(); Timing.finish("hud_party_locators_ms",began)
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var name: String=jobs[id]; jobs.erase(id)
	if not str(result.get("error","")).is_empty(): failure=name+": "+str(result.error); return
	models[name]=result.value
	if not jobs.is_empty() or not failure.is_empty(): return
	finish_layout({})

func finish_layout(anchors: Dictionary) -> void:
	if closed or layout_ready: return
	definition=Plan.parse(models,panel.alloy_party,anchors)
	if not str(definition.error).is_empty(): failure=str(definition.error); return
	activate()
func activate() -> void:
	layout_ready=true; stage=Control.new(); panel.add_child(stage); stage.mouse_filter=Control.MOUSE_FILTER_IGNORE
	if not panel.alloy_party:
		leader=image("ctl_party_leader",Vector2.ZERO,stage); leader.name="NativeLeader"; leader.hide()
	panel.column.add_theme_constant_override("separation",0)
	for row in panel.rows:
		var card: Control=panel.cards[int(row.entryId)]
		if row.self: card.reparent(stage,false)
		update_card(row)
	place()
	if panel.alloy_party:
		panel.art_pending=false
		panel.visible=not panel.rows.is_empty()
func card_parent(row: Dictionary) -> Node: return stage if row.self else panel.column
func manual_box(previous: Control) -> Control:
	var parent: Node=previous.get_parent(); var name: String=previous.name; parent.remove_child(previous)
	var box:=Control.new(); box.name=name; box.mouse_filter=Control.MOUSE_FILTER_IGNORE; parent.add_child(box)
	for child in previous.get_children(): child.reparent(box,false)
	previous.queue_free(); return box
func image(resource: String,offset: Vector2,parent: Control,bind_image: bool=true) -> TextureRect:
	var result:=TextureRect.new(); parent.add_child(result); parent.move_child(result,0); result.mouse_filter=Control.MOUSE_FILTER_IGNORE; result.expand_mode=TextureRect.EXPAND_IGNORE_SIZE; result.stretch_mode=TextureRect.STRETCH_SCALE
	var rect: Rect2=definition.models[resource].bounds; result.position=offset+rect.position; result.size=rect.size
	if bind_image:
		result.set_meta("native_party_art_key",GuiIcons.model_key(resource,""))
		frame.art.bind(result,resource,"texture",true,"")
	return result
func action_button(button: Button,entry: Dictionary,parent: Control) -> void:
	if panel.alloy_party:
		panel.prepare_alloy_button(button,entry)
		if is_instance_valid(frame.tooltips): frame.tooltips.register_control(button)
	else: frame.button(button,entry,parent,models,false)
func update_card(row: Dictionary) -> void:
	if not layout_ready or closed or not panel.cards.has(int(row.entryId)): return
	var card: PanelContainer=panel.cards[int(row.entryId)]; var box: Control=card.get_node("Box")
	if not card.has_meta("native_party_frame"):
		card.set_meta("native_party_frame",true); card.add_theme_stylebox_override("panel",StyleBoxEmpty.new()); card.mouse_filter=Control.MOUSE_FILTER_IGNORE
		if not panel.alloy_party: box=manual_box(box)
		var entry: Dictionary=definition.portrait if row.self else definition.member_portrait; var button: Button=box.get_node("Portrait")
		card.custom_minimum_size=Vector2(80,definition.members.y) if row.self else Vector2(63,definition.row_height)
		card.size=card.custom_minimum_size
		if panel.alloy_party:
			panel.prepare_alloy_button(button,entry)
		else:
			frame.relocate(button,box,entry.rect); button.add_theme_stylebox_override("normal",StyleBoxEmpty.new()); button.add_theme_stylebox_override("hover",StyleBoxEmpty.new()); button.add_theme_stylebox_override("pressed",StyleBoxEmpty.new()); button.add_theme_stylebox_override("disabled",StyleBoxEmpty.new()); button.add_theme_font_size_override("font_size",1)
			image("pnl_party_bar" if row.self else "pb_pnl_member",Vector2.ZERO,box)
			var status:=Status.new(); status.name="NativeHealth"; box.add_child(status); status.configure(frame.art,"ctl_playr_health" if row.self else "ctl_party_health",definition.models.pnl_party_bar.hooks.health if row.self else definition.models.pb_pnl_member.hooks.health)
		if not panel.alloy_party and not row.self:
			var name: Label=box.get_node("Name")
			image("pb_nametag",definition.models.pb_pnl_member.hooks.text,box)
			frame.label(name,{"rect":Rect2(Vector2.ZERO,Vector2(62,14)),"caption":{"AurString_AlignV":1.0}},box)
			name.add_theme_color_override("font_color",Color(0.8,0.8,0.8))
			dialog_fonts.bind(name,dialog_font)
			var indicator:=image("pb_mbr_state",definition.models.pb_pnl_member.hooks.properties,box,false); indicator.name="NativeState"; box.move_child(indicator,box.get_child_count()-1); indicator.hide()
			var locator:=Locator.new(); locator.name="NativeLocator"; box.add_child(locator); locator.configure(models.pb_mbr_pos,frame.art,definition.models.pb_pnl_member.hooks.pos)
		if row.self:
			var actions: Control=box.get_node("Actions")
			if not panel.alloy_party: actions=manual_box(actions)
			actions.size=Vector2(80,definition.members.y)
			for action in panel.actions:
				if not definition.actions.has(str(action.id)): continue
				var control: Button=actions.get_node("Action%s"%int(action.index)); var data: Dictionary=definition.actions[str(action.id)]; action_button(control,data,actions); control.tooltip_text=text_owner.raw({"strRef":int(data.tooltip)})
			var level: Button=box.get_node("Level"); action_button(level,definition.level,box); level.tooltip_text=text_owner.raw({"strRef":0x209a})
	if not panel.alloy_party:
		box.get_node("Health").hide()
		box.get_node("NativeHealth").set_health(row.health)
	var portrait: Button=box.get_node("Portrait"); portrait.tooltip_text=str(row.label)+( " %d/%d"%[row.health.current,row.health.maximum] if row.health is Dictionary else "")
	if is_instance_valid(frame.tooltips): frame.tooltips.register_control(portrait)
	if panel.alloy_party: return
	if row.self: box.get_node("Name").hide()
	else:
		set_process(true)
		layout_name(card)
		var indicator: TextureRect=box.get_node("NativeState"); var clip:=str(row.get("indicators",{}).get("state",""))
		indicator.visible=not clip.is_empty()
		if indicator.get_meta("native_state","")!=clip:
			indicator.set_meta("native_state",clip); frame.art.unbind(indicator); indicator.texture=null
			if not clip.is_empty(): frame.art.bind(indicator,"pb_mbr_state","texture",true,clip)
	update_leader()
func update_locators() -> void:
	var context: Dictionary=locator_context.call() if locator_context.is_valid() else {}
	for row in panel.rows:
		if row.self or not panel.cards.has(int(row.entryId)): continue
		var card: Control=panel.cards[int(row.entryId)]; var locator=card.get_node_or_null("Box/NativeLocator")
		if not is_instance_valid(locator): continue
		var rect:=card.get_global_rect()
		if context.is_empty() or not rect.intersects(panel.scroll.get_global_rect()): locator.hide(); continue
		var indicators: Dictionary=row.get("indicators",{})
		var value:=Bearing.decide(int(indicators.get("area",0x7f000000))==int(context.area),context.position.call(int(row.id)),context.actor,float(context.yaw),0.0,bool(locator.get_meta("native_unknown",false)))
		locator.set_meta("native_unknown",value.unknown)
		if value.unknown: locator.set_unknown()
		elif value.angle!=null: locator.set_angle(float(value.angle))
		else: locator.show()
func update_leader() -> void:
	if closed or not is_instance_valid(leader): return
	var target: Dictionary={}
	for row in panel.rows:
		if bool(row.get("indicators",{}).get("leader",false)): target=row; break
	if target.is_empty() or not panel.cards.has(int(target.entryId)):
		leader.hide(); return
	var box: Control=panel.cards[int(target.entryId)].get_node("Box")
	if leader.get_parent()!=box: leader.reparent(box,false)
	leader.position=(definition.portrait.offset if target.self else definition.member_portrait.offset)+definition.models.ctl_party_leader.bounds.position; leader.show()
func retire_card(card: Control) -> void:
	if not is_instance_valid(card) or not card.has_node("Box"): return
	var box: Control=card.get_node("Box")
	if panel.alloy_party:
		if is_instance_valid(frame) and is_instance_valid(frame.tooltips):
			for control in box.find_children("*","Button",true,false):
				frame.tooltips.unregister_control(control)
		return
	if is_instance_valid(leader) and leader.get_parent()==box:
		leader.reparent(stage,false); leader.hide()
	if box.has_node("NativeState"): frame.art.unbind(box.get_node("NativeState"))
	if box.has_node("NativeLocator"): box.get_node("NativeLocator").close()
	if box.has_node("NativeHealth"): box.get_node("NativeHealth").close()
	if box.has_node("Name"): dialog_fonts.unbind(box.get_node("Name"))
func layout_name(card: Control) -> void:
	var label: Label=card.get_node("Box/Name"); var height:=label.get_minimum_size().y
	var point: Vector2=definition.models.pb_pnl_member.hooks.text+definition.models.pb_nametag.hooks.text
	label.position=point-Vector2(0,height); label.size=Vector2(62,height)
func font_loaded(name: String) -> void:
	if closed or name != pending_dialog_font: return
	var changed := dialog_font != name
	dialog_font=name
	if not layout_ready: return
	for card in panel.cards.values():
		if not card.get_meta("self",false) and card.has_meta("native_party_frame"):
			if changed: dialog_fonts.bind(card.get_node("Box/Name"),dialog_font)
			layout_name(card)
func cohort_snapshot() -> Dictionary:
	var result:={"scope":"party_hud","ready":false,"models_expected":layout_models.size(),"models_ready":models.size(),"images_expected":0,"images_ready":0,"fonts_expected":0,"fonts_ready":0,"pending":[],"failures":[]}
	if closed:result.failures.append("Party HUD owner is closed")
	if not failure.is_empty():result.failures.append(failure)
	if not layout_ready:
		if result.failures.is_empty():result.pending.append("Original party HUD layout")
		return result
	if panel.alloy_party:
		result.ready=result.failures.is_empty()
		return result
	if not is_instance_valid(frame) or not is_instance_valid(frame.art):result.failures.append("Party HUD artwork owner is unavailable");return result
	if models.size()!=layout_models.size():result.failures.append("Original party HUD model cohort is incomplete")
	for key in static_art_keys:
		result.images_expected+=1
		if key.is_empty():result.failures.append("Original static party artwork could not be requested")
		elif frame.art.textures.has(key):result.images_ready+=1
		elif frame.art.failed.has(key):result.failures.append("Party artwork "+key+": original render failed")
		else:result.pending.append("image:"+key)
	for row in panel.rows:
		var id:=int(row.entryId)
		if not panel.cards.has(id):result.pending.append("party-card:"+str(id));continue
		var card: Control=panel.cards[id]
		if not card.has_meta("native_party_frame"):result.pending.append("party-frame:"+str(id));continue
		var box: Control=card.get_node("Box")
		for image_node in box.find_children("*","TextureRect",true,false):
			var key:=str(image_node.get_meta("native_party_art_key",""))
			if key.is_empty():continue
			result.images_expected+=1
			if image_node.texture!=null and frame.art.textures.has(key):result.images_ready+=1
			elif frame.art.failed.has(key):result.failures.append("Party frame "+key+": original artwork failed")
			else:result.pending.append("image:"+key)
		if not panel.alloy_player(row):
			var portrait_resource:=str(row.get("portraitKey",""))
			if portrait_resource.is_empty():
				if bool(row.get("available",false)):result.failures.append("Party portrait source is absent for "+str(id))
			else:
				var shared=frame.art.catalog.ui_asset_owner()
				var portrait_key: String=frame.art.portrait_resource(portrait_resource).to_lower()
				var portrait: TextureRect=box.get_node("Portrait/Image")
				var resident: Dictionary=shared.lookup("raster",portrait_key)
				var displayed: AtlasTexture=portrait.texture as AtlasTexture
				result.images_expected+=1
				if not resident.is_empty() and displayed!=null and displayed.atlas==resident.texture:result.images_ready+=1
				elif not shared.failure("raster",portrait_key).is_empty():result.failures.append("Party portrait "+portrait_key+": "+shared.failure("raster",portrait_key))
				else:result.pending.append("portrait:"+portrait_key)
			var status: Node=box.get_node("NativeHealth")
			if not str(status.failure).is_empty():result.failures.append("Party health: "+str(status.failure))
			elif float(status.desired)>=0:
				result.images_expected+=1
				if status.picture.texture!=null and is_equal_approx(float(status.desired),float(status.published)) and str(status.desired_clip)==str(status.published_clip):result.images_ready+=1
				else:result.pending.append("party-health:"+str(id))
		if bool(row.self):
			for button in box.get_node("Actions").get_children()+[box.get_node("Level")]:
				var data: Dictionary=frame.button_geometry.get(button.get_instance_id(),{})
				if data.is_empty():continue
				for pair in data.styles.values():
					result.images_expected+=1
					var key: String=frame.art.models.model_key(str(data.resource),str(pair[1]),data.overrides)
					if pair[0].texture!=null:result.images_ready+=1
					elif frame.art.failed.has(key):result.failures.append("Party button "+key+": original artwork failed")
					else:result.pending.append("image:"+key)
		else:
			var label: Label=box.get_node("Name")
			result.fonts_expected+=1
			if str(label.get_meta("native_font_applied",""))==pending_dialog_font:result.fonts_ready+=1
			elif dialog_fonts.failed.has(pending_dialog_font):result.failures.append("Party name font: "+str(dialog_fonts.failed[pending_dialog_font]))
			else:result.pending.append("font:"+pending_dialog_font)
			var state: TextureRect=box.get_node("NativeState")
			if state.visible:
				var clip:=str(row.get("indicators",{}).get("state",""))
				var key:=GuiIcons.model_key("pb_mbr_state",clip)
				result.images_expected+=1
				if state.texture!=null and frame.art.textures.has(key):result.images_ready+=1
				elif frame.art.failed.has(key):result.failures.append("Party state "+key+": original artwork failed")
				else:result.pending.append("image:"+key)
	if is_instance_valid(leader) and leader.visible:
		result.images_expected+=1
		if leader.texture!=null:result.images_ready+=1
		else:result.pending.append("party-leader")
	if panel.rows.any(func(row):return not bool(row.self)):
		if not is_instance_valid(member_bar):result.pending.append("Party member scrollbar")
		elif not member_bar.failure.is_empty():result.failures.append(str(member_bar.failure))
		elif not member_bar.art_ready:result.pending.append("Party member scrollbar")
	result.ready=result.failures.is_empty() and result.pending.is_empty() and result.models_ready==result.models_expected
	return result
func place() -> void:
	if not layout_ready or closed: return
	var inverse: Transform2D=panel.get_parent().get_global_transform_with_canvas().affine_inverse(); var viewport: Rect2=panel.get_viewport_rect(); var lo: Vector2=inverse*viewport.position; var hi: Vector2=inverse*viewport.end
	var rect := Plan.panel_rect(Rect2(lo,hi-lo))
	panel.position=rect.position; panel.size=rect.size; stage.size=panel.size
	panel.scroll.position=definition.members; panel.scroll.size=Vector2(80,maxf(1,panel.size.y-definition.members.y-2))
	var count: int=panel.rows.filter(func(row):return not bool(row.self)).size(); var height:=minf(panel.scroll.size.y,float(count)*definition.row_height)
	if count==0:
		reset_view()
		return
	rail_length=maxf(3.01,height-26)
	if panel.alloy_party:
		if not is_instance_valid(member_bar):
			member_bar=AlloyRail.new(); stage.add_child(member_bar)
			member_bar.configure_alloy(panel,definition.row_height)
		last_bar_height=height
		return
	var start: Vector2=definition.scrollmin
	var hooks:={"scrollmin":start,"scrollmax":start+Vector2(0,rail_length)}
	var entry:={"offset":Vector2.ZERO,"hooks":hooks,"caption":{}}
	if not is_instance_valid(member_bar):
		member_bar=Bar.new(); stage.add_child(member_bar); member_bar.configure(frame,models,entry,panel.scroll,definition.row_height)
	elif not is_equal_approx(height,last_bar_height): member_bar.relayout(entry)
	last_bar_height=height; member_bar.show()
func reset_view() -> void:
	if layout_ready: set_process(false)
	if is_instance_valid(leader):
		if leader.get_parent()!=stage: leader.reparent(stage,false)
		leader.hide()
	if is_instance_valid(member_bar):
		member_bar.close(); member_bar.hide(); member_bar.queue_free(); member_bar=null
	last_bar_height=-1
	rail_length=0.0
func blocks_pointer(point: Vector2) -> bool:
	if not panel.visible: return false
	if panel.alloy_party: return panel.alloy_party_pick.is_valid() and panel.alloy_party_pick.call(panel.actor_id,point)!=""
	if is_instance_valid(member_bar) and member_bar.visible and member_bar.get_global_rect().has_point(point): return true
	for row in panel.rows:
		var card: Control=panel.cards.get(int(row.entryId))
		if not is_instance_valid(card): continue
		if row.self and card.get_global_rect().has_point(point): return true
		if not row.self and panel.scroll.get_global_rect().has_point(point) and card.get_global_rect().has_point(point): return true
	return false
func snapshot() -> Dictionary:
	var health: Array=[]
	for card in panel.cards.values():
		if card.has_node("Box/NativeHealth"): health.append(card.get_node("Box/NativeHealth").snapshot())
	var indicators: Array=[]
	for row in panel.rows: indicators.append({"id":row.id,"state":row.get("indicators",{}).get("state",""),"leader":row.get("indicators",{}).get("leader",false)})
	var locators: Array=[]
	for row in panel.rows:
		var control=panel.cards.get(int(row.entryId))
		if is_instance_valid(control) and control.has_node("Box/NativeLocator"):
			var locator=control.get_node("Box/NativeLocator")
			locators.append({"id":row.id,"area":row.get("indicators",{}).get("area",0x7f000000),"clip":locator.clip,"time":locator.time,"faces":locator.faces.size(),"poses":locator.poses,"raster":locator.resource,"texture_ready":locator.texture!=null,"failure":locator.failure})
	return {"ready":layout_ready,"failure":failure,"pending":jobs.size(),"health":health,"indicators":indicators,"locators":locators,"native_only":true,"full_party_parity":false}
func close() -> void:
	if closed: return
	closed=true; set_process(false); jobs.clear(); models.clear()
	if is_instance_valid(member_bar): member_bar.close()
	for card in panel.cards.values(): retire_card(card)
	if is_instance_valid(leader): frame.art.unbind(leader); leader.queue_free(); leader=null
	if is_instance_valid(assets): assets.close()
	if is_instance_valid(dialog_options) and dialog_options.settings_changed.is_connected(apply_dialog_preferences): dialog_options.settings_changed.disconnect(apply_dialog_preferences)
	if is_instance_valid(dialog_fonts) and dialog_fonts.loaded.is_connected(font_loaded): dialog_fonts.loaded.disconnect(font_loaded)
func _exit_tree() -> void: close()
