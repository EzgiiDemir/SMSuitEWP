# EWP — Backend Ekibine Talep Listesi

Bu dosya **yeni bir sistem tasarımı değildir**. Aşağıdaki her madde, mevcut
yapının (SM Mobile API + `03_tables_and_procs.sql`'de zaten kurulu olan EWP
altyapısı) **yetersiz kaldığı noktalar** için backend ekibine yöneltilen,
gerekçeli bir istek listesidir. Her maddede "taslak" olarak verilen SQL/kod
**hazır bir örnektir, karar değildir** — backend ekibi aynen kullanabilir,
değiştirebilir veya tamamen reddedip kendi çözümünü uygulayabilir.

## Alınan kararlar (07.07.2026)

| # | Konu | Karar |
|---|---|---|
| 1 | Giriş/kullanıcı kaynağı | Firma bazlı giriş; kullanıcı `GIGASOFT.USERS`, firma `GIGASOFT.FIRMS`'ten. |
| 2 | `FIRMS.DB_PASSWORD`/`DB_PASSWORD_NET` | Şifrelenmiş saklanıyor (algoritma hâlâ bilinmiyor — bkz. §7). |
| 3 | RBAC | Vendor'ın mevcut yapısı kullanılacak, EWP'ye özel model yok (bkz. §3 — **uygulandı**). |
| 4 | Deploy | Ayrı staging yok, doğrudan mevcut sunucuya. |
| 5 | Uçtan uca test | Test hesabı `999`/`100` ile canlı doğrulama yapılabilir (bkz. §8 — **denendi, sorun bulundu**). |

Karar #3 doğrultusunda `sql_referans/05_*` ve `api/EwpRoleResolver.cs`
**yeniden yazıldı** — artık EWP'ye özel hiçbir rol/izin tablosu yok, doğrudan
GIGASOFT'un `USER_GROUPS`/`USER_PROGRAMS` tabloları okunuyor. Detay: §3.

Karar #4 nedeniyle: hiçbir DDL/deploy önerisi test ortamı olmadan doğrudan
üretime gidecek — bu yüzden `04_*`/`05_*` içindeki her madde tek tek onay
gerektirir, toplu "hepsini çalıştır" YAPILMAMALIDIR.

---

## 1) Toplu "görüldü/onaylandı" işaretleme

**Mevcut durum:** `EWP_AcknowledgeWarning` var ama tek satır alıyor
(`@WarningId`). Canlıda `SMSUIT_DAU.EWP_WARNING_LOG` tablosunda **28.619**
satırın sadece **14**'ü onaylanmış — tek tek onaylama kullanıcı için pratik
değil. Mevcut endpoint/prosedürlerde toplu işlem yok.

**Talep:** Bu veri için mevcut bir toplu-işlem endpoint'i/prosedürü
bulunamadı. Aşağıdaki gibi bir prosedür + endpoint gerekli olabilir —
"tüm aktif uyarıları" veya "filtreye uyan uyarıları" tek çağrıda
onaylayabilen. Backend ekibi sağlayabilir mi, yoksa mevcut başka bir
mekanizma mı var?

**Taslak (varsa kullanılabilir, zorunlu değil):** `sql_referans/04_*` içinde
`EWP_BulkAcknowledgeWarnings` / `EWP_BulkAcknowledgeByFilter`,
`api/EwpWarningsController.cs` içinde `POST /api/ewp/warnings/bulk-acknowledge`.

---

## 2) Sayfalama (aktif uyarı listesi)

**Mevcut durum:** `EWP_GetActiveWarnings` tüm aktif satırları tek seferde
döndürüyor. Gerçek veride bu 28.000+ satır demek — istemci tarafında bunu
tek seferde çekmek pratik değil (performans + bellek).

**Talep:** Bu veri için sayfalanabilir bir endpoint bulunamadı. Aşağıdaki
gibi `page`/`pageSize` parametreli bir varyant gerekli olabilir. Backend
ekibi sağlayabilir mi?

**Taslak:** `EWP_GetActiveWarningsPaged`, `EWP_GetWarningsSummary`
(`sql_referans/05_*`), `GET /api/ewp/warnings/paged`, `GET
/api/ewp/warnings/summary` (`api/EwpWarningsController.cs`).

---

## 3) Rol bazlı yetkilendirme (RBAC) — karar uygulandı, tek soru kaldı

**Karar:** "Vendor'ın mevcut yetkilendirme yapısı kullanılacaktır... EWP
için ayrı bir yetkilendirme modeli oluşturulmayacak." Bu doğrultuda eski
`EWP_ROLE_MAP`/`EWP_ROLE_ALLOWED_TYPES`/`EWP_USER_CUSTOM_TYPES` tabloları ve
`EWP_ResolveUserRole` prosedürü **tamamen kaldırıldı**. Rol çözümlemesi
artık hiçbir yeni SQL nesnesi kullanmıyor — `api/EwpRoleResolver.cs`
doğrudan GIGASOFT'ta zaten var olan tabloları okuyor:

- `USER_GROUPS(CODE, EXPLANATION, ACTIVE)` — rol tanımı.
- `USER_PROGRAMS(USER_CODE, STOCKMAN, FINANCEMAN, ACCOUNTMAN, SERVICEMAN, PRODUCTMAN, BARCODEMAN, WAGEMAN)` — kullanıcı bazlı iş-alanı bayrakları (tinyint 0/1).

(Kolon adları canlıda doğrulandı — satır verisi değil, sadece şema.)

**Tek açık soru:** Bu iki tablo şu an **tamamen boş** (0 satır) olduğu
için, hangi `USER_PROGRAMS` bayrağının hangi EWP alarm kategorisini açması
gerektiği hiç doğrulanamadı. `EwpRoleResolver.cs`'teki `FlagToAlarmTypes`
sözlüğünde, alan adlarının anlamından çıkarılan ama **doğrulanmamış** bir
öneri var: `STOCKMAN`→stok uyarıları, `ACCOUNTMAN`→fiyat/marj uyarıları,
`FINANCEMAN`→cari/vade uyarıları (`SERVICEMAN`/`PRODUCTMAN`/`BARCODEMAN`/
`WAGEMAN` için bilinen bir eşleşme kurulmadı). Bu doğru mu, yanlışsa nasıl
olmalı? Düzeltme SQL gerektirmiyor, tek bir C# sözlüğünde yapılır. Tablolar
dolana/eşleme onaylanana kadar sistem güvenli tarafta: satır yoksa hiçbir ek
kategoriye izin verilmiyor (fail-closed).

---

## 4) Dinamik alarm tipi / dashboard kartı tanımı

**Mevcut durum:** Dashboard'daki 9 kategori ve ikonları/renkleri şu an
Flutter kodunda sabit (enum + switch-case) — yeni bir alarm kategorisi
eklemek kod değişikliği + derleme + mağaza yayını gerektiriyor.

**Talep:** Bu tanımlar için mevcut bir tablo/endpoint bulunamadı (GIGASOFT
tarafında da böyle bir amaca uygun dolu bir tablo yok — `MODULES`/
`MODULE_GROUPS` incelendi, bunlar ERP'nin kendi menü/program kataloğu,
EWP alarm kategorileriyle örtüşmüyor). Eğer gerçekten ihtiyaç onaylanırsa,
kategori/kart tanımlarını (kod, başlık, ikon, renk, sıra) tutan küçük bir
tablo + salt-okunur bir endpoint oluşturulabilir. Öncelik düşük — istemci
tarafında zaten sabit 11 kategori üzerinden çalışan bir fallback var.

**Taslak:** `EWP_ALARM_TYPES`, `EWP_DASHBOARD_CARDS` (`sql_referans/04_*`),
`GET /api/ewp/alarm-types`, `GET /api/ewp/dashboard-cards`.

---

## 5) Durum takibi (okundu/onaylandı/kapatıldı)

**Mevcut durum:** `EWP_WARNING_LOG`'da sadece `IS_ACTIVE` var — "kullanıcı
gördü mü", "ne zaman gördü", "kim gördü" bilgisi tutulmuyor.

**Talep:** Bu veri mevcut şemada yok. Eğer gerçekten ihtiyaç varsa,
`EWP_WARNING_LOG`'a birkaç nullable kolon eklenebilir — mevcut kolonlara
dokunmadan, sadece ekleme. Backend ekibi uygun görür mü?

**Taslak:** `sql_referans/04_*`'teki `ALTER TABLE ... ADD` blokları (hepsi
`IF NOT EXISTS` korumalı), `EWP_MarkWarningViewed` prosedürü.

---

## 6) KDV-hariç kâr marjı düzeltmesi

**Not (yeni implementasyon değil):** Backend ekibinin kendi tespiti (bkz.
`README.md`), bizim tarafımızdan üretilmiş bir talep değil. Servis hazır
olduğunda haber verilmesi yeterli.

---

## 7) Firma bağlantı çözümleme + şifre çözme algoritması

**Düzeltme:** `EwpFirmConnectionResolver.cs` artık sadece **örnek/referans**
— önceliği kendi mevcut bağlantı mantığınıza verin (`IEwpFirmConnectionResolver.cs`
başlığındaki orijinal talimat).

**Yeni talep (Karar #2'nin doğal sonucu):** `DB_PASSWORD`/`DB_PASSWORD_NET`
şifreli olduğu artık kesinleşti. Bugün canlıda `/api/Login`'i test ederken
(bkz. §8) sunucu, geliştirici hata sayfasıyla şu iç çağrıyı ifşa etti:
`SMFUNCTIONS.GENERALFUNCTIONS.Encrypt(string input, ushort key)`
(`D:\dev\GBSOFTWARES\...\Class1.cs`). Bu, `FIRMS` tablosundaki şifreleme
için kullanılan algoritmayla **aynı yardımcı sınıf olma ihtimali yüksek**
(vendor kod tabanında böyle ortak yardımcı sınıflar genelde tekrar
kullanılır). **Talep:** Bu varsayımı doğrular mısınız — `DB_PASSWORD` da
aynı `GENERALFUNCTIONS.Encrypt`/karşılığı `Decrypt` ile mi şifreleniyor, ve
kullanılan `key` (ushort) parametresi sabit mi/yapılandırılabilir mi?
Doğrulanmadan hiçbir çözme kodu yazılmadı — sadece bu ipucu not edildi.

---

## 8) Canlı `/api/Login` testi (Karar #5) — format netleşti, doğrulama tamamlanamadı

**Güncelleme — backend ekibi doğru formatı verdi:** Şifre SHA-256 hash'lenmiş
olarak DEĞİL, **düz metin** query parametresi olarak gönderilecekmiş
(`/api/Login?password=100`, `code`/`userName`=`999`). Bu bilgiyle
`auth_service.dart` düzeltildi (hash'leme tamamen kaldırıldı) ve
`sm_mobile_client.dart` yeniden yapılandırıldı: artık paylaşılan
servis-hesabı token'ı yerine, `/api/Login` yanıtındaki JWT (`token`/`jwt`/
`accessToken` alanlarından biri — kesin ad henüz doğrulanamadı) oturum
boyunca kullanılıyor; 401 alınırsa sessizce servis-hesabına düşülmüyor,
oturum temizlenip yeniden girişe yönlendiriliyor.

**Doğrulama TAMAMLANAMADI:** Düzeltilmiş formatla yeniden denerken sunucu
(`192.168.128.153:1525`) yanıt vermez oldu — `/swagger/v1/swagger.json`
dahil HER istek 12-30 saniyede timeout veriyor (TCP port 1525 hâlâ açık,
yani süreç çöküp kapanmadı ama HTTP istekleri işlenmiyor/askıda kalıyor).
Bu, bir önceki maddedeki (500 + geliştirici hata sayfası + ardından 404 +
"connection forcibly closed") olaylarla zamansal olarak örtüşüyor.

**⚠️ Bu ayrı ve muhtemelen daha acil bir talep:** Sunucunun şu an
yanıt verip vermediğinin kontrol edilmesi gerekiyor — 6 gerçek müşteri de
aynı sunucuyu kullanıyor olabilir. Durum tekrarlanan test isteklerimle
mi ilişkili yoksa bağımsız bir olay mı, netleşmesi gerekiyor. Sunucu tekrar
erişilebilir olduğunda: (a) geliştirici hata sayfasının kapatılması, (b)
JWT alan adının doğrulanması için tek bir kontrollü test daha yapılması
gerekiyor.

---

## 9) Flutter tarafı temizlendi (07.07.2026)

Tarayıcı konsolunda görülen 404'ler nedeniyle: Flutter uygulaması artık
`/api/ewp/*` altındaki HİÇBİR uca istek ATMIYOR (hepsi swagger.json'da
onaylandığı üzere gerçekten yok). `ewp_service.dart`, `settings_screen.dart`,
`connection_monitor.dart`, `login_screen.dart` güncellendi — eşikler artık
sadece yerel kaydediliyor, RBAC/my-role/şifre değiştirme/toplu onay/sayfalama
gibi özellikler sunucu tarafı deploy edilene kadar sessizce devre dışı
(ve UI'da "sunucu desteği yok" diye AÇIKÇA belirtiliyor — yanıltıcı "her şey
temiz" görünümü yerine). Bu maddeler onaylanıp deploy edildiğinde, ilgili
`SmMobileClient` çağrıları geri eklenecek.

## Genel not

Yukarıdakilerin hiçbiri "gerekli, hemen yapılmalı" anlamına gelmiyor — her
biri bir **soru + varsa hazır taslak**. Onaylanmayan/reddedilen maddeler
için Flutter tarafı zaten mevcut sabit/yerel fallback'lerle çalışmaya devam
eder; hiçbir Flutter ekranı bu endpoint'lerin var olduğunu varsaymaz
(hepsi try/catch ile "yoksa sessizce eski davranışa düş" şeklinde yazıldı).
