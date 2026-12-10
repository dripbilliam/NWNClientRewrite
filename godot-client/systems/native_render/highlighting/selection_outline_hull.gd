extends RefCounted
# Only Outline selection owns this area-local budget. Meshes keep their
# original geometry, skin, picking, and depth owner.
const SurfaceTransfer = preload("res://systems/native_render/native_surface_transfer.gd")
const PROFILES := {1: Vector2i(16, 24000), 2: Vector2i(32, 48000)}
var _leases: Dictionary = {}
var _usage := {1: Vector2i.ZERO, 2: Vector2i.ZERO}
static var _programs: Dictionary = {}

func admit(owner: ShaderMaterial, channel: int, vertices: int) -> bool:
	if not PROFILES.has(channel) or vertices <= 0: return false
	var id := owner.get_instance_id()
	var lease: Dictionary = _leases.get(id, {})
	if not lease.is_empty() and lease.owner.get_ref() == owner:
		if lease.channel == channel and lease.vertices == vertices: return true
		release(owner)
	var limit: Vector2i = PROFILES[channel]
	var used: Vector2i = _usage[channel]
	if used.x >= limit.x or used.y + vertices > limit.y: return false
	_leases[id] = {"owner": weakref(owner), "channel": channel, "vertices": vertices}
	_usage[channel] = used + Vector2i(1, vertices)
	return true

func release(owner: ShaderMaterial) -> void:
	var id := owner.get_instance_id()
	if _leases.has(id): _release_id(id)

func _release_id(id: int) -> void:
	var lease: Dictionary = _leases[id]
	_usage[lease.channel] -= Vector2i(1, lease.vertices)
	_leases.erase(id)

func prune_expired() -> void:
	for id: int in _leases.keys():
		if _leases[id].owner.get_ref() == null: _release_id(id)

func snapshot() -> Dictionary:
	prune_expired()
	return {"hover_surfaces": _usage[1].x, "hover_vertices": _usage[1].y,
		"tab_surfaces": _usage[2].x, "tab_vertices": _usage[2].y}

static func program(native_output: bool, tile_fog: bool) -> Shader:
	var key := Vector2i(int(native_output), int(tile_fog))
	if _programs.has(key): return _programs[key]
	var shader := Shader.new()
	var modes := "render_mode unshaded, cull_front, depth_draw_never, shadows_disabled"
	if native_output: modes += ", fog_disabled"
	var fog := SurfaceTransfer.fog_code(tile_fog, false) if native_output else ""
	var vertex_fog := SurfaceTransfer.vertex_code() if native_output else ""
	var fragment_color := SurfaceTransfer.fog_fragment_code() + "\n ALBEDO=nwn_surface_transfer(outline_color);" if native_output else "ALBEDO=OUTPUT_IS_SRGB?outline_display_color:outline_color;"
	shader.code = "shader_type spatial;\n" + modes + ";\n" + fog + """
uniform vec3 outline_color;
uniform vec3 outline_display_color;
uniform vec3 outline_center;
void vertex() {
 vec4 position_view=MODELVIEW_MATRIX*vec4(VERTEX,1.0);
 vec4 clip=PROJECTION_MATRIX*position_view;
 vec3 normal_view=MODELVIEW_NORMAL_MATRIX*NORMAL;
 vec4 projected=PROJECTION_MATRIX*vec4(normal_view,0.0);
	vec2 pixel_direction=(projected.xy*clip.w-clip.xy*projected.w)*VIEWPORT_SIZE;
 vec4 center=PROJECTION_MATRIX*MODELVIEW_MATRIX*vec4(outline_center,1.0);
 vec2 radial=(clip.xy*center.w-center.xy*clip.w)*VIEWPORT_SIZE;
 // Split normals on flat front and back faces can have no outward component.
 // Use the projected part center when the modeled normal folds toward it.
 if (center.w > 0.0001 && dot(radial,radial) > 0.00001 && dot(pixel_direction,radial) <= 0.0) {
  pixel_direction=radial;
 }
 float direction_length=length(pixel_direction);
 if (clip.w > 0.0001 && direction_length > 0.00001) {
  clip.xy += pixel_direction/direction_length*(6.0/VIEWPORT_SIZE)*clip.w;
 }
 POSITION=clip;
 %s
}
void fragment() {
 %s
 // The color pass is transparent so it neither enters the shadow/depth pass
 // nor writes depth. The normal depth test still hides it behind the world.
 ALPHA=0.92;
}
""" % [vertex_fog, fragment_color]
	_programs[key] = shader
	return shader
