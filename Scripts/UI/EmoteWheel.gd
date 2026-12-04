class_name EmoteWheel
extends CanvasLayer

## Emote picker + speech bubble. `|` (backslash key) toggles a small
## radial wheel anchored above the local player's head; clicking an
## emote (or pressing 1-6) pops a speech-bubble card above the
## avatar's top-right that tracks the player and fades out.
##
## The bubble is cosmetic and LOCAL only — remote avatars don't see
## it yet (no net sync). The wheel is transient: it never joins the
## modal guard lists, but it refuses to open while a real modal
## (combat, floor panel, chat, chest loot, ...) owns the screen.
## any_open() exists for future guard lists.

const LAYER_INDEX := 64
const TOGGLE_KEY := KEY_BACKSLASH
const PIPE_UNICODE := 124  # '|'

const EMOTE_DIR := "res://Assets/UI/Sprites/emotes/"
const EMOTES: Array[String] = [
	"make_y2k_fun_creepy_horror_var.png",
	"make_y2k_fun_creepy_horror_var_2.png",
	"make_y2k_fun_creepy_horror_var_3.png",
	"make_y2k_fun_retro_isometric_e.png",
	"make_y2k_fun_retro_isometric_e_2.png",
	"make_y2k_fun_retro_isometric_e_3.png",
]

const WHEEL_SLOT := 54.0
const WHEEL_RADIUS := 66.0
const WHEEL_CENTER_LIFT := 64.0   # wheel center floats this far above the avatar's feet
const VIEW_MARGIN := 96.0         # keep the wheel inside the viewport

const BUBBLE_SIZE := 64.0  # native PNG size; zoom scales on top
const BUBBLE_SECONDS := 3.5
const BUBBLE_FADE := 0.4
## Bubble anchor = avatar feet + this offset (top-right of the head).
## Tune these two numbers to move the card.
const BUBBLE_OFFSET := Vector2(14.0, -122.0)

var _root: Control
var _wheel: Control
var _catcher: ColorRect
var _bubble: TextureRect
var _bubble_timer := 0.0
var _bubble_fading := false
var _player: Node2D = null
var _fade_tween: Tween = null
var _zoom := 1.0

static func any_open(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"emote_wheels"):
		var wheel := node as EmoteWheel
		if wheel != null and wheel._wheel != null and wheel._wheel.visible:
			return true
	return false

func _ready() -> void:
	layer = LAYER_INDEX
	add_to_group(&"emote_wheels")
	_build_ui()

func _process(delta: float) -> void:
	_ensure_player()
	_update_zoom()
	if _wheel.visible:
		_position_wheel()
	if _bubble.visible and not _bubble_fading:
		_bubble_timer -= delta
		_position_bubble()
		if _bubble_timer <= 0.0:
			_fade_bubble()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	var toggle := _is_toggle(key_event)
	if _wheel.visible:
		if toggle or key_event.keycode == KEY_ESCAPE \
				or key_event.physical_keycode == KEY_ESCAPE:
			_close_wheel()
			get_viewport().set_input_as_handled()
			return
		var digit := key_event.keycode - KEY_1
		if digit >= 0 and digit < EMOTES.size():
			_pick(digit)
			get_viewport().set_input_as_handled()
		return
	if toggle and _can_open():
		_open_wheel()
		get_viewport().set_input_as_handled()

static func _is_toggle(key_event: InputEventKey) -> bool:
	return key_event.keycode == TOGGLE_KEY \
		or key_event.physical_keycode == TOGGLE_KEY \
		or key_event.unicode == PIPE_UNICODE

## True when nothing modal owns the screen — same Normal-Mode rule
## as the corner panels. The book/pouch don't block: the wheel is a
## quick transient picker that coexists with them.
func _can_open() -> bool:
	return not (FloorEditor.any_active(get_tree()) \
		or FloorPanel.any_open(get_tree()) \
		or TransitionOverlay.any_active(get_tree()) \
		or CombatManager.any_active(get_tree()) \
		or AvatarPanel.any_open(get_tree()) \
		or DisciplinePanel.any_open(get_tree()) \
		or DebugChat.any_open(get_tree()) \
		or ChestLootPanel.any_open(get_tree()))

# ------------------------------------------------------------------
# Wheel
# ------------------------------------------------------------------

func _open_wheel() -> void:
	_wheel.visible = true
	_catcher.visible = true
	_position_wheel()

func _close_wheel() -> void:
	_wheel.visible = false
	_catcher.visible = false

func _pick(index: int) -> void:
	_close_wheel()
	show_emote(index)

## The wheel/bubble are screen-space UI, but they're avatar-anchored
## art — they scale with the camera zoom (and their offsets grow with
## it) so a 3x zoom shows a proportionally bigger emote, like the
## sprite itself does.
func _update_zoom() -> void:
	var cam := get_viewport().get_camera_2d() as WorldCamera
	_zoom = cam.zoom.x if cam != null and cam.zoom.x > 0.0 else 1.0
	var s := Vector2(_zoom, _zoom)
	_bubble.scale = s
	_wheel.scale = s
	# Scale around the wheel's center so the ring stays centered on
	# the avatar; the bubble's pivot stays top-left (its anchor).
	_wheel.pivot_offset = _wheel.size * 0.5

func _position_wheel() -> void:
	var anchor := _avatar_screen_pos() \
		+ Vector2(0.0, -WHEEL_CENTER_LIFT * _zoom)
	var view := get_viewport().get_visible_rect().size
	anchor.x = clampf(anchor.x, VIEW_MARGIN, maxf(VIEW_MARGIN, view.x - VIEW_MARGIN))
	anchor.y = clampf(anchor.y, VIEW_MARGIN, maxf(VIEW_MARGIN, view.y - VIEW_MARGIN))
	_wheel.position = anchor - _wheel.size * 0.5

# ------------------------------------------------------------------
# Bubble
# ------------------------------------------------------------------

## Shows the emote card above the avatar's top-right. Re-triggering
## replaces the icon and restarts the timer.
func show_emote(index: int) -> void:
	if index < 0 or index >= EMOTES.size():
		return
	_bubble.texture = load(EMOTE_DIR + EMOTES[index]) as Texture2D
	_bubble.visible = true
	_bubble_fading = false
	_bubble.modulate.a = 1.0
	_bubble_timer = BUBBLE_SECONDS
	_position_bubble()

func _position_bubble() -> void:
	_bubble.position = _avatar_screen_pos() + BUBBLE_OFFSET * _zoom

func _fade_bubble() -> void:
	_bubble_fading = true
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(_bubble, "modulate:a", 0.0, BUBBLE_FADE)
	_fade_tween.tween_callback(func() -> void:
		if is_instance_valid(_bubble):
			_bubble.visible = false
			_bubble.modulate.a = 1.0)

func _avatar_screen_pos() -> Vector2:
	_ensure_player()
	if _player == null or not is_instance_valid(_player):
		# No avatar (menus, tests): park the UI at screen center.
		return get_viewport().get_visible_rect().size * 0.5
	var screen: Vector2 = _player.get_global_transform_with_canvas() \
		* Vector2.ZERO
	return _root.get_canvas_transform().affine_inverse() * screen

func _ensure_player() -> void:
	if _player != null and is_instance_valid(_player):
		return
	_player = get_tree().get_first_node_in_group(&"player") as Node2D

# ------------------------------------------------------------------
# UI
# ------------------------------------------------------------------

func _build_ui() -> void:
	# Full-screen layer root: mouse IGNORE so world clicks pass
	# through except where a child opts into STOP.
	_root = Control.new()
	_root.name = "EmoteRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Click-catcher behind everything: any click off a slot closes
	# the wheel. Added before the wheel so the slots draw on top.
	_catcher = ColorRect.new()
	_catcher.color = Color(0, 0, 0, 0)
	_catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	_catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	_catcher.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click != null and click.pressed:
			_close_wheel())
	_root.add_child(_catcher)
	_catcher.visible = false

	# --- Wheel: radial slots around a center point above the avatar.
	_wheel = Control.new()
	_wheel.name = "Wheel"
	_wheel.custom_minimum_size = Vector2(WHEEL_RADIUS * 2.0 + WHEEL_SLOT,
		WHEEL_RADIUS * 2.0 + WHEEL_SLOT)
	_wheel.size = _wheel.custom_minimum_size
	_wheel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wheel.visible = false
	_root.add_child(_wheel)

	# Center medallion: holds the toggle glyph as a "you are here".
	var center := PanelContainer.new()
	center.custom_minimum_size = Vector2(WHEEL_SLOT, WHEEL_SLOT)
	center.position = (_wheel.size - Vector2(WHEEL_SLOT, WHEEL_SLOT)) * 0.5
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_theme_stylebox_override(&"panel",
		PixelUi.panel_9patch_style(PixelUi.PANEL_9PATCH_MARGIN, 6.0))
	PixelUi.nearest(center)
	_wheel.add_child(center)
	var center_label := Label.new()
	center_label.text = "|"
	center_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	PixelUi.style_label(center_label, PixelUi.TEXT_COLOR, 16, true)
	center_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(center_label)

	for i in EMOTES.size():
		_wheel.add_child(_make_slot(i))

	# --- Bubble: the emote PNGs already include the speech-bubble
	# art, so the bubble is just the texture hooked to the avatar.
	_bubble = TextureRect.new()
	_bubble.name = "Bubble"
	_bubble.custom_minimum_size = Vector2(BUBBLE_SIZE, BUBBLE_SIZE)
	_bubble.size = Vector2(BUBBLE_SIZE, BUBBLE_SIZE)
	_bubble.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bubble.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.nearest(_bubble)
	_bubble.visible = false
	_bubble.modulate.a = 1.0
	_root.add_child(_bubble)

func _make_slot(index: int) -> Button:
	var angle := -PI * 0.5 + TAU * float(index) / float(EMOTES.size())
	var center := _wheel.size * 0.5
	var pos := center + Vector2(cos(angle), sin(angle)) * WHEEL_RADIUS \
		- Vector2(WHEEL_SLOT, WHEEL_SLOT) * 0.5
	var button := Button.new()
	button.name = "Emote%d" % index
	button.position = pos
	button.size = Vector2(WHEEL_SLOT, WHEEL_SLOT)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.icon = load(EMOTE_DIR + EMOTES[index]) as Texture2D
	button.expand_icon = true
	PixelUi.style_button(button)
	PixelUi.nearest(button)
	button.pressed.connect(_pick.bind(index))
	return button
