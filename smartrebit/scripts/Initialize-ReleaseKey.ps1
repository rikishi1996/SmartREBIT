[CmdletBinding()]
param(
    [string]$OpenSSL = 'C:/Program Files/Git/usr/bin/openssl.exe'
)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$secrets = Join-Path $project '.secrets'
if (-not (Test-Path -LiteralPath $secrets)) {
    New-Item -ItemType Directory -Path $secrets | Out-Null
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    & icacls.exe $secrets /inheritance:r /grant:r ('*' + $sid + ':(OI)(CI)F') '*S-1-5-18:(OI)(CI)F' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Protezione della directory delle chiavi non riuscita.' }
}
$key = Join-Path $secrets 'release-key.pem.private'
$pub = Join-Path $project 'config/release-key.pub'
if (-not (Test-Path -LiteralPath $key)) {
    if (Test-Path -LiteralPath $pub) { throw 'Ripristinare la chiave privata corrispondente alla chiave pubblica esistente.' }
    & $OpenSSL genpkey -algorithm ED25519 -out $key
    if ($LASTEXITCODE -ne 0) { throw 'Generazione Ed25519 non riuscita.' }
}
$temp = Join-Path $secrets 'public-key.der'
& $OpenSSL pkey -in $key -pubout -outform DER -out $temp
if ($LASTEXITCODE -ne 0) { throw 'Estrazione della chiave pubblica non riuscita.' }
$bytes = [IO.File]::ReadAllBytes($temp)
if ($bytes.Length -ne 44 -or [Convert]::ToHexString($bytes[0..11]) -ne '302A300506032B6570032100') {
    throw 'La chiave pubblica non ha il formato Ed25519 atteso.'
}
$encoded = [Convert]::ToBase64String($bytes[12..43])
if ((Test-Path -LiteralPath $pub) -and (Get-Content -Raw -LiteralPath $pub).Trim() -cne $encoded) {
    throw 'La coppia di chiavi non coincide con la chiave pubblica del progetto.'
}
[IO.File]::WriteAllText($pub, $encoded + [Environment]::NewLine)
Write-Output 'Chiave per i manifest pronta.'
