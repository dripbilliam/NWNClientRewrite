extends Node
const Timing=preload("res://systems/native_render/frame_profile.gd")
# Local control fonts are independent of the Godot server NUI skin.
# The Alloy client still has local tools such as the entity inspector.
signal fonts_ready
const Assets=preload("res://systems/native_data/asset_service.gd")
var assets
var catalog
var fonts: Dictionary={}
var font_hashes: Dictionary={}
var jobs: Dictionary={}
var waiting: Array=[]
var done:=false
var closed:=false
var announced:=false
var stats:={"fonts":0,"images":0,"cache_hits":0,"worker_threads":[],"worker_ms":0.0,"errors":[],"native_only":true,"full_ui_migration":false}
func configure(source,cache_path: String) -> void:
	catalog=source; assets=Assets.new(); add_child(assets); assets.maximum_workers=2; assets.configure(catalog); assets.cache_directory=cache_path; assets.completed.connect(prepared)
	_queue_resources()

func _queue_resources() -> void:
	_queue_font("fnt_default")
	_queue_font("fnt_maintext")

func _queue_font(name: String) -> void:
	waiting.append({"kind":"font","name":name,"type":2074,"decoder":"font-v1"})

func prepared(id: int,result: Dictionary) -> void:
	if closed or not jobs.has(id): return
	var job: Dictionary=jobs[id]; jobs.erase(id)
	stats.worker_ms+=float(result.worker_ms)
	if not stats.worker_threads.has(int(result.thread)): stats.worker_threads.append(int(result.thread))
	if result.get("cache_hit",false): stats.cache_hits+=1
	if not str(result.error).is_empty(): stats.errors.append({"resource":job.name,"reason":result.error}); return
	_publish(job,result)
	if not announced and fonts.has("fnt_default") and fonts.has("fnt_maintext"): announced=true; fonts_ready.emit()

func _publish(job: Dictionary,result: Dictionary) -> void:
	var font: FontFile
	if font_hashes.has(str(result.sha256)): font=font_hashes[str(result.sha256)]
	else:
		font=FontFile.new(); font.data=result.value.data; font.multichannel_signed_distance_field=false; font.allow_system_fallback=false; font.generate_mipmaps=false
		font_hashes[str(result.sha256)]=font
	fonts[str(job.name)]=font; stats.fonts+=1

func _process(_delta: float) -> void:
	var began:=Timing.begin()
	_profile_process(_delta)
	Timing.finish("callback_fonts",began)
func _profile_process(_delta: float) -> void:
	if closed or done: return
	while not waiting.is_empty() and assets.pending.size()+assets.running.size()<assets.maximum_pending:
		var job: Dictionary=waiting.pop_front(); var id: int=assets.request(str(job.name),int(job.type),str(job.decoder))
		if id<0: stats.errors.append({"resource":job.name,"reason":assets.failure})
		else: jobs[id]=job
	if waiting.is_empty() and jobs.is_empty(): done=true
func theme() -> Theme:
	var result:=Theme.new()
	if fonts.has("fnt_maintext"):
		result.default_font=fonts.fnt_maintext; result.default_font_size=17
		for name in ["normal_font","bold_font","italics_font","bold_italics_font","mono_font"]: result.set_font(name,"RichTextLabel",fonts.fnt_maintext)
	if fonts.has("fnt_default"):
		for kind in ["Button","OptionButton","PopupMenu"]: result.set_font("font",kind,fonts.get("fnt_maintext",fonts.fnt_default))
	return result

func snapshot() -> Dictionary:
	var state:=stats.duplicate(true); state.merge({"done":done,"pending":waiting.size()+jobs.size(),"fonts_ready":announced,"scope":"Local control fonts"}); return state

func close() -> void:
	if closed: return
	closed=true
	if is_instance_valid(assets): assets.close()
	fonts.clear(); font_hashes.clear(); waiting.clear(); jobs.clear(); catalog=null
func _exit_tree() -> void: close()
