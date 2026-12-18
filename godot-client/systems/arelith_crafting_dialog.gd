extends RefCounted
## A search result sends only the numeric recipe ID as a private Tell.
## The by-ID reply stays tied to the exact prompt that offered it.
const Policy = preload("res://systems/native_data/arelith_crafting_policy.gd")
const ChatReply = preload("res://systems/native_data/chat_reply.gd")

var ui
var view
var character: Callable
var timer: Timer
var enabled := false
var pending: Dictionary = {}

func configure(owner_ui, current_character: Callable) -> void:
	ui = owner_ui
	view = ui.conversation
	character = current_character
	view.recipe_selected.connect(_select)
	timer = Timer.new()
	timer.one_shot = true
	timer.timeout.connect(_failed.bind(tr("Tell timed out. No option selected.")))
	view.add_child(timer)

func set_enabled(value: bool) -> void:
	enabled = value
	if not enabled and is_instance_valid(view):
		_failed("")
		view.release_crafting_panel()

func cancel() -> void:
	if is_instance_valid(timer): timer.stop()
	pending = {}

func reset() -> void:
	cancel()
	if is_instance_valid(view) and view.crafting_panel_active(): view.reset()

func observe_entry(row: Dictionary) -> void:
	cancel()
	if not enabled: return
	var details := Policy.root_details(row.rich)
	if details.is_empty() and not view.crafting_panel_active(): return
	var identity: String = character.call()
	if identity.is_empty(): return
	# Only the first page needs the rank prompt. Keep the rest of the
	# conversation scoped to the same owner, speaker and controlled actor.
	var owner := int(row.get("ownerId", -1))
	var speaker := int(row.get("speakerId", -1))
	var scope := [owner, speaker, identity, ui.generation, ui.area_id, ui.controlled_id]
	var continuation: bool = view.opened and view.crafting.get("confirmed", false) and view.crafting.scope == scope \
		and (owner not in [-1, 0x7f000000] or speaker not in [-1, 0x7f000000])
	if not details.is_empty() or continuation:
		row.crafting = details.merged({"scope":scope, "root":not details.is_empty(), "confirmed":continuation})

func _error(reason: String) -> void:
	view.present({"kind":"dialog-error", "entryId":view.entry_id, "text":reason})

func _select(id: int) -> void:
	if not enabled or not view.crafting.get("root", false) or view.pending or not pending.is_empty() \
			or view.entry_id < 0 or view.local_end or id <= 0 or ui.dialogue_change_queued():
		return
	var reply := Policy.production_reply(view.entry_rich, view.rows)
	if reply < 0 or not view.available(reply): return
	var identity: String = character.call()
	var players: Array = ui.desktop.state.get("players", [])
	var player_id := ChatReply.for_speaker(players, ui.controlled_id)
	var account: String = ChatReply.player(players, player_id).get("name", "")
	if identity.is_empty() or ui.desktop.actor_id != ui.controlled_id or player_id < 0 \
			or player_id >= ChatReply.NO_PLAYER or account.is_empty():
		_error(tr("Unable to address a Tell to yourself."))
		return
	var request_id := maxi(1, Time.get_ticks_usec())
	pending = {"request":request_id, "serial":view.serial, "entry":view.entry_id, "reply":reply,
		"identity":identity, "generation":ui.generation, "area":ui.area_id, "actor":ui.controlled_id}
	view.mark_reply_pending()
	timer.start(6.0)
	ui.desktop.command({"kind":"chat", "channel":4, "playerId":player_id, "playerAccount":account,
		"text":str(id), "craftingRequestId":request_id})

func _same_page() -> bool:
	return not pending.is_empty() and view.opened and view.crafting_panel_active() and view.pending \
		and view.serial == pending.serial and view.entry_id == pending.entry

func _failed(reason: String) -> void:
	var locked := _same_page()
	cancel()
	if locked: _error(reason)

func chat_result(message: Dictionary) -> void:
	if pending.is_empty() or int(message.get("craftingRequestId", -1)) != pending.request \
			or int(message.get("generation", -1)) != pending.generation \
			or int(message.get("areaId", -1)) != pending.area or int(message.get("actorId", -1)) != pending.actor:
		return
	if not _same_page():
		cancel()
		return
	if message.get("accepted") != true:
		_failed(tr("Tell failed. No option selected."))
		return
	var reply: int = pending.reply
	if not enabled or character.call() != pending.identity or ui.dialogue_change_queued() \
			or ui.generation != pending.generation or ui.area_id != pending.area or ui.controlled_id != pending.actor \
			or Policy.production_reply(view.entry_rich, view.rows) != reply or not view.available(reply):
		_failed(tr("The workstation choices changed."))
		return
	cancel()
	view.pending = false
	view.choose(reply)
	if not view.pending: _error(tr("Choice unavailable."))
