-- *** SÜPERSEDE EDİLDİ (06.07.2026) — ÇALIŞTIRMAYIN ***
-- Stok uyarıları artık smsuit_ewp/sql/04_realtime_triggers.sql (TRG_EWP_STKLIST_INSERT)
-- ile gerçek zamanlı, ayrıca 03_tables_and_procs.sql (EWP_PeriodicRescan)
-- ile periyodik güvenlik ağı olarak üretiliyor — zaten deploy edilmiş.
-- Bu dosya sadece tarihçe/referans için duruyor.
-- =====================================================================
-- Uyarı 1 (Stok Eksiye Düştü) ve Uyarı 2 (Minimum Stok Altı)
--
-- 2026-06-30: SMSUIT'te zaten var olan dbo.STOCK_DEPOT_QUANTITY view'i
-- temel alınarak basitleştirildi (önceki sürüm STK_LIST/TEMP_REPORT/
-- PRODUCTION_* tablolarını elle UNION ALL ile birleştiriyordu —
-- STOCK_DEPOT_QUANTITY'nin tanımı incelendiğinde AYNI mantığı zaten
-- içerdiği, ÜSTELİK STK_CARD.HIDDEN=0 filtresini ve ürün/depo adı
-- join'lerini de hazır verdiği görüldü). Artık tekerleği yeniden icat
-- etmiyoruz, doğrudan bu view üzerine kuruyoruz.
--
-- WarningType / Severity string değerleri Flutter tarafıyla birebir
-- eşleşir (lib/features/warnings/warning_model.dart):
--   WarningType : NEGATIVE_STOCK | LOW_STOCK
--   Severity    : CRITICAL | WARNING
-- =====================================================================

-- ── VW_EWP_NEGATIVE_STOCK ──────────────────────────────────────────────
-- Sabit görünüm: depo bazında (STOCK_DEPOT_QUANTITY'nin doğal grain'i)
-- stoku eksiye düşen ürünler. Parametre almaz (view olduğu için), SSMS'ten
-- veya başka raporlardan doğrudan sorgulanabilir.
CREATE OR ALTER VIEW dbo.VW_EWP_NEGATIVE_STOCK AS
SELECT
    BARCODE,
    EXPLANATION       AS ProductName,
    CODE              AS DepotCode,
    DEPOT_EXPLANATION AS DepotName,
    (IN_QUANTITY - OUT_QUANTITY) AS CurrentStock
FROM dbo.STOCK_DEPOT_QUANTITY
WHERE (IN_QUANTITY - OUT_QUANTITY) < 0;
GO

-- ── EWP_LOW_STOCK ───────────────────────────────────────────────────────
-- View değil PROSEDÜR: dışarıdan eşik parametresi (@MinStockQty) almamız
-- gerektiği için (SQL Server view'leri parametre alamaz). Firma genelinde
-- (tüm depolar toplanarak) ürün bazında net stok hesaplar.
--   @MinStockQty = 0   -> sadece negatif stok (CRITICAL)
--   @MinStockQty = N>0 -> N'in altındaki tüm stoklar (CRITICAL + WARNING)
CREATE OR ALTER PROCEDURE dbo.EWP_LOW_STOCK
    @MinStockQty INT = 0
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        BARCODE,
        MAX(EXPLANATION) AS ProductName,
        SUM(IN_QUANTITY) - SUM(OUT_QUANTITY) AS CurrentStock,
        @MinStockQty AS Threshold,
        CASE WHEN SUM(IN_QUANTITY) - SUM(OUT_QUANTITY) < 0 THEN 'CRITICAL' ELSE 'WARNING' END AS Severity,
        CASE WHEN SUM(IN_QUANTITY) - SUM(OUT_QUANTITY) < 0 THEN 'NEGATIVE_STOCK' ELSE 'LOW_STOCK' END AS WarningType
    FROM dbo.STOCK_DEPOT_QUANTITY
    GROUP BY BARCODE
    HAVING SUM(IN_QUANTITY) - SUM(OUT_QUANTITY) < @MinStockQty
    ORDER BY CurrentStock ASC;
END
GO
