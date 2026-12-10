extends RefCounted

# Port of the existing decoded Sound Object scheduler. WorldAudio owns loading,
# mixed playback, distance admission and the per-source spatial channel.
const SoundState := preload("res://systems/world_sound_state.gd")
var audio: Node
var area: Dictionary
var time: Dictionary
var sources: Dictionary = {}
var random := RandomNumberGenerator.new()
var paused_at := -1
var output_enabled := false

func _init(owner: Node, initial_area: Dictionary) -> void:
	audio = owner
	area = {"width":initial_area.get("width",0), "height":initial_area.get("height",0), "tiles":initial_area.get("tiles",[])}
	random.randomize()
	for data: Variant in initial_area.get("sounds", []): _add(data, Time.get_ticks_msec())

func set_output_enabled(enabled: bool) -> void:
	if output_enabled == enabled: return
	output_enabled = enabled
	var now := Time.get_ticks_msec()
	for row: Dictionary in sources.values():
		if not enabled:
			_drop_voice(row)
			continue
		# Resume the newest authoritative active state, with the area's clock
		# and original clip order. Original mode never allocates an audio source.
		row.active = row.wire_active
		row.refs = row.initial_refs.duplicate()
		row.point = row.wire_point
		row.first = true
		row.index = 0
		row.gap = _interval(row)
		row.remaining = 0
		row.last = now
		row.loop_pending = row.active and row.loop

func _voice(row: Dictionary) -> Dictionary:
	return audio.voices.get(int(row.source), {})

func _drop_voice(row: Dictionary) -> void:
	if int(row.source) >= 0: audio.destroy(row.source)
	row.source = -1
	row.loading = false

func update_clock(value: Dictionary, paused: bool) -> void:
	time = value
	if paused == (paused_at >= 0): return
	var now := Time.get_ticks_msec()
	if paused and paused_at < 0: paused_at = now
	elif not paused and paused_at >= 0:
		for row: Dictionary in sources.values(): row.last += maxi(0, now - maxi(paused_at, int(row.last)))
		paused_at = -1
	for row: Dictionary in sources.values():
		var voice := _voice(row)
		if not is_instance_valid(voice.get("player")): continue
		# The engine registers a 3D playback on its next physics step. Cancel
		# pending starts as well as active playback, then resume at the same seek.
		if paused:
			voice.placed_resume_position = voice.player.get_playback_position()
			voice.player.stop()
		elif voice.has("placed_resume_position"):
			var position := float(voice.placed_resume_position)
			voice.erase("placed_resume_position")
			voice.player.play(position)

func _add(data: Variant, now: int) -> void:
	if not data is Dictionary or not data.get("position") is Array or data.position.size() != 3 or not data.get("refs") is Array or not data.get("fields") is Dictionary:
		return
	var id := int(data.get("id", -1))
	if id < 0x80000000 or id > 0xffffffff or sources.has(id): return
	var f: Dictionary = data.fields
	var reference := float(f.get("350", 0))
	var maximum := float(f.get("354", 0))
	if not is_finite(reference) or not is_finite(maximum) or reference < 0.0 or maximum <= 0.0 or maximum < reference: return
	var refs: Array[String] = []
	for value: Variant in data.refs:
		if value is String: refs.append(SoundState.resource_ref(value).to_lower())
	if refs.is_empty(): return
	var point := SoundState.position(data.position, 0)
	if not Vector3(point[0],point[1],point[2]).is_finite(): return
	var positional := bool(f.get("30c", false))
	var loop := bool(f.get("310", false))
	var continuous := bool(f.get("358", false))
	var random_position := bool(f.get("32c", false))
	var interval := int(f.get("348", 0))
	# Stock chose the priority before promoting simple continuous sounds to loops.
	var priority := (3 if positional else 2) if loop else (20 if positional else 19)
	loop = loop or (continuous and refs.size() == 1 and not random_position and interval == 0)
	var profile := {"positional":positional, "loop":loop, "priority":priority, "referenceDistance":reference,
		"maxDistance":maximum, "volume":int(f.get("314",127)) & 255}
	var active := bool(f.get("308", false))
	var row := {"source":-1,"wire_active":active,"active":active,"loop":loop,"volume":int(f.get("314",127)),"profile":profile,
		"times":int(f.get("31c",0)),"hours":int(f.get("324",0)),"interval":interval,"variation":int(f.get("34c",0)),
		"volumeVariation":int(f.get("318",0)),"pitchVariation":clampf(float(f.get("320",0)), 0.0, 1.0),
		"continuous":continuous,"shuffle":bool(f.get("35c",false)),"randomPosition":random_position,
		"range_x":float(f.get("330",0)),"range_y":float(f.get("334",0)),"refs":refs,"initial_refs":refs.duplicate(),
		"originHeight":float(point[2]),"point":point,"wire_point":point,"first":true,"index":0,"remaining":0,"gap":0,
		"last":now,"loop_pending":active and loop,"loading":false}
	row.gap = _interval(row)
	sources[id] = row

func receive(command: Dictionary) -> void:
	var id := int(command.get("objectId", -1))
	var operation := int(command.get("operation", -1))
	var state: Dictionary = command.get("sound", {})
	if operation == 6:
		if int(state.get("id", -1)) == id: _add(state, Time.get_ticks_msec())
		return
	if not sources.has(id): return
	var row: Dictionary = sources[id]
	match operation:
		2:
			row.wire_active = true
			if not is_instance_valid(_voice(row).get("player")):
				row.gap = 0
				row.remaining = 0
				row.first = true
				row.last = Time.get_ticks_msec()
				row.loading = false
			if not row.active:
				row.gap = 0
				row.active = true
				row.loop_pending = row.loop
		3:
			row.wire_active = false
			row.active = false
			row.gap = 0
			row.remaining = 0
			row.loading = false
			if int(row.source) >= 0: audio.stop(row.source)
		4:
			row.volume = int(state.get("fields", {}).get("314", row.volume))
			row.profile.volume = row.volume & 255
		5:
			if state.get("position") is Array and state.position.size() == 3:
				row.point = SoundState.position(state.position, 0)
				row.wire_point = row.point
				if int(row.source) >= 0: audio.move(row.source, row.point)
		7:
			_drop_voice(row)
			sources.erase(id)

func _interval(row: Dictionary) -> int:
	var base := int(row.interval)
	var variance := int(row.variation)
	if base == 0 or variance == 0: return base
	return maxi(0, base - variance + random.randi_range(0,0x7fff) % (variance * 2))

func _allowed(row: Dictionary) -> bool:
	if row.times == 0: return (int(row.hours) & (1 << (int(time.get("hour", 0)) & 31))) != 0
	var phase := int(time.get("timeOfDay", 0))
	return row.times != (2 if phase in [0,1,3] else 1)

func _select(row: Dictionary) -> String:
	if not row.first:
		if int(row.index) < row.refs.size() - 1:
			row.index += 1
			return row.refs[row.index]
		if not row.continuous: return ""
		if row.shuffle:
			var prior: Array = row.refs.duplicate()
			row.refs.clear()
			while not prior.is_empty():
				var index := random.randi_range(0,0x7fff) % prior.size()
				row.refs.append(prior.pop_at(index))
	else:
		row.first = false
	row.index = 0
	return row.refs[0] if not row.refs.is_empty() else ""

func _vary_position(row: Dictionary) -> void:
	var point: Array = row.point.duplicate()
	var indices := [0, 0]
	var size := [int(area.get("width", 0)), int(area.get("height", 0))]
	if size[0] <= 0 or size[1] <= 0: return
	for axis in 2:
		var extent: float = row.range_x if axis == 0 else row.range_y
		var maximum := float(size[axis])*10.0
		var minimum := 0.0 if extent == 0.0 else maxf(0.0, float(point[axis])-extent)
		var span := maximum if extent == 0.0 else minf(maximum, float(point[axis])+extent)-minimum
		var hundredths := int(span*100.0)
		point[axis] = minimum
		if hundredths > 0: point[axis] += float(random.randi_range(0,0x7fff) % hundredths)/100.0
		point[axis] = SoundState.f(point[axis])
		if point[axis] < 0.0 or point[axis] > maximum: return
		indices[axis] = maxi(0, ceili(point[axis]/10.0)-1)
	var tiles: Array = area.get("tiles", [])
	var index := int(indices[0] + indices[1]*size[0])
	if index >= tiles.size(): return
	var height: Variant = tiles[index].get("fields", {}).get("18")
	if not (height is int or height is float): return
	point[2] = float(height) + row.originHeight
	row.point = point
	audio.move(row.source, point)

func pitch_rate(rate: int, variance: float) -> float:
	if rate <= 0 or variance <= 0.0: return 1.0
	var add := (random.randi_range(0,0x7fff) & 1) != 0
	var span := int(SoundState.f(SoundState.f(float(rate) * (1.0 if add else 0.5)) * variance))
	if span <= 0: return 1.0
	return float(rate + (1 if add else -1) * (random.randi_range(0,0x7fff) % span)) / float(rate)

func _start(row: Dictionary, resource: String) -> void:
	if int(row.source) < 0:
		var created: int = audio.create_sound(resource)
		if created < 0: return
		row.source = created
		var voice := _voice(row)
		voice.placed = true
		voice.profile = row.profile
		audio.move(created,row.point)
	var source := _voice(row)
	if source.requested or is_instance_valid(source.player): audio.stop(row.source)
	source.name = resource
	source.resourceId = -1
	var level := int(row.volume) & 255
	if row.volumeVariation > 0 and not row.loop:
		level = clampi(int(row.volume) + random.randi_range(0,0x7fff) % (2 * int(row.volumeVariation)) - int(row.volumeVariation), 0, 127)
	source.profile.volume = level
	source.placed_pitch = 0.0 if row.loop else row.pitchVariation
	if row.randomPosition and not row.loop: _vary_position(row)
	audio.play(row.source)
	row.loading = true

func _load_result(row: Dictionary) -> void:
	var voice: Dictionary = audio.voices[row.source]
	var result: Dictionary = audio.resources.get(int(voice.resourceId), {})
	if not result.is_empty() and result.stream == null and not result.failed: return
	row.loading = false
	if result.is_empty() or result.failed:
		if row.loop or row.refs.size() < 2:
			row.active = false
			row.gap = 0
			return
		row.refs.remove_at(row.index)
		row.index = maxi(0, int(row.index)-1)
	else:
		row.remaining = int(result.metadata.get("timing", {}).get("duration", int(result.stream.get_length()*1000.0)))
	if not row.loop and (row.continuous or int(row.index) < row.refs.size()-1) and row.interval != 0:
		row.gap = _interval(row)

func advance(now: int) -> void:
	if not output_enabled or sources.is_empty() or time.is_empty() or paused_at >= 0: return
	for row: Dictionary in sources.values():
		if not row.active: continue
		if not _allowed(row):
			if _voice(row).get("requested",false):
				audio.stop(row.source)
				row.loop_pending = row.loop
				row.loading = false
			continue
		if row.loading:
			_load_result(row)
			continue
		if row.loop:
			if row.loop_pending:
				row.loop_pending = false
				row.first = true
				_start(row, _select(row))
			continue
		var elapsed := maxi(0, now - int(row.last))
		row.last = now
		if row.remaining > 0:
			if elapsed < row.remaining:
				row.remaining -= elapsed
				continue
			row.remaining = 0
			elapsed = 0
		if row.gap > 0:
			if elapsed < row.gap:
				row.gap -= elapsed
				continue
			row.gap = 0
		var resource := _select(row)
		if resource.is_empty():
			row.active = false
			row.gap = 0
		else:
			_start(row, resource)

func close() -> void:
	for row: Dictionary in sources.values(): _drop_voice(row)
	sources.clear()
