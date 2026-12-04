class_name ChestLootPanel
extends CanvasLayer

## Victory-chest loot window: opens when the player presses E on a
## held VictoryChest (CombatManager routes the key here instead of
## the chest's old instant collect()). Shows the chest's remaining
## {item_id: count} payload as a slot grid — currency-form items
## (coins/teeth) show their item icons; taking them credits the
## Wallet through CombatManager._grant_loot.
##
## Controls while open:
##   click a stack  — take the WHOLE stack into bag/wallet
##   E              — loot everything that fits, stay open on leftovers
##   Esc            — abandon: the chest despawns and unclaimed loot
##                    is LOST (same rule as walking away)
## The panel is modal: movement, combat interact and the corner
## panels are all blocked while it's up (any_open joins the guard
## lists like the other panels).

const LAYER_INDEX := 69
const PANEL_WIDTH := 264.0
const PANEL_HEIGHT := 190.0
const SLOT_SIZE := 44.0
const ICON_SIZE := 32.0
const GRID_COLUMNS := 5

var _manager: CombatManager
var _chest: VictoryChest

var _root: Panel
var _grid: GridContainer
var _status: Label
var _hint: Label

static func any_open(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"chest_loot_panels"):
		var panel := node as ChestLootPanel
		if panel != null and panel.visible:
			return true
	return false

func _ready() -> void:
	layer = LAYER_INDEX
	add_to_group(&"chest_loot_panels")
	visible = false
	_build_ui()

func bind(manager: CombatManager) -> void:
	_manager = manager

## Opens the window for a held chest. Caller guarantees the chest
## is in State.HELD with a non-empty payload.
func open_for(chest: VictoryChest) -> void:
	_chest = chest
	visible = true
	_rebuild()

func _process(_delta: float) -> void:
	# The chest can vanish under the UI (room leave, floor switch,
	# another collect path) — close with it.
	if visible and (_chest == null or not is_instance_valid(_chest) \
			or not _chest.is_held()):
		_close()

func _unhandled_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	if key_event.keycode == KEY_E or key_event.physical_keycode == KEY_E:
		_loot_all()
		get_viewport().set_input_as_handled()
	elif key_event.keycode == KEY_ESCAPE \
			or key_event.physical_keycode == KEY_ESCAPE:
		_abandon()
		get_viewport().set_input_as_handled()

# ------------------------------------------------------------------
# Actions
# ------------------------------------------------------------------

## Click take: the whole stack goes through the grant; whatever the
## bag/wallet couldn't hold stays in the chest.
func _take_stack(item_id: StringName, count: int) -> void:
	if _chest == null or _manager == null:
		return
	var remaining: Dictionary = _manager._grant_loot({item_id: count})
	var granted := count - int(remaining.get(item_id, 0))
	if granted > 0:
		_chest.take_loot(item_id, granted)
	_after_loot_change()

## E: loot everything that fits in one pass.
func _loot_all() -> void:
	if _chest == null or _manager == null:
		return
	var remaining: Dictionary = _manager._grant_loot(_chest.loot())
	_chest.set_loot(remaining)
	_after_loot_change()

## Whatever changed, refresh the grid; an emptied chest despawns
## and closes the window.
func _after_loot_change() -> void:
	if _chest == null or not is_instance_valid(_chest):
		_close()
		return
	if _chest.loot().is_empty():
		_chest.dismiss()
		_close()
		return
	_rebuild()
	_flash_status("Inventory full — some items left.")

## Esc: walk away — the chest despawns and unclaimed loot is lost.
func _abandon() -> void:
	if _chest != null and is_instance_valid(_chest):
		_chest.dismiss()
	_close()

func _close() -> void:
	_chest = null
	visible = false

# ------------------------------------------------------------------
# UI
# ------------------------------------------------------------------

func _build_ui() -> void:
	_root = Panel.new()
	_root.name = "ChestLootRoot"
	_root.set_anchors_preset(Control.PRESET_CENTER)
	_root.offset_left = -PANEL_WIDTH * 0.5
	_root.offset_top = -PANEL_HEIGHT * 0.5
	_root.offset_right = PANEL_WIDTH * 0.5
	_root.offset_bottom = PANEL_HEIGHT * 0.5
	_root.custom_minimum_size = Vector2(PANEL_WIDTH, PANEL_HEIGHT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	PixelUi.nearest(_root)
	var style := PixelUi.make_panel_stylebox()
	_root.add_theme_stylebox_override(&"panel", style)
	add_child(_root)

	var vbox := VBoxContainer.new()
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.offset_left = 10.0
	vbox.offset_top = 8.0
	vbox.offset_right = -10.0
	vbox.offset_bottom = -8.0
	vbox.add_theme_constant_override(&"separation", 6)
	_root.add_child(vbox)

	var title := Label.new()
	title.text = "Chest"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	PixelUi.style_title(title, PixelUi.TEXT_COLOR, 14, true)
	vbox.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override(&"h_separation", 4)
	_grid.add_theme_constant_override(&"v_separation", 16)
	scroll.add_child(_grid)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	PixelUi.style_label(_status, Color(1.0, 0.6, 0.5), 9)
	_status.text = ""
	vbox.add_child(_status)

	_hint = Label.new()
	_hint.text = "Click: take stack   E: take all   Esc: leave (loot lost)"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	PixelUi.style_label(_hint, PixelUi.TEXT_COLOR, 8)
	vbox.add_child(_hint)

func _rebuild() -> void:
	for child in _grid.get_children():
		child.queue_free()
	_status.text = ""
	if _chest == null:
		return
	for stack in _chest.loot_stacks():
		_grid.add_child(_make_slot(StringName(stack["item_id"]),
			int(stack["count"])))

func _make_slot(item_id: StringName, count: int) -> Control:
	var slot := Panel.new()
	slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.12, 0.1, 0.14, 0.9)
	fill.border_color = Color(0.45, 0.4, 0.5, 0.9)
	fill.set_border_width_all(1)
	fill.set_corner_radius_all(2)
	slot.add_theme_stylebox_override(&"panel", fill)
	slot.gui_input.connect(_on_slot_input.bind(item_id, count))

	var icon := TextureRect.new()
	icon.texture = ItemCatalog.icon_texture(item_id)
	icon.set_anchors_preset(Control.PRESET_CENTER)
	icon.offset_left = -ICON_SIZE * 0.5
	icon.offset_top = -ICON_SIZE * 0.5
	icon.offset_right = ICON_SIZE * 0.5
	icon.offset_bottom = ICON_SIZE * 0.5
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(icon)

	# Same convention as the bag: stackables show their count,
	# non-stackables stay clean.
	if ItemCatalog.stack_max(item_id) > 1 or count > 1:
		var count_label := Label.new()
		count_label.text = str(count)
		count_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		count_label.offset_left = -SLOT_SIZE + 2.0
		count_label.offset_top = -SLOT_SIZE + 12.0
		count_label.offset_right = -2.0
		count_label.offset_bottom = -1.0
		count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		PixelUi.style_label(count_label, PixelUi.TEXT_COLOR, 9)
		slot.add_child(count_label)

	# Item name below the icon — the bag has no room for it, the
	# loot window does (draws outside the slot; rows are spaced
	# for it via v_separation).
	var name_label := Label.new()
	name_label.text = ItemCatalog.display_name(item_id)
	name_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	name_label.offset_left = 0.0
	name_label.offset_top = 2.0
	name_label.offset_right = 0.0
	name_label.offset_bottom = 14.0
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.style_label(name_label, PixelUi.TEXT_COLOR, 7)
	slot.add_child(name_label)
	return slot

func _on_slot_input(event: InputEvent, item_id: StringName, count: int) -> void:
	var click := event as InputEventMouseButton
	if click == null or not click.pressed \
			or click.button_index != MOUSE_BUTTON_LEFT:
		return
	_take_stack(item_id, count)
	get_viewport().set_input_as_handled()

var _flash_tween: Tween = null

func _flash_status(text: String) -> void:
	_status.text = text
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_flash_tween = create_tween()
	_flash_tween.tween_interval(2.0)
	_flash_tween.tween_callback(func() -> void:
		if is_instance_valid(_status):
			_status.text = "")
