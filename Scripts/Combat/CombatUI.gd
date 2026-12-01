class_name CombatUI
extends CanvasLayer

## Combat interface: a battle toolbar centered at the bottom of the
## screen holding the player's equipped skills (one labeled slot per
## ability — this is where new skills land), plus a compact
## information panel anchored top-left (round/turn, HP, status,
## effects — Space ends the turn, no button). Movement is
## hover-driven: hovering the avatar reveals reachable cells and
## clicking one walks there — no Move button.
## All actions route through CombatManager, which routes them through
## CombatActionResolver — the UI never mutates combat state.
##
## Toolbar: one slot per EQUIPPED ability (order = the skillset's
## available list). Number keys 1-9 and left-click select a slot;
## EVERY ability arms a targeting mode — ATTACK for enemy targets
## (valid cells get the enemy tile), ALLY for self/no-range abilities
## like Drowsiness (the player's cell gets the ally tile). Pressing
## the armed slot again or clicking a marked target resolves the
## cast. The selected slot keeps its highlight until another
## selection, a successful resolution, or Escape cancels.

enum TargetMode { IDLE, ATTACK, ALLY }

## Hotbar slot button: a plain Button plus the ability it fronts, so
## the custom tooltip override can build the structured hover panel.
class AbilitySlotButton extends Button:
	var ability_id: StringName = &""
	var ui: CombatUI

	func _make_custom_tooltip(_for_text: String) -> Control:
		if ui != null:
			return ui._slot_tooltip_node(ability_id)
		return null

const RESULT_SECONDS := 1.4
## Battle toolbar: Assets/UI/Sprites/toolbar/toolbar.png is a
## 576x64 strip of NINE identical 64px slot cells. Each cell renders
## at TOOLBAR_SLOT_PX (half scale, NEAREST) and the TextureRect's
## region_rect crops the strip to the equipped count, so the bar
## hugs its skills. Keys stay 1-9, so 9 cells is the hard cap.
const TOOLBAR_TEX_PATH := "res://Assets/UI/Sprites/toolbar/toolbar.png"
## Skill icons: Assets/UI/Sprites/skills/<ability_id>.png — missing
## files fall back to PixelUi.placeholder_icon.
const SKILL_ICON_DIR := "res://Assets/UI/Sprites/skills/"
const TOOLBAR_CELL_PX := 64.0
const TOOLBAR_SLOT_PX := 32.0
const TOOLBAR_MAX_SLOTS := 9
const SLOT_SIZE := TOOLBAR_SLOT_PX
const SLOT_GAP := 0.0
const SLOT_FONT_SIZE := 7
const SLOT_ICON_SIZE := 24.0
## Number keys map to hotbar slots: KEY_1 -> slot 0, etc.
const FIRST_SLOT_KEY := KEY_1
## "E — Enfrentar" keycap prompt: animated sprite floating above the
## enemy while in interact range (replaces the old text label).
const KEYPAD_DIR := "res://Assets/UI/Sprites/e keycap/animations/Idle"
const KEYPAD_FPS := 8.0
## Gap between the keycap's bottom edge and the enemy's cell center —
## the sprite's head sits roughly 40-50px above its origin.
const KEYPAD_GAP := 46.0
## Health orb (bottom-left): tile000 = full HP … tile014 = near-dead.
## The pack ships no tile013, so ORB_FRAMES lists the 14 real files;
## the index is picked proportionally to hp/max_hp.
const ORB_DIR := "res://Assets/UI/Sprites/health orb/"
const ORB_FRAMES := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14]
const ORB_SIZE := 88.0
const ORB_MARGIN := 0.0
## Turn timer hourglass (bottom-right): tile000 = full clock …
## tile015 = empty. Frame + number track the player's remaining
## turn seconds (CombatManager.TURN_TIME_SECONDS per turn).
const HG_DIR := "res://Assets/UI/Sprites/hourglass/"
const HG_FRAMES := [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
const HG_SIZE := 88.0
## Hourglass reset clip (animations/Resetting): played once each time
## the player's turn ends, then the LAST frame holds until the next
## player turn. Frames are NOT cropped — their opaque bounds differ
## per frame and cropping would jitter the sprite.
const HG_RESET_DIR := "res://Assets/UI/Sprites/hourglass/animations/Resetting/"
const HG_RESET_FPS := 24.0
## Edgy number sprites (48x48) for the corner-widget readouts: HP
## percent over the orb, seconds-left over the hourglass.
const EDGY_DIR := "res://Assets/UI/Sprites/edgy numbers/"
const EDGY_DIGIT_SIZE := 26.0
const EDGY_ROW_GAP := 6.0
const ORB_DIGIT_TINT := Color(0.80, 0.28, 0.22)
const HG_DIGIT_TINT := Color(0.85, 0.66, 0.40)
## "Leave Combat" break clips: a skeleton hand smashes each widget.
## Played once at the orb/hourglass screen positions on encounter
## end — 9 frames named NNN-frame-NNN.png, 64x64 source art.
const ORB_BREAK_DIR := "res://Assets/UI/Sprites/health orb/animations/Leave Combat/"
const HG_BREAK_DIR := "res://Assets/UI/Sprites/hourglass/animations/Leave Combat/"
const BREAK_FPS := 12.0
const BREAK_ART_SIZE := 64.0

var manager: CombatManager
var target_mode := TargetMode.IDLE
## Ability armed for ATTACK-mode click targeting; &"" = none.
var armed_ability: StringName = &""
## Ability under the cursor (hotbar hover) — CombatManager previews
## its range/valid cells without arming it; &"" = nothing hovered.
var hovered_ability: StringName = &""

var _panel: PanelContainer
var _title: Label
var _hp: Label
var _status: Label
var _result: Label

var _effects: Label
var _prompt: AnimatedSprite2D
var _result_left := 0.0
## Battle toolbar slots, parallel to _slot_ids. Built once per
## encounter in begin() — the equipped set cannot change mid-fight.
var _toolbar: Control
var _toolbar_tex: TextureRect
var _toolbar_base_tex: Texture2D
var _slot_box: HBoxContainer
var _slot_ids: Array[StringName] = []
var _slot_buttons: Array[Button] = []
var _slot_icons: Array[TextureRect] = []
var _slot_numbers: Array[Label] = []
var _slot_uses: Array[Label] = []
var _slot_costs: Array[Label] = []
## Health orb widgets (bottom-left, standalone).
var _orb: Control
var _orb_tex: TextureRect
var _orb_hp: Label
var _orb_digits: HBoxContainer
var _orb_textures: Array[Texture2D] = []
var _orb_show_percent := false
var _orb_hp_val := 0
var _orb_hp_max := 1
## Turn-timer hourglass widgets (bottom-right, standalone).
var _hg: Control
var _hg_tex: TextureRect
## Crossfade partner for _hg_tex: the countdown blends between the
## two nearest frames each frame instead of snapping.
var _hg_tex_b: TextureRect
var _hg_time: Label
var _hg_digits: HBoxContainer
var _hg_textures: Array[Texture2D] = []
var _hg_frame := -1
var _hg_pair := Vector2i(-1, -1)
var _hg_seconds := -1
## Reset-clip playback state: _hg_reset_seen tracks the manager's
## turn_reset_count so each player-turn end triggers exactly one
## play-through; _hg_reset_frame >= 0 means the clip owns the
## texture (last frame holds through enemy turns).
var _hg_reset_textures: Array[Texture2D] = []
var _hg_reset_seen := -1
var _hg_reset_frame := -1
var _hg_reset_t := 0.0
var _hg_was_active := false

func _ready() -> void:
	layer = 5
	_build()

func bind(combat_manager: CombatManager) -> void:
	manager = combat_manager

func _build() -> void:
	_prompt = AnimatedSprite2D.new()
	_prompt.name = "InteractPrompt"
	_prompt.sprite_frames = _load_keypad_frames()
	_prompt.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_prompt.visible = false
	if _prompt.sprite_frames != null:
		_prompt.play(&"idle")
	add_child(_prompt)

	# ------------------------------------------------------------------
	# Combat information panel — top-center, compact.
	# ------------------------------------------------------------------
	# Compact top-left readout — deliberately off-center so it
	# doesn't sit on the battlefield's middle.
	_panel = PanelContainer.new()
	_panel.anchor_left = 0.0
	_panel.anchor_right = 0.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 0.0
	_panel.offset_left = 8.0
	_panel.offset_right = 148.0
	_panel.offset_top = 8.0
	_panel.offset_bottom = 84.0
	_panel.grow_horizontal = Control.GROW_DIRECTION_END
	_panel.grow_vertical = Control.GROW_DIRECTION_END
	# 9-patch chrome; content padding pinned to the old StyleBoxFlat
	# 6px — the helper's margin+4 default is too deep for this box.
	_panel.add_theme_stylebox_override(&"panel",
		PixelUi.panel_9patch_style(PixelUi.PANEL_9PATCH_MARGIN, 6.0))
	PixelUi.nearest(_panel)
	_panel.visible = false
	add_child(_panel)

	var margin := MarginContainer.new()
	for side in [&"margin_left", &"margin_right", &"margin_top", &"margin_bottom"]:
		margin.add_theme_constant_override(side, 5)
	_panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	margin.add_child(box)

	_title = Label.new()
	PixelUi.style_label(_title, PixelUi.TEXT_COLOR, 10, true)
	box.add_child(_title)

	_hp = Label.new()
	PixelUi.style_label(_hp, PixelUi.TEXT_COLOR, 10, true)
	box.add_child(_hp)

	_effects = Label.new()
	PixelUi.style_label(_effects, PixelUi.TEXT_DIM, 8, true)
	box.add_child(_effects)

	_status = Label.new()
	PixelUi.style_label(_status, PixelUi.TEXT_DIM, 8, true)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)

	# ------------------------------------------------------------------
	# Battle toolbar — bottom-center. A full-width bottom strip holds a
	# CenterContainer so the bar hugs its slots and stays centered at
	# any slot count or viewport width. The chrome is the toolbar.png
	# strip (9 identical 64px cells, shown at half scale); the region
	# is cropped to the equipped count in _build_slots.
	# ------------------------------------------------------------------
	var toolbar_strip := CenterContainer.new()
	toolbar_strip.anchor_left = 0.0
	toolbar_strip.anchor_right = 1.0
	toolbar_strip.anchor_top = 1.0
	toolbar_strip.anchor_bottom = 1.0
	toolbar_strip.offset_left = 0.0
	toolbar_strip.offset_right = 0.0
	toolbar_strip.offset_top = -44.0
	toolbar_strip.offset_bottom = -8.0
	toolbar_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(toolbar_strip)

	_toolbar = Control.new()
	_toolbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toolbar.visible = false
	toolbar_strip.add_child(_toolbar)

	_toolbar_tex = TextureRect.new()
	_toolbar_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	_toolbar_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_toolbar_tex.stretch_mode = TextureRect.STRETCH_SCALE
	_toolbar_tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_toolbar_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toolbar_base_tex = load(TOOLBAR_TEX_PATH) as Texture2D
	_toolbar_tex.texture = _toolbar_base_tex
	_toolbar.add_child(_toolbar_tex)

	_slot_box = HBoxContainer.new()
	_slot_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_slot_box.add_theme_constant_override("separation", int(SLOT_GAP))
	_slot_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toolbar.add_child(_slot_box)

	# ------------------------------------------------------------------
	# Health orb — bottom-left, standalone. The texture frame tracks
	# player HP proportionally; a centered label carries the numbers.
	# ------------------------------------------------------------------
	_orb = Control.new()
	_orb.anchor_top = 1.0
	_orb.anchor_bottom = 1.0
	_orb.offset_left = ORB_MARGIN
	_orb.offset_top = -ORB_SIZE - ORB_MARGIN
	_orb.offset_right = ORB_MARGIN + ORB_SIZE
	_orb.offset_bottom = -ORB_MARGIN
	_orb.mouse_filter = Control.MOUSE_FILTER_STOP
	_orb.visible = false
	_orb.gui_input.connect(_on_orb_gui_input)
	add_child(_orb)

	_orb_tex = TextureRect.new()
	_orb_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	_orb_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_orb_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_orb_tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_orb_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_orb.add_child(_orb_tex)

	_orb_hp = Label.new()
	_orb_hp.set_anchors_preset(Control.PRESET_FULL_RECT)
	_orb_hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_orb_hp.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_orb_hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_orb_hp.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.9))
	_orb_hp.add_theme_constant_override(&"outline_size", 4)
	PixelUi.style_label(_orb_hp, PixelUi.TEXT_COLOR, 10, true)
	_orb_hp.visible = false
	_orb.add_child(_orb_hp)
	_orb_digits = _make_digit_row()
	_orb.add_child(_orb_digits)

	# ------------------------------------------------------------------
	# Turn timer hourglass — bottom-right, standalone. Same treatment
	# as the health orb: cropped frames + centered numeric readout.
	# ------------------------------------------------------------------
	_hg = Control.new()
	_hg.anchor_left = 1.0
	_hg.anchor_right = 1.0
	_hg.anchor_top = 1.0
	_hg.anchor_bottom = 1.0
	_hg.offset_left = -HG_SIZE
	_hg.offset_right = 0.0
	_hg.offset_top = -HG_SIZE
	_hg.offset_bottom = 0.0
	_hg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hg.visible = false
	add_child(_hg)

	_hg_tex = TextureRect.new()
	_hg_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hg_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hg_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_hg_tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_hg_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hg.add_child(_hg_tex)

	_hg_tex_b = TextureRect.new()
	_hg_tex_b.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hg_tex_b.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hg_tex_b.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_hg_tex_b.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_hg_tex_b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hg_tex_b.visible = false
	_hg.add_child(_hg_tex_b)

	_hg_time = Label.new()
	_hg_time.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hg_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hg_time.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hg_time.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hg_time.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.9))
	_hg_time.add_theme_constant_override(&"outline_size", 4)
	PixelUi.style_label(_hg_time, PixelUi.TEXT_COLOR, 10, true)
	_hg_time.visible = false
	_hg.add_child(_hg_time)
	_hg_digits = _make_digit_row()
	_hg.add_child(_hg_digits)

	_result = Label.new()
	_result.anchor_left = 0.5
	_result.anchor_right = 0.5
	_result.anchor_top = 1.0
	_result.anchor_bottom = 1.0
	_result.offset_left = -160.0
	_result.offset_right = 160.0
	_result.offset_top = -150.0
	_result.offset_bottom = -80.0
	_result.grow_horizontal = Control.GROW_DIRECTION_BOTH
	PixelUi.style_title(_result, Color(1.0, 0.80, 0.25), 24)
	# Dark outline so the banner reads over any floor at any zoom.
	_result.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.9))
	_result.add_theme_constant_override(&"outline_size", 3)
	_result.visible = false
	add_child(_result)

# ------------------------------------------------------------------
# Session-facing API (called by CombatManager)
# ------------------------------------------------------------------

func begin() -> void:
	target_mode = TargetMode.IDLE
	armed_ability = &""
	hovered_ability = &""
	_status.text = ""
	_result.visible = false
	_result_left = 0.0
	_build_slots()
	_panel.visible = true
	_toolbar.visible = true
	_orb.visible = true
	refresh()
	# Entering a fight: replay the Leave Combat break clips in
	# reverse so the orb/hourglass look like they reassemble.
	_play_break_clip(ORB_BREAK_DIR, _orb.get_global_rect().get_center(),
		ORB_SIZE, true)
	_play_break_clip(HG_BREAK_DIR, _hg.get_global_rect().get_center(),
		HG_SIZE, true)

func hide_ui() -> void:
	_panel.visible = false
	_toolbar.visible = false
	_orb.visible = false
	_prompt.visible = false
	_result.visible = false
	_result_left = 0.0
	target_mode = TargetMode.IDLE
	armed_ability = &""
	hovered_ability = &""

func is_combat_visible() -> bool:
	return _panel != null and _panel.visible

func refresh() -> void:
	if manager == null or manager.session == null:
		return
	var session := manager.session
	var current := session.current_combatant()
	_title.text = "Round %d — %s" % [
		session.round_number, current.display_name if current != null else "?"]
	var pc := manager.player_combatant()
	var foes := manager.enemy_combatants()
	if pc != null:
		if foes.size() == 1:
			_hp.text = "You %d/%d    %s %d/%d" % [
				pc.hp, pc.max_hp, foes[0].display_name,
				foes[0].hp, foes[0].max_hp]
		elif foes.size() > 1:
			var chunks: Array[String] = []
			for foe in foes:
				chunks.append("%d/%d" % [foe.hp, foe.max_hp])
			_hp.text = "You %d/%d    Foes %s" % [
				pc.hp, pc.max_hp, " ".join(chunks)]
		else:
			_hp.text = "You %d/%d" % [pc.hp, pc.max_hp]
		_set_orb(pc.hp, pc.max_hp)
	var busy: bool = manager.player_visual_busy()
	var my_turn := session.state == CombatSession.State.ACTIVE \
		and current != null and current.id == CombatManager.PLAYER_ID
	_refresh_slot_states(my_turn, busy, pc)
	_refresh_effects()
	manager.refresh_highlights()

## Points the health orb at the frame matching hp/max_hp (full =
## tile000, empty = tile014) and stamps the numeric readout in the
## center. Textures load lazily on first combat refresh.
func _set_orb(hp: int, max_hp: int) -> void:
	if _orb_tex == null:
		return
	if _orb_textures.is_empty():
		for i in ORB_FRAMES:
			var tex := _load_cropped_frame(ORB_DIR, i)
			if tex != null:
				_orb_textures.append(tex)
	if _orb_textures.is_empty():
		return
	# The art's opaque region is taller than wide — size the control
	# to the texture aspect so KEEP_ASPECT_CENTERED fills it flush
	# instead of letterboxing inside a square box.
	var ts := _orb_textures[0].get_size()
	if ts.y > 0:
		_orb.offset_right = ORB_MARGIN + snappedf(
			ORB_SIZE * ts.x / ts.y, 0.5)
	var ratio := clampf(float(hp) / float(maxi(max_hp, 1)), 0.0, 1.0)
	var idx := clampi(roundi((1.0 - ratio) * (_orb_textures.size() - 1)),
		0, _orb_textures.size() - 1)
	_orb_tex.texture = _orb_textures[idx]
	_orb_hp.text = "%d/%d" % [hp, maxi(max_hp, 1)]
	_orb_hp_val = hp
	_orb_hp_max = maxi(max_hp, 1)
	if _orb_show_percent:
		var pct := int(round(ratio * 100.0))
		_set_digit_row(_orb_digits, str(pct), "sign_per_cent",
			ORB_DIGIT_TINT)
	else:
		_set_digit_row(_orb_digits, str(hp), "", ORB_DIGIT_TINT)

## Clicking the orb flips its digit readout between raw HP and
## HP percent — same sprites, percent adds the % sign.
func _on_orb_gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed \
			or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	_orb_show_percent = not _orb_show_percent
	_set_orb(_orb_hp_val, _orb_hp_max)

## Corner-widget digit row: a centered HBox of edgy-number sprites
## parked just above the widget's top edge. Child of the widget so
## it inherits visibility; rebuilt only when the text/sign changes.
func _make_digit_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override(&"separation", 0)
	row.anchor_left = 0.0
	row.anchor_right = 1.0
	row.anchor_top = 0.0
	row.anchor_bottom = 0.0
	row.offset_top = -EDGY_DIGIT_SIZE - EDGY_ROW_GAP
	row.offset_bottom = -EDGY_ROW_GAP
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.visible = false
	return row

static var _edgy_tex_cache: Dictionary = {}

static func _edgy_texture(sprite: String) -> Texture2D:
	if _edgy_tex_cache.has(sprite):
		return _edgy_tex_cache[sprite]
	var tex: Texture2D = null
	var path := EDGY_DIR + sprite + ".png"
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	_edgy_tex_cache[sprite] = tex
	return tex

func _edgy_tex_rect(sprite: String) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = _edgy_texture(sprite)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect

## One glyph = dark shadow copy +2px down-right behind the tinted
## sprite, so the digits stay readable over busy floors.
func _edgy_rect(sprite: String, tint: Color) -> Control:
	var holder := Control.new()
	var side := EDGY_DIGIT_SIZE - 1.0
	holder.custom_minimum_size = Vector2(side, side)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shadow := _edgy_tex_rect(sprite)
	shadow.modulate = Color(0.0, 0.0, 0.0, 0.65)
	shadow.position = Vector2(2.0, 2.0)
	shadow.size = Vector2(EDGY_DIGIT_SIZE, EDGY_DIGIT_SIZE)
	holder.add_child(shadow)
	var main := _edgy_tex_rect(sprite)
	main.modulate = tint
	main.size = Vector2(EDGY_DIGIT_SIZE, EDGY_DIGIT_SIZE)
	holder.add_child(main)
	return holder

func _set_digit_row(row: HBoxContainer, text: String,
		sign_sprite: String, tint: Color) -> void:
	if row == null:
		return
	var sig := text + "|" + sign_sprite + "|" + str(tint)
	if row.get_meta(&"sig", "") == sig:
		return
	row.set_meta(&"sig", sig)
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()
	if text == "" and sign_sprite == "":
		row.visible = false
		return
	row.visible = true
	for i in text.length():
		var glyph := _edgy_rect("number_" + text[i], tint)
		row.add_child(glyph)
	if sign_sprite != "":
		row.add_child(_edgy_rect(sign_sprite, tint))

static var _skill_icon_cache: Dictionary = {}

## Skill icon for a toolbar slot: Assets/UI/Sprites/skills/<id>.png
## cropped to its opaque pixels (the source PNGs carry transparent
## padding that would otherwise shrink the art inside the slot),
## cached per ability. Missing art falls back to the placeholder.
func _skill_icon_texture(ability_id: StringName) -> Texture2D:
	if _skill_icon_cache.has(ability_id):
		return _skill_icon_cache[ability_id]
	var tex: Texture2D = null
	var path := SKILL_ICON_DIR + String(ability_id) + ".png"
	if ResourceLoader.exists(path):
		var src := load(path) as Texture2D
		if src != null:
			var img := src.get_image()
			if img != null:
				var used := img.get_used_rect()
				if used.size.x > 0 and used.size.y > 0 \
						and used.size != img.get_size():
					img = img.get_region(used)
				tex = ImageTexture.create_from_image(img)
	if tex == null:
		tex = PixelUi.placeholder_icon(ability_id)
	_skill_icon_cache[ability_id] = tex
	return tex

## Loads one UI frame cropped to its opaque pixels — the source
## tiles carry a few px of transparent padding that would otherwise
## show as a gap between the art and the screen edge. Goes through
## load()/get_image() (not Image.load_from_file) so it survives export.
func _load_cropped_frame(dir: String, index: int) -> Texture2D:
	var src := load(dir + "tile%03d.png" % index) as Texture2D
	if src == null:
		return null
	var img := src.get_image()
	if img == null:
		return src
	var used := img.get_used_rect()
	if used.size.x > 0 and used.size.y > 0 \
			and used.size != img.get_size():
		img = img.get_region(used)
	return ImageTexture.create_from_image(img)

func set_status(text: String) -> void:
	_status.text = text

func set_target_mode(mode: TargetMode) -> void:
	target_mode = mode
	# Only leaving targeting entirely releases the armed ability;
	# switching ATTACK <-> ALLY keeps it.
	if mode == TargetMode.IDLE:
		armed_ability = &""
	refresh()

func _ability_label(ability_id: StringName) -> String:
	return String(AbilityCatalog.ability(ability_id).get("display_name", ability_id))

# ------------------------------------------------------------------
# Hotbar slots
# ------------------------------------------------------------------

## (Re)builds the slot row from the player's equipped abilities.
## Called once per encounter — equipment cannot change mid-fight.
func _build_slots() -> void:
	for child in _slot_box.get_children():
		child.queue_free()
	_slot_ids.clear()
	_slot_buttons.clear()
	_slot_icons.clear()
	_slot_numbers.clear()
	_slot_uses.clear()
	_slot_costs.clear()
	var count := 0
	if manager != null:
		for ability_id in manager.player_ability_ids():
			if count >= TOOLBAR_MAX_SLOTS:
				break
			count += 1
			_slot_ids.append(ability_id)
			_slot_box.add_child(_make_slot(ability_id, count))
	# Crop the 9-cell strip to the equipped count and size the bar to
	# match — every cell is pixel-identical so any width tiles cleanly.
	var cells := mini(count, TOOLBAR_MAX_SLOTS)
	_toolbar.custom_minimum_size = Vector2(
		cells * TOOLBAR_SLOT_PX, TOOLBAR_SLOT_PX)
	if cells <= 0:
		if _toolbar_tex != null:
			_toolbar_tex.texture = null
	elif _toolbar_tex != null and _toolbar_base_tex != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = _toolbar_base_tex
		atlas.region = Rect2(0.0, 0.0,
			cells * TOOLBAR_CELL_PX, TOOLBAR_CELL_PX)
		_toolbar_tex.texture = atlas

func _make_slot(ability_id: StringName, index: int) -> Button:
	var button := AbilitySlotButton.new()
	button.ability_id = ability_id
	button.ui = self
	button.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	button.focus_mode = Control.FOCUS_NONE
	button.clip_contents = true
	# Square, flat, pixel-style slot chrome — swapped per state in
	# _refresh_slot_states.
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
	_slot_icons.append(icon)

	var number := Label.new()
	number.text = str(index)
	PixelUi.style_label(number, PixelUi.TEXT_DIM, SLOT_FONT_SIZE)
	number.mouse_filter = Control.MOUSE_FILTER_IGNORE
	number.set_anchors_preset(Control.PRESET_TOP_LEFT)
	number.offset_left = 1.0
	number.offset_top = 1.0
	number.offset_right = 10.0
	number.offset_bottom = 10.0
	button.add_child(number)
	_slot_numbers.append(number)

	var uses := Label.new()
	uses.text = ""
	PixelUi.style_label(uses, Color(1.0, 0.85, 0.4), SLOT_FONT_SIZE)
	uses.mouse_filter = Control.MOUSE_FILTER_IGNORE
	uses.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	uses.offset_left = -11.0
	uses.offset_top = -10.0
	uses.offset_right = -1.0
	uses.offset_bottom = -1.0
	uses.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	button.add_child(uses)
	_slot_uses.append(uses)

	# Turn-clock price, top-right corner ("2s"). Static per ability —
	# affordability is what _refresh_slot_states dims for.
	var cost := Label.new()
	var seconds := manager.action_time_cost(&"ability", ability_id) \
		if manager != null else 0.0
	cost.text = "%ds" % int(seconds) if seconds > 0.0 else "0s"
	PixelUi.style_label(cost, Color(0.55, 0.75, 1.0), SLOT_FONT_SIZE)
	cost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cost.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	cost.offset_left = -14.0
	cost.offset_top = 1.0
	cost.offset_right = -1.0
	cost.offset_bottom = 10.0
	cost.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	button.add_child(cost)
	_slot_costs.append(cost)

	button.tooltip_text = _slot_tooltip_text(ability_id)
	var aid: StringName = ability_id
	button.pressed.connect(func() -> void: _on_slot_pressed(aid))
	# Hover previews the skill's range/valid cells (read by
	# CombatManager._update_move_hover); press still arms it.
	button.mouse_entered.connect(func() -> void: hovered_ability = aid)
	button.mouse_exited.connect(func() -> void:
		if hovered_ability == aid:
			hovered_ability = &"")
	_slot_buttons.append(button)
	return button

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
func _refresh_slot_states(my_turn: bool, busy: bool, _pc: Combatant) -> void:
	var skillset := manager.player_skillset() if manager != null else null
	for i in _slot_ids.size():
		var ability_id := _slot_ids[i]
		var button := _slot_buttons[i]
		var selected := armed_ability == ability_id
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
		_slot_uses[i].text = str(uses_left) if uses_left >= 0 else ""
		_slot_uses[i].visible = uses_left >= 0
		# Dead slots (no uses left, not your turn, etc.) also darken
		# the icon itself — the stylebox wash alone reads too light.
		_slot_icons[i].modulate = Color(0.45, 0.45, 0.5) if unusable \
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
func _slot_tooltip_node(ability_id: StringName) -> Control:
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

func _slot_unusable_reason(ability_id: StringName) -> StringName:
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
	var reason := _slot_unusable_reason(ability_id)
	if reason == &"":
		return "Ready"
	return format_reason(reason)

func _on_slot_pressed(ability_id: StringName) -> void:
	_activate_slot(ability_id)

## Shared slot activation for clicks and number keys: hard-unusable
## states surface a reason; pressing the ALREADY-armed slot again
## confirms the cast (self -> player, enemy -> target nearest the
## cursor); anything else arms its targeting mode.
func _activate_slot(ability_id: StringName) -> void:
	if manager == null:
		return
	var reason := _slot_unusable_reason(ability_id)
	if reason != &"":
		set_status(format_reason(reason))
		return
	if armed_ability == ability_id and target_mode != TargetMode.IDLE:
		manager.confirm_armed_ability()
		return
	var def := AbilityCatalog.ability(ability_id)
	if StringName(def.get("kind", &"")) == &"passive":
		return
	manager.select_ability_mode(ability_id)

## Drowsiness bonus + Hope counter — the encounter's visible temp
## effects. Empty when the player has no skillset.
func _refresh_effects() -> void:
	var skillset := manager.player_skillset() if manager != null else null
	if skillset == null:
		_effects.text = ""
		return
	var parts: Array[String] = []
	if skillset.drowsiness_bonus > 0:
		parts.append("Drowsiness: next attack +%d" % skillset.drowsiness_bonus)
	if skillset.hope_unlocked():
		var done := skillset.turns_completed % CombatSkillset.HOPE_EVERY_TURNS
		parts.append("Hope: %d/%d" % [done, CombatSkillset.HOPE_EVERY_TURNS])
	_effects.text = "   ".join(parts)

func format_reason(reason: StringName) -> String:
	match reason:
		&"unreachable":
			return "Can't reach that cell."
		&"move_used":
			return "Already moved this turn."
		&"no_time":
			return "Not enough time."
		&"move_allowance":
			return "Not enough movement left."
		&"act_used":
			return "Already acted this turn."
		&"out_of_range":
			return "Target out of range."
		&"no_los":
			return "No line of sight."
		&"same_team":
			return "Can't attack your ally."
		&"target_defeated":
			return "Target is defeated."
		&"out_of_turn":
			return "Not your turn."
		&"not_active":
			return "Combat is not active."
		&"occupied":
			return "Cell is occupied."
		&"moving":
			return "Moving..."
		&"ability_unavailable":
			return "Ability not available."
		&"unknown_ability":
			return "Unknown ability."
		&"no_uses":
			return "No uses left."
		&"effect_pending":
			return "Effect already active."
		&"invalid_target":
			return "No valid target."
		_:
			return String(reason)

## Brief end-of-encounter banner; the combat state is already torn
## down, this is purely cosmetic and self-hides.
func show_result(text: String) -> void:
	# Capture widget centers before hiding — the Leave Combat break
	# clips replay at exactly those screen spots.
	var orb_center := _orb.get_global_rect().get_center()
	var hg_center := _hg.get_global_rect().get_center()
	_panel.visible = false
	_toolbar.visible = false
	_orb.visible = false
	_play_break_clip(ORB_BREAK_DIR, orb_center, ORB_SIZE)
	_play_break_clip(HG_BREAK_DIR, hg_center, HG_SIZE)
	_result.text = text
	if text == "Victory!" and manager != null \
			and manager.player != null \
			and is_instance_valid(manager.player):
		# Victory floats above the player's head — world pos through
		# the canvas transform lands it at the same screen spot the
		# TurnCountdown digits use, at any zoom.
		var head := get_viewport().get_canvas_transform() \
			* (manager.player.position \
				+ Vector2(0.0, -TurnCountdown.HEAD_LIFT))
		_result.anchor_left = 0.0
		_result.anchor_right = 0.0
		_result.anchor_top = 0.0
		_result.anchor_bottom = 0.0
		_result.offset_left = head.x - 160.0
		_result.offset_right = head.x + 160.0
		_result.offset_top = head.y - 32.0
		_result.offset_bottom = head.y + 14.0
		_result.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_result.grow_vertical = Control.GROW_DIRECTION_BOTH
	else:
		# Defeat (or no player to anchor to): default bottom-center.
		_result.anchor_left = 0.5
		_result.anchor_right = 0.5
		_result.anchor_top = 1.0
		_result.anchor_bottom = 1.0
		_result.offset_left = -160.0
		_result.offset_right = 160.0
		_result.offset_top = -150.0
		_result.offset_bottom = -80.0
		_result.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_result.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_result.visible = true
	_result_left = RESULT_SECONDS

## Plays a widget break clip once, centered on `center` and scaled
## so the 64px art matches the widget's on-screen height. reverse
## flips the frame order — used at encounter START to replay the
## smash backwards as a reassemble. Self-frees when done; missing
## art is a silent no-op (headless-safe exists() guard).
func _play_break_clip(dir: String, center: Vector2,
		display_size: float, reverse := false) -> void:
	var frames := SpriteFrames.new()
	frames.add_animation(&"leave")
	var paths: Array[String] = []
	var i := 1
	while ResourceLoader.exists("%s%03d-frame-%03d.png" % [dir, i, i]):
		paths.append("%s%03d-frame-%03d.png" % [dir, i, i])
		i += 1
	if paths.is_empty():
		return
	if reverse:
		paths.reverse()
	for path in paths:
		frames.add_frame(&"leave", load(path))
	frames.set_animation_speed(&"leave", BREAK_FPS)
	frames.set_animation_loop(&"leave", false)
	var sprite := AnimatedSprite2D.new()
	sprite.name = "LeaveCombat"
	sprite.sprite_frames = frames
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	sprite.centered = true
	sprite.position = center
	if BREAK_ART_SIZE > 0.0:
		sprite.scale = Vector2.ONE * (display_size / BREAK_ART_SIZE)
	add_child(sprite)
	sprite.play(&"leave")
	sprite.animation_finished.connect(sprite.queue_free)

func set_prompt(screen_pos: Vector2, shown: bool) -> void:
	_prompt.visible = shown
	if not shown or _prompt.sprite_frames == null:
		return
	var frame := _prompt.sprite_frames.get_frame_texture(&"idle", 0)
	var size := frame.get_size() if frame != null else Vector2(44.0, 44.0)
	# The UI layer ignores camera zoom — scale the keycap manually and
	# express the lift in world px so it stays proportional to the
	# enemy at 0.5x overview and 2x/3x zoom.
	var cam := get_viewport().get_camera_2d()
	var zoom := cam.zoom.x if cam != null and cam.zoom.x > 0.0 else 1.0
	_prompt.scale = Vector2(zoom, zoom)
	_prompt.position = screen_pos \
		+ Vector2(0.0, -(KEYPAD_GAP + size.y * 0.5) * zoom)

## Loads the animated E-keycap prompt frames (Assets/UI/Sprites/
## e keycap/animations/Idle/frame_*.png) as a looping idle clip.
## Returns null when the art folder is absent — the prompt just
## stays hidden.
func _load_keypad_frames() -> SpriteFrames:
	if not DirAccess.dir_exists_absolute(KEYPAD_DIR):
		push_warning("CombatUI: missing keycap art at '%s'." % KEYPAD_DIR)
		return null
	var frames := SpriteFrames.new()
	frames.add_animation(&"idle")
	var count := 0
	while ResourceLoader.exists("%s/frame_%03d.png" % [KEYPAD_DIR, count]):
		frames.add_frame(&"idle", load("%s/frame_%03d.png" % [KEYPAD_DIR, count]))
		count += 1
	if count == 0:
		return null
	frames.set_animation_loop(&"idle", true)
	frames.set_animation_speed(&"idle", KEYPAD_FPS)
	return frames

# ------------------------------------------------------------------
# Input
# ------------------------------------------------------------------

func _process(delta: float) -> void:
	if _result_left > 0.0:
		_result_left -= delta
		if _result_left <= 0.0:
			_result.visible = false
	_update_hourglass(delta)

## Per-frame hourglass refresh. Three states:
##  - player turn: countdown frames (tile000 full … tile015 empty)
##    + seconds-left number;
##  - turn just ended: the Resetting clip plays once, then its LAST
##    frame holds through the enemy turns;
##  - next player turn: countdown resumes.
## The widget stays visible for the whole encounter — it only hides
## outside combat.
func _update_hourglass(delta: float) -> void:
	if _hg == null:
		return
	var in_combat := manager != null and manager.session != null \
		and manager.session.state == CombatSession.State.ACTIVE
	if not in_combat:
		_hg.visible = false
		_hg_was_active = false
		_hg_reset_frame = -1
		return
	if not _hg_was_active:
		# Entering an encounter: sync the reset baseline so a count
		# carried over from a previous fight doesn't replay the clip.
		_hg_was_active = true
		_hg_reset_seen = manager.turn_reset_count
		_hg_reset_frame = -1
		_hg_pair = Vector2i(-1, -1)
	_hg.visible = true
	# A player-turn end triggers exactly one reset play-through.
	if manager.turn_reset_count != _hg_reset_seen:
		_hg_reset_seen = manager.turn_reset_count
		_hg_reset_frame = 0
		_hg_reset_t = 0.0
		_hg_reset_textures.clear()
		var ri := 0
		while ResourceLoader.exists(
				HG_RESET_DIR + "tile%03d.png" % ri):
			var raw := load(HG_RESET_DIR + "tile%03d.png" % ri) \
				as Texture2D
			if raw != null:
				_hg_reset_textures.append(raw)
			ri += 1
		_hg_time.text = ""
		_set_digit_row(_hg_digits, "", "", HG_DIGIT_TINT)
		if not _hg_reset_textures.is_empty():
			_hg_tex.texture = _hg_reset_textures[0]
			_hg_tex_b.visible = false
	if _hg_reset_frame >= 0:
		if _hg_reset_textures.is_empty():
			_hg_reset_frame = -1
		else:
			_hg_reset_t += delta
			var f := mini(int(_hg_reset_t * HG_RESET_FPS),
				_hg_reset_textures.size() - 1)
			if f != _hg_reset_frame:
				_hg_reset_frame = f
				_hg_tex.texture = _hg_reset_textures[f]
			# Reset frames are squarer art (48x48) than the cropped
			# static tiles (52x63) — a square control lets them fill
			# at the same on-screen height instead of letterboxing.
			_hg.offset_left = -HG_SIZE
			if manager.player_turn_active():
				# Next player turn began — hand back to the countdown.
				_hg_reset_frame = -1
				_hg_frame = -1
				_hg_pair = Vector2i(-1, -1)
				_hg_seconds = -1
			else:
				# Enemy turns: play through, then hold the last frame.
				if f >= _hg_reset_textures.size() - 1:
					_hg_time.text = "0"
					_set_digit_row(_hg_digits, "0", "",
						HG_DIGIT_TINT)
				return
	if _hg_textures.is_empty():
		for i in HG_FRAMES:
			var tex := _load_cropped_frame(HG_DIR, i)
			if tex != null:
				_hg_textures.append(tex)
	if _hg_textures.is_empty():
		return
	var ts := _hg_textures[0].get_size()
	if ts.y > 0:
		_hg.offset_left = -snappedf(HG_SIZE * ts.x / ts.y, 0.5)
	var total := CombatManager.TURN_TIME_SECONDS
	var left := clampf(manager.turn_time_left, 0.0, total)
	# Smooth countdown: pos is the FRACTIONAL frame index — _hg_tex
	# holds the floor frame and _hg_tex_b crossfades the next one in
	# on top, so the sand drains continuously instead of stepping.
	var pos := (1.0 - left / total) * float(_hg_textures.size() - 1)
	var i0 := clampi(int(floor(pos)), 0, _hg_textures.size() - 1)
	var i1 := mini(i0 + 1, _hg_textures.size() - 1)
	var frac := clampf(pos - float(i0), 0.0, 1.0)
	var pair := Vector2i(i0, i1)
	if pair != _hg_pair:
		_hg_pair = pair
		_hg_tex.texture = _hg_textures[i0]
		_hg_tex_b.texture = _hg_textures[i1]
		_hg_frame = i0
	_hg_tex_b.visible = i1 != i0 and frac > 0.001
	if _hg_tex_b.visible:
		_hg_tex_b.modulate.a = frac
	var secs := int(ceil(left))
	if secs != _hg_seconds:
		_hg_seconds = secs
		_hg_time.text = str(secs)
		_set_digit_row(_hg_digits, str(secs), "", HG_DIGIT_TINT)

func _unhandled_input(event: InputEvent) -> void:
	if not _panel.visible or _result.visible:
		return
	if event is InputEventKey:
		_handle_hotbar_key(event as InputEventKey)
		return
	# Clicks are handled in EVERY target mode: IDLE clicks on
	# reachable cells move the player (hover-driven movement),
	# ATTACK clicks resolve the armed ability.
	if not (event is InputEventMouseButton):
		return
	var mouse_button := event as InputEventMouseButton
	if not mouse_button.pressed or mouse_button.button_index != MOUSE_BUTTON_LEFT:
		return
	var cell := world_cell_at_mouse()
	if manager != null and manager.handle_world_click(cell):
		get_viewport().set_input_as_handled()

## Number keys 1-9 select hotbar slots; Escape cancels armed
## targeting. Digits are unused elsewhere in the game — combat is
## the only context where the panel is visible.
func _handle_hotbar_key(key_event: InputEventKey) -> void:
	if not key_event.pressed or key_event.echo:
		return
	if key_event.keycode == KEY_SPACE:
		# Space passes the turn (active session, player's turn, no
		# walk in flight — guarded inside player_end_turn).
		if manager != null:
			manager.player_end_turn()
		get_viewport().set_input_as_handled()
		return
	if key_event.keycode == KEY_ESCAPE:
		if target_mode != TargetMode.IDLE:
			set_target_mode(TargetMode.IDLE)
			get_viewport().set_input_as_handled()
		return
	var index := _slot_index_for_key(key_event.keycode)
	if index < 0:
		return
	if index < _slot_ids.size():
		_activate_slot(_slot_ids[index])
		get_viewport().set_input_as_handled()

func _slot_index_for_key(keycode: Key) -> int:
	if keycode < FIRST_SLOT_KEY or keycode > KEY_9:
		return -1
	return int(keycode) - int(FIRST_SLOT_KEY)

## Mouse position -> shared world cell, same canvas-transform trick
## BlockPlacementController uses (screen_to_grid returns world cells;
## room.cell_origin is subtracted only for room-local queries).
func world_cell_at_mouse() -> Vector2i:
	var canvas_pos := get_viewport().get_canvas_transform().affine_inverse() \
		* get_viewport().get_mouse_position()
	var room := manager.player.room if manager != null and manager.player != null else null
	var grid := room.grid if room != null else null
	if grid == null:
		return Vector2i(-9999, -9999)
	return grid.screen_to_grid(canvas_pos)
