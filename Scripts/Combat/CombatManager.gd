class_name CombatManager
extends Node2D

## First playable encounter orchestrator. Bridges the real Player and
## a prototype CombatEnemy into a CombatSession/CombatActionResolver
## fight, drives the CombatUI, runs the deterministic enemy turn, and
## restores exploration when the encounter ends.
##
## Single-player prototype scope: no combat RPCs, no persistence, no
## generalized interaction framework. Multiplayer peers (mode != OFF)
## never spawn enemies and refuse to start encounters — the manager
## exists but stays inert on dedicated servers and clients.

const INTERACT_KEY := KEY_E
const INTERACT_RANGE := 2
const PLAYER_ID := &"player"
const ENEMY_ID := &"enemy"
const PLAYER_TEAM := &"players"
const ENEMY_TEAM := &"enemies"
const PLAYER_HP := 20
const MOVE_BUDGET := 4
## Player-only movement cap (cells per turn). Enemies keep MOVE_BUDGET
## as their catalog default.
const PLAYER_MOVE_BUDGET := 3
## Minimum separation gain (cells) required for a hit-and-run
## retreat — smaller shuffles waste the next turn's approach.
const KITE_MIN_GAIN := 2
## Seconds the player has per turn before the turn auto-ends.
## Displayed by the hourglass UI; -1 = no active countdown.
const TURN_TIME_SECONDS := 15.0
## Flat time cost per accepted non-movement player action (seconds).
## Phase 1 of the Combat Time System; later phases plug per-ability
## `time_cost` catalog values through action_time_cost() without
## touching the gating logic.
const ACTION_TIME := 1.0
## Seconds per grid cell traversed by a movement action (phase 2).
## A move's total cost is its validated path length times this.
const MOVE_TIME_PER_CELL := 1.0
## Move-mode cell markers (Assets/Sprites/Combat/Tiles). Purely
## cosmetic — they never feed back into combat rules.
const WALKABLE_TILE_PATH := "res://Assets/Sprites/Combat/Tiles/valid_walkable_cell_tile.png"
const PATH_TILE_PATH := "res://Assets/Sprites/Combat/Tiles/preview_walkable_path_cell_tile.png"
## Ability-targeting cell tiles: enemy_target marks every VALID target
## of the armed attack ability (in range + LOS), ally_target marks the
## player's own cell for self/no-range abilities like Drowsiness.
const ENEMY_TARGET_TILE_PATH := "res://Assets/Sprites/Combat/Tiles/enemy_target_cell_tile.png"
const ALLY_TARGET_TILE_PATH := "res://Assets/Sprites/Combat/Tiles/ally_target_cell_tile.png"
## Walkable-cell markers shown for the ENEMY under the cursor — the
## foe-side mirror of the player's own-cell hover.
const ENEMY_PATH_TILE_PATH := "res://Assets/Sprites/Combat/Tiles/enemy_preview_walkable_path_cell_tile.png"
## Skill preview: hovering a hotbar slot (or the armed ability)
## lays this tile on every in-range cell plus the enemy tile on
## genuinely valid targets.
const SKILL_PREVIEW_TILE_PATH := "res://Assets/Sprites/Combat/Tiles/skill_preview_cell_tile.png"
## Chebyshev distance from the hovered cell to an enemy that still
## counts as "hovering the enemy" — sprites are ~2 cells tall, so the
## cursor can sit a cell or two above the foe's logical cell.
## Delay before the prototype enemy acts, so the player can read the
## turn change. Tests raise this and drive enemy_take_turn() directly.
var enemy_turn_delay := 0.45
## Ambient wander tuning (prototype enemy only — spawn_prototype_enemy
## enables it; spawn_enemy_at fixtures stay deterministic). The slime
## hops to a random standable cell a few steps away every couple of
## seconds while no encounter is active.
const WANDER_MIN_DELAY := 2.5
const WANDER_MAX_DELAY := 5.0
const WANDER_RADIUS := 6
const WANDER_PLAYER_CLEARANCE := 2
const WANDER_BUDGET := 6
const WANDER_MAX_STEP := 1.0
## Ambient hops slide slower than combat steps (0.12s/cell) so the
## enemy reads as idling around the room instead of rushing.
const WANDER_STEP_SECONDS := 0.22
## Build-mode shove: path budget for relocating a foe standing on a
## freshly placed block — wider than a wander hop since the foe may
## be ringed by other enemies.
const SHOVE_BUDGET := 10

## Day/night + weather gameplay scales read the DayNightCycle group
## per use; null in bare fixtures means "no cycle" = neutral scales.
func _daynight_cycle() -> DayNightCycle:
	var tree := get_tree()
	if tree == null:
		return null
	for node in tree.get_nodes_in_group(DayNightCycle.GROUP):
		var cycle := node as DayNightCycle
		if cycle != null and is_instance_valid(cycle):
			return cycle
	return null

## Day/night + weather gameplay scales. Neutral (1.0) when no cycle
## exists — bare combat fixtures stay deterministic.
func _enemy_hp_scale() -> float:
	var cycle := _daynight_cycle()
	return cycle.enemy_hp_scale() if cycle != null else 1.0

func _enemy_damage_scale() -> float:
	var cycle := _daynight_cycle()
	return cycle.enemy_damage_scale() if cycle != null else 1.0

func _spawn_interval_scale() -> float:
	var cycle := _daynight_cycle()
	return cycle.spawn_interval_scale() if cycle != null else 1.0
## Administration Mode spawn director: every SPAWN_INTERVAL seconds
## each configured room picks AT MOST ONE under-filled
## FloorRoomSpec.enemy_spawns entry (random when several qualify)
## and queues one spawn for it — a room seeds gradually with a mix
## of types, never all variants on the same wave. Single-player
## only; keeps running during encounters (new foes wait for the
## next fight — they never join the live session).
const SPAWN_INTERVAL := 12.0
var _spawn_countdown := SPAWN_INTERVAL
## Player's room on the previous frame — hostile-room auto-start
## fires on the transition into a hostile spec.
var _last_player_room: Room = null
## Room entered but not yet evaluated: player.room flips to the
## destination BEFORE the transition slide finishes, so the entry
## check may have to wait a frame for the encounter guards (mid-move,
## modal). While set, _update_hostile_trigger retries each frame;
## once the check resolves (battle started, or the room proved
## peaceful/empty) it clears and the visit is protected — enemies
## spawning mid-visit never auto-aggro. Re-entering sets it again.
var _hostile_pending_room: Room = null

var player: Player
## Every spawned enemy node, in spawn order. `enemy` below stays as
## the first live entry for legacy single-enemy callers/tests.
var enemies: Array[CombatEnemy] = []
var enemy: CombatEnemy
## Persistent character progression (CharacterProgression node).
## Null in tests/fixtures — the player then fights with an empty
## skillset (basic attack only), exactly like pre-discipline builds.
var character_progression: CharacterProgression
var session: CombatSession
var resolver: CombatActionResolver
var combat_grid: CombatGrid
var ui: CombatUI
var highlights: CombatHighlights
var countdown: TurnCountdown
## Procedural combat effects (slashes, impacts, float texts, lunges).
var vfx: CombatVfx
## Victory-chest loot window — opens on E over a held chest.
var loot_panel: ChestLootPanel
var _camera: WorldCamera
## Ability id whose damage is resolving right now — set just before
## resolver.use_ability so _on_attack_resolved can tint the generic
## impact instead of double-playing a melee slash.
var _pending_ability_fx := &""
## Player HP snapshot for Hope heal detection on turn changes.
var _prev_player_hp := -1
var _hit_stop_armed := false
## Consecutive-hit escalation: target combatant id -> {n, t}.
## Hits inside HIT_STREAK_WINDOW_MS ramp number size + shake.
var _hit_streaks := {}
var _hurt_layer: CanvasLayer
var _hurt_material: ShaderMaterial
var _hurt_tween: Tween = null

var _player_combatant: Combatant
var _enemy_combatant: Combatant
## Seconds left on the player's turn clock (CombatManager.
## TURN_TIME_SECONDS per player turn; frozen during enemy turns,
## -1 outside combat). The hourglass UI reads this every frame.
var turn_time_left := -1.0
## Increments every time the player's turn ends (End Turn button,
## Space, timer expiry, ends_turn abilities) — the UI plays the
## hourglass reset animation once per increment.
var turn_reset_count := 0
## All enemy-team Combatants registered this encounter, in spawn
## order (parallel to _combat_enemies).
var _foe_combatants: Array[Combatant] = []
## Enemy nodes pulled into the ACTIVE encounter (same room as the
## player at start). Teardown frees exactly these — enemies in other
## rooms keep wandering.
var _combat_enemies: Array[CombatEnemy] = []
var _enemy_thinking := false
var _floor_manager: FloorManager
var _floor_hooked := false
## World-cell path (incl. origin) computed just before resolver.move;
## _on_combatant_moved consumes it to drive the player's walk
## animation instead of a place_at teleport. Empty = no anim pending.
var _pending_player_path: Array[Vector2i] = []
## Room the active encounter belongs to; teardown only re-syncs the
## player visual when they never left it (floor switches re-place
## the player themselves).
var _combat_room: Room
## Edge detector for the walk animation: the UI disables its buttons
## while player_visual_busy() is true, but no session signal fires
## when the path drains — refresh on the busy->idle transition.
var _player_anim_was_busy := false
## Change signature for the hover-driven move markers/path preview —
## set_markers/set_preview rebuild sprites, so _update_move_hover
## early-outs while nothing visible changed.
var _hover_sig := ""
var _walkable_tile: Texture2D
var _path_tile: Texture2D
var _enemy_target_tile: Texture2D
var _ally_target_tile: Texture2D
var _enemy_path_tile: Texture2D
var _skill_preview_tile: Texture2D
## Ambient wander state. wander_enabled is only set by
## spawn_prototype_enemy (the real game path) so test fixtures that
## call spawn_enemy_at directly never move on their own.
var wander_enabled := false
## Per-room CombatGrid cache shared by wander pathing, spawn-cell
## picks, and spawn validation (all read-only queries over the same
## BlockLayer+Room). Keyed by Room instance id; cleared on floor
## switch.
var _room_grids := {}
## Shared hop timer: when it expires ONE eligible enemy takes a step.
var _wander_cooldown := 0.0
## Director spawns queued by _spawn_wave, drained ONE per frame by
## _update_enemy_spawns so a multi-room/multi-entry wave doesn't
## stack every spawn's cost (cell scan, first-use work) into the
## trigger frame. Entries are {room, enemy_id, cap} — room validity
## and the configured cap are re-checked when the entry pops.
var _pending_spawns: Array = []
## Room instance id -> Array[CombatEnemy] bucket cache backing
## _enemies_in_room. Rebuilt only when _room_foes_dirty flips (spawn,
## prune, teardown, floor switch); death_pending is still filtered
## per call so mid-animation deaths need no invalidation.
var _room_foes_cache := {}
var _room_foes_dirty := true
## Bumped whenever a live enemy's logical cell, membership, or
## death state can change (spawn, prune, wander-hop commit, combat
## move/defeat, teardown, floor switch). Keys the _nearest_foe
## cache so the per-frame prompt scan is a few int compares.
var _enemy_layout_version := 0
var _nearest_foe: CombatEnemy = null
var _nearest_foe_version := -1
var _nearest_foe_room_id := 0
var _nearest_foe_cell := Vector2i.ZERO
## Bumped on enemy-team combatant moves/defeats; keys the cached
## foe_sig string inside _update_move_hover_at so the per-frame
## hover signature doesn't rebuild it while nothing moved.
var _layout_version := 0
var _foe_sig := ""
var _foe_sig_version := -1
## Post-victory loot chest (world space, child of vfx). Lives until
## the player presses E on it or a floor switch clears it — it is
## NOT part of the combat session, so it survives teardown.
var _victory_chest: VictoryChest = null
## Room the chest dropped in — leaving it despawns the chest.
var _victory_chest_room: Room = null
## World cell the chest sits on — feeds the INTERACT_RANGE check.
var _victory_chest_cell := Vector2i.ZERO
## Foes still playing their death clip when the encounter ended —
## the chest drop waits until every one has freed itself.
var _chest_wait_foes: Array = []
## Room the pending drop belongs to — leaving it cancels the wait.
var _chest_wait_room: Room = null
## Loot rolled by kills during the live encounter, waiting for the
## end state: victory packs it into the chest, any other end grants
## it directly so earned drops are never lost.
var _pending_loot := {}
## Loot held while the chest drop waits on death clips — leaving
## the room cancels the wait AND the loot with it.
var _chest_wait_loot := {}
## Live-enemy roster — in-memory persistence across floor switches.
## floor_id -> {"floor_ref": Floor, "rooms": {room_coords -> {
##   "enemies": [record]          # living foes only
## }}} where record = {instance_id, enemy_id, local, elevation,
## facing}. Restored foes count toward their spec's live-population
## cap like any other node, so the director tops a room back up to
## enemy_spawns counts after kills or floor switches. The &"" key
## covers fixtures with no FloorManager. No disk persistence —
## Phase 1 only.
var _enemy_roster := {}
var _next_enemy_instance_id := 1

func _ready() -> void:
	add_to_group(&"combat_managers")
	ui = CombatUI.new()
	ui.name = "CombatUI"
	add_child(ui)
	ui.bind(self)
	highlights = CombatHighlights.new()
	highlights.name = "CombatHighlights"
	# z_index clamps at ±4096; entities depth-sort into the same
	# range, so top-of-range plus later tree order keeps the tints
	# above sprites. Translucent fills keep the scene visible.
	highlights.z_index = 4096
	add_child(highlights)
	_walkable_tile = _load_tile(WALKABLE_TILE_PATH)
	_path_tile = _load_tile(PATH_TILE_PATH)
	_enemy_target_tile = _load_tile(ENEMY_TARGET_TILE_PATH)
	_ally_target_tile = _load_tile(ALLY_TARGET_TILE_PATH)
	_enemy_path_tile = _load_tile(ENEMY_PATH_TILE_PATH)
	_skill_preview_tile = _load_tile(SKILL_PREVIEW_TILE_PATH)
	vfx = CombatVfx.new()
	vfx.name = "CombatVfx"
	add_child(vfx)
	# Player-hurt vignette: screen-space red edge pulse on layer 4 —
	# above the world canvas (0), below CombatUI (5) and every panel
	# layer, so UI stays untouched.
	_hurt_layer = CanvasLayer.new()
	_hurt_layer.name = "HurtFlash"
	_hurt_layer.layer = 4
	add_child(_hurt_layer)
	var hurt_rect := ColorRect.new()
	hurt_rect.name = "Grade"
	hurt_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	hurt_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hurt_material = ShaderMaterial.new()
	_hurt_material.shader = preload("res://Shaders/HurtFlash.gdshader")
	hurt_rect.material = _hurt_material
	_hurt_layer.add_child(hurt_rect)
	loot_panel = ChestLootPanel.new()
	loot_panel.name = "ChestLootPanel"
	add_child(loot_panel)
	loot_panel.bind(self)
	countdown = TurnCountdown.new()
	countdown.name = "TurnCountdown"
	countdown.manager = self
	add_child(countdown)

static func _load_tile(path: String) -> Texture2D:
	# exists() guard: load() logs an engine error per missing file.
	if not ResourceLoader.exists(path):
		push_warning("CombatManager: missing combat tile '%s'." % path)
		return null
	return load(path) as Texture2D

func bind_player(p: Player) -> void:
	player = p
	_ensure_floor_hook()

## The floor_switched hook needs the SceneTree, which isn't available
## when bind_player runs before the node enters the tree (tests add
## the manager during SceneTree._initialize). Retry from _process.
func _ensure_floor_hook() -> void:
	if _floor_hooked or not is_inside_tree():
		return
	_floor_hooked = true
	_floor_manager = get_tree().get_first_node_in_group(&"floor_managers") as FloorManager
	if _floor_manager != null \
			and not _floor_manager.floor_switched.is_connected(_on_floor_switched):
		_floor_manager.floor_switched.connect(_on_floor_switched)

static func find_manager(tree: SceneTree) -> CombatManager:
	if tree == null:
		return null
	for node in tree.get_nodes_in_group(&"combat_managers"):
		var manager := node as CombatManager
		if manager != null:
			return manager
	return null

## True while any encounter is ACTIVE. Player movement, building
## input, and modal panels check this to lock down exploration.
static func any_active(tree: SceneTree) -> bool:
	if tree == null:
		return false
	for node in tree.get_nodes_in_group(&"combat_managers"):
		var manager := node as CombatManager
		if manager != null and manager.session != null \
				and manager.session.state == CombatSession.State.ACTIVE:
			return true
	return false

func _process(delta: float) -> void:
	_ensure_floor_hook()
	_prune_enemies()
	_update_prompt()
	_update_move_hover()
	_update_wander(delta)
	_update_enemy_spawns(delta)
	_update_chest_drop_wait()
	_update_victory_chest_room()
	_update_hostile_trigger()
	_update_enemy_room_visuals()
	_tick_turn_timer(delta)
	var busy := player_visual_busy()
	if _player_anim_was_busy and not busy and ui != null \
			and session != null and session.state == CombatSession.State.ACTIVE:
		ui.refresh()
	_player_anim_was_busy = busy

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed:
		return
	if key_event.physical_keycode == INTERACT_KEY \
			or key_event.keycode == INTERACT_KEY:
		if key_event.echo:
			return
		# The loot window owns E/Esc while it's up — leave the event
		# unhandled so ChestLootPanel._unhandled_input sees it.
		if ChestLootPanel.any_open(get_tree()):
			return
		# Closest valid interactable wins — a held victory chest
		# competes with the enemy on the same range rules, so E
		# always triggers whatever the prompt is showing.
		var chest_d := _chest_interact_distance()
		var foe_d := _foe_interact_distance()
		if chest_d >= 0 and (foe_d < 0 or chest_d <= foe_d):
			if _victory_chest.is_held():
				# Held chest opens the loot window instead of the
				# old instant collect — taking is per-stack or E.
				if not ChestLootPanel.any_open(get_tree()):
					loot_panel.open_for(_victory_chest)
			else:
				_victory_chest.press_e()
			get_viewport().set_input_as_handled()
			return
		if foe_d >= 0 and try_interact():
			get_viewport().set_input_as_handled()
		return
	var keycode := key_event.physical_keycode
	if keycode == KEY_NONE:
		keycode = key_event.keycode
	var direction := _combat_step_direction(keycode)
	if direction == Vector2i.ZERO:
		return
	if session == null or session.state != CombatSession.State.ACTIVE:
		return
	get_viewport().set_input_as_handled()
	# WASD/arrows step one cardinal cell through the normal action
	# path — same 1s + 1-cell cost as a click-move, refused free when
	# the clock/allowance can't cover it. Held-key echoes repeat the
	# request; player_visual_busy gates overlap so a step only fires
	# once the previous walk animation has drained.
	if player_turn_active() and not player_visual_busy() \
			and _player_combatant != null:
		player_move_to(_player_combatant.cell + direction)

## WASD/arrows -> cardinal cell step for combat movement. Mirrors
## Player._direction_from_key (grid-space cardinals, not screen
## directions); kept local so combat input stays self-contained.
static func _combat_step_direction(keycode: Key) -> Vector2i:
	match keycode:
		KEY_W, KEY_UP:
			return Vector2i(0, -1)
		KEY_S, KEY_DOWN:
			return Vector2i(0, 1)
		KEY_D, KEY_RIGHT:
			return Vector2i(1, 0)
		KEY_A, KEY_LEFT:
			return Vector2i(-1, 0)
	return Vector2i.ZERO

# ------------------------------------------------------------------
# Interaction (E — Enfrentar)
# ------------------------------------------------------------------

## Chebyshev distance to the victory chest when it's a valid E
## target, or -1. Mirrors the enemy interact gates: held state, no
## live session, player not mid-walk, no modal, within
## INTERACT_RANGE — so the chest's E behaves exactly like a foe's.
func _chest_interact_distance() -> int:
	if _victory_chest == null or not is_instance_valid(_victory_chest) \
			or not _victory_chest.is_held() \
			or ChestLootPanel.any_open(get_tree()):
		return -1
	if session != null or player == null or not is_instance_valid(player) \
			or player.room == null or player._is_moving \
			or _blocking_modal():
		return -1
	var dist := CombatGrid.get_distance(_player_world_cell(),
		_victory_chest_cell)
	return dist if dist <= INTERACT_RANGE else -1

## Chebyshev distance to the nearest foe when it's a valid E target,
## or -1 — _can_interact supplies every gate except the distance
## itself, which is always inside INTERACT_RANGE when it passes.
func _foe_interact_distance() -> int:
	var foe := _nearest_enemy_in_room()
	if foe == null or not _can_interact():
		return -1
	return CombatGrid.get_distance(_player_world_cell(), foe.world_cell)

func _update_prompt() -> void:
	if ui == null:
		return
	# When both a chest and an enemy are valid E targets, the
	# CLOSEST one owns the prompt (ties go to the chest).
	var chest_d := _chest_interact_distance()
	var foe := _nearest_enemy_in_room()
	var foe_d := _foe_interact_distance()
	if chest_d >= 0 and (foe_d < 0 or chest_d <= foe_d):
		var chest_pos := get_viewport().get_canvas_transform() \
			* _victory_chest.prompt_anchor()
		ui.set_prompt(chest_pos, true)
		return
	if foe_d >= 0 and foe != null:
		var screen_pos := get_viewport().get_canvas_transform() * foe.global_position
		ui.set_prompt(screen_pos, true)
	else:
		ui.set_prompt(Vector2.ZERO, false)

## Drops enemy refs whose node is gone or queued for deletion. Tests
## and floor teardown can free CombatEnemy nodes directly; stale
## entries would corrupt spawn-order ids, enemy counts, and the
## legacy `enemy` ref. Queued nodes still pass is_instance_valid
## within the same frame, so the flag check matters.
func _prune_enemies() -> void:
	var kept: Array[CombatEnemy] = []
	var dropped := false
	for foe in enemies:
		if foe == null or not is_instance_valid(foe) \
				or foe.is_queued_for_deletion():
			dropped = true
			continue
		if foe.room == null or not is_instance_valid(foe.room) \
				or foe.room.is_queued_for_deletion():
			# The room was deleted under the foe (admin remove_room,
			# floor materialization) — the enemy despawns WITH its
			# room, so its roster record goes too. Queued-for-deletion
			# foes (floor switch, teardown) keep their records: they
			# are still living enemies awaiting roster restore.
			_roster_remove(foe)
			dropped = true
			continue
		kept.append(foe)
	if dropped:
		enemies = kept
		_mark_enemies_dirty()
		_refresh_enemy_ref()

## Any change to the live enemy set or a foe's logical state bumps
## both layout caches: the room buckets behind _enemies_in_room and
## the _nearest_foe memo used by the per-frame interact prompt.
func _mark_enemies_dirty() -> void:
	_room_foes_dirty = true
	_enemy_layout_version += 1

## Live (not death-animating) enemy nodes sharing the player's room,
## in spawn order (stable foe ids: enemy, enemy_2, ...). Served from
## the per-room bucket cache — rebuilt only after _mark_enemies_dirty
## — with the same validity/death_pending filters applied per call.
func _enemies_in_room(room: Room) -> Array[CombatEnemy]:
	_prune_enemies()
	if room == null:
		return []
	if _room_foes_dirty:
		_room_foes_cache.clear()
		for foe in enemies:
			if foe == null or not is_instance_valid(foe) \
					or foe.is_queued_for_deletion() or foe.room == null:
				continue
			var key := foe.room.get_instance_id()
			if not _room_foes_cache.has(key):
				_room_foes_cache[key] = []
			(_room_foes_cache[key] as Array).append(foe)
		_room_foes_dirty = false
	var bucket: Array = _room_foes_cache.get(room.get_instance_id(), [])
	var result: Array[CombatEnemy] = []
	for foe in bucket:
		if foe == null or not is_instance_valid(foe) or foe.death_pending \
				or foe.is_queued_for_deletion():
			continue
		result.append(foe)
	return result

## Nearest live enemy in the player's room, or null. Distance is
## NOT filtered here — _can_interact applies INTERACT_RANGE. The
## result is memoized on (layout version, player room, player cell):
## enemy membership/cells only change through _mark_enemies_dirty,
## and the player's cell is part of the key, so a hit is exact.
func _nearest_enemy_in_room() -> CombatEnemy:
	if player == null or not is_instance_valid(player) or player.room == null:
		_nearest_foe = null
		_nearest_foe_version = -1
		return null
	var room_id := player.room.get_instance_id()
	var pcell := _player_world_cell()
	if _nearest_foe_version == _enemy_layout_version \
			and _nearest_foe_room_id == room_id \
			and _nearest_foe_cell == pcell:
		var cached := _nearest_foe
		if cached == null:
			return null
		if is_instance_valid(cached) and not cached.is_queued_for_deletion():
			return cached
	var best: CombatEnemy = null
	var best_dist := 1 << 30
	for foe in _enemies_in_room(player.room):
		var dist := CombatGrid.get_distance(pcell, foe.world_cell)
		if dist < best_dist:
			best_dist = dist
			best = foe
	_nearest_foe = best
	_nearest_foe_version = _enemy_layout_version
	_nearest_foe_room_id = room_id
	_nearest_foe_cell = pcell
	return best

## Base encounter guards shared by E-interact and hostile-room
## auto-start: no live session, a bound player with a room, and no
## multiplayer/modal blocker. Says nothing about foes or range.
func _encounter_ready() -> bool:
	if session != null:
		return false
	if player == null or not is_instance_valid(player) or player.room == null:
		return false
	return _mp_allows_combat() and not _modal_open()

## Hostile auto-start guards: identical to _encounter_ready except
## Build Mode doesn't block — walking into a hostile room mid-build
## still aggros. Once combat starts, any_active locks the placement
## controller anyway, so building input can't fight the fight.
func _hostile_encounter_ready() -> bool:
	if session != null:
		return false
	if player == null or not is_instance_valid(player) or player.room == null:
		return false
	return _mp_allows_combat() and not _blocking_modal()

func _can_interact() -> bool:
	var foe := _nearest_enemy_in_room()
	if foe == null:
		return false
	# Cheap range gate first: the encounter/modal guards cost group
	# lookups every call, so only pay them while a foe is actually
	# in reach (the prompt hides anyway past INTERACT_RANGE).
	if CombatGrid.get_distance(_player_world_cell(), foe.world_cell) \
			> INTERACT_RANGE:
		return false
	if not _encounter_ready():
		return false
	if player._is_moving:
		return false
	return true

## Real modal blockers: panels, chat, editors, overlays. Build Mode
## (BlockPlacementController.construction_mode) is NOT one — it's a
## tool toggle the player can walk around in, so hostile-room
## auto-start ignores it (see _hostile_encounter_ready).
func _blocking_modal() -> bool:
	var tree := get_tree()
	return FloorPanel.any_open(tree) or AvatarPanel.any_open(tree) \
			or DisciplinePanel.any_open(tree) or InventoryPanel.any_open(tree) \
			or CurrencyPanel.any_open(tree) or ChestLootPanel.any_open(tree) \
			or DebugChat.any_open(tree) \
			or FloorEditor.any_active(tree) or TransitionOverlay.any_active(tree)

func _modal_open() -> bool:
	if _blocking_modal():
		return true
	var controller := get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	return controller != null and controller.construction_mode

func _mp_allows_combat() -> bool:
	var mm := get_tree().get_first_node_in_group(&"multiplayer_manager") as MultiplayerManager
	return mm == null or mm.mode == MultiplayerManager.Mode.OFF

## Attempts to start the encounter. Returns false (no side effects)
## when out of range, mid-motion, in a modal, in multiplayer, or when
## a session is already running — repeated E presses can't duplicate.
func try_interact() -> bool:
	if not _can_interact():
		return false
	return start_encounter()

func start_encounter() -> bool:
	if not _can_interact():
		return false
	return _begin_encounter(player.room)

## Hostile-room auto-start: identical guards to start_encounter minus
## the foe-proximity check — the fight begins wherever the player
## stepped into a hostile room. Returns false (no side effects) while
## a session is live, in multiplayer, in a modal, or mid player move.
func start_hostile_encounter() -> bool:
	if player == null or not is_instance_valid(player):
		return false
	if not _hostile_encounter_ready() or player._is_moving:
		return false
	return _begin_encounter(player.room)

## Shared encounter setup: pulls every live enemy in the player's
## room into a new CombatSession. Callers own the gating.
func _begin_encounter(room: Room) -> bool:
	if room == null or player.block_layer == null or room.grid == null:
		return false

	# Every live enemy sharing the player's room joins the fight.
	var foes := _enemies_in_room(room)
	if foes.is_empty():
		return false
	_combat_enemies = foes
	combat_grid = CombatGrid.new()
	combat_grid.setup(player.block_layer, room)
	# Administration Mode marks: relocate both combatants onto random
	# marked cells BEFORE the combatants capture their start cells.
	_apply_battle_start_cells(room)
	# Stacked roster restores or edge-case marks can still leave two
	# combatants sharing a cell — add_combatant would reject the
	# second, so dedupe before registration.
	_dedupe_battle_start_cells(room)
	# Battle intro: all sprites drop onto their start cells.
	if vfx != null:
		vfx.play_drop_in(player)
		for foe in foes:
			vfx.play_drop_in(foe)
	session = CombatSession.new()
	session.setup(combat_grid)
	_player_combatant = Combatant.new(PLAYER_ID, "You", PLAYER_TEAM,
		_player_world_cell(), PLAYER_HP, player.elevation,
		player.height_units, PLAYER_MOVE_BUDGET, player.max_step_height)
	# Per-encounter skillset: equipped ∩ unlocked, temp effects die
	# with the combatant on teardown.
	_player_combatant.skillset = CombatSkillset.from_progression(
		character_progression)
	# One Combatant per enemy, in spawn order: the first keeps the
	# legacy &"enemy" id, the rest get &"enemy_2", &"enemy_3"...
	# Registration happens after the player's (see below) so turn
	# order stays player-first, then foes in spawn order.
	_enemy_combatant = null
	_foe_combatants.clear()
	for i in foes.size():
		var foe := foes[i]
		var foe_id: StringName = ENEMY_ID if i == 0 \
			else StringName("enemy_%d" % (i + 1))
		foe.combatant_id = foe_id
		var foe_def := EnemyCatalog.def(_foe_catalog_id(foe))
		var foe_combatant := Combatant.new(foe_id, foe.display_name,
			ENEMY_TEAM, foe.world_cell,
			int(round(float(foe.max_hp) * _enemy_hp_scale())), foe.elevation,
			foe.height_units,
			int(foe_def.get("move_budget", MOVE_BUDGET)), 1.0)
		foe_combatant.damage_mult = _enemy_damage_scale()
		if i == 0:
			_enemy_combatant = foe_combatant
		_foe_combatants.append(foe_combatant)
	# Signals connect before start(): start() emits the opening
	# turn_changed, and the UI must see it.
	session.turn_changed.connect(_on_turn_changed)
	session.combatant_moved.connect(_on_combatant_moved)
	session.attack_resolved.connect(_on_attack_resolved)
	session.combatant_defeated.connect(_on_combatant_defeated)
	session.encounter_ended.connect(_on_encounter_ended)
	# Player registers first: registration order is turn order, so the
	# player always opens the fight.
	_prev_player_hp = _player_combatant.hp
	var registered := session.add_combatant(_player_combatant)
	for foe_combatant in _foe_combatants:
		registered = session.add_combatant(foe_combatant) and registered
	if not registered or not session.start():
		_teardown_session()
		return false
	resolver = CombatActionResolver.new()
	resolver.setup(session)
	_combat_room = room
	# CombatHighlights._draw early-returns without a grid.
	highlights.grid = room.grid
	ui.begin()
	_combat_camera_zoom()
	# A triggered battle suspends Build Mode: hostile rooms can aggro
	# while construction_mode is on, and the fight must own input
	# outright. Mode re-entry stays blocked for the whole encounter
	# via any_active() checks in every panel/controller.
	var controller := get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	if controller != null:
		controller.construction_mode = false
	return true

# ------------------------------------------------------------------
# Session events
# ------------------------------------------------------------------

func _on_turn_changed(combatant: Combatant, _round: int) -> void:
	# Hope (Hope) heals on the player's turn cadence inside
	# CombatSession._advance_turn — detect the HP jump here and show
	# the green flourish at the player.
	if _player_combatant != null and _prev_player_hp >= 0 \
			and _player_combatant.hp > _prev_player_hp and vfx != null:
		vfx.spawn_heal_number(_cell_canvas_pos(_player_combatant.cell),
			_player_combatant.hp - _prev_player_hp)
	_prev_player_hp = _player_combatant.hp if _player_combatant != null else -1
	if combatant != null and combatant.id == PLAYER_ID \
			and session != null and session.state == CombatSession.State.ACTIVE:
		turn_time_left = TURN_TIME_SECONDS
	if ui != null:
		ui.refresh()
	if combatant != null and combatant.team == ENEMY_TEAM \
			and session != null and session.state == CombatSession.State.ACTIVE:
		_schedule_enemy_turn(combatant.id)

func _on_combatant_moved(combatant: Combatant, from: Vector2i,
		to: Vector2i, _cost: int) -> void:
	# A battle-intro drop tween still falling would fight the walk —
	# kill it so the move animation owns the position.
	if vfx != null:
		var moved_node := _combatant_node(combatant.id)
		vfx.cancel_drop(moved_node)
		vfx.cancel_flinch(moved_node)
	if combatant.id == PLAYER_ID and player != null and player.room != null:
		if _pending_player_path.size() > 1:
			# resolver.move already committed the logical destination;
			# walk the sprite through the validated path cell by cell.
			var steps: Array = []
			for i in range(1, _pending_player_path.size()):
				var w: Vector2i = _pending_player_path[i]
				steps.append({
					"cell": w - player.room.cell_origin,
					"elev": combat_grid.stand_elevation_at(w) if combat_grid != null else 0.0,
				})
			player.start_combat_path(steps)
			_pending_player_path = []
		else:
			# No path (teleport-style moves, tests): snap as before.
			player.place_at(to - player.room.cell_origin, combatant.elevation)
	elif combatant.team == ENEMY_TEAM:
		var node := _combatant_node(combatant.id)
		if node is CombatEnemy:
			var foe := node as CombatEnemy
			var path := _path_between(combatant, from, to)
			if path.size() > 1:
				foe.animate_to_path(path)
			else:
				foe.place_at_world(to, combatant.elevation)
			# animate_to_path/place_at_world commit world_cell
			# immediately — invalidate the per-frame caches (the
			# combatant cell moved too, so the hover foe_sig as well).
			_mark_enemies_dirty()
			_layout_version += 1
			_roster_sync(foe)
	if ui != null:
		ui.refresh()

func _on_attack_resolved(actor: Combatant, target: Combatant,
		damage: int, target_hp: int) -> void:
	if ui != null:
		ui.set_status("%s hits %s for %d (%d left)" % [
			actor.display_name, target.display_name, damage, target_hp])
		ui.refresh()
	# Cosmetic clips only — the session already committed the result.
	# The enemy queues them behind any in-flight walk slide; the
	# player plays its authored action clips (avatars without them
	# no-op inside play_*).
	if player != null and is_instance_valid(player):
		if actor.id == PLAYER_ID:
			_face_player_toward_enemy(target.cell)
			player.play_attack()
		if target.id == PLAYER_ID:
			player.play_attacked()
			if target_hp <= 0:
				player.play_death()
	var actor_foe := _combatant_node(actor.id)
	if actor_foe is CombatEnemy and is_instance_valid(actor_foe):
		(actor_foe as CombatEnemy).face_toward_world(_player_world_cell())
		(actor_foe as CombatEnemy).play_attack()
		_roster_sync(actor_foe as CombatEnemy)
	var target_foe := _combatant_node(target.id)
	if target_foe is CombatEnemy and is_instance_valid(target_foe):
		(target_foe as CombatEnemy).play_attacked()
		if target_hp <= 0:
			(target_foe as CombatEnemy).play_death()
			# Defeated stays defeated: the roster record dies with
			# the foe so floor-switch restores never bring it back.
			_roster_remove(target_foe as CombatEnemy)
			_roll_enemy_loot(target_foe as CombatEnemy)
		# play_death flips death_pending — foes leave the "live"
		# set the per-frame caches filter on.
		_mark_enemies_dirty()
		_layout_version += 1
	_combat_feedback(actor, target, damage)

## Cosmetic hit feedback layered on the animation clips: lunge,
## slash/impact, damage number, camera shake, hit-stop. Ability
## damage arrives here too (resolver emits attack_resolved for it);
## _pending_ability_fx retints the impact and suppresses the melee
## slash so e.g. Putrid Phlegm reads as a glob, not a punch.
## Wind-up beat: the actor's lunge starts immediately (it IS the
## anticipation), then the contact package — slash, impact, flash,
## damage number, flinch, shake, hit-stop — lands
## IMPACT_ANTICIPATION later. ignore_time_scale keeps the beat
## honest even if a prior hit-stop is still dilating time.
const IMPACT_ANTICIPATION := 0.09
## Consecutive hits on the same target inside this window escalate
## number size and shake — rewards aggression.
const HIT_STREAK_WINDOW_MS := 1500
const HIT_STREAK_MAX_COUNT := 5

func _combat_feedback(actor: Combatant, target: Combatant,
		damage: int) -> void:
	if vfx == null or player == null or player.room == null:
		return
	var ability_id := _pending_ability_fx
	_pending_ability_fx = &""
	var actor_pos := _cell_canvas_pos(actor.cell)
	var target_pos := _cell_canvas_pos(target.cell)
	var impact_color := Color(1.0, 0.85, 0.55)
	var slash_color := Color(1.0, 0.95, 0.8)
	var big := false
	var skip_slash := false
	match ability_id:
		&"frenzy":
			impact_color = Color(1.0, 0.4, 0.3)
			# The claw-slash pack (CombatVfx.play_frenzy_claw) is the
			# attack visual — skip the procedural slash so they
			# don't double up.
			skip_slash = true
		&"putrid_phlegm":
			impact_color = Color(0.55, 0.95, 0.4)
			slash_color = impact_color
			skip_slash = true
		&"little_sacrifice":
			impact_color = Color(0.6, 0.18, 0.22)
			slash_color = Color(0.8, 0.3, 0.3)
			big = true
	var streak := _note_hit(target.id)
	var actor_node := _combatant_node(actor.id)
	# Lunges skip while the actor is mid-slide (its tween owns
	# position) — attacks normally resolve standing still.
	var actor_busy := actor_node is CombatEnemy \
		and (actor_node as CombatEnemy).is_moving()
	if actor_node != null and is_instance_valid(actor_node) \
			and not actor_busy:
		vfx.play_lunge(actor_node, target_pos)
	get_tree().create_timer(IMPACT_ANTICIPATION, true, false, true) \
		.timeout.connect(_combat_impact.bind({
			"actor_id": actor.id, "target_id": target.id,
			"actor_pos": actor_pos, "target_pos": target_pos,
			"impact_color": impact_color, "slash_color": slash_color,
			"big": big, "skip_slash": skip_slash, "damage": damage,
			"target_is_player": target.id == PLAYER_ID,
			"streak": streak,
		}))

## The contact half of _combat_feedback, fired IMPACT_ANTICIPATION
## after the swing starts. Everything re-validates its nodes — the
## fight can end inside the beat.
func _combat_impact(payload: Dictionary) -> void:
	if vfx == null:
		return
	var actor_node := _combatant_node(payload["actor_id"])
	var target_node := _combatant_node(payload["target_id"])
	var actor_pos: Vector2 = payload["actor_pos"]
	var target_pos: Vector2 = payload["target_pos"]
	var big := bool(payload["big"])
	var streak := int(payload["streak"])
	var size_scale := _streak_scale(streak)
	if not bool(payload["skip_slash"]):
		var angle := (target_pos - actor_pos).angle()
		vfx.play_slash(actor_pos + (target_pos - actor_pos) * 0.35,
			angle, payload["slash_color"], size_scale)
	vfx.play_impact(target_pos, payload["impact_color"], big)
	vfx.play_hit_flash(target_node, big)
	vfx.spawn_damage_number(target_pos, int(payload["damage"]),
		Color(1.0, 0.45, 0.4) if bool(payload["target_is_player"])
		else Color(1.0, 0.8, 0.35), size_scale)
	# Target flinch: jolt directly away from the attacker. Skipped
	# while the target's own walk owns `position` (same guard the
	# lunge uses for the actor) so the two never fight — and never
	# applied to the player at all: its root position is asserted
	# cell-exact by the walk, and the hurt vignette + red number +
	# shake already sell the hit.
	var target_busy := false
	if target_node is CombatEnemy:
		target_busy = (target_node as CombatEnemy).is_moving()
	elif target_node == player:
		target_busy = true
	if target_node != null and is_instance_valid(target_node) \
			and not target_busy:
		var from_pos := actor_pos
		if actor_node != null and is_instance_valid(actor_node):
			from_pos = actor_node.position
		vfx.play_flinch(target_node, from_pos)
	_camera_shake((6.0 if big else 4.0) * (1.0 + 0.08 * float(streak - 1)))
	_hit_stop()
	if bool(payload["target_is_player"]):
		_hurt_flash()

## Consecutive hits on the same target inside the window count up;
## outside it the streak restarts at 1.
func _note_hit(target_id: StringName) -> int:
	var now := Time.get_ticks_msec()
	var count := 1
	var entry: Variant = _hit_streaks.get(target_id)
	if entry is Dictionary \
			and now - int((entry as Dictionary).get("t", 0)) \
				< HIT_STREAK_WINDOW_MS:
		count = mini(int((entry as Dictionary).get("n", 1)) + 1,
			HIT_STREAK_MAX_COUNT)
	_hit_streaks[target_id] = {"n": count, "t": now}
	return count

## Damage-number size multiplier for a streak count: +12% per
## consecutive hit, capped at +48%.
func _streak_scale(streak: int) -> float:
	return 1.0 + 0.12 * float(mini(streak - 1, 4))

func _combatant_node(combatant_id: StringName) -> Node2D:
	if combatant_id == PLAYER_ID:
		return player
	for foe in enemies:
		if is_instance_valid(foe) and foe.combatant_id == combatant_id:
			return foe
	return null

func _on_combatant_defeated(combatant: Combatant) -> void:
	if vfx == null:
		return
	var node := _combatant_node(combatant.id)
	if node == null or not is_instance_valid(node):
		return
	vfx.play_death_wisp(node.position)
	_camera_shake(7.0)

func _camera_shake(amount: float) -> void:
	# Headless runs keep tests frame-deterministic — no random jitter.
	if DisplayServer.get_name() == "headless":
		return
	var camera := _world_camera()
	if camera != null:
		camera.add_shake(amount)

func _world_camera() -> WorldCamera:
	if _camera == null or not is_instance_valid(_camera):
		_camera = get_tree().root.find_child("WorldCamera",
			true, false) as WorldCamera
	return _camera

## One-shot pull-back when a fight starts: jumps the zoom ladder to
## the 0.5x level so the room overview frames the encounter. Not a
## lock — the player can zoom/pan freely afterwards (0.5x is just
## the last rung of the normal zoom cycle).
func _combat_camera_zoom() -> void:
	var camera := _world_camera()
	if camera == null or camera.zoom_levels.is_empty():
		return
	for i in camera.zoom_levels.size():
		if is_equal_approx(camera.zoom_levels[i], 0.5):
			camera.set_zoom_level(i)
			return

## Brief global slow-down on impact — the classic hit-stop beat.
## Real-time timer restores the scale even though time is dilated.
func _hit_stop() -> void:
	if _hit_stop_armed or DisplayServer.get_name() == "headless":
		return
	_hit_stop_armed = true
	var previous := Engine.time_scale
	Engine.time_scale = 0.05
	get_tree().create_timer(0.09, true, false, true).timeout.connect(
		func() -> void:
			Engine.time_scale = previous
			_hit_stop_armed = false)

## Red edge pulse when the local player takes damage — fast attack,
## slow decay so the burn lingers a beat after the hit.
func _hurt_flash() -> void:
	if _hurt_material == null:
		return
	if _hurt_tween != null and _hurt_tween.is_valid():
		_hurt_tween.kill()
	_hurt_tween = create_tween()
	_hurt_tween.tween_method(_set_hurt_strength, 0.0, 0.2, 0.09)
	_hurt_tween.tween_method(_set_hurt_strength, 0.2, 0.0, 0.8)

func _set_hurt_strength(value: float) -> void:
	if _hurt_material != null:
		_hurt_material.set_shader_parameter(&"strength", value)

## Turns the player sprite toward the attacked enemy before its
## attack clip so the swing reads in the right direction.
## Cardinal dominant-axis pick, same convention as
## CombatEnemy._dominant_dir.
func _face_player_toward_enemy(target_cell: Vector2i) -> void:
	if player == null or not is_instance_valid(player) \
			or _player_combatant == null:
		return
	var delta := target_cell - _player_combatant.cell
	var dir := Vector2i.ZERO
	if absi(delta.x) >= absi(delta.y):
		dir = Vector2i(signi(delta.x), 0)
	else:
		dir = Vector2i(0, signi(delta.y))
	if dir != Vector2i.ZERO:
		player._set_facing(dir)

func _on_encounter_ended(_state: int, end_reason: int, winning_team: StringName) -> void:
	var text := "The encounter ends."
	if end_reason == CombatSession.EndReason.VICTORY:
		text = "Victory!" if winning_team == PLAYER_TEAM else "Defeat..."
	elif end_reason == CombatSession.EndReason.DRAW:
		text = "Draw."
	elif end_reason == CombatSession.EndReason.CANCELLED:
		text = "You slip away."
	# Snapshot foes still playing their death clip BEFORE teardown —
	# they queue_free themselves when it ends, and the victory chest
	# waits for the LAST one so it never drops mid-animation.
	var dying: Array = []
	var player_won := end_reason == CombatSession.EndReason.VICTORY \
		and winning_team == PLAYER_TEAM
	if player_won:
		for foe in _combat_enemies:
			if is_instance_valid(foe) and foe.death_pending:
				dying.append(foe)
	# Prototype mercy rule: defeat never locks the player — there is
	# no death/respawn system yet, the fight simply ends.
	_teardown_session()
	# Only a player victory drops a chest; defeat/draw/cancel and a
	# second victory while one is shown just clear/replace it.
	_clear_victory_chest()
	_chest_wait_foes.clear()
	_chest_wait_room = null
	_chest_wait_loot.clear()
	if player_won:
		# Victory pose: plays once and holds — no-ops for avatars
		# without a "Winning Pose" folder.
		if player != null and is_instance_valid(player):
			player.play_winning()
		if dying.is_empty():
			_drop_victory_chest(_pending_loot)
		else:
			_chest_wait_foes = dying
			_chest_wait_room = player.room if player != null else null
			_chest_wait_loot = _pending_loot.duplicate()
	else:
		# Kills already banked their loot — a lost/cancelled fight
		# still pays out what was earned before it ended.
		_grant_loot(_pending_loot)
	_pending_loot.clear()
	if ui != null:
		ui.show_result(text)
		ui.set_prompt(Vector2.ZERO, false)

func _teardown_session() -> void:
	# If a walk animation was still playing (teardown mid-path), snap
	# the player to the combatant's committed cell so exploration
	# resumes from a consistent position. Skipped when a floor switch
	# already re-placed the player into a different room.
	if player != null and player.room != null and player.room == _combat_room \
			and _player_combatant != null:
		player.place_at(_player_combatant.cell - player.room.cell_origin,
			_player_combatant.elevation)
	session = null
	resolver = null
	combat_grid = null
	_player_combatant = null
	_enemy_combatant = null
	_enemy_thinking = false
	_pending_player_path = []
	_pending_ability_fx = &""
	_prev_player_hp = -1
	_combat_room = null
	_hover_sig = ""
	turn_time_left = -1.0
	highlights.grid = null
	highlights.clear()
	# Enemy lifecycle policy: HP is encounter-local (the Combatant
	# dies with the session), so a survivor simply stays in `enemies`
	# and keeps wandering — the next encounter builds its Combatant
	# at max_hp. The roster already mirrors every move/attack/
	# relocation/facing change, so no extra sync is needed here (and
	# none is safe: floor-switch teardown runs after active_floor
	# already points at the NEW floor). Defeated foes already lost
	# their roster record on combatant_defeated; death_pending nodes
	# free themselves when the clip ends and no-anim kills are
	# already queued — drop both from tracking now.
	for foe in _combat_enemies:
		if not is_instance_valid(foe):
			continue
		foe.combatant_id = &""
		if foe.death_pending or foe.is_queued_for_deletion():
			enemies.erase(foe)
	_combat_enemies.clear()
	_foe_combatants.clear()
	_refresh_enemy_ref()
	# Fighters left the live set — rebuild room buckets and drop the
	# memoized nearest foe / hover foe_sig with the session.
	_mark_enemies_dirty()
	_nearest_foe = null
	_nearest_foe_version = -1
	_foe_sig = ""
	_foe_sig_version = -1
	if ui != null:
		ui.target_mode = CombatUI.TargetMode.IDLE

## Drops the victory chest on the cell the player faces (falling
## back to the player's own cell when that cell can't hold it).
## World-space child of vfx — positions are canvas coords, the same
## space _cell_canvas_pos produces, but computed through the room
## probe grid since combat_grid is already torn down.
func _drop_victory_chest(loot: Dictionary = {}) -> void:
	_clear_victory_chest()
	if player == null or not is_instance_valid(player) or player.room == null:
		return
	if vfx == null:
		return
	var room := player.room
	var probe := _room_grid_for(room)
	var cell := _player_world_cell()
	# Prefer the faced cell, then the other cardinals (same order as
	# summon_enemy_in_front) so the chest lands beside the player —
	# the player's own cell is the last resort so it never covers
	# them.
	var front := player.facing_direction
	var dirs: Array[Vector2i] = [front, Vector2i(-front.y, front.x),
		Vector2i(front.y, -front.x), -front]
	for dir in dirs:
		var cand := cell + dir
		var cand_local := room.local_cell_coordinates(cand)
		if cand_local.x < 0 or cand_local.y < 0 \
				or cand_local.x >= room.size.x or cand_local.y >= room.size.y:
			continue
		if not room.has_footprint_cell(cand_local):
			continue
		if not probe.can_stand(cand, 2.0):
			continue
		cell = cand
		break
	var chest := VictoryChest.new()
	chest.name = "VictoryChest"
	_victory_chest = chest
	_victory_chest_room = room
	_victory_chest_cell = cell
	vfx.add_child(chest)
	var elev := probe.stand_elevation_at(cell)
	# Anchor at the cell diamond's BOTTOM vertex (tile_height/2 below
	# center) so the chest rests on the cell like floor furniture,
	# not floating at its middle.
	var pos := room.grid.grid_to_screen_position(Vector2(cell), elev) \
		+ Vector2(0.0, room.grid.tile_height * 0.5)
	var local := room.local_cell_coordinates(cell)
	chest.setup(pos, room.block_layer, local, loot)
	chest.grant_callback = _grant_loot
	# Depth-sort like a 1x1 furniture block on its cell: the chest
	# only draws over the player when it truly stands in front,
	# instead of a flat z_index painting it on top everywhere.
	if room.block_layer != null:
		chest.z_index = clampi(
			room.block_layer.depth_for_cell(local, elev), -4096, 4096)

## Drops the pending victory chest once every foe that was still
## playing its death clip has freed itself. If a new encounter is
## running the wait simply holds — the next encounter end clears the
## list anyway.
func _update_chest_drop_wait() -> void:
	if _chest_wait_foes.is_empty():
		return
	if session != null:
		return
	# Leaving the room before the death clips finish cancels the
	# drop — the chest only exists in the room it was won in.
	if player == null or not is_instance_valid(player) \
			or player.room != _chest_wait_room:
		_chest_wait_foes.clear()
		_chest_wait_room = null
		_chest_wait_loot.clear()
		return
	for foe in _chest_wait_foes:
		if is_instance_valid(foe):
			return
	_chest_wait_foes.clear()
	_chest_wait_room = null
	var loot := _chest_wait_loot
	_chest_wait_loot = {}
	_drop_victory_chest(loot)

## The chest only lives in the room it dropped in — stepping through
## a portal to another room (same floor) despawns it, same as a
## floor switch does.
func _update_victory_chest_room() -> void:
	if _victory_chest == null:
		return
	if player == null or not is_instance_valid(player) \
			or not is_instance_valid(_victory_chest_room) \
			or player.room != _victory_chest_room:
		_clear_victory_chest()

func _clear_victory_chest() -> void:
	_chest_wait_foes.clear()
	_chest_wait_room = null
	_chest_wait_loot.clear()
	_victory_chest_room = null
	_victory_chest_cell = Vector2i.ZERO
	if _victory_chest != null:
		if is_instance_valid(_victory_chest):
			_victory_chest.queue_free()
		_victory_chest = null

# ------------------------------------------------------------------
# Loot
# ------------------------------------------------------------------

## Rolls the foe's EnemyCatalog loot table once per kill and merges
## the counts into _pending_loot — the victory chest (or the direct
## payout on a lost fight) carries whatever accumulated.
func _roll_enemy_loot(foe: CombatEnemy) -> void:
	if foe == null or foe.enemy_id == &"":
		return
	for entry in EnemyCatalog.loot_table(foe.enemy_id):
		if randf() >= float(entry.get("chance", 0.0)):
			continue
		var lo := int(entry.get("min", 1))
		var hi := int(entry.get("max", lo))
		var n := randi_range(mini(lo, hi), maxi(lo, hi))
		if n <= 0:
			continue
		# "item" may be a single id or a list — a list picks one id
		# at random ("any tooth" style drops).
		var item_ref: Variant = entry.get("item", &"")
		var item_id := StringName(&"")
		if item_ref is Array:
			var pool := item_ref as Array
			if pool.is_empty():
				continue
			item_id = StringName(pool[randi() % pool.size()])
		else:
			item_id = StringName(item_ref)
		if item_id == &"":
			continue
		_pending_loot[item_id] = int(_pending_loot.get(item_id, 0)) + n

## Grants a {item_id: count} loot dict through the session economy:
## currency-form items (ItemCatalog properties.wallet) credit the
## Wallet, everything else goes through Inventory.add_item. Returns
## the UNGRANTED remainder — whatever didn't fit stays in the chest.
## Trees without a Wallet/Inventory (bare combat fixtures) treat the
## loot as voided so chest collection still completes.
func _grant_loot(loot: Dictionary) -> Dictionary:
	var wallet := Wallet.find(get_tree())
	var inv := Inventory.find(get_tree())
	if wallet == null and inv == null:
		return {}
	var remaining := {}
	for item_id in loot:
		var count := int(loot[item_id])
		if count <= 0:
			continue
		var wv := ItemCatalog.wallet_value(item_id)
		if not wv.is_empty() and wallet != null:
			var wres: Dictionary = wallet.add(
				StringName(wv.get("currency", &"")),
				int(wv.get("amount", 0)) * count)
			if bool(wres.get("ok", false)):
				continue
		if inv != null:
			var ires: Dictionary = inv.add_item(item_id, count)
			var left := count - int(ires.get("added", 0))
			if left > 0:
				remaining[item_id] = left
		else:
			remaining[item_id] = count
	return remaining

# ------------------------------------------------------------------
# Ambient wander (prototype enemy, Normal Mode only)
# ------------------------------------------------------------------

## Mirrors the remote-avatar concealment rule: the enemy is only
## visible while its room is revealed to the local player (neighborhood
## visibility, slide-outs, floor transitions). Same source of truth as
## MultiplayerManager._update_avatar_visibility. Also applies the
## room's deemphasis ShaderMaterial so the enemy dims with its room —
## the shared material instance means emphasis tweens track it.
func _update_enemy_room_visuals() -> void:
	if enemies.is_empty():
		return
	var world := get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld
	if world == null:
		return  # no world context (bare test fixtures) — keep visible
	var visuals := world.visuals
	# During a battle only the fighters stay visible — enemies in
	# other rooms (never pulled into the session) hide until the
	# encounter ends; the per-frame reveal rule restores them.
	var in_battle := session != null
	for foe in enemies:
		if foe == null or not is_instance_valid(foe):
			continue
		var room := foe.room
		var revealed := visuals != null and visuals.is_room_revealed(room) \
			and (not in_battle or _combat_enemies.has(foe))
		if foe.visible != revealed:
			foe.visible = revealed
		# Light levels apply to the enemy's cell — same rule as players.
		var mat: Material = null
		if room != null:
			mat = visuals.material_for_cell(room,
				foe.world_cell - room.cell_origin)
			if mat == null:
				mat = room.deemphasis_material
		foe.set_room_deemphasis(mat)

## Drives every enemy's idle hops. Runs every frame but only acts
## when wander_enabled (prototype spawn), no encounter is live, and
## at least one enemy is alive, idle, and not mid-slide — combat
## movement owns animate_to_path while a session exists. When the
## shared cooldown expires ONE eligible enemy takes a step.
func _update_wander(delta: float) -> void:
	_prune_enemies()
	if not wander_enabled or session != null:
		return
	var candidates: Array[CombatEnemy] = []
	for foe in enemies:
		if foe == null or not is_instance_valid(foe) or foe.death_pending:
			continue
		if foe.is_moving() or foe.room == null:
			continue
		candidates.append(foe)
	if candidates.is_empty():
		return
	_wander_cooldown -= delta
	if _wander_cooldown > 0.0:
		return
	_wander_cooldown = randf_range(WANDER_MIN_DELAY, WANDER_MAX_DELAY)
	_wander_step(candidates[randi() % candidates.size()])

## Per-room CombatGrid shared by wander pathing, spawn-cell picks,
## and spawn validation — all read-only queries over the same
## BlockLayer+Room, so one cached instance per room is safe. Built
## lazily, cleared on floor switch.
func _room_grid_for(room: Room) -> CombatGrid:
	var key := room.get_instance_id()
	var grid: CombatGrid = _room_grids.get(key)
	if grid == null:
		grid = CombatGrid.new()
		grid.setup(room.block_layer, room)
		_room_grids[key] = grid
	return grid

## Picks a random standable room cell a few steps away (never the
## player's cell or adjacent to it, never another enemy's cell) and
## slides the enemy along the CombatGrid path. The player's cell and
## every other live enemy's cell are also excluded from the path
## itself so hops route around them.
func _wander_step(foe: CombatEnemy) -> void:
	var room := foe.room
	if room == null or room.block_layer == null or room.grid == null:
		return
	var grid := _room_grid_for(room)
	var target := _pick_wander_cell(room, foe, grid)
	if target.x < 0:
		return
	var blocked: Array[Vector2i] = [_player_world_cell()]
	for other in enemies:
		if other != foe and is_instance_valid(other) and not other.death_pending \
				and other.room == room:
			blocked.append(other.world_cell)
	var path := grid.get_path(foe.world_cell,
		grid.stand_elevation_at(foe.world_cell), target,
		WANDER_BUDGET, foe.height_units, WANDER_MAX_STEP, blocked)
	if path.size() < 2:
		return
	foe.animate_to_path(path, WANDER_STEP_SECONDS)
	# world_cell commits inside animate_to_path (the tween is
	# presentation-only) — nearest-foe/prompt caches must refresh.
	_enemy_layout_version += 1
	_roster_sync(foe)

func _pick_wander_cell(room: Room, foe: CombatEnemy, grid: CombatGrid) -> Vector2i:
	var candidates: Array[Vector2i] = []
	var player_cell := _player_world_cell()
	var player_here := player != null and is_instance_valid(player) \
		and player.room == room
	# Occupancy set built once per pick instead of an enemy scan per
	# candidate cell (O(cells × enemies) -> O(cells + enemies)).
	var taken := _occupied_cells_for(room)
	for y in room.size.y:
		for x in room.size.x:
			var local := Vector2i(x, y)
			if not room.has_footprint_cell(local):
				continue
			var world_cell := room.world_cell_coordinates(local)
			if world_cell == foe.world_cell:
				continue
			var dist := CombatGrid.get_distance(world_cell, foe.world_cell)
			if dist < 2 or dist > WANDER_RADIUS:
				continue
			if player_here and CombatGrid.get_distance(world_cell, player_cell) \
					< WANDER_PLAYER_CLEARANCE:
				continue
			if taken.has(world_cell):
				continue
			if not grid.can_stand(world_cell, foe.height_units):
				continue
			candidates.append(world_cell)
	if candidates.is_empty():
		return Vector2i(-1, -1)
	return candidates[randi() % candidates.size()]

# ------------------------------------------------------------------
# Build-mode enemy shove
# ------------------------------------------------------------------

## Build Mode placed a block/furniture whose footprint covers live
## enemies — shove each affected foe to the nearest reachable free
## standable cell with the same hop animation wander uses.
## world_cells are WORLD cells covered by the new block. Called by
## BlockPlacementController after a successful local placement; no-op
## without enemies in the room. A foe with no reachable cell falls
## back to the nearest standable one (teleport) — the encounter-time
## relocation still guards whatever remains unstandable.
func shove_enemies_off_cells(room: Room, world_cells: Array) -> void:
	if room == null or world_cells.is_empty() or room.grid == null \
			or room.block_layer == null:
		return
	var covered := {}
	for cell in world_cells:
		covered[cell] = true
	var grid := _room_grid_for(room)
	var taken := _occupied_cells_for(room)
	if player != null and is_instance_valid(player) and player.room == room:
		taken[_player_world_cell()] = true
	var displaced := false
	for foe in enemies:
		if foe == null or not is_instance_valid(foe) \
				or foe.is_queued_for_deletion() or foe.death_pending \
				or foe.room != room or not covered.has(foe.world_cell):
			continue
		if _shove_foe(room, grid, foe, taken):
			displaced = true
	if displaced:
		_enemy_layout_version += 1
		_mark_enemies_dirty()

## Moves one foe off its (now covered) cell: nearest standable free
## cell first, animated along a CombatGrid path; teleports to the
## nearest option only when no path exists. `taken` accumulates dest
## cells so two shoved foes never pick the same spot. Returns false
## when the room has no free standable cell at all.
func _shove_foe(room: Room, grid: CombatGrid, foe: CombatEnemy,
		taken: Dictionary) -> bool:
	var options: Array[Vector2i] = []
	for y in room.size.y:
		for x in room.size.x:
			var local := Vector2i(x, y)
			if not room.has_footprint_cell(local):
				continue
			var world := room.world_cell_coordinates(local)
			if world == foe.world_cell or taken.has(world):
				continue
			if not grid.can_stand(world, foe.height_units):
				continue
			options.append(world)
	if options.is_empty():
		return false
	options.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := CombatGrid.get_distance(a, foe.world_cell)
		var db := CombatGrid.get_distance(b, foe.world_cell)
		if da != db:
			return da < db
		return a.x < b.x or (a.x == b.x and a.y < b.y))
	var blocked: Array[Vector2i] = []
	if player != null and is_instance_valid(player) and player.room == room:
		blocked.append(_player_world_cell())
	for other in enemies:
		if other != foe and is_instance_valid(other) and not other.death_pending \
				and other.room == room:
			blocked.append(other.world_cell)
	for cell in options:
		var path := grid.get_path(foe.world_cell,
			grid.stand_elevation_at(foe.world_cell), cell,
			SHOVE_BUDGET, foe.height_units, WANDER_MAX_STEP, blocked)
		if path.size() >= 2:
			foe.animate_to_path(path, WANDER_STEP_SECONDS)
			taken[cell] = true
			_roster_sync(foe)
			return true
	var fallback: Vector2i = options[0]
	foe.place_at_world(fallback, grid.stand_elevation_at(fallback))
	taken[fallback] = true
	_roster_sync(foe)
	return true

# ------------------------------------------------------------------
# Administration Mode: spawn director + hostile rooms
# ------------------------------------------------------------------

## Per-frame spawn countdown. Skipped entirely in multiplayer; an
## active encounter does NOT pause it — the director keeps seeding
## rooms during battle. Fresh spawns can't join the live session
## (its roster was snapshotted at start) and can't trigger a new
## encounter until this one ends (_hostile_encounter_ready gates
## on session == null), so they simply wait for the next fight.
func _update_enemy_spawns(delta: float) -> void:
	_prune_roster()
	if not _mp_allows_combat():
		_spawn_countdown = SPAWN_INTERVAL * _spawn_interval_scale()
		# Multiplayer drops any queued wave — spawning there would
		# dump a backlog the player never asked for.
		_pending_spawns.clear()
		return
	# Drain at most ONE queued spawn per frame: a wave spanning
	# several rooms/entries no longer stacks every spawn's cost
	# (cell scan, first-use work) into the countdown frame.
	if not _pending_spawns.is_empty():
		_spawn_next_director_enemy()
		return
	_spawn_countdown -= delta
	if _spawn_countdown > 0.0:
		return
	_spawn_countdown = SPAWN_INTERVAL * _spawn_interval_scale()
	_spawn_wave()
	# Single-entry waves still land on the interval tick — drain the
	# first queued spawn immediately.
	if not _pending_spawns.is_empty():
		_spawn_next_director_enemy()

## Pops the next queued director spawn and fires it after
## re-validating room and cap (counts can shift while an entry
## waits — duplicate spec entries, admin edits). One spawn max per
## call keeps the per-frame budget honest.
func _spawn_next_director_enemy() -> void:
	if _pending_spawns.is_empty():
		return
	var entry: Dictionary = _pending_spawns.pop_front()
	var room: Room = entry.get("room")
	if room == null or not is_instance_valid(room):
		return
	var enemy_id := StringName(entry.get("enemy", &""))
	var cap := int(entry.get("cap", 0))
	# cap is the room's MAX live population for this spec entry —
	# kills reopen it and later waves refill toward the cap.
	if cap <= 0 or _alive_count_in_room(room, enemy_id) >= cap:
		return
	_spawn_director_enemy(room, enemy_id)

## One spawn wave: for every room on the active floor whose spec has
## enemy_spawns, AT MOST ONE under-filled entry gets a queued spawn —
## when a room has several eligible entries one is picked at random
## (randi) so the room populates gradually with a mix of types
## instead of every variant appearing on the same wave. count is the
## entry's MAX LIVE population: while fewer living foes of that id
## stand in the room (director, manual, summoned, or prototype
## spawns all count) the entry stays eligible and kills reopen it —
## the director refills toward the cap on later waves. The wave only
## QUEUES spawns — _update_enemy_spawns drains _pending_spawns one
## per frame so multi-room waves don't hitch a single frame.
func _spawn_wave() -> void:
	if _floor_manager == null or _floor_manager.active_floor == null:
		return
	var world := get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld
	if world == null:
		return
	for room in world.get_rooms():
		if room == null or not is_instance_valid(room):
			continue
		var spec := _floor_manager.active_floor.find_room_spec(room.room_coordinates)
		if spec == null or spec.enemy_spawns.is_empty():
			continue
		var eligible: Array = []
		for entry in spec.enemy_spawns:
			if not (entry is Dictionary):
				continue
			var enemy_id := StringName(str((entry as Dictionary).get("enemy", "")))
			var cap := int((entry as Dictionary).get("count", 0))
			if cap <= 0 or not EnemyCatalog.has(enemy_id):
				continue
			if _alive_count_in_room(room, enemy_id) >= cap:
				continue
			eligible.append({"enemy": enemy_id, "cap": cap})
		if eligible.is_empty():
			continue
		var pick: Dictionary = eligible[randi() % eligible.size()]
		_pending_spawns.append({"room": room, "enemy": pick["enemy"],
			"cap": pick["cap"]})

## Live (not death-animating, not queued) enemies of one catalog id
## inside a room. Legacy &""-id spawns count as slime.
func _alive_count_in_room(room: Room, enemy_id: StringName) -> int:
	var count := 0
	for foe in enemies:
		if foe == null or not is_instance_valid(foe) or foe.death_pending \
				or foe.is_queued_for_deletion():
			continue
		if foe.room == room and _foe_catalog_id(foe) == enemy_id:
			count += 1
	return count

static func _foe_catalog_id(foe: CombatEnemy) -> StringName:
	return foe.enemy_id if foe.enemy_id != &"" else EnemyCatalog.SLIME

## Spawns one catalog enemy at a random standable cell of the room
## and arms wandering like the prototype spawn. A drop into the
## player's room does NOT aggro — hostile auto-start is entry-only
## (see _update_hostile_trigger); a still-pending entry evaluation
## retries on its own next frame.
func _spawn_director_enemy(room: Room, enemy_id: StringName) -> CombatEnemy:
	var local := _pick_spawn_cell(room)
	if local.x < 0:
		return null
	var foe := spawn_enemy_at(room, local, enemy_id)
	if foe == null:
		return null
	wander_enabled = true
	_wander_cooldown = randf_range(WANDER_MIN_DELAY, WANDER_MAX_DELAY)
	return foe

## Set of world cells occupied by live enemies, as a Dictionary for
## O(1) membership tests. room == null collects every live foe (any
## room — the /summon probe's old semantics); a Room argument
## restricts to foes standing in it, matching each caller's filter.
func _occupied_cells_for(room: Room = null) -> Dictionary:
	var taken := {}
	for foe in enemies:
		if foe == null or not is_instance_valid(foe) \
				or foe.is_queued_for_deletion() or foe.death_pending:
			continue
		if room != null and foe.room != room:
			continue
		taken[foe.world_cell] = true
	return taken

## Random standable room-local spawn cell: inside the footprint, not
## the player's cell, not occupied by a live enemy, and — while the
## player stands in the room — at least 3 cells away so a passive
## room doesn't materialize a foe on the player's face.
func _pick_spawn_cell(room: Room) -> Vector2i:
	if room.block_layer == null or room.grid == null:
		return Vector2i(-1, -1)
	var probe := _room_grid_for(room)
	var player_here := player != null and is_instance_valid(player) \
		and player.room == room
	var player_cell := _player_world_cell()
	var taken := _occupied_cells_for(room)
	var candidates: Array[Vector2i] = []
	for y in room.size.y:
		for x in room.size.x:
			var local := Vector2i(x, y)
			if not room.has_footprint_cell(local):
				continue
			var world_cell := room.world_cell_coordinates(local)
			if world_cell == player_cell:
				continue
			if player_here and CombatGrid.get_distance(world_cell, player_cell) < 3:
				continue
			if taken.has(world_cell):
				continue
			if not probe.can_stand(world_cell, 2.0):
				continue
			candidates.append(local)
	if candidates.is_empty():
		return Vector2i(-1, -1)
	return candidates[randi() % candidates.size()]

## Hostile-room watcher, run every frame. Auto-start is ENTRY-ONLY:
## the check runs once per room visit, evaluated against the live
## enemies standing inside at that moment. A room with no foes (or a
## peaceful spec) evaluates immediately and the visit stays protected
## — director spawns landing mid-visit do NOT aggro. A room whose
## foes ARE present but whose guards are still blocked (transition
## slide, modal, session) stays pending and retries each frame, so
## the encounter still fires on the first eligible frame of that
## visit. Leaving and re-entering re-evaluates from scratch.
func _update_hostile_trigger() -> void:
	if player == null or not is_instance_valid(player):
		_last_player_room = null
		_hostile_pending_room = null
		return
	var room := player.room
	if room == null:
		_last_player_room = null
		_hostile_pending_room = null
		return
	if room != _last_player_room:
		# New visit — entry evaluation pending until it can resolve.
		_hostile_pending_room = room
	elif _hostile_pending_room != room:
		# Same room, already evaluated this visit — nothing to do.
		_last_player_room = room
		return
	if _hostile_pending_room == room:
		if not _hostile_room_has_trigger(room):
			# Peaceful spec or no live foes at entry — protected.
			_hostile_pending_room = null
		elif _check_hostile_room(room):
			_hostile_pending_room = null
		# Trigger present but guards blocked: stay pending, retry.
	_last_player_room = room

## Static half of the hostile check: the active floor's spec is
## hostile AND at least one live enemy stands inside. No transient
## guards — used both to decide "pending vs seen" and inside
## _check_hostile_room.
func _hostile_room_has_trigger(room: Room) -> bool:
	if _floor_manager == null or _floor_manager.active_floor == null:
		return false
	var spec := _floor_manager.active_floor.find_room_spec(room.room_coordinates)
	return spec != null and spec.hostile \
		and not _enemies_in_room(room).is_empty()

## Auto-encounter check for one room: hostile spec + live enemies
## inside, then the usual encounter guards (no session, no modal,
## single-player, player not mid-move). Distance to the foe is NOT
## required — stepping into the room is the trigger. Called only by
## _update_hostile_trigger's per-visit entry evaluation.
func _check_hostile_room(room: Room) -> bool:
	if room == null or not _hostile_room_has_trigger(room):
		return false
	if not _hostile_encounter_ready() or player._is_moving:
		return false
	return start_hostile_encounter()

# ------------------------------------------------------------------
# Enemy turn (deterministic prototype AI)
# ------------------------------------------------------------------

func _schedule_enemy_turn(enemy_id: StringName) -> void:
	if _enemy_thinking:
		return
	_enemy_thinking = true
	await get_tree().create_timer(enemy_turn_delay).timeout
	_enemy_thinking = false
	if not is_inside_tree() or session == null \
			or session.state != CombatSession.State.ACTIVE:
		return
	if not session.is_turn(enemy_id):
		return
	enemy_take_turn(enemy_id)

## One full enemy turn for the given enemy combatant, synchronous so
## tests can drive it directly: attack when possible, else step
## toward the player through the same CombatGrid/CombatActionResolver
## rules the player uses, attack again if the move closed to range,
## then end the turn. enemy_id defaults to the first living enemy so
## single-enemy callers keep working unchanged.
func enemy_take_turn(enemy_id: StringName = &"") -> void:
	# Local ref: a killing attack ends the encounter and _teardown
	# nulls the member mid-turn; the session object itself stays
	# valid and end_turn() safely no-ops once state leaves ACTIVE.
	var s := session
	if s == null or resolver == null or combat_grid == null \
			or s.state != CombatSession.State.ACTIVE:
		return
	var cid := enemy_id
	if cid == &"":
		cid = _first_enemy_combatant_id()
	var ec: Combatant = s.get_combatant(cid)
	if ec == null or not ec.is_alive() or ec.team != ENEMY_TEAM:
		s.end_turn()
		return
	if _player_combatant == null or not _player_combatant.is_alive():
		s.end_turn()
		return
	# Catalog-driven attack profile: range/damage default to the
	# classic melee attack; ai selects the movement behavior.
	var foe := _combatant_node(cid) as CombatEnemy
	var def := EnemyCatalog.def(_foe_catalog_id(foe)) if foe != null else {}
	var attack_range := int(def.get("attack_range", 1))
	var attack_damage := int(def.get("attack_damage",
		CombatActionResolver.ATTACK_DAMAGE))
	if StringName(def.get("ai", &"")) == &"hit_and_run":
		_hit_and_run_turn(ec, cid, attack_range, attack_damage)
	elif StringName(def.get("ai", &"")) == &"support":
		_support_turn(ec, cid, attack_range, attack_damage,
			int(def.get("heal_amount", 2)), int(def.get("heal_every", 2)))
	else:
		if not _enemy_can_attack(ec, attack_range):
			var dest := _enemy_best_move(ec)
			if dest != ec.cell:
				resolver.move(cid, dest)
		# Flurry: catalog attacks_per_turn extra swings. act_used only
		# gates the FIRST swing (_enemy_can_attack); the resolver
		# itself never rejects on act_used, so follow-ups just need
		# range+LOS re-checked each swing.
		var flurry := maxi(1, int(def.get("attacks_per_turn", 1)))
		for i in flurry:
			if session == null \
					or session.state != CombatSession.State.ACTIVE \
					or _player_combatant == null \
					or not _player_combatant.is_alive():
				break
			if i == 0:
				if not _enemy_can_attack(ec, attack_range):
					break
			elif not _enemy_can_attack(ec, attack_range, false):
				break
			var res := resolver.attack(cid, PLAYER_ID, attack_range,
				attack_damage)
			if not bool(res.get("ok", false)) \
					or bool(res.get("target_defeated", false)):
				break
	s.end_turn()

## Id of the first living enemy-team combatant (registration order),
## or &"" when none — the default target for no-arg player attacks.
func _first_enemy_combatant_id() -> StringName:
	if session == null:
		return &""
	for c in session.combatants:
		if c.team == ENEMY_TEAM and c.is_alive():
			return c.id
	return &""

func _enemy_can_attack(ec: Combatant, attack_range := 1,
		require_unused := true) -> bool:
	if ec == null or _player_combatant == null:
		return false
	if (require_unused and ec.act_used) \
			or not _player_combatant.is_alive():
		return false
	var dist := CombatGrid.get_distance(ec.cell, _player_combatant.cell)
	if dist < 1 or dist > attack_range:
		return false
	return combat_grid.has_line_of_sight(ec.cell, ec.elevation, ec.height,
		_player_combatant.cell, _player_combatant.elevation,
		_player_combatant.height)

## Greedy step: the reachable cell that minimizes Chebyshev distance
## to the player, ties broken by lower movement cost. Returns the
## enemy's own cell when nothing reachable improves the approach.
## Other combatants (including fellow enemies) block via _blocked_for.
func _enemy_best_move(ec: Combatant) -> Vector2i:
	var blocked := _blocked_for(ec.id)
	var reachable := combat_grid.get_reachable_cells(ec.cell,
		ec.elevation, ec.move_budget,
		ec.height, ec.max_step_height, blocked)
	var best := ec.cell
	var best_dist := CombatGrid.get_distance(best, _player_combatant.cell)
	var best_cost := 0
	for cell in reachable:
		var dist := CombatGrid.get_distance(cell, _player_combatant.cell)
		var cost: int = reachable[cell]
		if dist < best_dist or (dist == best_dist and cost < best_cost):
			best = cell
			best_dist = dist
			best_cost = cost
	return best

## Hit-and-run enemy turn: close to a firing position inside
## attack_range, shoot, then quit — the retreat reuses whatever move
## budget the approach left (the resolver rejects over-budget moves
## for free, so a long approach simply means a shorter flee).
func _hit_and_run_turn(ec: Combatant, cid: StringName,
		attack_range: int, attack_damage: int) -> void:
	if not _enemy_can_attack(ec, attack_range):
		var dest := _enemy_standoff_move(ec, attack_range)
		if dest != ec.cell:
			resolver.move(cid, dest)
	if _enemy_can_attack(ec, attack_range):
		resolver.attack(cid, PLAYER_ID, attack_range, attack_damage)
		_enemy_retreat_move(ec)

## Firing position for ranged enemies: the FARTHEST reachable cell
## still inside attack_range (shoot from max distance). When nothing
## reachable is in range it falls back to the melee approach — the
## closest reachable cell. The BFS budget is the REMAINING move
## allowance so every offered cell is affordable.
func _enemy_standoff_move(ec: Combatant, attack_range: int) -> Vector2i:
	var remaining := ec.move_budget - ec.move_cells_used
	if remaining <= 0 or _player_combatant == null:
		return ec.cell
	var reachable := combat_grid.get_reachable_cells(ec.cell,
		ec.elevation, remaining, ec.height, ec.max_step_height,
		_blocked_for(ec.id))
	var best := ec.cell
	var best_dist := -1
	var best_cost := 0
	for cell in reachable:
		var dist := CombatGrid.get_distance(cell, _player_combatant.cell)
		if dist < 1 or dist > attack_range:
			continue
		var cost: int = reachable[cell]
		if dist > best_dist or (dist == best_dist and cost < best_cost):
			best = cell
			best_dist = dist
			best_cost = cost
	if best != ec.cell:
		return best
	return _enemy_best_move(ec)

## Support enemy turn: on its FIRST own turn and every heal_every-th
## after that, patch the most wounded living ally (never self) for
## heal_amount HP, then fight —
## approach to the farthest in-range cell and attack like normal.
func _support_turn(ec: Combatant, cid: StringName,
		attack_range: int, attack_damage: int,
		heal_amount: int, heal_every: int) -> void:
	if heal_every > 0 and ec.turns_taken > 0 \
			and (ec.turns_taken - 1) % heal_every == 0:
		_support_heal(ec, heal_amount)
	if not _enemy_can_attack(ec, attack_range):
		var dest := _enemy_standoff_move(ec, attack_range)
		if dest != ec.cell:
			resolver.move(cid, dest)
	if _enemy_can_attack(ec, attack_range):
		resolver.attack(cid, PLAYER_ID, attack_range, attack_damage)
		_enemy_retreat_move(ec)

## Heals the living enemy-team ally (excluding the caster) missing
## the most HP, clamped by heal(). No wounded ally = no-op.
func _support_heal(ec: Combatant, heal_amount: int) -> void:
	if session == null or heal_amount <= 0:
		return
	var best: Combatant = null
	var best_missing := 0
	for c in session.combatants:
		if c.team != ENEMY_TEAM or c == ec or not c.is_alive():
			continue
		var missing := c.max_hp - c.hp
		if missing > best_missing:
			best_missing = missing
			best = c
	if best == null:
		return
	best.heal(heal_amount)
	if vfx != null:
		vfx.spawn_heal_number(_cell_canvas_pos(best.cell), heal_amount)

## Retreat step for hit-and-run enemies: the reachable cell with the
## GREATEST Chebyshev distance from the player, ties -> lowest move
## cost. Two smart-kiting guards keep it from fleeing for nothing:
## - it only moves when the player could actually close to melee
##   before the enemy's next turn (dist - player move budget <= 1) —
##   against a slow player the slime keeps its firing position;
## - it only moves when the best cell gains at least KITE_MIN_GAIN
##   cells of separation — a 1-cell shuffle just wastes the approach
##   next turn, so the slime holds and attacks again instead.
func _enemy_retreat_move(ec: Combatant) -> void:
	if _player_combatant == null:
		return
	var gap := CombatGrid.get_distance(ec.cell, _player_combatant.cell) \
		- _player_combatant.move_budget
	if gap > 1:
		return
	var remaining := ec.move_budget - ec.move_cells_used
	if remaining <= 0:
		return
	var start_dist := CombatGrid.get_distance(ec.cell, _player_combatant.cell)
	var reachable := combat_grid.get_reachable_cells(ec.cell,
		ec.elevation, remaining, ec.height, ec.max_step_height,
		_blocked_for(ec.id))
	var best := ec.cell
	var best_dist := start_dist
	var best_cost := 0
	for cell in reachable:
		var dist := CombatGrid.get_distance(cell, _player_combatant.cell)
		var cost: int = reachable[cell]
		if dist > best_dist \
				or (dist == best_dist and best != ec.cell and cost < best_cost):
			best = cell
			best_dist = dist
			best_cost = cost
	if best != ec.cell and best_dist - start_dist >= KITE_MIN_GAIN:
		resolver.move(ec.id, best)

# ------------------------------------------------------------------
# Player-facing actions (UI + tests)
# ------------------------------------------------------------------

func player_combatant() -> Combatant:
	return _player_combatant

func enemy_combatant() -> Combatant:
	return _enemy_combatant

## All living enemy-team combatants this encounter, in registration
## (spawn) order. The UI uses this for the multi-foe HP readout.
func enemy_combatants() -> Array[Combatant]:
	var result: Array[Combatant] = []
	if session == null:
		return result
	for c in session.combatants:
		if c.team == ENEMY_TEAM and c.is_alive():
			result.append(c)
	return result

## True while the player's combat walk animation is still playing.
## Combat actions and turn end are refused until it finishes.
func player_visual_busy() -> bool:
	return player != null and player.combat_move_active

func player_turn_active() -> bool:
	return session != null and session.state == CombatSession.State.ACTIVE \
		and session.is_turn(PLAYER_ID)

func _player_world_cell() -> Vector2i:
	if player == null or player.room == null:
		return Vector2i.ZERO
	return player.room.world_cell_coordinates(player.grid_position)

func _blocked_for(combatant_id: StringName) -> Array[Vector2i]:
	var blocked: Array[Vector2i] = []
	if session == null:
		return blocked
	for c in session.combatants:
		if c.id != combatant_id:
			blocked.append(c.cell)
	return blocked

## get_path between two cells for a session combatant, using the
## combatant's own movement stats and current occupancy as blockers.
func _path_between(combatant: Combatant, from_cell: Vector2i,
		to_cell: Vector2i) -> Array[Vector2i]:
	if combat_grid == null or combatant == null or session == null:
		return []
	return combat_grid.get_path(from_cell,
		combat_grid.stand_elevation_at(from_cell), to_cell,
		combatant.move_budget, combatant.height, combatant.max_step_height,
		_blocked_for(combatant.id))

## Reachable world cells for the player's Move targeting. Empty when
## it isn't the player's turn or the turn clock can't cover a move.
func reachable_for_player() -> Dictionary:
	if not player_turn_active():
		return {}
	return _display_reachable()

## Seconds an accepted action costs the player's turn clock.
## Interface seam: movement prices by traversed cells (each cell
## costs MOVE_TIME_PER_CELL); abilities price by the catalog's
## `time_cost` field (passives are free — they never reach the
## resolver anyway); everything else is flat ACTION_TIME.
func action_time_cost(action: StringName,
		ability_id: StringName = &"", cells: int = 0) -> float:
	if action == &"move":
		return float(maxi(cells, 0)) * MOVE_TIME_PER_CELL
	if action == &"ability":
		var def := AbilityCatalog.ability(ability_id)
		if StringName(def.get("kind", &"")) == &"passive":
			return 0.0
		if def.has("time_cost"):
			return float(def["time_cost"])
	return ACTION_TIME

## Movement cells the player has left this turn (move_budget minus
## cumulative move_cells_used). Zero or less means no move fits.
func player_move_cells_remaining() -> int:
	if _player_combatant == null:
		return 0
	return _player_combatant.move_budget - _player_combatant.move_cells_used

## True when the player holds the turn but the clock can't cover
## the cost. Checked BEFORE the resolver runs, so a refused action
## consumes nothing (failed/invalid actions are always free).
func _insufficient_time(cost: float) -> bool:
	return player_turn_active() and turn_time_left < cost

## Deducts an accepted action's cost from the turn clock. Only
## called after the resolver reports ok — failures never reach it.
## Also launches the floating "-N"/"+N" sprite feedback above the
## player's head (a negative cost reads as a refund).
func _consume_action_time(cost: float) -> void:
	if player_turn_active():
		turn_time_left = maxf(0.0, turn_time_left - cost)
	# The sprite plays even when the action ended the encounter —
	# the resolver flips the session to VICTORY/DEFEAT before this
	# runs, so gating on player_turn_active() would swallow the
	# last hit's feedback.
	if vfx != null and player != null and is_instance_valid(player):
		vfx.play_time_cost(cost, player)

## Reachable cells ignoring whose turn it is — the hover markers show
## the move set "any moment of the fight" per design. The BFS budget
## is the REMAINING per-turn movement allowance, so markers never
## offer a cell the cumulative move_cells_used cap would reject.
func _display_reachable() -> Dictionary:
	if _player_combatant == null or combat_grid == null:
		return {}
	var remaining := player_move_cells_remaining()
	if remaining <= 0:
		return {}
	return combat_grid.get_reachable_cells(_player_combatant.cell,
		_player_combatant.elevation, remaining,
		_player_combatant.height, _player_combatant.max_step_height,
		_blocked_for(PLAYER_ID))

func select_attack_mode() -> void:
	if player_turn_active() and ui != null:
		ui.armed_ability = &""
		ui.set_target_mode(CombatUI.TargetMode.ATTACK)

func player_end_turn() -> void:
	if session != null and session.state == CombatSession.State.ACTIVE \
			and session.is_turn(PLAYER_ID) and not player_visual_busy():
		session.end_turn()
		turn_reset_count += 1

## Per-frame countdown for the player's turn clock. Runs only while
## the player actually holds the turn; enemy turns freeze the value
## (the hourglass hides then anyway). At zero the turn auto-ends —
## player_end_turn no-ops while the walk animation is busy, so the
## call is retried every frame until it lands.
func _tick_turn_timer(delta: float) -> void:
	if session == null or session.state != CombatSession.State.ACTIVE:
		turn_time_left = -1.0
		return
	if not player_turn_active():
		return
	turn_time_left -= delta
	if turn_time_left <= 0.0:
		turn_time_left = 0.0
		player_end_turn()

## Click resolution while a targeting mode is armed. Returns true
## when the click was consumed as a combat action.
func handle_world_click(world_cell: Vector2i) -> bool:
	if ui == null or session == null or session.state != CombatSession.State.ACTIVE \
			or player_visual_busy():
		return false
	match ui.target_mode:
		CombatUI.TargetMode.IDLE:
			# Hover-driven movement: a click on a reachable cell walks
			# there; unreachable clicks fall through untouched.
			if player_turn_active() and not player_visual_busy() \
					and _display_reachable().has(world_cell):
				player_move_to(world_cell)
				return true
			return false
		CombatUI.TargetMode.ALLY:
			# Self/no-range ability armed: the player's own cell is the
			# only valid target — the click just has to land on or next
			# to it (sprite bodies are taller than their cell).
			if CombatGrid.get_distance(world_cell, _player_world_cell()) <= 1:
				var ally_result := player_use_ability(ui.armed_ability, PLAYER_ID)
				if bool(ally_result.get("ok", false)):
					ui.set_target_mode(CombatUI.TargetMode.IDLE)
			else:
				ui.set_status(ui.format_reason(&"invalid_target"))
			return true
		CombatUI.TargetMode.ATTACK:
			# Only genuinely valid targets resolve — the same set the
			# enemy tiles mark (alive, enemy team, in range, LOS).
			# The sprite is taller than its cell, so the foe nearest
			# the click wins when it sits within the armed range.
			var target := _valid_target_at_click(world_cell)
			if target != null:
				# A failed use keeps the ability armed so the player
				# can pick another target — the status line already
				# carries the reason.
				var result: Dictionary
				if ui.armed_ability != &"":
					result = player_use_ability(ui.armed_ability, target.id)
				else:
					result = player_attack(target.id)
				if bool(result.get("ok", false)):
					ui.set_target_mode(CombatUI.TargetMode.IDLE)
			else:
				ui.set_status("Select an enemy.")
				# An armed skill clicked onto nothing valid drops
				# its targeting — bare ATTACK mode stays armed.
				if ui.armed_ability != &"":
					ui.set_target_mode(CombatUI.TargetMode.IDLE)
			return true
	return false

## Living enemy combatant nearest to a clicked world cell among the
## currently valid targets, or null. Same click->target proxy as the
## old _enemy_at_click but restricted to cells the tiles advertise.
func _valid_target_at_click(world_cell: Vector2i) -> Combatant:
	var best: Combatant = null
	var best_dist := _armed_ability_range() + 1
	for c in _armed_valid_targets():
		var dist := CombatGrid.get_distance(world_cell, c.cell)
		if dist < best_dist:
			best_dist = dist
			best = c
	return best

## Living enemy combatant nearest to a clicked world cell, or null
## when the nearest foe is farther than max_dist (Chebyshev). This is
## the click->target proxy: sprites are taller than their cells, so
## the resolver still validates the real actor->target range.
func _enemy_at_click(world_cell: Vector2i, max_dist: int) -> Combatant:
	if session == null:
		return null
	var best: Combatant = null
	var best_dist := max_dist + 1
	for c in session.combatants:
		if c.team != ENEMY_TEAM or not c.is_alive():
			continue
		var dist := CombatGrid.get_distance(world_cell, c.cell)
		if dist < best_dist:
			best_dist = dist
			best = c
	return best

## Chebyshev range of the currently armed ability, or 1 for the
## basic attack (armed_ability == &"").
func _armed_ability_range() -> int:
	if ui == null or ui.armed_ability == &"":
		return 1
	return int(AbilityCatalog.ability(ui.armed_ability).get("range", 1))

func player_move_to(world_cell: Vector2i) -> Dictionary:
	var result := {"ok": false, "reason": &"not_active"}
	if player_visual_busy():
		result["reason"] = &"moving"
	elif resolver != null:
		# The path is computed while the combatant still sits on its
		# origin cell; its length prices the action in seconds
		# (MOVE_TIME_PER_CELL per traversed cell) and is reused for
		# the walk animation via _pending_player_path (consumed by
		# the combatant_moved signal inside resolver.move).
		var path := _path_for_dest(world_cell)
		var cost := action_time_cost(&"move", &"", maxi(0, path.size() - 1))
		if _insufficient_time(cost):
			result["reason"] = &"no_time"
		else:
			_pending_player_path = path
			result = resolver.move(PLAYER_ID, world_cell)
			_pending_player_path = []
			if bool(result.get("ok", false)):
				_consume_action_time(cost)
	if ui != null:
		if bool(result.get("ok", false)):
			ui.set_status("")
		else:
			ui.set_status(ui.format_reason(result.get("reason", &"invalid")))
	return result

func _path_for_dest(world_cell: Vector2i) -> Array[Vector2i]:
	if _player_combatant == null:
		return []
	return _path_between(_player_combatant, _player_combatant.cell, world_cell)

func player_attack(target_id: StringName = &"") -> Dictionary:
	var result := {"ok": false, "reason": &"not_active"}
	var cost := action_time_cost(&"attack")
	if player_visual_busy():
		result["reason"] = &"moving"
	elif _insufficient_time(cost):
		result["reason"] = &"no_time"
	elif resolver != null:
		var tid := target_id
		if tid == &"":
			tid = _first_enemy_combatant_id()
		result = resolver.attack(PLAYER_ID, tid)
		if bool(result.get("ok", false)):
			_consume_action_time(cost)
	if ui != null:
		if bool(result.get("ok", false)):
			ui.set_status("")
		else:
			ui.set_status(ui.format_reason(result.get("reason", &"invalid")))
	return result

# ------------------------------------------------------------------
# Discipline abilities (player-facing)
# ------------------------------------------------------------------

## The player's per-encounter skillset, or null before/after combat.
func player_skillset() -> CombatSkillset:
	return _player_combatant.skillset if _player_combatant != null else null

## Ability ids the player can currently arm: equipped actives and
## ultimates from the skillset (passives never appear).
func player_ability_ids() -> Array:
	var ids: Array = []
	var skillset := player_skillset()
	if skillset == null:
		return ids
	for ability_id in skillset.available:
		var def := AbilityCatalog.ability(ability_id)
		if not def.is_empty() \
				and StringName(def.get("kind", &"")) != &"passive":
			ids.append(ability_id)
	return ids

## Arms an ability for click targeting. Enemy-targeting abilities
## (range > 0) enter ATTACK mode — valid targets get the enemy tile;
## self/no-range abilities (Drowsiness) enter ALLY mode and mark the
## player's own cell instead.
func select_ability_mode(ability_id: StringName) -> void:
	if not player_turn_active() or ui == null:
		return
	ui.armed_ability = ability_id
	var mode := CombatUI.TargetMode.ATTACK
	if _armed_ability_self_target():
		mode = CombatUI.TargetMode.ALLY
	ui.set_target_mode(mode)

## Second activation of the armed ability (slot re-press / same
## number key): self abilities resolve on the player; enemy abilities
## resolve on the valid target nearest the cursor — the same set the
## target tiles mark, so button-only play works without aiming.
func confirm_armed_ability() -> Dictionary:
	if ui == null or ui.armed_ability == &"":
		return {"ok": false, "reason": &"not_active"}
	var ability_id := ui.armed_ability
	if _armed_ability_self_target():
		return player_use_ability(ability_id, PLAYER_ID)
	var targets := _armed_valid_targets()
	if targets.is_empty():
		# Confirm attempt with nothing valid to hit: drop the
		# targeting instead of lingering armed on an error.
		ui.set_status(ui.format_reason(&"invalid_target"))
		ui.set_target_mode(CombatUI.TargetMode.IDLE)
		return {"ok": false, "reason": &"invalid_target"}
	var hover := ui.world_cell_at_mouse()
	var best: Combatant = targets[0]
	var best_dist := CombatGrid.get_distance(hover, best.cell)
	for c in targets:
		var dist := CombatGrid.get_distance(hover, c.cell)
		if dist < best_dist:
			best_dist = dist
			best = c
	return player_use_ability(ability_id, best.id)

## True when the armed ability targets the caster (range 0 — the
## resolver ignores the target argument for these anyway).
func _armed_ability_self_target() -> bool:
	if ui == null or ui.armed_ability == &"":
		return false
	return int(AbilityCatalog.ability(ui.armed_ability).get("range", 0)) <= 0

## Living enemies that are legal targets for the armed ability — or
## the basic attack when armed_ability == &"" (range 1 + LOS). Mirrors
## the resolver's range/LOS checks so the target tiles only mark
## cells that can actually resolve.
func _armed_valid_targets() -> Array[Combatant]:
	var ability_id := ui.armed_ability if ui != null else &""
	return _valid_targets_for(ability_id)

## Living enemies that are legal targets for an explicit ability
## (&"" = basic attack). Same per-combatant rules as _is_valid_target.
func _valid_targets_for(ability_id: StringName) -> Array[Combatant]:
	var result: Array[Combatant] = []
	if session == null:
		return result
	for c in session.combatants:
		if _is_valid_target_for(c, ability_id):
			result.append(c)
	return result

## Single-combatant validity check against the ARMED ability's
## range/LOS rules (basic attack = range 1 + LOS when nothing armed).
func _is_valid_target(c: Combatant) -> bool:
	var ability_id := ui.armed_ability if ui != null else &""
	return _is_valid_target_for(c, ability_id)

## Same check against an explicit ability — &"" means the basic
## attack (range 1 + LOS). Used by both targeting and the skill
## hover preview.
func _is_valid_target_for(c: Combatant, ability_id: StringName) -> bool:
	if c.team != ENEMY_TEAM or not c.is_alive() \
			or _player_combatant == null or combat_grid == null:
		return false
	var max_range := 1
	var need_los := true
	var shape := &"square"
	if ability_id != &"":
		var def := AbilityCatalog.ability(ability_id)
		max_range = int(def.get("range", 1))
		need_los = bool(def.get("needs_los", false))
		shape = StringName(def.get("range_shape", &"square"))
	var dist := CombatGrid.get_range_distance(_player_combatant.cell,
		c.cell, shape)
	if dist < 1 or dist > max_range:
		return false
	if need_los and not combat_grid.has_line_of_sight(
			_player_combatant.cell, _player_combatant.elevation,
			_player_combatant.height, c.cell, c.elevation, c.height):
		return false
	return true

## Cells the given enemy combatant could move to right now — the
## same CombatGrid BFS the player's own-cell hover uses, run from
## the foe with ITS movement stats and the session occupancy set.
func _enemy_reachable(foe: Combatant) -> Array:
	var result: Array = []
	if foe == null or combat_grid == null or session == null:
		return result
	var cells := combat_grid.get_reachable_cells(foe.cell, foe.elevation,
		foe.move_budget, foe.height, foe.max_step_height,
		_blocked_for(foe.id))
	for cell in cells:
		result.append(cell)
	return result

## Executes an equipped ability against an enemy combatant (the
## prototype has no ally targeting). target_id defaults to the first
## living enemy for back-compat; the UI passes the foe picked by
## _enemy_at_click. Self-targeting abilities ignore the target. A
## successful ends_turn ability (Drowsiness) ends the turn
## immediately, per design.
func player_use_ability(ability_id: StringName,
		target_id: StringName = &"") -> Dictionary:
	var result := {"ok": false, "reason": &"not_active"}
	var cost := action_time_cost(&"ability", ability_id)
	if player_visual_busy():
		result["reason"] = &"moving"
	elif _insufficient_time(cost):
		result["reason"] = &"no_time"
	elif resolver != null:
		var tid := target_id
		if tid == &"":
			tid = _first_enemy_combatant_id()
		# Damage-dealing abilities retint the generic impact via
		# _pending_ability_fx (consumed inside _on_attack_resolved).
		var def := AbilityCatalog.ability(ability_id)
		if int(def.get("damage", 0)) > 0:
			_pending_ability_fx = ability_id
		# Snapshot the target's VFX anchors BEFORE resolving: a
		# killing blow ends the encounter synchronously inside
		# use_ability — teardown nulls session/_player_combatant
		# and strips foe combatant_ids, so a post-resolve lookup
		# would collapse the flourish onto the caster.
		var fx_pos := Vector2.ZERO
		var fx_node: Node2D = null
		if tid != &"":
			fx_node = _combatant_node(tid)
			if session != null:
				var pre_tc := session.get_combatant(tid)
				if pre_tc != null:
					fx_pos = _cell_canvas_pos(pre_tc.cell)
			elif fx_node != null and is_instance_valid(fx_node):
				fx_pos = fx_node.position
		result = resolver.use_ability(PLAYER_ID, tid, ability_id)
		if bool(result.get("ok", false)):
			_consume_action_time(cost)
			_play_ability_vfx(ability_id, result, tid, fx_pos, fx_node)
		else:
			# A rejected use never reaches attack_resolved — don't
			# let its tint leak into the next attack's feedback.
			_pending_ability_fx = &""
		if bool(result.get("ok", false)) and bool(result.get("ends_turn", false)):
			player_end_turn()
	if ui != null:
		if bool(result.get("ok", false)):
			ui.set_status("")
		else:
			ui.set_status(ui.format_reason(result.get("reason", &"invalid")))
	return result

## Themed flourish for a successfully used ability: projectile/Z's/
## burst per AbilityCatalog id, plus a red self-damage number for
## Little Sacrifice's backlash.
func _play_ability_vfx(ability_id: StringName, result: Dictionary,
		snap_tid: StringName, snap_pos: Vector2,
		snap_node: Node2D) -> void:
	if vfx == null or player == null or not is_instance_valid(player):
		return
	var caster_pos := _cell_canvas_pos(_player_combatant.cell) \
		if _player_combatant != null else player.position
	var target_pos := caster_pos
	var target_node: Node2D = null
	var tid := StringName(result.get("target_id", &""))
	if tid != &"" and tid == snap_tid:
		# Pre-resolve snapshot: survives a synchronous session
		# teardown on the killing blow.
		target_pos = snap_pos if snap_pos != Vector2.ZERO else caster_pos
		target_node = snap_node
	elif tid != &"":
		if session != null:
			var tc := session.get_combatant(tid)
			if tc != null:
				target_pos = _cell_canvas_pos(tc.cell)
		target_node = _combatant_node(tid)
	vfx.play_ability(ability_id, caster_pos, target_pos, player, target_node)
	var self_damage := int(result.get("self_damage", 0))
	if self_damage > 0:
		vfx.spawn_damage_number(player.position, self_damage,
			Color(1.0, 0.45, 0.4))
		_hurt_flash()

func refresh_highlights() -> void:
	_update_move_hover()

# ------------------------------------------------------------------
# Battle start cells (Administration Mode)
# ------------------------------------------------------------------

## Keeps the legacy `enemy` ref pointing at the first live spawned
## enemy (spawn order). Called after enemies are added or removed.
func _refresh_enemy_ref() -> void:
	enemy = null
	for foe in enemies:
		if is_instance_valid(foe) and not foe.is_queued_for_deletion():
			enemy = foe
			return

## When the room's FloorRoomSpec marks ally/enemy start cells, picks
## one random standable cell per side and relocates the combatants
## before the encounter registers them. Each enemy gets its own
## marked cell when the pool lasts; the rest keep their positions.
## The ally pick excludes every foe's final cell. Empty/unusable
## marks keep the legacy start positions. Runs only on the
## single-player path — MP never reaches start_encounter.
func _apply_battle_start_cells(room: Room) -> void:
	if _floor_manager == null or _floor_manager.active_floor == null \
			or room == null or combat_grid == null:
		return
	var spec := _floor_manager.active_floor.find_room_spec(room.room_coordinates)
	if spec == null:
		return
	var player_cell := _player_world_cell()
	var dealt := {}
	var foe_cells: Array[Vector2i] = []
	for foe in _combat_enemies:
		if foe == null or not is_instance_valid(foe):
			continue
		# Marked picks must be un-dealt, not the player's cell, and
		# not another foe's current cell (kept-position foes).
		var options := _battle_candidates(spec.enemy_cells, room,
			foe.height_units)
		var filtered: Array[Vector2i] = []
		for cell in options:
			if dealt.has(cell) or cell == player_cell:
				continue
			var occupied := false
			for other in _combat_enemies:
				if other != foe and is_instance_valid(other) \
						and other.world_cell == cell:
					occupied = true
					break
			if not occupied:
				filtered.append(cell)
		if filtered.is_empty():
			foe_cells.append(foe.world_cell)
			continue
		var pick: Vector2i = filtered[randi() % filtered.size()]
		foe.place_at_world(pick, combat_grid.stand_elevation_at(pick))
		dealt[pick] = true
		foe_cells.append(pick)
	var ally_candidates := _battle_candidates(spec.ally_cells, room,
		player.height_units if player != null else 1.0)
	for cell in foe_cells:
		ally_candidates.erase(cell)
	if not ally_candidates.is_empty():
		var ally_cell: Vector2i = ally_candidates[randi() % ally_candidates.size()]
		player.place_at(room.local_cell_coordinates(ally_cell),
			combat_grid.stand_elevation_at(ally_cell))
	for foe in _combat_enemies:
		if foe != null and is_instance_valid(foe):
			foe.face_toward_world(_player_world_cell())
			_roster_sync(foe)
	# Marked-cell picks moved foes before registration — the layout
	# caches must see the post-relocation cells.
	_mark_enemies_dirty()

## Guarantees unique, standable battle-start cells. The player keeps
## its cell; any foe sharing a taken cell OR standing on a cell that
## stopped being standable (building placed on it, a chest blocker,
## etc. — placement never checks enemy occupancy) bumps to the
## nearest free standable room cell. add_combatant rejects both
## cases, so without this a stacked roster restore or a built-on foe
## would silently fail the whole encounter registration.
func _dedupe_battle_start_cells(room: Room) -> void:
	if combat_grid == null or room == null or player == null:
		return
	var taken := {}
	taken[_player_world_cell()] = true
	var moved := false
	for foe in _combat_enemies:
		if foe == null or not is_instance_valid(foe):
			continue
		var unstandable := not combat_grid.can_stand(foe.world_cell,
			foe.height_units)
		if not taken.has(foe.world_cell) and not unstandable:
			taken[foe.world_cell] = true
			continue
		var dest := _nearest_free_battle_cell(room, foe.world_cell,
			foe.height_units, taken)
		if dest.x < 0:
			push_warning("CombatManager: no free battle-start cell for foe %d." % foe.instance_id)
			continue
		foe.place_at_world(dest, combat_grid.stand_elevation_at(dest))
		taken[dest] = true
		_roster_sync(foe)
		moved = true
	if moved:
		_mark_enemies_dirty()

## Closest standable world cell to `from` not in `taken`, scanning the
## room's cells by Chebyshev distance. Returns Vector2i(-1,-1) when
## the room has no free cell.
func _nearest_free_battle_cell(room: Room, from: Vector2i,
		height: float, taken: Dictionary) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_dist := 1 << 30
	for y in room.size.y:
		for x in room.size.x:
			var world := room.world_cell_coordinates(Vector2i(x, y))
			if world == from or taken.has(world):
				continue
			if not combat_grid.can_stand(world, height):
				continue
			var dist := CombatGrid.get_distance(world, from)
			if dist < best_dist:
				best_dist = dist
				best = world
	return best

## Standable world cells for a spec's room-local marks, filtered
## through the combat grid (blocks, occupancy rules, elevation).
func _battle_candidates(local_cells: Array[Vector2i], room: Room,
		height: float) -> Array[Vector2i]:
	var candidates: Array[Vector2i] = []
	for local in local_cells:
		var world := room.world_cell_coordinates(local)
		if combat_grid.can_stand(world, height):
			candidates.append(world)
	return candidates

func _cell_canvas_pos(world_cell: Vector2i) -> Vector2:
	var grid := player.room.grid
	var elev := combat_grid.stand_elevation_at(world_cell) if combat_grid != null else 0.0
	return grid.grid_to_screen_position(Vector2(world_cell), elev)

## Hover-driven move UX (replaces the old Move button + MOVE target
## mode):
## - Hovering the player's own cell reveals every reachable cell as a
##   marker — during ANY moment of the fight, not just the player turn.
## - On the player's turn, hovering a reachable cell lays the path
##   tiles along the route the walk animation will take; hovering an
##   unreachable cell shows nothing.
## - IDLE hovering an enemy's exact cell marks it with the enemy
##   target tile AND lays its reachable cells with the enemy path
##   tile — the foe-side mirror of the player's own-cell hover.
## - ATTACK mode marks only VALID targets of the armed ability;
##   ALLY mode marks the player's own cell.
## Runs every frame but early-outs on _hover_sig so the sprite
## rebuild inside set_markers/set_preview only happens on change.
func _update_move_hover() -> void:
	if highlights == null:
		return
	var active := session != null and session.state == CombatSession.State.ACTIVE \
		and ui != null and combat_grid != null and player != null \
		and player.room != null
	if not active:
		if _hover_sig != "":
			_hover_sig = ""
			highlights.set_markers([])
			highlights.set_preview([])
		return
	_update_move_hover_at(ui.world_cell_at_mouse())

## The hover visuals for one world cell, split out so tests can
## inject a cell directly (warp_mouse is a no-op headless).
func _update_move_hover_at(hover_cell: Vector2i) -> void:
	var player_cell := _player_world_cell()
	# Reachable markers only while pointing at the player's exact
	# cell — neighbours of the avatar don't count.
	var hovering_avatar := hover_cell == player_cell
	var my_turn := player_turn_active()
	var can_move := _player_combatant != null \
		and not player_visual_busy() \
		and player_move_cells_remaining() > 0 \
		and not _insufficient_time(MOVE_TIME_PER_CELL)
	# Reachable cells are only needed for the avatar-hover markers or
	# a player-turn path preview — skip the BFS otherwise.
	var need_reach := can_move and ui.target_mode == CombatUI.TargetMode.IDLE \
		and (hovering_avatar or my_turn)
	var reachable := _display_reachable() if need_reach else {}
	# Valid targets feed the marker build below; foe positions feed
	# the signature. foe_sig is cached on _layout_version (bumped by
	# enemy moves/defeats) so the per-frame string rebuild only
	# happens when a foe actually moved or died.
	var foe_sig := _current_foe_sig()
	var sig := "%s|%s|%s|%s|%s|%s|%s" % [str(hover_cell), str(player_cell),
		str(ui.target_mode), str(ui.armed_ability), str(ui.hovered_ability),
		str(my_turn), foe_sig + str(reachable.keys())]
	if sig == _hover_sig:
		return
	_hover_sig = sig
	# Valid targets + living-enemy cells feed the signature: the
	# player can WASD-step while a targeting mode is armed and foes
	# shift on their turns, so position-dependent markers must
	# invalidate even when the hover cell itself hasn't moved. The
	# per-foe validity checks (range + LOS) only run when the
	# signature actually changed — they're a pure function of the
	# cells/mode/ability the sig already captures.
	var attack_targets: Array[Combatant] = []
	if ui.target_mode == CombatUI.TargetMode.ATTACK:
		for c in session.combatants:
			if c.team == ENEMY_TEAM and c.is_alive() and _is_valid_target(c):
				attack_targets.append(c)
	var markers: Array = []
	# Skill preview: hovering a hotbar slot previews THAT ability;
	# otherwise the armed ability previews itself. Enemy abilities
	# lay the skill tile on every in-range cell and the enemy tile
	# on genuinely valid targets (skipped when ATTACK mode already
	# marks the same set). Self abilities mark the player's cell —
	# only on hover, since ALLY mode already tiles it when armed.
	var preview_id := ui.hovered_ability
	if preview_id == &"":
		preview_id = ui.armed_ability
	var preview_def := AbilityCatalog.ability(preview_id) \
		if preview_id != &"" else {}
	if not preview_def.is_empty() and _player_combatant != null \
			and combat_grid != null:
		var preview_range := int(preview_def.get("range", 0))
		if preview_range <= 0:
			if ui.armed_ability != preview_id:
				markers.append(_cell_marker(player_cell,
					_skill_preview_tile, Color(0.4, 0.7, 1.0, 0.4)))
		else:
			for cell in combat_grid.get_range_cells(
					player_cell, preview_range,
					StringName(preview_def.get("range_shape", &"square"))):
				# No tiles on furniture/blocked cells — only cells
				# the player's footprint could actually stand on.
				if cell != player_cell and combat_grid.can_stand(
						cell, _player_combatant.height):
					markers.append(_cell_marker(cell, _skill_preview_tile,
						Color(1, 1, 1, 0)))
			var armed_attack := ui.target_mode == CombatUI.TargetMode.ATTACK \
				and ui.armed_ability == preview_id
			if not armed_attack:
				for c in _valid_targets_for(preview_id):
					markers.append(_cell_marker(c.cell, _enemy_target_tile,
						Color(0.95, 0.3, 0.3, 0.4)))
	if ui.target_mode == CombatUI.TargetMode.ALLY:
		# Self/no-range ability armed: the player's own cell is the
		# only valid target — mark it with the ally tile.
		markers.append(_cell_marker(player_cell, _ally_target_tile,
			Color(0.4, 0.7, 1.0, 0.4)))
	elif ui.target_mode == CombatUI.TargetMode.ATTACK:
		# Only genuinely valid targets get the enemy tile — the same
		# set _valid_target_at_click resolves.
		for c in attack_targets:
			markers.append(_cell_marker(c.cell, _enemy_target_tile,
				Color(0.95, 0.3, 0.3, 0.4)))
	elif hovering_avatar and not reachable.is_empty():
		for cell in reachable:
			markers.append(_cell_marker(cell, _walkable_tile,
				Color(0.3, 0.9, 0.4, 0.28)))
	else:
		# IDLE: hovering an enemy's exact cell marks it AND lays
		# every cell it could move to — the foe-side mirror of
		# the player's own-cell hover.
		var hovered_enemy := _enemy_at_click(hover_cell, 0)
		if hovered_enemy != null:
			markers.append(_cell_marker(hovered_enemy.cell,
				_enemy_target_tile, Color(1.0, 1.0, 1.0, 0.55)))
			for cell in _enemy_reachable(hovered_enemy):
				markers.append(_cell_marker(cell, _enemy_path_tile,
					Color(1, 1, 1, 0)))
	highlights.set_markers(markers)
	var preview: Array = []
	if ui.target_mode == CombatUI.TargetMode.IDLE and my_turn \
			and can_move and reachable.has(hover_cell) \
			and _path_tile != null:
		var path := _path_for_dest(hover_cell)
		# Skip index 0 — that's the player's own cell.
		for i in range(1, path.size()):
			preview.append(_cell_marker(path[i], _path_tile,
				Color(1, 1, 1, 0)))
	highlights.set_preview(preview)

## "id@cell;" signature of living enemy combatants, rebuilt only
## when _layout_version moved (enemy moves/defeats bump it). Feeds
## _update_move_hover_at's change signature.
func _current_foe_sig() -> String:
	if _foe_sig_version != _layout_version:
		_foe_sig = ""
		if session != null:
			for c in session.combatants:
				if c.team == ENEMY_TEAM and c.is_alive():
					_foe_sig += "%s@%s;" % [c.id, c.cell]
		_foe_sig_version = _layout_version
	return _foe_sig

## Marker dict for one world cell: canvas pos plus the cell's surface
## z-depth so textured markers occlude like normal tiles. The color
## is only a fallback tint when the texture is missing.
func _cell_marker(world_cell: Vector2i, texture: Texture2D,
		tint: Color) -> Dictionary:
	var elev := combat_grid.stand_elevation_at(world_cell) \
		if combat_grid != null else 0.0
	var depth := 0
	var block_layer := player.block_layer if player != null else null
	if block_layer != null:
		depth = clampi(block_layer.depth_for_cell(
			world_cell - block_layer.cell_origin, elev), -4096, 4096)
	return {
		"pos": _cell_canvas_pos(world_cell),
		"depth": depth,
		"texture": texture,
		"color": tint,
	}

# ------------------------------------------------------------------
# Enemy spawning (prototype, single-player only)
# ------------------------------------------------------------------

## Spawns an enemy on an explicit room-local cell. Used by tests and
## debug tooling; the game uses spawn_prototype_enemy() and the
## Administration Mode spawn director. enemy_id selects the
## EnemyCatalog entry (&"" = legacy slime defaults); catalog fields
## (art root, display name, HP) are applied BEFORE add_child so
## CombatEnemy._ready builds the right sprites.
func spawn_enemy_at(room: Room, local_cell: Vector2i,
		enemy_id: StringName = &"") -> CombatEnemy:
	_prune_enemies()
	if room == null or room.block_layer == null or room.grid == null:
		return null
	var world_cell := room.world_cell_coordinates(local_cell)
	if world_cell == _player_world_cell():
		push_warning("CombatManager: enemy spawn cell is the player's cell.")
		return null
	for foe in enemies:
		if is_instance_valid(foe) and not foe.death_pending \
				and foe.world_cell == world_cell:
			push_warning("CombatManager: enemy spawn cell %s is occupied." % world_cell)
			return null
	var probe := _room_grid_for(room)
	if not probe.can_stand(world_cell, 2.0):
		push_warning("CombatManager: enemy spawn cell %s is not standable." % world_cell)
		return null
	var foe := _spawn_enemy_node(room, world_cell, probe, enemy_id)
	enemies.append(foe)
	_mark_enemies_dirty()
	_refresh_enemy_ref()
	foe.face_toward_world(_player_world_cell())
	_roster_sync(foe)
	return foe

## Builds a CombatEnemy node for a validated world cell: room/grid
## refs, instance id, catalog def applied BEFORE add_child so
## CombatEnemy._ready builds the right sprites. Shared by
## spawn_enemy_at (which then registers + roster-syncs) and the
## floor-switch roster restore (which reuses the persisted
## instance_id instead).
func _spawn_enemy_node(room: Room, world_cell: Vector2i,
		probe: CombatGrid, enemy_id: StringName) -> CombatEnemy:
	var foe := CombatEnemy.new()
	foe.name = "CombatEnemy"
	foe.room = room
	foe.room_coordinates = room.room_coordinates
	foe.grid = room.grid
	foe.block_layer = room.block_layer
	foe.world_cell = world_cell
	foe.elevation = probe.stand_elevation_at(world_cell)
	foe.instance_id = _next_enemy_instance_id
	_next_enemy_instance_id += 1
	_apply_enemy_def(foe, enemy_id)
	add_child(foe)
	return foe

## Applies an EnemyCatalog def to a fresh CombatEnemy (before it
## enters the tree). &"" and unknown ids keep the legacy slime
## defaults — every pre-catalog spawn path behaves identically.
func _apply_enemy_def(foe: CombatEnemy, enemy_id: StringName) -> void:
	if enemy_id == &"" or not EnemyCatalog.has(enemy_id):
		return
	foe.enemy_id = enemy_id
	foe.display_name = EnemyCatalog.display_name(enemy_id)
	foe.max_hp = EnemyCatalog.hp(enemy_id)
	foe.blocks_tall = int(EnemyCatalog.def(enemy_id).get("blocks_tall", 1))

## Picks a standable cell a few steps from the player and spawns the
## prototype enemy there. Returns null when no suitable cell exists.
func spawn_prototype_enemy() -> CombatEnemy:
	if player == null or player.room == null:
		return null
	var local := _find_enemy_cell(player.room)
	if local.x < 0:
		push_warning("CombatManager: no standable enemy spawn cell found; prototype enemy not spawned.")
		return null
	var spawned := spawn_enemy_at(player.room, local)
	if spawned != null:
		# Only the real game spawn wanders — test fixtures calling
		# spawn_enemy_at directly stay put for deterministic asserts.
		wander_enabled = true
		_wander_cooldown = randf_range(WANDER_MIN_DELAY, WANDER_MAX_DELAY)
	return spawned

## Debug/chat summon ("/summon <enemy>"): places an enemy on the
## first standable cardinal cell starting at the player's facing
## direction, then perpendiculars, then behind. enemy_id selects the
## EnemyCatalog entry (&""/unknown = legacy slime defaults). Multiple
## summons are allowed — every live enemy in the room joins the next
## encounter. Returns a short player-facing message. Refuses during
## combat and in multiplayer.
func summon_enemy_in_front(enemy_id: StringName = &"") -> String:
	_prune_enemies()
	if session != null:
		return "Can't summon during combat."
	if player == null or not is_instance_valid(player) or player.room == null:
		return "No player in the world."
	if not _mp_allows_combat():
		return "Summoning is single-player only."
	var room := player.room
	if room.block_layer == null or room.grid == null:
		return "Room isn't ready."
	var front := player.facing_direction
	var probe := _room_grid_for(room)
	var dirs: Array[Vector2i] = [front, Vector2i(-front.y, front.x),
		Vector2i(front.y, -front.x), -front]
	# Occupancy set once for all four candidate dirs (the old code
	# scanned every enemy per direction).
	var taken := _occupied_cells_for()
	for dir in dirs:
		var local := room.local_cell_coordinates(_player_world_cell() + dir)
		if local.x < 0 or local.y < 0 or local.x >= room.size.x \
				or local.y >= room.size.y:
			continue
		if not room.has_footprint_cell(local):
			continue
		var world_cell := room.world_cell_coordinates(local)
		if world_cell == _player_world_cell():
			continue
		if taken.has(world_cell):
			continue
		if not probe.can_stand(world_cell, 2.0):
			continue
		var spawned := spawn_enemy_at(room, local, enemy_id)
		if spawned == null:
			continue
		spawned.face_toward_world(_player_world_cell())
		# Summoned enemies behave like the prototype spawn: they
		# ambiently wander until fought.
		wander_enabled = true
		_wander_cooldown = randf_range(WANDER_MIN_DELAY, WANDER_MAX_DELAY)
		var display := "Slime" if enemy_id == &"" \
			else EnemyCatalog.display_name(enemy_id)
		return "%s summoned." % display
	return "No standable cell in front of you."

func _find_enemy_cell(room: Room) -> Vector2i:
	var probe := _room_grid_for(room)
	var player_world := _player_world_cell()
	var preferred := player_world + Vector2i(3, 0)
	var best := Vector2i(-1, -1)
	var best_score := 1 << 30
	for y in room.size.y:
		for x in room.size.x:
			var local := Vector2i(x, y)
			if room.has_footprint_cell(local) == false:
				continue
			var world_cell := room.world_cell_coordinates(local)
			if world_cell == player_world:
				continue
			if not probe.can_stand(world_cell, 2.0):
				continue
			var dist := CombatGrid.get_distance(world_cell, player_world)
			if dist < 3 or dist > 6:
				continue
			var score := CombatGrid.get_distance(world_cell, preferred) * 10 - dist
			if score < best_score:
				best_score = score
				best = local
	return best

# ------------------------------------------------------------------
# Live-enemy roster (in-memory persistence across floor switches)
# ------------------------------------------------------------------

## Floor bucket key for roster writes: the active floor's id, or &""
## for bare fixtures with no FloorManager (they can never trigger a
## floor_switched restore anyway).
func _roster_floor_key() -> StringName:
	if _floor_manager != null and _floor_manager.active_floor != null:
		return _floor_manager.active_floor.floor_id
	return &""

## Floor-level roster bucket {"floor_ref", "rooms"}; created on
## demand. floor_ref pins the Floor instance so a delete+recreate
## under the same id can't inherit stale enemies (_prune_roster).
func _roster_floor_entry(floor_id: StringName,
		create := false) -> Dictionary:
	var entry: Dictionary = _enemy_roster.get(floor_id, {})
	if entry.is_empty() and create:
		var floor_ref: Floor = null
		if _floor_manager != null and _floor_manager.active_floor != null \
				and _floor_manager.active_floor.floor_id == floor_id:
			floor_ref = _floor_manager.active_floor
		entry = {"floor_ref": floor_ref, "rooms": {}}
		_enemy_roster[floor_id] = entry
	return entry

## Room-level bucket {"enemies"} inside a floor entry.
func _roster_room_entry(floor_id: StringName, coords: Vector2i,
		create := false) -> Dictionary:
	var floor_entry := _roster_floor_entry(floor_id, create)
	if floor_entry.is_empty():
		return {}
	var rooms: Dictionary = floor_entry["rooms"]
	var room_entry: Dictionary = rooms.get(coords, {})
	if room_entry.is_empty() and create:
		room_entry = {"enemies": []}
		rooms[coords] = room_entry
	return room_entry

## Upserts the roster record mirroring a live foe — the single write
## path for spawn, wander-hop commit, combat move/relocation, and
## facing changes. Records persist while the foe lives; death calls
## _roster_remove instead. No-op for unrostered foes or foes whose
## room is already gone.
func _roster_sync(foe: CombatEnemy) -> void:
	if foe == null or foe.instance_id == 0 or foe.room == null \
			or not is_instance_valid(foe.room):
		return
	var room_entry := _roster_room_entry(
		_roster_floor_key(), foe.room_coordinates, true)
	var records: Array = room_entry["enemies"]
	var local := foe.room.local_cell_coordinates(foe.world_cell)
	for rec in records:
		if int(rec.get("instance_id", 0)) == foe.instance_id:
			rec["enemy_id"] = _foe_catalog_id(foe)
			rec["local"] = local
			rec["elevation"] = foe.elevation
			rec["facing"] = foe.facing
			return
	records.append({
		"instance_id": foe.instance_id,
		"enemy_id": _foe_catalog_id(foe),
		"local": local,
		"elevation": foe.elevation,
		"facing": foe.facing,
	})

## Removes a foe's roster record — the death path. Scans every floor
## bucket because records stay keyed under the floor they spawned on,
## which may not be the active one.
func _roster_remove(foe: CombatEnemy) -> void:
	if foe == null or foe.instance_id == 0:
		return
	for floor_id in _enemy_roster:
		var rooms: Dictionary = _enemy_roster[floor_id].get("rooms", {})
		for coords in rooms:
			var records: Array = rooms[coords].get("enemies", [])
			for i in range(records.size() - 1, -1, -1):
				if int(records[i].get("instance_id", 0)) == foe.instance_id:
					records.remove_at(i)
					return

## Drops roster buckets whose floor was deleted — or deleted and
## recreated under the same id (floor_ref identity check catches
## both). For the ACTIVE floor only, also drops room entries whose
## room no longer exists (admin delete_room). Inactive floors can't
## be room-validated — their worlds aren't loaded — so stale room
## entries there are dropped lazily by _restore_roster on reload.
## Runs from _update_enemy_spawns; cheap while the roster is small.
func _prune_roster() -> void:
	if _enemy_roster.is_empty() or _floor_manager == null:
		return
	var active := _floor_manager.active_floor
	var world := get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld
	for floor_id in _enemy_roster.keys():
		if floor_id == &"":
			continue
		var floor_entry: Dictionary = _enemy_roster[floor_id]
		var floor_ref: Floor = floor_entry.get("floor_ref")
		var current := _floor_manager.get_floor(floor_id)
		if floor_ref == null or current == null or current != floor_ref:
			_enemy_roster.erase(floor_id)
			continue
		if current == active and world != null:
			var rooms: Dictionary = floor_entry.get("rooms", {})
			for coords in rooms.keys():
				if world.get_room(coords) == null:
					rooms.erase(coords)

## Rebuilds the freshly materialized floor's live enemies from its
## roster bucket after a floor switch freed every Room node. Each
## record respawns at its stored room-local cell with its catalog id
## and facing. Cells are validated against the REBUILT layout —
## footprint/can_stand/player-cell/occupancy failures skip the spawn
## with a warning, never silently relocate; room entries that no
## longer exist are dropped so a re-added room reseeds cleanly.
func _restore_roster(floor_def: Floor) -> void:
	if floor_def == null:
		return
	var floor_entry := _roster_floor_entry(floor_def.floor_id)
	if floor_entry.is_empty():
		return
	var rooms: Dictionary = floor_entry.get("rooms", {})
	if rooms.is_empty():
		return
	var world := get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld
	if world == null:
		return
	for coords in rooms.keys():
		var room := world.get_room(coords)
		var room_entry: Dictionary = rooms[coords]
		if room == null or not is_instance_valid(room):
			rooms.erase(coords)
			continue
		for rec in room_entry.get("enemies", []):
			_restore_roster_enemy(room, rec)

func _restore_roster_enemy(room: Room, rec: Dictionary) -> void:
	var local: Vector2i = rec.get("local", Vector2i(-1, -1))
	var world_cell := room.world_cell_coordinates(local)
	var probe := _room_grid_for(room)
	var reason := ""
	if local.x < 0 or local.y < 0 \
			or not room.has_footprint_cell(local):
		reason = "cell outside the room footprint"
	elif world_cell == _player_world_cell():
		reason = "cell is the player's cell"
	elif not probe.can_stand(world_cell, 2.0):
		reason = "cell is not standable"
	elif _occupied_cells_for(room).has(world_cell):
		reason = "cell is occupied"
	if reason != "":
		push_warning("CombatManager: roster enemy %s not restored in %s — %s." % [
			str(rec.get("enemy_id", "?")), str(room.room_coordinates), reason])
		return
	var foe := _spawn_enemy_node(room, world_cell, probe,
		StringName(rec.get("enemy_id", &"")))
	if foe == null:
		return
	# Restore the persisted identity + facing; the node spawn assigned
	# a fresh instance_id, so roll the counter past the restored one.
	var rec_id := int(rec.get("instance_id", 0))
	if rec_id > 0:
		foe.instance_id = rec_id
		_next_enemy_instance_id = maxi(_next_enemy_instance_id, rec_id + 1)
	enemies.append(foe)
	_mark_enemies_dirty()
	_refresh_enemy_ref()
	var facing: Vector2i = rec.get("facing", Vector2i(0, 1))
	if facing != Vector2i.ZERO:
		foe._set_facing(facing)
	_roster_sync(foe)

# ------------------------------------------------------------------
# Lifecycle safety
# ------------------------------------------------------------------

## Floor switches invalidate every room-scoped ref the encounter
## used; end any active fight and despawn every live enemy NODE —
## the roster keeps their records keyed by floor/room coordinates,
## and _restore_roster rebuilds the NEW floor's set against its
## freshly materialized rooms. Enemies belonging to other floors
## stay parked in their own roster buckets until that floor reloads.
func _on_floor_switched(floor_def: Floor) -> void:
	if session != null:
		session.end_encounter()
	# A floor switch re-places the player anyway; this also clears any
	# in-flight combat walk so combat_move_active can't get stuck.
	if player != null:
		player.snap_to_surface()
	for foe in enemies.duplicate():
		if is_instance_valid(foe):
			foe.queue_free()
	enemies.clear()
	enemy = null
	_combat_enemies.clear()
	_foe_combatants.clear()
	_room_grids.clear()
	_pending_spawns.clear()
	_hostile_pending_room = null
	_room_foes_cache.clear()
	_room_foes_dirty = true
	_enemy_layout_version += 1
	_nearest_foe = null
	_nearest_foe_version = -1
	_clear_victory_chest()
	_restore_roster(floor_def)
