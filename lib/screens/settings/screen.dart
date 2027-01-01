import 'package:easy_url_launcher/easy_url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:theme_mode_builder/theme_mode_builder.dart';
import 'package:discord_storage/screens/settings/location_dialog.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/screens/shell.dart';
import 'package:discord_storage/services/developer_info.dart';
import 'package:discord_storage/services/discord_client.dart';
import 'package:discord_storage/services/discord_service.dart';
import 'package:discord_storage/services/file_system_service.dart';
import 'package:discord_storage/services/format.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/preview_service.dart';
import 'package:discord_storage/services/storage_channels.dart';
import 'package:discord_storage/services/stored_file_service.dart';
import 'package:discord_storage/services/transfers.dart';

class SettingsPage extends StatefulWidget {
  final VoidCallback? onLanguageChanged;
  const SettingsPage({super.key, this.onLanguageChanged});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _tokenController = TextEditingController(text: SettingsService.token);
  bool _obscureToken = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    PreviewService.instance.refresh();
  }

  @override
  void dispose() {
    _tokenController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Token'la botun sunucularını tarar, kanalları bulur veya oluşturur.
  /// [choose] true ise tek seçenek olsa bile hangi sunucu olduğu sorulur.
  Future<void> _connect({bool choose = false}) async {
    final token = _tokenController.text.trim();
    if (token.isEmpty || _busy) return;
    if (Transfers.instance.isActive) {
      // Süren yükleme, bittiğinde yeni sunucunun listesine yazılırdı.
      _showMessage(Language.get('waitForTransfers'));
      return;
    }
    final channels = StorageChannels(DiscordClient(token: token));

    setState(() => _busy = true);
    try {
      final locations = await channels.findLocations();
      if (locations.isEmpty) {
        await _showInvite('inviteBot', await channels.inviteUrl());
        return;
      }
      final location =
          (choose ? null : _obviousChoice(locations)) ?? await _askLocation(locations, channels);
      if (location == null) return;

      await SettingsService.connect(token, location);
      _showMessage('${Language.get('connectedTo')} ${location.guildName}');
    } on DiscordException catch (e) {
      Logger.error('Setup failed: $e');
      if (e.statusCode == 401) {
        _showMessage(Language.get('tokenInvalid'));
      } else if (e.statusCode == 403) {
        await _showPermissionHelp(channels);
      } else {
        _showMessage(Language.get(e.statusCode == 400 ? 'setupServerFull' : 'setupFailed'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sormaya gerek bırakmayan yer: şu an bağlı olunan, yoksa kanalların bulunduğu
  /// tek yer, hiç kurulum yoksa botun tek sunucusu. Diğer durumlarda null.
  StorageLocation? _obviousChoice(List<StorageLocation> locations) {
    final current = locations.where((location) => location.isCurrent).firstOrNull;
    if (current != null) return current;
    final existing = locations.where((location) => location.isSetUp);
    final candidates = existing.isEmpty ? locations : existing;
    return candidates.length == 1 ? candidates.first : null;
  }

  Future<StorageLocation?> _askLocation(
    List<StorageLocation> locations,
    StorageChannels channels,
  ) async {
    if (!mounted) return null;
    return showDialog<StorageLocation>(
      context: context,
      builder:
          (context) => LocationDialog(
            locations: locations,
            onInvite: () => _openInvite(channels),
          ),
    );
  }

  Future<void> _openInvite(StorageChannels channels) async {
    try {
      EasyLauncher.url(url: await channels.inviteUrl());
    } on DiscordException catch (e) {
      Logger.error('Invite link is not available: $e');
      _showMessage(Language.get('setupFailed'));
    }
  }

  Future<void> _showPermissionHelp(StorageChannels channels) async {
    try {
      await _showInvite('botNeedsPermission', await channels.inviteUrl());
    } on DiscordException catch (e) {
      Logger.error('Invite link is not available: $e');
      _showMessage(Language.get('setupFailed'));
    }
  }

  Future<void> _showInvite(String messageKey, String url) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder:
          (context) => AlertDialog(
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(Language.get(messageKey)),
                  const SizedBox(height: 16),
                  SelectableText(url),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(Language.get('close')),
              ),
              FilledButton(
                onPressed: () => EasyLauncher.url(url: url),
                child: Text(Language.get('openInviteLink')),
              ),
            ],
          ),
    );
  }

  /// Ağaçta olmayan dosyaları Discord'dan bulup ana klasöre ekler.
  Future<void> _findMissingFiles() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final tree = FileSystemService.instance;
      final uploaded = await StoredFileService().listUploadedFiles();
      final legacyChannels = await DiscordService().getChannelsInCategory();
      await tree.load();

      int added = 0;
      void add(String name, String id, {String? channelId, int? size}) {
        if (tree.idExistsInTree(tree.fileSystem, id)) return;
        tree.createFile([], tree.uniqueName([], name), id, channelId: channelId, size: size);
        added++;
      }

      for (final channel in legacyChannels) {
        add(channel['name']!, channel['id']!);
      }
      for (final file in uploaded) {
        add(file.name, file.id, channelId: file.channelId, size: file.size);
      }
      if (added > 0) await tree.save();
      _showMessage(
        added == 0 ? Language.get('noMissingFiles') : '$added ${Language.get('filesFound')}',
      );
    } catch (e, stack) {
      Logger.error('Files could not be loaded from Discord: $e\n$stack');
      _showMessage(Language.get('filesLoadFailed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setDarkMode(bool dark) {
    setState(() => SettingsService.isDarkMode = dark);
    if (dark) {
      ThemeModeBuilderConfig.setDark();
    } else {
      ThemeModeBuilderConfig.setLight();
    }
    SettingsService.saveTheme(dark);
  }

  void _setTelemetry(bool enabled) {
    setState(() => SettingsService.telemetryEnabled = enabled);
    SettingsService.saveTelemetry(enabled);
  }

  Future<void> _setLanguage(String code) async {
    await Language.load(code);
    await SettingsService.saveLanguage(code);
    if (!mounted) return;
    setState(() {});
    widget.onLanguageChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 40,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      Language.get('settings'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _section('storage', [
                  if (SettingsService.isConnected)
                    ValueListenableBuilder(
                      valueListenable: SettingsService.server,
                      builder: (context, server, _) => _serverRow(server.guild, server.category),
                    ),
                  _tokenRow(),
                  if (SettingsService.isConnected)
                    _row(
                      title: Language.get('findMissing'),
                      detail: Language.get('findMissingBody'),
                      trailing: OutlinedButton(
                        onPressed: _busy ? null : _findMissingFiles,
                        child: Text(Language.get('find')),
                      ),
                    ),
                  _previewCacheRow(),
                ]),
                const SizedBox(height: 24),
                _section('appearance', [
                  _row(
                    title: Language.get('theme'),
                    trailing: _segments(
                      {false: Language.get('lightTheme'), true: Language.get('darkTheme')},
                      SettingsService.isDarkMode,
                      _setDarkMode,
                    ),
                  ),
                  _row(
                    title: Language.get('language'),
                    trailing: _segments(
                      {for (final code in SettingsService.languageCodes) code: Language.get(code)},
                      SettingsService.languageCode,
                      _setLanguage,
                    ),
                  ),
                ]),
                const SizedBox(height: 24),
                _section('privacy', [
                  MergeSemantics(
                    child: _row(
                      title: Language.get('telemetry'),
                      detail: Language.get('telemetryBody'),
                      inline: true,
                      trailing: Switch(
                        value: SettingsService.telemetryEnabled,
                        onChanged: _setTelemetry,
                      ),
                    ),
                  ),
                ]),
                // Telefonda kenar çubuğu olmadığı için buradan açılır.
                if (MediaQuery.sizeOf(context).width < AppShell.phoneWidth) ...[
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    onPressed: () => DeveloperInfo.show(context),
                    icon: const Icon(Icons.info_outline, size: 18),
                    label: Text(Language.get('about')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String titleKey, List<Widget> rows) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          Language.get(titleKey),
          style: TextStyle(fontWeight: FontWeight.w600, color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Column(
            children: [
              for (final (index, row) in rows.indexed) ...[
                if (index > 0) const Divider(),
                Padding(padding: const EdgeInsets.all(16), child: row),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// [inline] ise [trailing] telefonda da yazının yanında kalır.
  Widget _row({
    required String title,
    String detail = '',
    IconData? icon,
    bool inline = false,
    required Widget trailing,
  }) {
    final colors = Theme.of(context).colorScheme;
    // Telefonda düğme yazıya yer bırakmaz; alt satıra geçer.
    final phone = !inline && MediaQuery.sizeOf(context).width < AppShell.phoneWidth;
    final content = Row(
      children: [
        if (icon != null) ...[
          Icon(icon, color: colors.primary),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (detail.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(detail, style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant)),
              ],
            ],
          ),
        ),
        if (!phone) ...[const SizedBox(width: 16), trailing],
      ],
    );
    if (!phone) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [content, const SizedBox(height: 12), trailing],
    );
  }

  Widget _serverRow(String guild, String category) {
    return _row(
      icon: Icons.dns_outlined,
      title: guild.isEmpty ? Language.get('connectedServer') : guild,
      detail: category.isEmpty ? '' : '${Language.get('category')}: $category',
      trailing: OutlinedButton(
        onPressed: _busy ? null : () => _connect(choose: true),
        child: Text(Language.get('changeServer')),
      ),
    );
  }

  Widget _previewCacheRow() {
    final previews = PreviewService.instance;
    return ValueListenableBuilder(
      valueListenable: previews.cacheBytes,
      builder:
          (context, bytes, _) => _row(
            title: '${Language.get('previewCache')}: ${formatBytes(bytes)}',
            detail:
                '${Language.get('previewCacheBody')} ${formatBytes(previews.maxCacheBytes)}.',
            trailing: OutlinedButton(
              onPressed: bytes == 0 ? null : previews.clear,
              child: Text(Language.get('clear')),
            ),
          ),
    );
  }

  Widget _tokenRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(Language.get('botToken'), style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 3),
        Text(
          Language.get('tokenHelp'),
          style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _tokenController,
                obscureText: _obscureToken,
                onSubmitted: (_) => _connect(),
                decoration: InputDecoration(
                  hintText: Language.get('botToken'),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureToken ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      size: 19,
                    ),
                    tooltip: Language.get(_obscureToken ? 'showToken' : 'hideToken'),
                    onPressed: () => setState(() => _obscureToken = !_obscureToken),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: _busy ? null : _connect,
              child:
                  _busy
                      ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : Text(Language.get('connect')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _segments<T>(Map<T, String> options, T selected, ValueChanged<T> onChanged) {
    return SegmentedButton<T>(
      showSelectedIcon: false,
      segments: [
        for (final MapEntry(:key, :value) in options.entries)
          ButtonSegment(value: key, label: Text(value)),
      ],
      selected: {selected},
      onSelectionChanged: (selection) => onChanged(selection.first),
    );
  }
}
