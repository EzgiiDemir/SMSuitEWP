-- 01_login_and_grants.sql
-- Uygulamanın (Flutter, mssql_connection ile) kullanacağı KISITLI YETKİLİ
-- SQL login. "sa" KULLANILMAZ — cihaz ele geçirilse bile gerçek iş verisi
-- tablolarına (STK_CARD, VOUCHER vb.) erişemez, sadece EWP_* tablolarına ve
-- GIGASOFT.FIRMS'e (salt okunur) erişebilir.

-- ── 1) master DB'de: login'i oluştur (bir kez) ─────────────────────────────
-- ŞİFREYİ DEĞİŞTİRİN — bu sadece örnek/varsayılan değerdir.
USE master;
GO
IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE name = 'smguard_app')
BEGIN
    CREATE LOGIN smguard_app WITH PASSWORD = 'SmGuard#App_2026!', CHECK_POLICY = OFF;
END
GO

-- ── 2) Her firma DB'sinde (SMSUIT, SMSUIT_DAU, SMSUIT_EREL, ...) çalıştırın ─
-- USE <firma_db>; GO  -- önce ilgili veritabanına geçin, sonra:

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'smguard_app')
BEGIN
    CREATE USER smguard_app FOR LOGIN smguard_app;
END
GO
GRANT SELECT, INSERT, UPDATE ON dbo.EWP_WARNING_LOG TO smguard_app;
GRANT SELECT, UPDATE ON dbo.EWP_THRESHOLDS TO smguard_app;
GRANT EXECUTE ON dbo.EWP_LogWarning TO smguard_app;
GRANT EXECUTE ON dbo.EWP_GetActiveWarnings TO smguard_app;
GRANT EXECUTE ON dbo.EWP_AcknowledgeWarning TO smguard_app;
GRANT EXECUTE ON dbo.EWP_LOW_STOCK TO smguard_app;
GRANT EXECUTE ON dbo.EWP_UpdateThresholds TO smguard_app;
GRANT EXECUTE ON dbo.EWP_PeriodicRescan TO smguard_app;
GO

-- ── 3) SADECE paylaşılan ana DB'de (örn. SMSUIT) — EWP_USERS/EWP_AUDIT_LOG buradadır ─
-- USE SMSUIT; GO

GRANT SELECT ON dbo.EWP_USERS TO smguard_app;
GRANT SELECT, INSERT ON dbo.EWP_AUDIT_LOG TO smguard_app;
GRANT EXECUTE ON dbo.EWP_ValidateLogin TO smguard_app;
GRANT EXECUTE ON dbo.EWP_LogAudit TO smguard_app;
GRANT EXECUTE ON dbo.EWP_ChangePassword TO smguard_app;
GRANT EXECUTE ON dbo.EWP_UpdateDisplayName TO smguard_app;
GO

-- ── 4) GIGASOFT DB'de — sadece firma listesini okuyabilsin ─────────────────
-- USE GIGASOFT; GO

IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'smguard_app')
BEGIN
    CREATE USER smguard_app FOR LOGIN smguard_app;
END
GO
GRANT SELECT ON dbo.FIRMS TO smguard_app;
GO
