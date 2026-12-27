import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/widgets/app_logo.dart';

/// "Hakkında" penceresi.
class DeveloperInfo extends StatelessWidget {
  final String version;
  const DeveloperInfo._(this.version);

  static Future<void> show(BuildContext context) async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => DeveloperInfo._(packageInfo.version),
    );
  }

  Future<void> _open(String url) async {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) return;
      Logger.warning('Could not open $url');
    } catch (e) {
      Logger.warning('Could not open $url: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Dialog(
      child: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          // Satırların kendi iç boşluğu 12; yazılar başlıkla hizalı durur.
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 12, 14, 0),
                    child: AppLogo(size: 48),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'DiscordStorage',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 2),
                          SelectableText('${Language.get('version')} $version', style: muted),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: Language.get('close'),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
                child: Text(Language.get('appDescription')),
              ),
              _AboutRow(
                icon: Icons.person_outline,
                label: Language.get('developer'),
                value: 'Kerem Kuyucu',
                onTap: () => _open('https://github.com/keremkuyucu'),
              ),
              _AboutRow(
                icon: Icons.code,
                label: Language.get('sourcecode'),
                value: 'github.com/keremkuyucu/DiscordStorage',
                onTap: () => _open('https://github.com/keremkuyucu/DiscordStorage'),
              ),
              _AboutRow(
                icon: Icons.mail_outline,
                label: Language.get('contact'),
                value: 'contact@kuyucu.dev',
                onTap: () => _open('mailto:contact@kuyucu.dev'),
              ),
              _AboutRow(
                icon: Icons.description_outlined,
                label: Language.get('licenses'),
                value: Language.get('licensesBody'),
                external: false,
                onTap:
                    () => showLicensePage(
                      context: context,
                      applicationName: 'DiscordStorage',
                      applicationVersion: version,
                      applicationIcon: const Padding(
                        padding: EdgeInsets.all(12),
                        child: AppLogo(size: 48),
                      ),
                    ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                child: Text('Made with ❤️ in Türkiye', style: muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AboutRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  /// Tarayıcıda veya e-posta uygulamasında açılır.
  final bool external;
  final VoidCallback onTap;

  const _AboutRow({
    required this.icon,
    required this.label,
    required this.value,
    this.external = true,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Icon(icon, size: 20, color: muted),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 1),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(external ? Icons.open_in_new : Icons.chevron_right, size: 17, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}
