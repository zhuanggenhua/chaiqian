@tool
extends Control
## Vector symbols drawn at the native HUD scale, editable in the scene.
@export_enum("Tower", "Reset", "Time", "Frame", "Hide", "Undo", "Play", "Burst", "Dot")
var symbol: int = 0:
	set(value):
		symbol = value
		queue_redraw()

func _line(points: PackedVector2Array) -> void:
	draw_polyline(points, Color.WHITE, 1.6, true)

func _draw() -> void:
	match symbol:
		0:
			# Three offset floors form a single cutaway office mark.
			draw_colored_polygon(PackedVector2Array([Vector2(1, 10), Vector2(14, 3),
				Vector2(14, 35), Vector2(1, 28)]), Color.WHITE)
			_line([Vector2(18, 4), Vector2(32, 11), Vector2(32, 28), Vector2(18, 35), Vector2(18, 4)])
			for y: int in [11, 18, 25]:
				_line([Vector2(18, y), Vector2(32, y + 4 - 0.5 * (y - 11))])
		1:
			draw_arc(Vector2(10, 10), 7, -2.5, 2.8, 28, Color.WHITE, 1.7, true)
			_line([Vector2(4, 1), Vector2(4, 6), Vector2(9, 6)])
		2:
			draw_arc(Vector2(10, 11), 6.8, 0, TAU, 32, Color.WHITE, 1.6, true)
			_line([Vector2(7, 1), Vector2(13, 1)])
			_line([Vector2(10, 11), Vector2(14, 7)])
			draw_circle(Vector2(10, 11), 1.5, Color.WHITE, true, -1, true)
		3:
			_line([Vector2(10, 1), Vector2(18, 5.5), Vector2(18, 14.5), Vector2(10, 19),
				Vector2(2, 14.5), Vector2(2, 5.5), Vector2(10, 1)])
			_line([Vector2(2, 5.5), Vector2(10, 10), Vector2(18, 5.5)])
			_line([Vector2(10, 10), Vector2(10, 19)])
		4:
			_line([Vector2(3, 2), Vector2(18, 18)])
			_line([Vector2(6, 5), Vector2(3, 7), Vector2(1, 10), Vector2(4, 13), Vector2(7, 15),
				Vector2(10, 16), Vector2(14, 15)])
			_line([Vector2(9, 4), Vector2(12, 4), Vector2(16, 6), Vector2(19, 10), Vector2(17, 13)])
			draw_arc(Vector2(10, 10), 3, 0.8, 3.9, 16, Color.WHITE, 1.6, true)
		5:
			_line([Vector2(6, 3), Vector2(2, 7), Vector2(6, 11)])
			_line([Vector2(2, 7), Vector2(13, 7)])
			draw_arc(Vector2(13, 12), 5, -PI * 0.5, PI * 0.5, 16, Color.WHITE, 1.7, true)
			_line([Vector2(13, 17), Vector2(6, 17)])
		6:
			_line([Vector2(5, 2.5), Vector2(17, 10), Vector2(5, 17.5), Vector2(5, 2.5)])
		7:
			draw_colored_polygon(PackedVector2Array([Vector2(11, 0), Vector2(3, 12), Vector2(9, 12),
				Vector2(7, 20), Vector2(17, 7), Vector2(11, 7), Vector2(13, 0)]), Color.WHITE)
		8:
			draw_circle(size * 0.5, size.x * 0.5, Color.WHITE, true, -1.0, true)
