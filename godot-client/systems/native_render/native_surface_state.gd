extends RefCounted
# One native-gamma world owns fog publication. Old area callbacks cannot replace
# or clear their successor. Raw native fog remains separate from Godot's color
# properties, which must carry different values for its linear background path.
const F=preload("res://systems/area_environment_state.gd")
# The texture belongs to the current world's fog pass. The 1x1 identity
# keeps the global sampler valid before the first volume and when Off.
static var empty_volume: ImageTexture3D
static var volume_texture: Texture3DRD
static var volume_terms := Vector4.ZERO
static var registered:=false
static var active_id:=0
static var active_owner: WeakRef
static var current: Array=[]
static var cx_current: Array=[]
static var area_source:=false
static var publications:=0
static var failure:=""
static func ensure() -> void:
	if registered: return
	RenderingServer.global_shader_parameter_add("nwn_native_fog_color",RenderingServer.GLOBAL_VAR_TYPE_VEC3,Vector3.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_native_fog_params",RenderingServer.GLOBAL_VAR_TYPE_VEC3,Vector3.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_native_fog_range",RenderingServer.GLOBAL_VAR_TYPE_VEC2,Vector2.ZERO)
	empty_volume = ImageTexture3D.new()
	var identity := Image.create(1, 1, false, Image.FORMAT_RGBAH)
	identity.fill(Color(0, 0, 0, 1))
	empty_volume.create(Image.FORMAT_RGBAH, 1, 1, 1, false, [identity])
	RenderingServer.global_shader_parameter_add("nwn_vfog_volume", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER3D, empty_volume)
	RenderingServer.global_shader_parameter_add("nwn_vfog", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4.ZERO)
	registered=true

static func publish_volume(owner: Node, texture: Texture3DRD, terms: Vector4) -> void:
	if not owns(owner): return
	if texture != volume_texture:
		volume_texture = texture
		RenderingServer.global_shader_parameter_set("nwn_vfog_volume", texture if texture != null else empty_volume)
	if terms != volume_terms:
		volume_terms = terms
		RenderingServer.global_shader_parameter_set("nwn_vfog", terms)

static func bind(owner: Node) -> void:
	ensure(); active_id=owner.get_instance_id(); active_owner=weakref(owner); current=[]; cx_current=[]; area_source=false; failure=""
	publish_volume(owner, null, Vector4.ZERO)
	RenderingServer.global_shader_parameter_set("nwn_native_fog_color",Vector3.ZERO)
	RenderingServer.global_shader_parameter_set("nwn_native_fog_params",Vector3.ZERO)
	RenderingServer.global_shader_parameter_set("nwn_native_fog_range",Vector2.ZERO)
static func owns(owner: Node) -> bool:
	return is_instance_valid(owner) and active_id==owner.get_instance_id() and active_owner!=null and active_owner.get_ref()==owner
static func authoritative(owner: Node) -> bool: return owns(owner) and area_source
static func packet(owner: Node) -> Array: return current.duplicate() if owns(owner) else []
static func cx_packet(owner: Node) -> Array: return cx_current.duplicate() if owns(owner) else []
static func publish_cx(owner: Node,origin: Vector4,sky: Vector4,layer: Vector4,sun: Vector4,sun_color: Vector4) -> void:
	if not owns(owner): return
	var values: Array[Vector4]=[origin,sky,layer,sun,sun_color]
	var next: Array=[]
	for value in values:
		if not value.is_finite(): return
		next.append_array([value.x,value.y,value.z,value.w])
	cx_current=next
static func publish(owner: Node,color: Vector3,enabled: bool,begin: float,end: float,from_area: bool=true) -> bool:
	if not owns(owner): return false
	begin=F.f(begin); end=F.f(end)
	if not color.is_finite() or not is_finite(begin) or not is_finite(end) or (enabled and end<=begin):
		failure="Invalid native surface fog publication"; return false
	var inverse:=F.f(1.0/F.f(F.f(end)-F.f(begin))) if enabled else 0.0
	if not is_finite(inverse): failure="Invalid native surface fog reciprocal"; return false
	var next: Array=[F.f(color.x),F.f(color.y),F.f(color.z),0.0,F.f(begin),F.f(end),inverse,3.0 if enabled else 0.0]
	area_source=from_area; failure=""
	if next==current: return true
	current=next; publications+=1
	RenderingServer.global_shader_parameter_set("nwn_native_fog_color",Vector3(next[0],next[1],next[2]))
	RenderingServer.global_shader_parameter_set("nwn_native_fog_params",Vector3(1.0 if enabled else 0.0,next[4],inverse))
	RenderingServer.global_shader_parameter_set("nwn_native_fog_range",Vector2(next[4],next[5]))
	return true
static func publish_camera(owner: Node,packet_value: Array) -> void:
	if authoritative(owner) or not owns(owner) or packet_value.size()!=8: return
	publish(owner,Vector3(packet_value[0],packet_value[1],packet_value[2]),packet_value[7]!=0,packet_value[4],packet_value[5],false)
static func retire(owner: Node) -> void:
	if not owns(owner): return
	publish_volume(owner, null, Vector4.ZERO)
	active_id=0; active_owner=null; current=[]; cx_current=[]; area_source=false
	RenderingServer.global_shader_parameter_set("nwn_native_fog_color",Vector3.ZERO)
	RenderingServer.global_shader_parameter_set("nwn_native_fog_params",Vector3.ZERO)
	RenderingServer.global_shader_parameter_set("nwn_native_fog_range",Vector2.ZERO)
static func snapshot() -> Dictionary:
	return {"owner":active_id,"area_source":area_source,"packet":current.duplicate(),"publications":publications,"failure":failure}
