#!/bin/sh
# Keenetic AdBlock Manager - menülü yönetim
# Kaynak: https://github.com/wretchwatson/keenetic-adblock

REPO_RAW="https://raw.githubusercontent.com/wretchwatson/keenetic-adblock/main"
TARGET="/opt/etc"
CONF_DIR="/opt/etc/dnsmasq.d"
PORT="1053"
LAN_IF="br0"

hr() { echo "------------------------------------------------"; }

cmd_install() {
    echo "[i] Install.sh indiriliyor..."
    curl -fsSL --retry 2 "$REPO_RAW/install.sh" -o /tmp/keenetic-adblock-install.sh || return 1
    sh /tmp/keenetic-adblock-install.sh
}

cmd_update_now() {
    "$TARGET/adblock.sh"
}

cmd_apply_rules() {
    "$TARGET/adblock_watchdog.sh"
    echo "[OK] Firewall kurallari uygulandi."
}

cmd_status() {
    hr
    echo "Dnsmasq ($PORT):"
    netstat -lntp 2>/dev/null | grep ":$PORT " || echo "  CALISMIYOR"
    hr
    echo "NAT REDIRECT kurallari:"
    iptables -t nat -L PREROUTING -n 2>/dev/null | grep "$PORT" || echo "  YOK"
    hr
    echo "INPUT kurallari:"
    iptables -L INPUT -n 2>/dev/null | grep "$PORT" || echo "  YOK"
    hr
    echo "Blokliste:"
    if [ -f "$CONF_DIR/adblock.conf" ]; then
        echo "  $(wc -l < "$CONF_DIR/adblock.conf") satir"
        ls -l "$CONF_DIR/adblock.conf"
    else
        echo "  YOK"
    fi
    hr
    echo "Cron:"
    grep -E 'adblock(_watchdog)?\.sh' /opt/etc/crontab 2>/dev/null || echo "  YOK"
    hr
    echo "Whitelist: $(cat "$TARGET/adblock_whitelist" 2>/dev/null | grep -vc '^#' || echo 0) domain"
    echo "Ozel blok: $(cat "$TARGET/adblock_custom" 2>/dev/null | grep -vc '^#' || echo 0) domain"
}

cmd_whitelist() {
    [ -f "$TARGET/adblock_whitelist" ] || : > "$TARGET/adblock_whitelist"
    if command -v nano >/dev/null 2>&1; then
        nano "$TARGET/adblock_whitelist"
    else
        vi "$TARGET/adblock_whitelist"
    fi
    echo "[i] Degisiklikler icin '5) Listeyi simdi guncelle' secenegini kullan."
}

cmd_custom() {
    [ -f "$TARGET/adblock_custom" ] || : > "$TARGET/adblock_custom"
    if command -v nano >/dev/null 2>&1; then
        nano "$TARGET/adblock_custom"
    else
        vi "$TARGET/adblock_custom"
    fi
    echo "[i] Degisiklikler icin '5) Listeyi simdi guncelle' secenegini kullan."
}

cmd_uninstall() {
    echo "[!] Adblock kaldiriliyor..."
    if [ -f /opt/etc/crontab ]; then
        grep -v 'adblock_watchdog.sh' /opt/etc/crontab | grep -v 'root /opt/etc/adblock.sh' > /tmp/crontab.new
        mv -f /tmp/crontab.new /opt/etc/crontab
    fi
    iptables -t nat -D PREROUTING -i "$LAN_IF" -p udp --dport 53 -j REDIRECT --to-ports "$PORT" 2>/dev/null
    iptables -t nat -D PREROUTING -i "$LAN_IF" -p tcp --dport 53 -j REDIRECT --to-ports "$PORT" 2>/dev/null
    iptables -D INPUT -i "$LAN_IF" -p udp --dport "$PORT" -j ACCEPT 2>/dev/null
    iptables -D INPUT -i "$LAN_IF" -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null
    if command -v ip6tables >/dev/null 2>&1; then
        ip6tables -t nat -D PREROUTING -i "$LAN_IF" -p udp --dport 53 -j REDIRECT --to-ports "$PORT" 2>/dev/null
        ip6tables -t nat -D PREROUTING -i "$LAN_IF" -p tcp --dport 53 -j REDIRECT --to-ports "$PORT" 2>/dev/null
        ip6tables -D INPUT -i "$LAN_IF" -p udp --dport "$PORT" -j ACCEPT 2>/dev/null
        ip6tables -D INPUT -i "$LAN_IF" -p tcp --dport "$PORT" -j ACCEPT 2>/dev/null
    fi
    [ -f /opt/etc/dnsmasq.conf ] && sed -i "/^conf-dir=$CONF_DIR/d" /opt/etc/dnsmasq.conf
    rm -f "$TARGET/adblock.sh" "$TARGET/adblock_watchdog.sh" "$TARGET/adblock_manager.sh" \
          "$TARGET/adblock_critical_whitelist" "$CONF_DIR/adblock.conf" "$CONF_DIR/port.conf"
    if [ -x /opt/etc/init.d/S56dnsmasq ]; then
        /opt/etc/init.d/S56dnsmasq restart >/dev/null 2>&1
    fi
    echo "[OK] Kaldirildi. Kullanici whitelist'i ($TARGET/adblock_whitelist) korundu."
}

while true; do
    clear 2>/dev/null
    echo "==========================================="
    echo "   Keenetic AdBlock Manager  (port $PORT)"
    echo "==========================================="
    echo "  1) Kur / Guncelle (GitHub'dan)"
    echo "  2) Kaldir"
    echo "  3) Durum goster"
    echo "  4) Whitelist duzenle"
    echo "  5) Listeyi simdi guncelle"
    echo "  6) Firewall kurallarini uygula"
    echo "  7) Ozel blok listesini duzenle"
    echo "  0) Cikis"
    hr
    printf "Secim: "
    read c
    case "$c" in
        1) cmd_install ;;
        2) cmd_uninstall ;;
        3) cmd_status ;;
        4) cmd_whitelist ;;
        5) cmd_update_now ;;
        6) cmd_apply_rules ;;
        7) cmd_custom ;;
        0) exit 0 ;;
        *) echo "Gecersiz secim." ;;
    esac
    echo ""
    printf "Devam etmek icin Enter'a bas..."
    read dummy
done
