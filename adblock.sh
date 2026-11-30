#!/bin/sh
# Keenetic/Entware adblock - Hagezi Multi PRO (dnsmasq format)
# Uyumlu: Keenetic DoT/DoH (127.0.0.1:53 ndnproxy) + Zapret2
# Port 1053 (5353 mDNS ile cakismaz)

BLOCKLIST_URL="https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/dnsmasq/pro.txt"
BLOCKLIST_FALLBACK="https://raw.githubusercontent.com/hagezi/dns-blocklists/main/dnsmasq/pro.txt"
DNSMASQ_CONF_DIR="/opt/etc/dnsmasq.d"
DNSMASQ_BLOCK_FILE="$DNSMASQ_CONF_DIR/adblock.conf"
WHITELIST_FILE="/opt/etc/adblock_whitelist"
CRITICAL_FILE="/opt/etc/adblock_critical_whitelist"
CUSTOM_FILE="/opt/etc/adblock_custom"
MAIN_CONF="/opt/etc/dnsmasq.conf"
INIT_SCRIPT="/opt/etc/init.d/S56dnsmasq"
UPSTREAM="127.0.0.1#53"
DNSMASQ_PORT="1053"
MIN_LINES=1000

TMP_LIST=""
TMP_WLIST=""
TMP_WREGEX=""
TMP_CUSTOM=""
cleanup() {
    [ -n "$TMP_LIST" ] && rm -f "$TMP_LIST" "$TMP_LIST.final"
    [ -n "$TMP_WLIST" ] && rm -f "$TMP_WLIST"
    [ -n "$TMP_WREGEX" ] && rm -f "$TMP_WREGEX"
    [ -n "$TMP_CUSTOM" ] && rm -f "$TMP_CUSTOM" "$TMP_CUSTOM.final"
}
trap cleanup EXIT HUP INT TERM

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

mkdir -p "$DNSMASQ_CONF_DIR" || { echo "[!] $DNSMASQ_CONF_DIR olusturulamadi."; exit 1; }
if ! grep -q "^conf-dir=$DNSMASQ_CONF_DIR" "$MAIN_CONF" 2>/dev/null; then
    echo "" >> "$MAIN_CONF"
    echo "conf-dir=$DNSMASQ_CONF_DIR" >> "$MAIN_CONF" || { echo "[!] dnsmasq.conf yazilamadi."; exit 1; }
fi

cat > "$DNSMASQ_CONF_DIR/port.conf" <<EOF || { echo "[!] port.conf yazilamadi."; exit 1; }
port=$DNSMASQ_PORT
server=$UPSTREAM
no-resolv
no-poll
EOF

TMP_LIST=$(mktemp /tmp/adblock_list.XXXXXX) || { echo "[!] mktemp basarisiz."; exit 1; }
TMP_WLIST=$(mktemp /tmp/adblock_wlist.XXXXXX) || exit 1
TMP_WREGEX=$(mktemp /tmp/adblock_wregex.XXXXXX) || exit 1

echo "[i] Blokliste indiriliyor: $BLOCKLIST_URL"
if ! curl -fsSL --retry 2 --connect-timeout 15 "$BLOCKLIST_URL" -o "$TMP_LIST"; then
    echo "[i] CDN basarisiz, yedek kaynak deneniyor: $BLOCKLIST_FALLBACK"
    if ! curl -fsSL --retry 2 --connect-timeout 15 "$BLOCKLIST_FALLBACK" -o "$TMP_LIST"; then
        echo "[!] Indirme basarisiz, eski liste korunuyor."
        exit 1
    fi
fi

validate_list() {
    [ -s "$1" ] || { echo "[!] Liste bos, eski liste korunuyor."; return 1; }
    grep -qi '<html' "$1" && { echo "[!] Liste HTML donmus, eski liste korunuyor."; return 1; }
    n=$(wc -l < "$1")
    [ "$n" -ge "$MIN_LINES" ] || { echo "[!] Liste cok kisa ($n satir), eski liste korunuyor."; return 1; }
    grep -qE '^address=/' "$1" || { echo "[!] address= satiri yok, eski liste korunuyor."; return 1; }
    grep -qE '^local=/' "$1" || { echo "[!] local= satiri yok, eski liste korunuyor."; return 1; }
    return 0
}
validate_list "$TMP_LIST" || exit 1

# Whitelist: *.domain / .domain girdileri domaini ve alt domainlerini kapsar
add_whitelist() {
    domain="$1"
    case "$domain" in
        '*.'*) base=${domain#'*.'}; wildcard=1 ;;
        .*)    base=${domain#.};    wildcard=1 ;;
        *)     base=$domain;        wildcard=0 ;;
    esac
    [ -n "$base" ] || return 0
    printf 'address=/%s/\n' "$base" >> "$TMP_WLIST"
    printf 'local=/%s/\n' "$base" >> "$TMP_WLIST"
    if [ "$wildcard" -eq 1 ]; then
        esc=$(printf '%s' "$base" | sed 's/\./\\./g')
        printf '^(address|local)=/([^/]+\\.)?%s/$\n' "$esc" >> "$TMP_WREGEX"
    fi
}

for f in "$CRITICAL_FILE" "$WHITELIST_FILE"; do
    if [ -s "$f" ]; then
        sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
            -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$f" |
        while IFS= read -r domain; do
            [ -n "$domain" ] && add_whitelist "$domain"
        done
    fi
done

if [ -s "$TMP_WLIST" ]; then
    echo "[i] Whitelist uygulaniyor ($(grep -c . "$TMP_WLIST") satir)"
    grep -Fvxf "$TMP_WLIST" "$TMP_LIST" > "$TMP_LIST.final" || true
    mv -f "$TMP_LIST.final" "$TMP_LIST"
fi
if [ -s "$TMP_WREGEX" ]; then
    grep -Evf "$TMP_WREGEX" "$TMP_LIST" > "$TMP_LIST.final" || true
    mv -f "$TMP_LIST.final" "$TMP_LIST"
fi
[ -s "$TMP_LIST" ] || { echo "[!] Whitelist sonrasi liste bos, eski liste korunuyor."; exit 1; }

# Ozel blok listesi: Hagezi'de olmayan ama engellemek istedigin kok domainler
if [ -s "$CUSTOM_FILE" ]; then
    TMP_CUSTOM=$(mktemp /tmp/adblock_custom.XXXXXX) || exit 1
    sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
        -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$CUSTOM_FILE" |
    while IFS= read -r domain; do
        [ -n "$domain" ] && { printf 'local=/%s/\n' "$domain"; printf 'address=/%s/\n' "$domain"; }
    done > "$TMP_CUSTOM"
    if [ -s "$TMP_WLIST" ]; then
        grep -Fvxf "$TMP_WLIST" "$TMP_CUSTOM" > "$TMP_CUSTOM.final" || true
        mv -f "$TMP_CUSTOM.final" "$TMP_CUSTOM"
    fi
    if [ -s "$TMP_WREGEX" ]; then
        grep -Evf "$TMP_WREGEX" "$TMP_CUSTOM" > "$TMP_CUSTOM.final" || true
        mv -f "$TMP_CUSTOM.final" "$TMP_CUSTOM"
    fi
    if [ -s "$TMP_CUSTOM" ]; then
        echo "[i] Ozel blok ekleniyor ($(grep -c . "$TMP_CUSTOM") satir)"
        echo "" >> "$TMP_LIST"
        cat "$TMP_CUSTOM" >> "$TMP_LIST"
    fi
fi

if [ -f "$DNSMASQ_BLOCK_FILE" ] && cmp -s "$DNSMASQ_BLOCK_FILE" "$TMP_LIST"; then
    echo "[i] Liste degismedi, restart gerek yok."
else
    mv -f "$TMP_LIST" "$DNSMASQ_BLOCK_FILE" || { echo "[!] Liste yazilamadi."; exit 1; }
    echo "[i] Liste guncellendi, dnsmasq yeniden baslatiliyor..."
    if [ -x "$INIT_SCRIPT" ]; then
        "$INIT_SCRIPT" restart
    else
        killall -HUP dnsmasq 2>/dev/null || echo "[!] dnsmasq yeniden yuklenemedi."
    fi
fi
echo "[OK] Adblock guncelleme tamamlandi."
