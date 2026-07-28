# Sunucu Sorunu: PUT İstekleri IIS Tarafından Reddediliyor (405)

**Sunucu:** `192.168.128.195:1525`
**Tespit tarihi:** 2026-07-24
**Etki:** Bildirim "okundu" işaretleme, bildirim ayarlarını kaydetme, oturum/firma senkronizasyonu — hiçbiri çalışmıyor.

## Sorun

Sunucudaki IIS, **HTTP PUT** metodunu uygulamaya (ASP.NET Core) hiç ulaştırmadan reddediyor. GET ve POST istekleri sorunsuz çalışıyor — sadece PUT engelli.

Dönen yanıt, uygulamanın kendi hata formatında DEĞİL, **IIS'in kendi statik hata sayfası**:

```
405 - HTTP verb used to access this page is not allowed.
The page you are looking for cannot be displayed because an invalid method (HTTP verb) was used to attempt access.
```

`Allow` header'ı: `GET, HEAD, OPTIONS, TRACE` — yani PUT ve muhtemelen DELETE de listede yok.

## Doğrulanmış, tekrarlanabilir test adımları

```
1) POST /api/Login?password=Password1  → 200 OK (bağlantı ve kimlik doğrulama SORUNSUZ)
2) GET  /api/NotificationSettings       → 200 OK, veri geliyor (okuma SORUNSUZ)
3) PUT  /api/NotificationSettings/1     → 405 (IIS engelliyor)
4) GET  /api/NotificationSettings       → tekrar kontrol edildi, değer HİÇ DEĞİŞMEMİŞ
```

Aynı 405, aşağıdaki uçların HEPSİNDE tekrarlandı:
- `PUT /api/Notifications/{id}/read` (bildirimi okundu işaretleme)
- `PUT /api/Notifications/read-all` (tümünü okundu yap)
- `PUT /api/NotificationSettings/{notificationType}` (bildirim eşiklerini kaydetme)
- `PUT /api/NotificationSettings/session` (aktif firma senkronizasyonu)

Karşılaştırma için: `POST /api/NotificationSettings/logout` (POST metodu) → **204, sorunsuz çalışıyor**. Yani engel sadece PUT'a özel, site genelinde, route'a özel değil.

## Muhtemel sebep ve önerilen çözüm

Bu, klasik bir **IIS WebDAV modülü** belirtisidir — WebDAV Publishing özelliği bir sitede etkinken, IIS PUT ve DELETE metodlarını kendi handler'ına yönlendirip uygulamaya hiç ulaştırmaz.

**Çözüm (IIS yöneticisinin yapması gerekiyor):**
1. Bu API'yi barındıran IIS sitesinde **WebDAV Publishing** özelliğinin kapatılması (Server Manager → Roles → Web Server (IIS) → Web Server → Common HTTP Features → WebDAV Publishing → Remove/Disable), **veya**
2. Site/uygulama düzeyinde `web.config`'e WebDAV modülünü kaldıran bir kural eklenmesi:
```xml
<system.webServer>
  <modules>
    <remove name="WebDAVModule" />
  </modules>
  <handlers>
    <remove name="WebDAV" />
  </handlers>
</system.webServer>
```

## Neden client tarafından çözülemiyor

İstek IIS seviyesinde, uygulama koduna hiç ulaşmadan reddediliyor. Denenen ve işe yaramayan atlatma yöntemleri: `X-HTTP-Method-Override` header'ı ile POST gönderme, `_method=PUT` query parametresiyle POST gönderme, PATCH metodu deneme (PATCH IIS'i geçti ama uygulama "sadece PUT kabul ediyorum" dedi — yani uygulama tarafı sağlam, sorun kesinlikle IIS/WebDAV katmanında).
