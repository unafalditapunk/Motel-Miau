class_name TileVariantSet
extends Resource

## Procedural tile-variant set: pre-crops variant_count windows of
## VARIANT_SIZE px from random positions inside SAFE_MARGIN of a
## larger isometric source texture (expected 256x256, crops are
## 64x32). Crops are generated once, lazily, on first use — never at
## render time.
##
## TileLayer picks a crop per cell via variant_index(): a deterministic
## integer mix of the WORLD cell coords and variant_seed, so the same cell
## always shows the same variant across sessions and resyncs. Cells
## whose TileDefinition has no variant_set (or whose set has no
## usable source) fall back to the plain sprite_texture.
##
## variant_block_size > 1 picks ONE crop per NxN block of world cells
## instead of per cell: neighboring cells share the crop, so texture
## seams only appear every N cells — softer look, less repetition
## breaking.

const SOURCE_SIZE := Vector2i(256, 256)
const VARIANT_SIZE := Vector2i(64, 32)
const SAFE_MARGIN := 8
## Hard cap so a mistyped variant_count can't allocate unbounded
## ImageTextures.
const MAX_VARIANTS := 256

@export var source_texture: Texture2D
@export var variant_count := 24
@export var variant_seed := 0
## Cells per side sharing one variant (1 = per-cell, the original
## behavior). Larger values stretch each crop over an NxN patch so
## adjacent-cell texture seams mostly disappear.
@export var variant_block_size := 1

var _variants: Array[Texture2D] = []
var _prepared := false

## The cropped variant textures (lazily built, then cached — the
## resource is shared by every cell using it).
func variants() -> Array[Texture2D]:
	if not _prepared:
		_prepare()
	return _variants

## Deterministic variant index for a world cell. Pure integer
## arithmetic (no engine hash(), which is not guaranteed stable
## across sessions) — same inputs always give the same crop.
func variant_index(world_cell: Vector2i) -> int:
	var count := variants().size()
	if count <= 0:
		return -1
	var block := maxi(variant_block_size, 1)
	var bx := floori(world_cell.x / float(block))
	var by := floori(world_cell.y / float(block))
	var h := bx * 0x9E3779B1 + by * 0x85EBCA6B \
		+ variant_seed * 0xC2B2AE35
	return posmod(h, count)

## Convenience: the crop texture for a world cell, or null when the
## set has no usable source — callers fall back to sprite_texture.
func variant_for_cell(world_cell: Vector2i) -> Texture2D:
	var index := variant_index(world_cell)
	if index < 0:
		return null
	return variants()[index]

func _prepare() -> void:
	_prepared = true
	_variants.clear()
	if source_texture == null or variant_count <= 0:
		return
	var image := source_texture.get_image()
	if image == null:
		return
	var size := image.get_size()
	if size.x < VARIANT_SIZE.x + SAFE_MARGIN * 2 \
			or size.y < VARIANT_SIZE.y + SAFE_MARGIN * 2:
		push_warning("TileVariantSet: source %s too small for %s crops "
			% [size, VARIANT_SIZE] + "with %dpx margin." % SAFE_MARGIN)
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = variant_seed
	var count := mini(variant_count, MAX_VARIANTS)
	for i in count:
		var x := rng.randi_range(SAFE_MARGIN,
			size.x - SAFE_MARGIN - VARIANT_SIZE.x)
		var y := rng.randi_range(SAFE_MARGIN,
			size.y - SAFE_MARGIN - VARIANT_SIZE.y)
		var crop := image.get_region(Rect2i(x, y, VARIANT_SIZE.x, VARIANT_SIZE.y))
		_apply_diamond_mask(crop)
		# Match the project's mipmap convention so 0.5x zoom doesn't
		# shimmer on runtime-generated crops.
		crop.generate_mipmaps()
		_variants.append(ImageTexture.create_from_image(crop))

## Fades the crop's corners to the 64x32 cell diamond. Every floor
## tile in this game is a diamond-shaped sprite (transparent corners
## — see grass_iso.png's bottom half), while variant sources are
## opaque patterns; without the mask each crop would render as an
## overlapping square. Multiplying alpha keeps any transparency the
## source already has.
static func _apply_diamond_mask(image: Image) -> void:
	var w := image.get_width()
	var h := image.get_height()
	var cx := w * 0.5
	var cy := h * 0.5
	# BLEED expands the diamond past the exact cell bounds. Two
	# reasons: the naive |nx|+|ny|<=1 test clips the left/right
	# vertex pixels (they land just outside), and the
	# NeighborDeemphasis blur shrinks each sprite's effective
	# coverage ~2px at its alpha edges — deemphasized rooms need
	# the overlap to avoid a visible diamond grid. 3px covers
	# the default neighbor_blur=2.0.
	const BLEED := 3.0
	var rx := w * 0.5 + BLEED
	var ry := h * 0.5 + BLEED
	for y in h:
		for x in w:
			var nx := absf(x + 0.5 - cx) / rx
			var ny := absf(y + 0.5 - cy) / ry
			if nx + ny > 1.0:
				var pixel := image.get_pixel(x, y)
				if pixel.a > 0.0:
					pixel.a = 0.0
					image.set_pixel(x, y, pixel)
