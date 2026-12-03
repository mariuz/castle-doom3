# This computer's paths for the tools (dot-source it: . "$PSScriptRoot\local_paths.ps1").
#
# A path comes from, in this order: the tool's parameter, the environment
# variable CD3_<NAME>, or tools\local_paths.txt (NAME=value lines, # comments;
# not in git: copy tools\local_paths.example.txt and fill it in).
#
# Names: DOOM3_BASE (the 2004 game, with base\ and d3xp\), BFG_BASE (Doom 3
# BFG), DEMO_BASE (the Doom 3 demo, with demo\demo00.pk4), DHEWM3_EXE,
# DHEWM3_SHOTS (dhewm3's fs_savepath for the reference shots), CHOCOLATE_EXE
# (Chocolate DOOM-3-BFG's Doom3BFG.exe; its folder is its save path).
#
# A -BasePath of doom3, bfg or demo means DOOM3_BASE, BFG_BASE or DEMO_BASE.

function Get-LocalPathSetting([string] $Name) {
  $Value = [Environment]::GetEnvironmentVariable("CD3_$Name")
  if ($Value) { return $Value }
  $File = Join-Path $PSScriptRoot 'local_paths.txt'
  if (Test-Path $File) {
    foreach ($Line in Get-Content $File) {
      $T = $Line.Trim()
      if ($T -eq '' -or $T.StartsWith('#')) { continue }
      $I = $T.IndexOf('=')
      if ($I -gt 0 -and $T.Substring(0, $I).Trim() -eq $Name) {
        return $T.Substring($I + 1).Trim().Trim('"')
      }
    }
  }
  return ''
}

# The parameter's value when given, else the setting; a missing one stops
# the tool with what to set.
function Resolve-LocalPath([string] $Name, [string] $Value, [string] $Parameter) {
  if ($Value) { return $Value }
  $Value = Get-LocalPathSetting $Name
  if (-not $Value) {
    throw "No $Name path: pass -$Parameter, set env CD3_$Name or add $Name=<path> to tools\local_paths.txt (see tools\local_paths.example.txt)"
  }
  return $Value
}

# A -BasePath: doom3, bfg and demo are the settings' installs.
function Resolve-BasePath([string] $Value) {
  switch ($Value.ToLowerInvariant()) {
    'doom3' { return Resolve-LocalPath 'DOOM3_BASE' '' 'BasePath' }
    'bfg' { return Resolve-LocalPath 'BFG_BASE' '' 'BasePath' }
    'demo' { return Resolve-LocalPath 'DEMO_BASE' '' 'BasePath' }
    default { return $Value }
  }
}
