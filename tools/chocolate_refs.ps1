# Take Chocolate DOOM-3-BFG reference screenshots of castle-doom3 screenshot
# views on Doom 3 BFG data (like tools/dhewm3_refs.ps1 for dhewm3):
# for each map, tools/dhewm3_compare.py writes <SavePath>\base\ref_<map>.cfg
# from our log, Chocolate DOOM-3-BFG runs it, its screenshots (24-bit TGA,
# <SavePath>\base\screenshots\shotNNNNN.tga) go to <OutDir>\<map>, then
# dhewm3_compare.py makes <OutDir>\<map>_compare.jpg (ours left).
#   .\tools\chocolate_refs.ps1 -Maps alphalabs1,le_enpro1 -Logs playthrough_bfg
# Without -Maps: every map with a log in -Logs (game_<map>.log). At the end
# <OutDir>\summary.md is the table of all maps compared so far.
# Chocolate DOOM-3-BFG (github.com/klaussilveira/chocolate-doom3-bfg) is
# built with MinGW-w64 (its BUILD_NOTES.md); its save path must be the
# exe's folder (base\renderprogs, the cfg). -Exe (default: CHOCOLATE_EXE)
# and -BasePath (BFG_BASE) come from tools\local_paths.txt when not given
# (see tools\local_paths.ps1).
# -Fresh: this port also loads each map and takes the same views at once
# (dhewm3_compare.py ours), and those are compared instead of the route's
# mid-game screenshots: both engines' views of a fresh load. The look: by
# default Doom 3 BFG's in both (g_fov 80 across 16:9, r_lightScale 3);
# -Classic the 2004 game's (this port's --classic; Chocolate DOOM-3-BFG with
# r_lightScale 2 and g_fov 106.26, which across 16:9 is the 2004 game's 90
# across 4:3). The route playthroughs before 2026-11-20 were taken with the
# 2004 field of view: compare them with -Classic, or use -Fresh.
# With -Fresh this port's run plays while Chocolate DOOM-3-BFG's does (the
# views are known before either starts; ours is minimized, its waits are
# seconds of game time): a map takes about a third less. -Serial runs them
# one after the other.
param(
  [string[]] $Maps = @(),
  [string] $Logs = "playthrough_bfg",
  [string] $OutDir = "chocolate_ref",
  [string] $Exe = "",
  [string] $BasePath = "",
  [int] $Every = 3,
  # frames before the first view; maps that start with a cinematic
  # (Chocolate DOOM-3-BFG has no console skip) get $CinematicWait
  [int] $Wait = 900,
  [int] $CinematicWait = 3000,
  [string[]] $CinematicMaps = @("monorail", "recycling1"),
  [switch] $Fresh,
  [switch] $Classic,
  [switch] $Serial,
  # frames Chocolate DOOM-3-BFG waits at each view before its screenshot
  [int] $ViewWait = 60,
  # where Chocolate DOOM-3-BFG's window goes: -1 is past the screen's right
  # edge, out of the way (minimized it draws nothing, every screenshot is
  # the same picture); 40 shows it
  [int] $WindowX = -1,
  [string] $OursExe = "castle-doom3.exe"
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "local_paths.ps1")
$Exe = Resolve-LocalPath "CHOCOLATE_EXE" $Exe "Exe"
if ($BasePath) { $BasePath = Resolve-BasePath $BasePath } else { $BasePath = Resolve-LocalPath "BFG_BASE" "" "BasePath" }
New-Item -ItemType Directory -Force $OutDir | Out-Null
$SavePath = Split-Path $Exe
$Shots = Join-Path $SavePath "base\screenshots"
$Look = if ($Classic) { "+set g_fov 106.26 +set r_lightScale 2" } else { "+set g_fov 80 +set r_lightScale 3" }
# Doom 3 BFG keeps console switches in D3BFGConfig.cfg: a probe's r_skipShadows 1
# shot a whole reference run without shadows. Set them for every run.
$Look += " +set r_skipShadows 0 +set r_skipSpecular 0 +set r_skipBump 0 +set r_skipDiffuse 0 +set r_brightness 1 +set r_gamma 1"
$OursLog = Join-Path $env:LOCALAPPDATA "castle-doom3\castle-doom3.log"
# the window (1600 x 900 at 40, 40) must fit on the screen: a smaller
# desktop (1024 x 768 when the monitor is off) crops Chocolate DOOM-3-BFG's
# frames, and its screenshots get black bars
Add-Type -AssemblyName System.Windows.Forms
$Screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
if ($Screen.Width -lt 1640 -or $Screen.Height -lt 940) {
  throw "The screen is $($Screen.Width) x $($Screen.Height): Chocolate DOOM-3-BFG's 1600 x 900 window doesn't fit (is the monitor on?)"
}
if ($WindowX -lt 0) { $WindowX = [System.Windows.Forms.SystemInformation]::VirtualScreen.Right + 20 }
if ($Maps.Count -eq 0) {
  $Maps = Get-ChildItem $Logs -Filter "game_*.log" | ForEach-Object { $_.BaseName.Substring(5) }
}
foreach ($Map in $Maps) {
  $Log = Join-Path $Logs "game_$Map.log"
  python tools/dhewm3_compare.py cfg $Log (Join-Path $SavePath "base\ref_$Map.cfg") --every $Every --wait $(if ($CinematicMaps -contains $Map) { $CinematicWait } else { $Wait }) --unpause --view-wait $ViewWait
  $Dest = Join-Path $OutDir $Map
  New-Item -ItemType Directory -Force $Dest | Out-Null
  # Doom 3 BFG pauses the game while its window isn't the active one
  # (com_pause 1), and every later view is the same picture: the cfg sets
  # com_pause 0 at every view, and a map whose views froze all the same is
  # shot once more (compare then leaves it out of the table)
  $OursProcess = $null
  if ($Fresh) {
    # this port at the same views on a fresh load
    $Demo = python tools/dhewm3_compare.py ours (Join-Path $SavePath "base\ref_$Map.cfg")
    $OursDir = Join-Path $OutDir "${Map}_ours"
    New-Item -ItemType Directory -Force $OursDir | Out-Null
    Remove-Item (Join-Path $OursDir "*") -Force -ErrorAction SilentlyContinue
    $OursArgs = @("-basepath", "`"$BasePath`"", "--mute", "--minimized")
    if ($Classic) { $OursArgs += "--classic" }
    $OursArgs += @("--autotest", "game/$Map", (Join-Path (Resolve-Path $OursDir) "s"), "--demo", "`"$Demo`"")
    $OursProcess = Start-Process (Resolve-Path $OursExe) -ArgumentList $OursArgs -WorkingDirectory (Get-Location) -PassThru
    if ($Serial) { $OursProcess.WaitForExit() }
  }
  for ($Try = 1; $Try -le 2; $Try++) {
    if (Test-Path $Shots) { Remove-Item (Join-Path $Shots "*") -Force }
    $Arguments = "+set fs_basepath `"$BasePath`" +set fs_savepath `"$SavePath`" $Look +set r_fullscreen 0 +set in_mouse 0 +set r_windowWidth 1600 +set r_windowHeight 900 +set r_windowX $WindowX +set r_windowY 40 +set s_volume_dB -100 +map game/$Map +exec ref_$Map.cfg"
    $P = Start-Process $Exe -ArgumentList $Arguments -WorkingDirectory $SavePath -PassThru
    if (-not $P.WaitForExit(600 * 1000)) { Stop-Process $P -Force; Write-Host "$Map : Chocolate DOOM-3-BFG timeout" }
    Remove-Item (Join-Path $Dest "*") -Force -ErrorAction SilentlyContinue
    if (Test-Path $Shots) { Get-ChildItem $Shots -Filter "shot*" | Move-Item -Destination $Dest }
    $Same = [int](python tools/dhewm3_compare.py same $Dest)
    $Count = (Get-ChildItem $Dest).Count
    if ($Same * 2 -le $Count) { break }
    Write-Host "$Map : $Same of $Count views the same as the one before (frozen), try $Try"
    if ($Try -eq 2) { Write-Host "$Map : left out of the table" }
  }
  if ($Fresh) {
    if (-not $OursProcess.WaitForExit(600 * 1000)) { Stop-Process $OursProcess -Force; Write-Host "$Map : castle-doom3 timeout" }
    $Log = Join-Path $OutDir "${Map}_ours.log"
    Copy-Item $OursLog $Log -Force
  }
  python tools/dhewm3_compare.py compare $Log $Dest (Join-Path $OutDir "${Map}_compare.jpg") --every $(if ($Fresh) { 1 } else { $Every }) --ref chocolate | Set-Content -Encoding utf8 (Join-Path $OutDir "${Map}_compare.txt")
  Write-Host "$Map : $((Get-ChildItem $Dest).Count) shots"
}
python tools/dhewm3_compare.py table $OutDir (Join-Path $OutDir "summary.md")
