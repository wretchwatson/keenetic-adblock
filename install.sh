#!/bin/sh
# Keenetic AdBlock - tek komutla kurulum/guncelleme
# Kullanim: curl -fsSL https://cdn.jsdelivr.net/gh/wretchwatson/keenetic-adblock@main/install.sh | sh
# Guvenli alternatif: once indir, gozden gecir, sonra calistir.
# Birden fazla kaynak denenir; CDN'lerdeki gecikmeli cache sorununa karsi icerik imzasi kontrol edilir.

REPO_SOURCES="
https://cdn.jsdelivr.net/gh/wretchwatson/keenetic-adblock@main
https://github.com/wretchwatson/keenetic-adblock/raw/refs/heads/main
https://raw.githubusercontent.com/wretchwatson/keenetic-adblock/main
"
TARGET="/opt/etc"
STAMP=$(date +%Y%m%d%H%M%S)
TMP_FILES=""

cleanup() {
    for f in $TMP_FILES; do rm -f "$f"; done
}
trap cleanup EXIT HUP INT TERM

download_file() {
    file="$1"; marker="$2"; out="$3"; mode="$4"
    for base in $REPO_SOURCES; do
        curl -fsSL --retry 2 --connect-timeout 15 "$base/$file" -o "$out" 2>/dev/null || continue
        [ -s "$out" ] || continue
        if [ "$mode" = script ]; then
            head -1 "$out" | grep -q '^#!/bin/sh' || continue
        fi
        grep -Fq "$marker" "$out" || continue
        echo "[i]   kaynak: $base"
        return 0
    done
    return 1
}

echo "=== Keenetic AdBlock Installer ==="

[ -d "$TARGET" ] || { echo "[!] Entware (/opt) bulunamadi. once Entware kur."; exit 1; }
[ -f /opt/etc/opkg.conf ] || { echo "[!] opkg bulunamadi."; exit 1; }

# Guvenlik: Keenetic resolver (127.0.0.1:53) ayakta mi?
hex_53=$(printf '%04X' 53)
port53=0
for f in /proc/net/udp /proc/net/tcp; do grep -q ":$hex_53 " "$f" 2>/dev/null && port53=1; done
[ "$port53" -eq 1 ] || { echo "[!] 53. portta resolver yok. DoH/DoT ayarlarini kontrol et."; exit 1; }

# 1053 kontrolu: bos olmali YA DA bizim dnsmasq dinliyor olmali (guncelleme modu)
hex_1053=$(printf '%04X' 1053)
port1053=0
for f in /proc/net/udp /proc/net/tcp; do grep -q ":$hex_1053 " "$f" 2>/dev/null && port1053=1; done
if [ "$port1053" -eq 1 ]; then
    LISTEN1053=$( (netstat -lntp 2>/dev/null || ss -lntp 2>/dev/null) | grep ':1053 ' )
    if echo "$LISTEN1053" | grep -qi 'dnsmasq'; then
        echo "[i] 1053 zaten bizim dnsmasq tarafindan dinleniyor - guncelleme modu."
    else
        echo "[!] 1053. port baska bir surec tarafindan kullaniliyor. Port degistir."
        echo "$LISTEN1053"
        exit 1
    fi
fi

echo "[i] Paketler kontrol ediliyor..."
opkg update >/dev/null 2>&1
opkg install dnsmasq-full curl ca-certificates cron >/dev/null 2>&1 || echo "[!] Bazi paketler zaten kurulu olabilir."

for s in /opt/etc/init.d/*cron*; do [ -x "$s" ] && "$s" start >/dev/null 2>&1; done

# Kod dosyalari: her zaman guncelle, eskisini yedekle
for f in adblock.sh adblock_watchdog.sh adblock_manager.sh; do
    echo "[i] Indiriliyor: $f"
    case "$f" in
        adblock.sh)          marker='address=/local= satiri' ;;
        adblock_watchdog.sh) marker='remove_rules' ;;
        adblock_manager.sh)  marker='REPO_SOURCES' ;;
    esac
    tmp=$(mktemp /tmp/keenetic-adblock.XXXXXX) || { echo "[!] mktemp basarisiz."; exit 1; }
    TMP_FILES="$TMP_FILES $tmp"
    if ! download_file "$f" "$marker" "$tmp" script; then
        echo "[!] $f indirilemedi (tum kaynaklar denendi)."
        exit 1
    fi
    if [ -f "$TARGET/$f" ]; then
        cp -f "$TARGET/$f" "$TARGET/$f.bak_$STAMP" 2>/dev/null || echo "[!] Yedek alinamadi: $f"
    fi
    mv -f "$tmp" "$TARGET/$f" || { echo "[!] $f yerlestirilemedi."; exit 1; }
done

# Kullanici tarafindan duzenlenebilen dosyalar: sadece yoksa olustur
for f in adblock_custom adblock_critical_whitelist; do
    if [ ! -f "$TARGET/$f" ]; then
        echo "[i] Olusturuluyor: $f"
        case "$f" in
            adblock_custom)              marker='doubleclick.net' ;;
            adblock_critical_whitelist)  marker='api.telegram.org' ;;
        esac
        tmp=$(mktemp /tmp/keenetic-adblock.XXXXXX) || exit 1
        TMP_FILES="$TMP_FILES $tmp"
        if ! download_file "$f" "$marker" "$tmp" data; then
            echo "[!] $f indirilemedi."
            exit 1
        fi
        mv -f "$tmp" "$TARGET/$f" || { echo "[!] $f yerlestirilemedi."; exit 1; }
    else
        echo "[i] Korunuyor (uzerine yazilmadi): $f"
    fi
done

chmod +x "$TARGET/adblock.sh" "$TARGET/adblock_watchdog.sh" "$TARGET/adblock_manager.sh" || { echo "[!] chmod basarisiz."; exit 1; }
[ -f "$TARGET/adblock_whitelist" ] || : > "$TARGET/adblock_whitelist"

# Cron: idempotent
[ -f /opt/etc/crontab ] || : > /opt/etc/crontab
grep -q 'adblock_watchdog.sh' /opt/etc/crontab || echo '*/1 * * * * root /opt/etc/adblock_watchdog.sh' >> /opt/etc/crontab
grep -q 'root /opt/etc/adblock.sh' /opt/etc/crontab || echo '0 4 * * * root /opt/etc/adblock.sh' >> /opt/etc/crontab

echo "[i] Ilk liste indiriliyor ve dnsmasq baslatiliyor..."
"$TARGET/adblock.sh" || { echo "[!] adblock.sh calismadi."; exit 1; }
"$TARGET/adblock_watchdog.sh"

echo ""
echo "[OK] Kurulum tamamlandi."
echo "     Durum icin: /opt/etc/adblock_manager.sh"
echo "     veya: sh /opt/etc/adblock_manager.sh"
