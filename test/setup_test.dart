import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/screens/settings/screen.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'package:discord_storage/services/transfers.dart';
import 'support/fake_discord.dart';

void main() {
  late FakeDiscord discord;

  setUpAll(Logger.disableFileOutput);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    discord = FakeDiscord();
    SettingsService.token = '';
    SettingsService.guildId = '';
    SettingsService.categoryId = '';
    SettingsService.storageChannelId = '';
    SettingsService.server.value = (guild: '', category: '');
    FileSystemService.instance.fileSystem = FileSystemService.emptyTree();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> save(WidgetTester tester, {String token = FakeDiscord.token}) async {
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' $token ');
    await tester.tap(find.text('[connect]'));
    await settle(tester);
  }

  testWidgets('tek sunucuda gizli kategori ve iki kanal oluşturulur', (tester) async {
    await discord.run(() async {
      final guild = discord.addGuild('Ev');
      await save(tester);

      expect(find.text('Ev'), findsOneWidget);
      expect(find.textContaining('DiscordStorage'), findsOneWidget);
      final [category, backup, upload] = discord.channels.values.toList();
      expect(category['type'], 4);
      expect(backup['name'], StorageChannels.backupName);
      expect(upload['name'], StorageChannels.uploadName);
      for (final channel in [category, backup, upload]) {
        expect(channel['permission_overwrites'], [
          {'id': guild, 'type': 0, 'deny': '1024'},
          {'id': '42', 'type': 1, 'allow': '1024'},
        ]);
      }
      expect([backup['parent_id'], upload['parent_id']], [category['id'], category['id']]);
      expect(SettingsService.token, FakeDiscord.token);
      expect(SettingsService.guildId, guild);
      expect(SettingsService.categoryId, category['id']);
      expect(SettingsService.storageChannelId, backup['id']);

      // Tekrar kaydetmek yeni kanal açmaz
      await save(tester);
      expect(discord.channels, hasLength(3));
    });
  });

  testWidgets('var olan kurulum diğer sunucular arasından sorulmadan bulunur', (tester) async {
    await discord.run(() async {
      discord.addGuild('Başka');
      final guild = discord.addGuild('Depo');
      final category = discord.addChannel(guild, 'eski kategori', type: 4);
      final backup = discord.addChannel(guild, StorageChannels.backupName, parentId: category);
      await save(tester);

      expect(SettingsService.guildId, guild);
      expect(SettingsService.categoryId, category);
      expect(SettingsService.storageChannelId, backup);
      expect(discord.channelIds(StorageChannels.uploadName), hasLength(1));
    });
  });

  testWidgets('eski dosyalar kategoriyi doldurduysa yine bağlanılır', (tester) async {
    await discord.run(() async {
      final guild = discord.addGuild('Depo');
      final category = discord.addChannel(guild, 'dolu', type: 4);
      final backup = discord.addChannel(guild, StorageChannels.backupName, parentId: category);
      discord.createChannelError = 400;
      await save(tester);
      expect(SettingsService.storageChannelId, backup);
    });
  });

  testWidgets('birden fazla sunucu varsa sorulur', (tester) async {
    await discord.run(() async {
      discord.addGuild('Birinci');
      final second = discord.addGuild('İkinci');
      await save(tester);
      expect(discord.channels, isEmpty);

      await tester.tap(find.text('İkinci'));
      await settle(tester);
      expect(SettingsService.guildId, second);
      expect(discord.channels.values.every((c) => c['guild_id'] == second), isTrue);
    });
  });

  testWidgets('aynı sunucuda iki kategori varsa kategorisiyle sorulur', (tester) async {
    await discord.run(() async {
      final guild = discord.addGuild('Depo');
      for (final name in ['birinci', 'ikinci']) {
        final category = discord.addChannel(guild, name, type: 4);
        discord.addChannel(guild, StorageChannels.backupName, parentId: category);
      }
      await save(tester);
      expect(SettingsService.token, isEmpty);

      await tester.tap(find.textContaining('ikinci'));
      await settle(tester);
      expect(discord.channels[SettingsService.categoryId]!['name'], 'ikinci');
      expect(SettingsService.server.value, (guild: 'Depo', category: 'ikinci'));

      // Seçim hatırlanır, yeniden bağlanınca sorulmaz
      await save(tester);
      expect(find.text('[chooseServer]'), findsNothing);
    });
  });

  group('sunucu değiştirme', () {
    Map<String, dynamic> tree(String name) =>
        FileSystemService.emptyTree()..['children'][name] = {'type': 'file', 'id': name};
    Iterable<dynamic> names() => FileSystemService.instance.fileSystem['children'].keys;

    late String oldGuild;
    late String oldBackup;

    /// "Eski" sunucuya bağlanır ve Ayarlar'da sunucu seçimini açar.
    Future<void> openChooser(WidgetTester tester) async {
      oldGuild = discord.addGuild('Eski');
      final category = discord.addChannel(oldGuild, 'depo', type: 4);
      oldBackup = discord.addChannel(oldGuild, StorageChannels.backupName, parentId: category);
      discord.addMessage(oldBackup, '', file: utf8.encode(jsonEncode(tree('eski.txt'))));
      await save(tester);
      expect(names(), ['eski.txt']);
      await tester.tap(find.text('[changeServer]'));
      await settle(tester);
    }

    testWidgets('dosya listesi yeni sunucunun yedeğiyle değişir', (tester) async {
      await discord.run(() async {
        final guild = discord.addGuild('Yeni');
        final category = discord.addChannel(guild, 'depo', type: 4);
        final backup = discord.addChannel(guild, StorageChannels.backupName, parentId: category);
        discord.addMessage(backup, '', file: utf8.encode(jsonEncode(tree('yeni.txt'))));
        // Eski sunucunun kurulumu sonradan eklendiği için iki seçenek sorulur
        oldGuild = discord.addGuild('Eski');
        final oldCategory = discord.addChannel(oldGuild, 'depo', type: 4);
        oldBackup = discord.addChannel(
          oldGuild,
          StorageChannels.backupName,
          parentId: oldCategory,
        );
        discord.addMessage(oldBackup, '', file: utf8.encode(jsonEncode(tree('eski.txt'))));
        await save(tester);
        await tester.tap(find.text('Eski'));
        await settle(tester);
        expect(names(), ['eski.txt']);

        await tester.tap(find.text('[changeServer]'));
        await settle(tester);
        expect(find.text('[currentlyUsed]'), findsOneWidget);
        await tester.tap(find.text('Yeni'));
        await settle(tester);
        expect(SettingsService.guildId, guild);
        expect(names(), ['yeni.txt']);
        // İki sunucunun yedeğine de yazılmadı
        expect(discord.messages[backup], hasLength(1));
        expect(discord.messages[oldBackup], hasLength(1));
      });
    });

    testWidgets('yeni kurulum boş listeyle başlar', (tester) async {
      await discord.run(() async {
        final guild = discord.addGuild('Yeni');
        await openChooser(tester);
        await tester.tap(find.text('Yeni'));
        await settle(tester);
        expect(SettingsService.guildId, guild);
        expect(names(), isEmpty);
      });
    });

    testWidgets('yedek okunamazsa eski bağlantı ve liste kalır', (tester) async {
      await discord.run(() async {
        discord.addGuild('Yeni');
        await openChooser(tester);
        discord.readMessagesError = 403;
        await tester.tap(find.text('Yeni'));
        await settle(tester);
        expect(SettingsService.guildId, oldGuild);
        expect(SettingsService.storageChannelId, oldBackup);
        expect(names(), ['eski.txt']);
      });
    });

    testWidgets('aktarım sürerken değiştirilemez', (tester) async {
      await discord.run(() async {
        await openChooser(tester);
        await tester.tap(find.text('[cancel]'));
        await settle(tester);
        final upload = Completer<String?>();
        Transfers.instance.run(TransferKind.upload, 'a', (_) => upload.future);
        await tester.tap(find.text('[changeServer]'));
        await settle(tester);
        expect(find.text('[chooseServer]'), findsNothing);
        expect(find.text('[waitForTransfers]'), findsOneWidget);
        upload.complete(null);
        await settle(tester);
      });
    });
  });

  testWidgets('listede olmayan dosyalar bir kez eklenir', (tester) async {
    await discord.run(() async {
      discord.connectSettings();
      final channel = discord.addChannel(
        SettingsService.guildId,
        StorageChannels.uploadName,
        parentId: SettingsService.categoryId,
      );
      for (int i = 0; i < 2; i++) {
        discord.addMessage(channel, StoredFileService.manifestContent('a.txt', 1), file: [1]);
      }
      discord.addLegacyFile('eski.txt', [1], 'hash');
      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));

      await tester.tap(find.text('[find]'));
      await settle(tester);
      expect(find.text('3 [filesFound]'), findsOneWidget);
      expect(discord.savedTree!['children'].keys, ['eski.txt', 'a.txt', 'a (2).txt']);

      await tester.tap(find.text('[find]'));
      await settle(tester);
      expect(find.text('[noMissingFiles]'), findsOneWidget);
      expect(discord.messages[SettingsService.storageChannelId], hasLength(1));
    });
  });

  testWidgets('sunucu yoksa veya izin eksikse davet linki gösterilir', (tester) async {
    const link = 'https://discord.com/oauth2/authorize?client_id=77&scope=bot&permissions=101392';
    await discord.run(() async {
      await save(tester);
      expect(find.text(link), findsOneWidget);
      expect(find.textContaining('inviteBot'), findsOneWidget);
      await tester.tap(find.textContaining('close'));
      await settle(tester);

      discord.addGuild('Ev');
      discord.createChannelError = 403;
      await save(tester);
      expect(find.textContaining('botNeedsPermission'), findsOneWidget);
      expect(SettingsService.token, isEmpty);
    });
  });

  testWidgets('geçersiz token kaydedilmez', (tester) async {
    await discord.run(() async {
      discord.addGuild('Ev');
      await save(tester, token: 'wrong');
      expect(find.textContaining('tokenInvalid'), findsOneWidget);
      expect(SettingsService.token, isEmpty);
      expect(discord.channels, isEmpty);
    });
  });
}
