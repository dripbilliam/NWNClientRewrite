extends RefCounted

# The TerrainSurface owner validates and classifies each resident WOK once.

# Client-drive projection of the original WOK's classified collision faces.
# The shared tile parser retains every source face for height and rendering.
const BORDER:=-2
const NO_NEIGHBOR:=-3
static func f(value: float)->float:return Vector3(value,0.0,0.0).x
static func _inside(x: float,y: float,low_x: float,low_y: float,high_x: float,high_y: float)->bool:
	return x>=low_x and x<=high_x and y>=low_y and y<=high_y
static func _clip_endpoint(entry: bool,x1: float,y1: float,x2: float,y2: float,low_x: float,low_y: float,high_x: float,high_y: float)->Variant:
	var x:=x1 if entry else x2;var y:=y1 if entry else y2
	if _inside(x,y,low_x,low_y,high_x,high_y):return [x,y]
	var vertical:=x1==x2;var horizontal:=y1==y2
	var edge_x:=x2;var at_y:=x2
	if not vertical:
		edge_x=(high_x if x2<x1 else low_x) if entry else (high_x if x1<x2 else low_x)
		at_y=f(f(f(f(y2-y1)/f(x2-x1))*f(edge_x-x1))+y1)
	if not vertical and at_y>=low_y and at_y<=high_y:return [edge_x,at_y]
	var edge_y:=x2;var at_x:=x2
	if not horizontal:
		edge_y=(high_y if y2<y1 else low_y) if entry else (high_y if y1<y2 else low_y)
		at_x=f(f(f(f(x2-x1)/f(y2-y1))*f(edge_y-y1))+x1)
	if not horizontal and at_x>=low_x and at_x<=high_x:return [at_x,edge_y]
	return null
static func clip_tile_line(tile_x: int,tile_y: int,start: Array,end: Array)->Dictionary:
	for value in start+end:
		if not is_finite(float(value)):return {"error":"Native tile clipping inputs are unavailable"}
	var x1:=f(float(start[0]));var y1:=f(float(start[1]));var x2:=f(float(end[0]));var y2:=f(float(end[1]))
	var low_x:=f(f(float(tile_x))*10.0);var low_y:=f(f(float(tile_y))*10.0)
	var high_x:=f(10.0+low_x);var high_y:=f(10.0+low_y)
	var entry: Variant=_clip_endpoint(true,x1,y1,x2,y2,low_x,low_y,high_x,high_y)
	var exit_point: Variant=_clip_endpoint(false,x1,y1,x2,y2,low_x,low_y,high_x,high_y)
	return {"status":1 if entry!=null and exit_point!=null else 0,"entry":entry,"exit":exit_point}
static func _sides(triangle: Array,point: Array)->Array:
	var result: Array=[]
	for edge in 3:
		var a: Array=triangle[edge];var b: Array=triangle[(edge+1)%3]
		result.append(f(f(f(float(b[0])-float(a[0]))*f(float(point[1])-float(a[1])))+f(f(float(a[1])-float(b[1]))*f(float(point[0])-float(a[0]))))>=0)
	return result
static func _include_height(result: Dictionary,height: float)->void:
	if height>=float(result.maxHeight):result.maxHeight=height
	elif height<=float(result.minHeight):result.minHeight=height
static func _plane_height(normal: Array,constant: float,point: Array)->float:
	var nx:=f(float(normal[0]));var ny:=f(float(normal[1]));var nz:=f(float(normal[2]))
	return 0.0 if nz==0.0 else f(-f(f(f(ny*f(float(point[1])))+f(f(nx*f(float(point[0])))+f(constant)))/nz))
static func _turn_local(point: Vector2, orientation: int) -> Vector2:
	match orientation:
		1: return Vector2(point.y,10.0-point.x)
		2: return Vector2(10.0-point.x,10.0-point.y)
		3: return Vector2(10.0-point.y,point.x)
	return point

static func _turned(point: Array, origin: Vector2, orientation: int) -> Array:
	var local := Vector2(point[0],point[1]) - origin
	var result := origin + _turn_local(local,orientation)
	return [result.x,result.y]
static func _between(value: float,a: float,b: float)->bool:
	return value>=minf(a,b) and value<=maxf(a,b)
static func _intersect(start: Array,end: Array,edge_start: Array,edge_end: Array)->Variant:
	var x1:=f(float(start[0]));var y1:=f(float(start[1]));var x2:=f(float(end[0]));var y2:=f(float(end[1]))
	var x3:=f(float(edge_start[0]));var y3:=f(float(edge_start[1]));var z3:=f(float(edge_start[2]))
	var x4:=f(float(edge_end[0]));var y4:=f(float(edge_end[1]));var z4:=f(float(edge_end[2]))
	var x:=0.0;var y:=0.0
	if x1!=x2:
		var slope:=f(f(y2-y1)/f(x2-x1))
		if x3==x4:
			x=x3;y=f(f(y1-f(x1*slope))+f(x3*slope))
			if not _between(y,y1,y2) or not _between(x,x1,x2) or not _between(y,y3,y4):return null
		else:
			var edge_slope:=f(f(y4-y3)/f(x4-x3))
			if slope==edge_slope:return null
			var edge_constant:=f(y3-f(x3*edge_slope))
			x=f(f(edge_constant-f(y1-f(x1*slope)))*f(1.0/f(slope-edge_slope)))
			y=f(f(x*edge_slope)+edge_constant)
			if not _between(x,x3,x4) or not _between(x,x1,x2):return null
	else:
		if x3==x4:return null
		x=x1
		var slope:=f(f(y4-y3)/f(x4-x3))
		y=f(f(y3-f(x3*slope))+f(x1*slope))
		if not _between(y,y3,y4) or not _between(x,x3,x4) or not _between(y,y1,y2):return null
	var fraction:=f(f(y-y3)/f(y4-y3)) if absf(f(x3-x4))<absf(f(y3-y4)) else f(f(x-x3)/f(x4-x3))
	return [x,y,f(f(f(z4-z3)*fraction)+z3)]

# Each bit is the same signed edge test as _sides. Vector2 rounds each
# difference and product to float32 before the sum on this single-precision
# client. An entry lookup only needs to know whether all three edges pass.
static func _walk_sides(vertices: Array, indices: Array, x: float, y: float, require_all: bool) -> int:
	var mask := 0
	var a: Array = vertices[int(indices[0])]
	for edge in 3:
		var b: Array = vertices[int(indices[(edge+1)%3])]
		var slope := Vector2(float(b[0])-float(a[0]),float(a[1])-float(b[1]))
		var terms := slope * Vector2(y-float(a[1]),x-float(a[0]))
		if f(terms.x + terms.y) >= 0.0:
			mask |= 1 << edge
		elif require_all:
			return 0
		a = b
	return mask

static func _packed_sides(edges: PackedVector3Array, face: int, x: float, y: float) -> int:
	var i := face * 4
	var terms := edges[i+2] * (Vector3(y,y,y) - edges[i+1]) + edges[i+3] * (Vector3(x,x,x) - edges[i])
	return int(terms.x >= 0.0) | (int(terms.y >= 0.0) << 1) | (int(terms.z >= 0.0) << 2)

static func clipped_tile_line(mesh: Dictionary,tile_x: int,tile_y: int,start: Array,end: Array,on_warning: Callable=Callable(),entry_hint: Variant=null)->Dictionary:
	if not mesh.get("adjacency") is Array or mesh.adjacency.size()!=mesh.faces.size() or not mesh.get("normals") is Array or mesh.normals.size()!=mesh.faces.size() or not mesh.get("constants") is Array or mesh.constants.size()!=mesh.faces.size():
		return {"error":"Native tile mesh adjacency or cached planes are unavailable"}
	var clipped: Dictionary=clip_tile_line(tile_x,tile_y,start,end)
	if clipped.has("error"):return clipped
	var result: Dictionary=clipped
	var intersects: bool = int(clipped.status) != 0
	result.status=0;result.minHeight=0.0;result.maxHeight=0.0
	if not intersects:return result
	var origin_x:=f(f(float(tile_x))*10.0);var origin_y:=f(f(float(tile_y))*10.0)
	var destination: Array=[f(f(float(end[0]))-origin_x),f(f(float(end[1]))-origin_y),0.0]
	var current: Array=[f(float(clipped.entry[0])-origin_x),f(float(clipped.entry[1])-origin_y),0.0]
	return _walk_clipped(mesh,current,destination,result,on_warning,entry_hint)

static func _walk_clipped(mesh: Dictionary,current: Array,destination: Array,result: Dictionary,on_warning: Callable,entry_hint: Variant)->Dictionary:
	var face:=-1
	var edges: PackedVector3Array = mesh.get("walk_edges",PackedVector3Array())
	# A blocked slide typically tests dozens of endpoints from exactly the
	# same start. Its first containing face and height are endpoint-independent.
	# Match the actual clipped, rotated point and the immutable WOK plan.
	var memo: bool = entry_hint != null and mesh.is_read_only()
	if memo and is_same(entry_hint.get("mesh"),mesh) and entry_hint.x == current[0] and entry_hint.y == current[1]:
		face = entry_hint.face
		if face >= 0:current[2] = entry_hint.height
	else:
		for index in mesh.faces.size():
			var mask := _packed_sides(edges,index,current[0],current[1]) if not edges.is_empty() else _walk_sides(mesh.vertices,mesh.faces[index],current[0],current[1],true)
			if mask == 7:
				face = index
				current[2] = _plane_height(mesh.normals[face],float(mesh.constants[face]),current)
				break
		if memo:
			entry_hint.mesh = mesh
			entry_hint.x = current[0]
			entry_hint.y = current[1]
			entry_hint.face = face
			entry_hint.height = current[2]
	if face<0:return result
	var count:=0
	while face>=0:
		if count>=512:
			if on_warning.is_valid():on_warning.call("Native tile triangle walk exceeded 512 iterations")
			return result
		if count==0:result.minHeight=current[2];result.maxHeight=current[2]
		else:_include_height(result,float(current[2]))
		var indices: Array = mesh.faces[face]
		var inside := _packed_sides(edges,face,destination[0],destination[1]) if not edges.is_empty() else _walk_sides(mesh.vertices,indices,destination[0],destination[1],false)
		if inside==0:return result
		if inside==7:
			_include_height(result,_plane_height(mesh.normals[face],float(mesh.constants[face]),destination))
			result.status=1
			return result
		var next: Variant=null;var neighbor:=NO_NEIGHBOR
		for edge in range(2,-1,-1):
			if inside & (1 << edge):continue
			next=_intersect(current,destination,mesh.vertices[int(indices[edge])],mesh.vertices[int(indices[(edge+1)%3])])
			if next!=null:neighbor=int(mesh.adjacency[face][edge]);break
			if inside==3 or inside==5 or inside==6:return result
		if next==null:return result
		current=next;face=neighbor
		if face>=mesh.faces.size():return {"error":"Native tile adjacency is invalid"}
		if face<0 and count+1>=512:
			if on_warning.is_valid():on_warning.call("Native tile triangle walk exceeded 512 iterations")
			return result
		count+=1
	if face==BORDER:_include_height(result,float(current[2]));result.status=1
	return result

# Both endpoints inside a prepared tile clip to themselves, even when
# crossing faces. Keep both world-space rounding steps around the rotation.
# A boundary crossing or an unprepared mesh needs the full clipping path.
static func preview_interior(tile: Dictionary, start: Vector2, end: Vector2, hint: Dictionary) -> Dictionary:
	var mesh: Dictionary = tile.mesh
	var orientation: int = tile.orientation
	var offset: float = tile.heightOffset
	if not mesh.has("walk_edges") or orientation < 0 or orientation > 3 or not is_finite(offset):
		return {}
	var origin := Vector2(tile.x,tile.y) * 10.0
	var a := (origin + _turn_local(start - origin,orientation)) - origin
	var b := (origin + _turn_local(end - origin,orientation)) - origin
	if not _inside(a.x,a.y,0,0,10,10) or not _inside(b.x,b.y,0,0,10,10):
		return {}
	var walk := _walk_clipped(mesh,[a.x,a.y,0.0],[b.x,b.y,0.0],
		{"status":0,"minHeight":0.0,"maxHeight":0.0},Callable(),hint)
	if walk.has("error"): return {"status":-1}
	if walk.status == 0: return {"status":0}
	var inverse := (-orientation) & 3
	return {"status":1,"entry":origin+_turn_local(a,inverse),"exit":origin+_turn_local(b,inverse),
		"minimum_z":f(walk.minHeight+offset),"maximum_z":f(walk.maxHeight+offset)}

static func clipped_area_tile_line(tile: Dictionary,start: Array,end: Array,on_warning: Callable=Callable(),entry_hint: Variant=null)->Dictionary:
	if not tile.get("mesh") is Dictionary:return {"error":"Native area tile surface mesh is unavailable"}
	if not is_finite(float(tile.get("heightOffset",NAN))):return {"error":"Native tile height offset is unavailable"}
	var orientation:=int(tile.get("orientation",-1))
	if orientation<0 or orientation>3:return {"error":"Native tile orientation/location is unavailable"}
	var origin := Vector2(tile.x,tile.y) * 10.0
	var canonical_start := _turned(start,origin,orientation)
	var canonical_end := _turned(end,origin,orientation)
	var result:=clipped_tile_line(tile.mesh,int(tile.x),int(tile.y),canonical_start,canonical_end,on_warning,entry_hint)
	if result.has("error"):return result
	var inverse := (-orientation) & 3
	if result.entry!=null:result.entry=_turned(result.entry,origin,inverse)
	if result.exit!=null:result.exit=_turned(result.exit,origin,inverse)
	result.minHeight=f(float(result.minHeight)+f(float(tile.heightOffset)))
	result.maxHeight=f(float(result.maxHeight)+f(float(tile.heightOffset)))
	return result

# A blocked slide sweeps many small rectangles over one tile. Once the
# second sweep arrives, keep only faces near its origin, in source order.
# The exact rectangle and height checks below still run on every candidate.
static func _nearby_faces(denied: Dictionary, hint: Dictionary, x: float, y: float, min_x: float, min_y: float, max_x: float, max_y: float) -> Variant:
	if not is_same(hint.get("denied"),denied):
		hint.denied = denied
		hint.nearby = null
		return null
	if hint.nearby == null:
		var bounds: PackedFloat64Array = denied.bounds
		var nearby := PackedInt32Array()
		var left := x - 2.0
		var right := x + 2.0
		var bottom := y - 2.0
		var top := y + 2.0
		for i: int in denied.faces.size():
			var j := i * 6
			if bounds[j] > right or bounds[j+1] > top or bounds[j+3] < left or bounds[j+4] < bottom:
				continue
			nearby.append(i)
		hint.nearby = nearby
		hint.left = left
		hint.right = right
		hint.bottom = bottom
		hint.top = top
	if min_x >= hint.left and max_x <= hint.right and min_y >= hint.bottom and max_y <= hint.top:
		return hint.nearby
	return null

static func no_denied_tile_polygons(mesh: Dictionary,start: Array,end: Array,low: float,high: float,radius: float,flag: int,initial_inside: Variant=[null,null,null],clamp_radius: bool=true,intersect: Callable=Callable(),scratch_label: String="tile",hint: Variant=null)->Variant:
	if not mesh.get("denied") is Dictionary:return {"error":"Native denied tile surface geometry is unavailable"}
	if not initial_inside is Array or initial_inside.size()!=3:return {"error":"Native tile collision flags are unavailable"}
	var x1:=f(float(start[0]));var y1:=f(float(start[1]));var x2:=f(float(end[0]));var y2:=f(float(end[1]))
	low=f(low);high=f(high);radius=f(radius)
	if clamp_radius and flag==0 and radius>f(0.1) and radius<=f(0.65):radius=f(0.1)
	if x1==x2 and y1==y2 or low>high:return 1
	var entry := Vector2(x1,y1)
	var finish := Vector2(x2,y2)
	var delta := finish - entry
	var squares := delta * delta
	var length := f(sqrt(f(squares.x + squares.y)))
	var forward := Vector2(delta.x/length,delta.y/length) * radius
	var lateral := Vector2(-forward.y,forward.x)
	var rectangle := [entry + lateral, (finish + lateral) + forward, (finish - lateral) + forward, entry - lateral]
	var quadrant:=3 if x2<x1 and y2<y1 else 2 if x2<x1 else 1 if y1<=y2 else 0
	var max_x:=float(rectangle[(quadrant+1)&3][0]);var max_y:=float(rectangle[quadrant][1])
	var min_x:=float(rectangle[(quadrant-1)&3][0]);var min_y:=float(rectangle[(quadrant-2)&3][1])
	var faces: Array = mesh.denied.faces
	var bounds: Variant = mesh.denied.get("bounds")
	var nearby: Variant = null
	if hint != null and faces.size() >= 12 and bounds is PackedFloat64Array and mesh.denied.is_read_only():
		nearby = _nearby_faces(mesh.denied,hint,x1,y1,min_x,min_y,max_x,max_y)
		if nearby != null and nearby.is_empty(): return 1
	var inside: Array=initial_inside.duplicate()
	var uncertain:=false
	var count: int = faces.size() if nearby == null else nearby.size()
	for i in count:
		var index: int = i if nearby == null else nearby[i]
		if bounds != null:
			var offset := index * 6
			if bounds[offset] > max_x or bounds[offset+1] > max_y or bounds[offset+2] > high \
					or bounds[offset+3] < min_x or bounds[offset+4] < min_y or bounds[offset+5] < low:
				continue
		var triangle: Array=[]
		for vertex_index in faces[index]:triangle.append(mesh.denied.vertices[int(vertex_index)])
		if bounds == null:
			# Doors and external collision fixtures may supply raw triangles.
			var reaches_min_x:=false;var reaches_min_y:=false;var reaches_max_x:=false;var reaches_max_y:=false;var reaches_low:=false;var reaches_high:=false
			for vertex in triangle:
				if float(vertex[0])<=max_x:reaches_min_x=true
				if float(vertex[1])<=max_y:reaches_min_y=true
				if float(vertex[0])>=min_x:reaches_max_x=true
				if float(vertex[1])>=min_y:reaches_max_y=true
				if float(vertex[2])<=high:reaches_low=true
				if float(vertex[2])>=low:reaches_high=true
			if not (reaches_min_x and reaches_min_y and reaches_max_x and reaches_max_y and reaches_low and reaches_high):continue
		var edges: Array=[1,1,1]
		for edge in 4:
			var a: Vector2=rectangle[edge];var b: Vector2=rectangle[(edge+1)&3]
			var side: Array=[]
			for vertex in triangle:
				side.append(f(f(f(float(vertex[1])-float(a[1]))*f(float(a[0])-float(b[0])))+f(f(float(vertex[0])-float(a[0]))*f(float(b[1])-float(a[1]))))>=0)
			for vertex in 3:
				if not side[vertex]:inside[vertex]=0
				if not side[vertex] and not side[(vertex+1)%3]:edges[vertex]=0
		for vertex in 3:
			if inside[vertex]==1:return 0
			if inside[vertex]==null:uncertain=true
			if edges[vertex]!=1:continue
			for edge in 4:
				var start_edge: Array=[rectangle[edge].x,rectangle[edge].y,0.0]
				var end_edge: Array=[rectangle[(edge+1)&3].x,rectangle[(edge+1)&3].y,0.0]
				var crossing: Variant=intersect.call(start_edge,end_edge,triangle[vertex],triangle[(vertex+1)%3]) if intersect.is_valid() else _intersect(start_edge,end_edge,triangle[vertex],triangle[(vertex+1)%3])
				if crossing!=null:return 0
		if _sides(triangle,[rectangle[0].x,rectangle[0].y]).all(func(value):return bool(value)):return 0
	if uncertain:return {"error":"Native "+scratch_label+" collision result depends on uninitialized inside-flag stack state"}
	return 1

static func no_denied_area_tile_polygons(tile: Dictionary,start: Array,end: Array,low: float,high: float,radius: float,flag: int,initial_inside: Array=[null,null,null],hint: Variant=null)->Variant:
	if not tile.get("mesh") is Dictionary or not is_finite(float(tile.get("heightOffset",NAN))):return {"error":"Native area tile collision mesh is unavailable"}
	var orientation:=int(tile.get("orientation",-1))
	if orientation<0 or orientation>3:return {"error":"Native tile orientation is unavailable"}
	var origin := Vector2(tile.x,tile.y) * 10.0
	var a := _turn_local(Vector2(start[0],start[1])-origin,orientation)
	var b := _turn_local(Vector2(end[0],end[1])-origin,orientation)
	return no_denied_tile_polygons(tile.mesh,[a.x,a.y],[b.x,b.y],f(f(low)-float(tile.heightOffset)),f(f(high)-float(tile.heightOffset)),radius,flag,initial_inside,true,Callable(),"tile",hint)
