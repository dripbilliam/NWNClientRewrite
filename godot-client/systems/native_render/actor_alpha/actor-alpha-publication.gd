extends RefCounted
const NativeLightPolicy=preload("res://systems/native_render/native_light_policy.gd")
static func compose(part_alpha: float,global_alpha: float,count: int) -> float:
	# Float32 source words multiply/round at each native MULSS boundary.
	var word:=PackedFloat32Array([part_alpha])
	for index in count:word[0]=word[0]*global_alpha
	return word[0]
static func refresh(material, previous_generation: int = -1) -> void:
	if material.actor_publishing:material.actor_again=true;return
	material.actor_publishing=true
	while true:
		material.actor_again=false
		var context=material.actor_alpha_context
		if context==null or context.closed:break
		var generation: int=context.revision;var local_revision: int=material.actor_revision
		var color: Color=material.actor_part_color
		var vector: Vector3=context.selected_vector
		var alpha:=compose(color.a,context.alpha,context.multiplications)
		# Native GetIsOpaque tests Part and Gob alpha independently. A Part .5
		# with global2 remains blended even though its product equals1.
		var blend: bool=material.actor_part_blended or color.a<1.0 or context.colour_shift_active and context.alpha<1.0
		var default_transparency: int=material.actor_base_transparency
		if not material is StandardMaterial3D and material.garment_blend=="normal":
			blend=material.garment_authored_transparency or color.a<1.0 or (context.multiplications>0 and context.alpha<1.0)
			default_transparency=BaseMaterial3D.TRANSPARENCY_DISABLED
		# Disclosure changes only the final composed opacity and its render state.
		if context.disclosure_opacity != 1.0:
			alpha *= context.disclosure_opacity
			blend = true
		var draw: bool = context.presentation_draw_enabled and context.alpha > 0.0 and alpha > 0.0
		var enhanced := not material is StandardMaterial3D
		var albedo_revision: int = material.albedo_revision if enhanced else -1
		var transparency: int = BaseMaterial3D.TRANSPARENCY_ALPHA if blend else default_transparency
		# A contiguous alpha-only revision can retain the completed diffuse,
		# emission and render state for this specific ordinary shader.
		var opacity_only: bool = previous_generation >= 0 and enhanced \
			and generation == previous_generation + 1 and material.actor_published_generation == previous_generation \
			and material.shader != null and material.shader == material.actor_published_shader \
			and albedo_revision == material.actor_published_albedo_revision \
			and not material.uses_godot_surface() and material.transparency == transparency \
			and context.selected_emission == Vector3.ZERO and material.emission == material.actor_part_emission \
			and material.emission_enabled == material.actor_part_emission_enabled
		previous_generation = -1
		if opacity_only:
			material.publish_native_opacity(alpha)
			if changed(material,context,generation,local_revision): continue
		else:
			var addition: Vector3 = context.selected_emission
			var outlined := false
			if context.selection_style_mode != 0 or (enhanced and material.selection_outline_color != null):
				var style: int = context.selection_style()
				if enhanced and (style == 1 or material.selection_outline_color != null):
					outlined = material.set_selection_outline(vector if style == 1 else null)
					if changed(material,context,generation,local_revision):continue
				if outlined:
					context.selection_outline_drawn = true
					vector = Vector3.ONE
					addition = Vector3.ZERO
				elif style == 2:
					# Give the retained halo precedence over broad model tint.
					vector = Vector3.ONE.lerp(vector, 0.25)
					addition *= 0.25
			material.albedo_color=Color(color.r*vector.x,color.g*vector.y,color.b*vector.z,alpha)
			# Certify this write alone. Later synchronous writes must make the
			# next fade step restore the complete authored tint.
			albedo_revision += 1
			if changed(material,context,generation,local_revision):continue
			var emission_enabled: bool = material.actor_part_emission_enabled or addition != Vector3.ZERO
			if material.emission_enabled != emission_enabled: material.emission_enabled = emission_enabled
			if changed(material,context,generation,local_revision):continue
			# RefreshHilite publishes the chosen vector twice: multiplicative diffuse
			# and additive selfillum. Preserve the Part input. Enhanced already uses
			# this inverse-transfer boundary in its ordinary emission setter; add in
			# that raw domain before its existing native light transfer, not after it.
			var emission: Color=material.actor_part_emission
			if addition==Vector3.ZERO:material.emission=emission
			else:
				var raw:=emission.linear_to_srgb()
				var sum:=Color(raw.r+addition.x,raw.g+addition.y,raw.b+addition.z)
				if material is StandardMaterial3D:material.emission=sum.srgb_to_linear()
				else:
					# The native setter and the composed colour target the same uniform.
					# The Godot surface still needs its separate authored emission.
					if material.uses_godot_surface() or material.emission!=emission:
						material.emission=emission
					if changed(material,context,generation,local_revision):continue
					material.set_shader_parameter("native_emission",NativeLightPolicy.linear_color(sum))
			if changed(material,context,generation,local_revision):continue
			if material.transparency != transparency: material.transparency = transparency
			if changed(material,context,generation,local_revision):continue
			if enhanced and (outlined or material.selection_hull_pass != null):
				material.update_selection_hull(context.selection_outline_hulls,
					context.selection_outline_channel() if outlined else -1, alpha, draw)
				if changed(material,context,generation,local_revision):continue
			if material is StandardMaterial3D:
				var depth: int = BaseMaterial3D.DEPTH_DRAW_DISABLED if blend else material.actor_base_depth_draw
				if material.depth_draw_mode != depth: material.depth_draw_mode = depth
			if changed(material,context,generation,local_revision):continue
		if material.actor_alpha_endpoint!=null:material.actor_alpha_endpoint.publish(material,draw)
		if changed(material,context,generation,local_revision):continue
		material.actor_published_generation=generation
		if enhanced:
			material.actor_published_shader = material.shader
			material.actor_published_albedo_revision = albedo_revision
		break
	material.actor_publishing=false
static func changed(material,context,generation: int,local_revision: int) -> bool:
	return material.actor_again or material.actor_revision!=local_revision or material.actor_alpha_context!=context or context.revision!=generation

# Stock parts often share a shader. Keep a single layout, without retaining
# the actor, source material or any of its uniform and metadata values.
static var _last_layout: Dictionary = {}

static func _uniforms_ready(source: ShaderMaterial, uniforms: Array) -> bool:
	for item: Dictionary in uniforms:
		var current: Variant = source.get_shader_parameter(item.key)
		if typeof(current) != item.type:
			return false
		if item.type == TYPE_OBJECT and (not is_instance_valid(current) or not current.is_class(item.hint)):
			return false
	return true

static func _stock_layout(source: ShaderMaterial) -> Dictionary:
	var program: Shader = source.shader
	if program == null:
		return {}
	var metadata := source.get_meta_list()
	var prior := _last_layout
	if not prior.is_empty() and prior.program.get_ref() == program \
			and prior.code == program.code and prior.metadata == metadata:
		# Godot initializes missing defaults and repairs incompatible uniforms
		# during reflection. Each new material must still get that side effect.
		if not _uniforms_ready(source, prior.uniforms):
			source.get_property_list()
		return prior
	var reflected := source.get_property_list()
	var names: Array[StringName] = []
	var uniforms: Array[Dictionary] = []
	for property in reflected:
		var name: StringName = property.name
		if name.begins_with("shader_parameter/"):
			uniforms.append({
				"key": StringName(String(name).trim_prefix("shader_parameter/")),
				"type": property.type, "hint": property.hint_string
			})
		if (int(property.usage) & PROPERTY_USAGE_STORAGE) == 0 or name in [&"script", &"resource_path", &"resource_name"] or name.begins_with("actor_"):
			continue
		names.append(name)
	# A setter may trigger a nested copy. Leave the outer copy's entry intact.
	var layout := {
		"program": weakref(program), "code": program.code, "metadata": metadata,
		"properties": reflected, "names": names, "uniforms": uniforms
	}
	_last_layout = layout
	return layout

static func copy_storage(source: Material,target: Material, stock_script: bool = false) -> void:
	# Preserve shader/TXI/render state and share immutable texture/shader inputs.
	# The target Material is new and never enters ResourcePool.materials.
	var batched: bool=target.has_method("begin_actor_storage_copy") and target.begin_actor_storage_copy(source)
	var layout: Dictionary = _stock_layout(source as ShaderMaterial) if batched and stock_script else {}
	var reflected: Array[Dictionary] = layout.properties if not layout.is_empty() else source.get_property_list()
	var copied:=false
	if batched and ClassDB.class_exists(&"NwnHighlightGeometry") and ClassDB.class_has_method(&"NwnHighlightGeometry",&"copy_actor_material_storage"):
		copied=ClassDB.class_call_static(&"NwnHighlightGeometry",&"copy_actor_material_storage",source,target,reflected)
	if not copied and not layout.is_empty():
		for name in layout.names:
			target.set(name,source.get(name))
	elif not copied:
		for property in reflected:
			var name:=str(property.name)
			if (int(property.usage)&PROPERTY_USAGE_STORAGE)==0 or name in ["script","resource_path","resource_name"] or name.begins_with("actor_"):continue
			target.set(name,source.get(name))
	if batched:target.finish_actor_storage_copy()
