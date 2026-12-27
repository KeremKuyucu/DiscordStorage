import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:discord_storage/screens/main/file_row.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/preview_service.dart';
import 'package:discord_storage/widgets/transfer_panel.dart';

/// Dosyayı indirmeden gösterir; oklarla listedeki diğer dosyalara geçilir.
class PreviewDialog extends StatefulWidget {
  /// Hepsi önizlenebilir olmalıdır.
  final List<FileEntry> entries;
  final int initialIndex;
  final ValueChanged<FileEntry> onDownload;

  const PreviewDialog({
    super.key,
    required this.entries,
    required this.initialIndex,
    required this.onDownload,
  });

  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  late int _index = widget.initialIndex;

  bool _canMove(int offset) => _index + offset >= 0 && _index + offset < widget.entries.length;

  void _move(int offset) {
    if (_canMove(offset)) setState(() => _index += offset);
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entries[_index];
    return Dialog.fullscreen(
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
        },
        child: Focus(
          autofocus: true,
          child: Column(
            children: [
              _bar(entry),
              const Divider(),
              Expanded(child: _PreviewContent(entry, key: ValueKey(entry.node['id']))),
              const TransferPanel(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bar(FileEntry entry) {
    final muted = TextStyle(
      fontSize: 13,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
      child: Row(
        children: [
          Icon(entry.icon, size: 22, color: muted.color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  [entry.size, entry.date].where((text) => text.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (widget.entries.length > 1) ...[
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: Language.get('previousFile'),
              onPressed: _canMove(-1) ? () => _move(-1) : null,
            ),
            Text('${_index + 1} / ${widget.entries.length}', style: muted),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: Language.get('nextFile'),
              onPressed: _canMove(1) ? () => _move(1) : null,
            ),
            const SizedBox(width: 8),
          ],
          IconButton(
            icon: const Icon(Icons.download_outlined),
            tooltip: Language.get('download'),
            onPressed: () => widget.onDownload(entry),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: Language.get('close'),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}

class _PreviewContent extends StatefulWidget {
  final FileEntry entry;
  const _PreviewContent(this.entry, {super.key});

  @override
  State<_PreviewContent> createState() => _PreviewContentState();
}

class _PreviewContentState extends State<_PreviewContent> {
  /// Metin dosyasının ekranda gösterilen en büyük bölümü.
  static const int _maxTextBytes = 256 * 1024;

  File? _file;
  List<String> _lines = const [];
  bool _truncated = false;
  double? _progress;
  String? _errorKey;

  PreviewKind get _kind => widget.entry.previewKind!;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final previews = PreviewService.instance;
    final node = widget.entry.node;
    try {
      File? file = await previews.cached(node);
      if (file == null) {
        // Oklarla hızla geçilen dosyalar boşuna indirilmesin.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (!mounted) return;
        file = await previews.load(node, _kind, onProgress: _onProgress);
      }
      if (_kind == PreviewKind.text) await _readText(file);
      if (mounted) setState(() => _file = file);
    } catch (e) {
      Logger.error('Preview failed: $e');
      if (!mounted) return;
      setState(
        () => _errorKey = e is PreviewTooLargeException ? 'previewTooLarge' : 'previewFailed',
      );
    }
  }

  void _retry() {
    setState(() {
      _errorKey = null;
      _progress = null;
    });
    _load();
  }

  void _onProgress(
    String stage, {
    int done = 0,
    int total = 0,
    double? bytesPerSecond,
    Duration? remaining,
  }) {
    if (!mounted || stage != 'downloading') return;
    setState(() => _progress = total > 1 ? done / total : null);
  }

  Future<void> _readText(File file) async {
    final reader = await file.open();
    try {
      final bytes = await reader.read(_maxTextBytes);
      final text = utf8.decode(bytes, allowMalformed: true).replaceAll('\t', '    ');
      _lines = const LineSplitter().convert(text);
      _truncated = await reader.length() > _maxTextBytes;
    } finally {
      await reader.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorKey = _errorKey;
    if (errorKey != null) {
      return _message(errorKey, onRetry: errorKey == 'previewFailed' ? _retry : null);
    }
    final file = _file;
    if (file == null) return Center(child: CircularProgressIndicator(value: _progress));
    return _kind == PreviewKind.text ? _text() : _image(file);
  }

  Widget _image(File file) {
    return InteractiveViewer(
      maxScale: 8,
      child: Center(
        child: Image(
          // Çok büyük fotoğraflar belleği doldurmasın diye küçültülerek açılır.
          image: ResizeImage(
            FileImage(file),
            width: 4096,
            height: 4096,
            policy: ResizeImagePolicy.fit,
          ),
          filterQuality: FilterQuality.medium,
          semanticLabel: widget.entry.name,
          frameBuilder:
              (context, child, frame, synchronous) =>
                  frame == null && !synchronous ? const CircularProgressIndicator() : child,
          errorBuilder: (context, error, stack) => _message('previewUnsupported'),
        ),
      ),
    );
  }

  Widget _text() {
    final colors = Theme.of(context).colorScheme;
    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(20),
        itemCount: _lines.length + (_truncated ? 1 : 0),
        itemBuilder:
            (context, index) =>
                index < _lines.length
                    ? Text(
                      _lines[index],
                      style: const TextStyle(fontFamily: 'Consolas', fontSize: 13, height: 1.5),
                    )
                    : Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        Language.get('previewTruncated'),
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
      ),
    );
  }

  Widget _message(String key, {VoidCallback? onRetry}) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.visibility_off_outlined,
              size: 44,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(Language.get(key), textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 20),
              OutlinedButton(onPressed: onRetry, child: Text(Language.get('retry'))),
            ],
          ],
        ),
      ),
    );
  }
}
