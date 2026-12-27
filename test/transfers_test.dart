import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:discord_storage/services/format.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/transfers.dart';

void main() {
  setUpAll(Logger.disableFileOutput);

  test('aynı türdeki işler sırayla, farklı türdekiler birlikte çalışır', () async {
    final transfers = Transfers();
    final first = Completer<String?>();
    final started = <String>[];
    Future<bool> run(TransferKind kind, String name, [Future<String?>? result]) =>
        transfers.run(kind, name, (_) {
          started.add(name);
          return result ?? Future.value();
        });

    final running = run(TransferKind.download, 'a', first.future);
    final waiting = run(TransferKind.download, 'b');
    await run(TransferKind.upload, 'c');
    expect(started, ['a', 'c']);
    expect(transfers.isActive, isTrue);

    first.complete(null);
    expect([await running, await waiting], [true, true]);
    expect(started, ['a', 'c', 'b']);
    expect(transfers.isActive, isFalse);
  });

  test('hata sıradakini durdurmaz ve iş tekrar denenebilir', () async {
    final transfers = Transfers();
    int attempts = 0;
    final failing = transfers.run(TransferKind.upload, 'a', (_) async {
      if (++attempts == 1) throw StateError('bağlantı yok');
      return null;
    });
    final next = transfers.run(TransferKind.upload, 'b', (_) async => null);
    expect([await failing, await next], [false, true]);

    final failed = transfers.items.first;
    expect(failed.status, TransferStatus.failed);
    expect(await transfers.retry(failed), isTrue);
    expect(failed.error, isNull);
  });

  test('sırada beklerken kaldırılan iş başlamaz', () async {
    final transfers = Transfers();
    final first = Completer<String?>();
    bool started = false;
    transfers.run(TransferKind.upload, 'a', (_) => first.future);
    final waiting = transfers.run(TransferKind.upload, 'b', (_) async {
      started = true;
      return null;
    });
    transfers.remove(transfers.items.last);
    first.complete(null);
    expect(await waiting, isFalse);
    expect(started, isFalse);
    expect(transfers.items.map((item) => item.name), ['a']);
  });

  test('boyut ve tarih', () {
    expect(formatBytes(23), '23 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(1024 * 1024 * 475), '475 MB');
    // Discord belgelerindeki örnek kimlik
    expect(
      dateOfDiscordId('175928847299117063')!.toUtc(),
      DateTime.utc(2016, 4, 30, 11, 18, 25, 796),
    );
    expect(dateOfDiscordId('kimlik-degil'), isNull);
  });
}
