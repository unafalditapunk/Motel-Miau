class_name CurrencyPanel
extends CanvasLayer

## Currency pouch panel: U toggles it in Normal Mode — the same
## modal rules as InventoryPanel (Build Mode, Creation Mode,
## FloorPanel, combat, transitions, chat and the other panels all
## own the keyboard while active). Renders the live Wallet node
## found via Wallet.find(get_tree()) — the panel keeps NO copy of
## balances; every open/change rebuilds straight from wallet.
##
## The pouch docks bottom-left in the SAME slot as the inventory
## book, so the two can never be open at once: pressing U while
## the book is up (or I while the pouch is up) closes the current
## panel — playing its full exit animation — then opens this one.
## _pending_open waits for the sibling's slot to go idle.
##
## Interactions: U or Esc closes. any_open() joins the modal
## guard lists like the other panels, but NOT Player movement —
## the pouch is a corner widget and walking with it open is fine.

signal panel_toggled(is_open: bool)

const TOGGLE_KEY := KEY_U
const LAYER_INDEX := 68
## Corner-widget sizing: the pouch art's union bbox is 220x246
## (nearly square-ish, taller than wide) — 200x224 keeps the same
## ~38% viewport width feel as the book panel.
const PANEL_WIDTH := 200.0
const PANEL_HEIGHT := 224.0
## Flush to the bottom-left corner — no screen-edge gap.
const EDGE_MARGIN := 0.0
## Pouch chrome: coin_pouch_open.png is a 256x256 open pouch; the
## region is the UNION bbox of the static art AND every Open Purse
## frame so no animation frame clips.
const POUCH_TEX_PATH := "res://Assets/UI/Sprites/coin pouch/coin_pouch_open.png"
const POUCH_REGION := Rect2(1.0, 10.0, 220.0, 246.0)
## Open Purse frames 0002-0011 run CLOSED -> OPEN (0011 ≈ the
## static open pouch), opposite of the book's stored order — so
## opening plays them forward and closing plays them reversed.
const POUCH_ANIM_DIR := "res://Assets/UI/Sprites/coin pouch/Animations/Open Purse"
const FRAME_TIME := 0.07
const SLIDE_TIME := 0.18
## Currency list placement inside the pouch's mouth — the lit
## brown interior of coin_pouch_open.png centers at panel
## ~(132,125) (src ~(146,147) through POUCH_REGION), so the
## margins are asymmetric to match.
const LIST_TOP_MARGIN := 104.0
const LIST_BOTTOM_MARGIN := 0.0
const LIST_LEFT_MARGIN := 90.0
const LIST_RIGHT_MARGIN := 22.0

## Pouch open/close animation states. CLOSED/OPEN are idle; the
## *_BOOK states step frames, OPENING/CLOSING_SLIDE tween offsets.
enum Anim { CLOSED, OPENING, OPENING_BOOK, OPEN, CLOSING_BOOK, CLOSING_SLIDE }

var panel_open := false:
	set(value):
		if panel_open == value:
			return
		panel_open = value
		if value:
			_begin_open()
		else:
			_begin_close()
		panel_toggled.emit(value)

var _anim := Anim.CLOSED
var _frames: Array[Texture2D] = []
var _anim_frame := 0
var _anim_timer := 0.0
var _slide_t := 0.0
## Offset vectors (left, top, right, bottom) for the slide tween.
var _slide_from := Vector4.ZERO
var _slide_to := Vector4.ZERO
## Set when a hotkey asked to open while the sibling book panel
## still owns the corner slot — opens once it goes fully idle.
var _pending_open := false

var _root: Panel
var _bg: TextureRect
var _open_atlas: AtlasTexture
var _list: VBoxContainer
var _close_button: Button
var _wallet: Wallet
var _controller: BlockPlacementController

func _ready() -> void:
	layer = LAYER_INDEX
	add_to_group(&"currency_panels")
	_build_ui()
	_load_frames()
	_root.visible = panel_open

func _exit_tree() -> void:
	if _wallet != null and is_instance_valid(_wallet) \
			and _wallet.wallet_changed.is_connected(_on_wallet_changed):
		_wallet.wallet_changed.disconnect(_on_wallet_changed)

func _process(delta: float) -> void:
	_tick_animation(delta)
	# A queued open fires the moment the sibling panel's slot is
	# fully idle (closed AND animation finished).
	if _pending_open and not InventoryPanel.slot_busy(get_tree()):
		_pending_open = false
		open()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	if panel_open:
		if key_event.keycode == TOGGLE_KEY or key_event.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
		return
	if key_event.keycode == TOGGLE_KEY and _can_open():
		_try_open()
		get_viewport().set_input_as_handled()

## True when nothing else owns the keyboard — the same Normal-Mode
## rule as InventoryPanel. The sibling book panel is NOT a hard
## block: _try_open switches slots through the close animation.
func _can_open() -> bool:
	if FloorEditor.any_active(get_tree()) or FloorPanel.any_open(get_tree()) \
			or TransitionOverlay.any_active(get_tree()) \
			or CombatManager.any_active(get_tree()) \
			or AvatarPanel.any_open(get_tree()) \
			or DisciplinePanel.any_open(get_tree()) \
			or DebugChat.any_open(get_tree()) \
			or ChestLootPanel.any_open(get_tree()):
		return false
	if _controller == null:
		_controller = get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	return _controller == null or not _controller.construction_mode

func open() -> void:
	panel_open = true

func close() -> void:
	panel_open = false

func toggle() -> void:
	panel_open = not panel_open

func is_open() -> bool:
	return panel_open

## Opens immediately, or queues behind the inventory book's close
## animation when it owns the corner slot. A successful immediate
## open cancels any pending sibling open so the LAST hotkey wins.
func _try_open() -> void:
	if InventoryPanel.slot_busy(get_tree()):
		_pending_open = true
		for node in get_tree().get_nodes_in_group(&"inventory_panels"):
			var panel := node as InventoryPanel
			if panel != null:
				panel.close()
		return
	_pending_open = false
	for node in get_tree().get_nodes_in_group(&"inventory_panels"):
		var panel := node as InventoryPanel
		if panel != null:
			panel._pending_open = false
	open()

## True when any CurrencyPanel in the tree is open. Modal guards
## check this like InventoryPanel.any_open; movement does NOT.
static func any_open(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"currency_panels"):
		var panel := node as CurrencyPanel
		if panel != null and panel.panel_open:
			return true
	return false

## True while this panel owns the shared bottom-left slot — open
## OR still animating. The sibling panel queues its open behind
## this going false.
static func slot_busy(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"currency_panels"):
		var panel := node as CurrencyPanel
		if panel != null and (panel.panel_open or panel._anim != Anim.CLOSED):
			return true
	return false

# ------------------------------------------------------------------
# Wallet binding
# ------------------------------------------------------------------

## Finds the session Wallet and (re)hooks wallet_changed — same
## live-binding pattern as InventoryPanel._ensure_inventory.
func _ensure_wallet() -> Wallet:
	var found := Wallet.find(get_tree())
	if found == _wallet:
		return _wallet
	if _wallet != null and is_instance_valid(_wallet) \
			and _wallet.wallet_changed.is_connected(_on_wallet_changed):
		_wallet.wallet_changed.disconnect(_on_wallet_changed)
	_wallet = found
	if _wallet != null and not _wallet.wallet_changed.is_connected(_on_wallet_changed):
		_wallet.wallet_changed.connect(_on_wallet_changed)
	return _wallet

func _on_wallet_changed() -> void:
	if panel_open:
		_rebuild_list()

# ------------------------------------------------------------------
# Content
# ------------------------------------------------------------------

## Rebuilds the currency rows straight from Wallet.CURRENCIES +
## balances — coins render as "$ ¢" (cents storage), teeth plain.
func _rebuild_list() -> void:
	_ensure_wallet()
	for child in _list.get_children():
		child.queue_free()
	for entry in Wallet.CURRENCIES:
		var id: StringName = entry["id"]
		var amount := _wallet.balance(id) if _wallet != null else 0
		var label := Label.new()
		label.text = _format_row(str(entry["label"]), id, amount)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_color_override(&"font_color", Wallet.color_of(id))
		label.add_theme_constant_override(&"outline_size", 3)
		label.add_theme_font_size_override(&"font_size", 18)
		label.add_theme_color_override(&"font_outline_color",
			Color(0.05, 0.04, 0.08, 0.9))
		var font := PixelUi.ui_font()
		if font != null:
			label.add_theme_font_override(&"font", font)
		_list.add_child(label)

func _format_row(label_text: String, currency_id: StringName, amount: int) -> String:
	if currency_id == &"coins":
		return "%s: %d$ %d¢" % [label_text, int(amount / 100.0), amount % 100]
	return "%s: %d" % [label_text, amount]

# ------------------------------------------------------------------
# Pouch open/close animation
# ------------------------------------------------------------------

func _begin_open() -> void:
	_fit_to_viewport()
	_rebuild_list()
	if _frames.is_empty():
		# No anim art — instant show (headless/asset-less fallback).
		_root.visible = true
		_anim = Anim.OPEN
		return
	# Frames run closed -> open, so the closed pouch is frame 0.
	_set_frame(0)
	_slide_to = _docked_offsets()
	_slide_from = _offscreen_offsets(_slide_to) \
		if _anim == Anim.CLOSED else _docked_offsets()
	_apply_offsets(_slide_from)
	_root.visible = true
	_slide_t = 0.0
	_anim = Anim.OPENING

func _begin_close() -> void:
	if _frames.is_empty():
		_root.visible = false
		_anim = Anim.CLOSED
		return
	# Interrupting a slide-in: snap to the docked position so the
	# close animation doesn't play on a half-off-screen panel.
	if _anim == Anim.OPENING:
		_apply_offsets(_slide_to)
	_anim_frame = _frames.size() - 1
	_anim_timer = 0.0
	if _open_atlas != null:
		_bg.texture = _open_atlas
	else:
		_set_frame(_anim_frame)
	_anim = Anim.CLOSING_BOOK

func _tick_animation(delta: float) -> void:
	# The list hides for the whole animation — only the pouch art
	# performs; it reappears once the pouch is fully open.
	var busy := _anim == Anim.OPENING \
		or _anim == Anim.OPENING_BOOK \
		or _anim == Anim.CLOSING_BOOK \
		or _anim == Anim.CLOSING_SLIDE
	if _list != null:
		_list.visible = not busy
	if _close_button != null:
		_close_button.visible = not busy
	match _anim:
		Anim.OPENING:
			_slide_t = minf(_slide_t + delta / SLIDE_TIME, 1.0)
			_apply_offsets(_slide_from.lerp(_slide_to, _slide_t))
			if _slide_t >= 1.0:
				_anim_frame = 0
				_anim_timer = 0.0
				_anim = Anim.OPENING_BOOK
		Anim.OPENING_BOOK:
			_anim_timer += delta
			if _anim_timer >= FRAME_TIME:
				_anim_timer = 0.0
				_anim_frame = mini(_anim_frame + 1,
					_frames.size() - 1)
				_set_frame(_anim_frame)
				if _anim_frame >= _frames.size() - 1:
					# Rest on the static open art — frame 0011 is
					# only an approximation of coin_pouch_open.png.
					if _open_atlas != null:
						_bg.texture = _open_atlas
					_anim = Anim.OPEN
		Anim.CLOSING_BOOK:
			_anim_timer += delta
			if _anim_timer >= FRAME_TIME:
				_anim_timer = 0.0
				_anim_frame = maxi(_anim_frame - 1, 0)
				_set_frame(_anim_frame)
				if _anim_frame == 0:
					# First (closed) frame — slide the pouch out.
					_slide_from = _docked_offsets()
					_slide_to = _offscreen_offsets(_slide_from)
					_slide_t = 0.0
					_anim = Anim.CLOSING_SLIDE
		Anim.CLOSING_SLIDE:
			_slide_t = minf(_slide_t + delta / SLIDE_TIME, 1.0)
			_apply_offsets(_slide_from.lerp(_slide_to, _slide_t))
			if _slide_t >= 1.0:
				_root.visible = false
				_anim = Anim.CLOSED

func _set_frame(index: int) -> void:
	if _bg != null and index >= 0 and index < _frames.size():
		_bg.texture = _frames[index]

func _docked_offsets() -> Vector4:
	return Vector4(_root.offset_left, _root.offset_top,
		_root.offset_right, _root.offset_bottom)

## Off-screen bottom-left: far enough left that the right edge
## clears the screen, plus a downward drift so the pouch exits
## through the corner diagonally.
func _offscreen_offsets(docked: Vector4) -> Vector4:
	return Vector4(
		docked.x - PANEL_WIDTH - 16.0,
		docked.y + PANEL_HEIGHT * 0.5,
		docked.z - PANEL_WIDTH - 16.0,
		docked.w + PANEL_HEIGHT * 0.5)

func _apply_offsets(offsets: Vector4) -> void:
	_root.offset_left = offsets.x
	_root.offset_top = offsets.y
	_root.offset_right = offsets.z
	_root.offset_bottom = offsets.w

## Loads the Open Purse frames as POUCH_REGION-cropped atlas
## textures, skipping fully transparent blanks. Empty result ->
## the panel falls back to instant show/hide.
func _load_frames() -> void:
	_frames.clear()
	var dir := DirAccess.open(POUCH_ANIM_DIR)
	if dir == null:
		return
	var names: Array[String] = []
	for file in dir.get_files():
		if file.ends_with(".png"):
			names.append(file)
	names.sort()
	for file_name in names:
		var tex := load(POUCH_ANIM_DIR.path_join(file_name)) as Texture2D
		if tex == null:
			continue
		var img := tex.get_image()
		if img == null or img.get_used_rect().size == Vector2i.ZERO:
			continue
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = POUCH_REGION
		_frames.append(atlas)

# ------------------------------------------------------------------
# UI construction (code-built, matching InventoryPanel)
# ------------------------------------------------------------------

func _build_ui() -> void:
	_root = Panel.new()
	_root.name = "PouchPanelRoot"
	_root.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_root.anchor_left = 0.0
	_root.anchor_right = 0.0
	_root.anchor_top = 1.0
	_root.anchor_bottom = 1.0
	_root.offset_left = EDGE_MARGIN
	_root.offset_top = -EDGE_MARGIN - PANEL_HEIGHT
	_root.offset_right = EDGE_MARGIN + PANEL_WIDTH
	_root.offset_bottom = -EDGE_MARGIN
	_root.custom_minimum_size = Vector2(PANEL_WIDTH, PANEL_HEIGHT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	PixelUi.nearest(_root)
	add_child(_root)

	_build_background()

	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_left", int(LIST_LEFT_MARGIN))
	margin.add_theme_constant_override(&"margin_right", int(LIST_RIGHT_MARGIN))
	margin.add_theme_constant_override(&"margin_top", int(LIST_TOP_MARGIN))
	margin.add_theme_constant_override(&"margin_bottom", int(LIST_BOTTOM_MARGIN))
	_root.add_child(margin)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(center)

	_list = VBoxContainer.new()
	_list.add_theme_constant_override(&"separation", 1)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_list)

	_close_button = _make_close_button()
	_close_button.pressed.connect(close)
	_root.add_child(_close_button)

	_fit_to_viewport()

## Small outlined X pinned to the pouch's top-right corner —
## same style family as InventoryPanel's pager buttons.
func _make_close_button() -> Button:
	var btn := Button.new()
	btn.text = "X"
	btn.custom_minimum_size = Vector2(16.0, 14.0)
	btn.focus_mode = Control.FOCUS_NONE
	btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	btn.offset_left = -22.0
	btn.offset_top = 6.0
	btn.offset_right = -6.0
	btn.offset_bottom = 20.0
	btn.add_theme_constant_override(&"outline_size", 2)
	btn.add_theme_color_override(&"font_outline_color",
		Color(0.05, 0.04, 0.08, 0.9))
	PixelUi.style_button(btn, true)
	PixelUi.nearest(btn)
	return btn

## Pouch background: AtlasTexture cropped to the illustration's
## union content bbox (POUCH_REGION), stretched to the panel.
## Missing art falls back to the shared flat PixelUi stylebox —
## headless and asset-less runs keep working unchanged.
func _build_background() -> void:
	var tex := load(POUCH_TEX_PATH) as Texture2D
	if tex == null:
		_root.add_theme_stylebox_override(&"panel",
			PixelUi.make_panel_stylebox())
		return
	# The pouch art IS the chrome — Panel's default theme stylebox
	# would draw a dark rounded box behind it, so empty it out.
	_root.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = POUCH_REGION
	_open_atlas = atlas
	_bg = TextureRect.new()
	_bg.texture = atlas
	_bg.stretch_mode = TextureRect.STRETCH_SCALE
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.nearest(_bg)
	_root.add_child(_bg)
	# The static texture IS the open pouch — it stays until the
	# first open animation picks a frame.

func _fit_to_viewport() -> void:
	var vp := get_viewport().get_visible_rect().size
	var w := minf(PANEL_WIDTH, maxf(vp.x - 16.0, 160.0))
	var h := minf(PANEL_HEIGHT, maxf(vp.y - 16.0, 110.0))
	_root.offset_left = EDGE_MARGIN
	_root.offset_top = -EDGE_MARGIN - h
	_root.offset_right = EDGE_MARGIN + w
	_root.offset_bottom = -EDGE_MARGIN
	_root.custom_minimum_size = Vector2(w, h)
