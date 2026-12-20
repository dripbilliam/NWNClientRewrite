extends RefCounted
const ShdSource=preload("res://systems/native_render/native_shd_source.gd")
const Palette=preload("res://systems/native_data/spell_targeting_palette.gd")
const Descriptor=preload("res://systems/native_data/spell_targeting_descriptor.gd")
# Target activations latch the stock palette. Pointer and preference changes
# only update the renderer's live shape/range gate or vertex query inputs.
static var registered:=false
static var alloy_output := false
static var current: Dictionary={"enabled":false}
static var publications:=0
static var preference_enabled:=true
static var preference_colors: Dictionary={}
static var active_preview: Dictionary={}
static var active_owner:=0
static var activated_color:=Vector4.ONE
static var hover_type:=0
static var hover_point:=Vector3.ZERO
static var player_point:=Vector3.ZERO
static var source_profile: Dictionary={"loaded":false,"resources":[],"sha256":"","error":"Native target shader has not been loaded"}
static var translated_code: String=""
const DEPTH_NEUTRAL_INSTALLED_CODE := "4fb57da7c6dddaa6aa0dcd4bc977bd38e59fefded57ccab8866b03d326644bd5"
static var _depth_neutral := false
const SHADER_UNIFORMS="""
global uniform int nwn_target_type;
global uniform int nwn_target_shape;
global uniform int nwn_target_flags;
global uniform vec2 nwn_target_size;
global uniform float nwn_target_range;
global uniform vec3 nwn_target_point;
global uniform vec3 nwn_target_player;
global uniform vec4 nwn_target_color;
global uniform int nwn_target_time_ms;
"""

# The desktop owns activation, pointer validation and the selected palette.
# CX reads those values directly and supplies its own installed shader.
static func use_alloy() -> void:
	reset()
	alloy_output = true
	translated_code = ""
	_depth_neutral = false
	source_profile = {"loaded": false, "resources": [], "sha256": "", "error": ""}

static func load_profile(catalog) -> bool:
	reset()
	alloy_output = false
	translated_code=""
	_depth_neutral=false
	var result: Dictionary=ShdSource.load(catalog,"inc_target",[])
	if result.has("error"):
		source_profile={"loaded":false,"resources":[],"sha256":"","error":str(result.error)}
		return false
	var source: String="#define POSITION_WORLD 1\n#define PI 3.14159265358979323846\n#define COLOR_WHITE vec4(1.0)\nvarying vec3 vPosWorld;\n"+str(result.source)
	var symbols: Dictionary=ShdSource.declared_symbols(source)
	if not symbols.has("ApplyTargetGroundHighlighting") or not symbols.has("targetShape"):
		source_profile={"loaded":false,"resources":result.resources,"sha256":result.sha256,"error":"Native target shader declarations are unavailable"}
		return false
	var adapted: Dictionary=_adapt_installed_source(source)
	if adapted.has("error"):
		source_profile={"loaded":false,"resources":result.resources,"sha256":result.sha256,"error":str(adapted.error)}
		return false
	translated_code=str(adapted.code)
	# The original translated profile changes only the returned RGB weight.
	# Other winning target source programs need their own depth proof.
	_depth_neutral=translated_code.sha256_text()==DEPTH_NEUTRAL_INSTALLED_CODE
	source_profile={"loaded":true,"resources":result.resources,"sha256":result.sha256,"cacheKey":ShdSource.fnv_cache_key(source),"error":"","translation":"Installed inc_target POSITION_WORLD functions adapted into the Godot spatial material"}
	return true

static func loaded() -> bool:return bool(source_profile.get("loaded",false))
static func preserves_opaque_depth() -> bool:return _depth_neutral
static func source_identity() -> String:return "inc_target:2069:"+str(source_profile.get("sha256","")) if loaded() else ""

static func ensure()->void:
	if alloy_output or registered:return
	RenderingServer.global_shader_parameter_add("nwn_target_type",RenderingServer.GLOBAL_VAR_TYPE_INT,0)
	RenderingServer.global_shader_parameter_add("nwn_target_shape",RenderingServer.GLOBAL_VAR_TYPE_INT,0)
	RenderingServer.global_shader_parameter_add("nwn_target_flags",RenderingServer.GLOBAL_VAR_TYPE_INT,0)
	RenderingServer.global_shader_parameter_add("nwn_target_size",RenderingServer.GLOBAL_VAR_TYPE_VEC2,Vector2.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_target_range",RenderingServer.GLOBAL_VAR_TYPE_FLOAT,0.0)
	RenderingServer.global_shader_parameter_add("nwn_target_point",RenderingServer.GLOBAL_VAR_TYPE_VEC3,Vector3.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_target_player",RenderingServer.GLOBAL_VAR_TYPE_VEC3,Vector3.ZERO)
	RenderingServer.global_shader_parameter_add("nwn_target_color",RenderingServer.GLOBAL_VAR_TYPE_VEC4,Vector4.ONE)
	RenderingServer.global_shader_parameter_add("nwn_target_time_ms",RenderingServer.GLOBAL_VAR_TYPE_INT,0)
	registered=true

static func tick(time_ms: int)->void:
	if not alloy_output and bool(current.get("enabled", false)):
		RenderingServer.global_shader_parameter_set("nwn_target_time_ms", posmod(time_ms, 86400000))

static func configure(enabled: bool, colors: Dictionary) -> void:
	preference_colors = colors.duplicate()
	if preference_enabled == enabled: return
	preference_enabled = enabled
	_publish_hover()

static func begin(preview: Dictionary, owner: int = 0) -> void:
	active_owner = owner
	active_preview = {}
	if not preview.is_empty():
		active_preview = {
			"flags": int(preview.get("flags", 0)), "shape": int(preview.get("shape", 0)),
			"size": Vector2(Descriptor.finite_float(preview.get("sizeX")), Descriptor.finite_float(preview.get("sizeY"))),
			"range": Descriptor.finite_float(preview.get("range")),
			"spellId": int(preview.get("spellId", -1)), "featId": int(preview.get("featId", -1)),
		}
	hover_type = 0
	activated_color = Palette.resolve(preference_colors, int(preview.get("flags", 0)))
	_publish_hover()

static func has_activation(owner: int) -> bool:
	return active_owner == owner and not active_preview.is_empty()

static func set_hover(kind: int, native_point: Vector3, native_player: Vector3, owner: int = 0) -> void:
	if not alloy_output: _set_hover(kind, native_point, owner, native_player)

static func set_alloy_hover(kind: int, native_point: Vector3, owner: int) -> void:
	if alloy_output: _set_hover(kind, native_point, owner)

static func _set_hover(kind: int, native_point: Vector3, owner: int, native_player: Variant = null) -> void:
	if not has_activation(owner): return
	if kind <= 0 or not native_point.is_finite() or (not alloy_output and not native_player.is_finite()):
		clear_hover(owner)
		return
	if hover_type == kind and hover_point == native_point and (alloy_output or player_point == native_player): return
	hover_type = kind
	hover_point = native_point
	if not alloy_output: player_point = native_player
	_publish_hover()

static func clear_hover(owner: int = 0) -> void:
	if active_owner != owner or hover_type == 0: return
	hover_type = 0
	_publish_hover()

static func reset(owner: int = 0) -> void:
	if owner != 0 and active_owner != owner: return
	active_preview.clear()
	clear_hover(active_owner)
	active_owner = 0

static func _publish_hover() -> void:
	if (not alloy_output and not loaded()) or hover_type == 0 or active_preview.is_empty():
		if not current.get("enabled", false) and not current.has("type"): return
		current = {"enabled": false}
		publications += 1
		if alloy_output: return
		RenderingServer.global_shader_parameter_set("nwn_target_type", 0)
		RenderingServer.global_shader_parameter_set("nwn_target_shape", 0)
		RenderingServer.global_shader_parameter_set("nwn_target_range", 0.0)
		return
	var flags: int = active_preview.flags
	var shape: int = active_preview.shape
	var spell_range: float = active_preview.range
	# 140704b40 preserves valid targeting while zeroing draw shape/range.
	if not preference_enabled or (flags & 32 and hover_type != 2): shape = 0
	if not preference_enabled: spell_range = 0.0
	var next := {
		"enabled": shape != 0 or spell_range != 0.0,
		"type": hover_type, "shape": shape, "range": spell_range, "flags": flags,
		"size": active_preview.size,
		"point": hover_point, "color": activated_color,
		"spellId": active_preview.spellId, "featId": active_preview.featId,
	}
	if not alloy_output: next.player = player_point
	if current == next: return
	if alloy_output:
		current = next
		publications += 1
		return
	ensure()
	for name in ["shape", "flags", "size", "range", "point", "player", "color", "type"]:
		if current.get(name) != next[name]:
			RenderingServer.global_shader_parameter_set("nwn_target_" + name, next[name])
	current = next
	publications += 1

static func snapshot()->Dictionary:
	return {"state":current.duplicate(true),"publications":publications,"registered":registered,"source":source_profile.duplicate(true)}

# Only the installed target functions and POSITION_WORLD stage are translated.
# Unsupported dependencies fail loading; they never execute stale fixed math.
static func _function_source(source: String,name: String) -> String:
	var pattern:=RegEx.new()
	if pattern.compile("(?m)\\b(?:float|mat4|void)\\s+"+name+"\\s*\\([^)]*\\)\\s*\\{")!=OK:return ""
	var match_row:=pattern.search(source)
	if match_row==null:return ""
	var start:=match_row.get_start()
	var opening:=source.find("{",start)
	var depth:=0
	for index in range(opening,source.length()):
		var point:=source.unicode_at(index)
		if point==123:depth+=1
		elif point==125:
			depth-=1
			if depth==0:return source.substr(start,index-start+1)
	return ""

static func _integer_define(source: String,name: String) -> String:
	var pattern:=RegEx.new()
	if pattern.compile("(?m)^\\s*#define\\s+"+name+"\\s+([0-9]+)\\b")!=OK:return ""
	var match_row:=pattern.search(source)
	return match_row.get_string(1) if match_row!=null else ""

static func _world_stage(source: String) -> String:
	const DIRECTIVE="#if POSITION_WORLD == 1"
	var start:=source.find(DIRECTIVE)
	if start<0:return ""
	var alternate:=source.find("#else",start+DIRECTIVE.length())
	var finish:=source.find("#endif",alternate+5) if alternate>=0 else -1
	if finish<0:return ""
	return source.substr(0,start)+source.substr(start+DIRECTIVE.length(),alternate-start-DIRECTIVE.length())+source.substr(finish+6)

static func _rewrite_tokens(source: String,replacements: Dictionary) -> String:
	var token:=RegEx.new()
	if token.compile("\\b[A-Za-z_]\\w*\\b")!=OK:return ""
	var out:="";var at:=0
	for match_row in token.search_all(source):
		out+=source.substr(at,match_row.get_start()-at)
		var name:=match_row.get_string()
		out+=str(replacements.get(name,name))
		at=match_row.get_end()
	return out+source.substr(at)

static func _rotation_columns(source: String) -> String:
	var constructor:=RegEx.create_from_string("\\breturn\\s+mat4\\s*\\(([^()]*)\\)\\s*;")
	var row:=constructor.search(source)
	if row==null:return ""
	var coefficients:=row.get_string(1).split(",")
	if coefficients.size()!=16:return ""
	for index in coefficients.size():
		coefficients[index]=coefficients[index].strip_edges()
		if coefficients[index].is_empty():return ""
	# GLSL supplied each column as four consecutive scalars. Godot requires
	# an explicit vec4 for each column in that same order.
	var columns:=PackedStringArray()
	for start in range(0,16,4):
		columns.append("vec4("+", ".join(coefficients.slice(start,start+4))+")")
	return source.substr(0,row.get_start())+"return mat4(\n\t"+",\n\t".join(columns)+");"+source.substr(row.get_end())

static func _adapt_installed_source(source: String) -> Dictionary:
	var names: Array[String]=["distanceToCone","distanceToRect","rotate","GetThrobStrength","ApplyTargetGroundHighlighting"]
	var replacements: Dictionary={
		"targetShape":"nwn_target_shape",
		"targetShapeSizeX":"nwn_target_size.x",
		"targetShapeSizeY":"nwn_target_size.y",
		"targetShapeSpellRange":"nwn_target_range",
		"targetObjectType":"nwn_target_type",
		"targetWorldCoords":"nwn_target_point",
		"playerPosition":"nwn_target_player",
		"worldtimerTimeOfDay":"nwn_target_time_ms",
		"targetShapeOriginOnSelf":"((nwn_target_flags & 16) != 0 ? 1 : 0)",
		"vPosWorld":"nwn_target_world"
	}
	for name in names:replacements[name]="nwn_target_source_"+name
	for name in ["TARGET_SHAPE_NONE","TARGET_SHAPE_SPHERE","TARGET_SHAPE_RECT","TARGET_SHAPE_CONE","TARGET_SHAPE_HSPHERE","TARGET_OBJECT_TYPE_NONE"]:
		var value:=_integer_define(source,name)
		if value.is_empty():return {"error":"Native target shader constant unavailable: "+name}
		replacements[name]=value
	var suffix:=RegEx.new()
	if suffix.compile("\\b([0-9]+\\.[0-9]+)f\\b")!=OK:return {"error":"Native target shader float-suffix matcher failed"}
	var comments:=RegEx.new()
	if comments.compile("(?m)//[^\\r\\n]*")!=OK:return {"error":"Native target shader comment matcher failed"}
	var declared: Dictionary=ShdSource.declared_symbols(source)
	var identifiers:=RegEx.new()
	if identifiers.compile("\\b[A-Za-z_]\\w*\\b")!=OK:return {"error":"Native target shader identifier matcher failed"}
	var local_constants: Dictionary={"outlineWidth":true,"sin30Degrees":true,"cos30Degrees":true,"PI":true}
	var functions:=PackedStringArray()
	for name in names:
		var body:=_function_source(source,name)
		if body.is_empty():return {"error":"Native target shader function unavailable: "+name}
		body=comments.sub(body,"",true)
		if name=="ApplyTargetGroundHighlighting":
			if not body.contains("inout vec4 FragmentColor"):return {"error":"Native target shader output signature is unsupported"}
			body=body.replace("inout vec4 FragmentColor","inout vec4 FragmentColor, vec3 nwn_target_world")
			body=_world_stage(body)
			if body.is_empty():return {"error":"Native target shader world-position stage is unsupported"}
		body=body.replace("COLOR_WHITE.rgb","vec3(1.0)")
		body=body.replace("targetShapeColour.rgb","nwn_target_color.rgb")
		body=body.replace("targetShapeColour.a","nwn_target_color.a")
		body=suffix.sub(body,"$1",true)
		if name=="rotate":
			body=_rotation_columns(body)
			if body.is_empty():return {"error":"Native target shader rotation coefficients are unsupported"}
		for identifier in identifiers.search_all(body):
			var symbol:=identifier.get_string()
			if declared.has(symbol) and not replacements.has(symbol) and not local_constants.has(symbol):
				return {"error":"Native target shader symbol is unsupported: "+symbol}
		body=_rewrite_tokens(body,replacements)
		if body.is_empty() or body.contains("#") or body.contains("targetShapeColour") or body.contains("vPosView") or body.contains("m_view_inv") or body.contains("gl_"):
			return {"error":"Native target shader contains unsupported stage syntax: "+name}
		functions.append(body)
	return {"code":SHADER_UNIFORMS+"\n".join(functions)+"""
vec3 nwn_target_overlay(vec3 godot_world){
 vec3 nwn_target_world=vec3(godot_world.x,-godot_world.z,godot_world.y);
 vec4 nwn_target_fragment=vec4(0.0);
 nwn_target_source_ApplyTargetGroundHighlighting(nwn_target_fragment,nwn_target_world);
 return nwn_target_fragment.rgb;
}
"""}

static func code()->String:
	if loaded() and not translated_code.is_empty():return translated_code
	# Materials can be built before the installed catalog opens. A disabled
	# preview has no visual output; loading a source changes the shader key.
	return SHADER_UNIFORMS+"vec3 nwn_target_overlay(vec3 unused_world){return vec3(0.0);}\n"
