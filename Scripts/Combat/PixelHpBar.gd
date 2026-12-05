class_name PixelHpBar
extends Control

## Roster HP bar: chunked pixel-art fill — dark frame, recessed
## track, and discrete lit segments with a light top edge, colored
## green->red by remaining fraction. `fraction` queues a redraw.

## Fixed subdivision count — segments widen/narrow with the bar
## instead of multiplying at higher zoom.
const SEGMENTS := 10
const GAP := 1.0
var fraction := 1.0:
	set(v):
		fraction = clampf(v, 0.0, 1.0)
		queue_redraw()

func _draw() -> void:
	if size.x < 3.0 or size.y < 3.0:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.03, 0.05))
	var inner := Rect2(1.0, 1.0, size.x - 2.0, size.y - 2.0)
	draw_rect(inner, Color(0.10, 0.09, 0.12))
	var fill_col := Color(0.35, 0.9, 0.35).lerp(
		Color(0.9, 0.25, 0.2), 1.0 - fraction)
	var highlight := fill_col.lightened(0.4)
	var seg_w := (inner.size.x - GAP * (SEGMENTS - 1)) / SEGMENTS
	var lit := int(round(fraction * float(SEGMENTS)))
	for i in SEGMENTS:
		if i >= lit:
			break
		var sx := inner.position.x + float(i) * (seg_w + GAP)
		draw_rect(Rect2(sx, inner.position.y, seg_w, inner.size.y),
			fill_col)
		draw_rect(Rect2(sx, inner.position.y, seg_w, 1.0), highlight)
