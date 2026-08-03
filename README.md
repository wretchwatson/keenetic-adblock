# Keenetic (Entware) için Adblock Kurulum Rehberi (Final)

Bu rehber, Keenetic KN-2011 cihazınızda `dnsmasq` kullanarak hafif ve etkili bir reklam engelleme sistemi kurmanızı sağlar. **Zapret ve DoH (Güvenli DNS)** ayarlarınızı korur.

## 1. Çalışma Mantığı
Sistem iki ana parçadan oluşur:
1.  **`adblock.sh`**: Reklam listelerini indirir, `dnsmasq` servisini ayarlar (Port 5353) ve yeniden başlatır.
2.  **`adblock_watchdog.sh`**: Güvenlik duvarı (Firewall) kurallarını kontrol eder. Eğer silinmişse (modem kapanıp açılınca), kuralları geri yükler ve trafiğin akmasını sağlar.

## 2. Kurulum Adımları

### A. Gerekli Paketleri Yükleyin

İlk olarak router'ınıza SSH ile bağlanıp gerekli paketleri yükleyin:

```sh
opkg update
opkg install dnsmasq-full curl cron
```

### B. Betikleri Yükleyin

Aşağıdaki dosyaları router'ınıza kopyalayın ve izinlerini verin:

1.  **`/opt/etc/adblock.sh`** (Liste güncelleyici)
2.  **`/opt/etc/adblock_watchdog.sh`** (Bekçi / Firewall kuralı)

İzinleri verin:
```sh
chmod +x /opt/etc/adblock.sh
chmod +x /opt/etc/adblock_watchdog.sh
```

### C. Otomasyonu (Cron) Kurun

Sistemin kalıcı olması için Watchdog'un her dakika çalışması gerekir.
`nano /opt/etc/crontab` dosyasını açın ve şu satırı ekleyin:

```
*/1 * * * * root /opt/etc/adblock_watchdog.sh
```

Ayrıca listenin her gece güncellenmesi için şu satırı ekleyin (İsteğe bağlı):

```
0 4 * * * root /opt/etc/adblock.sh
```

### D. İlk Çalıştırma

Sistemi devreye almak için sırasıyla şunları yapın:

1.  **Ayarları Uygula:**
    ```sh
    /opt/etc/adblock.sh
    ```
    *(Bu komut dnsmasq'ı 5353 portuna alır, listeyi indirir ve DoH/Zapret uyumlu ayarları yapar).*

2.  **Erişimi Aç:**
    ```sh
    /opt/etc/adblock_watchdog.sh
    ```
    *(Bu komut 5353 portuna erişim izni verir ve yönlendirmeyi başlatır. İnternetiniz geri gelir).*

## 3. Doğrulama

Her şeyin doğru çalıştığını anlamak için:

*   **Dnsmasq:** `netstat -lntp | grep 5353` (Çıktı vermeli)
*   **Firewall (IPv4):** `iptables -L INPUT -n | grep 5353` (ACCEPT) ve `iptables -t nat -L PREROUTING -n | grep 5353` (REDIRECT)
*   **Firewall (IPv6):** `ip6tables -L INPUT -n | grep 5353` ve `ip6tables -t nat -L PREROUTING -n | grep 5353`
*   **Whitelist:** `/opt/etc/adblock_whitelist` dosyasında her satıra bir alan adı yazın (`#` ile yorum eklenebilir). Engellenmez.

> **IPv6 Notu:** Modeminizde IPv6 açıksa Watchdog, `ip6tables` kurallarını da otomatik ekler; aksi halde IPv6 isteklerin engelleme dışı kalır. `ip6tables` yüklü değilse o bölüm sessizce atlanır.

## 4. Zapret ve DoH Hakkında Önemli Not
`adblock.sh` dosyası, gelen temiz istekleri **`127.0.0.1`** adresine yönlendirir. Bu sayede Keenetic üzerinde çalışan **Zapret** ve **DoH** sisteminiz bypass edilmez, aynen çalışmaya devam eder.

## 5. Güvenlik / Koruma Davranışı
*   `adblock.sh`, `127.0.0.1:53` de dinleyen bir çözümleyici (Keenetic DoH) yoksa **çalışmayı durdurur** ve DNS'inizi uçurmaktan kaçınır.
*   Liste yalnızca indirme **başarılı ve geçerli** ise değiştirilir; indirme hatası olursa eski liste korunur.
*   Watchdog, `5353` portunda dinleyen yoksa yönlendirme kurallarını **eklemez** (aksi halde tüm DNS'i bozabilirdi).
*   Watchdog her dakika (cron) çalışır ve reboot sonrası silinen firewall kurallarını otomatik geri yükler.
