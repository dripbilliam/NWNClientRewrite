extends SceneTree

const Assets := preload("res://systems/native_data/asset_service.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const Prework := preload("res://systems/native_data/prework_store.gd")
const Pool := preload("res://systems/native_render/resource_pool.gd")
const FrameView := preload("res://systems/native_render/native_texture_frame_view.gd")
const Cache := preload("res://systems/native_data/prepared_cache.gd")
const Target := "tcm02_wtfall01"

var checks := 0
var failures: Array[String] = []
var results: Dictionary = {}
var observations: Dictionary = {}

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:failures.append(label)

func contains_token(bytes: PackedByteArray, token: PackedByteArray) -> bool:
	var position := bytes.find(token[0])
	while position>=0 and position<=bytes.size()-token.size():
		if bytes.slice(position,position+token.size())==token:return true
		position=bytes.find(token[0],position+1)
	return false

func locate_original_model(catalog: Catalog) -> String:
	var names := catalog.resource_names(2002).filter(func(name):return name.begins_with("tcm02"))
	names.sort()
	for name: String in names:
		if contains_token(catalog.get_resource(name,2002),Target.to_ascii_buffer()):
			return name
	return ""

func request_model(assets, name: String, options: Dictionary) -> Dictionary:
	var request: int=assets.request(name,2002,"static-model",options)
	if request<0:return {"error":assets.failure}
	var deadline := Time.get_ticks_msec()+20000
	while not results.has(request) and Time.get_ticks_msec()<deadline:
		await process_frame
	return results.get(request,{"error":"Local installed worker did not complete"})

func texture_from(placement, animated: bool) -> Texture2D:
	for mesh: MeshInstance3D in placement.meshes:
		var material=mesh.material_override
		if material==null:continue
		var texture: Texture2D=material.albedo_texture
		if texture!=null and (texture is FrameView)==animated and texture.get_width()==128:
			if animated or texture.get_height()==1024:return texture
	return null

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=3:
		quit(2)
		return
	var catalog:=Catalog.new()
	check(catalog.mount_install(args[0]),"Mount the ordered installed original catalog")
	var assets:=Assets.new()
	root.add_child(assets)
	assets.configure(catalog)
	assets.cache_directory=args[2]
	assets.prework_read=false
	assets.maximum_workers=1
	assets.completed.connect(func(id,result):results[id]=result)
	var model:=locate_original_model(catalog)
	check(not model.is_empty(),"Find an installed model referencing the original waterfall")
	if not model.is_empty():await verify_installed(catalog,assets,model,args[2])
	assets.close()
	assets.free()
	var report:={"checks":checks,"failures":failures,"observations":observations,"server_connections":0,"graphical":false}
	var file:=FileAccess.open(args[1],FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify(report,"	"))
		file.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)

func verify_installed(catalog: Catalog,assets,model: String,cache_directory: String) -> void:
	var ordinary:=await request_model(assets,model,{})
	var controlled:=await request_model(assets,model,{"stock_texture_controllers":true})
	check(ordinary.error.is_empty() and ordinary.get("textures",{}).has(Target),"Usual worker supplies the original plain atlas: "+str(ordinary.error))
	check(controlled.error.is_empty() and controlled.get("textures",{}).has(Target),"Opt-in worker resolves the same original model: "+str(controlled.error))
	if not ordinary.error.is_empty() or not controlled.error.is_empty() or not ordinary.get("textures",{}).has(Target) or not controlled.get("textures",{}).has(Target):return
	var plain: Dictionary=ordinary.textures[Target]
	var record: Dictionary=controlled.textures[Target]
	check(record.get("stock_texture_controller",{}).get("controller",{}).get("kind")=="cycle" and plain.sha256==record.sha256,"Track named authored controller separately from the raster identity")
	check(not plain.has("stock_texture_controller"),"Normal requests keep the existing static atlas")
	if not record.has("stock_texture_controller_identity"):return
	var pool:=Pool.new()
	pool.native_lighting=true
	var ordinary_template=pool.model_template(ordinary)
	var active_template=pool.model_template(controlled)
	check(ordinary_template!=null and active_template!=null and ordinary_template!=active_template,"Real template cache splits only controlled source")
	if ordinary_template==null or active_template==null:return
	var baseline=ordinary_template.create()
	var first=active_template.create()
	var second=active_template.create()
	root.add_child(baseline)
	root.add_child(first)
	root.add_child(second)
	var baseline_texture:=texture_from(baseline,false)
	var selected:=texture_from(first,true) as FrameView
	var shared:=texture_from(second,true)
	check(baseline_texture!=null and selected!=null and selected==shared,"Two actual enhanced-renderer model placements share one cycle sampler")
	if selected!=null:
		var rid:=selected.get_rid()
		var first_hash:=Cache.digest(selected.get_image().get_data())
		await process_frame
		check(selected.selected_frame()==0,"An ordinary SceneTree frame does not invent a native texture bind")
		check(not pool.submit_stock_texture_bind(rid,1,1.0,false) and not pool.submit_stock_texture_bind(rid,1,1.0,true,true),"Global and null-texture bind gates")
		pool.set_stock_texture_bind_enabled(rid,false,false)
		check(pool.submit_stock_texture_bind(rid,1,1.0,true) and selected.selected_frame()==1,"Global-off ignores changes to the resource's local enable")
		check(not pool.submit_stock_texture_bind(rid,1,1.0,true) and pool.texture(record)==selected,"Repeated same-frame material demand uses the same unadvanced clock")
		check(selected.get_rid()==rid and Cache.digest(selected.get_image().get_data())!=first_hash,"Renderer-facing Texture2D identity remains stable while its view selects different original bytes")
		pool.set_stock_texture_bind_enabled(rid,false,true)
		check(not pool.submit_stock_texture_bind(rid,2,1.0,true) and selected.selected_frame()==1,"Material-owned local gate freezes frame selection")
		pool.set_stock_texture_bind_enabled(rid,true,true)
		check(pool.submit_stock_texture_bind(rid,2,1.0,true) and selected.selected_frame()==2,"Same source resumes its existing frame")
		var alternate := record.duplicate(true)
		alternate.stock_texture_controller.controller.fps=5.0
		alternate.stock_texture_controller_identity=Cache.digest(var_to_bytes([record.stock_texture_controller_identity,5.0]))
		var other:=pool.texture(alternate) as FrameView
		check(other!=null and other!=selected and other.selected_frame()==0,"Same raster with a replacement TXI identity owns a new clock")
		var replacement:=controlled.duplicate()
		replacement.textures=controlled.textures.duplicate()
		replacement.textures[Target]=alternate
		check(pool.model_template(replacement)!=active_template,"Changed standalone TXI cannot reuse the old normal model template")
		pool.clear()
		check(not pool.submit_stock_texture_bind(rid,3,1.0,true),"Retired pool rejects a bind from an old placement")
		observations={"model":model,"raster":Target,"tile_cell":str(selected.get_size()),"selected":selected.selected_frame(),"ordinary_raster_sha256":plain.sha256}
	var reader:=Prework.Inputs.new(catalog)
	var source_job:={"cache_directory":cache_directory,"decoder_store":null}
	var rasterless: Dictionary=assets.stock_model_texture_source(reader,source_job,"shinywaterarturo")
	check(rasterless.get("profile",{}).get("controller",{}).get("kind")=="arturo" and rasterless.has("reason") and not rasterless.has("raster"),"Rasterless original Arturo is explicitly deferred without substituting invented pixels")
	var sources: Array=reader.snapshot()
	check(sources.any(func(row):return row.operation=="bytes" and row.type==2022),"Revalidated prework records the authorized TXI bytes")
	baseline.free()
	first.free()
	second.free()
