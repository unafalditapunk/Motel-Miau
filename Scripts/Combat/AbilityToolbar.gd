class_name AbilityToolbar
extends Control

## Battle toolbar (bottom-center): one slot per EQUIPPED ability. The
## chrome is Assets/UI/Sprites/toolbar/toolbar.png — a 576x64 strip of
## nine identical 64px cells shown at half scale; the TextureRect
## region is cropped to the equipped count so the bar hugs its skills
## (9 cells is the hard cap = the number-key range). Pressing/clicking
## a slot arms its targeting mode; the widget also renders the live
## usability state and the structured hover tooltip. Standalone widget
## owned by CombatUI, which keeps the input routing and combat-state
## ownership.

## Hotbar slot button: a plain Button plus the ability it fronts, so
## the custom tooltip override can build the structured hover panel.
class AbilitySlotButton extends Button:
	var ability_id: StringName = &""
	var toolbar: AbilityToolbar

	func _make_custom_tooltip(_for_text: String) -> Control:
		if toolbar != null:
			return toolbar.slot_tooltip_node(ability_id)
		return null

## Toolbar strip: 9 identical 64px cells, half-scale slots.
const TOOLBAR_TEX_PATH := "res://Assets/UI/Sprites/toolbar/toolbar.png"
## Skill icons: Assets/UI/Sprites/skills/<ability_id>.png — missing
## files fall back to PixelUi.placeholder_icon.
const SKILL_ICON_DIR := "res://Assets/UI/Sprites/skills/"
const TOOLBAR_CELL_PX := 64.0
const TOOLBAR_SLOT_PX := 32.0
const TOOLBAR_MAX_SLOTS := 9
const SLOT_SIZE := TOOLBAR_SLOT_PX
const SLOT_GAP := 0.0
const SLOT_ICON_SIZE := 24.0
## Keys stay 1-9, so 9 cells is the hard cap.
const FIRST_SLOT_KEY := KEY_1

## Owner CombatUI — supplies the manager, the armed/hovered ability
## state and the status/reason helpers.
var ui: CombatUI

var tex: TextureRect
var base_tex: Texture2D
var slot_box: HBoxContainer
var slot_ids: Array[StringName] = []
var slot_buttons: Array[Button] = []
var slot_icons: Array[TextureRect] = []

static var _skill_icon_cache: Dictionary = {}

## Builds the widget chrome. Called by CombatUI._build after the node
## is added to the tree; never relies on _ready so headless fixtures
## can construct it synchronously.
func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	tex = TextureRect.new()
	tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_SCALE
	tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base_tex = load(TOOLBAR_TEX_PATH) as Texture2D
	tex.texture = base_tex
	add_child(tex)

	slot_box = HBoxContainer.new()
	slot_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	slot_box.add_theme_constant_override("separation", int(SLOT_GAP))
	slot_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(slot_box)

## (Re)builds the slot row from the player's equipped abilities.
## Called once per encounter — equipment cannot change mid-fight.
func build_slots() -> void:
	for child in slot_box.get_children():
		child.queue_free()
	slot_ids.clear()
	slot_buttons.clear()
	slot_icons.clear()
	var count := 0
	if ui != null and ui.manager != null:
		for ability_id in ui.manager.player_ability_ids():
			if count >= TOOLBAR_MAX_SLOTS:
				break
			count += 1
			slot_ids.append(ability_id)
			slot_box.add_child(_make_slot(ability_id))
	# Crop the 9-cell strip to the equipped count and size the bar to
	# match — every cell is pixel-identical so any width tiles cleanly.
	var cells := mini(count, TOOLBAR_MAX_SLOTS)
	custom_minimum_size = Vector2(
		cells * TOOLBAR_SLOT_PX, TOOLBAR_SLOT_PX)
	if cells <= 0:
		if tex != null:
			tex.texture = null
	elif tex != null and base_tex != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = base_tex
		atlas.region = Rect2(0.0, 0.0,
			cells * TOOLBAR_CELL_PX, TOOLBAR_CELL_PX)
		tex.texture = atlas

func _make_slot(ability_id: StringName) -> Button:
	var button := AbilitySlotButton.new()
	button.ability_id = ability_id
	button.toolbar = self
	button.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	button.focus_mode = Control.FOCUS_NONE
	button.clip_contents = true
	# Square, flat, pixel-style slot chrome — swapped per state in
	# refresh_states.
	button.add_theme_stylebox_override(&"normal", _slot_style(false))
	button.add_theme_stylebox_override(&"hover", _slot_style(false, true))
	button.add_theme_stylebox_override(&"pressed", _slot_style(false))
	button.add_theme_stylebox_override(&"hover_pressed", _slot_style(false, true))
	button.add_theme_stylebox_override(&"disabled", _slot_style(true))
	button.add_theme_stylebox_override(&"focus", StyleBoxEmpty.new())
	PixelUi.nearest(button)

	var icon := TextureRect.new()
	icon.texture = _skill_icon_texture(ability_id)
	icon.custom_minimum_size = Vector2(SLOT_ICON_SIZE, SLOT_ICON_SIZE)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.set_anchors_preset(Control.PRESET_CENTER)
	icon.offset_left = -SLOT_ICON_SIZE * 0.5
	icon.offset_top = -SLOT_ICON_SIZE * 0.5
	icon.offset_right = SLOT_ICON_SIZE * 0.5
	icon.offset_bottom = SLOT_ICON_SIZE * 0.5
	PixelUi.nearest(icon)
	button.add_child(icon)
	slot_icons.append(icon)

	# Hotbar key number (1-9) pinned to the slot's top-left corner.
	var key_label := Label.new()
	key_label.text = str(slot_ids.find(ability_id) + 1)
	key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	key_label.offset_left = 1.0
	key_label.offset_top = 0.0
	key_label.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.9))
	key_label.add_theme_constant_override(&"outline_size", 3)
	PixelUi.style_label(key_label, Color.WHITE, 10, false)
	button.add_child(key_label)

	button.tooltip_text = _slot_tooltip_text(ability_id)
	var aid: StringName = ability_id
	button.pressed.connect(func() -> void: _on_slot_pressed(aid))
	# Hover previews the skill's range/valid cells (read by
	# CombatManager._update_move_hover); press still arms it.
	button.mouse_entered.connect(func() -> void:
		if ui != null:
			ui.hovered_ability = aid)
	button.mouse_exited.connect(func() -> void:
		if ui != null and ui.hovered_ability == aid:
			ui.hovered_ability = &"")
	slot_buttons.append(button)
	return button

## Skill icon for a toolbar slot: Assets/UI/Sprites/skills/<id>.png
## cropped to its opaque pixels (the source PNGs carry transparent
## padding that would otherwise shrink the art inside the slot),
## cached per ability. Missing art falls back to the placeholder.
func _skill_icon_texture(ability_id: StringName) -> Texture2D:
	if _skill_icon_cache.has(ability_id):
		return _skill_icon_cache[ability_id]
	var icon: Texture2D = null
	var path := SKILL_ICON_DIR + String(ability_id) + ".png"
	if ResourceLoader.exists(path):
		var src := load(path) as Texture2D
		# Keep the placeholder fallback for textures whose image cannot
		# be read (the pre-extraction code only accepted a re-cropped
		# ImageTexture, never the raw source).
		if src != null and src.get_image() != null:
			icon = TextureCropUtil.opaque_texture(src)
	if icon == null:
		icon = PixelUi.placeholder_icon(ability_id)
	_skill_icon_cache[ability_id] = icon
	return icon

## Slot chrome sits ON the toolbar strip, so fills stay transparent —
## hover lifts with a faint white wash, unusable dims the cell.
## selected = bright border (armed for targeting).
func _slot_style(dimmed: bool, hovered := false) -> StyleBoxFlat:
	var bg := Color(0.0, 0.0, 0.0, 0.0)
	if hovered and not dimmed:
		bg = Color(1.0, 1.0, 1.0, 0.10)
	elif dimmed:
		bg = Color(0.0, 0.0, 0.0, 0.72)
	var border := Color(1.0, 1.0, 1.0, 0.0)
	if dimmed:
		border = Color(0.0, 0.0, 0.0, 0.45)
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 1.0
	style.content_margin_right = 1.0
	style.content_margin_top = 1.0
	style.content_margin_bottom = 1.0
	return style

func _slot_style_selected() -> StyleBoxFlat:
	var style := _slot_style(false)
	style.border_color = Color(1.0, 1.0, 1.0, 1.0)
	style.set_border_width_all(2)
	return style

## Live per-frame slot state: selection highlight, uses badge, and
## disabled visuals. Selection survives across turns like a hotbar;
## hard states (not your turn, mid-walk, not enough time, no uses) dim.
func refresh_states(my_turn: bool, busy: bool, _pc: Combatant) -> void:
	var manager := ui.manager if ui != null else null
	var skillset := manager.player_skillset() if manager != null else null
	for i in slot_ids.size():
		var ability_id := slot_ids[i]
		var button := slot_buttons[i]
		var selected := ui != null and ui.armed_ability == ability_id
		var uses_left := -1
		if skillset != null and not skillset.is_unlimited(ability_id):
			uses_left = skillset.uses_remaining(ability_id)
		var no_time := my_turn and manager != null \
			and manager.turn_time_left \
				< manager.action_time_cost(&"ability", ability_id)
		var unusable := not my_turn or busy or no_time or uses_left == 0
		button.disabled = unusable
		# Selected state wins over the disabled dim — the highlight
		# shows WHAT is armed even when it can't fire right now.
		button.add_theme_stylebox_override(&"normal",
			_slot_style_selected() if selected else _slot_style(unusable))
		button.add_theme_stylebox_override(&"hover",
			_slot_style_selected() if selected else _slot_style(unusable, true))
		button.add_theme_stylebox_override(&"disabled",
			_slot_style_selected() if selected else _slot_style(true))
		# Dead slots (no uses left, not your turn, etc.) also darken
		# the icon itself — the stylebox wash alone reads too light.
		slot_icons[i].modulate = Color(0.45, 0.45, 0.5) if unusable \
			else Color.WHITE

## Compact structured tooltip: name, damage, range, description and
## a live usability line — all read from AbilityCatalog + skillset.
func _slot_tooltip_text(ability_id: StringName) -> String:
	# Godot shows make_custom_tooltip's return INSTEAD of tooltip_text;
	# this stays as a fallback for headless/no-tooltip contexts.
	var def := AbilityCatalog.ability(ability_id)
	var parts: Array[String] = [
		String(def.get("display_name", ability_id)),
		_slot_stats_text(def, ability_id),
		String(def.get("description", ""))]
	return "\n".join(parts)

## Custom tooltip control built per hover by AbilitySlotButton.
func slot_tooltip_node(ability_id: StringName) -> Control:
	var def := AbilityCatalog.ability(ability_id)
	var panel := PanelContainer.new()
	# 9-patch chrome; content padding pinned to the old 6px (the
	# fixed 180px desc wrap + 196px min width were tuned for it).
	panel.add_theme_stylebox_override(&"panel",
		PixelUi.panel_9patch_style(PixelUi.PANEL_9PATCH_MARGIN, 6.0))
	PixelUi.nearest(panel)
	# Fixed wrap width: the description autowraps inside ~180px of
	# text area so the box stays a compact rectangle at any viewport
	# height instead of stretching with the window.
	panel.custom_minimum_size = Vector2(196.0, 0.0)
	var margin := MarginContainer.new()
	for side in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 5)
	panel.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	margin.add_child(vbox)

	var name_label := Label.new()
	name_label.text = String(def.get("display_name", ability_id))
	PixelUi.style_label(name_label, PixelUi.TEXT_COLOR, 10, true)
	vbox.add_child(name_label)

	# One compact stats row keeps the tooltip short and rectangular
	# instead of a tall list of fields.
	_add_tooltip_line(vbox, _slot_stats_text(def, ability_id),
		Color(0.62, 0.68, 0.85))
	var desc := String(def.get("description", ""))
	if desc != "":
		var desc_label := Label.new()
		desc_label.text = desc
		desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		# Explicit wrap width ON the label — autowrap labels don't
		# reliably inherit the container's width, which left a tall
		# empty band inside the tooltip.
		desc_label.custom_minimum_size = Vector2(180.0, 0.0)
		PixelUi.style_label(desc_label, PixelUi.TEXT_DIM, 8)
		vbox.add_child(desc_label)
	_add_tooltip_line(vbox, _slot_usability_text(ability_id),
		Color(0.55, 0.9, 0.55) if _slot_usable_now(ability_id) else Color(1.0, 0.6, 0.5))
	return panel

## Compact one-line stat summary for the slot tooltip:
## "DMG 2 · RNG 1 · SELF 4 · ENDS TURN · 2s" — only non-zero parts.
func _slot_stats_text(def: Dictionary, ability_id: StringName) -> String:
	var manager := ui.manager if ui != null else null
	var parts: Array[String] = []
	var damage := int(def.get("damage", 0))
	if damage > 0:
		parts.append("DMG %d" % damage)
	var ability_range := int(def.get("range", 0))
	if ability_range > 0:
		parts.append("RNG %d" % ability_range)
	if bool(def.get("self_damage", false)):
		parts.append("SELF %d" % int(def["self_damage"]))
	if bool(def.get("ends_turn", false)):
		parts.append("ENDS TURN")
	var seconds := manager.action_time_cost(&"ability", ability_id) \
		if manager != null else float(def.get("time_cost", 0.0))
	parts.append("%ds" % int(seconds))
	return " · ".join(parts)

func _add_tooltip_line(vbox: VBoxContainer, text: String,
		color: Color = PixelUi.TEXT_COLOR) -> void:
	var label := Label.new()
	label.text = text
	# No autowrap: an unconstrained wrap label reports a tall min
	# height and inflates the whole tooltip.
	PixelUi.style_label(label, color, 8)
	vbox.add_child(label)

## Live usability for tooltip/status text — mirrors the slot's
## disabled conditions without touching combat state.
func _slot_usable_now(ability_id: StringName) -> bool:
	var manager := ui.manager if ui != null else null
	if manager == null or manager.session == null:
		return false
	var session := manager.session
	var current := session.current_combatant()
	if session.state != CombatSession.State.ACTIVE or current == null \
			or current.id != CombatManager.PLAYER_ID:
		return false
	var pc := manager.player_combatant()
	if pc == null or manager.player_visual_busy():
		return false
	if manager.turn_time_left \
			< manager.action_time_cost(&"ability", ability_id):
		return false
	var skillset := manager.player_skillset()
	if skillset != null and not skillset.is_unlimited(ability_id) \
			and skillset.uses_remaining(ability_id) <= 0:
		return false
	return true

func slot_unusable_reason(ability_id: StringName) -> StringName:
	var manager := ui.manager if ui != null else null
	if manager == null or manager.session == null:
		return &"not_active"
	var session := manager.session
	var current := session.current_combatant()
	if session.state != CombatSession.State.ACTIVE:
		return &"not_active"
	if current == null or current.id != CombatManager.PLAYER_ID:
		return &"out_of_turn"
	var pc := manager.player_combatant()
	if pc == null:
		return &"actor_defeated"
	if manager.turn_time_left \
			< manager.action_time_cost(&"ability", ability_id):
		return &"no_time"
	if manager.player_visual_busy():
		return &"moving"
	var skillset := manager.player_skillset()
	if skillset != null and not skillset.is_unlimited(ability_id) \
			and skillset.uses_remaining(ability_id) <= 0:
		return &"no_uses"
	return &""

func _slot_usability_text(ability_id: StringName) -> String:
	var reason := slot_unusable_reason(ability_id)
	if reason == &"":
		return "Ready"
	return ui.format_reason(reason)

func _on_slot_pressed(ability_id: StringName) -> void:
	activate_slot(ability_id)

## Shared slot activation for clicks and number keys: hard-unusable
## states surface a reason; pressing the ALREADY-armed slot again
## confirms the cast (self -> player, enemy -> target nearest the
## cursor); anything else arms its targeting mode.
func activate_slot(ability_id: StringName) -> void:
	var manager := ui.manager if ui != null else null
	if manager == null:
		return
	var reason := slot_unusable_reason(ability_id)
	if reason != &"":
		ui.set_status(ui.format_reason(reason))
		return
	if ui.armed_ability == ability_id and ui.target_mode != CombatUI.TargetMode.IDLE:
		manager.confirm_armed_ability()
		return
	var def := AbilityCatalog.ability(ability_id)
	if StringName(def.get("kind", &"")) == &"passive":
		return
	manager.select_ability_mode(ability_id)

func slot_index_for_key(keycode: Key) -> int:
	if keycode < FIRST_SLOT_KEY or keycode > KEY_9:
		return -1
	return int(keycode) - int(FIRST_SLOT_KEY)
