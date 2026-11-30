# Keenetic AdBlock (Entware + dnsmasq)

Keenetic router'larda **DoH/DoT ve Zapret2 ile uyumlu**, hafif DNS tabanlı reklam/tracker engelleme.

## Çalışma mantığı

```
LAN client ──DNS :53──> [iptables REDIRECT] ──> dnsmasq :1053
                                                   │
                                     engelli ───────┴───────> NXDOMAIN (local=/)
                                     temiz    ───────────────> 127.0.0.1:53
                                                                  │
                                                       Keenetic DoH/DoT ──> WAN
                                                                  ↑
                                                          Zapret2 burada
```

- Hagezi **Multi PRO** bloklistesi (dnsmasq `local=/` formatı)
- Port **1053** (5353 mDNS ile çakışmaz)
- Upstream **127.0.0.1:53** → Keenetic çözümleyici → DoH/DoT
- Watchdog her dakika firewall kurallarını geri yükler (reboot sonrası); dnsmasq kapalıysa kuralları kaldırır
- Blokliste indirilirken doğrulanır (en az 1000 satır, en az bir `address=`/`local=` satırı, HTML reddi); CDN başarısız olursa `raw.githubusercontent.com` yedeğine geçilir
- Geçici dosyalar `mktemp` ile oluşturulur ve çıkışta temizlenir

## Tek komutla kurulum / güncelleme

```sh
curl -fsSL https://cdn.jsdelivr.net/gh/wretchwatson/keenetic-adblock@main/install.sh | sh
```

**Daha güvenli alternatif** (indir, gözden geçir, sonra çalıştır):

```sh
curl -fsSL https://cdn.jsdelivr.net/gh/wretchwatson/keenetic-adblock@main/install.sh -o /tmp/install.sh
less /tmp/install.sh
sh /tmp/install.sh
```

Not: Bazı ağlarda `raw.githubusercontent.com` yeni sürümü gecikmeli servis edebilir. Installer ve menü **jsdelivr → github.com/raw → raw.githubusercontent** sırasıyla birden fazla kaynak dener ve her dosyayı içerik imzasıyla doğrular; böylece eski sürüm yanlışlıkla kurulmaz.

Installer şunları yapar:
1. Entware/opkg kontrolü
2. `dnsmasq-full`, `curl`, `ca-certificates`, `cron` kurulumu
3. 53'te resolver ve 1053'ün boş olduğu kontrolü
4. Dosyaları indirir, eskilerini `.bak_<timestamp>` olarak yedekler
5. Cron satırlarını **idempotent** ekler
6. İlk listeyi indirip dnsmasq'ı başlatır, firewall kurallarını uygular

## Menülü yönetim

```sh
/opt/etc/adblock_manager.sh
```

```
1) Kur / Guncelle (GitHub'dan)
2) Kaldir
3) Durum goster
4) Whitelist duzenle
5) Listeyi simdi guncelle
6) Firewall kurallarini uygula
7) Ozel blok listesini duzenle
0) Cikis
```

## Whitelist

```sh
# kullanıcı whitelist'i (korunur, güncellemelerde silinmez)
vi /opt/etc/adblock_whitelist
# kritik domain'ler (sunucu/altyapı) ayrı dosyada
vi /opt/etc/adblock_critical_whitelist
```

Her satıra bir domain. `#` ile yorum. `*.example.com` veya `.example.com` yazarsanız `example.com` ve **tüm alt domainleri** beyaz listeye alınır. Sonrasında menüden **5**'i seç veya:

```sh
/opt/etc/adblock.sh
```

## Özel blok listesi

Hagezi PRO'da bulunmayan kök domain'leri engellemek için:

```sh
vi /opt/etc/adblock_custom
# örnek:
# doubleclick.net
# googleadservices.com
```

Sonrasında menüden **5)** veya `/opt/etc/adblock.sh` ile listeyi yenile.
Bu dosya güncellemelerde **korunur** (üzerine yazılmaz). Whitelist girdileri bu dosyaya da uygulanır.

## Doğrulama

```sh
netstat -lntp | grep 1053
iptables -t nat -L PREROUTING -n | grep 1053
iptables -L INPUT -n | grep 1053
nslookup doubleclick.net 192.168.1.1   # NXDOMAIN olmalı
nslookup example.com 192.168.1.1        # çözülmeli
```

## Kaldırma

Menüden **2)** veya:

```sh
sh /opt/etc/adblock_manager.sh   # -> 2) Kaldir
```

Kullanıcı whitelist'i korunur.

## Uyumluluk

- Keenetic OS 5.x / 4.x (Entware `/opt`)
- Keenetic DNS over TLS / DNS over HTTPS proxy (**zorunlu**, korunmalı)
- Zapret2 (DPI bypass WAN'da çalışır, DNS zincirine karışmaz)
- mDNS servisi açık olabilir — 1053 kullandığımız için çakışmaz

## Kaynak / Lisans

- Orijinal proje: [wretchwatson/keenetic-adblock](https://github.com/wretchwatson/keenetic-adblock)
- Blokliste: [hagezi/dns-blocklists](https://github.com/hagezi/dns-blocklists) (GPL-3.0)

Bu proje GPL-3.0 ile lisanslıdır.
