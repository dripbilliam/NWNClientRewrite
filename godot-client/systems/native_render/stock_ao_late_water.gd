extends RefCounted

const WaterCopyOffer := preload("res://systems/native_render/stock_water_copy_offer.gd")
const Keyhole := preload("res://systems/native_render/native_keyhole_shader.gd")

# Reconcile the existing Water owner's current immutable offer with the exact
# late geometry admitted by the terrain catalogue. Forward+ still validates
# the actual visible suffix, material, phase and depth state at draw time.
static func matches(offer: Dictionary, admitted: Dictionary, scope: Dictionary, frame: int,
		keyhole_offer: Dictionary = {}) -> bool:
	if admitted.is_empty():
		return offer.is_empty()
	if not keyhole_offer.is_empty() and (not keyhole_offer.is_read_only() or keyhole_offer.get("frame") != frame
			or not keyhole_offer.get("world_height") is float or not is_finite(keyhole_offer.world_height)):
		return false
	if not admitted.is_read_only() or not offer.is_read_only() or not scope.is_read_only() \
		or offer.get("version") != WaterCopyOffer.VERSION or offer.get("samples") != 4 \
		or offer.get("frame") != frame or frame < 0 or not scope.get("world") is int \
		or scope.world <= 0 or not scope.get("generation") is int or scope.generation < 0 \
		or not offer.get("effect") is RID or not offer.effect.is_valid():
		return false
	for key: String in ["world", "generation", "viewport", "target", "scenario", "camera"]:
		if not scope.has(key) or offer.get(key) != scope[key]:
			return false
	for key: String in ["viewport", "target", "scenario", "camera"]:
		if not scope[key] is RID or not scope[key].is_valid():
			return false
	var rows: Variant = offer.get("parts")
	if not rows is Array or not rows.is_read_only() or rows.size() != admitted.size():
		return false
	var matched := {}
	for row: Variant in rows:
		if not row is Dictionary or not row.is_read_only() or not row.get("instance") is RID:
			return false
		var geometry: RID = row.instance
		if not geometry.is_valid() or matched.has(geometry):
			return false
		var proof: Dictionary = admitted.get(geometry, {})
		if proof.is_empty() or not proof.is_read_only() or proof.get("geometry") != geometry \
			or not row.get("object") is int or proof.get("node") != row.object \
			or not proof.get("identity") is String or proof.identity.length() != 64 \
			or proof.identity != row.get("source_identity") or not proof.get("mesh") is RID \
			or not proof.mesh.is_valid() or proof.mesh != row.get("mesh") \
			or not row.get("material") is RID or not row.material.is_valid() \
			or not row.get("ordinary") is RID or not row.ordinary.is_valid() \
			or row.ordinary == row.material or row.ordinary != proof.get("ordinary") \
			or not row.get("ordinal") is int or row.ordinal < 0 or row.ordinal > 2147483647:
			return false
		if not keyhole_offer.is_empty():
			var top: Variant = proof.get("keyhole_top")
			if not top is float or not is_finite(top):
				return false
			if top > keyhole_offer.world_height and row.get("keyhole_program") != Keyhole.INSTALLED_DEPTH_PROGRAM:
				return false
		matched[geometry] = true
	return true
