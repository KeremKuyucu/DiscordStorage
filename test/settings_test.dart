import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:discord_storage/screens/settings/screen.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/telemetry_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int sent;

  setUpAll(Logger.disableFileOutput);

  setUp(() {
    sent = 0;
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: '', packageName: '', version: '0', buildNumber: '', buildSignature: '',
    );
    SettingsService.telemetryEnabled = true;
    TelemetryService.configure(
      app: 'test',
      isEnabled: () => SettingsService.telemetryEnabled,
      client: MockClient((_) async {
        sent++;
        return http.Response('{}', 201);
      }),
    );
  });

  for (final code in SettingsService.languageCodes) {
    testWidgets('telemetri telefonda ayarlardan kapatılır ($code)', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => Language.load(code));
      TelemetryService.start();
      await TelemetryService.sendEvent('event');
      expect(sent, 1);

      await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
      expect(find.text(Language.get('telemetry')), findsOneWidget);
      await tester.ensureVisible(find.byType(Switch));
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await TelemetryService.sendEvent('event');
      expect(sent, 1);

      SettingsService.telemetryEnabled = true;
      await SettingsService.load();
      expect(SettingsService.telemetryEnabled, isFalse);
    });
  }

  test('ayarlar yüklenirken Discord yanıt vermese de bekleyen hata gönderilir', () async {
    SharedPreferences.setMockInitialValues({'bot_token': 'test', 'guild_id': '1'});
    await TelemetryService.sendError(event: 'early', error: StateError('x'));
    expect(sent, 0);

    http.runWithClient(
      () => unawaited(SettingsService.load()),
      () => MockClient((_) => Completer<http.Response>().future),
    );
    await pumpEventQueue();
    expect(sent, 1);
  });
}
