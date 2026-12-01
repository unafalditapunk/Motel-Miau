class_name VictoryChest
extends Node2D

## Victory drop: a loot chest that falls onto a cell when an
## encounter is won, plays its sprite frames once, then HOLDS the
## last frame (the pack's first and last frames are both the closed
## chest; the middle frames are the open animation). While held the
## player collects it with E — CombatManager owns that input and
## calls collect(). World-space child of CombatVfx, so positions are
## the same canvas/grid_to_screen space combat effects use.

const FRAME_DIR := "res://Assets/UI/Sprites/chest/"
## frame_000 = closed, frame_008 = closed (open anim in between).
const LAST_FRAME := 8
const DROP_HEIGHT := 64.0
const DROP_SECONDS := 0.3
## Open-clip playback; the hold frame is LAST_FRAME.
const ANIM_FPS := 10.0
const COLLECT_SECONDS := 0.18
## Draws above floor/entities like other combat props.
const CHEST_Z := 4000
## Sprite magnification — the 46px art reads small next to the
## 64px-cell world, so it renders ~1.15x.
const BASE_SCALE := 1.15

enum State { DROP, OPEN, HELD, GONE }

var _state := State.DROP
var _sprite: AnimatedSprite2D
var _ground := Vector2.ZERO
## Runtime collision: the chest's LOCAL cell on its room's
## BlockLayer. Registered in setup, released in _exit_tree so every
## cleanup path (collect, floor switch, encounter end) frees it.
var _blocker_layer: BlockLayer = null
var _blocker_cell := Vector2i.ZERO
var _blocker_registered := false

func _ready() -> void:
	z_index = CHEST_Z
	_sprite = AnimatedSprite2D.new()
	_sprite.name = "ChestSprite"
	_sprite.centered = true
	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_sprite.sprite_frames = _load_frames()
	if _sprite.sprite_frames == null:
		push_warning("VictoryChest: missing chest art at '%s'." % FRAME_DIR)
		queue_free()
		return
	_sprite.animation_finished.connect(_on_animation_finished)
	add_child(_sprite)
	_sprite.stop()
	_sprite.frame = 0
	_sprite.scale = Vector2(BASE_SCALE, BASE_SCALE)
	_apply_art_anchor()

## Positions are canvas coords (same space as CombatVfx effects).
## Call right after add_child — _ready has already built the sprite.
## The fall reuses CombatVfx.play_drop_in so the chest drops with the
## exact same arc + landing dust puff as the battle-intro sprites.
## blocker_layer/blocker_cell register a runtime collision on the
## chest's cell (local coords) — pass null to skip.
func setup(ground_pos: Vector2, blocker_layer: BlockLayer = null,
		blocker_cell: Vector2i = Vector2i.ZERO) -> void:
	_ground = ground_pos
	_blocker_layer = blocker_layer
	_blocker_cell = blocker_cell
	if _blocker_layer != null and is_instance_valid(_blocker_layer):
		_blocker_layer.add_dynamic_blocker(_blocker_cell)
		_blocker_registered = true
	position = ground_pos
	var fx := get_parent() as CombatVfx
	if fx != null:
		fx.play_drop_in(self, _on_landed)
		return
	# Fallback for a non-VFX parent: same arc, no dust puff.
	position = ground_pos + Vector2(0.0, -DROP_HEIGHT)
	var tween := create_tween()
	tween.tween_property(self, "position", ground_pos, DROP_SECONDS) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_callback(_on_landed)

func _exit_tree() -> void:
	if _blocker_registered and _blocker_layer != null \
			and is_instance_valid(_blocker_layer):
		_blocker_layer.remove_dynamic_blocker(_blocker_cell)
		_blocker_registered = false

func is_held() -> bool:
	return _state == State.HELD

## World position used to anchor the E-keycap prompt.
func prompt_anchor() -> Vector2:
	return global_position

## E pressed while the chest is shown. Only collects once the open
## clip has finished and the closed frame is held; returns true when
## the press was consumed (including mid-animation, so E can never
## leak into combat interact logic while a chest exists).
func press_e() -> bool:
	if _state == State.GONE:
		return false
	if _state == State.HELD:
		collect()
	return true

## The cell anchor is the sprite's feet line (same convention as
## characters): the OPAQUE art's bottom-center must sit on the node
## origin, not the texture's geometric center — the frames carry
## transparent padding that would otherwise leave the chest floating
## off the cell.
func _apply_art_anchor() -> void:
	var tex := _sprite.sprite_frames.get_frame_texture(&"open", 0)
	if tex == null:
		return
	var img := tex.get_image()
	if img == null:
		return
	var rect := img.get_used_rect()
	if rect.size.x <= 0 or rect.size.y <= 0:
		return
	var size := Vector2(tex.get_size())
	var anchor := Vector2(rect.position.x + rect.size.x * 0.5,
		rect.position.y + rect.size.y)
	_sprite.offset = size * 0.5 - anchor

func _load_frames() -> SpriteFrames:
	if not DirAccess.dir_exists_absolute(FRAME_DIR):
		return null
	var frames := SpriteFrames.new()
	frames.add_animation(&"open")
	var i := 0
	while ResourceLoader.exists("%sframe_%03d.png" % [FRAME_DIR, i]):
		frames.add_frame(&"open", load("%sframe_%03d.png" % [FRAME_DIR, i]))
		i += 1
	if i == 0:
		return null
	frames.set_animation_speed(&"open", ANIM_FPS)
	frames.set_animation_loop(&"open", false)
	return frames

func _on_landed() -> void:
	if _state == State.GONE:
		return
	_state = State.OPEN
	# Landing flash: burn white-hot, decay back fast.
	_sprite.modulate = Color(2.5, 2.5, 2.5)
	var flash := create_tween()
	flash.tween_property(_sprite, "modulate", Color.WHITE, 0.15) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	# Landing squash: widen/flatten briefly, then settle.
	_sprite.scale = Vector2(BASE_SCALE * 1.18, BASE_SCALE * 0.82)
	var settle := create_tween()
	settle.tween_property(_sprite, "scale",
		Vector2(BASE_SCALE, BASE_SCALE), 0.15) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_sprite.play(&"open")

func _on_animation_finished() -> void:
	if _state != State.OPEN:
		return
	# Hold the last (closed) frame until collected.
	_sprite.frame = LAST_FRAME
	_sprite.pause()
	_state = State.HELD

func collect() -> void:
	if _state != State.HELD:
		return
	_state = State.GONE
	var fade := create_tween().set_parallel()
	fade.tween_property(self, "modulate:a", 0.0, COLLECT_SECONDS)
	fade.tween_property(self, "scale", Vector2(1.25, 1.25), COLLECT_SECONDS)
	get_tree().create_timer(COLLECT_SECONDS).timeout.connect(queue_free)
