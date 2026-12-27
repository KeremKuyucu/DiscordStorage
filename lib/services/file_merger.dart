import 'dart:io';
import 'dart:convert';
import 'package:discord_storage/services/android_platform.dart';
import 'package:discord_storage/services/download_service.dart';
import 'package:discord_storage/services/file_hash_service.dart';
import 'package:discord_storage/services/notification_service.dart';
import 'package:discord_storage/services/discord_service.dart';
import 'package:discord_storage/services/path_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/transfers.dart';

// Link sınıfını URL'i de içerecek şekilde güncelleyelim.
class RichLink {
  final int partNumber;
  final String url;

  RichLink(this.partNumber, this.url);
}

class FileMerger {
  FileDownloader downloader = FileDownloader();
  final NotificationService notificationService = NotificationService.instance;
  final FileDownloader fileDownloader = FileDownloader();
  final DiscordService discordService = DiscordService();
  final FileHash fileHash = FileHash();
  final PathHelper pathHelper;

  FileMerger({PathHelper? pathHelper}) : pathHelper = pathHelper ?? PathHelper();

  /// Parçaları indirip birleştirir ve oluşan dosyanın yolunu döndürür. Dosya
  /// eksiksiz inmediyse veya SHA-256 değeri tutmuyorsa null döner.
  ///
  /// [saveAs] verilmezse dosya ilk yüklendiği adla, [directory] verilmezse
  /// İndirilenler klasörüne kaydedilir. [notify] sonucu Windows bildirimiyle gösterir.
  Future<String?> mergeFiles(
    String filePath,
    bool sharedFile, {
    String? saveAs,
    String? directory,
    bool notify = true,
    ProgressCallback? onProgress,
  }) async {
    Logger.info('mergeFiles process started');

    final Stopwatch stopwatch = Stopwatch();

    // ... dosya okuma ve temel kontroller ...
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

    final downloadsDir = directory ?? await pathHelper.getDownloadsDirectoryPath();
    final targetFileName = PathHelper.safeFileName(saveAs ?? lines[1]);
    final targetFilePath = '$downloadsDir${Platform.pathSeparator}$targetFileName';
    final expectedHash = lines[2];

    Logger.info('--- Phase 1: Fetching all part URLs ---');
    final List<RichLink> richLinks = [];
    if (!sharedFile) {
      for (int i = 4; i < lines.length; i++) {
        try {
          final jsonObj = jsonDecode(lines[i]);
          final url = await discordService.getFileUrl(
              jsonObj['channelId'], jsonObj['messageId']);
          richLinks.add(RichLink(jsonObj['partNo'], url));
          onProgress?.call('preparing', done: i - 3, total: lines.length - 4);
        } catch (e) {
          Logger.error('URL fetching error for line: ${lines[i]} - $e');
          continue;
        }
      }
    } else {
      for (int i = 3; i < lines.length; i++) {
        // ... link parse etme işlemi ...
        try {
          final jsonObj = jsonDecode(lines[i]);
          richLinks.add(RichLink(jsonObj['partNo'], jsonObj['partUrl']));
        } catch (e) {
          continue;
        }
      }
    }

    if (richLinks.length != totalParts) {
      Logger.error('Missing parts: ${richLinks.length} of $totalParts found.');
      return null;
    }

    richLinks.sort((a, b) => a.partNumber.compareTo(b.partNumber));
    Logger.info('Links sorted.');

    // --- AŞAMA 2: DOSYALARI İNDİRME ---
    Logger.info('--- Phase 2: Downloading all parts ---');
    onProgress?.call('downloading', total: totalParts);
    stopwatch.start();
    int downloadedParts = 0;
    final partFiles = <String>[];
    int totalDownloadedBytes = 0;

    for (final link in richLinks) {
      final newFileName = 'part${link.partNumber}.txt';
      final newFilePath = '$downloadsDir${Platform.pathSeparator}$newFileName';
      partFiles.add(newFilePath);

      final downloadedBytes =
      await fileDownloader.fileDownload(link.url, newFilePath);
      if (downloadedBytes < 0) {
        Logger.error('Part ${link.partNumber} could not be downloaded.');
        stopwatch.stop();
        return null;
      }

      totalDownloadedBytes += downloadedBytes;
      downloadedParts++;

      double? bytesPerSecond;
      Duration? remaining;
      if (stopwatch.elapsedMilliseconds > 500) {
        bytesPerSecond = totalDownloadedBytes / stopwatch.elapsedMilliseconds * 1000;
        final averagePartSize = totalDownloadedBytes / downloadedParts;
        final remainingBytes = (totalParts - downloadedParts) * averagePartSize;
        if (bytesPerSecond > 0) {
          remaining = Duration(seconds: (remainingBytes / bytesPerSecond).round());
        }
      }

      onProgress?.call(
        'downloading',
        done: downloadedParts,
        total: totalParts,
        bytesPerSecond: bytesPerSecond,
        remaining: remaining,
      );
    }
    stopwatch.stop();

    // --- AŞAMA 3: DOSYALARI BİRLEŞTİRME ---
    Logger.info('--- Phase 3: Merging all parts ---');
    final targetFile = File(targetFilePath);
    final sink = targetFile.openWrite();
    int mergedParts = 0;

    for (final partFileName in partFiles) {
      final partFile = File(partFileName);
      if (await partFile.exists()) {
        sink.add(await partFile.readAsBytes());
        mergedParts++;
        onProgress?.call('merging', done: mergedParts, total: totalParts);
        await partFile.delete();
      }
    }
    await sink.close();

    onProgress?.call('verifying');
    final calculatedHash = await fileHash.getFileHash(targetFilePath);

    if (calculatedHash != expectedHash) {
      Logger.error('File hash mismatch!');
      if (notify) {
        await notificationService.showNotification(
          Language.get('hashMismatchTitle'), // "Hash Uyuşmazlığı"
          Language.get('hashMismatchBody'), // "Dosya bozuk olabilir..."
          playSound: true,
        );
      }
      return null;
    } else {
      Logger.info('Successful File verified.');
      final savedPath =
          Platform.isAndroid && directory == null
              ? await AndroidPlatform.moveToDownloads(targetFilePath, targetFileName)
              : targetFilePath;
      if (notify) {
        await notificationService.showNotification(
          Language.get('verifySuccessTitle'), // "İndirme Tamamlandı"
          '$targetFileName ${Language.get('verifySuccessBody')}', // "... başarıyla indirildi."
          playSound: true,
        );
      }
      return savedPath;
    }
  }
}
