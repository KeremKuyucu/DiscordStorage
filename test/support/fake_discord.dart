import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/storage_channels.dart';

class FakeMessage {
  final String id;
  String content;
  List<int>? file;
  FakeMessage(this.id, this.content, this.file);
}

/// Sunucu, kanal ve mesajları bellekte tutan sahte Discord; ağa çıkmaz.
class FakeDiscord {
  static const String token = 'test-token';

  /// Parça numarası -> o parçaya sırayla verilecek hata kodları.
  final Map<int, List<int>> partErrors = {};

  /// Doluysa kanaldaki mesajları okuma istekleri bu kodla reddedilir.
  int? readMessagesError;

  /// Doluysa yeni kanal açma istekleri bu kodla reddedilir.
  int? createChannelError;

  /// Bundan büyük dosyalar Discord'daki gibi reddedilir.
  int maxFileSize = 1 << 30;

  /// Bir sonraki dosya ağacı yedeği kaydedilmeden hemen önce bir kez çalışır.
  void Function()? beforeBackup;

  /// Okunması 403 ile reddedilen mesajlar.
  final Set<String> unreadable = {};

  /// Paylaşım sitesine gönderilen link listeleri.
  final List<String> shared = [];

  /// Doğruysa hiçbir isteğe yanıt verilmez.
  bool offline = false;

  /// Gelen isteklerin sayısı (CDN dahil).
  int requests = 0;

  final List<Map<String, dynamic>> guilds = [];
  final Map<String, Map<String, dynamic>> channels = {};
  final Map<String, List<FakeMessage>> messages = {};
  int _nextId = 1001;

  String _newId() => '${_nextId++}';

  Future<T> run<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => MockClient(_handle));

  String addGuild(String name) {
    final id = _newId();
    guilds.add({'id': id, 'name': name});
    return id;
  }

  String addChannel(String guildId, String name, {int type = 0, String? parentId, Object? overwrites}) {
    final id = _newId();
    channels[id] = {
      'id': id,
      'guild_id': guildId,
      'name': name,
      'type': type,
      'parent_id': parentId,
      'permission_overwrites': overwrites,
    };
    messages[id] = [];
    return id;
  }

  String addMessage(String channelId, String content, {List<int>? file}) {
    final id = _newId();
    messages[channelId]!.add(FakeMessage(id, content, file));
    return id;
  }

  /// Bir sunucu, kategori ve yedek kanalı kurar, ayarları bunlara bağlar ve
  /// önceki testten kalan ağacı temizler.
  void connectSettings() {
    FileSystemService.instance.fileSystem = FileSystemService.emptyTree();
    final guildId = addGuild('Sunucu');
    final categoryId = addChannel(guildId, 'depo', type: 4);
    SettingsService.token = token;
    SettingsService.guildId = guildId;
    SettingsService.categoryId = categoryId;
    SettingsService.storageChannelId = addChannel(
      guildId,
      StorageChannels.backupName,
      parentId: categoryId,
    );
  }

  /// v0.5.0 düzeninde, kendi kanalında duran bir dosya oluşturur.
  String addLegacyFile(String name, List<int> bytes, String hash) {
    final channelId = addChannel(
      SettingsService.guildId,
      name,
      parentId: SettingsService.categoryId,
    );
    final part = addMessage(channelId, 'File Part: 1', file: bytes);
    final manifest = addMessage(
      channelId,
      '',
      file: utf8.encode(
        '1\n$name\n$hash\nhttps://discord.com/api/webhooks/1/x\n'
        '${jsonEncode({'partNo': 1, 'channelId': channelId, 'messageId': part})}\n',
      ),
    );
    addMessage(
      channelId,
      jsonEncode({'channelId': channelId, 'fileName': name, 'messageId': manifest}),
    );
    return channelId;
  }

  List<String> channelIds(String name) => [
    for (final channel in channels.values)
      if (channel['name'] == name) channel['id'],
  ];

  /// Yükleme kanalındaki mesajların metinleri.
  List<String> get uploads => [
    for (final id in channelIds(StorageChannels.uploadName))
      for (final message in messages[id]!) message.content,
  ];

  /// Yedek kanalındaki son dosya ağacı.
  Map<String, dynamic>? get savedTree {
    final saved = messages[SettingsService.storageChannelId]!;
    return saved.isEmpty ? null : jsonDecode(utf8.decode(saved.last.file!));
  }

  http.Response _json(int status, Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  Map<String, dynamic> _messageJson(String channelId, FakeMessage message) => {
    'id': message.id,
    'channel_id': channelId,
    'content': message.content,
    'attachments': [
      if (message.file != null)
        {'id': 'a${message.id}', 'url': 'https://cdn.test/$channelId/${message.id}'},
    ],
  };

  Future<http.Response> _handle(http.Request request) async {
    requests++;
    if (offline) return _json(400, {});
    final url = request.url;
    if (url.host == 'cdn.test') {
      final [channelId, messageId] = url.pathSegments;
      final message = messages[channelId]?.where((m) => m.id == messageId).firstOrNull;
      return message == null
          ? http.Response('', 404)
          : http.Response.bytes(message.file!, 200);
    }
    if (url.host == 'discordstorage-share.vercel.app') {
      shared.add(utf8.decode(_parseMultipart(request).$2));
      return _json(200, {'fileId': '${9000 + shared.length}'});
    }
    if (request.headers['Authorization'] != 'Bot $token') {
      return _json(401, {'message': '401: Unauthorized'});
    }

    final notFound = _json(404, {'message': 'Not Found'});
    switch ((request.method, url.pathSegments.skip(2).toList())) {
      case ('GET', ['users', '@me']):
        return _json(200, {'id': '42'});
      case ('GET', ['applications', '@me']):
        return _json(200, {'id': '77'});
      case ('GET', ['users', '@me', 'guilds']):
        return _json(200, guilds);
      case ('GET', ['guilds', final guildId, 'channels']):
        return _json(200, [
          for (final channel in channels.values)
            if (channel['guild_id'] == guildId)
              {...channel, 'last_message_id': messages[channel['id']]!.lastOrNull?.id},
        ]);
      case ('POST', ['guilds', final guildId, 'channels']):
        if (createChannelError != null) return _json(createChannelError!, {});
        final json = jsonDecode(request.body);
        final id = addChannel(
          guildId,
          json['name'],
          type: json['type'],
          parentId: json['parent_id'],
          overwrites: json['permission_overwrites'],
        );
        return _json(201, channels[id]!);
      case ('GET', ['guilds', final guildId]):
        final guild = guilds.where((guild) => guild['id'] == guildId).firstOrNull;
        return guild == null ? notFound : _json(200, guild);
      case (final method, ['channels', final channelId]):
        if (!channels.containsKey(channelId)) return notFound;
        if (method == 'GET') return _json(200, channels[channelId]!);
        if (method == 'DELETE') {
          messages.remove(channelId);
          return _json(200, channels.remove(channelId)!);
        }
        channels[channelId]!['name'] = jsonDecode(request.body)['name'];
        return _json(200, channels[channelId]!);
      case ('GET', ['channels', final channelId, 'messages']):
        if (!channels.containsKey(channelId)) return notFound;
        if (readMessagesError != null) return _json(readMessagesError!, {});
        final before = int.parse(url.queryParameters['before'] ?? '999999999');
        final limit = int.parse(url.queryParameters['limit'] ?? '50');
        return _json(200, [
          for (final message
              in messages[channelId]!.reversed
                  .where((m) => int.parse(m.id) < before)
                  .take(limit))
            _messageJson(channelId, message),
        ]);
      case ('POST', ['channels', final channelId, 'messages']):
        if (!channels.containsKey(channelId)) return notFound;
        final (content, file) = _parseMultipart(request);
        final part = RegExp(r'^File Part: (\d+)$').firstMatch(content)?.group(1);
        final errors = partErrors[int.parse(part ?? '0')] ?? [];
        if (errors.isNotEmpty) return _json(errors.removeAt(0), {'retry_after': 0.001});
        if (file.length > maxFileSize) {
          return _json(413, {'message': 'Request entity too large', 'code': 40005});
        }
        if (channelId == SettingsService.storageChannelId) {
          final hook = beforeBackup;
          beforeBackup = null;
          hook?.call();
        }
        addMessage(channelId, content, file: file);
        return _json(200, _messageJson(channelId, messages[channelId]!.last));
      case (final method, ['channels', final channelId, 'messages', final messageId]):
        final list = messages[channelId] ?? [];
        final message = list.where((m) => m.id == messageId).firstOrNull;
        if (message == null) return notFound;
        if (method == 'GET' && unreadable.contains(messageId)) return _json(403, {});
        if (method == 'DELETE') {
          list.remove(message);
          return http.Response('', 204);
        }
        if (method == 'PATCH') {
          final json = jsonDecode(request.body);
          message.content = json['content'];
          // Listelenmeyen ek silinir.
          final List<dynamic> kept = json['attachments'] ?? [];
          if (!kept.any((attachment) => attachment['id'] == 'a$messageId')) message.file = null;
        }
        return _json(200, _messageJson(channelId, message));
    }
    return notFound;
  }

  (String, List<int>) _parseMultipart(http.Request request) {
    final boundary = RegExp(r'boundary=(.+)$').firstMatch(request.headers['content-type']!)![1]!;
    String content = '';
    List<int> file = [];
    for (final section in latin1.decode(request.bodyBytes).split('--$boundary').skip(1)) {
      final split = section.indexOf('\r\n\r\n');
      if (split < 0) continue;
      final header = section.substring(0, split);
      final body = latin1.encode(section.substring(split + 4, section.length - 2));
      if (header.contains('name="content"')) content = utf8.decode(body);
      if (header.contains('name="files[0]"') || header.contains('name="file"')) {
        // Discord resimlerin EXIF gibi bilgilerini siler.
        final isImage = RegExp(r'filename="[^"]*\.(jpe?g|png|webp)"', caseSensitive: false);
        file = isImage.hasMatch(header) ? body.sublist(1) : body;
      }
    }
    return (content, file);
  }
}
