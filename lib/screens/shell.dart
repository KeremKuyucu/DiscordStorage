import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:theme_mode_builder/theme_mode_builder.dart';
import 'package:discord_storage/screens/logs/screen.dart';
import 'package:discord_storage/screens/main/screen.dart';
import 'package:discord_storage/screens/settings/screen.dart';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:discord_storage/services/developer_info.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/telemetry_service.dart';
import 'package:discord_storage/services/update_checker_service.dart';
import 'package:discord_storage/widgets/app_logo.dart';
import 'package:discord_storage/widgets/transfer_panel.dart';

enum AppPage { files, settings, logs }

/// Uygulamanın ana düzeni: solda (telefonda altta) gezinme, açık sayfa ve
/// altında aktarımlar.
class AppShell extends StatefulWidget {
  /// Bundan dar ekranlarda telefon düzeni kullanılır.
  static const double phoneWidth = 500;

  final String? initialMessageId;
  const AppShell({super.key, this.initialMessageId});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  AppPage _page = SettingsService.token.isEmpty ? AppPage.settings : AppPage.files;

  @override
  void initState() {
    super.initState();
    if (SettingsService.isDarkMode) {
      ThemeModeBuilderConfig.setDark();
    } else {
      ThemeModeBuilderConfig.setLight();
    }
    SettingsService.refreshServer();
    UpdateChecker(
      context: context,
      repoOwner: 'KeremKuyucu',
      repoName: 'DiscordStorage',
    ).checkForUpdate();
    TelemetryService.sendEventOnce(
      appId: 'discordstorage',
      userId: SettingsService.storageChannelId,
      eventEndpoint: "app_opened",
    );
  }

  void _open(AppPage page) => setState(() => _page = page);

  @override
  Widget build(BuildContext context) {
    // Android'in durum ve gezinme çubukları sayfayla aynı renkte görünür.
    final theme = Theme.of(context);
    final icons = theme.brightness == Brightness.dark ? Brightness.light : Brightness.dark;
    return AnnotatedRegion(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: icons,
        systemNavigationBarColor: theme.colorScheme.surface,
        systemNavigationBarIconBrightness: icons,
      ),
      child: _layout(MediaQuery.sizeOf(context).width),
    );
  }

  Widget _layout(double width) {
    if (width < AppShell.phoneWidth) {
      return Scaffold(
        body: SafeArea(child: _content()),
        bottomNavigationBar: NavigationBar(
          height: 64,
          selectedIndex: _page.index,
          onDestinationSelected: (index) => _open(AppPage.values[index]),
          destinations: [
            _destination(Icons.folder_outlined, Icons.folder, 'files'),
            _destination(Icons.settings_outlined, Icons.settings, 'settings'),
            _destination(Icons.receipt_long_outlined, Icons.receipt_long, 'logs'),
          ],
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            _Sidebar(page: _page, compact: width < 760, onOpen: _open),
            const VerticalDivider(),
            Expanded(child: _content()),
          ],
        ),
      ),
    );
  }

  NavigationDestination _destination(IconData icon, IconData selectedIcon, String labelKey) =>
      NavigationDestination(
        icon: Icon(icon),
        selectedIcon: Icon(selectedIcon),
        label: Language.get(labelKey),
      );

  Widget _content() {
    return Column(
      children: [
        Expanded(
          // Dosyalar ekranı açık kalır; ayarlardan dönünce aynı klasör görünür.
          child: IndexedStack(
            index: _page == AppPage.files ? 0 : 1,
            children: [
              FilesScreen(
                initialMessageId: widget.initialMessageId,
                onOpenSettings: () => _open(AppPage.settings),
              ),
              switch (_page) {
                AppPage.files => const SizedBox(),
                // Dil değişince gezinme de yenilenir.
                AppPage.settings => SettingsPage(onLanguageChanged: () => setState(() {})),
                AppPage.logs => const LogsPage(),
              },
            ],
          ),
        ),
        const TransferPanel(),
      ],
    );
  }
}

class _Sidebar extends StatelessWidget {
  final AppPage page;
  final bool compact;
  final ValueChanged<AppPage> onOpen;

  const _Sidebar({required this.page, required this.compact, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: compact ? 64 : 224,
      color: colors.surfaceContainerLow,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 20),
            child: Row(
              children: [
                const AppLogo(size: 32),
                if (!compact) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'DiscordStorage',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ],
            ),
          ),
          _item(AppPage.files, Icons.folder_outlined, Icons.folder, 'files'),
          _item(AppPage.settings, Icons.settings_outlined, Icons.settings, 'settings'),
          _item(AppPage.logs, Icons.receipt_long_outlined, Icons.receipt_long, 'logs'),
          const Spacer(),
          _SidebarItem(
            icon: Icons.info_outline,
            label: Language.get('about'),
            compact: compact,
            onTap: () => DeveloperInfo.show(context),
          ),
          if (SettingsService.isConnected)
            ValueListenableBuilder(
              valueListenable: SettingsService.server,
              builder:
                  (context, server, _) => _SidebarItem(
                    icon: Icons.dns_outlined,
                    label: server.guild.isEmpty ? Language.get('connectedServer') : server.guild,
                    detail: server.category,
                    compact: compact,
                    onTap: () => onOpen(AppPage.settings),
                  ),
            ),
        ],
      ),
    );
  }

  Widget _item(AppPage target, IconData icon, IconData selectedIcon, String labelKey) {
    final selected = page == target;
    return _SidebarItem(
      icon: selected ? selectedIcon : icon,
      label: Language.get(labelKey),
      compact: compact,
      selected: selected,
      onTap: () => onOpen(target),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String detail;
  final bool compact;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.icon,
    required this.label,
    this.detail = '',
    required this.compact,
    this.selected = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final item = Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? colors.primary.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Icon(icon, size: 20, color: selected ? colors.primary : colors.onSurfaceVariant),
                if (!compact) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                        if (detail.isNotEmpty)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return compact ? Tooltip(message: label, child: item) : item;
  }
}
