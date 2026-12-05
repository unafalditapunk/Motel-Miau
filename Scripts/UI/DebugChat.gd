class_name DebugChat
extends CanvasLayer

## Minecraft-style chat/command line: Enter opens a single-line
## input above the bottom-left corner; "/" commands run immediately,
## anything else is echoed back as an unknown command. Normal Mode
## only — Build Mode, Creation Mode, FloorPanel, combat, transitions,
## and the other panels all own the keyboard while active.
##
## While open it blocks world interaction via DebugChat.any_open()
## (checked alongside AvatarPanel/DisciplinePanel).

signal chat_toggled(is_open: bool)

const TOGGLE_KEY := KEY_ENTER
const ALT_TOGGLE_KEY := KEY_KP_ENTER
const LAYER_INDEX := 70
const INPUT_WIDTH := 320.0

var chat_open := false:
	set(value):
		if chat_open == value:
			return
		chat_open = value
		if _root != null:
			_root.visible = value
		if value:
			_history.text = ""
			_line.text = ""
			_line.grab_focus()
		else:
			_line.release_focus()
		chat_toggled.emit(value)

var _root: Control
var _history: Label
var _line: LineEdit
var _controller: BlockPlacementController
## Tab-completion session: matches for the token being completed,
## the head (everything through the last space) they belong to,
## the current cycle index, and the last text WE applied — a
## differing input text means the user edited and restarts it.
var _tab_matches: Array[String] = []
var _tab_head := ""
var _tab_index := 0
var _tab_last := ""

func _ready() -> void:
	layer = LAYER_INDEX
	add_to_group(&"debug_chats")
	_build_ui()
	_root.visible = chat_open

## Tab is intercepted in _input (before the LineEdit/viewport can
## spend it on focus navigation) — Minecraft-style completion.
func _input(event: InputEvent) -> void:
	if not chat_open or not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo \
			or key_event.keycode != KEY_TAB:
		return
	_tab_complete(-1 if key_event.shift_pressed else 1)
	get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	if chat_open:
		# The LineEdit consumes printable keys itself; only Escape
		# reaches unhandled input while typing.
		if key_event.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()
		return
	if (key_event.keycode == TOGGLE_KEY or key_event.keycode == ALT_TOGGLE_KEY) \
			and _can_open():
		open()
		get_viewport().set_input_as_handled()

## True when nothing else owns the keyboard — same Normal-Mode rule
## as AvatarPanel/DisciplinePanel.
func _can_open() -> bool:
	if FloorEditor.any_active(get_tree()) or FloorPanel.any_open(get_tree()) \
			or TransitionOverlay.any_active(get_tree()) \
			or CombatManager.any_active(get_tree()) \
			or AvatarPanel.any_open(get_tree()) \
			or DisciplinePanel.any_open(get_tree()) \
			or InventoryPanel.any_open(get_tree()) \
			or CurrencyPanel.any_open(get_tree()):
		return false
	if _controller == null:
		_controller = get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	return _controller == null or not _controller.construction_mode

func open() -> void:
	chat_open = true

func close() -> void:
	chat_open = false

func toggle() -> void:
	chat_open = not chat_open

## True when any DebugChat in the tree has its input open.
static func any_open(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"debug_chats"):
		var chat := node as DebugChat
		if chat != null and chat.chat_open:
			return true
	return false

# ------------------------------------------------------------------
# Commands
# ------------------------------------------------------------------

func _on_text_submitted(text: String) -> void:
	var response := _run_command(text.strip_edges())
	_history.text = response
	_history.add_theme_color_override(&"font_color",
		Color(1.0, 0.55, 0.5) if response.begins_with("!") else PixelUi.TEXT_DIM)
	close()

func _run_command(text: String) -> String:
	if text.is_empty():
		return ""
	var parts := text.split(" ", false)
	var command := parts[0].to_lower()
	match command:
		"/help":
			return "Commands: /setlevel <1-5>, /summon <enemy>, /give <item> [count], /time [set <phase|hour>], /weather <clear|cloudy|rain|storm>, /clouds [on|off], /help"
		"/setlevel":
			return _cmd_setlevel(parts)
		"/summon":
			return _cmd_summon(parts)
		"/give":
			return _cmd_give(parts)
		"/time":
			return _cmd_time(parts)
		"/weather":
			return _cmd_weather(parts)
		"/clouds":
			return _cmd_clouds(parts)
		_:
			return "!Unknown command: %s" % text

func _cmd_setlevel(parts: Array) -> String:
	var progression := CharacterProgression.find(get_tree())
	if progression == null:
		return "!No character progression found."
	if parts.size() < 2 or not parts[1].is_valid_int():
		return "!Usage: /setlevel <level>"
	var requested := int(parts[1])
	progression.set_level(requested)
	return "Mutant Cursed level set to %d." % progression.level

func _cmd_summon(parts: Array) -> String:
	var what: String = parts[1].to_lower() if parts.size() > 1 else "slime"
	var enemy_id := _summon_enemy_id(what)
	if enemy_id == &"":
		return "!Usage: /summon %s" % _summon_usage()
	var manager := get_tree().get_first_node_in_group(&"combat_managers") as CombatManager
	if manager == null:
		return "!No combat manager found."
	return manager.summon_enemy_in_front(enemy_id)

## TEMPORARY developer tooling for manual inventory testing —
## grants catalog items into the session Inventory via
## Inventory.add_item (capacity/stack rules still apply). This is
## NOT a loot or pickup system; real acquisition replaces it.
func _cmd_give(parts: Array) -> String:
	var inv := Inventory.find(get_tree())
	if inv == null:
		return "!No inventory found."
	if parts.size() < 2 or not ItemCatalog.has(StringName(parts[1])):
		return "!Usage: /give <item> [count] — items: %s" % _give_usage()
	var count := 1
	if parts.size() > 2:
		if not parts[2].is_valid_int():
			return "!Count must be a whole number."
		count = int(parts[2])
	if count < 1:
		return "!Count must be at least 1."
	var item_id := StringName(parts[1])
	var res := inv.add_item(item_id, count)
	if not bool(res.get("ok", false)):
		return "!%s" % String(res.get("reason", "failed"))
	var added := int(res.get("added", 0))
	var item_name := ItemCatalog.display_name(item_id)
	if res.has("remaining"):
		return "Gave %d %s — inventory full, %d left over." % [
			added, item_name, int(res["remaining"])]
	return "Gave %d %s." % [added, item_name]

static func _give_usage() -> String:
	var names: Array[String] = []
	for id in ItemCatalog.ids():
		names.append(String(id))
	return ", ".join(names)

func _daynight() -> DayNightCycle:
	for node in get_tree().get_nodes_in_group(DayNightCycle.GROUP):
		var cycle := node as DayNightCycle
		if cycle != null and is_instance_valid(cycle):
			return cycle
	return null

static func _weather_name(weather: int) -> String:
	return ["clear", "cloudy", "rain", "storm"][clampi(weather, 0, 3)]

## Named phases for /time set — representative hours inside each
## phase() band.
const TIME_PHASES := {
	"midnight": 0.0, "dawn": 5.5, "day": 10.0, "noon": 12.0,
	"afternoon": 15.0, "dusk": 19.0, "night": 22.0,
}

func _cmd_time(parts: Array) -> String:
	var cycle := _daynight()
	if cycle == null:
		return "!No day/night cycle found."
	if parts.size() < 2:
		return _time_report(cycle)
	if parts[1].to_lower() != "set":
		return "!Usage: /time [set <phase|hour>]"
	if parts.size() < 3:
		return "!Usage: /time set <midnight|dawn|day|noon|afternoon|dusk|night|hour>"
	var arg: String = parts[2].to_lower()
	if TIME_PHASES.has(arg):
		cycle.set_time_hours(float(TIME_PHASES[arg]))
		return "Time set to %s." % arg
	if arg.is_valid_float():
		var hour: float = arg.to_float()
		if hour < 0.0 or hour >= 24.0:
			return "!Hour must be 0-24."
		cycle.set_time_hours(hour)
		return "Time set to %02d:%02d." % [int(hour), int(fmod(hour, 1.0) * 60.0)]
	return "!Unknown time '%s' — try midnight, dawn, day, noon, afternoon, dusk, night, or an hour 0-24." % parts[2]

func _time_report(cycle: DayNightCycle) -> String:
	var hour := int(cycle.time_hours)
	var minute := int(fmod(cycle.time_hours, 1.0) * 60.0)
	return "Time %02d:%02d (%s), weather: %s." % [
		hour, minute, cycle.phase(), _weather_name(cycle.weather)]

func _cmd_weather(parts: Array) -> String:
	var cycle := _daynight()
	if cycle == null:
		return "!No day/night cycle found."
	if parts.size() < 2:
		return "!Usage: /weather <clear|cloudy|rain|storm>"
	var names := ["clear", "cloudy", "rain", "storm"]
	var index := names.find(parts[1].to_lower())
	if index < 0:
		return "!Unknown weather '%s' — clear, cloudy, rain, or storm." % parts[1]
	cycle.set_weather(index)
	return "Weather set to %s." % names[index]

## /clouds [on|off] — toggles the drifting cloud-shadow light
## levels on RoomVisuals (bare /clouds flips the current state).
func _cmd_clouds(parts: Array) -> String:
	var world := get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld
	if world == null or world.visuals == null:
		return "!No room world found."
	var visuals := world.visuals
	if parts.size() > 1:
		match parts[1].to_lower():
			"on": visuals.clouds_enabled = true
			"off": visuals.clouds_enabled = false
			_: return "!Usage: /clouds [on|off]"
	else:
		visuals.clouds_enabled = not visuals.clouds_enabled
	# Force an immediate field refresh instead of waiting for the
	# next cloud tick.
	visuals.refresh_clouds()
	return "Cloud shadows %s." % ("on" if visuals.clouds_enabled else "off")

## Chat name -> EnemyCatalog id. Catalog ids pass through directly;
## "slime" and "baby_blue_slime" are aliases for the blue slime.
static func _summon_enemy_id(what: String) -> StringName:
	if what == "baby_blue_slime":
		return EnemyCatalog.SLIME
	var id := StringName(what)
	return id if EnemyCatalog.has(id) else &""

static func _summon_usage() -> String:
	return "|".join(_summon_names())

## Chat names for /summon completion and usage: "slime" and
## "baby_blue_slime" alias the blue slime, then every EnemyCatalog id.
static func _summon_names() -> Array[String]:
	var names: Array[String] = ["slime", "baby_blue_slime"]
	for id in EnemyCatalog.ids():
		var key := String(id)
		if key != "slime" and not names.has(key):
			names.append(key)
	return names

# ------------------------------------------------------------------
# Tab completion (Minecraft-style)
# ------------------------------------------------------------------

## direction +1 cycles forward, -1 (Shift+Tab) backward. A fresh
## token starts a new session; repeated Tabs on our own output
## cycle the matches. Command completions append a trailing space
## and end the session so the next Tab offers that command's args.
func _tab_complete(direction: int) -> void:
	var text := _line.text
	var fresh := _tab_matches.is_empty() or text != _tab_last
	if fresh:
		_start_tab_session(text)
	if _tab_matches.is_empty():
		return
	# A fresh session lands on the first match — only REPEATED Tabs
	# on our own output cycle forward/backward.
	if fresh:
		_tab_index = 0
	else:
		_tab_index = wrapi(_tab_index + direction, 0, _tab_matches.size())
	_apply_tab_match()

func _start_tab_session(text: String) -> void:
	_tab_matches.clear()
	_tab_index = 0
	_tab_last = ""
	var space := text.rfind(" ")
	var head := text.substr(0, space + 1) if space >= 0 else ""
	var token := text.substr(space + 1)
	_tab_matches = _completions(head, token)
	_tab_head = head

## Candidates for the token after `head`. head == "" completes the
## command itself; otherwise only single-argument commands offer
## completions ("/summon " -> enemy names, "/setlevel " -> levels).
func _completions(head: String, token: String) -> Array[String]:
	var out: Array[String] = []
	var lt := token.to_lower()
	if head == "":
		for cmd in ["/help", "/setlevel", "/summon", "/give", "/time", "/weather"]:
			if cmd.begins_with(lt):
				out.append(cmd)
		return out
	var head_parts := head.split(" ", false)
	if head_parts.is_empty():
		return out
	var depth := head_parts.size()
	# /time has a second argument level ("set <phase>"); every other
	# command only completes its first argument.
	if head_parts[0].to_lower() == "/time":
		if depth == 1:
			options_from(["set"], lt, out)
		elif depth == 2 and head_parts[1].to_lower() == "set":
			var phases: Array = TIME_PHASES.keys()
			phases.sort()
			options_from(phases, lt, out)
		return out
	# Only the first argument completes — deeper tokens get nothing.
	if depth != 1:
		return out
	var options: Array[String] = []
	match head_parts[0].to_lower():
		"/summon":
			options = _summon_names()
		"/setlevel":
			var max_level := int(AbilityCatalog.discipline_info(
				AbilityCatalog.MUTANT_CURSED).get("max_level", 5))
			for i in range(1, max_level + 1):
				options.append(str(i))
		"/give":
			for id in ItemCatalog.ids():
				options.append(String(id))
		"/weather":
			options = ["clear", "cloudy", "rain", "storm"]
	for opt in options:
		if opt.to_lower().begins_with(lt):
			out.append(opt)
	return out

func options_from(candidates: Array, lt: String, out: Array[String]) -> void:
	for opt in candidates:
		if String(opt).to_lower().begins_with(lt):
			out.append(String(opt))

func _apply_tab_match() -> void:
	if _tab_matches.is_empty():
		return
	var pick := _tab_matches[_tab_index]
	# Command names (head == "") get a trailing space and close the
	# session — the next Tab starts fresh on the command's arguments.
	if _tab_head == "":
		_line.text = pick + " "
		_tab_last = ""
	else:
		_tab_last = _tab_head + pick
		_line.text = _tab_last
	_line.caret_column = _line.text.length()

# ------------------------------------------------------------------
# UI (code-built, matching the other panels)
# ------------------------------------------------------------------

func _build_ui() -> void:
	# PanelContainer so the chat sits on the shared 9-patch chrome;
	# height grew 32 -> 40px to fit the wooden frame + padding.
	_root = PanelContainer.new()
	_root.name = "DebugChatRoot"
	_root.anchor_left = 0.0
	_root.anchor_right = 0.0
	_root.anchor_top = 1.0
	_root.anchor_bottom = 1.0
	_root.offset_left = 8.0
	_root.offset_top = -88.0
	# +8 width: the 9-patch content padding eats into the old 320px
	# input area, so the root grows to keep the LineEdit its size.
	_root.offset_right = 16.0 + INPUT_WIDTH
	_root.offset_bottom = -48.0
	var panel_style := PixelUi.panel_9patch_style(
		PixelUi.PANEL_9PATCH_MARGIN, 4.0)
	_root.add_theme_stylebox_override(&"panel", panel_style)
	PixelUi.nearest(_root)
	add_child(_root)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	_root.add_child(box)

	_history = Label.new()
	_history.custom_minimum_size = Vector2(0.0, 14.0)
	PixelUi.style_label(_history, PixelUi.TEXT_DIM, 9)
	_history.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_history)

	_line = LineEdit.new()
	_line.custom_minimum_size = Vector2(INPUT_WIDTH, 16.0)
	_line.placeholder_text = "Enter command..."
	_line.add_theme_color_override(&"font_color", PixelUi.TEXT_COLOR)
	_line.add_theme_color_override(&"font_placeholder_color", PixelUi.TEXT_DIM)
	PixelUi.apply_font(_line)
	_line.add_theme_stylebox_override(&"normal",
		PixelUi.make_panel_stylebox(Color(0.07, 0.07, 0.11, 0.9),
			Color(0.4, 0.38, 0.5, 0.9)))
	_line.add_theme_stylebox_override(&"focus",
		PixelUi.make_panel_stylebox(Color(0.09, 0.08, 0.15, 0.95),
			Color(0.85, 0.72, 0.45, 0.9)))
	PixelUi.nearest(_line)
	_line.text_submitted.connect(_on_text_submitted)
	box.add_child(_line)
