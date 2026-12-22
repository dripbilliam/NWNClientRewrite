extends "res://systems/native_control_fonts.gd"
# Only the startup-selected Godot renderer installs a Godot NUI skin.
const Pool=preload("res://systems/native_render/resource_pool.gd")
var pool:=Pool.new()
var skin: Dictionary={}
var images: Dictionary={}

func _queue_resources() -> void:
	jobs[assets.request("nui_skin",2076,"nui-skin-v1")]={"kind":"skin","name":"nui_skin"}

func _publish(job: Dictionary,result: Dictionary) -> void:
	if job.kind=="skin":
		skin=result.value
		var selected: Dictionary={"fnt_default":true,"fnt_maintext":true}
		for spec in skin.fonts:
			if spec.get("resref") is String: selected[str(spec.resref)]=true
		for name in selected: _queue_font(name)
		var image_names: Dictionary={}; var valid:=RegEx.new(); valid.compile("^[a-zA-Z0-9_]{1,32}$")
		for table in skin.tables.values():
			for value in table.values():
				if value is String and valid.search(value)!=null: image_names[value]=true
		for name in image_names:
			var location: Dictionary=catalog.raster_location(name)
			if location.is_empty(): stats.errors.append({"resource":name,"reason":"Original NUI skin image is unavailable"})
			else: waiting.append({"kind":"image","name":name,"type":int(location.type),"decoder":"raster"})
	elif job.kind=="font":
		super._publish(job,result)
	else:
		var texture=pool.texture(result)
		if texture==null: stats.errors.append({"resource":job.name,"reason":pool.failure})
		else: images[str(job.name)]=texture; stats.images+=1

func install_nui(owner) -> bool:
	if not done or not stats.errors.is_empty(): return false
	owner.install_native_skin(skin,fonts,images); return true
func snapshot() -> Dictionary:
	var state:=super.snapshot()
	state.scope="Original native skin, fonts and images"
	return state

func close() -> void:
	if closed: return
	super.close()
	images.clear(); skin.clear(); pool.clear()
