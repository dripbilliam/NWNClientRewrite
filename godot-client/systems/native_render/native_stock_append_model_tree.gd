extends RefCounted

# The gameplay rig and CX share the same compound model attachment points.
static func bow_attachment(piece: Dictionary) -> bool:
	var item: Dictionary = piece.get("equipmentVisual", {})
	return (piece.get("attachment") == "pq" and piece.get("equipmentSlot") == 16
		and str(piece.get("anchor","")).to_lower() == "lhand" and item.get("baseItem") in [8,11]
		and item.get("modelType") == 2 and item.get("itemFlag2a8") == 0 and piece.get("nativeCompoundFallback") == false)

static func dropped_compound_secondary(piece: Dictionary) -> bool:
	return piece.get("nativeGroundCompound",false)==true and piece.get("nativeVisualScope") in [254,253]
