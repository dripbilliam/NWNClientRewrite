extends SceneTree

# Exercise the live writers separately from CX's installed scene assertions.
# Drive slot 0 at the model input. No trap disclosure is inferred from the module.
const Template = preload("res://systems/native_render/model_template.gd")
const Selection = preload("res://systems/native_render/selection_highlight.gd")
const Palette = preload("res://systems/native_data/trap_palette.gd")
const Actor = preload("res://systems/native_render/actor_instance.gd")
const Layer = preload("res://systems/native_render/actor_alpha/actor-alpha-owner.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not FileAccess.file_exists(args[0]) or not FileAccess.file_exists(args[0] + ".target-colours"):
		push_error("Pass the installed spell-players.json and its target colours to the glow writer check")
		quit(1)
		return
	var path := args[0]
	var inputs: Array = JSON.parse_string(FileAccess.get_file_as_string(path))
	var colours: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".target-colours"))
	for player: Dictionary in inputs:
		if not player.has("targetPlaceable"): continue
		var selection := Selection.new()
		root.add_child(selection)
		var prop := Template.Placement.new()
		root.add_child(prop)
		var actor := Actor.new()
		root.add_child(actor)
		var ok := _check(selection, prop, actor, player, colours.colours)
		selection.free()
		prop.free()
		actor.free()
		if ok: print("CX glow writers lazy=observed early=observed overlap=raw hidden=latched multipart=root retired=clean")
		quit(0 if ok else 1)
		return
	quit(1)

func _check(selection, prop, actor, player: Dictionary, colours: Array) -> bool:
	var id := int(player.targetPlaceable.id)
	var trap := Palette.rgb("hostile", null)
	var raw := Vector3(trap.r, trap.g, trap.b)
	var tab := Color(colours[3][0], colours[3][1], colours[3][2])
	var pointer := Color(colours[1][0], colours[1][1], colours[1][2])
	var lock := Vector3(colours[2][0], colours[2][1], colours[2][2])
	if not selection.register_entity(id, player.targetPlaceable, prop, tab, pointer): return false
	if prop.renderer_alpha != null or selection.scene_highlight_inputs().has(id): return false
	selection.forget(id)
	if not prop.set_renderer_vector(0, raw) or selection.scene_highlight_inputs().has(id): return false
	if not selection.register_entity(id, player.targetPlaceable, prop, tab, pointer): return false
	var state = selection.scene_highlight_state(id, prop)
	if state == null or state.vector_active[0] != 1 or state.vector_glow[0] != 0: return false
	if not prop.set_renderer_vector(0, null) or selection.scene_highlight_inputs().has(id): return false
	if not prop.set_renderer_vector(0, raw) or selection.scene_highlight_state(id, prop) != state: return false
	if not selection.set_lock_highlight(id, prop, lock): return false
	selection.mark([id], id, true)
	if Array(state.vector_active) != [1,1,1,0,1] or Array(state.vector_glow) != [0,1,1,0,1]: return false
	if state.vectors[0] != raw or state.vectors[4] != lock: return false
	if state.vectors[1] != Vector3(pointer.r, pointer.g, pointer.b) or state.vectors[2] != Vector3(tab.r, tab.g, tab.b): return false
	if not selection.clear_lock_highlight(): return false
	selection.mark([], -1, false, {id:prop.get_instance_id()})
	if not selection.tab_latched(id) or selection.scene_highlight_state(id, prop) != state: return false
	if not prop.set_renderer_vector(0, null) or selection.scene_highlight_state(id, prop) != null: return false
	selection.forget(id)
	if not selection.scene_highlight_inputs().is_empty(): return false

	var second := Template.Placement.new()
	prop.add_child(second)
	if not selection.register_entity(id, player.targetPlaceable, second): return false
	if second.renderer_alpha != null or not second.set_renderer_vector(0, raw): return false
	if selection.scene_highlight_state(id, second) != second.renderer_alpha.models[0]: return false
	if not second.set_renderer_vector(0, null) or selection.scene_highlight_inputs().has(id): return false
	if not second.set_renderer_vector(0, raw) or not selection.scene_highlight_inputs().has(id): return false
	selection.forget(id)
	if not second.set_renderer_vector(0, null) or not second.set_renderer_vector(0, raw): return false
	if not selection.scene_highlight_inputs().is_empty(): return false

	# Exercise the actor alpha owner's real multi-model write fanout.
	id = int(player.facts.playerOid)
	actor.actor_alpha = Layer.new()
	for part in [0, 1]:
		if not actor.actor_alpha.begin_model(part): return false
		actor.renderer_alpha_primary_models.append(part)
	if not selection.register_entity(id, player.targetObjects[0], actor, tab, pointer): return false
	if not selection.set_effect_highlight(id, actor, raw) or not selection.set_lock_highlight(id, actor, lock): return false
	selection.mark([id], id, true)
	for model in actor.actor_alpha.models.values():
		if Array(model.vector_active) != [0,1,1,1,1] or Array(model.vector_glow) != [0,1,1,1,1]: return false
	if selection.scene_highlight_state(id, actor) != actor.actor_alpha.models[0]: return false
	if selection.scene_highlight_inputs().size() != 1: return false
	actor.actor_alpha.close()
	return selection.scene_highlight_inputs().is_empty() and selection.scene_highlight_state(id, actor) == null
