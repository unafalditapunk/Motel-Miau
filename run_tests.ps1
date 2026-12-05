# Miau Motel smoke test runner (Windows PowerShell).
#
# Runs every headless smoke test in Scripts/Test/. Tests are
# independent processes with per-test scratch save dirs, so they run
# in parallel (Jobs env/param, default: CPU count capped at 8;
# -Jobs 1 for sequential). Reporting stays in the deterministic order
# and the script exits nonzero if any test fails, is skipped, or logs
# an engine error outside the deliberate-failure allowlist.
#
# Usage:
#   .\run_tests.ps1                      # uses the default Godot path below
#   .\run_tests.ps1 -Godot "C:\path\to\Godot_console.exe"
#   .\run_tests.ps1 -Jobs 4
#   $env:GODOT = "C:\path\to\Godot_console.exe"; .\run_tests.ps1

param(
    [string]$Godot = $(if ($env:GODOT) { $env:GODOT } else { "C:\Users\Mauro\Downloads\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" }),
    [string]$Filter = "",
    [int]$Jobs = $(if ($env:JOBS) { [int]$env:JOBS } else { [Math]::Min(8, [Environment]::ProcessorCount) })
)

$ErrorActionPreference = "Continue"
$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# Deterministic order: keep this list in sync when adding smoke tests.
$Tests = @(
    "PlayerFixtureGroupSmokeTest",
    "CameraSmokeTest",
    "RoomSceneGroupSmokeTest",
    "MainRoomWorldSmokeTest",
    "RoomGraphGroupSmokeTest",
    "FloorCoreGroupSmokeTest",
    "FloorWorldGroupSmokeTest",
    "CreationModeSmokeTest",
    "TileGroupSmokeTest",
    "BuildingCatalogSmokeTest",
    "BuildingUiSmokeTest",
    "FloorSimGroupSmokeTest",
    "FloorNetGroupSmokeTest",
    "PortalGroupSmokeTest",
    "TransitionOverlaySmokeTest",
    "AvatarPanelSmokeTest",
    "CombatCoreGroupSmokeTest",
    "CombatEncounterGroupSmokeTest",
    "DayNightCycleSmokeTest",
    "RoomLightingSmokeTest",
    "CombatVfxSmokeTest",
    "AdministrationSmokeTest",
    "EnemyRosterSmokeTest",
    "HostileSpawnSmokeTest",
    "InventorySmokeTest",
    "InventoryPersistenceSmokeTest",
    "InventoryPanelSmokeTest",
    "CurrencyPanelSmokeTest",
    "FloorGeometrySmokeTest",
    "LootRollerSmokeTest",
    "MipmapsSmokeTest"
)

# --- Engine-error gate --------------------------------------------------
# A test is only OK when (a) the process exits 0, (b) its SMOKE marker is
# OK, and (c) its output contains no engine/script error line outside the
# deliberate-failure allowlist below. Godot's exit code does NOT reflect
# runtime ERROR: logging, so a test can print OK while silently hitting a
# duplicate-signal connection, a freed-instance access, etc. This gate is
# what makes "ALL TESTS PASSED" actually mean clean.
$ErrorPattern = '^(?:SCRIPT ERROR|ERROR|Parse Error|USER ERROR):'
# Deliberate failure-path coverage: validation/refusal messages that tests
# provoke on purpose. Defect classes (duplicate signal connects, freed-
# instance access, type errors, parse errors) are intentionally ABSENT so
# they still fail the run. Add narrow patterns only.
$AllowedErrorPatterns = @(
    'outside room',
    'overlaps room',
    'references missing destination room',
    'needs at least one cell on each side',
    'links a room to itself',
    'already has connection',
    'missing or invalid',
    'missing block_placements array',
    'missing furniture_placements array',
    'is not valid JSON',
    'could not create save dir',
    'failed to save room',
    'failed to save floor',
    'has no floor_id',
    'already has floor',
    'cannot be used as a save directory',
    'delete_floor:',
    'load_floor:',
    'add_room:',
    'remove_spawn_point:',
    'place_portal:',
    'update_portal_destination:',
    'Could not create directory:',
    'Parse JSON failed',
    'on yourself is not allowed',
    'unknown peer ID',
    'non-positive max_hp',
    'duplicate or empty combatant id',
    'cannot add combatants after start',
    'already occupied',
    'is not standable',
    'has invalid HP',
    'has no team',
    'need at least 2',
    'Z index to an invalid value'
)

if ($Filter -ne "") {
    $Tests = @($Tests | Where-Object { $_ -like "*$Filter*" })
}

if ($Filter -ne "" -and $Tests.Count -eq 0) {
    Write-Error "No smoke tests match filter '$Filter'."
    exit 2
}

if (-not (Test-Path $Godot)) {
    Write-Error "Godot executable not found: $Godot`nPass -Godot <path> or set `$env:GODOT."
    exit 2
}

if ($Jobs -lt 1) { $Jobs = 1 }
if ($Jobs -gt 8) { $Jobs = 8 }

# Pre-compute which tests exist; missing scripts are reported in order later.
$pending = @{}
foreach ($test in $Tests) {
    $pending[$test] = Test-Path (Join-Path $ProjectRoot "Scripts\Test\$test.gd")
}

$resultsDir = Join-Path $env:TEMP ("miau_tests_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $resultsDir -Force | Out-Null
$procs = @{}   # test -> @{ Proc; Out; Err } (still running)
$reaped = @{}  # test -> same hashtable + Code, once finished
$queue = New-Object System.Collections.Queue
foreach ($test in $Tests) { $queue.Enqueue($test) }

try {
    while ($queue.Count -gt 0 -or $procs.Count -gt 0) {
        while ($queue.Count -gt 0 -and $procs.Count -lt $Jobs) {
            $test = $queue.Dequeue()
            if (-not $pending[$test]) { continue }
            $outFile = Join-Path $resultsDir "$test.out"
            $errFile = Join-Path $resultsDir "$test.err"
            $codeFile = Join-Path $resultsDir "$test.code"
            # A cmd wrapper records the real exit code — Process.ExitCode is
            # unreliable for Start-Process children on some PS 5.1 hosts.
            $cmdFile = Join-Path $resultsDir "$test.cmd"
            $cmdText = '@echo off' + "`r`n" +
                '"' + $Godot + '" --headless --path "' + $ProjectRoot + '" -s res://Scripts/Test/' + $test + '.gd > "' + $outFile + '" 2> "' + $errFile + '"' + "`r`n" +
                '> "' + $codeFile + '" echo %ERRORLEVEL%' + "`r`n"
            [System.IO.File]::WriteAllText($cmdFile, $cmdText)
            $proc = Start-Process -FilePath "cmd.exe" `
                -ArgumentList "/d","/s","/c","`"$cmdFile`"" `
                -NoNewWindow -PassThru
            $procs[$test] = @{ Proc = $proc; Out = $outFile; Err = $errFile; CodeFile = $codeFile }
        }
        $finished = $null
        foreach ($key in @($procs.Keys)) {
            try {
                if ($procs[$key].Proc.HasExited) { $finished = $key; break }
            } catch { }
        }
        if ($null -eq $finished) {
            Start-Sleep -Milliseconds 100
        } else {
            # The .cmd wrapper writes the exit code file just before cmd exits;
            # HasExited means cmd is gone, so the file is final.
            $running = $procs[$finished]
            $procs.Remove($finished)
            $running.Code = $null
            if (Test-Path $running.CodeFile) {
                $raw = (Get-Content $running.CodeFile -Raw -ErrorAction SilentlyContinue)
                $parsed = 0
                if ([int]::TryParse(($raw -replace "\s", ""), [ref]$parsed)) { $running.Code = $parsed }
            }
            $reaped[$finished] = $running
        }
    }
} finally {
    # Anything still running (shouldn't happen) gets killed.
    foreach ($key in @($procs.Keys)) {
        try { if (-not $procs[$key].Proc.HasExited) { $procs[$key].Proc.Kill() } } catch { }
    }
}

$failed = @()
$ran = 0
foreach ($test in $Tests) {
    if (-not $pending[$test]) {
        Write-Host ("{0,-32} SKIPPED (script missing)" -f $test)
        $failed += "$test (missing)"
        continue
    }
    $ran++
    if (-not $reaped.ContainsKey($test)) {
        Write-Host ("{0,-32} FAIL: runner error (no result)" -f $test)
        $failed += $test
        continue
    }
    $r = $reaped[$test]
    $output = ""
    if (Test-Path $r.Out) { $output += (Get-Content $r.Out -Raw -ErrorAction SilentlyContinue) }
    if (Test-Path $r.Err) { $output += "`n" + (Get-Content $r.Err -Raw -ErrorAction SilentlyContinue) }
    $exitCode = if ($null -eq $r.Code) { -1 } else { $r.Code }
    $marker = [regex]::Match($output, "[A-Z_]+_SMOKE: (OK|FAILED[^\r\n]*)")
    # Collect engine/script errors that aren't part of a deliberate
    # failure-path test.
    $errorLines = @()
    foreach ($line in ($output -split "`n")) {
        $trim = $line.TrimEnd()
        if ($trim -match $ErrorPattern) {
            $allowed = $false
            foreach ($pat in $AllowedErrorPatterns) {
                if ($trim -match $pat) { $allowed = $true; break }
            }
            if (-not $allowed) { $errorLines += $trim }
        }
    }
    $markerOk = $marker.Success -and $marker.Groups[1].Value -eq "OK"
    if ($exitCode -eq 0 -and $markerOk -and $errorLines.Count -eq 0) {
        Write-Host ("{0,-32} OK" -f $test)
    } else {
        $reason = if ($marker.Success) { $marker.Groups[1].Value } else { "no SMOKE marker (exit $exitCode)" }
        if ($errorLines.Count -gt 0) {
            if ($markerOk) {
                $reason = "$($errorLines.Count) unexpected engine error(s) despite OK marker"
            } else {
                $reason = "$reason; $($errorLines.Count) engine error(s)"
            }
        }
        Write-Host ("{0,-32} FAIL: {1}" -f $test, $reason)
        $failed += $test
        # Surface unexpected errors first, then assertion/script errors.
        $shown = @()
        $shown += ($errorLines | Select-Object -First 4)
        $shown += ($output -split "`n" | Where-Object { $_ -match "SCRIPT ERROR|Parse Error|FAIL:" } | Select-Object -First 4)
        foreach ($line in $shown) { Write-Host "    $($line.Trim())" }
    }
}

Remove-Item -Recurse -Force $resultsDir -ErrorAction SilentlyContinue

Write-Host ""
if ($failed.Count -eq 0 -and $ran -eq $Tests.Count) {
    Write-Host "ALL TESTS PASSED ($ran/$($Tests.Count))"
    exit 0
} else {
    Write-Host "TESTS FAILED: $($failed -join ', ')"
    exit 1
}
