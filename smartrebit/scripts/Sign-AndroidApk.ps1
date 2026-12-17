#requires -Version 7.4
param(
    [Parameter(Mandatory)][string]$UnsignedApk,
    [Parameter(Mandatory)][string]$OutputApk,
    [Parameter(Mandatory)][string]$BuildTools
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$secrets = Join-Path $root '.secrets'
$store = Join-Path $secrets 'smartrebit-android.p12'
$protected = Join-Path $secrets 'smartrebit-android-password.dpapi'
$alias = 'smartrebit-android'
$keytool = Join-Path $env:JAVA_HOME 'bin/keytool.exe'
$apksigner = Join-Path $BuildTools 'apksigner.bat'
$zipalign = Join-Path $BuildTools 'zipalign.exe'
$previousPassword = $env:SMARTREBIT_ANDROID_STORE_PASSWORD

try {
    if (-not (Test-Path -LiteralPath $store) -and -not (Test-Path -LiteralPath $protected)) {
        New-Item -ItemType Directory -Force -Path $secrets | Out-Null
        $env:SMARTREBIT_ANDROID_STORE_PASSWORD = [Convert]::ToHexString(
            [Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
        $pendingStore = "$store.new"
        $pendingPassword = "$protected.new"
        $secure = ConvertTo-SecureString $env:SMARTREBIT_ANDROID_STORE_PASSWORD -AsPlainText -Force
        ConvertFrom-SecureString $secure | Set-Content -LiteralPath $pendingPassword -Encoding ascii
        & $keytool -genkeypair -storetype PKCS12 -keyalg RSA -keysize 3072 -validity 10000 `
            -dname 'CN=Smart REBIT, O=Smart REBIT' -alias $alias -keystore $pendingStore `
            -storepass:env SMARTREBIT_ANDROID_STORE_PASSWORD -noprompt
        if ($LASTEXITCODE -ne 0) { throw 'Creazione della chiave di firma Android non riuscita.' }
        Move-Item -LiteralPath $pendingStore -Destination $store
        Move-Item -LiteralPath $pendingPassword -Destination $protected
    } elseif (Test-Path -LiteralPath $store) {
        if (-not $previousPassword) {
            $secure = ConvertTo-SecureString (Get-Content -Raw -LiteralPath $protected).Trim()
            $env:SMARTREBIT_ANDROID_STORE_PASSWORD = [System.Net.NetworkCredential]::new('', $secure).Password
        }
    } else {
        throw 'Il keystore della release Android deve essere recuperato dalla copia di sicurezza.'
    }

    $aligned = "$UnsignedApk.aligned"
    $candidate = "$OutputApk.part"
    & $zipalign -P 16 -f 4 $UnsignedApk $aligned
    if ($LASTEXITCODE -ne 0) { throw 'Allineamento APK non riuscito.' }
    & $apksigner sign --ks $store --ks-key-alias $alias --v4-signing-enabled false `
        --ks-pass env:SMARTREBIT_ANDROID_STORE_PASSWORD --out $candidate $aligned
    if ($LASTEXITCODE -ne 0) { throw 'Firma APK non riuscita.' }
    & $apksigner verify --verbose --print-certs $candidate
    if ($LASTEXITCODE -ne 0) { throw 'Firma APK non valida.' }
    & $zipalign -c -P 16 4 $candidate
    if ($LASTEXITCODE -ne 0) { throw "Allineamento dell'APK firmato non valido." }
    Move-Item -LiteralPath $candidate -Destination $OutputApk -Force
    Remove-Item -LiteralPath $aligned -ErrorAction SilentlyContinue
} finally {
    $env:SMARTREBIT_ANDROID_STORE_PASSWORD = $previousPassword
}
