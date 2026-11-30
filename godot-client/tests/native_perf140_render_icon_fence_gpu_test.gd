extends SceneTree
# Root schedules this graphical fixture. It never connects to a server and
# uses only the sealed original GUI corpus. A Safe run records references;
# later runs compare every actual raster/bound against that exact reference.
const Icons = preload("res://systems/native_item_icons.gd")
const Recorded = preload("res://systems/native_data/recorded_catalog.gd")
const Cache = preload("res://systems/native_data/prepared_cache.gd")
const CASES = [["pb_but_inv", "up"], ["pnl_chat_prompt", ""], ["pb_but_map", "down"], ["but_chat_bar360", ""], ["pb_but_inv", "hilite"], ["but_chat_bar720", ""], ["edit_chat_left", ""], ["pb_but_map", "hilite"], ["edit_chat_main", ""], ["edit_chat_right", ""], ["ctl_btn_chatmode", "up"], ["pb_but_inv", "down"]]
var checks := 0
var failures: Array[String] = []
var report_path := ""
var reference_path := ""
var rows: Array = []
var enable_gpu_snapshot := false
var service_runs: Array = []
var canvas_runs: Array = []

class CanvasSample extends Node2D:
	var texture: Texture2D
	var commands_submitted := false
	func _draw() -> void:
		var size := texture.get_size()
		var cropped := Rect2(Vector2.ONE, size-Vector2(2,2))
		draw_texture(texture,Vector2.ZERO)
		draw_texture_rect(texture,Rect2(Vector2(size.x,0),size),false)
		draw_texture_rect_region(texture,Rect2(Vector2(size.x*2,0),cropped.size),cropped)
		commands_submitted = true

class CancelIcons extends Icons:
	var cancellations := 0
	var cancel_after_copy := false
	var fence_weak: WeakRef
	func draw_icon(job: Dictionary) -> void:
		super.draw_icon(job)
		if not cancel_after_copy and not pending_draw.is_empty():
			cancel_request()
	func frame_rendered() -> void:
		super.frame_rendered()
		if cancel_after_copy and not pending_gui_snapshots.is_empty():
			cancel_request()
	func cancel_request() -> void:
		cancellations += 1
		if render_fence != null:
			fence_weak = weakref(render_fence)
		close()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)

func _initialize() -> void:
	call_deferred("run")

func production_region(name: String) -> Rect2:
	# Exact NativeChatHud/NativeChatBackdrop callers: pnl_chat itself supplies
	# layout hooks and is not rasterized; prompt/panes have bounded crops.
	if name == "pnl_chat_prompt":
		return Rect2(0, -20, 2040, 23)
	if name in ["edit_chat_left", "edit_chat_right", "edit_chat_main"]:
		return Rect2(0, -10, 720 if name == "edit_chat_main" else 360, 2048)
	return Rect2()

func canvas_texture(texture: Texture2D, reused: bool) -> Dictionary:
	var size := Vector2i(texture.get_size())
	var supported := size.x>2 and size.y>2 and size.x<=256 and size.y<=256
	check(supported, "Canvas sample fits all three bounded draw regions")
	if not supported:
		return {}
	var view := SubViewport.new()
	view.transparent_bg = true
	view.size = Vector2i(size.x*3,size.y)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(view)
	var sample := CanvasSample.new()
	sample.texture = texture
	view.add_child(sample)
	var deadline := Time.get_ticks_msec()+3000
	while not sample.commands_submitted and Time.get_ticks_msec()<deadline:
		await process_frame
	check(sample.commands_submitted, "CanvasItem submitted all sample draw commands before viewport update")
	if not sample.commands_submitted:
		view.queue_free()
		return {}

	# The separate renderer defers global frame_post_draw, so a prior frame can
	# signal after UPDATE_ONCE was requested on this new viewport. The server
	# consumes that request only after drawing this exact viewport.
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	var viewport_rid := view.get_viewport_rid()
	deadline = Time.get_ticks_msec()+3000
	while RenderingServer.viewport_get_update_mode(viewport_rid)==RenderingServer.VIEWPORT_UPDATE_ONCE and Time.get_ticks_msec()<deadline:
		await process_frame
	var done := RenderingServer.viewport_get_update_mode(viewport_rid)==RenderingServer.VIEWPORT_UPDATE_DISABLED
	var draw_calls := RenderingServer.viewport_get_render_info(viewport_rid,RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS,RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
	check(done and draw_calls>0, "Actual Canvas viewport consumed its one-shot update and recorded draw calls")
	if not done or draw_calls<=0:
		view.queue_free()
		return {}
	var image := view.get_texture().get_image()
	view.queue_free()
	var row := {"model_reuse":reused,"regions":[],"draw_calls":draw_calls}
	if image==null or image.is_empty() or image.get_size()!=Vector2i(size.x*3,size.y):
		check(false, "Canvas viewport produced its expected RGBA footprint")
		return row
	image.convert(Image.FORMAT_RGBA8)
	for column in 3:
		var pixels := image.get_region(Rect2i(Vector2i(size.x*column,0),size)).get_data()
		var nonzero := 0
		for offset in range(3,pixels.size(),4):
			nonzero += int(pixels[offset]>0)
		check(nonzero>0, "Actual Canvas draw " + str(column) + " produced visible pixels")
		row.regions.append(Cache.digest(pixels))
	return row

func run() -> void:
	var corpus := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="):
			report_path = argument.trim_prefix("--report=")
		elif argument.begins_with("--catalog="):
			corpus = argument.trim_prefix("--catalog=")
		elif argument.begins_with("--reference="):
			reference_path = argument.trim_prefix("--reference=")
		elif argument == "--gpu-snapshot":
			enable_gpu_snapshot = true
	if report_path.is_empty() or corpus.is_empty() or FileAccess.file_exists(report_path) or DisplayServer.get_name() == "headless":
		quit(2)
		return
	var catalog := Recorded.new()
	check(catalog.mount(corpus), "Sealed original GUI corpus opens: " + catalog.failure)
	var corpus_sha := FileAccess.get_sha256(corpus.path_join("manifest.json"))
	check(corpus_sha == "1ef50ed518173a2f172f42a935252c0c3500319c2393286a5773f2de3b28e035", "Exact recorded original GUI corpus is used")
	var reference: Dictionary = {}
	var reference_canvas: Array = []
	if not reference_path.is_empty():
		var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(reference_path))
		check(saved is Dictionary and bool(saved.get("success", false)) and str(saved.get("catalog_sha256", "")) == corpus_sha, "Successful same-corpus reference is available")
		if saved is Dictionary:
			for row in saved.get("rasters", []):
				reference[str(row.id)] = row
			reference_canvas = saved.get("canvas",[])
	var held_nodes: Array = []
	for reuse in [false, true]:
		var owner := Icons.new()
		root.add_child(owner)
		owner.reuse_models_enabled = reuse
		owner.keep_model_textures_on_gpu = enable_gpu_snapshot
		owner.maximum_cached_models = 4
		owner.configure(catalog, "") # Deliberately no persistent finished-pixel path.
		owner.ui_assets = null # Keep the two model-reuse lanes independently cold.
		var completions: Dictionary = {}
		var completion_us: Dictionary = {}
		var start := Time.get_ticks_usec()
		owner.completed.connect(func(key: String, _texture: Texture2D, error: String):
			completions[key] = error
			completion_us[key] = Time.get_ticks_usec()-start)
		var requests: Array = []
		# Burst requests allow worker completions and heterogeneous viewport sizes
		# to interleave naturally. Comparisons are keyed by resource/state.
		for pair in CASES:
			check(catalog.has_resource(str(pair[0]), 2002), "Original GUI resource exists: " + str(pair[0]))
			requests.append({"name": pair[0], "clip": pair[1], "key": owner.request_model(str(pair[0]), str(pair[1]), {}, 0, "", [], production_region(str(pair[0])))})
		# Finish the burst before the fixture starts its explicit diagnostic
		# readbacks. Those waits are separate from the production readiness data.
		var deadline := Time.get_ticks_msec()+30000
		while completions.size() < CASES.size() and Time.get_ticks_msec() < deadline:
			await process_frame
		var service: Dictionary = owner.snapshot()
		service_runs.append({"model_reuse":reuse,"cpu_readbacks":int(service.get("cpu_readbacks",0)),"gpu_snapshots":int(service.get("gpu_snapshots",0)),"gpu_snapshot_fallbacks":int(service.get("gpu_snapshot_fallbacks",0)),"completion_us":completion_us})
		if enable_gpu_snapshot:
			check(service.get("gpu_snapshots",0)==CASES.size() and service.get("cpu_readbacks",0)==0, "All GUI models published from independent GPU copies")
		else:
			check(service.get("cpu_readbacks",0)==CASES.size(), "Control uses the original readback publication")
		var held_texture: Texture2D
		var held_sha := ""
		for request in requests:
			var id := ("reuse" if reuse else "transient") + ":" + str(request.name) + ":" + str(request.clip)
			if str(request.key).is_empty():
				check(false, "Original GUI request refused " + id)
				continue
			var texture: Texture2D = owner.textures.get(str(request.key))
			check(texture != null, "Actual GUI raster completes " + id + ": " + str(completions.get(str(request.key), "pending at deadline")))
			if texture == null:
				continue
			var image := texture.get_image()
			check(image != null and not image.is_empty(), "Actual nonempty GPU readback " + id)
			if image == null or image.is_empty():
				continue
			image.convert(Image.FORMAT_RGBA8)
			var row := {"id": id, "width": image.get_width(), "height": image.get_height(), "rgba_sha256": Cache.digest(image.get_data()), "bounds": JSON.stringify(owner.image_bounds[str(request.key)])}
			rows.append(row)
			check(texture.get_width()==row.width and texture.get_height()==row.height and texture.has_alpha(), "Canvas metadata preserves complete RGBA footprint " + id)
			if held_texture==null:
				held_texture=texture
				held_sha=row.rgba_sha256
			if not reference_path.is_empty():
				check(reference.has(id), "Reference has requested original state " + id)
				if reference.has(id):
					check(row.width == reference[id].width and row.height == reference[id].height and row.rgba_sha256 == reference[id].rgba_sha256 and row.bounds == reference[id].bounds, "Byte-exact original raster and bounds match reference " + id)
			var image_path := report_path.trim_suffix(".json") + ".%02d-" % rows.size() + str(request.name) + "-" + (str(request.clip) if not str(request.clip).is_empty() else "default") + ".png"
			check(image.save_png(image_path) == OK, "Independent raster artifact saved " + id)
		check(int(owner.stats.get("prework_hits", 0)) == 0, "No persistent finished pixels can mask this run")
		for model in owner.cached_models.values():
			held_nodes.append(weakref(model))
		owner.close()
		check(owner.cached_models.is_empty() and owner.assets.running.is_empty(), "Close drains active owner and cached GUI actors")
		owner.queue_free()
		await process_frame
		await process_frame
		if held_texture!=null:
			var after_close := held_texture.get_image()
			if after_close!=null and not after_close.is_empty():
				after_close.convert(Image.FORMAT_RGBA8)
			check(after_close!=null and not after_close.is_empty() and Cache.digest(after_close.get_data())==held_sha, "Held GUI image survives producer and viewport retirement")
			var canvas := await canvas_texture(held_texture,reuse)
			canvas_runs.append(canvas)
			if not reference_path.is_empty():
				var index := canvas_runs.size()-1
				check(index<reference_canvas.size() and canvas.get("regions",[])==reference_canvas[index].get("regions",[]) and canvas.get("model_reuse") == reference_canvas[index].get("model_reuse"), "Canvas draw, rectangle and cropped region match the same-mode control")
	check(held_nodes.all(func(value): return value.get_ref() == null), "All retained GUI actors retire")
	for iteration in 3:
		var cancelled := CancelIcons.new()
		root.add_child(cancelled)
		cancelled.cancel_after_copy = enable_gpu_snapshot and iteration==1
		cancelled.keep_model_textures_on_gpu = cancelled.cancel_after_copy
		cancelled.configure(catalog, "")
		cancelled.ui_assets = null
		cancelled.request_model("pb_but_inv", "up")
		var deadline := Time.get_ticks_msec() + 30000
		while not cancelled.closed and Time.get_ticks_msec() < deadline and cancelled.stats.errors.is_empty():
			await process_frame
		check(cancelled.closed and cancelled.cancellations == 1 and cancelled.pending_draw.is_empty() and cancelled.pending_gui_snapshots.is_empty(), "Cancel after viewport arm or ordered copy retires request " + str(iteration))
		check(cancelled.request_model("pb_but_map", "up").is_empty(), "Closed owner refuses another request")
		var weak_fence := cancelled.fence_weak
		cancelled.close()
		cancelled.queue_free()
		await process_frame
		await process_frame
		var drain_deadline := Time.get_ticks_msec() + 2000
		while weak_fence != null and weak_fence.get_ref() != null and Time.get_ticks_msec() < drain_deadline:
			await process_frame
		check(weak_fence == null or weak_fence.get_ref() == null, "Cancelled camera fence retires after queued renderer use")
	check(rows.size() == CASES.size() * 2, "Every requested original raster is represented")
	check(canvas_runs.size()==2, "Both model-reuse lanes exercised Canvas binding")
	var output := {"success": failures.is_empty(), "checks": checks, "failures": failures, "catalog_sha256": corpus_sha, "rasters": rows, "reference": reference_path, "gpu_snapshot":enable_gpu_snapshot,"service_runs":service_runs,"thread_model": ProjectSettings.get_setting("rendering/driver/threads/thread_model"), "main_on_render_thread": RenderingServer.is_on_render_thread(), "engine": Engine.get_version_info(), "server_connections": 0, "graphical": true, "scope": "Original GUI raster byte/bounds comparisons with unique in-memory-only caches, mixed viewport dimensions, model reuse and close/cancel lifecycle. No world FPS acceptance."}
	output.rendering_method = RenderingServer.get_current_rendering_method()
	output.rendering_driver = RenderingServer.get_current_rendering_driver_name()
	output.canvas = canvas_runs
	var writer := FileAccess.open(report_path, FileAccess.WRITE)
	writer.store_string(JSON.stringify(output, "\t"))
	writer.close()
	quit(0 if failures.is_empty() else 1)
