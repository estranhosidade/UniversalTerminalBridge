[CmdletBinding()]
param(
    [ValidateSet('x64')]
    [string]$Architecture = 'x64',
    [ValidateSet('Release','Debug')]
    [string]$Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$build = Join-Path $root 'build'
$native = Join-Path $root 'native'
$dist = Join-Path $root 'dist'

if ($env:OS -ne 'Windows_NT') {
    throw 'This build script must run on Windows.'
}
if (-not (Get-Command cmake.exe -ErrorAction SilentlyContinue)) {
    throw 'CMake was not found. Install Visual Studio 2022 with Desktop development with C++ and CMake tools.'
}
if (-not (Get-Command midl.exe -ErrorAction SilentlyContinue)) {
    throw 'MIDL was not found. Run this script from a Visual Studio 2022 Developer PowerShell/Command Prompt.'
}

Write-Host '[1/3] Configuring x64 native build...' -ForegroundColor Cyan
& cmake.exe -S $native -B $build -A $Architecture
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed with exit code $LASTEXITCODE" }

Write-Host '[2/3] Compiling COM host and proxy/stub...' -ForegroundColor Cyan
& cmake.exe --build $build --config $Configuration --parallel
if ($LASTEXITCODE -ne 0) { throw "Native build failed with exit code $LASTEXITCODE" }

$built = Join-Path $build "out\$Configuration"
if (-not (Test-Path (Join-Path $built 'UniversalTerminalBridgeHost.exe'))) {
    throw "Build output is missing: $built\UniversalTerminalBridgeHost.exe"
}
if (-not (Test-Path (Join-Path $built 'UniversalTerminalBridgeProxy.dll'))) {
    throw "Build output is missing: $built\UniversalTerminalBridgeProxy.dll"
}
New-Item -ItemType Directory -Path $dist -Force | Out-Null
Copy-Item (Join-Path $built 'UniversalTerminalBridgeHost.exe') $dist -Force
Copy-Item (Join-Path $built 'UniversalTerminalBridgeProxy.dll') $dist -Force
Write-Host "[3/3] Build complete: $dist" -ForegroundColor Green
