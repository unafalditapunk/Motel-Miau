extends "res://Scripts/Test/SmokeTestModule.gd"

## CombatGrid smoke checks — extracted verbatim from
## CombatGridSmokeTest.gd so the combat-core group runner
## (CombatCoreGroupSmokeTest.gd) can host them in one process.
## CombatGridSmokeTest.gd remains the standalone entry point.
##
## CombatGrid smoke test: deterministic fixture room built in code —
## never touches real saves or the motel layout. Room local cells are
## offset by cell_origin (100,100) so every check exercises world-cell
## coordinates.
##
## Fixture (local -> world = local + (100,100)):
##   (4,4)  chair                -> non-standable cell
##   (6,4)  2x standard_block    -> surface 2.0, unreachable (2-step)
##   (8,4)  1x standard_block    -> surface 1.0, reachable via 1-step
##   (9,4)  1x standard_block    -> same-level step from (8,4) top
##   (5,2)  2x standard_block    -> LOS wall between (2,2) and (8,2)

const ROOM_SCENE := "res://Scenes/World/Room.tscn"
const BLOCK_SCENE := "res://Scenes/Objects/Block.tscn"
const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const BLOCK_CATALOG_PATH := "res://Resources/BlockCatalog.tres"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"
const TILE_CATALOG_PATH := "res://Resources/TileCatalog.tres"
const ROOM_ORIGIN := Vector2i(100, 100)
const ROOM_SIZE := Vector2i(10, 10)
const ACTOR_HEIGHT := 2.0
const MAX_STEP := 1.0

var _room: Room
var _blocks: BlockLayer
var _cg: CombatGrid
var _frames := 0

func initialize() -> void:
	test_name = &"CombatGridSmokeTest"
	marker = &"COMBAT_GRID_SMOKE"
	var grid := load(GRID_PATH) as IsometricGrid
	_room = (load(ROOM_SCENE) as PackedScene).instantiate() as Room
	_room.grid = grid
	_room.size = ROOM_SIZE
	_room.cell_origin = ROOM_ORIGIN
	var tile_catalog := load(TILE_CATALOG_PATH) as TileCatalog
	if tile_catalog != null:
		_room.default_tile = tile_catalog.get_definition(&"floor_iso")
	tree.root.add_child(_room)

	_blocks = BlockLayer.new()
	_blocks.name = "BlockLayer"
	_blocks.grid = grid
	_blocks.room = _room
	_blocks.room_size = ROOM_SIZE
	_blocks.cell_origin = ROOM_ORIGIN
	_blocks.compact_depth = true
	_blocks.block_scene = load(BLOCK_SCENE) as PackedScene
	_blocks.block_catalog = load(BLOCK_CATALOG_PATH) as BlockCatalog
	_blocks.furniture_catalog = load(FURNITURE_CATALOG_PATH) as FurnitureCatalog
	_room.add_child(_blocks)
	_room.block_layer = _blocks

	# Fixture geometry (local coordinates).
	var chair := _blocks.furniture_catalog.get_definition(&"chair")
	_blocks.place_furniture(chair, Vector2i(4, 4), 0.0, 0)
	var standard := _blocks.get_definition(&"standard_block")
	_blocks.place_block(standard, Vector2i(6, 4), 0.0)
	_blocks.place_block(standard, Vector2i(6, 4), 1.0)
	_blocks.place_block(standard, Vector2i(8, 4), 0.0)
	_blocks.place_block(standard, Vector2i(9, 4), 0.0)
	_blocks.place_block(standard, Vector2i(5, 2), 0.0)
	_blocks.place_block(standard, Vector2i(5, 2), 1.0)

	_cg = CombatGrid.new()
	_cg.setup(_blocks, _room)

func teardown() -> void:
	if is_instance_valid(_room):
		_room.queue_free()

func process(_delta: float) -> bool:
	_frames += 1
	if _frames < 2:
		return false
	_run_checks()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _w(local: Vector2i) -> Vector2i:
	return local + ROOM_ORIGIN

func _run_checks() -> void:
	_test_reachable_cardinal()
	_test_reachable_budget_and_blocked()
	_test_standability_and_elevation()
	_test_distance()
	_test_line_of_sight()
	_test_area_helpers()
	_test_world_coordinates()
	_test_path_reconstruction()

func _test_reachable_cardinal() -> void:
	var start := _w(Vector2i(2, 2))
	var cells := _cg.get_reachable_cells(start, 0.0, 2, ACTOR_HEIGHT, MAX_STEP)
	# Open field: Manhattan ball of radius 2 minus the start = 12 cells.
	_expect(cells.size() == 12, "budget-2 reachable count wrong: %d" % cells.size())
	_expect(not cells.has(start), "start cell must be excluded")
	var ok_costs := true
	for cell in cells:
		var d := absi(cell.x - start.x) + absi(cell.y - start.y)
		if int(cells[cell]) != d:
			ok_costs = false
	if not ok_costs:
		failures.append("reachable costs are not Manhattan distances")
	var one := _cg.get_reachable_cells(start, 0.0, 1, ACTOR_HEIGHT, MAX_STEP)
	_expect(one.size() == 4, "budget-1 reachable count wrong: %d" % one.size())
	_expect(_cg.get_reachable_cells(start, 0.0, 0, ACTOR_HEIGHT, MAX_STEP).is_empty(),
		"budget 0 should return no cells")

func _test_reachable_budget_and_blocked() -> void:
	var start := _w(Vector2i(2, 2))
	var cells := _cg.get_reachable_cells(start, 0.0, 10, ACTOR_HEIGHT, MAX_STEP)
	# Chair cell is not standable.
	_expect(not cells.has(_w(Vector2i(4, 4))), "chair cell must be unreachable")
	# Cells behind the chair are still reachable around it.
	_expect(cells.has(_w(Vector2i(4, 5))), "cell behind chair should be reachable")
	_expect(cells.has(_w(Vector2i(5, 4))), "cell beside chair should be reachable")
	# extra_blocked simulates future combatant occupancy.
	var blocked_target := _w(Vector2i(3, 2))
	var blocked := _cg.get_reachable_cells(start, 0.0, 10, ACTOR_HEIGHT, MAX_STEP,
		[blocked_target])
	_expect(not blocked.has(blocked_target), "extra_blocked cell must be unreachable")
	_expect(blocked.size() == cells.size() - 1, "extra_blocked should remove exactly one cell")

func _test_standability_and_elevation() -> void:
	# Chair: solid but non-walkable top -> cannot stand.
	_expect(not _cg.can_stand(_w(Vector2i(4, 4)), ACTOR_HEIGHT),
		"chair cell should not be standable")
	# 2-stack: standable on top (walkable) but surface 2.0 is a 2-step
	# climb from the floor -> unreachable.
	var tall := _w(Vector2i(6, 4))
	_expect(_cg.can_stand(tall, ACTOR_HEIGHT), "2-stack top should be standable")
	var cells := _cg.get_reachable_cells(_w(Vector2i(2, 2)), 0.0, 10,
		ACTOR_HEIGHT, MAX_STEP)
	_expect(not cells.has(tall), "2-step climb must be unreachable")
	# 1-block: surface 1.0, one step up -> reachable.
	_expect(cells.has(_w(Vector2i(8, 4))), "1-step climb should be reachable")
	# From the top of the 1-block (elevation 1): the adjacent 1-block
	# is a same-level step, the floor is a one-step descent, and the
	# 2-stack stays unreachable because all its neighbors are floor.
	var atop := _cg.get_reachable_cells(_w(Vector2i(8, 4)), 1.0, 10,
		ACTOR_HEIGHT, MAX_STEP)
	_expect(atop.has(_w(Vector2i(9, 4))), "same-level step should be reachable")
	_expect(atop.has(_w(Vector2i(2, 2))), "floor should be reachable descending")
	_expect(not atop.has(tall), "2-stack must stay unreachable from elevation 1")

func _test_distance() -> void:
	_expect(CombatGrid.get_distance(Vector2i(0, 0), Vector2i(3, 4)) == 4, "distance (0,0)-(3,4)")
	_expect(CombatGrid.get_distance(Vector2i(0, 0), Vector2i(3, 3)) == 3, "diagonal distance")
	_expect(CombatGrid.get_distance(Vector2i(-2, 5), Vector2i(1, -1)) == 6, "negative coords")
	_expect(CombatGrid.get_distance(Vector2i(4, 4), Vector2i(4, 4)) == 0, "same cell")

func _test_line_of_sight() -> void:
	var eye_h := ACTOR_HEIGHT
	# Open diagonal across the room.
	_expect(_cg.has_line_of_sight(_w(Vector2i(0, 0)), 0.0, eye_h,
			_w(Vector2i(9, 9)), 0.0, eye_h),
		"open diagonal LOS should be clear")
	# Wall column at (5,2): blocks the (2,2)->(8,2) sightline.
	_expect(not _cg.has_line_of_sight(_w(Vector2i(2, 2)), 0.0, eye_h,
			_w(Vector2i(8, 2)), 0.0, eye_h),
		"2-tall wall should block LOS")
	# Same wall is beyond the target (4,2): must not block.
	_expect(_cg.has_line_of_sight(_w(Vector2i(2, 2)), 0.0, eye_h,
			_w(Vector2i(4, 2)), 0.0, eye_h),
		"geometry behind the target must not block LOS")
	# Chair (height 1) on the (4,3)->(4,5) sightline: too low to block
	# eye level 1.5.
	_expect(_cg.has_line_of_sight(_w(Vector2i(4, 3)), 0.0, eye_h,
			_w(Vector2i(4, 5)), 0.0, eye_h),
		"low furniture should not block LOS")
	# Same-cell LOS is trivially true.
	_expect(_cg.has_line_of_sight(_w(Vector2i(4, 4)), 0.0, eye_h,
			_w(Vector2i(4, 4)), 0.0, eye_h),
		"same-cell LOS should be true")

func _test_area_helpers() -> void:
	var center := _w(Vector2i(5, 5))
	var radius := _cg.get_radius_cells(center, 1)
	_expect(radius.size() == 9, "radius-1 should return 3x3 = 9 cells, got %d" % radius.size())
	var line := _cg.get_line_cells(_w(Vector2i(2, 2)), Vector2i(1, 0), 3)
	_expect(line == [_w(Vector2i(2, 2)), _w(Vector2i(3, 2)),
		_w(Vector2i(4, 2)), _w(Vector2i(5, 2))],
		"cardinal line cells wrong: %s" % str(line))
	_expect(_cg.get_line_cells(center, Vector2i(1, 1), 3).is_empty(),
		"diagonal direction must return empty")
	var cross := _cg.get_cross_cells(center, 1)
	_expect(cross.size() == 5, "cross radius-1 should be 5 cells, got %d" % cross.size())
	_expect(cross.has(center), "cross must include center")

func _test_world_coordinates() -> void:
	# Everything returned must be in world space (offset by origin).
	var cells := _cg.get_reachable_cells(_w(Vector2i(2, 2)), 0.0, 2,
		ACTOR_HEIGHT, MAX_STEP)
	var saw_world := false
	var saw_local := false
	for cell in cells:
		if cell.x >= ROOM_ORIGIN.x and cell.y >= ROOM_ORIGIN.y:
			saw_world = true
		if cell.x < ROOM_ORIGIN.x or cell.y < ROOM_ORIGIN.y:
			saw_local = true
	_expect(saw_world and not saw_local, "reachable cells must be world cells")
	_expect(cells.has(_w(Vector2i(3, 2))), "missing expected world cell (103,102)")
	_expect(not cells.has(Vector2i(3, 2)), "local cell leaked into results")

func _test_path_reconstruction() -> void:
	var start := _w(Vector2i(2, 2))
	var dest := _w(Vector2i(4, 2))
	# Straight shot: path includes both endpoints, all steps cardinal.
	var path := _cg.get_path(start, 0.0, dest, 10, ACTOR_HEIGHT, MAX_STEP)
	_expect(path.size() >= 2, "path should include origin and dest")
	_expect(path[0] == start and path[path.size() - 1] == dest,
		"path endpoints wrong: %s -> %s" % [path[0], path[path.size() - 1]])
	var cardinal := true
	for i in range(1, path.size()):
		var step := path[i] - path[i - 1]
		if absi(step.x) + absi(step.y) != 1:
			cardinal = false
	_expect(cardinal, "path contains a non-cardinal step")
	# Path length equals the BFS cost of the destination.
	var costs := _cg.get_reachable_cells(start, 0.0, 10, ACTOR_HEIGHT, MAX_STEP)
	_expect(path.size() - 1 == int(costs[dest]),
		"path length %d != reachable cost %d" % [path.size() - 1, int(costs[dest])])
	# Deterministic: identical inputs give identical paths.
	_expect(_cg.get_path(start, 0.0, dest, 10, ACTOR_HEIGHT, MAX_STEP) == path,
		"get_path is not deterministic")
	# Unreachable destinations return an empty path.
	_expect(_cg.get_path(start, 0.0, _w(Vector2i(4, 4)), 10, ACTOR_HEIGHT, MAX_STEP).is_empty(),
		"chair cell should have no path")
	_expect(_cg.get_path(start, 0.0, _w(Vector2i(7, 2)), 2, ACTOR_HEIGHT, MAX_STEP).is_empty(),
		"over-budget destination should have no path")
	# extra_blocked reroutes around the blocked cell.
	var detour := _w(Vector2i(3, 2))
	var blocked_path := _cg.get_path(start, 0.0, dest, 10, ACTOR_HEIGHT, MAX_STEP,
		[detour])
	_expect(not blocked_path.is_empty() and blocked_path[blocked_path.size() - 1] == dest,
		"blocked path should still reach dest")
	_expect(not blocked_path.has(detour), "path must avoid extra_blocked cell")
	# Elevation: (8,4) is a 1-high block top — a 1-step climb is legal.
	var climb := _cg.get_path(_w(Vector2i(7, 4)), 0.0, _w(Vector2i(8, 4)),
		4, ACTOR_HEIGHT, MAX_STEP)
	_expect(climb.size() == 2 and climb[1] == _w(Vector2i(8, 4)),
		"1-step climb path wrong: %s" % str(climb))
	# ...but the 2-high stack at (6,4) is not.
	_expect(_cg.get_path(_w(Vector2i(5, 4)), 0.0, _w(Vector2i(6, 4)),
		4, ACTOR_HEIGHT, MAX_STEP).is_empty(),
		"2-step climb should have no path")
