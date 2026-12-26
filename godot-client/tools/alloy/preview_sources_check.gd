extends "res://tools/alloy/blind_lights_check.gd"

# Exercise the live backend without a second renderer. Pass only the native
# game records, in the order returned by the admitted actor's effect owner.
const Source := preload("res://tools/alloy/cx_chat.gd")

func _sequence() -> void:
	_world.catalog = _catalog
	var subject := _creature(TRANSFER_ID)
	subject.appearance = {"appearance":16}
	if not await _adopt(subject): return
	_fx = Effects.new()
	_world.effects = _fx
	_world.add_child(_fx)
	_fx.configure(_world)
	_fx.set_process(false)
	for attempt in 6000:
		if _fx.tables_ready(): break
		await process_frame
	if not _check(_fx.tables_ready(), "missing installed effect tables"): return
	var samples := []
	# Group changes within a single CX read. The second and third 175 have
	# the same row and transform, but distinct physical owners.
	for change in [["A",175], ["A",243], ["A",153], ["D",153], ["A",247], ["D",175], ["D",243], ["D",247],
			["A",175], ["D",175,true], ["A",175], ["D",175,true], ["A",175,true], ["A",153], ["D",153,true], ["D",175]]:
		_loop(TRANSFER_ID, change[0], false, false, change[1])
		for tick in (120 if change[0] == "D" else 3):
			_fx.advance(0.1)
			if change[0] == "D" and not _fx.entries.values().any(func(e): return e.visual == change[1]): break
		if change.size() == 3: continue
		var rows: Variant = Source.current_effect_sources(_fx, TRANSFER_ID)
		if not _check(rows is Array, "unavailable current actor effects"): return
		for row in rows:
			row[8] = row[8].hex_encode()
			row.append(_fx.records[row[0]].record.get("networkTransform"))
		samples.append(rows)
	if not _check(not samples[0].is_empty() and samples[-1].is_empty(), "physical effect lifetime"): return
	print("CX physical sources ", JSON.stringify(samples))