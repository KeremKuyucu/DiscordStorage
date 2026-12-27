import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/file_spliter.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/preview_service.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'support/fake_discord.dart';

void main() {
  late FakeDiscord discord;
  late Directory dir;
  late Directory cache;
  final client = DiscordClient(retryDelay: Duration.zero);

  setUpAll(() {
    Logger.disableFileOutput();
    PathProviderWindows.registerWith();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    discord = FakeDiscord()..connectSettings();
    dir = Directory.systemTemp.createTempSync('ds_preview_test_');
    cache = Directory('${dir.path}/previews');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  PreviewService service({int maxCacheBytes = 1000}) => PreviewService(
    directory: cache,
    storedFiles: StoredFileService(client),
    maxCacheBytes: maxCacheBytes,
  );

  Future<Map<String, dynamic>> upload(String name, String text) async {
    final file = File('${dir.path}/$name')..writeAsStringSync(text);
    await discord.run(
      () => (Filespliter(client)..partSize = 10).splitFileAndUpload(
        file.path,
      ),
    );
    return discord.savedTree!['children'][name];
  }

  Map<String, dynamic> legacy(String name, String text, {String? hash}) {
    final bytes = utf8.encode(text);
    final id = discord.addLegacyFile(name, bytes, hash ?? '${sha256.convert(bytes)}');
    return {'type': 'file', 'id': id, 'name': name};
  }

  List<String> cachedNames() => [
    for (final entity in cache.listSync()) p.basename(entity.path),
  ];

  test('ikinci açılışta Discord\'dan istenmez', () async {
    for (final node in [
      await upload('tek.txt', 'kısa'),
      await upload('parçalı.txt', 'on bayttan uzun içerik'),
      legacy('eski.txt', 'eski dosya'),
    ]) {
      final first = await discord.run(() => service().load(node, PreviewKind.text));
      final text = first.readAsStringSync();
      expect(text, anyOf('kısa', 'on bayttan uzun içerik', 'eski dosya'));

      final before = discord.requests;
      final second = await discord.run(() => service().load(node, PreviewKind.text));
      expect(second.readAsStringSync(), text);
      expect(discord.requests, before);
    }
    expect(cachedNames(), hasLength(3)); // Geçici klasör kalmaz
  });

  test('aynı dosya aynı anda iki kez indirilmez', () async {
    final node = await upload('a.txt', 'kısa');
    final previews = service();
    final before = discord.requests;
    await discord.run(
      () => Future.wait([
        previews.load(node, PreviewKind.text),
        previews.load(node, PreviewKind.text),
      ]),
    );
    expect(discord.requests - before, 3); // mesaj, güncel adres ve dosya
  });

  test('bozuk veya silinmiş dosya önbelleğe girmez, sonra yeniden denenebilir', () async {
    final previews = service();
    final broken = legacy('bozuk.txt', 'içerik', hash: 'yanlış');
    await expectLater(
      discord.run(() => previews.load(broken, PreviewKind.text)),
      throwsA(isA<DiscordException>()),
    );
    expect(cachedNames(), isEmpty);

    final node = await upload('a.txt', 'kısa');
    final messages = discord.messages[node['channelId']]!;
    final message = messages.removeLast();
    await expectLater(
      discord.run(() => previews.load(node, PreviewKind.text)),
      throwsA(isA<DiscordException>()),
    );
    messages.add(message);
    final file = await discord.run(() => previews.load(node, PreviewKind.text));
    expect(file.readAsStringSync(), 'kısa');
  });

  test('sınır aşılınca en uzun süredir açılmayan dosya silinir', () async {
    final previews = service(maxCacheBytes: 10);
    final nodes = [for (final name in ['a', 'b', 'c']) await upload('$name.txt', name * 4)];
    Future<File> open(int index) =>
        discord.run(() => previews.load(nodes[index], PreviewKind.text));

    final hourAgo = DateTime.now().subtract(const Duration(hours: 1));
    (await open(0)).setLastModifiedSync(hourAgo);
    (await open(1)).setLastModifiedSync(hourAgo.add(const Duration(minutes: 1)));
    await open(0); // Yeniden açılan dosya en yeni olur.
    await open(2);
    expect(cachedNames(), unorderedEquals([nodes[0]['id'], nodes[2]['id']]));
    expect(previews.cacheBytes.value, 8);

    await previews.remove(nodes[0]['id']);
    expect(previews.cacheBytes.value, 4);
    await previews.clear();
    expect(previews.cacheBytes.value, 0);
    expect(cachedNames(), isEmpty);
  });

  test('boyutu bilinmeyen büyük dosya indirilmeden reddedilir', () async {
    final channel = discord.addChannel('1', 'eski');
    final manifest = discord.addMessage(channel, '', file: utf8.encode('2\nbüyük.log\nhash\nx\n'));
    discord.addMessage(channel, jsonEncode({'channelId': channel, 'messageId': manifest}));
    final node = {'type': 'file', 'id': channel};
    await expectLater(
      discord.run(() => service().load(node, PreviewKind.text)),
      throwsA(isA<PreviewTooLargeException>()),
    );
  });

  test('önizleme türü ada ve boyuta göre belirlenir', () {
    expect(PreviewKind.of('Foto.JPG', 1000), PreviewKind.image);
    expect(PreviewKind.of('foto.png', null), PreviewKind.image);
    expect(PreviewKind.of('foto.png', 60 * 1000 * 1000), isNull);
    expect(PreviewKind.of('not.txt', 1000), PreviewKind.text);
    expect(PreviewKind.of('video.mp4', 1000), isNull);
    expect(PreviewKind.of('txt', 1000), isNull);
  });
}
