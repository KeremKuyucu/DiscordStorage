import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Açılış ve hata kayıtlarını kuyucu.dev'e gönderir.
///
/// Bu dosya GeoGame, Okey Defteri, DiscordStorage ve Kese'de birebir aynıdır:
/// değiştirince diğerlerine de kopyala. Uygulamaya özel her şey [configure]
/// ile verilir.
///
/// Sıra: [configure], [captureErrors], ayarlar okununca [start], oturum
/// bilgisi hazır olunca [appOpened].
class TelemetryService {
  TelemetryService._();

  static const String _uidKey = 'app_unique_id';
  static const String _logApiUrl = 'https://kuyucu.dev/api/logs';
  static const String _errorLogApiUrl = 'https://kuyucu.dev/api/error-logs';
  static const Duration _requestTimeout = Duration(seconds: 5);

  /// Bir açılışta gönderilen farklı hata sayısının sınırı.
  static const int _maxErrors = 20;

  static http.Client _client = http.Client();
  static String? _app;
  static bool Function() _isEnabled = () => false;
  static String? Function()? _userId;
  static bool _sendErrorText = true;

  static bool _started = false;
  static bool _openedSent = false;
  static String? _temporaryUid;
  static final Set<String> _seenErrors = {};
  static final List<Future<void> Function()> _earlyErrors = [];

  /// [isEnabled] kullanıcının gönderim ayarını, [userId] oturum kimliğini
  /// okur; kimlik yoksa cihazda üretilen rastgele kimlik kullanılır.
  ///
  /// Hata mesajında kişisel bilgi çıkabilecek uygulamalar [sendErrorText]'i
  /// kapatır: mesajın yerine yalnızca hatanın türü gönderilir.
  static void configure({
    required String app,
    required bool Function() isEnabled,
    String? Function()? userId,
    bool sendErrorText = true,
    http.Client? client,
  }) {
    _app = app;
    _isEnabled = isEnabled;
    _userId = userId;
    _sendErrorText = sendErrorText;
    if (client != null) _client = client;
    _started = false;
    _openedSent = false;
    _temporaryUid = null;
    _seenErrors.clear();
    _earlyErrors.clear();
  }

  /// Yakalanmayan Flutter ve platform hatalarını dinler.
  static void captureErrors() {
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      // Yüklenemeyen resim gibi, Flutter'ın önemsiz saydığı hatalar.
      if (details.silent) return;
      sendError(
        event: 'flutter_uncaught_error',
        error: details.exception,
        stackTrace: details.stack,
        metadata: {
          'library': details.library,
          if (_sendErrorText && details.context != null)
            'context': details.context.toString(),
        },
      );
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      debugPrint('$error\n$stack');
      sendError(
        event: 'platform_uncaught_error',
        error: error,
        stackTrace: stack,
      );
      return true;
    };
  }

  /// Ayarlar okununca çağrılır. Daha önce oluşan hatalar bekletilir ve
  /// gönderim açıksa şimdi gönderilir; kapalıysa silinir.
  static void start() {
    _started = true;
    final early = [..._earlyErrors];
    _earlyErrors.clear();
    for (final send in early) {
      unawaited(send());
    }
  }

  /// Uygulamanın açıldığını bir açılışta bir kez bildirir. Açılışı
  /// bekletmemek için `await` edilmez.
  static Future<void> appOpened() async {
    if (_openedSent || !_canSend) return;
    _openedSent = true;
    await sendEvent('app_opened');
  }

  static Future<void> sendEvent(
    String event, {
    Map<String, dynamic>? metadata,
  }) async {
    if (!_canSend) return;
    await _post(_logApiUrl, event, {'metadata': metadata ?? {}});
  }

  /// Aynı hatayı bir açılışta yalnızca bir kez gönderir. [metadata] olduğu
  /// gibi gider; içine kişisel bilgi konmamalıdır.
  static Future<void> sendError({
    required String event,
    required Object error,
    StackTrace? stackTrace,
    Map<String, dynamic>? metadata,
  }) async {
    if (_app == null) return;
    if (!_started) {
      if (_earlyErrors.length < _maxErrors) {
        _earlyErrors.add(
          () => sendError(
            event: event,
            error: error,
            stackTrace: stackTrace,
            metadata: metadata,
          ),
        );
      }
      return;
    }
    if (!_canSend || _seenErrors.length >= _maxErrors) return;

    final type = error.runtimeType.toString();
    final text = _sendErrorText ? error.toString().trim() : '';
    if (!_seenErrors.add('$event|$type|${stackTrace ?? text}')) return;

    await _post(_errorLogApiUrl, event, {
      'message': text.isEmpty ? type : _truncate(text, 3000),
      if (stackTrace != null)
        'stackTrace': _truncate(stackTrace.toString(), 5000),
      'metadata': {...?metadata, 'error_type': type},
    });
  }

  static Future<String> getEffectiveUid() async {
    try {
      final userId = _userId?.call()?.trim();
      if (userId != null && userId.isNotEmpty) return userId;
    } catch (e) {
      debugPrint('Telemetri: oturum kimliği okunamadı: $e');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_uidKey);
      if (saved != null && saved.isNotEmpty) return saved;
      final created = const Uuid().v4();
      await prefs.setString(_uidKey, created);
      return created;
    } catch (e) {
      debugPrint('Telemetri: cihaz kimliği okunamadı: $e');
      return _temporaryUid ??= const Uuid().v4();
    }
  }

  /// Okunamazsa boş döner.
  static Future<String> getAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.buildNumber.isNotEmpty
          ? '${info.version}+${info.buildNumber}'
          : info.version;
    } catch (e) {
      debugPrint('Telemetri: sürüm okunamadı: $e');
      return '';
    }
  }

  static String get platformName {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      TargetPlatform.windows => 'windows',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.linux => 'linux',
      TargetPlatform.fuchsia => 'fuchsia',
    };
  }

  static bool get _canSend => _app != null && _started && _isEnabled();

  /// Gönderilemeyen kayıt atılır; buradan hiçbir zaman hata çıkmaz.
  static Future<void> _post(
    String url,
    String event,
    Map<String, dynamic> body,
  ) async {
    try {
      final response = await _client
          .post(
            Uri.parse(url),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'uid': await getEffectiveUid(),
              'app': _app,
              'app_version': await getAppVersion(),
              'is_debug': kDebugMode,
              'event': event,
              'platform': platformName,
              ...body,
            }),
          )
          .timeout(_requestTimeout);
      if (response.statusCode != 200 && response.statusCode != 201) {
        debugPrint('Telemetri gönderilemedi ($event): ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('Telemetri gönderilemedi ($event): $e');
    }
  }

  static String _truncate(String text, int maxLength) =>
      text.length <= maxLength
      ? text
      : '${text.substring(0, maxLength)}\n...[truncated]';
}
