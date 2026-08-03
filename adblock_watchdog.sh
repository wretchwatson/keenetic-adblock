#!/bin/sh

# Dnsmasq Firewall Watchdog (persistence)
# ---------------------------------------
# Keenetic resets firewall rules on reboot. This script re-adds:
#   1. INPUT ACCEPT so LAN clients can reach our dnsmasq on 5353
#   2. NAT REDIRECT for client DNS (port 53) -> our dnsmasq (5353)
# IPv6 rules are added too when ip6tables is available.
# Run every minute via cron:  */1 * * * * root /opt/etc/adblock_watchdog.sh
#
# Safety: if nothing listens on 5353 (adblock.sh not run yet), we skip,
# otherwise the redirect would kill DNS for every client.

LAN_IF="br0"
DNSMASQ_PORT="5353"
CLIENT_DNS_PORT="53"

logger_t() { logger -t "AdBlock" "$@"; }

port_listening() {
    hex=$(printf '%04X' "$1")
    for f in /proc/net/udp /proc/net/udp6; do
        grep -q ":$hex " "$f" 2>/dev/null && return 0
    done
    return 1
}

if ! port_listening "$DNSMASQ_PORT"; then
    logger_t "Port 5353 not listening yet - skipping (run adblock.sh first)."
    exit 0
fi

# --- 1. INPUT: let LAN clients reach dnsmasq on 5353 ---
RULE_UDP="-i $LAN_IF -p udp --dport $DNSMASQ_PORT -j ACCEPT"
RULE_TCP="-i $LAN_IF -p tcp --dport $DNSMASQ_PORT -j ACCEPT"

iptables -C INPUT $RULE_UDP 2>/dev/null \
    || { iptables -I INPUT 1 $RULE_UDP && logger_t "Restored INPUT UDP 5353."; }

iptables -C INPUT $RULE_TCP 2>/dev/null \
    || { iptables -I INPUT 1 $RULE_TCP && logger_t "Restored INPUT TCP 5353."; }

# --- 2. NAT: redirect client DNS (53) to our dnsmasq (5353) ---
RULE_UDP="-i $LAN_IF -p udp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"
RULE_TCP="-i $LAN_IF -p tcp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"

iptables -t nat -C PREROUTING $RULE_UDP 2>/dev/null \
    || { iptables -t nat -I PREROUTING 1 $RULE_UDP && logger_t "Restored UDP 53->5353 redirect."; }

iptables -t nat -C PREROUTING $RULE_TCP 2>/dev/null \
    || { iptables -t nat -I PREROUTING 1 $RULE_TCP && logger_t "Restored TCP 53->5353 redirect."; }

# --- 3. IPv6 equivalents (best effort; skipped if ip6tables unavailable) ---
if command -v ip6tables >/dev/null 2>&1; then
    RULE_UDP="-i $LAN_IF -p udp --dport $DNSMASQ_PORT -j ACCEPT"
    RULE_TCP="-i $LAN_IF -p tcp --dport $DNSMASQ_PORT -j ACCEPT"

    ip6tables -C INPUT $RULE_UDP 2>/dev/null \
        || { ip6tables -I INPUT 1 $RULE_UDP && logger_t "Restored INPUT UDP6 5353."; }
    ip6tables -C INPUT $RULE_TCP 2>/dev/null \
        || { ip6tables -I INPUT 1 $RULE_TCP && logger_t "Restored INPUT TCP6 5353."; }

    RULE_UDP="-i $LAN_IF -p udp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"
    RULE_TCP="-i $LAN_IF -p tcp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"

    ip6tables -t nat -C PREROUTING $RULE_UDP 2>/dev/null \
        || { ip6tables -t nat -I PREROUTING 1 $RULE_UDP && logger_t "Restored UDP6 53->5353 redirect."; }
    ip6tables -t nat -C PREROUTING $RULE_TCP 2>/dev/null \
        || { ip6tables -t nat -I PREROUTING 1 $RULE_TCP && logger_t "Restored TCP6 53->5353 redirect."; }
fi

exit 0