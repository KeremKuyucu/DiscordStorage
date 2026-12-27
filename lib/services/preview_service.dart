import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/file_merger.dart';
import 'package:discord_storage/services/file_spliter.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/path_service.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'package:discord_storage/services/transfers.dart';

/// Uygulama içinde gösterilebilen dosya türleri ve önizlemenin boyut sınırı.
enum PreviewKind {
  image(50 * 1000 * 1000, {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'}),
  text(10 * 1000 * 1000, {
    'txt', 'md', 'log', 'csv', 'json', 'xml', 'yaml', 'yml', 'ini', 'cfg', 'srt', //
    'html', 'css', 'js', 'ts', 'dart', 'py', 'java', 'c', 'cpp', 'h', 'cs', 'go', 'rs',
    'sh', 'bat', 'ps1', 'sql',
  });

  final int maxBytes;
  final Set<String> extensions;
  const PreviewKind(this.maxBytes, this.extensions);

  /// Önizlenemeyen dosyada null. Eski dosyaların boyutu bilinmez; onların sınırı
  /// indirirken parça sayısından anlaşılır.
  static PreviewKind? of(String name, int? size) {
    final extension = p.extension(name).toLowerCase().replaceFirst('.', '');
    for (final kind in values) {
      if (kind.extensions.contains(extension)) {
        return size == null || size <= kind.maxBytes ? kind : null;
      }
    }
    return null;
  }
}

class PreviewTooLargeException implements Exception {}

/// Önizlenen dosyaları indirir ve yeniden açıldığında Discord'dan istenmesin
/// diye bu bilgisayarda saklar. Discord'daki dosyanın içeriği değişmediği için
/// kayıtlar dosyanın kimliğiyle tutulur ve eskimez.
class PreviewService {
  static PreviewService instance = PreviewService();

  /// Önbellek bu boyutu aşınca en uzun süredir açılmayan dosyalar silinir.
  final int maxCacheBytes;

  /// Önbelleğin şu anki boyutu.
  final ValueNotifier<int> cacheBytes = ValueNotifier(0);

  final Directory? _directory;
  final StoredFileService _storedFiles;
  final Map<String, Future<File>> _loading = {};

  PreviewService({
    Directory? directory,
    StoredFileService? storedFiles,
    this.maxCacheBytes = 500 * 1024 * 1024,
  }) : _directory = directory,
       _storedFiles = storedFiles ?? StoredFileService();

  /// Dosya önbellekteyse onu, değilse null döndürür.
  Future<File?> cached(Map<String, dynamic> node) async {
    final file = _fileIn(await _open(), node['id']);
    if (!await file.exists()) return null;
    try {
      await file.setLastModified(DateTime.now());
    } on FileSystemException catch (e) {
      Logger.warning('Preview access time could not be updated: $e');
    }
    return file;
  }

  /// Dosyayı önbellekten, yoksa Discord'dan getirir. Aynı dosya aynı anda iki kez
  /// indirilmez. İndirilemezse veya içeriği doğrulanamazsa hata fırlatır.
  Future<File> load(
    Map<String, dynamic> node,
    PreviewKind kind, {
    ProgressCallback? onProgress,
  }) {
    final String id = node['id'];
    return _loading[id] ??= _load(node, kind, onProgress).whenComplete(() {
      _loading.remove(id);
    });
  }

  Future<File> _load(
    Map<String, dynamic> node,
    PreviewKind kind,
    ProgressCallback? onProgress,
  ) async {
    final existing = await cached(node);
    if (existing != null) return existing;

    final directory = await _open();
    // Yarım inen dosya önbellekte görünmesin diye ayrı bir klasöre indirilir.
    final temp = await directory.createTemp('download_');
    try {
      final path = await _storedFiles.withManifest(node, (manifest) async {
        final parts = int.tryParse((await manifest.readAsLines()).first) ?? 0;
        if (node['size'] == null &&
            parts > (kind.maxBytes / Filespliter.legacyPartSize).ceil()) {
          throw PreviewTooLargeException();
        }
        return FileMerger().mergeFiles(
          manifest.path,
          false,
          saveAs: 'preview',
          directory: temp.path,
          notify: false,
          onProgress: onProgress,
        );
      });
      if (path == null) throw DiscordException('Preview could not be downloaded.');
      final file = await File(path).rename(_fileIn(directory, node['id']).path);
      await refresh();
      return file;
    } on HashMismatchException catch (e) {
      throw DiscordException('$e');
    } finally {
      await _deleteQuietly(temp);
    }
  }

  /// Önbelleği sınırın altına indirir ve [cacheBytes] değerini günceller.
  Future<void> refresh() async {
    try {
      final files = <(File, FileStat)>[];
      await for (final entity in (await _open()).list()) {
        final stat = await entity.stat();
        if (entity is File) {
          files.add((entity, stat));
        } else if (DateTime.now().difference(stat.modified) > const Duration(days: 1)) {
          // İndirme sürerken kapanan uygulamadan kalmış klasör
          await _deleteQuietly(entity);
        }
      }
      files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      int total = 0;
      for (final (file, stat) in files) {
        if (total > 0 && total + stat.size > maxCacheBytes) {
          await _deleteQuietly(file);
        } else {
          total += stat.size;
        }
      }
      cacheBytes.value = total;
    } catch (e) {
      Logger.warning('Preview cache could not be read: $e');
    }
  }

  Future<void> clear() async {
    await for (final entity in (await _open()).list()) {
      if (entity is File) await _deleteQuietly(entity);
    }
    await refresh();
  }

  /// Discord'dan silinen dosyanın bu bilgisayardaki kopyasını da siler.
  Future<void> remove(String id) async {
    try {
      final file = _fileIn(await _open(), id);
      if (!await file.exists()) return;
      await file.delete();
      await refresh();
    } catch (e) {
      Logger.warning('Cached preview could not be deleted: $e');
    }
  }

  Future<Directory> _open() async {
    final directory =
        _directory ?? Directory(p.join((await getApplicationCacheDirectory()).path, 'previews'));
    return directory.create(recursive: true);
  }

  File _fileIn(Directory directory, String id) =>
      File(p.join(directory.path, PathHelper.safeFileName(id)));

  Future<void> _deleteQuietly(FileSystemEntity entity) async {
    try {
      await entity.delete(recursive: true);
    } catch (e) {
      Logger.warning('Preview file could not be deleted: $e');
    }
  }
}
