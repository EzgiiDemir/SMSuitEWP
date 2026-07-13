// backend_handoff/api/EwpWarningsController.cs
//
// GÜNCELLENDİ (07.07.2026 — RBAC turu) — Flutter tarafının
// (lib/features/warnings/ewp_service.dart) çağırdığı endpoint'ler. Firma
// bağlamı X-FirmCode header'ından gelir (mevcut EmpDashboard vb. endpoint'lerle
// AYNI mekanizma).
//
// RBAC (kullanıcı onaylı karar): TÜM okuma uçları artık X-UserCode header'ını
// da ZORUNLU ister ve dönen sonucu IEwpRoleResolver'dan aldığı izinli tip
// listesine göre SUNUCU TARAFINDA filtreler — istemcinin gönderdiği hiçbir
// role/tip bilgisine güvenilmez (bkz. EwpRoleResolver.cs,
// sql_referans/05_rbac_yetkilendirme.sql — SMSUIT_TEST1'de doğrulandı).
//
//   GET  /api/ewp/warnings?onlyCritical=&fromDate=&toDate=&includeAcknowledged=          (ESKİ — sayfalamasız, geriye dönük uyumluluk için KORUNUYOR)
//   GET  /api/ewp/warnings/paged?pageNumber=&pageSize=&...                                (YENİ — istemciler BUNU kullanmalı)
//   GET  /api/ewp/warnings/summary                                                        (YENİ — dashboard tek istekte özet alır)
//   POST /api/ewp/warnings/{id}/acknowledge?actedBy=999
//   POST /api/ewp/warnings/bulk-acknowledge                     body: {ids:[...]}         (YENİ)
//   POST /api/ewp/warnings/bulk-acknowledge-by-filter            body: {warningType,severity} (YENİ)
//   POST /api/ewp/warnings/{id}/view?viewedBy=999                                         (YENİ — "Görüldü" != "Onaylandı")
//   GET  /api/ewp/alarm-types                                                              (YENİ — dinamik alarm tipleri)
//   GET  /api/ewp/dashboard-cards                                                          (YENİ — dinamik dashboard kartları)
//   GET  /api/ewp/my-role                                                                  (YENİ — RBAC: Ayarlar ekranının salt-okunur rol göstergesi)
//
// Bu endpoint'ler deploy edilene kadar Flutter tarafı bağlantı hatası alır
// ve sessizce offline önbelleğe düşer — uygulama çökmez.

using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Mvc;
using SmMobileApi.Ewp;

namespace SmMobileApi.Controllers.Ewp;

[ApiController]
[Route("api/ewp/warnings")]
public sealed class EwpWarningsController : ControllerBase
{
    private readonly EwpWarningLogRepository _repository;
    private readonly IEwpRoleResolver _roleResolver;

    public EwpWarningsController(EwpWarningLogRepository repository, IEwpRoleResolver roleResolver)
    {
        _repository = repository;
        _roleResolver = roleResolver;
    }

    private string? FirmCode => Request.Headers.TryGetValue("X-FirmCode", out var v) ? v.ToString() : null;
    private string? UserCode => Request.Headers.TryGetValue("X-UserCode", out var v) ? v.ToString() : null;

    private ActionResult? RequireFirmCode() =>
        string.IsNullOrEmpty(FirmCode) ? BadRequest(new { message = "X-FirmCode header gerekli." }) : null;

    /// <summary>RBAC: okuma uçlarının hepsi bunu çağırır. X-UserCode eksikse
    /// (eski istemci sürümü, ya da kasıtlı atlatma denemesi) İSTEK REDDEDİLİR —
    /// "bilinmiyorsa geniş yetki ver" ASLA yapılmaz.</summary>
    private async Task<(ActionResult? Error, string AllowedTypesCsv)> RequireRoleAsync(CancellationToken ct)
    {
        if (string.IsNullOrEmpty(UserCode))
            return (BadRequest(new { message = "X-UserCode header gerekli (RBAC)." }), "");
        var role = await _roleResolver.ResolveAsync(FirmCode!, UserCode, ct);
        return (null, role.AllowedTypesCsv);
    }

    [HttpGet]
    [ProducesResponseType(typeof(List<EwpWarningLogEntry>), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<List<EwpWarningLogEntry>>> GetActive(
        [FromQuery] bool onlyCritical, [FromQuery] DateTime? fromDate, [FromQuery] DateTime? toDate,
        [FromQuery] bool includeAcknowledged, CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var (roleErr, allowed) = await RequireRoleAsync(ct);
        if (roleErr is not null) return roleErr;
        return Ok(await _repository.GetActiveAsync(FirmCode!, onlyCritical, fromDate, toDate, includeAcknowledged, allowed, ct));
    }

    [HttpGet("paged")]
    [ProducesResponseType(typeof(PagedResult<EwpWarningLogEntry>), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<PagedResult<EwpWarningLogEntry>>> GetActivePaged(
        [FromQuery] bool onlyCritical, [FromQuery] DateTime? fromDate, [FromQuery] DateTime? toDate,
        [FromQuery] string? warningType, [FromQuery] bool includeAcknowledged,
        [FromQuery] int pageNumber = 1, [FromQuery] int pageSize = 50, CancellationToken ct = default)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var (roleErr, allowed) = await RequireRoleAsync(ct);
        if (roleErr is not null) return roleErr;
        return Ok(await _repository.GetActivePagedAsync(
            FirmCode!, onlyCritical, fromDate, toDate, warningType, includeAcknowledged, pageNumber, pageSize, allowed, ct));
    }

    [HttpGet("summary")]
    [ProducesResponseType(typeof(WarningsSummaryDto), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<WarningsSummaryDto>> GetSummary(CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var (roleErr, allowed) = await RequireRoleAsync(ct);
        if (roleErr is not null) return roleErr;
        return Ok(await _repository.GetSummaryAsync(FirmCode!, allowed, ct));
    }

    [HttpGet("critical")]
    [ProducesResponseType(typeof(List<EwpWarningLogEntry>), StatusCodes.Status200OK)]
    public async Task<ActionResult<List<EwpWarningLogEntry>>> GetCritical(CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var (roleErr, allowed) = await RequireRoleAsync(ct);
        if (roleErr is not null) return roleErr;
        return Ok(await _repository.GetActiveAsync(FirmCode!, onlyCritical: true, null, null, includeAcknowledged: false, allowed, ct));
    }

    [HttpPost("{id:long}/acknowledge")]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<IActionResult> Acknowledge(long id, [FromQuery] string? actedBy, CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var found = await _repository.AcknowledgeAsync(FirmCode!, id, actedBy, ct);
        return found ? Ok() : NotFound();
    }

    [HttpPost("bulk-acknowledge")]
    [ProducesResponseType(typeof(int), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<int>> BulkAcknowledge([FromBody] BulkAcknowledgeRequest request, [FromQuery] string? actedBy, CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        if (request.Ids.Count == 0) return BadRequest(new { message = "En az bir id gerekli." });
        var count = await _repository.BulkAcknowledgeAsync(FirmCode!, request.Ids, actedBy, ct);
        return Ok(new { acknowledgedCount = count });
    }

    [HttpPost("bulk-acknowledge-by-filter")]
    [ProducesResponseType(typeof(int), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<int>> BulkAcknowledgeByFilter([FromBody] BulkAcknowledgeByFilterRequest request, [FromQuery] string? actedBy, CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var count = await _repository.BulkAcknowledgeByFilterAsync(FirmCode!, request.WarningType, request.Severity, actedBy, ct);
        return Ok(new { acknowledgedCount = count });
    }

    [HttpPost("{id:long}/view")]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<IActionResult> MarkViewed(long id, [FromQuery] string? viewedBy, CancellationToken ct)
    {
        if (RequireFirmCode() is { } bad) return bad;
        var found = await _repository.MarkViewedAsync(FirmCode!, id, viewedBy, ct);
        return found ? Ok() : NotFound();
    }
}

[ApiController]
[Route("api/ewp")]
public sealed class EwpRegistryController : ControllerBase
{
    private readonly EwpWarningLogRepository _repository;
    private readonly IEwpRoleResolver _roleResolver;

    public EwpRegistryController(EwpWarningLogRepository repository, IEwpRoleResolver roleResolver)
    {
        _repository = repository;
        _roleResolver = roleResolver;
    }

    private string? FirmCode => Request.Headers.TryGetValue("X-FirmCode", out var v) ? v.ToString() : null;
    private string? UserCode => Request.Headers.TryGetValue("X-UserCode", out var v) ? v.ToString() : null;

    /// <summary>RBAC: Ayarlar ekranının salt-okunur rol göstergesi. Kullanıcı
    /// artık kendi rolünü SEÇEMEZ (önceki client-side radio-button kaldırıldı)
    /// — burası, sunucunun (GIGASOFT/firma DB'sindeki USERS.GROUP_CODE'dan
    /// çözülen) GERÇEK rolü döner.</summary>
    [HttpGet("my-role")]
    [ProducesResponseType(StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<IActionResult> GetMyRole(CancellationToken ct)
    {
        if (string.IsNullOrEmpty(FirmCode)) return BadRequest(new { message = "X-FirmCode header gerekli." });
        if (string.IsNullOrEmpty(UserCode)) return BadRequest(new { message = "X-UserCode header gerekli." });
        var role = await _roleResolver.ResolveAsync(FirmCode, UserCode, ct);
        return Ok(new { role = role.RoleName, allowedTypes = role.AllowedTypes });
    }

    [HttpGet("alarm-types")]
    [ProducesResponseType(typeof(List<AlarmTypeDto>), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<List<AlarmTypeDto>>> GetAlarmTypes(CancellationToken ct)
    {
        if (string.IsNullOrEmpty(FirmCode)) return BadRequest(new { message = "X-FirmCode header gerekli." });
        return Ok(await _repository.GetAlarmTypesAsync(FirmCode, ct));
    }

    [HttpGet("dashboard-cards")]
    [ProducesResponseType(typeof(List<DashboardCardDto>), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status400BadRequest)]
    public async Task<ActionResult<List<DashboardCardDto>>> GetDashboardCards(CancellationToken ct)
    {
        if (string.IsNullOrEmpty(FirmCode)) return BadRequest(new { message = "X-FirmCode header gerekli." });
        return Ok(await _repository.GetDashboardCardsAsync(FirmCode, ct));
    }
}
