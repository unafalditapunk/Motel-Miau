class_name TurnCountdown
extends Node2D

## Diegetic isometric countdown floating above the player's head
## during their combat turn. Reads CombatManager.turn_time_left every
## frame and lays the digits out as an iso staircase — the tens
## sits up-left and the ones down-right along the (+16,+8) screen
## axis. Values under 10 show a leading zero ("09", "08", ...).
## Each digit is a Sprite2D with
## a dark drop-shadow copy behind it. Complements the corner
## hourglass — this is an additional in-world display.
##
## Ordinary digit ticks play a short scale-pop (a quick swell and
## settle); a fresh player turn or the clock jumping back up plays
## the longer slot-machine roll (random digits + wobble). Both are
## driven by per-digit timers, never by the float clock directly;
## both digits animate independently.

const DIGIT_DIR := "res://Assets/UI/Sprites/time numbers/"
## How far above the player anchor the display floats, and the
## per-step offset chaining digits along the iso axis.
const HEAD_LIFT := 96.0
const DIGIT_STEP := Vector2(16, 8)
## Two-digit layout is centered on the anchor: ones sits half a step
## down-right of center, tens mirrors it up-left.
const ONES_POS_2DIGIT := DIGIT_STEP * 0.5
## Pop timing: normal per-second tick vs. the longer slot-machine
## roll-in on a new player turn (or the clock jumping back up).
const POP_SECONDS := 0.18
const ROLL_IN_SECONDS := 0.45
## Red pulse once the clock is almost out.
const URGENT_SECONDS := 5.0
## Above entity depth range so the digits draw over the avatar.
const COUNTDOWN_Z := 4090

var manager: CombatManager

static var _textures: Array[Texture2D] = []
static var _textures_loaded := false

var _digits: Array[DigitSlot] = []
var _was_visible := false
var _last_value := -1
var _time := 0.0

func _ready() -> void:
	z_index = COUNTDOWN_Z
	_load_textures()
	# Slot 0 = tens, slot 1 = ones — always both visible (zero-pad).
	for i in 2:
		var slot := DigitSlot.new(_textures)
		add_child(slot)
		_digits.append(slot)
	visible = false

static func _load_textures() -> void:
	if _textures_loaded:
		return
	_textures_loaded = true
	for i in 10:
		var path := DIGIT_DIR + "number_%d.png" % i
		if ResourceLoader.exists(path):
			_textures.append(load(path) as Texture2D)
	if _textures.size() != 10:
		push_warning("TurnCountdown: expected 10 digit textures in '%s'." % DIGIT_DIR)

func _process(delta: float) -> void:
	_time += delta
	if manager == null or manager.player == null \
			or not is_instance_valid(manager.player):
		_set_visible(false)
		return
	var active := manager.player_turn_active() \
		and manager.turn_time_left >= 0.0
	if not active:
		_set_visible(false)
		return
	_set_visible(true)
	# The player node anchor rides the walk animation and coincides
	# with the cell canvas pos at rest — use it directly.
	position = manager.player.position + Vector2(0, -HEAD_LIFT)
	var value := clampi(int(ceil(manager.turn_time_left)), 0, 99)
	# A fresh turn (node just became visible) or the clock jumping
	# back up gets the slot-machine roll-in; ordinary ticks pop.
	var roll_in := not _was_visible or value > _last_value
	_apply_value(value, ROLL_IN_SECONDS if roll_in else POP_SECONDS,
		roll_in)
	_last_value = value
	_was_visible = true
	# Urgent pulse: digits swell and redden under URGENT_SECONDS.
	var urgent := manager.turn_time_left <= URGENT_SECONDS
	var pulse := 1.0 + 0.08 * sin(_time * 10.0) if urgent else 1.0
	for slot in _digits:
		var main := slot.main
		if urgent:
			main.modulate = Color(1.0,
				0.35 + 0.15 * sin(_time * 10.0), 0.35, 1.0)
		else:
			main.modulate = Color.WHITE
		if not slot.animating:
			slot.scale = Vector2.ONE * pulse

func _set_visible(on: bool) -> void:
	visible = on
	if not on:
		_was_visible = false
		_last_value = -1

## Splits `value` into tens/ones slots and pops whichever digit
## actually changed. Always two digits — values under 10 zero-pad
## ("09") so the display width never shifts as the clock drains.
func _apply_value(value: int, anim_seconds: float,
		scramble: bool) -> void:
	_digits[0].position = ONES_POS_2DIGIT - DIGIT_STEP
	_digits[1].position = ONES_POS_2DIGIT
	_digits[0].set_value(floori(value / 10.0), anim_seconds, scramble)
	_digits[1].set_value(value % 10, anim_seconds, scramble)

## One digit: shadow + main sprites, plus the two change animations.
## `value` is the settled digit (-1 = hidden); set_value() only
## re-triggers when the target actually changes. scramble=true runs
## the slot-machine roll; otherwise a scale-pop.
class DigitSlot:
	extends Node2D

	## Peak swell of the pop, as a scale multiplier offset.
	const POP_SCALE := 0.18
	## Texture swap cadence during a scramble roll.
	const SWAP_SECONDS := 0.07

	var textures: Array[Texture2D]
	var value := -2  # -2 = never set, -1 = hidden, 0-9 = shown digit
	var target := -1
	var pop_left := 0.0
	var pop_total := 0.0
	var roll_left := 0.0
	var swap_left := 0.0
	var main: Sprite2D
	var _shadow: Sprite2D

	func _init(tex: Array[Texture2D]) -> void:
		textures = tex
		_shadow = Sprite2D.new()
		_shadow.name = "Shadow"
		_shadow.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_shadow.modulate = Color(0, 0, 0, 0.6)
		_shadow.position = Vector2(2, 2)
		add_child(_shadow)
		main = Sprite2D.new()
		main.name = "Main"
		main.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		main.z_index = 1
		add_child(main)
		visible = false

	var animating: bool:
		get: return pop_left > 0.0 or roll_left > 0.0

	func set_value(digit: int, anim_seconds: float,
			scramble: bool) -> void:
		if digit == target:
			return
		target = digit
		if anim_seconds > 0.0 and digit >= 0:
			pop_left = 0.0
			visible = true
			if scramble:
				roll_left = anim_seconds
				swap_left = 0.0
				scale = Vector2.ONE
				rotation = 0.0
				_apply_random()
			else:
				pop_left = anim_seconds
				pop_total = anim_seconds
				roll_left = 0.0
				scale = Vector2.ONE
				rotation = 0.0
				_show(digit)
				value = digit
		else:
			_settle()

	func _process(delta: float) -> void:
		if roll_left > 0.0:
			_process_roll(delta)
		if pop_left > 0.0:
			_process_pop(delta)

	func _process_roll(delta: float) -> void:
		roll_left -= delta
		swap_left -= delta
		if swap_left <= 0.0:
			swap_left = SWAP_SECONDS
			_apply_random()
		if roll_left <= 0.0:
			_settle()

	func _process_pop(delta: float) -> void:
		pop_left -= delta
		if pop_total > 0.0:
			# sin(pi * t): 0 -> 1 -> 0 swell across the pop.
			var t := clampf(1.0 - pop_left / pop_total, 0.0, 1.0)
			scale = Vector2.ONE * (1.0 + POP_SCALE * sin(t * PI))
		if pop_left <= 0.0:
			_settle()

	func _apply_random() -> void:
		if textures.is_empty():
			return
		var d := randi() % textures.size()
		if d == target and textures.size() > 1:
			d = (d + 1) % textures.size()
		_show(d)
		rotation = randf_range(-0.12, 0.12)
		scale = Vector2.ONE * randf_range(0.92, 1.08)

	func _settle() -> void:
		pop_left = 0.0
		roll_left = 0.0
		rotation = 0.0
		scale = Vector2.ONE
		if target < 0:
			value = -1
			visible = false
			return
		_show(target)
		value = target

	func _show(digit: int) -> void:
		if digit < 0 or digit >= textures.size():
			return
		var tex := textures[digit]
		main.texture = tex
		_shadow.texture = tex
		visible = true
