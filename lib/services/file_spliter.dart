import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/file_hash_service.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/json_functions_service.dart';
import 'package:discord_storage/services/notification_service.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'package:discord_storage/services/transfers.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:discord_storage/services/localization_service.dart';

class Filespliter {
  /// Discord'un varsayılan sınırı dosya başına 20 MiB'dır. Sunucu daha küçüğünü
  /// kabul ederse uygulama kapanana kadar [fallbackPartSize] kullanılır.
  static int defaultPartSize = 20 * 1024 * 1024 - 10 * 1024;

  /// Eski sınır 10 MiB'dı; önceki sürümler dosyaları bu boyutta böldü.
  static const int legacyPartSize = 10475274;

  /// Yarım kalan yüklemelerin kayıtları; verilmezse uygulamanın kendi klasörü.
  static Directory? progressDirectory;

  int partSize = defaultPartSize;
  int fallbackPartSize = legacyPartSize;

  final NotificationService notificationService = NotificationService.instance;
  final FileSystemService fileSystemService = FileSystemService.instance;
  final DiscordClient client;
  final FileHash fileHash = FileHash();
  final JsonFunctions jsonFunctions = JsonFunctions();

  Filespliter([DiscordClient? client]) : client = client ?? DiscordClient();

  /// Dosyayı ortak yükleme kanalına yükler ve ağaçta [folder] içine ekler.
  /// Sınırı aşmayan dosya tek mesajla, daha büyüğü parçalar halinde yüklenir.
  ///
  /// Başarılıysa null, değilse kullanıcıya gösterilecek hata mesajını döndürür.
  /// Yarım kalan yüklemenin kaydı silinmez; aynı dosya yeniden seçilince
  /// yalnızca eksik parçalar yüklenir.
  Future<String?> splitFileAndUpload(
    String filePath, {
    List<String> folder = const [],
    ProgressCallback? onProgress,
  }) async {
    Logger.info('splitFileAndUpload started for file: $filePath');

    final file = File(filePath);
    final fileName = path.basename(filePath);

    try {
      final fileSize = await file.length();
      if (fileSize == 0) return await _fail(fileName, 'uploadEmptyFile');

      final hash = await fileHash.getFileHash(filePath);
      if (hash.isEmpty) return await _fail(fileName, 'uploadInterrupted');
      final linksFile = await _progressFile(filePath, hash);

      final String channelId;
      try {
        channelId = await StorageChannels(client).ensure(
          StorageChannels.uploadName,
          SettingsService.guildId,
          SettingsService.categoryId,
        );
      } on DiscordException catch (e) {
        Logger.error('Upload channel is not available: $e');
        return await _fail(fileName, 'uploadChannelFailed');
      }

      SentMessage message;
      try {
        message = await _upload(file, fileSize, hash, linksFile, channelId, onProgress);
      } on DiscordException catch (e) {
        if (!e.isFileTooLarge || partSize <= fallbackPartSize) rethrow;
        Logger.warning('Upload limit is smaller than expected, using smaller parts.');
        partSize = defaultPartSize = fallbackPartSize;
        message = await _upload(file, fileSize, hash, linksFile, channelId, onProgress);
      }

      await fileSystemService.load();
      // Yükleme sürerken klasör silinmiş veya taşınmış olabilir.
      final target = fileSystemService.getNodeAt(folder) == null ? const <String>[] : folder;
      fileSystemService.createFile(
        target,
        fileSystemService.uniqueName(target, fileName),
        message.messageId,
        channelId: message.channelId,
        size: fileSize,
      );
      await fileSystemService.save();
      Logger.info('Saved to the file system: $fileName');
    } catch (e) {
      Logger.error('Error loading: $e');
      return _fail(fileName, 'uploadInterrupted');
    }

    await notificationService.showSuccessNotification(Language.get('uploadComplete'), fileName);
    return null;
  }

  /// Dosyayı yükler ve ağaçta gösterilecek mesajı döndürür.
  Future<SentMessage> _upload(
    File file,
    int fileSize,
    String hash,
    File linksFile,
    String channelId,
    ProgressCallback? onProgress,
  ) async {
    final fileName = path.basename(file.path);
    final parts = await _readProgress(linksFile, fileSize, hash, channelId);
    final totalParts = _partCount(fileSize, partSize);
    Logger.info('Total number of parts: $totalParts');

    if (totalParts == 1) {
      onProgress?.call('uploading');
      final message = await client.sendFile(
        channelId,
        file.path,
        content: StoredFileService.singleFileContent(fileName, fileSize, hash),
        // Discord resim olarak tanıdığı dosyaların EXIF gibi bilgilerini siler;
        // inen dosya yüklenenle aynı olmaz. Asıl ad mesajın metnindedir.
        fileName: '$fileName.bin',
      );
      // Dosyanın daha büyük bir halinden yarım kalmış ilerleme kaydı
      if (await linksFile.exists()) await _deleteQuietly(linksFile);
      return message;
    }

    final header = '$totalParts\n$fileName\n$hash\n$channelId\n';
    await linksFile.writeAsString(
      header + parts.values.map((line) => '$line\n').join(),
      flush: true,
    );
    await _uploadParts(
      file,
      fileSize,
      totalParts,
      linksFile,
      channelId,
      parts.keys.toSet(),
      onProgress,
    );
    final manifest = await client.sendFile(
      channelId,
      linksFile.path,
      content: StoredFileService.manifestContent(fileName, fileSize),
    );
    await _deleteQuietly(linksFile);
    return manifest;
  }

  /// [doneParts] dışındaki parçaları sırayla yükler. Yüklenemeyen ilk parçada
  /// [DiscordException] fırlatır; sonraki parçalara geçilmez.
  Future<void> _uploadParts(
    File file,
    int fileSize,
    int totalParts,
    File linksFile,
    String channelId,
    Set<int> doneParts,
    ProgressCallback? onProgress,
  ) async {
    final fileName = path.basename(file.path);
    final tempDir = await (await getTemporaryDirectory()).createTemp('discordstorage_');
    final raf = await file.open(mode: FileMode.read);
    final stopwatch = Stopwatch()..start();
    int sentBytes = 0;
    int remainingBytes = 0;
    for (int partNo = 1; partNo <= totalParts; partNo++) {
      if (!doneParts.contains(partNo)) remainingBytes += _sizeOfPart(partNo, fileSize);
    }
    onProgress?.call('uploading', done: doneParts.length, total: totalParts);

    try {
      for (int partNo = 1; partNo <= totalParts; partNo++) {
        if (doneParts.contains(partNo)) continue;

        final size = _sizeOfPart(partNo, fileSize);
        await raf.setPosition((partNo - 1) * partSize);
        final partFile = File(path.join(tempDir.path, '$fileName.part$partNo'));
        await partFile.writeAsBytes(await raf.read(size));

        final sent = await client.sendFile(channelId, partFile.path, content: 'File Part: $partNo');
        await linksFile.writeAsString(
          '${jsonFunctions.writeJson(partNo, sent.channelId, sent.messageId)}\n',
          mode: FileMode.append,
          flush: true,
        );
        await _deleteQuietly(partFile);
        doneParts.add(partNo);
        sentBytes += size;
        remainingBytes -= size;

        double? bytesPerSecond;
        Duration? remaining;
        if (stopwatch.elapsedMilliseconds > 500) {
          bytesPerSecond = sentBytes / stopwatch.elapsedMilliseconds * 1000;
          remaining = Duration(seconds: (remainingBytes / bytesPerSecond).round());
        }
        onProgress?.call(
          'uploading',
          done: doneParts.length,
          total: totalParts,
          bytesPerSecond: bytesPerSecond,
          remaining: remaining,
        );
      }
      Logger.info('All parts loaded successfully.');
    } finally {
      await raf.close();
      await _deleteQuietly(tempDir);
    }
  }

  int _partCount(int fileSize, int partSize) => (fileSize + partSize - 1) ~/ partSize;

  int _sizeOfPart(int partNo, int fileSize) =>
      min(partSize, fileSize - (partNo - 1) * partSize);

  /// Yüklemenin kayıt dosyası. Dosyanın yoluna değil içeriğine bağlıdır, çünkü
  /// Android seçilen dosyayı her seferinde başka bir yere kopyalar.
  Future<File> _progressFile(String filePath, String hash) async {
    final directory =
        progressDirectory ??
        Directory(path.join((await getApplicationSupportDirectory()).path, 'uploads'));
    await directory.create(recursive: true);
    final progress = File(path.join(directory.path, '$hash.txt'));

    // Önceki sürümler kaydı dosyanın yanına yazıyordu.
    final old = File('${filePath}_links.txt');
    if (!await progress.exists() && await old.exists()) {
      final lines = await old.readAsLines();
      if (lines.length > 2 && lines[2] == hash) {
        await old.copy(progress.path);
        await _deleteQuietly(old);
      }
    }
    return progress;
  }

  /// Yarım kalmış yüklemede [channelId] kanalına yüklenmiş parçaları okur.
  /// Kayıt yoksa, dosya değiştiyse veya kayıt başka bir kanala aitse boş döner.
  /// Kayıt eski parça boyutuyla yapılmışsa [partSize] ona çekilir.
  Future<Map<int, String>> _readProgress(
    File linksFile,
    int fileSize,
    String hash,
    String channelId,
  ) async {
    final parts = <int, String>{};
    if (!await linksFile.exists()) return parts;

    final lines = await linksFile.readAsLines();
    if (lines.length < 4 || lines[2] != hash || lines[3] != channelId) {
      Logger.warning('Saved upload progress does not match, starting over.');
      return parts;
    }
    final savedParts = int.tryParse(lines[0]);
    if (savedParts != _partCount(fileSize, partSize)) {
      if (savedParts != _partCount(fileSize, fallbackPartSize)) return parts;
      partSize = fallbackPartSize;
    }
    for (final line in lines.skip(4)) {
      try {
        parts[jsonDecode(line)['partNo'] as int] = line;
      } catch (e) {
        // Uygulama yazarken kapanmış olabilir; bu parça yeniden yüklenir.
        Logger.warning('Skipping unreadable progress line: $e');
      }
    }
    Logger.info('Resuming upload, ${parts.length} parts already uploaded.');
    return parts;
  }

  Future<String> _fail(String fileName, String messageKey) async {
    final message = Language.get(messageKey);
    await notificationService.showErrorNotification(
      Language.get('uploadError'),
      '$fileName: $message',
    );
    return message;
  }

  Future<void> _deleteQuietly(FileSystemEntity entity) async {
    try {
      await entity.delete(recursive: true);
    } catch (e) {
      Logger.warning('Could not delete temporary file: $e');
    }
  }
}
