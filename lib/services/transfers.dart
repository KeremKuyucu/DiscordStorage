import 'package:flutter/foundation.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/logger_service.dart';

enum TransferKind { upload, download, share, delete }

enum TransferStatus { running, failed, waiting, done }

/// [stage] bir çeviri anahtarıdır; [total] bilinmiyorsa 0'dır.
typedef ProgressCallback =
    void Function(
      String stage, {
      int done,
      int total,
      double? bytesPerSecond,
      Duration? remaining,
    });

/// Başarılıysa null, değilse kullanıcıya gösterilecek hata mesajını döndürür.
typedef TransferAction = Future<String?> Function(Transfer transfer);

class Transfer {
  final TransferKind kind;
  final String name;
  final TransferAction _action;
  final VoidCallback _onChange;

  TransferStatus status = TransferStatus.waiting;
  String stage = '';
  int done = 0;
  int total = 0;
  double? bytesPerSecond;
  Duration? remaining;
  String? error;

  /// İndirilen dosyanın diskteki yeri.
  String? outputPath;

  Transfer._(this.kind, this.name, this._action, this._onChange);

  bool get isActive =>
      status == TransferStatus.running || status == TransferStatus.waiting;

  /// Tek adımlık işlerde ilerleme bilinmez.
  double? get progress => total > 1 ? done / total : null;

  void report(
    String stage, {
    int done = 0,
    int total = 0,
    double? bytesPerSecond,
    Duration? remaining,
  }) {
    this.stage = stage;
    this.done = done;
    this.total = total;
    this.bytesPerSecond = bytesPerSecond;
    this.remaining = remaining;
    _onChange();
  }
}

/// Yükleme, indirme, paylaşma ve silme işlerinin sırası ve durumu.
///
/// Aynı türdeki işler sırayla çalışır: indirmeler İndirilenler klasöründe aynı
/// geçici parça adlarını kullandığı için iki indirme birlikte yürütülemez.
class Transfers extends ChangeNotifier {
  static final Transfers instance = Transfers();

  final List<Transfer> _items = [];
  final Map<TransferKind, Future<void>> _queues = {};

  /// Önce sürenler, sonra hatalılar, bekleyenler ve bitenler.
  List<Transfer> get items => [
    for (final status in TransferStatus.values)
      ..._items.where((transfer) => transfer.status == status),
  ];

  bool get isActive => _items.any((transfer) => transfer.isActive);

  Future<bool> run(TransferKind kind, String name, TransferAction action) {
    if (!isActive) _items.removeWhere((item) => item.status == TransferStatus.done);
    final transfer = Transfer._(kind, name, action, notifyListeners);
    _items.add(transfer);
    return _enqueue(transfer);
  }

  Future<bool> retry(Transfer transfer) => _enqueue(transfer);

  /// Bitmiş veya sırada bekleyen işi listeden çıkarır; bekleyen iş başlamaz.
  void remove(Transfer transfer) {
    if (transfer.status == TransferStatus.running) return;
    _items.remove(transfer);
    notifyListeners();
  }

  void clearFinished() {
    _items.removeWhere((transfer) => !transfer.isActive);
    notifyListeners();
  }

  Future<bool> _enqueue(Transfer transfer) {
    transfer.status = TransferStatus.waiting;
    transfer.error = null;
    notifyListeners();
    final previous = _queues[transfer.kind] ?? Future<void>.value();
    final result = previous.then((_) => _start(transfer));
    _queues[transfer.kind] = result;
    return result;
  }

  Future<bool> _start(Transfer transfer) async {
    if (!_items.contains(transfer)) return false;
    transfer.status = TransferStatus.running;
    transfer.report('preparing');
    try {
      transfer.error = await transfer._action(transfer);
    } catch (e, stack) {
      Logger.error('Transfer failed: $e\n$stack');
      transfer.error = Language.get('transferFailed');
    }
    final succeeded = transfer.error == null;
    transfer.status = succeeded ? TransferStatus.done : TransferStatus.failed;
    notifyListeners();
    return succeeded;
  }
}
