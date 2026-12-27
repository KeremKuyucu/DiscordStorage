import 'dart:io';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:discord_storage/services/logger_service.dart';

class PathHelper {
  static final RegExp _reservedName = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)\s*(\.|$)',
    caseSensitive: false,
  );

  /// Dışarıdan gelen bir dosya adını klasör içermeyen, Windows'ta geçerli tek bir
  /// ada indirger. Paylaşım dosyaları başkalarından geldiği için bu ad diske
  /// yazmadan önce mutlaka uygulanmalıdır (`..\` ile klasör dışına çıkılabilir).
  static String safeFileName(String name) {
    final safe = name
        .split(RegExp(r'[\\/]'))
        .last
        .replaceAll(RegExp(r'[<>:"|?*\x00-\x1f]'), '_')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    if (safe.isEmpty) return 'download';
    return _reservedName.hasMatch(safe) ? '_$safe' : safe;
  }

  /// [name] dosyasının [directory] içindeki yolu. Aynı adlı dosya varsa ezilmesin
  /// diye ada numara ekler: `foto (1).jpg`, `foto (2).jpg`.
  static String freePath(String directory, String name) {
    String path = p.join(directory, name);
    for (int i = 1; FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound; i++) {
      path = p.join(directory, '${p.basenameWithoutExtension(name)} ($i)${p.extension(name)}');
    }
    return path;
  }

  Future<String?> _getWindowsDownloadsPath() async {
    Logger.info('Reading Windows user profile...');
    final userProfile = Platform.environment['USERPROFILE'];
    if (userProfile != null) {
      final path = '$userProfile\\Downloads';
      Logger.info('Windows Downloads directory: $path');
      return path;
    }
    Logger.error('USERPROFILE environment variable not found.');
    return null;
  }

  /// İndirilenler klasörü. Android'de oraya doğrudan yazılamaz; dosyalar
  /// AndroidPlatform ile taşınır.
  Future<String> getDownloadsDirectoryPath() async {
    Logger.info('Searching Downloads directory...');

    if (kIsWeb) {
      Logger.error('Web platform is not supported.');
      throw UnsupportedError("Web platform is not supported.");
    }

    if (Platform.isWindows) {
      Logger.info('Windows platform detected.');
      final downloadsPath = await _getWindowsDownloadsPath();
      if (downloadsPath != null) {
        Logger.info('Downloads directory: $downloadsPath');
        return downloadsPath;
      } else {
        final userProfile = Platform.environment['USERPROFILE'];
        if (userProfile != null) {
          final fallback = '$userProfile\\Downloads';
          Logger.info('Fallback Downloads directory: $fallback');
          return fallback;
        } else {
          Logger.error('USERPROFILE environment variable missing.');
          throw Exception("Could not determine Downloads directory on Windows.");
        }
      }
    } else if (Platform.isLinux || Platform.isMacOS) {
      Logger.info('Linux/MacOS platform detected.');
      final home = Platform.environment['HOME'];
      if (home != null) {
        final path = '$home/Downloads';
        Logger.info('Downloads directory: $path');
        return path;
      } else {
        Logger.error('HOME environment variable not found.');
        throw Exception("Could not determine user home directory.");
      }
    } else {
      Logger.error('Unsupported platform: ${Platform.operatingSystem}');
      throw UnsupportedError("Platform not supported.");
    }
  }

}




