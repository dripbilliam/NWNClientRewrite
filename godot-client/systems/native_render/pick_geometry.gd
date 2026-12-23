extends Resource
# Original CPU triangles and bounds, shared by gameplay queries and template clones.
@export var vertices:=PackedVector3Array()
@export var indices:=PackedInt32Array()
@export var bounds:=AABB()
