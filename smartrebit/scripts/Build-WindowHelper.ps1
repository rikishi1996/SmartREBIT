#requires -Version 7.4
param([Parameter(Mandatory)][string]$Source)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$helper = Join-Path $root 'third-party/WindowInjection'
$commit = 'ecd8d6a139eee76845ea66423fb739af450fda90'
if (-not (Test-Path -LiteralPath (Join-Path $helper '.git'))) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $helper) | Out-Null
    & git clone --no-tags --no-checkout 'https://github.com/rustdesk-org/RustDeskTempTopMostWindow.git' $helper
    if ($LASTEXITCODE -ne 0) { throw 'Clone del componente WindowInjection non riuscito.' }
    & git -C $helper checkout --detach $commit
    if ($LASTEXITCODE -ne 0) { throw 'Checkout del componente WindowInjection non riuscito.' }
}
if ((git -C $helper rev-parse HEAD).Trim() -ne $commit) { throw 'Revisione del componente Windows inattesa.' }
& msbuild.exe (Join-Path $helper 'WindowInjection/WindowInjection.vcxproj') -p:Configuration=Release -p:Platform=x64 -p:PlatformToolset=v143 -p:TargetVersion=Windows10 -p:WindowsTargetPlatformVersion=10.0.22621.0 -verbosity:minimal
if ($LASTEXITCODE -ne 0) { throw 'Compilazione del componente WindowInjection non riuscita.' }
$dll = Join-Path $helper 'WindowInjection/x64/Release/WindowInjection.dll'
Copy-Item -LiteralPath $dll -Destination (Join-Path $Source 'res/WindowInjection.dll') -Force
