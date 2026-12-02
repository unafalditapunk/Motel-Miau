class_name PixelUi
extends RefCounted

## Shared styling helpers for the building UI. Everything is generated
## in code so the interface needs no external theme assets.

const PANEL_BG := Color(0.09, 0.08, 0.15, 0.94)
const PANEL_BORDER := Color(0.85, 0.72, 0.45, 0.9)
const BUTTON_BG := Color(0.16, 0.14, 0.24, 0.95)
const BUTTON_BORDER := Color(0.55, 0.48, 0.35, 0.9)
const BUTTON_PRESSED_BG := Color(0.85, 0.62, 0.30, 0.95)
const TEXT_COLOR := Color(0.95, 0.92, 0.85)
const TEXT_DIM := Color(0.95, 0.92, 0.85, 0.55)

const PLACEHOLDER_SIZE := 16

# ------------------------------------------------------------------
# Fonts — two families, both OPTIONAL (files may not exist yet):
#   PixelifySans-* = functional UI font (labels, buttons)
#   Jacquard12-*   = branding/display font (titles only, opt-in via
#                    style_title — never body text or buttons)
# Everything falls back to the theme default when a file is absent.
# ------------------------------------------------------------------
const FONT_DIR := "res://Assets/UI/Fonts/"
static var _fonts_scanned := false
static var _ui_font_path := ""
static var _title_font_path := ""
static var _ui_font: Font = null
static var _title_font: Font = null

static func _scan_fonts() -> void:
	if _fonts_scanned:
		return
	_fonts_scanned = true
	var dir := DirAccess.open(FONT_DIR)
	if dir == null:
		return
	for file_name in dir.get_files():
		var lower := file_name.to_lower()
		if not (lower.ends_with(".ttf") or lower.ends_with(".otf")):
			continue
		if _ui_font_path == "" and lower.begins_with("pixelifysans"):
			_ui_font_path = FONT_DIR + file_name
		elif _title_font_path == "" and lower.begins_with("jacquard"):
			_title_font_path = FONT_DIR + file_name

## Functional UI font, or null when no PixelifySans file exists —
## callers fall back to the theme default in that case.
static func ui_font() -> Font:
	_scan_fonts()
	if _ui_font == null and _ui_font_path != "":
		_ui_font = load(_ui_font_path) as Font
	return _ui_font

## Branding/display font for titles and headers, or null. Panels
## opt in via style_title(); body text keeps ui_font().
static func title_font() -> Font:
	_scan_fonts()
	if _title_font == null and _title_font_path != "":
		_title_font = load(_title_font_path) as Font
	return _title_font

static func make_panel_stylebox(bg := PANEL_BG, border := PANEL_BORDER, border_width := 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 6.0
	style.content_margin_right = 6.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	return style

static func style_panel(container: PanelContainer, bg := PANEL_BG, border := PANEL_BORDER) -> void:
	# The magic-wood 9-patch is the default panel chrome; the flat
	# stylebox survives only as the missing-art fallback (and keeps
	# honoring custom bg/border there — the texture can't be tinted).
	# Content padding stays at the old 6px so existing layouts don't
	# shift.
	var style := panel_9patch_style(PANEL_9PATCH_MARGIN, 6.0)
	if style is StyleBoxTexture:
		container.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		container.add_theme_stylebox_override(&"panel", style)
	else:
		container.add_theme_stylebox_override(&"panel", make_panel_stylebox(bg, border))

# ------------------------------------------------------------------
# 9-patch panel texture — the standard for future panels.
# ------------------------------------------------------------------
const PANEL_9PATCH_TEX := "res://Assets/UI/Sprites/panels/panel_magic_wood_9patch.png"
## Corner ornament on the 48x48 source measures ~10px (flat interior
## starts ~6px in, corner detail reaches ~10px); 12 leaves a 2px
## flat buffer so no ornament pixel ever lands in the stretch zone.
const PANEL_9PATCH_MARGIN := 12.0
static var _panel_9patch_tex: Texture2D = null
static var _panel_9patch_scanned := false

## Shared 9-patch panel StyleBox. Returns a StyleBox (StyleBoxTexture
## when the PNG exists, StyleBoxFlat fallback when it doesn't) so
## headless/missing-art runs keep the old flat panel instead of
## breaking. Default content margins are margin+4 (a little inner
## padding so text never touches the wooden frame); pass content_pad
## >= 0 to pin an exact padding — compact panels tuned for the old
## 6px flat stylebox should pass 6.0.
static func panel_9patch_style(margin := PANEL_9PATCH_MARGIN,
		content_pad := -1.0) -> StyleBox:
	if not _panel_9patch_scanned:
		_panel_9patch_scanned = true
		_panel_9patch_tex = load(PANEL_9PATCH_TEX) as Texture2D
	if _panel_9patch_tex == null:
		return make_panel_stylebox()
	var style := StyleBoxTexture.new()
	style.texture = _panel_9patch_tex
	style.texture_margin_left = margin
	style.texture_margin_right = margin
	style.texture_margin_top = margin
	style.texture_margin_bottom = margin
	var content := content_pad if content_pad >= 0.0 else margin + 4.0
	style.content_margin_left = content
	style.content_margin_right = content
	style.content_margin_top = content
	style.content_margin_bottom = content
	return style

# ------------------------------------------------------------------
# 9-patch button texture — same scheme as the panel chrome but with a
# deeper ornament (~16px reach on the 48x48 source), so the margin is
# bigger. StyleBoxTexture can't tint, so each state gets a cached
# multiply-tinted ImageTexture copy instead of a flat StyleBoxFlat.
# ------------------------------------------------------------------
const BUTTON_9PATCH_TEX := "res://Assets/UI/Sprites/panels/panel_magic_light_wood_9patch.png"
const BUTTON_9PATCH_MARGIN := 16.0
static var _button_9patch_scanned := false
static var _button_9patch_base: Image = null
static var _button_states := {}

## Tinted copy of the button texture for one visual state. `tint` is a
## multiply color (hover brightens, pressed warms/darkens, disabled
## fades via alpha). Cached — generated once per state.
static func _button_state_texture(state: StringName) -> Texture2D:
	if _button_states.has(state):
		return _button_states[state]
	var tint := Color.WHITE
	var alpha := 1.0
	match state:
		&"hover":
			tint = Color(1.15, 1.15, 1.15)
		&"pressed":
			tint = Color(1.45, 0.8, 0.45)
		&"hover_pressed":
			tint = Color(1.3, 0.7, 0.4)
		&"disabled":
			alpha = 0.4
	var img := _button_9patch_base.duplicate() as Image
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			c.r = clampf(c.r * tint.r, 0.0, 1.0)
			c.g = clampf(c.g * tint.g, 0.0, 1.0)
			c.b = clampf(c.b * tint.b, 0.0, 1.0)
			c.a *= alpha
			img.set_pixel(x, y, c)
	var tex := ImageTexture.create_from_image(img)
	_button_states[state] = tex
	return tex

static func _button_state_stylebox(state: StringName) -> StyleBox:
	var style := StyleBoxTexture.new()
	style.texture = _button_state_texture(state)
	style.texture_margin_left = BUTTON_9PATCH_MARGIN
	style.texture_margin_right = BUTTON_9PATCH_MARGIN
	style.texture_margin_top = BUTTON_9PATCH_MARGIN
	style.texture_margin_bottom = BUTTON_9PATCH_MARGIN
	style.content_margin_left = 6.0
	style.content_margin_right = 6.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 3.0
	return style

static func style_button(button: Button, small_font := false) -> void:
	if not _button_9patch_scanned:
		_button_9patch_scanned = true
		var tex := load(BUTTON_9PATCH_TEX) as Texture2D
		if tex != null:
			_button_9patch_base = tex.get_image()
	if _button_9patch_base != null:
		button.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		button.add_theme_stylebox_override(&"normal", _button_state_stylebox(&"normal"))
		button.add_theme_stylebox_override(&"hover", _button_state_stylebox(&"hover"))
		button.add_theme_stylebox_override(&"pressed", _button_state_stylebox(&"pressed"))
		button.add_theme_stylebox_override(&"hover_pressed", _button_state_stylebox(&"hover_pressed"))
		button.add_theme_stylebox_override(&"disabled", _button_state_stylebox(&"disabled"))
	else:
		button.add_theme_stylebox_override(&"normal", make_button_stylebox(BUTTON_BG, BUTTON_BORDER))
		button.add_theme_stylebox_override(&"hover", make_button_stylebox(BUTTON_BG.lightened(0.12), BUTTON_BORDER))
		button.add_theme_stylebox_override(&"pressed", make_button_stylebox(BUTTON_PRESSED_BG, BUTTON_BORDER))
		button.add_theme_stylebox_override(&"hover_pressed", make_button_stylebox(BUTTON_PRESSED_BG.lightened(0.1), BUTTON_BORDER))
		button.add_theme_stylebox_override(&"disabled", make_button_stylebox(Color(BUTTON_BG, 0.4), BUTTON_BORDER))
	button.add_theme_color_override(&"font_color", TEXT_COLOR)
	button.add_theme_color_override(&"font_hover_color", TEXT_COLOR)
	button.add_theme_color_override(&"font_pressed_color", Color(0.15, 0.12, 0.08))
	button.add_theme_color_override(&"font_disabled_color", TEXT_DIM)
	button.add_theme_constant_override(&"h_separation", 4)
	var font := ui_font()
	if font != null:
		button.add_theme_font_override(&"font", font)
	if small_font:
		button.add_theme_font_size_override(&"font_size", 10)

static func make_button_stylebox(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 6.0
	style.content_margin_right = 6.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 3.0
	return style

static func style_label(label: Label, color := TEXT_COLOR, font_size := 10, centered := false) -> void:
	label.add_theme_color_override(&"font_color", color)
	label.add_theme_font_size_override(&"font_size", font_size)
	var font := ui_font()
	if font != null:
		label.add_theme_font_override(&"font", font)
	if centered:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

## Branding/title label: Jacquard12 when present, else the functional
## font. For headers, floor/room titles, and end screens ONLY —
## never body text, tooltips, or buttons.
static func style_title(label: Label, color := TEXT_COLOR, font_size := 16,
		centered := true) -> void:
	style_label(label, color, font_size, centered)
	var font := title_font()
	if font != null:
		label.add_theme_font_override(&"font", font)

## Applies the functional font to text controls that don't go
## through style_label/style_button (LineEdit etc.). No-op when the
## font file is absent.
static func apply_font(control: Control) -> void:
	var font := ui_font()
	if font != null:
		control.add_theme_font_override(&"font", font)

## Deterministic placeholder icon used until final UI artwork exists.
## Returns a 16x16 pixel-art-style swatch tinted per definition.
static func placeholder_icon(object_id: StringName) -> ImageTexture:
	var hue := float(posmod(int(object_id.hash()), 360)) / 360.0
	var base := Color.from_hsv(hue, 0.55, 0.85)
	var dark := base.darkened(0.4)
	var light := base.lightened(0.25)
	var image := Image.create(PLACEHOLDER_SIZE, PLACEHOLDER_SIZE, false, Image.FORMAT_RGBA8)
	image.fill(base)
	# 1px darker border
	for x in PLACEHOLDER_SIZE:
		image.set_pixel(x, 0, dark)
		image.set_pixel(x, PLACEHOLDER_SIZE - 1, dark)
	for y in PLACEHOLDER_SIZE:
		image.set_pixel(0, y, dark)
		image.set_pixel(PLACEHOLDER_SIZE - 1, y, dark)
	# simple inner glyph: lighter top-left block, dark bottom-right block
	for y in range(4, 9):
		for x in range(4, 9):
			image.set_pixel(x, y, light if x + y < 12 else dark)
	return ImageTexture.create_from_image(image)

static func nearest(control: CanvasItem) -> void:
	control.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
