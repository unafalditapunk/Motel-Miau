class_name CombatTurnBanner
extends Label

## Transient top-center turn banner: one line ("Combat started!" /
## "My turn!" / "Enemy turn…"), held ~1.2s then faded out. A bare
## floating Label (no panel chrome) kept legible by a thick dark
## outline. Owned by CombatUI, which forwards the turn announcements.

const BANNER_HOLD := 1.2
const BANNER_FADE := 0.4

var _tween: Tween
## Turn key last announced — dedupes refresh() calls so a banner
## only fires when the acting combatant actually changes.
var _key := ""
## True while the last announced actor was an enemy — consecutive
## enemy turns don't re-announce ("Enemy turn…" once per phase).
var _prev_enemy := false

## Builds the label chrome. Called by CombatUI._build after the node
## is added to the tree; never relies on _ready so headless fixtures
## can construct it synchronously.
func build() -> void:
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_left = -160.0
	offset_right = 160.0
	offset_top = 12.0
	offset_bottom = 44.0
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_color_override(&"font_outline_color",
		Color(0.0, 0.0, 0.0, 0.95))
	add_theme_constant_override(&"outline_size", 6)
	PixelUi.style_title(self, PixelUi.TEXT_COLOR, 24, true)
	visible = false

## Seeds the dedupe key so the opening turn doesn't re-announce on the
## first refresh() (begin() shows "Combat started!" instead).
func seed_turn(actor_id: StringName, round_number: int) -> void:
	_key = "%s|%d" % [actor_id, round_number]
	_prev_enemy = actor_id != CombatManager.PLAYER_ID

## Shows one transient banner line; a new message kills the old
## fade and restarts the hold. Self-hides after BANNER_HOLD +
## BANNER_FADE seconds.
func show_message(message: String) -> void:
	self.text = message
	visible = true
	modulate.a = 1.0
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_interval(BANNER_HOLD)
	_tween.tween_property(self, "modulate:a", 0.0, BANNER_FADE)
	_tween.tween_callback(hide_message)

func hide_message() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
		_tween = null
	visible = false
	modulate.a = 1.0

## Announces turn transitions once per acting combatant: "My turn!"
## on the player's turns, "Enemy turn…" once per enemy phase
## (consecutive enemy turns don't re-announce). Keyed on
## id+round so refresh() spam can't retrigger it.
func announce_turn(session: CombatSession) -> void:
	var current := session.current_combatant()
	if current == null or session.state != CombatSession.State.ACTIVE:
		return
	var key := "%s|%d" % [current.id, session.round_number]
	if key == _key:
		return
	_key = key
	var is_player := current.id == CombatManager.PLAYER_ID
	if is_player:
		show_message("My turn!")
	elif not _prev_enemy:
		show_message("Enemy turn…")
	_prev_enemy = not is_player
