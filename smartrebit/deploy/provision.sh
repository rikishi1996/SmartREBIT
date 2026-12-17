#!/bin/sh
set -eu
umask 022
stage=$1
home=/var/lib/smartrebit-publish
publisher=smartrebit-publish
unit=smartrebit-update.service
base=/srv/smartrebit-update
configuration=/etc/smartrebit-update
program=/opt/smartrebit-update
helper=/usr/local/lib/smartrebit-update

if [ "$(id -u)" -ne 0 ]; then exit 1; fi
if [ ! -f "/etc/systemd/system/$unit" ] &&
   ss -H -ltn | awk '{x=$4; if (x ~ /:(80|443)$/) found=1} END{exit !found}'; then
    printf '%s\n' 'Una porta HTTPS o ACME è già in uso.' >&2
    exit 1
fi

install -d -m 0755 "$configuration" "$program" "$helper" "$base"
if ! id "$publisher" >/dev/null 2>&1; then
    useradd --system --create-home --home-dir "$home" --shell /bin/sh "$publisher"
fi
actual_home=$(getent passwd "$publisher" | cut -d: -f6)
[ "$actual_home" = "$home" ]
group=$(id -gn "$publisher")
install -d -o "$publisher" -g "$group" -m 0700 "$home/.ssh" "$base/incoming"
install -d -o "$publisher" -g "$group" -m 0755 "$base/public" "$base/public/channel" "$base/public/releases"
if [ ! -e "$base/publish.lock" ]; then
    install -o "$publisher" -g "$group" -m 0600 /dev/null "$base/publish.lock"
fi

key=$(cat "$stage/ssh-publisher.pub")
case "$key" in
    'ssh-ed25519 '*) ;;
    *) exit 1 ;;
esac
{ printf '%s ' 'restrict,command="/usr/bin/python3 /usr/local/lib/smartrebit-update/publish.py"'; printf '%s\n' "$key"; } > "$stage/authorized_keys"
install -o "$publisher" -g "$group" -m 0600 "$stage/authorized_keys" "$home/.ssh/authorized_keys"

printf '%s  %s\n' '5b8cb7faf8726a2028ad96a66e54e6e81e8f361bc6175e5d22bbd997cc5177fb' "$stage/caddy_2.11.9_linux_amd64.tar.gz" | sha256sum --check
tar -xzf "$stage/caddy_2.11.9_linux_amd64.tar.gz" -C "$stage" caddy
install -m 0755 "$stage/caddy" "$program/caddy"
install -m 0644 "$stage/release-key.der" "$configuration/release-key.der"
install -m 0644 "$stage/Caddyfile" "$configuration/Caddyfile"
install -m 0644 "$stage/publish.py" "$helper/publish.py"
install -m 0644 "$stage/smartrebit-update.service" "/etc/systemd/system/$unit"
printf 'Smart REBIT Update\n' > "$base/public/health.txt"
"$program/caddy" adapt --config "$configuration/Caddyfile" --adapter caddyfile >/dev/null
systemctl daemon-reload
systemctl enable --now "$unit"
systemctl is-active "$unit"
