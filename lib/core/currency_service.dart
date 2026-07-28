// lib/core/currency_service.dart
//
// Stok, Cari ve Ödenmemiş Evraklar dahil tüm kategorilerde döviz kuru
// dönüşümü ve KDV dahil fiyat hesaplaması için tek, ortak kaynak.
//
// GET /api/Currencies — sabit para birimi tanımları (DOLAR=1, EURO=2,
// İNGİLİZ STERLİNİ=3, TÜRK LİRASI=5).
// GET /api/Exchanges — kur listesi: {baseCurrency, targetCurrency,
// buyingPrice, sellingRice (sunucudaki yazım hatası — swagger'da da aynı),
// updateDate}. baseCurrency=TL(5) olan satırlar "1 birim targetCurrency
// kaç TL eder" anlamına gelir.
//
// Backend'deki dbo.fn_CalculateCurrency fonksiyonu (SMMOBILE firma
// veritabanı) kur verisini 214 sunucusu üzerinde GIGASOFT adında yerel,
// merkezi 208 sunucusundaki GIGASOFT'tan BAĞIMSIZ bir veritabanından okur.
// Kur tamamen bu ERP kaynağından gelir — dış bir servise (Frankfurter.app
// vb.) hiç bağlanılmaz. ERP kuru güncellenmemişse (2 günden eski) UI'da
// "kur güncel değil" uyarısı gösterilir (bkz. isRateStale, rateSourceLabel)
// ama sayı yine de ERP'den gelen son bilinen kurla hesaplanır — hiçbir
// harici veya uydurma değer kullanılmaz.

import 'package:intl/intl.dart';
import 'sm_mobile_client.dart';

// Türkçe binlik/ondalık ayraçlarıyla gösterim: 302444.87 → "302.444,87".
final NumberFormat _trMoney = NumberFormat('#,##0.00', 'tr_TR');

/// Tutarı Türkçe sayı formatında (binlik nokta, ondalık virgül) döndürür,
/// [symbol] verilmişse sonuna ekler (ör. "302.444,87 TL").
String formatMoneyTr(double amount, [String symbol = '']) {
  final formatted = _trMoney.format(amount);
  return symbol.isEmpty ? formatted : '$formatted $symbol';
}

class CurrencyInfo {
  final int code;
  final String name;
  final String symbol;
  const CurrencyInfo({required this.code, required this.name, required this.symbol});

  factory CurrencyInfo.fromJson(Map<String, dynamic> json) => CurrencyInfo(
        code: (json['code'] as num?)?.toInt() ?? 0,
        name: json['explanation']?.toString() ?? '',
        symbol: json['symbol']?.toString() ?? '',
      );
}

class ExchangeRate {
  final int baseCurrency;
  final int targetCurrency;
  final double buyingPrice;
  final double sellingPrice;
  final DateTime? updateDate;
  const ExchangeRate({
    required this.baseCurrency,
    required this.targetCurrency,
    required this.buyingPrice,
    required this.sellingPrice,
    required this.updateDate,
  });

  factory ExchangeRate.fromJson(Map<String, dynamic> json) {
    double num_(dynamic v) => (v is num) ? v.toDouble() : 0;
    return ExchangeRate(
      baseCurrency: (json['baseCurrency'] as num?)?.toInt() ?? 0,
      targetCurrency: (json['targetCurrency'] as num?)?.toInt() ?? 0,
      buyingPrice: num_(json['buyingPrice']),
      // NOT: sunucu alanı GERÇEKTEN "sellingRice" (yazım hatası) — swagger'da
      // da aynı hata var, CurrencyExchange şemasıyla bire bir eşleşiyor.
      sellingPrice: num_(json['sellingRice']),
      updateDate: DateTime.tryParse(json['updateDate']?.toString() ?? ''),
    );
  }
}

/// Uygulama genelinde "Türk Lirası" — canlı /api/Currencies'te doğrulandı
/// (code=5, explanation="TÜRK LİRASI", symbol="TL").
const int kTlCurrencyCode = 5;

// ERP para birimi kodu → ISO 4217 sembolü — /api/Currencies'te sembol
// gelmeyen (nadir) durumlar için yedek gösterim (1=DOLAR/USD, 2=EURO/EUR,
// 3=İNGİLİZ STERLİNİ/GBP).
const Map<int, String> _erpCodeToIso = {1: 'USD', 2: 'EUR', 3: 'GBP'};
const _erpStaleAfter = Duration(days: 2);

class CurrencyService {
  CurrencyService._();
  static final CurrencyService instance = CurrencyService._();

  List<CurrencyInfo> _currencies = const [];
  List<ExchangeRate> _rates = const [];
  DateTime? _loadedAt;
  bool _loading = false;

  bool get isLoaded => _loadedAt != null;

  /// ERP kuru [_erpStaleAfter]'dan eski mi (ya da hiç yok mu)? UI, bu
  /// durumda "kur güncel değil" uyarısı göstermeli — ama dönüşüm yine de
  /// bu (eski) kurla yapılmaya devam eder, hiçbir dış kaynağa düşülmez.
  bool get isRateStale => rateDate == null || DateTime.now().difference(rateDate!) >= _erpStaleAfter;

  /// En son kur güncelleme tarihi (ERP kaynağı) — arayüzde "kur tarihi: ..."
  /// olarak gösterilmeli, "bugünün kuru" olarak sunulmamalı.
  DateTime? get rateDate {
    if (_rates.isEmpty) return null;
    return _rates.map((r) => r.updateDate).whereType<DateTime>().fold<DateTime?>(
        null, (latest, d) => latest == null || d.isAfter(latest) ? d : latest);
  }

  /// UI'da gösterilecek kur kaynağı/tazelik metni.
  String get rateSourceLabel {
    if (rateDate == null) return 'Kur verisi yok';
    return isRateStale ? 'ERP kuru, ${_fmtDate(rateDate!)} — güncel değil' : 'ERP kuru, ${_fmtDate(rateDate!)}';
  }

  String _fmtDate(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  Future<void> ensureLoaded({bool force = false}) async {
    if (_loading) return;
    if (!force && _loadedAt != null && DateTime.now().difference(_loadedAt!) < const Duration(minutes: 15)) {
      return;
    }
    _loading = true;
    try {
      final curRes = await SmMobileClient.instance.get('/api/Currencies');
      if (curRes.statusCode == 200 && curRes.data is List) {
        _currencies = (curRes.data as List)
            .whereType<Map>()
            .map((m) => CurrencyInfo.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
      final exRes = await SmMobileClient.instance.get('/api/Exchanges');
      if (exRes.statusCode == 200 && exRes.data is List) {
        _rates = (exRes.data as List)
            .whereType<Map>()
            .map((m) => ExchangeRate.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
      _loadedAt = DateTime.now();
    } catch (_) {
      // Sessiz — kur verisi yoksa dönüşüm yapılmaz, orijinal para birimi
      // gösterilmeye devam eder (bkz. convertToTl: null döner).
    } finally {
      _loading = false;
    }
  }

  String symbolFor(int code) {
    if (code == kTlCurrencyCode) return 'TL';
    final match = _currencies.where((c) => c.code == code);
    if (match.isNotEmpty) return match.first.symbol;
    return _erpCodeToIso[code] ?? '';
  }

  /// [amount] tutarını [fromCode] para biriminden TL karşılığına çevirir,
  /// yalnızca ERP kurunu kullanarak (eski de olsa — bkz. isRateStale).
  /// Kur bulunamazsa null döner, hiçbir sayı uydurulmaz.
  double? convertToTl(double amount, int fromCode) {
    if (fromCode == kTlCurrencyCode) return amount;
    final match = _rates.where((r) => r.baseCurrency == kTlCurrencyCode && r.targetCurrency == fromCode);
    if (match.isNotEmpty && match.first.buyingPrice > 0) return amount * match.first.buyingPrice;
    return null;
  }
}
