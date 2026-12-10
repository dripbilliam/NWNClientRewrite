extends Node
const Effect=preload("res://systems/native_render/native_gamma_effect.gd")
const Stack=preload("res://systems/native_render/camera_effects.gd")
const Post=preload("res://systems/native_render/native_postprocess.gd")
const Timing=preload("res://systems/native_render/frame_profile.gd")
var effect=Effect.new()
var camera: Camera3D
var settings_source: WeakRef
var gamma_before_stock_edit := NAN
var post_world: WeakRef
var post_area: WeakRef
var post_error:=""
var sharpen_profile_status := ""
var toon_profile_status := ""
var depth_of_field_profile_status := ""
var depth_of_field_inputs: Callable
var depth_of_field_optics: Dictionary = {}
var post_frames:=0
var post_peak_ms:=0.0
var post_total_ms:=0.0
func _init() -> void:process_priority=120;set_process(false)
func attach(next: Camera3D) -> void:
	if camera==next: return
	clear_postprocess()
	if is_instance_valid(camera): Stack.remove(camera,effect)
	camera=next
	if is_instance_valid(camera): Stack.install(camera,effect)
func set_gamma(value: float) -> void: effect.set_gamma(value)
func set_reduced_flashes(value: bool) -> void: effect.set_reduced_flashes(value)
func bind_settings(source: Node,preserve_override: bool=false) -> bool:
	if not is_instance_valid(source) or not source.has_signal("gamma_changed") or not Effect.valid_value(source.get("gamma_value")): return false
	unbind_settings(); settings_source=weakref(source)
	if not preserve_override: set_gamma(float(source.get("gamma_value")))
	source.connect("gamma_changed",set_gamma)
	if source.has_signal("stock_edit_started") and source.has_signal("stock_edit_finished"):
		source.connect("stock_edit_started", remember_stock_gamma)
		source.connect("stock_edit_finished", finish_stock_gamma)
	return true
func unbind_settings() -> void:
	var source=settings_source.get_ref() if settings_source!=null else null
	if is_instance_valid(source) and source.is_connected("gamma_changed",set_gamma): source.disconnect("gamma_changed",set_gamma)
	if is_instance_valid(source) and source.has_signal("stock_edit_started") and source.is_connected("stock_edit_started", remember_stock_gamma):
		source.disconnect("stock_edit_started", remember_stock_gamma)
		source.disconnect("stock_edit_finished", finish_stock_gamma)
	settings_source=null
	gamma_before_stock_edit = NAN
func remember_stock_gamma() -> void:
	# A launch override can differ from the saved preference until the user edits it.
	gamma_before_stock_edit = float(effect.snapshot().gamma)
func finish_stock_gamma(committed: bool) -> void:
	if not committed and is_finite(gamma_before_stock_edit) and float(effect.snapshot().gamma) != gamma_before_stock_edit:
		set_gamma(gamma_before_stock_edit)
	gamma_before_stock_edit = NAN
func clear_postprocess() -> void:
	effect.set_postprocess({});post_world=null;post_area=null;post_error="";sharpen_profile_status="";toon_profile_status="";set_process(false)
	depth_of_field_optics.clear()
	depth_of_field_profile_status = ""
func configure_postprocess(world: Node3D,area: Node,options: Dictionary) -> bool:
	if options.is_empty():clear_postprocess();return true
	if not is_instance_valid(world) or not is_instance_valid(area) or not is_instance_valid(camera) or not world.get_meta("native_surface_output",false) or not area.native_surface_output or not effect.postprocess_state().retail:
		post_error="Native postprocess requires its explicit world surface carrier";return false
	var source=world.get("catalog");var profile_error:=Post.profile(source)
	if not profile_error.is_empty():post_error=profile_error;return false
	options = supported_postprocess(options, source)
	# Validate actual generation/admission before replacing a working binding.
	var input: Dictionary=Post.capture(world,area,camera,(int(options.mask)&4)!=0)
	if input.has("error"):post_error=str(input.error);return false
	if not effect.set_postprocess(options):post_error="Invalid or unsupported native postprocess options";return false
	var selected: Dictionary=effect.postprocess_state()
	if not effect.publish_postprocess_frame(input.value,int(selected.revision)):clear_postprocess();post_error="Native postprocess input publication failed";return false
	post_world=weakref(world);post_area=weakref(area);post_error="";set_process(true)
	update_depth_of_field(options, source)
	publish_depth_of_field_frame()
	return true

func update_postprocess(options: Dictionary) -> bool:
	if post_world == null or post_area == null:
		return false
	var world = post_world.get_ref()
	if not is_instance_valid(world): return false
	options = supported_postprocess(options, world.get("catalog"))
	if not effect.set_postprocess(options): return false
	update_depth_of_field(options, world.get("catalog"))
	# Keep the validated area binding. A changed mask or scalar publishes a
	# current midpoint using the same owner as the next ordinary frame.
	_process(0.0)
	return post_world != null

func supported_postprocess(options: Dictionary, catalog) -> Dictionary:
	var requested := int(options.get("mask",0))
	var supported := requested
	if (requested&Post.SHARPEN_BIT)!=0:
		if sharpen_profile_status.is_empty():
			sharpen_profile_status = "verified" if Effect.Sharpen.profile_matches(catalog) else "unsupported shader profile"
		if sharpen_profile_status != "verified": supported &= ~Post.SHARPEN_BIT
	if (requested&Post.TOON_BIT)!=0:
		if toon_profile_status.is_empty():
			toon_profile_status = "verified" if Effect.Toon.profile_matches(catalog) else "unsupported shader profile"
		if toon_profile_status != "verified": supported &= ~Post.TOON_BIT
	if supported == requested: return options
	var selected := options.duplicate()
	selected.mask = supported
	return selected

func update_depth_of_field(options: Dictionary, catalog) -> void:
	var next: Dictionary = options.get("dof", {})
	if next.is_empty():
		if not depth_of_field_optics.is_empty():
			effect.publish_depth_of_field(PackedFloat32Array())
		depth_of_field_optics.clear()
		return
	if not depth_of_field_inputs.is_valid(): return
	if depth_of_field_profile_status.is_empty():
		depth_of_field_profile_status = "verified" if effect.configure_depth_of_field(catalog) else "unsupported shader profile"
	if depth_of_field_profile_status == "verified":
		depth_of_field_optics = next.duplicate()

func publish_depth_of_field_frame() -> void:
	if depth_of_field_optics.is_empty() or not depth_of_field_inputs.is_valid(): return
	effect.publish_depth_of_field(depth_of_field_inputs.call(depth_of_field_optics))

func _process(_delta: float) -> void:
	var world=post_world.get_ref() if post_world!=null else null;var area=post_area.get_ref() if post_area!=null else null
	if not is_instance_valid(world) or not is_instance_valid(area) or world.closed or world.retiring or not Post.SurfaceState.owns(world):
		clear_postprocess();return
	var selected: Dictionary=effect.postprocess_state()
	if selected.options.is_empty():set_process(false);return
	publish_depth_of_field_frame()
	var mask := int(selected.options.mask)
	if (mask&(4|Post.SHARPEN_BIT))==0:return
	var began:=Time.get_ticks_usec();var input: Dictionary=Post.capture(world,area,camera,(mask&4)!=0)
	if input.has("error"):post_error=str(input.error);return
	if effect.publish_postprocess_frame(input.value,int(selected.revision)):post_frames+=1;post_error=""
	var elapsed:=(Time.get_ticks_usec()-began)/1000.0;post_peak_ms=maxf(post_peak_ms,elapsed);post_total_ms+=elapsed;Timing.record("callback_postprocess_state",elapsed)
func snapshot() -> Dictionary:
	var result: Dictionary=effect.snapshot();result.scene_inputs={"frames":post_frames,"total_ms":post_total_ms,"peak_ms":post_peak_ms,"error":post_error,"bound":post_world!=null}
	if not sharpen_profile_status.is_empty(): result.scene_inputs.sharpen_profile = sharpen_profile_status
	if not toon_profile_status.is_empty(): result.scene_inputs.toon_profile = toon_profile_status
	if not depth_of_field_profile_status.is_empty(): result.scene_inputs.depth_of_field_profile = depth_of_field_profile_status
	result.settings_bound=settings_source!=null and is_instance_valid(settings_source.get_ref());return result
func _exit_tree() -> void:
	unbind_settings(); attach(null); effect.close()
