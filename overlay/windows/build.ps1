<#
.SYNOPSIS
  Compiles the zero-dependency native Win32 C++17 overlay (agy-ambient-overlay.exe)
  using MSVC cl.exe with static CRT (/MT), Direct2D, and Windows UI Automation.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$OutExe
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SrcDir = Join-Path $ScriptDir "src"
$ManifestPath = Join-Path $ScriptDir "app.manifest"

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
  $VsWhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
  if (Test-Path $VsWhere) {
    $VsPath = & $VsWhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
    if ($VsPath) {
      $DevShellDll = Join-Path $VsPath "Common7\Tools\Microsoft.VisualStudio.DevShell.dll"
      if (Test-Path $DevShellDll) {
        Import-Module $DevShellDll
        Enter-VsDevShell -VsInstallPath $VsPath -SkipAutomaticLocation -DevCmdArguments "-arch=x64 -host_arch=x64" | Out-Null
      }
    }
  }
}

if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
  throw "MSVC cl.exe was not found in PATH. Run from a Visual Studio Developer PowerShell or install Build Tools for Visual Studio (Desktop development with C++)."
}

$OutDir = Split-Path -Parent $OutExe
if ($OutDir -and -not (Test-Path $OutDir)) {
  New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

$ObjDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agy-ambient-obj-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $ObjDir -Force | Out-Null
$ObjDirForward = ($ObjDir -replace '\\', '/').TrimEnd('/') + '/'

try {
  $Sources = @(
    (Join-Path $SrcDir "Config.cpp"),
    (Join-Path $SrcDir "WindowTracker.cpp"),
    (Join-Path $SrcDir "UIATracker.cpp"),
    (Join-Path $SrcDir "ParticleEngine.cpp"),
    (Join-Path $SrcDir "AppMain.cpp")
  )

  $Flags = @(
    "/nologo",
    "/std:c++17",
    "/O2",
    "/EHsc",
    "/MT",
    "/W4",
    "/utf-8",
    "/DUNICODE",
    "/D_UNICODE",
    "/D_WIN32_WINNT=0x0A00",
    "/DNOMINMAX",
    "/DWIN32_LEAN_AND_MEAN",
    "/Fo:$ObjDirForward",
    "/Fe:$OutExe"
  )

  $Libs = @(
    "user32.lib",
    "gdi32.lib",
    "d2d1.lib",
    "ole32.lib",
    "oleaut32.lib",
    "shell32.lib",
    "shcore.lib",
    "dwmapi.lib",
    "advapi32.lib"
  )

  Write-Host "[agy-ambient] Compiling native Windows C++17 overlay -> $OutExe"
  & cl.exe @Flags @Sources /link /SUBSYSTEM:CONSOLE /OPT:REF /OPT:ICF @Libs
  if ($LASTEXITCODE -ne 0) {
    throw "cl.exe failed with exit code $LASTEXITCODE"
  }

  if ((Get-Command mt.exe -ErrorAction SilentlyContinue) -and (Test-Path $ManifestPath)) {
    & mt.exe -nologo -manifest $ManifestPath "-outputresource:$OutExe;1"
    if ($LASTEXITCODE -ne 0) {
      throw "mt.exe failed with exit code $LASTEXITCODE"
    }
  }

  $Item = Get-Item $OutExe
  Write-Host ("[agy-ambient] Build succeeded: {0:N0} KB ({1})" -f ($Item.Length / 1KB), $Item.FullName)
} finally {
  if (Test-Path $ObjDir) {
    Remove-Item -Path $ObjDir -Recurse -Force -ErrorAction SilentlyContinue
  }
}
