import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/format.dart';
import 'package:discord_storage/services/logger_service.dart';

/// Uygulamanın kanallarının bulunduğu veya kurulabileceği yer.
class StorageLocation {
  final String guildId;
  final String guildName;

  /// Null: henüz kurulmadı. Boş: kanallar bir kategorinin dışında.
  final String? categoryId;
  final String? categoryName;

  /// Dosya ağacının en son yedeklendiği an.
  final DateTime? lastBackup;

  StorageLocation({
    required this.guildId,
    required this.guildName,
    this.categoryId,
    this.categoryName,
    this.lastBackup,
  });

  bool get isSetUp => categoryId != null;

  bool get isCurrent =>
      SettingsService.isConnected &&
      guildId == SettingsService.guildId &&
      categoryId == SettingsService.categoryId;
}

/// Uygulamanın iki sabit kanalını bulur ve gerekirse oluşturur:
/// dosya ağacının yedeklendiği kanal ve bütün dosyaların yüklendiği ortak kanal.
class StorageChannels {
  static const String backupName = 'discord-storage-main-shard-persistent-data-9b1e';
  static const String uploadName = 'discord-storage-uploads';
  static const String newCategoryName = 'DiscordStorage';
  static const String _topic =
      'DiscordStorage Storage System | Please do not edit or create duplicates.';

  static const int _textChannel = 0;
  static const int _category = 4;

  static const int _viewChannel = 1 << 10;
  static const int _invitePermissions =
      1 << 4 | // Manage Channels
      _viewChannel |
      1 << 11 | // Send Messages
      1 << 15 | // Attach Files
      1 << 16; // Read Message History

  final DiscordClient client;

  StorageChannels([DiscordClient? client]) : client = client ?? DiscordClient();

  /// Botun sunucularında uygulamanın kanallarını adlarından arar. Önce kanalların
  /// bulunduğu yerler, sonra yeni kurulum yapılabilecek sunucular döner.
  Future<List<StorageLocation>> findLocations() async {
    final List<dynamic> guilds = await client.request('GET', '/users/@me/guilds');
    final existing = <StorageLocation>[];
    final available = <StorageLocation>[];
    for (final guild in guilds) {
      final channels = await _channelsOf(guild['id']);
      final categoryIds = {
        for (final channel in channels)
          if (channel['type'] == _textChannel &&
              (channel['name'] == backupName || channel['name'] == uploadName))
            _parentOf(channel),
      };
      if (categoryIds.isEmpty) {
        available.add(StorageLocation(guildId: guild['id'], guildName: guild['name']));
      }
      for (final categoryId in categoryIds) {
        final category = channels.where((channel) => channel['id'] == categoryId).firstOrNull;
        final backup =
            channels
                .where(
                  (channel) =>
                      channel['name'] == backupName && _parentOf(channel) == categoryId,
                )
                .firstOrNull;
        existing.add(
          StorageLocation(
            guildId: guild['id'],
            guildName: guild['name'],
            categoryId: categoryId,
            categoryName: category?['name'],
            lastBackup: dateOfDiscordId(backup?['last_message_id']),
          ),
        );
      }
    }
    return [...existing, ...available];
  }

  /// Bağlı sunucunun ve kategorinin görünen adları.
  Future<({String guild, String category})> names(String guildId, String categoryId) async {
    final guild = await client.request('GET', '/guilds/$guildId');
    final category =
        categoryId.isEmpty ? null : await client.request('GET', '/channels/$categoryId');
    return (guild: guild['name'] as String, category: category?['name'] as String? ?? '');
  }

  /// Botu gerekli izinlerle sunucuya ekleyen (veya yeniden yetkilendiren) link.
  Future<String> inviteUrl() async {
    final application = await client.request('GET', '/applications/@me');
    return 'https://discord.com/oauth2/authorize'
        '?client_id=${application['id']}&scope=bot&permissions=$_invitePermissions';
  }

  /// Eksik kanalları oluşturur; kategorinin ve yedek kanalının kimliğini döndürür.
  Future<({String categoryId, String backupChannelId})> prepare(StorageLocation location) async {
    String? categoryId = location.categoryId;
    List<Map<String, dynamic>>? privateAccess;
    if (categoryId == null) {
      // Sunucudaki diğer üyeler dosyaları görmesin: yalnızca bot erişebilir.
      final bot = await client.request('GET', '/users/@me');
      privateAccess = [
        {'id': location.guildId, 'type': 0, 'deny': '$_viewChannel'},
        {'id': bot['id'], 'type': 1, 'allow': '$_viewChannel'},
      ];
      final category = await client.request(
        'POST',
        '/guilds/${location.guildId}/channels',
        json: {
          'name': newCategoryName,
          'type': _category,
          'permission_overwrites': privateAccess,
        },
      );
      categoryId = category['id'] as String;
    }

    final backupChannelId = await ensure(
      backupName,
      location.guildId,
      categoryId,
      permissionOverwrites: privateAccess,
    );
    try {
      await ensure(
        uploadName,
        location.guildId,
        categoryId,
        permissionOverwrites: privateAccess,
      );
    } on DiscordException catch (e) {
      // Eski dosyalar kategoriyi doldurmuş olabilir. Onlara erişim engellenmesin;
      // yükleme sırasında kanal yeniden denenir.
      if (e.statusCode != 400) rethrow;
      Logger.warning('Upload channel could not be created: $e');
    }
    return (categoryId: categoryId, backupChannelId: backupChannelId);
  }

  /// Kanalı adından bulur, yoksa oluşturur ve kimliğini döndürür.
  Future<String> ensure(
    String name,
    String guildId,
    String categoryId, {
    List<Map<String, dynamic>>? permissionOverwrites,
  }) async {
    final existing = await find(name, guildId, categoryId);
    if (existing.isNotEmpty) return existing.first;

    Logger.info('"$name" channel not found. Creating a new one...');
    final created = await client.request(
      'POST',
      '/guilds/$guildId/channels',
      json: {
        'name': name,
        'type': _textChannel,
        'topic': _topic,
        if (categoryId.isNotEmpty) 'parent_id': categoryId,
        if (permissionOverwrites != null) 'permission_overwrites': permissionOverwrites,
      },
    );
    return created['id'] as String;
  }

  /// Kategoride bu ada sahip kanalların kimlikleri, en eskisi önce.
  Future<List<String>> find(String name, String guildId, String categoryId) async {
    final ids = [
      for (final channel in await _channelsOf(guildId))
        if (channel['type'] == _textChannel &&
            channel['name'] == name &&
            _parentOf(channel) == categoryId)
          channel['id'] as String,
    ];
    return ids..sort((a, b) => int.parse(a).compareTo(int.parse(b)));
  }

  Future<List<dynamic>> _channelsOf(String guildId) async =>
      await client.request('GET', '/guilds/$guildId/channels') as List<dynamic>;

  String _parentOf(dynamic channel) => channel['parent_id'] as String? ?? '';
}
