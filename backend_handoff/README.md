# EWP — Backend'e Eklenecekler

> **Bu klasör yeni bir sistem tasarımı DEĞİLDİR.** Sadece mevcut backend
> ekibine yönelik bir **ihtiyaç/talep listesidir**. İçindeki .cs/.sql
> dosyaları — özellikle `sql_referans/04_*`, `05_*` ve `api/EwpRoleResolver.cs`,
> `api/EwpFirmConnectionResolver.cs` — **taslak/örnek** niteliğindedir; hiçbiri
> production'a uygulanmamıştır, hiçbiri "karar verildi" anlamına gelmez.
> Uygulanıp uygulanmayacağına, aynen mi yoksa değiştirilerek mi
> kullanılacağına backend ekibi karar verir. Ayrıntılı gerekçeli talep listesi
> için: **[TALEP_LISTESI.md](TALEP_LISTESI.md)** (eski `/api/ewp/*` sistemi —
> deploy edilmedi, aktif değil). ŞU AN ÇALIŞAN native sistem için yeni
> kategori talepleri: **[YENI_KATEGORILER_09_07_2026.md](YENI_KATEGORILER_09_07_2026.md)**
> + taslak SQL prosedürleri: **[sql_referans/06_yeni_kategoriler_taslak.sql](sql_referans/06_yeni_kategoriler_taslak.sql)**.

```
backend_handoff/
├── api/              ← EwpWarningsController.cs, EwpThresholdsController.cs,
│                        EwpWarningLogRepository.cs, IEwpFirmConnectionResolver.cs
│                        = önceden onaylanmış taban (aşağıya bakın).
│                        EwpRoleResolver.cs, EwpFirmConnectionResolver.cs,
│                        EwpModels.cs/Controller'daki ek uçlar = YENİ TASLAK,
│                        onay bekliyor (TALEP_LISTESI.md).
├── sql_referans/      ← 03_* zaten kurulu (referans). 04_*, 05_* YENİ TASLAK,
│                        hiçbir DB'de (SMSUIT_TEST1 dışında) çalıştırılmadı.
├── swagger.json       ← Mevcut API dökümü (referans)
└── eski/              ← Kullanılmıyor, dikkate alınmasın
```

## Mimari

```
Flutter (mobil/masaüstü) → SM Mobile API → SQL Server
```

Mobil uygulama SQL Server'ı hiç görmez.

## Giriş (07.07.2026 — KARAR ALINDI)

Firma bazlı giriş: kullanıcı `GIGASOFT.dbo.USERS`'tan, firma
`GIGASOFT.dbo.FIRMS`'ten okunacak (SA/sa77125 ve GENIUS3/GENIUSOPEN
bağlantı modellerinin ikisinde de aynı mantık). Flutter tarafı bu karara
göre zaten `POST /api/Login`'i çağırıyor (bkz. altta).

**Çözülmemiş çelişki:** Bu oturumda salt-okunur şema doğrulamasında
`GIGASOFT.dbo.USERS` **0 satır** görülmüştü, gerçek kullanıcılar firma
bazlı veritabanlarında (ör. `SMSUIT_DAU.USERS`, 9 satır) bulunmuştu. Karar
GIGASOFT.USERS'ı işaret ediyor — bu ya (a) veri taşınacak/senkronize
edilecek, ya da (b) canlı `/api/Login` aslında farklı bir tabloyu/mantığı
kullanıyor. Bugün gerçek test hesabıyla (`999`/`100`) canlı doğrulama
denendi ama `/api/Login` kendisi 500 hatası verdi (bkz. `TALEP_LISTESI.md`
§8) — bu yüzden hangi tablonun fiilen kullanıldığı hâlâ doğrulanamadı.

**Ayrıca (yeni, bugün bulundu):** `/api/Login`'e atılan istek, sunucuda
geliştirici hata sayfası (stack trace + iç dosya yolları) döndürdü — bu
production'da kapalı olması gereken bir ayar. Detay: `TALEP_LISTESI.md` §8.

## Eklenmesi gerekenler

`api/` klasöründeki 4 dosya API projesine kopyalanır:

- `EwpWarningsController.cs`
- `EwpThresholdsController.cs`
- `EwpWarningLogRepository.cs`
- `IEwpFirmConnectionResolver.cs`

Sonra 2 bağlantı kurulmalı:

1. `IEwpFirmConnectionResolver` arayüzü, mevcut "X-FirmCode → doğru firma
   veritabanı" mantığına bağlanmalı (zaten var, örn. `EmpDashboard`
   içinde — sıfırdan yazmaya gerek yok).
2. `appsettings.json`'a paylaşılan ana veritabanı (`SMSUIT`) için
   `"SmSuitDb"` connection string'i eklenmeli (thresholds/warnings firma
   DB'sine gider, bu ayrı — sadece referans amaçlı tutuluyor, gerekmezse
   kaldırılabilir).

SQL tarafında yeni bir şey yazılmasına gerek yok — tablolar/prosedürler
zaten canlıda kurulu (bkz. `sql_referans/`, sadece bilgi amaçlı).

## Eklenecek endpoint'ler

| Endpoint | Firma bağlamı | Sardığı SQL |
|---|---|---|
| `GET /api/ewp/warnings` | Evet (X-FirmCode) | `EWP_GetActiveWarnings` |
| `POST /api/ewp/warnings/{id}/acknowledge` | Evet (X-FirmCode) | `EWP_AcknowledgeWarning` |
| `GET /api/ewp/thresholds` | Evet (X-FirmCode) | `EWP_THRESHOLDS` (SELECT) |
| `POST /api/ewp/thresholds` | Evet (X-FirmCode) | `EWP_UpdateThresholds` + `EWP_PeriodicRescan` |

Tam istek/yanıt şemaları: `api/EwpModels.cs` ve her controller dosyasının
içindeki yorumlar.

## ⚠️ Bu bölüm SÜPERSEDE EDİLDİ (07.07.2026, backend ekibinden gelen mesaj)

Backend ekibi kendi 4 prosedürünü ZATEN hazırlamış durumda —
aşağıdaki tablodaki karşılaştırma artık gerekli değil, backend ekibi kendi
prosedürlerini API'ye kendisi entegre edecek ve saatlik warning-log yazıcı
servisini kendisi kuracak ("sıfırdan sql yazmana gerek kalmadı, apiye ben
bunları entegre edeceğim"):

- `dbo.usp_GetLowStockProducts` (`@MinStokEsigi` — boşsa 0 altı)
- `dbo.usp_GetProductsBelowCost` (`@PriceIndex` 1/2/3 — kur eşleşmeli/dönüşümlü)
- `dbo.usp_GetProductsBelowProfitMargin` (`@PriceIndex`, `@MinProfitMargin` — **KDV hariç** hesaplanıyor, doğrulandı)
- `dbo.usp_GetOverdueCurrentAccounts` (`@CurrentCode` opsiyonel — `usp_CurrentDueCheck` mantığıyla, faturalaşmamış irsaliyeler hariç)

Bu 4 prosedür, muhtemelen daha önce entegre edilen **native `/api/Notifications`
sistemi**nin 4 kategorisiyle (lowStock/belowCost/belowProfitMargin/
overdueAccounts) aynı — yani bu iş zaten o API üzerinden kapsanıyor
olabilir. Fiyat grubu (price group) kontrolüne şu aşamada ihtiyaç
YOK (backend ekibi bunu net söyledi). Aşağıdaki eski tablo sadece geçmiş
bağlam için tutuluyor, artık aksiyon gerektirmiyor.

## 4 prosedür üzerine değerlendirme (ESKİ — yukarıya bakın)

| Prosedür | Karşılığı bizde | Not |
|---|---|---|
| `EWP_StokUyarisi` | `EWP_PeriodicRescan` + `TRG_EWP_STKLIST_INSERT`'in stok bölümü | Aynı tablo (`STOCK_DEPOT_QUANTITY`), aynı mantık. Fark yok. |
| `EWP_SatisFiyatMaliyetKarsilastirma` | `TRG_EWP_STKLIST_INSERT`'in LOSS_SALE/LOW_MARGIN bölümü | **Farklı şeyler kontrol ediyor:** bu prosedür KATALOG fiyatlarını (SELLING_PRICE1/2/3) maliyetle kıyaslıyor (fiyat kurulumu hatası), bizimki GERÇEK SATIŞLARI (STK_LIST) anlık kontrol ediyor (işlem anomalisi). İkisi birbirini tamamlar, biri diğerinin yerine geçmez — ikisi de faydalı. Fiyat grubu kısmı çıkarılınca kalanı sorunsuz. |
| `EWP_KarMarjiKontrolu` | `TRG_EWP_STKLIST_INSERT`'in LOW_MARGIN bölümü | Neredeyse birebir aynı mantık (aynı DOCUMENT_TYPE listesi: 1,7,9,10,11). Fark: bizimki gerçek zamanlı (trigger), bu bir rapor sorgusu (istendiğinde/periyodik çalışır). İkisi çakışmaz, ikisi de kalabilir. |
| `EWP_VadesiGecmisCariler` → `usp_CurrentDueCheck` | `TRG_EWP_CURRENT_TRANSACTION`'ın vade bölümü | `usp_CurrentDueCheck` daha isabetli: faturalaşmamış irsaliyeleri hariç tutuyor (VOUCHER tabanlı), bizimki bunu ayırt etmiyordu (CURRENT_TRANSACTION tabanlı, daha kaba). **Öneri:** bizim tetikleyicimizdeki vade kontrolünü `usp_CurrentDueCheck`'in mantığına göre güncelleyebiliriz — onay verilirse yaparım. |

**Not:** `usp_CurrentDueCheck` ve `EWP_VadesiGecmisCariler` sadece VADE
GEÇMİŞİ kontrol ediyor. Bizim tetikleyicimizde ayrıca **kredi limiti aşımı**
diye ayrı bir kontrol var (borç limitin üzerine çıktı mı, vadesi geçmiş
olsun olmasın) — bu iki ayrı konu, biri diğerinin yerine geçmiyor. Kredi
limiti kontrolü için ayrıca bir prosedür hazırlanacak mı, yoksa mevcut
kontrol yeterli mi, netleşmesi gerekiyor.

## KDV + kur dönüşümü — doğrulandı, önemli (07.07.2026)

Canlı şemada doğrulandı: `STK_CARD.SELLING_PRICE1/2/3_VAT_INCLUDED` ve
`SELLING_PRICE1/2/3_CURRENCY_CODE` alanları gerçekten var ve gerçek veride
kullanılıyor — SMSUIT_DAU'da **11.296 üründe** `VAT_INCLUDED=1` ve
`VAT_PERCENT>0`. Yani maliyet/fiyat karşılaştırması KDV hariç + kur
dönüşümlü yapılmazsa marj hesabı yanlış çıkar (VAT_PERCENT kadar şişer).

**Bu yüzden geçici olarak durdurduğum kontroller** (SQL Server'da, tüm
firma DB'lerinde deploy edildi):
- `TRG_EWP_STKLIST_INSERT` içindeki LOSS_SALE, LOW_MARGIN, MANUAL_PRICE_CHANGE
  bölümleri (`@PriceMarginChecksEnabled = 0` bayrağıyla) — stok, sayım
  farkı, yüksek iskonto kontrolleri ETKİLENMEDİ, çalışmaya devam ediyor.
- `TRG_EWP_PRICEGROUP` (fiyat grubu) — tamamen durduruldu, hem KDV/kur
  sorunu var hem şu aşamada ihtiyaç olmadığı belirtildi.
- `EWP_PeriodicRescan`'daki fiyat grubu bölümü — aynı sebeple durduruldu.

Saatlik arka plan servisi (KDV-hariç + kur-dönüşümlü doğru hesaplamayla)
hazır olduğunda haber verin, bu bayrakları geri açarım — yoksa bu kontroller
tamamen o servise devredilip buradan kaldırılabilir.

## Uyarı tespitinin kendisi (07.07.2026)

Kendi saatlik arka plan servisinizi hazırlayıp warning log'a yazacağınızı
belirttiniz — bu durumda SQL tarafında sıfırdan bir şey yazmamıza gerek
kalmadı, doğru. Netleşmesi gereken tek şey: sizin servisiniz **hangi
tabloya/hangi şemaya** yazacak? Yukarıdaki `GET/POST /api/ewp/warnings` ve
`/api/ewp/thresholds` endpoint'leri şu an `EWP_WARNING_LOG`/`EWP_THRESHOLDS`
(zaten kurulu) üzerinden çalışacak şekilde yazıldı — siz farklı bir
tabloya/şemaya yazacaksanız `EwpWarningLogRepository.cs`'i ona göre
güncelleriz.

## Flutter tarafı (bilgi amaçlı)

Uygulama artık `POST /api/Login`'i çağırıyor (eski `/api/ewp/auth/login`
kaldırıldı). Yanıt şeması swagger'da belgeli olmadığı için istemci üç olası
biçimi de deniyor (`auth_service.dart` — `_parseLoginResponse`). Bugünkü
canlı test bu uca ulaşamadığı için (§8) bu parse mantığı hâlâ **canlıda
doğrulanmamış** durumda — `/api/Login` çalışır hale gelince tekrar test
edilmesi gerekiyor.

## RBAC (07.07.2026 — KARAR ALINDI)

EWP'ye özel bir yetkilendirme modeli kurulmadı — vendor'ın mevcut
`USER_GROUPS`/`USER_PROGRAMS` tabloları kullanılıyor (`api/EwpRoleResolver.cs`).
Tek açık soru: bu tablolar boş olduğu için hangi `USER_PROGRAMS` bayrağının
hangi EWP kategorisine karşılık geldiği doğrulanamadı — detay ve önerilen
(doğrulanmamış) eşleme: `TALEP_LISTESI.md` §3.
