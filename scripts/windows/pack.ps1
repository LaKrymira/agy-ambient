<#
.SYNOPSIS
  Builds, tests, and packages the standalone Windows x64 GitHub Release zip
  (dist/agy-ambient-v<ver>-windows-x64.zip + dist/SHA256SUMS-windows.txt).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$DistDir = Join-Path $RootDir "dist"

function Resolve-NodeBin {
  $Candidates = @()
  if ($env:NODE_BIN) { $Candidates += $env:NODE_BIN }
  $Cmd = Get-Command node.exe -ErrorAction SilentlyContinue
  if ($Cmd) { $Candidates += $Cmd.Source }
  $Candidates += @(
    (Join-Path $env:ProgramFiles "nodejs\node.exe"),
    (Join-Path $env:LOCALAPPDATA "Programs\nodejs\node.exe")
  )
  foreach ($Bin in $Candidates) {
    if ($Bin -and (Test-Path $Bin)) {
      & $Bin -e "process.exit(Number(process.versions.node.split('.')[0]) >= 18 ? 0 : 1)" 2>$null
      if ($LASTEXITCODE -eq 0) {
        return (Resolve-Path $Bin).Path
      }
    }
  }
  throw "Node.js >= 18 is required."
}

$NodeBin = Resolve-NodeBin
$PluginJson = Get-Content (Join-Path $RootDir "plugin\plugin.json") -Raw | ConvertFrom-Json
$Version = $PluginJson.version
$PkgName = "agy-ambient-v$Version-windows-x64"

$StagingDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agy-ambient-win-pack-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
$VerifyDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agy-ambient-win-verify-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $StagingDir, $VerifyDir -Force | Out-Null

$PkgRoot = Join-Path $StagingDir $PkgName
$PluginStage = Join-Path $PkgRoot "plugin"
$StagingExe = Join-Path $PluginStage "bin\agy-ambient-overlay.exe"

try {
  foreach ($Sub in @("bin", "shared", "ui", "assets", "skills\ambient-effects")) {
    New-Item -ItemType Directory -Path (Join-Path $PluginStage $Sub) -Force | Out-Null
  }

  Write-Host "[1/5] Building native Windows x64 overlay for release v$Version..."
  & (Join-Path $RootDir "overlay\windows\build.ps1") -OutExe $StagingExe

  Write-Host "[2/5] Running unit and MCP stdio integration tests against staged binary..."
  $env:AGY_AMBIENT_TEST_BIN = $StagingExe
  & $NodeBin --test (Join-Path $RootDir "tests\config.test.js") (Join-Path $RootDir "tests\server.test.js")
  if ($LASTEXITCODE -ne 0) {
    throw "Tests failed with exit code $LASTEXITCODE"
  }

  Write-Host "[3/5] Assembling Windows release bundle -> $PkgName"
  Copy-Item (Join-Path $RootDir "plugin\plugin.json") (Join-Path $PluginStage "plugin.json") -Force
  Copy-Item (Join-Path $RootDir "plugin\mcp_config.json") (Join-Path $PluginStage "mcp_config.json") -Force
  Copy-Item (Join-Path $RootDir "plugin\server.js") (Join-Path $PluginStage "server.js") -Force
  Copy-Item (Join-Path $RootDir "plugin\README.md") (Join-Path $PluginStage "README.md") -Force
  Copy-Item (Join-Path $RootDir "plugin\ui\studio.html") (Join-Path $PluginStage "ui\studio.html") -Force
  Copy-Item (Join-Path $RootDir "plugin\assets\logo.svg") (Join-Path $PluginStage "assets\logo.svg") -Force
  Copy-Item (Join-Path $RootDir "plugin\skills\ambient-effects\SKILL.md") (Join-Path $PluginStage "skills\ambient-effects\SKILL.md") -Force
  Copy-Item (Join-Path $RootDir "shared\config.js") (Join-Path $PluginStage "shared\config.js") -Force

  Copy-Item (Join-Path $RootDir "README.md") (Join-Path $PkgRoot "README.md") -Force
  Copy-Item (Join-Path $RootDir "LICENSE") (Join-Path $PkgRoot "LICENSE") -Force
  Copy-Item (Join-Path $RootDir "scripts\windows\uninstall.ps1") (Join-Path $PkgRoot "uninstall.ps1") -Force

  $InstallReleaseScript = @'
<#
.SYNOPSIS
  Installs the prebuilt agy-ambient Windows x64 release into
  %USERPROFILE%\.gemini\config\plugins\agy-ambient\ (no compiler required).
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

$PkgDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$PluginSrc = Join-Path $PkgDir "plugin"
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
  throw "Node.js >= 18 is required. Install Node.js from https://nodejs.org or set `$env:NODE_BIN."
}

$NodeBin = Resolve-NodeBin
Write-Host "[agy-ambient] Using Node.js: $NodeBin ($(& $NodeBin --version))"

if (Test-Path $PidFile) {
  $OldPid = ("$((Get-Content $PidFile -ErrorAction SilentlyContinue | Select-Object -First 1))").Trim()
  if ($OldPid -match '^\d+$') {
    Stop-Process -Id ([int]$OldPid) -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 350
  }
}

if (Test-Path $PluginDest) {
  Remove-Item -Path $PluginDest -Recurse -Force
}
Copy-Item -Path $PluginSrc -Destination $PluginDest -Recurse -Force

# Clear Mark-of-the-Web (Zone.Identifier) on downloaded files if present
Get-ChildItem -Path $PluginDest -Recurse -File | ForEach-Object {
  Unblock-File -Path $_.FullName -ErrorAction SilentlyContinue
}

$CfgPath = Join-Path $PluginDest "mcp_config.json"
$CfgObj = Get-Content $CfgPath -Raw | ConvertFrom-Json
if ($CfgObj.mcpServers -and $CfgObj.mcpServers.ui) {
  $CfgObj.mcpServers.ui.command = $NodeBin
}
$CfgJson = ($CfgObj | ConvertTo-Json -Depth 10) + "`n"
[System.IO.File]::WriteAllText($CfgPath, $CfgJson, (New-Object System.Text.UTF8Encoding $false))

& (Join-Path $PluginDest "bin\agy-ambient-overlay.exe") --self-check
if ($LASTEXITCODE -ne 0) {
  throw "Self-check failed with exit code $LASTEXITCODE"
}

Write-Host "[agy-ambient] Installed to $PluginDest. Open Plugins -> Ambient Studio in Antigravity."
'@
  Set-Content -Path (Join-Path $PkgRoot "install-release.ps1") -Value $InstallReleaseScript -Encoding UTF8

  Write-Host "[4/5] Creating Windows release zip in $DistDir..."
  New-Item -ItemType Directory -Path $DistDir -Force | Out-Null
  $ZipOut = Join-Path $DistDir "$PkgName.zip"
  $ShaOut = Join-Path $DistDir "SHA256SUMS-windows.txt"
  if (Test-Path $ZipOut) { Remove-Item $ZipOut -Force }

  Compress-Archive -Path $PkgRoot -DestinationPath $ZipOut -CompressionLevel Optimal
  $Hash = (Get-FileHash -Path $ZipOut -Algorithm SHA256).Hash.ToLowerInvariant()
  Set-Content -Path $ShaOut -Value ("$Hash  $PkgName.zip") -Encoding ASCII

  Write-Host "[5/5] Smoke-testing extracted Windows zip archive..."
  Expand-Archive -Path $ZipOut -DestinationPath $VerifyDir -Force
  & (Join-Path $VerifyDir "$PkgName\plugin\bin\agy-ambient-overlay.exe") --self-check
  if ($LASTEXITCODE -ne 0) {
    throw "Extracted binary self-check failed with exit code $LASTEXITCODE"
  }

  Write-Host "[agy-ambient] Packaged Windows artifacts:"
  Get-Item $ZipOut, $ShaOut | Format-Table Name, Length -AutoSize
  Get-Content $ShaOut
} finally {
  Remove-Item Env:AGY_AMBIENT_TEST_BIN -ErrorAction SilentlyContinue
  if (Test-Path $StagingDir) { Remove-Item -Path $StagingDir -Recurse -Force -ErrorAction SilentlyContinue }
  if (Test-Path $VerifyDir) { Remove-Item -Path $VerifyDir -Recurse -Force -ErrorAction SilentlyContinue }
}
