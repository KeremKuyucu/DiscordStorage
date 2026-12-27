import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/discord_service.dart';
import 'package:discord_storage/services/file_merger.dart';
import 'package:discord_storage/services/file_spliter.dart';
import 'package:discord_storage/services/link_generator.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/path_service.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'support/fake_discord.dart';

class _TestPaths extends PathHelper {
  final String downloads;
  _TestPaths(this.downloads);

  @override
  Future<String> getDownloadsDirectoryPath() async => downloads;
}

void main() {
  late FakeDiscord discord;
  late Directory dir;
  final client = DiscordClient(retryDelay: Duration.zero);
  final service = StoredFileService(client);

  setUpAll(() {
    Logger.disableFileOutput();
    PathProviderWindows.registerWith();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    discord = FakeDiscord()..connectSettings();
    dir = Directory.systemTemp.createTempSync('ds_stored_test_');
    Directory('${dir.path}/Downloads').createSync();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// Dosyayı yükler ve ağaçtaki düğümünü döndürür.
  Future<Map<String, dynamic>> upload(String name, String text) async {
    final file = File('${dir.path}/$name')..writeAsStringSync(text);
    final error = await discord.run(
      () => (Filespliter(client)..partSize = 10).splitFileAndUpload(
        file.path,
      ),
    );
    expect(error, isNull);
    return discord.savedTree!['children'][name];
  }

  Future<String> download(Map<String, dynamic> file, String name, {String? saveAs}) async {
    final path = await discord.run(
      () => service.withManifest(
        file,
        (manifest) => FileMerger(
          pathHelper: _TestPaths('${dir.path}/Downloads'),
          workDirectory: Directory('${dir.path}/work'),
        ).mergeFiles(manifest.path, false, saveAs: saveAs),
      ),
    );
    expect(p.basename(path!), saveAs ?? name);
    return File(path).readAsStringSync();
  }

  Map<String, dynamic> legacy(String name, String text) {
    final bytes = utf8.encode(text);
    final id = discord.addLegacyFile(name, bytes, '${sha256.convert(bytes)}');
    return {'type': 'file', 'id': id, 'name': name};
  }

  test('ortak kanaldaki ve eski düzendeki dosyalar indirilir', () async {
    final first = await upload('çığ.txt', 'birinci dosyanın içeriği');
    final second = await upload('b.txt', 'kısa');
    final old = legacy('old.txt', 'eski dosya');

    expect(await download(first, 'çığ.txt'), 'birinci dosyanın içeriği');
    expect(await download(second, 'b.txt'), 'kısa');
    expect(await download(old, 'old.txt'), 'eski dosya');
    expect(await download(old, 'old.txt', saveAs: 'yeni ad.txt'), 'eski dosya');
  });

  test('silme yalnızca o dosyanın mesajlarını siler', () async {
    final first = await upload('a.txt', 'birinci dosyanın içeriği');
    final before = [...discord.uploads];
    final second = await upload('b.txt', 'ikinci dosyanın içeriği');

    await discord.run(() => service.delete(second));
    expect(discord.uploads, before);
    expect(discord.channelIds(StorageChannels.uploadName), hasLength(1));
    expect(await download(first, 'a.txt'), 'birinci dosyanın içeriği');

    // Zaten silinmiş dosya hata vermez
    await discord.run(() => service.delete(second));
  });

  test('tek mesajlık dosya silinir ve adı değişince içeriği korunur', () async {
    final file = await upload('a.txt', 'kısa');
    await discord.run(() => service.rename(file, 'b.txt'));
    expect(await download(file, 'b.txt'), 'kısa');

    await discord.run(() => service.delete(file));
    expect(discord.uploads, isEmpty);
    await discord.run(() => service.delete(file));
  });

  test('yarıda kesilen silme tekrarlanabilir', () async {
    final file = await upload('a.txt', 'birinci dosyanın içeriği');
    final channel = discord.channelIds(StorageChannels.uploadName).single;
    discord.messages[channel]!.removeAt(0);
    await discord.run(() => service.delete(file));
    expect(discord.uploads, isEmpty);
  });

  test('eski dosya silinince yalnızca kendi kanalı silinir', () async {
    await upload('a.txt', 'a');
    final old = legacy('old.txt', 'eski');
    final count = discord.channels.length;
    await discord.run(() => service.delete(old));
    expect(discord.channels.containsKey(old['id']), isFalse);
    expect(discord.channels, hasLength(count - 1));
  });

  test('resim yüklendiği gibi iner', () async {
    for (final (name, text) in [('foto.jpg', 'resim'), ('Ekran.PNG', 'parçalara bölünen resim')]) {
      final file = await upload(name, text);
      expect(await download(file, name), text);
    }
  });

  test('paylaşım bütün parçaların linkini içerir', () async {
    final file = await upload('a.txt', 'birinci dosyanın içeriği');
    final url = await discord.run(
      () => service.withManifest(
        file,
        (manifest) => LinkGenerator().generateShareLinkFromFile(manifest.path),
      ),
    );
    expect(url, 'https://discordstorage-share.vercel.app/9001');
    final lines = const LineSplitter().convert(discord.shared.single);
    expect(lines.take(2), ['3', 'a.txt']);
    final parts = lines.skip(3).map(jsonDecode).toList();
    expect(parts.map((part) => part['partNo']), [1, 2, 3]);
    expect(parts.map((part) => part['partUrl']), everyElement(startsWith('https://cdn.test/')));
  });

  test('bir parçanın linki alınamazsa paylaşım oluşmaz', () async {
    final file = await upload('a.txt', 'birinci dosyanın içeriği');
    final channel = discord.channelIds(StorageChannels.uploadName).single;
    final part = discord.messages[channel]!.firstWhere((m) => m.content == 'File Part: 2');
    Future<String?> share() => discord.run(
      () => service.withManifest(
        file,
        (manifest) => LinkGenerator().generateShareLinkFromFile(manifest.path),
      ),
    );

    discord.unreadable.add(part.id);
    expect(await share(), isNull);
    expect(discord.shared, isEmpty);

    discord.unreadable.clear();
    expect(await share(), isNotNull);
  });

  test('dosyalar ağaç olmadan yeni adlarıyla bulunur', () async {
    final first = await upload('a.txt', 'a' * 25);
    await upload('b.txt', 'b');
    final old = legacy('old.txt', 'eski');
    // Birden fazla sayfa gerektirecek kadar mesaj
    final channel = discord.channelIds(StorageChannels.uploadName).single;
    for (int i = 0; i < 230; i++) {
      discord.addMessage(channel, 'File Part: $i', file: [1]);
    }
    await upload('c.txt', 'c');
    await discord.run(() => service.rename(first, 'yeni ad.txt'));

    final files = await discord.run(service.listUploadedFiles);
    expect(files.map((file) => file.name), ['yeni ad.txt', 'b.txt', 'c.txt']);
    expect(files.first.id, first['id']);
    expect(files.map((file) => file.size), [25, 1, 1]);
    expect(await download(first, 'a.txt'), 'a' * 25);

    final channels = await discord.run(DiscordService().getChannelsInCategory);
    expect(channels.map((channel) => channel['id']), [old['id']]);
  });
}
