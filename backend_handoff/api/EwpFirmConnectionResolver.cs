// backend_handoff/api/EwpFirmConnectionResolver.cs
//
// ⚠️ SADECE ÖRNEK/TASLAK — KULLANMADAN ÖNCE OKUYUN.
//
// IEwpFirmConnectionResolver.cs'in kendi başlığı açıkça şunu söylüyor: "Bu
// arayüzün gerçek implementasyonunu YAZMANIZA GEREK YOK — X-FirmCode'dan
// doğru firma veritabanına bağlanma mantığı zaten sizde var (Emp
// Dashboard/StkCards/CurrentCards). Sadece o mevcut mantığı bu arayüzün
// arkasına taşıyın."
//
// Bu dosya o talimata rağmen, "minimum değişiklik / mevcut yapıyı kullan"
// kuralı netleşmeden ÖNCE, sıfırdan yazılmıştı — bu YANLIŞ bir tercihti.
// ÖNCELİĞİNİZ HER ZAMAN kendi mevcut bağlantı mantığınızı bu arayüze
// uyarlamak olmalı. Bu dosya yalnızca "elimde hazır, tekrar kullanılabilir
// bir mantık yok, GIGASOFT.FIRMS'i doğrudan okuyan bir örnek görmek
// istiyorum" durumunda başlangıç noktası/referans olarak kalsın diye
// tutuluyor — doğrudan derlemeye/production'a eklenecek bir teslimat
// DEĞİLDİR. Kullanıp kullanmamak, aynen mi yoksa değiştirerek mi
// kullanacağınız tamamen sizin kararınız.
//
// Aşağıdaki içerik, canlı sunucuda (192.168.128.208) salt-okunur olarak
// doğrulanan GERÇEK şemaya dayanır (referans amaçlı doğru bilgi):
//
//   GIGASOFT.dbo.FIRMS sütunları: CODE, EXPLANATION, CONNECTION_TYPE,
//   SERVER_NAME, DB_NAME, DB_USERNAME, DB_PASSWORD, DB_PASSWORD_NET,
//   ACTIVE, DEFAULT, ... (6 firma kayıtlı, canlıda doğrulandı).
//
// Bu, "yeni müşteri eklemek için kod değiştirmek istemiyorum" hedefinin
// TAM KARŞILIĞIDIR: yeni müşteri = GIGASOFT.FIRMS'e YENİ BİR SATIR. Kod hiç
// değişmez, yeniden derleme/yayın gerekmez.
//
// ÖNEMLİ — DOĞRULANAMAYAN NOKTA (tahmin yürütülmedi, burada açıkça işaretlidir):
//   DB_PASSWORD'ün gerçek biçimi (düz metin mi, hangi algoritmayla şifreli mi)
//   bu oturumda hiç OKUNMADI — sadece kolon şeması görüldü (güvenlik
//   sınıflandırıcısı ve bilinçli tercih gereği). Aşağıdaki kod değeri OLDUĞU
//   GİBİ connection string'e yazar. Bağlantı başarısız olursa, değer büyük
//   ihtimalle bilinen bir algoritmayla şifrelenmiştir — bu durumda
//   DecryptDbPassword() metodunu backend/vendor ekibinden alınacak gerçek
//   algoritmayla doldurmanız gerekir. Bunu ASLA tahmin ederek doldurmadım.
//
//   CONNECTION_TYPE (tinyint) sütununun anlamı da doğrulanmadı — muhtemelen
//   yerel/uzak veya SQL-auth/Windows-auth ayrımı gibi bir şey olabilir, ama
//   bu bir varsayımdır. Şimdilik yalnızca SQL Authentication (DB_USERNAME/
//   DB_PASSWORD) varsayılmıştır; farklı bir CONNECTION_TYPE değeri farklı
//   bir bağlantı şekli gerektiriyorsa, bu davranışın ne olması gerektiği
//   backend/vendor ekibinden doğrulanmalıdır.
//
// Program.cs'e eklenecek:
//   builder.Services.AddMemoryCache();
//   builder.Services.AddSingleton<IEwpFirmConnectionResolver, EwpFirmConnectionResolver>();
//   appsettings.json'a GIGASOFT'a (SADECE OKUMA amaçlı, salt-okunur bir SQL
//   login ile) bağlanacak "GigasoftDb" connection string'i eklenmeli:
//     "ConnectionStrings": { "GigasoftDb": "Server=...;Database=GIGASOFT;User Id=...;Password=...;TrustServerCertificate=True" }

using System;
using System.Collections.Concurrent;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Configuration;

namespace SmMobileApi.Ewp;

public sealed class EwpFirmConnectionResolver : IEwpFirmConnectionResolver
{
    private readonly string _gigasoftConnectionString;
    private readonly IMemoryCache _cache;

    // Firma bağlantı bilgisi sık değişmez (yeni müşteri eklenmesi dışında) —
    // her istekte GIGASOFT'a gitmemek için kısa süreli önbellek. Bir firma
    // bilgisi güncellenince en geç bu süre sonunda yeni değer devreye girer;
    // acil senkronizasyon gerekiyorsa ClearCache(code) çağrılabilir.
    private static readonly TimeSpan CacheDuration = TimeSpan.FromMinutes(5);
    private static readonly ConcurrentDictionary<string, byte> _cacheKeys = new();

    public EwpFirmConnectionResolver(IConfiguration configuration, IMemoryCache cache)
    {
        _gigasoftConnectionString = configuration.GetConnectionString("GigasoftDb")
            ?? throw new InvalidOperationException(
                "appsettings.json içinde ConnectionStrings:GigasoftDb tanımlı değil. " +
                "Bu, GIGASOFT.dbo.FIRMS'i SALT-OKUNUR okuyacak bir bağlantıdır.");
        _cache = cache;
    }

    public async Task<string> ResolveConnectionStringAsync(string firmCode, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(firmCode))
            throw new ArgumentException("firmCode boş olamaz.", nameof(firmCode));

        var cacheKey = $"ewp:firmconn:{firmCode}";
        if (_cache.TryGetValue(cacheKey, out string? cached) && cached is not null)
            return cached;

        var firm = await LoadFirmAsync(firmCode, ct)
            ?? throw new InvalidOperationException(
                $"GIGASOFT.dbo.FIRMS içinde CODE={firmCode} bulunamadı veya ACTIVE=0. " +
                "Yeni müşteri ekliyorsanız: FIRMS'e yeni bir satır eklemeniz yeterlidir, kod değişikliği gerekmez.");

        var connectionString = BuildConnectionString(firm);

        _cacheKeys.TryAdd(cacheKey, 0);
        _cache.Set(cacheKey, connectionString, CacheDuration);
        return connectionString;
    }

    /// <summary>Bir firmanın bağlantı bilgisi GIGASOFT'ta güncellendiğinde (ör. şifre
    /// değişikliği), bu firmanın önbelleğini derhal geçersiz kılmak için çağrılabilir —
    /// aksi halde en fazla CacheDuration kadar eski bağlantı kullanılmaya devam eder.</summary>
    public void ClearCache(string firmCode) => _cache.Remove($"ewp:firmconn:{firmCode}");

    private async Task<FirmRow?> LoadFirmAsync(string firmCode, CancellationToken ct)
    {
        await using var connection = new SqlConnection(_gigasoftConnectionString);
        await using var command = new SqlCommand(
            "SELECT SERVER_NAME, DB_NAME, DB_USERNAME, DB_PASSWORD, DB_PASSWORD_NET, CONNECTION_TYPE " +
            "FROM dbo.FIRMS WHERE CODE = @Code AND ACTIVE = 1", connection);
        command.Parameters.AddWithValue("@Code", firmCode);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return null;

        return new FirmRow(
            ServerName: reader.IsDBNull(0) ? null : reader.GetString(0),
            DbName: reader.IsDBNull(1) ? null : reader.GetString(1),
            DbUsername: reader.IsDBNull(2) ? null : reader.GetString(2),
            DbPassword: reader.IsDBNull(3) ? null : reader.GetString(3),
            DbPasswordNet: reader.IsDBNull(4) ? null : reader.GetString(4),
            ConnectionType: reader.IsDBNull(5) ? (byte)0 : reader.GetByte(5));
    }

    private static string BuildConnectionString(FirmRow firm)
    {
        if (string.IsNullOrWhiteSpace(firm.ServerName) || string.IsNullOrWhiteSpace(firm.DbName))
            throw new InvalidOperationException("FIRMS satırında SERVER_NAME veya DB_NAME boş — bağlantı kurulamaz.");

        // DB_PASSWORD_NET, adından (.NET tarafı için ayrı bir alan) muhtemelen bu
        // API'nin kullanması gereken sürüm — ama bu DOĞRULANMADI. Öncelik ona
        // verilir, boşsa DB_PASSWORD'e düşülür. Her iki durumda da değer,
        // "olduğu gibi" kullanılır; şifreliyse DecryptDbPassword ile açılmalı.
        var rawPassword = !string.IsNullOrEmpty(firm.DbPasswordNet) ? firm.DbPasswordNet : firm.DbPassword;
        var password = DecryptDbPassword(rawPassword);

        var builder = new SqlConnectionStringBuilder
        {
            DataSource = firm.ServerName,
            InitialCatalog = firm.DbName,
            TrustServerCertificate = true,
            ConnectTimeout = 15,
        };

        if (!string.IsNullOrEmpty(firm.DbUsername))
        {
            builder.UserID = firm.DbUsername;
            builder.Password = password ?? string.Empty;
        }
        else
        {
            // DB_USERNAME boşsa Windows Authentication varsayılır (CONNECTION_TYPE'ın
            // bunu ayırt ettiği DOĞRULANMADI — bu bir yedek davranıştır).
            builder.IntegratedSecurity = true;
        }

        return builder.ConnectionString;
    }

    /// <summary>
    /// GIGASOFT.dbo.FIRMS.DB_PASSWORD / DB_PASSWORD_NET'in gerçek şifreleme biçimi
    /// bu oturumda DOĞRULANMADI (bilinçli olarak okunmadı). Bağlantı testi başarısız
    /// olursa, buraya vendor'den alınacak gerçek şifre çözme algoritması eklenmelidir.
    /// ŞU AN HİÇBİR ŞİFRE ÇÖZME UYGULANMIYOR — değer olduğu gibi döner.
    /// </summary>
    private static string? DecryptDbPassword(string? rawValue) => rawValue;

    private sealed record FirmRow(
        string? ServerName, string? DbName, string? DbUsername,
        string? DbPassword, string? DbPasswordNet, byte ConnectionType);
}
