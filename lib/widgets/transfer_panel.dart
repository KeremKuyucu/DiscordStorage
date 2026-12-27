import 'dart:io';
import 'package:flutter/material.dart';
import 'package:discord_storage/services/android_platform.dart';
import 'package:discord_storage/services/format.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/transfers.dart';

/// Süren ve biten yükleme, indirme, paylaşma ve silme işleri. İş yokken görünmez.
class TransferPanel extends StatefulWidget {
  const TransferPanel({super.key});

  @override
  State<TransferPanel> createState() => _TransferPanelState();
}

class _TransferPanelState extends State<TransferPanel> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final transfers = Transfers.instance;
    return ListenableBuilder(
      listenable: transfers,
      builder: (context, _) {
        final items = transfers.items;
        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: const Cubic(0.23, 1, 0.32, 1),
          alignment: Alignment.topCenter,
          child:
              items.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : Container(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainer,
                      border: Border(top: BorderSide(color: colors.outlineVariant)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _header(items),
                        if (_expanded)
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: MediaQuery.sizeOf(context).height * 0.3,
                            ),
                            child: ListView.builder(
                              shrinkWrap: true,
                              padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
                              itemCount: items.length,
                              itemBuilder: (context, index) => _TransferRow(items[index]),
                            ),
                          ),
                      ],
                    ),
                  ),
        );
      },
    );
  }

  Widget _header(List<Transfer> items) {
    final active = items.where((item) => item.isActive).length;
    final failed = items.where((item) => item.status == TransferStatus.failed).length;
    final title =
        active > 0
            ? '$active ${Language.get('transfersActive')}'
            : failed > 0
            ? '$failed ${Language.get('transfersFailed')}'
            : Language.get('transfersDone');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
      child: Row(
        children: [
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
          IconButton(
            icon: Icon(_expanded ? Icons.expand_more : Icons.expand_less),
            tooltip: Language.get(_expanded ? 'collapse' : 'expand'),
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: Language.get('clearFinished'),
            onPressed: active == items.length ? null : Transfers.instance.clearFinished,
          ),
        ],
      ),
    );
  }
}

class _TransferRow extends StatelessWidget {
  final Transfer transfer;
  const _TransferRow(this.transfer);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final failed = transfer.status == TransferStatus.failed;
    final running = transfer.status == TransferStatus.running;
    final outputPath = transfer.outputPath;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(
            switch (transfer.status) {
              TransferStatus.failed => Icons.error_outline,
              TransferStatus.done => Icons.check_circle_outline,
              _ => switch (transfer.kind) {
                TransferKind.upload => Icons.upload_outlined,
                TransferKind.download => Icons.download_outlined,
                TransferKind.share => Icons.link,
                TransferKind.delete => Icons.delete_outline,
              },
            },
            size: 20,
            color:
                failed
                    ? colors.error
                    : running
                    ? colors.primary
                    : colors.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(transfer.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (running)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: LinearProgressIndicator(
                      value: transfer.progress,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(2),
                      backgroundColor: colors.surfaceContainerHighest,
                    ),
                  ),
                Text(
                  _statusText(),
                  style: TextStyle(
                    fontSize: 12,
                    color: failed ? colors.error : colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (failed)
            TextButton(
              onPressed: () => Transfers.instance.retry(transfer),
              child: Text(Language.get('retry')),
            ),
          if (outputPath != null && transfer.status == TransferStatus.done)
            TextButton(
              onPressed:
                  () =>
                      Platform.isAndroid
                          ? AndroidPlatform.open(outputPath)
                          : Process.run('explorer.exe', ['/select,', outputPath]),
              child: Text(Language.get(Platform.isAndroid ? 'open' : 'showInFolder')),
            ),
          if (!running)
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: Language.get('removeFromList'),
              onPressed: () => Transfers.instance.remove(transfer),
            ),
        ],
      ),
    );
  }

  String _statusText() {
    switch (transfer.status) {
      case TransferStatus.waiting:
        return Language.get('transferWaiting');
      case TransferStatus.failed:
        return transfer.error!;
      case TransferStatus.done:
        return Language.get('transferDone');
      case TransferStatus.running:
        final speed = transfer.bytesPerSecond;
        final remaining = transfer.remaining;
        return [
          if (transfer.total > 1)
            '${Language.get(transfer.stage)} ${transfer.done}/${transfer.total}'
          else
            Language.get(transfer.stage),
          if (speed != null) '${formatBytes(speed)}/s',
          if (remaining != null && remaining > Duration.zero)
            '${_formatRemaining(remaining)} ${Language.get('remaining')}',
        ].join(' · ');
    }
  }

  String _formatRemaining(Duration duration) {
    if (duration.inSeconds < 60) return '${duration.inSeconds} ${Language.get('secondsShort')}';
    if (duration.inMinutes < 60) return '${duration.inMinutes} ${Language.get('minutesShort')}';
    return '${duration.inHours} ${Language.get('hoursShort')} '
        '${duration.inMinutes % 60} ${Language.get('minutesShort')}';
  }
}
