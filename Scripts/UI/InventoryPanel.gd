class_name InventoryPanel
extends CanvasLayer

## Inventory panel: I toggles it in Normal Mode (Build Mode,
## Creation Mode, FloorPanel, combat, transitions, chat and the
## other panels all own the keyboard while active — equipment and
## items can never change mid-encounter). Renders the live
## Inventory node found via Inventory.find(get_tree()) — the panel
## keeps NO copy of item data; every open/change rebuilds straight
## from inv.slots.
##
## Interactions (all mutations go through the Inventory API):
##   drag stack onto another slot     -> move/merge/swap
##   click a slot                     -> select it (info area)
##   click the selected slot          -> deselect
##   right-click a stack (count > 1)  -> split half
## While open it blocks world interaction via
## InventoryPanel.any_open().

signal panel_toggled(is_open: bool)

const TOGGLE_KEY := KEY_I
const LAYER_INDEX := 67
const GRID_COLUMNS := 5
const SLOT_SIZE := 44.0
const ICON_SIZE := 26.0
const PANEL_WIDTH := 268.0
## Must stay under the 360px viewport height — a taller panel clips
## off-screen top and bottom even though it's anchor-centered.
const PANEL_HEIGHT := 348.0

var panel_open := false:
	set(value):
		if panel_open == value:
			return
		panel_open = value
		if _root != null:
			_root.visible = value
		if value:
			_fit_to_viewport()
			_rebuild()
		else:
			_cancel_drag()
		panel_toggled.emit(value)

var _root: PanelContainer
var _grid: GridContainer
var _info_name: Label
var _info_desc: Label
var _info_meta: Label
var _status_label: Label
var _hint_label: Label
var _controller: BlockPlacementController

## Selected slot index, -1 = none. Click-select only feeds the
## info area now — moves happen on drag release.
var _selected := -1
## LMB press slot (any slot — empty presses still count as clicks)
## and the drag source when that slot is occupied.
var _press_slot := -1
var _drag_from := -1
## Slot currently under the cursor mid-drag, for the drop highlight.
var _hover_index := -1
var _inv: Inventory
## Live slot Panels in grid order — rebuilt alongside the grid so
## style refreshes don't need a full rebuild.
var _slot_nodes: Array = []
## Minecraft-style drag ghost: the picked-up stack's icon + count
## floating at the cursor while a drag is armed. Child of the
## CanvasLayer (not _root) so it draws above the panel chrome.
var _drag_ghost: PanelContainer
var _drag_icon: TextureRect
var _drag_count: Label

var _slot_empty_style: StyleBoxFlat
var _slot_filled_style: StyleBoxFlat
var _slot_selected_style: StyleBoxFlat
var _slot_drop_style: StyleBoxFlat

func _ready() -> void:
	layer = LAYER_INDEX
	add_to_group(&"inventory_panels")
	_build_styles()
	_build_ui()
	_root.visible = panel_open

func _exit_tree() -> void:
	if _inv != null and is_instance_valid(_inv) \
			and _inv.inventory_changed.is_connected(_on_inventory_changed):
		_inv.inventory_changed.disconnect(_on_inventory_changed)

## LMB release resolves the drag. Handled in _input (before the
## viewport's GUI pass) so the release always reaches us even
## though the pressed slot keeps GUI mouse-grab until release.
func _input(event: InputEvent) -> void:
	if not panel_open or _press_slot < 0:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			# The release event carries the cursor position — use it
			# directly instead of polling the viewport mouse.
			var target := _slot_index_at_point(mb.global_position)
			_finish_drag(_press_slot, target)
			get_viewport().set_input_as_handled()

func _process(_delta: float) -> void:
	if _drag_from < 0:
		if _drag_ghost != null:
			_drag_ghost.visible = false
		return
	# Ghost trails the cursor; the +offset keeps it from sitting
	# exactly under the pointer like Minecraft's held stack.
	_drag_ghost.position = get_viewport().get_mouse_position() \
		+ Vector2(10.0, 10.0)
	_drag_ghost.visible = true
	var hovered := _slot_index_at_mouse()
	if hovered != _hover_index:
		_hover_index = hovered
		_refresh_slot_styles()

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
		open()
		get_viewport().set_input_as_handled()

## True when nothing else owns the keyboard — the same Normal-Mode
## rule as DisciplinePanel/DebugChat, plus chat itself.
func _can_open() -> bool:
	if FloorEditor.any_active(get_tree()) or FloorPanel.any_open(get_tree()) \
			or TransitionOverlay.any_active(get_tree()) \
			or CombatManager.any_active(get_tree()) \
			or AvatarPanel.any_open(get_tree()) \
			or DisciplinePanel.any_open(get_tree()) \
			or DebugChat.any_open(get_tree()):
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

## True when any InventoryPanel in the tree is open. Player movement
## and world interaction check this to stay disabled while it's up.
static func any_open(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"inventory_panels"):
		var panel := node as InventoryPanel
		if panel != null and panel.panel_open:
			return true
	return false

# ------------------------------------------------------------------
# Inventory binding
# ------------------------------------------------------------------

## Finds the session Inventory and (re)hooks inventory_changed.
## The Inventory node outlives the panel for the whole session, so
## this normally binds once; re-finding keeps bare test fixtures
## working when the inventory is added later.
func _ensure_inventory() -> Inventory:
	var found := Inventory.find(get_tree())
	if found == _inv:
		return _inv
	if _inv != null and is_instance_valid(_inv) \
			and _inv.inventory_changed.is_connected(_on_inventory_changed):
		_inv.inventory_changed.disconnect(_on_inventory_changed)
	_inv = found
	if _inv != null and not _inv.inventory_changed.is_connected(_on_inventory_changed):
		_inv.inventory_changed.connect(_on_inventory_changed)
	return _inv

func _on_inventory_changed() -> void:
	if panel_open:
		_rebuild()

# ------------------------------------------------------------------
# Content
# ------------------------------------------------------------------

func _rebuild() -> void:
	_ensure_inventory()
	for child in _grid.get_children():
		child.queue_free()
	_slot_nodes.clear()
	_hint_label.text = "[I] close · drag to move · click for info · right-click splits half"
	if _inv == null:
		_selected = -1
		_cancel_drag()
		_show_info(-1)
		return
	var capacity := _inv.slot_capacity
	if _selected >= capacity:
		_selected = -1
	for i in capacity:
		var slot := _make_slot(i)
		_grid.add_child(slot)
		_slot_nodes.append(slot)
	_show_info(_selected)

func _make_slot(index: int) -> Control:
	var slot := Panel.new()
	slot.name = "Slot%d" % index
	slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	slot.add_theme_stylebox_override(&"panel", _slot_style(index))
	PixelUi.nearest(slot)
	slot.gui_input.connect(_on_slot_input.bind(index))

	var entry: Variant = _inv.slots[index] if _inv != null and index < _inv.slots.size() else null
	if entry is Dictionary:
		var item_id := StringName(entry.get("item_id", &""))
		var count := int(entry.get("count", 0))
		var icon := TextureRect.new()
		icon.texture = _item_icon(item_id)
		icon.set_anchors_preset(Control.PRESET_CENTER)
		icon.offset_left = -ICON_SIZE * 0.5
		icon.offset_top = -ICON_SIZE * 0.5
		icon.offset_right = ICON_SIZE * 0.5
		icon.offset_bottom = ICON_SIZE * 0.5
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(icon)
		# Stackables always show their count; non-stackables
		# (stack_max == 1) stay clean per project convention.
		if ItemCatalog.stack_max(item_id) > 1:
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
			_count_outline(count_label)
			slot.add_child(count_label)
	return slot

## Item icon: the catalog's texture path when it loads, else the
## shared deterministic PixelUi placeholder swatch.
func _item_icon(item_id: StringName) -> Texture2D:
	var icon_path := String(ItemCatalog.def(item_id).get("icon", ""))
	if icon_path != "" and ResourceLoader.exists(icon_path):
		var tex := load(icon_path) as Texture2D
		if tex != null:
			return tex
	return PixelUi.placeholder_icon(item_id)

## Visual state for one slot: drop-target highlight wins while a
## drag hovers it, then click-selection/drag-origin, then filled,
## then empty.
func _slot_state(index: int) -> StringName:
	if _drag_from >= 0 and index == _hover_index and index != _drag_from:
		return &"drop"
	if index == _selected or (_drag_from >= 0 and index == _drag_from):
		return &"selected"
	var entry: Variant = _inv.slots[index] if _inv != null and index < _inv.slots.size() else null
	if entry is Dictionary:
		return &"filled"
	return &"empty"

func _slot_style(index: int) -> StyleBoxFlat:
	match _slot_state(index):
		&"drop":
			return _slot_drop_style
		&"selected":
			return _slot_selected_style
		&"filled":
			return _slot_filled_style
	return _slot_empty_style

## Repaints slot chrome without rebuilding — used for drag/hover
## highlights where the grid contents didn't change.
func _refresh_slot_styles() -> void:
	for i in _slot_nodes.size():
		var panel := _slot_nodes[i] as Panel
		if panel != null and is_instance_valid(panel):
			panel.add_theme_stylebox_override(&"panel", _slot_style(i))

## Grid index under a canvas-space point, or -1 over gaps/outside.
## Uses the grid's canvas transform so CanvasLayer scaling stays
## correct; the 3px separations are not valid drop targets.
func _slot_index_at_point(global_pos: Vector2) -> int:
	if _inv == null or _grid == null:
		return -1
	var capacity := _inv.slot_capacity
	var rows := int(ceil(float(capacity) / GRID_COLUMNS))
	var sep := float(_grid.get_theme_constant(&"h_separation"))
	var vsep := float(_grid.get_theme_constant(&"v_separation"))
	var pitch := SLOT_SIZE + sep
	var grid_size := Vector2(
		GRID_COLUMNS * SLOT_SIZE + (GRID_COLUMNS - 1) * sep,
		rows * SLOT_SIZE + (rows - 1) * vsep)
	var local: Vector2 = _grid.get_global_transform_with_canvas().affine_inverse() \
		* global_pos
	if local.x < 0.0 or local.y < 0.0 \
			or local.x >= grid_size.x or local.y >= grid_size.y:
		return -1
	var col := int(local.x / pitch)
	var row := int(local.y / pitch)
	if local.x - col * pitch > SLOT_SIZE \
			or local.y - row * pitch > SLOT_SIZE:
		return -1
	var index := row * GRID_COLUMNS + col
	return index if index < capacity else -1

## Slot under the live cursor — only used for the mid-drag hover
## highlight in _process.
func _slot_index_at_mouse() -> int:
	return _slot_index_at_point(get_viewport().get_mouse_position())

func _on_slot_input(event: InputEvent, index: int) -> void:
	if _inv == null or not (event is InputEventMouseButton):
		return
	var click := event as InputEventMouseButton
	if not click.pressed:
		return
	match click.button_index:
		MOUSE_BUTTON_LEFT:
			# Press arms the drag/click; the release in _input
			# decides which. Empty slots can be click targets but
			# never drag sources.
			_press_slot = index
			_hover_index = index
			var entry: Variant = _inv.slot_at(index)
			_drag_from = index if entry is Dictionary else -1
			if _drag_from >= 0:
				_update_drag_ghost(index)
			_refresh_slot_styles()
		MOUSE_BUTTON_RIGHT:
			_on_slot_right(index)

## Drag/click resolution on LMB release. `from` is the press slot,
## `target` the slot under the cursor (-1 = released off-grid,
## treated as the origin so tiny drifts still register as clicks).
func _finish_drag(from: int, target: int) -> void:
	_press_slot = -1
	var drag_from := _drag_from
	_drag_from = -1
	_hover_index = -1
	if _inv == null or from < 0:
		_refresh_slot_styles()
		return
	if target < 0:
		target = from
	var entry: Variant = _inv.slot_at(from)
	if target == from:
		# Plain click: toggle selection on occupied slots,
		# deselect on empty ones — feeds the info area only.
		if entry is Dictionary:
			_selected = -1 if _selected == from else from
		else:
			_selected = -1
		_refresh_slot_styles()
		_show_info(_selected)
		return
	if not (entry is Dictionary) or drag_from < 0:
		# Drag from an empty slot is a no-op.
		_refresh_slot_styles()
		return
	var res := _inv.move_stack(from, target)
	if bool(res.get("ok", false)):
		_selected = -1
		_set_status("Stack moved.", false)
	else:
		_set_status("!%s" % String(res.get("reason", "failed")), true)
	if _drag_ghost != null:
		_drag_ghost.visible = false
	# move_stack emits inventory_changed -> _rebuild on success;
	# failures leave the grid untouched, so repaint styles either way.
	_refresh_slot_styles()
	_show_info(_selected)

## Shows the dragged stack's icon + count in the ghost. Called on
## drag press; _process keeps it glued to the cursor until release.
func _update_drag_ghost(index: int) -> void:
	var entry: Variant = _inv.slot_at(index)
	if not (entry is Dictionary):
		_drag_ghost.visible = false
		return
	var item_id := StringName(entry.get("item_id", &""))
	_drag_icon.texture = _item_icon(item_id)
	if ItemCatalog.stack_max(item_id) > 1:
		_drag_count.text = str(int(entry.get("count", 0)))
		_drag_count.visible = true
	else:
		_drag_count.text = ""
		_drag_count.visible = false
	_drag_ghost.visible = true

func _cancel_drag() -> void:
	_press_slot = -1
	_drag_from = -1
	_hover_index = -1
	if _drag_ghost != null:
		_drag_ghost.visible = false
	_refresh_slot_styles()

func _on_slot_right(index: int) -> void:
	var entry: Variant = _inv.slot_at(index)
	if not (entry is Dictionary):
		return
	var count := int(entry.get("count", 0))
	if count < 2:
		_set_status("!Nothing to split", true)
		return
	var amount := int(count / 2.0)
	var res := _inv.split_stack(index, amount)
	if bool(res.get("ok", false)):
		_set_status("Split %d." % amount, false)
	else:
		_set_status("!%s" % String(res.get("reason", "failed")), true)
	_rebuild()

func _show_info(index: int) -> void:
	if _inv == null or index < 0 or index >= _inv.slots.size():
		_info_name.text = "Inventory"
		_info_desc.text = ""
		_info_meta.text = ""
		return
	var entry: Variant = _inv.slots[index]
	if not (entry is Dictionary):
		_info_name.text = "Empty slot"
		_info_desc.text = ""
		_info_meta.text = ""
		return
	var item_id := StringName(entry.get("item_id", &""))
	var def := ItemCatalog.def(item_id)
	_info_name.text = String(def.get("display_name", item_id))
	_info_desc.text = String(def.get("description", ""))
	_info_desc.visible = _info_desc.text != ""
	var parts: Array[String] = []
	var category := StringName(def.get("category", &""))
	if category != &"":
		parts.append(String(category))
	parts.append("%d / %d" % [int(entry.get("count", 0)),
		ItemCatalog.stack_max(item_id)])
	_info_meta.text = " · ".join(parts)

func _set_status(text: String, is_error: bool) -> void:
	_status_label.text = text
	_status_label.add_theme_color_override(&"font_color",
		Color(1.0, 0.55, 0.5) if is_error else PixelUi.TEXT_DIM)

static func _count_outline(label: Label) -> void:
	var settings := LabelSettings.new()
	settings.font_size = 9
	settings.font_color = PixelUi.TEXT_COLOR
	settings.outline_size = 3
	settings.outline_color = Color(0.05, 0.04, 0.08, 0.9)
	var font := PixelUi.ui_font()
	if font != null:
		settings.font = font
	label.label_settings = settings

# ------------------------------------------------------------------
# UI construction (code-built, matching DisciplinePanel/CatalogPanel)
# ------------------------------------------------------------------

func _build_styles() -> void:
	_slot_empty_style = StyleBoxFlat.new()
	_slot_empty_style.bg_color = Color(0.07, 0.07, 0.11, 0.85)
	_slot_empty_style.border_color = Color(0.3, 0.28, 0.4, 0.8)
	_slot_empty_style.set_border_width_all(1)
	_slot_empty_style.set_corner_radius_all(2)
	_slot_empty_style.anti_aliasing = false

	_slot_filled_style = _slot_empty_style.duplicate() as StyleBoxFlat
	_slot_filled_style.bg_color = Color(0.16, 0.14, 0.24, 0.95)
	_slot_filled_style.border_color = Color(0.55, 0.48, 0.35, 0.9)

	_slot_selected_style = _slot_filled_style.duplicate() as StyleBoxFlat
	_slot_selected_style.border_color = Color(0.95, 0.85, 0.55, 1.0)
	_slot_selected_style.set_border_width_all(2)

	_slot_drop_style = _slot_filled_style.duplicate() as StyleBoxFlat
	_slot_drop_style.border_color = Color(0.55, 0.85, 1.0, 1.0)
	_slot_drop_style.set_border_width_all(2)

func _build_ui() -> void:
	_root = PanelContainer.new()
	_root.name = "InventoryPanelRoot"
	_root.set_anchors_preset(Control.PRESET_CENTER)
	_root.anchor_left = 0.5
	_root.anchor_right = 0.5
	_root.anchor_top = 0.5
	_root.anchor_bottom = 0.5
	_root.offset_left = -PANEL_WIDTH * 0.5
	_root.offset_top = -PANEL_HEIGHT * 0.5
	_root.offset_right = PANEL_WIDTH * 0.5
	_root.offset_bottom = PANEL_HEIGHT * 0.5
	_root.custom_minimum_size = Vector2(PANEL_WIDTH, PANEL_HEIGHT)
	PixelUi.style_panel(_root)
	PixelUi.nearest(_root)
	add_child(_root)

	var margin := MarginContainer.new()
	for side in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 6)
	_root.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 4)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "Inventory"
	PixelUi.style_label(title, PixelUi.TEXT_COLOR, 12, true)
	vbox.add_child(title)

	_hint_label = Label.new()
	_hint_label.text = "[I] close"
	PixelUi.style_label(_hint_label, PixelUi.TEXT_DIM, 9, true)
	vbox.add_child(_hint_label)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override(&"h_separation", 3)
	_grid.add_theme_constant_override(&"v_separation", 3)
	scroll.add_child(_grid)

	_info_name = Label.new()
	PixelUi.style_label(_info_name, PixelUi.TEXT_COLOR, 11, true)
	vbox.add_child(_info_name)

	_info_meta = Label.new()
	PixelUi.style_label(_info_meta, PixelUi.TEXT_DIM, 9, true)
	vbox.add_child(_info_meta)

	_info_desc = Label.new()
	_info_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	PixelUi.style_label(_info_desc, PixelUi.TEXT_DIM, 9)
	vbox.add_child(_info_desc)

	_status_label = Label.new()
	_status_label.text = ""
	PixelUi.style_label(_status_label, PixelUi.TEXT_DIM, 9)
	vbox.add_child(_status_label)

	_fit_to_viewport()
	_build_drag_ghost()

## The held-stack ghost: a small dark chip with the item icon and
## count, parented to the CanvasLayer so it floats above _root and
## follows the cursor in canvas coordinates.
func _build_drag_ghost() -> void:
	_drag_ghost = PanelContainer.new()
	_drag_ghost.name = "DragGhost"
	_drag_ghost.visible = false
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	var ghost_style := PixelUi.make_panel_stylebox(
		Color(0.1, 0.09, 0.16, 0.9), Color(0.85, 0.72, 0.45, 0.9))
	ghost_style.content_margin_left = 2.0
	ghost_style.content_margin_right = 2.0
	ghost_style.content_margin_top = 2.0
	ghost_style.content_margin_bottom = 2.0
	_drag_ghost.add_theme_stylebox_override(&"panel", ghost_style)
	PixelUi.nearest(_drag_ghost)
	add_child(_drag_ghost)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_drag_ghost.add_child(center)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_child(box)

	_drag_icon = TextureRect.new()
	_drag_icon.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
	_drag_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_drag_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_drag_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_drag_icon)

	_drag_count = Label.new()
	_drag_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drag_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.style_label(_drag_count, PixelUi.TEXT_COLOR, 9, true)
	_count_outline(_drag_count)
	box.add_child(_drag_count)

## Keeps the panel centered and inside the viewport, same rule as
## DisciplinePanel: content can push the combined minimum size past
## the fixed offsets, so the rect is recomputed on every open.
func _fit_to_viewport() -> void:
	var vp := get_viewport().get_visible_rect().size
	var w := minf(PANEL_WIDTH, maxf(vp.x - 16.0, 200.0))
	var h := minf(PANEL_HEIGHT, maxf(vp.y - 16.0, 200.0))
	_root.offset_left = -w * 0.5
	_root.offset_top = -h * 0.5
	_root.offset_right = w * 0.5
	_root.offset_bottom = h * 0.5
	_root.custom_minimum_size = Vector2(w, h)
