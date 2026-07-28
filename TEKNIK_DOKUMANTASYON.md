# SMSuit EWP — Teknik Dokümantasyon

Bu doküman, projeye yeni başlayan bir geliştiricinin "her şey nereye bağlı, ne çalışıyor, ne çalışmıyor" sorusuna hızlıca cevap bulması için yazıldı. Detaylı geçmiş/gerekçeler için `backend_handoff/` klasöründeki diğer dosyalara bakın.

## 1. Ne bu proje?

Genius3/Gigasoft ERP sistemine bağlı, düşük stok / maliyet altı satış / düşük kâr marjı / vadesi geçmiş cari gibi riskli durumları tespit edip yöneticinin telefonuna bildiren bir erken uyarı prototipi (Flutter mobil uygulama).

## 2. Mimari — Bağlantı Şeması

```
Flutter Uygulaması (bu repo)
   │  HTTP/JSON, Bearer JWT
   ▼
SM Mobile API  (192.168.128.195:1525, IIS + ASP.NET Core)
   │  SQL sorguları / stored procedure çağrıları
   ▼
SQL Server  (192.168.128.214, sa / Password1!)
   ├── GIGABYTE2015_v150_DB   ← ERP ana verisi (stok, cari, satış, usp_Get* prosedürleri)
   └── GIGASOFT (yerel)        ← NOTIFICATION_LOG / NOTIFICATION_SETTINGS / NOTIFICATION_TYPES /
                                  DEVICE_TOKENS / USERS / FIRMS / CURRENCY_EXCHANGE

Ayrıca (geçici, bkz. §5):
Flutter Uygulaması ──POST──▶ NotificationBridge (192.168.128.41:6060) ──▶ aynı SQL Server
```

Uygulama SQL Server'ı **hiç doğrudan görmez** — tek bağlantı noktası SM Mobile API'dir. İstisna: `NotificationBridge` (§5), geçici bir workaround, doğrudan SQL'e yazar.

## 3. Bağlantı Bilgileri

| Ne | Değer |
|---|---|
| SM Mobile API | `http://192.168.128.195:1525` |
| API giriş şifresi (sabit, kullanıcı şifresi değil) | `Password1` |
| Test kullanıcı | `999` / `100` |
| Test firma | SMMOBILE, kod `4` |
| SQL Server | `192.168.128.214`, `sa` / `Password1!` |
| ERP ana DB | `GIGABYTE2015_v150_DB` |
| Yerel bildirim DB | `GIGASOFT` (aynı sunucuda, merkezi GIGASOFT'tan BAĞIMSIZ) |

Bu değerler `lib/core/ewp_settings.dart` içinde varsayılan olarak gömülü.

## 4. Önemli Dosyalar

| Ne | Nerede |
|---|---|
| API bağlantısı (tek giriş noktası) | `lib/core/sm_mobile_client.dart` |
| Ayarlar (API adresi, şifre, köprü adresi) | `lib/core/ewp_settings.dart` |
| Giriş/oturum | `lib/features/auth/`, `lib/core/session.dart`, `lib/core/storage_service.dart` |
| Bildirim sistemi (native, gerçek veri) | `lib/features/notifications/` |
| Kur/döviz | `lib/core/currency_service.dart` |
| Dashboard | `lib/features/dashboard/dashboard_screen.dart` |
| Geçici PUT-engeli çözümü | `backend_handoff/notification_bridge/` |
| Sunucu API referansı | `backend_handoff/swagger.json` (⚠️ üretim sunucusu 195 için GÜNCEL DEĞİL — bazı uçlar orada yok) |

## 5. ⚠️ BİLİNEN KRİTİK SORUN: IIS, PUT isteklerini engelliyor

**Durum**: `192.168.128.195` sunucusundaki IIS (muhtemelen WebDAV modülü), **PUT** HTTP metodunu uygulamaya hiç ulaştırmadan 405 ile reddediyor. Detay + kanıt + kalıcı çözüm: `backend_handoff/IIS_PUT_ENGELI_RAPORU.md`.

**Etkilenen native API uçları** (hâlâ 405 veriyor, düzelmedi):
- `PUT /api/Notifications/{id}/read`
- `PUT /api/Notifications/read-all`
- `PUT /api/NotificationSettings/{type}`
- `PUT /api/NotificationSettings/session`

**Geçici çözüm — NotificationBridge**: `backend_handoff/notification_bridge/`. Aynı veritabanına **POST** ile (IIS'in engellemediği fiil) doğrudan `UPDATE` yapan küçük bağımsız bir .NET servisi. Şu an `192.168.128.41:6060` adresinde (geliştirme bilgisayarı, Windows Service olarak) çalışıyor — **kalıcı değil**, bu bilgisayar kapanırsa servis de durur. `lib/core/ewp_settings.dart` içindeki `notificationBridgeUrl` sabiti bu adresi gösteriyor; Ayarlar ekranında **görünmez** (bilinçli olarak gizlendi).

**Bunu kim, nasıl kalıcı hale getirir**:
1. En doğrusu: IT/backend ekibi 195'teki IIS'te WebDAV modülünü kapatır → `IIS_PUT_ENGELI_RAPORU.md`'deki adımlar → `NotificationBridge` tamamen kaldırılır, `notificationBridgeUrl` boş string yapılır, native API'ye geri dönülür.
2. Alternatif: `NotificationBridge`'i kalıcı bir sunucuya (ideal olarak 195'in kendisine) taşımak — kurulum adımları `backend_handoff/notification_bridge/README.md`'de.

## 6. ⚠️ Kur (Döviz) Verisi Bayat

`GIGASOFT.CURRENCY_EXCHANGE` tablosu (`/api/Currencies`, `/api/Exchanges` buradan besleniyor) sadece 3 satır içeriyor, en son 07.03.2025 tarihli — bir yıldan uzun süredir güncellenmemiş. Dış kaynak (Frankfurter.app) bilinçli olarak kaldırıldı (bkz. `lib/core/currency_service.dart` üstündeki yorum) — uygulama artık SADECE bu (bayat) veriyi kullanıyor, bayatsa arayüzde turuncu uyarı gösteriyor. Kalıcı çözüm: müşterinin/ERP'nin bu tabloyu günlük güncellemesi — bu, uygulama dışı bir süreç sorunu.

## 7. Neler Doğru Çalışıyor (canlı doğrulandı)

- Giriş (JWT), firma seçimi, X-FirmCode header — sorunsuz.
- 4 native bildirim tipi (Düşük Stok / Maliyet Altı / Kâr Marjı / Vadesi Geçmiş Cari) — `usp_Get*` prosedürleri üzerinden gerçek veri.
- Refresh token (`POST /api/Login/RefreshAccessToken`) — 401 alındığında otomatik devreye giriyor.
- Dashboard özet kartları (Toplam Aktif/Kritik/Bugünkü Yeni) — gerçek veriden hesaplanıyor.
- Görüldü/filtre/sıralama — tüm liste ekranlarında (Cari/Stok/Bildirim Raporları/Sayım Farkı/Ödenmemiş Evraklar) tutarlı.
- "Okundu işaretleme" + "Ayar kaydetme" + "Firma senkronizasyonu" — **NotificationBridge üzerinden** çalışıyor (§5'teki geçicilik notuna dikkat).

## 8. Yapılmadı / Ertelendi

- SMSUIT tablo/alan eşleştirme dokümanı — hazırlanmadı (talep üzerine ertelendi).
- Push notification, AI destekli risk skoru — sonraki faz, henüz başlanmadı.
- Paket kimliği: `com.gigabytetd.smsuitewp` (eski `com.gigabytetd.smguard`'dan değiştirildi — eski kurulu APK'lar üzerine güncellenemez, kaldırıp yeniden kurmak gerekir).

## 9. Sık Kullanılan Komutlar

```powershell
flutter analyze                    # statik analiz
flutter build apk --release        # APK derle (build/app/outputs/flutter-apk/app-release.apk)
flutter gen-l10n                   # lib/l10n/app_*.arb değiştiyse çalıştır
```
