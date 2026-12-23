extends RefCounted
# Internal visual adapter, not another entity store. A visual carries only the
# scope/lifetime witness installed at its existing adoption/update boundary.
# Actual raw entities remain in Gameplay.text; actual poses remain in World.
const Scope=preload("res://systems/native_data/overhead_speech_scope.gd")
const VisualDefinition=preload("res://systems/native_data/visual_definition.gd")
static func item_identity(row: Dictionary) -> bool:
	# Use the canonical merged item, never an individual packet's omitted map.
	# A missing projected field is unknown; explicit null is the native default.
	var item: Variant=row.get("item",row.get("replicated",{}).get("item"))
	return item is Dictionary and item.has("visualTransform") and VisualDefinition.identity(item.visualTransform)
static func item_main_ready(instance: Node3D) -> bool:
	var scopes: Variant=instance.get("body_model_scopes")
	return instance.get("retired")==false and instance.get("failure")=="" and is_instance_valid(instance.get("rigs")) and scopes is Dictionary and scopes.has(255)
static func witness(row: Dictionary) -> Array:
	if not Scope.integer(row.get("id"),0,Scope.MAX_ID) or not Scope.integer(row.get("nativeLifetime"),1,Scope.MAX_SAFE) or not Scope.integer(row.get("clientKnownLifetime"),1,Scope.MAX_SAFE):return []
	return [int(row.id),int(row.nativeLifetime),int(row.clientKnownLifetime)]
static func stamp(instance: Node3D,row: Dictionary,current: Dictionary) -> void:
	if not is_instance_valid(instance) or not Scope.current_context(current):return
	var identity:=witness(row)
	if identity.is_empty():return
	instance.set_meta("native_speech_identity",identity)
	instance.set_meta("native_speech_scope",[int(current.connection),int(current.generation),int(current.areaId)])
	# Item83dbd0 writes c0=.5 only after successful main selector255 loading.
	# Actor's creature-height metadata and arbitrary MDL transforms do not apply.
	if int(row.get("objectType",0))==6:
		if item_main_ready(instance) and item_identity(row):instance.set_meta("native_item_popup_height",0.5)
		elif instance.has_meta("native_item_popup_height"):instance.remove_meta("native_item_popup_height")
static func matches_witness(row: Dictionary,identity: Array) -> bool:
	# The visual adoption boundary stamps a validated integer witness. A
	# received value equal to it needs no second numeric normalization.
	if identity.size()!=3:return false
	var id: Variant=row.get("id")
	var native_life: Variant=row.get("nativeLifetime")
	var known_life: Variant=row.get("clientKnownLifetime")
	return (id is int or id is float) and id==identity[0] and (native_life is int or native_life is float) and native_life==identity[1] and (known_life is int or known_life is float) and known_life==identity[2]
