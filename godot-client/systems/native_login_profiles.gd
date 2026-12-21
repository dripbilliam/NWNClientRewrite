extends "res://systems/draggable_panel.gd"
signal request(message: Dictionary)
signal used

const Profiles = preload("res://systems/native_data/login_profiles.gd")
var service := Profiles.new()
var request_id: int:
	get: return service.request_id
var view_id: int:
	get: return service.view_id
var connection: int:
	get: return service.connection
var state: Dictionary:
	get: return service.state
var profiles: OptionButton
var profile_label: LineEdit
var player_name: LineEdit
var cd_key: LineEdit
var notice: Label
var save_profile: Button
var use_profile: Button
var delete_profile: Button
var new_profile: Button
func setup(storage: String="user://native-menu-layout.cfg") -> void:
	configure("Login profiles","login-profiles",Vector2(240,120),storage); close_hides=false; close_requested.connect(close_panel)
	var built:=MenuBuilder.build(content,preload("res://systems/native_data/login_profiles_layout.gd").definition()); assert(str(built.error).is_empty())
	for key in ["profiles","profile_label","player_name","cd_key","notice","save_profile","use_profile","delete_profile","new_profile"]: set(key,built.nodes[key])
	profile_label.max_length=32; player_name.max_length=32; cd_key.max_length=41; cd_key.secret=true; cd_key.context_menu_enabled=false
	cd_key.placeholder_text="Enter a key for a new profile"
	profiles.item_selected.connect(service.select_row)
	new_profile.pressed.connect(new_draft)
	save_profile.pressed.connect(save)
	use_profile.pressed.connect(service.use_selected)
	delete_profile.pressed.connect(service.remove_selected)
	service.request.connect(request.emit)
	service.used.connect(used.emit)
	service.changed.connect(_changed)
	reset()

func reset() -> void:
	service.reset()

func open(default_name: String = "", owner_connection: int = 0) -> void:
	service.open(default_name, owner_connection)

func close_panel() -> void:
	service.close_panel()

func receive(message: Dictionary) -> void:
	service.receive(message)

func _changed(change: int, player: Variant) -> void:
	cd_key.clear()
	if change == Profiles.Change.RESET:
		profiles.clear()
		profile_label.clear()
		player_name.clear()
		notice.text = ""
		hide()
		return
	if change == Profiles.Change.OPEN:
		show()
		move_to_front()
	if change == Profiles.Change.VIEW:
		profiles.clear()
		for index in service.rows.size() + 1:
			profiles.add_item(service.caption(index))
	if change in [Profiles.Change.VIEW, Profiles.Change.ROW, Profiles.Change.DRAFT]:
		profiles.select(service.selected)
		profile_label.text = service.label()
		cd_key.placeholder_text = service.key_hint()
	if player != null: player_name.text = str(player)
	notice.text = service.status
	profiles.disabled = not service.editable()
	new_profile.disabled = not service.editable()
	profile_label.editable = service.editable()
	player_name.editable = service.editable()
	cd_key.editable = service.can_save()
	save_profile.disabled = not service.can_save()
	use_profile.disabled = not service.can_use()
	delete_profile.disabled = not service.can_delete()
	if change == Profiles.Change.DRAFT: profile_label.grab_focus()
	if change == Profiles.Change.VIEW: _clamp()

func new_draft() -> void:
	service.new_draft()

func save() -> void:
	if service.can_save(): service.save(profile_label.text, player_name.text, cd_key.text)

func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not visible and is_instance_valid(cd_key): cd_key.clear()
