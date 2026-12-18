extends RefCounted
## Time just the preparation of the verified DensePerf prop stream. No live
## submission, simulation, readback or render-thread work enters the timer.
const Renderer = preload("res://tools/custom-renderer/admitted_world.gd")
const Layout = preload("res://tools/custom-renderer/admitted_props.gd")

static func _prepare(renderer: Renderer, nodes: Array[MeshInstance3D]) -> Dictionary:
	renderer.counts = {"draws": 0, "surfaces": 0, "skinned": 0}
	var updates := {}
	renderer._prepare(updates, 1, nodes, renderer._prop_cache)
	return updates.get(1, {})

static func _logical(layout: Layout) -> Array:
	# Pose addresses may differ. Compare effective ordered draw inputs.
	var rows := []
	for batch in layout.batches:
		for i in batch.count:
			var base: int = (batch.offset + batch.stride * i) * 4
			rows.append([batch.id, batch.texture, batch.sampling, batch.mode, layout.poses.slice(base, base + 16)])
	return rows

static func measure(source: Renderer, timings: Callable) -> String:
	var nodes := source._source.props
	if not source.counts.verified_props or nodes.is_empty():
		return "Need an established rigid prop stream"
	var part: MeshInstance3D
	for node in nodes:
		if node.transparency == 0 and node.mesh.get_surface_count() == 1:
			part = node
			break
	if part == null:
		return "No opaque single-surface prop"
	var saved := part.material_override
	var material := StandardMaterial3D.new()
	material.albedo_texture = part.get_active_material(0).get("albedo_texture")
	part.material_override = material
	var trial := Renderer.new()
	var control := Renderer.new()
	for renderer in [trial, control]:
		renderer._white = source._white
		renderer._source.verified_props = true
		_prepare(renderer, nodes)
	var layout := trial._prop_layout
	var failure := ""
	for fade in [false, true]:
		var retained: Array[int] = []
		var full: Array[int] = []
		for i in 108:
			material.albedo_color = Color(1, 0.3, 0.2, 0.5 if fade else 1.0) if i % 2 == 0 else Color.WHITE
			control._prop_cache._valid = false
			var updates := {}
			for renderer: Renderer in ([trial, control] if i % 4 < 2 else [control, trial]):
				var start := Time.get_ticks_usec()
				var changed := _prepare(renderer, nodes)
				var elapsed := Time.get_ticks_usec() - start
				updates[renderer] = changed
				if i >= 8:
					if renderer == trial:
						retained.append(elapsed)
					else:
						full.append(elapsed)
			if trial._error != "" or control._error != "" or trial._prop_layout != layout \
					or not updates[trial].has("poses") or updates[trial].has("casters") != fade \
					or updates[trial].has("batches") != fade or not updates[control].has("batches") \
					or layout.parts != control._prop_layout.parts or _logical(layout) != _logical(control._prop_layout):
				failure = "Prop stream mismatch at change %d (blend %s)" % [i, fade]
				break
		if not failure.is_empty():
			break
		print("ADMITTED_TIMING ", JSON.stringify({"prop_change": "blend" if fade else "tint", "parts": nodes.size(),
			"pairs": full.size(), "full_ms": timings.call(full), "retained_ms": timings.call(retained)}))
	part.material_override = saved
	for renderer in [trial, control]:
		renderer.screen.free()
		renderer.free()
	return failure
