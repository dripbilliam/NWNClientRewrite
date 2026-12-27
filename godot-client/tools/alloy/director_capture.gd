extends RefCounted
# Presentation-only facts that live outside the CX scene. Player identity
# never crosses the writer boundary. Never serialize a complete game record.
const HOST := &"NwnAlloy"

static func control(generation: int, operation: String) -> String:
	return ClassDB.class_call_static(HOST, &"director_input", generation, operation)

const Plates := preload("res://tools/alloy/cx_plate_objects.gd")

static func presented(world, generation: int, ui = null, fixture_names: Dictionary = {}) -> String:
	if control(generation, "pending") != "active": return ""
	var facts := {"Tileset":str(world.terrain.definition.get("tileset_name", ""))}
	# Reuse the character label and identity checks from the current area.
	# Never copy captions, chat strings, roster entries or login identities.
	var names := {}
	if is_instance_valid(ui):
		for id: int in world.alloy_creature_models:
			var plate := Plates.object_facts(ui, world, id)
			if plate.get("visible", false) and plate.type == 5 and plate.has("name"):
				names[str(id)] = plate.name
	elif OS.get_environment("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1":
		names = fixture_names
	facts.Names = names
	var effects = world.effects
	if is_instance_valid(effects):
		if is_instance_valid(effects.projectiles):
			var projectiles := []
			for flight: Dictionary in effects.projectiles.active.values():
				if is_instance_valid(flight.get("model")): projectiles.append(flight.model.serial)
			facts.Projectiles = projectiles
		if is_instance_valid(effects.world_audio):
			var voices := []
			for voice: Dictionary in effects.world_audio.voices.values():
				var player = voice.player
				if not is_instance_valid(player) or player.stream == null or not player.playing: continue
				var profile: Dictionary = voice.profile
				voices.append({"Key":str(player.get_instance_id()), "Name":voice.name,
					"Position":voice.position if profile.positional else null,
					"Offset":player.get_playback_position(), "Gain":player.volume_linear,
					"Pitch":player.pitch_scale, "Loop":profile.loop,
					"MaxDistance":profile.maxDistance, "MinDistance":profile.referenceDistance})
			facts.Voices = voices
	return control(generation, JSON.stringify(facts))
