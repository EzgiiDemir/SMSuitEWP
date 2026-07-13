// backend_handoff/api/EwpRoleResolver.cs
//
// ⚠️ TASLAK — ONAY BEKLİYOR. Gerekçe ve AÇIK SORU: ../TALEP_LISTESI.md §3.
//
// GÜNCELLENDİ (07.07.2026 — RBAC kararı revize edildi). Önceki sürüm EWP'ye
// özel yeni tablolar (EWP_ROLE_MAP vb.) öneriyordu — bu artık YANLIŞ, çünkü
// karar şu şekilde netleşti: "Vendor'ın mevcut yetkilendirme yapısı
// kullanılacaktır... EWP için ayrı bir yetkilendirme modeli oluşturulmayacak."
//
// Bu sürüm HİÇBİR YENİ SQL NESNESİ EKLEMİYOR — sadece GIGASOFT'ta zaten var
// olan (ama satır sayısı 0 olarak doğrulanmış, yani şu an BOŞ) tabloları
// düz bir SELECT ile okuyor:
//   USER_GROUPS(CODE, EXPLANATION, ACTIVE)         — rol tanımı
//   USER_PROGRAMS(USER_CODE, STOCKMAN, FINANCEMAN, ACCOUNTMAN, SERVICEMAN,
//                 PRODUCTMAN, BARCODEMAN, WAGEMAN)  — kullanıcı bazlı,
//                 iş-alanı bayrakları (tinyint 0/1)
//
// ⚠️ DOĞRULANMAYAN VARSAYIM (tahmin yürütülmedi, açıkça işaretli): bu iki
// tablo şu an BOŞ olduğu için, USER_PROGRAMS bayraklarının EWP'nin 11 alarm
// kategorisiyle eşleşmesi test edilemedi. Aşağıdaki eşleme (STOCKMAN->stok
// uyarıları, ACCOUNTMAN->fiyat/marj uyarıları, FINANCEMAN->cari/vade
// uyarıları) sadece alan adlarının anlamından çıkarılan, MANTIKLI AMA
// DOĞRULANMAMIŞ bir öneridir — backend ekibinin onayı/düzeltmesi gerekir
// (bkz. TALEP_LISTESI.md §3). Onay gelene kadar bu tablolar boş olduğu için
// sistem güvenli tarafta kalır: hiçbir USER_PROGRAMS satırı yoksa varsayılan
// olarak HİÇBİR ek kategoriye izin verilmez (fail-closed), rol adı
// "bilinmiyor" döner — asla otomatik geniş yetki verilmez.
//
// USERS/USER_GROUPS/USER_PROGRAMS'ın hangi veritabanından (GIGASOFT mi,
// firma DB'si mi) okunacağı KARAR #1'e göre GIGASOFT'tur — ama canlıda
// GIGASOFT.USERS şu an 0 satır, gerçek kullanıcılar firma DB'lerinde
// görülmüştü (bkz. Tüm Problemler raporu). Bu çelişki backend tarafından
// çözülecek/veri taşınacak gibi görünüyor; netleşene kadar bu sınıf
// firmResolver üzerinden gelen (GIGASOFT ya da firma DB, hangisiyse) aynı
// bağlantıyı kullanır — ayrıca bir varsayım eklenmedi.

using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Caching.Memory;

namespace SmMobileApi.Ewp;

public sealed class EwpUserRole
{
    /// <summary>USER_GROUPS.EXPLANATION — bulunamazsa "bilinmiyor" (fail-closed).</summary>
    public string RoleName { get; set; } = "bilinmiyor";
    public List<string> AllowedTypes { get; set; } = new();
    public string AllowedTypesCsv => AllowedTypes.Count == 0 ? "" : string.Join(",", AllowedTypes);
}

public interface IEwpRoleResolver
{
    Task<EwpUserRole> ResolveAsync(string firmCode, string userCode, CancellationToken ct);
}

public sealed class EwpRoleResolver : IEwpRoleResolver
{
    private readonly IEwpFirmConnectionResolver _firmResolver;
    private readonly IMemoryCache _cache;
    private static readonly TimeSpan CacheDuration = TimeSpan.FromMinutes(2);

    // ⚠️ TASLAK EŞLEME — backend onayı bekliyor (bkz. yukarıdaki dosya başlığı
    // ve TALEP_LISTESI.md §3). USER_PROGRAMS'taki hangi bayrak hangi EWP alarm
    // tipini açar. Onay/değişiklik geldiğinde SADECE bu sözlük güncellenir —
    // SQL objesi gerekmez.
    private static readonly Dictionary<string, string[]> FlagToAlarmTypes = new()
    {
        ["STOCKMAN"] = new[] { "negative_stock", "min_stock", "stock_count_diff" },
        ["ACCOUNTMAN"] = new[] { "loss_sale", "low_margin", "price_group_anomaly", "manual_price_change" },
        ["FINANCEMAN"] = new[] { "overdue_customer", "credit_limit" },
    };

    public EwpRoleResolver(IEwpFirmConnectionResolver firmResolver, IMemoryCache cache)
    {
        _firmResolver = firmResolver;
        _cache = cache;
    }

    public async Task<EwpUserRole> ResolveAsync(string firmCode, string userCode, CancellationToken ct)
    {
        var cacheKey = $"ewp:role:{firmCode}:{userCode}";
        if (_cache.TryGetValue(cacheKey, out EwpUserRole? cached) && cached is not null)
            return cached;

        var result = new EwpUserRole();
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand(
            @"SELECT ug.EXPLANATION,
                     up.STOCKMAN, up.FINANCEMAN, up.ACCOUNTMAN,
                     up.SERVICEMAN, up.PRODUCTMAN, up.BARCODEMAN, up.WAGEMAN
              FROM dbo.USERS u
              LEFT JOIN dbo.USER_GROUPS ug ON ug.CODE = TRY_CAST(u.GROUP_CODE AS INT)
              LEFT JOIN dbo.USER_PROGRAMS up ON up.USER_CODE = u.CODE
              WHERE u.CODE = @UserCode", connection);
        command.Parameters.AddWithValue("@UserCode", userCode);
        await connection.OpenAsync(ct);

        await using (var reader = await command.ExecuteReaderAsync(ct))
        {
            if (await reader.ReadAsync(ct))
            {
                if (!reader.IsDBNull(0)) result.RoleName = reader.GetString(0);

                void AddIfSet(int ordinal, string flagName)
                {
                    if (!reader.IsDBNull(ordinal) && reader.GetByte(ordinal) == 1
                        && FlagToAlarmTypes.TryGetValue(flagName, out var types))
                        result.AllowedTypes.AddRange(types);
                }

                AddIfSet(1, "STOCKMAN");
                AddIfSet(2, "FINANCEMAN");
                AddIfSet(3, "ACCOUNTMAN");
                // SERVICEMAN(4)/PRODUCTMAN(5)/BARCODEMAN(6)/WAGEMAN(7): bilinen
                // bir EWP kategori eşleşmesi yok, kasıtlı olarak kullanılmıyor.
            }
        }

        _cache.Set(cacheKey, result, CacheDuration);
        return result;
    }
}
