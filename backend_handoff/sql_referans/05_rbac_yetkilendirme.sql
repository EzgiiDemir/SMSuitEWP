-- 05_yetki_filtreli_sorgular.sql  (eski adı: 05_rbac_yetkilendirme.sql)
--
-- ⚠️ TASLAK — ONAY BEKLİYOR. Gerekçe: ../TALEP_LISTESI.md §2 ve §3. Hiçbir
-- üretim veritabanında ÇALIŞTIRILMADI, sadece SMSUIT_TEST1'de doğrulandı.
--
-- REVİZE EDİLDİ (07.07.2026 — RBAC kararı sonrası): Bu dosyanın önceki
-- sürümü EWP'ye özel yeni rol/izin tabloları (EWP_ROLE_MAP,
-- EWP_ROLE_ALLOWED_TYPES, EWP_USER_CUSTOM_TYPES) ve bir EWP_ResolveUserRole
-- prosedürü içeriyordu. Karar netleşti: "Vendor'ın mevcut yetkilendirme
-- yapısı kullanılacaktır... EWP için ayrı bir yetkilendirme modeli
-- oluşturulmayacaktır." Bu yüzden o tablolar/prosedür TAMAMEN KALDIRILDI.
--
-- Rol/izin çözümlemesi artık HİÇBİR SQL nesnesi gerektirmiyor — doğrudan
-- GIGASOFT'ta zaten var olan USER_GROUPS ve USER_PROGRAMS tabloları
-- ../api/EwpRoleResolver.cs içinde düz bir SELECT ile okunuyor (bkz. o
-- dosyanın başlığındaki DOĞRULANMAYAN VARSAYIM notu — tablolar şu an boş,
-- eşleme önerisi backend onayı bekliyor).
--
-- Bu dosyada KALAN tek şey, RBAC'tan bağımsız, sayfalama/filtreleme
-- talebiyle ilgili (bkz. TALEP_LISTESI.md §2): API'nin EwpRoleResolver'dan
-- aldığı "izinli tip kodları" listesini bir CSV parametresi olarak mevcut
-- sorgu prosedürlerine geçirebilmesi için küçük bir yardımcı fonksiyon +
-- bu parametreyi kabul eden sorgu prosedürleri. @AllowedTypesCsv=NULL
-- verilirse davranış AYNEN eskisi gibi kalır (geriye dönük uyumlu).
--
-- HER FİRMA DB'sinde çalıştırılır (04_dinamik_yapi_ve_duzeltmeler.sql'in
-- ÜZERİNE eklenir). GIGASOFT'a DOKUNMAZ.

-- ─────────────────────────────────────────────────────────────────────────
-- 1) Taşınabilir CSV->tablo yardımcı fonksiyonu (STRING_SPLIT'in eski
--    uyumluluk düzeylerinde çalışmadığı zaten SMSUIT_TEST1'de kanıtlandı —
--    bkz. 04. Aynı XML tabanlı, .nodes() için QUOTED_IDENTIFIER ON gereken
--    teknik burada da tekrar kullanılıyor.)
-- ─────────────────────────────────────────────────────────────────────────
SET QUOTED_IDENTIFIER ON;
GO
CREATE OR ALTER FUNCTION dbo.EWP_SplitCsv (@Csv NVARCHAR(MAX))
RETURNS @Result TABLE (Value VARCHAR(50))
AS
BEGIN
    IF @Csv IS NOT NULL AND LEN(@Csv) > 0
    BEGIN
        DECLARE @xml XML = CAST('<i>' + REPLACE(@Csv, ',', '</i><i>') + '</i>' AS XML);
        INSERT INTO @Result (Value)
        SELECT LTRIM(RTRIM(T.c.value('.', 'VARCHAR(50)')))
        FROM @xml.nodes('/i') AS T(c);
    END
    RETURN;
END
GO

-- ─────────────────────────────────────────────────────────────────────────
-- 2) Mevcut sorgu prosedürlerini isteğe bağlı @AllowedTypesCsv parametresiyle
--    genişlet — NULL verilirse davranış AYNEN korunur (geriye dönük uyumlu).
-- ─────────────────────────────────────────────────────────────────────────
CREATE OR ALTER PROCEDURE dbo.EWP_GetActiveWarnings
    @OnlyCritical     BIT           = 0,
    @FromDate         DATETIME      = NULL,
    @ToDate           DATETIME      = NULL,
    @AllowedTypesCsv  NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT Id, WarningType, Severity, Title, Message,
           EntityType, EntityId, SourceView, SourceRecordId,
           CreatedAt, FirstDetectedAt, IsAcknowledged, AcknowledgedBy, AcknowledgedAt,
           StatusCode, FirstViewedAt, LastViewedAt, ViewedBy, ViewCount
    FROM dbo.EWP_WARNING_LOG
    WHERE IsAcknowledged = 0
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
      AND (@FromDate IS NULL OR FirstDetectedAt >= @FromDate)
      AND (@ToDate   IS NULL OR FirstDetectedAt <= @ToDate)
      AND (@AllowedTypesCsv IS NULL OR WarningType IN (SELECT Value FROM dbo.EWP_SplitCsv(@AllowedTypesCsv)))
    ORDER BY CreatedAt DESC;
END
GO

CREATE OR ALTER PROCEDURE dbo.EWP_GetActiveWarningsPaged
    @OnlyCritical        BIT           = 0,
    @FromDate            DATETIME      = NULL,
    @ToDate              DATETIME      = NULL,
    @WarningType         VARCHAR(50)   = NULL,
    @IncludeAcknowledged BIT           = 0,
    @PageNumber          INT           = 1,
    @PageSize            INT           = 50,
    @AllowedTypesCsv     NVARCHAR(MAX) = NULL,
    @TotalCount          INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF @PageNumber < 1 SET @PageNumber = 1;
    IF @PageSize < 1 OR @PageSize > 500 SET @PageSize = 50;

    SELECT @TotalCount = COUNT(*)
    FROM dbo.EWP_WARNING_LOG
    WHERE (@IncludeAcknowledged = 1 OR IsAcknowledged = 0)
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
      AND (@WarningType IS NULL OR WarningType = @WarningType)
      AND (@FromDate IS NULL OR FirstDetectedAt >= @FromDate)
      AND (@ToDate   IS NULL OR FirstDetectedAt <= @ToDate)
      AND (@AllowedTypesCsv IS NULL OR WarningType IN (SELECT Value FROM dbo.EWP_SplitCsv(@AllowedTypesCsv)));

    SELECT Id, WarningType, Severity, Title, Message, EntityType, EntityId,
           CreatedAt, FirstDetectedAt, IsAcknowledged, AcknowledgedBy, AcknowledgedAt,
           StatusCode, FirstViewedAt, LastViewedAt, ViewedBy, ViewCount
    FROM dbo.EWP_WARNING_LOG
    WHERE (@IncludeAcknowledged = 1 OR IsAcknowledged = 0)
      AND (@OnlyCritical = 0 OR Severity = 'CRITICAL')
      AND (@WarningType IS NULL OR WarningType = @WarningType)
      AND (@FromDate IS NULL OR FirstDetectedAt >= @FromDate)
      AND (@ToDate   IS NULL OR FirstDetectedAt <= @ToDate)
      AND (@AllowedTypesCsv IS NULL OR WarningType IN (SELECT Value FROM dbo.EWP_SplitCsv(@AllowedTypesCsv)))
    ORDER BY IsAcknowledged ASC,
             CASE Severity WHEN 'CRITICAL' THEN 0 WHEN 'WARNING' THEN 1 ELSE 2 END,
             CreatedAt DESC
    OFFSET (@PageNumber - 1) * @PageSize ROWS
    FETCH NEXT @PageSize ROWS ONLY;
END
GO

CREATE OR ALTER PROCEDURE dbo.EWP_GetWarningsSummary
    @AllowedTypesCsv NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        SUM(CASE WHEN IsAcknowledged = 0 THEN 1 ELSE 0 END) AS ActiveCount,
        SUM(CASE WHEN IsAcknowledged = 0 AND Severity = 'CRITICAL' THEN 1 ELSE 0 END) AS CriticalCount,
        SUM(CASE WHEN IsAcknowledged = 0 AND Severity = 'WARNING'  THEN 1 ELSE 0 END) AS WarningCount,
        SUM(CASE WHEN IsAcknowledged = 0 AND Severity = 'INFO'     THEN 1 ELSE 0 END) AS InfoCount
    FROM dbo.EWP_WARNING_LOG
    WHERE (@AllowedTypesCsv IS NULL OR WarningType IN (SELECT Value FROM dbo.EWP_SplitCsv(@AllowedTypesCsv)));

    SELECT WarningType, COUNT(*) AS ActiveCount
    FROM dbo.EWP_WARNING_LOG
    WHERE IsAcknowledged = 0
      AND (@AllowedTypesCsv IS NULL OR WarningType IN (SELECT Value FROM dbo.EWP_SplitCsv(@AllowedTypesCsv)))
    GROUP BY WarningType;
END
GO
