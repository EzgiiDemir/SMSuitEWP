# Deploy-AllFirms.ps1
#
# GIGASOFT.FIRMS'te bu sunucuda (SERVER_NAME) barinan, aktif ama henuz
# EWP nesneleri (EWP_THRESHOLDS tablosu) kurulu OLMAYAN firma veritabanlarini
# tespit eder ve zaten test edilmis, degismeyen 03_tables_and_procs.sql +
# 04_realtime_triggers.sql dosyalarini OLDUGU GIBI (hicbir DDL yeniden
# yazilmadan/dinamik SQL string'ine gomulmeden) sqlcmd ile calistirir.
#
# Neden dinamik T-SQL yerine bu yontem: trigger'lardaki Turkce metinler ve
# ic ice tek tirnaklar, T-SQL icinde dinamik string olarak insa edilirse
# kacis (escaping) hatasina cok acik olur. Bu script zaten dogrulanmis
# .sql dosyalarini degistirmeden calistirdigi icin bu risk yoktur.
#
# KULLANIM (elle, bir kerelik dogrulama):
#   .\Deploy-AllFirms.ps1 -Server "192.168.128.208"
#
# OTOMATIK KULLANIM (SQL Server Agent CmdExec adimi):
#   Varsayilan olarak Windows Integrated Auth (-E) kullanir — SQL Agent
#   servis hesabi zaten sysadmin ise sifre hic gerekmez. Degilse
#   -SqlUser/-SqlPassword parametreleriyle override edilebilir (bkz. README.md
#   — production'da bunun yerine bir SQL Agent Credential/Proxy kullanilmasi
#   onerilir, sifreyi is adimi komut satirinda acikca tasimaz).

param(
    [string]$Server = "192.168.128.208",
    [string]$SqlUser = $null,
    [string]$SqlPassword = $null,
    [string]$ScriptDir = (Split-Path -Parent $PSScriptRoot)
)

function Invoke-Sqlcmd2 {
    param([string]$Database, [string[]]$ExtraArgs)
    $authArgs = if ($SqlUser) { @('-U', $SqlUser, '-P', $SqlPassword) } else { @('-E') }
    $baseArgs = @('-S', $Server, '-d', $Database, '-C', '-f', '65001') + $authArgs
    & sqlcmd @baseArgs @ExtraArgs
}

Write-Host "== $Server icin firma taramasi baslatiliyor =="

$firmsSql = @"
SET NOCOUNT ON;
SELECT DISTINCT DB_NAME
FROM GIGASOFT.dbo.FIRMS
WHERE ACTIVE = 1
  AND LTRIM(RTRIM(SERVER_NAME)) = '$Server'
  AND DB_NAME IS NOT NULL AND DB_NAME <> '';
"@

$dbNames = Invoke-Sqlcmd2 -Database 'GIGASOFT' -ExtraArgs @('-h', '-1', '-W', '-Q', $firmsSql) |
    Where-Object { $_ -and $_.Trim() -ne '' }

if (-not $dbNames) {
    Write-Host "GIGASOFT.FIRMS'te bu sunucuya ait aktif firma bulunamadi."
    exit 0
}

foreach ($rawDb in $dbNames) {
    $db = $rawDb.Trim()
    Write-Host "`n-- $db --"

    $checkSql = "SET NOCOUNT ON; SELECT CASE WHEN EXISTS(SELECT 1 FROM sys.tables WHERE name='EWP_THRESHOLDS') THEN 1 ELSE 0 END;"
    $already = (Invoke-Sqlcmd2 -Database $db -ExtraArgs @('-h', '-1', '-W', '-Q', $checkSql) | Select-Object -First 1)

    if ($already -and $already.Trim() -eq '1') {
        Write-Host "   Zaten kurulu, atlaniyor."
        continue
    }

    Write-Host "   Kuruluyor..."
    Invoke-Sqlcmd2 -Database $db -ExtraArgs @('-Q',
        "IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = 'smguard_app') CREATE USER smguard_app FOR LOGIN smguard_app;")
    Invoke-Sqlcmd2 -Database $db -ExtraArgs @('-i', (Join-Path $ScriptDir '03_tables_and_procs.sql'))
    Invoke-Sqlcmd2 -Database $db -ExtraArgs @('-i', (Join-Path $ScriptDir '04_realtime_triggers.sql'))
    Invoke-Sqlcmd2 -Database $db -ExtraArgs @('-Q', @"
GRANT SELECT, INSERT, UPDATE ON dbo.EWP_WARNING_LOG TO smguard_app;
GRANT SELECT, UPDATE ON dbo.EWP_THRESHOLDS TO smguard_app;
GRANT EXECUTE ON dbo.EWP_LogWarning TO smguard_app;
GRANT EXECUTE ON dbo.EWP_GetActiveWarnings TO smguard_app;
GRANT EXECUTE ON dbo.EWP_AcknowledgeWarning TO smguard_app;
GRANT EXECUTE ON dbo.EWP_UpdateThresholds TO smguard_app;
GRANT EXECUTE ON dbo.EWP_PeriodicRescan TO smguard_app;
"@)
    Invoke-Sqlcmd2 -Database 'master' -ExtraArgs @('-Q',
        "INSERT INTO dbo.EWP_PROVISIONING_LOG (DbName, Action, Details) VALUES ('$db', 'PROVISIONED', 'Deploy-AllFirms.ps1 tarafindan otomatik kuruldu.');")
    Write-Host "   Tamamlandi."
}

Write-Host "`n== Tarama tamamlandi =="
