extends RefCounted

# Opt-in DensePerf regression. Mount original local bytes only on the test
# catalog. The ordinary model worker, MTR lookup, texture queue and Vulkan
# world pass must accept the real weapon with no Godot model or raster.
const FILES := {
	"wspsc_b_031:2002":"4f141b81f915ce16c7cd33cdf42efdd758ea60d3",
	"wspsc_m_031:2002":"37859331181dd573bd06e8035b5d4f2f580df719",
	"wspsc_t_031:2002":"00cbcf976910145bc5fbb81005baf62cbb73e6c8",
	"wspsc_031:2072":"d4f89153cb4ffa32043908ab18ac7d0900c067ba",
	"wspsc_031:3":"db4ea748cf3a952bcd28735a436c2645cfd87784",
	"wspsc_031_n:3":"71aba0a7a67bc66fe251de0faab6d05dfc4030d8",
	"wspsc_031_s:3":"ef38300c9bdf276ecbbd2c305cae1869d7ca394e",
}
const MODELS := ["wspsc_b_031", "wspsc_m_031", "wspsc_t_031"]
const BACKEND := &"NwnAlloy"

static func run(check, visit: Dictionary, folder: String) -> String:
	var session = check.session
	var world = session.world
	var catalog = world.terrain.assets.catalog
	var before: Dictionary = catalog._development_entries
	var entries := before.duplicate()
	for name: String in FILES:
		var bytes := FileAccess.get_file_as_bytes(folder.path_join(FILES[name] + ".raw"))
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA1)
		digest.update(bytes)
		if bytes.is_empty() or digest.finish().hex_encode() != FILES[name]:
			return "Missing or incorrect local weapon fixture " + name
		entries[name] = {"bytes":bytes, "identity":FILES[name]}
	catalog.install_development_entries(entries)
	var issue := ""
	for repeat in 2:
		var placed: Array[int] = []
		issue = await _show(check, world, visit, catalog, placed, repeat == 1)
		# A timed-out test stops processing. Still release on the original
		# active connection, never on a replacement area with recycled IDs.
		if not is_instance_valid(world) or session.world != world or world.retiring or world.closed \
				or session.session_connection != visit.connection or session.epoch != visit.epoch:
			issue = "Lost world during weapon check"
			break
		for id in placed:
			var reply: String = ClassDB.class_call_static(BACKEND, &"remove", visit.epoch, id)
			if not reply.is_empty() and issue.is_empty(): issue = reply
		if not issue.is_empty(): break
		# Removing the objects must retire all their parts. CX deliberately
		# keeps recipes and textures with an idle model until eviction.
		var last := int(visit.presents + visit.indexedRaster.presents)
		while true:
			await session.process_frame
			if not check._same_visit(world, visit):
				issue = "Lost world on test weapon removal"
				break
			var after: Dictionary = session._alloy_renderer.stats()
			if after.presents <= last: continue
			if after.props != visit.props or after.propParts != visit.propParts:
				issue = "Test weapon still has live scene parts after removal"
			break
		if not issue.is_empty(): break
	catalog.install_development_entries(before)
	return issue

static func _show(check, world, visit: Dictionary, catalog, placed: Array[int], warm: bool) -> String:
	var prior: Dictionary = check.session._alloy_renderer.stats()
	for key: String in FILES:
		var bits := key.split(":")
		var source: Dictionary = catalog.location(bits[0], int(bits[1]))
		if source.get("entry", {}).get("identity", "") != FILES[key]: return "Unexpected winner for " + key
	var origin: Dictionary = visit.controlled
	for index in MODELS.size():
		var id := 0x70000010 + index
		if world.instances.has(id) or world.desired.has(id): return "Fixture ID already used"
		var reply: String = ClassDB.class_call_static(BACKEND, &"place", visit.epoch, id, MODELS[index], 9)
		if not reply.is_empty(): return reply
		placed.append(id)
		reply = ClassDB.class_call_static(BACKEND, &"pose", visit.epoch, id,
				origin.x + 1.4, origin.y, origin.z + 3.6, 0.0, 0.0, 0.0, 1.0, 3.0)
		if not reply.is_empty(): return reply
	var session = check.session
	while check._same_visit(world, visit) and not session.closing:
		await session.process_frame
		if not check._same_visit(world, visit): break
		var now: Dictionary = session._alloy_renderer.stats()
		if now.presents < prior.presents + 30: continue
		if now.faults or now.skipped or now.streaming.failed or now.props != visit.props + MODELS.size() \
				or now.propParts != visit.propParts + MODELS.size() \
				or now.catalog.materials <= visit.catalog.materials or now.catalog.rasters < visit.catalog.rasters + 3 \
				or now.textures < visit.textures + 3:
			return "Weapon material or three live raster uploads missing"
		var trace: Variant = now.get("placementTexture")
		if not trace is Dictionary or trace.resref != "wspsc_031_s" or trace.reads != 1 or trace.uses != 3 \
				or trace.sha256 != "CA362509EB275A0A7B9E1492842161AD082EBAAF34F84C9815AC7B9BFC075B2F" \
				or trace.width != 512 or trace.height != 512 or trace.levels != 10:
			return "Unexpected CX specular map receipt " + str(trace)
		if warm:
			if trace != visit.indexedRaster.receipt or now.catalog.rasters != prior.catalog.rasters \
					or now.streaming.uploads != prior.streaming.uploads:
				return "Weapon reuse changed the resident map or repeated its load"
			visit.indexedRaster.presents = int(now.presents - visit.presents)
			visit.indexedRaster.reused = true
			return ""
		visit.indexedRaster = {"source":FILES["wspsc_031_s:3"], "presents":now.presents - visit.presents,
			"rasters":now.catalog.rasters - visit.catalog.rasters, "textures":now.textures - visit.textures,
			"receipt":trace, "materials":now.catalog.materials - visit.catalog.materials, "models":now.props - visit.props}
		var window: Window = session.root
		var rect := Rect2i(window.position, window.size)
		var image := DisplayServer.screen_get_image_rect(rect)
		var path := str(session.args.report).trim_suffix(".json") + ".raster-%d.png" % visit.connection
		if image == null or image.is_empty() or image.save_png(path) != OK: return "Weapon capture failed"
		return ""
	return "Lost area during weapon presentation"
