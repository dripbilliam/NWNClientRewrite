extends SceneTree

const TargetSource = preload("res://tools/alloy/cx_interact_data.gd")
const Registry = preload("res://systems/entity_registry.gd")
const Roster = preload("res://tools/alloy/chat_roster_check.gd")
const Ingest = preload("res://tools/alloy/chat_ingest_check.gd")
const Gameplay = preload("res://systems/native_gameplay_ui.gd")
const Chat = preload("res://tools/alloy/cx_chat.gd")

static func _rgb(value: Vector3) -> Array[float]:
	return [value.x, value.y, value.z]

func _target_colours(player: Dictionary, path: String) -> bool:
	var objects: Array = player.targetObjects
	if objects.size() != 2 or objects[0].id != player.facts.playerOid or objects[1].id != player.doorId: return false
	var registry := Registry.new()
	registry.configure_live_highlights(registry.hilite_enabled, registry.hilite_glow)
	var colours := []
	for colour in TargetSource.target_colours(registry.hilite_palette):
		colours.append(_rgb(colour))
	# The two stock slots are identical. Exercise the normal palette setter
	# on the private test registry so the second visit can distinguish them.
	registry.set_hilite_color("door", registry.hilite_palette.neutral)
	var changed := []
	for colour in TargetSource.target_colours(registry.hilite_palette):
		changed.append(_rgb(colour))
	registry.free()
	if colours.size() != 5 or changed.size() != 5 or changed[3] == changed[4]: return false
	var member: Dictionary = player.targetMember
	var party := TargetSource.target_party_ids(member.joined)
	var retired := TargetSource.target_party_ids(member.removed)
	if not party.has(int(member.id)) or retired.has(int(member.id)): return false
	var data := {"colours":colours, "changed":changed,
			"party":party, "retiredParty":retired, "member":_rgb(TargetSource.target_colour(member.replicated)),
			"guard":_rgb(TargetSource.target_colour(player.targetGuard.enemy)),
			"door":_rgb(TargetSource.target_colour(objects[1].get("replicated", {}))),
			"placeable":_rgb(TargetSource.target_colour(player.targetPlaceable.get("replicated", {}))),
			"player":_rgb(TargetSource.target_colour(objects[0].get("replicated", {})))}
	var output := FileAccess.open(path + ".target-colours", FileAccess.WRITE)
	if output == null: return false
	output.store_string(JSON.stringify(data, "", false, true))
	output.close()
	return true

func _target_fields(player: Dictionary, path: String) -> bool:
	var members := []
	for state: Dictionary in player.targetParty:
		members.append(TargetSource.target_party_ids(state))
	if members != [[0x80000013], [0x80000013, 0x80000034], [0x80000034], []]: return false
	print("CX target party full=1 add=2 remove=1 empty=0 hud=absent")
	return _name_fields(player.targetNames, player.trade.inventory.areaId,
			{"id":player.trade.inventory.player, "nativeLifetime":1, "clientKnownLifetime":1}, path + ".target")

func _name_fields(packet: Dictionary, area_id: int, actor: Dictionary, destination: String) -> bool:
	var ctx := {"connection":1, "generation":1, "areaId":area_id, "actorNameHistoryComplete":true}
	var row := {"id":actor.id, "objectType":5, "areaId":ctx.areaId,
			"nativeLifetime":actor.nativeLifetime, "clientKnownLifetime":actor.clientKnownLifetime, "nativeActorNameState":packet.records[0]}
	var names := Gameplay.ActorNames.new()
	var reader := Gameplay.TextOwner.new()
	names.observe_world([row], reader, ctx)
	if not names.plate_fields(row, ctx).is_empty(): return false
	row.nativeActorNameState = packet.records[1]
	names.observe_world([row], reader, ctx)
	var supplied := names.plate_fields(row, ctx)
	if supplied != {"first":packet.first, "last":packet.last, "overrideName":""}: return false
	# Deliberate control. Neither a whitespace override nor a new identity can erase the old slots.
	row.nativeActorNameState = packet.records[1].duplicate(true)
	row.nativeActorNameState.revision += 1
	row.nativeActorNameState.override.text = "  "
	names.observe_world([row], reader, ctx)
	var control := names.plate_fields(row, ctx)
	if control != {"first":packet.first, "last":packet.last, "overrideName":"  "}: return false
	row.clientKnownLifetime += 1
	if not names.plate_fields(row, ctx).is_empty(): return false
	var output := FileAccess.open(destination, FileAccess.WRITE)
	output.store_string(JSON.stringify([supplied, control]))
	output.close()
	print("CX target fields constructor=withheld publication=kept whitespace=raw stale=refused")
	return true

func _guard_fields(guard: Dictionary, area_id: int, path: String, install: String) -> bool:
	if not _name_fields(guard.names, area_id, guard, path + ".guard-name"): return false
	var catalog := preload("res://systems/native_data/resource_catalog.gd").new()
	if not catalog.mount_install(install): return false
	var table := preload("res://systems/native_data/two_da.gd").new()
	var rules := preload("res://systems/native_data/game_ui_rules.gd").new()
	rules.text = Gameplay.TextOwner.new()
	rules.text.publish_table("portraits", table.parse(catalog.get_resource("portraits", 2017).get_string_from_ascii()))
	var portrait := rules.portrait({"replicated":{"portrait":guard.portrait}}, 3)
	if portrait.is_empty() or not (catalog.has_resource(portrait, 3) or catalog.has_resource(portrait, 2033)): return false
	var header: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".guard-name"))[0]
	header.portrait = portrait
	header.id = int(guard.id)
	header.area = area_id
	header.native = int(guard.nativeLifetime)
	header.known = int(guard.clientKnownLifetime)
	var output := FileAccess.open(path + ".guard", FileAccess.WRITE)
	if output == null: return false
	output.store_string(JSON.stringify(header))
	output.close()
	print("CX target guard portrait ", portrait)
	return true

func _initialize() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var inputs: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var readings := []
	var received := false
	var colours_received := false
	for player in inputs:
		if player.has("targetObjects"):
			if colours_received or not _target_colours(player, path) or not _name_fields(
					player.plateNames, int(player.targetMember.queue.withdrawn.playerAreaId), player.cameraActor, path + ".plate"):
				quit(1)
				return
			if not _guard_fields(player.targetGuard, int(player.targetMember.queue.withdrawn.playerAreaId),
					path, OS.get_cmdline_user_args()[1]):
				quit(1)
				return
			colours_received = true
		if player.has("chatSpeech"):
			received = _target_fields(player, path) and Ingest.write(OS.get_cmdline_user_args()[1], path, player.chatSpeech) and Roster.write(path, player.chatRoster)
		for snapshot in player.get("chatClock", []):
			var clock := Chat.module_clock(Gameplay.desktop_world_header(snapshot))
			if clock.x != int(snapshot.time.hour) or clock.y != int(snapshot.module.minutesPerHour):
				quit(1)
				return
			readings.append([clock.x, clock.y])
	if not received or not colours_received or readings.size() != 3 or readings[1][0] != 23 or readings[2][0] != 0 \
			or Chat.module_clock(Gameplay.desktop_world_header({})) != Vector2i(-1, 0):
		quit(1)
		return
	var out := FileAccess.open(path + ".clock", FileAccess.WRITE)
	out.store_string(JSON.stringify(readings))
	out.close()
	print("CX chat module readings ", readings)
	quit(0)
