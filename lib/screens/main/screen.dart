import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:discord_storage/screens/main/file_row.dart';
import 'package:discord_storage/screens/main/name_dialog.dart';
import 'package:discord_storage/screens/main/preview_dialog.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/android_platform.dart';
import 'package:discord_storage/services/download_service.dart';
import 'package:discord_storage/services/file_merger.dart';
import 'package:discord_storage/services/file_spliter.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/link_generator.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/preview_service.dart';
import 'package:discord_storage/services/protocol_service.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'package:discord_storage/services/transfers.dart';

class FilesScreen extends StatefulWidget {
  /// Uygulama bir paylaşım linkiyle açıldıysa indirilecek dosyanın kimliği.
  final String? initialMessageId;
  final VoidCallback onOpenSettings;

  const FilesScreen({super.key, this.initialMessageId, required this.onOpenSettings});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  final FileSystemService _tree = FileSystemService.instance;
  final StoredFileService _storedFiles = StoredFileService();
  final Transfers _transfers = Transfers.instance;
  final TextEditingController _search = TextEditingController();
  List<String> _path = [];
  bool _loading = true;
  StreamSubscription<String>? _links;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      _links = AndroidPlatform.links.listen((link) {
        final messageId = ProtocolService.parseMessageId(link);
        if (messageId != null && mounted) _confirmSharedDownload(messageId);
      });
      // Önceki açılışta yarım kalan yüklemelerin önbellekteki kopyaları
      FilePicker.platform.clearTemporaryFiles().ignore();
    }
    // Uygulamaya dönülünce diğer cihazlarda yapılan değişiklikler görünür.
    _lifecycle = AppLifecycleListener(onResume: _tree.load);
    _load();
  }

  @override
  void dispose() {
    _links?.cancel();
    _lifecycle.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Kayıtlı liste, Discord'un yanıtı beklenmeden görünür.
    await _tree.restore();
    if (mounted && _childrenOf([]).isNotEmpty) setState(() => _loading = false);
    await _tree.load();
    if (!mounted) return;
    setState(() => _loading = false);
    final messageId = widget.initialMessageId;
    if (messageId != null && messageId.isNotEmpty) await _confirmSharedDownload(messageId);
  }

  void _openFolder(List<String> path) {
    setState(() {
      _path = path;
      _search.clear();
    });
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ----------------- Ağaç işlemleri -----------------

  Map<String, dynamic> _childrenOf(List<String> folder) =>
      _tree.getNodeAt(folder)?['children'] as Map<String, dynamic>? ?? {};

  Future<void> _createFolder() async {
    final folder = _path;
    final name = await showDialog<String>(
      context: context,
      builder:
          (context) => NameDialog(
            title: Language.get('newFolder'),
            label: Language.get('folderNameHint'),
            action: Language.get('create'),
            takenNames: _childrenOf(folder).keys.toSet(),
          ),
    );
    if (name == null) return;
    _tree.createFolder(folder, name);
    _tree.save();
  }

  Future<void> _rename(FileEntry entry) async {
    final newName = await showDialog<String>(
      context: context,
      builder:
          (context) => NameDialog(
            title: Language.get('rename'),
            label: Language.get('newNameLabel'),
            action: Language.get('save'),
            initialName: entry.name,
            takenNames: _childrenOf(entry.folder).keys.toSet()..remove(entry.name),
          ),
    );
    if (newName == null || newName == entry.name) return;
    if (!_tree.renameItem(entry.folder, entry.name, newName)) return;
    _tree.save();
    if (!entry.isFolder) _storedFiles.rename(entry.node, newName);
  }

  void _reorder(FileEntry entry, int offset) {
    final folder = _tree.getNodeAt(entry.folder);
    if (folder == null) return;
    final items = _childrenOf(entry.folder).entries.toList();
    final from = items.indexWhere((item) => item.key == entry.name);
    final to = from + offset;
    if (from < 0 || to < 0 || to >= items.length) return;
    items.insert(to, items.removeAt(from));
    folder['children'] = Map<String, dynamic>.fromEntries(items);
    _tree.save();
  }

  void _move(FileEntry entry, List<String> target) {
    if (!_tree.moveItem(entry.folder, entry.name, target)) {
      _showMessage('${entry.name} ${Language.get('moveNameConflict')}');
      return;
    }
    _tree.save();
  }

  Future<void> _confirmDelete(FileEntry entry) async {
    bool fromDiscord = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return StatefulBuilder(
          builder:
              (context, setState) => AlertDialog(
                title: Text('${entry.name} ${Language.get('deleteFileConfirmation')}'),
                content: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        Language.get(
                          entry.isFolder
                              ? 'deleteFolderBody'
                              : fromDiscord
                              ? 'deleteFromDiscordBody'
                              : 'deleteFromListBody',
                        ),
                      ),
                      if (!entry.isFolder) ...[
                        const SizedBox(height: 12),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(Language.get('deleteFromDiscord')),
                          value: fromDiscord,
                          onChanged: (value) => setState(() => fromDiscord = value!),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(Language.get('cancel')),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.error,
                      foregroundColor: colors.onError,
                    ),
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(Language.get('deleteConfirmation')),
                  ),
                ],
              ),
        );
      },
    );
    if (confirmed != true) return;
    if (fromDiscord) {
      _deleteFromDiscord(entry);
    } else {
      _tree.deleteItem(entry.folder, entry.name);
      _tree.save();
    }
  }

  // ----------------- Aktarımlar -----------------

  void _deleteFromDiscord(FileEntry entry) {
    _transfers.run(TransferKind.delete, entry.name, (transfer) async {
      transfer.report('deletingFile');
      await _storedFiles.delete(entry.node);
      await PreviewService.instance.remove(entry.node['id']);
      await _tree.load();
      // Silme sürerken aynı yere başka bir dosya gelmiş olabilir.
      if (_tree.getNodeAt(entry.path)?['id'] == entry.node['id']) {
        _tree.deleteItem(entry.folder, entry.name);
      }
      await _tree.save();
      return null;
    });
  }

  Future<void> _pickAndUpload() async {
    final folder = _path;
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    for (final file in result?.files ?? const <PlatformFile>[]) {
      final path = file.path;
      if (path == null) continue;
      _transfers.run(
        TransferKind.upload,
        p.basename(path),
        (transfer) async {
          final error = await Filespliter().splitFileAndUpload(
            path,
            folder: folder,
            onProgress: transfer.report,
          );
          // Android'de seçilen dosya uygulamanın önbelleğine kopyalanır.
          if (error == null && Platform.isAndroid) await File(path).delete();
          return error;
        },
      );
    }
  }

  void _download(FileEntry entry) {
    _transfers.run(TransferKind.download, entry.name, (transfer) {
      return _saveToDownloads(
        transfer,
        () => _storedFiles.withManifest(
          entry.node,
          (manifest) => FileMerger().mergeFiles(
            manifest.path,
            false,
            saveAs: entry.name,
            onProgress: transfer.report,
          ),
        ),
      );
    });
  }

  void _downloadShared(String messageId) {
    _transfers.run(TransferKind.download, messageId, (transfer) async {
      final manifest = await FileDownloader().sharedFileDownload(messageId);
      if (manifest == null) return Language.get('fileCreationFailed');
      try {
        return await _saveToDownloads(
          transfer,
          () => FileMerger().mergeFiles(manifest.path, true, onProgress: transfer.report),
        );
      } finally {
        await manifest.parent.delete(recursive: true);
      }
    });
  }

  Future<String?> _saveToDownloads(Transfer transfer, Future<String?> Function() merge) async {
    try {
      transfer.outputPath = await merge();
    } on HashMismatchException {
      return Language.get('hashMismatchBody');
    }
    return transfer.outputPath == null ? Language.get('downloadIncomplete') : null;
  }

  Future<void> _share(FileEntry entry) async {
    await _transfers.run(TransferKind.share, entry.name, (transfer) async {
      final url = await _storedFiles.withManifest(
        entry.node,
        (manifest) => LinkGenerator().generateShareLinkFromFile(
          manifest.path,
          onProgress: transfer.report,
        ),
      );
      if (url == null) return Language.get('shareError');
      // Burada açılır ki yeniden denenen paylaşımın linki de görünsün.
      unawaited(_showShareLink(url));
      return null;
    });
  }

  Future<void> _showShareLink(String url) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(Language.get('shareLinkReady')),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(url),
                  const SizedBox(height: 12),
                  Text(
                    Language.get('shareLinkExpires'),
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => SharePlus.instance.share(ShareParams(text: url)),
                child: Text(Language.get('share')),
              ),
              FilledButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: url));
                  Navigator.pop(context);
                  _showMessage(Language.get('copiedToClipboard'));
                },
                child: Text(Language.get('copyUrl')),
              ),
            ],
          ),
    );
  }

  Future<void> _askSharedId() async {
    final id = await showDialog<String>(
      context: context,
      builder:
          (context) => NameDialog(
            title: Language.get('sharedFileDownload'),
            label: Language.get('enterFileId'),
            action: Language.get('download'),
          ),
    );
    if (id != null) _downloadShared(id);
  }

  Future<void> _confirmSharedDownload(String messageId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(Language.get('sharedFileDownload')),
            content: Text('${Language.get('sharedFileConfirm')}\n\nID: $messageId'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(Language.get('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(Language.get('download')),
              ),
            ],
          ),
    );
    if (confirmed == true) _downloadShared(messageId);
  }

  // ----------------- Görünüm -----------------

  /// [entries] listede görünen öğelerdir; önizlemede aralarında gezilir.
  void _preview(FileEntry entry, List<FileEntry> entries) {
    final files = entries.where((entry) => entry.previewKind != null).toList();
    showDialog<void>(
      context: context,
      builder:
          (context) => PreviewDialog(
            entries: files,
            initialIndex: files.indexOf(entry),
            onDownload: _download,
          ),
    );
  }

  Future<void> _showMenu(FileEntry entry, Offset position, {VoidCallback? onPreview}) async {
    final colors = Theme.of(context).colorScheme;
    PopupMenuItem<VoidCallback> item(
      IconData icon,
      String labelKey,
      VoidCallback action, {
      Color? color,
    }) => PopupMenuItem(
      value: action,
      height: 40,
      child: Row(
        children: [
          Icon(icon, size: 19, color: color ?? colors.onSurfaceVariant),
          const SizedBox(width: 12),
          Text(Language.get(labelKey), style: TextStyle(fontSize: 14, color: color)),
        ],
      ),
    );

    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(position & Size.zero, Offset.zero & overlay.size),
      popUpAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 150),
        reverseDuration: Duration(milliseconds: 80),
      ),
      items: [
        if (entry.isFolder)
          item(Icons.folder_open_outlined, 'open', () => _openFolder(entry.path))
        else ...[
          if (onPreview != null) item(Icons.visibility_outlined, 'preview', onPreview),
          item(Icons.download_outlined, 'download', () => _download(entry)),
          item(Icons.link, 'share', () => _share(entry)),
        ],
        const PopupMenuDivider(),
        item(Icons.edit_outlined, 'rename', () => _rename(entry)),
        // Arama sonuçları farklı klasörlerden geldiği için sıralanamaz.
        if (_search.text.isEmpty) ...[
          item(Icons.arrow_upward, 'moveUp', () => _reorder(entry, -1)),
          item(Icons.arrow_downward, 'moveDown', () => _reorder(entry, 1)),
        ],
        const PopupMenuDivider(),
        item(Icons.delete_outline, 'delete', () => _confirmDelete(entry), color: colors.error),
      ],
    );
    action?.call();
  }

  List<FileEntry> _entriesIn(List<String> folder) => [
    for (final MapEntry(:key, :value) in _childrenOf(folder).entries)
      FileEntry(folder, key, value),
  ];

  /// Adında [query] geçen öğeleri bütün klasörlerde arar.
  List<FileEntry> _find(String query, List<String> folder) => [
    for (final entry in _entriesIn(folder)) ...[
      if (entry.name.toLowerCase().contains(query)) entry,
      if (entry.isFolder) ..._find(query, entry.path),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _tree,
      builder: (context, _) {
        // Açık klasör silinmiş veya sunucu değişmiş olabilir.
        while (_path.isNotEmpty && _tree.getNodeAt(_path) == null) {
          _path = _path.sublist(0, _path.length - 1);
        }
        final query = _search.text.trim().toLowerCase();
        final entries = query.isEmpty ? _entriesIn(_path) : _find(query, const []);
        return Column(
          children: [
            _header(),
            Expanded(
              child:
                  _loading
                      ? const Center(child: CircularProgressIndicator())
                      : entries.isEmpty
                      ? _emptyState(searching: query.isNotEmpty)
                      : _list(entries, searching: query.isNotEmpty),
            ),
          ],
        );
      },
    );
  }

  Widget _header() {
    final searchField = SizedBox(
      height: 40,
      child: TextField(
        controller: _search,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: Language.get('searchFiles'),
          prefixIcon: const Icon(Icons.search, size: 19),
          suffixIcon:
              _search.text.isEmpty
                  ? null
                  : IconButton(
                    icon: const Icon(Icons.close, size: 17),
                    tooltip: Language.get('clearSearch'),
                    onPressed: () => setState(_search.clear),
                  ),
        ),
      ),
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.cloud_download_outlined),
          tooltip: Language.get('sharedFileDownloadMessage'),
          onPressed: _askSharedId,
        ),
        IconButton(
          icon: const Icon(Icons.create_new_folder_outlined),
          tooltip: Language.get('newFolder'),
          onPressed: _createFolder,
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          onPressed: SettingsService.isConnected ? _pickAndUpload : null,
          icon: const Icon(Icons.upload, size: 18),
          label: Text(Language.get('upload')),
        ),
      ],
    );
    final breadcrumbs = _Breadcrumbs(path: _path, onOpen: _openFolder, onDrop: _move);

    return Padding(
      // Yolun ilk adımında 8 birim iç boşluk var; yazısı listeyle hizalansın.
      padding: const EdgeInsets.fromLTRB(12, 16, 20, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth > 700) {
            return Row(
              children: [
                Expanded(child: breadcrumbs),
                const SizedBox(width: 16),
                SizedBox(width: 220, child: searchField),
                const SizedBox(width: 12),
                buttons,
              ],
            );
          }
          return Column(
            children: [
              Row(children: [Expanded(child: breadcrumbs), const SizedBox(width: 12), buttons]),
              const SizedBox(height: 12),
              Padding(padding: const EdgeInsets.only(left: 8), child: searchField),
            ],
          );
        },
      ),
    );
  }

  Widget _list(List<FileEntry> entries, {required bool searching}) {
    final headerStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: FileColumns(
            name: Text(Language.get('columnName'), style: headerStyle),
            date: Text(Language.get('columnDate'), style: headerStyle),
            size: Text(Language.get('columnSize'), style: headerStyle),
          ),
        ),
        const Divider(indent: 20, endIndent: 20),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
            itemCount: entries.length,
            itemBuilder: (context, index) => _draggableRow(entries[index], entries, searching),
          ),
        ),
      ],
    );
  }

  Widget _draggableRow(FileEntry entry, List<FileEntry> entries, bool searching) {
    final onPreview = entry.previewKind == null ? null : () => _preview(entry, entries);
    return _DropTarget(
      folder: entry.isFolder ? entry.path : null,
      onDrop: _move,
      builder: (highlighted) {
        final row = FileRow(
          entry: entry,
          showFolder: searching,
          highlighted: highlighted,
          onOpen: entry.isFolder ? () => _openFolder(entry.path) : onPreview,
          onDownload: entry.isFolder ? null : () => _download(entry),
          onMenu: (position) => _showMenu(entry, position, onPreview: onPreview),
        );
        // Dokunmatik ekranda sürükleme, listeyi kaydırmayı engellerdi.
        if (Platform.isAndroid) return row;
        return Draggable<FileEntry>(
          data: entry,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: _DragLabel(entry),
          child: row,
        );
      },
    );
  }

  Widget _emptyState({required bool searching}) {
    if (searching) return _message(Icons.search_off, 'noResults');
    if (!SettingsService.isConnected) {
      return _message(
        Icons.link_off,
        'notConnected',
        body: 'notConnectedBody',
        button: FilledButton(
          onPressed: widget.onOpenSettings,
          child: Text(Language.get('openSettings')),
        ),
      );
    }
    if (_path.isNotEmpty) return _message(Icons.folder_open_outlined, 'emptyFolder');
    return _message(
      Icons.cloud_upload_outlined,
      'noFiles',
      body: 'noFilesBody',
      button: FilledButton(
        onPressed: _pickAndUpload,
        child: Text(Language.get('uploadFileMessage')),
      ),
    );
  }

  Widget _message(IconData icon, String title, {String? body, Widget? button}) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: colors.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(
              Language.get(title),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(
                Language.get(body),
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
            if (button != null) ...[const SizedBox(height: 20), button],
          ],
        ),
      ),
    );
  }
}

/// Açık klasörün yolu. Her adım tıklanabilir ve üzerine öğe bırakılabilir.
class _Breadcrumbs extends StatelessWidget {
  final List<String> path;
  final ValueChanged<List<String>> onOpen;
  final void Function(FileEntry entry, List<String> folder) onDrop;

  const _Breadcrumbs({required this.path, required this.onOpen, required this.onDrop});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      // Uzun yolda açık klasör görünür kalsın diye sağa yaslı kayar.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: Row(
          children: [
            for (int depth = 0; depth <= path.length; depth++) ...[
              if (depth > 0) Icon(Icons.chevron_right, size: 20, color: colors.onSurfaceVariant),
              _DropTarget(
                folder: path.sublist(0, depth),
                onDrop: onDrop,
                builder:
                    (highlighted) => TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                        foregroundColor:
                            depth == path.length ? colors.onSurface : colors.onSurfaceVariant,
                        backgroundColor:
                            highlighted ? colors.primary.withValues(alpha: 0.16) : null,
                        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                      onPressed: () => onOpen(path.sublist(0, depth)),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: Text(
                          depth == 0 ? Language.get('myFiles') : path[depth - 1],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sürüklenen öğeyi [folder] klasörüne taşır. Öğe zaten oradaysa, klasörün
/// kendisiyse veya [folder] null ise bırakmayı kabul etmez.
class _DropTarget extends StatelessWidget {
  final List<String>? folder;
  final void Function(FileEntry entry, List<String> folder) onDrop;
  final Widget Function(bool highlighted) builder;

  const _DropTarget({required this.folder, required this.onDrop, required this.builder});

  @override
  Widget build(BuildContext context) {
    final target = folder?.join('/');
    return DragTarget<FileEntry>(
      onWillAcceptWithDetails:
          (details) =>
              target != null &&
              target != details.data.folder.join('/') &&
              target != details.data.path.join('/'),
      onAcceptWithDetails: (details) => onDrop(details.data, folder!),
      builder: (context, candidates, _) => builder(candidates.isNotEmpty),
    );
  }
}

class _DragLabel extends StatelessWidget {
  final FileEntry entry;
  const _DragLabel(this.entry);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(entry.icon, size: 20, color: colors.primary),
            const SizedBox(width: 10),
            Flexible(child: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    );
  }
}
