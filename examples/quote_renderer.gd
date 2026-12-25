@tool
extends BookBlockRenderer
## An example of replacing how a block looks: quotes on a soft panel with a bar.

@export var accent := Color("b5653a")


func _measure(box: BookBlockBox) -> void:
	super(box) # Only change what is different.
	box.inset_left = 40.0
	box.inset_right = 24.0
	box.space_before = 24.0
	box.space_after = 24.0
	box.set_text(1.0, {"italic": true})


func _draw(box: BookBlockBox, canvas: CanvasItem, at: Vector2, first: int, last: int) -> void:
	var area := Rect2(at, Vector2(box.width, box.tops[last] - box.tops[first])).grow_individual(0, 10, 0, 10)
	canvas.draw_rect(area, Color(accent, 0.12))
	canvas.draw_rect(Rect2(area.position, Vector2(6, area.size.y)), accent)
	box.draw_text(canvas, at, first, last)
