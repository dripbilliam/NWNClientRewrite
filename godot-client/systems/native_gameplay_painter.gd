extends "res://systems/native_gui_painter.gd"
# Common character sheet, spellbook and merchant artwork. No inventory window or slots.
const Layout=preload("res://systems/native_data/inventory_frame_layout.gd")
const WindowLayers=preload("res://systems/native_window_layers.gd")
var backdrop_opacity:=0.0
var menu_backdrops: Array[ColorRect] = []

func brighten_dividers(target: TextureRect, divider_only: bool = false) -> void:
	# The sheet uses divider-only artwork, including much dimmer grays.
	WindowLayers.brighten_divider_art(target, 0.004 if divider_only else 0.05)

func add_menu_backdrop(parent: Control, bounds: Rect2) -> ColorRect:
	var fill := ColorRect.new()
	fill.name = "MenuBackdrop"
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.position = bounds.position
	fill.size = bounds.size
	fill.color = Color(0.045, 0.035, 0.025, backdrop_opacity)
	fill.visible = backdrop_opacity > 0.0
	parent.add_child(fill)
	parent.move_child(fill, 0)
	menu_backdrops.append(fill)
	return fill

func set_backdrop_opacity(opacity: float) -> void:
	backdrop_opacity = clampf(opacity, 0.0, 1.0)
	var fill_color := Color(0.045, 0.035, 0.025, backdrop_opacity)
	# Docking can move a live window between parents. Only retire freed fills.
	for index in range(menu_backdrops.size() - 1, -1, -1):
		var fill := menu_backdrops[index]
		if not is_instance_valid(fill):
			menu_backdrops.remove_at(index)
			continue
		fill.color = fill_color
		fill.visible = backdrop_opacity > 0.0

func configure_repository(repository,data: Dictionary,parent: Control) -> void:
	relocate(repository,parent,data.rect); repository.cell_size=Layout.CELL; repository.bottom_origin=true; repository.native_art=true; repository.clip_contents=true; repository.queue_redraw()
