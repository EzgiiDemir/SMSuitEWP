// lib/core/sm_mobile_client.dart
//
// SM Mobile API'ye (Genius3/Gigasoft ERP REST API) DOĞRUDAN bağlantı
// (EwpLocalApi artık yok — daha önce bu proxy'yi o yapıyordu).
//
// GÜNCELLENDİ (07.07.2026 — backend ekibinden gelen doğrudan talimat üzerine):
// Gerçek akış PAYLAŞILAN bir servis-hesabı token'ı DEĞİL, KULLANICI BAZLI bir
// JWT'dir: POST /api/Login → { ...kullanıcı bilgisi..., token } (gerçek alan
// adı canlıda doğrulanacak, bkz. auth_service.dart). Kullanıcı giriş
// yaptığında bu JWT Session.token'a yazılır ve BUNDAN SONRA tüm istekler onu
// kullanır — "her kullanıcı aynı 999 hesabıyla ERP'ye girer" deseni (bkz.
// Tüm Problemler raporu §Güvenlik/Kritik) burada sona eriyor.
//
// GET /api/Login/token?code={kod} (eski, paylaşılan servis-hesabı akışı) SADECE
// kullanıcı henüz giriş yapmamışken (Session.token boşken) bir YEDEK olarak
// kalıyor — normal akışta hiç tetiklenmemesi beklenir.

import 'package:dio/dio.dart';
import 'ewp_settings.dart';
import 'session.dart';

/// Gerçek kullanıcı JWT'sinin süresi dolduğunda/401 aldığında fırlatılır —
/// SmMobileClient bu durumda SESSİZCE paylaşılan servis-hesabına DÜŞMEZ
/// (bu, kullanıcı fark etmeden kimliğinin değişmesi anlamına gelirdi).
/// Çağıran taraf (ekranlar) bunu yakalayıp kullanıcıyı giriş ekranına
/// yönlendirebilir.
class SessionExpiredException implements Exception {
  const SessionExpiredException();
  @override
  String toString() => 'Oturum süresi doldu, tekrar giriş yapmanız gerekiyor.';
}

class SmMobileClient {
  SmMobileClient._();
  static final SmMobileClient instance = SmMobileClient._();

  String? _cachedServiceToken;

  Dio _buildDio() => Dio(BaseOptions(
        baseUrl: EwpSettings.smMobileApiUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 40),
        validateStatus: (status) => status != null && status < 500,
      ));

  /// Gerçek kullanıcı girişi yapılmışsa (Session.token bir JWT'yse) ONU
  /// kullanır. Yoksa (giriş öncesi / offline-adjacent çağrılar) eski
  /// paylaşılan servis-hesabı akışına düşer.
  Future<String> _getServiceAccountToken({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedServiceToken != null) return _cachedServiceToken!;

    final dio = _buildDio();
    final res = await dio.get('/api/Login/token', queryParameters: {
      'code': EwpSettings.smMobileServiceCode,
    });
    if (res.statusCode != 200 || res.data is! Map) {
      throw Exception('SM Mobile API token alınamadı (HTTP ${res.statusCode})');
    }
    final token = (res.data as Map)['token']?.toString();
    if (token == null || token.isEmpty) {
      throw Exception('SM Mobile API token alanı boş döndü.');
    }
    _cachedServiceToken = token;
    return token;
  }

  /// [includeFirmCode] false ise X-FirmCode header'ı eklenmez — sadece
  /// giriş (EWP_ValidateLogin) gibi firma seçiminden ÖNCE çağrılan
  /// endpoint'ler için kullanılır. [token] null ise Authorization header'ı
  /// HİÇ EKLENMEZ (bkz. _request'teki requiresAuth:false yolu — /api/Login
  /// isteğinin kendisi buna girer).
  Map<String, String> _headers(String? token, bool includeFirmCode) {
    final h = <String, String>{};
    if (token != null) h['Authorization'] = 'Bearer $token';
    if (includeFirmCode) {
      // X-FirmCode DAİMA kullanıcının o an seçtiği firmadan (Session —
      // GIGASOFT.FIRMS.CODE) gelir. EwpSettings.smMobileFirmCode sadece firma
      // henüz seçilmemişse kullanılan bir yedek değerdir.
      h['X-FirmCode'] = Session.selectedFirmCode ?? EwpSettings.smMobileFirmCode;
      // EKLENDİ (07.07.2026 — RBAC turu): X-UserCode, EWP API'sinin rolü/izinli
      // kategorileri SUNUCU TARAFINDA çözebilmesi için gerekli — istemcinin
      // kendi bildirdiği hiçbir role/tip bilgisine güvenilmiyor artık.
      // Firma seçilmeden önceki çağrılarda (includeFirmCode:false) zaten
      // kullanıcı henüz bilinmiyor, bu yüzden sadece firma koduyla birlikte eklenir.
      if (Session.userCode != '0') h['X-UserCode'] = Session.userCode;
    }
    return h;
  }

  // DÜZELTME (07.07.2026 — native bildirim turu): get/post/put'ın her biri
  // aynı "dene → 401 ise token yenile → tekrar dene" bloğunu ayrı ayrı
  // taşıyordu (bkz. Tüm Problemler raporu §Duplicate Kod, Orta öncelik).
  // Üçüncü bir metod (put) eklenecekken tekrar kopyalamak yerine, hepsi artık
  // tek bir ortak _request'i çağırıyor.
  Future<Response<T>> _request<T>(
    String path,
    String method, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    bool includeFirmCode = true,
    bool requiresAuth = true,
    Duration? receiveTimeout,
  }) async {
    final dio = _buildDio();

    // DÜZELTME (08.07.2026 — kritik): requiresAuth:false ile çağrılan istekler
    // (şu an sadece /api/Login) HİÇBİR ön-adım beklemeden, hiçbir Authorization
    // header'ı OLMADAN gönderilir. Önceki sürüm burada HER istek için (giriş
    // isteğinin KENDİSİ dahil!) önce _getServiceAccountToken() ile AYRI bir
    // uca (/api/Login/token) istek atıp token alıyordu — bu uç yanıt
    // vermediğinde/geciktiğinde asıl giriş isteği HİÇ GÖNDERİLMİYORDU. Giriş,
    // kendi kimlik bilgileriyle (username+password) doğrulanır; önceden bir
    // token'a ihtiyacı yoktur ve olmamalıdır.
    // DÜZELTME (08.07.2026 — kritik): Content-Type hiçbir yerde açıkça
    // belirtilmiyordu. Dio, platforma göre (özellikle web'de) bunu her zaman
    // doğru çıkaramayabilir — sunucu JSON gövdeyi ayrıştıramazsa (ör.
    // User.Password alanı boş kalırsa) daha önce gördüğümüz
    // NullReferenceException'a yol açar. Gövdesi olan isteklerde artık
    // AÇIKÇA 'application/json' belirtiliyor.
    final contentType = data != null ? Headers.jsonContentType : null;

    if (!requiresAuth) {
      return dio.request<T>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          headers: _headers(null, includeFirmCode),
          contentType: contentType,
          receiveTimeout: receiveTimeout,
        ),
      );
    }

    final usingRealSession = Session.token != null && Session.token!.isNotEmpty;
    var token = usingRealSession ? Session.token! : await _getServiceAccountToken();

    Future<Response<T>> attempt(String tok) => dio.request<T>(
          path,
          data: data,
          queryParameters: queryParameters,
          options: Options(
            method: method,
            headers: _headers(tok, includeFirmCode),
            contentType: contentType,
            receiveTimeout: receiveTimeout,
          ),
        );

    var res = await attempt(token);
    if (res.statusCode == 401) {
      if (usingRealSession) {
        // Gerçek kullanıcı JWT'si reddedildi — SESSİZCE paylaşılan
        // servis-hesabına DÜŞÜLMEZ (bu, kullanıcının kimliği kendi
        // bilgisi olmadan değişmesi demek olurdu). Oturum temizlenir,
        // çağıran taraf giriş ekranına yönlendirmek üzere yakalar.
        Session.clear();
        throw const SessionExpiredException();
      }
      // Servis-hesabı token'ı süresi dolmuş olabilir — bir kez yenileyip tekrar dene.
      token = await _getServiceAccountToken(forceRefresh: true);
      res = await attempt(token);
    }
    return res;
  }

  Future<Response<T>> get<T>(String path,
          {Map<String, dynamic>? queryParameters, bool includeFirmCode = true, bool requiresAuth = true}) =>
      _request<T>(path, 'GET', queryParameters: queryParameters, includeFirmCode: includeFirmCode, requiresAuth: requiresAuth);

  Future<Response<T>> post<T>(String path,
          {dynamic data, Map<String, dynamic>? queryParameters, bool includeFirmCode = true, bool requiresAuth = true, Duration? receiveTimeout}) =>
      _request<T>(path, 'POST', data: data, queryParameters: queryParameters, includeFirmCode: includeFirmCode, requiresAuth: requiresAuth, receiveTimeout: receiveTimeout);

  /// EKLENDİ (07.07.2026) — native bildirim sistemi PUT kullanıyor
  /// (/api/Notifications/{id}/read, /api/NotificationSettings/{type} vb.).
  Future<Response<T>> put<T>(String path,
          {dynamic data, Map<String, dynamic>? queryParameters, bool includeFirmCode = true}) =>
      _request<T>(path, 'PUT', data: data, queryParameters: queryParameters, includeFirmCode: includeFirmCode);
}
