extends "res://Scripts/Test/SmokeTestModule.gd"

## RoomConnection smoke checks — extracted verbatim from
## RoomConnectionSmokeTest.gd so the room-graph group runner
## (RoomGraphGroupSmokeTest.gd) can host them in one process.
## RoomConnectionSmokeTest.gd remains the standalone entry point.
##
## Smoke test for the RoomConnection graph: explicit spatial and
## interactive connections between differently sized rooms, validation,
## player transitions through connections, and connection persistence.
## Keeps its own scratch save_dir.

const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const TILE_CATALOG_PATH := "res://Resources/TileCatalog.tres"
const BLOCK_CATALOG_PATH := "res://Resources/BlockCatalog.tres"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"
const CARPET_CATALOG_PATH := "res://Resources/CarpetCatalog.tres"
const BLOCK_SCENE_PATH := "res://Scenes/Objects/Block.tscn"
const PLAYER_SCENE_PATH := "res://Scenes/Player/Player.tscn"

const LAYOUT := {
	Vector2i(0, 0): {"origin": Vector2i(0, 0), "size": Vector2i(16, 16)},    # A
	Vector2i(1, 0): {"origin": Vector2i(16, 0), "size": Vector2i(32, 16)},   # B
	Vector2i(2, 1): {"origin": Vector2i(48, 4), "size": Vector2i(8, 8)},     # C
	Vector2i(3, 3): {"origin": Vector2i(60, 20), "size": Vector2i(16, 24)},  # D
}

var _room_world: RoomWorld
var _grid: IsometricGrid
var _player: Player
var _frames := 0

func initialize() -> void:
	test_name = &"RoomConnectionSmokeTest"
	marker = &"ROOM_CONNECTION_SMOKE"
	RoomSaveSystem.save_dir = "user://smoke_saves/room_connection"
	_grid = load(GRID_PATH) as IsometricGrid
	_room_world = RoomWorld.new()
	_room_world.name = "RoomWorld"
	_room_world.grid = _grid
	_room_world.room_dimensions = Vector2i(16, 16)
	_room_world.default_tile_id = &"floor_iso"
	_room_world.tile_catalog = load(TILE_CATALOG_PATH) as TileCatalog
	_room_world.block_catalog = load(BLOCK_CATALOG_PATH) as BlockCatalog
	_room_world.furniture_catalog = load(FURNITURE_CATALOG_PATH) as FurnitureCatalog
	_room_world.carpet_catalog = load(CARPET_CATALOG_PATH) as CarpetCatalog
	_room_world.block_scene = load(BLOCK_SCENE_PATH) as PackedScene
	_room_world.player_scene = load(PLAYER_SCENE_PATH) as PackedScene
	_room_world.hide_rooms_outside_neighborhood = false
	_room_world.deemphasize_neighbors = false
	_room_world.emphasis_transition_duration = 0.0
	_room_world.room_slide_duration = 0.0
	tree.root.add_child(_room_world)
	for room_id in LAYOUT:
		var entry: Dictionary = LAYOUT[room_id]
		_room_world.create_room_at(room_id, entry["origin"], entry["size"])

func teardown() -> void:
	if is_instance_valid(_room_world):
		_room_world.queue_free()

func process(_delta: float) -> bool:
	_frames += 1
	if _player == null and _room_world.entity_layer != null:
		_spawn_player()
	if _frames < 6:
		return false
	_run_checks()
	return true

func _spawn_player() -> void:
	var room_a := _room_world.get_room(Vector2i(0, 0))
	if room_a == null or _room_world.player_scene == null:
		return
	_player = _room_world.player_scene.instantiate() as Player
	_player.grid = _room_world.grid
	_player.block_layer = room_a.block_layer
	_player.room = room_a
	_player.room_size = room_a.size
	_player.place_at(Vector2i(6, 6), 0.0)
	_player.move_duration = 0.0
	_room_world.entity_layer.add_child(_player)

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _make_connection(id: StringName, source: Vector2i, dest: Vector2i, source_cells: Array, dest_cells: Array, interactive := false, bidirectional := true, type: RoomConnection.ConnectionType = RoomConnection.ConnectionType.DOOR) -> RoomConnection:
	var connection := RoomConnection.new()
	connection.connection_id = id
	connection.connection_type = type
	connection.source_room_id = source
	connection.destination_room_id = dest
	connection.source_cells.assign(source_cells)
	connection.destination_cells.assign(dest_cells)
	connection.interactive = interactive
	connection.bidirectional = bidirectional
	return connection

func _place_player(room_id: Vector2i, local_cell: Vector2i) -> void:
	var room := _room_world.get_room(room_id)
	_expect(room != null, "place_player: missing room %s" % room_id)
	if room == null or _player == null:
		return
	_player.room = room
	_player.block_layer = room.block_layer
	_player.room_size = room.size
	var surface := 0.0
	if room.block_layer != null:
		surface = room.block_layer.get_surface_elevation(local_cell)
	_player.place_at(local_cell, surface)
	_room_world.set_primary_room(room_id)

func _run_checks() -> void:
	_expect(_room_world != null, "RoomWorld missing")
	_expect(_player != null, "Player missing")
	if _room_world == null or _player == null:
		return
	_test_registration()
	_test_manager_queries()
	_test_spatial_transitions()
	_test_interactive_transition()
	_test_unconnected_boundary()
	_test_connection_save_load()
	_test_exit_direction()
	_test_connection_markers()
	_test_shaped_room_exits()
	_test_concave_pair_coverage()

func _test_registration() -> void:
	var good := _make_connection(&"door_a_b", Vector2i(0, 0), Vector2i(1, 0), [Vector2i(15, 7), Vector2i(15, 8)], [Vector2i(0, 7), Vector2i(0, 8)])
	_expect(_room_world.register_connection(good), "valid spatial connection rejected")
	_expect(_room_world.get_connection(&"door_a_b") == good, "registered connection not retrievable")
	# Different-size rooms: A (16x16) -> D (16x24) one-way override door.
	var override_door := _make_connection(&"door_a_d", Vector2i(0, 0), Vector2i(3, 3), [Vector2i(15, 10)], [Vector2i(4, 2)], false, false)
	_expect(_room_world.register_connection(override_door), "valid cross-size connection rejected")
	# Interactive portal inside room A leading to distant room D.
	var portal := _make_connection(&"portal_a_d", Vector2i(0, 0), Vector2i(3, 3), [Vector2i(8, 8)], [Vector2i(2, 2)], true, false, RoomConnection.ConnectionType.PORTAL)
	_expect(_room_world.register_connection(portal), "valid interactive connection rejected")
	_expect(_room_world.connections.size() == 3, "expected 3 connections, got %d" % _room_world.connections.size())
	# Invalid registrations.
	_expect(not _room_world.register_connection(_make_connection(&"bad_missing", Vector2i(0, 0), Vector2i(9, 9), [Vector2i(0, 0)], [Vector2i(0, 0)])), "connection to missing room accepted")
	_expect(not _room_world.register_connection(_make_connection(&"bad_cell", Vector2i(0, 0), Vector2i(1, 0), [Vector2i(99, 0)], [Vector2i(0, 0)])), "connection with out-of-bounds source cell accepted")
	_expect(not _room_world.register_connection(_make_connection(&"bad_dest_cell", Vector2i(0, 0), Vector2i(1, 0), [Vector2i(0, 0)], [Vector2i(0, 99)])), "connection with out-of-bounds destination cell accepted")
	_expect(not _room_world.register_connection(_make_connection(&"bad_empty", Vector2i(0, 0), Vector2i(1, 0), [], [Vector2i(0, 0)])), "connection with empty cells accepted")
	_expect(not _room_world.register_connection(_make_connection(&"bad_self", Vector2i(0, 0), Vector2i(0, 0), [Vector2i(0, 0)], [Vector2i(0, 0)])), "self-loop connection accepted")
	_expect(not _room_world.register_connection(good.duplicate()), "duplicate connection id accepted")
	var dup := _make_connection(&"door_a_b_dup", Vector2i(0, 0), Vector2i(1, 0), [Vector2i(15, 7), Vector2i(15, 8)], [Vector2i(0, 7), Vector2i(0, 8)])
	_expect(not _room_world.register_connection(dup), "duplicate connection signature accepted")
	_expect(_room_world.connections.size() == 3, "invalid registrations changed connection count")

func _test_manager_queries() -> void:
	var room_a_conns := _room_world.get_room_connections(Vector2i(0, 0))
	_expect(room_a_conns.size() == 3, "room A reports %d connections, expected 3" % room_a_conns.size())
	var exit := _room_world.find_room_exit(_room_world.get_room(Vector2i(0, 0)), Vector2i(15, 7))
	_expect(not exit.is_empty(), "find_room_exit missed covered cell (15,7)")
	if not exit.is_empty():
		_expect(exit["room_id"] == Vector2i(1, 0), "exit destination room %s != (1,0)" % exit["room_id"])
		_expect(exit["cell"] == Vector2i(0, 7), "exit entry cell %s != (0,7)" % exit["cell"])
	# Reverse traversal of the bidirectional door.
	var reverse := _room_world.find_room_exit(_room_world.get_room(Vector2i(1, 0)), Vector2i(0, 8))
	_expect(not reverse.is_empty(), "reverse exit lookup missed B cell (0,8)")
	if not reverse.is_empty():
		_expect(reverse["room_id"] == Vector2i(0, 0), "reverse exit destination %s != (0,0)" % reverse["room_id"])
		_expect(reverse["cell"] == Vector2i(15, 8), "reverse exit entry %s != (15,8)" % reverse["cell"])
	# One-way override door has no reverse.
	var no_reverse := _room_world.find_room_exit(_room_world.get_room(Vector2i(3, 3)), Vector2i(4, 2))
	_expect(no_reverse.is_empty(), "one-way connection allowed reverse traversal")
	# Interactive lookup only fires on the portal cell.
	var entry := _room_world.find_interactive_entry(Vector2i(0, 0), Vector2i(8, 8))
	_expect(not entry.is_empty(), "interactive entry missed portal cell (8,8)")
	if not entry.is_empty():
		_expect(entry["room_id"] == Vector2i(3, 3), "portal destination %s != (3,3)" % entry["room_id"])
		_expect(entry["cell"] == Vector2i(2, 2), "portal entry %s != (2,2)" % entry["cell"])
	_expect(_room_world.find_interactive_entry(Vector2i(0, 0), Vector2i(8, 9)).is_empty(), "interactive entry fired on non-portal cell")
	_expect(_room_world.find_interactive_entry(Vector2i(1, 0), Vector2i(8, 8)).is_empty(), "interactive entry fired in wrong room")
	_expect(_room_world.validate_connections().is_empty(), "validate_connections reported problems: %s" % str(_room_world.validate_connections()))

func _test_spatial_transitions() -> void:
	# Explicit door overrides geometric adjacency: A(15,7) stepping east
	# must land on the connection's B entry (0,7), not the mirrored cell.
	_place_player(Vector2i(0, 0), Vector2i(15, 7))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(1, 0), "door transition failed, room is %s" % (_player.room.room_coordinates if _player.room != null else "<none>"))
	_expect(_player.grid_position == Vector2i(0, 7), "door transition landed on %s, expected (0,7)" % _player.grid_position)
	# One-way override door: A(15,10) -> D(4,2), skipping geometry entirely
	# (D is not adjacent to A; this proves connection-driven placement).
	_place_player(Vector2i(0, 0), Vector2i(15, 10))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(3, 3), "override door failed, room is %s" % (_player.room.room_coordinates if _player.room != null else "<none>"))
	_expect(_player.grid_position == Vector2i(4, 2), "override door landed on %s, expected (4,2)" % _player.grid_position)
	# Bidirectional return through the door: B(0,7) stepping west -> A(15,7).
	_place_player(Vector2i(1, 0), Vector2i(0, 7))
	_player.request_move(Vector2i(-1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(0, 0), "return door failed, room is %s" % (_player.room.room_coordinates if _player.room != null else "<none>"))
	_expect(_player.grid_position == Vector2i(15, 7), "return door landed on %s, expected (15,7)" % _player.grid_position)
	# Uncovered edge cell still uses geometric adjacency (no connection there).
	_place_player(Vector2i(0, 0), Vector2i(15, 9))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(1, 0), "geometric fallback failed, room is %s" % (_player.room.room_coordinates if _player.room != null else "<none>"))
	_expect(_player.grid_position == Vector2i(0, 9), "geometric fallback landed on %s, expected (0,9)" % _player.grid_position)

func _test_interactive_transition() -> void:
	# Stepping next to (not onto) the portal cell must not trigger.
	_place_player(Vector2i(0, 0), Vector2i(8, 7))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(0, 0), "portal triggered without entering its cell")
	_expect(_player.grid_position == Vector2i(9, 7), "expected player on (9,7), got %s" % _player.grid_position)
	# Walk onto portal cell (8,8) in room A -> warps to D local (2,2).
	_place_player(Vector2i(0, 0), Vector2i(7, 8))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(3, 3), "portal transition failed, room is %s" % (_player.room.room_coordinates if _player.room != null else "<none>"))
	_expect(_player.grid_position == Vector2i(2, 2), "portal landed on %s, expected (2,2)" % _player.grid_position)
	_expect(_player.facing_direction == Vector2i(1, 0), "portal did not preserve facing, got %s" % _player.facing_direction)
	# Re-entering the portal triggers again.
	_place_player(Vector2i(0, 0), Vector2i(8, 7))
	_player.request_move(Vector2i(0, 1))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(3, 3), "re-entering portal did not transition")

func _test_unconnected_boundary() -> void:
	# With require_explicit_connections, an edge shared with another room
	# but not covered by a connection must block movement.
	_room_world.require_explicit_connections = true
	_place_player(Vector2i(0, 0), Vector2i(15, 9))
	var info := _player.evaluate_transition(Vector2i(1, 0))
	_expect(info.get("attempted", false), "evaluate_transition did not attempt uncovered edge")
	_expect(not info.get("valid", true), "uncovered edge reported valid under require_explicit_connections")
	_expect(str(info.get("reason", "")) == "no connection", "unexpected reason: %s" % info.get("reason"))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(0, 0), "player escaped through unconnected edge")
	# Covered cells still transition under the strict mode.
	_place_player(Vector2i(0, 0), Vector2i(15, 7))
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(1, 0), "connected edge blocked under require_explicit_connections")
	_expect(_player.grid_position == Vector2i(0, 7), "strict-mode door landed on %s" % _player.grid_position)
	_room_world.require_explicit_connections = false

func _test_connection_save_load() -> void:
	_room_world.save_all_rooms()
	var path := RoomSaveSystem.connections_path()
	_expect(FileAccess.file_exists(path), "connections file missing after save")
	var file := FileAccess.open(path, FileAccess.READ)
	var data: Variant = JSON.parse_string(file.get_as_text()) if file != null else null
	if file != null:
		file.close()
	if data is Dictionary:
		_expect((data.get("connections", []) as Array).size() == 3, "saved connections count != 3")
	# Round-trip through deserialize_all, including a bogus entry.
	var serialized := _room_world.connections.serialize_all()
	serialized.append({"id": "bad_conn", "type": "door", "source_room": [0, 0], "destination_room": [9, 9], "source_cells": [[0, 0]], "destination_cells": [[0, 0]]})
	var loaded := _room_world.connections.deserialize_all(serialized)
	_expect(loaded == 3, "deserialize_all loaded %d connections, expected 3 (bad entry skipped)" % loaded)
	var exit := _room_world.find_room_exit(_room_world.get_room(Vector2i(0, 0)), Vector2i(15, 7))
	_expect(not exit.is_empty() and exit["room_id"] == Vector2i(1, 0), "restored connection lookup failed")
	# Full clear + file load.
	_room_world.connections.clear()
	_expect(_room_world.connections.size() == 0, "clear did not empty graph")
	_expect(RoomSaveSystem.load_connections(_room_world), "load_connections returned false")
	_expect(_room_world.connections.size() == 3, "load_connections restored %d connections, expected 3" % _room_world.connections.size())
	# Unregister removes the connection; the same data can register again.
	_expect(_room_world.unregister_connection(&"portal_a_d"), "unregister_connection failed")
	_expect(_room_world.get_connection(&"portal_a_d") == null, "unregistered connection still present")
	_expect(_room_world.register_connection(_make_connection(&"portal_a_d", Vector2i(0, 0), Vector2i(3, 3), [Vector2i(8, 8)], [Vector2i(2, 2)], true, false, RoomConnection.ConnectionType.PORTAL)), "re-registration after unregister failed")

func _test_exit_direction() -> void:
	var room_a := _room_world.get_room(Vector2i(0, 0))
	# Direction-aware lookup resolves the covered cell to the connection
	# whose destination actually contains the neighboring world cell.
	var east := _room_world.find_room_exit(room_a, Vector2i(15, 7), Vector2i(1, 0))
	_expect(not east.is_empty() and east["room_id"] == Vector2i(1, 0), "directional exit picked wrong room: %s" % str(east.get("room_id")))
	# A lone covering connection always wins, even for non-adjacent
	# destinations (the override door proves this in the transition test).
	var south := _room_world.find_room_exit(room_a, Vector2i(15, 7), Vector2i(0, 1))
	_expect(not south.is_empty() and south["room_id"] == Vector2i(1, 0), "single covering connection was vetoed by direction")
	# Ambiguous coverage resolves deterministically by connection id.
	var amb := _make_connection(&"zz_amb_d", Vector2i(0, 0), Vector2i(3, 3), [Vector2i(15, 7)], [Vector2i(0, 0)], false, true)
	_expect(_room_world.register_connection(amb), "ambiguous test connection rejected")
	var first := _room_world.find_room_exit(room_a, Vector2i(15, 7))
	var second := _room_world.find_room_exit(room_a, Vector2i(15, 7))
	_expect(not first.is_empty(), "ambiguous exit lookup returned nothing")
	if not first.is_empty() and not second.is_empty():
		_expect(first["connection"] == second["connection"], "ambiguous exit is not deterministic")
		_expect(first["room_id"] == Vector2i(1, 0), "ambiguous exit picked %s, expected door_a_b (lowest id)" % first["room_id"])
	# Direction disambiguates the same cell toward the real neighbor.
	var directed := _room_world.find_room_exit(room_a, Vector2i(15, 7), Vector2i(1, 0))
	_expect(not directed.is_empty() and directed["room_id"] == Vector2i(1, 0), "direction failed to disambiguate")
	# Ambiguous coverage with a direction no destination satisfies is
	# refused instead of guessing a wrong room.
	var nowhere := _room_world.find_room_exit(room_a, Vector2i(15, 7), Vector2i(0, 1))
	_expect(nowhere.is_empty(), "ambiguous exit into empty space returned a connection: %s" % str(nowhere.get("room_id")))
	_room_world.unregister_connection(&"zz_amb_d")

func _live_children(node: Node) -> Array:
	var live: Array = []
	for child in node.get_children():
		if not child.is_queued_for_deletion():
			live.append(child)
	return live

func _test_connection_markers() -> void:
	var portal := _room_world.get_connection(&"portal_a_d")
	_expect(portal != null, "portal connection missing for marker test")
	if portal == null:
		return
	var tex := load("res://Assets/Sprites/Carpet/flower_carpet_iso.png") as Texture2D
	_expect(tex != null, "marker texture failed to load")
	if tex == null:
		return
	portal.marker_texture = tex
	_room_world.visuals.refresh_connection_markers()
	var room_a := _room_world.get_room(Vector2i(0, 0))
	var holder := room_a.get_node_or_null(^"ConnectionMarkers") as Node2D
	_expect(holder != null, "ConnectionMarkers node missing in room A")
	if holder != null:
		var sprites := _live_children(holder).filter(func(c): return c is Sprite2D)
		_expect(sprites.size() == 1, "expected 1 marker sprite in room A, got %d" % sprites.size())
		if sprites.size() == 1:
			var sprite := sprites[0] as Sprite2D
			_expect(sprite.texture == tex, "marker sprite texture mismatch")
			_expect(sprite.texture_filter == CanvasItem.TEXTURE_FILTER_PARENT_NODE, "marker not inheriting viewport filter")
	# Unmarked door connections must not produce sprites.
	var room_b := _room_world.get_room(Vector2i(1, 0))
	var holder_b := room_b.get_node_or_null(^"ConnectionMarkers") as Node2D
	if holder_b != null:
		_expect(_live_children(holder_b).is_empty(), "unmarked door produced marker sprites")
	# Marker texture survives connection serialization.
	var serialized := _room_world.connections.serialize_all()
	var portal_entry: Dictionary = {}
	for entry in serialized:
		if str(entry.get("id", "")) == "portal_a_d":
			portal_entry = entry
	_expect(portal_entry.get("marker", "") == "res://Assets/Sprites/Carpet/flower_carpet_iso.png", "marker path not serialized: %s" % str(portal_entry.get("marker")))
	_room_world.connections.clear()
	_room_world.connections.deserialize_all(serialized)
	var restored := _room_world.get_connection(&"portal_a_d")
	_expect(restored != null and restored.marker_texture == tex, "marker texture lost in serialization round-trip")

func _test_shaped_room_exits() -> void:
	# L-shaped room A whose notch is filled/wrapped by room B. The
	# inner corner gives exit cells two outward directions — one into
	# B, one into void — and cell (3,3) borders TWO cells of B. Auto
	# doors are geometric, so the step target must decide both whether
	# the connection fires and which cell the player lands on.
	# Origins stay inside the test layout's bounds so depth sorting
	# stays within the normalized z-index range.
	var room_l := _room_world.create_room_at(Vector2i(10, 10), Vector2i(56, 0), Vector2i(4, 8), [],
		[Rect2i(0, 0, 4, 4), Rect2i(0, 4, 2, 4)])
	var room_b := _room_world.create_room_at(Vector2i(11, 10), Vector2i(58, 3), Vector2i(3, 5), [],
		[Rect2i(0, 1, 2, 4), Rect2i(2, 0, 1, 5)])
	_expect(room_l != null, "L-shaped room creation failed")
	_expect(room_b != null, "notch room creation failed")
	if room_l == null or room_b == null:
		return
	_expect(_room_world._connect_adjacent_pair(room_l, room_b, RoomConnection.ConnectionType.DOOR) == 1,
		"auto-connect did not link the shaped rooms")

	# Corner cell (3,3) borders B on two sides: south enters B at
	# world (103,104) = B local (1,1); east enters at (104,103) = (2,0).
	# Both adjacencies are recorded now, but the stepped cell must
	# still win over the index-paired entry.
	var south := _room_world.find_room_exit(room_l, Vector2i(3, 3), Vector2i(0, 1))
	_expect(not south.is_empty() and south["room_id"] == Vector2i(11, 10),
		"corner south exit missing: %s" % str(south))
	if not south.is_empty():
		_expect(south["cell"] == Vector2i(1, 1), "corner south landed on %s, expected (1,1)" % south["cell"])
	var east := _room_world.find_room_exit(room_l, Vector2i(3, 3), Vector2i(1, 0))
	_expect(not east.is_empty() and east["cell"] == Vector2i(2, 0),
		"corner east landed on %s, expected (2,0)" % str(east.get("cell")))

	# Bottom edge cell (1,7): east enters B at local (0,4), but south
	# steps into empty world — a lone auto connection must not fire.
	var void_step := _room_world.find_room_exit(room_l, Vector2i(1, 7), Vector2i(0, 1))
	_expect(void_step.is_empty(), "void step at shaped corner returned a connection: %s" % str(void_step))
	var into_b := _room_world.find_room_exit(room_l, Vector2i(1, 7), Vector2i(1, 0))
	_expect(not into_b.is_empty() and into_b["cell"] == Vector2i(0, 4),
		"edge east landed on %s, expected (0,4)" % str(into_b.get("cell")))

	# Player-level: the void step bumps instead of being pushed into B;
	# the real step transitions and lands on the stepped cell.
	_place_player(Vector2i(10, 10), Vector2i(1, 7))
	_player.request_move(Vector2i(0, 1))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(10, 10),
		"void step pushed player into another room")
	_expect(_player.grid_position == Vector2i(1, 7), "void step moved player to %s" % _player.grid_position)
	_player.request_move(Vector2i(1, 0))
	_expect(_player.room != null and _player.room.room_coordinates == Vector2i(11, 10),
		"edge step into B failed, room is %s" % (_player.room.room_coordinates if _player.room != null else "<none>"))
	_expect(_player.grid_position == Vector2i(0, 4), "edge step landed on %s, expected (0,4)" % _player.grid_position)

func _test_concave_pair_coverage() -> void:
	# Regression: a cell of the FIRST room can border TWO cells of the
	# second at a concave corner. The old pairing kept only the first
	# adjacency, leaving the second-room cell whose sole neighbor was
	# consumed without any covered exit — an invisible wall. Here the
	# notch room's every cell borders both bars of the U-ish room, so
	# all six boundary crossings must resolve.
	var room_a := _room_world.create_room_at(Vector2i(12, 10), Vector2i(57, 12), Vector2i(1, 3))
	var room_b := _room_world.create_room_at(Vector2i(13, 10), Vector2i(56, 12), Vector2i(3, 3), [],
		[Rect2i(0, 0, 1, 3), Rect2i(2, 0, 1, 3)])
	_expect(room_a != null and room_b != null, "concave coverage rooms failed to create")
	if room_a == null or room_b == null:
		return
	_expect(_room_world._connect_adjacent_pair(room_a, room_b, RoomConnection.ConnectionType.DOOR) == 1,
		"auto-connect did not link the interlocking rooms")
	# B's left-bar cells were the uncovered side under the old logic:
	# each borders only the notch cell that paired with the right bar.
	for y in range(3):
		var exit := _room_world.find_room_exit(room_b, Vector2i(0, y), Vector2i(1, 0))
		_expect(not exit.is_empty() and exit["room_id"] == Vector2i(12, 10),
			"left-bar exit (0,%d) missing: %s" % [y, str(exit)])
		if not exit.is_empty():
			_expect(exit["cell"] == Vector2i(0, y),
				"left-bar exit (0,%d) landed on %s" % [y, str(exit["cell"])])
		var right_exit := _room_world.find_room_exit(room_b, Vector2i(2, y), Vector2i(-1, 0))
		_expect(not right_exit.is_empty(), "right-bar exit (2,%d) missing" % y)
	# And the notch room can still enter both bars.
	for y in range(3):
		var west := _room_world.find_room_exit(room_a, Vector2i(0, y), Vector2i(-1, 0))
		_expect(not west.is_empty() and west["cell"] == Vector2i(0, y),
			"notch west exit (0,%d) landed on %s" % [y, str(west.get("cell"))])
		var east := _room_world.find_room_exit(room_a, Vector2i(0, y), Vector2i(1, 0))
		_expect(not east.is_empty() and east["cell"] == Vector2i(2, y),
			"notch east exit (0,%d) landed on %s" % [y, str(east.get("cell"))])
