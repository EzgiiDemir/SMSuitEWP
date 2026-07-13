-- *** SÜPERSEDE EDİLDİ (06.07.2026) — ÇALIŞTIRMAYIN ***
-- Yerine smsuit_ewp/sql/03_tables_and_procs.sql kullanın — FirstDetectedAt
-- kolonu, EWP_THRESHOLDS tablosu ve EWP_UpdateThresholds/EWP_PeriodicRescan
-- prosedürlerini de içeren daha kapsamlı ve zaten deploy edilmiş bir sürüm.
-- Bu dosya sadece tarihçe/referans için duruyor.
-- =====================================================================
-- EWP_WARNING_LOG
--
-- SMSUIT ana tablolarına dokunmayan, EWP'ye özel tek tablo. Tüm uyarı
-- tipleri (stok, fiyat, kâr marjı, cari risk, indirim, iptal, sayım farkı)
-- buraya yazılır. Mobil uygulama SADECE bu tabloyu okur/günceller.
--
-- WarningType ve Severity değerleri Flutter tarafı ile birebir eşleşir
-- (lib/features/warnings/warning_model.dart):
--   WarningType : NEGATIVE_STOCK | LOW_STOCK | LOSS_SALE | LOW_MARGIN
--                 | CUSTOMER_RISK
--   Severity    : CRITICAL | WARNING | INFO
--
-- (Manuel fiyat değişikliği / yüksek iskonto / fiş iptali-anormallik /
--  sayım farkı tipleri de aynı tabloya yazılır; Flutter tarafında henüz
--  ayrı enum değeri yoksa EntityType/Message alanlarıyla ayrıştırılabilir
--  ya da warning_model.dart'a yeni WarningType değerleri eklenir.)
-- =====================================================================
IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_WARNING_LOG')
BEGIN
    CREATE TABLE dbo.EWP_WARNING_LOG (
        Id               BIGINT IDENTITY(1,1) PRIMARY KEY,
        WarningType      VARCHAR(50)    NOT NULL,
        Severity         VARCHAR(20)    NOT NULL,
        Title            NVARCHAR(200)  NOT NULL,
        Message          NVARCHAR(1000) NOT NULL,
        EntityType       VARCHAR(50)    NULL,   -- STOCK | CUSTOMER | VOUCHER | INVENTORY_COUNT
        EntityId         VARCHAR(100)   NULL,   -- Barkod, cari kodu, evrak no, sayım id
        SourceView       VARCHAR(100)   NULL,   -- Hangi prosedür/kuraldan geldiği
        SourceRecordId   VARCHAR(100)   NULL,
        CreatedAt        DATETIME       NOT NULL CONSTRAINT DF_EWP_WARNING_LOG_CreatedAt DEFAULT (GETDATE()),
        IsAcknowledged   BIT            NOT NULL CONSTRAINT DF_EWP_WARNING_LOG_IsAck DEFAULT (0),
        AcknowledgedBy   VARCHAR(50)    NULL,
        AcknowledgedAt   DATETIME       NULL
    );

    CREATE INDEX IX_EWP_WARNING_LOG_Active ON dbo.EWP_WARNING_LOG (IsAcknowledged, Severity, CreatedAt DESC);
    CREATE INDEX IX_EWP_WARNING_LOG_Entity ON dbo.EWP_WARNING_LOG (EntityType, EntityId);
END
GO

-- ── Aynı uyarının her kural taramasında tekrar tekrar eklenmemesi için ──
-- "açık (acknowledge edilmemiş) + aynı WarningType + aynı EntityId" zaten
-- varsa yeni satır eklemez. Rule Engine her taramada bunu çağırır.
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

    IF EXISTS (
        SELECT 1 FROM dbo.EWP_WARNING_LOG
        WHERE WarningType = @WarningType
          AND IsAcknowledged = 0
          AND ((@EntityId IS NULL AND EntityId IS NULL) OR EntityId = @EntityId)
    )
    BEGIN
        -- Mevcut açık uyarıyı güncelle (mesaj/şiddet değişmiş olabilir).
        UPDATE dbo.EWP_WARNING_LOG
        SET Severity = @Severity, Title = @Title, Message = @Message
        WHERE WarningType = @WarningType
          AND IsAcknowledged = 0
          AND ((@EntityId IS NULL AND EntityId IS NULL) OR EntityId = @EntityId);
        RETURN;
    END

    INSERT INTO dbo.EWP_WARNING_LOG
        (WarningType, Severity, Title, Message, EntityType, EntityId, SourceView, SourceRecordId)
    VALUES
        (@WarningType, @Severity, @Title, @Message, @EntityType, @EntityId, @SourceView, @SourceRecordId);
END
GO

CREATE OR ALTER PROCEDURE dbo.EWP_GetActiveWarnings
    @OnlyCritical BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SELECT Id, WarningType, Severity, Title, Message, EntityType, EntityId,
           SourceView, SourceRecordId, CreatedAt, IsAcknowledged, AcknowledgedBy, AcknowledgedAt
    FROM dbo.EWP_WARNING_LOG
    WHERE IsAcknowledged = 0
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
    ORDER BY CreatedAt DESC;
END
GO

CREATE OR ALTER PROCEDURE dbo.EWP_AcknowledgeWarning
    @Id BIGINT,
    @AcknowledgedBy VARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.EWP_WARNING_LOG
    SET IsAcknowledged = 1,
        AcknowledgedBy = @AcknowledgedBy,
        AcknowledgedAt = GETDATE()
    WHERE Id = @Id;

    SELECT @@ROWCOUNT AS RowsAffected;
END
GO
