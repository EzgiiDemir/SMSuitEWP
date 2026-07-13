// lib/core/currency_service.dart
//
// EKLENDİ (10.07.2026 — "genel finansal hesaplama modülü" talimatı): tüm
// kategorilerde (Stok Kartları, Cari Kartlar, Ödenmemiş Evraklar, ...) döviz
// kuru dönüşümü ve KDV dahil fiyat hesaplaması için TEK, ORTAK kaynak.
//
// GET /api/Currencies — canlıda doğrulandı (10.07.2026): sabit, az sayıda
// para birimi tanımı (DOLAR=1, EURO=2, İNGİLİZ STERLİNİ=3, TÜRK LİRASI=5).
// GET /api/Exchanges  — canlıda doğrulandı (10.07.2026): gerçek kur listesi,
// {baseCurrency, targetCurrency, buyingPrice, sellingRice(typo — sunucuda
// böyle), updateDate}. ERP kuralı: baseCurrency=TL(5) satırları "1 birim
// targetCurrency kaç TL eder" anlamına gelir (canlı veriyle doğrulandı: TL→
// DOLAR satırı buyingPrice=45.00 — /api/NotificationReport/belowcost'ın
// kendi hesapladığı convertedPrice alanıyla BİREBİR eşleşiyor, ör. 7 USD ×
// 45 = 315 TL, sunucunun kendi convertedPrice değeriyle aynı — bu istemci
// tarafında UYDURULMADI, sunucunun kendi hesabıyla çapraz doğrulandı).
//
// DÜRÜSTLÜK NOTU: canlı test ortamında kur satırlarının updateDate'i eski
// (2025-03-07) — yani bu test firmasında kur GÜNLÜK olarak elle
// güncellenmiyor. Yine de bu, sunucunun GERÇEKTEN kullandığı kurdur (yukarıki
// çapraz doğrulama bunu kanıtlıyor) — arayüzde "bugünün kuru" diye
// SUNULMUYOR, gerçek updateDate tarihiyle birlikte gösteriliyor.
//
// KÖK NEDEN ARAŞTIRMASI (10.07.2026 — "07.03.2025 tarihli kur neden
// kullanılıyor" talimatı üzerine doğrudan veritabanı incelemesiyle bulundu):
//   • SMMOBILE firma DB'sinde (192.168.128.214, GIGABYTE2015_v150_DB) TÜM
//     kur dönüşümünü yapan tek fonksiyon: dbo.fn_CalculateCurrency — bu
//     fonksiyonun SQL kaynağı incelendi (OBJECT_DEFINITION ile).
//   • Bu fonksiyon [GIGASOFT].[dbo].CURRENCY_EXCHANGE tablosunu okuyor —
//     ANCAK bu, merkezi/paylaşılan 192.168.128.208 sunucusundaki GIGASOFT
//     DEĞİL: 214 sunucusunun ÜZERİNDE, aynı isimde AYRI, YEREL bir veritabanı
//     (sys.databases'te database_id=26, is_linked=0 — linked server değil,
//     gerçek yerel DB). Bu yerel GIGASOFT.dbo.CURRENCY_EXCHANGE tablosunda
//     TAM OLARAK 3 satır var, hepsi UPDATE_DATE=2025-03-07, UPDATER='100'
//     (muhtemelen bir kullanıcı kodu — otomatik bir servis değil).
//   • Her iki veritabanında da (208 GIGASOFT + 214 firma DB) kur/döviz
//     güncellemesiyle ilgili TEK BİR stored procedure/job/trigger YOK
//     (INFORMATION_SCHEMA.ROUTINES'te 'Currency/Exchange/Kur/Doviz/TCMB'
//     için tarama yapıldı, sıfır sonuç). Hangfire'da da (bkz. 09.07.2026
//     bulgusu) SADECE 'notification-check' job'ı var, kur güncelleme job'ı
//     YOK.
//   • SONUÇ: Bu kur, 2025-03-07'de BİR KEZ elle girilmiş, o günden beri
//     hiçbir otomatik/manuel süreç güncellemiyor. "Güncel kur mekanizması"
//     backend'de TAMAMEN EKSİK — bu istemci tarafında düzeltilebilecek bir
//     hata değil, backend'de bir Hangfire job (mevcut notification-check
//     job'ıyla AYNI desende) eksik.
//
// KALICI ÇÖZÜM (bu oturumda uygulanan): backend'e (Hangfire job ekleme)
// erişimim yok — bu yüzden UYGULAMA KATMANINDA, mevcut mimariye (ERP kuru
// birincil kaynak) dokunmadan bir GÜNLÜK OTOMATİK yedek kaynak eklendi:
// ERP kuru (yukarıdaki CURRENCY_EXCHANGE) 2 günden eski ise, ücretsiz/
// anahtar gerektirmeyen bir dış kaynaktan (Frankfurter.app — Avrupa Merkez
// Bankası verisi, TRY dahil, HTTPS, güvenilir) güncel kur günde bir kez
// çekilip cihazda önbelleğe alınır (bkz. _fetchExternalFallback). Hangi
// kaynağın kullanıldığı UI'da AÇIKÇA belirtilir (rateSourceLabel) —
// "ERP kuru" ile "harici kaynak" asla birbirine karıştırılmaz.
// Bu, backend'deki eksik mekanizmanın YERİNİ TUTMAZ — gerçek kalıcı çözüm
// backend'e bir günlük kur güncelleme job'ı eklemektir (bkz.
// backend_handoff/YENI_KATEGORILER_09_07_2026.md).

import 'package:dio/dio.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'sm_mobile_client.dart';

// EKLENDİ (10.07.2026 — "yerel para formatında göster" talimatı): 302444.87
// yerine 302.444,87 şeklinde Türkçe binlik/ondalık ayraçlarıyla gösterim.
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

// ERP para birimi kodu → ISO 4217 sembolü — SADECE Frankfurter.app dış
// kaynağına sorarken kullanılır (ERP'nin kendi /api/Currencies listesiyle
// canlıda doğrulandı: 1=DOLAR/USD, 2=EURO/EUR, 3=İNGİLİZ STERLİNİ/GBP).
const Map<int, String> _erpCodeToIso = {1: 'USD', 2: 'EUR', 3: 'GBP'};
const _externalCacheKey = 'currency_external_fallback_v1';
const _erpStaleAfter = Duration(days: 2);

class CurrencyService {
  CurrencyService._();
  static final CurrencyService instance = CurrencyService._();

  List<CurrencyInfo> _currencies = const [];
  List<ExchangeRate> _rates = const [];
  DateTime? _loadedAt;
  bool _loading = false;

  // EKLENDİ (10.07.2026 — "günlük dış kur kaynağı" talimatı): ERP kuru
  // 2 günden eskiyse devreye giren, günde bir kez cihazda önbelleklenen
  // yedek kaynak (bkz. dosya üstü KALICI ÇÖZÜM notu).
  Map<int, double>? _externalTlPerUnit; // ERP kodu → 1 birimin TL karşılığı
  DateTime? _externalFetchedAt;

  bool get isLoaded => _loadedAt != null;

  bool get isUsingExternalRate => _externalTlPerUnit != null && (rateDate == null || DateTime.now().difference(rateDate!) >= _erpStaleAfter);

  /// En son kur güncelleme tarihi (ERP kaynağı) — arayüzde "kur tarihi: ..."
  /// olarak gösterilmeli, ASLA "bugünün kuru" denmemeli (bkz. üst dürüstlük notu).
  DateTime? get rateDate {
    if (_rates.isEmpty) return null;
    return _rates.map((r) => r.updateDate).whereType<DateTime>().fold<DateTime?>(
        null, (latest, d) => latest == null || d.isAfter(latest) ? d : latest);
  }

  /// UI'da gösterilecek, hangi kaynağın kullanıldığını AÇIKÇA belirten metin
  /// — "ERP kuru" ile "harici kaynak" asla birbirine karıştırılmaz.
  String get rateSourceLabel {
    if (isUsingExternalRate && _externalFetchedAt != null) {
      return 'Harici kaynak (ECB/Frankfurter), ${_fmtDate(_externalFetchedAt!)} — ERP kuru güncel değil';
    }
    if (rateDate != null) return 'ERP kuru, ${_fmtDate(rateDate!)}';
    return 'Kur verisi yok';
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
    // ERP kuru eskiyse (ki canlı ortamda GERÇEKTEN öyle — bkz. dosya üstü
    // kök neden notu) günlük dış kaynağı devreye al.
    if (rateDate == null || DateTime.now().difference(rateDate!) >= _erpStaleAfter) {
      await _loadExternalFallback();
    }
  }

  /// Günde bir kez (cihazda tarih damgalı önbellek) Frankfurter.app'ten
  /// (ECB verisi, anahtarsız, ücretsiz, TRY dahil) güncel kur çeker.
  /// Ağ hatası olursa sessizce vazgeçer — dönüşüm null döner, uydurma yok.
  Future<void> _loadExternalFallback() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_externalCacheKey);
    final today = DateTime.now();
    final todayKey = '${today.year}-${today.month}-${today.day}';
    if (cached != null && cached.startsWith('$todayKey|')) {
      _parseExternalCache(cached);
      return;
    }
    try {
      final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 10)));
      final res = await dio.get('https://api.frankfurter.dev/v1/latest', queryParameters: {
        'base': 'TRY',
        'symbols': _erpCodeToIso.values.join(','),
      });
      if (res.statusCode == 200 && res.data is Map && res.data['rates'] is Map) {
        final rates = Map<String, dynamic>.from(res.data['rates']);
        final tlPerUnit = <int, double>{};
        for (final entry in _erpCodeToIso.entries) {
          final tryPerUnitForeign = (rates[entry.value] as num?)?.toDouble();
          // Frankfurter base=TRY → "1 TRY = X YABANCI" döner; bize gereken
          // TERSİ ("1 YABANCI = kaç TL") olduğu için ters çeviriyoruz.
          if (tryPerUnitForeign != null && tryPerUnitForeign > 0) {
            tlPerUnit[entry.key] = 1 / tryPerUnitForeign;
          }
        }
        if (tlPerUnit.isNotEmpty) {
          _externalTlPerUnit = tlPerUnit;
          _externalFetchedAt = today;
          final serialized = tlPerUnit.entries.map((e) => '${e.key}=${e.value}').join(',');
          await prefs.setString(_externalCacheKey, '$todayKey|$serialized');
        }
      }
    } catch (_) {
      // Sessiz — dış kaynak da erişilemezse ERP'nin (eski de olsa) kuru
      // kullanılmaya devam eder; hiçbir sayı UYDURULMAZ.
    }
  }

  void _parseExternalCache(String cached) {
    final parts = cached.split('|');
    if (parts.length != 2) return;
    final map = <int, double>{};
    for (final pair in parts[1].split(',')) {
      final kv = pair.split('=');
      if (kv.length == 2) {
        final code = int.tryParse(kv[0]);
        final rate = double.tryParse(kv[1]);
        if (code != null && rate != null) map[code] = rate;
      }
    }
    if (map.isNotEmpty) {
      _externalTlPerUnit = map;
      _externalFetchedAt = DateTime.now();
    }
  }

  String symbolFor(int code) {
    if (code == kTlCurrencyCode) return 'TL';
    final match = _currencies.where((c) => c.code == code);
    if (match.isNotEmpty) return match.first.symbol;
    return _erpCodeToIso[code] ?? '';
  }

  /// [amount] tutarını [fromCode] para biriminden TL karşılığına çevirir.
  /// ERP kuru güncelse (2 günden yeni) ERP kuru, değilse (bkz. dosya üstü
  /// kök neden notu — canlı ortamda GERÇEKTEN öyle) günlük dış kaynak
  /// kullanılır. Hiçbir kur bulunamazsa null döner — UYDURULMAZ.
  double? convertToTl(double amount, int fromCode) {
    if (fromCode == kTlCurrencyCode) return amount;
    if (isUsingExternalRate) {
      final rate = _externalTlPerUnit![fromCode];
      if (rate != null) return amount * rate;
    }
    final match = _rates.where((r) => r.baseCurrency == kTlCurrencyCode && r.targetCurrency == fromCode);
    if (match.isNotEmpty && match.first.buyingPrice > 0) return amount * match.first.buyingPrice;
    // ERP kuru bulunamadıysa dış kaynak varsa (henüz "resmi olarak eski"
    // sayılmasa bile) son çare olarak onu dene.
    final fallback = _externalTlPerUnit?[fromCode];
    return fallback != null ? amount * fallback : null;
  }
}
