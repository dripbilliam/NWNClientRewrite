extends SceneTree
# Input verification only. Observe the production plate owner's receipt,
# before CX consumes it. No UI or renderer is constructed.
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Floating = preload("res://systems/native_script_floating.gd")
const Plates = preload("res://tools/alloy/cx_nameplates.gd")

var checks := 0
var failures: Array[String] = []
var notes: Array[Dictionary] = []
var logs: Array[Dictionary] = []
var install := ""
var report := ""
var counts := {}

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func observed(scope: Array, witness: Array, line: PackedByteArray, font: String, colour: Vector3) -> void:
	notes.append({"scope":scope, "witness":witness, "line":line, "font":font, "colour":colour})

func make_ui(source: Dictionary, actor: Dictionary):
	notes.clear()
	logs.clear()
	var ui := Gameplay.new()
	ui.generation = int(source.scope.generation)
	ui.area_id = int(source.scope.areaId)
	ui.native_connection_query = func(): return source.scope.connection
	ui.alloy_party = true
	ui._update_disclosures([actor], [])
	var owner := Floating.new()
	ui.script_floating = owner
	owner.log_message.connect(func(row): logs.append(row))
	ui.add_child(owner)
	ui.alloy_plates = Plates.new()
	ui.alloy_plates.setup(ui)
	ui.alloy_plates.combat_received.connect(observed)
	ui.speech_source_retired.connect(owner.withdraw)
	owner.configure(ui.text, ui.overhead_context, ui.overhead_source, ui.alloy_plates.combat_text)
	owner.configure_processing(false)
	return ui

func submit(ui, frame: Dictionary) -> void:
	ui.receive(frame.message, int(frame.generation), ui.overhead_context().connection)

func load_text(ui) -> PackedByteArray:
	check(ui.text.base.open_file(install.path_join("lang/en/data/dialog.tlk")), "Installed dialog.tlk")
	var female := install.path_join("lang/en/data/dialogf.tlk")
	var absent := not FileAccess.file_exists(female)
	if not absent: check(ui.text.female.open_file(female), "Installed dialogf.tlk")
	check(ui.text.publish_native_family(false, absent), "Publish installed language")
	var line: Dictionary = ui.text.fetch_native_reference(11, 0)
	check(line.get("found", false) and line.bytes == "Monks".to_ascii_buffer(), "Original English TLK row 11")
	return line.get("bytes", PackedByteArray())

func no_widgets(ui) -> void:
	var owner = ui.script_floating
	var legacy: Array[String] = []
	for field in ["resources", "overlay", "fonts", "art", "views", "pool", "active_entries", "anchor_reader", "gui_delta_reader", "alloy_chat"]:
		if field in owner: legacy.append(field)
	for method in ["_make_view", "ensure_view", "release_view"]:
		if owner.has_method(method): legacy.append(method)
	counts.legacyMembers = legacy
	check(legacy.is_empty() and owner.get_child_count() == 0 and owner.combat_text == ui.alloy_plates.combat_text
			and not ("floating_rows" in ui) and ui.queue.is_empty(), "Only CX owns the scoped combat output")
	for entry in owner.entries.values():
		check(not entry.has("model") and not entry.has("remaining") and not entry.has("lastPaint"),
				"No compiled Godot model, projection or fade clock")

func ordered(source: Dictionary) -> void:
	var ui = make_ui(source, source.target)
	var owner = ui.script_floating
	var original: Array = source.messages.duplicate(true)
	for frame in source.messages: submit(ui, frame)
	submit(ui, source.messages.back())
	check(owner.entries.size() == 16 and owner.queues.size() == 1 and notes.is_empty(), "One scoped FIFO, repeated receipt rejected")
	check(logs.size() == 6 and owner.pending_echo.size() == 6, "Literal echoes independent of unresolved TLK")
	owner.frame_advance(0.0, 0)
	owner.frame_advance(0.0, 400)
	owner.frame_advance(0.0, 0)
	check(notes.is_empty() and owner.entries.size() == 16 and owner.queues.values()[0].serials.size() == 15,
			"Cold TLK pop blocks later lines until localization")
	no_widgets(ui)
	var localized := load_text(ui)
	owner.data_changed()
	owner.data_changed()
	check(notes.size() == 1 and logs.size() == 12 and owner.pending_echo.is_empty(), "One delayed pop and one echo per eligible packet")
	for index in range(1, source.messages.size()):
		owner.frame_advance(0.0, 0)
		check(notes.size() == index + 1, "Next object tick releases one line %d" % index)
		owner.frame_advance(1.6, 399)
		owner.frame_advance(0.0, 1)
		check(notes.size() == index + 1, "Object cooldown independent of GUI time %d" % index)
	check(notes.size() == 16 and ui.alloy_plates._combat.size() == 16 and owner.queues.is_empty()
			and owner.entries.is_empty() and owner.diagnostics.is_empty(), "All original inputs delivered once")
	var witness := [int(source.target.id), int(source.target.nativeLifetime), int(source.target.clientKnownLifetime)]
	var scope := [int(source.scope.connection), int(source.scope.generation), int(source.scope.areaId)]
	for index in mini(notes.size(), source.messages.size()):
		var msg: Dictionary = source.messages[index].message
		var expected: PackedByteArray = localized if msg.type == 93 else msg.data.strings["0"].text.to_ascii_buffer()
		var note := notes[index]
		check(note.scope == scope and note.witness == witness and note.line == expected and not expected.is_empty()
				and note.font == "fnt_galahad14" and note.colour == Vector3.ONE, "Original bytes, owner and style %d" % index)
	var prefix := "<c" + String.chr(255) + String.chr(255) + String.chr(1) + ">"
	for index in logs.size():
		var row := logs[index]
		var echoed := "S11" if index < 6 else localized.get_string_from_ascii()
		check(row.type == (94 if index < 6 else 93) and row.cx_raw == prefix + echoed + "</c>"
				and row.flags == 128 and not row.has("rich"), "Exact script chat echo %d" % index)
	check(source.messages == original, "Decoded input remains immutable")
	no_widgets(ui)
	counts.inputs = notes.size()
	counts.echoes = logs.size()
	ui._update_disclosures([], [source.target.id])
	check(ui.alloy_plates._combat.is_empty(), "Withdrawal retires all unsubmitted lines")
	ui.close()
	check(owner.closed and owner.combat_text.is_null() and owner.entries.is_empty(), "Closed combat input")
	ui.free()

func before_tick(source: Dictionary) -> void:
	for change in ["replace", "snapshot", "remove"]:
		var ui = make_ui(source, source.previousTarget)
		var owner = ui.script_floating
		load_text(ui)
		submit(ui, source.previousMessages[0])
		# The current tenant's packet can arrive before the snapshot that
		# publishes the new disclosure, with the same ID and native lifetime.
		submit(ui, source.messages[8])
		check(owner.queues.size() == 2 and owner.entries.size() == 2 and notes.is_empty()
				and logs.size() == 2, "Two original witnesses before first tick " + change)
		var removed := [source.target.id] if change == "remove" else []
		if change == "snapshot":
			ui._snapshot_disclosures([source.target], true)
			owner.observe_sources()
		else:
			var changed: Array = ui._update_disclosures([source.target], removed)
			owner.observe_sources(changed)
		check(owner.queues.size() == 1 and owner.entries.size() == 1
				and owner.entries.has(int(source.messages[8].message.nativeTextEvent.serial)),
				"Retire only the withdrawn prompt before its first tick " + change)
		owner.frame_advance(0.0, 0)
		owner.frame_advance(0.0, 400)
		check(notes.size() == 1 and notes[0].witness[2] == source.target.clientKnownLifetime
				and notes[0].line == "S11".to_ascii_buffer() and owner.queues.is_empty() and owner.entries.is_empty()
				and logs.size() == 2, "Surviving prompt delivered once " + change)
		ui.close()
		ui.free()

func retirement(source: Dictionary) -> void:
	var ui = make_ui(source, source.previousTarget)
	var owner = ui.script_floating
	submit(ui, source.previousMessages[0])
	owner.frame_advance(0.0, 0)
	check(notes.is_empty() and owner.entries.size() == 1, "Prior tenant popped while TLK unavailable")
	ui._update_disclosures([source.target], [])
	owner.observe_sources([source.target.id])
	load_text(ui)
	owner.data_changed()
	check(notes.is_empty() and logs.size() == 1, "Stale localized line retains only its connection echo")
	submit(ui, source.messages[0])
	owner.frame_advance(0.0, 0)
	check(notes.size() == 1 and notes[0].witness[2] == source.target.clientKnownLifetime
			and logs.size() == 2, "New witness takes no cooldown from the same numeric ID")
	submit(ui, source.messages[8])
	ui.generation += 1
	owner.frame_advance(0.0, 400)
	owner.frame_advance(0.0, 0)
	check(notes.size() == 1 and logs.size() == 3 and owner.queues.is_empty() and owner.entries.is_empty(),
			"Area retirement suppresses queued line without revoking admitted echo")
	ui.close()
	ui.free()

func echo_only(source: Dictionary, frame: Dictionary) -> void:
	var ui = make_ui(source, source.target)
	var owner = ui.script_floating
	submit(ui, frame)
	owner.frame_advance(0.0, 0)
	check(logs.size() == 1 and notes.is_empty() and owner.queues.is_empty() and owner.entries.is_empty(),
			"Unanchored literal has only the requested log echo")
	ui.close()
	ui.free()

func notices(source: Dictionary) -> void:
	var ui = make_ui(source, source.objects[0])
	ui._update_disclosures(source.objects.slice(1), [])
	load_text(ui)
	var feedback := preload("res://systems/native_data/combat_feedback.gd").new()
	feedback.text = ui.text
	feedback.combat_text = ui.alloy_plates.combat_feedback
	for sample in source.cases:
		var before := notes.size()
		var message: Dictionary = sample.frame.message
		feedback.format(message)
		check(notes.size() - before == sample.recipients.size(), "CC%d notice count" % message.minor)
		for index in mini(sample.recipients.size(), notes.size() - before):
			var id := int(sample.recipients[index])
			var row: Dictionary = notes[before + index]
			check(row.witness == Plates.Anchor.witness(ui.overhead_source(id))
					and row.scope == [int(source.scope.connection), ui.generation, ui.area_id]
					and row.line.size() > 0 and row.font == "" and row.colour == Vector3.ONE,
					"CC%d ordered recipient %d" % [message.minor, id])
	check(notes.size() == 9 and ui.alloy_plates.pending_combat_inputs() == 9, "All CC6, CC9 and CC12 captions queued once")
	ui._update_disclosures([], [int(source.objects[3].id)])
	check(ui.alloy_plates.pending_combat_inputs() == 7, "Withdraw only the two counterspeller captions")
	ui._update_disclosures([], [int(source.objects[2].id)])
	check(ui.alloy_plates.pending_combat_inputs() == 2, "Withdraw the caster and skill captions")
	ui._update_disclosures([], [int(source.objects[0].id)])
	check(ui.alloy_plates.pending_combat_inputs() == 0, "Withdraw the two special attacks")
	ui.close()
	ui.free()

func whirlwind(source: Dictionary) -> void:
	var ui = make_ui(source, source.first)
	load_text(ui)
	var catalog := preload("res://systems/native_data/resource_catalog.gd").new()
	check(catalog.mount_install(install), "Installed ability catalog")
	var feat := preload("res://systems/native_data/two_da.gd").new().parse(catalog.get_resource("feat", 2017).get_string_from_ascii())
	ui.text.publish_table("feat", feat)
	var feedback := preload("res://systems/native_data/combat_feedback.gd").new()
	feedback.text = ui.text
	feedback.combat_text = ui.alloy_plates.combat_feedback
	var world := preload("res://systems/native_render/live_world_pending_appearances.gd").new()
	world.generation = ui.generation
	world.area_id = ui.area_id
	root.add_child(world)
	var id := int(source.first.id)
	var delivered := []
	world.combat.engine.whirlwind_cue.connect(func(row: Dictionary): delivered.append(row.get("sourceKnownLifetime")))
	world.whirlwind_feedback.connect(func(message: Dictionary, epoch: int):
		check(epoch == ui.generation, "Whirlwind was presented to the current area")
		feedback.format(message))
	var present := func(frame: Dictionary, actor: Dictionary):
		world.desired[id] = {"object":actor}
		world.receive_combat(frame)
		world.combat.update(0.0, world.desired)
	present.call(source.current, source.first)
	check(notes.size() == 1 and notes[0].witness == Plates.Anchor.witness(source.first)
			and notes[0].font == "" and notes[0].line.size() > 0, "Current Whirlwind banner")
	ui._update_disclosures([], [id])
	check(ui.alloy_plates.pending_combat_inputs() == 0, "Whirlwind withdrawal")
	ui._update_disclosures([source.second], [])
	present.call(source.late, source.second)
	check(notes.size() == 1 and ui.alloy_plates.pending_combat_inputs() == 0, "Delayed Whirlwind must not acquire the new disclosure")
	present.call(source.fresh, source.second)
	check(notes.size() == 2 and notes.back().witness == Plates.Anchor.witness(source.second)
			and notes.back().line == notes[0].line, "New Whirlwind on the renewed disclosure")
	check(delivered == [source.first.clientKnownLifetime, source.first.clientKnownLifetime, source.second.clientKnownLifetime],
			"All three actions retain their disclosure through the presentation queue")
	world.desired.clear()
	world.close()
	world.free()
	ui.close()
	ui.free()

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var pair := arg.split("=", true, 1)
		if pair.size() == 2: args[pair[0]] = pair[1]
	install = args["--install"]
	report = args["--report"]
	if FileAccess.file_exists(report):
		quit(2)
		return
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args["--fixture"]))
	notices(fixture.notices)
	whirlwind(fixture.whirlwind)
	ordered(fixture.main)
	before_tick(fixture.main)
	retirement(fixture.main)
	echo_only(fixture.main, fixture.missing.messages[8])
	echo_only(fixture.main, fixture.detached.messages[8])
	var out := FileAccess.open(report, FileAccess.WRITE)
	out.store_string(JSON.stringify(counts.merged({"success":failures.is_empty(), "checks":checks,
			"failures":failures, "scope":"CC11 receiver traces, CC6/9/12 and Whirlwind writer bytes, controlled disclosures and installed TLK. No live server or CX rendering."})) + "\n")
	out.close()
	quit(0 if failures.is_empty() else 1)
