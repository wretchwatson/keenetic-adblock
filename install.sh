#!/bin/sh
# Keenetic AdBlock - tek komutla kurulum/guncelleme
# Kullanim: curl -fsSL https://raw.githubusercontent.com/wretchwatson/keenetic-adblock/main/install.sh | sh
# Guvenli alternatif: once indir, gozden gecir, sonra calistir.

REPO_RAW="https://raw.githubusercontent.com/wretchwatson/keenetic-adblock/main"
TARGET="/opt/etc"
STAMP=$(date +%Y%m%d%H%M%S)
TMP_FILES=""

cleanup() {
    for f in $TMP_FILES; do rm -f "$f"; done
}
trap cleanup EXIT HUP INT TERM

echo "=== Keenetic AdBlock Installer ==="

[ -d "$TARGET" ] || { echo "[!] Entware (/opt) bulunamadi. once Entware kur."; exit 1; }
[ -f /opt/etc/opkg.conf ] || { echo "[!] opkg bulunamadi."; exit 1; }

# Guvenlik: Keenetic resolver (127.0.0.1:53) ayakta mi?
hex_53=$(printf '%04X' 53)
port53=0
for f in /proc/net/udp /proc/net/tcp; do grep -q ":$hex_53 " "$f" 2>/dev/null && port53=1; done
[ "$port53" -eq 1 ] || { echo "[!] 53. portta resolver yok. DoH/DoT ayarlarini kontrol et."; exit 1; }

# 1053 kontrolu: bos olmali YA DA bizim dnsmasq dinliyor olmali (guncelleme modu)
# (5353 mDNS ile cakisir, biz 1053 kullaniyoruz)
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

# cron daemonunu baslat (watchdog icin sart)
for s in /opt/etc/init.d/*cron*; do [ -x "$s" ] && "$s" start >/dev/null 2>&1; done

# Kod dosyalari: her zaman guncelle, eskisini yedekle
for f in adblock.sh adblock_watchdog.sh adblock_manager.sh; do
    echo "[i] Indiriliyor: $f"
    tmp=$(mktemp /tmp/keenetic-adblock.XXXXXX) || { echo "[!] mktemp basarisiz."; exit 1; }
    TMP_FILES="$TMP_FILES $tmp"
    curl -fsSL --retry 2 "$REPO_RAW/$f" -o "$tmp" || { echo "[!] $f indirilemedi."; exit 1; }
    [ -s "$tmp" ] || { echo "[!] $f bos indirildi."; exit 1; }
    head -1 "$tmp" | grep -q '^#!/bin/sh' || { echo "[!] $f gecerli bir script degil."; exit 1; }
    if [ -f "$TARGET/$f" ]; then
        cp -f "$TARGET/$f" "$TARGET/$f.bak_$STAMP" 2>/dev/null || echo "[!] Yedek alinamadi: $f"
    fi
    mv -f "$tmp" "$TARGET/$f" || { echo "[!] $f yerlestirilemedi."; exit 1; }
done

# Kullanici tarafindan duzenlenebilen dosyalar: sadece yoksa olustur
for f in adblock_custom adblock_critical_whitelist; do
    if [ ! -f "$TARGET/$f" ]; then
        echo "[i] Olusturuluyor: $f"
        tmp=$(mktemp /tmp/keenetic-adblock.XXXXXX) || exit 1
        TMP_FILES="$TMP_FILES $tmp"
        curl -fsSL --retry 2 "$REPO_RAW/$f" -o "$tmp" || { echo "[!] $f indirilemedi."; exit 1; }
        [ -s "$tmp" ] || { echo "[!] $f bos indirildi."; exit 1; }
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
