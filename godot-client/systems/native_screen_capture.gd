extends RefCounted
## Stock Action94 captures the frame already drawn to the client window.
var pending:=false
var index:=0

func reserve_name(directory: String,module_name: String) -> String:
	# The active text owner decodes stock Western module names one byte per
	# character. Keep module captions within the active profile's directory.
	var caption:=""
	for character in module_name.left(20):
		caption+="_" if character.unicode_at(0)<32 or character in "<>:\"/\\|?*" else character
	var stem:="%s_%04d"%[caption,index]
	index+=1
	var path:=directory.path_join(stem+".tga")
	if not FileAccess.file_exists(path): return path
	# The stock counter skips this capture after checking suffix z.
	for suffix in range(97,122):
		path=directory.path_join(stem+String.chr(suffix)+".tga")
		if not FileAccess.file_exists(path): return path
	return ""

func capture(viewport: Viewport,profile: String,module_name: String) -> void:
	if pending or DisplayServer.get_name()=="headless" or not is_instance_valid(viewport): return
	var directory:=profile.path_join("screenshots")
	if DirAccess.make_dir_recursive_absolute(directory)!=OK: return
	var path:=reserve_name(directory,module_name)
	if path.is_empty(): return
	pending=true
	await RenderingServer.frame_post_draw
	pending=false
	if not is_instance_valid(viewport) or FileAccess.file_exists(path): return
	var image:=viewport.get_texture().get_image()
	if image==null: return
	var encoded:=encode(image)
	if encoded.is_empty(): return
	var file:=FileAccess.open(path,FileAccess.WRITE)
	if file!=null:
		file.store_buffer(encoded)
		file.close()

static func encode(image: Image) -> PackedByteArray:
	var bytes:=PackedByteArray()
	var width:=image.get_width()
	var height:=image.get_height()
	var padded_width:=(width+3)&~3
	if width<=0 or padded_width>65535 or height<=0 or height>65535: return bytes
	if bytes.resize(18+padded_width*height*3)!=OK: return PackedByteArray()
	image.convert(Image.FORMAT_RGB8)
	var source:=image.get_data()
	bytes[2]=2
	bytes.encode_u16(12,padded_width)
	bytes.encode_u16(14,height)
	bytes[16]=24
	for row in height:
		var read:=(height-1-row)*width*3
		var write:=18+row*padded_width*3
		for column in width:
			bytes[write]=source[read+2]
			bytes[write+1]=source[read+1]
			bytes[write+2]=source[read]
			read+=3
			write+=3
	return bytes
