<#
.SYNOPSIS
  Stops the running Windows overlay companion and removes the agy-ambient plugin.
  Pass -PurgeState to also delete %USERPROFILE%\.gemini\antigravity\agy-ambient.
#>
[CmdletBinding()]
param(
  [switch]$PurgeState
)

$ErrorActionPreference = "Stop"

$PluginDest = Join-Path $env:USERPROFILE ".gemini\config\plugins\agy-ambient"
$StateDir = Join-Path $env:USERPROFILE ".gemini\antigravity\agy-ambient"
$PidFile = Join-Path $StateDir "overlay.pid"

if (Test-Path $PidFile) {
  $PidText = ("$((Get-Content $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1))").Trim()
  if ($PidText -match '^\d+$') {
    $Proc = Get-Process -Id ([int]$PidText) -ErrorAction SilentlyContinue
    if ($Proc) {
      Write-Host "[agy-ambient] Stopping running overlay (PID $PidText)..."
      Stop-Process -Id ([int]$PidText) -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 300
    }
  }
  Remove-Item $PidFile -Force -ErrorAction SilentlyContinue
}

if (Test-Path $PluginDest) {
  Remove-Item -Path $PluginDest -Recurse -Force
  Write-Host "[agy-ambient] Removed plugin directory: $PluginDest"
} else {
  Write-Host "[agy-ambient] Plugin directory not present: $PluginDest"
}

if ($PurgeState -and (Test-Path $StateDir)) {
  Remove-Item -Path $StateDir -Recurse -Force
  Write-Host "[agy-ambient] Purged state directory: $StateDir"
}

Write-Host "[agy-ambient] Uninstall complete."
