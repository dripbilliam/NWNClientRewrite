extends Node

var owner_frame
var state: Dictionary = {}
var context: Array = []
var seen := -1
var wanted := false
var enabled := true
var preferences
var pending_id := -1
var alloy

func configure(owner) -> void:
	owner_frame = owner
	var config := ConfigFile.new()
	if not owner.panel.settings_path.is_empty() and config.load(owner.panel.settings_path) == OK:
		enabled = bool(config.get_value("ui", "party_invite_popup", true))
	alloy = preload("res://tools/alloy/cx_invitation.gd").new(self)

func bind_preferences(value) -> void:
	preferences = value
	# The stock HUD copies the setting when initialized. Its own checkbox
	# writes the live HUD value directly, independently of Game Options.
	enabled = preferences.party_invite_popup

func _lifetime() -> Array:
	var actor: Dictionary = owner_frame.desktop.actor()
	return [actor.get("nativeLifetime"), actor.get("clientKnownLifetime")]

func current_notice() -> bool:
	if not wanted or not is_instance_valid(owner_frame) or owner_frame.closed or owner_frame.desktop.closed \
			or state.get("scope", []) != owner_frame.scope() or state.get("inviter", -1) != owner_frame.invitation(): return false
	var notice = owner_frame.desktop.state.get("partyInviteNotice")
	return notice is Dictionary and int(notice.get("serial", -1)) == state.notice and state.lifetime == _lifetime() \
			and not owner_frame.desktop.actor().get("replicationRemoved", false) \
			and int(notice.get("inviter", -1)) == state.inviter

func _withdraw() -> void:
	if pending_id >= 0: owner_frame.pending.erase(pending_id)
	wanted = false
	pending_id = -1
	state.clear()
	alloy.cancel_input()

func observe() -> void:
	var scope: Array = owner_frame.scope()
	if scope != context:
		reset_view()
		context = scope
	var notice = owner_frame.desktop.state.get("partyInviteNotice")
	var inviter: int = owner_frame.invitation()
	if wanted and not current_notice(): _withdraw()
	if inviter < 0 or inviter == 2130706432: return
	if not notice is Dictionary or int(notice.get("serial", -1)) <= seen: return
	if int(notice.get("inviter", -1)) != inviter: return
	seen = int(notice.serial)
	if not enabled: return
	wanted = true
	pending_id = -1
	state = {"scope":scope.duplicate(), "inviter":inviter, "notice":seen, "lifetime":_lifetime()}

func set_enabled(value: bool) -> void:
	if not current_notice(): return
	var error: Error
	if is_instance_valid(preferences):
		error = preferences.save_party_invite_popup_now(value)
	else:
		var config := ConfigFile.new()
		config.load(owner_frame.panel.settings_path)
		config.set_value("ui", "party_invite_popup", value)
		error = config.save(owner_frame.panel.settings_path)
	if error != OK:
		owner_frame.set_help("Could not save the party invitation preference.")
		return
	enabled = value

func reply(operation: String) -> void:
	if pending_id >= 0 or not current_notice(): return
	var request := {"operation":operation, "targetId":int(state.inviter), "noticeSerial":state.notice}
	var player_id := int(owner_frame.desktop.state.partyInviteNotice.get("inviterPlayerId", -1))
	if player_id >= 0: request.inviterPlayerId = player_id
	owner_frame.send("native-party", request, true)
	pending_id = owner_frame.serial

func receive(message: Dictionary) -> void:
	if pending_id < 0 or int(message.get("requestId", -1)) != pending_id: return
	pending_id = -1
	if message.get("accepted", false): _withdraw()

func reset_view() -> void:
	# The last server notice stays in the header across area and owner changes.
	_withdraw()

func blocks_pointer(point: Vector2) -> bool:
	return alloy.pick(point) >= 0

func snapshot() -> Dictionary:
	return {"ready":alloy.view >= 0, "visible":is_instance_valid(alloy.panel) and alloy.panel.visible,
			"enabled":enabled, "pending":pending_id >= 0}

func close() -> void:
	reset_view()
	alloy.close()
