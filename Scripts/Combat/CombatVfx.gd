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
## Battle-intro drop: how far above the cell the sprite starts and
## how long the fall takes.
const DROP_HEIGHT := 64.0
const DROP_SECONDS := 0.32

var _add_material: CanvasItemMaterial
## In-flight battle-intro drop tweens keyed by actor instance id —
## cancelled via cancel_drop() when the actor starts walking so the
## walk animation owns the position uncontested.
var _drop_tweens := {}

static var _tex_cache := {}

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
## Skips silently when the actor is gone.
func play_lunge(actor: Node2D, toward: Vector2, strength := 1.0) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	var origin := actor.position
	var dir := toward - origin
	if dir.length() < 1.0:
		return
	dir = dir.normalized() * 13.0 * strength
	var tween := create_tween()
	tween.tween_property(actor, "position", origin + dir, 0.09) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(actor, "position", origin, 0.14) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)

## Rising "-N" combat text.
func spawn_damage_number(pos: Vector2, amount: int, color: Color) -> void:
	_spawn_float_text(pos + Vector2(0.0, -36.0), "-%d" % amount, color)

## Rising "+N" for heals (Esperanza turns).
func spawn_heal_number(pos: Vector2, amount: int) -> void:
	_spawn_float_text(pos + Vector2(0.0, -36.0), "+%d" % amount,
		Color(0.5, 1.0, 0.6))
	_spawn_sprite_pulse("soft", pos, Color(0.5, 1.0, 0.6, 0.7), 1.6, 0.5)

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
func play_drop_in(actor: Node2D) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	var ground := actor.position
	actor.position = ground + Vector2(0.0, -DROP_HEIGHT)
	var actor_id := actor.get_instance_id()
	var tween := actor.create_tween()
	_drop_tweens[actor_id] = tween
	tween.finished.connect(func() -> void: _drop_tweens.erase(actor_id))
	tween.tween_property(actor, "position", ground, DROP_SECONDS) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_callback(func() -> void:
		_spawn_sprite_pulse("soft", ground,
			Color(0.85, 0.8, 0.7, 0.6), 1.2, 0.35))

## Kills an in-flight drop tween so a walk/move animation can own the
## actor's position. Called by CombatManager on combatant_moved.
func cancel_drop(actor: Node2D) -> void:
	if actor == null or not is_instance_valid(actor):
		return
	var actor_id := actor.get_instance_id()
	var tween: Variant = _drop_tweens.get(actor_id)
	if tween is Tween and (tween as Tween).is_valid():
		(tween as Tween).kill()
	_drop_tweens.erase(actor_id)

## Ability-specific flourish on top of the generic hit feedback.
## `caster`/`target` are the actor nodes for lunges; positions are
## canvas coords.
func play_ability(ability_id: StringName, caster_pos: Vector2,
		target_pos: Vector2, caster: Node2D, _target: Node2D) -> void:
	match ability_id:
		&"frenzy":
			# Desenfreno: bigger crimson swing + harder lunge.
			var angle := (target_pos - caster_pos).angle()
			play_slash(caster_pos + (target_pos - caster_pos) * 0.4,
				angle, Color(1.0, 0.35, 0.3), 1.5)
			play_lunge(caster, target_pos, 1.6)
		&"putrid_phlegm":
			# Gargaja pútrida: green glob arcs caster -> target.
			_projectile("splat", caster_pos, target_pos,
				Color(0.45, 0.9, 0.35), 0.32)
		&"drowsiness":
			# Somnolencia: staggered Z's + cool pulse on the caster.
			for i in 3:
				var z := _spawn_float_text(caster_pos + Vector2(6.0, -34.0),
					"Z", Color(0.6, 0.75, 1.0))
				if z != null:
					z.set_delay(i * 0.3)
					z.lifetime = 1.1 - i * 0.15
			_spawn_sprite_pulse("soft", caster_pos,
				Color(0.55, 0.7, 1.0, 0.55), 2.0, 0.6)
		&"little_sacrifice":
			# Pequeño sacrificio: dark burst on the target, red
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

## Rising outlined combat text (damage numbers, heal, Z's).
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
