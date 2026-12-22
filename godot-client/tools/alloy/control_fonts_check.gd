extends SceneTree
## Headless check with -- --install=<NWN installation>.
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Fonts = preload("res://systems/native_control_fonts.gd")
const UiSkin = preload("res://systems/native_ui_skin.gd")

var failures := []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func exercise(owner, catalog, full: bool, cancel: bool, missing: bool) -> void:
	root.add_child(owner)
	var signals := []
	owner.fonts_ready.connect(func(): signals.append(true))
	owner.configure(catalog, "")
	var tag := "skin" if full else "control fonts"
	if not full:
		check(not owner.has_method("install_nui") and not "pool" in owner and not "images" in owner and not "skin" in owner, "No skin installer or texture storage")
	if cancel:
		# Start a real request, then close before the main thread delivers it.
		owner._process(0.0)
		check(not owner.jobs.is_empty(), tag + " queued")
	else:
		var deadline := Time.get_ticks_msec() + 30000
		while not owner.done and Time.get_ticks_msec() < deadline: await process_frame
		check(owner.done and owner.jobs.is_empty() and owner.waiting.is_empty(), tag + " drained")
		if missing:
			check(owner.stats.errors.size() == (1 if full else 2) and signals.is_empty() and not owner.announced and owner.fonts.is_empty(), tag + " missing resource rejected")
		else:
			check(owner.stats.errors.is_empty() and owner.announced and signals.size() == 1, tag + " ready once")
			for key in ["fnt_default","fnt_maintext"]:
				check(owner.fonts.has(key) and owner.fonts[key].data == catalog.get_resource(key, 2074), tag + " installed " + key)
			var theme: Theme = owner.theme()
			check(theme.default_font == owner.fonts.get("fnt_maintext") and theme.get_font("font","Button") == theme.default_font, tag + " local theme")
			if full:
				check(not owner.skin.is_empty() and owner.images.size() == 27 and owner.fonts.size() == 3, "Godot NUI installed resources")
			else:
				check(owner.assets.serial == 2 and owner.stats.images == 0 and owner.fonts.size() == 2, "Only two requests for local fonts")
	owner.close()
	owner.close()
	await process_frame
	check(owner.assets.pending.is_empty() and owner.assets.running.is_empty() and owner.jobs.is_empty() and owner.waiting.is_empty(), tag + " release pending work")
	check(owner.fonts.is_empty() and owner.font_hashes.is_empty() and owner.catalog == null, tag + " release font data")
	if full: check(owner.images.is_empty() and owner.skin.is_empty(), "Godot NUI release")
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
	for owner_type in [Fonts, UiSkin]:
		var full: bool = owner_type == UiSkin
		await exercise(owner_type.new(), catalog, full, true, false)
		await exercise(owner_type.new(), Catalog.new(), full, false, true)
		await exercise(owner_type.new(), catalog, full, false, false)
	print(JSON.stringify({"checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
