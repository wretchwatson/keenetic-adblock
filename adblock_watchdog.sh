#!/bin/sh
# Firewall persistence - Zapret2 uyumlu
# LAN DNS (53) -> dnsmasq (1053) REDIRECT + INPUT ACCEPT
# Her dakika cron ile calisir.

LAN_IF="br0"
DNSMASQ_PORT="1053"
CLIENT_DNS_PORT="53"

logger_t() { logger -t "AdBlock" "$@"; }

# Lock: cron ve elle calistirma ayni anda kosup kurallari ciftlemesin.
# flock yoksa mkdir atomik kilit olarak kullanilir (sahip PID ile stale tespiti).
LOCKDIR="/tmp/adblock_watchdog.lock"
LOCK_HELD=0
release_lock() {
    # Sadece kendi kilidimizi birakiyoruz (pid dosyasi eslesiyorsa)
    if [ "$LOCK_HELD" = 1 ] && [ "$(cat "$LOCKDIR/pid" 2>/dev/null)" = "$$" ]; then
        rm -rf "$LOCKDIR"
    fi
    LOCK_HELD=0
}
acquire_lock() {
    if mkdir "$LOCKDIR" 2>/dev/null; then
        echo $$ > "$LOCKDIR/pid"
        LOCK_HELD=1
        return 0
    fi
    if [ -f "$LOCKDIR/pid" ]; then
        oldpid=$(cat "$LOCKDIR/pid" 2>/dev/null)
        case "$oldpid" in ''|*[!0-9]*) oldpid="" ;; esac
        if [ -n "$oldpid" ] && ! kill -0 "$oldpid" 2>/dev/null; then
            rm -rf "$LOCKDIR"
            if mkdir "$LOCKDIR" 2>/dev/null; then
                echo $$ > "$LOCKDIR/pid"
                LOCK_HELD=1
                return 0
            fi
        fi
    fi
    return 1
}
trap release_lock EXIT HUP INT TERM
if ! acquire_lock; then
    logger_t "Baska watchdog calisiyor (lock), bu calisma atlandi."
    exit 0
fi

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

# iptables -S ciktisindaki satirlar (kopya kural sayimi icin, -m modulu dahil)
RULE_S_IN_UDP="-A INPUT -i $LAN_IF -p udp -m udp --dport $DNSMASQ_PORT -j ACCEPT"
RULE_S_IN_TCP="-A INPUT -i $LAN_IF -p tcp -m tcp --dport $DNSMASQ_PORT -j ACCEPT"
RULE_S_NAT_UDP="-A PREROUTING -i $LAN_IF -p udp -m udp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"
RULE_S_NAT_TCP="-A PREROUTING -i $LAN_IF -p tcp -m tcp --dport $CLIENT_DNS_PORT -j REDIRECT --to-ports $DNSMASQ_PORT"

# Ayni kural birden fazla varsa tekil kalana kadar fazlaliklari sil.
# $1=arac $2=tablo(""=filter) $3=chain $4=-S satiri $5=kural spec'i (split bilerek)
prune_dupes() {
    _tool=$1; _tab=$2; _chain=$3; _sline=$4; _spec=$5
    while :; do
        if [ -n "$_tab" ]; then
            _n=$("$_tool" -t nat -S "$_chain" 2>/dev/null | grep -cFx -- "$_sline")
            [ "$_n" -gt 1 ] || break
            "$_tool" -t nat -D "$_chain" $_spec 2>/dev/null || break
        else
            _n=$("$_tool" -S "$_chain" 2>/dev/null | grep -cFx -- "$_sline")
            [ "$_n" -gt 1 ] || break
            "$_tool" -D "$_chain" $_spec 2>/dev/null || break
        fi
    done
}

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
RESTART_TRIED="/tmp/adblock_dnsmasq_restart_tried"
INIT_SCRIPT="/opt/etc/init.d/S56dnsmasq"
MAIN_CONF="/opt/etc/dnsmasq.conf"
BLOCK_FILE="/opt/etc/dnsmasq.d/adblock.conf"
BACKUP_FILE="$BLOCK_FILE.bak"

if ! port_listening "$DNSMASQ_PORT"; then
    # Restart aninda cron tetiklenirse kural silinmesin: 3 ardisik kontrol (≈3 dk) bekle
    n=0
    [ -f "$DOWN_STATE" ] && read -r n < "$DOWN_STATE" 2>/dev/null || n=0
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    n=$((n + 1))
    echo "$n" > "$DOWN_STATE"
    if [ "$n" -eq 1 ] && [ ! -f "$RESTART_TRIED" ]; then
        # Once 10sn bekle: baska bir restart'in (adblock.sh) parse asamasi olabilir
        _i=0
        while [ "$_i" -lt 10 ] && ! port_listening "$DNSMASQ_PORT"; do
            sleep 1
            _i=$((_i + 1))
        done
        if ! port_listening "$DNSMASQ_PORT"; then
            # Down epizodu basina tek restart denemesi. Config bozuksa once yedegi geri yukle.
            : > "$RESTART_TRIED"
            logger_t "dnsmasq $DNSMASQ_PORT dinlemiyor, restart deneniyor (kontrol $n/3)..."
            if [ -x /opt/sbin/dnsmasq ] && ! /opt/sbin/dnsmasq --test -C "$MAIN_CONF" >/dev/null 2>&1 && [ -f "$BACKUP_FILE" ]; then
                logger_t "dnsmasq config testi basarisiz, yedek liste geri yukleniyor: $BACKUP_FILE"
                cp -f "$BACKUP_FILE" "$BLOCK_FILE" 2>/dev/null
            fi
            [ -x "$INIT_SCRIPT" ] && "$INIT_SCRIPT" restart >/dev/null 2>&1
            _i=0
            while [ "$_i" -lt 10 ] && ! port_listening "$DNSMASQ_PORT"; do
                sleep 1
                _i=$((_i + 1))
            done
            if port_listening "$DNSMASQ_PORT"; then
                logger_t "dnsmasq restart ile geri geldi."
                rm -f "$DOWN_STATE" "$RESTART_TRIED"
                # Asagidaki kural saglama bolumune devam et
            else
                logger_t "dnsmasq restart sonrasi hala kapali."
                exit 0
            fi
        else
            logger_t "dnsmasq kendiliginden geri geldi, restart gerekmedi."
            rm -f "$DOWN_STATE" "$RESTART_TRIED"
        fi
    else
        if [ "$n" -ge 3 ] && iptables -t nat -C PREROUTING $RULE_NAT_UDP 2>/dev/null; then
            remove_rules
            logger_t "dnsmasq 3 dakikadir kapali - firewall kurallari kaldirildi."
        fi
        exit 0
    fi
fi
rm -f "$DOWN_STATE" "$RESTART_TRIED"

prune_dupes iptables "" INPUT "$RULE_S_IN_UDP" "$RULE_IN_UDP"
prune_dupes iptables "" INPUT "$RULE_S_IN_TCP" "$RULE_IN_TCP"
prune_dupes iptables nat PREROUTING "$RULE_S_NAT_UDP" "$RULE_NAT_UDP"
prune_dupes iptables nat PREROUTING "$RULE_S_NAT_TCP" "$RULE_NAT_TCP"

iptables -C INPUT $RULE_IN_UDP 2>/dev/null || { iptables -I INPUT 1 $RULE_IN_UDP && logger_t "INPUT UDP $DNSMASQ_PORT eklendi."; }
iptables -C INPUT $RULE_IN_TCP 2>/dev/null || { iptables -I INPUT 1 $RULE_IN_TCP && logger_t "INPUT TCP $DNSMASQ_PORT eklendi."; }
iptables -t nat -C PREROUTING $RULE_NAT_UDP 2>/dev/null || { iptables -t nat -I PREROUTING 1 $RULE_NAT_UDP && logger_t "DNS UDP 53->$DNSMASQ_PORT redirect eklendi."; }
iptables -t nat -C PREROUTING $RULE_NAT_TCP 2>/dev/null || { iptables -t nat -I PREROUTING 1 $RULE_NAT_TCP && logger_t "DNS TCP 53->$DNSMASQ_PORT redirect eklendi."; }

if command -v ip6tables >/dev/null 2>&1; then
    prune_dupes ip6tables "" INPUT "$RULE_S_IN_UDP" "$RULE_IN_UDP"
    prune_dupes ip6tables "" INPUT "$RULE_S_IN_TCP" "$RULE_IN_TCP"
    prune_dupes ip6tables nat PREROUTING "$RULE_S_NAT_UDP" "$RULE_NAT_UDP"
    prune_dupes ip6tables nat PREROUTING "$RULE_S_NAT_TCP" "$RULE_NAT_TCP"
    ip6tables -C INPUT $RULE_IN_UDP 2>/dev/null || { ip6tables -I INPUT 1 $RULE_IN_UDP && logger_t "INPUT UDP6 eklendi."; }
    ip6tables -C INPUT $RULE_IN_TCP 2>/dev/null || { ip6tables -I INPUT 1 $RULE_IN_TCP && logger_t "INPUT TCP6 eklendi."; }
    ip6tables -t nat -C PREROUTING $RULE_NAT_UDP 2>/dev/null || { ip6tables -t nat -I PREROUTING 1 $RULE_NAT_UDP && logger_t "DNS UDP6 redirect eklendi."; }
    ip6tables -t nat -C PREROUTING $RULE_NAT_TCP 2>/dev/null || { ip6tables -t nat -I PREROUTING 1 $RULE_NAT_TCP && logger_t "DNS TCP6 redirect eklendi."; }
fi
exit 0
