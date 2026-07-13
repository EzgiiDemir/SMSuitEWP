-- 06_dynamic_rescan_and_provisioning.sql
-- master DB'de BİR KEZ çalıştırılır (bu script sadece 192.168.128.208'de
-- deploy edilir — bu sunucudaki TÜM firma DB'lerini otomatik keşfeder).
--
-- Bu script, "yeni firma eklenince manuel iş yapma" gereksinimini karşılar:
--   1) EWP_PeriodicRescanAllFirms — GIGASOFT.FIRMS'e HİÇ bakmaz. Bunun yerine
--      bu SQL Server örneğindeki TÜM veritabanlarını tarar, hangisinde
--      dbo.EWP_THRESHOLDS tablosu VARSA (yani daha önce provision edilmişse)
--      onu tarar. Yeni bir firma provision edildiği anda, bir sonraki
--      çalışmada OTOMATİK olarak dahil olur — kod değişikliği gerekmez.
--   2) EWP_ProvisionNewFirms — GIGASOFT.FIRMS'i okur, bu sunucuda
--      (SERVER_NAME = bu makinenin adresi) barınan ama HENÜZ EWP_THRESHOLDS'u
--      olmayan firma DB'lerini tespit eder ve dbo.EWP_PROVISIONING_LOG'a
--      "NEEDS_PROVISIONING" olarak yazar — gerçek DDL kurulumu (tablo/proc/
--      trigger) qutoperasyon script'i (deploy/Deploy-AllFirms.ps1) tarafından
--      yapılır (bkz. sql/deploy/README.md). Neden T-SQL içinde DDL'i dinamik
--      string olarak kurmuyoruz: trigger'lardaki Türkçe metinler + iç içe
--      tek tırnaklar, dinamik SQL string'i içine gömülünce kaçış (escaping)
--      hatasına çok açık — "hata payı sıfır" hedefiyle çelişir. Onun yerine
--      PowerShell orkestrasyonu, ZATEN TEST EDİLMİŞ .sql dosyalarını olduğu
--      gibi sqlcmd ile çalıştırır — hiçbir DDL yeniden yazılmaz/kopyalanmaz.

USE master;
GO

IF NOT EXISTS (SELECT 1 FROM sys.tables WHERE name = 'EWP_PROVISIONING_LOG' AND schema_id = SCHEMA_ID('dbo'))
BEGIN
    CREATE TABLE dbo.EWP_PROVISIONING_LOG (
        Id         BIGINT IDENTITY(1,1) PRIMARY KEY,
        DbName     SYSNAME       NOT NULL,
        Action     VARCHAR(50)   NOT NULL,   -- NEEDS_PROVISIONING / PROVISIONED / RESCAN_ERROR
        Details    NVARCHAR(2000) NULL,
        CreatedAt  DATETIME      NOT NULL DEFAULT GETDATE()
    );
END
GO

-- ── EWP_PeriodicRescanAllFirms ────────────────────────────────────────────
-- GIGASOFT'a veya FIRMS'e hiç bağımlı değildir — sadece "bu sunucuda EWP
-- objeleri kurulu olan veritabanları"nı tarar. Yeni firma provision edilir
-- edilmez otomatik kapsama girer.
CREATE OR ALTER PROCEDURE dbo.EWP_PeriodicRescanAllFirms
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @db SYSNAME;
    DECLARE @found BIT;
    DECLARE @chk NVARCHAR(MAX);
    DECLARE @rescanSql NVARCHAR(MAX);

    DECLARE curDb CURSOR LOCAL FAST_FORWARD FOR
        SELECT name FROM sys.databases
        WHERE database_id > 4              -- sistem DB'lerini atla (master/tempdb/model/msdb)
          AND state = 0;                    -- sadece ONLINE
    OPEN curDb;
    FETCH NEXT FROM curDb INTO @db;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @found = 0;
        SET @chk = N'SET @f = (SELECT CASE WHEN EXISTS (' +
                   N'SELECT 1 FROM ' + QUOTENAME(@db) + N'.sys.tables WHERE name = ''EWP_THRESHOLDS'') ' +
                   N'THEN 1 ELSE 0 END);';
        BEGIN TRY
            EXEC sp_executesql @chk, N'@f BIT OUTPUT', @f = @found OUTPUT;
        END TRY
        BEGIN CATCH
            SET @found = 0; -- erişilemeyen/bozuk DB ise sessizce atla
        END CATCH

        IF @found = 1
        BEGIN
            SET @rescanSql = N'EXEC ' + QUOTENAME(@db) + N'.dbo.EWP_PeriodicRescan;';
            BEGIN TRY
                EXEC sp_executesql @rescanSql;
            END TRY
            BEGIN CATCH
                INSERT INTO dbo.EWP_PROVISIONING_LOG (DbName, Action, Details)
                VALUES (@db, 'RESCAN_ERROR', ERROR_MESSAGE());
            END CATCH
        END

        FETCH NEXT FROM curDb INTO @db;
    END
    CLOSE curDb; DEALLOCATE curDb;
END
GO

-- ── EWP_ProvisionNewFirms ─────────────────────────────────────────────────
-- GIGASOFT.FIRMS'i okur (bu proc SADECE GIGASOFT'un yaşadığı sunucuda,
-- yani .208'de anlamlıdır), bu sunucuda barınan ama henüz kurulmamış
-- firmaları EWP_PROVISIONING_LOG'a "NEEDS_PROVISIONING" olarak işaretler.
-- Gerçek kurulum sql/deploy/Deploy-AllFirms.ps1 tarafından yapılır.
CREATE OR ALTER PROCEDURE dbo.EWP_ProvisionNewFirms
    @ThisServerAddress NVARCHAR(200) = N'192.168.128.208'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @db SYSNAME, @found BIT, @chk NVARCHAR(MAX);

    DECLARE curFirm CURSOR LOCAL FAST_FORWARD FOR
        SELECT DISTINCT DB_NAME
        FROM GIGASOFT.dbo.FIRMS
        WHERE ACTIVE = 1
          AND LTRIM(RTRIM(SERVER_NAME)) = @ThisServerAddress
          AND DB_NAME IS NOT NULL AND DB_NAME <> '';
    OPEN curFirm;
    FETCH NEXT FROM curFirm INTO @db;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF DB_ID(@db) IS NOT NULL
        BEGIN
            SET @found = 0;
            SET @chk = N'SET @f = (SELECT CASE WHEN EXISTS (' +
                       N'SELECT 1 FROM ' + QUOTENAME(@db) + N'.sys.tables WHERE name = ''EWP_THRESHOLDS'') ' +
                       N'THEN 1 ELSE 0 END);';
            EXEC sp_executesql @chk, N'@f BIT OUTPUT', @f = @found OUTPUT;

            IF @found = 0 AND NOT EXISTS (
                SELECT 1 FROM dbo.EWP_PROVISIONING_LOG
                WHERE DbName = @db AND Action = 'NEEDS_PROVISIONING'
                  AND CreatedAt > DATEADD(HOUR, -24, GETDATE()))
            BEGIN
                INSERT INTO dbo.EWP_PROVISIONING_LOG (DbName, Action, Details)
                VALUES (@db, 'NEEDS_PROVISIONING', 'GIGASOFT.FIRMS''te aktif ama EWP objeleri henüz kurulu değil.');
            END
        END
        FETCH NEXT FROM curFirm INTO @db;
    END
    CLOSE curFirm; DEALLOCATE curFirm;
END
GO
