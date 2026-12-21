extends RefCounted
## Reuse the installed package just verified by the automatic path. Its
## allocation is the witness for Recommend on a fresh manual Skills sheet.
const Encoding = preload("res://systems/native_data/native_text_encoding.gd")
const Pointer = preload("res://tools/alloy/hud_tooltip_check.gd")
const SkillRules = preload("res://systems/native_data/creation_skill_rules.gd")
enum Step { PACKAGE, CHOSEN, CONFIGURE, SELECTED, SPENT, REFUNDED, RECOMMENDED, CANCELLED, ACCEPTED }
var _step := Step.PACKAGE
var _data := {}
var _ticket := []
var _automatic := {}
var _reset := {}
var _balance := 0
var _index := -1
var _last_view := -1
var _package_request := -1
var _skills_request := -1
var _continue_to_feats := false
var retired_view := -1

func _stale(view: int) -> bool:
	var hit: Variant = ClassDB.class_call_static(&"NwnAlloy", &"pre_browser_pick", view, 0, 0)
	return hit is String and "Stale" in hit

func _click(session, dialog, tag: String, slot: int, next: Step) -> String:
	if not session.probe_browser_click(dialog, tag, slot): return "Missing CX Configure or Skills hit %d" % slot
	_step = next
	_data.picks.append(slot)
	return ""

func begin(session, creator, receipt: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.skills
	var before: Dictionary = receipt.packages
	_last_view = receipt.packagesView
	if front.main.view != _last_view or not before.accepted or not front.flow.completed.packages \
			or not front.flow.enabled.packages or not front.flow.enabled.customize:
		return "Configure requires the accepted automatic package"
	if dialog is Control or "frame" in dialog or "assets" in dialog or "list" in dialog or "row_buttons" in dialog \
			or "icons" in dialog or "ranks" in dialog or "data_art" in dialog or front.skills_art != null or dialog.visible:
		return "Unexpected Godot Skills owner"
	_automatic = creator.rules.draft.skills.duplicate()
	_balance = creator.rules.skill_balance()
	_index = before.index
	_package_request = creator.package_request
	_skills_request = creator.skills_request
	_continue_to_feats = receipt.has("subraceOK")
	_data = {"picks":[], "classId":before.classId, "packageId":before.id}
	receipt.skills = _data
	var issue := _click(session, front.main, "packagesbutton", 5, Step.PACKAGE)
	if not issue.is_empty(): return issue
	_ticket = front.ticket.duplicate()
	_reset = creator.rules.draft.duplicate(true)
	if front.child != "packagesbutton" or not front.owns(_ticket) or not front.packages.visible or front.main.visible \
			or _automatic.is_empty() or not _reset.skills.is_empty() or not _reset.feats.is_empty() \
			or _reset.has("sourceAutomaticFeats") or _reset.has("sourceAutomaticSpells") or not _reset.packageEquipment.is_empty():
		return "Reopening Packages did not retire the automatic allocation"
	return ""

func preparing(creator) -> bool:
	var front = creator.source_frontend
	if not is_instance_valid(front) or not front.owns(_ticket) or creator.rules.draft.packageId != _data.packageId \
			or creator.package_request != _package_request + 1: return false
	if creator.phase == "package-preparing":
		return _step == Step.CONFIGURE and front.child == "packagesbutton" and front.packages_applying \
				and front.packages.busy and front.packages.view == _data.packageView
	return creator.phase == "skills-preparing" and _step == Step.RECOMMENDED and front.child == "package-configuration" \
			and front.skills_applying and front.skills.busy and front.skills.view == _data.view \
			and creator.skills_request == _skills_request + 1

func _configure(session, creator) -> String:
	var front = creator.source_frontend
	var dialog = front.packages
	if front.child != "packagesbutton" or not front.owns(_ticket) or dialog.scope != _ticket \
			or not dialog.visible or front.skills.visible: return "Lost exclusive Configure ticket"
	if _step == Step.CONFIGURE:
		return "" if preparing(creator) else "Configure refused the previously accepted package"
	if not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 23 or panel.view != dialog.view or panel.view <= _last_view \
			or not panel.packageChoice is Dictionary or panel.pending or (int(panel.enabled) & 8) == 0 \
			or state.preBrowserRetired != _last_view or not _stale(_last_view) or creator.rules.draft != _reset \
			or dialog.state.entries[_index].id != _data.packageId:
		return "Configure did not bind the installed package in a fresh CX panel"
	if panel.issued <= 0 or panel.presents <= 0 or not panel.controls[3].drawn: return ""
	if _step == Step.PACKAGE:
		_data.packageView = dialog.view
		return _click(session, dialog, "package:" + str(_index), 1000 + _index, Step.CHOSEN)
	if _step != Step.CHOSEN or _data.packageView != dialog.view or dialog.state.selected_package() != _data.packageId \
			or panel.packageChoice.selected != _index or panel.packageChoice.rows[_index].clip != "checkedup":
		return "Configure lost the selected package"
	var issue := _click(session, dialog, "configurepckg", 3, Step.CONFIGURE)
	if not issue.is_empty(): return issue
	if creator.package_request != _package_request + 1 or creator.rules.draft.packageId != _data.packageId:
		return "Configure did not request its exact package once"
	return ""

func _transfer(creator) -> String:
	var front = creator.source_frontend
	var dialog = front.skills
	var current: Dictionary = creator.skill_source_model(creator.summary_identity())
	if _step != Step.CONFIGURE or front.ticket == _ticket or front.owns(_ticket) or front.packages.visible \
			or front.packages.modal_lease.active or not front.owns(front.ticket) or not dialog.visible \
			or not current.ready or dialog.model != current or not creator.rules.draft.skills.is_empty() \
			or current.classId != _data.classId or current.packageId != _data.packageId \
			or current.points <= 0 or current.points != creator.rules.source_skill_budget() or dialog.selected != -1:
		return "Configure opened Skills with stale choices, owner, package or point budget"
	_ticket = front.ticket.duplicate()
	_data.points = current.points
	return ""

func _arrow(session, creator, dialog, up: bool) -> String:
	var slot: int = (3000 if up else 2000) + _data.index
	var box: Rect2 = dialog.bounds(("up:" if up else "down:") + str(_data.id))
	if not box.has_area() or dialog.pick(box.get_center()) != slot: return "Missing native Skills arrow"
	Pointer._button(session.root, box.get_center(), true)
	var applied: bool = dialog.repeat_slot == slot and dialog.repeat_clock.active \
			and creator.rules.draft.skills.get(_data.id, 0) == (1 if up else 0) \
			and creator.rules.skill_balance() == _data.points - (_data.cost if up else 0)
	Pointer._button(session.root, box.get_center(), false)
	if not applied or dialog.repeat_slot != -1 or dialog.repeat_clock.active or dialog._held != -1 or dialog._pressed != -1:
		return "Skills arrow missed its press, charged the wrong cost or retained capture"
	_step = Step.SPENT if up else Step.REFUNDED
	_data.picks.append(slot)
	return ""

func _verify_rows(creator, dialog, native: Dictionary) -> String:
	var model: Dictionary = dialog.model
	if native.model.to_lower() != "ctl_cg_lstbxsk" or native.count != model.entries.size() \
			or native.rows.size() != native.count or native.scene <= 0 or native.camera <= 0 or native.list <= 0 \
			or native.step <= 0 or native.viewport <= 0 or not native.rail is Dictionary or native.rail.bar <= 0:
		return "Missing CX Skills list, rows or scrolling"
	for i in model.entries.size():
		var entry: Dictionary = model.entries[i]
		var detail: Dictionary = model.details[entry.id]
		var row: Dictionary = native.rows[i]
		var rule := SkillRules.rule(creator.rules.tables, _data.classId, entry.id)
		if entry.enabled != rule.allowed or entry.classSkill != rule.classSkill or detail.cost != rule.cost \
				or row.enabled != entry.enabled or row.index != i or row.button <= 0 or row.nameText <= 0 \
				or row.parent != (native.list if i == 0 else native.rows[i - 1].button) or row.model.to_lower() != "ctl_cg_btn_skill" \
				or row.up <= 0 or row.down <= 0 or row.rankBox <= 0 or row.rankText <= 0 or row.upParent != row.button \
				or row.downParent != row.button or row.rankParent != row.button or row.rank != str(int(detail.rank)) \
				or detail.rank != creator.rules.draft.skills.get(entry.id, 0) or row.icon.to_lower() != entry.icon:
			return "Skills row differs from its owner, active rule or actual rank"
		if entry.icon.is_empty():
			if row.image != 0 or row.imageParent != 0 or row.recipe != -1: return "Unexpected Skills image"
		elif row.image <= 0 or row.imageParent != row.button or str(row.imageModel).to_lower() != "gui_icon_1x1s":
			return "Missing authored Skills image"
	return ""

func _help(dialog, native: Dictionary, controls: Dictionary) -> String:
	var refs: Array = [58250, 58251]
	var prefix := ""
	if _step != Step.CONFIGURE:
		var entry: Dictionary = dialog.model.entries[_data.index]
		var value: Dictionary = dialog.model.details[_data.id]
		refs = [entry.title, entry.description]
		for part in [[6597, value.rank], [6596, value.modifier], [6598, value.value]]:
			prefix += dialog.data_text.raw({"strRef":part[0]}) + ": " + str(int(part[1])) + "\n"
	var help: Dictionary = native.help
	var encoded := Encoding.encode(prefix + dialog.data_text.raw({"strRef":refs[1]}), 0, true, true)
	if not encoded.ready or encoded.bytes.is_empty() or help.inputBytes != encoded.bytes.size() \
			or dialog.help_refs != refs or dialog.help_prefix != prefix or help.scene <= 0 or help.camera <= 0 \
			or help.list <= 0 or help.text <= 0 or help.list != controls[6].button or help.text != controls[6].text \
			or controls[5].parent != help.list or not help.rail is Dictionary or help.rail.bar <= 0:
		return "Skills help did not match the current ranks, modifiers and installed description"
	return ""

func _select(session, dialog, native: Dictionary) -> String:
	for index in dialog.model.entries.size():
		var entry: Dictionary = dialog.model.entries[index]
		var detail: Dictionary = dialog.model.details[entry.id]
		if not entry.enabled or entry.icon.is_empty() or detail.maximum < 1 or detail.cost > _data.points: continue
		var row: Rect2 = dialog.bounds("row:" + str(index))
		if row.size.y < native.step * 0.8 or dialog.pick(row.get_center()) != 1000 + index: continue
		var up: Rect2 = dialog.bounds("up:" + str(entry.id))
		var down: Rect2 = dialog.bounds("down:" + str(entry.id))
		if not up.has_area() or not down.has_area() or dialog.pick(up.get_center()) != 3000 + index \
				or dialog.pick(down.get_center()) != 2000 + index: continue
		_data.merge({"index":index, "id":entry.id, "cost":detail.cost, "generalBytes":native.help.inputBytes,
				"generalVertices":native.help.vertices})
		return _click(session, dialog, "row:" + str(index), 1000 + index, Step.SELECTED)
	return "No visible eligible Skills row with a CX icon and hit-tested arrows"

func _advance(session, creator, dialog, panel: Dictionary, controls: Dictionary) -> String:
	var native: Dictionary = panel.skills
	if native.points != str(dialog.model.points) or dialog.model.points != creator.rules.skill_balance() \
			or native.cost != dialog.cost or native.list != controls[7].button:
		return "Wrong Skills points, cost or list owner"
	var issue := _verify_rows(creator, dialog, native)
	if not issue.is_empty(): return issue
	if not native.clipped: return ""
	if _step == Step.RECOMMENDED:
		if creator.rules.draft.skills != _automatic or dialog.model.points != _balance or creator.skills_request != _skills_request + 1:
			return "Recommend did not reproduce this package's actual automatic ranks and budget"
		_data.merge({"recommended":_automatic.size(), "spent":_data.points - _balance, "requests":1})
		retired_view = dialog.view
		if _continue_to_feats:
			var slots: Dictionary = creator.rules.feat_slots()
			if int(slots.normal) + int(slots.bonus) <= 0: return "The admitted draft has no Feats step"
			return _click(session, dialog, "okbutton", 0, Step.ACCEPTED)
		return _click(session, dialog, "cancelbutton", 1, Step.CANCELLED)
	issue = _help(dialog, native, controls)
	if not issue.is_empty(): return issue
	var help: Dictionary = native.help
	if not help.clipped or help.vertices <= 0 or not controls[5].drawn: return ""
	if _step == Step.CONFIGURE:
		if native.selected != -1 or native.cost != "" or dialog.model.points != _data.points:
			return "Skills had a prior rank selection or expenditure"
		return _select(session, dialog, native)
	var row: Dictionary = native.rows[_data.index]
	if dialog.selected != _data.index or native.selected != _data.index or row.clip != "checkedup" \
			or native.cost != str(_data.cost) or row.rank != ("1" if _step == Step.SPENT else "0"):
		return "Skills did not select, charge or refund the chosen row"
	if row.nameVertices <= 0 or row.rankVertices <= 0 or row.recipe < 0 or not controls[10].drawn: return ""
	if _step == Step.SELECTED:
		_data.merge({"role":panel.role, "model":panel.model.to_lower(), "view":dialog.view, "scene":panel.scene,
				"camera":panel.camera, "panel":panel.panel, "issued":panel.issued, "presents":panel.presents,
				"enabled":panel.enabled, "count":native.count, "list":native.list, "listScene":native.scene,
				"listCamera":native.camera, "button":row.button, "hasIcon":true, "image":row.image, "recipe":row.recipe,
				"nameText":row.nameText, "nameVertices":row.nameVertices, "rankBox":row.rankBox, "rankText":row.rankText,
				"rankVertices":row.rankVertices, "up":row.up, "down":row.down,
				"pointsText":controls[9].text, "costText":controls[10].text})
		return _arrow(session, creator, dialog, true)
	if row.button != _data.button or row.up != _data.up or row.down != _data.down or row.rankBox != _data.rankBox \
			or row.rankText != _data.rankText or row.image != _data.image:
		return "Skill edit retired its own CX row"
	if _step == Step.SPENT:
		_data.merge({"rank":int(row.rank), "remaining":dialog.model.points,
				"helpTitle":dialog.help_refs[0], "helpDescription":dialog.help_refs[1],
				"helpList":help.list, "helpScene":help.scene, "helpCamera":help.camera,
				"text":help.text, "inputBytes":help.inputBytes, "vertices":help.vertices})
		return _arrow(session, creator, dialog, false)
	if _step != Step.REFUNDED or dialog.model.points != _data.points: return "Skill refund did not restore the draft budget"
	_data.refunded = dialog.model.points
	return _click(session, dialog, "recommendbutton", 2, Step.RECOMMENDED)

func poll(session, creator) -> String:
	var front = creator.source_frontend
	if front.child == "packagesbutton": return _configure(session, creator)
	if front.child != "package-configuration": return "Unexpected Configure continuation"
	var dialog = front.skills
	if not _data.has("points"):
		var issue := _transfer(creator)
		if not issue.is_empty(): return issue
	if not front.owns(_ticket) or dialog.scope != _ticket or not dialog.wanted or not dialog.modal_lease.active \
			or front.scope != creator.summary_identity() or front.main.visible or front.surface.visible \
			or front.packages.visible or front.skills_art != null or creator.package_request != _package_request + 1:
		return "CG_SKILLS lost exclusive draft ownership"
	if preparing(creator) or not dialog.is_visible_in_tree(): return ""
	var state: Dictionary = session._alloy_renderer.stats()
	var panel: Variant = state.get("preBrowser")
	if not panel is Dictionary or panel.role != 24 or panel.model.to_lower() != "pnl_chr_genm" or panel.view != dialog.view \
			or panel.view <= _data.packageView or (_data.has("view") and _data.view != dialog.view) \
			or panel.scene <= 0 or panel.camera <= 0 or panel.panel <= 0 or panel.enabled != 7 or panel.pending \
			or not panel.skills is Dictionary or panel.packageChoice != null or panel.creation != null or state.preNotice != null \
			or state.preBrowserRetired != _data.packageView or front.packages.view > 0 or front.packages.presented \
			or not _stale(_data.packageView) or state.mainGate or state.inModule or not dialog.available() \
			or not dialog.modal_lease.admits() or dialog.busy or dialog.repeat_clock.active:
		return "CG_SKILLS did not replace the retired package panel"
	if panel.issued <= 0 or panel.presents <= 0: return ""
	var current: Dictionary = creator.skill_source_model(creator.summary_identity())
	if not current.ready or current != dialog.model or current.packageId != _data.packageId \
			or current.classId != _data.classId or current.entries.is_empty():
		return "CG_SKILLS displayed an obsolete rank or skill model"
	var controls := {}
	for control in panel.controls: controls[int(control.slot)] = control
	for slot in [0,1,2,4,5,6,7,9,10,11,12,13]:
		if not controls.has(slot): return "Missing CG_SKILLS control %d" % slot
		if slot == 7 or (slot == 10 and dialog.cost.is_empty()): continue
		if controls[slot].text <= 0 or not controls[slot].drawn or not controls[slot].visible: return ""
	return _advance(session, creator, dialog, panel, controls)

func accepted(creator) -> bool:
	var front = creator.source_frontend
	return _continue_to_feats and _step == Step.ACCEPTED and front.child == "package-feats" \
			and not front.owns(_ticket) and not front.skills.visible and not front.skills.modal_lease.active \
			and creator.rules.draft.skills == _automatic and creator.rules.skill_balance() == _balance \
			and creator.package_request == _package_request + 1 and creator.skills_request == _skills_request + 1

func finish(creator, receipt: Dictionary, panel: Dictionary) -> String:
	var front = creator.source_frontend
	var dialog = front.skills
	var expected := Step.ACCEPTED if _continue_to_feats else Step.CANCELLED
	if _step != expected or not _data.has("view") or retired_view != _data.view or front.main.view <= retired_view \
			or not _stale(retired_view) or front.owns(_ticket) or dialog.visible or dialog.presented or dialog.view > 0 \
			or dialog.modal_lease.active or dialog.repeat_clock.active or front.skills_applying or creator.phase != "editing" \
			or creator.package_request != _package_request + 1 or creator.skills_request != _skills_request + 1:
		return "Skills handoff left a stale choice, input or unfinished operation"
	if creator.rules.draft != _reset or creator.rules.skill_balance() != _data.points or front.flow.completed.packages \
			or front.flow.enabled.customize or (int(panel.enabled) & (1 << 8)) != 0 or (int(panel.enabled) & (1 << 5)) == 0:
		return "Configure Cancel did not clear derived choices or restore the current draft and package gate"
	if _continue_to_feats:
		if not receipt.has("feats") or not receipt.feats.get("accepted", false) or not receipt.has("spells") \
				or not receipt.spells.get("cancelled", false): return "Skills OK skipped the Feats or Spells trial"
		_data.merge({"returnedView":receipt.feats.view, "accepted":true})
	else:
		_data.merge({"returnedView":front.main.view, "cancelled":true})
	_data.merge({"restored":true, "stale":true, "legacyIdle":true})
	receipt.finalView = front.main.view
	return ""
