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
LAN_IF="br0"
MIN_LINES=1000

BACKUP_FILE="$DNSMASQ_BLOCK_FILE.bak"
TMP_LIST=""
TMP_WLIST=""
TMP_WREGEX=""
TMP_CUSTOM=""
TMP_TESTCONF=""
cleanup() {
    [ -n "$TMP_LIST" ] && rm -f "$TMP_LIST" "$TMP_LIST.final"
    [ -n "$TMP_WLIST" ] && rm -f "$TMP_WLIST"
    [ -n "$TMP_WREGEX" ] && rm -f "$TMP_WREGEX"
    [ -n "$TMP_CUSTOM" ] && rm -f "$TMP_CUSTOM" "$TMP_CUSTOM.final"
    [ -n "$TMP_TESTCONF" ] && rm -f "$TMP_TESTCONF"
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
interface=$LAN_IF
bind-interfaces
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
    if ! grep -qE '^(address|local)=/' "$1"; then
        echo "[!] address=/local= satiri yok, eski liste korunuyor."
        return 1
    fi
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
    case "$base" in
        .*|*..*|*-|*.)
            echo "[!] Gecersiz whitelist kaydi atlandi: $domain" >&2; return 0 ;;
    esac
    case "$base" in
        *[!a-z0-9._-]*)
            echo "[!] Gecersiz whitelist kaydi atlandi: $domain" >&2; return 0 ;;
    esac
    printf 'address=/%s/\n' "$base" >> "$TMP_WLIST"
    printf 'local=/%s/\n' "$base" >> "$TMP_WLIST"
    if [ "$wildcard" -eq 1 ]; then
        esc=$(printf '%s' "$base" | sed 's/\./\\./g')
        # * isaretleri: kok domain + her seviyeden alt domain (a.b.c.domain dahil)
        printf '^(address|local)=/([^/]+\\.)*%s/$\n' "$esc" >> "$TMP_WREGEX"
    fi
}

for f in "$CRITICAL_FILE" "$WHITELIST_FILE"; do
    if [ -s "$f" ]; then
        sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
            -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$f" |
        while IFS= read -r domain; do
            domain=$(printf '%s' "$domain" | tr '[:upper:]' '[:lower:]')
            domain=${domain%.}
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
grep -qE '^(address|local)=/' "$TMP_LIST" || { echo "[!] Whitelist sonrasi gecerli blok satiri kalmadi, eski liste korunuyor."; exit 1; }

# Ozel blok listesi: Hagezi'de olmayan ama engellemek istedigin kok domainler
if [ -s "$CUSTOM_FILE" ]; then
    TMP_CUSTOM=$(mktemp /tmp/adblock_custom.XXXXXX) || exit 1
    sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
        -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$CUSTOM_FILE" |
    while IFS= read -r domain; do
        [ -n "$domain" ] || continue
        domain=$(printf '%s' "$domain" | tr '[:upper:]' '[:lower:]')
        domain=${domain%.}
        # local=/kok/ zaten alt domainleri kapsar; *. / . oneklerini kok forma indir
        case "$domain" in
            '*.'*) domain=${domain#'*.'} ;;
            .*)    domain=${domain#.} ;;
        esac
        case "$domain" in
            ''|.*|*..*|*-|*.) echo "[!] Gecersiz ozel blok kaydi atlandi: $domain" >&2; continue ;;
        esac
        case "$domain" in
            *[!a-z0-9._-]*) echo "[!] Gecersiz ozel blok kaydi atlandi: $domain" >&2; continue ;;
        esac
        printf 'local=/%s/\n' "$domain"
        printf 'address=/%s/\n' "$domain"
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

# Yeni listeyi kurulum oncesi dnsmasq'a dogrulattir (bozuk satir = dnsmasq hic acilmaz)
validate_dnsmasq_list() {
    _bin=$(command -v dnsmasq 2>/dev/null)
    [ -n "$_bin" ] || _bin="/opt/sbin/dnsmasq"
    [ -x "$_bin" ] || { echo "[!] dnsmasq binary bulunamadi, liste testi atlandi."; return 0; }
    TMP_TESTCONF=$(mktemp /tmp/adblock_testconf.XXXXXX) || return 1
    {
        echo "port=$DNSMASQ_PORT"
        echo "server=$UPSTREAM"
        echo "no-resolv"
        echo "no-poll"
        echo "conf-file=$1"
    } > "$TMP_TESTCONF" || return 1
    _out=$("$_bin" --test -C "$TMP_TESTCONF" 2>&1) && return 0
    echo "[!] Yeni liste dnsmasq testinden gecemedi, eski liste korunuyor:"
    printf '%s\n' "$_out" | head -3
    return 1
}

rollback_list() {
    echo "[!] Yeni liste calismadi, yedek geri yukleniyor..."
    if [ -f "$BACKUP_FILE" ] && cp -f "$BACKUP_FILE" "$DNSMASQ_BLOCK_FILE" 2>/dev/null; then
        if [ -x "$INIT_SCRIPT" ] && "$INIT_SCRIPT" restart >/dev/null 2>&1; then
            echo "[i] Eski liste ile dnsmasq yeniden baslatildi."
            return 0
        fi
    fi
    echo "[!] Geri yukleme basarisiz, manuel mudahale gerekli."
    return 1
}

if [ -f "$DNSMASQ_BLOCK_FILE" ] && cmp -s "$DNSMASQ_BLOCK_FILE" "$TMP_LIST"; then
    echo "[i] Liste degismedi, restart gerek yok."
else
    validate_dnsmasq_list "$TMP_LIST" || exit 1
    [ -f "$DNSMASQ_BLOCK_FILE" ] && cp -f "$DNSMASQ_BLOCK_FILE" "$BACKUP_FILE" 2>/dev/null
    mv -f "$TMP_LIST" "$DNSMASQ_BLOCK_FILE" || { echo "[!] Liste yazilamadi."; exit 1; }
    echo "[i] Liste guncellendi, dnsmasq yeniden baslatiliyor..."
    if [ -x "$INIT_SCRIPT" ]; then
        if ! "$INIT_SCRIPT" restart >/dev/null 2>&1; then
            rollback_list
            exit 1
        fi
        # dnsmasq buyuk listeyi parse ederken port birkac saniye gecisebilir: 15sn bekle
        _i=0
        while [ "$_i" -lt 15 ] && ! port_listening "$DNSMASQ_PORT"; do
            sleep 1
            _i=$((_i + 1))
        done
        if ! port_listening "$DNSMASQ_PORT"; then
            rollback_list
            exit 1
        fi
    else
        killall -HUP dnsmasq 2>/dev/null || echo "[!] dnsmasq yeniden yuklenemedi."
    fi
fi
echo "[OK] Adblock guncelleme tamamlandi."
