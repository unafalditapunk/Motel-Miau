class_name Hourglass
extends Control

## Turn-timer hourglass (bottom-right corner): tile000 = full clock …
## tile015 = empty. Frame + edgy-number readout track the player's
## remaining turn seconds (CombatManager.TURN_TIME_SECONDS per turn).
## Standalone widget owned by CombatUI; the per-frame update is
## driven by CombatUI._process.

const HG_DIR := "res://Assets/UI/Sprites/hourglass/"
const HG_FRAMES := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
const HG_SIZE := 88.0
## Hourglass reset clip (animations/Resetting): played once each time
## the player's turn ends, then the LAST frame holds until the next
## player turn. Frames are NOT cropped — their opaque bounds differ
## per frame and cropping would jitter the sprite.
const HG_RESET_DIR := "res://Assets/UI/Sprites/hourglass/animations/Resetting/"
const HG_RESET_FPS := 24.0
const HG_DIGIT_TINT := Color(0.85, 0.66, 0.40)

var tex: TextureRect
## Crossfade partner for tex: the countdown blends between the two
## nearest frames each frame instead of snapping.
var tex_b: TextureRect
var time_label: Label
var digits: HBoxContainer
var textures: Array[Texture2D] = []
var frame := -1
var pair := Vector2i(-1, -1)
var seconds := -1
## Reset-clip playback state: reset_seen tracks the manager's
## turn_reset_count so each player-turn end triggers exactly one
## play-through; reset_frame >= 0 means the clip owns the texture
## (last frame holds through enemy turns).
var reset_textures: Array[Texture2D] = []
var reset_seen := -1
var reset_frame := -1
var reset_t := 0.0
var was_active := false

## Builds the widget chrome. Called by CombatUI._build after the node
## is added to the tree; never relies on _ready so headless fixtures
## can construct it synchronously.
func build() -> void:
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = -HG_SIZE
	offset_right = 0.0
	offset_top = -HG_SIZE
	offset_bottom = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	tex = TextureRect.new()
	tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tex)

	tex_b = TextureRect.new()
	tex_b.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex_b.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_b.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex_b.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex_b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tex_b.visible = false
	add_child(tex_b)

	time_label = Label.new()
	time_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	time_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	time_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	time_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	time_label.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.9))
	time_label.add_theme_constant_override(&"outline_size", 4)
	PixelUi.style_label(time_label, PixelUi.TEXT_COLOR, 10, true)
	time_label.visible = false
	add_child(time_label)
	digits = EdgyDigits.make_row()
	add_child(digits)

## Per-frame hourglass refresh. Three states:
##  - player turn: countdown frames (tile000 full … tile015 empty)
##    + seconds-left number;
##  - turn just ended: the Resetting clip plays once, then its LAST
##    frame holds through the enemy turns;
##  - next player turn: countdown resumes.
## The widget stays visible for the whole encounter — it only hides
## outside combat.
func update(delta: float, manager: CombatManager) -> void:
	var in_combat := manager != null and manager.session != null \
		and manager.session.state == CombatSession.State.ACTIVE
	if not in_combat:
		visible = false
		was_active = false
		reset_frame = -1
		return
	if not was_active:
		# Entering an encounter: sync the reset baseline so a count
		# carried over from a previous fight doesn't replay the clip.
		was_active = true
		reset_seen = manager.turn_reset_count
		reset_frame = -1
		pair = Vector2i(-1, -1)
	visible = true
	# A player-turn end triggers exactly one reset play-through.
	if manager.turn_reset_count != reset_seen:
		reset_seen = manager.turn_reset_count
		reset_frame = 0
		reset_t = 0.0
		reset_textures.clear()
		var ri := 0
		while ResourceLoader.exists(
				HG_RESET_DIR + "tile%03d.png" % ri):
			var raw := load(HG_RESET_DIR + "tile%03d.png" % ri) \
				as Texture2D
			if raw != null:
				reset_textures.append(raw)
			ri += 1
		time_label.text = ""
		EdgyDigits.set_row(digits, "", "", HG_DIGIT_TINT)
		if not reset_textures.is_empty():
			tex.texture = reset_textures[0]
			tex_b.visible = false
	if reset_frame >= 0:
		if reset_textures.is_empty():
			reset_frame = -1
		else:
			reset_t += delta
			var f := mini(int(reset_t * HG_RESET_FPS),
				reset_textures.size() - 1)
			if f != reset_frame:
				reset_frame = f
				tex.texture = reset_textures[f]
			# Reset frames are squarer art (48x48) than the cropped
			# static tiles (52x63) — a square control lets them fill
			# at the same on-screen height instead of letterboxing.
			offset_left = -HG_SIZE
			if manager.player_turn_active():
				# Next player turn began — hand back to the countdown.
				reset_frame = -1
				frame = -1
				pair = Vector2i(-1, -1)
				seconds = -1
			else:
				# Enemy turns: play through, then hold the last frame.
				if f >= reset_textures.size() - 1:
					time_label.text = "00"
					EdgyDigits.set_row(digits, "00", "",
						HG_DIGIT_TINT)
				return
	if textures.is_empty():
		for i in HG_FRAMES:
			var loaded := _load_cropped_frame(HG_DIR, i)
			if loaded != null:
				textures.append(loaded)
	if textures.is_empty():
		return
	var ts := textures[0].get_size()
	if ts.y > 0:
		offset_left = -snappedf(HG_SIZE * ts.x / ts.y, 0.5)
	var total := CombatManager.TURN_TIME_SECONDS
	var left := clampf(manager.turn_time_left, 0.0, total)
	# Smooth countdown: pos is the FRACTIONAL frame index — tex
	# holds the floor frame and tex_b crossfades the next one in
	# on top, so the sand drains continuously instead of stepping.
	var pos := (1.0 - left / total) * float(textures.size() - 1)
	var i0 := clampi(int(floor(pos)), 0, textures.size() - 1)
	var i1 := mini(i0 + 1, textures.size() - 1)
	var frac := clampf(pos - float(i0), 0.0, 1.0)
	var new_pair := Vector2i(i0, i1)
	if new_pair != pair:
		pair = new_pair
		tex.texture = textures[i0]
		tex_b.texture = textures[i1]
		frame = i0
	tex_b.visible = i1 != i0 and frac > 0.001
	if tex_b.visible:
		tex_b.modulate.a = frac
	var secs := int(ceil(left))
	if secs != seconds:
		seconds = secs
		var label := "%02d" % secs
		time_label.text = label
		EdgyDigits.set_row(digits, label, "", HG_DIGIT_TINT)

## Loads one UI frame cropped to its opaque pixels — the source tiles
## carry a few px of transparent padding that would otherwise show as
## a gap between the art and the screen edge.
func _load_cropped_frame(dir: String, index: int) -> Texture2D:
	var src := load(dir + "tile%03d.png" % index) as Texture2D
	if src == null:
		return null
	return TextureCropUtil.opaque_texture(src)
