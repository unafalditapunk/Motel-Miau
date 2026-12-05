class_name CharacterRig
extends Node2D

## Owns a Player's visual presentation: SpriteFrames assembly, walk/idle/
## action clip loading (including west→east mirroring), the foot-line and
## feet-center measurements, and every transform written to the
## AnimatedSprite2D.
##
## Player creates this node in _ready as a child named "Rig" and binds it
## to the existing $Visual sprite. The sprite is NOT reparented — scene
## paths, player.visual and combat actor lookups stay exactly as they
## were; the rig is a controller for that sprite, not its parent.
##
## Movement FSM, collision, room/floor transitions, input and network
## flags stay in Player. Sprite DATA (character_root, sprite_*) stays on
## Player too: it is scene-serialized and read by tests, so the rig reads
## and writes it through `player` instead of duplicating it.

## Owner Player. Deliberately untyped to avoid a class_name cycle with
## Player (Player declares `var rig: CharacterRig`).
var player

## The AnimatedSprite2D this rig drives ($Visual on Player).
var visual: AnimatedSprite2D

## Y of the sprite origin for the current base sprite height — written by
## update_visual_metrics(), read by Player's walk-bob and action clips.
var base_y := 0.0

## animation name → px, measured from pixels (see _clip_ground_offset).
var _walk_ground_offsets: Dictionary = {}
var _action_ground_offsets: Dictionary = {}
var _feet_center_offsets: Dictionary = {}

## Binds (or re-binds) the rig to a Player and its Visual child. Safe to
## call before the owner is inside the tree: the Visual lookup just
## returns null and the pre-ready paths guard on player.is_node_ready().
func bind(owner_player) -> void:
	player = owner_player
	visual = player.get_node_or_null("Visual") as AnimatedSprite2D

# ------------------------------------------------------------------
# Sprite frames / clips
# ------------------------------------------------------------------

## Builds (or rebuilds) the SpriteFrames from the owner's sprite art.
func ensure_sprite_frames() -> void:
	if visual == null:
		return
	if visual.sprite_frames == null:
		visual.sprite_frames = SpriteFrames.new()
	if _has_directional_textures():
		_ensure_directional_animations(visual.sprite_frames)
		_ensure_walk_animations(visual.sprite_frames)
		_ensure_action_animations(visual.sprite_frames)
	elif visual.sprite_frames.get_frame_count(&"idle") == 0 and player.sprite_texture != null:
		if not visual.sprite_frames.has_animation(&"idle"):
			visual.sprite_frames.add_animation(&"idle")
		visual.sprite_frames.add_frame(&"idle", player.sprite_texture)
	update_facing_animation(player.facing_direction,
		player._is_moving, player._move_direction)
	visual.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE

## Swaps the visible character set at runtime. new_root is a catalog
## character root ("res://Assets/Characters/<race>/<variant>"); all
## four rotation sprites must exist or the swap is refused. Walk
## cycles rebuild from <root>/animations/Walking/ — east directions
## fall back to horizontally mirrored west frames when their folders
## are absent, so a variant only needs south-west/north-west art.
func set_character(new_root: String) -> bool:
	if new_root.is_empty() or new_root == player.character_root:
		return new_root == player.character_root
	var rotations := _load_rotations(new_root)
	if rotations.size() != AvatarCatalog.ROTATION_FILES.size():
		push_warning("Player.set_character: '%s' is missing rotation sprites; swap refused." % new_root)
		return false
	player.character_root = new_root
	for dir_name in rotations:
		player.set(AvatarCatalog.ROTATION_FILES[dir_name], rotations[dir_name])
	if not player.is_node_ready():
		return true
	if visual != null:
		visual.sprite_frames = SpriteFrames.new()
	ensure_sprite_frames()
	update_visual_metrics()
	return true

func _load_rotations(root_path: String) -> Dictionary:
	var rotations := {}
	for dir_name in AvatarCatalog.ROTATION_FILES:
		var path := "%s/rotations/%s.png" % [root_path, dir_name]
		# exists() guard: load() logs an engine error per missing file.
		if not ResourceLoader.exists(path):
			continue
		var texture := load(path) as Texture2D
		if texture != null:
			rotations[dir_name] = texture
	return rotations

func _has_directional_textures() -> bool:
	return player.sprite_down_right != null and player.sprite_up_left != null \
		and player.sprite_down_left != null and player.sprite_up_right != null

func _ensure_directional_animations(frames: SpriteFrames) -> void:
	var animations := {
		&"idle_down_right": player.sprite_down_right,
		&"idle_up_left": player.sprite_up_left,
		&"idle_down_left": player.sprite_down_left,
		&"idle_up_right": player.sprite_up_right,
	}
	for animation in animations:
		if not frames.has_animation(animation):
			frames.add_animation(animation)
		if frames.get_frame_count(animation) == 0:
			frames.add_frame(animation, animations[animation])
		frames.set_animation_speed(animation, 1.0)
		frames.set_animation_loop(animation, true)

## Grid direction → walk-cycle folder name under
## <character_root>/animations/Walking/: (0,1) = screen down-left =
## south-west, (1,0) = screen down-right = south-east, (-1,0) = screen
## up-left = north-west, (0,-1) = screen up-right = north-east. The
## east folders hold horizontally mirrored west frames.
const WALK_ANIMATION_DIRS := {
	Vector2i(0, 1): "south-west",
	Vector2i(1, 0): "south-east",
	Vector2i(-1, 0): "north-west",
	Vector2i(0, -1): "north-east",
}

func _walk_dir_path(direction: Vector2i) -> String:
	return "%s/animations/Walking/%s" % [player.character_root, WALK_ANIMATION_DIRS[direction]]

## East walk folders hold horizontally mirrored west frames when the
## artist only ships west art; variants may also omit them entirely,
## in which case the west cycle is flipped at load time. Real east
## files always win when present.
const MIRRORED_WALK_DIRS := {
	"south-east": "south-west",
	"north-east": "north-west",
}

func _walk_frames_for(direction: Vector2i) -> Array[Texture2D]:
	var dir_name: String = WALK_ANIMATION_DIRS[direction]
	var textures := _load_walk_frames(_walk_dir_path(direction))
	if not textures.is_empty():
		return textures
	var mirror := String(MIRRORED_WALK_DIRS.get(dir_name, ""))
	if mirror.is_empty():
		return []
	var source := _load_walk_frames("%s/animations/Walking/%s" % [player.character_root, mirror])
	var flipped: Array[Texture2D] = []
	for texture in source:
		flipped.append(_flip_texture_horizontal(texture))
	return flipped

## Runtime horizontal mirror for west-only walk art. Mipmaps are
## regenerated so 0.5x overview filtering still applies; real east
## PNGs on disk are preferred whenever they exist.
func _flip_texture_horizontal(texture: Texture2D) -> Texture2D:
	var image := texture.get_image()
	if image == null:
		return texture
	image.flip_x()
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _ensure_walk_animations(frames: SpriteFrames) -> void:
	_walk_ground_offsets.clear()
	_feet_center_offsets.clear()
	for direction in WALK_ANIMATION_DIRS:
		var textures := _walk_frames_for(direction)
		if textures.is_empty():
			continue
		var animation := _walk_animation_name(direction)
		if frames.has_animation(animation):
			frames.remove_animation(animation)
		frames.add_animation(animation)
		for texture in textures:
			frames.add_frame(animation, texture)
		frames.set_animation_loop(animation, true)
		# One full cycle per two cell-steps reads as a natural stride.
		frames.set_animation_speed(animation,
			textures.size() / maxf(player.move_duration * 2.0, 0.01))
		var offset := _walk_ground_offset(direction, textures)
		if offset != 0.0:
			_walk_ground_offsets[animation] = offset

func _load_walk_frames(dir_path: String) -> Array[Texture2D]:
	var all: Array[Texture2D] = []
	for i in 32:
		var path := "%s/frame_%03d.png" % [dir_path, i]
		if not ResourceLoader.exists(path):
			break
		var texture := load(path) as Texture2D
		if texture == null:
			break
		all.append(texture)
	# Experiment knob: sample evenly across the cycle so a reduced
	# count keeps the full stride instead of truncating it.
	if player.walk_frame_count <= 0 or all.size() <= player.walk_frame_count:
		return all
	var picked: Array[Texture2D] = []
	for i in player.walk_frame_count:
		picked.append(all[floori(float(i) * all.size() / float(player.walk_frame_count))])
	return picked

## Authored clip folders under <root>/animations/. The black cat
## ships Idle/Attack/Attacked/Death; other avatars simply lack the
## folders and keep static rotation idles with no action clips.
const ACTION_ANIMATION_FOLDERS := {
	"attack": "Attack",
	"attacked": "Attacked",
	"idle": "Idle",
	"winning": "Winning Pose",
}
const ACTION_FPS := 12.0
## Hit-reaction clips play faster than attack swings — a flinch
## should snap, not swing.
const ATTACKED_FPS := 16.0
const DEATH_FPS := 10.0
## Victory pose plays at half the attack swing rate — it's a held
## celebration beat, not a strike.
const WINNING_FPS := 6.0
## Idle loop fps — slow breathe/bounce like the enemy pack.
const IDLE_FPS := 8.0
## Feet anchor: px BELOW the cell diamond's center (bottom vertex is
## tile_height*0.5 = 16). 0 = dead center; raise/lower to taste.
const FEET_ANCHOR_DROP := 6.0
## Horizontal nudge (px, positive = right) applied on top of the
## auto-measured foot-center correction — same manual-tweak role as
## FEET_ANCHOR_DROP but for the sideways axis.
const FEET_ANCHOR_SHIFT_X := -4.0

## Plain frame loader — unlike _load_walk_frames it never samples
## down via walk_frame_count (that knob is walk-cycle-only).
func _load_clip_frames(dir_path: String) -> Array[Texture2D]:
	var all: Array[Texture2D] = []
	for i in 32:
		var path := "%s/frame_%03d.png" % [dir_path, i]
		if not ResourceLoader.exists(path):
			break
		var texture := load(path) as Texture2D
		if texture == null:
			break
		all.append(texture)
	return all

## Clip frames for an action prefix in a grid direction. East facings
## fall back to horizontally mirrored west frames — same rule as the
## walk cycles (only west dirs ship on disk).
func _action_frames_for(prefix: String, direction: Vector2i) -> Array[Texture2D]:
	var folder := String(ACTION_ANIMATION_FOLDERS.get(prefix, ""))
	if folder.is_empty() or not WALK_ANIMATION_DIRS.has(direction):
		return []
	var dir_name: String = WALK_ANIMATION_DIRS[direction]
	var textures := _load_clip_frames("%s/animations/%s/%s" % [player.character_root, folder, dir_name])
	if not textures.is_empty():
		return textures
	var mirror := String(MIRRORED_WALK_DIRS.get(dir_name, ""))
	if mirror.is_empty():
		return []
	var source := _load_clip_frames("%s/animations/%s/%s" % [player.character_root, folder, mirror])
	var flipped: Array[Texture2D] = []
	for texture in source:
		flipped.append(_flip_texture_horizontal(texture))
	return flipped

## Upgrades the static rotation idles to the authored Idle loops and
## registers one-shot attack/attacked clips per facing plus a single
## death clip. Runs after _ensure_directional/_walk_animations so the
## idle_* names it rewrites already exist.
func _ensure_action_animations(frames: SpriteFrames) -> void:
	_action_ground_offsets.clear()
	_feet_center_offsets.clear()
	for direction in WALK_ANIMATION_DIRS:
		var idle_frames := _action_frames_for("idle", direction)
		if idle_frames.is_empty():
			continue
		var animation := _animation_for_direction(direction)
		if frames.has_animation(animation):
			frames.remove_animation(animation)
		frames.add_animation(animation)
		for texture in idle_frames:
			frames.add_frame(animation, texture)
		frames.set_animation_loop(animation, true)
		frames.set_animation_speed(animation, IDLE_FPS)
	for prefix in [&"attack", &"attacked", &"winning"]:
		for direction in WALK_ANIMATION_DIRS:
			var textures := _action_frames_for(String(prefix), direction)
			if textures.is_empty():
				continue
			var animation := StringName("%s_%s" % [prefix, WALK_ANIMATION_DIRS[direction]])
			if frames.has_animation(animation):
				frames.remove_animation(animation)
			frames.add_animation(animation)
			for texture in textures:
				frames.add_frame(animation, texture)
			frames.set_animation_loop(animation, false)
			frames.set_animation_speed(animation,
				ATTACKED_FPS if prefix == &"attacked"
				else WINNING_FPS if prefix == &"winning"
				else ACTION_FPS)
			var offset := _clip_ground_offset(_idle_texture_for(direction), textures)
			if offset != 0.0:
				_action_ground_offsets[animation] = offset
	# Death ships a single facing; every direction reuses it.
	var death := _load_clip_frames("%s/animations/Death/south-west" % player.character_root)
	if not death.is_empty():
		if frames.has_animation(&"death"):
			frames.remove_animation(&"death")
		frames.add_animation(&"death")
		for texture in death:
			frames.add_frame(&"death", texture)
		frames.set_animation_loop(&"death", false)
		frames.set_animation_speed(&"death", DEATH_FPS)
		var offset := _clip_ground_offset(_idle_texture_for(Vector2i(0, 1)), death)
		if offset != 0.0:
			_action_ground_offsets[&"death"] = offset

func _walk_animation_name(direction: Vector2i) -> StringName:
	return StringName("walk_%s" % WALK_ANIMATION_DIRS[direction].get_file())

func _walk_animation_for(direction: Vector2i) -> StringName:
	if WALK_ANIMATION_DIRS.has(direction):
		return _walk_animation_name(direction)
	return &""

# ------------------------------------------------------------------
# Foot-line / feet-center measurement
# ------------------------------------------------------------------

## Vertical offset needed so walk frames stand on the same ground
## line as the idle sprites. The visual anchor math assumes the idle
## sprite proportions; walk frames are shorter and reserve the bottom
## of the canvas for the implied cell tile, which lifts the feet.
## Measured from pixels: align the lowest foot of the contact frames
## with the idle sprite's foot line.
func _walk_ground_offset(direction: Vector2i, textures: Array[Texture2D]) -> float:
	return _clip_ground_offset(_idle_texture_for(direction), textures)

## Vertical offset aligning a clip's feet to the idle sprite's foot
## line: the idle frame height centers the sprite, then the lowest
## opaque pixel of each clip is matched against the idle's.
func _clip_ground_offset(idle: Texture2D, textures: Array) -> float:
	if idle == null or textures.is_empty():
		return 0.0
	var idle_margin := _sprite_bottom_margin(idle)
	var clip_margin := INF
	var clip_height := 0.0
	for texture in textures:
		clip_margin = minf(clip_margin, _sprite_bottom_margin(texture))
		clip_height = maxf(clip_height, float(texture.get_height()))
	if clip_margin == INF or idle_margin == 0.0:
		return 0.0
	return (idle.get_height() - clip_height) * 0.5 + (clip_margin - idle_margin)

## Pixels between the sprite's bottom edge and its lowest opaque
## pixel — the "air" under the feet.
func _sprite_bottom_margin(texture: Texture2D) -> float:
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
## sprite's horizontal center: scans the same lowest opaque row as
## _sprite_bottom_margin and returns canvas_center - foot_center
## (negative when the art's feet sit right of center → shift left).
func _sprite_feet_center_offset(texture: Texture2D) -> float:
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

## X position for the visual child: per-facing foot-center correction
## measured lazily from the canonical idle texture and cached.
func visual_anchor_x() -> float:
	var facing = player.facing_direction
	if not _feet_center_offsets.has(facing):
		var idle := _idle_texture_for(facing)
		_feet_center_offsets[facing] = \
			_sprite_feet_center_offset(idle) if idle != null else 0.0
	return float(_feet_center_offsets[facing]) + FEET_ANCHOR_SHIFT_X

func _idle_texture_for(direction: Vector2i) -> Texture2D:
	match direction:
		Vector2i(1, 0):
			return player.sprite_down_right
		Vector2i(-1, 0):
			return player.sprite_up_left
		Vector2i(0, 1):
			return player.sprite_down_left
		Vector2i(0, -1):
			return player.sprite_up_right
	return null

func _animation_for_direction(direction: Vector2i) -> StringName:
	match direction:
		Vector2i(1, 0):
			return &"idle_down_right"
		Vector2i(-1, 0):
			return &"idle_up_left"
		Vector2i(0, 1):
			return &"idle_down_left"
		Vector2i(0, -1):
			return &"idle_up_right"
	return &"idle_down_right"

# ------------------------------------------------------------------
# Visual transforms
# ------------------------------------------------------------------

func update_visual_metrics() -> void:
	if visual == null:
		return
	var base_height := base_sprite_height()
	visual.scale = Vector2.ONE
	base_y = -base_height * 0.5 + visual_ground_offset()
	visual.position = Vector2(visual_anchor_x(),
		base_y + animation_y_offset(visual.animation))

func animation_y_offset(animation: StringName) -> float:
	var offset := float(_walk_ground_offsets.get(animation, 0.0))
	if offset == 0.0:
		offset = float(_action_ground_offsets.get(animation, 0.0))
	return offset

func base_sprite_height() -> float:
	if visual == null or visual.sprite_frames == null:
		return 0.0
	# Measure the canonical rotation sprite, NOT the idle animation's
	# frame 0: authored Idle clips use taller canvases (headroom for
	# squash/bounce) which would inflate base_height and float the
	# whole sprite off the cell. All clips share the same
	# feet-from-center line, so the rotation size stays the stable
	# reference for base_y.
	var texture := _idle_texture_for(player.facing_direction)
	if texture == null:
		var animation := _animation_for_direction(player.facing_direction)
		if not visual.sprite_frames.has_animation(animation):
			animation = &"idle"
		if visual.sprite_frames.has_animation(animation):
			texture = visual.sprite_frames.get_frame_texture(animation, 0)
	if texture == null:
		return 0.0
	return texture.get_height()

func visual_ground_offset() -> float:
	# Feet anchor: the sprite's lowest opaque pixel lands FEET_ANCHOR_
	# DROP px below the cell diamond's center (grid_to_screen_position
	# is the center). The idle art's bottom margin is the air under
	# the feet — measured and cancelled here; the body extends
	# upward as usual. sprite_bottom_offset remains a manual nudge.
	var margin := 0.0
	var idle := _idle_texture_for(player.facing_direction)
	if idle != null:
		margin = _sprite_bottom_margin(idle)
	return FEET_ANCHOR_DROP + margin + player.sprite_bottom_offset

## Idle/walk selection for the owner's facing and movement state. The
## rig does not own facing — Player passes it in so movement stays the
## single source of truth.
func update_facing_animation(direction: Vector2i, is_moving: bool,
		move_direction: Vector2i) -> void:
	if visual == null or visual.sprite_frames == null:
		return
	var animation := _animation_for_direction(direction)
	if is_moving:
		var walk := _walk_animation_for(move_direction)
		if visual.sprite_frames.has_animation(walk):
			animation = walk
	if not visual.sprite_frames.has_animation(animation):
		animation = &"idle"
	if not visual.sprite_frames.has_animation(animation):
		return
	# Re-playing the same animation every step would restart the cycle
	# each cell — only switch when the target actually changed.
	if visual.animation != animation or not visual.is_playing():
		visual.animation = animation
		visual.play(animation)
	visual.position.x = visual_anchor_x()
	visual.position.y = base_y + animation_y_offset(animation)

# ------------------------------------------------------------------
# Combat action clips (cosmetic — CombatManager drives the calls)
# ------------------------------------------------------------------

## South-west idle sprite for UI portraits (combat turn-order
## roster) — a static frame, not whatever the sprite is currently
## playing. Null when the avatar has no SW art.
func portrait_texture() -> Texture2D:
	return _idle_texture_for(Vector2i(0, 1))

## One-shot clips for combat feedback. Missing clips (avatars without
## the animation folders) no-op so older characters are unaffected.
func play_attack() -> void:
	_play_action(&"attack")

func play_attacked() -> void:
	_play_action(&"attacked")

## Death clip: plays once, then on_animation_finished returns the
## sprite to idle — prototype mercy, there is no respawn yet.
func play_death() -> void:
	_play_action(&"death")

## Victory pose: always the FRONT (south-west) clip regardless of
## facing — plays once, then animation_finished hands the sprite
## back to idle. No-ops for avatars without a "Winning Pose" folder.
func play_winning() -> void:
	var anim := StringName("winning_south-west")
	if visual == null or visual.sprite_frames == null \
			or not visual.sprite_frames.has_animation(anim):
		return
	visual.animation = anim
	visual.play(anim)
	visual.position.x = visual_anchor_x()
	visual.position.y = base_y + animation_y_offset(anim)

func _action_anim_for(prefix: StringName) -> StringName:
	if prefix == &"death":
		return &"death"
	var dir_name := String(WALK_ANIMATION_DIRS.get(player.facing_direction, ""))
	if dir_name.is_empty():
		return &""
	return StringName("%s_%s" % [prefix, dir_name])

func _play_action(prefix: StringName) -> void:
	var anim := _action_anim_for(prefix)
	if anim == &"" or visual == null or visual.sprite_frames == null:
		return
	if not visual.sprite_frames.has_animation(anim):
		return
	visual.animation = anim
	visual.play(anim)
	visual.position.x = visual_anchor_x()
	visual.position.y = base_y + animation_y_offset(anim)

## One-shot action clips are non-looping; when one finishes, hand the
## sprite back to the regular idle/walk selection.
func on_animation_finished() -> void:
	var anim := visual.animation
	var clip := String(anim)
	if clip.begins_with("attack_") or clip.begins_with("attacked_") \
			or clip.begins_with("winning_") or anim == &"death":
		update_facing_animation(player.facing_direction,
			player._is_moving, player._move_direction)
