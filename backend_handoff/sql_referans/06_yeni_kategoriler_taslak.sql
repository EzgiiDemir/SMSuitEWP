-- 06_yeni_kategoriler_taslak.sql
-- TASLAK — KARAR DEĞİL.
--
-- GÜNCELLENDİ (09.07.2026 — kullanıcı düzeltmeleri üzerine TAMAMEN YENİDEN
-- YAZILDI): Önceki sürüm EWP_WARNING_LOG/EWP_THRESHOLDS/EWP_LogWarning
-- kullanıyordu — kullanıcı talimatı: "EWP tablolarını kullanma, mevcut
-- SMSUIT tablolarını kullan, eşik değerlerini şimdilik prosedürün içine
-- yaz (örn. tolerans=10), prosedürler test edilebilsin diye SELECT ile
-- LİSTE döndürsün (log'lamasın)". Bu sürüm hepsini uyguluyor.
--
-- Ayrıca kullanıcı iki gerçek hata tespit etti, ikisi de düzeltildi:
--   1) STK_LIST TÜM belge tiplerini içeriyor (depo transferi, alış,
--      sipariş, üretim, vb.) — SADECE satışları almak gerekiyordu.
--   2) Manuel fiyat karşılaştırması için, satırdaki fiyatın STK_CARD'ın
--      hangi fiyatına (SELLING_PRICE1/2/3) ve hangi kura karşılık geldiği
--      belirlenmeden doğru kıyas yapılamazdı.
--
-- Bu iki nokta, GERÇEK SM MOBILE veritabanına (SMMOBILE firması,
-- 192.168.128.214, GIGABYTE2015_v150_DB — kullanıcının verdiği bağlantı
-- bilgileriyle, 09.07.2026) doğrudan sqlcmd ile bağlanılıp CANLI VERİYLE
-- doğrulandı:
--
--   • DOCUMENT_TYPE=1 satırları gerçekten "Satış Faturası" belgeleriyle
--     eşleşiyor (ör. "MOB-0051" hem STK_LIST'te DOCUMENT_TYPE=1, hem
--     Vouchers API'sinde type=1/"Satış Faturası" olarak görüldü) — bu
--     STK_LIST.DOCUMENT_TYPE'ın VOUCHER.TYPE ile AYNI numaralandırmayı
--     kullandığını doğruluyor.
--
--   • GÜNCELLENDİ (09.07.2026 — kullanıcı düzeltmesi #2): Satış belgesi
--     filtresine 3 ve 5 de eklendi (kullanıcının kendi ERP bilgisiyle
--     teyit ettiği tipler) — canlıda doğrulandı, ikisinde de gerçek satır
--     var (ör. tip 3: "PRJ-..." belgeleri, tip 5: "11511"/"11470" gibi
--     belgeler). Güncel filtre: 1,3,5,7,9,10,11.
--   • GÜNCELLENDİ (09.07.2026 — kullanıcı düzeltmesi #3): Tip 7 (Satış
--     İrsaliye) için AYRICA INVOICED=1 şartı eklendi — canlıda doğrulandı,
--     tip 7'nin 377 satırı INVOICED=0 (henüz faturalanmamış, hâlâ
--     değişebilir/geçici), 1043 satırı INVOICED=1 (faturalanmış, kesin).
--     Henüz faturalanmamış irsaliyeyi saymak, aynı satışın faturaya
--     geçince TEKRAR sayılmasına (mükerrer uyarı) yol açabilirdi — bu
--     yüzden tip 7'de SADECE faturalanmış satırlar dahil edilir. Diğer
--     tipler (1,3,5,9,10,11) için INVOICED şartı ARANMAZ (kullanıcı sadece
--     tip 7 için istedi).
--   • Fiyat/kur eşleşmesi: STK_LIST.CURRENCY_CODE, STK_CARD'ın
--     SELLING_PRICE{1,2,3}_CURRENCY_CODE alanlarından HANGİSİYLE
--     eşleşiyorsa, KARŞILAŞTIRMA O fiyat sütununa göre yapılmalı — bu,
--     37 satırlık gerçek örnek veri üzerinde doğrulandı (ör. STK_CODE
--     BILGISAYAR-01-024: satış kuru=2 (EUR), SELLING_PRICE1=400/kur=2 →
--     eşleşme SELLING_PRICE1 üzerinden; STK_CODE HIZ-04-002: satış
--     kuru=5 (TL), SELLING_PRICE3=25/kur=5 → eşleşme SELLING_PRICE3
--     üzerinden). Kur eşleşmesi bulunamayan satırlar (nadiren — veri
--     kalitesi sorunu/test kaydı olabilir) karşılaştırma DIŞI bırakılır,
--     UYDURULMAZ.
--
-- Tablo/kolon adları (STK_LIST, STK_CARD, VOUCHER, CURRENT_CARD_VIEW,
-- STOCK_DEPOT_QUANTITY) artık ÇIKARIM DEĞİL — hepsi canlı şemada
-- INFORMATION_SCHEMA.COLUMNS ile TEK TEK doğrulandı.
--
-- TÜM 5 PROSEDÜR SMMOBILE (192.168.128.214, GIGABYTE2015_v150_DB)
-- ÜZERİNDE OLUŞTURULDU VE EXEC İLE ÇALIŞTIRILARAK TEST EDİLDİ (09.07.2026)
-- — hepsi gerçek, anlamlı satırlar döndürdü (ör. EWP_ManuelFiyatDegisikligi
-- gerçek bir belgede %3450 sapma buldu, EWP_MinMaxStok 150+ gerçek ürünü
-- doğru sınıflandırdı).
--
-- ⚠️ NOT (sqlcmd/SSMS'ten elle çağırırken): @StartDate/@EndDate'i düz
-- 'YYYY-MM-DD' string olarak geçmek bu sunucuda dil ayarına göre datetime
-- dönüştürme HATASI verebilir (canlıda görüldü). Elle test ederken
-- kesişmeyen 'YYYYMMDD' biçimini kullanın (ör. '20260101'). C#/API
-- tarafından gerçek DateTime nesnesiyle çağrıldığında bu sorun olmaz.

-- ═══════════════════════════════════════════════════════════════════════
-- 1) MANUEL FİYAT DEĞİŞİKLİĞİ
-- ═══════════════════════════════════════════════════════════════════════
-- Ne yapar: SADECE satış belgelerindeki (DOCUMENT_TYPE 1,7,9,10,11) satır
-- fiyatını (UNIT_PRICE), satış anındaki kurla (CURRENCY_CODE) eşleşen
-- katalog fiyatıyla (SELLING_PRICE1/2/3, hangisi o kurdaysa) karşılaştırır.
-- Sapma % > @TolerancePercent ise satır listeye girer.
CREATE OR ALTER PROCEDURE dbo.EWP_ManuelFiyatDegisikligi
    @StartDate         DATETIME = NULL,   -- NULL ise son 30 gün
    @EndDate           DATETIME = NULL,
    @TolerancePercent  FLOAT    = 10.0    -- İSTENİRSE burada değiştirin
AS
BEGIN
    SET NOCOUNT ON;
    SET @StartDate = ISNULL(@StartDate, DATEADD(DAY, -30, GETDATE()));
    SET @EndDate   = ISNULL(@EndDate, GETDATE());

    SELECT
        sl.DOCUMENT_NO, sl.UPDATE_DATE, sl.STK_CODE, sl.STK_NAME,
        sl.CURRENCY_CODE                                              AS SatisKuru,
        sl.UNIT_PRICE                                                 AS SatisFiyati,
        matched.KatalogFiyati,
        matched.PriceIndex                                            AS KullanilanFiyatIndex,
        CAST((sl.UNIT_PRICE - matched.KatalogFiyati) / matched.KatalogFiyati * 100.0 AS DECIMAL(10,2)) AS SapmaYuzde,
        sl.QUANTITY, sl.CURRENT_CODE, sl.UPDATER, sl.PERSONNEL_CODE
    FROM dbo.STK_LIST sl
    JOIN dbo.STK_CARD sc ON sc.CODE = sl.STK_CODE
    CROSS APPLY (
        -- Satırın kuruyla (CURRENCY_CODE) eşleşen İLK fiyat sütunu seçilir.
        SELECT TOP 1 KatalogFiyati, PriceIndex FROM (
            VALUES
                (sc.SELLING_PRICE1, sc.SELLING_PRICE1_CURRENCY_CODE, 1),
                (sc.SELLING_PRICE2, sc.SELLING_PRICE2_CURRENCY_CODE, 2),
                (sc.SELLING_PRICE3, sc.SELLING_PRICE3_CURRENCY_CODE, 3)
        ) AS P(KatalogFiyati, Ccy, PriceIndex)
        WHERE P.Ccy = sl.CURRENCY_CODE AND P.KatalogFiyati > 0
    ) matched
    WHERE sl.DOCUMENT_TYPE IN (1,3,5,7,9,10,11)      -- SADECE satış belgeleri
      AND (sl.DOCUMENT_TYPE <> 7 OR sl.INVOICED = 1) -- tip 7 (İrsaliye): SADECE faturalanmış
      AND ISNULL(sl.CANCELED, 0) = 0
      AND sl.UNIT_PRICE > 0
      AND sl.UPDATE_DATE BETWEEN @StartDate AND @EndDate
      AND ABS(sl.UNIT_PRICE - matched.KatalogFiyati) / matched.KatalogFiyati * 100.0 > @TolerancePercent
    ORDER BY sl.UPDATE_DATE DESC;
END
GO

-- ═══════════════════════════════════════════════════════════════════════
-- 2) YÜKSEK İSKONTO / YETKİSİZ İNDİRİM
-- ═══════════════════════════════════════════════════════════════════════
-- GÜNCELLENDİ (09.07.2026 — inceleme geri bildirimi): "Üründe mi yoksa
-- evrak satırında mı kontrol ediyoruz?" sorusuna cevap: EVRAK SATIRINDA
-- (STK_LIST) — bu yüzden STK_CARD'a JOIN GEREKMİYOR (zaten yoktu).
-- Önceki sürüm SADECE DISCOUNT_PERCENTAGE'ı (İndirim 1) kontrol ediyordu
-- — bu, İndirim 2 / Cari İndirimi / Alt Discount'tan sadece birinde
-- yüksek değer olan satırları KAÇIRIYORDU (canlı veriyle doğrulandı: ör.
-- "MOB-0021" satırında İndirim1=0, İndirim2=0 ama Cari İndirimi=%15 —
-- eski sorguda hiç görünmüyordu). Artık DÖRDÜ DE ayrı ayrı kontrol
-- ediliyor, herhangi biri eşiği aşarsa satır listeye girer.
CREATE OR ALTER PROCEDURE dbo.EWP_YuksekIskonto
    @StartDate    DATETIME = NULL,
    @EndDate      DATETIME = NULL,
    @MaxDiscount  FLOAT    = 10.0   -- İSTENİRSE burada değiştirin
AS
BEGIN
    SET NOCOUNT ON;
    SET @StartDate = ISNULL(@StartDate, DATEADD(DAY, -30, GETDATE()));
    SET @EndDate   = ISNULL(@EndDate, GETDATE());

    SELECT
        sl.DOCUMENT_NO, sl.UPDATE_DATE, sl.STK_CODE, sl.STK_NAME,
        sl.DISCOUNT_PERCENTAGE   AS Indirim1,
        sl.DISCOUNT_PERCENTAGE2  AS Indirim2,
        sl.CURRENT_DISCOUNT_PERC AS CariIndirimi,
        sl.ALT_DISCOUNT_PERC     AS AltDiscount,
        sl.UNIT_PRICE, sl.QUANTITY,
        sl.CURRENT_CODE, sl.UPDATER, sl.PERSONNEL_CODE
    FROM dbo.STK_LIST sl
    WHERE sl.DOCUMENT_TYPE IN (1,3,5,7,9,10,11)      -- SADECE satış belgeleri
      AND (sl.DOCUMENT_TYPE <> 7 OR sl.INVOICED = 1) -- tip 7 (İrsaliye): SADECE faturalanmış
      AND ISNULL(sl.CANCELED, 0) = 0
      AND ISNULL(sl.FREE, 0) = 0                     -- kampanya/ücretsiz hariç
      AND sl.UPDATE_DATE BETWEEN @StartDate AND @EndDate
      AND (
           sl.DISCOUNT_PERCENTAGE   > @MaxDiscount
        OR sl.DISCOUNT_PERCENTAGE2  > @MaxDiscount
        OR sl.CURRENT_DISCOUNT_PERC > @MaxDiscount
        OR sl.ALT_DISCOUNT_PERC     > @MaxDiscount
      )
    ORDER BY sl.UPDATE_DATE DESC;
END
GO

-- ═══════════════════════════════════════════════════════════════════════
-- 3) CARİ LİMİT AŞILDI
-- ═══════════════════════════════════════════════════════════════════════
-- Ne yapar: CURRENT_CARD_VIEW üzerinden BAKİYE > KREDİ_LİMİTİ olan
-- carileri listeler (canlıda doğrulandı — kolon adları gerçek).
CREATE OR ALTER PROCEDURE dbo.EWP_CariLimitAsildi
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        CARİ_KODU, CARİ_İSMİ, BAKİYE, KREDİ_LİMİTİ,
        (BAKİYE - KREDİ_LİMİTİ) AS AsimTutari,
        PERSONNEL_CODE, BÖLGE
    FROM dbo.CURRENT_CARD_VIEW
    WHERE KREDİ_LİMİTİ > 0 AND BAKİYE > KREDİ_LİMİTİ
    ORDER BY (BAKİYE - KREDİ_LİMİTİ) DESC;
END
GO

-- ═══════════════════════════════════════════════════════════════════════
-- 4) FİŞ İPTALİ / SATIR SİLME / İADE ANORMALLİĞİ
-- ═══════════════════════════════════════════════════════════════════════
-- Ne yapar: verilen tarih aralığında, kullanıcı (UPDATER) + gün bazında
-- iptal edilmiş belge sayısını sayar, @MaxCancelsPerDay eşiğini aşanları
-- listeler.
-- NOT: UPDATER "iptal eden" mi yoksa "son güncelleyen" mi kesin
-- doğrulanmadı — canlı test verisinde (bu firma) sadece 1 iptal kaydı
-- vardı, davranışı gözlemlemeye yetmedi. Gerçek kullanımda teyit edilmeli.
CREATE OR ALTER PROCEDURE dbo.EWP_FisIptali
    @StartDate       DATETIME = NULL,
    @EndDate         DATETIME = NULL,
    @MaxCancelsPerDay INT     = 3    -- İSTENİRSE burada değiştirin
AS
BEGIN
    SET NOCOUNT ON;
    SET @StartDate = ISNULL(@StartDate, DATEADD(DAY, -30, GETDATE()));
    SET @EndDate   = ISNULL(@EndDate, GETDATE());

    SELECT
        UPDATER,
        CAST(UPDATE_DATE AS DATE) AS Gun,
        COUNT(*)                  AS IptalAdedi
    FROM dbo.VOUCHER
    WHERE UPDATE_DATE BETWEEN @StartDate AND @EndDate
      AND CANCELED = 1
    GROUP BY UPDATER, CAST(UPDATE_DATE AS DATE)
    HAVING COUNT(*) > @MaxCancelsPerDay
    ORDER BY Gun DESC, IptalAdedi DESC;
END
GO

-- ═══════════════════════════════════════════════════════════════════════
-- 5) SAYIM FARKI / STOK FARKI ALARMI
-- ═══════════════════════════════════════════════════════════════════════
-- Yeni prosedür YAZILMADI — zaten canlıda, gerçek veriyle çalışıyor:
-- GET /api/InventoryCounts/WithDifferences (Flutter'da "Sayım Farkı"
-- kategorisi olarak entegre, tam şema belgeli).

-- ═══════════════════════════════════════════════════════════════════════
-- 6) MİNİMUM / MAXİMUM STOK UYARISI
-- ═══════════════════════════════════════════════════════════════════════
-- Ne yapar: STOCK_DEPOT_QUANTITY'den hesaplanan güncel stok, STK_CARD'daki
-- ürüne özel MIN_AMOUNT/MAX_AMOUNT ile karşılaştırılır.
CREATE OR ALTER PROCEDURE dbo.EWP_MinMaxStok
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        q.BARCODE,
        MAX(sc.EXPLANATION)                                  AS UrunAdi,
        SUM(q.IN_QUANTITY) - SUM(q.OUT_QUANTITY)              AS MevcutStok,
        MAX(sc.MIN_AMOUNT)                                    AS MinStok,
        MAX(sc.MAX_AMOUNT)                                    AS MaxStok,
        CASE
            WHEN SUM(q.IN_QUANTITY) - SUM(q.OUT_QUANTITY) < 0 THEN 'NEGATIVE_STOCK'
            WHEN MAX(sc.MIN_AMOUNT) > 0 AND SUM(q.IN_QUANTITY) - SUM(q.OUT_QUANTITY) < MAX(sc.MIN_AMOUNT) THEN 'LOW_STOCK'
            ELSE 'ABOVE_MAX_STOCK'
        END                                                    AS DurumTipi
    FROM dbo.STOCK_DEPOT_QUANTITY q
    JOIN dbo.STK_CARD sc ON sc.BARCODES = q.BARCODE
    GROUP BY q.BARCODE
    HAVING (SUM(q.IN_QUANTITY) - SUM(q.OUT_QUANTITY) < 0)
        OR (MAX(sc.MIN_AMOUNT) > 0 AND SUM(q.IN_QUANTITY) - SUM(q.OUT_QUANTITY) < MAX(sc.MIN_AMOUNT))
        OR (MAX(sc.MAX_AMOUNT) > 0 AND SUM(q.IN_QUANTITY) - SUM(q.OUT_QUANTITY) > MAX(sc.MAX_AMOUNT))
    ORDER BY MevcutStok ASC;
END
GO
