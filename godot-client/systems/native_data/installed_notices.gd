extends RefCounted
# Installed notices shared by the client settings presenters.
var names := PackedStringArray()
var sources: Array[Dictionary] = []
var licence_texts: Dictionary

func add_component(label: String, data: Dictionary) -> void:
	names.append(label)
	sources.append(data)

func add_file(label: String, path: String) -> void:
	if FileAccess.file_exists(path):
		add_component(label, {"path": path})

func load_components() -> void:
	var root := OS.get_environment("NWN_CLIENT_NOTICE_ROOT")
	if root.is_empty():
		root = ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	add_component("Godot Engine", {"body": Engine.get_license_text()})
	licence_texts = Engine.get_license_info()
	for library: Dictionary in Engine.get_copyright_info():
		if library.name != "Godot Engine":
			add_component(str(library.name), {"parts": library.parts})
	add_file("CX", root.path_join("godot-client/native/CX-LICENSE.txt"))
	add_file("libhydrogen", root.path_join("tooling/native/libhydrogen-LICENSE.txt"))
	add_file("zstd (content reader)", root.path_join("tooling/native/content-reader/zstd-LICENSE.txt"))
	var version := OS.get_environment("NWN_CLIENT_NOTICE_NODE_VERSION")
	if not version.is_empty():
		var label := "Node.js " + version
		var installed := OS.get_environment("NWN_CLIENT_NOTICE_NODE_DIRECTORY").path_join("LICENSE")
		var versioned := root.path_join("godot-client/tools/portable/node-" + version + "-LICENSE.txt")
		if FileAccess.file_exists(installed):
			add_file(label, installed)
		elif FileAccess.file_exists(versioned):
			add_file(label, versioned)
		else:
			add_component(label, {"document": "https://raw.githubusercontent.com/nodejs/node/" + version + "/LICENSE"})
	var electron := OS.get_environment("NWN_CLIENT_NOTICE_ELECTRON_DIRECTORY")
	if not electron.is_empty():
		add_file("Electron", electron.path_join("LICENSE"))
		var chromium := electron.path_join("LICENSES.chromium.html")
		if FileAccess.file_exists(chromium):
			add_component("Chromium and bundled dependencies", {"document": chromium})

func text(index: int) -> String:
	var data: Dictionary = sources[index]
	if data.has("parts"):
		var sections := PackedStringArray()
		for part: Dictionary in data.parts:
			var copyright := "\n".join(part.copyright)
			var licence := str(licence_texts.get(part.license, part.license))
			sections.append(copyright + "\n\n" + licence)
		return "\n\n".join(sections)
	if data.has("path"):
		var body := FileAccess.get_file_as_string(data.path)
		return body if not body.is_empty() else "This notice could not be read."
	return str(data.get("body", names[index]))
