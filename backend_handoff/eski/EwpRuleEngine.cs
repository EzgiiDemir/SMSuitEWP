// backend_handoff/api/EwpRuleEngine.cs
//
// *** SÜPERSEDE EDİLDİ (06.07.2026) — KULLANMAYIN ***
// Bu C# kural motorunun yaptığı iş artık smsuit_ewp/sql/04_realtime_triggers.sql
// ile SQL Server içinde GERÇEK ZAMANLI (bu dosyadaki 1 dakikalık periyodik
// taramadan daha iyi) yapılıyor — zaten SMSUIT/SMSUIT_SAH/SMSUIT_DAU/
// SMSUIT_MENTES'te deploy edilmiş ve canlı veriyle test edilmiş durumda.
// Yeniden yazmayın/entegre etmeyin. Sadece tarihçe/referans için duruyor.
// Güncel mimari için README.md'ye bakın.
//
// Kural motoru, doküman mimarisindeki "Rule Engine" katmanıdır (AI YOK,
// Faz 1 — gerçek AI entegrasyonu sonraki fazların konusu). Tüm metotlar
// SAF (pure) fonksiyonlardır: veri tabanına veya HTTP'ye dokunmaz, sadece
// girdi listelerini işler.
//
// 2026-06-30 güncellemesi: her kural artık tek satır değil, BARKOD/KULLANICI
// bazında GRUPLANMIŞ kanıt üretiyor (kaç kez tekrarlandı, toplam tahmini
// zarar, ortalama marj, en eski gecikme vb.) — kullanıcı "az bilgi
// görüyorum, tam kanıt sağlanmalı" geri bildirimi verdi. Bu, AI olmadan
// da yapılabilen, doğrudan veriden hesaplanan zenginleştirmedir; gerçek
// AI açıklaması (örn. "maliyet %18 arttı ama fiyat güncellenmedi" gibi
// trend yorumu) ayrı bir faz/karardır.
//
// Stok (Uyarı 1 & 2) burada YOK — ayrı, doğrudan SQL tabanlı bir çözüm var:
// backend_handoff/sql/EWP_GetStockWarnings.sql (VW_EWP_NEGATIVE_STOCK +
// EWP_LOW_STOCK) + EwpStockController.cs.

using System;
using System.Collections.Generic;
using System.Linq;

namespace SmMobileApi.Ewp;

public static class EwpRuleEngine
{
    // ── Uyarı 3: Satış Fiyatı Maliyetin Altında ──────────────────────────
    public static List<EwpWarningRecord> DetectLossSales(
        IEnumerable<StkListLine> lines, EwpRuleThresholds thresholds)
    {
        var qualifying = lines.Where(line =>
            line.Canceled != 1 &&
            thresholds.SaleDocumentTypes.Contains(line.DocumentType) &&
            (line.CardCost ?? line.Cost ?? 0m) > 0 &&
            (line.DiscountedUnitPrice ?? line.UnitPrice) < (line.CardCost ?? line.Cost ?? 0m));

        var result = new List<EwpWarningRecord>();
        foreach (var group in qualifying.GroupBy(l => l.Barcode))
        {
            var latest = group.OrderByDescending(l => l.OpenDate).First();
            var cost = latest.CardCost ?? latest.Cost ?? 0m;
            var price = latest.DiscountedUnitPrice ?? latest.UnitPrice;
            var diff = price - cost;
            var diffPercent = cost > 0 ? diff / cost * 100m : 0m;
            var totalLoss = group.Sum(l => (l.CardCost ?? l.Cost ?? 0m) - (l.DiscountedUnitPrice ?? l.UnitPrice));
            var userCount = group.Select(l => l.PersonnelCode).Where(p => p != null).Distinct().Count();

            result.Add(new EwpWarningRecord
            {
                WarningType = "LOSS_SALE",
                Severity = "CRITICAL",
                Title = "Satış fiyatı maliyetin altında",
                Message = $"{latest.StkName ?? latest.Barcode}: son satışta maliyet {cost:N2}, satış {price:N2}, " +
                          $"fark {diff:N2} (%{diffPercent:N1}). İncelenen dönemde {group.Count()} kez maliyet altı " +
                          $"satıldı{(userCount > 1 ? $" ({userCount} farklı kullanıcı)" : "")}, toplam tahmini zarar " +
                          $"{totalLoss:N2}. Son evrak: {latest.DocumentNo}, kullanıcı: {latest.PersonnelCode ?? "-"}, " +
                          $"tarih: {latest.OpenDate:dd.MM.yyyy}.",
                EntityType = "VOUCHER",
                EntityId = latest.Barcode,
                SourceView = nameof(DetectLossSales),
                SourceRecordId = latest.DocumentNo,
            });
        }

        return result;
    }

    // ── Uyarı 4: Kâr Marjı Belirlenen Oranın Altında ─────────────────────
    // Not: margin < 0 olan satırlar DetectLossSales'te zaten CRITICAL olarak
    // raporlanır; burada sadece 0 <= margin < eşik aralığı (WARNING) ele alınır.
    public static List<EwpWarningRecord> DetectLowMargin(
        IEnumerable<StkListLine> lines, EwpRuleThresholds thresholds)
    {
        decimal MarginOf(StkListLine l)
        {
            var cost = l.CardCost ?? l.Cost ?? 0m;
            var price = l.DiscountedUnitPrice ?? l.UnitPrice;
            return l.ProfitPercentage ?? (cost > 0 ? (price - cost) / cost * 100m : 0m);
        }

        var qualifying = lines.Where(line =>
        {
            if (line.Canceled == 1) return false;
            if (!thresholds.SaleDocumentTypes.Contains(line.DocumentType)) return false;
            if ((line.CardCost ?? line.Cost ?? 0m) <= 0) return false;
            var margin = MarginOf(line);
            return margin >= 0 && margin < thresholds.MinMarginPercent;
        });

        var result = new List<EwpWarningRecord>();
        foreach (var group in qualifying.GroupBy(l => l.Barcode))
        {
            var latest = group.OrderByDescending(l => l.OpenDate).First();
            var cost = latest.CardCost ?? latest.Cost ?? 0m;
            var price = latest.DiscountedUnitPrice ?? latest.UnitPrice;
            var margin = MarginOf(latest);
            var avgMargin = group.Average(MarginOf);

            result.Add(new EwpWarningRecord
            {
                WarningType = "LOW_MARGIN",
                Severity = "WARNING",
                Title = "Kâr marjı belirlenen oranın altında",
                Message = $"{latest.StkName ?? latest.Barcode}: son satış kâr marjı %{margin:N1} " +
                          $"(eşik %{thresholds.MinMarginPercent:N0}). İncelenen dönemdeki {group.Count()} satışta " +
                          $"ortalama marj %{avgMargin:N1}. Maliyet {cost:N2}, satış {price:N2}. " +
                          $"Son evrak: {latest.DocumentNo}, tarih: {latest.OpenDate:dd.MM.yyyy}.",
                EntityType = "VOUCHER",
                EntityId = latest.Barcode,
                SourceView = nameof(DetectLowMargin),
                SourceRecordId = latest.DocumentNo,
            });
        }

        return result;
    }

    // ── Manuel Fiyat Değişikliği Uyarısı ─────────────────────────────────
    // StkCard üzerindeki 3 standart satış fiyatından hiçbirine (tolerans
    // dahilinde) uymuyorsa, satır manuel olarak fiyatlandırılmış sayılır.
    public static List<EwpWarningRecord> DetectManualPriceChange(
        IEnumerable<StkListLine> lines,
        IReadOnlyDictionary<string, StkCardInfo> cardsByBarcode,
        EwpRuleThresholds thresholds)
    {
        var flagged = new List<(StkListLine Line, List<decimal> StandardPrices)>();

        foreach (var line in lines)
        {
            if (line.Canceled == 1) continue;
            if (!cardsByBarcode.TryGetValue(line.Barcode, out var card)) continue;

            var standardPrices = new[] { card.SellingPrice1, card.SellingPrice2, card.SellingPrice3 }
                .Where(p => p is > 0)
                .Select(p => p!.Value)
                .ToList();
            if (standardPrices.Count == 0) continue;

            var matchesAny = standardPrices.Any(p =>
                Math.Abs(line.UnitPrice - p) / p * 100m <= thresholds.ManualPriceTolerancePercent);
            if (matchesAny) continue;

            flagged.Add((line, standardPrices));
        }

        var result = new List<EwpWarningRecord>();
        foreach (var group in flagged.GroupBy(f => f.Line.Barcode))
        {
            var latest = group.OrderByDescending(f => f.Line.OpenDate).First();
            var users = group.Select(f => f.Line.PersonnelCode).Where(p => p != null).Distinct().ToList();

            result.Add(new EwpWarningRecord
            {
                WarningType = "MANUAL_PRICE_CHANGE",
                Severity = "WARNING",
                Title = "Manuel fiyat değişikliği",
                Message = $"{latest.Line.StkName ?? latest.Line.Barcode}: satış fiyatı {latest.Line.UnitPrice:N2}, " +
                          $"kayıtlı standart fiyatlardan farklı ({string.Join(" / ", latest.StandardPrices.Select(p => p.ToString("N2")))}). " +
                          $"İncelenen dönemde {group.Count()} kez standart dışı fiyat kullanıldı" +
                          $"{(users.Count > 0 ? $" (kullanıcı(lar): {string.Join(", ", users)})" : "")}. " +
                          $"Son evrak: {latest.Line.DocumentNo}, tarih: {latest.Line.OpenDate:dd.MM.yyyy}.",
                EntityType = "VOUCHER",
                EntityId = latest.Line.Barcode,
                SourceView = nameof(DetectManualPriceChange),
                SourceRecordId = latest.Line.DocumentNo,
            });
        }

        return result;
    }

    // ── Yüksek İskonto Uyarısı ────────────────────────────────────────────
    // Not: "yetkisiz indirim" (rol bazlı yetki kontrolü) için Role/PersonelCard
    // şemasında bir "izin verilen maksimum indirim" alanı YOK — bu, eşik
    // bazlı (yüksek indirim) versiyondur. Yetki kontrolü için ayrı bir
    // politika/konfigürasyon tablosu gerekir (Faz 1.5/2 kararı — bilinçli
    // olarak kapsam dışı bırakıldı, tahmini bir "yetki" mantığı uydurulmadı).
    // Kullanıcı bazında gruplanır: aynı kullanıcının tekrarlayan yüksek
    // indirim deseni asıl sinyal değeri taşıyan kanıttır.
    public static List<EwpWarningRecord> DetectHighDiscount(
        IEnumerable<StkListLine> lines, EwpRuleThresholds thresholds)
    {
        decimal DiscountOf(StkListLine line)
        {
            if (line.DiscountedUnitPrice is { } discounted && line.UnitPrice > 0)
                return (1 - discounted / line.UnitPrice) * 100m;

            return new[]
            {
                line.DiscountPercentage ?? 0m,
                line.DiscountPercentage2 ?? 0m,
                line.AltDiscountPerc ?? 0m,
                line.CurrentDiscountPerc ?? 0m,
            }.Max();
        }

        var flagged = lines
            .Where(l => l.Canceled != 1)
            .Select(l => (Line: l, Discount: DiscountOf(l)))
            .Where(x => x.Discount > thresholds.MaxDiscountPercent)
            .ToList();

        var result = new List<EwpWarningRecord>();
        foreach (var group in flagged.GroupBy(f => string.IsNullOrWhiteSpace(f.Line.PersonnelCode) ? "BİLİNMEYEN" : f.Line.PersonnelCode))
        {
            var latest = group.OrderByDescending(f => f.Line.OpenDate).First();
            var avgDiscount = group.Average(f => f.Discount);
            var distinctProducts = group.Select(f => f.Line.Barcode).Distinct().Count();

            result.Add(new EwpWarningRecord
            {
                WarningType = "HIGH_DISCOUNT",
                Severity = "WARNING",
                Title = "Yüksek iskonto",
                Message = $"Kullanıcı {group.Key}: incelenen dönemde {group.Count()} satışta yüksek indirim " +
                          $"uyguladı ({distinctProducts} farklı üründe), ortalama %{avgDiscount:N1} " +
                          $"(eşik %{thresholds.MaxDiscountPercent:N0}). Son: {latest.Line.StkName ?? latest.Line.Barcode}, " +
                          $"%{latest.Discount:N1} indirim, evrak {latest.Line.DocumentNo}, tarih {latest.Line.OpenDate:dd.MM.yyyy}.",
                EntityType = "PERSONNEL",
                EntityId = group.Key,
                SourceView = nameof(DetectHighDiscount),
                SourceRecordId = latest.Line.DocumentNo,
            });
        }

        return result;
    }

    // ── Uyarı 5: Cari Limit Aşıldı / Vadesi Geçmiş Borç ──────────────────
    public static List<EwpWarningRecord> DetectCustomerRisk(
        IEnumerable<CurrentCardInfo> cards,
        IEnumerable<CurrentTransactionInfo> transactions)
    {
        var result = new List<EwpWarningRecord>();
        var txByCustomer = transactions
            .GroupBy(t => t.CurrentCode)
            .ToDictionary(g => g.Key, g => g.ToList());

        foreach (var card in cards)
        {
            if (card.CreditLimit > 0 && card.Balance > card.CreditLimit)
            {
                var overLimitPercent = (card.Balance - card.CreditLimit) / card.CreditLimit * 100m;
                result.Add(new EwpWarningRecord
                {
                    WarningType = "CUSTOMER_RISK",
                    Severity = "CRITICAL",
                    Title = "Cari kredi limiti aşıldı",
                    Message = $"{card.CurrentName ?? card.CurrentCode}: bakiye {card.Balance:N2}, " +
                              $"kredi limiti {card.CreditLimit:N2} (%{overLimitPercent:N1} aşım).",
                    EntityType = "CUSTOMER",
                    EntityId = card.CurrentCode,
                    SourceView = nameof(DetectCustomerRisk),
                    SourceRecordId = card.CurrentCode,
                });
            }

            // ÖNEMLİ DÜZELTME (2026-06-30): VADE_SÜRESİ=0, "özellik kapalı"
            // değil "vade tanımlı değil/aynı gün ödenmeli" anlamına gelir —
            // canlı veride 20755 caride sadece 2'sinde VADE_SÜRESİ>0 vardı,
            // eski kod (DueDays<=0 → atla) bu yüzden neredeyse hiç tetiklenmiyordu.
            // Artık 0 dahil her değer için vade geçmiş borç kontrolü yapılıyor.
            if (!txByCustomer.TryGetValue(card.CurrentCode, out var txs)) continue;

            var overdue = txs
                .Where(t => t.RemainderAmount > 0 && t.TransactionDate.AddDays(card.DueDays) < DateTime.Now)
                .ToList();
            if (overdue.Count == 0) continue;

            var overdueTotal = overdue.Sum(t => t.RemainderAmount);
            var maxDaysOverdue = overdue.Max(t => (DateTime.Now - t.TransactionDate.AddDays(card.DueDays)).Days);

            result.Add(new EwpWarningRecord
            {
                WarningType = "CUSTOMER_RISK",
                Severity = "CRITICAL",
                Title = "Vadesi geçmiş borç var",
                Message = $"{card.CurrentName ?? card.CurrentCode}: {overdue.Count} adet vadesi geçmiş evrak, " +
                          $"toplam {overdueTotal:N2}, en eski gecikme {maxDaysOverdue} gün (vade süresi {card.DueDays} gün).",
                EntityType = "CUSTOMER",
                EntityId = card.CurrentCode,
                SourceView = nameof(DetectCustomerRisk),
                SourceRecordId = card.CurrentCode,
            });
        }

        return result;
    }

    // ── Fiş İptali / Satır Silme / İade Anormalliği ──────────────────────
    public static List<EwpWarningRecord> DetectVoucherCancelAnomaly(
        IEnumerable<VoucherInfo> vouchers, EwpRuleThresholds thresholds)
    {
        var result = new List<EwpWarningRecord>();

        var cancelledByUserDay = vouchers
            .Where(v => v.Canceled == 1 && v.PersonnelCode != null)
            .GroupBy(v => (v.PersonnelCode, v.IssueDate.Date));

        foreach (var group in cancelledByUserDay)
        {
            if (group.Count() <= thresholds.MaxCancelsPerUserPerDay) continue;

            var totalCancelledAmount = group.Sum(v => v.TotalCharge);

            result.Add(new EwpWarningRecord
            {
                WarningType = "VOUCHER_CANCEL_ANOMALY",
                Severity = "WARNING",
                Title = "Fiş iptali anormalliği",
                Message = $"Kullanıcı {group.Key.PersonnelCode}, {group.Key.Date:dd.MM.yyyy} tarihinde " +
                          $"{group.Count()} fiş iptal etti (eşik {thresholds.MaxCancelsPerUserPerDay}), " +
                          $"toplam tutar {totalCancelledAmount:N2}.",
                EntityType = "PERSONNEL",
                EntityId = group.Key.PersonnelCode,
                SourceView = nameof(DetectVoucherCancelAnomaly),
                SourceRecordId = $"{group.Key.PersonnelCode}_{group.Key.Date:yyyyMMdd}",
            });
        }

        return result;
    }

    // ── Sayım Farkı / Stok Farkı Alarmı ──────────────────────────────────
    // STK_LIST DOCUMENT_TYPE=254 (Sayım Fişi) / 255 (Sıfırlama Sayım Fişi)
    // satırlarının QUANTITY'si zaten sistemin kendi hesapladığı düzeltme
    // miktarıdır (254=fazla bulunan/pozitif, 255=eksik bulunan/negatif) —
    // bkz. EwpRuleEngineWorker.FetchInventoryAdjustmentsAsync.
    public static List<EwpWarningRecord> DetectInventoryDifference(
        IEnumerable<InventoryCountInfo> counts, EwpRuleThresholds thresholds)
    {
        var result = new List<EwpWarningRecord>();

        foreach (var c in counts)
        {
            if (c.Deleted) continue;
            if (Math.Abs(c.Difference) < thresholds.InventoryDiffThreshold) continue;

            result.Add(new EwpWarningRecord
            {
                WarningType = "INVENTORY_DIFFERENCE",
                Severity = Math.Abs(c.Difference) >= thresholds.InventoryDiffThreshold * 5 ? "CRITICAL" : "WARNING",
                Title = c.Difference < 0 ? "Sayımda eksik bulundu" : "Sayımda fazla bulundu",
                Message = $"{c.ProductName ?? c.Barcode} (depo {c.WarehouseCode ?? "-"}): " +
                          $"sayım düzeltmesi {c.Difference:N2} adet. Evrak: {c.DocumentNo}, " +
                          $"tarih: {c.CountDate:dd.MM.yyyy}.",
                EntityType = "INVENTORY_COUNT",
                EntityId = c.Barcode,
                SourceView = nameof(DetectInventoryDifference),
                SourceRecordId = c.DocumentNo ?? c.Id.ToString(),
            });
        }

        return result;
    }

    // ── FinanceMan: Banka İşlemi Anormalliği ─────────────────────────────
    // Mevcut SM Mobile API'de FinanceMan için HİÇ endpoint yok — bu kural
    // doğrudan dbo.BANK_TRANS_HEADER'a SQL ile bağlanır (bkz.
    // EwpRuleEngineWorker.FetchBankTransactionsAsync). İki ayrı sinyal:
    //   1) RETURNED=1: bankanın reddettiği/iade ettiği işlem (CRITICAL).
    //   2) İstatistiksel aykırı değer: işlem tutarı, incelenen dönemdeki
    //      medyanın BankAnomalyMultiplier katından fazlaysa (WARNING).
    //      Örnek: gerçek veride 210-500.000 aralığındaki işlemler arasında
    //      77.362.543 tutarlı tek bir işlem bulundu — ortalamanın ~480 katı.
    public static List<EwpWarningRecord> DetectBankTransactionAnomaly(
        IEnumerable<BankTransactionInfo> transactions, EwpRuleThresholds thresholds)
    {
        var result = new List<EwpWarningRecord>();
        var list = transactions.ToList();
        if (list.Count == 0) return result;

        // ORTALAMA (mean) DEĞİL MEDYAN kullanılır: küçük örneklemde tek bir
        // aşırı değer ortalamayı kendi seviyesine çekip eşiği aşılmaz hale
        // getirebilir (örn. 5 işlemden biri 77M iken ortalama da 15M'e
        // fırlar, 10x ortalama=150M eşiği hiçbir zaman aşılmaz). Medyan bu
        // çarpıtmaya karşı dayanıklıdır.
        var sortedCharges = list.Select(t => t.TotalCharge).OrderBy(x => x).ToList();
        var mid = sortedCharges.Count / 2;
        var median = sortedCharges.Count % 2 == 0
            ? (sortedCharges[mid - 1] + sortedCharges[mid]) / 2m
            : sortedCharges[mid];
        var outlierLimit = median * thresholds.BankAnomalyMultiplier;

        foreach (var t in list)
        {
            if (t.Returned)
            {
                result.Add(new EwpWarningRecord
                {
                    WarningType = "BANK_TRANSACTION_ANOMALY",
                    Severity = "CRITICAL",
                    Title = "Banka işlemi iade/reddedildi",
                    Message = $"Evrak {t.DocNo} (banka {t.BankCode ?? "-"}): {t.TotalCharge:N2} tutarlı işlem " +
                              $"banka tarafından iade edildi. Tarih: {t.TransDate:dd.MM.yyyy}.",
                    EntityType = "BANK_TRANSACTION",
                    EntityId = t.DocNo,
                    SourceView = nameof(DetectBankTransactionAnomaly),
                    SourceRecordId = t.DocNo,
                });
                continue;
            }

            if (median > 0 && t.TotalCharge >= outlierLimit)
            {
                var ratio = t.TotalCharge / median;
                result.Add(new EwpWarningRecord
                {
                    WarningType = "BANK_TRANSACTION_ANOMALY",
                    Severity = "WARNING",
                    Title = "Olağandışı yüksek tutarlı banka işlemi",
                    Message = $"Evrak {t.DocNo} (banka {t.BankCode ?? "-"}): {t.TotalCharge:N2} tutarı, " +
                              $"incelenen dönem medyanının ({median:N2}) {ratio:N0} katı. Tarih: {t.TransDate:dd.MM.yyyy}.",
                    EntityType = "BANK_TRANSACTION",
                    EntityId = t.DocNo,
                    SourceView = nameof(DetectBankTransactionAnomaly),
                    SourceRecordId = t.DocNo,
                });
            }
        }

        return result;
    }
}
