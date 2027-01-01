import 'package:discord_storage/services/backup_channel.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/secure_storage_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'package:discord_storage/services/telemetry_service.dart';

class SettingsService {
  static String token = '';
  static String guildId = '';
  static String categoryId = '';
  static String storageChannelId = '';

  /// Bağlı sunucunun ve kategorinin adları; henüz bilinmiyorsa boş.
  static final server = ValueNotifier((guild: '', category: ''));

  static bool get isConnected => token.isNotEmpty && storageChannelId.isNotEmpty;

  static String languageCode = 'en';
  static bool isDarkMode = false;
  static bool telemetryEnabled = true;

  static const List<String> languageCodes = ['en', 'tr'];

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();

    // Aşağıdaki şifre çözme veya ağ isteği takılsa da hatalar bildirilebilsin.
    telemetryEnabled = prefs.getBool('telemetry_enabled') ?? true;
    storageChannelId = prefs.getString('storage_channel') ?? '';
    TelemetryService.start();

    final rawToken = prefs.getString('bot_token') ?? '';
    token = await SecureStorageService.decrypt(rawToken);
    // Eski düz metin token varsa otomatik olarak şifrele
    if (rawToken.isNotEmpty && !SecureStorageService.isEncrypted(rawToken)) {
      await prefs.setString('bot_token', await SecureStorageService.encrypt(token));
    }

    guildId = prefs.getString('guild_id') ?? '';
    categoryId = prefs.getString('category_id') ?? '';
    server.value = (
      guild: prefs.getString('guild_name') ?? '',
      category: prefs.getString('category_name') ?? '',
    );
    isDarkMode = prefs.getBool('is_dark_mode') ?? false;
    languageCode = prefs.getString('language_code') ?? 'en';
    if (storageChannelId.isEmpty && token.isNotEmpty && guildId.isNotEmpty) {
      try {
        storageChannelId = await StorageChannels().ensure(
          StorageChannels.backupName,
          guildId,
          categoryId,
        );
        await prefs.setString('storage_channel', storageChannelId);
      } on DiscordException catch (e) {
        Logger.error('Backup channel is not available: $e');
      }
    }
  }

  /// Seçilen sunucuda eksik kanalları oluşturur ve bağlantıyı kaydeder. Başka bir
  /// yere geçiliyorsa dosya ağacı da oradaki yedekle değişir.
  /// Başarısız olursa [DiscordException] fırlatır; eski ayarlar değişmez.
  static Future<void> connect(String newToken, StorageLocation location) async {
    final client = DiscordClient(token: newToken);
    final channels = await StorageChannels(client).prepare(location);

    if (channels.backupChannelId != storageChannelId) {
      final backup = await BackupChannel(
        client,
        channels.backupChannelId,
      ).pull(SyncedTree.empty(channels.backupChannelId));
      if (backup.messageIds.isNotEmpty || storageChannelId.isNotEmpty) {
        await FileSystemService.instance.replace(backup);
      }
    }

    token = newToken;
    guildId = location.guildId;
    categoryId = channels.categoryId;
    storageChannelId = channels.backupChannelId;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bot_token', await SecureStorageService.encrypt(token));
    await prefs.setString('guild_id', guildId);
    await prefs.setString('category_id', categoryId);
    await prefs.setString('storage_channel', storageChannelId);
    await _saveServer((
      guild: location.guildName,
      category:
          location.isSetUp ? location.categoryName ?? '' : StorageChannels.newCategoryName,
    ));
  }

  /// Bağlı sunucunun adını Discord'dan günceller; ulaşılamazsa kayıtlı ad kalır.
  static Future<void> refreshServer() async {
    if (!isConnected) return;
    try {
      await _saveServer(await StorageChannels().names(guildId, categoryId));
    } on DiscordException catch (e) {
      Logger.warning('Server name could not be read: $e');
    }
  }

  static Future<void> _saveServer(({String guild, String category}) names) async {
    server.value = names;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('guild_name', names.guild);
    await prefs.setString('category_name', names.category);
  }

  static Future<void> saveTheme(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    isDarkMode = value;
    await prefs.setBool('is_dark_mode', value);
  }

  static Future<void> saveLanguage(String code) async {
    final prefs = await SharedPreferences.getInstance();
    languageCode = code;
    await prefs.setString('language_code', code);
  }

  static Future<void> saveTelemetry(bool value) async {
    telemetryEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('telemetry_enabled', value);
  }
}