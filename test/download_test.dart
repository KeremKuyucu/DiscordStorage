import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:discord_storage/services/download_service.dart';
import 'package:discord_storage/services/file_merger.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/path_service.dart';

class _TestPaths extends PathHelper {
  final String downloads;
  _TestPaths(this.downloads);

  @override
  Future<String> getDownloadsDirectoryPath() async => downloads;
}

void main() {
  late Directory dir;
  late Directory downloads;
  late Directory work;
  late List<String> requests;

  setUpAll(Logger.disableFileOutput);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ds_download_test_');
    downloads = Directory('${dir.path}/Downloads')..createSync();
    work = Directory('${dir.path}/work');
    requests = [];
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// Her parçanın içeriği kendi numarasıdır.
  Future<String?> mergeShared(
    String name, {
    int totalParts = 2,
    List<int> parts = const [1, 2],
    http.Response Function(String part)? respond,
  }) {
    final manifest = File('${dir.path}/manifest.txt')..writeAsStringSync([
      totalParts,
      name,
      sha256.convert(utf8.encode('12')),
      for (final part in parts) jsonEncode({'partNo': part, 'partUrl': 'https://cdn.test/$part'}),
    ].join('\n'));
    return http.runWithClient(
      () => FileMerger(
        pathHelper: _TestPaths(downloads.path),
        downloader: FileDownloader(retryDelay: Duration.zero),
        workDirectory: work,
      ).mergeFiles(manifest.path, true),
      () => MockClient((request) async {
        final part = request.url.pathSegments.last;
        requests.add(part);
        return respond?.call(part) ?? http.Response(part, 200);
      }),
    );
  }

  test('eksiksiz dosya indirilir', () async {
    expect(await mergeShared('a.txt'), isNotNull);
    expect(File('${downloads.path}/a.txt').readAsStringSync(), '12');
    expect(work.listSync(), isEmpty);
  });

  test('İndirilenler klasöründeki dosyalar ezilmez', () async {
    for (final name in ['a.txt', 'part1.txt', '1.bin']) {
      File('${downloads.path}/$name').writeAsStringSync('kullanıcının');
    }
    expect(await mergeShared('a.txt'), endsWith('a (1).txt'));
    expect(await mergeShared('a.txt'), endsWith('a (2).txt'));
    for (final name in ['a.txt', 'part1.txt', '1.bin']) {
      expect(File('${downloads.path}/$name').readAsStringSync(), 'kullanıcının');
    }
    expect(File('${downloads.path}/a (2).txt').readAsStringSync(), '12');
    expect(downloads.listSync(), hasLength(5));
  });

  test('yarım kalan indirme yalnızca eksik parçaları ister', () async {
    expect(
      await mergeShared('a.txt', respond: (part) => http.Response(part, part == '2' ? 404 : 200)),
      isNull,
    );
    expect(downloads.listSync(), isEmpty);
    expect(requests, ['1', '2']);

    requests.clear();
    expect(await mergeShared('a.txt'), isNotNull);
    expect(requests, ['2']);
    expect(File('${downloads.path}/a.txt').readAsStringSync(), '12');
    expect(work.listSync(), isEmpty);
  });

  test('yarım inmiş parça tamamlanmış sayılmaz', () async {
    final hash = sha256.convert(utf8.encode('12'));
    File('${work.path}/${hash}_2/1.bin.tmp')
      ..createSync(recursive: true)
      ..writeAsStringSync('yarım');
    expect(await mergeShared('a.txt'), isNotNull);
    expect(requests, ['1', '2']);
  });

  test('geçici sunucu ve ağ hatasında parça yeniden denenir', () async {
    int failures = 2;
    final path = await mergeShared('a.txt', respond: (part) {
      if (part == '1' && failures-- > 0) {
        if (failures == 0) throw const SocketException('koptu');
        return http.Response('', 503);
      }
      return http.Response(part, 200);
    });
    expect(path, isNotNull);
    expect(requests, ['1', '1', '1', '2']);
  });

  test('paylaşım, İndirilenler klasörünün dışına yazamaz', () async {
    Directory('${dir.path}/Startup').createSync();
    for (final name in [r'..\Startup\x.bat', '../Startup/x.bat', '${dir.path}\\Startup\\x.bat']) {
      expect(await mergeShared(name), isNotNull);
    }
    expect(Directory('${dir.path}/Startup').listSync(), isEmpty);
    expect(File('${downloads.path}/x.bat').existsSync(), isTrue);
  });

  test('ortasında kopan bağlantı tam inmiş sayılmaz', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    int connections = 0;
    server.listen((socket) {
      final body = ++connections < 3 ? '01234' : '0123456789';
      socket.listen((_) async {
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\n$body');
        await socket.flush();
        socket.destroy();
      });
    });
    final url = 'http://127.0.0.1:${server.port}/1';
    final path = '${dir.path}/1.bin.tmp';
    expect(await FileDownloader(retryDelay: Duration.zero).fileDownload(url, path), 10);
    expect(File(path).readAsStringSync(), '0123456789');
    expect(connections, 3);

    await server.close();
    expect(await FileDownloader(retryDelay: Duration.zero).fileDownload(url, path), -1);
  });

  test('eksik, indirilemeyen veya bozuk dosya başarılı sayılmaz', () async {
    expect(await mergeShared('a.txt', totalParts: 3), isNull);
    expect(await mergeShared('a.txt', respond: (_) => http.Response('', 404)), isNull);
    expect(downloads.listSync(), isEmpty);

    // Bozuk dosya kaydedilir ama parçaları saklanmaz; sonraki deneme baştan başlar.
    await expectLater(
      mergeShared('a.txt', totalParts: 1, parts: [1]),
      throwsA(isA<HashMismatchException>()),
    );
    expect(File('${downloads.path}/a.txt').readAsStringSync(), '1');
    expect(work.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('safeFileName', () {
    expect(PathHelper.safeFileName('tatil fotoğrafı (1).jpg'), 'tatil fotoğrafı (1).jpg');
    expect(PathHelper.safeFileName(r'C:\Windows\a.dll'), 'a.dll');
    expect(PathHelper.safeFileName('a.txt:gizli'), 'a.txt_gizli');
    expect(PathHelper.safeFileName('..'), 'download');
    expect(PathHelper.safeFileName(r'a\'), 'download');
    expect(PathHelper.safeFileName('a.exe. .'), 'a.exe');
    expect(PathHelper.safeFileName('NUL.txt'), '_NUL.txt');
  });
}
