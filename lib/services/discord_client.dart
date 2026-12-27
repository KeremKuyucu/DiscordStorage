import 'dart:convert';
import 'dart:math';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:http/http.dart' as http;

/// Discord isteği, tekrar denemelere rağmen tamamlanamadı.
class DiscordException implements Exception {
  final String message;

  /// Discord'un yanıt kodu; sunucuya hiç ulaşılamadıysa null.
  final int? statusCode;

  /// Discord'un JSON yanıtındaki hata kodu.
  final int? code;

  DiscordException(this.message, {this.statusCode, this.code});

  /// Dosya, sunucunun yükleme sınırından büyük.
  bool get isFileTooLarge => statusCode == 413 || code == 40005 || code == 50045;

  @override
  String toString() => message;
}

typedef SentMessage = ({String channelId, String messageId});

/// Bot olarak Discord'a istek gönderir; hız sınırı (429), sunucu ve ağ
/// hatalarında tekrar dener. Başarısız olan her istek [DiscordException] fırlatır.
class DiscordClient {
  static const String _baseUrl = 'https://discord.com/api/v10';
  static const int _maxAttempts = 5;
  static const Duration _maxRateLimitWait = Duration(minutes: 2);

  final String? _token;

  /// İlk tekrar denemeden önceki bekleme; her denemede iki katına çıkar.
  final Duration retryDelay;

  /// [token] verilmezse ayarlardaki token kullanılır.
  DiscordClient({String? token, this.retryDelay = const Duration(seconds: 1)})
    : _token = token;

  /// JSON isteği gönderir ve çözülmüş yanıtı döndürür.
  Future<dynamic> request(String method, String path, {Map<String, dynamic>? json}) {
    return _send(path, (uri) async {
      final request = http.Request(method, uri);
      if (json != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(json);
      }
      return request;
    });
  }

  /// Dosyayı kanala yükler ve oluşan mesajın kimliklerini döndürür. [fileName]
  /// verilmezse dosya Discord'da kendi adıyla görünür.
  Future<SentMessage> sendFile(
    String channelId,
    String filePath, {
    String content = '',
    String? fileName,
  }) async {
    Logger.info('Uploading file: $filePath');
    final message = await _sendAttachment(
      channelId,
      content,
      () => http.MultipartFile.fromPath('files[0]', filePath, filename: fileName),
    );
    Logger.info('File uploaded successfully: $filePath');
    return message;
  }

  /// [text] metnini [fileName] adlı dosya olarak yükler.
  Future<SentMessage> sendText(
    String channelId,
    String fileName,
    String text, {
    String content = '',
  }) {
    return _sendAttachment(
      channelId,
      content,
      () async => http.MultipartFile.fromString('files[0]', text, filename: fileName),
    );
  }

  Future<SentMessage> _sendAttachment(
    String channelId,
    String content,
    Future<http.MultipartFile> Function() open,
  ) async {
    final message = await _send('/channels/$channelId/messages', (uri) async {
      return http.MultipartRequest('POST', uri)
        ..fields['content'] = content
        ..files.add(await open());
    });
    return (
      channelId: message['channel_id'] as String,
      messageId: message['id'] as String,
    );
  }

  Future<dynamic> _send(
    String path,
    Future<http.BaseRequest> Function(Uri uri) buildRequest,
  ) async {
    final uri = Uri.parse('$_baseUrl$path');

    for (int attempt = 1; ; attempt++) {
      Duration delay = retryDelay * pow(2, attempt - 1);
      String reason;
      int? status;
      int? code;
      try {
        final request = await buildRequest(uri);
        request.headers['Authorization'] = 'Bot ${_token ?? SettingsService.token}';
        final response = await http.Response.fromStream(await request.send());
        final body = utf8.decode(response.bodyBytes, allowMalformed: true);
        status = response.statusCode;
        if (status >= 200 && status < 300) {
          return body.isEmpty ? null : jsonDecode(body);
        }
        reason = '${request.method} $path -> HTTP $status: $body';
        if (status == 429) delay = _retryAfter(body, response.headers) ?? delay;
        code = _errorCode(body);
      } catch (e) {
        reason = '$path: $e';
      }

      final retryable = status == null || status == 429 || status >= 500;
      if (!retryable || attempt == _maxAttempts || delay > _maxRateLimitWait) {
        throw DiscordException(reason, statusCode: status, code: code);
      }
      Logger.warning(
        'Discord request failed ($attempt/$_maxAttempts), retrying in ${delay.inMilliseconds} ms. $reason',
      );
      await Future.delayed(delay);
    }
  }

  int? _errorCode(String body) {
    try {
      return jsonDecode(body)['code'] as int?;
    } catch (_) {
      return null; // Gövde JSON olmayabilir
    }
  }

  Duration? _retryAfter(String body, Map<String, String> headers) {
    num? seconds;
    try {
      seconds = jsonDecode(body)['retry_after'] as num?;
    } catch (_) {
      // Gövde JSON olmayabilir (ör. Cloudflare sayfası); başlığa bakılır.
    }
    seconds ??= num.tryParse(headers['retry-after'] ?? '');
    return seconds == null ? null : Duration(milliseconds: (seconds * 1000).ceil());
  }
}
