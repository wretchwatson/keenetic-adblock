#!/bin/sh
# Firewall persistence - Zapret2 uyumlu
# LAN DNS (53) -> dnsmasq (1053) REDIRECT + INPUT ACCEPT
# Her dakika cron ile calisir.

LAN_IF="br0"
DNSMASQ_PORT="1053"
CLIENT_DNS_PORT="53"

logger_t() { logger -t "AdBlock" "$@"; }

port_listening() {
    hex=$(printf '%04X' "$1")
    for f in /proc/net/udp /proc/net/udp6; do
        grep -q ":$hex " "$f" 2>/dev/null && return 0
    done
    return 1
}

RULE_IN_UDP="-i $LAN_IF -p udp --dport $DNSMASQ_PORT -j ACCEPT"
RULE_IN_TCP="-i $LAN_IF -p tcp --dport $DNSMASQ_PORT -j ACCEPT"
RULE_NAT_UDP="-i $LAN_IF -p udp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"
RULE_NAT_TCP="-i $LAN_IF -p tcp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"

remove_rules() {
    iptables -D INPUT $RULE_IN_UDP 2>/dev/null
    iptables -D INPUT $RULE_IN_TCP 2>/dev/null
    iptables -t nat -D PREROUTING $RULE_NAT_UDP 2>/dev/null
    iptables -t nat -D PREROUTING $RULE_NAT_TCP 2>/dev/null
    if command -v ip6tables >/dev/null 2>&1; then
        ip6tables -D INPUT $RULE_IN_UDP 2>/dev/null
        ip6tables -D INPUT $RULE_IN_TCP 2>/dev/null
        ip6tables -t nat -D PREROUTING $RULE_NAT_UDP 2>/dev/null
        ip6tables -t nat -D PREROUTING $RULE_NAT_TCP 2>/dev/null
    fi
}

DOWN_STATE="/tmp/adblock_dnsmasq_down_count"

if ! port_listening "$DNSMASQ_PORT"; then
    # Restart aninda cron tetiklenirse kural silinmesin: 3 ardisik kontrol (≈3 dk) bekle
    n=0
    [ -f "$DOWN_STATE" ] && read -r n < "$DOWN_STATE" 2>/dev/null || n=0
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    n=$((n + 1))
    echo "$n" > "$DOWN_STATE"
    if [ "$n" -ge 3 ] && iptables -t nat -C PREROUTING $RULE_NAT_UDP 2>/dev/null; then
        remove_rules
        logger_t "dnsmasq 3 dakikadir kapali - firewall kurallari kaldirildi."
    fi
    exit 0
fi
rm -f "$DOWN_STATE"

iptables -C INPUT $RULE_IN_UDP 2>/dev/null || { iptables -I INPUT 1 $RULE_IN_UDP && logger_t "INPUT UDP $DNSMASQ_PORT eklendi."; }
iptables -C INPUT $RULE_IN_TCP 2>/dev/null || { iptables -I INPUT 1 $RULE_IN_TCP && logger_t "INPUT TCP $DNSMASQ_PORT eklendi."; }
iptables -t nat -C PREROUTING $RULE_NAT_UDP 2>/dev/null || { iptables -t nat -I PREROUTING 1 $RULE_NAT_UDP && logger_t "DNS UDP 53->$DNSMASQ_PORT redirect eklendi."; }
iptables -t nat -C PREROUTING $RULE_NAT_TCP 2>/dev/null || { iptables -t nat -I PREROUTING 1 $RULE_NAT_TCP && logger_t "DNS TCP 53->$DNSMASQ_PORT redirect eklendi."; }

if command -v ip6tables >/dev/null 2>&1; then
    ip6tables -C INPUT $RULE_IN_UDP 2>/dev/null || { ip6tables -I INPUT 1 $RULE_IN_UDP && logger_t "INPUT UDP6 eklendi."; }
    ip6tables -C INPUT $RULE_IN_TCP 2>/dev/null || { ip6tables -I INPUT 1 $RULE_IN_TCP && logger_t "INPUT TCP6 eklendi."; }
    ip6tables -t nat -C PREROUTING $RULE_NAT_UDP 2>/dev/null || { ip6tables -t nat -I PREROUTING 1 $RULE_NAT_UDP && logger_t "DNS UDP6 redirect eklendi."; }
    ip6tables -t nat -C PREROUTING $RULE_NAT_TCP 2>/dev/null || { ip6tables -t nat -I PREROUTING 1 $RULE_NAT_TCP && logger_t "DNS TCP6 redirect eklendi."; }
fi
exit 0
