#!/usr/bin/env bash
# setup-pico-network.sh — keep pico.local on the name `pico`, and offer pico as
# a Tailscale exit node.
#
# Needs sudo, which needs a password on pico, so run it by hand, with
# pico-lan-guard.sh beside it:
#   sudo bash setup-pico-network.sh
#
# Re-running is safe. The exit node must then be approved once in the admin
# console: Machines → pico → Edit route settings → Use as exit node.

set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
LAN_IF="${LAN_IF:-enp3s0}"

echo "== avahi: announce on $LAN_IF only"
# pico is on the LAN twice (enp3s0 and wlp4s0). Announcing on both lets avahi
# hear itself, call that a name conflict and rename the host to pico-2.local.
conf=/etc/avahi/avahi-daemon.conf
if ! grep -qx "allow-interfaces=$LAN_IF" "$conf"; then
  cp -a "$conf" "$conf.bak-$(date +%Y%m%d-%H%M%S)"
  sed -i -e '/^allow-interfaces=/d' -e "/^\[server\]/a allow-interfaces=$LAN_IF" "$conf"
fi
systemctl restart avahi-daemon

echo "== firewall: cover forwarded IPv6 before forwarding is switched on"
install -o root -g root -m 0755 "$here/pico-lan-guard.sh" /usr/local/sbin/pico-lan-guard
systemctl restart pico-lan-guard.service

echo "== IP forwarding"
# Safe for pico's own IPv6: NetworkManager handles router advertisements itself.
cat > /etc/sysctl.d/99-tailscale-exit-node.conf <<'CONF'
# Managed by infra/scripts/setup-pico-network.sh
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
CONF
sysctl -p /etc/sysctl.d/99-tailscale-exit-node.conf

echo "== tailscale: offer pico as an exit node"
tailscale set --advertise-exit-node

echo
sleep 3
systemctl is-active avahi-daemon pico-lan-guard tailscaled
journalctl -u avahi-daemon -n 200 --no-pager | grep 'Host name is' | tail -1
ip6tables -S FORWARD | grep PICO-GUARD
