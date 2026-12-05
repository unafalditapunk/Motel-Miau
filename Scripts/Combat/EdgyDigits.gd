class_name EdgyDigits
extends RefCounted

## Edgy number sprites (48x48) for the corner-widget readouts: HP
## percent over the orb, seconds-left over the hourglass. Shared by
## HealthOrb and Hourglass so both widgets build identical glyph
## rows with one texture cache.

const EDGY_DIR := "res://Assets/UI/Sprites/edgy numbers/"
const EDGY_DIGIT_SIZE := 26.0
const EDGY_ROW_GAP := 6.0

static var _tex_cache: Dictionary = {}

static func texture(sprite: String) -> Texture2D:
	if _tex_cache.has(sprite):
		return _tex_cache[sprite]
	var tex: Texture2D = null
	var path := EDGY_DIR + sprite + ".png"
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_tex_cache[sprite] = tex
	return tex

static func tex_rect(sprite: String) -> TextureRect:
	var glyph := TextureRect.new()
	glyph.texture = texture(sprite)
	glyph.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glyph.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	glyph.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return glyph

## One glyph = dark shadow copy +2px down-right behind the tinted
## sprite, so the digits stay readable over busy floors.
static func rect(sprite: String, tint: Color) -> Control:
	var holder := Control.new()
	var side := EDGY_DIGIT_SIZE - 1.0
	holder.custom_minimum_size = Vector2(side, side)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shadow := tex_rect(sprite)
	shadow.modulate = Color(0.0, 0.0, 0.0, 0.65)
	shadow.position = Vector2(2.0, 2.0)
	shadow.size = Vector2(EDGY_DIGIT_SIZE, EDGY_DIGIT_SIZE)
	holder.add_child(shadow)
	var main := tex_rect(sprite)
	main.modulate = tint
	main.size = Vector2(EDGY_DIGIT_SIZE, EDGY_DIGIT_SIZE)
	holder.add_child(main)
	return holder

## Corner-widget digit row: a centered HBox of edgy-number sprites
## parked just above the widget's top edge. Child of the widget so
## it inherits visibility; rebuilt only when the text/sign changes.
static func make_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", 0)
	row.anchor_left = 0.0
	row.anchor_right = 1.0
	row.anchor_top = 0.0
	row.anchor_bottom = 0.0
	row.offset_top = -EDGY_DIGIT_SIZE - EDGY_ROW_GAP
	row.offset_bottom = -EDGY_ROW_GAP
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.visible = false
	return row

static func set_row(row: HBoxContainer, text: String,
		sign_sprite: String, tint: Color) -> void:
	if row == null:
		return
	var sig := text + "|" + sign_sprite + "|" + str(tint)
	if row.get_meta(&"sig", "") == sig:
		return
	row.set_meta(&"sig", sig)
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()
	if text == "" and sign_sprite == "":
		row.visible = false
		return
	row.visible = true
	for i in text.length():
		var glyph := rect("number_" + text[i], tint)
		row.add_child(glyph)
	if sign_sprite != "":
		row.add_child(rect(sign_sprite, tint))
