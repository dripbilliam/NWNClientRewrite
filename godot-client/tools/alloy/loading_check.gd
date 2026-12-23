extends RefCounted
## Functional receipt from actual loading presentations, with no area or hint text.
var samples := []
var failure := ""
var _active := {}
var _renderer
var _handoff := {}

func bind(session) -> void:
	_renderer = session._alloy_renderer
	_renderer.loading_opened.connect(_opened)
	_renderer.loading_presented.connect(_observe)
	_renderer.loading_released.connect(_released)
	_renderer.pregame_retired.connect(_retired)

func _opened(panel, owner: int, epoch: int) -> void:
	if not failure.is_empty(): return
	if not panel.alloy or panel.veil != null or panel.image != null or panel.heading != null \
			or panel.back != null or panel._badge != null or not panel.art_key.is_empty() or panel.get_child_count() != 0:
		failure = "Godot controls or artwork still active on an Alloy load"
		return
	var state: Dictionary = _renderer.stats()
	var view: Variant = state.get("loading")
	if not _handoff.is_empty():
		if owner < 0 and _renderer._root.size == _handoff.size and not _renderer.get_tree().get("closing"):
			if not _retained(state):
				failure = "The loading image was hidden before area admission"
				return
			_handoff.sample.admitted = true
		else:
			_handoff = {}
	if not _active.is_empty() or not view is Dictionary or state.loadingOwner != owner or state.loadingEpoch != epoch \
			or not state.loadingPanelUp or not view.panelUp or not view.barMatched or state.loadingShown \
			or view.presents != 0 or view.issued != 0 or state.loadingRetired != samples.size():
		failure = "Invalid CX loading bar admission"
		return
	_active = {"epoch":epoch, "owner":owner, "scene":view.scene, "camera":view.camera, "panel":view.panel,
		"bar":view.bar, "model":view.model, "barModel":view.barModel, "world":false,"only":false,
		"ready":false, "hit":false, "retired":state.loadingRetired, "legacyIdle":true, "updates":0,
		"opened":true, "panelUp":view.panelUp, "barMatched":view.barMatched, "compact":panel.compact,
		"labels":view.labels.size(), "cancel":view.cancel.button, "presents":view.presents, "issued":view.issued}
	samples.append(_active)

func _observe(panel, owner: int, epoch: int, world: bool, ready: bool) -> void:
	if not failure.is_empty(): return
	if not panel.alloy or panel.veil != null or panel.image != null or panel.heading != null \
			or panel.back != null or panel._badge != null or not panel.art_key.is_empty() or panel.get_child_count() != 0:
		failure = "Godot controls or artwork still active on an Alloy load"
		return
	if panel.has_opaque_loading_cover(epoch) != (ready and not panel.compact and panel.error.is_empty()):
		failure = "Loading artwork coverage reported before CX residency or lost after admission"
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
	if not _handoff.is_empty():
		if _renderer._root.size == _handoff.size:
			if state.surfaceHides != _handoff.hides or not _renderer._root.transparent_bg:
				failure = "CX surface withdrawn before the first replacement presentation"
				return
			_handoff.sample.replaced = true
		_handoff = {}
	if not state.loadingPanelUp or not view.panelUp or not view.barMatched:
		failure = "CX does not recognize its active load bar"
		return
	if _active.is_empty():
		failure = "Presentation without an active load"
		return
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
		"labels":view.labels.size(), "cancel":view.cancel.button, "detailLines":view.labels[2].lines,
		"detailVisible":view.labels[2].visibleLines, "detailVertices":view.labels[2].vertices,
		"sample":view.sample,"length":view.length},true)
	if not _active.hit and view.cancel.ready and view.cancel.w > 0 and view.cancel.h > 0 and view.cancel.vertices > 0:
		var x := roundi(view.cancel.x + view.cancel.w * 0.5)
		var y := roundi(view.cancel.y + view.cancel.h * 0.5)
		var hit: Variant = ClassDB.class_call_static(&"NwnAlloy",&"loading_pick",owner,epoch,x,y)
		if not hit is int or hit != 1:
			failure = "CX loading cancel button did not receive a native hit"
			return
		_active.hit = true
	if not _active.get("releaseOutside",false) and _active.hit and panel.modal_lease.admits():
		var centre := Vector2(view.cancel.x + view.cancel.w * 0.5, _renderer._root.size.y - view.cancel.y - view.cancel.h * 0.5)
		const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
		var at: Vector2 = _renderer._root.get_final_transform().affine_inverse() * centre
		Pointer._button(_renderer._root, at, true)
		if not _renderer._loading_pressed:
			failure = "Admitted CX loading button missed the window press"
			return
		Pointer._button(_renderer._root, Vector2.ZERO, false)
		if _renderer._loading_pressed or _renderer._loading_hover or not panel.blocks_input():
			failure = "Outside release did not disarm the CX loading button"
			return
		_active.releaseOutside = true

func _released(owner: int, epoch: int) -> void:
	if not failure.is_empty() or _active.is_empty(): return
	var state: Dictionary = _renderer.stats()
	var stale: Variant = ClassDB.class_call_static(&"NwnAlloy",&"loading_pick",owner,epoch,0,0)
	if not stale is String or "Stale" not in stale or state.loading != null or state.loadingShown or state.loadingPanelUp \
			or state.loadingLastOwner != owner or state.loadingLastEpoch != epoch or state.loadingRetired != _active.retired + 1 \
			or _active.owner != owner or _active.epoch != epoch:
		failure = "CX loading controls remained live after release"
		return
	if _renderer._loading_owner or _renderer._loading_pressed or _renderer._loading_hover \
			or _renderer._loading_size != Vector2i.ZERO or _renderer._loading_panel != null:
		failure = "Loading input survived the old ticket"
		return
	if owner < 0 and _active.world and _renderer.loading_covers_world:
		var session = _renderer.get_tree()
		if _renderer.local_input_ready() or _renderer.window_accepts_input() or not session.loading_blocks_gameplay():
			failure = "Loading retirement admitted controls before reveal"
			return
		_active.coverBlocked = true
	if owner > 0 and _active.only and state.surfaceAligned and _renderer._root.transparent_bg \
			and not _renderer.get_tree().get("closing") and _renderer._panel_image_size == _renderer._root.size:
		_handoff = {"sample":_active, "size":_renderer._root.size, "hides":state.surfaceHides}
	_active.barCleared = true
	_active.released = true
	_active = {}

func _retained(state: Dictionary) -> bool:
	return state.surfaceAligned and state.surfaceVisible and state.surfaceHides == _handoff.hides \
			and _renderer._root.transparent_bg and _renderer._panel_image_size == _handoff.size \
			and _renderer._presented_size == Vector2i.ZERO and _renderer._main_size == Vector2i.ZERO \
			and _renderer._loading_size == Vector2i.ZERO and not _renderer.local_input_ready()

func _retired(view: int) -> void:
	if not failure.is_empty() or _handoff.is_empty(): return
	if view != _handoff.sample.owner:
		_handoff = {}
		return
	var state: Dictionary = _renderer.stats()
	if state.catalog != null or state.loading != null or _renderer._main_view >= 0 or not _retained(state):
		failure = "Releasing the pre-area catalog lost the image or retained controls"
		return
	_handoff.sample.retained = true
