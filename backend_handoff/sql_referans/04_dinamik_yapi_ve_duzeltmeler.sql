-- 04_dinamik_yapi_ve_duzeltmeler.sql
--
-- ⚠️ TASLAK — ONAY BEKLİYOR. Bu bir teslim edilmiş değişiklik değil, gerekçeli
-- bir TALEPTİR. Her bölümün "neden gerekli" açıklaması ve karar backend
-- ekibinde olduğu ../TALEP_LISTESI.md'de madde madde yazılıdır — burayı
-- çalıştırmadan önce oraya bakın. Hiçbir üretim veritabanında ÇALIŞTIRILMADI.
--
-- HER FİRMA DB'sinde çalıştırılır (SMSUIT, SMSUIT_DAU, SMSUIT_EREL, ...) —
-- 03_tables_and_procs.sql'in ÜZERİNE eklenir, onu değiştirmez.
--
-- BU DOSYA GIGASOFT'A DOKUNMAZ. GIGASOFT paylaşılan/çok-kiracılı bir
-- veritabanıdır (6 firmanın da bağlantı bilgilerini taşır) — orada herhangi
-- bir DDL, ayrı bir onayla, ayrı bir script'te ele alınmalıdır.
--
-- Kapsam:
--   1) EWP_WARNING_LOG'a durum/görüntüleme takibi kolonları eklenir
--      (Okundu/Okunmadı/Onaylandı/İşleme Alındı/Kapatıldı/Durum Bekliyor +
--      kim/ne zaman/ilk-son görüntüledi).
--   2) EWP_ALARM_TYPES ve EWP_DASHBOARD_CARDS tabloları eklenir — Flutter
--      tarafındaki sabit enum/switch-case'lerin veritabanı karşılığıdır.
--      Yeni bir alarm tipi veya dashboard kartı eklemek artık BİR SATIR
--      INSERT'tir, kod/derleme/mağaza yayını gerekmez.
--   3) Toplu "görüldü" işaretleme prosedürü (28.619 satırlık gerçek backlog
--      bunu zorunlu kılıyor — bkz. Tüm Problemler raporu §Kritik).
--   4) Sayfalama destekli aktif-uyarı sorgusu + özet (summary) prosedürü —
--      tek seferde 28.000+ satır dönmeyi önler.
--   5) Hafif, seçici bir audit log (sadece anlamlı olaylar — poll başına
--      değil) — "Kim gördü / ne zaman / hangi kullanıcı" gereksinimini
--      eskiden kaldırılmış EWP_AUDIT_LOG'un veri-şişmesi sorununu
--      tekrarlamadan karşılar.
--   6) KDV-HARİÇ kâr marjı düzeltmesi (EWP_SatisFiyatMaliyetKarsilastirma +
--      EWP_PeriodicRescan'in fiyat grubu bölümü) — SPECIAL_PRICE_VAT_INCLUDED
--      ve VAT_PERCENT canlıda doğrulandı (bkz. Tüm Problemler raporu).
--
-- ÇALIŞTIRMADAN ÖNCE: bu script önce SMSUIT_TEST1'de doğrulanmalı. Hiçbir
-- üretim firma DB'sinde (SMSUIT_DAU/SAH/EREL/MENTES/LUCK/YUKSEL_DEMIR/TARIM)
-- kullanıcı onayı alınmadan ÇALIŞTIRILMAMALIDIR.

-- ─────────────────────────────────────────────────────────────────────────
-- 1) EWP_WARNING_LOG — durum + görüntüleme takibi kolonları
-- ─────────────────────────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.EWP_WARNING_LOG') AND name = 'StatusCode')
    ALTER TABLE dbo.EWP_WARNING_LOG ADD StatusCode VARCHAR(20) NOT NULL CONSTRAINT DF_EWP_LOG_Status DEFAULT ('UNREAD');
GO
IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.EWP_WARNING_LOG') AND name = 'FirstViewedAt')
    ALTER TABLE dbo.EWP_WARNING_LOG ADD FirstViewedAt DATETIME NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.EWP_WARNING_LOG') AND name = 'LastViewedAt')
    ALTER TABLE dbo.EWP_WARNING_LOG ADD LastViewedAt DATETIME NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.EWP_WARNING_LOG') AND name = 'ViewedBy')
    ALTER TABLE dbo.EWP_WARNING_LOG ADD ViewedBy VARCHAR(50) NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dbo.EWP_WARNING_LOG') AND name = 'ViewCount')
    ALTER TABLE dbo.EWP_WARNING_LOG ADD ViewCount INT NOT NULL CONSTRAINT DF_EWP_LOG_ViewCount DEFAULT (0);
GO

-- Var olan satırlar için StatusCode'u IsAcknowledged'e göre geriye dönük doldur
UPDATE dbo.EWP_WARNING_LOG SET StatusCode = 'ACKNOWLEDGED' WHERE IsAcknowledged = 1 AND StatusCode = 'UNREAD';
GO

IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_WARNING_STATUS')
BEGIN
    CREATE TABLE dbo.EWP_WARNING_STATUS (
        Code      VARCHAR(20)  NOT NULL PRIMARY KEY,
        Label     NVARCHAR(50) NOT NULL,
        SortOrder INT          NOT NULL
    );
    INSERT INTO dbo.EWP_WARNING_STATUS (Code, Label, SortOrder) VALUES
        ('UNREAD',       N'Okunmadı',       1),
        ('READ',         N'Okundu',         2),
        ('IN_PROGRESS',  N'İşleme Alındı',  3),
        ('PENDING',      N'Durum Bekliyor', 4),
        ('ACKNOWLEDGED', N'Onaylandı',      5),
        ('CLOSED',       N'Kapatıldı',      6);
END
GO

IF NOT EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'FK_EWP_LOG_Status')
    ALTER TABLE dbo.EWP_WARNING_LOG
        ADD CONSTRAINT FK_EWP_LOG_Status FOREIGN KEY (StatusCode) REFERENCES dbo.EWP_WARNING_STATUS(Code);
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_EWP_LOG_Status' AND object_id = OBJECT_ID('dbo.EWP_WARNING_LOG'))
    CREATE INDEX IX_EWP_LOG_Status ON dbo.EWP_WARNING_LOG (StatusCode, CreatedAt DESC);
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 2) EWP_ALARM_TYPES — dinamik alarm tipi tanımları (Dart enum'ın yerini alır)
-- ─────────────────────────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_ALARM_TYPES')
BEGIN
    CREATE TABLE dbo.EWP_ALARM_TYPES (
        Code            VARCHAR(50)   NOT NULL PRIMARY KEY,
        Label           NVARCHAR(100) NOT NULL,
        Description     NVARCHAR(500) NOT NULL,
        DefaultSeverity VARCHAR(20)   NOT NULL,
        ColorHex        VARCHAR(9)    NOT NULL,
        IconName        VARCHAR(50)   NOT NULL,
        SortOrder       INT           NOT NULL,
        IsActive        BIT           NOT NULL CONSTRAINT DF_EWP_TYPES_Active DEFAULT (1)
    );
    INSERT INTO dbo.EWP_ALARM_TYPES (Code, Label, Description, DefaultSeverity, ColorHex, IconName, SortOrder) VALUES
    ('NEGATIVE_STOCK',        N'Negatif Stok',            N'Bir ürünün depo stok miktarı (giriş - çıkış) 0''ın altına düştüğünde tetiklenir.',                                   'CRITICAL', '#C62828', 'trending_down',    1),
    ('LOW_STOCK',             N'Min. Stok Altı',          N'Bir ürünün mevcut stoğu, Ayarlar''daki "Stok Uyarı Eşiği"nin altına düştüğünde tetiklenir.',                          'WARNING',  '#EF6C00', 'inventory_2',      2),
    ('LOSS_SALE',             N'Zararlı Satış',           N'Bir ürün, maliyetinin altında bir fiyata satıldığında (KDV hariç) anında tetiklenir.',                                'CRITICAL', '#B71C1C', 'money_off',        3),
    ('LOW_MARGIN',            N'Düşük Kâr Marjı',         N'Kâr marjı (KDV hariç), Ayarlar''daki "Min. Kâr Marjı %" eşiğinin altında kaldığında tetiklenir.',                      'WARNING',  '#6A1B9A', 'percent',          4),
    ('CUSTOMER_RISK',         N'Cari Risk',               N'Bir cari hesabın bakiyesi kredi limitini aştığında veya vadesi geçmiş borcu olduğunda tetiklenir.',                    'CRITICAL', '#C62828', 'person_off',       5),
    ('MANUAL_PRICE_CHANGE',   N'Manuel Fiyat Değişikliği',N'Satış fiyatı, tanımlı standart fiyatların hiçbirine uymadığında tetiklenir.',                                        'WARNING',  '#D84315', 'edit_note',        6),
    ('HIGH_DISCOUNT',         N'Yüksek İskonto',          N'Bir satırdaki iskonto oranı, Ayarlar''daki "Maks. İskonto %" eşiğini aştığında tetiklenir.',                          'WARNING',  '#FF8F00', 'local_offer',      7),
    ('VOUCHER_CANCEL_ANOMALY',N'Fiş İptali Anormalliği',  N'Aynı kullanıcının aynı gün içindeki fiş iptal sayısı eşiği aştığında tetiklenir.',                                    'WARNING',  '#4527A0', 'cancel',           8),
    ('INVENTORY_DIFFERENCE',  N'Sayım Farkı',             N'Sayım evrakındaki fark miktarı, Ayarlar''daki "Sayım Farkı Eşiği"ni aştığında tetiklenir.',                            'WARNING',  '#00695C', 'fact_check',       9),
    ('BANK_TRANSACTION_ANOMALY', N'Banka İşlemi Anormalliği', N'Bir banka işlemi iade/reddedilmiş olarak işaretlendiğinde veya tutar anomalisi tespit edildiğinde tetiklenir.',   'WARNING',  '#283593', 'account_balance',10),
    ('PRICE_GROUP_ANOMALY',   N'Fiyat Grubu Anomalisi',   N'Fiyat grubu kataloğundaki özel fiyat (KDV hariç), maliyetin altında veya min. kâr marjının altında olduğunda tetiklenir.', 'WARNING', '#00838F', 'sell',            11);
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 3) EWP_DASHBOARD_CARDS — dinamik dashboard kart tanımları
-- ─────────────────────────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_DASHBOARD_CARDS')
BEGIN
    CREATE TABLE dbo.EWP_DASHBOARD_CARDS (
        Code                VARCHAR(50)   NOT NULL PRIMARY KEY,
        Label               NVARCHAR(100) NOT NULL,
        MetricType          VARCHAR(30)   NOT NULL, -- ACTIVE_COUNT / CRITICAL_COUNT / WARNING_COUNT / TYPE_COUNT
        LinkedAlarmTypeCode VARCHAR(50)   NULL,
        ColorHex            VARCHAR(9)    NOT NULL,
        IconName            VARCHAR(50)   NOT NULL,
        SortOrder           INT           NOT NULL,
        IsActive            BIT           NOT NULL CONSTRAINT DF_EWP_CARDS_Active DEFAULT (1),
        CONSTRAINT FK_EWP_CARDS_Type FOREIGN KEY (LinkedAlarmTypeCode) REFERENCES dbo.EWP_ALARM_TYPES(Code)
    );
    INSERT INTO dbo.EWP_DASHBOARD_CARDS (Code, Label, MetricType, LinkedAlarmTypeCode, ColorHex, IconName, SortOrder) VALUES
    ('SUMMARY_ACTIVE',   N'Aktif Uyarı', 'ACTIVE_COUNT',   NULL, '#1565C0', 'notifications', 1),
    ('SUMMARY_CRITICAL', N'Kritik',      'CRITICAL_COUNT', NULL, '#C62828', 'error',          2),
    ('SUMMARY_WARNING',  N'Uyarı',       'WARNING_COUNT',  NULL, '#EF6C00', 'warning_amber',  3);

    -- Kategori kartları — EWP_ALARM_TYPES ile birebir, sıra numarası +10 (özet kartlarından sonra gelsin)
    INSERT INTO dbo.EWP_DASHBOARD_CARDS (Code, Label, MetricType, LinkedAlarmTypeCode, ColorHex, IconName, SortOrder)
    SELECT CONCAT('CAT_', Code), Label, 'TYPE_COUNT', Code, ColorHex, IconName, SortOrder + 10
    FROM dbo.EWP_ALARM_TYPES;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 4) Hafif, seçici audit log — poll başına değil, sadece anlamlı olaylarda
-- ─────────────────────────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_AUDIT_LOG')
BEGIN
    CREATE TABLE dbo.EWP_AUDIT_LOG (
        Id        BIGINT IDENTITY(1,1) PRIMARY KEY,
        WarningId BIGINT       NULL,
        EventType VARCHAR(30)  NOT NULL, -- VIEWED / ACKNOWLEDGED / BULK_ACKNOWLEDGED / STATUS_CHANGED
        ActedBy   VARCHAR(50)  NULL,
        EventAt   DATETIME     NOT NULL CONSTRAINT DF_EWP_AUDIT_At DEFAULT (GETDATE()),
        Detail    NVARCHAR(500) NULL
    );
    CREATE INDEX IX_EWP_AUDIT_Warning ON dbo.EWP_AUDIT_LOG (WarningId, EventAt DESC);
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 5) EWP_MarkWarningViewed — ilk/son görüntüleme takibi ("Görüldü" ayrı bir
--    kavram: "Onaylandı" olmadan da bir kullanıcı bir uyarıyı görüntülemiş
--    olabilir; bu ikisini ayırıyoruz)
-- ─────────────────────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_MarkWarningViewed
    @Id       BIGINT,
    @ViewedBy VARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_WARNING_LOG
    SET FirstViewedAt = ISNULL(FirstViewedAt, GETDATE()),
        LastViewedAt  = GETDATE(),
        ViewedBy      = @ViewedBy,
        ViewCount     = ViewCount + 1,
        StatusCode    = CASE WHEN StatusCode = 'UNREAD' THEN 'READ' ELSE StatusCode END
    WHERE Id = @Id;

    IF @@ROWCOUNT > 0
        INSERT INTO dbo.EWP_AUDIT_LOG (WarningId, EventType, ActedBy) VALUES (@Id, 'VIEWED', @ViewedBy);

    SELECT @@ROWCOUNT AS RowsAffected;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 6) EWP_AcknowledgeWarning — StatusCode + audit log eklendi (davranışı aynı)
-- ─────────────────────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_AcknowledgeWarning
    @Id             BIGINT,
    @AcknowledgedBy VARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_WARNING_LOG
    SET IsAcknowledged = 1, AcknowledgedBy = @AcknowledgedBy, AcknowledgedAt = GETDATE(),
        StatusCode = 'ACKNOWLEDGED'
    WHERE Id = @Id;

    IF @@ROWCOUNT > 0
        INSERT INTO dbo.EWP_AUDIT_LOG (WarningId, EventType, ActedBy) VALUES (@Id, 'ACKNOWLEDGED', @AcknowledgedBy);

    SELECT @@ROWCOUNT AS RowsAffected;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 7) EWP_BulkAcknowledgeWarnings — 28.619 satırlık gerçek backlog için zorunlu
-- ─────────────────────────────────────────────────────────────────────────
-- DÜZELTME (SMSUIT_TEST1'e karşı çalıştırılıp doğrulanarak bulundu): XML
-- .nodes() yöntemi, oturumda QUOTED_IDENTIFIER ON olmasını ZORUNLU kılar —
-- aksi halde "INSERT başarısız oldu: QUOTED_IDENTIFIER" hatası verir. Bu
-- ayar, prosedürün OLUŞTURULDUĞU anda etkinleştirilmelidir (çağıran tarafın
-- oturum ayarına güvenilmez).
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE dbo.EWP_BulkAcknowledgeWarnings
    @Ids            NVARCHAR(MAX), -- virgülle ayrılmış ID listesi, ör: '1,2,3'
    @AcknowledgedBy VARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- DÜZELTME (SMSUIT_TEST1'e karşı çalıştırılıp doğrulanarak bulundu):
    -- STRING_SPLIT, veritabanı uyumluluk düzeyi >=130 gerektirir. Canlıda
    -- doğrulandı: SMSUIT_TEST1'in uyumluluk düzeyi 100 (SQL Server 2008) —
    -- motor 2019 olsa bile STRING_SPLIT "geçersiz nesne adı" hatası verir.
    -- "Farklı SQL Server'da çalışmalı" gereksinimi gereği, HİÇBİR firma
    -- veritabanının uyumluluk düzeyi hakkında varsayım yapılmaz — bunun
    -- yerine SQL Server 2005'ten beri çalışan XML tabanlı, tamamen taşınabilir
    -- bir bölme yöntemi kullanılır.
    DECLARE @IdTable TABLE (Id BIGINT PRIMARY KEY);
    DECLARE @xml XML = CAST('<i>' + REPLACE(@Ids, ',', '</i><i>') + '</i>' AS XML);
    INSERT INTO @IdTable (Id)
    SELECT DISTINCT v FROM (
        SELECT TRY_CAST(LTRIM(RTRIM(T.c.value('.', 'VARCHAR(20)'))) AS BIGINT) AS v
        FROM @xml.nodes('/i') AS T(c)
    ) AS parsed
    WHERE v IS NOT NULL;

    UPDATE w
    SET IsAcknowledged = 1, AcknowledgedBy = @AcknowledgedBy, AcknowledgedAt = GETDATE(),
        StatusCode = 'ACKNOWLEDGED'
    FROM dbo.EWP_WARNING_LOG w
    JOIN @IdTable t ON t.Id = w.Id;

    DECLARE @Affected INT = @@ROWCOUNT;

    INSERT INTO dbo.EWP_AUDIT_LOG (WarningId, EventType, ActedBy, Detail)
    VALUES (NULL, 'BULK_ACKNOWLEDGED', @AcknowledgedBy, CONCAT(N'Etkilenen satır: ', @Affected, N' / İstenen: ', (SELECT COUNT(*) FROM @IdTable)));

    SELECT @Affected AS RowsAffected;
END
GO

-- Kategori/duruma göre toplu onay — "Tüm Kritikleri Onayla" gibi kullanım için
CREATE OR ALTER PROCEDURE dbo.EWP_BulkAcknowledgeByFilter
    @WarningType    VARCHAR(50)  = NULL, -- NULL ise tüm tipler
    @Severity       VARCHAR(20)  = NULL, -- NULL ise tüm seviyeler
    @AcknowledgedBy VARCHAR(50)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_WARNING_LOG
    SET IsAcknowledged = 1, AcknowledgedBy = @AcknowledgedBy, AcknowledgedAt = GETDATE(),
        StatusCode = 'ACKNOWLEDGED'
    WHERE IsAcknowledged = 0
      AND (@WarningType IS NULL OR WarningType = @WarningType)
      AND (@Severity IS NULL OR Severity = @Severity);

    DECLARE @Affected INT = @@ROWCOUNT;
    INSERT INTO dbo.EWP_AUDIT_LOG (WarningId, EventType, ActedBy, Detail)
    VALUES (NULL, 'BULK_ACKNOWLEDGED', @AcknowledgedBy,
            CONCAT(N'Filtre: type=', ISNULL(@WarningType,N'(tümü)'), N', severity=', ISNULL(@Severity,N'(tümü)'), N' — etkilenen: ', @Affected));
    SELECT @Affected AS RowsAffected;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 8) Sayfalama destekli aktif-uyarı sorgusu — tek seferde 28.000+ satır
--    dönmeyi önler. Mevcut EWP_GetActiveWarnings (sayfalamasız) GERİYE DÖNÜK
--    UYUMLULUK için AYNEN KORUNUYOR; yeni istemciler bu paged sürümü kullanmalı.
-- ─────────────────────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_GetActiveWarningsPaged
    @OnlyCritical BIT      = 0,
    @FromDate     DATETIME = NULL,
    @ToDate       DATETIME = NULL,
    @WarningType  VARCHAR(50) = NULL,
    @IncludeAcknowledged BIT = 0,
    @PageNumber   INT      = 1,
    @PageSize     INT      = 50,
    @TotalCount   INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @PageNumber < 1 SET @PageNumber = 1;
    IF @PageSize < 1 OR @PageSize > 500 SET @PageSize = 50; -- üst sınır: tek seferde 500'den fazla satır asla dönmez

    SELECT @TotalCount = COUNT(*)
    FROM dbo.EWP_WARNING_LOG
    WHERE (@IncludeAcknowledged = 1 OR IsAcknowledged = 0)
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
      AND (@WarningType IS NULL OR WarningType = @WarningType)
      AND (@FromDate IS NULL OR FirstDetectedAt >= @FromDate)
      AND (@ToDate   IS NULL OR FirstDetectedAt <= @ToDate);

    SELECT Id, WarningType, Severity, Title, Message, EntityType, EntityId,
           CreatedAt, FirstDetectedAt, IsAcknowledged, AcknowledgedBy, AcknowledgedAt,
           StatusCode, FirstViewedAt, LastViewedAt, ViewedBy, ViewCount
    FROM dbo.EWP_WARNING_LOG
    WHERE (@IncludeAcknowledged = 1 OR IsAcknowledged = 0)
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
      AND (@WarningType IS NULL OR WarningType = @WarningType)
      AND (@FromDate IS NULL OR FirstDetectedAt >= @FromDate)
      AND (@ToDate   IS NULL OR FirstDetectedAt <= @ToDate)
    ORDER BY IsAcknowledged ASC,
             CASE Severity WHEN 'CRITICAL' THEN 0 WHEN 'WARNING' THEN 1 ELSE 2 END,
             CreatedAt DESC
    OFFSET (@PageNumber - 1) * @PageSize ROWS
    FETCH NEXT @PageSize ROWS ONLY;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 9) EWP_GetWarningsSummary — dashboard'un TEK istekte ihtiyaç duyduğu
--    özet + kategori kırılımı (tam listeyi çekmeden).
-- ─────────────────────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_GetWarningsSummary
AS
BEGIN
    SET NOCOUNT ON;
    -- Sonuç seti 1: toplamlar
    SELECT
        SUM(CASE WHEN IsAcknowledged = 0 THEN 1 ELSE 0 END) AS ActiveCount,
        SUM(CASE WHEN IsAcknowledged = 0 AND Severity = 'CRITICAL' THEN 1 ELSE 0 END) AS CriticalCount,
        SUM(CASE WHEN IsAcknowledged = 0 AND Severity = 'WARNING'  THEN 1 ELSE 0 END) AS WarningCount,
        SUM(CASE WHEN IsAcknowledged = 0 AND Severity = 'INFO'     THEN 1 ELSE 0 END) AS InfoCount
    FROM dbo.EWP_WARNING_LOG;

    -- Sonuç seti 2: tip bazlı kırılım (sadece aktif olanlar)
    SELECT WarningType, COUNT(*) AS ActiveCount
    FROM dbo.EWP_WARNING_LOG
    WHERE IsAcknowledged = 0
    GROUP BY WarningType;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 10) KDV-HARİÇ kâr marjı düzeltmesi
--
--     Doğrulanan gerçek şema (SMSUIT_DAU, salt-okunur, sadece kolon adları):
--       STK_CARD.COST                          — maliyet (VAT_INCLUDED bayrağı
--                                                  YOK; standart muhasebe
--                                                  varsayımıyla maliyet zaten
--                                                  KDV hariçtir)
--       STK_CARD.VAT_PERCENT, CURRENCY_CODE
--       STK_PRICE_GROUP_DETAIL.SPECIAL_PRICE, SPECIAL_PRICE_VAT_INCLUDED,
--                               SPECIAL_PRICE_CURRENCY_CODE
--       CURRENCY_EXCHANGE.BASE_CURRENCY/TARGET_CURRENCY/BUYING_PRICE
--
--     NOT (dürüstlük notu): Döviz çevrimi için BUYING_PRICE kullanılmıştır
--     (yabancı para tutarını yerel maliyet para birimine çevirirken muhafazakâr
--     taraf) — muhasebe ekibiniz SELLING_RICE'ı tercih ediyorsa bu proc'ta
--     tek satır değişir (aşağıda işaretli). CURRENCY_EXCHANGE'te ilgili kur
--     satırı yoksa (0 satır dönerse) para birimi çevrimi ATLANIR ve
--     karşılaştırma ham (çevrilmemiş) tutarlarla yapılır — bu durumda
--     sonuç Title alanında açıkça "(döviz kuru bulunamadı)" diye işaretlenir,
--     sessizce yanlış bir sonuç ASLA üretilmez.
-- ─────────────────────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_SatisFiyatMaliyetKarsilastirma
    @MinMarjiYuzdesi FLOAT = 10.0
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'STK_PRICE_GROUP_DETAIL') RETURN;

    ;WITH Net AS (
        SELECT
            d.BARCODE,
            d.PRICE_GROUP_CODE,
            g.PRICE_GROUP_NAME,
            d.SPECIAL_PRICE,
            c.COST,
            c.EXPLANATION AS UrunAdi,
            -- 1) KDV hariç fiyat
            CASE WHEN d.SPECIAL_PRICE_VAT_INCLUDED = 1 AND c.VAT_PERCENT > 0
                 THEN d.SPECIAL_PRICE / (1 + c.VAT_PERCENT / 100.0)
                 ELSE d.SPECIAL_PRICE END AS NetPriceRaw,
            -- 2) Döviz kuru (varsa) — SPECIAL_PRICE_CURRENCY_CODE'dan STK_CARD.CURRENCY_CODE'a
            fx.BUYING_PRICE AS FxRate,
            d.SPECIAL_PRICE_CURRENCY_CODE,
            c.CURRENCY_CODE AS CostCurrencyCode
        FROM dbo.STK_PRICE_GROUP_DETAIL d
        JOIN dbo.STK_CARD c ON c.BARCODES = d.BARCODE
        LEFT JOIN dbo.STK_PRICE_GROUP g ON g.PRICE_GROUP_CODE = d.PRICE_GROUP_CODE
        LEFT JOIN dbo.CURRENCY_EXCHANGE fx
               ON fx.BASE_CURRENCY = d.SPECIAL_PRICE_CURRENCY_CODE
              AND fx.TARGET_CURRENCY = c.CURRENCY_CODE
        WHERE c.COST > 0 AND d.SPECIAL_PRICE > 0
    ),
    Calc AS (
        SELECT *,
            CASE
                WHEN SPECIAL_PRICE_CURRENCY_CODE = CostCurrencyCode THEN NetPriceRaw
                WHEN FxRate IS NOT NULL THEN NetPriceRaw * FxRate
                ELSE NetPriceRaw -- kur bulunamadı: çevrilmeden kullanılır, Title'da işaretlenir
            END AS NetPriceConverted,
            -- T-SQL, ham bir boole yüklemini doğrudan sütun değeri olarak
            -- kabul etmez (bu ilk denemede gerçek bir sözdizimi hatasıydı,
            -- SMSUIT_TEST1'e karşı çalıştırılıp doğrulanarak düzeltildi) —
            -- CASE WHEN'e sarılması zorunlu.
            CASE WHEN SPECIAL_PRICE_CURRENCY_CODE <> CostCurrencyCode AND FxRate IS NULL
                 THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END AS FxMissing
        FROM Net
    )
    SELECT
        BARCODE, PRICE_GROUP_CODE, PRICE_GROUP_NAME,
        SPECIAL_PRICE AS FiyatGrubuFiyatiKdvDahilOlabilir,
        NetPriceConverted AS FiyatGrubuFiyatiKdvHaric,
        COST AS Maliyet,
        UrunAdi,
        CASE WHEN COST > 0 THEN (NetPriceConverted - COST) / COST * 100.0 ELSE NULL END AS KarMarjiYuzde,
        CASE WHEN NetPriceConverted < COST THEN 'CRITICAL'
             WHEN COST > 0 AND (NetPriceConverted - COST) / COST * 100.0 < @MinMarjiYuzdesi THEN 'WARNING'
             ELSE NULL END AS Severity,
        FxMissing
    FROM Calc
    WHERE NetPriceConverted < COST
       OR (COST > 0 AND (NetPriceConverted - COST) / COST * 100.0 < @MinMarjiYuzdesi);
END
GO

-- EWP_PeriodicRescan'in fiyat grubu bölümünü aynı KDV-hariç mantığıyla değiştir.
-- NOT: Bu, sadece bu proc'u günceller; @PriceMarginChecksEnabled bayrağını
-- (gerçek-zamanlı TRG_EWP_PRICEGROUP tetikleyicisinde) tekrar AÇMAK ayrı,
-- bilinçli bir karardır — o tetikleyici dosyası (sql/04_realtime_triggers.sql)
-- bu handoff paketinde YOK, dolayısıyla oradaki mantığın da aynı şekilde
-- güncellenmesi gerektiği ayrıca not edilmelidir (bkz. dosya sonu TODO).
CREATE OR ALTER PROCEDURE dbo.EWP_PeriodicRescan
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;

    DECLARE @StockWarningThreshold INT, @MinMarginPercent FLOAT;
    SELECT @StockWarningThreshold = StockWarningThreshold, @MinMarginPercent = MinMarginPercent
    FROM dbo.EWP_THRESHOLDS WHERE Id = 1;
    IF @StockWarningThreshold IS NULL RETURN;

    -- Düşük / negatif stok
    IF EXISTS (SELECT 1 FROM sys.tables WHERE name = 'STOCK_DEPOT_QUANTITY')
    BEGIN TRY
        DECLARE @Barcode VARCHAR(100), @ProdName NVARCHAR(200), @Stock DECIMAL(18,4);
        DECLARE @Sev VARCHAR(20), @Titl NVARCHAR(200), @WType VARCHAR(50), @Msg NVARCHAR(1000);

        DECLARE curStock CURSOR LOCAL FAST_FORWARD FOR
            SELECT BARCODE, MAX(EXPLANATION), SUM(IN_QUANTITY) - SUM(OUT_QUANTITY)
            FROM dbo.STOCK_DEPOT_QUANTITY
            GROUP BY BARCODE
            HAVING SUM(IN_QUANTITY) - SUM(OUT_QUANTITY) < @StockWarningThreshold;
        OPEN curStock;
        FETCH NEXT FROM curStock INTO @Barcode, @ProdName, @Stock;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @WType = CASE WHEN @Stock < 0 THEN 'NEGATIVE_STOCK' ELSE 'LOW_STOCK' END;
            SET @Sev   = CASE WHEN @Stock < 0 THEN 'CRITICAL' ELSE 'WARNING' END;
            SET @Titl  = CASE WHEN @Stock < 0 THEN N'Stok eksiye düştü' ELSE N'Minimum stok seviyesinin altında' END;
            SET @Msg   = CONCAT(ISNULL(@ProdName, @Barcode), N': mevcut stok ', @Stock,
                                N' (eşik ', @StockWarningThreshold, N') [periyodik tarama]');
            EXEC dbo.EWP_LogWarning
                @WarningType = @WType, @Severity = @Sev, @Title = @Titl, @Message = @Msg,
                @EntityType = 'STOCK', @EntityId = @Barcode,
                @SourceView = 'EWP_PeriodicRescan', @SourceRecordId = @Barcode;
            FETCH NEXT FROM curStock INTO @Barcode, @ProdName, @Stock;
        END
        CLOSE curStock; DEALLOCATE curStock;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','curStock') >= -1
        BEGIN
            IF CURSOR_STATUS('local','curStock') = 1 CLOSE curStock;
            DEALLOCATE curStock;
        END
    END CATCH

    -- Cari risk (kredi limiti aşımı)
    IF EXISTS (SELECT 1 FROM sys.views WHERE name = 'CURRENT_CARD_VIEW')
    BEGIN TRY
        DECLARE @CurCode VARCHAR(50), @CustName NVARCHAR(200), @Balance DECIMAL(18,4), @CreditLimit DECIMAL(18,4);
        DECLARE curRisk CURSOR LOCAL FAST_FORWARD FOR
            SELECT CARİ_KODU, CARİ_İSMİ, BAKİYE, KREDİ_LİMİTİ
            FROM dbo.CURRENT_CARD_VIEW
            WHERE KREDİ_LİMİTİ > 0 AND BAKİYE > KREDİ_LİMİTİ;
        OPEN curRisk;
        FETCH NEXT FROM curRisk INTO @CurCode, @CustName, @Balance, @CreditLimit;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @Msg = CONCAT(ISNULL(@CustName, @CurCode), N': bakiye ', @Balance,
                              N', kredi limiti ', @CreditLimit, N' [periyodik tarama]');
            EXEC dbo.EWP_LogWarning
                @WarningType = 'CUSTOMER_RISK', @Severity = 'CRITICAL',
                @Title = N'Cari kredi limiti aşıldı', @Message = @Msg,
                @EntityType = 'CUSTOMER', @EntityId = @CurCode,
                @SourceView = 'EWP_PeriodicRescan', @SourceRecordId = @CurCode;
            FETCH NEXT FROM curRisk INTO @CurCode, @CustName, @Balance, @CreditLimit;
        END
        CLOSE curRisk; DEALLOCATE curRisk;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','curRisk') >= -1
        BEGIN
            IF CURSOR_STATUS('local','curRisk') = 1 CLOSE curRisk;
            DEALLOCATE curRisk;
        END
    END CATCH

    -- Fiyat grubu anomalisi — ARTIK KDV-HARİÇ + döviz-çevrimli
    IF EXISTS (SELECT 1 FROM sys.tables WHERE name = 'STK_PRICE_GROUP_DETAIL') AND @MinMarginPercent IS NOT NULL
    BEGIN TRY
        DECLARE @PgBarcode VARCHAR(100), @PgGroupCode VARCHAR(50), @PgNetPrice DECIMAL(18,4),
                @PgCost DECIMAL(18,4), @PgProdName NVARCHAR(200), @PgGroupName NVARCHAR(200),
                @PgEntId VARCHAR(150), @PgFxMissing BIT;
        DECLARE curPg CURSOR LOCAL FAST_FORWARD FOR
            SELECT
                d.BARCODE, d.PRICE_GROUP_CODE,
                CASE
                    WHEN d.SPECIAL_PRICE_CURRENCY_CODE = c.CURRENCY_CODE THEN
                        CASE WHEN d.SPECIAL_PRICE_VAT_INCLUDED = 1 AND c.VAT_PERCENT > 0
                             THEN d.SPECIAL_PRICE / (1 + c.VAT_PERCENT / 100.0) ELSE d.SPECIAL_PRICE END
                    WHEN fx.BUYING_PRICE IS NOT NULL THEN
                        (CASE WHEN d.SPECIAL_PRICE_VAT_INCLUDED = 1 AND c.VAT_PERCENT > 0
                              THEN d.SPECIAL_PRICE / (1 + c.VAT_PERCENT / 100.0) ELSE d.SPECIAL_PRICE END) * fx.BUYING_PRICE
                    ELSE
                        CASE WHEN d.SPECIAL_PRICE_VAT_INCLUDED = 1 AND c.VAT_PERCENT > 0
                             THEN d.SPECIAL_PRICE / (1 + c.VAT_PERCENT / 100.0) ELSE d.SPECIAL_PRICE END
                END AS NetPriceConverted,
                c.COST, c.EXPLANATION, g.PRICE_GROUP_NAME,
                CAST(CASE WHEN d.SPECIAL_PRICE_CURRENCY_CODE <> c.CURRENCY_CODE AND fx.BUYING_PRICE IS NULL THEN 1 ELSE 0 END AS BIT)
            FROM dbo.STK_PRICE_GROUP_DETAIL d
            JOIN dbo.STK_CARD c ON c.BARCODES = d.BARCODE
            LEFT JOIN dbo.STK_PRICE_GROUP g ON g.PRICE_GROUP_CODE = d.PRICE_GROUP_CODE
            LEFT JOIN dbo.CURRENCY_EXCHANGE fx
                   ON fx.BASE_CURRENCY = d.SPECIAL_PRICE_CURRENCY_CODE AND fx.TARGET_CURRENCY = c.CURRENCY_CODE
            WHERE c.COST > 0 AND d.SPECIAL_PRICE > 0;
        OPEN curPg;
        FETCH NEXT FROM curPg INTO @PgBarcode, @PgGroupCode, @PgNetPrice, @PgCost, @PgProdName, @PgGroupName, @PgFxMissing;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @PgEntId = CONCAT(@PgBarcode, '_', @PgGroupCode);
            DECLARE @FxNote NVARCHAR(50) = CASE WHEN @PgFxMissing = 1 THEN N' (döviz kuru bulunamadı)' ELSE N'' END;
            IF @PgNetPrice < @PgCost
            BEGIN
                SET @Msg = CONCAT(ISNULL(@PgProdName,@PgBarcode), N' (', @PgBarcode, N'): grup ', ISNULL(@PgGroupName,@PgGroupCode),
                                  N' KDV hariç fiyat ', CAST(@PgNetPrice AS DECIMAL(18,2)), N', maliyet ', @PgCost,
                                  N' [periyodik tarama]', @FxNote);
                EXEC dbo.EWP_LogWarning
                    @WarningType = 'PRICE_GROUP_ANOMALY', @Severity = 'CRITICAL',
                    @Title = N'Fiyat grubu fiyatı maliyetin altında (KDV hariç)', @Message = @Msg,
                    @EntityType = 'PRICE_GROUP', @EntityId = @PgEntId,
                    @SourceView = 'EWP_PeriodicRescan', @SourceRecordId = @PgBarcode;
            END
            ELSE
            BEGIN
                DECLARE @PgMargin DECIMAL(18,4) = (@PgNetPrice - @PgCost) / @PgCost * 100.0;
                IF @PgMargin < @MinMarginPercent
                BEGIN
                    SET @Msg = CONCAT(ISNULL(@PgProdName,@PgBarcode), N' (', @PgBarcode, N'): grup ', ISNULL(@PgGroupName,@PgGroupCode),
                                      N' KDV hariç kâr marjı %', CAST(@PgMargin AS DECIMAL(10,1)),
                                      N' (eşik %', CAST(@MinMarginPercent AS INT), N') [periyodik tarama]', @FxNote);
                    EXEC dbo.EWP_LogWarning
                        @WarningType = 'PRICE_GROUP_ANOMALY', @Severity = 'WARNING',
                        @Title = N'Fiyat grubu düşük kâr marjı (KDV hariç)', @Message = @Msg,
                        @EntityType = 'PRICE_GROUP', @EntityId = @PgEntId,
                        @SourceView = 'EWP_PeriodicRescan', @SourceRecordId = @PgBarcode;
                END
            END
            FETCH NEXT FROM curPg INTO @PgBarcode, @PgGroupCode, @PgNetPrice, @PgCost, @PgProdName, @PgGroupName, @PgFxMissing;
        END
        CLOSE curPg; DEALLOCATE curPg;
    END TRY
    BEGIN CATCH
        IF CURSOR_STATUS('local','curPg') >= -1
        BEGIN
            IF CURSOR_STATUS('local','curPg') = 1 CLOSE curPg;
            DEALLOCATE curPg;
        END
    END CATCH
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- DOSYA SONU — YAPILMASI GEREKEN AMA BU DOSYANIN KAPSAMI DIŞINDA KALANLAR
-- ─────────────────────────────────────────────────────────────────────────
-- 1) sql/04_realtime_triggers.sql (bu handoff paketinde YOK) içindeki
--    TRG_EWP_STKLIST_INSERT (LOSS_SALE/LOW_MARGIN bölümü) ve
--    TRG_EWP_PRICEGROUP, yukarıdaki AYNI KDV-hariç + döviz-çevrimli mantıkla
--    güncellenmeli ve ancak ondan sonra @PriceMarginChecksEnabled=1 yapılıp
--    TRG_EWP_PRICEGROUP'taki koşulsuz RETURN kaldırılmalıdır. Bu dosyaya
--    erişimim yok — bu adım o dosyaya sahip olan kişi/ekip tarafından
--    tamamlanmalı.
-- 2) GIGASOFT.FIRMS üzerinde HİÇBİR değişiklik yapılmadı (bilinçli olarak) —
--    IEwpFirmConnectionResolver implementasyonu bu tabloyu SADECE OKUR
--    (bkz. backend_handoff/api/EwpFirmConnectionResolver.cs).
