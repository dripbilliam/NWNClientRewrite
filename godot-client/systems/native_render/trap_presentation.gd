extends Node3D

const FrameProfile = preload("res://systems/native_render/frame_profile.gd")
const Lifetime = preload("res://systems/native_data/entity_presentation_lifetime.gd")
const Palette = preload("res://systems/native_data/trap_palette.gd")

var source: WeakRef
var area := -1
var generation := -1
var colors: Dictionary = {}
var entries: Dictionary = {}
var retired := false

func configure(world, saved_codes: Dictionary) -> void:
	source = weakref(world)
	area = world.area_id
	generation = world.generation
	for role: String in Palette.DEFAULTS:
		colors[role] = Palette.rgb(role, saved_codes.get(role))
	world.instance_ready.connect(_instance_ready)
	world.instance_removed.connect(_instance_removed)

func set_color(role: String, color: Color) -> void:
	if not retired and colors.has(role):
		# The stock callbacks write RGB preferences. The next applicable reveal
		# or trigger update consumes the new value, independent of current hover.
		colors[role] = color

func receive(rows: Array, removed: Array = [], delta: bool = false) -> void:
	if retired: return
	var world = source.get_ref()
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation or world.area_id != area:
		retire()
		return
	for id in removed:
		_forget(int(id))
	var retained: Dictionary = {}
	for row in rows:
		var id := int(row.id)
		var kind := int(row.get("objectType",0))
		var trap: Variant = row.get("replicated", {}).get("trapPresentation")
		if kind not in [9, 10] or int(row.get("areaId",-1)) != area or row.get("replicationRemoved",false) or row.get("destroyed",false) or not trap is Dictionary or trap.get("revealed") != true or not trap.get("hostile") is bool or not trap.has("revision"):
			_forget(id)
			continue
		var token := Lifetime.token(row)
		var previous: Dictionary = entries.get(id,{})
		if not previous.is_empty() and (previous.kind != kind or previous.lifetime != token or previous.revision != int(trap.revision)):
			_forget(id)
			previous = {}
		retained[id] = true
		var color: Color = colors["hostile" if trap.hostile else "friendly"]
		if previous.is_empty():
			entries[id] = {"kind":kind,"lifetime":token,"revision":int(trap.revision),"color":color,"owner":null}
			var model = world.instances.get(id)
			if is_instance_valid(model) and model.get_meta("native_selection_scope",[]) == [world.get_instance_id(),generation,area,id,token]:
				_bind_attached(id, token, model)
	if not delta:
		for id in entries.keys():
			if not retained.has(id): _forget(int(id))

# The same type-7 ID can change between an exit and a revealed trap.
# TransitionTargets owns the one CX prism for that ID through both lifetimes.
func floor_disclosure(row: Dictionary) -> Dictionary:
	if retired or int(row.get("areaId", -1)) != area or row.get("replicationRemoved", false) or row.get("destroyed", false):
		return {}
	var world = source.get_ref()
	if not is_instance_valid(world) or world.closed or world.retiring or world.generation != generation or world.area_id != area:
		return {}
	var state: Dictionary = row.get("replicated", {})
	var trap: Variant = state.get("trapPresentation")
	var height: Variant = state.get("field40c")
	if not state.get("isTrap", false) or not trap is Dictionary or trap.get("revealed") != true \
			or not trap.get("hostile") is bool or not trap.has("revision") \
			or not (height is int or height is float) or not is_finite(float(height)) or height == 0:
		return {}
	return {"lifetime":Lifetime.token(row), "height":height, "vertices":state.get("vertices"),
			"revision":int(trap.revision), "color":colors["hostile" if trap.hostile else "friendly"]}

func _bind_attached(id: int, token: Array, owner) -> void:
	if not entries.has(id) or not is_instance_valid(owner) or owner.is_queued_for_deletion() or not owner.has_method("set_renderer_vector"):
		return
	var entry: Dictionary = entries[id]
	if entry.lifetime != token or entry.owner != null and entry.owner.get_ref() == owner:
		return
	var color: Color = entry.color
	var indices: Array = owner.renderer_alpha_model_indices()
	# Set/Clear object renderer vector 0 via the stock door/placeable ABI.
	if not indices.is_empty() and owner.set_renderer_vector(0,Vector3(color.r,color.g,color.b),indices):
		entry.owner = weakref(owner)

func _instance_ready(id: int, row: Dictionary, owner) -> void:
	if retired or not entries.has(id):return
	var began:=FrameProfile.begin()
	_bind_attached(id, Lifetime.token(row), owner)
	FrameProfile.finish("instance_ready_trap_ms",began)

func _instance_removed(id: int) -> void:
	if entries.has(id): _unbind_attached(entries[id])

func _unbind_attached(entry: Dictionary) -> void:
	if entry.owner == null: return
	var owner = entry.owner.get_ref()
	entry.owner = null
	if is_instance_valid(owner) and not owner.is_queued_for_deletion():
		var indices: Array = owner.renderer_alpha_model_indices()
		if not indices.is_empty(): owner.set_renderer_vector(0,null,indices)

func _forget(id: int) -> void:
	if not entries.has(id): return
	var entry: Dictionary = entries[id]
	entries.erase(id)
	_unbind_attached(entry)

func retire() -> void:
	if retired: return
	retired = true
	for id in entries.keys(): _forget(int(id))

func _exit_tree() -> void: retire()
