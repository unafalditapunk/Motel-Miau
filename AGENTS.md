# Miau Motel — Agent Notes

Godot 4.7 project (GDScript). Isometric 64×32 tiles via `IsometricGrid` resource.

## Running tests headless

Godot binary: `C:\Users\Mauro\Downloads\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe`

Run the whole suite (deterministic reporting order, nonzero exit on
failure). Tests run in PARALLEL — each is an independent Godot process
with its own `user://smoke_*` scratch save dir, so they must never
share save paths:

```
.\run_tests.ps1                 # Windows PowerShell; -Godot <path> or $env:GODOT to override
.\run_tests.sh                  # bash; GODOT=/path/to/godot ./run_tests.sh [filter]

$env:JOBS = "4"                 # or JOBS=4 ./run_tests.sh — default: CPU count, capped at 8
.\run_tests.ps1 -Jobs 1         # sequential fallback
```

Both runners also FAIL a test that logs an engine `ERROR:` /
`SCRIPT ERROR:` / `Parse Error:` line even when its SMOKE marker says
OK — Godot's exit code does not reflect runtime error logging, so this
gate is what makes a green suite trustworthy. A narrow allowlist in each
runner (`$AllowedErrorPatterns` in `run_tests.ps1`, `ALLOWED_ERROR_RES`
in `run_tests.sh`, kept in sync) covers the validation/refusal messages
tests deliberately provoke (corrupt saves, rejected ops, headless RPC,
and bare fixtures' clamped `z_index`). Defect classes — duplicate signal
connects, freed-instance access, type/parse errors — are intentionally
NOT allowlisted, so they fail the run. Add narrow patterns only.

Or a single test:

```
godot --headless --path <project> -s res://Scripts/Test/<TestName>.gd
```

Smoke tests (SceneTree scripts in `Scripts/Test/`): PlayerFixtureGroupSmokeTest,
CameraSmokeTest, RoomSceneGroupSmokeTest,
MainRoomWorldSmokeTest,
RoomGraphGroupSmokeTest, TileGroupSmokeTest,
BuildingCatalogSmokeTest, BuildingUiSmokeTest, FloorCoreGroupSmokeTest,
FloorWorldGroupSmokeTest, FloorSimGroupSmokeTest,
FloorNetGroupSmokeTest,
PortalGroupSmokeTest,
CreationModeSmokeTest,
TransitionOverlaySmokeTest,
AvatarPanelSmokeTest, CombatCoreGroupSmokeTest,
CombatEncounterGroupSmokeTest,
DayNightCycleSmokeTest,
RoomLightingSmokeTest,
CombatVfxSmokeTest, AdministrationSmokeTest,
EnemyRosterSmokeTest, HostileSpawnSmokeTest,
FloorGeometrySmokeTest, LootRollerSmokeTest,
MipmapsSmokeTest.
Each prints `<NAME>_SMOKE: OK`. Tests that touch the filesystem redirect
`RoomSaveSystem.save_dir`/`FloorSaveSystem.save_root` to a
`user://smoke_*` scratch dir so they never write to the real saves.

Consolidated clusters: related tests can share ONE Godot process via
the `SmokeTestModule` pattern (`Scripts/Test/SmokeTestModule.gd`,
RefCounted) — each member keeps its assertions in a `*Module.gd`
(module gets `tree`/`group_mode`/`failures`/`report()`/`teardown()`
from the base; `teardown()` MUST free every node it added), the
original `*SmokeTest.gd` file becomes a thin SceneTree wrapper so it
stays independently executable, and a `*GroupSmokeTest.gd` runner
hosts the modules sequentially (SETTLE_FRAMES between them so
queue_free'd fixtures exit cleanly) and prints per-member
`[Name] OK/FAILED` lines plus a `<CLUSTER>_SMOKE:` group marker.
First cluster: TileGroupSmokeTest hosts TileSmokeTestModule +
TileVariantSmokeTestModule + CarpetSmokeTestModule; second:
FloorCoreGroupSmokeTest hosts FloorSmokeTestModule +
FloorManagementSmokeTestModule (the floor-core pair — pure
FloorManager + scratch RoomWorld, no WorldBootstrap); third:
FloorWorldGroupSmokeTest hosts FloorPanelSmokeTestModule
(WorldBootstrap UI) + FloorPersistenceSmokeTestModule (heavy
save/load round-trips — each module owns a distinct
FloorSaveSystem.save_root scratch, so one module can never read
another's test data); fourth: FloorNetGroupSmokeTest hosts
FloorOpsSmokeTestModule + FloorTransitionSmokeTestModule (the
multiplayer pair — each boots WorldBootstrap + SERVER/CLIENT
MultiplayerManager nodes with NO real ENet peer; teardown frees
_mm/_client_mm BEFORE their worlds so group membership, _world
refs and signal connections die with the nodes); fifth:
PortalGroupSmokeTest hosts PortalSmokeTestModule (single-player
WorldBootstrap, multi-stage portal trigger/chain/editor) +
PortalTransitionSmokeTestModule + PortalLifecycleSmokeTestModule
(both SERVER MultiplayerManager + replica worlds; orphan
WorldBootstrap stubs are tracked and free()d since they never
enter the tree); sixth: PlayerFixtureGroupSmokeTest hosts
PrototypeSmokeTestModule + PlayerCollisionSmokeTestModule +
PlayerDirectionSmokeTestModule (the trivial .tscn fixture trio —
VisualStyleTest/CollisionTest/PlayerDirectionTest scenes, zero
save dirs and zero globals; teardown queue_free's the whole
fixture scene); seventh: RoomSceneGroupSmokeTest hosts
RoomWorldSmokeTestModule + RoomTransitionSmokeTestModule (both
boot the same RoomWorldTest.tscn fixture — 3x3 room grid, camera,
player; each module redirects RoomSaveSystem.save_dir +
FloorSaveSystem.save_root to its own scratch root as lifecycle
plumbing since RoomWorld save paths must never see another
module's dirs); eighth: RoomGraphGroupSmokeTest hosts
RoomLayoutSmokeTestModule + RoomConnectionSmokeTestModule +
RoomNeighborhoodSmokeTestModule + SaveIntegritySmokeTestModule
(the code-built RoomWorld graph cluster — no .tscn fixtures, no
WorldBootstrap; each module owns a distinct
RoomSaveSystem.save_dir scratch — RoomNeighborhood gained one in
initialize() since the standalone never set a save dir — and
SaveIntegrity keeps its verbatim save_dir restore, made redundant
but harmless by the runner's static snapshot/restore); ninth:
CombatCoreGroupSmokeTest hosts CombatGridSmokeTestModule +
CombatSessionSmokeTestModule + MutantCursedSmokeTestModule (the
pure-combat cluster — code-built Room/BlockLayer fixtures, no
WorldBootstrap; sessions/resolvers/skillsets are RefCounted so
the only node teardown is the fixture Room; MutantCursed keeps
its verbatim save_root/save_dir save+restore and its transient
CharacterProgression/DisciplinePanel/CombatManager nodes are
queue_free'd inline — CombatManager.any_active(self) became
any_active(tree) since the module is not a SceneTree); tenth:
CombatEncounterGroupSmokeTest hosts CombatEncounterSmokeTestModule
+ MultiEnemyCombatSmokeTestModule + CombatHotbarSmokeTestModule +
EnemyWanderSmokeTestModule + DebugChatSmokeTestModule (the
live-encounter cluster — the first four share the 8x8 code-built
Room/BlockLayer fixture with a real Player + CombatManager each;
enemies are children of their own manager so teardown frees the
whole encounter, the 3600s enemy_turn_delay coroutine never fires,
and hit-stop is gated off under --headless; Hotbar and DebugChat
keep their verbatim save_root/save_dir redirects to distinct
smoke_combat_hotbar / smoke_debug_chat scratch dirs; DebugChat's
any_open(self) became any_open(tree)); eleventh:
FloorSimGroupSmokeTest hosts WorldSnapshotSmokeTestModule +
SpawnPointSmokeTestModule + BuildOpsSmokeTestModule +
StructuralGuardSmokeTestModule + ServerPersistenceSmokeTestModule +
StructuralOpsSmokeTestModule (the floor-simulation cluster, ordered
by ascending lifecycle weight — three pure FloorManager+RoomWorld
code-built sims, then the bare MultiplayerManager CLIENT-stub guard
(is_client(self) became is_client(tree)), then the two modules that
boot a real WorldBootstrap.tscn; ServerPersistence and StructuralOps
teardown() now frees the _net_world/_world the standalones dropped
via quit(), and every module keeps its own SCRATCH_ROOT under
FloorSaveSystem.save_root). The
standalone
Tile*/Floor*/Portal*/Player*/WorldSnapshot/SpawnPoint/BuildOps/
Structural*/ServerPersistence/SaveIntegrity/
Combat*/EnemyWander/DebugChat/MultiEnemySmokeTest wrappers remain
for single-test runs;
`-- reverse` on a group runner checks order independence. Module
teardown must free EVERY node it added — including nodes never
parented to the tree (e.g. FloorManagement's restart-simulation
FloorManager, freed via free() not queue_free). Member modules must
set their own save-dir scratch paths in initialize() and never rely
on another module's state.

Static-state isolation: group runners snapshot
`FloorSaveSystem.save_root`, `RoomSaveSystem.save_dir` and
`AvatarCatalog.selection_path` via
`SmokeTestModule.snapshot_statics()` immediately before each
module's `initialize()`, and restore them via
`SmokeTestModule.restore_statics()` only AFTER that module's
`teardown()` AND the settle frames have completed — so
`_exit_tree → save_game` hooks still see the finished module's own
scratch dirs. Restoration runs on every exit path (pass, member
failure, or the MAX_MODULE_FRAMES timeout) because it lives in the
runner's settle countdown, not in module code. Standalone wrappers
never call these helpers, so single-test behavior is unchanged.
Snapshot/restore accesses the statics through `load()`+`get()`/`set()`
on each GDScript resource (no class_name dependency); a missing
script push_errors loudly rather than skipping silently.

## Combat (prototype, single-player only)

Turn-based combat lives in `Scripts/Combat/`:

- `CombatGrid` (RefCounted): read-only tactical queries over the
  existing BlockLayer — cardinal BFS reachability, `get_path`
  (ordered world-cell route incl. both endpoints, deterministic
  tie-break via BFS discovery order; shares `_search` with
  get_reachable_cells so rules can't diverge), Chebyshev distance,
  `get_range_distance`/`get_range_cells` (per-ability `range_shape`:
  "square" Chebyshev default, "diamond" Manhattan — Frenzy and
  Putrid Phlegm use diamond so their previews/targeting draw as
  iso diamonds; note diamond range 1 = orthogonal adjacency only,
  diagonals don't count),
  logical grid LOS, radius/line/cross AoE. All cells are WORLD cells
  (`room.cell_origin + local`); elevation = cell surface.
- `Combatant`/`CombatSession`/`CombatActionResolver` (RefCounted):
  pure simulation — registration-order turns, session-level occupancy
  separate from BlockLayer, stable StringName reason codes. No nodes,
  no UI, no real time. There is NO per-turn action-count limit: the
  player's 15s turn clock lives in CombatManager; `act_used`/
  `move_used` are still written on success as bookkeeping (enemy AI
  reads `act_used` to avoid double attacks). Movement DOES have a
  deterministic per-turn cap: `Combatant.move_cells_used` accumulates
  path cost across every move command and `CombatActionResolver.move`
  rejects with `&"move_allowance"` past `move_budget` (player 3 cells
  via `PLAYER_MOVE_BUDGET`, enemies 4 via `MOVE_BUDGET` or their
  catalog `move_budget`); both reset in `reset_turn()` each turn.
- `CombatManager` (Node2D, group `combat_managers`, child of
  WorldBootstrap): the only integration point. Spawns one prototype
  `CombatEnemy` in the entry room on single-player boots only
  (`_net_args.is_empty()`); net peers never spawn and
  `try_interact` refuses while a MultiplayerManager mode is active.
  Encounters support MULTIPLE enemies: every live enemy in the
  player's room joins the fight (`_enemies_in_room`), each gets its
  own `Combatant` with id `enemy`, `enemy_2`, ... in spawn order
  (assigned to `CombatEnemy.combatant_id`), its own turn
  (`enemy_take_turn(id)` — no-arg defaults to the first living foe),
  and its own HP bar entry in the UI (`enemy_combatants()`). The
  legacy `enemy`/`_enemy_combatant`/`enemy_combatant()` accessors
  still point at the FIRST foe for back-compat; `enemies` is the
  tracked array and `_prune_enemies()` drops nodes that were freed
  or queued for deletion outside the manager. E within Chebyshev
  range 2 of the NEAREST enemy starts the encounter; click targeting
  picks the living foe nearest the cursor (`_enemy_at_click`).
  `CombatManager.
  any_active(tree)` is the input lock checked by Player movement,
  BlockPlacementController, FloorPanel, AvatarPanel, and FloorEditor.
- `CombatUI` (CanvasLayer): the façade. Its widgets are standalone
  classes under `Scripts/Combat/`: `AbilityToolbar` (bottom-center
  hotbar), `CombatTurnBanner` (top-center turn banner), `TurnRoster`
  (left-edge turn order), `HealthOrb` + `Hourglass` (corner readouts),
  plus shared `EdgyDigits` (pixel digit rows) and `PixelHpBar`
  (chunked HP bar). `CombatUI` owns begin/refresh/input routing and
  forwards. Battle toolbar bottom-center — the
  chrome is `Assets/UI/Sprites/toolbar/toolbar.png`, a 576x64 strip
  of nine identical 64px slot cells shown at half scale (32px);
  `AbilityToolbar.build_slots` crops it via `AtlasTexture.region` to
  the equipped count (hard cap 9 = the number-key range) and sizes
  the toolbar to match. One slot per EQUIPPED ability; number keys
  1-9 + click select; `AbilitySlotButton` (inner class of
  `AbilityToolbar`) builds a
  structured custom tooltip; Esc cancels targeting; the armed slot
  keeps its highlight until another pick or a successful use). The
  old top-left info panel is GONE — replaced by two widgets:
  a transient turn BANNER top-center (`CombatTurnBanner`, exposed as
  `_banner`; a bare floating
  Label — no panel chrome, thick dark outline for legibility —
  `PixelUi.style_title` 16px) showing "Combat started!" on
  `begin()` (the opening turn is pre-seeded via `banner.seed_turn()`
  so it never also fires "My turn!"), "My turn!" on each player
  `turn_changed`, and
  "Enemy turn…" once per enemy phase (consecutive enemy turns
  don't re-announce; `CombatTurnBanner.announce_turn` dedupes on
  id+round key); it holds ~1.2s then fades 0.4s via its own tween,
  one at a time. `set_status` (hit lines, "Not enough time.") is
  currently a NO-OP stub — the banner is reserved for turn
  announcements; callers stay wired for a future message area. And a turn-ORDER ROSTER on the left edge
  (`TurnRoster`, exposed as `_roster`; top → just above the health orb): one ~46px row per
  LIVING combatant ordered current-actor-first then
  `session.turn_order` sequence (`TurnRoster.rebuild`, sig-gated on
  id list so refresh() spam doesn't rebuild); each row is a flat
  dark framed box with a thin HP bar across the top (green→red by
  fraction, updated per-frame in `TurnRoster.update_roster`, which also
  evicts dead rows between refreshes) and a portrait: the
  SOUTH-WEST idle frame via `portrait_texture()` on
  Player/CombatEnemy (static art, not the live clip). Sprites for
  2-block-tall combatants (player `height_units >= 2`, foe
  `blocks_tall >= 2` — EnemyCatalog `blocks_tall` field, all
  current mobs = 1) get `TurnRoster._portrait_crop` (via
  `TextureCropUtil.portrait_crop`) keeping only the top
  `ROSTER_CROP_TOP` (0.5) as a SQUARE window horizontally
  centered on the bust's opaque bbox (avatars stand off-center
  in their PNGs) — head+chest bust; 1-block mobs keep
  the full-sprite zoom. Tinted square + initial fallback when
  art is missing. Current actor = bright border + full
  brightness, others dimmed. There is no End Turn button; Space
  ends the turn. Abilities are TWO-STEP:
  press/click arms a targeting mode — ATTACK for enemy abilities
  (range>0; only VALID targets — alive, in range, LOS — get the
  `enemy_target_cell_tile` marker via `_armed_valid_targets`, and
  clicking one resolves) or ALLY for self/no-range abilities like
  Drowsiness (range 0; the player's cell gets `ally_target_cell_tile`
  and clicking it or re-pressing the slot/number key casts via
  `CombatManager.confirm_armed_ability`). IDLE-mode hovering an enemy
  also shows the enemy tile on its cell. Space also ends the turn
  (`_handle_hotbar_key` -> `player_end_turn`; buttons are FOCUS_NONE
  so Space can't be eaten by ui_accept). Two standalone corner
  widgets mirror each other: the health ORB bottom-left
  (`HealthOrb`; `Assets/UI/Sprites/health orb/`, tile000=full … tile014≈empty —
  the pack has no tile013) showing `cur/max` HP centered on the
  sprite, and the turn TIMER hourglass bottom-right
  (`Hourglass`; `Assets/UI/Sprites/hourglass/`, tile000=full … tile015=empty)
  showing seconds-left centered, visible only on the player's turn.
  Both are 88px Controls flush at the corner (0 margin);
  each widget's `_load_cropped_frame` (via `TextureCropUtil.opaque_texture`)
  crops
  each tile to its opaque pixels (the source art has transparent
  padding) and the control is sized to the texture aspect so nothing
  letterboxes. The hourglass is
  driven per-frame by `CombatUI._update_hourglass` -> `Hourglass.update` off
  `CombatManager.turn_time_left` — a 15s clock
  (`TURN_TIME_SECONDS`) reset on every player `turn_changed`,
  ticked in `_process` via `_tick_turn_timer`, frozen during enemy
  turns, and auto-calling `player_end_turn()` at zero (retried
  each frame while the walk animation is busy). Phase 1 of the
  Combat Time System made this clock an ACTION BUDGET, not just a
  display: `action_time_cost(action, ability_id, cells)` prices each
  action — non-movement actions are flat `ACTION_TIME` = 1.0s,
  `&"move"` costs `cells * MOVE_TIME_PER_CELL` (1s/cell, phase 2),
  and `&"ability"` reads the catalog's `time_cost` field (phase 3:
  Frenzy 2s, Phlegm 3s, Drowsiness 0s (free — it only skips the
  turn), Hope 0s passive, Sacrifice
  4s; passives always price 0).
  `TurnCountdown` (Scripts/Combat, Node2D child of CombatManager,
  world space) is a second diegetic readout: digit sprites from
  `Assets/UI/Sprites/time numbers/number_0-9.png` float above the
  player's head (`HEAD_LIFT` px) as an iso staircase — tens up-left,
  ones down-right along `DIGIT_STEP` (+16,+8), single digits
  centered — each with a dark shadow sprite, NEAREST filtering, and
  a red pulse under `URGENT_SECONDS` (5s). Ordinary digit ticks play
  a per-digit scale-pop (`DigitSlot` inner class, ~0.18s swell-and-
  settle); a fresh player turn or the clock jumping back up plays
  the slot-machine roll instead (~0.45s random digits + wobble,
  settling on the real value). Textures only swap on change,
  never rebuilt per frame. Visible only while
  `player_turn_active()` and `turn_time_left >= 0` — the hourglass
  stays as the persistent corner display.
  `player_move_to` prices the move from the validated path length
  BEFORE the resolver (`_insufficient_time` → `&"no_time"`, nothing
  consumed) and `_consume_action_time` runs only on `ok` — failed/
  invalid actions are always free, as are `&"move_allowance"`
  rejections from the resolver's cumulative cell cap. Unused time
  never carries over; `CombatUI` dims ability slots whose cost
  exceeds the remaining clock and shows "Not enough time.". At encounter start,
  Administration-Mode battle cells relocate both combatants to random
  marked cells (`_apply_battle_start_cells`). Movement is hover-driven
  (no Move button, no MOVE target mode): `CombatManager.
  _update_move_hover` runs every frame — hovering the player's exact
  cell reveals all
  reachable cells as markers during ANY moment of the fight, and on
  the player's turn hovering a reachable cell lays the path tiles
  along the route; unreachable hovers show nothing. IDLE-mode
  `handle_world_click` walks to a clicked reachable cell. WASD and
  the arrow keys also step one cardinal cell per press/held-key
  echo through `CombatManager._unhandled_input` -> `player_move_to`
  (same 1s + 1-cell cost and rules as click-move; gated on player
  turn + `player_visual_busy`, ignored off-turn). The basic
  Attack button was removed — abilities cover it. Click-to-target
  via `handle_world_click`; a FAILED ability use keeps the slot
  armed (only success disarms). Interact prompt: animated E-keycap
  sprite
  (`Assets/UI/Sprites/e keycap/animations/Idle`, 9f loop @8fps,
  NEAREST) floating above the enemy in screen space while in range —
  `KEYPAD_GAP` sets the bottom-edge lift; missing art hides it.
  `CombatHighlights` (Node2D, world space,
  z_index 4096) draws reachable/target cell tints.
- `CombatEnemy` art: `Assets/Enemies/<name>/` packs mirror the
  player-character layout — `rotations/<dir>.png` idles plus
  `animations/{Walking,Attacking,Attacked,Death}/<dir>/frame_*.png`
  clips (only south-west/north-west dirs needed; east is mirrored
  from west at load, same as Player). `ENEMY_ROOT` in CombatEnemy.gd
  points at the active pack (`baby blue slime`); `FALLBACK_ROOT`
  (grey-bull avatar + red tint) covers missing art. Attack/hit/death
  clips are triggered by CombatManager's attack_resolved hook and
  queue behind any in-flight walk slide; death_pending nodes free
  themselves when the clip finishes (teardown never queue_frees
  foes — survivors stay in the world).
- Ambient wander: `spawn_prototype_enemy`/`summon_enemy_in_front`
  sets `wander_enabled`; `CombatManager._update_wander` (in
  `_process`) then hops ONE eligible enemy every ~2.5–5s to a
  random standable room cell via `CombatGrid.
  get_path` + `enemy.animate_to_path(path, WANDER_STEP_SECONDS)`
  (0.22s/cell — slower than the 0.12s combat pace; animate_to_path
  takes an optional step_seconds). Never during an active session,
  never while a slide tween runs, never onto the player's cell or
  adjacent to it, and never onto another live enemy's cell (the
  player's cell and fellow foes are extra_blocked path cells).
  `spawn_enemy_at` fixtures do NOT wander — tests stay
  deterministic. `CombatEnemy.is_moving()` exposes the tween state.
- Combat VFX (`CombatVfx`, Scripts/Combat): child of CombatManager,
  world space at canvas origin. All art is PROCEDURAL — five
  ImageTextures generated once into a static cache (slash arc,
  impact star, soft blob, splat, shard) tinted via modulate, plus a
  `FloatText` inner class that draw_strings rising damage/heal
  numbers and "Z"s with ThemeDB.fallback_font. `_on_attack_resolved`
  calls `_combat_feedback`: lunge tween toward the target (skipped
  while the enemy's walk tween owns its position), slash arc angled
  at the target, impact burst, "-N" float text (red on the player),
  camera shake + hit-stop. `_pending_ability_fx` (set in
  player_use_ability before resolver.use_ability) retints the
  generic impact per ability — frenzy=crimson (and suppresses the
  melee slash: the claw pack is the attack visual), putrid_phlegm=
  green (also suppresses the slash), little_sacrifice=dark red big —
  and `vfx.play_ability` adds the themed flourish (frenzy plays the
  12-frame `Assets/Skills/Frenzy/` claw-slash pack once over the
  struck enemy via `play_frenzy_claw`, lifted `FRENZY_LIFT` (16px =
  half a block) above the cell-diamond anchor so it sits at torso
  height, rotated to the attack angle, and depth-sorted at the
  target's own z_index (above the enemy, under anything in front),
  falling back to the procedural crimson slash when the pack is
  missing; phlegm lobbed projectile, drowsiness staggered Z's + blue
  pulse, sacrifice self-flash). `combatant_defeated` spawns death wisps. Time spent
  is NOT a FloatText: `_consume_action_time` calls
  `vfx.play_time_cost(cost, player)`, which floats a "-N"/"+N"
  sprite group (minus/plus symbol + `time numbers/` digits chained
  along the +16,+8 iso step, amber tint, shadow copies, one rising
  tween for the whole group) above the player's head at
  `TurnCountdown.HEAD_LIFT`; a negative cost shows the plus symbol
  for future refunds. All position-writing tweens (lunge, flinch,
  battle-intro drop) share two per-actor registries in CombatVfx —
  `_pos_fx` {tween, origin} and `_drop_tweens` {tween, ground} —
  resolved through `_rest_origin()`, which kills the in-flight
  tween, ERASES the entry (a killed tween never emits `finished`,
  so an un-erased entry survives forever and its stale cell gets
  returned to a later battle's drop-in — the "teleports to the
  last battle's cell" bug), and returns the stored resting spot so
  overlapping or
  interrupted effects can never bake a displaced position in (that
  was the per-attack sprite drift). `_watch_actor()` hooks each
  actor's `tree_exited` to erase BOTH registries: bound-node tweens
  die silently on free (no `finished` signal), and since Godot
  recycles instance ids a stale entry would otherwise hand the next
  actor's `_rest_origin` a position from a dead actor's room — the
  "attack animation plays in another room" bug. `cancel_drop()`/
  `cancel_flinch()` (called on `combatant_moved`) kill the
  registered tween so a walk owns the position uncontested. Hope
  heals are caught in `_on_turn_changed` by diffing `_prev_player_hp`
  → green "+N". `WorldCamera.add_shake(amount)` drives a decaying
  `offset` jitter rewritten every _process frame; `_hit_stop` dips
  `Engine.time_scale` to 0.05 for 90ms REAL time (ignore_time_scale
  timer) — both gated off under `--headless` for test determinism.
- `/summon <enemy>` (DebugChat → `CombatManager.summon_enemy_in_front`):
  spawns a catalog enemy (`slime`/`baby_blue_slime` alias, `crawler`,
  `baby_green_slime`, `baby_white_slime`, `crawler`, …) on the first
  standable cardinal cell
  starting at the player's `facing_direction` (then perpendiculars,
  then behind), faces it at the player, enables wandering. Multiple
  summons are allowed — every live enemy in the room joins the next
  encounter; refuses during combat and in multiplayer.
- Enemy turn: `enemy_take_turn(enemy_id)` — attack if range-1 + LOS,
  else greedy step minimizing Chebyshev distance to the player
  through the same resolver (other combatants incl. fellow enemies
  block via `_blocked_for`), attack again if in range, end turn.
  Deterministic; `enemy_turn_delay` paces each foe's turn in game
  (`_schedule_enemy_turn` is fed the departing combatant's id from
  `turn_changed`, so foes act one after another in spawn order).
- Player↔combatant sync: `resolver.move` commits logic first, then
  `combatant_moved` drives visuals — the player WALKS the validated
  path via `Player.start_combat_path` (per-step `_play_move` at
  `combat_move_duration` = 0.12s, linear chained easing, real walk
  anims + facing per cardinal step, elevation lerp + depth per frame);
  the enemy slides via `CombatEnemy.animate_to_path` (Tween, same
  cells). `CombatManager.player_visual_busy()` locks move/attack/
  end-turn/clicks until the path drains; teardown snaps the player
  to the combatant's committed cell. `place_at` remains the fallback
  for pathless moves. Player HP
  exists only on the Combatant — there is no death/respawn; defeat
  just ends the encounter ("prototype mercy").
- Victory chest: a player-team VICTORY in `_on_encounter_ended`
  drops a `VictoryChest` (Scripts/Combat, world-space child of
  `vfx`) onto the cell the player faces — falling back to the
  player's own cell when the faced cell fails footprint/can_stand
  checks. Art is `Assets/UI/Sprites/chest/frame_000-008.png`:
  frame 000 AND 008 are both the closed chest, middle frames play
  the open once, then the sprite HOLDS the last frame. The fall is
  the literal battle-intro drop: `CombatVfx.play_drop_in` (64px
  above, 0.32s QUAD/EASE_IN arc + landing dust puff — it gained an
  optional `on_land` Callable), then a landing squash before the
  open clip plays at 10fps. While `is_held()` the chest is an E
  interactable on the SAME rules as an enemy
  (`_chest_interact_distance`: no session, player not moving, no
  modal, Chebyshev distance ≤ `INTERACT_RANGE` from
  `_victory_chest_cell`) — the E-keycap prompt (`CombatUI._prompt`)
  floats above it, and when chest and foe are both valid the
  CLOSEST one wins both the prompt and the E press (ties → chest).
  Collect opens the `ChestLootPanel` (Scripts/UI) instead of an
  instant grab: E on a held chest shows the payload as a slot grid
  — click takes a whole stack, E loots all that fits, Esc abandons
  (chest despawns, unclaimed loot LOST). Currency-form items
  (ItemCatalog `properties.wallet`) credit the Wallet on take;
  everything else goes through `Inventory.add_item`, and whatever
  doesn't fit stays in the chest (`VictoryChest.take_loot`/
  `set_loot`/`dismiss`; `collect()` remains the loot-all path for
  non-UI callers). While the panel is up `ChestLootPanel.any_open`
  joins `_blocking_modal`, `Player._world_ui_blocked` and the
  corner panels' `_can_open` — movement and other UI are locked.
  Only one
  chest exists at a time: every encounter end clears it first, so
  defeat/draw/cancel never leave one and a second victory replaces
  it; `_on_floor_switched` also clears it, and
  `_update_victory_chest_room` (per-frame) despawns it the moment
  `player.room` differs from `_victory_chest_room` — leaving the
  room through a portal kills the chest too. A pending drop is
  bound to `_chest_wait_room` the same way: leaving before the
  death clips finish cancels it. The chest is NOT part
  of the session — it survives teardown until collected or the
  floor changes. Two extra rules: (a) the drop is DEFERRED —
  `_on_encounter_ended` snapshots foes still `death_pending` before
  teardown and `_update_chest_drop_wait` (per-frame) drops the chest
  only once every one has freed itself, so it never appears mid
  death-clip (a live session postpones the drop; the next encounter
  end clears the wait list); (b) the chest CELL is solid —
  `VictoryChest.setup` registers a refcounted runtime blocker via
  `BlockLayer.add_dynamic_blocker` (local cell, `_dynamic_blockers`
  — never serialized), which `can_actor_occupy` refuses at every
  elevation, so the player can't walk through or over it; the
  blocker releases in `_exit_tree`, covering collect/floor-switch/
  teardown cleanup automatically.
- Enemy loot: `EnemyCatalog` defs may carry `"loot"` — a drop table
  `[{"item", "chance", "min", "max"}]` rolled ONCE per kill in
  `_on_attack_resolved`'s death branch. The roll math lives in
  `LootRoller.roll(enemy_id)` (pure `RefCounted`); the manager's
  `_roll_enemy_loot` only merges the result into `_pending_loot`
  ({item_id: count}). At encounter end a
  player VICTORY packs it into the chest (`_drop_victory_chest(loot)`
  / `_chest_wait_loot` across the deferred death-clip wait), while
  defeat/draw/cancel grants it directly via `_grant_loot` so earned
  drops are never lost. `_grant_loot` routes each stack: items with
  `ItemCatalog.wallet_value()` (properties.wallet → {currency,
  amount} per item — bronze 5¢, silver 25¢, gold 100¢, every tooth
  variant = 1 tooth) credit `Wallet.add`, the rest go through
  `Inventory.add_item`; it returns the UNGRANTED remainder which
  stays in the chest, and trees with no Wallet/Inventory (bare
  combat fixtures) treat loot as voided. Coin/tooth PNGs are
  physical drops — they do NOT auto-deposit on kill; the pouch only
  grows when the player takes them from the chest.
- Enemy lifecycle policy: world state is only ALIVE or DEFEATED.
  Enemy HP is encounter-local (it lives on the Combatant, which
  dies with the session) — every encounter builds each foe's
  Combatant at `max_hp`, so victory/defeat/escape (floor switch
  included) all return survivors to the world at full HP with no
  restore step. Defeated foes lose their roster record on
  `combatant_defeated` and never return for the session. Floor
  switches force-end any active encounter and despawn every enemy
  NODE, but the in-memory enemy roster
  (`CombatManager._enemy_roster`: floor_id → room_coordinates →
  {living records of instance_id/enemy_id/local
  cell/elevation/facing}) preserves them — `_on_floor_switched`
  rebuilds the NEW floor's set via `_restore_roster` against the
  rematerialized rooms (cells re-validated, never silently
  relocated; invalid records warn+skip). Death removes the record
  (`_on_attack_resolved` → `_roster_remove`). `_prune_enemies` drops foes whose room was deleted (record
  included) while queued-for-deletion foes keep theirs; `_prune_roster`
  (per-frame via `_update_enemy_spawns`) drops buckets for deleted/
  recreated floors and, on the active floor, deleted rooms. Phase 1
  is in-memory only — nothing hits disk.
- Enemy room-visual sync: `_update_enemy_room_visuals` in
  CombatManager._process loops `enemies` and sets `foe.visible` from
  `room_world.visuals.is_room_revealed(foe.room)` AND applies
  `room.deemphasis_material` via `foe.set_room_deemphasis` — the
  same ShaderMaterial instance the room uses (shared params →
  emphasis tweens animate each enemy in lockstep), so the slimes
  hide
  with their room and dim in deemphasized neighbors like room
  contents. Same concealment rule as remote avatars
  (MultiplayerManager._update_avatar_visibility). While a session
  is live the reveal is additionally gated on membership in
  `_combat_enemies` — foes outside the fight (other rooms, or
  spawned mid-battle after the roster snapshot) stay hidden until
  teardown, when the per-frame rule restores them. No room_world in
  bare test fixtures → sync skipped, visibility untouched.
- Disciplines (Mutant Cursed): `AbilityCatalog` (static defs +
  unlock table L1–L5), `CombatSkillset` (per-encounter runtime on
  each Combatant — equipped∩unlocked actives, passives list,
  Drowsiness bonus, Hope turn counter, uses_left; null = basic
  attack only, which is what enemies get), `CharacterProgression`
  (Node, group `character_progressions` — persistent level/main
  discipline/equipped, stored as a "progression" block inside
  player_state.json mirrored across every floor save dir + legacy
  dir; `RoomSaveSystem.save_player_state` merges rather than
  clobbers extra keys — read the file BEFORE opening WRITE).
  `CombatActionResolver.use_ability` is the only validation path;
  self_damage applies before defeat checks so double-KO = DRAW.
  `CombatSession._advance_turn` calls `skillset.on_turn_completed`
  for the departing combatant (Hope: +2 HP every 3 own turns,
  gated on is_main + alive). `CombatManager` seeds the player
  skillset at start_encounter and exposes player_use_ability /
  select_ability_mode / player_ability_ids; CombatUI renders the
  toolbar slots and arms per-ability click targeting.
  `DisciplinePanel` (K key,
  group `discipline_panels`, blocked during combat so equipment
  can't change mid-encounter) lists abilities with equip toggles;
  Player/BlockPlacementController/CombatManager all check
  `DisciplinePanel.any_open`.
- Tests: `CombatGridSmokeTest`, `CombatSessionSmokeTest`,
  `CombatEncounterSmokeTest` (real Player + manager fixture),
  `MutantCursedSmokeTest` (unlocks, all 5 abilities, equipment,
  persistence — wipes its user://smoke_mutant_cursed scratch dir
  in _initialize so reruns stay deterministic),
  `CombatHotbarSmokeTest` (hotbar slots, number keys, targeting,
  Drowsiness, unavailable reasons, victory teardown — wipes
  user://smoke_combat_hotbar likewise),
  `DebugChatSmokeTest` (chat toggle, /setlevel, error paths,
  persistence — wipes user://smoke_debug_chat likewise),
  `EnemyWanderSmokeTest` (wander gating, movement, combat pause,
  multi-summon),
  `MultiEnemyCombatSmokeTest` (two-foe encounter: per-foe
  combatants/turns, click targeting, independent defeat, victory
  only when all foes die).
- DebugChat (Scripts/UI/DebugChat.gd, group `debug_chats`):
  Minecraft-style command line — Enter/Return opens a single-line
  input above the bottom-left corner, Escape or submit closes it.
  `/setlevel <n>` drives `CharacterProgression.set_level` (persists
  through the normal player_state.json path); `/help` lists
  commands; anything else echoes "!Unknown command". Normal Mode
  only — same guard set as AvatarPanel/DisciplinePanel plus
  BlockPlacementController.construction_mode. While open it blocks
  world input via `DebugChat.any_open` (checked by Player,
  BlockPlacementController, and CombatManager._modal_open).

## UI panels

`PixelUi.panel_9patch_style(margin, content_pad)` is the STANDARD
panel chrome: a StyleBoxTexture over
`Assets/UI/Sprites/panels/panel_magic_wood_9patch.png` (48x48, corner
ornament ~10px — the helper uses margin 12 so no ornament pixel
stretches). Texture is loaded once into a static cache; when the PNG
is missing it falls back to the old `make_panel_stylebox` StyleBoxFlat
so nothing breaks headless. `content_pad` defaults to margin+4; pass
an explicit value (CombatUI uses 6) for compact panels tuned to the
old padding. **`PixelUi.style_panel()` itself now applies the
9-patch** (content pad 6, NEAREST filtering, flat fallback honoring
custom bg/border) — so every PanelContainer styled through it
(FloorEditor admin panels, FloorPanel root + floor rows, AvatarPanel,
DisciplinePanel, CatalogPanel, BuildingToolbar/construction) gets the
wood chrome automatically. DebugChat's `_root` is a PanelContainer
using `panel_9patch_style` directly (it previously had no chrome).
Deliberately NOT migrated: StyleBoxFlat buttons and slot chrome,
LineEdit normal/focus states, DisciplinePanel's per-row unlock-tint
styles, and DebugHud's translucent debug overlay. The hotbar
`toolbar.png` strip is a TextureRect, not a panel — unchanged.

## UI fonts

Two OPTIONAL pixel fonts live in `Assets/UI/Fonts/` — both loaded
defensively by `PixelUi` (static, cached, scanned once via
DirAccess); missing files fall back to the theme default so nothing
breaks:

- **PixelifySans-*.ttf/.otf = functional font.** Applied automatically
  by `PixelUi.style_label`/`style_button` (covers CombatUI, all
  panels, tooltips) and `PixelUi.apply_font` for LineEdits
  (DebugChat, FloorPanel, FloorEditor) and world-space `RoomLabel`
  draw_string also prefer `PixelUi.ui_font()`. `CombatVfx.FloatText`
  deliberately stays on `ThemeDB.fallback_font` — the drowsiness Z's
  read wrong in Pixelify.
  Sizes stay at the existing 8-10px — bump +1-2px per label if a
  font renders too small (pixel fonts need more px than vector).
- **Jacquard12-*.ttf/.otf = branding/display font.** Titles and
  headers ONLY via `PixelUi.style_title(label, color, size,
  centered)` — currently used by the CombatUI victory/defeat banner
  and FloorPanel's "Floors" header + floor names. Never body text,
  tooltips, or buttons. New title surfaces (floor-entry banner,
  game-over screen, motel sign) should opt in with style_title.

## Inventory

Three pieces, all under `Scripts/Items/` + `Scripts/UI/`:

- `ItemCatalog` (RefCounted, static `ITEMS` dict): item defs —
  `id/display_name/description/category/icon/stack_max/properties`.
  `has/def/ids/display_name/stack_max` accessors. The `test_*`
  entries are placeholders, not final content.
- `Inventory` (Node, group `inventories`, `Inventory.find(tree)`):
  one per WorldBootstrap for the whole session — floor transitions
  never touch it. WorldBootstrap sets `slot_capacity = 84` (3 panel
  pages); the class default stays 20 for bare fixtures/tests.
  Slots are `null` or
  `{item_id, count}`; stackables merge to `stack_max`, non-stackables
  (stack_max 1) take one slot each. Ops return `{ok, reason, ...}`
  and emit `inventory_changed` only on success; `sort_compact()`
  merges partial stacks and repacks slots ordered by
  (category, display_name, item_id). Persistence:
  `character.json` at `FloorSaveSystem.save_root` — a FILE beside
  the floor dirs (`{"version", "inventory": to_dict()}`), loaded in
  `_ready`, flushed per mutation, checkpointed in `save_game()`.
- `InventoryPanel` (CanvasLayer, `I` key, layer 67): corner-docked
  bottom-left Panel — NOT the centered 9-patch chrome. Background
  is the FULL `Assets/UI/Sprites/inventory book/hand_holding_book.png`
  illustration (open-book spread + skeleton hand) via AtlasTexture
  `BOOK_REGION` Rect2(1,26,249,230) — the UNION bbox of the static
  art AND every Close Book frame (the anim tilts content up to
  source y26/x1, so cropping at the static bbox clipped it);
  flat PixelUi stylebox fallback when missing. 240x222 at 640x360
  (~38%x62% — the art is nearly
  square, so a shorter panel can't show it without distortion);
  bottom-left is safe because DebugChat sits there but
  `DebugChat.any_open`/`InventoryPanel.any_open` mutually exclude
  the two panels. PAGED: `SLOTS_PER_PAGE` 28 (7x4 grid of 24px
  slots — the 7th column needed the outer side margins dropped
  14->10 to keep the 180px grid inside the 240px panel) pinned to
  the parchment page area (panel y~27-146,
  centered on PAGE_CENTER_Y 87, nudged GRID_SHIFT_X right via
  asymmetric wrap margins); grid children are page-local while all
  data indices stay absolute (`_page * SLOTS_PER_PAGE + i`) —
  `_page_count`/`_page_slot_count`/`_set_page` derive from
  `slot_capacity`, so changing capacity re-pages automatically.
  The bottom strip over the hand is a PAGER row (`Sort` `< 1 2 3 >`
  `X` — arrows disable at the ends, number buttons jump pages,
  current page is gold; Sort calls `Inventory.sort_compact()` which
  merges partial stacks and repacks by category/display_name, X
  closes like I/Esc); there is NO item info/status text anymore. OPEN/CLOSE
  ANIMATION: `animations/Close Book/inventory_animation_0002-0010.png`
  (0001 is a fully transparent blank, auto-skipped by
  `_load_book_frames` via `get_used_rect`) — frame 0002 ≈ the
  static open book, 0010 = closed-with-hand. `BookAnim` state
  machine: open = slide in from off-screen bottom-left
  (`_offscreen_offsets`, ~0.18s) THEN frames reversed
  (OPENING_BOOK); close = frames forward (CLOSING_BOOK) THEN slide
  out the same diagonal (CLOSING_SLIDE). Missing/empty frame dir
  -> instant show/hide fallback. Drag-and-drop
  move/merge/swap (press arms, `_input` release resolves via the
  event's `global_position` through `_slot_index_at_point`, which
  returns absolute indices), click selects (highlight only),
  right-click splits half, drag ghost chip follows the cursor.
  CROSS-PAGE DRAG: while a stack is held, hovering a pager arrow
  flips the page once per entry, and pushing the cursor past
  either side of the grid (within DRAG_EDGE_BAND vertically)
  auto-pages every DRAG_PAGE_DWELL seconds — the absolute drag
  index survives `_rebuild`, so the drop lands on the new page.
  `_update_drag_paging_at(pos, delta)` takes the point as a param
  (warp_mouse can't move the cursor headless; `_canvas_rect` is
  the Control->canvas rect helper — `xf * Rect2(0,0,size)`, NOT
  `xf * get_rect()` which double-applies the parent-space
  position offset).
  `InventoryPanel.any_open(tree)` is in every modal guard list
  like the other panels — EXCEPT `Player._world_ui_blocked`, which
  deliberately omits it: the book is a corner widget, so the
  player can walk with the inventory open (it still blocks
  building, other panels, and chat).
- `Wallet` (Node, group `wallets`, `Wallet.find(tree)`): currency
  balances `{coins, teeth}` — coins stored as integer CENTS
  (302 = "3$ 2¢"), teeth plain count. `CURRENCIES` holds display
  metadata (label/color, list order). Ops `add`/`remove` return
  `{ok, reason}` and emit `wallet_changed`; persistence is the
  `"wallet"` block of the SAME character.json (read-modify-write
  preserves the `"inventory"` block both ways).
- `CurrencyPanel` (CanvasLayer, `U` key, layer 68): the coin pouch —
  docks bottom-left in the SAME slot as the inventory book, so the
  two can never occupy it at once. `slot_busy(tree)` on BOTH panels
  = `panel_open or anim != idle`; pressing U while the book is up
  (or I while the pouch is up) sets the requester's `_pending_open`
  and closes the sibling — its `_process` opens the queued panel
  once the slot goes fully idle, and a successful immediate open
  clears the sibling's pending flag (last hotkey wins). Pouch art:
  `Assets/UI/Sprites/coin pouch/coin_pouch_open.png` +
  `Animations/Open Purse/coin_pouch_animation_0002-0011.png` —
  frames run CLOSED->OPEN (opposite of the book), so opening plays
  them forward, closing reversed; same slide-in/out diagonal,
  `POUCH_REGION` Rect2(1,10,220,246) union bbox, 200x224 panel,
  list hides during animation. Content is a centered VBox — one
  row per `Wallet.CURRENCIES` entry, coins as `$ ¢`, teeth plain,
  per-currency `Wallet.color_of` tint + dark outline. `any_open`
  joins every modal guard list EXCEPT `Player._world_ui_blocked`
  (walk with it open, same as the book).
- `DebugChat /give <item> [count]` — TEMPORARY dev command for
  manual testing (Tab-completes item ids, routes through
  `add_item` so capacity/stack rules apply).

Tests: `InventorySmokeTest` (data core), `InventoryPersistenceSmokeTest`
(character.json round-trips), `InventoryPanelSmokeTest` (UI + drag
via gui_input/_input at computed slot centers),
`CurrencyPanelSmokeTest` (wallet ops, U-open list render, book<->pouch
slot queuing via forced anim-idle, character.json round-trip) — all
redirect `FloorSaveSystem.save_root` to `user://smoke_*` scratch.

## Multiplayer quick start

Multiplayer exists only when launch args request it (everything after
`--` is a user arg). Dedicated server:

```
Godot --path <project> -- --server [--port=7777] [--saves=<dir>]
	  [--autosave=60] [--shutdown-after=N]
```

Clients (repeatable, any number):

```
Godot --path <project> -- --client[=IP] [--port=N] [--saves=<dir>]
```

`--saves=<dir>` redirects `FloorSaveSystem.save_root` per instance —
use it to isolate test saves from the real `user://floors`. Useful
debug args: `--autowalk` (headless player pacing), `--dump-world=N`
(WORLD_DUMP after N s — diff server vs client output to verify
replication), `--travel=<floor_id>` (repeatable), `--floor-op=
create:id[:name]|delete:id`, `--build-op=place:x,y:cat:id|remove:x,y`,
`--struct-op=create:rx,ry:ox,oy:w,h|delete:rx,ry|vis:rx,ry:a,b|spawn:x,y:0|1`.
In-game: F7 floor panel (create/delete/enter floors — clients send
requests to the server), F3 debug HUD. Phase status and architecture
details: `MULTIPLAYER_STATUS.md`; deep notes in the multiplayer
bullets below.

## World architecture

- `WorldBootstrap` (`Scenes/World/WorldBootstrap.tscn`) is the game world
  root: it owns the catalogs/scenes/`RoomDefinition`, configures its
  `RoomWorld` child, builds the primary room via
  `RoomWorld.create_room_from_definition`, spawns the player into
  `room_world.entity_layer`, wires the placement UI, and is the single
  owner of F5/F6 save/load plus autosave (`save_game`/`load_game`).
- `Main.tscn`/`Main.gd` only instantiate WorldBootstrap, set
  `startup_floor_id = &"motel"`, and enable
  `require_explicit_connections`. The Motel floor (`Resources/Floors/
  Motel.tres`) IS the ring world: a 12x12 `MotelCenter` RoomDefinition
  room (id (0,0), entry, spawn (6,6)) ringed by sixteen 4x4 rooms whose
  ids/origins match the old `RING_LAYOUT`. WorldBootstrap boots
  floor-first via `FloorManager.load_floor(startup_floor_id)` — no
  legacy room registration runs; empty `startup_floor_id` keeps the
  legacy single-room bootstrap used by tests. After spawning the player
  it calls `FloorManager.place_player_at_spawn()` (floor-scoped via
  `_with_save_dir`) because `load_floor` ran before the player existed —
  spawn points are the only floor entries; saved `player_state` no
  longer resumes a previous position (still written, still used by the
  legacy non-floor bootstrap).
  `user://floors/` is the authoritative save location; legacy
  `user://saves` files are left untouched (ignored, never deleted).
- `Room` owns a local cell grid (`size`, `cells`) starting at local (0,0).
- `Room.cell_origin` (= `global_origin`) is the room's origin in the shared
  world cell grid; `world_cell = cell_origin + local_cell`.
- `RoomWorld` is the façade: registration, connections, saves, and all
  config exports. Two internal components do the heavy lifting, both
  created lazily per instance (floor-ready, no singletons):
  - `RoomNeighborhood` (RefCounted): spatial-bounds + connection-graph
	BFS, distance caching (signature-checked against primary room and
	depth/padding exports; `invalidate()` on room/connection changes).
  - `RoomVisuals` (Node child): de-emphasis materials/tween, neighborhood
	visibility, slide animations; reads config live from RoomWorld.
- `RoomWorld` registers rooms by unique `room_coordinates` ID via
  `register_room_at(room, id, global_origin, furniture_placements)` /
  `create_room_at(...)` / `create_room_from_definition(...)`.
  The legacy `register_room`/`create_room` derive origin as
  `coordinates * room_dimensions` (regular grid only).
- `RoomRegistry` doubles as the layout manager: bounds, containment
  (`get_room_at_global_cell`), overlap (`rooms_overlap`, `find_overlap`,
  `validate_layout`). Overlapping registrations are rejected unless
  `RoomWorld.allow_overlapping_rooms` is set.
- Depth sorting uses global world cells normalized by
  `IsometricGrid.depth_cell_center`, recentred by `RoomWorld` from layout
  bounds to stay inside Godot's ±4096 z_index range.
- Saves: `user://saves/room_<idx>_<idy>_<w>x<h>.json` per room (local
  coordinates only) plus `player_state.json`. Each room save records
  `version`, `room_coordinates`, `size`, and `global_origin`;
  `RoomSaveSystem.check_room_compatibility` rejects saves whose recorded
  identity doesn't match the target room — incompatible files are skipped
  with a warning, never applied, never deleted. Developer tools:
  `RoomWorld.audit_room_saves()` reports compatible/incompatible/orphan/
  unreadable files and `RoomWorld.quarantine_incompatible_saves()` moves
  the bad ones to `user://saves/_quarantine/` (explicit call only).
- Connection exit lookup is deterministic: a single covering connection
  always wins for AUTHORED connections (explicit links may target
  non-adjacent rooms); auto-generated `auto_*` doors are geometric and
  only fire when the step actually enters the destination room's
  footprint — stepping into a shaped room's notch/void bumps instead of
  teleporting. When several connections cover one exit cell, direction
  disambiguates by destination bounds, ties break by connection id with
  a warning, and a direction no destination satisfies refuses the
  transition. The landing cell is the one actually stepped into when it
  is a declared entry (concave corners can border several cells of the
  same room). `_connect_adjacent_pair` records EVERY adjacent cell
  pair; auto connections are refreshed in place on every
  `auto_connect_adjacent_rooms` call (see bug entry below).
- Invisible walls at shaped-room concave corners (recurring bug —
  read before "fixing" boundary movement): symptom is a specific cell
  on a non-rectangular room's inside corner refusing entry while the
  rest of the shared border works; it comes and goes with room shapes.
  - Root cause (fixed once, may regress): `_connect_adjacent_pair`
	used to `break` after the first adjacent cell found per cell. At
	concave corners one cell borders SEVERAL cells of the other room;
	the unrecorded pairs left border cells with no covered exit in
	`RoomConnectionManager.find_exit` → `evaluate_transition` returns
	"no connection" → bump. Only manifests with `shape_sections`
	rooms interlocking (rect rooms always pair 1:1 along edges).
  - Second half of the same bug: auto `auto_*` connections persist in
	`connections.json`, and the generator used to skip existing ids —
	reshaped rooms kept stale cell lists forever. Now
	`auto_connect_adjacent_rooms` refreshes saved auto doors' cells in
	place from current geometry and unregisters links whose rooms no
	longer share an edge.
  - If it regresses, check in order: (1) did `_connect_adjacent_pair`
	re-gain an early break or dedupe that drops pairs? (2) does
	`find_exit`'s auto-connection `in_dest` check use
	`has_footprint_cell` (cell-exact) rather than bounds? (3) are
	stale `auto_*` cell lists being skipped instead of refreshed?
	(4) is the "wall" actually a void cell inside the room's bbox —
	shaped-room notches are NOT floor, stepping there correctly bumps.
  - Regression coverage: `RoomConnectionSmokeTest.
	_test_concave_pair_coverage` (notch room whose cells each border
	two cells of a U-ish room — every boundary crossing must resolve).
	For ad-hoc verification on a real save, probe every edge-adjacent
	cross-room step with `find_room_exit` + `get_room_at_world_cell`
	like `Player.evaluate_transition` does.
- Tile sprites (`TileLayer`): textures ≤ `grid.tile_height` px tall are
  stretched into the 64×32 diamond as before. Taller textures render at
  native scale, anchored by `TileDefinition.sprite_anchor`: 0 (default)
  = Bottom Center, the texture's bottom `tile_height` px form the cell
  diamond and decoration grows upward (grass etc.); 1 = Center. Tall
  tiles sort at surface depth (no -54/-145 offset) so upward art stays
  in front of cells behind them; they still lose to the player (+1)
  and to blocks on the same cell (tree order). Carpets also sort at
  surface depth so they always render above every tile; blocks still
  win over carpets via child order (BlockLayer is added last).
- Tile variants (`TileVariantSet`, Scripts/Objects): optional
  `@export variant_set` on `TileDefinition` breaks floor repetition —
  the set pre-crops `variant_count` (default 24, cap 256) 64×32
  windows at seeded-random positions inside an 8px margin of a 256×256
  source texture, once, lazily, then applies a diamond alpha mask
  (`_apply_diamond_mask`) — every floor tile here is a diamond-shaped
  sprite and variant sources are opaque patterns, so unmasked crops
  would render as overlapping squares. `TileLayer._tile_texture_for`
  picks a crop per cell via `variant_index(world_cell)` — a pure
  integer mix of world coords + `variant_seed` (no engine hash(),
  session-stable; named variant_seed because `seed` shadows the
  built-in RNG function) — so the same cell always shows the same
  crop across sessions/resyncs. `variant_block_size` (default 1)
  hashes NxN world-cell blocks instead of single cells so neighbors
  share a crop — grass uses 2 because per-cell random crops show a
  visible texture seam at every cell edge on non-continuous sources.
  The mask BLEEDs the diamond ~1px past cell bounds: the exact
  |nx|+|ny|<=1 test clips the left/right vertex pixels and leaves
  hairline gaps between tiles. Variants are FLAT 64×32: they ride the
  normal scale-1 path and floor-tile depth (no tall-tile surface
  sort), so wiring one onto a tall sprite_texture (grass_iso.png is
  64×64) replaces the upward decoration with the flat pattern —
  intended for grass floors. Null/undersized source or empty crops
  fall back to sprite_texture. `Resources/Tiles/GrassIsoVariantSet.
  tres` (24 variants, variant_seed 0, source `Assets/Sprites/Textures/
  texture_grass.png`) is wired into `GrassIso.tres`. To variant
  another tile, duplicate the set .tres with its own source/variant_seed and
  assign `variant_set` on the tile def. `TileVariantSmokeTest`
  covers generation, determinism, distribution, sprite wiring, and
  fallback with a procedural 256×256 source.
- Room lighting + day/night (`FloorRoomSpec.light_type`,
  `RoomVisuals`, `DayNightCycle`, `Shaders/NeighborDeemphasis.gdshader`):
  ALL world lighting lives in the per-room deemphasis ShaderMaterial —
  there is NO screen-space grade overlay (AmbientLight/RoomLightMask
  were removed; do not reintroduce a fullscreen multiply or sprites
  double-grade). Each room spec carries a LightType — OUTDOOR (0,
  default; `sky_grade=1`, follows the day/night cycle), BUILDING (1;
  NO material ever — always bright, skips neighbor dimming too),
  COZY (2; `mood_active` + dim tint), DARK (3; near-black mood tint).
  Set in Creation Mode's room panel via the Lighting slider
  (FloorEditor `_room_panel_light` → `FloorManager.set_room_light_type`,
  persisted as `light_type` in layout.json — missing key = outdoor;
  slider calls `room_world.visuals.refresh()` for instant re-tint).
  The shader evaluates per-pixel: vertex() passes screen position
  through CANVAS_MATRIX; fragment computes the sky gradient
  (grade_top/bottom at screen-Y) for EVERY material'd room, then the
  ambient is: mood rooms `mix(mood_tint, sky_amb, day*0.65)` where
  `day = smoothstep(0.45,0.9,luma(sky_amb))` — night/dawn/dusk
  grades are dim so interiors stay pure mood, clear day washes them
  toward sky (sunlight through windows); sky rooms run SUN-AS-LIGHT:
  `sun_level` (pushed per-frame, 0-12 day ramp) sets
  `lit = mix(warmwhite, sky_amb, sun_f)` and
  `shade = mix(sky_amb, sky_amb*vec3(0.26,0.3,0.42), sun_f)`, then
  `ambient = mix(shade, lit, light_level/12)` — level 12 = full sky
  grade, lower levels sink toward cloud shade, and sun_level=0
  collapses to the old lamp lerp so night is identical. Mood rooms
  keep their own path: mood blend then `light_level` lerps
  ambient→warm-white by level/12 (the ONLY lamp lighting — the old
  analytic lamp pools are gone; `lamp_count` is pinned 0), then neighbor
  deemphasis (strength desat/dim/blur/alpha) LAST so dimmed rooms dim
  their lamps too. strength=0 is TRUE identity (sat_mix base is 1.0 —
  materials now persist at strength 0 for lighting, so any residual
  desat would wash the world). Lamp sprites are lighting-EXEMPT:
  `_emissive_material(room)` gives them a second ShaderMaterial (same
  deemphasis params + synced strength, but sky/mood/lamp uniforms
  pinned off) applied via `_apply_lamp_emissive` — lamps look normal
  at night/in weather. Block light LEVELS propagate per sprite:
  `_apply_light_levels` gives every floor tile, carpet (multi-cell
  carpets take their brightest covered cell), and block/furniture a
  level ShaderMaterial — `_level_material(room, lvl)` shares the
  room's light config plus `light_level`, which the shader lerps
  ambient→warm-white by level/12. Levels come from ONE world-space
  light field `_world_light_field` (world-cell coords =
  `room.cell_origin + local`, cached + `_light_field_dirty` flag):
  BFS flood from every lamp cell in every registered room, seeded at
  energy*12 (luxury 12 … candle 5), each orthogonal step costs 1,
  entering a solid-occupied cell costs +1 (soft occlusion — walls
  shadow but light seeps through), and each height unit of floor
  elevation difference costs +1 (vertical degradation; height =
  tile_elevation + highest solid block BASE elevation, so a lamp's
  own height never shadows its neighbors). Because the field is
  world-space, light PROPAGATES BETWEEN ROOMS through open edges —
  a doorway-adjacent lamp lights the neighbor room's cells; cells
  with no owning room or outside every room's bounds stop the flood.
  The BFS uses a BUCKET QUEUE (13 level buckets, strictly decreasing
  level order — levels are ints 1-12 and every step costs >=1), NOT
  a priority scan: O(cells) instead of O(frontier²). Floor rebuilds
  batch through `suspend_light_updates()`/`resume_light_updates()`
  (re-entrant counter): FloorManager.materialize_floor wraps its
  whole body, load_floor wraps save hydration (load_all_rooms +
  auto-connect), materialize_runtime_floor wraps load_room_states,
  and WorldSnapshot.apply wraps materialize + room-state application.
  While `_bulk_suspend > 0`: `_apply_light_levels`,
  `_ensure_world_light_field`, `_on_room_content_changed`'s
  reconfigure loop, `_update_cloud_field`, and
  `refresh_connection_markers` all no-op/defer; the last resume sets
  `_light_field_dirty` and queues ONE deferred `_flush_bulk_refresh`
  (recompute field once + `_configure_room_mat` per material'd room)
  plus one marker rebuild — turning the per-room signal storm into a
  single pass. Normal edits keep fully synchronous semantics.
  After the BFS, a SUN+CLOUD overlay runs when `_sun_level > 0`:
  every OUTDOOR room cell (`_sun_cells`) gets
  `max(lamp_level, min(sun_level, cloud_cap))` — lamps punch through
  clouds, interiors never see the sun. The sun set is NOT the whole
  world: `_refresh_sun_set()` (called every cloud tick and inside
  `_compute_world_light_field`) rebuilds `_sun_rooms`/`_sun_cells`
  only from outdoor rooms where `is_room_revealed(room)` is true —
  the player's room and surroundings — so off-screen rooms cost
  zero noise work and zero sprite re-applies; world-cell lists are
  cached per room in `_sun_cell_cache` (invalidated on
  cells_changed/forget_room). `_cloud_caps`
  {world cell → cap} rebuilds on a 1.0s `_process` tick via
  `_cloud_cap_at`: two deterministic value-noise layers (big ~7-cell
  blobs capping toward 5 with a natural ring, small ~2-cell
  dots capping toward 8), coverage-scaled so morning brings sparse
  light shadows deepening by midday; `/clouds [on|off]` toggles
  `clouds_enabled` and `refresh_clouds()` forces a tick. Caps are
  only rebuilt for the active (revealed) set — a changed membership
  (`set_changed`) also forces `_light_field_dirty` + re-apply even
  when the cap values themselves didn't move.
  Recomputed lazily on `_apply_light_levels`/`material_for_cell`
  whenever `_light_field_dirty` (set by `_on_room_content_changed`,
  `forget_room`, building-room switch). Level 0 keeps the room
  material. Re-applies on
  room_content_changed and cells_changed
  (deferred so layer resyncs run first); strength + set_sky_grade
  cover level mats too. RoomVisuals decides per room:
  `_room_light_type` (floor_managers group → active_floor spec),
  `_configure_room_mat` (sky/mood/lamps, re-runs on light_type sig
  change), `_on_room_content_changed` refreshes lamp uniforms,
  `set_sky_grade(top,bottom,screen_h,cam,zoom)` is pushed EVERY FRAME
  by DayNightCycle._apply_visuals (post weather dim/desat). Players
  aren't room children: DayNightCycle._sync_player_materials and
  CombatManager's enemy sync call `visuals.material_for_cell(room,
  local_cell)` every frame, so avatars/enemies pick up the level
  material of the cell they stand on (level 0 → room material).
- Day/night + weather (`DayNightCycle`, Scripts/World +
  `WeatherFX`): WorldBootstrap adds a `DayNightCycle` Node (group
  `day_night_cycles`) that advances `time_hours` (full day =
  `cycle_seconds`, default 1200s) and a random-walk `weather`
  (CLEAR/CLOUDY/RAIN/STORM). Each frame it interpolates the sky grade
  through GRADE_KEYS (night→dawn→day→dusk — day keys are a near-white
  warm/cool arc, not flat white), applies WEATHER_GRADE
  dim/desat, and pushes the result into room materials via
  `RoomVisuals.set_sky_grade`; WeatherFX (CanvasLayer 1 rain, layer 3
  lightning flash) renders pooled rain streaks + storm flashes. Gameplay scales read
  by CombatManager: `spawn_interval_scale` (spawn director interval),
  `enemy_hp_scale`/`enemy_damage_scale` (Combatant.max_hp and
  `Combatant.damage_mult` — the resolver multiplies outgoing damage
  by it). Night = faster spawns + tankier/harder enemies; `gameplay_effects`
  export disables the scales. MULTIPLAYER: server/standalone simulate;
  clients get `_rpc_daynight_sync` every 3s + on join and only render.
  DebugChat exposes /time and /weather <state> (no hotkeys).
- Texture filtering / 0.5× zoom shimmer (recurring bug — read before
  "fixing" zoom quality): all sprite `.import` files generate mipmaps.
  World-space sprites (tiles, carpets, markers, player, blocks,
  furniture, ghost) use `TEXTURE_FILTER_PARENT_NODE` and inherit the
  viewport default, which `WorldCamera._apply_zoom_level` switches per
  zoom: NEAREST at ≥1×, NEAREST_WITH_MIPMAPS below 1× (the 0.5
  overview). At exactly 0.5× the GPU picks mip level 1 — half-res,
  sampled 1:1 — so texels stay crisp AND prefiltered (no crawling).
  PixelUi controls keep hard NEAREST (screen-space UI is not zoomed).
  - Symptoms when broken: edges/details shimmer or crawl while the
	camera moves at 0.5× only; 1×/2×/3× always look fine. It has been
	reported multiple times and each time looked like a "regression"
	but was NOT a code change — plain NEAREST at 0.5× minifies 2×2
	texels into 1 pixel, so aliasing is inherent and gets more visible
	as scene content density grows (more rooms/floors/sprites on
	screen). Do not chase camera/filter/project-setting diffs first.
  - If it regresses, check in order: (1) did a new sprite `.import`
	lose `mipmaps/generate=true` or skip reimport? (2) did a sprite
	script re-hardcode `TEXTURE_FILTER_NEAREST` instead of
	PARENT_NODE? (3) was a new zoom level added below 1.0 that isn't
	an exact mip divisor? (4) alpha-bleed halos on transparent sprites
	at mip levels — cosmetic, fix via premultiplied alpha if reported.
	(5) STALE `.ctex` — the `.import` flag can read `generate=true`
	while the compiled texture in `.godot/imported/` was built before
	mipmaps were enabled (happens when `.import` files are patched by
	script AFTER `--import` ran). The flag alone proves nothing —
	verify the runtime state instead: a SceneTree probe that boots
	`Main.tscn`, calls `camera.set_zoom_level(last)`, and prints
	`camera.get_viewport().canvas_item_default_texture_filter`
	(Godot 4.7 enum: NEAREST=0, LINEAR=1, LINEAR_WITH_MIPMAPS=2,
	NEAREST_WITH_MIPMAPS=3 — note the swapped order vs older docs)
	plus a sweep of world `Sprite2D`s for non-PARENT_NODE filters.
	Fix: delete the stale `.ctex`/`.md5` under `.godot/imported/`
	(or `find Assets -name '*.import'` → extract each `path=` dest
	and `rm` it), then `godot --headless --path . --import` to
	rebuild, then RESTART the game — a running instance keeps the
	old mip-less textures in memory and will keep shimmering even
	though the files on disk are correct. This exact stale-cache
	case caused the 2026-11-27 recurrence: all flags/filters were
	already correct, only the reimport + restart was missing.
	(6) NEW ASSETS — every texture `.import` outside `Assets/UI/`
	must keep `mipmaps/generate=true`; new art arrives with the
	Godot default `false` and silently reintroduces shimmer.
	`MipmapsSmokeTest` scans all texture imports and fails on any
	offender — run the suite after adding art. On 2026-12-03 all
	487 remaining world-sprite imports (characters, enemies,
	combat tiles, texture_grass, ...) were flipped to true and
	reimported; UI sprites stay false on purpose (screen-space
	NEAREST).
  - Never "fix" it by removing 0.5× from `zoom_levels` in
	WorldBootstrap.tscn without asking — the overview zoom is wanted.
- Avatar system: playable characters live under
  `Assets/Characters/<race>/<variant>/` and are auto-discovered by
  `AvatarCatalog` (`Scripts/World/AvatarCatalog.gd`, static) — adding
  a race/variant is pure content, no code or catalog edits. Variant
  layout: `rotations/{north-east,north-west,south-east,south-west}.png`
  (4 idle sprites, required for the variant to be "ready") plus
  optional `animations/{Walking,Idle,Attack,Attacked,Death}/<dir>/
  frame_*.png` clips. A variant missing any rotation shows in the
  menu disabled; races with no art yet still list so upcoming content
  is visible. East dirs may be omitted — Player mirrors the west
  cycle horizontally at load time (real east PNGs always win).
  `animations/Idle/<dir>` upgrades the static rotation idles to a
  looping `idle_*` clip (8fps) in AND out of combat;
  NOTE: clip canvases are taller than the rotation sprites —
  `Player._base_sprite_height` and `CombatEnemy._idle_reference_
  texture` must keep measuring the rotations/<dir>.png sprite (all
  clips share the same feet-from-center line, so the rotation size
  is the stable anchor; measuring a clip frame floats the sprite);
  feet anchor: `_visual_ground_offset` (Player) /
  `_idle_bottom_margin` (CombatEnemy) cancel the idle art's measured
  bottom margin so the lowest opaque pixel lands
  `FEET_ANCHOR_DROP` px below the cell diamond's CENTER
  (`grid_to_screen_position` is the center — no tile_height term;
  the body extends upward from it) — without it every avatar floats
  mid-diamond. The foot line is also centered HORIZONTALLY:
  `_sprite_feet_center_offset` measures the lowest opaque row's
  pixel-center vs canvas center per facing (`Player.
  _visual_anchor_x` cached in `_feet_center_offsets`, `CombatEnemy.
  _idle_feet_center_x`) so asymmetric art can't sit off-center.
  `sprite_bottom_offset` remains a manual nudge on top;
  `animations/Attack|Attacked/<dir>` register one-shot
  `attack_<dir>`/`attacked_<dir>` clips (12fps, non-loop) and
  `animations/Death/south-west` a single `death` clip (10fps);
  `animations/Winning Pose/<dir>` registers `winning_<dir>` the
  same way but at WINNING_FPS 6 (vs ACTION_FPS 12) — CombatManager
  calls `player.play_winning()` on a
  player-team VICTORY — always the front `winning_south-west` clip
  regardless of facing, returns to idle via animation_finished;
  no-ops for avatars without the folder) —
  CombatManager's attack_resolved hook calls `player.play_attack /
  play_attacked / play_death` (face-toward-enemy first on attack);
  finished clips return to idle via animation_finished. Clips get
  per-animation foot-line offsets (`_action_ground_offsets`, same
  pixel measurement as walk). Avatars without the folders keep
  static idles and the play_* calls no-op.
  `Player.set_character(root)` swaps the whole set at runtime: it
  reloads the four rotation textures into the `sprite_*` exports,
  rebuilds SpriteFrames, and re-measures walk ground offsets. The
  sprite/animation layer itself lives in the `CharacterRig` child
  (`Player/Rig`, `Scripts/Player/CharacterRig.gd`): Player forwards
  `set_character`/`play_*`/`portrait_texture` plus the foot-line
  measurement wrappers, and the rig drives the existing `$Visual`
  sprite WITHOUT reparenting it (so `player.visual` and combat actor
  lookups stay stable).
  `AvatarPanel` (`Scripts/UI/AvatarPanel.gd`, P key) is the picker:
  Normal Mode only (blocked during Build/Creation Mode, FloorPanel,
  transitions), race list left + variant list right with previews,
  equip persists to `user://avatar_selection.json`
  (`AvatarCatalog.selection_path`, tests redirect it) and applies on
  next boot via `WorldBootstrap._apply_saved_avatar`. Selection is
  per-player cosmetic state: clients announce it via
  `MultiplayerManager.request_avatar_change` → `_rpc_avatar_request`
  (server validates against the catalog, stores `_avatar_ids`,
  re-skins the authoritative body, rebroadcasts `_rpc_avatar_state`);
  the id also rides spawn/welcome/travel payloads so deferred and
  floor-changing spawns stay skinned. `AvatarPanel.any_open()` joins
  the modal-input guards in Player/BlockPlacementController.
  `AvatarPanelSmokeTest` covers discovery, equip, mirroring, and
  input blocking.
- Player walk animation: all four directions have 8-frame cycles
  loaded from `<character_root>/animations/Walking/<dir>/
  frame_*.png` — south-west (grid (0,1) = screen down-left),
  south-east ((1,0) = down-right, mirrored SW), north-west
  ((-1,0) = up-left), north-east ((0,-1) = up-right, mirrored NW)
  into `walk_south-west`-style SpriteFrames animations (loop, one
  cycle per two cell-steps; names keep the folder's hyphenated
  spelling). `Player.WALK_ANIMATION_DIRS` maps grid
  direction → folder; `Player.MIRRORED_WALK_DIRS` names the west
  source for east fallbacks. Walk frames reserve the
  bottom of the canvas for the implied cell tile, so
  `_walk_ground_offset` measures the foot line from pixels at startup
  and `_animation_y_offset` shifts the visual down while a walk anim
  plays — feet land on the same ground line as the idle sprites.
  While `_is_moving` in a
  mapped direction the walk anim plays; it returns to the facing idle
  on `_finish_move`/`_cancel_movement`, and `_update_facing_animation`
  skips re-playing an unchanged animation so chained steps loop
  seamlessly. Held-key movement: `_start_move(direction, chained)`
  marks steps continued from `_finish_move`'s buffered direction;
  `_play_move` consumes `_chain_pending` into `_move_linear`, and
  chained steps interpolate linearly (constant cell speed) instead of
  the smoothstep ease used by isolated steps — holding a direction
  reads as continuous motion, single taps still ease in/out.
- Connection markers: optional ground sprites at connection cells, drawn
  by `RoomVisuals` under each room's `ConnectionMarkers` node. Per
  connection `marker_texture` overrides the RoomWorld per-type exports
  (`door/corridor/stairway/portal_marker_texture`); null everywhere
  means no markers. Marker paths persist in connections.json.
- Connections: `RoomConnection` resources (id, source/destination room ids,
  parallel local `source_cells`/`destination_cells`, type
  DOOR/CORRIDOR/STAIRWAY/PORTAL, `interactive`, `bidirectional`) are managed
  by `RoomConnectionManager` (`RoomWorld.connections`). Non-interactive
  connections trigger when stepping out through a covered edge cell;
  interactive ones trigger when stepping ONTO a covered cell (portals etc.).
  `RoomWorld.require_explicit_connections` blocks edge exits lacking a
  connection; `auto_connect_adjacent_rooms()` generates doors for touching
  rooms. Connections persist in `user://saves/connections.json` and are
  restored by `load_all_rooms()` after rooms register.
- `Floor` (`Scripts/World/Floor.gd`, Resource): pure-data floor definition —
  `floor_id`, `display_name`, `entry_room_id`, `spawn_position`,
  `spawn_points` (Array[Vector2i] of GLOBAL world cells — the floor's
  natural entries, min `MIN_SPAWN_POINTS`=1 / max `MAX_SPAWN_POINTS`=4,
  each inside a room footprint; `spawn_points[0]` mirrors
  entry_room_id/spawn_position), `auto_connect_adjacent`, `rooms`
  (Array[FloorRoomSpec]), `connections`
  (Array[RoomConnection]), `metadata`. `FloorRoomSpec` holds one room:
  `room_id` (unique within the floor only), `global_origin`, `size`
  (ZERO defers to room_definition/world default), optional
  `RoomDefinition`, `floor_colors`, `shape_sections` (non-rectangular
  footprint), `show_from_outside`/`show_outside`, and
  `scatter_ground` — when true, `FloorManager._scatter_ground_tiles`
  paints deterministic blobs of `GROUND_SCATTER_PATCH_IDS` tiles
  (floor_iso/simple_grass_iso) over bare cells at materialization,
  plus an independent per-cell `GROUND_SCATTER_BUSHY_CHANCE` (0.1)
  roll for bushy_grass, seeded by room id + origin. Patched cells are
  recorded in `room.auto_tiles`: room saves skip them and
  `placed_content_counts` ignores them while untouched, so scattered
  rooms stay deletable; repainting a patched cell makes it count as
  real content again. Set automatically by the FloorEditor Create
  Room tool; persists through layout.json like other spec fields.
- `FloorManager` (`Scripts/World/FloorManager.gd`, Node child of
  WorldBootstrap): owns Floor definitions, auto-loads every `.tres` in
  `res://Resources/Floors/` on _ready, and materializes a floor into the
  bound `room_world` — clears current rooms, creates specs via
  `create_room_at`/`create_room_from_definition`, registers connections,
  runs `auto_connect_adjacent_rooms`, resets hydration, sets primary to
  `entry_room_id`. `activate_floor(id)` swaps the active floor's content.
  Only the active floor is instantiated; inactive floors are data+saves.
  Example floors: Motel (ring world, 17 rooms), Forest/Village (3x3 of
  16x16 rooms) — initial content only, not a hardcoded layout.
- Floor persistence (Phase 2): `FloorSaveSystem` gives each floor its own
  directory `user://floors/<floor_id>/` (`save_root` is reassignable for
  tests) holding `floor.json` (versioned manifest, written last as the
  commit marker) plus the standard `room_*.json`, `connections.json`,
  `player_state.json`. `RoomWorld.save_directory` scopes all
  RoomSaveSystem calls to that dir (`effective_save_directory()`);
  empty means the legacy `user://saves`. `FloorManager.save_active_floor()`,
  `load_floor(id)`, `has_floor_save(id)`, and `switch_floor(id)` implement
  the fail-safe switch: save outgoing → validate destination (definition
  + manifest; corrupt manifest aborts) → materialize → hydrate → place
  player (ALWAYS a RANDOM spawn point via
  `spawn_placement_for` — spawn_points shuffled, entry/spawn fallback;
  saved player_state never wins on floor entries)
  → emit `floor_switched`.
  Failed loads roll back to the previous floor. `is_floor_dirty()` is
  advisory, fed by `RoomWorld.room_content_changed` (room cells_changed +
  BlockLayer.content_changed). WorldBootstrap delegates F5/F6/autosave to
  the active floor and rebinds room refs on `floor_switched`.
- Floor Manager UI (Phase 3): `FloorPanel` (`Scripts/UI/FloorPanel.gd`,
  CanvasLayer created by WorldBootstrap) toggles with F7, lists every
  registered floor dynamically (name, id, room count, grid layout,
  saved/new, ACTIVE badge) with an Enter button per row that calls
  `FloorManager.switch_floor` — no save/load logic in the UI. The
  "New Floor" button reveals a small form (id + optional display name)
  calling `FloorManager.create_floor`; each row also has a Del button
  calling `FloorManager.delete_floor` (disabled on the last floor).
  While open,
  `FloorPanel.any_open(tree)` blocks Player movement
  (`request_move`/`_start_move`/held-key input) and
  BlockPlacementController input; F3/F5/F6/Q keep working. The panel
  tracks live rows in `_floor_rows`/`_enter_buttons` because queue_free'd
  rows linger for a frame. DebugHud shows a `Floor:` line (name, id,
  room count, dirty/saved) resolved via the `world` group.
- Keyboard-walk cursor auto-hide (Player.gd): while WASD/arrows are
  held in normal mode (no modal UI, no combat, not Build Mode) and the
  mouse has been still for `MOUSE_IDLE_HIDE_MS` (1s), the OS cursor
  hides via `Input.mouse_mode` and `Room._process` drops the hover
  tile while `player.mouse_hidden` is set. Any mouse motion restores
  both; leaving normal mode also restores. `_exit_tree` resets
  MOUSE_MODE_VISIBLE as teardown safety. Combat counts as a second
  hide context (`_combat_cursor_mode`): on the player's turn,
  WASD/arrows stepping through CombatManager polls the physical keys
  (combat movement is key-echo, not `_held_moves`) and applies the
  same idle-hide; off-turn/enemy turns and post-combat restore it.
- Creation Mode (Phase 1): `FloorEditor` (`Scripts/World/FloorEditor.gd`,
  Node2D child of RoomWorld, group `floor_editor`) is the third mode —
  PLAY / BUILD (`construction_mode`) / CREATION / ADMINISTRATION.
  Q cycles Normal -> Build -> Creation -> Administration -> Normal
  (owned by FloorEditor's `_unhandled_input`, gated by
  `_mode_cycle_blocked` — combat + open panels/chat/editors);
  E enters Administration from Creation (alias for Q) and is the
  Build-Mode catalog key (`CatalogPanel.CATALOG_KEY`), and Escape
  always returns to Normal from any mode (editor sub-panels consume
  the first Escape to close themselves). Leaving Build Mode exits.
  While active: player movement and BlockPlacementController input are
  blocked via `FloorEditor.any_active()`, neighborhood hiding/de-emphasis
  are suspended so every room shows, and a blueprint pass hides room
  content layers (FloorRenderer/TileLayer/CarpetLayer/BlockLayer/
  HoverHighlight/ConnectionMarkers/RoomLabel), the player, and
  PlacementGhost — GRID view only; ROOMS view keeps normal visuals.
  Prior visibility is restored on view switch or exit. FloorPanel
  ignores F7, and a floor
  switch exits the editor. The editor draws the infinite global
  world-cell grid (visible cell range from the camera, capped) with
  occupied room bounds shaded; V toggles GRID/ROOMS view, B recenters
  on the floor bounds. WorldCamera gains `set_editor_mode()` (detaches
  follow, keeps the normal gameplay zoom ladder), WASD/arrow +
  middle-drag pan, and `focus_on()`. Cursor cell = `grid.screen_to_grid(mouse world pos)` via
  `cursor_cell_for_world_position()` (injectable for headless tests).
  Follow targets may implement `camera_focus_offset()` — a world-space
  offset from the node origin to the point the camera centers on;
  `Player` returns a point `CAMERA_FACE_HEIGHT` (= 40px) above the
  feet line (plus the feet-anchor/clip ground offsets), so
  the camera frames the character's face rather than the cell
  diamond. Applies at every zoom since it's world-space. `focus_offset`
  remains the manual nudge added on top.
  Room overview camera: below 1× zoom (`_overview_zoom`), the camera
  locks to the current room's padded bounds center
  (`_overview_room_center`, computed from logical grid coords so slide
  animations don't drag it) instead of following the player; it glides
  to the center with `follow_smoothing`, holds still while the player
  stays inside, glides to the new room's center on room change, and
  snaps back to the player when zooming out of overview. Rooms too big
  for the viewport fall back to normal follow. Floor teleports at
  overview zoom don't cut from the room-center view:
  Floor teleports at <1× zoom don't cut from the room-center view:
  `WorldCamera.defer_until_recentered` glides the camera onto the
  avatar at the ENTRY zoom (recenter_smoothing), then runs the
  switch. It is invoked by
  the three visual entry points BEFORE the transition overlay —
  `WorldBootstrap.switch_floor`, `Player._on_floor_portal_delay_
  elapsed` (re-entry re-validates the portal), and
  `FloorPanel._on_enter_pressed` — never inside
  `FloorManager.switch_floor`, which runs mid-slide and must stay
  synchronous. Floor teleports NEVER change the player's zoom:
  0.5× in → 0.5× out. While `TransitionOverlay.any_active()` the
  room overview is suspended so the camera stays on the avatar for
  the whole slide; it re-centers the room when the animation ends.
  Zooms ≥1× never engage the defer and are never altered. Room-to-room moves at <1× also suspend the overview:
  `Player.room_transition_active` is set while the cross-room move
  tween plays, the camera glides after the avatar through the room
  slide (the `was_overview` snap is suppressed so it never cuts),
  and the overview re-centers the new room when the tween ends.
  Room
  transitions are NOT deferred — they keep the instant overview
  recenter. `_recenter_firing` guards re-entrant defer calls and
  repeated defers keep the current phase so held keys can't restart
  the sequence; editor mode flushes a pending action immediately so
  it can't soft-lock, and defers never engage while the camera is in
  editor mode (creation-mode floor switches stay synchronous).
  DebugHud adds a `Mode: CREATION` line with view + cursor cell.
  Creation Mode (Phase 2): the Create Room tool (C toggles, GRID view
  only) drags LMB rectangles on the global grid — each drag adds one
  section to the pending shape (`_pending_sections`); releasing keeps
  it, Backspace undoes the last section, and X opens a PixelUi
  confirmation panel (auto "x,y" room id, read-only, section/cell/bounds
  info, Create/Cancel). Sections must be sized (2..1024 cells per axis,
  `Floor.MIN_ROOM_DIMENSION`), non-overlapping, edge-connected to the
  pending union, cell-clear of existing rooms, and the finished shape
  must share an edge with an existing room
  (`FloorGeometry.cells_share_edge` — corner contact doesn't count);
  an empty floor accepts its first room.
  Preview colors: green valid / orange overlap / yellow isolated or
  disconnected / red invalid. Rooms may be non-rectangular: a spec's
  `shape_sections` (global rects, `FloorRoomSpec`) become the Room's
  LOCAL `shape_sections` relative to the footprint bounding box, and
  `Room.cells` only contains footprint cells — every per-cell system
  (movement, building, saves, queries) is cell-exact automatically.
  `global_origin`/`size` normalize to the union bbox; bbox "holes" are
  not room cells and may be filled by other rooms. Sections persist in
  layout.json (`"sections"` per entry); room saves stay compatible via
  the bbox size/origin. The panel has
  two visibility checkboxes (both default on): `show_from_outside=false`
  hides the room until the player enters it, `show_outside=false` fades
  out adjacent rooms' whole Room.modulate (floors, tiles, carpets,
  blocks, markers — edge AND corner contact) while it is primary —
  RoomVisuals animates both (slide for rooms, alpha fade for rooms).
  Flags live on
  FloorRoomSpec/Room and persist in layout.json. Esc/RMB/V/B
  cancel drags and panels safely. Confirming calls
  `FloorManager.add_room_to_active_floor(spec)`, which re-validates
  everything server-side, creates just that room via the normal
  `_create_room` path (world default floor/tile — no RoomDefinition
  required), appends the spec, sets entry/spawn when the floor was
  empty, runs idempotent `auto_connect_adjacent_rooms`, marks dirty,
  and writes `layout.json`. Requires an active floor.
- Room inspector/delete: an LMB click (press+release, no drag) on a
  room in GRID view opens a panel with id/origin/size/contents.
  `FloorManager.can_delete_room` allows deletion only when the room has
  no placed contents (`Room.placed_content_counts` — blocks/furniture,
  anchored carpets, non-default tile overrides), the player is not
  inside, it is not the last room, it has no explicit floor
  connections, and every edge-adjacent room keeps another neighbor.
  `remove_room_from_active_floor` unregisters runtime connections,
  rewrites `connections.json` immediately, reassigns entry/spawn when
  the entry room is deleted, drops the spec, and persists layout.json.
  Deleting a room also removes every spawn point inside it — allowed
  only while the floor keeps `Floor.MIN_SPAWN_POINTS` afterwards
  (`can_delete_room` refuses otherwise). Spawn points themselves are
  managed by `FloorManager.place_spawn_point`/`remove_spawn_point`
  (active floor) and the `*_on_floor` variants (multiplayer runtime
  worlds): global world cells, must lie inside a room's footprint
  (cell-exact for shaped rooms), max 4 per floor, min 1 always kept;
  placing/removing resyncs entry_room_id/spawn_position to
  spawn_points[0] and persists layout.json. Floors registered without
  an explicit list derive one point from entry/spawn
  (`_normalize_spawn_points`); `spawn_cell_room(cell)` resolves the
  containing spec. Floor entry uses `FloorManager.spawn_placement_for`:
  a random spawn point's room+local cell (shuffled candidates, legacy
  entry/spawn fallback) — used by `_ensure_player_placement` and the
  multiplayer `_handle_floor_transition` (server picks per player and
  ships it in snapshot["spawn"]). Every floor entry — F7 travel, boot,
  MP join (`_spawn_body` also picks via `spawn_placement_for` and the
  welcome RPC propagates it) — lands on a random spawn point; saved
  player_state never resumes a position on floor paths. The
  panel's Delete is two-step: the first press only arms it (button
  becomes "Confirm", status prompts), the second press deletes; the arm
  resets whenever the panel closes or another room is inspected.
- Spawn point tool: G toggles it in GRID view (like C for Create
  Room). LMB press+release on a cell places a spawn point there when
  the cell is inside a room and the floor is below
  `Floor.MAX_SPAWN_POINTS`; clicking an existing spawn cell removes it
  while more than `Floor.MIN_SPAWN_POINTS` remain. Spawn cells draw
  `spawn_cell_iso.png` markers plus a tinted cursor ghost (green =
  place allowed, dimmed = would remove, red = refused; neutral on
  multiplayer clients since the verdict is server-side). On clients
  the click sends a `spawn` structural op
  (`request_struct_spawn` -> `_handle_struct_spawn` -> broadcast ->
  `replica_apply_spawn`) instead of mutating locally. HUD shows the
  tool hint and `n/4` count.
- Administration Mode: E inside Creation Mode swaps the blueprint for
  the plain room view plus two battle-start tools — H marks ALLY
  cells, E marks ENEMY cells (room-local, toggled per click; Q/F/Esc
  returns to Creation Mode). Marks live on
  `FloorRoomSpec.ally_cells`/`enemy_cells`, mutate through
  `FloorManager.toggle_battle_cell`/`can_edit_battle_cell` (inside a
  room footprint required; clients are server-authoritative like
  other structural edits), and persist inside layout.json via
  `spec_to_layout_entry`/`spec_from_layout_entry`. At encounter start
  `CombatManager._apply_battle_start_cells` picks one random
  standable marked cell per side — the player avatar `place_at`s the
  ally cell and EACH enemy `place_at_world`s its own marked enemy
  cell (pool order = spawn order; extras keep positions) before
  combatants capture their start cells; empty/unusable marks keep
  legacy positions. `_dedupe_battle_start_cells` then guarantees
  unique start cells (the player keeps its cell; a duplicated foe
  bumps to the nearest free standable cell) so `add_combatant`
  can't reject a stacked roster restore or edge-case mark. Clicking
  a room with no battle tool armed opens
  the room inspector, which in admin mode also shows a "Hostile
  Room" checkbox (`FloorRoomSpec.hostile` via
  `FloorManager.set_room_hostile`) and an "Enemies…" button; R opens
  the enemy catalogue panel for the room under the cursor. The
  catalogue edits `FloorRoomSpec.enemy_spawns`
  (`[{"enemy": <EnemyCatalog id>, "count": <max live population>}]`
  via `FloorManager.set_room_enemy_spawns`) — count is the cap on
  LIVING foes of that id in the room: the director keeps refilling
  after kills (battle or not), and manual/summon/prototype spawns of
  the same id count toward it (`""`-id foes map to slime). `EnemyCatalog` (Scripts/Combat) defines spawnable types
  (slime, crawler, baby green slime, baby white slime: display name,
  art root, HP, plus optional `attack_range`/`attack_damage`/
  `attacks_per_turn`/`move_budget`/`ai`/`heal_amount`/`heal_every`
  combat fields — absent fields keep the melee defaults). Combat
  stats resolve through `_foe_catalog_id`, so `""`-id foes (prototype
  spawns, bare `spawn_enemy_at`) get the SLIME def. The slime
  (`SLIME`) flurries: `attack_damage` 4 x `attacks_per_turn` 2 —
  `enemy_take_turn`'s default branch loops swings while range+LOS
  hold (`act_used` only gates the first; the resolver never rejects
  on it). The baby green slime
  (`GREEN_SLIME`) is a ranged hit-and-run foe (range 3, 1 dmg, 3-cell
  budget, `ai: hit_and_run` — `_hit_and_run_turn` closes to the
  FARTHEST reachable cell inside attack range, attacks, then
  retreats to the farthest reachable cell; both BFS runs use the
  REMAINING move allowance). `_enemy_retreat_move` is smart: it only
  fires when the player could close to melee before the enemy's next
  turn (dist - player `move_budget` <= 1) AND the best cell gains at
  least `KITE_MIN_GAIN` (2) cells of separation — small shuffles
  waste the next approach, so the foe holds and attacks again.
  The baby white slime (`WHITE_SLIME`) is
  a support foe (`ai: support`, range 2, 1 dmg, 2-cell budget):
  on its first own turn and every `heal_every`
  (2) turns after, `_support_turn` heals the most wounded living ally
  for `heal_amount` (4) via `_support_heal` (+ green heal number),
  then approaches to the farthest in-range cell, attacks, and
  retreats via the same smart-kite rule. Cadence
  reads `Combatant.turns_taken`, incremented in
  `CombatSession._advance_turn` each time a turn begins. `resolver.
  attack` takes optional `max_range`/`base_damage` params (defaults =
  the classic range-1/2-damage profile). `CombatEnemy.enemy_id`/
  `max_hp`/`display_name` carry the catalog def into combat.
  `CombatManager._update_enemy_spawns` runs a spawn director: every
  `SPAWN_INTERVAL` (12s) each configured room picks AT MOST ONE
  under-filled `enemy_spawns` entry — randomly among the
  eligible ones via `randi()` when several qualify — and gets ONE
  enemy at a random standable cell (`_pick_spawn_cell`,
  ≥3 cells from a player inside the room), single-player only;
  spawned foes wander like the prototype. The director keeps running
  DURING encounters — fresh spawns can't join the live session
  (roster snapshotted at start) and can't trigger a new one until it
  ends. Waves are STAGGERED: `_spawn_wave` only queues
  `{room, enemy_id, cap}` entries into `_pending_spawns` and
  `_update_enemy_spawns` drains at most ONE per frame
  (`_spawn_next_director_enemy` re-validates room + cap at pop
time), so a multi-room wave never stacks every spawn's cost on one
  frame; the queue clears only on multiplayer entry and floor
  switch.
  Perf caches: `CombatEnemy.warm_art_cache()` (called from
  WorldBootstrap on single-player boots) pre-builds every catalog
  pack's SpriteFrames into the static `_art_cache` (~250ms once at
  load) so first spawns don't decode PNGs mid-game; `_room_grids`
  caches one CombatGrid per room shared by wander/spawn/summon cell
  picks; `_occupied_cells_for(room)` builds a world-cell set once
  per pick instead of scanning `enemies` per candidate cell;
  `_room_foes_cache` buckets `_enemies_in_room` per room (rebuilt on
  `_mark_enemies_dirty` — bumped by spawn/prune/teardown/floor
  switch/enemy moves); `_nearest_enemy_in_room` is memoized on
  (layout version, player room, player cell) and `_can_interact`
  range-checks BEFORE the modal/MP group lookups; the hover
  `foe_sig` rebuilds only when `_layout_version` moves (enemy
  moves/defeats); `set_room_deemphasis`/`foe.visible` early-out when
  unchanged. `FloorRoomSpec.hostile` + live foes + player inside
  = auto encounter, ENTRY-ONLY: `_update_hostile_trigger` evaluates
  once per room visit — a peaceful/empty entry resolves immediately
  and mid-visit director spawns never aggro, while an entry whose
  foes are present but whose guards are still blocked (transition
  slide, modal) stays pending in `_hostile_pending_room` and retries
  each frame until the encounter can start. Leaving and re-entering
  re-evaluates; `_on_floor_switched` clears the pending room.
  `_check_hostile_room` → `start_hostile_encounter` shares
  `_begin_encounter` with `start_encounter` but skips the
  INTERACT_RANGE check. Encounter guards still apply (no session,
  not mid-move, MP off) except that hostile auto-start ignores
  Build Mode (`construction_mode`): `_modal_open` was split into
  `_blocking_modal` (panels/chat/editors — still block everything)
  plus the construction check that only `_encounter_ready` (the E
  path) honors. Once combat starts, `any_active` locks the
  placement controller anyway.
- Floor portals (Phase P1): `FloorPortal` resources on
  `Floor.portals` link one GLOBAL world cell to another floor —
  independent from `RoomConnection` (which stays intra-floor).
  Fields: `portal_id` (deterministic `portal_x_y` from the cell),
  `room_id`, `world_cell`, `destination_floor_id`, and optional
  `destination_world_cell` (arrival override — `NO_DESTINATION_CELL`
  sentinel = normal random spawn). The arrival cell must sit inside
  a room footprint of the DESTINATION floor (`_can_place_portal`
  refuses bad cells at authoring time); pointing it at another
  portal's cell creates portal-to-portal chains. A stale arrival
  (e.g. its room was later deleted) only warns in `validate_floor`
  and falls back to spawn placement at travel time via
  `arrival_placement_for_cell` — it never blocks floor loading.
  `FloorManager.switch_floor_at(id, cell)` / `_arrival_override_cell`
  carry the override through single-player switches (consumed by
  `_ensure_player_placement` even with no player bound); multiplayer
  resolves it server-side in `_handle_floor_transition` — the client
  never sends it. Managed by
  `FloorManager.place_portal`/`remove_portal`/
  `update_portal_destination` (active floor) and the `*_on_floor`
  variants (runtime worlds): cell must be inside a room footprint,
  free of other portals, and NOT covered by an interactive
  RoomConnection (`portal_cell_status`/`can_place_portal` verdicts);
  destination must be another registered floor — same-floor and
  unknown destinations refused. Portals persist inside layout.json
  (and floor_def.json/snapshots via `layout_data`) — one
  authoritative representation, malformed entries skipped with a
  warning, missing key = untouched. `delete_floor` prunes portals on
  other floors targeting it (persisting each affected layout);
  room delete drops portals inside the room; `load_floor`/
  `materialize_runtime_floor` snapshot+restore portals on refused
  loads like specs/spawns. Trigger: after a successful in-room step,
  `Player._trigger_floor_portal` looks up `portal_at(world_cell)` on
  the bound world only (skips readonly/MP-replica worlds and stale
  destinations), arms `_floor_portal_pending`, and
  `floor_portal_delay` (0.18s, effectively max(delay, move_duration)
  so the step tween always finishes first — otherwise place_at cuts
  it short and the sprite snaps) later calls `switch_floor(destination)`
  or `switch_floor_at` when the portal has an arrival cell — save
  outgoing, materialize, spawn/arrival placement, rollback on failure.
  Portal cells and interactive
  connection cells are mutually exclusive by placement rule, so the
  two trigger paths never compete. Creation Mode H tool (GRID view):
  LMB opens a panel — place mode on free cells (destination picker
  lists floors by name, current floor excluded, Place disabled with
  reason on invalid cells), edit mode on existing portals (retarget
  or Delete); purple diamond markers + destination labels draw in
  GRID view. The portal panel's "Arrive at" picker offers Random
  spawn or any portal on the destination floor (portal chains).
  Multiplayer (Phase P2): portal DEFINITIONS reach clients
  free via WorldSnapshot (`layout_data` -> `apply_layout_data`), but
  ACTIVATION is server-authoritative — a client steps on a portal
  cell, `Player._on_floor_portal_delay_elapsed` calls
  `MultiplayerManager.request_portal_transition(world_cell)` (only the
  CELL is sent), and `_handle_portal_transition` validates against
  `_peer_floor` + `portal_at_on_floor` + the body's authoritative
  `room.world_cell_coordinates(grid_position)` (movement is
  server-validated via `_rpc_move_request` -> `body.request_move`),
  derives the destination AND the optional arrival cell from the
  portal itself (server data — clients cannot pick a landing cell),
  then delegates to the shared `_handle_floor_transition` C2
  pipeline, which resolves `arrival_placement_for_cell` before
  falling back to `spawn_placement_for`. Dedicated-server
  bodies never self-trigger. Server in-flight guard (P2.1):
  `_transition_inflight[peer_id] = {id, msec}` is acquired at the
  commit point and held until the client acks the travel snapshot via
  `_rpc_transition_done` (id-matched through `_release_transition_guard`),
  the `TRANSITION_INFLIGHT_TIMEOUT_MS` (20s) safety window expires
  (lost-ack recovery), or the peer disconnects — requests while held
  reject `busy`; snapshot prep now runs BEFORE any mutation so
  `snapshot_failed` rejects leave no guard/body/floor changes. Client
  `transition_timeout` (12s) watchdog releases input + emits
  `transition_result(false, &"timeout")` via a serial-checked
  `_on_transition_timeout`; transition_id = the client request serial,
  echoed in the snapshot's `"transition_id"` — `_complete_travel_snapshot`
  always applies world+spawn (server committed) but only a matching id
  completes the pending request, unlocks input and emits success; stale
  or late snapshots apply silently and still send the done-ack.
  Visual transitions (Phase P3): `TransitionOverlay`
  (`Scripts/UI/TransitionOverlay.gd`, CanvasLayer group
  `transition_overlay`, built by WorldBootstrap) is pure presentation —
  it never decides transition success. The visual language reuses the
  room slide animation: `RoomVisuals.slide_all_out()` slides every
  visible room down/off, `slide_all_in()` slides the destination
  floor's rooms in from above, `slide_all_home()` snaps bulk-exited
  rooms back on failure (tracked in `_bulk_exit_rooms`). Rooms mid
  EXIT slide at slide_all_in time are the should-be-hidden set —
  slide_all_in snaps them hidden instead of sliding them in, or they
  would stay visible forever (exit slides keep room.visible true and
  nothing re-evaluates visibility after the transition). Entities are
  NEVER hidden — the player stays visible through the whole
  transition (input unlocks the instant the destination world is
  ready; they can walk during slide-in). Single-player `play_transition(callable)` is
  DEFERRED: slide-out plays, then the callable runs once the screen
  has cleared, then slide-in — the result arrives via the
  `transition_completed(success)` signal (play_transition returns
  true = started; with `room_slide_duration == 0` or no visible rooms
  it falls back to a fully synchronous call returning the real
  result). The MP client path is signal-driven:
  `MultiplayerManager.transition_requested` slides out and parks in
  WAITING (the server round-trip IS the loading wait); the snapshot
  applies the new world, then `transition_result(accepted, reason)`
  (id-matched per P2.1) slides in, or slide_all_home restores the old
  floor on rejection/timeout. `play_transition` refuses while any
  transition is in progress; the pre-transition `local_input_locked`
  state is captured once so re-entry can't wedge the lock. Per-player
  isolation is structural — each client owns one overlay fed only by
  its local lifecycle signals; nothing is broadcast.
  Portal lifecycle hardening (Phase P4): client `_pending_avatar_spawns`
  queues the latest spawn/state per peer when the floor matches but the
  room is not materialized yet — retried per frame, deduplicated,
  cleared on despawn/floor-change/disconnect; wrong-floor states are
  discarded. `_rpc_floor_transition_rejected` echoes the request
  `transition_id` and the client honors only a match to its live
  pending serial (`_handle_transition_rejected`; id 0 = unversioned
  legacy). `_rpc_move_request` drops requests while the sender's
  transition is unresolved. Occupied-floor delete is intentionally
  rejected `occupied` BEFORE any mutation (no evacuation); a pending
  join snapshot (`_pending_peers`) also blocks primary-floor delete
  (`busy`). Floor-op rejection reasons map to friendly FloorPanel
  text. Listen-server host travel is deferred — no host-player mode
  exists (see MULTIPLAYER_STATUS.md).
  `TransitionOverlay.any_active(tree)` lets building UI
  (BlockPlacementController) refuse input mid-transition;
  `find_overlay` locates it. `WorldBootstrap.switch_floor`,
  `FloorPanel` Enter (which also surfaces async failures via
  `transition_completed`), and the Player portal delay callback all
  route through it; bare `FloorManager.switch_floor` bypasses the
  transition (used by tests).
- Floor layout persistence: `FloorSaveSystem.save_layout/load_layout`
  store room SPECS (id/origin/size/definition path/colors) plus
  `entry_room_id`/`spawn_position`/`spawn_points`/`portals` as
  `user://floors/<id>/layout.json`
  — res:// .tres files are never modified at runtime.
  `FloorManager._apply_layout_override()` runs at the top of
  `load_floor`/`activate_floor`, replacing `floor_def.rooms` (and
  entry/spawn) in memory; `add_room_to_active_floor()` writes it on
  creation and `save_active_floor()` rewrites it on every F5/switch
  save. `load_floor` snapshots specs+entry+spawn+spawn_points+portals
  before the override and restores them when validation refuses the
  load,
  so invalid layouts never poison the in-memory Floor. Corrupt/missing
  layout = ignored with a warning, never fatal.
- Floor management (create/delete): `FloorManager.create_floor(id,
  name, specs, auto_connect)` builds a Floor in memory, validates it,
  registers it, and persists the full definition to
  `user://floors/<id>/floor_def.json` via
  `FloorSaveSystem.save_floor_definition` — self-contained (specs,
  entry/spawn, connections, metadata) since res:// is never written.
  Empty spec lists get a default 8x8 room. `_ready` also calls
  `_load_saved_floor_definitions()`, which rebuilds Floors from every
  floor_def.json under `FloorSaveSystem.save_root` (duplicate ids
  lose to shipped res:// floors via register_floor). Connections
  round-trip through `FloorSaveSystem.connection_to_dict/from_dict`.
  `can_delete_floor`/`delete_floor` refuse unknown ids and the last
  remaining floor; deleting the ACTIVE floor first `switch_floor`s to
  a fallback (saving outgoing state, rebuilding the world) so no stale
  references remain, then `unregister_floor` +
  `FloorSaveSystem.delete_floor_save` (recursive dir removal) drops
  all its data.
- Structural mutation guard (Phase C1): `MultiplayerManager.is_client
  (tree)` is the single role check (group "multiplayer_manager",
  mode==CLIENT — single-player has no node, server reports SERVER).
  `FloorManager.structural_edits_readonly()` delegates to it and every
  public structural mutator refuses while true: register/unregister_
  floor, create/delete_floor, switch/load/activate_floor,
  add/remove_room_to_active_floor. Internal replica paths are
  deliberately unguarded — `load_floor_without_save` (client boot),
  `materialize_floor`, `apply_layout_data`, `WorldSnapshot.apply`.
  FloorPanel renders read-only on clients for STRUCTURAL edits (list/
  ACTIVE badge intact; New Floor and Del disabled + handler guards)
  but Enter stays enabled — it sends a travel REQUEST (Phase C2);
  FloorEditor keeps inspection but refuses the create-room
  tool, room delete, visibility checkboxes, and panel-create, with a
  HUD read-only line. StructuralGuardSmokeTest covers all of it with
  a bare mode=CLIENT manager node.
- Per-player floor transitions (Phase C2): players may stand on
  different floors simultaneously. The server keeps one RoomWorld per
  OCCUPIED floor — the bound `room_world` serves the FloorManager's
  active (boot) floor; `FloorManager.runtime_worlds` maps other floor
  ids to `WorldBootstrap.create_floor_world(id)` instances (fully
  configured clones: catalogs, grid, scenes). `materialize_runtime_
  floor(id, world)` materializes + hydrates via `load_room_states`/
  `save_room_states` (room contents + connections only — NO
  player_state.json, since bodies are not world state). Peer→floor
  lives in `MultiplayerManager._peer_floor`; `_world_for_peer`/
  `_world_for_floor` resolve the right RoomWorld for build ops and
  `_player_world_cells` (occupancy is per-world). Room ids are only
  unique per floor, so spawn/state/build-result payloads all carry
  `floor_id` and clients filter against `_my_floor_id`.
  CRITICAL: `Player.room_world` must be set at every bind site
  (spawn, body/avatar spawn, floor transition both directions,
  `_ensure_player_placement`, `_apply_saved_player_state`,
  `_reconcile_local`) — `Player._room_world()` falls back to the
  "room_worlds" group only when unset, which is ambiguous once the
  server hosts several floor worlds (bodies on forest/village were
  resolving transitions against the motel world → reconcile jumps).
  Transition flow: client `request_floor_transition(floor_id)` (F7
  Enter or `--travel=<id>`) -> `_rpc_floor_transition_request` ->
  server `_handle_floor_transition` validates (body exists =
  world-synced, floor registered, not already there), materializes
  the destination world on first visit, saves the outgoing world's
  room states, reparents the body into `dest_world.entity_layer` at
  the floor's entry/spawn (footprint-snapped), then sends THAT peer a
  private snapshot (`WorldSnapshot.build(fm, dest_world, floor_def)`
  with snapshot purpose "travel" — applies + `_apply_transition_spawn`,
  no world_ready) plus rpc_id `_rpc_spawn_player` for occupants of the
  new floor and `_rpc_despawn_player` for the leaver. Rejections go
  through `_rpc_floor_transition_rejected` and unlock input;
  `transition_result` signal reports the outcome. Snapshots now carry
  `floor_def` (floor_def.json format) so clients register floors the
  server created at runtime via `FloorManager.register_floor_replica`
  (unguarded — replica state, not a local edit). `_transition_pending`
  locks input/build requests until the destination snapshot lands.
  Known limits: runtime worlds are never
  freed on travel (reused per floor), server has no permissions model — any
  registered floor is travelable. FloorTransitionSmokeTest covers
  rejections, per-peer isolation, runtime-world materialization, and
  the replica apply path.
- Authoritative room structural ops (Phase C3): clients create/delete
  rooms and toggle `show_from_outside`/`show_outside` through
  `MultiplayerManager.request_struct_create/delete/visibility` ->
  `_rpc_struct_op` -> `_handle_struct_op`. Requests carry op kind,
  floor_id, room spec (FloorSaveSystem.spec_to_layout_entry shape) or
  room_id, both visibility flags, and share the build-op id dedup
  (`_build_op_max`/`_claim_build_op` — one monotonic serial per client
  for ALL op kinds). The server derives the peer's floor from
  `_peer_floor` and rejects `wrong_floor`/`not_ready`/`duplicate`/
  `unknown_op`; validation reuses the FloorManager cores which were
  refactored floor-scoped: `_add_room_to_floor`/`_remove_room_from_
  floor`/`_can_delete_room`/`_set_room_visibility` take
  (floor_def, world[, occupied, persist]) — public wrappers
  (`add_room_to_floor`, `remove_room_from_floor`,
  `can_delete_room_on_floor`, `set_room_visibility_on_floor`) resolve
  via `world_for_floor` and persist (layout.json + connections.json on
  delete); `persist=false` + the `replica_*` ops are the client path.
  Delete occupancy is multiplayer-aware: `_occupied_room_ids(world)`
  maps every authoritative body (all `_bodies` on that floor's world
  plus the server's own avatar) to its room_id — the local "player"
  group alone is insufficient. Accepted ops broadcast
  `_rpc_struct_result.rpc` to everyone with floor_id + requester;
  clients drop other floors' ops, QUEUE ops arriving before the
  snapshot finishes (`_pending_struct_ops`, flushed by
  `_flush_pending_struct_ops` on join/travel/rejected-transition —
  reliable ordering puts the snapshot ahead, and `_apply_struct_
  payload` is idempotent so snapshot-carried changes count as
  consistent). `struct_result` signal feeds FloorEditor, which sends
  requests instead of mutating on clients (`_struct_manager`,
  `_struct_pending` HUD count, `_on_struct_result` refreshes panels;
  `payload.requester` distinguishes own ops from observers').
  `--struct-op=create:rx,ry:ox,oy:w,h|delete:rx,ry|vis:rx,ry:a,b|
  spawn:x,y:0|1` (x,y is a world CELL, 0 removes / 1 places) fires
  requests headless after sync. StructuralOpsSmokeTest covers
  the C3 matrix.
- Authoritative floor ops (Phase C4): floor create/delete are
  catalog-global (not floor-scoped), so they use their own RPC pair
  `request_floor_create/delete` -> `_rpc_floor_op` ->
  `_handle_floor_op`, sharing the `_build_op_max` dedup serial.
  Requests carry only `floor_id`/`display_name`; the server derives
  the canonical definition itself via `FloorManager.create_floor`
  (validates id via `FloorSaveSystem.floor_dir`, rejects duplicates,
  persists `floor_def.json`) and broadcasts
  `_rpc_floor_result.rpc` to ALL clients with the
  `floor_definition_data` payload — clients register via
  `register_floor_replica`/`_floor_from_saved_data` (no disk). Delete
  reuses `can_delete_floor` (protected/last-floor rules) plus a
  multiplayer occupancy sweep over `_floor_id_for_peer` for every
  body — occupied floors reject with `occupied`, no evacuation.
  Active-floor delete first `switch_floor`s to a fallback, then
  `_migrate_runtime_bodies_to_bound` rebinds any bodies parked in the
  fallback's runtime_worlds entry into the bound world before
  `release_runtime_world` + `unregister_floor` +
  `delete_floor_save`. Ordering/sync: every WorldSnapshot now carries
  a `"floors"` catalog (all `floor_definition_data` entries) and
  `apply` reconciles replicas — self-healing for joins and missed
  broadcasts; reliable ordered RPCs keep broadcasts behind the
  snapshot that contains them. Client-side
  `unregister_floor_replica` refuses the ACTIVE floor (divergence
  surface, resolved by next snapshot). FloorPanel create/delete
  buttons stay enabled on clients and send requests; `floor_result`
  signal refreshes the list/status. `--floor-op=create:id[:name]` /
  `delete:id` (repeatable) and repeatable `--travel=` fire headless
  after sync. FloorOpsSmokeTest covers the C4 matrix.
- Authoritative persistence (Phase D): the dedicated server is the
  only persistence owner — clients never write floor saves. Dirty
  tracking is floor-scoped: `FloorManager._dirty_floors` maps
  floor_id -> true, fed by `mark_floor_dirty(floor_id)` called from
  every mutation core (content changes via `_on_world_content_changed`
  attributed through the `_world_floor` world->floor map, struct ops,
  visibility, room create/delete, floor create). `_persist_paused`
  suppresses marking during materialize/hydrate so loading never
  dirties; `mark_floor_dirty` no-ops when `structural_edits_readonly`
  so replica applies stay clean. `save_floor_state(id)` persists ONE
  floor through the existing format — `world_for_floor` resolves the
  bound world OR the `runtime_worlds` entry, `save_room_states`
  (rooms+connections, never player_state.json) then layout.json then
  the manifest as commit marker; floors with no materialized world
  still get layout+manifest (created-but-unvisited floors). Failed
  saves keep the floor dirty. `save_all_dirty()` returns
  {saved, failed} and prunes unregistered ids. Autosave:
  `MultiplayerManager._run_autosave` fires every `_autosave_interval`
  s (`--autosave=`, default 60, 0 disables) on the dedicated server —
  synchronous, dirty-only, mid-save mutations simply re-dirty.
  Shutdown: `WorldBootstrap._exit_tree`/`WM_CLOSE_REQUEST` call
  `_net_manager.shutdown_save()` for dedicated servers (sets
  `_shutting_down`, which makes `_handle_floor_op`,
  `_handle_struct_op`, `_handle_floor_transition`, `_rpc_build_place`
  and `_rpc_build_remove` reject/ignore new mutations); single-player
  keeps `save_game()`. `save_game()` on a dedicated server delegates
  to `save_all_dirty`. Debug: `--autosave=N`, `--shutdown-after=N`
  (quits after N s so shutdown-save is testable headless).
  ServerPersistenceSmokeTest covers the D matrix.
- Neighborhood: the visible set is the primary room plus rooms within
  `spatial_neighborhood_depth` BFS hops of bounds adjacency (a room's
  `global_bounds()` grown by `neighborhood_padding` world cells must
  intersect — size- and position-aware) UNION rooms within
  `connection_neighborhood_depth` hops of the connection graph.
  `get_visible_room_coordinates()`, `get_spatial_neighbors()`,
  `spatial_distance_from_primary()`, `get_connected_room_ids()`, and
  `connection_distance_from_primary()` expose it; F3 shows counts.
- Multiplayer (Phases A–D complete — see MULTIPLAYER_STATUS.md):
  `MultiplayerManager` (`Scripts/Net/`, Node
  child of WorldBootstrap named "MultiplayerManager" — the stable RPC
  path) exists ONLY when launch args request it; no args = pure
  single-player. `-- --server` runs a dedicated ENet server (peer 1,
  headless-friendly; on a normal exit it saves every dirty floor —
  Phase D below), `-- --client[=IP] --port=N`
  connects (default 127.0.0.1:7777), `--autowalk` paces the local
  player for headless tests. The server owns one authoritative Player
  body per peer (`network_remote=true`: no "player" group membership,
  no local input — remote avatars join "net_avatar" instead so camera
  follow and blueprint hiding keep working). Clients send move
  REQUESTS (directions via `move_requested` signal -> `_rpc_move_request`),
  never positions; the server re-validates with real Player rules and
  broadcasts `authoritative_state_changed`-driven `_rpc_player_state`
  (room id + local cell + elevation + facing). Clients predict locally
  and reconcile on divergence (`_reconcile_local`). Spawn flow:
  `peer_connected` -> `_rpc_welcome` (spawn + existing players) to the
  joiner + `_rpc_spawn_player` broadcast; `_rpc_despawn_player` on
  disconnect.
- World snapshot sync (Phase A): `WorldSnapshot` (`Scripts/Net/`,
  RefCounted) is the authoritative world transfer — `build()` on the
  server serializes `{version, floor_id, floor_def, layout, connections,
  room_states}` reusing `FloorSaveSystem.layout_data`,
  `FloorSaveSystem.floor_definition_data`,
  `RoomConnectionManager.serialize_all`, and
  `RoomSaveSystem.collect_room_state` per room (player position is
  deliberately excluded — avatars come from the spawn handshake).
  `floor_def` (floor_def.json format) lets a client register floors
  unknown to it via `FloorManager.register_floor_replica`;
  `build`'s optional third arg overrides `active_floor` for
  non-active runtime worlds, and `apply` honors a `"spawn"` dict for
  floor transitions.
  `apply()` on the client runs `FloorManager.apply_layout_data`
  (in-memory spec override sharing `_apply_layout_entries` with the
  layout.json path — never writes disk), `validate_floor`,
  `materialize_floor`, `deserialize_all`, then
  `RoomSaveSystem.apply_room_state` per room, and finally
  `_ensure_player_placement` + `floor_switched` so room-scoped refs
  rebind. Clients boot via `FloorManager.load_floor_without_save`
  (definition only — no layout.json override, no manifest check, no
  room hydration) and skip `apply_saved_player_state`; `WorldBootstrap`
  blocks all local world saves on clients (`_net_client_readonly`).
  Transport: reliable JSON chunked (`_rpc_snapshot_begin/chunk/end`,
  48 KiB chunks, snap_id + index/total, missing-chunk = abort);
  client replies `_rpc_world_ready`, and ONLY then does the server
  spawn bodies/avatars (`_pending_peers` + 15 s timeout kicks
  unacknowledged peers). Readiness gate: `MultiplayerManager.
  world_synced` gates `request_move` RPC forwarding AND the client's
  `Player.local_input_locked` (checked inside `_world_ui_blocked`, so
  no local prediction either) until the snapshot applies; server
  disconnect re-locks. `--saves=<dir>` redirects `FloorSaveSystem.
  save_root` for isolated test saves; `--dump-world` prints every
  room's blocks/contents once (server at boot, client post-sync) —
  diff the WORLD_DUMP lines to verify replication. `SeedFloorSave.gd`
  (`-s` script) writes a real motel save with chosen blocks/carpets
  into a `--root` dir for live tests.
- Build ops (Phase B1+B2): block, furniture, carpet and tile
  place/remove are all server-authoritative. `BuildOps`
  (`Scripts/Net/`, static) holds the shared rules: B1's
  `validate_place`/`validate_remove`/`apply_place`/`apply_remove` for
  plain blocks, plus the category-dispatching
  `validate_place_any`/`validate_remove_any`/`apply_place_any`/
  `apply_remove_any`/`topmost_at` used for every category. Validation
  mirrors the single-player rules per category: furniture uses
  `can_place_furniture` + rotated footprint + player occupancy;
  carpets use `Room.can_place_carpet` (no player check, like SP);
  tiles need only an existing cell; elevations are always recomputed
  server-side via `get_top_z_at`. Removal picks the topmost occupant
  by z-then-priority (block-layer 0 < tile 1 < carpet 2, same rule as
  `remove_at`) and verifies the request's category + identity
  (block/furniture: id+pos+elev[+rotation]; carpet: id+anchor+rotation
  +flip; tile: id+elev) — mismatches reject as `target_changed`.
  Player occupancy: block/furniture place checks every footprint
  cell; all removes check occupied cells (blocks) or the clicked
  cell (carpet/tile), across ALL player bodies.
  Clients route `BlockPlacementController.place_at`/`remove_at`
  through `MultiplayerManager.request_build_place/remove` (gated on
  `can_request_build()` = CLIENT + connected + world_synced).
  Wire: `_rpc_build_place/remove` (any_peer, reliable) carry op_id +
  a request Dictionary (room_id, cell, category, object_id, rotation,
  flip, and remove-identity fields pos/elev/anchor); server dedups
  per-peer op ids (`_claim_build_op` keeps the highest id seen per
  peer — client ids are monotonic, so replays are rejected forever,
  not just within a window), rejects to sender only via
  `_rpc_build_result(false, reason)`, applies once, then broadcasts
  `_rpc_build_result(true, payload)` to all clients — clients
  reproduce via `BuildOps.apply_*_any` with no re-request (a failed
  local apply pushes a divergence warning AND still emits
  build_result(true) — the server did accept; only the replica
  drifted). Accepted results arriving while `world_synced` is false
  or a floor transition is pending QUEUE in `_pending_build_ops`
  (same pattern as `_pending_struct_ops`) and flush via
  `_flush_pending_build_ops` on join/travel/rejected-transition/
  aborted-snapshot — without this, destination-floor ops arriving
  mid-transition were dropped by the floor filter and lost forever,
  leaving the replica without supporting blocks (later stacked
  placements then fail `can_place`). `_handle_build_result` is the
  RPC-split testable entry point. All build traffic is
  floor-scoped: requests validate against the SENDER's floor world
  (`_world_for_peer`), results carry `floor_id`, and clients drop ops
  for floors they are not visiting (room ids collide across floors).
  `can_request_build()` also requires no pending floor transition. Request fields are
  coerced via `BuildOps.req_int/req_float/req_bool` — raw
  int()/float()/bool() on Variant RPC data can abort a handler.
  `build_result` signal is the UI feedback hook. Debug args:
  `--build-op=place:x,y:category:id[:rot[:flip]]` (repeatable) and
  `--build-op=remove:x,y` (auto-detects topmost) fire 2 s + 1.5 s·i
  after sync; legacy `--build-place/--build-remove` still parse;
  `--dump-world=N` delays the WORLD_DUMP by N seconds (server dumps
  every materialized floor world plus a `peer_floors` map; it now
  lists explicit tile overrides and carpet anchors per room) and
  `--travel=<floor_id>` (repeatable, in order) requests client floor
  transitions once synced; `--autosave=N` / `--shutdown-after=N`
  drive the Phase D server persistence paths headless. Known limits:
  an abrupt kill/power loss bypasses the shutdown save — autosave
  bounds the loss; saves are synchronous on the main thread; no
  movement interpolation; no auth/encryption.
