#requires -Version 7.4
param([Parameter(Mandatory)][string]$Source)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$working = Join-Path $root '.work'
$downloads = Join-Path $working 'downloads'
$tools = Join-Path $working 'toolchain'
$locked = Get-Content -Raw -LiteralPath (Join-Path $root 'config/upstream.json') | ConvertFrom-Json
New-Item -ItemType Directory -Force -Path $downloads,$tools | Out-Null

function Fetch([string]$Url,[string]$Path,[string]$Hash) {
    if (-not (Test-Path -LiteralPath $Path)) {
        & curl.exe -fLsS --retry 2 -o "$Path.part" $Url
        if ($LASTEXITCODE -ne 0) { throw 'Download di uno strumento non riuscito.' }
        if ((Get-FileHash -LiteralPath "$Path.part").Hash -ne $Hash) { throw 'SHA-256 dello strumento non corrisponde.' }
        Move-Item -LiteralPath "$Path.part" -Destination $Path
    }
    if ((Get-FileHash -LiteralPath $Path).Hash -ne $Hash) { throw 'SHA-256 della cache strumenti non corrisponde.' }
}

$python = Join-Path $tools 'python/Scripts/python.exe'
if (-not (Test-Path -LiteralPath $python)) {
    & python -m venv (Join-Path $tools 'python')
    if ($LASTEXITCODE -ne 0) { throw 'Installare Python 3.13 o 3.14 x64.' }
}
$sdk = Join-Path $tools "flutter-$($locked.flutter)/flutter"
if (-not (Test-Path -LiteralPath (Join-Path $sdk 'bin/flutter.bat'))) {
    $uri = 'https://storage.googleapis.com/flutter_infra_release/releases'
    $sdkRelease = (Invoke-RestMethod -Uri "$uri/releases_windows.json" -TimeoutSec 30).releases |
        Where-Object { $_.version -eq $locked.flutter -and $_.channel -eq 'stable' } | Select-Object -First 1
    if (-not $sdkRelease.sha256) { throw 'SDK Flutter stabile o digest assente.' }
    $zip = Join-Path $downloads "flutter-$($locked.flutter).zip"
    Fetch "$uri/$($sdkRelease.archive)" $zip $sdkRelease.sha256
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $sdk) | Out-Null
    & tar.exe -xf $zip -C (Split-Path -Parent $sdk)
    if ($LASTEXITCODE -ne 0) { throw 'Estrazione di Flutter non riuscita.' }
}
$sdkPatch = Join-Path $Source '.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff'
if (Test-Path -LiteralPath $sdkPatch) {
    & git -C $sdk apply --check $sdkPatch 2>$null
    if ($LASTEXITCODE -eq 0) {
        & git -C $sdk apply $sdkPatch
        if ($LASTEXITCODE -ne 0) { throw 'Patch Flutter non applicata.' }
    }
}
$engine = Join-Path $downloads 'windows-x64-release.zip'
Fetch 'https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip' $engine $locked.windowsEngineSha256
$engineDirectory = Join-Path $sdk 'bin/cache/artifacts/engine/windows-x64-release'
New-Item -ItemType Directory -Force -Path $engineDirectory | Out-Null
& tar.exe -xf $engine -C $engineDirectory
if ($LASTEXITCODE -ne 0) { throw 'Estrazione del motore Flutter non riuscita.' }

$libclang = Join-Path $tools 'llvm'
if (-not (Test-Path -LiteralPath (Join-Path $libclang 'bin/libclang.dll'))) {
    $llvm = $locked.llvm
    $llvmMajor = ($llvm -split '\.')[0]
    $archive = "clang+llvm-$llvm-x86_64-pc-windows-msvc"
    $file = Join-Path $downloads ($archive + '.tar.xz')
    Fetch "https://github.com/llvm/llvm-project/releases/download/llvmorg-$llvm/clang%2Bllvm-$llvm-x86_64-pc-windows-msvc.tar.xz" $file $locked.llvmSha256
    New-Item -ItemType Directory -Force -Path $libclang | Out-Null
    & tar.exe -xf $file -C $libclang --strip-components 1 "$archive/bin/libclang.dll" "$archive/lib/clang/$llvmMajor/include"
    if (-not (Test-Path -LiteralPath (Join-Path $libclang 'bin/libclang.dll'))) { throw 'libclang non disponibile.' }
}

$env:RUSTUP_HOME = Join-Path $tools 'rustup'
$env:CARGO_HOME = Join-Path $tools 'cargo'
if (-not (Test-Path -LiteralPath (Join-Path $env:CARGO_HOME 'bin/cargo.exe'))) {
    $rustupUri = 'https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe'
    $rustupHash = (& curl.exe -fLsS ($rustupUri + '.sha256')) -split '\s+' | Select-Object -First 1
    if ($LASTEXITCODE -ne 0 -or $rustupHash -notmatch '^[a-f0-9]{64}$') { throw 'Digest rustup assente.' }
    $rustup = Join-Path $downloads 'rustup-init.exe'
    Fetch $rustupUri $rustup $rustupHash
    & $rustup -y --no-modify-path --default-toolchain ($locked.rust + '-x86_64-pc-windows-msvc') --profile minimal
    if ($LASTEXITCODE -ne 0) { throw 'Installazione di Rust non riuscita.' }
}
$vcpkg = Join-Path $tools 'vcpkg'
if (-not (Test-Path -LiteralPath (Join-Path $vcpkg '.git'))) {
    & git clone --no-tags --filter=blob:none --no-checkout 'https://github.com/microsoft/vcpkg.git' $vcpkg
    if ($LASTEXITCODE -ne 0) { throw 'Clone vcpkg non riuscito.' }
    & git -C $vcpkg checkout --detach $locked.vcpkg
    if ($LASTEXITCODE -ne 0) { throw 'Checkout vcpkg non riuscito.' }
}
if ((git -C $vcpkg rev-parse HEAD).Trim() -ne $locked.vcpkg) { throw 'Revisione vcpkg inattesa.' }
if (-not (Test-Path -LiteralPath (Join-Path $vcpkg 'vcpkg.exe'))) {
    & (Join-Path $vcpkg 'bootstrap-vcpkg.bat') -disableMetrics
    if ($LASTEXITCODE -ne 0) { throw 'Bootstrap vcpkg non riuscito.' }
}
