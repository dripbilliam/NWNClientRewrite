extends SceneTree

# Process actual extension releases one at a time, with the sender's
# current quickbar after the preceding packet. No local item setter.
func _initialize() -> void:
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
	panel.ui = {"desktop":desktop}
	desktop.actor_id = actor
	desktop.generation = 1
	desktop.area_id = int(player_inventory.areaId)
	desktop.objects[actor] = {"id":actor}
	inventory.containers["C"] = int(player_inventory.owned.items[0].id)
	inventory.inventories["C"] = {"receipt":int(player_inventory.owned.receipt)}
	for row in player_inventory.items + player_inventory.owned.items:
		if row.channel not in ["R", "C", "I"]: continue
		var id := int(row.id)
		inventory.objects[id] = row
		desktop.objects[id] = row
		panel._published[id] = [[row.get("nativeLifetime"), row.clientKnownLifetime, row.inventoryAdmission],
				row.item, row.owner, row.channel, row.get("x"), row.get("y"), 0, 0, inventory._action_cell(id)]
	var requests := []
	desktop.request.connect(func(request): requests.append(request.duplicate(true)))
	while true:
		var line := OS.read_string_from_stdin(65536)
		if line.strip_edges().is_empty(): break
		var input: Dictionary = JSON.parse_string(line)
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
	inventory.free()
	desktop.free()
	quit(0)