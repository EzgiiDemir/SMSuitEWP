# Yeni Erken Uyarı Kategorileri — Backend Talepleri (09.07.2026)

> Bu belge `TALEP_LISTESI.md`'deki eski `/api/ewp/*` sisteminden **bağımsızdır**
> — o sistem hiç deploy edilmedi ve aktif kullanımda değil. Aşağıdaki her
> madde, ŞU AN ÇALIŞAN native `/api/Notifications` + ek rapor mimarisine
> (aynı desene) eklenecek YENİ kategoriler için talep/taslak niteliğindedir.
> Her madde **bağımsız** — istediğiniz sırada, istediğiniz kadarını ele
> alabilirsiniz ("ayrı ayrı eklenecek" talimatına uygun).

## 0) Bugün canlı test edilirken bulunanlar (09.07.2026, gerçek istekler)

Kullanıcı "Açık Sayım Belgeleri / Çek Takibi / Yavaş Hareket Eden Stok /
Ödenmemiş Evraklar verileri gözükmüyor" bildirdi. Canlı sunucuya
(`192.168.128.153:1525`, test hesabı 999) doğrudan istek atılarak kök neden
arandı. Sonuç: **3'ü istemci hatasıydı (düzeltildi), 1'i gerçek sunucu
hatası (backend aksiyonu gerekiyor).**

### 0.1 İstemci hataları — DÜZELTİLDİ, backend aksiyonu GEREKMİYOR

Kök neden: `cheque-report`, `product-aging-report`, `Vouchers/report`
uçlarının tarih parametreleri (`basTarih`/`bitisTarih` veya
`startDate`/`endDate`) swagger'da **zorunlu işaretli değil**, ama boş
gönderildiğinde sunucu **HTTP 400** döndürüyor — `minProfitMargin`'de daha
önce görülen sorunun birebir aynısı. İstemci, kullanıcı henüz tarih
seçmediyse bu parametreleri hiç göndermiyordu → her zaman 400 → ekranda
"veri yok" gibi görünüyordu.

Canlı doğrulama:
```
GET /api/SalesAnalysis/cheque-report            (tarihsiz) → 400 "The basTarih field is required."
GET /api/Vouchers/report?isPaymentDone=false    (tarihsiz) → 400 "Başlangıç ve bitiş tarihleri gerekli"
GET /api/SalesAnalysis/product-aging-report     (tarihsiz) → 200 ama HER ZAMAN []
```

Ayrıca `cheque-report` yanıtının sanılanın aksine düz dizi DEĞİL, sarmalanmış
olduğu bulundu:
```json
{"rows": [...], "summary": {"toplamAdet": 0, "toplamTutar": 0.0, "durumToplam": {}}}
```

**Yapılan düzeltme (istemci tarafı, bu commit'te):**
- Bu 3 rapor artık HER ZAMAN makul bir varsayılan tarih aralığı gönderiyor
  (kullanıcı seçmediyse); Diğer Raporlar ekranına tarih aralığı seçici
  eklendi.
- `cheque-report`'un `rows` sarmalayıcısı artık doğru açılıyor.
- Sunucudan dönen gerçek hata metni (ör. "'usp_GetVouchers' saklı yordamı
  bulunamadı") artık kullanıcıya olduğu gibi gösteriliyor — önceden
  anlamsız bir "sunucu beklenmeyen yanıt döndü" mesajıyla gizleniyordu.

Açık Sayım Belgeleri (`/api/InventoryCounts/open-documents`) zaten
çalışıyordu — test edilen firmalarda şu an gerçekten AÇIK sayım belgesi
yok, bu bir hata değil.

### 0.2 Sunucu hatası — BACKEND AKSİYONU GEREKİYOR

`GET /api/Vouchers/report`, firma **9 (SMSUIT_DAU)** ve firma **7
(VOLTECH)** veritabanlarında şu hatayı veriyor:

```
HTTP 400: Hata oluştu: 'usp_GetVouchers' saklı yordamı bulunamadı.
```

Sadece firma **4 (SMMOBILE)**'da çalışıyor ve gerçek veri döndürüyor (38
ödenmemiş evrak, doğrulandı).

**Talep:** `usp_GetVouchers` saklı yordamının DAU ve VOLTECH firma
veritabanlarına da eklenmesi/deploy edilmesi gerekiyor.

Tekrar test için: `GET /api/Vouchers/report?startDate=2025-01-01T00:00:00&endDate=2026-12-31T00:00:00&isPaymentDone=false` + header `X-FirmCode: 9`.

### 0.3 YENİ BULGU (09.07.2026, ikinci tur) — Açık Sayım Belgeleri VE Çek Takibi UYGULAMADAN KALDIRILDI

Kullanıcı SMMOBILE'da "Açık Sayım Belgeleri" ve "Çek Takibi"nin hâlâ boş
göründüğünü bildirdi. Bu sefer API'ye değil, doğrudan SQL Server'a
(`192.168.128.214`, `GIGABYTE2015_v150_DB`) bağlanılıp KÖK VERİ incelendi:

**Açık Sayım Belgeleri — muhtemel gerçek hata (backend'e açık talep):**
`dbo.InventoryCount` tablosunda **14 satır `Status=0` (açık) VE
`Deleted=0`** (silinmemiş) — yani gerçekten açık sayım kaydı VAR (en
yeniden: `Id=6944`, `DocumentNo='raf2'`, `CountDate=2026-03-30`). Ama
`GET /api/InventoryCounts/open-documents` (daha önceki turda) boş dizi
döndürmüştü. **Bu tutarsızlık henüz API üzerinden yeniden doğrulanamadı**
— bu oturumda API sunucusuna (`192.168.128.153:1525`) erişim geçici
olarak kesildi (bağlantı zaman aşımına uğruyor, SQL Server'a erişim ise
sorunsuz devam ediyor — muhtemelen ayrı bir ağ/sunucu sorunu). **Talep:**
`open-documents` ucunun `Status=0 AND Deleted=0` olan satırları neden
döndürmediği incelenmeli — olası nedenler: yanlış Status/Deleted
yorumlama, depo/firma filtresi hatası, veya tarih aralığı varsayılanı bu
kayıtları (Şubat-Mart 2026) dışarıda bırakıyor olabilir.

**Çek Takibi — bu bir hata değil:** `dbo.CHEQUE_CARD`'da 2607 satır var
ama **en son vade tarihi (`DUE_DATE`) 2021-07-15** — yani bu test
firmasında 2021'den beri hiç güncel vadeli çek girilmemiş. Rapor "şu an
vadesi olan/yaklaşan çek" mantığıyla çalıştığı için boş dönmesi DOĞRU ve
BEKLENEN bir sonuç.

**Kullanıcı kararı (09.07.2026):** Her iki kategori de kullanıcı
talimatıyla uygulamadan TAMAMEN KALDIRILDI — biri gerçek ama şu an
doğrulanamayan bir sunucu hatası, diğeri bu firmada anlamlı veri
içermediği için. Backend `open-documents` sorununu çözerse ve/veya güncel
çek verisi girilirse, ikisi de aynı desenle (`ExtraReportType`,
`ExtraReportsScreen`) kolayca geri eklenebilir — kod arşivde değil, sadece
enum'dan çıkarıldı (bkz. `git log` / önceki commit'ler).

---

### 0.4 YENİ BULGU (09.07.2026, üçüncü tur) — Bildirimler neden sadece 4 kategoride var?

Kullanıcı haklı bir soru sordu: Düşük Stok / Maliyet Altı Satış / Düşük
Kâr Marjı / Vadesi Geçmiş Cari için hem Ayarlar'da eşik hem gerçek cihaz
bildirimi var — diğer kategoriler (Sayım Farkı, Yavaş Hareket Eden Stok,
Ödenmemiş Evraklar) için neden yok? Kök nedeni bulmak için SQL Server'daki
Hangfire veritabanına (`SM_HANGFIRE`, aynı sunucu `192.168.128.214`)
bakıldı:

```sql
SELECT [Key], Field, Value FROM HangFire.[Hash]
WHERE [Key] LIKE 'recurring-job%';
```

Sonuç: sistemde **tek bir** recurring job var —

| Alan | Değer |
|---|---|
| Key | `recurring-job:notification-check` |
| Cron | `0 * * * *` (saatte bir) |
| Job.Type | `SmMobileApi.Jobs.NotificationCheckJob, SmMobileApi` |
| Job.Method | `RunAsync` |
| Son çalışma | 2026-07-09 11:14 UTC |

Yani bildirim üretimi **tamamen bu tek Hangfire job'ının C# kodunda**
gerçekleşiyor — genel/parametrik bir "her tip için kontrol et" mekanizması
DEĞİL, muhtemelen içeride 4 ayrı, elle yazılmış kontrol var (düşük stok,
maliyet altı, düşük marj, vadesi geçmiş). `NotificationSettings` API'si
teknik olarak herhangi bir `notificationType` (int) kabul ediyor
(swagger'da tip enum'a kilitli değil) — yani veritabanı/API tarafında bir
kısıt yok, eksik olan `NotificationCheckJob.RunAsync` içindeki kontrol
mantığı.

**İstemci tarafında bunun bir çözümü YOKTUR** — bu yüzden bir önceki
turda denenen "yerel cihaz bildirimi" (NewCategoryPoller) mekanizması
kullanıcı talimatıyla TAMAMEN KALDIRILDI (workaround, gerçek çözüm değil).

**Talep:** `SmMobileApi.Jobs.NotificationCheckJob.RunAsync` metoduna,
mevcut 4 kontrolle AYNI desende (NotificationSettings'ten eşik okuma →
kontrol et → `/api/Notifications` tablosuna yaz) şu kategoriler için de
kontrol eklenmesi:

| Kategori | Veri kaynağı (zaten API'de var, doğrulandı) | Önerilen notificationType (boş int) |
|---|---|---|
| Sayım Farkı | `GET /api/InventoryCounts/WithDifferences` | 5 |
| Yavaş Hareket Eden Stok | `GET /api/SalesAnalysis/product-aging-report` | 6 |
| Ödenmemiş Evraklar | `GET /api/Vouchers/report?isPaymentDone=false` (§0.2'deki `usp_GetVouchers` hatası önce çözülmeli) | 7 |
| Cari Limit Aşıldı | `CURRENT_CARD_VIEW` (BAKİYE > KREDİ_LİMİTİ) — bkz. `sql_referans/06_yeni_kategoriler_taslak.sql`'deki `EWP_CariLimitAsildi` | 8 |

Bu eklenirse istemci tarafında SADECE `NativeNotificationType` enum'ına 4
yeni değer eklemek yeterli olur — mevcut Sistem Bildirimleri listesi,
Ayarlar ekranı ve bildirim altyapısı hiçbir değişiklik gerektirmeden
otomatik olarak bu kategorileri de gösterir (zaten generic/parametrik
yazılmış).

---

## 1) Talep edilen 6 kategori — durum özeti

> **09.07.2026 güncellemesi:** Kullanıcının talimatıyla, aşağıdaki SQL
> mantığı artık taslak/çıkarım DEĞİL — SMMOBILE'ın gerçek veritabanına
> (`192.168.128.214`, `GIGABYTE2015_v150_DB`) doğrudan bağlanılıp
> `EWP_ManuelFiyatDegisikligi`, `EWP_YuksekIskonto`, `EWP_CariLimitAsildi`,
> `EWP_FisIptali`, `EWP_MinMaxStok` prosedürleri **oluşturuldu ve gerçek
> veriyle çalıştırılarak doğrulandı** (bkz.
> `sql_referans/06_yeni_kategoriler_taslak.sql`). Kalan tek eksik: bu
> SQL'i saran bir API endpoint'i — aşağıdaki "Aksiyon" sütunu buna göre
> güncellendi.

| # | Kategori | Durum | Aksiyon |
|---|---|---|---|
| 1 | Manuel fiyat değişikliği | SQL yazıldı+test edildi (`EWP_ManuelFiyatDegisikligi`) | API endpoint'i sarmalı — §3 |
| 2 | Yüksek iskonto / yetkisiz indirim | SQL yazıldı+test edildi (`EWP_YuksekIskonto`) | API endpoint'i sarmalı — §4 |
| 3 | Cari limit aşıldı | **İstemci tarafında eklendi — backend gerekmedi** (ayrıca `EWP_CariLimitAsildi` de mevcut, isteğe bağlı) | Yok |
| 4 | Fiş iptali / satır silme / iade anormalliği | SQL yazıldı+test edildi (`EWP_FisIptali`) | API endpoint'i sarmalı — §4 |
| 5 | Sayım farkı / stok farkı | **Zaten çalışıyor** ("Sayım Farkı" kategorisi) | Yok |
| 6 | Minimum / maximum stok | **Zaten çalışıyor** (Düşük Stok bildirimi + Stok Kartları'ndaki Maks. Stok kontrolü); ayrıca `EWP_MinMaxStok` de mevcut | Yok |

### 2) Cari Limit Aşıldı — ek bilgi (aksiyon gerekmiyor)

`/api/CurrentCards`'tan zaten gelen `balance`/`creditLimit` alanlarından
istemci tarafında hesaplanıyordu (`balance > creditLimit`) — Cari
Kartlar'daki "Limit Aşan" filtresiyle aynı mantık. Dashboard'da ayrı bir
kategori kartı olarak eklendi, tüm cariler taranıp sayılıyor. Bu,
`overdueAccounts` (vadesi geçmiş cariler) kategorisinden **farklı bir
şey** — o vade bazlı, bu bakiye/limit bazlı.

---

## 3) Manuel Fiyat Değişikliği — SQL hazır, sadece API endpoint'i eksik

**Ne tespit eder:** Bir satış satırında GERÇEKTEN uygulanan birim fiyat
(`STK_LIST.UNIT_PRICE`), ürünün kayıtlı katalog fiyatından
(`STK_CARD.SELLING_PRICE1/2/3`) belirli bir yüzdenin üzerinde sapmışsa.

**Önemli bulgular (09.07.2026, gerçek veriyle doğrulandı):**
- `STK_LIST` TÜM belge tiplerini içerir (depo transferi, alış, sipariş,
  üretim, vb.) — sadece satış belgeleri (`DOCUMENT_TYPE IN (1,7,9,10,11)`)
  dahil edilmeli. Bu filtre olmadan yanlış pozitifler üretilir.
- Bir satırın hangi katalog fiyatına (SELLING_PRICE1/2/3) karşılık
  geldiği, `STK_LIST.CURRENCY_CODE`'un `STK_CARD.SELLING_PRICE{1,2,3}_CURRENCY_CODE`
  ile eşleştiği fiyat sütunudur — kur eşleştirmesi olmadan yapılan kıyas
  yanlış sonuç verir (ör. TL fiyatı EUR fiyatıyla kıyaslanır).

**Durum:** `EWP_ManuelFiyatDegisikligi` prosedürü bu mantıkla yazıldı ve
SMMOBILE'da gerçek veriyle test edildi — doğru, anlamlı sonuçlar
döndürüyor (ör. bir belgede %3450 sapma tespit etti — TSC ALPHA 3RB
barkod yazıcı, muhtemelen manuel giriş hatası ya da gerçek yetkisiz fiyat
değişikliği). Tam SQL: `sql_referans/06_yeni_kategoriler_taslak.sql`.

**Kalan talep:** Bu prosedürü saran bir API endpoint'i:
```
GET /api/SalesAnalysis/manual-price-changes?startDate=...&endDate=...&tolerancePercent=10
```
(veya prosedürü doğrudan çağıran herhangi bir mekanizma — endpoint şekli
backend'in tercihine bağlı, önemli olan SQL mantığının doğru olması.)

---

## 4) Yüksek İskonto + Fiş İptali/Satır Silme — SQL hazır, sadece API endpoint'i eksik

**Durum (09.07.2026, SMMOBILE'da gerçek veriyle test edildi):**
- **Yüksek İskonto:** `EWP_YuksekIskonto` prosedürü, satış belgelerindeki
  (`STK_LIST.DOCUMENT_TYPE IN (1,7,9,10,11)`) EVRAK SATIRI seviyesinde
  kontrol yapıyor (ürün/STK_CARD seviyesinde DEĞİL — bu yüzden STK_CARD'a
  JOIN yok). 09.07.2026 inceleme geri bildirimi üzerine DÖRT ayrı indirim
  alanı da kontrol ediliyor — `DISCOUNT_PERCENTAGE` (İndirim 1),
  `DISCOUNT_PERCENTAGE2` (İndirim 2), `CURRENT_DISCOUNT_PERC` (Cari
  İndirimi), `ALT_DISCOUNT_PERC` (Alt Discount) — herhangi biri eşiği
  (`@MaxDiscount`, örn. %10) aşarsa satır listeye giriyor. İlk sürüm
  sadece İndirim 1'i kontrol ediyordu — canlı veride bunun gerçek satırları
  kaçırdığı doğrulandı (ör. "MOB-0021": İndirim1=0, İndirim2=0, Cari
  İndirimi=%15 — eski sorguda hiç görünmüyordu). `FREE=1` (kampanya/
  ücretsiz işaretli) satırlar hariç tutuluyor.
- **Fiş İptali / Satır Silme:** `EWP_FisIptali` prosedürü,
  `VOUCHER.CANCELED=1` olan belgeleri `UPDATER` + gün bazında gruplayıp
  eşiği (`@MaxCancelsPerDay`, örn. 3) aşanları listeliyor. **Not:**
  `UPDATER`'ın "kim iptal etti" mi yoksa "kim son güncelledi" mi olduğu
  kesin doğrulanmadı — SMMOBILE test verisinde sadece 1 iptal kaydı vardı,
  davranışı gözlemlemeye yetmedi; gerçek kullanımda teyit edilmeli.

Tam SQL: `sql_referans/06_yeni_kategoriler_taslak.sql`.

**Kalan talep:** Bu iki prosedürü saran API endpoint'leri (veya tek bir
endpoint'te ikisi birden, parametreyle seçilebilir) — endpoint şekli
backend'in tercihine bağlı.

**Ek bilgi (API üzerinden alternatif, istenirse):** `Voucher` şeması API'de
zaten `canceled`, `totalDiscount`, `altDiscountPerc`, `personnelCode`,
`updater` alanlarını taşıyor (`GET /api/Vouchers` ile canlıda doğrulandı)
— ama bu ham uç ne tarih filtresi ne sayfalama destekliyor (firma 9'da
zaman aşımına uğradı), `GET /api/Vouchers/report` ise (tarih filtreli,
çalışan uç) bu alanları döndürmüyor. Yukarıdaki SQL çözümü bu API
sınırlamasını by-pass ediyor — SQL Server'a doğrudan erişimi olan bir
arka plan servisi/job için uygundur.

---

## Genel not

Yukarıdakilerin hepsi bağımsız taleplerdir, hiçbiri diğerine bağımlı
değil. Hiçbiri mevcut çalışan sistemi etkilemiyor — reddedilirse/ertelenirse
istemci tarafı olduğu gibi çalışmaya devam eder.
