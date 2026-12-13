<#
.SYNOPSIS
  Builds, tests, and installs agy-ambient (Windows x64) into
  %USERPROFILE%\.gemini\config\plugins\agy-ambient\.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$PluginDest = Join-Path $env:USERPROFILE ".gemini\config\plugins\agy-ambient"
$StateDir = Join-Path $env:USERPROFILE ".gemini\antigravity\agy-ambient"
$PidFile = Join-Path $StateDir "overlay.pid"

function Resolve-NodeBin {
  $Candidates = @()
  if ($env:NODE_BIN) { $Candidates += $env:NODE_BIN }
  $Cmd = Get-Command node.exe -ErrorAction SilentlyContinue
  if ($Cmd) { $Candidates += $Cmd.Source }
  $Candidates += @(
    (Join-Path $env:ProgramFiles "nodejs\node.exe"),
    (Join-Path $env:LOCALAPPDATA "Programs\nodejs\node.exe"),
    (Join-Path $env:USERPROFILE ".volta\bin\node.exe"),
    (Join-Path $env:USERPROFILE ".local\node\node.exe")
  )
  foreach ($Bin in $Candidates) {
    if ($Bin -and (Test-Path $Bin)) {
      & $Bin -e "process.exit(Number(process.versions.node.split('.')[0]) >= 18 ? 0 : 1)" 2>$null
      if ($LASTEXITCODE -eq 0) {
        return (Resolve-Path $Bin).Path
      }
    }
  }
  throw "Node.js >= 18 is required but was not found. Install Node.js from https://nodejs.org or set `$env:NODE_BIN."
}

$NodeBin = Resolve-NodeBin
$NodeVer = & $NodeBin --version
Write-Host "[agy-ambient] Using Node.js: $NodeBin ($NodeVer)"

$StagingDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agy-ambient-win-stage-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $StagingDir -Force | Out-Null
$StagingExe = Join-Path $StagingDir "agy-ambient-overlay.exe"

try {
  Write-Host "[1/4] Building native Windows C++17 overlay in temporary staging..."
  & (Join-Path $RootDir "overlay\windows\build.ps1") -OutExe $StagingExe

  Write-Host "[2/4] Running unit and MCP stdio integration tests against staged binary..."
  $env:AGY_AMBIENT_TEST_BIN = $StagingExe
  & $NodeBin --test (Join-Path $RootDir "tests\config.test.js") (Join-Path $RootDir "tests\server.test.js")
  if ($LASTEXITCODE -ne 0) {
    throw "Tests failed with exit code $LASTEXITCODE"
  }

  # Stop any running overlay gracefully before replacing binary
  if (Test-Path $PidFile) {
    $OldPid = (Get-Content $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1).Trim()
    if ($OldPid -match '^\d+$') {
      $Proc = Get-Process -Id ([int]$OldPid) -ErrorAction SilentlyContinue
      if ($Proc) {
        Write-Host "[agy-ambient] Stopping existing overlay instance (PID $OldPid)..."
        Stop-Process -Id ([int]$OldPid) -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 350
      }
    }
  }

  Write-Host "[3/4] Deploying canonical Windows plugin bundle -> $PluginDest"
  foreach ($Sub in @("bin", "shared", "ui", "assets", "skills\ambient-effects")) {
    New-Item -ItemType Directory -Path (Join-Path $PluginDest $Sub) -Force | Out-Null
  }

  Copy-Item (Join-Path $RootDir "plugin\plugin.json") (Join-Path $PluginDest "plugin.json") -Force
  Copy-Item (Join-Path $RootDir "plugin\server.js") (Join-Path $PluginDest "server.js") -Force
  Copy-Item (Join-Path $RootDir "plugin\README.md") (Join-Path $PluginDest "README.md") -Force
  Copy-Item (Join-Path $RootDir "plugin\ui\studio.html") (Join-Path $PluginDest "ui\studio.html") -Force
  Copy-Item (Join-Path $RootDir "plugin\assets\logo.svg") (Join-Path $PluginDest "assets\logo.svg") -Force
  Copy-Item (Join-Path $RootDir "plugin\skills\ambient-effects\SKILL.md") (Join-Path $PluginDest "skills\ambient-effects\SKILL.md") -Force
  Copy-Item (Join-Path $RootDir "shared\config.js") (Join-Path $PluginDest "shared\config.js") -Force
  Copy-Item $StagingExe (Join-Path $PluginDest "bin\agy-ambient-overlay.exe") -Force

  # Write deployed mcp_config.json with absolute node.exe path for Antigravity GUI launches
  & $NodeBin -e "
    const fs = require('fs');
    const [src, dest, nodeBin] = process.argv.slice(1);
    const cfg = JSON.parse(fs.readFileSync(src, 'utf8'));
    if (cfg.mcpServers && cfg.mcpServers.ui) cfg.mcpServers.ui.command = nodeBin;
    fs.writeFileSync(dest, JSON.stringify(cfg, null, 2) + '\n', 'utf8');
  " (Join-Path $RootDir "plugin\mcp_config.json") (Join-Path $PluginDest "mcp_config.json") $NodeBin

  Write-Host "[4/4] Verifying deployed Windows binary self-check..."
  & (Join-Path $PluginDest "bin\agy-ambient-overlay.exe") --self-check
  if ($LASTEXITCODE -ne 0) {
    throw "Self-check failed with exit code $LASTEXITCODE"
  }

  Write-Host "[agy-ambient] Windows deployment complete: $PluginDest"
} finally {
  Remove-Item Env:AGY_AMBIENT_TEST_BIN -ErrorAction SilentlyContinue
  if (Test-Path $StagingDir) {
    Remove-Item -Path $StagingDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
