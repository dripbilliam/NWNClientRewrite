extends RefCounted
## Only the live Alloy host decides whether markers are enabled. These are
## boundary notifications, without clocks, history, measurements or file I/O.
enum { TICK, PROTOCOL, SESSION, OBSERVATION, BEFORE_WORLD, WORLD, AFTER_WORLD,
	PRESENTER, ENVIRONMENT, ACTORS, EFFECTS, HUD, BETWEEN_TICKS }

static var active := false

static func begin(in_world: bool) -> void:
	active = in_world and ClassDB.class_call_static(&"NwnAlloy", &"frame_drop_stage", TICK, Engine.max_fps) == 1

static func mark(stage: int) -> void:
	if active:
		ClassDB.class_call_static(&"NwnAlloy", &"frame_drop_stage", stage, -1)
