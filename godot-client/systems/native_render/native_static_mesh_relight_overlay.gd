extends RefCounted

const Target := preload("res://systems/native_render/native_target_preview_shader.gd")
const Keyhole := preload("res://systems/native_render/native_keyhole_shader.gd")
const FRAGMENT_OUTPUT := "ALBEDO=OUTPUT_IS_SRGB?result:sign(result)*pow(abs(result),vec3(2.2));"
const VERTEX := "void vertex(){"

static func apply(program: String, target: bool, keyhole: bool, direction_carrier: bool = false) -> String:
	if not target and not keyhole:
		return program
	if program.count(FRAGMENT_OUTPUT)!=1 or program.count(VERTEX)!=1:
		return ""
	var inputs := ""
	var vertex := VERTEX
	var fragment := "vec3 stock_world_pixel=(INV_VIEW_MATRIX*vec4(VERTEX,1.0)).xyz;\n "
	if target:
		Target.ensure()
		inputs += Target.code()
		fragment += "result=mix(result,vec3(1.0),nwn_target_overlay(stock_world_pixel));\n "
	if keyhole:
		inputs += Keyhole.code(direction_carrier)
		if direction_carrier:
			# Forward+ keeps each float varying in its own interface location.
			# Reuse the spare fourth component of the mapped legacy direction.
			const DIRECTION := "varying vec3 stock_baked_direction_view;"
			if program.count(DIRECTION)!=1:
				return ""
			program = program.replace(DIRECTION, """varying vec4 stock_baked_direction_and_keyhole;
#define stock_baked_direction_view stock_baked_direction_and_keyhole.xyz
#define nwn_keyhole_offset stock_baked_direction_and_keyhole.w
""")
		vertex += """
 nwn_keyhole_offset=nwn_keyhole_begin((MODELVIEW_MATRIX*vec4(VERTEX,1.0)).xyz,
   MODEL_MATRIX,INV_VIEW_MATRIX,MAIN_CAM_INV_VIEW_MATRIX);
"""
		fragment += "result*=nwn_keyhole_factor(VERTEX,stock_world_pixel,FRAGCOORD.xy,VIEWPORT_SIZE);\n "
	return program.replace(VERTEX,inputs+"\n"+vertex).replace(FRAGMENT_OUTPUT,fragment+FRAGMENT_OUTPUT)
