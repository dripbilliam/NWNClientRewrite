extends RefCounted

const SoundOptions := preload("res://systems/native_data/sound_options.gd")
const MAX_FILTERED := 12
const MAX_WALL_PROBES := 4
const INTERVAL := 0.12
const ROOM_AXES := [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK, Vector3.UP]
const ROOM_RANGE := 12.0
const MIN_CUTOFF := 1600.0
const OPEN_CUTOFF := 20500.0

var _sources: Dictionary = {}
var _slots: Array[Dictionary] = []
var _room_buses: Dictionary = {}
var _room_samples: Array[float] = []
var _room_cursor := 0
var _room_anchor := Vector3.INF
var _room_size := 0.42
var _room_wet := 0.0
var _wall_cursor := 0
var _epoch := 0
var _device: Array = []
var _prefix: String
var stats := {"wall_probes":0, "room_probes":0, "max_wall_batch":0, "device_rebuilds":0}

func _init() -> void:
	_prefix = "NWN Spatial %d" % get_instance_id()
	_room_samples.resize(ROOM_AXES.size())
	_room_samples.fill(-1.0)

static func category(row: Dictionary) -> StringName:
	return SoundOptions.world_bus(row.profile.priority)

static func positional(row: Dictionary) -> bool:
	return is_instance_valid(row.player) and row.player is AudioStreamPlayer3D and category(row) != SoundOptions.MUSIC_BUS

func step(voices: Dictionary, ear: Vector3, indoors: bool, geometry_trace: Callable) -> void:
	_epoch += 1
	var device := [AudioServer.output_device, AudioServer.get_speaker_mode(), AudioServer.get_mix_rate()]
	if _device != device or _graph_replaced():
		if not _device.is_empty(): stats.device_rebuilds += 1
		retire_graph(voices)
		_device = device
	var config := SoundOptions.spatial_mix
	var probe := geometry_trace if config.wall_muffling else Callable()
	_estimate_room(ear, geometry_trace if indoors and config.room_reverb else Callable())
	if _room_wet > 0.0:
		for name in [SoundOptions.EFFECTS_BUS, SoundOptions.VOICES_BUS]: _room_bus(name)
	elif not _room_buses.is_empty():
		for room: Dictionary in _room_buses.values():
			if room.effect.wet != 0.0: room.effect.wet = 0.0
	var audible: Array[Dictionary] = []
	for row: Dictionary in voices.values():
		if not positional(row): continue
		if float(row.get("lastGain", 0)) <= 0.0:
			row.player.bus = category(row)
			continue
		var output: StringName = _target_bus(category(row)) if not _sources.has(int(row.id)) else _sources[int(row.id)].name
		if row.player.bus != output: row.player.bus = output
		if config.distance_filter or probe.is_valid():
			audible.append({"row":row, "score":float(row.lastGain) * (1.3 if category(row) == SoundOptions.VOICES_BUS else 1.0)
				+ (0.015 if _sources.has(int(row.id)) else 0.0)})
	audible.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.row.id) < int(b.row.id) if a.score == b.score else a.score > b.score)
	var selected: Dictionary = {}
	for index in mini(audible.size(), MAX_FILTERED):
		var row: Dictionary = audible[index].row
		selected[int(row.id)] = row
	for id: int in _sources.keys():
		if not selected.has(id): release(id, voices.get(id, {}))
	for id: int in selected:
		var row: Dictionary = selected[id]
		var slot: Dictionary = _sources.get(id, {})
		if slot.is_empty(): slot = _assign(id)
		if not slot.is_empty():
			_route_slot(row, slot)
	if probe.is_valid(): _sample_walls(ear, probe, selected)
	for id: int in _sources:
		_apply_filter(_sources[id], selected[id], config.distance_filter, probe.is_valid())

func _graph_replaced() -> bool:
	for slot: Dictionary in _slots:
		if AudioServer.get_bus_index(slot.name) < 0: return true
	for room: Dictionary in _room_buses.values():
		if AudioServer.get_bus_index(room.name) < 0: return true
	return false

func _estimate_room(ear: Vector3, trace: Callable) -> void:
	if not trace.is_valid():
		_room_wet = 0.0
		_room_anchor = Vector3.INF
		_room_cursor = 0
		return
	if not _room_anchor.is_finite() or _room_anchor.distance_squared_to(ear) >= 16.0:
		_room_anchor = ear
		_room_samples.fill(-1.0)
		_room_cursor = 0
		_room_wet = 0.0
	var hit: Variant = trace.call(_room_anchor, _room_anchor + ROOM_AXES[_room_cursor] * ROOM_RANGE)
	_room_samples[_room_cursor] = clampf(_room_anchor.distance_to(hit), 0.0, ROOM_RANGE) if hit is Vector3 else ROOM_RANGE
	stats.room_probes += 1
	_room_cursor = (_room_cursor + 1) % ROOM_AXES.size()
	if _room_cursor != 0: return
	var enclosed := 0
	var distance := 0.0
	for sample: float in _room_samples:
		enclosed += int(sample < ROOM_RANGE - 0.01)
		distance += sample
	_room_wet = 0.07 + 0.02 * float(enclosed) if enclosed >= 2 else 0.0
	_room_size = lerpf(0.25, 0.72, distance / (ROOM_RANGE * ROOM_AXES.size()))

func _room_bus(category_bus: StringName) -> void:
	if _room_buses.has(category_bus):
		var existing: Dictionary = _room_buses[category_bus]
		if not is_equal_approx(existing.effect.wet, _room_wet): existing.effect.wet = _room_wet
		if not is_equal_approx(existing.effect.room_size, _room_size): existing.effect.room_size = _room_size
		return
	if AudioServer.bus_count >= 255 or AudioServer.get_bus_index(category_bus) < 0: return
	var insertion := AudioServer.bus_count
	# The mixer processes highest to lowest. A filter must send to a lower bus.
	for slot: Dictionary in _slots:
		insertion = mini(insertion, AudioServer.get_bus_index(slot.name))
	AudioServer.add_bus(insertion)
	var name := StringName("%s room %s" % [_prefix, category_bus])
	AudioServer.set_bus_name(insertion, name)
	AudioServer.set_bus_send(insertion, category_bus)
	var reverb := AudioEffectReverb.new()
	reverb.dry = 1.0
	reverb.wet = _room_wet
	reverb.room_size = _room_size
	reverb.predelay_msec = 30.0
	reverb.predelay_feedback = 0.1
	AudioServer.add_bus_effect(insertion, reverb)
	_room_buses[category_bus] = {"name":name, "effect":reverb}

func _target_bus(category_bus: StringName) -> StringName:
	if _room_wet > 0.0 and _room_buses.has(category_bus): return _room_buses[category_bus].name
	return category_bus

func _assign(id: int) -> Dictionary:
	var slot: Dictionary = {}
	for available: Dictionary in _slots:
		if int(available.id) < 0 and int(available.reuse_epoch) <= _epoch:
			slot = available
			break
	if slot.is_empty():
		if _slots.size() >= MAX_FILTERED or AudioServer.bus_count >= 255: return {}
		var index := AudioServer.bus_count
		AudioServer.add_bus()
		var name := StringName("%s source %d" % [_prefix, _slots.size()])
		AudioServer.set_bus_name(index, name)
		var filter := AudioEffectLowPassFilter.new()
		filter.cutoff_hz = OPEN_CUTOFF
		filter.db = AudioEffectFilter.FILTER_12DB
		AudioServer.add_bus_effect(index, filter)
		slot = {"name":name,"effect":filter,"reuse_epoch":0}
		_slots.append(slot)
	slot.id = id
	slot.wall = false
	slot.occlusion = 0.0
	slot.output = &""
	_sources[id] = slot
	return slot

func _route_slot(row: Dictionary, slot: Dictionary) -> void:
	var output := _target_bus(category(row))
	if output != slot.output:
		AudioServer.set_bus_send(AudioServer.get_bus_index(slot.name), output)
		slot.output = output
	if row.player.bus != slot.name: row.player.bus = slot.name

func _sample_walls(ear: Vector3, trace: Callable, selected: Dictionary) -> void:
	var probes := 0
	for _attempt in mini(MAX_WALL_PROBES, _slots.size()):
		var slot := _slots[_wall_cursor]
		_wall_cursor = (_wall_cursor + 1) % _slots.size()
		if int(slot.id) < 0: continue
		var point: Vector3 = selected[slot.id].player.global_position
		var hit: Variant = trace.call(ear, point) if ear.distance_squared_to(point) > 0.1 else null
		slot.wall = hit is Vector3 and hit.distance_squared_to(ear) > 0.02 and hit.distance_squared_to(point) > 0.02
		probes += 1
	stats.wall_probes += probes
	stats.max_wall_batch = maxi(stats.max_wall_batch, probes)

func _apply_filter(slot: Dictionary, row: Dictionary, distance_filter: bool, walls: bool) -> void:
	slot.occlusion = move_toward(float(slot.occlusion), 1.0 if walls and slot.wall else 0.0, 0.5)
	var span := maxf(0.01, float(row.profile.maxDistance) - float(row.profile.referenceDistance))
	var fraction := clampf((float(row.get("acoustic_distance", 0)) - float(row.profile.referenceDistance)) / span, 0.0, 1.0)
	var open_cutoff := lerpf(OPEN_CUTOFF, 5000.0, pow(fraction, 1.5)) if distance_filter else OPEN_CUTOFF
	var cutoff := lerpf(open_cutoff, MIN_CUTOFF, slot.occlusion)
	if absf(float(slot.effect.cutoff_hz) - cutoff) >= 20.0: slot.effect.cutoff_hz = cutoff
	var index := AudioServer.get_bus_index(slot.name)
	var db := -10.0 * float(slot.occlusion)
	if not is_equal_approx(AudioServer.get_bus_volume_db(index), db): AudioServer.set_bus_volume_db(index, db)

func release(id: int, row: Dictionary) -> void:
	if not _sources.has(id): return
	var slot: Dictionary = _sources[id]
	_sources.erase(id)
	if not row.is_empty() and positional(row): row.player.bus = _target_bus(category(row))
	slot.id = -1
	# Give the retired playback a mixer interval before assigning the lane again.
	slot.reuse_epoch = _epoch + 2

func retire_graph(voices: Dictionary) -> void:
	for row: Dictionary in voices.values():
		if positional(row): row.player.bus = category(row)
	for slot: Dictionary in _slots: _remove_bus(slot.name)
	for room: Dictionary in _room_buses.values(): _remove_bus(room.name)
	_slots.clear()
	_sources.clear()
	_room_buses.clear()
	_room_wet = 0.0
	_room_anchor = Vector3.INF
	_wall_cursor = 0

func snapshot() -> Dictionary:
	var result := stats.duplicate()
	result.merge({"filters":_sources.size(), "allocated_buses":_slots.size(), "reverb_buses":_room_buses.size(), "room_wet":_room_wet})
	return result

static func _remove_bus(name: StringName) -> void:
	var index := AudioServer.get_bus_index(name)
	if index > 0: AudioServer.remove_bus(index)
