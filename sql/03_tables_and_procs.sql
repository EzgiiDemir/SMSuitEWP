-- 03_tables_and_procs.sql
-- HER firma DB'sinde çalıştırılır (SMSUIT, SMSUIT_DAU, SMSUIT_EREL, ...).
-- Kaynak: eski EwpLocalApi/Ewp/SetupController.cs -> BuildSetupStatements().
-- Standart eşik değerleri burada sabitlenmiştir (Ayarlar ekranındaki "Sıfırla"
-- ile aynı set): MinMargin=10, MaxDiscount=20, MaxCancels=3, InvDiff=3,
-- StockWarn=5, BankAnomalyMultiplier=8, PriceTolerance=3.
-- NOT (06.07.2026): InvDiff ve PriceTolerance canlı SMSUIT_DAU verisiyle
-- kalibre edildi — eski değerler (1 / %0.5) tek günde 19.500+ uyarı üretti.

-- ── 1) EWP_WARNING_LOG ──────────────────────────────────────────────────
-- İki ayrı tarih alanı vardır:
--   CreatedAt       -> "son ne zaman hâlâ geçerli olduğu doğrulandı" — her
--                      yeniden tespitte bugüne yenilenir. Bildirim ("bugün
--                      yeni mi") mantığı BUNU kullanır.
--   FirstDetectedAt -> "ilk ne zaman ortaya çıktı" — asla değişmez. Uyarılar
--                      ekranındaki tarih filtresi BUNU kullanır.
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_WARNING_LOG')
BEGIN
    CREATE TABLE dbo.EWP_WARNING_LOG (
        Id               BIGINT IDENTITY(1,1) PRIMARY KEY,
        WarningType      VARCHAR(50)    NOT NULL,
        Severity         VARCHAR(20)    NOT NULL,
        Title            NVARCHAR(200)  NOT NULL,
        Message          NVARCHAR(1000) NOT NULL,
        EntityType       VARCHAR(50)    NULL,
        EntityId         VARCHAR(100)   NULL,
        SourceView       VARCHAR(100)   NULL,
        SourceRecordId   VARCHAR(100)   NULL,
        CreatedAt        DATETIME       NOT NULL CONSTRAINT DF_EWP_LOG_CreatedAt DEFAULT (GETDATE()),
        FirstDetectedAt  DATETIME       NOT NULL CONSTRAINT DF_EWP_LOG_FirstDet   DEFAULT (GETDATE()),
        IsAcknowledged   BIT            NOT NULL CONSTRAINT DF_EWP_LOG_IsAck     DEFAULT (0),
        AcknowledgedBy   VARCHAR(50)    NULL,
        AcknowledgedAt   DATETIME       NULL
    );
    CREATE INDEX IX_EWP_LOG_Active ON dbo.EWP_WARNING_LOG (IsAcknowledged, Severity, CreatedAt DESC);
    CREATE INDEX IX_EWP_LOG_Entity ON dbo.EWP_WARNING_LOG (EntityType, EntityId);
END
GO

-- Daha önce kurulmuş DB'lerde FirstDetectedAt eksikse ekle
IF NOT EXISTS (
    SELECT 1 FROM sys.columns
    WHERE object_id = OBJECT_ID('dbo.EWP_WARNING_LOG') AND name = 'FirstDetectedAt')
BEGIN
    ALTER TABLE dbo.EWP_WARNING_LOG
        ADD FirstDetectedAt DATETIME NOT NULL CONSTRAINT DF_EWP_LOG_FirstDet DEFAULT (GETDATE());
END
GO

-- ── 2) EWP_THRESHOLDS ────────────────────────────────────────────────────
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS')
BEGIN
    CREATE TABLE dbo.EWP_THRESHOLDS (
        Id                          INT           NOT NULL PRIMARY KEY,
        MinMarginPercent            FLOAT         NOT NULL,
        MaxDiscountPercent          FLOAT         NOT NULL,
        ManualPriceTolerancePercent FLOAT         NOT NULL,
        MaxCancelsPerUserPerDay     INT           NOT NULL,
        InventoryDiffThreshold      FLOAT         NOT NULL,
        StockWarningThreshold       INT           NOT NULL,
        BankAnomalyMultiplier       FLOAT         NOT NULL,
        SaleDocumentTypes           VARCHAR(200)  NOT NULL,
        UpdatedAt                   DATETIME      NOT NULL DEFAULT GETDATE()
    );
    -- STANDART varsayılanlar — Ayarlar ekranındaki "Sıfırla" ile birebir aynı.
    INSERT INTO dbo.EWP_THRESHOLDS
        (Id, MinMarginPercent, MaxDiscountPercent, ManualPriceTolerancePercent,
         MaxCancelsPerUserPerDay, InventoryDiffThreshold, StockWarningThreshold,
         BankAnomalyMultiplier, SaleDocumentTypes)
    VALUES
        (1, 10.0, 20.0, 3.0, 3, 3.0, 5, 8.0, '1,7,9,10,11');
END
GO

-- ── 3) EWP_LogWarning — idempotent kayıt ─────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_LogWarning
    @WarningType    VARCHAR(50),
    @Severity       VARCHAR(20),
    @Title          NVARCHAR(200),
    @Message        NVARCHAR(1000),
    @EntityType     VARCHAR(50)   = NULL,
    @EntityId       VARCHAR(100)  = NULL,
    @SourceView     VARCHAR(100)  = NULL,
    @SourceRecordId VARCHAR(100)  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- Sorun hâlâ geçerliyse CreatedAt bugüne yenilenir (bildirim "bugün yeni
    -- mi" kontrolü için) ama FirstDetectedAt'e DOKUNULMAZ (tarih filtresi
    -- için orijinal tarih korunur).
    IF EXISTS (
        SELECT 1 FROM dbo.EWP_WARNING_LOG
        WHERE WarningType = @WarningType AND IsAcknowledged = 0
          AND ((@EntityId IS NULL AND EntityId IS NULL) OR EntityId = @EntityId)
    )
    BEGIN
        UPDATE dbo.EWP_WARNING_LOG
        SET Severity = @Severity, Title = @Title, Message = @Message, CreatedAt = GETDATE()
        WHERE WarningType = @WarningType AND IsAcknowledged = 0
          AND ((@EntityId IS NULL AND EntityId IS NULL) OR EntityId = @EntityId);
        RETURN;
    END
    INSERT INTO dbo.EWP_WARNING_LOG
        (WarningType, Severity, Title, Message, EntityType, EntityId, SourceView, SourceRecordId)
    VALUES
        (@WarningType, @Severity, @Title, @Message, @EntityType, @EntityId, @SourceView, @SourceRecordId);
END
GO

-- ── 4) EWP_GetActiveWarnings — tarih filtresi FirstDetectedAt üzerinden ──
CREATE OR ALTER PROCEDURE dbo.EWP_GetActiveWarnings
    @OnlyCritical BIT      = 0,
    @FromDate     DATETIME = NULL,
    @ToDate       DATETIME = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT Id, WarningType, Severity, Title, Message,
           EntityType, EntityId, SourceView, SourceRecordId,
           CreatedAt, FirstDetectedAt, IsAcknowledged, AcknowledgedBy, AcknowledgedAt
    FROM dbo.EWP_WARNING_LOG
    WHERE IsAcknowledged = 0
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
      AND (@FromDate IS NULL OR FirstDetectedAt >= @FromDate)
      AND (@ToDate   IS NULL OR FirstDetectedAt <= @ToDate)
    ORDER BY CreatedAt DESC;
END
GO

-- ── 5) EWP_AcknowledgeWarning ─────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_AcknowledgeWarning
    @Id             BIGINT,
    @AcknowledgedBy VARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_WARNING_LOG
    SET IsAcknowledged = 1, AcknowledgedBy = @AcknowledgedBy, AcknowledgedAt = GETDATE()
    WHERE Id = @Id;
    SELECT @@ROWCOUNT AS RowsAffected;
END
GO

-- ── 6) VW_EWP_NEGATIVE_STOCK ──────────────────────────────────────────────
CREATE OR ALTER VIEW dbo.VW_EWP_NEGATIVE_STOCK AS
SELECT BARCODE,
       EXPLANATION       AS ProductName,
       CODE              AS DepotCode,
       DEPOT_EXPLANATION AS DepotName,
       (IN_QUANTITY - OUT_QUANTITY) AS CurrentStock
FROM dbo.STOCK_DEPOT_QUANTITY
WHERE (IN_QUANTITY - OUT_QUANTITY) < 0;
GO

-- ── 7) EWP_LOW_STOCK ──────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_LOW_STOCK
    @MinStockQty INT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SELECT BARCODE,
           MAX(EXPLANATION)                              AS ProductName,
           SUM(IN_QUANTITY) - SUM(OUT_QUANTITY)           AS CurrentStock,
           @MinStockQty                                    AS Threshold,
           CASE WHEN SUM(IN_QUANTITY)-SUM(OUT_QUANTITY)<0
                THEN 'CRITICAL' ELSE 'WARNING' END        AS Severity,
           CASE WHEN SUM(IN_QUANTITY)-SUM(OUT_QUANTITY)<0
                THEN 'NEGATIVE_STOCK' ELSE 'LOW_STOCK' END AS WarningType
    FROM dbo.STOCK_DEPOT_QUANTITY
    GROUP BY BARCODE
    HAVING SUM(IN_QUANTITY) - SUM(OUT_QUANTITY) < @MinStockQty
    ORDER BY CurrentStock ASC;
END
GO

-- ── 8) EWP_SatisFiyatMaliyetKarsilastirma ─────────────────────────────────
-- Fiyat grubu kataloğundaki fiyatların maliyet/marj kontrolü.
-- STK_PRICE_GROUP_DETAIL tablosu yoksa sessizce 0 satır döner.
CREATE OR ALTER PROCEDURE dbo.EWP_SatisFiyatMaliyetKarsilastirma
    @MinMarjiYuzdesi FLOAT = 10.0
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'STK_PRICE_GROUP_DETAIL')
        RETURN;

    SELECT
        d.BARCODE,
        d.PRICE_GROUP_CODE,
        g.PRICE_GROUP_NAME,
        d.SPECIAL_PRICE                                          AS FiyatGrubuFiyati,
        c.COST                                                   AS Maliyet,
        c.EXPLANATION                                            AS UrunAdi,
        CASE WHEN c.COST > 0
             THEN (d.SPECIAL_PRICE - c.COST) / c.COST * 100.0
             ELSE NULL END                                       AS KarMarji,
        CASE WHEN d.SPECIAL_PRICE < c.COST THEN 'CRITICAL'
             WHEN c.COST > 0
               AND (d.SPECIAL_PRICE - c.COST) / c.COST * 100.0 < @MinMarjiYuzdesi
               THEN 'WARNING'
             ELSE NULL END                                       AS Severity
    FROM dbo.STK_PRICE_GROUP_DETAIL d
    JOIN dbo.STK_CARD               c ON c.BARCODES = d.BARCODE
    LEFT JOIN dbo.STK_PRICE_GROUP   g ON g.PRICE_GROUP_CODE = d.PRICE_GROUP_CODE
    WHERE c.COST > 0
      AND d.SPECIAL_PRICE > 0
      AND (
          d.SPECIAL_PRICE < c.COST
          OR (c.COST > 0 AND (d.SPECIAL_PRICE - c.COST) / c.COST * 100.0 < @MinMarjiYuzdesi)
      );
END
GO

-- ── 9) EWP_UpdateThresholds — Ayarlar ekranından çağrılır ─────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_UpdateThresholds
    @MinMarginPercent            FLOAT,
    @MaxDiscountPercent          FLOAT,
    @ManualPriceTolerancePercent FLOAT,
    @MaxCancelsPerUserPerDay     INT,
    @InventoryDiffThreshold      FLOAT,
    @StockWarningThreshold       INT,
    @BankAnomalyMultiplier       FLOAT,
    @SaleDocumentTypes           VARCHAR(200) = '1,7,9,10,11'
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM dbo.EWP_THRESHOLDS WHERE Id = 1)
    BEGIN
        UPDATE dbo.EWP_THRESHOLDS
        SET MinMarginPercent = @MinMarginPercent,
            MaxDiscountPercent = @MaxDiscountPercent,
            ManualPriceTolerancePercent = @ManualPriceTolerancePercent,
            MaxCancelsPerUserPerDay = @MaxCancelsPerUserPerDay,
            InventoryDiffThreshold = @InventoryDiffThreshold,
            StockWarningThreshold = @StockWarningThreshold,
            BankAnomalyMultiplier = @BankAnomalyMultiplier,
            SaleDocumentTypes = @SaleDocumentTypes,
            UpdatedAt = GETDATE()
        WHERE Id = 1;
    END
    ELSE
    BEGIN
        INSERT INTO dbo.EWP_THRESHOLDS
            (Id, MinMarginPercent, MaxDiscountPercent, ManualPriceTolerancePercent,
             MaxCancelsPerUserPerDay, InventoryDiffThreshold, StockWarningThreshold,
             BankAnomalyMultiplier, SaleDocumentTypes)
        VALUES
            (1, @MinMarginPercent, @MaxDiscountPercent, @ManualPriceTolerancePercent,
             @MaxCancelsPerUserPerDay, @InventoryDiffThreshold, @StockWarningThreshold,
             @BankAnomalyMultiplier, @SaleDocumentTypes);
    END
END
GO

-- ── 10) EWP_PeriodicRescan — Agent Job'ın çağırdığı "durum" tipi tarama ──
-- Trigger'ların kaçırabileceği durumları (mevcut düşük stok / cari risk /
-- fiyat grubu anomalisi) periyodik olarak yeniden değerlendirip loglar.
-- Eskiden C# EwpRuleEngineWorker'ın yaptığı işin SQL Server Agent karşılığı.
CREATE OR ALTER PROCEDURE dbo.EWP_PeriodicRescan
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_THRESHOLDS') RETURN;

    DECLARE @StockWarningThreshold INT, @MinMarginPercent FLOAT;
    SELECT @StockWarningThreshold = StockWarningThreshold, @MinMarginPercent = MinMarginPercent
    FROM dbo.EWP_THRESHOLDS WHERE Id = 1;
    IF @StockWarningThreshold IS NULL RETURN;

    -- Düşük / negatif stok — STOCK_DEPOT_QUANTITY her firmada bulunmayabilir
    -- (canlıda doğrulandı: bazı küçük firma DB'lerinde bu modül yok). Diğer
    -- bölümleri etkilememesi için ayrı TRY/CATCH + varlık kontrolü.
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

    -- Cari risk (kredi limiti aşımı) — CURRENT_CARD_VIEW mevcutsa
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

    -- Fiyat grubu anomalisi — DURDURULDU (07.07.2026): (a) şu aşamada
    -- ihtiyaç yok, (b) KDV/kur dönüşümü yapılmadan maliyet karşılaştırması
    -- yapıyor, aynı bilinen sorun. IF 1=0 ile geçici olarak kapatıldı,
    -- gerekirse tekrar açılır.
    IF 1 = 0 AND EXISTS (SELECT 1 FROM sys.tables WHERE name = 'STK_PRICE_GROUP_DETAIL') AND @MinMarginPercent IS NOT NULL
    BEGIN TRY
        DECLARE @PgBarcode VARCHAR(100), @PgGroupCode VARCHAR(50), @PgPrice DECIMAL(18,4),
                @PgCost DECIMAL(18,4), @PgProdName NVARCHAR(200), @PgGroupName NVARCHAR(200), @PgEntId VARCHAR(150);
        DECLARE curPg CURSOR LOCAL FAST_FORWARD FOR
            SELECT d.BARCODE, d.PRICE_GROUP_CODE, d.SPECIAL_PRICE, c.COST, c.EXPLANATION, g.PRICE_GROUP_NAME
            FROM dbo.STK_PRICE_GROUP_DETAIL d
            JOIN dbo.STK_CARD c ON c.BARCODES = d.BARCODE
            LEFT JOIN dbo.STK_PRICE_GROUP g ON g.PRICE_GROUP_CODE = d.PRICE_GROUP_CODE
            WHERE c.COST > 0 AND d.SPECIAL_PRICE > 0
              AND (d.SPECIAL_PRICE < c.COST
                   OR (d.SPECIAL_PRICE - c.COST) / c.COST * 100.0 < @MinMarginPercent);
        OPEN curPg;
        FETCH NEXT FROM curPg INTO @PgBarcode, @PgGroupCode, @PgPrice, @PgCost, @PgProdName, @PgGroupName;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @PgEntId = CONCAT(@PgBarcode, '_', @PgGroupCode);
            IF @PgPrice < @PgCost
            BEGIN
                SET @Msg = CONCAT(ISNULL(@PgProdName,@PgBarcode), N' (', @PgBarcode, N'): grup ', ISNULL(@PgGroupName,@PgGroupCode),
                                  N' fiyatı ', @PgPrice, N', maliyet ', @PgCost, N' [periyodik tarama]');
                EXEC dbo.EWP_LogWarning
                    @WarningType = 'PRICE_GROUP_ANOMALY', @Severity = 'CRITICAL',
                    @Title = N'Fiyat grubu fiyatı maliyetin altında', @Message = @Msg,
                    @EntityType = 'PRICE_GROUP', @EntityId = @PgEntId,
                    @SourceView = 'EWP_PeriodicRescan', @SourceRecordId = @PgBarcode;
            END
            ELSE
            BEGIN
                DECLARE @PgMargin DECIMAL(18,4) = (@PgPrice - @PgCost) / @PgCost * 100.0;
                IF @PgMargin < @MinMarginPercent
                BEGIN
                    SET @Msg = CONCAT(ISNULL(@PgProdName,@PgBarcode), N' (', @PgBarcode, N'): grup ', ISNULL(@PgGroupName,@PgGroupCode),
                                      N' kâr marjı %', CAST(@PgMargin AS DECIMAL(10,1)),
                                      N' (eşik %', CAST(@MinMarginPercent AS INT), N') [periyodik tarama]');
                    EXEC dbo.EWP_LogWarning
                        @WarningType = 'PRICE_GROUP_ANOMALY', @Severity = 'WARNING',
                        @Title = N'Fiyat grubu düşük kâr marjı', @Message = @Msg,
                        @EntityType = 'PRICE_GROUP', @EntityId = @PgEntId,
                        @SourceView = 'EWP_PeriodicRescan', @SourceRecordId = @PgBarcode;
                END
            END
            FETCH NEXT FROM curPg INTO @PgBarcode, @PgGroupCode, @PgPrice, @PgCost, @PgProdName, @PgGroupName;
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
