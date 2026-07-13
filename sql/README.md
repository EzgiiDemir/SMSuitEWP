# SM Guard — SQL Server kurulum script'leri

**MİMARİ NOTU (06.07.2026):** Aşağıdaki metinde "uygulama SQL Server'a
doğrudan bağlanıyor" gibi ifadeler geçebilir — bu **artık doğru değil**.
Mobil uygulama SQL Server'ı hiç görmez; tüm erişim SM Mobile API üzerinden
olur (bkz. `backend_handoff/README.md`). Buradaki SQL nesneleri (tablolar,
prosedürler, trigger'lar) hâlâ geçerli ve deploy edilmiş durumda — sadece
onlara KİMİN bağlandığı değişti: eskiden mobil uygulama, şimdi SM Mobile
API'nin kendisi.

**DURUM NOTU (07.07.2026):** `04_realtime_triggers.sql` içindeki fiyat/kâr
marjı kontrolleri (LOSS_SALE, LOW_MARGIN, MANUAL_PRICE_CHANGE, fiyat grubu)
şu an **geçici olarak durdurulmuş** durumda (`@PriceMarginChecksEnabled = 0`)
— KDV hariç/kur dönüşümlü hesaplama yapılmadan yanlış marj gösterdiği
canlı veriyle doğrulandı. Stok/sayım farkı/yüksek iskonto/cari/banka
kontrolleri ETKİLENMEDİ. Detaylar: `backend_handoff/README.md`.

Bu klasör, SQL Server'a kurulan tüm nesnelerin kalıcı kaynağıdır. Yeni bir
müşteri kurulumunda veya bu nesneleri yeniden deploy etmek gerektiğinde
buradaki script'ler `sqlcmd` ile çalıştırılır.

**Önemli:** Türkçe karakter içeren script'leri (`İ`, `Ş`, `ı` vb.) çalıştırırken
UTF-8 kodlamasını belirtin, yoksa sözdizimi hatası alırsınız:

```
sqlcmd -S <sunucu> -U sa -P <şifre> -d <veritabanı> -C -f 65001 -i dosya.sql
```

## Gerçek ortamda doğrulanan mimari (canlıda test edildi)

`GIGASOFT.FIRMS` tablosu firma/veritabanı eşlemesinin **tek gerçek kaynağıdır**
— uygulama hiçbir firma/DB adını sabit kodlamaz, her şeyi bu tablodan okur.
Canlı ortamda şu doğrulandı:

- Firmalar **farklı fiziksel SQL Server'larda** barınabilir
  (`FIRMS.SERVER_NAME`) — örn. bu ortamda çoğu firma `192.168.128.208`'de,
  bir firma ise tamamen farklı bir sunucuda (`192.168.128.195`) kayıtlı.
  Uygulama her firma için `SqlClient`'a hem katalog adını (`DB_NAME`) hem de
  sunucu adresini (`SERVER_NAME`) ayrı ayrı geçirir — sabit tek bir sunucu
  varsaymaz.
- `FIRMS.CODE`, SM Mobile API'nin `X-FirmCode` header'ında kullandığı
  **gerçek ERP firma kodudur** — uygulama bunu ASLA fabrikasyon/sıralı bir
  değerle değiştirmez (bu, düzeltilen gerçek bir hataydı: eskiden sıralı
  kod üretiliyordu ve SM Mobile API her zaman yanlış firmanın verisini
  döndürüyordu).
- `FIRMS`'te aynı veritabanını gösteren mükerrer kayıtlar olabilir (bu
  ortamda `SMSUIT` hem CODE=0 hem CODE=7 altında listeleniyor) — uygulama
  `DEFAULT=1` olanı tercih ederek tek bir girdiye indirger.
- Bazı firma veritabanlarının şeması eksik olabilir (örn. `STOCK_DEPOT_QUANTITY`
  veya `STK_PRICE_GROUP_DETAIL` tabloları bazı küçük firmalarda yok) — tüm
  prosedür/trigger'lar bunu `IF EXISTS` + `TRY/CATCH` ile tolere eder, bir
  modülün eksik olması diğer kontrolleri ASLA durdurmaz.
- **Sadece `FIRMS`'te ACTIVE=1 olarak kayıtlı firmalar** uygulamada görünür.
  Bu sunucuda fiziksel olarak var olan ama `FIRMS`'te kayıtlı OLMAYAN
  veritabanları (bu ortamda: `SMSUIT_EREL`, `SMSUIT_LUCK`, `SMSUIT_TEST1`,
  `SMSUIT-TARIM`) bilinçli olarak GÖSTERİLMEZ — bu istenen davranıştır
  ("FIRMS'te ne varsa onu al").

## Kurulum sırası (yeni müşteri / yeni fiziksel SQL Server)

1. **`01_login_and_grants.sql`** — Uygulamanın kullanacağı kısıtlı yetkili
   `smguard_app` SQL login'ini oluşturur (`sa` KULLANILMAZ — güvenlik).
   Bu script'i `master` DB'sinde bir kez çalıştırın, sonra her firma DB'sinde
   (ve `GIGASOFT`'ta) ayrıca `USER`/`GRANT` bölümünü çalıştırın.

2. **`02_shared_db_objects.sql`** — Sadece PAYLAŞILAN ana DB'de (örn. `SMSUIT`)
   çalıştırılır: `EWP_USERS`, `EWP_AUDIT_LOG` tabloları + giriş/denetim
   prosedürleri.

3. **`03_tables_and_procs.sql`** — HER firma DB'sinde çalıştırılır:
   `EWP_WARNING_LOG`, `EWP_THRESHOLDS` tabloları + uyarı prosedürleri.
   Standart eşik değerleriyle seed edilir (bkz. dosya içi yorum).

4. **`04_realtime_triggers.sql`** — HER firma DB'sinde çalıştırılır: 5 gerçek
   zamanlı trigger (STK_LIST, VOUCHER, CURRENT_TRANSACTION, BANK_TRANS_HEADER,
   STK_PRICE_GROUP_DETAIL). Hepsi TRY/CATCH ile korunur — içlerindeki bir hata
   müşterinin gerçek satış/stok işlemini ASLA engellemez.

5. **`06_dynamic_rescan_and_provisioning.sql`** — `master` DB'de bir kez
   çalıştırılır (sadece `GIGASOFT`'un yaşadığı sunucuda anlamlıdır — bu
   ortamda `192.168.128.208`). İki self-servis prosedür kurar:
   - `EWP_PeriodicRescanAllFirms`: `FIRMS`'e hiç bakmaz, bu sunucudaki
     TÜM veritabanlarını tarar, EWP objeleri kurulu olanları otomatik
     tarar. Yeni bir firma provision edilir edilmez otomatik kapsama girer.
   - `EWP_ProvisionNewFirms`: `FIRMS`'te bu sunucuda barınan ama henüz
     kurulmamış firma var mı tespit eder, `EWP_PROVISIONING_LOG`'a yazar.

6. **`05_agent_job.sql`** — `msdb`'de bir kez çalıştırılır. 2 adımlı, TAMAMEN
   DİNAMİK bir görev kurar (hiçbir firma/DB adı buraya yazılmaz):
   Adım 1 yeni firma var mı kontrol edip otomatik kurar
   (`sql/deploy/Deploy-AllFirms.ps1`), Adım 2 bu sunucudaki tüm kurulu
   firmaları tarar. **SQL Server Agent servisinin çalışır durumda olması
   gerekir** — bu script servisi başlatmaz, sadece görevi tanımlar.

7. **`deploy/Deploy-AllFirms.ps1`** — bkz. `deploy/README.md`. Yeni firma
   otomasyonunun kalbi; elle de çalıştırılabilir.

Tüm script'ler idempotent'tir (`CREATE OR ALTER`, `IF NOT EXISTS`) — güvenle
tekrar çalıştırılabilir.

## Yeni bir fiziksel SQL Server eklenirse (örn. ikinci bir şube sunucusu)

`GIGASOFT.FIRMS.SERVER_NAME` yeni bir adres gösteriyorsa, o sunucu için
1-6 arası adımlar o sunucuda AYRICA çalıştırılmalıdır (bu, yazılımla
otomatikleştirilemeyen tek gerçek "manuel" adımdır — farklı bir fiziksel
makineye ilk kez erişim/güvenlik kurulumu gerektirir). Bu ortamda
`192.168.128.195` böyle bir sunucudur; o sunucuda ayrıca **başka, ilişkisiz
kurulumlar da barınıyor** (farklı bir Genius3 örneği, Kafelit) — bu yüzden
oraya EWP objeleri kurmadan önce sunucunun sahibiyle/yöneticisiyle
mutlaka teyitleşin. Bu proje kapsamında bilinçli olarak `192.168.128.195`'e
DOKUNULMADI.

## Neden EwpLocalApi yok?

Yönetim kararıyla ara katman (EwpLocalApi) kaldırıldı — uygulama artık
`mssql_connection` (Flutter) paketiyle SQL Server'a ve SM Mobile API'ye
doğrudan bağlanıyor. Detaylar için `lib/core/sql_client.dart` ve
`lib/core/sm_mobile_client.dart` dosyalarındaki yorumlara bakın.
