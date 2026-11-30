extends RefCounted

const State := preload("res://systems/native_data/nui_state.gd")
const TEST_TITLE := "Owned observer 427"
const TEST_OPEN := "Known bind from the original server"
const TEST_RECEIPT := "Original server acknowledged the real unknown bind"

func find_record(nui) -> Dictionary:
	for record in nui.records.values():
		var window: Dictionary = nui.state.windows.get(int(record.token), {})
		if window.get("ready", false) and window.layout.get("title", "") == TEST_TITLE:
			return record
	return {}

func value(nui, token: int, name: String) -> Variant:
	var window: Dictionary = nui.state.windows.get(token, {})
	return State.value(window, {"bind": name}) if not window.is_empty() else null

func run(probe, requested_version: String) -> void:
	var session = probe.session
	var ui = probe.ui
	if not probe.check(DisplayServer.get_name() == "headless" and requested_version in ["0", "1"] \
			and session.args.get("actions-nui-check", "") == "true", "Dedicated headless NUI observer check is selected"):
		return
	var paired := requested_version == "1"
	var nui = ui.nui
	if not probe.check(nui.state.observer_admission == paired and session.render_settings.log_debug_nui_available == paired, \
			"Authenticated host and actual NativeNui owner agree on observer version"):
		return
	if not probe.check(not session.render_settings.log_debug_nui, "The process starts with Debug Nui Off"):
		return
	ui.chat.submit("-native-nui-observer")
	if not await probe.wait_for(func(): return not find_record(nui).is_empty(), "Original server opens the installed resource-backed NUI"):
		return
	var record := find_record(nui)
	var token := int(record.token)
	if not await probe.wait_for(func(): return value(nui, token, "obs_known") == TEST_OPEN, "Original server receives Open and updates the registered observer"):
		return
	if paired:
		if not await probe.wait_for(func(): return value(nui, token, "obs_receipt") == TEST_RECEIPT, "Original server receives the typed unknown-bind even with Debug Nui Off"):
			return
	else:
		if not probe.check(State.missing(value(nui, token, "obs_receipt")), "Unpaired control has no server acknowledgment"):
			return
	var window = nui.view.windows.get(int(record.id))
	if not probe.check(is_instance_valid(window) and is_instance_valid(window.close), "The stock NUI close control is present"):
		return
	window.close.pressed.emit()
	await probe.wait_for(func(): return not nui.state.windows.has(token) and not nui.records.has(token) and nui.jui_jobs.is_empty(), \
		"Closing the real window retires its local resource and observer")
	probe.check(nui.diagnostics.is_empty(), "The NUI observer flow has no preparation or publication errors")
