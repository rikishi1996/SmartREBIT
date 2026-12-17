#requires -Version 7.4
[CmdletBinding()]
param(
    [ValidateSet('Build','Check','Sign','Publish','Rollback')][string]$Action = 'Build',
    [ValidateSet('Windows','Android')][string]$Platform = 'Windows',
    [ValidatePattern('^(\d+\.\d+\.\d+)?$')][string]$Tag,
    [ValidateRange(1,65535)][int]$Revision = 1,
    [ValidateSet('tecnico','cliente','quick')][string[]]$Edition = @('tecnico','cliente','quick'),
    [string]$ReleaseDirectory,
    [switch]$PublicationApproved,
    [ValidateSet('tecnico','cliente')][string]$RestoreEdition,
    [ValidatePattern('^[0-9A-Fa-f]{40}$')][string]$CodeSigningThumbprint,
    [string]$ForkCheckout,
    [string]$AndroidSdk,
    [string]$JavaHome
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$working = Join-Path $root '.work'
$locked = Get-Content -Raw -LiteralPath (Join-Path $root 'config/upstream.json') | ConvertFrom-Json
$product = Get-Content -Raw -LiteralPath (Join-Path $root 'config/product.json') | ConvertFrom-Json

function Invoke-Checked {
    param([string]$Tool, [string[]]$Arguments)
    & $Tool @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$([IO.Path]::GetFileName($Tool)) ha restituito $LASTEXITCODE." }
}

function Set-ReleaseAuthenticodeSignature {
    param([string]$File, [switch]$PreserveExistingSignature)

    $current = Get-AuthenticodeSignature -LiteralPath $File
    if ($PreserveExistingSignature -and $current.Status -eq 'Valid') { return }
    if ($current.Status -ne 'NotSigned') {
        throw "Firma preesistente inattesa per $([IO.Path]::GetFileName($File)) ($($current.Status))."
    }
    Invoke-Checked $signTool ($signOptions + @($File))
    Invoke-Checked $signTool @('verify','/pa',$File)
    $signed = Get-AuthenticodeSignature -LiteralPath $File
    if ($signed.Status -ne 'Valid' -or $signed.SignerCertificate.Thumbprint -ne $CodeSigningThumbprint) {
        throw "Verifica Authenticode non riuscita per $([IO.Path]::GetFileName($File))."
    }
}

if ($Action -in @('Sign','Publish','Rollback')) {
    if (-not $ReleaseDirectory) { throw 'Specificare la directory della release.' }
    $releaseArguments = @{
        Action=$Action; Platform=$Platform; ReleaseDirectory=$ReleaseDirectory
        PublicationApproved=$PublicationApproved; AndroidSdk=$AndroidSdk; JavaHome=$JavaHome
    }
    if ($RestoreEdition) { $releaseArguments.RestoreEdition = $RestoreEdition }
    & (Join-Path $root 'scripts/Manage-Release.ps1') @releaseArguments
    return
}

if ($Action -eq 'Build' -and $Platform -eq 'Windows' -and $CodeSigningThumbprint) {
    $now = Get-Date
    $certificate = Get-ChildItem Cert:\CurrentUser\My,Cert:\LocalMachine\My -CodeSigningCert |
        Where-Object { $_.Thumbprint -eq $CodeSigningThumbprint -and $_.HasPrivateKey -and
            $_.NotBefore -le $now -and $_.NotAfter -gt $now } | Select-Object -First 1
    if (-not $certificate) { throw 'Serve il certificato Authenticode indicato, con la chiave privata disponibile.' }
    $signOptions = @('sign','/sha1',$CodeSigningThumbprint,'/s','My','/fd','SHA256',
        '/tr','https://timestamp.digicert.com','/td','SHA256')
    if ($certificate.PSParentPath -like '*LocalMachine\My') { $signOptions += '/sm' }
}

$latest = Invoke-RestMethod -Uri 'https://api.github.com/repos/rustdesk/rustdesk/releases/latest' -TimeoutSec 30
if ($latest.prerelease -or $latest.draft -or $latest.tag_name -notmatch '^\d+\.\d+\.\d+$') {
    throw 'La release upstream non è stabile.'
}
if ($Action -eq 'Check') {
    [pscustomobject]@{ Stabile = $latest.tag_name; Base = $locked.tag; Aggiornamento = ($latest.tag_name -ne $locked.tag) }
    return
}
if (-not $Tag) { $Tag = $latest.tag_name }
$tagRef = Invoke-RestMethod -Uri "https://api.github.com/repos/rustdesk/rustdesk/git/ref/tags/$Tag" -TimeoutSec 30
$origin = $tagRef.object
if ($origin.type -eq 'tag') {
    $origin = (Invoke-RestMethod -Uri "https://api.github.com/repos/rustdesk/rustdesk/git/tags/$($origin.sha)" -TimeoutSec 30).object
}
if ($origin.type -ne 'commit' -or ($Tag -eq $locked.tag -and $origin.sha -ne $locked.commit)) {
    throw 'Il commit di origine non corrisponde al tag atteso.'
}
if ($Tag -ne $locked.tag) {
    $official = Invoke-RestMethod -Uri "https://api.github.com/repos/rustdesk/rustdesk/releases/tags/$Tag" -TimeoutSec 30
    if ($official.draft -or $official.prerelease) { throw 'Selezionare un tag stabile.' }
}

New-Item -ItemType Directory -Force -Path $working | Out-Null
$expectedCommit = $origin.sha
$branchFolder = if ($Tag -eq $locked.tag) { 'rustdesk' } else { "rustdesk-$Tag" }
if ($ForkCheckout) {
    $checkout = (Resolve-Path -LiteralPath $ForkCheckout).Path
    if (-not (Test-Path -LiteralPath (Join-Path $checkout '.git'))) {
        throw 'Il percorso del fork deve puntare alla radice di un checkout Git.'
    }
    Invoke-Checked 'git' @('-C',$checkout,'merge-base','--is-ancestor',$origin.sha,'HEAD')
    $expectedCommit = (Invoke-Checked 'git' @('-C',$checkout,'rev-parse','--verify','HEAD')).Trim()
    $branchFolder = 'fork-' + $expectedCommit.Substring(0, 8)
}
$source = Join-Path $working $branchFolder
if (-not (Test-Path -LiteralPath (Join-Path $source '.git'))) {
    if ($ForkCheckout) {
        Invoke-Checked 'git' @('-c','core.longpaths=true','clone','--no-hardlinks','--no-checkout','--',$checkout,$source)
        Invoke-Checked 'git' @('-C',$source,'-c','core.longpaths=true','checkout','--detach',$expectedCommit)
    } else {
        Invoke-Checked 'git' @('-c','core.longpaths=true','clone','--depth','1','--branch',$Tag,
            '--single-branch','https://github.com/rustdesk/rustdesk.git',$source)
    }
    Invoke-Checked 'git' @('-C',$source,'-c','core.longpaths=true','submodule','update','--init','--depth','1')
}
if ((Invoke-Checked 'git' @('-C',$source,'rev-parse','HEAD')).Trim() -ne $expectedCommit) {
    throw 'Checkout diverso dal commit atteso.'
}
if ($Tag -eq $locked.tag -and (git -C (Join-Path $source 'libs/hbb_common') rev-parse HEAD).Trim() -ne $locked.hbbCommonCommit) {
    throw 'Revisione del submodule inattesa.'
}
if (-not (Test-Path -LiteralPath (Join-Path $working 'toolchain/vcpkg/vcpkg.exe')) -or
    -not (Test-Path -LiteralPath (Join-Path $working "toolchain/flutter-$($locked.flutter)/flutter/bin/flutter.bat")) -or
    -not (Test-Path -LiteralPath (Join-Path $working 'toolchain/llvm/bin/libclang.dll'))) {
    & (Join-Path $root 'scripts/Initialize-Toolchain.ps1') -Source $source
}

$drive = ('R','S','T','U','V','W','X','Y','Z' | Where-Object {
    $letter = $_ + ':/'
    -not (Test-Path -LiteralPath $letter) -or
        ((Test-Path -LiteralPath (Join-Path $letter "$branchFolder/.git")) -and
         (Test-Path -LiteralPath (Join-Path $letter 'toolchain/cargo/bin/cargo.exe')))
} | Select-Object -First 1)
if (-not $drive) { throw 'Serve una lettera di unità libera per i percorsi lunghi di Cargo e vcpkg.' }
$short = $drive + ':/'
if (-not (Test-Path -LiteralPath $short)) { Invoke-Checked 'subst.exe' @(($drive + ':'), $working) }
$toolchain = Join-Path $short 'toolchain'
$python = Join-Path $toolchain 'python/Scripts/python.exe'
$flutter = Join-Path $toolchain "flutter-$($locked.flutter)/flutter/bin/flutter.bat"
$msvc = Join-Path $working 'toolchain/VS2022'
if (-not (Test-Path -LiteralPath (Join-Path $msvc 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll'))) {
    $finder = Join-Path $([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (Test-Path -LiteralPath $finder) {
        $located = & $finder -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($located) { $msvc = $located.Trim() }
    }
}
foreach ($required in @($python,$flutter,(Join-Path $msvc 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll'))) {
    if (-not (Test-Path -LiteralPath $required)) { throw "Prerequisito mancante: $required" }
}
$env:RUSTUP_HOME = Join-Path $toolchain 'rustup'
$env:CARGO_HOME = Join-Path $toolchain 'cargo'
$env:LIBCLANG_PATH = Join-Path $toolchain 'llvm/bin'
$env:VCPKG_ROOT = Join-Path $toolchain 'vcpkg'
$env:VCPKG_DEFAULT_HOST_TRIPLET = 'x64-windows-static'
$env:VCPKG_DISABLE_METRICS = '1'
$env:PUB_CACHE = Join-Path $short 'flutter-pub'
$env:CI = 'true'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
$env:CARGO_NET_GIT_FETCH_WITH_CLI = 'true'
$env:CARGO_BUILD_JOBS = '2'
$env:VCPKG_MAX_CONCURRENCY = '2'
$env:GIT_CONFIG_COUNT = '1'
$env:GIT_CONFIG_KEY_0 = 'core.longpaths'
$env:GIT_CONFIG_VALUE_0 = 'true'
$env:SMARTREBIT_NAME = $product.name
$env:SMARTREBIT_WEBSITE = $product.website
$env:SMARTREBIT_ID_SERVER = $product.idServer
$env:SMARTREBIT_RELAY_SERVER = $product.relayServer
$env:SMARTREBIT_SERVER_KEY = $product.publicKey
$env:SMARTREBIT_UPDATE_ORIGIN = $product.updateOrigin
$env:SMARTREBIT_VERSION = "$Tag.$Revision"
$env:SMARTREBIT_UPDATE_KEY = (Get-Content -Raw -LiteralPath (Join-Path $root 'config/release-key.pub')).Trim()
$env:Path = ((Join-Path $env:CARGO_HOME 'bin'), (Split-Path -Parent $flutter), (Split-Path -Parent $python)) -join ';'
$env:Path += ';' + [Environment]::GetEnvironmentVariable('PATH','Machine') + ';' + [Environment]::GetEnvironmentVariable('PATH','User')
if ($Platform -eq 'Windows') {
    Import-Module (Join-Path $msvc 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $msvc -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
}

Invoke-Checked $python @('-m','pip','install','--disable-pip-version-check','-r',(Join-Path $root 'branding/requirements.txt'))
Invoke-Checked $python @((Join-Path $root 'branding/generate.py'),'--original',(Join-Path $root 'branding/original'),
    '--out',(Join-Path $root 'branding/generated'))
Invoke-Checked $python @((Join-Path $root 'overlays/apply.py'),$source,'--platform',$Platform.ToLowerInvariant())
if ($Platform -eq 'Android') {
    & (Join-Path $root 'scripts/Build-Android.ps1') -Source (Join-Path $short $branchFolder) `
        -Flutter $flutter -Python $python -Msvc $msvc -AndroidSdk $AndroidSdk -JavaHome $JavaHome
    return
}
if ($CodeSigningThumbprint) { $signTool = (Get-Command signtool.exe -ErrorAction Stop).Source }
& (Join-Path $root 'scripts/Build-WindowHelper.ps1') -Source $source
$manifest = Join-Path $env:VCPKG_ROOT 'installed/vcpkg/status'
for ($attempt = 0; $attempt -lt 180; $attempt++) {
    $status = if (Test-Path -LiteralPath $manifest) { Get-Content -Raw -LiteralPath $manifest } else { '' }
    if (@('aom','ffmpeg','libjpeg-turbo','libvpx','libyuv','mfx-dispatch','opus' | Where-Object {
        $status -notmatch ('(?m)^Package: ' + [regex]::Escape($_) + '\r?$')
    }).Count -eq 0) { break }
    if (-not (Get-Process -Name vcpkg -ErrorAction SilentlyContinue)) {
        Push-Location (Join-Path $short $branchFolder)
        try {
            Invoke-Checked (Join-Path $env:VCPKG_ROOT 'vcpkg.exe') @(
                'install','--triplet','x64-windows-static',('--x-install-root=' + (Join-Path $env:VCPKG_ROOT 'installed')))
        } finally { Pop-Location }
        break
    }
    if ($attempt -eq 0) { Write-Output 'Attendo le librerie native già in compilazione.' }
    Start-Sleep -Seconds 10
}

$release = Join-Path $root "dist/$env:SMARTREBIT_VERSION"
New-Item -ItemType Directory -Force -Path $release | Out-Null
$names = @{
    tecnico = 'SmartREBIT-Tecnico-Setup.exe'
    cliente = 'SmartREBIT-Cliente-Setup.exe'
    quick = 'SmartREBIT-qs.exe'
}

Push-Location (Join-Path $short $branchFolder)
try {
    $features = (& $python build.py --portable --flutter --skip-portable-pack --hwcodec --vram --print-features | Select-Object -Last 1).Trim()
    if ($LASTEXITCODE -ne 0 -or $features -notmatch '^[A-Za-z0-9_, -]+$') { throw 'Feature upstream non determinate.' }
    Push-Location 'libs/virtual_display/dylib'
    try { Invoke-Checked 'cargo.exe' @('build','--locked','--release') } finally { Pop-Location }
    Push-Location 'flutter'
    try { Invoke-Checked $flutter @('pub','get','--enforce-lockfile') } finally { Pop-Location }
    if (-not (Test-Path -LiteralPath 'src/bridge_generated.rs') -or
        -not (Test-Path -LiteralPath 'flutter/lib/generated_bridge.freezed.dart')) {
        $env:SMARTREBIT_EDITION = 'tecnico'
        & (Join-Path $root 'scripts/Generate-Bridge.ps1')
    }
    foreach ($role in $Edition) {
        $env:SMARTREBIT_EDITION = $role
        $env:SMARTREBIT_PACKER_DIR = if ($role -eq 'quick') { 'smartrebit-quick' } else { "smartrebit-setup-$role" }
        Invoke-Checked 'cargo.exe' @('build','--locked','--release','--features',$features,'--lib')
        Push-Location 'flutter'
        try { Invoke-Checked $flutter @('build','windows','--release','--no-pub') } finally { Pop-Location }
        $payload = (Resolve-Path -LiteralPath 'flutter/build/windows/x64/runner/Release').Path
        $runner = Get-Item -LiteralPath (Join-Path $payload 'rustdesk.exe')
        if ($runner.VersionInfo.ProductVersion -cne $env:SMARTREBIT_VERSION) {
            throw "Versione Windows inattesa nel programma compilato: $($runner.VersionInfo.ProductVersion)."
        }
        Copy-Item -LiteralPath 'target/release/librustdesk.dll' -Destination $payload -Force
        Copy-Item -LiteralPath 'target/release/deps/dylib_virtual_display.dll' -Destination $payload -Force
        if ($CodeSigningThumbprint) {
            Get-ChildItem -LiteralPath $payload -Recurse -File |
                Where-Object { $_.Extension -in '.exe','.dll' -and
                    $_.FullName -notmatch '[\\/](RustDeskPrinterDriver|usbmmidd_v2)[\\/]' } |
                ForEach-Object { Set-ReleaseAuthenticodeSignature $_.FullName -PreserveExistingSignature }
        }
        Push-Location 'libs/portable'
        try {
            Invoke-Checked $python @('-m','pip','install','--disable-pip-version-check','-r','requirements.txt')
            Invoke-Checked $python @('generate.py','-f',$payload,'-o','.','-e',$runner.FullName)
        } finally { Pop-Location }
        $output = Join-Path $release $names[$role]
        $packer = 'target/release/rustdesk-portable-packer.exe'
        if ($CodeSigningThumbprint) {
            $candidate = Join-Path $working ("authenticode-$([Guid]::NewGuid().ToString('N')).exe")
            try {
                Copy-Item -LiteralPath $packer -Destination $candidate
                Set-ReleaseAuthenticodeSignature $candidate
                Move-Item -LiteralPath $candidate -Destination $output -Force
            } finally {
                if (Test-Path -LiteralPath $candidate) { Remove-Item -LiteralPath $candidate }
            }
        } else {
            Copy-Item -LiteralPath $packer -Destination $output -Force
        }
        $hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
        Write-Output "$($names[$role]) $hash"
    }
} finally {
    Pop-Location
}

Invoke-Checked $python @((Join-Path $root 'scripts/package_sources.py'),$source,$release)
$records = Get-ChildItem -LiteralPath $release -File | Where-Object Extension -in '.exe','.zip' | Sort-Object Name | ForEach-Object {
    ((Get-FileHash -LiteralPath $_.FullName).Hash.ToLowerInvariant() + '  ' + $_.Name)
}
$records | Set-Content -LiteralPath (Join-Path $release 'SHA256SUMS.txt') -Encoding ascii
@(
    "Smart REBIT $env:SMARTREBIT_VERSION",
    "Sorgenti compilati: $expectedCommit",
    "Base RustDesk: $($origin.sha)",
    'Target: Windows x64',
    'Collaudo funzionale, UAC, Secure Desktop e migrazione: non eseguito su richiesta.',
    'Autorizzazione alla pubblicazione: in attesa.'
) | Set-Content -LiteralPath (Join-Path $release 'RAPPORTO-COLLAUDO.txt') -Encoding utf8
if ($Edition.Count -eq 3 -and (Test-Path -LiteralPath (Join-Path $root '.secrets/release-key.pem.private'))) {
    & (Join-Path $root 'scripts/Manage-Release.ps1') -Action Sign -ReleaseDirectory $release
}
