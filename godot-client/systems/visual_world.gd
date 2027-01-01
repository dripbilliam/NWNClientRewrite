@abstract
extends Node3D

const Runtime = preload("res://systems/visual_runtime.gd")
const AreaRuntime = preload("res://systems/area_visual_runtime.gd")
const Selection = preload("res://systems/visual_selection.gd")
const SelectionTiming=preload("res://systems/native_render/frame_profile.gd")
const Trace := preload("res://tools/alloy/work_trace.gd")
var client
var entries: Dictionary = {}
# Only membership and insertion order are retained. Every ID is resolved
# against the live dictionary, including after a reentrant effect callback.
var _effect_order: Array = []
var _order_dirty := true
var actor_effects: Dictionary = {}
# Validated against original selection/lifetime traces and repeated full-scene
# localhost measurements. Roll back only candidate lookup with "scan".
var indexed_membership := OS.get_cmdline_user_args().has("--effect-membership=indexed") or (not OS.get_cmdline_user_args().has("--effect-membership=scan") and OS.get_environment("NWN_EFFECT_MEMBERSHIP")!="scan")
static func configured_compiled_selection() -> bool:
	return OS.get_cmdline_user_args().has("--visual-selection=compiled") or OS.get_environment("NWN_VISUAL_SELECTION")=="compiled"
var compiled_selection:=configured_compiled_selection()
var compiled_selection_available:=ClassDB.class_exists("NwnParticleKernel") and ClassDB.class_has_method("NwnParticleKernel","visual_select") and ClassDB.class_has_method("NwnParticleKernel","visual_detach_competing")
var compiled_selection_calls:=0
var compiled_selection_failures:=0
# Callback objects are immutable plumbing. Only their invocation-local member
# snapshot lives on this stack; nested selection/removal gets its own context.
# Never cache a runtime, host, lifetime decision or mutable state by effect ID.
# Reuse immutable callback plumbing by default. Each invocation still builds
# its own current member/state snapshot; nested callbacks keep separate stacks.
var reused_selection_setup:=OS.get_cmdline_user_args().has("--visual-setup=reused") or (not OS.get_cmdline_user_args().has("--visual-setup=allocating") and OS.get_environment("NWN_VISUAL_SETUP")!="allocating")
var reused_selection_calls:=0
var selection_context_peak:=0
var selection_contexts: Array=[]
var selection_ports: Dictionary={}
var phase_admission_cache_enabled:=false
var phase_admissions: Dictionary={}
var blocked_effect_owners: Dictionary = {}

func _effect_owner_blocked(_actor: int) -> bool:
	return false
var competing_ports: Dictionary={}
var compiled_snapshot:=OS.get_cmdline_user_args().has("--visual-snapshot=compiled") or OS.get_environment("NWN_VISUAL_SNAPSHOT")=="compiled"
var compiled_snapshot_available:=ClassDB.class_exists("NwnParticleKernel") and ClassDB.class_has_method("NwnParticleKernel","visual_snapshot")
var compiled_snapshot_calls:=0
var compiled_snapshot_failures:=0
var compiled_snapshot_noops:=0
var models: Dictionary = {}
var next_model := 0
var closed := false
var diagnostics: Dictionary = {}
var stats := {"reserved": 0, "started": 0, "removed": 0, "retired": 0, "canceled": 0, "failed": 0, "rebound": 0}

# The live effect owner supplies bindings and releases its registered models.
@abstract func host(id: int, token: int) -> Node3D
@abstract func anchor(id: int, token: int, part: String) -> Node3D
@abstract func release_model(model) -> void

# Pending reservations are live. A finished or ceasing runtime no longer
# participates in either loop removal or retained-player travel.
static func _live_loop(entry: Dictionary) -> bool:
	if entry.removed: return false
	var runtime = entry.runtime
	return runtime == null or (not runtime.state.finishedF4 and not runtime.phase.has_cessation())

func receive(message: Dictionary) -> void:
	if closed:
		return
	match message.kind:
		"visual-reserve":
			var id := int(message.effectId)
			if entries.has(id):
				return
			entries[id] = {"id": id, "actor": int(message.actorId), "privateToken":int(message.get("privateToken",0)), "areaVisual":bool(message.get("areaVisual",false)), "visual": int(message.visualId), "transient": bool(message.transient), "runtime": null, "definition": {}, "removed": false, "binding": null, "signature": ""}
			_order_dirty = true
			if indexed_membership: _index_effect(entries[id])
			stats.reserved += 1
		"visual-remove":
			# Original client removal scans the physical HEAD, skipping effects
			# already finished or in cessation. Pending reservations participate.
			for entry in _member_entries(int(message.actorId),0):
				if message.has("effectId") and int(entry.id)!=int(message.effectId):continue
				if entry.privateToken != 0 or entry.actor != int(message.actorId) or entry.visual != int(message.visualId) or not _live_loop(entry):
					continue
				var runtime = entry.runtime
				entry.removed = true
				stats.removed += 1
				if runtime == null:
					stats.canceled += 1
					_forget(entry.id, "canceled")
				else:
					detach_competing(entry)
					runtime.clock.stop(1)
					_select_after_transition(entry, runtime)
				break
		"visual-cancel":
			var id := int(message.effectId)
			if entries.has(id):
				stats.canceled += 1
				_forget(id, "canceled")

func _bound(entry: Dictionary) -> bool:
	return host(entry.actor,entry.privateToken) != null

func _begin(entry: Dictionary) -> void:
	if entry.areaVisual:
		if entry.runtime != null or entry.definition.is_empty(): return
		var runtime := AreaRuntime.new();add_child(runtime);entry.runtime = runtime
		runtime.configure(self,entry.id,entry.definition);stats.started += 1;_status(entry,"started");return
	if entry.runtime != null or entry.definition.is_empty() or not _bound(entry) or anchor(entry.actor,entry.privateToken,"root") == null:
		return
	var runtime := Runtime.new()
	add_child(runtime)
	entry.runtime = runtime
	if int(entry.privateToken)==0: phase_admissions.erase(int(entry.actor))
	entry.binding = host(entry.actor,entry.privateToken)
	runtime.configure(self, entry.id, entry.definition)
	# 0x1407622c6 appends first. Ordinary blocked effects retain their
	# unstarted state until the owner unblocks. Row 355 still begins.
	var deferred: bool = entry.privateToken == 0 and not blocked_effect_owners.is_empty() \
			and _effect_owner_blocked(entry.actor) and (int(runtime.state.visualF8) & 65535) != 355
	# Only pair placement with the selection immediately following this start.
	# Detaching geometry leaves the actor's programmed texture in place.
	var texture_start: bool = not deferred and runtime._ordinary_phase_host_read \
			and runtime.models.is_empty() and entry.definition.get("alloy_actor_texture", false)
	if not deferred:
		if texture_start: entry.texture_start = {}
		runtime.begin()
		if not is_same(entries.get(entry.id), entry) or not is_same(entry.runtime, runtime):
			if texture_start: entry.erase("texture_start")
			return
	stats.started += 1
	if not deferred:
		if texture_start and entry.has("texture_start"): entry.texture_start.selecting = true
		_select_after_transition(entry, runtime)
		if texture_start: entry.erase("texture_start")
		if not is_same(entries.get(entry.id), entry) or not is_same(entry.runtime, runtime): return
	_status(entry, "started")

func _select_after_transition(entry: Dictionary, runtime) -> void:
	# Both 0x140762309 (add) and 0x140762b7b (remove) read the *new*
	# type after the phase callback. Other program types are untouched.
	if not is_same(entries.get(entry.id), entry) or not is_same(entry.runtime, runtime): return
	if not _type_scoped_phase_selection():
		select_actor(entry.actor, entry.privateToken)
		return
	var began := SelectionTiming.begin()
	_select_actor(entry.actor, entry.privateToken, _selection_type(runtime.state))
	SelectionTiming.finish("effect_selection_total", began)

func _index_effect(entry: Dictionary) -> void:
	var actor:=int(entry.actor); var token:=int(entry.privateToken)
	if not actor_effects.has(actor): actor_effects[actor]={}
	var tokens: Dictionary=actor_effects[actor]
	if not tokens.has(token): tokens[token]=[]
	tokens[token].append(entry)
	if token==0: phase_admissions.erase(actor)
func _unindex_effect(entry: Dictionary) -> void:
	var actor:=int(entry.actor); var token:=int(entry.privateToken)
	if token==0: phase_admissions.erase(actor)
	if not actor_effects.has(actor): return
	var tokens: Dictionary=actor_effects[actor]
	if not tokens.has(token): return
	var members: Array=tokens[token]
	for index in members.size():
		if is_same(members[index],entry): members.remove_at(index); break
	if members.is_empty(): tokens.erase(token)
	if tokens.is_empty(): actor_effects.erase(actor)
func _member_entries(actor: int,token: int,snapshot: bool=true) -> Array:
	if not indexed_membership: return entries.values()
	if not actor_effects.has(actor): return []
	# Snapshot entry references before callbacks. This preserves physical list
	# order and old filter behavior when selection causes reentrant retirement.
	var members: Array=actor_effects[actor].get(token,[])
	return members.duplicate() if snapshot else members
func select_actor(actor: int,token: int = 0) -> void:
	var began:=SelectionTiming.begin(); _select_actor(actor,token); SelectionTiming.finish("effect_selection_total",began)
static func _needs_selection(candidates: Array, program_type: int) -> bool:
	# 0x140761d90 visits this type twice. The candidate list already omits
	# attached, ungated scope-zero rows. Only prove an idle result here.
	# If any action or provider is possible, use the full ordered selector.
	var winner: Variant = null
	var priority := 255
	var attached: Variant = null
	for state in candidates:
		if state.finishedF4 or (int(state.programType10d) & 255) != program_type: continue
		var visual := int(state.visualF8) & 65535
		if visual == 182 or (visual >= 242 and visual <= 244) or state.field110: return true
		var scope := int(state.scope10c) & 255
		if scope == 0:
			if not state.attached114: return true
			continue
		if scope <= priority:
			winner = state
			priority = scope
		if state.attached114:
			if attached != null: return true
			attached = state
	if not is_same(winner, attached): return true
	return winner != null and program_type == 4 and bool(winner.closedEc)
func _select_actor(actor: int,token: int,program_type: int = -1) -> void:
	# The owner +0x108 check at 0x140761d90 also applies to explicit refreshes.
	if token == 0 and not blocked_effect_owners.is_empty() and _effect_owner_blocked(actor): return
	var setup:=SelectionTiming.begin()
	var snapshot: Variant=_selection_snapshot(actor,token) if compiled_snapshot else null
	if program_type>=0 and phase_admission_cache_enabled and (snapshot==null or snapshot.is_empty()):
		snapshot=_phase_admission(actor,token)
		var candidates: Variant = snapshot.get("selection_candidates") if snapshot != null else null
		if candidates != null and not _needs_selection(candidates, program_type):
			if SelectionTiming.enabled:
				SelectionTiming.count("count_effect_selection_settled", 1)
				SelectionTiming.finish("effect_selection_setup", setup)
			return
	if snapshot!=null and snapshot.has("error"):
		compiled_snapshot_failures+=1;push_error("Native visual snapshot failed: "+str(snapshot.error));SelectionTiming.finish("effect_selection_setup",setup);return
	var prepared: bool=snapshot!=null and not snapshot.is_empty()
	var selected: Array = snapshot.selected if prepared else _selection_entries(actor,token)
	if selected.is_empty():
		SelectionTiming.finish("effect_selection_setup",setup)
		return
	if prepared and snapshot.get("no_actions_proven",false):
		# The native proof reads this invocation's complete state snapshot.
		# It rejects observable view/selection gates and every possible action.
		compiled_snapshot_noops+=1;SelectionTiming.finish("effect_selection_setup",setup);return
	var states: Array = snapshot.states if prepared else _selection_states(selected)
	var p: Dictionary
	if reused_selection_setup:
		_selection_push(selected); p=_selection_ports()
	else:
		var runtime_for := func(state):
			for entry in selected:
				if is_same(entry.runtime.state, state): return entry.runtime
			return null
		p={"programType": func(state): return int(state.programType10d) & 255,
			"selectedObjectId1406ac1c0": func(): return client.controlled_id,
			"viewGate1407dadb0": _selection_view_gate,
			"attach": func(state): runtime_for.call(state).attach_models(),
			"detach": func(state): runtime_for.call(state).detach_models(),
			"start": func(state): runtime_for.call(state).clock.start(),
			"stop": func(state, requested): runtime_for.call(state).clock.stop(requested)}
	var types: Variant
	if program_type >= 0: types=[program_type]
	elif prepared: types=snapshot.types
	else:
		types={}
		for state in states: types[int(state.programType10d) & 255] = true
	SelectionTiming.finish("effect_selection_setup",setup)
	if SelectionTiming.enabled: SelectionTiming.count("count_effect_selection_type_dispatches",types.size())
	for type in types:
		var began:=SelectionTiming.begin()
		if compiled_selection and compiled_selection_available:
			compiled_selection_calls+=1
			var result: Dictionary=ClassDB.class_call_static("NwnParticleKernel","visual_select",{"id":actor,"suppressed108":0,"visuals80":states},int(type),p)
			_compiled_selection_result(result)
		else:
			if compiled_selection: _compiled_selection_result({"error":"Native selector unavailable"})
			Selection.select({"id": actor, "suppressed108": 0, "visuals80": states}, type, p)
		SelectionTiming.finish("effect_selection_core",began)
	if reused_selection_setup: selection_contexts.pop_back()

func _phase_admission(_actor: int,_token: int) -> Variant:
	return null

func _selection_snapshot(_actor: int,_token: int) -> Dictionary:
	# Custom owners/bound callbacks retain the general imperative setup path.
	return {}

func _selection_entries(actor: int,token: int) -> Array:
	if not reused_selection_setup:
		return _member_entries(actor,token).filter(func(entry): return not entry.areaVisual and entry.actor == actor and entry.privateToken == token and entry.runtime != null and _bound(entry))
	var selected: Array=[]
	for entry in _member_entries(actor,token):
		if not entry.areaVisual and entry.actor==actor and entry.privateToken==token and entry.runtime!=null and _bound(entry): selected.append(entry)
	return selected
func _selection_states(selected: Array) -> Array:
	if not reused_selection_setup: return selected.map(func(entry): return entry.runtime.state)
	# Keep this AFTER the entire bound-filter pass. A later bound callback can
	# replace the state/runtime of an earlier selected entry.
	var states: Array=[]
	for entry in selected: states.append(entry.runtime.state)
	return states
func _competing_entries(current: Dictionary) -> Array:
	if not reused_selection_setup:
		return _member_entries(int(current.actor),int(current.privateToken)).filter(func(entry): return not entry.areaVisual and entry.actor == current.actor and entry.privateToken == current.privateToken and entry.runtime != null and _bound(entry))
	var selected: Array=[]
	for entry in _member_entries(int(current.actor),int(current.privateToken)):
		# Read current after each bound callback, as the retained closure does.
		if not entry.areaVisual and entry.actor==current.actor and entry.privateToken==current.privateToken and entry.runtime!=null and _bound(entry): selected.append(entry)
	return selected
func _selection_push(selected: Array) -> void:
	selection_contexts.append(selected); reused_selection_calls+=1; selection_context_peak=maxi(selection_context_peak,selection_contexts.size())
func _selection_runtime(state: Dictionary):
	for entry in selection_contexts.back():
		if is_same(entry.runtime.state,state): return entry.runtime
	return null
func _selection_type(state: Dictionary) -> int: return int(state.programType10d)&255
func _selection_controlled() -> int: return client.controlled_id
func _selection_view_gate() -> bool:
	diagnose("visual.view-gate-unimplemented","native view context pending",0); return false
func _selection_attach(state: Dictionary) -> void: _selection_runtime(state).attach_models()
func _selection_detach(state: Dictionary) -> void: _selection_runtime(state).detach_models()
func _selection_start(state: Dictionary) -> void: _selection_runtime(state).clock.start()
func _selection_stop(state: Dictionary,requested: int) -> void: _selection_runtime(state).clock.stop(requested)
func _selection_detach_competing(state: Dictionary) -> void:
	for entry in selection_contexts.back():
		if is_same(entry.runtime.state,state): entry.runtime.detach_models(); return
func _selection_ports() -> Dictionary:
	if selection_ports.is_empty():
		selection_ports={"programType":_selection_type,"selectedObjectId1406ac1c0":_selection_controlled,"viewGate1407dadb0":_selection_view_gate,"attach":_selection_attach,"detach":_selection_detach,"start":_selection_start,"stop":_selection_stop}
	return selection_ports

func _compiled_selection_result(result: Dictionary) -> void:
	if not result.has("error"): return
	compiled_selection_failures+=1
	diagnose("visual.compiled-selection-failed",str(result.error),0)
	# Never replay a selection after native callbacks have begun: that could
	# duplicate restart/stop/attachment events. Invalid native results are explicit.
	push_error("Compiled visual selection failed: "+str(result.error))

func detach_competing(current: Dictionary) -> void:
	if current.runtime == null: return
	var selected: Array = _competing_entries(current)
	var states: Array = _selection_states(selected)
	var p: Dictionary
	if reused_selection_setup:
		_selection_push(selected)
		if competing_ports.is_empty(): competing_ports={"programType":_selection_type,"detach":_selection_detach_competing}
		p=competing_ports
	else:
		p={"programType": func(state): return int(state.programType10d) & 255,
			"detach": func(state):
				for entry in selected:
					if is_same(entry.runtime.state, state): entry.runtime.detach_models(); return}
	var began:=SelectionTiming.begin()
	if compiled_selection and compiled_selection_available:
		compiled_selection_calls+=1
		_compiled_selection_result(ClassDB.class_call_static("NwnParticleKernel","visual_detach_competing",{"visuals80":states},current.runtime.state,p))
	else:
		if compiled_selection: _compiled_selection_result({"error":"Native selector unavailable"})
		Selection.detach_competing({"visuals80":states},current.runtime.state,p)
	SelectionTiming.finish("effect_competing_selection",began)
	if reused_selection_setup: selection_contexts.pop_back()

func _type_scoped_phase_selection() -> bool:
	return false

enum DurationStep { DECLINED, PASSIVE, UPDATED, SETTLED }

func _advance_bound_duration(_entry: Dictionary, _delta: float, _owners_checked := false) -> int:
	return DurationStep.DECLINED

# Status publication can reenter. A contiguous run may only cross rows
# whose last published status still matches every observable field.
static func _duration_status_current(entry: Dictionary, state: Dictionary) -> bool:
	var previous: Variant = entry.get("status_fields")
	return previous != null and is_same(previous[0], state.programPhaseFa) and is_same(previous[1], state.finishedF4) \
		and is_same(previous[2], state.closedEc) and is_same(previous[3], state.attached114)

func _passive_followers(_entry: Dictionary, _ids: Array, _next: int, _delta: float) -> int:
	return 0

# The live owner can join the physical ID to its reserved actor and source.
func _trace_effect(op: String, id: int, site: String, resource := "") -> int:
	return Trace.begin(op, entries.get(id, {}).get("actor", -1), -1, -1, -1,
		"fx:%d:%s" % [id, resource], site)

func _process(delta: float) -> void:
	_advance_entries(delta)

# The native record walk validates every public owner just before this call.
# Its result is local to this walk, and ends at the first possible callback.
func _advance_entries(delta: float, owners_checked := false) -> void:
	if closed or entries.is_empty(): return
	var profiling := SelectionTiming.enabled
	var type_scoped := _type_scoped_phase_selection()
	var durations := type_scoped and phase_admission_cache_enabled and not compiled_snapshot and is_finite(delta) and delta >= 0.0
	# 0x140767240 advances the retained list once, including cessation. Keep
	# the old two-pass contract for custom presenters. Snapshot keys because
	# lifecycle callbacks may remove entries while the list is being walked.
	const STOCK_ORDER := [-1]
	const PRESENTER_ORDER := [0, 1]
	# A change made by a program inside the current owner's walk affects
	# selection immediately, and its next list walk (0x140767246).
	var block_at_entry := {}
	var previous_owner := -1
	var suppressed := false
	for pass_index in STOCK_ORDER if type_scoped else PRESENTER_ORDER:
		if entries.is_empty(): break
		var ids: Array
		if type_scoped and not _order_dirty and _effect_order.size() == entries.size():
			ids = _effect_order
		else:
			ids = entries.keys()
			if Trace.active: Trace.event("effect.order", -1, -1, -1, -1, str(ids.size()), "visual_world.gd:_process", "built")
			if type_scoped:
				# Replace, never mutate the snapshot used by an outer walk.
				_effect_order = ids
				_order_dirty = false
		var cursor := 0
		while cursor < ids.size():
			var id: int = ids[cursor]
			cursor += 1
			const MISSING := {}
			var entry: Dictionary = entries.get(id, MISSING)
			if entry.is_empty(): continue
			var retiring := bool(entry.removed)
			if pass_index >= 0 and retiring != (pass_index == 1): continue
			var phase_started := SelectionTiming.begin() if profiling else 0
			if entry.areaVisual:
				owners_checked = false
				var area_trace := _trace_effect("effect.area", id, "visual_world.gd:_process") if Trace.active else 0
				_begin(entry)
				if profiling:
					SelectionTiming.finish("effect_visual_bindings_ms", phase_started)
					phase_started = SelectionTiming.begin()
				if entry.runtime == null:
					if area_trace: Trace.end(area_trace, "skipped")
					continue
				entry.runtime.advance()
				if profiling:
					SelectionTiming.finish("effect_visual_clock_ms", phase_started)
					if entry.runtime.last_native_clock: SelectionTiming.count("count_effect_native_area_clocks",1)
					phase_started = SelectionTiming.begin()
				_status(entry, "phase")
				if profiling: SelectionTiming.finish("effect_visual_status_ms", phase_started)
				if entry.runtime.state.destroyed: _forget(id,"retired")
				if area_trace: Trace.end(area_trace, "applied" if is_same(entries.get(id), entry) else "released")
				continue
			if type_scoped and entry.privateToken == 0:
				if previous_owner != entry.actor:
					previous_owner = entry.actor
					# Remember false too. A callback can set the very first
					# block while its owner's walk is already in progress.
					if not block_at_entry.has(previous_owner):
						block_at_entry[previous_owner] = not blocked_effect_owners.is_empty() and _effect_owner_blocked(previous_owner)
					suppressed = block_at_entry[previous_owner]
				if suppressed:
					owners_checked = false
					var blocked_trace := _trace_effect("effect.blocked", id, "visual_world.gd:_process") if Trace.active else 0
					if entry.runtime == null and not entry.definition.is_empty(): _begin(entry)
					if blocked_trace: Trace.end(blocked_trace, "skipped")
					continue
			var runtime = entry.runtime
			var duration: int = DurationStep.DECLINED
			if durations and not retiring and not entry.transient and entry.privateToken == 0:
				var bound_trace := _trace_effect("effect.duration", id, "visual_world.gd:_advance_bound_duration") if Trace.active else 0
				duration = _advance_bound_duration(entry, delta, owners_checked)
				if bound_trace:
					var outcome := "skipped" if duration == DurationStep.DECLINED else "applied"
					Trace.end(bound_trace, outcome if is_same(entries.get(id), entry) and is_same(entry.runtime, runtime) else "invalidated")
			if duration == DurationStep.PASSIVE:
				var followers := 0
				var unchanged := _duration_status_current(entry, runtime.state)
				if unchanged and cursor < ids.size():
					followers = _passive_followers(entry, ids, cursor, delta)
					cursor += followers
				if profiling:
					SelectionTiming.count("count_effect_passive_updates", 1 + followers)
					SelectionTiming.count("count_effect_passive_followers", followers)
					SelectionTiming.count("count_effect_phase_admission_reused", 1 + followers)
					SelectionTiming.count("count_effect_selection_settled", 1 + followers)
					SelectionTiming.finish("effect_passive_update_ms", phase_started)
					phase_started = SelectionTiming.begin()
				if not unchanged:
					owners_checked = false
					_status(entry, "phase")
				if profiling: SelectionTiming.finish("effect_visual_status_ms", phase_started)
				continue
			# Even a SETTLED program may have written a model synchronously.
			owners_checked = false
			if duration == DurationStep.DECLINED:
				if (entry.privateToken == 0 and client.removed_states.get(entry.actor, false)) or ((entry.privateToken != 0 or runtime != null) and not _bound(entry)):
					if profiling: SelectionTiming.finish("effect_visual_bindings_ms", phase_started)
					_forget(id, "retired")
					continue
				if runtime == null:
					var begin_trace := _trace_effect("effect.start", id, "visual_world.gd:_begin") if Trace.active else 0
					_begin(entry)
					if begin_trace:
						var outcome := "created" if entry.runtime != null else "skipped"
						Trace.end(begin_trace, outcome if is_same(entries.get(id), entry) else "invalidated")
					if not is_same(entries.get(id), entry): continue
					runtime = entry.runtime
					if runtime == null:
						if profiling: SelectionTiming.finish("effect_visual_bindings_ms", phase_started)
						continue
				var current_host := host(entry.actor,entry.privateToken)
				if entry.binding != current_host:
					if Trace.active: Trace.event("effect.host", entry.actor, -1, -1, -1, str(id), "visual_world.gd:_process", "changed")
					entry.binding = current_host
					# 0x140763ce0..0x140763cf5 rebinds unfinished, placed effects.
					# Losing the old host may already have cleared attached114.
					if type_scoped and entry.privateToken == 0 and runtime is Runtime:
						if current_host != null and not runtime.state.finishedF4 and runtime.state.updateProgramD8:
							runtime.attach_models()
						if is_instance_valid(runtime) and runtime._ordinary_phase_host_read and is_same(entries.get(id),entry):
							runtime.manager.record_player_effect(id, "host-changed")
					elif runtime.state.attached114: runtime.attach_models()
					if not is_same(entries.get(id), entry) or not is_same(entry.runtime, runtime): continue
					stats.rebound += 1
				var advance_trace := _trace_effect("effect.advance", id, "visual_world.gd:_process") if Trace.active else 0
				runtime.refresh_bindings()
				if profiling:
					SelectionTiming.finish("effect_visual_bindings_ms", phase_started)
					phase_started = SelectionTiming.begin()
				runtime.clock.advance(delta)
				if advance_trace:
					Trace.end(advance_trace, "applied" if is_same(entries.get(id), entry) and is_same(entry.runtime, runtime) else "invalidated")
			elif profiling:
				SelectionTiming.count("count_effect_duration_steps", 1)
			if profiling:
				SelectionTiming.finish("effect_visual_clock_ms", phase_started)
				if runtime.clock.last_native_quiet: SelectionTiming.count("count_effect_native_quiet_clocks",1)
			if duration == DurationStep.SETTLED:
				if profiling:
					SelectionTiming.count("count_effect_selection_settled", 1)
					SelectionTiming.count("count_effect_phase_admission_reused", 1)
				if not _duration_status_current(entry, runtime.state): _status(entry, "phase")
				continue
			# Stock 767240 selects the current entry's type after its clock.
			# If the clock replaced or retired this entry, keep the existing
			# owner refresh and do not read state from the displaced runtime.
			if type_scoped and (not is_instance_valid(runtime) or not is_same(entries.get(id),entry) or not is_same(entry.runtime,runtime)):
				# Cancellation can synchronously recycle this ID. The old owner
				# can be refreshed but no further writes belong to its old entry.
				select_actor(entry.actor,entry.privateToken)
				continue
			if type_scoped:
				var selection_started := SelectionTiming.begin()
				var selection_trace := _trace_effect("effect.select", id, "visual_world.gd:_select_actor") if Trace.active else 0
				_select_actor(entry.actor,entry.privateToken,_selection_type(runtime.state))
				if selection_trace: Trace.end(selection_trace, "checked")
				SelectionTiming.finish("effect_selection_total",selection_started)
			else:
				select_actor(entry.actor,entry.privateToken)
			if type_scoped and (not is_same(entries.get(id), entry) or not is_same(entry.runtime, runtime)): continue
			if profiling: phase_started = SelectionTiming.begin()
			_status(entry, "phase")
			if profiling: SelectionTiming.finish("effect_visual_status_ms", phase_started)
			if type_scoped and runtime is Runtime:
				# 0x14096c5d0 is independent of the network reservation flags.
				# 0x1407672e8 reselects only the current type, before unlinking.
				if not is_same(entries.get(id), entry) or not is_same(entry.runtime, runtime): continue
				if not runtime.phase.is_retired(): continue
				if (int(runtime.state.durationFc) & 255) == 0:
					detach_competing(entry)
					if not is_same(entries.get(id), entry) or not is_same(entry.runtime, runtime): continue
					_select_actor(entry.actor, entry.privateToken, _selection_type(runtime.state))
				if is_same(entries.get(id), entry) and is_same(entry.runtime, runtime):
					_forget(id, "retired")
			elif (entry.transient or retiring) and runtime.phase.is_retired():
				if entry.transient and runtime.state.durationFc == 0:
					detach_competing(entry)
					select_actor(entry.actor,entry.privateToken)
				_forget(id, "retired")
				select_actor(entry.actor,entry.privateToken)

func _status(entry: Dictionary, stage: String) -> void:
	var state: Dictionary = entry.runtime.state if entry.runtime != null else {}
	var phase: Variant = state.get("phase184", state.get("programPhaseFa", -1))
	var finished: Variant = state.get("retiring188", state.get("finishedF4", -1))
	var closed_value: Variant = state.get("closedEc", -1)
	var attached: Variant = state.get("attached114", -1)
	var previous: Variant = entry.get("status_fields")
	if stage == "phase" and previous != null and is_same(phase, previous[0]) \
			and is_same(finished, previous[1]) and is_same(closed_value, previous[2]) and is_same(attached, previous[3]):
		return
	# Stock lifecycle fields are integers. Preserve the diagnostic string
	# comparison when a recorded payload supplies a different type.
	var signature := "%s/%s/%s/%s" % [phase, finished, closed_value, attached]
	entry.status_fields = PackedInt64Array([phase, finished, closed_value, attached]) \
		if phase is int and finished is int and closed_value is int and attached is int else null
	if stage == "phase" and signature == entry.signature: return
	entry.signature = signature
	client.command({"kind": "visual-status", "effectId": entry.id, "stage": stage, "visualId": entry.visual, "phase": state.get("phase184",state.get("programPhaseFa", 0)), "finished": state.get("retiring188",state.get("finishedF4", 0)), "attached": state.get("attached114", 0)})

func _forget(id: int, reason: String) -> void:
	if not entries.has(id): return
	var entry: Dictionary = entries[id]
	if indexed_membership: _unindex_effect(entry)
	entries.erase(id)
	_order_dirty = true
	if entry.runtime != null: entry.runtime.close()
	if reason == "retired": stats.retired += 1
	if not closed: client.command({"kind": "visual-status", "effectId": id, "stage": reason, "visualId": entry.visual})

func diagnose(code: String, detail: String, id: int) -> void:
	var key := code + ":" + detail
	if diagnostics.has(key): return
	diagnostics[key] = true
	if diagnostics.size() <= 128:
		client.command({"kind": "visual-diagnostic", "effectId": id, "code": code, "detail": detail})

func close() -> void:
	if closed: return
	closed = true
	set_process(false)
	for id in entries.keys(): _forget(id, "retired")
	actor_effects.clear()
	phase_admissions.clear()
	for row in models.values().duplicate(): release_model(row.model)
	models.clear()

func _exit_tree() -> void:
	close()
