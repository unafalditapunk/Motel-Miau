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
##   click a slot                     -> select it (highlight)
##   click the selected slot          -> deselect
##   right-click a stack (count > 1)  -> split half
##   pager arrows / page numbers      -> switch inventory pages
## Slots are paged SLOTS_PER_PAGE at a time; the visible page maps
## 1:1 onto absolute Inventory.slots indices via _page.
## any_open() still blocks modal interactions (building, panels,
## chat), but NOT movement — the book is a corner widget and the
## player can walk with it open.

signal panel_toggled(is_open: bool)

const TOGGLE_KEY := KEY_I
const LAYER_INDEX := 67
const GRID_COLUMNS := 7
const SLOT_SIZE := 24.0
const ICON_SIZE := 18.0
## Slots shown per page — the grid is 7x4; the Inventory's
## slot_capacity decides how many pages exist.
const SLOTS_PER_PAGE := GRID_COLUMNS * 4
## Corner-widget sizing: ~37% x ~62% of the 640x360 viewport —
## wider-than-tall was impossible because the full book+hand art
## is nearly square; height grew once BOOK_REGION expanded to
## cover the animation frames' upward-tilting content.
const PANEL_WIDTH := 240.0
const PANEL_HEIGHT := 222.0
## Flush to the bottom-left corner — no screen-edge gap.
const EDGE_MARGIN := 0.0
## Book chrome: hand_holding_book.png is a 256x256 open-book spread
## held by a skeleton hand. BOOK_REGION is the UNION bbox of the
## static art AND every Close Book frame — the anim frames tilt
## content up to source y26/x1, so cropping at the static bbox
## (y47) clipped the top of the animation. Panel aspect ≈ region
## aspect so STRETCH_SCALE stays effectively undistorted.
const BOOK_TEX_PATH := "res://Assets/UI/Sprites/inventory book/hand_holding_book.png"
const BOOK_REGION := Rect2(1.0, 26.0, 249.0, 230.0)
## Open/close animation: "Close Book" frames 0002-0010 (0001 is a
## fully transparent blank). Frame 0002 matches the static open
## book; 0010 is closed-with-hand. Opening slides the closed book
## in from off-screen bottom-left, then plays the frames REVERSED;
## closing plays them forward, then slides back out the same way.
const BOOK_ANIM_DIR := "res://Assets/UI/Sprites/inventory book/animations/Close Book"
const BOOK_FRAME_TIME := 0.07
const BOOK_SLIDE_TIME := 0.18
## The page spread's vertical center in panel coords — the grid
## wrapper is sized so the 102px grid centers on it. Recomputed for
## the taller BOOK_REGION: pages sit at source y54-178, center 116
## -> (116-26)/230 * 222 ≈ 87.
const PAGE_CENTER_Y := 87.0
## Nudge the grid right of the pages' center line.
const GRID_SHIFT_X := 2.0
## Cross-page drag: pushing the cursor past either side of the grid
## (within this vertical band around it) auto-pages on a dwell
## timer; hovering the pager arrows flips once per entry instead.
const DRAG_EDGE_BAND := 14.0
const DRAG_PAGE_DWELL := 0.35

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

## Book open/close animation states. CLOSED/OPEN are idle; the
## *_BOOK states step frames, OPENING/CLOSING_SLIDE tween offsets.
enum BookAnim { CLOSED, OPENING, OPENING_BOOK, OPEN, CLOSING_BOOK, CLOSING_SLIDE }

var _book_anim := BookAnim.CLOSED
var _book_frames: Array[Texture2D] = []
var _anim_frame := 0
var _anim_timer := 0.0
var _slide_t := 0.0
## Offset vectors (left, top, right, bottom) for the slide tween.
var _slide_from := Vector4.ZERO
var _slide_to := Vector4.ZERO

var _root: Panel
var _bg: TextureRect
var _grid: GridContainer
var _pager: CenterContainer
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
## Active cross-page drag zone (-1 left / +1 right / 0 none) and
## the dwell timer that rate-limits side-edge auto-paging.
var _drag_zone := 0
var _drag_zone_t := 0.0
## Currently displayed page (0-based) — grid children are
## page-local, every data index is absolute (page*SLOTS_PER_PAGE+i).
var _page := 0
## Set when I was pressed while the currency pouch owned the
## shared bottom-left slot — opens once it goes fully idle.
var _pending_open := false
var _prev_button: Button
var _next_button: Button
var _pages_box: HBoxContainer
var _sort_button: Button
var _close_button: Button
var _tooltip: ItemTooltip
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

func _process(delta: float) -> void:
	_tick_book_animation(delta)
	# A queued open fires the moment the sibling pouch's slot is
	# fully idle (closed AND animation finished).
	if _pending_open and not CurrencyPanel.slot_busy(get_tree()):
		_pending_open = false
		open()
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
	_update_drag_paging(delta)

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
## rule as DisciplinePanel/DebugChat, plus chat itself.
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

## Opens immediately, or queues behind the currency pouch's close
## animation when it owns the shared bottom-left slot. A
## successful immediate open cancels any pending sibling open so
## the LAST hotkey wins.
func _try_open() -> void:
	if CurrencyPanel.slot_busy(get_tree()):
		_pending_open = true
		for node in get_tree().get_nodes_in_group(&"currency_panels"):
			var panel := node as CurrencyPanel
			if panel != null:
				panel.close()
		return
	_pending_open = false
	for node in get_tree().get_nodes_in_group(&"currency_panels"):
		var panel := node as CurrencyPanel
		if panel != null:
			panel._pending_open = false
	open()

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

## True while this panel owns the shared bottom-left slot — open
## OR still animating. The sibling pouch queues its open behind
## this going false.
static func slot_busy(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"inventory_panels"):
		var panel := node as InventoryPanel
		if panel != null and (panel.panel_open or panel._book_anim != BookAnim.CLOSED):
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
	_hide_tooltip()
	for child in _grid.get_children():
		child.queue_free()
	_slot_nodes.clear()
	if _inv == null:
		_selected = -1
		_cancel_drag()
		_refresh_pager()
		return
	var capacity := _inv.slot_capacity
	if _selected >= capacity:
		_selected = -1
	# Grid children are page-local; slot indices stay absolute so
	# Inventory ops and persistence never see the page offset.
	var base := _page * SLOTS_PER_PAGE
	for i in _page_slot_count():
		var slot := _make_slot(base + i)
		_grid.add_child(slot)
		_slot_nodes.append(slot)
	_refresh_pager()

## Slots the current page actually shows — full pages except a
## partial tail when capacity isn't a multiple of SLOTS_PER_PAGE.
func _page_slot_count() -> int:
	if _inv == null:
		return 0
	return clampi(_inv.slot_capacity - _page * SLOTS_PER_PAGE,
		0, SLOTS_PER_PAGE)

func _page_count() -> int:
	if _inv == null:
		return 1
	return int(ceil(float(_inv.slot_capacity) / SLOTS_PER_PAGE))

func _set_page(page: int) -> void:
	page = clampi(page, 0, _page_count() - 1)
	if page == _page:
		return
	_page = page
	_rebuild()

## Pager chrome: prev/next arrows disabled at the ends, one number
## button per page with the current one highlighted gold.
func _refresh_pager() -> void:
	if _prev_button == null:
		return
	var count := _page_count()
	_prev_button.disabled = _page <= 0
	_next_button.disabled = _page >= count - 1
	for child in _pages_box.get_children():
		child.queue_free()
	for i in count:
		var btn := _make_pager_button(str(i + 1))
		if i == _page:
			# Re-applied after style_button's own font_color.
			btn.add_theme_color_override(&"font_color",
				Color(0.95, 0.85, 0.55))
		btn.pressed.connect(_set_page.bind(i))
		_pages_box.add_child(btn)

## Sort button: merges partial stacks and packs everything to the
## front ordered by category/name — Inventory emits
## inventory_changed, which rebuilds the grid.
func _on_sort_pressed() -> void:
	_ensure_inventory()
	if _inv != null:
		_inv.sort_compact()

## Small outlined button for the pager row — readable over the
## dark hand art at the panel's bottom edge.
func _make_pager_button(label_text: String) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(16.0, 14.0)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_constant_override(&"outline_size", 2)
	btn.add_theme_color_override(&"font_outline_color",
		Color(0.05, 0.04, 0.08, 0.9))
	PixelUi.style_button(btn, true)
	return btn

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
		slot.mouse_entered.connect(_show_tooltip.bind(item_id))
		slot.mouse_exited.connect(_hide_tooltip)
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

func _show_tooltip(item_id: StringName) -> void:
	if _tooltip != null:
		_tooltip.show_for(item_id)

func _hide_tooltip() -> void:
	if _tooltip != null:
		_tooltip.hide_tip()

## Item icon: catalog texture when present, else the shared
## deterministic PixelUi placeholder swatch.
func _item_icon(item_id: StringName) -> Texture2D:
	return ItemCatalog.icon_texture(item_id)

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
	var base := _page * SLOTS_PER_PAGE
	for i in _slot_nodes.size():
		var panel := _slot_nodes[i] as Panel
		if panel != null and is_instance_valid(panel):
			panel.add_theme_stylebox_override(&"panel",
				_slot_style(base + i))

## Grid index under a canvas-space point, or -1 over gaps/outside.
## Uses the grid's canvas transform so CanvasLayer scaling stays
## correct; the 3px separations are not valid drop targets.
func _slot_index_at_point(global_pos: Vector2) -> int:
	if _inv == null or _grid == null:
		return -1
	var shown := _page_slot_count()
	var rows := int(ceil(float(shown) / GRID_COLUMNS))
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
	if index >= shown:
		return -1
	# Grid-local index -> absolute Inventory slot on this page.
	return _page * SLOTS_PER_PAGE + index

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
	_drag_zone = 0
	_drag_zone_t = 0.0
	if _inv == null or from < 0:
		_refresh_slot_styles()
		return
	if target < 0:
		target = from
	var entry: Variant = _inv.slot_at(from)
	if target == from:
		# Plain click: toggle selection on occupied slots,
		# deselect on empty ones — highlight only.
		if entry is Dictionary:
			_selected = -1 if _selected == from else from
		else:
			_selected = -1
		_refresh_slot_styles()
		return
	if not (entry is Dictionary) or drag_from < 0:
		# Drag from an empty slot is a no-op.
		_refresh_slot_styles()
		return
	var res := _inv.move_stack(from, target)
	if bool(res.get("ok", false)):
		_selected = -1
	if _drag_ghost != null:
		_drag_ghost.visible = false
	# move_stack emits inventory_changed -> _rebuild on success;
	# failures leave the grid untouched, so repaint styles either way.
	_refresh_slot_styles()

## Cross-page drag paging. While a stack is held, hovering a pager
## arrow flips the page once per entry; pushing the cursor past
## either side of the grid (inside a vertical band around it)
## auto-pages on a dwell timer so you can drag across all pages
## without releasing. The grid rect is page-invariant, so the zone
## math stays valid across rebuilds.
func _update_drag_paging(delta: float) -> void:
	_update_drag_paging_at(get_viewport().get_mouse_position(), delta)

## Position-parameterized core — _process feeds it the live cursor;
## tests feed it canvas-space points directly (warp_mouse is a
## no-op headless, so input simulation can't reach this code).
func _update_drag_paging_at(pos: Vector2, delta: float) -> void:
	var zone := 0
	var dwell := false
	# Hit-tests run in the same canvas-transform space
	# _slot_index_at_point uses for drop targets.
	if _prev_button != null and _canvas_rect(_prev_button).has_point(pos):
		zone = -1
	elif _next_button != null and _canvas_rect(_next_button).has_point(pos):
		zone = 1
	elif _grid != null:
		var grid_rect := _canvas_rect(_grid)
		var band_top := grid_rect.position.y - DRAG_EDGE_BAND
		var band_bottom := grid_rect.end.y + DRAG_EDGE_BAND
		if pos.y >= band_top and pos.y <= band_bottom:
			if pos.x < grid_rect.position.x:
				zone = -1
				dwell = true
			elif pos.x > grid_rect.end.x:
				zone = 1
				dwell = true
	if zone != _drag_zone:
		_drag_zone = zone
		_drag_zone_t = 0.0
		if zone != 0:
			_set_page(_page + zone)
	elif zone != 0 and dwell:
		_drag_zone_t += delta
		if _drag_zone_t >= DRAG_PAGE_DWELL:
			_drag_zone_t = 0.0
			_set_page(_page + zone)

## Control rect in canvas space — xf maps the control's local
## origin (top-left) already, so pair it with a zero-based rect;
## get_rect().position is parent-space and would double-apply.
func _canvas_rect(control: Control) -> Rect2:
	return control.get_global_transform_with_canvas() \
		* Rect2(Vector2.ZERO, control.size)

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
	_drag_zone = 0
	_drag_zone_t = 0.0
	if _drag_ghost != null:
		_drag_ghost.visible = false
	_refresh_slot_styles()

func _on_slot_right(index: int) -> void:
	var entry: Variant = _inv.slot_at(index)
	if not (entry is Dictionary):
		return
	var count := int(entry.get("count", 0))
	if count < 2:
		return
	var amount := int(count / 2.0)
	_inv.split_stack(index, amount)
	_rebuild()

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
# Book open/close animation
# ------------------------------------------------------------------

func _begin_open() -> void:
	_fit_to_viewport()
	_rebuild()
	if _book_frames.is_empty():
		# No anim art — instant show (headless/asset-less fallback).
		_root.visible = true
		_book_anim = BookAnim.OPEN
		return
	# Show the closed-book last frame, then slide in from wherever
	# the panel currently is — fully off-screen when reopening from
	# CLOSED, mid-exit position when interrupting a close slide.
	_set_book_frame(_book_frames.size() - 1)
	_slide_to = _docked_offsets()
	_slide_from = _offscreen_offsets(_slide_to) \
		if _book_anim == BookAnim.CLOSED else _docked_offsets()
	_apply_offsets(_slide_from)
	_root.visible = true
	_slide_t = 0.0
	_book_anim = BookAnim.OPENING

func _begin_close() -> void:
	_cancel_drag()
	if _book_frames.is_empty():
		_root.visible = false
		_book_anim = BookAnim.CLOSED
		return
	# Interrupting a slide-in: snap to the docked position so the
	# close animation doesn't play on a half-off-screen panel.
	if _book_anim == BookAnim.OPENING:
		_apply_offsets(_slide_to)
	_anim_frame = 0
	_anim_timer = 0.0
	_set_book_frame(0)
	_book_anim = BookAnim.CLOSING_BOOK

func _tick_book_animation(delta: float) -> void:
	# Slots + pager hide for the whole animation — only the book
	# art performs; they reappear once the book is fully open.
	var busy := _book_anim == BookAnim.OPENING \
		or _book_anim == BookAnim.OPENING_BOOK \
		or _book_anim == BookAnim.CLOSING_BOOK \
		or _book_anim == BookAnim.CLOSING_SLIDE
	if _grid != null:
		_grid.visible = not busy
	if _pager != null:
		_pager.visible = not busy
	match _book_anim:
		BookAnim.OPENING:
			_slide_t = minf(_slide_t + delta / BOOK_SLIDE_TIME, 1.0)
			_apply_offsets(_slide_from.lerp(_slide_to, _slide_t))
			if _slide_t >= 1.0:
				_anim_frame = _book_frames.size() - 1
				_anim_timer = 0.0
				_book_anim = BookAnim.OPENING_BOOK
		BookAnim.OPENING_BOOK:
			_anim_timer += delta
			if _anim_timer >= BOOK_FRAME_TIME:
				_anim_timer = 0.0
				_anim_frame = maxi(_anim_frame - 1, 0)
				_set_book_frame(_anim_frame)
				if _anim_frame == 0:
					_book_anim = BookAnim.OPEN
		BookAnim.CLOSING_BOOK:
			_anim_timer += delta
			if _anim_timer >= BOOK_FRAME_TIME:
				_anim_timer = 0.0
				_anim_frame = mini(_anim_frame + 1,
					_book_frames.size() - 1)
				_set_book_frame(_anim_frame)
				if _anim_frame >= _book_frames.size() - 1:
					# Last (closed) frame — slide the hand+book out.
					_slide_from = _docked_offsets()
					_slide_to = _offscreen_offsets(_slide_from)
					_slide_t = 0.0
					_book_anim = BookAnim.CLOSING_SLIDE
		BookAnim.CLOSING_SLIDE:
			_slide_t = minf(_slide_t + delta / BOOK_SLIDE_TIME, 1.0)
			_apply_offsets(_slide_from.lerp(_slide_to, _slide_t))
			if _slide_t >= 1.0:
				_root.visible = false
				_book_anim = BookAnim.CLOSED

func _set_book_frame(index: int) -> void:
	if _bg != null and index >= 0 and index < _book_frames.size():
		_bg.texture = _book_frames[index]

func _docked_offsets() -> Vector4:
	return Vector4(_root.offset_left, _root.offset_top,
		_root.offset_right, _root.offset_bottom)

## Off-screen bottom-left: far enough left that the right edge
## clears the screen, plus a downward drift so the hand exits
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

## Loads the Close Book frames as BOOK_REGION-cropped atlas
## textures, skipping fully transparent blanks. Empty result ->
## the panel falls back to instant show/hide.
func _load_book_frames() -> void:
	_book_frames.clear()
	var dir := DirAccess.open(BOOK_ANIM_DIR)
	if dir == null:
		return
	var names: Array[String] = []
	for file in dir.get_files():
		if file.ends_with(".png"):
			names.append(file)
	names.sort()
	for file_name in names:
		var tex := load(BOOK_ANIM_DIR.path_join(file_name)) as Texture2D
		if tex == null:
			continue
		var img := tex.get_image()
		if img == null or img.get_used_rect().size == Vector2i.ZERO:
			continue
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = BOOK_REGION
		_book_frames.append(atlas)

# ------------------------------------------------------------------
# UI construction (code-built, matching DisciplinePanel/CatalogPanel)
# ------------------------------------------------------------------

## The four item-cell styleboxes shared by every item grid (bag,
## chest loot): empty/filled/selected(gold)/drop(blue). ChestLootPanel
## reuses them so both UIs show identical cell art and state effects.
static func slot_styles() -> Dictionary:
	var empty := StyleBoxFlat.new()
	empty.bg_color = Color(0.07, 0.07, 0.11, 0.85)
	empty.border_color = Color(0.3, 0.28, 0.4, 0.8)
	empty.set_border_width_all(1)
	empty.set_corner_radius_all(2)
	empty.anti_aliasing = false

	var filled := empty.duplicate() as StyleBoxFlat
	filled.bg_color = Color(0.16, 0.14, 0.24, 0.95)
	filled.border_color = Color(0.55, 0.48, 0.35, 0.9)

	var selected := filled.duplicate() as StyleBoxFlat
	selected.border_color = Color(0.95, 0.85, 0.55, 1.0)
	selected.set_border_width_all(2)

	var drop := filled.duplicate() as StyleBoxFlat
	drop.border_color = Color(0.55, 0.85, 1.0, 1.0)
	drop.set_border_width_all(2)

	return {&"empty": empty, &"filled": filled,
		&"selected": selected, &"drop": drop}

func _build_styles() -> void:
	var styles := slot_styles()
	_slot_empty_style = styles[&"empty"]
	_slot_filled_style = styles[&"filled"]
	_slot_selected_style = styles[&"selected"]
	_slot_drop_style = styles[&"drop"]

func _build_ui() -> void:
	# Corner-docked Panel: the book PNG (or the flat PixelUi
	# fallback) IS the chrome — no PanelContainer/9-patch.
	_root = Panel.new()
	_root.name = "InventoryPanelRoot"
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
	_load_book_frames()

	var margin := MarginContainer.new()
	# Inset keeps the 7-column grid on the parchment pages; the
	# bottom pager lands on the skeleton hand (outlined buttons).
	for side in [&"margin_left", &"margin_right"]:
		margin.add_theme_constant_override(side, 10)
	margin.add_theme_constant_override(&"margin_top", 8)
	margin.add_theme_constant_override(&"margin_bottom", 8)
	_root.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 2)
	margin.add_child(vbox)

	# All 20 slots fit without scrolling. The wrapper's height is
	# chosen so the 102px grid centers on PAGE_CENTER_Y — the
	# middle of the parchment spread — keeping every slot on the
	# pages and clear of the hand below.
	# Asymmetric side margins nudge the centered grid GRID_SHIFT_X
	# px right of the page spread's center line. The wrapper's
	# height centers the 102px grid on PAGE_CENTER_Y — the middle
	# of the parchment — keeping every slot on the pages.
	var grid_wrap := MarginContainer.new()
	grid_wrap.add_theme_constant_override(&"margin_left",
		int(16.0 + GRID_SHIFT_X * 2.0))
	grid_wrap.add_theme_constant_override(&"margin_right", 16)
	grid_wrap.custom_minimum_size = Vector2(0.0,
		(PAGE_CENTER_Y - 8.0) * 2.0)
	grid_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(grid_wrap)

	var grid_center := CenterContainer.new()
	grid_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid_wrap.add_child(grid_center)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.add_theme_constant_override(&"h_separation", 2)
	_grid.add_theme_constant_override(&"v_separation", 2)
	grid_center.add_child(_grid)

	# Expanding spacer pins the pager to the panel's bottom edge —
	# over the hand, hence the outlined light-on-dark buttons.
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(spacer)

	_pager = CenterContainer.new()
	_pager.custom_minimum_size = Vector2(0.0, 16.0)
	_pager.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_pager)

	var pager_row := HBoxContainer.new()
	pager_row.add_theme_constant_override(&"separation", 4)
	pager_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pager.add_child(pager_row)

	_sort_button = _make_pager_button("Sort")
	_sort_button.pressed.connect(_on_sort_pressed)
	pager_row.add_child(_sort_button)

	_prev_button = _make_pager_button("<")
	_prev_button.pressed.connect(func() -> void: _set_page(_page - 1))
	pager_row.add_child(_prev_button)

	_pages_box = HBoxContainer.new()
	_pages_box.add_theme_constant_override(&"separation", 2)
	_pages_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pager_row.add_child(_pages_box)

	_next_button = _make_pager_button(">")
	_next_button.pressed.connect(func() -> void: _set_page(_page + 1))
	pager_row.add_child(_next_button)

	_close_button = _make_pager_button("X")
	_close_button.pressed.connect(close)
	pager_row.add_child(_close_button)

	_fit_to_viewport()
	_build_drag_ghost()
	_tooltip = ItemTooltip.new()
	_tooltip.name = "ItemTooltip"
	add_child(_tooltip)

## Book background: AtlasTexture cropped to the illustration's
## content bbox (BOOK_REGION — transparent margins only, hand
## included), stretched to the panel. Missing art falls back to
## the shared flat PixelUi panel stylebox — headless and
## asset-less runs keep working unchanged.
func _build_background() -> void:
	var tex := load(BOOK_TEX_PATH) as Texture2D
	if tex == null:
		_root.add_theme_stylebox_override(&"panel",
			PixelUi.make_panel_stylebox())
		return
	# The book art IS the chrome — Panel's default theme stylebox
	# would draw a dark rounded box behind it, so empty it out.
	_root.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	var atlas := AtlasTexture.new()
	atlas.atlas = tex
	atlas.region = BOOK_REGION
	_bg = TextureRect.new()
	_bg.name = "BookBackground"
	_bg.texture = atlas
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_SCALE
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.nearest(_bg)
	_root.add_child(_bg)
	_root.move_child(_bg, 0)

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

## Corner-docked fit: the panel keeps its bottom-left anchors and
## only shrinks when the viewport is smaller than the widget —
## same clamp rule as the old centered version, new corner math.
func _fit_to_viewport() -> void:
	var vp := get_viewport().get_visible_rect().size
	var w := minf(PANEL_WIDTH, maxf(vp.x - 16.0, 160.0))
	var h := minf(PANEL_HEIGHT, maxf(vp.y - 16.0, 110.0))
	_root.offset_left = EDGE_MARGIN
	_root.offset_top = -EDGE_MARGIN - h
	_root.offset_right = EDGE_MARGIN + w
	_root.offset_bottom = -EDGE_MARGIN
	_root.custom_minimum_size = Vector2(w, h)
