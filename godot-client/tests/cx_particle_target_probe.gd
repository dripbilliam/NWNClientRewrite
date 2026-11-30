extends SceneTree

const LiveWorld=preload("res://systems/native_render/live_world.gd")
const Emitter=preload("res://systems/native_render/particle_emitter.gd")
const Reference=preload("res://systems/native_render/model_reference.gd")

class Endpoint extends Node3D:
	func retire() -> void: pass

class ReferenceHub extends Node:
	var waiting: Dictionary={}

	func request_reference(reference: Node3D,resource: String) -> void:
		reference.generation=1
		waiting[resource]=reference

	func cancel_reference(reference: Node3D) -> void:
		for resource in waiting.keys():
			if waiting[resource]==reference: waiting.erase(resource)

	func publish(resource: String,anchor: Node3D) -> Node3D:
		var reference: Node3D=waiting[resource]
		var endpoint:=Endpoint.new()
		if not reference.install_model(endpoint,1):
			endpoint.free()
			return null
		if not reference.reattach_to(anchor): return null
		waiting.erase(resource)
		return reference

var failures: Array[String]=[]

func _initialize() -> void:
	run.call_deferred()

func check(condition: bool,message: String) -> void:
	if not condition: failures.append(message)

func endpoint_anchor(world: Node3D,position: Vector3) -> Node3D:
	var anchor:=Node3D.new()
	anchor.position=position
	world.add_child(anchor)
	return anchor

func make_emitter(world: Node3D,label: String,position:Vector3,texture: Texture2D,overrides: Dictionary,track: Dictionary={},scene_services: Dictionary={}) -> Node3D:
	var part:=Node3D.new()
	part.position=position
	world.add_child(part)
	var emitter:=Emitter.new()
	emitter.name=label
	emitter.source_path=NodePath("..")
	emitter.source_model_flags=0
	emitter.original_texture=texture
	emitter.original_properties={
		"update":"Single","render":"Normal","blend":"Normal","flags":1,
		"birthrate":1,"lifeexp":1,"loop":1,"velocity":0,"sizestart":0.8,"sizeend":0.8,
		"alphastart":1.0,"alphaend":1.0,"colorstart":[1.0,1.0,0.8],"colorend":[1.0,1.0,0.8]
	}
	emitter.original_properties.merge(overrides,true)
	if not scene_services.is_empty():
		emitter.services=scene_services
		emitter.collision_indices_provider=func():return []
	if not track.is_empty():
		emitter.physical_part=0
		emitter.channel_asset={"clips":[{"name":"default","length":10.0,"emitterTracks":[track]}]}
	var count:=2 if label=="bolt" else (1 if scene_services.is_empty() else 0)
	for index in count:
		var reference:=Reference.new()
		reference.name="Reference"+str(index)
		reference.original_header={"model":label+str(index)}
		part.add_child(reference)
		emitter.reference_paths.append(NodePath("../"+str(reference.name)))
	part.add_child(emitter)
	return emitter

func positions(emitter: Node3D) -> Array:
	var state: Dictionary=emitter.native_owner.call("dispatch",2,{},{})
	return state.active188.records.map(func(p):return Vector3(p.position10[0],p.position10[2],-p.position10[1]))

func mix_rng(value: int) -> int:
	value=(value^(value<<13))&0xffffffff
	value=(value^(value>>17))&0xffffffff
	value=(value^(value<<5))&0xffffffff
	return value if value!=0 else 0x01234567

func run() -> void:
	root.set_flag(Window.FLAG_NO_FOCUS,true)
	root.size=Vector2i(360,240)
	var prior:=OS.get_environment("NWN_PARTICLE_PRESENTATION")
	OS.set_environment("NWN_PARTICLE_PRESENTATION","cx")
	var world:=LiveWorld.new()
	world.set_meta("native_surface_output",true)
	root.add_child(world)
	world.set_process(false)
	# The independent wind manager initializes from the world's old RNG.
	# Exclude its background ticks from the emitter RNG assertion.
	world.point_wind.set_process(false)
	var world_rng_draws:=int(world.get_meta("native_particle_random").draws)
	OS.set_environment("NWN_PARTICLE_PRESENTATION",prior)
	var group=world.particle_stream_group
	if group==null or group.closed:
		push_error("CX world owner could not initialize")
		world.free()
		quit(1)
		return
	group.set_process(false)
	var hub:=ReferenceHub.new()
	world.add_child(hub)
	world.set_meta("native_reference_hub",hub)
	var camera:=Camera3D.new()
	camera.position=Vector3(0,0,12)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=24.0
	world.add_child(camera)
	camera.current=true
	var image:=Image.create(1,1,false,Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture:=ImageTexture.create_from_image(image)
	var bolt:=make_emitter(world,"bolt",Vector3(-4,0,0),texture,{
		"update":"Lightning","render":"Linked","birthrate":6,"lightningdelay":10.0,
		"lightningradius":0.7,"lightningscale":0.0
	})
	var bezier:=make_emitter(world,"curve",Vector3(0,3,0),texture,{"flags":3,"combinetime":0.0},{
		"part":0,"property":"p2p_bezier2","frames":[{"time":0.0,"value":[3.0]}]
	})
	var gravity:=make_emitter(world,"gravity",Vector3(0,-4,0),texture,{
		"lifeexp":20.0,"grav":40.0,"threshold":0.1,"drag":1.0
	})
	for emitter in [bolt,bezier,gravity]:
		check(emitter.native_owner!=null and emitter.failure.is_empty() and not emitter.is_processing(),
			"Targeted emitter is owned only by the CX stream "+str(emitter.name))
	if not failures.is_empty():
		for failure in failures: push_error(failure)
		world.free()
		quit(1)
		return

	var other_anchor:=endpoint_anchor(world,Vector3(4,0,0))
	var other:=hub.publish("bolt1",other_anchor)
	hub.publish("curve0",endpoint_anchor(world,Vector3(4,3,0)))
	hub.publish("gravity0",endpoint_anchor(world,Vector3(1.5,-4,0)))
	group.step(0.25)
	var first:=positions(bolt)
	check(first.size()==6 and first.back().is_equal_approx(other_anchor.position),"Lightning uses the first live endpoint while an earlier reference is pending")
	check(first.size()==6 and first.slice(1,-1).any(func(p):return absf(p.y)+absf(p.z)>0.01),"Even lightning populations have initialized fractal midpoints")
	group.step(0.25)
	var curve:=positions(bezier)
	check(curve.size()==1 and curve[0].x>0 and curve[0].y>3.5,"Bezier movement reads an animated authored control point")
	var gravity_state: Dictionary=gravity.native_owner.call("dispatch",2,{},{})
	check(gravity_state.active188.records.size()==1 and gravity_state.active188.records[0].age==20.0,
		"Gravity movement detects arrival across the swept segment")
	other_anchor.position=Vector3(-7,0,0)
	other.synchronize_reference_pose()
	group.step(0.25)
	check(positions(bolt).back().is_equal_approx(other_anchor.position),"Lightning keeps its endpoint during a direction reversal and distance change")

	var preferred_anchor:=endpoint_anchor(world,Vector3(3,2,0))
	var preferred:=hub.publish("bolt0",preferred_anchor)
	group.step(0.25)
	check(positions(bolt).back().is_equal_approx(preferred_anchor.position),"Lightning switches when its first authored reference becomes live")
	group.step(0.25)
	check(positions(bezier)[0].is_equal_approx(Vector3(4,3,0)),"Bezier movement lands exactly on the target")
	preferred.retire()
	other.retire()
	group.step(0.25)
	check(positions(bolt).is_empty(),"Retiring both targets removes the old bolt")
	var inactive: Dictionary=bolt.native_owner.call("dispatch",2,{},{})
	check(inactive.free130.records.size()==6,"Retiring the endpoint returns the chain to the pool")
	# Install a replacement reference at the same authored child location.
	var bolt_part:=bolt.get_parent()
	preferred.free()
	var replacement:=Reference.new()
	replacement.name="Reference0"
	replacement.original_header={"model":"replacement"}
	bolt_part.add_child(replacement)
	hub.publish("replacement",preferred_anchor)
	group.step(0.25)
	check(positions(bolt).size()==6 and positions(bolt).back().is_equal_approx(preferred_anchor.position),
		"Reattached lightning reuses slots and draws against the new target")
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var result: Dictionary=group.snapshot()
	check(result.native.fallbacks==0 and result.fast_members==3 and result.renderer.last_draws>0,
		"All targeted effects make it to the CX Vulkan stream")
	var service_calls:={"wind":0,"collision":0}
	var wind:=func(_position: Array,_delta: float):
		service_calls.wind+=1
		return [1.5,0.0,0.0]
	var collide:=func(_start: Array,_end: Array,point: Array,hit: Dictionary):
		service_calls.collision+=1
		point[2]=-6.5
		hit.normal=[0.0,0.0,1.0]
		return true
	var bolt_rng: Dictionary=group.info(bolt.get_instance_id())
	bolt.set_particles_enabled(false)
	var custom:=make_emitter(world,"services",Vector3(0,-7,0),texture,{"flags":20,"randvel":0.75},{},{"wind":wind,"collide":collide})
	group.step(0.25)
	group.step(0.25)
	check(custom.failure.is_empty() and group.fast_members==4,"Custom scene services remain in the CX backend")
	check(service_calls.wind>0 and service_calls.collision>0,"Native simulation calls the emitter's authored wind and collision services")
	var collided:=positions(custom)
	check(collided.size()==1 and absf(collided[0].x-1.5)<0.01 and absf(collided[0].y+6.48)<0.01,
		"The particle takes custom wind displacement and stops at the custom surface")
	var custom_id:=custom.get_instance_id()
	var expected:=mix_rng(((custom_id&0xffffffff)*0x9e3779b9+(custom_id>>32)+1)&0xffffffff)
	var custom_rng: Dictionary=group.info(custom_id)
	check(custom_rng.cx_rng_draws==2 and custom_rng.cx_rng_state==mix_rng(mix_rng(expected)),
		"Native birth jitter consumes the two expected CX xorshift draws")
	var paused_rng: Dictionary=group.info(bolt.get_instance_id())
	check(bolt_rng.cx_rng_draws>0 and paused_rng.cx_rng_state==bolt_rng.cx_rng_state and paused_rng.cx_rng_draws==bolt_rng.cx_rng_draws,
		"Drawing another emitter leaves the paused lightning stream untouched")
	check(world.get_meta("native_particle_random").draws==world_rng_draws,"No CX emitter advanced the world's original RNG")
	world.close()
	world.free()
	await process_frame
	for failure in failures: push_error(failure)
	if failures.is_empty(): print("CX particle target motion PASS")
	quit(0 if failures.is_empty() else 1)
