#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Sign','Publish','Rollback')][string]$Action,
    [ValidateSet('Windows','Android')][string]$Platform = 'Windows',
    [Parameter(Mandatory)][string]$ReleaseDirectory,
    [switch]$PublicationApproved,
    [ValidateSet('tecnico','cliente')][string]$RestoreEdition,
    [string]$AndroidSdk,
    [string]$JavaHome,
    [string]$OpenSSL = 'C:/Program Files/Git/usr/bin/openssl.exe'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$release = Get-Item -LiteralPath $ReleaseDirectory
$version = $release.Name
if (-not $release.PSIsContainer -or $version -notmatch '^(0|[1-9]\d{0,4})(\.(0|[1-9]\d{0,4})){3}$') {
    throw 'La directory della release deve avere come nome una versione di quattro numeri.'
}
$fileNames = if ($Platform -eq 'Android') { [ordered]@{
    android = 'SmartREBIT-Android.apk'
    source = 'SmartREBIT-Android-Sorgenti.zip'
} } else { [ordered]@{
    tecnico = 'SmartREBIT-Tecnico-Setup.exe'
    cliente = 'SmartREBIT-Cliente-Setup.exe'
    quick = 'SmartREBIT-qs.exe'
    source = 'SmartREBIT-Sorgenti.zip'
} }
$architectures = @{ source='source'; android='aarch64'; tecnico='x86_64'; cliente='x86_64'; quick='x86_64' }
if ($Platform -eq 'Android' -and $RestoreEdition) {
    throw 'Android conserva le release online e consente aggiornamenti con un codice di versione crescente.'
}

function Confirm-AndroidPackage {
    if (-not $AndroidSdk) { $AndroidSdk = $env:ANDROID_HOME }
    if (-not $AndroidSdk) { $AndroidSdk = $env:ANDROID_SDK_ROOT }
    if (-not $AndroidSdk) { $AndroidSdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
    if ($JavaHome) { $env:JAVA_HOME = $JavaHome }
    $locked = Get-Content -Raw -LiteralPath (Join-Path $root 'config/upstream.json') | ConvertFrom-Json
    $productConfig = Get-Content -Raw -LiteralPath (Join-Path $root 'config/product.json') | ConvertFrom-Json
    $buildTools = Join-Path $AndroidSdk "build-tools/$($locked.androidBuildTools)"
    $apk = Join-Path $release.FullName $fileNames.android
    $certificate = $productConfig.androidSigningCertificateSha256
    $signature = & (Join-Path $buildTools 'apksigner.bat') verify --print-certs $apk
    if ($LASTEXITCODE -ne 0 -or $signature -notcontains "Signer #1 certificate SHA-256 digest: $certificate" -or
        @($signature -match '^Signer #\d+ certificate SHA-256 digest:').Count -ne 1) {
        throw 'Firma Android incompatibile con le app installate.'
    }
    $badging = & (Join-Path $buildTools 'aapt2.exe') dump badging $apk
    $number = $version.Split('.') | ForEach-Object { [int64]$_ }
    $code = ($number[0] * 10000 + $number[1] * 100 + $number[2]) * 10000 + $number[3]
    if ($LASTEXITCODE -ne 0 -or
        -not ($badging -like "package: name='it.smartrebit.app' versionCode='$code' versionName='$version'*") -or
        -not ($badging -match "^native-code:\s+'arm64-v8a'\s*$")) {
        throw 'Identificativo, versione o architettura Android inattesi.'
    }
}
$work = Join-Path (Join-Path $root '.work') ('signing-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$signatureFile = Join-Path $work 'signature.bin'
$dataFile = Join-Path $work 'signed.bin'
$publicFile = Join-Path $work 'release-key.der'
$manifestFile = Join-Path $release.FullName 'manifest.json'
$context = [Text.Encoding]::ASCII.GetBytes('Smart REBIT update manifest v1' + [char]10)
$keyText = (Get-Content -Raw -LiteralPath (Join-Path $root 'config/release-key.pub')).Trim()
[IO.File]::WriteAllBytes($publicFile, [byte[]]([Convert]::FromHexString('302A300506032B6570032100') + [Convert]::FromBase64String($keyText)))

function Get-VerifiedManifest {
    $envelope = Get-Content -Raw -LiteralPath $manifestFile | ConvertFrom-Json
    $payload = [Convert]::FromBase64String($envelope.payload)
    [IO.File]::WriteAllBytes($dataFile, [byte[]]($context + $payload))
    [IO.File]::WriteAllBytes($signatureFile, [Convert]::FromBase64String($envelope.signature))
    & $OpenSSL pkeyutl -verify -pubin -keyform DER -inkey $publicFile -rawin -in $dataFile -sigfile $signatureFile | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Firma del manifest non valida.' }
    $document = [Text.Encoding]::UTF8.GetString($payload) | ConvertFrom-Json
    if ($document.version -cne $version -or $document.product -cne 'Smart REBIT' -or
        $document.schema -ne 1 -or $document.expires -le [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() -or
        @($document.artifacts).Count -ne $fileNames.Count -or
        @($document.artifacts | ForEach-Object edition | Sort-Object -Unique).Count -ne $fileNames.Count) {
        throw 'Prodotto, versione, pacchetti o scadenza del manifest non validi.'
    }
    foreach ($artifact in $document.artifacts) {
        if (-not $fileNames.Contains($artifact.edition) -or $fileNames[$artifact.edition] -cne $artifact.file -or
            $architectures[$artifact.edition] -cne $artifact.arch) { throw 'Edizione, file o architettura inattesi.' }
        $file = Get-Item -LiteralPath (Join-Path $release.FullName $artifact.file)
        if ($file.Length -ne $artifact.bytes -or (Get-FileHash -LiteralPath $file.FullName).Hash -ne $artifact.sha256) {
            throw "Integrità non valida: $($file.Name)"
        }
    }
    return $document
}

try {
    if ($Action -eq 'Sign') {
        if ($Platform -eq 'Android') { Confirm-AndroidPackage }
        $artifacts = foreach ($edition in $fileNames.Keys) {
            $file = Get-Item -LiteralPath (Join-Path $release.FullName $fileNames[$edition])
            [ordered]@{
                edition = $edition
                arch = $architectures[$edition]
                file = $file.Name
                bytes = $file.Length
                sha256 = (Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant()
            }
        }
        $document = [ordered]@{
            schema = 1; product = 'Smart REBIT'; version = $version
            expires = [DateTimeOffset]::UtcNow.AddDays(365).ToUnixTimeSeconds()
            artifacts = @($artifacts)
        }
        $payload = [Text.Encoding]::UTF8.GetBytes(($document | ConvertTo-Json -Depth 6 -Compress))
        [IO.File]::WriteAllBytes($dataFile, [byte[]]($context + $payload))
        $key = Join-Path $root '.secrets/release-key.pem.private'
        & $OpenSSL pkeyutl -sign -inkey $key -rawin -in $dataFile -out $signatureFile
        if ($LASTEXITCODE -ne 0) { throw 'Firma della release non riuscita.' }
        $signed = [ordered]@{
            payload = [Convert]::ToBase64String($payload)
            signature = [Convert]::ToBase64String([IO.File]::ReadAllBytes($signatureFile))
        }
        [IO.File]::WriteAllText($manifestFile, ($signed | ConvertTo-Json -Compress))
        $null = Get-VerifiedManifest
        Write-Output $manifestFile
        return
    }
    if (-not $PublicationApproved) { throw "Indicare l'approvazione esplicita con -PublicationApproved." }
    $null = Get-VerifiedManifest
    if ($Platform -eq 'Android') { Confirm-AndroidPackage }
    if ($Action -eq 'Rollback' -and $RestoreEdition) {
        Start-Process -FilePath (Join-Path $release.FullName $fileNames[$RestoreEdition]) -Wait
        return
    }
    $known = Join-Path $root '.work/ssh-known-hosts'
    $publisher = Join-Path $root '.secrets/ssh-publisher'
    $sshArguments = @('-F','none','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o',
        "UserKnownHostsFile=$known",'-o','IdentitiesOnly=yes','-i',$publisher,'smartrebit-publish@91.99.8.1')
    $suffix = if ($Platform -eq 'Android') { '-android' } else { '' }
    if ($Action -eq 'Rollback') {
        & ssh.exe @sshArguments "rollback$suffix $version"
        if ($LASTEXITCODE -ne 0) { throw 'Ripristino del canale non riuscito.' }
        return
    }
    $bundle = Join-Path $work 'upload.tar'
    $tarArguments = @('-cf',$bundle,'-C',$release.FullName) + @($fileNames.Values) + @('manifest.json','SHA256SUMS.txt')
    & tar.exe @tarArguments
    if ($LASTEXITCODE -ne 0) { throw 'Creazione del pacchetto di pubblicazione non riuscita.' }
    $stream = [IO.File]::OpenRead($bundle)
    $process = [Diagnostics.Process]::new()
    try {
        $process.StartInfo.FileName = (Get-Command ssh.exe).Source
        $process.StartInfo.UseShellExecute = $false
        $process.StartInfo.RedirectStandardInput = $true
        foreach ($arg in ($sshArguments + "publish$suffix")) { $process.StartInfo.ArgumentList.Add($arg) }
        if (-not $process.Start()) { throw 'Connessione di pubblicazione non avviata.' }
        $stream.CopyTo($process.StandardInput.BaseStream)
        $process.StandardInput.Close()
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) { throw 'La VPS ha rifiutato la pubblicazione.' }
    } finally {
        $process.Dispose()
        $stream.Dispose()
    }
} finally {
    foreach ($file in @(Get-ChildItem -LiteralPath $work -File)) { Remove-Item -LiteralPath $file.FullName }
    Remove-Item -LiteralPath $work
}
