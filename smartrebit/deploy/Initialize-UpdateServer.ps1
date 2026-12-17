#requires -Version 7.4
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$working = Join-Path $root '.work'
$private = Join-Path $root '.secrets'
$ssh = Join-Path $private 'ssh-publisher'
if (-not (Test-Path -LiteralPath "$ssh.pub")) {
    & ssh-keygen.exe -q -t ed25519 -N '' -f $ssh -C smartrebit-publisher
    if ($LASTEXITCODE -ne 0) { throw 'Creazione della chiave di pubblicazione non riuscita.' }
}
$known = Join-Path $working 'ssh-known-hosts'
$admin = Join-Path $working 'ssh-provisioning'
$arguments = @('-F','none','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o',
    "UserKnownHostsFile=$known",'-o','IdentitiesOnly=yes','-i',$admin)
$session = 'root@91.99.8.1'
$staged = (& ssh.exe @arguments $session 'umask 077; mktemp -d /var/tmp/smartrebit-stage.XXXXXXXX').Trim()
if ($LASTEXITCODE -ne 0 -or $staged -notmatch '^/var/tmp/smartrebit-stage\.[A-Za-z0-9]{8}$') {
    throw 'Preparazione della directory separata non riuscita.'
}
$base64 = (Get-Content -Raw -LiteralPath (Join-Path $root 'config/release-key.pub')).Trim()
$public = Join-Path $working 'release-key.der'
$der = [byte[]]([Convert]::FromHexString('302A300506032B6570032100') + [Convert]::FromBase64String($base64))
[IO.File]::WriteAllBytes($public, $der)
& scp.exe @arguments "$ssh.pub" "root@91.99.8.1:$staged/ssh-publisher.pub"
if ($LASTEXITCODE -ne 0) { throw 'Trasferimento della chiave pubblica per SSH non riuscito.' }
$files = @('Caddyfile','smartrebit-update.service','publish.py','provision.sh' | ForEach-Object { Join-Path $PSScriptRoot $_ })
$files += $public
$files += Join-Path $working 'downloads/caddy_2.11.9_linux_amd64.tar.gz'
& scp.exe @arguments @files "root@91.99.8.1:$staged/"
if ($LASTEXITCODE -ne 0) { throw 'Trasferimento dei file del servizio non riuscito.' }
& ssh.exe @arguments $session "sh $staged/provision.sh $staged"
if ($LASTEXITCODE -ne 0) { throw 'Configurazione del servizio separato non riuscita.' }
