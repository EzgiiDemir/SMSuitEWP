// backend_handoff/api/EwpThresholdsController.cs
//
// TASLAK — YENİ (06.07.2026). Flutter tarafının (lib/features/settings/settings_screen.dart)
// çağırdığı endpoint'ler. Firma bağlamı X-FirmCode header'ından gelir.
//
//   GET  /api/ewp/thresholds
//   POST /api/ewp/thresholds
//
// SQL kaynağı (zaten deploy edilmiş): smsuit_ewp/sql/03_tables_and_procs.sql
//   -> EWP_THRESHOLDS tablosu, EWP_UpdateThresholds + EWP_PeriodicRescan prosedürleri
//
// Program.cs'e eklenecek: builder.Services.AddScoped<EwpThresholdsRepository>();

using System.Data;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Data.SqlClient;

namespace SmMobileApi.Ewp;

public sealed class EwpThresholdsRepository
{
    private readonly IEwpFirmConnectionResolver _firmResolver;

    public EwpThresholdsRepository(IEwpFirmConnectionResolver firmResolver) => _firmResolver = firmResolver;

    public async Task<EwpThresholdsDto?> GetAsync(string firmCode, CancellationToken ct)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await using var command = new SqlCommand(
            "SELECT MinMarginPercent, MaxDiscountPercent, ManualPriceTolerancePercent, " +
            "MaxCancelsPerUserPerDay, InventoryDiffThreshold, StockWarningThreshold, BankAnomalyMultiplier, SaleDocumentTypes " +
            "FROM dbo.EWP_THRESHOLDS WHERE Id = 1", connection);
        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);
        if (!await reader.ReadAsync(ct)) return null;

        return new EwpThresholdsDto
        {
            MinMarginPercent = reader.GetDecimal(0),
            MaxDiscountPercent = reader.GetDecimal(1),
            ManualPriceTolerancePercent = reader.GetDecimal(2),
            MaxCancelsPerUserPerDay = reader.GetInt32(3),
            InventoryDiffThreshold = reader.GetDecimal(4),
            StockWarningThreshold = reader.GetInt32(5),
            BankAnomalyMultiplier = reader.GetDecimal(6),
            // SaleDocumentTypes eskiden burada okunmuyordu -> DTO'da olmadığından
            // her kaydetmede sessizce '1,7,9,10,11' varsayılanına dönüyordu (bug fix).
            SaleDocumentTypes = reader.IsDBNull(7) ? "1,7,9,10,11" : reader.GetString(7),
        };
    }

    /// <summary>Eşikleri günceller VE anında yeniden tarama tetikler (EWP_PeriodicRescan) —
    /// kullanıcı Ayarlar'ı kaydettiğinde yeni eşiklerle mevcut durumun hemen
    /// yeniden değerlendirilmesini sağlar.</summary>
    public async Task UpdateAsync(string firmCode, EwpThresholdsDto dto, CancellationToken ct)
    {
        var connectionString = await _firmResolver.ResolveConnectionStringAsync(firmCode, ct);
        await using var connection = new SqlConnection(connectionString);
        await connection.OpenAsync(ct);

        await using (var command = new SqlCommand("dbo.EWP_UpdateThresholds", connection) { CommandType = CommandType.StoredProcedure })
        {
            command.Parameters.AddWithValue("@MinMarginPercent", dto.MinMarginPercent);
            command.Parameters.AddWithValue("@MaxDiscountPercent", dto.MaxDiscountPercent);
            command.Parameters.AddWithValue("@ManualPriceTolerancePercent", dto.ManualPriceTolerancePercent);
            command.Parameters.AddWithValue("@MaxCancelsPerUserPerDay", dto.MaxCancelsPerUserPerDay);
            command.Parameters.AddWithValue("@InventoryDiffThreshold", dto.InventoryDiffThreshold);
            command.Parameters.AddWithValue("@StockWarningThreshold", dto.StockWarningThreshold);
            command.Parameters.AddWithValue("@BankAnomalyMultiplier", dto.BankAnomalyMultiplier);
            // Bug fix: bu parametre önceden hiç gönderilmiyordu, proc'un varsayılanına
            // ('1,7,9,10,11') sessizce düşülüyordu — artık DTO'dan geleni gönderiyoruz.
            command.Parameters.AddWithValue("@SaleDocumentTypes",
                string.IsNullOrWhiteSpace(dto.SaleDocumentTypes) ? "1,7,9,10,11" : dto.SaleDocumentTypes);
            await command.ExecuteNonQueryAsync(ct);
        }

        await using (var rescanCommand = new SqlCommand("dbo.EWP_PeriodicRescan", connection) { CommandType = CommandType.StoredProcedure })
        {
            await rescanCommand.ExecuteNonQueryAsync(ct);
        }
    }
}

[ApiController]
[Route("api/ewp/thresholds")]
public sealed class EwpThresholdsController : ControllerBase
{
    private readonly EwpThresholdsRepository _repository;

    public EwpThresholdsController(EwpThresholdsRepository repository) => _repository = repository;

    private string? FirmCode => Request.Headers.TryGetValue("X-FirmCode", out var v) ? v.ToString() : null;

    [HttpGet]
    [ProducesResponseType(typeof(EwpThresholdsDto), StatusCodes.Status200OK)]
    [ProducesResponseType(StatusCodes.Status404NotFound)]
    public async Task<ActionResult<EwpThresholdsDto>> Get(CancellationToken ct)
    {
        if (string.IsNullOrEmpty(FirmCode)) return BadRequest(new { message = "X-FirmCode header gerekli." });
        var result = await _repository.GetAsync(FirmCode, ct);
        return result is null ? NotFound() : Ok(result);
    }

    [HttpPost]
    [ProducesResponseType(StatusCodes.Status200OK)]
    public async Task<IActionResult> Update(EwpThresholdsDto dto, CancellationToken ct)
    {
        if (string.IsNullOrEmpty(FirmCode)) return BadRequest(new { message = "X-FirmCode header gerekli." });
        await _repository.UpdateAsync(FirmCode, dto, ct);
        return Ok();
    }
}
