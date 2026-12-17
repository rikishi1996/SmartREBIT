#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Flutter,
    [Parameter(Mandatory)][string]$Python,
    [Parameter(Mandatory)][string]$Msvc,
    [string]$AndroidSdk,
    [string]$JavaHome
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$locked = Get-Content -Raw -LiteralPath (Join-Path $root 'config/upstream.json') | ConvertFrom-Json
$version = $env:SMARTREBIT_VERSION
$parts = $version.Split('.') | ForEach-Object { [int64]$_ }
if ($parts.Count -ne 4 -or $parts[1] -gt 99 -or $parts[2] -gt 99 -or $parts[3] -gt 9999) {
    throw 'La revisione Android richiede quattro componenti di versione compatibili.'
}
$versionCode = ($parts[0] * 10000 + $parts[1] * 100 + $parts[2]) * 10000 + $parts[3]
if ($versionCode -gt 2100000000) { throw 'Codice di versione Android oltre il limite.' }

if (-not $AndroidSdk) { $AndroidSdk = $env:ANDROID_HOME }
if (-not $AndroidSdk) { $AndroidSdk = $env:ANDROID_SDK_ROOT }
if (-not $AndroidSdk) { $AndroidSdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
if (-not $JavaHome) { $JavaHome = $env:JAVA_HOME }
if (-not $JavaHome -or -not (Test-Path -LiteralPath (Join-Path $JavaHome 'bin/java.exe'))) {
    throw 'Indicare una directory JDK 17 o 21 con -JavaHome oppure JAVA_HOME.'
}
$env:JAVA_HOME = (Get-Item -LiteralPath $JavaHome).FullName
$env:ANDROID_SDK_ROOT = (Get-Item -LiteralPath $AndroidSdk).FullName
$env:ANDROID_HOME = $env:ANDROID_SDK_ROOT
$env:ANDROID_NDK_HOME = (Join-Path $env:ANDROID_HOME "ndk/$($locked.androidNdk)").Replace('\','/')
$env:ANDROID_NDK_ROOT = $env:ANDROID_NDK_HOME
$buildTools = Join-Path $env:ANDROID_HOME "build-tools/$($locked.androidBuildTools)"
$ndkCompiler = Join-Path $env:ANDROID_NDK_HOME 'toolchains/llvm/prebuilt/windows-x86_64'
$ndkSysroot = (Join-Path $ndkCompiler 'sysroot').Replace('\','/')
if (-not (Test-Path -LiteralPath $ndkSysroot) -or
    -not (Test-Path -LiteralPath (Join-Path $buildTools 'apksigner.bat'))) {
    throw "Servono Android SDK 36, NDK $($locked.androidNdk) e Build Tools $($locked.androidBuildTools)."
}
$env:Path = "$env:JAVA_HOME/bin;$env:Path"
$env:SMARTREBIT_EDITION = 'android'
$nativeApi = '21'
$env:CFLAGS_aarch64_linux_android = "--target=aarch64-linux-android$nativeApi"
$env:CXXFLAGS_aarch64_linux_android = "--target=aarch64-linux-android$nativeApi"
$env:CARGO_BUILD_JOBS = '4'
$env:VCPKG_MAX_CONCURRENCY = '4'
$androidNative = Join-Path (Split-Path -Parent $Source) 'android-native'
$packageFiles = @('vcpkg.json','res/vcpkg-triplets/arm64-android.cmake','res/vcpkg/aom/portfile.cmake')
$packageInputs = @($locked.vcpkg,$locked.androidNdk,(& git -C $Source rev-parse HEAD)) + @(
    $packageFiles | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path $Source $_)).Hash }
)
$packageKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
    [Text.Encoding]::UTF8.GetBytes(($packageInputs -join "`n")))).Substring(0,16).ToLowerInvariant()
$nativePackages = Join-Path $androidNative "packages-$packageKey"
$installed = Join-Path $nativePackages 'installed'
$androidLibraries = Join-Path $installed 'arm64-android/lib'
$requiredLibraries = @('libaom.a','libavcodec.a','libavformat.a','libavutil.a','libjpeg.a',
    'libndk_compat.a','libopus.a','libsodium.a','libvpx.a','libyuv.a')
$env:CARGO_TARGET_DIR = Join-Path $androidNative 'target'
$release = Join-Path $root "dist/android/$version"
$flutterDir = Join-Path $Source 'flutter'
$androidDir = Join-Path $flutterDir 'android'
$vcpkg = Join-Path $env:VCPKG_ROOT 'vcpkg.exe'
$cargoNdk = Join-Path $env:CARGO_HOME 'bin/cargo-ndk.exe'
Invoke-Checked 'rustup.exe' @('target','add','aarch64-linux-android')
if (-not (Test-Path -LiteralPath $cargoNdk)) {
    Invoke-Checked 'cargo.exe' @('install','cargo-ndk','--version',$locked.cargoNdk,'--locked')
}

Push-Location $Source
try {
    if (@($requiredLibraries | Where-Object { -not (Test-Path -LiteralPath (Join-Path $androidLibraries $_)) }).Count) {
        Invoke-Checked $vcpkg @('install','--triplet','arm64-android',("--x-install-root=$installed"))
    }
    Import-Module (Join-Path $Msvc 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $Msvc -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
    $msysBin = Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $vcpkg) 'downloads/tools/msys2') -Directory |
        ForEach-Object { Join-Path $_.FullName 'usr/bin' } |
        Where-Object { (Test-Path -LiteralPath (Join-Path $_ 'perl.exe')) -and (Test-Path -LiteralPath (Join-Path $_ 'make.exe')) } |
        Select-Object -First 1
    if (-not $msysBin) { throw 'Per compilare OpenSSL Android servono Perl e GNU Make della toolchain vcpkg.' }
    $env:OPENSSL_SRC_PERL = Join-Path $msysBin 'perl.exe'
    # cargo-ndk's Windows launcher strips the quotes in OpenSSL's string macros.
    $env:SMARTREBIT_OPENSSL_CC = Join-Path $ndkCompiler 'bin/clang.exe'
    # Keep Android paths in the string macros passed from MSYS to the NDK compiler.
    $env:MSYS2_ARG_CONV_EXCL = '-DOPENSSLDIR=;-DENGINESDIR=;-DMODULESDIR='
    $env:MAKEFLAGS = "-j$env:CARGO_BUILD_JOBS"
    $env:Path += ";$msysBin"
    $env:VCPKG_ROOT = $nativePackages
    # Cargo also builds libsodium-sys for Windows build scripts. Override only the Android target.
    $nativeConfig = Join-Path $androidNative 'libraries.toml'
    @"
[target.aarch64-linux-android.sodium]
rustc-link-lib = ["static=sodium"]
rustc-link-search = ["$($androidLibraries.Replace('\','/'))"]
"@ | Set-Content -LiteralPath $nativeConfig -Encoding utf8NoBOM
    Push-Location $flutterDir
    try { Invoke-Checked $Flutter @('pub','get','--enforce-lockfile') } finally { Pop-Location }
    if (-not (Test-Path -LiteralPath 'src/bridge_generated.rs') -or
        -not (Test-Path -LiteralPath 'flutter/lib/generated_bridge.freezed.dart')) {
        & (Join-Path $PSScriptRoot 'Generate-Bridge.ps1')
    }
    $metadata = & cargo.exe metadata --locked --format-version 1 --filter-platform aarch64-linux-android --features flutter,hwcodec
    if ($LASTEXITCODE -ne 0) { throw 'Dipendenze Rust Android non risolte.' }
    $packages = ($metadata | ConvertFrom-Json).packages
    $codec = $packages | Where-Object name -eq 'hwcodec'
    $openssl = $packages | Where-Object name -eq 'openssl-src'
    $patched = Invoke-Checked $Python @((Join-Path $root 'overlays/android_cross.py'),
        (Join-Path (Split-Path -Parent $codec.manifest_path) 'build.rs'),
        (Join-Path (Split-Path -Parent $openssl.manifest_path) 'src/lib.rs'))
    if ($patched -contains 'openssl-src') {
        Invoke-Checked 'cargo.exe' @('clean','--release','-p','openssl-src','-p','openssl-sys')
    }
    $ndkResources = (Invoke-Checked (Join-Path $ndkCompiler 'bin/clang.exe') @('-print-resource-dir')).Trim().Replace('\','/')
    $env:BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android = @(
        "--target=aarch64-linux-android$nativeApi"
        "--sysroot=`"$ndkSysroot`""
        "-resource-dir=`"$ndkResources`""
    ) -join ' '
    Invoke-Checked 'cargo.exe' @('ndk','--platform',$nativeApi,'--target','aarch64-linux-android',
        'build','--config',$nativeConfig,'--locked','--release','--features','flutter,hwcodec','--lib')
} finally { Pop-Location }

$jni = Join-Path $androidDir 'app/src/main/jniLibs/arm64-v8a'
New-Item -ItemType Directory -Force -Path $jni,$release | Out-Null
Copy-Item -LiteralPath (Join-Path $env:CARGO_TARGET_DIR 'aarch64-linux-android/release/liblibrustdesk.so') `
    -Destination (Join-Path $jni 'librustdesk.so') -Force
Copy-Item -LiteralPath (Join-Path $ndkSysroot 'usr/lib/aarch64-linux-android/libc++_shared.so') -Destination $jni -Force
$flutterSdk = Split-Path -Parent (Split-Path -Parent $Flutter)
$wrapper = Join-Path $flutterSdk 'bin/cache/artifacts/gradle_wrapper'
foreach ($file in 'gradlew.bat','gradle/wrapper/gradle-wrapper.jar') {
    Copy-Item -LiteralPath (Join-Path $wrapper $file) -Destination (Join-Path $androidDir $file) -Force
}
@(
    "sdk.dir=$($env:ANDROID_HOME.Replace('\','/'))"
    "flutter.sdk=$($flutterSdk.Replace('\','/'))"
    'flutter.buildMode=release'
    "flutter.versionName=$version"
    "flutter.versionCode=$versionCode"
) | Set-Content -LiteralPath (Join-Path $androidDir 'local.properties') -Encoding utf8NoBOM

Push-Location $androidDir
try {
    Invoke-Checked (Join-Path $androidDir 'gradlew.bat') @('--no-daemon','--max-workers=2','--console=plain',
        ':app:assembleRelease','-Ptarget-platform=android-arm64','-Ptree-shake-icons=true')
} finally { Pop-Location }
$unsigned = Join-Path $flutterDir 'build/app/outputs/apk/release/app-release-unsigned.apk'
$apk = Join-Path $release 'SmartREBIT-Android.apk'
& (Join-Path $PSScriptRoot 'Sign-AndroidApk.ps1') -UnsignedApk $unsigned -OutputApk $apk -BuildTools $buildTools
$aapt2 = Join-Path $buildTools 'aapt2.exe'
$manifest = Invoke-Checked $aapt2 @('dump','xmltree',$apk,'--file','AndroidManifest.xml')
if (-not ($manifest -match 'android:extractNativeLibs\(0x[0-9a-f]+\)=false\s*$')) {
    throw "Il pacchetto Android deve caricare le librerie direttamente dall'APK."
}
$badging = & $aapt2 dump badging $apk
if ($LASTEXITCODE -ne 0 -or
    -not ($badging -like "*name='it.smartrebit.app' versionCode='$versionCode' versionName='$version'*") -or
    -not ($badging -match "^native-code:\s+'arm64-v8a'\s*$")) {
    throw 'Metadati del pacchetto Android inattesi.'
}

Invoke-Checked $Python @((Join-Path $PSScriptRoot 'package_sources.py'),$Source,$release,'--android')
@('SmartREBIT-Android.apk','SmartREBIT-Android-Sorgenti.zip') | ForEach-Object {
    $digest = (Get-FileHash -LiteralPath (Join-Path $release $_) -Algorithm SHA256).Hash.ToLowerInvariant()
    "$digest  $_"
} | Set-Content -LiteralPath (Join-Path $release 'SHA256SUMS.txt') -Encoding ascii
Write-Output $apk
