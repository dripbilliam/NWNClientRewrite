extends "res://systems/native_render/selection_highlight.gd"
# User-requested whole-character glow. Existing target channels,
# appearance alpha, hover/Tab precedence and lifecycle stay in the controller.
func make_bounds():return preload("res://systems/native_render/highlighting/whole_character_glow.gd").new()
func uses_part_descriptors() -> bool:return false
