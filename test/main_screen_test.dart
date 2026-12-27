import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/main.dart';
import 'package:discord_storage/screens/main/preview_dialog.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/preview_service.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'support/fake_discord.dart';

void main() {
  late Directory cache;

  setUpAll(Logger.disableFileOutput);

  setUp(() {
    cache = Directory.systemTemp.createTempSync('ds_screen_test_');
    PreviewService.instance = PreviewService(directory: cache);
  });

  tearDown(() => cache.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester, {int rounds = 10}) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  // testWidgets ağ isteklerini engeller; ağaç yerel ayarlardan yüklenir.
  Future<void> openWith(WidgetTester tester, Map<String, dynamic> children) async {
    SettingsService.token = 'test';
    SettingsService.storageChannelId = '1';
    FileSystemService.instance.fileSystem = FileSystemService.emptyTree();
    PackageInfo.setMockInitialValues(
      appName: '', packageName: '', version: '0', buildNumber: '', buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({
      'fileSystem': jsonEncode({'type': 'folder', 'children': children}),
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(const DiscordStorage());
      for (int i = 0; i < 100 && find.text(children.keys.first).evaluate().isEmpty; i++) {
        await Future.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
  }

  Future<void> drag(WidgetTester tester, String from, String to) async {
    final gesture = await tester.startGesture(tester.getCenter(find.text(from)));
    await gesture.moveBy(const Offset(25, 0));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text(to).first));
    await tester.pump();
    await gesture.up();
    await tester.pump();
  }

  const notes = {'type': 'folder', 'children': {}};

  testWidgets('kendi üzerine bırakılan klasör listede kalır', (tester) async {
    await openWith(tester, {'photos': notes, 'notes': notes});
    await drag(tester, 'photos', 'photos');
    expect(find.text('photos'), findsOneWidget);
  });

  testWidgets('aynı isimli öğe olan klasöre bırakılan dosya yerinde kalır', (tester) async {
    await openWith(tester, {
      'notes': {'type': 'folder', 'children': {'a.txt': {'type': 'file', 'id': '1'}}},
      'a.txt': {'type': 'file', 'id': '2'},
      'b.txt': {'type': 'file', 'id': '3'},
    });
    await drag(tester, 'a.txt', 'notes');
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.textContaining('moveNameConflict'), findsOneWidget);

    await drag(tester, 'b.txt', 'notes');
    expect(find.text('b.txt'), findsNothing);
  });

  testWidgets('dosya, yoldaki üst klasöre sürüklenir', (tester) async {
    await openWith(tester, {
      'notes': {'type': 'folder', 'children': {'a.txt': {'type': 'file', 'id': '1'}}},
    });
    await tester.tap(find.text('notes'));
    await tester.pump();
    await drag(tester, 'a.txt', '[myFiles]');
    expect(find.text('a.txt'), findsNothing);
    await tester.tap(find.text('[myFiles]'));
    await tester.pump();
    expect(find.text('a.txt'), findsOneWidget);
  });

  testWidgets('var olan klasörün adıyla klasör oluşturulamaz', (tester) async {
    await openWith(tester, {
      'notes': {'type': 'folder', 'children': {'a.txt': {'type': 'file', 'id': '1'}}},
    });
    await tester.tap(find.byIcon(Icons.create_new_folder_outlined));
    await tester.pumpAndSettle();
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(field, 'notes ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('[nameTaken]'), findsOneWidget);
    expect(FileSystemService.instance.listItemNames(['notes']), ['a.txt']);

    await tester.enterText(field, 'yeni');
    await tester.tap(find.text('[create]'));
    await tester.pumpAndSettle();
    expect(find.text('yeni'), findsOneWidget);
  });

  testWidgets('arama bütün klasörlere bakar', (tester) async {
    await openWith(tester, {
      'notes': {'type': 'folder', 'children': {'Rapor.pdf': {'type': 'file', 'id': '1'}}},
      'b.txt': {'type': 'file', 'id': '2'},
    });
    await tester.enterText(find.byType(TextField), 'rapor');
    await tester.pump();
    expect(find.text('Rapor.pdf'), findsOneWidget);
    expect(find.text('[myFiles] / notes'), findsOneWidget);
    expect(find.text('b.txt'), findsNothing);
  });

  testWidgets('menüden silinen dosya Discord\'dan ve listeden kalkar', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: '', packageName: '', version: '0', buildNumber: '', buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    final discord = FakeDiscord()..connectSettings();
    await discord.run(() async {
      final id = discord.addLegacyFile('eski.txt', [1], 'hash');
      final tree = FileSystemService.instance..createFile([], 'eski.txt', id);
      await tester.runAsync(tree.save);
      await tester.pumpWidget(const DiscordStorage());
      await settle(tester);
      // Kenar çubuğundaki ad Discord'dan okunur
      expect(find.text('Sunucu'), findsOneWidget);

      File('${cache.path}/$id').writeAsStringSync('önizleme');
      await tester.tap(find.text('eski.txt'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('[delete]'));
      await settle(tester);
      expect(find.text('[deleteFromListBody]'), findsOneWidget);
      await tester.tap(find.byType(Checkbox));
      await settle(tester);
      expect(find.text('[deleteFromDiscordBody]'), findsOneWidget);
      await tester.tap(find.text('[deleteConfirmation]'));
      await settle(tester);

      expect(discord.channels.containsKey(id), isFalse);
      expect(cache.listSync(), isEmpty);
      expect(discord.savedTree!['children'], isEmpty);
      expect(find.text('[noFiles]'), findsOneWidget);
      expect(find.text('[transferDone]'), findsOneWidget);
      expect(discord.channelIds(StorageChannels.backupName), hasLength(1));
    });
  });

  testWidgets('yeniden denenen paylaşımın linki gösterilir', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: '', packageName: '', version: '0', buildNumber: '', buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    final discord = FakeDiscord()..connectSettings();
    await discord.run(() async {
      final id = discord.addLegacyFile('paylaşılan.txt', [1], 'hash');
      discord.unreadable.add(discord.messages[id]!.first.id);
      final tree = FileSystemService.instance..createFile([], 'paylaşılan.txt', id);
      await tester.runAsync(tree.save);
      await tester.pumpWidget(const DiscordStorage());
      await settle(tester);

      await tester.tap(find.text('paylaşılan.txt'), buttons: kSecondaryButton);
      await settle(tester);
      await tester.tap(find.text('[share]'));
      await settle(tester, rounds: 30);
      expect(find.textContaining('[shareError]'), findsOneWidget);
      expect(find.text('[shareLinkReady]'), findsNothing);

      discord.unreadable.clear();
      await tester.tap(find.text('[retry]'));
      await settle(tester, rounds: 30);
      expect(find.text('[shareLinkReady]'), findsOneWidget);
      expect(find.text('https://discordstorage-share.vercel.app/9001'), findsOneWidget);
    });
  });

  testWidgets('önizleme önbellekten açılır ve oklarla gezilir', (tester) async {
    // 1x1 saydam PNG
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
    );
    File('${cache.path}/1').writeAsBytesSync(png);
    File('${cache.path}/3').writeAsStringSync('ilk satır\nikinci satır');
    File('${cache.path}/4').writeAsStringSync('bozuk resim');
    await openWith(tester, {
      'foto.png': {'type': 'file', 'id': '1'},
      'arsiv.zip': {'type': 'file', 'id': '2'},
      'not.txt': {'type': 'file', 'id': '3'},
      'bozuk.jpg': {'type': 'file', 'id': '4'},
    });

    await tester.tap(find.text('foto.png'));
    await settle(tester);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(PreviewDialog), matching: find.byType(RawImage)),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('ikinci satır'), findsOneWidget);

    await tester.tap(find.byTooltip('[nextFile]'));
    await settle(tester);
    expect(find.text('[previewUnsupported]'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('3 / 3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('3 / 3'), findsNothing);

    // Önizlenemeyen dosyada tıklama menüyü açar.
    await tester.tap(find.text('arsiv.zip'));
    await settle(tester);
    expect(find.text('[download]'), findsOneWidget);
    expect(find.text('[preview]'), findsNothing);
  });

  testWidgets('indirilemeyen önizleme yeniden denenebilir', (tester) async {
    await openWith(tester, {'not.txt': {'type': 'file', 'id': '3', 'channelId': '9'}});
    await tester.tap(find.text('not.txt'));
    // testWidgets ağ isteklerini 400 ile yanıtlar.
    await settle(tester);
    expect(find.text('[previewFailed]'), findsOneWidget);

    File('${cache.path}/3').writeAsStringSync('içerik');
    await tester.tap(find.text('[retry]'));
    await settle(tester);
    expect(find.text('içerik'), findsOneWidget);
  });

  testWidgets('önizleme önbelleği ayarlardan temizlenir', (tester) async {
    File('${cache.path}/1').writeAsBytesSync(List.filled(2048, 0));
    await openWith(tester, {'a.zip': {'type': 'file', 'id': '1'}});
    await settle(tester);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await settle(tester);
    expect(find.text('[previewCache]: 2.0 KB'), findsOneWidget);
    await tester.ensureVisible(find.text('[clear]'));
    await tester.tap(find.text('[clear]'));
    await settle(tester);
    expect(find.text('[previewCache]: 0 B'), findsOneWidget);
    expect(cache.listSync(), isEmpty);
  });

  testWidgets('hakkında penceresi sürümü gösterir ve lisansları açar', (tester) async {
    await openWith(tester, {'a.zip': {'type': 'file', 'id': '1'}});
    await tester.tap(find.byIcon(Icons.info_outline));
    await settle(tester);
    expect(find.text('[version] 0'), findsOneWidget);

    await tester.ensureVisible(find.text('[licenses]'));
    await tester.tap(find.text('[licenses]'));
    await settle(tester);
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    await tester.ensureVisible(find.byTooltip('[close]'));
    await tester.tap(find.byTooltip('[close]'));
    await settle(tester);
    expect(find.text('[version] 0'), findsNothing);
  });

  testWidgets('telefon genişliğinde gezinme altta olur', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await openWith(tester, {
      'uzun_isimli_bir_tatil_fotografi_2026.jpg': {'type': 'file', 'id': '1', 'size': 5000000},
    });
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.tap(find.text('[settings]').last);
    await settle(tester);
    await tester.ensureVisible(find.text('[about]'));
    await tester.tap(find.text('[about]'));
    await settle(tester);
    expect(find.text('[version] 0'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('[close]'));
    await tester.tap(find.byTooltip('[close]'));
    await settle(tester);

    await tester.tap(find.text('[logs]').last);
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
