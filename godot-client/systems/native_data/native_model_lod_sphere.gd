extends RefCounted

const Lod := preload("res://systems/native_data/native_model_lod_data.gd")

# The first active tile root has retained only its authored anchor and the
# admitted dynamic branch. Parked alternate trees remain full Model roots.
static func authored_tile_primary(model: Dictionary, mdl: PackedByteArray, dynamic_root: int) -> Dictionary:
	var nodes: Array = model.nodes
	if dynamic_root <= 0 or dynamic_root >= nodes.size() or int(nodes[dynamic_root].parent) != 0:
		return {}
	var parts := [nodes[0], nodes[dynamic_root]]
	var mapped_indices := {dynamic_root: 1}
	for source_index in range(dynamic_root + 1, nodes.size()):
		var parent := int(nodes[source_index].parent)
		if not mapped_indices.has(parent):
			continue
		var part: Dictionary = nodes[source_index].duplicate()
		part.parent = mapped_indices[parent]
		mapped_indices[source_index] = parts.size()
		parts.append(part)
	var sliced := model.duplicate()
	sliced.nodes = parts
	return authored(sliced, mdl)

# Selected pure binary model trees can provide the exact initial stock Gob
# sphere. Animated emitters, inherited nodes, and in-place MDL mutation need
# their existing live Part owners instead of this immutable preparation.
static func authored(model: Dictionary, mdl: PackedByteArray, direct_rigid_animation: bool=false) -> Dictionary:
	var parts: Array=model.get("nodes",[])
	if parts.is_empty() or mdl.size()<140 or mdl.decode_u32(0)!=0:return {}
	if direct_rigid_animation:
		if not str(model.get("supermodel","")).to_lower() in ["","null","****"]:return {}
		if not model.get("rig_asset",{}).get("nativeAnimation",{}).has("parts"):return {}
	elif mdl.decode_u32(136)!=0 or not model.get("animations",{}).is_empty():
		return {}
	var definitions:=rigid_definitions(model,mdl)
	if definitions.is_empty(): return {}
	var result:=evaluate(definitions)
	if direct_rigid_animation:result.animated_parts=definitions
	return result

static func rigid_definitions(model: Dictionary, mdl: PackedByteArray, stock_gob_profile: bool=false, static_dangly: bool=false) -> Array[Dictionary]:
	var parts: Array=model.get("nodes",[])
	var binary:=mdl.size()>=140 and mdl.decode_u32(0)==0
	if parts.is_empty() or not binary and not model.get("stock_gob_shadow_model_radius") is float:return []
	var allow_terminal_emitters: bool=stock_gob_profile and binary and model.get("classification_flags") in [0,8]
	var allow_skin_bounds: bool=stock_gob_profile and binary and model.get("classification_flags")==4
	var allow_effect_dangly: bool=stock_gob_profile and binary and model.get("classification_flags")==1
	var definitions: Array[Dictionary]=[]
	for index in parts.size():
		var part: Dictionary=parts[index]
		if part.has("reference") or part.has("light") and not part.light.is_empty():return []
		if part.has("emitter"):
			# Part::GetMinimumSphere only adds emitter radius when owner
			# classification bit 0 is set. Binary class 0 items and class 8
			# doors retain terminal emitter poses without mesh geometry.
			if not allow_terminal_emitters or index==0 or part.flags!=5 or not part.mesh.is_empty():
				return []
		var flags: int=part.get("flags",0)
		var skin_bounds_only: bool=allow_skin_bounds and flags==97 and part.has("skin") and part.mesh.get("render",false)
		# Stock Dangly projection uses the authored TriMesh vertex pool.
		var projectable_dangly: bool=(allow_effect_dangly or static_dangly) and flags==289 and part.mesh.get("render",false)
		if flags & (64|128|256) and not skin_bounds_only and not projectable_dangly:return []
		var parent:=int(part.get("parent",-1))
		if index==0:
			if parent!=-1:return []
		else:
			if parent<0 or parent>=index or (allow_terminal_emitters and parts[parent].has("emitter")) \
				or definitions[parent].get("skin_bounds_only",false):return []
			definitions[parent].children.append(index)
		var row:={"children":[],"position":vector(part.position),"rotation":quaternion(part.orientation),"mesh":{}}
		var mesh: Dictionary=part.get("mesh",{})
		if not mesh.is_empty():
			if binary:
				# The serialized bounds follow the authored min at +0x14.
				var radius_offset:=int(mesh.get("native_bounds_offset",-1))+0x18
				if not mesh.get("native_bounds_available",false) or radius_offset<12 or radius_offset>mdl.size()-16:return []
				var radius:=mdl.decode_float(radius_offset)
				var center:=Vector3(mdl.decode_float(radius_offset+4),mdl.decode_float(radius_offset+8),mdl.decode_float(radius_offset+12))
				if not center.is_finite() or not is_finite(radius) or radius<0.0:return []
				row.mesh={"center":center,"radius":radius}
			else:
				var clothing: Dictionary=part.get("stock_ascii_shadow",{})
				if not stock_gob_profile or clothing.is_empty():return []
				row.mesh=clothing.sphere
				skin_bounds_only=clothing.get("skin_bounds_only",false)
		if skin_bounds_only:
			if index==0 or row.mesh.is_empty():return []
			# Skin shares the authored minimum sphere with TriMesh, but its
			# own Project call is skipped by Gob::PartVolumeProject.
			row.skin_bounds_only=true
		definitions.append(row)
	return definitions

static func evaluate(definitions: Array[Dictionary], pose=null) -> Dictionary:
	var parts: Array=pose.parts if pose!=null else []
	if pose!=null and parts.size()!=definitions.size():return {}
	var spheres: Array[Dictionary]=[]
	spheres.resize(definitions.size())
	for index in range(definitions.size()-1,-1,-1):
		var merged := {"center":Vector3.ZERO,"radius":0.0}
		for child: int in definitions[index].children:
			var sphere: Dictionary=spheres[child]
			var child_position: Vector3=definitions[child].position if pose==null else stored_position(parts[child].view)
			var child_rotation: Quaternion=definitions[child].rotation if pose==null else stored_rotation(parts[child].view)
			var translated: Vector3=rotate(child_rotation,sphere.center)+child_position
			merged=combine(merged,{"center":translated,"radius":sphere.radius},false)
		var mesh: Dictionary=definitions[index].mesh
		if not mesh.is_empty():merged=combine(merged,mesh,true)
		spheres[index]=merged
	var cached:=spheres[0]
	var offset: Vector3=definitions[0].position if pose==null else stored_position(parts[0].view)
	return {"center":cached.center+offset,"radius":cached.radius}

static func vector(row: Array) -> Vector3:
	return Vector3(row[0],row[1],row[2])

static func quaternion(row: Array) -> Quaternion:
	return Quaternion(row[0],row[1],row[2],row[3])

static func stored_position(bytes: PackedByteArray) -> Vector3:
	return Vector3(bytes.decode_float(16),bytes.decode_float(20),bytes.decode_float(24))

static func stored_rotation(bytes: PackedByteArray) -> Quaternion:
	return Quaternion(bytes.decode_float(32),bytes.decode_float(36),bytes.decode_float(40),bytes.decode_float(28))

# Quaternion × Vector at 0x14022ae90 is computed in native source order.
# Local orientations are already authored/selected; never normalize them
# again just to prepare the cached sphere.
static func rotate(q: Quaternion, v: Vector3) -> Vector3:
	if q.w==1.0 or v==Vector3.ZERO or (q.x==0.0 and q.y==0.0 and q.z==0.0):return v
	var xx := f32(q.x*q.x)
	var yy := f32(q.y*q.y)
	var zz := f32(q.z*q.z)
	var xy := f32(q.x*q.y)
	var xz := f32(q.x*q.z)
	var yz := f32(q.y*q.z)
	var wx := f32(q.w*q.x)
	var wy := f32(q.w*q.y)
	var wz := f32(q.w*q.z)
	var a := sum_of_products(remaining(f32(zz+yy)),v.x,doubled(f32(xy-wz)),v.y,doubled(f32(wy+xz)),v.z)
	var b := sum_of_products(remaining(f32(zz+xx)),v.y,doubled(f32(wz+xy)),v.x,doubled(f32(yz-wx)),v.z)
	var c := sum_of_products(doubled(f32(yz+wx)),v.y,doubled(f32(xz-wy)),v.x,remaining(f32(yy+xx)),v.z)
	return Vector3(a,b,c)

static func sum_of_products(a: float, b: float, c: float, d: float, e: float, f: float) -> float:
	return f32(f32(f32(a*b)+f32(c*d))+f32(e*f))

static func remaining(value: float) -> float:
	return f32(1.0-doubled(value))

static func doubled(value: float) -> float:
	return f32(value+value)

static func f32(value: float) -> float:
	return Lod.f32(value)

static func magnitude(vector_xyz: Vector3) -> float:
	var distance := Lod.squared_distance(vector_xyz,Vector3.ZERO,Vector3.ZERO)
	return f32(sqrt(distance))

# Part merges children in ascending authored order from child toward parent.
# PartTriMesh merges its own header in the opposite anchor direction and
# chooses that header on an equal-radius containment.
static func combine(current: Dictionary, incoming: Dictionary, own_mesh: bool) -> Dictionary:
	var current_radius: float=current.radius
	var incoming_radius: float=incoming.radius
	var displacement: Vector3=incoming.center-current.center if own_mesh else current.center-incoming.center
	var distance:=magnitude(displacement)
	if distance==0.0 or f32(distance+minf(current_radius,incoming_radius))<=maxf(current_radius,incoming_radius):
		return incoming if incoming_radius>current_radius or own_mesh and incoming_radius==current_radius else current
	var start := current if own_mesh else incoming
	var end := incoming if own_mesh else current
	var relative_finish := f32(float(end.radius)/distance)
	var relative_start := f32(float(start.radius)/distance)
	var weight := f32(f32(f32(1.0-relative_start)+relative_finish)*0.5)
	var center: Vector3=displacement*weight+start.center
	return {"center":center,"radius":f32(f32(f32(relative_finish+1.0)-weight)*distance)}

static func to_native(point: Vector3) -> Vector3:
	return Vector3(point.x,-point.z,point.y)

static func to_native_orientation(orientation: Quaternion) -> Quaternion:
	return Quaternion(orientation.x,-orientation.z,orientation.y,orientation.w)
