extends SceneTree

# This private run asks the actual creature command producer for its rows
# and accepts receipts locally. It never sends a party or chat message.
const Policy := preload("res://systems/native_data/item_radial.gd")
const Creature := preload("res://systems/native_data/creature_radial.gd")
var creature := Creature.new()
var player := 0
var receipts := []
var probes := 0

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not run(args[0]):
		push_error("CX installed menu input check failed")
		quit(1)
		return
	quit(0)

func run(root: String) -> bool:
	var players: Array = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("NWNANALOG_SPELL_PLAYERS")))
	for record in players:
		if record.has("withdrawn"): player = int(record.facts.playerOid)
	if not player: return false
	var text := preload("res://systems/native_data/talk_text.gd").new()
	var catalog := preload("res://systems/native_data/resource_catalog.gd").new()
	if not catalog.mount_install(root) or not text.base.open_file(root.path_join("lang/en/data/dialog.tlk")): return false
	creature.rules = Policy.Rules.new()
	creature.rules.text = text
	var extension := "res://tools/alloy/alloy.gdextension"
	if not GDExtensionManager.is_extension_loaded(extension):
		if GDExtensionManager.load_extension(extension) != GDExtensionManager.LOAD_STATUS_OK: return false
	var error: Variant = ClassDB.class_call_static(&"NwnAlloy", &"check_catalog_menu", catalog, self)
	if not error is String or not error.is_empty():
		push_error(str(error))
		return false
	print("CX commands player=", player, " probes=", probes, " receipts=", receipts.size())
	return receipts.is_empty() and probes == 0

func get_slots(parent: int) -> Array:
	if parent != 0: return []
	var rows := []
	for entry in creature.commands():
		rows.append(Policy.menu_slot(entry, rows.size() + 1, false, false))
	return rows

func self_action(actor: int, key: String, param: int, spell: int, cls: int, domain: int, meta: int, spontaneous: int, activate: int) -> int:
	if actor != player or key != "chat" or [spell,cls,domain,meta,spontaneous] != [0,0,0,0,0]: return -1
	probes += 1
	if creature.common.command(param).is_empty(): return 0
	if activate: receipts.append(param)
	return 1