extends Node
# Accepted object lifetimes and the five gameplay channels are the scene inputs.
# CX owns both highlight styles, projection, texture lifetime and pulse.
const PrimaryState=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
var entries: Dictionary={}
var tab_members: Dictionary={}
var _scene_watchers: Dictionary={}
var _glow_members: Dictionary={}
var _tab_hidden_latches: Dictionary={}
var _tab_was_active:=false
var hovered:=-1
# The recipient of the last CX channel write, for withdrawal on an owner change.
var _lock_channel_id := 0
var camera: WeakRef
var revision:=0
var closed:=false
var glow_enabled:=true
var style := "glow"
var marked_ids: Array=[]
var marked_hover:=-1
var marked_revision:=-1
var _tab_released_at:=0
var stats:={"registrations":0,"channel_writes":0,"channel_failures":0}

static func _layer(owner: Node3D) -> Variant:
	var actor: Variant = owner.get("actor_alpha")
	return actor if actor != null else owner.get("renderer_alpha")

func configure(view: Camera3D) -> void:
	camera=weakref(view) if is_instance_valid(view) else null
func _owner(id: int) -> Node3D:
	if not entries.has(id):return null
	var entry: Dictionary=entries[id];var value: Variant=entry.owner.get_ref()
	if not value is Node3D or not is_instance_valid(value) or value.get_instance_id()!=entry.owner_id or value.is_queued_for_deletion() or not value.is_inside_tree():return null
	if entry.retired_supported and value.get("retired")==true:return null
	if value.has_meta("native_selection_scope") and value.get_meta("native_selection_scope")!=entry.lifetime:return null
	return value
func register_entity(id: int,row: Dictionary,owner: Node3D,tab_color: Variant=null,hover_color: Variant=null) -> bool:
	if closed:return false
	var color: Color=tab_color if tab_color is Color else Color.from_string(str(row.get("color","#55ddff")),Color.CYAN)
	var pointer_color: Color=hover_color if hover_color is Color else color
	if entries.has(id) and _owner(id)==owner:
		var entry: Dictionary=entries[id]
		var tab_changed: bool=color!=entry.color
		var hover_changed: bool=pointer_color!=entry.hover_color
		if tab_changed or hover_changed:
			entry.color=color;entry.hover_color=pointer_color;revision+=1
			# Reaction/selection colour can change without replacing the Gob.
			# Rewrite only channels this owner already holds; channel3 stays live.
			if tab_changed and entry.tab:_channel(id,2,Vector3(color.r,color.g,color.b))
			if hover_changed and not closed and entries.has(id) and is_same(entries[id],entry) and entry.hover:
				_channel(id,1,Vector3(pointer_color.r,pointer_color.g,pointer_color.b))
		return not closed and entries.has(id) and is_same(entries[id],entry)
	forget(id)
	if not is_instance_valid(owner) or not owner.has_method("set_renderer_vector") or not owner.has_method("renderer_alpha_model_indices"):return false
	var lifetime: Array=owner.get_meta("native_selection_scope") if owner.has_meta("native_selection_scope") else ["physical-owner",id,owner.get_instance_id()]
	entries[id]={"owner":weakref(owner),"owner_id":owner.get_instance_id(),"lifetime":lifetime.duplicate(true),"indices":owner.renderer_alpha_model_indices(),"color":color,"hover_color":pointer_color,"layer":null,"retired_supported":"retired" in owner,"tab":false,"hover":false}
	revision+=1;stats.registrations+=1;return true
func clear_lock_highlight() -> bool:
	var id := _lock_channel_id
	_lock_channel_id = 0
	return id == 0 or _owner(id) == null or _channel(id, 4, null)

func set_lock_highlight(id: int, owner: Node3D, colour: Vector3) -> bool:
	if closed or id <= 0 or not colour.is_finite(): return false
	if _lock_channel_id != id and not clear_lock_highlight(): return false
	if owner == null or _owner(id) != owner: return false
	_lock_channel_id = id
	return _channel(id, 4, colour)

func _channel(id: int,slot: int,value: Variant) -> bool:
	var owner:=_owner(id)
	if owner==null:return false
	var entry: Dictionary=entries[id]
	# CX requests glow explicitly on 4. The model's existing channel
	# priority decides when that colour is visible over the other inputs.
	var accepted: bool=owner.set_renderer_vector(slot,value,entry.indices,true) if slot==4 else owner.set_renderer_vector(slot,value,entry.indices)
	stats.channel_writes+=1
	if not accepted:stats.channel_failures+=1;return false
	# Static clones enroll lazily on the first colour command. Retain a weak
	# endpoint afterwards; per-frame alpha reads never enumerate properties.
	if entries.has(id) and is_same(entries[id],entry):
		var layer: Variant=_layer(owner)
		var old_reference: WeakRef=entry.layer
		var old_layer: Variant=old_reference.get_ref() if old_reference!=null else null
		if slot==1:entry.hover=value!=null
		elif slot==2:entry.tab=value!=null
		if old_layer!=layer:
			entry.layer=weakref(layer) if layer is RefCounted else null
		if not entries.has(id) or not is_same(entries[id], entry): return false
		if slot==4 or entry.get("primary_scene",false) \
				or entry.get("effect_scene",false) or entry.indices.size()==1 and entry.indices[0]==0:
			var state: Variant=layer.models.get(0) if layer!=null and not layer.closed else null
			if state is PrimaryState and not state.closed:
				_watch_scene_state(id,entry,state)
				_scene_membership_changed(id,entry.owner_id)
				return true
			if slot==4:return false
		if entry.get("primary_scene",false):
			_unwatch_scene_state(id)
		else:
			_set_glow_membership(id,entry.tab or entry.hover)
		return true
	return false
func set_effect_highlight(id: int,owner: Node3D,value: Variant) -> bool:
	if closed or _owner(id)!=owner or owner==null or not owner.has_method("set_renderer_effect_highlight"):return false
	var entry: Dictionary=entries[id]
	if value==null and not entry.get("effect_scene",false):return true
	var layer: Variant=_layer(owner)
	if layer==null or layer.closed:return false
	var state: Variant=layer.models.get(0)
	if not state is PrimaryState or state.closed:return false
	var old_reference: WeakRef=entry.layer
	if not entry.get("effect_scene",false) or old_reference==null or old_reference.get_ref()!=layer:
		entry.layer=weakref(layer)
		entry.effect_scene=true
	_watch_scene_state(id,entry,state)
	var accepted: bool=owner.set_renderer_effect_highlight(value,entry.indices)
	_scene_membership_changed(id,entry.owner_id)
	return accepted

func _watch_scene_state(id: int,entry: Dictionary,state) -> void:
	var watcher: Dictionary=_scene_watchers.get(id,{})
	if watcher.has("state"):
		if watcher.state.get_ref()==state:return
	_unwatch_scene_state(id)
	var listener:=_scene_membership_changed.bind(id,entry.owner_id)
	state.scene_glow_membership_changed.connect(listener)
	_scene_watchers[id]={"state":weakref(state),"listener":listener}
	entry.primary_scene=true

func _scene_membership_changed(id: int,owner_id: int) -> void:
	if closed or not entries.has(id) or entries[id].owner_id!=owner_id or not _scene_watchers.has(id):return
	var state: Variant=_scene_watchers[id].state.get_ref()
	if state==null or state.closed or not state.scene_glow_member and state.vector_active[1]==0 and state.vector_active[2]==0 and state.vector_active[3]==0 and state.vector_active[4]==0:
		_unwatch_scene_state(id)
		return
	_set_glow_membership(id,state.scene_glow_member)

func _set_glow_membership(id: int,member: bool) -> void:
	if member==_glow_members.has(id):return
	if member:_glow_members[id]=true
	else:_glow_members.erase(id)

func _unwatch_scene_state(id: int) -> void:
	if not _scene_watchers.has(id):return
	var watcher: Dictionary=_scene_watchers[id]
	var state: Variant=watcher.state.get_ref()
	if state!=null and state.scene_glow_membership_changed.is_connected(watcher.listener):
		state.scene_glow_membership_changed.disconnect(watcher.listener)
	_scene_watchers.erase(id)
	_set_glow_membership(id,false)

func clear_effect_highlights() -> void:
	for id: int in _scene_watchers.keys():
		if not entries.get(id,{}).get("effect_scene",false):continue
		var owner:=_owner(id)
		if owner!=null:set_effect_highlight(id,owner,null)

func scene_glow_members() -> Dictionary:
	return _glow_members

func scene_highlight_state(id: int, owner: Node3D) -> Variant:
	if closed or not glow_enabled or not _glow_members.has(id) or _owner(id) != owner:
		return null
	var entry: Dictionary = entries[id]
	if _tab_hidden_latches.has(id) and not entry.hover and id != _lock_channel_id and not entry.get("effect_scene",false):
		return null
	var layer: Variant = entry.layer.get_ref() if entry.layer != null else null
	var state: Variant = layer.models.get(0) if layer != null and not layer.closed else null
	return state if state is PrimaryState and not state.closed else null

func note_tab_edge(held: bool) -> void:
	_tab_released_at=0 if held or tab_members.is_empty() else Timing.begin()

func _mark_is_current(ids: Array,hover: int) -> bool:
	if revision!=marked_revision or hover!=marked_hover or not is_same(ids,marked_ids):
		return false
	for id in tab_members:
		if not entries[id].tab or _owner(id)==null:return false
	return hovered<0 or entries[hovered].hover and _owner(hovered)!=null

func tab_latched(id: int) -> bool:
	return tab_members.has(id) or _tab_hidden_latches.has(id)

func mark(ids: Array,hover: int=-1,tab_active: bool=true,hidden: Dictionary={}) -> void:
	if closed:return
	var stable_input:=tab_active and ids.is_read_only()
	if stable_input and _mark_is_current(ids,hover):
		return
	marked_revision=-1
	var epoch:=revision
	var desired: Dictionary={}
	if tab_active:
		for id in ids:
			if not id is int or not entries.has(id):continue
			if _owner(id)==null:
				stable_input=false
			else:
				desired[id]=true
	# Stock 7db2f0 skips both applying and clearing mode 2 at phase A8=0.
	# Stop scheduling glow, while retaining the model channel for its owner.
	var tab_boundary:=tab_active or _tab_was_active
	_tab_was_active=tab_active
	if tab_boundary:
		for id in _tab_hidden_latches.keys():
			if hidden.get(id,-1)==_tab_hidden_latches[id]:continue
			_tab_hidden_latches.erase(id)
			if not desired.has(id):_channel(int(id),2,null)
			if closed or revision!=epoch:return
	for id in tab_members.keys():
		if not desired.has(id):
			var entry: Dictionary=entries.get(id,{})
			var owner_id: int=entry.get("owner_id",0)
			if hidden.get(id,-1)==owner_id:_tab_hidden_latches[id]=owner_id
			else:_channel(int(id),2,null)
		if closed or revision!=epoch:return
	for id in desired:
		if entries.has(id) and not entries[id].tab:
			var color: Color=entries[id].color;_channel(int(id),2,Vector3(color.r,color.g,color.b))
		if closed or revision!=epoch:return
	tab_members=desired
	var next_hover:=_resolve_hover(hover)
	if not _set_hover(next_hover,epoch):return
	if not tab_active and tab_members.is_empty() and _tab_released_at>0:
		Timing.finish("highlight_tab_release_ms",_tab_released_at)
		Timing.count("count_highlight_tab_release_samples",1)
		_tab_released_at=0
	if stable_input and not closed and revision==epoch and (next_hover>=0 or not entries.has(hover)):
		marked_ids=ids
		marked_hover=hover
		marked_revision=epoch

func _resolve_hover(hover: int) -> int:
	return hover if entries.has(hover) and _owner(hover)!=null else -1
func _set_hover(next_hover: int,epoch: int) -> bool:
	if hovered!=next_hover:
		if hovered>=0:_channel(hovered,1,null)
		if closed or revision!=epoch:return false
		hovered=next_hover
	if hovered>=0 and not entries[hovered].hover:
		var color: Color=entries[hovered].hover_color;_channel(hovered,1,Vector3(color.r,color.g,color.b))
	return not closed and revision==epoch
func mark_hover(hover: int) -> void:
	if closed:return
	var next_hover:=_resolve_hover(hover)
	if hovered==next_hover and (hovered<0 or entries[hovered].hover):return
	marked_revision=-1
	_set_hover(next_hover, revision)
func set_style(value: String) -> void:
	var next := "outline" if value == "outline" else "glow"
	if closed or style == next: return
	style = next
func set_glow_enabled(enabled: bool) -> void:
	if closed or glow_enabled==enabled:return
	glow_enabled=enabled
func forget(id: int) -> void:
	if not entries.has(id):return
	var entry: Dictionary=entries[id]
	if _lock_channel_id==id:clear_lock_highlight()
	if not entries.has(id) or not is_same(entries[id],entry):return
	if tab_latched(id):_channel(id,2,null)
	if not entries.has(id) or not is_same(entries[id],entry):return
	if hovered==id:_channel(id,1,null);hovered=-1
	if not entries.has(id) or not is_same(entries[id],entry):return
	_unwatch_scene_state(id)
	_set_glow_membership(id,false)
	if entry.get("effect_scene",false):
		var owner:=_owner(id)
		if owner!=null:owner.set_renderer_effect_highlight(null,entry.indices)
		if not entries.has(id) or not is_same(entries[id],entry):return
	tab_members.erase(id);_tab_hidden_latches.erase(id)
	entries.erase(id);revision+=1
func close() -> void:
	if closed:return
	# Channel publication can synchronously re-enter close via material signals.
	closed=true
	for id in entries.keys():forget(int(id))
	_glow_members.clear()
func _exit_tree() -> void:close()
