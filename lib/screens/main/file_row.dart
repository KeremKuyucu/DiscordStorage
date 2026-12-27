import 'dart:io';
import 'package:flutter/material.dart';
import 'package:discord_storage/services/format.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/preview_service.dart';

/// Dosya ağacındaki bir öğe ve bulunduğu klasör.
class FileEntry {
  final List<String> folder;
  final String name;
  final Map<String, dynamic> node;

  FileEntry(this.folder, this.name, this.node);

  bool get isFolder => node['type'] == 'folder';
  List<String> get path => [...folder, name];

  /// Klasörde ve uygulama içinde gösterilemeyen dosyada null.
  PreviewKind? get previewKind => isFolder ? null : PreviewKind.of(name, node['size']);

  String get date {
    final date = isFolder ? null : dateOfDiscordId(node['id']);
    return date == null ? '' : formatDate(date);
  }

  /// Dosyada boyut, klasörde öğe sayısı. Eski sürümde yüklenen dosyaların boyutu
  /// ağaçta yazmaz.
  String get size {
    if (isFolder) return '${(node['children'] as Map).length} ${Language.get('itemCount')}';
    final int? size = node['size'];
    return size == null ? '' : formatBytes(size);
  }

  IconData get icon {
    if (isFolder) return Icons.folder;
    return switch (name.split('.').last.toLowerCase()) {
      'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'bmp' || 'heic' || 'svg' => Icons.image_outlined,
      'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => Icons.movie_outlined,
      'mp3' || 'wav' || 'flac' || 'ogg' || 'm4a' => Icons.audiotrack_outlined,
      'zip' || 'rar' || '7z' || 'tar' || 'gz' || 'iso' => Icons.folder_zip_outlined,
      'pdf' => Icons.picture_as_pdf_outlined,
      'doc' || 'docx' || 'txt' || 'md' || 'odt' || 'rtf' => Icons.description_outlined,
      'xls' || 'xlsx' || 'csv' || 'ods' => Icons.table_chart_outlined,
      'ppt' || 'pptx' || 'odp' => Icons.slideshow_outlined,
      'exe' || 'msi' || 'apk' || 'bat' => Icons.terminal_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }
}

/// Listenin sütunları; başlık ve satırlar aynı ölçüleri kullanır.
class FileColumns extends StatelessWidget {
  static const double _dateWidth = 150;
  static const double _sizeWidth = 90;
  static const double _actionsWidth = 88;

  final Widget name;
  final Widget date;
  final Widget size;
  final Widget? actions;

  const FileColumns({
    super.key,
    required this.name,
    required this.date,
    required this.size,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder:
          (context, constraints) => Row(
            children: [
              const SizedBox(width: 12),
              Expanded(child: name),
              if (constraints.maxWidth > 620) SizedBox(width: _dateWidth, child: date),
              if (constraints.maxWidth > 460) SizedBox(width: _sizeWidth, child: size),
              SizedBox(width: _actionsWidth, child: actions),
              const SizedBox(width: 4),
            ],
          ),
    );
  }
}

class FileRow extends StatefulWidget {
  final FileEntry entry;

  /// Aramada öğenin hangi klasörde olduğunu da gösterir.
  final bool showFolder;

  /// Üzerine başka bir öğe sürüklenirken true.
  final bool highlighted;

  /// Klasörü veya önizlemeyi açar. Önizlenemeyen dosyada null'dır; tıklayınca
  /// menü açılır.
  final VoidCallback? onOpen;
  final VoidCallback? onDownload;
  final ValueChanged<Offset> onMenu;

  const FileRow({
    super.key,
    required this.entry,
    this.showFolder = false,
    this.highlighted = false,
    this.onOpen,
    this.onDownload,
    required this.onMenu,
  });

  @override
  State<FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<FileRow> {
  bool _hovered = false;
  bool _focused = false;
  /// Son tıklamanın yeri; klavyeyle açılınca null'dır.
  Offset? _pointer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final entry = widget.entry;

    return Material(
      color: widget.highlighted ? colors.primary.withValues(alpha: 0.16) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTapDown: (details) => _pointer = details.globalPosition,
        onTap:
            widget.onOpen ??
            () {
              widget.onMenu(_pointer ?? _center(context));
              _pointer = null;
            },
        onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
        onLongPress:
            Platform.isAndroid ? () => widget.onMenu(_pointer ?? _center(context)) : null,
        onHover: (hovered) => setState(() => _hovered = hovered),
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: SizedBox(
          height: widget.showFolder ? 56 : 46,
          child: FileColumns(
            name: Row(
              children: [
                Icon(
                  entry.icon,
                  size: 22,
                  color: entry.isFolder ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      if (widget.showFolder)
                        Text(
                          [Language.get('myFiles'), ...entry.folder].join(' / '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted.copyWith(fontSize: 12),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
              ],
            ),
            date: Text(entry.date, style: muted),
            size: Text(entry.size, style: muted),
            actions: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                // Dokunmatik ekranda üzerine gelme yoktur; indirme menüdedir.
                if (widget.onDownload != null && !Platform.isAndroid)
                  Opacity(
                    opacity: _hovered || _focused ? 1 : 0,
                    child: IconButton(
                      icon: const Icon(Icons.download_outlined),
                      tooltip: Language.get('download'),
                      onPressed: widget.onDownload,
                    ),
                  ),
                Builder(
                  builder:
                      (context) => IconButton(
                        icon: Icon(Icons.more_vert, color: colors.onSurfaceVariant),
                        tooltip: Language.get('moreActions'),
                        onPressed: () => widget.onMenu(_center(context)),
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Offset _center(BuildContext target) {
    final box = target.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }
}
