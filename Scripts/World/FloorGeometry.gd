class_name FloorGeometry
extends RefCounted

## Pure, stateless footprint geometry shared by FloorManager and
## FloorEditor. Everything here operates on plain Rect2i cell lists, so
## it is trivially unit-testable and never touches the scene tree.
##
## Convention: a "section" is an inclusive-cell Rect2i in GLOBAL world
## coordinates (position = first cell, size = cell count).

## Converts two corner cells (any order) into an inclusive-cell rect.
static func rect_from_cells(first: Vector2i, second: Vector2i) -> Rect2i:
	var min_cell := Vector2i(mini(first.x, second.x), mini(first.y, second.y))
	var max_cell := Vector2i(maxi(first.x, second.x), maxi(first.y, second.y))
	return Rect2i(min_cell, max_cell - min_cell + Vector2i.ONE)

## Union bounding box of a list of cell rects, or Rect2i() when empty.
static func sections_bounds(sections: Array[Rect2i]) -> Rect2i:
	if sections.is_empty():
		return Rect2i()
	var result := sections[0]
	for section in sections.slice(1):
		result = result.merge(section)
	return result

## True when two cell rects share an edge segment — touching along a
## side with positive overlap on the perpendicular axis. Corner-only
## contact does not count (no door could be generated there).
static func cells_share_edge(a: Rect2i, b: Rect2i) -> bool:
	var a_end := a.position + a.size
	var b_end := b.position + b.size
	var y_overlap := mini(a_end.y, b_end.y) - maxi(a.position.y, b.position.y)
	var x_overlap := mini(a_end.x, b_end.x) - maxi(a.position.x, b.position.x)
	var side_by_side := (a_end.x == b.position.x or b_end.x == a.position.x) and y_overlap > 0
	var stacked := (a_end.y == b.position.y or b_end.y == a.position.y) and x_overlap > 0
	return side_by_side or stacked

## True when any rect of A intersects any rect of B — exact for cell
## unions since rect intersection means shared cells.
static func sections_overlap(a: Array[Rect2i], b: Array[Rect2i]) -> bool:
	for ra in a:
		for rb in b:
			if ra.intersects(rb):
				return true
	return false

## True when any rect of A shares an edge segment with any rect of B.
static func sections_share_edge(a: Array[Rect2i], b: Array[Rect2i]) -> bool:
	for ra in a:
		for rb in b:
			if cells_share_edge(ra, rb):
				return true
	return false

## True when the rect union is one edge-connected piece: rects linked by
## overlap or shared edge form a single component.
static func sections_connected(sections: Array[Rect2i]) -> bool:
	if sections.size() <= 1:
		return true
	var linked := {}
	for i in range(sections.size()):
		var neighbors: Array[int] = []
		for j in range(sections.size()):
			if i == j:
				continue
			if sections[i].intersects(sections[j]) or cells_share_edge(sections[i], sections[j]):
				neighbors.append(j)
		linked[i] = neighbors
	var seen := {0: true}
	var frontier: Array[int] = [0]
	while not frontier.is_empty():
		var next: Array[int] = []
		for node in frontier:
			for other in linked[node]:
				if not seen.has(other):
					seen[other] = true
					next.append(other)
		frontier = next
	return seen.size() == sections.size()

## True when a global world cell lies inside any of the section rects.
static func cell_in_sections(cell: Vector2i, sections: Array[Rect2i]) -> bool:
	for section in sections:
		if section.has_point(cell):
			return true
	return false

## Cell inside `sections` nearest to `target` (squared distance). Each
## rect is convex, so clamping into it yields that rect's nearest
## point; the closest candidate across sections wins. Used to snap
## derived spawn points into shaped-room footprints.
static func nearest_section_cell(sections: Array[Rect2i], target: Vector2i) -> Vector2i:
	var best := target
	var best_dist := -1
	for section in sections:
		var clamped := target.clamp(section.position, section.end - Vector2i.ONE)
		var delta := clamped - target
		var dist: int = delta.x * delta.x + delta.y * delta.y
		if best_dist < 0 or dist < best_dist:
			best_dist = dist
			best = clamped
	return best

## Total footprint cells of a section list (union, overlaps counted once).
static func shape_cell_count(sections: Array[Rect2i]) -> int:
	var cells := {}
	for section in sections:
		for x in range(section.position.x, section.end.x):
			for y in range(section.position.y, section.end.y):
				cells[Vector2i(x, y)] = true
	return cells.size()

## Global cell rects that make up a spec's footprint: its stored
## shape_sections, or the single global_origin+size rectangle.
static func spec_sections(spec: FloorRoomSpec) -> Array[Rect2i]:
	if spec == null:
		return []
	if not spec.shape_sections.is_empty():
		return spec.shape_sections.duplicate()
	var size := resolved_spec_size(spec)
	if size == Vector2i.ZERO:
		return []
	return [Rect2i(spec.global_origin, size)]

## A spec's footprint size: explained by its sections, else its declared
## size, else the referenced RoomDefinition's size.
static func resolved_spec_size(spec: FloorRoomSpec) -> Vector2i:
	if spec == null:
		return Vector2i.ZERO
	if not spec.shape_sections.is_empty():
		return sections_bounds(spec.shape_sections).size
	if spec.size != Vector2i.ZERO:
		return spec.size
	if spec.room_definition != null:
		return spec.room_definition.size
	return Vector2i.ZERO
