extends "res://systems/native_render/actor_instance.gd"
# Received non-creature animation owns private physical Parts. This neither
# changes server state nor turns all static geometry into animated actors.
const Names = preload("res://systems/native_data/object_animation.gd")
const LodTiers = preload("res://systems/native_render/native_model_lod_animated_tiers.gd")
const LodSelection = preload("res://systems/native_render/native_model_lod_instance.gd")
const LodBounds = preload("res://systems/native_data/native_model_lod_sphere.gd")
const CODES := [0,14,72,73,74,75,76,77,99,100,213,214,215,216,400,401,402,403,404]
const ONCE := [14,77,99,100,213,214,215,216,400,401,402,403,404]
var _stock_lod_tiers: LodTiers
var received_animation := -1
var received_speed: Variant = null
var identified_blocker:=false
var show_blocker:=false
var placeable_stats := {"updates": 0, "plays": 0, "unchanged": 0, "missing_clips": [], "unavailable": [], "transient_rest_policy": "server_code_only"}

var pick_surfaces: Array=[]
var _pick_bundle: Dictionary={}
var _pick_pool

func attach_hidden_pick_surfaces(bundle: Dictionary,shared_pool) -> void:
	if bundle.get("alloy_actor_materials",false): return
	if retired or not is_instance_valid(rigs) or not rigs.entities.has(object_id):return
	var parts: Array=rigs.entities[object_id].model_parts[0]
	for index in bundle.get("value",{}).get("nodes",[]).size():
		var row: Dictionary=bundle.value.nodes[index]
		var data: Dictionary=row.get("mesh",{})
		if str(row.get("type","trimesh"))!="trimesh" or data.is_empty() or data.get("render",true) or data.get("indices",PackedInt32Array()).is_empty() or index>=parts.size():continue
		var anchor: Node3D=rigs.node_at(object_id,int(parts[index]))
		if not is_instance_valid(anchor):continue
		var geometry: Resource=shared_pool.hidden_geometry(str(bundle.get("sha256","")),index,data)
		if geometry==null:
			placeable_stats.unavailable.append("hidden-pick:"+str(index))
			continue
		var surface:=Node3D.new()
		surface.name="hidden_pick_"+str(index)
		# The original invisible hit mesh is selectable only through its owned
		# placeable; it is never scenery or a visible model triangle.
		surface.set_meta("native_object_hit_mesh",true)
		surface.set_meta("native_pick_geometry",geometry)
		surface.set_meta("native_pick_bounds",geometry.bounds)
		anchor.add_child(surface)
		pick_surfaces.append(surface)

static func requires_animation(state: Dictionary) -> bool:
	if not state.has("animation"): return false
	var value: Variant = state.animation
	if not (value is int or value is float) or not is_finite(float(value)) or float(value) != floor(float(value)) or value < 0 or value > 65535: return false
	return Names.name(9, int(value)) != "default"

func begin_install_placeable(bundle: Dictionary,shared_pool,id: int,state: Dictionary) -> bool:
	actor_alpha_enabled=true
	identified_blocker=preload("res://systems/native_data/blocker_helper.gd").identified(bundle)
	var source_animation: Variant=state.get("animation")
	if not (source_animation is int or source_animation is float) or not is_finite(float(source_animation)) or float(source_animation)!=floor(float(source_animation)) or source_animation<0 or source_animation>65535:
		failure="Received native placeable animation WORD is unavailable";return false
	var map: Dictionary={}
	for code in CODES:map[str(code)]=Names.name(9,code)
	var initial:=int(source_animation);map[str(initial)]=Names.name(9,initial)
	var accepted: bool=begin_install([{"bundle":bundle,"anchor":"","follow":true}],shared_pool,id,{"0":map},initial)
	if accepted:_pick_bundle=bundle;_pick_pool=shared_pool
	return accepted
func finish_install_placeable(state: Dictionary) -> void:
	if not _pick_bundle.is_empty():attach_hidden_pick_surfaces(_pick_bundle,_pick_pool)
	_pick_bundle={};_pick_pool=null
	observe_placeable(state)

func install_placeable(bundle: Dictionary, shared_pool, id: int, state: Dictionary) -> bool:
	actor_alpha_enabled=true
	identified_blocker=preload("res://systems/native_data/blocker_helper.gd").identified(bundle)
	var source_animation: Variant = state.get("animation")
	if not (source_animation is int or source_animation is float) or not is_finite(float(source_animation)) or float(source_animation) != floor(float(source_animation)) or source_animation < 0 or source_animation > 65535:
		failure = "Received native placeable animation WORD is unavailable"
		return false
	var map: Dictionary = {}
	for code in CODES: map[str(code)] = Names.name(9, code)
	var initial := int(source_animation)
	map[str(initial)] = Names.name(9, initial)
	# ActorInstance selects and samples this original clip while configuring
	# the physical rig, before ObjectStream publishes or reveals the instance.
	if not install([{"bundle": bundle, "anchor": "", "follow": true}], shared_pool, id, {"0": map}, initial): return false
	attach_hidden_pick_surfaces(bundle,shared_pool)
	observe_placeable(state)
	return true

func observe_placeable(state: Dictionary) -> void:
	if retired or not is_instance_valid(rigs) or not state.has("animation"): return
	var value: Variant = state.animation
	if not (value is int or value is float) or not is_finite(float(value)) or float(value) != floor(float(value)) or value < 0 or value > 65535:
		if not placeable_stats.unavailable.has("animation_word"): placeable_stats.unavailable.append("animation_word")
		return
	var code := int(value) & 65535
	# The bridge currently exposes animationSpeed only for creatures. Keep the
	# generic animationTime alias explicit until its non-creature receiver is
	# proven; do not treat a speed scalar as an absolute animation timestamp.
	var speed: Variant = state.get("animationSpeed", 1.0)
	if not (speed is int or speed is float) or not is_finite(float(speed)):
		if not placeable_stats.unavailable.has("animation_speed"): placeable_stats.unavailable.append("animation_speed")
		return
	if received_animation == code and received_speed == float(speed):
		placeable_stats.unchanged += 1
		return
	received_animation = code
	received_speed = float(speed)
	placeable_stats.updates += 1
	_publish_received()

func set_show_blockers(enabled: bool) -> void:
	if retired or show_blocker==enabled:return
	show_blocker=enabled
	if identified_blocker and received_animation>=0:_publish_received()

func _publish_received() -> void:
	var code:=received_animation
	var presentation_code:=73 if identified_blocker and show_blocker and code==74 else code
	var clip := Names.name(9, presentation_code)
	var entry: Dictionary = rigs.entities.get(object_id, {})
	if entry.is_empty(): return
	entry.clip_map[str(code)] = clip
	var side_map: Dictionary = entry.side_maps.get("0", entry.clip_map)
	side_map[str(code)] = clip
	if _stock_lod_tiers!=null:
		if rigs.play_native(object_id,0,clip,float(received_speed),1 if code in ONCE else 0,0.0):
			placeable_stats.plays+=1
		elif not placeable_stats.missing_clips.has(clip):
			placeable_stats.missing_clips.append(clip)
		return
	if rigs.clip_length(object_id, code) <= 0.0:
		if not placeable_stats.missing_clips.has(clip): placeable_stats.missing_clips.append(clip)
		return
	# Explicit transient codes play once; steady server state is retained.
	# No guessed on/off transition or post-transition rest state is generated.
	var once := code in ONCE
	# A different clip already starts at its authored pose. Force/restart would
	# engage the clip's transition blend and leave the helper halfway underground.
	rigs.set_playback(object_id, code, float(received_speed), not once, false)
	placeable_stats.plays += 1

func install_stock_model_lod(definition: Dictionary,alternates: Array,preferences: Callable) -> bool:
	if retired or not preferences.is_valid() or alternates.size()!=2 or _stock_lod_tiers!=null or identified_blocker:return false
	var primary:=LodTiers.capture_rigid(self)
	if primary.is_empty() or received_animation<0:return false
	var selected:=Names.name(9,received_animation)
	if not primary.asset.nativeAnimation.clips.get(selected,{}).has("root"):return false
	var tiers: Array[Dictionary]=[primary,{},{}]
	var trees: Array[Node3D]=[primary.root,null,null]
	for index in alternates.size():
		if alternates[index]==null:continue
		var tier:=LodTiers.capture_rigid(alternates[index])
		if tier.is_empty():return false
		tiers[index+1]=tier
		trees[index+1]=tier.root
	if trees[1]==null and trees[2]==null:return false
	# Publication is off-tree. Preserve the already chosen ingress pose and
	# seed one clock before alternate Parts can enter the world.
	var model: Dictionary=rigs.entities[object_id].models[0]
	if model.has("native_owner"):return false
	var player: AnimationPlayer=model.player
	var previous := {
		"animation":player.current_animation if player!=null else "",
		"playing":player!=null and player.is_playing(),
		"player_time":player.current_animation_position if player!=null and not player.current_animation.is_empty() else 0.0,
		"time":float(model.last_time),"clip":model.clip,"speed":model.speed,
		"loop":model.loop,"serial":int(model.get("play_serial",0))}
	var flags:=3 if received_animation in ONCE else 2
	var presentation:=LodTiers.new()
	if not rigs.play_native(object_id,0,selected,float(received_speed),flags,0.0) or not presentation.bind(model.native_owner,tiers):
		if model.has("native_owner"):
			model.native_owner.close()
			model.erase("native_owner")
		model.clip=previous.clip
		model.speed=previous.speed
		model.loop=previous.loop
		model.last_time=previous.time
		model.play_serial=previous.serial
		if player!=null and not previous.animation.is_empty():
			player.play(previous.animation,0.0)
			player.seek(previous.player_time,true)
			if not previous.playing:player.pause()
		return false
	_stock_lod_tiers=presentation
	for index in alternates.size():
		var alternate = alternates[index]
		if alternate == null: continue
		if actor_alpha != null and alternate.actor_alpha != null and not alternate.meshes.is_empty():
			actor_alpha.adopt_rigid_tier(alternate.actor_alpha, alternate.meshes)
		LodTiers.park_rigid(alternate, tiers[index+1], self)
	var bounds: Array[Dictionary]=[]
	bounds.assign(definition.spheres)
	var selection:=LodSelection.new()
	selection.configure(self,trees,bounds,definition.thresholds,preferences,_switch_stock_lod_tier,_sample_stock_lod_bounds.bind(definition.spheres))
	return true

func _sample_stock_lod_bounds(tier: int, definitions: Array) -> Dictionary:
	if retired or _stock_lod_tiers==null or not rigs.entities.has(object_id):return {}
	var native_owner=rigs.entities[object_id].models[0].native_owner
	return LodBounds.evaluate(definitions[tier].animated_parts,native_owner.pose)

func _switch_stock_lod_tier(tier: int) -> bool:
	if retired or _stock_lod_tiers==null or not _stock_lod_tiers.activate(tier):return false
	var model: Dictionary=rigs.entities[object_id].models[0]
	rigs._emit_native_events(object_id,0,model)
	return true

func retire() -> void:
	if _stock_lod_tiers!=null:_stock_lod_tiers.clear()
	_stock_lod_tiers=null
	_pick_bundle={};_pick_pool=null;pick_surfaces.clear()
	super.retire()

func snapshot_placeable() -> Dictionary:
	return {"received_animation": received_animation, "received_speed": received_speed,"identified_original_blocker":identified_blocker,"show_blocker_diagnostic":show_blocker, "playback": rigs.playback_state(object_id, 0) if is_instance_valid(rigs) else {}, "stats": placeable_stats.duplicate(true), "retired": retired}
