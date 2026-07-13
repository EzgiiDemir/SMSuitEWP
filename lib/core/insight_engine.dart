// lib/core/insight_engine.dart
//
// EKLENDİ (08.07.2026 — kullanıcı kararı: yerel kural-tabanlı analiz,
// dış LLM/API YOK — maliyetsiz, hep çalışır, internet gerektirmez).
// GÜNCELLENDİ (08.07.2026 — "Yapay Zeka Destekli Analiz" talimatı): şablon
// genişletildi — sorun özeti, olası neden, risk, finansal etki, operasyonel
// etki, öncelik, çözüm önerileri, aksiyon önerileri. Hiçbir veri UYDURULMAZ
// — hepsi elimizdeki gerçek sayılardan (stok/eşik/marj/bakiye/limit/tarih
// farkları) hesaplanır. "AI" burada bir dış model değil, gerçek veriyi
// okunabilir Türkçeye çeviren bir kural motorudur — bu açıkça böyle
// etiketlenir (bkz. insight_panel.dart).

import '../features/customers/customer_card_model.dart';
import '../features/stock/stock_card_model.dart';
import '../features/reports/extra_report_model.dart';
import '../features/notifications/native_notification_report_models.dart';

enum InsightSeverity { critical, warning, info }

class Insight {
  final String title;               // Sorunun kısa başlığı
  final String summary;             // Sorunun özeti
  final String? cause;               // Neden oluşmuş olabilir
  final String? risk;                // Olası risk
  final String? financialImpact;     // Finansal etki
  final String? operationalImpact;   // Operasyonel etki
  final InsightSeverity severity;    // Öncelik seviyesi
  final List<String> solutions;      // Çözüm önerileri
  final List<String> actions;        // Aksiyon önerileri

  const Insight({
    required this.title,
    required this.summary,
    this.cause,
    this.risk,
    this.financialImpact,
    this.operationalImpact,
    required this.severity,
    this.solutions = const [],
    this.actions = const [],
  });
}

class InsightEngine {
  // ── Stok analizi ──────────────────────────────────────────────────────
  static List<Insight> analyzeStock(List<StockCard> items) {
    if (items.isEmpty) return const [];
    final insights = <Insight>[];

    final negative = items.where((c) => c.isNegative).toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    final belowMin = items.where((c) => !c.isNegative && c.isBelowMin).toList()
      ..sort((a, b) => (a.quantity / (a.minAmount == 0 ? 1 : a.minAmount))
          .compareTo(b.quantity / (b.minAmount == 0 ? 1 : b.minAmount)));
    final aboveMax = items.where((c) => c.isAboveMax).toList()
      ..sort((a, b) => (b.quantity - b.maxAmount).compareTo(a.quantity - a.maxAmount));
    final negativeMargin = items.where((c) => c.cost > 0 && c.marginPercent < 0).toList()
      ..sort((a, b) => a.marginPercent.compareTo(b.marginPercent));
    final expired = items.where((c) => c.isExpired).toList()
      ..sort((a, b) => a.expDate!.compareTo(b.expDate!));
    final expiringSoon = items.where((c) => c.isExpiringSoon).toList()
      ..sort((a, b) => a.expDate!.compareTo(b.expDate!));

    if (negative.isNotEmpty) {
      final worst = negative.first;
      final totalLoss = negative.fold<double>(0, (s, c) => s + (c.quantity.abs() * c.cost));
      insights.add(Insight(
        title: '${negative.length} üründe stok eksiye düşmüş',
        summary: 'En kritik: ${worst.name} (${worst.quantity.toStringAsFixed(0)} adet). '
            '${negative.length > 1 ? "Diğerleri: ${negative.skip(1).take(2).map((c) => c.name).join(", ")}." : ""}',
        cause: 'Muhtemelen fiziksel sayımdan önce satış/çıkış işlenmiş, ya da iade henüz sisteme girilmemiş.',
        risk: 'Müşteriye söz verilen ürün teslim edilemeyebilir; sistem verisine güven azalır.',
        financialImpact: totalLoss > 0 ? 'Eksi stoktaki ürünlerin maliyet karşılığı: ${totalLoss.toStringAsFixed(2)}.' : null,
        operationalImpact: 'Sayım/depo ekibinin bu ürünleri öncelikli olarak yeniden saymasi gerekir.',
        severity: InsightSeverity.critical,
        solutions: const ['Fiziksel sayım yapıp sistemi güncelleyin.', 'Bekleyen iade/giriş evrakı var mı kontrol edin.'],
        actions: const ['Depo sorumlusuna sayım talebi gönder.', 'İlgili ürünlerin son hareketlerini incele.'],
      ));
    }

    if (belowMin.isNotEmpty) {
      final worst = belowMin.first;
      final pct = worst.minAmount > 0 ? (worst.quantity / worst.minAmount * 100) : 0;
      insights.add(Insight(
        title: '${belowMin.length} ürün minimum stok seviyesinin altında',
        summary: 'En kritik: ${worst.name} — stok ${worst.quantity.toStringAsFixed(0)}, '
            'eşik ${worst.minAmount.toStringAsFixed(0)} (eşiğin %${(100 - pct).clamp(0, 100).toStringAsFixed(0)} altında).',
        cause: 'Satış hızı, mevcut sipariş/üretim döngüsünü aşmış olabilir.',
        risk: 'Stok tükenirse satış kaybı ve müşteri memnuniyetsizliği riski.',
        operationalImpact: '${belowMin.length} ürün için tedarik/üretim planlaması önceliklendirilmeli.',
        severity: InsightSeverity.warning,
        solutions: const ['Bu ürünler için sipariş/üretim planlaması yapın.'],
        actions: const ['En kritik ürünler için acil sipariş oluştur.', 'Tedarikçi teslim sürelerini kontrol et.'],
      ));
    }

    if (aboveMax.isNotEmpty) {
      final worst = aboveMax.first;
      final excess = worst.quantity - worst.maxAmount;
      final excessCost = aboveMax.fold<double>(0, (s, c) => s + ((c.quantity - c.maxAmount) * c.cost));
      insights.add(Insight(
        title: '${aboveMax.length} ürün maksimum stok seviyesinin üzerinde',
        summary: 'En fazla: ${worst.name} — stok ${worst.quantity.toStringAsFixed(0)}, '
            'tanımlı maksimum ${worst.maxAmount.toStringAsFixed(0)} (${excess.toStringAsFixed(0)} adet fazla).',
        cause: 'Sipariş miktarları satış hızına göre fazla belirlenmiş olabilir.',
        risk: 'Atıl sermaye, depolama maliyeti, ürün için raf ömrü/eskime riski.',
        financialImpact: excessCost > 0 ? 'Fazla stokta bağlı sermaye (maliyet bazlı): ${excessCost.toStringAsFixed(2)}.' : null,
        severity: InsightSeverity.info,
        solutions: const ['Kampanya/promosyon değerlendirin.', 'Gelecek sipariş miktarlarını gözden geçirin.'],
        actions: const ['Fazla stoklu ürünler için satış/pazarlama ekibine bilgi ver.'],
      ));
    }

    if (negativeMargin.isNotEmpty) {
      final worst = negativeMargin.first;
      insights.add(Insight(
        title: '${negativeMargin.length} ürün maliyetin altında fiyatlanmış',
        summary: 'En düşük marj: ${worst.name} — kâr marjı %${worst.marginPercent.toStringAsFixed(1)} '
            '(satış ${worst.sellingPrice1.toStringAsFixed(2)}, maliyet ${worst.cost.toStringAsFixed(2)}).',
        cause: 'Fiyat güncellemesi maliyet artışını yakalamamış olabilir, ya da kasıtlı bir kampanya fiyatı.',
        risk: 'Her satışta zarar oluşur; fark edilmezse birikimli kayıp büyür.',
        financialImpact: 'Birim satış başına zarar: ${(worst.cost - worst.sellingPrice1).toStringAsFixed(2)}.',
        severity: InsightSeverity.critical,
        solutions: const ['Fiyat listesini gözden geçirin.', 'Kasıtlı bir kampanyaysa süresini/kapsamını sınırlayın.'],
        actions: const ['Fiyatlandırma sorumlusuna bildir.'],
      ));
    }

    if (expired.isNotEmpty) {
      final worst = expired.first;
      final daysAgo = DateTime.now().difference(worst.expDate!).inDays;
      insights.add(Insight(
        title: '${expired.length} ürünün son kullanma tarihi geçmiş',
        summary: 'En eski: ${worst.name} — SKT $daysAgo gün önce geçmiş (${worst.expDate!.day.toString().padLeft(2, '0')}.${worst.expDate!.month.toString().padLeft(2, '0')}.${worst.expDate!.year}).',
        cause: 'Bu ürünler satılmadan/tüketilmeden son kullanma tarihini geçmiş.',
        risk: 'Satışa devam edilirse mevzuat/uygunluk riski; elde tutulursa doğrudan zarar.',
        financialImpact: 'SKT geçmiş ürünlerin maliyet karşılığı: ${expired.fold<double>(0, (s, c) => s + c.quantity.abs() * c.cost).toStringAsFixed(2)}.',
        severity: InsightSeverity.critical,
        solutions: const ['SKT geçmiş ürünleri stoktan düşün/imha sürecine alın.', 'Tedarik/sipariş miktarlarını satış hızına göre gözden geçirin.'],
        actions: const ['Depo sorumlusuna SKT geçmiş ürün listesini iletin.'],
      ));
    }

    if (expiringSoon.isNotEmpty) {
      final worst = expiringSoon.first;
      final daysLeft = worst.expDate!.difference(DateTime.now()).inDays;
      insights.add(Insight(
        title: '${expiringSoon.length} ürünün son kullanma tarihi yaklaşıyor',
        summary: 'En yakın: ${worst.name} — SKT $daysLeft gün sonra (${worst.expDate!.day.toString().padLeft(2, '0')}.${worst.expDate!.month.toString().padLeft(2, '0')}.${worst.expDate!.year}).',
        risk: 'Zamanında satılmazsa SKT geçmiş duruma düşüp doğrudan zarara dönüşebilir.',
        operationalImpact: 'Bu ürünler için öncelikli satış/indirim değerlendirilebilir.',
        severity: InsightSeverity.warning,
        solutions: const ['Yaklaşan SKT\'li ürünler için kampanya/indirim değerlendirin.'],
        actions: const ['Satış ekibine öncelikli ürün listesini iletin.'],
      ));
    }

    if (insights.isEmpty) {
      insights.add(const Insight(
        title: 'Görünürde bir sorun yok',
        summary: 'Bu listedeki ürünlerin stok/marj değerleri tanımlı eşikler içinde.',
        severity: InsightSeverity.info,
      ));
    }
    return insights;
  }

  // ── Cari analizi ──────────────────────────────────────────────────────
  static List<Insight> analyzeCustomers(List<CustomerCard> items) {
    if (items.isEmpty) return const [];
    final insights = <Insight>[];

    final overLimit = items.where((c) => c.isOverLimit).toList()
      ..sort((a, b) => (b.balance - b.creditLimit).compareTo(a.balance - a.creditLimit));

    if (overLimit.isNotEmpty) {
      final totalOver = overLimit.fold<double>(0, (sum, c) => sum + (c.balance - c.creditLimit));
      final worst = overLimit.first;
      insights.add(Insight(
        title: '${overLimit.length} cari kredi limitini aşmış',
        summary: 'Toplam aşım: ${totalOver.toStringAsFixed(2)}. En yüksek: ${worst.name} '
            '(bakiye ${worst.balance.toStringAsFixed(2)}, limit ${worst.creditLimit.toStringAsFixed(2)}, '
            'aşım ${(worst.balance - worst.creditLimit).toStringAsFixed(2)}).',
        cause: 'Tahsilat gecikmeleri veya limit üzerinde yeni satışlar yapılmış olabilir.',
        risk: 'Tahsil edilemeyen alacak riski; şirketin nakit akışı etkilenebilir.',
        financialImpact: 'Toplam risk altındaki tutar: ${totalOver.toStringAsFixed(2)}.',
        operationalImpact: 'Bu carilere yeni satış yapılmadan önce onay süreci gerekebilir.',
        severity: InsightSeverity.critical,
        solutions: const ['Tahsilat önceliklendirmesi yapın.', 'Limit gerçekten yetersizse gözden geçirin.', 'Ödeme planı oluşturun.'],
        actions: const ['En yüksek aşımı olan carilerle iletişime geçin.', 'Yeni satış öncesi onay mekanizması değerlendirin.'],
      ));
    }

    final withDebtUnderLimit = items.where((c) => c.hasDebt && !c.isOverLimit).length;
    if (withDebtUnderLimit > 0) {
      insights.add(Insight(
        title: '$withDebtUnderLimit caride borç bakiyesi var (limit içinde)',
        summary: 'Bu cariler henüz limitlerini aşmadı, izlemeye devam edilebilir.',
        severity: InsightSeverity.info,
      ));
    }

    if (insights.isEmpty) {
      insights.add(const Insight(
        title: 'Görünürde bir risk yok',
        summary: 'Bu listedeki carilerin hiçbirinin bakiyesi kredi limitini aşmıyor.',
        severity: InsightSeverity.info,
      ));
    }
    return insights;
  }

  // ── Sayım farkı analizi ───────────────────────────────────────────────
  static List<Insight> analyzeInventoryDifferences(List<InventoryDifference> items) {
    if (items.isEmpty) return const [];
    final sorted = [...items]..sort((a, b) => b.effectiveDifference.abs().compareTo(a.effectiveDifference.abs()));
    final totalAbs = items.fold<double>(0, (sum, i) => sum + i.effectiveDifference.abs());
    final worst = sorted.first;
    return [
      Insight(
        title: '${items.length} üründe sayım farkı bulundu',
        summary: 'Toplam mutlak fark: ${totalAbs.toStringAsFixed(2)} adet. En büyük fark: '
            '${worst.productName} (sistem: ${worst.currentQuantity.toStringAsFixed(2)}, '
            'sayılan: ${worst.countedQuantity.toStringAsFixed(2)}, fark: ${worst.effectiveDifference.toStringAsFixed(2)}).',
        cause: 'Sayım hatası, fire, kayıp veya sisteme işlenmemiş bir hareket olabilir.',
        risk: 'Stok verisine güven azalır; tekrarlarsa fire/kayıp kalıcı hale gelebilir.',
        operationalImpact: 'Büyük farkı olan ürünlerde ikinci bir sayım önerilir.',
        severity: totalAbs > 0 ? InsightSeverity.warning : InsightSeverity.info,
        solutions: const ['Büyük farkı olan ürünlerde sayım hatası mı fire mı olduğu araştırılmalı.'],
        actions: const ['En büyük farklı ürünleri tekrar sayın.'],
      ),
    ];
  }

  // ── Ödenmemiş Evraklar analizi ─────────────────────────────────────────
  static List<Insight> analyzeUnpaidVouchers(List<UnpaidVoucher> items) {
    if (items.isEmpty) return const [];
    final totalTl = items.fold<double>(0, (s, v) => s + v.netChargeTL);
    final overdue = items.where((v) => v.isOverdue).toList()..sort((a, b) => b.daysOpen.compareTo(a.daysOpen));
    final worst = overdue.isNotEmpty ? overdue.first : items.first;
    return [
      Insight(
        title: '${items.length} ödenmemiş evrak bulundu',
        summary: 'Toplam kalan tutar (TL karşılığı): ${totalTl.toStringAsFixed(2)}. '
            '${overdue.isNotEmpty ? "${overdue.length} evrak 30 günden uzun süredir açık." : "Hepsi 30 günden kısa süredir açık."}',
        cause: 'Tahsilat/ödeme süreci henüz tamamlanmamış, ya da evrak muhasebe tarafından henüz kapatılmamış olabilir.',
        risk: overdue.isNotEmpty
            ? 'En eski evrak ${worst.daysOpen} gündür açık (${worst.currentExplanation.isEmpty ? worst.currentCode : worst.currentExplanation}) — uzadıkça tahsil riski artar.'
            : 'Şu an kritik gecikme yok, yine de düzenli takip önerilir.',
        financialImpact: 'Açık evraklardaki toplam tutar: ${totalTl.toStringAsFixed(2)} TL.',
        operationalImpact: overdue.isNotEmpty ? '${overdue.length} evrak için öncelikli takip/hatırlatma gerekebilir.' : null,
        severity: overdue.length > 5
            ? InsightSeverity.critical
            : overdue.isNotEmpty
                ? InsightSeverity.warning
                : InsightSeverity.info,
        solutions: const ['Uzun süredir açık evrakların cari ile mutabakatını yapın.', 'Tahsilat/ödeme planı oluşturun.'],
        actions: overdue.isNotEmpty ? ['En eski evrakı (${worst.voucherNo.isEmpty ? "-" : worst.voucherNo}) önceliklendirin.'] : const [],
      ),
    ];
  }

  static Insight analyzeSingleUnpaidVoucher(UnpaidVoucher v) {
    return Insight(
      title: v.currentExplanation.isNotEmpty ? v.currentExplanation : v.currentCode,
      summary: 'Evrak No ${v.voucherNo.isEmpty ? "-" : v.voucherNo} — kalan tutar '
          '${v.remainderAmount.toStringAsFixed(2)} ${v.currencySymbol} (${v.netChargeTL.toStringAsFixed(2)} TL karşılığı), '
          '${v.daysOpen} gündür açık.',
      cause: 'Tahsilat/ödeme henüz yapılmamış ya da evrak muhasebe tarafından kapatılmamış.',
      risk: v.isOverdue ? '30 günü aşan açık evraklar tahsil edilememe riskini artırır.' : 'Henüz kritik bir gecikme yok.',
      financialImpact: 'TL karşılığı: ${v.netChargeTL.toStringAsFixed(2)}.',
      operationalImpact: v.isOverdue ? 'Cari ile mutabakat/hatırlatma önerilir.' : null,
      severity: v.isOverdue ? (v.daysOpen > 60 ? InsightSeverity.critical : InsightSeverity.warning) : InsightSeverity.info,
      solutions: v.isOverdue ? const ['Cari ile iletişime geçip ödeme/tahsilat planı oluşturun.'] : const [],
      actions: v.isOverdue ? ['Cari Kodu: ${v.currentCode} için evrak geçmişini kontrol edin.'] : const [],
    );
  }

  // ── Düşük Stok (native bildirim) analizi ────────────────────────────────
  static List<Insight> analyzeLowStock(List<LowStockRow> items) {
    if (items.isEmpty) return const [];
    final sorted = [...items]..sort((a, b) => a.currentStock.compareTo(b.currentStock));
    final worst = sorted.first;
    final negativeCount = items.where((r) => r.currentStock < 0).length;
    return [
      Insight(
        title: '${items.length} üründe stok eşiğin altında',
        summary: 'En kritik: ${worst.name.isEmpty ? worst.code : worst.name} — '
            'mevcut stok ${worst.currentStock.toStringAsFixed(2)}.',
        cause: negativeCount > 0
            ? '$negativeCount üründe stok eksiye düşmüş — fiziksel sayımdan önce satış işlenmiş ya da iade sisteme girilmemiş olabilir.'
            : 'Satış hızı, tanımlı eşiğin üzerine çıkmış olabilir.',
        risk: 'Stok tükenirse/eksiye düşerse satış kaybı ve müşteri memnuniyetsizliği riski.',
        operationalImpact: '${items.length} ürün için tedarik/sayım önceliklendirilmeli.',
        severity: negativeCount > 0 ? InsightSeverity.critical : InsightSeverity.warning,
        solutions: const ['Kritik ürünler için sipariş/üretim planlayın.', 'Eksi stoklu ürünlerde fiziksel sayım yapın.'],
        actions: const ['En kritik ürünleri depo sorumlusuna iletin.'],
      ),
    ];
  }

  static Insight analyzeSingleLowStock(LowStockRow r) {
    final negative = r.currentStock < 0;
    return Insight(
      title: r.name.isEmpty ? r.code : r.name,
      summary: 'Mevcut stok: ${r.currentStock.toStringAsFixed(2)}.',
      cause: negative
          ? 'Stok eksiye düşmüş — muhtemelen fiziksel sayımdan önce satış/çıkış işlenmiş.'
          : 'Stok, tanımlı minimum eşiğin altına inmiş.',
      risk: 'Zamanında müdahale edilmezse satış kaybı riski.',
      severity: negative ? InsightSeverity.critical : InsightSeverity.warning,
      solutions: const ['Fiziksel sayım yapın.', 'Tedarik/sipariş planlayın.'],
      actions: ['Ürün Kodu: ${r.code} için depo sorumlusuna bildirin.'],
    );
  }

  // ── Maliyet Altı Satış analizi ──────────────────────────────────────────
  static List<Insight> analyzeBelowCost(List<BelowCostRow> items) {
    if (items.isEmpty) return const [];
    final sorted = [...items]..sort((a, b) => b.lossPerUnit.compareTo(a.lossPerUnit));
    final worst = sorted.first;
    final totalLoss = items.fold<double>(0, (s, r) => s + r.lossPerUnit);
    return [
      Insight(
        title: '${items.length} ürün maliyetin altında satılıyor',
        summary: 'En yüksek birim zarar: ${worst.name.isEmpty ? worst.code : worst.name} — '
            '${worst.lossPerUnit.toStringAsFixed(2)} ${worst.costCurrencySymbol}.',
        cause: 'Fiyat güncellemesi maliyet artışını yakalamamış olabilir, ya da kasıtlı bir kampanya fiyatı.',
        risk: 'Her satışta zarar oluşur; fark edilmezse birikimli kayıp büyür.',
        financialImpact: 'Birim zararların toplamı: ${totalLoss.toStringAsFixed(2)} (karma para birimi, ürün bazında kontrol edin).',
        severity: InsightSeverity.critical,
        solutions: const ['Fiyat listesini gözden geçirin.', 'Kasıtlı bir kampanyaysa süresini/kapsamını sınırlayın.'],
        actions: const ['Fiyatlandırma sorumlusuna bildirin.'],
      ),
    ];
  }

  static Insight analyzeSingleBelowCost(BelowCostRow r) {
    return Insight(
      title: r.name.isEmpty ? r.code : r.name,
      summary: 'Maliyet ${r.cost.toStringAsFixed(2)} ${r.costCurrencySymbol}, satış fiyatı '
          '${r.sellingPrice.toStringAsFixed(2)} ${r.sellingPriceCurrencySymbol} '
          '(maliyet kuruyla ${r.convertedPrice.toStringAsFixed(2)} ${r.costCurrencySymbol}).',
      cause: 'Fiyat güncellemesi maliyet artışını yakalamamış olabilir.',
      risk: 'Her satışta ${r.lossPerUnit.toStringAsFixed(2)} ${r.costCurrencySymbol} zarar oluşuyor.',
      financialImpact: 'Birim zarar: ${r.lossPerUnit.toStringAsFixed(2)} ${r.costCurrencySymbol}.',
      severity: InsightSeverity.critical,
      solutions: const ['Fiyat listesini gözden geçirin.'],
      actions: ['Ürün Kodu: ${r.code} için fiyatlandırma sorumlusuna bildirin.'],
    );
  }

  // ── Düşük Kâr Marjı analizi ──────────────────────────────────────────────
  static List<Insight> analyzeBelowProfitMargin(List<BelowProfitMarginRow> items) {
    if (items.isEmpty) return const [];
    final sorted = [...items]..sort((a, b) => a.profitPercent.compareTo(b.profitPercent));
    final worst = sorted.first;
    final negativeCount = items.where((r) => r.profitPercent < 0).length;
    return [
      Insight(
        title: '${items.length} ürün düşük/negatif kâr marjıyla satılıyor',
        summary: 'En düşük marj: ${worst.name.isEmpty ? worst.code : worst.name} — %${worst.profitPercent.toStringAsFixed(1)}.',
        cause: negativeCount > 0
            ? '$negativeCount üründe marj negatif — bu ürünler zaten maliyetin altında satılıyor demektir.'
            : 'Marj tanımlı eşiğin altında ama hâlâ pozitif — fiyat/maliyet dengesi zayıflamış olabilir.',
        risk: 'Düşük marjla satış hacmi büyürse kârlılık ciddi şekilde erir.',
        financialImpact: negativeCount > 0 ? '$negativeCount üründe her satış doğrudan zarar demektir.' : null,
        severity: negativeCount > 0 ? InsightSeverity.critical : InsightSeverity.warning,
        solutions: const ['Fiyat/maliyet dengesini gözden geçirin.', 'Tedarikçi maliyetlerini kontrol edin.'],
        actions: const ['Fiyatlandırma sorumlusuna en düşük marjlı ürünleri iletin.'],
      ),
    ];
  }

  static Insight analyzeSingleBelowProfitMargin(BelowProfitMarginRow r) {
    final negative = r.profitPercent < 0;
    return Insight(
      title: r.name.isEmpty ? r.code : r.name,
      summary: 'Kâr marjı %${r.profitPercent.toStringAsFixed(1)} — maliyet ${r.cost.toStringAsFixed(2)} ${r.costCurrencySymbol}, '
          'KDV hariç fiyat ${r.noVatPrice.toStringAsFixed(2)} ${r.sellingPriceCurrencySymbol}.',
      cause: negative ? 'Ürün maliyetin altında satılıyor.' : 'Marj tanımlı eşiğin altında.',
      risk: 'Bu marjla satış hacmi büyürse kârlılık erir.',
      financialImpact: negative ? 'Bu üründe her satış doğrudan zarar demektir.' : null,
      severity: negative ? InsightSeverity.critical : InsightSeverity.warning,
      solutions: const ['Fiyat/maliyet dengesini gözden geçirin.'],
      actions: ['Ürün Kodu: ${r.code} için fiyatlandırma sorumlusuna bildirin.'],
    );
  }

  // ── Vadesi Geçmiş Cari analizi ────────────────────────────────────────────
  static List<Insight> analyzeOverdueAccounts(List<OverdueAccountRow> items) {
    if (items.isEmpty) return const [];
    final sorted = [...items]..sort((a, b) => b.overdueTotalAmount.compareTo(a.overdueTotalAmount));
    final worst = sorted.first;
    final total = items.fold<double>(0, (s, r) => s + r.overdueTotalAmount);
    return [
      Insight(
        title: '${items.length} caride vadesi geçmiş bakiye var',
        summary: 'Toplam gecikmiş tutar: ${total.toStringAsFixed(2)}. En yüksek: '
            '${worst.name.isEmpty ? worst.currentCode : worst.name} — ${worst.overdueTotalAmount.toStringAsFixed(2)} '
            '(${worst.overdueVoucherCount} evrak).',
        cause: 'Tahsilat gecikmeleri veya ödeme planına uyulmaması.',
        risk: 'Tahsil edilemeyen alacak riski; şirketin nakit akışı etkilenebilir.',
        financialImpact: 'Toplam risk altındaki tutar: ${total.toStringAsFixed(2)}.',
        operationalImpact: 'Bu carilere yeni satış öncesi onay süreci değerlendirilebilir.',
        severity: InsightSeverity.critical,
        solutions: const ['Tahsilat önceliklendirmesi yapın.', 'Ödeme planı oluşturun.'],
        actions: ['En yüksek borçlu cari (${worst.currentCode}) ile iletişime geçin.'],
      ),
    ];
  }

  static Insight analyzeSingleOverdueAccount(OverdueAccountRow r) {
    return Insight(
      title: r.name.isEmpty ? r.currentCode : r.name,
      summary: '${r.overdueVoucherCount} vadesi geçmiş evrak, toplam ${r.overdueTotalAmount.toStringAsFixed(2)}.',
      cause: 'Tahsilat gecikmeleri veya ödeme planına uyulmaması.',
      risk: 'Tahsil edilemeyen alacak riski.',
      financialImpact: 'Gecikmiş tutar: ${r.overdueTotalAmount.toStringAsFixed(2)}.',
      severity: InsightSeverity.critical,
      solutions: const ['Cari ile iletişime geçip ödeme planı oluşturun.'],
      actions: [
        if (r.phone != null) 'Telefon: ${r.phone}',
        if (r.mobile != null) 'Cep: ${r.mobile}',
      ],
    );
  }

  // ── NotificationReport / diğer ham (Map) satırlar — alan adları
  // doğrulanmadığı için EN İYİ ÇABA şablonu. Hiçbir alan adı KESİN varsayılmaz.
  static List<Insight> analyzeGenericRows(String categoryLabel, List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return const [];
    return [
      Insight(
        title: '$categoryLabel: ${rows.length} kayıt bulundu',
        summary: 'Aşağıdaki listede hangi ürün/carinin bu duruma girdiğini görebilir, '
            'PDF olarak dışa aktarabilirsiniz.',
        operationalImpact: rows.length > 20
            ? 'Liste uzun — arama çubuğuyla belirli bir ürün/cari aratarak daraltabilirsiniz.'
            : null,
        severity: rows.length > 10 ? InsightSeverity.warning : InsightSeverity.info,
      ),
    ];
  }

  // ── TEK bir satırın detay analizi (RowDetailSheet için) ─────────────────
  // EKLENDİ (09.07.2026 — "detay kartına AI yorumu" talimatı): kart
  // detayına dokununca gösterilecek, O SATIRA özel yorum. Şema belgesiz
  // (Map) satırlarda hiçbir alan adı KESİN varsayılmaz — sayısal görünen
  // alanlar otomatik taranır, en dikkat çekici (mutlak değeri en büyük,
  // negatif olan öncelikli) alan öne çıkarılır.
  static Insight analyzeSingleGenericRow(String categoryLabel, Map<String, dynamic> row) {
    final numericFields = <String, num>{};
    for (final e in row.entries) {
      final v = e.value;
      if (v is num) {
        numericFields[e.key] = v;
      } else if (v is String) {
        final parsed = num.tryParse(v.replaceAll(',', '.'));
        if (parsed != null) numericFields[e.key] = parsed;
      }
    }

    String? cause;
    String? risk;
    final negativeFields = numericFields.entries.where((e) => e.value < 0).toList();
    if (negativeFields.isNotEmpty) {
      final worst = negativeFields.reduce((a, b) => a.value < b.value ? a : b);
      cause = '${worst.key} alanı negatif (${worst.value}) — bu genelde eksi bakiye, eksi stok ya da gecikme/aşım gibi bir durumu işaret eder.';
      risk = 'Bu değer düzeltilmezse ilgili kayıt yanlış raporlanabilir veya birikimli bir soruna dönüşebilir.';
    } else if (numericFields.isNotEmpty) {
      final maxEntry = numericFields.entries.reduce((a, b) => a.value.abs() > b.value.abs() ? a : b);
      cause = 'En dikkat çeken alan: ${maxEntry.key} = ${maxEntry.value}.';
    }

    return Insight(
      title: categoryLabel,
      summary: cause != null
          ? 'Bu kayıt $categoryLabel kategorisinde listelendi. $cause'
          : 'Bu kayıt $categoryLabel kategorisinde listelendi — sunucudan gelen tüm alanlar aşağıda görülebilir.',
      cause: negativeFields.isNotEmpty ? cause : null,
      risk: risk,
      severity: negativeFields.isNotEmpty ? InsightSeverity.warning : InsightSeverity.info,
      solutions: negativeFields.isNotEmpty
          ? const ['İlgili belge/kaydı ERP tarafında kontrol edin.', 'Değer gerçekten hatalıysa düzeltme kaydı girin.']
          : const [],
    );
  }

  /// Sayım Farkı / Açık Sayım Belgeleri satır detayı — tam şema belgeli
  /// olduğu için (InventoryDifference) generic satırlardan daha kesin
  /// bir yorum üretilebilir.
  static Insight analyzeSingleInventoryDifference(InventoryDifference d) {
    final diff = d.effectiveDifference;
    final abs = diff.abs();
    final direction = diff < 0 ? 'eksik' : diff > 0 ? 'fazla' : 'fark yok';
    return Insight(
      title: d.productName.isNotEmpty ? d.productName : d.barcode,
      summary: diff == 0
          ? 'Sistem stoku ile sayılan miktar birebir uyuşuyor.'
          : 'Sistemde ${d.currentQuantity.toStringAsFixed(2)}, sayımda ${d.countedQuantity.toStringAsFixed(2)} '
            'görünüyor — $abs adet $direction.',
      cause: diff != 0
          ? 'Sayım hatası, fire, kayıp veya sisteme henüz işlenmemiş bir hareket (satış/giriş) olabilir.'
          : null,
      risk: diff != 0 ? 'Düzeltilmezse stok verisine güven azalır, tekrarlarsa fire/kayıp kalıcı hale gelebilir.' : null,
      operationalImpact: diff.abs() >= 10 ? 'Fark büyük — bu üründe ikinci bir fiziksel sayım önerilir.' : null,
      severity: diff == 0
          ? InsightSeverity.info
          : diff.abs() >= 10
              ? InsightSeverity.critical
              : InsightSeverity.warning,
      solutions: diff != 0 ? const ['Ürünü fiziksel olarak yeniden sayın.', 'İlgili evrak/hareketleri kontrol edin.'] : const [],
      actions: diff != 0 ? ['Evrak No: ${d.documentNo.isEmpty ? "-" : d.documentNo} — depo sorumlusuna iletin.'] : const [],
    );
  }
}
