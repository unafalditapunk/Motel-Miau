class_name HealthOrb
extends Control

## Health orb (bottom-left corner): tile000 = full HP … tile014 =
## near-dead. The pack ships no tile013, so ORB_FRAMES lists the 14
## real files; the frame is picked proportionally to hp/max_hp.
## Clicking the orb flips its edgy-number readout between raw HP and
## HP percent. Standalone widget owned by CombatUI.

const ORB_DIR := "res://Assets/UI/Sprites/health orb/"
const ORB_FRAMES := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14]
const ORB_SIZE := 88.0
const ORB_MARGIN := 0.0
const ORB_DIGIT_TINT := Color(0.80, 0.28, 0.22)

var tex: TextureRect
var hp_label: Label
var digits: HBoxContainer
var textures: Array[Texture2D] = []
var show_percent := false
var hp_val := 0
var hp_max := 1

## Builds the widget chrome. Called by CombatUI._build after the node
## is added to the tree; never relies on _ready so headless fixtures
## can construct it synchronously.
func build() -> void:
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = ORB_MARGIN
	offset_top = -ORB_SIZE - ORB_MARGIN
	offset_right = ORB_MARGIN + ORB_SIZE
	offset_bottom = -ORB_MARGIN
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	gui_input.connect(_on_gui_input)

	tex = TextureRect.new()
	tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tex)

	hp_label = Label.new()
	hp_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hp_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hp_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_label.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.9))
	hp_label.add_theme_constant_override(&"outline_size", 4)
	PixelUi.style_label(hp_label, PixelUi.TEXT_COLOR, 10, true)
	hp_label.visible = false
	add_child(hp_label)
	digits = EdgyDigits.make_row()
	add_child(digits)

## Points the orb at the frame matching hp/max_hp (full = tile000,
## empty = tile014) and stamps the numeric readout in the center.
## Textures load lazily on first combat refresh.
func set_orb(hp: int, max_hp: int) -> void:
	if tex == null:
		return
	if textures.is_empty():
		for i in ORB_FRAMES:
			var loaded := _load_cropped_frame(ORB_DIR, i)
			if loaded != null:
				textures.append(loaded)
	if textures.is_empty():
		return
	# The art's opaque region is taller than wide — size the control
	# to the texture aspect so KEEP_ASPECT_CENTERED fills it flush
	# instead of letterboxing inside a square box.
	var ts := textures[0].get_size()
	if ts.y > 0:
		offset_right = ORB_MARGIN + snappedf(
			ORB_SIZE * ts.x / ts.y, 0.5)
	var ratio := clampf(float(hp) / float(maxi(max_hp, 1)), 0.0, 1.0)
	var idx := clampi(roundi((1.0 - ratio) * (textures.size() - 1)),
		0, textures.size() - 1)
	tex.texture = textures[idx]
	hp_label.text = "%d/%d" % [hp, maxi(max_hp, 1)]
	hp_val = hp
	hp_max = maxi(max_hp, 1)
	if show_percent:
		var pct := int(round(ratio * 100.0))
		EdgyDigits.set_row(digits, str(pct), "sign_per_cent",
			ORB_DIGIT_TINT)
	else:
		EdgyDigits.set_row(digits, str(hp), "", ORB_DIGIT_TINT)

## Clicking the orb flips its digit readout between raw HP and
## HP percent — same sprites, percent adds the % sign.
func _on_gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed \
			or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	show_percent = not show_percent
	set_orb(hp_val, hp_max)

## Loads one UI frame cropped to its opaque pixels — the source tiles
## carry a few px of transparent padding that would otherwise show as
## a gap between the art and the screen edge. Goes through
## load()/get_image() (not Image.load_from_file) so it survives export.
func _load_cropped_frame(dir: String, index: int) -> Texture2D:
	var src := load(dir + "tile%03d.png" % index) as Texture2D
	if src == null:
		return null
	return TextureCropUtil.opaque_texture(src)
