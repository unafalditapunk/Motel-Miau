class_name FloorEditor
extends Node2D

## Creation Mode: a global floor-layout editor. While active it draws an
## isometric grid over the ENTIRE floor's world-cell space — including
## empty areas with no rooms — shades registered room bounds as occupied,
## highlights the cell under the cursor, and detaches the camera from
## the player for free pan/zoom navigation.
##
## The grid is a lightweight _draw() overlay; no Room or RoomCell nodes
## are created for empty space. Two views: GRID (grid + occupancy) and
## ROOMS (editor hidden, rooms shown normally with neighborhood
## emphasis suspended so every room is visible).
##
## Mode flow: Q cycles Normal -> Build Mode (BlockPlacementController
## construction_mode) -> Creation Mode -> Administration Mode ->
## Normal, and E still enters Administration from Creation. Escape
## always returns to Normal (Build Mode included). Leaving Build
## Mode exits Creation Mode entirely.
## Player movement and object placement are blocked via
## FloorEditor.any_active() checks in Player and
## BlockPlacementController.

enum ViewMode { GRID, ROOMS }
## Editing tool: NONE = camera/navigation only, CREATE_ROOM = drag a
## rectangle on the global grid to define a new room's bounds.
## BATTLE_ALLY/BATTLE_ENEMY are Administration-Mode-only tools that
## mark room-local cells where allies/enemies may start a fight.
enum Tool { NONE, CREATE_ROOM, SPAWN, PORTAL, BATTLE_ALLY, BATTLE_ENEMY }
enum SelectionValidity { VALID, OVERLAP, ISOLATED, DISCONNECTED, INVALID }

const GROUP := &"floor_editor"
const HUD_LAYER := 67
const PANEL_LAYER := 68
const VIEW_TOGGLE_KEY := KEY_V
const RESET_VIEW_KEY := KEY_B
const CREATE_TOOL_KEY := KEY_C
const SPAWN_TOOL_KEY := KEY_G
const PORTAL_TOOL_KEY := KEY_H
const CONFIRM_KEY := KEY_X
## Sanity cap per axis; the coordinate space itself stays unbounded.
const MAX_ROOM_DIMENSION := 1024
## Min cells per axis — shared rule lives on Floor.
const MIN_ROOM_DIMENSION := Floor.MIN_ROOM_DIMENSION
## Max cells drawn per axis; guards against pathological zoom-outs.
const MAX_DRAW_AXIS := 1024
## Cursor-cell hover tiles (iso art): green = free cell, orange =
## room-occupied cell, red = pending shape is invalid.
const HOVER_POSITIVE_TEXTURE := preload("res://Assets/Sprites/Hover Tiles/positive_iso.png")
const HOVER_BLOCKED_TEXTURE := preload("res://Assets/Sprites/Hover Tiles/blocked_iso.png")
const HOVER_WARNING_TEXTURE := preload("res://Assets/Sprites/Hover Tiles/warning_iso.png")
## Iso room-outline tiles (green "valid" set). A cell draws one tile:
## a side tile per exposed edge, a corner tile when two adjacent edges
## meet. Missing pieces are generated flips of the three authored
## tiles (down_left_side / left_corner / bottom_corner).
const ROOM_TILE_UP_LEFT := preload("res://Assets/Sprites/Rooms/up_left_side_valid_iso.png")
const ROOM_TILE_UP_RIGHT := preload("res://Assets/Sprites/Rooms/up_right_side_valid_iso.png")
const ROOM_TILE_DOWN_LEFT := preload("res://Assets/Sprites/Rooms/down_left_side_valid_iso.png")
const ROOM_TILE_DOWN_RIGHT := preload("res://Assets/Sprites/Rooms/down_right_side_valid_iso.png")
const ROOM_TILE_TOP_CORNER := preload("res://Assets/Sprites/Rooms/top_corner_valid_iso.png")
const ROOM_TILE_RIGHT_CORNER := preload("res://Assets/Sprites/Rooms/right_corner_valid_iso.png")
const ROOM_TILE_BOTTOM_CORNER := preload("res://Assets/Sprites/Rooms/bottom_corner_valid_iso.png")
const ROOM_TILE_LEFT_CORNER := preload("res://Assets/Sprites/Rooms/left_corner_valid_iso.png")
## Inner (concave) corner marks for reflex vertices — a notch where 3
## of the 4 cells around a grid vertex are occupied. Only a tiny mark
## at the vertex; drawn on a neighboring cell that has no edge tile.
const ROOM_TILE_LEFT_INNER := preload("res://Assets/Sprites/Rooms/left_inner_corner_valid_iso.png")
const ROOM_TILE_TOP_INNER := preload("res://Assets/Sprites/Rooms/top_inner_corner_valid_iso.png")
const ROOM_TILE_RIGHT_INNER := preload("res://Assets/Sprites/Rooms/right_inner_corner_valid_iso.png")
const ROOM_TILE_BOTTOM_INNER := preload("res://Assets/Sprites/Rooms/bottom_inner_corner_valid_iso.png")
## Blue "room" set for already-placed rooms — same layouts as the
## green valid set so existing rooms read differently from pending
## creations. Missing pieces are generated flips like the valid set.
const ROOM_TILE_UP_LEFT_SET := preload("res://Assets/Sprites/Rooms/up_left_side_room_iso.png")
const ROOM_TILE_UP_RIGHT_SET := preload("res://Assets/Sprites/Rooms/up_right_side_room_iso.png")
const ROOM_TILE_DOWN_LEFT_SET := preload("res://Assets/Sprites/Rooms/down_left_side_room_iso.png")
const ROOM_TILE_DOWN_RIGHT_SET := preload("res://Assets/Sprites/Rooms/down_right_side_room_iso.png")
const ROOM_TILE_TOP_CORNER_SET := preload("res://Assets/Sprites/Rooms/top_corner_room_iso.png")
const ROOM_TILE_RIGHT_CORNER_SET := preload("res://Assets/Sprites/Rooms/right_corner_room_iso.png")
const ROOM_TILE_BOTTOM_CORNER_SET := preload("res://Assets/Sprites/Rooms/bottom_corner_room_iso.png")
const ROOM_TILE_LEFT_CORNER_SET := preload("res://Assets/Sprites/Rooms/left_corner_room_iso.png")
const ROOM_TILE_LEFT_INNER_SET := preload("res://Assets/Sprites/Rooms/left_inner_corner_room_iso.png")
const ROOM_TILE_TOP_INNER_SET := preload("res://Assets/Sprites/Rooms/top_inner_corner_room_iso.png")
const ROOM_TILE_RIGHT_INNER_SET := preload("res://Assets/Sprites/Rooms/right_inner_corner_room_iso.png")
const ROOM_TILE_BOTTOM_INNER_SET := preload("res://Assets/Sprites/Rooms/bottom_inner_corner_room_iso.png")
## Orange "blocked" set for invalid pending shapes (overlap, isolated,
## disconnected). Same 12-tile layout as the valid/room sets; the
## authored pieces are flips/rotations of the three sources.
const BLOCKED_TILE_UP_LEFT := preload("res://Assets/Sprites/Rooms/up_left_side_blocked_iso.png")
const BLOCKED_TILE_UP_RIGHT := preload("res://Assets/Sprites/Rooms/up_right_side_blocked_iso.png")
const BLOCKED_TILE_DOWN_LEFT := preload("res://Assets/Sprites/Rooms/down_left_side_blocked_iso.png")
const BLOCKED_TILE_DOWN_RIGHT := preload("res://Assets/Sprites/Rooms/down_right_side_blocked_iso.png")
const BLOCKED_TILE_TOP_CORNER := preload("res://Assets/Sprites/Rooms/top_corner_blocked_iso.png")
const BLOCKED_TILE_RIGHT_CORNER := preload("res://Assets/Sprites/Rooms/right_corner_blocked_iso.png")
const BLOCKED_TILE_BOTTOM_CORNER := preload("res://Assets/Sprites/Rooms/bottom_corner_blocked_iso.png")
const BLOCKED_TILE_LEFT_CORNER := preload("res://Assets/Sprites/Rooms/left_corner_blocked_iso.png")
const BLOCKED_TILE_TOP_INNER := preload("res://Assets/Sprites/Rooms/top_inner_corner_blocked_iso.png")
const BLOCKED_TILE_RIGHT_INNER := preload("res://Assets/Sprites/Rooms/right_inner_corner_blocked_iso.png")
const BLOCKED_TILE_BOTTOM_INNER := preload("res://Assets/Sprites/Rooms/bottom_inner_corner_blocked_iso.png")
const BLOCKED_TILE_LEFT_INNER := preload("res://Assets/Sprites/Rooms/left_inner_corner_blocked_iso.png")
## Red "warning" set for invalid pending shapes (bad size etc.).
const WARNING_TILE_UP_LEFT := preload("res://Assets/Sprites/Rooms/up_left_side_warning_iso.png")
const WARNING_TILE_UP_RIGHT := preload("res://Assets/Sprites/Rooms/up_right_side_warning_iso.png")
const WARNING_TILE_DOWN_LEFT := preload("res://Assets/Sprites/Rooms/down_left_side_warning_iso.png")
const WARNING_TILE_DOWN_RIGHT := preload("res://Assets/Sprites/Rooms/down_right_side_warning_iso.png")
const WARNING_TILE_TOP_CORNER := preload("res://Assets/Sprites/Rooms/top_corner_warning_iso.png")
const WARNING_TILE_RIGHT_CORNER := preload("res://Assets/Sprites/Rooms/right_corner_warning_iso.png")
const WARNING_TILE_BOTTOM_CORNER := preload("res://Assets/Sprites/Rooms/bottom_corner_warning_iso.png")
const WARNING_TILE_LEFT_CORNER := preload("res://Assets/Sprites/Rooms/left_corner_warning_iso.png")
const WARNING_TILE_TOP_INNER := preload("res://Assets/Sprites/Rooms/top_inner_corner_warning_iso.png")
const WARNING_TILE_RIGHT_INNER := preload("res://Assets/Sprites/Rooms/right_inner_corner_warning_iso.png")
const WARNING_TILE_BOTTOM_INNER := preload("res://Assets/Sprites/Rooms/bottom_inner_corner_warning_iso.png")
const WARNING_TILE_LEFT_INNER := preload("res://Assets/Sprites/Rooms/left_inner_corner_warning_iso.png")
## Special warning tiles for masks the 12-piece set can't express:
## 3-edge dead ends (c_open, one per open side), opposite-edge
## corridors (h_open, both diagonals), and the isolated 1x1 cell.
const WARNING_C_OPEN_MISSING_LL := preload("res://Assets/Sprites/Rooms/down_left_c_open_side_warning_iso.png")
const WARNING_C_OPEN_MISSING_LR := preload("res://Assets/Sprites/Rooms/c_open_missing_lr_warning_iso.png")
const WARNING_C_OPEN_MISSING_UR := preload("res://Assets/Sprites/Rooms/c_open_missing_ur_warning_iso.png")
const WARNING_C_OPEN_MISSING_UL := preload("res://Assets/Sprites/Rooms/c_open_missing_ul_warning_iso.png")
const WARNING_H_OPEN_A := preload("res://Assets/Sprites/Rooms/down_left_h_open_side_warning_iso.png")
const WARNING_H_OPEN_B := preload("res://Assets/Sprites/Rooms/up_left_h_open_side_warning_iso.png")
const WARNING_FULL := preload("res://Assets/Sprites/Rooms/full_open_side_warning_iso.png")
## Solid fill diamond (room blue, no edges) drawn under every cell of
## a placed room so rooms read as filled shapes beneath the edge art.
const NO_BORDER_ROOM_TEXTURE := preload("res://Assets/Sprites/Rooms/no_border_room_iso.png")
## Spawn-point marker drawn on each of the floor's spawn cells
## (Floor.spawn_points — global world cells inside room footprints).
const SPAWN_TEXTURE := preload("res://Assets/Sprites/Rooms/spawn_cell_iso.png")
## Tile palettes: 0 = valid (pending shape), 1 = room (placed),
## 2 = blocked (overlap/isolated/disconnected), 3 = warning (invalid).
const PALETTE_VALID := 0
const PALETTE_ROOM := 1
const PALETTE_BLOCKED := 2
const PALETTE_WARNING := 3
const SIDE_TILES := [
	[ROOM_TILE_UP_LEFT, ROOM_TILE_UP_RIGHT, ROOM_TILE_DOWN_RIGHT, ROOM_TILE_DOWN_LEFT],
	[ROOM_TILE_UP_LEFT_SET, ROOM_TILE_UP_RIGHT_SET, ROOM_TILE_DOWN_RIGHT_SET, ROOM_TILE_DOWN_LEFT_SET],
	[BLOCKED_TILE_UP_LEFT, BLOCKED_TILE_UP_RIGHT, BLOCKED_TILE_DOWN_RIGHT, BLOCKED_TILE_DOWN_LEFT],
	[WARNING_TILE_UP_LEFT, WARNING_TILE_UP_RIGHT, WARNING_TILE_DOWN_RIGHT, WARNING_TILE_DOWN_LEFT],
]
const CORNER_TILES := [
	[ROOM_TILE_TOP_CORNER, ROOM_TILE_RIGHT_CORNER, ROOM_TILE_BOTTOM_CORNER, ROOM_TILE_LEFT_CORNER],
	[ROOM_TILE_TOP_CORNER_SET, ROOM_TILE_RIGHT_CORNER_SET, ROOM_TILE_BOTTOM_CORNER_SET, ROOM_TILE_LEFT_CORNER_SET],
	[BLOCKED_TILE_TOP_CORNER, BLOCKED_TILE_RIGHT_CORNER, BLOCKED_TILE_BOTTOM_CORNER, BLOCKED_TILE_LEFT_CORNER],
	[WARNING_TILE_TOP_CORNER, WARNING_TILE_RIGHT_CORNER, WARNING_TILE_BOTTOM_CORNER, WARNING_TILE_LEFT_CORNER],
]
const INNER_TILES := [
	[ROOM_TILE_TOP_INNER, ROOM_TILE_RIGHT_INNER, ROOM_TILE_BOTTOM_INNER, ROOM_TILE_LEFT_INNER],
	[ROOM_TILE_TOP_INNER_SET, ROOM_TILE_RIGHT_INNER_SET, ROOM_TILE_BOTTOM_INNER_SET, ROOM_TILE_LEFT_INNER_SET],
	[BLOCKED_TILE_TOP_INNER, BLOCKED_TILE_RIGHT_INNER, BLOCKED_TILE_BOTTOM_INNER, BLOCKED_TILE_LEFT_INNER],
	[WARNING_TILE_TOP_INNER, WARNING_TILE_RIGHT_INNER, WARNING_TILE_BOTTOM_INNER, WARNING_TILE_LEFT_INNER],
]
## Boundary-edge bit flags per cell, mapped from the four grid
## neighbor directions: -x -> UL, -y -> UR, +x -> LR, +y -> LL.
const EDGE_UL := 1
const EDGE_UR := 2
const EDGE_LR := 4
const EDGE_LL := 8
## Room child nodes hidden in GRID view: the blueprint shows only room
## bounds + grid lines. ROOMS view restores everything for inspection.
const HIDDEN_ROOM_CHILDREN := [&"FloorRenderer", &"TileLayer", &"CarpetLayer",
	&"BlockLayer", &"HoverHighlight", &"ConnectionMarkers", &"RoomLabel"]

## True while Creation Mode is active. Player/placement input checks
## this static helper, mirroring FloorPanel.any_open().
static func any_active(tree: SceneTree) -> bool:
	if tree == null:
		return false
	var editor := tree.get_first_node_in_group(GROUP) as FloorEditor
	return editor != null and editor.active

var active := false
var view_mode := ViewMode.GRID
var tool := Tool.NONE
## Administration Mode: a Creation-Mode sub-state entered with E.
## Rooms stay visible (no blueprint) while H/E paint per-room battle
## start cells onto FloorRoomSpec.ally_cells/enemy_cells. V toggles
## the blueprint room-outline view inside admin mode. Leaving
## returns to normal Creation Mode.
var admin_active := false
## Administration Mode blueprint view: hides room contents and draws
## the creation grid + room bounds under the battle markers.
var admin_blueprint := false
## Global world-cell under the cursor (valid only while active).
var cursor_cell := Vector2i.ZERO
var cursor_cell_valid := false
## Test hook: when set, _update_cursor_cell reports this cell instead
## of reading the OS mouse position (headless has no real cursor).
var cursor_override := Vector2i.ZERO
var cursor_override_valid := false

# Create Room tool state. _drag_anchor/_drag_current are inclusive cell
# corners; _pending_sections holds the committed rect sections of the
# shape awaiting the confirmation panel (kept drawn until resolved or
# cancelled). Rooms may be non-rectangular unions of edge-connected
# sections.
var _dragging := false
var _drag_anchor := Vector2i.ZERO
var _drag_current := Vector2i.ZERO
## LMB press tracking for room clicks — independent of the create
## tool so rooms can be inspected with Tool.NONE active.
var _pressing := false
var _press_cell := Vector2i.ZERO
var _pending_sections: Array[Rect2i] = []
var _panel_layer: CanvasLayer
var _panel: PanelContainer
var _panel_id_edit: LineEdit
var _panel_info: Label
var _panel_status: Label
var _panel_create: Button
var _panel_show_from_outside: CheckBox
var _panel_show_outside: CheckBox
var _notice := ""
var _notice_until_ms := 0
# Room inspector panel (click a room in GRID view).
var _room_panel_layer: CanvasLayer
var _room_panel: PanelContainer
var _room_panel_info: Label
var _room_panel_contents: Label
var _room_panel_status: Label
var _room_panel_delete: Button
## Two-step delete: the first Delete press only arms the button; a
## second press within the same panel session actually removes the room.
var _room_delete_armed := false
var _room_panel_show_from_outside: CheckBox
var _room_panel_show_outside: CheckBox
## Administration Mode extras on the room panel: hostile flag
## (auto-battle on entry) and the enemy catalogue shortcut. Hidden
## outside admin mode — normal Creation Mode keeps the plain panel.
var _room_panel_hostile: CheckBox
var _room_panel_enemies: Button
## Lighting class picker (Creation Mode room panel): 0 outdoor,
## 1 building, 2 cozy, 3 dark — one type per room. HSlider with a
## label naming the current type.
var _room_panel_light: HSlider
var _room_panel_light_label: Label
## Enemy catalogue panel (admin mode, R key or the room panel's
## Enemies button): one SpinBox per EnemyCatalog id setting the
## room's max concurrent alive count. _enemy_panel_room is the Room
## being edited; _enemy_spins maps enemy id -> SpinBox.
var _enemy_panel_layer: CanvasLayer
var _enemy_panel: PanelContainer
var _enemy_scroll: ScrollContainer
var _enemy_box: VBoxContainer
var _enemy_panel_info: Label
var _enemy_panel_status: Label
var _enemy_panel_apply: Button
var _enemy_panel_room: Room = null
var _enemy_spins := {}
const MAX_ROOM_ENEMIES := 8
## Multiplayer client: cached manager + count of structural requests
## awaiting a server result (create/delete/visibility).
var _struct_mgr: MultiplayerManager
var _struct_pending := 0
## Room id of the create request awaiting a server result — used to
## recenter on the replica room once the broadcast applies it.
var _pending_create_room_id := Vector2i(-1, -1)
var _room_panel_room: Room = null
# Floor portal panel (H tool): place a portal on the cursor cell or
# inspect/retarget/delete an existing one. _portal_panel_cell is the
# global world cell being edited; _portal_panel_existing is the
# FloorPortal there (null = placing a new one); _portal_dest_ids
# parallels the OptionButton items with floor_ids.
var _portal_panel_layer: CanvasLayer
var _portal_panel: PanelContainer
var _portal_panel_info: Label
var _portal_panel_status: Label
var _portal_panel_dest: OptionButton
var _portal_panel_arrive: OptionButton
var _portal_arrive_cells: Array[Vector2i] = []
var _portal_panel_apply: Button
var _portal_panel_delete: Button
var _portal_panel_cell := Vector2i.ZERO
var _portal_panel_existing: FloorPortal = null
var _portal_dest_ids: Array[StringName] = []

var _room_world: RoomWorld
var _grid: IsometricGrid
var _camera: WorldCamera
var _saved_hide_outside := true
var _saved_deemphasize := true
var _controller_hooked := false
var _hud_layer: CanvasLayer
var _hud_label: Label
## [CanvasItem, was_visible] pairs hidden for the blueprint view.
var _hidden_items: Array = []
## Per-room precomputed tile draw ops keyed by instance id:
## {room, sections, ops}. Room geometry is static during a session,
## so ops rebuild only when global_sections() actually change — this
## removes the per-frame cell/mask/inner-mark dictionary rebuild.
var _room_draw_cache := {}

func _ready() -> void:
	add_to_group(GROUP)
	# Draw above room contents and entities; hidden unless a view needs it.
	z_as_relative = false
	z_index = 4095
	visible = false
	_build_hud()
	_build_panel()
	_build_room_panel()
	_build_portal_panel()
	_build_enemy_panel()

func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "CreationHud"
	_hud_layer.layer = HUD_LAYER
	add_child(_hud_layer)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_TOP_LEFT)
	for side in [&"margin_left", &"margin_top"]:
		margin.add_theme_constant_override(side, 8)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(margin)
	_hud_label = Label.new()
	_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_label.add_theme_font_size_override(&"font_size", 10)
	_hud_label.add_theme_color_override(&"font_color", Color(0.85, 0.95, 1.0, 0.9))
	PixelUi.apply_font(_hud_label)
	margin.add_child(_hud_label)
	_hud_layer.visible = false

## Compact confirmation dialog shown after a drag selection: editable
## room id ("x,y"), live size/origin info, validity status, and
## Create/Cancel buttons. Styled with PixelUi like the other panels.
func _build_panel() -> void:
	_panel_layer = CanvasLayer.new()
	_panel_layer.name = "CreationPanel"
	_panel_layer.layer = PANEL_LAYER
	add_child(_panel_layer)
	_panel = PanelContainer.new()
	PixelUi.style_panel(_panel)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.position = Vector2(-140.0, -90.0)
	_panel.custom_minimum_size = Vector2(280.0, 0.0)
	_panel_layer.add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	_panel.add_child(box)
	var title := Label.new()
	title.text = "Create Room"
	PixelUi.style_label(title, PixelUi.TEXT_COLOR, 12)
	box.add_child(title)
	_panel_info = Label.new()
	PixelUi.style_label(_panel_info, PixelUi.TEXT_COLOR, 10)
	box.add_child(_panel_info)
	var id_row := HBoxContainer.new()
	id_row.add_theme_constant_override(&"separation", 6)
	box.add_child(id_row)
	var id_caption := Label.new()
	id_caption.text = "ID (auto):"
	PixelUi.style_label(id_caption, PixelUi.TEXT_COLOR, 10)
	id_row.add_child(id_caption)
	_panel_id_edit = LineEdit.new()
	_panel_id_edit.custom_minimum_size = Vector2(120.0, 0.0)
	_panel_id_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	PixelUi.apply_font(_panel_id_edit)
	id_row.add_child(_panel_id_edit)
	var options := VBoxContainer.new()
	options.add_theme_constant_override(&"separation", 2)
	box.add_child(options)
	_panel_show_from_outside = CheckBox.new()
	_panel_show_from_outside.text = "Show from outside"
	_panel_show_from_outside.button_pressed = true
	options.add_child(_panel_show_from_outside)
	_panel_show_outside = CheckBox.new()
	_panel_show_outside.text = "Show outside"
	_panel_show_outside.button_pressed = true
	options.add_child(_panel_show_outside)
	_panel_status = Label.new()
	PixelUi.style_label(_panel_status, Color(1.0, 0.6, 0.4), 10)
	_panel_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_panel_status)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override(&"separation", 8)
	box.add_child(buttons)
	_panel_create = Button.new()
	_panel_create.text = "Create"
	PixelUi.style_button(_panel_create, true)
	_panel_create.pressed.connect(_on_panel_create)
	buttons.add_child(_panel_create)
	var cancel := Button.new()
	cancel.text = "Cancel"
	PixelUi.style_button(cancel, true)
	cancel.pressed.connect(_close_panel)
	buttons.add_child(cancel)
	_panel_layer.visible = false

func _build_room_panel() -> void:
	_room_panel_layer = CanvasLayer.new()
	_room_panel_layer.name = "RoomPanel"
	_room_panel_layer.layer = PANEL_LAYER
	add_child(_room_panel_layer)
	_room_panel = PanelContainer.new()
	PixelUi.style_panel(_room_panel)
	_room_panel.set_anchors_preset(Control.PRESET_CENTER)
	_room_panel.position = Vector2(-140.0, -80.0)
	_room_panel.custom_minimum_size = Vector2(280.0, 0.0)
	_room_panel_layer.add_child(_room_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	_room_panel.add_child(box)
	var title := Label.new()
	title.text = "Room"
	PixelUi.style_label(title, PixelUi.TEXT_COLOR, 12)
	box.add_child(title)
	_room_panel_info = Label.new()
	PixelUi.style_label(_room_panel_info, PixelUi.TEXT_COLOR, 10)
	_room_panel_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_room_panel_info)
	_room_panel_contents = Label.new()
	PixelUi.style_label(_room_panel_contents, PixelUi.TEXT_COLOR, 10)
	box.add_child(_room_panel_contents)
	_room_panel_status = Label.new()
	PixelUi.style_label(_room_panel_status, Color(1.0, 0.6, 0.4), 10)
	_room_panel_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_room_panel_status)
	var options := VBoxContainer.new()
	options.add_theme_constant_override(&"separation", 2)
	box.add_child(options)
	_room_panel_show_from_outside = CheckBox.new()
	_room_panel_show_from_outside.text = "Show from outside"
	_room_panel_show_from_outside.toggled.connect(_on_room_option_toggled)
	options.add_child(_room_panel_show_from_outside)
	_room_panel_show_outside = CheckBox.new()
	_room_panel_show_outside.text = "Show outside"
	_room_panel_show_outside.toggled.connect(_on_room_option_toggled)
	options.add_child(_room_panel_show_outside)
	# Lighting class slider — 4 stops, one type per room.
	var light_row := HBoxContainer.new()
	light_row.add_theme_constant_override(&"separation", 8)
	var light_title := Label.new()
	light_title.text = "Lighting:"
	PixelUi.style_label(light_title, PixelUi.TEXT_DIM)
	light_row.add_child(light_title)
	_room_panel_light_label = Label.new()
	PixelUi.style_label(_room_panel_light_label, PixelUi.TEXT_DIM)
	light_row.add_child(_room_panel_light_label)
	_room_panel_light = HSlider.new()
	_room_panel_light.min_value = 0
	_room_panel_light.max_value = 3
	_room_panel_light.step = 1
	_room_panel_light.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_room_panel_light.value_changed.connect(_on_room_light_changed)
	light_row.add_child(_room_panel_light)
	options.add_child(light_row)
	_room_panel_hostile = CheckBox.new()
	_room_panel_hostile.name = "HostileRoomCheck"
	_room_panel_hostile.text = "Hostile Room"
	_room_panel_hostile.tooltip_text = "Players entering this room auto-start a battle with the enemies inside."
	_room_panel_hostile.toggled.connect(_on_room_hostile_toggled)
	options.add_child(_room_panel_hostile)
	_room_panel_enemies = Button.new()
	_room_panel_enemies.name = "RoomEnemiesButton"
	_room_panel_enemies.text = "Enemies…"
	_room_panel_enemies.tooltip_text = "Choose which enemies this room keeps spawning (R in admin mode)."
	_room_panel_enemies.pressed.connect(_on_room_enemies_pressed)
	options.add_child(_room_panel_enemies)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override(&"separation", 8)
	box.add_child(buttons)
	_room_panel_delete = Button.new()
	_room_panel_delete.text = "Delete"
	PixelUi.style_button(_room_panel_delete, true)
	_room_panel_delete.pressed.connect(_on_room_delete)
	buttons.add_child(_room_panel_delete)
	var close := Button.new()
	close.text = "Close"
	PixelUi.style_button(close, true)
	close.pressed.connect(_close_room_panel)
	buttons.add_child(close)
	_room_panel_layer.visible = false

## Floor portal editor panel (H tool): shows the portal cell/room,
## a destination-floor OptionButton listing every other registered
## floor by readable name (floor_id kept in _portal_dest_ids), a
## status line, and Place/Apply + Delete + Close buttons. Same
## CanvasLayer + PixelUi conventions as the room panel.
func _build_portal_panel() -> void:
	_portal_panel_layer = CanvasLayer.new()
	_portal_panel_layer.name = "PortalPanel"
	_portal_panel_layer.layer = PANEL_LAYER
	add_child(_portal_panel_layer)
	_portal_panel = PanelContainer.new()
	PixelUi.style_panel(_portal_panel)
	_portal_panel.set_anchors_preset(Control.PRESET_CENTER)
	_portal_panel.position = Vector2(-140.0, -80.0)
	_portal_panel.custom_minimum_size = Vector2(280.0, 0.0)
	_portal_panel_layer.add_child(_portal_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	_portal_panel.add_child(box)
	var title := Label.new()
	title.text = "Floor Portal"
	PixelUi.style_label(title, PixelUi.TEXT_COLOR, 12)
	box.add_child(title)
	_portal_panel_info = Label.new()
	PixelUi.style_label(_portal_panel_info, PixelUi.TEXT_COLOR, 10)
	_portal_panel_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_portal_panel_info)
	var dest_row := HBoxContainer.new()
	dest_row.add_theme_constant_override(&"separation", 6)
	box.add_child(dest_row)
	var dest_caption := Label.new()
	dest_caption.text = "To floor:"
	PixelUi.style_label(dest_caption, PixelUi.TEXT_COLOR, 10)
	dest_row.add_child(dest_caption)
	_portal_panel_dest = OptionButton.new()
	_portal_panel_dest.custom_minimum_size = Vector2(170.0, 0.0)
	_portal_panel_dest.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_portal_panel_dest.item_selected.connect(_on_portal_dest_selected)
	dest_row.add_child(_portal_panel_dest)
	var arrive_row := HBoxContainer.new()
	arrive_row.add_theme_constant_override(&"separation", 6)
	box.add_child(arrive_row)
	var arrive_caption := Label.new()
	arrive_caption.text = "Arrive at:"
	PixelUi.style_label(arrive_caption, PixelUi.TEXT_COLOR, 10)
	arrive_row.add_child(arrive_caption)
	_portal_panel_arrive = OptionButton.new()
	_portal_panel_arrive.custom_minimum_size = Vector2(170.0, 0.0)
	_portal_panel_arrive.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arrive_row.add_child(_portal_panel_arrive)
	_portal_panel_status = Label.new()
	PixelUi.style_label(_portal_panel_status, Color(1.0, 0.6, 0.4), 10)
	_portal_panel_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_portal_panel_status)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override(&"separation", 8)
	box.add_child(buttons)
	_portal_panel_apply = Button.new()
	_portal_panel_apply.text = "Place"
	PixelUi.style_button(_portal_panel_apply, true)
	_portal_panel_apply.pressed.connect(_on_portal_apply)
	buttons.add_child(_portal_panel_apply)
	_portal_panel_delete = Button.new()
	_portal_panel_delete.text = "Delete"
	PixelUi.style_button(_portal_panel_delete, true)
	_portal_panel_delete.pressed.connect(_on_portal_delete)
	buttons.add_child(_portal_panel_delete)
	var close := Button.new()
	close.text = "Close"
	PixelUi.style_button(close, true)
	close.pressed.connect(_close_portal_panel)
	buttons.add_child(close)
	_portal_panel_layer.visible = false

## Enemy catalogue panel (admin mode): one row per EnemyCatalog id —
## name, a - / count / + stepper, and Apply. The count is the room's
## max CONCURRENT alive of that type; the spawn director tops it up
## every CombatManager.SPAWN_INTERVAL seconds.
func _build_enemy_panel() -> void:
	_enemy_panel_layer = CanvasLayer.new()
	_enemy_panel_layer.name = "EnemyPanel"
	_enemy_panel_layer.layer = PANEL_LAYER
	add_child(_enemy_panel_layer)
	_enemy_panel = PanelContainer.new()
	PixelUi.style_panel(_enemy_panel)
	_enemy_panel.set_anchors_preset(Control.PRESET_CENTER)
	_enemy_panel.custom_minimum_size = Vector2(292.0, 0.0)
	_enemy_panel_layer.add_child(_enemy_panel)
	_enemy_scroll = ScrollContainer.new()
	_enemy_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_enemy_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_enemy_panel.add_child(_enemy_scroll)
	_enemy_box = VBoxContainer.new()
	_enemy_box.add_theme_constant_override(&"separation", 6)
	_enemy_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_enemy_scroll.add_child(_enemy_box)
	var box := _enemy_box
	var title := Label.new()
	title.text = "Room Enemies"
	PixelUi.style_label(title, PixelUi.TEXT_COLOR, 12)
	box.add_child(title)
	_enemy_panel_info = Label.new()
	PixelUi.style_label(_enemy_panel_info, PixelUi.TEXT_COLOR, 10)
	_enemy_panel_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_enemy_panel_info)
	for enemy_id in EnemyCatalog.ids():
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 6)
		box.add_child(row)
		var name_label := Label.new()
		name_label.text = EnemyCatalog.display_name(enemy_id)
		PixelUi.style_label(name_label, PixelUi.TEXT_COLOR, 10)
		name_label.custom_minimum_size = Vector2(90.0, 0.0)
		row.add_child(name_label)
		var minus := Button.new()
		minus.text = "-"
		PixelUi.style_button(minus, true)
		minus.custom_minimum_size = Vector2(28.0, 0.0)
		minus.pressed.connect(_enemy_spin_delta.bind(enemy_id, -1))
		row.add_child(minus)
		var spin := SpinBox.new()
		spin.min_value = 0
		spin.max_value = MAX_ROOM_ENEMIES
		spin.step = 1
		spin.value = 0
		spin.custom_minimum_size = Vector2(56.0, 0.0)
		spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_enemy_spins[enemy_id] = spin
		row.add_child(spin)
		var plus := Button.new()
		plus.text = "+"
		PixelUi.style_button(plus, true)
		plus.custom_minimum_size = Vector2(28.0, 0.0)
		plus.pressed.connect(_enemy_spin_delta.bind(enemy_id, 1))
		row.add_child(plus)
	_enemy_panel_status = Label.new()
	PixelUi.style_label(_enemy_panel_status, Color(1.0, 0.6, 0.4), 10)
	_enemy_panel_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_enemy_panel_status)
	var hint := Label.new()
	PixelUi.style_label(hint, PixelUi.TEXT_COLOR, 9)
	hint.text = "Count = max alive at once; the room tops up every %ds." % int(CombatManager.SPAWN_INTERVAL)
	box.add_child(hint)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override(&"separation", 8)
	box.add_child(buttons)
	_enemy_panel_apply = Button.new()
	_enemy_panel_apply.text = "Apply"
	PixelUi.style_button(_enemy_panel_apply, true)
	_enemy_panel_apply.pressed.connect(_on_enemy_panel_apply)
	buttons.add_child(_enemy_panel_apply)
	var close := Button.new()
	close.text = "Close"
	PixelUi.style_button(close, true)
	close.pressed.connect(_close_enemy_panel)
	buttons.add_child(close)
	get_viewport().size_changed.connect(_fit_enemy_panel)
	_enemy_panel_layer.visible = false

func _enemy_panel_is_open() -> bool:
	return _enemy_panel_layer != null and _enemy_panel_layer.visible

func _close_enemy_panel() -> void:
	if _enemy_panel_layer != null:
		_enemy_panel_layer.visible = false
	_enemy_panel_room = null

func _enemy_spin_delta(enemy_id: StringName, delta: int) -> void:
	var spin: SpinBox = _enemy_spins.get(enemy_id)
	if spin == null:
		return
	spin.value = clampi(int(spin.value) + delta, 0, MAX_ROOM_ENEMIES)

## Opens the catalogue for a room (admin mode only — callers gate).
## Spins reflect the spec's current enemy_spawns so reopening never
## silently discards unsaved-looking state.
func _open_enemy_panel(room: Room) -> void:
	if room == null or _enemy_panel == null:
		return
	_enemy_panel_room = room
	var counts := {}
	var floor_manager := _floor_manager()
	if floor_manager != null and floor_manager.active_floor != null:
		var spec := floor_manager.active_floor.find_room_spec(room.room_coordinates)
		if spec != null:
			for entry in spec.enemy_spawns:
				if entry is Dictionary:
					counts[StringName(str(entry.get("enemy", "")))] = \
						int(entry.get("count", 0))
	_enemy_panel_info.text = "Room %s — enemies spawn over time, up to the count alive." % _id_label(room.room_coordinates)
	for enemy_id in _enemy_spins:
		(_enemy_spins[enemy_id] as SpinBox).set_value_no_signal(
			float(counts.get(enemy_id, 0)))
	_enemy_panel_status.text = ""
	if _structural_readonly():
		_enemy_panel_status.text = "Multiplayer: edits are server-authoritative."
		_enemy_panel_apply.disabled = true
	else:
		_enemy_panel_apply.disabled = false
	_enemy_panel_layer.visible = true
	_fit_enemy_panel.call_deferred()

## Sizes the scroll viewport to the content (capped at ~75% of the
## window height) and re-centers the panel on the screen. Runs deferred
## from _open_enemy_panel and on viewport resize.
func _fit_enemy_panel() -> void:
	if _enemy_panel == null or _enemy_scroll == null or _enemy_box == null:
		return
	if not _enemy_panel_layer.visible:
		return
	var viewport_h := get_viewport().get_visible_rect().size.y
	var max_scroll := maxf(80.0, viewport_h * 0.75)
	var content_h := _enemy_box.get_combined_minimum_size().y
	_enemy_scroll.custom_minimum_size = Vector2(0.0, minf(content_h, max_scroll))
	var panel_size := _enemy_panel.get_combined_minimum_size()
	_enemy_panel.offset_left = -panel_size.x * 0.5
	_enemy_panel.offset_right = panel_size.x * 0.5
	_enemy_panel.offset_top = -panel_size.y * 0.5
	_enemy_panel.offset_bottom = panel_size.y * 0.5

func _on_enemy_panel_apply() -> void:
	var room := _enemy_panel_room
	if room == null or not is_instance_valid(room):
		_close_enemy_panel()
		return
	if _structural_readonly():
		_enemy_panel_status.text = "Multiplayer: edits are sent to the server for approval."
		return
	var spawns: Array = []
	for enemy_id in _enemy_spins:
		var count := int((_enemy_spins[enemy_id] as SpinBox).value)
		if count > 0:
			spawns.append({"enemy": String(enemy_id), "count": count})
	var floor_manager := _floor_manager()
	if floor_manager != null \
			and floor_manager.set_room_enemy_spawns(room.room_coordinates, spawns):
		_enemy_panel_status.text = "Saved — the room will keep up to %d enemy group(s)." % spawns.size()
	else:
		_enemy_panel_status.text = "Save failed — no active floor or room spec."

func _process(_delta: float) -> void:
	if not active:
		return
	_update_cursor_cell()
	# The drag corner follows the live cursor cell every frame, so the
	# preview tracks the mouse without needing motion events.
	if _dragging:
		_drag_current = cursor_cell
	# Blueprint hiding applies to GRID view (and to admin mode's V
	# blueprint toggle); ROOMS view and plain admin mode keep the
	# normal room visuals.
	if (view_mode == ViewMode.GRID and not admin_active) \
			or (admin_active and admin_blueprint):
		_hide_world_contents()
	else:
		_restore_world_contents()
	queue_redraw()
	_update_hud()

func _unhandled_input(event: InputEvent) -> void:
	if active:
		if event is InputEventMouseButton:
			_handle_editor_mouse(event as InputEventMouseButton)
		elif event is InputEventKey:
			var key_event := event as InputEventKey
			if key_event.pressed and not key_event.echo:
				_handle_editor_key(key_event.physical_keycode)
	elif event is InputEventKey:
		var key_event := event as InputEventKey
		# Q cycles Normal -> Build -> Creation -> Administration ->
		# Normal and Esc returns to Normal from Build Mode. Play Mode
		# has no creation shortcut and combat owns the keyboard.
		if key_event.pressed and not key_event.echo \
				and not _mode_cycle_blocked():
			var keycode := key_event.physical_keycode
			if keycode == KEY_Q:
				if _construction_mode_active():
					enter()
				else:
					_set_build_mode(true)
				get_viewport().set_input_as_handled()
			elif keycode == KEY_ESCAPE and _construction_mode_active():
				_set_build_mode(false)
				get_viewport().set_input_as_handled()

func _handle_editor_key(keycode: Key) -> void:
	# The room inspector owns the keyboard while open; Escape closes it.
	if _room_panel_is_open():
		if keycode == KEY_ESCAPE:
			_close_room_panel()
			get_viewport().set_input_as_handled()
		return
	# The portal panel owns the keyboard the same way.
	if _portal_panel_is_open():
		if keycode == KEY_ESCAPE:
			_close_portal_panel()
			get_viewport().set_input_as_handled()
		return
	# The enemy catalogue owns the keyboard the same way.
	if _enemy_panel_is_open():
		if keycode == KEY_ESCAPE:
			_close_enemy_panel()
			get_viewport().set_input_as_handled()
		return
	# While the confirmation panel is open it owns the keyboard except
	# Escape, which cancels back to the selection.
	if _panel_is_open():
		if keycode == KEY_ESCAPE:
			_cancel_pending()
			get_viewport().set_input_as_handled()
		return
	# Administration Mode owns the keyboard with its own small keyset.
	if admin_active:
		_handle_admin_key(keycode)
		return
	match keycode:
		KEY_Q, KEY_E:
			# Q (or E) enters Administration Mode from Creation Mode;
			# inside it E is the enemy-cells tool (handled by
			# _handle_admin_key).
			_enter_admin_mode()
			get_viewport().set_input_as_handled()
		KEY_ESCAPE:
			# Escape leaves every mode at once — back to Normal.
			_exit_to_normal()
			get_viewport().set_input_as_handled()
		KEY_V:
			_dragging = false
			_cycle_view()
			get_viewport().set_input_as_handled()
		RESET_VIEW_KEY:
			_dragging = false
			_focus_overview()
			get_viewport().set_input_as_handled()
		CREATE_TOOL_KEY:
			_toggle_create_tool()
			get_viewport().set_input_as_handled()
		SPAWN_TOOL_KEY:
			_toggle_spawn_tool()
			get_viewport().set_input_as_handled()
		PORTAL_TOOL_KEY:
			_toggle_portal_tool()
			get_viewport().set_input_as_handled()
		KEY_BACKSPACE:
			# Undo the last committed section of the pending shape.
			if not _pending_sections.is_empty():
				_pending_sections.remove_at(_pending_sections.size() - 1)
			get_viewport().set_input_as_handled()
		CONFIRM_KEY:
			# X confirms the pending selection: an in-progress drag is
			# finished first, then the confirmation panel opens.
			if tool == Tool.CREATE_ROOM and view_mode == ViewMode.GRID:
				if _dragging:
					_dragging = false
					_finish_drag()
				if not _pending_sections.is_empty():
					_open_panel(_pending_bounds())
			get_viewport().set_input_as_handled()

func _handle_editor_mouse(mouse_button: InputEventMouseButton) -> void:
	# Right click cancels an in-progress drag or pending selection.
	if mouse_button.button_index == MOUSE_BUTTON_RIGHT:
		if _dragging or not _pending_sections.is_empty():
			_dragging = false
			_cancel_pending()
			get_viewport().set_input_as_handled()
		return
	# Only the left button drives room selection; middle-drag camera pan
	# and wheel zoom are handled by WorldCamera and never reach a drag.
	if mouse_button.button_index != MOUSE_BUTTON_LEFT:
		return
	if _panel_is_open() or _room_panel_is_open() or _portal_panel_is_open() \
			or (view_mode != ViewMode.GRID and not admin_active):
		return
	if mouse_button.pressed:
		_pressing = cursor_cell_valid
		_press_cell = cursor_cell
		if _pressing and tool == Tool.CREATE_ROOM:
			_dragging = true
			_drag_anchor = cursor_cell
			_drag_current = cursor_cell
		if _pressing:
			get_viewport().set_input_as_handled()
	elif _dragging or _pressing:
		var was_dragging := _dragging
		_dragging = false
		_pressing = false
		if was_dragging:
			if _drag_anchor == _drag_current:
				# Click without drag: inspect the room under the cursor.
				_handle_room_click()
			else:
				_finish_drag()
		elif _press_cell == cursor_cell:
			if admin_active and tool == Tool.BATTLE_ALLY:
				_handle_battle_cell_click(FloorManager.BATTLE_TEAM_ALLY)
			elif admin_active and tool == Tool.BATTLE_ENEMY:
				_handle_battle_cell_click(FloorManager.BATTLE_TEAM_ENEMY)
			elif not admin_active and tool == Tool.SPAWN:
				_handle_spawn_click()
			elif not admin_active and tool == Tool.PORTAL:
				_handle_portal_click()
			else:
				# Admin mode with no battle tool (or any non-tool click
				# in creation GRID view) inspects the room under the
				# cursor — this is how the hostile/enemy rows open.
				_handle_room_click()
		get_viewport().set_input_as_handled()

# ------------------------------------------------------------------
# Mode transitions
# ------------------------------------------------------------------

func enter() -> bool:
	if active:
		return true
	_room_world = get_parent() as RoomWorld
	if _room_world == null:
		_room_world = get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld
	if _room_world == null or _room_world.grid == null:
		push_error("FloorEditor requires a RoomWorld with an IsometricGrid.")
		return false
	_grid = _room_world.grid
	_camera = get_viewport().get_camera_2d() as WorldCamera
	_hook_controller()
	# Show every room at full strength while editing; restored on exit.
	_saved_hide_outside = _room_world.hide_rooms_outside_neighborhood
	_saved_deemphasize = _room_world.deemphasize_neighbors
	_room_world.hide_rooms_outside_neighborhood = false
	_room_world.deemphasize_neighbors = false
	_room_world.visuals.refresh()
	# The catalog belongs to Build Mode; keep it closed while editing.
	var catalog := _catalog_panel()
	if catalog != null:
		catalog.catalog_open = false
	active = true
	_room_draw_cache.clear()
	_apply_view_visibility()
	if _camera != null:
		# Keep the camera where the player was looking — no forced
		# overview; B still recenters on the floor bounds on demand.
		_camera.set_editor_mode(true)
	return true

## Blueprint view (GRID mode only): hides every room visual — floor
## renderer, tiles, carpets, blocks, furniture, hover highlight,
## connection markers, labels — plus the player avatar and the build-mode
## placement ghost. Re-applied every frame so late-registered rooms are
## covered; prior visibility is restored on view switch or exit.
func _hide_world_contents() -> void:
	_restore_world_contents()
	if _room_world == null:
		return
	for room in _room_world.get_rooms():
		if room == null or not is_instance_valid(room):
			continue
		for child in room.get_children():
			var item := child as CanvasItem
			if item != null and HIDDEN_ROOM_CHILDREN.has(item.name):
				_hidden_items.append([item, item.visible])
				item.visible = false
	for group_name in [&"player", &"net_avatar"]:
		for member in get_tree().get_nodes_in_group(group_name):
			var avatar := member as CanvasItem
			if avatar != null:
				_hidden_items.append([avatar, avatar.visible])
				avatar.visible = false
	var world := get_tree().get_first_node_in_group(&"world") as WorldBootstrap
	var ghost: CanvasItem = null
	if world != null:
		ghost = world.get_node_or_null(^"PlacementGhost") as CanvasItem
	if ghost != null:
		_hidden_items.append([ghost, ghost.visible])
		ghost.visible = false

func _restore_world_contents() -> void:
	for pair in _hidden_items:
		var stored: Variant = pair[0]
		if is_instance_valid(stored) and stored is CanvasItem:
			(stored as CanvasItem).visible = pair[1]
	_hidden_items.clear()

func exit() -> void:
	if not active:
		return
	active = false
	admin_active = false
	tool = Tool.NONE
	_dragging = false
	_pressing = false
	_pending_sections.clear()
	_room_draw_cache.clear()
	_close_panel()
	_close_room_panel()
	_close_portal_panel()
	_close_enemy_panel()
	cursor_cell_valid = false
	_restore_world_contents()
	if _room_world != null:
		_room_world.hide_rooms_outside_neighborhood = _saved_hide_outside
		_room_world.deemphasize_neighbors = _saved_deemphasize
		_room_world.visuals.refresh()
	if _camera != null:
		_camera.set_editor_mode(false)
	visible = false
	if _hud_layer != null:
		_hud_layer.visible = false

## Leaving Build Mode (E toggle, toolbar Normal) ends Creation Mode.
func _on_construction_mode_changed(enabled: bool) -> void:
	if not enabled and active:
		exit()

func _hook_controller() -> void:
	if _controller_hooked:
		return
	var controller := get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	if controller != null and not controller.construction_mode_changed.is_connected(_on_construction_mode_changed):
		controller.construction_mode_changed.connect(_on_construction_mode_changed)
		_controller_hooked = true

func _construction_mode_active() -> bool:
	var controller := get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	return controller != null and controller.construction_mode

## Real modal blockers for the Q/Esc mode cycle — the same set
## BlockPlacementController used to guard its build toggle, plus
## combat. Panels/chat/editors own the keyboard while open.
func _mode_cycle_blocked() -> bool:
	var tree := get_tree()
	return CombatManager.any_active(tree) \
		or FloorPanel.any_open(tree) or AvatarPanel.any_open(tree) \
		or DisciplinePanel.any_open(tree) or InventoryPanel.any_open(tree) \
		or CurrencyPanel.any_open(tree) \
		or DebugChat.any_open(tree) \
		or TransitionOverlay.any_active(tree)

## Toggles Build Mode (construction_mode) from the Q/Esc cycle.
## Disabling it also exits Creation/Administration via
## _on_construction_mode_changed.
func _set_build_mode(enabled: bool) -> void:
	var controller := get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	if controller != null:
		controller.construction_mode = enabled

## Leaves every mode at once: Administration -> Creation -> Build ->
## Normal. construction_mode=false fires the signal that calls
## exit(); the explicit calls cover fixtures without a controller.
func _exit_to_normal() -> void:
	_exit_admin_mode()
	_set_build_mode(false)
	exit()

func _catalog_panel() -> CatalogPanel:
	var world := get_tree().get_first_node_in_group(&"world") as WorldBootstrap
	if world == null:
		return null
	return world.get_node_or_null(^"CatalogPanel") as CatalogPanel

func _cycle_view() -> void:
	view_mode = ViewMode.ROOMS if view_mode == ViewMode.GRID else ViewMode.GRID
	_close_room_panel()
	_close_portal_panel()
	_apply_view_visibility()

func _apply_view_visibility() -> void:
	visible = active and (view_mode == ViewMode.GRID or admin_active)
	if _hud_layer != null:
		_hud_layer.visible = active
	# Creation Mode keeps the normal gameplay zoom ladder in both
	# views — only the camera pan/zoom input differs.

# ------------------------------------------------------------------
# Create Room tool
# ------------------------------------------------------------------

func _toggle_create_tool() -> void:
	_dragging = false
	_close_portal_panel()
	if tool == Tool.CREATE_ROOM:
		tool = Tool.NONE
		_cancel_pending()
		return
	if _structural_readonly():
		_set_notice("Floor edits are sent to the server for approval.")
		# Clients may still draw selections — confirming sends a request.
	tool = Tool.CREATE_ROOM
	# The selection preview is drawn by the editor canvas, which is only
	# visible in GRID view — switch so the drag is actually visible.
	if view_mode != ViewMode.GRID:
		_cycle_view()

# ------------------------------------------------------------------
# Spawn point tool
# ------------------------------------------------------------------
## G toggles the spawn tool: LMB on a free in-room cell places a spawn
## point (max Floor.MAX_SPAWN_POINTS per floor), LMB on an existing
## spawn cell removes it (min Floor.MIN_SPAWN_POINTS must remain).
## Spawn points are global world cells — the floor's natural entries.
func _toggle_spawn_tool() -> void:
	_close_portal_panel()
	if tool == Tool.SPAWN:
		tool = Tool.NONE
		return
	if _structural_readonly():
		_set_notice("Floor edits are sent to the server for approval.")
	_cancel_pending()
	tool = Tool.SPAWN
	# Spawn markers only draw in GRID view — switch like the create tool.
	if view_mode != ViewMode.GRID:
		_cycle_view()

# ------------------------------------------------------------------
# Floor portal tool
# ------------------------------------------------------------------
## H toggles the portal tool: LMB on a cell opens the portal panel —
## place mode on a free in-room cell, edit mode on an existing portal
## (inspect destination, retarget, delete). Portals are FloorPortal
## resources on the active floor's Floor.portals — global world cells
## that transition to another floor through the normal switch path.
func _toggle_portal_tool() -> void:
	if tool == Tool.PORTAL:
		tool = Tool.NONE
		_close_portal_panel()
		return
	if _structural_readonly():
		_set_notice("Floor edits are sent to the server for approval.")
	tool = Tool.PORTAL
	# Portal markers only draw in GRID view — switch like the others.
	if view_mode != ViewMode.GRID:
		_cycle_view()

# ------------------------------------------------------------------
# Administration Mode (E from Creation Mode)
# ------------------------------------------------------------------
## Entering Administration Mode keeps Creation Mode active but swaps
## the blueprint for the plain room view plus two battle-start tools:
## H marks ally cells, E marks enemy cells (room-local, persisted on
## the FloorRoomSpec). Q/Esc return to Normal Mode.
func _enter_admin_mode() -> void:
	if admin_active:
		return
	admin_active = true
	admin_blueprint = false
	tool = Tool.NONE
	_dragging = false
	_pressing = false
	_pending_sections.clear()
	_close_panel()
	_close_room_panel()
	_close_portal_panel()
	_close_enemy_panel()
	_apply_view_visibility()
	_set_notice("Administration Mode — [H] ally cells  [E] enemy cells  [R] enemies  [Q/Esc] normal")

func _exit_admin_mode() -> void:
	if not admin_active:
		return
	admin_active = false
	admin_blueprint = false
	tool = Tool.NONE
	_close_enemy_panel()
	_apply_view_visibility()

func _handle_admin_key(keycode: Key) -> void:
	match keycode:
		KEY_H:
			_set_admin_tool(Tool.BATTLE_ALLY)
			get_viewport().set_input_as_handled()
		KEY_E:
			_set_admin_tool(Tool.BATTLE_ENEMY)
			get_viewport().set_input_as_handled()
		KEY_V:
			# Blueprint toggle inside admin mode: room outlines + grid
			# under the battle markers, like creation's GRID view.
			admin_blueprint = not admin_blueprint
			_apply_view_visibility()
			get_viewport().set_input_as_handled()
		KEY_R:
			# Enemy catalogue for the room under the cursor.
			_open_enemy_panel_at_cursor()
			get_viewport().set_input_as_handled()
		RESET_VIEW_KEY:
			_focus_overview()
			get_viewport().set_input_as_handled()
		KEY_Q, KEY_ESCAPE:
			# Q cycles Administration -> Normal; Escape always means
			# Normal.
			_exit_to_normal()
			get_viewport().set_input_as_handled()

func _set_admin_tool(new_tool: Tool) -> void:
	tool = Tool.NONE if tool == new_tool else new_tool

## "place"/"remove" for the HUD line: whether the cursor cell already
## carries a mark of the armed team (only meaningful inside a room).
func _battle_cell_action(team: StringName) -> String:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null \
			or _room_world == null or not cursor_cell_valid:
		return "place"
	var room := _room_world.get_room_at_world_cell(cursor_cell)
	if room == null:
		return "place"
	var spec := floor_manager.active_floor.find_room_spec(room.room_coordinates)
	var cells := FloorManager.spec_battle_cells(spec)
	var list: Array = cells["allies" if team == FloorManager.BATTLE_TEAM_ALLY else "enemies"]
	return "remove" if list.has(room.local_cell_coordinates(cursor_cell)) else "place"

## LMB press+release on the same cell while a battle tool is active:
## toggles the room-local mark on the room's FloorRoomSpec through
## FloorManager (validation + layout.json persistence live there).
func _handle_battle_cell_click(team: StringName) -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		_set_notice("No active floor — battle cells require one.")
		return
	if _structural_readonly():
		_set_notice("Battle cell edits are sent to the server for approval.")
		return
	if _room_world == null:
		return
	var room := _room_world.get_room_at_world_cell(cursor_cell)
	if room == null:
		_set_notice("Battle cells must be placed inside a room.")
		return
	if floor_manager.toggle_battle_cell(cursor_cell, team):
		var spec := floor_manager.active_floor.find_room_spec(room.room_coordinates)
		var cells := FloorManager.spec_battle_cells(spec)
		var list: Array = cells["allies"] if team == FloorManager.BATTLE_TEAM_ALLY \
			else cells["enemies"]
		_set_notice("%s cell %s at (%d, %d)." % [
			"Ally" if team == FloorManager.BATTLE_TEAM_ALLY else "Enemy",
			"placed" if list.has(room.local_cell_coordinates(cursor_cell)) else "removed",
			cursor_cell.x, cursor_cell.y])
	else:
		_set_notice("Battle cell refused — see console for the reason.")

## R in admin mode: opens the enemy catalogue for the room under the
## cursor (falls back to the room panel's room when the cursor is
## outside every footprint).
func _open_enemy_panel_at_cursor() -> void:
	var room: Room = null
	if _room_world != null and cursor_cell_valid:
		room = _room_world.get_room_at_world_cell(cursor_cell)
	if room == null:
		room = _room_panel_room
	if room == null:
		_set_notice("Enemy catalogue needs a room — click one first.")
		return
	_open_enemy_panel(room)

## LMB press+release on the same cell while the portal tool is active:
## opens the portal panel for that cell — edit mode when a portal
## already sits there, place mode otherwise. Multiplayer clients get a
## notice instead: portal editing has no structural op in P1.
func _handle_portal_click() -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		_set_notice("No active floor — portals require one.")
		return
	if _structural_readonly():
		_set_notice("Portal editing is not available to multiplayer clients yet.")
		return
	_open_portal_panel(cursor_cell)

func _portal_panel_is_open() -> bool:
	return _portal_panel_layer != null and _portal_panel_layer.visible

func _close_portal_panel() -> void:
	if _portal_panel_layer != null:
		_portal_panel_layer.visible = false
	_portal_panel_existing = null
	_portal_panel_cell = Vector2i.ZERO

## Opens the portal panel for a global world cell. existing portals
## open in edit mode (current destination preselected, Delete shown);
## free cells open in place mode. The destination list contains every
## registered floor except the active one — same-floor portals are
## refused by FloorManager validation.
func _open_portal_panel(world_cell: Vector2i) -> void:
	if _portal_panel == null:
		return
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		_set_notice("No active floor — portals require one.")
		return
	_portal_panel_cell = world_cell
	_portal_panel_existing = floor_manager.portal_at(world_cell)
	_portal_dest_ids.clear()
	_portal_panel_dest.clear()
	for floor_def in floor_manager.floors:
		if floor_def == null or floor_def == floor_manager.active_floor:
			continue
		var label := floor_def.display_name if not floor_def.display_name.is_empty() \
			else String(floor_def.floor_id)
		_portal_panel_dest.add_item("%s  [%s]" % [label, floor_def.floor_id])
		_portal_dest_ids.append(floor_def.floor_id)
	# Preselect the current destination when editing; a deleted/stale
	# destination simply selects nothing and the user picks a new one.
	var select_index := -1
	if _portal_panel_existing != null:
		select_index = _portal_dest_ids.find(_portal_panel_existing.destination_floor_id)
	if select_index < 0 and not _portal_dest_ids.is_empty():
		select_index = 0
	if select_index >= 0:
		_portal_panel_dest.select(select_index)
	# Arrival choices depend on the destination floor — populate for
	# the preselected one, then restore the existing portal's cell.
	_refresh_portal_arrive_options(_selected_portal_dest())
	if _portal_panel_existing != null \
			and _portal_panel_existing.has_destination_cell():
		var arrive_index := _portal_arrive_cells.find(
			_portal_panel_existing.destination_world_cell)
		if arrive_index >= 0:
			_portal_panel_arrive.select(arrive_index)
	_portal_panel_info.text = "Cell (%d, %d)" % [world_cell.x, world_cell.y]
	if _portal_panel_existing != null:
		_portal_panel_info.text += "   Room (%d, %d)   Portal %s" % [
			_portal_panel_existing.room_id.x, _portal_panel_existing.room_id.y,
			_portal_panel_existing.portal_id]
	else:
		_portal_panel_info.text += "   New portal"
	_portal_panel_apply.text = "Apply" if _portal_panel_existing != null else "Place"
	_portal_panel_delete.visible = _portal_panel_existing != null
	_portal_panel_apply.disabled = false
	_portal_panel_status.text = ""
	if _portal_panel_existing == null:
		# Cell-level problems (outside a room, occupied, interactive
		# connection) are known before a destination is picked — show
		# the reason and disable Place instead of failing at apply.
		var status := floor_manager.portal_cell_status(world_cell)
		if not bool(status.get("free", false)):
			_portal_panel_status.text = str(status.get("reason", "invalid cell"))
			_portal_panel_apply.disabled = true
	_portal_panel_layer.visible = true

func _selected_portal_dest() -> StringName:
	var index := _portal_panel_dest.selected
	if index < 0 or index >= _portal_dest_ids.size():
		return &""
	return _portal_dest_ids[index]

## Destination-floor changes rebuild the arrival list: index 0 is
## always "Random spawn"; each later entry is a portal on that floor,
## which is how portal-to-portal chains are authored.
func _on_portal_dest_selected(_index: int) -> void:
	_refresh_portal_arrive_options(_selected_portal_dest())

func _refresh_portal_arrive_options(dest_id: StringName) -> void:
	_portal_panel_arrive.clear()
	_portal_arrive_cells.clear()
	_portal_panel_arrive.add_item("Random spawn")
	_portal_arrive_cells.append(FloorPortal.NO_DESTINATION_CELL)
	var floor_manager := _floor_manager()
	var dest_def: Floor = floor_manager.get_floor(dest_id) \
		if floor_manager != null else null
	if dest_def != null:
		for portal in dest_def.portals:
			if portal == null:
				continue
			_portal_panel_arrive.add_item("Portal @ (%d, %d)" % [
				portal.world_cell.x, portal.world_cell.y])
			_portal_arrive_cells.append(portal.world_cell)
	_portal_panel_arrive.select(0)

func _selected_portal_arrive() -> Vector2i:
	var index := _portal_panel_arrive.selected
	if index < 0 or index >= _portal_arrive_cells.size():
		return FloorPortal.NO_DESTINATION_CELL
	return _portal_arrive_cells[index]

## Place or retarget: routes through the FloorManager portal APIs —
## the panel never touches floor_def.portals directly.
func _on_portal_apply() -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		_portal_panel_status.text = "No active floor."
		return
	var dest := _selected_portal_dest()
	if dest == &"":
		_portal_panel_status.text = "Select a destination floor."
		return
	var arrival := _selected_portal_arrive()
	var ok := false
	if _portal_panel_existing != null:
		ok = floor_manager.update_portal_destination(
			_portal_panel_cell, dest, arrival)
	else:
		ok = floor_manager.place_portal(_portal_panel_cell, dest, arrival)
	if ok:
		_set_notice("Portal %s -> %s." % [
			"updated" if _portal_panel_existing != null else "placed", dest])
		_close_portal_panel()
	else:
		# The mutator already pushed the specific reason; surface a
		# generic refusal without duplicating its error text.
		_portal_panel_status.text = "Portal refused — see console for the reason."

func _on_portal_delete() -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or _portal_panel_existing == null:
		_close_portal_panel()
		return
	if floor_manager.remove_portal(_portal_panel_cell):
		_set_notice("Portal removed at (%d, %d)." % [_portal_panel_cell.x, _portal_panel_cell.y])
		_close_portal_panel()
	else:
		_portal_panel_status.text = "Delete failed — see console for the reason."

## The floor's spawn cells for the active floor (empty without one).
func _active_spawn_cells() -> Array[Vector2i]:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		return []
	return floor_manager.floor_spawn_points(floor_manager.active_floor)

## LMB press+release on the same cell while the spawn tool is active:
## removes the spawn point there when one exists, otherwise places one.
func _handle_spawn_click() -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		_set_notice("No active floor — spawn points require one.")
		return
	var has_spawn := _active_spawn_cells().has(cursor_cell)
	if _structural_readonly():
		# Clients request the change; the broadcast applies it to the
		# replica and _on_struct_result reports the verdict.
		var mgr := _struct_manager()
		if mgr != null and mgr.request_struct_spawn(cursor_cell, not has_spawn):
			_struct_pending += 1
			_set_notice("Spawn %s requested — waiting for server…" % (
				"removal" if has_spawn else "placement"))
		else:
			_set_notice("Not connected — cannot request spawn change.")
		return
	# Check the verdict first: refused clicks are routine user input,
	# not errors — they must not reach the mutator's push_error path.
	var verdict := floor_manager.can_remove_spawn_point(cursor_cell) \
		if has_spawn else floor_manager.can_place_spawn_point(cursor_cell)
	if not bool(verdict.get("allowed", false)):
		_set_notice("Spawn refused: %s" % str(verdict.get("reason", "unknown")))
		return
	var ok := floor_manager.remove_spawn_point(cursor_cell) \
		if has_spawn else floor_manager.place_spawn_point(cursor_cell)
	if ok:
		_set_notice("Spawn point %s at (%d, %d)." % [
			"removed" if has_spawn else "placed", cursor_cell.x, cursor_cell.y])
	else:
		_set_notice("Spawn refused: %s" % str(verdict.get("reason", "unknown")))

## Union bounding box of the pending shape, or an empty rect.
func _pending_bounds() -> Rect2i:
	if _pending_sections.is_empty():
		return Rect2i()
	var result := _pending_sections[0]
	for section in _pending_sections.slice(1):
		result = result.merge(section)
	return result

## Current drag rect as an inclusive-cell Rect2i (origin + size), or
## the pending shape's bounds when nothing is being dragged.
func _selection_rect() -> Rect2i:
	if tool != Tool.CREATE_ROOM:
		return Rect2i()
	if _dragging:
		return _rect_from_cells(_drag_anchor, _drag_current)
	return _pending_bounds()

static func _rect_from_cells(first: Vector2i, second: Vector2i) -> Rect2i:
	var min_cell := Vector2i(mini(first.x, second.x), mini(first.y, second.y))
	var max_cell := Vector2i(maxi(first.x, second.x), maxi(first.y, second.y))
	return Rect2i(min_cell, max_cell - min_cell + Vector2i.ONE)

## Validity of a candidate section list (global cell rects) against the
## live room layout. Sections must be sized, non-overlapping, edge-
## connected, cell-clear of existing rooms, and edge-adjacent to an
## existing room (unless the floor is empty).
func _shape_validity(sections: Array[Rect2i]) -> SelectionValidity:
	if sections.is_empty():
		return SelectionValidity.INVALID
	var bounds := _pending_bounds_of(sections)
	if bounds.size.x > MAX_ROOM_DIMENSION or bounds.size.y > MAX_ROOM_DIMENSION:
		return SelectionValidity.INVALID
	for section in sections:
		if section.size.x < MIN_ROOM_DIMENSION or section.size.y < MIN_ROOM_DIMENSION \
				or section.size.x > MAX_ROOM_DIMENSION or section.size.y > MAX_ROOM_DIMENSION:
			return SelectionValidity.INVALID
	for i in range(sections.size()):
		for j in range(i + 1, sections.size()):
			if sections[i].intersects(sections[j]):
				return SelectionValidity.OVERLAP
	if not FloorManager._sections_connected(sections):
		return SelectionValidity.DISCONNECTED
	if _room_world != null:
		var has_rooms := false
		for room in _room_world.get_rooms():
			if room == null:
				continue
			has_rooms = true
			for section in sections:
				for room_section in room.global_sections():
					if section.intersects(room_section):
						return SelectionValidity.OVERLAP
		# Orphan rooms are not allowed: the shape must share an edge
		# with an existing room. An empty floor accepts its first room.
		if has_rooms and not _shape_touches_existing(sections):
			return SelectionValidity.ISOLATED
	return SelectionValidity.VALID

static func _pending_bounds_of(sections: Array[Rect2i]) -> Rect2i:
	if sections.is_empty():
		return Rect2i()
	var result := sections[0]
	for section in sections.slice(1):
		result = result.merge(section)
	return result

## Edge adjacency: the rects must touch along a side with positive
## overlap on the perpendicular axis — corner contact does not count.
static func _edges_touch(a: Rect2i, b: Rect2i) -> bool:
	var a_end := a.position + a.size
	var b_end := b.position + b.size
	var y_overlap := mini(a_end.y, b_end.y) - maxi(a.position.y, b.position.y)
	var x_overlap := mini(a_end.x, b_end.x) - maxi(a.position.x, b.position.x)
	var side_by_side := (a_end.x == b.position.x or b_end.x == a.position.x) and y_overlap > 0
	var stacked := (a_end.y == b.position.y or b_end.y == a.position.y) and x_overlap > 0
	return side_by_side or stacked

## Total footprint cells of a section list (union, overlaps counted once).
static func _shape_cell_count(sections: Array[Rect2i]) -> int:
	var cells := {}
	for section in sections:
		for x in range(section.position.x, section.end.x):
			for y in range(section.position.y, section.end.y):
				cells[Vector2i(x, y)] = true
	return cells.size()

## True when any section shares a full edge segment (not just a corner)
## with at least one live room's footprint sections.
func _shape_touches_existing(sections: Array[Rect2i]) -> bool:
	if _room_world == null:
		return false
	for room in _room_world.get_rooms():
		if room == null:
			continue
		for room_section in room.global_sections():
			for section in sections:
				if _edges_touch(section, room_section):
					return true
	return false

## Why a new drag rect cannot extend the pending shape, or "" when it
## can. The section must be sized, edge-connected to the pending union,
## and cell-clear of both the pending sections and existing rooms.
func _section_add_error(rect: Rect2i) -> String:
	if rect.size.x < MIN_ROOM_DIMENSION or rect.size.y < MIN_ROOM_DIMENSION \
			or rect.size.x > MAX_ROOM_DIMENSION or rect.size.y > MAX_ROOM_DIMENSION:
		return "size must be %d-%d cells per axis" % [MIN_ROOM_DIMENSION, MAX_ROOM_DIMENSION]
	var touches_pending := false
	for section in _pending_sections:
		if rect.intersects(section):
			return "overlaps the pending shape"
		if _edges_touch(rect, section):
			touches_pending = true
	if not touches_pending:
		return "must share an edge with the pending shape"
	if _room_world != null:
		var overlap_id := _rect_overlapping_room(rect)
		if overlap_id.x != -2147483648:
			return "overlaps room %s" % _id_label(overlap_id)
	return ""

## First room id whose footprint sections intersect the rect, or the
## sentinel Vector2i when the rect is cell-clear of every room.
func _rect_overlapping_room(rect: Rect2i) -> Vector2i:
	const NONE := Vector2i(-2147483648, -2147483648)
	if _room_world == null:
		return NONE
	for room in _room_world.get_rooms():
		if room == null:
			continue
		for room_section in room.global_sections():
			if rect.intersects(room_section):
				return room.room_coordinates
	return NONE

func _finish_drag() -> void:
	var rect := _rect_from_cells(_drag_anchor, _drag_current)
	if not rect.has_area():
		return
	# A drag that lands on existing rooms is discarded outright — there
	# is no valid room to build there, so nothing stays pending.
	if _rect_overlapping_room(rect).x != -2147483648:
		_set_notice("Section overlaps an existing room — discarded.")
		return
	if _pending_sections.is_empty():
		# First section is kept even when invalid so X can open the
		# panel and show why Create is disabled.
		_pending_sections = [rect]
		return
	# Later drags extend the shape; invalid additions are rejected
	# immediately with feedback instead of corrupting the pending union.
	var reason := _section_add_error(rect)
	if reason != "":
		_set_notice("Section rejected: %s" % reason)
		return
	_pending_sections.append(rect)

func _panel_is_open() -> bool:
	return _panel_layer != null and _panel_layer.visible

func _open_panel(_rect: Rect2i) -> void:
	if _panel == null:
		return
	var bounds := _pending_bounds()
	_panel_info.text = "Sections: %d   Cells: %d   Bounds: %dx%d at (%d, %d)" % [
		_pending_sections.size(), _shape_cell_count(_pending_sections),
		bounds.size.x, bounds.size.y, bounds.position.x, bounds.position.y]
	_panel_id_edit.text = _next_room_id_label()
	_panel_id_edit.editable = false
	_panel_show_from_outside.button_pressed = true
	_panel_show_outside.button_pressed = true
	_refresh_panel_status()
	_panel_layer.visible = true

func _close_panel() -> void:
	if _panel_layer != null:
		_panel_layer.visible = false

## Cancels the pending selection and its confirmation panel.
func _cancel_pending() -> void:
	_pending_sections.clear()
	_close_panel()

# ------------------------------------------------------------------
# Room inspector panel (click a room in GRID view)
# ------------------------------------------------------------------

func _room_panel_is_open() -> bool:
	return _room_panel_layer != null and _room_panel_layer.visible

func _close_room_panel() -> void:
	if _room_panel_layer != null:
		_room_panel_layer.visible = false
	_room_panel_room = null
	_room_delete_armed = false

## LMB press+release on the same cell inspects the room there.
func _handle_room_click() -> void:
	_cancel_pending()
	if _room_world == null:
		return
	var room := _room_world.get_room_at_world_cell(cursor_cell)
	if room != null:
		_open_room_panel(room)

func _open_room_panel(room: Room) -> void:
	if room == null or _room_panel == null:
		return
	_room_panel_room = room
	_room_delete_armed = false
	_room_panel_delete.text = "Delete"
	var bounds := room.global_bounds()
	var shape_text := "" if room.shape_sections.is_empty() else "   Sections: %d" % room.shape_sections.size()
	_room_panel_info.text = "ID %s   Origin (%d, %d)   Size %dx%d%s   Options: %s/%s" % [
		_id_label(room.room_coordinates), bounds.position.x, bounds.position.y,
		bounds.size.x, bounds.size.y, shape_text,
		"outside" if room.show_from_outside else "hidden",
		"reveals" if room.show_outside else "conceals"]
	var counts: Dictionary = room.placed_content_counts()
	var parts: Array[String] = []
	if int(counts["blocks"]) > 0:
		parts.append("%d block(s)/furniture" % counts["blocks"])
	if int(counts["carpets"]) > 0:
		parts.append("%d carpet(s)" % counts["carpets"])
	if int(counts["tiles"]) > 0:
		parts.append("%d tile override(s)" % counts["tiles"])
	_room_panel_contents.text = "Contents: " + ("empty" if parts.is_empty() else ", ".join(parts))
	_room_panel_status.text = ""
	var floor_manager := _floor_manager()
	var readonly := _structural_readonly()
	var verdict := {"allowed": false, "reason": "No active floor."}
	if floor_manager != null:
		# On a client this verdict cannot see remote occupants — the
		# server re-validates occupancy authoritatively on the request.
		verdict = floor_manager.can_delete_room(room.room_coordinates)
	_room_panel_delete.disabled = not bool(verdict.get("allowed", false))
	_room_panel_show_from_outside.disabled = false
	_room_panel_show_outside.disabled = false
	if readonly:
		_room_panel_status.text = "Multiplayer: edits are requested from the server." \
			+ ("" if bool(verdict.get("allowed", false)) else " Cannot delete: %s" % str(verdict.get("reason", "")))
	elif not bool(verdict.get("allowed", false)):
		_room_panel_status.text = "Cannot delete: %s" % str(verdict.get("reason", ""))
	else:
		_room_panel_status.text = ""
	# Administration Mode extras: hostile flag + enemy catalogue only
	# make sense while admin tools are active.
	_room_panel_hostile.visible = admin_active
	_room_panel_enemies.visible = admin_active
	if admin_active:
		var spec := floor_manager.active_floor.find_room_spec(room.room_coordinates) \
			if floor_manager != null and floor_manager.active_floor != null else null
		_room_panel_hostile.disabled = _structural_readonly()
		_room_panel_hostile.set_pressed_no_signal(spec != null and spec.hostile)
	# Reflect the room's current options; setting button_pressed does
	# not emit toggled, so this never retriggers the handler.
	_room_panel_show_from_outside.set_pressed_no_signal(room.show_from_outside)
	_room_panel_show_outside.set_pressed_no_signal(room.show_outside)
	var light_spec := floor_manager.active_floor.find_room_spec(room.room_coordinates) \
		if floor_manager != null and floor_manager.active_floor != null else null
	var light_type := light_spec.light_type if light_spec != null else FloorRoomSpec.LightType.OUTDOOR
	_room_panel_light.set_value_no_signal(light_type)
	_room_panel_light_label.text = _light_type_name(light_type)
	# HSlider has no disabled flag — gate input via mouse_filter and
	# dim the whole row when the spec can't be edited.
	var light_locked := _structural_readonly() or light_spec == null
	_room_panel_light.mouse_filter = Control.MOUSE_FILTER_IGNORE if light_locked \
		else Control.MOUSE_FILTER_STOP
	_room_panel_light.modulate.a = 0.45 if light_locked else 1.0
	_room_panel_light_label.modulate.a = _room_panel_light.modulate.a
	_room_panel_layer.visible = true

## Display name for the lighting slider stops.
func _light_type_name(light_type: int) -> String:
	match light_type:
		FloorRoomSpec.LightType.BUILDING: return "Building"
		FloorRoomSpec.LightType.COZY: return "Cozy"
		FloorRoomSpec.LightType.DARK: return "Dark"
	return "Outdoor"

## Lighting slider: persists the room's light class via
## FloorManager.set_room_light_type, then refreshes room visuals so
## the material swap (building exemption, mood tint, lamp pools)
## applies immediately instead of waiting for the next emphasis pass.
func _on_room_light_changed(value: float) -> void:
	var room := _room_panel_room
	if room == null or not is_instance_valid(room):
		return
	_room_panel_light_label.text = _light_type_name(int(value))
	if _structural_readonly():
		var mgr := _floor_manager()
		var ro_spec := mgr.active_floor.find_room_spec(room.room_coordinates) \
			if mgr != null and mgr.active_floor != null else null
		var ro_type := ro_spec.light_type if ro_spec != null else 0
		_room_panel_light.set_value_no_signal(ro_type)
		_room_panel_light_label.text = _light_type_name(ro_type)
		return
	var floor_manager := _floor_manager()
	if floor_manager != null \
			and floor_manager.set_room_light_type(room.room_coordinates, int(value)):
		_room_panel_status.text = "Lighting: %s." % _light_type_name(int(value))
		if _room_world != null and _room_world.visuals != null:
			_room_world.visuals.refresh()
	else:
		var mgr := _floor_manager()
		var spec := mgr.active_floor.find_room_spec(room.room_coordinates) \
			if mgr != null and mgr.active_floor != null else null
		var cur := spec.light_type if spec != null else 0
		_room_panel_light.set_value_no_signal(cur)
		_room_panel_light_label.text = _light_type_name(cur)
		_room_panel_status.text = "Lighting change save failed — no active floor or room spec."

## Checkbox toggle on an existing room: applies live (with the usual
## show/hide animation), mirrors the flags onto the floor spec, and
## persists layout.json immediately.
func _on_room_option_toggled(_pressed: bool = false) -> void:
	var room := _room_panel_room
	if room == null or not is_instance_valid(room):
		return
	if _structural_readonly():
		# Clients never mutate the replica — the request carries both
		# flag values; the authoritative broadcast applies them (or the
		# rejection snaps the checkboxes back in _on_struct_result).
		var mgr := _struct_manager()
		if mgr != null and mgr.request_struct_visibility(room.room_coordinates,
				_room_panel_show_from_outside.button_pressed,
				_room_panel_show_outside.button_pressed):
			_struct_pending += 1
			_room_panel_status.text = "Visibility change requested…"
		return
	room.show_from_outside = _room_panel_show_from_outside.button_pressed
	room.show_outside = _room_panel_show_outside.button_pressed
	var floor_manager := _floor_manager()
	if floor_manager != null and floor_manager.active_floor != null:
		var spec := floor_manager.active_floor.find_room_spec(room.room_coordinates)
		if spec != null:
			spec.show_from_outside = room.show_from_outside
			spec.show_outside = room.show_outside
			floor_manager.save_floor_layout()
	if _room_world != null:
		_room_world.visuals.begin_transition()

## Hostile Room checkbox (admin mode): persists the flag on the
## room's FloorRoomSpec — CombatManager auto-starts an encounter
## when the player enters a hostile room containing live enemies.
func _on_room_hostile_toggled(pressed: bool) -> void:
	var room := _room_panel_room
	if room == null or not is_instance_valid(room):
		return
	if _structural_readonly():
		_room_panel_hostile.set_pressed_no_signal(not pressed)
		_room_panel_status.text = "Multiplayer: edits are sent to the server for approval."
		return
	var floor_manager := _floor_manager()
	if floor_manager != null \
			and floor_manager.set_room_hostile(room.room_coordinates, pressed):
		_room_panel_status.text = "Hostile: %s." % ("on" if pressed else "off")
	else:
		_room_panel_hostile.set_pressed_no_signal(not pressed)
		_room_panel_status.text = "Hostile flag save failed — no active floor or room spec."

func _on_room_enemies_pressed() -> void:
	_open_enemy_panel(_room_panel_room)

func _on_room_delete() -> void:
	if _room_panel_room == null or not is_instance_valid(_room_panel_room):
		_close_room_panel()
		return
	var room_id: Vector2i = _room_panel_room.room_coordinates
	if not _room_delete_armed:
		_room_delete_armed = true
		_room_panel_delete.text = "Confirm"
		_room_panel_status.text = "Click Confirm to permanently delete room %s." % _id_label(room_id)
		return
	_room_delete_armed = false
	_room_panel_delete.text = "Delete"
	if _structural_readonly():
		# Clients request the delete; the broadcast removes the room
		# from the replica and _on_struct_result closes this panel.
		var mgr := _struct_manager()
		if mgr != null and mgr.request_struct_delete(room_id):
			_struct_pending += 1
			_room_panel_status.text = "Delete requested — waiting for server…"
		else:
			_room_panel_status.text = "Not connected — cannot request delete."
		return
	var floor_manager := _floor_manager()
	if floor_manager == null:
		_close_room_panel()
		return
	if floor_manager.remove_room_from_active_floor(room_id):
		_set_notice("Room %s deleted." % _id_label(room_id))
		_room_panel_room = null
		_close_room_panel()
	else:
		var verdict := floor_manager.can_delete_room(room_id)
		_room_panel_status.text = "Delete failed: %s" % str(verdict.get("reason", "unknown"))

func _refresh_panel_status() -> void:
	if _panel_status == null:
		return
	match _shape_validity(_pending_sections):
		SelectionValidity.VALID:
			_panel_status.text = "Area is free."
			_panel_create.disabled = false
		SelectionValidity.OVERLAP:
			_panel_status.text = "Overlaps an existing room or another section."
			_panel_create.disabled = true
		SelectionValidity.ISOLATED:
			_panel_status.text = "Must share an edge with an existing room."
			_panel_create.disabled = true
		SelectionValidity.DISCONNECTED:
			_panel_status.text = "Sections must form one connected shape."
			_panel_create.disabled = true
		SelectionValidity.INVALID:
			_panel_status.text = "Invalid size: rooms need at least %dx%d and at most %d per axis." % [
				MIN_ROOM_DIMENSION, MIN_ROOM_DIMENSION, MAX_ROOM_DIMENSION]
			_panel_create.disabled = true

func _on_panel_create() -> void:
	if _pending_sections.is_empty():
		_close_panel()
		return
	var parsed: Variant = _parse_room_id(_panel_id_edit.text)
	if parsed == null:
		_panel_status.text = "Room ID must be two integers, e.g. 4,7"
		return
	var room_id: Vector2i = parsed
	if _room_id_in_use(room_id):
		_panel_status.text = "Room ID %s is already used." % _id_label(room_id)
		return
	var bounds := _pending_bounds()
	var spec := FloorRoomSpec.new()
	spec.room_id = room_id
	spec.shape_sections = _pending_sections.duplicate()
	spec.global_origin = bounds.position
	spec.size = bounds.size
	spec.show_from_outside = _panel_show_from_outside.button_pressed
	spec.show_outside = _panel_show_outside.button_pressed
	spec.scatter_ground = true
	if _structural_readonly():
		# Clients send the spec; the server validates and broadcasts.
		# Sections/panel stay open until the result arrives — no local
		# floor manager needed, the request only carries the entry.
		var mgr := _struct_manager()
		if mgr != null and mgr.request_struct_create(
				FloorSaveSystem.spec_to_layout_entry(spec)):
			_struct_pending += 1
			_pending_create_room_id = room_id
			_panel_status.text = "Creation requested — waiting for server…"
		else:
			_panel_status.text = "Not connected — cannot request creation."
		return
	var floor_manager := _floor_manager()
	if floor_manager == null:
		_panel_status.text = "No active floor — room creation requires one."
		return
	var room := floor_manager.add_room_to_active_floor(spec)
	if room == null:
		_panel_status.text = "Creation rejected (overlap or invalid room)."
		return
	_set_notice("Room created: %s at (%d, %d) %dx%d (%d section(s))" % [
		_id_label(room_id), spec.global_origin.x, spec.global_origin.y,
		spec.size.x, spec.size.y, _pending_sections.size()])
	_pending_sections.clear()
	_close_panel()
	# Recenter on the new room so the player sees the result.
	if _camera != null:
		var center := _grid.grid_to_screen_position(
			Vector2(spec.global_origin) + Vector2(spec.size) * 0.5, 0.0)
		_camera.focus_on(center)

func _floor_manager() -> FloorManager:
	var world := get_tree().get_first_node_in_group(&"world") as WorldBootstrap
	if world != null:
		return world.floor_manager
	return null

## True while structural edits must be refused: the local peer is a
## multiplayer client whose world is rebuilt only by authoritative
## snapshots/ops. Inspection (grid, room panels) stays available, and
## edits are sent to the server as requests rather than applied locally.
func _structural_readonly() -> bool:
	return is_inside_tree() and MultiplayerManager.is_client(get_tree())

## The shared MultiplayerManager (group "multiplayer_manager"), cached
## with a one-time struct_result hookup for request feedback.
func _struct_manager() -> MultiplayerManager:
	if _struct_mgr != null and is_instance_valid(_struct_mgr):
		return _struct_mgr
	_struct_mgr = get_tree().get_first_node_in_group(&"multiplayer_manager") as MultiplayerManager
	if _struct_mgr != null \
			and not _struct_mgr.struct_result.is_connected(_on_struct_result):
		_struct_mgr.struct_result.connect(_on_struct_result)
	return _struct_mgr

## Server verdict for a structural op — rejections only ever reach the
## requester, but ACCEPTED broadcasts reach every client on the floor
## (payload.requester distinguishes whose request it was). Every client
## refreshes its panels; only the requester counts pending/creates.
## Accepted payloads arrive AFTER the replica already applied the
## change, so the UI only needs to refresh/close panels and report.
func _on_struct_result(_op_id: int, accepted: bool, reason: StringName,
		payload: Dictionary) -> void:
	var mine := accepted and _struct_mgr != null \
		and int(payload.get("requester", 0)) == _struct_mgr.my_peer_id
	if not accepted or mine:
		if _struct_pending > 0:
			_struct_pending -= 1
	if not accepted:
		_set_notice("Structural change rejected: %s" % reason)
		_sync_room_panel_flags()
		return
	match StringName(str(payload.get("op", ""))):
		&"create":
			var room_id := Vector2i(-1, -1)
			var entry: Variant = payload.get("spec")
			if entry is Dictionary:
				var spec := FloorManager.spec_from_layout_entry(entry)
				if spec != null:
					room_id = spec.room_id
			if mine:
				if room_id.x < 0:
					room_id = _pending_create_room_id
				_pending_create_room_id = Vector2i(-1, -1)
				_pending_sections.clear()
				_close_panel()
			_set_notice("Room created: %s" % _id_label(room_id))
			# Recenter on the new replica room like the local path does.
			if mine and _room_world != null and _camera != null:
				var room := _room_world.get_room(room_id)
				if room != null:
					var bounds := room.global_bounds()
					var center := _grid.grid_to_screen_position(
						Vector2(bounds.position) + Vector2(bounds.size) * 0.5, 0.0)
					_camera.focus_on(center)
		&"delete":
			if _room_panel_room != null and not is_instance_valid(_room_panel_room):
				_room_panel_room = null
				_close_room_panel()
			_set_notice("Room deleted.")
		&"visibility":
			_sync_room_panel_flags()
			_set_notice("Visibility updated.")
		&"spawn":
			_set_notice("Spawn point %s." % (
				"placed" if bool(payload.get("place", true)) else "removed"))
		_:
			_set_notice("Structural change applied: %s" % str(payload.get("op", "?")))

## Re-syncs the room panel checkboxes with the replica's authoritative
## flags — called after visibility results (accepted or rejected).
func _sync_room_panel_flags() -> void:
	var room := _room_panel_room
	if room == null or not is_instance_valid(room):
		return
	_room_panel_show_from_outside.set_pressed_no_signal(room.show_from_outside)
	_room_panel_show_outside.set_pressed_no_signal(room.show_outside)

func _room_id_in_use(room_id: Vector2i) -> bool:
	if _room_world != null and _room_world.has_room(room_id):
		return true
	var floor_manager := _floor_manager()
	if floor_manager != null and floor_manager.active_floor != null:
		for spec in floor_manager.active_floor.rooms:
			if spec != null and spec.room_id == room_id:
				return true
	return false

## First unused room id scanning right along row 0 — deterministic and
## collision-free because used ids are checked against both the live
## registry and the floor's spec list.
func _next_room_id() -> Vector2i:
	var candidate := Vector2i.ZERO
	while _room_id_in_use(candidate):
		candidate.x += 1
	return candidate

func _next_room_id_label() -> String:
	return _id_label(_next_room_id())

static func _id_label(room_id: Vector2i) -> String:
	return "%d,%d" % [room_id.x, room_id.y]

func _parse_room_id(text: String) -> Variant:
	var parts := text.split(",")
	if parts.size() != 2:
		return null
	var xs := parts[0].strip_edges()
	var ys := parts[1].strip_edges()
	if not xs.is_valid_int() or not ys.is_valid_int():
		return null
	return Vector2i(xs.to_int(), ys.to_int())

func _set_notice(text: String) -> void:
	_notice = text
	_notice_until_ms = Time.get_ticks_msec() + 4000

# ------------------------------------------------------------------
# Camera / cursor
# ------------------------------------------------------------------

## World-cell under the mouse, or Vector2i.ZERO when unavailable.
func cursor_cell_position() -> Vector2i:
	return cursor_cell

func _update_cursor_cell() -> void:
	if _grid == null:
		cursor_cell_valid = false
		return
	if cursor_override_valid:
		cursor_cell = cursor_override
		cursor_cell_valid = true
		return
	cursor_cell = cursor_cell_for_world_position(get_global_mouse_position())
	cursor_cell_valid = true

## Global world-cell for an arbitrary world position. Split out from
## _update_cursor_cell so the conversion can be exercised without a
## real mouse (headless tests).
func cursor_cell_for_world_position(world_position: Vector2) -> Vector2i:
	if _grid == null:
		return Vector2i.ZERO
	return _grid.screen_to_grid(world_position)

## Centers the camera on the floor's room bounds (or the grid origin
## when the floor has no rooms yet) at the widest gameplay zoom.
func _focus_overview() -> void:
	if _camera == null:
		return
	var center := Vector2.ZERO
	if _room_world != null:
		var bounds := _room_world.get_world_cell_bounds()
		if bounds.has_area():
			var mid := Vector2(bounds.position) + Vector2(bounds.size) * 0.5
			center = _grid.grid_to_screen_position(mid, 0.0)
		else:
			center = _grid.grid_to_screen_position(Vector2.ZERO, 0.0)
	var widest := _camera.zoom_levels.size() - 1
	_camera.focus_on(center, widest)

func _update_hud() -> void:
	if _hud_label == null:
		return
	var lines: Array[String] = []
	if admin_active:
		lines.append("ADMINISTRATION MODE  [V] %s view  [H] ally cells  [E] enemy cells  [R] enemies  [B] overview  [Q/Esc] normal" % (
			"blueprint" if admin_blueprint else "rooms"))
		if tool == Tool.BATTLE_ALLY:
			lines.append("[H] ally tool  LMB: %s ally start cell" % _battle_cell_action(FloorManager.BATTLE_TEAM_ALLY))
		elif tool == Tool.BATTLE_ENEMY:
			lines.append("[E] enemy tool  LMB: %s enemy start cell" % _battle_cell_action(FloorManager.BATTLE_TEAM_ENEMY))
		else:
			lines.append("[H] ally start cells  [E] enemy start cells — battles pick a random marked cell per side")
	else:
		lines.append("CREATION MODE  [V] %s view  [Q/E] administration  [Esc] normal  [B] overview  [MMB-drag/WASD] pan" % (
			"grid" if view_mode == ViewMode.GRID else "rooms"))
	if not admin_active:
		if tool == Tool.CREATE_ROOM:
			lines.append("[C] select tool  LMB drag: add section  [X] confirm  [Bksp] undo  RMB: cancel")
			var rect := _selection_rect()
			if rect.has_area():
				var section_count := _pending_sections.size() + (1 if _dragging else 0)
				lines.append("Shape: %d section(s), bounds %dx%d at (%d, %d)" % [
					section_count, rect.size.x, rect.size.y, rect.position.x, rect.position.y])
				if not _dragging and not _panel_is_open():
					lines.append("Press [X] to place it, RMB to cancel")
		elif tool == Tool.SPAWN:
			var spawns := _active_spawn_cells()
			lines.append("[G] spawn tool  LMB: %s spawn  (%d/%d placed)" % [
				"remove" if spawns.has(cursor_cell) else "place",
				spawns.size(), Floor.MAX_SPAWN_POINTS])
		elif tool == Tool.PORTAL:
			var floor_manager := _floor_manager()
			var hovered: FloorPortal = null
			if floor_manager != null and floor_manager.active_floor != null:
				hovered = floor_manager.portal_at(cursor_cell)
			lines.append("[H] portal tool  LMB: %s" % (
				"edit portal" if hovered != null else "place portal"))
			if hovered != null:
				lines.append("Portal → " + _portal_dest_label(hovered.destination_floor_id))
		else:
			lines.append("[C] create room tool  [G] spawn point tool  [H] floor portal tool  [Q/E] administration")
	if _structural_readonly():
		lines.append("MULTIPLAYER — edits are server-authoritative")
		if _struct_pending > 0:
			lines.append("%d structural request(s) pending…" % _struct_pending)
	if cursor_cell_valid:
		lines.append("Cell: (%d, %d)" % [cursor_cell.x, cursor_cell.y])
	if _notice != "" and Time.get_ticks_msec() < _notice_until_ms:
		lines.append(_notice)
	if _camera != null:
		lines.append("Zoom: %.2f" % _camera.zoom.x)
	_hud_label.text = "\n".join(lines)

# ------------------------------------------------------------------
# Grid rendering (GRID view)
# ------------------------------------------------------------------

func _draw() -> void:
	if _grid == null or _room_world == null:
		return
	if admin_active:
		if admin_blueprint:
			var admin_range := _visible_cell_range()
			if admin_range.size.x > 0 and admin_range.size.y > 0:
				_draw_grid_lines(admin_range)
				_draw_room_bounds()
		_draw_battle_cells()
		_draw_cursor_cell()
		return
	var cell_range := _visible_cell_range()
	if cell_range.size.x <= 0 or cell_range.size.y <= 0:
		return
	_draw_grid_lines(cell_range)
	_draw_room_bounds()
	_draw_selection_preview()
	_draw_spawn_points()
	_draw_portals()
	_draw_cursor_cell()

## World-cell range covering the camera's visible rect, padded by one
## cell so edges stay covered while panning.
func _visible_cell_range() -> Rect2i:
	var camera := get_viewport().get_camera_2d()
	var view_size := get_viewport().get_visible_rect().size
	var center := Vector2.ZERO
	var zoom := 1.0
	if camera != null:
		center = camera.get_screen_center_position()
		zoom = maxf(camera.zoom.x, 0.001)
	var half := view_size * 0.5 / zoom
	var world_rect := Rect2(center - half, half * 2.0)
	var min_cell := Vector2i(MAX_DRAW_AXIS, MAX_DRAW_AXIS)
	var max_cell := Vector2i(-MAX_DRAW_AXIS, -MAX_DRAW_AXIS)
	for corner in [world_rect.position, world_rect.position + Vector2(world_rect.size.x, 0.0),
			world_rect.end, world_rect.position + Vector2(0.0, world_rect.size.y)]:
		var cell := _grid.screen_to_grid(corner)
		min_cell = Vector2i(mini(min_cell.x, cell.x), mini(min_cell.y, cell.y))
		max_cell = Vector2i(maxi(max_cell.x, cell.x), maxi(max_cell.y, cell.y))
	min_cell -= Vector2i.ONE
	max_cell += Vector2i.ONE
	# Clamp to a sane draw budget; the grid is infinite but _draw is not.
	if max_cell.x - min_cell.x > MAX_DRAW_AXIS or max_cell.y - min_cell.y > MAX_DRAW_AXIS:
		var mid := Vector2i(
			int((min_cell.x + max_cell.x) * 0.5),
			int((min_cell.y + max_cell.y) * 0.5))
		min_cell = mid - Vector2i(MAX_DRAW_AXIS * 0.5, MAX_DRAW_AXIS * 0.5)
		max_cell = mid + Vector2i(MAX_DRAW_AXIS * 0.5, MAX_DRAW_AXIS * 0.5)
	return Rect2i(min_cell, max_cell - min_cell + Vector2i.ONE)

## Cell diamonds are centered on integer anchors; their edges lie on
## half-integer grid lines. Lines are drawn at u/v = k + 0.5 so they
## align with the cells players actually see and hover.
func _draw_grid_lines(cell_range: Rect2i) -> void:
	var line_color := Color(1.0, 1.0, 1.0, 0.07)
	var y0 := float(cell_range.position.y) - 2.0
	var y1 := float(cell_range.end.y) + 2.0
	for k in range(cell_range.position.x - 1, cell_range.end.x + 1):
		var u := float(k) + 0.5
		var a := _grid.grid_to_screen_position(Vector2(u, y0), 0.0)
		var b := _grid.grid_to_screen_position(Vector2(u, y1), 0.0)
		draw_line(a, b, line_color, 1.0)
	var x0 := float(cell_range.position.x) - 2.0
	var x1 := float(cell_range.end.x) + 2.0
	for k in range(cell_range.position.y - 1, cell_range.end.y + 1):
		var v := float(k) + 0.5
		var a := _grid.grid_to_screen_position(Vector2(x0, v), 0.0)
		var b := _grid.grid_to_screen_position(Vector2(x1, v), 0.0)
		draw_line(a, b, line_color, 1.0)

## Iso tile fill + outline for each registered room's footprint plus
## its room id at the centroid. Shaped rooms draw their union outline;
## rectangular rooms get the same tiles via a single section. Each
## room gets a deterministic shade from its id so neighbours read
## apart, and the room under the cursor shimmers while hovered
## (inspection tool only — not while the create tool is active).
func _draw_room_bounds() -> void:
	var font := PixelUi.ui_font()
	if font == null:
		font = ThemeDB.fallback_font
	# One spatial lookup per frame instead of scanning every room's
	# sections for the hover check (inspection tool only).
	var hovered_room: Room = null
	if cursor_cell_valid and tool != Tool.CREATE_ROOM:
		hovered_room = _room_world.get_room_at_world_cell(cursor_cell)
	var rooms := _room_world.get_rooms()
	var live := {}
	for room in rooms:
		if room != null and is_instance_valid(room):
			live[room] = true
	# Release cached ops for rooms that left the floor.
	for room_id in _room_draw_cache.keys():
		var stale: Dictionary = _room_draw_cache[room_id]
		if not is_instance_valid(stale.room) or not live.has(stale.room):
			_room_draw_cache.erase(room_id)
	for room in rooms:
		if room == null or not is_instance_valid(room):
			continue
		var sections := room.global_sections()
		var room_id := room.get_instance_id()
		var entry: Dictionary = _room_draw_cache.get(room_id, {})
		if entry.is_empty() or entry.sections != sections:
			entry = {"room": room, "sections": sections,
				"ops": _build_room_draw_ops(sections)}
			_room_draw_cache[room_id] = entry
		var tint := _room_tint(room)
		if room == hovered_room:
			tint = _hover_shimmer(tint)
		for op in entry.ops:
			draw_texture(op[0],
				_grid.grid_to_screen_position(op[1], 0.0) - op[2], tint)
		if font != null:
			var bounds := room.global_bounds()
			var center := _grid.grid_to_screen_position(
				Vector2(bounds.position) + Vector2(bounds.size) * 0.5, 0.0)
			draw_string(font, center + Vector2(-16.0, 4.0), "(%d, %d)" % [
				room.room_coordinates.x, room.room_coordinates.y],
				HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.8, 0.95, 1.0, 0.85))

## Deterministic per-room tint: independent red/green multipliers
## derived from the room id shift the blue hue a little (azure ↔
## deep blue) while blue stays dominant.
func _room_tint(room: Room) -> Color:
	var h := room.room_coordinates
	var r := 0.60 + 0.40 * float(absi(h.x * 73856093 +
		h.y * 19349663) % 1000) / 1000.0
	var g := 0.45 + 0.55 * float(absi(h.x * 83492791 +
		h.y * 2971215073) % 1000) / 1000.0
	var b := 0.80 + 0.20 * float(absi(h.x * 2654435761 +
		h.y * 40503) % 1000) / 1000.0
	return Color(r, g, b, 0.9)

## Gentle brightness shimmer for the hovered room: lerps the shade
## toward white on a slow sine so it reads as a soft flash.
func _hover_shimmer(base: Color) -> Color:
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * TAU * 1.4)
	return base.lerp(Color(1.0, 1.0, 1.0, base.a), 0.25 + 0.30 * pulse)

## Iso tile outline for a set of global cell sections: every cell whose
## boundary-edge pattern is a single edge or two adjacent edges draws
## the matching tile; interior and complex-edge cells draw nothing
## (callers keep a polygon underlay for those). Sections may overlap;
## cells are unioned so shared edges stay hidden.
func _draw_shape_tiles(sections: Array, tint: Color, palette := PALETTE_VALID,
		fill_texture: Texture2D = null) -> void:
	var cells := {}
	for section in sections:
		for y in range(section.position.y, section.end.y):
			for x in range(section.position.x, section.end.x):
				cells[Vector2i(x, y)] = true
	var masks := {}
	for cell in cells:
		masks[cell] = _boundary_mask(cell, cells)
	var inner_marks := _plan_inner_marks(cells, masks, palette)
	var marked := {}
	for mark in inner_marks:
		marked[mark[0]] = true
	# Fill only cells that get no tile of their own — edge/corner and
	# inner-mark tiles carry their own fill, so every cell ends up
	# with exactly one fill layer and a uniform shade.
	if fill_texture != null:
		for cell in cells:
			if _edge_tile_for_mask(masks[cell], palette) != null or marked.has(cell):
				continue
			var fill_center := _grid.grid_to_screen_position(Vector2(cell), 0.0)
			draw_texture(fill_texture,
				fill_center - Vector2(fill_texture.get_size()) * 0.5, tint)
	for mark in inner_marks:
		var mark_center := _grid.grid_to_screen_position(Vector2(mark[0]), 0.0)
		draw_texture(mark[1], mark_center - Vector2(mark[1].get_size()) * 0.5, tint)
	for cell in cells:
		var texture := _edge_tile_for_mask(masks[cell], palette)
		if texture == null:
			continue
		var center := _grid.grid_to_screen_position(Vector2(cell), 0.0)
		draw_texture(texture, center - Vector2(texture.get_size()) * 0.5, tint)

## Precomputes every tile draw for a room footprint once, in the same
## order _draw_shape_tiles emits them (fill cells, inner-corner marks,
## edge/corner tiles) with the room palette + no-border fill. Returns
## [texture, grid_position, half_size] triples — positions stay in
## grid space so camera moves/pans never invalidate the cache.
func _build_room_draw_ops(sections: Array) -> Array:
	var cells := {}
	for section in sections:
		for y in range(section.position.y, section.end.y):
			for x in range(section.position.x, section.end.x):
				cells[Vector2i(x, y)] = true
	var masks := {}
	for cell in cells:
		masks[cell] = _boundary_mask(cell, cells)
	var inner_marks := _plan_inner_marks(cells, masks, PALETTE_ROOM)
	var marked := {}
	for mark in inner_marks:
		marked[mark[0]] = true
	var ops := []
	if NO_BORDER_ROOM_TEXTURE != null:
		var fill_half := NO_BORDER_ROOM_TEXTURE.get_size() * 0.5
		for cell in cells:
			if _edge_tile_for_mask(masks[cell], PALETTE_ROOM) != null \
					or marked.has(cell):
				continue
			ops.append([NO_BORDER_ROOM_TEXTURE, Vector2(cell), fill_half])
	for mark in inner_marks:
		ops.append([mark[1], Vector2(mark[0]), mark[1].get_size() * 0.5])
	for cell in cells:
		var texture := _edge_tile_for_mask(masks[cell], PALETTE_ROOM)
		if texture == null:
			continue
		ops.append([texture, Vector2(cell), texture.get_size() * 0.5])
	return ops

## Boundary-edge bitmask for one cell: a bit is set when the neighbor
## in that grid direction is absent from the shape.
func _boundary_mask(cell: Vector2i, cells: Dictionary) -> int:
	var mask := 0
	if not cells.has(cell + Vector2i(-1, 0)):
		mask |= EDGE_UL
	if not cells.has(cell + Vector2i(0, -1)):
		mask |= EDGE_UR
	if not cells.has(cell + Vector2i(1, 0)):
		mask |= EDGE_LR
	if not cells.has(cell + Vector2i(0, 1)):
		mask |= EDGE_LL
	return mask

## Side/corner tile for a boundary mask in the given palette, or null
## for masks with no dedicated tile (interior, opposite edges, 3-edge).
func _edge_tile_for_mask(mask: int, palette: int) -> Texture2D:
	# Side order matches SIDE_TILES: UL, UR, LR, LL.
	var side := -1
	if mask == EDGE_UL:
		side = 0
	elif mask == EDGE_UR:
		side = 1
	elif mask == EDGE_LR:
		side = 2
	elif mask == EDGE_LL:
		side = 3
	if side >= 0:
		return SIDE_TILES[palette][side]
	# Corner order matches CORNER_TILES: TOP, RIGHT, BOTTOM, LEFT.
	var corner := -1
	if mask == (EDGE_UL | EDGE_UR):
		corner = 0
	elif mask == (EDGE_UR | EDGE_LR):
		corner = 1
	elif mask == (EDGE_LL | EDGE_LR):
		corner = 2
	elif mask == (EDGE_UL | EDGE_LL):
		corner = 3
	if corner >= 0:
		return CORNER_TILES[palette][corner]
	if palette == PALETTE_WARNING:
		return _warning_special_tile(mask)
	return null

## Warning-only tiles for the remaining boundary masks: 3-edge dead
## ends, opposite-edge corridors, and the fully-bordered 1x1 cell.
func _warning_special_tile(mask: int) -> Texture2D:
	# 3-edge masks = all edges except the open one.
	if mask == (EDGE_UL | EDGE_UR | EDGE_LR):
		return WARNING_C_OPEN_MISSING_LL
	if mask == (EDGE_UL | EDGE_UR | EDGE_LL):
		return WARNING_C_OPEN_MISSING_LR
	if mask == (EDGE_UL | EDGE_LR | EDGE_LL):
		return WARNING_C_OPEN_MISSING_UR
	if mask == (EDGE_UR | EDGE_LR | EDGE_LL):
		return WARNING_C_OPEN_MISSING_UL
	# Opposite-edge corridor masks.
	if mask == (EDGE_UL | EDGE_LR):
		return WARNING_H_OPEN_A
	if mask == (EDGE_UR | EDGE_LL):
		return WARNING_H_OPEN_B
	# Isolated single cell — every edge is a boundary.
	if mask == (EDGE_UL | EDGE_UR | EDGE_LR | EDGE_LL):
		return WARNING_FULL
	return null

## Concave (reflex) vertices: exactly 3 of the 4 cells around a grid
## vertex are occupied, so the outline turns inward. Returns [cell,
## texture] pairs — the mark is drawn on an occupied neighbor cell
## whose own mask has no edge tile, so the two opaque tiles never
## overlap.
func _plan_inner_marks(cells: Dictionary, masks: Dictionary, palette: int) -> Array:
	var reflex := {}
	for cell: Vector2i in cells:
		var x := cell.x
		var y := cell.y
		# Doubled-int vertex key -> the 4 cells touching that vertex.
		var verts := {
			Vector2i(2 * x - 1, 2 * y - 1): [cell, cell + Vector2i(-1, 0),
				cell + Vector2i(0, -1), cell + Vector2i(-1, -1)],
			Vector2i(2 * x + 1, 2 * y - 1): [cell, cell + Vector2i(0, -1),
				cell + Vector2i(1, 0), cell + Vector2i(1, -1)],
			Vector2i(2 * x + 1, 2 * y + 1): [cell, cell + Vector2i(1, 0),
				cell + Vector2i(0, 1), cell + Vector2i(1, 1)],
			Vector2i(2 * x - 1, 2 * y + 1): [cell, cell + Vector2i(-1, 0),
				cell + Vector2i(0, 1), cell + Vector2i(-1, 1)],
		}
		for v in verts:
			if reflex.has(v):
				continue
			var present := 0
			for c in verts[v]:
				if cells.has(c):
					present += 1
			if present == 3:
				reflex[v] = verts[v]
	var marks := []
	for v in reflex:
		var draw_cell := _inner_mark_cell(reflex[v], masks)
		if draw_cell.x == -2147483648:
			continue
		var texture := _inner_tile_for_vertex(v, draw_cell, palette)
		if texture == null:
			continue
		marks.append([draw_cell, texture])
	return marks

## Picks an occupied cell around reflex vertex v whose boundary mask
## draws no edge tile (so the opaque inner mark cannot overdraw one).
## Returns the sentinel when every candidate already shows a tile.
func _inner_mark_cell(candidates: Array, masks: Dictionary) -> Vector2i:
	const NONE := Vector2i(-2147483648, -2147483648)
	for c in candidates:
		if masks.has(c) and _edge_tile_for_mask(masks[c], PALETTE_VALID) == null:
			return c
	return NONE

## Inner-corner tile whose mark vertex coincides with reflex vertex v
## when the tile is centered on draw_cell. INNER_TILES order: TOP,
## RIGHT, BOTTOM, LEFT.
func _inner_tile_for_vertex(v: Vector2i, draw_cell: Vector2i, palette: int) -> Texture2D:
	if v == Vector2i(2 * draw_cell.x - 1, 2 * draw_cell.y - 1):
		return INNER_TILES[palette][0]
	if v == Vector2i(2 * draw_cell.x + 1, 2 * draw_cell.y - 1):
		return INNER_TILES[palette][1]
	if v == Vector2i(2 * draw_cell.x + 1, 2 * draw_cell.y + 1):
		return INNER_TILES[palette][2]
	if v == Vector2i(2 * draw_cell.x - 1, 2 * draw_cell.y + 1):
		return INNER_TILES[palette][3]
	return null

## Iso hover tile under the cursor: the pending shape's validity wins
## (invalid union -> warning tile), then room occupancy (blocked tile),
## otherwise the free-cell tile. Same idea as RoomHoverHighlight's
## normal/construction tiles, but state-driven for editing.
func _draw_cursor_cell() -> void:
	if not cursor_cell_valid:
		return
	var texture := _hover_texture_for_cursor()
	if texture == null:
		return
	var center := _grid.grid_to_screen_position(Vector2(cursor_cell), 0.0)
	draw_texture(texture, center - Vector2(texture.get_size()) * 0.5)

func _hover_texture_for_cursor() -> Texture2D:
	if tool == Tool.CREATE_ROOM and (_dragging or not _pending_sections.is_empty()):
		var candidate := _pending_sections.duplicate()
		if _dragging:
			candidate.append(_rect_from_cells(_drag_anchor, _drag_current))
		if _shape_validity(candidate) != SelectionValidity.VALID:
			return HOVER_WARNING_TEXTURE
	if _room_world != null and _room_world.get_room_at_world_cell(cursor_cell) != null:
		return HOVER_BLOCKED_TEXTURE
	return HOVER_POSITIVE_TEXTURE

## Spawn-point markers: the floor's spawn cells (Floor.spawn_points,
## global world cells) drawn with the spawn sprite. While the spawn
## tool is active the cursor cell gets a ghost preview — green when
## the click would place, dimmed when it would remove, red when the
## action is refused.
func _draw_spawn_points() -> void:
	if SPAWN_TEXTURE == null:
		return
	var half := Vector2(SPAWN_TEXTURE.get_size()) * 0.5
	for cell in _active_spawn_cells():
		var marker_center := _grid.grid_to_screen_position(Vector2(cell), 0.0)
		draw_texture(SPAWN_TEXTURE, marker_center - half)
	if tool != Tool.SPAWN or not cursor_cell_valid:
		return
	var ghost_center := _grid.grid_to_screen_position(Vector2(cursor_cell), 0.0)
	if _active_spawn_cells().has(cursor_cell):
		draw_texture(SPAWN_TEXTURE, ghost_center - half, Color(1.0, 1.0, 1.0, 0.45))
		return
	var tint := Color(1.0, 1.0, 1.0, 0.6)
	if not _structural_readonly():
		var floor_manager := _floor_manager()
		var allowed := floor_manager != null \
			and bool(floor_manager.can_place_spawn_point(cursor_cell).get("allowed", false))
		tint = Color(0.55, 1.0, 0.6, 0.8) if allowed else Color(1.0, 0.45, 0.4, 0.8)
	draw_texture(SPAWN_TEXTURE, ghost_center - half, tint)

## Portal markers: every FloorPortal on the active floor draws a
## purple diamond at its global cell — deliberately distinct from the
## spawn sprite, room tiles, and connection markers. While the portal
## tool is active each marker also shows its destination floor name,
## and the cursor cell gets a ghost preview (green = cell free for a
## new portal, red = refused, dim = a portal already sits there).
func _draw_portals() -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		return
	var font := PixelUi.ui_font()
	if font == null:
		font = ThemeDB.fallback_font
	for portal in floor_manager.active_floor.portals:
		if portal == null:
			continue
		var center := _grid.grid_to_screen_position(Vector2(portal.world_cell), 0.0)
		_draw_portal_marker(center, portal, 1.0)
		if tool == Tool.PORTAL and font != null:
			var dest_label := _portal_dest_label(portal.destination_floor_id)
			draw_string(font, center + Vector2(-24.0, 20.0), "→ " + dest_label,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.85, 0.7, 1.0, 0.9))
	if tool != Tool.PORTAL or not cursor_cell_valid:
		return
	var ghost_center := _grid.grid_to_screen_position(Vector2(cursor_cell), 0.0)
	var existing := floor_manager.portal_at(cursor_cell)
	if existing != null:
		_draw_portal_marker(ghost_center, existing, 0.45)
		return
	var status := floor_manager.portal_cell_status(cursor_cell)
	var tint := Color(0.55, 1.0, 0.6, 0.8) if bool(status.get("free", false)) \
		else Color(1.0, 0.45, 0.4, 0.8)
	_draw_portal_diamond(ghost_center, tint)

## One portal marker: filled diamond + outline, sized like the spawn
## cell sprite so it reads at the same scale. alpha < 1 ghosts it.
func _draw_portal_marker(center: Vector2, _portal: FloorPortal, alpha: float) -> void:
	_draw_portal_diamond(center, Color(0.62, 0.35, 0.95, alpha))
	var font := PixelUi.ui_font()
	if font == null:
		font = ThemeDB.fallback_font
	if font != null:
		draw_string(font, center + Vector2(-6.0, 4.0), "P",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 1.0, 1.0, alpha))

func _draw_portal_diamond(center: Vector2, fill: Color) -> void:
	var r := 9.0
	var points := PackedVector2Array([
		center + Vector2(0.0, -r), center + Vector2(r, 0.0),
		center + Vector2(0.0, r), center + Vector2(-r, 0.0)])
	draw_colored_polygon(points, fill)
	draw_polyline(points + PackedVector2Array([points[0]]),
		Color(1.0, 1.0, 1.0, fill.a * 0.8), 1.5)

## Display label for a destination floor: readable name plus the id
## in brackets, matching the editor's panel convention.
func _portal_dest_label(floor_id: StringName) -> String:
	var floor_manager := _floor_manager()
	if floor_manager != null:
		var dest := floor_manager.get_floor(floor_id)
		if dest != null:
			var label := dest.display_name if not dest.display_name.is_empty() \
				else String(dest.floor_id)
			return "%s [%s]" % [label, dest.floor_id]
	return String(floor_id)

## Battle start cells (Administration Mode): every marked cell on the
## active floor draws a colored diamond at its world position — blue
## "A" for allies, red "E" for enemies. While a battle tool is armed
## the cursor cell gets a ghost preview: green = click would place,
## dimmed = click would remove, red = outside every room.
func _draw_battle_cells() -> void:
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		return
	var font := PixelUi.ui_font()
	if font == null:
		font = ThemeDB.fallback_font
	for room in _room_world.get_rooms():
		if room == null or not is_instance_valid(room):
			continue
		var cells := floor_manager.battle_cells_for_room(
			floor_manager.active_floor, room.room_coordinates)
		for local in cells.get("allies", []):
			_draw_battle_marker(room.world_cell_coordinates(local),
				Color(0.4, 0.6, 1.0, 0.9), "A", font)
		for local in cells.get("enemies", []):
			_draw_battle_marker(room.world_cell_coordinates(local),
				Color(1.0, 0.4, 0.35, 0.9), "E", font)
	if (tool != Tool.BATTLE_ALLY and tool != Tool.BATTLE_ENEMY) \
			or not cursor_cell_valid:
		return
	var ghost_center := _grid.grid_to_screen_position(Vector2(cursor_cell), 0.0)
	var team := FloorManager.BATTLE_TEAM_ALLY if tool == Tool.BATTLE_ALLY \
		else FloorManager.BATTLE_TEAM_ENEMY
	var room := _room_world.get_room_at_world_cell(cursor_cell)
	var fill := Color(0.4, 0.6, 1.0, 0.45) if team == FloorManager.BATTLE_TEAM_ALLY \
		else Color(1.0, 0.4, 0.35, 0.45)
	if room == null:
		fill = Color(1.0, 0.45, 0.4, 0.5)
	else:
		var spec := floor_manager.active_floor.find_room_spec(room.room_coordinates)
		var marked: Array = FloorManager.spec_battle_cells(spec)[
			"allies" if team == FloorManager.BATTLE_TEAM_ALLY else "enemies"]
		if marked.has(room.local_cell_coordinates(cursor_cell)):
			fill.a = 0.25  # already marked — the click removes it
	_draw_battle_diamond(ghost_center, fill)

func _draw_battle_marker(world_cell: Vector2i, fill: Color, letter: String,
		font: Font) -> void:
	var center := _grid.grid_to_screen_position(Vector2(world_cell), 0.0)
	_draw_battle_diamond(center, fill)
	if font != null:
		draw_string(font, center + Vector2(-3.0, 4.0), letter,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, fill.a))

func _draw_battle_diamond(center: Vector2, fill: Color) -> void:
	var r := 9.0
	var points := PackedVector2Array([
		center + Vector2(0.0, -r), center + Vector2(r, 0.0),
		center + Vector2(0.0, r), center + Vector2(-r, 0.0)])
	draw_colored_polygon(points, fill)
	draw_polyline(points + PackedVector2Array([points[0]]),
		Color(1.0, 1.0, 1.0, fill.a * 0.8), 1.5)

## Pending shape preview: the union draws iso room tiles in the
## palette matching its validity — green valid, orange blocked
## (overlap/isolated/disconnected), red warning (invalid size).
func _draw_selection_preview() -> void:
	if tool != Tool.CREATE_ROOM:
		return
	var drag_rect := Rect2i()
	var has_drag := _dragging and _rect_from_cells(_drag_anchor, _drag_current).has_area()
	if has_drag:
		drag_rect = _rect_from_cells(_drag_anchor, _drag_current)
	var preview_sections := _pending_sections.duplicate()
	if has_drag:
		preview_sections.append(drag_rect)
	if preview_sections.is_empty():
		return
	var validity := _shape_validity(preview_sections)
	var palette := PALETTE_VALID
	if validity == SelectionValidity.OVERLAP or validity == SelectionValidity.ISOLATED \
			or validity == SelectionValidity.DISCONNECTED:
		palette = PALETTE_BLOCKED
	elif validity == SelectionValidity.INVALID:
		palette = PALETTE_WARNING
	_draw_shape_tiles(preview_sections, Color(1.0, 1.0, 1.0, 0.75), palette)
	if not has_drag:
		return
	var font := PixelUi.ui_font()
	if font == null:
		font = ThemeDB.fallback_font
	if font != null:
		var center := _grid.grid_to_screen_position(
			Vector2(drag_rect.position) + Vector2(drag_rect.size) * 0.5, 0.0)
		var status := "valid" if validity == SelectionValidity.VALID else \
			("overlap" if validity == SelectionValidity.OVERLAP else \
			("isolated" if validity == SelectionValidity.ISOLATED else \
			("disconnected" if validity == SelectionValidity.DISCONNECTED else "invalid")))
		var label_color := Color(0.45, 1.0, 0.6, 0.9)
		if palette == PALETTE_BLOCKED:
			label_color = Color(1.0, 0.65, 0.3, 0.9)
		elif palette == PALETTE_WARNING:
			label_color = Color(1.0, 0.4, 0.35, 0.9)
		draw_string(font, center + Vector2(-30.0, 4.0),
			"%dx%d  (%d, %d)  %s" % [drag_rect.size.x, drag_rect.size.y,
				drag_rect.position.x, drag_rect.position.y, status],
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, label_color)
