extends RefCounted
## Only the live Alloy host decides whether markers are enabled. Send only
## boundaries and event kinds, without clocks, payloads, history or file I/O.
enum { TICK, PROTOCOL, SESSION, OBSERVATION, BEFORE_WORLD, WORLD, AFTER_WORLD,
	PRESENTER, ENVIRONMENT, ACTORS, EFFECTS, HUD, BETWEEN_TICKS,
	NUI, PARTY, ACTIONS, INVENTORY, QUICKBAR, SPELLBOOK, SPELL_CATALOG,
	SPELL_RELOAD, SPELL_PLAYER, INTERACTION, MAP, PANELS, CUSTOM_TOKEN, TLK_OVERRIDES,
	MOTION, POSE_INPUTS, COMBAT, FINISH_MOTION, EFFECT_EVENTS, EFFECT_SOURCES,
	EFFECT_RECORDS, EFFECT_VISUALS, PROJECTILES, WORLD_AUDIO, AREA_ENVIRONMENT, MODEL_REFERENCE, PRE_DRAW_TO_TICK }

static var active := false

# Observe real application draws only. A native present does not require one.
static func before_draw() -> void:
	mark(PRE_DRAW_TO_TICK)

static func begin(in_world: bool) -> void:
	active = in_world and ClassDB.class_call_static(&"NwnAlloy", &"frame_drop_stage", TICK, Engine.max_fps) == 1

static func mark(stage: int, count: int = -1) -> void:
	if active:
		ClassDB.class_call_static(&"NwnAlloy", &"frame_drop_stage", stage, count)
