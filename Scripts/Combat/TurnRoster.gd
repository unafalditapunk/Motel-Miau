class_name TurnRoster
extends VBoxContainer

## Turn-order roster (left edge): one ~46px row per LIVING combatant,
## ordered current-actor-first then session.turn_order, running from
## near the top down to just above the health orb (which owns the
## bottom-left corner). Each row is a flat dark framed box with a thin
## HP bar across the top and the combatant's portrait below it.
## Standalone widget owned by CombatUI.

const ROSTER_ROW := 46.0
const ROSTER_PORTRAIT := 34.0
const ROSTER_HP_H := 8.0
## Portrait crop: keeps only the TOP fraction of the sprite's
## opaque region — head + chest for 2-block-tall avatars/enemies,
## same zoom the slime busts already read at. Legs/feet are cut.
const ROSTER_CROP_TOP := 0.5
## Row backdrop: one 64x64 cell of the hotbar strip, stretched.
const TOOLBAR_TEX_PATH := "res://Assets/UI/Sprites/toolbar/toolbar.png"
const TOOLBAR_CELL_PX := 64.0

## Owner CombatUI — supplies the manager and the combatant node lookup.
var ui: CombatUI
## Parallel dicts {c, panel, hp} rebuilt when the ordered alive set
## changes; HP bars update per frame.
var rows: Array[Dictionary] = []

static var _strip_tex: Texture2D = null
static var _cell_tex: Texture2D = null
static var _portrait_crop_cache := {}

## Builds the container chrome. Called by CombatUI._build after the
## node is added to the tree; never relies on _ready so headless
## fixtures can construct it synchronously.
func build() -> void:
	anchor_left = 0.0
	anchor_right = 0.0
	anchor_top = 0.0
	anchor_bottom = 1.0
	offset_left = 6.0
	offset_right = 6.0 + ROSTER_ROW
	offset_top = 10.0
	# Ends at the orb's top edge (orb is HealthOrb.ORB_SIZE tall,
	# flush bottom).
	offset_bottom = -(HealthOrb.ORB_SIZE + 10.0)
	add_theme_constant_override("separation", 4)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

## Drops every row and resets the rebuild signature (fresh fight).
func clear() -> void:
	for row in rows:
		remove_child(row["panel"])
		(row["panel"] as Control).queue_free()
	rows.clear()
	set_meta(&"sig", "")

## Rebuilds the roster only when the ordered set of LIVING
## combatants changes (turn advance, death) — refresh() fires on
## every attack/move, so an id+alive signature gates the rebuild.
## HP bars themselves update per-frame in update_roster so damage
## doesn't need a rebuild.
func rebuild(session: CombatSession) -> void:
	var order: Array[Combatant] = []
	var sig_parts: Array[String] = []
	var n := session.turn_order.size()
	if session.state == CombatSession.State.ACTIVE \
			and session.turn_index >= 0 and n > 0:
		for i in n:
			var c := session.turn_order[(session.turn_index + i) % n]
			if c.is_alive():
				order.append(c)
				sig_parts.append(String(c.id))
	var sig := "|".join(sig_parts)
	if sig == get_meta(&"sig", "") and not rows.is_empty():
		return
	set_meta(&"sig", sig)
	for row in rows:
		remove_child(row["panel"])
		(row["panel"] as Control).queue_free()
	rows.clear()
	visible = not order.is_empty()
	var current := session.current_combatant()
	for c in order:
		var is_current := current != null and c.id == current.id
		var row := _make_row(c, is_current)
		add_child(row["panel"])
		rows.append(row)

## Per-frame roster upkeep: HP bar fraction/color and dead-row
## eviction (a defeat between refreshes still drops the row).
func update_roster() -> void:
	if rows.is_empty():
		return
	for row in rows:
		var c: Combatant = row["c"]
		if c == null or not is_instance_valid(c) or not c.is_alive():
			if ui.manager != null and ui.manager.session != null:
				rebuild(ui.manager.session)
			return
		var frac := clampf(float(c.hp) / float(maxi(c.max_hp, 1)),
			0.0, 1.0)
		var bar := row["hp"] as PixelHpBar
		if bar != null:
			bar.fraction = frac

## One toolbar cell (64x64 region of the strip) reused as the
## roster row backdrop — cached so every row shares the atlas.
func _cell_texture() -> Texture2D:
	if _cell_tex == null:
		if _strip_tex == null:
			if ResourceLoader.exists(TOOLBAR_TEX_PATH):
				_strip_tex = load(TOOLBAR_TEX_PATH) as Texture2D
		if _strip_tex != null:
			var atlas := AtlasTexture.new()
			atlas.atlas = _strip_tex
			atlas.region = Rect2(0.0, 0.0, TOOLBAR_CELL_PX, TOOLBAR_CELL_PX)
			_cell_tex = atlas
	return _cell_tex

## One roster row: framed box with a thin HP bar across the top
## and the combatant's live sprite frame below it. Missing art
## falls back to a tinted square + initial. Current actor gets a
## bright border and full brightness; the rest dim.
func _make_row(c: Combatant, is_current: bool) -> Dictionary:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(ROSTER_ROW, ROSTER_ROW)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var flat := StyleBoxFlat.new()
	flat.bg_color = Color(0.05, 0.05, 0.09, 0.88)
	flat.border_color = Color(0.85, 0.72, 0.45, 0.95) if is_current \
		else Color(0.45, 0.42, 0.34, 0.8)
	flat.set_border_width_all(1)
	flat.set_corner_radius_all(0)
	flat.anti_aliasing = false
	flat.content_margin_left = 0.0
	flat.content_margin_right = 0.0
	flat.content_margin_top = 0.0
	flat.content_margin_bottom = 0.0
	panel.add_theme_stylebox_override(&"panel", flat)
	PixelUi.nearest(panel)

	# Box art: the hotbar slot cell (toolbar.png) stretched over the
	# whole row — it replaces the flat chrome; the panel keeps only
	# its 1px current-actor highlight border. Falls back to the flat
	# panel alone when the strip is missing.
	var cell_tex := _cell_texture()
	if cell_tex != null:
		var bg := TextureRect.new()
		bg.texture = cell_tex
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bg.stretch_mode = TextureRect.STRETCH_SCALE
		bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(bg)

	var box := Control.new()
	box.custom_minimum_size = Vector2(
		ROSTER_ROW - 6.0, ROSTER_ROW - 6.0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.modulate = Color.WHITE if is_current else Color(1, 1, 1, 0.6)
	panel.add_child(box)

	# HP bar: chunked pixel-art bar pinned to the top edge inside
	# the frame; fraction set on build, then updated per-frame.
	var frac := clampf(float(c.hp) / float(maxi(c.max_hp, 1)),
		0.0, 1.0)
	var hp_bar := PixelHpBar.new()
	hp_bar.anchor_left = 0.0
	hp_bar.anchor_right = 1.0
	hp_bar.offset_left = 1.0
	hp_bar.offset_right = -1.0
	hp_bar.offset_top = 1.0
	hp_bar.offset_bottom = 1.0 + ROSTER_HP_H
	hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_bar.fraction = frac
	box.add_child(hp_bar)

	# Portrait: the combatant's live sprite frame centered in the
	# box; tinted square + initial when no art is available.
	var tex := _portrait_texture(c)
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.anchor_left = 0.5
		pic.anchor_right = 0.5
		pic.anchor_top = 0.5
		pic.anchor_bottom = 0.5
		pic.offset_left = -ROSTER_PORTRAIT * 0.5
		pic.offset_top = -ROSTER_PORTRAIT * 0.5 + 3.0
		pic.offset_right = ROSTER_PORTRAIT * 0.5
		pic.offset_bottom = ROSTER_PORTRAIT * 0.5 + 3.0
		box.add_child(pic)
	else:
		var hue := float(posmod(int(c.id.hash()), 360)) / 360.0
		var swatch := ColorRect.new()
		swatch.color = Color.from_hsv(hue, 0.55, 0.85)
		swatch.anchor_left = 0.5
		swatch.anchor_right = 0.5
		swatch.anchor_top = 0.5
		swatch.anchor_bottom = 0.5
		swatch.offset_left = -ROSTER_PORTRAIT * 0.5
		swatch.offset_top = -ROSTER_PORTRAIT * 0.5 + 3.0
		swatch.offset_right = ROSTER_PORTRAIT * 0.5
		swatch.offset_bottom = ROSTER_PORTRAIT * 0.5 + 3.0
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(swatch)
		var letter := Label.new()
		letter.text = c.display_name.left(1).to_upper()
		letter.set_anchors_preset(Control.PRESET_FULL_RECT)
		letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		letter.offset_top = 3.0
		letter.mouse_filter = Control.MOUSE_FILTER_IGNORE
		letter.add_theme_color_override(&"font_outline_color",
			Color(0.0, 0.0, 0.0, 0.9))
		letter.add_theme_constant_override(&"outline_size", 3)
		PixelUi.style_label(letter, PixelUi.TEXT_COLOR, 14, true)
		box.add_child(letter)

	# Highlight frame above the box art — the panel's own border sits
	# under the stretched cell texture, so the current-actor ring is
	# redrawn on top.
	var frame := Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var frame_style := StyleBoxFlat.new()
	frame_style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	frame_style.border_color = Color(0.85, 0.72, 0.45, 0.95) if is_current \
		else Color(0.45, 0.42, 0.34, 0.8)
	frame_style.set_border_width_all(1)
	frame_style.set_corner_radius_all(0)
	frame_style.anti_aliasing = false
	frame.add_theme_stylebox_override(&"panel", frame_style)
	PixelUi.nearest(frame)
	box.add_child(frame)

	return {"c": c, "panel": panel, "hp": hp_bar}

## Head+chest crop for roster portraits: keeps the top
## ROSTER_CROP_TOP fraction of the sprite's opaque region so tall
## avatars/enemies read as a bust at the same zoom the slime
## portraits already had. Cached per source texture (the cache
## holds the source ref, so keys can't recycle).
func _portrait_crop(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	if _portrait_crop_cache.has(tex):
		return _portrait_crop_cache[tex]
	var out := TextureCropUtil.portrait_crop(tex, ROSTER_CROP_TOP)
	_portrait_crop_cache[tex] = out
	return out

## Portrait texture for a combatant's roster row: the south-west
## idle frame from the player avatar or the foe's CombatEnemy,
## cropped to head+chest by _portrait_crop.
func _portrait_texture(c: Combatant) -> Texture2D:
	var manager := ui.manager
	if manager == null:
		return null
	if c.id == CombatManager.PLAYER_ID:
		if manager.player != null and is_instance_valid(manager.player):
			var tex := manager.player.portrait_texture()
			# Avatar-sized (2-block) sprites get the head+chest
			# crop; anything shorter keeps the full-body zoom.
			if int(round(manager.player.height_units)) >= 2:
				return _portrait_crop(tex)
			return tex
		return null
	var foe := manager._combatant_node(c.id)
	if foe != null and is_instance_valid(foe) and foe is CombatEnemy:
		var f := foe as CombatEnemy
		var tex := f.portrait_texture()
		return _portrait_crop(tex) if f.blocks_tall >= 2 else tex
	return null
