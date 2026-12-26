extends Node
# A local room for the native test. Use the actual area audio device with the
# installed catalog and the headless driver's real playback and voice lifetime.
const Audio := preload("res://systems/native_render/effect_audio.gd")
const Wave := preload("res://systems/native_data/wave_data.gd")

var world: Node:
	get: return self
var world_audio := Audio.new()
var world_scope := {"ticket": 1}
var generation := 1
var closed := false
var retiring := false
var pivots := {}
var controlled_id := -1
var catalog
var error := ""

func begin(source) -> bool:
	catalog = source
	add_child(world_audio)
	world_audio.configure(self)
	if AudioServer.get_driver_name() != "Dummy": return false
	for prefix in Audio.THUNDER_BANKS:
		for variant in range(1, 5):
			var parser := Wave.new()
			var wave := parser.parse(catalog.get_resource(prefix + str(variant), 4))
			if wave.is_empty() or not parser.failure.is_empty():
				push_error("Invalid thunder bank ", prefix, variant, " ", parser.failure)
				return false
	if world_audio.alloy_thunder(2, 1) or world_audio.alloy_thunder(1, 2): return false
	retiring = true
	if world_audio.alloy_thunder(1, 0): return false
	retiring = false
	if not ClassDB.class_call_static(&"NwnAlloy", &"storm_audio", 1, world_audio).is_empty(): return false
	return not ClassDB.class_call_static(&"NwnAlloy", &"storm_audio", 1, world_audio).is_empty()

func diagnose(_code: String, message: String, _id: int) -> void:
	error = message

func command(value: Dictionary) -> void:
	if value.kind != "world-audio-resource": return
	var bytes: PackedByteArray = catalog.get_resource(value.name, 4)
	var parser := Wave.new()
	var wave := parser.parse(bytes)
	world_audio.resource_ready(value.resourceId, {"bytes":bytes, "value":wave, "error":parser.failure})

func finish() -> bool:
	var played: int = world_audio.history.size()
	var ok: bool = error.is_empty() and played == 3 and world_audio.stats.created == 3 and world_audio.stats.failed == 0
	for entry in world_audio.history:
		if entry.profile.positional or entry.profile.loop or entry.duration <= 0: ok = false
		print("CX thunder device played ", entry.name, " seconds=", entry.duration)
	world_audio.close()
	if not world_audio.voices.is_empty() or not world_audio.resources.is_empty() or world_audio.alloy_thunder(1, 1): ok = false
	if ok: print("CX thunder banks=8 played=3 dummy released, duplicate and stale inputs refused")
	else: push_error("Thunder playback ", error, " count=", played)
	return ok
