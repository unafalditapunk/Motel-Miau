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
## Window sized like CatalogPanel's chrome; cells reuse the bag's
## 24px slot art (InventoryPanel.slot_styles) so both item grids
## look identical.
const PANEL_WIDTH := 220.0
const PANEL_HEIGHT := 210.0
const SLOT_SIZE := InventoryPanel.SLOT_SIZE
const ICON_SIZE := InventoryPanel.ICON_SIZE
const GRID_COLUMNS := 7

var _manager: CombatManager
var _chest: VictoryChest

var _root: PanelContainer
var _grid: GridContainer
var _status: Label
var _hint: Label
var _tooltip: ItemTooltip
var _style_filled: StyleBoxFlat
var _style_hover: StyleBoxFlat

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
	if _tooltip != null:
		_tooltip.hide_tip()

func _on_slot_hover(slot: Panel, item_id: StringName, hovered: bool) -> void:
	if not is_instance_valid(slot):
		return
	slot.add_theme_stylebox_override(&"panel",
		_style_hover if hovered else _style_filled)
	if hovered:
		_show_tooltip(item_id)
	else:
		_hide_tooltip()

func _show_tooltip(item_id: StringName) -> void:
	if _tooltip != null:
		_tooltip.show_for(item_id)

func _hide_tooltip() -> void:
	if _tooltip != null:
		_tooltip.hide_tip()

# ------------------------------------------------------------------
# UI
# ------------------------------------------------------------------

func _build_ui() -> void:
	# CatalogPanel chrome: PanelContainer + PixelUi.style_panel.
	_root = PanelContainer.new()
	_root.name = "ChestLootRoot"
	_root.set_anchors_preset(Control.PRESET_CENTER)
	_root.offset_left = -PANEL_WIDTH * 0.5
	_root.offset_top = -PANEL_HEIGHT * 0.5
	_root.offset_right = PANEL_WIDTH * 0.5
	_root.offset_bottom = PANEL_HEIGHT * 0.5
	_root.custom_minimum_size = Vector2(PANEL_WIDTH, PANEL_HEIGHT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	PixelUi.style_panel(_root)
	PixelUi.nearest(_root)
	visible = false
	add_child(_root)

	var styles := InventoryPanel.slot_styles()
	_style_filled = styles[&"filled"]
	_style_hover = styles[&"selected"]

	var margin := MarginContainer.new()
	for side in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 4)
	_root.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 4)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "Chest"
	PixelUi.style_label(title, PixelUi.TEXT_COLOR, 12, true)
	vbox.add_child(title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override(&"h_separation", 2)
	_grid.add_theme_constant_override(&"v_separation", 2)
	scroll.add_child(_grid)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	PixelUi.style_label(_status, Color(1.0, 0.6, 0.5), 9)
	_status.text = ""
	vbox.add_child(_status)

	_hint = Label.new()
	_hint.text = "Click: take stack   E: take all   Esc: leave (loot lost)"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	PixelUi.style_label(_hint, PixelUi.TEXT_DIM, 8)
	vbox.add_child(_hint)

	_tooltip = ItemTooltip.new()
	_tooltip.name = "ItemTooltip"
	add_child(_tooltip)

func _rebuild() -> void:
	_hide_tooltip()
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
	# Same cell art as the bag: filled chrome, gold "selected"
	# border on hover — the shared slot_styles() effect language.
	slot.add_theme_stylebox_override(&"panel", _style_filled)
	slot.mouse_entered.connect(_on_slot_hover.bind(slot, item_id, true))
	slot.mouse_exited.connect(_on_slot_hover.bind(slot, item_id, false))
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
