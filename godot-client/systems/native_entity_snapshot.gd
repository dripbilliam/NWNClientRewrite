extends RefCounted
# Explicit local diagnostic only. Never starts playback, resolves/builds a lazy
# clip, advances clocks or serializes live Nodes/Resources/Callables.
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const EFFECT_OWNER_PATH := "res://systems/native_render/effect_world.gd"
const TYPE5_STOP_RECEIPT := &"native_type5_stop_receipt"
const MAX_EFFECT_MEMBERS := 512
const MAX_VISUAL_MODELS := 32
const MAX_EMITTER_PARTS := 512

static func property(owner: Object,key: String,fallback: Variant=null) -> Variant:
	if not is_instance_valid(owner): return fallback
	for field in owner.get_property_list():
		if str(field.name)==key: return owner.get(key)
	return fallback

static func opacity_snapshot(world: Node, id: int, source: Dictionary, actor: Node) -> Dictionary:
	var installed: Dictionary = property(world, "installed", {})
	var desired: Dictionary = property(world, "desired", {})
	var installed_key: Variant = installed.get(id)
	var desired_key: Variant = desired.get(id, {}).get("key")
	var target_live: bool = is_instance_valid(actor) and not actor.is_queued_for_deletion() \
		and not bool(property(actor, "retired", false)) and property(world, "instances", {}).get(id) == actor
	var keys_match: Variant = null
	var target_presentation := "unknown"
	if installed_key is String and not installed_key.is_empty() and desired_key is String and not desired_key.is_empty():
		keys_match = installed_key == desired_key
		if target_live:
			target_presentation = "current" if keys_match else "incumbent-replacement-pending"
	var target_current := target_presentation == "current"
	var result := {"target_instance_id": str(actor.get_instance_id()) if is_instance_valid(actor) else null,
		"target_current": target_current, "target_presentation": target_presentation,
		"installed_matches_desired": keys_match, "desired_target_lifetime": Lifetime.token(source),
		"target_scene": {"available": false, "reason": "live-render-target-unavailable"},
		"model_alpha": {"available": false, "reason": "live-render-target-unavailable"},
		"last_type5_stop": {"available": false, "reason": "live-render-target-unavailable"},
		"effects": {"available": false, "reason": "effect-owner-unavailable"}}
	if target_live:
		if actor is Node3D:
			var inside_tree := actor.is_inside_tree()
			var transform_values: Variant = null
			if inside_tree:
				var pose: Transform3D = actor.global_transform
				transform_values = [
					[pose.basis.x.x, pose.basis.x.y, pose.basis.x.z],
					[pose.basis.y.x, pose.basis.y.y, pose.basis.y.z],
					[pose.basis.z.x, pose.basis.z.y, pose.basis.z.z],
					[pose.origin.x, pose.origin.y, pose.origin.z],
				]
			result.target_scene = {"available": true, "inside_tree": inside_tree,
				"visible": actor.visible, "visible_in_tree": actor.is_visible_in_tree(),
				"native_fade_blocked": actor.get_meta("native_fade_blocked") if actor.has_meta("native_fade_blocked") else null,
				"global_transform_columns": transform_values}
		var owner_kind := "actor_alpha"
		var owner: Variant = property(actor, owner_kind)
		if not is_instance_valid(owner):
			owner_kind = "renderer_alpha"
			owner = property(actor, owner_kind)
		if is_instance_valid(owner) and not bool(property(owner, "closed", true)):
			result.model_alpha = {"available": true, "owner": owner_kind, "state": owner.snapshot()}
		else:
			result.model_alpha.reason = "actor-alpha-owner-unavailable"
		result.target_emitters = model_emitters(actor, id)
		result.last_type5_stop = type5_stop_snapshot(actor, id, source)
	result.effects = effect_opacity_snapshot(world, id, source, actor, target_live, target_current, installed_key)
	return result

static func type5_stop_snapshot(actor: Node, id: int, source: Dictionary) -> Dictionary:
	if not actor.has_meta(TYPE5_STOP_RECEIPT):
		return {"available": false, "reason": "no-type5-stop-receipt"}
	var receipt: Variant = actor.get_meta(TYPE5_STOP_RECEIPT)
	if not receipt is Dictionary or not is_same(receipt.get("target_id"), id):
		return {"available": false, "reason": "type5-stop-receipt-target-mismatch"}
	var lifetime: Variant = receipt.get("presentation_lifetime")
	if not Lifetime.matches(source, lifetime) or not (lifetime[0][1] or lifetime[1][1]):
		return {"available": false, "reason": "type5-stop-receipt-lifetime-unverified"}
	if not receipt.get("effect_id") is int or not receipt.get("visual_id") is int \
		or receipt.get("outcome") not in ["published", "rejected"] \
		or not receipt.get("reason") is String or not receipt.get("installed_matches_desired") is bool:
		return {"available": false, "reason": "type5-stop-receipt-malformed"}
	return {"available": true, "effect_id": receipt.effect_id, "visual_id": receipt.visual_id,
		"target_id": receipt.target_id, "outcome": receipt.outcome, "reason": receipt.reason.left(160),
		"installed_matches_desired": receipt.installed_matches_desired}

static func effect_opacity_snapshot(world: Node, id: int, source: Dictionary, actor: Node, target_live: bool,
		target_current: bool, installed_key: Variant) -> Dictionary:
	var effects: Variant = property(world, "effects")
	if not is_instance_valid(effects) or effects.get_script() == null or effects.get_script().resource_path != EFFECT_OWNER_PATH \
		or effects.closed or effects.world != world:
		return {"available": false, "reason": "effect-owner-unavailable"}
	var perception := perception_owner_snapshot(effects.perception_visuals, int(property(world, "controlled_id", -1)), id, source)
	var perception_id: Variant = perception.get("effect_id")
	var members: Array = effects._member_entries(id, 0, false)
	var result := {"available": true, "rows": [], "truncated": members.size() > MAX_EFFECT_MEMBERS,
		"unprepared_members": 0, "observer_visual_6": perception,
		"visual_models": [], "visual_models_truncated": false}
	for index in mini(members.size(), MAX_EFFECT_MEMBERS):
		var entry: Dictionary = members[index]
		if entry.actor != id or entry.privateToken != 0 or entry.areaVisual \
			or not is_same(effects.entries.get(entry.id), entry) or not effects._bound(entry):
			continue
		var runtime: Variant = entry.runtime
		var prepared: bool = is_instance_valid(runtime) and not runtime.closed
		var state: Dictionary = runtime.state if prepared else {}
		var observer_owned: bool = perception_id == entry.id and entry.visual == 6
		if not prepared:
			result.unprepared_members += 1
		elif target_live:
			append_visual_models(result, effects.models, entry, runtime.models, actor)
		if state.get("programType10d") != 5 and not observer_owned: continue
		var phase: Variant = state.get("programPhaseFa")
		var programs: Array = state.get("programsD0", [])
		var program: Variant = programs[int(phase) - 1] if phase is int and phase > 0 and phase <= programs.size() else null
		var binding: Variant = entry.binding
		result.rows.append({"effect_id": entry.id, "visual_id": entry.visual, "runtime_available": prepared,
			"retiring": entry.removed or state.get("retiringE8", 0) != 0 or state.get("finishedF4", 0) != 0,
			"program_type": state.get("programType10d"), "program_id": program if program != 65535 else null,
			"program_phase": phase, "program_remaining_ms": state.get("programRemainingCc"),
			"alpha_phase": state.get("alphaPhaseFb"), "alpha": state.get("field100"),
			"minimum_alpha": state.get("field104"), "scope": state.get("scope10c"),
			"attached": state.get("attached114"), "finished": state.get("finishedF4"),
			"target_object_id": entry.actor, "runtime_target_id": state.get("target54"),
			"binding_instance_id": str(binding.get_instance_id()) if is_instance_valid(binding) else null,
			"binding_matches_current_target": target_current and is_instance_valid(binding) and binding == actor,
			"binding_matches_live_target": target_live and is_instance_valid(binding) and binding == actor,
			"alpha_lease": alpha_lease_snapshot(entry, binding, actor if target_live else null, installed_key),
			"observer_owned_visual_6": observer_owned})
	return result

static func alpha_lease_snapshot(entry: Dictionary, binding: Variant, live_actor: Node, installed_key: Variant) -> Dictionary:
	var lease: Variant = entry.get("alpha_lease")
	if not lease is Dictionary:
		return {"available": false, "reason": "no-alpha-lease"}
	var model: Variant = lease.get("model")
	var model_available := is_instance_valid(model)
	var key: Variant = lease.get("key")
	var key_matches: Variant = null
	if key is String and not key.is_empty() and installed_key is String and not installed_key.is_empty():
		key_matches = key == installed_key
	return {"available": true, "model_instance_id": str(model.get_instance_id()) if model_available else null,
		"model_matches_live_target": model_available and is_instance_valid(live_actor) and model == live_actor,
		"model_matches_binding": model_available and is_instance_valid(binding) and model == binding,
		"key_matches_installed": key_matches}

static func append_visual_models(result: Dictionary, published: Dictionary, entry: Dictionary, models: Dictionary, actor: Node) -> void:
	var checked := 0
	for model in models.values():
		if result.visual_models.size() >= MAX_VISUAL_MODELS or checked == MAX_VISUAL_MODELS:
			result.visual_models_truncated = true
			return
		checked += 1
		if not is_instance_valid(model) or model.retired or model.is_queued_for_deletion() or not model.has_meta("visual_model_id"): continue
		var id: Variant = model.get_meta("visual_model_id")
		var registration: Dictionary = published.get(id, {})
		if registration.get("model") != model or registration.get("effect") != entry.id: continue
		var anchor: Node3D = model.anchor_node
		var bundle: Dictionary = model.bundle_data
		result.visual_models.append({"effect_id": entry.id, "visual_id": entry.visual, "model_id": id,
			"model_instance_id": str(model.get_instance_id()), "resource": bundle.get("resource_name", bundle.get("value", {}).get("name")),
			"visible_in_tree": model.is_visible_in_tree(), "anchor_instance_id": str(anchor.get_instance_id()) if is_instance_valid(anchor) else null,
			"anchor_part": anchor.get_meta("native_part_name") if is_instance_valid(anchor) and anchor.has_meta("native_part_name") else null,
			"anchors_to_target": is_instance_valid(anchor) and (anchor == actor or actor.is_ancestor_of(anchor)),
			"emitters": model_emitters(model, 0)})

static func model_emitters(model: Node, id: int) -> Dictionary:
	var rigs: Variant = property(model, "rigs")
	if not is_instance_valid(rigs) or not rigs.entities.has(id):
		return {"available": false, "reason": "current-model-parts-unavailable"}
	var parts: Array = rigs.entities[id].get("model_parts", [])
	var model_names: Array = property(model, "model_names", [])
	var result := {"available": true, "rows": [], "truncated": false}
	var checked := 0
	for model_index in parts.size():
		for part_index in parts[model_index]:
			if checked == MAX_EMITTER_PARTS:
				result.truncated = true
				return result
			checked += 1
			var part: Node3D = rigs.node_at(id, int(part_index))
			if not is_instance_valid(part): continue
			var emitter: Variant = part.get_node_or_null("native_emitter")
			if not is_instance_valid(emitter) or emitter.retired: continue
			var source: Node3D = emitter.source
			var authored: Dictionary = emitter.original_properties
			var atlas: Dictionary = {"resource": authored.get("texture"), "columns": authored.get("xgrid"), "rows": authored.get("ygrid")}
			result.rows.append({"model_index": model_index, "model_resource": model_names[model_index] if model_index < model_names.size() else null,
				"part": part.get_meta("native_part_name") if part.has_meta("native_part_name") else null,
				"emitter_instance_id": str(emitter.get_instance_id()),
				"emitter_resource": emitter.origin_resource, "atlas": atlas, "bitmap_present": emitter.original_texture != null,
				"update": authored.get("update"), "render": authored.get("render"), "blend": authored.get("blend"),
				"visible_in_tree": emitter.is_visible_in_tree(), "failure": emitter.failure,
				"source_instance_id": str(source.get_instance_id()) if is_instance_valid(source) else null,
				"source_in_model": is_instance_valid(source) and (source == model or model.is_ancestor_of(source)),
				"configured_source_opacity": emitter._state.get("source50", {}).get("opacity108"),
				"compiled_owner_present": is_instance_valid(emitter.native_owner)})
	return result

static func perception_owner_snapshot(owner: Variant, controlled: int, id: int, source: Dictionary) -> Dictionary:
	if not is_instance_valid(owner) or owner._closed or owner._controlled != controlled:
		return {"available": false, "reason": "observer-visual-owner-unavailable"}
	var entry: Dictionary = owner._entries.get(id, {})
	if entry.is_empty():
		return {"available": true, "controlled_id": controlled, "effect_id": null}
	if not Lifetime.matches(source, entry.lifetime):
		return {"available": false, "reason": "observer-visual-lifetime-mismatch"}
	var flags: Variant = entry.get("accepted", {}).get("flags")
	return {"available": true, "controlled_id": controlled, "effect_id": entry.effect if entry.effect > 0 else null,
		"accepted_flags": flags.duplicate() if flags is Array else null}

static func capture(world: Node,id: int,label: String="") -> Dictionary:
	if not is_instance_valid(world) or bool(property(world,"closed",false)) or bool(property(world,"retiring",false)): return {"error":"No active world"}
	var desired: Dictionary=property(world,"desired",{})
	if not desired.has(id): return {"error":"Entity is no longer in this world"}
	var source: Dictionary=desired[id].get("object",{})
	var instances: Dictionary=property(world,"instances",{})
	var actor: Node=instances.get(id)
	var wire: Dictionary=source.get("replicated",{}); var state: Dictionary={}
	for key in ["position","orientation","animation","animationSpeed","animationTime","path","walkRate","runRate","actionFlag","facingTarget","visibility"]:
		if wire.has(key): state[key]=wire[key].duplicate(true) if wire[key] is Dictionary or wire[key] is Array else wire[key]
	var result:={"version":1,"kind":"native-entity-inspection","at_unix_ms":int(Time.get_unix_time_from_system()*1000),"generation":int(property(world,"generation",-1)),"area_id":int(property(world,"area_id",-1)),"id":id,"name":label,"object_type":int(source.get("objectType",-1)),"rendered":is_instance_valid(actor),"appearance":source.get("appearance",{}).duplicate(true),"replicated":state,"models":[],"scope":"Explicit local entity diagnostic; received state and current private playback metadata, no server commands or model/clip preparation"}
	result.opacity = opacity_snapshot(world, id, source, actor)
	if not is_instance_valid(actor): return result
	result.scene={"visible":actor.is_visible_in_tree() if actor is Node3D else false,"can_process":actor.can_process(),"process_mode":actor.process_mode,"failure":str(property(actor,"failure",""))}
	result.model_names=property(actor,"model_names",[]).duplicate()
	result.animation_sources=property(actor,"source_dependencies",[]).duplicate(true)
	var rigs: Node=property(actor,"rigs")
	if not is_instance_valid(rigs): return result
	var entities: Dictionary=property(rigs,"entities",{})
	var entry: Dictionary=entities.get(id,{})
	var stats: Dictionary=property(rigs,"stats",{})
	result.rig={"processing":rigs.is_processing(),"animation":int(entry.get("animation",-1)),"side":int(entry.get("side",-1)),"body_type":int(entry.get("body_type",-1)),"context":entry.get("context",{}).duplicate(true),"part_count":entry.get("authored_names",[]).size(),"missing_requested_clips":stats.get("missing_requested_clips",[]).duplicate(),"failures":stats.get("failures",[]).duplicate(),"pose_frames":int(stats.get("pose_frames",0))}
	var requested:=""
	if rigs.has_method("clip_name"): requested=rigs.clip_name(id,int(entry.get("animation",-1)))
	var models: Array=entry.get("models",[])
	for index in models.size():
		var model: Dictionary=models[index]; var asset: Dictionary=model.get("asset_source",{})
		var available: Array=[]
		for clip in asset.get("clips",[]):
			var name:=str(clip.get("name",""))
			if not name.is_empty() and not available.has(name): available.append(name)
		available.sort()
		var active:=str(model.get("clip",""))
		var player: AnimationPlayer=model.get("player")
		result.models.append({"index":index,"resource":str(result.model_names[index]) if index<result.model_names.size() else str(asset.get("name","")),"follow":bool(model.get("follow",false)),"requested_clip":requested,"requested_available":available.has(requested),"active_clip":active,"active_available":available.has(active),"time":float(model.get("last_time",0)),"speed":float(model.get("speed",1)),"loop":bool(model.get("loop",false)),"serial":int(model.get("play_serial",0)),"native_owner":model.get("native_owner")!=null,"player_present":is_instance_valid(player),"player_playing":player.is_playing() if is_instance_valid(player) else false,"instantiated_clips":model.get("names",{}).keys(),"available_clips":available})
	return result
