import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:discord_storage/services/logger_service.dart';
import 'dart:convert';

class FileDownloader {
  static const int _maxAttempts = 4;

  /// Bu süre boyunca hiç veri gelmezse bağlantı kopmuş sayılır.
  static const Duration _timeout = Duration(seconds: 30);

  /// İlk tekrar denemeden önceki bekleme; her denemede iki katına çıkar.
  final Duration retryDelay;

  FileDownloader({this.retryDelay = const Duration(seconds: 1)});

  /// [url] adresini [filePath] dosyasına indirir ve bayt sayısını döndürür. Ağ ve
  /// sunucu hatalarında tekrar dener; indiremezse -1 döndürür.
  Future<int> fileDownload(String url, String filePath) async {
    Logger.info('Downloading file: $url');
    final file = File(filePath);
    for (int attempt = 1; ; attempt++) {
      bool retryable = true;
      final client = http.Client();
      try {
        final response = await client.send(http.Request('GET', Uri.parse(url))).timeout(_timeout);
        final status = response.statusCode;
        if (status == 200) {
          await response.stream.timeout(_timeout).pipe(file.openWrite());
          final size = await file.length();
          Logger.info('File downloaded successfully: $filePath ($size bytes)');
          return size;
        }
        Logger.error('Download failed, status code: $status');
        retryable = status == 429 || status >= 500;
      } catch (e) {
        Logger.error('Error downloading file: $e');
      } finally {
        client.close();
      }
      if (!retryable || attempt == _maxAttempts) return -1;
      await Future.delayed(retryDelay * (1 << (attempt - 1)));
    }
  }

  /// Paylaşımın link listesini geçici bir klasöre indirir; klasörü silmek
  /// çağırana aittir. Alınamazsa null döner.
  Future<File?> sharedFileDownload(String messageId) async {
    final String baseUrl =
        'https://discordstorage-share.vercel.app/api/download/';

    final url = Uri.parse('$baseUrl$messageId');

    try {
      final response = await http.get(url);
      if (response.statusCode != 200) {
        Logger.error('HTTP error: ${response.statusCode}');
        return null;
      }

      final data = jsonDecode(response.body);
      if (data['error'] != null) {
        Logger.error('API error: ${data['error']}');
        return null;
      }

      final content = data['content'] as String;
      final lines =
          content
              .split('\n')
              .map((line) => line.trim())
              .where((line) => line.isNotEmpty)
              .toList();

      final directory = await Directory.systemTemp.createTemp('discordstorage_');
      return await File('${directory.path}/links.bin').writeAsString(lines.join('\n'));
    } catch (e, stack) {
      Logger.error('File download error: $e\n$stack');
      return null;
    }
  }
}
