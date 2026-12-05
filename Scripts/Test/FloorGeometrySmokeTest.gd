extends SceneTree
## Pure footprint geometry smoke test — exercises FloorGeometry in
## isolation (no RoomWorld, no scene fixtures). Guards the math that
## FloorManager and FloorEditor now share.

var _failures: Array[String] = []
var _done := false

func _initialize() -> void:
	_test_rect_from_cells()
	_test_bounds()
	_test_edges_and_overlap()
	_test_connected()
	_test_cell_queries()
	_test_spec_helpers()

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	if _failures.is_empty():
		print("FLOOR_GEOMETRY_SMOKE: OK")
		quit()
	else:
		for failure in _failures:
			push_error("FLOOR_GEOMETRY_SMOKE: " + failure)
		quit(1)
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _test_rect_from_cells() -> void:
	_expect(FloorGeometry.rect_from_cells(Vector2i(0, 0), Vector2i(1, 1)) == Rect2i(0, 0, 2, 2),
		"rect_from_cells should be inclusive")
	_expect(FloorGeometry.rect_from_cells(Vector2i(5, 7), Vector2i(-2, 3)) \
		== FloorGeometry.rect_from_cells(Vector2i(-2, 3), Vector2i(5, 7)),
		"rect_from_cells should be corner-order independent")
	_expect(FloorGeometry.rect_from_cells(Vector2i(4, 4), Vector2i(4, 4)) == Rect2i(4, 4, 1, 1),
		"single-cell rect should have size 1x1")

func _test_bounds() -> void:
	var rects: Array[Rect2i] = [Rect2i(2, 3, 2, 2), Rect2i(5, 4, 1, 1)]
	_expect(FloorGeometry.sections_bounds(rects) == Rect2i(2, 3, 4, 2),
		"sections_bounds should union, got %s" % FloorGeometry.sections_bounds(rects))
	_expect(FloorGeometry.sections_bounds([]) == Rect2i(),
		"empty sections_bounds should be Rect2i()")

func _test_edges_and_overlap() -> void:
	var a := Rect2i(0, 0, 2, 2)
	var side := Rect2i(2, 0, 2, 2)
	var corner := Rect2i(2, 2, 2, 2)
	var far := Rect2i(9, 9, 1, 1)
	_expect(FloorGeometry.cells_share_edge(a, side), "side-touching rects share an edge")
	_expect(not FloorGeometry.cells_share_edge(a, corner), "corner-only contact is not an edge")
	_expect(not FloorGeometry.cells_share_edge(a, far), "distant rects share no edge")
	_expect(FloorGeometry.sections_overlap([a], [Rect2i(1, 1, 2, 2)]), "overlapping rects detected")
	_expect(not FloorGeometry.sections_overlap([a], [side]), "edge-touching rects do not overlap")
	_expect(FloorGeometry.sections_share_edge([a], [side]), "sections_share_edge detects adjacency")
	_expect(not FloorGeometry.sections_share_edge([a], [corner]), "sections_share_edge rejects corners")

func _test_connected() -> void:
	_expect(FloorGeometry.sections_connected([]), "empty union is connected")
	_expect(FloorGeometry.sections_connected([Rect2i(0, 0, 2, 2)]), "single section is connected")
	_expect(FloorGeometry.sections_connected([Rect2i(0, 0, 2, 2), Rect2i(2, 0, 2, 2)]),
		"edge-adjacent sections are connected")
	_expect(FloorGeometry.sections_connected([Rect2i(0, 0, 2, 2), Rect2i(1, 1, 2, 2)]),
		"overlapping sections are connected")
	_expect(not FloorGeometry.sections_connected([Rect2i(0, 0, 2, 2), Rect2i(9, 9, 2, 2)]),
		"disjoint sections are disconnected")
	_expect(not FloorGeometry.sections_connected(
		[Rect2i(0, 0, 2, 2), Rect2i(2, 0, 2, 2), Rect2i(9, 9, 2, 2)]),
		"a detached third section breaks connectivity")

func _test_cell_queries() -> void:
	var sections: Array[Rect2i] = [Rect2i(0, 0, 2, 2)]
	_expect(FloorGeometry.cell_in_sections(Vector2i(1, 1), sections), "inside cell detected")
	_expect(not FloorGeometry.cell_in_sections(Vector2i(2, 1), sections), "outside cell rejected")
	_expect(FloorGeometry.nearest_section_cell(sections, Vector2i(10, 10)) == Vector2i(1, 1),
		"nearest cell should clamp to the section")
	_expect(FloorGeometry.nearest_section_cell(sections, Vector2i(0, 5)) == Vector2i(0, 1),
		"nearest cell should clamp per axis")
	var union: Array[Rect2i] = [Rect2i(0, 0, 2, 2), Rect2i(1, 1, 2, 2)]
	_expect(FloorGeometry.shape_cell_count(union) == 7,
		"shape_cell_count should count overlap once, got %d" % FloorGeometry.shape_cell_count(union))

func _test_spec_helpers() -> void:
	var spec := FloorRoomSpec.new()
	spec.global_origin = Vector2i(3, 4)
	spec.size = Vector2i(5, 2)
	_expect(FloorGeometry.spec_sections(spec) == [Rect2i(3, 4, 5, 2)],
		"rect spec resolves to a single global rect")
	_expect(FloorGeometry.resolved_spec_size(spec) == Vector2i(5, 2),
		"rect spec size should be its declared size")
	var shaped := FloorRoomSpec.new()
	shaped.global_origin = Vector2i(0, 0)
	shaped.shape_sections = [Rect2i(0, 0, 2, 2), Rect2i(2, 0, 3, 2)]
	_expect(FloorGeometry.resolved_spec_size(shaped) == Vector2i(5, 2),
		"shaped spec size should be the section union bounds")
	_expect(FloorGeometry.spec_sections(shaped).size() == 2,
		"shaped spec should keep both sections")
