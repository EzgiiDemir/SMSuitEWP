-- 05_agent_job.sql
-- msdb'de BİR KEZ çalıştırılır (sadece 192.168.128.208'de — GIGASOFT.FIRMS'in
-- yaşadığı ve bu script'in kapsadığı tek sunucu budur).
--
-- ESKİ TASARIM (artık geçerli değil): 3 sabit adım (SMSUIT/SMSUIT_DAU/
-- SMSUIT_EREL) — bu YANLIŞTI: SMSUIT_EREL GIGASOFT.FIRMS'te hiç kayıtlı
-- değil, buna karşın SMSUIT_SAH ve SMSUIT_MENTES (gerçek, aktif firmalar)
-- hiç kapsanmıyordu. Canlı ortamda doğrulandı ve düzeltildi (bkz. sql/README.md).
--
-- YENİ TASARIM: TAMAMEN DİNAMİK, hiçbir firma adı buraya YAZILMAZ:
--   Adım 1 (CmdExec) → deploy/Deploy-AllFirms.ps1: GIGASOFT.FIRMS'i okur,
--     bu sunucuda barınan ama henüz kurulmamış firma varsa otomatik kurar.
--     Yeni bir firma FIRMS'e eklendiğinde kod/script değişikliği GEREKMEZ.
--   Adım 2 (T-SQL) → dbo.EWP_PeriodicRescanAllFirms: FIRMS'e bakmadan, bu
--     sunucudaki TÜM veritabanlarını tarar, EWP objeleri kurulu olanları
--     otomatik tarar (bkz. 06_dynamic_rescan_and_provisioning.sql).
--
-- ÖNKOŞUL: 06_dynamic_rescan_and_provisioning.sql önce çalıştırılmış olmalı.
-- CmdExec adımı SQL Server Agent servis hesabının PowerShell çalıştırabilmesini
-- ve `sql/` klasörünün bu sunucuda erişilebilir bir yolda durmasını gerektirir
-- (bkz. sql/deploy/README.md).
--
-- NOT: Bu script SQL Server Agent servisini BAŞLATMAZ. Servis (SQLSERVERAGENT)
-- şu anda DURDURULMUŞ durumda — durumu kontrol etmek için:
--   EXEC master.dbo.xp_servicecontrol 'QUERYSTATE', 'SQLSERVERAGENT';
-- Başlatmak OS-seviyesi admin erişimi gerektirir (Services.msc veya
-- "net start SQLSERVERAGENT") — uzaktan xp_servicecontrol ile denendi,
-- "Access is denied" ile başarısız oldu (bu bir SQL değil, Windows kısıtlaması).

USE msdb;
GO

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = 'EWP_PeriodicRescan_AllFirms')
BEGIN
    EXEC msdb.dbo.sp_delete_job @job_name = 'EWP_PeriodicRescan_AllFirms';
END
GO

EXEC msdb.dbo.sp_add_job
    @job_name = 'EWP_PeriodicRescan_AllFirms',
    @enabled = 1,
    @description = N'SM Guard: (1) GIGASOFT.FIRMS''te yeni firma var mı kontrol edip otomatik kurar, (2) bu sunucudaki kurulu tüm firma DB''lerinde EWP_PeriodicRescan çalıştırır. Firma adı buraya YAZILMAZ — tamamen dinamiktir.';
GO

-- Adım 1: yeni firma var mı? Varsa otomatik kur (CmdExec — PowerShell).
-- NOT: Aşağıdaki dosya yolunu, sql/ klasörünün bu sunucudaki gerçek
-- konumuna göre güncelleyin (bkz. sql/deploy/README.md).
EXEC msdb.dbo.sp_add_jobstep
    @job_name = 'EWP_PeriodicRescan_AllFirms',
    @step_name = N'Provision_New_Firms',
    @subsystem = N'CmdExec',
    @command = N'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\SMGuard\sql\deploy\Deploy-AllFirms.ps1" -Server "192.168.128.208"',
    @on_success_action = 3, -- sonraki adıma geç
    @on_fail_action = 3;    -- kurulum adımı başarısız olsa bile tarama adımı yine de denenir
GO

-- Adım 2: bu sunucuda kurulu TÜM firmaları tara (FIRMS'e bakmaz).
EXEC msdb.dbo.sp_add_jobstep
    @job_name = 'EWP_PeriodicRescan_AllFirms',
    @step_name = N'Rescan_All_Local_Firms',
    @subsystem = N'TSQL',
    @database_name = N'master',
    @command = N'EXEC dbo.EWP_PeriodicRescanAllFirms;',
    @on_success_action = 1, -- son adım, işi başarıyla bitir
    @on_fail_action = 2;    -- başarısızsa işi başarısız işaretle (Agent job geçmişinde görünür)
GO

EXEC msdb.dbo.sp_update_job
    @job_name = 'EWP_PeriodicRescan_AllFirms',
    @start_step_id = 1;
GO

EXEC msdb.dbo.sp_add_jobserver
    @job_name = 'EWP_PeriodicRescan_AllFirms',
    @server_name = N'(LOCAL)';
GO

IF NOT EXISTS (SELECT 1 FROM msdb.dbo.sysschedules WHERE name = 'EWP_Every10Min')
BEGIN
    EXEC msdb.dbo.sp_add_schedule
        @schedule_name = N'EWP_Every10Min',
        @freq_type = 4,           -- günlük
        @freq_interval = 1,
        @freq_subday_type = 4,    -- dakika
        @freq_subday_interval = 10,
        @active_start_time = 0;
END
GO

EXEC msdb.dbo.sp_attach_schedule
    @job_name = 'EWP_PeriodicRescan_AllFirms',
    @schedule_name = N'EWP_Every10Min';
GO
