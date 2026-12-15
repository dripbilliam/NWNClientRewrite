extends RefCounted
# Original equipped7fd6b0 slotFB, driven by the same body model events as
# unarmed specials. Models are private presentation owners, not registry Gobs.
const State=preload("res://systems/native_data/equipped_attack_visual.gd")
var manager
var combat
var closed:=false
var _canonical_pose_observation:=false
var records: Dictionary={}
var warm: Dictionary={}
var history: Array=[]
var stats:={"events":0,"created":0,"destroyed":0,"stale":0,"deferred":0,"failed":0,"colours":0,"expired_pending":0}
func configure(owner) -> void:
	manager=owner; combat=manager.world.get("combat")
	var owner_script: Variant = owner.get_script() if owner is Object else null
	_canonical_pose_observation = owner_script is Script and owner_script.resource_path == "res://systems/native_render/effect_world.gd"
	if is_instance_valid(combat): combat.engine.presentation_event.connect(combat_event)
func _held_weapon_entry(object: Dictionary) -> Variant:
	for entry in object.get("appearance", {}).get("equipment", []):
		if int(entry.get("slot", 0)) == 16 and not entry.get("item", {}).is_empty():
			return entry
	return null

func _held_weapon_definition(host: Node3D) -> Dictionary:
	var definitions: Variant = host.get("equipment_visuals")
	return definitions.get(16, {}) if definitions is Dictionary else {}

func _weapon_signature(entry: Dictionary, definition: Dictionary) -> Array:
	return [int(entry.get("id", -1)), int(definition.baseItem), str(definition.itemClass), int(definition.itemFlag2a8)]

func _matches_weapon(signature: Array, entry: Dictionary, definition: Dictionary) -> bool:
	return (not definition.is_empty()
		and signature[0] == int(entry.get("id", -1))
		and signature[1] == int(definition.baseItem)
		and signature[2] == str(definition.itemClass)
		and signature[3] == int(definition.itemFlag2a8))

func ready(id: int,object: Variant,host) -> bool:
	return object is Dictionary and is_instance_valid(host) and not host.retired and manager.world.desired.has(id) and str(manager.world.installed.get(id,""))==str(manager.world.desired[id].key)

func _matches_owner(record: Dictionary, lifetime: int, binding: int) -> bool:
	return int(record.lifetime) == lifetime and int(record.binding) == binding

func valid(record: Dictionary) -> bool:
	var id := int(record.id)
	var object: Variant = manager.object(id)
	var host: Node3D = manager.host(id)
	if not ready(id, object, host) or not _matches_owner(record, int(object.get("nativeLifetime", 0)), host.get_instance_id()):
		return false
	var entry: Variant = _held_weapon_entry(object)
	return entry != null and _matches_weapon(record.signature, entry, _held_weapon_definition(host))

func observe(object: Dictionary) -> void:
	if closed: return
	var id:=int(object.id)
	# With no equipment and no retained state, readiness cannot publish
	# a held effect. Keep the exact path for all retained warm/active owners.
	if _canonical_pose_observation and not records.has(id) and not warm.has(id):
		var appearance: Variant = object.get("appearance", {})
		if appearance is Dictionary:
			var equipment: Variant = appearance.get("equipment", [])
			if equipment is Array and equipment.is_empty(): return
	var host: Node3D = manager.host(id)
	if not ready(id, object, host): return
	var entry: Variant = _held_weapon_entry(object)
	var definition := _held_weapon_definition(host) if entry != null else {}
	if definition.is_empty():
		if records.has(id): forget(id)
		warm.erase(id)
		return
	var lifetime := int(object.get("nativeLifetime", 0))
	var binding := host.get_instance_id()
	var prior: Variant = warm.get(id)
	if prior != null and prior[0] == lifetime and prior[1] == binding and _matches_weapon(prior[2], entry, definition):
		return
	warm[id] = [lifetime, binding, _weapon_signature(entry, definition)]
	if records.has(id):
		var record: Dictionary = records[id]
		# The pose observer normally holds the current World row. If an
		# alternate caller holds another row, validate against the current one.
		var matches := (_matches_owner(record, lifetime, binding) and _matches_weapon(record.signature, entry, definition)) \
			if is_same(object, manager.object(id)) else valid(record)
		if not matches: forget(id)
	if int(definition.modelType) == 2:
		var resource := State.resource(str(definition.itemClass))
		if not resource.is_empty() and manager.world.catalog.has_resource(resource, 2002):
			manager.ensure_models({resource: true})

func event(kind: String,id: int,extra: Dictionary={}) -> void:
	if history.size()>=128: history.pop_front()
	var value:={"kind":kind,"actor":id}; value.merge(extra); history.append(value)
func combat_event(value: Dictionary) -> void:
	if closed or value.kind not in ["weapon-start","weapon-end"]: return
	var id:=int(value.id); var object: Variant=manager.object(id); var host=manager.host(id)
	if not ready(id,object,host): stats.stale+=1; return
	var entry: Variant = _held_weapon_entry(object)
	if entry == null:
		if records.has(id): forget(id)
		return
	stats.events += 1
	var definition := _held_weapon_definition(host)
	if definition.is_empty():
		stats.deferred += 1
		manager.diagnose("weapon.equipped-definition-unavailable", "Native held-model base-item metadata is not ready", id)
		return
	var lifetime := int(object.get("nativeLifetime", 0))
	var binding: int = host.get_instance_id()
	if records.has(id):
		var previous: Dictionary = records[id]
		if not _matches_owner(previous, lifetime, binding) or not _matches_weapon(previous.signature, entry, definition):
			forget(id)
			stats.stale += 1
	if not records.has(id):
		records[id] = {"id": id, "lifetime": lifetime, "binding": binding, "host": weakref(host),
			"signature": _weapon_signature(entry, definition), "definition": definition.duplicate(true),
			"state": {"enabled": 0, "attackType": 0}, "wanted": false, "pending": false, "model": null}
	var record: Dictionary=records[id]
	if not record.has("colour_listener"):
		record.colour_listener=func(slot,scope,rgb):
			if slot==16 and is_instance_valid(record.model):
				if not record.model.rigs.set_model_colour_scope(0,0,scope,rgb): stats.failed+=1
		host.equipment_colour_changed.connect(record.colour_listener)
	record.state.attackType=int(value.get("attackType",0))&65535; record.wanted=value.kind=="weapon-start"
	if not record.wanted:
		if record.pending: stats.expired_pending+=1
		record.pending=false
	State.transition(record.state,1 if record.wanted else 0,record.definition,providers(record))
func providers(record: Dictionary) -> Dictionary:
	return {"exists":func(resource):return manager.world.catalog.has_resource(resource,2002),"load":func(resource,_slot,_flags):return load_model(record,resource),
		"configure":func(slot,a,b):
			if is_instance_valid(record.model): record.model.set_meta("native_weapon_slot_configuration",[slot,a,b]),
		"colour":func(rgb,scope,_flags):apply_colour(record,scope,rgb),"remove":func(_slot):remove_model(record),"clear_colour":func(scope):apply_colour(record,scope,null)}
func load_model(record: Dictionary,resource: String) -> bool:
	if not valid(record) or not record.wanted: return false
	if not manager.ensure_models({resource:true}): record.pending=true; stats.deferred+=1; return false
	record.pending=false
	if not str(manager.bundles[resource].get("error","")).is_empty(): stats.failed+=1; manager.diagnose("weapon.equipped-model-unavailable",resource,int(record.id)); return false
	var host: Object=record.host.get_ref(); var part: Node3D=host.equipment_part(16,"root")
	if part==null: stats.failed+=1; manager.diagnose("weapon.equipped-root-unavailable",resource,int(record.id)); return false
	var model=manager.create_model(int(record.id),resource)
	if not is_instance_valid(model): stats.failed+=1; return false
	if not model.attach_to(part,0,true): manager.release_model(model); stats.failed+=1; return false
	record.model=model
	var colours: Dictionary=host.equipment_colour_state(16)
	for scope in 5:
		if colours.active[scope] and not model.rigs.set_model_colour_scope(0,0,scope,colours.colours[scope]): stats.failed+=1
	stats.created+=1; event("load",int(record.id),{"resource":resource,"slot":251}); return true
func apply_colour(record: Dictionary,scope: int,rgb: Variant) -> void:
	var host: Object=record.host.get_ref()
	if is_instance_valid(host) and not host.retired and not host.equipment_colour_scope(16,scope,rgb): stats.failed+=1; manager.diagnose("weapon.equipped-colour-unavailable","Held model colour scope",int(record.id))
	if rgb!=null: stats.colours+=1
	event("colour" if rgb!=null else "clear-colour",int(record.id),{"scope":scope,"rgb":rgb})
func remove_model(record: Dictionary) -> void:
	if is_instance_valid(record.model): manager.release_model(record.model); stats.destroyed+=1; event("remove",int(record.id),{"slot":251})
	record.model=null
func forget(id: int) -> void:
	if not records.has(id): return
	var record: Dictionary=records[id]; record.pending=false; record.wanted=false
	remove_model(record); apply_colour(record,4,null); records.erase(id)
	var host: Object=record.host.get_ref()
	if is_instance_valid(host) and record.has("colour_listener") and host.equipment_colour_changed.is_connected(record.colour_listener): host.equipment_colour_changed.disconnect(record.colour_listener)
	# The listener captures this record. Disconnecting the signal alone leaves
	# a record -> Callable -> record cycle; break its retained binding too.
	record.erase("colour_listener")
func advance() -> void:
	if closed: return
	for id in records.keys():
		var record: Dictionary=records[id]
		if not valid(record): forget(int(id)); stats.stale+=1; continue
		if record.pending and record.wanted: State.transition(record.state,1,record.definition,providers(record))
	for id in warm.keys():
		if manager.object(int(id))==null: warm.erase(id)
func snapshot() -> Dictionary:
	return {"owners":records.size(),"models":records.values().filter(func(record):return is_instance_valid(record.model)).size(),"stats":stats.duplicate(),"events":history.duplicate(true),"scope":"Original equipped slotFB transition and colour-scope selection; native held-root/model lifecycle. Complete original shader/outer-clock and mixed-client visual acceptance remain open."}
func close() -> void:
	if closed: return
	closed=true
	if is_instance_valid(combat) and combat.engine.presentation_event.is_connected(combat_event): combat.engine.presentation_event.disconnect(combat_event)
	for id in records.keys(): forget(int(id))
	warm.clear(); combat=null; manager=null
