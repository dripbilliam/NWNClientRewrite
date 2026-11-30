extends RefCounted

const Adapter := preload("res://systems/native_render/stock_second_story_forward_adapter.gd")
const LateWater := preload("res://systems/native_render/stock_ao_late_water.gd")
const WaterOffer := preload("res://systems/native_render/stock_water_copy_offer.gd")
const DRAW_RECEIPT := &"nwn_stock_tile_draw_receipt_v1"

# Combine the complete terrain, ordinary placeable and opaque actor witnesses.
# Scene contributors outside those proofs withdraw admission without a scan.
static func scene_certificate(world: Node3D, eye: Camera3D, terrain_order: Node, placeable_order: Node = null,
		actor_population: Vector2i = Vector2i.ZERO, grass_offer: Dictionary = {}, water_offer: Dictionary = {},
		keyhole_receiver: bool = false) -> Dictionary:
	if not is_instance_valid(world) or world.closed or world.retiring or not is_instance_valid(terrain_order) \
		or not world.batches.is_empty() or world.desired.size() != world.instances.size() \
		or is_instance_valid(world.borders):
		return {}
	var grass: Node3D = world.stock_grass_world
	var grass_absent: bool = not is_instance_valid(grass) or grass.stock_opaque_pass_absent(world)
	if grass_offer.is_empty() and not grass_absent:
		return {}
	var population: Dictionary = world.base_scenery_snapshot()
	var count: int = world.instances.size() - actor_population.x
	var revision: Variant = population.get("population_revision")
	if count < 0 or actor_population.x < 0 or actor_population.y < actor_population.x \
		or (actor_population.x == 0 and actor_population.y != 0) \
		or not population.get("complete", false) or population.get("expected") != count or population.get("instances_resolved") != count \
		or population.get("hidden_resolved") != 0 or not revision is int:
		return {}
	var sky: Node = world.native_sky
	var effects: Node = world.effects
	if (is_instance_valid(sky) and (sky.requested_id > 0 or not sky.instances.is_empty())) \
		or (is_instance_valid(effects) and (not effects.entries.is_empty() or not effects.models.is_empty() or not effects.queue.is_empty())):
		return {}
	var proof: Dictionary = terrain_order.view_certificate(world, eye, keyhole_receiver)
	if proof.is_empty():
		return {}
	var terrain: Dictionary = proof.terrain
	var late_water: Dictionary = terrain.get("late_water", {})
	if not late_water.is_empty() or not water_offer.is_empty():
		if not LateWater.matches(water_offer,late_water,WaterOffer.from_view(world,proof.generation,eye),
				Engine.get_process_frames(),proof.keyhole):
			return {}
	if not grass_offer.is_empty() and (not is_instance_valid(grass) or not grass_scope_matches(grass_offer, proof, terrain, eye)):
		return {}
	var placeable_revision := -1
	var placeable_parts := 0
	if count > 0:
		if not is_instance_valid(placeable_order):
			return {}
		var placed: Dictionary = placeable_order.certificate(eye)
		if placed.get("policy") != "stock-ordinary-opaque-placeables" or placed.get("world") != proof.world \
			or placed.get("generation") != proof.generation or placed.get("area") != proof.area \
			or placed.get("scenario") != terrain.scenario or placed.get("camera") != proof.camera \
			or placed.get("population") != revision or placed.get("placements") != count \
			or not placed.get("revision") is int or not placed.get("parts") is int or placed.parts <= 0:
			return {}
		placeable_revision = placed.revision
		placeable_parts = placed.parts
	return {"world":proof.world,"generation":proof.generation,"camera":proof.camera,
		"scenario":terrain.scenario,"terrain_generation":terrain.generation,"static_revision":terrain.revision,
		"population_revision":revision,"placeable_revision":placeable_revision,"placeable_parts":placeable_parts,
		"actor_parts":actor_population.y,"grass":grass_offer,"water":water_offer,
		"keyhole":proof.get("keyhole",{})}

static func grass_scope_matches(offer: Dictionary, proof: Dictionary, terrain: Dictionary, camera: Camera3D) -> bool:
	if not offer.is_read_only() or offer.get("policy") != "stock-enhanced-grass" \
		or offer.get("frame") != Engine.get_process_frames() or offer.get("terrain") != terrain.terrain \
		or offer.get("terrain_generation") != terrain.generation or offer.get("scenario") != terrain.scenario \
		or offer.get("viewport_rid") != camera.get_viewport().get_viewport_rid() or offer.get("camera_rid") != camera.get_camera_rid():
		return false
	for key: String in ["world","generation","camera","area"]:
		if offer.get(key) != proof.get(key):
			return false
	var rows: Variant = offer.get("rows")
	if not rows is Array or not rows.is_read_only():
		return false
	if offer.get("outcome") == "drawn":
		return not rows.is_empty()
	return rows.is_empty() and offer.get("outcome") in ["disabled","culled"]

static func from_present(packet: Dictionary, scene: Dictionary) -> Dictionary:
	if not packet.is_read_only() or packet.get("version") != 2 or packet.get("operation") != Adapter.Operation.PRESENT \
		or not packet.get("frame") is int or packet.frame < 0 or scene.is_empty():
		return {}
	var scope: Variant = packet.get("scope")
	if not scope is Dictionary or not scope.is_read_only() or not scope.get("target") is RID or not scope.target.is_valid() \
		or not scope.get("camera_rid") is RID or not scope.camera_rid.is_valid() \
		or not scene.get("world") is int or scene.world == 0 or not scene.get("static_revision") is int \
		or not scene.get("population_revision") is int or not scene.get("placeable_revision") is int \
		or not scene.get("placeable_parts") is int or scene.placeable_parts < 0:
		return {}
	for key: String in ["generation","camera","scenario","terrain_generation"]:
		if not scene.has(key) or scope.get(key) != scene[key]:
			return {}
	var actor_parts: Variant = scene.get("actor_parts", 0)
	if not actor_parts is int or actor_parts < 0:
		return {}
	for lane: String in ["caps","fade","dynamic_opaque","dynamic_alpha"]:
		var rows: Variant = packet.get(lane)
		var expected: int = actor_parts if lane == "dynamic_opaque" else 0
		if not rows is Array or not rows.is_read_only() or rows.size() != expected:
			return {}
	var offer := {"world":scene.world,"generation":scene.generation,"frame":packet.frame,"scope":scope,
		"static_revision":scene.static_revision,"population_revision":scene.population_revision,
		"placeable_revision":scene.placeable_revision,"placeable_parts":scene.placeable_parts,
		"actor_parts":actor_parts}
	var keyhole: Dictionary = scene.get("keyhole", {})
	if not keyhole.is_empty():
		if not keyhole.is_read_only() or keyhole.get("frame") != packet.frame or keyhole.get("version") != 1 \
				or not keyhole.get("rows") is Dictionary or not keyhole.rows.is_read_only():
			return {}
		offer.keyhole = keyhole
	var water: Dictionary = scene.get("water", {})
	if not water.is_empty():
		if water.get("frame") != packet.frame or water.get("target") != scope.target \
				or water.get("camera") != scope.camera_rid or water.get("scenario") != scope.scenario \
				or water.get("viewport") != scope.viewport_rid or water.get("world") != scene.world \
				or water.get("generation") != scene.generation:
			return {}
		offer.water_parts = water.parts.size()
	var grass: Dictionary = scene.get("grass",{})
	if not grass.is_empty():
		if grass.get("frame") != packet.frame:
			return {}
		for key: String in ["viewport_rid","target","scenario","camera_rid","terrain_generation"]:
			if grass.get(key) != scope.get(key):
				return {}
		offer.grass_rows = grass.rows
	offer.make_read_only()
	return offer

static func draw_receipt_matches(offer: Dictionary, rendered: Dictionary) -> bool:
	if offer.is_empty() or rendered.get("accepted") != true or rendered.get("stage") != "surface-admission" \
		or not rendered.get("frame") is int or rendered.frame != offer.frame:
		return false
	for field: String in ["caps","fade","dynamic_alpha","clipped_caps","clipped_fades","clipped_dynamic_alpha"]:
		if not rendered.get(field) is int or rendered[field] != 0:
			return false
	var actor_parts: int = offer.get("actor_parts", 0)
	var grass: Variant = offer.get("grass_rows")
	var water: Variant = rendered.get("ambient_water", 0)
	if not water is int or water < 0 or water > offer.get("water_parts",0) \
		or (offer.has("water_parts") and not rendered.has("ambient_water")):
		return false
	var keyhole: Variant = rendered.get("ambient_keyhole", 0)
	var expected_keyhole: Dictionary = offer.get("keyhole", {})
	if not keyhole is int or keyhole < 0 or keyhole > expected_keyhole.get("rows", {}).size() \
		or (not expected_keyhole.is_empty() and not rendered.has("ambient_keyhole")):
		return false
	if grass != null or offer.has("water_parts"):
		var grass_count: int = grass.size() if grass is Array else 0
		if rendered.get("ambient_grass", 0) != grass_count or rendered.get("ordinary_alpha") != grass_count + water:
			return false
	var drawn: Variant = rendered.get("dynamic_opaque")
	var clipped: Variant = rendered.get("clipped_dynamic_opaque")
	return drawn is int and clipped is int and drawn >= 0 and clipped >= 0 and drawn <= actor_parts and clipped == actor_parts - drawn
