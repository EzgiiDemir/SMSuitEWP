// backend_handoff/api/EwpStockController.cs
//
// *** SÜPERSEDE EDİLDİ (06.07.2026) — KULLANMAYIN ***
// Stok uyarıları artık genel EwpWarningsController (/api/ewp/warnings)
// üzerinden geliyor — EWP_WARNING_LOG zaten NEGATIVE_STOCK/LOW_STOCK
// tiplerini içeriyor (trigger + periyodik tarama tarafından yazılıyor).
// Ayrı bir stok endpoint'ine gerek yok. Sadece tarihçe/referans için
// duruyor. Güncel mimari için README.md'ye bakın.
//
// TASLAK / HAND-OFF dosyasıdır — bu repo'da çalışan bir backend projesi
// YOKTUR (bu dizin sadece Flutter mobil uygulamasıdır). Bu dosya,
// SM Mobile API (ASP.NET Core) projesine eklenmek üzere hazırlanmış bir
// taslaktır; gerçek projeye taşırken namespace, DI (connection string,
// IConfiguration) ve hata/log altyapısını mevcut projeye göre uyarlayın.
//
// Çağırdığı prosedür/view: backend_handoff/sql/EWP_GetStockWarnings.sql (EWP_LOW_STOCK & VW_EWP_NEGATIVE_STOCK)
//
// Flutter tarafı (lib/features/warnings/ewp_service.dart) bu endpoint'i
// ZATEN şu imzayla çağırıyor — burada hiçbir değişiklik gerekmez:
//   GET /api/ewp/stock/warnings?minStokEsigi=0   (Uyarı 1: Stok Eksiye Düştü)
//   GET /api/ewp/stock/warnings?minStokEsigi=5   (Uyarı 2: Minimum Stok Altı)
//
// NOT: "/api/SalesAnalysis/stock-warnings" diye bir endpoint swagger.json'da
// YOK (2026-06-29 doğrulaması) — Flutter tarafı artık /api/ewp/stock/warnings'i
// çağırıyor, bu controller'ın rotasıyla birebir eşleşiyor.

using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;

namespace SmMobileApi.Controllers.Ewp;

public sealed class EwpStockWarning
{
    public string Barcode { get; set; } = string.Empty;
    public string? ProductName { get; set; }
    public decimal CurrentStock { get; set; }
    public int Threshold { get; set; }
    public string Severity { get; set; } = string.Empty;
    public string WarningType { get; set; } = string.Empty;
}

[ApiController]
[Route("api/ewp/stock")]
public sealed class EwpStockController : ControllerBase
{
    private readonly string _connectionString;

    // TODO: Mevcut projede zaten bir IConfiguration / connection factory
    // varsa onu enjekte edin; burada sadece taslak olarak gösterilmiştir.
    public EwpStockController(IConfiguration configuration)
    {
        _connectionString = configuration.GetConnectionString("SmSuitDb")
            ?? throw new InvalidOperationException("SmSuitDb connection string bulunamadı.");
    }

    /// <summary>
    /// Uyarı 1 (Stok Eksiye Düştü) ve Uyarı 2 (Minimum Stok Altı) — tek
    /// endpoint, minStokEsigi parametresiyle ayrışır.
    /// minStokEsigi = 0   -> sadece negatif stok (CRITICAL)
    /// minStokEsigi = N>0 -> N'in altındaki tüm stoklar (CRITICAL + WARNING)
    /// </summary>
    [HttpGet("warnings")]
    [ProducesResponseType(typeof(List<EwpStockWarning>), StatusCodes.Status200OK)]
    public async Task<ActionResult<List<EwpStockWarning>>> GetStockWarnings(
        [FromQuery] int minStokEsigi = 0,
        CancellationToken ct = default)
    {
        var results = new List<EwpStockWarning>();

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand("dbo.EWP_LOW_STOCK", connection)
        {
            CommandType = System.Data.CommandType.StoredProcedure,
        };
        command.Parameters.AddWithValue("@MinStockQty", minStokEsigi);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordProductName = reader.GetOrdinal("ProductName");

        while (await reader.ReadAsync(ct))
        {
            results.Add(new EwpStockWarning
            {
                Barcode = reader.GetString(reader.GetOrdinal("Barcode")),
                ProductName = reader.IsDBNull(ordProductName) ? null : reader.GetString(ordProductName),
                // IN_QUANTITY/OUT_QUANTITY'nin altındaki gerçek SQL tipi
                // (INT/FLOAT/NUMERIC) bilinmiyor — GetDecimal yerine Convert
                // kullanmak, tip ne olursa olsun InvalidCastException riskini
                // ortadan kaldırır.
                CurrentStock = Convert.ToDecimal(reader.GetValue(reader.GetOrdinal("CurrentStock"))),
                Threshold = reader.GetInt32(reader.GetOrdinal("Threshold")),
                Severity = reader.GetString(reader.GetOrdinal("Severity")),
                WarningType = reader.GetString(reader.GetOrdinal("WarningType")),
            });
        }

        return Ok(results);
    }
}
