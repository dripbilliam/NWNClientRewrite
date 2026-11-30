extends RefCounted
# Private Enhanced Lighting / full-list, ordinary scene publisher.
# Keep native SetLightGL candidate order through final frustum admission;
# renderer-visible slots are compacted separately from fading membership.
const MAX_LIGHTS := 128
const LightPolicy := preload("res://systems/native_render/native_light_policy.gd")
var world_id: int
var generation: int
var sink: Callable
var _frame: Dictionary={}
var _calls: Array=[]
var _view:=Transform3D.IDENTITY
var _planes: Array=[]
var _curve:=Vector3.ZERO
var _far_adjustment:=0.0
var _points: Dictionary={}

func _init(id: int, epoch: int, consumer: Callable) -> void:
	world_id=id
	generation=epoch
	sink=consumer

func publish(scene: Dictionary, calls: Array, members: Dictionary, rows: Dictionary, planes: Array,
		curve: Vector3, lights_changed: bool) -> void:
	if not sink.is_valid(): return
	if scene.is_empty():
		clear_frame()
		return
	var view: Transform3D=scene.view
	var far_adjustment: float=scene.get("fog_far_adjustment",0.0)
	if _points.is_empty() or lights_changed or calls!=_calls or view!=_view or planes!=_planes or curve!=_curve or far_adjustment!=_far_adjustment:
		_points=_pack(calls,members,rows,view,planes,far_adjustment)
		if not _points.is_empty() and not _points.has("falloff"):
			var empty_light:=LightPolicy.point({},curve.x,curve.y,curve.z,0.0)
			_points.falloff=Vector2(empty_light.inverse,empty_light.factor)
		_calls=calls
		_view=view
		_planes=planes
		_curve=curve
		_far_adjustment=far_adjustment
	if _points.is_empty():
		clear_frame()
		return
	var next:=scene.duplicate()
	next.erase("view")
	next.erase("fog_far_adjustment")
	next.merge(_points)
	if next==_frame: return
	next.make_read_only()
	_frame=next
	sink.call(next)

func clear_frame() -> void:
	_points={}
	_calls=[]
	_planes=[]
	if _frame.is_empty(): return
	_frame={}
	if sink.is_valid(): sink.call(_frame)

func _pack(calls: Array, members: Dictionary, rows: Dictionary, view: Transform3D, planes: Array,far_adjustment: float) -> Dictionary:
	if calls.size()>MAX_LIGHTS or not is_finite(far_adjustment): return {}
	var colors:=PackedVector4Array()
	var positions:=PackedVector4Array()
	var next_slot:=0
	var falloff:=Vector2.ZERO
	for call: Dictionary in calls:
		# Headlight is an independent producer of slots 0/1. Never silently
		# drop these sources or consume the unverified second phase.
		if call.get("kind") == "headlight" or int(call.get("slot",-1))!=next_slot: return {}
		next_slot+=1
		if call.get("kind")=="disable": continue
		if call.get("kind")!="draw" or positions.size()>=MAX_LIGHTS: return {}
		var id: int=call.id
		if not members.has(id) or not rows.has(id): return {}
		var lamp=members[id].light.get_ref()
		if not is_instance_valid(lamp) or lamp.is_queued_for_deletion(): return {}
		if not lamp.is_visible_in_tree(): continue
		var native_position: Array=rows[id].position
		var world_position:=Vector3(native_position[0],native_position[2],-native_position[1])
		var state: Dictionary=lamp.native_state
		if state.is_empty() or not state.enabled: return {}
		var radius: float=state.range
		if not world_position.is_finite() or not is_finite(radius) or radius<=0.0: return {}
		if radius<1000.0 and not _in_view(world_position,radius,planes,far_adjustment): continue
		var coefficients:=Vector2(state.inverse,state.factor)
		if not colors.is_empty() and coefficients!=falloff: return {}
		falloff=coefficients
		var position:=view*world_position
		var rgb: Vector3=state.color
		positions.append(Vector4(position.x,position.y,position.z,radius*radius))
		colors.append(Vector4(rgb.x,rgb.y,rgb.z,1.0 if state.ambient else 0.0))
	var packed: Dictionary={"positions":positions,"colors":colors}
	if not positions.is_empty(): packed.falloff=falloff
	return packed

static func _in_view(center: Vector3, radius: float, planes: Array,far_adjustment: float=0.0) -> bool:
	# Camera::RenderScene and Godot both store near/far at indices 0/1. The
	# installed SetLightGL only offsets the far-plane threshold in fog.
	for index in planes.size():
		var plane: Plane=planes[index]
		var clearance:=Vector2(plane.distance_to(center)-radius,0).x
		if clearance>(far_adjustment if index==1 else 0.0): return false
	return true
