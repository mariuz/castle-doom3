# Take dhewm3 reference screenshots of castle-doom3 screenshot views:
# for each map, tools/dhewm3_compare.py writes <SavePath>\base\ref_<map>.cfg
# from our log, dhewm3 runs it, its screenshots go to <OutDir>\<map>, then
# dhewm3_compare.py makes <OutDir>\<map>_compare.jpg (ours left).
#   .\tools\dhewm3_refs.ps1 -Maps mars_city2,hell1 -Logs playthrough
# Without -Maps: every map with a log in -Logs (game_<map>.log). At the end
# <OutDir>\summary.md is the table of all maps compared so far.
# -Dhewm3, -BasePath (default: DOOM3_BASE) and -SavePath (DHEWM3_SHOTS)
# come from tools\local_paths.txt when not given (see tools\local_paths.ps1).
param(
  [string[]] $Maps = @(),
  [string] $Logs = "playthrough",
  [string] $OutDir = "dhewm3_ref",
  [string] $Dhewm3 = "",
  [string] $BasePath = "",
  [string] $SavePath = "",
  [int] $Every = 3
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "local_paths.ps1")
$Dhewm3 = Resolve-LocalPath "DHEWM3_EXE" $Dhewm3 "Dhewm3"
if ($BasePath) { $BasePath = Resolve-BasePath $BasePath } else { $BasePath = Resolve-LocalPath "DOOM3_BASE" "" "BasePath" }
$SavePath = Resolve-LocalPath "DHEWM3_SHOTS" $SavePath "SavePath"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$Shots = Join-Path $SavePath "base\screenshots"
if ($Maps.Count -eq 0) {
  $Maps = Get-ChildItem $Logs -Filter "game_*.log" | ForEach-Object { $_.BaseName.Substring(5) }
}
foreach ($Map in $Maps) {
  $Log = Join-Path $Logs "game_$Map.log"
  python tools/dhewm3_compare.py cfg $Log (Join-Path $SavePath "base\ref_$Map.cfg") --every $Every --wait 900
  if (Test-Path $Shots) { Remove-Item (Join-Path $Shots "*") -Force }
  $Arguments = "+set fs_basepath `"$BasePath`" +set fs_savepath $SavePath +set r_fullscreen 0 +set in_nograb 1 +set r_mode -1 +set r_customWidth 1600 +set r_customHeight 900 +set r_screenshotFormat 2 +map game/$Map +exec ref_$Map.cfg"
  $P = Start-Process $Dhewm3 -ArgumentList $Arguments -WorkingDirectory (Split-Path $Dhewm3) -PassThru
  if (-not $P.WaitForExit(600 * 1000)) { Stop-Process $P -Force; Write-Host "$Map : dhewm3 timeout" }
  $Dest = Join-Path $OutDir $Map
  New-Item -ItemType Directory -Force $Dest | Out-Null
  Remove-Item (Join-Path $Dest "*") -Force -ErrorAction SilentlyContinue
  Get-ChildItem $Shots -Filter "shot*" | Move-Item -Destination $Dest
  python tools/dhewm3_compare.py compare $Log $Dest (Join-Path $OutDir "${Map}_compare.jpg") --every $Every | Set-Content -Encoding utf8 (Join-Path $OutDir "${Map}_compare.txt")
  Write-Host "$Map : $((Get-ChildItem $Dest).Count) shots"
}
python tools/dhewm3_compare.py table $OutDir (Join-Path $OutDir "summary.md")
