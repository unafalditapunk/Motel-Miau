class_name CombatUI
extends CanvasLayer

## Combat interface: a battle toolbar centered at the bottom of the
## screen holding the player's equipped skills (one labeled slot per
## ability — this is where new skills land), a transient turn banner
## at top-center ("Combat started!" / "My turn!" / "Enemy turn…"),
## and a turn-order roster on the left edge (portrait + HP bar per
## living combatant, current actor first). Space ends the turn —
## there is no end-turn button. Movement is hover-driven: hovering
## the avatar reveals reachable cells and clicking one walks there.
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

## Roster HP bar: chunked pixel-art fill — dark frame, recessed
## track, and discrete lit segments with a light top edge, colored
## green->red by remaining fraction. `fraction` queues a redraw.
class PixelHpBar extends Control:
	## Fixed subdivision count — segments widen/narrow with the bar
	## instead of multiplying at higher zoom.
	const SEGMENTS := 10
	const GAP := 1.0
	var fraction := 1.0:
		set(v):
			fraction = clampf(v, 0.0, 1.0)
			queue_redraw()

	func _draw() -> void:
		if size.x < 3.0 or size.y < 3.0:
			return
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.03, 0.05))
		var inner := Rect2(1.0, 1.0, size.x - 2.0, size.y - 2.0)
		draw_rect(inner, Color(0.10, 0.09, 0.12))
		var fill_col := Color(0.35, 0.9, 0.35).lerp(
			Color(0.9, 0.25, 0.2), 1.0 - fraction)
		var highlight := fill_col.lightened(0.4)
		var seg_w := (inner.size.x - GAP * (SEGMENTS - 1)) / SEGMENTS
		var lit := int(round(fraction * float(SEGMENTS)))
		for i in SEGMENTS:
			if i >= lit:
				break
			var sx := inner.position.x + float(i) * (seg_w + GAP)
			draw_rect(Rect2(sx, inner.position.y, seg_w, inner.size.y),
				fill_col)
			draw_rect(Rect2(sx, inner.position.y, seg_w, 1.0), highlight)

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
## Turn banner (top-center): one transient line, ~1.2s hold then a
## short fade. Only one message at a time — a new one replaces it.
const BANNER_HOLD := 1.2
const BANNER_FADE := 0.4
## Turn-order roster (left edge): one ~44px row per living
## combatant running from near the top down to just above the
## health orb (which owns the bottom-left corner).
const ROSTER_ROW := 46.0
const ROSTER_PORTRAIT := 34.0
const ROSTER_HP_H := 8.0
## Portrait crop: keeps only the TOP fraction of the sprite's
## opaque region — head + chest for 2-block-tall avatars/enemies,
## same zoom the slime busts already read at. Legs/feet are cut.
const ROSTER_CROP_TOP := 0.5

var manager: CombatManager
var target_mode := TargetMode.IDLE
## Ability armed for ATTACK-mode click targeting; &"" = none.
var armed_ability: StringName = &""
## Ability under the cursor (hotbar hover) — CombatManager previews
## its range/valid cells without arming it; &"" = nothing hovered.
var hovered_ability: StringName = &""

var _result: Label
## Transient top-center banner (bare floating Label) + fade tween.
var _banner: Label
var _banner_tween: Tween
## Turn key last announced — dedupes refresh() calls so a banner
## only fires when the acting combatant actually changes.
var _banner_key := ""
## True while the last announced actor was an enemy — consecutive
## enemy turns don't re-announce ("Enemy turn…" once per phase).
var _banner_prev_enemy := false
## Turn-order roster rows: parallel dicts {c, fill} rebuilt when the
## ordered alive set changes; HP bars update per frame.
var _roster: VBoxContainer
var _roster_rows: Array[Dictionary] = []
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
	# Turn banner — top-center, transient one-liners ("Combat
	# started!", "My turn!", "Enemy turn…"). Bare floating text (no
	# panel chrome) kept legible by a thick dark outline; the
	# branding font is used when present.
	# ------------------------------------------------------------------
	_banner = Label.new()
	_banner.anchor_left = 0.5
	_banner.anchor_right = 0.5
	_banner.anchor_top = 0.0
	_banner.anchor_bottom = 0.0
	_banner.offset_left = -160.0
	_banner.offset_right = 160.0
	_banner.offset_top = 12.0
	_banner.offset_bottom = 44.0
	_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.95))
	_banner.add_theme_constant_override(&"outline_size", 6)
	PixelUi.style_title(_banner, PixelUi.TEXT_COLOR, 24, true)
	_banner.visible = false
	add_child(_banner)

	# ------------------------------------------------------------------
	# Turn-order roster — left edge, top to just above the health
	# orb. One row per living combatant, current actor first.
	# ------------------------------------------------------------------
	_roster = VBoxContainer.new()
	_roster.anchor_left = 0.0
	_roster.anchor_right = 0.0
	_roster.anchor_top = 0.0
	_roster.anchor_bottom = 1.0
	_roster.offset_left = 6.0
	_roster.offset_right = 6.0 + ROSTER_ROW
	_roster.offset_top = 10.0
	# Ends at the orb's top edge (orb is ORB_SIZE tall, flush bottom).
	_roster.offset_bottom = -(ORB_SIZE + 10.0)
	_roster.add_theme_constant_override("separation", 4)
	_roster.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_roster.visible = false
	add_child(_roster)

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
	_result.visible = false
	_result_left = 0.0
	# Fresh fight: drop last encounter's roster rows — the sig gate
	# would otherwise keep them (same ids, same order).
	for row in _roster_rows:
		_roster.remove_child(row["panel"])
		(row["panel"] as Control).queue_free()
	_roster_rows.clear()
	_roster.set_meta(&"sig", "")
	# The opening turn is announced by "Combat started!" alone —
	# seed the dedupe key so refresh() can't also fire "My turn!".
	if manager != null and manager.session != null:
		var opening := manager.session.current_combatant()
		if opening != null:
			_banner_key = "%s|%d" % [opening.id,
				manager.session.round_number]
			_banner_prev_enemy = opening.id != CombatManager.PLAYER_ID
	_build_slots()
	_toolbar.visible = true
	_orb.visible = true
	refresh()
	_show_banner("Combat started!")
	# Entering a fight: replay the Leave Combat break clips in
	# reverse so the orb/hourglass look like they reassemble.
	_play_break_clip(ORB_BREAK_DIR, _orb.get_global_rect().get_center(),
		ORB_SIZE, true)
	_play_break_clip(HG_BREAK_DIR, _hg.get_global_rect().get_center(),
		HG_SIZE, true)

func hide_ui() -> void:
	_toolbar.visible = false
	_orb.visible = false
	_prompt.visible = false
	_result.visible = false
	_result_left = 0.0
	_roster.visible = false
	_hide_banner()
	target_mode = TargetMode.IDLE
	armed_ability = &""
	hovered_ability = &""

func is_combat_visible() -> bool:
	return _toolbar != null and _toolbar.visible

func refresh() -> void:
	if manager == null or manager.session == null:
		return
	var session := manager.session
	_maybe_announce_turn(session)
	_rebuild_roster(session)
	var pc := manager.player_combatant()
	if pc != null:
		_set_orb(pc.hp, pc.max_hp)
	var busy: bool = manager.player_visual_busy()
	var my_turn := session.state == CombatSession.State.ACTIVE \
		and session.current_combatant() != null \
		and session.current_combatant().id == CombatManager.PLAYER_ID
	_refresh_slot_states(my_turn, busy, pc)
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

## Reserved for transient combat messages (hit lines, "Not enough
## time.", etc.). Currently a no-op — the banner is reserved for
## turn announcements only; callers stay wired for a future
## dedicated message area.
func set_status(_text: String) -> void:
	pass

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
	var count := 0
	if manager != null:
		for ability_id in manager.player_ability_ids():
			if count >= TOOLBAR_MAX_SLOTS:
				break
			count += 1
			_slot_ids.append(ability_id)
			_slot_box.add_child(_make_slot(ability_id))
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

func _make_slot(ability_id: StringName) -> Button:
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

	# Hotbar key number (1-9) pinned to the slot's top-left corner.
	var key_label := Label.new()
	key_label.text = str(_slot_ids.find(ability_id) + 1)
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

# ------------------------------------------------------------------
# Turn banner + turn-order roster
# ------------------------------------------------------------------

## Shows one transient banner line; a new message kills the old
## fade and restarts the hold. Self-hides after BANNER_HOLD +
## BANNER_FADE seconds.
func _show_banner(text: String) -> void:
	if _banner == null:
		return
	_banner.text = text
	_banner.visible = true
	_banner.modulate.a = 1.0
	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner_tween = create_tween()
	_banner_tween.tween_interval(BANNER_HOLD)
	_banner_tween.tween_property(_banner, "modulate:a", 0.0, BANNER_FADE)
	_banner_tween.tween_callback(_hide_banner)

func _hide_banner() -> void:
	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
		_banner_tween = null
	if _banner != null:
		_banner.visible = false
		_banner.modulate.a = 1.0

## Announces turn transitions once per acting combatant: "My turn!"
## on the player's turns, "Enemy turn…" once per enemy phase
## (consecutive enemy turns don't re-announce). Keyed on
## id+round so refresh() spam can't retrigger it.
func _maybe_announce_turn(session: CombatSession) -> void:
	var current := session.current_combatant()
	if current == null or session.state != CombatSession.State.ACTIVE:
		return
	var key := "%s|%d" % [current.id, session.round_number]
	if key == _banner_key:
		return
	_banner_key = key
	var is_player := current.id == CombatManager.PLAYER_ID
	if is_player:
		_show_banner("My turn!")
	elif not _banner_prev_enemy:
		_show_banner("Enemy turn…")
	_banner_prev_enemy = not is_player

## Rebuilds the roster only when the ordered set of LIVING
## combatants changes (turn advance, death) — refresh() fires on
## every attack/move, so an id+alive signature gates the rebuild.
## HP bars themselves update per-frame in _update_roster so damage
## doesn't need a rebuild.
func _rebuild_roster(session: CombatSession) -> void:
	if _roster == null:
		return
	var order: Array[Combatant] = []
	var sig_parts: Array[String] = []
	var n := session.turn_order.size()
	if session.state == CombatSession.State.ACTIVE \
			and session.turn_index >= 0 and n > 0:
		for i in n:
			var c := session.turn_order[(session.turn_index + i) % n]
			if c.is_alive():
				order.append(c)
				sig_parts.append(String(c.id))
	var sig := "|".join(sig_parts)
	if sig == _roster.get_meta(&"sig", "") and not _roster_rows.is_empty():
		return
	_roster.set_meta(&"sig", sig)
	for row in _roster_rows:
		_roster.remove_child(row["panel"])
		(row["panel"] as Control).queue_free()
	_roster_rows.clear()
	_roster.visible = not order.is_empty()
	var current := session.current_combatant()
	for c in order:
		var is_current := current != null and c.id == current.id
		var row := _make_roster_row(c, is_current)
		_roster.add_child(row["panel"])
		_roster_rows.append(row)

## Per-frame roster upkeep: HP bar fraction/color and dead-row
## eviction (a defeat between refreshes still drops the row).
func _update_roster() -> void:
	if _roster_rows.is_empty():
		return
	for row in _roster_rows:
		var c: Combatant = row["c"]
		if c == null or not is_instance_valid(c) or not c.is_alive():
			if manager != null and manager.session != null:
				_rebuild_roster(manager.session)
			return
		var frac := clampf(float(c.hp) / float(maxi(c.max_hp, 1)),
			0.0, 1.0)
		var bar := row["hp"] as PixelHpBar
		if bar != null:
			bar.fraction = frac

## One roster row: framed box with a thin HP bar across the top
## and the combatant's live sprite frame below it. Missing art
## falls back to a tinted square + initial. Current actor gets a
## bright border and full brightness; the rest dim.
static var _roster_cell_tex: Texture2D = null

## One toolbar cell (64x64 region of the strip) reused as the
## roster row backdrop — cached so every row shares the atlas.
func _roster_cell_texture() -> Texture2D:
	if _roster_cell_tex == null and _toolbar_base_tex != null:
		var atlas := AtlasTexture.new()
		atlas.atlas = _toolbar_base_tex
		atlas.region = Rect2(0.0, 0.0, TOOLBAR_CELL_PX, TOOLBAR_CELL_PX)
		_roster_cell_tex = atlas
	return _roster_cell_tex

func _make_roster_row(c: Combatant, is_current: bool) -> Dictionary:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(ROSTER_ROW, ROSTER_ROW)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var flat := StyleBoxFlat.new()
	flat.bg_color = Color(0.05, 0.05, 0.09, 0.88)
	flat.border_color = Color(0.85, 0.72, 0.45, 0.95) if is_current \
		else Color(0.45, 0.42, 0.34, 0.8)
	flat.set_border_width_all(1)
	flat.set_corner_radius_all(0)
	flat.anti_aliasing = false
	flat.content_margin_left = 0.0
	flat.content_margin_right = 0.0
	flat.content_margin_top = 0.0
	flat.content_margin_bottom = 0.0
	panel.add_theme_stylebox_override(&"panel", flat)
	PixelUi.nearest(panel)

	# Box art: the hotbar slot cell (toolbar.png) stretched over the
	# whole row — it replaces the flat chrome; the panel keeps only
	# its 1px current-actor highlight border. Falls back to the flat
	# panel alone when the strip is missing.
	var cell_tex := _roster_cell_texture()
	if cell_tex != null:
		var bg := TextureRect.new()
		bg.texture = cell_tex
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		bg.stretch_mode = TextureRect.STRETCH_SCALE
		bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(bg)

	var box := Control.new()
	box.custom_minimum_size = Vector2(
		ROSTER_ROW - 6.0, ROSTER_ROW - 6.0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.modulate = Color.WHITE if is_current else Color(1, 1, 1, 0.6)
	panel.add_child(box)

	# HP bar: chunked pixel-art bar pinned to the top edge inside
	# the frame; fraction set on build, then updated per-frame.
	var frac := clampf(float(c.hp) / float(maxi(c.max_hp, 1)),
		0.0, 1.0)
	var hp_bar := PixelHpBar.new()
	hp_bar.anchor_left = 0.0
	hp_bar.anchor_right = 1.0
	hp_bar.offset_left = 1.0
	hp_bar.offset_right = -1.0
	hp_bar.offset_top = 1.0
	hp_bar.offset_bottom = 1.0 + ROSTER_HP_H
	hp_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_bar.fraction = frac
	box.add_child(hp_bar)

	# Portrait: the combatant's live sprite frame centered in the
	# box; tinted square + initial when no art is available.
	var tex := _portrait_texture(c)
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.anchor_left = 0.5
		pic.anchor_right = 0.5
		pic.anchor_top = 0.5
		pic.anchor_bottom = 0.5
		pic.offset_left = -ROSTER_PORTRAIT * 0.5
		pic.offset_top = -ROSTER_PORTRAIT * 0.5 + 3.0
		pic.offset_right = ROSTER_PORTRAIT * 0.5
		pic.offset_bottom = ROSTER_PORTRAIT * 0.5 + 3.0
		box.add_child(pic)
	else:
		var hue := float(posmod(int(c.id.hash()), 360)) / 360.0
		var swatch := ColorRect.new()
		swatch.color = Color.from_hsv(hue, 0.55, 0.85)
		swatch.anchor_left = 0.5
		swatch.anchor_right = 0.5
		swatch.anchor_top = 0.5
		swatch.anchor_bottom = 0.5
		swatch.offset_left = -ROSTER_PORTRAIT * 0.5
		swatch.offset_top = -ROSTER_PORTRAIT * 0.5 + 3.0
		swatch.offset_right = ROSTER_PORTRAIT * 0.5
		swatch.offset_bottom = ROSTER_PORTRAIT * 0.5 + 3.0
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(swatch)
		var letter := Label.new()
		letter.text = c.display_name.left(1).to_upper()
		letter.set_anchors_preset(Control.PRESET_FULL_RECT)
		letter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		letter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		letter.offset_top = 3.0
		letter.mouse_filter = Control.MOUSE_FILTER_IGNORE
		letter.add_theme_color_override(&"font_outline_color",
			Color(0.0, 0.0, 0.0, 0.9))
		letter.add_theme_constant_override(&"outline_size", 3)
		PixelUi.style_label(letter, PixelUi.TEXT_COLOR, 14, true)
		box.add_child(letter)

	# Highlight frame above the box art — the panel's own border sits
	# under the stretched cell texture, so the current-actor ring is
	# redrawn on top.
	var frame := Panel.new()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var frame_style := StyleBoxFlat.new()
	frame_style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	frame_style.border_color = Color(0.85, 0.72, 0.45, 0.95) if is_current \
		else Color(0.45, 0.42, 0.34, 0.8)
	frame_style.set_border_width_all(1)
	frame_style.set_corner_radius_all(0)
	frame_style.anti_aliasing = false
	frame.add_theme_stylebox_override(&"panel", frame_style)
	PixelUi.nearest(frame)
	box.add_child(frame)

	return {"c": c, "panel": panel, "hp": hp_bar}

static var _portrait_crop_cache := {}

## Head+chest crop for roster portraits: keeps the top
## ROSTER_CROP_TOP fraction of the sprite's opaque region so tall
## avatars/enemies read as a bust at the same zoom the slime
## portraits already had. Cached per source texture (the cache
## holds the source ref, so keys can't recycle).
func _portrait_crop(tex: Texture2D) -> Texture2D:
	if tex == null:
		return null
	if _portrait_crop_cache.has(tex):
		return _portrait_crop_cache[tex]
	var out := tex
	var img := tex.get_image()
	if img != null:
		var used := img.get_used_rect()
		if used.size.y > 0:
			var crop_h := clampi(int(used.size.y * ROSTER_CROP_TOP),
				8, used.size.y)
			# Horizontally center the bust: avatars often stand
			# off-center in their PNG, so find the opaque bbox of
			# the top band and take a SQUARE window centered on it
			# (clamped inside the image) instead of the raw crop.
			var y0 := used.position.y
			var y1 := mini(y0 + crop_h, used.position.y + used.size.y)
			var min_x := used.position.x + used.size.x
			var max_x := used.position.x - 1
			for y in range(y0, y1):
				for x in range(used.position.x,
						used.position.x + used.size.x):
					if img.get_pixel(x, y).a > 0.15:
						min_x = mini(min_x, x)
						max_x = maxi(max_x, x)
			var cx := (min_x + max_x) * 0.5 if max_x >= min_x \
				else used.position.x + used.size.x * 0.5
			var side := crop_h
			var rx := clampi(int(cx - side * 0.5), 0,
				img.get_width() - side)
			var region := Rect2i(rx, y0, side,
				mini(side, img.get_height() - y0))
			if region.size.x > 0 and region.size.y > 0:
				out = ImageTexture.create_from_image(
					img.get_region(region))
	_portrait_crop_cache[tex] = out
	return out

## Portrait texture for a combatant's roster row: the south-west
## idle frame from the player avatar or the foe's CombatEnemy,
## cropped to head+chest by _portrait_crop.
func _portrait_texture(c: Combatant) -> Texture2D:
	if manager == null:
		return null
	if c.id == CombatManager.PLAYER_ID:
		if manager.player != null and is_instance_valid(manager.player):
			var tex := manager.player.portrait_texture()
			# Avatar-sized (2-block) sprites get the head+chest
			# crop; anything shorter keeps the full-body zoom.
			if int(round(manager.player.height_units)) >= 2:
				return _portrait_crop(tex)
			return tex
		return null
	var foe := manager._combatant_node(c.id)
	if foe != null and is_instance_valid(foe) and foe is CombatEnemy:
		var f := foe as CombatEnemy
		var tex := f.portrait_texture()
		return _portrait_crop(tex) if f.blocks_tall >= 2 else tex
	return null

## Brief end-of-encounter banner; the combat state is already torn
## down, this is purely cosmetic and self-hides.
func show_result(text: String) -> void:
	# Capture widget centers before hiding — the Leave Combat break
	# clips replay at exactly those screen spots.
	var orb_center := _orb.get_global_rect().get_center()
	var hg_center := _hg.get_global_rect().get_center()
	_toolbar.visible = false
	_orb.visible = false
	_roster.visible = false
	_hide_banner()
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
	_update_roster()
	_update_hover_hp()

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
					_hg_time.text = "00"
					_set_digit_row(_hg_digits, "00", "",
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
		var label := "%02d" % secs
		_hg_time.text = label
		_set_digit_row(_hg_digits, label, "", HG_DIGIT_TINT)

func _unhandled_input(event: InputEvent) -> void:
	if not _toolbar.visible or _result.visible:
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

## Floating pixel-art HP bar shown above the combatant under the
## cursor — same PixelHpBar chrome as the roster previews.
const HOVER_HP_W := 48.0
const HOVER_HP_W_MIN := 30.0
## Head lift scales with the combatant's block height (player
## height 2 -> 96px, matching TurnCountdown's HEAD_LIFT).
const HOVER_HP_LIFT_BASE := 48.0
const HOVER_HP_LIFT_PER_BLOCK := 24.0

var _hover_hp: PixelHpBar = null

func _update_hover_hp() -> void:
	if _hover_hp == null:
		_hover_hp = PixelHpBar.new()
		_hover_hp.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_hover_hp.size = Vector2(HOVER_HP_W, ROSTER_HP_H)
		_hover_hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hover_hp.visible = false
		add_child(_hover_hp)
	var c := _combatant_at_mouse_cell()
	var room := manager.player.room \
		if manager != null and manager.player != null else null
	var grid := room.grid if room != null else null
	var in_combat := manager != null and manager.session != null \
		and manager.session.state == CombatSession.State.ACTIVE
	if c == null or grid == null or not in_combat:
		_hover_hp.visible = false
		return
	_hover_hp.fraction = float(c.hp) / float(maxi(c.max_hp, 1))
	var node := _combatant_node(c)
	# Width tracks VISUAL blocks: enemies report blocks_tall (1 =
	# mob, 2 = avatar-sized) — Combatant.height is pathing units
	# and is 2.0 for every foe. ~30px for mobs, 48px for tall ones.
	# Everything scales by camera zoom to stay sprite-proportional.
	var blocks := float(c.height)
	if node is CombatEnemy:
		blocks = float((node as CombatEnemy).blocks_tall)
	var zoom := get_viewport().get_canvas_transform().get_scale().x
	var w := lerpf(HOVER_HP_W_MIN, HOVER_HP_W,
		clampf((blocks - 1.0) / 1.0, 0.0, 1.0)) * zoom
	var h := ROSTER_HP_H * zoom
	_hover_hp.size = Vector2(w, h)
	var screen := _hover_anchor_screen(c, node)
	_hover_hp.position = screen + Vector2(-w * 0.5, -h - 4.0 * zoom)
	_hover_hp.visible = true

## Screen position just above the combatant's sprite top — measured
## from the actual AnimatedSprite2D frame so 1-block mobs and tall
## avatars both get a snug fit. Falls back to the cell anchor plus
## a block-height lift when no sprite is resolvable.
func _hover_anchor_screen(c: Combatant, node: Node2D) -> Vector2:
	if node != null:
		var spr := _combatant_sprite(node)
		if spr != null:
			var tex := _sprite_frame_texture(spr)
			if tex != null:
				var ts := spr.get_global_transform().get_scale()
				var frame_h := tex.get_height() * absf(ts.y)
				var off_y := spr.offset.y * absf(ts.y)
				var top := spr.global_position.y + off_y \
					- (frame_h * 0.5 if spr.centered else 0.0)
				var head_world := Vector2(spr.global_position.x, top)
				return get_viewport().get_canvas_transform() * head_world
	var lift := HOVER_HP_LIFT_BASE + c.height * HOVER_HP_LIFT_PER_BLOCK
	var room := manager.player.room \
		if manager != null and manager.player != null else null
	var grid := room.grid if room != null else null
	if grid == null:
		return Vector2.ZERO
	var cell_world := grid.grid_to_screen_position(
		Vector2(c.cell), c.elevation) + Vector2(0.0, -lift)
	return get_viewport().get_canvas_transform() * cell_world

## The Node2D backing a combatant: the player node for PLAYER_ID,
## else the CombatEnemy whose combatant_id matches. Null for
## combatants with no scene representation (pure-sim fixtures).
func _combatant_node(c: Combatant) -> Node2D:
	if manager == null:
		return null
	if c.id == CombatManager.PLAYER_ID:
		return manager.player
	for e in manager.enemies:
		if is_instance_valid(e) and e.combatant_id == c.id:
			return e
	return null

## The combatant's AnimatedSprite2D — both Player and CombatEnemy
## name it "Visual"; falls back to any AnimatedSprite2D descendant.
func _combatant_sprite(node: Node2D) -> AnimatedSprite2D:
	var spr := node.get_node_or_null("Visual") as AnimatedSprite2D
	if spr == null:
		for ch in node.find_children("*", "AnimatedSprite2D", true, false):
			spr = ch as AnimatedSprite2D
			break
	return spr

func _sprite_frame_texture(spr: AnimatedSprite2D) -> Texture2D:
	if spr.sprite_frames == null:
		return null
	var anim := spr.animation
	if not spr.sprite_frames.has_animation(anim):
		return null
	return spr.sprite_frames.get_frame_texture(anim, spr.frame)

## Living combatant nearest the hovered world cell (Chebyshev <= 1
## so hovering a sprite's overhanging body still counts), or null.
## The local player is excluded — their HP already lives in the
## corner orb and turn countdown.
func _combatant_at_mouse_cell() -> Combatant:
	if manager == null or manager.session == null:
		return null
	var cell := world_cell_at_mouse()
	var best: Combatant = null
	var best_dist := 2
	for c in manager.session.combatants:
		if not c.is_alive() or c.id == CombatManager.PLAYER_ID:
			continue
		var dist := maxi(absi(c.cell.x - cell.x), absi(c.cell.y - cell.y))
		if dist < best_dist:
			best_dist = dist
			best = c
	return best
