# Shoot this port again at the views of an earlier tools/chocolate_refs.ps1
# -Fresh run and compare with the Chocolate DOOM-3-BFG screenshots already
# taken (after a change of this port: Chocolate DOOM-3-BFG doesn't run again).
#   .\tools\chocolate_ours.ps1 -Maps caverns1,caverns2 -RefDir chocolate_fresh -OutDir chocolate_fog
# Writes <OutDir>\<map>_ours (screenshots), <map>_ours.log, <map>_compare.jpg
# and .txt, and <OutDir>\summary.md. -Extra adds console commands before the
# views (e.g. "O:r_skipFogLights 1"). -Repeat N shoots each view N times,
# -Gap seconds apart (0.3), and scores the closest shot (a view whose shots
# differ by more than 3 says "varies": a flickering lamp, not a bug). -Cfgs (default: base\ next to
# CHOCOLATE_EXE) and -BasePath (BFG_BASE) come from tools\local_paths.txt
# when not given (see tools\local_paths.ps1).
param(
  [string[]] $Maps = @(),
  [string] $RefDir = "chocolate_fresh",
  [string] $OutDir = "chocolate_ours",
  [string] $Cfgs = "",
  [string] $BasePath = "",
  [string] $Extra = "",
  [int] $Repeat = 1,
  [double] $Gap = 0.3,
  [switch] $Classic,
  [string] $OursExe = "castle-doom3.exe"
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "local_paths.ps1")
if (-not $Cfgs) { $Cfgs = Join-Path (Split-Path (Resolve-LocalPath "CHOCOLATE_EXE" "" "Cfgs")) "base" }
if ($BasePath) { $BasePath = Resolve-BasePath $BasePath } else { $BasePath = Resolve-LocalPath "BFG_BASE" "" "BasePath" }
New-Item -ItemType Directory -Force $OutDir | Out-Null
$OursLog = Join-Path $env:LOCALAPPDATA "castle-doom3\castle-doom3.log"
# this port's window (1600 x 900) must fit on the screen too: on a smaller
# desktop (1024 x 768 when the monitor is off) its screenshots are smaller,
# framed unlike the references
Add-Type -AssemblyName System.Windows.Forms
$Screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
if ($Screen.Width -lt 1640 -or $Screen.Height -lt 940) {
  throw "The screen is $($Screen.Width) x $($Screen.Height): the 1600 x 900 window doesn't fit (is the monitor on?)"
}
foreach ($Map in $Maps) {
  # a timed reference run (tools/chocolate_timed.ps1): the views at its game times
  $Times = Join-Path (Join-Path $RefDir $Map) "times.txt"
  $DemoArgs = @("tools/dhewm3_compare.py", "ours", (Join-Path $Cfgs "ref_$Map.cfg"), "--repeat", "$Repeat", "--gap", "$Gap")
  if (Test-Path $Times) { $DemoArgs += @("--times", $Times) }
  $Demo = & python @DemoArgs
  # after the first step (the wait for the reference's start)
  if ($Extra -ne "") { $Demo = $Demo -replace "^([^,]+),", "`$1,$Extra," }
  $OursDir = Join-Path $OutDir "${Map}_ours"
  New-Item -ItemType Directory -Force $OursDir | Out-Null
  Remove-Item (Join-Path $OursDir "*") -Force -ErrorAction SilentlyContinue
  $OursArgs = @("-basepath", "`"$BasePath`"", "--mute", "--minimized")
  if ($Classic) { $OursArgs += "--classic" }
  $OursArgs += @("--autotest", "game/$Map", (Join-Path (Resolve-Path $OursDir) "s"), "--demo", "`"$Demo`"")
  Start-Process (Resolve-Path $OursExe) -ArgumentList $OursArgs -WorkingDirectory (Get-Location) -Wait
  $Log = Join-Path $OutDir "${Map}_ours.log"
  Copy-Item $OursLog $Log -Force
  python tools/dhewm3_compare.py compare $Log (Join-Path $RefDir $Map) (Join-Path $OutDir "${Map}_compare.jpg") --every 1 --repeat $Repeat --ref chocolate | Set-Content -Encoding utf8 (Join-Path $OutDir "${Map}_compare.txt")
  Write-Host "$Map done"
}
python tools/dhewm3_compare.py table $OutDir (Join-Path $OutDir "summary.md")
