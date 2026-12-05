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
##
## Shared image cropping (opaque trims, roster busts) lives in
## TextureCropUtil; planned widget extractions are Toolbar, Roster,
## Orb, Hourglass and Banner.

enum TargetMode { IDLE, ATTACK, ALLY }

const RESULT_SECONDS := 1.4
## "E — Enfrentar" keycap prompt: animated sprite floating above the
## enemy while in interact range (replaces the old text label).
const KEYPAD_DIR := "res://Assets/UI/Sprites/e keycap/animations/Idle"
const KEYPAD_FPS := 8.0
## Gap between the keycap's bottom edge and the enemy's cell center —
## the sprite's head sits roughly 40-50px above its origin.
const KEYPAD_GAP := 46.0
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

var _result: Label
## Transient top-center turn banner (bare floating Label plus its
## fade tween). Tests read `_banner`, so that name forwards to it.
var banner: CombatTurnBanner
## Test-compat forwarder — read by smoke tests via ui._banner.
@warning_ignore("unused_private_class_variable")
var _banner: Label:
	get:
		return banner
## Turn-order roster widget (left edge, standalone). Tests read the
## `_roster*` names below, so they forward to the widget.
var roster: TurnRoster
var _roster: VBoxContainer:
	get:
		return roster
var _prompt: AnimatedSprite2D
var _result_left := 0.0
## Battle toolbar widget (bottom-center, standalone). Tests read the
## `_toolbar*`/`_slot*` names below, so they forward to the widget.
var toolbar: AbilityToolbar
var _toolbar: Control:
	get:
		return toolbar
## Test-compat forwarders — read by smoke tests via ui._slot_*.
@warning_ignore("unused_private_class_variable")
var _slot_ids: Array:
	get:
		return toolbar.slot_ids if toolbar != null else []
@warning_ignore("unused_private_class_variable")
var _slot_buttons: Array:
	get:
		return toolbar.slot_buttons if toolbar != null else []
## Health orb widget (bottom-left, standalone). Tests read the
## `_orb*` names below, so they forward to the widget.
var orb: HealthOrb
var _orb: Control:
	get:
		return orb
## Test-compat forwarders — read by smoke tests via ui._orb_*.
@warning_ignore("unused_private_class_variable")
var _orb_tex: TextureRect:
	get:
		return orb.tex if orb != null else null
@warning_ignore("unused_private_class_variable")
var _orb_hp: Label:
	get:
		return orb.hp_label if orb != null else null
@warning_ignore("unused_private_class_variable")
var _orb_textures: Array:
	get:
		return orb.textures if orb != null else []
## Turn-timer hourglass widget (bottom-right, standalone). Tests read
## the `_hg*` names below, so they forward to the widget.
var hourglass: Hourglass
var _hg: Control:
	get:
		return hourglass
## Test-compat forwarders — read by smoke tests via ui._hg_*.
@warning_ignore("unused_private_class_variable")
var _hg_tex: TextureRect:
	get:
		return hourglass.tex if hourglass != null else null
@warning_ignore("unused_private_class_variable")
var _hg_time: Label:
	get:
		return hourglass.time_label if hourglass != null else null
@warning_ignore("unused_private_class_variable")
var _hg_textures: Array:
	get:
		return hourglass.textures if hourglass != null else []
@warning_ignore("unused_private_class_variable")
var _hg_reset_textures: Array:
	get:
		return hourglass.reset_textures if hourglass != null else []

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
	banner = CombatTurnBanner.new()
	banner.name = "Banner"
	add_child(banner)
	banner.build()

	# ------------------------------------------------------------------
	# Turn-order roster — left edge, top to just above the health
	# orb. One row per living combatant, current actor first.
	# ------------------------------------------------------------------
	roster = TurnRoster.new()
	roster.name = "Roster"
	roster.ui = self
	add_child(roster)
	roster.build()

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

	toolbar = AbilityToolbar.new()
	toolbar.name = "Toolbar"
	toolbar.ui = self
	toolbar_strip.add_child(toolbar)
	toolbar.build()

	# ------------------------------------------------------------------
	# Health orb — bottom-left, standalone. The texture frame tracks
	# player HP proportionally; a centered label carries the numbers.
	# ------------------------------------------------------------------
	orb = HealthOrb.new()
	orb.name = "Orb"
	add_child(orb)
	orb.build()

	# ------------------------------------------------------------------
	# Turn timer hourglass — bottom-right, standalone. Same treatment
	# as the health orb: cropped frames + centered numeric readout.
	# ------------------------------------------------------------------
	hourglass = Hourglass.new()
	hourglass.name = "Hourglass"
	add_child(hourglass)
	hourglass.build()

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
	roster.clear()
	# The opening turn is announced by "Combat started!" alone —
	# seed the dedupe key so refresh() can't also fire "My turn!".
	if manager != null and manager.session != null:
		var opening := manager.session.current_combatant()
		if opening != null:
			banner.seed_turn(opening.id, manager.session.round_number)
	toolbar.build_slots()
	_toolbar.visible = true
	_orb.visible = true
	refresh()
	banner.show_message("Combat started!")
	# Entering a fight: replay the Leave Combat break clips in
	# reverse so the orb/hourglass look like they reassemble.
	_play_break_clip(ORB_BREAK_DIR, _orb.get_global_rect().get_center(),
		HealthOrb.ORB_SIZE, true)
	_play_break_clip(HG_BREAK_DIR, _hg.get_global_rect().get_center(),
		Hourglass.HG_SIZE, true)

func hide_ui() -> void:
	_toolbar.visible = false
	_orb.visible = false
	_prompt.visible = false
	_result.visible = false
	_result_left = 0.0
	_roster.visible = false
	banner.hide_message()
	target_mode = TargetMode.IDLE
	armed_ability = &""
	hovered_ability = &""

func is_combat_visible() -> bool:
	return _toolbar != null and _toolbar.visible

func refresh() -> void:
	if manager == null or manager.session == null:
		return
	var session := manager.session
	banner.announce_turn(session)
	roster.rebuild(session)
	var pc := manager.player_combatant()
	if pc != null:
		_set_orb(pc.hp, pc.max_hp)
	var busy: bool = manager.player_visual_busy()
	var my_turn := session.state == CombatSession.State.ACTIVE \
		and session.current_combatant() != null \
		and session.current_combatant().id == CombatManager.PLAYER_ID
	toolbar.refresh_states(my_turn, busy, pc)
	manager.refresh_highlights()

## Forwards to the HealthOrb widget (tests call this name directly).
func _set_orb(hp: int, max_hp: int) -> void:
	if orb != null:
		orb.set_orb(hp, max_hp)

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

## Forwards to the toolbar widget (tests call this name directly).
func _slot_unusable_reason(ability_id: StringName) -> StringName:
	if toolbar != null:
		return toolbar.slot_unusable_reason(ability_id)
	return &"not_active"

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
	_toolbar.visible = false
	_orb.visible = false
	_roster.visible = false
	banner.hide_message()
	_play_break_clip(ORB_BREAK_DIR, orb_center, HealthOrb.ORB_SIZE)
	_play_break_clip(HG_BREAK_DIR, hg_center, Hourglass.HG_SIZE)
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
	roster.update_roster()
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
	if hourglass != null:
		hourglass.update(delta, manager)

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
	var index := toolbar.slot_index_for_key(key_event.keycode)
	if index < 0:
		return
	if index < toolbar.slot_ids.size():
		toolbar.activate_slot(toolbar.slot_ids[index])
		get_viewport().set_input_as_handled()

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
		_hover_hp.size = Vector2(HOVER_HP_W, TurnRoster.ROSTER_HP_H)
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
	var h := TurnRoster.ROSTER_HP_H * zoom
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