extends RefCounted
## Exercise the actual lit model viewer in the disposable Druid draft.
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
var retired_view := -1
var _probe := {}
var _draft := {}
var _ticket := []
var _selection := {}
var _revision := -1
var _color := -1
var _root := -1
var _waits := 0

func _pending(detail: String) -> String:
	_waits += 1
	return "CX Appearance did not become ready at step %d (%s)" % [_probe.picks.size(), detail] if _waits > 240 else ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	if creator.rules.draft.classId != 3 or not front.flow.enabled.customize or front.flow.enabled.play \
			or front.main.view != receipt.finalView or creator.preview != null:
		return "Customize needs the accepted native companion draft"
	_draft = creator.rules.draft.duplicate(true)
	_probe = {"previous":receipt.finalView,"picks":[8],"revisions":[],"pieces":[],"issued":[]}
	receipt.appearance = _probe
	receipt.erase("finalView")
	if not session.probe_browser_click(front.main, "customizebutton", 8): return "Customize did not receive its native hit"
	_ticket = front.ticket.duplicate()
	return ""

func _click(session, dialog, tag: String, slot: int) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CG_APPEARANCE hit " + tag
	_probe.picks.append(slot)
	return ""

func poll(session, creator) -> String:
	var front = creator.source_frontend
	var tail = creator.tail
	if not is_instance_valid(tail) or not front.owns(_ticket) or front.child not in ["customizebutton","appearance"] \
			or not tail.current() or tail.ticket != _ticket or creator.rules.draft != _draft:
		return "Lost the Customize ticket or changed the draft before OK"
	var dialog = tail.appearance
	if not tail.failure.is_empty(): return tail.failure
	if creator.preview != null or dialog is Control or "preview_slot" in dialog or "buttons" in dialog \
			or "assets" in dialog or front.surface.visible or front.main.visible or front.alloy_dialog() != dialog \
			or tail.information != null or tail.status_label != null:
		return "Godot Appearance or a second preview is still active"
	if tail.stage == "preparing" or not dialog.is_visible_in_tree(): return _pending(tail.stage)
	if tail.stage != "appearance" or not dialog.available() or not dialog.modal_lease.admits() \
			or tail.prepared.context.has("paletteRows") or not dialog.state.source.appearanceValid:
		return "Missing CX appearance owner or duplicate palette preparation"
	var stats: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = stats.get("preBrowser")
	if not panel is Dictionary or panel.role != 33 or panel.view != dialog.view or dialog.view <= _probe.previous \
			or not panel.appearance is Dictionary or stats.preNotice != null or stats.mainGate or stats.inModule:
		return "Missing CX Appearance panel"
	if panel.issued <= 0 or panel.presents <= 0: return _pending("panel")
	var proof: Dictionary = panel.appearance
	var view: Variant = proof.preview
	if not view is Dictionary or view.revision != dialog.preview_revision or view.presents <= 0: return _pending("viewer")
	if not str(view.modelView).begins_with("sceneGUI_guiModelView") or view.scene == panel.scene \
			or view.scene <= 0 or view.camera <= 0 or view.camera == panel.camera or view.root <= 0 \
			or view.models.is_empty() or view.pieces.size() != view.models.size() or view.viewport.size() != 4 \
			or view.viewport[2] <= 0 or view.viewport[3] <= 0 or view.angle <= 0:
		return "No independent perspective model view"
	var current: Dictionary = dialog.state.snapshot()
	var step: int = _probe.picks.size()
	if step == 4: return _palette(session, dialog, proof)
	if proof.board != null or proof.swatches.size() != 4: return "Incorrect appearance swatch ownership"
	if view.issued <= 0: return _pending("draw")
	for swatch in proof.swatches:
		var n := int(swatch.slot) - 24
		if n < 0 or n >= 4 or swatch.part < 0 or swatch.recipe < 0: return "Invalid swatch model"
		# TexRegistry.Final means absent or failed, never a successful resident texture.
		if swatch.final or swatch.texture <= 0: return "Missing native color texture at slot %d" % swatch.slot
		if not swatch.resident: return _pending("swatch " + str(swatch))
		if swatch.row != int(current[["skin","hair","tattoo1","tattoo2"][n]]) + [0,256,1536,1536][n]:
			return "Swatch is not bound to the active palette row"
	if view.revision <= _revision or view.root == _root: return "Appearance retained the retired preview"
	_waits = 0
	_revision = int(view.revision)
	_root = int(view.root)
	_probe.revisions.append(_revision)
	_probe.pieces.append(view.pieces.size())
	_probe.issued.append(view.issued)
	match step:
		1:
			if not dialog.state.can_choose("head_right") or not dialog.state.can_choose("clothes_right"):
				return "Missing editable Druid appearance controls"
			_probe.merge({"view":dialog.view,"panel":panel.panel,"scene":panel.scene,"camera":panel.camera,
					"viewer":view.scene,"lens":view.camera,"model":view.modelView,"outfits":tail.prepared.context.clothing.size(),
					"angle":view.angle,"initial":current.head,"prior":current.clothingIndex})
			_selection = current
			return _click(session,dialog,"head_right",19)
		2:
			if current.head == _selection.head: return "Head arrow did not advance the native selection"
			_probe.head = current.head
			return _click(session,dialog,"clothes_right",23)
		3:
			if _probe.outfits > 1 and current.clothingIndex == _selection.clothingIndex: return "Outfit not changed"
			var item: Dictionary = tail.outfit(current)
			if item.is_empty() or tail.prepared.loads[item.resRef].document.type != "UTI ": return "Missing outfit item"
			_probe.clothing = current.clothingIndex
			_probe.skin = current.skin
			return _click(session,dialog,"skin",24)
		5:
			if current.skin != _color or current.skin == _probe.skin or current.head != _probe.head \
					or current.clothingIndex != _probe.clothing: return "Color did not commit to the current head and outfit"
			_probe.merge({"selected":current.skin,"skinned":view.skinned,"palettes":view.palettes,"legacyIdle":true})
			retired_view = dialog.view
			return _click(session,dialog,"cancelbutton",1)
	return "Unexpected appearance transition"

func _palette(session, dialog, proof: Dictionary) -> String:
	if not proof.board is Dictionary or proof.board.slot != 24: return "Skin board did not take input"
	var box: Rect2 = dialog.slot_bounds(28)
	if not box.has_area() or proof.board.button <= 0 or proof.board.recipe < 0: return "Missing native skin board"
	_color = 1 if _probe.skin != 1 else 2
	var at := box.position + box.size * Vector2((_color + 0.5) / 16.0, 0.5 / 11.0)
	if dialog.pick(at) != 28: return "Palette cell missed the native board"
	_probe.board = proof.board.button
	_probe.picks.append(28)
	Pointer._button(session.root, at, true)
	Pointer._button(session.root, at, false)
	return ""

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var tail = creator.tail
	var rejected: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", retired_view, 0, 0)
	if not rejected is String or "Stale" not in rejected or front.owns(_ticket) or not tail.ticket.is_empty() \
			or not tail.stage.is_empty() or not tail.prepared.is_empty() or tail.appearance.visible or tail.appearance.view > 0 \
			or tail.appearance.modal_lease.active or creator.rules.draft != _draft or front.main.view <= retired_view \
			or not front.flow.enabled.customize or front.flow.enabled.play or panel.appearance != null:
		return "Appearance Cancel left a preview owner or changed the draft"
	receipt.finalView = front.main.view
	_probe.merge({"returnedView":front.main.view,"cancelled":true,"stale":true,"unchanged":true})
	return ""
