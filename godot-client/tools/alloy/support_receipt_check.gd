extends SceneTree

# Exercise the live guard with the same receipt, replacement receipts and
# mutable providers. No client, renderer, module or catalog is required.
const Scene := preload("res://systems/native_render/native_client_support_scene.gd")
const Support := preload("res://systems/native_data/native_client_support.gd")
const PUBLISHED := {"available":true,"scope":"published-static-scene","revision":7}
const HIT := {"available":true,"hit":true,"position":Vector3(99,88,2),"normal":Vector3.BACK}

class World extends Node:
	var generation := 3
	var area_id := 4
	var closed := false
	var retiring := false
	var guards := 0
	var reads := 0
	var current: Variant
	func guard() -> bool:
		guards += 1
		return true
	func read_scene() -> Variant:
		reads += 1
		return current

var failures := []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void:
	var world := World.new()
	var scene := Scene.new()
	check(scene.configure(world,world.guard,world.read_scene,true),"bind")
	world.current = PUBLISHED
	check(scene._checked_world(7) == world,"first")
	check(scene._checked_world(7) == world,"unchanged")
	check(scene._checked_world(8) == null,"unchanged receipt with wrong expectation")
	var mutable := PUBLISHED.duplicate()
	mutable.revision = 8
	world.current = mutable
	check(scene._checked_world(8) == world,"new receipt")
	mutable.revision = 9
	check(scene._checked_world(8) == null,"in-place revision change")
	check(scene._checked_world(9) == world,"current revision")
	mutable.available = false
	check(scene._checked_world(9) == null,"in-place withdrawal")
	mutable.available = true
	check(scene._checked_world(9) == world,"restored")
	world.current = PUBLISHED
	check(scene._checked_world(7) == world,"original after replacement")
	var equivalent := PUBLISHED.duplicate()
	equivalent.revision = 7.0
	equivalent.make_read_only()
	world.current = equivalent
	check(scene._checked_world(7) == null,"different receipt with float revision")
	world.current = null
	check(scene._checked_world(7) == null,"missing witness")
	world.current = PUBLISHED
	check(scene._checked_world(7) == world,"restored after failed provider")
	check(world.guards == 12 and world.reads == 12,"every boundary called both providers")
	check(scene.retire() and scene._checked_world() == null,"retired")
	world.free()

	var seen := []
	var tile := func(_p: Vector3): return true
	var inputs := {"available":true, "area_present":true, "scene_present":true, "tile":tile}
	var later := func(_a: Vector3, _b: Vector3): return {"available":false}
	var ray := func(a: Vector3,b: Vector3):
		seen.append([a,b])
		if seen.size() == 1:
			inputs.trace = later
			return {"available":true,"hit":false}
		return HIT
	inputs.trace = ray
	var point := Vector3(3,4,1)
	var result := Support.project(point,1.0,inputs)
	check(seen == [[Vector3(3,4,2),Vector3(3,4,0)],[Vector3(3,4,90),Vector3(3,4,-9)]],"same provider for both windows")
	check(result == {"available":true,"position":Vector3(3,4,2),"normal":Vector3.BACK,"branch":"original","rays":2,"tiles":1},"candidate XY and hit Z")
	result.position = Vector3.ZERO
	check(HIT.position == Vector3(99,88,2),"independent result")
	check(Support.ray_pair(point,0,2,ray) == {"available":true,"hit":true,"height":2.0,"normal":Vector3.BACK,"rays":1},"ray result")
	check(Support.tile_probe(point,tile) == {"available":true,"present":true},"tile result")
	inputs.clear()
	print("Floor receipt checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)
