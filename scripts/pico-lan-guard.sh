#!/usr/bin/env bash
# pico-lan-guard.sh — pico accepts new inbound connections only from the LAN,
# the tailnet and its own containers, whatever the router or a VPN peer does.
#
# plex-wan-block does this for Plex's ports on one interface. This covers every
# port on both uplinks (enp3s0 and wlp4s0 each have public IPv6 addresses), and
# tun0, the commercial VPN used only for outbound NuraSpace calls.
#
# IPv4 to containers is DNATed through FORWARD, so it is filtered in DOCKER-USER;
# host and host-network listeners, and all IPv6 (Docker IPv6 is off), in INPUT.
# IPv6 FORWARD is hooked too: pico forwards IPv6 as a Tailscale exit node.
# Only NEW connections are dropped: replies to outbound traffic are unaffected.
# tailscale0 and the Docker bridges are never matched.
#
#   pico-lan-guard.sh [apply|remove|status]

set -euo pipefail

UPLINKS=(${UPLINKS:-enp3s0 wlp4s0})
VPN_IF="${VPN_IF:-tun0}"
LAN_V4="${LAN_V4:-192.168.4.0/22}"
TAILSCALE_UDP=41641
# No login of their own, and used only through Caddy or Uptime Kuma over the
# tailnet: NuraSpace, stats-server, Homepage. Closed to the LAN as well.
# Matched on the pre-DNAT port, so it works for containers and host processes.
TAILNET_ONLY_PORTS="${TAILNET_ONLY_PORTS-8111 8001 8080}"
CHAIN=PICO-GUARD

# Fill our own chain, then hook it in: re-running never leaves a gap or a
# duplicate, and removal can't touch anyone else's rules.
unhook() {
  local tool=$1 parent=$2
  while $tool -C "$parent" -j "$CHAIN" 2>/dev/null; do $tool -D "$parent" -j "$CHAIN"; done
}

remove() {
  unhook iptables INPUT; unhook iptables DOCKER-USER
  unhook ip6tables INPUT; unhook ip6tables FORWARD
  local tool
  for tool in iptables ip6tables; do
    $tool -F "$CHAIN" 2>/dev/null || true
    $tool -X "$CHAIN" 2>/dev/null || true
  done
}

apply() {
  iptables -n -L DOCKER-USER >/dev/null 2>&1 || {
    echo "DOCKER-USER chain missing — is Docker running?" >&2; exit 1; }
  remove
  local i p
  iptables -N "$CHAIN"; ip6tables -N "$CHAIN"

  iptables -A "$CHAIN" -m conntrack ! --ctstate NEW,INVALID -j RETURN
  for i in "${UPLINKS[@]}"; do
    for p in $TAILNET_ONLY_PORTS; do
      iptables -A "$CHAIN" -i "$i" -p tcp -m conntrack --ctorigdstport "$p" -j DROP
      ip6tables -A "$CHAIN" -i "$i" -p tcp --dport "$p" -j DROP
    done
    iptables -A "$CHAIN" -i "$i" -s "$LAN_V4" -j RETURN
    iptables -A "$CHAIN" -i "$i" -p udp --dport "$TAILSCALE_UDP" -j RETURN
    iptables -A "$CHAIN" -i "$i" -p udp --sport 67 --dport 68 -j RETURN
    iptables -A "$CHAIN" -i "$i" -p igmp -j RETURN
    iptables -A "$CHAIN" -i "$i" -j DROP
  done
  iptables -A "$CHAIN" -i "$VPN_IF" -j DROP

  ip6tables -A "$CHAIN" -m conntrack ! --ctstate NEW,INVALID -j RETURN
  # Neighbour discovery and router advertisements: IPv6 stops without these.
  ip6tables -A "$CHAIN" -p ipv6-icmp -j RETURN
  for i in "${UPLINKS[@]}"; do
    ip6tables -A "$CHAIN" -i "$i" -s fe80::/10 -j RETURN
    ip6tables -A "$CHAIN" -i "$i" -s fc00::/7 -j RETURN
    # The delegated prefix is dynamic, so read it at apply time.
    for p in $(ip -6 route show dev "$i" | awk '$1 ~ /^2[0-9a-f]*:.*\/64$/ {print $1}' | sort -u); do
      ip6tables -A "$CHAIN" -i "$i" -s "$p" -j RETURN
    done
    ip6tables -A "$CHAIN" -i "$i" -p udp --dport "$TAILSCALE_UDP" -j RETURN
    ip6tables -A "$CHAIN" -i "$i" -j DROP
  done
  ip6tables -A "$CHAIN" -i "$VPN_IF" -j DROP

  iptables -I INPUT -j "$CHAIN"
  iptables -I DOCKER-USER -j "$CHAIN"
  ip6tables -I INPUT -j "$CHAIN"
  ip6tables -I FORWARD -j "$CHAIN"
  echo "applied: ${UPLINKS[*]} accept new connections from $LAN_V4 and the local IPv6 prefixes; $VPN_IF accepts none"
}

status() {
  iptables -S "$CHAIN" 2>/dev/null || echo "ipv4: none"
  ip6tables -S "$CHAIN" 2>/dev/null || echo "ipv6: none"
}

case "${1:-apply}" in
  apply) apply ;;
  remove) remove; echo removed ;;
  status) status ;;
  *) echo "usage: $0 [apply|remove|status]" >&2; exit 2 ;;
esac
