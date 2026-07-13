// backend_handoff/api/EwpRuleEngineWorker.cs
//
// *** SÜPERSEDE EDİLDİ (06.07.2026) — KULLANMAYIN ***
// Bu IHostedService'i Program.cs'e EKLEMEYİN. Aynı işi artık SQL Server
// Agent Job (smsuit_ewp/sql/05_agent_job.sql) + 5 gerçek zamanlı trigger
// (04_realtime_triggers.sql) yapıyor — SMSUIT/SMSUIT_SAH/SMSUIT_DAU/
// SMSUIT_MENTES'te deploy edilmiş, canlı veriyle test edilmiş durumda,
// hatta 1 dakikalık pollingden daha iyi (olay anında tetiklenir). Sadece
// tarihçe/referans için duruyor. Güncel mimari için README.md'ye bakın.
//
// Doküman bölüm 10 "Çalışma Yöntemi": API belirli aralıklarla (1 dakika)
// ilgili tabloları kontrol eder, yeni riskli durum varsa EWP_WARNING_LOG'a
// yazar. Bu IHostedService o döngüyü temsil eder.
//
// Tüm sorgular 2026-06-30'da SMSUIT veritabanına (192.168.128.208, sa)
// canlı bağlanılarak doğrulanmış gerçek tablo/kolon adlarını kullanır:
// STK_LIST, STK_CARD, CURRENT_CARD_VIEW, CURRENT_TRANSACTION, VOUCHER.
// Mock veri YOKTUR. 10 uyarının tamamı artık veri çekiyor — "Sayım Farkı"
// için ayrı bir ham tablo yok, STK_LIST DOCUMENT_TYPE 254/255 satırlarının
// QUANTITY'si zaten düzeltme miktarının kendisi (bkz. FetchInventoryAdjustmentsAsync).
//
// Program.cs'e eklenmesi gereken satırlar:
//   var ewpThresholds = new EwpRuleThresholds();
//   builder.Configuration.GetSection("EwpRuleThresholds").Bind(ewpThresholds);
//   builder.Services.AddSingleton(ewpThresholds);
//   builder.Services.AddScoped<EwpWarningLogRepository>();
//   builder.Services.AddHostedService<EwpRuleEngineWorker>();

using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace SmMobileApi.Ewp;

public sealed class EwpRuleEngineWorker : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromMinutes(1);

    private readonly IServiceScopeFactory _scopeFactory;
    private readonly ILogger<EwpRuleEngineWorker> _logger;
    private readonly EwpRuleThresholds _thresholds;
    private readonly string _connectionString;

    public EwpRuleEngineWorker(
        IServiceScopeFactory scopeFactory,
        ILogger<EwpRuleEngineWorker> logger,
        EwpRuleThresholds thresholds,
        IConfiguration configuration)
    {
        _scopeFactory = scopeFactory;
        _logger = logger;
        _thresholds = thresholds;
        _connectionString = configuration.GetConnectionString("SmSuitDb")
            ?? throw new InvalidOperationException("SmSuitDb connection string bulunamadı.");
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(Interval);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await RunOnceAsync(stoppingToken);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "EWP rule engine taraması başarısız oldu.");
            }

            if (!await timer.WaitForNextTickAsync(stoppingToken)) break;
        }
    }

    private async Task RunOnceAsync(CancellationToken ct)
    {
        using var scope = _scopeFactory.CreateScope();
        var repository = scope.ServiceProvider.GetRequiredService<EwpWarningLogRepository>();

        var since = DateTime.Now - _thresholds.ScanLookback;

        // ── 1) Stok (Uyarı 1 & 2) ────────────────────────────────────────
        var stockWarnings = await FetchStockWarningsAsync(ct);

        // ── 2) Satış/fiyat/indirim/iptal kuralları ───────────────────────
        var recentLines = await FetchRecentStkListLinesAsync(since, ct);
        var cardsByBarcode = await FetchStkCardsByBarcodeAsync(ct);
        var recentVouchers = await FetchRecentCancelledVouchersAsync(since, ct);

        var lossSales = EwpRuleEngine.DetectLossSales(recentLines, _thresholds);
        var lowMargin = EwpRuleEngine.DetectLowMargin(recentLines, _thresholds);
        var manualPrice = EwpRuleEngine.DetectManualPriceChange(recentLines, cardsByBarcode, _thresholds);
        var highDiscount = EwpRuleEngine.DetectHighDiscount(recentLines, _thresholds);
        var cancelAnomaly = EwpRuleEngine.DetectVoucherCancelAnomaly(recentVouchers, _thresholds);

        // ── 3) Cari risk ──────────────────────────────────────────────────
        var cards = await FetchCurrentCardsAsync(ct);
        var transactions = await FetchOpenCurrentTransactionsAsync(ct);
        var customerRisk = EwpRuleEngine.DetectCustomerRisk(cards, transactions);

        // ── 4) Sayım farkı ────────────────────────────────────────────────
        // STK_LIST DOCUMENT_TYPE 254/255 (Sayım Fişi / Sıfırlama Sayım Fişi)
        // satırları zaten sistemin kendi hesapladığı düzeltme miktarını taşır
        // — ayrı bir "önce/sonra" hesaplaması gerekmiyor (bkz. FetchInventoryAdjustmentsAsync).
        var inventoryDiffs = await FetchInventoryAdjustmentsAsync(since, cardsByBarcode, ct);
        var inventoryWarnings = EwpRuleEngine.DetectInventoryDifference(inventoryDiffs, _thresholds);

        // ── 5) FinanceMan: banka işlemi anormalliği ─────────────────────────
        // SM Mobile API'de FinanceMan endpoint'i yok — dbo.BANK_TRANS_HEADER'a
        // doğrudan bağlanılır (bkz. FetchBankTransactionsAsync).
        var bankTransactions = await FetchBankTransactionsAsync(since, ct);
        var bankWarnings = EwpRuleEngine.DetectBankTransactionAnomaly(bankTransactions, _thresholds);

        var all = stockWarnings
            .Concat(lossSales)
            .Concat(lowMargin)
            .Concat(manualPrice)
            .Concat(highDiscount)
            .Concat(cancelAnomaly)
            .Concat(customerRisk)
            .Concat(inventoryWarnings)
            .Concat(bankWarnings);

        foreach (var warning in all)
        {
            await repository.LogAsync(warning, ct);
        }
    }

    // ─── Veri çekme metotları (2026-06-30 canlı şemayla doğrulandı) ────────

    private async Task<List<EwpWarningRecord>> FetchStockWarningsAsync(CancellationToken ct)
    {
        var result = new List<EwpWarningRecord>();

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand("dbo.EWP_LOW_STOCK", connection)
        {
            CommandType = System.Data.CommandType.StoredProcedure,
        };
        command.Parameters.AddWithValue("@MinStockQty", _thresholds.StockWarningThreshold);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordBarcode = reader.GetOrdinal("Barcode");
        var ordProductName = reader.GetOrdinal("ProductName");

        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordBarcode)) continue; // barkod yoksa hangi ürün olduğu belirsiz

            var barcode = reader.GetString(ordBarcode);
            var productName = reader.IsDBNull(ordProductName) ? null : reader.GetString(ordProductName);
            var currentStock = ReadDecimalOrZero(reader, reader.GetOrdinal("CurrentStock"));
            var severity = reader.GetString(reader.GetOrdinal("Severity"));
            var warningType = reader.GetString(reader.GetOrdinal("WarningType"));

            result.Add(new EwpWarningRecord
            {
                WarningType = warningType,
                Severity = severity,
                Title = warningType == "NEGATIVE_STOCK" ? "Stok eksiye düştü" : "Minimum stok seviyesinin altında",
                Message = $"{productName ?? barcode}: mevcut stok {currentStock:N2} " +
                          $"(eşik {_thresholds.StockWarningThreshold}).",
                EntityType = "STOCK",
                EntityId = barcode,
                SourceView = "EWP_LOW_STOCK",
                SourceRecordId = barcode,
            });
        }

        return result;
    }

    private async Task<List<StkListLine>> FetchRecentStkListLinesAsync(DateTime since, CancellationToken ct)
    {
        var result = new List<StkListLine>();

        // NOT: OPEN_DATE kullanılır, TIME değil — STK_LIST.TIME canlı veride
        // tüm satırlarda NULL (2026-06-30 doğrulaması, 189/189 satır).
        const string sql = """
            SELECT BARCODE, STK_NAME, CURRENT_CODE, DOCUMENT_NO, DEPOT_CODE, PERSONNEL_CODE,
                   DOCUMENT_TYPE, CANCELED, QUANTITY, UNIT_PRICE, DISCOUNTED_UNIT_PRICE,
                   DISCOUNT_PERCENTAGE, DISCOUNT_PERCENTAGE2, ALT_DISCOUNT_PERC, CURRENT_DISCOUNT_PERC,
                   COST, CARD_COST, PROFIT_PERCENTAGE, OPEN_DATE
            FROM dbo.STK_LIST
            WHERE OPEN_DATE >= @Since
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);
        command.Parameters.AddWithValue("@Since", since);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordBarcode = reader.GetOrdinal("BARCODE");
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordBarcode)) continue; // barkod yoksa kural motoru için kullanılamaz

            result.Add(new StkListLine
            {
                Barcode = reader.GetString(ordBarcode),
                StkName = ReadNullableString(reader, reader.GetOrdinal("STK_NAME")),
                CurrentCode = ReadNullableString(reader, reader.GetOrdinal("CURRENT_CODE")),
                DocumentNo = ReadNullableString(reader, reader.GetOrdinal("DOCUMENT_NO")),
                DepotCode = ReadNullableString(reader, reader.GetOrdinal("DEPOT_CODE")),
                PersonnelCode = ReadNullableString(reader, reader.GetOrdinal("PERSONNEL_CODE")),
                DocumentType = ReadIntOrZero(reader, reader.GetOrdinal("DOCUMENT_TYPE")),
                Canceled = ReadIntOrZero(reader, reader.GetOrdinal("CANCELED")),
                Quantity = ReadDecimalOrZero(reader, reader.GetOrdinal("QUANTITY")),
                UnitPrice = ReadDecimalOrZero(reader, reader.GetOrdinal("UNIT_PRICE")),
                DiscountedUnitPrice = ReadNullableDecimal(reader, reader.GetOrdinal("DISCOUNTED_UNIT_PRICE")),
                DiscountPercentage = ReadNullableDecimal(reader, reader.GetOrdinal("DISCOUNT_PERCENTAGE")),
                DiscountPercentage2 = ReadNullableDecimal(reader, reader.GetOrdinal("DISCOUNT_PERCENTAGE2")),
                AltDiscountPerc = ReadNullableDecimal(reader, reader.GetOrdinal("ALT_DISCOUNT_PERC")),
                CurrentDiscountPerc = ReadNullableDecimal(reader, reader.GetOrdinal("CURRENT_DISCOUNT_PERC")),
                Cost = ReadNullableDecimal(reader, reader.GetOrdinal("COST")),
                CardCost = ReadNullableDecimal(reader, reader.GetOrdinal("CARD_COST")),
                ProfitPercentage = ReadNullableDecimal(reader, reader.GetOrdinal("PROFIT_PERCENTAGE")),
                OpenDate = ReadDateTimeOrDefault(reader, reader.GetOrdinal("OPEN_DATE"), since),
            });
        }

        return result;
    }

    private async Task<Dictionary<string, StkCardInfo>> FetchStkCardsByBarcodeAsync(CancellationToken ct)
    {
        var result = new Dictionary<string, StkCardInfo>();

        // NOT: STK_CARD'da barkod kolonu çoğul "BARCODES" — STK_LIST.BARCODE
        // ile karıştırılmamalı (bkz. EWP_LOW_STOCK tanımındaki not).
        const string sql = """
            SELECT BARCODES, EXPLANATION, SELLING_PRICE1, SELLING_PRICE2, SELLING_PRICE3,
                   COST, MIN_AMOUNT, MAX_AMOUNT
            FROM dbo.STK_CARD
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordBarcode = reader.GetOrdinal("BARCODES");
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordBarcode)) continue;
            var barcode = reader.GetString(ordBarcode);
            if (string.IsNullOrWhiteSpace(barcode) || result.ContainsKey(barcode)) continue;

            result[barcode] = new StkCardInfo
            {
                Barcode = barcode,
                Explanation = ReadNullableString(reader, reader.GetOrdinal("EXPLANATION")),
                SellingPrice1 = ReadNullableDecimal(reader, reader.GetOrdinal("SELLING_PRICE1")),
                SellingPrice2 = ReadNullableDecimal(reader, reader.GetOrdinal("SELLING_PRICE2")),
                SellingPrice3 = ReadNullableDecimal(reader, reader.GetOrdinal("SELLING_PRICE3")),
                Cost = ReadNullableDecimal(reader, reader.GetOrdinal("COST")),
                MinAmount = ReadNullableDecimal(reader, reader.GetOrdinal("MIN_AMOUNT")),
                MaxAmount = ReadNullableDecimal(reader, reader.GetOrdinal("MAX_AMOUNT")),
            };
        }

        return result;
    }

    private async Task<List<VoucherInfo>> FetchRecentCancelledVouchersAsync(DateTime since, CancellationToken ct)
    {
        var result = new List<VoucherInfo>();

        const string sql = """
            SELECT VOUCHER_NO, CURRENT_CODE, PERSONNEL_CODE, DEPOT_CODE, TYPE, CANCELED,
                   TOTAL_CHARGE, TOTAL_DISCOUNT, ALT_DISCOUNT, ALT_DISCOUNT_PERC, ISSUE_DATE
            FROM dbo.VOUCHER
            WHERE CANCELED = 1 AND ISSUE_DATE >= @Since
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);
        command.Parameters.AddWithValue("@Since", since);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordVoucherNo = reader.GetOrdinal("VOUCHER_NO");
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordVoucherNo)) continue;

            result.Add(new VoucherInfo
            {
                VoucherNo = reader.GetString(ordVoucherNo),
                CurrentCode = ReadNullableString(reader, reader.GetOrdinal("CURRENT_CODE")),
                PersonnelCode = ReadNullableString(reader, reader.GetOrdinal("PERSONNEL_CODE")),
                DepotCode = ReadNullableString(reader, reader.GetOrdinal("DEPOT_CODE")),
                Type = ReadIntOrZero(reader, reader.GetOrdinal("TYPE")),
                Canceled = ReadIntOrZero(reader, reader.GetOrdinal("CANCELED")),
                TotalCharge = ReadDecimalOrZero(reader, reader.GetOrdinal("TOTAL_CHARGE")),
                TotalDiscount = ReadDecimalOrZero(reader, reader.GetOrdinal("TOTAL_DISCOUNT")),
                AltDiscount = ReadNullableDecimal(reader, reader.GetOrdinal("ALT_DISCOUNT")),
                AltDiscountPerc = ReadNullableDecimal(reader, reader.GetOrdinal("ALT_DISCOUNT_PERC")),
                IssueDate = ReadDateTimeOrDefault(reader, reader.GetOrdinal("ISSUE_DATE"), since),
            });
        }

        return result;
    }

    private async Task<List<CurrentCardInfo>> FetchCurrentCardsAsync(CancellationToken ct)
    {
        var result = new List<CurrentCardInfo>();

        // NOT: Kolon adları Türkçe (İ/Ş/Ü/Ç/Ö/Ğ dahil) — CURRENT_CARD_VIEW'da
        // gerçek şema budur, 2026-06-30'da canlı doğrulandı.
        const string sql = """
            SELECT CARİ_KODU, CARİ_İSMİ, KREDİ_LİMİTİ, RİSK_LİMİTİ, VADE_SÜRESİ,
                   ALACAK, BORÇ, BAKİYE
            FROM dbo.CURRENT_CARD_VIEW
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordCode = reader.GetOrdinal("CARİ_KODU");
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordCode)) continue;

            result.Add(new CurrentCardInfo
            {
                CurrentCode = reader.GetString(ordCode),
                CurrentName = ReadNullableString(reader, reader.GetOrdinal("CARİ_İSMİ")),
                CreditLimit = ReadDecimalOrZero(reader, reader.GetOrdinal("KREDİ_LİMİTİ")),
                RiskLimit = ReadDecimalOrZero(reader, reader.GetOrdinal("RİSK_LİMİTİ")),
                DueDays = ReadIntOrZero(reader, reader.GetOrdinal("VADE_SÜRESİ")),
                Credit = ReadDecimalOrZero(reader, reader.GetOrdinal("ALACAK")),
                Debt = ReadDecimalOrZero(reader, reader.GetOrdinal("BORÇ")),
                Balance = ReadDecimalOrZero(reader, reader.GetOrdinal("BAKİYE")),
            });
        }

        return result;
    }

    private async Task<List<CurrentTransactionInfo>> FetchOpenCurrentTransactionsAsync(CancellationToken ct)
    {
        var result = new List<CurrentTransactionInfo>();

        // TRANSACTION_DATE nullable olduğundan ve vade hesabı bu alana bağlı
        // olduğundan NULL olanlar kuraldan tamamen hariç tutulur.
        const string sql = """
            SELECT CURRENT_CODE, DOCUMENT_NO, TRANSACTION_DATE, REMAINDER_AMOUNT, DEPT, CREDIT
            FROM dbo.CURRENT_TRANSACTION
            WHERE REMAINDER_AMOUNT > 0 AND TRANSACTION_DATE IS NOT NULL
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordCurrentCode = reader.GetOrdinal("CURRENT_CODE");
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordCurrentCode)) continue;

            result.Add(new CurrentTransactionInfo
            {
                CurrentCode = reader.GetString(ordCurrentCode),
                DocumentNo = ReadNullableString(reader, reader.GetOrdinal("DOCUMENT_NO")),
                TransactionDate = reader.GetDateTime(reader.GetOrdinal("TRANSACTION_DATE")),
                RemainderAmount = ReadDecimalOrZero(reader, reader.GetOrdinal("REMAINDER_AMOUNT")),
                Dept = ReadDecimalOrZero(reader, reader.GetOrdinal("DEPT")),
                Credit = ReadDecimalOrZero(reader, reader.GetOrdinal("CREDIT")),
            });
        }

        return result;
    }

    /// <summary>
    /// Uyarı 10 (Sayım Farkı): STK_LIST DOCUMENT_TYPE 254 (Sayım Fişi) ve 255
    /// (Sıfırlama Sayım Fişi) satırları, fiziksel sayım sırasında sistemin
    /// kendi ürettiği düzeltme kayıtlarıdır. QUANTITY zaten "fark" miktarının
    /// kendisidir — 254 pozitif (fazla bulunan), 255 negatif (eksik bulunan)
    /// yönde uygulanır (bkz. dbo.STOCK_DEPOT_QUANTITY view tanımı, aynı
    /// DOCUMENT_TYPE'ları aynı yönde işliyor). Ayrı bir "önce/sonra" karşılaştırması
    /// gerekmez. Ürün adı zaten çekilmiş cardsByBarcode'dan doldurulur.
    /// </summary>
    private async Task<List<InventoryCountInfo>> FetchInventoryAdjustmentsAsync(
        DateTime since, IReadOnlyDictionary<string, StkCardInfo> cardsByBarcode, CancellationToken ct)
    {
        var result = new List<InventoryCountInfo>();

        const string sql = """
            SELECT BARCODE, DOCUMENT_TYPE, DOCUMENT_NO, DEPOT_CODE, QUANTITY, OPEN_DATE
            FROM dbo.STK_LIST
            WHERE DOCUMENT_TYPE IN (254, 255) AND OPEN_DATE >= @Since
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);
        command.Parameters.AddWithValue("@Since", since);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordBarcode = reader.GetOrdinal("BARCODE");
        var nextId = 1;
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordBarcode)) continue;

            var barcode = reader.GetString(ordBarcode);
            var documentType = ReadIntOrZero(reader, reader.GetOrdinal("DOCUMENT_TYPE"));
            var quantity = ReadDecimalOrZero(reader, reader.GetOrdinal("QUANTITY"));
            var difference = documentType == 254 ? quantity : -quantity;

            cardsByBarcode.TryGetValue(barcode, out var card);

            result.Add(new InventoryCountInfo
            {
                Id = nextId++,
                Barcode = barcode,
                ProductName = card?.Explanation,
                WarehouseCode = ReadNullableString(reader, reader.GetOrdinal("DEPOT_CODE")),
                DocumentNo = ReadNullableString(reader, reader.GetOrdinal("DOCUMENT_NO")),
                CountedQuantity = quantity,
                CurrentQuantity = 0,
                Difference = difference,
                Deleted = false,
                CountDate = ReadDateTimeOrDefault(reader, reader.GetOrdinal("OPEN_DATE"), since),
            });
        }

        return result;
    }

    /// <summary>
    /// FinanceMan: dbo.BANK_TRANS_HEADER, 2026-06-30 canlı şemada doğrulandı.
    /// SM Mobile API'de bu modül için endpoint yok — doğrudan SQL.
    /// </summary>
    private async Task<List<BankTransactionInfo>> FetchBankTransactionsAsync(DateTime since, CancellationToken ct)
    {
        var result = new List<BankTransactionInfo>();

        const string sql = """
            SELECT DOC_NO, BANK_CODE, TRANS_DATE, TOTAL_CHARGE, RETURNED, ASSURANCE
            FROM dbo.BANK_TRANS_HEADER
            WHERE TRANS_DATE >= @Since
            """;

        await using var connection = new SqlConnection(_connectionString);
        await using var command = new SqlCommand(sql, connection);
        command.Parameters.AddWithValue("@Since", since);

        await connection.OpenAsync(ct);
        await using var reader = await command.ExecuteReaderAsync(ct);

        var ordDocNo = reader.GetOrdinal("DOC_NO");
        while (await reader.ReadAsync(ct))
        {
            if (reader.IsDBNull(ordDocNo)) continue;

            result.Add(new BankTransactionInfo
            {
                DocNo = reader.GetString(ordDocNo),
                BankCode = ReadNullableString(reader, reader.GetOrdinal("BANK_CODE")),
                TransDate = ReadDateTimeOrDefault(reader, reader.GetOrdinal("TRANS_DATE"), since),
                TotalCharge = ReadDecimalOrZero(reader, reader.GetOrdinal("TOTAL_CHARGE")),
                Returned = ReadIntOrZero(reader, reader.GetOrdinal("RETURNED")) == 1,
                Assurance = ReadIntOrZero(reader, reader.GetOrdinal("ASSURANCE")) == 1,
            });
        }

        return result;
    }

    // ─── Tip-güvenli okuma yardımcıları ─────────────────────────────────────
    // 2026-06-30'da canlı şemada doğrulandı: bu tablolardaki neredeyse TÜM
    // kolonlar NULL olabilir (IS_NULLABLE='YES') — STK_LIST.BARCODE,
    // CURRENT_CARD_VIEW.BAKİYE/KREDİ_LİMİTİ, CURRENT_TRANSACTION.DEPT/CREDIT
    // dahil. Ayrıca QUANTITY/DISCOUNT_*/PROFIT_PERCENTAGE float/real'dır
    // (decimal/money DEĞİL) — GetDecimal() bunlarda InvalidCastException
    // fırlatır. Bu yüzden tüm sayısal okumalar Convert.ToDecimal/ToInt32 +
    // NULL kontrolü ile yapılır; eksik veri sessizce 0'a düşer (satır
    // tamamen anlamsızsa zaten ayrıca barkod/kod kontrolüyle atlanıyor).

    private static string? ReadNullableString(SqlDataReader r, int i) => r.IsDBNull(i) ? null : r.GetString(i);

    private static decimal ReadDecimalOrZero(SqlDataReader r, int i) => r.IsDBNull(i) ? 0m : Convert.ToDecimal(r.GetValue(i));

    private static decimal? ReadNullableDecimal(SqlDataReader r, int i) =>
        r.IsDBNull(i) ? null : Convert.ToDecimal(r.GetValue(i));

    private static int ReadIntOrZero(SqlDataReader r, int i) => r.IsDBNull(i) ? 0 : Convert.ToInt32(r.GetValue(i));

    private static DateTime ReadDateTimeOrDefault(SqlDataReader r, int i, DateTime fallback) =>
        r.IsDBNull(i) ? fallback : r.GetDateTime(i);
}
