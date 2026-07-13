// backend_handoff/api/EwpWarningLogRepository.cs
//
// GÜNCELLENDİ (07.07.2026 — "master prompt" turu) — denetim kaydı, "master
// prompt"un açık talebi üzerine HAFİF/SEÇİCİ biçimde geri getirildi (sadece
// görüntüleme/onay gibi anlamlı olaylarda bir satır — poll başına değil,
// eskiden kaldırılma sebebi olan "veri şişmesi" tekrarlanmıyor). Sayfalama,
// özet, toplu onay ve görüntüleme-takibi eklendi. IEwpFirmConnectionResolver
// ile her çağrıda o an seçili firmanın (X-FirmCode) veritabanına bağlanır.
// SQL kaynağı: sql_referans/03_tables_and_procs.sql + 04_dinamik_yapi_ve_duzeltmeler.sql
// (ikisi de ZATEN deploy edilmiş OLMALI — burada sadece EXEC ediliyor).

using System;
using System.Collections.Generic;
using System.Data;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;

namespace SmMobileApi.Ewp;

public sealed class EwpWarningLogRepository
{
    private readonly IEwpFirmConnectionResolver _firmResolver;

    public EwpWarningLogRepository(IEwpFirmConnectionResolver firmResolver) => _firmResolver = firmResolver;

    private static EwpWarningLogEntry ReadEntry(SqlDataReader reader)
    {
        int Ord(string name) => reader.GetOrdinal(name);
        bool HasColumn(string name)
        {
            for (int i = 0; i < reader.FieldCount; i++)
                if (string.Equals(reader.GetName(i), name, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        var entry = new EwpWarningLogEntry
        {
            Id = reader.GetInt64(Ord("Id")),
            WarningType = reader.GetString(Ord("WarningType")),
            Severity = reader.GetString(Ord("Severity")),
            Title = reader.GetString(Ord("Title")),
            Message = reader.GetString(Ord("Message")),
            EntityType = reader.IsDBNull(Ord("EntityType")) ? null : reader.GetString(Ord("EntityType")),
            EntityId = reader.IsDBNull(Ord("EntityId")) ? null : reader.GetString(Ord("EntityId")),
            CreatedAt = reader.GetDateTime(Ord("CreatedAt")),
            FirstDetectedAt = reader.GetDateTime(Ord("FirstDetectedAt")),
            IsAcknowledged = reader.GetBoolean(Ord("IsAcknowledged")),
            AcknowledgedBy = reader.IsDBNull(Ord("AcknowledgedBy")) ? null : reader.GetString(Ord("AcknowledgedBy")),
            AcknowledgedAt = reader.IsDBNull(Ord("AcknowledgedAt")) ? null : reader.GetDateTime(Ord("AcknowledgedAt")),
        };

        // Bu kolonlar 04_dinamik_yapi_ve_duzeltmeler.sql çalıştırılmadan önce
        // yoktur — migration henüz uygulanmamış bir DB'ye karşı da kırılmadan
        // çalışabilmesi için varlık kontrolü yapılır.
        if (HasColumn("StatusCode")) entry.StatusCode = reader.IsDBNull(Ord("StatusCode")) ? "UNREAD" : reader.GetString(Ord("StatusCode"));
        if (HasColumn("FirstViewedAt") && !reader.IsDBNull(Ord("FirstViewedAt"))) entry.FirstViewedAt = reader.GetDateTime(Ord("FirstViewedAt"));
        if (HasColumn("LastViewedAt") && !reader.IsDBNull(Ord("LastViewedAt"))) entry.LastViewedAt = reader.GetDateTime(Ord("LastViewedAt"));
        if (HasColumn("ViewedBy") && !reader.IsDBNull(Ord("ViewedBy"))) entry.ViewedBy = reader.GetString(Ord("ViewedBy"));
        if (HasColumn("ViewCount") && !reader.IsDBNull(Ord("ViewCount"))) entry.ViewCount = reader.GetInt32(Ord("ViewCount"));
        return entry;
    }

    public async Task<List<EwpWarningLogEntry>> GetActiveAsync(
        string firmCode, bool onlyCritical, DateTime? fromDate, DateTime? toDate,
        bool includeAcknowledged, string? allowedTypesCsv = null, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        var result = new List<EwpWarningLogEntry>();

        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(ct);

        SqlCommand command;
        if (includeAcknowledged)
        {
            // Tüm zamanlar / tarih aralığı — Flutter tarafı "Uyarılar" listesi
            // için FirstDetectedAt üzerinden filtreler (CreatedAt sürekli
            // "bugün"e yenilendiği için tarih aralığında kullanılamaz).
            var where = new List<string> { "1=1" };
            if (fromDate.HasValue) where.Add("FirstDetectedAt >= @FromDate");
            if (toDate.HasValue) where.Add("FirstDetectedAt <= @ToDate");
            // RBAC: rol bazlı izinli tip listesi burada da (literal SQL dalı)
            // ZORUNLU kılınır — sadece stored procedure yolu değil, her iki
            // sorgu yolu da role saygı göstermeli.
            if (allowedTypesCsv != null) where.Add("WarningType IN (SELECT Value FROM dbo.EWP_SplitCsv(@AllowedTypesCsv))");
            command = new SqlCommand($@"
                SELECT Id, WarningType, Severity, Title, Message, EntityType, EntityId,
                       CreatedAt, FirstDetectedAt, IsAcknowledged, AcknowledgedBy, AcknowledgedAt
                FROM dbo.EWP_WARNING_LOG
                WHERE {string.Join(" AND ", where)}
                ORDER BY IsAcknowledged ASC, CreatedAt DESC", connection);
            if (fromDate.HasValue) command.Parameters.AddWithValue("@FromDate", fromDate.Value);
            if (toDate.HasValue) command.Parameters.AddWithValue("@ToDate", toDate.Value);
            if (allowedTypesCsv != null) command.Parameters.AddWithValue("@AllowedTypesCsv", allowedTypesCsv);
        }
        else
        {
            // Bildirim/aktif liste — sadece onaylanmamışlar (EWP_GetActiveWarnings zaten bunu yapar).
            command = new SqlCommand("dbo.EWP_GetActiveWarnings", connection) { CommandType = CommandType.StoredProcedure };
            command.Parameters.AddWithValue("@OnlyCritical", onlyCritical);
            if (fromDate.HasValue) command.Parameters.AddWithValue("@FromDate", fromDate.Value);
            if (toDate.HasValue) command.Parameters.AddWithValue("@ToDate", toDate.Value);
            command.Parameters.AddWithValue("@AllowedTypesCsv", (object?)allowedTypesCsv ?? DBNull.Value);
        }

        await using (command)
        await using (var reader = await command.ExecuteReaderAsync(ct))
        {
            while (await reader.ReadAsync(ct))
                result.Add(ReadEntry(reader));
        }

        return result;
    }

    /// <summary>Sayfalama destekli sürüm — dashboard/liste ekranları BUNU kullanmalı.
    /// EWP_GetActiveWarningsPaged (04_dinamik_yapi_ve_duzeltmeler.sql) tek seferde en
    /// fazla 500 satır döner; 28.000+ satırlık gerçek olayda bile güvenlidir.</summary>
    public async Task<PagedResult<EwpWarningLogEntry>> GetActivePagedAsync(
        string firmCode, bool onlyCritical, DateTime? fromDate, DateTime? toDate,
        string? warningType, bool includeAcknowledged, int pageNumber, int pageSize,
        string? allowedTypesCsv = null, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand("dbo.EWP_GetActiveWarningsPaged", connection) { CommandType = CommandType.StoredProcedure };
        command.Parameters.AddWithValue("@OnlyCritical", onlyCritical);
        command.Parameters.AddWithValue("@FromDate", (object?)fromDate ?? DBNull.Value);
        command.Parameters.AddWithValue("@ToDate", (object?)toDate ?? DBNull.Value);
        command.Parameters.AddWithValue("@WarningType", (object?)warningType ?? DBNull.Value);
        command.Parameters.AddWithValue("@IncludeAcknowledged", includeAcknowledged);
        command.Parameters.AddWithValue("@PageNumber", pageNumber);
        command.Parameters.AddWithValue("@PageSize", pageSize);
        command.Parameters.AddWithValue("@AllowedTypesCsv", (object?)allowedTypesCsv ?? DBNull.Value);
        var totalOut = new SqlParameter("@TotalCount", SqlDbType.Int) { Direction = ParameterDirection.Output };
        command.Parameters.Add(totalOut);

        var items = new List<EwpWarningLogEntry>();
        await connection.OpenAsync(ct);
        await using (var reader = await command.ExecuteReaderAsync(ct))
        {
            while (await reader.ReadAsync(ct))
                items.Add(ReadEntry(reader));
        }

        return new PagedResult<EwpWarningLogEntry>
        {
            Items = items,
            TotalCount = totalOut.Value is int n ? n : items.Count,
            PageNumber = pageNumber,
            PageSize = pageSize,
        };
    }

    /// <summary>Dashboard'un tek istekte ihtiyaç duyduğu özet — tam listeyi hiç çekmez.</summary>
    public async Task<WarningsSummaryDto> GetSummaryAsync(string firmCode, string? allowedTypesCsv = null, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand("dbo.EWP_GetWarningsSummary", connection) { CommandType = CommandType.StoredProcedure };
        command.Parameters.AddWithValue("@AllowedTypesCsv", (object?)allowedTypesCsv ?? DBNull.Value);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var summary = new WarningsSummaryDto();
        if (await reader.ReadAsync(ct))
        {
            summary.ActiveCount = reader.IsDBNull(0) ? 0 : reader.GetInt32(0);
            summary.CriticalCount = reader.IsDBNull(1) ? 0 : reader.GetInt32(1);
            summary.WarningCount = reader.IsDBNull(2) ? 0 : reader.GetInt32(2);
            summary.InfoCount = reader.IsDBNull(3) ? 0 : reader.GetInt32(3);
        }

        if (await reader.NextResultAsync(ct))
        {
            while (await reader.ReadAsync(ct))
            {
                summary.ByType.Add(new WarningTypeCountDto
                {
                    WarningType = reader.GetString(0),
                    ActiveCount = reader.GetInt32(1),
                });
            }
        }
        return summary;
    }

    /// <returns>true ise satır bulundu ve işaretlendi.</returns>
    public async Task<bool> AcknowledgeAsync(string firmCode, long id, string? acknowledgedBy, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand("dbo.EWP_AcknowledgeWarning", connection) { CommandType = CommandType.StoredProcedure };
        command.Parameters.AddWithValue("@Id", id);
        command.Parameters.AddWithValue("@AcknowledgedBy", acknowledgedBy ?? (object)DBNull.Value);
        await connection.OpenAsync(ct);
        var rowsAffected = await command.ExecuteScalarAsync(ct);
        return rowsAffected is int n && n > 0;
    }

    /// <summary>28.619 satırlık gerçek backlog'un kanıtladığı gibi, tekil onay tek başına
    /// yetersiz — bu, toplu onay için gerçek bir çözümdür (bkz. Tüm Problemler raporu §Kritik).</summary>
    public async Task<int> BulkAcknowledgeAsync(string firmCode, List<long> ids, string? acknowledgedBy, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand("dbo.EWP_BulkAcknowledgeWarnings", connection) { CommandType = CommandType.StoredProcedure };
        command.Parameters.AddWithValue("@Ids", string.Join(",", ids));
        command.Parameters.AddWithValue("@AcknowledgedBy", acknowledgedBy ?? (object)DBNull.Value);
        await connection.OpenAsync(ct);
        var rowsAffected = await command.ExecuteScalarAsync(ct);
        return rowsAffected is int n ? n : 0;
    }

    public async Task<int> BulkAcknowledgeByFilterAsync(string firmCode, string? warningType, string? severity, string? acknowledgedBy, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand("dbo.EWP_BulkAcknowledgeByFilter", connection) { CommandType = CommandType.StoredProcedure };
        command.Parameters.AddWithValue("@WarningType", (object?)warningType ?? DBNull.Value);
        command.Parameters.AddWithValue("@Severity", (object?)severity ?? DBNull.Value);
        command.Parameters.AddWithValue("@AcknowledgedBy", acknowledgedBy ?? (object)DBNull.Value);
        await connection.OpenAsync(ct);
        var rowsAffected = await command.ExecuteScalarAsync(ct);
        return rowsAffected is int n ? n : 0;
    }

    /// <summary>"Görüldü" — onaydan (Acknowledge) BAĞIMSIZ, ilk/son görüntüleme + kim/kaç kez takibi.</summary>
    public async Task<bool> MarkViewedAsync(string firmCode, long id, string? viewedBy, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand("dbo.EWP_MarkWarningViewed", connection) { CommandType = CommandType.StoredProcedure };
        command.Parameters.AddWithValue("@Id", id);
        command.Parameters.AddWithValue("@ViewedBy", viewedBy ?? (object)DBNull.Value);
        await connection.OpenAsync(ct);
        var rowsAffected = await command.ExecuteScalarAsync(ct);
        return rowsAffected is int n && n > 0;
    }

    /// <summary>EWP_ALARM_TYPES — Flutter'daki sabit WarningType enum'ının veritabanı karşılığı.
    /// Yeni bir tip eklemek burada bir INSERT'tir, kod değişikliği/derleme gerekmez.</summary>
    public async Task<List<AlarmTypeDto>> GetAlarmTypesAsync(string firmCode, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand(
            "SELECT Code, Label, Description, DefaultSeverity, ColorHex, IconName, SortOrder, IsActive " +
            "FROM dbo.EWP_ALARM_TYPES WHERE IsActive = 1 ORDER BY SortOrder", connection);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var list = new List<AlarmTypeDto>();
        while (await reader.ReadAsync(ct))
        {
            list.Add(new AlarmTypeDto
            {
                Code = reader.GetString(0), Label = reader.GetString(1), Description = reader.GetString(2),
                DefaultSeverity = reader.GetString(3), ColorHex = reader.GetString(4), IconName = reader.GetString(5),
                SortOrder = reader.GetInt32(6), IsActive = reader.GetBoolean(7),
            });
        }
        return list;
    }

    /// <summary>EWP_DASHBOARD_CARDS — dashboard'un kod içinde SABİT kart taşımaması için.</summary>
    public async Task<List<DashboardCardDto>> GetDashboardCardsAsync(string firmCode, CancellationToken ct = default)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand(
            "SELECT Code, Label, MetricType, LinkedAlarmTypeCode, ColorHex, IconName, SortOrder, IsActive " +
            "FROM dbo.EWP_DASHBOARD_CARDS WHERE IsActive = 1 ORDER BY SortOrder", connection);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        var list = new List<DashboardCardDto>();
        while (await reader.ReadAsync(ct))
        {
            list.Add(new DashboardCardDto
            {
                Code = reader.GetString(0), Label = reader.GetString(1), MetricType = reader.GetString(2),
                LinkedAlarmTypeCode = reader.IsDBNull(3) ? null : reader.GetString(3),
                ColorHex = reader.GetString(4), IconName = reader.GetString(5),
                SortOrder = reader.GetInt32(6), IsActive = reader.GetBoolean(7),
            });
        }
        return list;
    }
}
