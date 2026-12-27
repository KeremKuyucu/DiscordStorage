import 'dart:convert';
import 'dart:io';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/download_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/storage_channels.dart';

typedef UploadedFile = ({String id, String channelId, String name, int? size});

/// Dosya ağacındaki bir dosyanın Discord'daki karşılığıyla ilgili işlemler.
///
/// Yeni dosyalar ortak yükleme kanalındadır: `channelId` kanalı, `id` ise tek
/// mesaja sığan dosyada dosyanın kendi mesajını, bölünen dosyada parçaların
/// listesini taşıyan manifest mesajını gösterir.
/// Eski dosyaların (v0.5.0 ve öncesi) kendi kanalı vardır: `channelId` yoktur,
/// `id` o kanalı gösterir ve kanalın son mesajı manifesti işaret eder.
class StoredFileService {
  final DiscordClient client;
  final FileDownloader _downloader = FileDownloader();

  StoredFileService([DiscordClient? client]) : client = client ?? DiscordClient();

  /// Tek mesajla yüklenen dosyanın metni. Dosya ağacı kaybolursa dosyalar bu
  /// metinlerle bulunur.
  static String singleFileContent(String fileName, int size, String sha256) =>
      jsonEncode({'type': 'file', 'fileName': fileName, 'size': size, 'sha256': sha256});

  /// Bölünen dosyanın manifest mesajının metni.
  static String manifestContent(String fileName, int size) =>
      jsonEncode({'type': 'manifest', 'fileName': fileName, 'size': size});

  /// Manifesti geçici bir dosyaya indirir; dosyayı silmek çağırana aittir. Tek
  /// mesajlık dosyanın manifesti yoktur, aynı biçimde burada oluşturulur.
  Future<File> downloadManifest(Map<String, dynamic> file) async {
    String? channelId = file['channelId'];
    String messageId = file['id'];
    if (channelId == null) {
      final List<dynamic> messages = await client.request(
        'GET',
        '/channels/${file['id']}/messages?limit=1',
      );
      final pointer = messages.isEmpty ? null : jsonDecode(messages.first['content']);
      if (pointer == null) throw DiscordException('File channel is empty.');
      channelId = pointer['channelId'] as String;
      messageId = pointer['messageId'] as String;
    }

    final message = await client.request('GET', '/channels/$channelId/messages/$messageId');
    final List<dynamic> attachments = message['attachments'];
    if (attachments.isEmpty) throw DiscordException('Manifest has no attachment.');

    final directory = await Directory.systemTemp.createTemp('discordstorage_');
    final manifest = File('${directory.path}/manifest.txt');
    final content = _contentOf(message);
    if (content?['type'] == 'file') {
      final part = jsonEncode({'partNo': 1, 'channelId': channelId, 'messageId': messageId});
      return manifest.writeAsString(
        '1\n${content!['fileName']}\n${content['sha256']}\n$channelId\n$part\n',
      );
    }
    if (await _downloader.fileDownload(attachments.first['url'], manifest.path) < 0) {
      await directory.delete(recursive: true);
      throw DiscordException('Manifest could not be downloaded.');
    }
    return manifest;
  }

  /// Manifesti indirip [action] ile kullanır, ardından geçici dosyayı siler.
  Future<T> withManifest<T>(
    Map<String, dynamic> file,
    Future<T> Function(File manifest) action,
  ) async {
    final manifest = await downloadManifest(file);
    try {
      return await action(manifest);
    } finally {
      await manifest.parent.delete(recursive: true);
    }
  }

  /// Dosyayı Discord'dan kalıcı olarak siler. Ortak kanalda yalnızca bu dosyanın
  /// mesajları silinir. Yarıda kalırsa tekrar çağrılabilir: manifest en son silinir.
  Future<void> delete(Map<String, dynamic> file) async {
    final String? channelId = file['channelId'];
    if (channelId == null) {
      await _deleteIfExists('/channels/${file['id']}');
      return;
    }

    try {
      await withManifest(file, (manifest) async {
        final lines = await manifest.readAsLines();
        for (final line in lines.skip(4)) {
          final part = jsonDecode(line);
          await _deleteIfExists('/channels/${part['channelId']}/messages/${part['messageId']}');
        }
      });
    } on DiscordException catch (e) {
      // Manifest zaten silinmiş: geriye silinecek bir şey kalmamış.
      if (e.statusCode == 404) return;
      rethrow;
    }
    await _deleteIfExists('/channels/$channelId/messages/${file['id']}');
  }

  /// Yeni adı Discord'a da yazar ki dosya, ağaç kaybolursa bu adla bulunsun.
  /// Başarısız olursa yalnızca günlüğe yazılır; asıl ad dosya ağacındadır.
  Future<void> rename(Map<String, dynamic> file, String newName) async {
    try {
      final String? channelId = file['channelId'];
      if (channelId == null) {
        await client.request('PATCH', '/channels/${file['id']}', json: {'name': newName});
      } else {
        final path = '/channels/$channelId/messages/${file['id']}';
        final message = await client.request('GET', path);
        await client.request(
          'PATCH',
          path,
          json: {
            'content': jsonEncode({...?_contentOf(message), 'fileName': newName}),
            // Discord, düzenlemede listelenmeyen ekleri silebilir.
            'attachments': [
              for (final attachment in message['attachments']) {'id': attachment['id']},
            ],
          },
        );
      }
    } on DiscordException catch (e) {
      Logger.error('Name could not be updated on Discord: $e');
    }
  }

  /// Ortak kanaldaki bütün dosyaları, en eskisi önce olacak şekilde listeler.
  Future<List<UploadedFile>> listUploadedFiles() async {
    final channelIds = await StorageChannels(client).find(
      StorageChannels.uploadName,
      SettingsService.guildId,
      SettingsService.categoryId,
    );
    final files = <UploadedFile>[];
    for (final channelId in channelIds) {
      String before = '';
      while (true) {
        final List<dynamic> messages = await client.request(
          'GET',
          '/channels/$channelId/messages?limit=100$before',
        );
        if (messages.isEmpty) break;
        for (final message in messages) {
          final content = _contentOf(message);
          final String? name = content?['fileName'];
          if (name == null) continue;
          files.add((
            id: message['id'] as String,
            channelId: channelId,
            name: name,
            size: content!['size'] as int?,
          ));
        }
        before = '&before=${messages.last['id']}';
      }
    }
    return files.reversed.toList();
  }

  /// Uygulamanın mesaja yazdığı bilgiler; dosya parçasında veya elle yazılmış
  /// bir mesajda null.
  Map<String, dynamic>? _contentOf(dynamic message) {
    try {
      final content = jsonDecode(message['content']);
      return const ['file', 'manifest'].contains(content['type']) ? content : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteIfExists(String path) async {
    try {
      await client.request('DELETE', path);
    } on DiscordException catch (e) {
      if (e.statusCode != 404) rethrow;
    }
  }
}
