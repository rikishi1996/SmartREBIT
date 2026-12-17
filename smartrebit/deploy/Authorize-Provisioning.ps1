[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$working = Join-Path $project '.work'
$knownHosts = Join-Path $working 'ssh-known-hosts'
$identity = Join-Path $working 'ssh-provisioning'
$address = '91.99.8.1'

if (-not (Test-Path -LiteralPath $knownHosts)) {
    throw 'La chiave host SSH deve essere registrata prima di inserire la password.'
}
if (-not (Test-Path -LiteralPath "$identity.pub")) {
    & ssh-keygen.exe -q -t ed25519 -f $identity -N '' -C 'smartrebit-provisioning'
    if ($LASTEXITCODE -ne 0) { throw 'Creazione della chiave temporanea non riuscita.' }
}
$key = (Get-Content -Raw -LiteralPath "$identity.pub").Trim()
if ($key -cnotmatch '^ssh-ed25519 [A-Za-z0-9+/=]+ smartrebit-provisioning$') { throw 'Chiave pubblica inattesa.' }
$expiry = [DateTime]::UtcNow.AddDays(1).ToString('yyyyMMddHHmmss') + 'Z'
$line = 'restrict,expiry-time="' + $expiry + '" ' + $key
$remote = 'set -eu; test "$(id -u)" -eq 0; umask 077; test ! -L ~/.ssh; mkdir -p ~/.ssh; test ! -L ~/.ssh/authorized_keys; grep -Fxq ''{0}'' ~/.ssh/authorized_keys 2>/dev/null || printf ''%s\n'' ''{0}'' >> ~/.ssh/authorized_keys' -f $line

Write-Host 'Smart REBIT | Accesso amministrativo SSH una tantum'
& ssh-keygen.exe -lf $knownHosts
Write-Host 'Inserisci la password della VPS al prompt SSH. Il terminale omette i caratteri digitati.'
& ssh.exe -F none -o ConnectTimeout=8 -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$knownHosts" -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive -o NumberOfPasswordPrompts=1 "root@$address" $remote
$status = $LASTEXITCODE
Set-Content -LiteralPath (Join-Path $working 'ssh-provisioning.status') -Value $status -Encoding ascii
if ($status -eq 0) { Write-Host 'Accesso temporaneo configurato. Puoi chiudere la finestra.' }
else { Write-Host "Accesso SSH terminato con codice $status." }
