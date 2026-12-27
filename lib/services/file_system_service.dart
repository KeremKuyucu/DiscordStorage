import 'dart:convert';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/backup_channel.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/tree_merge.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/services/logger_service.dart';

/// Dosya ağacı. Uygulama tek bir ağaç ([instance]) kullanır; böylece bir ekranda
/// yapılan değişiklik, o sırada biten bir yüklemenin üzerine yazmaz.
class FileSystemService extends ChangeNotifier {
  static final FileSystemService instance = FileSystemService();

  static const String _treeKey = 'fileSystem';
  static const String _syncedKey = 'syncedFileSystem';

  final DiscordClient client;
  Map<String, dynamic> fileSystem = emptyTree();

  /// Süren eşitleme ve o sürerken gelen yeni değişiklik.
  Future<void>? _syncing;
  bool _changed = false;

  FileSystemService([DiscordClient? client]) : client = client ?? DiscordClient();

  static Map<String, dynamic> emptyTree() => {
    'type': 'folder',
    'children': <String, dynamic>{},
  };

  Map<String, dynamic>? getNodeAt(List<String> path) {
    Map<String, dynamic> current = fileSystem;
    for (final segment in path) {
      if (current['type'] != 'folder' ||
          !(current['children'] as Map).containsKey(segment)) {
        Logger.error('Node not found: $segment');
        return null;
      }
      current = current['children'][segment];
    }
    return current;
  }

  void createFolder(List<String> path, String name) {
    final node = getNodeAt(path);
    if (node == null || node['type'] != 'folder') {
      Logger.error('Folder creation failed. Invalid path.');
      return;
    }
    node['children'][name] = {
      'type': 'folder',
      'children': <String, dynamic>{},
    };
    Logger.info('Folder created: $name');
  }

  bool renameItem(List<String> path, String oldName, String newName) {
    final node = getNodeAt(path);
    if (node == null || node['type'] != 'folder') {
      Logger.error('Rename failed. Invalid path.');
      return false;
    }

    final children = node['children'] as Map<String, dynamic>;

    if (!children.containsKey(oldName)) {
      Logger.error('Item to rename not found: $oldName');
      return false;
    }

    if (children.containsKey(newName)) {
      Logger.error('New name already in use: $newName');
      return false;
    }

    final item = children.remove(oldName)!;
    children[newName] = item;

    // If it's a file, update the internal name as well (optional)
    if (item['type'] == 'file') {
      item['name'] = newName;
    }

    Logger.info('Item renamed: $oldName -> $newName');
    return true;
  }

  List<String> listItemNames(List<String> path) {
    final node = getNodeAt(path);
    if (node == null || node['type'] != 'folder') {
      Logger.error('Listing failed. Invalid path.');
      return [];
    }
    final children = node['children'] as Map;
    return children.keys.map((e) => e.toString()).toList();
  }

  bool idExistsInTree(Map<String, dynamic> node, String id) {
    if (node['type'] == 'file' && node['id'] == id) {
      return true;
    } else if (node['type'] == 'folder' && node.containsKey('children')) {
      final children = node['children'] as Map<String, dynamic>;
      for (final child in children.values) {
        if (idExistsInTree(child, id)) {
          return true;
        }
      }
    }
    return false;
  }

  /// [name] bu klasörde kullanılıyorsa "ad (2).uzantı" biçiminde boş bir ad bulur.
  String uniqueName(List<String> path, String name) {
    final children = getNodeAt(path)?['children'] as Map? ?? const {};
    return uniqueNameIn(children, name);
  }

  /// [channelId] yalnızca ortak kanaldaki dosyalarda verilir (bkz. StoredFileService).
  void createFile(List<String> path, String name, String id, {String? channelId, int? size}) {
    if (idExistsInTree(fileSystem, id)) {
      Logger.error('A file with the same id already exists, file not created.');
      return;
    }

    final node = getNodeAt(path);
    if (node == null || node['type'] != 'folder') {
      Logger.error('File creation failed. Invalid path.');
      return;
    }

    final children = node['children'] as Map<String, dynamic>;
    if (children.containsKey(name)) {
      Logger.error('A file or folder with the same name already exists.');
      return;
    }

    // Uzantıyı otomatik al
    final extension = name.contains('.') ? name.split('.').last.toLowerCase() : '';

    node['children'][name] = {
      'type': 'file',
      'id': id,
      if (channelId != null) 'channelId': channelId,
      'name': name,
      'extension': extension,
      if (size != null) 'size': size,
    };

    Logger.info('File created: $name');
  }

  void deleteItem(List<String> path, String name) {
    // Silme işleminin yapılacağı ana klasörü bul
    final parentNode = getNodeAt(path);
    if (parentNode == null || parentNode['type'] != 'folder') {
      Logger.error('Delete operation failed. Invalid parent path.');
      return;
    }

    final parentChildren = parentNode['children'] as Map<String, dynamic>;
    final itemToDelete = parentChildren[name];

    // Silinecek öğe bulunamadıysa hata ver
    if (itemToDelete == null) {
      Logger.error('Item to delete not found: $name');
      return;
    }

    // --- EĞER SİLİNECEK ÖĞE BİR DOSYA İSE ---
    if (itemToDelete['type'] == 'file') {
      parentChildren.remove(name);
      Logger.info('File deleted: $name');
      return;
    }

    // --- EĞER SİLİNECEK ÖĞE BİR KLASÖR İSE (YENİ MANTIK) ---
    if (itemToDelete['type'] == 'folder') {
      final folderChildren = itemToDelete['children'] as Map<String, dynamic>;
      parentChildren.remove(name);

      // Klasörün içi doluysa, içindekileri ana klasöre taşı
      if (folderChildren.isNotEmpty) {
        Logger.info('Folder "$name" is not empty. Moving its contents to the parent directory...');

        // Klasörün içindeki her bir öğe için döngü başlat
        for (var entry in folderChildren.entries) {
          // Ana klasörde aynı isim varsa öğe kaybolmasın, yeni bir adla taşınsın
          final childName = uniqueName(path, entry.key);
          final childNode = entry.value;
          if (childNode['type'] == 'file') {
            childNode['name'] = childName;
          }
          parentChildren[childName] = childNode;
          Logger.info('Moved "$childName" to parent directory.');
        }
      }

      Logger.info('Folder deleted: $name');
    }
  }

  /// Öğeyi taşır, taşındıysa true döner. Klasör kendi içine taşınmaz ve hedefteki
  /// aynı isimli öğenin üzerine yazılmaz; bu durumlarda ağaç değişmez.
  bool moveItem(List<String> fromPath, String name, List<String> toPath) {
    final fromNode = getNodeAt(fromPath);
    final toNode = getNodeAt(toPath);
    if (fromNode == null || toNode == null || toNode['type'] != 'folder') {
      Logger.error('Move operation failed. Invalid path.');
      return false;
    }
    if (!fromNode['children'].containsKey(name)) {
      Logger.error('Item to move not found: $name');
      return false;
    }
    final itemPath = [...fromPath, name];
    if (listEquals(toPath.take(itemPath.length).toList(), itemPath)) {
      Logger.error('Cannot move "$name" into itself.');
      return false;
    }
    if (toNode['children'].containsKey(name)) {
      Logger.error('Cannot move "$name". The target already has an item with this name.');
      return false;
    }
    toNode['children'][name] = fromNode['children'].remove(name);
    Logger.info('Item moved: $name');
    return true;
  }

  /// Ağacı bu cihaza ve Discord'daki yedek kanalına kaydeder. Kayıt sürerken
  /// yapılan değişiklikler arkasından tek seferde kaydedilir. Discord'a
  /// ulaşılamazsa değişiklikler bu cihazda kalır ve sonraki eşitlemede gönderilir.
  Future<void> save() {
    _changed = true;
    notifyListeners();
    return _syncing ??= _sync();
  }

  /// Bu cihazda kayıtlı ağacı açar; Discord'a bağlanmaz.
  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_treeKey);
    // Kayıt sürüyorsa bellekteki ağaç daha yenidir.
    if (saved == null || _syncing != null) return;
    fileSystem = jsonDecode(saved);
    notifyListeners();
  }

  /// Kayıtlı ağacı açar ve diğer cihazların Discord'daki değişikliklerini ekler.
  Future<void> load() async {
    await _syncing;
    await restore();
    await (_syncing ??= _sync());
  }

  /// Başka bir sunucuya geçilince ağacı değiştirir; Discord'a yazmaz.
  Future<void> replace(SyncedTree synced) async {
    await _syncing;
    fileSystem = synced.tree;
    await _saveLocally(synced);
    notifyListeners();
  }

  Future<void> _sync() async {
    try {
      bool sent;
      do {
        final changed = _changed;
        _changed = false;
        sent = false;
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString(_syncedKey);
        final channelId = SettingsService.storageChannelId;
        SyncedTree? synced = saved == null ? null : SyncedTree.decode(saved);
        if (synced?.channelId != channelId) synced = null;
        // Hiç eşitlenmemiş bir ağaç değiştiyse Discord'dakiyle birleştirilir.
        if (changed) synced ??= SyncedTree.empty(channelId);
        await _saveLocally(synced);
        if (!SettingsService.isConnected) continue;
        try {
          sent = await _exchange(BackupChannel(client, channelId), synced);
        } catch (e) {
          Logger.error('File system could not be synced with Discord: $e');
        }
      } while (_changed || sent);
    } finally {
      _syncing = null;
    }
  }

  /// Discord'daki değişiklikleri alır, bu cihazdakileri gönderir. Yedek
  /// gönderildiyse true döner; o sırada başka bir cihaz da yazmış olabileceği
  /// için kanala yeniden bakılmalıdır.
  Future<bool> _exchange(BackupChannel channel, SyncedTree? synced) async {
    final latest = await channel.pull(synced ?? SyncedTree.empty(channel.id));
    if (synced == null && latest.messageIds.isEmpty) return false;

    final merged =
        synced == null ? latest.tree : mergeTrees(synced.tree, fileSystem, latest.tree);
    final json = jsonEncode(merged);
    if (json != jsonEncode(fileSystem)) {
      fileSystem = merged;
      Logger.info('File system updated from Discord.');
      notifyListeners();
    }
    await _saveLocally(latest);
    if (json == latest.json && latest.messageIds.length < 2) return false;

    final sent = await channel.push(json, latest.messageIds);
    await _saveLocally(sent);
    Logger.info('File system backup uploaded.');
    return true;
  }

  Future<void> _saveLocally(SyncedTree? synced) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_treeKey, jsonEncode(fileSystem));
    if (synced != null) await prefs.setString(_syncedKey, synced.encode());
  }
}
