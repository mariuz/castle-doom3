# Tour Doom 3 maps: load each one, skip its intro, and visit spots spread
# over the level (console "tour i n": the player start, then the items),
# with two screenshots at each (along the spot's angle, then turned around).
# The player is in god mode, noclip and notarget. Then each map's log is
# summed up: load time, frame rates of the screenshots, long frames, and the
# warnings, exceptions, missing sounds / images / materials and unsupported
# features, as text, plus a contact sheet of the screenshots (needs Python
# with PIL: python tools/tour_sheet.py <OutDir>).
# For people who have Doom 3 data: it can't be bundled, so this can't run in CI.
#
# Usage (from the repository root, after "castle-engine compile"):
#   .\tools\tour_maps.ps1 -BasePath doom3
#   .\tools\tour_maps.ps1 -BasePath doom3 -Maps game/hell1 -Spots 20
#   .\tools\tour_maps.ps1 -BasePath demo
#   .\tools\tour_maps.ps1 -BasePath doom3 -Route -OutDir playthrough
# -BasePath doom3, bfg or demo: the install in tools\local_paths.txt (see
# tools\local_paths.ps1), or a folder.
# -Route plays each map through instead (console "route all"): from the
# start through every touch trigger and item, the nearest next, to the
# trigger of its target_endlevel, in noclip and god mode (monsters see the
# player), at -Speed units a second with a screenshot every -ShotEvery units.
# Without -Maps: the demo's 3 maps when <BasePath>\demo\demo00.pk4 exists,
# otherwise the full game's 27 single player maps (about 1 minute each).

param(
  [Parameter(Mandatory = $true)] [string] $BasePath,
  [string[]] $Maps = @(),
  # a mod directory over base, e.g. d3xp (Resurrection of Evil: its 12 maps)
  [string] $Game = "",
  [int] $Spots = 10,
  [string] $OutDir = "tour_output",
  [int] $TimeoutSeconds = 400,
  # more demo script steps after the setup, e.g. "O:r_shadows 0"
  [string[]] $Setup = @(),
  [switch] $Route,
  # with -Route: fight instead of walking in god mode (console "fight 1":
  # the walk stops to shoot what comes for the player, saves every 20 s of
  # quiet and loads the save when the player dies)
  [switch] $Fight,
  # with -Fight: after the route, hunt every monster still alive and shown
  # (console "fight 2"); the log then reviews each monster (moved, feet on
  # the floor)
  [switch] $Hunt,
  # with -Route: walk on foot (console "route_walk 1": collisions, gravity,
  # doors and elevators used, stuck spots logged) instead of noclip, at
  # Doom 3's run speed unless -Speed is given
  [switch] $Walk,
  # instead of the spots: a screenshot in front of each of the first
  # -Monsters monsters shown at the start (demo N:i; hidden ones are left
  # out), in god mode, noclip and notarget, to compare their places with
  # dhewm3 (tools/dhewm3_refs.ps1 -Every 1)
  [int] $Monsters = 0,
  [int] $Speed = 500,
  [int] $ShotEvery = 1500,
  # -Visible: a normal window with sound; by default the game runs minimized
  # (screenshots render offscreen) and muted (--mute)
  [switch] $Visible,
  # with -Fight each map starts with the weapons, ammo and armor the last one
  # ended with (Doom 3 carries them; env CD3_CARRY_INVENTORY): -NoCarry starts
  # every map with the player def's own; each map's end is kept in
  # <OutDir>\carry_<map>.txt, and -CarryFrom <file> starts the first map with
  # one (a run again from a map partway through a chain)
  [switch] $NoCarry,
  [string] $CarryFrom = ""
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "local_paths.ps1")
$BasePath = Resolve-BasePath $BasePath
$Exe = Join-Path (Get-Location) "castle-doom3.exe"
if (-not (Test-Path $Exe)) { throw "Run from the repository root after compiling (castle-doom3.exe not found)" }
$Log = Join-Path $env:LOCALAPPDATA "castle-doom3\castle-doom3.log"

if ($Maps.Count -eq 0) {
  if ($Game -eq "d3xp") {
    $Maps = "game/erebus1", "game/erebus2", "game/erebus3", "game/erebus4", "game/erebus5",
      "game/erebus6", "game/phobos1", "game/phobos2", "game/phobos3", "game/phobos4",
      "game/deltax", "game/hell"
  } elseif (Test-Path (Join-Path $BasePath "demo\demo00.pk4")) {
    $Maps = "game/demo_mars_city1", "game/demo_mc_underground", "game/demo_mars_city2"
  } else {
    $Maps = "game/mars_city1", "game/mc_underground", "game/mars_city2", "game/admin",
      "game/alphalabs1", "game/alphalabs2", "game/alphalabs3", "game/alphalabs4",
      "game/enpro", "game/commoutside", "game/comm1", "game/recycling1", "game/recycling2",
      "game/monorail", "game/delta1", "game/delta2a", "game/delta2b", "game/delta3",
      "game/delta4", "game/hell1", "game/delta5", "game/cpu", "game/cpuboss",
      "game/site3", "game/caverns1", "game/caverns2", "game/hellhole"
  }
}

$Steps = @("W:3", "O:skipcinematic", "W:2", "O:god", "O:noclip", "O:notarget") + $Setup
for ($I = 0; $I -lt $Spots; $I++) {
  $Steps += "O:tour $I $Spots"; $Steps += "W:2"; $Steps += "S"
  $Steps += "T:180"; $Steps += "W:0.7"; $Steps += "S"
}
$Steps += "Q"
if ($Monsters -gt 0) {
  $Steps = @("W:3", "O:skipcinematic", "W:2", "O:god", "O:noclip", "O:notarget") + $Setup
  for ($I = 0; $I -lt $Monsters; $I++) { $Steps += "N:$I"; $Steps += "W:0.3"; $Steps += "S" }
  $Steps += "O:monsters"; $Steps += "Q"
}
if ($Route) {
  $Move = @("O:noclip")
  if ($Walk) {
    $Move = @("O:route_walk 1")
    if (-not $PSBoundParameters.ContainsKey('Speed')) { $Speed = 220 }
  }
  # the flight crosses walls, where the game draws every area like Doom 3: slow, not what is measured
  $Steps = @("W:3", "O:skipcinematic", "W:2", "O:god") + $Move + $Setup + @("O:r_outsideAllAreas 0") + @("O:route all", "R:$Speed $ShotEvery", "W:3", "O:endlevel", "W:25", "S", "Q")
  if ($Fight) {
    $FightMode = if ($Hunt) { 2 } else { 1 }
    $Steps = @("W:3", "O:skipcinematic", "W:2") + $Move + $Setup + @("O:fight $FightMode", "O:route all", "R:$Speed $ShotEvery", "W:3", "O:endlevel", "W:25", "S", "Q")
    if ($TimeoutSeconds -eq 400) { $TimeoutSeconds = if ($Hunt) { 3600 } else { 2400 } }
    if ($Walk -and -not $PSBoundParameters.ContainsKey('TimeoutSeconds')) { $TimeoutSeconds = if ($Hunt) { 5400 } else { 3600 } }
  }
  if ($TimeoutSeconds -eq 400) { $TimeoutSeconds = 1200 }
}
$Demo = $Steps -join ","

New-Item -ItemType Directory -Force $OutDir | Out-Null
$Summary = @()
$CarryBefore = $env:CD3_CARRY_INVENTORY
if ($Fight -and -not $NoCarry) {
  $env:CD3_CARRY_INVENTORY = Join-Path (Resolve-Path $OutDir) "carry_inventory.txt"
  Remove-Item $env:CD3_CARRY_INVENTORY -ErrorAction SilentlyContinue
  if ($CarryFrom -ne "") { Copy-Item $CarryFrom $env:CD3_CARRY_INVENTORY }
}
foreach ($Map in $Maps) {
  $Name = $Map -replace '[/\\]', '_'
  $Arguments = "--autotest $Map `"$OutDir\$Name`" --demo `"$Demo`" -basepath `"$BasePath`""
  if ($Game -ne "") { $Arguments += " -game $Game" }
  if ($Visible) {
    $Process = Start-Process $Exe -ArgumentList $Arguments -PassThru
  } else {
    $Process = Start-Process $Exe -ArgumentList "--mute $Arguments" -WindowStyle Minimized -PassThru
  }
  if (-not $Process.WaitForExit($TimeoutSeconds * 1000)) {
    Stop-Process $Process -Force
    $Status = "timeout"
  } else {
    $Status = "exit $($Process.ExitCode)"
  }
  Copy-Item $Log (Join-Path $OutDir "$Name.log")
  if ($Fight -and -not $NoCarry -and (Test-Path $env:CD3_CARRY_INVENTORY)) {
    Copy-Item $env:CD3_CARRY_INVENTORY (Join-Path $OutDir "carry_$Name.txt")
  }
  $Lines = Get-Content $Log
  $Load = ($Lines | Select-String 'Profile: Map "' | Select-Object -First 1)
  $Fps = @($Lines | Select-String 'Screenshot .*\((\d+\.\d) FPS' | ForEach-Object { [double]$_.Matches[0].Groups[1].Value })
  $Long = @($Lines | Select-String 'Profile: Long frame: (\d+\.\d+)' | ForEach-Object { [double]$_.Matches[0].Groups[1].Value })
  $Text = @()
  $Text += "== $Map ($Status)"
  if ($Load) { $Text += ($Load.Line -replace '^Profile: ', '') }
  if ($Fps.Count -gt 0) {
    $Sorted = $Fps | Sort-Object
    $Text += "FPS: min $($Sorted[0]), median $($Sorted[[int]($Sorted.Count / 2)]), max $($Sorted[-1]) over $($Fps.Count) shots: $($Fps -join ' ')"
  }
  $Text += "Long frames: $($Long.Count), $(($Long | Measure-Object -Sum).Sum) s in all, the longest $(($Long | Measure-Object -Maximum).Maximum) s"
  # GLSL programs linked (screenshot lines): by the first screenshot and during the tour
  # only the screenshots of this map: a route's last ones can be in the next map,
  # after its load (whose prepare step links that map's programs)
  $Loads = @($Lines | Select-String 'GameViewPlay: Loading map "')
  $MapLines = if ($Loads.Count -gt 1) { $Lines[0..($Loads[1].LineNumber - 2)] } else { $Lines }
  $Programs = @($MapLines | Select-String 'Screenshot .*programs (\d+)' | ForEach-Object { [int]$_.Matches[0].Groups[1].Value })
  if ($Programs.Count -gt 0) { $Text += "Shader programs: $($Programs[0]) at the first screenshot, $($Programs[-1] - $Programs[0]) more during the tour" }
  # a stall is a long frame without its demo part (a screenshot's capture renders the frame again)
  $NoDemo = @($Lines | Select-String 'Profile: Long frame: (\d+\.\d+) .*demo (\d+\.\d+)' | ForEach-Object { [double]$_.Matches[0].Groups[1].Value - [double]$_.Matches[0].Groups[2].Value })
  $Stalls = @($NoDemo | Where-Object { $_ -gt 0.3 })
  $Shots = @($Long | Where-Object { $_ -gt 0.3 }).Count - $Stalls.Count
  $Text += "Stalls over 0.3 s: $($Stalls.Count), $([Math]::Round(($Stalls | Measure-Object -Sum).Sum, 1)) s (not counting screenshots' capture: $Shots more with it)"
  $Tours = $Lines | Select-String 'Tour \d+/|Route to|Route: done|Route: the map|Route: skipping|Walk: (summary|stuck|door|calling|fell)|Loading map|Fight: (summary|died|gave up|no save|hunt done|hunt: )|doesn''t die|Monsters: \d|Monster suspects|Monsters never shown|FLOATING|SUNK|NEVER MOVED' | ForEach-Object { $_.Line -replace '^GameViewPlay: ', '' }
  $Text += $Tours
  foreach ($Kind in @(
      @('Exceptions', 'Exception'),
      @('Shader errors', 'shader not compiled|not linked|GLSL.*error'),
      @('Warnings', 'Warning'),
      @('Sounds not found', 'Sound shader .* not found|Sound file .* not found'),
      @('Images not found', 'Image not found|Cannot load'),
      @('Normal maps only as DDS', 'normal map only as DDS'),
      @('Not supported', 'Not supported yet'))) {
    $Found = @($Lines | Select-String $Kind[1] | ForEach-Object { ($_.Line -replace '\d+(\.\d+)?', '#') } | Group-Object | Sort-Object Count -Descending)
    $Total = ($Found | Measure-Object -Property Count -Sum).Sum
    $Text += "$($Kind[0]): $([int]$Total) ($($Found.Count) kinds)"
    foreach ($F in ($Found | Select-Object -First 12)) { $Text += "  $($F.Count) x $($F.Name)" }
  }
  $Text | Set-Content -Encoding utf8 (Join-Path $OutDir "$Name.txt")
  $Summary += $Text
  $Summary += ""
  Write-Host "$Map : $Status, $($Fps.Count) shots"
}
# a route run: its scripted events (cinematics, objectives, elevators, the
# level's end, triggers, GUIs, script prints) against the baseline of its
# data set (tools/map_events.py, docs/baselines/): <OutDir>\events.md
if ($Route) {
  if ($BasePath -match 'BFG') { $Baseline = 'events_bfg.json' }
  elseif ($Game -eq 'd3xp') { $Baseline = 'events_d3xp.json' }
  else { $Baseline = 'events_doom3.json' }
  $BaselinePath = Join-Path $PSScriptRoot "../docs/baselines/$Baseline"
  if (Test-Path $BaselinePath) {
    $Check = & python (Join-Path $PSScriptRoot 'map_events.py') check $OutDir $BaselinePath (Join-Path $OutDir 'events.md')
    $Summary += "Scripted events against docs/baselines/$($Baseline): $($Check | Select-Object -Last 1)"
    Write-Host "Scripted events: $($Check | Select-Object -Last 1) ($OutDir\events.md)"
  }
}
$env:CD3_CARRY_INVENTORY = $CarryBefore
$Summary | Set-Content -Encoding utf8 (Join-Path $OutDir "summary.txt")
# per-map performance against the baseline of its data set and kind
# (tools/map_perf.py, docs/baselines/perf_<set>_<route|tour>.json): <OutDir>\perf.md
if ($BasePath -match 'BFG') { $PerfSet = 'bfg' } elseif ($Game -eq 'd3xp') { $PerfSet = 'd3xp' } else { $PerfSet = 'doom3' }
if ($Route) { $PerfKind = 'route' } else { $PerfKind = 'tour' }
$PerfBaseline = Join-Path $PSScriptRoot "../docs/baselines/perf_$($PerfSet)_$($PerfKind).json"
if (Test-Path $PerfBaseline) {
  $Perf = & python (Join-Path $PSScriptRoot 'map_perf.py') check $OutDir $PerfBaseline (Join-Path $OutDir 'perf.md')
  $Line = "Performance against docs/baselines/perf_$($PerfSet)_$($PerfKind).json: $($Perf | Select-Object -Last 1)"
  Add-Content -Encoding utf8 (Join-Path $OutDir "summary.txt") $Line
  Write-Host $Line
}
Write-Host "Summary: $OutDir\summary.txt"
