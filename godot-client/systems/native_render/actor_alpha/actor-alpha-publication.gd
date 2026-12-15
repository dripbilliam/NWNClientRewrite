extends RefCounted
const NativeLightPolicy=preload("res://systems/native_render/native_light_policy.gd")
static func compose(part_alpha: float,global_alpha: float,count: int) -> float:
	# Float32 source words multiply/round at each native MULSS boundary.
	var word:=PackedFloat32Array([part_alpha])
	for index in count:word[0]=word[0]*global_alpha
	return word[0]
static func refresh(material, previous_generation: int = -1, previous_effect_rgb: int = -1) -> void:
	if material.actor_publishing:material.actor_again=true;return
	material.actor_publishing=true
	while true:
		material.actor_again=false
		var context=material.actor_alpha_context
		if context==null or context.closed:break
		var generation: int=context.revision;var local_revision: int=material.actor_revision
		var color: Color=material.actor_part_color
		var vector: Vector3=context.selected_vector
		# Slot 3 can change only the tint and self-illumination. The preceding
		# publication certifies this shader's opacity and all authored inputs.
		if previous_effect_rgb >= 0 and generation == previous_effect_rgb + 1 \
				and material.actor_published_generation == previous_effect_rgb \
				and material.shader != null and material.shader == material.actor_published_shader \
				and material.albedo_revision == material.actor_published_albedo_revision \
				and not material.uses_godot_surface() and material.selection_outline_color == null \
				and material.selection_hull_pass == null and material.emission_enabled \
				and material.emission == material.actor_part_emission:
			previous_effect_rgb = -1
			var alpha: float = material.albedo_color.a
			var diffuse := Color(color.r * vector.x, color.g * vector.y, color.b * vector.z, alpha)
			var raw: Color = material.actor_part_emission.linear_to_srgb()
			var addition: Vector3 = context.selected_emission
			var sum := Color(raw.r + addition.x, raw.g + addition.y, raw.b + addition.z)
			var albedo_revision: int = material.albedo_revision + 1
			material._albedo_color = diffuse
			material.albedo_revision = albedo_revision
			material.set_shader_parameter(&"native_diffuse", NativeLightPolicy.linear_color(diffuse))
			material.set_shader_parameter(&"native_emission", NativeLightPolicy.linear_color(sum))
			if material.actor_alpha_endpoint != null:
				material.actor_alpha_endpoint.publish(material,
					context.presentation_draw_enabled and context.alpha > 0.0 and alpha > 0.0)
			if changed(material,context,generation,local_revision): continue
			material.actor_published_generation = generation
			material.actor_published_albedo_revision = albedo_revision
			break
		previous_effect_rgb = -1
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
static func copy_storage(source: Material,target: Material) -> void:
	# Preserve shader/TXI/render state and share immutable texture/shader inputs.
	# The target Material is new and never enters ResourcePool.materials.
	var batched: bool=target.has_method("begin_actor_storage_copy") and target.begin_actor_storage_copy(source)
	var reflected:=source.get_property_list()
	var copied:=false
	if batched and ClassDB.class_exists(&"NwnHighlightGeometry") and ClassDB.class_has_method(&"NwnHighlightGeometry",&"copy_actor_material_storage"):
		copied=ClassDB.class_call_static(&"NwnHighlightGeometry",&"copy_actor_material_storage",source,target,reflected)
	if not copied:
		for property in reflected:
			var name:=str(property.name)
			if (int(property.usage)&PROPERTY_USAGE_STORAGE)==0 or name in ["script","resource_path","resource_name"] or name.begins_with("actor_"):continue
			target.set(name,source.get(name))
	if batched:target.finish_actor_storage_copy()
