class_name CombatEnemy
extends Node2D

## Prototype enemy body for the first playable combat encounter.
## World-cell anchored like Player: world_cell is in shared world
## coordinates and the visual is an AnimatedSprite2D snapped to the
## cell surface. No combat logic or AI lives here — CombatManager
## owns the Combatant and turn behavior and calls the play_*()
## animation hooks when attacks resolve.
##
## Art convention (same layout as player characters):
##   <root>/animations/Idle/<dir>/frame_*.png      — idle loop (preferred)
##   <root>/rotations/<dir>.png                    — idle fallback, 4 dirs
##   <root>/animations/Walking/<dir>/frame_*.png   — walk cycle
##   <root>/animations/Attacking/<dir>/frame_*.png — attack
##   <root>/animations/Attacked/<dir>/frame_*.png  — hit reaction
##   <root>/animations/Death/<dir>/frame_*.png     — death (non-loop)
## Only west dirs (south-west/north-west) need art on disk; east dirs
## fall back to horizontally mirrored west frames, same as Player.
## Missing folders/animations degrade gracefully to idle.

const ENEMY_ROOT := "res://Assets/Enemies/baby blue slime"
## Last-resort art while real enemy packs are being authored.
const FALLBACK_ROOT := "res://Assets/Characters/vobine/grey-bull"
## Warm tint marks the fallback bull as hostile; real enemy art is
## shown untinted.
const FALLBACK_TINT := Color(1.0, 0.6, 0.6)
## Per-cell slide time for animate_to_path — matches the player's
## combat_move_duration so both actors move at the same tactical pace.
const STEP_SECONDS := 0.12
## Animation playback rates (frames per second). Walk cycles are
## authored longer than a single step, so ~16fps reads as a hop
## cycle spanning several cells.
const WALK_FPS := 16.0
const ACTION_FPS := 12.0
## Hit reactions play faster than attack swings — a flinch should
## snap, not swing. Mirrors Player.ATTACKED_FPS.
const ATTACKED_FPS := 16.0
const DEATH_FPS := 10.0
## Idle loop fps — slow bounce; the slime pack ships 8 frames.
const IDLE_FPS := 8.0
## Feet anchor: px BELOW the cell diamond's center (bottom vertex is
## tile_height*0.5 = 16). Mirrors Player.FEET_ANCHOR_DROP.
const FEET_ANCHOR_DROP := 4.0
## Horizontal nudge (px, positive = right) on top of the auto-measured
## foot-center correction. Mirrors Player.FEET_ANCHOR_SHIFT_X.
const FEET_ANCHOR_SHIFT_X := 0.0
## Whole-sprite hop while a path-slide tween runs — same idea as
## Player.WALK_BOB_PX, kept subtler for the smaller mobs.
const WALK_BOB_PX := 1.3

## Grid direction → art dir name, identical mapping to Player:
## (0,1) = screen down-left = south-west, (1,0) = down-right =
## south-east, (-1,0) = up-left = north-west, (0,-1) = up-right =
## north-east.
const DIR_NAMES := {
	Vector2i(0, 1): "south-west",
	Vector2i(1, 0): "south-east",
	Vector2i(-1, 0): "north-west",
	Vector2i(0, -1): "north-east",
}
## East art falls back to mirrored west frames when the folder is
## absent — the slime pack only ships west dirs.
const MIRRORED_DIRS := {
	"south-east": "south-west",
	"north-east": "north-west",
}
## Animation prefix → folder under <root>/animations/.
const ACTION_FOLDERS := {
	"attack": "Attacking",
	"attacked": "Attacked",
}

enum VisualMode { IDLE, WALK, ACTION, DEATH }

## Spawn hitch fix: building SpriteFrames decodes every clip PNG and
## _computing_offsets pixel-scans them all — far too heavy to repeat
## per spawn (spawn waves would stutter every 20s). The built art is
## cached per resolved art root; the first enemy of each pack pays
## the cost once, later spawns reuse the shared SpriteFrames.
static var _art_cache := {}
## Per-texture pixel metrics (bottom margin / feet center) — the
## scans call get_image() which decompresses; cache by instance id.
static var _metric_cache := {}

var world_cell := Vector2i.ZERO
var elevation := 0.0
var height_units := 2.0
## Visual height in blocks for UI portraits (EnemyCatalog
## blocks_tall; 1 = mob, 2 = avatar-sized). Cosmetic only — pathing
## keeps using height_units.
var blocks_tall := 1
## CombatSession combatant id assigned at encounter start
## (&"enemy" for the first foe, &"enemy_2"... for the rest). Empty
## outside combat — lets CombatManager map session ids back to nodes.
var combatant_id: StringName = &""
## EnemyCatalog id (&"slime", &"crawler", ...) chosen at spawn.
## &"" keeps the legacy default art (ENEMY_ROOT) — test fixtures that
## never set it behave exactly like before.
var enemy_id := &""
## Combatant HP seeded from EnemyCatalog at spawn; CombatManager
## reads it when building the encounter's Combatant.
var max_hp := 8
var grid: IsometricGrid
var block_layer: BlockLayer
var room: Room
var display_name := "Slime"
## True while the death animation is playing; CombatManager lets the
## node live until the clip finishes (it frees itself on completion)
## instead of queue_freeing it during teardown.
var death_pending := false

var facing := Vector2i(0, 1)
## Stable per-spawn identity assigned by CombatManager (preserved in
## the enemy roster across floor switches). 0 = never rostered.
var instance_id := 0
## Room grid coordinates cached at spawn — Room instance ids change
## on every floor materialization, so the roster keys rooms by this.
var room_coordinates := Vector2i.ZERO

var _visual: AnimatedSprite2D
var _root := ""
## Rotation sprites per dir name — the canonical body-size reference
## for _update_visual_metrics/_apply_visual_offset. Authored Idle
## clips use taller canvases; measuring them would float the sprite.
var _rotation_textures: Dictionary = {}
var _move_tween: Tween
var _visual_rest_y := 0.0
var _bob_time := 0.0
var _bob_active := false
var _mode := VisualMode.IDLE
## Action clip queued while a path slide is still running; played by
## _on_path_done when the tween drains.
var _pending_action := &""
## Per-animation y offsets aligning each clip's feet to the idle
## ground line (walk frames reserve canvas space differently).
var _anim_y_offsets: Dictionary = {}
## The room deemphasis ShaderMaterial currently applied to the
## visual (null = none). Mirrors room.deemphasis_material so the
## enemy dims with its room like room contents do.
var room_deemphasis_material: Material = null

func _ready() -> void:
	_root = _resolve_root()
	_ensure_art_cached()
	_rotation_textures = _art_cache[_root]["rotations"]
	_anim_y_offsets = _art_cache[_root]["y_offsets"]
	_visual = AnimatedSprite2D.new()
	_visual.name = "Visual"
	_visual.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE
	_visual.sprite_frames = _art_cache[_root]["frames"]
	if _root == FALLBACK_ROOT:
		_visual.modulate = FALLBACK_TINT
	_visual.animation_finished.connect(_on_animation_finished)
	add_child(_visual)
	_update_visual_metrics()
	_play_idle()
	_update_visual()

## Builds this instance's SpriteFrames into the static cache when
## the resolved root isn't cached yet. _build_frames fills
## _rotation_textures/_anim_y_offsets as side effects; the cache
## stores duplicates so later enemies can't mutate it. SpriteFrames
## and its textures are shareable across AnimatedSprite2D instances.
func _ensure_art_cached() -> void:
	if _art_cache.get(_root) is Dictionary:
		return
	var frames := _build_frames()
	_art_cache[_root] = {
		"frames": frames,
		"rotations": _rotation_textures.duplicate(),
		"y_offsets": _anim_y_offsets.duplicate(),
	}

## Pre-builds the art cache for every catalog pack (plus the legacy
## &"" default root) so the first spawn of each enemy type doesn't
## decode ~80 PNGs and pixel-scan offsets mid-gameplay. Called once
## during world boot; safe to repeat — cached roots return
## immediately. Each probe is a throwaway node that never enters
## the tree; the shared SpriteFrames live on in _art_cache.
static func warm_art_cache() -> void:
	for catalog_id in EnemyCatalog.ids():
		_warm_enemy(catalog_id)
	_warm_enemy(&"")

static func _warm_enemy(catalog_id: StringName) -> void:
	var probe := CombatEnemy.new()
	probe.enemy_id = catalog_id
	probe._root = probe._resolve_root()
	probe._ensure_art_cached()
	probe.free()

func _resolve_root() -> String:
	# exists() guard: load() logs an engine error per missing file.
	# Catalog enemies use their own pack root; &"" (and any id whose
	# pack lacks rotations/south-west.png) falls through to the same
	# ENEMY_ROOT/FALLBACK_ROOT chain as before.
	var preferred := ENEMY_ROOT
	if enemy_id != &"":
		var catalog_root: String = EnemyCatalog.root(enemy_id)
		if not catalog_root.is_empty():
			preferred = catalog_root
	if ResourceLoader.exists("%s/rotations/south-west.png" % preferred):
		return preferred
	if ResourceLoader.exists("%s/rotations/south-west.png" % ENEMY_ROOT):
		return ENEMY_ROOT
	if ResourceLoader.exists("%s/rotations/south-west.png" % FALLBACK_ROOT):
		push_warning("CombatEnemy: '%s' missing — using fallback art." % preferred)
		return FALLBACK_ROOT
	push_warning("CombatEnemy: no enemy art found; sprite will be blank.")
	return ""

# ------------------------------------------------------------------
# SpriteFrames construction
# ------------------------------------------------------------------

func _build_frames() -> SpriteFrames:
	var frames := SpriteFrames.new()
	_rotation_textures.clear()
	if _root.is_empty():
		return frames
	for direction in DIR_NAMES:
		var dir_name: String = DIR_NAMES[direction]
		# Animated idle wins; the static rotations/<dir>.png remains
		# the fallback for packs that haven't authored one yet. The
		# rotation texture is kept either way — it anchors sprite
		# metrics even when the idle clip is taller.
		var idle_tex := _load_texture("%s/rotations/%s.png" % [_root, dir_name])
		if idle_tex != null:
			_rotation_textures[dir_name] = idle_tex
		var idle_frames := _clip_frames("%s/animations/Idle/%s" % [_root, dir_name])
		if idle_frames.is_empty():
			idle_frames = _mirrored_clip_frames("idle", dir_name)
		if not idle_frames.is_empty():
			_add_clip(frames, "idle_%s" % dir_name, idle_frames, true, IDLE_FPS)
			continue
		if idle_tex != null:
			_add_clip(frames, "idle_%s" % dir_name, [idle_tex], true, 1.0)
	for prefix in ACTION_FOLDERS:
		for direction in DIR_NAMES:
			var dir_name: String = DIR_NAMES[direction]
			var textures := _clip_frames("%s/animations/%s/%s" % [_root, ACTION_FOLDERS[prefix], dir_name])
			if textures.is_empty():
				textures = _mirrored_clip_frames(prefix, dir_name)
			if not textures.is_empty():
				# One-shot clips: animation_finished drives the return
				# to idle (and death's deferred start after a hit).
				_add_clip(frames, "%s_%s" % [prefix, dir_name], textures, false,
					ATTACKED_FPS if prefix == "attacked" else ACTION_FPS)
	for direction in DIR_NAMES:
		var dir_name: String = DIR_NAMES[direction]
		var textures := _clip_frames("%s/animations/Walking/%s" % [_root, dir_name])
		if textures.is_empty():
			textures = _mirrored_clip_frames("walk", dir_name)
		if not textures.is_empty():
			_add_clip(frames, "walk_%s" % dir_name, textures, true, WALK_FPS)
	# Death ships a single facing in the slime pack; use it for all.
	var death := _clip_frames("%s/animations/Death/south-west" % _root)
	if death.is_empty():
		death = _clip_frames("%s/animations/Death/north-west" % _root)
	if not death.is_empty():
		_add_clip(frames, "death", death, false, DEATH_FPS)
	_computing_offsets(frames)
	return frames

## "<prefix>_<dir>" clips align their feet against the matching
## "idle_<dir>"; "death" (no dir suffix) uses south-west.
func _idle_for_clip(frames: SpriteFrames, anim_name: String) -> StringName:
	var dir_name := "south-west"
	for known in DIR_NAMES.values():
		if anim_name.ends_with("_%s" % known):
			dir_name = known
			break
	var idle := StringName("idle_%s" % dir_name)
	if frames.has_animation(idle):
		return idle
	return &""

func _add_clip(frames: SpriteFrames, anim: String, textures: Array,
		loop: bool, fps: float) -> void:
	if not frames.has_animation(anim):
		frames.add_animation(anim)
	for texture in textures:
		frames.add_frame(anim, texture)
	frames.set_animation_loop(anim, loop)
	frames.set_animation_speed(anim, fps)

func _clip_frames(dir_path: String) -> Array:
	var all: Array = []
	for i in 32:
		var path := "%s/frame_%03d.png" % [dir_path, i]
		if not ResourceLoader.exists(path):
			break
		var texture := load(path) as Texture2D
		if texture == null:
			break
		all.append(texture)
	return all

## East clips fall back to flipped west frames — same convention as
## Player._walk_frames_for.
func _mirrored_clip_frames(prefix: String, dir_name: String) -> Array:
	var mirror := String(MIRRORED_DIRS.get(dir_name, ""))
	if mirror.is_empty():
		return []
	var folder := ""
	match prefix:
		"idle":
			folder = "Idle"
		"walk":
			folder = "Walking"
		"attack":
			folder = "Attacking"
		"attacked":
			folder = "Attacked"
		_:
			return []
	var source := _clip_frames("%s/animations/%s/%s" % [_root, folder, mirror])
	var flipped: Array = []
	for texture in source:
		flipped.append(_flip_texture_horizontal(texture))
	return flipped

func _flip_texture_horizontal(texture: Texture2D) -> Texture2D:
	var image := texture.get_image()
	if image == null:
		return texture
	image.flip_x()
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _load_texture(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Texture2D

# ------------------------------------------------------------------
# Animation playback
# ------------------------------------------------------------------

func _idle_anim_for(direction: Vector2i) -> StringName:
	var dir_name: String = DIR_NAMES.get(direction, "south-west")
	var anim := StringName("idle_%s" % dir_name)
	if _visual != null and _visual.sprite_frames != null \
			and _visual.sprite_frames.has_animation(anim):
		return anim
	# Facing dir has no idle art — fall back to any idle clip.
	if _visual == null or _visual.sprite_frames == null:
		return &""
	for anim_name in _visual.sprite_frames.get_animation_names():
		if String(anim_name).begins_with("idle_"):
			return anim_name
	return &""

func _play(anim: StringName) -> void:
	if anim == &"" or _visual == null or _visual.sprite_frames == null:
		return
	if not _visual.sprite_frames.has_animation(anim):
		return
	_mode = _mode_for(anim)
	if _visual.animation != anim or not _visual.is_playing():
		_visual.animation = anim
		_visual.play(anim)
	_apply_visual_offset()

func _mode_for(anim: StringName) -> VisualMode:
	var clip := String(anim)
	if clip == "death":
		return VisualMode.DEATH
	if clip.begins_with("walk_"):
		return VisualMode.WALK
	if clip.begins_with("attack_") or clip.begins_with("attacked_"):
		return VisualMode.ACTION
	return VisualMode.IDLE

func _play_idle() -> void:
	_play(_idle_anim_for(facing))

## Plays an action clip now, or queues it behind the in-flight path
## slide. Empty/missing clips are ignored so art-less packs degrade
## to plain movement.
func _play_or_queue(anim: StringName) -> void:
	if anim == &"":
		return
	if _tween_running():
		_pending_action = anim
		return
	_pending_action = &""
	_play(anim)

func _action_anim(prefix: String) -> StringName:
	var dir_name: String = DIR_NAMES.get(facing, "south-west")
	return StringName("%s_%s" % [prefix, dir_name])

## South-west idle sprite for UI portraits (combat turn-order
## roster) — the rotations/<dir>.png art (stable body size), not
## whatever clip is playing. Null when no SW art exists.
func portrait_texture() -> Texture2D:
	return _idle_reference_texture(Vector2i(0, 1))

## Enemy attack clip, faced toward the player (CombatManager sets
## facing first via face_toward_world).
func play_attack() -> void:
	_play_or_queue(_action_anim("attack"))

## Hit reaction when the player lands an attack.
func play_attacked() -> void:
	_play_or_queue(_action_anim("attacked"))

## Death clip: snaps to the committed cell, kills any slide, and
## frees the node when the clip finishes. Teardown skips queue_free
## while death_pending so the animation is actually visible.
func play_death() -> void:
	_kill_tween()
	_pending_action = &""
	_update_visual()
	if _visual == null or _visual.sprite_frames == null \
			or not _visual.sprite_frames.has_animation(&"death"):
		queue_free()
		return
	death_pending = true
	# Let a playing hit reaction read first, then collapse.
	if _mode == VisualMode.ACTION and _visual.is_playing():
		_visual.animation_finished.connect(_play_death_clip, CONNECT_ONE_SHOT)
	else:
		_play_death_clip()

func _play_death_clip() -> void:
	if _visual == null or not is_inside_tree():
		return
	_mode = VisualMode.DEATH
	_visual.animation = &"death"
	_visual.play(&"death")
	_apply_visual_offset()

func face_toward_world(target_cell: Vector2i) -> void:
	_set_facing(_dominant_dir(target_cell - world_cell))

func _set_facing(direction: Vector2i) -> void:
	if not DIR_NAMES.has(direction):
		return
	facing = direction
	if _mode == VisualMode.IDLE:
		_play_idle()

func _dominant_dir(delta: Vector2i) -> Vector2i:
	if delta == Vector2i.ZERO:
		return facing
	if absi(delta.x) >= absi(delta.y):
		return Vector2i(1 if delta.x > 0 else -1, 0)
	return Vector2i(0, 1 if delta.y > 0 else -1)

## AnimatedSprite2D.animation_finished emits no arguments — the
## finished clip is still readable via _visual.animation.
func _on_animation_finished() -> void:
	var anim := _visual.animation
	if anim == &"death":
		queue_free()
	elif _mode == VisualMode.ACTION and not death_pending:
		_play_idle()

func _tween_running() -> bool:
	return _move_tween != null and _move_tween.is_valid() \
		and _move_tween.is_running()

## True while a path slide tween is running — used by the manager's
## wander driver to avoid stacking hops, and readable by tests.
func is_moving() -> bool:
	return _tween_running()

# ------------------------------------------------------------------
# Movement presentation
# ------------------------------------------------------------------

## Snaps the enemy to a world cell + surface elevation. Called by
## CombatManager when the session reports combatant_moved, and as the
## fallback when no animation path is available.
func place_at_world(new_cell: Vector2i, new_elevation: float) -> void:
	_kill_tween()
	_pending_action = &""
	world_cell = new_cell
	elevation = new_elevation
	_play_idle()
	_update_visual()

## Slides the sprite along an ordered world-cell path (INCLUDING both
## endpoints, CombatGrid.get_path convention). Each step sets facing
## and the matching walk clip before the slide; logical world_cell
## and elevation commit to the destination immediately — the tween is
## presentation-only, so turn logic never waits on it. step_seconds
## defaults to the combat pace; ambient wander passes a slower value.
func animate_to_path(cells: Array, step_seconds := STEP_SECONDS) -> void:
	_kill_tween()
	_pending_action = &""
	if cells.is_empty():
		return
	var final: Vector2i = cells[cells.size() - 1]
	world_cell = final
	elevation = _elevation_for(final)
	if cells.size() < 2 or grid == null:
		_play_idle()
		_update_visual()
		return
	_move_tween = create_tween()
	_move_tween.set_parallel(false)
	for i in range(1, cells.size()):
		var cell: Vector2i = cells[i]
		var step_dir := _dominant_dir(cell - cells[i - 1])
		_move_tween.tween_callback(_begin_step.bind(step_dir))
		var target := grid.grid_to_screen_position(Vector2(cell), _elevation_for(cell))
		_move_tween.tween_property(self, "position", target, step_seconds)
	_move_tween.tween_callback(_on_path_done)

func _begin_step(direction: Vector2i) -> void:
	_set_facing(direction)
	var dir_name: String = DIR_NAMES.get(direction, "south-west")
	var walk := StringName("walk_%s" % dir_name)
	if _visual != null and _visual.sprite_frames != null \
			and _visual.sprite_frames.has_animation(walk):
		_play(walk)
	else:
		_play_idle()

func _on_path_done() -> void:
	_move_tween = null
	_update_depth()
	if _pending_action != &"":
		var queued := _pending_action
		_pending_action = &""
		_play(queued)
	else:
		_play_idle()

func _kill_tween() -> void:
	if _tween_running():
		_move_tween.kill()
	_move_tween = null

func _elevation_for(cell: Vector2i) -> float:
	if block_layer != null:
		return block_layer.get_surface_elevation(cell - block_layer.cell_origin)
	return 0.0

func _exit_tree() -> void:
	_kill_tween()

## While a path tween runs, re-sample depth every frame from the
## sprite's feet — same convention as Player._depth_for_screen_position.
## Without this the enemy keeps the START cell's z_index for the whole
## slide and slides behind carpet/tiles of the cells it enters.
func _process(delta: float) -> void:
	if _tween_running():
		_update_depth()
		# Whole-sprite hop while the path slide runs; the walk clip's
		# own frames keep playing underneath.
		_bob_time += delta
		_bob_active = true
		if _visual != null:
			_visual.position.y = _visual_rest_y \
				- WALK_BOB_PX * absf(sin(_bob_time * 9.0))
	elif _bob_active:
		_bob_active = false
		if _visual != null:
			_visual.position.y = _visual_rest_y

## Applies (or clears) the owning room's neighbor-deemphasis material.
## CombatManager passes the SAME ShaderMaterial instance the room
## uses, so emphasis tweens animate the enemy in lockstep for free.
func set_room_deemphasis(mat: Material) -> void:
	# The manager calls this every frame per enemy — skip the
	# CanvasItem material assignment when nothing changed (the
	# room's shared ShaderMaterial instance is stable between
	# emphasis tweens).
	if room_deemphasis_material == mat:
		return
	room_deemphasis_material = mat
	if _visual != null:
		_visual.material = mat

func _update_visual() -> void:
	if grid == null or not is_inside_tree():
		return
	position = grid.grid_to_screen_position(Vector2(world_cell), elevation)
	_update_depth()

func _update_depth() -> void:
	if grid == null or block_layer == null or not is_inside_tree():
		return
	# Same formula as Player._depth_for_screen_position: feet sample
	# (bottom vertex of the cell diamond minus a hair) lifted by the
	# elevation offset, then depth_for_cell on the world cell found.
	var feet := position + Vector2(0.0, grid.tile_height * 0.5 - 2.0)
	var anchored := feet + Vector2(0.0, elevation * grid.height_pixels_per_unit)
	var local := grid.screen_to_grid(anchored) - block_layer.cell_origin
	z_index = clampi(block_layer.depth_for_cell(local, elevation) + 1, -4096, 4096)

# ------------------------------------------------------------------
# Foot-line alignment (same pixel measurement as Player)
# ------------------------------------------------------------------

## Per-animation y offset so every clip's feet land on the same
## ground line as the idle sprites. Measured once at startup from
## the lowest opaque pixel of each clip vs the facing idle.
func _computing_offsets(frames: SpriteFrames) -> void:
	_anim_y_offsets.clear()
	for anim_name in frames.get_animation_names():
		var clip := String(anim_name)
		if clip.begins_with("idle_"):
			continue
		var idle_name := _idle_for_clip(frames, clip)
		if idle_name == &"":
			continue
		var idle_tex := frames.get_frame_texture(idle_name, 0)
		if idle_tex == null:
			continue
		var idle_margin := _sprite_bottom_margin(idle_tex)
		var clip_margin := INF
		var clip_height := 0.0
		for i in frames.get_frame_count(anim_name):
			var tex := frames.get_frame_texture(anim_name, i)
			if tex == null:
				continue
			clip_margin = minf(clip_margin, _sprite_bottom_margin(tex))
			clip_height = maxf(clip_height, float(tex.get_height()))
		if clip_margin == INF or idle_margin == 0.0:
			continue
		_anim_y_offsets[anim_name] = (idle_tex.get_height() - clip_height) * 0.5 \
			+ (clip_margin - idle_margin)

func _sprite_bottom_margin(texture: Texture2D) -> float:
	if texture == null:
		return 0.0
	var key := texture.get_instance_id()
	var entry: Variant = _metric_cache.get(key)
	if entry is Dictionary and (entry as Dictionary).has("bottom"):
		return float((entry as Dictionary)["bottom"])
	var margin := _scan_bottom_margin(texture)
	if not (entry is Dictionary):
		entry = {}
	(entry as Dictionary)["bottom"] = margin
	_metric_cache[key] = entry
	return margin

func _scan_bottom_margin(texture: Texture2D) -> float:
	var image := texture.get_image()
	if image == null:
		return 0.0
	var height := image.get_height()
	var width := image.get_width()
	for y in range(height - 1, -1, -1):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.05:
				return float(height - y)
	return 0.0

## Horizontal correction so the foot line's pixel center lands on the
## sprite's horizontal center — same lowest-opaque-row scan as
## _sprite_bottom_margin (mirrors Player._sprite_feet_center_offset).
func _sprite_feet_center_offset(texture: Texture2D) -> float:
	if texture == null:
		return 0.0
	var key := texture.get_instance_id()
	var entry: Variant = _metric_cache.get(key)
	if entry is Dictionary and (entry as Dictionary).has("center"):
		return float((entry as Dictionary)["center"])
	var offset := _scan_feet_center_offset(texture)
	if not (entry is Dictionary):
		entry = {}
	(entry as Dictionary)["center"] = offset
	_metric_cache[key] = entry
	return offset

func _scan_feet_center_offset(texture: Texture2D) -> float:
	var image := texture.get_image()
	if image == null:
		return 0.0
	var height := image.get_height()
	var width := image.get_width()
	var foot_y := -1
	for y in range(height - 1, -1, -1):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.05:
				foot_y = y
				break
		if foot_y >= 0:
			break
	if foot_y < 0:
		return 0.0
	# Union the lowest 4 content rows — a lone bottom row can be an
	# asymmetric blob tip (the slime's), not the contact patch.
	var fx0 := width
	var fx1 := -1
	for y in range(maxi(0, foot_y - 3), foot_y + 1):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.05:
				if x < fx0:
					fx0 = x
				if x > fx1:
					fx1 = x
	return width * 0.5 - (fx0 + fx1 + 1) * 0.5

## X offset centering the idle art's foot line on the node, plus the
## manual FEET_ANCHOR_SHIFT_X nudge.
func _idle_feet_center_x() -> float:
	var tex := _idle_reference_texture(facing)
	var measured := _sprite_feet_center_offset(tex) if tex != null else 0.0
	return measured + FEET_ANCHOR_SHIFT_X

## Canonical idle reference texture: the rotations/<dir>.png sprite
## when present (stable body size), else frame 0 of the idle anim.
## Animated Idle clips use taller canvases — measuring them would
## float the sprite off the cell, same fix as Player._base_sprite_height.
func _idle_reference_texture(direction: Vector2i) -> Texture2D:
	var dir_name: String = DIR_NAMES.get(direction, "south-west")
	var tex: Texture2D = _rotation_textures.get(dir_name)
	if tex != null:
		return tex
	if _visual == null or _visual.sprite_frames == null:
		return null
	return _visual.sprite_frames.get_frame_texture(_idle_anim_for(direction), 0)

## Air under the idle sprite's feet, measured from pixels — cancelled
## in the ground offset so feet land FEET_ANCHOR_DROP below the cell
## diamond's center.
func _idle_bottom_margin() -> float:
	var tex := _idle_reference_texture(facing)
	return _sprite_bottom_margin(tex) if tex != null else 0.0

func _update_visual_metrics() -> void:
	if _visual == null or _visual.sprite_frames == null or grid == null:
		return
	var idle_tex := _idle_reference_texture(facing)
	var base_height := float(idle_tex.get_height()) if idle_tex != null else 0.0
	# Feet anchor FEET_ANCHOR_DROP px below the cell diamond's center
	# (same convention as Player): measured foot margin plus the
	# anchor drop, foot line centered horizontally on the node.
	_visual.position.x = _idle_feet_center_x()
	_visual.position.y = -base_height * 0.5 + FEET_ANCHOR_DROP \
		+ _idle_bottom_margin()
	_visual_rest_y = _visual.position.y

func _apply_visual_offset() -> void:
	if _visual == null or grid == null:
		return
	# Base line comes from the facing idle reference; each clip adds
	# its measured foot-line correction on top.
	var idle_tex := _idle_reference_texture(facing)
	var base_height := float(idle_tex.get_height()) if idle_tex != null else 0.0
	_visual.position.x = _idle_feet_center_x()
	_visual.position.y = -base_height * 0.5 + FEET_ANCHOR_DROP \
		+ _idle_bottom_margin() \
		+ float(_anim_y_offsets.get(_visual.animation, 0.0))
	_visual_rest_y = _visual.position.y
