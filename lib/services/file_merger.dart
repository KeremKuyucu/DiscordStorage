import 'dart:io';
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:discord_storage/services/android_platform.dart';
import 'package:discord_storage/services/download_service.dart';
import 'package:discord_storage/services/file_hash_service.dart';
import 'package:discord_storage/services/notification_service.dart';
import 'package:discord_storage/services/discord_service.dart';
import 'package:discord_storage/services/path_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/transfers.dart';

/// Dosya eksiksiz indi ama yüklenenle birebir aynı değil. Yine de kaydedilir:
/// v0.6.3'ten önce yüklenen resimlerde yalnızca Discord'un sildiği EXIF eksiktir.
class HashMismatchException implements Exception {
  final String path;
  HashMismatchException(this.path);

  @override
  String toString() => 'File hash mismatch: $path';
}

class FileMerger {
  final NotificationService notificationService = NotificationService.instance;
  final FileDownloader fileDownloader;
  final DiscordService discordService = DiscordService();
  final FileHash fileHash = FileHash();
  final PathHelper pathHelper;

  /// Yarım kalan indirmelerin klasörü; verilmezse uygulamanın önbelleği.
  final Directory? workDirectory;

  FileMerger({PathHelper? pathHelper, FileDownloader? downloader, this.workDirectory})
    : pathHelper = pathHelper ?? PathHelper(),
      fileDownloader = downloader ?? FileDownloader();

  /// Parçaları indirip birleştirir ve oluşan dosyanın yolunu döndürür. Dosya
  /// eksiksiz inmediyse null döner; inen parçalar saklanır ve aynı dosya yeniden
  /// indirilince yalnızca eksikler istenir. SHA-256 değeri tutmuyorsa dosyayı
  /// kaydedip [HashMismatchException] fırlatır.
  ///
  /// [saveAs] verilmezse dosya ilk yüklendiği adla kaydedilir. [directory]
  /// verilirse dosya doğrudan oraya yazılır, verilmezse İndirilenler klasörüne
  /// taşınır. [notify] sonucu Windows bildirimiyle gösterir.
  Future<String?> mergeFiles(
    String filePath,
    bool sharedFile, {
    String? saveAs,
    String? directory,
    bool notify = true,
    ProgressCallback? onProgress,
  }) async {
    Logger.info('mergeFiles process started');

    final file = File(filePath);
    if (!await file.exists()) {
      Logger.error('Link file not found: $filePath');
      return null;
    }
    final content = await file.readAsString();
    final lines = LineSplitter.split(content).toList();
    if (lines.isEmpty) {
      Logger.error('Link file is empty.');
      return null;
    }
    final totalParts = int.tryParse(lines[0]) ?? 0;
    if (totalParts <= 0 || lines.length < 4) {
      Logger.error('Link file is invalid.');
      return null;
    }

    final targetFileName = PathHelper.safeFileName(saveAs ?? lines[1]);
    final expectedHash = lines[2];

    final links = <int, Map<String, dynamic>>{};
    for (final line in lines.skip(sharedFile ? 3 : 4)) {
      if (line.trim().isEmpty) continue;
      try {
        final Map<String, dynamic> link = jsonDecode(line);
        links[link['partNo'] as int] = link;
      } catch (e) {
        Logger.error('Unreadable part line: $e');
      }
    }
    if (links.length != totalParts) {
      Logger.error('Missing parts: ${links.length} of $totalParts found.');
      return null;
    }
    final partNumbers = links.keys.toList()..sort();

    final workDir =
        directory == null
            ? await _openWorkDirectory('${expectedHash}_$totalParts')
            : Directory(directory);
    File partFile(int partNo) => File(p.join(workDir.path, '$partNo.bin'));
    final missing = [
      for (final partNo in partNumbers)
        if (!await partFile(partNo).exists()) partNo,
    ];
    if (missing.length < totalParts) {
      Logger.info('Resuming download, ${totalParts - missing.length} parts already downloaded.');
    }

    Logger.info('--- Phase 1: Fetching part URLs ---');
    final urls = <int, String>{};
    for (final partNo in missing) {
      final link = links[partNo]!;
      final String url =
          sharedFile
              ? link['partUrl']
              : await discordService.getFileUrl(link['channelId'], link['messageId']);
      if (url.isEmpty) {
        Logger.error('Could not get the URL of part $partNo.');
        return null;
      }
      urls[partNo] = url;
      if (!sharedFile) onProgress?.call('preparing', done: urls.length, total: missing.length);
    }

    Logger.info('--- Phase 2: Downloading parts ---');
    int downloadedParts = totalParts - missing.length;
    int downloadedBytes = 0;
    onProgress?.call('downloading', done: downloadedParts, total: totalParts);
    final stopwatch = Stopwatch()..start();
    for (final MapEntry(key: partNo, value: url) in urls.entries) {
      // Yarım inen parça, tamamlanmış parçanın adını hiç almaz.
      final unfinished = File('${partFile(partNo).path}.tmp');
      final bytes = await fileDownloader.fileDownload(url, unfinished.path);
      if (bytes < 0) {
        Logger.error('Part $partNo could not be downloaded.');
        return null;
      }
      await unfinished.rename(partFile(partNo).path);
      downloadedBytes += bytes;
      downloadedParts++;

      double? bytesPerSecond;
      Duration? remaining;
      if (stopwatch.elapsedMilliseconds > 500 && downloadedBytes > 0) {
        bytesPerSecond = downloadedBytes / stopwatch.elapsedMilliseconds * 1000;
        final downloadedNow = downloadedParts - (totalParts - missing.length);
        final remainingBytes =
            (totalParts - downloadedParts) * (downloadedBytes / downloadedNow);
        remaining = Duration(seconds: (remainingBytes / bytesPerSecond).round());
      }
      onProgress?.call(
        'downloading',
        done: downloadedParts,
        total: totalParts,
        bytesPerSecond: bytesPerSecond,
        remaining: remaining,
      );
    }

    Logger.info('--- Phase 3: Merging all parts ---');
    final merged = File(p.join(workDir.path, directory == null ? 'merged.tmp' : targetFileName));
    await merged.writeAsBytes(const []);
    for (final (index, partNo) in partNumbers.indexed) {
      final part = partFile(partNo);
      await part.openRead().pipe(merged.openWrite(mode: FileMode.append));
      await part.delete();
      onProgress?.call('merging', done: index + 1, total: totalParts);
    }

    onProgress?.call('verifying');
    final matches = await fileHash.getFileHash(merged.path) == expectedHash;
    final savedPath =
        directory == null ? await _moveToDownloads(merged, targetFileName) : merged.path;
    if (directory == null) await _deleteQuietly(workDir);

    if (!matches) {
      Logger.error('File hash mismatch!');
      if (notify) {
        await notificationService.showNotification(
          Language.get('hashMismatchTitle'),
          Language.get('hashMismatchBody'),
          playSound: true,
        );
      }
      throw HashMismatchException(savedPath);
    }
    Logger.info('Successful File verified.');
    if (notify) {
      await notificationService.showNotification(
        Language.get('verifySuccessTitle'),
        '$targetFileName ${Language.get('verifySuccessBody')}',
        playSound: true,
      );
    }
    return savedPath;
  }

  /// Bir indirmenin parçalarının durduğu klasör. Bir haftadır dokunulmamış
  /// indirmelerin parçalarını siler.
  Future<Directory> _openWorkDirectory(String name) async {
    final root = await (workDirectory ??
            Directory(p.join((await getApplicationCacheDirectory()).path, 'downloads')))
        .create(recursive: true);
    // Hash paylaşım dosyasından gelebilir; klasör dışına çıkmamalı.
    final directory = await Directory(
      p.join(root.path, PathHelper.safeFileName(name)),
    ).create();
    await for (final entity in root.list()) {
      final age = DateTime.now().difference((await entity.stat()).modified);
      if (!p.equals(entity.path, directory.path) && age > const Duration(days: 7)) {
        await _deleteQuietly(entity);
      }
    }
    return directory;
  }

  Future<String> _moveToDownloads(File file, String name) async {
    // Android aynı adlı dosyayı kendisi numaralandırır.
    if (Platform.isAndroid) return AndroidPlatform.moveToDownloads(file.path, name);
    final path = PathHelper.freePath(await pathHelper.getDownloadsDirectoryPath(), name);
    try {
      await file.rename(path);
    } on FileSystemException {
      // İndirilenler başka bir diskte olabilir.
      await file.copy(path);
    }
    return path;
  }

  Future<void> _deleteQuietly(FileSystemEntity entity) async {
    try {
      await entity.delete(recursive: true);
    } catch (e) {
      Logger.warning('Could not delete temporary download: $e');
    }
  }
}
