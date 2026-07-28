// lib/core/sm_mobile_client.dart
//
// SM Mobile API'ye (Genius3/Gigasoft ERP REST API) tek bağlantı noktası.
//
// Kimlik doğrulama kullanıcı bazlı bir JWT ile yapılır: POST /api/Login →
// { ...kullanıcı bilgisi..., token }. Kullanıcı giriş yaptığında bu JWT
// Session.token'a yazılır ve sonraki tüm istekler onu kullanır.
//
// GET /api/Login/token?code={kod} (paylaşılan servis-hesabı akışı) sadece
// kullanıcı henüz giriş yapmamışken bir yedek olarak kalır; normal akışta
// tetiklenmez.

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
      // X-UserCode, sunucunun rol/izin çözümlemesini kendi tarafında
      // yapabilmesi için gönderilir — istemcinin bildirdiği role/tip
      // bilgisine güvenilmez.
      if (Session.userCode != '0') h['X-UserCode'] = Session.userCode;
    }
    return h;
  }

  // get/post/put ortak bir _request'i çağırır — "dene → 401 ise token
  // yenile → tekrar dene" mantığı tek yerde tanımlı.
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

    // requiresAuth:false ile çağrılan istekler (yalnızca /api/Login) hiçbir
    // ön-adım beklemeden, Authorization header'ı olmadan gönderilir — giriş
    // kendi kimlik bilgileriyle doğrulanır, önceden bir token'a ihtiyaç yoktur.
    //
    // Content-Type gövdesi olan isteklerde açıkça 'application/json' olarak
    // belirtilir; aksi halde sunucu JSON gövdeyi ayrıştıramayabilir.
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
        // Gerçek kullanıcı JWT'si reddedildi — önce sunucunun
        // /api/Login/RefreshAccessToken uç noktasıyla YENİDEN giriş
        // istemeden tazelemeyi dene. Başarısız olursa (refresh token da
        // geçersizse) oturum temizlenir, çağıran taraf giriş ekranına
        // yönlendirmek üzere SessionExpiredException'ı yakalar.
        final refreshed = await _tryRefreshUserToken();
        if (refreshed != null) {
          res = await attempt(refreshed);
          if (res.statusCode != 401) return res;
        }
        Session.clear();
        throw const SessionExpiredException();
      }
      // Servis-hesabı token'ı süresi dolmuş olabilir — bir kez yenileyip tekrar dene.
      token = await _getServiceAccountToken(forceRefresh: true);
      res = await attempt(token);
    }
    return res;
  }

  /// POST /api/Login/RefreshAccessToken — mevcut (süresi dolmuş/dolmak
  /// üzere olan) JWT'yi, kullanıcıya yeniden şifre sordurmadan yeni bir
  /// 31 günlük JWT ile değiştirir. Başarısız olursa null döner; çağıran
  /// taraf normal 401/SessionExpired akışına düşer.
  Future<String?> _tryRefreshUserToken() async {
    final current = Session.token;
    if (current == null || current.isEmpty) return null;
    try {
      final dio = _buildDio();
      final res = await dio.post(
        '/api/Login/RefreshAccessToken',
        data: {'accessToken': current},
        options: Options(contentType: Headers.jsonContentType),
      );
      if (res.statusCode != 200 || res.data is! Map) return null;
      final newToken = (res.data as Map)['token']?.toString();
      if (newToken == null || newToken.isEmpty) return null;
      Session.token = newToken;
      return newToken;
    } catch (_) {
      return null;
    }
  }

  Future<Response<T>> get<T>(String path,
          {Map<String, dynamic>? queryParameters, bool includeFirmCode = true, bool requiresAuth = true}) =>
      _request<T>(path, 'GET', queryParameters: queryParameters, includeFirmCode: includeFirmCode, requiresAuth: requiresAuth);

  Future<Response<T>> post<T>(String path,
          {dynamic data, Map<String, dynamic>? queryParameters, bool includeFirmCode = true, bool requiresAuth = true, Duration? receiveTimeout}) =>
      _request<T>(path, 'POST', data: data, queryParameters: queryParameters, includeFirmCode: includeFirmCode, requiresAuth: requiresAuth, receiveTimeout: receiveTimeout);

  /// PUT — bildirim okundu işaretleme, ayar güncelleme gibi uçlar için
  /// (/api/Notifications/{id}/read, /api/NotificationSettings/{type} vb.).
  Future<Response<T>> put<T>(String path,
          {dynamic data, Map<String, dynamic>? queryParameters, bool includeFirmCode = true}) =>
      _request<T>(path, 'PUT', data: data, queryParameters: queryParameters, includeFirmCode: includeFirmCode);
}
