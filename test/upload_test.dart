import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/file_spliter.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'support/fake_discord.dart';

void main() {
  late FakeDiscord discord;
  late Directory dir;
  late File file;

  const manifest = '{"type":"manifest","fileName":"video.bin","size":23}';
  const complete = ['File Part: 1', 'File Part: 2', 'File Part: 3', manifest];

  /// Tek mesajla yüklenen dosyanın metni.
  String single(String name, String text) => jsonEncode({
    'type': 'file',
    'fileName': name,
    'size': text.length,
    'sha256': '${sha256.convert(utf8.encode(text))}',
  });

  /// [file] dosyasının yarım kalan yükleme kaydı.
  File linksOf(File file) => File('${dir.path}/${sha256.convert(file.readAsBytesSync())}.txt');

  final defaultPartSize = Filespliter.defaultPartSize;

  setUpAll(() {
    Logger.disableFileOutput();
    PathProviderWindows.registerWith();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    discord = FakeDiscord()..connectSettings();
    dir = Directory.systemTemp.createTempSync('ds_upload_test_');
    // 10 baytlık parçalarla 3 parça
    file = File('${dir.path}/video.bin')..writeAsStringSync('0123456789' * 2 + 'end');
    Filespliter.progressDirectory = dir;
  });

  tearDown(() {
    Filespliter.defaultPartSize = defaultPartSize;
    dir.deleteSync(recursive: true);
  });

  Future<String?> upload([File? other, List<String> folder = const []]) => discord.run(() {
    final source = other ?? file;
    return (Filespliter(DiscordClient(retryDelay: Duration.zero))..partSize = 10)
        .splitFileAndUpload(source.path, folder: folder);
  });

  List<dynamic> savedNames() => discord.savedTree!['children'].keys.toList();

  test('dosyalar tek bir ortak kanala yüklenir ve ağaca eklenir', () async {
    final second = File('${dir.path}/b.txt')..writeAsStringSync('b');
    expect(await upload(), isNull);
    expect(await upload(second), isNull);

    expect(discord.channelIds(StorageChannels.uploadName), hasLength(1));
    expect(discord.channels, hasLength(3)); // kategori, yedek, yükleme
    expect(discord.uploads, [...complete, single('b.txt', 'b')]);
    expect(savedNames(), ['video.bin', 'b.txt']);
    expect(linksOf(file).existsSync(), isFalse);
    expect(file.existsSync(), isTrue);
  });

  test('hız sınırına ve sunucu hatasına takılan parça tekrar denenir', () async {
    discord.partErrors[2] = [429, 503, 429];
    expect(await upload(), isNull);
    expect(discord.uploads, complete);
  });

  test('yarım kalan yükleme yalnızca eksik parçalarla devam eder', () async {
    discord.partErrors[2] = List.filled(5, 500, growable: true);
    expect(await upload(), contains('uploadInterrupted'));
    expect(discord.uploads, ['File Part: 1']);
    expect(discord.savedTree, isNull);

    expect(await upload(), isNull);
    expect(discord.uploads, complete);
    expect(linksOf(file).existsSync(), isFalse);
  });

  test('uygulama kapanınca başka yoldan seçilen aynı dosya kaldığı yerden devam eder', () async {
    discord.partErrors[2] = List.filled(5, 500, growable: true);
    await upload();
    final copy = File('${(Directory('${dir.path}/2')..createSync()).path}/video.bin');
    file.renameSync(copy.path);
    expect(await upload(copy), isNull);
    expect(discord.uploads, complete);
    expect(linksOf(copy).existsSync(), isFalse);
  });

  test('önceki sürümün dosya yanındaki kaydıyla devam edilir', () async {
    discord.partErrors[2] = List.filled(5, 500, growable: true);
    await upload();
    final old = File('${file.path}_links.txt');
    linksOf(file).renameSync(old.path);
    expect(await upload(), isNull);
    expect(discord.uploads, complete);
    expect(old.existsSync(), isFalse);

    // Başka bir içeriğe ait kayda dokunulmaz.
    old.writeAsStringSync('kullanıcının dosyası');
    file.writeAsStringSync('short');
    expect(await upload(), isNull);
    expect(old.readAsStringSync(), 'kullanıcının dosyası');
  });

  test('ilerleme kaydındaki boşluk ve yarım satır tamamlanır', () async {
    discord.partErrors[2] = List.filled(5, 500, growable: true);
    await upload();
    linksOf(file).writeAsStringSync(
      '${jsonEncode({'partNo': 3, 'channelId': '1', 'messageId': '3'})}\n{"partNo":',
      mode: FileMode.append,
    );
    expect(await upload(), isNull);
    expect(discord.uploads, ['File Part: 1', 'File Part: 2', manifest]);
  });

  test('dosya veya kanal değiştiyse eski ilerleme kullanılmaz', () async {
    discord.partErrors[2] = List.filled(5, 500, growable: true);
    await upload();
    final lines = linksOf(file).readAsLinesSync()..[3] = 'https://discord.com/api/webhooks/1/x';
    linksOf(file).writeAsStringSync(lines.join('\n'));
    expect(await upload(), isNull);
    expect(discord.uploads, ['File Part: 1', ...complete]);

    discord.partErrors[2] = List.filled(5, 500, growable: true);
    await upload();
    file.writeAsStringSync('short');
    expect(await upload(), isNull);
    expect(discord.uploads.skip(5), ['File Part: 1', single('video.bin', 'short')]);
    expect(linksOf(file).existsSync(), isFalse);
  });

  test('sınırdaki dosya tek mesajla, bir bayt fazlası parçalarla yüklenir', () async {
    file.writeAsStringSync('0123456789');
    expect(await upload(), isNull);
    expect(discord.uploads, [single('video.bin', '0123456789')]);
    final channel = discord.channelIds(StorageChannels.uploadName).single;
    expect(utf8.decode(discord.messages[channel]!.single.file!), '0123456789');
    expect(discord.savedTree!['children']['video.bin']['id'], discord.messages[channel]!.single.id);

    file.writeAsStringSync('0123456789A');
    expect(await upload(), isNull);
    expect(discord.uploads.skip(1).take(2), ['File Part: 1', 'File Part: 2']);
  });

  Future<String?> uploadLarge({int partSize = 25, int fallback = 10}) => discord.run(
    () =>
        (Filespliter(DiscordClient(retryDelay: Duration.zero))
              ..partSize = partSize
              ..fallbackPartSize = fallback)
            .splitFileAndUpload(file.path),
  );

  test('sunucunun sınırı küçükse dosya eski boyutta parçalara bölünür', () async {
    file.writeAsStringSync('x' * 2300);
    Future<String?> uploadWith(int maxFileSize) {
      discord.maxFileSize = maxFileSize;
      return uploadLarge(partSize: 2500, fallback: 1000);
    }

    expect(await uploadWith(1000), isNull);
    expect(discord.uploads, [...complete.take(3), manifest.replaceAll('23', '2300')]);
    // Sonraki dosyalar baştan küçük parçayla yüklenir.
    expect(Filespliter.defaultPartSize, 1000);

    expect(await uploadWith(500), contains('uploadInterrupted'));
    expect(discord.uploads, hasLength(4));
  });

  test('eski parça boyutuyla yarım kalan yükleme devam eder', () async {
    discord.partErrors[3] = List.filled(5, 500, growable: true);
    await upload();
    expect(await uploadLarge(), isNull);
    expect(discord.uploads, complete);
  });

  test('kanal açılamazsa hiçbir şey yüklenmez', () async {
    discord.createChannelError = 400;
    expect(await upload(), contains('uploadChannelFailed'));
    expect(discord.messages.values.expand((m) => m), isEmpty);
    expect(linksOf(file).existsSync(), isFalse);
  });

  test('yükleme sırasında silinen kanalın yerine yenisi açılır', () async {
    discord.partErrors[2] = [404];
    expect(await upload(), contains('uploadInterrupted'));
    discord.channels.remove(discord.channelIds(StorageChannels.uploadName).single);

    expect(await upload(), isNull);
    expect(discord.uploads, complete);
  });

  test('aynı isimli ikinci dosya listede ayrı görünür', () async {
    await upload();
    file.writeAsStringSync('another version');
    expect(await upload(), isNull);
    expect(savedNames(), ['video.bin', 'video (2).bin']);
  });

  test('açık klasöre yüklenir, klasör silinmişse ana klasöre eklenir', () async {
    final tree = FileSystemService.instance..createFolder([], 'videolar');
    await discord.run(tree.save);
    expect(await upload(file, ['videolar']), isNull);
    final node = discord.savedTree!['children']['videolar']['children']['video.bin'];
    expect(node['size'], 23);

    expect(await upload(file, ['silinmiş']), isNull);
    expect(savedNames(), ['videolar', 'video.bin']);
  });

  test('yükleme bitince o sırada yapılan değişiklik kaybolmaz', () async {
    final tree = FileSystemService.instance;
    await discord.run(() async {
      final uploading = Filespliter(DiscordClient(retryDelay: Duration.zero))
          .splitFileAndUpload(file.path);
      while (discord.uploads.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      tree.createFolder([], 'yeni');
      await Future.wait([tree.save(), uploading]);
    });
    expect(savedNames(), unorderedEquals(['yeni', 'video.bin']));
  });

  test('boş dosya reddedilir', () async {
    file.writeAsStringSync('');
    expect(await upload(), contains('uploadEmptyFile'));
    expect(discord.uploads, isEmpty);
  });
}
