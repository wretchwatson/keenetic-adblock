#!/bin/sh
# Keenetic/Entware adblock - Hagezi Multi PRO (dnsmasq format)
# Uyumlu: Keenetic DoT/DoH (127.0.0.1:53 ndnproxy) + Zapret2
# Port 1053 (5353 mDNS ile cakismaz)

BLOCKLIST_URL="https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/dnsmasq/pro.txt"
DNSMASQ_CONF_DIR="/opt/etc/dnsmasq.d"
DNSMASQ_BLOCK_FILE="$DNSMASQ_CONF_DIR/adblock.conf"
WHITELIST_FILE="/opt/etc/adblock_whitelist"
CRITICAL_FILE="/opt/etc/adblock_critical_whitelist"
CUSTOM_FILE="/opt/etc/adblock_custom"
MAIN_CONF="/opt/etc/dnsmasq.conf"
INIT_SCRIPT="/opt/etc/init.d/S56dnsmasq"
UPSTREAM="127.0.0.1#53"
DNSMASQ_PORT="1053"

port_listening() {
    hex=$(printf '%04X' "$1")
    for f in /proc/net/udp /proc/net/tcp /proc/net/udp6 /proc/net/tcp6; do
        grep -q ":$hex " "$f" 2>/dev/null && return 0
    done
    return 1
}

if ! port_listening 53; then
    echo "[!] 127.0.0.1:53 uzerinde cozumleyici yok. Keenetic DoH/DoT ayarlarini kontrol et. Cikiliyor."
    exit 1
fi

mkdir -p "$DNSMASQ_CONF_DIR"
if ! grep -q "^conf-dir=$DNSMASQ_CONF_DIR" "$MAIN_CONF" 2>/dev/null; then
    echo "" >> "$MAIN_CONF"
    echo "conf-dir=$DNSMASQ_CONF_DIR" >> "$MAIN_CONF"
fi

cat > "$DNSMASQ_CONF_DIR/port.conf" <<EOF
port=$DNSMASQ_PORT
server=$UPSTREAM
no-resolv
no-poll
EOF

echo "[i] Blokliste indiriliyor: $BLOCKLIST_URL"
if ! curl -fsSL "$BLOCKLIST_URL" -o /tmp/adblock_list.txt; then
    echo "[!] Indirme basarisiz, eski liste korunuyor."; exit 1
fi
if [ ! -s /tmp/adblock_list.txt ] || ! grep -qE "^(address|local)=/" /tmp/adblock_list.txt; then
    echo "[!] Liste gecersiz (ne address= ne local= satirlari var), eski liste korunuyor."
    rm -f /tmp/adblock_list.txt; exit 1
fi

WLIST_TMP="/tmp/adblock_wlist.$$"
: > "$WLIST_TMP"
for f in "$CRITICAL_FILE" "$WHITELIST_FILE"; do
    if [ -s "$f" ]; then
        sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
            -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$f" |
        while IFS= read -r domain; do
            [ -n "$domain" ] && { printf 'address=/%s/\n' "$domain"; printf 'local=/%s/\n' "$domain"; }
        done >> "$WLIST_TMP"
    fi
done
if [ -s "$WLIST_TMP" ]; then
    echo "[i] Whitelist uygulaniyor ($(wc -l < "$WLIST_TMP") satir)"
    grep -Fvxf "$WLIST_TMP" /tmp/adblock_list.txt > /tmp/adblock_list.final \
        && mv -f /tmp/adblock_list.final /tmp/adblock_list.txt
fi

# Ozel blok listesi: Hagezi'de olmayan ama engellemek istedigin kok domainler
if [ -s "$CUSTOM_FILE" ]; then
    CTMP="/tmp/adblock_custom.$$"
    : > "$CTMP"
    sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
        -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$CUSTOM_FILE" |
    while IFS= read -r domain; do
        [ -n "$domain" ] && { printf 'local=/%s/\n' "$domain"; printf 'address=/%s/\n' "$domain"; }
    done >> "$CTMP"
    if [ -s "$WLIST_TMP" ]; then
        grep -Fvxf "$WLIST_TMP" "$CTMP" > /tmp/adblock_custom.final \
            && mv -f /tmp/adblock_custom.final "$CTMP"
    fi
    if [ -s "$CTMP" ]; then
        echo "[i] Ozel blok ekleniyor ($(grep -c . "$CTMP") satir)"
        echo "" >> /tmp/adblock_list.txt
        cat "$CTMP" >> /tmp/adblock_list.txt
    fi
    rm -f "$CTMP"
fi
rm -f "$WLIST_TMP"

if [ -f "$DNSMASQ_BLOCK_FILE" ] && cmp -s "$DNSMASQ_BLOCK_FILE" /tmp/adblock_list.txt; then
    echo "[i] Liste degismedi, restart gerek yok."
    rm -f /tmp/adblock_list.txt
else
    mv -f /tmp/adblock_list.txt "$DNSMASQ_BLOCK_FILE"
    echo "[i] Liste guncellendi, dnsmasq yeniden baslatiliyor..."
    if [ -x "$INIT_SCRIPT" ]; then
        "$INIT_SCRIPT" restart
    else
        killall -HUP dnsmasq 2>/dev/null || echo "[!] dnsmasq yeniden yuklenemedi."
    fi
fi
echo "[OK] Adblock guncelleme tamamlandi."
