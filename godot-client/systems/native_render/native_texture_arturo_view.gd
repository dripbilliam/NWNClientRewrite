extends Texture2D

# Keep a stable sampler and the initial immutable image. The renderer owns
# later sampled versions because two draws in one list can differ.
var _base: Texture2D
var _proxy := RID()
var _generation := 0


static func native_version() -> int:
	if not RenderingServer.has_method(&"nwn_stock_arturo_version"):
		return 0
	return int(RenderingServer.call(&"nwn_stock_arturo_version"))


static func create(base: Texture2D, record: Dictionary, generation: int) -> Texture2D:
	if base==null or not base.get_rid().is_valid() or generation<=0 or native_version()!=1:
		return null
	var layout: Dictionary = record.stock_arturo_source_layout
	var controller: Dictionary = record.stock_texture_controller.controller
	var size: Vector2i = layout.size
	if base.get_width()!=size.x or base.get_height()!=size.y:
		return null
	var proxy := RenderingServer.texture_proxy_create(base.get_rid())
	if not proxy.is_valid():
		return null
	var source := {"width":size.x,"height":size.y,"channels":int(layout.channels),
		"columns":int(controller.arturowidth),"rows":int(controller.arturoheight),
		"distort":int(controller.distort)!=0,"angular":int(controller.distortangle)!=0,
		"speed":float(controller.speed),"amplitude":float(controller.distortionamplitude),
		"scales":controller.channelscale,"translations":controller.channeltranslate,
		"original":record.get("stock_arturo_original",PackedByteArray())}
	if not RenderingServer.call(&"nwn_stock_arturo_register",proxy,source,generation):
		RenderingServer.free_rid(proxy)
		return null
	var view := new()
	view._base = base
	view._proxy = proxy
	view._generation = generation
	return view


func retire() -> void:
	if _generation>0:
		RenderingServer.call(&"nwn_stock_arturo_retire",_proxy,_generation)
		_generation = 0


func _get_width() -> int:
	return _base.get_width()


func _get_height() -> int:
	return _base.get_height()


func _get_rid() -> RID:
	return _proxy


func _get_image() -> Image:
	return _base.get_image()


func _has_alpha() -> bool:
	return _base.has_alpha()


func _notification(what: int) -> void:
	if what==NOTIFICATION_PREDELETE and _proxy.is_valid() and is_instance_valid(RenderingServer):
		if _generation>0:
			RenderingServer.call(&"nwn_stock_arturo_retire",_proxy,_generation)
		RenderingServer.free_rid(_proxy)
