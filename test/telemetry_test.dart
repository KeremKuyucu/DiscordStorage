import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:discord_storage/services/telemetry_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

// telemetry_service.dart gibi bu testler de dört uygulamada aynıdır.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Map<String, dynamic>> sent;
  late List<String> paths;
  late bool enabled;

  void configure({bool sendErrorText = true, String? Function()? userId}) {
    TelemetryService.configure(
      app: 'test_app',
      isEnabled: () => enabled,
      userId: userId,
      sendErrorText: sendErrorText,
      client: MockClient((request) async {
        paths.add(request.url.path);
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{}', 201);
      }),
    );
  }

  setUp(() {
    sent = [];
    paths = [];
    enabled = true;
    SharedPreferences.setMockInitialValues({'app_unique_id': 'device-id'});
    PackageInfo.setMockInitialValues(
      appName: 'Test',
      packageName: 'test',
      version: '1.2.3',
      buildNumber: '4',
      buildSignature: '',
    );
    configure();
  });

  test('açılışı bir kez, sürüm ve cihaz kimliğiyle bildirir', () async {
    TelemetryService.start();
    await TelemetryService.appOpened();
    await TelemetryService.appOpened();

    expect(paths, ['/api/logs']);
    expect(sent.single, containsPair('event', 'app_opened'));
    expect(sent.single, containsPair('app', 'test_app'));
    expect(sent.single, containsPair('app_version', '1.2.3+4'));
    expect(sent.single, containsPair('uid', 'device-id'));
  });

  test('oturum kimliği varsa onu, okunamazsa cihaz kimliğini kullanır', () async {
    configure(userId: () => 'user-id');
    expect(await TelemetryService.getEffectiveUid(), 'user-id');
    configure(userId: () => '');
    expect(await TelemetryService.getEffectiveUid(), 'device-id');
    configure(userId: () => throw StateError('hazır değil'));
    expect(await TelemetryService.getEffectiveUid(), 'device-id');
  });

  test('ayar kapalıyken hiçbir şey göndermez', () async {
    enabled = false;
    TelemetryService.start();
    await TelemetryService.appOpened();
    await TelemetryService.sendEvent('event');
    await TelemetryService.sendError(event: 'error', error: StateError('x'));
    expect(sent, isEmpty);
  });

  test('ayarlar okunmadan oluşan hatayı bekletip sonra gönderir', () async {
    await TelemetryService.sendError(event: 'early', error: StateError('x'));
    await pumpEventQueue();
    expect(sent, isEmpty);

    TelemetryService.start();
    await pumpEventQueue();
    expect(sent.single, containsPair('event', 'early'));
  });

  test('ayar kapalıysa bekleyen hatayı da göndermez', () async {
    await TelemetryService.sendError(event: 'early', error: StateError('x'));
    enabled = false;
    TelemetryService.start();
    enabled = true;
    TelemetryService.start();
    await pumpEventQueue();
    expect(sent, isEmpty);
  });

  test('tekrarlanan hatayı bir kez, farklı hataları ayrı gönderir', () async {
    TelemetryService.start();
    final stack = StackTrace.fromString('#0 a');
    await Future.wait([
      for (var i = 0; i < 50; i++)
        TelemetryService.sendError(
          event: 'error',
          error: StateError('deneme $i'),
          stackTrace: stack,
        ),
      TelemetryService.sendError(event: 'error', error: ArgumentError('y')),
    ]);
    expect(sent, hasLength(2));
    expect(paths, everyElement('/api/error-logs'));
  });

  test('bir açılışta gönderilen hata sayısı sınırlıdır', () async {
    TelemetryService.start();
    for (var i = 0; i < 30; i++) {
      await TelemetryService.sendError(event: 'e$i', error: StateError('x'));
    }
    expect(sent, hasLength(20));
  });

  test('hata metni kapalıysa yalnızca türü gönderir', () async {
    configure(sendErrorText: false);
    TelemetryService.start();
    final original = FlutterError.onError;
    final originalPlatform = PlatformDispatcher.instance.onError;
    final originalPresent = FlutterError.presentError;
    FlutterError.presentError = (_) {};
    TelemetryService.captureErrors();
    final captured = FlutterError.onError!;
    FlutterError.onError = original;
    PlatformDispatcher.instance.onError = originalPlatform;

    captured(
      FlutterErrorDetails(
        exception: const FormatException('Migros 123,45 TL'),
        context: ErrorDescription('building Migros'),
        library: 'widgets library',
      ),
    );
    captured(
      FlutterErrorDetails(exception: StateError('resim'), silent: true),
    );
    await pumpEventQueue();
    FlutterError.presentError = originalPresent;

    expect(sent.single, containsPair('message', 'FormatException'));
    expect(jsonEncode(sent.single), isNot(contains('Migros')));
  });

  test('ağ hatası uygulamaya ulaşmaz', () async {
    TelemetryService.configure(
      app: 'test_app',
      isEnabled: () => true,
      client: MockClient((_) async => throw http.ClientException('offline')),
    );
    TelemetryService.start();
    await TelemetryService.appOpened();
    await TelemetryService.sendError(event: 'error', error: StateError('x'));
  });

  test('platformu adıyla bildirir', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        TelemetryService.platformName,
        platform.name.toLowerCase(),
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
