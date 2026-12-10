extends Control

var has_target := false:
	set(value):
		if has_target == value: return
		has_target = value
		queue_redraw()

func _draw() -> void:
	var color := Color(1.0, 0.76, 0.32) if has_target else Color(1.0, 1.0, 1.0, 0.92)
	for direction: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		draw_line(direction * 3.0, direction * 8.0, Color(0.02, 0.02, 0.02, 0.92), 3.0)
		draw_line(direction * 3.0, direction * 8.0, color, 1.0)
