class_name ItemTooltip
extends PanelContainer

## Shared item hover tooltip for the bag and the chest loot window:
## a small PixelUi-styled card with the item icon, display name and
## description that follows the cursor while visible.
##
## Usage: add as a direct child of the panel's CanvasLayer, then
## slot.mouse_entered -> show_for(item_id), mouse_exited -> hide_tip.
## The card ignores mouse input so it never blocks slot hover.

## Chrome/typography mirror CombatUI's ability-slot tooltip
## (_slot_tooltip_node): 9-patch panel, 10px name, 8px dim wrapped
## description — the item card is the same panel, item-flavored.

const WIDTH := 196.0
const ICON_SIZE := 32.0
const DESC_WRAP := 140.0
const MOUSE_OFFSET := Vector2(14.0, 12.0)
const EDGE_MARGIN := 8.0

var _icon: TextureRect
var _name: Label
var _desc: Label

func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(WIDTH, 0)
	# Same 9-patch chrome as the combat skill tooltip.
	add_theme_stylebox_override(&"panel",
		PixelUi.panel_9patch_style(PixelUi.PANEL_9PATCH_MARGIN, 6.0))
	PixelUi.nearest(self)

	var margin := MarginContainer.new()
	for side in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 5)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)

	_icon = TextureRect.new()
	_icon.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_icon)

	var texts := VBoxContainer.new()
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_theme_constant_override(&"separation", 2)
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(texts)

	_name = Label.new()
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.style_label(_name, PixelUi.TEXT_COLOR, 10)
	texts.add_child(_name)

	_desc = Label.new()
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Explicit wrap width — autowrap labels don't reliably inherit
	# the container's width (same fix as the skill tooltip).
	_desc.custom_minimum_size = Vector2(DESC_WRAP, 0)
	_desc.clip_text = true
	_desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	PixelUi.style_label(_desc, PixelUi.TEXT_DIM, 8)
	texts.add_child(_desc)

## Shows the card for an item at the cursor; safe to call repeatedly.
func show_for(item_id: StringName) -> void:
	_icon.texture = ItemCatalog.icon_texture(item_id)
	var d := ItemCatalog.def(item_id)
	_name.text = str(d.get("display_name", "Item"))
	_desc.text = str(d.get("description", ""))
	_desc.visible = _desc.text != ""
	visible = true

func hide_tip() -> void:
	visible = false

func _process(_delta: float) -> void:
	if not visible:
		return
	# Follow the cursor, clamped inside the viewport so the card
	# never slides off-screen near the edges. The mouse arrives in
	# viewport pixels; the inverse canvas transform puts it in this
	# layer's coordinate space.
	var pos := get_canvas_transform().affine_inverse() \
		* get_viewport().get_mouse_position() + MOUSE_OFFSET
	var canvas_rect := get_canvas_transform().affine_inverse() \
		* get_viewport().get_visible_rect()
	var card_size := get_size()
	pos.x = clampf(pos.x, canvas_rect.position.x + EDGE_MARGIN,
		maxf(canvas_rect.position.x + EDGE_MARGIN,
			canvas_rect.end.x - card_size.x - EDGE_MARGIN))
	pos.y = clampf(pos.y, canvas_rect.position.y + EDGE_MARGIN,
		maxf(canvas_rect.position.y + EDGE_MARGIN,
			canvas_rect.end.y - card_size.y - EDGE_MARGIN))
	position = pos
