extends RefCounted
# Original CPanelAreaMap894720/893030/892010. Data plan only; no UI/protocol owner.
const M=preload("res://systems/native_render/particle_math.gd")
const PIXELS=[8,16,32]
const TOOLS={"pinbutton":"ctl_map_pinsrc","upbutton":"ctl_map_zoomin","downbutton":"ctl_map_zoomout","xbutton":"ctl_btn_x"}
const TOOLTIPS={"pinbutton":0x10807,"upbutton":0x10808,"downbutton":0x10809}
static func frame(width: int,height: int,level: int,caps: Vector2i) -> Dictionary:
	if width<1 or height<1 or width>1024 or height>1024 or level<0 or level>=PIXELS.size() or caps.x<1 or caps.y<1: return {"error":"Invalid original map frame input"}
	var pixels: int=PIXELS[level]
	var columns:=maxi(4,mini(caps.x,(width*pixels+8)/16)); var rows:=maxi(2,mini(caps.y,(height*pixels+8)/16))
	return {"error":"","resource":"pnl_mapgen_%dx%d"%[columns,rows],"columns":columns,"rows":rows,"pixels":pixels,"zoom_in":level<2,"zoom_out":level>0}
static func local_to_world(width: int,height: int,pixels: int,local: Array) -> Array:
	if width<1 or height<1 or pixels not in PIXELS or local.size()!=3: return []
	for value in local:
		if not is_finite(float(value)): return []
	var unit:=M.f(M.f(float(pixels))*M.f(0.01))
	var x:=M.f(M.f(M.f(M.f(float(width))*unit)*M.f(0.5))+M.f(local[0]))
	var y:=M.f(M.f(M.f(M.f(float(height))*unit)*M.f(0.5))+M.f(local[1]))
	x=M.f(x*M.f(10)); y=M.f(y*M.f(10)); var z:=M.f(M.f(local[2])*M.f(10)); var inverse:=M.f(M.f(1)/unit)
	return [M.f(x*inverse),M.f(y*inverse),M.f(z*inverse)]
