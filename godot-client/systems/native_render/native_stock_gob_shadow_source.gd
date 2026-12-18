extends RefCounted
# A source candidate holds the installed rigid Part topology beside its
# already-published rig. The normal actor and effect renderer never reads it.
const SCOPE := &"stock_dynamic_gob_shadow_scope"
const SOURCE := &"stock_dynamic_gob_shadow_source"
const MATERIAL_HANDOFF := &"stock_fixed_gob_shadow_material_handoff"
const HELPER := &"NwnStockShadowMesh"
const Sphere := preload("res://systems/native_data/native_model_lod_sphere.gd")
const Bounds := preload("res://systems/native_render/native_stock_gob_bounds.gd")
const StaticGob := preload("res://systems/native_render/native_stock_static_gob_shadow.gd")
const LodInstance := preload("res://systems/native_render/native_model_lod_instance.gd")
const AppendTree := preload("res://systems/native_render/native_stock_append_model_tree.gd")
const VisibleGobs := preload("res://systems/native_render/native_stock_visible_gob_order.gd")
const TileParts := preload("res://systems/native_render/native_keyhole_policy.gd")
const BaseScenery := preload("res://systems/native_render/base_world_scenery.gd")
const ActorMat := preload("res://systems/native_render/actor_program_material.gd")
const ModelMat := preload("res://systems/native_render/native_model_material.gd")
const NWN_TO_GODOT := Transform3D(Basis(Vector3.RIGHT,Vector3.FORWARD,Vector3.UP),Vector3.ZERO)
# Scene::RenderDynamicShadows 0x1400ce75..786 uses -20 for a Part
# whose +0xa0 retained projection pointer is null. These are rigid Gob Parts.
const NO_RETAINED_PROJECTION_Z_CLIP := -20.0
const SHADOW_DISTANCE := 25.0
const SHADOW_ALPHA_CUTOFF := 0.666700005531311

var _world: WeakRef
var _generation := -1
var _area := -1
var _topologies := {}
var _frame := -1
var _previous_view := -1
var _visible_bounds: Dictionary = {}
var _registered: Dictionary = {}
var _settings := Callable()
var _dm_scene_capture := false
var _dm_scene_bucket: Dictionary = {}

func watch(world: Node3D) -> bool:
	if _world!=null or not ClassDB.class_exists(HELPER) or not is_instance_valid(world) or not world.is_inside_tree() \
		or world.closed or world.retiring or world.generation<0 or world.area_id<0 or not world.instances.is_empty() or world.has_meta(SCOPE):return false
	_world=weakref(world)
	_generation=world.generation
	_area=world.area_id
	world.set_meta(SCOPE,weakref(self))
	return true

func _current() -> Node3D:
	var world: Node3D=_world.get_ref() if _world!=null else null
	return world if is_instance_valid(world) and world.is_inside_tree() and not world.closed and not world.retiring and world.generation==_generation and world.area_id==_area else null

static func prepares(pool) -> bool:
	return pool.publication_world!=null and _owner(pool.publication_world.get_ref())!=null

static func _owner(world: Node3D) -> RefCounted:
	if not is_instance_valid(world) or not world.has_meta(SCOPE):return null
	var owner: RefCounted=world.get_meta(SCOPE).get_ref()
	return owner if owner!=null and owner._current()==world else null

static func capture(actor: Node3D, pieces: Array, pool) -> void:
	var owner:=_owner(pool.publication_world.get_ref())
	if owner!=null: owner._capture(actor,pieces)

static func capture_static(placement: Node3D, data: Dictionary, pool) -> void:
	var world: Node3D=pool.publication_world.get_ref() if pool.publication_world!=null else null
	var owner:=_owner(world)
	if owner==null or not world.is_ancestor_of(placement):
		return
	if placement.has_meta(LodInstance.META_OWNER):
		var lod: LodInstance=placement.get_meta(LodInstance.META_OWNER)
		var sources:=StaticGob.capture_tiers(placement,lod,data,owner._topologies,HELPER)
		var shared_bounds: Bounds
		for source: Dictionary in sources:
			if source.is_empty():
				continue
			if shared_bounds==null:
				shared_bounds=source.bounds
			source.static_lod_model_radius=source.bounds.model_radius
			source.bounds=shared_bounds
			source.static_lod=weakref(lod)
			source.world=world.get_instance_id()
			source.generation=owner._generation
			source.make_read_only()
		if shared_bounds!=null:
			var publish: Callable=owner._select_static_lod.bind(weakref(placement),sources)
			lod.tier_changed.connect(publish)
			publish.call(lod.current_tier)
		return
	var source:=StaticGob.capture(placement,data,owner._topologies,HELPER)
	if source.is_empty():
		return
	source.world=world.get_instance_id()
	source.generation=owner._generation
	source.make_read_only()
	placement.set_meta(SOURCE,source)
	owner._registered[placement.get_instance_id()]=weakref(placement)

func _select_static_lod(tier: int, placement_ref: WeakRef, sources: Array[Dictionary]) -> void:
	var placement: Node3D=placement_ref.get_ref()
	var world:=_current()
	if world==null or not is_instance_valid(placement) or placement.retired or not world.is_ancestor_of(placement):
		return
	var active: Dictionary=sources[tier]
	# A real unverified render tier must withdraw the scoped projection.
	# Keep the same ordinary static world identity until the next tier.
	placement.set_meta(SOURCE,active if not active.is_empty() else {"static_placement":true})
	_registered[placement.get_instance_id()]=placement_ref

static func _world_object_id(actor: Node3D) -> int:
	var source: Dictionary=actor.get_meta(SOURCE,{})
	return int(actor.get_meta("world_object_id",-1)) if source.get("static_placement",false) else actor.object_id

func _capture(actor: Node3D, pieces: Array) -> void:
	if pieces.is_empty() or actor.use_skeleton or actor.rigs==null:return
	var fixed_effect: bool=actor.actor_alpha==null and actor.has_method("stock_projection_light")
	if actor.actor_alpha==null and not fixed_effect:return
	var primary: Dictionary=pieces[0].bundle
	var model: Dictionary=primary.value
	var authored_radius: Variant=model.get("stock_gob_shadow_model_radius")
	var flags: Variant=model.get("classification_flags")
	if not flags is int or not authored_radius is float:return
	if pieces.size()>1 and (fixed_effect or (flags&4==0 and not pieces[0].get("nativeGroundCompound",false))):return
	var tree:=AppendTree.prepare(actor,pieces)
	if tree.is_empty():return
	var source_meshes := {}
	for mesh: MeshInstance3D in actor.meshes:
		var model_index: int=mesh.get_meta("native_source_model_index",-1)
		var part_index: int=mesh.get_meta("native_source_part_index",-1)
		if model_index<0 or model_index>=pieces.size() or part_index<0 or part_index>=pieces[model_index].bundle.value.nodes.size():return
		var identity:=Vector2i(model_index,part_index)
		if source_meshes.has(identity):return
		source_meshes[identity]=mesh
	var gob:=_capture_tree(pieces,tree,source_meshes,0,not tree.joins.is_empty(),fixed_effect)
	if gob.is_empty():return
	gob.appended_joints=tree.joins
	var attachments: Dictionary={}
	for role: String in tree.attachments:
		var secondary: Dictionary=tree.attachments[role]
		var bow_secondary:=AppendTree.uses_ascii_bow_shadow(pieces[secondary.model])
		var source:=_capture_tree(pieces,secondary.tree,source_meshes,secondary.model,false,false,role in ["robe","cloak"],bow_secondary)
		if source.is_empty():return
		source["role"]=role
		source["node"]=secondary.node
		source["anchor"]=secondary.anchor
		if secondary.compound_selector>=0:source["compound_selector"]=secondary.compound_selector
		if secondary.has("compound_hand"):
			source["compound_hand"]=secondary.compound_hand
			source["compound_holder"]=secondary.compound_holder
		source.make_read_only()
		attachments[role]=source
	attachments.make_read_only()
	gob.attachments=attachments
	gob.make_read_only()
	actor.set_meta(SOURCE,gob)
	var after_pose := _after_pose.bind(weakref(actor))
	if gob.bounds.character_pose:
		actor.rigs.track_character_bounds(after_pose)
		_track_admission(actor.rigs, gob.bounds)
		for attachment: Dictionary in attachments.values():
			_track_admission(actor.rigs, attachment.bounds)
	else:
		actor.rigs.stock_gob_bounds_after_pose=after_pose
	_registered[actor.get_instance_id()]=weakref(actor)
	if fixed_effect:
		var owner_ref: WeakRef = weakref(self)
		var actor_ref: WeakRef = weakref(actor)
		for shape: Dictionary in gob.shapes:
			var mesh: MeshInstance3D = shape.mesh.get_ref()
			# A real area effect starts its native animation after Part install.
			# Only the pose owner's first private controller clone may inherit
			# the enrolled material and supply this exact Part's live alpha.
			mesh.set_meta(MATERIAL_HANDOFF, func(previous: Material, current: Material, live_alpha: Callable) -> void:
				var owner: RefCounted = owner_ref.get_ref()
				if owner!=null:
					owner._handoff_fixed_material(actor_ref.get_ref(),shape,previous,current,live_alpha))

func _handoff_fixed_material(actor: Node3D, shape: Dictionary, previous: Material, current: Material, live_alpha: Callable) -> void:
	if _current()==null or not is_instance_valid(actor) or actor.retired:
		return
	var registered: WeakRef = _registered.get(actor.get_instance_id())
	var mesh: MeshInstance3D = shape.mesh.get_ref()
	if registered==null or registered.get_ref()!=actor or not is_instance_valid(mesh) or not actor.is_ancestor_of(mesh):
		return
	if shape.fixed_material.get_ref()!=previous or mesh.material_override!=current or current==previous:
		return
	if current.albedo_color.a==shape.fixed_alpha and live_alpha.is_valid():
		shape.fixed_material=weakref(current)
		shape.live_fixed_alpha=live_alpha

func _capture_tree(pieces: Array, tree: Dictionary, source_meshes: Dictionary, source_index: int, append: bool, fixed_effect: bool, root_clothing: bool=false, bow_secondary: bool=false) -> Dictionary:
	var primary: Dictionary=pieces[source_index].bundle
	var model: Dictionary=primary.value
	var authored_radius: Variant=model.get("stock_gob_shadow_model_radius")
	var flags: Variant=model.get("classification_flags")
	if not flags is int or not authored_radius is float or (root_clothing and flags!=4):return {}
	var shape_rows: Array[Dictionary]=[]
	for index in tree.ordered.size():
		var entry: Dictionary=tree.ordered[index]
		var bundle: Dictionary=pieces[entry.model].bundle
		var node: Dictionary=bundle.value.nodes[entry.part]
		var from_ascii := root_clothing or bow_secondary
		var text_shadow: Dictionary=node.get("stock_ascii_shadow",{}) if from_ascii else {}
		var shape: Dictionary=text_shadow.get("shape",node.mesh.get("stock_shadow",{}))
		var skin_bounds_only: bool=from_ascii and tree.definitions[index].get("skin_bounds_only",false)
		if shape.is_empty() and not skin_bounds_only:continue
		var mesh: MeshInstance3D=source_meshes.get(Vector2i(entry.model,entry.part))
		if skin_bounds_only:
			if mesh==null:return {}
			continue
		# Part geometry bits and Project use TriMesh type and the shadow/beam
		# fields. They admit authored robe casters with a cleared render bit.
		var cleared_render: bool=node.mesh.get("render")==false
		var original_binary: bool=node.flags==33 and node.has("controller_storage")
		var binary_caster_only:=cleared_render and original_binary and not fixed_effect
		if binary_caster_only and _authored_part_alpha_changes(bundle.value,str(node.name)):
			return {}
		var caster_only: bool=cleared_render and (from_ascii or binary_caster_only)
		var effect_dangly: bool=fixed_effect and flags==1 and node.flags==289
		if (node.flags!=33 and not effect_dangly and text_shadow.is_empty()) or (shape.beaming and not shape.casts_shadow) or (mesh==null)!=caster_only:return {}
		var material: Material
		var original_alpha: float=float(node.get("alpha",1.0))
		if not caster_only:
			material=mesh.material_override if fixed_effect else ActorMat.owned_material(mesh)
			if not (material is StandardMaterial3D or material is ModelMat):return {}
			if fixed_effect and material.albedo_color.a!=original_alpha:return {}
			var bitmap: String=mesh.get_meta("native_mesh_source").get("texture_name","")
			var raster: Dictionary=bundle.get("textures",{}).get(bitmap,{})
			if not node.get("garment_material",{}).is_empty() or raster.has("stock_bumpy_shiny") or str(node.mesh.get("material_name","")).to_lower() not in ["","null"]:return {}
		var sha: String=bundle.sha256
		var key:=sha+":"+str(entry.part)
		var helper: RefCounted=_topologies.get(key)
		if helper==null:
			helper=ClassDB.instantiate(HELPER)
			if helper==null or not helper.configure(shape.faces,shape.get("vertices",node.mesh.vertices),Vector3.ZERO):return {}
			_topologies[key]=helper
		shape_rows.append({"mesh":null if caster_only else weakref(mesh),"index":index,"helper":helper,
			"fixed_material":weakref(material) if fixed_effect else null,"fixed_alpha":original_alpha})
	var cached := Bounds.new()
	cached.character_pose = (flags & 4) != 0
	cached.use_native = cached.character_pose and not OS.get_cmdline_user_args().has("--rig-bounds=script")
	var original_root: Array[Dictionary] = []
	if append:original_root.assign(model.stock_gob_shadow_definitions)
	if not cached.seed(tree.definitions,tree.parts,authored_radius,original_root):return {}
	return {"world":_current().get_instance_id(),"generation":_generation,"flags":flags,"parts":tree.parts,"defs":tree.definitions,
		"bounds":cached,"part_order":tree.ordered,"model_index":source_index,
		"shapes":shape_rows,"parents":tree.parents,"source_sha":primary.sha256,"model":str(primary.get("resource_name",model.name)),"fixed_effect":fixed_effect}

static func _authored_part_alpha_changes(model: Dictionary, name: String) -> bool:
	# The caster-only Part has no draw material to publish a dynamic alpha.
	# The binary animation reader retains the original TriMesh alpha type.
	var key := name.to_lower()
	for clip: Dictionary in model.animations:
		for controller: Dictionary in clip.get("unsupported",[]):
			if controller.controller==128 and int(controller.flags)&32!=0 and str(controller.node).to_lower()==key:return true
	return false

static func _track_admission(rigs: Node, bounds: Bounds) -> void:
	bounds.admission_changed = Callable(rigs, &"set_bound_admission").bind(bounds.get_instance_id())

func _after_pose(id: int, actor_ref: WeakRef) -> void:
	var actor:=actor_ref.get_ref() as Node3D
	var world:=_current()
	if world==null or not is_instance_valid(actor) or actor.retired or actor.object_id!=id or not actor.has_meta(SOURCE) or actor.get_tree().paused:
		return
	var source: Dictionary=actor.get_meta(SOURCE)
	if source.world!=world.get_instance_id() or source.generation!=_generation:
		return
	var retained: bool=source.bounds.after_pose(actor)
	for attachment: Dictionary in source.attachments.values():
		retained=attachment.bounds.after_pose(actor) and retained
	if not retained:
		actor.remove_meta(SOURCE)
		if source.bounds.character_pose:
			actor.rigs.track_character_bounds(Callable())
		else:
			actor.rigs.stock_gob_bounds_after_pose=Callable()

func register_visible_bounds(serial: int, gobs: Array) -> bool:
	var world:=_current()
	if world==null or serial<=_previous_view:
		return false
	var current := {}
	for actor in gobs:
		if not actor is Node3D or not is_instance_valid(actor) or not world.is_ancestor_of(actor) or not actor.has_meta(SOURCE) or actor.retired:
			return false
		var source: Dictionary=actor.get_meta(SOURCE)
		var id: int=actor.get_instance_id()
		if source.world!=world.get_instance_id() or source.generation!=_generation or current.has(id):return false
		current[id]=source.bounds
	return _replace_visible_bounds(serial,current)

func _replace_visible_bounds(serial: int, current: Dictionary) -> bool:
	if serial<=_previous_view:return false
	for id in _visible_bounds:
		if not current.has(id):_visible_bounds[id].mark_previous_visibility(false)
	for id in current:
		if not _visible_bounds.has(id):current[id].mark_previous_visibility(true)
	_visible_bounds=current
	_previous_view=serial
	return true

func bind_settings(source: Callable) -> bool:
	if _current()==null or _settings.is_valid() or not source.is_valid():
		return false
	_settings=source
	return true

func _world_gobs(world: Node3D) -> Variant:
	var creatures:=0
	var effects:=0
	var gobs: Array[Node3D]=[]
	var effect_world: Node=world.effects
	if not is_instance_valid(effect_world):return null
	var expired: Array[int]=[]
	for id: int in _registered:
		var actor:=_registered[id].get_ref() as Node3D
		if not is_instance_valid(actor) or actor.retired:
			expired.append(id)
			continue
		if actor.has_method("stock_shadow_gob_pose"):
			if effect_world.models.get(actor.get_meta("visual_model_id",0),{}).get("model")!=actor:continue
			effects+=1
		else:
			if world.instances.get(_world_object_id(actor))!=actor:continue
			creatures+=1
		gobs.append(actor)
	for id: int in expired:_registered.erase(id)
	# Admitted meshless area emitters own no projection Gob. Every remaining
	# installed ordinary actor/effect must match this exact geometry cohort.
	if world.instances.size()!=creatures or effect_world.models.size()!=effects+effect_world.stock_shadow_no_caster_count():
		return null
	return gobs

func offer(camera: Camera3D, view: Dictionary, visits: Dictionary, planes: Array, bsp: VisibleGobs.Bsp, selection: Dictionary) -> Dictionary:
	var world:=_current()
	if world==null or not _settings.is_valid() or not is_instance_valid(camera) or not view.get("available",false) or view.get("camera_id")!=camera.get_instance_id():
		return {}
	if not view.get("frame") is int or view.frame<=_frame or not view.get("scope") is Dictionary:
		return {}
	var scope: Dictionary=view.scope
	if scope.get("world_id")!=world.get_instance_id() or scope.get("generation")!=_generation or scope.get("area_id")!=_area:
		return {}
	var options: Variant=_settings.call()
	if not options is Array or options.size()!=2 or not options[0] is int or not options[1] is bool:
		return {}
	var raw_camera: Variant=view.get("camera",{}).get("position")
	if not VisibleGobs.Bsp.point(raw_camera) or planes.size()<2 or not VisibleGobs.Bsp.point(planes[0],4) or not VisibleGobs.Bsp.point(planes[1],4):
		return {}
	var gobs: Variant=_world_gobs(world)
	var focus: Dictionary=world.shadow_focus()
	if gobs==null or not focus.get("position") is Vector3:
		register_visible_bounds(view.frame,[])
		return {}
	var visibility:={"serial":view.frame,"world":scope.world_id,"generation":scope.generation,"area":scope.area_id,
		"camera":view.camera_id,"gobs":gobs,"bsp":bsp,"visits":visits,"planes":planes,"eye":Sphere.vector(raw_camera)}
	var near:=Plane(Vector3(planes[0][0],planes[0][1],planes[0][2]),-planes[0][3])
	var far:=Plane(Vector3(planes[1][0],planes[1][1],planes[1][2]),-planes[1][3])
	var offered:=prepare(visibility,options[0],options[1],Sphere.to_native(focus.position),SHADOW_DISTANCE,SHADOW_ALPHA_CUTOFF,near,far,false,selection)
	if offered.is_empty():register_visible_bounds(view.frame,[])
	return offered

func _snapshot(world: Node3D, actor: Node3D, attached_model: Dictionary={}) -> Dictionary:
	if not is_instance_valid(actor) or actor.is_queued_for_deletion() or not world.is_ancestor_of(actor):return {}
	if actor.has_method("stock_projection_light"):
		var effect_id: int=actor.get_meta("visual_model_id",0)
		if not is_instance_valid(world.effects) or world.effects.models.get(effect_id,{}).get("model")!=actor:return {}
	elif world.instances.get(_world_object_id(actor))!=actor:return {}
	if actor.retired:return {}
	var source: Dictionary=actor.get_meta(SOURCE,{}) if attached_model.is_empty() else attached_model
	if source.get("world")!=world.get_instance_id() or source.get("generation")!=_generation:return {}
	var static_placement: bool=source.get("static_placement",false)
	var alpha_owner: RefCounted=actor.renderer_alpha if static_placement else actor.actor_alpha
	var lod: LodInstance=source.static_lod.get_ref() if source.has("static_lod") else null
	if source.has("static_lod") and (lod==null or lod.placement!=actor or (alpha_owner!=null and lod.current_tier!=0)):
		return {}
	var alpha: Resource=alpha_owner.models.get(source.model_index) if alpha_owner!=null else null
	if not source.fixed_effect and (alpha_owner!=null or not static_placement) and (alpha==null or alpha.closed):return {}
	var owner:=actor
	var anchor: Node3D=actor.get("anchor_node") if actor.has_method("stock_projection_light") else null
	if not attached_model.is_empty():
		owner=source.node.get_ref() as Node3D
		anchor=source.anchor.get_ref() as Node3D
		if not is_instance_valid(owner) or not is_instance_valid(anchor) or not actor.is_ancestor_of(anchor) or not actor.is_ancestor_of(owner):
			return {}
		if AppendTree.position_orientation_role(source.role):
			var rig: Dictionary=actor.rigs.entities.get(actor.object_id,{})
			if float(rig.get("wearer_visual_scale",1.0))!=1.0:
				return {}
			var hand:=anchor
			var compound_holder: Node3D
			if source.has("compound_hand"):
				hand=source.compound_hand.get_ref() as Node3D
				compound_holder=source.compound_holder.get_ref() as Node3D
				if (not is_instance_valid(hand) or not actor.is_ancestor_of(hand) or compound_holder==null
						or anchor.get_parent()!=compound_holder or anchor.transform!=Transform3D.IDENTITY):
					return {}
			var published:=Transform3D(Basis(hand.global_basis.orthonormalized().get_rotation_quaternion()),hand.global_position)
			# The displayed compound holders share the same hand pose.
			# Do not normalize an already-published FF root basis again.
			if compound_holder!=null and compound_holder.global_transform!=published:
				return {}
			if owner.global_transform!=published:
				return {}
		elif source.role in ["robe","cloak"]:
			if owner.get_parent()!=anchor.get_parent() or owner.global_transform!=anchor.global_transform:
				return {}
		elif owner.get_parent()!=anchor or owner.transform!=Transform3D.IDENTITY:
			return {}
	var pose := owner.global_transform
	var raw_pose := pose
	if source.fixed_effect:
		var effect_pose: Dictionary=actor.stock_shadow_gob_pose()
		if effect_pose.is_empty():return {}
		pose=effect_pose.adjusted
		raw_pose=effect_pose.raw
	if not pose.is_finite() or not raw_pose.is_finite() or not _unit_scale(actor.scale, source) or world.global_transform.basis!=Basis.IDENTITY:return {}
	var bounds: Bounds=source.bounds
	var retained_center:=bounds.center
	var retained_radius:=bounds.radius
	var model_radius:=bounds.model_radius
	if lod!=null:
		var sphere:=lod.static_shadow_sphere()
		retained_center=sphere.center
		retained_radius=sphere.radius
		model_radius=source.static_lod_model_radius
	var origin:=Sphere.to_native(pose.origin)
	var rotation:=Sphere.to_native_orientation(pose.basis.get_rotation_quaternion())
	return {"id":owner.get_instance_id(),"node":owner,"origin":origin,"rotation":rotation,"visible":owner.is_visible_in_tree(),
		"geometry":source.shapes,"source":source,"character":source.flags&4!=0,"flags":source.flags,
		"center":origin+Sphere.rotate(rotation,retained_center),"radius":retained_radius,"retained_center":retained_center,"retained_radius":retained_radius,
		"raw_origin":Sphere.to_native(raw_pose.origin),"raw_rotation":Sphere.to_native_orientation(raw_pose.basis.get_rotation_quaternion()),
		"adjusted_origin":origin,"adjusted_rotation":rotation,"model_radius":model_radius,
		"owner_alpha":alpha.alpha if alpha!=null else 1.0,"multiply_owner_alpha":alpha!=null and alpha.colour_shift_active,
		"static_alpha":alpha if static_placement else null,"anchor":anchor}

static func _distance(left: Vector3, right: Vector3) -> float:
	var d:=left-right
	return Sphere.f32(Sphere.f32(Sphere.f32(d.y*d.y)+Sphere.f32(d.x*d.x))+Sphere.f32(d.z*d.z))

static func _sphere_plane(point: Vector3, plane: Plane, radius: float) -> float:
	var n:=plane.normal
	var distance:=Sphere.f32(Sphere.f32(Sphere.f32(Sphere.f32(point.x*n.x)-plane.d)+Sphere.f32(point.y*n.y))+Sphere.f32(point.z*n.z))
	return Sphere.f32(distance+radius)

static func _local_inputs(gob: Dictionary, source: Vector3) -> PackedVector3Array:
	var local := PackedVector3Array()
	var root := Sphere.rotate(gob.rotation.inverse(),source-gob.origin)
	for part: Dictionary in gob.parts:
		var parent: int=part.parent
		var current:=root if parent<0 else local[parent]
		local.append(Sphere.rotate(part.rotation.inverse(),current-part.position))
	return local

static func _unit_scale(value: Vector3, source: Dictionary) -> bool:
	return value == Vector3.ONE or ((int(source.get("flags", 0)) & 4) != 0 and Vector3.ONE.is_equal_approx(value))

static func _capture_current_parts(gob: Dictionary) -> bool:
	if gob.has("parts"):return true
	var source: Dictionary=gob.source
	var actor: Node3D=gob.node
	var parts: Array[Dictionary]=[]
	for index in source.parts.size():
		var physical: Node3D=source.parts[index].get_ref()
		if not is_instance_valid(physical) or not actor.is_ancestor_of(physical) or not _unit_scale(physical.scale, source):return false
		parts.append({"pose":NWN_TO_GODOT.inverse()*physical.global_transform*NWN_TO_GODOT,"visible":physical.is_visible_in_tree(),
			"position":Sphere.to_native(physical.position),"rotation":Sphere.to_native_orientation(physical.quaternion),"parent":source.parents[index]})
	gob.parts=parts
	return true

static func _selected(id: int, rows: Dictionary, only: int) -> bool:
	if only==0:return true
	var count:=rows.size()
	while id!=0 and count>0:
		if id==only:return true
		id=int(rows.get(id,{}).get("attached_owner",0))
		count-=1
	return false

func prepare(visibility: Dictionary, mode: int, all_types: bool,
		focus: Vector3, maximum: float, cutoff: float, near: Plane, far: Plane, flip: bool, receipt: Dictionary) -> Dictionary:
	if _dm_scene_capture: _dm_scene_bucket.clear()
	var world:=_current()
	if world==null or mode not in [0,1,2] or not focus.is_finite() or not is_finite(maximum) or maximum<0.0 \
		or not is_finite(cutoff) or not visibility.get("serial") is int or visibility.serial<=_frame or not visibility.get("gobs") is Array:
		return {}
	var camera:=world.get_viewport().get_camera_3d()
	if camera==null or visibility.get("world")!=world.get_instance_id() or visibility.get("generation")!=_generation or visibility.get("area")!=world.area_id \
		or visibility.get("camera")!=camera.get_instance_id() or not is_instance_valid(world.focus_lighting):
		return {}
	var plane:=far if flip else near
	if not plane.is_finite() or plane.normal.is_zero_approx():return {}
	if receipt.get("available")!=true or receipt.get("world_id")!=world.get_instance_id() or receipt.get("generation")!=_generation \
		or receipt.get("frame_id")!=visibility.serial or not receipt.get("dynamic") is Array or receipt.dynamic.size()>3:return {}
	var ids := {}
	var selected_lights: Array=receipt.dynamic
	for row in selected_lights:
		if not row is Dictionary or not row.get("id") is int or row.id==0 or ids.has(row.id) or not row.get("position") is Vector3 \
			or not row.position.is_finite() or not row.get("radius") is float or not is_finite(row.radius) or row.radius<=0.0 \
			or not row.get("shadow_radius") is float or not is_finite(row.shadow_radius) \
			or not row.get("vertical_displacement") is float or not is_finite(row.vertical_displacement):return {}
		ids[row.id]=true
	if (mode==0 or selected_lights.is_empty()) and not visibility.has("bsp"):
		_frame=visibility.serial
		return {"available":true,"serial":_frame,"buckets":{}}
	var controlled: Node3D=world.instances.get(world.controlled_id)
	if mode==1 and not is_instance_valid(controlled):return {}
	var only:=controlled.get_instance_id() if mode==1 else 0
	var gobs := {}
	var ordered: Array[Dictionary]=[]
	for actor in visibility.gobs:
		if not actor is Node3D or not is_instance_valid(actor):return {}
		var gob:=_snapshot(world,actor)
		if gob.is_empty() or gobs.has(gob.id):return {}
		if gob.visible:
			gobs[gob.id]=gob
			ordered.append(gob)
		for source: Dictionary in gob.source.attachments.values():
			var attached:=_snapshot(world,actor,source)
			if attached.is_empty() or gobs.has(attached.id):return {}
			if attached.visible:
				gobs[attached.id]=attached
				ordered.append(attached)
	if visibility.has("bsp"):
		var visible:=VisibleGobs.collect(visibility.bsp,visibility.visits,visibility.planes,visibility.eye,ordered)
		if visible.is_empty():
			register_visible_bounds(visibility.serial,[])
			return {}
		ordered.clear()
		var admitted := {}
		for id: int in visible.ids:
			ordered.append(gobs[id])
			admitted[id]=gobs[id].source.bounds
		if not _replace_visible_bounds(visibility.serial,admitted):return {}
		if _dm_scene_capture: _capture_dm_scene_bucket(world,camera,visibility.serial,ordered)
	if mode==0 or selected_lights.is_empty():
		_frame=visibility.serial
		return {"available":true,"serial":_frame,"buckets":{}}
	for gob: Dictionary in ordered:
		var anchor: Node3D=gob.anchor
		var mode_attached:=is_instance_valid(anchor)
		var holder:=0
		if mode_attached:
			var cursor: Node=anchor
			while cursor!=null and cursor!=world:
				var id:=cursor.get_instance_id()
				if id!=gob.id and gobs.has(id):
					holder=id
					break
				cursor=cursor.get_parent()
			if holder==0:return {} # Unproved external referenced-Part owner.
		gob.attached=mode_attached
		gob.attached_owner=holder
	var packets := {}
	for light: Dictionary in selected_lights:
		var source: Vector3 = light.position+Vector3(0,0,light.vertical_displacement)
		var radius: float = light.shadow_radius if light.shadow_radius>0.0 else light.radius
		var buckets:={13:[],14:[]}
		for gob: Dictionary in ordered:
			if not _selected(gob.id,gobs,only) or not (_distance(focus,gob.origin)<=Sphere.f32(maximum*maximum)) \
				or not (all_types or gob.character or gob.attached) or not (_distance(source,gob.origin)<Sphere.f32(radius*radius)):
				continue
			# Selected-only draw admission uses the original Gob identity, even
			# when an attachment still qualifies for stock per-light projection.
			if gob.owner_alpha<=0.0 or only!=0 and gob.id!=only or not (all_types or gob.character or gob.attached_owner!=0):continue
			var bucket:=14-int(flip) if _sphere_plane(gob.center,plane,gob.radius)>0.0 else 13+int(flip)
			if not _capture_current_parts(gob):return {}
			var local_inputs:=_local_inputs(gob,source)
			for prepared: Dictionary in gob.geometry:
				var part: Dictionary=gob.parts[prepared.index]
				var alpha: float=prepared.fixed_alpha
				var part_id: int
				if prepared.mesh==null:
					if not part.visible:continue
					var caster: Node3D=gob.source.parts[prepared.index].get_ref()
					if not is_instance_valid(caster):return {}
					part_id=caster.get_instance_id()
				else:
					var mesh:=prepared.mesh.get_ref() as MeshInstance3D
					if not is_instance_valid(mesh) or not mesh.is_visible_in_tree():continue
					# A stamped placement's engine caster flag can be disabled
					# by Environment Shadows. Its authored Gob shape is independent.
					if not gob.source.get("static_placement",false) and mesh.cast_shadow==GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:continue
					part_id=mesh.get_instance_id()
					if prepared.fixed_material!=null and gob.static_alpha==null:
						var fixed: Material=prepared.fixed_material.get_ref()
						if fixed==null or mesh.material_override!=fixed:return {}
						if prepared.has("live_fixed_alpha"):
							var live: Variant=prepared.live_fixed_alpha.call()
							if not live is float:return {}
							# The display clamps the Part input, but stock projection
							# tests the raw binary32 value before choosing this Part.
							var published:=clampf(live,0.0,1.0)
							if fixed.albedo_color.a!=published and not (is_nan(published) and is_nan(fixed.albedo_color.a)):return {}
							alpha=live
						elif fixed.albedo_color.a!=alpha:return {}
					else:
						var material:=ActorMat.owned_material(mesh)
						if material==null:return {}
						if gob.static_alpha!=null and material.actor_alpha_context!=gob.static_alpha:return {}
						alpha=material.actor_part_color.a
				if not (gob.character or not all_types or gob.attached_owner!=0):
					if gob.multiply_owner_alpha:alpha=Sphere.f32(alpha*gob.owner_alpha)
					if not alpha>=cutoff:continue
				var local:=local_inputs[prepared.index]
				if local==Vector3.ZERO:continue
				var triangles: PackedByteArray=prepared.helper.project_dynamic(local)
				if not triangles.is_empty():
					buckets[bucket].append({"vertices":prepared.helper.get_dynamic_vertices(),"indices":triangles,"model_to_world":part.pose,
						"world_z_clip":NO_RETAINED_PROJECTION_Z_CLIP,"part_id":part_id,"gob_id":gob.id})
		packets[light.id]=buckets
	_frame=visibility.serial
	return {"available":true,"serial":_frame,"buckets":packets}

func close() -> void:
	set_dm_scene_capture(false)
	var world:=_current()
	if world!=null and world.has_meta(SCOPE):world.remove_meta(SCOPE)
	_world=null
	_settings=Callable()
	for bounds: Bounds in _visible_bounds.values():bounds.mark_previous_visibility(false)
	_visible_bounds.clear()
	_registered.clear()
	_topologies.clear()

func set_dm_scene_capture(enabled: bool) -> void:
	if _dm_scene_capture == enabled: return
	_dm_scene_capture = enabled
	_dm_scene_bucket.clear()

func dm_scene_bucket(camera: Camera3D) -> Dictionary:
	var world := _current()
	if not _dm_scene_capture or world == null or not is_instance_valid(camera) or _dm_scene_bucket.is_empty():
		return {}
	if _dm_scene_bucket.camera != camera.get_instance_id() or _dm_scene_bucket.pose != camera.global_transform \
			or Engine.get_process_frames() - int(_dm_scene_bucket.process_frame) > 1 \
			or _dm_scene_bucket.instances != world.instances.size() or not world.batches.is_empty():
		return {}
	for row: Dictionary in _dm_scene_bucket.gobs:
		var owner: Node3D = row.node
		if not is_instance_valid(owner) or owner.is_queued_for_deletion() or not world.is_ancestor_of(owner):
			return {}
	return _dm_scene_bucket

func _capture_dm_scene_bucket(world: Node3D, camera: Camera3D, serial: int, ordered: Array[Dictionary]) -> void:
	# Only use the actual Scene bucket before the light/caster filters. Until
	# tile Gobs enter the same sort, omitting them could change native ties.
	if not world.ready_for_admission() or not world.entry_player_placed or not world.batches.is_empty() \
			or not world.failed_objects.is_empty() or not world.effects.stock_shadow_records_ready() \
			or not world.references.ready() or not world.references.requests.is_empty() \
			or world.terrain.instances.size() != world.terrain.definition.get("tiles",[]).size():
		return
	for placement: Node3D in world.terrain.instances.values():
		if not is_instance_valid(placement) or placement.is_queued_for_deletion() or placement.reference_graph != null:
			return
		var parts := []
		for part: Node3D in placement.parts:
			parts.append({"name": part.get_meta("native_part_name",""), "parent": part.get_meta("native_part_parent",-1)})
		if TileParts.gob_owned_tile_parts(str(placement.get_meta("native_model_name","")), parts).has(1):
			return
	for id: int in world.desired:
		var object: Dictionary = world.desired[id].object
		if int(object.get("objectType",-1)) == 7 or BaseScenery.classify(object,_area).base: return
		if int(object.get("objectType",-1)) in [5,6,9,10] and not world.instances.has(id):
			return
	# Confirm this scope enumerates every ordered physical owner prior to any
	# draw-light filtering. Part and canonical actor leases are checked at Pick.
	_dm_scene_bucket = {"complete":true,"camera":camera.get_instance_id(),"pose":camera.global_transform,
		"generation":_generation,"area":_area,"world":world.get_instance_id(),"serial":serial,
		"process_frame":Engine.get_process_frames(),"instances":world.instances.size(),"gobs":ordered.duplicate()}
