// backend_handoff/api/EwpModels.cs
//
// GÜNCELLENDİ (07.07.2026 — "master prompt" turu) — dinamik alarm tipi/dashboard
// kartı, sayfalama, toplu onay, görüntüleme takibi ve eşik-alan-eksikliği
// düzeltmesi eklendi. SQL kaynağı: backend_handoff/sql_referans/04_dinamik_yapi_ve_duzeltmeler.sql
// (03_tables_and_procs.sql'in üzerine eklenir, onu değiştirmez).

using System;
using System.Collections.Generic;

namespace SmMobileApi.Ewp;

/// <summary>
/// EWP_WARNING_LOG'dan okunan, Flutter'a (EwpWarning.fromJson) birebir
/// gönderilen okuma modeli. ASP.NET Core'un varsayılan System.Text.Json
/// camelCase serileştirmesiyle id/warningType/severity/... olarak çıkar.
/// </summary>
public sealed class EwpWarningLogEntry
{
    public long Id { get; set; }
    public string WarningType { get; set; } = string.Empty;
    public string Severity { get; set; } = string.Empty;
    public string Title { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
    public string? EntityType { get; set; }
    public string? EntityId { get; set; }
    /// <summary>Son ne zaman hâlâ geçerli olduğu doğrulandı — hâlâ aktif
    /// sorunlarda her taramada bugüne yenilenir. Bildirim ("bugün yeni mi")
    /// mantığı Flutter tarafında BUNU kullanır.</summary>
    public DateTime CreatedAt { get; set; }
    /// <summary>İlk ne zaman ortaya çıktığı — asla değişmez. Flutter
    /// tarafındaki tarih filtresi/geçmiş görünümü BUNU kullanır.</summary>
    public DateTime FirstDetectedAt { get; set; }
    public bool IsAcknowledged { get; set; }
    public string? AcknowledgedBy { get; set; }
    public DateTime? AcknowledgedAt { get; set; }

    /// <summary>Okunmadı/Okundu/İşleme Alındı/Durum Bekliyor/Onaylandı/Kapatıldı — bkz. EWP_WARNING_STATUS.</summary>
    public string StatusCode { get; set; } = "UNREAD";
    /// <summary>"Görüldü" (view), "Onaylandı" (acknowledge) ile AYNI şey değildir — bir kullanıcı
    /// bir uyarıyı onaylamadan da görüntülemiş olabilir. Bu dört alan bunu ayrı ayrı takip eder.</summary>
    public DateTime? FirstViewedAt { get; set; }
    public DateTime? LastViewedAt { get; set; }
    public string? ViewedBy { get; set; }
    public int ViewCount { get; set; }
}

/// <summary>Sayfalama zarfı — hiçbir uç tek seferde sınırsız satır dönmemeli (bkz. 28.619 satırlık gerçek olay).</summary>
public sealed class PagedResult<T>
{
    public List<T> Items { get; set; } = new();
    public int TotalCount { get; set; }
    public int PageNumber { get; set; }
    public int PageSize { get; set; }
}

public sealed class WarningsSummaryDto
{
    public int ActiveCount { get; set; }
    public int CriticalCount { get; set; }
    public int WarningCount { get; set; }
    public int InfoCount { get; set; }
    public List<WarningTypeCountDto> ByType { get; set; } = new();
}

public sealed class WarningTypeCountDto
{
    public string WarningType { get; set; } = string.Empty;
    public int ActiveCount { get; set; }
}

/// <summary>EWP_ALARM_TYPES satırı — Flutter'daki sabit WarningType enum'ının yerini alır.
/// Yeni bir alarm tipi eklemek artık burada bir satır INSERT'tir, kod/derleme/mağaza yayını gerekmez.</summary>
public sealed class AlarmTypeDto
{
    public string Code { get; set; } = string.Empty;
    public string Label { get; set; } = string.Empty;
    public string Description { get; set; } = string.Empty;
    public string DefaultSeverity { get; set; } = string.Empty;
    public string ColorHex { get; set; } = string.Empty;
    public string IconName { get; set; } = string.Empty;
    public int SortOrder { get; set; }
    public bool IsActive { get; set; }
}

/// <summary>EWP_DASHBOARD_CARDS satırı — dashboard'un hangi kartları, hangi sırada,
/// hangi metrikle göstereceğini tanımlar (kod içinde sabit kart yoktur).</summary>
public sealed class DashboardCardDto
{
    public string Code { get; set; } = string.Empty;
    public string Label { get; set; } = string.Empty;
    public string MetricType { get; set; } = string.Empty; // ACTIVE_COUNT / CRITICAL_COUNT / WARNING_COUNT / TYPE_COUNT
    public string? LinkedAlarmTypeCode { get; set; }
    public string ColorHex { get; set; } = string.Empty;
    public string IconName { get; set; } = string.Empty;
    public int SortOrder { get; set; }
    public bool IsActive { get; set; }
}

public sealed class BulkAcknowledgeRequest
{
    public List<long> Ids { get; set; } = new();
}

public sealed class BulkAcknowledgeByFilterRequest
{
    public string? WarningType { get; set; }
    public string? Severity { get; set; }
}

public sealed class EwpThresholdsDto
{
    public decimal MinMarginPercent { get; set; }
    public decimal MaxDiscountPercent { get; set; }
    public decimal ManualPriceTolerancePercent { get; set; }
    public int MaxCancelsPerUserPerDay { get; set; }
    public decimal InventoryDiffThreshold { get; set; }
    public int StockWarningThreshold { get; set; }
    public decimal BankAnomalyMultiplier { get; set; }
    /// <summary>EKLENDİ (bug fix) — bu alan eksik olduğu için her "Kaydet"te
    /// sunucu tarafında sessizce '1,7,9,10,11' varsayılanına sıfırlanıyordu.</summary>
    public string SaleDocumentTypes { get; set; } = "1,7,9,10,11";
}
