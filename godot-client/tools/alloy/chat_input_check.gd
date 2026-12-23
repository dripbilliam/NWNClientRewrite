extends SceneTree
## Supplementary boundary cases for the live chat check. No window, player or server.
const Codec = preload("res://systems/native_data/native_text_encoding.gd")
const Desktop = preload("res://systems/native_game_desktop.gd")
const Reply = preload("res://systems/native_data/chat_reply.gd")
var failures: Array[String] = []
var cases := 0

func check(ok: bool, label: String) -> void:
	cases += 1
	if not ok: failures.append(label)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var previous := Codec.legacy_codepage
	for cp in [1250, 1251, 1252]:
		Codec.legacy_codepage = cp
		var bytes := PackedByteArray([60, 99, 153, 129, 255, 62, 192, 60, 47, 99, 62])
		var decoded := Codec.decode(bytes, 0, true, true)
		check(decoded.ready and Codec.encode(decoded.text, 0, true, true).get("bytes") == bytes,
			"CP%d TLK color bytes and text round trip" % cp)
		var generated := "<c" + String.chr(153) + String.chr(129) + String.chr(255) + ">x</c>"
		bytes[6] = 120
		check(Codec.encode(generated, 0, true, true).get("bytes") == bytes,
			"CP%d feedback preserves the raw 0x99 component" % cp)
		check(Codec.encode("a" + String.chr(0x1f600) + "b", 0, true, true).get("bytes") == "a?b".to_ascii_buffer(),
			"CP%d one replacement per unsupported code point" % cp)
		check(not Codec.encode(String.chr(0x1f600), 0, true).ready, "Strict text APIs still reject unsupported input")
	Codec.legacy_codepage = 1251
	check(Reply.character_name({"character":{"firstName":{"text":"À"}}}, null, true) == String.chr(1040),
		"Roster uses the original wire byte under CP1251")
	Codec.legacy_codepage = previous

	# Standalone chat and the game desktop share CX's catalog. A fresh
	# desktop must not allocate a second artwork service.
	var desktop := Desktop.new()
	check("art" not in desktop and desktop.find_children("*", "SubViewport", true, false).is_empty(),
		"No Godot desktop art owner")
	desktop.free()
	print(JSON.stringify({"checks":cases,"success":failures.is_empty(),"failures":failures}))
	quit(0 if failures.is_empty() else 1)
