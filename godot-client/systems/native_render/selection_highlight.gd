extends Node
# Sparse native selection presentation: existing skin/base passes receive the
# original colour channel; ordinary Parts use one retained authored-box batch.
const Bounds=preload("res://systems/native_render/highlighting/native_highlight_bounds_kernel.gd")
const Source=preload("res://systems/native_render/selection_highlight_source.gd")
const PrimaryState=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
const OutlineHull=preload("res://systems/native_render/highlighting/selection_outline_hull.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
var bounds
var texture_source
var entries: Dictionary={}
var tab_members: Dictionary={}
var _scene_watchers: Dictionary={}
var _glow_members: Dictionary={}
var _glow_members_changed:=false
var _tab_hidden_latches: Dictionary={}
var _tab_was_active:=false
var hovered:=-1
# The recipient of the last CX channel write, for withdrawal on an owner change.
var _lock_channel_id := 0
var camera: WeakRef
var phase:=0.0
var revision:=0
var closed:=false
# Selection still publishes membership and colour to the current world.
# CX projects the selected owners without a second screen-space bounds pass.
var alloy_projection := false
var glow_enabled:=true
var style := "glow"
var outline_hulls: OutlineHull
var marked_ids: Array=[]
var marked_hover:=-1
var marked_revision:=-1
var _tab_pressed_at:=0
var _tab_released_at:=0
var stats:={"registrations":0,"unavailable":0,"channel_writes":0,"channel_failures":0,"frames":0}
var _retained_gpu_default:=false
static func retained_gpu_available() -> bool:
	return RenderingServer.get_current_rendering_method()=="forward_plus" and RenderingServer.get_rendering_device()!=null \
		and Bounds.ensure_kernel() and ClassDB.class_has_method("NwnHighlightStream","prepare_rows_clipped")
func make_bounds():return Bounds.new(_retained_gpu_default)
func uses_part_descriptors() -> bool:return true
func _init(retained_gpu_default: bool=false, cx_projection: bool=false) -> void:
	_retained_gpu_default=retained_gpu_default
	alloy_projection=cx_projection
	set_process(false)
	if not alloy_projection:
		bounds=make_bounds()
		add_child(bounds)
func configure(view: Camera3D) -> void:
	camera=weakref(view) if is_instance_valid(view) else null
	set_process(camera!=null and not alloy_projection)
func configure_assets(assets: Node,catalog,pool: RefCounted) -> bool:
	if closed or alloy_projection or texture_source!=null:return false
	texture_source=preload("res://systems/native_render/selection_highlight_texture.gd").new();add_child(texture_source)
	texture_source.texture_prepared.connect(func(texture: Texture2D,sampler: Dictionary):
		if not closed:
			bounds.configure_texture(texture,sampler,bool(pool.native_surface_output))
			if style == "glow":
				_refresh_glow()
				_sync_glow_selection())
	return texture_source.configure(assets,catalog,pool)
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
	entries[id]={"owner":weakref(owner),"owner_id":owner.get_instance_id(),"lifetime":lifetime.duplicate(true),"indices":owner.renderer_alpha_model_indices(),"color":color,"hover_color":pointer_color,"layer":null,"retired_supported":Source.property(owner,"retired") is bool,"tab":false,"hover":false,"glow_registered":null}
	revision+=1;stats.registrations+=1;return true
func _register_glow(id: int) -> bool:
	if alloy_projection:return false
	var owner:=_owner(id)
	if owner==null:return false
	var entry: Dictionary=entries[id]
	var descriptors: Array=[]
	if uses_part_descriptors():
		var source:=Source.collect(owner,bounds is Bounds)
		if not source.available:return false
		descriptors=source.parts
	if not bounds.register_entity(id,owner,entry.lifetime,descriptors,entry.color,model_alpha.bind(id),model_color.bind(id)):
		return false
	if bounds.has_method("bind_primary_entry"):
		if bounds.bind_primary_entry(id,entry):return true
		bounds.forget(id)
		return false
	if bounds.has_method("bind_draw_provider") and bounds.call("bind_draw_provider",id,model_draw_enabled.bind(id))!=true:
		bounds.forget(id)
		return false
	return true
func clear_lock_highlight() -> bool:
	var id := _lock_channel_id
	_lock_channel_id = 0
	return id == 0 or _owner(id) == null or _channel(id, 4, null)

func set_lock_highlight(id: int, owner: Node3D, colour: Vector3) -> bool:
	if closed or not alloy_projection or id <= 0 or not colour.is_finite(): return false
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
		var layer: Variant=Source.layer(owner)
		var old_reference: WeakRef=entry.layer
		var old_layer: Variant=old_reference.get_ref() if old_reference!=null else null
		if slot==1:entry.hover=value!=null
		elif slot==2:entry.tab=value!=null
		if old_layer!=layer:
			entry.layer=weakref(layer) if layer is RefCounted else null
			if bounds!=null and bounds.has_method("primary_layer_changed"):bounds.primary_layer_changed(id)
		if not alloy_projection:_sync_selection_style(id, entry)
		if not entries.has(id) or not is_same(entries[id], entry): return false
		if slot==4 or (alloy_projection and entry.get("primary_scene",false)) \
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
	var layer: Variant=Source.layer(owner)
	if layer==null or layer.closed:return false
	var state: Variant=layer.models.get(0)
	if not state is PrimaryState or state.closed:return false
	var old_reference: WeakRef=entry.layer
	if not entry.get("effect_scene",false) or old_reference==null or old_reference.get_ref()!=layer:
		entry.layer=weakref(layer)
		entry.effect_scene=true
		if bounds!=null and bounds.has_method("primary_layer_changed"):bounds.primary_layer_changed(id)
		_glow_members_changed=true
	_watch_scene_state(id,entry,state)
	var accepted: bool=owner.set_renderer_effect_highlight(value,entry.indices)
	_scene_membership_changed(id,entry.owner_id)
	return accepted

func _watch_scene_state(id: int,entry: Dictionary,state) -> void:
	var watcher: Dictionary=_scene_watchers.get(id,{})
	if watcher.has("state"):
		if watcher.state.get_ref()==state:return
		if bounds!=null and bounds.has_method("primary_layer_changed"):bounds.primary_layer_changed(id)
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
	if not alloy_projection and style == "outline" and state.scene_glow_member:
		var entry: Dictionary = entries[id]
		var outline_drawn := _supports_outline(entry)
		if entry.get("glow_outline_route") != outline_drawn:
			entry.glow_outline_route = outline_drawn
			_glow_members_changed = true

func _set_glow_membership(id: int,member: bool) -> void:
	if member==_glow_members.has(id):return
	if member:_glow_members[id]=true
	else:_glow_members.erase(id)
	_glow_members_changed=true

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

func _state(id: int,model: int) -> Variant:
	if _owner(id)==null:return null
	var reference: Variant=entries[id].layer
	var layer: Variant=reference.get_ref() if reference is WeakRef else null
	if layer==null or layer.closed or not layer.models.has(model):return null
	return layer.models[model]
func model_alpha(model: int,id: int) -> Variant:
	var state: Variant=_state(id,0 if entries.get(id,{}).get("effect_scene",false) else model)
	return state.alpha if state!=null and not state.closed else null
func model_draw_enabled(model: int,id: int) -> Variant:
	var state: Variant=_state(id,model)
	return state.presentation_draw_enabled if state!=null and not state.closed else null
func model_color(model: int,id: int) -> Variant:
	var entry: Dictionary=entries.get(id,{})
	var state: Variant=_state(id,0 if entry.get("effect_scene",false) else model)
	if state==null or state.closed:return null
	return state.scene_glow_rgb if entry.get("primary_scene",false) else state.selected_vector
# Renderer-independent scene selection. Resolve the original model colour
# and lifetime before either renderer builds its own highlight geometry.
func scene_glow_members() -> Dictionary:
	return _glow_members

func scene_glow_colour(id: int, owner: Node3D) -> Variant:
	if closed or not glow_enabled or style != "glow" or not _glow_members.has(id) or _owner(id) != owner:
		return null
	var entry: Dictionary = entries[id]
	if _tab_hidden_latches.has(id) and not entry.hover and id != _lock_channel_id and not entry.get("effect_scene",false):
		return null
	return model_color(0, id)

func note_tab_edge(held: bool) -> void:
	_tab_pressed_at=Timing.begin() if held else 0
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
	if outline_hulls != null: outline_hulls.prune_expired()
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
	if not alloy_projection:_refresh_glow()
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
	if outline_hulls != null: outline_hulls.prune_expired()
	marked_revision=-1
	if _set_hover(next_hover,revision) and not alloy_projection:_refresh_glow()
func set_style(value: String) -> void:
	var next := "outline" if value == "outline" else "glow"
	if closed or style == next: return
	style = next
	if alloy_projection:return
	outline_hulls = OutlineHull.new() if style == "outline" else null
	# These are the already selected owners. The setting does not enumerate
	# the area, discover targets, or register geometry in a parallel layer.
	var active := tab_members.duplicate()
	active.merge(_tab_hidden_latches)
	if hovered >= 0: active[hovered] = true
	for id: int in active:
		if _owner(id) != null: _sync_selection_style(id, entries[id])
	_refresh_glow()

func _sync_selection_style(id: int, entry: Dictionary) -> void:
	var reference: WeakRef = entry.layer
	var layer: Variant = reference.get_ref() if reference != null else null
	if layer == null or layer.closed: return
	var mode := 0
	if entry.tab or entry.hover:
		if style == "outline":
			mode = 1
		elif style == "glow" and glow_enabled and bounds.texture_ready and entry.glow_registered == true:
			var geometry: Array = bounds.entries.get(id, {}).get("parts", [])
			for part: Dictionary in geometry:
				if part.enabled:
					mode = 2
					break
	for index: int in entry.indices:
		if closed or not entries.has(id) or not is_same(entries[id], entry): return
		var state: Variant = layer.models.get(index)
		if state is PrimaryState: state.set_selection_style(mode, outline_hulls if mode == 1 else null)

func _supports_outline(entry: Dictionary) -> bool:
	var reference: WeakRef = entry.layer
	var layer: Variant = reference.get_ref() if reference != null else null
	if layer == null or layer.closed: return false
	for index: int in entry.indices:
		var state: Variant = layer.models.get(index)
		if state is PrimaryState and state.selection_outline_drawn: return true
	return false

func set_glow_enabled(enabled: bool) -> void:
	if closed or glow_enabled==enabled:return
	glow_enabled=enabled
	if alloy_projection:return
	if style == "glow": _sync_glow_selection()
	_refresh_glow()

func _sync_glow_selection() -> void:
	for id: int in _glow_members.keys():
		if _owner(id) != null and (entries[id].tab or entries[id].hover):
			_sync_selection_style(id, entries[id])
func _refresh_glow() -> void:
	_glow_members_changed=false
	if alloy_projection:return
	if not glow_enabled:
		if not bounds.selected.is_empty():bounds.mark([])
		return
	var glowing: Array=[]
	var newly_prepared: Variant
	# Scene addition appends and its updates preserve admission order.
	for id in _glow_members:
		var entry: Dictionary=entries[id]
		if _tab_hidden_latches.has(id) and not entry.hover and not entry.get("effect_scene",false):continue
		if style == "outline":
			var outline_drawn := _supports_outline(entry)
			entry.glow_outline_route = outline_drawn
			if outline_drawn:
				continue
		if entry.glow_registered==null:
			entry.glow_registered=_register_glow(id)
			if not entry.glow_registered:
				stats.unavailable+=1
			elif style == "glow" and (entry.tab or entry.hover):
				if newly_prepared == null: newly_prepared = []
				newly_prepared.append(id)
		if entry.glow_registered:glowing.append(id)
	bounds.mark(glowing)
	# Geometry provenance is normally unchanged across repeated hover frames.
	# Only newly prepared receivers need a material publication here.
	if newly_prepared != null:
		for id: int in newly_prepared:
			if closed: return
			if _owner(id) != null: _sync_selection_style(id, entries[id])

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
	if bounds!=null:bounds.forget(id)
	entries.erase(id);revision+=1
func _process(delta: float) -> void:
	if alloy_projection:return
	var began:=Timing.begin()
	if Timing.enabled:
		Timing.count("count_selection_entities",0 if closed else bounds.selected.size())
		Timing.count("count_selection_source_parts",0)
		Timing.count("count_selection_source_corners",0)
		Timing.count("count_selection_tick_complete",0)
	_selection_step(delta)
	Timing.finish("callback_selection",began)
func _selection_step(delta: float) -> void:
	if alloy_projection:return
	if closed:return
	if _glow_members_changed:_refresh_glow()
	if bounds.selected.is_empty():return
	var view: Variant=camera.get_ref() if camera!=null else null
	if not view is Camera3D or not is_instance_valid(view):return
	# This is the existing SceneTree presentation delta, not a new timer or
	# network clock. Native Scene advances its pulse only with highlighted Gobs.
	var defaults: Dictionary=Bounds.AREA_PULSE_DEFAULTS
	var pulse:=Bounds.pulse_step(phase,delta,defaults.amplitude,defaults.frequency,defaults.size)
	if not pulse.available:return
	phase=float(pulse.phase)
	var complete: bool=bounds.tick(view,pulse.size,defaults.intensity);stats.frames+=1
	if Timing.enabled:
		Timing.count("count_selection_tick_complete",1 if complete else 0)
		if _tab_pressed_at>0 and not tab_members.is_empty() and bounds.batch.visible:
			Timing.finish("highlight_tab_first_batch_ms",_tab_pressed_at)
			Timing.count("count_highlight_tab_first_batch_samples",1)
			_tab_pressed_at=0
		for key in ["physical_rebuilds","point_builds","parts_transformed","part_index_reloads","native_pose_models","native_pose_changes","fit_builds","native_fit_builds","fit_reuses","revalidations","vertices_written","attributes_written","visibility_writes"]:
			if bounds.stats.has(key):Timing.count("count_selection_"+key,int(bounds.stats[key]))
		# Reuse the helper's current completed-fit counters. Failed/idle ticks
		# retain zeros above rather than reporting a previous frame's numbers.
		if complete or bounds.stats.has("parts_transformed"):
			Timing.count("count_selection_source_parts",int(bounds.stats.get("source_parts",0)))
			Timing.count("count_selection_source_corners",int(bounds.stats.get("source_corners",0)))
func snapshot() -> Dictionary:
	var effect_members:=0
	for id in _glow_members:
		if entries[id].get("effect_scene",false):effect_members+=1
	var outlined := 0
	var fallback := 0
	if not alloy_projection and style == "outline":
		var active := tab_members.duplicate()
		if hovered >= 0: active[hovered] = true
		for id: int in active:
			if not entries.has(id): continue
			if _supports_outline(entries[id]): outlined += 1
			else: fallback += 1
	return {"closed":closed,"entries":entries.size(),"effect_glow_members":effect_members,"phase":phase,
		"style":style,"outline_targets":outlined,"outline_fallback_targets":fallback,
		"outline_hulls":outline_hulls.snapshot() if outline_hulls!=null else {},
		"stats":stats.duplicate(),"bounds":bounds.snapshot() if bounds!=null else {},
		"texture_source":texture_source.snapshot() if texture_source!=null else {"status":"unconfigured"},
		"scope":"Native selection channels for CX" if alloy_projection else "Native selection channels with retained Glow and a bounded optional outline pass"}
func close() -> void:
	if closed:return
	# Channel publication can synchronously re-enter close via material signals.
	closed=true;set_process(false)
	for id in entries.keys():forget(int(id))
	if texture_source!=null:texture_source.close()
	_glow_members.clear()
	if bounds!=null:bounds.close()
	camera=null
	outline_hulls = null
func _exit_tree() -> void:close()
