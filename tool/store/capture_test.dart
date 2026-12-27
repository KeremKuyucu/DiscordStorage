// ignore_for_file: invalid_use_of_visible_for_testing_member
// Tanıtım görselleri için uygulamanın GERÇEK ekranlarını çeker.
//
//   flutter test tool/store/capture_test.dart
//
// Uygulamayı derlemek veya Discord'a bağlanmak gerekmez; örnek dosyalar
// kullanılır. Test ortamı ağ isteklerini engeller, günlük dosyası da
// build/store/logs altına yönlendirilir: gerçek hesaba, ayarlara ve günlüklere
// dokunulmaz. Çıktı: build/store/shots/<dil>/*.png
// Diller:  --dart-define=LANGS=en,tr
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:discord_storage/main.dart';
import 'package:discord_storage/screens/settings/screen.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/localization_service.dart';

const _langs = String.fromEnvironment('LANGS', defaultValue: 'en');
const _size = Size(900, 600);
const _ratio = 2.0;
final _root = GlobalKey();

/// Logger %APPDATA% altına yazar ve Belgeler'deki eski günlüğü siler;
/// çekim sırasında ikisi de build klasörüne yönlendirilir.
base class _SandboxedLogs extends IOOverrides {
  static const _dir = 'build/store/logs';

  @override
  File createFile(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    return super.createFile(
      name.startsWith('app_logs.jsonl') ? '$_dir/$name' : path,
    );
  }

  @override
  Directory createDirectory(String path) => super.createDirectory(
    path.endsWith(r'DiscordStorage\logs') ? _dir : path,
  );
}

Future<void> _loadFonts() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(await File(path).readAsBytes());
  final windows = '${Platform.environment['WINDIR'] ?? r'C:\Windows'}/Fonts';
  final segoe = FontLoader('Segoe UI');
  for (final f in ['segoeui', 'seguisb', 'segoeuib']) {
    segoe.addFont(read('$windows/$f.ttf'));
  }
  await segoe.load();
  final flutter = Platform.environment['FLUTTER_ROOT']!;
  await (FontLoader('MaterialIcons')..addFont(
    read(
      '$flutter/bin/cache/artifacts/material_fonts/'
      'materialicons-regular.otf',
    ),
  )).load();
}

/// Örnek dosya ağacı: değeri harita olanlar klasör, sayı olanlar o boyutta (KB)
/// bir dosyadır. Yüklenme tarihi Discord kimliğinden okunur.
Map<String, dynamic> _folder(Map<String, Object> children) => {
  'type': 'folder',
  'children': {
    for (final (index, MapEntry(:key, :value)) in children.entries.indexed)
      key:
          value is int
              ? {
                'type': 'file',
                'id': '${_idAt(DateTime(2026, 3, 2 + index * 5, 9 + index, index * 13))}',
                'name': key,
                'extension': key.split('.').last,
                'size': value * 1024,
              }
              : _folder(value as Map<String, Object>),
  },
};

int _idAt(DateTime date) => (date.millisecondsSinceEpoch - 1420070400000) << 22;

final _samples = <String, Map<String, Object>>{
  'en': {
    'Backups': <String, Object>{},
    'Photos': <String, Object>{
      'Family': <String, Object>{},
      'Summer trip': <String, Object>{},
      'IMG_0412.jpg': 4210,
      'IMG_0413.jpg': 3876,
      'IMG_0427.jpg': 5120,
      'panorama.png': 18432,
      'album.zip': 742400,
    },
    'Projects': <String, Object>{},
    'presentation.pptx': 8650,
    'holiday-video.mp4': 1531904,
    'thesis-final.pdf': 3240,
    'music-archive.zip': 486400,
  },
  'tr': {
    'Yedekler': <String, Object>{},
    'Fotoğraflar': <String, Object>{
      'Aile': <String, Object>{},
      'Yaz tatili': <String, Object>{},
      'IMG_0412.jpg': 4210,
      'IMG_0413.jpg': 3876,
      'IMG_0427.jpg': 5120,
      'panorama.png': 18432,
      'album.zip': 742400,
    },
    'Projeler': <String, Object>{},
    'sunum.pptx': 8650,
    'tatil-videosu.mp4': 1531904,
    'bitirme-tezi.pdf': 3240,
    'muzik-arsivi.zip': 486400,
  },
};

/// Asset ve tercih okumaları gerçek zamanlıdır; sahte saatle ilerleyen testte
/// tamamlanmaları için gerçek süre tanınır.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _open(WidgetTester t, String lang, {required bool dark}) async {
  SharedPreferences.setMockInitialValues({
    'isDark__theme_mode_builder': dark,
    'fileSystem': jsonEncode(_folder(_samples[lang]!)),
  });
  SettingsService.token = 'x' * 40; // Ekranda nokta olarak görünür
  SettingsService.guildId = '123456789012345678';
  SettingsService.categoryId = '234567890123456789';
  SettingsService.storageChannelId = 'capture';
  SettingsService.server.value = (
    guild: lang == 'tr' ? 'Kişisel depo' : 'My storage',
    category: 'DiscordStorage',
  );
  SettingsService.languageCode = lang;
  SettingsService.isDarkMode = dark;
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(
    RepaintBoundary(key: _root, child: DiscordStorage(key: UniqueKey())),
  );
  await _settle(t);
}

/// Yazı tipi belirtilmemiş metinler (alt çubuk) uygulamada Segoe UI, testte
/// ise dolu kutu olarak çizilir; çekimden önce gerçek yazı tipine çevrilir.
Future<void> _fixFonts(WidgetTester t) async {
  for (final e in find.byType(RichText).evaluate()) {
    final paragraph = e.renderObject! as RenderParagraph;
    final text = paragraph.text;
    if (text is TextSpan && text.style?.fontFamily == null) {
      paragraph.text = TextSpan(
        text: text.text,
        children: text.children,
        style: (text.style ?? const TextStyle()).copyWith(
          fontFamily: 'Segoe UI',
        ),
      );
    }
  }
  await t.pump();
}

Future<void> _shoot(WidgetTester t, String lang, String name) async {
  await _fixFonts(t);
  await t.runAsync(() async {
    final boundary =
        _root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: _ratio);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/store/shots/$lang/$name.png');
    await file.create(recursive: true);
    await file.writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets('tanıtım ekranları', (t) async {
    IOOverrides.global = _SandboxedLogs();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    debugDisableShadows = false;
    t.view
      ..physicalSize = _size * _ratio
      ..devicePixelRatio = _ratio;
    addTearDown(t.view.reset);

    final version =
        RegExp(
          r'^version: (\S+)',
          multiLine: true,
        ).firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;
    PackageInfo.setMockInitialValues(
      appName: 'DiscordStorage',
      packageName: 'discord_storage',
      version: version,
      buildNumber: '',
      buildSignature: '',
    );
    await t.runAsync(_loadFonts);

    for (final lang in _langs.split(',')) {
      await t.runAsync(() => Language.load(lang));
      for (final dark in [true, false]) {
        final suffix = dark ? '' : '_light';
        final names = _samples[lang]!.keys.toList();

        await _open(t, lang, dark: dark);
        expect(find.text(names.last), findsOneWidget);
        await _shoot(t, lang, 'files$suffix');

        // Bir dosyanın menüsü: indir, paylaş, yeniden adlandır, sil
        await t.tap(find.byIcon(Icons.more_vert).at(3));
        await _settle(t);
        await _shoot(t, lang, 'menu$suffix');

        await _open(t, lang, dark: dark);
        await t.tap(find.text(names[1]));
        await _settle(t);
        await _shoot(t, lang, 'folder$suffix');

        await _open(t, lang, dark: dark);
        await t.tap(find.byIcon(Icons.settings_outlined));
        await _settle(t);
        expect(find.byType(SettingsPage), findsOneWidget);
        await _shoot(t, lang, 'settings$suffix');
      }
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    debugDisableShadows = true;
    debugDefaultTargetPlatformOverride = null;
    IOOverrides.global = null;
  }, timeout: const Timeout(Duration(minutes: 2)));
}
