import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/discord_service.dart';
import 'package:discord_storage/services/notification_service.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/transfers.dart';
import 'package:discord_storage/services/upload_service.dart';

class LinkGenerator {
  final DiscordService _discordService = DiscordService();
  final NotificationService notificationService = NotificationService.instance;
  final FileUploader _fileUploader = FileUploader();

  /// Bir parçanın bile adresi alınamazsa null döner; eksik linkle dosya indirilemez.
  Future<String?> generateShareLinkFromFile(String filePath, {ProgressCallback? onProgress}) async {
    Logger.info('Creating share link from file...');

    final file = File(filePath);
    if (!await file.exists()) {
      Logger.error('Error: Target file not found!');
      return null;
    }

    try {
      final content = await file.readAsString();
      final lines = const LineSplitter().convert(content);
      if (lines.isEmpty || lines.length < 4) {
        Logger.error('Error: Link file is invalid or empty.');
        return null;
      }

      final totalParts = int.tryParse(lines[0]) ?? 0;
      if (totalParts <= 0) {
        Logger.error('Error: Total parts count is invalid.');
        return null;
      }

      final fileName = lines[1];
      final hash = lines[2];

      final buffer = StringBuffer();
      buffer.writeln(totalParts);
      buffer.writeln(fileName);
      buffer.writeln(hash);

      final linkLines = lines.skip(4).where((line) => line.trim().isNotEmpty).toList();
      final totalOperations = linkLines.length;
      if (totalOperations < totalParts) {
        Logger.error('Error: Only $totalOperations of $totalParts parts are listed.');
        return null;
      }

      for (var i = 0; i < totalOperations; i++) {
        final jsonObj = jsonDecode(linkLines[i]);
        final partNo = jsonObj['partNo'];
        final url = await _discordService.getFileUrl(jsonObj['channelId'], jsonObj['messageId']);
        if (url.isEmpty) {
          Logger.error('Error: Could not get the link of part $partNo.');
          return null;
        }

        Logger.info('[$partNo] URL: $url');
        buffer.writeln(jsonEncode({'partNo': partNo, 'partUrl': url}));
        onProgress?.call('creatingShareLink', done: i + 1, total: totalOperations);
      }

      final linkFileContent = buffer.toString();
      final fileBytes = Uint8List.fromList(utf8.encode(linkFileContent));

      final uploadResult = await _fileUploader.uploadFileFromBytes(
        bytes: fileBytes,
        fileName: '$fileName.links.txt',
      );

      final fileUrl = 'https://discordstorage-share.vercel.app/$uploadResult';
      Logger.info('Share URL created: $fileUrl');

      return fileUrl;
    } catch (e) {
      Logger.error('An unexpected error occurred: $e');
      await notificationService.showErrorNotification('DiscordStorage', Language.get('shareError'));
      return null;
    }
  }
}
