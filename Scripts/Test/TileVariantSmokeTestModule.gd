extends "res://Scripts/Test/SmokeTestModule.gd"

## TileVariantSet smoke checks — extracted verbatim from
## TileVariantSmokeTest.gd so the tile cluster group runner
## (TileGroupSmokeTest.gd) can host them in one process.
## TileVariantSmokeTest.gd remains the standalone entry point.
##
## Fixture: a procedural 256x256 source (unique color per 16x16 block
## so every crop window differs) and a bare Room + TileLayer — no
## saves, no world bootstrap.

const ROOM_SCENE := "res://Scenes/World/Room.tscn"
const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const ROOM_ORIGIN := Vector2i(100, 100)
const ROOM_SIZE := Vector2i(10, 10)

var _room: Room
var _tile_layer: TileLayer
var _source: Texture2D
var _variant_set: TileVariantSet
var _empty_set: TileVariantSet
var _variant_def: TileDefinition
var _plain_def: TileDefinition
var _empty_def: TileDefinition
var _frames := 0

func initialize() -> void:
	test_name = &"TileVariantSmokeTest"
	marker = &"TILE_VARIANT_SMOKE"
	var grid := load(GRID_PATH) as IsometricGrid
	_source = _make_source_texture()

	_variant_set = TileVariantSet.new()
	_variant_set.source_texture = _source
	_variant_set.variant_count = 24
	_variant_set.variant_seed = 7

	# No source_texture -> variants() stays empty -> sprite fallback.
	_empty_set = TileVariantSet.new()

	_variant_def = _make_tile_def(&"variant_test", Color(1, 0, 1), _variant_set)
	_plain_def = _make_tile_def(&"plain_test", Color(0, 0, 1), null)
	_empty_def = _make_tile_def(&"empty_test", Color(0, 1, 0), _empty_set)

	_room = (load(ROOM_SCENE) as PackedScene).instantiate() as Room
	_room.grid = grid
	_room.size = ROOM_SIZE
	_room.cell_origin = ROOM_ORIGIN
	_room.default_tile = _plain_def
	tree.root.add_child(_room)

	_tile_layer = TileLayer.new()
	_tile_layer.name = "TileLayer"
	_tile_layer.grid = grid
	_tile_layer.room = _room
	_tile_layer.cell_origin = ROOM_ORIGIN
	_tile_layer.compact_depth = true
	_room.add_child(_tile_layer)

func teardown() -> void:
	if is_instance_valid(_room):
		_room.queue_free()

func process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	_run_checks()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _solid_texture(color: Color) -> Texture2D:
	var image := Image.create(64, 32, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)

## 256x256 source with a unique color per 16x16 block, so any two
## crop windows at different positions differ.
func _make_source_texture() -> Texture2D:
	var image := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for by in range(0, 256, 16):
		for bx in range(0, 256, 16):
			var color := Color(
				float((bx * 7 + by * 3) % 256) / 255.0,
				float((bx * 3 + by * 11) % 256) / 255.0,
				float((bx * 5 + by * 5) % 256) / 255.0, 1.0)
			image.fill_rect(Rect2i(bx, by, 16, 16), color)
	return ImageTexture.create_from_image(image)

func _make_tile_def(id: StringName, color: Color,
		variant_set: TileVariantSet) -> TileDefinition:
	var def := TileDefinition.new()
	def.object_id = id
	def.display_name = String(id)
	def.sprite_texture = _solid_texture(color)
	def.variant_set = variant_set
	return def

func _run_checks() -> void:
	_test_variants_generated()
	_test_deterministic_index()
	_test_distribution()
	_test_sprite_wiring()
	_test_fallback()

func _test_variants_generated() -> void:
	var variants := _variant_set.variants()
	_expect(variants.size() == 24,
		"expected 24 variants, got %d" % variants.size())
	for i in variants.size():
		var texture := variants[i]
		_expect(texture != null and texture.get_size() == Vector2(64, 32),
			"variant %d missing or wrong size" % i)

func _test_deterministic_index() -> void:
	var world_cell := Vector2i(105, 103)
	var first := _variant_set.variant_index(world_cell)
	_expect(first >= 0 and first < _variant_set.variants().size(),
		"variant_index out of range: %d" % first)
	_expect(_variant_set.variant_index(world_cell) == first,
		"same cell gave different index across calls")
	# A second identical set resolves the same cell identically —
	# the hash is stable across instances and sessions.
	var twin := TileVariantSet.new()
	twin.source_texture = _source
	twin.variant_count = 24
	twin.variant_seed = 7
	_expect(twin.variant_index(world_cell) == first,
		"identical set resolved the same cell differently")
	_expect(_variant_set.variant_for_cell(world_cell) \
		== _variant_set.variants()[first],
		"variant_for_cell does not return the indexed crop")

func _test_distribution() -> void:
	var seen := {}
	for x in range(ROOM_SIZE.x):
		for y in range(ROOM_SIZE.y):
			seen[_variant_set.variant_index(
				Vector2i(ROOM_ORIGIN.x + x, ROOM_ORIGIN.y + y))] = true
	_expect(seen.size() >= 3,
		"variants barely distribute: %d unique over %d cells"
		% [seen.size(), ROOM_SIZE.x * ROOM_SIZE.y])

func _test_sprite_wiring() -> void:
	_room.set_cell_tile(Vector2i(2, 2), _variant_def)
	_room.set_cell_tile(Vector2i(3, 2), _variant_def)
	_tile_layer._resync_tiles()
	for local in [Vector2i(2, 2), Vector2i(3, 2)]:
		var sprite: Sprite2D = _tile_layer._tiles.get(local)
		_expect(sprite != null, "TileLayer missing sprite at %s" % str(local))
		if sprite == null:
			continue
		var expected := _variant_set.variant_for_cell(local + ROOM_ORIGIN)
		_expect(sprite.texture == expected,
			"cell %s shows wrong texture (not its hashed variant)" % str(local))
		_expect(sprite.texture != _variant_def.sprite_texture,
			"cell %s fell back to sprite_texture despite variant_set"
			% str(local))
	# Resync is idempotent: same cell keeps the same crop instance.
	_tile_layer._resync_tiles()
	var sprite: Sprite2D = _tile_layer._tiles[Vector2i(2, 2)]
	_expect(sprite.texture == _variant_set.variant_for_cell(
		Vector2i(2, 2) + ROOM_ORIGIN),
		"resync changed the cell's variant")

func _test_fallback() -> void:
	# Variant set with no usable source -> plain sprite_texture.
	_room.set_cell_tile(Vector2i(4, 2), _empty_def)
	_tile_layer._resync_tiles()
	var empty_sprite: Sprite2D = _tile_layer._tiles.get(Vector2i(4, 2))
	_expect(empty_sprite != null and empty_sprite.texture == _empty_def.sprite_texture,
		"sourceless variant set did not fall back to sprite_texture")
	# Untouched cells keep the room default (plain def).
	var plain_sprite: Sprite2D = _tile_layer._tiles.get(Vector2i(5, 2))
	_expect(plain_sprite != null and plain_sprite.texture == _plain_def.sprite_texture,
		"plain cell lost its sprite_texture")
