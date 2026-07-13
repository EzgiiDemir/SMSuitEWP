# Otomatik firma kurulumu (Deploy-AllFirms.ps1)

Bu klasör, yeni bir firma `GIGASOFT.FIRMS`'e eklendiğinde **hiçbir manuel
DDL çalıştırmadan** EWP uyarı sistemini o firmanın veritabanına kuran
otomasyonu içerir.

## Nasıl çalışır

1. `Deploy-AllFirms.ps1`, `GIGASOFT.dbo.FIRMS` tablosunu okur ve
   `SERVER_NAME` sütunu verilen sunucu adresiyle eşleşen, aktif (`ACTIVE=1`)
   firmaların veritabanı adlarını çeker.
2. Her firma DB'si için `EWP_THRESHOLDS` tablosunun var olup olmadığını
   kontrol eder (= "daha önce kuruldu mu").
3. Kurulu değilse: `smguard_app` kullanıcısını oluşturur, ardından
   **değiştirilmeden**, olduğu gibi `../03_tables_and_procs.sql` ve
   `../04_realtime_triggers.sql` dosyalarını `sqlcmd` ile çalıştırır, sonra
   gerekli `GRANT`'leri verir.
4. Zaten kuruluysa dokunmadan atlar (idempotent — güvenle tekrar tekrar
   çalıştırılabilir).

Firma adı/veritabanı adı script içinde **hiçbir yerde sabit yazılı değildir**
— GIGASOFT.FIRMS neyi döndürürse onu işler.

## Kurulum (bir kerelik)

1. `smsuit_ewp/sql/` klasörünün TAMAMINI SQL Server makinesine kopyalayın
   (örn. `C:\SMGuard\sql\`).
2. `sql/05_agent_job.sql`'deki `Provision_New_Firms` adımının komut
   satırındaki yolu, 1. adımda kopyaladığınız gerçek yola göre güncelleyin.
3. `sql/06_dynamic_rescan_and_provisioning.sql`'i `master` DB'de çalıştırın.
4. `sql/05_agent_job.sql`'i `msdb`'de çalıştırın.
5. SQL Server Agent servisinin çalışır durumda olduğundan emin olun
   (`net start SQLSERVERAGENT` veya Services.msc — OS admin erişimi gerekir).

Bundan sonra: yeni bir firma her eklendiğinde, en geç 10 dakika içinde
otomatik olarak kurulur ve taranmaya başlar — **kimse hiçbir script
çalıştırmaz.**

## Kimlik doğrulama

Script varsayılan olarak **Windows Integrated Auth** (`-E`) kullanır — SQL
Server Agent servis hesabı zaten sysadmin ise ekstra ayar gerekmez. Değilse:

```powershell
.\Deploy-AllFirms.ps1 -Server "192.168.128.208" -SqlUser "sa" -SqlPassword "..."
```

**Üretimde önerilen:** Şifreyi CmdExec komut satırında açıkça taşımak yerine
bir SQL Server Agent **Proxy + Credential** tanımlayıp adımı o proxy altında
çalıştırın (şifre iş adımı geçmişinde/loglarda hiç görünmez). Windows
Integrated Auth kullanılabiliyorsa buna hiç gerek yoktur.

## Elle çalıştırma (test/doğrulama için)

```powershell
cd C:\SMGuard\sql\deploy
.\Deploy-AllFirms.ps1 -Server "192.168.128.208"
```

## İzleme

`master.dbo.EWP_PROVISIONING_LOG` tablosu tüm kurulum ve tarama hatalarını
kaydeder:

```sql
SELECT TOP 50 * FROM master.dbo.EWP_PROVISIONING_LOG ORDER BY CreatedAt DESC;
```
