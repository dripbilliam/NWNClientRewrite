extends Node
# Shared native legacy-font ownership. Resource work is bounded; FontFile and
# atlas images publish on the main thread, scoped to the active catalog.
signal loaded(name: String)
const Assets=preload("res://systems/native_data/asset_service.gd")
const Metrics=preload("res://systems/native_data/bitmap_font.gd")
const Binary=preload("res://systems/native_data/binary_data.gd")
const TextEncoding=preload("res://systems/native_data/native_text_encoding.gd")
const TtfHeight=preload("res://systems/native_data/ttf_pixel_height.gd")
const BITMAP_FILTER_GROUP := &"native_bitmap_font_controls"
var assets
var catalog
var ttf_pixel_height_enabled:=false # Read once by configure; ordinary owners keep the existing method.
var _ttf_pixel_height_active:=false
var _ttf_pixel_height_diagnostics:={"attempted":0,"published":0,"fallbacks":0,"last_fallback":{}}
var fonts: Dictionary={}
var metrics: Dictionary={}
var bitmap_shadow_fonts: Dictionary={}
var item_count_group := StringName("native_item_count_font_%d" % get_instance_id())
var item_count_shadow_enabled := false
var item_count_shadow_thickness := 1
var pending: Dictionary={}
var failed: Dictionary={}
var jobs: Dictionary={}
var bindings: Dictionary={}
var serial:=0
var closed:=false
var stats:={"published":0,"stale":0,"native_only":true,"full_font_parity":false}
func configure(source,cache_path: String) -> void:
	_ttf_pixel_height_active=ttf_pixel_height_enabled
	catalog=source; assets=Assets.new(); add_child(assets); assets.configure(source); assets.cache_directory=cache_path; assets.maximum_workers=2; assets.completed.connect(prepared)
	add_to_group(&"native_development_font_owners")

func refresh_development_font(source, resource: String, type: int) -> void:
	if source != catalog or closed or type not in [3,2033,2073,2022,2074]: return
	var used: Array = fonts.keys()
	for name in failed:
		if not used.has(name): used.append(name)
	for name in pending:
		if not used.has(name): used.append(name)
	for spelling in used:
		var parts := str(spelling).split(" ", false)
		var requested := parts[1] if parts.size()==3 and parts[0]=="ttf" else str(spelling)
		if requested.to_lower()!=resource or (parts.size()==3 and parts[0]=="ttf") != (type==2074): continue
		for id in jobs.keys():
			if jobs[id].name == spelling: jobs.erase(id)
		pending.erase(spelling)
		failed.erase(spelling)
		request(str(spelling), true)

func request(name: String, development: bool = false) -> void:
	if closed or name.is_empty() or (fonts.has(name) and not development) or pending.has(name) or failed.has(name): return
	var parts:=name.split(" ",false)
	if parts.size()==3 and parts[0]=="ttf" and parts[2].is_valid_int() and int(parts[2])>0 and int(parts[2])<=512:
		if not catalog.has_resource(parts[1],2074): fail(name,"Original explicit TTF font is unavailable"); return
		pending[name]={"mode":"ttf","height":int(parts[2]),"development":development}; job(name,parts[1],2074,"font-v1","ttf"); return
	var location: Dictionary=catalog.raster_location(name)
	if not catalog.has_resource(name,2022) or location.is_empty(): fail(name,"Original bitmap-font metadata or atlas is unavailable"); return
	pending[name]={"mode":"bitmap","development":development}
	job(name,name,2022,"bitmap-font-v1","metrics")
	if not failed.has(name): job(name,name,int(location.type),"raster","atlas")
func job(name: String,resource: String,type: int,decoder: String,kind: String) -> void:
	var id: int=assets.request(resource,type,decoder)
	if id<0: fail(name,str(assets.failure)); return
	jobs[id]={"name":name,"kind":kind}
func unbind(control: Control) -> void:
	if is_instance_valid(control): bindings.erase(control.get_instance_id())
func bind(control: Control,name: String) -> void:
	if closed or name.is_empty(): return
	serial+=1; var id:=control.get_instance_id(); bindings[id]={"target":weakref(control),"name":name,"serial":serial}
	if control.has_meta("native_font_applied") and str(control.get_meta("native_font_applied"))!=name:
		restore_bitmap_style(control)
		if control is RichTextLabel:
			for key in ["normal_font","bold_font","italics_font","bold_italics_font","mono_font"]: control.remove_theme_font_override(key)
			for key in ["normal_font_size","bold_font_size","italics_font_size","bold_italics_font_size","mono_font_size"]: control.remove_theme_font_size_override(key)
		else: control.remove_theme_font_override("font"); control.remove_theme_font_size_override("font_size")
		control.remove_meta("native_font_applied")
	control.set_meta("native_font_resource",name)
	if fonts.has(name): apply(control,name); bindings.erase(id)
	elif not failed.has(name): request(name)
	else: bindings.erase(id)
func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var job: Dictionary=jobs[id]; jobs.erase(id); var name:=str(job.name)
	if failed.has(name): return
	if not str(result.get("error","")).is_empty(): fail(name,str(result.error)); return
	if job.kind=="ttf":
		var font: FontFile
		var height := int(pending[name].height)
		var previous: FontFile = fonts.get(name) if pending[name].get("development", false) else null
		if _ttf_pixel_height_active:
			_ttf_pixel_height_diagnostics.attempted+=1
			var candidate := TtfHeight.make(result.value.data, height, 0.0, previous)
			if candidate.success:
				font=candidate.font; _ttf_pixel_height_diagnostics.published+=1
			else:
				var source_hash:=HashingContext.new(); source_hash.start(HashingContext.HASH_SHA256); source_hash.update(result.value.data)
				var reason := str(candidate.get("error", "Unsupported font adaptation"))
				_ttf_pixel_height_diagnostics.fallbacks+=1
				_ttf_pixel_height_diagnostics.last_fallback={"resource":name.substr(0,256),"height":height,"source_sha256":source_hash.finish().hex_encode(),"reason":reason.substr(0,256)}
				if previous != null:
					fail(name, reason)
					return
		if font == null:
			font = FontFile.new()
			font.data = result.value.data
			font.allow_system_fallback = false
			font.generate_mipmaps = false
			font.multichannel_signed_distance_field = false
			if previous != null:
				if font.get_height(height) <= 0.0:
					fail(name, "The replacement font cannot be opened")
					return
				var signals_were_blocked := previous.is_blocking_signals()
				previous.set_block_signals(true)
				previous.clear_cache()
				previous.data = font.data
				previous.set_block_signals(signals_were_blocked)
				# Also invalidate previously shaped strings using this face.
				previous.set_fallbacks(previous.get_fallbacks())
				font = previous
		fonts[name]=font; metrics[name]={"height":height,"mode":"ttf"}; publish(name); return
	pending[name][str(job.kind)]=result.value
	if pending[name].has("metrics") and pending[name].has("atlas"):
		var data: Dictionary=pending[name].metrics; var atlas: Dictionary=pending[name].atlas
		var format: int={"rgba8":Image.FORMAT_RGBA8,"dxt1_rgb":Image.FORMAT_DXT1,"dxt1_rgba":Image.FORMAT_DXT1,"dxt3":Image.FORMAT_DXT3,"dxt5":Image.FORMAT_DXT5,"etc1":Image.FORMAT_ETC}.get(str(atlas.format),-1)
		if format<0 or atlas.mips.is_empty(): fail(name,"Original font atlas upload format is unavailable"); return
		var image:=Image.create_from_data(int(atlas.width),int(atlas.height),false,format,atlas.mips[0].data)
		if image==null or image.is_empty(): fail(name,"Original font atlas image failed"); return
		if image.is_compressed() and image.decompress()!=OK: fail(name,"Original font atlas decompression failed"); return
		image.flip_y()
		var parser:=Metrics.new(); var glyphs:=parser.glyphs(data,image.get_width(),image.get_height())
		if not parser.failure.is_empty(): fail(name,parser.failure); return
		var previous: FontFile = fonts.get(name) if pending[name].get("development", false) else null
		var font := previous if previous != null else FontFile.new()
		_populate_bitmap_font(font, name, data, glyphs, image)
		if previous != null:
			# Already-displayed text can hold a separate outline font.
			for key in bitmap_shadow_fonts.keys():
				if key[0] != font: continue
				var variant: FontFile = bitmap_shadow_fonts[key]
				if variant == font:
					bitmap_shadow_fonts.erase(key)
					continue
				_populate_bitmap_font(variant, name, data, glyphs, image)
				make_bitmap_shadow_font(font, key[1], variant)
				variant.set_fallbacks(variant.get_fallbacks())
			font.set_fallbacks(font.get_fallbacks())
		fonts[name]=font; metrics[name]=data.duplicate(); metrics[name].mode="bitmap"; publish(name)

static func _populate_bitmap_font(font: FontFile, name: String, data: Dictionary, glyphs: Array, image: Image) -> void:
	var height := maxi(1, roundi(float(data.height)))
	var size := Vector2i(height, 0)
	if font.get_cache_count() > 0: font.clear_size_cache(0)
	font.font_name=name; font.fixed_size=height; font.fixed_size_scale_mode=TextServer.FIXED_SIZE_SCALE_DISABLE; font.allow_system_fallback=false; font.generate_mipmaps=false; font.multichannel_signed_distance_field=false; font.modulate_color_glyphs=true
	font.antialiasing=TextServer.FONT_ANTIALIASING_NONE; font.subpixel_positioning=TextServer.SUBPIXEL_POSITIONING_DISABLED; font.hinting=TextServer.HINTING_NONE
	font.set_cache_ascent(0,height,float(data.baseline)); font.set_cache_descent(0,height,float(data.height)-float(data.baseline)); font.set_cache_scale(0,height,1.0); font.set_texture_image(0,size,0,image)
	var legacy_map: Array=TextEncoding.codepage_table(TextEncoding.legacy_codepage).get("single",[])
	for byte in maxi(256,glyphs.size()):
		var code: int=legacy_map[byte] if byte<legacy_map.size() else Binary.CP1252_HIGH[byte-128] if byte>=128 and byte<160 else byte
		var glyph: Dictionary=glyphs[byte if byte<glyphs.size() else 0]
		font.set_glyph_advance(0,height,code,Vector2(float(glyph.advance),0)); font.set_glyph_offset(0,size,code,Vector2(0,-float(data.baseline)-float(data.spacing_b))); font.set_glyph_size(0,size,code,glyph.size); font.set_glyph_uv_rect(0,size,code,glyph.rect); font.set_glyph_texture_idx(0,size,code,0)

func publish(name: String) -> void:
	pending.erase(name); stats.published+=1
	for id in bindings.keys():
		var row: Dictionary=bindings[id]
		if str(row.name)!=name: continue
		var control: Object=row.target.get_ref()
		if is_instance_valid(control) and not control.is_queued_for_deletion(): apply(control,name)
		else: stats.stale+=1
		bindings.erase(id)
	loaded.emit(name)
static func bitmap_filter_for_scale(scale: float) -> CanvasItem.TextureFilter:
	# Keep the authored glyph texels crisp at whole-pixel scales. When the
	# window scales the canvas fractionally, nearest produces stepped strokes.
	if is_finite(scale) and not is_equal_approx(scale, roundf(scale)):
		return CanvasItem.TEXTURE_FILTER_LINEAR
	return CanvasItem.TEXTURE_FILTER_NEAREST

static func refresh_bitmap_control(control: Control) -> void:
	if not is_instance_valid(control) or not control.has_meta("native_bitmap_style"): return
	var window: Window = control.get_window() if control.is_inside_tree() else null
	control.texture_filter = bitmap_filter_for_scale(window.content_scale_factor if is_instance_valid(window) else 1.0)

static func refresh_bitmap_window(window: Window) -> void:
	if not is_instance_valid(window) or not window.is_inside_tree(): return
	var filter := bitmap_filter_for_scale(window.content_scale_factor)
	for node in window.get_tree().get_nodes_in_group(BITMAP_FILTER_GROUP):
		if node is Control and not node.is_queued_for_deletion() and node.has_meta("native_bitmap_style") and node.get_window() == window:
			node.texture_filter = filter

func apply(control: Control,name: String) -> void:
	var font: FontFile=fonts[name]; var height:=maxi(1,roundi(float(metrics[name].height)))
	control.set_meta("native_font_applied",name)
	if control is RichTextLabel:
		for key in ["normal_font","bold_font","italics_font","bold_italics_font","mono_font"]: control.add_theme_font_override(key,font)
		for key in ["normal_font_size","bold_font_size","italics_font_size","bold_italics_font_size","mono_font_size"]: control.add_theme_font_size_override(key,height)
	else: control.add_theme_font_override("font",font); control.add_theme_font_size_override("font_size",height)
	if metrics[name].mode=="bitmap":
		if not control.has_meta("native_bitmap_style"):
			var refresh_on_enter := refresh_bitmap_control.bind(control)
			control.set_meta("native_bitmap_style",{"filter":control.texture_filter,"outline":control.get_theme_constant("outline_size") if control.has_theme_constant("outline_size") else 0,"shadow_x":control.get_theme_constant("shadow_offset_x") if control.has_theme_constant("shadow_offset_x") else 0,"shadow_y":control.get_theme_constant("shadow_offset_y") if control.has_theme_constant("shadow_offset_y") else 0,"shadow_color":control.get_theme_color("font_shadow_color") if control.has_theme_color("font_shadow_color") else Color.TRANSPARENT,"refresh_on_enter":refresh_on_enter})
			control.add_to_group(BITMAP_FILTER_GROUP)
			control.tree_entered.connect(refresh_on_enter)
		refresh_bitmap_control(control)
		control.add_theme_constant_override("outline_size",0); control.add_theme_constant_override("shadow_offset_x",0); control.add_theme_constant_override("shadow_offset_y",0); control.add_theme_color_override("font_shadow_color",Color.TRANSPARENT)
	else: restore_bitmap_style(control)
	if control is Label and control.is_in_group(item_count_group):
		style_item_count_shadow(control)
func restore_bitmap_style(control: Control) -> void:
	if not control.has_meta("native_bitmap_style"): return
	var original: Dictionary=control.get_meta("native_bitmap_style"); control.remove_meta("native_bitmap_style")
	control.remove_from_group(BITMAP_FILTER_GROUP)
	var refresh_on_enter: Callable = original.refresh_on_enter
	if control.tree_entered.is_connected(refresh_on_enter):
		control.tree_entered.disconnect(refresh_on_enter)
	control.texture_filter=int(original.filter); control.add_theme_constant_override("outline_size",int(original.outline)); control.add_theme_constant_override("shadow_offset_x",int(original.shadow_x)); control.add_theme_constant_override("shadow_offset_y",int(original.shadow_y)); control.add_theme_color_override("font_shadow_color",original.shadow_color)
func track_item_count(label: Label) -> void:
	label.add_to_group(item_count_group)
	style_item_count_shadow(label)

func untrack_item_count(label: Label) -> void:
	label.remove_from_group(item_count_group)
	unbind(label)

func set_item_count_shadow(enabled: bool, thickness: int) -> void:
	if item_count_shadow_enabled == enabled and item_count_shadow_thickness == thickness: return
	item_count_shadow_enabled = enabled
	item_count_shadow_thickness = thickness
	for label in get_tree().get_nodes_in_group(item_count_group):
		if not label.is_queued_for_deletion(): style_item_count_shadow(label)

func style_item_count_shadow(label: Label) -> void:
	style_text_shadow(label, item_count_shadow_enabled, item_count_shadow_thickness)
	# Leave room for the shadow inside the slot's right and bottom clip edges.
	var padding := 0
	if item_count_shadow_enabled:
		padding = 2 + (item_count_shadow_thickness if item_count_shadow_thickness > 1 else 0)
	label.offset_right = -padding
	label.offset_bottom = -padding

func style_text_shadow(label: Control, enabled: bool, thickness: int) -> void:
	# Bitmap fonts deliberately clear the inherited shadow during binding.
	label.add_theme_color_override("font_shadow_color",Color.BLACK if enabled else Color.TRANSPARENT)
	label.add_theme_constant_override("shadow_offset_x",2 if enabled else 0)
	label.add_theme_constant_override("shadow_offset_y",2 if enabled else 0)
	var radius := thickness if enabled else 1
	if radius > 1:
		label.add_theme_constant_override("shadow_outline_size", radius)
	else:
		label.remove_theme_constant_override("shadow_outline_size")
	if not label.has_meta("native_bitmap_style"): return
	var original: FontFile = fonts.get(label.get_meta("native_font_applied"))
	if original == null: return
	var font: FontFile = original
	if radius > 1:
		var key := [original, radius]
		if not bitmap_shadow_fonts.has(key):
			bitmap_shadow_fonts[key] = make_bitmap_shadow_font(original, radius)
		font = bitmap_shadow_fonts[key]
	var font_keys := ["normal_font", "bold_font", "italics_font", "bold_italics_font", "mono_font"] if label is RichTextLabel else ["font"]
	for key in font_keys:
		if label.get_theme_font(key) != font: label.add_theme_font_override(key, font)

static func make_bitmap_shadow_font(original: FontFile, radius: int, destination: FontFile = null) -> FontFile:
	var base_size := Vector2i(original.fixed_size, 0)
	var source := original.get_texture_image(0, base_size, 0)
	if source == null or source.is_empty(): return original
	var glyphs: Dictionary = {}
	var cell := Vector2i.ZERO
	for code in original.get_glyph_list(0, base_size):
		var uv := original.get_glyph_uv_rect(0, base_size, code)
		var start := Vector2i(uv.position.round())
		var rect := Rect2i(start, Vector2i(uv.end.round()) - start)
		if not rect.has_area(): continue
		glyphs[code] = rect
		cell = cell.max(rect.size)
	if glyphs.is_empty(): return original
	var padding := Vector2i.ONE * radius
	cell += padding * 2
	var columns := mini(16, glyphs.size())
	var atlas_size := cell * Vector2i(columns, ceili(float(glyphs.size()) / columns))
	if atlas_size.x > 4096 or atlas_size.y > 4096: return original
	var atlas := Image.create_empty(atlas_size.x, atlas_size.y, false, source.get_format())
	var font := destination if destination != null else original.duplicate() as FontFile
	# Fixed-size bitmap fonts use one outline cache per font. Keep each expanded
	# atlas on a separate copy so ordinary controls still use the original.
	var outline_size := Vector2i(base_size.x, 1)
	var index := 0
	for code in glyphs:
		var rect: Rect2i = glyphs[code]
		var position := cell * Vector2i(index % columns, floori(float(index) / columns))
		for y in radius * 2 + 1:
			for x in radius * 2 + 1:
				atlas.blend_rect(source, rect, position + Vector2i(x, y))
		font.set_glyph_offset(0, outline_size, code, original.get_glyph_offset(0, base_size, code) - Vector2(padding))
		font.set_glyph_size(0, outline_size, code, original.get_glyph_size(0, base_size, code) + Vector2(padding * 2))
		font.set_glyph_uv_rect(0, outline_size, code, Rect2(Rect2i(position, rect.size + padding * 2)))
		font.set_glyph_texture_idx(0, outline_size, code, 0)
		index += 1
	font.set_texture_image(0, outline_size, 0, atlas)
	return font

func fail(name: String,reason: String) -> void:
	failed[name]=reason; pending.erase(name)
	for id in bindings.keys():
		if bindings[id].name==name: bindings.erase(id)
func snapshot() -> Dictionary:
	var out:=stats.duplicate(); out.merge({"fonts":fonts.keys(),"pending":pending.size(),"bindings":bindings.size(),"failed":failed.duplicate(),"ttf_pixel_height":_ttf_pixel_height_diagnostics.duplicate(true)}); out.ttf_pixel_height.enabled=_ttf_pixel_height_active; return out
func close() -> void:
	if closed: return
	closed=true
	if is_instance_valid(assets): assets.close()
	fonts.clear(); bitmap_shadow_fonts.clear(); metrics.clear(); pending.clear(); jobs.clear(); bindings.clear(); catalog=null
func _exit_tree() -> void: close()
