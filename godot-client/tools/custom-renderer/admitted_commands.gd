extends RefCounted
## Render-thread cache scoped to one stream of resident meshes.
## A pose update leaves commands intact. A visibility or material change
## replaces the affected list, and a new texture RID invalidates its users.
const WORDS := 8
class Group:
	var stream: int
	var words := PackedInt64Array()

var _batches: Array[Dictionary] = []
var _casters := {}
var _textures := {}
var color: Array[PackedInt64Array] = [PackedInt64Array(), PackedInt64Array()]
var shadow := {}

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
		data[i+3] = _textures[row.texture].get_id()
		data[i+4] = row.offset
		data[i+5] = row.mode
		data[i+6] = row.stride
		data[i+7] = row.count
		i += WORDS
	return data

func refresh(update: Dictionary, meshes: Dictionary, bind_texture: Callable) -> bool:
	var visible := update.has("batches")
	var casters := update.has("casters")
	if visible:
		_batches = update.batches
	if casters:
		_casters = update.casters
	if visible or casters:
		var active := {}
		for row in _batches:
			active[row.texture] = _textures.get(row.texture, RID())
		for rows: Array in _casters.values():
			for row: Dictionary in rows:
				active[row.texture] = _textures.get(row.texture, RID())
		_textures = active
	for texture: Texture2D in _textures:
		var binding: RID = bind_texture.call(texture)
		if not binding.is_valid():
			return false
		var previous: RID = _textures[texture]
		if previous != binding:
			if previous.is_valid():
				visible = true
				casters = true
			_textures[texture] = binding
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
	if casters:
		shadow.clear()
		for owner in _casters:
			var rows: Array = _casters[owner]
			if rows.is_empty():
				continue
			var group := Group.new()
			group.stream = rows[0].stream
			group.words = _pack(rows, meshes)
			shadow[owner] = group
	return true
