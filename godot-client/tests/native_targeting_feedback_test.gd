extends SceneTree

const Targeting = preload("res://systems/native_render/targeting_feedback.gd")
const Catalog = preload("res://systems/native_data/resource_catalog.gd")
const References = preload("res://systems/native_render/reference_assets.gd")
const Pool = preload("res://systems/native_render/resource_pool.gd")

class Rules extends Node:
	var tables := {"appearance":{"orderedRows":[{"SIZECATEGORY":"4"}]}}
	var assets

class Fixture extends Node3D:
	signal instance_ready(id: int, object: Dictionary, instance)
	signal instance_removed(id: int)
	signal instance_state_changed(id: int, object: Dictionary)
	var controlled_id := 1
	var area_id := 2
	var generation := 3
	var desired: Dictionary = {}
	var instances: Dictionary = {}
	var effects := Rules.new()
	var references := References.new()
	var closed := false
	var retiring := false

class Body extends Node3D:
	var rigs: Node
	var object_id := 7
	func node_for(id: int, model: int, name: String) -> Node3D:
		return self if id == object_id and model == 0 and name == "root" else null

var checks := 0
var failures: Array[String] = []
var authored_clips: Dictionary = {}

func _initialize() -> void: call_deferred("run")

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func row(serial: int, action: int, target: int, position: Array) -> Dictionary:
	return {"widgetSerial":serial,"type":action,"target":target,"position":position}

func run() -> void:
	var args: Dictionary = {}
	for arg in OS.get_cmdline_user_args():
		var parts := arg.trim_prefix("--").split("=", true, 1)
		if parts.size() == 2: args[parts[0]] = parts[1]
	if not args.has("report") or FileAccess.file_exists(args.report): quit(2); return
	for option in range(-1, 4):
		for flags in range(8):
			check(Targeting.admitted(option, flags) == (option == 2 or option == 1 and flags in [2,3,6,7]), "Native pause matrix " + str([option,flags]))
	check(Targeting.model_name(17,true,4,4,true) == "" and Targeting.model_name(36,true,0,3,true) == "", "Original action exclusions")
	check(Targeting.model_name(4,false,0,3,false) == "gui_hostilem", "Missing attack target medium fallback")
	check(Targeting.model_name(5,true,1,0,true) == "gui_nonhostilem" and Targeting.model_name(5,true,2,2,true) == "gui_hostiles", "Native reaction threshold and default size")
	check(Targeting.model_name(5,true,0,5,true) == "gui_nonhostileh" and Targeting.model_name(5,true,4,4,true) == "gui_hostilel", "Stock size suffixes")
	check(Targeting.native_point([1,2,3]) == Vector3(1,3,-2) and Targeting.native_point([INF,0,0]) == null, "Finite native-to-world point conversion")

	var catalog := Catalog.new()
	var mounted := catalog.mount_install(args.get("install", ""))
	check(mounted,"Pinned installation mounts read-only")
	if not mounted: done(args.report); return
	var world := Fixture.new()
	root.add_child(world)
	world.add_child(world.effects)
	world.add_child(world.references)
	var pool := Pool.new()
	world.references.configure(catalog,pool,"")
	var creature := Body.new()
	creature.rigs = creature
	world.add_child(creature)
	creature.position = Vector3(5,2,1)
	world.instances[7] = creature
	var actions: Array = [row(11,0,0x7f000000,[0,8,1]),row(12,4,7,[1,2,3]),row(13,36,7,[0,0,0])]
	var controller := {"nativeLifetime":18,"objectType":5,"areaId":2,"playerState":{"actionQueue":actions}}
	var target := {"nativeLifetime":21,"objectType":5,"areaId":2,"appearance":{"appearance":0},"replicated":{"reaction":2}}
	world.desired[1] = {"object":controller}
	world.desired[7] = {"object":target}
	var owner := Targeting.new()
	world.add_child(owner)
	owner.configure(world, Targeting.ONLY_WHEN_PAUSED, 1)
	owner.begin_walk([9,1,2])
	check(owner.markers.is_empty() and world.references.stats.requested == 0,"Secondary flag alone admits no models")
	owner.set_pause_flags(3)
	check(owner.markers.size() == 1 and owner.walk_marker.is_empty() and owner.markers.has(12),"Server type 0 never manufactures a destination model")
	owner.begin_walk([3,5,1])
	check(owner.walk_marker.node.visible and owner.walk_marker.node.position == Vector3(3,1,-5),"Primary pause admits a normal local click immediately")
	var walk: Node3D = owner.walk_marker.reference
	check(not owner.walk_rows[11],"Previously received row did not adopt before the local owner existed")
	actions.append(row(14,0,0x7f000000,[40,50,51]))
	owner.observe()
	check(owner.walk_rows[14] and owner.walk_marker.reference == walk and owner.walk_marker.node.position == Vector3(3,1,-5),"New queue action shares the local model and leaves its click position intact")
	check(owner.markers[12].description.name == "gui_hostilel" and owner.markers[12].description.anchor == creature,"Creature binds its physical root and size variant")
	var deadline := Time.get_ticks_msec() + 9000
	while Time.get_ticks_msec() < deadline and (not is_instance_valid(walk.model68) or not is_instance_valid(owner.markers[12].reference.model68)):
		await process_frame
	check(is_instance_valid(walk.model68) and is_instance_valid(owner.markers[12].reference.model68),"Both shipped MDLs publish through the normal reference hub")
	for name in ["gui_walkto", "gui_hostilel"]:
		var clips: Array = world.references.prepared.get(name, {}).get("value", {}).get("rig_asset", {}).get("clips", [])
		authored_clips[name] = clips.map(func(clip): return {"name":clip.name,"length":clip.length})
		check(clips.size() == 1 and clips[0].name == "default", "Original authored feedback clip exists in " + name)
	var previous_clock: Dictionary = walk.model68.rigs.playback_state(0,0)
	owner.begin_walk([5,7,2])
	check(owner.walk_marker.reference == walk and walk.model68.global_position == Vector3(5,2,-7),"Subsequent local click moves the same physical owner immediately")
	var restarted_clock: Dictionary = walk.model68.rigs.playback_state(0,0)
	check(restarted_clock.clip == "default" and restarted_clock.serial > previous_clock.serial and absf(restarted_clock.time) < 0.001,"Repeat click restarts the authored playback phase")
	actions.pop_back()
	owner.observe()
	check(not owner.walk_marker.node.visible and not walk.retired,"Retiring an adopted action detaches the stock singleton without freeing it")
	owner.begin_walk([1,1,1])
	actions.append(row(15,0,0x7f000000,[2,2,2]))
	owner.observe()
	var marker: Node = owner.markers[12].reference
	creature.position.x += 4.0
	world.instance_state_changed.emit(7,target)
	check(owner.markers[12].reference == marker,"Ordinary target movement keeps the existing marker")
	if is_instance_valid(marker.model68):
		marker.synchronize_reference_pose()
		check(marker.model68.global_position == creature.global_position,"Physical indicator follows its surviving creature root")
	owner.set_mode(Targeting.NEVER)
	check(owner.markers.is_empty() and marker.retired and not owner.walk_marker.node.visible and not walk.retired,"Never retires per-action markers and detaches the shared walk marker")
	owner.set_pause_flags(0)
	owner.set_mode(Targeting.ALWAYS)
	check(owner.markers.size() == 1 and owner.walk_marker.reference == walk and owner.walk_marker.node.visible,"Always restores active actions and the retained walk singleton")
	world.instance_removed.emit(7)
	world.instances.erase(7)
	target.nativeLifetime = 23
	world.instance_ready.emit(7,target,creature)
	check(owner.markers.is_empty(),"Old queued target never binds a recycled physical entity")
	actions.clear()
	owner.observe()
	check(owner.markers.is_empty() and not owner.walk_marker.node.visible,"Authoritative queue removal detaches remaining marker")
	actions.append(row(16,0,0x7f000000,[2,3,0]))
	owner.observe()
	check(owner.walk_rows[16] and owner.walk_marker.node.visible,"Queue additions reattach an existing active marker")
	world.retiring = true
	owner.observe()
	check(owner.retired and owner.markers.is_empty() and owner.walk_marker.is_empty() and walk.retired,"Area retirement clears scope and in-flight references")
	world.references.close()
	world.free()
	pool.clear()
	await process_frame
	done(args.report)

func done(path: String) -> void:
	var output := FileAccess.open(path,FileAccess.WRITE)
	output.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"authored_clips":authored_clips}))
	output.close()
	quit(0 if failures.is_empty() else 1)
