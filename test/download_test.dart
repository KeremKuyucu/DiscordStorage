import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

  setUpAll(Logger.disableFileOutput);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ds_download_test_');
    downloads = Directory('${dir.path}/Downloads')..createSync();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  /// Her parçanın içeriği kendi numarasıdır.
  Future<String?> mergeShared(String name, {int totalParts = 2, List<int> parts = const [1, 2], int status = 200}) {
    final manifest = File('${dir.path}/manifest.txt')..writeAsStringSync([
      totalParts,
      name,
      sha256.convert(utf8.encode('12')),
      for (final part in parts) jsonEncode({'partNo': part, 'partUrl': 'https://cdn.test/$part'}),
    ].join('\n'));
    return http.runWithClient(
      () => FileMerger(pathHelper: _TestPaths(downloads.path)).mergeFiles(manifest.path, true),
      () => MockClient((request) async => http.Response(request.url.pathSegments.last, status)),
    );
  }

  test('eksiksiz dosya indirilir', () async {
    expect(await mergeShared('a.txt'), isNotNull);
    expect(File('${downloads.path}/a.txt').readAsStringSync(), '12');
  });

  test('paylaşım, İndirilenler klasörünün dışına yazamaz', () async {
    Directory('${dir.path}/Startup').createSync();
    for (final name in [r'..\Startup\x.bat', '../Startup/x.bat', '${dir.path}\\Startup\\x.bat']) {
      expect(await mergeShared(name), isNotNull);
    }
    expect(Directory('${dir.path}/Startup').listSync(), isEmpty);
    expect(File('${downloads.path}/x.bat').existsSync(), isTrue);
  });

  test('eksik, indirilemeyen veya bozuk dosya başarılı sayılmaz', () async {
    expect(await mergeShared('a.txt', totalParts: 3), isNull);
    expect(await mergeShared('a.txt', status: 404), isNull);
    expect(await mergeShared('a.txt', totalParts: 1, parts: [1]), isNull);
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
