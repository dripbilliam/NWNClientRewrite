extends SceneTree
const SceneVisibility = preload("res://systems/native_render/native_scene_visibility.gd")
const Fade = preload("res://tools/native_parity/visibility/reveal_fade.gd")
const Query = preload("res://systems/native_data/native_tile_query.gd")
const Alpha = preload("res://tools/native_parity/visibility/alpha_program.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const FrameProfile = preload("res://systems/native_render/frame_profile.gd")
class TestWorld extends Node:
	var desired: Dictionary = {}
class TestActor extends Node3D:
	var retired := false
var checks := 0
var failures: Array = []
func check(value: bool, label: String) -> void:
	checks += 1
	if not value and failures.size() < 24: failures.append(label)
func _initialize() -> void: call_deferred("run")
func source(id: int, kind: int, life: int = 1) -> Dictionary:
	return {"id":id,"objectType":kind,"nativeLifetime":life,"disclosureLifetime":1,"areaId":7,"replicated":{}}
func entry(snapshot: Dictionary, id: int) -> Dictionary:
	for row in snapshot.members:
		if row.id == id: return row
	return {}
func verify_creature_disclosure() -> void:
	var world := TestWorld.new()
	root.add_child(world)
	var visual := TestActor.new()
	world.add_child(visual)
	var owner := SceneVisibility.new()
	var scope := {"connection_epoch":1,"area_generation":3,"area_id":7,"controlled_id":99,"controlled_lifetime":Lifetime.token(source(99,5))}
	var writes: Array = []
	var hooks: Array = []
	var phase_changes: Array = []
	owner.tab_reveal_phase_changed.connect(func(id: int,_life: Array,_instance: Node3D,phase: int) -> void:
		phase_changes.append([id,phase]))
	owner.configure(world,scope,{"width":2,"height":2,"flags":0,"states":[1,1,1,1]}, {
		"scope_current":func(_scope: Dictionary) -> bool:return true,
		"tile_center":func(_i: int,x: int,y: int) -> Array:return [float(x*10+5),float(y*10+5)],
		"target_alpha":func(id: int,_life: Array,revealed: int) -> Dictionary:
			var word := Alpha.word(0.5) if id == 22 else (Alpha.ONE_WORD if revealed == 1 and id != 24 else 0)
			return {"available":true,"alpha_word":word},
		"publish":func(id: int,_life: Array,command: Dictionary) -> bool:
			if command.kind == "set_alpha": writes.append([id,command.alpha_word])
			else: hooks.append([id,command.setter])
			return true,
	})
	for id in [21,22,23,24,99]:
		var actor := source(id,5)
		world.desired[id] = {"object":actor}
		owner.observe_object(actor,[5,5,0],null,"area-entry" if id == 23 else "create")
	owner.advance({"snapshot_us":3000000})
	check(owner.snapshot().active_fades == 0 and writes.is_empty() and hooks.is_empty(),
		"Unloaded creature disclosures do not consume their fades or publish before model adoption")
	check(owner.bind_instance(23,Lifetime.token(world.desired[23].object),visual).available
		and writes[-1] == [23,Alpha.ONE_WORD],"Cold area hydration retains the current baseline")
	check(owner.bind_instance(99,Lifetime.token(world.desired[99].object),visual).available
		and writes[-1] == [99,Alpha.ONE_WORD],"The controlled actor skips ordinary disclosure fade")
	for id in [21,22,24]:
		check(owner.bind_instance(id,Lifetime.token(world.desired[id].object),visual).available
			and writes[-1] == [id,0],"New model starts at zero, even for a detected silhouette")
	check(hooks == [[21,"immediate765c80"],[21,"target765920"],[22,"immediate765c80"],[22,"target765920"],
		[24,"immediate765c80"],[24,"target765920"]],"Physical adoption keeps stock hide then target scene hook order")
	check(phase_changes.count([21,0]) == 1 and phase_changes.count([22,0]) == 1,
		"A newly hidden visual publishes its actual picking phase once")
	owner.advance({"snapshot_us":500000})
	check(entry(owner.snapshot(),21).fade.opacity_word == Alpha.word(0.25)
		and entry(owner.snapshot(),22).fade.opacity_word == Alpha.word(0.25),
		"Both ordinary and detected creatures advance through intermediate opacity on stock time")
	check(entry(owner.snapshot(),24).fade.opacity_word == 0,"Native effect-owned invisible target stays hidden")
	var retained: Dictionary = owner.snapshot().members[0].fade
	var actor: Dictionary = world.desired[21].object
	owner.observe_object(actor,[5,5,0],visual,"position")
	check(entry(owner.snapshot(),21).fade == retained,"An unchanged position cannot restart the disclosure")
	for i in 4: owner.advance({"snapshot_us":500000})
	check(entry(owner.snapshot(),21).fade.opacity_word == Alpha.ONE_WORD and entry(owner.snapshot(),22).fade.opacity_word == Alpha.word(0.5),
		"Ordinary and silhouette fades settle at their existing native targets")
	var prior_steps: int = owner.stats.fade_steps
	owner.advance({"snapshot_us":500000})
	check(owner.snapshot().active_fades == 0 and owner.stats.fade_steps == prior_steps,"Settled creatures no longer participate in fade ticks")
	var old_life := Lifetime.token(actor)
	var replacement := source(21,5,2)
	world.desired[21] = {"object":replacement}
	owner.observe_object(replacement,[5,5,0],null,"create")
	check(not owner.bind_instance(21,old_life,visual).available and owner.snapshot().active_fades == 0,
		"Stale model completion cannot start a successor fade")
	check(owner.bind_instance(21,Lifetime.token(replacement),visual).available and writes[-1] == [21,0],
		"A genuinely new disclosure of the same ID gets its own reveal")
	owner.close()
	world.free()

func verify_active_fade_order(use_native: bool = false) -> void:
	var world := TestWorld.new()
	var visual := TestActor.new()
	root.add_child(world)
	world.add_child(visual)
	var owner := SceneVisibility.new()
	var state := {"phase":"setup","trace":[],"mutate_advance":false,"replace_immediate":false}
	var admit := func(id: int, lifetime: int) -> Dictionary:
		var actor := source(id,9,lifetime)
		world.desired[id] = {"object":actor}
		return owner.observe_object(actor,[5,5,1],visual,"create")
	var callbacks := {
		"scope_current":func(_scope: Dictionary) -> bool:return true,
		"scope_current_is_pure":use_native,
		"tile_center":func(_index: int,_x: int,_y: int) -> Array:return [5.0,5.0],
		"target_alpha":func(id: int,_lifetime: Array,revealed: int) -> Dictionary:
			if state.phase != "setup": state.trace.append([state.phase,id])
			return {"available":true,"alpha_word":Alpha.ONE_WORD if revealed != 0 else 0},
		"publish":func(id: int,lifetime: Array,command: Dictionary) -> bool:
			if command.kind != "set_alpha": return true
			if id == 30 and state.mutate_advance:
				state.mutate_advance = false
				state.phase = "setup"
				owner.remove(20,Lifetime.token(world.desired[20].object))
				admit.call(20,2)
				admit.call(40,1)
				state.phase = "inner"
				owner.advance({"snapshot_us":0})
				state.phase = "outer"
			elif id == 50 and state.replace_immediate:
				state.replace_immediate = false
				owner.remove(id,lifetime)
				admit.call(id,2)
			return true,
	}
	var scope := {"connection_epoch":1,"area_generation":3,"area_id":7,"controlled_id":99,"controlled_lifetime":Lifetime.token(source(99,5,2))}
	check(owner.configure(world,scope,{"width":1,"height":1,"flags":0,"states":[1]},callbacks).available,"Fade cache configures")
	for id in [30,20,10]: admit.call(id,1)
	state.phase = "first"
	owner.advance({"snapshot_us":200000})
	check(owner.stats.fade_native_batches == int(use_native)
		and owner.stats.fade_native_steps == (3 if use_native else 0),
		"Native body advances all three rows in one call only on the certified route")
	var cached: Array = owner._active_order
	check(not FrameProfile.phases.has("visibility_fade_target_lookup_ms"), "Disabled profiling skips the fade span")
	check(state.trace == [["first",30],["first",20],["first",10]] and owner.stats.fade_order_rebuilds == 1,
		"Active fade order follows original admission order")
	state.trace = []
	state.phase = "steady"
	FrameProfile.enabled = true
	owner.advance({"snapshot_us":200000})
	FrameProfile.enabled = false
	var profile: Dictionary = FrameProfile.phases
	check(profile.get("count_visibility_fade_active_rows") == 3
		and profile.get("count_visibility_fade_target_requests") == 3
		and profile.get("count_visibility_fade_calculations") == 3
		and profile.get("count_visibility_fade_publication_attempts") == 3
		and profile.get("count_visibility_fade_alpha_write_attempts") == 3,
		"Detailed profiling counts all three steps and describes publication attempts")
	check(profile.has("visibility_fade_target_lookup_ms")
		and profile.has("visibility_fade_calculation_ms")
		and profile.has("visibility_fade_publication_ms"), "Detailed profiling emits each inclusive fade span")
	FrameProfile.phases = {}
	check(state.trace == [["steady",30],["steady",20],["steady",10]] and is_same(owner._active_order,cached)
		and owner.stats.fade_order_rebuilds == 1,"Stable active membership reuses its ordered snapshot")
	state.trace = []
	state.phase = "outer"
	state.mutate_advance = true
	owner.advance({"snapshot_us":200000})
	check(state.trace == [["outer",30],["inner",30],["inner",10],["inner",20],["inner",40],["outer",20],["outer",10]],
		"Nested advance sees revised admission order while outer pass keeps starting IDs")
	check(entry(owner.snapshot(),20).fade.opacity_word == Alpha.word(0.1),
		"A same-ID replacement cannot consume the old precomputed opacity word")
	check(owner.stats.fade_order_rebuilds == 2 and not is_same(owner._active_order,cached) and cached == [30,20,10]
		and Alpha.scalar(entry(owner.snapshot(),40).fade.opacity_word) == 0.0,
		"Cache replacement preserves the old list and defers a new ID from the outer pass")
	state.phase = "setup"
	state.replace_immediate = true
	var superseded: Dictionary = admit.call(50,1)
	check(not superseded.available and entry(owner.snapshot(),50).lifetime == Lifetime.token(source(50,9,2)),
		"An immediate alpha callback can replace its own source")
	state.trace = []
	state.phase = "replacement"
	owner.advance({"snapshot_us":200000})
	check(state.trace.has(["replacement",50]) and Alpha.scalar(entry(owner.snapshot(),50).fade.opacity_word) > 0.0,
		"Retired immediate publication cannot deactivate its replacement fade")
	owner.advance({"snapshot_us":2000000})
	state.trace = []
	state.phase = "terminal"
	var native_before: int = owner.stats.fade_native_steps
	owner.advance({"snapshot_us":200000})
	var terminal_reads: Array = []
	for id in [30,10,20,40,50]:
		terminal_reads.append(["terminal",id])
		terminal_reads.append(["terminal",id])
	check(state.trace == terminal_reads and owner.stats.fade_native_steps == native_before
		and owner.snapshot().active_fades == 0,
		"Terminal rows keep both synchronous target reads in order")
	owner.close()
	check(owner._active_order.is_empty() and owner.snapshot().active_fades == 0,"Closing detaches the ordered fade cache")
	world.free()

func verify_native_fade_words() -> void:
	var words := PackedInt64Array([
		1 << 32, (1 << 32) | 1, (1 << 32) | Alpha.word(0.375), (1 << 32) | 0x3f7fffff,
		1, Alpha.word(0.5), Alpha.ONE_WORD,
		-1, 0x3f800001, 0x80000000, 0x7fc00042, 2 << 32,
	])
	for usec in [0, 999, 1000, 16667, 200000, 2000001, 4294967419000, 9223372036854775807]:
		var result: Variant = ClassDB.class_call_static(&"NwnParticleKernel", &"scene_fade_step_batch", words, usec)
		check(result is PackedInt64Array and result.size() == words.size(), "Exact native batch shape")
		if not result is PackedInt64Array or result.size() != words.size(): continue
		for index in words.size():
			if index >= 7:
				check(result[index] == -1, "Exceptional words stay on the scalar route")
				continue
			var desired := words[index] >> 32
			var alpha := words[index] & Alpha.UINT32_MAX
			var fade := {"status":1 - desired,"desired":desired,"opacity_word":alpha,"expiry_enabled":0,"expiry_ms":0,"start_day":0,"start_ms":0}
			var expected := Fade.update(fade,{"snapshot_us":usec},[Alpha.ONE_WORD if desired == 1 else 0],true)
			check(expected.available and result[index] == expected.state.opacity_word,
				"Native f32 fade word matches scalar oracle at time %s, row %s" % [usec,index])

func run() -> void:
	var report_path := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="): report_path = argument.substr(9)
	var bypass := Query.read(0,null,null,null,null)
	check(bypass.available and bypass.revealed, "known area flags bypass unused missing grid/position")
	check(not Query.read(null,2,2,[0,0,0,0],[5,5,0]).available, "unknown area flag unavailable")
	check(not Query.read(1,2,2,[0,null,0,0],[15,5,0]).available, "missing current tile not fabricated0")
	check(Query.read(1,2,2,[0,null,0,0],[5,5,0]).available, "unread unrelated tile can remain unknown")
	check(Query.read(1,2,2,[0,1,0,0],[10,10,0]).revealed == false, "X seam priority over visible Y neighbor")
	check(Query.read(1,2,2,[0,0,1,0],[10,10,0]).revealed, "selected X seam neighbor reveals")
	check(not Query.read(1,2,2,[0,0,0,0],[-0.1,5,0]).revealed, "native truncation toward0, not floor")
	check(Query.read(1,2,2,[0,0,0,0],[-11,5,0]).revealed, "invalid current tile native bypass")
	check(not Query.read(1,2,2,[0,0,0,0],[NAN,5,0]).available, "nonfinite XY unavailable")
	check(Query.read(1,2,2,[1,null,0,0],[9.99995,5,0]).revealed, "known revealed current does not read unknown neighbor")
	var world := TestWorld.new()
	root.add_child(world)
	var actor := TestActor.new()
	world.add_child(actor)
	var states: Array = [1,0,0,0]
	var scope := {"connection_epoch":1,"area_generation":3,"area_id":7,"controlled_id":99,"controlled_lifetime":[["nativeLifetime",true,2],["disclosureLifetime",false,null]]}
	var wire := {"kind":"raw-tile-visibility","connection":1.0,"generation":3.0,"areaId":7.0,"actorId":99.0,"lifetime":[["nativeLifetime",true,2.0],["disclosureLifetime",false,null]],"serial":1.0,"change":{"mode":[true,false],"points":[{"x":0.0,"y":0.0}]}}
	check(SceneVisibility.wire_scope(wire) == scope,"exact host frame scope normalizes JSON finite integer fields and full lifetime")
	var normalized := SceneVisibility.wire_scope(wire)
	normalized.controlled_lifetime[0][2] = 999
	check(wire.lifetime[0][2] == 2,"wire lifetime is detached")
	var missing_wire := wire.duplicate(true)
	missing_wire.lifetime[0] = ["nativeLifetime",false,null]
	check(SceneVisibility.wire_scope(missing_wire).is_empty(),"missing native lifetime explicit unavailable, not lifetime0")
	missing_wire = wire.duplicate(true)
	missing_wire.lifetime[1] = ["disclosureLifetime",false,0]
	check(SceneVisibility.wire_scope(missing_wire).is_empty(),"absent lifetime must carry null, not invented0")
	missing_wire = wire.duplicate(true)
	missing_wire.connection = "1"
	check(SceneVisibility.wire_scope(missing_wire).is_empty(),"wire numeric connection never coerces strings")
	var live := {"current":true,"target_ready":true,"target_queries":0}
	var publications: Array = []
	var fogs: Array = []
	var owner := SceneVisibility.new()
	var callbacks := {
		"scope_current":func(_scope: Dictionary) -> bool:return live.current,
		"tile_center":func(_index: int,x: int,y: int) -> Array:return [float(x * 10 + 5),float(y * 10 + 5)],
		"target_alpha":func(_id: int,_lifetime: Array,revealed: int) -> Dictionary:
			live.target_queries += 1
			return {"available":true,"alpha_word":Alpha.ONE_WORD if revealed != 0 else 0} if live.target_ready else {"available":false},
		"publish":func(id: int,lifetime: Array,command: Dictionary) -> bool:
			publications.append({"id":id,"lifetime":lifetime,"command":command,"tiles":states.duplicate(),"fade_at_callback":entry(owner.snapshot(),id).get("fade")})
			return true,
		"tile_fog":func(event: Dictionary) -> bool:fogs.append({"event":event,"tiles":states.duplicate()});return true,
	}
	check(owner.configure(world,scope,{"width":2,"height":2,"flags":1,"states":states},callbacks).available, "configure exact scope/canonical array/callbacks")
	var object := source(11,9)
	world.desired[11] = {"object":object}
	check(owner.observe_object(object,[5,5,2],actor,"create").available, "noncreature original area assignment")
	var row := entry(owner.snapshot(),11)
	check(row.fade.status == 0 and row.fade.desired == 1 and row.fade.opacity_word == 0, "visible placeable immediate0 then target1 native entry")
	check(publications.size() == 3 and publications[0].command.setter == "immediate765c80" and publications[2].command.setter == "target765920", "entry hook and alpha order")
	check(publications[0].fade_at_callback.status == 0 and publications[0].fade_at_callback.desired == 1,"native immediate status store before hooks, desired store afterward")
	owner.advance({"snapshot_us":200000})
	row = entry(owner.snapshot(),11)
	check(row.fade.status == 2 and row.fade.opacity_word == Alpha.word(0.1), "existing clock drives native fade step")
	var before_notifications: int = owner.stats.object_notifications
	var raw := {"scope":scope,"serial":1,"change":{"mode":[1,0],"points":[{"x":0,"y":0}]}}
	check(owner.receive_wire(wire).accepted, "exact fresh host wire full replacement accepted")
	check(states == [1,0,0,0] and owner.stats.object_notifications == before_notifications + 1, "full hide/list reveal not lost to final-map equality")
	check(publications[-1].tiles[0] == 0 and fogs[-1].tiles[0] == 0, "object/fog callbacks both before canonical tile store")
	check(not owner.receive(raw).accepted and owner.stats.stale_events == 1, "same raw serial not replayed")
	check(wire.change == {"mode":[true,false],"points":[{"x":0.0,"y":0.0}]} and wire.lifetime[0][2] == 2,"raw transport payload and lifetime remain unmodified")
	var changed_control := wire.duplicate(true)
	changed_control.lifetime[1] = ["disclosureLifetime",true,0]
	changed_control.serial = 2
	check(not owner.receive_wire(changed_control).accepted and owner.snapshot().last_serial == 1,"controlled disclosure lifetime acquisition retires prior scope without consuming event")
	var wrong_scope := scope.duplicate()
	wrong_scope.area_generation = 4
	check(not owner.receive({"scope":wrong_scope,"serial":2,"change":{"mode":[1,0],"points":[]}}).accepted and owner.snapshot().last_serial == 1, "future area event not consumed")
	check(not owner.receive({"scope":scope,"serial":2,"change":{"mode":[0,0],"points":[{"x":0,"y":0}]}}).available and owner.snapshot().last_serial == 1, "malformed event not consumed")
	var creature := source(12,5)
	world.desired[12] = {"object":creature}
	check(owner.observe_object(creature,[15,5,0],null,"create").available, "client-known actor participates before visual install")
	row = entry(owner.snapshot(),12)
	check(row.prior_query230 == 0 and row.fade.status == 0 and row.fade.opacity_word == 0 and not row.instance_present, "creature prior230=1 change uses immediate0 then stores query0")
	check(owner.receive({"scope":scope,"serial":2,"change":{"mode":[0,0],"points":[{"state":1,"x":1,"y":0}]}}).accepted, "raw tile reveal for unloaded actor")
	row = entry(owner.snapshot(),12)
	check(row.fade.desired == 1 and row.fade.status == 0, "tile notifications use target setter only")
	check(owner.observe_object(creature,[15,5,0],null,"position").available, "existing creature position boundary")
	row = entry(owner.snapshot(),12)
	check(row.prior_query230 == 1 and row.fade.status == 1 and row.fade.opacity_word == Alpha.ONE_WORD, "movement transition dispatches from prior230 then stores new value")
	var known_before: int = owner.snapshot().members.size()
	var static_object := source(13,9)
	static_object.staticState = {"appearance":1}
	world.desired[13] = {"object":static_object}
	check(not owner.observe_object(static_object,[5,5,0],null,"create").accepted and owner.snapshot().members.size() == known_before, "ClientArea static geometry is not ordinary CNWC object")
	var item := source(14,6)
	world.desired[14] = {"object":item}
	owner.observe_object(item,[5,5,1],null,"area-entry")
	row = entry(owner.snapshot(),14)
	check(row.fade.status == 1 and row.fade.desired == 1 and row.fade.opacity_word == Alpha.ONE_WORD, "visible native item entry immediate1")
	var deferred := source(15,9)
	world.desired[15] = {"object":deferred}
	live.target_ready = false
	owner.observe_object(deferred,[5,5,1],null,"create")
	check(entry(owner.snapshot(),15).fade.opacity_word == null, "missing target is explicit null, not invented alpha0")
	live.target_ready = true
	owner.advance({"snapshot_us":200000})
	check(entry(owner.snapshot(),15).fade.opacity_word == Alpha.word(0.1), "deferred immediate target resolves before existing fade clock")
	var gated := source(16,9)
	world.desired[16] = {"object":gated}
	owner.observe_object(gated,[5,5,1],null,"create")
	var gated_before: Dictionary = entry(owner.snapshot(),16).fade
	check(owner.set_native_gates(16,Lifetime.token(gated),1,0).available,"native setter gate admitted with exact lifetime")
	var count_before := publications.size()
	owner.observe_object(gated,[5,5,1],null,"mode")
	check(publications.size() == count_before and entry(owner.snapshot(),16).fade == gated_before,"native104==1 skips immediate and target setters")
	check(not owner.set_native_gates(16,Lifetime.token(gated),"0",0).available,"native gate fields never coerce strings")
	owner.remove(16,Lifetime.token(gated))
	var replacement := source(11,9,2)
	world.desired[11] = {"object":replacement}
	owner.observe_object(replacement,[5,5,2],actor,"create")
	check(not owner.remove(11,Lifetime.token(object)).accepted and entry(owner.snapshot(),11).lifetime == Lifetime.token(replacement), "stale removal cannot retire reused ID")
	check(not owner.observe_object(object,[15,5,2],null,"position").available and entry(owner.snapshot(),11).lifetime == Lifetime.token(replacement) and entry(owner.snapshot(),11).position_native == [5.0,5.0,2.0],"stale observation cannot retire or move reused full-ID member")
	check(owner.bind_instance(12,Lifetime.token(creature),actor).available, "late visual receives retained actor alpha")
	var detached := owner.snapshot()
	detached.members[0].fade.opacity_word = 123
	detached.members[0].position_native[0] = 999
	check(entry(owner.snapshot(),11).fade.opacity_word == 0 and entry(owner.snapshot(),11).position_native[0] == 5, "cold snapshot detached from state/index")
	actor.free()
	check(not entry(owner.snapshot(),11).instance_present and not entry(owner.snapshot(),12).instance_present, "freed weak visuals not retained/replaced")
	live.current = false
	check(not owner.receive({"scope":scope,"serial":3,"change":{"mode":[1,0],"points":[]}}).available, "retired connection cannot publish")
	owner.close()
	check(states == [1,1,0,0] and owner.snapshot().members.is_empty(), "close clears only private state, not canonical tiles")
	live.current = true
	check(owner.configure(world,scope,{"width":2,"height":2,"flags":1,"states":states},callbacks).available and owner.snapshot().last_serial == -1,"closed owner can configure fresh lifecycle with reset delivery serial")
	var close_callbacks := callbacks.duplicate()
	close_callbacks.target_alpha = func(_id: int,_lifetime: Array,_revealed: int) -> Dictionary:
		owner.close()
		return {"available":true,"alpha_word":Alpha.ONE_WORD}
	owner.close()
	owner.configure(world,scope,{"width":2,"height":2,"flags":1,"states":states},close_callbacks)
	check(not owner.observe_object(replacement,[5,5,2],null,"create").available and owner.snapshot().members.is_empty(),"target callback closing scope cannot republish or resurrect old member")
	world.free()
	verify_active_fade_order()
	verify_creature_disclosure()
	var native_batch := ClassDB.class_exists(&"NwnParticleKernel") and ClassDB.class_has_method(&"NwnParticleKernel", &"scene_fade_step_batch")
	if "--require-native-batch" in OS.get_cmdline_user_args(): check(native_batch,"Native fade batch registered")
	if native_batch:
		verify_native_fade_words()
		verify_active_fade_order(true)
	var report := {"checks":checks,"failures":failures,"native_batch":native_batch,"scope":"Boundary-driven Godot scene visibility integration with fake canonical owner/publication callbacks; pure native query, no game assets/server/GPU or actual renderer lifecycle claim"}
	FileAccess.open(report_path,FileAccess.WRITE).store_string(JSON.stringify(report,"\t"))
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
