extends RefCounted
## Local Wizard only. Never confirm the command page or activate a shortcut.
const Visit = preload("res://tools/alloy/party_member_check.gd")

const Keys = preload("res://tools/alloy/chat_check.gd")
const Pointer = preload("res://tools/alloy/map_note_check.gd")

var pilot
var room
var receipt: Dictionary
var desktop
var dialogs
var popup
var root: Window
var original: Array
var evidence: Dictionary
var sends := []
var click: Callable
var choose: Callable

static func run(check, world, visit: Dictionary, button: Callable, menu_click: Callable) -> String:
	if OS.get_environment("NWNANALOG_ALLOY_SELF_CHECK") != "1" or not Visit._scope(check, check.session, world, visit):
		return "Macro check requires the isolated DensePerf Wizard"
	var trial := new()
	trial.pilot = check
	trial.room = world
	trial.receipt = visit
	trial.root = check.session.root
	trial.desktop = check.session.gameplay_ui.desktop
	trial.dialogs = trial.desktop.shortcut_dialogs
	trial.popup = trial.dialogs.edit
	trial.click = button
	trial.choose = menu_click
	trial.original = trial.desktop.quick_bindings.duplicate(true)
	if trial.original.size() != 36 or not trial._idle(): return "Unexpected initial macro state"
	for index in range(12, 24):
		if trial.original[index].type == 0:
			trial.evidence = {"index":index, "stale":[]}
			break
	if trial.evidence.is_empty(): return "No empty Wizard Shift shortcut"
	visit.macroCheck = trial.evidence
	trial.desktop.request.connect(trial._observe)
	var issue := await trial._exercise()
	if is_instance_valid(trial.desktop): trial.desktop.request.disconnect(trial._observe)
	trial.evidence.sends = trial.sends.size()
	if not trial.sends.is_empty(): return "Macro edit caused a game command " + str(trial.sends)
	if not issue.is_empty(): return issue
	if not trial._current() or not trial._idle(): return "Macro left focus or changed the quickbar"
	trial.evidence.restored = true
	return ""

func _observe(message: Dictionary) -> void:
	if message.kind in ["chat", "native-quickbar-activate", "native-quickbar-assign", "native-quickchat",
			"native-activity", "native-cast", "native-spell-like", "native-mode", "lobby-export"]:
		sends.append(message.kind)

func _current() -> bool:
	return pilot._same_visit(room, receipt) and not pilot.session.closing and is_instance_valid(desktop) \
			and not desktop.closed and desktop == pilot.session.gameplay_ui.desktop and desktop.actor_id == room.controlled_id \
			and desktop.generation == receipt.epoch and desktop.quick_bindings == original \
			and sends.is_empty() and is_instance_valid(dialogs) and is_instance_valid(popup) and dialogs.edit == popup \
			and dialogs.information == null and not desktop.owner_ui.chat.keyboard

func _idle() -> bool:
	var focus := root.gui_get_focus_owner()
	return is_instance_valid(popup) and popup.view < 0 and not popup.visible and not popup.wanted \
			and not popup.modal_lease.active and popup.edit == null and popup.buttons.is_empty() and dialogs.stage.is_empty() \
			and dialogs.scope.is_empty() and dialogs.macro.is_empty() and not desktop.radial_active() \
			and not (is_instance_valid(focus) and focus.get_meta(&"alloy_edit", false)) \
			and pilot.session._alloy_renderer.stats().get("editPopup") == null

func _menu() -> String:
	var index: int = evidence.index
	var bar = desktop.quickbar
	# The quickbar check itself preloads the HUD test.
	var bar_check = load("res://tools/alloy/quickbar_check.gd")
	if not _current() or not _idle() or bar.rows.size() != 36 or not bar.rows[index].empty: return "Macro destination is not empty"
	bar_check._modifier(bar, KEY_SHIFT, true)
	var request := 0
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current(): break
		var button: Button = bar.buttons.get(index)
		if not is_instance_valid(button) or not button.is_visible_in_tree() or not bar.shortcut_input_admitted: continue
		if not button.call(&"_has_point", button.size * 0.5): continue
		var point := button.get_global_transform_with_canvas() * (button.size * 0.5)
		Pointer._move(root, point)
		click.call(root, point, true, MOUSE_BUTTON_RIGHT)
		click.call(root, point, false, MOUSE_BUTTON_RIGHT)
		request = desktop.radial_request_id()
		break
	if is_instance_valid(bar): bar_check._modifier(bar, KEY_SHIFT, false)
	if not _current() or request <= 0: return "No active empty CX shortcut hit"
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current() or not desktop.is_current() or request != desktop.radial_request_id() \
				or desktop.shortcut_context.get("index") != index or not desktop.shortcut_scope_valid(desktop.shortcut_context):
			return "Lost the empty shortcut context"
		var menu: Variant = pilot.session._alloy_renderer.stats().inventory.menu
		if not menu is Dictionary or menu.vertices <= 0: continue
		if not menu.testProfile or menu.kind != "Quickbar" or menu.depth != 1 or menu.target != 0 or menu.item != 0:
			return "Unexpected menu for the empty slot"
		evidence.menu = menu
		return choose.call(root, desktop.owner_ui, menu, 0, 1159, false)
	return "No native Quickbar macro menu"

func _focused(stage: String) -> bool:
	return _current() and dialogs.stage == stage and dialogs.scope.get("index") == evidence.index \
			and desktop.shortcut_scope_valid(dialogs.scope) and popup.allows_pointer_capture() \
			and is_instance_valid(popup.edit) and popup.edit.has_focus() and popup.edit.get_meta(&"alloy_edit", false)

func _controls(native: Dictionary, stage: String) -> bool:
	if native.model != "pnl_util_ok" or native.boxModel != "ctl_cg_edit_fam" or native.scene == 0 \
			or native.camera == 0 or native.panel == 0 or native.recipe < 0 or native.box == 0 or native.edit == 0 \
			or (native.issued != null and native.issued <= 0) or popup.buttons.size() != 2: return false
	for kind in ["LineEdit", "TextEdit", "Label", "RichTextLabel", "TextureRect"]:
		if not popup.find_children("*", kind, true, false).is_empty(): return false
	var buttons := [0,1]
	for b in native.buttons:
		if not buttons.has(int(b.slot)) or not popup.buttons.has(int(b.slot)) or b.parent != native.panel \
				or b.button == 0 or b.model != "ctl_btn_pre_176" or b.clip.is_empty() or b.recipe < 0: return false
		buttons.erase(int(b.slot))
	var labels := [0,1,2]
	var title: String = desktop.owner_ui.text.raw({"strRef":6679 if stage == "new-label" else 6628})
	for nameplate in native.labels:
		if not labels.has(int(nameplate.slot)) or nameplate.caption.is_empty() or nameplate.vertices <= 0 \
				or nameplate.text == 0 or (nameplate.slot == 2 and nameplate.caption != title): return false
		labels.erase(int(nameplate.slot))
	return buttons.is_empty() and labels.is_empty()

func _sample(key: String, stage: String, content: String, anchor := -1) -> String:
	for frame in 120:
		await RenderingServer.frame_post_draw
		if not _current(): return "Lost macro editor on " + key
		var state: Dictionary = pilot.session._alloy_renderer.stats()
		if state.generation != receipt.epoch or state.faults != 0: return "Macro renderer failure"
		var native: Variant = state.get("editPopup")
		if not native is Dictionary or not state.surfaceAligned or native.presents < 2 \
				or native.view != popup.view or native.serial != popup.serial or not native.focused: continue
		if not _focused(stage) or desktop.radial_active() or state.inventory.menu != null \
				or native.owner != room.controlled_id or native.slot != evidence.index or not _controls(native, stage):
			return "Wrong owner, controls or focus on macro " + key
		if native.content != content or native.caret != content.length() or native.anchor != anchor \
				or (not content.is_empty() and native.vertices <= 0) or popup._text(false) != [content]:
			return "Wrong CX macro text or selection on " + key
		evidence[key] = native
		return ""
	return "Missing focused CX macro presentation on " + key

func _type(stage: String, text: String) -> bool:
	for letter in text:
		if not _focused(stage): return false
		Keys._key(root, letter.to_upper().unicode_at(0) as Key, letter.unicode_at(0))
	return _focused(stage)

func _reject(view: int, pixel: Vector2i) -> bool:
	if pixel.x < 0 or not _current(): return false
	var error: Variant = ClassDB.class_call_static(&"NwnAlloy", &"edit_popup_pick", receipt.epoch, view, pixel.x, pixel.y)
	if not error is String or error.is_empty(): return false
	evidence.stale.append(view)
	return true

func _hit(slot: int) -> Vector2:
	var bounds: Variant = popup._bounds(slot)
	if not bounds is Rect2 or not bounds.has_area(): return Vector2.INF
	var point: Vector2 = popup.get_global_transform_with_canvas() * bounds.get_center()
	Pointer._move(root, point)
	if popup.pick(point) != slot or root.gui_get_hovered_control() != popup.buttons[slot]: return Vector2.INF
	return point

func _retired(view: int, pixel: Vector2i) -> String:
	for frame in 90:
		await RenderingServer.frame_post_draw
		if not _current(): return "Lost macro owner during cancellation"
		if not _idle(): continue
		if not _reject(view, pixel): return "Cancelled macro still accepted a native hit"
		return ""
	return "Macro popup retained focus, data or controls after cancellation"

func _exercise() -> String:
	var issue := await _menu()
	if not issue.is_empty(): return issue
	issue = await _sample("label", "new-label", "")
	if not issue.is_empty(): return issue
	var label := "macro"
	var long_label := "mw".repeat(44)
	if not _type("new-label", long_label): return "Macro label lost focus during entry"
	issue = await _sample("longLabel", "new-label", long_label)
	if not issue.is_empty(): return issue
	if evidence.longLabel.lines < 2: return "The long macro label did not exercise a wrapped CX edit"
	Keys._key(root, KEY_A, 0, true)
	issue = await _sample("selected", "new-label", long_label, 0)
	if not issue.is_empty(): return issue
	if popup._text(true) != [long_label] or not _type("new-label", label): return "Cannot replace macro label selection"
	issue = await _sample("replacement", "new-label", label)
	if not issue.is_empty(): return issue
	for state in [evidence.longLabel, evidence.selected, evidence.replacement]:
		if state.view != evidence.label.view or state.edit != evidence.label.edit or state.serial != evidence.label.serial:
			return "CX replaced the macro editor in the middle of input"
	var ok := _hit(0)
	if not ok.is_finite() or not _focused("new-label"): return "Missing macro label OK hit"
	var pixel: Vector2i = pilot.session._alloy_renderer._hud_pixel(ok)
	# Only submit the label. Never press OK on the command page.
	Keys._key(root, KEY_ENTER)
	issue = await _sample("command", "line", "")
	if not issue.is_empty(): return issue
	if evidence.command.view <= evidence.label.view or evidence.command.serial <= evidence.label.serial \
			or not _reject(evidence.label.view, pixel) or dialogs.macro.get("commandLabel") != label:
		return "Label did not advance into a new CX Input Command view"
	if not _type("line", "draftx"): return "Command entry lost focus"
	Pointer._key(root, KEY_LEFT, 0, true)
	if not _focused("line") or popup._text(true) != ["x"] or not _type("line", "z"): return "Cannot replace command selection"
	Keys._key(root, KEY_BACKSPACE)
	issue = await _sample("edited", "line", "draft")
	if not issue.is_empty(): return issue
	if evidence.edited.edit != evidence.command.edit or evidence.edited.view != evidence.command.view \
			or evidence.edited.serial != evidence.command.serial: return "Command editor changed during typing"
	Keys._key(root, KEY_ESCAPE)
	issue = await _retired(evidence.command.view, pixel)
	if not issue.is_empty(): return issue
	issue = await _menu()
	if not issue.is_empty(): return issue
	issue = await _sample("cancel", "new-label", "")
	if not issue.is_empty(): return issue
	if evidence.cancel.view <= evidence.command.view or evidence.cancel.serial <= evidence.command.serial \
			or dialogs.macro.get("commandLabel") != "" or dialogs.macro.get("commandLine") != "":
		return "Cancelled command leaked into a subsequent macro"
	var cancel := _hit(1)
	if not cancel.is_finite(): return "Missing CX Cancel hit"
	pixel = pilot.session._alloy_renderer._hud_pixel(cancel)
	click.call(root, cancel, true, MOUSE_BUTTON_LEFT)
	click.call(root, cancel, false, MOUSE_BUTTON_LEFT)
	issue = await _retired(evidence.cancel.view, pixel)
	if not issue.is_empty(): return issue
	evidence.closed = true
	return ""
