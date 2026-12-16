# Shoot Chocolate DOOM-3-BFG again at the views of its reference configs
# (<SavePath>\base\ref_<map>.cfg, written by tools/chocolate_refs.ps1), and
# keep the game time of each screenshot: the cfg's copy (ref_<map>_timed.cfg)
# logs "cd3time <seconds>" (sys.getTime) before each screenshot into its
# console log. Writes <OutDir>\<map>\shotNNNNN.tga and <OutDir>\<map>\times.txt;
# tools/chocolate_ours.ps1 -RefDir <OutDir> then takes this port's views at
# the same game times (dhewm3_compare.py ours --times), so lamps that flicker,
# strobe or sweep by the time are compared at the same moment.
#   .\tools\chocolate_timed.ps1 -Maps cpu,delta3 -OutDir chocolate_timed
# -Exe (default: CHOCOLATE_EXE) and -BasePath (BFG_BASE) come from
# tools\local_paths.txt when not given (see tools\local_paths.ps1).
param(
  [string[]] $Maps = @(),
  [string] $OutDir = "chocolate_timed",
  [string] $Exe = "",
  [string] $BasePath = "",
  # where Chocolate DOOM-3-BFG's window goes: -1 is past the screen's right
  # edge (minimized it draws nothing)
  [int] $WindowX = -1
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "local_paths.ps1")
$Exe = Resolve-LocalPath "CHOCOLATE_EXE" $Exe "Exe"
if ($BasePath) { $BasePath = Resolve-BasePath $BasePath } else { $BasePath = Resolve-LocalPath "BFG_BASE" "" "BasePath" }
New-Item -ItemType Directory -Force $OutDir | Out-Null
$SavePath = Split-Path $Exe
$Base = Join-Path $SavePath "base"
$Shots = Join-Path $Base "screenshots"
$ConsoleLog = Join-Path $Base "cd3timed.log"
$Look = "+set g_fov 80 +set r_lightScale 3"
# Doom 3 BFG keeps console switches in D3BFGConfig.cfg: a probe's r_skipShadows 1
# shot a whole reference run without shadows. Set them for every run.
$Look += " +set r_skipShadows 0 +set r_skipSpecular 0 +set r_skipBump 0 +set r_skipDiffuse 0 +set r_brightness 1 +set r_gamma 1"
Add-Type -AssemblyName System.Windows.Forms
$Screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
if ($Screen.Width -lt 1640 -or $Screen.Height -lt 940) {
  throw "The screen is $($Screen.Width) x $($Screen.Height): Chocolate DOOM-3-BFG's 1600 x 900 window doesn't fit (is the monitor on?)"
}
if ($WindowX -lt 0) { $WindowX = [System.Windows.Forms.SystemInformation]::VirtualScreen.Right + 20 }
if ($Maps.Count -eq 0) {
  $Maps = Get-ChildItem $Base -Filter "ref_*.cfg" | Where-Object { $_.BaseName -notlike "*_timed" } |
    ForEach-Object { $_.BaseName.Substring(4) }
}
foreach ($Map in $Maps) {
  $Cfg = Join-Path $Base "ref_$Map.cfg"
  if (-not (Test-Path $Cfg)) { Write-Host "$Map : no $Cfg"; continue }
  $Lines = New-Object System.Collections.Generic.List[string]
  foreach ($Line in Get-Content $Cfg) {
    # the console strips quotes: a marker line, then the time alone
    if ($Line -eq "screenshot") { $Lines.Add("echo cd3time"); $Lines.Add("script sys.println( sys.getTime() )") }
    $Lines.Add($Line)
    # the console log from the start of the cfg
    if ($Line -like "// *") { $Lines.Add("logFileName cd3timed.log"); $Lines.Add("logFile 2") }
  }
  Set-Content -Path (Join-Path $Base "ref_${Map}_timed.cfg") -Value $Lines -Encoding ascii
  $Dest = Join-Path $OutDir $Map
  New-Item -ItemType Directory -Force $Dest | Out-Null
  for ($Try = 1; $Try -le 2; $Try++) {
    if (Test-Path $Shots) { Remove-Item (Join-Path $Shots "*") -Force }
    if (Test-Path $ConsoleLog) { Remove-Item $ConsoleLog -Force }
    $Arguments = "+set fs_basepath `"$BasePath`" +set fs_savepath `"$SavePath`" $Look +set r_fullscreen 0 +set in_mouse 0 +set r_windowWidth 1600 +set r_windowHeight 900 +set r_windowX $WindowX +set r_windowY 40 +set s_volume_dB -100 +map game/$Map +exec ref_${Map}_timed.cfg"
    $P = Start-Process $Exe -ArgumentList $Arguments -WorkingDirectory $SavePath -PassThru
    if (-not $P.WaitForExit(600 * 1000)) { Stop-Process $P -Force; Write-Host "$Map : Chocolate DOOM-3-BFG timeout" }
    Remove-Item (Join-Path $Dest "*") -Force -ErrorAction SilentlyContinue
    if (Test-Path $Shots) { Get-ChildItem $Shots -Filter "shot*" | Move-Item -Destination $Dest }
    $Times = @()
    if (Test-Path $ConsoleLog) {
      $Log = Get-Content $ConsoleLog
      for ($I = 0; $I -lt $Log.Count - 1; $I++) {
        if ($Log[$I].Trim() -eq "cd3time" -and $Log[$I + 1].Trim() -match '^[0-9.]+$') { $Times += $Log[$I + 1].Trim() }
      }
    }
    Set-Content -Path (Join-Path $Dest "times.txt") -Value $Times -Encoding ascii
    $Same = [int](python tools/dhewm3_compare.py same $Dest)
    $Count = (Get-ChildItem $Dest -Filter "shot*").Count
    if ($Same * 2 -le $Count) { break }
    Write-Host "$Map : $Same of $Count views the same as the one before (frozen), try $Try"
  }
  Write-Host "$Map : $Count shots, $($Times.Count) times"
}
