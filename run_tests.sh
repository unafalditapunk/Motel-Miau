#!/usr/bin/env bash
# Miau Motel smoke test runner (Linux/macOS/Git Bash).
#
# Runs every headless smoke test in Scripts/Test/. Tests are
# independent processes with per-test scratch save dirs, so they run
# in parallel (JOBS env, default: CPU count capped at 8; JOBS=1 for
# sequential). Reporting stays in the deterministic TESTS order and
# the script exits nonzero if any test fails or is skipped.
#
# Usage:
#   ./run_tests.sh
#   GODOT=/path/to/godot ./run_tests.sh
#   JOBS=4 ./run_tests.sh
#   ./run_tests.sh RoomWorld        # run only tests matching a substring

set -u

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GODOT="${GODOT:-godot}"
FILTER="${1:-}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
case "$JOBS" in ''|*[!0-9]*) JOBS=4;; esac
[ "$JOBS" -lt 1 ] && JOBS=1
[ "$JOBS" -gt 8 ] && JOBS=8

TESTS=(
    PrototypeSmokeTest
    PlayerCollisionSmokeTest
    CameraSmokeTest
    PlayerDirectionSmokeTest
    RoomWorldSmokeTest
    RoomTransitionSmokeTest
    MainRoomWorldSmokeTest
    RoomLayoutSmokeTest
    RoomConnectionSmokeTest
    RoomNeighborhoodSmokeTest
    SaveIntegritySmokeTest
    FloorSmokeTest
    FloorPersistenceSmokeTest
    FloorPanelSmokeTest
    FloorManagementSmokeTest
    CreationModeSmokeTest
    TileSmokeTest
    TileVariantSmokeTest
    CarpetSmokeTest
    BuildingCatalogSmokeTest
    BuildingUiSmokeTest
    WorldSnapshotSmokeTest
    BuildOpsSmokeTest
    StructuralGuardSmokeTest
    FloorTransitionSmokeTest
    StructuralOpsSmokeTest
    FloorOpsSmokeTest
    ServerPersistenceSmokeTest
    SpawnPointSmokeTest
    PortalSmokeTest
    PortalTransitionSmokeTest
    PortalLifecycleSmokeTest
    TransitionOverlaySmokeTest
    AvatarPanelSmokeTest
    CombatGridSmokeTest
    CombatSessionSmokeTest
    CombatEncounterSmokeTest
    MutantCursedSmokeTest
    CombatHotbarSmokeTest
    DebugChatSmokeTest
    EnemyWanderSmokeTest
    AmbientLightSmokeTest
    CombatVfxSmokeTest
    AdministrationSmokeTest
    MultiEnemyCombatSmokeTest
    EnemyRosterSmokeTest
    HostileSpawnSmokeTest
)

if [ -n "$FILTER" ]; then
    FILTERED=()
    for t in "${TESTS[@]}"; do
        case "$t" in *"$FILTER"*) FILTERED+=("$t");; esac
    done
    TESTS=("${FILTERED[@]}")
fi

if [ -n "$FILTER" ] && [ ${#TESTS[@]} -eq 0 ]; then
    echo "No smoke tests match filter '$FILTER'." >&2
    exit 2
fi

if ! command -v "$GODOT" >/dev/null 2>&1 && [ ! -x "$GODOT" ]; then
    echo "Godot executable not found: $GODOT" >&2
    echo "Set GODOT=/path/to/godot or pass it as the first argument environment." >&2
    exit 2
fi

RESULTS_DIR="$(mktemp -d)"
trap 'rm -rf "$RESULTS_DIR"' EXIT

run_one() {
    local test="$1"
    local out="$RESULTS_DIR/$test.out"
    local code_file="$RESULTS_DIR/$test.code"
    local script="res://Scripts/Test/$test.gd"
    if [ ! -f "$PROJECT_ROOT/Scripts/Test/$test.gd" ]; then
        echo "SKIPPED (script missing)" > "$out"
        echo 97 > "$code_file"
        echo 0 > "$RESULTS_DIR/$test.time"
        return
    fi
    local t0
    t0=$(date +%s%N)
    "$GODOT" --headless --path "$PROJECT_ROOT" -s "$script" > "$out" 2>&1
    echo $? > "$code_file"
    # elapsed milliseconds for profiling
    echo $(( ($(date +%s%N) - t0) / 1000000 )) > "$RESULTS_DIR/$test.time"
}
export -f run_one
export GODOT PROJECT_ROOT RESULTS_DIR

printf '%s\n' "${TESTS[@]}" | xargs -P "$JOBS" -I{} bash -c 'run_one "$@"' _ {}

FAILED=()
RAN=0
TOTAL=${#TESTS[@]}
for test in "${TESTS[@]}"; do
    local_out="$RESULTS_DIR/$test.out"
    code=$(cat "$RESULTS_DIR/$test.code" 2>/dev/null || echo 1)
    RAN=$((RAN + 1))
    output=$(cat "$local_out" 2>/dev/null)
    if [ "$code" = "97" ]; then
        printf '%-32s SKIPPED (script missing)\n' "$test"
        FAILED+=("$test (missing)")
        continue
    fi
    marker=$(printf '%s\n' "$output" | grep -oE '[A-Z_]+_SMOKE: (OK|FAILED[^[:space:]]*)' | head -1)
    case "$marker" in
        *": OK")
            if [ "$code" -eq 0 ]; then
                printf '%-32s OK\n' "$test"
                continue
            fi
            ;;
    esac
    reason="$marker"
    [ -z "$reason" ] && reason="no SMOKE marker (exit $code)"
    printf '%-32s FAIL: %s\n' "$test" "$reason"
    FAILED+=("$test")
    printf '%s\n' "$output" | grep -E 'SCRIPT ERROR|Parse Error|FAIL:' | head -6 | sed 's/^/    /'
done

# Slowest-tests summary (per-test wall time under parallel load).
if [ ${#TESTS[@]} -gt 1 ]; then
    echo ""
    echo "Slowest tests:"
    for test in "${TESTS[@]}"; do
        t=$(cat "$RESULTS_DIR/$test.time" 2>/dev/null || echo 0)
        printf '%s %s\n' "$t" "$test"
    done | sort -rn | head -8 | while read -r t name; do
        printf '  %6d ms  %s\n' "$t" "$name"
    done
fi

echo ""
if [ ${#FAILED[@]} -eq 0 ] && [ "$RAN" -eq "$TOTAL" ]; then
    echo "ALL TESTS PASSED ($RAN/$TOTAL)"
    exit 0
else
    echo "TESTS FAILED: ${FAILED[*]}"
    exit 1
fi
