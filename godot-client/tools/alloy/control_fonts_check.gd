extends SceneTree
## Headless check with -- --install=<NWN installation>.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Fonts = preload("res://systems/native_control_fonts.gd")

var failures := []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func exercise(catalog, cancel: bool, missing: bool) -> void:
	var owner = Fonts.new()
	root.add_child(owner)
	var signals := []
	owner.fonts_ready.connect(func(): signals.append(true))
	owner.configure(catalog, "")
	var tag := "control fonts"
	check(not owner.has_method("install_nui") and not "pool" in owner and not "images" in owner and not "skin" in owner,
			"No skin installer or texture storage")
	check(owner.waiting == [
			{"kind":"font","name":"fnt_default","type":2074,"decoder":"font-v1"},
			{"kind":"font","name":"fnt_maintext","type":2074,"decoder":"font-v1"}
		] and owner.jobs.is_empty() and owner.assets.serial == 0, "Only local fonts queued")
	check(owner.assets.request("nui_skin", 2076, "nui-skin-v1") == -1 and owner.assets.failure == "Unknown native decoder"
			and owner.assets.serial == 0 and owner.assets.pending.is_empty() and owner.assets.running.is_empty(),
			"Retired NUI skin decoder rejected before scheduling")
	if cancel:
		# Start a real request, then close before the main thread delivers it.
		owner._process(0.0)
		check(not owner.jobs.is_empty(), tag + " queued")
	else:
		var deadline := Time.get_ticks_msec() + 30000
		while not owner.done and Time.get_ticks_msec() < deadline: await process_frame
		check(owner.done and owner.jobs.is_empty() and owner.waiting.is_empty(), tag + " drained")
		if missing:
			check(owner.stats.errors.size() == 2 and signals.is_empty() and not owner.announced and owner.fonts.is_empty(), tag + " missing resource rejected")
		else:
			check(owner.stats.errors.is_empty() and owner.announced and signals.size() == 1, tag + " ready once")
			for key in ["fnt_default","fnt_maintext"]:
				check(owner.fonts.has(key) and owner.fonts[key].data == catalog.get_resource(key, 2074), tag + " installed " + key)
			var theme: Theme = owner.theme()
			check(theme.default_font == owner.fonts.get("fnt_maintext") and theme.get_font("font","Button") == theme.default_font, tag + " local theme")
			check(owner.assets.serial == 2 and owner.stats.fonts == 2 and owner.fonts.size() == 2, "Only two requests for local fonts")
	check(owner.stats.images == 0 and owner.find_children("*", "CanvasItem", true, false).is_empty()
			and owner.find_children("*", "Window", true, false).is_empty(), "No Godot NUI images or drawing controls")
	owner.close()
	owner.close()
	await process_frame
	check(owner.assets.pending.is_empty() and owner.assets.running.is_empty() and owner.jobs.is_empty() and owner.waiting.is_empty(), tag + " release pending work")
	check(owner.fonts.is_empty() and owner.font_hashes.is_empty() and owner.catalog == null, tag + " release font data")
	if cancel: check(signals.is_empty() and not owner.announced, tag + " no late delivery")
	owner.queue_free()
	await process_frame

func run() -> void:
	var catalog := Catalog.new()
	var install := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--install="): install = arg.trim_prefix("--install=")
	if install.is_empty() or not catalog.mount_install(install):
		push_error("Provide --install for the installed catalog")
		quit(2)
		return
	await exercise(catalog, true, false)
	await exercise(Catalog.new(), false, true)
	await exercise(catalog, false, false)
	print(JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
