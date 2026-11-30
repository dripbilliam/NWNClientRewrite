extends RefCounted

const GobShadow := preload("res://systems/native_render/native_stock_gob_shadow_source.gd")
const AnimationOwner := preload("res://systems/model_native_animation.gd")

var _owner: AnimationOwner
var _tiers: Array[Dictionary] = []
var _bindings: Array[Dictionary] = []
var _active := 0
var _switching := false
var _shadow_placement: WeakRef
var _shadow_bounds: RefCounted
var _shadow_tiers: Array[Dictionary] = []

# The placements belong to a single world object. Incoming trees already
# own their prepared physical Parts; none owns a second live animation clock.
func bind(owner: AnimationOwner, tiers: Array[Dictionary]) -> bool:
	if owner==null or owner.closed or not _tiers.is_empty() or tiers.size()<2 or tiers[0].is_empty():return false
	var roots := {}
	for tier: Dictionary in tiers:
		if tier.is_empty():continue
		if not tier.get("root") is Node3D or not is_instance_valid(tier.root):return false
		if not tier.get("asset") is Dictionary or not tier.get("binding") is Dictionary or not tier.get("nodes") is Array or not tier.get("scales") is Dictionary:return false
		var identity: int=tier.root.get_instance_id()
		if roots.has(identity):return false
		roots[identity]=true
	if roots.size()<2:return false
	var prepared: Array[Dictionary]=[]
	for index in tiers.size():
		var tier: Dictionary=tiers[index]
		if tier.is_empty():
			prepared.append({})
			continue
		var binding := owner.prepare_rigid_tier(tier.asset,tier.binding,tier.nodes,tier.scales,index==0)
		if binding.is_empty():
			_close_parked(prepared,owner)
			return false
		prepared.append(binding)
	_owner=owner
	_tiers=tiers.duplicate()
	_bindings=prepared
	for index in _tiers.size():
		if not _tiers[index].is_empty():_tiers[index].root.visible=index==_active
	return true

static func capture_rigid(body: Node3D) -> Dictionary:
	if not is_instance_valid(body.rigs) or not body.rigs.entities.has(body.object_id):return {}
	var entity: Dictionary=body.rigs.entities[body.object_id]
	if entity.models.size()!=1 or not entity.get("skins",[]).is_empty() or not entity.get("attachments",[]).is_empty():return {}
	var model: Dictionary=entity.models[0]
	if not AnimationOwner._rigid_binding_ready(model.asset_source,model.part_source,entity.nodes):return {}
	return {"asset":model.asset_source,"binding":model.part_source,"nodes":entity.nodes,"root":entity.root,"scales":{}}

static func park_rigid(body: Node3D, retained: Dictionary, placement: Node3D) -> void:
	var player: AnimationPlayer=body.rigs.entities[body.object_id].models[0].player
	if player!=null:
		player.stop()
		player.free()
	body.rigs.forget_entity(body.object_id)
	var root: Node3D=retained.root
	root.hide()
	root.reparent(placement,false)
	body.retire()

func bind_stock_shadow(placement: Node3D, alternates: Array) -> void:
	var source: Dictionary=placement.get_meta(GobShadow.SOURCE,{})
	if source.is_empty() or placement.actor_alpha==null:
		return
	_shadow_placement=weakref(placement)
	_shadow_bounds=source.bounds
	_shadow_tiers.assign([{
		"source":source,"binding":_shadow_bounds.model_binding()
	},{},{}])
	for index in alternates.size():
		var alternate: Node3D=alternates[index]
		if alternate==null:
			continue
		var incoming: Dictionary=alternate.get_meta(GobShadow.SOURCE,{})
		if incoming.is_empty() or not placement.actor_alpha.adopt_rigid_tier(alternate.actor_alpha,alternate.meshes):
			continue
		var paired := incoming.duplicate()
		paired.bounds=_shadow_bounds
		paired.make_read_only()
		_shadow_tiers[index+1]={"source":paired,"binding":incoming.bounds.model_binding()}

func _publish_shadow_tier(tier: int) -> void:
	if _shadow_placement==null:
		return
	var placement: Node3D=_shadow_placement.get_ref()
	if not is_instance_valid(placement):
		return
	var current: Dictionary=_shadow_tiers[tier]
	if current.is_empty():
		if placement.has_meta(GobShadow.SOURCE):placement.remove_meta(GobShadow.SOURCE)
		return
	_shadow_bounds.retarget_model(current.binding)
	placement.set_meta(GobShadow.SOURCE,current.source)

func active_tier() -> int:
	return _active

func activate(tier: int) -> bool:
	if _switching or tier<0 or tier>=_tiers.size() or tier==_active or _owner==null or _owner.closed:return false
	var previous: Node3D=_tiers[_active].root
	var incoming: Dictionary=_tiers[tier]
	if not is_instance_valid(previous) or incoming.is_empty() or not is_instance_valid(incoming.root):return false
	_switching=true
	var accepted:=_owner.retarget_rigid(_bindings[tier])
	if accepted:
		# Both visibility signals feed the existing FX/shadow watchers.
		_active=tier
		_publish_shadow_tier(tier)
		if is_instance_valid(previous):previous.hide()
		if is_instance_valid(incoming.root):incoming.root.show()
	_switching=false
	return accepted

func clear() -> void:
	# Leave active-pose cleanup to the same ordinary run owner that has it.
	if _owner!=null:_close_parked(_bindings,_owner)
	_owner=null
	_tiers.clear()
	_bindings.clear()
	_shadow_placement=null
	_shadow_bounds=null
	_shadow_tiers.clear()
	_active=0

static func _close_parked(bindings: Array[Dictionary], owner: AnimationOwner) -> void:
	for binding: Dictionary in bindings:
		if not binding.is_empty() and binding.pose!=owner.pose:binding.pose.close()
