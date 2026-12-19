extends "res://tools/alloy/footfall_check.gd"

# The installed Curst Swordsman's crun has no snd_footstep keys.
# Exercise the actual movement queue and let CX decide when a foot lands.
var _landings := 0

func _creature(id: int) -> Dictionary:
	var actor := super._creature(id)
	actor.appearance = {"appearance":16, "gender":0, "phenotype":0, "equipment":[]}
	actor.replicated.stats.racialType = 24
	actor.replicated.runRate = 3375
	return actor

func _walk(kind: int) -> bool:
	var before: Dictionary = _stats().weather
	var serial: int = _fx.world_audio.serial
	_world.combat.rigs.footfall.connect(func(id: int):
		if _check(id == WIZARD_ID, "unvoiced owner"): _landings += 1)
	_movement(1,WIZARD_ID,{"position":[AT.x,AT.y,AT.z], "orientation":[0,1,0],
		"animation":4, "runRate":3375, "path":[[9,1],[9,9]], "actionFlag":0,
		"field8F4":true, "field8EC":1.0})
	for tick in 132:
		_step_motion(1.0/60.0)
		if not _sync_step(1.0/60.0,true): return false
	var wx: Dictionary = _stats().weather
	var sounds: int = _fx.world_audio.serial - serial
	var motion: Dictionary = _world.motion.objects[WIZARD_ID]
	print("CX unvoiced gait ",_actor.model_names," contacts ",_landings," sounds ",sounds,
		" motion ",motion.render," ",wx)
	return _check(motion.render.y > 7 and motion.active and motion.animation == 4
			and _actor.model_names[0] == "c_curst" and _raw.has([0,"startcrun"])
			and not _cues.has("snd_footstep") and _landings >= 2
			and wx.contacts - before.contacts == _landings and wx.unvoiced == _landings
			and wx.stepBody == WIZARD_ID and sounds == _landings, "unvoiced contacts")

func _withdraw() -> bool:
	var before: Dictionary = _stats().weather
	if not _check(_actor.set_renderer_disclosure_opacity(0.0),"withdraw unvoiced actor"): return false
	if not _sync_step(0.0,false): return false
	for i in 20:
		_step_motion(1.0/60.0)
		if not _sync_step(1.0/60.0,false): return false
	var wx: Dictionary = _stats().weather
	return _check(wx.contacts == before.contacts and wx.unvoiced == before.unvoiced
			and _stats().actorEventOwners == 0, "unvoiced events after withdrawal")

func _arrivals() -> int:
	return 1
