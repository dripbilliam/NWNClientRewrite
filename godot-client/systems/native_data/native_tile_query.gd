extends RefCounted
# Exact finite native area7daef0 tile-state query. Caller owns canonical tiles.
const Tiles = preload("res://systems/native_data/native_tile_visibility.gd")
# Color channels are binary32 even on builds where Vector2 is wide.
const SEAM := Color(0.0001,9.9999,0.0)

static func _unavailable() -> Dictionary:
	return {"available":false,"revealed":null,"tile_index":null,"neighbor_index":null,"reason":"native-tile-query-unavailable"}

static func _tile(width: int, height: int, x: int, y: int) -> int:
	return y * width + x if x >= 0 and y >= 0 and x < width and y < height else -1
static func read(flags: Variant, width: Variant, height: Variant, states: Variant, native_position: Variant) -> Dictionary:
	if not Tiles._integer(flags, -2147483648, 4294967295): return _unavailable()
	if (int(flags) & 3) == 0: return {"available":true,"revealed":true,"tile_index":null,"neighbor_index":null,"reason":"native-area-flag-bypass"}
	if not Tiles._integer(width,1,Tiles.MAX_TILES) or not Tiles._integer(height,1,Tiles.MAX_TILES) or width * height > Tiles.MAX_TILES: return _unavailable()
	if not states is Array or states.size() != int(width) * int(height) or not native_position is Array or native_position.size() < 2: return _unavailable()
	var px: Variant = native_position[0]
	var py: Variant = native_position[1]
	if not (px is int or px is float) or not (py is int or py is float): return _unavailable()
	var point := Color(float(px),float(py),0.0)
	if not is_finite(point.r) or not is_finite(point.g): return _unavailable()
	var quotient := Color(point.r / 10.0,point.g / 10.0,0.0)
	var qx := quotient.r
	var qy := quotient.g
	# CVTTSS2SI overflow/NaN exceptional inputs are not invented as valid tiles.
	if qx < -2147483648.0 or qx >= 2147483648.0 or qy < -2147483648.0 or qy >= 2147483648.0: return _unavailable()
	var x := int(qx)
	var y := int(qy)
	# At 1407daf41..1407daf5b the product is rounded before subtraction.
	var origin := Color(float(x) * 10.0,float(y) * 10.0,0.0)
	var offset := Color(point.r - origin.r,point.g - origin.g,0.0)
	var neighbor := -1
	# Original chooses at most ONE seam neighbor, X before Y.
	if offset.r <= SEAM.r and x >= 1: neighbor = _tile(int(width),int(height),x - 1,y)
	elif offset.r >= SEAM.g and x < int(width): neighbor = _tile(int(width),int(height),x + 1,y)
	elif offset.g <= SEAM.r and y >= 1: neighbor = _tile(int(width),int(height),x,y - 1)
	elif offset.g >= SEAM.g and y < int(height): neighbor = _tile(int(width),int(height),x,y + 1)
	var current := _tile(int(width),int(height),x,y)
	if current < 0: return {"available":true,"revealed":true,"tile_index":null,"neighbor_index":neighbor if neighbor >= 0 else null,"reason":"native-invalid-current-tile-bypass"}
	if not Tiles._integer(states[current],-2147483648,2147483647): return _unavailable()
	var revealed: bool = int(states[current]) != 0
	if not revealed and neighbor >= 0:
		if not Tiles._integer(states[neighbor],-2147483648,2147483647): return _unavailable()
		revealed = int(states[neighbor]) != 0
	return {"available":true,"revealed":revealed,"tile_index":current,"neighbor_index":neighbor if neighbor >= 0 else null,"reason":"native-current-and-one-seam-tile"}
