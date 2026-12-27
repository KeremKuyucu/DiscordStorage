import 'package:flutter/material.dart';
import 'package:discord_storage/services/format.dart';
import 'package:discord_storage/services/localization_service.dart';
import 'package:discord_storage/services/storage_channels.dart';

/// Dosyaların hangi sunucuda ve kategoride duracağını sorar.
class LocationDialog extends StatelessWidget {
  final List<StorageLocation> locations;
  final VoidCallback onInvite;

  const LocationDialog({super.key, required this.locations, required this.onInvite});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(Language.get('chooseServer')),
      contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
      content: SizedBox(
        width: 460,
        child: ListView(
          shrinkWrap: true,
          children: [for (final location in locations) _tile(context, location)],
        ),
      ),
      actions: [
        TextButton(onPressed: onInvite, child: Text(Language.get('addToServer'))),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(Language.get('cancel')),
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, StorageLocation location) {
    final colors = Theme.of(context).colorScheme;
    final category = location.categoryName;
    final backup = location.lastBackup;
    final details = [
      if (location.isSetUp) ...[
        if (category != null) '${Language.get('category')}: $category',
        if (backup != null) '${Language.get('lastBackup')} ${formatDate(backup)}',
      ] else
        Language.get('newSetup'),
    ];
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      leading: Icon(
        location.isSetUp ? Icons.folder : Icons.add_circle_outline,
        color: location.isSetUp ? colors.primary : colors.onSurfaceVariant,
      ),
      title: Text(location.guildName),
      subtitle: details.isEmpty ? null : Text(details.join('\n')),
      trailing: location.isCurrent ? Text(Language.get('currentlyUsed')) : null,
      onTap: () => Navigator.pop(context, location),
    );
  }
}
