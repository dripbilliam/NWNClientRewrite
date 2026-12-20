extends SceneTree
## Supplementary boundary cases for the live chat check. No window, player or server.
const Codec = preload("res://systems/native_data/native_text_encoding.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const Art = preload("res://systems/native_ui_art.gd")
const Icons = preload("res://systems/native_item_icons.gd")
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

	# A late second GUI job once changed the close button texture identity
	# after Examine was bound, permanently blocking entry to the chat check.
	var catalog := Catalog.new()
	catalog.layers = [{"binding_identity":"chat-admission", "entries":{}}]
	catalog.build_resource_index()
	var first := Art.new()
	var second := Art.new()
	for panel in [first,second]:
		root.add_child(panel)
		panel.configure(catalog, "")
	var target := TextureRect.new()
	root.add_child(target)
	var image := Image.create(8,8,false,Image.FORMAT_RGBA8)
	var texture := ImageTexture.create_from_image(image)
	var key := Icons.model_key("ctl_btn_x", "up")
	var bounds := {"origin":Vector2.ONE, "size":Vector2(8,8)}
	first.models.image_bounds[key] = bounds
	first.models.publish_texture(key, texture, "")
	first.bind(target, "ctl_btn_x", "texture", true, "up")
	second.models.image_bounds[key] = {"origin":Vector2.ZERO}
	second.models.publish_texture(key, ImageTexture.create_from_image(image), "")
	check(target.texture == texture and second.textures.get(key) == texture and second.bounds.get(key) == bounds,
		"Late GUI completion preserves the resident close button and its bounds")
	var restored: bool = second.models.restore_prework(key, {"width":8,"height":8,"pixels":image.get_data(),"bounds":{}})
	check(restored and second.models.textures.get(key) == texture and second.bounds.get(key) == bounds,
		"Late disk read reuses the resident close button")
	for panel in [first,second]:
		panel.close()
		panel.free()
	target.free()
	catalog.invalidate()
	print(JSON.stringify({"checks":cases,"success":failures.is_empty(),"failures":failures}))
	quit(0 if failures.is_empty() else 1)
