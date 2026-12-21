extends RefCounted
## Functional receipt from actual loading presentations, with no area or hint text.
var samples := []
var failure := ""
var _active := {}
var _renderer

func bind(session) -> void:
	_renderer = session._alloy_renderer
	_renderer.loading_presented.connect(_observe)
	_renderer.loading_released.connect(_released)

func _observe(panel, owner: int, epoch: int, world: bool, ready: bool) -> void:
	if not failure.is_empty(): return
	if not panel.alloy or panel.veil != null or panel.image != null or panel.heading != null \
			or panel.back != null or panel._badge != null or not panel.art_key.is_empty() or panel.get_child_count() != 0:
		failure = "Godot controls or artwork still active on an Alloy load"
		return
	if not world and _renderer._presented_size != Vector2i.ZERO:
		failure = "Loading-only frame counted as a world"
		return
	if not _active.is_empty() and _active.owner == owner and _active.epoch == epoch \
			and _active.compact == panel.compact and _active.hit and (_active.ready or not ready) \
			and (_active.world or not world) and is_equal_approx(panel.native_percent, _active.input): return
	var state: Dictionary = _renderer.stats()
	var view: Variant = state.get("loading")
	if not view is Dictionary or state.loadingOwner != owner or state.loadingEpoch != epoch or not state.loadingShown \
			or not state.surfaceAligned or state.mainGate or (owner < 0) != state.inModule:
		failure = "Wrong catalog or load presentation owner"
		return
	if _active.is_empty():
		_active = {"epoch":epoch, "owner":owner, "scene":view.scene, "camera":view.camera, "panel":view.panel,
			"bar":view.bar, "model":view.model, "barModel":view.barModel, "world":false,"only":false,
			"ready":false, "hit":false, "retired":state.loadingRetired, "legacyIdle":true, "updates":0}
		samples.append(_active)
	if _active.owner != owner or _active.epoch != epoch or _active.panel != view.panel or view.bar != _active.bar:
		failure = "Unretired load panel changed identity"
		return
	if not world: _active.only = true
	if world: _active.world = true
	if not panel.compact and ready and view.artReady and str(view.art).to_lower() == panel.art_resource.to_lower():
		_active.ready = true
	_active.updates += 1
	_active.merge({"input":panel.native_percent,"percent":view.percent,"engineStatus":view.engineStatus,
		"clip":view.clip,"presents":view.presents,"issued":view.issued,"compact":panel.compact,
		"panelUp":view.panelUp,"barMatched":view.barMatched,"submissions":state.loadingOnly,
		"labels":view.labels.size(), "cancel":view.cancel.button},true)
	if not _active.hit and view.cancel.ready and view.cancel.w > 0 and view.cancel.h > 0 and view.cancel.vertices > 0:
		var x := roundi(view.cancel.x + view.cancel.w * 0.5)
		var y := roundi(view.cancel.y + view.cancel.h * 0.5)
		var hit: Variant = ClassDB.class_call_static(&"NwnAlloy",&"loading_pick",owner,epoch,x,y)
		if not hit is int or hit != 1:
			failure = "CX loading cancel button did not receive a native hit"
			return
		_active.hit = true

func _released(owner: int, epoch: int) -> void:
	if not failure.is_empty() or _active.is_empty(): return
	var state: Dictionary = _renderer.stats()
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy",&"loading_pick",owner,epoch,0,0)
	if not stale is String or "Stale" not in stale or state.loading != null or state.loadingShown \
			or state.loadingLastOwner != owner or state.loadingLastEpoch != epoch or state.loadingRetired != _active.retired + 1 \
			or _active.owner != owner or _active.epoch != epoch:
		failure = "CX loading controls remained live after release"
		return
	_active.released = true
	_active = {}
