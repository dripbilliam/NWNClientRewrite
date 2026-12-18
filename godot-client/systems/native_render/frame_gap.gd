extends RefCounted
# NwnFramePacing is a cold reader of completed main/render frames. A hitch
# is measured from the previous process callback to the current one. Match
# by timestamp since at collection the current main frame is still running.
const SWITCH := "--frame-pacing-metrics=on"
const PHASES := [
	["draw_return_ms","draw_region_return_us"], ["before_audio_ms","audio_begin_us"],
	["audio_ms","audio_end_us"], ["before_delay_ms","delay_begin_us"],
	["frame_delay_ms","end_us"],
]
const RENDER := [
	["begin_frame_ms","begin_frame_end_us"], ["setup_ms","setup_end_us"],
	["before_viewport_ms","viewport_begin_us"], ["viewport_ms","viewport_end_us"],
	["before_end_frame_ms","end_frame_begin_us"], ["end_frame_ms","end_frame_end_us"],
	["tail_ms","end_us"],
]

static func capture(submit: int, physics: int) -> Dictionary:
	if submit <= 0 or physics <= submit: return {}
	if not OS.get_cmdline_user_args().has(SWITCH): return {"status":"not_requested"}
	if not ClassDB.class_exists(&"NwnFramePacing") or not ClassDB.class_has_method(&"NwnFramePacing",&"snapshot"):
		return {"status":"unavailable"}
	return partition(ClassDB.class_call_static(&"NwnFramePacing",&"snapshot",4),submit,physics)

static func partition(snapshot: Dictionary, submit: int, physics: int) -> Dictionary:
	if not snapshot.get("enabled",false) or submit <= 0 or physics <= submit: return {}
	# A missing column would otherwise read row[-1] and invent a duration.
	var columns: Array = snapshot.get("columns",[])
	if not columns.has("sequence") or not columns.has("start_us"): return {"status":"incomplete"}
	for phase in PHASES + RENDER:
		if not columns.has(phase[1]): return {"status":"incomplete"}
	var parts := {}
	var id := -1
	for row: Array in snapshot.get("main",[]):
		if row.size()!=columns.size(): continue
		if int(row[columns.find("start_us")]) > submit or int(row[columns.find("end_us")]) > physics: continue
		if int(row[columns.find("draw_region_return_us")]) < submit: continue
		var cursor := submit
		for item in PHASES:
			var end: int = row[columns.find(item[1])]
			if end < cursor: return {"status":"incomplete"}
			parts[item[0]] = (end-cursor)/1000.0
			cursor = end
		parts.next_iteration_ms = (physics-cursor)/1000.0
		id = row[columns.find("sequence")]
		break
	if id < 0: return {"status":"unmatched"}
	# Only count the part of each completed render span inside this gap.
	# The lanes run concurrently, so never add this to the main breakdown.
	var overlap := {}
	for row: Array in snapshot.get("render",[]):
		if row.size()!=columns.size(): continue
		var cursor: int = row[columns.find("start_us")]
		if cursor >= physics or int(row[columns.find("end_us")]) <= submit: continue
		for item in RENDER:
			var end: int = row[columns.find(item[1])]
			if end < cursor: break
			var inside := mini(physics,end) - maxi(submit,cursor)
			if inside > 0:
				overlap[item[0]] = float(overlap.get(item[0],0.0)) + inside/1000.0
			cursor = end
	return {"status":"matched","sequence":id,"submit_to_physics_ms":(physics-submit)/1000.0,
		"main":parts,"completed_render_overlap":overlap,"same_thread":snapshot.get("same_thread")}
