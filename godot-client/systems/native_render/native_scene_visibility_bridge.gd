extends RefCounted
# Connects the boundary-driven scene-reveal owner to existing World/effect/
# actor-alpha owners. This is not an entity store, timer, generic hide policy or
# a guessed replacement for native scene virtuals/tile fog.
const Reveal=preload("res://systems/native_render/native_scene_visibility.gd")
const Fade=preload("res://systems/native_render/visibility/reveal_fade.gd")
const Perception=preload("res://systems/native_render/visibility/perception_latch.gd")
const Alpha=preload("res://systems/native_render/visibility/alpha_program.gd")
const Lifetime=preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
const EFFECT_OWNER="res://systems/native_render/effect_world.gd"
const LiveWorld = preload("res://systems/native_render/live_world.gd")
const SessionWorld = preload("res://systems/native_render/live_world_pending_appearances.gd")
const StockRuntime = preload("res://systems/visual_runtime.gd")
const NO_ALPHA_OVERRIDE_WORD := 0xbf800000
const HALF_ALPHA_WORD := 0x3f000000
# Paired with the upper DWORD of scene_visibility_fade.hpp.
const FACT_CREATURE := 1 << 8
const FACT_PLAYER_PRESENT := (1 << 9) | (1 << 10)
const FACT_PERCEPTION := 1 << 11
const FACT_FIELDS := 1 << 15
const FACT_FIELDS_HALF := 1 << 16
const FACT_EFFECT := 1 << 17
var _world: WeakRef
var _scope: Dictionary={}
var _ports: Dictionary={}
var _scope_current_reads_only := false
var _scope_current_is_pure := false
var _checked_scope: Callable
var _fade_perception: Callable
var _fade_creature_state: Callable
var _fade_objects: Callable
var _checked_fade_state: Callable
var _perception_inputs: Dictionary = {}
var _owner
var _closed:=true
var _issues: Array=[]
var stats:={"targets":0,"fade_direct_targets":0,"fade_perception_reuses":0,"fade_empty_effect_reads":0,"effect_queries":0,"effect_members":0,"alpha_publications":0,"scene_publications":0,"fog_publications":0,"unavailable":0,"stale":0,"timing_unavailable":0}

static func _uint(value: Variant,maximum: int=4294967295) -> bool:
	if value is int: return value >= 0 and value <= maximum
	return value is float and is_finite(value) and value >= 0 and value <= maximum and value == floor(value)

func _unavailable(reason: String,id: int=-1) -> Dictionary:
	stats.unavailable+=1
	if _issues.size()<64:_issues.append({"reason":reason,"id":id})
	return {"available":false,"accepted":false,"reason":reason}

func configure(world: Node,scope: Dictionary,area: Dictionary,ports: Dictionary) -> Dictionary:
	if not _closed or _owner!=null:return _unavailable("bridge-already-configured")
	var normalized:=Reveal.scope_value(scope,true)
	if not is_instance_valid(world) or normalized.is_empty():return _unavailable("world-scope-unavailable")
	for key in ["scope_current","tile_center"]:
		if not ports.get(key) is Callable or not ports[key].is_valid():return _unavailable("required-owner-port-unavailable/"+key)
	_world=weakref(world);_scope=normalized;_ports=ports.duplicate();_closed=false
	_scope_current_reads_only = ports.get("scope_current_reads_only") == true
	_scope_current_is_pure = ports.get("scope_current_is_pure") == true
	_owner=Reveal.new()
	var reveal_listener: Variant=_ports.get("tab_reveal_phase_changed")
	if reveal_listener is Callable and reveal_listener.is_valid():_owner.tab_reveal_phase_changed.connect(reveal_listener)
	var callbacks := {"scope_current":_scope_current,"scope_current_reads_only":true,"scope_current_is_pure":_scope_current_is_pure,"tile_center":_tile_center,"stock_tile_grid":_ports.get("stock_tile_grid") == true,"target_alpha":target_alpha,"publish":publish,"publish_alpha_word":publish_alpha_word,"tile_fog":_tile_fog}
	var perception: Variant = _ports.get("fade_perception")
	var creature_state: Variant = _ports.get("fade_creature_state")
	if _scope_current_is_pure and perception is Callable and perception.is_valid() and creature_state is Callable and creature_state.is_valid():
		_fade_perception = perception
		_fade_creature_state = creature_state
		callbacks.target_alpha_word = target_alpha_word
		callbacks.target_alpha_facts = target_alpha_facts
		callbacks.target_effect_word = target_effect_word
		var checked_scope: Variant = ports.get("checked_scope")
		if checked_scope is Callable and checked_scope.is_valid():
			_checked_scope = checked_scope
			if ports.get("fade_objects") is Callable and ports.get("checked_fade_state") is Callable:
				_fade_objects = ports.fade_objects
				_checked_fade_state = ports.checked_fade_state
			callbacks.stock_fade_inputs = true
			callbacks.checked_alpha_facts = _checked_alpha_facts
			callbacks.publish_checked_alpha = _publish_checked_alpha
	var result: Dictionary=_owner.configure(world,_scope,area,callbacks)
	if not result.available:
		_owner.close();_owner=null;_world=null;_scope={};_ports={};_closed=true
		_checked_scope = Callable()
		_fade_perception = Callable()
		_fade_creature_state = Callable()
	else:
		# The owner froze the scope and its nested lifetime at configuration.
		_scope = _owner._scope
	return result

func _current() -> Node:
	var world: Node=_world.get_ref() if _world!=null else null
	if _closed or not is_instance_valid(world) or world.get(&"closed")==true or world.get(&"retiring")==true:return null
	if world.get(&"generation")!=_scope.area_generation or world.get(&"area_id")!=_scope.area_id or world.get(&"controlled_id")!=_scope.controlled_id:return null
	var desired: Variant=world.get(&"desired")
	if not desired is Dictionary:return null
	var row: Variant=desired.get(_scope.controlled_id)
	if not row is Dictionary:return null
	var source: Variant=row.get("object")
	if not source is Dictionary or not Lifetime.matches(source,_scope.controlled_lifetime):return null
	# The session can borrow this world's validated generation and IDs,
	# but must still check its own connection and UI-side lifetime.
	if _checked_scope.is_valid():
		var accepted_world: bool = _checked_scope.call(_scope,world) == true
		return world if accepted_world and not _closed and _world != null and _world.get_ref() == world else null
	# Only the runtime-owned check borrows the immutable scope.
	var scope := _scope if _scope_current_reads_only else _scope.duplicate(true)
	var accepted: Variant=_ports.scope_current.call(scope)
	return world if accepted==true and not _closed and _world!=null and _world.get_ref()==world else null

func _scope_current(scope: Dictionary) -> bool:
	return (is_same(scope,_scope) or scope==_scope) and _current()!=null

func _source(id: int,lifetime: Array,checked_world: Node = null) -> Dictionary:
	var world := checked_world if checked_world != null else _current()
	if world==null:return {}
	var desired: Variant=world.get("desired")
	var row: Variant=desired.get(id)
	if not row is Dictionary:return {}
	var source: Variant=row.get("object")
	if not source is Dictionary:return {}
	if source.get("replicationRemoved",false) or source.get("areaId")!=_scope.area_id or source.get("id")!=id or not Lifetime.matches(source,lifetime):return {}
	return source

func _tile_center(index: int,x: int,y: int) -> Variant:
	if _current()==null:return null
	var result: Variant=_ports.tile_center.call(index,x,y)
	return result if _current()!=null else null

func _port(name: String,args: Array) -> Variant:
	if _current()==null:return null
	var callback: Variant=_ports.get(name)
	if not callback is Callable or not callback.is_valid():return null
	var result: Variant=callback.callv(args)
	return result if _current()!=null else null

func effect_override(id: int,lifetime: Array) -> Dictionary:
	# Original763420 iterates the existing native effect list backwards. Do not
	# infer this from rendered opacity or reuse the general attach selector.
	var world := _current() if _scope_current_is_pure else null
	if _scope_current_is_pure and world == null: return _unavailable("effect-target-lifetime-retired",id)
	var source := _source(id,lifetime,world)
	if source.is_empty():
		return _unavailable("effect-target-lifetime-retired",id)
	if world == null:
		world = _current()
	if world == null:
		return _unavailable("native-effect-owner-unavailable",id)
	var effects: Variant = world.get("effects")
	if not is_instance_valid(effects) or effects.get("closed")==true or effects.get_script()==null or effects.get_script().resource_path!=EFFECT_OWNER:return _unavailable("native-effect-owner-unavailable",id)
	if not effects.has_method("_member_entries") or not effects.has_method("_bound"):return _unavailable("native-effect-list-unavailable",id)
	# The indexed owner exposes a callback-free membership read. Unknown
	# runtime getters still need a snapshot and the per-member checks below.
	var borrowed: bool = _scope_current_is_pure and effects.get("indexed_membership") == true
	var members: Variant=effects.call("_member_entries",id,0,not borrowed)
	if not members is Array:return _unavailable("native-effect-list-unavailable",id)
	stats.effect_queries+=1
	if borrowed:
		if members.is_empty():
			return _effect_metadata(255, NO_ALPHA_OVERRIDE_WORD)
		if _plain_effect_owner(world,effects):
			var direct: Variant = _select_effect_alpha(id,lifetime,world,effects,members,source)
			if direct is int: return _effect_metadata(direct >> 32, direct & Alpha.UINT32_MAX)
		members = members.duplicate()
	return _select_effect_alpha(id,lifetime,world,effects,members)

static func _effect_metadata(priority: int, word: int) -> Dictionary:
	return {"available":true,"alpha_word":word,"selected":priority!=255,"scope":priority if priority!=255 else null,
		"source":"native-reverse-attached-type5-selector763420"}

func _plain_effect_owner(world: Node, effects: Node) -> bool:
	# Both the base world and the session's pending-appearance planner
	# inherit the same plain desired dictionary. Never borrow custom getters.
	var script: Variant = world.get_script()
	return _checked_scope.is_valid() and (script == SessionWorld or script == LiveWorld) and effects.world == world

func _select_effect_alpha(id: int, lifetime: Array, world: Node, effects: Node, members: Array,
		source: Dictionary = Reveal.MISSING_RECORD) -> Variant:
	# nwmain 0x140763420. Walk the actor list from the tail once. The first
	# reverse encounter wins ties. The native loop continues even at scope 0.
	var plain := not source.is_empty()
	var records: Dictionary = effects.records if plain else Reveal.MISSING_RECORD
	var native_lifetime: Variant = source.get("nativeLifetime",0)
	var priority := 255
	var selected: Variant = null
	for at in range(members.size()-1,-1,-1):
		if not plain:
			if _source(id,lifetime).is_empty() or _current()!=world or world.get("effects")!=effects:
				return _unavailable("effect-owner-retired-during-query",id)
			stats.effect_members += 1
		var entry: Variant = members[at]
		var key: Variant = entry.get("id") if entry is Dictionary else null
		if not key is int:
			return Reveal.MISSING_RECORD if plain else _unavailable("malformed-native-effect-member",id)
		if entry.get("actor")!=id or entry.get("privateToken")!=0 or entry.get("areaVisual")==true: continue
		if not plain and not effects.call("_bound",entry): continue
		var runtime: Variant = entry.get("runtime")
		# Check identity at the point of use. Only a custom getter needs a
		# snapshot before it can run, so do not pre-scan the stock list.
		if not is_instance_valid(runtime) or (plain and runtime.get_script() != StockRuntime) or runtime.get("closed")==true:
			return Reveal.MISSING_RECORD if plain else _unavailable("native-effect-not-prepared",id)
		var state: Variant = runtime.get("state")
		# Match the conditional loads at 0x14076346c..0x140763496. Fields
		# behind an untaken branch are irrelevant, even during preparation.
		var program: Variant = state.get("programType10d") if state is Dictionary else null
		if not _uint(program,255):
			return Reveal.MISSING_RECORD if plain else _unavailable("native-effect-state-unavailable",id)
		if program != 5: continue
		var finished: Variant = state.get("finishedF4")
		if not _uint(finished):
			return Reveal.MISSING_RECORD if plain else _unavailable("native-effect-state-unavailable",id)
		if finished != 0: continue
		var attached: Variant = state.get("attached114")
		if not _uint(attached):
			return Reveal.MISSING_RECORD if plain else _unavailable("native-alpha-effect-state-unavailable",id)
		if attached == 0: continue
		var scope: Variant = state.get("scope10c")
		if not _uint(scope,255):
			return Reveal.MISSING_RECORD if plain else _unavailable("native-alpha-effect-state-unavailable",id)
		if scope >= priority: continue
		if plain:
			# The binary owns a list per physical actor. Our bucket uses IDs.
			# Only a potential winner needs to prove it still belongs to this actor.
			var record: Variant = records.get(key)
			if record == null: continue
			if not record is Dictionary or not record.has("lifetime"): return Reveal.MISSING_RECORD
			if record.lifetime != native_lifetime: continue
			if record.has("presentation_lifetime") and not Lifetime.matches(source,record.presentation_lifetime): continue
		var alpha: Variant = state.get("field100")
		if not alpha is int and not alpha is float:
			return Reveal.MISSING_RECORD if plain else _unavailable("native-alpha-effect-word-unavailable",id)
		selected = alpha
		priority = int(scope)
	if plain:
		stats.effect_members += members.size()
	elif _source(id,lifetime).is_empty() or _current()!=world or world.get("effects")!=effects:
		return _unavailable("effect-owner-retired-during-query",id)
	var word := NO_ALPHA_OVERRIDE_WORD if selected == null else Alpha.word(float(selected))
	# Only the public API needs the dictionary. Scope 255 denotes no selection,
	# distinct from a winning effect whose own alpha is the -1.0 sentinel.
	if plain: return (priority << 32) | word
	return _effect_metadata(priority,word)

func _fade_flags(id: int, visibility: Dictionary) -> int:
	var record: Dictionary = _perception_inputs.get(id, Reveal.MISSING_RECORD)
	if record.is_empty():
		record = {"key":str(id), "flags":[], "word":0}
		_perception_inputs[id] = record
	var flags: Variant = visibility.get(record.key, visibility.get(id))
	if flags == null: return 0
	if flags is Array and flags.size() == 3 and record.flags.size() == 3 \
			and is_same(flags[0],record.flags[0]) and is_same(flags[1],record.flags[1]) and is_same(flags[2],record.flags[2]):
		stats.fade_perception_reuses += 1
		return record.word
	var parsed: Variant = Perception.flags_value(flags)
	if parsed == null: return -1
	# Copy the three received values so an in-place change can invalidate.
	record.flags = flags.duplicate()
	record.word = int(parsed[0]) | (int(parsed[1]) << 1) | (int(parsed[2]) << 2)
	return record.word

static func _flags_detected(flags: int) -> bool:
	return (flags & 4) != 0 or (flags & 3) == 1

func _empty_public_effects(world: Node, id: int) -> bool:
	var effects: Variant = world.get("effects")
	return is_instance_valid(effects) and effects.get_script() != null \
		and effects.get_script().resource_path == EFFECT_OWNER and effects.call("stock_reveal_effect_absent",id) == true

func target_alpha_facts(id: int, lifetime: Array, revealed: int) -> int:
	# Validate the production inputs without running a live effect selector.
	# A valid prefix with no effect word defers only that last ordered read.
	var world := _current()
	if world == null or (revealed != 0 and revealed != 1): return -1
	var source := _source(id,lifetime,world)
	return _live_alpha_facts(world,id,lifetime,revealed,source)

func _checked_alpha_facts(id: int, lifetime: Array, revealed: int, source: Dictionary) -> int:
	# The visibility owner has checked the live source immediately before
	# this call. Read current perception, creature fields and effects in order.
	var world: Node = _world.get_ref() if _world != null else null
	if _closed or world == null or (revealed != 0 and revealed != 1): return -1
	return _live_alpha_facts(world,id,lifetime,revealed,source)

func _creature_facts(id: int, lifetime: Array, source: Dictionary) -> int:
	# The stock readers use a single current UI table per target. Do not
	# retain it over a callback, a second terminal read or another entity.
	var objects: Dictionary = Reveal.MISSING_RECORD
	var visibility: Variant
	var borrowed := _fade_objects.is_valid() and _checked_fade_state.is_valid()
	if borrowed:
		objects = _fade_objects.call()
		var controlled: Variant = objects.get(_scope.controlled_id)
		if not controlled is Dictionary: return -1
		var player: Variant = controlled.get("playerState")
		if not player is Dictionary: return -1
		visibility = player.get("visibility")
	else:
		visibility = _fade_perception.call()
	if not visibility is Dictionary: return -1
	var perception := _fade_flags(id,visibility)
	if perception < 0: return -1
	var flags := FACT_CREATURE | FACT_PLAYER_PRESENT | FACT_PERCEPTION | (perception << 12)
	if _flags_detected(perception): return flags
	var fields: Variant
	if borrowed:
		var actor: Variant = objects.get(id)
		if not is_same(actor,source) and (not actor is Dictionary or actor.get("id") != id \
				or not Lifetime.matches(actor,lifetime)): return -1
		fields = _checked_fade_state.call(id,lifetime)
	else:
		fields = _fade_creature_state.call(id,lifetime)
	if not fields is int or (fields != 0 and fields != 1): return -1
	return flags | FACT_FIELDS | (FACT_FIELDS_HALF if fields == 1 else 0)

func _live_alpha_facts(world: Node, id: int, lifetime: Array, revealed: int, source: Dictionary) -> int:
	if not _uint(source.get("objectType"),255): return -1
	var flags := revealed
	if int(source.objectType) == 5:
		var creature := _creature_facts(id,lifetime,source)
		if creature < 0: return -1
		flags |= creature
		if (flags & FACT_FIELDS) == 0 or (flags & FACT_FIELDS_HALF) != 0: return flags << 32
	if revealed == 0: return flags << 32
	# Read the actor bucket once. A custom getter must run at the guarded
	# resolver below this facts pass, never while borrowing the live list.
	var effects: Variant = world.get(&"effects")
	if is_instance_valid(effects) and effects.get_script() != null \
			and effects.get_script().resource_path == EFFECT_OWNER and effects.indexed_membership and not effects.closed:
		var members: Array = effects._member_entries(id,0,false)
		if members.is_empty(): return ((flags | FACT_EFFECT) << 32) | NO_ALPHA_OVERRIDE_WORD
		if _plain_effect_owner(world,effects):
			var result: Variant = _select_effect_alpha(id,lifetime,world,effects,members,source)
			if result is int:
				stats.effect_queries += 1
				stats.targets += 1
				stats.fade_direct_targets += 1
				return ((flags | FACT_EFFECT) << 32) | (result & Alpha.UINT32_MAX)
	return flags << 32

func target_effect_word(id: int, lifetime: Array) -> int:
	stats.targets += 1
	stats.fade_direct_targets += 1
	return _target_effect_word(id,lifetime)

func _target_effect_word(id: int, lifetime: Array) -> int:
	var effect := effect_override(id,lifetime)
	if not effect.available or _source(id,lifetime).is_empty(): return -1
	return Alpha.ONE_WORD if effect.alpha_word == NO_ALPHA_OVERRIDE_WORD else int(effect.alpha_word)

func target_alpha_word(id: int, lifetime: Array, revealed: int) -> int:
	# The production ports read admitted state synchronously. Resolve stable
	# perception/constructor cases without building a target request dictionary.
	if not _fade_perception.is_valid() or (revealed != 0 and revealed != 1):
		return _full_target_word(id,lifetime,revealed)
	var world := _current()
	if world == null: return -1
	var source := _source(id,lifetime,world)
	if not _uint(source.get("objectType"),255):
		return _full_target_word(id,lifetime,revealed)
	if int(source.objectType) == 5:
		var flags := _creature_facts(id,lifetime,source)
		if flags < 0: return _full_target_word(id,lifetime,revealed)
		if (flags & FACT_FIELDS) == 0 or (flags & FACT_FIELDS_HALF) != 0:
			stats.targets += 1
			stats.fade_direct_targets += 1
			return HALF_ALPHA_WORD
	stats.targets += 1
	stats.fade_direct_targets += 1
	if revealed == 0: return 0
	if _empty_public_effects(world,id):
		stats.fade_empty_effect_reads += 1
		return Alpha.ONE_WORD
	return _target_effect_word(id,lifetime)

func _full_target_word(id: int, lifetime: Array, revealed: int) -> int:
	var result := target_alpha(id,lifetime,revealed)
	return int(result.alpha_word) if result.available else -1

func target_alpha(id: int,lifetime: Array,revealed: int) -> Dictionary:
	var source:=_source(id,lifetime)
	if source.is_empty():return _unavailable("target-lifetime-retired",id)
	if not _uint(source.get("objectType"),255):return _unavailable("target-kind-unavailable",id)
	stats.targets+=1
	var input:={"is_creature":int(source.objectType)==5,"revealed":revealed}
	if not input.is_creature:
		var immediate:=Fade.target_alpha(input)
		if immediate.available:return immediate
	else:
		# Presence belongs to the admitted PlayerInfo owner; an absent visibility
		# key or empty Dictionary is not proof that PlayerInfo is absent.
		var player: Variant=_port("player_info",[])
		if not player is Dictionary or player.get("available")!=true or not player.get("present") is bool:return _unavailable("native-player-info-presence-unavailable",id)
		input.player_info_present=player.present
		if player.present:
			var visibility: Variant=player.get("visibility")
			if not visibility is Dictionary:return _unavailable("native-player-info-perception-unavailable",id)
			var flags: Variant=visibility.get(str(id),visibility.get(id))
			input.matching_perception_present=flags!=null
			if flags!=null:input.perception=flags
			# Let the original pure branch return.5 before requesting fields it
			# does not read in that branch. No default110/114 is manufactured.
			var early:=Fade.target_alpha(input)
			if early.available:return early
			var fields: Variant=_port("creature_fields",[id,lifetime.duplicate(true)])
			if fields is Dictionary and fields.get("available")==true:
				for key in ["creature110","creature114"]:
					if fields.has(key):input[key]=fields[key]
			var before_override:=Fade.target_alpha(input)
			if before_override.available:return before_override
			for key in ["creature110","creature114"]:
				if not _uint(input.get(key)):return _unavailable("native-creature-state-unavailable/"+key,id)
	var effect:=effect_override(id,lifetime)
	if not effect.available:return effect
	input.effect_override_word=effect.alpha_word
	if _source(id,lifetime).is_empty():return _unavailable("target-retired-during-provider",id)
	var result:=Fade.target_alpha(input)
	return result if result.available else _unavailable("native-target-fields-unavailable",id)

func publish_alpha_word(id: int,lifetime: Array,word: int) -> bool:
	var world: Node
	if _scope_current_is_pure:
		world = _current()
	if (_scope_current_is_pure and world == null) or _source(id,lifetime,world).is_empty():
		stats.stale+=1
		return false
	if world == null: world = _current()
	if word < 0 or word > Alpha.UINT32_MAX or world == null: return false
	return _publish_alpha_instance(world,id,lifetime,word)

func _publish_checked_alpha(id: int,lifetime: Array,word: int) -> bool:
	# Private scene-fade owner has validated this world and lifetime at
	# this exact step. Never borrow across the physical setter below.
	var world: Node = _world.get_ref() if _world != null else null
	if _closed or world == null or word < 0 or word > Alpha.UINT32_MAX: return false
	return _publish_alpha_instance(world,id,lifetime,word)

func _publish_alpha_instance(world: Node,id: int,lifetime: Array,word: int) -> bool:
	var desired: Dictionary = world.get("desired")
	var installed: Variant = world.get("installed")
	var instances: Variant = world.get("instances")
	if not installed is Dictionary or not instances is Dictionary or not installed.has(id) or str(installed[id]) != str(desired[id].get("key","")): return false
	var instance: Variant = instances.get(id)
	if not is_instance_valid(instance) or instance.get("retired") == true: return false
	var accepted: Variant
	if instance.has_method("set_renderer_visibility_fade_word"):
		accepted = instance.call("set_renderer_visibility_fade_word",word)
	else:
		if not instance.has_method("set_renderer_alpha") or not instance.has_method("renderer_alpha_model_indices"): return false
		var indices: Variant = instance.call("renderer_alpha_model_indices")
		if not indices is Array or indices.is_empty(): return false
		# Legacy model enumeration can synchronously replace the actor or
		# retire its session. Never apply its list to a stale binding.
		if not is_instance_valid(instance) or instance.is_queued_for_deletion() or instance.get(&"retired") == true:
			return false
		if _current() != world or _source(id,lifetime,world).is_empty(): return false
		installed = world.get(&"installed")
		instances = world.get(&"instances")
		if not instances is Dictionary or instances.get(id) != instance or not installed is Dictionary \
				or not installed.has(id) or str(installed[id]) != str(world.get(&"desired")[id].get("key","")):
			return false
		accepted = instance.call("set_renderer_alpha",Alpha.scalar(word),indices)
	if accepted != true or _source(id,lifetime).is_empty() or world.get("instances").get(id) != instance: return false
	stats.alpha_publications+=1
	return true

func publish(id: int,lifetime: Array,command: Dictionary) -> bool:
	if command.get("kind") == "set_alpha":
		return command.get("scope") == 255 and _uint(command.get("alpha_word")) and publish_alpha_word(id,lifetime,int(command.alpha_word))
	if _source(id,lifetime).is_empty():stats.stale+=1;return false
	match str(command.get("kind")):
		"render_owner_virtual8":
			var result: Variant=_port("scene_hook",[id,lifetime.duplicate(true),command.duplicate(true)])
			if result!=true:_unavailable("native-scene-hook-unavailable/"+str(command.kind),id);return false
			stats.scene_publications+=1;return not _source(id,lifetime).is_empty()
	_unavailable("unknown-native-visibility-command",id);return false

func _tile_fog(event: Dictionary) -> bool:
	var result: Variant=_port("tile_fog",[event.duplicate(true)])
	if result!=true:_unavailable("native-tile-fog-operation-unavailable");return false
	stats.fog_publications+=1;return true

func _motion_scope_current(world: Node, checked_scope: Callable) -> bool:
	# _current validates the desired controlled row and calls the runtime's
	# guard for the connection, world identity and UI controlled row.
	return _scope_current_is_pure and _checked_scope.is_valid() and _checked_scope == checked_scope \
		and _owner != null and _owner.get_script() == Reveal and _owner._stock_tile_grid and _current() == world

func _observe_checked_motion(source: Dictionary, point: Vector3, world: Node) -> bool:
	var receipt := _observe(source, point, "position", true, world)
	return receipt.has(&"_quiet_motion")

func observe(source: Dictionary,position_native: Variant,reason: String,motion_position: bool=false) -> Dictionary:
	return _observe(source, position_native, reason, motion_position, null)

func _observe(source: Dictionary, position_native: Variant, reason: String, motion_position: bool, checked: Node) -> Dictionary:
	if _closed or _owner==null:return _unavailable("visibility-bridge-not-configured")
	var id: Variant=source.get("id")
	if not _uint(id):return _unavailable("object-id-unavailable")
	var trace := Trace.begin("visibility.observe", int(id), Lifetime.native_life(source), -1, -1,
		"motion" if motion_position else reason, "native_scene_visibility_bridge.gd:_observe") if Trace.active else 0
	var world := checked if checked != null else _current()
	# Only the session's concrete world has plain instance fields. Custom
	# instance getters or create/admission checks can change ownership.
	var received: bool = not motion_position and reason == "position" and world != null \
			and world.get_script() == SessionWorld and source.get("objectType") == 5
	var instance: Node3D
	if world!=null and world.get(&"instances") is Dictionary:instance=world.get(&"instances").get(int(id))
	if instance != null and reason in ["create","area-entry"] and source.get("objectType") in [5,6,9,10]:
		if not _installed_visual_current(world,int(id),instance): instance = null
	var receipt: Dictionary
	if motion_position and world != null:
		receipt = _owner.observe_object(source,position_native,instance,reason,true,world,checked != null)
	# Reuse _current for this observation only. A callback or another
	# observation must validate the session and controlled lifetime anew.
	elif received and _scope_current_is_pure and _checked_scope.is_valid() \
			and _owner.get_script() == Reveal and is_same(_scope, _owner._scope):
		receipt = _owner._observe_object(source, position_native, instance, reason, world)
	else:
		receipt = _owner.observe_object(source,position_native,instance,reason,motion_position)
	if trace:
		var result := "checked" if receipt.get("accepted", false) else "rejected"
		Trace.end(trace, "unchanged" if receipt.has(&"_quiet_motion") else result)
	return receipt

func can_seed_creature_departure(id: int, lifetime: Array, instance: Node3D) -> bool:
	return not _closed and _owner != null and _owner.can_seed_creature_departure(id,lifetime,instance)

func can_rebind_actor_shell(id: int, lifetime: Array, instance: Node3D) -> bool:
	return _scope_current_is_pure and _owner != null and _owner.can_rebind_actor_shell(id,lifetime,instance)

func rebind_actor_shell(id: int, old_lifetime: Array, new_lifetime: Array, instance: Node3D) -> bool:
	var world := _current()
	if world == null or world.get("instances").get(id) != instance or _source(id,new_lifetime,world).is_empty() \
			or not _installed_visual_current(world,id,instance): return false
	if not can_rebind_actor_shell(id,old_lifetime,instance) or not _owner.rebind_actor_shell(id,old_lifetime,new_lifetime,instance): return false
	_perception_inputs.erase(id)
	return true

func _installed_visual_current(world: Node,id: int,instance: Node3D) -> bool:
	if not is_instance_valid(instance) or instance.is_queued_for_deletion() or instance.get("retired")==true:
		return false
	var installed: Variant=world.get("installed")
	var desired: Dictionary=world.get("desired")
	return installed is Dictionary and installed.has(id) and installed[id]==desired.get(id,{}).get("key")

func model_ready(id: int,lifetime: Array,expected: Node3D=null) -> Dictionary:
	var world:=_current()
	if world==null or _owner==null or _source(id,lifetime,world if _scope_current_is_pure else null).is_empty():return _unavailable("model-scope-retired",id)
	var instances: Variant=world.get("instances")
	if not instances is Dictionary or not instances.get(id) is Node3D:return _unavailable("model-instance-unavailable",id)
	var instance: Node3D = instances[id]
	if (expected != null and instance != expected) or not _installed_visual_current(world,id,instance):
		return _unavailable("model-key-or-instance-stale",id)
	return _owner.bind_instance(id,lifetime,instance)

func receive_wire(frame: Dictionary) -> Dictionary:
	return _owner.receive_wire(frame) if _owner!=null and not _closed else _unavailable("visibility-bridge-not-configured")

func set_native_gates(id: int,lifetime: Array,temporary104: Variant,blocked108: Variant) -> Dictionary:
	return _owner.set_native_gates(id,lifetime,temporary104,blocked108) if _owner!=null and not _closed else _unavailable("visibility-bridge-not-configured")

func observe_programmed_reveal(id: int,lifetime: Array,instance: Node3D,setter: StringName,value: int) -> void:
	if _owner==null or _closed:return
	var world:=_current()
	var installed_current: bool = world!=null and world.get("instances").get(id)==instance and _installed_visual_current(world,id,instance)
	_owner.observe_programmed_reveal(id,lifetime,instance,setter,value,installed_current)

func creature_wind_phase(id: int, lifetime: Array, instance: Node3D) -> int:
	return _owner.creature_wind_phase(id, lifetime, instance) if _owner != null and not _closed else -1

func set_area_flags(flags: Variant) -> Dictionary:
	return _owner.set_area_flags(flags) if _owner!=null and not _closed else _unavailable("visibility-bridge-not-configured")

func advance() -> Dictionary:
	if _closed or _owner==null or _current()==null:return _unavailable("visibility-bridge-not-configured")
	var timing: Variant
	var stock := _checked_scope.is_valid()
	if stock:
		# _current above already validated both lifetimes. A clock callback
		# can retire either owner, so renew the check after it returns.
		var reader: Variant = _ports.get("scene_fade_timing")
		var scene_reader: bool = reader is Callable and reader.is_valid()
		if not scene_reader: reader = _ports.get("fade_timing")
		if reader is Callable and reader.is_valid():
			var settled: bool = scene_reader and _owner._active.is_empty()
			timing = reader.call(settled) if scene_reader else reader.call()
			if _current() == null:
				timing = null
			elif settled and timing is Dictionary and timing.get("settled_only") == true \
					and timing.get("available") == true and _owner._active.is_empty():
				if not _owner._item_positions.is_empty():
					_owner._advance_checked(timing)
					return {"available":_current()!=null}
				if _owner._active_order_dirty: _owner._advance_checked(timing)
				return {"available":true}
	else:
		timing = _port("fade_timing",[])
	if not timing is Dictionary or timing.get("available")!=true or not _uint(timing.get("snapshot_us"),9223372036854775807):
		stats.timing_unavailable+=1;return _unavailable("native-world-snapshot-time-unavailable")
	if stock:
		if _owner._active.is_empty() and not _owner._active_order_dirty and _owner._item_positions.is_empty(): return {"available":true}
		_owner._advance_checked(timing)
	else:
		_owner.advance(timing)
	return {"available":_current()!=null}

func remove(id: int,lifetime: Array) -> Dictionary:
	_perception_inputs.erase(id)
	return _owner.remove(id,lifetime) if _owner!=null and not _closed else _unavailable("visibility-bridge-not-configured")

func snapshot() -> Dictionary:
	return {"closed":_closed,"scope":_scope.duplicate(true),"stats":stats.duplicate(),"issues":_issues.duplicate(true),"owner":_owner.snapshot() if _owner!=null else {},"missing_lower_policy":"Explicit unavailable; no default creature fields, OS clock, generic Node.hide or no-op scene/fog success"}

func close() -> void:
	if _closed:return
	_closed=true
	if _owner!=null:_owner.close()
	_ports.clear();_scope={};_world=null
	_perception_inputs.clear()
	_checked_scope = Callable()
	_fade_perception = Callable()
	_fade_creature_state = Callable()
	_fade_objects = Callable()
	_checked_fade_state = Callable()
