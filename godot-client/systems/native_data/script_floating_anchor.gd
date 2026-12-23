extends RefCounted
# Script receipt timing belongs to this actor lifetime in this area.
const Scope=preload("res://systems/native_data/overhead_speech_scope.gd")
const SpeechAnchor=preload("res://systems/native_data/overhead_speech_anchor.gd")
static func current(row: Dictionary,identity: Array,scope: Array,context: Dictionary) -> bool:
	return Scope.current_context(context) and scope==[int(context.connection),int(context.generation),int(context.areaId)] and not identity.is_empty() and identity==SpeechAnchor.witness(row) and int(row.get("areaId",-1))==int(context.areaId) and int(row.get("objectType",-1))==5
