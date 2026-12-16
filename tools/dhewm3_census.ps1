# The entities alive in maps, this port against dhewm3 at the same game time
# (roadmap 12, "behavior, not only pixels"). For each map both games load it
# and stand still at the player start in god mode with notarget:
#  - dhewm3 lists its entities and monsters (listEntities, listMonsters) at
#    several points, each with its game time (dhewm3's "wait" counts rendered
#    frames, several a game tic, so the time comes from sys.getTime() through
#    the console's script command); the listing nearest -Seconds is kept
#    (<OutDir>\<map>_dhewm3.txt, the whole log <map>_dhewm3_log.txt);
#  - the port waits until its own clock reaches that listing's time (demo
#    step WT:) and writes its console "census" to <OutDir>\<map>_port.txt.
# tools/map_census.py compares them (<OutDir>\<map>_census.txt) and writes
# <OutDir>\summary.md.
#
# Usage (from the repository root, after "castle-engine compile"):
#   powershell -ExecutionPolicy Bypass -Command "& .\tools\dhewm3_census.ps1 -Maps game/mc_underground,game/mars_city2"
#   .\tools\dhewm3_census.ps1 -Seconds 60 -OutDir census60
# Without -Maps: the 2004 game's 27 maps. -Dhewm3, -BasePath (DOOM3_BASE) and
# -SavePath (DHEWM3_SHOTS) come from tools\local_paths.txt when not given.
# -Extra adds the port's demo commands before the wait (e.g. "O:skipcinematic"),
# -Game d3xp: Resurrection of Evil (its 12 maps without -Maps; dhewm3 with
# fs_game d3xp, the port with -game d3xp).
# -Dhewm3Extra dhewm3 console lines (separated by ;) before the listings.
# -FramesPerSecond: dhewm3's rendered frames a second of game time, to space
# the listings (about 380 on this machine's 144 Hz display).

param(
  [string[]] $Maps = @(),
  [double] $Seconds = 10,
  [string] $Dhewm3 = "",
  [string] $BasePath = "",
  [string] $SavePath = "",
  [string] $OutDir = "census_output",
  [string] $Extra = "",
  [string] $Dhewm3Extra = "",
  [string] $Game = "",
  [double] $FramesPerSecond = 400,
  [int] $TimeoutSeconds = 900
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "local_paths.ps1")
$Dhewm3 = Resolve-LocalPath "DHEWM3_EXE" $Dhewm3 "Dhewm3"
if ($BasePath) { $BasePath = Resolve-BasePath $BasePath } else { $BasePath = Resolve-LocalPath "DOOM3_BASE" "" "BasePath" }
$SavePath = Resolve-LocalPath "DHEWM3_SHOTS" $SavePath "SavePath"
$Exe = Join-Path (Get-Location) "castle-doom3.exe"
if (-not (Test-Path $Exe)) { throw "Run from the repository root after compiling (castle-doom3.exe not found)" }
$DhewmLog = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "My Games\dhewm3\dhewm3log.txt"

if ($Maps.Count -eq 0 -and $Game -eq "d3xp") {
  $Maps = "game/erebus1", "game/erebus2", "game/erebus3", "game/erebus4", "game/erebus5",
    "game/erebus6", "game/phobos1", "game/phobos2", "game/phobos3", "game/phobos4",
    "game/deltax", "game/hell"
} elseif ($Maps.Count -eq 0) {
  $Maps = "game/mars_city1", "game/mc_underground", "game/mars_city2", "game/admin",
    "game/alphalabs1", "game/alphalabs2", "game/alphalabs3", "game/alphalabs4",
    "game/enpro", "game/commoutside", "game/comm1", "game/recycling1", "game/recycling2",
    "game/monorail", "game/delta1", "game/delta2a", "game/delta2b", "game/delta3",
    "game/delta4", "game/hell1", "game/delta5", "game/cpu", "game/cpuboss",
    "game/site3", "game/caverns1", "game/caverns2", "game/hellhole"
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutFull = (Resolve-Path $OutDir).Path
foreach ($Map in $Maps) {
  $Name = ($Map -replace '^game[/\\]', '') -replace '[/\\]', '_'
  $PortFile = Join-Path $OutFull "${Name}_port.txt"
  $DhewmFile = Join-Path $OutFull "${Name}_dhewm3.txt"
  $DhewmFull = Join-Path $OutFull "${Name}_dhewm3_log.txt"
  Remove-Item $PortFile, $DhewmFile, $DhewmFull -ErrorAction SilentlyContinue

  # dhewm3: listings with their game times
  $CfgArgs = @("tools/map_census.py", "cfg", (Join-Path $SavePath "base\census_$Name.cfg"),
    "--seconds", "$Seconds", "--frames-per-second", "$FramesPerSecond")
  if ($Dhewm3Extra) { foreach ($L in ($Dhewm3Extra -split ';')) { $CfgArgs += "--pre"; $CfgArgs += $L.Trim() } }
  & python @CfgArgs
  $Arguments = "+set fs_basepath `"$BasePath`" +set fs_savepath $SavePath +set r_fullscreen 0 +set in_nograb 1 +set r_mode 3 +set s_volume 0 +set g_skill 1$(if ($Game) { " +set fs_game $Game" }) +map $Map +exec census_$Name.cfg"
  $P = Start-Process $Dhewm3 -ArgumentList $Arguments -WorkingDirectory (Split-Path $Dhewm3) -PassThru
  if (-not $P.WaitForExit($TimeoutSeconds * 1000)) { Stop-Process $P -Force; Write-Host "$Map : dhewm3 timeout" }
  if (-not (Test-Path $DhewmLog)) { Write-Host "$Map : no dhewm3 log"; continue }
  Copy-Item $DhewmLog $DhewmFull
  $Time = python tools/map_census.py pick $DhewmFull $Seconds $DhewmFile
  if (-not $Time) { Write-Host "$Map : no dhewm3 listing"; continue }
  $Time = $Time.Trim()

  # the port, at that game time
  $Demo = "O:god,O:notarget,"
  if ($Extra) { $Demo += "$Extra," }
  $Demo += "WT:$Time,O:census $PortFile,W:0.5,Q"
  $Arguments = "--minimized --mute --autotest $Map `"$OutFull\$Name`" --demo `"$Demo`" -basepath `"$BasePath`""
  if ($Game) { $Arguments += " -game $Game" }
  $P = Start-Process $Exe -ArgumentList $Arguments -PassThru
  if (-not $P.WaitForExit($TimeoutSeconds * 1000)) { Stop-Process $P -Force; Write-Host "$Map : port timeout" }
  Copy-Item (Join-Path $env:LOCALAPPDATA "castle-doom3\castle-doom3.log") (Join-Path $OutFull "${Name}_port.log")

  if (Test-Path $PortFile) {
    Write-Host "$Map at $Time s of game time:"
    python tools/map_census.py compare $PortFile $DhewmFile --out (Join-Path $OutFull "${Name}_census.txt")
  } else {
    Write-Host "$Map : no port census"
  }
}
python tools/map_census.py table $OutFull (Join-Path $OutFull "summary.md")
