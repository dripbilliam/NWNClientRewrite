extends SceneTree

# Process actual extension releases one at a time, with the sender's
# current quickbar after the preceding packet. No local item setter.
func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var install := OS.get_environment("NWNANALOG_CATALOG_TEST_INSTALL")
	var device := preload("res://tools/alloy/storm_audio_check.gd").new()
	device.catalog = preload("res://systems/native_data/resource_catalog.gd").new()
	if AudioServer.get_driver_name() != "Dummy" or not device.catalog.mount_install(install) \
			or not device.catalog.mount_erf(install.path_join("data/nwm/Chapter1.nwm"), 4000000):
		push_error("Inventory audio needs the installed module and silent driver")
		quit(1)
		return
	root.add_child(device)
	var audio := device.world_audio
	device.add_child(audio)
	audio.configure(device)
	var ui = preload("res://systems/native_gameplay_ui.gd").new()
	ui.gui_sound_requested.connect(func(resource): audio.one_shot(resource, null, 0, 9, 0, 0))
	var players: Array = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	var player_inventory := {}
	for player in players:
		if player.has("trade"): player_inventory = player.trade.inventory
	var desktop = preload("res://systems/native_game_desktop.gd").new()
	var inventory = preload("res://systems/native_inventory.gd").new()
	var panel = preload("res://tools/alloy/cx_inventory.gd").new()
	inventory.add_child(panel)
	var actor := int(player_inventory.player)
	inventory.controlled_id = actor
	panel.inventory = inventory
	panel.player = actor
	ui.desktop = desktop
	desktop.owner_ui = ui
	panel.ui = ui
	desktop.actor_id = actor
	desktop.generation = 1
	desktop.area_id = int(player_inventory.areaId)
	desktop.objects[actor] = {"id":actor, "objectType":5, "areaId":desktop.area_id,
			"clientKnownLifetime":player_inventory.actorLifetime}
	inventory.containers["C"] = int(player_inventory.owned.items[0].id)
	inventory.inventories["C"] = {"receipt":int(player_inventory.owned.receipt),
			"ownerAdmission":int(player_inventory.owned.ownerAdmission)}
	for row in player_inventory.items + player_inventory.owned.items + player_inventory.loot.items:
		if row.channel not in ["R", "C", "I"]: continue
		var id := int(row.id)
		inventory.objects[id] = row
		desktop.objects[id] = row
		panel._published[id] = [[row.get("nativeLifetime"), row.clientKnownLifetime, row.inventoryAdmission],
				row.item, row.owner, row.channel, row.get("x"), row.get("y"), 0, 0, inventory._action_cell(id)]
	var requests := []
	desktop.request.connect(func(request): requests.append(request.duplicate(true)))
	inventory.request.connect(func(request): requests.append(request.duplicate(true)))
	while true:
		var line := OS.read_string_from_stdin(65536)
		if line.strip_edges().is_empty(): break
		var input: Dictionary = JSON.parse_string(line)
		if input.has("sale"):
			inventory.store = input.store
			var id := int(input.sale)
			var sell := {"kind":"native-store", "operation":"sell", "itemId":id, "storeGeneration":inventory.store.generation}
			inventory.send_command(sell)
			inventory.send_command(sell)
			if requests.size() > 1: break
			print("CX desktop request=", JSON.stringify({} if requests.is_empty() else requests.pop_front()))
			continue
		if input.has("reply"):
			var before := audio.history.size()
			var id := int(input.item)
			var original: Dictionary = desktop.objects[id]
			if input.get("replaced", false):
				desktop.objects[id] = original.merged({"inventoryAdmission":int(original.inventoryAdmission) + 1}, true)
			desktop.receive(input.reply)
			desktop.objects[id] = original
			desktop.receive(input.reply)
			var played := []
			for entry in audio.history.slice(before):
				if entry.profile.positional or entry.profile.loop or entry.profile.priority != 9 \
						or entry.duration <= 0 or entry.metadata.get("cxGenerated", false):
					push_error("Invalid item audio profile")
				played.append(entry.name)
				audio.destroy(entry.id)
			print("CX desktop request=", JSON.stringify({"played":played, "error":device.error}))
			continue
		var event: Array = input.event
		var slot := int(event[3])
		desktop.quick_bindings = input.buttons.duplicate(true)
		desktop.state.quickbar = input.buttons
		# The accepted row can get ahead of the last drawn button.
		var current: Dictionary = desktop.state.quickbar[slot]
		desktop.state.quickbar[slot] = {}
		if not panel._action(event).is_empty() or not requests.is_empty(): break
		desktop.state.quickbar[slot] = current
		if not panel._action(event).is_empty() or requests.size() != 1: break
		print("CX desktop request=", JSON.stringify(requests.pop_front()))
	panel.ui = null
	audio.close()
	if not desktop._item_drops.is_empty() or not audio.voices.is_empty() or not audio.resources.is_empty():
		push_error("Outstanding item drop or voice")
	device.free()
	ui.free()
	inventory.free()
	desktop.free()
	quit(0)