class_name CombatVfx
extends Node2D

## Procedural combat effects — no art assets, everything is generated
## once into ImageTextures and tinted per effect. World-space Node2D
## (child of CombatManager, which sits at the canvas origin), so
## positions are the same grid_to_screen_position space entities use.
##
## Effects are cosmetic only: sprites fade on tweens, float texts
## rise and expire, nothing feeds back into combat rules.

## Above entity depth range (±4096) so effects always draw on top.
const FX_Z := 4090
## Glyph sprite packs: time costs use the TurnCountdown digit art
## (minus/plus "symbol"), damage/heal use the damage-number pack
## (minus/plus "sign").
const TIME_NUMBER_DIR := "res://Assets/UI/Sprites/time numbers/"
const DAMAGE_NUMBER_DIR := "res://Assets/UI/Sprites/damage numbers/"
const TIME_TINT := Color(1.0, 0.85, 0.4)
## Chaining axis between glyphs — same iso step TurnCountdown uses,
## so multi-digit costs staircase tens-up-left / ones-down-right.
const TIME_GLYPH_STEP := Vector2(16, 8)
const TIME_RISE := 46.0
const TIME_DRIFT := 14.0
const TIME_LIFE := 0.7
const TIME_SHRINK := 0.8
## Damage/heal glyph groups use their own sprite pack but pop in
## bigger, rise shorter, and live half as long as the time-cost
## feedback so the two never read as the same effect.
const HIT_POP := 1.3
const HIT_POP_SECONDS := 0.08
const HIT_RISE := 28.0
const HIT_LIFE := 0.5
const HEAL_TINT := Color(0.5, 1.0, 0.6)
## Frenzy claw-slash pack: 12 frames @64x64, claw sweeps left->right
## (+X) across the frame, so the sprite is rotated by the attack
## angle to align the swing with the hit direction.
const FRENZY_FRAME_DIR := "res://Assets/Skills/Frenzy/"
const FRENZY_FRAME_COUNT := 12
const FRENZY_FPS := 14.0
const FRENZY_SCALE := 0.85
## Vertical lift above the target's cell-diamond anchor: entities
## stand with feet at the diamond's bottom vertex, so a ~1-block-tall
## enemy's torso sits about half a block (16px) above `position`.
## Centering the 64px claw there keeps the slash on the body instead
## of at foot level.
const FRENZY_LIFT := 16.0
## Target flinch: screen-space jolt away from the attacker.
const FLINCH_DISTANCE := 4.0
const FLINCH_SECONDS := 0.15
## Battle-intro drop: how far above the cell the sprite starts and
## how long the fall takes.
const DROP_HEIGHT := 64.0
const DROP_SECONDS := 0.32

var _add_material: CanvasItemMaterial
## In-flight battle-intro drop tweens keyed by actor instance id —
## {tween, ground} where ground is the landing position. Entries
## MUST die with their actor: a freed foe's bound tween is killed
## without emitting finished, and Godot recycles instance ids — a
## stale entry would hand the NEXT actor's _rest_origin() a position
## from a different room (the "attack anim plays in another room"
## bug). _watch_actor() erases both registries on tree_exited.
var _drop_tweens := {}
## Per-actor position-effect registry shared by lunges AND flinches:
## {tween, origin} where origin is the actor's resting position.
## A new effect kills the in-flight one and re-anchors on the stored
## origin — overlapping effects (Little Sacrifice lunging AND
## flinching the player, or rapid re-attacks) can't bake a displaced
## position into the resting spot, which was the per-attack drift.
## cancel_flinch() (called on combatant_moved) kills whatever fx is
## registered so a walk/path tween owns the position uncontested.
var _pos_fx := {}
## Actor ids already hooked to tree_exited cleanup.
var _fx_watched := {}

static var _tex_cache := {}
static var _glyph_tex_cache := {}
static var _frenzy_frames: Array[Texture2D] = []
static var _frenzy_frames_scanned := false

func _ready() -> void:
	_add_material = CanvasItemMaterial.new()
	_add_material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

# ------------------------------------------------------------------
# Public effects
# ------------------------------------------------------------------

## Melee swing arc at `pos` rotated toward `angle` (radians).
func play_slash(pos: Vector2, angle: float, color: Color,
		size_scale := 1.0) -> void:
	var sprite := _spawn_sprite("slash", pos, color, size_scale)
	if sprite == null:
		return
	sprite.rotation = angle
	_animate_pop(sprite, 0.22, 0.4)

## Impact burst: soft flash + star pop + flying shards.
func play_impact(pos: Vector2, color := Color(1.0, 0.85, 0.55),
		big := false) -> void:
	var flash := _spawn_sprite("soft", pos, Color(1.0, 0.95, 0.8, 0.9),
		2.2 if big else 1.4, false)
	if flash != null:
		_animate_pop(flash, 0.18, 0.2)
	var star := _spawn_sprite("impact", pos, color, 1.6 if big else 1.0)
	if star != null:
		_animate_pop(star, 0.28, 0.3)
	_spawn_shards(pos, color, 8 if big else 5)

## Quick dash toward `toward` and back — reads as a strike lunge.
## Skips silently when the actor is gone. Shares the _pos_fx origin
## registry with flinches: a prior in-flight effect is killed and the
## lunge re-anchors on ITS stored origin, so chained/overlapping
## effects always return to the true resting position.
func play_lunge(actor: Node2D, toward: Vector2, strength := 1.0) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	var actor_id := actor.get_instance_id()
	_watch_actor(actor)
	var origin := _rest_origin(actor_id, actor)
	# Snap off any residual offset before computing the dash dir.
	actor.position = origin
	var dir := toward - origin
	if dir.length() < 1.0:
		return
	dir = dir.normalized() * 13.0 * strength
	var tween := create_tween()
	_pos_fx[actor_id] = {"tween": tween, "origin": origin}
	tween.finished.connect(func() -> void: _pos_fx.erase(actor_id))
	tween.tween_property(actor, "position", origin + dir, 0.09) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(actor, "position", origin, 0.14) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)

## Rising "-N" combat text built from the damage-number digit
## sprites — sign glyph + one sprite per digit, shadow+main,
## chained along the iso step and centered on `pos`.
func spawn_damage_number(pos: Vector2, amount: int, color: Color,
		size_mult := 1.0) -> void:
	_spawn_hit_number(pos, "minus sign", amount, color,
		"DamageNumber", DAMAGE_NUMBER_DIR, size_mult)

## Rising "+N" for heals (Hope turns).
func spawn_heal_number(pos: Vector2, amount: int) -> void:
	_spawn_hit_number(pos, "plus sign", amount, HEAL_TINT,
		"HealNumber", DAMAGE_NUMBER_DIR)
	_spawn_sprite_pulse("soft", pos, Color(0.5, 1.0, 0.6, 0.7), 1.6, 0.5)

## Shared builder for damage/heal glyph groups: sign + digits from
## the damage-number sprite pack, pop-in scale settle, short rise,
## quick fade. Distinct timing from play_time_cost keeps the
## feedbacks readable apart.
func _spawn_hit_number(pos: Vector2, sign_key: String, amount: int,
		tint: Color, group_name: String, texture_dir: String,
		size_mult := 1.0) -> void:
	var keys := _glyph_keys(sign_key, amount)
	var group := _spawn_glyph_group(keys, pos, tint, group_name,
		texture_dir)
	var settle := Vector2.ONE * size_mult
	group.scale = Vector2.ONE * HIT_POP * size_mult
	var tween := group.create_tween().set_parallel()
	tween.tween_property(group, "scale", settle, HIT_POP_SECONDS)
	tween.tween_property(group, "position:y",
		group.position.y - HIT_RISE, HIT_LIFE) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(group, "modulate:a", 0.0, HIT_LIFE)
	group.create_tween().tween_callback(group.queue_free) \
		.set_delay(HIT_LIFE)

## Floating "-N" (or "+N" for a negative/refund cost) above the
## player's head, built from the time-number digit sprites. All
## glyphs live under one Node2D so the rise/drift/fade tween moves
## the group as a unit. Amber tint distinguishes spent time from
## damage/heal numbers; FloatText stays for Z's and font text.
func play_time_cost(cost: float, player_node: Node2D) -> void:
	if player_node == null or not is_instance_valid(player_node):
		return
	var mag := int(round(absf(cost)))
	if mag <= 0:
		return
	var sign_key := "plus symbol" if cost < 0.0 else "minus symbol"
	var group := _spawn_glyph_group(_glyph_keys(sign_key, mag),
		player_node.position + Vector2(0.0, -TurnCountdown.HEAD_LIFT),
		TIME_TINT, "TimeCost")
	var tween := group.create_tween().set_parallel()
	tween.tween_property(group, "position",
		group.position + Vector2(TIME_DRIFT, -TIME_RISE), TIME_LIFE) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(group, "scale",
		Vector2.ONE * TIME_SHRINK, TIME_LIFE)
	tween.tween_property(group, "modulate:a", 0.0, TIME_LIFE)
	group.create_tween().tween_callback(group.queue_free) \
		.set_delay(TIME_LIFE)

## Sign + per-digit keys for a number sprite pack (sign key is
## pack-specific: "minus symbol" for time, "minus sign" for damage).
func _glyph_keys(sign_key: String, amount: int) -> Array[String]:
	var keys: Array[String] = [sign_key]
	var digits := str(amount)
	for i in digits.length():
		keys.append("number_" + digits[i])
	return keys

## Node2D holding one shadow+main sprite per key, glyphs chained
## along TIME_GLYPH_STEP and the row centered horizontally on
## `pos`. Caller owns the group's lifetime tween.
func _spawn_glyph_group(keys: Array[String], pos: Vector2,
		tint: Color, group_name: String,
		texture_dir: String = TIME_NUMBER_DIR) -> Node2D:
	var group := Node2D.new()
	group.name = group_name
	group.z_index = FX_Z
	var span := TIME_GLYPH_STEP * (keys.size() - 1)
	group.position = pos - span * 0.5
	add_child(group)
	for i in keys.size():
		var texture := _glyph_texture(keys[i], texture_dir)
		if texture != null:
			_add_glyph(group, texture, TIME_GLYPH_STEP * i, tint)
	return group

## Cosmetic hit reaction: the target jolts FLINCH_DISTANCE px
## directly away from `from_pos` (the attacker's canvas position)
## and springs back. Caller must skip while a walk tween owns the
## target's position — this writes `position` directly.
## Resolves the resting position for ANY position effect (lunge,
## flinch, drop): kills the in-flight tween on the actor — checking
## _pos_fx first, then _drop_tweens — and returns the position it
## stored (the true rest spot). Checking the drop registry too is
## what keeps an attack during the battle-intro drop from capturing
## the mid-air offset as its return point (the floating-sprite bug).
func _rest_origin(actor_id: int, actor: Node2D) -> Vector2:
	var prior: Variant = _pos_fx.get(actor_id)
	if prior is Dictionary:
		var old_tween: Variant = (prior as Dictionary).get("tween")
		if old_tween is Tween and (old_tween as Tween).is_valid():
			(old_tween as Tween).kill()
		# Erase: a killed tween never emits finished, so without this
		# the dead entry survives and a LATER _rest_origin (e.g. the
		# next battle's drop-in) would return this stale cell — the
		# "teleports to the last battle's cell at encounter start" bug.
		_pos_fx.erase(actor_id)
		return (prior as Dictionary).get("origin", actor.position)
	var drop: Variant = _drop_tweens.get(actor_id)
	if drop is Dictionary:
		var drop_tween: Variant = (drop as Dictionary).get("tween")
		if drop_tween is Tween and (drop_tween as Tween).is_valid():
			(drop_tween as Tween).kill()
		_drop_tweens.erase(actor_id)
		return (drop as Dictionary).get("ground", actor.position)
	return actor.position

## Erases both position registries for an actor when it leaves the
## tree. Bound-node tweens die silently on free — without this, a
## recycled instance id would inherit a stale origin from a dead
## actor in another room.
func _watch_actor(actor: Node2D) -> void:
	var actor_id := actor.get_instance_id()
	if _fx_watched.has(actor_id):
		return
	_fx_watched[actor_id] = true
	actor.tree_exited.connect(_on_fx_actor_exited.bind(actor_id))

func _on_fx_actor_exited(actor_id: int) -> void:
	_fx_watched.erase(actor_id)
	for registry in [_pos_fx, _drop_tweens]:
		var entry: Variant = registry.get(actor_id)
		if entry is Dictionary:
			var tween: Variant = (entry as Dictionary).get("tween")
			if tween is Tween and (tween as Tween).is_valid():
				(tween as Tween).kill()
		registry.erase(actor_id)

func play_flinch(target: Node2D, from_pos: Vector2) -> void:
	if target == null or not is_instance_valid(target):
		return
	var target_id := target.get_instance_id()
	_watch_actor(target)
	var origin := _rest_origin(target_id, target)
	var dir := origin - from_pos
	if dir.length() < 1.0:
		return
	# Snap off any residual offset so the flinch starts from rest.
	target.position = origin
	var offset := dir.normalized() * FLINCH_DISTANCE
	var tween := target.create_tween()
	_pos_fx[target_id] = {"tween": tween, "origin": origin}
	tween.finished.connect(func() -> void: _pos_fx.erase(target_id))
	tween.tween_property(target, "position", origin + offset,
		FLINCH_SECONDS * 0.4) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(target, "position", origin,
		FLINCH_SECONDS * 0.6) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

## Kills an in-flight position effect (lunge or flinch) so a
## walk/path tween can own the target's position. Called by
## CombatManager on combatant_moved.
func cancel_flinch(target: Node2D) -> void:
	if target == null or not is_instance_valid(target):
		return
	var target_id := target.get_instance_id()
	var entry: Variant = _pos_fx.get(target_id)
	if entry is Dictionary:
		var tween: Variant = (entry as Dictionary).get("tween")
		if tween is Tween and (tween as Tween).is_valid():
			(tween as Tween).kill()
	_pos_fx.erase(target_id)

## One sign/digit glyph: dark shadow copy ~2px behind plus the
## tinted main sprite, both NEAREST-filtered.
func _add_glyph(parent: Node2D, texture: Texture2D, pos: Vector2,
		tint: Color) -> void:
	var slot := Node2D.new()
	slot.position = pos
	var shadow := Sprite2D.new()
	shadow.texture = texture
	shadow.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	shadow.modulate = Color(0, 0, 0, 0.6)
	shadow.position = Vector2(2, 2)
	slot.add_child(shadow)
	var main := Sprite2D.new()
	main.texture = texture
	main.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	main.modulate = tint
	slot.add_child(main)
	parent.add_child(slot)

static func _glyph_texture(key: String, directory: String) -> Texture2D:
	var cache_key := directory + "|" + key
	if _glyph_tex_cache.has(cache_key):
		return _glyph_tex_cache[cache_key]
	var path := directory + key + ".png"
	var texture: Texture2D = null
	# exists() guard: load() logs an engine error per missing file.
	if ResourceLoader.exists(path):
		texture = load(path) as Texture2D
	else:
		push_warning("CombatVfx: missing number sprite '%s'." % path)
	_glyph_tex_cache[cache_key] = texture
	return texture

## Brief white-hot flash on the struck combatant — the "contact"
## beat that makes a hit read as landing. Uses self_modulate so it
## stacks on top of any modulate tint (fallback-tinted enemies) and
## decays back to neutral; retriggers cleanly on rapid hits.
func play_hit_flash(target: Node2D, big := false) -> void:
	var sprite := _actor_sprite(target)
	if sprite == null:
		return
	var peak := 2.8 if big else 2.3
	sprite.self_modulate = Color(peak, peak, peak)
	var tween := sprite.create_tween()
	tween.tween_property(sprite, "self_modulate", Color.WHITE, 0.16) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)

## The AnimatedSprite2D inside a combatant node — both Player and
## CombatEnemy name their visual child "Visual".
func _actor_sprite(node: Node2D) -> AnimatedSprite2D:
	if node == null or not is_instance_valid(node):
		return null
	var direct := node.get_node_or_null("Visual") as AnimatedSprite2D
	if direct != null:
		return direct
	for child in node.get_children():
		if child is AnimatedSprite2D:
			return child as AnimatedSprite2D
	return null

## Soul-wisp poof where a defeated combatant stood.
func play_death_wisp(pos: Vector2) -> void:
	for i in 5:
		var wisp := _spawn_sprite("soft",
			pos + Vector2(randf_range(-8.0, 8.0), randf_range(-6.0, 2.0)),
			Color(0.75, 0.85, 1.0, 0.8), randf_range(0.35, 0.6), false)
		if wisp == null:
			return
		var tween := create_tween().set_parallel()
		tween.tween_property(wisp, "position:y",
			wisp.position.y - randf_range(18.0, 34.0), 0.7)
		tween.tween_property(wisp, "modulate:a", 0.0, 0.7)
		wisp.create_tween().tween_callback(wisp.queue_free).set_delay(0.75)

## Battle intro: the combatant sprite drops from above its cell onto
## the ground, with a small dust puff on landing. Cosmetic only — the
## logical cell was already committed by place_at/place_at_world.
func play_drop_in(actor: Node2D, on_land: Callable = Callable()) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	var actor_id := actor.get_instance_id()
	_watch_actor(actor)
	# _rest_origin resolves (and kills) any in-flight lunge/flinch so
	# the drop always starts from the true resting cell — and stores
	# that same spot as `ground` for later _rest_origin calls.
	var ground := _rest_origin(actor_id, actor)
	actor.position = ground + Vector2(0.0, -DROP_HEIGHT)
	var tween := actor.create_tween()
	_drop_tweens[actor_id] = {"tween": tween, "ground": ground}
	tween.finished.connect(func() -> void: _drop_tweens.erase(actor_id))
	tween.tween_property(actor, "position", ground, DROP_SECONDS) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_callback(func() -> void:
		_spawn_sprite_pulse("soft", ground,
			Color(0.85, 0.8, 0.7, 0.6), 1.2, 0.35)
		if on_land.is_valid():
			on_land.call())

## Kills an in-flight drop tween so a walk/move animation can own the
## actor's position. Called by CombatManager on combatant_moved.
func cancel_drop(actor: Node2D) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	var actor_id := actor.get_instance_id()
	var entry: Variant = _drop_tweens.get(actor_id)
	if entry is Dictionary:
		var tween: Variant = (entry as Dictionary).get("tween")
		if tween is Tween and (tween as Tween).is_valid():
			(tween as Tween).kill()
	_drop_tweens.erase(actor_id)

## Frenzy claw slash: the 12-frame Assets/Skills/Frenzy pack played
## once over the struck enemy, rotated so the claw sweep points along
## the attack direction. Falls back to the procedural crimson slash
## when the art is missing.
func play_frenzy_claw(pos: Vector2, angle: float,
		claw_z := FX_Z) -> void:
	var frames := _frenzy_frame_textures()
	if frames.is_empty():
		play_slash(pos, angle, Color(1.0, 0.35, 0.3), 1.5)
		return
	var sprite_frames := SpriteFrames.new()
	sprite_frames.set_animation_speed(&"default", FRENZY_FPS)
	sprite_frames.set_animation_loop(&"default", false)
	for tex in frames:
		sprite_frames.add_frame(&"default", tex)
	var claw := AnimatedSprite2D.new()
	claw.sprite_frames = sprite_frames
	claw.animation = &"default"
	claw.centered = true
	claw.position = pos
	claw.scale = Vector2.ONE * FRENZY_SCALE
	claw.rotation = angle
	# Depth-sort like a mob: one slot ABOVE the target's z so the
	# claw draws over the enemy it hits — foes and the VFX layer are
	# siblings under CombatManager, and foes are appended after vfx,
	# so an EQUAL z would still lose the sibling-order tie. Anything
	# standing in a deeper cell (player, furniture, cubes in front)
	# has a much larger depth step (~50-144/cell) and still covers
	# the claw.
	claw.z_index = clampi(claw_z + 1, -4096, 4096)
	add_child(claw)
	claw.animation_finished.connect(claw.queue_free)
	claw.play(&"default")

## Lazy-loads the Frenzy frame PNGs once; empty array when the pack
## is absent (missing art must not spam load errors).
static func _frenzy_frame_textures() -> Array[Texture2D]:
	if _frenzy_frames_scanned:
		return _frenzy_frames
	_frenzy_frames_scanned = true
	for i in FRENZY_FRAME_COUNT:
		var path := "%sframe-%03d.png" % [FRENZY_FRAME_DIR, i + 1]
		if ResourceLoader.exists(path):
			var tex := load(path) as Texture2D
			if tex != null:
				_frenzy_frames.append(tex)
	return _frenzy_frames

## Ability-specific flourish on top of the generic hit feedback.
## `caster`/`target` are the actor nodes for lunges; positions are
## canvas coords.
func play_ability(ability_id: StringName, caster_pos: Vector2,
		target_pos: Vector2, caster: Node2D, target: Node2D) -> void:
	match ability_id:
		&"frenzy":
			# Frenzy: claw-slash pack on the struck enemy + harder lunge.
			var angle := (target_pos - caster_pos).angle()
			var hit_pos := (target.position \
				if target != null and is_instance_valid(target) \
				else target_pos) + Vector2(0.0, -FRENZY_LIFT)
			var claw_z := target.z_index \
				if target != null and is_instance_valid(target) \
				else FX_Z
			play_frenzy_claw(hit_pos, angle, claw_z)
			play_lunge(caster, target_pos, 1.6)
		&"putrid_phlegm":
			# Putrid Phlegm: green glob arcs caster -> target.
			_projectile("splat", caster_pos, target_pos,
				Color(0.45, 0.9, 0.35), 0.32)
		&"drowsiness":
			# Drowsiness: staggered Z's + cool pulse on the caster.
			for i in 3:
				var z := _spawn_float_text(caster_pos + Vector2(6.0, -34.0),
					"Z", Color(0.6, 0.75, 1.0))
				if z != null:
					z.set_delay(i * 0.3)
					z.lifetime = 1.1 - i * 0.15
			_spawn_sprite_pulse("soft", caster_pos,
				Color(0.55, 0.7, 1.0, 0.55), 2.0, 0.6)
		&"little_sacrifice":
			# Little Sacrifice: dark burst on the target, red
			# self-flash on the caster.
			play_impact(target_pos, Color(0.55, 0.15, 0.2), true)
			_spawn_sprite_pulse("soft", caster_pos,
				Color(0.9, 0.2, 0.25, 0.7), 1.8, 0.5)
		_:
			play_impact(target_pos)

# ------------------------------------------------------------------
# Internals
# ------------------------------------------------------------------

func _spawn_sprite(tex_key: String, pos: Vector2, color: Color,
		size_scale: float, additive := true) -> Sprite2D:
	var texture := _texture(tex_key)
	if texture == null:
		return null
	var sprite := Sprite2D.new()
	sprite.texture = texture
	sprite.centered = true
	sprite.position = pos
	sprite.scale = Vector2.ONE * size_scale
	sprite.modulate = color
	sprite.z_index = FX_Z
	if additive and _add_material != null:
		sprite.material = _add_material
	add_child(sprite)
	return sprite

## Scale-pop + fade used by most one-shot sprites.
func _animate_pop(sprite: Sprite2D, life: float, grow: float) -> void:
	var tween := create_tween().set_parallel()
	tween.tween_property(sprite, "scale",
		sprite.scale * (1.0 + grow), life)
	tween.tween_property(sprite, "modulate:a", 0.0, life)
	sprite.create_tween().tween_callback(sprite.queue_free).set_delay(life)

## Soft expanding ring (heal pulse, drowsiness cloud).
func _spawn_sprite_pulse(tex_key: String, pos: Vector2, color: Color,
		size_scale: float, life: float) -> Sprite2D:
	var sprite := _spawn_sprite(tex_key, pos, color, size_scale * 0.5, false)
	if sprite == null:
		return null
	var tween := create_tween().set_parallel()
	tween.tween_property(sprite, "scale", Vector2.ONE * size_scale, life) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(sprite, "modulate:a", 0.0, life)
	sprite.create_tween().tween_callback(sprite.queue_free).set_delay(life)
	return sprite

func _spawn_shards(pos: Vector2, color: Color, count: int) -> void:
	for i in count:
		var shard := _spawn_sprite("shard", pos, color,
			randf_range(0.6, 1.1))
		if shard == null:
			return
		var dir := Vector2.RIGHT.rotated(randf_range(0.0, TAU))
		var dist := randf_range(14.0, 26.0)
		var tween := create_tween().set_parallel()
		tween.tween_property(shard, "position",
			pos + dir * dist, 0.3).set_trans(Tween.TRANS_QUAD)
		tween.tween_property(shard, "modulate:a", 0.0, 0.3)
		shard.create_tween().tween_callback(shard.queue_free).set_delay(0.32)

## Lobbed glob that arcs caster -> target, splats, then dies.
func _projectile(tex_key: String, from: Vector2, to: Vector2,
		color: Color, duration: float) -> void:
	var glob := _spawn_sprite(tex_key, from, color, 0.9)
	if glob == null:
		return
	var mid := (from + to) * 0.5 + Vector2(0.0, -18.0)
	var tween := create_tween()
	tween.tween_method(func(t: float) -> void:
		var a := from.lerp(mid, t)
		var b := mid.lerp(to, t)
		glob.position = a.lerp(b, t), 0.0, 1.0, duration)
	tween.tween_callback(func() -> void:
		play_impact(to, color, false)
		glob.queue_free())

func _spawn_float_text(pos: Vector2, caption: String,
		color: Color) -> FloatText:
	var text := FloatText.new()
	text.caption = caption
	text.tint = color
	text.position = pos
	text.z_index = FX_Z
	add_child(text)
	return text

# ------------------------------------------------------------------
# Procedural textures — white shapes tinted via modulate, generated
# once and cached for the session.
# ------------------------------------------------------------------

static func _texture(key: String) -> Texture2D:
	if _tex_cache.has(key):
		return _tex_cache[key]
	var image: Image = null
	match key:
		"slash":
			image = _make_slash()
		"impact":
			image = _make_impact()
		"soft":
			image = _make_soft()
		"splat":
			image = _make_splat()
		"shard":
			image = _make_shard()
	if image == null:
		return null
	var texture := ImageTexture.create_from_image(image)
	_tex_cache[key] = texture
	return texture

## 48x48 crescent arc opening toward +X.
static func _make_slash() -> Image:
	var size := 48
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size * 0.5, size * 0.5)
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5, y + 0.5) - c
			var r := d.length()
			var ang := absf(d.angle())
			# Arc band r in [15,21], opening +/- ~55 deg around +X.
			var band := 1.0 - clampf(absf(r - 18.0) / 3.0, 0.0, 1.0)
			var arc := 1.0 - clampf((ang - 0.95) / 0.35, 0.0, 1.0)
			var a := band * arc
			if a > 0.01:
				image.set_pixel(x, y, Color(1, 1, 1, a))
	return image

## 32x32 four-point sparkle.
static func _make_impact() -> Image:
	var size := 32
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size * 0.5 - 0.5, size * 0.5 - 0.5)
	for y in size:
		for x in size:
			var d := Vector2(x, y) - c
			var ax := absf(d.x)
			var ay := absf(d.y)
			var a := 0.0
			if (ax <= 1.6 and ay <= 11.0) or (ay <= 1.6 and ax <= 11.0):
				a = 1.0 - clampf((maxf(ax, ay) - 7.0) / 4.0, 0.0, 1.0)
			elif absf(ax - ay) <= 1.4 and ax + ay <= 14.0:
				a = 0.8 * (1.0 - (ax + ay) / 14.0)
			elif d.length() <= 3.5:
				a = 1.0
			if a > 0.01:
				image.set_pixel(x, y, Color(1, 1, 1, a))
	return image

## 32x32 radial soft blob.
static func _make_soft() -> Image:
	var size := 32
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size * 0.5 - 0.5, size * 0.5 - 0.5)
	for y in size:
		for x in size:
			var r := (Vector2(x, y) - c).length() / 15.0
			var a := clampf(1.0 - r, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			if a > 0.01:
				image.set_pixel(x, y, Color(1, 1, 1, a))
	return image

## 32x32 irregular blob (phlegm splat).
static func _make_splat() -> Image:
	var size := 32
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size * 0.5 - 0.5, size * 0.5 - 0.5)
	for y in size:
		for x in size:
			var d := Vector2(x, y) - c
			var r := d.length()
			var ang := d.angle()
			var edge := 10.5 + 1.8 * sin(ang * 5.0) + 1.2 * sin(ang * 11.0 + 1.7)
			var a := clampf((edge - r) / 2.5, 0.0, 1.0)
			if a > 0.01:
				image.set_pixel(x, y, Color(1, 1, 1, a))
	return image

## 8x8 diamond shard.
static func _make_shard() -> Image:
	var size := 8
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := Vector2(size * 0.5 - 0.5, size * 0.5 - 0.5)
	for y in size:
		for x in size:
			var d := Vector2(x, y) - c
			var a := clampf(3.2 - (absf(d.x) + absf(d.y)), 0.0, 1.0)
			if a > 0.01:
				image.set_pixel(x, y, Color(1, 1, 1, a))
	return image

## Rising outlined font text (drowsiness Z's etc.) — damage and
## heal numbers moved to the digit-sprite glyph groups.
class FloatText:
	extends Node2D
	var caption := ""
	var tint := Color.WHITE
	var age := 0.0
	var lifetime := 0.9
	var rise := 26.0
	var _delay := 0.0

	func set_delay(seconds: float) -> void:
		_delay = seconds
		age = -seconds

	func _process(delta: float) -> void:
		age += delta
		if age < 0.0:
			return
		position.y -= rise * delta
		queue_redraw()
		if age >= lifetime:
			queue_free()

	func _draw() -> void:
		if age < 0.0:
			return
		var font := ThemeDB.fallback_font
		var size := 15
		var w := font.get_string_size(caption,
			HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var alpha := clampf(1.0 - age / lifetime, 0.0, 1.0)
		var origin := Vector2(-w * 0.5, 0.0)
		for o in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1)]:
			draw_string(font, origin + o, caption,
				HORIZONTAL_ALIGNMENT_LEFT, -1, size,
				Color(0, 0, 0, alpha * 0.85))
		draw_string(font, origin, caption,
			HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(tint, alpha))
