extends "res://systems/native_render/native_model_material.gd"
const Publication=preload("res://systems/native_render/actor_alpha/actor-alpha-publication.gd")
const AlphaState=preload("res://systems/native_render/actor_alpha/actor-alpha-state.gd")
const AlphaEndpoint=preload("res://systems/native_render/actor_alpha/actor-alpha-endpoint.gd")
const OutlineHull=preload("res://systems/native_render/highlighting/selection_outline_hull.gd")
@export var actor_alpha_context: AlphaState:
	set(value):
		if actor_alpha_context!=null:
			clear_selection_hull()
			actor_alpha_context.unregister_material(self)
		actor_alpha_context=value
		actor_published_generation=-1
		if value!=null:value.register_material(self)
@export var actor_alpha_endpoint: Resource
@export var actor_part_color:=Color.WHITE
@export var actor_part_emission:=Color.BLACK
@export var actor_part_emission_enabled:=false
@export var actor_part_blended:=false
@export var actor_base_transparency:=BaseMaterial3D.TRANSPARENCY_DISABLED
@export var actor_base_depth_draw:=BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
var actor_revision:=0
var actor_publishing:=false
var actor_again:=false
var actor_published_generation:=-1
var actor_published_shader: Shader
var actor_published_albedo_revision := -1
var selection_outline_color: Variant
var _selection_outline_bound := false
var selection_hull_pass: ShaderMaterial
var _selection_hull_budget: OutlineHull
func publish_actor_part_pose(color_value: Color,emission_value: Color,blended: bool) -> void:
	if garment_blend=="normal": blended=garment_authored_transparency or color_value.a<1.0
	var context:=actor_alpha_context
	# A held highlight changes the Gob inputs once. An identical authored
	# pose cannot change the committed diffuse, self-illumination or alpha.
	if not actor_publishing and context!=null and not context.plain and not context.closed \
			and actor_published_generation==context.revision and actor_published_albedo_revision==albedo_revision \
			and actor_part_color==color_value \
			and actor_part_emission==emission_value and actor_part_blended==blended:
		return
	actor_published_generation=-1
	actor_part_color=color_value;actor_part_emission=emission_value;actor_part_emission_enabled=emission_value.r!=0 or emission_value.g!=0 or emission_value.b!=0;actor_part_blended=blended;actor_revision+=1
	if not actor_publishing and context!=null and context.plain and not context.closed:
		actor_publishing=true;actor_again=false
		var generation:=context.revision;var local_revision:=actor_revision
		# Preserve the existing enhanced material setter sequence on the ordinary
		# path; the full compositor is only needed after a sparse actor change.
		super.publish_native_pose(color_value,emission_value,blended or color_value.a<1)
		if actor_alpha_context==context and context.revision==generation and actor_revision==local_revision and not actor_again and actor_alpha_endpoint!=null:actor_alpha_endpoint.publish(self,color_value.a>0)
		actor_publishing=false
		if actor_alpha_context!=context or context.revision!=generation or actor_revision!=local_revision or actor_again:refresh_actor_alpha()
		return
	refresh_actor_alpha()
func publish_native_pose(color_value: Color,emission_value: Color,blended: bool) -> void:
	publish_actor_part_pose(color_value,emission_value,blended)
func begin_actor_storage_copy(source: Material) -> bool:
	# A fully detached plain enhanced target has no published shader inputs
	# yet. Stateful, reflected and garment programs keep their current copy.
	if _configuring_shader or source.shader==null:
		return false
	if not source._stock_vertex_light.is_empty() or not source._stock_normal.is_empty() or source._stock_legacy_actor_lights!=null:
		return false
	if source.uses_godot_surface() or source.named_reflection():
		return false
	_configuring_shader=true
	return true

func finish_actor_storage_copy() -> void:
	_configuring_shader=false
	refresh_shader()

func writes_actor_translucent_depth() -> bool:
	return true

func refresh_shader() -> void:
	actor_published_generation=-1
	super.refresh_shader()
func set_selection_outline(value: Variant) -> bool:
	if selection_outline_color == value: return _selection_outline_bound
	var changed_variant := (selection_outline_color == null) != (value == null)
	selection_outline_color = value
	if value == null: clear_selection_hull()
	if changed_variant:
		refresh_shader()
	elif _selection_outline_bound:
		_publish_selection_outline()
	return _selection_outline_bound

func _publish_selection_outline() -> void:
	set_shader_parameter("nwn_selection_rim_color", Policy.linear_vector(selection_outline_color))
	if selection_hull_pass != null: _publish_hull_color()

func _publish_hull_color() -> void:
	selection_hull_pass.set_shader_parameter("outline_color", Policy.linear_vector(selection_outline_color))
	selection_hull_pass.set_shader_parameter("outline_display_color", selection_outline_color)

func update_selection_hull(budget: OutlineHull, channel: int, alpha: float, draw: bool) -> void:
	if budget == null or channel < 1 or not draw or alpha != 1.0 or not _selection_outline_bound \
			or transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or scissor or programmed_two_sided \
			or not garment_blend.is_empty() or uses_godot_surface() or stock_keyhole_terrain \
			or _stock_legacy_actor_palette != null or not _stock_vertex_light.is_empty() \
			or (next_pass != null and next_pass != selection_hull_pass):
		clear_selection_hull()
		return
	var endpoint := actor_alpha_endpoint
	var mesh: MeshInstance3D = endpoint.mesh.get_ref() if endpoint != null and endpoint.mesh != null else null
	if not is_instance_valid(mesh) or mesh.is_queued_for_deletion() or mesh.get_instance_id() != endpoint.mesh_id \
			or mesh.material_override != self or mesh.material_overlay != null:
		clear_selection_hull()
		return
	var geometry := mesh.mesh as ArrayMesh
	if geometry == null or geometry.get_surface_count() != 1 \
			or geometry.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES \
			or (geometry.surface_get_format(0) & Mesh.ARRAY_FORMAT_NORMAL) == 0:
		clear_selection_hull()
		return
	if _selection_hull_budget != budget: clear_selection_hull()
	if not budget.admit(self, channel, geometry.surface_get_array_len(0)):
		clear_selection_hull()
		return
	if selection_hull_pass != null: return
	_selection_hull_budget = budget
	selection_hull_pass = ShaderMaterial.new()
	selection_hull_pass.shader = OutlineHull.program(native_surface_output, native_tile_fog_enabled)
	selection_hull_pass.render_priority = -1
	selection_hull_pass.set_shader_parameter("outline_center", geometry.get_aabb().get_center())
	if native_surface_output:
		selection_hull_pass.set_meta("native_surface_output", true)
		selection_hull_pass.set_shader_parameter("native_world_fog", native_world_fog)
		if not native_world_fog:
			for uniform_name in ["native_surface_fog_color", "native_surface_fog_params", "native_surface_fog_range"]:
				var value: Variant = get_shader_parameter(uniform_name)
				if value != null: selection_hull_pass.set_shader_parameter(uniform_name, value)
	_publish_hull_color()
	next_pass = selection_hull_pass

func clear_selection_hull() -> void:
	if selection_hull_pass == null: return
	var pass_owner := selection_hull_pass
	selection_hull_pass = null
	if _selection_hull_budget != null:
		_selection_hull_budget.release(self)
		_selection_hull_budget = null
	# An unrelated pass can replace this one between publications.
	if next_pass == pass_owner: next_pass = null

func _assign_cached_shader(key: String, cache_hit: bool) -> void:
	if selection_outline_color == null:
		_selection_outline_bound = false
		super._assign_cached_shader(key, cache_hit)
		return
	var selection_key := key + "|selection-outline"
	var cached := shaders.has(selection_key)
	var program := selection_outline_shader(key, selection_key)
	_selection_outline_bound = program != shaders[key]
	super._assign_cached_shader(selection_key if _selection_outline_bound else key,
		cached if _selection_outline_bound else cache_hit)
	if _selection_outline_bound: _publish_selection_outline()

func prepare_actor_opacity_run(context: AlphaState, previous_generation: int, desired_draw: bool) -> float:
	if actor_alpha_context != context or actor_publishing or actor_published_generation != previous_generation \
			or shader == null or shader != actor_published_shader \
			or actor_published_albedo_revision != albedo_revision or uses_godot_surface() \
			or emission != actor_part_emission \
			or emission_enabled != actor_part_emission_enabled: return -1.0
	var part := actor_part_color.a
	if not is_finite(part) or part < 0.000001 or part > 1.0: return -1.0
	var endpoint := actor_alpha_endpoint
	if endpoint == null or endpoint.get_script() != AlphaEndpoint or endpoint.closed: return -1.0
	var mesh: MeshInstance3D = endpoint.mesh.get_ref() if endpoint.mesh != null else null
	if not is_instance_valid(mesh) or mesh.is_queued_for_deletion() or mesh.get_instance_id() != endpoint.mesh_id \
			or mesh.material_override != self or mesh.visible != desired_draw: return -1.0
	return part

func commit_actor_opacity_run(value: float, generation: int) -> void:
	# The native batch already updated ShaderMaterial’s own uniform cache.
	_albedo_color.a = value
	actor_published_generation = generation
	actor_alpha_endpoint.publications += 1

func refresh_actor_alpha() -> void:Publication.refresh(self)
func refresh_actor_opacity(previous_generation: int) -> void:
	Publication.refresh(self, previous_generation)

func refresh_actor_effect_rgb(previous_generation: int) -> void:
	Publication.refresh(self, -1, previous_generation)
