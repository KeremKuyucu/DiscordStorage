import 'dart:convert';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/tree_merge.dart';
import 'package:http/http.dart' as http;

/// Bu cihazın yedek kanalında en son gördüğü ağaç ve onu taşıyan mesajlar.
/// Kanalda ayrı kalmış yedekler varsa birden fazla mesaj olur.
class SyncedTree {
  final String channelId;
  final List<String> messageIds;
  final String json;

  const SyncedTree(this.channelId, this.messageIds, this.json);

  const SyncedTree.empty(String channelId)
    : this(channelId, const [], '{"type":"folder","children":{}}');

  factory SyncedTree.decode(String text) {
    final Map<String, dynamic> saved = jsonDecode(text);
    return SyncedTree(saved['channelId'], [...saved['messageIds']], saved['tree']);
  }

  String encode() =>
      jsonEncode({'channelId': channelId, 'messageIds': messageIds, 'tree': json});

  Tree get tree => jsonDecode(json);
}

/// Dosya ağacının yedeklendiği kanal. Her yedek, hangi yedeklerin üzerine
/// yazıldığını `parents` ile belirtir; böylece iki cihazın birbirini görmeden
/// yazdığı yedekler sonradan birleştirilebilir.
class BackupChannel {
  final DiscordClient client;
  final String id;

  BackupChannel(this.client, this.id);

  /// [seen] sonrasında yazılan yedekleri okuyup birleştirir. Kanala veya bir
  /// yedeğe ulaşılamazsa [DiscordException] fırlatır.
  Future<SyncedTree> pull(SyncedTree seen) async {
    final List<dynamic> messages = await client.request('GET', '/channels/$id/messages?limit=50');
    // Yeniden eskiye
    final urls = <String, String>{
      for (final message in messages)
        if ((message['attachments'] as List).isNotEmpty)
          message['id']: message['attachments'][0]['url'],
    };
    if (urls.isEmpty) return seen;

    final ids = urls.keys.toList();
    final parents = <String, List<String>>{
      for (final message in messages)
        if (urls.containsKey(message['id']))
          // Önceki sürümlerin yedekleri birbirini izler.
          message['id']:
              _parentsIn(message['content']) ??
              ids.skip(ids.indexOf(message['id']) + 1).take(1).toList(),
    };
    final replaced = parents.values.expand((ids) => ids).toSet();
    final oldest = int.parse(ids.last);

    var tree = seen.tree;
    var seenIds = seen.messageIds;
    for (final id in ids.reversed) {
      if (replaced.contains(id) || seenIds.contains(id)) continue;
      final backup = await _download(urls[id]!);
      final history = _history([id], parents);
      bool isIncluded(String seenId) =>
          history.contains(seenId) || int.parse(seenId) < oldest;

      if (backup != null) {
        var base = tree;
        if (!seenIds.every(isIncluded)) {
          // Bu yedek, gördüklerimiz bilinmeden yazılmış; ikisinin ortak atası bulunur.
          final shared = _history(seenIds, parents).intersection(history);
          final ancestor = ids.where(shared.contains).firstOrNull;
          base = (ancestor == null ? null : await _download(urls[ancestor]!)) ??
              SyncedTree.empty(id).tree;
        }
        tree = mergeTrees(base, tree, backup);
      }
      seenIds = [...seenIds.where((seenId) => !isIncluded(seenId)), id];
    }
    return SyncedTree(id, seenIds, jsonEncode(tree));
  }

  /// [json] ağacını [parents] yedeklerinin üzerine yazar.
  Future<SyncedTree> push(String json, List<String> parents) async {
    final message = await client.sendText(
      id,
      'filesystem.txt',
      json,
      content: jsonEncode({'type': 'backup', 'parents': parents}),
    );
    return SyncedTree(id, [message.messageId], json);
  }

  List<String>? _parentsIn(String content) {
    try {
      return [...jsonDecode(content)['parents']];
    } catch (_) {
      return null;
    }
  }

  /// [ids] ve onlardan önceki bütün yedekler.
  Set<String> _history(List<String> ids, Map<String, List<String>> parents) {
    final history = <String>{};
    final waiting = [...ids];
    while (waiting.isNotEmpty) {
      final id = waiting.removeLast();
      if (history.add(id)) waiting.addAll(parents[id] ?? const []);
    }
    return history;
  }

  /// Dosya bir ağaç değilse null.
  Future<Tree?> _download(String url) async {
    final http.Response response;
    try {
      response = await http.get(Uri.parse(url));
    } catch (e) {
      throw DiscordException('Backup download failed: $e');
    }
    if (response.statusCode != 200) {
      throw DiscordException('Backup download failed.', statusCode: response.statusCode);
    }
    try {
      final Tree tree = jsonDecode(utf8.decode(response.bodyBytes));
      if (tree['type'] == 'folder') return tree;
    } catch (e) {
      Logger.error('Unreadable backup: $e');
    }
    return null;
  }
}
