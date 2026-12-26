#!/usr/bin/env bash
# harden-pico-host.sh — root-only host hardening from the 2026-12-26 audit.
#
# Needs sudo, which needs a password on pico, so run it by hand:
#   sudo bash harden-pico-host.sh
#
# Re-running is safe. Every file it edits is first copied to
# /root/harden-pico-<timestamp>/. The first run ends by restarting Docker, which
# bounces every container (Home Assistant included) for a minute or two; pass
# --no-docker-restart to do that yourself later. Later runs leave Docker alone.

set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
bk=/root/harden-pico-$(date +%Y%m%d-%H%M%S)
install -d -m 0700 "$bk"
save() { cp -a --parents "$1" "$bk/"; }

echo "== firewall: LAN and tailnet only"
install -o root -g root -m 0755 "$here/pico-lan-guard.sh" /usr/local/sbin/pico-lan-guard
install -o root -g root -m 0644 "$here/pico-lan-guard.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable pico-lan-guard.service
systemctl restart pico-lan-guard.service

echo "== sshd: no X11 forwarding, no root"
cat > /etc/ssh/sshd_config.d/10-hardening.conf <<'EOF'
# Managed by infra/scripts/harden-pico-host.sh
X11Forwarding no
PermitRootLogin no
AllowUsers steve
EOF
if sshd -t; then systemctl reload ssh; else rm -f /etc/ssh/sshd_config.d/10-hardening.conf; echo "sshd config rejected; drop-in removed" >&2; fi

echo "== samba: no guests, no usershares, no printer shares"
if [[ -f /etc/samba/smb.conf ]]; then
  save /etc/samba/smb.conf
  python3 - <<'EOF'
import re
p = "/etc/samba/smb.conf"
s = open(p).read()
def setg(s, key, val):
    pat = re.compile(rf"^[ \t]*{re.escape(key)}[ \t]*=.*$", re.M)
    if pat.search(s):
        return pat.sub(f"   {key} = {val}", s, count=1)
    return re.sub(r"^\[global\][^\n]*\n", lambda m: m.group(0) + f"   {key} = {val}\n", s, count=1, flags=re.M)
for k, v in (("map to guest", "never"), ("usershare allow guests", "no"),
             ("usershare max shares", "0"), ("load printers", "no")):
    s = setg(s, k, v)
for sec in ("printers", r"print\$"):
    s = re.sub(rf"^\[{sec}\]\n(?!   available = no)", lambda m: m.group(0) + "   available = no\n", s, flags=re.M)
open(p, "w").write(s)
EOF
  if testparm -s /etc/samba/smb.conf >/dev/null 2>&1; then systemctl restart smbd nmbd
  else cp -a "$bk/etc/samba/smb.conf" /etc/samba/smb.conf; echo "samba config rejected; restored" >&2; fi
fi

echo "== unused daemons"
# cups-browsed auto-adds printers announced on the network. haos-agent is left
# over from the supervised Home Assistant install.
for u in cups-browsed.service haos-agent.service; do
  systemctl disable --now "$u" 2>/dev/null || true
done

echo "== groups that are root by another name and unused"
for g in lxd microk8s; do
  if id -nG steve | tr ' ' '\n' | grep -qx "$g"; then gpasswd -d steve "$g"; fi
done

echo "== cloudflared: token out of the world-readable unit and process list"
unit=/etc/systemd/system/cloudflared.service
if grep -q -- '--token ' "$unit"; then
  save "$unit"
  install -d -m 0700 /etc/cloudflared
  ( umask 077; sed -nE 's/^ExecStart=.*--token ([^ ]+).*/\1/p' "$unit" > /etc/cloudflared/tunnel.token )
  [[ -s /etc/cloudflared/tunnel.token ]] || { echo "no token extracted; unit untouched" >&2; exit 1; }
  sed -i -E 's#--token [^ ]+#--token-file /etc/cloudflared/tunnel.token#' "$unit"
  systemctl daemon-reload
  systemctl restart cloudflared
fi

echo "== root-owned secrets"
for f in /opt/bitwarden/.env /var/elixr/token /etc/openvpn/credentials; do
  if [[ -f $f ]]; then chmod 600 "$f"; fi
done
if [[ -d /etc/openvpn/client ]]; then
  chown root:root /etc/openvpn/client/*.conf; chmod 600 /etc/openvpn/client/*.conf
fi

echo "== openvpn: route NuraSpace, not DNS"
# The VPN pushed a resolver that became pico's default, so every lookup failed
# for up to five minutes whenever it reconnected. Only one address uses tun0.
ovpn=/etc/openvpn/client/squidney.conf
if [[ -f $ovpn ]] && ! grep -q '^dns-updown disable' "$ovpn"; then
  save "$ovpn"
  printf '\n# Managed by infra/scripts/harden-pico-host.sh\ndns-updown disable\n' >> "$ovpn"
  systemctl restart openvpn@squidney
  for _ in $(seq 20); do ip link show tun0 >/dev/null 2>&1 && break; sleep 1; done
fi

echo "== docker: drop the unauthenticated TCP API"
ov=/etc/systemd/system/docker.service.d/override.conf
if grep -q 'tcp://127.0.0.1:2375' "$ov" 2>/dev/null; then
  save "$ov"
  sed -i 's# -H tcp://127.0.0.1:2375##' "$ov"
  systemctl daemon-reload
  if [[ ${1:-} == --no-docker-restart ]]; then
    echo "run 'systemctl restart docker' to finish"
  else
    systemctl restart docker
  fi
fi

echo
systemctl is-active docker cloudflared smbd ssh pico-lan-guard.service plex-wan-block.service || true
ss -Htln | grep -q ':2375 ' && echo "WARNING: 2375 still listening" || echo "2375 closed"
echo "backups: $bk"
