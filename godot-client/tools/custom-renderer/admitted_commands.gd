extends RefCounted
## Render-thread cache scoped to one stream of resident meshes.
## A pose update leaves commands intact. A visibility or material change
## replaces the affected list, and a new texture RID invalidates its users.
const WORDS := 8
class Group:
	var stream: int
	var words := PackedInt64Array()
	var spans := PackedInt32Array()
	# Byte envelope of all pose rows read by this owner, including cutout
	# opacity and bone palettes. Interleaved owners can only over-invalidate.
	var pose_begin := 0
	var pose_end := 0
	var pose_check := -1
	var pose_changed := false

var _batches: Array[Dictionary] = []
var _casters := {}
# The same texture may appear with different filters even within a mesh.
class Textures:
	var bindings := {}
	var masked := {}

var _textures := {}
var color: Array[PackedInt64Array] = [PackedInt64Array(), PackedInt64Array()]
var shadow := {}
var shadow_changed := false
var _solid_enabled := false

func _register(active: Dictionary, row: Dictionary) -> void:
	var key: int = row.sampling
	if not active.has(key):
		active[key] = Textures.new()
	var old: Textures = _textures.get(key)
	var group: Textures = active[key]
	group.bindings[row.texture] = old.bindings.get(row.texture, RID()) if old != null else RID()

# Translate the immutable batch description once. Mesh IDs and buffers
# live until the world is retired. The pose set is bound by the caller
# because its storage may have grown since the previous draw.
func _pack(rows: Array, meshes: Dictionary) -> PackedInt64Array:
	var data := PackedInt64Array()
	data.resize(rows.size() * WORDS)
	var i := 0
	for row: Dictionary in rows:
		var mesh: Array = meshes[row.id]
		data[i] = mesh[0].get_id()
		data[i+1] = mesh[1].get_id()
		data[i+2] = mesh[2].get_id()
		data[i+3] = _textures[row.sampling].bindings[row.texture].get_id()
		data[i+4] = row.offset
		data[i+5] = row.mode
		data[i+6] = row.stride
		data[i+7] = row.count
		i += WORDS
	return data

func refresh(update: Dictionary, meshes: Dictionary, bind_texture: Callable, solid = null) -> bool:
	var visible := update.has("batches")
	var casters := update.has("casters")
	var previous_casters := _casters
	var reuse_groups := _solid_enabled == (solid != null)
	shadow_changed = casters or not reuse_groups
	_solid_enabled = solid != null
	if visible:
		_batches = update.batches
	if casters:
		_casters = update.casters
	if visible or shadow_changed:
		var active := {}
		for row in _batches:
			_register(active, row)
		for rows: Array in _casters.values():
			for row: Dictionary in rows:
				if row.mode == 0 and _solid_enabled and row.stride == 4:
					continue
				_register(active, row)
				if row.mode == 2:
					active[row.sampling].masked[row.texture] = true
		_textures = active
	for key: int in _textures:
		var textures: Textures = _textures[key]
		for texture: Texture2D in textures.bindings:
			var binding: RID = bind_texture.call(texture, key)
			if not binding.is_valid():
				return false
			var previous: RID = textures.bindings[texture]
			if previous != binding:
				if previous.is_valid():
					visible = true
					casters = true
					reuse_groups = false
					shadow_changed = shadow_changed or textures.masked.has(texture)
				textures.bindings[texture] = binding
	if visible:
		var opaque := []
		var blended := []
		for row in _batches:
			if row.mode == 1:
				blended.append(row)
			else:
				opaque.append(row)
		color[0] = _pack(opaque, meshes)
		color[1] = _pack(blended, meshes)
	if casters or shadow_changed:
		var previous_groups := shadow
		shadow = {}
		for owner in _casters:
			var rows: Array = _casters[owner]
			if rows.is_empty():
				continue
			# Only an unchanged immutable list with the same texture RIDs
			# and the same solid path can retain its recorded commands.
			if reuse_groups and is_same(previous_casters.get(owner), rows) and previous_groups.has(owner):
				shadow[owner] = previous_groups[owner]
				continue
			var group := Group.new()
			group.stream = rows[0].stream
			group.pose_begin = rows[0].offset * 16
			var general := []
			for row: Dictionary in rows:
				group.pose_begin = mini(group.pose_begin, row.offset * 16)
				group.pose_end = maxi(group.pose_end, (row.offset + row.count * row.stride) * 16)
				if _solid_enabled and row.mode == 0 and row.stride == 4:
					if not solid.append(row, group.spans):
						return false
				else:
					general.append(row)
			group.words = _pack(general, meshes)
			shadow[owner] = group
	return true
