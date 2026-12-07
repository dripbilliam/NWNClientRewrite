extends RefCounted

const META := &"_nwn_selected_preview_model_handoff"

static func scope(catalog) -> Array:
	if catalog == null or not catalog.get("source_store") or not catalog.get("prepared_store") or not catalog.get("decoder_store"):
		return []
	if catalog.get("recording") != null or not catalog.has_method("resource_alias_identity"):
		return []
	return [catalog.source_store.get_instance_id(), catalog.source_store.generation(),
		catalog.prepared_store.get_instance_id(), catalog.prepared_store.generation(),
		catalog.decoder_store.get_instance_id(), catalog.decoder_store.generation(),
		catalog.resource_alias_revision, catalog.resource_alias_identity()]

static func recipe(pieces: Array) -> Array:
	var result: Array = []
	for piece in pieces:
		var data: Dictionary = piece.duplicate(true)
		data.erase("key")
		# Renderer policy is validated by the effective asset ticket. The
		# complete ordered character appearance recipe is checked separately.
		var options: Dictionary = data.get("source_options", {})
		for field in ["stock_dynamic_shadow_topology", "stock_bow_shadow_source_revision",
			"stock_held_weapon_reflection_v1"]:
			options.erase(field)
		result.append(data)
	return result

static func arm(catalog, appearance_recipe: Array, tickets: Dictionary, selected_source_digest: String = "") -> void:
	if catalog == null:
		return
	if catalog.has_meta(META):
		catalog.remove_meta(META)
	var current := scope(catalog)
	if not current.is_empty() and not appearance_recipe.is_empty() and not tickets.is_empty():
		catalog.set_meta(META, {"scope":current, "recipe":appearance_recipe, "tickets":tickets, "selected_source_digest":selected_source_digest})

static func claim(catalog, appearance_recipe: Array) -> Dictionary:
	if catalog == null or not catalog.has_meta(META):
		return {}
	var lease: Dictionary = catalog.get_meta(META)
	catalog.remove_meta(META)
	if lease.scope != scope(catalog):
		return {"status":"catalog-changed","source_digest":lease.selected_source_digest,"preview_tickets":lease.tickets.size()}
	if lease.recipe != appearance_recipe:
		return {"status":"appearance-changed","source_digest":lease.selected_source_digest,"preview_tickets":lease.tickets.size()}
	return {"status":"recipe-matched","tickets":lease.tickets,"source_digest":lease.selected_source_digest,"preview_tickets":lease.tickets.size()}

static func request_identity(job: Dictionary, policy: Array) -> Array:
	return [job.name, job.type, job.decoder, job.options.duplicate(true), policy]

static func guard_inputs(reader, inputs: Array) -> bool:
	if inputs.is_empty():
		return false
	for row in inputs:
		var location: Dictionary
		match row.operation:
			"bytes":
				location = reader.location(row.name, int(row.type))
			"exists":
				location = reader.location(row.name, int(row.type))
				if not bool(row.present):
					if not location.is_empty(): return false
					continue
			"raster":
				if reader.raster_location(row.name) != row.selected: return false
				if row.selected.is_empty(): continue
				location = reader.location(row.name, int(row.selected.type))
			"missing":
				if reader.recorded_texture_miss(row.name) != bool(row.missing): return false
				continue
			_:
				return false
		if location.is_empty() or str(location.layer.get("kind", "")) not in ["key", "nwsync"]:
			return false
	return true

static func ticket(job: Dictionary, policy: Array, cache_key: String, result: Dictionary) -> Dictionary:
	var current := scope(job.catalog)
	var inputs: Array = result.get("prework_inputs", [])
	if current.is_empty() or cache_key.is_empty() or not str(result.get("error", "")).is_empty() \
			or not guard_inputs(job.catalog, inputs):
		return {}
	return {"scope":current,"request":request_identity(job,policy), "cache_key":cache_key,
		"sha256":result.sha256}

static func borrow(job: Dictionary, policy: Array, proof: Dictionary) -> Dictionary:
	if proof.is_empty() or proof.scope != scope(job.catalog) or proof.request != request_identity(job,policy):
		return {}
	var data: Dictionary = job.memory_store.load_data(proof.cache_key,int(job.memory_epoch))
	if data.get("sha256") != proof.sha256 or not (data.get("value") is Dictionary):
		return {}
	return data
