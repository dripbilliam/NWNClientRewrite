extends SceneTree
## Retire an actual windowed scale request after the service publishes
## changed but before it emits video_applied. No monitor mode is selected.
const Settings = preload("res://systems/native_window_settings.gd")
const Choice = preload("res://systems/native_data/video_choice.gd")
var service := Settings.new()
var draft := Choice.new()
var previous: WeakRef
var replies := 0
var path := ""

func _initialize() -> void:
	_run.call_deferred()

func _retire() -> void:
	if draft.applying.is_empty(): return
	previous = weakref(draft)
	draft.retire_pending()
	draft = Choice.new()
	draft.begin(service)

func _result(accepted: bool) -> void:
	replies += 1
	if not draft.applying.is_empty(): draft.resolve(accepted)

func _run() -> void:
	path = ProjectSettings.globalize_path("res://.cache/alloy/display-choice-%d-%d.cfg" % [OS.get_process_id(), Time.get_ticks_usec()])
	if FileAccess.file_exists(path) or root.mode != Window.MODE_WINDOWED:
		quit(2)
		return
	var config := ConfigFile.new()
	config.set_value("interface", "ui_scale", 1.0)
	config.set_value("interface", "ui_scale_unconstrained", true)
	config.set_value("interface", "sentinel", true)
	if config.save(path) != OK:
		quit(2)
		return
	root.add_child(service)
	service.configure(root, path)
	service.video_applied.connect(_result)
	draft.begin(service)
	draft.step(1)
	var target := draft.pending_scale
	service.changed.connect(_retire)
	draft.apply_choice("okbutton")
	service.changed.disconnect(_retire)
	await process_frame
	var retired: bool = previous != null and previous.get_ref() == null and replies == 1 \
		and draft.applying.is_empty() and not draft.applied and not draft.close_after_apply \
		and target > 1.0 and service.applied_scale == target and draft.pending_scale == target \
		and config.load(path) == OK and is_equal_approx(config.get_value("interface", "ui_scale"), target)
	draft.step(1)
	var next := draft.pending_scale
	draft.apply_choice("applybutton")
	var staged: bool = replies == 2 and draft.applied and next > target and service.applied_scale == next \
		and config.load(path) == OK and is_equal_approx(config.get_value("interface", "ui_scale"), target)
	var saved: bool = draft.finish() and config.load(path) == OK \
		and is_equal_approx(config.get_value("interface", "ui_scale"), next) \
		and config.get_value("interface", "sentinel") and service.display_changes == 0
	print("Display retirement ", retired, ", staged ", staged, ", committed ", saved, ", replies ", replies)
	service.close()
	var cleaned := DirAccess.remove_absolute(path) == OK
	quit(0 if retired and staged and saved and cleaned else 1)
