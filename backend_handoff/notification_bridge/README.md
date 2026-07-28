# NotificationBridge — PUT engelini atlayan geçici köprü servisi

## Bu ne işe yarıyor?

192.168.128.195'teki IIS, `PUT` isteklerini uygulamaya ulaştırmadan reddediyor
(405 — bkz. `../IIS_PUT_ENGELI_RAPORU.md`). Bu yüzden şu 4 özellik çalışmıyor:
- Bildirimi okundu işaretleme
- Tümünü okundu yap
- Bildirim eşik ayarlarını kaydetme
- Oturum/firma senkronizasyonu (arka plan taramasının hangi firmayı
  kontrol edeceği)

Bu servis, **aynı veritabanına** (GIGASOFT), **`POST`** istekleriyle
(IIS'in engellemediği fiil) doğrudan `UPDATE` yaparak bu 4 işlemi yerine
getirir. Ana API'ye hiç dokunmaz, sadece onun kaydetmesi gereken tabloları
kendisi günceller.

**Bu kalıcı bir çözüm DEĞİLDİR.** Asıl düzeltme IIS'teki WebDAV modülünün
kapatılmasıdır. Bu servis sadece o düzeltme yapılana kadar bir köprüdür —
düzeltme yapıldığında bu servisi tamamen kaldırıp uygulamayı native API'ye
geri döndürebiliriz (tek satırlık bir ayar değişikliği).

## Kurulum (192.168.128.195 üzerinde, RDP ile)

### 1) .NET Runtime kontrolü — GEREKMİYOR

Aşağıdaki publish komutu **self-contained** (kendi .NET runtime'ını içine
gömer) — hedef makinede .NET kurulu olsun ya da olmasın, hangi sürüm olursa
olsun fark etmez, çalışır. Bu adımı atlayabilirsin.

### 2) Bu klasörü doğru yerden yayınla

**Önemli — çalışma dizini**: `dotnet publish`'i `NotificationBridge.csproj`
dosyasının BULUNDUĞU KLASÖRDEN çalıştırman gerekiyor, proje kök dizininden
(`smsuit_ewp`) değil. Önce oraya geç:
```powershell
cd C:\Users\user\Desktop\smsuit_ewp\backend_handoff\notification_bridge
```
(`.csproj` bir DOSYA'dır, `cd` ile bir dosyanın içine girilmez — klasöre
girilir. `cd ...\NotificationBridge.csproj` yazarsan hata alırsın, doğrusu
yukarıdaki gibi klasör adında durmak.)

Lokal makinende (test amaçlı) burada `dotnet publish` çalıştırıp derlemenin
hatasız bittiğini görebilirsin — ama servisin GERÇEKTEN çalışması için
**192.168.128.195 sunucusunun kendisinde** çalışıyor olması lazım (telefon
uygulaması sadece o adrese ulaşabilir, senin bilgisayarına değil). Yani bu
klasörü (ya da `git pull` ile tüm depoyu) sonunda 195'e kopyalayıp publish
işlemini ORADA da yapman gerekecek — RDP ile bağlanıp aynı adımları orada
tekrarla.

### 3) Yayınla (publish) — self-contained, tek dosya

```powershell
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -o C:\NotificationBridge\publish
```

### 4) Ortam değişkenlerini ayarla (ŞİFRE BURAYA GİRİLİR, KOD İÇİNDE DEĞİL)

PowerShell'de (yönetici olarak), **kalıcı** (sistem geneli) ortam
değişkenleri olarak ayarla:
```powershell
[System.Environment]::SetEnvironmentVariable('BRIDGE_DB_CONNECTION_STRING',
  'Server=192.168.128.214;Database=GIGASOFT;User Id=sa;Password=Password1!;TrustServerCertificate=True;',
  'Machine')

[System.Environment]::SetEnvironmentVariable('BRIDGE_API_KEY',
  '<< burada uzun, rastgele bir anahtar belirle, ör. bir GUID >>',
  'Machine')
```
Bu ikisini ayarladıktan sonra PowerShell'i kapatıp yeniden aç (değişkenlerin
geçerli olması için).

**`BRIDGE_API_KEY` olarak seçtiğin değeri not al** — Flutter uygulamasının
Ayarlar ekranına da aynısını gireceğiz.

### 5) Windows Service olarak çalıştır (sunucu yeniden başlasa da ayakta kalsın)

```powershell
sc.exe create NotificationBridge binPath= "C:\NotificationBridge\publish\NotificationBridge.exe" start= auto
sc.exe start NotificationBridge
```

Durumunu kontrol et:
```powershell
Get-Service NotificationBridge
```

### 6) Windows Firewall'da 6060 portunu aç

```powershell
New-NetFirewallRule -DisplayName "NotificationBridge" -Direction Inbound -Protocol TCP -LocalPort 6060 -Action Allow
```

### 7) Test et

Aynı sunucuda veya ağdaki başka bir makineden:
```
curl http://192.168.128.195:6060/bridge/health
```
`{"status":"ok",...}` dönmeli — kimlik doğrulama gerektirmez.

Gerçek bir uç noktayı test etmek için (X-Bridge-Key'i kendi belirlediğin
değerle değiştir):
```powershell
curl -Method Post -Headers @{"X-Bridge-Key"="<<anahtarin>>"} `
  "http://192.168.128.195:6060/bridge/notifications/read-all?userCode=999"
```

## Servisi durdurmak/kaldırmak (IIS engeli düzeldiğinde)

```powershell
sc.exe stop NotificationBridge
sc.exe delete NotificationBridge
```
Ve Flutter Ayarlar ekranındaki "Köprü Servisi" adresini boş bırak — uygulama
otomatik olarak native API'ye geri döner.
