extends SceneTree

## Smoke test for InventoryPanel (Phase 3): the I-key CanvasLayer
## renders the live Inventory node — no data copy — and routes every
## mutation through the Inventory API. Bare fixture: a scratch
## FloorSaveSystem.save_root, one Inventory, one InventoryPanel.
## Mouse presses emit on the slot's gui_input signal; releases go
## through the panel's _input with global_position at the target
## slot's center — the same call path real input takes. Keys go
## through _unhandled_input.

const MAT := &"test_material"    # stack_max 10
const RELIC := &"test_relic"      # stack_max 1
const HERB := &"test_herb"        # stack_max 30
const SCRATCH_ROOT := "user://smoke_inventory_panel"

var _frames := 0
var _failures: Array[String] = []
var _inv: Inventory
var _panel: InventoryPanel

func _initialize() -> void:
	FloorSaveSystem.save_root = SCRATCH_ROOT
	_remove_dir_contents(SCRATCH_ROOT)

func _setup() -> void:
	_inv = Inventory.new()
	_inv.name = "Inventory"
	# Mirrors WorldBootstrap: 3 pages x 28 slots.
	_inv.slot_capacity = 84
	root.add_child(_inv)
	_panel = InventoryPanel.new()
	_panel.name = "InventoryPanel"
	root.add_child(_panel)

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		_setup()
	# Checks run on frame 3 — container layout and canvas transforms
	# need a couple of idle frames before slot-center math is real.
	if _frames == 3:
		_run_checks()
	# Cross-page drag runs a frame later: _run_checks fires many
	# _rebuilds in one frame, so queue_free'd slot/pager children
	# still inflate container minimums and nothing has re-sorted —
	# button/grid rects are only real once the tree settles.
	if _frames == 4:
		_run_cross_page()
	if _frames < 5:
		return false
	if is_instance_valid(_panel):
		_panel.queue_free()
	if is_instance_valid(_inv):
		_inv.queue_free()
	_report()
	quit()
	return true

func _report() -> void:
	if _failures.is_empty():
		print("INVENTORY_PANEL_SMOKE: OK")
	else:
		print("INVENTORY_PANEL_SMOKE: FAILED (%d)" % _failures.size())
		for failure in _failures:
			print("  FAIL: %s" % failure)

func _remove_dir_contents(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for sub in dir.get_directories():
		_remove_dir_contents(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))

# ------------------------------------------------------------------
# Input helpers — drive the panel exactly like real input does.
# ------------------------------------------------------------------

func _key(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	return ev

## Canvas position of a slot's center — the same pitch math the
## panel uses, through the grid's real canvas transform.
## `index` is PAGE-LOCAL (0..19); the panel maps it to the absolute
## Inventory slot via _page * SLOTS_PER_PAGE.
func _slot_center(index: int) -> Vector2:
	var col := index % InventoryPanel.GRID_COLUMNS
	var row := floori(float(index) / InventoryPanel.GRID_COLUMNS)
	var sep := float(_panel._grid.get_theme_constant(&"h_separation"))
	var vsep := float(_panel._grid.get_theme_constant(&"v_separation"))
	var local := Vector2(
		col * (InventoryPanel.SLOT_SIZE + sep) + InventoryPanel.SLOT_SIZE * 0.5,
		row * (InventoryPanel.SLOT_SIZE + vsep) + InventoryPanel.SLOT_SIZE * 0.5)
	return _panel._grid.get_global_transform_with_canvas() * local

## Press goes through the slot's gui_input signal (what the
## viewport calls for real presses); release goes through the
## panel's _input with global_position at the target slot's
## center — the same values a hardware release would carry.
func _press(index: int, button := MOUSE_BUTTON_LEFT) -> void:
	var slot := _slot_node(index)
	_expect(slot != null, "slot %d should exist" % index)
	if slot == null:
		return
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = true
	ev.global_position = _slot_center(index)
	slot.gui_input.emit(ev)

func _release(index: int, button := MOUSE_BUTTON_LEFT) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = false
	ev.global_position = _slot_center(index)
	_panel._input(ev)

## Click = press+release on the same slot (select/deselect).
func _click(index: int) -> void:
	_press(index)
	_release(index)

## Drag = press on `from`, release over `to`.
func _drag(from: int, to: int) -> void:
	_press(from)
	_release(to)

func _right_click(index: int) -> void:
	_press(index, MOUSE_BUTTON_RIGHT)

## Rebuilds queue_free old slots, which linger in get_children()
## until frame end — and their names still collide, so Godot
## auto-renames the fresh slots. Live children stay in slot order,
## so index into the non-queued subset instead.
func _slot_node(index: int) -> Control:
	var live: Array = []
	for child in _panel._grid.get_children():
		if not child.is_queued_for_deletion():
			live.append(child)
	return live[index] as Control if index < live.size() else null

## Live (not queue_free'd) slot count — rebuilds queue_free old
## children, so raw get_child_count() over-counts mid-frame.
func _live_slots() -> int:
	var n := 0
	for child in _panel._grid.get_children():
		if not child.is_queued_for_deletion():
			n += 1
	return n

func _slot_has_icon(index: int) -> bool:
	var slot := _slot_node(index)
	if slot == null:
		return false
	for child in slot.get_children():
		if child is TextureRect:
			return true
	return false

func _slot_count_text(index: int) -> String:
	var slot := _slot_node(index)
	if slot == null:
		return ""
	for child in slot.get_children():
		if child is Label:
			return (child as Label).text
	return ""

func _run_checks() -> void:
	# --- Panel finds the Inventory and renders one page of
	# SLOTS_PER_PAGE (20) slots; 60 capacity = 3 pages. ---
	_panel.open()
	_expect(_panel.panel_open, "I-key path: open() should set panel_open")
	_expect(_live_slots() == InventoryPanel.SLOTS_PER_PAGE,
		"panel should render SLOTS_PER_PAGE (%d) slots per page, got %d"
		% [InventoryPanel.SLOTS_PER_PAGE, _live_slots()])
	_expect(_panel._page_count() == 3,
		"84 slots should give 3 pages, got %d" % _panel._page_count())
	_expect(InventoryPanel.any_open(self),
		"any_open should report the open panel")

	# --- I toggles closed; Esc also closes (tested via open->I). ---
	_panel._unhandled_input(_key(KEY_I))
	_expect(not _panel.panel_open, "I should toggle the panel closed")
	_expect(not InventoryPanel.any_open(self),
		"any_open should clear after close")
	_panel.open()

	# --- 4. Empty slots render empty: no icon, no count label. ---
	_expect(not _slot_has_icon(0), "empty slot should have no icon")
	_expect(_slot_count_text(0) == "", "empty slot should have no count")

	# --- 5. Occupied slot renders icon + stack count; info area
	# shows the selected item. ---
	_inv.add_item(MAT, 7)
	_inv.add_item(RELIC, 1)
	_expect(_slot_has_icon(0), "occupied slot should show an icon")
	_expect(_slot_count_text(0) == "7",
		"stackable slot should show its count, got '%s'"
		% _slot_count_text(0))
	_expect(_slot_count_text(1) == "",
		"non-stackable slot should show no count label")

	# --- 6. Click-select: press+release on occupied slot 0 toggles
	# the selection highlight; clicking again deselects. ---
	_click(0)
	_expect(_panel._selected == 0, "clicking an occupied slot should select it")
	_click(0)
	_expect(_panel._selected == -1,
		"clicking the selected slot should deselect")

	# --- 7. Drag to empty slot: drag relic slot 1 -> empty slot 5.
	# Click only selects for info now — moves are drags. The ghost
	# shows the held stack while the button is down. ---
	_press(1)
	_expect(_panel._drag_ghost.visible,
		"drag ghost should appear while a stack is held")
	_expect(_panel._drag_count.text == "",
		"non-stackable ghost should show no count")
	_release(5)
	_expect(not _panel._drag_ghost.visible,
		"drag ghost should hide on release")
	_expect(_inv.slot_at(1) == null and _inv.slot_at(5) is Dictionary \
		and _inv.slot_at(5).get("item_id") == RELIC,
		"drag to empty slot should relocate the stack")
	_expect(_panel._selected == -1, "selection should clear after a drag")

	# --- 8. Same-item merge: slot 0 holds 7 MAT; split 3 into slot 1,
	# then drag slot 1 onto slot 0 -> merges back to 7. ---
	var split_res := _inv.split_stack(0, 3)
	_expect(bool(split_res.get("ok", false)), "split_stack setup should succeed")
	_expect(_inv.count_of(MAT) == 7, "split should preserve total count")
	_drag(1, 0)
	var slot0: Variant = _inv.slot_at(0)
	_expect(slot0 is Dictionary and int(slot0.get("count", 0)) == 7 \
		and _inv.slot_at(1) == null,
		"same-item drag should merge up to stack_max, got slot0=%s"
		% str(slot0))

	# --- 9. Different-item swap: drag slot 0 MAT onto slot 5 RELIC
	# -> contents exchange. Stackable ghost shows the count. ---
	_press(0)
	_expect(_panel._drag_count.text == "7",
		"stackable ghost should show the stack count, got '%s'"
		% _panel._drag_count.text)
	_release(5)
	var s0: Variant = _inv.slot_at(0)
	var s5: Variant = _inv.slot_at(5)
	_expect(s0 is Dictionary and s0.get("item_id") == RELIC \
		and s5 is Dictionary and s5.get("item_id") == MAT \
		and int(s5.get("count", 0)) == 7,
		"different-item move should swap stacks")

	# --- 10. Split via right-click: slot 5 MAT(7) -> halves. ---
	_right_click(5)
	var split_found := false
	for i in _inv.slots.size():
		var s: Variant = _inv.slot_at(i)
		if s is Dictionary and s.get("item_id") == MAT \
				and int(s.get("count", 0)) == 3:
			split_found = true
	_expect(split_found, "right-click should split the stack in half")
	_expect(_inv.count_of(MAT) == 7, "split must preserve total count")

	# --- 11. Invalid ops leave the inventory unchanged: drag FROM
	# an empty slot is a no-op, and right-click on the single RELIC
	# (count 1) errors without touching state. ---
	var before := _inv.to_dict()
	_drag(2, 0)   # slot 2 is empty — nothing may move
	var relic_slot := -1
	for i in _inv.slots.size():
		var s: Variant = _inv.slot_at(i)
		if s is Dictionary and s.get("item_id") == RELIC:
			relic_slot = i
	_right_click(relic_slot)
	_expect(str(_inv.to_dict()) == str(before),
		"invalid drags/clicks must not change the inventory")

	# --- 12. Panel conflicts: a second modal panel blocks I. ---
	var other := DisciplinePanel.new()
	other.name = "DisciplinePanel"
	root.add_child(other)
	other.panel_open = true
	_expect(_panel._can_open() == false,
		"_can_open must refuse while another panel is open")
	_panel.close()
	_panel._unhandled_input(_key(KEY_I))
	_expect(not _panel.panel_open,
		"I must not open the inventory while DisciplinePanel is up")
	other.panel_open = false
	other.queue_free()
	_panel._unhandled_input(_key(KEY_I))
	_expect(_panel.panel_open, "I should reopen once conflicts clear")

	# --- 12b. Pages: next arrow advances, page numbers jump, the
	# grid shows that page's absolute slots, and drags still hit
	# the right Inventory indices. ---
	_panel._set_page(0)
	_expect(_panel._prev_button.disabled,
		"prev arrow should be disabled on the first page")
	_expect(not _panel._next_button.disabled,
		"next arrow should be enabled when more pages exist")
	# Absolute slot 33 = page 1 (0-based), local slot 5.
	_inv.slots[33] = {"item_id": MAT, "count": 2}
	_panel._set_page(1)
	_expect(_live_slots() == InventoryPanel.SLOTS_PER_PAGE,
		"page 2 should still render a full page of slots")
	_expect(_slot_has_icon(5) and _slot_count_text(5) == "2",
		"page 2 local slot 5 should show absolute slot 33's stack")
	_expect(not _slot_has_icon(0),
		"page 2 local slot 0 is absolute slot 28 — should be empty")
	# Drag local 5 -> local 0 on page 2 moves absolute 33 -> 28.
	_drag(5, 0)
	_expect(_inv.slot_at(33) == null \
		and _inv.slot_at(28) is Dictionary \
		and _inv.slot_at(28).get("item_id") == MAT \
		and int(_inv.slot_at(28).get("count", 0)) == 2,
		"page-2 drag should move absolute slots 33 -> 28")
	# Number button jumps straight to page 3; next arrow is
	# disabled at the last page.
	_panel._set_page(2)
	_expect(_panel._next_button.disabled,
		"next arrow should be disabled on the last page")
	_expect(not _slot_has_icon(0), "page 3 should start empty")
	_panel._set_page(0)
	_expect(_slot_has_icon(0), "back on page 1 slot 0 should show an icon")

	# --- 13. Persistence survives UI mutations: character.json
	# already flushed via inventory_changed; a fresh Inventory node
	# (new "session") loads identical contents. ---
	var inv2 := Inventory.new()
	inv2.name = "Inventory2"
	inv2.slot_capacity = 84
	root.add_child(inv2)
	_expect(inv2.count_of(MAT) == _inv.count_of(MAT) \
		and inv2.count_of(RELIC) == _inv.count_of(RELIC),
		"UI-driven mutations should persist and reload identically")
	inv2.queue_free()

## --- 14. Cross-page drag -------------------------------------
## Runs on frame 4 (see _process) once layout has settled. While a
## stack is held, the cursor past the grid's side edge auto-pages
## on a dwell timer, and hovering a pager arrow flips once per
## entry. Positions go through _update_drag_paging_at — warp_mouse
## can't move the cursor headless, but this is the same code
## _process feeds.
func _run_cross_page() -> void:
	_panel._set_page(0)
	_inv.slots[10] = {"item_id": MAT, "count": 4}
	_press(10)
	_expect(_panel._drag_from == 10, "occupied slot should arm a drag")
	var grid_rect := _panel._canvas_rect(_panel._grid)
	var right_edge := Vector2(grid_rect.end.x + 20.0,
		grid_rect.get_center().y)
	# Entering the right edge flips immediately (page 0 -> 1).
	_panel._update_drag_paging_at(right_edge, 0.016)
	_expect(_panel._page == 1,
		"cursor past the grid's right edge should flip to page 2")
	_expect(_panel._drag_from == 10,
		"page flip must not cancel the armed drag")
	# Holding the edge keeps flipping on the dwell timer
	# (page 1 -> 2, the last page).
	_panel._update_drag_paging_at(right_edge,
		InventoryPanel.DRAG_PAGE_DWELL + 0.01)
	_expect(_panel._page == 2,
		"holding the edge should auto-page again after the dwell")
	# Pager arrows are edge-triggered: prev flips back to page 2,
	# next returns to page 3 — once per entry, no dwell repeat.
	var prev_rect := _panel._canvas_rect(_panel._prev_button)
	_panel._update_drag_paging_at(prev_rect.get_center(), 0.016)
	_expect(_panel._page == 1,
		"prev arrow mid-drag should flip back a page")
	var next_rect := _panel._canvas_rect(_panel._next_button)
	_panel._update_drag_paging_at(next_rect.get_center(), 0.016)
	_expect(_panel._page == 2,
		"next arrow mid-drag should flip forward a page")
	# Drop on page-3 local slot 3 = absolute 59 while the drag is
	# still armed from page-1 slot 10.
	_release(3)
	_expect(_inv.slot_at(10) == null \
		and _inv.slot_at(59) is Dictionary \
		and _inv.slot_at(59).get("item_id") == MAT \
		and int(_inv.slot_at(59).get("count", 0)) == 4,
		"cross-page drag should move absolute slot 10 -> 59")
	_expect(not _panel._drag_ghost.visible,
		"drag ghost should hide after the cross-page drop")
	_expect(_panel._drag_zone == 0,
		"drag zone state should reset after release")

	# --- 15. Sort + close buttons ---
	# Scramble known entries, press Sort: stackables merge to the
	# fewest stacks and everything packs to the front ordered by
	# (category, display_name) — material/Herb, material/Material,
	# then relic.
	for i in _inv.slots.size():
		_inv.slots[i] = null
	_inv.slots[5] = {"item_id": HERB, "count": 4}
	_inv.slots[11] = {"item_id": HERB, "count": 8}
	_inv.slots[2] = {"item_id": MAT, "count": 3}
	_inv.slots[7] = {"item_id": MAT, "count": 6}
	_inv.slots[9] = {"item_id": RELIC, "count": 1}
	_panel._sort_button.pressed.emit()
	_expect(_inv.slot_at(0) is Dictionary \
		and _inv.slot_at(0).get("item_id") == HERB \
		and int(_inv.slot_at(0).get("count", 0)) == 12,
		"sort should merge herbs into one 12-stack at slot 0")
	_expect(_inv.slot_at(1) is Dictionary \
		and _inv.slot_at(1).get("item_id") == MAT \
		and int(_inv.slot_at(1).get("count", 0)) == 9,
		"sort should merge materials into one 9-stack at slot 1")
	_expect(_inv.slot_at(2) is Dictionary \
		and _inv.slot_at(2).get("item_id") == RELIC,
		"sort should place the relic at slot 2")
	_expect(_inv.slot_at(3) == null,
		"sort should compact — slot 3 stays empty")
	# X closes the panel through the same path as I/Esc.
	_panel._close_button.pressed.emit()
	_expect(not _panel.panel_open,
		"X button should close the inventory panel")
