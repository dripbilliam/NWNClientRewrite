extends Node
# Keep input controls aligned with the party panel and member bounds supplied by CX.
const Plan=preload("res://systems/native_data/party_bar_layout.gd")
const DialogFont=preload("res://systems/native_data/large_dialog_font.gd")
const Bar=preload("res://systems/native_scrollbar.gd")
# Keep the normal scroll capture and repeat policy. A native rail or
# thumb hit is the only way this input-only control receives a press.
class AlloyRail extends Bar:
	func _has_point(local: Vector2) -> bool:
		return alloy_hit(local) in ["scrollbar_simple","scrollbar_simple:thumb"]

var panel
var text_owner
var tooltips
var definition: Dictionary={}
var layout_ready:=false
var closed:=false
var failure:=""
var stage: Control
var member_bar
var rail_length:=0.0
var locator_context: Callable
var dialog_options
var dialog_font := Plan.FONT

func configure(target,text,tooltip_owner,font_options=null) -> void:
	panel=target
	panel.native_skin=self
	text_owner=text
	tooltips=tooltip_owner
	dialog_options=font_options
	if is_instance_valid(dialog_options):
		dialog_options.settings_changed.connect(apply_dialog_preferences)
		apply_dialog_preferences(dialog_options.values)
func apply_dialog_preferences(values: Dictionary) -> void:
	dialog_font=DialogFont.font_name(bool(values.get(DialogFont.KEY,DialogFont.DEFAULT)))

func finish_layout(anchors: Dictionary) -> void:
	if closed or layout_ready: return
	definition=Plan.parse(anchors)
	if not str(definition.error).is_empty(): failure=str(definition.error); return
	activate()
func activate() -> void:
	layout_ready=true; stage=Control.new(); panel.add_child(stage); stage.mouse_filter=Control.MOUSE_FILTER_IGNORE
	for row in panel.rows:
		var card: Control=panel.cards[int(row.entryId)]
		if row.self: card.reparent(stage,false)
		update_card(row)
	place()
	panel.art_pending=false
	panel.visible=not panel.rows.is_empty()
func card_parent(row: Dictionary) -> Node: return stage if row.self else panel.column
func action_button(button: BaseButton,entry: Dictionary) -> void:
	panel.prepare_alloy_button(button,entry)
	if is_instance_valid(tooltips): tooltips.register_control(button)
func update_card(row: Dictionary) -> void:
	if not layout_ready or closed or not panel.cards.has(int(row.entryId)): return
	var card: Control=panel.cards[int(row.entryId)]
	var box: Control=card.get_node("Box")
	if not card.has_meta("native_party_frame"):
		card.set_meta("native_party_frame",true)
		var entry: Dictionary=definition.portrait if row.self else definition.member_portrait
		var button: BaseButton=box.get_node("Portrait")
		card.custom_minimum_size=Vector2(80,definition.members.y) if row.self else Vector2(63,definition.row_height)
		card.size=card.custom_minimum_size
		panel.prepare_alloy_button(button,entry)
		if row.self:
			var actions: Control=box.get_node("Actions")
			actions.size=Vector2(80,definition.members.y)
			for action in panel.actions:
				if not definition.actions.has(str(action.id)): continue
				var control: BaseButton=actions.get_node("Action%s"%int(action.index))
				var data: Dictionary=definition.actions[str(action.id)]
				action_button(control,data)
				control.tooltip_text=text_owner.raw({"strRef":int(data.tooltip)})
			var level: BaseButton=box.get_node("Level")
			action_button(level,definition.level)
			level.tooltip_text=text_owner.raw({"strRef":0x209a})
	var portrait: BaseButton=box.get_node("Portrait")
	portrait.tooltip_text=str(row.label)+(" %d/%d"%[row.health.current,row.health.maximum] if row.health is Dictionary else "")
	if is_instance_valid(tooltips): tooltips.register_control(portrait)

func retire_card(card: Control) -> void:
	if not is_instance_valid(card) or not is_instance_valid(tooltips): return
	for control in card.find_children("*","BaseButton",true,false):
		tooltips.unregister_control(control)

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
	if not is_instance_valid(member_bar):
		member_bar=AlloyRail.new()
		stage.add_child(member_bar)
		member_bar.configure_alloy(panel,definition.row_height)
func reset_view() -> void:
	if is_instance_valid(member_bar):
		member_bar.close(); member_bar.hide(); member_bar.queue_free(); member_bar=null
	rail_length=0.0
func blocks_pointer(point: Vector2) -> bool:
	return not closed and panel.visible and panel.alloy_party_pick.is_valid() and panel.alloy_party_pick.call(panel.actor_id,point)!=""
func snapshot() -> Dictionary:
	var indicators: Array=[]
	for row in panel.rows: indicators.append({"id":row.id,"state":row.get("indicators",{}).get("state",""),"leader":row.get("indicators",{}).get("leader",false)})
	return {"ready":layout_ready,"failure":failure,"indicators":indicators,"native_only":true,
			"member_count":maxi(0,panel.rows.size()-1),"full_party_parity":false}
func close() -> void:
	if closed: return
	closed=true
	reset_view()
	if is_instance_valid(panel):
		for card in panel.cards.values(): retire_card(card)
		panel.native_skin=null
	if is_instance_valid(dialog_options) and dialog_options.settings_changed.is_connected(apply_dialog_preferences): dialog_options.settings_changed.disconnect(apply_dialog_preferences)
	tooltips=null
	locator_context=Callable()
func _exit_tree() -> void: close()
